-- Qingjian Tongbian reranking for Weasel/Rime, experimental.
--
-- Required environment (inherited by WeaselServer):
--   none when installed inside Weasel as <WeaselRoot>\qingjian-rime; the
--   installer makes %LOCALAPPDATA%\QingjianRime a junction to that component
--   so this filter's historical default runtime path still resolves there
-- Optional:
--   QJ_RERANK_ROOT             override the loopback file-spool directory
--   QJ_RERANK_LOG             append debug results to this file
--   QJ_RERANK_TIMEOUT_MS      bounded request budget, default 50 ms
--   QJ_RERANK_CONTEXT_SECONDS context lifetime, default 60 s; 0 disables it
--   QJ_RERANK_CONTEXT_MAX     context cap in Unicode characters, default 64
--   QJ_RERANK_CORRECTIONS     "0" disables correction hints; default enabled
--   QJ_RERANK_SCHEMAS         comma-separated full-pinyin schemas to touch;
--                             default "rime_ice,rime_ice_qj"; "*" allows all
--
-- The model runs in a separate long-lived process.  The filter writes one
-- request file into <root>/spool and busy-waits for the response up to the
-- configured budget.  This is a bounded wait, not asynchronous refresh: a
-- missing/slow helper leaves every Rime candidate exactly as it was.
-- Paths must not contain spaces because Rime's Windows Lua has no portable
-- way to quote an external process; this filter no longer starts one itself.

local M = {}
local CORRECTION_MARK = "\u{2713}"

local function emit_all(all)
  for _, cand in ipairs(all) do
    yield(cand)
  end
end

local function pass(input)
  for cand in input:iter() do
    yield(cand)
  end
end

local function json_escape(value)
  return (value
    :gsub("\\", "\\\\")
    :gsub('"', '\\"')
    :gsub("\r", "\\r")
    :gsub("\n", "\\n")
    :gsub("\t", "\\t"))
end

local function parse_order(body)
  local array = body:match('"order":%[(.-)%]')
  if not array or not array:match("%d") then
    return nil
  end
  local order = {}
  for number in array:gmatch("%d+") do
    order[#order + 1] = tonumber(number) + 1
  end
  return order
end

local function valid_order(order, count)
  if not order or #order ~= count then
    return false
  end
  local seen = {}
  for _, index in ipairs(order) do
    if not index or index < 1 or index > count or seen[index] then
      return false
    end
    seen[index] = true
  end
  return true
end

-- Parse one flat JSON array of strings produced by our own Rust helper. This
-- is not a general JSON parser: the helper never emits nested values here and
-- writes Chinese text as UTF-8.
local function parse_string_array(body, key)
  local array = body:match('"' .. key .. '":%[(.-)%]')
  if not array then
    return {}
  end
  local escapes = {
    ['"'] = '"',
    ["\\"] = "\\",
    ["/"] = "/",
    b = "\b",
    f = "\f",
    n = "\n",
    r = "\r",
    t = "\t",
  }
  local values = {}
  local position = 1
  while true do
    local start = array:find('"', position, true)
    if not start then
      break
    end
    local cursor = start + 1
    local chunk = {}
    while cursor <= #array do
      local char = array:sub(cursor, cursor)
      if char == '"' then
        break
      elseif char == "\\" then
        local escaped = array:sub(cursor + 1, cursor + 1)
        chunk[#chunk + 1] = escapes[escaped] or escaped
        cursor = cursor + 2
      else
        chunk[#chunk + 1] = char
        cursor = cursor + 1
      end
    end
    if cursor > #array then
      break
    end
    values[#values + 1] = table.concat(chunk)
    position = cursor + 1
  end
  return values
end

local function number_env(name, default)
  local value = tonumber(os.getenv(name))
  if value == nil or value < 0 then
    return default
  end
  return value
end

local function runtime_root()
  local override = os.getenv("QJ_RERANK_ROOT")
  if override and #override > 0 then
    return override
  end
  local local_app_data = os.getenv("LOCALAPPDATA")
  if local_app_data and #local_app_data > 0 then
    return local_app_data .. "\\QingjianRime\\run"
  end
  return nil
end

local function corrections_allowed(root)
  if os.getenv("QJ_RERANK_CORRECTIONS") == "0" then
    return false
  end
  -- A runtime switch, so users can turn correction off and on without
  -- restarting WeaselServer. The accepted-typo table is kept on disk.
  local off = io.open(root .. "\\corrections.off", "rb")
  if off then
    off:close()
    return false
  end
  return true
end

local function schema_allowed(schema_id)
  local configured = os.getenv("QJ_RERANK_SCHEMAS") or "rime_ice,rime_ice_qj"
  if configured == "*" then
    return true
  end
  for name in configured:gmatch("[^,%s]+") do
    if name == schema_id then
      return true
    end
  end
  return false
end

local function trace(message)
  local path = os.getenv("QJ_RERANK_LOG")
  if not path then
    return
  end
  local file = io.open(path, "a")
  if file then
    file:write("trace ", message, "\n")
    file:close()
  end
end

local function trim_context(text, max_chars)
  local length = utf8.len(text)
  if not length then
    return ""
  end
  if length <= max_chars then
    return text
  end
  local start = utf8.offset(text, length - max_chars + 1)
  return start and text:sub(start) or ""
end

-- Rime records printable keys it did not consume as type "thru". They are not
-- text committed by the user. Every other record (phrases, punctuation, raw
-- composition that was committed) is usable fallback context for this engine.
local function committed_text(env)
  local ok, history = pcall(function()
    return env.engine.context.commit_history:to_table()
  end)
  if not ok or not history then
    return ""
  end
  local parts = {}
  for _, record in ipairs(history) do
    local kind = record.type
    local text = record.text
    if kind ~= "thru" and type(text) == "string" and #text > 0 then
      parts[#parts + 1] = text
    end
  end
  return table.concat(parts)
end

-- Returns the known text before the cursor. Rime has no API here for reading
-- the surrounding text of a password/edit control, so this is only the
-- committed text of the current Rime engine (normally one input context).
local function recent_context(env)
  local state = env.qj
  if not state then
    return ""
  end
  local seconds = number_env("QJ_RERANK_CONTEXT_SECONDS", 60)
  if seconds == 0 then
    return ""
  end
  local max_chars = math.floor(number_env("QJ_RERANK_CONTEXT_MAX", 64))
  if max_chars <= 0 then
    return ""
  end
  local full = committed_text(env)
  -- Weasel sets this property per Rime session. If the foreground application
  -- changes without Weasel opening a new session, ignore text recorded for
  -- the previous application until a new commit changes the history.
  local ok_app, app = pcall(function()
    return env.engine.context:get_property("client_app")
  end)
  app = ok_app and tostring(app or "") or ""
  if state.app == nil then
    state.app = app
  elseif state.app ~= app then
    state.app = app
    state.history_mark = full
    state.last_context = ""
    state.last_commit_at = 0
    return ""
  end
  if state.history_mark ~= nil then
    if full == state.history_mark then
      return ""
    end
    state.history_mark = nil
  end
  local text = trim_context(full, max_chars)
  local now = os.time()
  if state.last_context ~= text then
    state.last_context = text
    state.last_commit_at = now
  end
  if text == "" or now - (state.last_commit_at or 0) > seconds then
    return ""
  end
  return text
end

-- Feedback is fire-and-forget: a commit notification writes one file in the
-- same spool directory and the helper records the accepted syllable pairs.
-- File names are ASCII and unique per offered hint.
local function write_feedback(item, action)
  local root = runtime_root()
  if not root then
    return
  end
  local spool = root .. "\\spool"
  local path = spool .. "\\fb-" .. item.token .. "-" .. item.index .. "-" .. action
  local temporary_path = path .. ".tmp"
  local file = io.open(temporary_path, "wb")
  if not file then
    return
  end
  file:write(
    '{"action":"'
      .. action
      .. '","token":"'
      .. item.token
      .. '","index":'
      .. item.index
      .. "}"
  )
  file:close()
  if not os.rename(temporary_path, path .. ".fb") then
    os.remove(temporary_path)
  end
end

-- Rime's commit_notifier fires before Clear() and after Engine::OnCommit has
-- pushed the selected candidates into commit_history. Recognise our synthetic
-- candidate types there. Only an actually committed hint is learned. We also
-- keep a short record of commits so a Backspace in the application followed by
-- selecting different text can undo the previous accepted correction.
local function acknowledge_commits(env, state, context)
  local ok, history = pcall(function()
    return (context or env.engine.context).commit_history:to_table()
  end)
  if not ok or not history then
    return
  end
  local accepted = {}
  for i = 1, #history do
    local record_type = history[i].type
    local pending = state.pending[record_type]
    if pending then
      write_feedback(pending, "accept")
      state.pending[record_type] = nil
      state.pending_count = state.pending_count - 1
      accepted[#accepted + 1] = pending
    end
  end

  local ok_text, text = pcall(function()
    return context:get_commit_text()
  end)
  if not ok_text or type(text) ~= "string" then
    trace("commit-text-unavailable")
    return
  end

  -- Backspace in the application does not tell Rime which candidate had been
  -- committed. We count erased characters in our own recent commits. Once a
  -- retracted correction is followed by different committed text, undo only
  -- that correction; selecting the same text again keeps it learned.
  local kept = {}
  for _, record in ipairs(state.recent_commits) do
    if record.erased > 0 then
      if record.corrections and record.text ~= text then
        for _, item in ipairs(record.corrections) do
          trace("undo " .. tostring(record.text) .. " -> " .. text)
          write_feedback(item, "undo")
        end
      end
    else
      kept[#kept + 1] = record
    end
  end
  state.recent_commits = kept

  local chars = utf8.len(text) or 0
  if chars > 0 then
    state.recent_commits[#state.recent_commits + 1] = {
      text = text,
      chars = chars,
      erased = 0,
      corrections = #accepted > 0 and accepted or nil,
    }
    if #state.recent_commits > 16 then
      table.remove(state.recent_commits, 1)
    end
  end
  trace(string.format("commit chars=%d accepted=%d text=%s", chars, #accepted, text))
end

-- Called for keys Rime did not handle. While not composing, Backspace is
-- delivered to the application; we observe it without consuming the key.
local function note_backspace(state, key)
  if not key or key.keycode ~= 0xff08 then
    return
  end
  local ok, released = pcall(function()
    return key:release()
  end)
  if ok and released then
    return
  end
  for i = #state.recent_commits, 1, -1 do
    local record = state.recent_commits[i]
    if record.erased < record.chars then
      record.erased = record.erased + 1
      trace(string.format("backspace %d/%d", record.erased, record.chars))
      return
    end
  end
end

function M.init(env)
  local state = {
    seq = 0,
    last_context = "",
    last_commit_at = 0,
    cooldown_until = 0,
    pending = {},
    pending_count = 0,
    recent_commits = {},
  }
  env.qj = state
  local ok, connection = pcall(function()
    return env.engine.context.commit_notifier:connect(function(context)
      state.last_context = nil
      state.last_commit_at = os.time()
      acknowledge_commits(env, state, context)
    end)
  end)
  if ok and connection then
    state.commit_connection = connection
  end
  local ok_unhandled, unhandled = pcall(function()
    return env.engine.context.unhandled_key_notifier:connect(function(_, key)
      note_backspace(state, key)
    end)
  end)
  if ok_unhandled and unhandled then
    state.unhandled_connection = unhandled
  end
end

function M.fini(env)
  local state = env.qj
  if state and state.commit_connection then
    state.commit_connection:disconnect()
    state.commit_connection = nil
  end
  if state and state.unhandled_connection then
    state.unhandled_connection:disconnect()
    state.unhandled_connection = nil
  end
end

function M.func(input, env)
  local keys = tostring(env.engine.context.input or "")
  local root = runtime_root()
  local state = env.qj
  local now = os.time()
  local schema_id = tostring(env.engine.schema.schema_id or "")
  if not root or not state or #keys < 4 or not keys:match("^[a-z]+$") then
    return pass(input)
  end
  if not schema_allowed(schema_id) then
    return pass(input)
  end
  if now < (state.cooldown_until or 0) then
    return pass(input)
  end

  local all, eligible, positions = {}, {}, {}
  local expected_length = nil
  local comparable = true
  for cand in input:iter() do
    all[#all + 1] = cand
    if
      #eligible < 5
      and (cand.type == "phrase" or cand.type == "user_phrase")
    then
      local length = utf8.len(cand.text)
      if length then
        if expected_length == nil then
          expected_length = length
        elseif expected_length ~= length then
          comparable = false
        end
        eligible[#eligible + 1] = cand
        positions[#positions + 1] = #all
      else
        comparable = false
      end
    end
  end
  local can_rerank = #eligible >= 2 and comparable and #keys >= 5
  local corrections_enabled = corrections_allowed(root)
  if not can_rerank and not corrections_enabled then
    return emit_all(all)
  end

  local context = recent_context(env)
  local quoted = {}
  if can_rerank then
    for i, cand in ipairs(eligible) do
      quoted[i] = '"' .. json_escape(cand.text) .. '"'
    end
  end

  state.seq = state.seq + 1
  local address = tostring(env):match("0x(%x+)") or "lua"
  local base = "qj-" .. address .. "-" .. state.seq
  local request = '{"token":"'
    .. base
    .. '","keys":"'
    .. json_escape(keys)
    .. '","context":"'
    .. json_escape(context)
    .. '","candidates":['
    .. table.concat(quoted, ",")
    .. '],"correct":'
    .. (corrections_enabled and "true" or "false")
    .. "}"

  local spool = root .. "\\spool"
  local request_path = spool .. "\\" .. base .. ".req"
  local temporary_path = request_path .. ".tmp"
  local response_path = spool .. "\\" .. base .. ".resp"
  local file = io.open(temporary_path, "wb")
  if not file then
    return emit_all(all)
  end
  file:write(request)
  file:close()
  if not os.rename(temporary_path, request_path) then
    os.remove(temporary_path)
    return emit_all(all)
  end

  local timeout_ms = number_env("QJ_RERANK_TIMEOUT_MS", 50)
  local started = os.clock()
  local deadline = started + timeout_ms / 1000
  local body = nil
  repeat
    local response = io.open(response_path, "rb")
    if response then
      body = response:read("*a")
      response:close()
      os.remove(response_path)
      break
    end
  until os.clock() >= deadline

  if not body then
    -- Removing the request asks the server not to leave a late response.
    os.remove(request_path)
    state.cooldown_until = os.time() + 5
    return emit_all(all)
  end

  local order = parse_order(body)
  local rerank = can_rerank and valid_order(order, #eligible)
  if can_rerank and not rerank then
    state.cooldown_until = os.time() + 5
    return emit_all(all)
  end

  local debug_path = os.getenv("QJ_RERANK_LOG")
  if debug_path then
    local log = io.open(debug_path, "a")
    if log then
      log:write(
        string.format(
          "%s ctx=%d elapsed_ms=%.1f -> %s\n",
          keys,
          utf8.len(context) or 0,
          (os.clock() - started) * 1000,
          body:gsub("\r", ""):gsub("\n", "")
        )
      )
      log:close()
    end
  end

  local reordered = {}
  if rerank then
    local next_eligible = 1
    for i, cand in ipairs(all) do
      if positions[next_eligible] == i then
        reordered[#reordered + 1] = eligible[order[next_eligible]]
        next_eligible = next_eligible + 1
      else
        reordered[#reordered + 1] = cand
      end
    end
  else
    for _, cand in ipairs(all) do
      reordered[#reordered + 1] = cand
    end
  end

  -- Correction hints come from Qingjian's own engine. Whole-input corrections
  -- are safe to put first. A typo edge only competes with readable input, so
  -- it is never allowed to displace the original first candidate.
  local hint_kind = body:match('"hint_kind":"([^"]+)"')
  local hints = {}
  if corrections_enabled and (hint_kind == "whole" or hint_kind == "edge") then
    hints = parse_string_array(body, "hints")
  end
  local original_has = {}
  for _, cand in ipairs(reordered) do
    original_has[cand.text] = true
  end
  local synthetic = {}
  local accepted_hint_text = {}
  local seen_hints = {}
  for hint_index, text in ipairs(hints) do
    if #synthetic >= 3 then
      break
    end
    if
      type(text) == "string"
      and #text > 0
      and not seen_hints[text]
      and (hint_kind == "whole" or not original_has[text])
    then
      seen_hints[text] = true
      local candidate_type = "qjcorr-" .. base .. "-" .. hint_index
      local ok, candidate = pcall(
        Candidate,
        candidate_type,
        0,
        #keys,
        text,
        CORRECTION_MARK
      )
      if ok and candidate then
        synthetic[#synthetic + 1] = candidate
        accepted_hint_text[text] = true
        if state.pending_count >= 64 then
          state.pending = {}
          state.pending_count = 0
        end
        state.pending[candidate_type] = {
          token = base,
          index = hint_index,
          text = text,
        }
        state.pending_count = state.pending_count + 1
      end
    end
  end

  if #synthetic == 0 then
    for _, cand in ipairs(reordered) do
      yield(cand)
    end
    return
  end

  if hint_kind == "whole" then
    for _, cand in ipairs(synthetic) do
      yield(cand)
    end
    for _, cand in ipairs(reordered) do
      if not accepted_hint_text[cand.text] then
        yield(cand)
      end
    end
  else
    local inserted = false
    for i, cand in ipairs(reordered) do
      yield(cand)
      if i == 1 then
        for _, hint in ipairs(synthetic) do
          yield(hint)
        end
        inserted = true
      end
    end
    if not inserted then
      for _, hint in ipairs(synthetic) do
        yield(hint)
      end
    end
  end
end

return M

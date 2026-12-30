-- Experimental Rime filter: ask the Qingjian Tongbian probe to reorder a
-- candidate page. This is intentionally opt-in through environment variables.
--
--   QJ_RERANK_HELPER  path to qingjian-rerank.exe
--   QJ_RERANK_MODEL   path to hanzhang-tongbian-small.qjm
--   QJ_RERANK_LOG     optional file for debug output
--
-- The filter touches only "phrase" and "user_phrase" candidates and only when
-- all five selected candidates have the same text length. Tongbian returns
-- log P(text | keys); those totals are not comparable across lengths.
-- Prototype input paths (helper and model) must not contain spaces:
-- Rime's Windows Lua os.execute() did not accept our quoted executable form.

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

local function filter(input, env)
  local keys = tostring(env.engine.context.input or "")
  local helper = os.getenv("QJ_RERANK_HELPER")
  local model = os.getenv("QJ_RERANK_MODEL")
  if not helper or not model or #keys < 5 or not keys:match("^[a-z]+$") then
    return pass(input)
  end

  local all, eligible, positions = {}, {}, {}
  local expected_length = nil
  local comparable = true
  for cand in input:iter() do
    all[#all + 1] = cand
    if #eligible < 5 and
        (cand.type == "phrase" or cand.type == "user_phrase") then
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
  if #eligible < 2 or not comparable then
    return emit_all(all)
  end

  local quoted = {}
  for i, cand in ipairs(eligible) do
    quoted[i] = '"' .. json_escape(cand.text) .. '"'
  end
  local request = '{"keys":"' .. json_escape(keys) ..
      '","candidates":[' .. table.concat(quoted, ",") .. ']}'
  local path = (os.getenv("TEMP") or ".") ..
      "\\qingjian-rerank-lua-request.json"
  local file = io.open(path, "wb")
  if not file then
    return emit_all(all)
  end
  file:write(request)
  file:close()

  local output = path .. ".out"
  local command = helper .. " " .. model .. " " .. path .. " > " .. output
  if not os.execute(command) then
    return emit_all(all)
  end
  local response = io.open(output, "rb")
  local body = response and response:read("*a") or ""
  if response then
    response:close()
  end

  local order = parse_order(body)
  if not valid_order(order, #eligible) then
    return emit_all(all)
  end

  local debug_path = os.getenv("QJ_RERANK_LOG")
  if debug_path then
    local log = io.open(debug_path, "a")
    if log then
      log:write(keys .. " -> " .. body)
      log:close()
    end
  end

  local reordered = {}
  for i, index in ipairs(order) do
    reordered[i] = eligible[index]
  end
  local next_eligible = 1
  for i, cand in ipairs(all) do
    if positions[next_eligible] == i then
      yield(reordered[next_eligible])
      next_eligible = next_eligible + 1
    else
      yield(cand)
    end
  end
end

return filter

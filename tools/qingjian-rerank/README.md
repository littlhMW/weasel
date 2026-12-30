# Qingjian rerank probe

Experimental work, not installed into the active Weasel or Qingjian.
It tests whether Qingjian's local Hanzhang Tongbian (`含章·通变`) scorer can
reorder Weasel/Rime candidates.

## Files

- `src/main.rs`: standalone Rust scorer. It loads a `.qjm` model and scores a
  candidate list for fixed pinyin keys.
- `rime/qingjian_rerank.lua`: opt-in Rime Lua filter that calls the scorer and
  yields candidates in the new order.
- `test/rime_test_driver.cc`: local `rime_api` driver used to test the filter in
  a temporary user-data directory.
- `REQUIREMENTS.md`: extracted requirements for the larger port (small model,
  spelling correction, time-decayed typo memory).

## Run the helper

```powershell
cargo run --release -- "C:\Users\littlh\AppData\Local\Qingjian\downloads\models\hanzhang-tongbian\hanzhang-tongbian-small.qjm"
```

Then send one JSON request per line on stdin:

```json
{"keys":"shiyanshi","candidates":["实验室","试验室"]}
```

The response has one score per candidate and an `order` array of zero-based
indexes sorted best-first:

```json
{"scores":[-1.23,-4.56],"order":[0,1],"unknown":[]}
```

A single request can also be passed as a file:
`qingjian-rerank.exe <model> <request.json>`.
An optional `context` field uses Tongbian's context-aware scoring path.

## Rime Lua filter

The filter is opt-in through environment variables of the process running
Rime:

```text
QJ_RERANK_HELPER  full path to qingjian-rerank.exe
QJ_RERANK_MODEL   full path to hanzhang-tongbian-small.qjm
QJ_RERANK_LOG     optional; appends the helper response for debugging
```

Copy `rime/qingjian_rerank.lua` into the Rime user directory's `lua/` folder,
then add `lua_filter@*qingjian_rerank` to the schema's `engine.filters` list
before `uniquifier`. Prototype paths must not contain spaces: Rime's Windows
Lua `os.execute()` rejected the quoted executable form we first tried.

The filter is deliberately narrow:

- It runs only for an all-lowercase-letter input of at least 5 characters.
- It scores up to the first five `phrase` and `user_phrase` candidates.
- It acts only if all of those candidates have the same text length. Tongbian
  returns log P(text | keys); those totals are not comparable across lengths
  (a short candidate can look better only because it has fewer terms).
- It leaves candidates whose text is outside the model vocabulary alone, and
  falls back to the original order on any error.
- It is synchronous and spawns the helper for every matching key prefix. This
  is a validation prototype, not a performance solution.

## Verified on 2026-12-30

Built the helper in release and tested it with the locally downloaded
45,998,632-byte `hanzhang-tongbian-small.qjm`. A context-free comparison of
four equal-length candidates showed that the model path works:

```text
no context : 你好师姐 > 你好世界 > 你好视界 > 你耗世界
context ...: 你好世界 > 你好师姐 > 你好视界 > 你耗世界
```

Then the Rime Lua filter was loaded in a temporary copy of the Weasel user
data (`rime_ice_qj` test schema) and driven with the installed Weasel 0.17.4
`rime.dll` through `test/rime_test_driver.cc`. The active Rime user config was
not edited.

For `shiyanshi` the actual Rime candidates changed from:

```text
实验室 > 试验室 > 十堰市 > 实验式 > 实验时
```

to:

```text
实验室 > 试验室 > 实验时 > 十堰市 > 实验式
```

For `nihaoshijie` the filter passed through unchanged because the candidates
had mixed lengths (`你好世界`, `你好`, an emoji, `拟好`, `你`). The emoji was
also outside the feedback model's vocabulary. This length guard is required;
without it the naive scorer would push short candidates ahead of the intended
phrase.

The test driver run for `shiyanshi` took 7.6 seconds end to end because the
helper was started and loaded the model once per prefix. A persistent helper
and an asynchronous refresh are still required before daily use.

## Scope and license

The probe links `qingjian-neural` from Qingjian at commit
`30eb85482357a8cd728f552714eb5b9be5c8348e`. Qingjian is GPL-3.0-or-later;
Weasel is GPLv3. The probe does not contain model weights: point it at a
locally installed `.qjm` file. Model and dictionary data may have separate
licenses from Qingjian's source code.

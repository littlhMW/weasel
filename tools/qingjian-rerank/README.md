# Qingjian rerank probe

Experimental, not part of Weasel. This standalone program loads Qingjian's
Hanzhang Tongbian (`含章·通变`) local scorer and scores an arbitrary candidate
list for a fixed pinyin input.

It exists to answer one question before touching Weasel: can Qingjian's neural
candidate scoring be reused outside Qingjian's own server?

## Run

```powershell
cargo run --release -- "C:\Users\littlh\AppData\Local\Qingjian\downloads\models\hanzhang-tongbian\hanzhang-tongbian-small.qjm"
```

Then send one JSON request per line on stdin:

```json
{"keys":"nihaoshijie","candidates":["你好世界","你好师姐"]}
```

The response has one score per candidate and an `order` array of indexes sorted
best-first:

```json
{"scores":[-1.23,-4.56],"order":[0,1]}
```

An optional `context` field sends the text before the cursor, using Tongbian's
context-aware scoring path.

## Result

Built and run on 2026-12-30 against the locally downloaded 45,998,632-byte
`hanzhang-tongbian-small.qjm`. For `nihaoshijie`, the same four candidates
changed order when context was supplied:

```text
no context:  你好师姐 > 你好世界 > 你好视界 > 你耗世界
context ...: 你好世界 > 你好师姐 > 你好视界 > 你耗世界
```

The model therefore runs outside Qingjian's server. The next step is not
implemented here: WeaselServer must pass its real Rime pinyin and candidate
list to the scorer and map the displayed order back to Rime's candidate
indexes so selection commits the right candidate.

## Scope and license

The probe links `qingjian-neural` from Qingjian at commit
`30eb85482357a8cd728f552714eb5b9be5c8348e`. Qingjian is GPL-3.0-or-later;
Weasel is GPLv3. The probe does not contain model weights: point it at a
locally installed `.qjm` file. Model and dictionary data may have separate
licenses from Qingjian's source code.

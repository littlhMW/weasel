# 青简能力迁入小狼毫（实验）

2026-12-30：本机已安装到小狼毫，`rime_ice` 方案启用；源码和回滚脚本在本目录。
宿主仍是 Weasel TSF、inline preedit 和候选窗，没有迁移青简的 TSF 或渲染器。

## 现在能做什么

- 用本地含章·通变的 `P2C` 分数重排 Rime 候选。只比较前五个同长度
  `phrase`/`user_phrase` 候选，保持它们原来的位置，其他候选不参与。
- 把当前 Rime 引擎已上屏的上文送给通变。前缀最多 60 个 Unicode 字符，
  60 秒无新上屏后失效。首词无上文、有上文时排序可以不同。
- 用青简 core 的真实拼写纠错产生建议，而不是自行用 Levenshtein 近似：
  - 整段读音不成立时的纠正（如 `nihooma`）放最前；
  - 原样能读通时，只考虑 core 排在前两位的单音节敲错边，保留原首选，
    最多将建议插到第二位。
- 用户选中带 `纠错` 的候选后，才把青简给的音节对（如 `hoo → hao`）写进
  本扩展自己的青简格式 `user-typos.tsv`。下次查询由同一个
  `FrequencyLearner` 读取；90 天半衰期、365 天冷条目清理沿用上游实现。
- 上屏纠正后，若在小狼毫外按 Backspace 删除它，再上屏不同的文本，会把
  刚才记的一次退回。删除后重新选同一个文本不撤销。
- 服务缺失、请求超时、响应非法或模型未知字：保留原 Rime 候选。超时后该
  Rime 会话暂停请求 5 秒，避免每个键都等满时限。
- `corrections.off` 文件可即时关闭纠错建议，记录保留；删掉该文件即恢复。

## 文件

- `src/main.rs`：Rust 评分器、常驻服务的文件信箱和协议。
- `src/correction.rs`：青简 core 纠正查询、候选提示、接受/撤销音节对。
- `rime/qingjian_rerank.lua`：Rime Lua filter。读取上下文，请求服务，应用
  重排/纠错，发送已接受提示的反馈。
- `install.ps1` / `uninstall.ps1`：安装、备份、计划任务、部署与卸载。
- `test/rime_test_driver.cc`：直接调用 librime API 的测试驱动。
- `REQUIREMENTS.md`：需求原文依据和实现边界。

## 架构

```text
WeaselServer + librime (原装 1.13.1)
  └─ Rime Lua filter (本目录)
       ├─ 读 engine.context.commit_history 的已上屏文字
       ├─ 写 <run>\spool\<id>.req，轮询 <id>.resp
       └─ commit 时写 <run>\spool\fb-*.fb
                    │
       本机文件信箱（无网络）
                    │
qingjian-rerank.exe serve（每个 Windows 用户一个进程）
  ├─ 常驻 CharScorer：hanzhang-tongbian-small.qjm
  └─ 常驻 qingjian_core::Engine + FrequencyLearner
       ├─ 只读：D:\Tool\Qingjian\data\generated\dict.qj / english.qj
       └─ 可写：<run>\learning\user.tsv 及同格式 typo 表
```

模型在服务启动时加载一次。按键路径把候选和 keys 写入 spool，服务串行处理。
`token` 是本次候选在 spool 里的匿名文件名，不是用户、会话或机器标识。
评分请求与反馈都不出本机；实际实现没有 TCP/UDP 或 HTTP 代码。

## 安装与回滚

先构建：

```powershell
cd C:\Users\littlh\Documents\deepseek-harness\default-workspace\weasel-qingjian\tools\qingjian-rerank
cargo build --release --locked
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\install.ps1
```

默认值对应当前机器：模型在本机 `%LOCALAPPDATA%\Qingjian\downloads\models`，
青简数据在 `D:\Tool\Qingjian`，Rime 用户数据在 `D:\Tool\RimeWeasel\UserData`，
Weasel 程序在 `D:\Tool\RimeWeasel\weasel-0.17.4`。其他路径用参数覆盖；构建产物
不在默认位置时传 `-HelperPath`。

安装程序做这些事：

1. 复制 helper 到 `%LOCALAPPDATA%\QingjianRime\bin`，运行时数据放
   `%LOCALAPPDATA%\QingjianRime\run`。
2. 注册当前用户的登录计划任务 `QingjianRimeHelper`，通过隐藏的
   `run-helper.ps1` 启动本机服务，日志写到 `%LOCALAPPDATA%\QingjianRime\server.log`。
3. 备份并替换 `UserData\lua\qingjian_rerank.lua`；在
   `UserData\rime_ice.custom.yaml` 的 `patch` 里追加 `engine/filters/+`。
   备份在 `%LOCALAPPDATA%\QingjianRime\backup\<时间>`。
4. 调用 `WeaselDeployer.exe /deploy`。

关闭纠错、保留重排和已学记录：

```powershell
New-Item -ItemType File "$env:LOCALAPPDATA\QingjianRime\run\corrections.off" -Force
Remove-Item "$env:LOCALAPPDATA\QingjianRime\run\corrections.off"
```

卸载过滤器并停止 helper：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\uninstall.ps1
```

`uninstall.ps1 -KeepData` 不删除 `run` 下的敲错表。默认卸载会删除 `run`，但
保留 `backup`。任何一步断开后，原 `rime_ice.custom.yaml` 都能在备份目录找到。

## 可调环境变量

环境变量只对安装时可选的覆盖有用；不设也能运行。

| 变量 | 缺省 | 作用 |
|---|---|---|
| `QJ_RERANK_ROOT` | `%LOCALAPPDATA%\QingjianRime\run` | spool 与学习目录覆盖 |
| `QJ_RERANK_TIMEOUT_MS` | 50 | 每个按键等待回复的墙钟上限 |
| `QJ_RERANK_CONTEXT_SECONDS` | 60 | 上文失效秒数，0 关闭 |
| `QJ_RERANK_CONTEXT_MAX` | 60 | 上文最多保留的字符数 |
| `QJ_RERANK_CORRECTIONS` | 开 | `0` 关闭纠错；也可用 `corrections.off` 文件 |
| `QJ_RERANK_SCHEMAS` | `rime_ice,rime_ice_qj` | 允许参与的方案 id，逗号分隔；`*` 全部 |
| `QJ_RERANK_LOG` | 无 | 可选调试日志（含候选、keys、耗时） |

`rime_ice_qj` 是临时测试方案名，保留在缺省列表里方便复现。默认不改双拼、
五笔或 `moguang` 等方案；也不应在这些方案上设 `QJ_RERANK_SCHEMAS=*`，
因为纠正器假定输入是全拼。

## 实测（2026-12-30，本机）

### Rime 链路

用已安装 Weasel 0.17.4 的 `rime.dll` 和 `test/rime_test_driver.cc`，在临时
Rime 用户目录和临时方案里驱动。实际安装后 `UserData\build\rime_ice.schema.yaml`
也包含 `lua_filter@*qingjian_rerank`，`WeaselDeployer /deploy` 退出码 0。

无上文，`shiyanshi`：

```text
实验室 > 试验室 > 实验时 > 十堰市 > 实验式
```

同一会话先上屏 `你好世界`，再输入 `shiyanshi`，请求里的 `ctx=4`，结果：

```text
实验室 > 试验室 > 十堰市 > 实验时 > 实验式
```

说明送进模型的是上一次已上屏的文本，且排序随上文变化，不只是原样展示。

### 纠错、误纠防护和开关

```text
nihooma -> 你好吗(纠错) > 你好忙(纠错) > 你好(纠错) > 霓虹哦吗 > 霓虹
mingtain -> 明天(纠错) > 明天就(纠错) > 明天去(纠错) > 名太难 > 命题
meiganxi -> 没干系 > 没关系(纠错) > 美感 > 没敢 > 没干
zhege -> 这个 > 这歌 > 着 > 这 > 者
hello -> hello > 和来咯 > 合理了 > 何莉莉 > 何洛洛
nhsj / wmjt -> 正常候选，filter 日志中没有纠错提示
```

`meiganxi` 的原首选仍第一，`没关系` 只来自青简 core 排在前两位的
`gan → guan` 敲错边。`corrections.off` 存在时，`nihooma` 回到普通 Rime 结果
（首选 `霓虹哦吗`），没有 `纠错` 候选；删除文件后恢复。

### 习惯性敲错记忆

在 Rime 驱动中发送 `nihooma` 后按空格选第一条 `你好吗`，接着得到：

```text
user-typos.tsv        hoo    hao    1
user-typos-days.tsv   hoo    hao    20817
```

清除临时学习目录再发送 `nihooma {BackSpace}ceshi `：选中纠正、按退格、
再上屏不同的 `测试`。调试日志出现 `undo 你好吗 -> 测试`，两张敲错表只剩表头
（`hoo → hao` 的次数从 1 回到 0）。这是完整 Rime API 会话中的测试，不是对
序列化文件直接改值。

Rust 侧测试：

```text
cargo test --release --locked
5 passed
```

覆盖请求解析、响应序列化、整段纠正写/退音节对、可读输入不整段纠正、
敲错边只在前两位出现，以及长度/字母守卫。

### 延迟

26 次真实 Rime filter 请求（`shiyanshi`、`meiganxi`、`nihooma` 等混合）在
`QJ_RERANK_TIMEOUT_MS=80` 下的日志：等待回复 min 3 ms、平均 9.2 ms、max 21 ms。
带上下文的四个 `shiyanshi` 前缀请求为 22–28 ms。服务第一次加载模型约
105–135 ms；此前同步原型同一个 `shiyanshi` 要 7.6 秒。

## 未达到的要求和边界

- **不是异步刷新。** Lua filter 仍在按键处理线程里忙等文件回复；它只是把
  每次等模型的时间限制在 50 ms，超时就保留原候选。因此实测延迟已可用，
  但不满足 `REQUIREMENTS.md` 的“完全不阻塞按键、停键后后台打分再刷新”。
  要做真正异步，需要在 librime/Weasel 里加入任务回调和 UI 重绘，不是这版
  Lua 过滤器能补上的。
- **没有读宿主周围文本。** Rime Lua filter 只能拿 `commit_history` 的上屏
  文字作为退回上下文；不能获得游戏或任意应用光标前的真实全文。上文 60 秒
  失效；`client_app` 改变时丢弃旧上文的引用，但同一个应用内换输入框不一定
  能识别。私密/密码框也没有检测能力；不要在这类输入框使用本实验过滤器。
  默认调试日志不开启；打开 `QJ_RERANK_LOG` 会把候选和 keys 写盘。
- **纠错是候选层接入，不是 Rime 词图重排。** 它从青简 core 取整段纠正或
  前两位敲错边，把中文候选插入 Rime 候选流；不会改 Rime 的解析路径，所以
  看不到青简 preedit 里的划改标记，只在 comment 中显示 `纠错`。双拼、五笔、
  非白名单方案不做。未做全量语料评测，“正常输入不误纠”的证据是上面的
  核心样例、守卫测试和上游 core 的规则，不是穷尽证明。
- **敲错记忆的撤销是近似。** filter 只观察 Rime 未处理的 Backspace，并在
  下一次上屏文本不同后发送撤回；同一个应用里删掉的如果不是刚刚接受的
  纠正，或用户用 Ctrl+Backspace 等不同方式删除，可能得到不同结果。青简
  上游的 `note_backspace`/重选逻辑比这段 Lua 更完整。
- **模型权重没有进入仓库或安装包。** 只读取本机已有 Tongbian 模型和青简
  安装目录里的词库；授权仍需自行确认。`qingjian-core`、`qingjian-learning`、
  `qingjian-neural` 固定在青简提交 `30eb85482357a8cd728f552714eb5b9be5c8348e`。

## 许可

本目录代码依赖 Qingjian（GPL-3.0-or-later），仓库 Weasel 为 GPLv3；青简
词库和模型文件可能有单独许可，仓库未包含它们。`qingjian-rerank` 用于探针
与验证，不是上游 Qingjian 或 Rime 的发布物。

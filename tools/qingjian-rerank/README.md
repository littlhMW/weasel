# 青简能力迁入小狼毫（实验）

2026-12-30：本机已安装到小狼毫，`rime_ice` 方案启用；源码和回滚脚本在本目录。
宿主仍是 Weasel TSF、inline preedit 和候选窗，没有迁移青简的 TSF 或渲染器。

## 现在能做什么

- 用本地含章·通变的 `P2C` 分数重排 Rime 候选。只比较前五个同长度
  `phrase`/`user_phrase` 候选，保持它们原来的位置，其他候选不参与。
- 把当前 Rime 引擎已上屏的上文送给通变。前缀最多 64 个 Unicode 字符，
  60 秒无新上屏后失效。首词无上文、有上文时排序可以不同。
- 用青简 core 的真实拼写纠错产生建议，而不是自行用 Levenshtein 近似：
  - 整段读音不成立时的纠正（如 `nihooma`）放最前；
  - 原样能读通时，只考虑 core 排在前两位的单音节敲错边，保留原首选，
    最多将建议插到第二位。
- 通变按语义重排出来的候选不标角标。比如 `nihaoshijie` 的 `你好世界` 超过
  `你好师姐` 是模型偏好，不是拼写错误。只有真实改了音节的候选才带 `✓`，
  例如 `nihoashijie`、`nihooma`、`meiganxi` 的 `gan → guan`。
- 用户选中带 `✓` 的候选后，才把青简给的音节对（如 `hoo → hao`）写进
  本扩展自己的青简格式 `user-typos.tsv`。下次查询由同一个
  `FrequencyLearner` 读取；90 天半衰期、365 天冷条目清理沿用上游实现。
- 上屏纠正后，若在小狼毫外按 Backspace 删除它，再上屏不同的文本，会把
  刚才记的一次退回。删除后重新选同一个文本不撤销。
- 服务缺失、请求超时、响应非法或模型未知字：保留原 Rime 候选。超时后该
  Rime 会话暂停请求 5 秒，避免每个键都等满时限。
- 学习文件是明文 TSV。`habits.ps1` 可列出、添加、改次数、删除或打开手工编辑；
  helper 在下次纠错查询前检测变化并重载，不用重启服务。
- `corrections.off` 文件可即时关闭纠错建议，记录保留；删掉该文件即恢复。

## 文件

- `src/main.rs`：Rust 评分器、常驻服务的文件信箱和协议。
- `src/correction.rs`：青简 core 纠正查询、候选提示、接受/撤销音节对。
- `rime/qingjian_rerank.lua`：Rime Lua filter。读取上下文，请求服务，应用
  重排/纠错，发送已接受提示的反馈。
- `install.ps1` / `uninstall.ps1`：安装、备份、计划任务、部署与卸载。
- `test/rime_test_driver.cc`：直接调用 librime API 的测试驱动。
- `REQUIREMENTS.md`：需求原文依据和实现边界。
- `weasel/`：小狼毫外观快照、深浅两套 `中/英/拼` 图标及换色脚本。
- `habits.ps1`：手工编辑个人敲错表的 PowerShell 工具。
- `examples/inspect_model.rs`：读通变上下文上限并测不同上文字数的探针。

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
  ├─ 常驻 CharScorer：<assets>\hanzhang-tongbian-small.qjm
  └─ 常驻 qingjian_core::Engine + FrequencyLearner
       ├─ 只读：<assets>\data\generated\dict.qj / english.qj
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

安装器从 Weasel 的
`HKLM\SOFTWARE[\\WOW6432Node]\Rime\Weasel` 注册表项自动找 `WeaselRoot` 和
`RimeUserDir`，把 helper、两套模型/词典和运行数据直接装到
**`<WeaselRoot>\qingjian-rime`**。本机即
`D:\Tool\RimeWeasel\weasel-0.17.4\qingjian-rime`，不再放到单独的
`%LOCALAPPDATA%\QingjianRime`。`-WeaselRoot`、`-WeaselUserData`、
`-InstallHome` 仍可覆盖自动检测，构建产物不在默认位置时传 `-HelperPath`。

首次安装从本机 Qingjian 目录导入三个只读资产：Tongbian 模型来自
`%LOCALAPPDATA%\Qingjian\downloads\models`，`dict.qj` / `english.qj` 来自
`D:\Tool\Qingjian`。安装器把它们复制到 `<WeaselRoot>\qingjian-rime\assets`，
之后 helper 和计划任务只指向这里；**Qingjian 安装程序和下载目录不是运行时
依赖**。已有自包含资产时，即使 Qingjian 源目录已删，`install.ps1` 仍可重装
helper；要重新从 Qingjian 覆盖资产加 `-RefreshAssets`。

Rime 的 Lua filter 没有安装目录 API，缺省仍读
`%LOCALAPPDATA%\QingjianRime\run`。安装器把 `%LOCALAPPDATA%\QingjianRime`
做成指向 `<WeaselRoot>\qingjian-rime` 的目录联接（junction），旧路径和 Lua
缺省都因此落到 Weasel 目录里的真实文件上。卸载时只删属于自己的联接。
本机在 13:23 左右完成迁移，旧真实目录已由联接替换，真实文件全在 Weasel 树。

要把项目里的外观快照一起装到新目录或新机器，加
`-AppearancePath .\weasel\weasel.custom.yaml`。不传时不会覆盖现有外观。
本机已修好的外观就是 `weasel/weasel.custom.yaml`，原因和验证见
`weasel/README.md`：删除了覆盖浅色配置的重复 `style/color_scheme`，
并把 `display_tray_icon` 设为 `true`。改完外观后要重新
`WeaselDeployer /deploy` 并重启 `WeaselServer.exe`。

安装程序做这些事：

1. 复制 helper 到 `<WeaselRoot>\qingjian-rime\bin`，把模型和两个词典复制到
   `<WeaselRoot>\qingjian-rime\assets` 并写 `SHA256SUMS.txt`，运行时数据放
   `<WeaselRoot>\qingjian-rime\run`。缺省时建立上面的
   `%LOCALAPPDATA%\QingjianRime` 目录联接。
2. 注册当前用户的登录计划任务 `QingjianRimeHelper`：任务运行
   `wscript.exe //nologo start-helper.vbs`，VBS 用隐藏窗口启动
   `cmd ... >> server.log 2>&1` 下的 helper。`run-helper.ps1` 保留作手动调试。
3. 备份并替换 `UserData\lua\qingjian_rerank.lua`；在
   `UserData\rime_ice.custom.yaml` 的 `patch` 里追加 `engine/filters/+`。
   备份在 `<WeaselRoot>\qingjian-rime\backup\<时间>`。
4. 调用 `WeaselDeployer.exe /deploy`。

要从“依赖 Qingjian”的原安装升级到自包含版本，运行一次：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 `
  -RefreshAssets -HelperPath .\target\release\qingjian-rerank.exe
```

本机 `2026-12-30` 已执行：资产和运行目录迁到 Weasel 目录，计划任务改用
`weasel-0.17.4\qingjian-rime\start-helper.vbs`，helper 进程也从该目录运行；
实际学习表保留，新路径查询返回相同的 4 条个人敲错对。传入不存在的
Qingjian 源路径仍能重装并启动 helper。这是随 Weasel 安装目录分发、由小狼毫
启动计划任务拉起的同目录组件；helper 仍是独立进程，不是编进
`WeaselServer.exe` 内存。

### 2026-12-30 14:06：修掉登录后弹出的终端窗口

重启后计划任务原来直接用 `powershell.exe -WindowStyle Hidden`。本机把
Windows Terminal 设为默认终端后，Windows 会把 PowerShell 交给
WindowsTerminal 显示，`-WindowStyle Hidden` 不再隐藏窗口，于是登录后出现
一个显示 PowerShell 的终端窗口，任务仍处于 Running。这是计划任务启动方式
的问题，不是 helper 弹的窗口。

现改为 GUI 子系统的 `wscript.exe` 执行 `start-helper.vbs`，脚本用
`WScript.Shell.Run(..., 0, False)` 隐藏启动 `cmd` 与 helper 并把日志重定向到
`server.log`。计划任务 Action 现在是 `wscript.exe`；任务 Run 后变 Ready，
helper 仍在运行。已模拟 `Start-ScheduledTask` 重启，`WindowsTerminal.exe`
进程数为 0，helper 20 ms 内返回 `nihooma` 提示。旧 PowerShell 方式不再由
计划任务使用。

关闭纠错、保留重排和已学记录：

```powershell
New-Item -ItemType File "D:\Tool\RimeWeasel\weasel-0.17.4\qingjian-rime\run\corrections.off" -Force
Remove-Item "D:\Tool\RimeWeasel\weasel-0.17.4\qingjian-rime\run\corrections.off"
```

手工调整“输入习惯”（敲错对）。例如把 `gan → guan` 设为 5 次、列出、再删掉：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\habits.ps1 -List
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\habits.ps1 -Set -Typed gan -Intended guan -Count 5
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\habits.ps1 -Remove -Typed gan -Intended guan
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\habits.ps1 -OpenFiles
```

`-List` 显示存储次数、按 90 天半衰期算出的当前有效次数和最近使用日。
`-OpenFiles` 打开 `user-typos.tsv` 与 `user-typos-days.tsv`；改完保存即可，
下次按键时 helper 自动重载。普通“词”的置顶不在这个表里：Rime 自己的
`custom_phrase.txt`（`词<TAB>编码<TAB>权重`）在重新部署后生效，Rime 自动学习
的词仍在 `rime_ice.userdb`；不要手改二进制 userdb。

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
| `QJ_RERANK_ROOT` | `%LOCALAPPDATA%\QingjianRime\run`（目录联结到内置 run） | spool 与学习目录覆盖 |
| `QJ_RERANK_TIMEOUT_MS` | 50 | 每个按键等待回复的墙钟上限 |
| `QJ_RERANK_CONTEXT_SECONDS` | 60 | 上文失效秒数，0 关闭 |
| `QJ_RERANK_CONTEXT_MAX` | 64 | 上文最多保留的字符数（模型上限就是 64） |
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
nihaoshijie -> 你好世界 > 你好 > 👋 > 拟好 > 你            （纯语义重排，无 ✓）
nihoashijie -> 你好世界(✓) > 你好时节(✓) > 你好师姐(✓) > 你好 > 👋
nihooma -> 你好吗(✓) > 你好忙(✓) > 你好(✓) > 霓虹哦吗 > 霓虹
mingtain -> 明天(✓) > 明天就(✓) > 明天去(✓) > 名太难 > 命题
meiganxi -> 没干系 > 没关系(✓) > 美感 > 没敢 > 没干
zhege -> 这个 > 这歌 > 着 > 这 > 者
hello -> hello > 和来咯 > 合理了 > 何莉莉 > 何洛洛
nhsj / wmjt -> 正常候选，filter 日志中没有纠错提示
```

`meiganxi` 的原首选仍第一，`没关系` 只来自青简 core 排在前两位的
`gan → guan` 敲错边。`corrections.off` 存在时，`nihooma` 回到普通 Rime 结果
（首选 `霓虹哦吗`），没有 `✓` 标记；删除文件后恢复。`nihaoshijie` 的
`你好世界` 来自通变语义重排，没有任何音节对被改写，所以不标 `✓`。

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
6 passed
```

覆盖请求解析、响应序列化、整段纠正写/退音节对、可读输入不整段纠正、
敲错边只在前两位出现、长度/字母守卫，以及“同音节语义重排不标纠错”。

`habits.ps1` 的 `-Set`、`-List`、`-Remove` 在临时 runtime 实测通过；写入后
下一次查询日志出现 `reloaded edited habit tables`，无需重启 helper。

### 延迟

26 次真实 Rime filter 请求（`shiyanshi`、`meiganxi`、`nihooma` 等混合）在
`QJ_RERANK_TIMEOUT_MS=80` 下的日志：等待回复 min 3 ms、平均 9.2 ms、max 21 ms。
带上下文的四个 `shiyanshi` 前缀请求为 22–28 ms。服务第一次加载模型约
105–135 ms；此前同步原型同一个 `shiyanshi` 要 7.6 秒。

## 本轮研究结论

### 上下文多长

`examples/inspect_model.rs` 读到的本机 Tongbian 模型配置是
`context=128`、`input_spec.context_chars=64`。源码
`qingjian-neural/src/hanzhang/p2c.rs` 的 `p2c_prefix_with_mode` 用
`.take(room.min(spec.context_chars))`，即最多只取光标前 64 个字符，多给的
部分被截掉。实测传 0/8/16/32/48/60/64/96/128 字：前 48 字内中位约 9–17 ms，
64 以后耗时持平（已被截断），并不增加有效上下文。故默认值从 60 改成
**64**：刚好用满模型训练上限；60 也几乎等价，只少 4 字，没有必要更短或更长。

### 通变和知意·高精能不能合

如果你指的是已下载的知意·高精（`zhiyi-pumpkin`），结论是：**做门控/集成可以，
直接合并权重不行，青简自身也没有同时开两个。**

- 青简配置 `LocalModel` 是二选一枚举，说明明确写“两个只开一个”；文档的
  5000 句表里通变与知意·高精也是互斥选项（首选率 64.4% 对 72.2%）。
- 两者训练目标不同。通变按拼音逐字生成、适合词库外新词和中英混输；知意
  高精在词库候选整句上结合前文选择（约 256 tokens 上下文，约 194 MB）。
  通变给我们逐候选 `log P`，知意给逐候选选择 logits，量纲不同，直接相加
  没有依据。
- 可行路线是在我们的 helper 里做**可选集成**：保留通变做生成/纠错，另加载
  知意高精，对对齐到同一音节序列的 Rime 前 K 候选做校准加权，低置信度或
  对齐失败回退到当前通变路径。代价是额外约 200 MB 模型和官方 Windows
  每键中位约 30 ms；50 ms 总预算要重新量。权重必须用带前文的离线样本
  调，不能现在拍一个 0.5 开箱即用。本轮未启用该实验模式，默认仍是通变。

### 外观和托盘

`weasel/weasel.custom.yaml` 删除了重复的 `style/color_scheme` 覆盖，并把
`display_tray_icon` 设为 true；重部署后 Rime API 读回的有效配置是
`color_scheme=microsoft_light`、`color_scheme_dark=microsoft_dark`、
`display_tray_icon=1`。但按钮存在不等于图标颜色正确，上次还把 TSF 任务栏
输入指示的名称误当成独立 Weasel 托盘项。当前 `theme-zhong/ying/pin.ico`
已经换为由官方 MiSans ExtraLight 渲染的图标，浅色任务栏用黑色 light 变体哈希，
并由 Auto Dark Mode 的脚本在每次浅/深切换时调用 `weasel/ThemeIcons.ps1`。
旧微软风格图标已移出活动目录和仓库，备份与 MiSans 许可见 `weasel/README.md`。

## 未达到的要求和边界

- **不是异步刷新。** Lua filter 仍在按键处理线程里忙等文件回复；它只是把
  每次等模型的时间限制在 50 ms，超时就保留原候选。因此实测延迟已可用，
  但不满足 `REQUIREMENTS.md` 的“完全不阻塞按键、停键后后台打分再刷新”。
  要做真正异步，需要在 librime/Weasel 里加入任务回调和 UI 重绘，不是这版
  Lua 过滤器能补上的。
- **没有读宿主周围文本。** Rime Lua filter 只能拿 `commit_history` 的上屏
  文字作为退回上下文；不能获得游戏或任意应用光标前的真实全文。上文 64 个字符
  失效；`client_app` 改变时丢弃旧上文的引用，但同一个应用内换输入框不一定
  能识别。私密/密码框也没有检测能力；不要在这类输入框使用本实验过滤器。
  默认调试日志不开启；打开 `QJ_RERANK_LOG` 会把候选和 keys 写盘。
- **纠错是候选层接入，不是 Rime 词图重排。** 它从青简 core 取整段纠正或
  前两位敲错边，把中文候选插入 Rime 候选流；不会改 Rime 的解析路径，所以
  看不到青简 preedit 里的划改标记，只在 comment 中显示小角标 `✓`。双拼、五笔、
  非白名单方案不做。未做全量语料评测，“正常输入不误纠”的证据是上面的
  核心样例、守卫测试和上游 core 的规则，不是穷尽证明。
- **敲错记忆的撤销是近似。** filter 只观察 Rime 未处理的 Backspace，并在
  下一次上屏文本不同后发送撤回；同一个应用里删掉的如果不是刚刚接受的
  纠正，或用户用 Ctrl+Backspace 等不同方式删除，可能得到不同结果。青简
  上游的 `note_backspace`/重选逻辑比这段 Lua 更完整。
- **模型权重没有进入 Git 仓库。** 本地“完整包”可以把已有 Tongbian 模型和
  两个青简词典打进 `dist/`，公开 GitHub 构建默认不含权重（见
  `DISTRIBUTION.md` 和下游许可）；本机安装已复制进
  `<WeaselRoot>\qingjian-rime\assets`。`qingjian-core`、`qingjian-learning`、
  `qingjian-neural` 固定在青简提交 `30eb85482357a8cd728f552714eb5b9be5c8348e`。

## 许可

本目录代码依赖 Qingjian（GPL-3.0-or-later），仓库 Weasel 为 GPLv3；青简
词库和模型文件可能有单独许可，仓库未包含它们。`qingjian-rerank` 用于探针
与验证，不是上游 Qingjian 或 Rime 的发布物。

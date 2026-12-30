# 小狼毫外观快照

这里保存了本机在用的 Weasel 外观设置与图标，不包含模型权重或程序二进制。

- `weasel.custom.yaml`：微软拼音深浅两套配色、字体、横排布局、行内预编辑、
  透明度和系统主题跟随。
- `rime_ice.custom.yaml`：方案图标，以及本扩展的 Rime filter 注册。
- `Icons/misans-*-light.ico` / `misans-*-dark.ico`：`中`、`英`、`拼` 三枚
  MiSans ExtraLight 图标，每个文件含 16、20、24、32、40、48 像素帧。浅色任务栏
  用黑色线条 `light`，深色任务栏用白色线条 `dark`。
- `make-misans-icons.py`：从官方 `MiSans-ExtraLight.ttf` 重新渲染这六枚图标。
  字体文件不进入仓库。
- `Icons/MiSans-LICENSE.txt`：随图标保留的许可文本。图标使用 MiSans ExtraLight
  字形渲染；MiSans 版权归北京小米移动软件有限公司，来源
  <https://hyperos.mi.com/font/download>。
- `ThemeIcons.ps1`：从 Weasel 注册表项找到安装目录和用户目录，按系统主题把
  `misans-*-<variant>.ico` 原子替换到 `theme-zhong.ico`、`theme-ying.ico`、
  `theme-pin.ico`，记录 `.theme-state`，并在实际换图后重启
  `WeaselServer.exe`，让托盘与任务栏输入指示重新载入。
- `auto-dark-mode-scripts.yaml`：Auto Dark Mode 的脚本钩子快照。

## 2026-12-30 修复

### 配色与托盘开关

- 删除了末尾重复的 `"style/color_scheme": microsoft_dark`。它覆盖了
  `style.color_scheme: microsoft_light`，导致编译后的
  `build/weasel.yaml` 里浅色和深色都是 `microsoft_dark`，系统主题切换失效。
- 将 `style.display_tray_icon` 从 `false` 改为 `true`。
- 用 `WeaselDeployer.exe /deploy` 重新生成 `build/weasel.yaml` 并重启
  `WeaselServer.exe`。Rime API 读回的有效配置：

```text
style/color_scheme=microsoft_light
style/color_scheme_dark=microsoft_dark
style/font_point=11
style/comment_font_point=10
style/display_tray_icon=1
```

### 任务栏图标对比度

上一次只凭 UI Automation 的名称匹配就宣布“找到了小狼毫按钮”，**既没有验证
图标颜色，也认错了对象**：那个含「小狼毫」的无障碍名称是 TSF 任务栏输入指示
合并了语言、图标名和提示的名称，不是独立的 Weasel 托盘项。实际当时：

- Windows 是浅色主题：`SystemUsesLightTheme=1`。
- `.theme-state` 却是 `dark`，`theme-zhong.ico`、`theme-ying.ico`、`theme-pin.ico`
  当时等于旧白色线条套件，画在浅色任务栏上。
- 已有的 `ThemeIcons.ps1` 没被自动调用：Auto Dark Mode 的 `scripts.yaml`
  仍是 `Enabled: false` 的 `cmd example`。

修复步骤：

1. 备份旧脚本和图标到
   `%LOCALAPPDATA%\QingjianRime\backup\20261230-theme-icons`。
2. 执行 `ThemeIcons.ps1 -Variant light`，记录 `applied light (source=adm)`。
   将 `%APPDATA%\AutoDarkMode\scripts.yaml` 改为调用本脚本的浅/深两个分支，
   重启 `AutoDarkModeSvc`。服务日志确认加载并在启动同步时执行：
   `ScriptHandler.Launch: running Rime icon contrast ... ThemeIcons.ps1 -Variant light`。
   今后系统切到深色传 `-Variant dark`，切回浅色传 `-Variant light`。
3. 主题换色后的颜色核对改为直接看活动文件：`theme-*-light` 变体不透明像
   素为纯黑（亮度 0），dark 变体为纯白（亮度 255）。Windows
   `NotifyIconSettings` 里的 `IconSnapshot` 只是历史缓存，Windows 不会随图标
   更换同步刷新它，因此不再拿它当验证证据。

### 字形：换成 MiSans ExtraLight

- 旧的 `ms-*.ico` 字形与微软输入法不一致，且来源不是可明确再分发的字体。
  已把活动图标换成由官方 MiSans 渲染的 `misans-*.ico`，包括 `中`、`英`、
  `拼`。已把活动目录里的旧 `ms-*.ico` 移到备份，仓库和发布包不再包含它们。
  MiSans Thin 在任务栏太小，换成同字体略粗一档的 ExtraLight。
- 源字体：官方 `MiSans.zip` 中的 `ttf/MiSans-ExtraLight.ttf`（8,283,984 字节，
  SHA-256 `319CFEC6BB7BA04603CE68AF95FBBE0DCDBBF415C26EC66BFD000C354CB51E5B`）。
  只把三个字形栅格化进 ICO，不分发字体文件。MiSans 许可要求注明使用了
  MiSans；相关说明和许可原文随 `Icons/` 保留。
- 实际部署：系统为浅色，`.theme-state=light`，三枚活动 `theme-*.ico` 分别与
  `misans-*-light.ico` SHA-256 一致；`ThemeIcons.log` 记录
  `2026-12-30 13:48:51 applied light (source=adm)`。重启并切回小狼毫后，
  实际任务栏截图的「中」「拼」已是 ExtraLight 字形。
- `ThemeIcons.ps1` 不再写死本机 D 盘路径：从
  `HKLM\SOFTWARE[\WOW6432Node]\Rime\Weasel` 读取 `InstallDir`、`WeaselRoot`、
  `RimeUserDir`，缺省才回退旧路径。换机时仍需把 `Icons/misans-*.ico`、
  `Icons/MiSans-LICENSE.txt`、`ThemeIcons.ps1` 放到各自目录。

替代的 `D:\Tool\RimeWeasel\Theme\Apply-RimeTheme.ps1` 未启用，它依赖的
`text-zhong-light.ico` 等文件不存在，不要用它来修这个问题。

## 新机器部署

- 外观：`install.ps1 -AppearancePath .\weasel\weasel.custom.yaml`。
- 图标：把 `Icons\misans-*.ico` 和 `Icons\MiSans-LICENSE.txt` 复制到
  `UserData\Icons`，把 `ThemeIcons.ps1` 放到 Weasel 安装父目录或任意位置。
- 自动换色：把 `auto-dark-mode-scripts.yaml` 复制到
  `%APPDATA%\AutoDarkMode\scripts.yaml`（按实际脚本位置修改路径），重启
  `AutoDarkModeSvc.exe`，再运行一次 `ThemeIcons.ps1` 应用当前主题。
- 生成图标：`python make-misans-icons.py --font <官方 MiSans-ExtraLight.ttf>`。

本机修复前的 `weasel.custom.yaml` 在
`%LOCALAPPDATA%\QingjianRime\backup\20261230-130237-appearance`，旧主题脚本与
旧图标在 `%LOCALAPPDATA%\QingjianRime\backup\20261230-theme-icons`，刚换下的
`ms-*.ico` 在 `%LOCALAPPDATA%\QingjianRime\backup\20261230-ms-icons`。
`%LOCALAPPDATA%\QingjianRime` 现在是指向 Weasel 安装目录内
`weasel-0.17.4\qingjian-rime` 的目录联接，旧备份仍可从该路径访问。

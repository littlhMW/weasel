# 小狼毫外观快照

这里保存了本机在用的 Weasel 外观设置与图标，不包含模型权重或程序二进制。

- `weasel.custom.yaml`：微软拼音深浅两套配色、字体、横排布局、行内预编辑、
  透明度和系统主题跟随。
- `rime_ice.custom.yaml`：方案图标，以及本扩展的 Rime filter 注册。
- `Icons/ms-*-light.ico` / `ms-*-dark.ico`：`中`、`英`、`拼` 三枚图标的黑色
  与白色两套。浅色任务栏用黑色线条 `light`，深色任务栏用白色线条 `dark`。
- `ThemeIcons.ps1`：按系统主题把 `ms-*-<variant>.ico` 原子替换到
  `theme-zhong.ico`、`theme-ying.ico`、`theme-pin.ico`，记录 `.theme-state`，
  并在实际换图后重启 `WeaselServer.exe` 让托盘与任务栏输入指示重新载入。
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
图标颜色，也认错了对象**：复核后那个含「小狼毫」的无障碍名称是 TSF 任务栏
输入指示（合并了语言、图标名和提示），不是独立的 Weasel 托盘项。独立的
`WeaselServer.exe` 托盘项是否显示在 Windows 的隐藏图标里由系统决定，不能
拿另一个控件的名字证明它可见。实际当时：

- Windows 是浅色主题：`SystemUsesLightTheme=1`。
- `.theme-state` 却是 `dark`，`theme-zhong.ico`、`theme-ying.ico`、`theme-pin.ico`
  的哈希分别等于 `ms-*-dark.ico`，即白色线条画在浅色任务栏上。
- 已有的 `ThemeIcons.ps1` 没被自动调用：Auto Dark Mode 的 `scripts.yaml`
  仍是 `Enabled: false` 的 `cmd example`。

修复步骤：

1. 备份旧脚本和图标到
   `%LOCALAPPDATA%\QingjianRime\backup\20261230-theme-icons`。
2. 执行 `ThemeIcons.ps1 -Variant light`：三枚 `theme-*.ico` 与 `ms-*-light.ico`
   哈希一致，`.theme-state` 为 `light`。`ThemeIcons.log` 记录
   `2026-12-30 13:13:17 applied light (source=adm)`。
3. 将 `%APPDATA%\AutoDarkMode\scripts.yaml` 改为调用本脚本的浅/深两个分支，
   重启 `AutoDarkModeSvc`。服务日志确认加载并在启动同步时执行：
   `ScriptHandler.Launch: running Rime icon contrast ... ThemeIcons.ps1 -Variant light`。
   今后系统切到深色会传 `-Variant dark`，切回浅色传 `-Variant light`。

本次之前和之后的 UI Automation 都能找到「小狼毫」按钮；这次额外按文件哈希和
像素亮度核对了颜色：`ms-zhong-light.ico` 等三个 light 变体的不透明像素均为
黑色（亮度 0），dark 变体为白色（亮度 255）。Windows 的
`HKCU\Control Panel\NotifyIconSettings` 中 `WeaselServer.exe` 的
`IconSnapshot` 解码后也是透明的深色「中」字形，确认托盘侧缓存已经换成
浅色主题用的图像。TSF 输入指示引用的 `theme-pin.ico` 同时与
`ms-pin-light.ico` 哈希一致。

替代的 `D:\Tool\RimeWeasel\Theme\Apply-RimeTheme.ps1` 未启用，它依赖的
`text-zhong-light.ico` 等文件不存在，不要用它来修这个问题。

## 新机器部署

- 外观：`install.ps1 -AppearancePath .\weasel\weasel.custom.yaml`。
- 图标：把 `Icons\ms-*.ico` 复制到 `UserData\Icons`，把 `ThemeIcons.ps1` 放到
  `D:\Tool\RimeWeasel\ThemeIcons.ps1`。
- 自动换色：把 `auto-dark-mode-scripts.yaml` 复制到
  `%APPDATA%\AutoDarkMode\scripts.yaml`（按实际路径修改脚本位置），重启
  `AutoDarkModeSvc.exe`，再运行一次 `ThemeIcons.ps1` 应用当前主题。

本机修复前的 `weasel.custom.yaml` 在
`%LOCALAPPDATA%\QingjianRime\backup\20261230-130237-appearance`，旧主题脚本与
图标在 `%LOCALAPPDATA%\QingjianRime\backup\20261230-theme-icons`。

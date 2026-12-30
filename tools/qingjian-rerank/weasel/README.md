# 小狼毫外观快照

这里保存了本机在用的 Weasel 外观设置，不包含模型权重或程序二进制。

- `weasel.custom.yaml`：微软拼音深浅两套配色、字体、横排布局、行内预编辑、
  透明度和系统主题跟随。
- `rime_ice.custom.yaml`：方案图标，以及本扩展的 Rime filter 注册。

## 2026-12-30 修复

- 删除了末尾重复的 `"style/color_scheme": microsoft_dark`。它覆盖了
  `style.color_scheme: microsoft_light`，导致编译后的
  `build/weasel.yaml` 里浅色和深色都是 `microsoft_dark`，系统主题切换失效。
- 将 `style.display_tray_icon` 从 `false` 改为 `true`。
- 用 `WeaselDeployer.exe /deploy` 重新生成 `build/weasel.yaml` 并重启
  `WeaselServer.exe`。

验证时 Rime API 读回的有效配置为：

```text
style/color_scheme=microsoft_light
style/color_scheme_dark=microsoft_dark
style/font_point=11
style/comment_font_point=10
style/display_tray_icon=1
```

本机 `%LOCALAPPDATA%\QingjianRime\backup\20261230-130237-appearance` 保存了
修复前的 `weasel.custom.yaml`。

新装时若要使用这份外观快照：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 `
  -AppearancePath .\weasel\weasel.custom.yaml
```

不传 `-AppearancePath` 时安装器不会覆盖已有外观。`WeaselDeployer.exe /deploy`
更新 Weasel 配置后应重启 `WeaselServer.exe`，托盘图标才会按启动时样式重建。

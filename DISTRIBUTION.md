# 分发这个魔改版

本项目是 `rime/weasel` 的 GPLv3 fork，仓库为
<https://github.com/littlhMW/weasel>，工作分支为 `experiment/qingjian-ai`。
它没有把 Rust 代码编进上游的 C++ 可执行文件；它把小狼毫原版安装器、青简
helper、模型/词典资产、Lua filter 和外观一起打包。安装后组件位于
`<WeaselRoot>\qingjian-rime`，由 `QingjianRimeHelper` 计划任务随当前用户
启动。helper 是独立进程；区别于以前的是，它不再是 `%LOCALAPPDATA%` 下的
独立程序，也不依赖 Qingjian 的安装目录。

## 包里有什么

发布 ZIP `weasel-qingjian-<version>.zip` 的根目录：

- `vendor/weasel-0.18.0.0-installer.exe`：固定版本的上游小狼毫安装器。本次
  从官方 Release 0.18.0 下载，SHA-256
  `F2EEBDC008DF4516A3392FB581885974A1AF4A66AEF8609BBDC9F7910B9943A8`。
- `bin/qingjian-rerank.exe`：Rust 7.1 MB 自包含 helper，来自
  `tools/qingjian-rerank`。
- `rime/qingjian_rerank.lua`：Rime 过滤器和纠错标记。
- `assets/`：本地完整包才有。`hanzhang-tongbian-small.qjm`、`dict.qj`、
  `english.qj`、许可和 `SHA256SUMS.txt`。**公开 CI 不打包这些权重/词典。**
- `weasel/`：外观 YAML、MiSans ExtraLight `中/英/拼` 图标及许可、主题脚本。
- `install.ps1`、`uninstall.ps1`、`habits.ps1`、说明文档。
- `Install.cmd` 与 `Install-WeaselQingjian.ps1`：双击入口；未检测到 Weasel
  时会启动包内官方安装器，等它结束后把扩展装进 Weasel 目录。

## 本地做完整分发包

在本机已有自包含资产时，PowerShell 5.1 下执行：

```powershell
cd C:\Users\littlh\Documents\deepseek-harness\default-workspace\weasel-qingjian
cd tools\qingjian-rerank
cargo build --release --locked
cd ..\..
.\tools\qingjian-rerank\package-release.ps1 `
  -Version 0.1.0 `
  -HelperPath .\tools\qingjian-rerank\target\release\qingjian-rerank.exe `
  -AssetDir 'D:\Tool\RimeWeasel\weasel-0.17.4\qingjian-rime\assets' `
  -WeaselInstaller (Join-Path $env:TEMP 'weasel-0.18.0.0-installer.exe')
```

产物是 `dist\weasel-qingjian-0.1.0.zip`。本次已经生成过一份
`dist\weasel-qingjian-0.1.0.zip`（约 65 MB）；脚本默认也会从注册表找当前
Weasel 的 `qingjian-rime\assets`。`dist/` 已被 `.gitignore` 忽略，不要把
带权重的 ZIP 提交进 Git。要上传给其他人，在 GitHub Release 页面把 ZIP
挂到 Assets；公开仓库的 Release 也可以只挂下面 CI 构建的代码包。

完整包里的模型/词典仍受各自许可约束，不能因为代码是 GPLv3 就忽略。
Qingjian 模型索引标 `GPL-3.0-or-later`，词典的条款仍需自行确认；分发给
别人前保留 `assets/LICENSES` 和 `SHA256SUMS.txt`。不要把 MiSans TTF 放进
发布包或仓库；只发由它渲染出的 ICO，并保留
`weasel/Icons/MiSans-LICENSE.txt` 和 README 里的署名。

## GitHub 上怎么发

已添加 `.github/workflows/qingjian-release.yml`，名称 `Qingjian bundle`。

- `Actions → Qingjian bundle → Run workflow`：在 `master` 或
  `experiment/qingjian-ai` 上手动运行，填 `version`。它会在 `windows-latest` 跑 Rust 测试和 release
  构建，下载并校验固定版本官方 Weasel 安装器，生成**代码包**并上传 artifact。
  勾选 `create_release` 会建一个 draft；不勾只留 artifact。
- 不设 tag push 自动触发：发布当前 draft 时会创建 `qj-v0.1.0` tag，避免
  自动工作流再为同名 tag 建一次 Release。要重新出包，手动运行 workflow；
  `create_release` 草稿带 `tag_name: qj-v0.1.0`，仍需手动 Publish 才公开。
- 公开 CI 故意没有模型、词典和 TTF：这些文件不在 Git，避免许可不明的
  二进制被自动公开。公开包首次安装需要本机已有 Qingjian，或由
  `install.ps1 -ModelPath ... -QingjianRoot ...` 导入；已经安装的自包含
  资产可直接沿用。要给别人真正的“下载即用完整包”，由你本地运行上面的
  打包命令后，把完整 ZIP 上传到 Release。上传前确认资产许可。
- 想用新版本官方 Weasel 时，改工作流里的下载 URL 和白名单 SHA-256；不要
  直接相信可变 latest。

GitHub 仓库本身就是源码和许可证：保留上游 `LICENSE.txt`、`README.md`、
`CHANGELOG.md`，在 Release 里写明基于哪个 commit/tag，并链接完整源码。
如果以后改了 Weasel 的 C++ 并分发编译产物，GPLv3 要求一并向收到程序的人
提供对应源码；本仓库的 tag/commit 即可作为来源，不要只上传 exe。
不要把它说成 Rime 官方发行版。可将仓库 About 设为
“小狼毫 + 青简本地重排与纠错实验扩展（非官方 fork）”。

## 收件人怎么装

前置条件：收件人的 Weasel 用户目录必须有 **Rime Ice（雾凇拼音）`rime_ice`** 方案，
即存在 `rime_ice.schema.yaml`、`rime_ice.dict.yaml` 及它引用的 `cn_dicts`、
`en_dicts`、`lua`、`opencc` 和 `others` 文件。本包只扩展该方案，不包含整套
Rime Ice 词库，也不把用户的 `rime_ice.userdb` 或学习记录带进发布包。空白的
官方 Weasel 不能直接使用本扩展；先按 Rime Ice 自己的说明安装并部署方案。

1. 解压 ZIP。
2. 运行 `Install.cmd`。会弹 UAC；没有安装小狼毫时先显示包内官方安装器，
   结束后自动调用 `install.ps1`，安装到检测到的 Weasel 目录。若缺 Rime Ice，
   脚本会明确报 `Rime Ice schema not found`，不会继续写配置。
3. 双击入口默认不套用作者主题，想同时套用可运行
   `Install-WeaselQingjian.ps1 -UseAppearance`。自动主题图标切换还需要
   Auto Dark Mode，配置模板在 `weasel/auto-dark-mode-scripts.yaml`；不装
   Auto Dark Mode 时仍可在深浅主题切换后手跑 `ThemeIcons.ps1`。
4. 卸载先运行包内 `uninstall.ps1`，再卸 Weasel。直接让 Weasel 卸载器删
   目录会留下计划任务。

本次已经把完整 ZIP 和 SHA-256 上传到 GitHub 的 **draft release**（`qj-v0.1.0`，
release id 503479260），没有点 Publish，所以尚未公开。GitHub Actions 的
`Qingjian bundle` 手动运行已成功，代码包 artifact 名为 `qingjian-bundle`。
确认包内容和许可后，在 Releases 页面编辑这份草稿并发布；或者删除草稿，
按上面的流程用 tag 重新触发。发布后 Release 资产摘要来自 GitHub：
校验值放在同一 draft 的 `weasel-qingjian-0.1.0.zip.sha256` 附件里。

[CmdletBinding()]
param(
  [string]$Version = "0.1.0",
  [string]$HelperPath = (Join-Path $PSScriptRoot "target\release\qingjian-rerank.exe"),
  [string]$AssetDir = "",
  [string]$WeaselInstaller = "",
  [string]$OutputDir = ""
)

$ErrorActionPreference = "Stop"
$utf8 = [System.Text.UTF8Encoding]::new($false)
$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot "..\.."))
if ([string]::IsNullOrWhiteSpace($OutputDir)) { $OutputDir = Join-Path $repoRoot "dist" }
if ([string]::IsNullOrWhiteSpace($AssetDir)) {
  $weaselRegistry = Get-ItemProperty "HKLM:\SOFTWARE\WOW6432Node\Rime\Weasel" -ErrorAction SilentlyContinue
  if (-not $weaselRegistry) { $weaselRegistry = Get-ItemProperty "HKLM:\SOFTWARE\Rime\Weasel" -ErrorAction SilentlyContinue }
  $installedAssets = if ($weaselRegistry -and $weaselRegistry.WeaselRoot) { Join-Path $weaselRegistry.WeaselRoot "qingjian-rime\assets" } else { "" }
  $legacyAssets = Join-Path $env:LOCALAPPDATA "QingjianRime\assets"
  if ($installedAssets -and (Test-Path -LiteralPath $installedAssets -PathType Container)) {
    $AssetDir = $installedAssets
  } elseif (Test-Path -LiteralPath $legacyAssets -PathType Container) {
    $AssetDir = $legacyAssets
  }
}
if (-not (Test-Path -LiteralPath $HelperPath -PathType Leaf)) {
  throw "Helper not found: $HelperPath. Build with cargo build --release --locked or pass -HelperPath."
}

$bundleName = "weasel-qingjian-$Version"
$bundleDir = Join-Path $OutputDir $bundleName
$archivePath = Join-Path $OutputDir "$bundleName.zip"
if (Test-Path -LiteralPath $bundleDir) { Remove-Item -LiteralPath $bundleDir -Recurse -Force }
New-Item -ItemType Directory -Force -Path $bundleDir, (Join-Path $bundleDir "bin"), (Join-Path $bundleDir "vendor") | Out-Null

foreach ($name in @("install.ps1", "uninstall.ps1", "habits.ps1", "README.md", "REQUIREMENTS.md")) {
  Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination (Join-Path $bundleDir $name) -Force
}
Copy-Item -LiteralPath (Join-Path $repoRoot "DISTRIBUTION.md") -Destination (Join-Path $bundleDir "DISTRIBUTION.md") -Force
Copy-Item -LiteralPath (Join-Path $PSScriptRoot "bundle-install.ps1") -Destination (Join-Path $bundleDir "Install-WeaselQingjian.ps1") -Force
Copy-Item -LiteralPath (Join-Path $PSScriptRoot "rime") -Destination (Join-Path $bundleDir "rime") -Recurse -Force
Copy-Item -LiteralPath (Join-Path $PSScriptRoot "weasel") -Destination (Join-Path $bundleDir "weasel") -Recurse -Force
Copy-Item -LiteralPath $HelperPath -Destination (Join-Path $bundleDir "bin\qingjian-rerank.exe") -Force
Copy-Item -LiteralPath (Join-Path $repoRoot "LICENSE.txt") -Destination (Join-Path $bundleDir "LICENSE.txt") -Force

$hasAssets = $false
if ($AssetDir -and (Test-Path -LiteralPath (Join-Path $AssetDir "hanzhang-tongbian-small.qjm") -PathType Leaf)) {
  Copy-Item -LiteralPath $AssetDir -Destination (Join-Path $bundleDir "assets") -Recurse -Force
  $hasAssets = $true
  $bundleAssets = Join-Path $bundleDir "assets"
  $manifest = @(
    "$((Get-FileHash -LiteralPath (Join-Path $bundleAssets 'hanzhang-tongbian-small.qjm') -Algorithm SHA256).Hash)  hanzhang-tongbian-small.qjm"
    "$((Get-FileHash -LiteralPath (Join-Path $bundleAssets 'data\generated\dict.qj') -Algorithm SHA256).Hash)  data\generated\dict.qj"
    "$((Get-FileHash -LiteralPath (Join-Path $bundleAssets 'data\generated\english.qj') -Algorithm SHA256).Hash)  data\generated\english.qj"
  )
  [IO.File]::WriteAllLines((Join-Path $bundleAssets "SHA256SUMS.txt"), $manifest, $utf8)
} else {
  New-Item -ItemType File -Path (Join-Path $bundleDir "NO_MODEL_ASSETS") | Out-Null
}

if ($WeaselInstaller -and (Test-Path -LiteralPath $WeaselInstaller -PathType Leaf)) {
  Copy-Item -LiteralPath $WeaselInstaller -Destination (Join-Path $bundleDir "vendor") -Force
}

$notes = @(
  "Weasel + Qingjian-Rime $Version"
  ""
  "Prerequisite: install Weasel and the rime_ice (Rime Ice / 雾凇拼音) schema first."
  "1. Extract this archive."
  "2. Run Install-WeaselQingjian.ps1. If Weasel is not installed, the bundled official Weasel installer is started first."
  "3. The component is installed inside <WeaselRoot>\qingjian-rime; the scheduled task QingjianRimeHelper starts its local helper."
  ""
  "Optional: pass -UseAppearance to install the bundled Weasel appearance settings."
  "If NO_MODEL_ASSETS exists, the helper is code-only: install.ps1 needs -ModelPath and -QingjianRoot once to import local assets."
  ""
  "Uninstall: run uninstall.ps1 before uninstalling Weasel."
)
[IO.File]::WriteAllLines((Join-Path $bundleDir "BUNDLE-README.txt"), $notes, $utf8)
[IO.File]::WriteAllLines((Join-Path $bundleDir "Install.cmd"), @(
  "@echo off"
  'powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install-WeaselQingjian.ps1" %*'
), [System.Text.Encoding]::ASCII)

if (Test-Path -LiteralPath $archivePath) { Remove-Item -LiteralPath $archivePath -Force }
Compress-Archive -Path $bundleDir -DestinationPath $archivePath -CompressionLevel Optimal
Write-Output "Bundle: $archivePath"
Write-Output "Assets included: $hasAssets"
Write-Output "Weasel installer included: $([bool]($WeaselInstaller -and (Test-Path -LiteralPath $WeaselInstaller)))"

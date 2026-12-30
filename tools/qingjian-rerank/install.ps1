[CmdletBinding()]
param(
  [string]$HelperPath = "",
  [string]$ModelPath = (Join-Path $env:LOCALAPPDATA "Qingjian\downloads\models\hanzhang-tongbian\hanzhang-tongbian-small.qjm"),
  [string]$QingjianRoot = "D:\Tool\Qingjian",
  [string]$WeaselUserData = "",
  [string]$WeaselRoot = "",
  [string]$Schema = "rime_ice",
  [string]$InstallHome = "",
  [string]$AssetDir = "",
  [string]$AppearancePath = "",
  [switch]$RefreshAssets,
  [switch]$NoTask,
  [switch]$NoDeploy
)

$ErrorActionPreference = "Stop"
$taskName = "QingjianRimeHelper"
$utf8 = [System.Text.UTF8Encoding]::new($false)

# Resolve a normal Weasel installation from its own registry entries. Explicit
# -WeaselRoot / -WeaselUserData values still override these for development.
$weaselRegistry = Get-ItemProperty "HKLM:\SOFTWARE\WOW6432Node\Rime\Weasel" -ErrorAction SilentlyContinue
if (-not $weaselRegistry) {
  $weaselRegistry = Get-ItemProperty "HKLM:\SOFTWARE\Rime\Weasel" -ErrorAction SilentlyContinue
}
if ([string]::IsNullOrWhiteSpace($WeaselRoot)) {
  $WeaselRoot = if ($weaselRegistry -and $weaselRegistry.WeaselRoot) { $weaselRegistry.WeaselRoot } else { "D:\Tool\RimeWeasel\weasel-0.17.4" }
}
if ([string]::IsNullOrWhiteSpace($WeaselUserData)) {
  $WeaselUserData = if ($weaselRegistry -and $weaselRegistry.RimeUserDir) { $weaselRegistry.RimeUserDir } else { "D:\Tool\RimeWeasel\UserData" }
}
if ([string]::IsNullOrWhiteSpace($InstallHome)) {
  $InstallHome = Join-Path $WeaselRoot "qingjian-rime"
}

function Require-File([string]$Path, [string]$Description) {
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
    throw "$Description not found: $Path"
  }
}

function Stop-InstalledHelper([string]$ExePath) {
  foreach ($process in @(Get-Process -Name "qingjian-rerank" -ErrorAction SilentlyContinue)) {
    try {
      if ($process.Path -and ($process.Path -ieq $ExePath)) {
        Stop-Process -Id $process.Id -Force
        try { $process.WaitForExit(5000) | Out-Null } catch {}
      }
    } catch {
      # The process may exit while we inspect it.
    }
  }
}

if (-not $HelperPath) {
  $bundledHelper = Join-Path $PSScriptRoot "bin\qingjian-rerank.exe"
  $developmentHelper = Join-Path $PSScriptRoot "target\release\qingjian-rerank.exe"
  if (Test-Path -LiteralPath $bundledHelper -PathType Leaf) {
    $HelperPath = $bundledHelper
  } elseif (Test-Path -LiteralPath $developmentHelper -PathType Leaf) {
    $HelperPath = $developmentHelper
  } else {
    throw "Build first in tools/qingjian-rerank (cargo build --release --locked) or pass -HelperPath."
  }
}

$filterSource = Join-Path $PSScriptRoot "rime\qingjian_rerank.lua"
Require-File $HelperPath "Helper"
Require-File $filterSource "Rime filter"
Require-File (Join-Path $WeaselUserData "$Schema.schema.yaml") "Rime schema"
$luaDir = Join-Path $WeaselUserData "lua"
$customPath = Join-Path $WeaselUserData "$Schema.custom.yaml"
if (-not (Test-Path -LiteralPath $luaDir -PathType Container)) {
  throw "Rime lua directory not found: $luaDir"
}

$binDir = Join-Path $InstallHome "bin"
$runDir = Join-Path $InstallHome "run"
$spoolDir = Join-Path $runDir "spool"
$learningDir = Join-Path $runDir "learning"
$backupDir = Join-Path $InstallHome ("backup\" + (Get-Date -Format "yyyyMMdd-HHmmss"))
if ([string]::IsNullOrWhiteSpace($AssetDir)) {
  $AssetDir = Join-Path $InstallHome "assets"
}
$assetDataDir = Join-Path $AssetDir "data\generated"
$assetLicenseDir = Join-Path $AssetDir "LICENSES"
foreach ($directory in @($binDir, $runDir, $spoolDir, $learningDir, $backupDir, $AssetDir, $assetDataDir, $assetLicenseDir)) {
  New-Item -ItemType Directory -Force -Path $directory | Out-Null
}

# The Rime Lua filter has no installation-directory API and historically used
# %LOCALAPPDATA%\QingjianRime\run. Keep that path as a junction to the bundled
# component when it is inside Weasel, so the Lua side needs no machine-specific
# path. An unrelated real directory at that path is left untouched.
$compatLink = Join-Path $env:LOCALAPPDATA "QingjianRime"
$installFull = [IO.Path]::GetFullPath($InstallHome).TrimEnd("\")
$compatItem = Get-Item -LiteralPath $compatLink -Force -ErrorAction SilentlyContinue
if (-not $compatItem) {
  New-Item -ItemType Junction -Path $compatLink -Target $installFull | Out-Null
} elseif ($compatItem.LinkType -eq "Junction" -and $compatItem.Target) {
  $targetFull = [IO.Path]::GetFullPath([string]$compatItem.Target[0]).TrimEnd("\")
  if ($targetFull -ine $installFull) {
    Write-Warning "$compatLink points to $targetFull, not $installFull; Lua default path will use the existing junction."
  }
} elseif ($compatItem.FullName -ine $installFull) {
  Write-Warning "$compatLink is a real directory from an older install; move data and create a junction to $installFull."
}

if (-not $NoTask) {
  $existingTask = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
  if ($existingTask) {
    Stop-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
  }
}
$helperDestination = Join-Path $binDir "qingjian-rerank.exe"
Stop-InstalledHelper $helperDestination
Copy-Item -LiteralPath $HelperPath -Destination $helperDestination -Force

# Make the helper independent of the Qingjian installation. These are the only
# three Qingjian files it accesses at runtime; copying them here lets the user
# uninstall Qingjian afterwards. Existing copies are preferred unless
# -RefreshAssets is passed, so install.ps1 still works after Qingjian is gone.
$assetModel = Join-Path $AssetDir "hanzhang-tongbian-small.qjm"
$assetDictionary = Join-Path $assetDataDir "dict.qj"
$assetEnglish = Join-Path $assetDataDir "english.qj"
# A packaged release has assets next to install.ps1. Prefer that source when
# the caller did not supply an explicit Qingjian installation.
$bundledAssets = Join-Path $PSScriptRoot "assets"
if (-not (Test-Path -LiteralPath $ModelPath -PathType Leaf) -and
    (Test-Path -LiteralPath (Join-Path $bundledAssets "hanzhang-tongbian-small.qjm") -PathType Leaf)) {
  $ModelPath = Join-Path $bundledAssets "hanzhang-tongbian-small.qjm"
}
if (-not (Test-Path -LiteralPath (Join-Path $QingjianRoot "data\generated\dict.qj") -PathType Leaf) -and
    (Test-Path -LiteralPath (Join-Path $bundledAssets "data\generated\dict.qj") -PathType Leaf)) {
  $QingjianRoot = $bundledAssets
}

function Install-Asset([string]$Source, [string]$Destination, [string]$Description) {
  $hasSource = Test-Path -LiteralPath $Source -PathType Leaf
  $hasDestination = Test-Path -LiteralPath $Destination -PathType Leaf
  if (($RefreshAssets -or -not $hasDestination) -and $hasSource) {
    Copy-Item -LiteralPath $Source -Destination $Destination -Force
    return
  }
  if (-not $hasDestination) {
    throw "$Description not found at $Destination and source is unavailable: $Source"
  }
}

Install-Asset $ModelPath $assetModel "Tongbian model"
Install-Asset (Join-Path $QingjianRoot "data\generated\dict.qj") $assetDictionary "Qingjian dictionary"
Install-Asset (Join-Path $QingjianRoot "data\generated\english.qj") $assetEnglish "Qingjian English dictionary"
$modelLicense = Join-Path (Split-Path $ModelPath -Parent) "LICENSE"
if (Test-Path -LiteralPath $modelLicense -PathType Leaf) {
  $assetModelLicense = Join-Path $assetLicenseDir "hanzhang-tongbian-LICENSE"
  if ($RefreshAssets -or -not (Test-Path -LiteralPath $assetModelLicense -PathType Leaf)) {
    Copy-Item -LiteralPath $modelLicense -Destination $assetModelLicense -Force
  }
}
$checksums = @(
  "$((Get-FileHash -LiteralPath $assetModel -Algorithm SHA256).Hash)  $assetModel"
  "$((Get-FileHash -LiteralPath $assetDictionary -Algorithm SHA256).Hash)  $assetDictionary"
  "$((Get-FileHash -LiteralPath $assetEnglish -Algorithm SHA256).Hash)  $assetEnglish"
)
[IO.File]::WriteAllLines((Join-Path $AssetDir "SHA256SUMS.txt"), $checksums, $utf8)

# Keep a PowerShell wrapper for manual, logged runs.
function Quote-Ps([string]$Value) {
  return "'" + $Value.Replace("'", "''") + "'"
}
$wrapper = @(
  '$ErrorActionPreference = "Continue"'
  '$exe = Join-Path $PSScriptRoot "bin\qingjian-rerank.exe"'
  '$log = Join-Path $PSScriptRoot "server.log"'
  "& `$exe serve $(Quote-Ps $assetModel) $(Quote-Ps $runDir) $(Quote-Ps $AssetDir) 2>> `$log"
) -join "`r`n"
$wrapperPath = Join-Path $InstallHome "run-helper.ps1"
[IO.File]::WriteAllText($wrapperPath, $wrapper + "`r`n", $utf8)

# Windows 11 hands console processes to Windows Terminal, which ignores the
# powershell.exe -WindowStyle Hidden flag. A scheduled task that started
# powershell.exe therefore left a visible terminal open after sign-in.
# wscript.exe is a GUI-subsystem process; WshShell.Run(..., 0, False) starts
# cmd/helper with a hidden window and redirects the helper log itself.
$startScriptPath = Join-Path $InstallHome "start-helper.vbs"
$helperExePath = Join-Path $binDir "qingjian-rerank.exe"
$serverLogPath = Join-Path $InstallHome "server.log"
$startScript = @(
  'Set sh = CreateObject("WScript.Shell")'
  'q = Chr(34)'
  ('sh.Run "cmd.exe /d /c " & q & q & "{0}" & q & " serve " & q & "{1}" & q & " " & q & "{2}" & q & " " & q & "{3}" & q & " >> " & q & "{4}" & q & " 2>&1" & q, 0, False' -f $helperExePath, $assetModel, $runDir, $AssetDir, $serverLogPath)
) -join "`r`n"
[IO.File]::WriteAllText($startScriptPath, $startScript + "`r`n", $utf8)

# Back up both user files before replacing anything.
$luaDestination = Join-Path $luaDir "qingjian_rerank.lua"
if (Test-Path -LiteralPath $luaDestination -PathType Leaf) {
  Copy-Item -LiteralPath $luaDestination -Destination (Join-Path $backupDir "qingjian_rerank.lua") -Force
}
if (Test-Path -LiteralPath $customPath -PathType Leaf) {
  Copy-Item -LiteralPath $customPath -Destination (Join-Path $backupDir "$Schema.custom.yaml") -Force
  $customText = [IO.File]::ReadAllText($customPath)
} else {
  $customText = "patch:`n"
}

if ($customText -notmatch "lua_filter@\*qingjian_rerank") {
  if ($customText -notmatch "(?m)^patch:\s*$") {
    throw "$customPath has no plain top-level patch: block. Add the filter manually and retry."
  }
  if ($customText -match '(?m)^\s*(?:"engine/filters/\+"|engine/filters/\+)\s*:') {
    throw "$customPath already has an engine/filters/+ item. Add lua_filter@*qingjian_rerank before uniquifier manually."
  }
  if (-not $customText.EndsWith("`n")) {
    $customText += "`n"
  }
  $customText += '  "engine/filters/+":' + "`n" + '    - lua_filter@*qingjian_rerank' + "`n"
  [IO.File]::WriteAllText($customPath, $customText, $utf8)
}
Copy-Item -LiteralPath $filterSource -Destination $luaDestination -Force

# Optional appearance snapshot. Only copied when requested, because this file
# contains personal font/layout/theme choices that a general install should not
# silently replace.
if (-not [string]::IsNullOrWhiteSpace($AppearancePath)) {
  Require-File $AppearancePath "Weasel appearance"
  $weaselCustom = Join-Path $WeaselUserData "weasel.custom.yaml"
  if (Test-Path -LiteralPath $weaselCustom -PathType Leaf) {
    Copy-Item -LiteralPath $weaselCustom -Destination (Join-Path $backupDir "weasel.custom.yaml") -Force
  }
  Copy-Item -LiteralPath $AppearancePath -Destination $weaselCustom -Force
  Write-Output "Appearance: $AppearancePath -> $weaselCustom"
}

if (-not $NoTask) {
  $user = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
  $arguments = '//nologo "' + $startScriptPath + '"'
  $action = New-ScheduledTaskAction -Execute "wscript.exe" -Argument $arguments -WorkingDirectory $InstallHome
  $trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
  $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew `
    -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
  $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
  Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger `
    -Settings $settings -Principal $principal -Force `
    -Description "Local Qingjian Tongbian and spelling correction helper for Weasel" | Out-Null
  $ready = Join-Path $runDir "server.ready"
  if (Test-Path -LiteralPath $ready) {
    Remove-Item -LiteralPath $ready -Force
  }
  Start-ScheduledTask -TaskName $taskName
  $deadline = (Get-Date).AddSeconds(10)
  while (-not (Test-Path -LiteralPath $ready) -and (Get-Date) -lt $deadline) {
    Start-Sleep -Milliseconds 200
  }
  if (-not (Test-Path -LiteralPath $ready)) {
    throw "Helper task was registered but did not become ready. Check $InstallHome\server.log."
  }
}

if (-not $NoDeploy) {
  $deployer = Join-Path $WeaselRoot "WeaselDeployer.exe"
  Require-File $deployer "WeaselDeployer"
  # WeaselDeployer is a GUI-subsystem executable. Use the .NET process API
  # directly so the /deploy argument and the real exit code are both reliable.
  $startInfo = [Diagnostics.ProcessStartInfo]::new()
  $startInfo.FileName = $deployer
  $startInfo.Arguments = "/deploy"
  $startInfo.UseShellExecute = $false
  $deployment = [Diagnostics.Process]::Start($startInfo)
  $deployment.WaitForExit()
  if ($deployment.ExitCode -ne 0) {
    throw "WeaselDeployer /deploy failed with exit code $($deployment.ExitCode)"
  }
}

Write-Output "Installed helper: $helperDestination"
Write-Output "Self-contained assets: $AssetDir"
Write-Output "Runtime directory: $runDir"
Write-Output "Filter: $luaDestination"
Write-Output "Schema patch: $customPath"
Write-Output "Backups: $backupDir"
if (-not $NoTask) {
  Write-Output "Scheduled task: $taskName (at logon, current user)"
}

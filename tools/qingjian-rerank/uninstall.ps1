[CmdletBinding()]
param(
  [string]$WeaselUserData = "D:\Tool\RimeWeasel\UserData",
  [string]$WeaselRoot = "D:\Tool\RimeWeasel\weasel-0.17.4",
  [string]$Schema = "rime_ice",
  [string]$InstallHome = (Join-Path $env:LOCALAPPDATA "QingjianRime"),
  [switch]$KeepData,
  [switch]$NoDeploy
)

$ErrorActionPreference = "Stop"
$taskName = "QingjianRimeHelper"
$utf8 = [System.Text.UTF8Encoding]::new($false)
$customPath = Join-Path $WeaselUserData "$Schema.custom.yaml"
$luaDestination = Join-Path $WeaselUserData "lua\qingjian_rerank.lua"
$helperDestination = Join-Path $InstallHome "bin\qingjian-rerank.exe"

$task = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
$ownsTask = $false
if ($task) {
  foreach ($action in @($task.Actions)) {
    if ($action.Arguments -and $action.Arguments.Contains((Join-Path $InstallHome "run-helper.ps1"))) {
      $ownsTask = $true
    }
  }
}
if ($task -and $ownsTask) {
  Stop-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
  Unregister-ScheduledTask -TaskName $taskName -Confirm:$false
}
foreach ($process in @(Get-Process -Name "qingjian-rerank" -ErrorAction SilentlyContinue)) {
  try {
    if ($process.Path -and ($process.Path -ieq $helperDestination)) {
      Stop-Process -Id $process.Id -Force
    }
  } catch {}
}

if (Test-Path -LiteralPath $customPath -PathType Leaf) {
  $text = [IO.File]::ReadAllText($customPath)
  $pattern = '(?ms)\r?\n  "engine/filters/\+":\r?\n    - lua_filter@\*qingjian_rerank\r?\n?'
  $updated = [regex]::Replace($text, $pattern, "`n")
  if ($updated -ne $text) {
    [IO.File]::WriteAllText($customPath, $updated, $utf8)
  }
}
if (Test-Path -LiteralPath $luaDestination -PathType Leaf) {
  Remove-Item -LiteralPath $luaDestination -Force
}

if (-not $KeepData -and (Test-Path -LiteralPath $InstallHome -PathType Container)) {
  # Only remove the files we installed. Backups and the install log are left.
  foreach ($relative in @("bin\qingjian-rerank.exe", "run-helper.ps1")) {
    $path = Join-Path $InstallHome $relative
    if (Test-Path -LiteralPath $path -PathType Leaf) {
      Remove-Item -LiteralPath $path -Force
    }
  }
  $runDir = Join-Path $InstallHome "run"
  if (Test-Path -LiteralPath $runDir -PathType Container) {
    Remove-Item -LiteralPath $runDir -Recurse -Force
  }
}

if (-not $NoDeploy) {
  $deployer = Join-Path $WeaselRoot "WeaselDeployer.exe"
  if (Test-Path -LiteralPath $deployer -PathType Leaf) {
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
}
Write-Output "Qingjian Rime filter removed from $Schema."
if ($task -and -not $ownsTask) {
  Write-Output "Left scheduled task $taskName alone because it belongs to another install home."
}
Write-Output "Backups under $InstallHome\backup are retained."

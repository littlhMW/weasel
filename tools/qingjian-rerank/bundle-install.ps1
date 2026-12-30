#Requires -Version 5.1
[CmdletBinding()]
param(
  [switch]$SkipWeasel,
  [switch]$UseAppearance
)

# Entry point copied to the root of the distributable ZIP as Install-WeaselQingjian.ps1.
# It installs the bundled Weasel package when no Weasel installation is found,
# then installs the Qingjian-Rime component into the detected Weasel directory.

$ErrorActionPreference = "Stop"

function Test-Administrator {
  $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
  return (New-Object Security.Principal.WindowsPrincipal($identity)).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
}

if (-not (Test-Administrator)) {
  $arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $PSCommandPath + '"'
  if ($SkipWeasel) { $arguments += ' -SkipWeasel' }
  if ($UseAppearance) { $arguments += ' -UseAppearance' }
  $elevated = Start-Process -FilePath "powershell.exe" -Verb RunAs -ArgumentList $arguments -Wait -PassThru
  exit $elevated.ExitCode
}

$registry = Get-ItemProperty "HKLM:\SOFTWARE\WOW6432Node\Rime\Weasel" -ErrorAction SilentlyContinue
if (-not $registry) { $registry = Get-ItemProperty "HKLM:\SOFTWARE\Rime\Weasel" -ErrorAction SilentlyContinue }
if (-not $registry -or -not $registry.WeaselRoot) {
  if ($SkipWeasel) { throw "Weasel is not installed and -SkipWeasel was specified." }
  $installers = @(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot "vendor") -Filter "weasel-*-installer.exe" -File -ErrorAction SilentlyContinue)
  if ($installers.Count -eq 0) { throw "No bundled Weasel installer in vendor\." }
  Write-Host "Please finish the bundled Weasel installer, then return here."
  $installerResult = Start-Process -FilePath $installers[0].FullName -Wait -PassThru
  if ($installerResult.ExitCode -ne 0) { throw "Weasel installer exited with $($installerResult.ExitCode)." }
  $registry = Get-ItemProperty "HKLM:\SOFTWARE\WOW6432Node\Rime\Weasel" -ErrorAction SilentlyContinue
  if (-not $registry) { $registry = Get-ItemProperty "HKLM:\SOFTWARE\Rime\Weasel" -ErrorAction SilentlyContinue }
  if (-not $registry -or -not $registry.WeaselRoot) { throw "Weasel was not found after the installer exited." }
}

$schemaPath = Join-Path $registry.RimeUserDir "rime_ice.schema.yaml"
if (-not (Test-Path -LiteralPath $schemaPath -PathType Leaf)) {
  throw "Rime Ice schema not found at $schemaPath. Install the rime_ice (雾凇拼音) schema into Weasel's user directory first, then rerun Install-WeaselQingjian.ps1."
}

$arguments = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", (Join-Path $PSScriptRoot "install.ps1"))
if ($UseAppearance -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot "weasel\weasel.custom.yaml"))) {
  $arguments += @("-AppearancePath", (Join-Path $PSScriptRoot "weasel\weasel.custom.yaml"))
}
& powershell.exe @arguments
exit $LASTEXITCODE

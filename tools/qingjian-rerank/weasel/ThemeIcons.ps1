#requires -Version 5.1
[CmdletBinding()]
param(
  [ValidateSet('light', 'dark')]
  [string]$Variant
)

# Keeps the Weasel taskbar icons ("中/英" mode button and "拼" IME button) in step
# with the Windows light/dark theme. Copies the matching MiSans ExtraLight ICO set
# over theme-*.ico and records the applied variant in .theme-state.
#
# Called by Auto Dark Mode (scripts.yaml) with -Variant light|dark, or run by hand
# without arguments to follow the current system theme.

$ErrorActionPreference = 'Stop'
$registry  = Get-ItemProperty 'HKLM:\SOFTWARE\WOW6432Node\Rime\Weasel' -ErrorAction SilentlyContinue
if (-not $registry) { $registry = Get-ItemProperty 'HKLM:\SOFTWARE\Rime\Weasel' -ErrorAction SilentlyContinue }
$Root      = if ($registry -and $registry.InstallDir) { $registry.InstallDir } else { 'D:\tool\RimeWeasel' }
$userData  = if ($registry -and $registry.RimeUserDir) { $registry.RimeUserDir } else { Join-Path $Root 'UserData' }
$serverDir = if ($registry -and $registry.WeaselRoot) { $registry.WeaselRoot } else { 'D:\tool\RimeWeasel\weasel-0.17.4' }
$IconDir   = Join-Path $userData 'Icons'
$StateFile = Join-Path $IconDir '.theme-state'
$LogFile   = Join-Path $Root 'ThemeIcons.log'
$ThemeKey  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'

function Write-Log {
  param([string]$Message)
  $line = '{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
  try { Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8 } catch { }
  try {
    if ((Get-Item -LiteralPath $LogFile).Length -gt 64KB) {
      $tail = Get-Content -LiteralPath $LogFile -Tail 200
      Set-Content -LiteralPath $LogFile -Value $tail -Encoding UTF8
    }
  } catch { }
}

function Get-ThemeVariant {
  $p = Get-ItemProperty -LiteralPath $ThemeKey
  if ($null -ne $p.SystemUsesLightTheme) {
    if ($p.SystemUsesLightTheme -eq 1) { return 'light' }
    return 'dark'
  }
  if ($p.AppsUseLightTheme -eq 1) { return 'light' }
  return 'dark'
}

# Replace a file without leaving the destination missing or half written:
# readers (Explorer, Weasel, the TIP icon loader) see either the old or the new ICO.
function Copy-FileAtomic {
  param([string]$Source, [string]$Destination)

  $bytes = [System.IO.File]::ReadAllBytes($Source)
  if ($bytes.Length -le 0) { throw "Source icon is empty: $Source" }

  $tmp = '{0}.tmp' -f $Destination
  [System.IO.File]::WriteAllBytes($tmp, $bytes)

  if (-not (Test-Path -LiteralPath $Destination)) {
    [System.IO.File]::Move($tmp, $Destination)
    return
  }

  for ($attempt = 0; $attempt -lt 12; $attempt++) {
    try {
      [System.IO.File]::Replace($tmp, $Destination, $null)
      return
    }
    catch {
      try {
        $stream = [System.IO.File]::Open($Destination, 'Open', 'Write', 'None')
        try {
          $stream.Write($bytes, 0, $bytes.Length)
          $stream.SetLength($bytes.Length)
        }
        finally { $stream.Dispose() }
        [System.IO.File]::Delete($tmp)
        return
      }
      catch {
        Start-Sleep -Milliseconds 150
      }
    }
  }
  throw "Could not replace $Destination (still in use)"
}
function Set-IconFiles {
  param([string]$Target)

  foreach ($name in @('zhong', 'ying', 'pin')) {
    Copy-FileAtomic -Source (Join-Path $IconDir "misans-$name-$Target.ico") `
                    -Destination (Join-Path $IconDir "theme-$name.ico")
  }
  Copy-FileAtomic -Source (Join-Path $IconDir "misans-pin-$Target.ico") `
                  -Destination (Join-Path $IconDir 'text-pin-dark.ico')
  Set-Content -LiteralPath $StateFile -Value $Target -NoNewline -Encoding ASCII
}

function Test-IconFiles {
  param([string]$Target)

  try {
    foreach ($name in @('zhong', 'ying', 'pin')) {
      $cur = (Get-FileHash -LiteralPath (Join-Path $IconDir "theme-$name.ico") -Algorithm SHA256).Hash
      $src = (Get-FileHash -LiteralPath (Join-Path $IconDir "misans-$name-$Target.ico") -Algorithm SHA256).Hash
      if ($cur -ne $src) { return $false }
    }
    $cur = (Get-FileHash -LiteralPath (Join-Path $IconDir 'text-pin-dark.ico') -Algorithm SHA256).Hash
    $src = (Get-FileHash -LiteralPath (Join-Path $IconDir "misans-pin-$Target.ico") -Algorithm SHA256).Hash
    return $cur -eq $src
  }
  catch {
    return $false
  }
}

$target = $Variant
if ([string]::IsNullOrEmpty($target)) { $target = Get-ThemeVariant }

if (Test-IconFiles $target) { return }

Set-IconFiles $target
$source = 'manual'
if ($Variant) { $source = 'adm' }
Write-Log ("applied {0} (source={1})" -f $target, $source)
# Weasel caches the tray/TIP icon when its server starts; after swapping the ICO
# files it keeps drawing the previous variant until it is restarted.
$server = Join-Path $serverDir 'WeaselServer.exe'
if (Get-Process WeaselServer -ErrorAction SilentlyContinue) {
  Stop-Process -Name WeaselServer -Force -ErrorAction SilentlyContinue
  Start-Sleep -Milliseconds 800
}
if (Test-Path -LiteralPath $server) {
  Start-Process -FilePath $server
  Start-Sleep -Milliseconds 500
}

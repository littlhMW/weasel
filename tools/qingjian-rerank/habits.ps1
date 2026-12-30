[CmdletBinding()]
param(
  [string]$RuntimeDir = "",
  [switch]$List,
  [switch]$Set,
  [switch]$Remove,
  [string]$Typed = "",
  [string]$Intended = "",
  [int]$Count = 1,
  [switch]$OpenFiles
)

# View or edit the speech-error pairs learned by the Qingjian helper. The
# helper checks file metadata before every correction query and reloads these
# two tables, so no service restart is needed after an edit.

$ErrorActionPreference = "Stop"
$utf8 = [System.Text.UTF8Encoding]::new($false)
if ([string]::IsNullOrWhiteSpace($RuntimeDir)) {
  $weaselRegistry = Get-ItemProperty "HKLM:\SOFTWARE\WOW6432Node\Rime\Weasel" -ErrorAction SilentlyContinue
  if (-not $weaselRegistry) {
    $weaselRegistry = Get-ItemProperty "HKLM:\SOFTWARE\Rime\Weasel" -ErrorAction SilentlyContinue
  }
  if ($weaselRegistry -and $weaselRegistry.WeaselRoot) {
    $RuntimeDir = Join-Path $weaselRegistry.WeaselRoot "qingjian-rime\run"
  } else {
    $RuntimeDir = Join-Path $env:LOCALAPPDATA "QingjianRime\run"
  }
}
$typosPath = Join-Path $RuntimeDir "learning\user-typos.tsv"
$daysPath = Join-Path $RuntimeDir "learning\user-typos-days.tsv"
$typosHeader = "# Qingjian personal typo table: typed<TAB>intended<TAB>count"
$daysHeader = "# Qingjian personal typo last-used day: typed<TAB>intended<TAB>unix day"

function Read-Table([string]$Path) {
  $rows = @{}
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
    return $rows
  }
  foreach ($line in [IO.File]::ReadAllLines($Path, [Text.Encoding]::UTF8)) {
    if ($line.Trim() -eq "" -or $line.StartsWith("#")) { continue }
    $fields = $line -split "`t"
    if ($fields.Count -lt 3) { continue }
    $number = 0
    if (-not [int]::TryParse($fields[2], [ref]$number)) { continue }
    $rows[$fields[0] + "`t" + $fields[1]] = $number
  }
  return $rows
}

function Write-Table([string]$Path, [string]$Header, [hashtable]$Rows) {
  $lines = @($Header)
  foreach ($key in @($Rows.Keys | Sort-Object)) {
    $lines += ($key + "`t" + [string]$Rows[$key])
  }
  $temporaryPath = $Path + ".tmp-" + [Guid]::NewGuid().ToString("N")
  [IO.File]::WriteAllLines($temporaryPath, $lines, $utf8)
  Move-Item -LiteralPath $temporaryPath -Destination $Path -Force
}

function Today-Day {
  return [long][math]::Floor(([DateTime]::UtcNow - [DateTime]::new(1970, 1, 1, 0, 0, 0, [DateTimeKind]::Utc)).TotalDays)
}

$typos = Read-Table $typosPath
$days = Read-Table $daysPath

if ($List -or (-not $Set -and -not $Remove -and -not $OpenFiles)) {
  $today = Today-Day
  $records = foreach ($key in @($typos.Keys | Sort-Object)) {
    $parts = $key -split "`t"
    $count = [int]$typos[$key]
    $day = if ($days.ContainsKey($key)) { [long]$days[$key] } else { $today }
    $age = [math]::Max(0, $today - $day)
    $effective = [math]::Round($count * [math]::Pow(2, -$age / 90.0), 2)
    [pscustomobject]@{
      Typed = $parts[0]
      Intended = $parts[1]
      Count = $count
      Effective = $effective
      LastDay = $day
      AgeDays = $age
    }
  }
  if ($records) {
    $records | Format-Table -AutoSize
  } else {
    Write-Output "No learned typo pairs in $RuntimeDir."
  }
}

if ($Set -or $Remove) {
  $Typed = $Typed.Trim().ToLowerInvariant()
  $Intended = $Intended.Trim().ToLowerInvariant()
  if ($Typed -notmatch "^[a-z]+$" -or $Intended -notmatch "^[a-z]+$") {
    throw "Both -Typed and -Intended must be lowercase ASCII syllables."
  }
  if ($Typed -eq $Intended) {
    throw "A habit needs two different syllables."
  }
  $key = $Typed + "`t" + $Intended
  if ($Remove -or $Count -le 0) {
    $typos.Remove($key)
    $days.Remove($key)
  } else {
    $typos[$key] = $Count
    $days[$key] = Today-Day
  }
  New-Item -ItemType Directory -Force -Path (Split-Path $typosPath -Parent) | Out-Null
  Write-Table $typosPath $typosHeader $typos
  Write-Table $daysPath $daysHeader $days
  Write-Output "$(if ($Remove -or $Count -le 0) { 'Removed' } else { 'Saved' }) $Typed -> $Intended. The running helper reloads on the next query."
}

if ($OpenFiles) {
  if (-not (Test-Path -LiteralPath $typosPath)) {
    New-Item -ItemType Directory -Force -Path (Split-Path $typosPath -Parent) | Out-Null
    [IO.File]::WriteAllLines($typosPath, @($typosHeader), $utf8)
    [IO.File]::WriteAllLines($daysPath, @($daysHeader), $utf8)
  }
  Start-Process notepad.exe -ArgumentList @("`"$typosPath`"", "`"$daysPath`"")
  Write-Output "Opened $typosPath and $daysPath. Save both files, then type again."
}

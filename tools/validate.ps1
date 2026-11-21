<#
.SYNOPSIS
  Export ConstructCraft projects with the EnergyPlus plugin, simulate each
  IDF with EnergyPlus and check the results.

.DESCRIPTION
  For each project: runs energyplus__export_idf, runs EnergyPlus with the
  weather file, counts the Severe, Fatal and Warning messages of
  eplusout.err (listing the kinds of warnings), and compares each zone's
  floor area in the Zone Summary of eplustbl.csv with the room's area in
  ConstructCraft (within 2 %). The run folders go under -Out; nothing is
  written into the plugin's folder. Exits with 1 when an export fails,
  EnergyPlus reports a Severe or Fatal error, or an area differs.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File tools\validate.ps1 `
    -Ccad D:\cargo-target-api2\debug\ccad.exe `
    -EnergyPlus D:\EnergyPlus-26.2.0-4bd7a1f26f-Windows-x86_64 `
    -Epw D:\EnergyPlus-26.2.0-4bd7a1f26f-Windows-x86_64\WeatherData\USA_CO_Golden-NREL.724666_TMY3.epw `
    -Out D:\ep-runs -TwoStorey house.ccad other.ccad
#>
param(
  [Parameter(Mandatory = $true)][string]$Ccad,
  [Parameter(Mandatory = $true)][string]$EnergyPlus,
  [Parameter(Mandatory = $true)][string]$Epw,
  [string]$Out = (Join-Path $env:TEMP 'energyplus-validate'),
  # Also build tests/models/two_storey.lua and validate it.
  [switch]$TwoStorey,
  [Parameter(ValueFromRemainingArguments = $true)][string[]]$Projects
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$plugin = Split-Path -Parent $PSScriptRoot
$energyplusExe = Join-Path $EnergyPlus 'energyplus.exe'
foreach ($p in @($Ccad, $energyplusExe, $Epw)) {
  if (-not (Test-Path $p)) { throw "not found: $p" }
}
New-Item -ItemType Directory -Force $Out | Out-Null

# The zone name the plugin gives a room, before it is made unique (see lib/idf.lua).
function Get-ZoneKey([string]$name) {
  $s = $name -replace '[,;]', '-' -replace '!', '.' -replace '\s+', ' '
  return $s.Trim().ToUpperInvariant()
}

$list = @()
if ($Projects) { $list += $Projects }
if ($TwoStorey) {
  $model = Join-Path $Out 'two_storey.ccad'
  if (Test-Path $model) { Remove-Item $model }
  & $Ccad --save-as $model lua (Join-Path $plugin 'tests\models\two_storey.lua') | Out-Null
  if ($LASTEXITCODE -ne 0) { throw 'building the two-storey model failed' }
  $list += $model
}
if ($list.Count -eq 0) { throw 'no projects given' }

$failed = $false
$rows = @()
foreach ($project in $list) {
  $name = [System.IO.Path]::GetFileNameWithoutExtension($project)
  $idf = Join-Path $Out "$name.idf"
  $run = Join-Path $Out $name
  Write-Host "== $name ($project)"

  $exportText = (& $Ccad --plugins $plugin -p $project run energyplus__export_idf "path=$idf") | Out-String
  if ($LASTEXITCODE -ne 0) {
    Write-Host "   export failed: $exportText"
    $failed = $true
    continue
  }
  $export = $exportText | ConvertFrom-Json
  Write-Host ("   export: {0} zones, {1} surfaces, {2} windows, {3} doors, {4} plugin warnings" -f `
      $export.zones, $export.surfaces, $export.windows, $export.doors, @($export.warnings).Count)
  foreach ($w in @($export.warnings)) {
    Write-Host ("     [{0}] {1}: {2} {3}" -f $w.severity, $w.code, $w.message, (@($w.elements) -join ','))
  }

  if (Test-Path $run) { Remove-Item -Recurse -Force $run }
  & $energyplusExe -w $Epw -d $run -r $idf | Out-Null
  $err = Join-Path $run 'eplusout.err'
  if (-not (Test-Path $err)) { Write-Host '   EnergyPlus wrote no eplusout.err'; $failed = $true; continue }
  $lines = Get-Content $err -Encoding UTF8
  $severe = @($lines | Where-Object { $_ -match '\*\* Severe  \*\*' }).Count
  $fatal = @($lines | Where-Object { $_ -match '\*\*  Fatal  \*\*' }).Count
  $warnings = @($lines | Where-Object { $_ -match '\*\* Warning \*\*' })
  Write-Host ("   EnergyPlus: {0} severe, {1} fatal, {2} warnings" -f $severe, $fatal, $warnings.Count)
  $kinds = $warnings | ForEach-Object { ($_ -replace '^.*\*\* Warning \*\*\s*', '') -replace '=.*$', '' -replace '".*$', '' } |
    Group-Object | Sort-Object Count -Descending
  foreach ($k in $kinds) { Write-Host ("     {0} x {1}" -f $k.Count, $k.Name) }
  if ($severe -gt 0 -or $fatal -gt 0) {
    $lines | Where-Object { $_ -match 'Severe|Fatal' } | Select-Object -First 10 | ForEach-Object { Write-Host "     $_" }
    $failed = $true
  }

  # Zone floor areas: EnergyPlus's Zone Summary against ConstructCraft's rooms.
  $table = Join-Path $run 'eplustbl.csv'
  $areas = @{}
  if (Test-Path $table) {
    $csv = Get-Content $table -Encoding UTF8
    $start = [Array]::IndexOf($csv, 'Zone Summary')
    if ($start -ge 0) {
      for ($i = $start + 3; $i -lt $csv.Count; $i++) {
        $cells = $csv[$i].Split(',')
        if ($cells.Count -lt 3 -or $cells[1] -eq 'Total' -or $cells[1] -eq '') { break }
        $areas[$cells[1].ToUpperInvariant()] = [double]::Parse($cells[2], [Globalization.CultureInfo]::InvariantCulture)
      }
    }
  }
  $rooms = ((& $Ccad -p $project lua (Join-Path $plugin 'tools\room_areas.lua')) | Out-String) | ConvertFrom-Json
  $worst = 0.0
  foreach ($room in @($rooms)) {
    $key = Get-ZoneKey $room.zone
    if (-not $areas.ContainsKey($key)) {
      Write-Host ("     room {0} '{1}': no zone of that name in the table" -f $room.id, $room.zone)
      continue
    }
    $diff = [Math]::Abs($areas[$key] - $room.area) / [Math]::Max($room.area, 1e-9) * 100
    $worst = [Math]::Max($worst, $diff)
    Write-Host ("     {0,-24} ConstructCraft {1,8:N2} m2   EnergyPlus {2,8:N2} m2   {3,5:N2} %" -f $room.zone, $room.area, $areas[$key], $diff)
    if ($diff -gt 2) { $failed = $true }
  }
  $rows += [pscustomobject]@{
    Project = $name; Zones = $export.zones; Surfaces = $export.surfaces; Windows = $export.windows;
    Doors = $export.doors; Severe = $severe; Fatal = $fatal; Warnings = $warnings.Count; MaxAreaDiff = ('{0:N2} %' -f $worst)
  }
}

$rows | Format-Table -AutoSize | Out-String | Write-Host
if ($failed) { Write-Host 'FAILED'; exit 1 }
Write-Host 'OK'
exit 0

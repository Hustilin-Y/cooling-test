# Пересчитать итоги уже записанного прогона (например, после сбоя или с другим окном усреднения).
param([Parameter(Mandatory)][string]$RunDir, [int]$WindowSec = 0)

. (Join-Path $PSScriptRoot 'lib\common.ps1')
. (Join-Path $PSScriptRoot 'lib\summary.ps1')

$paths = Get-KitPaths
if (-not [IO.Path]::IsPathRooted($RunDir)) { $RunDir = Join-Path $paths.Results $RunDir }
if ($WindowSec -gt 0) {
    $metaPath = Join-Path $RunDir 'meta.json'
    $m = Get-Content $metaPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $m.Settings.WindowSec = $WindowSec
    $m | ConvertTo-Json -Depth 6 | Set-Content $metaPath -Encoding UTF8
}
Invoke-RunSummary $RunDir

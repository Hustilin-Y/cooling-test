# Однократно скачивает утилиты в tools\ (нужен интернет). Сами тесты интернет не используют.
param([switch]$Force, [switch]$NoPause)

. (Join-Path $PSScriptRoot 'lib\common.ps1')
. (Join-Path $PSScriptRoot 'lib\tools.ps1')
$paths = Get-KitPaths

$failed = Install-KitTools -Force:$Force
$size = (Get-ChildItem $paths.Tools -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum / 1MB
Write-Host ''
if ($failed) { Write-Err2 "Не скачалось: $failed. Повторите запуск." }
else { Write-Ok ("Все утилиты в $($paths.Tools) ({0:N0} МБ)." -f $size) }
if (-not $NoPause) { Read-Host 'Enter — закрыть' | Out-Null }
if ($failed) { exit 1 }

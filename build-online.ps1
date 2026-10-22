# Собирает онлайн-версию для пересылки: только скрипты (~десятки КБ), утилиты качаются на ПК получателя
# во временную папку и удаляются после теста. Результат: dist\cooling-test-online.zip
param([switch]$NoPause)

. (Join-Path $PSScriptRoot 'lib\common.ps1')
$root = $PSScriptRoot
$dist = Join-Path $root 'dist'
$stage = Join-Path $dist 'cooling-test-online'
$zip = Join-Path $dist 'cooling-test-online.zip'

if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
New-Item -ItemType Directory -Force (Join-Path $stage 'lib') | Out-Null

$files = @('run-test.ps1', 'check-sensors.ps1', 'compare.ps1', 'summarize.ps1', 'cleanup.ps1',
           'run-test.bat', 'check-sensors.bat', 'compare.bat', 'cleanup.bat')
foreach ($f in $files) { Copy-Item (Join-Path $root $f) $stage }
Copy-Item (Join-Path $root 'lib\*.ps1') (Join-Path $stage 'lib')
Set-Content (Join-Path $stage 'online.flag') 'Онлайн-версия: утилиты скачиваются во временную папку и удаляются после теста.' -Encoding UTF8
Copy-Item (Join-Path $root 'README-online.txt') (Join-Path $stage 'README.txt')

New-KitZip $stage $zip 'cooling-test-online'
Remove-Item $stage -Recurse -Force

Write-Ok ("Готово: $zip ({0:N0} КБ)" -f ((Get-Item $zip).Length / 1KB))
if (-not $NoPause) { Read-Host 'Enter — закрыть' | Out-Null }

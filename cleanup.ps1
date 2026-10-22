# Аварийная уборка: закрыть FurMark/Cinebench из набора и удалить PawnIO, если его ставил набор.
param([switch]$NoPause)

. (Join-Path $PSScriptRoot 'lib\common.ps1')
. (Join-Path $PSScriptRoot 'lib\tools.ps1')
$paths = Get-KitPaths
if (-not (Test-IsAdmin)) { Write-Err2 'Нужны права администратора — запускайте cleanup.bat.'; if (-not $NoPause) { Read-Host 'Enter' | Out-Null }; exit 1 }

$root = $paths.Tools.TrimEnd('\') + '\'
Get-CimInstance Win32_Process -Filter "Name='furmark.exe' OR Name='Cinebench.exe'" |
    Where-Object { $_.ExecutablePath -and $_.ExecutablePath.StartsWith($root, [StringComparison]::OrdinalIgnoreCase) } |
    ForEach-Object { Write-Info "Закрываю $($_.Name) (PID $($_.ProcessId))"; Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

if (Test-Path $paths.PawnMarker) {
    # Онлайн-версия могла уже удалить tools — штатный деинсталлятор PawnIO нужен для чистого удаления.
    if ($paths.Online -and -not (Test-Path $paths.PawnSetup) -and (Get-PawnIoState) -eq 'installed') {
        try { [void](Install-KitTools -Only 'pawnio') } catch { Write-Warn2 "Не удалось скачать деинсталлятор PawnIO: $($_.Exception.Message)" }
    }
    Uninstall-PawnIoIfOurs
}
else {
    switch (Get-PawnIoState) {
        'absent'    { Write-Ok 'PawnIO в системе нет.' }
        'pending'   { Write-Ok 'PawnIO уже удалён, исчезнет из памяти после перезагрузки.' }
        'installed' { Write-Info 'PawnIO установлен, но не этим набором (нет маркера) — не трогаю.' }
    }
}
if ($paths.Online -and (Test-Path (Join-Path $paths.Tools 'cooling-test-tools.txt'))) {
    Remove-Item -LiteralPath $paths.Tools -Recurse -Force -ErrorAction SilentlyContinue
    if (Test-Path $paths.Tools) { Write-Warn2 "Не удалось удалить $($paths.Tools) — закройте окна теста и повторите." }
    else { Write-Ok "Скачанные утилиты удалены ($($paths.Tools))." }
}
if (-not $NoPause) { Read-Host 'Enter — закрыть' | Out-Null }

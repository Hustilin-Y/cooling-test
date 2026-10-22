# Быстрая проверка без нагрузки: какие датчики видны и какие выбраны как ключевые.
param([string]$OutFile, [switch]$NoPause, [switch]$NoDriver)

. (Join-Path $PSScriptRoot 'lib\common.ps1')
. (Join-Path $PSScriptRoot 'lib\tools.ps1')
$weInstalled = $false
$computer = $null
$paths = Get-KitPaths
$alreadyHad = $true
try {
    if ($paths.Online) {
        Assert-OnlineReady 100
        $alreadyHad = Test-KitTool 'lhm'
        [void](Install-KitTools -Only 'lhm', 'pawnio')
    }
    if (-not (Test-IsAdmin)) { Write-Warn2 'Нет прав администратора — датчики CPU и материнской платы будут недоступны.' }
    elseif (-not $NoDriver) { $weInstalled = Install-PawnIoTemporary }

    $computer = Open-Hardware
    Update-Hardware $computer
    Start-Sleep -Milliseconds 1100
    Update-Hardware $computer
    $sensors = Get-SensorList $computer
    $keys = Find-KeySensors $sensors

    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("Ключевые датчики (найдено по типу и ключевым словам):")
    foreach ($k in $keys.Keys) {
        $s = $keys[$k]
        if ($s) { $lines.Add(('  {0,-20} = {1,8} {2,-4} <- {3}' -f $k, (Format-Num (Get-SensorValue $s)), $s.Unit, $s.Column)) }
        else { $lines.Add(('  {0,-20} = НЕ НАЙДЕН' -f $k)) }
    }
    $lines.Add('')
    $lines.Add("Все датчики ($($sensors.Count)):")
    foreach ($s in $sensors) { $lines.Add(('  [{0,-11}] {1,-60} {2,10}' -f $s.HwType, $s.Column, (Format-Num (Get-SensorValue $s)))) }

    $lines | ForEach-Object { Write-Host $_ }
    if ($OutFile) { $lines | Set-Content -Path $OutFile -Encoding UTF8 }
    $missing = @($keys.Keys | Where-Object { -not $keys[$_] -or $null -eq (Get-SensorValue $keys[$_]) })
    if ($missing) { Write-Warn2 ("Не найдены или без значения: " + ($missing -join ', ')) } else { Write-Ok 'Все ключевые датчики найдены и читаются.' }
} catch {
    Write-Err2 $_.Exception.Message
    if ($OutFile) { "ERROR: $($_ | Out-String)" | Add-Content -Path $OutFile -Encoding UTF8 }
} finally {
    if ($computer) { try { $computer.Close() } catch { } }
    if ($weInstalled) { Uninstall-PawnIoIfOurs }
    # Онлайн: удаляем, только если утилиты скачала эта проверка (а не оставлены для прогона after).
    if ($paths.Online -and -not $alreadyHad) { Remove-KitToolsAfterExit }
}
if (-not $NoPause) { Read-Host 'Enter — закрыть' | Out-Null }

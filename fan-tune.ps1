# Interactive fan duty tuner: set one motherboard fan header's PWM duty by ear, then carry it into BIOS Q-Fan.
# Run as administrator. Up/Down = +/-5 %, Left/Right = +/-1 %, Q = quit (control goes back to the board).
# The board also takes over on Ctrl+C, on closing the window, at -MaxCpuTemp and when the CPU temperature is lost.
# Killing the process skips all of that: reboot to give control back.
param(
    [int]$Fan = 1,
    [ValidateRange(0, 100)][int]$Start = 40,
    [ValidateRange(0, 100)][int]$MinDuty = 20,   # this may be the CPU fan, so going lower must be explicit
    [ValidateRange(50, 100)][double]$MaxCpuTemp = 80
)

. (Join-Path $PSScriptRoot 'lib\common.ps1')
. (Join-Path $PSScriptRoot 'lib\tools.ps1')

$LostSec = 5

if (-not (Test-IsAdmin)) { Write-Err2 'Run as administrator: motherboard fans need it.'; Read-Host 'Enter to close' | Out-Null; exit 1 }
$weInstalled = $false
$computer = $null
$ctrl = $null
try {
    $weInstalled = Install-PawnIoTemporary
    $computer = Open-Hardware
    Update-Hardware $computer
    $sensors = @(Get-SensorList $computer)
    $board = @($sensors | Where-Object { $_.HwType -eq 'Motherboard' -and $_.Name -eq "Fan #$Fan" })
    $ctrlEntry = $board | Where-Object { $_.Type -eq 'Control' } | Select-Object -First 1
    $rpmEntry = $board | Where-Object { $_.Type -eq 'Fan' } | Select-Object -First 1
    if (-not $ctrlEntry -or -not $ctrlEntry.Sensor.Control) { throw "Fan #$Fan has no controllable output." }
    $cpuEntry = (Find-KeySensors $sensors)['CPU Package']
    if (-not $cpuEntry -or -not ((Get-SensorValue $cpuEntry) -gt 0)) { throw 'CPU temperature is not readable, tuning a fan blind is not safe.' }

    $ctrl = $ctrlEntry.Sensor.Control
    Register-CloseAction ([Delegate]::CreateDelegate([Action], $ctrl, 'SetDefault'))

    $duty = [math]::Max($MinDuty, $Start)
    $applied = -1
    $lastTempAt = Get-Date
    Write-Ok "Fan #$Fan under manual control. Up/Down +/-5 %, Left/Right +/-1 %, Q = quit. Minimum $MinDuty %, stops at CPU $MaxCpuTemp C."
    while (-not (Test-ConsoleClosing)) {
        if ($duty -ne $applied) { $ctrl.SetSoftware([single]$duty); $applied = $duty }
        $until = (Get-Date).AddSeconds(1)
        $key = $null
        while ((Get-Date) -lt $until -and -not $key) {
            if ([Console]::KeyAvailable) { $key = [Console]::ReadKey($true).Key } else { Start-Sleep -Milliseconds 50 }
        }
        Update-Hardware $computer
        $temp = Get-SensorValue $cpuEntry
        if ($temp -gt 0) { $lastTempAt = Get-Date }
        elseif (((Get-Date) - $lastTempAt).TotalSeconds -ge $LostSec) { throw 'CPU temperature is lost.' }
        if ($temp -ge $MaxCpuTemp) { throw "CPU reached $(Format-Num $temp) C (limit $MaxCpuTemp C)." }

        $rpm = if ($rpmEntry) { Get-SensorValue $rpmEntry } else { $null }
        $r = if ($null -ne $rpm) { '{0,5:N0} RPM' -f $rpm } else { '   ? RPM' }
        Write-Host ("`r  duty {0,3} %   {1}   CPU {2,5} C      " -f $duty, $r, (Format-Num $temp)) -NoNewline
        switch ($key) {
            'UpArrow'    { $duty = [math]::Min(100, $duty + 5) }
            'DownArrow'  { $duty = [math]::Max($MinDuty, $duty - 5) }
            'RightArrow' { $duty = [math]::Min(100, $duty + 1) }
            'LeftArrow'  { $duty = [math]::Max($MinDuty, $duty - 1) }
            'Q'          { Write-Host ''; Write-Ok "Last duty: $duty %  ($r)"; return }
        }
    }
} catch {
    Write-Host ''
    Write-Err2 $_.Exception.Message
} finally {
    if ($ctrl) {
        try { $ctrl.SetDefault(); Write-Ok 'Control is back to the board.' }
        catch { Write-Err2 "Could not give control back: $($_.Exception.Message). Reboot the PC now." }
    }
    if ($computer) { try { $computer.Close() } catch { } }
    if ($weInstalled) { Uninstall-PawnIoIfOurs }
    Read-Host 'Enter to close' | Out-Null
}

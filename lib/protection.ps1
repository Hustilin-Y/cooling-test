# Thermal guard: decides when the load must stop. No side effects, so it can be tested on recorded data.
# Requires lib\common.ps1.

# Which key sensors protect the part that a phase loads.
$script:GuardNodes = @{
    furmark   = @{ Title = 'видеокарты'; Keys = @('GPU Core', 'GPU Hot Spot'); Main = 'GPU Core' }
    cinebench = @{ Title = 'процессора'; Keys = @('CPU Package', 'CPU Core Max'); Main = 'CPU Package' }
}
$script:GuardOverSec = 5      # a single spike is often a misread, so a limit must hold for this long
$script:GuardLostSec = 5
$script:GuardFrozenSec = 30   # power, clocks and voltage never stay identical this long under load

function New-ThermalGuard($keys, $sensors, $limits) {
    @{ Keys = $keys; Sensors = @($sensors); Limits = $limits; OverSince = @{}; LostSince = @{}; Snapshot = @{}; SnapshotSince = @{}; Unguarded = @{} }
}

# True if at least one temperature of the loaded part can be read right now.
function Test-GuardSensor($guard, [string]$phase) {
    foreach ($k in $script:GuardNodes[$phase].Keys) {
        # A failed read may come back as 0, so only a positive temperature counts.
        if ($guard.Keys[$k] -and (Get-SensorValue $guard.Keys[$k]) -gt 0) { return $true }
    }
    $false
}

# All readings of the device that owns the main sensor. Load is left out: Windows reports it even without the driver.
# Empty if there is no power reading: temperatures alone can honestly stay the same for a long time.
function Get-GuardSnapshot($guard, [string]$phase) {
    $main = $guard.Keys[$script:GuardNodes[$phase].Main]
    if (-not $main) { return '' }
    $own = @($guard.Sensors | Where-Object { $_.HwId -eq $main.HwId -and $_.Type -ne 'Load' })
    if (-not @($own | Where-Object { $_.Type -eq 'Power' -and (Get-SensorValue $_) }).Count) { return '' }
    ($own | ForEach-Object { Format-Num (Get-SensorValue $_) 4 }) -join '|'
}

# Call after every sensor update. $now is seconds since the test started. Returns the stop reason or $null.
function Test-ThermalGuard($guard, [string]$phase, [double]$now) {
    foreach ($k in $guard.Limits.Keys) {
        $v = if ($guard.Keys[$k]) { Get-SensorValue $guard.Keys[$k] } else { $null }
        if ($null -eq $v -or $v -lt $guard.Limits[$k]) { $guard.OverSince.Remove($k); continue }
        if (-not $guard.OverSince.ContainsKey($k)) { $guard.OverSince[$k] = $now }
        if ($now - $guard.OverSince[$k] -ge $script:GuardOverSec) {
            return "перегрев: $k $(Format-Num $v) C, предел $(Format-Num $guard.Limits[$k] 0) C"
        }
    }

    if (-not $script:GuardNodes.ContainsKey($phase) -or $guard.Unguarded.ContainsKey($phase)) { return $null }
    $title = $script:GuardNodes[$phase].Title

    if (Test-GuardSensor $guard $phase) { $guard.LostSince.Remove($phase) }
    else {
        if (-not $guard.LostSince.ContainsKey($phase)) { $guard.LostSince[$phase] = $now }
        if ($now - $guard.LostSince[$phase] -ge $script:GuardLostSec) { return "потеряны датчики температуры $title" }
    }

    $snap = Get-GuardSnapshot $guard $phase
    if (-not $snap -or -not $guard.Snapshot.ContainsKey($phase) -or $guard.Snapshot[$phase] -ne $snap) {
        $guard.Snapshot[$phase] = $snap
        $guard.SnapshotSince[$phase] = $now
    } elseif ($now - $guard.SnapshotSince[$phase] -ge $script:GuardFrozenSec) {
        return "показания $title не меняются $($script:GuardFrozenSec) с, датчики зависли"
    }
    $null
}

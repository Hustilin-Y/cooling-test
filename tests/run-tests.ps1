# Tests on prepared data. No load, driver, fan control or admin rights. Works in a temp folder that it removes at the end.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'lib\common.ps1')
. (Join-Path $root 'lib\tools.ps1')
. (Join-Path $root 'lib\protection.ps1')
. (Join-Path $root 'lib\summary.ps1')

$script:Failed = 0
$script:Passed = 0
function Assert-Equal([string]$name, $expected, $actual) {
    if ("$expected" -ceq "$actual") { $script:Passed++ }
    else { $script:Failed++; Write-Host "FAIL $name`n  expected: $expected`n  actual:   $actual" -ForegroundColor Red }
}

$tmp = Join-Path ([IO.Path]::GetTempPath()) "cooling-test-tests-$PID"
New-Item -ItemType Directory -Force $tmp | Out-Null
try {
    # ---- names and numbers ----
    Assert-Equal 'safe name: brackets and spaces' 'before-1' (Get-SafeName 'before [1]')
    Assert-Equal 'safe name: trailing dot' 'after' (Get-SafeName 'after.')
    Assert-Equal 'safe name: nothing left' 'run' (Get-SafeName '[]')
    & {
        [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]'ru-RU'
        Assert-Equal 'number format does not depend on locale' '1.50' (Format-Num 1.5 2)
        Assert-Equal 'number parsing does not depend on locale' '1.50' (Format-Num (ConvertTo-NullableDouble '1.5') 2)
    }
    $st = Get-Stats @(1.0, $null, 3.0)
    Assert-Equal 'stats skip empty values' '2 3 1 2' "$($st.Avg) $($st.Max) $($st.Min) $($st.Count)"

    # ---- native tools ----
    Assert-Equal 'stderr of a native tool is not an exception' 3 (Invoke-Quiet 'cmd.exe' @('/c', 'echo boom 1>&2 & exit 3'))

    # ---- removal command ----
    $errors = $null
    [void][Management.Automation.Language.Parser]::ParseInput((Get-RemovalCommand "C:\Users\O'Brien x\tools" 1), [ref]$null, [ref]$errors)
    Assert-Equal 'removal command with an apostrophe parses' 0 @($errors).Count
    $victim = Join-Path $tmp "it's a folder"
    New-Item -ItemType Directory $victim | Out-Null
    & ([scriptblock]::Create(((Get-RemovalCommand $victim 0) -replace '^Wait-Process.*?; Start-Sleep -Seconds 2; ', '')))
    Assert-Equal 'removal command deletes the folder' $false (Test-Path -LiteralPath $victim)

    # ---- tool files ----
    $tool = Join-Path $tmp 'tool'
    New-Item -ItemType Directory (Join-Path $tool 'sub') | Out-Null
    Set-Content (Join-Path $tool 'a.exe') 'a'; Set-Content (Join-Path $tool 'sub\b.dll') 'b'; Set-Content (Join-Path $tool 'conf.xml') 'x'
    $h = @{ 'a.exe' = (Get-FileHash (Join-Path $tool 'a.exe')).Hash; 'sub/b.dll' = (Get-FileHash (Join-Path $tool 'sub\b.dll')).Hash }
    Assert-Equal 'untouched tool' $true (Test-ToolFiles $tool $h)
    Set-Content (Join-Path $tool 'conf.xml') 'changed'
    Assert-Equal 'changed settings are fine' $true (Test-ToolFiles $tool $h)
    Set-Content (Join-Path $tool 'version.dll') 'evil'
    Assert-Equal 'extra dll' $false (Test-ToolFiles $tool $h)
    Remove-Item (Join-Path $tool 'version.dll'); Set-Content (Join-Path $tool 'sub\b.dll') 'c'
    Assert-Equal 'changed dll' $false (Test-ToolFiles $tool $h)
    Remove-Item (Join-Path $tool 'sub\b.dll')
    Assert-Equal 'missing dll' $false (Test-ToolFiles $tool $h)
    Assert-Equal 'missing folder' $false (Test-ToolFiles (Join-Path $tmp 'none') $h)
    foreach ($it in $script:ToolItems) { Assert-Equal "hash list covers $($it.Id)" $true ((Get-ToolHashes $it.Dest).ContainsKey($it.Check)) }

    # ---- folder permissions ----
    $acl = New-AdminOnlyAcl
    Assert-Equal 'admin-only permissions' $true (Test-AdminOnlyAcl $acl)
    $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule((New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-545'), 'Write', 'Allow')))
    Assert-Equal 'users can write' $false (Test-AdminOnlyAcl $acl)
    Assert-Equal 'folder of a normal user' $false (Test-AdminOnlyAcl (Get-Item $tmp).GetAccessControl())

    # ---- log ----
    $log = Join-Path $tmp 'run.log'
    [IO.File]::WriteAllText($log, "**********************`r`nUsername: PC\bob`r`nHost Application: x`r`n**********************`r`nkit: $env:USERPROFILE\kit`r`n**********************`r`nend`r`n")
    Hide-LogIdentity $log
    Assert-Equal 'log without the account' "kit: %USERPROFILE%\kit`r`n**********************`r`nend`r`n" ([IO.File]::ReadAllText($log))

    # ---- thermal guard ----
    function New-Entry([string]$type, [string]$hw, $value) { [pscustomobject]@{ Sensor = [pscustomobject]@{ Value = $value }; Type = $type; HwId = $hw; Column = "$hw $type" } }
    function New-TestGuard {
        $script:t = New-Entry 'Temperature' '/cpu' 60.0; $script:w = New-Entry 'Power' '/cpu' 100.0
        New-ThermalGuard @{ 'CPU Package' = $script:t } @($script:t, $script:w) ([ordered]@{ 'CPU Package' = 90 })
    }
    # Runs $seconds one-second steps and returns the second when the guard stopped the load, or -1.
    function Get-StopSecond($guard, [int]$seconds, [scriptblock]$step) {
        for ($i = 0; $i -lt $seconds; $i++) { & $step $i; if (Test-ThermalGuard $guard 'cinebench' $i) { return $i } }
        -1
    }
    $live = { param($i) $script:w.Sensor.Value = 100.0 + $i }
    Assert-Equal 'guard: normal run' -1 (Get-StopSecond (New-TestGuard) 120 $live)
    Assert-Equal 'guard: overheating' 15 (Get-StopSecond (New-TestGuard) 60 { param($i) & $live $i; $script:t.Sensor.Value = $(if ($i -ge 10) { 95.0 } else { 60.0 }) })
    Assert-Equal 'guard: single spikes' -1 (Get-StopSecond (New-TestGuard) 60 { param($i) & $live $i; $script:t.Sensor.Value = $(if ($i % 4 -eq 0) { 95.0 } else { 60.0 }) })
    Assert-Equal 'guard: lost sensor' 15 (Get-StopSecond (New-TestGuard) 60 { param($i) & $live $i; $script:t.Sensor.Value = $(if ($i -ge 10) { $null } else { 60.0 }) })
    Assert-Equal 'guard: zero is a lost sensor' 5 (Get-StopSecond (New-TestGuard) 60 { param($i) & $live $i; $script:t.Sensor.Value = 0.0 })
    Assert-Equal 'guard: frozen readings' 30 (Get-StopSecond (New-TestGuard) 60 { })
    $g = New-TestGuard; $g.Unguarded['cinebench'] = $true
    Assert-Equal 'guard: consent given' -1 (Get-StopSecond $g 60 { $script:t.Sensor.Value = $null })
    $hw = [pscustomobject]@{ Identifier = '/bad'; SubHardware = @() }
    $hw | Add-Member ScriptMethod Update { throw 'driver lost' }
    Update-HwNode $hw
    Assert-Equal 'failed device gives no value' $true ($null -eq (Get-SensorValue (New-Entry 'Temperature' '/bad' 61.0)))
    Assert-Equal 'key sensors without a GPU' 0 @((Find-KeySensors @([pscustomobject]@{ HwType = 'Cpu'; HwName = 'c'; HwId = '/c'; Type = 'Load'; Name = 'CPU Total'; Sensor = [pscustomobject]@{ Value = 1 } })).Values | Where-Object { $_ -and $_.HwType -ne 'Cpu' }).Count

    # ---- summary and compare ----
    $kit = Join-Path $tmp 'набор x'
    New-Item -ItemType Directory (Join-Path $kit 'results') | Out-Null
    Copy-Item (Join-Path $root 'compare.ps1') $kit; Copy-Item (Join-Path $root 'lib') $kit -Recurse
    function New-Run([string]$name, [double]$temp, [int]$window = 5, [int]$planned = 10, [string[]]$phases = @('idle', 'cinebench')) {
        $dir = Join-Path $kit "results\$name"
        New-Item -ItemType Directory -Force $dir | Out-Null
        [ordered]@{ Computer = 'PC'; Label = $name; RoomTemp = 20; Started = '2026-01-01 00:00:00'; CinebenchScore = 1; Warnings = @()
            Settings = [ordered]@{ WindowSec = $window; Preset = 'standard'; FurMark = 'x'; FurMarkActual = $null }
            KeySensors = [ordered]@{ 'GPU Core' = $null; 'GPU Hot Spot' = $null; 'CPU Package' = 'c' }
            Phases = @('idle', 'cinebench' | ForEach-Object { [ordered]@{ Name = $_; Title = $_; PlannedSec = $planned; ActualSec = 10; Note = ''; Status = $(if ($phases -contains $_) { 'ok' } else { 'skipped' }) } })
        } | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $dir 'meta.json') -Encoding UTF8
        $rows = foreach ($p in $phases) { for ($i = 0; $i -le 10; $i++) { "2026-01-01 00:00:00,$i,$p,$i,$(Format-Num ($temp + $i))" } }
        @('"Time","Elapsed_s","Phase","PhaseElapsed_s","KEY CPU Package [C]"') + $rows | Set-Content (Join-Path $dir 'samples.csv') -Encoding UTF8
        Invoke-RunSummary $dir 6>$null
    }
    function Get-Report([string]$a, [string]$b) {
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $kit 'compare.ps1') -Before $a -After $b -NoPause | Out-Null
        [IO.File]::ReadAllText((Join-Path $kit "results\compare_${a}__vs__${b}.html"))
    }
    New-Run 'a' 60; New-Run 'b' 50; New-Run 'short' 50 3 5; New-Run 'nocb' 50 5 10 @('idle')
    # Window: seconds 5..10, so the average is 60 + 7.5.
    $s = Import-Csv (Join-Path $kit 'results\a\summary.csv') -Encoding UTF8 | Select-Object -First 1
    Assert-Equal 'summary window' '67.50 70.00 65.00 47.50' "$($s.Avg) $($s.Max) $($s.Min) $($s.AvgMinusRoom)"
    $same = Get-Report 'a' 'b'
    Assert-Equal 'compare: equal runs have no warnings' $false ($same -match 'class="bad"')
    Assert-Equal 'compare: difference' $true ($same -match 'class="good">-10\.0<')
    $r = Get-Report 'a' 'short'
    Assert-Equal 'compare: different window' $true ($r -match 'A 5 с, B 3 с')
    Assert-Equal 'compare: different length' $true ($r -match 'A 10 с, B 5 с')
    Assert-Equal 'compare: missing phase' $true ((Get-Report 'a' 'nocb') -match '<h2>cinebench</h2><p class="bad">[^<]*skipped')

    # ---- syntax ----
    foreach ($f in Get-ChildItem $root -Recurse -Filter *.ps1 | Where-Object { $_.FullName -notlike "$root\tools\*" }) {
        $errors = $null
        [void][Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$errors)
        Assert-Equal "syntax $($f.Name)" 0 @($errors).Count
    }
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }

Write-Host "Passed: $($script:Passed), failed: $($script:Failed)"
if ($script:Failed) { exit 1 }

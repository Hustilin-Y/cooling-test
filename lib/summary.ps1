# Итоги прогона: среднее/максимум за последние N секунд каждой фазы, дельта с комнатой, hotspot − core.
# Требует lib\common.ps1.

function ConvertTo-NullableDouble([string]$s) {
    if ([string]::IsNullOrWhiteSpace($s)) { return $null }
    $d = 0.0
    if ([double]::TryParse($s, [Globalization.NumberStyles]::Float, $script:Inv, [ref]$d)) { return $d }
    $null
}

function Get-Stats($values) {
    $v = @($values | Where-Object { $null -ne $_ })
    if ($v.Count -eq 0) { return $null }
    $m = $v | Measure-Object -Average -Maximum -Minimum
    [pscustomobject]@{ Avg = $m.Average; Max = $m.Maximum; Min = $m.Minimum; Count = $v.Count }
}

function Invoke-RunSummary([string]$runDir) {
    $metaPath = Join-Path $runDir 'meta.json'
    $csvPath = Join-Path $runDir 'samples.csv'
    if (-not (Test-Path $csvPath)) { Write-Warn2 'Нет samples.csv — итоги считать не из чего.'; return }
    $meta = Get-Content $metaPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $rows = @(Import-Csv $csvPath -Encoding UTF8)
    if ($rows.Count -eq 0) { Write-Warn2 'samples.csv пустой — итоги не посчитаны.'; return }
    $room = $meta.RoomTemp
    $window = [int]$meta.Settings.WindowSec

    $sensorMap = @()
    $mapPath = Join-Path $runDir 'sensors.csv'
    if (Test-Path $mapPath) { $sensorMap = @(Import-Csv $mapPath -Encoding UTF8) }

    # Ключевые метрики + все температуры и обороты вентиляторов как есть.
    $metrics = New-Object System.Collections.Generic.List[object]
    foreach ($p in $meta.KeySensors.PSObject.Properties) {
        if (-not $p.Value) { continue }
        $def = $script:KeyDefs[$p.Name]
        $metrics.Add([pscustomobject]@{ Metric = $p.Name; Column = "KEY $($p.Name) [$($def.Unit)]"; Unit = $def.Unit; Group = 'key'; Temp = $def.Temp })
    }
    foreach ($s in $sensorMap) {
        if ($s.Type -eq 'Temperature' -and $s.Name -notmatch 'Distance to TjMax') {
            $metrics.Add([pscustomobject]@{ Metric = $s.Column; Column = $s.Column; Unit = 'C'; Group = 'raw'; Temp = $true })
        } elseif ($s.Type -eq 'Fan') {
            $metrics.Add([pscustomobject]@{ Metric = $s.Column; Column = $s.Column; Unit = 'RPM'; Group = 'raw'; Temp = $false })
        }
    }
    $hsCol = 'KEY GPU Hot Spot [C]'; $coreCol = 'KEY GPU Core [C]'
    $haveHs = $meta.KeySensors.'GPU Hot Spot' -and $meta.KeySensors.'GPU Core'

    $out = New-Object System.Collections.Generic.List[object]
    foreach ($ph in $meta.Phases) {
        $phRows = @($rows | Where-Object { $_.Phase -eq $ph.Name })
        if ($phRows.Count -eq 0) { continue }
        $last = ConvertTo-NullableDouble $phRows[-1].PhaseElapsed_s
        $from = [math]::Max(0, $last - $window)
        $win = @($phRows | Where-Object { (ConvertTo-NullableDouble $_.PhaseElapsed_s) -ge $from })
        $winSec = [math]::Round($last - $from)

        $add = {
            param($metric, $unit, $group, $isTemp, $st)
            if (-not $st) { return }
            $out.Add([pscustomobject][ordered]@{
                Phase        = $ph.Name
                Metric       = $metric
                Unit         = $unit
                Group        = $group
                Avg          = Format-Num $st.Avg 2
                Max          = Format-Num $st.Max 2
                Min          = Format-Num $st.Min 2
                AvgMinusRoom = if ($isTemp -and $null -ne $room) { Format-Num ($st.Avg - $room) 2 } else { '' }
                MaxMinusRoom = if ($isTemp -and $null -ne $room) { Format-Num ($st.Max - $room) 2 } else { '' }
                Samples      = $st.Count
                WindowSec    = $winSec
                PhaseStatus  = $ph.Status
            })
        }

        foreach ($m in $metrics) {
            if (-not ($win[0].PSObject.Properties.Name -contains $m.Column)) { continue }
            $col = $m.Column
            & $add $m.Metric $m.Unit $m.Group $m.Temp (Get-Stats ($win | ForEach-Object { ConvertTo-NullableDouble $_.$col }))
        }
        if ($haveHs) {
            $diff = $win | ForEach-Object {
                $h = ConvertTo-NullableDouble $_.$hsCol; $c = ConvertTo-NullableDouble $_.$coreCol
                if ($null -ne $h -and $null -ne $c) { $h - $c }
            }
            & $add 'GPU Hot Spot - Core' 'C' 'derived' $false (Get-Stats $diff)
        }
    }

    # Числа уже строки в InvariantCulture: Export-Csv иначе пишет их в локали ПК ("41,9").
    $out | Export-Csv (Join-Path $runDir 'summary.csv') -NoTypeInformation -Encoding UTF8

    # Человекочитаемая сводка по ключевым метрикам.
    $txt = New-Object System.Collections.Generic.List[string]
    $txt.Add("Прогон: $($meta.Computer) / метка '$($meta.Label)' / комната $(Format-Num $room) C / $($meta.Started)")
    $txt.Add("Окно усреднения: последние $window с каждой фазы (или вся фаза, если она короче).")
    $set = $meta.Settings
    if ($set.PSObject.Properties.Name -contains 'Preset') {
        $txt.Add("Нагрузка GPU: пресет '$($set.Preset)', FurMark $($set.FurMark)$(if ($set.FurMarkActual) { ", фактически $($set.FurMarkActual)" })")
    }
    if ($meta.CinebenchScore) { $txt.Add("Cinebench R23 Multi: $($meta.CinebenchScore) pts") }
    foreach ($w in @($meta.Warnings)) { if ($w) { $txt.Add("ВНИМАНИЕ: $w") } }
    foreach ($ph in $meta.Phases) {
        $txt.Add('')
        $txt.Add("== $($ph.Title) [$($ph.Status)] $(Format-Num $ph.ActualSec 0) с из $($ph.PlannedSec) с $(if ($ph.Note) { '— ' + $ph.Note })")
        $txt.Add(('   {0,-22} {1,9} {2,9} {3,11} {4,11}' -f 'Метрика', 'Средн.', 'Макс.', 'Ср.-комн.', 'Макс.-комн.'))
        foreach ($r in ($out | Where-Object { $_.Phase -eq $ph.Name -and $_.Group -ne 'raw' })) {
            $txt.Add(('   {0,-22} {1,9} {2,9} {3,11} {4,11}  {5}' -f $r.Metric, (Format-Num $r.Avg), (Format-Num $r.Max), (Format-Num $r.AvgMinusRoom), (Format-Num $r.MaxMinusRoom), $r.Unit))
        }
    }
    $txt | Set-Content (Join-Path $runDir 'summary.txt') -Encoding UTF8
    $txt | ForEach-Object { Write-Host $_ }
}

# The archive is meant to be sent to somebody, so the log must not carry the account name. Start-Transcript puts it into
# the header (which is localized, so the whole block goes), and paths may contain it too.
function Hide-LogIdentity([string]$path) {
    if (-not (Test-Path $path)) { return }
    $text = [IO.File]::ReadAllText($path)
    $text = $text -replace '\A\*{10,}\r?\n[\s\S]*?\*{10,}\r?\n', ''
    if ($env:USERPROFILE) { $text = $text -replace [regex]::Escape($env:USERPROFILE), '%USERPROFILE%' }
    [IO.File]::WriteAllText($path, $text, (New-Object Text.UTF8Encoding $true))
}

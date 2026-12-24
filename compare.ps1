# Сравнение двух прогонов (обычно before vs after): таблица в консоль + CSV + HTML в results\.
param([string]$Before, [string]$After, [switch]$All, [switch]$NoPause)

. (Join-Path $PSScriptRoot 'lib\common.ps1')
$paths = Get-KitPaths

function Get-Runs {
    if (-not (Test-Path $paths.Results)) { return @() }
    @(Get-ChildItem $paths.Results -Directory | Where-Object { Test-Path (Join-Path $_.FullName 'summary.csv') } | ForEach-Object {
        $m = Get-Content (Join-Path $_.FullName 'meta.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        [pscustomobject]@{ Dir = $_.FullName; Name = $_.Name; Meta = $m; Started = $m.Started }
    } | Sort-Object Started)
}

function Resolve-Run([string]$spec, $runs) {
    $p = if ([IO.Path]::IsPathRooted($spec)) { $spec } else { Join-Path $paths.Results $spec }
    $r = $runs | Where-Object { $_.Dir -eq (Resolve-Path $p -ErrorAction SilentlyContinue).Path } | Select-Object -First 1
    if (-not $r) { throw "Прогон не найден или без summary.csv: $spec" }
    $r
}

function Select-Run($runs, [string]$prompt, [int]$default) {
    while ($true) {
        $a = (Read-Host "$prompt [$($default + 1)]").Trim()
        if (-not $a) { return $runs[$default] }
        $n = 0
        if ([int]::TryParse($a, [ref]$n) -and $n -ge 1 -and $n -le $runs.Count) { return $runs[$n - 1] }
        Write-Warn2 "Введите номер от 1 до $($runs.Count)."
    }
}

function HtmlEnc([string]$s) { [Net.WebUtility]::HtmlEncode($s) }

try {
    $runs = @(Get-Runs)
    if ($runs.Count -lt 2) { throw "В $($paths.Results) нужно минимум два завершённых прогона (с summary.csv), найдено: $($runs.Count)." }

    if ($Before -and $After) {
        $a = Resolve-Run $Before $runs; $b = Resolve-Run $After $runs
    } else {
        Write-Host 'Прогоны в results\:'
        for ($i = 0; $i -lt $runs.Count; $i++) {
            $m = $runs[$i].Meta
            Write-Host ('  {0,2}. {1,-45} метка {2,-8} комната {3,5} C  CB {4}' -f ($i + 1), $runs[$i].Name, $m.Label, (Format-Num $m.RoomTemp), $m.CinebenchScore)
        }
        $defA = 0; $defB = $runs.Count - 1
        for ($i = $runs.Count - 1; $i -ge 0; $i--) { if ($runs[$i].Meta.Label -eq 'after') { $defB = $i; break } }
        for ($i = $defB - 1; $i -ge 0; $i--) { if ($runs[$i].Meta.Label -eq 'before') { $defA = $i; break } }
        if ($defA -eq $defB) { $defA = [math]::Max(0, $defB - 1) }
        $a = Select-Run $runs 'Номер прогона ДО (A)' $defA
        $b = Select-Run $runs 'Номер прогона ПОСЛЕ (B)' $defB
    }
    if ($a.Dir -eq $b.Dir) { throw 'Выбран один и тот же прогон.' }
    if ($a.Meta.Computer -ne $b.Meta.Computer) { Write-Warn2 "Прогоны с разных ПК ($($a.Meta.Computer) и $($b.Meta.Computer)) — сравнимы только ключевые метрики." }

    $sa = @(Import-Csv (Join-Path $a.Dir 'summary.csv') -Encoding UTF8)
    $sb = @(Import-Csv (Join-Path $b.Dir 'summary.csv') -Encoding UTF8)
    $idx = @{}
    foreach ($r in $sb) { $idx["$($r.Phase)|$($r.Metric)"] = $r }
    $num = {
        param($s)
        $d = 0.0
        if (-not [string]::IsNullOrWhiteSpace($s) -and [double]::TryParse($s, [Globalization.NumberStyles]::Float, $script:Inv, [ref]$d)) { $d } else { $null }
    }
    $diff = { param($x, $y) if ($null -ne $x -and $null -ne $y) { [math]::Round($y - $x, 2) } else { $null } }

    $rows = @(foreach ($ra in $sa) {
        $rb = $idx["$($ra.Phase)|$($ra.Metric)"]
        if (-not $rb) { continue }
        $aAvg = & $num $ra.Avg; $bAvg = & $num $rb.Avg; $aMax = & $num $ra.Max; $bMax = & $num $rb.Max
        $aRoom = & $num $ra.AvgMinusRoom; $bRoom = & $num $rb.AvgMinusRoom
        [pscustomobject][ordered]@{
            Phase = $ra.Phase; Metric = $ra.Metric; Unit = $ra.Unit; Group = $ra.Group
            A_Avg = $aAvg; B_Avg = $bAvg; dAvg = (& $diff $aAvg $bAvg)
            A_Max = $aMax; B_Max = $bMax; dMax = (& $diff $aMax $bMax)
            A_AvgMinusRoom = $aRoom; B_AvgMinusRoom = $bRoom; dAvgMinusRoom = (& $diff $aRoom $bRoom)
        }
    })
    # Порядок как в summary.csv прогона A: фазы по ходу теста, ключевые метрики в порядке KeyDefs.

    # Everything that makes a phase hard or impossible to compare. Checked for all phases of both runs,
    # because a phase missing from one summary has no rows and would silently drop out of the report.
    $phaseNames = @(@($a.Meta.Phases) + @($b.Meta.Phases) | ForEach-Object { $_.Name } | Select-Object -Unique)
    $phaseIssues = @{}
    foreach ($name in $phaseNames) {
        $issues = New-Object System.Collections.Generic.List[string]
        $planned = @{}; $metrics = @{}
        foreach ($side in @(@('A', $a, $sa), @('B', $b, $sb))) {
            $id = $side[0]
            $p = $side[1].Meta.Phases | Where-Object { $_.Name -eq $name } | Select-Object -First 1
            # A phase can be 'ok' and still carry a note, e.g. Cinebench stopped by timeout.
            if ($p -and ($p.Status -ne 'ok' -or $p.Note)) { $issues.Add("${id}: $($p.Status) $($p.Note)".Trim()) }
            $planned[$id] = if ($p) { [int]$p.PlannedSec } else { $null }
            $metrics[$id] = @($side[2] | Where-Object { $_.Phase -eq $name -and $_.Group -eq 'key' } | ForEach-Object { $_.Metric })
            if (-not $metrics[$id]) { $issues.Add("в $id нет данных, сравнить нельзя") }
        }
        if ($null -ne $planned.A -and $null -ne $planned.B -and $planned.A -ne $planned.B) {
            $issues.Add("разная длительность: A $($planned.A) с, B $($planned.B) с")
        }
        if ($metrics.A -and $metrics.B) {
            $onlyA = @($metrics.A | Where-Object { $metrics.B -notcontains $_ })
            $onlyB = @($metrics.B | Where-Object { $metrics.A -notcontains $_ })
            if ($onlyA) { $issues.Add("нет в B: $($onlyA -join ', ')") }
            if ($onlyB) { $issues.Add("нет в A: $($onlyB -join ', ')") }
        }
        $phaseIssues[$name] = $issues
    }
    function Get-PhaseIssue([string]$ph) {
        if ($phaseIssues[$ph].Count) { "Фаза сравнима не полностью: $($phaseIssues[$ph] -join '. ')." }
    }
    $baseName = 'compare_{0}__vs__{1}' -f $a.Name, $b.Name
    $csvOut = Join-Path $paths.Results "$baseName.csv"
    $htmlOut = Join-Path $paths.Results "$baseName.html"
    # Числа в CSV — в InvariantCulture, как в summary.csv, независимо от локали ПК.
    $rows | ForEach-Object {
        $o = [ordered]@{}
        foreach ($p in $_.PSObject.Properties) { $o[$p.Name] = if ($p.Value -is [double]) { Format-Num $p.Value 2 } else { $p.Value } }
        [pscustomobject]$o
    } | Export-Csv $csvOut -NoTypeInformation -Encoding UTF8

    $loadOf = {
        param($m)
        $s = $m.Settings
        $names = $s.PSObject.Properties.Name
        $preset = if ($names -contains 'Preset') { $s.Preset } else { 'standard' }
        $desc = if ($names -contains 'FurMark') { $s.FurMark } else { '' }
        $act = if ($names -contains 'FurMarkActual') { [string]$s.FurMarkActual } else { '' }
        [pscustomobject]@{ Requested = "$preset — $desc"; Actual = $act; Text = "$preset — $desc" + $(if ($act) { " (факт. $act)" }) }
    }
    $loadA = & $loadOf $a.Meta; $loadB = & $loadOf $b.Meta
    $hdr = @(
        "A (до):    $($a.Name)  комната $(Format-Num $a.Meta.RoomTemp) C  Cinebench $($a.Meta.CinebenchScore)  нагрузка GPU: $($loadA.Text)",
        "B (после): $($b.Name)  комната $(Format-Num $b.Meta.RoomTemp) C  Cinebench $($b.Meta.CinebenchScore)  нагрузка GPU: $($loadB.Text)",
        'Δ = B − A. Для температур честнее смотреть Δ(ср.−комн.): она учитывает разную температуру в комнате. Минус = стало холоднее.'
    )
    # The actual frame size may be undetected in one run, that alone does not mean a different load.
    if ($loadA.Requested -ne $loadB.Requested -or ($loadA.Actual -and $loadB.Actual -and $loadA.Actual -ne $loadB.Actual)) { $hdr += 'ВНИМАНИЕ: нагрузка FurMark в прогонах разная — сравнение GPU в фазе furmark некорректно.' }
    $winA = [int]$a.Meta.Settings.WindowSec; $winB = [int]$b.Meta.Settings.WindowSec
    if ($winA -ne $winB) { $hdr += "ВНИМАНИЕ: окно усреднения разное (A $winA с, B $winB с). Средние и максимумы напрямую не сравнимы." }
    Write-Host ''
    $hdr | ForEach-Object { if ($_ -like 'ВНИМАНИЕ*') { Write-Warn2 $_ } else { Write-Host $_ } }
    $show = if ($All) { $rows } else { @($rows | Where-Object { $_.Group -ne 'raw' }) }
    foreach ($ph in $phaseNames) {
        Write-Host ''
        Write-Host "== $ph" -ForegroundColor White
        $bad = Get-PhaseIssue $ph
        if ($bad) { Write-Warn2 $bad }
        if (-not @($show | Where-Object { $_.Phase -eq $ph })) { continue }
        Write-Host ('  {0,-26} {1,8} {2,8} {3,8}   {4,8} {5,8} {6,8}   {7,10}' -f 'Метрика', 'A ср.', 'B ср.', 'Δ ср.', 'A макс', 'B макс', 'Δ макс', 'Δ ср.−комн')
        foreach ($r in ($show | Where-Object { $_.Phase -eq $ph })) {
            $line = ('  {0,-26} {1,8} {2,8} {3,8}   {4,8} {5,8} {6,8}   {7,10}  {8}' -f $r.Metric, (Format-Num $r.A_Avg), (Format-Num $r.B_Avg), (Format-Num $r.dAvg), (Format-Num $r.A_Max), (Format-Num $r.B_Max), (Format-Num $r.dMax), (Format-Num $r.dAvgMinusRoom), $r.Unit)
            $d = if ($null -ne $r.dAvgMinusRoom) { $r.dAvgMinusRoom } else { $null }
            $color = if ($r.Unit -eq 'C' -and $null -ne $d) { if ($d -le -1) { 'Green' } elseif ($d -ge 1) { 'Red' } else { 'Gray' } } else { 'Gray' }
            Write-Host $line -ForegroundColor $color
        }
    }

    # HTML-отчёт: сначала ключевые, потом все датчики.
    $h = New-Object Text.StringBuilder
    [void]$h.Append(@"
<!doctype html><html lang="ru"><head><meta charset="utf-8"><title>Сравнение охлаждения</title>
<style>
:root{--bg:#fff;--fg:#1d1d1f;--mut:#6e6e73;--line:#e5e5ea;--good:#1a7f37;--bad:#c62828;--head:#f5f5f7}
@media (prefers-color-scheme:dark){:root{--bg:#161618;--fg:#f2f2f2;--mut:#9a9aa0;--line:#2c2c30;--good:#5bd27a;--bad:#ff6b6b;--head:#1f1f22}}
body{background:var(--bg);color:var(--fg);font:14px/1.45 Segoe UI,system-ui,sans-serif;margin:24px;max-width:1200px}
h1{font-size:20px;margin:0 0 8px} h2{font-size:16px;margin:24px 0 6px} p{color:var(--mut);margin:2px 0}
table{border-collapse:collapse;width:100%;margin-top:6px;font-variant-numeric:tabular-nums}
th,td{border-bottom:1px solid var(--line);padding:4px 8px;text-align:right;white-space:nowrap} th{background:var(--head);position:sticky;top:0}
td:first-child,th:first-child{text-align:left;white-space:normal} .good{color:var(--good);font-weight:600} .bad{color:var(--bad);font-weight:600}
details{margin-top:16px} summary{cursor:pointer;color:var(--mut)}
</style></head><body><h1>Сравнение охлаждения: $(HtmlEnc $a.Meta.Label) → $(HtmlEnc $b.Meta.Label)</h1>
"@)
    foreach ($l in $hdr) { $cls = if ($l -like 'ВНИМАНИЕ*') { ' class="bad"' } else { '' }; [void]$h.Append("<p$cls>$(HtmlEnc $l)</p>") }
    $cell = {
        param($v, $isTemp)
        if ($null -eq $v) { return '<td></td>' }
        $cls = if ($isTemp -and $v -le -1) { ' class="good"' } elseif ($isTemp -and $v -ge 1) { ' class="bad"' } else { '' }
        "<td$cls>$(Format-Num $v)</td>"
    }
    $table = {
        param($set)
        [void]$h.Append('<table><tr><th>Метрика</th><th>Ед.</th><th>A ср.</th><th>B ср.</th><th>Δ ср.</th><th>A макс</th><th>B макс</th><th>Δ макс</th><th>Δ ср.−комн.</th></tr>')
        foreach ($r in $set) {
            $t = $r.Unit -eq 'C'
            [void]$h.Append("<tr><td>$(HtmlEnc $r.Metric)</td><td>$(HtmlEnc $r.Unit)</td><td>$(Format-Num $r.A_Avg)</td><td>$(Format-Num $r.B_Avg)</td>$(& $cell $r.dAvg $t)<td>$(Format-Num $r.A_Max)</td><td>$(Format-Num $r.B_Max)</td>$(& $cell $r.dMax $t)$(& $cell $r.dAvgMinusRoom $t)</tr>")
        }
        [void]$h.Append('</table>')
    }
    foreach ($ph in $phaseNames) {
        [void]$h.Append("<h2>$(HtmlEnc $ph)</h2>")
        $bad = Get-PhaseIssue $ph
        if ($bad) { [void]$h.Append("<p class=`"bad`">$(HtmlEnc $bad)</p>") }
        if (-not @($rows | Where-Object { $_.Phase -eq $ph })) { continue }
        & $table @($rows | Where-Object { $_.Phase -eq $ph -and $_.Group -ne 'raw' })
        $raw = @($rows | Where-Object { $_.Phase -eq $ph -and $_.Group -eq 'raw' })
        if ($raw) { [void]$h.Append('<details><summary>Все датчики температуры и вентиляторов</summary>'); & $table $raw; [void]$h.Append('</details>') }
    }
    [void]$h.Append('</body></html>')
    [IO.File]::WriteAllText($htmlOut, $h.ToString(), (New-Object Text.UTF8Encoding $true))

    Write-Host ''
    Write-Ok "CSV:  $csvOut"
    Write-Ok "HTML: $htmlOut"
} catch {
    Write-Err2 $_.Exception.Message
    if (-not $NoPause) { Read-Host 'Enter — закрыть' | Out-Null }
    exit 1
}
if (-not $NoPause) { Read-Host 'Enter — закрыть' | Out-Null }

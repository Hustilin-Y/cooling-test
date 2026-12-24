# Тест охлаждения: простой → FurMark 2 → пауза → Cinebench R23, датчики в CSV раз в секунду.
# Запуск: run-test.bat (сам запросит права администратора).
param(
    [string]$Label,
    [string]$RoomTemp,
    [ValidateRange(0, 240)][double]$IdleMin = 10,
    [ValidateRange(0, 240)][double]$FurMarkMin = 15,
    [ValidateRange(0, 240)][double]$PauseMin = 3,
    [ValidateRange(0, 240)][double]$CinebenchMin = 10,
    [ValidateRange(10, 3600)][int]$WindowSec = 300,
    [ValidateSet('', 'standard', 'max', 'custom')][string]$Preset = '',
    [int]$FurMarkWidth = 0,
    [int]$FurMarkHeight = 0,
    [switch]$FullScreen,
    [ValidateSet(0, 2, 4, 8)][int]$Msaa = 0,
    [ValidateRange(50, 115)][double]$MaxCpuTemp = 100,
    [ValidateRange(50, 115)][double]$MaxGpuTemp = 90,
    [ValidateRange(50, 115)][double]$MaxHotSpotTemp = 110,
    [ValidateRange(50, 115)][double]$MaxGpuMemTemp = 110,
    [switch]$AllowNoSensor,
    [switch]$Quick,
    [switch]$NoDriver,
    [switch]$KeepTools,
    [switch]$NoPause
)

. (Join-Path $PSScriptRoot 'lib\common.ps1')
. (Join-Path $PSScriptRoot 'lib\protection.ps1')
. (Join-Path $PSScriptRoot 'lib\summary.ps1')
. (Join-Path $PSScriptRoot 'lib\tools.ps1')

if ($Quick) { $IdleMin = 1; $FurMarkMin = 2; $PauseMin = 1; $CinebenchMin = 2; $WindowSec = 60 }

$paths = Get-KitPaths
$MinFreeMB = 200
$MinLoadPercent = 50
$CinebenchGraceSec = 300   # R23 доигрывает начатый проход после минимальной длительности

function Read-Label {
    while ($true) {
        Write-Host ''
        Write-Host 'Метка прогона:  1 = before (до обслуживания)   2 = after (после)   или введите свою'
        $a = (Read-Host 'Метка').Trim()
        switch ($a) { '1' { return 'before' } '2' { return 'after' } }
        if ($a) { return (Get-SafeName $a) }
    }
}

function Read-Preset {
    $scr = Get-PrimaryScreenSize
    $s = if ($scr) { "$($scr.Width)x$($scr.Height)" } else { 'родное разрешение' }
    Write-Host ''
    Write-Host 'Нагрузка на видеокарту (FurMark):'
    Write-Host '  1 = Стандарт — 1920x1080 в окне. Одинаково на любом ПК, для сравнения разных машин.'
    Write-Host "  2 = Максимум — $s на весь экран. Тяжелее для мощных карт, сильнее греет видеопамять."
    Write-Host '  3 = Свой     — задать разрешение вручную.'
    Write-Host '  Для сравнения before/after выбирайте один и тот же вариант.'
    while ($true) {
        switch ((Read-Host 'Вариант [1]').Trim()) {
            ''  { return 'standard' }
            '1' { return 'standard' }
            '2' { return 'max' }
            '3' { return 'custom' }
        }
        Write-Warn2 'Введите 1, 2 или 3.'
    }
}

function Read-CustomResolution {
    while ($true) {
        $a = (Read-Host 'Разрешение, например 2560x1440').Trim()
        if ($a -match '^(\d{3,5})\s*[xXхХ×*]\s*(\d{3,5})$') {
            $script:FurMarkWidth = [int]$Matches[1]; $script:FurMarkHeight = [int]$Matches[2]
            break
        }
        Write-Warn2 'Формат: ШИРИНАxВЫСОТА.'
    }
    $script:FullScreen = [switch]((Read-Host 'На весь экран? (y/N)').Trim() -match '^[yYдДтТ]')
    $m = (Read-Host 'MSAA 0/2/4/8 [0]').Trim()
    if ($m -in @('2', '4', '8')) { $script:Msaa = [int]$m }
}

# Returns $null if the text is not a sane room temperature.
function ConvertTo-RoomTemp([string]$text) {
    $d = 0.0
    if ([double]::TryParse(($text.Trim() -replace ',', '.'), [Globalization.NumberStyles]::Float, $script:Inv, [ref]$d) -and $d -ge 5 -and $d -le 45) { $d } else { $null }
}

function Read-RoomTemp {
    while ($true) {
        $d = ConvertTo-RoomTemp (Read-Host 'Температура в комнате, °C (например 23.5)')
        if ($null -ne $d) { return $d }
        Write-Warn2 'Нужно число от 5 до 45.'
    }
}

# Leaving before the test starts. The downloaded tools are removed by the finally block of the preparation.
function Exit-Early {
    if (-not $NoPause) { Read-Host 'Enter — закрыть' | Out-Null }
    exit 1
}

function Stop-Load($proc, [string]$name, [bool]$graceful) {
    if (-not $proc) { return }
    try {
        if (-not $proc.HasExited -and $graceful) {
            [void]$proc.CloseMainWindow()
            [void]$proc.WaitForExit(5000)
        }
        if (-not $proc.HasExited) { $proc.Kill(); [void]$proc.WaitForExit(5000) }
    } catch { Write-Warn2 "Не удалось остановить ${name}: $($_.Exception.Message)" }
}

# Добиваем всё, что запущено из нашей папки tools (на случай дочерних процессов или прошлого сбоя).
function Stop-KitProcesses {
    $root = $paths.Tools.TrimEnd('\') + '\'
    Get-CimInstance Win32_Process -Filter "Name='furmark.exe' OR Name='Cinebench.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.ExecutablePath -and $_.ExecutablePath.StartsWith($root, [StringComparison]::OrdinalIgnoreCase) } |
        ForEach-Object { try { Stop-Process -Id $_.ProcessId -Force -ErrorAction Stop } catch { } }
}

function Save-Meta { $meta | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $runDir 'meta.json') -Encoding UTF8 }

# ---------------- Подготовка ----------------

Write-Host '==== Тест охлаждения ПК ====' -ForegroundColor White
Write-Info "Папка набора: $($paths.Root)"
if (-not (Test-IsAdmin)) { Write-Warn2 'Нет прав администратора: датчики CPU и материнской платы будут недоступны. Запускайте через run-test.bat.' }
if ($RoomTemp -and $null -eq (ConvertTo-RoomTemp $RoomTemp)) { Write-Err2 "-RoomTemp ${RoomTemp}: нужно число от 5 до 45."; Exit-Early }

$prepared = $false
try {
    if ($paths.Online) {
        Write-Info "Онлайн-версия: утилиты качаются в $($paths.Tools) и удаляются после теста."
        try {
            Assert-OnlineReady 1200
            $failedTools = Install-KitTools
            if ($failedTools) { Write-Warn2 "Не скачалось утилит: $failedTools." }
        } catch {
            Write-Err2 "Не могу скачать утилиты: $($_.Exception.Message)"
            Exit-Early
        }
        if (-not $KeepTools -and -not $NoPause) {
            $KeepTools = [switch]((Read-Host 'Оставить утилиты после теста для следующего прогона (after)? y — оставить, Enter — удалить').Trim() -match '^[yYдДтТ]')
        }
    }
    Write-Info 'Проверяю файлы утилит...'
    if (-not (Test-KitTool 'lhm')) { Write-Err2 'LibreHardwareMonitor в tools\ нет, или его файлы изменены. Запустите setup-tools.bat на ПК с интернетом.'; Exit-Early }
    $loadReady = @{ furmark = Test-KitTool 'furmark'; cinebench = Test-KitTool 'cinebench' }
    foreach ($t in @(@('furmark', 'FurMark 2'), @('cinebench', 'Cinebench R23'))) {
        if (-not $loadReady[$t[0]]) { Write-Warn2 "$($t[1]) нет, или его файлы изменены. Эта фаза будет пропущена. Исправить: setup-tools.bat." }
    }

    # Прошлый запуск мог быть убит, не удалив драйвер.
    if ((Test-IsAdmin) -and (Test-PawnMarker)) { Uninstall-PawnIoIfOurs }

    if (-not $Label) { $Label = Read-Label } else { $Label = Get-SafeName $Label }
    $room = if ($RoomTemp) { ConvertTo-RoomTemp $RoomTemp } else { Read-RoomTemp }
    if (-not $Preset) { $Preset = if ($FurMarkWidth -gt 0) { 'custom' } else { Read-Preset } }
    if ($Preset -eq 'custom' -and $FurMarkWidth -le 0) { Read-CustomResolution }
    $fm = Get-FurMarkPreset $Preset $FurMarkWidth $FurMarkHeight $FullScreen.IsPresent $Msaa
    Write-Ok "Нагрузка GPU: $($fm.Title) — $($fm.Description)"
    if ($fm.Note) { Write-Warn2 $fm.Note }

    New-Item -ItemType Directory -Force $paths.Results | Out-Null
    try {
        $drive = New-Object IO.DriveInfo ([IO.Path]::GetPathRoot((Resolve-Path $paths.Results).Path))
        $freeMB = [math]::Floor($drive.AvailableFreeSpace / 1MB)
        if ($freeMB -lt $MinFreeMB) { Write-Err2 "Мало места на $($drive.Name): $freeMB МБ, нужно минимум $MinFreeMB МБ."; Exit-Early }
        Write-Ok "Свободно на $($drive.Name): $freeMB МБ."
    } catch { Write-Warn2 "Не удалось проверить свободное место: $($_.Exception.Message)" }

    $stamp = Get-Date
    $runDir = Join-Path $paths.Results ('{0}_{1}_{2}' -f (Get-SafeName $env:COMPUTERNAME), $stamp.ToString('yyyyMMdd-HHmmss'), $Label)
    New-Item -ItemType Directory -Force $runDir | Out-Null
    try { Start-Transcript -Path (Join-Path $runDir 'run.log') | Out-Null } catch { }
    $prepared = $true
} finally {
    # Ctrl+C or an early exit: do not leave the downloaded tools behind.
    if (-not $prepared -and -not $KeepTools) { Remove-KitToolsAfterExit }
}

$limits = [ordered]@{
    'CPU Package' = $MaxCpuTemp; 'CPU Core Max' = $MaxCpuTemp
    'GPU Core' = $MaxGpuTemp; 'GPU Hot Spot' = $MaxHotSpotTemp; 'GPU Memory Junction' = $MaxGpuMemTemp
}

$phases = @(
    [pscustomobject]@{ Name = 'idle';      Title = 'Простой';        PlannedSec = [int]($IdleMin * 60) },
    [pscustomobject]@{ Name = 'furmark';   Title = 'FurMark 2 (GPU)'; PlannedSec = [int]($FurMarkMin * 60) },
    [pscustomobject]@{ Name = 'pause';     Title = 'Пауза';          PlannedSec = [int]($PauseMin * 60) },
    [pscustomobject]@{ Name = 'cinebench'; Title = 'Cinebench R23 (CPU)'; PlannedSec = [int]($CinebenchMin * 60) }
) | ForEach-Object { $_ | Add-Member -PassThru -NotePropertyMembers @{ Status = 'pending'; ActualSec = 0; StartElapsed = $null; Note = '' } }

$meta = [ordered]@{
    Kit = 'cooling-test 1.0'
    Computer = $env:COMPUTERNAME
    Label = $Label
    RoomTemp = $room
    Started = $stamp.ToString('yyyy-MM-dd HH:mm:ss')
    Finished = $null
    Settings = [ordered]@{ WindowSec = $WindowSec; Preset = $fm.Name; FurMark = $fm.Description; FurMarkActual = $null; Screen = $fm.Screen; Admin = (Test-IsAdmin); Limits = $limits }
    Phases = $phases
    KeySensors = [ordered]@{}
    CinebenchScore = $null
    Warnings = New-Object System.Collections.Generic.List[string]
    Error = $null
}

if ($fm.Note) { $meta.Warnings.Add($fm.Note) }

$weInstalledPawn = $false
$computer = $null
$writer = $null
$load = $null
$stopReason = $null
$swTotal = [Diagnostics.Stopwatch]::StartNew()

try {
    if ((Test-IsAdmin) -and -not $NoDriver) { $weInstalledPawn = Install-PawnIoTemporary }

    Write-Info 'Опрашиваю датчики...'
    $computer = Open-Hardware
    Update-Hardware $computer
    Start-Sleep -Milliseconds 1100
    Update-Hardware $computer
    $sensors = @(Get-SensorList $computer)
    $keys = Find-KeySensors $sensors
    foreach ($k in $keys.Keys) {
        $s = $keys[$k]
        $meta.KeySensors[$k] = if ($s) { $s.Column } else { $null }
        if (-not $s) { $w = "Датчик '$k' не найден"; $meta.Warnings.Add($w); Write-Warn2 "$w — продолжаю без него." }
        elseif ($null -eq (Get-SensorValue $s)) { $w = "Датчик '$k' найден ($($s.Column)), но пока без значения"; $meta.Warnings.Add($w); Write-Warn2 $w }
        else { Write-Ok ('{0,-20} {1,7} {2,-3} ({3})' -f $k, (Format-Num (Get-SensorValue $s)), $s.Unit, $s.Column) }
    }

    # Without a temperature sensor nothing can stop the load in time, so such a phase needs explicit consent.
    $guard = New-ThermalGuard $keys $sensors $limits
    foreach ($ph in $phases) {
        if (-not $loadReady.ContainsKey($ph.Name) -or -not $loadReady[$ph.Name] -or (Test-GuardSensor $guard $ph.Name)) { continue }
        $w = "$($ph.Title): нет температуры $($script:GuardNodes[$ph.Name].Title), защита от перегрева работать не будет"
        Write-Warn2 "$w."
        $allowed = $AllowNoSensor.IsPresent
        if (-not $allowed -and -not $NoPause) { $allowed = (Read-Host 'Всё равно запустить эту нагрузку? (y/N)').Trim() -match '^[yYдДтТ]' }
        if ($allowed) { $guard.Unguarded[$ph.Name] = $true; $meta.Warnings.Add($w) }
        else { $ph.Status = 'skipped'; $ph.Note = 'нет датчика температуры'; Write-Warn2 "$($ph.Title): фаза будет пропущена." }
    }
    Write-Info "Пределы: CPU $MaxCpuTemp C, GPU $MaxGpuTemp C, Hot Spot $MaxHotSpotTemp C, память GPU $MaxGpuMemTemp C. При превышении тест остановится."

    Get-SystemInfoText $sensors | Set-Content (Join-Path $runDir 'system-info.txt') -Encoding UTF8
    $sensors | Select-Object Column, Type, Unit, Name, HwName, HwType, Id | Export-Csv (Join-Path $runDir 'sensors.csv') -NoTypeInformation -Encoding UTF8
    Save-Meta

    $keyList = @($keys.Keys | Where-Object { $keys[$_] })
    $header = @('Time', 'Elapsed_s', 'Phase', 'PhaseElapsed_s') + ($keyList | ForEach-Object { "KEY $_ [$($script:KeyDefs[$_].Unit)]" }) + ($sensors | ForEach-Object { $_.Column })
    $writer = New-Object IO.StreamWriter((Join-Path $runDir 'samples.csv'), $false, (New-Object Text.UTF8Encoding $true))
    $writer.AutoFlush = $true   # каждая строка сразу на диске — при сбое данные не теряются
    $writer.WriteLine(($header | ForEach-Object { '"' + $_ + '"' }) -join ',')

    Set-KeepAwake $true
    $total = ($phases | Measure-Object PlannedSec -Sum).Sum
    Write-Info ("План: простой {0} мин → FurMark {1} мин → пауза {2} мин → Cinebench {3} мин. Итого ~{4:N0} мин. Ctrl+C — прервать с сохранением." -f $IdleMin, $FurMarkMin, $PauseMin, $CinebenchMin, ($total / 60))
    $cbOut = Join-Path $runDir 'cinebench-output.txt'

    foreach ($ph in $phases) {
        if ($ph.Status -eq 'skipped') { continue }
        $ph.Status = 'running'
        $ph.StartElapsed = [math]::Round($swTotal.Elapsed.TotalSeconds, 1)
        $load = $null
        Write-Host ''
        Write-Host "---- $($ph.Title): $([math]::Round($ph.PlannedSec / 60, 1)) мин ----" -ForegroundColor White

        if ($ph.Name -eq 'furmark') {
            if ($loadReady.furmark) {
                $fmArgs = $fm.Args + @('--max-time', ($ph.PlannedSec + 30), '--no-score-box', '--disable-traces')
                $load = Start-Process -FilePath $paths.FurMarkExe -ArgumentList $fmArgs -WorkingDirectory (Split-Path $paths.FurMarkExe) -PassThru -WindowStyle Normal
            } else { $ph.Status = 'skipped'; $ph.Note = 'нет FurMark'; continue }
        } elseif ($ph.Name -eq 'cinebench') {
            if ($loadReady.cinebench) {
                $cbArgs = @('g_CinebenchCpuXTest=true', "g_CinebenchMinimumTestDuration=$($ph.PlannedSec)")
                $load = Start-Process -FilePath $paths.CinebenchExe -ArgumentList $cbArgs -WorkingDirectory (Split-Path $paths.CinebenchExe) -PassThru -NoNewWindow `
                    -RedirectStandardOutput $cbOut -RedirectStandardError (Join-Path $runDir 'cinebench-errors.txt')
            } else { $ph.Status = 'skipped'; $ph.Note = 'нет Cinebench'; continue }
        }
        if ($load) {
            $null = $load.Handle   # чтобы ExitCode был доступен в PowerShell 5.1
            try { Add-ToKillJob $load }
            catch {
                $w = "$($ph.Title): нагрузка не привязана к окну, при его закрытии продолжит работать"
                $meta.Warnings.Add($w); Write-Warn2 "$w ($($_.Exception.Message))."
            }
        }

        $sw = [Diagnostics.Stopwatch]::StartNew()
        $limit = if ($ph.Name -eq 'cinebench') { $ph.PlannedSec + $CinebenchGraceSec } else { $ph.PlannedSec }
        $tick = 0
        $maxLoad = $null
        $loadKey = switch ($ph.Name) { 'furmark' { 'GPU Load' } 'cinebench' { 'CPU Load' } default { $null } }
        while ($true) {
            $el = $sw.Elapsed.TotalSeconds
            if ($el -ge $limit) {
                if ($ph.Name -eq 'cinebench') {
                    $ph.Status = 'aborted'
                    $ph.Note = "Cinebench не завершился за $limit с, остановлен"
                    $meta.Warnings.Add("$($ph.Title): $($ph.Note)")
                }
                break
            }
            if ($ph.Name -eq 'furmark' -and $el -ge $ph.PlannedSec) { break }
            if ($load -and $load.HasExited) {
                if ($ph.Name -eq 'cinebench' -and $el -ge $ph.PlannedSec * 0.9) { break }   # штатное завершение R23
                $ph.Status = 'aborted'
                $ph.Note = "нагрузка завершилась раньше времени на $([int]$el) с (код $($load.ExitCode))"
                $meta.Warnings.Add("$($ph.Title): $($ph.Note)")
                Write-Host ''
                Write-Warn2 "$($ph.Title): $($ph.Note). Перехожу к следующей фазе."
                break
            }

            Update-Hardware $computer
            # Фактический размер кадра: Windows обрезает окно больше экрана, это должно быть видно в отчёте.
            if ($ph.Name -eq 'furmark' -and $load -and -not $meta.Settings.FurMarkActual -and $el -ge 8) {
                $act = Get-WindowClientSize $load
                if ($act) {
                    $meta.Settings.FurMarkActual = $act
                    if ($act -ne "$($fm.Width)x$($fm.Height)") { $meta.Warnings.Add("FurMark рендерит $act вместо $($fm.Width)x$($fm.Height)") }
                }
            }
            $now = Get-Date
            $sb = New-Object Text.StringBuilder
            [void]$sb.Append($now.ToString('yyyy-MM-dd HH:mm:ss')).Append(',').Append((Format-Num $swTotal.Elapsed.TotalSeconds 1)).Append(',').Append($ph.Name).Append(',').Append((Format-Num $el 1))
            foreach ($k in $keyList) { [void]$sb.Append(',').Append((Format-Num (Get-SensorValue $keys[$k]) 2)) }
            foreach ($s in $sensors) { [void]$sb.Append(',').Append((Format-Num (Get-SensorValue $s) 2)) }
            $writer.WriteLine($sb.ToString())

            if ($loadKey -and $keys[$loadKey]) { $maxLoad = [math]::Max([double]$maxLoad, [double](Get-SensorValue $keys[$loadKey])) }
            $stopReason = Test-ThermalGuard $guard $ph.Name $swTotal.Elapsed.TotalSeconds
            if ($stopReason) {
                Stop-Load $load $ph.Title $false   # stop first, report later
                $ph.Status = 'aborted'
                $ph.Note = $stopReason
                $meta.Warnings.Add("Тест остановлен защитой: $stopReason")
                Write-Host ''
                Write-Err2 "Тест остановлен защитой: $stopReason."
                break
            }

            $st = '{0} {1:mm\:ss}/{2:mm\:ss}' -f $ph.Name, [TimeSpan]::FromSeconds($el), [TimeSpan]::FromSeconds($ph.PlannedSec)
            foreach ($pair in @(@('GPU Core', 'GPU'), @('GPU Hot Spot', 'HS'), @('GPU Memory Junction', 'MJ'), @('GPU Power', 'GPU W'), @('CPU Package', 'CPU'), @('CPU Power', 'CPU W'))) {
                if ($keys[$pair[0]]) { $st += " | $($pair[1]) $(Format-Num (Get-SensorValue $keys[$pair[0]]) 0)" }
            }
            Write-Host ("`r" + $st.PadRight(100)) -NoNewline

            # Ровно раз в секунду, без накопления дрейфа.
            $tick++
            $wait = $tick * 1000 - $sw.Elapsed.TotalMilliseconds
            if ($wait -gt 0) { Start-Sleep -Milliseconds ([int]$wait) } else { $tick = [int][math]::Floor($sw.Elapsed.TotalSeconds) }
        }
        Write-Host ''
        Stop-Load $load $ph.Title ($ph.Name -eq 'furmark')
        $load = $null
        $ph.ActualSec = [math]::Round($sw.Elapsed.TotalSeconds, 1)
        if ($ph.Status -eq 'running') {
            $ph.Status = 'ok'
            if ($null -ne $maxLoad -and $maxLoad -lt $MinLoadPercent) {
                # The program runs but does nothing, e.g. it shows an error window.
                $ph.Status = 'no-load'
                $ph.Note = "нагрузка не пошла: загрузка не выше $(Format-Num $maxLoad 0) %"
                $meta.Warnings.Add("$($ph.Title): $($ph.Note)")
                Write-Warn2 "$($ph.Title): $($ph.Note)."
            }
        }
        Save-Meta
        if ($stopReason) { break }
    }
} catch {
    $meta.Error = $_.Exception.Message
    Write-Host ''
    Write-Err2 "Сбой: $($_.Exception.Message)"
    Write-Err2 ($_.InvocationInfo.PositionMessage)
} finally {
    # Сюда попадаем и при Ctrl+C: закрыть нагрузку, дописать данные, убрать драйвер.
    Stop-Load $load 'нагрузка' $false
    Stop-KitProcesses
    if ($writer) { try { $writer.Flush(); $writer.Dispose() } catch { } }
    Set-KeepAwake $false
    foreach ($ph in $phases) {
        if ($ph.Status -eq 'running') {
            $ph.ActualSec = [math]::Round($swTotal.Elapsed.TotalSeconds - $ph.StartElapsed, 1)
            $ph.Status = 'aborted'
            if (-not $ph.Note) { $ph.Note = 'прервано' }
        }
        elseif ($ph.Status -eq 'pending') { $ph.Status = 'not-run' }
    }
    $cbFile = Join-Path $runDir 'cinebench-output.txt'
    if (Test-Path $cbFile) {
        $m = Select-String -Path $cbFile -Pattern '^CB\s+([\d.]+)' | Select-Object -Last 1
        if ($m) { $meta.CinebenchScore = [math]::Round([double]::Parse($m.Matches[0].Groups[1].Value, $script:Inv)) }
    }
    $meta.Finished = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    try { Save-Meta } catch { }
    if ($computer) { try { $computer.Close() } catch { } }
    if ($weInstalledPawn) { try { Uninstall-PawnIoIfOurs } catch { Write-Warn2 "PawnIO: $($_.Exception.Message)" } }

    Write-Host ''
    Write-Host '==== Итоги ====' -ForegroundColor White
    try { Invoke-RunSummary $runDir } catch { Write-Err2 "Итоги не посчитаны: $($_.Exception.Message)" }
    try { Stop-Transcript | Out-Null } catch { }
    try { Hide-LogIdentity (Join-Path $runDir 'run.log') } catch { Write-Warn2 "Имя пользователя в run.log не скрыто: $($_.Exception.Message)" }
    # Один файл, который удобно переслать.
    $zip = "$runDir.zip"
    try {
        New-KitZip $runDir $zip (Split-Path $runDir -Leaf)
    } catch { $zip = $null; Write-Warn2 "Архив результатов не создан: $($_.Exception.Message)" }
    Write-Host ''
    Write-Ok "Результаты: $runDir"
    if ($zip) { Write-Ok "Архив для отправки: $zip" }
    if ($paths.Online) {
        if ($KeepTools) { Write-Info "Утилиты оставлены в $($paths.Tools) — удалятся после следующего прогона (или cleanup.bat)." }
        else { Remove-KitToolsAfterExit }
    }
}

if (-not $NoPause) { Read-Host 'Enter — закрыть' | Out-Null }
if ($meta.Error -or $stopReason) { exit 1 }

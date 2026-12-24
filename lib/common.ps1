# Общие функции набора. Подключается через dot-source из скриптов в корне набора.
# Только PowerShell 5.1 + .NET Framework, все пути — от папки набора.

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$script:KitRoot = Split-Path -Parent $PSScriptRoot
$script:Inv = [System.Globalization.CultureInfo]::InvariantCulture

# PowerShell reads [ ] in paths as wildcards, so files in such a folder would silently not be found.
if ($script:KitRoot -match '[\[\]]') {
    Write-Host "[x] Путь к набору содержит квадратные скобки: $($script:KitRoot). Переименуйте папку и запустите снова." -ForegroundColor Red
    Start-Sleep -Seconds 10   # the window started by the .bat closes at once otherwise
    exit 1
}

# The elevated online run loads code from its tools folder, so the folder must not be writable without admin rights.
# %TEMP% is, and anything there could be replaced before we start it. Install-KitTools sets the permissions.
function Get-OnlineToolsDir {
    if (Test-IsAdmin) { Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'cooling-test-tools' }
    else { Join-Path ([IO.Path]::GetTempPath()) 'cooling-test-tools' }
}

# Онлайн-версия (файл online.flag рядом со скриптами): утилиты качаются в отдельную папку и удаляются после теста.
function Get-KitPaths {
    $online = Test-Path (Join-Path $script:KitRoot 'online.flag')
    $tools = if ($online) { Get-OnlineToolsDir } else { Join-Path $script:KitRoot 'tools' }
    [pscustomobject]@{
        Root       = $script:KitRoot
        Online     = $online
        Tools      = $tools
        Results    = Join-Path $script:KitRoot 'results'
        LhmDir     = Join-Path $tools 'LibreHardwareMonitor'
        LhmDll     = Join-Path $tools 'LibreHardwareMonitor\LibreHardwareMonitorLib.dll'
        PawnSetup  = Join-Path $tools 'PawnIO\PawnIO_setup.exe'
        # Маркер — в папке набора, а не в tools: онлайн-версия удаляет tools, а маркер нужен для дочистки после сбоя.
        # One per PC: the kit travels on a flash drive, and PCs must not overwrite each other's markers.
        PawnMarker = Join-Path $script:KitRoot "pawnio-installed-by-kit_$(Get-SafeName $env:COMPUTERNAME).txt"
        LegacyPawnMarker = Join-Path $script:KitRoot 'pawnio-installed-by-kit.txt'
        FurMarkExe = Join-Path $tools 'FurMark\furmark.exe'
        CinebenchExe = Join-Path $tools 'CinebenchR23\Cinebench.exe'
    }
}

function Test-IsAdmin {
    $p = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Write-Info([string]$m) { Write-Host "[i] $m" -ForegroundColor Cyan }
function Write-Ok([string]$m)   { Write-Host "[+] $m" -ForegroundColor Green }
function Write-Warn2([string]$m){ Write-Host "[!] $m" -ForegroundColor Yellow }
function Write-Err2([string]$m) { Write-Host "[x] $m" -ForegroundColor Red }

function Format-Num($v, [int]$digits = 1) {
    if ($null -eq $v -or ($v -is [string] -and $v -eq '')) { return '' }
    ([double]$v).ToString("F$digits", $script:Inv)
}

function Get-SafeName([string]$s) {
    $r = ($s -replace '[\\/:*?"<>|\[\]\s]+', '-').Trim('-', '.')
    if (-not $r) { $r = 'run' }
    $r
}

# Zip с путями через "/" (Compress-Archive в PowerShell 5.1 пишет "\", это ломает распаковку не в Проводнике).
# $baseName — имя корневой папки внутри архива; пусто = файлы в корне.
function New-KitZip([string]$sourceDir, [string]$zipPath, [string]$baseName = '') {
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
    $src = (Resolve-Path $sourceDir).Path.TrimEnd('\')
    $zip = [IO.Compression.ZipFile]::Open($zipPath, [IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($f in Get-ChildItem $src -Recurse -File) {
            $rel = $f.FullName.Substring($src.Length + 1).Replace('\', '/')
            if ($baseName) { $rel = "$baseName/$rel" }
            # FileShare.ReadWrite: run.log может быть ещё открыт транскриптом.
            $in = [IO.File]::Open($f.FullName, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
            try {
                $entry = $zip.CreateEntry($rel, [IO.Compression.CompressionLevel]::Optimal)
                $entry.LastWriteTime = $f.LastWriteTime
                $out = $entry.Open()
                try { $in.CopyTo($out) } finally { $out.Dispose() }
            } finally { $in.Dispose() }
        }
    } finally { $zip.Dispose() }
}

# ---------- Win32: сон/экран, размер экрана и окна ----------

function Initialize-KitWin32 {
    if ('KitWin32' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class KitWin32 {
    [DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint esFlags);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr hWnd, out RECT r);
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct DEVMODE {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
        public short dmSpecVersion, dmDriverVersion, dmSize, dmDriverExtra;
        public int dmFields, dmPositionX, dmPositionY, dmDisplayOrientation, dmDisplayFixedOutput;
        public short dmColor, dmDuplex, dmYResolution, dmTTOption, dmCollate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
        public short dmLogPixels;
        public int dmBitsPerPel, dmPelsWidth, dmPelsHeight, dmDisplayFlags, dmDisplayFrequency;
        public int dmICMMethod, dmICMIntent, dmMediaType, dmDitherType, dmReserved1, dmReserved2, dmPanningWidth, dmPanningHeight;
    }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern bool EnumDisplaySettings(string dev, int mode, ref DEVMODE dm);

    // Kill-on-close job: Windows closes its handle when our process ends for any reason and kills the processes in it.
    [StructLayout(LayoutKind.Sequential)] struct JOB_BASIC {
        public long PerProcessUserTimeLimit, PerJobUserTimeLimit; public uint LimitFlags;
        public UIntPtr MinimumWorkingSetSize, MaximumWorkingSetSize; public uint ActiveProcessLimit;
        public UIntPtr Affinity; public uint PriorityClass, SchedulingClass;
    }
    [StructLayout(LayoutKind.Sequential)] struct JOB_EXTENDED {
        public JOB_BASIC Basic;
        public ulong ReadOps, WriteOps, OtherOps, ReadBytes, WriteBytes, OtherBytes;
        public UIntPtr ProcessMemoryLimit, JobMemoryLimit, PeakProcessMemoryUsed, PeakJobMemoryUsed;
    }
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr CreateJobObject(IntPtr attrs, string name);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetInformationJobObject(IntPtr job, int infoClass, ref JOB_EXTENDED info, int size);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
    static IntPtr killJob = IntPtr.Zero;
    public static void KillWithUs(IntPtr process) {
        if (killJob == IntPtr.Zero) {
            IntPtr job = CreateJobObject(IntPtr.Zero, null);
            if (job == IntPtr.Zero) throw new System.ComponentModel.Win32Exception();
            JOB_EXTENDED info = new JOB_EXTENDED();
            info.Basic.LimitFlags = 0x2000;   // JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
            if (!SetInformationJobObject(job, 9, ref info, Marshal.SizeOf(typeof(JOB_EXTENDED)))) throw new System.ComponentModel.Win32Exception();
            killJob = job;
        }
        if (!AssignProcessToJobObject(killJob, process)) throw new System.ComponentModel.Win32Exception();
    }

    // Runs on closing the window, logoff and shutdown. PowerShell skips "finally" in these cases.
    delegate bool CtrlHandler(int type);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetConsoleCtrlHandler(CtrlHandler handler, bool add);
    static CtrlHandler ctrlHandler;   // keeps the delegate alive
    static Action closeAction;
    public static volatile bool Closing;
    public static void OnClose(Action action) {
        closeAction = action;
        if (ctrlHandler != null) return;
        CtrlHandler h = delegate(int type) {
            if (type >= 2) { Closing = true; try { closeAction(); } catch { } }
            return false;
        };
        if (!SetConsoleCtrlHandler(h, true)) throw new System.ComponentModel.Win32Exception();
        ctrlHandler = h;
    }
}
'@
    # Иначе при масштабировании экрана Windows отдаёт нашему процессу «виртуальные» размеры.
    [void][KitWin32]::SetProcessDPIAware()
}

# Ties a load process to this one: it dies with us even if the window is closed or PowerShell is killed.
function Add-ToKillJob($proc) {
    Initialize-KitWin32
    [KitWin32]::KillWithUs($proc.Handle)
}

# $action must be a delegate of a .NET method: a script block cannot run on the console handler thread.
function Register-CloseAction([Action]$action) {
    Initialize-KitWin32
    [KitWin32]::OnClose($action)
}

function Test-ConsoleClosing { [KitWin32]::Closing }

# Не даём системе уснуть / погасить экран во время теста (без изменения настроек).
function Set-KeepAwake([bool]$on) {
    Initialize-KitWin32
    # ES_CONTINUOUS | ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED
    $flags = if ($on) { [uint32]'0x80000003' } else { [uint32]'0x80000000' }
    [void][KitWin32]::SetThreadExecutionState($flags)
}

# Текущий режим основного монитора в физических пикселях.
function Get-PrimaryScreenSize {
    Initialize-KitWin32
    $dm = New-Object KitWin32+DEVMODE
    $dm.dmSize = [Runtime.InteropServices.Marshal]::SizeOf($dm)
    # [NullString]: обычный $null PowerShell передаёт в string-параметр как "", а нужен NULL (основной монитор).
    if ([KitWin32]::EnumDisplaySettings([NullString]::Value, -1, [ref]$dm) -and $dm.dmPelsWidth -gt 0) {
        return [pscustomobject]@{ Width = $dm.dmPelsWidth; Height = $dm.dmPelsHeight; Hz = $dm.dmDisplayFrequency }
    }
    $null
}

function Get-WindowClientSize($proc) {
    Initialize-KitWin32
    try {
        $proc.Refresh()
        if ($proc.MainWindowHandle -eq [IntPtr]::Zero) { return $null }
        $r = New-Object KitWin32+RECT
        if ([KitWin32]::GetClientRect($proc.MainWindowHandle, [ref]$r)) { return "$($r.Right)x$($r.Bottom)" }
    } catch { }
    $null
}

# ---------- Пресеты нагрузки FurMark ----------
# FurMark упирается в лимит мощности видеокарты уже на 1080p у многих карт; разрешение выше
# не добавляет ватт, но сильнее нагружает видеопамять (Memory Junction) и снижает частоты.
# Окно больше экрана Windows обрезает, поэтому «Максимум» = родное разрешение на весь экран.

function Get-FurMarkPreset([string]$name, [int]$width, [int]$height, [bool]$fullScreen, [int]$msaa) {
    $scr = Get-PrimaryScreenSize
    $sw = if ($scr) { $scr.Width } else { 1920 }
    $sh = if ($scr) { $scr.Height } else { 1080 }
    $note = ''
    switch ($name) {
        'standard' {
            $title = 'Стандарт'; $width = 1920; $height = 1080; $fullScreen = $false; $msaa = 0
            if ($sw -lt 1920 -or $sh -lt 1080) {
                $width = $sw; $height = $sh; $fullScreen = $true
                $note = "экран ${sw}x${sh} меньше 1080p — FurMark на весь экран в родном разрешении, с другими ПК напрямую не сравнить"
            }
        }
        'max' { $title = 'Максимум'; $width = $sw; $height = $sh; $fullScreen = $true; $msaa = 0 }
        default {
            $name = 'custom'; $title = 'Свой'
            if ($width -le 0 -or $height -le 0) { $width = 1920; $height = 1080 }
            if ($width -eq $sw -and $height -eq $sh) { $fullScreen = $true }
            if (-not $fullScreen -and ($width -gt $sw -or $height -gt $sh)) {
                $note = "окно ${width}x${height} больше экрана ${sw}x${sh} — Windows его обрежет; используйте разрешение экрана с полным экраном"
            }
        }
    }
    $fmArgs = @('--demo', 'furmark-gl', '--width', $width, '--height', $height)
    if ($fullScreen) { $fmArgs += '--fullscreen' }
    if ($msaa -gt 1) { $fmArgs += @('--msaa', $msaa) }
    $desc = "${width}x${height} " + $(if ($fullScreen) { 'полный экран' } else { 'окно' }) + $(if ($msaa -gt 1) { " MSAA x$msaa" } else { '' })
    [pscustomobject]@{
        Name = $name; Title = $title; Width = $width; Height = $height; FullScreen = $fullScreen; Msaa = $msaa
        Description = $desc; Args = $fmArgs; Note = $note; Screen = "${sw}x${sh}"
    }
}

# ---------- PawnIO: драйвер, через который LHM читает датчики CPU / материнской платы ----------

$script:PawnUninstallKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\PawnIO'
$script:PawnServiceKey = 'HKLM:\SYSTEM\CurrentControlSet\Services\PawnIO'

function Get-PawnIoInfs {
    @(Get-ChildItem (Join-Path $env:windir 'INF\oem*.inf') -ErrorAction SilentlyContinue |
        Select-String -SimpleMatch 'PawnIO' -List | ForEach-Object { [IO.Path]::GetFileName($_.Path) })
}

# Runs a native tool quietly and returns its exit code. With ErrorActionPreference = Stop any stderr line would
# become an exception and leave the driver half-removed.
function Invoke-Quiet([string]$exe, [string[]]$arguments) {
    $ErrorActionPreference = 'Continue'
    & $exe @arguments *> $null
    $LASTEXITCODE
}

# True if the kit installed PawnIO on this PC and has not removed it yet.
function Test-PawnMarker {
    $p = Get-KitPaths
    if (Test-Path $p.LegacyPawnMarker) {
        $owner = [string](Get-Content $p.LegacyPawnMarker -ErrorAction SilentlyContinue | Select-Object -First 1)
        if ($owner.Trim() -eq $env:COMPUTERNAME) { Move-Item $p.LegacyPawnMarker $p.PawnMarker -Force }
    }
    Test-Path $p.PawnMarker
}

# absent — нет; installed — установлен; pending — удалён, но модуль ещё в памяти до перезагрузки.
function Get-PawnIoState {
    $svc = Get-ItemProperty $script:PawnServiceKey -ErrorAction SilentlyContinue
    $flag = if ($svc -and ($svc.PSObject.Properties.Name -contains 'DeleteFlag')) { $svc.DeleteFlag } else { 0 }
    if ($svc -and $flag -eq 1 -and -not (Get-PawnIoInfs)) { return 'pending' }
    if ((Test-Path $script:PawnUninstallKey) -or $svc -or (Get-PawnIoInfs)) { return 'installed' }
    'absent'
}

# Ставит PawnIO, только если его не было. Возвращает $true, если драйвер поставили мы.
function Install-PawnIoTemporary {
    $p = Get-KitPaths
    switch (Get-PawnIoState) {
        'installed' { Write-Info 'PawnIO уже установлен в системе — используем его и не трогаем.'; return $false }
        'pending'   { Write-Info 'PawnIO уже удалён, но ещё загружен до перезагрузки — используем, ставить не нужно.'; return $false }
    }
    if (-not (Test-KitTool 'pawnio')) {
        Write-Warn2 "Нет исправного $($p.PawnSetup) — датчики CPU и материнской платы читаться не будут."
        return $false
    }
    Write-Info 'Временно устанавливаю драйвер PawnIO (подписан Microsoft, после теста будет удалён)...'
    # Маркер пишем заранее: если процесс убьют, cleanup.bat или следующий запуск удалят драйвер.
    Set-Content -Path $p.PawnMarker -Value $env:COMPUTERNAME -Encoding UTF8
    $proc = Start-Process -FilePath $p.PawnSetup -ArgumentList '-install', '-silent' -Wait -PassThru -WindowStyle Hidden
    if ((Get-PawnIoState) -eq 'installed') {
        # Remember our driver packages, so that cleanup does not touch one that another program adds later.
        Set-Content -Path $p.PawnMarker -Value (@($env:COMPUTERNAME) + @(Get-PawnIoInfs)) -Encoding UTF8
        Write-Ok 'PawnIO установлен.'
        return $true
    }
    Remove-Item $p.PawnMarker -ErrorAction SilentlyContinue
    Write-Warn2 "PawnIO не установился (код $($proc.ExitCode)). Продолжаю без датчиков CPU/материнки."
    $false
}

# Удаляет PawnIO, если его ставил этот набор на этом ПК (по маркеру).
# Штатный деинсталлятор не трогает пакет драйвера, пока модуль загружен, а PawnIO не выгружается
# на лету (NOT_STOPPABLE). Поэтому дочищаем сами: пакет из DriverStore и службу; модуль уйдёт из памяти при перезагрузке.
function Uninstall-PawnIoIfOurs {
    $p = Get-KitPaths
    if (-not (Test-PawnMarker)) { return }
    if ((Get-PawnIoState) -eq 'installed') {
        Write-Info 'Удаляю временно установленный PawnIO...'
        # No packages in the marker: the install was interrupted, so everything of PawnIO here is ours.
        $ours = @(Get-Content $p.PawnMarker | Select-Object -Skip 1 | Where-Object { $_ })
        $foreign = @(Get-PawnIoInfs | Where-Object { $ours -and $ours -notcontains $_ })
        if (-not $foreign -and (Test-Path $script:PawnUninstallKey) -and (Test-KitTool 'pawnio')) {
            Start-Process -FilePath $p.PawnSetup -ArgumentList '-uninstall', '-silent' -Wait -WindowStyle Hidden | Out-Null
        }
        foreach ($inf in Get-PawnIoInfs) {
            if ($foreign -notcontains $inf) { [void](Invoke-Quiet 'pnputil.exe' @('/delete-driver', $inf, '/uninstall', '/force')) }
        }
        if ($foreign) {
            Write-Warn2 'PawnIO за это время поставила другая программа, её драйвер не трогаю.'
            Remove-Item $p.PawnMarker -ErrorAction SilentlyContinue
            return
        }
        if (Test-Path $script:PawnServiceKey) { [void](Invoke-Quiet 'sc.exe' @('delete', 'PawnIO')) }
    }
    $state = Get-PawnIoState
    if ($state -eq 'installed') {
        Write-Warn2 'PawnIO удалить полностью не удалось. Запустите cleanup.bat от администратора.'
        return
    }
    if ($state -eq 'pending') { Write-Ok 'PawnIO удалён (пакет драйвера и служба). Сам модуль выгрузится при следующей перезагрузке, после неё следов не останется.' }
    else { Write-Ok 'PawnIO удалён, в системе ничего не осталось.' }
    Remove-Item $p.PawnMarker -ErrorAction SilentlyContinue
}

# ---------- LibreHardwareMonitorLib ----------

function Import-Lhm {
    $p = Get-KitPaths
    if (-not (Test-Path $p.LhmDll)) { throw "Не найден $($p.LhmDll). Запустите setup-tools.bat на ПК с интернетом." }
    if (-not ('LibreHardwareMonitor.Hardware.Computer' -as [type])) {
        if (-not (Test-KitTool 'lhm')) { throw "Файлы в $($p.LhmDir) изменены или неполные. Запустите setup-tools.bat ещё раз." }
        $dir = $p.LhmDir
        # Зависимости LHM (System.Memory и др.) ищем в его папке: у PowerShell нет binding redirect'ов из LibreHardwareMonitor.exe.config.
        $handler = [ResolveEventHandler] {
            param($sender, $e)
            $name = (New-Object Reflection.AssemblyName $e.Name).Name
            $file = Join-Path $dir "$name.dll"
            if (Test-Path $file) { return [Reflection.Assembly]::LoadFrom($file) }
            return $null
        }.GetNewClosure()
        [AppDomain]::CurrentDomain.add_AssemblyResolve($handler)
        [void][Reflection.Assembly]::LoadFrom($p.LhmDll)
    }
}

function Open-Hardware {
    Import-Lhm
    $c = New-Object LibreHardwareMonitor.Hardware.Computer
    $c.IsCpuEnabled = $true
    $c.IsGpuEnabled = $true
    $c.IsMotherboardEnabled = $true
    $c.IsMemoryEnabled = $true
    $c.IsControllerEnabled = $true
    $c.IsStorageEnabled = $false
    $c.IsNetworkEnabled = $false
    $c.IsPsuEnabled = $false
    $c.Open()
    $c
}

function Update-Hardware($computer) {
    foreach ($hw in $computer.Hardware) { Update-HwNode $hw }
}

# Devices whose last update failed: LHM keeps the old values, and they must not pass for live ones.
$script:FailedHw = @{}

function Update-HwNode($hw) {
    $id = $hw.Identifier.ToString()
    try { $hw.Update(); $script:FailedHw.Remove($id) } catch { $script:FailedHw[$id] = $true }
    foreach ($sub in $hw.SubHardware) { Update-HwNode $sub }
}

$script:SensorUnits = @{ Temperature = 'C'; Clock = 'MHz'; Fan = 'RPM'; Power = 'W'; Load = '%'; Control = '%'; Voltage = 'V' }

# Плоский список интересующих датчиков с уникальными именами колонок.
function Get-SensorList($computer) {
    $list = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    $walk = {
        param($hw, $rootHw)
        foreach ($s in $hw.Sensors) {
            $type = $s.SensorType.ToString()
            if (-not $script:SensorUnits.ContainsKey($type)) { continue }
            $col = "$($hw.Name) | $($s.Name) [$($script:SensorUnits[$type])]"
            $col = $col -replace '[,;"]', ' '
            if ($seen.ContainsKey($col)) { $seen[$col]++; $col = "$col #$($seen[$col])" } else { $seen[$col] = 1 }
            $list.Add([pscustomobject]@{
                Sensor  = $s
                Column  = $col
                Type    = $type
                Unit    = $script:SensorUnits[$type]
                Name    = $s.Name
                HwName  = $hw.Name
                HwType  = $rootHw.HardwareType.ToString()
                HwId    = $hw.Identifier.ToString()
                Id      = $s.Identifier.ToString()
            })
        }
        foreach ($sub in $hw.SubHardware) { & $walk $sub $rootHw }
    }
    foreach ($hw in $computer.Hardware) { & $walk $hw $hw }
    $list
}

function Get-SensorValue($entry) {
    if ($script:FailedHw.ContainsKey($entry.HwId)) { return $null }
    $v = $entry.Sensor.Value
    if ($null -eq $v) { return $null }
    $d = [double]$v
    if ([double]::IsNaN($d) -or [double]::IsInfinity($d)) { return $null }
    $d
}

# Ключевые датчики ищем по типу и ключевым словам, без привязки к конкретному железу.
# Порядок паттернов = приоритет. $exclude отсекает похожие, но не те датчики.
function Find-Sensor($sensors, [string[]]$hwTypes, [string]$type, [string[]]$patterns, [string]$exclude = '') {
    $cand = @($sensors | Where-Object { $hwTypes -contains $_.HwType -and $_.Type -eq $type })
    if ($exclude) { $cand = @($cand | Where-Object { $_.Name -notmatch $exclude }) }
    foreach ($pat in $patterns) {
        foreach ($c in $cand) {
            if ($c.Name -match $pat -and $null -ne (Get-SensorValue $c)) { return $c }
        }
    }
    foreach ($pat in $patterns) {
        foreach ($c in $cand) { if ($c.Name -match $pat) { return $c } }
    }
    $null
}

# Ключ => описание. Unit нужен для итогов, Temp=$true — считать дельту с комнатой.
$script:KeyDefs = [ordered]@{
    'GPU Core'            = @{ Unit = 'C';   Temp = $true }
    'GPU Hot Spot'        = @{ Unit = 'C';   Temp = $true }
    'GPU Memory Junction' = @{ Unit = 'C';   Temp = $true }
    'GPU Power'           = @{ Unit = 'W';   Temp = $false }
    'GPU Core Clock'      = @{ Unit = 'MHz'; Temp = $false }
    'GPU Load'            = @{ Unit = '%';   Temp = $false }
    'GPU Fan'             = @{ Unit = 'RPM'; Temp = $false }
    'GPU Fan Duty'        = @{ Unit = '%';   Temp = $false }
    'CPU Package'         = @{ Unit = 'C';   Temp = $true }
    'CPU Core Max'        = @{ Unit = 'C';   Temp = $true }
    'CPU Power'           = @{ Unit = 'W';   Temp = $false }
    'CPU Clock'           = @{ Unit = 'MHz'; Temp = $false }
    'CPU Load'            = @{ Unit = '%';   Temp = $false }
}

function Find-KeySensors($sensors) {
    $types = @($sensors | ForEach-Object { $_.HwType } | Select-Object -Unique)
    # Дискретная видеокарта приоритетнее встроенной.
    $gpuType = @('GpuNvidia', 'GpuAmd', 'GpuIntel') | Where-Object { $types -contains $_ } | Select-Object -First 1
    $gpu = @(if ($gpuType) {
        $firstGpu = ($sensors | Where-Object { $_.HwType -eq $gpuType } | Select-Object -First 1).HwName
        @($sensors | Where-Object { $_.HwType -eq $gpuType -and $_.HwName -eq $firstGpu })
    })
    $cpu = @($sensors | Where-Object { $_.HwType -eq 'Cpu' })
    $g = @($gpuType); $c = @('Cpu')

    $k = [ordered]@{}
    $k['GPU Core']            = Find-Sensor $gpu $g 'Temperature' @('^GPU Core$', 'Core', 'Edge', '^GPU$', 'GPU') 'Hot|Junction|Memory|Mem|VRAM|VR |SoC|Liquid'
    $k['GPU Hot Spot']        = Find-Sensor $gpu $g 'Temperature' @('Hot ?Spot', '^GPU Junction', 'Junction') 'Memory|Mem|VRAM'
    $k['GPU Memory Junction'] = Find-Sensor $gpu $g 'Temperature' @('Memory Junction', 'GPU Memory', 'Memory', 'VRAM', 'Mem')
    $k['GPU Power']           = Find-Sensor $gpu $g 'Power' @('Package', 'Board', 'Total', '^GPU Power', 'Core', 'GPU')
    $k['GPU Core Clock']      = Find-Sensor $gpu $g 'Clock' @('^GPU Core$', 'Core', 'Shader', 'GPU') 'Memory|Mem|Video'
    $k['GPU Load']            = Find-Sensor $gpu $g 'Load' @('^GPU Core$', 'Core', 'GPU') 'Memory|Mem|Video|Bus|Frame|D3D'
    $k['GPU Fan']             = Find-Sensor $gpu $g 'Fan' @('Fan', '.')
    $k['GPU Fan Duty']        = Find-Sensor $gpu $g 'Control' @('Fan', '.')
    $k['CPU Package']         = Find-Sensor $cpu $c 'Temperature' @('^CPU Package$', 'Package', 'Tctl', 'Tdie', 'Core Max', 'Core Average', 'CPU') 'Distance|TjMax'
    $k['CPU Core Max']        = Find-Sensor $cpu $c 'Temperature' @('^Core Max$', 'Core Max', 'CCD.*Tdie', 'CCD') 'Distance|TjMax'
    $k['CPU Power']           = Find-Sensor $cpu $c 'Power' @('^CPU Package$', 'Package', 'PPT', 'CPU')
    $k['CPU Clock']           = Find-Sensor $cpu $c 'Clock' @('Average', '^Core #1$', 'Core #1', 'Core') 'Bus|Effective'
    $k['CPU Load']            = Find-Sensor $cpu $c 'Load' @('^CPU Total$', 'Total')
    $k
}

# ---------- Информация о системе ----------

function Get-SystemInfoText($sensors) {
    $sb = New-Object System.Text.StringBuilder
    $add = { param($l) [void]$sb.AppendLine($l) }
    $cs = Get-CimInstance Win32_ComputerSystem
    $os = Get-CimInstance Win32_OperatingSystem
    & $add "Имя ПК:        $env:COMPUTERNAME"
    & $add "Дата:          $((Get-Date).ToString('yyyy-MM-dd HH:mm:ss'))"
    & $add "Система:       $($cs.Manufacturer) $($cs.Model)"
    & $add "ОС:            $($os.Caption) $($os.Version) (сборка $($os.BuildNumber))"
    foreach ($b in @(Get-CimInstance Win32_BaseBoard)) { & $add "Мат. плата:    $($b.Manufacturer) $($b.Product)" }
    foreach ($b in @(Get-CimInstance Win32_BIOS)) { & $add "BIOS:          $($b.Manufacturer) $($b.SMBIOSBIOSVersion) ($($b.ReleaseDate))" }
    & $add ''
    foreach ($p in @(Get-CimInstance Win32_Processor)) {
        & $add "CPU:           $($p.Name.Trim())"
        & $add "               ядер $($p.NumberOfCores), потоков $($p.NumberOfLogicalProcessors), базовая $($p.MaxClockSpeed) MHz"
    }
    & $add ''
    foreach ($v in @(Get-CimInstance Win32_VideoController)) {
        $date = if ($v.DriverDate) { $v.DriverDate.ToString('yyyy-MM-dd') } else { '' }
        & $add "GPU:           $($v.Name)"
        & $add "               драйвер $($v.DriverVersion) от $date, $($v.CurrentHorizontalResolution)x$($v.CurrentVerticalResolution)"
    }
    $smi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
    if (Test-Path $smi) {
        try {
            $q = & $smi --query-gpu=name,driver_version,vbios_version,power.limit --format=csv,noheader 2>$null
            foreach ($line in @($q)) { & $add "nvidia-smi:    $line" }
        } catch { }
    }
    & $add ''
    $mem = @(Get-CimInstance Win32_PhysicalMemory)
    $total = ($mem | Measure-Object Capacity -Sum).Sum / 1GB
    & $add ("ОЗУ:           {0:N0} ГБ, модулей {1}" -f $total, $mem.Count)
    foreach ($m in $mem) {
        & $add ("               {0} {1:N0} ГБ {2} MHz {3} {4}" -f $m.DeviceLocator, ($m.Capacity / 1GB), $m.ConfiguredClockSpeed, $m.Manufacturer, ($m.PartNumber -as [string]).Trim())
    }
    if ($sensors) {
        & $add ''
        & $add 'Оборудование, найденное LibreHardwareMonitor:'
        foreach ($h in ($sensors | Group-Object HwType, HwName)) {
            & $add "  [$($h.Group[0].HwType)] $($h.Group[0].HwName) — датчиков: $($h.Count)"
        }
    }
    $sb.ToString()
}

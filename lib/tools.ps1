# Загрузка утилит в папку tools. Версии и SHA256 закреплены — на любой машине одинаковый набор.
# Требует lib\common.ps1.

$script:ToolItems = @(
    @{
        Id = 'lhm'; Name = 'LibreHardwareMonitor 0.9.6 (.NET Framework)'; SizeMB = 12
        Url = 'https://github.com/LibreHardwareMonitor/LibreHardwareMonitor/releases/download/v0.9.6/LibreHardwareMonitor.zip'
        Sha256 = '086D9F1B5A99E643EDC2CFAAAC16051685B551E4C5AC0B32A57C58C0E529C001'
        Kind = 'zip'; Dest = 'LibreHardwareMonitor'; Check = 'LibreHardwareMonitorLib.dll'
    },
    @{
        Id = 'pawnio'; Name = 'PawnIO 2.2.0 (драйвер датчиков, ставится только на время теста)'; SizeMB = 3
        Url = 'https://github.com/namazso/PawnIO.Setup/releases/download/2.2.0/PawnIO_setup.exe'
        Sha256 = '1F519A22E47187F70A1379A48CA604981C4FCF694F4E65B734AAA74A9FBA3032'
        Kind = 'file'; Dest = 'PawnIO'; Check = 'PawnIO_setup.exe'
    },
    @{
        Id = 'furmark'; Name = 'FurMark 2.10.2 win64'; SizeMB = 34
        Url = 'https://www.geeks3d.com/dl/get/830'
        Referer = 'https://www.geeks3d.com/dl/show/830'
        Sha256 = '27AB2E723E2E65DF720BCAFEA681D2104744EDA4A1E0A0374D7E61EAA820E63B'
        Kind = 'zip'; Dest = 'FurMark'; Check = 'furmark.exe'; StripTop = $true
    },
    @{
        Id = 'cinebench'; Name = 'Cinebench R23'; SizeMB = 250
        Url = 'https://installer.maxon.net/cinebench/CinebenchR23.zip'
        Sha256 = 'FFF6D34B8F696DE64A534FC9F0788EC1E9F1BDA880A88AED92DF8B96D1797C42'
        Kind = 'zip'; Dest = 'CinebenchR23'; Check = 'Cinebench.exe'
    }
)

# Extensions that can carry code. Other files (settings, scores) are changed by the tools themselves.
$script:CodeExtensions = @('.exe', '.dll', '.xdl64', '.lua', '.gxl')

# Relative path => SHA256 for one tool folder.
function Get-ToolHashes([string]$dest) {
    $map = @{}
    foreach ($line in [IO.File]::ReadAllLines((Join-Path $script:KitRoot 'lib\tool-hashes.txt'))) {
        if ($line -match "^([0-9A-F]{64}) $([regex]::Escape($dest))/(.+)$") { $map[$Matches[2]] = $Matches[1] }
    }
    $map
}

# True if the folder has exactly the expected code files. An extra DLL counts too: Windows would load it from there.
function Test-ToolFiles([string]$dir, $hashes) {
    if (-not $hashes.Count -or -not (Test-Path $dir)) { return $false }
    $root = (Get-Item $dir -Force).FullName.TrimEnd('\')
    $files = @(Get-ChildItem $root -Recurse -File -Force | Where-Object { $script:CodeExtensions -contains $_.Extension })
    if ($files.Count -ne $hashes.Count) { return $false }
    foreach ($f in $files) {
        $rel = $f.FullName.Substring($root.Length + 1).Replace('\', '/')
        if (-not $hashes.ContainsKey($rel) -or (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash -ne $hashes[$rel]) { return $false }
    }
    $true
}

# The tool is complete and unchanged. Checked once per run: Cinebench alone takes several seconds.
$script:ToolOk = @{}
function Test-KitTool([string]$id) {
    if (-not $script:ToolOk.ContainsKey($id)) {
        $it = $script:ToolItems | Where-Object { $_.Id -eq $id }
        $script:ToolOk[$id] = Test-ToolFiles (Join-Path (Get-KitPaths).Tools $it.Dest) (Get-ToolHashes $it.Dest)
    }
    $script:ToolOk[$id]
}

# Only administrators and the system may own or touch the folder.
function Test-AdminOnlyAcl($acl) {
    $allowed = @('S-1-5-32-544', 'S-1-5-18')
    $sid = [Security.Principal.SecurityIdentifier]
    if ($allowed -notcontains $acl.GetOwner($sid).Value) { return $false }
    foreach ($r in $acl.GetAccessRules($true, $true, $sid)) {
        if ($r.AccessControlType -eq 'Allow' -and $allowed -notcontains $r.IdentityReference.Value) { return $false }
    }
    $true
}

function New-AdminOnlyAcl {
    $acl = New-Object Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection($true, $false)
    $acl.SetOwner((New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-544'))
    foreach ($s in 'S-1-5-32-544', 'S-1-5-18') {
        $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule(
            (New-Object Security.Principal.SecurityIdentifier $s), 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow')))
    }
    $acl
}

# Creates the tools folder. The elevated online run needs it closed to other users. A folder that somebody else
# prepared under the same name is refused, not reused.
function Initialize-ToolsDir {
    $paths = Get-KitPaths
    if (-not $paths.Online -or -not (Test-IsAdmin)) { New-Item -ItemType Directory -Force $paths.Tools | Out-Null; return }
    if (-not (Test-Path -LiteralPath $paths.Tools)) { [void][IO.Directory]::CreateDirectory($paths.Tools, (New-AdminOnlyAcl)) }
    $item = Get-Item -LiteralPath $paths.Tools -Force
    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or -not (Test-AdminOnlyAcl $item.GetAccessControl())) {
        throw "папка $($paths.Tools) доступна не только администраторам, использовать её небезопасно. Удалите её и запустите снова."
    }
}

# Online: the tools folder was made by the kit, so it may be deleted.
function Test-OwnToolsDir {
    $paths = Get-KitPaths
    if (-not $paths.Online -or -not (Test-Path (Join-Path $paths.Tools 'cooling-test-tools.txt'))) { return $false }
    if (-not (Test-IsAdmin)) { return $true }
    $item = Get-Item -LiteralPath $paths.Tools -Force
    -not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -and (Test-AdminOnlyAcl $item.GetAccessControl())
}

function Enable-Tls12 {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
}

# Скачивает недостающие утилиты (или указанные в -Only). Возвращает число неудач.
function Install-KitTools([string[]]$Only, [switch]$Force) {
    $paths = Get-KitPaths
    $oldProgress = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'   # с прогресс-баром Invoke-WebRequest в 5.1 качает в разы медленнее
    Enable-Tls12

    $items = @($script:ToolItems | Where-Object { -not $Only -or $Only -contains $_.Id })
    if ($paths.Online -and (Test-Path -LiteralPath $paths.Tools)) { Initialize-ToolsDir }   # check before trusting what is inside
    $todo = @($items | Where-Object { $Force -or -not (Test-KitTool $_.Id) })
    if ($todo.Count -eq 0) { $ProgressPreference = $oldProgress; return 0 }

    $tmp = Join-Path $paths.Tools '_download'
    Initialize-ToolsDir
    New-Item -ItemType Directory -Force $tmp | Out-Null
    # Метка «папка создана набором»: удалять её автоматически можно только с ней.
    Set-Content (Join-Path $paths.Tools 'cooling-test-tools.txt') 'Утилиты набора cooling-test. Папку можно удалить.' -Encoding UTF8
    $failed = 0
    $total = ($todo | ForEach-Object { $_.SizeMB } | Measure-Object -Sum).Sum
    Write-Info "Нужно скачать около $total МБ."

    foreach ($it in $todo) {
        $dest = Join-Path $paths.Tools $it.Dest
        try {
            Write-Info "Скачиваю $($it.Name) (~$($it.SizeMB) МБ)..."
            $file = Join-Path $tmp ([IO.Path]::GetFileName($it.Url))
            if ($it.Kind -eq 'zip' -and $file -notmatch '\.zip$') { $file += '.zip' }
            $headers = @{ 'User-Agent' = 'Mozilla/5.0' }
            if ($it.ContainsKey('Referer')) { $headers['Referer'] = $it.Referer }
            Invoke-WebRequest -Uri $it.Url -OutFile $file -UseBasicParsing -Headers $headers

            $hash = (Get-FileHash $file -Algorithm SHA256).Hash
            if ($hash -ne $it.Sha256) { throw "SHA256 не совпал: $hash (ожидался $($it.Sha256)). Файл не использую." }

            if (Test-Path $dest) { Remove-Item $dest -Recurse -Force }
            New-Item -ItemType Directory -Force $dest | Out-Null
            if ($it.Kind -eq 'zip') {
                $unz = Join-Path $tmp ($it.Dest + '_unz')
                if (Test-Path $unz) { Remove-Item $unz -Recurse -Force }
                Expand-Archive -Path $file -DestinationPath $unz -Force
                $src = $unz
                $top = @(Get-ChildItem $unz)
                if ($it.ContainsKey('StripTop') -and $top.Count -eq 1 -and $top[0].PSIsContainer) { $src = $top[0].FullName }
                Get-ChildItem $src -Force | Move-Item -Destination $dest
                Remove-Item $file -Force -ErrorAction SilentlyContinue
            } else {
                Move-Item $file (Join-Path $dest $it.Check) -Force
            }
            Get-ChildItem $dest -Recurse -File | Unblock-File -ErrorAction SilentlyContinue
            $script:ToolOk.Remove($it.Id)
            if (-not (Test-KitTool $it.Id)) { throw 'после распаковки набор файлов не совпал с ожидаемым' }
            Write-Ok "$($it.Name): готово."
        } catch {
            $failed++
            Write-Err2 "$($it.Name): $($_.Exception.Message)"
        }
    }
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    $ProgressPreference = $oldProgress
    $failed
}

# Онлайн-режим: удалить скачанные утилиты. Библиотеку LHM, загруженную в процесс, удалить нельзя,
# пока он жив, поэтому удаление делает отдельный скрытый процесс после нашего выхода.
function Get-RemovalCommand([string]$dir, [int]$waitPid) {
    $q = "'" + $dir.Replace("'", "''") + "'"
    "Wait-Process -Id $waitPid -ErrorAction SilentlyContinue; Start-Sleep -Seconds 2; " +
    "for (`$i = 0; `$i -lt 10 -and (Test-Path -LiteralPath $q); `$i++) { Remove-Item -LiteralPath $q -Recurse -Force -ErrorAction SilentlyContinue; Start-Sleep -Seconds 2 }"
}

$script:RemovalStarted = $false
function Remove-KitToolsAfterExit {
    $paths = Get-KitPaths
    if ($script:RemovalStarted -or -not (Test-OwnToolsDir)) { return }
    # Encoded: quotes and spaces in the path survive the command line.
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes((Get-RemovalCommand $paths.Tools $PID)))
    Start-Process powershell.exe -WindowStyle Hidden -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $encoded | Out-Null
    $script:RemovalStarted = $true
    Write-Ok "Скачанные утилиты ($($paths.Tools)) удалятся сразу после закрытия окна."
}

# Онлайн-режим: перед загрузкой проверить интернет и место во временной папке.
function Assert-OnlineReady([int]$needMB) {
    $paths = Get-KitPaths
    Enable-Tls12
    try {
        $drive = New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($paths.Tools))
        $free = [math]::Floor($drive.AvailableFreeSpace / 1MB)
        if ($free -lt $needMB) { throw "на диске $($drive.Name) свободно $free МБ, для утилит нужно около $needMB МБ" }
    } catch [IO.IOException] { }
    try {
        $r = [Net.WebRequest]::Create('https://github.com')
        $r.Method = 'HEAD'; $r.Timeout = 10000
        $r.GetResponse().Close()
    } catch {
        throw "нет доступа в интернет (github.com): $($_.Exception.Message)"
    }
}

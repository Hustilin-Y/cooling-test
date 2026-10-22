@echo off
setlocal
if not exist "%~dp0lib\common.ps1" (
  echo Extract the whole archive to a folder first, then run this file from that folder.
  pause
  exit /b 1
)
set "KIT_PS1=%~dp0check-sensors.ps1"
set "KIT_ARGS=%*"
net session >nul 2>&1
if errorlevel 1 (
  echo Requesting administrator rights...
  powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "try { Start-Process -FilePath 'powershell.exe' -Verb RunAs -ErrorAction Stop -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File \"' + $env:KIT_PS1 + '\" ' + $env:KIT_ARGS) } catch { Write-Host 'Administrator rights were not granted - start the .bat again and confirm UAC.' -ForegroundColor Yellow; exit 1 }"
  exit /b
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%KIT_PS1%" %*
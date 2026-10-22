@echo off
setlocal
if not exist "%~dp0lib\common.ps1" (
  echo Extract the whole archive to a folder first, then run this file from that folder.
  pause
  exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup-tools.ps1" %*
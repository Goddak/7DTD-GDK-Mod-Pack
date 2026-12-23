@echo off
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0Update-GDK-Mod-Pack.ps1" -NoPause %*
set "UpdaterExit=%ERRORLEVEL%"
pause
exit /b %UpdaterExit%

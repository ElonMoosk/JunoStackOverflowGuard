@echo off
rem Juno StackOverflowGuard uninstaller (double-click). Pass -Purge to also delete the folder and its backups.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0uninstall.ps1" %*
echo.
pause

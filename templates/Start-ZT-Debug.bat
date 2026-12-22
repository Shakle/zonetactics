@echo off
setlocal
set "ADDON_DIR=%~dp0"
if exist "%ADDON_DIR%Start-ZT.exe" (
    start "" "%ADDON_DIR%Start-ZT.exe" -dbg %*
    exit /b 0
)
if exist "%ADDON_DIR%Start-ZT.bat" (
    call "%ADDON_DIR%Start-ZT.bat" -dbg %*
    exit /b %ERRORLEVEL%
)
echo [ERROR] Start-ZT.exe / Start-ZT.bat not found next to Start-ZT-Debug.bat.
pause
exit /b 1

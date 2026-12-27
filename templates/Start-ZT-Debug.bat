@echo off
setlocal
set "ADDON_DIR=%~dp0"
rem Under Steam wait for the game, otherwise Steam may think that it has already closed.
set "WAIT="
if defined SteamAppId set "WAIT=/wait"
if defined SteamGameId set "WAIT=/wait"
if exist "%ADDON_DIR%Start-ZT.exe" (
    start "" %WAIT% "%ADDON_DIR%Start-ZT.exe" -dbg %*
    exit /b 0
)
if exist "%ADDON_DIR%Start-ZT.bat" (
    call "%ADDON_DIR%Start-ZT.bat" -dbg %*
    exit /b %ERRORLEVEL%
)
echo [ERROR] Start-ZT.exe / Start-ZT.bat not found next to Start-ZT-Debug.bat.
pause
exit /b 1

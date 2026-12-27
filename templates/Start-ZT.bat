@echo off
setlocal
set "ADDON_DIR=%~dp0"
set "GW_ROOT="
set "ADDON_REL="

for %%I in ("%ADDON_DIR%.") do (
    set "LEAF=%%~nxI"
    set "P1=%%~dpI"
)
if exist "%P1%fsgame.ltx" (
    set "GW_ROOT=%P1%"
    set "ADDON_REL=%LEAF%"
    goto :found_root
)
for %%I in ("%P1%.") do (
    set "PARENT_LEAF=%%~nxI"
    set "P2=%%~dpI"
)
if exist "%P2%fsgame.ltx" (
    set "GW_ROOT=%P2%"
    set "ADDON_REL=%PARENT_LEAF%\%LEAF%"
    goto :found_root
)
if exist "%ADDON_DIR%fsgame.ltx" if exist "%ADDON_DIR%addons\zonetactics\bin\xrEngine.exe" (
    set "GW_ROOT=%ADDON_DIR%"
    set "ADDON_REL=addons\zonetactics"
    set "ADDON_DIR=%ADDON_DIR%addons\zonetactics\"
    goto :found_root
)

echo [ERROR] fsgame.ltx not found in parent Global War folder.
echo Extract the archive into Global War 0.5.5 so that addons\zonetactics\Start-ZT.bat is inside the game folder.
pause
exit /b 1

:found_root
if not exist "%ADDON_DIR%bin\xrEngine.exe" (
    echo [ERROR] %ADDON_REL%\bin\xrEngine.exe not found.
    echo Download the Windows x64 engine package for Global War - Zone Tactics (ZT) and extract it into Global War 0.5.5.
    pause
    exit /b 1
)
if not exist "%ADDON_DIR%gamedata" (
    echo [ERROR] %ADDON_REL%\gamedata not found.
    pause
    exit /b 1
)

rem Under Steam wait for the game, otherwise Steam may think that it has already closed.
set "WAIT="
if defined SteamAppId set "WAIT=/wait"
if defined SteamGameId set "WAIT=/wait"
set "PATH=%ADDON_DIR%bin;%GW_ROOT%bin;%PATH%"
start "" %WAIT% /D "%GW_ROOT%" "%ADDON_DIR%bin\xrEngine.exe" -addon_gamedata "%ADDON_REL%\gamedata" %*
endlocal

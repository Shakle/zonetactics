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

set "COP_FOUND=0"
rem Steam Classic CoP (41700)
reg query "HKCU\Software\Valve\Steam\Apps\41700" /v Installed 2>nul | findstr /i "0x1" >nul && set "COP_FOUND=1"
if "%COP_FOUND%"=="0" reg query "HKLM\SOFTWARE\WOW6432Node\Valve\Steam\Apps\41700" /v directx >nul 2>&1 && set "COP_FOUND=1"
if "%COP_FOUND%"=="0" reg query "HKLM\SOFTWARE\Valve\Steam\Apps\41700" /v directx >nul 2>&1 && set "COP_FOUND=1"
if "%COP_FOUND%"=="0" reg query "HKLM\SOFTWARE\WOW6432Node\Valve\Steam\Apps\41700" /v Installed 2>nul | findstr /i "0x1" >nul && set "COP_FOUND=1"
if "%COP_FOUND%"=="0" reg query "HKLM\SOFTWARE\Valve\Steam\Apps\41700" /v Installed 2>nul | findstr /i "0x1" >nul && set "COP_FOUND=1"
rem Steam Enhanced Edition CoP (2427430)
if "%COP_FOUND%"=="0" reg query "HKCU\Software\Valve\Steam\Apps\2427430" /v Installed 2>nul | findstr /i "0x1" >nul && set "COP_FOUND=1"
if "%COP_FOUND%"=="0" reg query "HKLM\SOFTWARE\WOW6432Node\Valve\Steam\Apps\2427430" /v directx >nul 2>&1 && set "COP_FOUND=1"
if "%COP_FOUND%"=="0" reg query "HKLM\SOFTWARE\Valve\Steam\Apps\2427430" /v directx >nul 2>&1 && set "COP_FOUND=1"
if "%COP_FOUND%"=="0" reg query "HKLM\SOFTWARE\WOW6432Node\Valve\Steam\Apps\2427430" /v Installed 2>nul | findstr /i "0x1" >nul && set "COP_FOUND=1"
if "%COP_FOUND%"=="0" reg query "HKLM\SOFTWARE\Valve\Steam\Apps\2427430" /v Installed 2>nul | findstr /i "0x1" >nul && set "COP_FOUND=1"
rem Retail / GSC installer
if "%COP_FOUND%"=="0" reg query "HKLM\SOFTWARE\WOW6432Node\GSC Game World\STALKER-COP" /v installpath >nul 2>&1 && set "COP_FOUND=1"
if "%COP_FOUND%"=="0" reg query "HKLM\SOFTWARE\GSC Game World\STALKER-COP" /v installpath >nul 2>&1 && set "COP_FOUND=1"
rem GOG Classic CoP (1207660583)
if "%COP_FOUND%"=="0" reg query "HKLM\SOFTWARE\WOW6432Node\GOG.com\Games\1207660583" /v path >nul 2>&1 && set "COP_FOUND=1"
if "%COP_FOUND%"=="0" reg query "HKLM\SOFTWARE\GOG.com\Games\1207660583" /v path >nul 2>&1 && set "COP_FOUND=1"
if "%COP_FOUND%"=="0" reg query "HKCU\SOFTWARE\GOG.com\Games\1207660583" /v path >nul 2>&1 && set "COP_FOUND=1"
if "%COP_FOUND%"=="0" reg query "HKLM\SOFTWARE\WOW6432Node\GOG.com\Games\1207660583" /v exe >nul 2>&1 && set "COP_FOUND=1"
if "%COP_FOUND%"=="0" reg query "HKLM\SOFTWARE\GOG.com\Games\1207660583" /v exe >nul 2>&1 && set "COP_FOUND=1"
if "%COP_FOUND%"=="0" reg query "HKCU\SOFTWARE\GOG.com\Games\1207660583" /v exe >nul 2>&1 && set "COP_FOUND=1"
rem GOG Enhanced Edition CoP (1525093053)
if "%COP_FOUND%"=="0" reg query "HKLM\SOFTWARE\WOW6432Node\GOG.com\Games\1525093053" /v path >nul 2>&1 && set "COP_FOUND=1"
if "%COP_FOUND%"=="0" reg query "HKLM\SOFTWARE\GOG.com\Games\1525093053" /v path >nul 2>&1 && set "COP_FOUND=1"
if "%COP_FOUND%"=="0" reg query "HKCU\SOFTWARE\GOG.com\Games\1525093053" /v path >nul 2>&1 && set "COP_FOUND=1"
if "%COP_FOUND%"=="0" reg query "HKLM\SOFTWARE\WOW6432Node\GOG.com\Games\1525093053" /v exe >nul 2>&1 && set "COP_FOUND=1"
if "%COP_FOUND%"=="0" reg query "HKLM\SOFTWARE\GOG.com\Games\1525093053" /v exe >nul 2>&1 && set "COP_FOUND=1"
if "%COP_FOUND%"=="0" reg query "HKCU\SOFTWARE\GOG.com\Games\1525093053" /v exe >nul 2>&1 && set "COP_FOUND=1"

if "%COP_FOUND%"=="0" (
    echo [ERROR] Original S.T.A.L.K.E.R.: Call of Pripyat installation not detected.
    echo Global War - Zone Tactics (ZT) requires a valid copy of the original game ^(Steam, GOG, or retail^).
    echo Steam: https://store.steampowered.com/app/41700/
    echo GOG:   https://www.gog.com/en/games?developers=gsc-game-world
    echo.
    echo [ERROR] Не найдена оригинальная игра S.T.A.L.K.E.R.: Зов Припяти.
    echo Для запуска аддона требуется установленная копия оригинала ^(Steam, GOG или коробочная версия^).
    pause
    exit /b 1
)

set "PATH=%ADDON_DIR%bin;%GW_ROOT%bin;%PATH%"
start "" /D "%GW_ROOT%" "%ADDON_DIR%bin\xrEngine.exe" -addon_gamedata "%ADDON_REL%\gamedata" %*
endlocal

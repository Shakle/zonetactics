@echo off
setlocal
cd /d "%~dp0"

if not exist "addons\zt\bin\xrEngine.exe" (
    echo [ERROR] addons\zt\bin\xrEngine.exe not found.
    echo Download the Windows x64 engine package for Global War — Zone Tactics (ZT) and extract it into this folder.
    pause
    exit /b 1
)
if not exist "addons\zt\gamedata" (
    echo [ERROR] addons\zt\gamedata not found.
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
    echo Global War — Zone Tactics (ZT) requires a valid copy of the original game ^(Steam, GOG, or retail^).
    echo Steam: https://store.steampowered.com/app/41700/
    echo GOG:   https://www.gog.com/en/games?developers=gsc-game-world
    echo.
    echo [ERROR] Не найдена оригинальная игра S.T.A.L.K.E.R.: Зов Припяти.
    echo Для запуска аддона требуется установленная копия оригинала ^(Steam, GOG или коробочная версия^).
    pause
    exit /b 1
)

set "PATH=%~dp0addons\zt\bin;%~dp0bin;%PATH%"
start "" "addons\zt\bin\xrEngine.exe" -addon_gamedata addons\zt\gamedata %*
endlocal

@echo off
setlocal
cd /d "%~dp0"

if not exist "addons\alt_ai\bin\xrEngine.exe" (
    echo [ERROR] addons\alt_ai\bin\xrEngine.exe not found.
    echo Download the Windows x64 engine package for Global War Alt-AI and extract it into this folder.
    pause
    exit /b 1
)
if not exist "addons\alt_ai\gamedata" (
    echo [ERROR] addons\alt_ai\gamedata not found.
    pause
    exit /b 1
)

set "PATH=%~dp0addons\alt_ai\bin;%~dp0bin;%PATH%"
start "" "addons\alt_ai\bin\xrEngine.exe" -addon_gamedata addons\alt_ai\gamedata %*
endlocal

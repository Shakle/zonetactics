# Локальная сборка Windows x64 (`xrEngine.exe` + DLL + `Start-ZT.exe`)

Для локальной сборки в Windows 11 виртуалке нужны **только Git и Visual Studio 2022 Build Tools**.
CMake, 7-Zip и ручная установка NuGet **не нужны** — скрипт собирает с `BugTrap.dll` (уже в репозитории) и сам докачивает `nuget.exe`.

## Шаг 1 — установить софт в Windows (PowerShell от администратора)

```powershell
winget install --id Git.Git -e
winget install --id Microsoft.VisualStudio.2022.BuildTools -e --override "--wait --passive --add Microsoft.VisualStudio.Workload.VCTools --add Microsoft.VisualStudio.Component.VC.Tools.x86.x64 --add Microsoft.VisualStudio.Component.VC.ATLMFC --includeRecommended"
```

После установки закройте и заново откройте PowerShell (чтобы обновился `PATH`).

## Шаг 2 — собрать движок и `Start-ZT.exe`

Укажите путь к общей папке Mac (например, `Z:\` или `\\Mac\Home\...` — либо скопируйте `engine-src` и `build_win64_local.ps1` на диск `C:`):

```powershell
powershell -ExecutionPolicy Bypass -File "X:\gw-alt-ai-addon\tools\build_win64_local.ps1" `
  -EngineSrc "X:\Global-War-Mac\macos-native\engine-src" `
  -CopyOutTo "X:\gw-alt-ai-addon\win64-bin"
```

*(Замените `X:` на букву/путь вашей общей папки `WD 512GB`.)*

Скрипт сам:
- скопирует исходники на локальный NTFS (`C:\gw-build\engine-src`, быстрее и надёжнее);
- подтянет сабмодули через `git`;
- загрузит `VsDevCmd.bat -arch=amd64`;
- скачает `nuget.exe` (если его нет) и выполнит `nuget restore`;
- соберёт `XR_3DA` (`Release | x64` (shared DLL, как в официальном Global War), `UseSentry=false`) и `Start-ZT.exe`;
- соберёт готовые `.exe`/`.dll` в `C:\gw-build\win64-bin` и скопирует в `win64-bin`.

Для быстрой повторной пересборки без повторного копирования исходников добавьте `-SkipCopy`.

## Шаг 3 — упаковать `GW-ZT-1.0.6-patch1-win64.zip` на Mac

```bash
/opt/homebrew/bin/python3.14 "/Volumes/WD 512GB/gw-alt-ai-addon/tools/build_release.py" \
  --win-bin-dir "/Volumes/WD 512GB/gw-alt-ai-addon/win64-bin" \
  --macos-bin "/Volumes/WD 512GB/Global-War-Mac/macos-native/prebuilt/bin/xr_3da"
```

Готовый архив появится в `dist/GW-ZT-1.0.6-patch1-win64.zip` (всё изолировано внутри `addons/zonetactics/`: `Start-ZT.exe` в `addons/zonetactics/Start-ZT.exe`, `xrEngine.exe` + DLL в `addons/zonetactics/bin/` и обновлённым `SHA256SUMS.txt`).

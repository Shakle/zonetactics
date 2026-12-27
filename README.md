<p align="center">
  <img src="docs/cover-ru.jpg" alt="Global War — Тактика Зоны (Zone Tactics)" width="100%">
</p>

<h1 align="center">Global War — Тактика Зоны (Zone Tactics)</h1>

<p align="center">
  <img src="https://img.shields.io/badge/version-1.0.5--patch1-amber" alt="Version">
  <img src="https://img.shields.io/badge/Global%20War-0.5.5%20%2B%20patch5-blue" alt="Global War">
  <img src="https://img.shields.io/badge/platform-Windows%20x64%20%7C%20macOS%20ARM64-lightgrey" alt="Platforms">
  <img src="https://img.shields.io/badge/license-MIT-green" alt="License">
</p>

Неофициальный аддон-переработка боевого ИИ, отрядной тактики и стабильности движка для **S.T.A.L.K.E.R.: Global War 0.5.5**.  
Репозиторий хранит **всё необходимое для разработки и восстановления проекта на новом устройстве** (кроме самой игры Global War и скомпилированных бинарников).

## Что внутри

- **Отрядная тактика и боевой ИИ:** общее оповещение о контакте, роли обороны и штурма (`hold` / `move` / `cover` / `storm`), фланговые обходы, дозачистка, оценка укрытий лучами и честная оптика.
- **Укрытия, медицина и эффекты:** временные тактические `SmartCover` (не пишутся в `.scop`), шанс ранения вместо смерти, скриптовые аптечки с сохранением ванильного лута, эффекты попаданий (`gw_hit_fx`), орда зомбированных (`gw_zombied`).
- **Правки движка OpenXRay:** изолированный Overlay VFS (`-addon_gamedata`), многоэтажная навигация, граф, клики по меткам в КПК, защита контроллеров мутантов и выход без зависаний.
- **Безопасная установка:** всё изолировано в `addons/zonetactics/` — ванильные файлы игры и кастом из Редактора фракций не перезаписываются, сохранения совместимы в обе стороны.

## Структура репозитория

| Папка | Назначение |
| --- | --- |
| `gamedata/` | Чистая дельта скриптов и конфигов аддона (206 файлов) |
| `macos-overlays/` | Шейдеры, шрифты и фиксы регистра для macOS |
| `engine/` | Патч, оверлей и метаданные форка `ChugunovRoman/xray-16` (`dc4d8a9`) |
| `launcher/` | Патч, оверлей и метаданные Tauri-лаунчера `ChugunovRoman/launcher-gw` (`cc3bbf9`) |
| `macos-native/` | Скрипты запуска/сборки для macOS, доки, полный набор тестов и QA-стенд |
| `tests/` | Автотесты аддона (LuaJIT) |
| `tools/` | `workspace_sync.py`, `audit_delta.py`, `build_release.py`, `build_win64_local.ps1` |
| `templates/` · `docs/` | Шаблоны пускачей, обложка, патч-ноуты и техническая документация |

> **Не хранятся в git:** сам Global War 0.5.5 (`database/`, ванильная `gamedata/`, `patches-0.5.5/`), скомпилированные бинарники (`dist/`, `win64-bin/`, `prebuilt/`), бэкапы, логи и кеши.

## Быстрое восстановление на новом устройстве

### 1. Клонировать репозиторий

```bash
git clone https://github.com/Shakle/zonetactics.git
cd zonetactics
```

### 2. Восстановить исходники движка, лаунчера и окружения

**macOS (поверх чистого Global War 0.5.5):**
```bash
python3 tools/workspace_sync.py restore --game-root "/path/to/Global-War-0.5.5"
```

**Windows (только движок для сборки):**
```powershell
python tools\workspace_sync.py restore --engine-only --engine-dir C:\gw-build\engine-src
```

Скрипт сам скачает нужные базовые коммиты, применит патчи `engine/` и `launcher/`, скопирует оверлеи, сабмодули, тесты, QA-стенд и `.command`-скрипты (игровая `gamedata/` и `database/` не затрагиваются).

### 3. Сборка, тесты и синхронизация

- **Windows движок (`xrEngine.exe` + DLL + `Start-ZT.exe`):** через `tools/build_win64_local.ps1` — подробно в [tools/BUILD-WIN64.md](tools/BUILD-WIN64.md).
- **macOS движок и лаунчер:** флаги CMake см. в [`engine/overlay/.github/workflows/build-zt.yml`](engine/overlay/.github/workflows/build-zt.yml); сборка лаунчера — `bash "<game-root>/Build-Launcher-Mac.command"`.
- **Тесты и аудит:**
  ```bash
  luajit tests/test_gw_ai_medkits.lua gamedata/scripts
  luajit tests/test_gw_offline_garrison.lua gamedata/scripts
  luajit tests/test_post_combat_idle.lua gamedata/scripts
  python3 tools/audit_delta.py --verify . --strict
  ```
- **Упаковка релизного архива:** `python3 tools/build_release.py --macos-bin <xr_3da> --win-bin-dir <win64-bin>`.
- **Экспорт новых правок обратно в репо перед коммитом:**
  ```bash
  python3 tools/workspace_sync.py export --game-root "/path/to/Global-War-0.5.5"
  ```

## Документация

- [Описание и патч-ноут](docs/PATCH-NOTES.md) · [Документация для разработчиков](docs/DEVELOPER-GUIDE.md) · [Changelog](CHANGELOG.md)
- [Локальная сборка Win64](tools/BUILD-WIN64.md) · [Нативный QA-стенд macOS](macos-native/native-qa/README.md) · [Лицензия MIT](LICENSE)

<p align="center"><sub>Неофициальная некоммерческая модификация, не связанная с GSC Game World. Оригинальные игровые ассеты не включены.</sub></p>

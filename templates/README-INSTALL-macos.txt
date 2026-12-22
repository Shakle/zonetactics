Global War — Тактика Зоны (Zone Tactics) 1.0.0 (macOS ARM64)
============================================================

RU — Установка (офлайн, без перезаписи ванильных файлов)
-------------------------------------------------------
Предварительно скачайте:
1. Установленную лицензионную копию S.T.A.L.K.E.R.: Зов Припяти (Steam, Enhanced Edition,
   GOG или коробочная версия) — обязательное требование для запуска аддона.
2. Чистый Global War 0.5.5 (с установленными патчами 0.5.5-patch1..5).
3. Архив аддона GW-ZT-1.0.0-macos-arm64.zip.

Установка (через GWD Launcher Mac.app):
1. Откройте GWD Launcher Mac.app, выберите (или добавьте локально) папку Global War 0.5.5.
2. В блоке «Тактика Зоны (Zone Tactics)» нажмите «Установить из .zip» и выберите
   GW-ZT-1.0.0-macos-arm64.zip.
3. Лаунчер проверит addon.json и SHA-256 и аккуратно распакует аддон
   в addons/zonetactics/, не трогая корень, bin/ и gamedata/.
4. Если оригинальный S.T.A.L.K.E.R.: Зов Припяти не определился автоматически (Steam,
   CrossOver, Whisky, Heroic), нажмите «Указать папку CoP» и выберите папку оригинала.
5. Переключайте галочку «Вкл / Выкл» в любой момент перед запуском:
   - Выкл -> чистый Global War
   - Вкл  -> Global War + Тактика Зоны 1.0.0 (над версией игры появится янтарная строка «Тактика Зоны 1.0.0»)

Резервный запуск из Terminal (и режим со спавнером):
- Обычный запуск: addons/zonetactics/Start-ZT-Mac.command
- Запуск со спавнером (-dbg, клавиша S в главном меню): addons/zonetactics/Start-ZT-Debug-Mac.command
- Логи боя и движка (appdata/logs/openxray_*.log и squad_debug.log) пишутся всегда автоматически.

Примечание для macOS (Gatekeeper):
Если macOS блокирует неподписанное приложение, выполните в Terminal:
  xattr -dr com.apple.quarantine "/путь/к/GWD Launcher Mac.app"

Сохранения и кастомное вооружение:
- Файлы configs/misc/armament/*.ltx, csky_default_squads.ltx, character_desc_*.xml и all.spawn
  НЕ изменяются аддоном — ваш кастом из Редактора фракций сохраняется.
- Выдача аптечек NPC работает через gw_ai_medkits.script. По умолчанию
  (ensure_npc_medkits_keep_vanilla_loot = true в configs/ai_tweaks/gw_squad_combat.ltx)
  неиспользованные скриптовые аптечки удаляются при смерти NPC, сохраняя ванильный лут.
- Временные тактические укрытия (gw_tactical_smart_cover) не пишутся в .scop, чтобы сохранения
  оставались совместимыми между аддоном и ванилой.

Лаунчер, текстуры и оружейные паки:
- Патчи 0.5.5-patch1..5, проверка целостности, Редактор фракций, профили клавиш и настройки
  (user.ltx, alife.ltx) работают автоматически. Флаг -dbg можно включить через галочку
  «Спавнер» в лаунчере либо через Start-ZT-Debug-Mac.command.
- Текстуры, модели, звуки, погода, шейдеры, HUD, броня и оружейные паки (configs/weapons/,
  configs/items/, configs/misc/armament/, configs/misc/trade/) работают без конфликтов.
- Если крупный оружейный пак правит configs/system.ltx (новые #include) или
  configs/creatures/damages.ltx, перенесите его правки в одноимённые файлы внутри
  addons/zonetactics/gamedata/configs/.

Документация в архиве:
- PATCH-NOTES.md     — подробное описание всех систем аддона и готовые пункты для патч-ноута.
- DEVELOPER-GUIDE.md — техническая карта изменений движка (C++), скриптов (Lua) и конфигов,
                       инструкция по переиспользованию наработок в других модах.

EN — Quick Install (Offline, Non-Destructive Overlay)
-----------------------------------------------------
Pre-download:
1. An installed licensed copy of S.T.A.L.K.E.R.: Call of Pripyat (Steam, Enhanced Edition,
   GOG, or retail) — required to launch Zone Tactics (ZT).
2. Clean Global War 0.5.5 (with patches 0.5.5-patch1..5).
3. The macOS ARM64 addon archive GW-ZT-1.0.0-macos-arm64.zip.

Install (via GWD Launcher Mac.app):
Select your GW 0.5.5 folder -> "Install from .zip" -> if original Call of Pripyat is not
auto-detected (Steam / CrossOver / Whisky / Heroic), pick its folder in the addon card ->
toggle On/Off anytime before launch.

Direct CLI launch (and spawner mode):
- Normal launch: addons/zonetactics/Start-ZT-Mac.command
- Spawner mode (-dbg, key S in the main menu): addons/zonetactics/Start-ZT-Debug-Mac.command
- Logs (appdata/logs/openxray_*.log and squad_debug.log) are always written automatically.

macOS Gatekeeper note:
If macOS blocks the unsigned app bundle, run in Terminal:
  xattr -dr com.apple.quarantine "/path/to/GWD Launcher Mac.app"

Launcher settings, textures, and weapon packs:
- Patches 0.5.5-patch1..5, integrity checks, Faction Editor, key profiles, and saved launcher
  settings (user.ltx, alife.ltx) work automatically. Enable -dbg via the launcher spawner
  toggle or via Start-ZT-Debug-Mac.command.
- Texture, model, sound, weather, shader, HUD, armor, and weapon packs (configs/weapons/,
  configs/items/, configs/misc/armament/, configs/misc/trade/) work without conflicts.
- If a weapon pack edits configs/system.ltx (new #includes) or configs/creatures/damages.ltx,
  merge those edits into addons/zonetactics/gamedata/configs/.

Documentation included:
- PATCH-NOTES.md     — detailed feature breakdown and release note highlights.
- DEVELOPER-GUIDE.md — technical reference of C++ engine patches, Lua scripts, configs,
                       and how to reuse/port components into other mods.

Credits & License / Авторы и лицензия
-------------------------------------
RU:
Неофициальная, строго бесплатная, некоммерческая фанатская модификация для
вселенной S.T.A.L.K.E.R. (права принадлежат GSC Game World). Не связана
официально с GSC Game World, OpenXRay или Global War Developers и не одобрена
ими. Архив НЕ содержит оригинальных игровых ассетов GSC Game World.

Лицензия: MIT (см. файлы LICENSE и THIRD-PARTY-LICENSES.txt).
Создано на базе OpenXRay (MIT, Copyright © 2014-2025 OpenXRay and contributors),
Global War / xray-16 и launcher-gw (MIT, ChugunovRoman / Global War Developers)
и Call of Chernobyl (TeamEPIC / Alundaio).

Купить оригинальные игры S.T.A.L.K.E.R.:
  - GSC Game World: https://www.gsc-game.com/
  - Steam:          https://store.steampowered.com/developer/GSCGameWorld
  - GOG:            https://www.gog.com/en/games?developers=gsc-game-world
Правила GSC Game World:
  - EULA:       https://www.gsc-game.com/eula/
  - Guidelines: https://www.gsc-game.com/guidelines/

EN:
Unofficial, strictly free, non-commercial fan-made modification based on the
S.T.A.L.K.E.R. universe (created and owned by GSC Game World). Has no official
affiliation with or endorsement by GSC Game World, OpenXRay, or Global War
Developers. Contains NO original GSC Game World game assets.

License: MIT (see LICENSE and THIRD-PARTY-LICENSES.txt).
Built on OpenXRay (MIT, Copyright © 2014-2025 OpenXRay and contributors),
Global War / xray-16 & launcher-gw (MIT, ChugunovRoman / Global War Developers),
and Call of Chernobyl (TeamEPIC / Alundaio).

Purchase original S.T.A.L.K.E.R. games:
  - GSC Game World: https://www.gsc-game.com/
  - Steam:          https://store.steampowered.com/developer/GSCGameWorld
  - GOG:            https://www.gog.com/en/games?developers=gsc-game-world
GSC Game World policies:
  - EULA:       https://www.gsc-game.com/eula/
  - Guidelines: https://www.gsc-game.com/guidelines/

Global War — Тактика Зоны (Zone Tactics) 1.0.6 - Патч 1
==============================================

RU — Установка (офлайн, без перезаписи ванильных файлов)
-------------------------------------------------------
Предварительно скачайте:
1. Установленную лицензионную копию S.T.A.L.K.E.R.: Зов Припяти (Steam, Enhanced Edition,
   GOG или коробочная версия) — обязательное требование для запуска аддона.
2. Чистый Global War 0.5.5 (с установленными патчами 0.5.5-patch1..5).
3. Архив аддона под вашу ОС:
   - Windows: GW-ZT-1.0.6-patch1-win64.zip
   - macOS:   GW-ZT-1.0.6-patch1-macos-arm64.zip

Windows (2 шага — полностью изолированная папка, 0 файлов в корне):
1. Откройте GW-ZT-1.0.6-patch1-win64.zip и перетащите папку addons в папку Global War 0.5.5
   (рядом с fsgame.ltx). В корне НЕ появится ни одного лишнего файла —
   всё содержимое аддона ляжет в одну папку addons\zonetactics\.
   (Если распаковать архив целиком, рядом добавится только эта инструкция README-INSTALL.txt.)
2. Откройте addons\zonetactics\ и запускайте Start-ZT.exe (при желании
   создайте ярлык на рабочий стол; резервный вариант — Start-ZT.bat).
   Для запуска со спавнером (-dbg, клавиша S в главном меню) запускайте
   Start-ZT-Debug.bat — логи боя и движка (appdata\logs\openxray_*.log)
   пишутся всегда автоматически даже в обычном Start-ZT.exe.
   Пускач сам найдёт fsgame.ltx в корне Global War, подключит все файлы
   игры (database, gamedata, appdata с сейвами) и проверит наличие
   оригинального S.T.A.L.K.E.R.: Зов Припяти в реестре Windows.
   В главном меню над версией игры появится янтарная строка «Тактика Зоны 1.0.6 - Патч 1».
   Для игры в чистый Global War запускайте официальный Global War Launcher.
   Запуск через Steam (статус «в игре», оверлей и скриншоты Steam): оригинальный Зов Припяти
   должен быть установлен в Steam, его файлы менять не нужно. В свойствах игры в Steam
   впишите в «Параметры запуска» свой путь, кавычки и %command% обязательны:
     "D:\Games\Global War\addons\zonetactics\Start-ZT.exe" %command%
   Со спавнером:
     "D:\Games\Global War\addons\zonetactics\Start-ZT.exe" -dbg %command%
   Для полного удаления аддона достаточно удалить папку addons\zonetactics\.

macOS (через GWD Launcher Mac.app):
1. Откройте GWD Launcher Mac.app, выберите (или добавьте локально) папку Global War 0.5.5.
2. В блоке «Тактика Зоны (Zone Tactics)» нажмите «Установить из .zip» и выберите
   GW-ZT-1.0.6-patch1-macos-arm64.zip.
3. Лаунчер проверит addon.json и SHA-256 и аккуратно распакует аддон
   в addons/zonetactics/, не трогая корень, bin/ и gamedata/.
4. Если оригинальный S.T.A.L.K.E.R.: Зов Припяти не определился автоматически (Steam,
   CrossOver, Whisky, Heroic), нажмите «Указать папку CoP» и выберите папку оригинала.
5. Переключайте галочку «Вкл / Выкл» в любой момент перед запуском:
   - Выкл -> чистый Global War
   - Вкл  -> Global War + Тактика Зоны 1.0.6 - Патч 1 (над версией игры появится янтарная строка «Тактика Зоны 1.0.6 - Патч 1»)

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

Официальный лаунчер, текстуры и оружейные паки:
- Патчи 0.5.5-patch1..5, проверка целостности, Редактор фракций, профили клавиш и настройки
  (user.ltx, alife.ltx) работают автоматически. Для спавнера (-dbg) используйте
  Start-ZT-Debug.bat (или Start-ZT-Debug-Mac.command на macOS), а остальные флаги
  командной строки из лаунчера (-noprefetch, -no_staging и т.д.) передавайте через
  ярлык Start-ZT.exe. Логи пишутся всегда автоматически в appdata\logs\.
- Текстуры, модели, звуки, погода, шейдеры, HUD, броня и оружейные паки (configs/weapons/,
  configs/items/, configs/misc/armament/, configs/misc/trade/) работают без конфликтов.
- Если крупный оружейный пак правит configs/system.ltx (новые #include) или
  configs/creatures/damages.ltx, перенесите его правки в одноимённые файлы внутри
  addons\zonetactics\gamedata\configs\.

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
3. The Zone Tactics (ZT) archive for your platform (win64 or macos-arm64).

Windows (2 steps — fully isolated folder, zero root files):
1. Open GW-ZT-1.0.6-patch1-win64.zip and drag the addons folder into your Global War 0.5.5 root
   (next to fsgame.ltx). Zero extra files are added to the game root; everything lives
   inside addons\zonetactics\. (Extracting the whole archive also works and only adds
   README-INSTALL.txt.)
2. Open addons\zonetactics\ and run Start-ZT.exe (feel free to make a desktop shortcut;
   Start-ZT.bat is kept as fallback). Use Start-ZT-Debug.bat to launch with the spawner
   (-dbg, key S in the main menu). Logs (appdata\logs\openxray_*.log)
   are always written automatically even in normal Start-ZT.exe mode. It uses all Global War files (database, gamedata,
   appdata/saves) and checks the Windows Registry for original Call of Pripyat.
   Use the official Global War Launcher for vanilla Global War and updates.
   Launching through Steam (in-game status, Steam overlay and screenshots): the original
   Call of Pripyat must be installed in Steam; leave its files as they are. In the game's
   Steam properties, set Launch Options to your own path, keeping the quotes and %command%:
     "D:\Games\Global War\addons\zonetactics\Start-ZT.exe" %command%
   With the spawner:
     "D:\Games\Global War\addons\zonetactics\Start-ZT.exe" -dbg %command%
   To uninstall completely, just delete addons\zonetactics\.

macOS (via GWD Launcher Mac.app):
Select your GW 0.5.5 folder -> "Install from .zip" -> if original Call of Pripyat is not
auto-detected (Steam / CrossOver / Whisky / Heroic), pick its folder in the addon card ->
toggle On/Off anytime before launch.

Official launcher settings, textures, and weapon packs:
- Patches 0.5.5-patch1..5, integrity checks, Faction Editor, key profiles, and saved launcher
  settings (user.ltx, alife.ltx) work automatically. Use Start-ZT-Debug.bat (or
  Start-ZT-Debug-Mac.command on macOS) for the spawner (-dbg); other command-line flags
  (-noprefetch, -no_staging, etc.) can be added to a Start-ZT.exe shortcut. Logs are
  always written automatically to appdata\logs\.
- Texture, model, sound, weather, shader, HUD, armor, and weapon packs (configs/weapons/,
  configs/items/, configs/misc/armament/, configs/misc/trade/) work without conflicts.
- If a weapon pack edits configs/system.ltx (new #includes) or configs/creatures/damages.ltx,
  merge those edits into addons\zonetactics\gamedata\configs\.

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

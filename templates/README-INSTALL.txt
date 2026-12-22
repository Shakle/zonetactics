Global War — Тактика Зоны (Zone Tactics) 1.0.0
==============================================

RU — Установка (офлайн, без перезаписи ванильных файлов)
-------------------------------------------------------
Предварительно скачайте:
1. Установленную лицензионную копию S.T.A.L.K.E.R.: Зов Припяти (Steam, Enhanced Edition,
   GOG или коробочная версия) — обязательное требование для запуска аддона.
2. Чистый Global War 0.5.5 (с установленными патчами 0.5.5-patch1..5).
3. Архив аддона под вашу ОС:
   - Windows: GW-ZT-1.0.0-win64.zip
   - macOS:   GW-ZT-1.0.0-macos-arm64.zip

Windows (2 шага — полностью изолированная папка, 0 файлов в корне):
1. Откройте GW-ZT-1.0.0-win64.zip и перетащите папку addons в папку Global War 0.5.5
   (рядом с fsgame.ltx). В корне НЕ появится ни одного лишнего файла —
   всё содержимое аддона ляжет в одну папку addons\zonetactics\.
   (Если распаковать архив целиком, рядом добавится только эта инструкция README-INSTALL.txt.)
2. Откройте addons\zonetactics\ и запускайте Start-ZT.exe (при желании
   создайте ярлык на рабочий стол; резервный вариант — Start-ZT.bat).
   Пускач сам найдёт fsgame.ltx в корне Global War, подключит все файлы
   игры (database, gamedata, appdata с сейвами) и проверит наличие
   оригинального S.T.A.L.K.E.R.: Зов Припяти в реестре Windows.
   В главном меню над версией игры появится янтарная строка «Тактика Зоны 1.0.0».
   Для игры в чистый Global War запускайте официальный Global War Launcher.
   Для полного удаления аддона достаточно удалить папку addons\zonetactics\.

macOS (через GWD Launcher Mac.app):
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
1. Open GW-ZT-1.0.0-win64.zip and drag the addons folder into your Global War 0.5.5 root
   (next to fsgame.ltx). Zero extra files are added to the game root; everything lives
   inside addons\zonetactics\. (Extracting the whole archive also works and only adds
   README-INSTALL.txt.)
2. Open addons\zonetactics\ and run Start-ZT.exe (feel free to make a desktop shortcut;
   Start-ZT.bat is kept as fallback). It uses all Global War files (database, gamedata,
   appdata/saves) and checks the Windows Registry for original Call of Pripyat.
   Use the official Global War Launcher for vanilla Global War and updates.
   To uninstall completely, just delete addons\zonetactics\.

macOS (via GWD Launcher Mac.app):
Select your GW 0.5.5 folder -> "Install from .zip" -> if original Call of Pripyat is not
auto-detected (Steam / CrossOver / Whisky / Heroic), pick its folder in the addon card ->
toggle On/Off anytime before launch.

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

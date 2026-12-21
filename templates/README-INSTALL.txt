Global War — Alternative Stalker AI (v1.0.0)
==============================================

RU — Установка (офлайн, без перезаписи ванильных файлов)
-------------------------------------------------------
Предварительно скачайте:
1. Чистый Global War 0.5.5 (с установленными патчами 0.5.5-patch1..5).
2. Архив аддона под вашу ОС:
   - Windows: GW-AltAI-v1.0.0-win64.zip
   - macOS:   GW-AltAI-v1.0.0-macos-arm64.zip
   (либо GW-AltAI-v1.0.0-gamedata-only.zip)

Windows (2 шага — без второго лаунчера):
1. Распакуйте GW-AltAI-v1.0.0-win64.zip прямо в корень папки Global War 0.5.5
   (рядом с fsgame.ltx). Ванильные bin\ и gamedata\ НЕ перезаписываются —
   появятся папка addons\alt_ai\ и файл Start-AltAI.exe (плюс Start-AltAI.bat).
2. Для игры с аддоном запускайте Start-AltAI.exe (без чёрного окна консоли;
   резервный вариант — Start-AltAI.bat). В главном меню появится подпись
   «| Alt-AI v1.0.0».
   Для игры в чистый Global War и установки патчей запускайте обычный
   официальный Global War Launcher как раньше.

macOS (через GWD Launcher Mac.app):
1. Откройте GWD Launcher Mac.app, выберите (или добавьте локально) папку Global War 0.5.5.
2. В блоке «Альтернативная логика сталкеров» нажмите «Установить из .zip» и выберите
   GW-AltAI-v1.0.0-macos-arm64.zip.
3. Лаунчер проверит addon.json и SHA-256 и аккуратно распакует аддон в addons/alt_ai/,
   не трогая ванильные bin/ и gamedata/.
4. Переключайте галочку «Вкл / Выкл» в любой момент перед запуском:
   - Выкл -> чистый Global War
   - Вкл  -> Global War + Alt-AI v1.0.0 (в главном меню будет подпись «| Alt-AI v1.0.0»)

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

EN — Quick Install (Offline, Non-Destructive Overlay)
-----------------------------------------------------
Pre-download:
1. Clean Global War 0.5.5 (with patches 0.5.5-patch1..5).
2. The Alt-AI archive for your platform (win64, macos-arm64, or gamedata-only).

Windows (2 steps — no second launcher needed):
1. Extract GW-AltAI-v1.0.0-win64.zip into your Global War 0.5.5 root (next to fsgame.ltx).
   Vanilla bin\ and gamedata\ are untouched; addons\alt_ai\ and Start-AltAI.exe are added.
2. Run Start-AltAI.exe to play with Alt-AI (no console window; Start-AltAI.bat is kept as fallback).
   Use the official Global War Launcher as usual for vanilla Global War and updates.

macOS (via GWD Launcher Mac.app):
Select your GW 0.5.5 folder -> "Install from .zip" -> toggle On/Off anytime before launch.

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

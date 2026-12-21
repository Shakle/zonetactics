Global War — Alternative Stalker AI (v1.0.0)
==============================================

RU — Установка (офлайн, без перезаписи ванильных файлов)
-------------------------------------------------------
Предварительно скачайте:
1. Чистый Global War 0.5.5 (с установленными патчами 0.5.5-patch1..5).
2. Архив аддона (GW-AltAI-v1.0.0-win64.zip для Windows, GW-AltAI-v1.0.0-macos-arm64.zip для macOS,
   либо GW-AltAI-v1.0.0-gamedata-only.zip).

Способ 1 (рекомендуемый) — через наш кроссплатформенный лаунчер:
1. Откройте лаунчер, выберите (или добавьте локально) папку Global War 0.5.5.
2. В блоке «Альтернативная логика сталкеров» нажмите «Установить из .zip» и выберите скачанный архив.
3. Лаунчер проверит addon.json и SHA-256 и аккуратно распакует аддон в addons/alt_ai/,
   не трогая ванильные bin/ и gamedata/.
4. Переключайте галочку «Вкл / Выкл» в любой момент перед запуском:
   - Выкл -> чистый Global War
   - Вкл  -> Global War + Alt-AI v1.0.0 (в главном меню будет подпись «| Alt-AI v1.0.0»)

Способ 2 (вручную на Windows, без замены официального лаунчера):
1. Распакуйте GW-AltAI-v1.0.0-win64.zip прямо в корень папки Global War 0.5.5.
   Появятся папка addons\alt_ai\ и скрипт Start-AltAI.bat (ванильные файлы не перезаписываются).
2. Для игры с аддоном запускайте Start-AltAI.bat.
3. Для игры в чистый Global War запускайте обычный лаунчер как раньше.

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

Option 1 (Launcher): Select your GW 0.5.5 folder -> "Install from .zip" -> toggle On/Off anytime.
Option 2 (Manual Windows): Extract into your GW 0.5.5 root -> run Start-AltAI.bat for Alt-AI,
or the official launcher for vanilla Global War.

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

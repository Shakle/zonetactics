Global War: Тактика Зоны (Zone Tactics) 1.0.8 для Mac
=====================================================

Что нужно
---------
- Mac с Apple Silicon (M1 и новее), macOS 14 или новее.
- Global War 2026.12.31-Dev. Для версии 0.5.5 берите релиз 1.0.6 - Патч 1.
- Homebrew (https://brew.sh) и Xcode Command Line Tools (команда в Terminal: xcode-select --install).
  Недостающие библиотеки лаунчер поставит через Homebrew сам при первом запуске игры.

Установка
---------
1. Распакуйте архив и положите «GWD Launcher Mac.app» в удобное место. Движок для Mac уже внутри.
2. Скопируйте папку zone_tactics_extra из папки addons архива в папку addons вашей игры.
   Папка addons игры лежит рядом с gamedata. Не заменяйте её целиком: там другие аддоны игры.
   Если в ней уже есть старая zone_tactics_extra, замените только её.
3. Откройте лаунчер и добавьте папку игры, ту, где лежат gamedata и fsgame.ltx.
4. На странице «Аддоны» включите Zone Tactics Extra и запустите игру. gw_npc выключать не нужно.

Если macOS не открывает лаунчер (он не заверен у Apple), выполните в Terminal:
  xattr -dr com.apple.quarantine "/путь/к/GWD Launcher Mac.app"

Сохранения версии 1.0.7 подходят. Сохранения Global War 0.5.5 к новой игре не подходят.
Настройки, сохранения и логи игры на Mac лежат в /Users/Shared/GlobalWarNative-<номер пользователя>/.


Global War: Zone Tactics 1.0.8 for Mac
======================================

You need
--------
- A Mac with Apple Silicon (M1 or newer) and macOS 14 or newer.
- Global War 2026.12.31-Dev. For version 0.5.5 take the release 1.0.6 - Patch 1.
- Homebrew (https://brew.sh) and the Xcode Command Line Tools (in Terminal: xcode-select --install).
  The launcher installs missing libraries with Homebrew when the game starts for the first time.

Install
-------
1. Unpack the archive and put "GWD Launcher Mac.app" where you like. The Mac engine is inside.
2. Copy the folder zone_tactics_extra from the folder addons of the archive into the folder addons of your game.
   It is next to gamedata. Don't replace the whole folder, it holds other addons of the game.
   If it has an old zone_tactics_extra, replace only that one.
3. Open the launcher and add the folder of the game, the one with gamedata and fsgame.ltx.
4. Turn on Zone Tactics Extra on the page "Addons" and start the game. gw_npc can stay on.

If macOS does not open the launcher (it is not notarized by Apple), run in Terminal:
  xattr -dr com.apple.quarantine "/path/to/GWD Launcher Mac.app"

Saves of 1.0.7 work. Saves of Global War 0.5.5 do not work in the new game.
Settings, saves and logs on a Mac are in /Users/Shared/GlobalWarNative-<user number>/.


Неофициальный бесплатный фанатский проект, не связан с GSC Game World. Ресурсов самой игры в архиве нет.
Unofficial free fan project, not affiliated with GSC Game World. The archive has no resources of the game itself.
Лицензия / License: MIT, см. / see LICENSE, THIRD-PARTY-LICENSES.txt

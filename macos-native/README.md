# Global War на Mac

Нативная игра запущена и сохранение `221` загружено на Apple M2 Pro.
Подробности проверок и оставшихся ограничений: [MACOS-STATUS.md](MACOS-STATUS.md).

Для следующего запуска закройте текущую игру и откройте **Global War Mac.app**
в корне папки на WD. Диск с ресурсами должен быть подключён.
**GWD Launcher Mac.app** — отдельный собранный лаунчер; его GUI и скачивание
с нуля ещё требуют проверки. `Start-Launcher-Mac.command` запускает его с
явно выбранной папкой игры.

`Start-Mac.command --check` готовит runtime без запуска игры.
`Build-Mac.command` пересобирает движок, `Build-Launcher-Mac.command` — лаунчер.
Скрипты можно открыть двойным кликом либо выполнить через `bash` в Terminal.

При следующем запуске текущий профиль копируется в
`/Users/Shared/GlobalWarNative-<UID>/<ID пути>/`, с сохранением исходной папки.
Это обходит ошибку движка при точках в имени домашнего каталога.
Сохранения Windows остаются на WD; Mac-сохранения живут в `appdata/savedgames`
внутри runtime. Старый runtime сохраняется в пользовательской Library.

Mac-правки применяются только к отдельным копиям configs, shaders, scripts и
fonts. Обновление ресурсов сохраняет локальные изменения и складывает
конфликтующие новые версии в `.native-updates/`. Логи — в runtime и после
выхода в `macos-native/logs/`. Лог лаунчера —
`~/Library/Logs/GlobalWarNative/launcher.log`.

Источник движка, commit и SHA256 сохранены в `manifest.json`.
Бинарник движка не патчился; это исходный ARM64-артефакт Global War.

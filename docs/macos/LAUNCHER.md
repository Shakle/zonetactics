# GWD Launcher Mac

Лаунчер для macOS на основе [ChugunovRoman/launcher-gw](https://github.com/ChugunovRoman/launcher-gw), версия 1.0.3
(коммит в `launcher/upstream.json`). В репозитории лежат только наши изменения: `launcher/launcher-gw-zt.patch` и новые
файлы в `launcher/overlay/`.
Интерфейс и менеджер аддонов остаются как у Global War, маковская часть включается флагом Cargo `native-macos` и
переменной `VITE_GW_TARGET_OS=macos`. Это отдельное приложение (`com.ruut.stalker.macpreview`), обычному GWD Launcher оно
не мешает.

## Что своё у версии для Mac

- **Запуск.** Игра работает не из своей папки, а из подготовленной `/Users/Shared/GlobalWarNative-<uid>/<cksum пути игры>`:
  там движок, копии скриптов и шейдеров с правками для Mac, настройки, сохранения и логи. Готовит её
  `macos-native/macos-common.sh`, код лаунчера в `src-tauri/src/utils/native_macos.rs`.
- **Движок.** Если в папке игры есть полный `macos-native`, игра идёт на своём движке. Движок внутри лаунчера только для
  игр, у которых своего нет. Версию API аддонов называет `prebuilt/bin/.gw_engine.json`: без него движок считается старым
  и аддоны не загружает.
- **Аддоны.** `addons` в подготовленной папке это ссылка на `<игра>/addons`. Конфликты файлов считает `gw_merge` рядом с
  движком (собирается из `src/utils/gw_merge` движка). До первого запуска игры подготовленной папки ещё нет, тогда
  движок, `gw_merge` и файлы игры берутся из папки игры.
- **Какая это сборка.** Папку с метками патчей `appdata/patches/*.json` лаунчер считает сборкой Global War Dev: знает её
  официальные аддоны и предлагает следующие патчи. Игру со своими скриптами поверх старой версии помечать нельзя, патчи
  встанут поверх них.
- **Патчи Global War.** Ставятся так же, как на Windows, но без последнего шага: движок из патча не скачивается, потому
  что для Mac его не выпускают. Если патчу нужен движок новее нашего (`version` в `.gw_engine.json`), лаунчер спросит до
  скачивания. Правки скриптов и шейдеров для Mac делает `prepare-resources.py` в подготовленной папке, поэтому патч их не
  затирает.
- **Название.** Игра без меток патчей называется «Global War macOS», со второй такой игры по имени папки.
- **Настройки.** Только рендер OpenGL. Изменённое в меню игры возвращается в параметры запуска после выхода.
- **Обновления.** Самообновление выключено: в релизах лаунчера нет сборки для Mac.
- **Перезапуск после сна.** Лаунчер Global War после сна перезапускает себя и узнаёт сон по задержке таймера больше 5 секунд
  (`WakeDetector`). На Mac такая задержка бывает и без сна, поэтому `restart_app` в `src-tauri/src/setup.rs` сначала
  спрашивает `GameTracker`: пока игра запускается или идёт, перезапуска нет. Игру, запущенную мимо лаунчера, он не видит.
- **Шапка окна.** Системные кнопки macOS вместо своих, на их обычном месте. Список `app.windows` в `tauri.macos.conf.json`
  заменяет общий целиком, поэтому размеры окна повторены. Остальное под `IS_MAC` в `src/Components/Shell/Titlebar.svelte`.
- **Чистая игра.** `macos-common.sh` ставит через Homebrew библиотеки движка, вместе с `openal-soft`. `prepare-resources.py`
  правит копии скриптов и шейдеров, в том числе `shadow.h`. Текстура воды `water_sbumpvolume.dds` распаковывается в самой папке
  игры: OpenGL на Mac не принимает сжатые объёмные текстуры. Меняется только файл с известной контрольной суммой, оригинал
  остаётся в `.native-backups`.

## Как обновить на новую версию лаунчера Global War

1. Восстановить исходники: `python3 tools/workspace_sync.py restore --game-root <игра>`.
2. В `macos-native/launcher-src` перенести изменения на новый коммит `master`, прогнать
   `cargo test --lib --features native-macos` и `npm run check`.
3. Экспорт: `python3 tools/workspace_sync.py export --game-root <игра>`.

Пять тестов их репозитория рассчитаны на Windows и на Mac и Linux падают и без наших изменений:
`stalker_launcher_stub_filter`, `line_keys_like_engine`, `rule_files`, `the_state_of_a_fragment_as_the_plan_decides_it`,
`a_plan_read_as_the_view_of_the_conflicts`.

Сборка: `Build-Launcher-Mac.command`. С `GW_LAUNCHER_OUTPUT=<папка>` готовое приложение кладётся туда, лаунчер в папке игры
не меняется.

## Релиз для Mac

В архиве `GW-ZT-<версия>-macos-arm64.zip` лежат `GWD Launcher Mac.app`, `addons/zone_tactics_extra` из релиза аддона, лицензии,
`CHANGELOG.md` и `docs/macos/README-INSTALL.txt`. Собирать нужно в нейтральной папке, например в `/Users/Shared`, вместе с
`CARGO_HOME`, и подписывать с `GW_LAUNCHER_SIGN_ID=-`: иначе в программу попадут имя пользователя и его сертификат.

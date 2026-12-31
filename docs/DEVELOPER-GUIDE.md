# Global War — Тактика Зоны (Zone Tactics) 1.0.6 - Патч 1 — Документация для разработчиков и моддеров

Техническая карта аддона: архитектура, где что лежит, какой код движка и скриптов менялся, зачем и почему, а также как безопасно перенести отдельные наработки в другие моды на базе OpenXRay / Global War / Call of Chernobyl.

---

## 1. Архитектура и структура файлов

Проект разделён на 3 независимых слоя:

| Слой | Расположение при разработке | Назначение |
| --- | --- | --- |
| Аддон (данные и релизный упаковщик) | `gw-zt-addon/` (репозиторий аддона) | Чистая дельта `gamedata/` (215 файлов), `macos-overlays/gamedata/` (13 файлов), метаданные `addon.json`, тесты, шаблоны запуска, документация |
| Движок (C++ форк `ChugunovRoman/xray-16`) | `macos-native/engine-src/` | Overlay VFS, AI/физика/навигация/SmartCover/UI/OpenGL-правки (145 файлов, `+5150 / -778` строк), `Start-ZT.cpp/.rc`, CI/локальные скрипты сборки |
| Лаунчер (только для macOS, форк `launcher-gw`) | `macos-native/launcher-src/` | Tauri v2 лаунчер `GWD Launcher Mac.app` на основе лаунчера Global War 1.0.3: каталог и менеджер аддонов, патчи, новости. Маковская часть включается флагом `native-macos`, описание в `docs/macos/LAUNCHER.md` |

### Структура готового релизного архива (`.zip`)

```text
README-INSTALL.txt              # Инструкция прямо рядом с папкой addons/ (в архиве)
addons/zonetactics/             # Единственная папка аддона (при установке через лаунчер — 0 файлов в корне)
├── addon.json                  # Манифест (id, version, platform, files_sha256)
├── Start-ZT.exe                # (Windows) нативный Win32 GUI-пускач без консоли
├── Start-ZT.bat                # (Windows) резервный batch-пускач с проверкой реестра
├── Start-ZT-Mac.command        # (macOS) резервный CLI-пускач
├── fsgame_zt.ltx               # Справочный шаблон оверлея для fsgame.ltx
├── README-INSTALL.txt          # Краткая инструкция установки (RU/EN)
├── PATCH-NOTES.md              # Подробное описание и патч-ноут 1.0.6 - Патч 1
├── DEVELOPER-GUIDE.md          # Эта техническая документация
├── CHANGELOG.md                # История версий (SemVer)
├── LICENSE                     # MIT + атрибуции + дисклеймер GSC
├── THIRD-PARTY-LICENSES.txt    # Лицензии OpenXRay, launcher-gw и библиотек
├── bin/                        # xrEngine.exe + DLL (Win64) или xr_3da (macOS ARM64)
├── gamedata/                   # 215 файлов скриптов и конфигов аддона
└── macos-overlays/gamedata/    # (macOS) 13 GL-шейдеров, шрифтов и кейс-фиксов текстур
```

---

## 2. Изолированный Overlay VFS (`src/xrCore/LocatorAPI.cpp`)

**Зачем:** не перезаписывать ванильные `bin/` и `gamedata/`, чтобы официальная проверка целостности, патчи Global War и кастомные файлы игрока оставались нетронутыми.

**Как работает:**
- Без правки заголовка `LocatorAPI.h` (ABI сохранён) внутри `CLocatorAPI::IndexState` добавлены `overlay_roots` и `overlay_real_paths`, а также тип записи `VFS_OVERLAY_FILE`.
- Источники оверлеев:
  - флаг командной строки `-addon_gamedata <path>` (можно передавать несколько раз — порядок важен);
  - строки `$addon_gamedata*` в `fsgame*.ltx`.
- При монтировании (`MountAllOverlays` → `WalkOverlayDir` → `RegisterOverlayFile`) файлы регистрируются поверх `$game_data$` и разрешаются в `r_open_impl`, `file_list`, `rescan_path` и `_destroy`.
- **Приоритет слоёв:** `addons/zonetactics/gamedata/` (или последний `-addon_gamedata`) → ванильная `gamedata/` → архивы `database/*.db`.

---

## 3. Карта C++ изменений движка (`engine-src`)

Всего изменено **145 файлов** (`+5150 / -778` строк относительно базового `dc4d8a9` ветки `globalwar`).

### 3.1. Новые C++ → Lua API и хуки движка

| Сигнатура / команда | Файл | Зачем нужно |
| --- | --- | --- |
| `level.ray_pick_cover(start, dir, range)` | `src/xrGame/level_script.cpp` | Луч по твёрдой геометрии укрытий для оценки позиций («окно» / «угол» / открыто) |
| `level.ray_pick_tree(start, dir, range)` | `src/xrGame/level_script.cpp` | Луч только по деревьям/стволам (растительность/укрытия в лесу) |
| `level.ray_vision_transparency(start, dir, range)` | `src/xrGame/level_script.cpp` | Оценка прозрачности линии зрения через листву/сетку |
| `level.is_sheer_island(lvid)` | `src/xrGame/level_script.cpp` | Проверка, является ли ячейка графа изолированным отвесным «островом» |
| `level.is_sheer_link(from_lvid, to_lvid)` | `src/xrGame/level_script.cpp` | Проверка, является ли связь между ячейками отвесным перепадом |
| `npc:head_target_orientation()` | `src/xrGame/script_game_object3.cpp`, `script_game_object_script2.cpp` | Возвращает целевую ориентацию головы (`yaw`, `pitch`) для контроля наведения |
| `npc:smart_cover_entered()` | `src/xrGame/script_game_object_smart_covers.cpp`, `script_game_object_script2.cpp` | Факт реального входа NPC в анимационное SmartCover-укрытие |
| `BeforeHealthDamage(victim, hit, available_health, damage)` | `src/xrGame/addon_api_character.cpp`, `src/gw_plugins/events_meta.json` | Перехват смертельного урона до смерти (используется `gw_combat_wounds.script` для шанса ранения) |
| `demo_set_cam_lookat` (консольная команда) | `src/xrGame/console_commands.cpp`, `src/xrEngine/FDemoRecord.*` | Точное наведение камеры `demo_record` (используется в автотестах/QA) |

### 3.2. `src/xrCore/` (8 файлов, `+840 / -132`)
- **`LocatorAPI.cpp` (`+351 / -5`):** реализация Overlay VFS (`-addon_gamedata` / `$addon_gamedata*`).
- **`Threading/TaskManager.cpp`, `TaskManager.hpp`, `ThreadUtil.cpp`, `ThreadUtil.h`:** переработана lock-free очередь Vyukov bounded MPMC с корректными memory-order барьерами (`Release`/`Acquire`) для безопасности на ARM64 и исправлен дренаж detached-потоков при завершении. В **1.0.2** (macOS + Win64) в `TaskManager::~TaskManager()` добавлен сброс `shouldPause` перед `shouldStop` и `Sleep(1)` вместо `Sleep(0)`, а в `TaskWorkerStart()` — проверки `shouldStop` до ожидания / в условии цикла `shouldPause` и ретрансляция `newWorkArrived.Set()` при выходе (устранён livelock выхода при потере фокуса).
- **`Threading/Event.cpp` (1.0.2, только POSIX / macOS, `#elif defined(XR_PLATFORM_POSIX)`):** убран лишний `pthread_cond_signal` в `Reset()`, выставление `m_id.signaled = true` перенесено до `pthread_cond_signal` в `Set()`, исправлено переполнение `timespec` в `Wait(u32)`.
- **`Platform/HwProfile_Apple.cpp`, `xrCore.cpp`, `xrDebug.cpp`:** поддержка macOS/Apple Silicon и стабильность отладки.

### 3.3. `src/xrServerEntities/` (2 файла, `+9 / -1`)
- **`xrServer_Objects_Alife_Smartcovers.cpp`:** `CSE_SmartCover::can_save()` возвращает `false`, если `s_name == "gw_tactical_smart_cover"`.
  - **Почему:** временные укрытия создаются скриптом в рантайме и никогда не переиспользуются; без этого они попадали в `.scop`, делая сохранения несовместимыми с чистым Global War.

### 3.4. `src/xrAICore/` (8 файлов, `+635 / -43`) и `src/xrCDB/` (1 файл, `+111 / -2`)
- **`Navigation/level_graph.cpp` (`+511 / -36`), `level_graph*.{h,cpp}`, `path_manager_level*.h`:**
  - 3D-взвешенная манхэттенская эвристика (`XZ + Y`) вместо плоской;
  - итеративный DSU для выделения изолированных отвесных «островов» по не-отвесным связям;
  - BFS в пространстве компонент для разблокировки только тех отвесных рёбер, что ведут к защищённым смартам и переходам между локациями;
  - ограниченный отфильтрованный A* и сырой bounded-BFS (≤ 250 хопов) как fallback.
- **`xrCDB/xrCDB_ray.cpp` (`+111 / -2`):** фильтрация лучей для укрытий и листвы (используется `level.ray_pick_*`).

### 3.5. `src/xrEngine/` (8 файлов, `+169 / -30`)
- **`Feel_Vision.cpp` (`+110 / -26`):** приоритизация только что попавших во фрустум объектов (`mesh_point_pending`), чтобы свежие противники не ждали полного обхода курсора `m_trace_cursor`.
- **`device.cpp` (1.0.2, macOS + Win64):** в `CRenderDevice::OnWindowActivate()` вызов `TaskScheduler->Pause(true)` при потере фокуса защищён условием `if (!b_is_Active)`, чтобы режим `rs_always_active on` не усыплял рабочие потоки при переключении окна.
- **`x_ray.cpp` (1.0.2, macOS + Win64):** в `CApplication::Run()` после `while (!SDL_QuitRequested())` перед `Device.Shutdown()` добавлено штатное закрытие `g_pGameLevel` (`WaitForFrameTasks`, `net_Stop`, `DestroyLevel`, `Disconnect`) и остановка физического рабочего потока `CPHWorld` при прямом `SDL_QUIT` (`Cmd+Q` / Dock Quit / завершение ОС).
- **`FDemoRecord.cpp/.h`, `EngineThreading.cpp`, `IGame_Level.cpp`, `Render.h`:** команда `demo_set_cam_lookat`, стабильность цикла кадра и потоков.

### 3.5.1. `src/xrSound/`: звук вслед за устройством вывода (только macOS)
- **`OpenALOutputFollower.{h,cpp}` (новые):** устройство OpenAL Soft привязано к тому устройству CoreAudio, на котором его открыли, поэтому после подключения наушников игра до перезапуска играла в динамики. Класс подписан на смену системного вывода (`ALC_SOFT_system_events`) и в своём потоке переоткрывает вывод (`ALC_SOFT_reopen_device`). Источники, буферы и контекст при этом сохраняются.
- **`snd_device`:** по умолчанию `snd_system_default` («Как в системе»). Выбранное игроком устройство пишется в `user.ltx` как `snd_device pinned:<имя>`; пока оно отключено, звук идёт в системный вывод. Имя без `pinned:` записали старые сборки сами, без выбора игрока, поэтому оно читается как «Как в системе».
- Код под `#if defined(XR_PLATFORM_APPLE)`, на Windows поведение прежнее. Название пункта меню лежит в `configs/text/{rus,eng}/st_zt_macos_sound.xml` (`macos-overlays`).

### 3.6. `src/xrGame/` (96 файлов, `+2905 / -540`)

Разделено по подсистемам:

1. **Движение, многоэтажки и обход препятствий:**
   - **`movement_manager_physic.cpp` (`+599 / -125`):** ключевой фикс многоэтажных локаций — `ground_snap()` вычисляет высоту AI-пола по плоскости текущей ячейки или **связанной соседней ячейки**, а не через `CLevelGraph::vertex()` по высоте (который возвращал нижний этаж, если плоскость соседа была на миллиметр выше, и проваливал NPC сквозь перекрытие).
   - **`movement_manager_level.cpp` (`+85 / -1`), `movement_manager.{h,cpp}`, `detail_path_manager_smooth.cpp`, `stalker_movement_manager_*`, `static_obstacles_avoider.cpp`, `doors_actor.cpp`, `ClimableObject.cpp`, `PHMovementControl.cpp`:** улучшено сглаживание пути, проход через двери и лестницы, анти-застревание и обработка препятствий.
   - **`ClimableObject.cpp`, `ObjectContactCallback`:** невидимая коробка лестницы больше не держит NPC и мутантов, она нужна только для лазания игрока. Путь NPC идёт сквозь неё, и когда рядом кто-то был, боец застревал у низа или у верхнего края вертикальной лестницы (Предбанник, `pre_baza2`). Проверка: `macos-native/tests/engine/test_ladder_box.py`.
   - **`CMovementManager::held_at_travel_point`:** боец, которого столкновения держат точно под точкой маршрута или над ней, через 0,25 с идёт к следующей. Точки лежат на плоскостях AI-сетки, до 0,65 м от настоящей ступени, и рядом с соседом боец не мог до них дотянуться и замирал на лестнице. На вертикальные лестницы и на движение без соседей не действует. Проверка: `macos-native/tests/engine/test_stair_points.py`.

2. **Бой, стрельба, память, зрение и оружие:**
   - **`ai/stalker/ai_stalker_fire.cpp` (`+111 / -31`):**
     - `disp_pistol_k` (`m_stalker.ltx`, 0.7): множитель собственного разброса NPC, пока в руках пистолет; без ключа 1;
     - бонус точности за установленный оптический прицел (раньше точность NPC зависела только от ранга и позы);
     - простреливаемые материалы (камыш, кусты, сетка, вода, `fake`) не блокируют лучи `m_can_kill_member` / `m_can_kill_enemy` / `pick_distance`;
     - кэш `npc_ff_pick_cache_ms = 35` мс для проверок дружественного огня.
   - **`stalker_combat_planner.cpp` (`+71 / -1`), `stalker_combat_actions.cpp` (`+67 / -10`), `stalker_planner.cpp` (`+44 / -13`), `stalker_combat_action_base.cpp`, `stalker_kill_wounded_*`, `stalker_death_actions.cpp`, `stalker_property_evaluators.cpp`:** согласованное управление боевыми действиями со скриптовой схемой `gw_squad_combat`.
   - **`enemy_manager.cpp` (`+61`), `memory_manager.cpp` (`+57 / -2`), `agent_enemy_manager.cpp` (`+29 / -21`), `VisionBatch.cpp` (`+46 / -30`), `visual_memory_manager.cpp`:** стабильная регистрация/передача врагов и пакетное обновление зрения.
   - **`WeaponMagazined.cpp` (`+78 / -32`), `Weapon*.cpp`, `object_handler_planner_weapon.cpp` (`+55 / -6`), `object_actions.cpp` (`+46 / -11`), `CustomMonster.cpp` (`+133 / -34`), `ai_space.cpp` (`+129`):** отмена отложенного одиночного выстрела при прекращении огня NPC, плавное управление оружием, вспомогательные запросы AI-пространства.

3. **Анимационные укрытия (`SmartCover`):**
   - **`smart_cover_animation_selector.cpp` (`+110 / -6`):**
     - «склеивание» микропауз (`< 0.15 с`) в `shoot_1` анимациях бойниц (50–72 мс) в единое окно стрельбы без разрыва очереди;
     - сохранение локального кадра стрельбы между повторными циклами `shoot`/`look` даже после сброса blend;
     - вызов `controller->stop()` перед новым якорем, чтобы root motion не накапливался.
   - **`stalker_movement_manager_smart_cover.cpp` (`+60`), `smart_cover_loophole_planner_actions.cpp`, `smart_cover_object.cpp`, `cover_manager.cpp`:** надёжный вход/выход и работа с временными тактическими укрытиями.

4. **A-Life, зоны и сохранения:**
   - **`alife_online_offline_group.cpp`, `alife_storage_manager.cpp`, `CustomZone.cpp`, `ZoneCampfire.cpp`, `level_changer.cpp`, `GameObject.cpp`, `EntityCondition.cpp`, `entity_alive.cpp`.**

5. **Интерфейс карты КПК (`ui/`):**
   - **`ui/UIMapWnd.cpp` (`+117 / -21`), `UIMap.cpp` (`+56 / -1`), `map_location.cpp`, `map_spot.cpp`:**
     - при клике по перекрывающимся меткам перебираются все метки под курсором (верхняя, затем от меньшей площади к большей) — отряд внутри кольца аномалии больше не блокируется;
     - границы всплывающего меню считаются в координатах окна карты, чтобы меню не обрезалось у нижнего края.

6. **Защита анимационных контроллеров мутантов (1.0.1 / 1.0.2):**
   - **`ai/monsters/control_run_attack.cpp`, `control_rotation_jump.cpp`, `control_melee_jump.cpp`, `control_threaten.cpp`, `control_critical_wound.cpp`, `control_manager_custom.cpp`, `control_animation.cpp`:** проверка существования `MotionID` до активации способностей, фильтрация невалидных записей в `add_rotation_jump_data`, защита от пустого `m_rot_jump_data` и нулевого `motion_time`, runtime-guards в `play_part()`, `restart()` и `motion_time()` от падения в `shared_motions::motion_def()`.
   - **Дополнения 1.0.2 (`control_run_attack.cpp`, `control_jump.{h,cpp}`, `control_rotation_jump.cpp`, `control_manager_custom.cpp`):** `line_exist`-проверки и флаг `m_loaded` для `Run_Attack_*` и всех 9 ключей `jump_*` (инициализация полей `CControlJump` и защита от UB на `CAI_Bloodsucker`), проверки `fis_zero(cur_factor)`, `fis_zero(m_accel)`, null `blend`/`skel_animated` и валидности `MotionID` в `ta_activate()` / `seq_run()`. В `m_giant.ltx` возвращены `Run_Attack_Dist` / `Run_Attack_Delay` для совместимости со старыми бинарниками.
   - **Lua 1.0.2 (21 скрипт):** соблюдён инвариант `set_mental_state(anim.danger)` -> `set_body_state(move.crouch)` и `set_body_state(move.standing)` -> `set_mental_state(anim.free)` (`xr_wounded`, `gw_zombied`, `xr_reach_task`); закрыты обращения к `:character_community()`, `:active_item()`, `:best_weapon()`, `:best_enemy()` на мутантах (`bind_campfire`, `gw_squad_combat`, `alun_utils`, `sr_camp` и др.) и переведены проверки серверных `se_obj` в `xr_conditions.script` на `alife_character_community()`.

### 3.7. `src/xrPhysics/` (5 файлов, `+91 / -20`)
- **`PHSimpleCharacter.cpp`, `PHSimpleCharacter.h`, `PHWorld.cpp`, `PHAICharacter.cpp`, `ElevatorState.cpp`:** стабильность контактов персонажей с геометрией и лестницами.

### 3.8. `src/Layers/` (14 файлов, `+366 / -8`)
- **`xrRenderGL/glHW.cpp`, `glUploadContext.{cpp,hpp}`, `glState.cpp`, `glBufferUtils.cpp`, `glTexture.cpp`, `xrRender/ShaderResourceTraits.h`, `dxImGuiRender.cpp`, `xrRender_R2/*`:** совместимость OpenGL-рендера на macOS / Apple Silicon и правки работы с ресурсами/ImGui.

### 3.8.1. Скорость загрузки уровней (только macOS)
- **Оптимизация компилятора:** у `ReleaseMasterGold` в CMake нет своих флагов, поэтому движок для Mac собирался без оптимизации (`-O0`). Флаги `-O2 -DNDEBUG -fno-strict-aliasing -fno-delete-null-pointer-checks` теперь передают `Build-Mac.command` и `build-zt.yml`. Последний нужен из-за проверок `if (this)`.
- **`xrRender/ModelPool.cpp`:** внешний SSD по USB (от 400 МБ/с) больше не считается медленным диском, хотя первый блок при 11 потоках приходит позже 4 мс.
- **`xrRender/ResourceManager.cpp`:** на быстром диске текстуры заранее читают 6 потоков, на медленном один, как раньше.
- **`xrScriptEngine/script_engine.cpp`:** JIT в LuaJIT выключен на macOS ARM64. Он ни разу не получал память рядом с кодом виртуальной машины и только тратил время на повторные попытки. **Не включать:** с выделенной памятью эта версия LuaJIT роняла игру в первом же бою.
- Всё под `#if defined(XR_PLATFORM_APPLE)`: на Windows порог диска, число потоков чтения и JIT прежние.
- **Осторожно с `VERIFY`:** в релизной сборке он пустой, и код внутри него не выполняется. При `-O0` это могло быть незаметно. Так пропали иконки оружия в инвентаре: размер в клетках читался внутри `VERIFY` (`xrGame/weapon_inv_icon.cpp`), а поиск текстур интерфейса по имени возвращал мусор (`xrUICore/XML/UITextureMaster.cpp`). Исправлено для всех платформ.

### 3.9. Инфраструктура сборки и запуска (`misc/windows/`, `.github/workflows/`)
- **`misc/windows/Start-ZT.cpp` + `Start-ZT.rc`:** нативный Win32 GUI-пускач (`/SUBSYSTEM:WINDOWS`, иконка `stalker_cop.ico`, 0 окон консоли):
  - сам находит `fsgame.ltx` в родительской папке Global War (на 1–2 уровня выше), проверяет `bin\xrEngine.exe` и `gamedata` внутри папки аддона и задаёт рабочую директорию процесса на корень Global War;
  - проверяет установленный оригинальный **S.T.A.L.K.E.R.: Call of Pripyat** в реестре Windows (Steam `41700` / Enhanced `2427430`, Retail GSC, GOG `1207660583` / Enhanced `1525093053`, 64- и 32-битные ветки);
  - для путей с кириллицей монтирует временный виртуальный диск через `DefineDosDeviceW` и размонтирует его после выхода из игры;
  - при запуске из Steam (в окружении есть `SteamAppId` или `SteamGameId`) ждёт закрытия игры, чтобы Steam не посчитал её завершённой; так же ведут себя `Start-ZT.bat` и `Start-ZT-Debug.bat` (`start /wait`);
  - добавляет `addons\zonetactics\bin` перед ванильным `bin` в `PATH` (наши DLL в приоритете, недостающие системные — из ванилы) и передаёт `-addon_gamedata "addons\zonetactics\gamedata"`.
- **`misc/windows/build_zt_local.ps1` (`tools/build_win64_local.ps1`)** — локальная сборка на Windows через Git + VS 2022 Build Tools (`Release | x64`, shared DLL, `UseSentry=false`, `GwBuildPlugins=false`, `BugTrap.dll`).
- **`.github/workflows/build-zt.yml`** — CI-сборка под Windows x64 (`Release | x64`, shared DLL как в официальном Global War — сохраняет все Lua-экспорты и `XRAY_EXCEPTIONS=1`) и macOS ARM64 (`ReleaseMasterGold`).
- **Пересборка Win64 в VM для 1.0.2:** помимо `xrGame.dll` (правки контроллеров мутантов), необходимо пересобрать **`xrCore.dll`** (`TaskManager.cpp`) и **`xrEngine.dll`** (`device.cpp`, `x_ray.cpp`). (Правки `Event.cpp` касаются только POSIX/macOS.)

---

## 4. Карта Lua-скриптов и конфигов (`gamedata/` — 173 файла)

### 4.1. Новые модули аддона

| Скрипт | Размер | Назначение | Конфиг | Зависимость от C++ |
| --- | ---: | --- | --- | --- |
| `gw_squad_combat.script` | ~1.15 МБ | Ядро отрядного боя, ролей, оповещения, оценки позиций и схемы `squad_combat` | `ai_tweaks/gw_squad_combat.ltx` | Высокая (`ray_pick_*`, `smart_cover_entered`, `head_target_orientation`, `is_sheer_*`) |
| `gw_companion_alert.script` | ~6 КБ | Оповещение нанятых напарников об обстреле игрока и визуальном контакте, реакция на звук в `axr_beh` | `alert_enabled`, `reveal_attacker_on_hit`, `hit_reveal_radius`, `alert_squad_radius` в `gw_squad_combat.ltx` | Использует проверку линии огня из `gw_squad_combat` |
| `gw_squad_tactics.script` | ~108 КБ | Общие решения: подтверждённый огонь, давление, цели, фланги, огневые рубежи | `ai_tweaks/gw_squad_combat.ltx` | Высокая |
| `gw_smart_cover.script` | ~90 КБ | Создание/ведение временных `gw_tactical_smart_cover` укрытий | `ai_tweaks/gw_smart_cover_models.ltx` | Высокая (`can_save()`, `smart_cover_entered`, `smart_cover_animation_selector.cpp`) |
| `gw_smart_cover_profiles.script` | ~6 КБ | Боевые позы и локальные координаты для временных укрытий | — | Средняя |
| `smart_covers_loophole_*.script` (4 шт.) | по ~2.6 КБ | Профили бойниц (`crouch`/`stand`, `front_left`/`front_right`) | `smart_cover.ltx` | Средняя |
| `gw_zombied.script` | ~61 КБ | 3-стадийное поднятие и динамика орды зомбированных | `creatures/m_stalker_zombied.ltx` | Низкая (в основном чистый Lua; луч видимости опционален) |
| `gw_hit_fx.script` | ~42 КБ | Кровь, искры, хедшоты, пыль, кровотечение и 3D-звуки попаданий | `ai_tweaks/gw_hit_fx.ltx` | Минимальная (Lua + частицы/звуки) |
| `gw_squad_hunt.script` | ~20 КБ | Дозачистка точки после потери визуального контакта | `ai_tweaks/gw_squad_combat.ltx` | Средняя |
| `gw_squad_reports.script` | ~16 КБ | Текстовые доклады рядовых отрядов (без смены тактики) | `text/{rus,eng}/st_gw_squad_reports.xml` | Минимальная |
| `gw_garrison_balance.script` | ~13 КБ | Балансировка расселения гарнизонов по смартам | `misc/simulation_objects_props.ltx` | Минимальная |
| `gw_squad_refill.script` | ~10 КБ | Пополнение спокойных отрядов на своих точках | — | Минимальная |
| `gw_combat_wounds.script` | ~10 КБ | Шанс ранения вместо смерти при попадании не в голову | `ai_tweaks/gw_squad_combat.ltx` | Гибрид (`BeforeHealthDamage` + fallback по дельте HP) |
| `gw_ai_medkits.script` | ~8 КБ | Скриптовая выдача аптечек NPC + удаление неиспользованных при смерти | `ai_tweaks/gw_squad_combat.ltx` | Нет (чистый Lua) |
| `gw_lair_trace.script` | ~3 КБ | Диагностический лог гарнизонов у логов мутантов (не меняет состояние) | — | Нет |
| `gw_combat_log.script` | ~14 КБ | Подробный лог боя: кто воевал, сводка по бойцам раз в 10 с, гибель, итог боя (не меняет состояние). Как читать: [COMBAT-LOG.md](COMBAT-LOG.md) | `debug` в `ai_tweaks/gw_squad_combat.ltx` | Нет |
| `gw_squad_roster.script` | ~1.6 КБ | Подсчёт живого состава отряда для ПДА | — | Нет |
| `gw_zt_version.script` | <1 КБ | Экспортирует `NAME = "Zone Tactics"`, `VERSION = "1.0.6-patch1"`, `LABEL = "Zone Tactics 1.0.6-patch1"` и `get_menu_label()` (локализованная подпись `Тактика Зоны 1.0.6 - Патч 1` / `Zone Tactics 1.0.6 - Patch 1`) | `text/{rus,eng}/st_gw_squad_reports.xml` | Нет |

#### Напарники игрока

Оповещение получают бойцы из `axr_companions.non_task_companions` с флагом `npcx_is_companion` в пределах 35 м от игрока. Сохраняйте исключения напарников из обычных ролей атаки и обороны. Стрельбой управляет движок. Попадание по игроку подтверждает угрозу на 5 секунд для приказа «Защищать ГГ», даже если ещё не пришёл `npc_on_fighting_actor`.

При звуке направленной очереди в пределах 12 м от игрока напарник может выбрать укрытие в радиусе 5 м от себя. Приказ «Ждать» сохраняет позицию. Звук сам по себе не добавляет противника в зрительную память.

Проверка из корня репозитория

```bash
SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/sim_companion_alert.lua gamedata/scripts/gw_squad_combat.script gamedata/configs/ai_tweaks/gw_squad_combat.ltx
```

#### Выход из боя

В `xr_danger.script` тип события определяет таймер из `xr_danger.ltx`. В OpenXRay номера способов восприятия `visual`, `sound`, `hit` совпадают с номерами событий `bullet_ricochet`, `attack_sound`, `entity_attacked`. При выборе таймера приоритет у события. Для тела союзника отсчёт идёт от `death_time()` (12 с), для прямого попадания — от последнего попадания (15 с). Гибель источника угрозы снимает соответствующую тревогу после обновления кэша.

В роли `watch` один боец прикрывает сектор до конца проверки. Остальные постепенно опускают оружие, осматривают фланги и по очереди возвращаются к делам. Новое сообщение об угрозе обновляет сектор, живой противник прерывает осмотр. На марше сохраняется короткая проверка.

```bash
SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/sim_post_battle.lua gamedata/scripts/gw_squad_combat.script gamedata/configs/ai_tweaks/gw_squad_combat.ltx
```

### 4.2. Изменённые ванильные скрипты (по группам)
- **Боевые схемы и поведение:** `ai_stalker.script`, `rx_ff.script`, `xr_combat*.script`, `xr_cover.script`, `xr_danger.script`, `xr_eat_medkit.script`, `xr_help_wounded.script`, `xr_wounded.script`, `xrs_facer.script`, `xrs_kill_wounded.script`, `axr_fight_from_cover.script`, `axr_stalker_panic.script`, `post_combat_idle.script`, `xr_camper.script`, `xr_corpse_detection.script`, `xr_gather_items.script`.
- **Менеджеры состояний, анимаций и движения:** `state_lib.script`, `state_mgr*.script` (8 файлов), `move_mgr.script`, `xr_reach_task.script`, `xr_walker.script`, `xr_patrol.script`, `xr_smartcover.script`, `xr_animpoint*.script`, `ph_door.script`, `smart_covers.script`.
- **A-Life, симуляция и КПК:** `sim_brain.script`, `sim_combat_manager.script`, `sim_factions.script`, `sim_garrison_pack.script`, `sim_offline_control.script`, `sim_smart.script`, `sim_smart_capture.script`, `sim_squad*.script`, `gulag_general.script`, `smart_terrain.script`, `pda.script`, `pda_pda_flagger.script`, `ui_pda_factions_tab.script`, `ui_smart_*.script`, `surge_manager.script`, `psi_storm_manager.script`, `trade_manager.script`, `release_ids_manager.script`, `gw_location_pack_data.script`.
- **Служебные правки совместимости:**
  - `_g.script` — добавлен POSIX-only guard для `package.path` (на Windows не влияет); строка `VERSION = "DEV"` сохранена для парсинга лаунчером.
  - `gm_armament.script` — удалено принудительное переоснащение «Чистого Неба» (`csky_pending` / `check_csky_primary`), оставлены защиты `config_file_exists` и `ini:section_exist`.
  - `ui_main_menu.script` — добавлена отдельная янтарная строка `Тактика Зоны 1.0.6 - Патч 1` / `Zone Tactics 1.0.6 - Patch 1` над версией игры.
  - `xr_motivator.script`, `bind_stalker_ext.script`, `bind_monster.script`, `bind_campfire.script` — подключение коллбэков систем аддона.

### 4.3. Конфиги (`gamedata/configs/`)
- **`ai_tweaks/*.ltx` (8 файлов):** `gw_squad_combat.ltx`, `gw_hit_fx.ltx`, `gw_smart_cover_models.ltx`, `simulation_objects.ltx`, `xr_danger.ltx`, `xr_eat_medkit.ltx`, `xr_gather_items.ltx`, `xrs_facer.ltx`.
- **`creatures/*.ltx` (20 файлов):** `damages.ltx`, `game_relations.ltx`, `m_stalker.ltx`, `m_stalker_zombied.ltx` и профили 16 мутантов (настройки восприятия, урона, дистанций и поведения).
- **`scripts/<level>/smart/*.ltx` (9 файлов):** точечные правки смартов на `jupiter`, `limansk`, `red_forest`, `zaton`.
- **Прочие:** `fonts.ltx` (добавлена секция `[hud_font_menu]:hud_font_di` для совместимости с движком поверх `0.5.5-patch5`; в `macos-overlays/gamedata/configs/fonts.ltx` также подмена на `Arial`), `system.ltx` (подключения новых секций/инклудов), `smart_cover.ltx`, `game_maps_single.ltx`, `gameplay/dialogs.xml` (диалог помощи раненому `gw_help_wounded_dialog`), `zones/zone_campfire.ltx`, `misc/simulation_objects_props.ltx`, `misc/sound/script_sound_axr.ltx`, `text/{rus,eng}/*.xml`.

### 4.4. Что намеренно НЕ входит в аддон (и почему)

| Категория | Файлы | Причина исключения |
| --- | --- | --- |
| Вооружение и составы | `configs/misc/armament/*.ltx`, `csky_default_squads.ltx`, `character_desc_*.xml` | Сохранение ванильного баланса и кастома игрока из Редактора фракций |
| Спавн | `spawns/all.spawn` | Несовместимость сохранений и лишний размер |
| Локальные настройки | `alife.ltx`, `axr_options.ltx`, `faction_editor_config*.ltx` | Персональные настройки разработчика |
| Визуал / графика | 44 файла визуалов | Не относятся к логике ИИ |
| macOS-специфика | `macos-overlays/gamedata/` (15 файлов) | Отделено от общего `gamedata/`, подключается только на macOS |

---

## 5. Как переиспользовать и переносить наработки в другие моды

### Легко забрать отдельно (без правок C++ движка)
- **`gw_ai_medkits.script`** + 3 ключа в `gw_squad_combat.ltx` — полностью автономный модуль (включая сохранение ID и чистку лута при смерти).
- **`gw_hit_fx.script` + `configs/ai_tweaks/gw_hit_fx.ltx`** — автономные эффекты попаданий (подключить вызов из `hit_callback` / `death_callback` в `xr_motivator.script` и `bind_monster.script`).
- **`gw_combat_wounds.script`** — имеет встроенный fallback по дельте HP для движков без `BeforeHealthDamage`.
- **`gw_zombied.script`**, **`gw_garrison_balance.script`**, **`gw_squad_refill.script`**, **`gw_squad_reports.script`**, **`gw_squad_roster.script`**.

### Требуют перенесённых C++ правок из `engine-src`
- **`gw_squad_combat.script` + `gw_squad_tactics.script` + `gw_squad_hunt.script`** — нужны `level.ray_pick_cover`, `ray_pick_tree`, `ray_vision_transparency`, `is_sheer_island`, `is_sheer_link`, `head_target_orientation`, `smart_cover_entered`, плюс фиксы `ai_stalker_fire.cpp`, `movement_manager_physic.cpp`, `level_graph.cpp`.
- **`gw_smart_cover.script`** — нужны `CSE_SmartCover::can_save()` (чтобы не портить сейвы), `smart_cover_entered()` и правки `smart_cover_animation_selector.cpp`.
- **Оверлей `-addon_gamedata`** — нужен патч `src/xrCore/LocatorAPI.cpp` (не трогает `LocatorAPI.h`).

### Горячие точки при слиянии (merge) с другими модами
В первую очередь проверяйте дифф по этим 5 файлам:
1. `configs/system.ltx`
2. `configs/gameplay/dialogs.xml`
3. `configs/creatures/m_stalker.ltx`
4. `scripts/xr_motivator.script`
5. `scripts/ui_main_menu.script`

### Лицензия
Код и конфиги аддона, движка и лаунчера распространяются по **MIT License** — можно свободно изучать, форкать, переиспользовать и встраивать в свои моды при условии сохранения `LICENSE` и `THIRD-PARTY-LICENSES.txt` и соблюдения правил GSC Fan Content Guidelines (бесплатное некоммерческое распространение, явная пометка о неофициальном статусе, без перепаковки оригинальных ассетов GSC).

---

## 6. Инструменты аудита, сборки и проверки

В репозитории аддона (`gw-zt-addon/`):
- `tools/audit_delta.py --verify <path> --strict` — строгая проверка чистоты дельты против `0.5.5-patch1..5` (использует Python 3.14 с поддержкой zstd zip method 93).
- `tools/build_release.py` — прогон префлайта (`audit_delta --strict`, `luajit -bl` по 122 скриптам, 13 юнит-тестов `tests/test_gw_ai_medkits.lua`) и упаковка платформенных `.zip` + `addon.json` (`files_sha256`) + `SHA256SUMS.txt`.
- `tools/build_win64_local.ps1` и `tools/BUILD-WIN64.md` — локальная сборка Windows x64 в VM/на ПК (только Git + VS 2022 Build Tools).
- `tests/test_gw_ai_medkits.lua` — 13 LuaJIT-тестов выдачи/дедупликации аптечек, совместимости с кастомным `armament`, очистки `gm_armament.script` и сохранения ванильного лута при смерти.

В рабочем репозитории (`macos-native/`):
- `tests/run_all.py` — запускает все 128 Lua-тестов, каждый с нужными аргументами: `python3 macos-native/tests/run_all.py` (часть имени теста после команды оставляет только подходящие). Нужен `luajit`. Из репозитория аддона он сам подкладывает файлы игры из соседней папки `Global-War-Mac`, другую папку задаёт `--game`.
- `native-qa/scenarios.json` — **36 живых боевых сценариев** в реальном движке `xr_3da` (лес, склады, многоэтажки, винтовые лестницы, ворота, `SmartCover`, save/load в бою, online↔offline).
- `tests/gw_squad_combat/` — **38 симуляций `sim_*.lua`**, **4 бенчмарка `bench_*.lua`**, **63 юнит-теста `test_*.lua`**.
- `tests/pda_alife_simulation/` — 2 A-Life симуляции кампании (`sim_pda_campaign.lua`, `sim_campaign_balance_matrix.lua`).
- `tests/engine/` — 10 C++/Python/shell тестов движка; `tests/npc_map_spawn/` — 18 тестов гарнизонов, спавна и отрядов; `tests/test_ai_fixes_20261122.lua` — 85 регрессионных блоков.

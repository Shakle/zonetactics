# Global War — Тактика Зоны (Zone Tactics) 1.0.6 - Патч 1 — Описание и патч-ноут

Этот документ можно использовать как подробное описание аддона и основу для патч-ноута при публикации релиза.

---

## Кратко (основные пункты для патч-ноута 1.0.6)

- **Новая отрядная тактика и боевой ИИ:** единое оповещение отряда/гарнизона о контакте, роли обороны и штурма (`hold`, `move`, `cover`, `storm`), перебежки огневых групп с прикрытием и фланговые обходы при нескольких отрядах.
- **Оценка укрытий и позиционная стрельба:** луч по статической геометрии классифицирует позиции («окно», «угол», открытая), NPC прячутся на перезарядку, выходят на линию огня и меняют позицию при обходе или попадании.
- **Анимированные тактические SmartCover-укрытия:** динамические укрытия `gw_tactical_smart_cover` с плавными циклами выглядывания и стрельбы из бойниц без разрывов очередей.
- **Честная оптика и простреливаемая растительность:** прицелы на оружии реально повышают меткость NPC; камыш, кусты и сетка-рабица больше не блокируют проверку линии огня и дружественного огня.
- **Ранения, медицина и сохранение ванильного лута:** шанс остаться лежать раненым вместо мгновенной смерти (`wound_instead_of_death`); скриптовая выдача аптечек NPC без правки `armament/*.ltx`, причём неиспользованные скриптовые аптечки удаляются при гибели бойца — лут с трупов остаётся 100% ванильным.
- **Эффекты попаданий (`gw_hit_fx`):** кровь, брызги, хедшоты, искры от брони и шлемов, пыль от ткани, кровотечение раненых и свежих трупов, 3D-звуки удара и рикошета (применяются только к NPC и мутантам).
- **Орда зомбированных (`gw_zombied`):** 3-стадийное поднятие погибших сталкеров в 8-метровой пси-ауре без сплошной стены, оповещение защитников во время подъёма и оффлайн-поднятие (12%).
- **Навигация, многоэтажки, гарнизоны и КПК:** исправлено проваливание NPC сквозь перекрытия на многоэтажных локациях, добавлен фильтр непроходимых «островов» графа, улучшены клики по перекрывающимся меткам в КПК и баланс/пополнение гарнизонов.
- **Неразрушающая установка и совместимость сохранений:** аддон ставится в одну изолированную папку `addons/zonetactics/` (0 файлов в корне игры; удаление аддона = удаление этой папки) поверх чистого Global War `0.5.5 + patch1..5`, не перезаписывает ванильные файлы и не ломает кастом из Редактора фракций. Временные укрытия `gw_tactical_smart_cover` не пишутся в `.scop` — сохранения совместимы в обе стороны между аддоном и ванилой.
- **Windows без второго лаунчера + macOS:** на Windows распаковка в корень и запуск `addons\zonetactics\Start-ZT.exe` (без окна консоли, проверка оригинального S.T.A.L.K.E.R.: Зов Припяти через реестр); на macOS — `GWD Launcher Mac.app` с переключателем «Вкл / Выкл».

## Исправления в 1.0.6 - Патч 1 (2026-12-30)

*Изменились только скрипты и тексты, движок тот же, что в 1.0.6. Сохранения от 1.0.5 и 1.0.6 подходят. В главном меню: `Тактика Зоны 1.0.6 - Патч 1` / `Zone Tactics 1.0.6 - Patch 1`.*

- **Вылет во время большого боя или сразу после него (`move_mgr.script`):** если бойцу меняли пост, пока его вёл отряд, движок продолжал сообщать точки старого маршрута. Когда на новом маршруте точки с таким номером не было, игра закрывалась с ошибкой `CPatrolPoint`. Теперь точки чужого маршрута не учитываются. Ошибка появилась в 1.0.6, на Windows и macOS.
- **«Режим арены»: война идёт на всех локациях (`sim_smart.script`):** с этим режимом базы создавали отряды только на локации игрока, поэтому на остальных точки оставались ничьими, а часть баз пустела. Теперь на каждой локации базы сами собирают защитников и нападающих, лимиты и цели считаются на ней же. Отряды по-прежнему не переходят между локациями, а за игроком охотятся только отряды с его локации. База на тактике «Оборонительная», которой некому помогать, вдали от игрока сама пополняет свой гарнизон до лимита.
- Локация, где не осталось ни одной занятой базы, в этом режиме сама не оживёт: отряды создают только базы. В новой кампании живы все.

## Изменения в 1.0.6 (2026-12-29)

*Больше огня на штурмах, бойцы не застывают на постах, ступенях и у лестниц, отряд вместе бьёт мутантов. Релиз включает **пересобранные бинарники движка** для Windows x64 (`xrEngine.exe`, `xrCore.dll`, `xrEngine.dll`, `xrGame.dll`, `xrSound.dll`, `xrUICore.dll`, `xrRender_R4.dll`, `xrRender_GL.dll`, `Start-ZT.exe`) и macOS ARM64 (`xr_3da`, SHA-256 `311f513a08026c618956b11b4928e1b916b179f897a32ae8886946d9aec4ee7e`), а также обновлённый `GWD Launcher Mac.app`. Сохранения от 1.0.5 подходят.*

**Новое**

- **Защитники отвечают дальним стрелкам (`gw_squad_combat.script`):** под огнём с 85-200 м, дальше своего зрения, автоматы, пулемёты и снайперские винтовки отвечают короткими очередями и приседают между ними, остальные сидят в укрытии. Работает и против игрока, и против NPC с оптикой. Настройки: `far_answer`, `far_answer_dist`, `far_answer_npc`.
- **Отряд вместе бьёт мутанта:** мутант, напавший на одного бойца, становится целью всего отряда до 70 м, в том числе на марше. Настройки: `monster_help`, `monster_help_dist`.
- **Нанятые напарники реагируют на огонь по игроку (`gw_companion_alert.script`):** сообщают друг другу о стрелке, приседают и занимают укрытие рядом; приказ «Ждать» оставляет их на месте.
- **Подробный лог боя (`gw_combat_log.script`, `docs/COMBAT-LOG.md`):** кто с кем воюет, с каким оружием и откуда, выстрелы, попадания, потери и итоги каждого боя, всё в обычном `openxray_*.log`. Лог только читает данные; выключается строкой `debug = false` в `ai_tweaks/gw_squad_combat.ltx`.
- **Steam (`Start-ZT.exe`, `Start-ZT.bat`, `Start-ZT-Debug.bat`):** при запуске из Steam ждут закрытия игры, и Steam не считает её завершённой. Параметры запуска описаны в инструкции по установке.
- **Звук идёт вслед за устройством вывода macOS:** наушники, подключённые во время игры, подхватываются без перезапуска; устройство, выбранное игроком, сохраняется.
- **Лаунчер:** игра запускается отдельным приложением `Global War.app` со своим именем и значком в Dock, а до появления главного меню лаунчер показывает подготовку к запуску.

**Изменения**

- **Наступающие стреляют больше:** ведут огонь на бегу при прорыве на базу и на узких мостках, а автоматы и пулемёты бьют по замеченному, но спрятавшемуся врагу до 100 м (раньше 70-85 м). Настройки: `breach_run_fire`, `causeway_run_fire`, `suppress_auto_dist`.
- **Пистолеты NPC кучнее (`ai_stalker_fire.cpp`, `m_stalker.ltx`):** разброс NPC с пистолетом умножается на `disp_pistol_k = 0.7`. Зомбированных и пистолетов игрока это не касается.
- **Оффлайн-бои:** бонус за численность ограничен, поэтому полный гарнизон слабых отрядов больше не удерживает базу против гораздо более сильных, а бункер учёных на Янтаре снова может перейти в другие руки.
- **Уровни на macOS грузятся быстрее:** движок собран с `-O2`, текстуры на быстрых дисках заранее читают несколько потоков. Запуск с сохранением на тестовом Mac занимает около 20 с вместо 48 с.

**Исправления**

- **Бойцы застывали на постах:** часовые и снайперы на постах могли стоять под огнём в мирной позе, потому что другие скрипты продолжали отдавать им приказы посреди боя. Теперь, пока бой ведёт отряд, такие приказы не исполняются (`gw_squad_combat.script`, `state_mgr.script`, `move_mgr.script`).
- **Медленная реакция вдали от камеры:** боец до 200 м от камеры получает приказ отряда сразу, а не через несколько секунд. Настройка: `far_order_dist`.
- **Лестницы:** NPC больше не застревают на ступенях и у края настенной лестницы, если рядом кто-то стоит, а ждущий у занятой широкой лестницы не бегает от одного края к другому.
- **Огонь игрока дальше 60 м:** охрана, в которую попадают, отвечает.
- **После боя:** устаревшие угрозы снимаются, отряд успокаивается по очереди, а NPC под перекрёстным огнём добегает до укрытия.
- **Новая игра:** пропала ошибка `xr_conditions: attempt to compare number with nil` в первые секунды.
- **Иконки оружия и текстуры интерфейса:** размер иконки и поиск текстуры больше не зависят от кода, которого нет в релизной сборке.
- **Чёрные иконки оружия после смены обвеса (OpenGL)** и **файлы редактора фракций, которые на macOS не сохранялись повторно**.

**Проверка:** 128 из 128 Lua-тестов (`macos-native/tests/run_all.py`), 12 из 12 тестов движка, которым не нужны файлы уровней, `test_prepare_resources.py` 2 из 2, `audit_delta.py --verify --strict` OK. Игра на macOS 29.12.2026: несколько штурмов блокпоста на Кордоне без ошибок Lua и застывших бойцов.

## Исправления в 1.0.5-patch1 (2026-12-27)

*Хотфикс-патч (бейдж меню: `Тактика Зоны 1.0.5 (Патч 1)` / `Zone Tactics 1.0.5 (Patch 1)`). Включает **пересобранные бинарники движка** для Windows x64 (`xrUICore.dll`, `xrEngine.dll`, `xrGame.dll`, `xrRender_R4.dll`, `xrRender_GL.dll`, `xrEngine.exe`, `Start-ZT.exe`) и macOS ARM64 (`xr_3da`, SHA-256 `8a747ee1e39aacc46425d5ddab7cd71261edf10ff997e03491c2ee607256caf6`), а также обновлённый `GWD Launcher Mac.app`.*

- **Сброс сложности на «Опытный» (`gd_stalker`) при перезаходе, загрузке сохранения и смене локации (`ui_main_menu.script`, `ui_mm_faction_select.script`):** убрана преждевременная сборка `faction_ui` из `main_menu:__init()`, удалён принудительный `g_game_difficulty gd_stalker` из `OnButton_credits_clicked()`, а `LoadDifficulty()`/`OnSelectDifficulty()` больше не меняют живой cvar — выбранная сложность применяется только в `OnStartGame()`.
- **Кэш меню настроек, `axr_options.ltx` и `check_hud_draw` (`ui_mm_opt_main.script`, `ui_mm_opt_gameplay.script`, `ui_mm_opt_interface.script`, `ui_mm_opt.xml`, `ui_mm_opt_16.xml`):** 18 движковых строк (17 gameplay + `hud_draw`) помечены `not_option = true`; `tab_interface:check_hud_draw` перенесён в `group="mm_opt_interface"`; добавлены обновление сгенерированных вкладок `TAB_OPTION_GROUPS` после `opt_menu_on_set_values` и `SaveBackupValues` после `SaveValues` в `OnBtnAccept()`.
- **`hardcore_ai_aim` (`bind_stalker_ext.script`, `ui_mm_opt_gameplay.script`):** исправлен ключ чтения на `"enable_hardcore_ai_aim"`, пресет приведён к отстроенным радианам `1.0 / 0.25 / 0.36 / 0.34` (выкл.: `0.7854 / 0.19635 / 0.24 / 0.40`).
- **Движок и `user-macos.seed.ltx` (`UIListBox.cpp`, `UIComboBox.cpp`, `UISpinText.cpp`, `xr_ioc_cmd.{h,cpp}`, `xrRender_console.cpp`, `console_commands.cpp`):** `GetIdxByTAG()` возвращает `-1` при промахе; `CUIComboBox` задаёт `TAG`, убран жёсткий фоллбек `m_itoken_id = 1` и добавлены null-проверки; `CUISpinText` очищает/зажимает список; атомарный `cfg_save` через `.tmp`+replace с поддержкой POSIX-путей и точек в родительских папках; строгий парсинг `CCC_Integer`/`CCC_Float`; проверка `CCC_Token::IsValidArg()` для пресета/языка; очищены отладочные флаги в `user-macos.seed.ltx` (`rs_fps off`).
- **Лаунчер (`launcher-src`):** сохранение `zt_enabled`/`original_cop_path` при Save в RunParams; согласованная запись `vid_window_mode` вместе с `rs_fullscreen` (с сохранением borderless); обратная синхронизация `user.ltx` -> `run_params` при выходе из игры и запуске; чистые дефолты первого импорта macOS (`show_fps = false`, `check_spawner = false`) с синхронизацией существующего `user.ltx`; исправлены macOS runtime-пути (`userltx_set_path`, `resolve_user_ltx_path`, `process.rs`, `Keybindings.svelte`); сохранение `bind_sec`-only биндов и `.ltx`-ключей профилей; подбор max-Hz для того же `WxH` в `reconcile_vid_modes`; поддержка произвольного `rs_fps_limit` (`[30, 501]`); защита путей локально установленных версий в `Settings.svelte`.

## Исправления в 1.0.5 (2026-12-27)

*Релиз включает **пересобранные бинарники движка** для Windows x64 (`xrCore.dll`, `xrEngine.dll`, `xrSound.dll`, `xrGame.dll`) и macOS ARM64 (`xr_3da`), устраняющие 100%-воспроизводимое зависание/тихий вылет на Янтаре, лаги/спам лога, пограничные ошибки дверей/диалогов, баги боевого ИИ и 25 сломанных конфигов торговли, тайников, оружия и прицелов.*

- **Устранено 100%-воспроизводимое зависание / тихий вылет в бою у бункера учёных на Янтаре (`l08_yantar`):** добавлена защита `DirectionWalkGuard` от циклов во всех 7 обходчиках графа уровня (`level_graph_inline.h`, `level_graph_vertex.cpp`, `level_script.cpp`), безопасно разрывающая 4-циклы AI-сетки (`72768/73108/74227 -> 72417`, `73106 -> 74734`), а также исправлен ряд вторичных C++ проверок границ, `invalid_vid`, взрывов, пуль, укрытий и Luabind-границ.
- **Производительность и чистота логов (движок и скрипты):** `perf_metrics` и `perf_spike_us` теперь выключены по умолчанию (`0`, при этом ручное включение `perf_metrics 3` в консоли и лёгкие сводки `[frame]` сохранены); история прошлых сессий в логе ограничена последними 8 МиБ, буфер `LogFile` в памяти ограничен (`8192 -> 4096` строк под потокобезопасной блокировкой `LogScopeLock`), Windows `OutputDebugString` включается только под отладчиком; дампы текстур при смене уровня выключены по умолчанию (`rs_dump_level_textures 0`); добавлен потокобезопасный негативный кэш отсутствующих звуков в `SoundRender_Core`; убран спам `item place [%d]` (UB), `special danger animations`, `snd is nil!`, `ActiveItem() == nullptr` (теперь log-once), 15-секундный фриз `first_update_deferred_gc`, сглажен оффлайн-сканер (`400 мс / 2+1`), ускорен `gw_smart_cover` (поуровневый индекс) и `axr_main.SendScriptCallback` (0–4 аргумента без аллокации таблицы), исправлены `xr_conditions.actor_enemy()`, дефисы в `gm_orders.script`, 4 несуществующие работы в `yan_ecolog_bunker.ltx`, дублирующий таймер `gw_zombied.script` и инвертированный таймер `axr_dynamic_spawn.script`.
- **Двери NPC, остановка во время диалога и боевой ИИ:** доработаны C++/Lua-механики дверей (`doors_*`, `ph_door.script`, `xr_motivator.script`) и пауза движения NPC в диалоге (`LAG.should_hold_for_talk`, `xr_meet.script`); в `gw_squad_combat.script` исправлены уступка на вертикальных лестницах (`6.5 м`), 500-мс гонка `entry.uncovered`, резерв прикрытия `shared_cover`, микро-осцилляция `take_cover <-> improve_cover`, окно `just_seen` после попадания и сброс замера при смене цели.
- **Исправлены 25 конфигов предметов, торговли, тайников, оружия, прицелов, глушителей и 5 файлов вооружения (`alfa`, `killer`, `monolith`, `velhan`, `vgr`):** устранены ссылки на несуществующие секции, прицелы и текстуры (остальные 28 локальных `armament/*.ltx` по-прежнему не затрагиваются).
- **Проверка:** `135/135` Lua-тестов (`sim_dynamics` **218/218**, `test_ai_fixes_20261122` **110/110**, `sim_multisquad_topologies` **9/9**, `sim_urban_combat` **8/8**), `20/20` `test_gw_ai_medkits.lua`, `5/5` Python/shell-тестов, `41/41` `check_armament_sections.py`, `3/3` C++-теста, `129/129` `luajit -bl`, `audit_delta.py --verify --strict` OK; живые прогоны Янтаря и 5 сценариев `native-qa` на macOS — **0** вылетов/ошибок/спама, ~2× быстрее p95 на Припяти и Юпитере, логи на 29–68% компактнее.

## Исправления в 1.0.4 (2026-12-25)

*Релиз включает **пересобранные бинарники движка** для Windows x64 (`xrEngine.dll`, `xrGame.dll`) и macOS ARM64 (`xr_3da`) с фиксом взрывателя гранат F1 и приоритета активной взрывчатки в планировщике (`engine/xray-16-zt.patch`), а также скриптовые исправления этапов 1 и 2.*

- **Своевременная детонация гранат F1 и активной взрывчатки под нагрузкой (`src/xrEngine/xrSheduler.cpp`, `src/xrGame/Grenade.{h,cpp}`, `src/xrGame/ExplosiveItem.{h,cpp}`):** брошенные гранаты и активированная взрывчатка (`!H_Parent()` + активный взрыватель) помечаются как `shedule_Urgent()` в `CSheduler` (`ShedNearExplosive`), спящие бочки остаются в `ItemsNear`, а `CGrenade::UpdateCL()` вызывает `Destroy()` при `m_dwDestroyTime <= Level().timeServer()`.
- **Резервный Lua-путь дверей для NPC и защита от дребезга (`ph_door.script`, `xr_motivator.script`):** восстановлены вызовы `ph_door.try_to_open_door` / `try_to_close_door` в `xr_motivator.script` (ближняя полоса 500 мс, средняя — медленный тик, дальняя пропускается), добавлен антидребезг `DOOR_TOGGLE_COOLDOWN_MS = 1500` мс (игрок `db.actor` обходит задержку мгновенно), сравнение инициатора переведено строго на числовой `:id()` (устранён краш Luabind `No such operator defined` на userdata без `__eq`).
- **Полное поглощение в «Гегемонии фракций» (`gm_faction_leaders.script`, `gm_faction_leaders_events_after_dead.script`, `sim_garrison_pack.script`, `sim_squad_scripted.script`, `sim_squad.script`, `sim_smart.script`, `smart_terrain.script`, `gm_actor_hunter.script`):** исправлен срез префикса `actor_` (`sub(community, 7)`), добавлена заглушка убийцы `make_offline_killer_stub` (`id() == -1`) при гибели лидера от упакованного гарнизона; поглощение/очистка охватывает живые объединённые отряды, оффлайн-гарнизоны (`convert_packed_faction` / `purge_packed_faction`), владельцев смартов, охотников и счётчики; `eliminated_factions` сохраняется в сейве, устаревшие ID чистятся из `registered_squads`; при `unpack_level` сохраняется `entry.faction`, `refill_packed_smart` пропускает уничтоженные фракции, `set_squad_community` обновляет `registered_squads`, `team` участников и метки на карте.
- **Исправлена порча таймеров при загрузке сохранения (`utils.script`, `sim_brain.script`, `sim_smart.script`):** `utils.deserialize_timer_map()` теперь восстанавливает валидные CTime-таймеры напрямую во время `load_state` (который вызывается в C++ до `time_manager().load()`), не перезаписывая их значением `start_time + 1 ч`. Добавлена `utils.sanitize_timer_map(timer_map, now)` — выполняется после загрузки игрового времени и зажимает к `now` только действительно будущие/повреждённые/NaN-таймеры.
- **Защита от преждевременных спавнов и сброса таймеров при перезагрузке в той же сессии (`sim_brain.script`, `sim_smart.script`):** блокировка кадров загрузки (`precache_frame > 0`), `last_actor_update = nil`, пересборка `squads_by_level` на `actor_on_first_update`, окно стабилизации 5 с и ожидание `sim_brain.initialized` перед `check_owner`. В `spawn_defense_squad` на уровне игрока атакуемая база всегда перенаправляется на безопасную базу того же уровня либо откладывает спавн (`"under attack"`, `"wait"`) без списания таймера; при `actor <= 70 м` без безопасной альтернативной базы спавн откладывается (`"actor nearby"`, `"wait"`) только для враждебной фракции — мирные дружественные базы спавнят защиту без блокировки (`R17_1`).
- **Устранены ложные паузы возрождения служебных NPC (`sim_smart.script`):** `service_point_under_attack()` больше не ставит паузу из-за далёких посторонних перестрелок (140 м), соседних вражеских гарнизонов и служебных отрядов, но по-прежнему блокирует респавн при реальной атаке, захвате и бое собственного гарнизона (включая именных офицеров-одиночек). Перезагрузка паузу не сбрасывает.
- **Спокойное поведение служебных NPC при фоновых боях (`xr_combat_ignore.script`, `gw_squad_combat.script`, `xr_danger.script`, `xr_meet.script`):** торговцы, механики, медики, бармены и исследователи (не затрагивает лидеров фракций, сюжетных NPC и компаньонов) остаются на своём посте во время боёв за стенами/во дворе, реагируют только на видимую угрозу `<= 9 м` или на конкретного прямого атакующего (временная самооборона 12 с без постоянного отключения `xr_combat_ignore_enabled` в pstor, с авто-исцелением старых сохранений и учётом `combat_ignore_keep_when_attacked`). В `xr_danger` отключены косвенные угрозы и слух, инерция ограничена `<= 4.5 с`, все разрешённые опасности (`grenade <= 8 м`, `attacked`, `hit`, `visual <= 8 м`) удерживают `hide_na` на месте без ухода в движковый `action_danger_planner`, а привязка `xr_danger`/`service_post` идёт к позиции работы `xr_gulag` (4 м / 15 м). `xr_meet` сохраняет возможность диалога при `best_enemy() == nil`.
- **Исправлено ложное ожидание после боя в `post_combat_idle.script`:** ветки `on_ladder_now` и `order_active` снимают таймер (`self.st.timer = 0`) и чистят анимацию на лестнице, устраняя пинг-понг на лестницах/лесах и паузы после мирных маршей/приказов.
- **Фильтрация некорректных прицелов в `gm_armament.script`:** `is_valid_attachable_scope()` отсеивает `wpn_addon_scope*`, фиктивные `slot_type` (`99999`/`65545`) и записи, отсутствующие или не являющиеся `scope` в `[addons_table]`.
- **Тесты и проверка:** `test_gw_ai_medkits.lua` (**20/20**), `test_gw_offline_garrison.lua` (**16/16**), `test_post_combat_idle.lua` (**9/9**), `test_doors_fallback_104.lua` (**7/7**), `test_hegemony_104.lua` (**8/8**), `test_reload_and_service_spawn_104.lua` (**11/11**), `test_service_npc_behavior_104.lua` (**5/5**), `test_base_occupation.lua` (**33/33**), `test_service_respawn.lua` (**24/24**), `test_r17_pripyat_fixes.lua` (**7/7**), `test_offline_combat.lua` (**PASS**), `luajit -bl` — OK, `audit_delta.py --verify --strict` — OK.

## Исправления в 1.0.3 (2026-12-23)

*Чистый скриптово-конфиговый релиз (изменений в C++ нет; используются проверенные бинарники `1.0.2` для macOS ARM64 и Windows x64).*

- **Возвращён состав обычных отрядов «Чистого Неба» к `3,3` по конфигу (`sim_squad_scripted.script`):** удалены жёстко зашитая таблица `csky_regular_sections`, принудительное переопределение `full_size()` на 5 бойцов, принудительный `5,5` в `create_npc()` и отладочные принты `[map_spawn] csky section`. (`gm_armament.script` чист; локальные конфиги «Чистого Неба» на Mac — `csky_default_squads.ltx`, `armament/csky.ltx` и `<supplies>` в `character_desc_general_csky.xml` — возвращены к ванили GW `0.5.5` и по-прежнему не включаются в архив.)
- **Исправлен сброс уничтоженного гарнизона в `meta_combat_tick` (`sim_offline_control.script`):** на финальном броске боя (`wiped`) сразу повторно проверяется `first_hostile_entry_index`, удаляются побеждённые упакованные служебные NPC (кроме лидера `_leader`), владелец пустой точки сбрасывается на `none` через `check_smart_owner(smart)` даже если служебных записей не было, пишется лог `over (garrison destroyed)` и исключено обращение к освобождённому `squad` после `remove_npc()`. `estimate_npc_count()` учитывает `misc\squad_descr\custom\<faction>.ltx` (кэш сбрасывается в `load_state`), а `estimate_squad_power()` масштабирует силу по `npc_count_override`.
- **Именные отряды-офицеры (1 боец) вынесены из обычных слотов `5/5` (`sim_garrison_pack.script`, `sim_smart.script`, `gw_garrison_balance.script`):** экспортирована функция `is_named_single_section()` (27 секций в `default.ltx`, включая офицеров «Альфы» на `jup_factory` и офицеров «Мёртвых» на `jup_south_bunker`; 66 совпадений по всем ванильным `squad_descr/*.ltx` без ложных срабатываний) — они не занимают слоты `5/5`, `native_used`, `squads_on_the_way` и не подпадают под обрезку/роспуск `gw_garrison_balance` и `check_owner`, но по-прежнему учитываются для владения базой и `squad_people`.
- **Снижена частота болтовни и анекдотов у костра (`sr_camp.script`):** пауза в состоянии `idle` увеличена с `12–20 с` до `25–40 с`, убрано подряд идущее переключение `story -> story` (`{"idle", "idle", "harmonica", "guitar"}`), убран двойной вес выбора `story` в `set_next_state()` и добавлена общая пауза лагеря `12–22 с` (`next_idle_talk_tg`, при входе в `idle` — `4–10 с`) между idle-репликами `"state"`. Все прежние фиксы костра и шуток для не-одиночек сохранены.
- **Спокойное оффлайн-пополнение упакованных гарнизонов (`sim_garrison_pack.refill_packed_smart`, хук в `sim_smart.smart_terrain_on_update`):** восстанавливает повреждённые упакованные боевые записи (+1 боец раз в 60 с спокойствия) без создания серверных объектов, без новых ID и без изменения формата сохранений; при первом появлении / после `load_state` запускается свежий 60-секундный отсчёт покоя (без мгновенного лечения при загрузке). Добавлены защиты `IsSquad(sq)` от переиспользованных ID, отказ от `is_squad_monster[faction]`, защита от отката `time_global()` и сброс таймеров/кэшей в `load_state`.
- **Исправлен завышенный подсчёт `squad_people` в ПДА (`sim_smart.script`, `sim_garrison_pack.script`):** переход на `get_combat_meta_npc_count()` (с запасным режимом) исключил подсчёт упакованных служебных NPC как боевых.
- **Служебные отряды не перехватывают раненых (`gw_squad_combat.script`):** в `wounded_taken()` и `wounded_movement_allowed()` торговцы/бармены/медики/механики/исследователи (`trader`/`barmen`/`medik`/`medic`/`doctor`/`mechanic`/`explorer`) больше не резервируют и не отбирают раненых врагов у боевых отрядов (самооборона против активной угрозы сохранена).
- **Проверка:** `luajit tests/test_gw_ai_medkits.lua` — **19/19 PASS**, `luajit tests/test_gw_offline_garrison.lua` — **16/16 PASS**, `luajit -bl` — OK, `audit_delta.py --verify --strict` — OK.

## Исправления в 1.0.2 (2026-12-23)

- **Исправлен вылет при спавне псевдогиганта (`Can't find variable Run_Attack_Dist`) и скрытое UB в контроллерах мутантов:**
  - `control_run_attack.cpp`: добавлена проверка `line_exist` для `Run_Attack_Dist` / `Run_Attack_Delay` и флаг `m_loaded` (при отсутствии ключей способность безопасно отключается).
  - `control_jump.h` / `control_jump.cpp`: инициализированы все поля и добавлена защита `line_exist` для всех 9 ключей `jump_*` (устранено скрытое UB у кровососа, добавляющего `eControlJump` после `inherited::Load()`), а также проверки `fis_zero(cur_factor)`, валидности `motion` и `blend`.
  - `control_rotation_jump.cpp`, `control_manager_custom.cpp`: добавлены проверки `fis_zero(m_accel)`, null `skel_animated` и невалидных анимаций.
  - В `configs/creatures/m_giant.ltx` возвращены `Run_Attack_Dist` / `Run_Attack_Delay` для совместимости со старыми бинарниками (отсутствующая `stand_attack_run_0` по-прежнему блокируется в C++). В `m_boar.ltx` строки оставлены закомментированными для защиты непропатченных бинарников.
- **Устранены 8× `FATAL ERROR` сталкеров (инвариант `crouch + free` в `CScriptActionWrapper`):**
  - Исправлен порядок вызовов `set_mental_state(anim.danger)` перед `set_body_state(move.crouch)` и `set_body_state(move.standing)` перед `set_mental_state(anim.free)` в `xr_wounded.script`, `gw_zombied.script` и `xr_reach_task.script`.
- **Устранены 11 494× ошибок `CharacterCommunity available only for InventoryOwner` и 13× `cannot access class member active_item!`:**
  - Добавлены проверки `IsStalker(...)` / `character_community(...)` / `alife_character_community(...)` (для серверных `se_obj`) в `bind_campfire.script`, `gw_squad_combat.script`, `xr_conditions.script`, `alun_utils.script` и ещё 17 скриптах (`sr_camp`, `gm_faction_leaders`, `sim_combat_manager`, `npc_death_sound`, `dynamic_news_helper`, `xrs_facer`, `gw_zombied`, `gw_squad_tactics`, `xr_combat_ignore`, `xr_wounded`, `xr_reach_task`, `sr_light`, `xr_effects`, `gw_combat_wounds`, `xr_cover`, `xr_motivator`, `axr_npc_vs_box`).
- **Устранены зависания движка при выходе из игры и потере фокуса окна (`TaskManager`, `Event`, `device.cpp`, `x_ray.cpp`):**
  - `src/xrCore/Threading/TaskManager.cpp` (macOS + Win64): в `TaskManager::~TaskManager()` флаг `shouldPause` теперь сбрасывается до `shouldStop` (а `Sleep(0)` заменён на `Sleep(1)`), в `TaskWorkerStart()` добавлены проверки `shouldStop` до ожидания и в условии цикла `shouldPause`, а при выходе поток ретранслирует `newWorkArrived.Set()` — устранён livelock при выходе из игры при потере фокуса.
  - `src/xrCore/Threading/Event.cpp` (только POSIX / macOS): убран лишний `pthread_cond_signal` из `Event::Reset()`, выставление `m_id.signaled = true` перенесено до `pthread_cond_signal` в `Event::Set()`, исправлено переполнение наносекунд `timespec` в `Event::Wait(u32)`.
  - `src/xrEngine/device.cpp` (macOS + Win64): вызов `TaskScheduler->Pause(true)` в `CRenderDevice::OnWindowActivate()` защищён условием `if (!b_is_Active)`, поэтому режим `rs_always_active on` больше не усыпляет рабочие потоки при потере фокуса.
  - `src/xrEngine/x_ray.cpp` (macOS + Win64): в `CApplication::Run()` после `while (!SDL_QuitRequested())` перед `Device.Shutdown()` добавлено штатное закрытие `g_pGameLevel` и физического потока `CPHWorld` — устранено зависание при прямом `SDL_QUIT` (`Cmd+Q`, закрытие через Dock / завершение ОС). *(Для сборки Win64 1.0.2 помимо `xrGame.dll` нужно пересобрать `xrCore.dll` и `xrEngine.dll`.)*
- **Проверка живой симуляцией:** все **152/152** конкретных спавнимых секций мутантов из всех 17 `m_*.ltx` протестированы в живом macOS ARM64 `xr_3da` — **0** вылетов, **0** ошибок анимаций и **0** Lua-ошибок. Также пройдены **6/6** тестов стабильности и выхода: стресс-спавн через границу A-Life ID `32768` (`22244..33817`, 30/30 онлайн/бой/гибель/удаление + переключение фокуса без просадки FPS), **3/3** последовательных цикла консольного `quit` (с фокусом и без) и **2/2** прямых `SDL_QUIT` при `rs_always_active off` и неактивном окне (`shouldPause == true`) — все завершились с кодом `0` и **0** ошибок.

## Исправления в 1.0.1 (2026-12-23)

- **Вылет при атаке кабана и псевдогиганта (`shared_motions::motion_def()`):**
  - В C++ движке добавлены runtime-проверки валидности анимаций для `CControlRunAttack`, `CControlRotationJump`, `CControlMeleeJump`, `CControlThreaten`, `CControlCriticalWound`, `CControlManagerCustom` и `CControlAnimation` (`play_part`, `restart`, `motion_time`): способности с отсутствующей на модели анимацией больше не активируются и не приводят к `EXCEPTION_ACCESS_VIOLATION` в Release-сборках.
  - В `configs/creatures/m_boar.ltx` и `m_giant.ltx` отключены `Run_Attack_Dist` / `Run_Attack_Delay` (анимация `stand_attack_run_0` отсутствует в `.omf` кабанов и псевдогигантов; у кабанов сохранены `aom_animation_left/right`), а в `m_boar.ltx` спящие ссылки `critical_hit_torso_0` заменены на `critical_hit_head_0`.
- **Очистка лога в бою с мутантами:** устранены повторяющиеся Lua-предупреждения (`CharacterCommunity available only for InventoryOwner`, `CAI_Stalker : cannot access class member wounded!`, `path_type!`) в `gw_squad_combat.script`, `gw_squad_tactics.script`, `gw_smart_cover.script`, `xrs_kill_wounded.script`, `sim_squad_scripted.script`, `xr_reach_task.script` и исправлена инвертированная проверка актёра в `alun_utils.script`.

---

## Подробный состав аддона по системам

### 1. Боевой ИИ и тактика отрядов
**Основные файлы:** `scripts/gw_squad_combat.script`, `scripts/gw_squad_tactics.script`, `scripts/gw_squad_hunt.script`, `scripts/rx_ff.script`, `configs/ai_tweaks/gw_squad_combat.ltx`, `src/xrGame/ai/stalker/ai_stalker_fire.cpp`.

- **Оповещение и общий бой:**
  - Боец, который ведёт бой и недавно видел/слышал врага, передаёт контакт своему отряду (`alert_squad_radius`), гарнизону той же точки (`alert_base_radius`) и дружественным отрядам поблизости (`alert_friends_radius`).
  - При попадании по NPC от другого NPC (не от игрока) цель раскрывается союзникам рядом (`reveal_attacker_on_hit`, `hit_reveal_radius`).
  - Соседние дружественные отряды (`battle_link_dist`), дерущиеся с теми же врагами, объединяются в один общий бой с общим расчётом соотношения сил.
- **Роли и манёвры:**
  - **Оборона:** бойцы с линией огня удерживают рубеж (`hold`), «слепые» защитники подтягиваются к стреляющим союзникам (`defense_support_dist`), выстраивается линия обороны со стороны угрозы (`defense_line`), тыл прикрывает обратный сектор (`defense_rear_guard`).
  - **Наступление и штурм:** при достаточном перевесе (`assault_ratio`) отряд делится на огневые группы: одни перебегают к следующему рубежу (`move`), другие прикрывают огнём (`cover`). Несколько отрядов двигаются двумя волнами с фланговым обходом (`flank_angle_deg`), а при подавляющем перевесе (`crush_ratio`) — одновременно. На близкой дистанции (`close_combat_dist`) и против мутантов управление возвращается движковому бою.
  - **Дозачистка точки (`gw_squad_hunt`):** после потери визуального контакта отряд проверяет последние известные позиции врага (`secure_known_area`, `secure_garrison`), а не бросает бой в режиме караула.
- **Позиционная стрельба и оружие:**
  - Поиск позиций проверяется лучами по статической геометрии (предпочтение: «окно» → «угол» → открытая позиция).
  - Учёт установленного прицела при расчёте точности NPC (`ai_stalker_fire.cpp`).
  - Простреливаемые материалы (камыш, кусты, сетка, вода, `fake`) не блокируют лучи проверки видимости/дружественного огня; добавлен 35 мс кэш проверок дружественного огня (`npc_ff_pick_cache_ms`).
  - При прекращении огня NPC отменяет отложенный одиночный выстрел (`WeaponMagazined.cpp`).
  - Добивание лежачих раненых врагов (`finish_wounded`) и обработка сдачи в плен.

### 2. Анимированные боевые укрытия (`SmartCover`)
**Основные файлы:** `scripts/gw_smart_cover.script`, `scripts/gw_smart_cover_profiles.script`, `scripts/smart_covers_loophole_*.script`, `configs/ai_tweaks/gw_smart_cover_models.ltx`, `configs/smart_cover.ltx`, `src/xrGame/smart_cover_animation_selector.cpp`, `src/xrServerEntities/xrServer_Objects_Alife_Smartcovers.cpp`.

- Временные тактические укрытия `gw_tactical_smart_cover` создаются рядом с подходящими укрытиями во время боя без изменения карт и `all.spawn`.
- В `smart_cover_animation_selector.cpp` устранены микропаузы (< 0.15 с) внутри анимаций стрельбы из бойниц и сохраняется локальный кадр при повторных циклах выглядывания/стрельбы.
- `CSE_SmartCover::can_save()` возвращает `false` для `gw_tactical_smart_cover`, поэтому временные укрытия не сохраняются в `.scop` и не ломают загрузку сохранений в чистом Global War.

### 3. Медицина, ранения и экономика лута
**Основные файлы:** `scripts/gw_ai_medkits.script`, `scripts/gw_combat_wounds.script`, `scripts/xr_eat_medkit.script`, `scripts/xr_help_wounded.script`, `configs/gameplay/dialogs.xml`, `configs/ai_tweaks/gw_squad_combat.ltx`, `src/xrGame/addon_api_character.cpp`.

- **Шанс ранения вместо смерти:** при смертельном попадании не в голову с шансом `wound_instead_of_death` боец падает раненым (точный расчёт через хук `BeforeHealthDamage` с запасным Lua-режимом на старых движках).
- **Скриптовая выдача аптечек NPC:**
  - Работает полностью в рантайме через `gw_ai_medkits.script` после распаковки инвентаря и кастомного снаряжения.
  - Файлы `configs/misc/armament/*.ltx` и кастом игрока из Редактора фракций **не изменяются**.
  - По умолчанию (`ensure_npc_medkits_keep_vanilla_loot = true`) при смерти NPC скрипт удаляет **только неиспользованные скриптовые аптечки** (по сохранённым ID и проверке владельца/секции), оставляя ванильный и кастомный лут с трупов неизменным.
  - Не выдаёт аптечки торговцам, зомбированным, мутантам и записям из `misc\armament\ignore.ltx`.
- Расширены условия помощи раненым и самолечения.

### 4. Эффекты попаданий (`gw_hit_fx`)
**Основные файлы:** `scripts/gw_hit_fx.script`, `configs/ai_tweaks/gw_hit_fx.ltx`.

- Кровь, брызги, эффекты хедшотов, искры от брони и шлемов, пыль от ткани.
- Периодическое кровотечение раненых и свежих трупов (с лимитом активных частиц `max_active_particles` и `max_bleeding_entities`).
- 3D-звуки попаданий и рикошетов с защитой от спама (cooldown на NPC и глобальное окно звука).
- На игрока эффекты не применяются.

### 5. Орда зомбированных (`gw_zombied`)
**Основные файлы:** `scripts/gw_zombied.script`, `scripts/xr_combat_zombied.script`, `configs/creatures/m_stalker_zombied.ltx`.

- Погибшие сталкеры (не хедшот, не защищённые) отслеживаются до 210 с (лимит 48 записей).
- При приближении живого зомбированного (в пределах 8 м по горизонтали, `|dy| ≤ 2.5 м`, без сплошной стены) срабатывает проверка поднятия (75% онлайн; 12% оффлайн в победивший отряд зомбированных).
- 3 стадии поднятия: лежачий `wounded_zombie` (0.38 HP, импульсы обнаружения для защитников) → подъём `wounded_to_idle_0` (0.56 HP) → готовность к бою (0.72 HP, оповещение орды).

### 6. Гарнизоны, A-Life, КПК и навигация
**Основные файлы:** `scripts/gw_garrison_balance.script`, `scripts/gw_squad_refill.script`, `scripts/gw_squad_reports.script`, `scripts/gw_squad_roster.script`, `scripts/sim_*.script`, `src/xrGame/ui/UIMapWnd.cpp`, `src/xrGame/movement_manager_physic.cpp`, `src/xrAICore/Navigation/level_graph.cpp`, `src/xrEngine/Feel_Vision.cpp`, `src/xrCore/Threading/TaskManager.cpp`.

- **Многоэтажные локации:** `ground_snap()` в `movement_manager_physic.cpp` определяет плоскость пола по связанной соседней ячейке уровня вместо поиска по высоте — устранено проваливание NPC на нижний этаж.
- **Граф навигации (`level_graph.cpp`):** 3D-взвешенная манхэттенская эвристика, DSU-фильтрация отвесных «островов» и BFS-разблокировка проходов к защищённым смартам и переходам между локациями.
- **Зрение (`Feel_Vision.cpp`):** новые объекты, попавшие в поле зрения, проверяются в первую очередь и не ждут полного обхода старого списка.
- **КПК (`UIMapWnd.cpp`):** при клике по перекрывающимся меткам перебираются все метки под курсором (сначала верхняя, затем от меньшей к большей), поэтому отряд внутри аномалии снова выбирается; исправлено позиционирование всплывающего меню у нижнего края карты.
- **Гарнизоны и доклады:** балансировка расселения гарнизонов, пополнение спокойных отрядов на своих точках (`gw_squad_refill`), живой подсчёт состава для ПДА (`gw_squad_roster`) и текстовые доклады рядовых отрядов (`gw_squad_reports`, `st_gw_squad_reports.xml`).
- **Очистка `gm_armament.script`:** убрано навязанное улучшение снаряжения «Чистого Неба», сохранены только защиты от вылетов (`config_file_exists`, `ini:section_exist`).
- **Метка версии:** в главном меню над версией игры добавлена отдельная янтарная строка `Тактика Зоны 1.0.6 - Патч 1` (на английском — `Zone Tactics 1.0.6 - Patch 1`), локализованная через `st_gw_addon_menu_badge` и `st_gw_addon_menu_badge_patch` (`gw_zt_version.script`, `ui_main_menu.script`).

---

## Установка, совместимость и настройки

- **Требования:** установленная лицензионная копия **S.T.A.L.K.E.R.: Зов Припяти** (Steam / Enhanced Edition / GOG / коробочная версия) и чистый **Global War 0.5.5** с патчами `0.5.5-patch1..5`.
- **Изолированная установка:** все файлы (включая `Start-ZT.exe` и документацию) лежат в `addons/zonetactics/` и подключаются через `-addon_gamedata`. Официальные проверки целостности и патчи Global War не удаляют папку `addons/zonetactics/`, а ванильные файлы не перезаписываются.
- **Официальный лаунчер, патчи и настройки:**
  - патчи `0.5.5-patch1..5`, проверка целостности, Редактор фракций (`.gwfe`, `armament/custom/*`), профили управления и сохранённые настройки лаунчера (`appdata/user.ltx`, `gamedata/configs/alife.ltx`) работают автоматически;
  - аргументы командной строки из лаунчера (`-dbg`, `-noprefetch`, `-no_staging`, `-uidbg`, `-checks` и т.д.) не подхватываются автоматически — при необходимости допишите их в свойствах ярлыка `Start-ZT.exe` (например, `Start-ZT.exe -dbg`), пускач пробрасывает все флаги в `xrEngine.exe`.
- **Совместимость с другими модами (текстуры, оружие, ИИ):**
  - *Без конфликтов:* текстуры, модели, звуки, погода, шейдеры, интерфейсы/HUD, броня и оружейные паки (`configs/weapons/`, `configs/items/`, `configs/misc/armament/`, `configs/misc/trade/`, `meshes/`, `textures/`, `sounds/`), а также кастом из Редактора фракций и `character_desc_*.xml`. ИИ корректно подхватывает новое оружие и учитывает бонус установленной оптики.
  - *Возможны конфликты (потребуется ручной мерж):* крупные оружейные паки, которые правят `configs/system.ltx` (новые `#include`) или `configs/creatures/damages.ltx` — перенесите добавленные ими правки в одноимённые файлы внутри `addons/zonetactics/gamedata/configs/`. Также ручное слияние требуется для других ИИ-/A-Life-модов (те же `xr_*.script`, `sim_*.script`, `state_mgr*.script`), модов на `configs/gameplay/dialogs.xml` и модов со своим движком (`bin/xrEngine.exe`, `xrGame.dll`).
- **Быстрые пользовательские настройки:**
  - `addons/zonetactics/gamedata/configs/ai_tweaks/gw_squad_combat.ltx` → `[settings]`:
    - `enabled = true/false` — общий выключатель отрядной тактики;
    - `ensure_npc_medkits = true/false` — выдача аптечек NPC скриптом;
    - `ensure_npc_medkits_min = 1` — минимальное количество аптечек у живого NPC;
    - `ensure_npc_medkits_keep_vanilla_loot = true/false` — удалять ли неиспользованные скриптовые аптечки при смерти (сохранение ванильного лута).
  - `addons/zonetactics/gamedata/configs/ai_tweaks/gw_hit_fx.ltx` — включение/выключение крови, искр, звуков и лимитов частиц.

---

## Лицензия
Распространяется бесплатно по лицензии **MIT** (см. `LICENSE` и `THIRD-PARTY-LICENSES.txt`). Неофициальная некоммерческая фанатская модификация, не связанная с GSC Game World; не содержит оригинальных игровых ассетов GSC Game World.

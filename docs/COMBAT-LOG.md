# Как читать лог боя

Лог лежит в `appdata/logs/openxray_<имя пользователя>.log`. В файле последние 5 запусков игры, каждый начинается строкой `========== Game started: <дата> ==========`.

Бой пишут два скрипта:

- `[gw_combat_log]` — кто воевал, с чем, куда попал, от чего погиб и чем бой закончился. Начинать разбор удобнее с этих строк.
- `[gw_squad_combat]` — почему боец поступил именно так: роли, выбор укрытия, приказы, тревоги.

Первое число в строке — секунды с запуска игры. Дату и время суток даёт строка `player`. Имена в `[gw_combat_log]` записаны без приставки `sim_default_`, поэтому поиск по `stalker_035373` находит бойца в обоих скриптах.

## Строки `[gw_combat_log]`

### Начало боя

```
1834.20 fight starts: squad stalker_sim_squad_rybech23892, 4 men, at point esc_smart_terrain_5_7 (stalker), order: esc_military_blokpost (army)
1834.20 stalker_035373 enters the fight of stalker_sim_squad_rybech23892: stalker, rank 6000, suit stalker_neutral_1, wpn_ak74, mag 30, health 100, at -205,-20,-150, vertex 57401, camera 143 m, post camper@esc_smart_terrain_5_7_camper_1_walk
```

В скобках после точки — кто ею владеет. `order` — куда отряд шёл. `post` — пост или занятие, которое точка дала бойцу.

Звания: до 1000 новичок, до 3000 стажёр, до 5000 опытный, до 7000 профессионал, до 9000 ветеран, до 11000 эксперт, до 15000 мастер, от 15000 легенда.

### Что делает каждый боец, раз в 10 секунд

```
1844.35 squad stalker_sim_squad_rybech23892 men: stalker_035373 hold/threat_fire corner 2>2 enemy 52m+ hp100 mag24 shots6 upd0.1 cam143 | stalker_035374 ...
```

| Часть | Что значит |
| --- | --- |
| `hold/threat_fire` | роль и приказ. Роли: `hold` держит позицию, `move` перебегает, `cover` прикрывает, `watch` следит за сектором, `sweep` проверяет место, `finish` добивает |
| `corner` | место: `corner` угол, `window` окно или низкая стена, `animated` анимированное укрытие, `open` открыто, `blind` врага оттуда не видно, `on_the_way` бежит, `no_place` место не выбрано |
| `2>2` | движение сейчас и что приказано движку: 0 шаг, 1 бег, 2 стоит |
| `enemy 52m+` | расстояние до своей цели, `+` видит её, `-` не видит |
| `shots6` | сколько патронов ушло с прошлой такой строки |
| `upd0.1` | сколько секунд назад до бойца дошло обновление приказа |
| `cam143` | метров до камеры |

### Потери и попадания по своим

```
1851.02 killed: stalker_035373 (stalker, rank 6000, hold/assault_fire on_the_way, 17 s in the fight) by military_525466 (army, rank 15000, wpn_pkm, 61 m); hits in last 15 s: military_525466 x3, military_525468 x1
1852.40 friendly fire: stalker_035374 hit by stalker_035376 (stalker, rank 3000, wpn_ak74, 12 m)
```

`not in a squad fight` — погибший не воевал в составе отряда. Попадания одного стрелка по своим пишутся не чаще раза в 2 секунды, в итоге боя посчитаны все.

### Итог боя

Пишется, когда отряд не воюет 40 секунд, сначала на отряд, потом на каждого бойца.

```
1939.10 fight over: squad stalker_sim_squad_rybech23892, 59 s, at point esc_smart_terrain_5_7 (stalker), order: esc_military_blokpost (army), fighters 4, killed 1, shots 88, reloads 3, hits 9, kills 1, taken 14, friendly 0, cover 71, open 23, moving 5, stuck 1, sees 96, silent 40
1939.10 - stalker_035373 (killed): 17 s, shots 12, reloads 0, hits 1, kills 0, taken 3, friendly 0, cover 60, open 10, moving 30, stuck 0, sees 80, silent 25
```

Владелец точки в этой строке — уже после боя: сравните со строкой начала.

`shots` выпущено патронов, `hits` попаданий по врагам, `taken` получено, `friendly` попаданий по своим.

Остальное — проценты времени в бою:

- `cover` стоит за укрытием, `open` стоит без него, `moving` бежит или идёт;
- `stuck` приказано бежать, а движок держит на месте. Рядом с камерой около нуля, дальше 100 м от неё приказ доходит с задержкой и набегает несколько процентов;
- `sees` видит врага, `silent` видит его дольше 3 секунд и не стреляет.

### Игрок и настройки

```
1840.00 player: l01_escape, at -190,-19,-20, vertex 57000, health 100, wpn_ak74, mag 30, stalker, clock 23:41:07, game time 11:05, squads fighting 3
1800.00 settings: addon 1.0.6, npc_perf_binder_far_dist 100, ...
```

Игрок — раз в 10 секунд, пока идёт бой, и раз в минуту в тишине. Когда игрок погиб, строк `player` больше нет, а бой пишется дальше. Настройки — один раз после загрузки.

## С чего начать разбор

| Вопрос | Что искать |
| --- | --- |
| Кто победил | владелец точки в `fight starts` и в `fight over` |
| Почему отряд быстро полёг | `killed:`: кто стрелял, его звание, оружие, расстояние, где стоял погибший |
| Слабо стреляли | `silent` и `shots` в `fight over`, `reloads` |
| Пренебрегали укрытиями | `open` и `cover` в `fight over` |
| Боец застыл | `stuck` в итоге, приказ на бег (`assault`, `assault_fire`) при `2>2`, большой `upd`, строки `frozen on the way`, `stalled at combat destination` и `order … of another script ignored` |
| Стреляли по своим | `friendly fire` |

`frozen on the way, order handed over again` из `[gw_squad_combat]` значит, что боец получил приказ бежать и не сдвинулся, поэтому игра сбросила ему позу и отдала приказ ещё раз. В скобках записано, что его держало: шаг планировщика (`step`), блокировка оружия (`weapon_lock`), анимация (`anim`, `pose`), сколько миллисекунд не было обновления (`updated`) и расстояние до камеры (`camera`).

`fights with his squad, order guard of another script ignored (40 since the last line), called by move_mgr:405 < xr_camper:486` из `[gw_squad_combat]` значит, что посреди боя бойцу пытался приказывать другой скрипт, обычно логика его поста. Такой приказ не исполняется. В скобках — сколько их было с прошлой строки, после `called by` — кто отдал приказ: файл и строка, дальше те, кто его вызвал. Строка пишется не чаще раза в 10 секунд на бойца. Пока бойца ведёт бой отряда, позы `guard` в строках `men:` быть не должно.

## Как выключить

`debug = false` в `gamedata/configs/ai_tweaks/gw_squad_combat.ltx` выключает оба набора строк. В релизах лог включён, чтобы игроки могли прислать его вместе с отзывом.

Скрипт `gw_combat_log.script` только читает и на бой не влияет. При ошибке внутри он пишет `switched off after an error` и молчит до следующей загрузки. Проверка: `luajit macos-native/tests/gw_squad_combat/test_combat_log.lua`.

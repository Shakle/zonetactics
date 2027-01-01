<p align="center">
  <img src="docs/cover-ru.jpg" alt="Global War — Тактика Зоны (Zone Tactics)" width="100%">
</p>

<h1 align="center">Global War — Тактика Зоны (Zone Tactics)</h1>

<p align="center">
  <img src="https://img.shields.io/badge/version-1.0.8-amber" alt="Version">
  <img src="https://img.shields.io/badge/Global%20War-2026.12.31--Dev-blue" alt="Global War">
  <img src="https://img.shields.io/badge/platform-Windows%20x64%20%7C%20macOS%20ARM64-lightgrey" alt="Platforms">
  <img src="https://img.shields.io/badge/license-MIT-green" alt="License">
</p>

Неофициальный аддон для **S.T.A.L.K.E.R.: Global War**, который перерабатывает боевой ИИ и отрядную тактику.

## Какая версия вам нужна

| Ваша Global War | Версия аддона | Где взять |
| --- | --- | --- |
| 2026.12.31-Dev и новее | **1.0.8** | Каталог аддонов в лаунчере игры или [релиз zone_tactics_extra](https://github.com/Global-War-Addons/zone_tactics_extra/releases/tag/v1.0.8). Для Mac ещё есть [архив с лаунчером и движком](https://github.com/Shakle/zonetactics/releases/tag/v1.0.8). Исходники в ветке `main` |
| 0.5.5 + patch5 | **1.0.6 - Патч 1** | [Релиз этого репозитория](https://github.com/Shakle/zonetactics/releases/tag/v1.0.6-patch1). Исходники в ветке [`release/1.0.6`](https://github.com/Shakle/zonetactics/tree/release/1.0.6) |

Аддон `gw_npc` выключать не нужно, с версии 1.0.8 они работают вместе. Сохранения Global War 0.5.5 к новой версии игры не подходят, нужна новая кампания.

Версия 1.0.8 проверена в игре на macOS. На Windows она пока не проверялась.

## Что внутри

- **Отрядная тактика и боевой ИИ:** общее оповещение о контакте, роли обороны и штурма (`hold` / `move` / `cover` / `storm`), фланговые обходы, дозачистка, оценка укрытий лучами и честная оптика.
- **Укрытия, медицина и эффекты:** временные тактические укрытия, шанс ранения вместо смерти, аптечки у бойцов, эффекты попаданий, орда зомбированных.
- **Жизнь на точках:** пополнение и смена гарнизонов, преследование противника, донесения в ПДА, подсказки на карте с отрядами, бойцами и подкреплениями, судьба группировки после гибели лидера.
- **Работа вместе с новой Global War:** личные приказы из режима командования важнее тактики отряда, переключатель «Полный бой отрядов» в настройках игры возвращает встроенную тактику.

Офлайн-войну и движок на Windows с версии 1.0.7 даёт сама игра. Поэтому скриптов `sim_*` и правок движка для Windows здесь больше нет, они остались в `release/1.0.6`.

## Структура репозитория

| Папка | Назначение |
| --- | --- |
| `gamedata/`, `addon.ltx` | Аддон 1.0.8, те же файлы, что в релизе `zone_tactics_extra` |
| `engine/` | Небольшой патч движка для macOS поверх `ChugunovRoman/xray-16` (`b4f30e6`) |
| `macos-native/` | Запуск игры на macOS и подготовка её файлов |
| `macos-overlays/` | Шейдеры и шрифты для macOS |
| `launcher/` | `GWD Launcher Mac`: изменения для macOS поверх лаунчера Global War 1.0.3. Что в нём своё и как обновлять, написано в [docs/macos/LAUNCHER.md](docs/macos/LAUNCHER.md) |
| `tools/build_mac_engine.sh`, `tools/test_tree_108.py` | Сборка движка для Mac и запуск старых тестов для 1.0.8 |
| `tests/addon/` | Тесты изменений 1.0.8 |

Эти части пока описывают и собирают версию 1.0.6: `docs/` (кроме `docs/macos/LAUNCHER.md`), остальные файлы в `tools/` (кроме `tools/workspace_sync.py`), `templates/`, `AUDIT-SUMMARY.md`, `audit-report.json`. Пользуйтесь ими из ветки `release/1.0.6`.

> **Не хранятся в git:** сама Global War, собранные программы, бэкапы, логи и кеши.

## Разработка

**Аддон.** Положите `gamedata/` и `addon.ltx` в папку `addons/zone_tactics_extra` игры или укажите лаунчеру свою папку аддонов. 48 базовых скриптов NPC сведены со скриптами Global War 2026.12.31-Dev. После обновления игры их нужно свести заново.

**Движок для Mac:**

```bash
tools/build_mac_engine.sh <новая папка для сборки>
```

**Тесты.** Они написаны для 1.0.6, поэтому для 1.0.8 сначала собирается отдельная папка. Что для неё нужно, написано в начале скрипта:

```bash
python3 tools/test_tree_108.py --base <скрипты игры> --old <версия 1.0.6> --engine <исходники движка> --out <новая папка>
python3 <новая папка>/macos-native/tests/run_all.py
```

12 тестов из 130 там не проходят. Это ожидаемо, причины перечислены в [Changelog](CHANGELOG.md).

## Документация

- [Changelog](CHANGELOG.md) · [Настройки и состав 1.0.8](https://github.com/Global-War-Addons/zone_tactics_extra#readme) · [Лицензия MIT](LICENSE)
- Для 1.0.6: [описание и патч-ноут](docs/PATCH-NOTES.md) · [документация для разработчиков](docs/DEVELOPER-GUIDE.md) · [сборка Win64](tools/BUILD-WIN64.md)

<p align="center"><sub>Неофициальная некоммерческая модификация, не связанная с GSC Game World. Оригинальные игровые ассеты не включены.</sub></p>

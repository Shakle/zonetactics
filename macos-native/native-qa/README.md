# Нативный QA-стенд боевого ИИ и приказов (Global War macOS)

Самодостаточный тестовый стенд для реальной симуляции боёв отрядов в нативном движке `xr_3da` с изоляцией каждого прогона, глубокой телеметрией v6 и автоматической проверкой поведенческих инвариантов.

## Структура
- `scenarios.json` — реестр 10 сценариев (`smoke` из 5 и `full` из 10), чекпоинтов и поведенческих assertions.
- `lua/` — opt-in QA Lua-модули (`zz_native_battle_qa*.script`), подключаемые только внутри изолированного прогона в `qa-runs`. В live runtime не копируются.
- `run.py` — подготовка и запуск одиночного сценария или создания чекпоинта (`prepare-scene-save`). Читает `configs`, `scripts`, `shaders`, `fonts` напрямую из рабочего дерева `gamedata/` (с адаптацией через `prepare-resources.py`).
- `analyze.py` — независимый анализатор телеметрии v6 + `console.log`, классификатор причин не-стрельбы (`fire_stalls_8s`), детектор слепого хождения (`blind_pacing_npcs`), FF-диагностика и вычисление `behavior_verdict` (`PASS` / `WARN` / `FAIL` / `INCONCLUSIVE` / `ERROR`).
- `run_suite.py` — пакетный прогон `smoke`/`full`, прогон офлайн-тестов (`--offline`), формирование `suite-report.md` и сравнение двух прогонов (`--compare A B`).

## Основные команды

Перед запуском убедитесь, что игра не запущена (`pgrep -x xr_3da`).

### 1. Самотестирование анализатора и синтаксиса Lua
```bash
python3 "macos-native/native-qa/analyze.py" --self-test
for f in macos-native/native-qa/lua/*.script; do
  luajit "macos-native/tests/gw_squad_combat/luacheck.lua" "$f"
done
```

### 2. Создание чекпоинта (например, Predbannik)
```bash
python3 "macos-native/native-qa/run.py" --scenario prepare-scene-save --destination-level predban --save last --run
```

### 3. Запуск одного сценария из workspace `gamedata/`
```bash
python3 "macos-native/native-qa/run.py" --scene forest-1v1-skirmish --run
python3 "macos-native/native-qa/run.py" --scene pole-orders-lifecycle --run
```

### 4. Восточные ворота Депо на Свалке

Создайте проверенный чекпоинт один раз и запустите сценарий с тремя отрядами
«Чистого неба» и двумя группами защитников. Для повторных прогонов используйте
тот же чекпоинт.

```bash
python3 -B macos-native/native-qa/run.py --scenario prepare-scene-save --destination-level l02_garbage --save last --run
python3 -B macos-native/native-qa/run.py --scene garbage-depot-east-gate --run
```

Сценарий ставит нападающих со стороны Автобусной остановки. Стенд выдаёт приказ
через КПК и для каждого бойца проверяет порядок зон: подход, проезд ворот,
двор за воротами. В отчёте видны задержка в проезде, разброс по трём полосам
внутри Депо и подтверждённые попадания нападающих после прохода. При сравнении
версий зафиксируйте сохранение флагом `--checkpoint <run-id>`.

### 5. Пакетный прогон и сравнение
```bash
# Быстрый smoke-набор (5 сценариев) + офлайн Lua-тесты
python3 "macos-native/native-qa/run_suite.py" --suite smoke --label quick --offline

# Полный пакет (10 сценариев)
python3 "macos-native/native-qa/run_suite.py" --suite full --label full-run --offline

# Сравнение двух прогонов (baseline vs after-fixes)
python3 "macos-native/native-qa/run_suite.py" --compare <suite-dir-A> <suite-dir-B>
```

Все изолированные запуски и отчёты по умолчанию складываются в `/Users/Shared/GlobalWarNative-502/qa-runs` (без пробелов в пути, чтобы корректно работал `-fsltx`).

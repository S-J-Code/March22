# KODA.md — March22 (Godot 4.7.2)

## Движок и пути
- GUI-редактор: `C:/Users/Marlboro/Desktop/project/Godot_v4.7.2-stable_win64.exe`
- CLI (для всех проверок): `C:/Users/Marlboro/Desktop/project/Godot_v4.7.2-stable_win64_console.exe`
- Корень проекта (`res://`): `C:/Users/Marlboro/Desktop/project/godot-projects/March22`
- Версия: 4.7.2.stable.official, рендер `mobile`, GDScript типизированный.

Все команды Godot запускать с `--path` на корень проекта — иначе `res://` не резолвится.

## Переменные для shell (git-bash)
```bash
GODOT="C:/Users/Marlboro/Desktop/project/Godot_v4.7.2-stable_win64_console.exe"
PROJ="C:/Users/Marlboro/Desktop/project/godot-projects/March22"
```

## Цикл проверки после правки кода
1. Синтаксис и загрузка проекта (около 1.5 c):
   `"$GODOT" --headless --path "$PROJ" --quit`
2. Отдельный headless-тест (`tests/*_check.gd`, `tests/*_integration.gd`, каждый — `extends SceneTree`):
   `"$GODOT" --headless --path "$PROJ" --script res://tests/pickaxe_check.gd`
   Итог — строка `RESULT checks=N fails=M`; `fails` обязан быть 0.
3. Пачка тестов:
   ```bash
   cd "$PROJ"
   for f in tests/*_check.gd tests/*_integration.gd; do
     echo "== $f"
     "$GODOT" --headless --path "$PROJ" --script "res://$f" 2>&1 | grep -E "FAIL|RESULT"
   done
   ```
4. Импорт ресурсов после добавления файлов в `assets/` или `data/`:
   `"$GODOT" --headless --path "$PROJ" --import`
5. Запуск игры с окном (только по явной просьбе, в фоне):
   `"$GODOT" --path "$PROJ" &`

## Известно про вывод
- `--headless` печатает `ERROR: Condition "!d.has(\"type\")"` из `material_storage.cpp` — это секция `[shader_globals]` в `project.godot` под dummy-рендерером, на логику тестов не влияет.
- В конце каждого теста `WARNING: ObjectDB instances were leaked at exit` — норма для запуска через `--script`.

## Правила работы с проектом
- Перед правкой кода читать `AGENT.txt` (архитектура, сцены, пауза, запреты) и `IDEA.md` (геймдизайн, лор, экономика).
- Числа и предметы — только в `data/*.json` через Autoload `GameDB` (`scripts/data/game_db.gd`); хардкод статов в скриптах запрещён.
- Правки `.tscn` и `.tres` — минимальными диффами, не переписывать файл целиком.
- Не индексировать и не трогать кэш `.godot/` (см. `.kodaignore`).
- Новые механики — с парным тестом в `tests/`.
- Геометрия коллизий (`scripts/world/chunk_mesher.gd`): не менять `COLLISION_DEPTH`, `COLLISION_HALF_THICK` и смещение полос `c_in` без замера в живой игре. Смещение внутрь прохода сужает его; если проход меньше диаметра капсулы (0.8 м), игрок застревает (проверено: `COLLISION_DEPTH=0.35` → залипание, `0.0` → нет). Перед правкой — дамп треугольников рядом с игроком.

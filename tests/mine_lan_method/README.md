# Локальные LAN-замеры шахты

Windows, Python 3 и Godot 4.7.2. Запускать из корня проекта после импорта ресурсов. Каталог результата должен отсутствовать. Два окна и релей используют UDP 24671 и 24672.

```powershell
$godot = 'C:\Users\Marlboro\AppData\Local\godot\godot.exe'
python tests/mine_lan_method/run.py --godot $godot --out C:\Temp\mine-lan-run --case L3:30 --case correction:75 --case physical:30
python tests/mine_lan_method/analyze.py C:\Temp\mine-lan-run C:\Temp\mine-lan-run\analysis.json
python tests/mine_lan_method/audit.py C:\Temp\mine-lan-run C:\Temp\mine-lan-run\audit.json
python tests/mine_lan_method/micro.py --godot $godot --out C:\Temp\mine-cpu
```

Доступны L0, L3, L3different, correction и physical. Без `--case` запускаются L0, L3 и correction с задержками из сценария по умолчанию. `--headless` подходит для проверки логики и меняет условия графического замера. Профили и копии исходного сейва создаются внутри каталога результата.

Релей сохраняет порядок датаграмм в каждом направлении. Отдельный эхо-зонд измеряет RTT через тот же релей. Драйвер нажимает игровое действие независимо от фокуса окна. Перемещение к стене выполняет тестовый драйвер. В correction он вносит расхождение и выгружает чанк. В physical он повторяет один запрос через кэш хоста и проверяет луч в стене и соседнем участке.

Сценарии запускают S3 с выключенным S4. Для будущего сравнения S4 потребуется добавить переключатель в запуск обоих процессов. Сводки содержат локальные интервалы каждого пира. `variant_bytes` не включает заголовки RPC и ENet. Полный объём UDP учитывается релеем отдельно.

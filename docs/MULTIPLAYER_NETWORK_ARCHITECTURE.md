# March22 — План перевода игры на сетевой кооператив (v2)

> **Статус:** проектный план, реализация не начата. Документ заменяет `docs/MULTIPLAYER_NETWORK_ARCHITECTURE.md` (v1).
> **Цель:** кооператив на 2–4 игрока (хост = игрок, позже dedicated), при этом одиночная игра остаётся рабочей и не меняет поведение.
> **Аудитория:** архитектор и младшие агенты. Каждая задача (`T-xx`, §14) самодостаточна: файлы, шаги, код, критерий готовности, тест.
> **Основано на коде:** `main.gd`, `player_controller.gd`, `world_manager.gd`, `enemy_base.gd`, `save_manager.gd`, `noise_bus.gd`, `base_stations_impl.gd`, `inventory_component.gd`, `inventory_slot_ui.gd` и др. Все ссылки на функции проверены по текущим исходникам.

---

## 0. Как пользоваться документом

### 0.1 Десять правил исполнителя

1. **Одна задача — один коммит.** После коммита проект запускается, а одиночная игра ведёт себя как раньше.
2. **Игровой код не знает про ENet.** Сеть доступна только через автолоад `Net` и модули `Net.raid`, `Net.players`, `Net.world`, и т.д.
3. **Режим проверяем только через `NetUtil`** (`is_offline()`, `is_client()`, `is_authority()`), никогда через `multiplayer.*` напрямую. Так работают headless-тесты без автолоада.
4. **В режиме OFFLINE поведение не меняется.** Любая новая ветка `if` обязана в offline идти по старому пути.
5. **RPC объявляются только в модулях сети** (фиксированные пути `/root/Net/...`). Сущности (враги, предметы, контейнеры) адресуются числом `net_id`, а не путём узла.
6. **Через RPC передаём только примитивы, `Array`, `Dictionary`, `PackedByteArray`, `Vector2/3`.** Нельзя `Object`, `Resource`, `ItemData`. Предметы сериализуем через `SaveManager.serialize_slot()`.
7. **Не добавлять `randf()` в код, результат которого должен совпасть на разных машинах** (копание, генерация). Использовать `RandomNumberGenerator` с явным seed.
8. **Каждое новое сообщение добавляется в каталог §6.3** и покрывается тестом.
9. **Тексты интерфейса — на русском**, через `GameDB.t("KEY", "фолбэк")`.
10. **Инварианты `AGENT.txt` не нарушать:** слои физики, запрет генерации чанков при чтении, бюджет Mobile (`active_radius = 2`, без теней на массовых лампах, `MultiMesh` для мелочи).

### 0.2 Приоритеты

| Метка | Смысл |
|---|---|
| **P0** | Нужно для первого играбельного кооператива (MVP) |
| **P1** | Нужно для комфортной игры |
| **P2** | Позже: dedicated, поздний вход в рейд, переподключение |

### 0.3 Глоссарий

| Термин | Значение |
|---|---|
| **Хост / authority** | Пир, владеющий общим состоянием мира (peer id = 1) |
| **Owner** | Пир, управляющий конкретным игроком |
| **Puppet** | Копия сущности на пире, которая не считает логику, а повторяет состояние с хоста |
| **Аватар** | Узел `PlayerController` в режиме `REMOTE` — чужой игрок на этом пире |
| **Барьер** | Точка синхронизации: никто не продолжает, пока все не сообщили о готовности |
| **Token** | Номер перехода между локациями; отсекает устаревшие сообщения |
| **net_id** | Целочисленный идентификатор сетевой сущности, выдаётся хостом |

---

## 1. Цели, границы, не-цели

**Входит в MVP (P0):**
- Хост создаёт сессию, до 3 друзей подключаются по IP; позже — поиск по LAN.
- Общая база, общий спуск в шахту и возврат через **единый интерфейс «Рейд»** (§7): ready-check, общая загрузка с барьером, голосование за возврат.
- Все видят аватары друг друга, анимации, фонари, переносимые предметы.
- Общий мир: копание, жидкости, руды, враги, лут, динамит, файеры.
- Общие станции базы, сундук, строительство, бур-лифт и апгрейды команды.
- Личный инвентарь, статы, костюм — у владельца; профиль хранится у хоста.

**Не входит:** миграция хоста, анти-чит против злонамеренных клиентов, relay/матчмейкинг, раздельные инстансы (часть команды на базе, часть в шахте), кроссплатформенный детерминизм «до бита».

---

## 2. Принятые архитектурные решения (ADR)

| № | Решение | Обоснование |
|---|---|---|
| ADR-1 | **Гибридный авторитет.** Мир, враги, общие объекты — у хоста. Движение игрока и личный инвентарь — у владельца (с проверкой хостом) | Кооператив PvE: не нужна client prediction для движения, а ощущение управления остаётся мгновенным |
| ADR-2 | Транспорт — `ENetMultiplayerPeer`, топология listen-server | Встроен в Godot, работает на Windows и Android; код сервера затем запускается без UI как dedicated |
| ADR-3 | Свои `@rpc` в фиксированных узлах + `net_id`. Без `MultiplayerSpawner/Synchronizer` | Сущности процедурные и динамические; нужны свои буферы интерполяции, каналы и контроль объёма |
| ADR-4 | Мир = seed + **снимки изменённых чанков** при загрузке + **живые операции копания** + **аудит хэшей**. Жидкости считает только хост | Репликация мешей невозможна; полный детерминизм между платформами не гарантирован — страхуемся аудитом |
| ADR-5 | ИИ врагов — только на хосте; на клиентах враги в режиме `puppet` | Единственный источник истины для боя и лута |
| ADR-6 | Вся команда всегда в **одной локации**. Переход — решение сессии с барьером | У хоста один загруженный мир; раздельные инстансы вне MVP |
| ADR-7 | Смерть: игрок становится наблюдателем до возврата отряда; Резонанс общий | Не ломает общую локацию; логика двойников (`PlayerZombie`) остаётся |
| ADR-8 | **Командное** (лифт, апгрейды базы, сундук, станки, Резонанс, постройки) — у хоста. **Личное** (инвентарь, XP, статы, костюм) — у владельца | Соответствует текущей структуре `SaveManager` |
| ADR-9 | Поздний вход: MVP — только пока команда на базе; P2 — в рейд через снимок | Сокращает риск на старте |
| ADR-10 | Одиночная игра = режим `OFFLINE` того же кода | Один путь кода, меньше регрессий |
| ADR-11 | Частоты: игроки 20 Гц, враги 15 Гц, props 10 Гц, жидкости 5 Гц, vitals 2 Гц; интерполяция с задержкой 100 мс | Баланс трафика и плавности для 2–4 игроков |
| ADR-12 | Один класс `PlayerController` с двумя режимами (`LOCAL`, `REMOTE`) | Враги и компоненты типизированы под `PlayerController` (`perception.target`, `attack.start`) |

---

## 3. Модель авторитета: кто чем владеет

| Данные | Владелец | Кто изменяет | Как попадает к остальным |
|---|---|---|---|
| Позиция, поворот, флаги игрока | Owner | Owner | `player_state` 20 Гц через хост, интерполяция |
| Инвентарь, хотбар, экипировка | Owner | Owner | Не реплицируется; видимое (инструмент в руке, рюкзак, колбы) — в флагах состояния |
| Костюм (O2, целостность, пробоины), еда/вода | Owner | Owner; урон от врагов — `receive_suit_hit` | `vitals` 2 Гц для панели отряда |
| XP и характеристики | Owner | Owner | Профиль уходит хосту при переходах |
| Террейн (плотность, материал) | Хост | Хост (канон), клиенты оптимистично применяют свои операции | Live-ops + снимки + аудит хэшей |
| Жидкости | Хост | Хост (клеточный автомат) | Диффы клеток 5 Гц |
| Враги, трупы, лут трупов | Хост | Хост | `enemy_snapshot`, события спавна/смерти |
| Предметы на полу, динамит, файеры | Хост | Хост (физика) | `prop_*` сообщения |
| Сундук, станки, лифт, постройки | Хост | Хост по запросам | Снимки `get_save_data()` + события |
| Прогрессия (уровни лифта, апгрейды) | Хост | Хост по запросам | `progression_state` при изменении |
| Резонанс, двойники, мёртвые спавны | Хост | Хост | Снимок уровня при загрузке |
| Погода Покрова | Хост | Хост | Состояние + события «Дыхания» |

**Правило урона по игроку.** Эффект применяется на машине владельца. Если причина принадлежит хосту (враг, динамит), хост отправляет владельцу **намерение** `receive_suit_hit(...)`; владелец сам кидает кубик пробоины и применяет урон. Если причина локальна у владельца (лава, падение, аномалия `AnomalyZone`, споры) — владелец применяет сам, хост не участвует.

---

## 4. Классические техники и как мы их применяем

| Техника | Применяем? | Как именно в March22 |
|---|---|---|
| Клиентская предикция + согласование (reconciliation) | Частично | Не для движения (owner-authoritative). Для копания — оптимистичное локальное применение операции с тем же seed. Для выстрелов — визуальный болт без урона |
| Интерполяция сущностей | Да | `SnapshotBuffer`, рендер на `now − 100 мс` для аватаров, врагов, props |
| Ограниченная экстраполяция | Да | До 150 мс при потере пакетов, затем замирание |
| Снимки + дельты | Да | Враги и игроки — снимки; мир — дельты (операции); жидкости — диффы |
| Interest management | P1 | Врага шлём пиру, только если он в пределах `AOI = 48 м` от аватара; в MVP — все враги в активных чанках |
| Lag compensation | Нет | Хост проверяет попадание по текущему состоянию; допуск на дистанцию. Для PvE достаточно |
| Надёжные и ненадёжные каналы | Да | Состояние — `unreliable_ordered`; события и операции — `reliable` (§6.1) |
| Идемпотентность и `request_id` | Да | Подбор, перенос в контейнер, постройка: повторный запрос не создаёт дубль |
| Барьерная синхронизация | Да | Общая загрузка в рейд (§7) |
| Синхронизация часов | Да | Ping/pong, смещение с EMA (§6.4) |
| Контрольные суммы / детект рассинхрона | Да | Аудит хэшей чанков (§9.3) |
| Валидация и rate limit на хосте | Да | Скорость, дистанция действия, частота выстрелов |
| Версионирование и handshake | Да | Версия протокола + хэш `data/*.json` (§6.2) |
| Снимок при позднем входе | P2 | `level_state` уже используется для загрузки рейда |
| Корректное отключение / переподключение | P1 / P2 | §7.7 |

---

## 5. Аудит текущего кода: что мешает сети

| Файл / место | Проблема | Решение | Задача |
|---|---|---|---|
| `main.gd`: `@onready var player`, `players[1]` | Один игрок, жёсткое имя узла | `PlayerSpawner` в `Net.players`, `Net.local_player` | T-02, T-30 |
| `main.gd`: `_enter_location_session` | Переход — локальное действие, сохраняет и выгружает сразу | Разбить на `request_transition` + `_run_transition` с барьером | T-05, T-24 |
| `main.gd`: `_on_player_died_in_mine`, `_finalize_mine_death` | Смерть и воскрешение локальны | Наблюдатель + `report_death` хосту | T-26 |
| `main.gd._process`: `world_manager.update_chunks_around([player.global_position])` | Хост загрузит чанки только вокруг себя | Передавать позиции **всех** игроков | T-41 |
| `player_controller.gd`: `get_first_node_in_group("player")` в `FogVisibility`, `DynamiteEntity`, `HotbarUI`, `ExplosionFX`, `PlayerZombie` | Вернёт случайного игрока | `NetUtil.local_player()` либо перебор всей группы | T-02 |
| `player_controller.gd`: `_unhandled_input`, `_input`, камера, `RenderingServer.global_shader_parameter_set("player_world_pos")` | Всё завязано на единственного игрока | Режим `REMOTE`: ввод, камера и глобалы выключены | T-30 |
| `player_controller.gd`: `world_manager.queue_brush`, `apply_brush`, `spawn_pickup`, `spawn_dynamite`, `take_damage` по группе `enemies` | Изменения мира напрямую | Через `Net.world`, `Net.combat`, `Net.props` | T-41, T-52 |
| `melee_attack_component.gd`, `cave_mite.gd._try_leap_bite`, `leap_attack_component.gd` | Бьют `target.survival` напрямую | `target.receive_suit_hit(...)` | T-03 |
| `world_manager.gd.apply_brush`: `randf()` | Результат зависит от генератора случайных чисел | `_brush_rng` с `op_seed` | T-40 |
| `world_manager.gd._apply_pending_deltas_for_chunk` | Применение дельт зависит от порядка генерации чанков | Клиенты не воспроизводят дельты; получают снимки чанков | T-40 |
| `world_manager.gd._step_liquids` | Автомат зависит от тайминга и порядка словаря | Только хост; клиенты принимают диффы | T-42 |
| `world_manager.gd._spawn_chunk_enemies`, `_despawn_chunk_enemies` | Спавн врагов на каждом пире | Только хост | T-50 |
| `enemy_base.gd`: ИИ, `randf()`, `has_los_to` через `intersect_ray` | ИИ на каждом пире | `is_puppet`, `net_id` | T-51 |
| `noise_bus.gd`: `emit_noise`, `_distribute` | Слышат только враги этого пира; на клиентах враги — puppet | Клиент пересылает шум хосту | T-53 |
| `fog_visibility.gd` | Один игрок, один источник тумана | Каждый клиент считает туман только для себя | T-02 |
| `sound_manager.gd` (`instance`, `listener_node`) | Синглтон | Оставить локальным; события звука — через сеть | T-55 |
| `save_manager.gd`: один `data` на игрока и мир | Смешаны личное и общее | Добавить `player_profiles`, версию формата, атомарную запись | T-70 |
| `inventory_slot_ui.gd._drop_data`: перенос в контейнер двумя шагами без атомарности | Дюп и потеря предметов по сети | Слой `InventoryOps` с двухфазным переносом | T-60 |
| `craft_recipes.gd.consume_item(inv, chest)` | Списывает у игрока и из сундука одновременно | `ResourcePayment` (§11.2) | T-61 |
| `base_stations_impl.gd`: станки считают `_process` | Нужен один счётчик | Станки считает хост; на клиентах — реплики | T-62 |
| `weather_manager.gd` | Случайные циклы погоды на каждом пире | Состояние ведёт хост | T-56 |

---

## 6. Целевая архитектура

### 6.1 Структура файлов

```text
scripts/networking/
  net_util.gd            # статические хелперы режима (безопасны без автолоада)
  network_manager.gd     # автолоад Net: сессия, peers, handshake, часы
  net_blob.gd            # передача крупных данных кусками (снимки уровня)
  net_raid.gd            # ready-check, барьер загрузки, голосование (§7)
  net_players.gd         # аватары, player_state, vitals, hits
  net_world.gd           # brush ops, снимки и аудит чанков, жидкости, шум
  net_enemies.gd         # net_id, spawn/despawn, снимки, fx-события
  net_combat.gd          # запросы melee / laser / flame / dynamite
  net_props.gd           # предметы на полу, динамит, файеры
  net_containers.gd      # контейнеры, станции, оплата ресурсов, лифт, постройки
  snapshot_buffer.gd     # интерполяция
  lan_discovery.gd       # UDP-поиск игр
scripts/ui/
  multiplayer_menu_ui.gd # «Играть с другом»: создать / подключиться / LAN
  raid_flow_ui.gd        # ready-check, общая загрузка, голосование, обратный отсчёт
  squad_panel_ui.gd      # панель отряда (имена, O2, целостность)
  spectator_ui.gd        # режим наблюдателя
tests/net/               # двухпроцессные проверки (§15)
```

В `project.godot` добавляется **один** автолоад:

```ini
[autoload]
GameDB="*uid://kadksvypitgb"
Net="*res://scripts/networking/network_manager.gd"
```

Модули создаются как дети `Net` в `_ready()` с **фиксированными именами**. Это гарантирует одинаковые пути `/root/Net/Raid`, `/root/Net/Players` и т.д. на всех пирах — условие работы `@rpc`.

### 6.2 Автолоад `Net` и `NetUtil`

```gdscript
# res://scripts/networking/net_util.gd
class_name NetUtil extends RefCounted
# Безопасный доступ к Net: работает и в headless-тестах без автолоада.

static func net() -> Node:
	var loop := Engine.get_main_loop()
	if loop is SceneTree and (loop as SceneTree).root != null:
		return (loop as SceneTree).root.get_node_or_null('Net')
	return null

static func is_offline() -> bool:
	var n := net()
	return n == null or int(n.get('mode')) == 0      # Mode.OFFLINE

static func is_client() -> bool:
	var n := net()
	return n != null and int(n.get('mode')) == 2     # Mode.CLIENT

static func is_authority() -> bool:                  # OFFLINE и HOST
	return not is_client()

static func local_player() -> Node3D:
	var n := net()
	if n != null:
		var lp: Variant = n.get('local_player')
		if lp != null and is_instance_valid(lp):
			return lp as Node3D
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null:
		return tree.get_first_node_in_group('player') as Node3D   # фолбэк для тестов
	return null

static func in_barrier() -> bool:                    # идёт переход: симуляцию враждебных систем замораживаем
	var n := net()
	if n == null:
		return false
	var raid: Variant = n.get('raid')
	return raid != null and int(raid.get('step')) != 0
```

```gdscript
# res://scripts/networking/network_manager.gd  (автолоад Net)
extends Node

enum Mode { OFFLINE, HOST, CLIENT }

const PROTOCOL_VERSION: int = 1
const DEFAULT_PORT: int = 24565
const MAX_PLAYERS: int = 4

signal session_started(mode: int)
signal session_ended(reason: String)
signal peer_joined(peer_id: int, info: Dictionary)
signal peer_left(peer_id: int)
signal join_failed(reason: String)

var mode: Mode = Mode.OFFLINE
var players: Dictionary = {}          # peer_id -> {uuid, name, alive, ready_for_raid, ping_ms}
var local_player: PlayerController = null
var local_uuid: String = ''
var local_name: String = 'Диггер'
var clock_offset: float = 0.0         # server_time = local_time + clock_offset

var raid: Node
var players_net: Node
var world: Node
var enemies: Node
var combat: Node
var props: Node
var containers: Node
var blob: Node


func _ready() -> void:
	raid = _add_module('Raid', 'res://scripts/networking/net_raid.gd')
	players_net = _add_module('Players', 'res://scripts/networking/net_players.gd')
	world = _add_module('World', 'res://scripts/networking/net_world.gd')
	enemies = _add_module('Enemies', 'res://scripts/networking/net_enemies.gd')
	combat = _add_module('Combat', 'res://scripts/networking/net_combat.gd')
	props = _add_module('Props', 'res://scripts/networking/net_props.gd')
	containers = _add_module('Containers', 'res://scripts/networking/net_containers.gd')
	blob = _add_module('Blob', 'res://scripts/networking/net_blob.gd')
	local_uuid = _load_or_create_uuid()


func _add_module(node_name: String, path: String) -> Node:
	var n: Node = (load(path) as GDScript).new()
	n.name = node_name                       # имя фиксировано: путь /root/Net/<имя> одинаков на всех пирах
	add_child(n)
	return n


func is_offline() -> bool: return mode == Mode.OFFLINE
func is_client() -> bool: return mode == Mode.CLIENT
func is_authority() -> bool: return mode != Mode.CLIENT
func my_id() -> int: return 1 if mode == Mode.OFFLINE else multiplayer.get_unique_id()
func server_time() -> float: return Time.get_ticks_msec() / 1000.0 + clock_offset


func host_game(port: int = DEFAULT_PORT) -> Error:
	var peer := ENetMultiplayerPeer.new()
	var err: Error = peer.create_server(port, MAX_PLAYERS - 1)
	if err != OK:
		return err
	multiplayer.multiplayer_peer = peer
	mode = Mode.HOST
	_connect_signals()
	_register_peer(1, _hello_info())
	session_started.emit(mode)
	return OK


func join_game(address: String, port: int = DEFAULT_PORT) -> Error:
	var peer := ENetMultiplayerPeer.new()
	var err: Error = peer.create_client(address, port)
	if err != OK:
		return err
	multiplayer.multiplayer_peer = peer
	mode = Mode.CLIENT
	_connect_signals()
	return OK


func leave_session(reason: String = '') -> void:
	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.close()
		multiplayer.multiplayer_peer = null
	mode = Mode.OFFLINE
	players.clear()
	session_ended.emit(reason)


func _connect_signals() -> void:
	if not multiplayer.peer_connected.is_connected(_on_peer_connected):
		multiplayer.peer_connected.connect(_on_peer_connected)
		multiplayer.peer_disconnected.connect(_on_peer_disconnected)
		multiplayer.connected_to_server.connect(_on_connected_to_server)
		multiplayer.connection_failed.connect(_on_connection_failed)
		multiplayer.server_disconnected.connect(_on_server_disconnected)
```

**Handshake.** Клиент сразу после подключения шлёт `hello`. Хост отклоняет несовпадение версии протокола или хэша данных (генерация мира читает `GameDB`, поэтому расхождение `data/*.json` ломает мир).

```gdscript
static func compute_data_hash() -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	for f in ['player_rpg', 'items', 'ores', 'weapons_tools', 'enemies', 'levels',
			'recipes', 'noise', 'dread', 'surface']:
		var path := 'res://data/%s.json' % f
		if FileAccess.file_exists(path):
			ctx.update(FileAccess.get_file_as_bytes(path))
	return ctx.finish().hex_encode()          # localization.json не входит: он косметический


func _hello_info() -> Dictionary:
	return {
		'protocol': PROTOCOL_VERSION,
		'game_version': str(ProjectSettings.get_setting('application/config/version', '0')),
		'data_hash': compute_data_hash(),
		'uuid': local_uuid,
		'name': local_name,
	}


func _on_connected_to_server() -> void:
	_rpc_hello.rpc_id(1, _hello_info())


@rpc('any_peer', 'call_remote', 'reliable')
func _rpc_hello(info: Dictionary) -> void:
	if not multiplayer.is_server():
		return
	var id: int = multiplayer.get_remote_sender_id()
	var err: String = _validate_hello(info)
	if err != '':
		_rpc_join_rejected.rpc_id(id, err)
		multiplayer.multiplayer_peer.disconnect_peer(id)     # graceful: сообщение успеет дойти
		return
	_register_peer(id, info)
	_rpc_welcome.rpc_id(id, id, players)                     # клиент узнаёт свой id и список игроков
	_rpc_peer_joined.rpc(id, info)                           # остальным: новый игрок


func _validate_hello(info: Dictionary) -> String:
	if int(info.get('protocol', -1)) != PROTOCOL_VERSION:
		return 'Разные версии протокола. Обновите игру.'
	if str(info.get('data_hash', '')) != compute_data_hash():
		return 'Файлы данных (data/*.json) отличаются от хоста.'
	if players.size() >= MAX_PLAYERS:
		return 'Сессия заполнена.'
	if not raid.can_join_now():                              # MVP: вход только пока команда на базе
		return 'Рейд уже идёт. Дождитесь возвращения на базу.'
	return ''
```

### 6.3 Каталог сообщений

Каналы: **0** — управление (reliable), **1** — состояние (`unreliable_ordered`), **2** — операции мира (reliable, упорядоченные), **3** — крупные блоки. Номер 0 зарезервирован под системные сообщения Godot, поэтому свои высокочастотные потоки идут по каналам 1–3.

| Сообщение | Направление | Канал / надёжность | Содержимое |
|---|---|---|---|
| `hello` / `welcome` / `join_rejected` | C→H / H→C | 0 reliable | версия, хэш данных, uuid, имя / id и список игроков / причина |
| `peer_joined` / `peer_left` | H→все | 0 reliable | peer_id, info |
| `ping` / `pong` | C↔H | 1 unreliable | клиентское время, серверное время |
| `propose_transition` | C→H | 0 reliable | kind, loc, level |
| `ready_state` | H→все | 0 reliable | предложение, словарь готовности, шаг |
| `set_ready` / `cancel_proposal` | C→H | 0 reliable | token, bool |
| `begin_loading` | H→все | 0 reliable | token, loc, level |
| `blob_*` | H→C | 3 reliable | тип, token, номер куска, байты |
| `load_progress` / `load_done` / `load_failed` | C→H | 0 reliable | token, stage, pct / причина |
| `load_state` | H→все | 0 reliable | token, прогресс всех (5 Гц) |
| `commit_transition` | H→все | 0 reliable | token, точки спавна, серверное время |
| `player_state` | C→H→другие | 1 unreliable_ordered | поза, флаги, инструмент, id предмета |
| `vitals` | C→H→все | 0 reliable (2 Гц) | O2 %, целостность %, жив |
| `suit_hit` | H→owner | 0 reliable | урон, шанс пробоины, отталкивание, тексты |
| `report_death` | C→H | 0 reliable | уровень, позиция, слоты лута |
| `brush_ops` | C→H→другие / H→все | 2 reliable | массив `{pos, r, strength, mode, flags, op_seed}` |
| `chunk_audit` / `request_chunk` / `chunk_snapshot` | H→C / C→H / H→C | 0 / 0 / 3 | `[x,z,hash]` / координата / сжатые байты |
| `liquid_diff` | H→все | 1 reliable-ordered | `PackedInt32Array` троек |
| `noise` | C→H | 0 reliable | pos, noise_id, mult |
| `enemy_spawn` / `enemy_snapshot` / `enemy_fx` / `enemy_died` | H→все | 0 / 1 / 0 / 0 | см. §10 |
| `req_melee` / `req_laser` / `flame_state` / `req_throw` | C→H | 0 reliable | см. §10.3 |
| `prop_spawn` / `prop_state` / `prop_settled` / `prop_remove` | H→все | 0 / 1 / 0 / 0 | см. §10.4 |
| `req_pickup` / `ack_pickup` | C→H / H→C | 0 reliable | net_id, request_id / итог и слот |
| `container_open` / `container_state` / `container_op` / `container_ack` | C↔H | 0 reliable | см. §11 |
| `station_action` | C→H | 0 reliable | station_id, action, args |
| `req_build` / `build_spawned` | C→H / H→все | 0 reliable | чертёж и позиция / запись |
| `progression_state` | H→все | 0 reliable | словарь `ProgressionManager.get_save_data()` |

### 6.4 Синхронизация часов

```gdscript
# в Net: клиент раз в 2 с измеряет смещение часов
func _tick_clock() -> void:
	if is_client():
		_rpc_ping.rpc_id(1, Time.get_ticks_msec() / 1000.0)

@rpc('any_peer', 'call_remote', 'unreliable', 1)
func _rpc_ping(client_t: float) -> void:
	if multiplayer.is_server():
		_rpc_pong.rpc_id(multiplayer.get_remote_sender_id(), client_t, Time.get_ticks_msec() / 1000.0)

@rpc('authority', 'call_remote', 'unreliable', 1)
func _rpc_pong(client_t: float, server_t: float) -> void:
	var now: float = Time.get_ticks_msec() / 1000.0
	var rtt: float = now - client_t
	var offset: float = server_t + rtt * 0.5 - now
	clock_offset = offset if absf(clock_offset) < 0.0001 else lerpf(clock_offset, offset, 0.2)
```

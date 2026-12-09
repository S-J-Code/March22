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
| `begin_loading` | H→все | 0 reliable | token, loc, level, seed, snapshot_version, location_snapshot (T-25) |
| `blob_*` | H→C | 3 reliable | тип, token, номер куска, байты |
| `load_progress` / `load_done` / `load_failed` | C→H | 0 reliable | token, stage, pct / причина |
| `load_state` | H→все | 0 reliable | token, прогресс всех (5 Гц) |
| `commit_transition` | H→все | 0 reliable | token, точки спавна, серверное время |
| `player_state` | C→H→другие | 1 unreliable_ordered | поза, флаги, инструмент, id предмета |
| `vitals` | C→H→все | 0 reliable (2 Гц) | O2 %, целостность %, жив |
| `suit_hit` | H→owner | 0 reliable | урон, шанс пробоины, отталкивание, тексты |
| `report_death` / `player_death_confirmed` / `death_owner_committed` | C→H / H→все / H→owner | 0 reliable | location, level, position, serialized owner inventory / peer_id, location, level, position / peer_id |
| `req_brush` / `brush_commit` / `brush_reject` | C→H / H→все / H→owner | 2 reliable | `request_id + {kind, pos, radius, strength, duration, tool costs/options}` / `op_id, op_seed, chunk_versions, итоговые ресурсы и drops` / причина; повторный request_id получает прежний результат |
| `chunk_audit` / `request_chunk` / `chunk_snapshot` | H→C / C→H / H→C | 0 / 0 / 3 | `[x,z,hash]` / координата / сжатые байты |
| `liquid_diff` | H→все | 1 reliable-ordered | `PackedInt32Array` троек |
| `noise` | C→H | 0 reliable | pos, noise_id, mult |
| `enemy_spawn` / `enemy_despawn` / `req_enemy_snapshot` / `enemy_snapshot` | H→все / H→все / C→H / H→C | 0 reliable | `net_id`, whitelist type, `spawn_key`, position/yaw / `net_id + reason` / active enemy records (T-50 bootstrap) |
| `enemy_states` | H→все | 1 `unreliable_ordered` | sequence + `net_id`, position, velocity, visual yaw, state, attack windup (10–15 Гц, T-51) |
| `req_enemy_combat` / `enemy_combat_result` | C→H / H→owner | 0 reliable | request_id, тип атаки, направление/aim position; только намерение, host ACK/reject |
| `enemy_died` / `enemy_kill_xp` | H→все / H→owner | 0 reliable | net_id, type, spawn_key, position, yaw, dismembered / enemy_id и XP |
| `prop_spawn` / `prop_state` / `prop_settled` / `prop_remove` | H→все | 0 / 1 / 0 / 0 | см. §10.4 |
| `req_pickup` / `ack_pickup` | C→H / H→C | 0 reliable | net_id, request_id / итог и слот |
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


---

## 7. Общий рейд и переходы между локациями

### 7.1 Состояния перехода

Переход управляется только хостом. NetRaid хранит step, token, proposal, ready_by_peer, load_by_peer, target_location и target_level.

| Step | Смысл |
|---|---|
| IDLE | Команда в общей локации, переходы доступны |
| PROPOSED | Хост предложил переход, ожидается ready от всех |
| LOADING | Все готовы, сцена и состояние загружаются |
| COMMITTING | Все клиенты сообщили load_done, ожидается общий commit |
| ABORTING | Ошибка/таймаут, отмена или восстановление |

### 7.2 Ready-check

- Переход инициируется UI запросом; хост проверяет текущую локацию, допустимость действия и target.
- Хост создаёт новый token, выставляет себя ready и рассылает ready_state.
- Каждый клиент отправляет set_ready(token, bool). Устаревший token игнорируется.
- Запуск только при готовности всех участников; опция «начать без игрока» в MVP отсутствует.
- При disconnect хост обновляет список участников и пересчитывает барьер.

### 7.3 Загрузка и commit

1. Хост сохраняет checkpoint текущей локации и общий snapshot.
2. Рассылает begin_loading(token, location, level, seed, snapshot_version, location_snapshot). Для T-25 snapshot включает seed и сохранённое состояние целевой шахты (world_deltas, level_flares, level_entities) или Покрова (explored, beacons, corpses, resonance); клиент проверяет версию/локацию/уровень и применяет данные до создания мира.
3. Все участники загружают сцену и применяют состояние; симуляция мира на время барьера заморожена.
4. Клиенты отправляют load_done только после готовности WorldManager, PlayerSpawner и обязательных компонентов. Ошибка отправляется как load_failed.
5. Хост ждёт всех ожидаемых peers, затем рассылает commit_transition с точками спавна и server_time.
6. После commit снимается блокировка, включаются симуляция, таймеры и музыка.

Не считать scene_changed подтверждением готовности игрового мира: readiness определяется явным методом Main.is_location_ready().

### 7.4 Возврат и смерть

- Возврат к базе запускается через голосование; в MVP требуется согласие всех активных игроков.
- Умерший игрок остаётся наблюдателем и не блокирует переход.
- Условия автоматического возврата и общие штрафы рассчитываются один раз на хосте.
- Результаты и профили рассылаются после авторитетного расчёта.

### 7.5 Отказ, таймауты и отключение

- У каждой фазы есть таймаут. Нельзя бесконечно держать мир замороженным.
- При load_failed хост отменяет переход, показывает причину и восстанавливает предыдущую локацию из checkpoint.
- Если клиент пропал во время загрузки, хост удаляет его из барьера и продолжает только при готовности остальных.
- Token и phase входят в сообщения, чтобы поздний ответ не завершил новый переход.
- Выход клиента удаляет его аватар и готовность; профиль сохраняется по UUID.
- Выход хоста завершает сессию всем. Host migration не входит в MVP.
- Reconnect — P2: handshake по UUID, проверка тайм-окна, выдача актуального snapshot.

---

## 8. Спавн игроков и PlayerController

### 8.1 PlayerSpawner

Net.players создаёт игроков из сцены PlayerController:
- peer 1 — хост и его LOCAL игрок;
- каждому клиенту создаётся LOCAL аватар и REMOTE аватары остальных;
- имена узлов уникальны: Player_<peer_id>, без жёсткого имени Player;
- Net.local_player — ссылка только на локального игрока;
- Net.players[peer_id] хранит сетевую запись, а не только Node.

### 8.2 Режимы

PlayerController вводит ControlMode { LOCAL, REMOTE, SPECTATOR }.

- LOCAL: input, камера, HUD, локальные звуки и управление инвентарём.
- REMOTE: input/HUD/камера отключены; принимает snapshots, обновляет анимации, визуальный предмет и фонарь.
- SPECTATOR: разрешено управление камерой наблюдения, но не взаимодействие с миром и не обычный targeting.

Режим устанавливается при создании, а не вычисляется каждый кадр через multiplayer API.

### 8.3 Состояние игрока

Snapshot содержит peer_id, sequence, server_time, позицию, поворот, velocity (опционально), grounded, animation state, короткие флаги, held_item_id/visual key и spectator state. Не передавать Object, Resource, дерево компонентов или весь инвентарь каждый кадр.

20 Гц — целевая частота после профилирования; для MVP можно начать с 10–15 Гц.

### 8.4 Движение и валидация

В ADR-1 движение owner-authoritative: владелец отправляет состояние, хост ретранслирует. Это не полноценная авторитетная симуляция, поэтому хост ограничивает скорость, ускорение, телепортацию и частоту сообщений. Клиент не может через player snapshot менять HP, ресурсы, инвентарь, мир или выдавать лут. Если проверка движения окажется ненадёжной, ADR-1 пересматривается в пользу host-authoritative movement.

### 8.5 Камера, туман, shader и звук

- Камера и UI включены только у LOCAL игрока.
- Глобальные shader-параметры, завязанные на player_world_pos, задаёт локальный игрок.
- Туман видимости — локальный визуальный слой от local_player; игровое состояние тумана отдельно авторитетно.
- SoundManager и listener остаются локальными; сеть передаёт тип и позицию звука.
- get_first_node_in_group("player") заменить явной ссылкой либо функцией выбора локального/ближайшего игрока по смыслу. Универсальный «первый игрок» не использовать для AI.

---

## 9. Синхронизация мира и чанков

### 9.1 Генерация

Seed и версия генератора фиксируются в WorldSessionData. Хост создаёт канонический мир. Клиент генерирует базовый чанк только при совпадении seed, версии генератора и данных; иначе получает snapshot. Одинаковый seed сам по себе не гарантирует совпадение RNG, порядка вызовов или платформенных результатов.

### 9.2 Копание

Каждая операция получает op_id хоста, peer_id, request_id, параметры brush, seed и chunk_version.

1. Клиент отправляет req_brush.
2. Хост проверяет расстояние, инструмент, расход/заряд, частоту и область.
3. Хост применяет brush, определяет ресурсы и drops.
4. Хост рассылает brush_commit с op_id, chunk_version, параметрами и drops.
5. Клиент применяет подтверждённую операцию; при reject/correction запрашивает актуальный snapshot.
6. Повторный request_id возвращает прежний результат, не выполняя операцию второй раз.

Клиентское действие не рассылается другим клиентам до подтверждения хоста.

### 9.3 Снимки чанков и аудит

Snapshot содержит координаты, seed/версию генератора, chunk_version, сжатые данные плотности/материала/дельт/жидкостей и checksum. Крупные блоки передаются через NetBlob с лимитом размера и памяти.

- Клиент запрашивает snapshot при входе в область или отсутствии актуальной версии.
- Хост отправляет snapshot с номером версии; клиент применяет только актуальные token/version.
- Audit выполняется после генерации/загрузки и периодически, не каждый кадр.
- При mismatch клиент сообщает координату и hash; хост отправляет snapshot, затем выполняется повторная проверка.
- Хэшировать стабильные сериализованные данные, не mesh/physics RID или внутренний порядок Dictionary.

### 9.4 Жидкости и шум

- Simulation step жидкостей и порядок клеток принадлежат хосту.
- Клиенты не запускают клеточный автомат, а применяют компактные диффы с sequence/version.
- При пропуске sequence клиент запрашивает snapshot жидкости чанка.
- Шум от действий клиента отправляется хосту; только хост решает, какие враги его услышат.
- Освещение, туман, постобработка и локальные звуковые слои остаются клиентскими, если не влияют на AI, обнаружение, лут или прогрессию.

---

## 10. Враги, бой и физические предметы

### 10.1 Net ID и жизненный цикл

Хост выдаёт врагам и props уникальный net_id в пределах сессии. ID не переиспользуется до конца сессии. Spawn содержит whitelist тип, ID, позицию, поворот и необходимые параметры. Despawn содержит ID и причину. Для late join/reconnect нужен snapshot актуальных сущностей. NodePath не является сетевым ID.

В T-50 процедурный spawn врагов из чанков выполняется только на хосте. Клиенты создают реплики по reliable `enemy_spawn`, удаляют их по `enemy_despawn` и после commit перехода в шахту запрашивают актуальный снимок, чтобы не потерять спавны, отправленные во время собственной загрузки. Снимок T-50 содержит живых процедурных врагов; состояние движения/ИИ, смерть и loot/corpse state относятся к T-51/T-52.

### 10.2 Enemy puppet

На хосте враг выполняет AI, perception, physics, cooldown, pathfinding и расчёт урона. На клиентах AI/attack decisions/spawn выключены, принимаются snapshots 10–15 Гц и движение интерполируется. Атаки проигрывают FX, но не применяют урон. Локальные collision shapes не должны запускать вторичный урон или толкать игроков. Клиент ждёт enemy_died, не определяет смерть по локальному HP.

В T-51 клиентские реплики создаются по lifecycle T-50 и переводятся в puppet-режим: отключаются компоненты ИИ/атаки/слуха, collision shapes и локальное получение урона. Кадровая анимация вида врага остаётся включённой; виды, у которых часть анимации выполняется в `_physics_process`, обязаны иметь отдельную puppet-ветку без state machine. Хост раз в ~0.083 с рассылает `enemy_states` с монотонным sequence, позицией, velocity, yaw визуальной модели, state, признаком замаха и текущими `health/max_health`. Клиент отбрасывает устаревшие sequence и интерполирует позиции с задержкой 100 мс; экстраполяция ограничена 150 мс. Смерть и появление трупа не определяются по локальному HP и остаются отдельным событием T-52.

Если текущая сцена врага не позволяет безопасно выключить AI и физику, сначала выделить сетевую модель состояния и визуальную реплику, а не добавлять множество условных веток в AI.

### 10.3 Бой

Клиент отправляет намерение: тип атаки, направление/позицию, target net_id, request_id и допустимые параметры. Хост проверяет оружие, cooldown, ammo/energy, дальность, угол и LOS, сам вычисляет попадание и damage, меняет HP и выдаёт drops/XP один раз. Клиент не сообщает итоговый урон, мощность взрыва или радиус поражения.

### 10.4 Props и pickup

Хост создаёт и симулирует предметы на полу, динамит и файеры. Клиенты получают spawn и snapshots; локальная физика не определяет итоговое положение.

Pickup — req_pickup(net_id, request_id). Хост проверяет дистанцию, свободный слот, stack rules и доступность предмета, резервирует его, подтверждает результат и удаляет prop. Динамит: клиент сообщает бросок, хост проверяет параметры и рассчитывает траекторию/взрыв. Damage и копание выполняет хост. Световые эффекты локально отображаются на всех клиентах.

### 10.5 Идемпотентность

Каждый запрос имеет request_id в пределах peer и операции. Хост хранит ограниченный кэш результатов и при повторе отправляет прежний ACK. Повтор не должен создавать предметы, списания или события второй раз.

---

## 11. Контейнеры, станки, строительство и экономика

### 11.1 Контейнеры

Хост хранит канонические слоты общего сундука. Клиент получает snapshot и отправляет container_op с container_id, request_id, типом операции, слотами и ожидаемой revision. Хост проверяет revision и атомарно выполняет move/split/merge. При устаревшей revision возвращает актуальный state и отказ. Операция либо полностью выполняется, либо не меняет ничего.

Текущий первый вертикальный срез T-23: RPC `chest_slot_move` передаёт только индексы `from`, `to` и ожидаемую `revision`. Хост проверяет revision и 24-slot границы, читает предметы из собственной модели, затем выполняет host-side merge или swap и возвращает snapshot/ACK. Полный snapshot от клиента отвергается, а повторный/устаревший request_id не исполняется. UI пока не должен отправлять этот тип для личного инвентаря, сортировщиков или других контейнеров: для Deposit/Withdraw требуется host-side inventory mirror и отдельная валидация источника.

### 11.2 Крафт и оплата

Ввести ResourcePayment/InventoryOps:
1. собрать стоимость рецепта;
2. проверить личные и командные ресурсы;
3. зафиксировать источники и revision;
4. атомарно списать;
5. создать результат только после успешного списания;
6. при ошибке не оставлять частичное списание.

Клиент отправляет craft_request/action; хост выбирает рецепт из whitelist, рассчитывает стоимость и выдаёт результат. Не доверять клиенту ингредиентам, стоимости, предмету результата или XP.

### 11.3 Станции и строительство

Станки, лифт, командные апгрейды и стройка — host-authoritative. Хост проверяет доступность станции, дистанцию, состояние локации, ресурсы и размещение, затем рассылает новую revision/state. Клиентский UI — только отображение канонического состояния; локальные производственные таймеры не запускаются. Станциям присваиваются стабильные ID.

### 11.4 Личный инвентарь

Личный инвентарь остаётся у владельца, но действия, затрагивающие общий мир (крафт, drop, pickup, строительство), подтверждаются хостом. Для полной защиты от читов понадобится серверная модель личного инвентаря; это вне MVP.

---

## 12. Сохранения и профили

### 12.1 Разделение

- WorldSave: seed, версия генератора, изменения чанков, жидкости, базы/станции/постройки, командная прогрессия, состояние рейда.
- PlayerProfile: UUID, имя, XP, характеристики, личный инвентарь, экипировка, костюм и настройки.
- SessionState: peer_id → UUID, локация, ready/alive/spectator и временные ID.

peer_id — временный сетевой идентификатор. Ключ профиля — UUID, созданный локально и хранимый хостом.

### 12.2 Сохранение и восстановление

Хост — единственный автор общего мира и профилей. Клиент отправляет профильные изменения в предусмотренных точках, хост проверяет поля. Не записывать каждую сетевую позицию на диск; checkpoints — при переходе, завершении рейда, выходе игрока и штатном завершении.

Формат содержит save_version, миграции старых singleplayer saves обязательны. Использовать атомарную запись: временный файл, flush/close, rename/replace и backup последнего валидного save. В MVP гостевой профиль хранится только у хоста; экспорт между хостами не реализуется.

---

## 13. Безопасность, производительность и диагностика

### 13.1 Доверительная модель

MVP рассчитан на друзей, а не злонамеренных клиентов, но все RPC запросы:
- используют get_remote_sender_id() и проверяют право действия;
- проверяют диапазоны чисел, размер Array/Dictionary и длины строк;
- используют whitelist типов сущностей, предметов, рецептов и действий;
- имеют rate limit на peer и тип сообщения;
- валидируют net_id, request_id, token и sequence;
- не принимают client→client сообщения для авторитетных игровых действий.

Клиент не передаёт финальный damage, loot, стоимость, уровень апгрейда, позицию врага или решение о смерти.

### 13.2 Трафик и производительность

Частоты из ADR-11 — ориентиры, не жёсткие требования. Сначала измерить packet size и число объектов на типичном рейде. Snapshots объединять в batch, не отправлять неизменившиеся поля, ограничивать blobs, использовать interest management после профилирования. Сохранять текущий mobile rendering budget.

### 13.3 Диагностика

Debug overlay в dev build показывает режим, peer ID, peers, RTT, таймауты/потери, входящий/исходящий трафик, число snapshots/entities, raid step/token, ошибки handshake/chunk audit и revisions мира/контейнеров. Сетевые логи категоризированы и ограничены по частоте.

### 13.4 Сетевые сбои

Потеря snapshot не ломает мир: клиент показывает последнее состояние ограниченное время и запрашивает resync. Reliable операции, от которых зависит игровой процесс, имеют ACK/timeout. Очереди pending blobs/requests/history ограничены. После reconnect клиент не продолжает RPC со старым token/sequence.

---

## 14. План реализации и задачи

**Не начинать с копания, врагов, рейда или сетевого UI.** Сначала создать стабильный цикл: host → connect → peer registry → disconnect, без изменения singleplayer.

### Фаза A — фундамент (P0)

| ID | Задача | Изменения | Критерий готовности |
|---|---|---|---|
| T-01 | Baseline и регрессия | smoke checklist singleplayer | До/после сети старт, база, рейд, бой, save/load работают одинаково |
| T-02 | NetUtil и режимы | net_util.gd, OFFLINE/HOST/CLIENT | Без Net автолоада singleplayer и тесты работают |
| T-04 | Сетевой lifecycle | network_manager.gd, host/join/leave, peer signals | Два процесса создают и завершают сессию |
| T-05 | Handshake | protocol/game/data hash, hello/welcome/reject | Несовместимый клиент отклонён с понятной причиной |
| T-06 | Минимальное меню | host/join, IP, порт, статус/ошибка | Подключение из UI без gameplay sync |
| T-07 | PlayerSpawner и registry | local/remote spawn, уникальные имена | Host видит peers; disconnect чисто удаляет |
| T-08 | Режимы PlayerController | LOCAL/REMOTE, камера/input/HUD | Два игрока в сцене, управление только локальным |
| T-09 | Репликация позы | snapshots, sequence, interpolation | Второй игрок виден и движется плавно |
| T-10 | Визуальное состояние | фонарь, предмет в руке, animation flags | Другие игроки видят основные визуальные состояния |

### Фаза B — общая локация (P0)

| ID | Задача | Изменения | Критерий готовности |
|---|---|---|---|
| T-20 | Разделить локальную загрузку и session transition | Main, единый API перехода | Offline переходы не меняются |
| T-21 | Snapshot базы | world/base state | Клиент появляется с совпадающими станциями/сундуком |
| T-22 | Командные объекты | host authority для лифта/станков/upgrades | Действие видно всем |
| T-23 | Контейнерные транзакции | InventoryOps, revision, ACK | Нет дюпа/потери при конкурирующих операциях |
| T-24 | Raid ready-check и barrier | token, ready, loading, commit, rollback | Все переходят вместе; timeout не зависает |
| T-25 | Snapshot локации | seed, world state, initial entities; host snapshot применяется клиентом до загрузки | После загрузки общий мир |
| T-26 | Смерть/наблюдатель | host подтверждает смерть; игрок наблюдает у тела-зомби до возвращения отряда на базу | Смерть одного не ломает сессию; кнопки локального respawn/menu заблокированы в сетевом режиме |

#### Статус T-25 на 2026-12-09

Реализация initial location snapshot находится в commit `cb89e89775210a7eb4f42cf8c3a655eb42c193b2` (`Implement T-25 authoritative location snapshots`, protocol 2 → 3). Клиент проверяет snapshot и применяет сохранённое состояние целевой локации до загрузки сцены.

**Граница приёмки T-25:** задача отвечает за начальное состояние локации при session transition (seed, сохранённые изменения мира и сущности, включённые в snapshot). Она не реализует непрерывную репликацию текущего мира после загрузки. Отсутствие live-sync врагов, боевых действий, динамических props и подтверждённого сетевого pickup не считать дефектом T-25: это предусмотрено T-50/T-51/T-52/T-54.

**Наблюдения теста, отложенные до соответствующих задач:**
- враги и их жизненный цикл на разных peers → T-50/T-51;
- авторитетный урон, смерть и loot врагов → T-52;
- появление/движение/удаление предметов на полу и взаимоисключающий pickup → T-54.

T-25 не объявляется полностью принятым только на основании реализации. Перед переходом к T-26 следует проверить именно сценарий initial snapshot: host сохраняет локацию и инициирует переход; client применяет переданный snapshot до загрузки; ранее сохранённые изменения мира и сущности, которые входят в snapshot, совпадают на обоих peers. Live gameplay после загрузки в этот тест не входит. Если обнаружится несоответствие именно initial snapshot, исправить его отдельным T-25 follow-up, не внедряя задачи фазы C раньше плана.

#### T-26 — наблюдатель у тела (реализация)

Сетевой игрок сообщает о смерти хосту через reliable RPC вместе с сериализованным исходным состоянием личного инвентаря (обычные слоты, без `Resource`/`ItemData`). Клиент не рассчитывает и не передаёт готовый лут. Хост проверяет peer, конечность координат, соответствие location/level авторитетной локации, форму снимка инвентаря и whitelist предметов; повторный отчёт до возврата на базу игнорируется. Хост сам выполняет случайные броски, собирает лут `PlayerZombie`, создаёт общий труп/двойника, фиксирует Резонанс и предметы, выпавшие из рук. Только после успешной записи этих последствий хост рассылает `player_death_confirmed` и отправляет владельцу `death_owner_committed`; владелец очищает личный инвентарь и получает аварийный набор, оставаясь наблюдателем. На подтверждённом командном commit перехода на базу экран наблюдателя закрывается, персонажи восстанавливаются. При отмене перехода погибший остаётся наблюдателем. Offline death flow оставлен прежним. Камера на других игроков/free spectator view не входит в T-26. Изменение RPC-контракта `report_death` требует protocol 4; клиенты с protocol 3 отклоняются handshake.

### Фаза C — мир и PvE (P0)

| ID | Задача | Изменения | Критерий готовности |
|---|---|---|---|
| T-40 | Seed и brush RNG | WorldManager, op_seed, chunk version | Операция воспроизводима; offline unchanged |
| T-41 | Host-authoritative копание | request, validation, commit/correction | Клиент не выдаёт ресурсы сам |
| T-42 | Жидкости на хосте | host simulation, client diff | Нет заметного рассинхрона после 5 минут |
| T-43 | Snapshot и chunk audit | serialization, checksum, resync | Mismatch исправляется |
| T-50 | Host spawn/despawn врагов | net_id, lifecycle | Враги совпадают у всех |
| T-51 | Enemy puppet | AI/урон выключены на клиентах | Нет двойных атак, движение плавное |
| T-52 | Host combat | melee/laser/flame/dynamite requests | Урон и лут начисляются один раз |
| T-53 | Network NoiseBus | шум клиента отправляется хосту | Враг реагирует на всех |
| T-54 | Props и pickup | host physics, pickup ACK | Один предмет подбирает только один игрок |
| T-55 | Звук и FX | сетевые события, локальный listener | FX видны, listener локальный |
| T-56 | Погода и события уровня | host state, snapshots | Состояние совпадает |

#### T-40 — seed и brush RNG (реализация)

`WorldManager.queue_brush()` и `apply_brush()` принимают явный `op_seed`; seeded-операция использует отдельный `RandomNumberGenerator`, а `apply_brush()` возвращает seed и версии изменённых чанков. `ChunkData.chunk_version` увеличивается один раз на операцию для каждого затронутого чанка, включая соседние чанки на границах. Seed сохраняется в `world_deltas` и применяется при повторном проигрывании дельты. Для `op_seed = -1` используется прежний глобальный `randf()` и прежнее слияние offline-дельт. Назначение host operation ID, сетевой запрос/commit и авторитетная проверка кисти остаются в T-41.

#### T-41 — host-authoritative копание (реализация)

Клиент отправляет `req_brush` для бура, кирки или сброса шлака; до ответа хоста он не меняет общий террейн, не расходует личные ресурсы и не получает добычу. Net назначает request sequence на владельца, хост выдаёт монотонный `op_id`, строит `op_seed` через T-40 и применяет операцию один раз. Хост проверяет peer/handshake, локацию и barrier, живое состояние аватара, экипированный тип инструмента, дистанцию и активную область, радиус/силу/длительность/стоимость, частоту и whitelist материалов кирки. `brush_commit` передаёт параметры воспроизведения, seed, версии изменённых чанков, добычу и рассчитанные host drops; клиенты применяют commit только после получения. При отказе неподтверждённая операция не меняет клиентский мир. Результат по `request_id` кэшируется ограниченно; повтор возвращает прежний commit/reject без повторного копания. Кэши применённых `op_id` и незавершённые локальные запросы очищаются при завершении/старте сессии, поскольку счётчики Net начинаются заново.

Личный инвентарь остаётся owner-authoritative по ADR-1: хост валидирует форму и верхние границы объявленных расходов, но не может проверить фактический остаток приватной батареи/контейнера без будущей inventory mirror. Владелец списывает батарею/прочность/шлаковый ресурс, а также выносливость для сетевого удара киркой, и получает добычу только после host commit. Дропы руды кирки формирует хост; их физическая реплика пока локально создаётся из commit и будет переведена на общий lifecycle props в T-54. Несовпадение `chunk_version` диагностируется; chunk snapshot correction входит в T-43.

В `main.gd` загрузка чанков теперь фокусируется на локальном игроке и известных удалённых аватарах, чтобы хост держал область каждого участника. OFFLINE сохраняет прежний прямой путь `queue_brush/apply_brush` без сетевых запросов.

**Ручная проверка T-41:** два процесса в одной шахте; клиент бурит породу и руду, затем киркой и сбрасывает шлак; обе машины видят одинаковые изменения террейна, а добыча/личные списания появляются у владельца только после commit. Проверить отказ с неверным инструментом/за пределами дальности, повтор одного request_id (без повторного изменения террейна), disconnect/reconnect, а также офлайн-копание и загрузку старых world_deltas.


#### T-50 — host spawn/despawn врагов (реализация)

WorldManager._spawn_chunk_enemies() больше не выполняет процедурный выбор врагов на клиентах: в сетевой игре спавн создаёт только хост, используя прежний детерминированный seed чанка. После создания врагу назначается монотонный net_id на сессию; reliable enemy_spawn передаёт ID, whitelist enemy_id, spawn_key, мировую позицию и yaw. При окончательной выгрузке чанка хост отправляет enemy_despawn с ID и причиной. Если живой враг перешёл в другой активный чанк, его ID сохраняется и despawn не отправляется.

После commit перехода клиента в шахту он запрашивает snapshot. Хост отвечает текущим списком живых процедурных врагов, поэтому клиент восстанавливает состояние, даже если spawn-событие пришло до завершения его загрузки. Дубли net_id игнорируются; сетевой snapshot заменяет только сетевые реплики, не затрагивая локально восстановленные тела/трупы. Сохранённые трупы и двойники, а также движение/AI/атаки/урон/подтверждённая смерть не входят в T-50 и остаются в границах дальнейших задач T-51/T-52. OFFLINE продолжает создавать врагов прежним путём без сетевых ID.

**Ручная проверка T-50:** запустить хост и клиента, перейти в одну шахту и убедиться, что процедурные враги видны обоим; пройти в новые чанки и проверить появление врагов на обоих процессах; уйти из области так, чтобы хост выгрузил чанк, и проверить удаление тех же сетевых ID у клиента. Повторно войти в шахту через переход и проверить восстановление активных врагов из snapshot. Отдельно проверить OFFLINE: частота и поведение процедурного спавна не должны измениться.


#### T-51 — enemy puppet (реализация)

Сетевые враги, созданные на клиенте по T-50, переводятся в `is_network_puppet`: отключаются `EnemyComponent` process/physics, локальный слух, все collision shapes/areas и возможность нанести локальный урон. Виды с собственной логикой в `_physics_process` получают раннюю puppet-ветку: клиент не выполняет leap/AI/движение; для Pale Crawler остаётся только визуальная анимация. OFFLINE и host-враги продолжают использовать исходную state machine.

Хост отправляет до 12 snapshots в секунду по `enemy_states` (`unreliable_ordered`, канал 1). Каждый record содержит `net_id`, position, velocity, visual yaw, `state` и `attack_winding_up`. Клиент хранит ограниченный буфер из 6 снимков, рендерит состояние на 100 мс позади времени получения, интерполирует transform и визуальную ориентацию; ограниченная экстраполяция — до 150 мс. Sequence отсекает устаревшие пакеты. Переходы в ATTACK и окончание замаха запускают только локальные visual FX; `HealthComponent` реплики invulnerable, а смерть/труп подтверждает host-событие T-52.

**Ручная проверка T-51:** два процесса в шахте; враг преследует одного игрока и двигается одинаково плавно на обеих машинах. Проверить, что локальный клиентский контакт/атака не убивает врага, не запускает его собственный AI и не толкает игрока. Проверить несколько типов (клещ, нетопырь, слепыш), переходы idle/chase/attack и краткую потерю пакетов. Повторить OFFLINE и убедиться, что поведение врагов не изменилось.

#### T-52 — host combat (реализация)

Protocol 9. Клиент отправляет только reliable `req_enemy_combat` с монотонным `request_id`, типом атаки и ограниченным payload. Хост принимает запросы только от peer с завершённым handshake, проверяет игрока по последней сетевой позе, смерть/барьер, тип экипированного инструмента, допустимую геометрию, cooldown и частоту. Для laser хост выполняет raycast, для melee и flame рассчитывает попадания по дистанции/углу/LOS, для dynamite сам рассчитывает бросок и создаёт заряд. Клиентский лазерный болт остаётся визуальным; melee/flame отправляют намерение и не меняют HP локально. Урон, горение, HP, переход врага в DEAD и выпадение loot slots остаются на хосте. Reliable `enemy_damaged` передаёт на клиент только визуальный feedback и новое HP; он не запускает клиентскую смерть или повторный расчёт урона.

При смерти хост посылает reliable `enemy_died` с net_id, spawn_key, конечной позицией, visual yaw и флагом расчленения после завершения анимации падения. Клиент переводит существующую puppet-копию в визуальный труп; snapshot хоста также содержит dead-флаг для умерших сетевых врагов, пока они находятся в активном lifecycle. Клиентский труп не содержит loot slots и не входит в `lootable_corpses`: взаимодействие и loot остаются на хосте до отдельной репликации контейнеров/props. XP получает peer, чей запрос последним нанёс lethal damage; host-local убийства используют прежний локальный сигнал. При выгрузке чанка хост публикует смерть до освобождения тела и не отправляет следом despawn для трупа.

Границы ADR-1: фактический остаток приватной батареи/топлива/прочности и наличие конкретного предмета в private inventory хост пока проверить не может; владелец списывает личный ресурс у себя, а host проверяет только объявленный тип экипировки и допустимые параметры. Полная серверная проверка требует inventory mirror и не входит в MVP. Текущая поза передаёт только категорию `ITEM`, поэтому проверка, что в руке именно динамит, также ограничена. Визуальный полёт/состояние динамита и синхронизация выбитой им породы остаются следующими границами T-54/T-43; T-52 реплицирует авторитетный урон врагам и подтверждение смерти, а не физический prop.

**Ручная проверка T-52:** двумя процессами проверить laser, pickaxe melee и flame: клиентский урон не применяется локально, хост подтверждает попадания, HP врага меняется один раз, смерть и труп появляются на обеих машинах, loot доступен только на хосте. Убить врага клиентом и проверить начисление XP только владельцу убийства. Проверить дубликат request_id (без повторного урона), rate limit/cooldown и неверный тип инструмента. Бросить динамит клиентом: заряд создаётся и симулируется хостом, урон врагам рассчитывается на хосте; визуальный prop у клиента и кратер террейна в этом этапе ещё не реплицируются. Повторить OFFLINE: прежние атаки, динамит и loot не меняются.


#### T-53 — network NoiseBus и цели удалённых игроков (реализация)

Protocol 9. Клиент не рассылает шум локальным puppet-слушателям: он отправляет req_noise с координатой, известным типом шума и ограниченным множителем. Хост проверяет peer/handshake, частоту, область шахты и близость источника к последней позе отправителя, после чего вызывает NoiseBus на хосте. Только host-side HearingComponent принимает событие и меняет AI. В событии сохраняется source peer; PerceptionComponent временно предпочитает этого игрока, поэтому реакция на шум клиента не переключает моба на ближайшего хостового игрока.

Удалённый визуальный аватар добавляется в группу player как валидная AI-цель, но остаётся без локального управления и физики. Perception работает с общим интерфейсом Node3D; обычный локальный PlayerController сохраняет старую проверку живого состояния. Если враг атакует удалённый аватар, хост отправляет владельцу reliable player_hit; только владелец меняет приватную целостность скафандра и выполняет бросок пробоины. OFFLINE и host-local атаки остаются прямыми. Специальный прыжок клеща также использует тот же owner-hit путь.

Очередь генерации чанков выбирает работу по ближайшему из всех активных player-focus чанков с round-robin при равном приоритете, чтобы удалённая область клиента не ждала полной загрузки области хоста. Это не меняет host-authoritative spawn/AI: врагов по-прежнему создаёт и симулирует хост.

**Ручная проверка T-53 и follow-up T-52:** хост и клиент в одной шахте, разнести игроков на несколько радиусов чанка. Клиент шумит шагами/буром/лазером; шумочувствительный враг (особенно Pale Crawler) должен среагировать и при наличии нескольких игроков идти к источнику шума. Проверить, что враг может выбрать удалённый avatar целью и его атака уменьшает HP костюма только у владельца. Клиент наносит урон сетевому врагу лазером/киркой/огнём: на обеих машинах появляется hit feedback и обновляется HP; lethal hit приводит к одному host-событию смерти и общему трупу. Убедиться, что область чанков вокруг удалённого клиента загружается независимо от расстояния до хоста. Повторить OFFLINE без изменения поведения.

### Фаза D — прогрессия и качество (P1/P2)

| ID | Задача | Изменения | Критерий готовности |
|---|---|---|---|
| T-60 | Inventory transaction layer | move/split/merge revision | Нет частичных транзакций |
| T-61 | Крафт и ResourcePayment | host recipe/resources | Один ресурс не расходуется дважды |
| T-62 | Станки и постройки | host timers/actions | Одинаковая прогрессия |
| T-70 | WorldSave + PlayerProfile | UUID, save version, atomic save | Host восстанавливает мир и профили |
| T-71 | Профиль гостя | хранение на host по UUID | Reconnect получает профиль |
| T-72 | Debug overlay | RTT, peers, revisions, raid step | Сбои диагностируются |
| T-73 | LAN discovery | UDP advertise/browse | LAN игры находятся, ручной IP остаётся |
| T-80 | Headless server | server boot без UI/camera | Authority запускается headless |
| T-81 | Reconnect/late join | snapshot и правила входа | Безопасное возвращение |
| T-82 | Interest management | AOI и batch snapshots | 4 игрока держат целевой FPS/трафик |

### Рекомендуемые milestones

1. T-01 → T-02 → T-04 → T-05 → T-06 → T-07 → T-08 → T-09. Не подключать мир до стабильного вертикального среза.
2. T-20 → T-21 → T-24 → T-25 → T-26: общая база, initial location snapshot и обработка смерти/наблюдателя. Перед T-26 проверить T-25 по ограниченному initial-snapshot acceptance; live world replication остаётся задачами фазы C.
3. T-40 → T-41 → T-50 → T-51 → T-52 → T-53 → T-54: копание, враги, бой, шум, pickup.
4. Жидкости, контейнеры, крафт, станции, сохранения подключать отдельными небольшими задачами.

---

## 15. Тестирование и Definition of Done

### 15.1 Уровни тестов

1. Unit/headless: сериализация, NetUtil без autoload, request_id cache, validation, chunk hash, SnapshotBuffer.
2. Singleplayer regression: старт, новая игра, база, спуск/возврат, копание, жидкости, бой, смерть, save/load.
3. Два процесса: host/client, handshake, spawn, движение, disconnect.
4. 3–4 игрока: одновременные запросы, переходы, бой, pickup, контейнер.
5. Сетевые условия: RTT 50/100/200 мс, jitter, потеря пакетов, кратковременный disconnect.
6. Mobile: текущие активный радиус и графический бюджет не ухудшаются; проверить на устройстве.

### 15.2 Definition of Done

- Проект запускается на актуальной версии Godot без parse/runtime/RPC ошибок.
- Singleplayer smoke checklist пройден.
- Добавлен тест либо ручной сценарий.
- Описаны изменённые файлы и поведение OFFLINE/HOST/CLIENT.
- Протокол сообщений обновлён при добавлении RPC.
- Коммит содержит одну логическую задачу.
- Удалены временные debug prints, секреты и локальные пути.

### 15.3 Первые ручные сценарии

**A — соединение:** два экземпляра; host на порту 24565; client по LAN IP; проверить handshake/peer registry; отключить клиента и убедиться, что host работает. Проверить неверный порт, версию и заполненную сессию.

**B — аватары:** оба на базе, двигаются/прыгают/включают фонарь/меняют предмет. Remote не принимает input, не активирует камеру и не меняет global shader параметры. Проверить RTT 100 мс.

**C — атомарная операция:** два клиента запрашивают один предмет; хост подтверждает одному. Повтор request_id не создаёт дюп, повторное списание или событие.

**D — переход:** один предлагает спуск, второй не ready — переход не стартует; оба ready — загрузка и commit; задержка клиента проверяет timeout/rollback.

---

## 16. Что проверить перед реализацией

Документ — спецификация, не готовый код. Перед копированием примеров:
- сверить API Godot 4.7: RPC annotations, channels, ENet lifecycle, scene readiness и сериализацию;
- проверить одинаковые RPC node paths на host/client и порядок создания модулей;
- уточнить тип PlayerController, class_name и зависимости, чтобы Net не ломал parse;
- проверить сериализацию слотов, chunk data, жидкостей и save state по реальным функциям;
- убедиться, что data hash включает все файлы, влияющие на генерацию, предметы, рецепты и баланс;
- не реализовывать целиком разделы 6/10 одним PR.

---

## 17. Риски и открытые решения

| Риск | Решение | Когда |
|---|---|---|
| Owner-authoritative movement допускает ложную позицию | Прототип проверки скорости/телепорта; при проблеме host-authoritative movement | T-09 |
| Генерация чанков расходится | Snapshot канонических чанков и audit; при частом mismatch — host-only generation | T-43 |
| RPC Dictionary слишком большой/невалидный | Размерные лимиты, whitelist, chunked blobs | T-05/T-21 |
| Копание зависит от порядка загрузки чанков | op_id/chunk_version и тесты разных порядков | T-40/T-43 |
| Один PlayerController усложняет старые системы | Выделить PlayerAvatar/NetworkProxy, если conditional branches чрезмерны | T-08 |
| Networking сцепляется с UI | UI вызывает Net API, networking не зависит от UI | T-06 |
| Host disconnect завершает сессию | Предупреждение и безопасное сохранение; migration позже | P2 |
| Godot RPC не защищает от читов | Friend-only MVP, авторитетные результаты проверяются хостом | Всегда |

---

## 18. Первое поручение агенту

**Начать с T-01 и T-02, затем T-04. Не делать пока сетевой мир, врагов или переходы.**

Поручение на первый PR:

> Изучи docs/MULTIPLAYER_NETWORK_ARCHITECTURE.md, AGENT.txt, main.gd, player_controller.gd и project.godot. Реализуй только фундамент сетевой сессии: NetUtil и autoload Net с OFFLINE/HOST/CLIENT, host_game(), join_game(), leave_session(), peer signals и handshake protocol/data hash. Не спавни сетевых игроков, не синхронизируй мир, не меняй gameplay. Сначала зафиксируй и проверь singleplayer baseline. После изменений проект должен запускаться в OFFLINE как раньше; два процесса должны соединяться и корректно отключаться. Добавь минимальные тесты или ручной checklist, сообщи список файлов и commit SHA. Один коммит — только эта задача.

Если handshake или peer lifecycle потребует менять UI/сцену, сначала добавь изолированный API и тестовый вызов, UI оставь на T-06. Не расширять scope без отдельного согласования.

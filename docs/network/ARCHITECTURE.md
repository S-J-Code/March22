# Сетевая архитектура March22

Разделы сохраняют исходную нумерацию документа v3; таблица соответствия находится в [навигационном файле](../MULTIPLAYER_NETWORK_ARCHITECTURE.md).

## 1. Цели, границы, не-цели

**Входит в MVP (P0):**
- Хост создаёт сессию, до 3 друзей подключаются по IP; позже — поиск по LAN.
- Общая база, общий спуск в шахту и возврат через единый поток «Рейд» (§7): ready-check, общая загрузка, согласие на возврат.
- Все видят аватары друг друга, анимации, фонари, предмет в руке.
- Общий мир: копание, жидкости, руды, враги, лут, динамит, файеры.
- Общие станции базы, сундук, строительство, лифт и апгрейды команды.
- Личный инвентарь и костюм ведёт владелец. Хост хранит профили гостей по UUID и ведёт эталон player_stats. Входящий checkpoint не заменяет подтверждённые таланты.

**Не входит:** миграция хоста, анти-чит против злонамеренных клиентов, relay/матчмейкинг, раздельные инстансы, детерминизм «до бита» между платформами.

> **Расхождение с кодом:** `Net.DEFAULT_MAX_CLIENTS = 4` даёт до 5 игроков (хост + 4). Для цели «2–4 игрока» нужно 3. Исправляется в T-32.

---

## 2. Принятые архитектурные решения (ADR)

| № | Решение | Обоснование |
|---|---|---|
| ADR-1 | **Гибридный авторитет.** Мир, враги, общие объекты — у хоста. Движение игрока и личный инвентарь — у владельца, с проверкой хостом | Кооператив PvE: без client prediction движения, управление мгновенное |
| ADR-2 | Транспорт — `ENetMultiplayerPeer`, listen-server | Встроен в Godot, работает на Windows и Android |
| ADR-3 | Свои `@rpc` в фиксированных узлах + `net_id`. Без `MultiplayerSpawner/Synchronizer`. **Сейчас:** все RPC, кроме рейда, живут в `network_manager.gd` (~930 строк); рейд — в `/root/Net/Raid`. **Цель:** при росте выделять модули `/root/Net/<Имя>` (World, Enemies, Props, Containers) отдельными задачами без изменения протокола поведения | Процедурные сущности; свои буферы интерполяции и каналы. Монолит допустим, пока он читаем; дробить — рефакторингом с увеличением protocol (пути RPC меняются) |
| ADR-4 | Мир = seed + сохранённые дельты, передаваемые в snapshot локации (T-25) + подтверждённые хостом операции копания (T-41) + аудит хэшей (T-43). Жидкости считает только хост | Репликация мешей невозможна; кроссплатформенный детерминизм не гарантирован — страхуемся аудитом |
| ADR-5 | ИИ врагов — только на хосте; на клиентах враги — puppet | Единственный источник истины для боя и лута |
| ADR-6 | Вся команда всегда в **одной локации**. Переход — решение сессии с барьером | У хоста один загруженный мир |
| ADR-7 | Смерть: игрок — наблюдатель до возврата отряда; Резонанс общий | Не ломает общую локацию; двойники `PlayerZombie` сохраняются |
| ADR-8 | **Командное** (лифт, апгрейды базы, сундук, станки, Резонанс, постройки) и личная прогрессия XP — у хоста. **Личное** (инвентарь, костюм) — у владельца | Соответствует структуре `SaveManager` |
| ADR-9 | Поздний вход: MVP — только пока команда на базе и нет активного перехода; P2 — в рейд через снимок | Сокращает риск. **Сейчас не соблюдается**, см. D-02 |
| ADR-10 | Одиночная игра = режим `OFFLINE` того же кода | Один путь кода |
| ADR-11 | Частоты (ориентир): игроки 15–20 Гц, враги 12 Гц (реализовано), props 10 Гц, жидкости 5 Гц, vitals 2 Гц; интерполяция с задержкой 100 мс по **серверному времени** | Баланс трафика и плавности |
| ADR-12 | **(пересмотрено)** Локальный игрок — `PlayerController`; удалённые — отдельная лёгкая сцена `NetworkPlayerAvatar` (визуал, фонарь, анимация, AI-цель), без ввода, камеры, инвентаря и физики. Компоненты врагов работают с целью через общий интерфейс `Node3D` (`is_network_target_valid()`, `get_stealth_*`); урон удалённому игроку — RPC `player_hit` владельцу | Так реализовано в T-07/T-08/T-53. Убирает риск, что REMOTE-ветки сломают большой `PlayerController`. Режим SPECTATOR — состояние локального `PlayerController` (T-26) |

---

## 3. Модель авторитета: кто чем владеет

| Данные | Владелец | Кто изменяет | Как попадает к остальным |
|---|---|---|---|
| Позиция, поворот, флаги игрока | Owner | Owner | `player_pose` через хост (§8.3) |
| Инвентарь, хотбар, экипировка | Owner | Owner | Не реплицируется; видимое (инструмент, фонарь) — в позе |
| Костюм (O2, целостность, пробоины), еда/вода | Owner | Owner; урон от врагов хоста — через `player_hit` | `vitals` (план, P1) |
| XP и характеристики | Host | TalentSession проверяет распределение и считает награды | Снимок владельцу через `_rpc_talent_update` |
| Террейн (плотность, материал) | Хост | Только хост. Клиент применяет **только подтверждённый** `brush_commit` | Snapshot локации (T-25) + `brush_commit` (T-41) + аудит (T-43) |
| Жидкости | Хост | Хост | Диффы клеток (T-42) |
| Враги, трупы, лут трупов | Хост | Хост | `enemy_*` (T-50…T-52) |
| Предметы на полу, динамит, файеры | Хост | Хост | `prop_*` (T-54) |
| Сундук, станки, лифт, постройки | Хост | Хост по запросам | Снимки и события |
| Прогрессия (уровни лифта, апгрейды) | Хост | Хост по запросам | `elevator_state`; полный `progression_state` — план |
| Резонанс, двойники, мёртвые спавны | Хост | Хост | Snapshot локации |
| Погода Покрова | Хост | Хост | T-56 |

**Правило урона по игроку.** Эффект применяется на машине владельца. Если причина у хоста (враг, динамит), хост отправляет владельцу `player_hit(integrity_damage, breach_chance, knockback, тексты)`; бросок пробоины и применение урона делает владелец. Если причина локальна (падение, `AnomalyZone`, споры), владелец применяет сам. Лава — особый случай: жидкости у хоста, но контакт проверяет владелец по своей реплике жидкостей; расхождение на время диффа (≤200 мс) допустимо.

---

## 4. Классические техники и их применение

| Техника | Применяем? | Как именно в March22 |
|---|---|---|
| Клиентская предикция + reconciliation | Нет (MVP) | Движение owner-authoritative. Копание **не** оптимистичное: клиент ждёт `brush_commit`. Оптимистичное копание с тем же `op_seed` — возможная оптимизация P2. Лазерный болт клиента — только визуал |
| Интерполяция сущностей | Да | Враги — буфер 6 снимков, задержка 100 мс (T-51). Игроки — пока экспоненциальный lerp без буфера (D-09) |
| Ограниченная экстраполяция | Да | До 150 мс, затем замирание |
| Снимки + дельты | Да | Враги и игроки — снимки; мир — операции; жидкости — диффы |
| Interest management | P1 | AOI 48 м (T-82); в MVP — все враги активных чанков |
| Lag compensation | Нет | Хост проверяет попадания по текущему состоянию с допуском |
| Надёжные и ненадёжные каналы | Да | §6.3 |
| Идемпотентность и `request_id` | Да | Копание, бой, сундук: повтор не исполняется второй раз |
| Барьерная синхронизация | Да | Загрузка локации (§7) |
| Синхронизация часов | **Нет, нужно** | Не реализована (D-11); целевой алгоритм — §6.6 |
| Детект рассинхрона | План | Аудит хэшей чанков (T-43) |
| Валидация и rate limit на хосте | Частично | Копание, бой, шум, смерть — да; поза — нет (D-09) |
| Версионирование и handshake | Частично | Только `PROTOCOL_VERSION` (D-08) |
| Снимок при позднем входе | P2 | `begin_loading` уже несёт snapshot локации |
| Корректное отключение / переподключение | P1 / P2 | §7.5, D-13 |

---

## 6. Сетевой слой

### 6.1 Структура файлов

**Как есть:**

```text
scripts/networking/
  net_util.gd               # статические хелперы режима (безопасны без автолоада)
  network_manager.gd        # автолоад Net: сессия, handshake, все игровые RPC
  net_raid.gd               # /root/Net/Raid: ready-check, загрузка, commit, abort
  player_spawner.gd         # NetworkPlayerSpawner: аватары удалённых игроков
  network_player_avatar.gd  # визуальный удалённый игрок
scenes/network_player_avatar.tscn
```

**Цель (по мере роста, отдельными задачами):** `snapshot_buffer.gd` (T-37), `net_blob.gd` (D-16), `lan_discovery.gd` (T-73), UI `squad_panel_ui.gd`, `spectator_ui.gd`; модули `/root/Net/World`, `/Enemies`, `/Props`, `/Containers` — при выделении из монолита (ADR-3). `tests/net/` (T-39).

`project.godot`:

```ini
[autoload]
GameDB="*uid://kadksvypitgb"
Net="*res://scripts/networking/network_manager.gd"
```

### 6.2 Автолоад `Net`: фактический API

| Что | Значение |
|---|---|
| Режимы | `MODE_OFFLINE = 0`, `MODE_HOST = 1`, `MODE_CLIENT = 2` (константы в `NetUtil`) |
| Сессия | `host_session(port = 2456, max_clients)`, `join_session(address, port = 2456)`, `leave_session()` |
| Порт | `DEFAULT_PORT = 2456` (в v2 ошибочно 24565) |
| Peers | `connected_peers` (ENet-соединения), `handshake_peers` (прошли handshake) |
| Сигналы сессии | `session_started(mode)`, `session_ended`, `peer_joined`, `peer_left`, `connection_status_changed`, `connection_failed`, `handshake_succeeded`, `handshake_rejected` |
| Рейд | `Net.raid` (`/root/Net/Raid`) |

**Handshake v2 (protocol 10, реализован T-32; текущий протокол повышен до 11 в T-34):** клиент после `connected_to_server` шлёт `_rpc_handshake_request(Dictionary)` с protocol/game/generator versions, data hash, persistent UUID и name; хост отвечает `_rpc_handshake_response(accepted, version, reason)`. Клиент сам закрывает сессию после отказа, чтобы ответ не обгонял disconnect. Хост отсекает peers без handshake через 5 секунд.

**Handshake v2 (T-32, protocol 10):**

```gdscript
# Клиент → хост
func _hello_info() -> Dictionary:
	return {
		"protocol": PROTOCOL_VERSION,
		"game_version": str(ProjectSettings.get_setting("application/config/version", "0")),
		"generator_version": WorldManager.GENERATOR_VERSION,   # добавить константу
		"data_hash": _data_hash_cached(),
		"uuid": local_uuid,
		"name": local_name.substr(0, 24),
	}

# Хост: порядок проверок и причины отказа
func _validate_hello(sender_id: int, info: Dictionary) -> String:
	if int(info.get("protocol", -1)) != PROTOCOL_VERSION: return "protocol_mismatch"
	if str(info.get("game_version", "")) != _game_version(): return "game_version_mismatch"
	if int(info.get("generator_version", -1)) != WorldManager.GENERATOR_VERSION: return "generator_mismatch"
	if str(info.get("data_hash", "")) != _data_hash_cached(): return "data_mismatch"
	if not _is_valid_uuid(str(info.get("uuid", ""))): return "bad_uuid"
	if _uuid_in_session(str(info.get("uuid", ""))): return "duplicate_player"
	if handshake_peers.size() >= MAX_CLIENTS: return "session_full"
	if raid != null and not raid.can_join_now(): return "raid_in_progress"
	if not _host_at_base(): return "raid_in_progress"                    # ADR-9
	return ""
```

Хэш данных — по **каноническому** JSON, иначе CRLF/LF между Windows- и Android-сборкой дадут разные байты при одинаковых данных:

```gdscript
static func compute_data_hash() -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	var files := DirAccess.get_files_at("res://data")
	files.sort()
	for f in files:
		if not f.ends_with(".json") or f == "localization.json":   # локализация косметическая
			continue
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/" + f))
		ctx.update(f.to_utf8_buffer())
		ctx.update(JSON.stringify(parsed, "", true).to_utf8_buffer())  # sort_keys = true
	return ctx.finish().hex_encode()
```

Хэш считать один раз и кэшировать. Проверить, что `*.json` попадают в экспорт Android (фильтр нересурсных файлов).

Причины отказа показываются через `GameDB.t("NET_REJECT_<REASON>", "…")`. ENet сам отказывает 5-му клиенту при `max_clients = 3`, и тот получает `connection_failed` без текста — UI должен показывать «Сессия заполнена или недоступна».

### 6.6 Синхронизация часов (T-37, не реализована)

```gdscript
var clock_offset: float = 0.0          # server_time = local_time + clock_offset
var _clock_synced: bool = false
var _best_rtt: float = INF

func server_time() -> float:
	return Time.get_ticks_msec() / 1000.0 + (0.0 if mode != MODE_CLIENT else clock_offset)

func _tick_clock() -> void:                                 # таймер 2 с, только CLIENT
	_rpc_ping.rpc_id(1, Time.get_ticks_msec() / 1000.0)

@rpc("any_peer", "call_remote", "unreliable", 3)
func _rpc_ping(client_t: float) -> void:
	if mode == MODE_HOST:
		_rpc_pong.rpc_id(multiplayer.get_remote_sender_id(), client_t, Time.get_ticks_msec() / 1000.0)

@rpc("authority", "call_remote", "unreliable", 3)
func _rpc_pong(client_t: float, server_t: float) -> void:
	var now := Time.get_ticks_msec() / 1000.0
	var rtt := now - client_t
	if _clock_synced and rtt > _best_rtt * 1.5:
		return                                              # выброс: замер на загруженной сети
	_best_rtt = minf(_best_rtt * 1.05, rtt)                 # медленно «забываем» минимум
	var offset := server_t + rtt * 0.5 - now
	clock_offset = offset if not _clock_synced else lerpf(clock_offset, offset, 0.2)
	_clock_synced = true
```

Признак первого замера — флаг `_clock_synced`, а не `absf(clock_offset) < 0.0001` (как в v2): смещение около нуля легитимно. Сбрасывать в `leave_session()`.

### 6.7 Рассылка только готовым peers (T-33)

```gdscript
func _send_to_ready_peers(rpc_callable: Callable, args: Array) -> void:
	for raw_id in handshake_peers.keys():
		var peer_id := int(raw_id)
		if peer_id > 1 and connected_peers.has(peer_id):
			rpc_callable.rpc_id.callv([peer_id] + args)

func _is_ready_sender(sender_id: int) -> bool:
	return sender_id > 1 and connected_peers.has(sender_id) and handshake_peers.has(sender_id)
```

Все `broadcast_*` и широковещательные вызовы в `NetRaid` переводятся на хелпер; все `any_peer`-обработчики начинаются с `_is_ready_sender`.

---

## 7. Общий рейд и переходы между локациями

### 7.1 Состояния (`/root/Net/Raid`)

| Step | Смысл | Как есть |
|---|---|---|
| `IDLE` | Команда в локации, переходы доступны | ✅ |
| `PROPOSED` | Хост предложил переход, ждём ready от всех | ✅ Игра идёт, **симуляция не заморожена** |
| `LOADING` | Все готовы, сцена и состояние загружаются | ✅ Барьер |
| `COMMITTING` | Все загрузились, рассылается commit | На хосте мгновенный: `_try_commit` рассылает commit и сразу вызывает `_clear_transition()` |
| `ABORTING` | Отмена | Мгновенный, сразу сбрасывается в `IDLE` |

Исправленный барьер (D-04):

```gdscript
# net_raid.gd
func in_barrier() -> bool:
	return step == Step.LOADING or step == Step.COMMITTING

# net_util.gd
const RAID_STEP_LOADING: int = 2
const RAID_STEP_COMMITTING: int = 3

static func in_barrier() -> bool:
	var n: Node = net()
	if n == null:
		return false
	var raid: Variant = n.get("raid")
	if not (raid is Node):
		return false
	var s := int((raid as Node).get("step"))
	return s == RAID_STEP_LOADING or s == RAID_STEP_COMMITTING
```

### 7.2 Ready-check

- Инициирует **только хост** (`propose_transition`). Клиент запрашивает переход через `request_elevator_action("descend" | "return")`; хост проверяет действие и сам вызывает `propose_transition`.
- Хост увеличивает `token`, отмечает инициатора ready и рассылает `ready_state`. Остальные участники, включая хоста при запросе клиента, подтверждают переход. Ожидаемые участники — `handshake_peers` на момент предложения.
- Клиент отправляет `set_ready(token, bool)`; устаревший token игнорируется.
- Старт только при готовности всех; «начать без игрока» в MVP нет.
- Disconnect участника пересчитывает барьер (`peer_disconnected`).
- Пока `step != IDLE`, новые подключения отклоняются (D-02).

### 7.3 Загрузка и commit

1. Хост сохраняет checkpoint текущей локации и собирает snapshot целевой.
2. Рассылает `begin_loading(token, location, level, seed, snapshot_version, location_snapshot)`. Snapshot включает seed и состояние целевой шахты (`world_deltas`, `level_flares`, `level_entities`) или Покрова (explored, beacons, corpses, resonance). Клиент проверяет версию/локацию/уровень и применяет данные до создания мира.
3. Все загружают сцену; симуляция заморожена (барьер).
4. Клиент отправляет `load_result(ok)` только когда мир готов (`Main` ждёт `_applying_network_transition`); ошибка — `load_result(false, reason)`.
5. Хост, дождавшись всех, рассылает `commit_transition(token, spawn_points, server_time)`. `server_time` осмыслен только после T-37.
6. После commit — снятие блокировки, симуляция, таймеры, музыка. Клиент в шахте запрашивает `enemy_snapshot` (T-50).

### 7.4 Возврат и смерть

- Возврат — тот же ready-check: нужно согласие всех **живых** участников.
- Погибший — наблюдатель, не блокирует переход (проверить, что `ready_by_peer` для мёртвых выставляется автоматически).
- Штрафы и последствия смерти считает хост один раз (T-26).

### 7.5 Отказ, таймауты, отключение

- На установление соединения и на проверку совместимости отводится до 30 с на каждый этап. Меню показывает текущий этап, включая ожидание запуска экспедиции хостом.
- ENet на обоих пирах использует интервал таймаута 15–20 с для неподтверждённой надёжной передачи. При повторном входе с тем же профилем хост проверяет прежнее соединение надёжным ENet ping с коротким таймаутом. Ожидание проверки занимает до 8 с. Живой дубликат по-прежнему отклоняется.
- Таймауты раздельные (D-17): PROPOSED 60 с, LOADING 90 с с продлением по прогрессу.
- `load_failed` → abort, все восстанавливают предыдущую локацию из checkpoint.
- Клиент пропал во время загрузки — удаляется из барьера, остальные продолжают.
- Выход клиента удаляет его аватар и готовность.
- **Выход хоста:** клиент выходит в меню с сообщением, **без сохранения** мира сессии (D-13). Host migration вне MVP.
- При выходе из активной экспедиции через «Сохранить и выйти» координатор сохраняет состояние и завершает сетевую сессию. Незавершённая загрузка локации отменяется при возврате в меню.
- Reconnect — P2.

---

## 8. Игроки

### 8.1 Спавн

`main.gd` создаёт `NetworkPlayerSpawner` в `_ready()`. Аватары `RemotePlayer_<peer_id>` создаются на `handshake_succeeded` и после commit перехода по `spawn_points`; удаляются на `peer_left` и в `session_ended`. Локальный игрок — узел `Player` из `main.tscn`; после T-36 он же в `Net.local_player`.

### 8.2 Удалённый аватар (`NetworkPlayerAvatar`)

Визуал (`PlayerModelRig`), фонарь, предмет в руке, анимация по скорости, поза смерти/воскрешения. Состоит в группе `player` как AI-цель; интерфейс цели: `is_network_target_valid()`, `get_stealth_aggro_mult()`, `get_stealth_close_sense_mult()`. Нет ввода, камеры, HUD, инвентаря, коллизий и физики. Наблюдатель (SPECTATOR) — режим **локального** `PlayerController` (T-26).

### 8.3 Поза

**Как есть:** `world_position`, `yaw`, `flashlight_on`, `moving`, `equipped_tool`, `sneaking`; `unreliable`, канал 0, частота — по вызову `send_player_pose`; без sequence и времени.

**Цель (T-37):** `seq`, `t = Net.server_time()`, `teleport_epoch`, позиция, yaw, velocity, флаги (фонарь, moving, grounded, spectator), `equipped_tool`; `unreliable_ordered`, канал 1, 15–20 Гц; аватар использует `SnapshotBuffer` (общий с врагами) с задержкой 100 мс и экстраполяцией ≤150 мс.

### 8.4 Валидация движения

Хост ограничивает скорость, ускорение, частоту сообщений. Легальные телепорты (spawn после commit, лифт, воскрешение) увеличивают `teleport_epoch`, который выставляет только хост; поза со старым epoch после телепорта отбрасывается. Поза не может менять HP, ресурсы, инвентарь или мир. При частых ложных срабатываниях пересмотреть ADR-1 в пользу host-authoritative движения.

### 8.5 Камера, туман, шейдеры, звук

- Камера и UI — только у локального игрока.
- `player_world_pos` и прочие глобальные shader-параметры задаёт локальный игрок.
- Туман видимости считается от `NetUtil.local_player()` (T-36).
- `SoundManager` и listener локальны; по сети — тип и позиция звука (T-55).
- `get_first_node_in_group("player")` не использовать для «своего» игрока; для AI — перебор группы с выбором по смыслу.

---

## 9. Мир и чанки

### 9.1 Генерация

Handshake отклоняет подключение при несовпадении `GENERATOR_VERSION` или `data_hash`. Клиент получает сид уровня при загрузке шахты и вычисляет геометрию локально. Снимки чанков (T-43) исправляют расхождения данных уже в подключённой сессии.

С версии генератора 2 в шахте встречаются запечатанные комнаты пропавших шахтёров. Сид уровня и координаты чанка определяют выбор комнаты. Полость вырезается в сухом массиве у существующего прохода и целиком лежит внутри чанка. Стена со стороны прохода пробивается обычным копанием. В старых сохранениях комнаты появляются при генерации по прежнему сиду, а сохранённые правки породы применяются поверх новой геометрии.

### 9.2 Копание (T-41, реализовано)

1. Клиент шлёт `req_brush` (бур, кирка, сброс шлака); до ответа мир и личные ресурсы не меняются.
2. Хост проверяет peer/handshake, локацию, барьер, живое состояние, тип инструмента, дистанцию по последней позе, радиус/силу/длительность/стоимость, частоту, whitelist материалов.
3. Хост назначает монотонный `op_id`, строит `op_seed`, применяет операцию, считает добычу и drops.
4. Рассылает `brush_commit`; владелец списывает ресурсы и получает добычу только после commit.
5. При `brush_rejected` мир клиента не меняется.
6. Повтор `request_id` возвращает кэшированный результат (кэш 256).

**Динамит (D-05, T-35):** взрыв на хосте должен идти этим же путём (`kind = "explosion"`, `op_seed` от хоста), а не прямым `apply_brush(..., -1, ...)`.

### 9.3 Снимки чанков и аудит (T-43)

**Реализованная основа:** шахта восстанавливается из `seed + world_deltas`; `begin_loading` передаёт `world_deltas` snapshot локации, а `brush_commit` содержит временные `chunk_versions`. Это не snapshot отдельного чанка и не сохраняемая версия в дельтах.

**Chunk snapshot:** включает координаты, `level`, `seed`, `generator_version`, `chunk_version`, density/material/liquid type/liquid level и SHA-256 checksum. Хэш вычисляется в стабильном порядке четырёх канонических массивов без мешей, RID, Dictionary-порядка и без временной копии при checksum-only audit. Snapshot arrays копируются только для передачи; CLIENT проверяет координаты, размеры, checksum и контекст мира перед применением. Крупные payload пока идут через reliable RPC; пределы и фрагментация остаются риском до T-81/NetBlob.

- CLIENT по умолчанию запрашивает snapshot при первичной загрузке и повторной активации чанка. Экспериментальный флаг `--mine-s5` сначала запрашивает checksum через существующий RPC. Если хэш и версия совпали с текущим локальным состоянием, полные массивы не передаются. При расхождении хэша или версии нужен обычный snapshot, что добавляет один сетевой цикл. Пометки активации очищаются при unload и смене seed/level. Периодический аудит T-43 сохраняется в обеих ветках.
- `--mine-conditional-chunk` переносит начальную синхронизацию и аудит в условный RPC. Хост возвращает подтверждение совпадения или snapshot за один цикл запроса. Ответ идёт по надёжному каналу 2 вместе с brush commit. Клиент проверяет ID запроса текущей активации и номер последнего commit на момент ответа. Старый ответ после более нового commit отклоняется, клиент запрашивает текущее состояние заново.
- CLIENT проводит периодический аудит активных чанков: каждые 8 секунд, до 4 координат за цикл, круговой обход.
- Для координаты не создаётся второй checksum request, пока первый не завершился ответом; pending marker снимается по ответу, unload или смене мира.
- HOST проверяет готовность peer и отвечает checksum/version. CLIENT сравнивает checksum; mismatch вызывает запрос полного snapshot.
- Snapshot apply валидирует level/seed/generator version, координату, форму массивов и SHA-256; успешное применение обновляет chunk data/version и пересобирает активный чанк. Отказ не применяется частично.
- `chunk_version` передаётся в snapshot и сохраняется per-level в `world_chunk_versions` вместе с `world_deltas`; после replay дельт сохранённая версия восстанавливается при создании ChunkData. `brush_commit` mismatch остаётся debug-логом: version ledger сохраняется локально на стороне authority/save owner, но не передаётся отдельным commit-полем.
- Runtime критерий T-43: mismatch исправляется и подтверждается повторным audit; нужны проверки копания, базальта, жидкостей, unload/reload и длительной сессии. Godot runtime здесь не запускался; крупный payload и reliable RPC лимиты требуют отдельной проверки.

### 9.4 Жидкости и шум

- Автомат жидкостей — только хост; клиенты применяют диффы с sequence, при пропуске — snapshot жидкости чанка (T-42).
- Шум клиента идёт хосту (`req_noise`, реализовано); только хост решает, кто из врагов его услышал. `PerceptionComponent` временно предпочитает источник-peer.
- Освещение, туман, постобработка — клиентские, пока не влияют на AI, лут, прогрессию.

---

## 10. Враги, бой, предметы

### 10.1 Net ID и жизненный цикл (T-50, реализовано)

Хост выдаёт монотонный `net_id` на сессию, без переиспользования. `enemy_spawn` — whitelist-тип, `spawn_key`, позиция, yaw; `enemy_despawn` — ID и причина. Переход врага в другой активный чанк ID не меняет. Клиент после commit в шахту запрашивает `enemy_snapshot` (≤512 записей, живые и мёртвые с dead-флагом). Дубли `net_id` игнорируются; snapshot заменяет только сетевые реплики.

Пропавший шахтёр использует `player_zombie` с постоянным ключом `trapped_miner_<cx>_<cz>`. Хост создаёт шахтёра, назначает лут и обслуживает обыск штатными транзакциями трупов. Канистра содержит только руду соответствующего уровня. Труп доступен после выгрузки чанка, а ключ смерти и содержимое слотов сохраняются в `level_entities`. В одиночной игре те же операции выполняются локально.

### 10.2 Puppet (T-51, реализовано)

На клиенте `is_network_puppet`: выключены компоненты ИИ, атаки, слуха, все collision shapes/areas, локальный урон (`HealthComponent` неуязвим). Виды с логикой в `_physics_process` имеют раннюю puppet-ветку. Хост шлёт `enemy_states` ~12 Гц (`unreliable_ordered`, канал 1): net_id, позиция, velocity, yaw, state, `attack_winding_up`, `health`, `max_health`. Клиент: буфер 6 снимков, задержка 100 мс, экстраполяция ≤150 мс, отсечение старых sequence.

**Требует исправления (T-37):** время в буфере — время получения (D-10); батч — без ограничения по байтам (D-10).

### 10.3 Бой (T-52, реализовано)

Клиент шлёт намерение `req_enemy_combat` (тип, ограниченный payload, request_id). Хост проверяет handshake, позу, смерть/барьер, тип инструмента, геометрию, cooldown, частоту; сам делает raycast/конус/LOS, урон, горение, HP, смерть, loot. `enemy_damaged` — визуальный отклик и новое HP; `enemy_died` — после анимации падения; XP — peer, нанёсший летальный урон. Клиент не сообщает итоговый урон, радиус взрыва или loot.

Ограничения ADR-1: остаток приватной батареи/топлива/прочности и наличие конкретного предмета хост не проверяет (нужен inventory mirror, вне MVP); поза передаёт только категорию инструмента.

### 10.4 Props и pickup (T-54, следующая)

Хост создаёт и симулирует предметы на полу, динамит, файеры; клиенты получают spawn/state/settled/remove. Pickup — `req_pickup(net_id, request_id)`: хост проверяет дистанцию, слот, stack rules, доступность, резервирует, подтверждает, удаляет prop. Динамит: клиент сообщает бросок, хост считает траекторию и взрыв (кратер — через `brush_commit`, T-35). В объём T-54 включить сетевой лут трупов и тела-двойника (D-18), либо вынести отдельной задачей сразу после.

### 10.6 Пространственный звук (T-55, исправления внедрены в ветке audit)

`SoundManager` и AudioListener остаются локальными на каждом peer; remote avatars не получают listener. One-shot sound events передаются whitelist RPC с мировой позицией; хост валидирует отправителя и позицию относительно сетевого аватара, воспроизводит событие и ретранслирует другим ready peers без эха инициатору. Cooldown на host теперь per-peer/per-sound, а локальный SoundManager cooldown keyed по sound ID и позиции источника, чтобы одинаковые шаги/удары разных игроков не глушили друг друга.

Добавлены/сохранены relay для лазера, шагов, кирки, landing/drop, включая flare_land и падение сетевого динамита/файера. Sneaking передаётся в player pose и sound event: удалённая анимация приседа и шаги применяют локальный crouch mix. One-shot mix выровнен: шаги -20 dB, sneak steps -28 dB, кирка -4 dB, laser и прочие события -11 dB. Host noise rate-limit per-peer/per-noise-type; события разных категорий в один кадр не блокируют друг друга. Client noise multiplier ограничивается одинаково на отправителе и принимающей стороне, zone/dampener multiplier передаётся ровно один раз.

Remote drill/flamer loops создаются у аватара, громкость повышена до локального уровня, LOS к локальному listener переключает CaveSFX/OccludedSFX и применяет occlusion attenuation. Stop и death остаются reliable, остановка не throttled. При смене локации SoundManager.stop_all_3d() должен очищать positional pool (manual verification remains).

Enemy puppet voice cues включены в network visual feedback: переход в INVESTIGATE и INVESTIGATE→CHASE вызывает alert, windup state edge — windup, host hit feedback — pain, death — death cue до удаления snapshot buffer. Host-only DreadDirector real triggers: lure/spawn выполняются только authority; появившийся враг сразу публикуется через WorldManager._publish_enemy_spawn. Клиент может локально проигрывать фантомный ambience, но не создавать divergent enemy.

Динамит: fuse audio запускается deferred из DynamiteEntity, поэтому слышен обоим игрокам с правильной world position, а thrower-only duplicate удалён. Host blast event даёт клиентам positional dynamite_boom вместе с FX; host рассчитывает blast damage по remote avatars и отправляет владельцу через player_hit. Noise от pickaxe rock hit не зависит от наличия SoundManager.

**Runtime/manual verification still required:** host/client in both directions; hearing footsteps, crouched steps, drill/flamer, laser, pickaxe swing+hit, flare/dynamite landing and explosion; no duplicate for initiator; occlusion behind walls; enemy alert/windup/pain/death cues; blast damages owner of remote avatar and host local player once; client DreadDirector never spawns AI; reconnect/transition clears old 3D audio; offline mode unchanged.
### 10.5 Идемпотентность

Каждый запрос — `request_id` на peer и тип операции; хост хранит ограниченный кэш результатов и при повторе шлёт прежний ACK. Сейчас: brush (256), combat (256), сундук (монотонный last id).

---

## 11. Контейнеры, станки, строительство, экономика

### 11.1 Сундук базы (T-23, реализовано частично)

Хост хранит канонические 24 слота и `revision`. Клиент шлёт операцию через `_rpc_request_base_chest_transaction`:
- `chest_slot_move {from, to, revision}` — host-side merge или swap;
- `chest_withdraw {slot, count, revision}`, `chest_withdraw_one {slot, revision}` — списание из сундука на хосте.

Хост проверяет revision, границы, содержимое по **своей** модели, возвращает snapshot + ACK; при успехе рассылает snapshot всем. Полный snapshot от клиента не принимается (legacy RPC удалить, D-12). Deposit из личного инвентаря требует проверки источника (inventory mirror) — T-60. Проверить сценарий переполнения инвентаря клиента при withdraw (D-19).

### 11.2 Крафт и оплата (T-61)

`ResourcePayment`/`InventoryOps`: собрать стоимость → проверить личные и командные ресурсы → зафиксировать источники и revision → атомарно списать → выдать результат → при ошибке без частичного списания. Рецепт выбирает хост из whitelist; клиенту не доверяем ингредиенты, стоимость, результат и XP.

### 11.3 Станции и строительство (T-62)

Host-authoritative: доступность, дистанция, локация, ресурсы, размещение → новая revision/state всем. Клиентский UI — только отображение; локальные таймеры не запускаются. У станций стабильные ID. Лифт уже реализован через `request_elevator_action` / `elevator_state`.

### 11.4 Личный инвентарь

Остаётся у владельца; действия, затрагивающие общий мир (крафт, drop, pickup, стройка), подтверждает хост. Полная защита — серверная модель инвентаря, вне MVP.

---

## 12. Сохранения и профили

### 12.1 Инвариант (сразу, T-31)

**Клиент в сетевой сессии не пишет на диск ничего, кроме собственных настроек.** Имя слота хоста клиентом не используется. При разрыве с хостом мир сессии не сохраняется. `SaveManager.save_game()` — атомарная запись: временный файл → `close` → `rename` поверх → `.bak` предыдущей валидной версии.

### 12.2 Разделение (T-70)

- `WorldSave`: seed, версия генератора, изменения чанков, жидкости, база/станции/постройки, командная прогрессия, состояние рейда.
- `PlayerProfile`: UUID, имя, XP, характеристики, инвентарь, экипировка, костюм.
- `SessionState`: peer_id → UUID, локация, ready/alive/spectator, временные ID.

Файл слота содержит `save_version`, `world_save` и `player_profile` владельца. Мир и профиль публикуются одной операцией замены файла. При чтении старого плоского слота инвентарь, характеристики и выживание переносятся в профиль владельца. Следующая запись сохраняет новый формат. Если основной файл отсутствует или не читается, загрузка пробует предыдущую копию `.bak`.

`peer_id` действует только в текущей сессии. UUID владельца идёт из локальной сетевой идентичности.

### 12.3 Профиль гостя (T-71)

Хост хранит профили гостей в `guest_profiles` текущего слота мира. Он определяет UUID и имя по рукопожатию и отправляет каждому гостю его профиль при загрузке экспедиции. Клиент отправляет инвентарь, копию характеристик и состояние костюма каждые три секунды во время игры и в точках сохранения. Отправка ждёт завершения транзакций с общими контейнерами, чтобы копия не содержала временно зарезервированные предметы.

При повторном входе локальная контрольная копия инвентаря этого мира имеет приоритет, чтобы инвентарь оставался согласован с журналом транзакций клиента. При её отсутствии инвентарь восстанавливается из последнего профиля, записанного хостом. Внезапный обрыв может произойти до передачи последних изменений хосту.

---

## 13. Безопасность, производительность, диагностика

### 13.1 Доверительная модель

MVP — для друзей, но все `any_peer`-RPC:
- берут отправителя из `get_remote_sender_id()` и требуют `handshake_peers.has(sender_id)` (D-03);
- проверяют диапазоны, конечность (`is_finite`), размер `Array/Dictionary`, длину строк;
- используют whitelist типов сущностей, предметов, рецептов, действий;
- имеют rate limit на peer и тип;
- валидируют `net_id`, `request_id`, token, sequence.

Клиент не передаёт итоговый урон, loot, стоимость, уровень апгрейда, позицию врага или решение о смерти.

### 13.2 Трафик

Частоты ADR-11 — ориентир; сначала измерить. Ненадёжные пакеты держать **≤ ~1 КБ** (ниже MTU), иначе фрагментация и потеря целого снимка. Состояние паковать в `Packed*Array`, а не в массивы словарей. Не слать неизменившиеся поля. Сохранять мобильный бюджет рендера.

### 13.3 Диагностика (T-72)

Debug overlay в dev-сборке: режим, peer ID, peers (connected/handshake), RTT, потери, трафик, число snapshots/entities, raid step/token, ошибки handshake/аудита, revisions. Сетевые логи с категориями и ограничением частоты.

### 13.4 Сбои

Потеря снимка не ломает мир. Reliable-операции имеют ACK/timeout. Очереди ограничены. После reconnect старые token/sequence не принимаются.

### 13.5 Android

- Разрешение `INTERNET` в export preset.
- LAN discovery (T-73): приём UDP-broadcast на многих устройствах требует `WifiManager.MulticastLock` и `CHANGE_WIFI_MULTICAST_STATE`; Godot его сам не берёт — нужен плагин или только ручной IP.
- `res://data/*.json` в фильтре экспорта.

---


### Таланты и полевая сборка

TalentSession применяет события добычи и убийств на стороне хоста. Гость отправляет конечный план с ожидаемой ревизией. Хост проверяет владельца по handshake, текущую локацию, лимиты и состояние жизни. В соло используется тот же расчёт локально. Смерть в сети штрафуется после создания последствий в мире до resolve_player_death. Флаг penalized сбрасывается на базе. Сканирование возвращает только направления.

Рецепт проверяется на снимке личного инвентаря. Хост записывает результат и last_craft вместе с профилем. Клиент записывает операцию в ClientChestInventoryRecovery. Если при повторном входе идентификатора в журнале нет, приоритет имеет инвентарь хоста. Время неподвижности и прерывание сборки проверяет владелец. Снимок предметов остаётся частью действующей доверительной модели кооператива.

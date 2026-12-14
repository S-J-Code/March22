# March22 — Сетевой кооператив: архитектура и план (v3)

> **Статус на 2026-12-11:** реализованы фазы A–B и задачи T-40, T-41, T-50…T-53. Текущий `PROTOCOL_VERSION = 26` (T-55 добавил sneaking в player pose и sound event payload); T-31, T-32, T-33, T-34, T-35 и T-36 внедрены. T-34/T-35/T-36 проверены пользователем в двух локальных экземплярах. T-54 в работе: host-issued prop IDs, prop spawn/state/remove, клиентский `request_drop` и `request_flare_drop` через хост, pickup request с requested_count + offer/commit с ACK `accepted_count`, host выдаёт максимум запрошенное количество, синхронизация остатка стека и корректные сообщения полного/частичного/нулевого подбора. Пользователем подтверждены: клиентское попадание лазером и убийство врагов; открытие corpse loot snapshot; успешный перенос предметов из трупа; отрисовка клиентского файера после броска. Пользователь подтвердил перенос предметов клиентом из трупа и отображение клиентского файера. Добавлена live-рассылка corpse snapshot при каждом изменении host-owned loot; ожидается runtime-проверка обновления открытых окон у всех участников и авто-закрытия пустого трупа. Пользователь подтвердил перенос предметов клиентом из трупа и отображение клиентского файера. Добавлена live-рассылка corpse snapshot при каждом изменении host-owned loot; ожидается runtime-проверка обновления открытых окон у всех участников и авто-закрытия пустого трупа. Синхронизация файера доработана: клиент получает фактическое host-generated burn_left при spawn, локально интерполирует countdown, фаза мерцания вычисляется детерминированно от оставшегося времени; при выгорании хост рассылает финальный lit=false prop_state, клиент превращает реплику в потухший маркер вместо удаления. Ожидается двухпроцессная проверка длительности/мерцания/постоянного маркера, reconnect recovery, capacity edge cases и завершение D-18 corpse loot. Последний проход T-54 также восстановил query-only hitboxes для клиентского прицеливания и интерактивность клиентских трупов; клиентский выброс горящего файера также переведён на host-authoritative RPC; требуется двухпроцессная runtime-проверка.
> **Базовая сверка:** commit `51a8642`; последующие изменения T-54 отражены в соответствующих разделах и истории протокола. Раздел «как есть» описывает фактическую реализацию, раздел «как должно быть» — целевую. Где они расходятся, это помечено явно.
> **Следующий шаг:** фаза **B+** (§14, T-31…T-39) — исправления по аудиту. После неё T-54.
> **Цель:** кооператив на 2–4 игрока (хост = игрок, позже dedicated). Одиночная игра остаётся рабочей и не меняет поведение.
> **Аудитория:** архитектор и агенты-исполнители. Каждая задача `T-xx` (§14) самодостаточна.

#

**Локальный сетевой тест на одном ПК:** по умолчанию экземпляры используют стабильный `user://network_identity.cfg`. Для второго экземпляра можно передать user argument `--network-instance client2` (в Godot Run Instances указывать как `-- --network-instance client2`); он будет использовать отдельный `user://network_identity_client2.cfg` и сгенерирует собственный UUID. Environment variable `MARCH22_NETWORK_INSTANCE_ID=client2` также поддерживается как fallback. Защита `duplicate_player` не отключается. Переменную задавать только тестовому JOIN-экземпляру; HOST запускается без неё.
## Что изменено в v3 по сравнению с v2

- Статус и шапка приведены к реальности (v2 называл себя «реализация не начата» и «заменяющим» сам себя).
- §2 ADR-3 и ADR-12 пересмотрены по фактической реализации: сеть сейчас в одном автолоаде `Net` + `Net.raid`; удалённые игроки — отдельный визуальный `NetworkPlayerAvatar`, а не `PlayerController` в режиме `REMOTE`.
- §3/§4: убрано «оптимистичное копание» — по T-41 клиент применяет только подтверждённый commit.
- §5: исправлены ссылки на несуществующие задачи (T-03, T-30) и неверные (T-02, T-05); добавлен столбец статуса.
- **§5.2 (новое): найденные дефекты текущего кода D-01…D-19** и задачи на их исправление.
- §6: описан фактический API (`host_session`, `join_session`, порт `2456`), исправлено описание каналов ENet, каталог сообщений приведён к реальным RPC, добавлена история версий протокола.
- §7: исправлена семантика барьера (`in_barrier` не должен включаться на ready-check).
- §14: добавлена фаза B+ (T-31…T-39), уточнены зависимости T-43/T-54.

---

## 0. Как пользоваться документом

### 0.1 Правила исполнителя

1. **Одна задача — один коммит.** После коммита проект запускается, одиночная игра ведёт себя как раньше.
2. **Игровой код не знает про ENet.** Сеть доступна только через автолоад `Net` (и его дочерние модули, если они будут выделены, см. ADR-3).
3. **Режим проверяем через `NetUtil`** (`is_offline()`, `is_client()`, `is_authority()`) либо через `Net.mode`. Не через `multiplayer.*` напрямую в игровом коде.
4. **В режиме OFFLINE поведение не меняется.** Любая новая ветка `if` в offline идёт по старому пути.
5. **RPC объявляются только в `Net` и его дочерних узлах** (фиксированные пути `/root/Net`, `/root/Net/Raid`, …). Сущности адресуются числом `net_id`, а не путём узла.
6. **Через RPC передаём только примитивы, `Array`, `Dictionary`, `Packed*Array`, `Vector2/3`.** Нельзя `Object`, `Resource`, `ItemData`. Предметы — через `SaveManager.serialize_slot()`.
7. **Не использовать глобальный `randf()` там, где результат должен совпасть на разных машинах.** Только `RandomNumberGenerator` с явным seed.
8. **Каждое новое сообщение добавляется в каталог §6.4**, а изменение контракта RPC — в историю протокола §6.5 с увеличением `PROTOCOL_VERSION`.
9. **Игровые RPC получают только peers из `Net.handshake_peers`.** Входящие `any_peer`-RPC от peer без handshake отбрасываются. Рассылка — через хелпер, а не голый `.rpc()` (см. D-03).
10. **Тексты интерфейса — на русском**, через `GameDB.t("KEY", "фолбэк")`.
11. **Инварианты `AGENT.txt` не нарушать:** слои физики, запрет генерации чанков при чтении, бюджет Mobile (`active_radius = 2`, без теней на массовых лампах, `MultiMesh` для мелочи).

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
| **Puppet** | Копия сущности на пире, которая не считает логику, а повторяет состояние хоста |
| **Аватар** | `NetworkPlayerAvatar` — визуальная копия чужого игрока на этом пире |
| **Барьер** | Фаза загрузки, в которой симуляция заморожена до общего commit |
| **Token** | Номер перехода между локациями; отсекает устаревшие сообщения |
| **net_id** | Целочисленный идентификатор сетевой сущности, выдаётся хостом |

---

## 1. Цели, границы, не-цели

**Входит в MVP (P0):**
- Хост создаёт сессию, до 3 друзей подключаются по IP; позже — поиск по LAN.
- Общая база, общий спуск в шахту и возврат через единый поток «Рейд» (§7): ready-check, общая загрузка, согласие на возврат.
- Все видят аватары друг друга, анимации, фонари, предмет в руке.
- Общий мир: копание, жидкости, руды, враги, лут, динамит, файеры.
- Общие станции базы, сундук, строительство, лифт и апгрейды команды.
- Личный инвентарь, статы, костюм — у владельца; профиль гостя позже хранится у хоста (T-70/T-71).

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
| ADR-8 | **Командное** (лифт, апгрейды базы, сундук, станки, Резонанс, постройки) — у хоста. **Личное** (инвентарь, XP, статы, костюм) — у владельца | Соответствует структуре `SaveManager` |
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
| XP и характеристики | Owner | Owner; XP за убийство — `enemy_kill_xp` от хоста | Профиль — хосту при переходах (T-70) |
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

## 5. Аудит кода

### 5.1 Что мешало сети и где это решено

| Файл / место | Проблема | Решение | Задача | Статус |
|---|---|---|---|---|
| `main.gd`: единственный `player`, жёсткий узел `Player` | Один игрок | Локальный `PlayerController` + `NetworkPlayerSpawner` с аватарами `RemotePlayer_<peer_id>` | T-07, T-08 | ✅ |
| `main.gd`: `_enter_location_session` | Переход локальный | Через `Net.raid.propose_transition` + барьер | T-20, T-24 | ✅ |
| `main.gd`: смерть и воскрешение | Локальные | `report_player_death` → хост → `player_death_confirmed` | T-26 | ✅ |
| `main.gd._process`: чанки только вокруг хоста | Клиент без мира | Фокус чанков по всем аватарам | T-41, T-53 | ✅ |
| `get_first_node_in_group("player")` в `HotbarUI`, `FogVisibility`, `DynamiteEntity`, `ExplosionFX` | После T-53 в группе `player` есть удалённые аватары; результат зависит от порядка дерева | Явный `Net.local_player` / `NetUtil.local_player()` | **T-36** | ❌ (D-07) |
| `PlayerController`: ввод, камера, `player_world_pos` | Завязано на единственного игрока | Удалённые игроки — отдельная сцена без этих систем (ADR-12) | T-08 | ✅ |
| Копание: `queue_brush`/`apply_brush` напрямую | Изменение мира мимо хоста | `req_brush` → `brush_commit` | T-41 | ✅ (кроме динамита — D-05) |
| `melee_attack_component.gd`, `cave_mite.gd` | Бьют `target.survival` напрямую | Для удалённой цели — `Net.send_player_hit` | T-53 | ✅ |
| `world_manager.gd.apply_brush`: `randf()` | Недетерминированно | `op_seed` + `RandomNumberGenerator` | T-40 | ✅ (offline и динамит — `op_seed = -1`) |
| `world_manager.gd._apply_pending_deltas_for_chunk` | Результат зависит от порядка генерации | Клиент **воспроизводит** дельты из snapshot хоста (T-25, seed из T-40); расхождения ловит аудит | T-25, T-40, T-43 | ✅ / аудит ❌ |
| `world_manager.gd._step_liquids` | Тайминг и порядок словаря | Только хост; reliable ordered cell stream включает жидкость и образование базальта | T-42 | 🟡 runtime test |
| `world_manager.gd._spawn_chunk_enemies` | Спавн на каждом пире | Только хост, `net_id` | T-50 | ✅ |
| `enemy_base.gd`: ИИ на каждом пире | Двойная логика | `is_network_puppet` | T-51 | ✅ |
| `noise_bus.gd` | Слышат только враги этого пира | `req_noise` → хост | T-53 | ✅ |
| `sound_manager.gd` | Синглтон | Остаётся локальным; события звука — по сети | T-55 | 🟡 |
| `save_manager.gd`: один `data` на игрока и мир, неатомарная запись | Смешаны личное и общее; клиент пишет в свой слот | Изоляция клиента (T-31), затем `WorldSave` + `PlayerProfile` (T-70) | T-31, T-70 | ❌ (D-01) |
| `inventory_slot_ui.gd._drop_data` | Неатомарный перенос | Операции сундука с revision | T-23, T-60 | частично |
| `craft_recipes.gd.consume_item(inv, chest)` | Списание из двух источников | `ResourcePayment` | T-61 | ❌ |
| `base_stations_impl.gd`: таймеры в `_process` | Нужен один счётчик | Хост считает, клиенты — реплики | T-62 | ❌ |
| `weather_manager.gd` | Случайные циклы на каждом пире | Состояние ведёт хост | T-56 | ❌ |

### 5.2 Дефекты текущей реализации (аудит commit `51a8642`)

| ID | Сер. | Где | Проблема | Исправление | Задача |
|---|---|---|---|---|---|
| **D-01** | **P0, потеря данных** | `main.gd._on_shared_expedition_started` → `SaveManager.create_new_game(slot)` → `save_game()`; также `_save_all_state()` при переходах и закрытии окна | Клиент получает **имя слота хоста** и создаёт новую игру в своём `user://saves/<slot>.json`. Одиночное сохранение клиента в этом слоте **перезаписывается** миром сессии. Запись неатомарная | В CLIENT запись на диск запрещена (`SaveManager.write_enabled = false`) или идёт в отдельный слот `net_<uuid хоста>`; имя слота хоста клиент не использует. Атомарная запись: tmp → rename + `.bak` | T-31 |
| **D-02** | **P0** | `Net._rpc_handshake_request` | `NetRaid.can_join_now()` нигде не вызывается: клиент входит посреди рейда или во время ready-check. Аватар появляется у позиции хоста, мир клиент не получает | Отклонять handshake с причиной `raid_in_progress`, если хост не на базе или `raid.step != IDLE` | T-32 |
| **D-03** | **P0** | Все `broadcast_*` в `Net`, `NetRaid` | `.rpc()` уходит всем **подключённым**, включая peers без handshake (в т.ч. с неверной версией протокола до их отключения). `handshake_complete` на хосте — глобальный флаг «хоть кто-то прошёл». `_rpc_submit_player_pose`, `_rpc_request_base_chest_change`, `_rpc_request_elevator_action` проверяют только `connected_peers` | Хелпер `_send_to_ready_peers(callable, args)` с циклом по `handshake_peers`; во всех `any_peer`-RPC проверять `handshake_peers.has(sender_id)`. На хосте `handshake_complete` заменить на `not handshake_peers.is_empty()` | T-33 |
| **D-04** | **P0** | `NetUtil.in_barrier()`, `NetRaid.in_barrier()` | Возвращают `true` уже в `PROPOSED`. Хост в это время (до 45 с) отклоняет клиентские `req_brush`, `req_enemy_combat` и шум (`world_unavailable`), а сам продолжает копать и драться | Барьер = `LOADING` или `COMMITTING` (код §7.1) | T-34 |
| **D-05** | **P0, рассинхрон мира** | `dynamite_entity.gd.explode()` | На хосте вызывает `apply_brush(..., op_seed = -1, ...)` напрямую: глобальный `randf()`, без `op_id`, без `brush_commit`. У клиентов кратера нет — расходятся коллизии и навигация | Взрыв на хосте идёт через тот же путь, что T-41: `op_id`, `op_seed`, применение, рассылка `brush_commit` с `kind = "explosion"`. Offline — прежний путь | T-35 |
| D-06 | P1 | `ChunkData.chunk_version` | Версия только в памяти: не сохраняется в дельтах/snapshot и обнуляется при перегенерации чанка. Сравнение версий в `_on_network_brush_commit` даёт ложные `push_warning` после выгрузки/загрузки чанка или после snapshot | До T-43 — понизить до debug-лога. В T-43: передавать `chunk_version` в snapshot и хранить вместе с дельтами | T-43 |
| D-07 | P1 | `Net.local_player`, `NetUtil.local_player()`, `hotbar_ui.gd`, `fog_visibility.gd`, `dynamite_entity.gd`, `explosion_fx.gd` | `Net.local_player` **нигде не присваивается**, `NetUtil.local_player()` всегда идёт в фолбэк по группе. Работает только потому, что `Player` в `main.tscn` стоит раньше `NetworkPlayerSpawner` в дереве. `HotbarUI` приводит результат к `PlayerController` и получит `null`, если порядок сменится | `main.gd` присваивает `Net.local_player = player` при старте и пересоздании. Все `get_first_node_in_group("player")`, где нужен **свой** игрок, заменить на `NetUtil.local_player()`. Перебор группы для AI-целей оставить | T-36 |
| D-08 | P1 | `Net._rpc_handshake_request` | Проверяется только `PROTOCOL_VERSION`. Нет хэша `data/*.json` (генерация читает `GameDB`), версии игры/генератора, UUID, имени, лимита игроков. `DEFAULT_MAX_CLIENTS = 4` → 5 игроков | Handshake v2 (§6.2), `MAX_CLIENTS = 3` | T-32 |
| D-09 | P1 | `_rpc_submit_player_pose` / `_rpc_replicate_player_pose`, `network_player_avatar.gd` | Режим `unreliable` (не `ordered`) на канале 0, без `sequence` и времени: старый пакет может прийти после нового и откатить аватар. Интерполяция — экспоненциальный `lerp(delta*12)`, без буфера. Хост не проверяет скорость/телепорт (§8.4) | `unreliable_ordered`, канал 1, поля `seq` и `t` (серверное время); общий `SnapshotBuffer` с врагами; проверка скорости с `teleport_epoch` | T-37 |
| D-10 | P1 | `enemy_base.gd` (`received_at`), `broadcast_enemy_states` | Интерполяция по **времени получения** — сетевой джиттер превращается в рывки. Один ненадёжный пакет может нести до 512 записей-`Dictionary` (~десятки КБ): фрагментация, потеря одного фрагмента губит весь снимок | Время хоста в пакете; батчи ≤ ~1 КБ; упаковка в `PackedFloat32Array`/`PackedByteArray` вместо словарей | T-37 |
| D-11 | P1 | `Net` | Синхронизации часов нет. `server_time` в `commit_transition` — `Time.get_ticks_msec()` хоста, для клиента бессмысленен | §6.6 | T-37 |
| D-12 | P2 | `Net._rpc_request_base_chest_change`, `reject_base_chest_transaction` | Устаревший RPC с полным snapshot от клиента остался (обработчик только отклоняет). `reject_base_chest_transaction` берёт адресата из `multiplayer.get_remote_sender_id()` вне контекста RPC — работает лишь потому, что вызывается синхронно из сигнала | Удалить legacy RPC и сигнал (protocol bump); `peer_id` передавать явно | T-38 |
| D-13 | P1 | `Net._on_server_disconnected` → `leave_session()`; `main._on_network_session_ended` | После потери хоста `mode` становится `OFFLINE`, а клиент остаётся в мире сессии и дальше играет как в одиночной игре (и при D-01 сохраняет его). `_on_network_session_ended` только убирает аватары | При разрыве в CLIENT: сообщение «Соединение с хостом потеряно», выход в меню **без** сохранения мира. Вместо `multiplayer_peer = null` — `OfflineMultiplayerPeer.new()` | T-31 |
| D-14 | P1 | `Net` | Для подключившихся, но не приславших handshake peers нет таймаута — они занимают слот | Таймаут handshake 5 с → `disconnect_peer` | T-32 |
| D-15 | P1 | `tests/` | Сетевых тестов нет (`tests/net/` отсутствует), хотя DoD §15.2 их требует | Headless-тесты NetUtil/raid/кэшей + двухпроцессный smoke | T-39 |
| D-16 | P2 | `NetRaid._check_ready` | Snapshot локации идёт целиком в одном reliable RPC по каналу 0 и на больших `world_deltas` блокирует управляющий канал | `NetBlob` на отдельном канале (§6.3) | T-81 / по профилю |
| D-17 | P2 | `NetRaid.PHASE_TIMEOUT_SEC = 45` | Один таймаут на все фазы. На слабом Android загрузка шахты может не уложиться | Раздельные таймауты: PROPOSED 60 с, LOADING 90 с; прогресс загрузки продлевает таймер | T-34 |
| D-18 | P1, геймплей | T-26, T-52 | Трупы врагов и тело-двойник погибшего клиента лутаются **только на хосте**. Клиент не может вернуть свои вещи | Сетевые контейнеры трупов (как сундук: операции + revision) | T-54 / T-60 |
| D-19 | P2 | `main.gd` обработка `chest_withdraw*` | Проверить: предмет зачисляется в инвентарь клиента только после ACK, а при переполнении инвентаря остаток не теряется | Тест сценария C (§15.3) | T-38 |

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

### 6.3 Каналы

Уточнение к v2: канал 0 **не зарезервирован** Godot. ENet-пир держит свои служебные каналы отдельно, а `transfer_channel = 0` — обычный канал по умолчанию, на который сейчас попадает большинство RPC. Разные каналы нужны, чтобы упорядоченные потоки не блокировали друг друга (head-of-line). В ENet ненадёжные пакеты упорядочены относительно надёжных **на том же канале**, поэтому reliable и `unreliable_ordered` потоки нельзя смешивать на одном канале.

| Канал | Как есть | Цель |
|---|---|---|
| 0 | управление (reliable), поза игрока (`unreliable`), бой, смерть, сундук, лифт, враги spawn/despawn/died | управление и события (reliable) |
| 1 | `enemy_states` (`unreliable_ordered`) | потоки состояния: поза игроков + враги + props (`unreliable_ordered`) |
| 2 | `req_brush` / `brush_commit` / `brush_rejected` (reliable) | операции мира (reliable) |
| 3 | `req_noise` (`unreliable`) | ненадёжные одиночные события (шум) |
| 4 | — | крупные блоки `NetBlob` (reliable), диффы жидкостей — отдельный канал 5 |

При добавлении каналов проверить, что `create_server`/`create_client` не ограничивают число каналов (параметр `max_channels`) на версии Godot 4.7 проекта.

### 6.4 Каталог сообщений (фактические RPC, protocol 26)

Направления: C — клиент, H — хост. «все» = все peers с handshake (после T-33).

| Сообщение (RPC) | Направление | Канал / режим | Содержимое |
|---|---|---|---|
| `_rpc_handshake_request` / `_rpc_handshake_response` | C→H / H→C | 0 reliable | версия / accepted, версия, причина |
| `_rpc_shared_expedition_start` | H→все | 0 reliable | slot, seed (**см. D-01**) |
| `_rpc_submit_player_pose` / `_rpc_replicate_player_pose` | C→H / H→все | 0 `unreliable` (**D-09**) | позиция, yaw, фонарь, moving, `equipped_tool`, `sneaking` |
| `_rpc_report_player_death` | C→H | 0 reliable | позиция, location, level, сериализованный инвентарь |
| `_rpc_player_death_confirmed` / `_rpc_player_death_owner_committed` / `_rpc_player_death_report_rejected` | H→все / H→owner / H→owner | 0 reliable | peer_id, позиция, location, level / peer_id / причина |
| `_rpc_player_hit` | H→owner | 0 reliable | урон целостности, шанс пробоины, отталкивание, тексты |
| `_rpc_base_chest_snapshot` | H→все | 0 reliable | снимок сундука, revision |
| `_rpc_request_base_chest_transaction` / `_rpc_base_chest_transaction_result` | C→H / H→C | 0 reliable | `{type: chest_slot_move \| chest_withdraw \| chest_withdraw_one, …, revision}`, request_id / accepted, снимок, revision, причина |
| `_rpc_request_base_chest_change` / `_rpc_base_chest_transaction_rejected` | C→H / H→C | 0 reliable | **legacy, только отказ; удалить в T-38** |
| `_rpc_request_elevator_action` / `_rpc_elevator_state` | C→H / H→все | 0 reliable | `step \| unlock \| descend \| return`, value / выбранный и максимальный уровень |
| `_rpc_enemy_spawn` / `_rpc_enemy_despawn` | H→все | 0 reliable | net_id, enemy_id, spawn_key, позиция, yaw / net_id, причина |
| `_rpc_request_enemy_snapshot` / `_rpc_enemy_snapshot` | C→H / H→C | 0 reliable | — / ≤512 записей |
| `_rpc_enemy_states` | H→все | 1 `unreliable_ordered` | sequence + записи: net_id, позиция, velocity, yaw, state, `attack_winding_up`, `health`, `max_health` |
| `_rpc_request_enemy_combat` / `_rpc_enemy_combat_result` | C→H / H→C | 0 reliable | тип атаки, payload, request_id / accepted, причина |
| `_rpc_enemy_damaged` | H→все | 0 reliable | net_id, урон, направление, точка, тип, crit, HP, max HP |
| `_rpc_request_laser_shot` / `_rpc_laser_shot` | C→H / H→все (кроме инициатора) | 3 `unreliable` | мировая позиция дула, нормализованное направление; только косметический болт и impact FX, без урона |
| `_rpc_enemy_died` / `_rpc_enemy_kill_xp` | H→все / H→owner | 0 reliable | net_id, тип, spawn_key, позиция, yaw, dismembered / enemy_id, XP |
| `_rpc_request_corpse_snapshot` / `_rpc_corpse_snapshot` | C→H / H→C | 0 reliable | corpse_key, request_id / item_id/count/meta по слотам, revision |
| `_rpc_request_corpse_transaction` / `_rpc_corpse_item_offer` / `_rpc_corpse_item_commit` / `_rpc_corpse_transaction_result` | C→H / H→C / C→H / H→C | 0 reliable | take_slot + revision + request_id / предложение item_id/count/meta / accepted_count / итоговый snapshot, revision, причина |
| `_rpc_request_drop` | C→H | 0 reliable | item_id, count, meta, позиция, скорость, request_id; хост валидирует peer/avatar/distance/item и создаёт host-issued prop |
| `_rpc_request_flare_drop` | C→H | 0 reliable | позиция, скорость, оставшееся время горения, lit, request_id; хост валидирует peer/avatar/distance/скорость и создаёт flare с host-issued prop ID |
| `_rpc_request_noise` | C→H | 3 `unreliable` | позиция, noise_id, множитель (rate limit 25 мс per noise type) |
| `_rpc_request_sound_event` / `_rpc_sound_event` | C→H / H→все (кроме инициатора) | 3 `unreliable` | позиция, whitelist sound_id, sneaking; per-peer/per-sound throttle |
| `_rpc_request_brush` / `_rpc_brush_commit` / `_rpc_brush_rejected` | C→H / H→все / H→C | 2 reliable | операция, request_id / op_id, op_seed, параметры, `chunk_versions`, добыча и drops / request_id, причина |
| `_rpc_request_chunk_checksum` / `_rpc_chunk_checksum` | C→H / H→C | 0 reliable | координата; хост отвечает `chunk_version` и SHA-256 checksum canonical arrays; при mismatch клиент запрашивает snapshot |
| `_rpc_request_chunk_snapshot` / `_rpc_chunk_snapshot` | C→H / H→C | 0 reliable | координата чанка; хост проверяет ready peer и выдаёт Dictionary snapshot (coord, seed/generator version, `chunk_version`, arrays, SHA-256 checksum по последовательной конкатенации density/material/liquid type/liquid level) |
| Raid: `_rpc_set_ready`, `_rpc_ready_state`, `_rpc_begin_loading`, `_rpc_load_result`, `_rpc_load_progress`, `_rpc_commit_transition`, `_rpc_abort_transition` | §7 | 0 reliable | token, состояние готовности, snapshot локации, spawn data / прогресс загрузки |

**Запланированные (не реализованы):** `ping/pong` (T-37), `vitals` (P1), `chunk_audit` и автоматическое восстановление mismatch (T-43; protocol 23 checksum audit RPC добавлен: host отвечает canonical checksum/version, client при mismatch запрашивает snapshot; periodic audit scheduler подключён (до 4 активных чанков каждые 8 секунд), повторная проверка идёт следующим циклом audit), `liquid_diff` (T-42), `station_action`, `req_build/build_spawned` (T-62), `progression_state`.

### 6.5 История протокола

| Protocol | Задача | Изменение |
|---|---|---|
| 1–2 | T-04…T-24 | handshake, поза, сундук, рейд |
| 3 | T-25 | snapshot локации в `begin_loading` |
| 4 | T-26 | `report_player_death` с инвентарём, подтверждения смерти |
| 5–8 | T-40…T-51 | **уточнить по `git log`** и заполнить |
| 9 | T-52, T-53 | бой с хостом, `enemy_damaged`, `player_hit`, `req_noise`. В v2 обе задачи указали 9 — проверить, был ли промежуточный номер |
| 10 | T-32 | handshake v2: handshake request теперь Dictionary (protocol, game/generator version, data hash, UUID, name); policy/timeout; игровые RPC T-33 — только handshake peers |
| 11 | T-34 | Раздельные таймауты PROPOSED 60 с / LOADING 90 с; reliable `load_progress` от клиента продлевает загрузку |
| 12 | T-35 | Сетевой динамит отправляет `kind = explosion` в brush pipeline; хост применяет кратер с host `op_seed` и рассылает `brush_commit` |
| 13 | T-54 | Host-issued prop IDs, prop spawn/state/settled/remove, pickup offer/commit, corpse snapshot/transaction groundwork |
| 14 | T-54 | Corpse loot item offer/commit: host reserves slot, client grants locally with request_id dedupe, ACK accepted_count; host consumes only ACKed count; reservation clears on ACK or peer disconnect |
| 15 | T-54 | Клиентский выброс предмета через `_rpc_request_drop`; хост валидирует запрос, создаёт prop с host-issued net_id и рассылает `prop_spawn`; исправлены сообщения и синхронизация остатка стека при pickup |
| 16 | T-54 | Клиентский лазер передаёт проверяемую позицию дула; клиентские враги сохраняют query-only hitbox для прицеливания; клиентские трупы остаются интерактивными через `lootable_corpses` и host-owned corpse snapshot/transactions |
| 17 | T-54 | Клиентский выброс горящего файера через ЛКМ/сброс горящего файера через смену слота отправляет `request_flare_drop`; хост проверяет peer, позицию, скорость и время горения, создаёт flare с host-issued `net_id` и рассылает `prop_spawn` |
| 18–19 | T-54.9 | Промежуточные версии протокола, уже отражённые в `PROTOCOL_VERSION`; отдельные записи истории отсутствовали в документе |
| 20 | T-55 | Репликация визуального лазерного болта: клиентский запрос проходит host validation и ретранслируется всем, кроме инициатора; выстрел хоста рассылается клиентам. Урон остаётся в T-52 host-authoritative combat |
| 21 | T-42 | Reliable ordered `liquid_cells` stream: host-authoritative cell state carries density, material, liquid type and level; clients apply without running liquid simulation. Dedicated channel 3. |
| 22 | T-43 | Snapshot RPC transport и запрос snapshot при первичной загрузке CLIENT чанка. |
| 23 | T-43 | Добавлен lightweight checksum/version audit RPC; mismatch инициирует запрос полного snapshot. |
| 24 | T-60.4 | Exact-count world pickup: клиент передаёт requested_count, host ограничивает offer, partial remainder остаётся у prop. |
| 25 | T-54.9 | Host-owned dynamite/flare prop snapshots и синхронизация состояния сетевых предметов. |
| 26 | T-55 | Сетевой player pose и one-shot sound events передают sneak state для правильной громкости/анимации; несовместимые версии отклоняются handshake. |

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
- Хост увеличивает `token`, отмечает себя ready, рассылает `ready_state`. Ожидаемые участники — `handshake_peers` на момент предложения.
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

- Таймауты раздельные (D-17): PROPOSED 60 с, LOADING 90 с с продлением по прогрессу.
- `load_failed` → abort, все восстанавливают предыдущую локацию из checkpoint.
- Клиент пропал во время загрузки — удаляется из барьера, остальные продолжают.
- Выход клиента удаляет его аватар и готовность.
- **Выход хоста:** клиент выходит в меню с сообщением, **без сохранения** мира сессии (D-13). Host migration вне MVP.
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

Seed и `GENERATOR_VERSION` фиксируются в сессии и сверяются в handshake (T-32). Клиент генерирует базовый чанк сам только при совпадении seed, версии генератора и `data_hash`; иначе — snapshot (T-43). Одинаковый seed сам по себе не гарантирует совпадение результата.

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

- CLIENT запрашивает snapshot при первичной загрузке чанка; запрос отмечается, marker очищается при unload и смене seed/level.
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

peer_id — временный; ключ профиля — UUID (создаётся локально, хранится хостом). Формат с `save_version` и миграцией старых одиночных сохранений. Checkpoints — при переходе, завершении рейда, выходе игрока и штатном завершении.

### 12.3 Профиль гостя (T-71)

Хост хранит профиль гостя по UUID; при повторном входе гость получает его. До T-71 личный прогресс гостя между сессиями не сохраняется — это нужно явно показать в UI («прогресс в гостях не сохраняется»).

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

## 14. План реализации

### Фаза A — фундамент (P0) — ✅ выполнена

| ID | Задача | Критерий готовности |
|---|---|---|
| T-01 | Baseline и регрессия (`docs/MULTIPLAYER_BASELINE_CHECKLIST.md`) | Одиночная игра одинакова до/после |
| T-02 | `NetUtil` и режимы | Без автолоада всё работает |
| T-04 | Сетевой lifecycle | Два процесса создают и завершают сессию |
| T-05 | Handshake (protocol) | Несовместимый клиент отклонён. Хэш данных — перенесён в T-32 |
| T-06 | Минимальное меню | Подключение из UI |
| T-07 | Спавнер и аватары | Хост видит peers; disconnect удаляет аватар |
| T-08 | Локальный игрок + удалённый аватар (ADR-12) | Управление только локальным |
| T-09 | Репликация позы | Второй игрок виден. Буфер/sequence — перенесены в T-37 |
| T-10 | Визуальное состояние | Фонарь, предмет в руке, анимация |

### Фаза B — общая локация (P0) — ✅ выполнена

| ID | Задача | Критерий готовности |
|---|---|---|
| T-20 | Единый API перехода | Offline переходы не меняются |
| T-21 | Snapshot базы | Совпадают станции/сундук |
| T-22 | Командные объекты (лифт) | Действие видно всем |
| T-23 | Транзакции сундука | Нет дюпа/потери (deposit — T-60) |
| T-24 | Ready-check и барьер | Все переходят вместе; timeout не зависает |
| T-25 | Snapshot локации | Сохранённые изменения и сущности совпадают после загрузки |
| T-26 | Смерть и наблюдатель | Смерть одного не ломает сессию |

Граница T-25: только начальное состояние локации; live-репликация — фаза C.

### Фаза B+ — исправления по аудиту (P0/P1) — **в работе, до T-54**

| ID | Задача | Дефекты | Изменения | Критерий готовности |
|---|---|---|---|---|
| **T-31** | Изоляция сохранений клиента и потеря хоста | D-01, D-13 | `SaveManager.write_enabled` (false в CLIENT), клиент не использует слот хоста; атомарная запись; при `server_disconnected` — меню без сохранения; `OfflineMultiplayerPeer` | Подключение к хосту, рейд, закрытие окна, обрыв — одиночный слот клиента побайтно не изменился |
| **T-33** | Рассылка только готовым peers | D-03 | `_send_to_ready_peers`, `_is_ready_sender`, все `broadcast_*` и `NetRaid` | Peer с неверной версией не получает ни одного игрового RPC; его pose/chest/elevator игнорируются |
| **T-32 ✅** | Handshake v2 и политика входа | D-02, D-08, D-14 | §6.2: data hash, game/generator version, UUID, имя, `MAX_CLIENTS = 3`, отказ при рейде/переходе, таймаут 5 с. Protocol 10 | Вход в идущий рейд отклонён с текстом; разные `data/*.json` отклонены; 5-й игрок не входит |
| **T-34 ✅** | Семантика барьера и таймауты | D-04, D-17 | §7.1, раздельные таймауты PROPOSED 60 с / LOADING 90 с, прогресс загрузки продлевает таймер; protocol 11 | На ready-check клиент копает и стреляет; на загрузке — нет |
| **T-35** | Динамит через `brush_commit` | D-05 | `kind = "explosion"`, `op_seed` хоста; protocol 12 | Кратер одинаков у хоста и клиента; offline без изменений |
| **T-36** | `Net.local_player` и группы | D-07 | Присвоение в `main.gd`; замена `get_first_node_in_group` в hotbar/fog/dynamite/explosion_fx | grep не находит `get_first_node_in_group("player")` вне `NetUtil`; HUD/туман корректны при любом порядке узлов |
| T-37 | Поза v2, SnapshotBuffer, часы | D-09, D-10, D-11 | §6.6, §8.3, батчи ≤1 КБ, время хоста в снимках. Protocol 13 | Плавные аватары и враги при RTT 100 мс, jitter 30 мс, потерях 5% |
| T-38 | Чистка legacy | D-12, D-19 | Удалить `_rpc_request_base_chest_change`; явный `peer_id` в reject; тест withdraw при полном инвентаре | Нет legacy RPC; предметы не теряются |
| T-39 | Сетевые тесты | D-15 | `tests/net/`: NetUtil без автолоада, raid state machine, кэши request_id, валидация handshake; скрипт двухпроцессного smoke | Тесты запускаются headless в CI/локально |

Порядок: **T-31 ✅ → T-33 ✅ → T-32 ✅ → T-34 ✅ → T-35 ✅ → T-36 (runtime smoke)**, затем T-54. T-37…T-39 — параллельно, но T-39 желательно начать первым (тесты для остальных).

### Фаза C — мир и PvE (P0)

| ID | Задача | Статус | Критерий готовности |
|---|---|---|---|
| T-40 | Seed и brush RNG | ✅ | Операция воспроизводима; offline без изменений |
| T-41 | Host-authoritative копание | ✅ | Клиент не выдаёт ресурсы сам |
| T-42 | Жидкости на хосте | 🟡 Реализовано, ждёт runtime-проверки | HOST-only клеточный автомат; надёжный упорядоченный поток финальных значений клеток (плотность, материал, тип и уровень жидкости); клиенты применяют состояние без симуляции; OFFLINE сохраняет прежний тик |
| T-43 | Snapshot и аудит чанков (+ `chunk_version` в snapshot, D-06) | 🟡 Код реализован; runtime/persistence проверки открыты | Mismatch исправляется и подтверждается повторным audit; версии сохраняются с дельтами |
| T-50 | Host spawn/despawn врагов | ✅ | Враги совпадают у всех |
| T-51 | Enemy puppet | ✅ | Нет двойных атак, движение плавное |
| T-52 | Host combat | ✅ | Урон и лут начисляются один раз |
| T-53 | Сетевой NoiseBus, удалённые цели | ✅ | Враг реагирует на всех |
| T-54 | Props, pickup, лут трупов (D-18) | 🟡 В работе | Host-issued prop IDs; `prop_spawn/state/remove`; client drop через host-validated `request_drop`; pickup offer/commit с ACK accepted_count; сообщения отражают полный/частичный/нулевой подбор; host sync оставшегося count; corpse snapshot/transaction и item offer/commit; остаются runtime tests, reconnect recovery и capacity edge cases |
| T-55 | Звук и FX | 🟡 Код исправлен в audit branch; runtime pending | Host relay, per-event throttles, source-scoped cooldowns, remote enemy voice, tool loop occlusion, crouch pose/footstep mix, dynamite fuse/boom/damage and authoritative Dread spawn are patched; two-instance verification still open |
| T-56 | Погода и события уровня | ❌ | Состояние совпадает |

Подробности реализованных T-40…T-53 — в §9.2, §10.1–10.3 и в истории коммитов; ручные сценарии проверки — §15.4.

### Фаза D — прогрессия и качество (P1/P2)

| ID | Задача | Критерий готовности |
|---|---|---|
| T-60 | Inventory transaction layer (deposit, split, merge) | Нет частичных транзакций; T-60.1/60.2: local atomic split + exact amount context menu; T-60.3: partial local corpse loot transfer and exact-count network corpse UI; T-60.4: exact quantity world pickup in OFFLINE/HOST/CLIENT, requested_count carried in protocol 24, host offer capped to requested count, partial prop remainder preserved. Container deposit quantity workflow remains next |
| T-61 | Крафт и `ResourcePayment` | Ресурс не расходуется дважды |
| T-62 | Станки и постройки | Одинаковая прогрессия |
| T-70 | `WorldSave` + `PlayerProfile` | Хост восстанавливает мир и профили |
| T-71 | Профиль гостя по UUID | Повторный вход получает профиль |
| T-72 | Debug overlay | Сбои диагностируются |
| T-73 | LAN discovery (с учётом §13.5) | Игры находятся; ручной IP остаётся |
| T-80 | Headless server | Authority запускается без UI |
| T-81 | Reconnect/late join + `NetBlob` (D-16) | Безопасное возвращение |
| T-82 | Interest management | 4 игрока держат целевой FPS/трафик |

---

## 15. Тестирование и Definition of Done

### 15.1 Уровни тестов

1. Unit/headless: сериализация, NetUtil без автолоада, кэши `request_id`, валидация, хэш чанка, SnapshotBuffer, state machine рейда.
2. Регрессия одиночной игры (`MULTIPLAYER_BASELINE_CHECKLIST.md`).
3. Два процесса: handshake, спавн, движение, disconnect.
4. 3–4 игрока: одновременные запросы, переходы, бой, pickup, сундук.
5. Сетевые условия: RTT 50/100/200 мс, jitter, потери, кратковременный разрыв.
6. Mobile: активный радиус и графический бюджет не ухудшились — на устройстве.

### 15.2 Definition of Done

- Проект запускается на Godot 4.7 без parse/runtime/RPC ошибок.
- Одиночный smoke checklist пройден.
- Добавлен тест в `tests/net/` или ручной сценарий в §15.4.
- Описано поведение OFFLINE/HOST/CLIENT.
- Каталог §6.4 и история протокола §6.5 обновлены при изменении RPC.
- Один коммит — одна логическая задача.
- Нет временных debug prints, секретов, локальных путей.

### 15.3 Базовые ручные сценарии

**A — соединение:** хост на порту 2456; клиент по LAN IP; handshake; отключение клиента — хост работает. Неверный порт, другая версия протокола, другой `data/*.json` (после T-32), заполненная сессия (5-й клиент получает `connection_failed`).

**B — аватары:** оба на базе двигаются, прыгают, включают фонарь, меняют предмет. Аватар не принимает ввод, не включает камеру, не меняет глобальные shader-параметры. RTT 100 мс.

**C — атомарность:** два клиента одновременно берут один слот сундука — успех у одного. Повтор `request_id` не создаёт дюп. Withdraw при полном инвентаре — предмет не теряется.

**D — переход:** один не ready — переход не стартует, при этом **оба могут копать** (T-34); оба ready — загрузка и commit; задержка клиента — timeout/rollback.

**E — сохранения (T-31):** запомнить хэш `user://saves/slot_1.json` клиента; подключиться, пройти рейд, вернуться, закрыть окно; затем убить хост посреди рейда. Хэш файла клиента не изменился.

**F — вход в рейд (T-32):** хост в шахте; клиент подключается — получает «Рейд уже идёт».

### 15.4 Сценарии реализованных задач фазы C

**T-41:** два процесса в шахте; клиент бурит породу и руду, бьёт киркой, сбрасывает шлак — изменения террейна одинаковы, добыча и списания у владельца только после commit. Отказ при неверном инструменте/дальности; повтор `request_id` без повторного копания; offline-копание и загрузка старых `world_deltas`.

**T-42:** в OFFLINE вода и лава продолжают течь как прежде; в HOST/CLIENT только хост рассчитывает течение; клиент получает изменения жидкости и базальта; проверить воду, лаву, контакт воды с лавой, удаление жидкости при копании/засыпке, воздействие лавы на игроков, переход OFFLINE после сетевой сессии; проверить непрерывность после нескольких минут и при нескольких активных чанках. Поток клеток использует reliable ordered RPC, отдельный канал 3; он не зависит от unreliable snapshots.

**T-50:** враги видны обоим; появляются в новых чанках у обоих; при выгрузке чанка хостом удаляются у клиента те же `net_id`; повторный вход в шахту восстанавливает врагов из snapshot; offline-частота спавна не меняется.

**T-51:** враг преследует игрока одинаково плавно на обеих машинах; клиентский контакт не убивает врага, не запускает AI, не толкает игрока; клещ, нетопырь, слепыш; idle/chase/attack; краткая потеря пакетов; offline без изменений.

**T-52:** лазер, кирка, огонь клиента — урон только через хост, HP меняется один раз, смерть и труп у обоих, XP — убившему; повтор `request_id`, cooldown, неверный инструмент; динамит клиента симулирует хост (кратер — через T-35); offline без изменений.

**T-53:** клиент шумит — шумочувствительный враг (Pale Crawler) идёт к нему, а не к хосту; атака по удалённому аватару уменьшает целостность только у владельца; область чанков вокруг удалённого клиента грузится независимо от расстояния до хоста.

**T-54 (props/pickup):** хост выбрасывает предмет — клиент видит; клиент выбрасывает предмет — хост и остальные клиенты видят ровно один prop; клиент бросает горящий файер ЛКМ — отрисовка файера подтверждена пользователем; отдельно проверить идентичность net_id и синхронизацию горения на хосте и клиенте; повторный `request_drop` не создаёт дубликат; pickup с полным инвентарём не списывает prop и показывает «Нет места»; pickup с частичной вместимостью списывает только `accepted_count` и синхронизирует остаток стека; полный pickup удаляет prop у всех; ожидание сетевого ответа не показывает ошибку места; offline-выброс и подбор не меняются.

**T-55 (laser visuals):** HOST→CLIENT и CLIENT→HOST/другие CLIENT проверены пользователем: летящий болт и искры видны, дубли у стрелявшего нет, урон начисляется один раз через T-52; OFFLINE не затронут. Потеря косметического unreliable-пакета не влияет на бой.

**T-55 (tool loops and pickaxe FX):** проверить HOST и CLIENT в обе стороны: включение бура/огнемёта запускает позиционный loop у остальных; звук следует за аватаром; выключение инструмента и смерть останавливают loop; короткое включение/выключение не оставляет звук зацикленным. Для кирки проверить подтверждённый удар по породе/руде и твёрдой породе: остальные видят соответствующие осколки/искры, инициатор не получает дубль; OFFLINE-эффекты остаются прежними.\n\n**T-54 (combat/corpses):** пользователь подтвердил, что клиент попадает лазером по врагам и убивает их; клиент открывает corpse loot window, получает snapshot и успешно забирает предметы. Host-side loot mutation увеличивает revision и рассылает актуальный snapshot всем готовым клиентам; открытое сетевое окно принимает только неустаревшие revision и закрывается, когда труп пуст. Требуется runtime-проверка live-обновления окон. Для flare: spawn snapshot передаёт фактическое случайное время горения хоста; клиент интерполирует countdown, мерцание использует фазу от burn_left; при выгорании хост передаёт `lit=false` state с финальной позицией, клиент сохраняет реплику как потухший маркер. Требуется проверить совпадение длительности и мерцания, появление маркера на обеих сторонах, затем reconnect recovery и D-18 для тела-двойника.

---

## 16. Перед каждой задачей

- Сверить API Godot 4.7: аннотации `@rpc`, каналы, жизненный цикл ENet, готовность сцены.
- Пути RPC одинаковы на хосте и клиенте (`/root/Net`, `/root/Net/Raid`); новые дочерние модули создаются в `_ready()` с фиксированными именами.
- Проверить сериализацию слотов, данных чанков, жидкостей и сохранений по реальным функциям.
- Не реализовывать большие разделы одним коммитом.
- T-54.9: обработчики сетевых событий выносятся из `main.gd` в узкие `RefCounted`-модули с делегированием из прежних callback; при переносе сохраняются авторитетность хоста, проверки и OFFLINE-поведение. Уже выделены world props, pickup/corpse transactions, lifecycle/session, elevator, noise, enemy replication, host combat events и player death events. В `main.gd` ещё остаются сетевые обработчики raid/transition, brush commits и base chest; требуется финальный аудит границ модулей и runtime-проверки.

---

## 17. Риски и открытые решения

| Риск | Решение | Когда |
|---|---|---|
| Клиент портит своё одиночное сохранение | Запрет записи в CLIENT, атомарная запись | T-31 ✅ |
| Owner-authoritative движение допускает ложную позицию | Проверка скорости с `teleport_epoch`; при проблеме — host-authoritative | T-37 |
| Генерация чанков расходится между платформами | Snapshot канонических чанков и аудит; при частом mismatch — генерация только на хосте | T-43 |
| Террейн расходится от динамита | Через `brush_commit` | T-35 |
| Крупные RPC блокируют управление | Лимиты, `NetBlob`, отдельный канал | T-37, T-81 |
| Монолит `network_manager.gd` растёт | Выделять модули при росте (ADR-3) с увеличением protocol | после T-54 |
| `get_first_node_in_group` зависит от порядка дерева | `Net.local_player` | T-36 |
| Хост пропал — сессия завершается | Корректный выход клиента; migration позже | T-31 / P2 |
| Godot RPC не защищает от читов | Friend-only MVP, авторитетные результаты на хосте | Всегда |

---

## 18. Поручение агенту на следующий PR

> Изучи `docs/MULTIPLAYER_NETWORK_ARCHITECTURE.md` (§5.2, §12.1, §14 фаза B+), `AGENT.txt`, `scripts/main.gd`, `scripts/save/save_manager.gd`, `scripts/networking/network_manager.gd`. Реализуй **только T-31**: в режиме CLIENT `SaveManager` не пишет на диск и не использует имя слота хоста; `save_game()` пишет атомарно (tmp → rename, `.bak`); при `server_disconnected` клиент выходит в меню с сообщением «Соединение с хостом потеряно» без сохранения мира; вместо `multiplayer_peer = null` используй `OfflineMultiplayerPeer`. Offline-поведение не меняется. Проверь сценарий E (§15.3) и одиночный checklist. Сообщи изменённые файлы и SHA коммита. Один коммит — одна задача.


### T-60.6 — аудит WorldPickup API после requested_count (2026-12-13)
- Проверен базовый `scripts/items/world_pickup.gd`: актуальная сигнатура `try_pickup(inv, requested_count = -1)` сохраняет старое поведение полного подбора при default/неположительном count и ограничивает сетевой/локальный запрос количеством prop.
- Проверен override `WreckPickup` в `scripts/surface/surface_anomaly_spawner.gd`: сигнатура совпадает с базовой и параметр `requested_count` передаётся в `super.try_pickup(inv, requested_count)`; UID помечается завершённым только после успешного подбора.
- По известным наследникам override mismatch, аналогичный ранее найденному parser error, не обнаружен. Godot parser/runtime не запускались; аудит статический.

### T-60.5 — аудит количества и recovery сетевого сундука (2026-12-13)

Проверены текущие пути `base_chest_window_ui.gd` и `network_base_chest.gd`:

- HOST/OFFLINE двойной клик забирает весь слот через `add_item`; при частичной вместимости остаток остаётся в сундуке. HOST «Забрать всё» использует `withdraw_all_to_inventory`.
- CLIENT вычисляет доступную вместимость локально и отправляет `chest_withdraw` с точным `count` и `revision`. Хост проверяет revision, диапазон слота, наличие источника и `0 < count <= available`, после чего удаляет ровно requested count и рассылает snapshot.
- CLIENT применяет подтверждённое количество только после ACK; повторно запросить следующий слот в take-all можно лишь после результата предыдущей операции. Депозит также списывается с исходного слота только после ACK и повторной проверки item id/count/meta.
- **Найден риск потери предметов:** клиентская вместимость вычисляется перед RPC, но инвентарь не резервирует место. Пока запрос в пути, игрок может изменить/заполнить инвентарь. Если хост уже удалил предмет, а `add_item()` на клиенте вернул остаток, код лишь `push_error`-ит; надёжного возврата остатка в authoritative сундук нет. Аналогично, локальный источник депозита может измениться, и ACK не удастся reconcile — это логируется.
- Валидация хоста защищает от неверного количества и stale revision, но не может подтвердить свободное место в личном клиентском инвентаре; capacity snapshot не является серверной гарантией.

**DoD для закрытия риска:** reservation/lock на клиентские слоты и вместимость на время pending withdraw либо recovery-протокол для фактически не принятого количества; тесты полного/частичного места, изменения инвентаря в ожидании ACK, stale revision, отказа, повторного request id и disconnect до/после commit. До этого сетевой сундук остаётся статически аудированным, но edge-case recovery не закрыт.

### T-60.5.1 — recovery частично принятого withdraw (2026-12-13)
- Клиент сохраняет индекс исходного сундукового слота в pending withdrawal. После host ACK пытается добавить предметы в инвентарь; если из-за изменившейся вместимости остаётся часть, отправляет `chest_withdraw_recovery` с актуальной revision, item ID, count, metadata и исходным слотом.
- Хост валидирует revision, индекс, item из GameDB и count; возвращает остаток в пустой слот либо объединяет совместимый стак с проверкой metadata/max_stack. При успехе выдаёт обычный ACK и broadcast snapshot.
- Это компенсирующий recovery, а не строгий двухфазный reserve: при stale revision/конфликте исходного слота recovery может быть отклонён. Runtime проверка Godot 4.7 и multiplayer не запускались.

### T-60.5.3 — fallback-слот для withdraw recovery (2026-12-13)
- Recovery больше не требует, чтобы исходный слот сундука оставался пустым или содержал тот же стак. Хост сначала предпочитает исходный пустой слот, затем ищет совместимый стак с совпадающими metadata и свободной ёмкостью, затем резервирует первый свободный слот.
- Это снижает вероятность отказа восстановления при конкурентном изменении исходного слота. Если сундук заполнен/конфликтен, recovery всё ещё может быть отклонён; клиентский pending UI и полноценная блокировка инвентаря пока не реализованы. Godot 4.7 parser и multiplayer runtime не запускались.

### T-60.5.4 — deposit validation and client source-slot guard (2026-12-13)
- Host deposit теперь ограничивает количество `item.max_stack`; non-stackable предметы принимаются только count=1, а stackable предметы с non-empty metadata — только count=1. Это предотвращает недопустимое переполнение/слияние metadata-стаков через клиентский запрос.
- Клиентское окно сундука предоставляет проверку pending deposit source. Повторный drag из того же исходного слота в сундук блокируется, пока предыдущий deposit ждёт ACK, снижая риск повторной отправки и локального изменения источника через тот же UI-путь.
- Это UI-guard, а не полноценная блокировка всех способов изменения инвентаря: hotbar/контекстные операции и disconnect требуют дальнейшей проверки. Godot 4.7 parser и multiplayer runtime не запускались.

### T-60.5.5 — нормализация количества client deposit (2026-12-13)
- `InventorySlotUI` теперь отправляет в host transaction уже вычисленный `source_count` и копию той же `source_meta`, которые сохраняются в pending reconciliation. Это согласует payload с количеством, проверенным перед отправкой, включая equipped/single-slot предметы с локальным count=0 (нормализуются в 1), и устраняет расхождение между отправленным count и локально ожидаемым moved_count.
- Deposit остаётся optimistic по времени: исходный предмет локально не удаляется до ACK. Pending source guard закрывает повторный drag через сундук, но другие UI/игровые пути изменения слота ещё не зарезервированы централизованно. Parser/runtime тесты не запускались.

### T-60.5.6 — idempotency cache для сундуковых транзакций (2026-12-13)
- Хост хранит обработанные request ID отдельно для каждого peer, возвращает cached outcome при повторном ID и не применяет операцию второй раз. Кэш ограничен последними 128 записями на peer.
- `_base_chest_processed_request_ids` инициализирован в main; кеширование происходит после завершения транзакции и перед отправкой результата. Это защита от повторного RPC в рамках текущего runtime. После рестарта хоста кэш сбрасывается; длительная exactly-once гарантия и проверка peer lifecycle остаются отдельными задачами. Godot 4.7 parser/runtime не запускались.


### T-60.5.7 — host chest request-cache lifecycle (2026-12-13)
- `_base_chest_processed_request_ids` теперь очищает запись peer при `Net.peer_left`, вместе с окончанием сетевого соединения. Cache остаётся per-peer и bounded (128 request IDs), но не хранит устаревшие ключи отключившихся клиентов до рестарта хоста.
- Это cleanup deduplication cache, не разрешение in-flight транзакций: при disconnect после host commit и до ACK клиент не получает результат/состояние своего личного инвентаря. Reconnect snapshot покажет authoritative сундук, но клиентский UI не имеет durable pending-operation journal и автоматической компенсации депозитов/withdrawals. Этот сценарий остаётся отдельным recovery gap.
- Статическая проверка обработчика `peer_left` и host cache выполнена. Godot 4.7 parser/runtime и disconnect/reconnect multiplayer test не запускались.


### T-60.5.8 — disconnect in-flight chest transaction audit (2026-12-13)
- Повторно проверен актуальный клиентский flow в `BaseChestWindowUI`: pending withdraw/deposit хранятся только в runtime Dictionary окна; host transaction result применяется по request ID, но durable journal/timeout/peer-session generation отсутствуют.
- Disconnect после host commit до ACK остаётся неоднозначным: host chest уже authoritative и будет передан через snapshot при следующем подключении, однако клиент не знает, применился ли deposit к сундуку или withdraw к личному инвентарю. Для deposit локальный источник может остаться на клиенте; для withdraw предмет может быть удалён из сундука, но не выдан клиенту. Автоматически повторять запрос небезопасно без operation ID, переживающего reconnect, и reconciliation snapshot личного инвентаря.
- Не добавлял автоматическую компенсацию: без сохранения pending операции и авторитетной проверки client inventory это может породить дублирование/потерю предметов. Recovery требует отдельного протокола с session-independent operation identity и явным состоянием «committed / rejected / unknown», а не простого resend.
- Ручной regression сценарий для T-60.5: (1) deposit предмет, разорвать связь до ACK, reconnect и проверить source+chest; (2) withdraw, разорвать связь после host commit до ACK, reconnect и проверить chest+inventory; (3) disconnect до host receive, затем reconnect; (4) повторить request ID в той же сессии; (5) stale revision/full chest при recovery. Для каждого случая фиксировать, что предмет существует ровно в одном ожидаемом месте.
- Аудит статический; Godot parser/runtime и сетевые fault-injection тесты не запускались. T-60.5 recovery при disconnect остаётся открытым.


### T-60.5.9 — проект безопасного reconnect reconciliation (2026-12-13)

**Решение: не делать blind resend и не считать snapshot сундука доказательством завершения личной транзакции.** Текущие request ID и host cache привязаны к peer/runtime; после reconnect старый результат может быть неизвестен клиенту.

#### Идентичность операции и журнал
- Каждому клиентскому профилю назначается стабильный `client_transaction_owner_id` (UUID, сохраняется в локальном профиле; не использовать ENet peer ID).
- Каждая операция получает уникальный `operation_id` (UUID) и типизированный payload: `chest_deposit` / `chest_withdraw`, source slot + item ID/count/meta для deposit либо chest slot + count для withdraw, плюс исходная chest revision.
- Клиент записывает операцию в локальный journal **до отправки RPC**. Запись хранит состояние `prepared`, `host_committed`, `owner_applied`, `resolved` и исходный слот/содержимое для сверки. Journal не очищается при обычном disconnect; удаляется только после reconciliation.
- Хост dedupe/status store индексируется `(client_transaction_owner_id, operation_id)`, а не peer ID. Для повторного operation ID хост возвращает сохранённый результат, не исполняя операцию повторно. Для гарантии после host restart нужен persistent store; простой runtime cache на 128 записей недостаточен.

#### Статусы и reconnect
- Протокол должен отвечать `unknown`, `prepared`, `committed` или `rejected` и включать operation ID, тип, фактическое количество, chest revision и snapshot/дельту authoritative сундука.
- После reconnect клиент сначала отправляет список unresolved operation ID и свой журналируемый исходный inventory state/идентификатор профиля; хост отвечает статусами. Только после этого UI разрешает повторные операции.
- `unknown` не означает «безопасно повторить»: клиент сверяет source slot и authoritative chest; если доказать исход невозможно, операция остаётся unresolved и показывается явный recovery prompt, а не автоматический transfer.

#### Предлагаемая транзакционная последовательность
1. `prepare`: клиент фиксирует operation ID и блокирует локальный source slot (deposit) либо выбранную вместимость (withdraw); хост проверяет revision/предмет/количество и резервирует chest slot/count, не меняя окончательное содержимое.
2. `prepared` ACK содержит token, фактическое количество и lease/deadline. Операция не принимается повторно под другим ID.
3. `commit`: клиент применяет локальную сторону идемпотентно по operation ID и подтверждает `owner_applied`; для deposit локальный source удаляется только после подтверждения host commit и повторной проверки/резерва источника.
4. Хост завершает операцию, снимает reservation, фиксирует terminal result и рассылает новый chest snapshot/revision. На reconnect журнал/статус позволяет завершить или отменить reservation без двойного перемещения.
5. Timeout/disconnect освобождает только неподтверждённый prepare; committed операция не отменяется автоматически. Её статус возвращается через reconciliation.

#### Инварианты и критерии приёмки
- Одна операция с тем же owner ID + operation ID меняет состояние максимум один раз, включая повтор RPC и reconnect.
- Предмет не списывается с одной стороны до гарантированного результата на другой; все переходы между `prepared` и terminal state восстанавливаемы по журналу.
- Reservation имеет TTL и cleanup при peer leave/timeout, но committed journal остаётся доступен для reconnect.
- Проверить fault injection на каждой границе prepare/ACK/commit/owner apply/final ACK, reconnect с новым peer ID, повтор операции, host restart, stale revision, полный инвентарь/сундук, изменение source slot и duplicate messages. Проверка — предмет ровно в одном ожидаемом месте либо операция явно unresolved без автоматического дубля.

Это архитектурный план, не реализация. До внедрения T-60.5 остаётся открытой; нельзя заявлять exactly-once/reconnect recovery.


### T-60.5.10 — client-side persistent transaction journal foundation (2026-12-13)
- `network_manager.gd` получает stable client transaction owner UUID и сохраняет unresolved chest transaction journal в `user://base_chest_transaction_journal.cfg`.
- Перед отправкой клиент копирует operation payload, назначает UUID `operation_id` и `owner_id`, записывает состояние `sent` с локальным request ID и timestamp в ConfigFile, затем отправляет RPC. Если запись на диск не удалась, RPC не отправляется.
- При получении результата по локальному request ID запись удаляется и journal сохраняется; при disconnect без ACK запись остаётся на диске и доступна через `get_unresolved_base_chest_transactions()`.
- Это первый слой восстановления, **не завершённый reconnect reconciliation**: host пока не хранит status по owner ID + operation ID, не отвечает на journal query, и локальный journal нельзя автоматически разрешать/повторять. Результат с потерянным ACK может остаться unresolved; blind resend запрещён. Следующий шаг — host-side durable operation status и RPC status query.
- Godot parser/runtime и fault-injection multiplayer tests не запускались.


### T-60.5.11 — host-side terminal operation journal and reconnect status query (2026-12-13)
- Хост сохраняет terminal outcome сундуковой операции в `user://base_chest_host_operation_status.cfg`, ключ — стабильная пара `owner_id + operation_id`; запись содержит accepted/rejected, reason и revision. Это отдельный persistent ConfigFile, не атомарный с сохранением мира/сундука.
- Добавлен status-query RPC: после успешного handshake клиент отправляет IDs из своего unresolved journal. Хост возвращает сохранённые статусы и актуальный snapshot сундука; неизвестные операции возвращаются как `resolved=false/state=unknown`. Клиент удаляет из локального journal только terminal записи.
- При обычной обработке новой транзакции host записывает результат в статусный файл. При повторном запросе status старый результат доступен независимо от ENet peer ID.
- **Ограничения:** status-store не имеет автоматического TTL/лимита, нет двухфазного prepare/commit, личный inventory клиента не сверяется с authoritative inventory, а host chest save и operation journal не образуют атомарную транзакцию. Поэтому потеря предмета/дубль при аварийном завершении между изменением сундука и записью статуса остаётся возможным; unknown не разрешается автоматически и не повторяется. Нельзя заявлять exactly-once.
- Код статически внесён в `network_manager.gd`, `network_base_chest.gd`, `main.gd`; Godot 4.7 parser/runtime и disconnect/reconnect fault-injection тесты не запускались. Перед закрытием T-60.5 требуется тестирование и следующий этап — атомарный transaction journal/prepare-commit плюс owner inventory reconciliation.


### T-60.5.12 — durable host intent, startup load и fail-closed ACK (2026-12-13)
- Исправлена пропущенная загрузка host operation status journal: `_load_base_chest_host_operation_status()` теперь вызывается при запуске `NetworkManager`, так что записи действительно переживают обычный restart хоста.
- Перед применением chest transaction хост валидирует стабильные UUID owner/operation и сохраняет запись `state=processing`, `resolved=false`. Если intent не записан, операция не мутирует сундук.
- Повторный owner+operation ID больше не выполняется второй раз: terminal запись возвращает прежний outcome/snapshot; незавершённый `processing` остаётся unresolved и не переисполняется автоматически.
- Terminal outcome записывается до ACK. При ошибке записи ACK подавляется, а durable intent остаётся unresolved для status query; это fail-closed относительно подтверждения клиенту.
- Host journal ограничен 10 000 operation IDs на owner. Новые операции отклоняются при достижении лимита вместо удаления старых idempotency records, что не позволяет повторно выполнить старый operation ID из-за pruning.
- **Оставшийся crash gap:** игровой chest/save state и ConfigFile journal всё ещё не являются одной атомарной транзакцией. Авария между мутацией chest и terminal write оставит durable `processing`, но не докажет, применена ли мутация. Такой ID не переисполняется и не авто-очищается; требуется ручная/будущая reconciliation или атомарный storage transaction. Это safer unresolved, но не exactly-once.
- Godot parser/runtime, host restart и multiplayer fault-injection tests не запускались; задача остаётся статически улучшенной, не runtime-verified.


### Network corpse loot window UI parity (2026-12-13)
- `NetworkCorpseLootWindowUI` переведено с вертикального списка строк на компактную сетку слотов 4 колонки, визуально согласованную с локальным `LootWindowUI`.
- Предметные слоты показывают короткую метку и количество, цвет берётся из `ItemData.icon_color`; полное имя и количество доступны в tooltip.
- Выбор слота выводит карточку выбранного предмета, SpinBox количества и единую кнопку «Забрать». Пустые слоты отображаются приглушёнными и неактивными.
- Сетевая модель не менялась: запрос по-прежнему отправляется хосту с corpse key, slot, count и текущей revision; UI блокирует повторные действия до ответа.
- Проверка выполнена статически по коду. Запуск Godot/проверка внешнего вида в клиент-серверной сессии не выполнялись.


### Inventory interaction reference and stack split expansion (2026-12-13)

#### Stack splitting
- Context menu now offers «Разделить стак…» for eligible plain stacks in player backpack/belt/chest, local loot containers and base chest.
- Local loot splitting uses the loot owner's own slot API and requires a free destination slot in the same loot container. Both source and destination are updated only after all checks pass.
- Base chest on a network client sends chest_split_stack with slot, count and current revision. Host validates revision, source slot, stackability, metadata, amount and free destination; then mutates canonical chest and broadcasts the new snapshot. Protocol version is now 26.
- Split remains unavailable for metadata-bearing stacks and unique/non-stackable items.

#### Mouse and modifier controls (verified in code)
- Inventory slot, right mouse button: open context menu for a non-empty slot.
- Inventory slot, left double-click: quick action. In player backpack/belt/chest, equipment/hand weapons are quick-swapped; in loot windows, the slot's double-click handler takes the loot item. In base chest, double-click requests a withdrawal (client path is host-authoritative).
- Inventory slot, Shift + left-click: quick transfer to/from the currently active external container, only in non-client mode in the shared slot widget. Client chest operations use their dedicated transaction path and do not use this shortcut.
- Drag and drop: move/swap/merge items between compatible inventory and loot slots; network chest moves go through host revision validation.
- World controls: left mouse is the dig/action input; when aiming at an in-range station, pickup or lootable corpse it interacts/picks up/opens loot instead. A stack pickup opens an amount dialog.
- Right mouse is camera rotation while held; middle mouse or V activates slag dumping. Mouse wheel zooms camera in/out.

#### Keyboard controls (verified runtime bindings)
- W/A/S/D — movement.
- Shift — sprint; Ctrl — sneak; Space — jump.
- Tab — toggle inventory.
- 1–5 — hotbar slots; 6–9 — select hotbar slots 6–9.
- F — flashlight toggle.
- R — reload weapon.
- V or middle mouse — slag dump.
- Q — drop selected item; E — pick up a nearby world item. When a flare is selected, E lights the held flare instead of pickup where applicable; left-click throws/uses the flare.
- Z/C — rotate camera left/right in runtime overrides (project.godot also contains Q/E defaults, but runtime player overrides replace these bindings).
- L — expand/collapse notification feed.
- B — toggle build mode (only at base).
- J/U/K — debug enemy spawn / suit-damage test keys; development-only behavior in current source, not normal gameplay controls.
- No Shift+right-click, Ctrl+click or Alt+click inventory action was found in the audited slot widget. Shift+left-click is the only implemented modifier-click shortcut there.
- This is a source audit, not an in-game keybinding screen; user remapping or platform input differences are not covered.


### Network corpse loot UI parity correction (2026-12-13)
- Исправлено расхождение клиентского окна с host `LootWindowUI`: удалены клиентские карточка выбранного предмета, SpinBox, отдельная кнопка «Забрать» и статусная панель.
- Клиент теперь использует ту же компактную сетку 4×N, размеры слотов 58×58, иконку ItemIconBaker, short-label fallback, счётчик предмета, пустое состояние и единственную кнопку «Забрать всё», что и host UI.
- Двойной ЛКМ по заполненному слоту отправляет host-authoritative `take_slot` для всего количества в слоте.
- «Забрать всё» реализовано последовательностью обычных revision-bound `take_slot` запросов — протокол `take_all` не добавлялся. Следующий слот запрашивается только после успешного подтверждения предыдущего.
- Визуальный код приведён к host UI; сетевой transaction/offer/commit pipeline не обходится. Godot и визуальная проверка не запускались.


### Fix: client base chest stack split routing (2026-12-13)
- Root cause: `BaseChestWindowUI` builds chest cells with the generic `InventorySlotUI.container_id = "loot"`. The split dialog checked generic loot first and mutated the client's local chest replica; its local `loot_changed` path then submitted the legacy snapshot endpoint, so the authoritative host snapshot immediately restored the unsplit stack (visible as a brief flicker).
- `main.gd` now detects `BaseStationsImpl.BaseChest` on the client before the generic loot branch and sends `chest_split_stack` through the authoritative transaction API. Generic local loot containers retain local splitting.
- Godot parser and live multiplayer reproduction not run; validate split on client, then confirm both host and client show two separate stacks and that reconnect preserves them.


### T-60.5.13 — durable chest transaction store: audit and design (2026-12-13)

**Status: implementation started; storage codec and stable world identity are committed, but host transaction flow is not yet wired to the new store.** The initial audit found two independent persistence paths and an additional world-scope issue.

#### Audit findings

- `network_base_chest.gd` mutates the live chest, increments the in-memory revision, broadcasts the snapshot, then persists the terminal operation record in `network_manager.gd`. The ACK is correctly suppressed when the terminal journal write fails, but the live chest snapshot is not committed to `SaveManager` at this transaction boundary.
- The ordinary world save captures `base_stations.base_chest` only through `SaveManager.capture_base_stations()`, called by `main.gd::_save_all_state()`. This save is separate from the host operation journal. Therefore a terminal `accepted` record can survive while the world save still contains the previous chest contents; the reverse ordering can also produce a stale `processing` record beside a newer world chest snapshot.
- The host operation journal uses one fixed `user://base_chest_host_operation_status.cfg` path and is not namespaced by world/save identity. Operation history can therefore leak across host save slots/worlds and consume another world's per-owner operation quota.
- `SaveManager.save_game()` uses a temporary JSON file and a `.bak` rotation, but `load_game()` currently reads only the primary path. A crash in the rename window can leave a valid backup that normal loading does not try.
- The current write path calls `FileAccess.flush()`, but this is not by itself a documented guarantee that data and directory metadata have reached non-volatile media. The implementation must not claim protection against every power-loss/filesystem failure without a platform-supported fsync strategy.

#### Chosen storage boundary

Introduce a host-authoritative **per-world chest transaction store**, separate from general world save serialization but authoritative for the base chest while that world is hosted.

- Add a stable `world_id` UUID to the save data. Existing saves receive a one-time migration before host chest transactions are enabled. The store path is namespaced by this ID, never by ENet peer ID and never by a reusable display slot name alone.
- Store one versioned envelope containing `schema_version`, `world_id`, monotonically increasing `generation`, `chest_revision`, the complete serialized `chest_snapshot`, and the complete owner → operation ID journal.
- Keep two alternating generation files (A/B). Write the inactive generation to a temporary file, flush and close it, then rename it into the inactive slot. Leave the previously active generation untouched. On startup validate both files and select the highest valid generation for the matching world ID. If the newest file is missing or invalid, fall back to the older valid generation. Never delete the only valid generation before the replacement is installed.
- Retain the 10,000 operation-ID per-owner safety cap. Do not prune unresolved or terminal idempotency records as part of this task.

#### Transaction protocol against the store

1. On host world load, load/migrate the world identity and load the matching chest store before accepting chest transactions. If no store exists, bootstrap it from the chest restored from the world save. If a store exists, its chest snapshot and revision override the chest copy in the general world save.
2. Before applying an operation, persist its `processing` intent together with the currently committed chest snapshot and revision. If this write fails, do not mutate the live chest.
3. Validate and apply the operation to the authoritative chest in memory. Build the next envelope containing the resulting chest snapshot, next revision (only for accepted mutations), and terminal outcome.
4. Persist that complete envelope as one new generation. Only after the generation is installed may the host publish the new snapshot and send the ACK.
5. If the terminal generation write fails, restore the previous committed chest snapshot in memory, retain the durable `processing` intent, suppress ACK and broadcast, and require status reconciliation. Do not silently retry the mutation.
6. On startup, a durable `processing` record paired with the previous committed chest snapshot means the terminal generation was not installed. It can be resolved as interrupted/rejected without applying the operation again. A durable terminal record and its chest snapshot always come from the same generation.

The general world save may later copy the current chest snapshot as a convenience, but it is not the commit authority for network chest transactions. At base-world initialization the transaction store overlays the chest snapshot after normal world restoration. This prevents a stale general save from undoing a committed network chest generation.

#### Scope and compatibility constraints

- OFFLINE chest behavior and the ordinary world save path remain unchanged.
- CLIENT never writes the host chest store and continues to use its local unresolved-operation journal.
- HOST is the only writer of the per-world chest store; reject chest transactions until identity and store recovery have completed.
- Existing host status records must be migrated or retained read-only under an explicit compatibility path; do not silently treat an absent new store as proof that old unresolved operations never existed.
- The client inventory side of deposit/withdraw is still not atomically committed by this store. Owner-inventory reconciliation / prepare-commit remains a separate required stage; this design alone does not establish end-to-end exactly-once item movement.
- This design protects against process interruption at the defined file-generation boundaries, subject to the filesystem's atomic-rename guarantees. It does not claim power-loss durability beyond what Godot's file APIs guarantee.

#### Implementation order and acceptance

1. Add/migrate stable world identity and a standalone A/B store codec with validation and fallback.
2. Add host startup/bootstrap/restore gating before chest transactions are accepted.
3. Refactor chest operation handling so durable intent precedes mutation and the complete chest+terminal generation is installed before broadcast/ACK; rollback in-memory state on terminal write failure.
4. Add status-query handling for recovered interrupted operations without blind replay.
5. Verify parser/runtime, normal save/load, old-save migration, world-slot isolation, host restart, and fault injection before closing this task.

Required invariants: a selected store generation always contains both its chest snapshot and matching operation journal; a failed write cannot leave a live mutation acknowledged; a committed terminal record cannot be paired with an older chest snapshot; switching world IDs cannot expose another world's operation history. T-60.5 remains open until client inventory reconciliation and multiplayer fault-injection tests are complete.
\n\n#### Implementation progress (2026-12-13)\n\n- Added `SaveManager.data.world_id` as a stable UUID-shaped world identity. New saves generate it; legacy saves receive a one-time migration and persist the identity. CLIENT save writes remain controlled by the existing `write_enabled` guard.\n- Added `scripts/save/base_chest_transaction_store.gd`: versioned JSON envelope, world-ID-specific A/B generation paths, validation on load, newest-valid-generation selection, temporary write + read-back validation, and replacement of only the inactive generation.\n- Commits: `13439b0` (store codec), `409026d` + `2aefb15` (world identity save/migration helpers), `ce3c9f8` (JSON indentation adjustment), `02e886a` (correct escaped tab indentation in JSON output).\n- **Not yet integrated:** host startup/bootstrap, operation mutation commit ordering, rollback on terminal-store failure, and recovered-processing status resolution. Do not treat this partial step as crash-gap closure. Godot 4.7.2 parser/runtime was not run.\n

- Follow-up static review corrected the store's JSON indentation argument to a real tab escape. The store remains codec-only: no host startup overlay or transaction commit path has been connected, and no Godot 4.7.2 validation has run.

- `BaseChestTransactionStore.save_state(...)` now chooses the next generation from the newest valid A/B envelope and writes the chest snapshot + journal together. This is a codec convenience API only; callers still need to integrate it into host transaction processing and world load before claiming crash-safe atomicity.


#### T-60.5.13 integration follow-up (2026-12-14)

- Host base-world load now overlays the latest valid A/B chest snapshot and restores its revision + operation journal before normal chest interaction. If no generation exists, HOST seeds the store from the ordinary save; recovered unresolved intents are marked rejected and are never replayed.
- Host transaction flow persists a `processing` intent into the A/B generation store (with the last committed chest snapshot/revision) before mutating live chest state. The terminal generation then stores the resulting snapshot + terminal operation outcome before broadcast/ACK. If terminal persistence fails, live chest state is rolled back and ACK/broadcast are suppressed.
- Code commits: startup recovery/bootstrap was present in `main.gd`; transaction terminal ordering in `network_base_chest.gd`; this follow-up adds the missing A/B durable-intent write before mutation (`51de321`).
- Static source review only. Godot 4.7.2 parser/runtime, host restart, world-slot isolation, and multiplayer crash/fault-injection scenarios remain unverified. Client personal-inventory reconciliation is still a separate open risk; this does not establish end-to-end exactly-once item movement.


### T-60.5.14 — ACK после authoritative A/B commit (2026-12-14)
- Устранена лишняя неопределённость после успешной записи A/B generation: сбой записи legacy CFG mirror больше не подавляет transaction ACK.
- A/B store содержит chest snapshot + terminal operation outcome и остаётся commit boundary; при ошибке зеркала хост обновляет in-memory status journal из durable envelope, пишет диагностическую ошибку и всё равно отправляет уже зафиксированный результат клиенту.
- Это не исправляет отказ самой A/B записи: в таком случае rollback и suppression ACK сохраняются. Не заявляет exactly-once для личного инвентаря клиента.
- Commit: `f2e3360`. Статическая проверка порядка commit/ACK; Godot 4.7.2 parser/runtime и fault injection не запускались.


### T-60.5.15 — status reconciliation reads authoritative A/B journal (2026-12-14)
- Исправлен источник host operation status при reconnect: main.gd теперь сначала читает owner operation journal из актуальной per-world A/B generation.
- Legacy CFG используется только как compatibility fallback для operation IDs, отсутствующих в durable A/B журнале; устаревшая CFG запись не может переопределить terminal outcome из A/B.
- Это закрывает сценарий, когда A/B commit прошёл, legacy mirror не записался/устарел, а клиент после reconnect получал unknown вместо terminal статуса и оставлял операцию на ручную сверку.
- Commit: 352d871. Статическая проверка; Godot 4.7.2 parser/runtime, host restart и reconnect fault injection не запускались.


### T-60.5.16 — client checkpoint validation and world-specific backup fallback (2026-12-14)
- `ClientChestInventoryRecovery._read_json()` now validates schema, non-empty world identity, and expected types for the saved inventory and applied-operation list before exposing a checkpoint to recovery code.
- `load_checkpoint(world_id)` checks primary and backup independently by requested world ID. A structurally valid primary checkpoint belonging to another world no longer blocks trying a matching backup checkpoint.
- This is defensive checkpoint parsing/world isolation; it does not change item transaction semantics or establish end-to-end exactly-once. Godot 4.7.2 parser/runtime, malformed-file fault injection, and reconnect tests remain unrun.
- Commit: `7f4b045`.


### Client base-chest drag withdrawal into personal inventory (2026-12-14)
- Fixed the CLIENT drag-and-drop path from the authoritative base chest into a personal inventory slot. Previously the client guard returned without handling loot → inventory drag, so it was silently ignored; HOST/OFFLINE continued through the local mutation path.
- Client drag now requests a host-authoritative chest withdrawal using the chest revision and source slot, then applies the accepted result to the selected personal destination slot. Empty destinations and compatible plain-stack merges are supported; incompatible occupied destinations are rejected rather than swapped locally. The existing double-click/take-all path remains unchanged.
- Commits: `3f27f74` (route client loot-to-inventory drag to transaction), `6fbd8e7` (target-slot withdrawal commit).
- Static code review only. Godot 4.7.2 parser/runtime and two-instance multiplayer test not run. Verify client drag from chest to empty backpack/belt/chest slot and same-item stack merge; confirm host chest updates and no item duplication/loss after rejection/reconnect.

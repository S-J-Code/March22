# Сетевой слой и протокол March22

Разделы сохраняют исходную нумерацию документа v3; таблица соответствия находится в [навигационном файле](../MULTIPLAYER_NETWORK_ARCHITECTURE.md).

### 6.3 Каналы

Уточнение к v2: канал 0 **не зарезервирован** Godot. ENet-пир держит свои служебные каналы отдельно, а `transfer_channel = 0` — обычный канал по умолчанию, на который сейчас попадает большинство RPC. Разные каналы нужны, чтобы упорядоченные потоки не блокировали друг друга (head-of-line). В ENet ненадёжные пакеты упорядочены относительно надёжных **на том же канале**, поэтому reliable и `unreliable_ordered` потоки нельзя смешивать на одном канале.

| Канал | Как есть | Цель |
|---|---|---|
| 0 | управление (reliable), бой, смерть, сундук, лифт, враги spawn/despawn/died | управление и события (reliable) |
| 1 | `enemy_states` (`unreliable`), другие потоки состояния | состояние врагов с независимыми батчами |
| 2 | `req_brush` / `brush_commit` / `brush_rejected` (reliable) | операции мира (reliable) |
| 3 | `req_noise` (`unreliable`) | ненадёжные одиночные события (шум) |
| 4 | позы игроков (`unreliable_ordered`) | отдельный канал поз игроков |

При добавлении каналов проверить, что `create_server`/`create_client` не ограничивают число каналов (параметр `max_channels`) на версии Godot 4.7 проекта.

### 6.4 Каталог сообщений (с изменениями T-37 в protocol 36)

Направления: C — клиент, H — хост. «все» = все peers с handshake (после T-33).

| Сообщение (RPC) | Направление | Канал / режим | Содержимое |
|---|---|---|---|
| `_rpc_handshake_request` / `_rpc_handshake_response` | C→H / H→C | 0 reliable | версия / accepted, версия, причина, поколение движения |
| `_rpc_shared_expedition_start` | H→все | 0 reliable | slot, seed (**см. D-01**) |
| `_rpc_submit_player_pose` / `_rpc_replicate_player_pose` | C→H / H→все | 4 `unreliable_ordered` | поколение последнего подтверждённого перехода, позиция, yaw и визуальные поля, включая `patch_progress` и `suit_leaking`. Хост добавляет монотонную метку времени в ретрансляцию |
| `_rpc_report_player_death` | C→H | 0 reliable | позиция, location, level, сериализованный инвентарь, ключ смерти мира и жизни участника |
| `_rpc_player_death_confirmed` / `_rpc_player_death_owner_committed` / `_rpc_player_death_report_rejected` | H→все / H→owner / H→owner | 0 reliable | peer_id, позиция, location, level / peer_id, признак первого пробуждения, ключ смерти / причина |
| `_rpc_entity_state` | H→все | 0 reliable | ID мира и версия, Сила, ступень, Внимание и номер вылазки. Начальный вид также включён в снимок локации |
| `_rpc_player_hit` | H→owner | 0 reliable | урон целостности, шанс пробоины, отталкивание, тексты |
| `_rpc_base_chest_snapshot` | H→все | 0 reliable | снимок сундука, revision |
| `_rpc_request_base_chest_transaction` / `_rpc_base_chest_transaction_result` | C→H / H→C | 0 reliable | `{type: chest_slot_move \| chest_withdraw \| chest_withdraw_one, …, revision}`, request_id / accepted, снимок, revision, причина |
| `_rpc_request_base_chest_change` / `_rpc_base_chest_transaction_rejected` | C→H / H→C | 0 reliable | **legacy, только отказ; удалить в T-38** |
| `_rpc_request_elevator_action` / `_rpc_elevator_state` | C→H / H→все | 0 reliable | `step \| unlock \| descend \| return`, value / выбранный и максимальный уровень |
| `_rpc_enemy_spawn` / `_rpc_enemy_despawn` | H→все | 0 reliable | net_id, enemy_id, spawn_key, позиция, yaw / net_id, причина |
| `_rpc_request_enemy_snapshot` / `_rpc_enemy_snapshot` | C→H / H→C | 0 reliable | — / ≤512 записей |
| `_rpc_enemy_states` | H→все | 1 `unreliable` | token, время хоста, sequence, до трёх записей: net_id, позиция, velocity, yaw, state, `attack_winding_up`, `health`, `max_health` |
| `_rpc_doppel_beacon` | H→клиент | 1 `unreliable` | поколение движения, уровень, наличие цели и позиция ближайшего двойника; доступно без загруженного визуального узла |
| `_rpc_request_enemy_combat` / `_rpc_enemy_combat_result` | C→H / H→C | 0 reliable | тип атаки, payload, request_id / accepted, причина |
| `_rpc_enemy_damaged` | H→все | 0 reliable | net_id, урон, направление, точка, тип, crit, HP, max HP |
| `_rpc_request_laser_shot` / `_rpc_laser_shot` | C→H / H→все (кроме инициатора) | 3 `unreliable` | мировая позиция дула, нормализованное направление; только косметический болт и impact FX, без урона |
| `_rpc_enemy_died` | H→все | 0 reliable | net_id, тип, spawn_key, позиция, yaw, dismembered |
| `_rpc_talent_command` | C→H | 0 reliable | motion_epoch, action, revision, plan. Распределение передаёт три целевых значения в тысячных, способность — снимок экипировки и предметов владельца. |
| `_rpc_talent_update` | H→owner | 0 reliable | motion_epoch, snapshot, action, payload. XP, результат команды, смерть или выборка сонара с секторами и близостью. |
| `_rpc_request_corpse_snapshot` / `_rpc_corpse_snapshot` | C→H / H→C | 0 reliable | corpse_key, request_id / item_id/count/meta по слотам, revision |
| `_rpc_request_corpse_transaction` / `_rpc_corpse_item_offer` / `_rpc_corpse_item_commit` / `_rpc_corpse_transaction_result` | C→H / H→C / C→H / H→C | 0 reliable | take_slot + revision + request_id / предложение item_id/count/meta / accepted_count / итоговый snapshot, revision, причина |
| `_rpc_request_drop` | C→H | 0 reliable | item_id, count, meta, позиция, скорость, request_id; хост валидирует peer/avatar/distance/item и создаёт host-issued prop |
| `_rpc_request_flare_drop` | C→H | 0 reliable | позиция, скорость, оставшееся время горения, lit, request_id; хост валидирует peer/avatar/distance/скорость и создаёт flare с host-issued prop ID |
| `_rpc_request_noise` | C→H | 3 `unreliable` | позиция, noise_id, множитель (rate limit 25 мс per noise type) |
| `_rpc_request_sound_event` / `_rpc_sound_event` | C→H / H→все (кроме инициатора) | 3 `unreliable` | позиция, whitelist sound_id, sneaking; per-peer/per-sound throttle |
| `_rpc_request_brush` / `_rpc_brush_commit` / `_rpc_brush_rejected` | C→H / H→все / H→C | 2 reliable | операция, request_id / op_id, op_seed, параметры, `chunk_versions`, добыча и drops / request_id, причина |
| `_rpc_request_chunk_checksum` / `_rpc_chunk_checksum` | C→H / H→C | 0 reliable | координата; хост отвечает `chunk_version` и SHA-256 checksum canonical arrays; при mismatch клиент запрашивает snapshot |
| `_rpc_request_conditional_chunk` / `_rpc_conditional_chunk_reply` | C→H / H→C | 2 reliable | координата, request_id, уровень, seed, локальная версия и checksum / координата, request_id, последний op_id хоста, пустой Dictionary при совпадении или полный снимок |
| `_rpc_request_chunk_snapshot` / `_rpc_chunk_snapshot` | C→H / H→C | 0 reliable | координата чанка; хост проверяет ready peer и выдаёт Dictionary snapshot (coord, seed/generator version, `chunk_version`, arrays, SHA-256 checksum по последовательной конкатенации density/material/liquid type/liquid level) |
| Raid: `_rpc_set_ready`, `_rpc_ready_state`, `_rpc_begin_loading`, `_rpc_load_result`, `_rpc_load_progress`, `_rpc_commit_transition`, `_rpc_abort_transition` | §7 | 0 reliable | token, состояние готовности, snapshot локации, spawn data / прогресс загрузки |

В `_rpc_liquid_cells(sequence, payload)` передаётся `PackedByteArray` по reliable-каналу 3. Заголовок группы содержит координаты чанка (два знаковых 32-битных числа) и число записей (uint16). Запись содержит локальный индекс на сетке 16×16 (uint16), затем по одному байту для плотности, материала, типа с флагом течения в старшем бите и уровня. При установленном флаге следуют две знаковые 32-битные компоненты течения X/Z. Все многобайтовые поля идут в little-endian. Приёмник проверяет весь пакет перед применением и принимает до 450 клеток за пакет. При поздней загрузке чанка течение из отложенных обновлений не применяется.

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
| 28 | T-60.5 | При старте нового мира хост передаёт сохранение с общим `world_id`. Клиент сверяет операции сундука после загрузки этого мира. Для этой последовательности хост и гость должны использовать одинаковую версию. |
| 29 | T-60.5 | Клиент резервирует депозит в контрольной копии инвентаря до RPC. В запросе операции и запросе сверки передаётся `world_id`. Хост сохраняет отмену незавершённой операции до ответа клиенту, чтобы запоздалый запрос не применился после возврата предметов. |
| 30 | T-61 | `workbench_craft` использует журнал операций общего сундука. Хост определяет рецепт по ID, клиент резервирует личную долю ингредиентов. Для `recipe_id = suit_repair` хост берёт цену из раздела `suit_repair` GameDB. При подтверждении клиент один раз восстанавливает прочность личного костюма и сохраняет её вместе с отметкой операции. При отказе возвращает личную долю. Бесплатная герметизация выполняется владельцем без запроса к сундуку. |
| 31 | T-62 | Надёжные сообщения состояния базы, действий станков и строительства. Хост проверяет мир и дистанцию, для строительства сверяет ревизию сундука. |
| 32 | T-62 | Запрос `station_filter` оплачивает перезарядку фильтра O₂ из общего сундука через журнал транзакций. Состояние генератора сохраняется вместе с оплатой. |
| 33 | T-62 | Переносы могут адресовать слот по ключу станка или дополнительного сундука. Синтезатор принимает ID рецепта, а генератор может заправить зарезервированный баллон. Состояние цели и результат операции сохраняются в одном поколении A/B. |
| 34 | T-71 | `shared_expedition_loaded` передаёт снимок мира и профиль получателя. `guest_profile_checkpoint` принимает снимок личного профиля для текущего мира, а UUID определяется по рукопожатию. |
| 35 | T-37 | Поза игрока передаётся на канале 4 с token перехода. Снимки врагов несут token и время хоста. Канал 1, unreliable, до трёх врагов на RPC. Приёмник отбрасывает устаревшие записи отдельно по каждой сущности. |
| 36 | T-37 | Handshake передаёт действующее поколение движения. Оно меняется при commit перехода, включая возвращение на базу с возрождением. Хост ограничивает перемещение гостя по времени приёма. |
| 37 | Износ снаряжения | Запросы `laser`, `melee` и `flame` передают `efficiency` из инвентаря гостя. Хост принимает конечное число от 0,5 до 1,0 и умножает на него базовый урон и урон горения. |
| 38 | Питание костюма | Снимок позы передаёт `suit_powered` для свечения визора и других элементов костюма. Значение определяется наличием заряженной батарейки в слоте. |
| 39 | Анимация заплатки | Снимок позы передаёт `patch_progress` от 0 до 1 во время заклеивания и -1 вне действия. Хост проверяет диапазон и передаёт значение наблюдателям. Поле управляет только визуализацией. |
| 40 | Утечка кислорода | `suit_leaking` включает частицы утечки у сетевого аватара при наличии пробоины. Состояние костюма рассчитывает владелец. |
| 41 | Маяк двойника | Хост периодически отправляет каждому гостю позицию ближайшего живого двойника на уровне. Клиент отображает направление независимо от загрузки модели. |
| 42 | Условный снимок чанка | Режим `--mine-conditional-chunk` выполняет первичную синхронизацию и аудит за один цикл запроса. Ответ упорядочен с brush commit. Устаревший ответ отбрасывается по request_id или номеру commit. |
| 43 | Таланты | Команды и снимки талантов заменили отдельный RPC награды за убийство. Эталон XP у хоста. |
| 44 | Жидкости | `_rpc_liquid_cells` передаёт упакованные группы клеток по чанкам. Требуется одинаковая версия протокола на хосте и клиенте. |
| 45 | Помощь заплаткой | В позе добавлено поле `helping` для анимации. Требуется одинаковая версия у всех участников. |
| 46 | Сущность E‑1 | Версионированное состояние Сущности. Смерть сверяется с номером жизни на хосте, а подтверждение получает ключ операции. Профиль гостя отправляет ключ последней подтверждённой смерти вместе с очередным снимком. |
| 47 | Сущность E‑2 | Хост считает Внимание из принятых шумов и публикует его через `_rpc_entity_state`. Надёжный `_rpc_entity_episode` передаёт поколение перехода, позицию и фазу ответа стены, осыпи или её остановки. Гость воспроизводит звук и пыль локально. |

### Помощь заплаткой

Узел `Net/PatchHelp` использует надёжный канал 0. По E помощник выбирает ближайшего живого напарника с открытой пробоиной. Через `_request` хост получает начало, отмену или завершение с номером действия. Хост определяет отправителя по RPC, контролирует время, эпоху перемещения, состояние участников и дистанцию по последним принятым позициям. Дальность и время задают `patch_help_range_m` и `patch_duration_sec` в `player_rpg.json`.

При прерывании анимации расхода нет. По её завершении помощник резервирует одну заплатку. Хост направляет `_apply` владельцу костюма, который повторно проверяет дистанцию и закрывает одну открытую пробоину. Хост принимает `_receipt` только от выбранного получателя и передаёт помощнику `_resolve`. При отказе резерв возвращается. Состояние операции хранится в памяти сессии. Снимок позы сам по себе не меняет костюм.

### Применение снимков движения T-37

Время визуализации отстаёт на 220 мс от оценённой шкалы хоста. Смещение оценивается по минимальной разнице между локальным временем приёма и временем снимка. Время приёма не определяет расстояние между снимками. Враг экстраполируется максимум на 120 мс, игрок удерживает последнюю позицию при опустевшем буфере. Очистка буфера выполняется при переустановке позы и возрождении аватара. Поколение последнего commit отсеивает пакеты из предыдущей локации после возрождения. Подтверждённо мёртвый гость не обновляет позу. На хосте бюджет движения пополняется по времени приёма с пределами 15 м/с по горизонтали и 45 м/с по вертикали. Запас ограничен 300 мс движения. При commit бюджет начинается с позиции из результата загрузки, при первом входе — с первой принятой позы.

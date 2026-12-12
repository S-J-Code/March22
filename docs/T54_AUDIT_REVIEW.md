# T-54 — независимая проверка аудита и корректировки

> Проверено по GitHub main на 2026-12-11. Сопоставлены исходный аудит, текущие скрипты T-54 и сетевой раздел архитектуры. Проверка статическая: Godot-проект не запускался, сетевые/рантайм сценарии не подтверждены.
> Итог: T-54 не следует считать завершённым. Ниже оставлены только выводы, непосредственно подтверждаемые текущим кодом; потенциальные эффекты и точные сценарии отмечены как требующие runtime-проверки.

## Подтверждённые дефекты

### P-01 — локальная генерация ore pickups на клиентах
Подтверждено кодом. main.gd::_on_network_brush_commit_received проходит по ore_drops и вызывает spawn_ore_chip_pickup без фильтра режима. В world_manager.gd этот метод создаёт узел локально; сетевой net_id и prop_spawn назначаются только в HOST. Клиент, применяющий brush commit, создаёт собственные pickup с net_id=0 в дополнение к host-репликам.
Исправление: создавать выпадающую руду только на authority; клиентам принимать только host prop_spawn. Запретить сетевому клиенту подбирать локальные props без host-issued ID.
Проверка: при одном commit на всех peers одинаковый набор сетевых ore props и единичное начисление ресурса.

### P-02 — host pickup не учитывает reservation клиента
Подтверждено кодом. Клиентский pickup запрашивает offer; host резервирует net_id в _network_pickup_prop_reservations. При этом локальный WorldPickup.try_pickup на HOST сразу вызывает InventoryComponent.add_item, затем удаляет prop/рассылает remove, не проверяя эту reservation.
Исправление: локальный подбор хоста и клиентский запрос должны проходить через общий атомарный путь списания/результата; reservation не должна позволять выдавать предмет клиенту до списания authority.
Проверка: хост и клиент одновременно подбирают один prop — сумма выданных предметов не превышает исходный count.

### P-03 — offer timeout может оставить предмет у клиента и на земле
Подтверждено кодом. main.gd::_process удаляет offer и reservation по таймауту 8 секунд. Клиентский обработчик offer добавляет предмет в инвентарь до отправки commit_pickup. Поздний commit после удаления offer игнорируется обработчиком host; prop остаётся неизменённым.
Исправление: предпочтительно заменить offer/client-grant/commit на host-consumes-first с идемпотентным result. Временное решение — не освобождать reservation без разрешения исхода транзакции и иметь восстановление/сверку состояния.
Проверка: задержка/потеря commit не создаёт дубликат; повтор request_id не списывает дважды.

### P-04 — клиентский drop списывает предмет без подтверждения host
Подтверждено кодом. PlayerController.drop_specific_slot извлекает предмет из инвентаря до вызова WorldManager.spawn_pickup. На CLIENT тот лишь отправляет Net.request_drop и возвращает. Host-обработчик может молча отвергнуть запрос (нет world_manager/avatar, превышена дистанция, недопустимый item или can_drop=false); RPC не возвращает drop-result. request_drop также возвращает -1 при локальной валидации/отсутствии handshake, но вызывающий код не проверяет результат.
Исправление: добавить request/result ACK, кэш idempotency и client pending-drop/refund; при отказе вернуть предмет, не создавая второй prop. Валидацию и лимиты запросов/props усилить.
Проверка: отказ host восстанавливает предмет; успешный drop создаёт один prop; retry одного request_id не создаёт дубль.

### P-05 — восстановление сохранённых pickup использует сетевой drop API на клиенте
Подтверждено кодом; полный симптом требует runtime-проверки. restore_level_entities восстанавливает сохранённые pickups вызовом spawn_pickup. В CLIENT этот метод вместо создания реплики отправляет request_drop на host. Следовательно, клиент пытается выдать host сохранённые сущности как собственный drop; host distance/валидация может отбросить запрос или создать лишний объект. При загрузке уровня host prop_spawn может прийти до создания клиентского world_manager, а отдельного prop snapshot/recovery пути в проверенных обработчиках не найдено.
Исправление: сохранённые props создаёт только authority; клиент не восстанавливает их из общего save, а получает актуальный host snapshot после готовности уровня. Проверить late join и переходы.

### P-06 — частые prop_state обновления без settle-механизма
Подтверждена постоянная частота отправки; «лавина» и влияние на производительность требуют профилирования. WorldPickup._process на HOST отправляет prop_state каждые 0.1 с для любого сетевого prop, пока _network_settled false. Поле объявлено, но в проверенном скрипте не выставляется; API broadcast_prop_settled существует. FlareEntity отправляет state с burn_left/lit каждые 0.1 с пока горит.
Исправление: отправлять физическое состояние пока объект движется, затем reliable settled; для файера отдельно синхронизировать countdown/lit с меньшей частотой, не прекращая нужную коррекцию.
Проверка: замер пакетов/байтов на множестве неподвижных props; settled-объекты не создают постоянный физический state traffic.

### P-07 — клиентская реплика динамита не запускает fuse/explosion logic
Подтверждено кодом. DynamiteEntity._process немедленно возвращается в CLIENT; фитиль, мерцание и explode() работают только на HOST/OFFLINE. Взрыв FX/звук создаются внутри explode(); клиентская реплика не выполняет этот код. Террейн-коммит при этом реплицируется отдельным brush commit.
Исправление: передавать событие детонации/позицию/визуальные параметры клиентам и запускать только FX/звук на клиенте; урон и terrain остаются host-authoritative.
Проверка: визуальный взрыв виден всем, клиент не применяет локальный урон или crater самостоятельно.

### P-08 — проверка дистанции использует сглаженную avatar.global_position
Подтверждено в проверенных обработчиках. Drop, flare drop, pickup и corpse transaction сравнивают avatar.global_position с точкой действия и используют жёсткий порог 3.2. Проверка не обращается к target_position.
Исправление: единый helper для позиции peer и одна конфигурируемая допустимая дистанция; использовать последнюю принятую authoritative/target позицию для remote avatar, учитывая серверную валидацию скорости/телепорта.
Проверка: легитимное действие на границе радиуса при сглаживании не отклоняется, удалённое действие отвергается.

### P-09 — неполная очистка T-54 транзакционного состояния
Подтверждено частично. NetworkManager.leave_session очищает ряд счётчиков/кэшей, но в проверенном коде не сбрасывает pickup/corpse request ID и pickup result cache/order. main.gd::_on_network_session_ended очищает corpse pending/grants, но не pickup offers/reservations/client result cache. peer_left очищает corpse reservations, но не pickup offers/reservations.
Исправление: централизованная очистка T-54 state на session end/start и peer disconnect; при disconnect удалять только данные peer и освобождать его reservations.
Проверка: повторная сессия и disconnect не оставляют блокировки предметов/слотов; кэшированные результаты не конфликтуют с новым lifecycle.

### P-10 — stale corpse request может остаться без ответа
Подтверждено кодом. В NetworkManager::_rpc_request_corpse_transaction при request_id <= last_id и отсутствии кэшированного результата обработчик просто возвращается без result. Клиентское окно может остаться в ожидании, если UI не делает отдельный timeout/retry.
Исправление: отправлять явный stale_request result либо возвращать актуальный snapshot/revision; проверить UI timeout и повторную синхронизацию.

## Архитектурная рекомендация

### A-01 — предпочтителен host-consumes-first для pickup/loot
Рекомендация обоснована рисками P-02/P-03/P-10. Текущий prop pickup выдаёт предмет клиенту до списания host. Более безопасный порядок: запрос с вместимостью → host проверяет prop/peer/distance и атомарно списывает выданное количество → host отвечает результатом → клиент добавляет подтверждённое количество. Результат кэшируется по peer/request_id. При изменении RPC обновить protocol version и каталог протокола.
Для corpse loot учитывать текущую revision и вместимость; миграция должна сохранять идемпотентность и UI refresh. Риск потери предмета при обрыве после host-side consume до получения результата остаётся; для friend-only MVP можно принять, но это следует явно задокументировать.

### A-02 — разделение сетевой логики из main.gd
Архитектурная рекомендация, не runtime-дефект. Вынести props/pickup/loot transactions и net_id registry в отдельный модуль можно после исправления атомарности и lifecycle. Не делать рефакторинг одновременно с исправлением транзакций.

## Что не считать доказанным без запуска
- Точное число дубликатов руды «на каждый удар» зависит от содержимого commit и поведения конкретного инструмента; доказана сама локальная генерация на клиенте.
- Потеря prop_spawn при загрузке клиента, видимость FX, зависание UI и производительность нужно подтвердить двухпроцессными runtime-тестами.
- Лимиты вроде 300 props, 10 drop/сек, 1 KB chunking и точный радиус AOI — предложения для проектирования, не факты о текущем дефекте; задавать их после измерений/контракта.
- Все пункты, меняющие RPC/формат сообщений, требуют protocol version bump и обновления каталога/истории протокола. OFFLINE-поведение не менять.

## Рекомендуемый порядок исправления
1. T-54.1 — убрать client-side ore prop generation и запретить pickup локальных сетевых props без ID.
2. T-54.2 — атомарный host-consumes-first pickup, общий путь для host и client, idempotency.
3. T-54.3 — drop ACK/refund и идемпотентность.
4. T-54.4 — authority-only restore + prop snapshot после готовности уровня.
5. T-54.5 — settle/state rate reduction и профилирование.
6. T-54.6 — клиентский визуальный fuse/explosion FX без gameplay effects.
7. T-54.7 — единая authoritative distance helper.
8. T-54.8 — session/peer cleanup, stale corpse result и host-consumes-first corpse loot.
9. T-54.9 — модульный рефакторинг после функциональных исправлений.

Каждая задача — отдельный коммит, regression OFFLINE и двухпроцессный тест. Не принимать T-54 по одному лишь статическому аудиту.


## Повторная сверка T-54.2 — 2026-12-13

Проверено повторно по актуальному `main` (статически; Godot runtime и двухпроцессные тесты не запускались). Этот раздел уточняет выводы аудита выше, не заменяя его первоначальный снимок от 2026-12-11.

- **P-02: исходное утверждение устарело для текущего кода.** `WorldPickup.try_pickup()` на HOST проверяет `network_reserved` и запрещает локальное списание, пока клиентский offer активен. `handle_pickup_commit()` снимает reservation перед списанием подтверждённого количества. Проверка конкурентного сценария всё ещё требует runtime.
- **P-03: таймаутное освобождение offer в текущем коде отсутствует.** `main.gd::_process()` больше не удаляет pickup offers по таймеру. Reservation живёт до commit либо peer/session cleanup. Это исключает описанный в P-03 путь с освобождением reservation после 8 секунд, но оставляет риск зависшего offer при потерянном commit до disconnect.
- **Pickup flow остаётся client-grant-before-host-consume.** Клиент добавляет предложенный stack через `InventoryComponent.add_item()`, вычисляет фактически принятый count по leftover и отправляет commit; HOST ограничивает count предложенным количеством и списывает stack. Не менять порядок на host-consumes-first без отдельного протокола capacity/ack: инвентарь имеет правила стакания, meta и экипируемого backpack, а потеря результата после host-side consume требует явной recovery-политики.
- **Lifecycle pickup cleanup подтверждён в текущих файлах.** `network_lifecycle.gd::peer_left()` освобождает offers/reservations отключившегося peer; `session_ended()` очищает pickup offers, reservations и клиентский result cache/order. `network_manager.gd` сбрасывает request counters и result cache при leave session и удаляет peer-scoped cache при disconnect.

**Решение по T-54.2:** статически подтверждены reservation против host-local pickup, ограничение commit по offered_count, cache/replay guard и очистка по lifecycle. Неподтверждённые риски — зависший offer при потере commit, reconnect/late-result поведение и реальная атомарность при одновременных действиях. До runtime проверки не считать T-54.2 полностью закрытой.


## T-54.5 — prop state traffic, статический follow-up (2026-12-13)

- В `WorldPickup._process()` подтверждён постоянный unreliable prop_state каждые 0.20 с у любого host pickup с net_id, пока объект жив. До этой правки `_network_settled` объявлялся, но не устанавливался в true ни в одном найденном callsite; settled RPC существовал в NetworkManager, но не вызывался.
- В `scripts/items/world_pickup.gd` добавлен settle gate: при линейной скорости ≤ 0.08 и угловой ≤ 0.12 в течение 1.25 с host отправляет reliable settled pose и прекращает регулярные state update для этого pickup. При движении quiet timer сбрасывается. Обычная частота обновления движущихся props остаётся 5 Hz.
- Это снижает бесконечный state traffic неподвижных pickups; для каждого объекта при settle остаётся один reliable пакет вместо постоянных 5 state-пакетов в секунду. Измерение общего сетевого эффекта требует runtime/profiling.
- Flare продолжает синхронизировать burn_left/lit раз в 0.5 с во время горения; Dynamite state каждые 0.1 с до взрыва. Их частоты не менялись, чтобы не ухудшить позиционную коррекцию/визуальный fuse без runtime замеров.
- Проверка только статическая. Godot parser/runtime, двухпроцессная физика и reconnect snapshot не запускались. Не считать T-54.5 закрытой до проверки settle RPC, позднего snapshot и корректности неподвижных/медленно движущихся pickup.


## Повторная сверка P-04/P-07 — актуальное состояние (2026-12-13)

- **P-04 drop ACK/refund уже реализован в текущем main.** `NetworkManager` принимает request_id, валидирует ready peer, возвращает cached result при повторном request, отправляет result на host-local или client. `PlayerController.drop_specific_slot()` сохраняет extracted slot в `_pending_network_drops`; отказ host возвращает предмет через `InventoryComponent.add_item()`, session end также возвращает pending drops. Поэтому исходный P-04 нельзя считать текущим отсутствием ACK/refund. Остаётся проверить runtime-сценарии capacity изменившегося инвентаря, повторного результата и disconnect.
- **P-07 частично закрыт визуальной репликацией.** Клиентская `DynamiteEntity._process()` не запускает gameplay fuse/explode; это сохраняет authority. Host после взрыва вызывает `Net.broadcast_dynamite_explosion()`, а client получает событие и `network_world_props.show_dynamite_explosion()` запускает ExplosionFX без gameplay damage/terrain. Следовательно, FX broadcast в коде есть; исходное утверждение аудита, что клиенты не получают визуальный взрыв, устарело. Остаётся визуально проверить fuse/particles и корректность late-join/snapshot; explosion event сам по себе не является историческим snapshot.
- **Flare client prediction присутствует.** Клиентский `FlareEntity._process()` уменьшает локальный `_time_left` и обновляет flicker, а host каждые 0.5 с корректирует burn_left/lit; по завершении host отправляет spent state. Runtime точность таймера и переход marker не проверены.

Эти уточнения относятся к статическому состоянию текущего main и не отменяют runtime-проверки из раздела «Что не считать доказанным без запуска».


## T-54.6 — prop snapshot validation (2026-12-13)

- В `NetworkManager._rpc_prop_snapshot()` фильтруются записи с положительным `net_id`, но уникальность ID и корректность transform проверяются только при применении snapshot.
- В `network_world_props.apply_snapshot()` добавлена client-side защита: записи с `net_id <= 0`, повторным ID, неизвестным `kind`, отсутствующим/не-Vector3 или не finite position/rotation пропускаются. Это предотвращает повторное создание replica по одному ID и некорректное размещение malformed prop в origin.
- Это защитная валидация входящего snapshot, не подтверждение, что host в штатном режиме генерирует дубликаты или malformed records.
- Статическая проверка. Godot parser/runtime, late join и двухпроцессная синхронизация не запускались.


## T-54.6 — prop spawn/state idempotency follow-up (2026-12-13)

- В client `network_world_props.spawn_prop()` добавлена защита от повторного reliable spawn с тем же положительным `net_id`: существующая replica получает state update вместо создания дубликата.
- `apply_state()` пропускает nodes, уже помеченные `queue_free()`. Это важно при snapshot replace: старые replicas удаляются отложенно, а новые создаются в том же кадре; queued-for-deletion объект больше не перехватывает первое совпадение ID в группе.
- Исправление снижает риск duplicate replicas при повторном spawn/snapshot и некорректного обновления удаляемого объекта. Транспортная доставка spawn остаётся reliable; это локальная идемпотентность на client.
- Статическая проверка. Godot parser/runtime, повторные RPC в реальной сессии и reconnect не запускались.


## T-54.7 — reconnect и prop snapshot limits (2026-12-13)

- Повторно сверены `NetworkManager`, `network_session_events.gd`, `main.gd` и `network_world_props.gd` на актуальном `main`.
- Reconnect после handshake: host отправляет текущий expedition save клиенту, если рейд активен; при загрузке mine client вызывает `Net.request_prop_snapshot()`. Host принимает запрос только от ready peer и формирует snapshot из живых host-owned pickups, flares и не exploded dynamite. Это предусмотренный путь восстановления, а не доказанная потеря `prop_spawn` при reconnect.
- Snapshot ограничен `props.size() <= 2000` на отправке и при приёме. Если host world превышает лимит, `send_prop_snapshot()` молча отбрасывает передачу; клиент не получает отказ/частичный snapshot и не может отличить «пустой мир» от превышения лимита. Лимит не подкреплён измерением или UX/error path. Это статически подтверждённый scalability/recovery gap, но фактическое достижение 2000 props не установлено.
- RPC payload дополнительно ограничивает размер каждого prop dictionary 20 полями, а клиент фильтрует положительные net_id и применяет более строгую проверку kind/transform в `apply_snapshot()`.
- Snapshot generation не включает props без положительного host net_id; это ожидаемо для authority-owned сетевых объектов. Исторический explosion FX не входит в snapshot.
- Не менял лимит и формат RPC: произвольный chunking/partial response потребовал бы отдельного протокола, sequence/complete marker и recovery semantics. Рекомендуется определить и протестировать безопасную политику до роста сетевого мира.
- Статический анализ. Godot runtime, reconnect двух клиентов, late join и сценарий более 2000 props не запускались.


## T-54.8 — authoritative actor position и stale corpse transaction (2026-12-13)

- Повторная сверка P-08: исходное утверждение о сравнении с `avatar.global_position` устарело для текущего main. `main.gd::_get_network_actor_position(peer_id)` возвращает host player global position для peer 1 и `target_position` remote avatar, если это конечный `Vector3`; fallback — avatar global position, при отсутствии avatar — `Vector3.INF`. Drop, pickup и corpse transaction handlers используют этот helper. Общая authoritative-позиция уже внедрена; остаются вопросы доверия к target_position/скоростной валидации и runtime точности сглаживания, но не заявленный stale-global-position defect.
- Повторная сверка P-10: stale corpse transaction больше не игнорируется без ответа. `NetworkManager._rpc_request_corpse_transaction()` при request_id <= last_id и отсутствии cache отправляет reliable rejected result с reason `stale_request`, snapshot `[]`, revision `-1`. Это снимает исходный путь вечного ожидания на стороне транспортного обработчика; UI/recovery поведение при пустом snapshot и -1 revision всё ещё следует проверить в runtime.
- Corpse pending offer/reservation очищаются при disconnect peer и session end в `network_lifecycle.gd`; request/cache lifecycle также peer/session-scoped в `network_manager.gd`. Не выявил подтверждённого нового статического дефекта в этой узкой проверке.
- Решение: закрыть статические findings P-08 и P-10 как исправленные/устаревшие, не объявляя runtime edge cases закрытыми. Не менял gameplay/RPC код без воспроизводимого дефекта.
- Статический анализ по актуальному main. Godot parser/runtime, потеря/повтор пакетов, disconnect во время corpse offer и reconnect не запускались.


## T-54.9 — stale corpse transaction UI recovery (2026-12-13)

- Проверен путь stale response end-to-end: `NetworkManager._rpc_request_corpse_transaction()` выдаёт `stale_request` с пустым snapshot и revision `-1`; `NetworkCorpseLootWindowUI.apply_transaction_result()` сбрасывал `request_pending`, оставлял старую revision и снова разрешал отправить транзакцию на той же revision. Поэтому ответ транспорта устранял вечное ожидание, но UI мог застрять в цикле повторных stale запросов.
- Исправлено: окно после `stale_request` запрашивает актуальный corpse snapshot и блокирует повторные операции до его получения. При неудаче отправки показывает явную ошибку, а не оставляет пользователя с бесконечно устаревшей revision.
- Коммиты исправления UI: `c908a8b`, `c669230` (последний уточняет сохранение статуса refresh в интерфейсе).
- Статический анализ по актуальному main; Godot parser/runtime, задержки/потери RPC и двухпроцессный тест не запускались.


## T-54.10 — corpse snapshot rejection and offer lifecycle (2026-12-13)

- Проверен отказной путь после stale transaction recovery: host snapshot request может вернуть revision `-1` при исчезнувшем трупе или отсутствии допустимой дистанции. `network_corpse_transactions.apply_snapshot()` раньше безусловно отбрасывал такой ответ, а UI не сбрасывал `request_pending`; окно оставалось заблокированным. Теперь отказ передаётся `NetworkCorpseLootWindowUI.apply_snapshot_error()` и сбрасывает pending с сообщением о невозможности обновить снимок.
- В `handle_item_commit()` найден offer leak: если corpse удалён между offer и commit, обработчик возвращал без освобождения `_network_corpse_pending_offers` и `_network_corpse_slot_reservations`. Теперь offer/reservation очищаются, а peer получает rejected transaction result с revision `-1`.
- Коммиты: `16e17dd` (snapshot rejection forwarding), `8c18b1d` (UI pending unlock), `730d610` (corpse removed offer cleanup).
- Статический анализ по актуальному main; Godot parser/runtime и сетевые race/disconnect тесты не запускались.


## T-54.11 — corpse slot invalidation offer cleanup (2026-12-13)

- В актуальном `network_corpse_transactions.handle_item_commit()` обнаружены ещё два отказных пути с удержанием pending offer/reservation: слот стал недоступен по индексу либо item/count/meta изменились после выдачи offer. Handler отправлял rejection, но оставлял reservation до peer/session cleanup, блокируя дальнейший loot на этом слоте.
- Исправлено: при подтверждённой host-side невозможности исполнить commit обе ветки удаляют pending offer и соответствующую slot reservation до отправки отказа. При malformed commit (неверный corpse key или accepted_count вне диапазона) offer по-прежнему сохраняется — некорректный пакет не должен иметь возможность отменить активную валидную транзакцию.
- Commit: `cd122b7` — `fix corpse loot reservation cleanup on slot invalidation`.
- Статический анализ по актуальному main; Godot parser/runtime и сетевые race/disconnect тесты не запускались.


## T-54.12 — inventory capacity changes during network grant/refund (risk; no protocol change)

- Проверен текущий `InventoryComponent.get_add_capacity()` / `add_item()` и client corpse grant flow. Клиент вычисляет accepted_count при получении item_offer, но фактически добавляет предмет только после host transaction result. Между offer и result локальный инвентарь может измениться; если `add_item()` возвращает remainder, corpse уже списан host по accepted_count, а клиент лишь выводит warning. Возможна потеря подтверждённой части предмета при конкурентном локальном заполнении инвентаря.
- Аналогичный recovery риск у client drop ACK/refund: отказ или session end возвращает extracted item через `add_item()`, но capacity могла измениться после drop request; остаток `add_item()` в текущем обработчике не сохраняется в pending recovery. Это не доказанная runtime потеря, а статически выявленный failure path при изменившейся capacity.
- Не менял protocol/UI в рамках этой проверки: безопасное решение требует локального capacity reservation/locking либо явного host refund/recovery механизма с idempotency, а не ad hoc повторного добавления. Рекомендуется отдельная задача и runtime tests для capacity shift, disconnect и delayed/replayed result.
- Проверка статическая по актуальному main; Godot runtime и multiplayer tests не запускались.

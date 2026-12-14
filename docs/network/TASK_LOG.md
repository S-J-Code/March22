# March22 — журнал сетевых задач и аудитов

### T-71 — восстановление профиля гостя

- Хост сохраняет гостевой профиль по UUID в слоте мира и выдаёт его адресно при загрузке экспедиции.
- `tests/network_guest_profile_check.tscn` в Godot 4.7.2 подтвердил запись гостевого инвентаря на хосте и его восстановление после перезапуска хоста. Второй клиент использовал тот же UUID и отдельную пустую папку данных.

### T-62 — сетевые операции станков

- Гость может положить предмет в допустимый пустой слот станции, забрать содержимое и последовательно собрать выходные слоты. Дополнительные сундуки используют отдельные ключи и поддерживают перенос, перестановку и разделение стаков.
- Синтезатор запускает производство за ресурсы общего сундука. Для заправки установленного баллона клиент резервирует его на время запроса, а хост списывает кислород из резервуара. При отказе клиент получает исходный баллон.
- Хост записывает состояние затронутой станции и результат операции в одном A/B поколении. При отсутствии места выдача остаётся в журнале клиента. Слот с изменившимся содержимым требует нового запроса.
- Два процесса Godot 4.7.2 подтвердили перенос баллона через слот генератора, заправку установленного баллона, запуск синтеза и сбор продукции, депозит в отдельный сундук, строительство и регрессию операций T-60.5 и T-61.

### T-61 — крафт рецептов верстака

- Хост принимает ID рецепта и верстака, проверяет дистанцию и ревизию общего сундука. Клиент резервирует личную долю до запроса. Хост рассчитывает остаток цены по рецепту и списывает его из общего сундука одной операцией.
- Результат или возврат личной доли фиксируется в клиентском checkpoint. Если предметы не помещаются, выдача остаётся в журнале и повторяется при изменении инвентаря.
- Два процесса Godot 4.7.2 подтвердили смешанную оплату, отказ по устаревшей ревизии и отказ при нехватке общих ингредиентов с возвратом личной доли.

### T-62 — первый блок

- Таймеры станков идут на хосте. Клиенты получают состояние станков, построек и прогрессии. Сбор росы и пуск или остановка сортировщика отправляются хосту.
- Гость может заказать постройку за ресурсы общего сундука. Хост проверяет чертёж, положение, дистанцию и ревизию, затем сохраняет оплату и запись о постройке в одном поколении A/B.
- В двух процессах проверены сбор росы с репликацией таймера и строительство фотомассива с оплатой из сундука. Перезапуск хоста после строительства и отдельные сценарии сортировщика пока не проверялись.
- Сетевые операции с ячейками отдельных станков, платные действия синтезатора и генератора O2, заправка экипировки и дополнительные сетевые сундуки остаются открытыми. Расход и выдача этих действий требуют отдельных контрактов.

### T-62 — перезарядка фильтра O₂

- Клиент может запросить перезарядку фильтра генератора за ресурс общего сундука. Хост проверяет расстояние, ревизию сундука и состояние генератора. Оплата и состояние генератора записываются в одном A/B поколении, при ошибке записи состояние откатывается.
- Состояния станков сохраняются в A/B при сохранении базы и восстанавливаются после загрузки. Проверка двух процессов Godot 4.7.2 подтвердила оплату из сундука и обновление генератора у клиента. Перезапуск хоста после записи ещё не проверялся.
- Переносы предметов в слоты станков, выдача из станков, запуск рецептов синтезатора и заправка личной экипировки остаются в работе.

### T-60.5 — закрыто

- Клиент сохраняет предметы в локальном резерве перед отправкой депозита. Подтверждение хоста закрывает резерв, отказ возвращает предметы. При нехватке места остаток возврата сохраняется и выдаётся автоматически, когда появляется место.
- При переподключении хост ищет результат в A/B журнале указанного мира. Для незавершённой операции хост сначала сохраняет отмену и только затем сообщает клиенту, что резерв можно вернуть.
- Godot 4.7.2, протокол 29. В двух локальных процессах проверены принятый депозит, отказ по устаревшей ревизии, разрыв связи с незавершённым депозитом и частичная выдача с восстановлением остатка. Проверка checkpoint отдельно покрывает отказ локальной записи и изоляцию миров.
- Перезапуск хоста в момент записи A/B поколения и повреждение обоих файлов не входили в этот прогон.

### Сундук: защита при изменении вместимости (2026-12-14)

- При нехватке места клиент сохраняет выданную часть и точный остаток вместе в checkpoint конкретного мира. При освобождении места или сверке с хостом после переподключения выдача продолжается по той же записи. Хост списывает предметы один раз, возврат через отдельный запрос для этой выдачи больше не используется.
- Обычный ответ хоста и сверка после переподключения используют один путь выдачи. Если checkpoint записать не удалось, изменение инвентаря отменяется, а запись о выдаче остаётся в журнале. Игрок получает уведомление, когда нужно освободить место.
- Кэш ответа хоста заполняется после записи итогового состояния в A/B store: повтор запроса после ошибки записи больше не должен получать преждевременный успешный ответ.
- В Godot 4.7.2 прошли headless запуск и проверка checkpoint с частичной выдачей, изоляцией миров, контролируемым отказом записи и закрытием операции после последней части. Живое переподключение и согласование клиентского депозита остаются отдельными проверками T-60.5.

Записи сохраняют исходную нумерацию документа v3. Исторические статусы нужно перепроверять по коду и текущему состоянию задачи.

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
### T-70 — сохранение мира и профиля владельца

- `SaveManager` хранит мировой контекст и профиль владельца раздельно. Один файл слота с версией формата фиксирует оба раздела вместе. Клиентские контрольные точки сундука берут инвентарь из профиля.
- Проверка в Godot 4.7.2 подтвердила загрузку плоского слота, повторную загрузку нового формата, восстановление из `.bak` и запрет записи слота в режиме с выключенной записью. Старый сценарий `tests/save_check.gd` не запустился из-за ссылки на отсутствующий тип `BatteryChargerStation`.
- Восстановление профиля гостя при подключении запланировано в T-71.


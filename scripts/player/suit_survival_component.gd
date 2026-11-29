class_name SuitSurvivalComponent
extends Node
## Компонент выживания костюма. Композиция — не синглтон, под кооператив.

# ═══════════════════════════════════════
# Сигналы
# ═══════════════════════════════════════
signal stats_changed()
signal breaches_changed(count: int)
signal buffs_changed(buffs: Dictionary)
signal player_died()

# ═══════════════════════════════════════
# Экспортируемые максимумы
# ═══════════════════════════════════════
@export var max_oxygen: float = 100.0
@export var max_integrity: float = 100.0
@export var max_battery: float = 100.0
@export var max_stamina_food: float = 100.0

# ═══════════════════════════════════════
# Текущие значения
# ═══════════════════════════════════════
var oxygen: float = 100.0
var integrity: float = 100.0
var battery: float = 100.0
var food: float = 100.0
var water: float = 100.0

# ═══════════════════════════════════════
# Ссылка на инвентарь
# ═══════════════════════════════════════
var inventory: InventoryComponent = null

# ── Прокачка характеристик (XP) и бег ──────────────────────
var player_stats: PlayerStatsComponent = null
var progression: ProgressionManager = null
var breach_chance_mult: float = 1.0
var lava_damage_mult: float = 1.0
var stamina: float = 100.0
var max_stamina: float = 100.0
var is_sprinting: bool = false
var is_exhausted: bool = false
var sprint_intent: bool = false
var current_weight_kg: float = 0.0
var _cached_enc: Dictionary = {}
var _survival_o2_mult: float = 1.0
var _survival_food_mult: float = 1.0

func bind_inventory(inv: InventoryComponent) -> void:
	inventory = inv

func bind_stats(st: PlayerStatsComponent) -> void:
	player_stats = st
	if player_stats:
		max_stamina = player_stats.get_max_stamina()
	stats_changed.emit()


# Тир костюма из ProgressionManager: целостность, шанс пробоины, термозащита.
func bind_progression(p: ProgressionManager) -> void:
	progression = p
	if progression == null:
		breach_chance_mult = 1.0
		lava_damage_mult = 1.0
		max_integrity = 100.0
	else:
		breach_chance_mult = progression.get_breach_chance_mult()
		lava_damage_mult = progression.get_lava_damage_mult()
		max_integrity = progression.get_suit_max_integrity()
	integrity = minf(integrity, max_integrity)
	stats_changed.emit()


# Бросок пробоины с учётом тира костюма (вместо randf() < chance на местах).
func roll_breach(base_chance: float) -> bool:
	return randf() < clampf(base_chance * breach_chance_mult, 0.0, 1.0)

# ═══════════════════════════════════════
# Константы
# ═══════════════════════════════════════
const BASE_O2_DRAIN: float = 0.14          # ед/сек (было 0.65)
const BREACH_O2_LEAK: float = 0.55          # ед/сек за каждую пробоину (было 1.8)
const MAX_BREACHES: int = 5
const SUFFOCATION_GRACE: float = 5.0       # секунд до смерти при oxygen=0
const DEPRESSURIZATION_DRAIN: float = 20.0 # ед/сек при integrity=0
const FOOD_DRAIN: float = 0.03
const WATER_DRAIN: float = 0.045
const FOOD_WATER_PENALTY_THRESHOLD: float = 20.0

# Бег и стамина
const SPRINT_STAMINA_DRAIN: float = 18.0      # ед/сек базовый расход стамины
const STAMINA_REGEN: float = 14.0             # ед/сек восстановление
const SPRINT_FOOD_WATER_MULT: float = 2.5     # доп. расход еды/воды при беге
const SPRINT_O2_MULT: float = 1.6             # доп. расход O2 при беге
const EXHAUST_RECOVER_RATIO: float = 0.20     # доля максимума для снятия истощения
const SPRINT_SPEED_BONUS: float = 0.55        # +55% к скорости при беге

# Буффы
const ADRENALINE_DUR: float = 45.0
const COAGULANT_DUR: float = 60.0
const ADRENALINE_SPEED_BONUS: float = 0.30
const ADRENALINE_DIG_BONUS: float = 0.35
const ADRENALINE_O2_MALUS: float = 0.25
const COAGULANT_BREACH_REDUCTION: float = 0.60

# ═══════════════════════════════════════
# Состояние
# ═══════════════════════════════════════
var breaches: int = 0
var is_dead: bool = false
var suffocation_timer: float = 0.0

var active_buffs: Dictionary = {}  # {"adrenaline": 45.0, "coagulant": 60.0}
var _external_weight_ratio: float = 0.0  # 0.0 = пусто, 1.0 = полный перегруз
var _external_is_moving: bool = false

var _emit_cooldown: float = 0.0
const EMIT_INTERVAL: float = 0.1  # 10 раз/сек

# ═══════════════════════════════════════
# _ready
# ═══════════════════════════════════════
func _ready() -> void:
	reset_suit()

# ═══════════════════════════════════════
# _process
# ═══════════════════════════════════════
func _process(delta: float) -> void:
	if is_dead:
		return

	# 1. Тикаем баффы
	var buffs_updated: bool = _tick_buffs(delta)

	# 1b. Стамина, бег и множители расхода от характеристик/перегруза
	_update_stamina(delta)

	# 2. Расход O2 через инвентарь
	if inventory:
		var o2_drain: float = _compute_o2_drain(delta)
		inventory.drain_equipped_o2(o2_drain)
		var of: Vector2 = inventory.get_o2_fill()
		oxygen = of.x
		max_oxygen = maxf(of.y, 1.0)
	else:
		var o2_drain: float = _compute_o2_drain(delta)
		oxygen = maxf(oxygen - o2_drain, 0.0)

	# 3. Проверка разгерметизации (integrity=0)
	if integrity <= 0.0 and oxygen > 0.0:
		var leak: float = DEPRESSURIZATION_DRAIN * delta
		if inventory:
			inventory.drain_equipped_o2(leak)
			var of2: Vector2 = inventory.get_o2_fill()
			oxygen = of2.x
		else:
			oxygen = maxf(oxygen - leak, 0.0)

	# 4. Синхронизация батареи из инвентаря + расход
	if inventory:
		var bf: Vector2 = inventory.get_battery_fill()
		battery = bf.x
		max_battery = maxf(bf.y, 1.0)

	# 5. Счётчик удушья
	if oxygen <= 0.0:
		suffocation_timer += delta
		if suffocation_timer >= SUFFOCATION_GRACE:
			_die()
	else:
		suffocation_timer = 0.0

	# 6. Расход еды/воды
	food = maxf(food - FOOD_DRAIN * _survival_food_mult * delta, 0.0)
	water = maxf(water - WATER_DRAIN * _survival_food_mult * delta, 0.0)

	# 7. Throttled сигнал
	_emit_cooldown += delta
	if _emit_cooldown >= EMIT_INTERVAL:
		_emit_cooldown = 0.0
		stats_changed.emit()

	if buffs_updated:
		buffs_changed.emit(active_buffs.duplicate())

	# 8. Лупы костюма: шипение пробоин и тяжёлое дыхание при нехватке O2
	if SoundManager.instance != null:
		var sm: SoundManager = SoundManager.instance
		sm.set_loop_active("hiss", breaches > 0, clampf(0.6 + 0.15 * float(breaches), 0.15, 1.5))
		sm.set_loop_active("breath", oxygen < 28.0, clampf(1.0 + (28.0 - oxygen) / 28.0, 0.15, 1.5))

# ═══════════════════════════════════════
# Внешние факторы (вызывается контроллером)
# ═══════════════════════════════════════
func set_external_factors(weight_ratio: float, is_moving: bool, sprinting: bool = false) -> void:
	_external_weight_ratio = weight_ratio
	_external_is_moving = is_moving
	sprint_intent = sprinting
	if inventory:
		current_weight_kg = inventory.get_total_weight()

# ═══════════════════════════════════════
# Множители для контроллера
# ═══════════════════════════════════════
func get_speed_multiplier(carry_weight_ratio: float) -> float:
	var mult: float = 1.0

	# Перегруз: со привязанными характеристиками штраф считается ступенчато
	# (см. _cached_enc, со смягчением от Силы). Линейный фолбэк остаётся только
	# без статов — иначе один и тот же вес штрафовал бы скорость дважды.
	if player_stats == null and carry_weight_ratio > 0.0:
		mult -= carry_weight_ratio * 0.5

	# Голод/жажда
	if food < FOOD_WATER_PENALTY_THRESHOLD or water < FOOD_WATER_PENALTY_THRESHOLD:
		mult *= 0.8

	# Адреналин
	if active_buffs.has("adrenaline"):
		mult *= (1.0 + ADRENALINE_SPEED_BONUS)

	# Перегруз и ловкость
	if player_stats:
		mult *= float(_cached_enc.get("speed_mult", 1.0)) * player_stats.get_agility_speed_mult()
		if is_sprinting:
			mult *= (1.0 + SPRINT_SPEED_BONUS)

	return maxf(mult, 0.2)

func get_dig_multiplier() -> float:
	var mult: float = 1.0
	if active_buffs.has("adrenaline"):
		mult *= (1.0 + ADRENALINE_DIG_BONUS)
	if player_stats:
		mult *= player_stats.get_dig_speed_mult()
	return mult

# ═══════════════════════════════════════
# Баффы
# ═══════════════════════════════════════
func apply_buff(buff_id: String, duration: float) -> void:
	# Обновляем или устанавливаем время
	active_buffs[buff_id] = duration
	buffs_changed.emit(active_buffs.duplicate())
	stats_changed.emit()

func remove_buff(buff_id: String) -> void:
	active_buffs.erase(buff_id)
	buffs_changed.emit(active_buffs.duplicate())
	stats_changed.emit()

func has_buff(buff_id: String) -> bool:
	return active_buffs.has(buff_id)

func get_buff_time_remaining(buff_id: String) -> float:
	return active_buffs.get(buff_id, 0.0)

# ═══════════════════════════════════════
# Получение урона
# ═══════════════════════════════════════
func take_suit_hit(integrity_damage: float, add_breach: bool = true) -> void:
	if is_dead:
		return

	integrity = maxf(integrity - integrity_damage, 0.0)

	var new_breach: bool = false
	if add_breach and breaches < MAX_BREACHES:
		breaches += 1
		new_breach = true
		breaches_changed.emit(breaches)

	# Хруст металла при новой пробоине, глухой удар — при обычном уроне
	if SoundManager.instance != null:
		SoundManager.instance.play_2d("suit_breach" if new_breach else "suit_hit", -6.0, 0.06, 120)

	stats_changed.emit()

# ═══════════════════════════════════════
# Ремонт пробоин
# ═══════════════════════════════════════
func patch_breach() -> bool:
	if breaches <= 0:
		return false

	breaches -= 1
	integrity = minf(integrity + 5.0, max_integrity)
	breaches_changed.emit(breaches)
	stats_changed.emit()
	return true

# ═══════════════════════════════════════
# Кислород
# ═══════════════════════════════════════
func refill_oxygen(amount: float) -> float:
	if inventory:
		var of: Vector2 = inventory.get_o2_fill()
		var needed: float = of.y - of.x
		var used: float = minf(amount, needed)
		if inventory.o2_tank_slot.item:
			var ch: float = inventory.o2_tank_slot.meta.get("charge", 0.0)
			inventory.o2_tank_slot.meta["charge"] = minf(ch + used, inventory.o2_tank_slot.meta.get("max_charge", 100.0))
			inventory.inventory_changed.emit()
		oxygen = minf(oxygen + used, of.y)
		stats_changed.emit()
		return used
	var needed: float = max_oxygen - oxygen
	var used: float = minf(amount, needed)
	oxygen += used
	stats_changed.emit()
	return used

# ═══════════════════════════════════════
# Батарея
# ═══════════════════════════════════════
func recharge_battery(amount: float) -> float:
	if inventory:
		var bf: Vector2 = inventory.get_battery_fill()
		var needed: float = bf.y - bf.x
		var used: float = minf(amount, needed)
		# Заряжаем напрямую в инвентарь
		if inventory.battery_slot.item:
			var ch: float = inventory.battery_slot.meta.get("charge", 0.0)
			inventory.battery_slot.meta["charge"] = minf(ch + used, inventory.battery_slot.meta.get("max_charge", 100.0))
			inventory.inventory_changed.emit()
		battery = minf(battery + used, bf.y)
		stats_changed.emit()
		return used
	var needed: float = max_battery - battery
	var used: float = minf(amount, needed)
	battery += used
	stats_changed.emit()
	return used

func consume_battery(amount: float) -> bool:
	if inventory:
		return inventory.drain_equipped_battery(amount)
	if battery <= 0.0:
		return false
	battery = maxf(battery - amount, 0.0)
	stats_changed.emit()
	return battery >= 0.0

# ═══════════════════════════════════════
# Еда/Вода
# ═══════════════════════════════════════
func restore_food_water(add_food: float, add_water: float) -> void:
	food = minf(food + add_food, max_stamina_food)
	water = minf(water + add_water, max_stamina_food)
	stats_changed.emit()

# ═══════════════════════════════════════
# Сброс (респаун)
# ═══════════════════════════════════════
func reset_suit() -> void:
	integrity = max_integrity
	if inventory:
		inventory.refill_equipped_o2_full()
		inventory.refill_equipped_battery_full()
		var of: Vector2 = inventory.get_o2_fill()
		oxygen = of.x; max_oxygen = maxf(of.y, 1.0)
		var bf: Vector2 = inventory.get_battery_fill()
		battery = bf.x; max_battery = maxf(bf.y, 1.0)
	else:
		oxygen = max_oxygen
		battery = max_battery
	food = max_stamina_food
	water = max_stamina_food
	breaches = 0
	stamina = max_stamina
	is_sprinting = false
	is_exhausted = false
	sprint_intent = false
	is_dead = false
	suffocation_timer = 0.0
	active_buffs.clear()
	_external_weight_ratio = 0.0
	_external_is_moving = false
	_emit_cooldown = 0.0
	breaches_changed.emit(breaches)
	buffs_changed.emit({})
	stats_changed.emit()

# ═══════════════════════════════════════
# Приватное
# ═══════════════════════════════════════

func _tick_buffs(delta: float) -> bool:
	var changed: bool = false
	var expired: PackedStringArray = []

	for buff_id: String in active_buffs.keys():
		var remaining: float = active_buffs[buff_id] - delta
		if remaining <= 0.0:
			expired.append(buff_id)
		else:
			active_buffs[buff_id] = remaining
			changed = true

	for expired_id: String in expired:
		active_buffs.erase(expired_id)
		changed = true

	return changed

func _compute_o2_drain(delta: float) -> float:
	var drain: float = BASE_O2_DRAIN

	# Пробоины (с учётом коагулянта)
	var effective_breaches: int = breaches
	if active_buffs.has("coagulant"):
		# Коагулянт снижает утечку на 60%
		var reduced_breach_leak: float = breaches * BREACH_O2_LEAK * (1.0 - COAGULANT_BREACH_REDUCTION)
		drain += reduced_breach_leak
	else:
		drain += breaches * BREACH_O2_LEAK

	# Побочка адреналина
	if active_buffs.has("adrenaline"):
		drain *= (1.0 + ADRENALINE_O2_MALUS)

	# Штраф голода/жажды
	if food < FOOD_WATER_PENALTY_THRESHOLD or water < FOOD_WATER_PENALTY_THRESHOLD:
		drain *= 1.15

	return drain * delta * _survival_o2_mult


# ── Стамина бега и множители расхода (характеристики + перегруз) ──
func _update_stamina(delta: float) -> void:
	_survival_o2_mult = 1.0
	_survival_food_mult = 1.0

	if player_stats == null:
		is_sprinting = false
		return

	max_stamina = player_stats.get_max_stamina()
	_cached_enc = player_stats.get_encumbrance_info(current_weight_kg)

	var base_mult: float = player_stats.get_base_survival_drain_mult()
	var enc_surv: float = float(_cached_enc.get("survival_drain_mult", 1.0))
	_survival_o2_mult = enc_surv * base_mult
	_survival_food_mult = enc_surv * base_mult

	var can_sprint: bool = bool(_cached_enc.get("can_sprint", true))
	is_sprinting = sprint_intent and not is_exhausted and can_sprint

	if is_sprinting:
		var sprint_cost: float = player_stats.get_sprint_cost_mult()
		var drain: float = SPRINT_STAMINA_DRAIN * float(_cached_enc.get("stamina_drain_mult", 1.0)) * sprint_cost * delta
		stamina = maxf(stamina - drain, 0.0)
		if stamina <= 0.0:
			stamina = 0.0
			is_exhausted = true
			is_sprinting = false
		else:
			_survival_food_mult *= SPRINT_FOOD_WATER_MULT * sprint_cost
			_survival_o2_mult *= SPRINT_O2_MULT * sprint_cost
	else:
		stamina = minf(stamina + STAMINA_REGEN * player_stats.get_stamina_regen_mult() * delta, max_stamina)
		if is_exhausted and stamina >= max_stamina * EXHAUST_RECOVER_RATIO:
			is_exhausted = false


func _die() -> void:
	if is_dead:
		return
	is_dead = true
	player_died.emit()

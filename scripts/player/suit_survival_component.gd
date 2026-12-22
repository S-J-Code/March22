class_name SuitSurvivalComponent
extends Node
## Компонент выживания костюма. Композиция — не синглтон, под кооператив.
signal suffocation_changed(active: bool, time_left: float, total: float)
signal stats_changed()
signal breaches_changed(count: int)
signal buffs_changed(buffs: Dictionary)
signal player_died()
signal talent_hit()
signal environment_changed(kind: int, drain_mult: float)
signal contamination_changed(value: float)
signal suit_hit(integrity_lost: float, new_breach: bool)

enum EnvKind { BASE_HUB, BASE_YARD, SURFACE, MINE }

@export var max_oxygen: float = 100.0
@export var max_integrity: float = 100.0
@export var max_battery: float = 100.0
@export var max_stamina_food: float = 100.0

var oxygen: float = 100.0
var integrity: float = 100.0
var battery: float = 100.0
var food: float = 100.0
var water: float = 100.0

var inventory: InventoryComponent = null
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

# Константы-фолбэки (переопределяются из GameDB player_rpg.json)
const BASE_O2_DRAIN: float = 0.14
const BREACH_O2_LEAK: float = 0.55
const MAX_BREACHES: int = 5
const SUFFOCATION_GRACE: float = 15.0
const FOOD_DRAIN: float = 0.03
const WATER_DRAIN: float = 0.045
const FOOD_WATER_PENALTY_THRESHOLD: float = 20.0

const SPRINT_STAMINA_DRAIN: float = 18.0
const STAMINA_REGEN: float = 14.0
const SPRINT_FOOD_WATER_MULT: float = 2.5
const SPRINT_O2_MULT: float = 1.6
const EXHAUST_RECOVER_RATIO: float = 0.20
const SPRINT_SPEED_BONUS: float = 0.55

const ADRENALINE_DUR: float = 60.0
const COAGULANT_DUR: float = 15.0
const ADRENALINE_SPEED_BONUS: float = 0.30
const ADRENALINE_DIG_BONUS: float = 0.35

# Только открытые пробоины дают утечку. Под каждой заплаткой остаётся одна пробоина.
var breaches: int = 0
var patch_seconds_left: Array[float] = []
var zero_integrity_elapsed: float = 0.0
var is_dead: bool = false
var suffocation_timer: float = 0.0
var _was_suffocating: bool = false
# На базе (current_level == 0) скафандр не тратит O2 и не задыхается даже без баллона.
var suit_ranks: Dictionary = {}
var suit_owned: Dictionary = {}
var suit_lost: Dictionary = {}
var suit_revision: int = 0

func apply_network_suit_state(state: Dictionary) -> void:
	suit_revision = state["suit_revision"]
	suit_ranks = state["suit_ranks"].duplicate(true)
	suit_owned = state["suit_owned"].duplicate(true)
	suit_equipped = state["suit_equipped"].duplicate(true)
	suit_lost = state["suit_lost"].duplicate(true)
	stats_changed.emit()
var suit_equipped: Dictionary = {}
var suit_plate_used: bool = false
var _seal_elapsed: float = 0.0

func suit_rank(id: String) -> int:
	return clampi(int(suit_ranks.get(id, 0)), 0, 4)

func suit_rank_total() -> int:
	var total := 0
	for id: String in GameDB.suit_db.get("branches", {}):
		total += suit_rank(id)
	return total

func suit_bonus(id: String) -> float:
	var values: Array = GameDB.suit_db.get("branches", {}).get(id, {}).get("values", [])
	var rank := suit_rank(id)
	return float(values[rank - 1]) if rank > 0 and rank <= values.size() else 0.0

func suit_module(id: String, stat: String, fallback: float) -> float:
	var module: Dictionary = GameDB.suit_db.get("modules", {}).get(id, {})
	var slot: String = module.get("slot", "")
	if slot.is_empty() or suit_equipped.get(slot, "") != id or not suit_owned.has(id):
		return fallback
	return float(module.get("effects", {}).get(stat, fallback))

func suit_module_mass() -> float:
	var total := 0.0
	for id: String in GameDB.suit_db.get("modules", {}):
		total += suit_module(id, "mass", 0.0)
	return total

func _tick_suit_seal(delta: float) -> void:
	var interval := suit_module("chest_sealant", "seconds", 0.0)
	if interval <= 0.0 or safe_zone or breaches <= 0 or inventory == null:
		_seal_elapsed = 0.0
		return
	_seal_elapsed = minf(_seal_elapsed + delta, interval)
	if _seal_elapsed < interval:
		return
	for i in range(inventory.get_backpack_capacity()):
		var item := inventory.get_slot("backpack", i).get("item") as ItemData
		if item != null and item.id == "patch_kit" and inventory.consume_from_slot("backpack", i):
			patch_breach()
			_seal_elapsed = 0.0
			break

var safe_zone: bool = false

var env_kind: int = EnvKind.BASE_HUB
var env_o2_drain_mult: float = 1.0
var env_breach_chance_per_sec: float = 0.0
var spore_contamination: float = 0.0 # 0.0 .. 1.0

var active_buffs: Dictionary = {}
var _external_weight_ratio: float = 0.0
var _external_is_moving: bool = false

var _emit_cooldown: float = 0.0
const EMIT_INTERVAL: float = 0.1


static func _db() -> Variant:
	var loop := Engine.get_main_loop()
	if loop is SceneTree and (loop as SceneTree).root != null:
		return (loop as SceneTree).root.get_node_or_null("GameDB")
	return null


func _surv_cfg() -> Dictionary:
	var db: Variant = _db()
	return db.get_rpg_section("survival") if db != null else {}


func _sprint_cfg() -> Dictionary:
	var db: Variant = _db()
	return db.get_rpg_section("sprint_and_dodge") if db != null else {}


func _buff_cfg() -> Dictionary:
	var db: Variant = _db()
	return db.get_rpg_section("buffs") if db != null else {}


func get_effect_definition(effect_id: String) -> Dictionary:
	var db: Variant = _db()
	if db == null:
		return {}
	return db.get_rpg_section("status_effects").get(effect_id, {})


func try_apply_effect(effect_id: String) -> bool:
	var definition: Dictionary = get_effect_definition(effect_id)
	var duration: float = float(definition.get("duration_sec", 0.0))
	if duration <= 0.0 or is_dead:
		return false
	if definition.get("reapply", "refresh") == "extend":
		duration += get_buff_time_remaining(effect_id)
	apply_buff(effect_id, duration)
	return true


func bind_inventory(inv: InventoryComponent) -> void:
	inventory = inv


func bind_stats(st: PlayerStatsComponent) -> void:
	if player_stats != null and player_stats != st:
		player_stats.set_temporary_bonuses({})
	player_stats = st
	if player_stats:
		sync_stat_buffs()
	stats_changed.emit()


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


func roll_breach(base_chance: float) -> bool:
	return randf() < clampf(base_chance * breach_chance_mult, 0.0, 1.0)


func set_environment(kind: int, drain_mult: float, breach_rate: float = 0.0) -> void:
	env_kind = kind
	env_o2_drain_mult = maxf(drain_mult, 0.0)
	env_breach_chance_per_sec = maxf(breach_rate, 0.0)
	safe_zone = (kind == EnvKind.BASE_HUB)
	if safe_zone:
		suit_plate_used = false
	environment_changed.emit(env_kind, env_o2_drain_mult)


func add_spore_contamination(amount: float) -> void:
	var next_val: float = clampf(spore_contamination + amount * suit_module("helmet_filter", "spores", 1.0), 0.0, 1.0)
	if not is_equal_approx(next_val, spore_contamination):
		spore_contamination = next_val
		contamination_changed.emit(spore_contamination)


func clear_spore_contamination() -> void:
	if spore_contamination > 0.0:
		spore_contamination = 0.0
		contamination_changed.emit(0.0)


func _ready() -> void:
	reset_suit()


func _process(delta: float) -> void:
	if is_dead:
		return

	var scfg: Dictionary = _surv_cfg()
	# Учитываем остаток до обновления баффов, чтобы точно обработать их окончание.
	var suffocation_pause: float = get_buff_time_remaining("coagulant")
	var buffs_updated: bool = _tick_buffs(delta)
	if not safe_zone and not patch_seconds_left.is_empty():
		_tick_patches(delta)
	_tick_suit_seal(delta)
	_update_stamina(delta)

	if safe_zone:
		# База: атмосфера безопасна, баллон не расходуется и удушье невозможно.
		oxygen = max_oxygen
		suffocation_timer = 0.0
		if _was_suffocating:
			_was_suffocating = false
			suffocation_changed.emit(false, SUFFOCATION_GRACE, SUFFOCATION_GRACE)
	else:
		if inventory:
			var o2_drain: float = _compute_o2_drain(delta)
			inventory.drain_equipped_o2(o2_drain)
			var of: Vector2 = inventory.get_o2_fill()
			oxygen = of.x
			max_oxygen = maxf(of.y, 1.0)
		else:
			var o2_drain: float = _compute_o2_drain(delta)
			oxygen = maxf(oxygen - o2_drain, 0.0)

		if integrity <= 0.0:
			_tick_zero_integrity(delta)

		var grace: float = float(scfg.get("suffocation_grace_sec", SUFFOCATION_GRACE))
		if oxygen <= 0.0:
			suffocation_timer += maxf(delta - suffocation_pause, 0.0)
			_was_suffocating = true
			var left: float = maxf(grace - suffocation_timer, 0.0)
			suffocation_changed.emit(true, left, grace)
			if suffocation_timer >= grace:
				_die()
		else:
			suffocation_timer = 0.0
			if _was_suffocating:
				_was_suffocating = false
				suffocation_changed.emit(false, grace, grace)

	if inventory:
		var bf: Vector2 = inventory.get_battery_fill()
		battery = bf.x
		max_battery = maxf(bf.y, 1.0)

	# В Хабе (safe_zone) голод и жажда стоят, как и расход O2.
	if not safe_zone:
		var f_drain: float = float(scfg.get("food_drain", FOOD_DRAIN))
		var w_drain: float = float(scfg.get("water_drain", WATER_DRAIN))
		food = maxf(food - f_drain * _survival_food_mult * delta, 0.0)
		water = maxf(water - w_drain * _survival_food_mult * delta, 0.0)
		if env_breach_chance_per_sec > 0.0 and randf() < env_breach_chance_per_sec * delta:
			take_suit_hit(3.5, roll_breach(0.28))

	_emit_cooldown += delta
	if _emit_cooldown >= EMIT_INTERVAL:
		_emit_cooldown = 0.0
		stats_changed.emit()

	if buffs_updated:
		buffs_changed.emit(active_buffs.duplicate())

	if SoundManager.instance != null:
		var sm: SoundManager = SoundManager.instance
		sm.set_loop_active("hiss", breaches > 0, clampf(0.6 + 0.15 * float(breaches), 0.15, 1.5))
		var o2_warn_thr: float = 0.15 * maxf(max_oxygen, 1.0)
		var breath_on: bool = (not safe_zone) and oxygen > 0.0 and oxygen < o2_warn_thr
		sm.set_loop_active("breath", breath_on, clampf(0.85 + (o2_warn_thr - oxygen) / maxf(o2_warn_thr, 0.001) * 0.65, 0.15, 1.5))


# Шум удара по костюму: монстры слышат боль игрока (12 м по умолчанию).
func _announce_hurt_noise() -> void:
	var node := get_parent() as Node3D
	if node == null or not is_instance_valid(node):
		return
	NoiseBus.emit_noise(node.global_position, "player_hurt", 1.0, node)


func consume_stamina(amount: float) -> void:
	if amount <= 0.0:
		return
	stamina = maxf(stamina - amount, 0.0)
	if stamina <= 0.0:
		stamina = 0.0
		is_exhausted = true
		is_sprinting = false
	stats_changed.emit()


func set_external_factors(weight_ratio: float, is_moving: bool, sprinting: bool = false) -> void:
	_external_weight_ratio = weight_ratio
	_external_is_moving = is_moving
	sprint_intent = sprinting
	if inventory:
		current_weight_kg = inventory.get_total_weight()


func get_speed_multiplier(carry_weight_ratio: float) -> float:
	var scfg: Dictionary = _surv_cfg()
	var bcfg: Dictionary = _buff_cfg()
	var spcfg: Dictionary = _sprint_cfg()
	var mult: float = 1.0

	if player_stats == null and carry_weight_ratio > 0.0:
		mult -= carry_weight_ratio * 0.5

	var thr: float = float(scfg.get("food_water_penalty_threshold", FOOD_WATER_PENALTY_THRESHOLD))
	if food < thr or water < thr:
		mult *= float(scfg.get("hungry_speed_mult", 0.80))

	if active_buffs.has("adrenaline"):
		mult *= (1.0 + float(get_effect_definition("adrenaline").get("speed_bonus", bcfg.get("adrenaline_speed_bonus", ADRENALINE_SPEED_BONUS))))
	if active_buffs.has("meal_bat"):
		mult *= 1.0 + float(get_effect_definition("meal_bat").get("speed_bonus", 0.0))

	if player_stats:
		mult *= float(_cached_enc.get("speed_mult", 1.0)) * player_stats.get_agility_speed_mult()
		if is_sprinting:
			mult *= (1.0 + float(spcfg.get("sprint_speed_bonus", SPRINT_SPEED_BONUS)))

	return maxf(mult, 0.2)


func get_dig_multiplier() -> float:
	var bcfg: Dictionary = _buff_cfg()
	var mult: float = 1.0
	if active_buffs.has("adrenaline"):
		mult *= (1.0 + float(get_effect_definition("adrenaline").get("dig_bonus", bcfg.get("adrenaline_dig_bonus", ADRENALINE_DIG_BONUS))))
	if player_stats:
		mult *= player_stats.get_dig_speed_mult()
	return mult


# Пересчитываем временные характеристики и прямые бонусы из активных эффектов.
# Вызывается также после восстановления сохранения.
func sync_stat_buffs() -> void:
	if player_stats == null:
		return
	var bonuses: Dictionary = {}
	var carry_bonus_kg: float = 0.0
	var throw_range_bonus: float = 0.0
	for buff_id: String in active_buffs:
		var definition: Dictionary = get_effect_definition(buff_id)
		carry_bonus_kg += float(definition.get("carry_bonus_kg", 0.0))
		throw_range_bonus += float(definition.get("throw_range_bonus", 0.0))
		var values: Dictionary = definition.get("stats", {})
		for stat_id: String in values:
			bonuses[stat_id] = int(bonuses.get(stat_id, 0)) + int(values[stat_id])
	player_stats.set_temporary_bonuses(bonuses, carry_bonus_kg, throw_range_bonus)
	max_stamina = player_stats.get_max_stamina()
	stamina = minf(stamina, max_stamina)


func apply_configured_stat_buff(buff_id: String) -> bool:
	var definition: Dictionary = get_effect_definition(buff_id)
	if (definition.get("stats", {}) as Dictionary).is_empty():
		return false
	return try_apply_effect(buff_id)


func apply_buff(buff_id: String, duration: float) -> void:
	if buff_id.is_empty() or duration <= 0.0:
		return
	# Повторное употребление обновляет длительность без сложения бонусов.
	active_buffs[buff_id] = duration
	sync_stat_buffs()
	buffs_changed.emit(active_buffs.duplicate())
	stats_changed.emit()


func remove_buff(buff_id: String) -> void:
	active_buffs.erase(buff_id)
	sync_stat_buffs()
	buffs_changed.emit(active_buffs.duplicate())
	stats_changed.emit()


func has_buff(buff_id: String) -> bool:
	return active_buffs.has(buff_id)


func get_buff_time_remaining(buff_id: String) -> float:
	return active_buffs.get(buff_id, 0.0)

func can_use_coagulant() -> bool:
	if is_dead or safe_zone or not _was_suffocating:
		return false
	var current_oxygen: float = inventory.get_o2_fill().x if inventory != null else oxygen
	return current_oxygen <= 0.0

func extend_coagulant(duration: float) -> void:
	apply_buff("coagulant", get_buff_time_remaining("coagulant") + duration)

func restore_suffocation_timer(elapsed: float) -> void:
	suffocation_timer = maxf(elapsed, 0.0) if oxygen <= 0.0 else 0.0
	_was_suffocating = oxygen <= 0.0 and (suffocation_timer > 0.0 or has_buff("coagulant"))


func take_suit_hit(integrity_damage: float, add_breach: bool = true, damage_mult: float = 1.0) -> void:
	if integrity_damage > 0:
		talent_hit.emit()
	if is_dead:
		return

	var integrity_before := integrity
	integrity = maxf(integrity - integrity_damage * damage_mult * (1.0 - suit_bonus("armor")), 0.0)
	_announce_hurt_noise()

	# Износ экипированных канистр и рюкзака при ударах монстров / лавы
	if inventory != null and integrity_damage > 0.0:
		var gear_wear: float = integrity_damage * 0.08
		inventory.damage_item_durability("ore_canister", 0, gear_wear)
		inventory.damage_item_durability("slag_canister", 0, gear_wear)
		inventory.damage_item_durability("backpack_equip", 0, gear_wear)

	var new_breach: bool = false
	if add_breach and can_add_breach():
		if integrity_damage > 0.0 and not suit_plate_used and suit_module("chest_plate", "mass", 0.0) > 0.0:
			suit_plate_used = true
			add_breach = false
	if add_breach and can_add_breach():
		breaches += 1
		new_breach = true
		breaches_changed.emit(breaches)

	if SoundManager.instance != null:
		SoundManager.instance.play_2d("suit_breach" if new_breach else "suit_hit", -6.0, 0.06, 120)

	var lost := integrity_before - integrity
	if lost > 0.0 or new_breach:
		suit_hit.emit(lost, new_breach)
	stats_changed.emit()


func get_suffocation_progress() -> float:
	if is_dead or safe_zone or oxygen > 0.0:
		return 0.0
	var grace := float(_surv_cfg().get("suffocation_grace_sec", SUFFOCATION_GRACE))
	return clampf(suffocation_timer / maxf(grace, 0.01), 0.0, 1.0)


func patch_breach() -> bool:
	if breaches <= 0:
		return false

	breaches -= 1
	patch_seconds_left.append(get_patch_duration())
	breaches_changed.emit(breaches)
	stats_changed.emit()
	return true


func get_zero_integrity_interval() -> float:
	return maxf(1.0, float(_surv_cfg().get("zero_integrity_breach_interval_sec", 60.0)))


func can_add_breach() -> bool:
	return breaches + patch_seconds_left.size() < get_breach_limit()


func _tick_zero_integrity(delta: float) -> void:
	var interval: float = get_zero_integrity_interval()
	zero_integrity_elapsed += delta
	while zero_integrity_elapsed >= interval and can_add_breach():
		zero_integrity_elapsed -= interval
		take_suit_hit(0.0, true)
	if zero_integrity_elapsed >= interval:
		zero_integrity_elapsed = fmod(zero_integrity_elapsed, interval)


func get_breach_limit() -> int:
	return maxi(0, int(_surv_cfg().get("max_breaches", MAX_BREACHES)))


func get_patch_duration() -> float:
	return maxf(1.0, float(_surv_cfg().get("patch_lifetime_sec", 480.0)))


func restore_patches(saved: Variant) -> void:
	patch_seconds_left.clear()
	if saved is not Array:
		return
	var limit: int = get_breach_limit()
	var duration: float = get_patch_duration()
	for entry: Variant in saved:
		if breaches + patch_seconds_left.size() >= limit:
			break
		if entry is float or entry is int:
			var left: float = float(entry)
			if is_finite(left) and left > 0.0:
				patch_seconds_left.append(minf(left, duration))


func _tick_patches(delta: float) -> void:
	var previous: int = breaches
	for i in range(patch_seconds_left.size() - 1, -1, -1):
		patch_seconds_left[i] -= delta
		if patch_seconds_left[i] <= 0.0:
			patch_seconds_left.remove_at(i)
			breaches += 1
	if breaches != previous:
		breaches_changed.emit(breaches)
		stats_changed.emit()


func seal_all_breaches() -> void:
	zero_integrity_elapsed = 0.0
	patch_seconds_left.clear()
	breaches = 0
	breaches_changed.emit(0)
	stats_changed.emit()


func repair_suit_step(steps: int = 1) -> void:
	var heal_amount: float = max_integrity * CraftRecipes.get_suit_repair_ratio_per_step() * steps
	integrity = minf(integrity + heal_amount, max_integrity)
	if integrity > 0.0:
		zero_integrity_elapsed = 0.0
	stats_changed.emit()


func repair_suit_at_station(steps: int) -> void:
	if steps <= 0:
		return
	repair_suit_step(steps)
	seal_all_breaches()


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


func recharge_battery(amount: float) -> float:
	if inventory:
		var bf: Vector2 = inventory.get_battery_fill()
		var needed: float = bf.y - bf.x
		var used: float = minf(amount, needed)
		if inventory.battery_slot.item:
			var ch: float = inventory.battery_slot.meta.get("charge", 0.0)
			inventory.battery_slot.meta["charge"] = minf(ch + used, inventory.battery_slot.meta.get("max_charge", 100.0))
			# Зарядка — не расход: история для прогноза таймера начинается заново.
			inventory.reset_battery_drain_history()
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


func restore_food_water(add_food: float, add_water: float) -> void:
	food = minf(food + add_food, max_stamina_food)
	water = minf(water + add_water, max_stamina_food)
	stats_changed.emit()


func reset_suit() -> void:
	zero_integrity_elapsed = 0.0
	patch_seconds_left.clear()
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
	spore_contamination = 0.0
	contamination_changed.emit(0.0)
	stamina = max_stamina
	is_sprinting = false
	is_exhausted = false
	sprint_intent = false
	is_dead = false
	suffocation_timer = 0.0
	_was_suffocating = false
	suffocation_changed.emit(false, SUFFOCATION_GRACE, SUFFOCATION_GRACE)
	active_buffs.clear()
	sync_stat_buffs()
	_external_weight_ratio = 0.0
	_external_is_moving = false
	_emit_cooldown = 0.0
	breaches_changed.emit(breaches)
	buffs_changed.emit({})
	stats_changed.emit()


func _tick_buffs(delta: float) -> bool:
	var changed: bool = false
	var expired: PackedStringArray = []

	for buff_id: String in active_buffs.keys():
		var remaining: float = active_buffs[buff_id] - delta
		if remaining <= 0.0:
			expired.append(buff_id)
		else:
			active_buffs[buff_id] = remaining

	for expired_id: String in expired:
		active_buffs.erase(expired_id)
		changed = true
	if not expired.is_empty():
		sync_stat_buffs()

	return changed


# Расход O2 в секунду при текущих условиях. Нужен HUD для прогноза таймера:
# запрашивает через _compute_o2_drain без побочного списания батареи ресайклером.
func get_o2_drain_per_second() -> float:
	return _compute_o2_drain(1.0, false)


func _compute_o2_drain(delta: float, consume_recycler: bool = true) -> float:
	var scfg: Dictionary = _surv_cfg()
	var drain: float = float(scfg.get("base_o2_drain", BASE_O2_DRAIN)) * env_o2_drain_mult
	var breach_leak: float = float(scfg.get("breach_o2_leak", BREACH_O2_LEAK))
	var o2_mult := suit_module("back_recycler", "oxygen", 1.0)
	if drain > 0.0 and o2_mult < 1.0:
		var recycler_ready: bool = false
		if consume_recycler:
			recycler_ready = consume_battery(suit_module("back_recycler", "battery", 0.0) * delta)
		else:
			# Прогноз не должен списывать заряд: проверяем только наличие питания.
			recycler_ready = inventory != null and inventory.battery_slot.get("item") != null \
				and float((inventory.battery_slot.get("meta", {}) as Dictionary).get("charge", 0.0)) > 0.0
		if recycler_ready:
			drain *= o2_mult
	drain += breaches * breach_leak * (1.0 - suit_bonus("seal"))

	var thr: float = float(scfg.get("food_water_penalty_threshold", FOOD_WATER_PENALTY_THRESHOLD))
	if food < thr or water < thr:
		drain *= float(scfg.get("hungry_o2_mult", 1.15))

	# Изношенный клапан баллона подтравливает (до +40% к расходу O2)
	if inventory != null and inventory.o2_tank_slot.get("item") != null:
		var tank_eff: float = InventoryComponent.get_efficiency_mult(inventory.o2_tank_slot)
		var valve_leak_mult: float = 1.0 + (1.0 - tank_eff) * 0.80
		drain *= valve_leak_mult

	return drain * delta * _survival_o2_mult


func _update_stamina(delta: float) -> void:
	_survival_o2_mult = 1.0
	_survival_food_mult = 1.0

	if player_stats == null:
		is_sprinting = false
		return

	var spcfg: Dictionary = _sprint_cfg()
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
		var st_drain: float = float(spcfg.get("sprint_stamina_drain", SPRINT_STAMINA_DRAIN))
		var drain: float = st_drain * float(_cached_enc.get("stamina_drain_mult", 1.0)) * sprint_cost * delta
		stamina = maxf(stamina - drain, 0.0)
		if stamina <= 0.0:
			stamina = 0.0
			is_exhausted = true
			is_sprinting = false
		else:
			_survival_food_mult *= float(spcfg.get("sprint_food_water_mult", SPRINT_FOOD_WATER_MULT)) * sprint_cost
			_survival_o2_mult *= float(spcfg.get("sprint_o2_mult", SPRINT_O2_MULT)) * sprint_cost
	else:
		var st_regen: float = float(spcfg.get("stamina_regen", STAMINA_REGEN))
		if active_buffs.has("meal_mite"):
			st_regen *= 1.0 + float(get_effect_definition("meal_mite").get("stamina_regen_bonus", 0.0))
		var rec_ratio: float = float(spcfg.get("exhaust_recover_ratio", EXHAUST_RECOVER_RATIO))
		stamina = minf(stamina + st_regen * player_stats.get_stamina_regen_mult() * delta, max_stamina)
		if is_exhausted and stamina >= max_stamina * rec_ratio:
			is_exhausted = false
			
func _die() -> void:
	if is_dead:
		return
	is_dead = true
	_was_suffocating = false
	suffocation_changed.emit(false, 0.0, SUFFOCATION_GRACE)
	if SoundManager.instance != null:
		SoundManager.instance.set_loop_active("hiss", false)
		SoundManager.instance.set_loop_active("breath", false)
	player_died.emit()

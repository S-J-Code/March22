class_name NoiseBus extends RefCounted
# Единая шина шума: громкий мир слышен монстрам.
#
# Источники (игрок, динамит, лифт, падение предметов) публикуют событие, а все узлы
# группы "noise_listeners" (HearingComponent врагов) получают его синхронно, без
# _process и без raycast'ов: расстояние + число твёрдых клеток между источником и
# слушателем (WorldManager.grid_occlusion_cells) + цепочка множителей.
#
# Инварианты: НИКОГДА не создаём чанки (только _get_cached_density), SoundManager
# может отсутствовать, GameDB может отсутствовать — работаем на фолбэках.

const GROUP: String = "noise_listeners"

# Фолбэки (перекрываются res://data/noise.json).
const BASE_RADII: Dictionary = {
	"step_walk": 2.5,
	"step_sprint": 9.0,
	"step_sneak": 0.8,
	"drill_idle": 5.0,
	"drill_rock": 12.0,
	"drill_ore": 14.0,
	"pickaxe_hit": 10.0,
	"item_drop": 6.0,
	"flare_land": 8.0,
	"flamer": 18.0,
	"laser": 26.0,
	"dynamite": 32.0,
	"player_hurt": 12.0,
	"elevator": 20.0,
}

const SURFACE_KEYS: Array[String] = ["stone", "dirt_dust", "slime", "water", "lava"]
const SURFACE_MULTS: Array[float] = [1.0, 0.7, 0.8, 1.4, 1.5]
const ENCUMBRANCE_MULTS: Array[float] = [1.0, 1.15, 1.3, 1.45, 1.6]
const DEFAULT_OCCLUSION_PER_CELL: float = 2.5
const DEFAULT_CONTINUOUS_INTERVAL: float = 0.4

# Троттлинг непрерывных источников: source_id -> msec последней публикации.
static var _continuous_last: Dictionary = {}


static func _db() -> Variant:
	var loop := Engine.get_main_loop()
	if loop is SceneTree and (loop as SceneTree).root != null:
		return (loop as SceneTree).root.get_node_or_null("GameDB")
	return null


static func _cfg() -> Dictionary:
	var db: Variant = _db()
	if db != null and "noise_db" in db:
		var cfg: Variant = db.get("noise_db")
		if cfg is Dictionary and not (cfg as Dictionary).is_empty():
			return cfg as Dictionary
	return {}


static func reset_continuous() -> void:
	_continuous_last.clear()


# ─── Вспомогательные множители ────────────────────────────────
static func base_radius(noise_id: String) -> float:
	var radii: Variant = _cfg().get("base_radii", {})
	if radii is Dictionary and (radii as Dictionary).has(noise_id):
		return float((radii as Dictionary)[noise_id])
	return float(BASE_RADII.get(noise_id, 0.0))


static func surface_mult(surface: int) -> float:
	var m: Variant = _cfg().get("surface_multipliers", {})
	if m is Dictionary:
		var key: String = SURFACE_KEYS[clampi(surface, 0, SURFACE_KEYS.size() - 1)]
		if (m as Dictionary).has(key):
			return float((m as Dictionary)[key])
	return SURFACE_MULTS[clampi(surface, 0, SURFACE_MULTS.size() - 1)]


static func encumbrance_mult(tier: int) -> float:
	var list: Variant = _cfg().get("encumbrance_multipliers", [])
	if list is Array and not (list as Array).is_empty():
		var arr: Array = list
		return float(arr[clampi(tier, 0, arr.size() - 1)])
	return ENCUMBRANCE_MULTS[clampi(tier, 0, ENCUMBRANCE_MULTS.size() - 1)]


static func occlusion_meters_per_cell() -> float:
	return float(_cfg().get("occlusion_meters_per_cell", DEFAULT_OCCLUSION_PER_CELL))


static func continuous_interval() -> float:
	return float(_cfg().get("continuous_interval", DEFAULT_CONTINUOUS_INTERVAL))


static func dampener_mult(source_node: Node) -> float:
	if source_node == null or not is_instance_valid(source_node):
		return 1.0
	# Расходник «глушитель» помечается на игроке свойством noise_dampener_active,
	# а metериал/мета-флаг может стоять и на конкретном источнике.
	if "noise_dampener_active" in source_node and bool(source_node.get("noise_dampener_active")):
		return float(_cfg().get("noise_dampener_mult", 0.5))
	if source_node.has_meta("noise_dampener") and bool(source_node.get_meta("noise_dampener")):
		return float(_cfg().get("noise_dampener_mult", 0.5))
	return 1.0


static func zone_mult(pos: Vector3, source_node: Node) -> float:
	# Дальнее кольцо «гудит» громче: эхо бьётся о монолит. source_node — для будущих
	# источников (например, тихий шаг скрытного режима), сейчас множитель одинаков.
	if source_node != null and source_node.has_meta("noise_zone_mult"):
		return float(source_node.get_meta("noise_zone_mult"))
	var ring: int = BiomeConfig.get_ring_index(pos.x, pos.z)
	var zones: Variant = _cfg().get("zone_multipliers", [])
	if zones is Array and not (zones as Array).is_empty():
		var arr: Array = zones
		return float(arr[clampi(ring, 0, arr.size() - 1)])
	return [0.9, 1.0, 1.1][clampi(ring, 0, 2)]


# ─── Публичный API ───────────────────────────────────────────
static func emit_noise(pos: Vector3, noise_id: String, mult: float = 1.0, source_node: Node = null) -> float:
	var base: float = base_radius(noise_id)
	if base <= 0.0:
		return 0.0
	var total_mult: float = clampf(maxf(0.0, mult) * dampener_mult(source_node) * zone_mult(pos, source_node), 0.0, 2.0)
	var radius: float = base * total_mult
	if NetUtil.is_client():
		# Puppet clients have no active AI listeners: send the event to the host instead.
		Net.request_noise(pos, noise_id, total_mult)
		return radius
	var source_peer_id: int = 1 if NetUtil.is_authority() and not NetUtil.is_offline() \
			and source_node is PlayerController else 0
	_distribute(pos, noise_id, radius, total_mult, source_node, source_peer_id)
	return radius


static func emit_authoritative_noise(pos: Vector3, noise_id: String, multiplier: float,
		source_peer_id: int) -> void:
	var base: float = base_radius(noise_id)
	if base <= 0.0 or not pos.is_finite() or not is_finite(multiplier):
		return
	var safe_mult: float = clampf(multiplier, 0.0, 2.0)
	_distribute(pos, noise_id, base * safe_mult, safe_mult, null, source_peer_id)


static func emit_continuous(source_id: String, pos: Vector3, noise_id: String, mult: float = 1.0) -> void:
	var now: int = Time.get_ticks_msec()
	var interval_ms: int = int(round(continuous_interval() * 1000.0))
	var key: String = "%s|%s" % [source_id, noise_id]
	if now - int(_continuous_last.get(key, -999999)) < interval_ms:
		return
	_continuous_last[key] = now
	emit_noise(pos, noise_id, mult, null)


# Событие с множителями поверхности/перегруза (ходьба, выброс шлака, падение предмета).
static func emit_surface_noise(
	pos: Vector3,
	noise_id: String,
	surface: int,
	encumbrance_tier: int = 0,
	source_node: Node = null, suit_mult: float = 1.0
) -> float:
	var mult: float = surface_mult(surface) * encumbrance_mult(encumbrance_tier) * suit_mult
	return emit_noise(pos, noise_id, mult, source_node)


# Итоговый радиус без публикации — для тестов и отладки.
static func effective_radius(pos: Vector3, noise_id: String, mult: float = 1.0, source_node: Node = null) -> float:
	var base: float = base_radius(noise_id)
	if base <= 0.0:
		return 0.0
	return base * maxf(0.0, mult) * dampener_mult(source_node) * zone_mult(pos, source_node)


# Воспринятая дистанция: реальное расстояние + штраф за твёрдые клетки между точками.
static func perceived_distance(world_manager: Object, from: Vector3, to: Vector3) -> float:
	var dist: float = Vector2(to.x - from.x, to.z - from.z).length()
	if world_manager == null or not is_instance_valid(world_manager):
		return dist
	if not world_manager.has_method("grid_occlusion_cells"):
		return dist
	var cells: int = int(world_manager.call("grid_occlusion_cells", from, to))
	return dist + float(cells) * occlusion_meters_per_cell()


static func _distribute(pos: Vector3, noise_id: String, radius: float, mult: float,
		source_node: Node, source_peer_id: int = 0) -> void:
	if radius <= 0.0:
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return
	tree.call_group("entity_noise_listener", "on_entity_noise", pos, noise_id, mult, source_peer_id)
	var r2: float = radius * radius
	for raw in tree.root.get_tree().get_nodes_in_group(GROUP):
		var listener := raw as Node
		if listener == null or not is_instance_valid(listener):
			continue
		if not listener.has_method("on_noise_heard"):
			continue
		var host_node := listener.get("host") as Node
		var host := host_node as Node3D
		if host == null:
			continue
		var lpos: Vector3 = host.global_position
		# Быстрая отсечка по квадрату дистанции (без sqrt и без прохода по сетке).
		var dx: float = lpos.x - pos.x
		var dz: float = lpos.z - pos.z
		if dx * dx + dz * dz > r2:
			continue
		var sensitivity: float = 1.0
		if "sensitivity" in listener:
			sensitivity = float(listener.get("sensitivity"))
		var world_manager: Object = host.get("world_manager")
		var loudness: float = radius
		var perceived: float = Vector2(dx, dz).length()
		var occluded: bool = false
		if world_manager != null:
			if world_manager.has_method("grid_los_and_cells"):
				var probe: Dictionary = {"los": true, "cells": 0}
				world_manager.call("grid_los_and_cells", pos, lpos, probe)
				loudness = radius - float(probe["cells"]) * occlusion_meters_per_cell()
				occluded = not bool(probe["los"])
			elif world_manager.has_method("has_grid_los"):
				occluded = not bool(world_manager.call("has_grid_los", pos, lpos))
				if occluded:
					loudness = radius - occlusion_meters_per_cell()
		if perceived > loudness * sensitivity:
			continue
		# Сила 0..1: чем ближе к источнику, тем отчётливее шум. Стена режет вдвое.
		var strength: float = clampf(1.0 - perceived / maxf(loudness * sensitivity, 0.001), 0.0, 1.0)
		if occluded:
			strength *= 0.5
		strength *= clampf(mult, 0.05, 2.0)
		listener.call("on_noise_heard", pos, strength, noise_id, source_peer_id)

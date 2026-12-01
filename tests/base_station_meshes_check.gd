extends SceneTree
# Проверка процедурных моделей устройств базы (BaseStationMeshes):
# все 8 station_id дают root с мешами и emissive indicator_mat,
# в моделях нет Label3D / OmniLight3D, неизвестный id возвращает {}.

const BSM = preload("res://scripts/base/base_station_meshes.gd")

const IDS: Array[String] = [
	"workbench", "base_chest", "ore_sorter", "battery_charger",
	"o2_gen", "ration_fab", "solar_array", "water_purifier",
]

var checks: int = 0
var fails: int = 0


func ck(cond: bool, label: String) -> void:
	checks += 1
	if cond:
		print("  OK   ", label)
	else:
		fails += 1
		print("  FAIL ", label)


func _has_forbidden(n: Node) -> bool:
	if n is Label3D or n is OmniLight3D:
		return true
	for c in n.get_children():
		if _has_forbidden(c):
			return true
	return false


func _count_meshes(n: Node) -> int:
	var total: int = 1 if n is MeshInstance3D else 0
	for c in n.get_children():
		total += _count_meshes(c)
	return total


func _initialize() -> void:
	for sid in IDS:
		var built: Dictionary = BSM.build(sid, Vector3(1.6, 1.2, 1.2), Color(0.3, 0.8, 0.9))
		ck(not built.is_empty(), "%s: build не пустой" % sid)
		if built.is_empty():
			continue
		var root: Node3D = built["root"] as Node3D
		var mat: StandardMaterial3D = built["indicator_mat"] as StandardMaterial3D
		ck(root != null and _count_meshes(root) > 0, "%s: root содержит MeshInstance3D" % sid)
		ck(mat != null and mat.emission_enabled, "%s: indicator_mat эмиссивный" % sid)
		ck(not _has_forbidden(root), "%s: нет Label3D/OmniLight3D" % sid)
		root.free()

	ck(BSM.build("unknown_station", Vector3.ONE, Color.WHITE).is_empty(), "неизвестный id -> {}")

	print("RESULT checks=%d fails=%d" % [checks, fails])
	quit(1 if fails > 0 else 0)

extends SceneTree
# Проверка Пакета 2: SSR в AtmosphereController, рельефные uniform'ы в шейдерах,
# ПК-бюджет декора и пороги спавна в chunk_mesher.

var fails: int = 0
var checks: int = 0


func _ok(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		fails += 1
		print("FAIL: ", label)


func _init() -> void:
	_check_ssr()
	_check_shader_uniforms()
	_check_decor_budget()
	_check_mesher_thresholds()
	print("graphics_pack2_check: checks=%d fails=%d" % [checks, fails])
	quit(1 if fails > 0 else 0)


func _check_ssr() -> void:
	var ac := AtmosphereController.new()
	var env := Environment.new()
	var we := WorldEnvironment.new()
	we.environment = env
	ac.setup(we, null)
	var used: Environment = we.environment
	_ok(used.ssr_enabled, "SSR включён")
	_ok(used.ssr_max_steps == 48, "ssr_max_steps == 48")
	_ok(is_equal_approx(used.ssr_fade_in, 0.15), "ssr_fade_in == 0.15")
	_ok(is_equal_approx(used.ssr_fade_out, 1.8), "ssr_fade_out == 1.8")
	_ok(is_equal_approx(used.ssr_depth_tolerance, 0.25), "ssr_depth_tolerance == 0.25")
	_ok(used.ssao_enabled and used.ssil_enabled, "SSAO/SSIL не потеряны")
	ac.free()
	we.free()


func _check_shader_uniforms() -> void:
	var floor_sh: Shader = load("res://shaders/cave_floor.gdshader") as Shader
	var wall_sh: Shader = load("res://shaders/cave_wall.gdshader") as Shader
	var liq_sh: Shader = load("res://shaders/liquid.gdshader") as Shader
	_ok(floor_sh != null and wall_sh != null and liq_sh != null, "шейдеры загружаются")
	if floor_sh == null or wall_sh == null or liq_sh == null:
		return
	var names := []
	for u in floor_sh.get_shader_uniform_list():
		names.append(u["name"])
	_ok(names.has("bump_strength"), "cave_floor: uniform bump_strength добавлен")
	names.clear()
	for u in wall_sh.get_shader_uniform_list():
		names.append(u["name"])
	_ok(names.has("wall_bump_strength"), "cave_wall: uniform wall_bump_strength добавлен")
	names.clear()
	for u in liq_sh.get_shader_uniform_list():
		names.append(u["name"])
	_ok(names.has("fog_start") and names.has("lava_fog_start"), "liquid: туманные uniform'ы на месте")

	for pair in [["cave_floor", floor_sh], ["cave_wall", wall_sh], ["liquid", liq_sh]]:
		var m := ShaderMaterial.new()
		m.shader = pair[1] as Shader
		var mesh := QuadMesh.new()
		mesh.material = m
		_ok(mesh.material != null, "%s: материал создаётся" % pair[0])


func _check_decor_budget() -> void:
	var f := FileAccess.open("res://data/levels.json", FileAccess.READ)
	_ok(f != null, "levels.json читается")
	if f == null:
		return
	var d: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	_ok(d is Dictionary, "levels.json валиден")
	if not (d is Dictionary):
		return
	var g: Dictionary = (d as Dictionary)["global"]
	_ok(is_equal_approx(float(g["max_floor_rocks_per_chunk"]), 38.0), "max_floor_rocks_per_chunk == 38")
	_ok(is_equal_approx(float(g["max_floor_dust_per_chunk"]), 22.0), "max_floor_dust_per_chunk == 22")
	_ok(is_equal_approx(float(g["max_floor_details_per_chunk"]), 16.0), "max_floor_details_per_chunk == 16")


func _check_mesher_thresholds() -> void:
	_ok(ChunkMesher.MAX_FLOOR_ROCKS == 38, "MAX_FLOOR_ROCKS == 38")
	_ok(ChunkMesher.MAX_FLOOR_DUST == 22, "MAX_FLOOR_DUST == 22")
	_ok(ChunkMesher.MAX_FLOOR_DETAILS == 16, "MAX_FLOOR_DETAILS == 16")
	var src := FileAccess.get_file_as_string("res://scripts/world/chunk_mesher.gd")
	_ok(src.contains("if r_gate >= 0.28:"), "порог спавна декора == 0.28")
	_ok(src.contains("if not near_wall and r_gate >= 0.10:"), "порог свободного пола == 0.10")

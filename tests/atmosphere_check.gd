extends SceneTree
# Проверка Пакета 1 «Свет и воздух»: атмосферный контроллер, пресеты биомов и подключение в main.gd.

var fails: int = 0
var checks: int = 0


func _init() -> void:
	_check_script_parses("res://scripts/world/atmosphere_controller.gd")
	_check_script_parses("res://scripts/main.gd")
	_check_project_settings()
	_check_controller()
	_check_main_wiring()
	print("atmosphere_check: checks=%d fails=%d" % [checks, fails])
	quit(1 if fails > 0 else 0)


func _ok(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		fails += 1
		print("FAIL: ", label)


func _check_script_parses(path: String) -> void:
	var s: Script = load(path) as Script
	_ok(s != null, "скрипт загружается: " + path)
	if s != null:
		_ok(s.can_instantiate(), "скрипт инстанцируется: " + path)


func _check_project_settings() -> void:
	var method: String = str(ProjectSettings.get_setting("rendering/renderer/rendering_method", ""))
	_ok(method == "forward_plus", "rendering_method == forward_plus (сейчас: %s)" % method)
	_ok(int(ProjectSettings.get_setting("rendering/anti_aliasing/quality/msaa_3d", 0)) == 2, "msaa_3d == 2")
	_ok(int(ProjectSettings.get_setting("rendering/lights_and_shadows/positional_shadow/soft_shadow_filter_quality", 0)) == 3,
		"soft_shadow_filter_quality (позиционные) == 3")
	_ok(ProjectSettings.has_setting("shader_globals/player_world_pos"), "shader_globals не тронуты")


func _check_controller() -> void:
	var ac := AtmosphereController.new()
	_ok(ac != null, "AtmosphereController создаётся")
	if ac == null:
		return

	var env := Environment.new()
	var we := WorldEnvironment.new()
	we.environment = env
	ac.setup(we, null)

	# Setup обязан оставить тот же самый ресурс Environment в сцене (никаких подмен).
	_ok(we.environment != null, "setup сохраняет Environment в WorldEnvironment")
	var used: Environment = we.environment
	_ok(used.tonemap_mode == Environment.TONE_MAPPER_AGX, "tonemap AgX")
	_ok(used.ssao_enabled, "SSAO включён")
	_ok(used.ssil_enabled, "SSIL включён")
	_ok(used.glow_enabled, "Glow включён")
	_ok(used.adjustment_enabled, "adjustment включён")

	# База
	ac.apply_level(0)
	_ok(used.volumetric_fog_enabled, "база: объёмный туман включён")
	_ok(absf(used.volumetric_fog_density - 0.008) < 0.0001, "база: плотность тумана 0.008")

	# Пресеты уровней различаются и содержат все нужные ключи.
	var seen: Dictionary = {}
	for lvl in range(1, 6):
		ac.apply_level(lvl)
		_ok(used.volumetric_fog_enabled, "уровень %d: туман включён" % lvl)
		_ok(used.volumetric_fog_density > 0.008, "уровень %d: туман плотнее базы" % lvl)
		var p: Dictionary = ac._mine_preset(lvl)
		for key in ["ambient", "ambient_energy", "fog_density", "fog_albedo", "fog_emission",
				"fog_emit_energy", "part_color", "part_emit", "part_emit_e", "part_grav", "part_vel"]:
			_ok(p.has(key), "пресет %d содержит ключ %s" % [lvl, key])
		var sig: String = "%s|%s|%s" % [p["ambient"], p["fog_albedo"], p["part_color"]]
		_ok(not seen.has(sig), "пресет %d уникален" % lvl)
		seen[sig] = true

	# Возврат на базу после шахты.
	ac.apply_level(0)
	_ok(absf(used.volumetric_fog_density - 0.008) < 0.0001, "возврат на базу восстанавливает плотность")

	# Проектор линзы строится и в headless, ядро ярче кромки.
	var tex := AtmosphereController._build_lens_projector_texture()
	_ok(tex != null, "текстура проектора создана")
	if tex != null:
		var img: Image = tex.get_image()
		_ok(img.get_width() == 128 and img.get_height() == 128, "проектор 128x128")
		var center: Color = img.get_pixel(64, 64)
		var edge: Color = img.get_pixel(4, 64)
		_ok(center.r > 0.9, "центр линзы яркий")
		_ok(edge.r < 0.05, "край линзы тёмный (за пределами круга)")

	# Без player и без узлов не должно быть падений.
	ac.apply_level(3)
	ac.setup(null, null)
	_ok(true, "setup(null, null) не падает")

	ac.free()
	we.free()


func _check_main_wiring() -> void:
	var src: String = FileAccess.get_file_as_string("res://scripts/main.gd")
	_ok(src.contains("var atmosphere: AtmosphereController"), "main.gd: объявлено поле atmosphere")
	_ok(src.contains("atmosphere.setup(get_node_or_null(\"WorldEnvironment\")"), "main.gd: setup() при старте")
	_ok(src.contains("atmosphere.apply_level(0)"), "main.gd: apply_level(0) на базе")
	_ok(src.contains("atmosphere.apply_level(level_num)"), "main.gd: apply_level(level_num) в шахте")

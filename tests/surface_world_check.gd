extends Node

var failures: int = 0

func _ready() -> void:
	_run.call_deferred()

func _check(ok: bool, label: String) -> void:
	print("PASS " if ok else "FAIL ", label)
	if not ok:
		failures += 1

func _run() -> void:
	get_tree().create_timer(60.0).timeout.connect(func() -> void:
		push_error("surface transition timed out")
		get_tree().quit(1))
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1280, 720)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(viewport)
	var game: Node = preload("res://scenes/main.tscn").instantiate()
	viewport.add_child(game)
	game._on_start_new_game("__surface_world_check", 424242)
	await get_tree().create_timer(3.0).timeout
	game._on_surface_exit_requested(game.player)
	while game._is_transitioning or game.current_location != game.Location.SURFACE or not game._gameplay_active:
		await get_tree().process_frame
	await get_tree().create_timer(0.5).timeout
	var world: SurfaceWorld = game.surface_world
	var actor: PlayerController = game.player
	var wm: WeatherManager = world.weather_manager
	_check(world.chunk_manager._inflight.is_empty() and world.chunk_manager._chunks.size() == 25, "surface entrance prewarms 25 chunks")
	_check(wm.player == actor, "weather uses player from real scene transition")
	actor.set_physics_process(false)
	actor.survival.set_process(false)
	actor.global_position = Vector3(75.0, world.ground_height_at(75.0, 0.0) + 1.0, 0.0)
	wm.set_process(false)
	wm._follow_player()
	_check(wm._player_pos().is_equal_approx(actor.global_position), "weather follows explorer away from gateway")
	wm.state = "ACID_RAIN"
	wm._cycle_t = 0.0
	wm._cycle_len = 999.0
	wm._breath_t = 0.0
	wm._breath_len = 999.0
	wm._process(4.0)
	world._physics_process(0.25)
	_check(is_equal_approx(actor.survival.env_o2_drain_mult, 0.6 * wm.get_o2_mult())
		and is_equal_approx(actor.survival.env_breach_chance_per_sec, wm.get_breach_rate())
		and actor.survival.env_breach_chance_per_sec > 0.0, "smooth acid-rain effects reach suit without waiting for next weather state")
	wm.state = "CLEAR"
	wm._process(120.0)
	world._physics_process(0.25)
	_check(is_equal_approx(actor.survival.env_breach_chance_per_sec, 0.0), "acid hazard cleared in clear weather")
	if DisplayServer.get_name() != "headless":
		for i in range(12):
			await RenderingServer.frame_post_draw
		var capture := "user://surface_world_after.png"
		_check(viewport.get_texture().get_image().save_png(capture) == OK, "real surface screenshot saved")
		print("SURFACE_CAPTURE ", ProjectSettings.globalize_path(capture))
	# Return through the real transition so GPU resources and workers are freed while the engine runs.
	game._on_surface_return_requested(actor)
	while game._is_transitioning or game.current_location != game.Location.BASE or not game._gameplay_active:
		await get_tree().process_frame
	await get_tree().create_timer(0.5).timeout
	_check(game.surface_world == null, "surface unloaded through return gate")
	print("RESULT failures=", failures)
	get_tree().quit(1 if failures else 0)

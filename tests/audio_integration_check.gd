extends Node

var failures: int = 0

func check(condition: bool, label: String) -> void:
	if not condition:
		failures += 1
		push_error("Audio check failed: " + label)
	else:
		print("OK ", label)

func _ready() -> void:
	var sm := SoundManager.new()
	add_child(sm)
	var world := WorldManager.new()
	add_child(world)
	var listener := Node3D.new()
	add_child(listener)
	sm.bind_context(world, listener)
	check(world.dread_director != null and world.dread_director.world_manager == world, "director world")
	check(sm.has_sound("amb_tunnel_air") and sm.has_sound("drip") and sm.has_sound("rock_creak"), "ambient streams")
	check(sm.has_sound("rock_tick") and sm.has_sound("rock_dust_fall"), "rock streams")
	check(sm.has_sound("bat_echo_click") and sm.has_sound("crawler_finger_twitch") and sm.has_sound("horror_stinger_soft"), "alternate streams")
	for id: String in ["step_rock", "step_dirt", "step_water"]:
		var steps := sm.get_stream(id) as AudioStreamRandomizer
		check(steps != null and steps.streams_count == 2, "%s has two step samples" % id)
	var entity_samples := 0
	for id: String in GameDB.entity_db.sounds:
		var stream := sm.get_stream(id)
		var expected: int = GameDB.entity_db.sounds[id].size()
		var loaded := (stream as AudioStreamRandomizer).streams_count if stream is AudioStreamRandomizer else int(stream != null)
		check(loaded == expected, "%s loads %d samples" % [id, expected])
		entity_samples += loaded
	var wake := sm.get_stream("ent_pod_wake") as AudioStreamRandomizer
	check(wake != null and entity_samples + wake.streams_count == 52, "52 Entity WAVs are registered")
	varscape_check(sm)
	sm.play_3d_ex("pickup", Vector3.ZERO, {"max_distance": 44.0, "unit_size": 12.0})
	sm.stop_all_3d()
	sm.play_3d("pickup", Vector3.ONE, -4.0, 0.0, 0)
	var player: AudioStreamPlayer3D = sm._last_3d_player
	check(player != null and is_equal_approx(player.max_distance, 26.0) and is_equal_approx(player.unit_size, 6.5), "pool reset")
	var button := Button.new()
	add_child(button)
	check(button.pressed.is_connected(sm._on_button_pressed), "button connection")
	sm.bind_context(null, listener)
	check(not bool(sm._soundscape.get("_wind").get("playing")), "wind stops outside mine")
	sm.stop_all_3d()
	# Дать микшеру обработать остановку до завершения тестовой сцены.
	await get_tree().create_timer(0.2).timeout
	print("AUDIO_INTEGRATION failures=", failures)
	get_tree().quit(1 if failures > 0 else 0)

func varscape_check(sm: SoundManager) -> void:
	var wind := sm._soundscape.get("_wind") as AudioStreamPlayer
	var variants := wind.stream as AudioStreamRandomizer
	check(variants != null and variants.streams_count == 4, "four gusts")
	if variants != null:
		for i in range(variants.streams_count):
			var wav := variants.get_stream(i) as AudioStreamWAV
			check(wav != null and wav.loop_mode == AudioStreamWAV.LOOP_DISABLED, "gust ends")
	var wait := float(sm._soundscape.get("_wind_wait"))
	check(wait > 0.0 and not wind.playing, "quiet entry")
	sm._soundscape.call("_update_wind", wait + 0.1)
	check(wind.playing and wind.volume_db < -23.0, "quiet gust starts")
	wind.stop()
	sm._soundscape.call("_update_wind", 0.1)
	check(not wind.playing, "pause between gusts")
	sm._soundscape.call("_update_wind", float(sm._soundscape.get("_wind_wait")) + 0.1)
	check(wind.playing, "next gust starts")
	check(sm._soundscape.get("_timers").size() == 4, "ambient timers")

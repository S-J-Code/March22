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
	print("AUDIO_INTEGRATION failures=", failures)
	get_tree().quit(1 if failures > 0 else 0)

func varscape_check(sm: SoundManager) -> void:
	var wind := sm._soundscape.get("_wind") as AudioStreamPlayer
	check(wind != null and wind.stream != null, "wind stream")
	check(sm._soundscape.get("_timers").size() == 4, "ambient timers")

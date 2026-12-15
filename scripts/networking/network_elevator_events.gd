extends RefCounted

func action_requested(main, peer_id: int, action: String, value: int) -> void:
	if Net.mode != Net.MODE_HOST:
		return
	match action:
		"step":
			main._on_elevator_step_requested(clampi(value, -1, 1))
		"unlock":
			main._on_elevator_unlock_requested()
		"descend":
			main._on_elevator_descend_requested(clampi(value, 1, SaveManager.MAX_MINE_LEVEL), peer_id)
		"return":
			main._on_return_to_base_requested(peer_id)
	Net.broadcast_elevator_state(main.selected_mine_level, main.progression.max_unlocked_level if main.progression != null else 1)

func state_received(main, selected_level: int, max_unlocked_level: int) -> void:
	main.selected_mine_level = clampi(selected_level, 1, SaveManager.MAX_MINE_LEVEL)
	if main.progression != null:
		main.progression.max_unlocked_level = clampi(max_unlocked_level, 1, SaveManager.MAX_MINE_LEVEL)
	if main.base_world != null and is_instance_valid(main.base_world) and main.base_world.elevator_pad != null:
		main.base_world.elevator_pad.selected_level = main.selected_mine_level
	main._sync_elevator_ui()

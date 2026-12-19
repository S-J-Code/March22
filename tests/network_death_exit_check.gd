extends Node


func _ready() -> void:
	var screen := DeathScreenUI.new()
	add_child(screen)
	var requests: Array[bool] = []
	screen.main_menu_requested.connect(func(): requests.append(true))
	screen.show_death(1, true)
	assert(screen._spectator_exit_btn.visible)
	assert(screen._spectator_exit_btn.disabled)
	screen.allow_spectator_exit()
	assert(not screen._spectator_exit_btn.disabled)
	screen._spectator_exit_btn.pressed.emit()
	assert(requests.size() == 1)
	screen.hide_all()
	assert(not screen._spectator_exit_btn.visible)
	screen.show_death(1, false)
	assert(not screen._spectator_exit_btn.visible)
	assert(screen._menu_btn.visible)
	print("Network death exit UI check passed")
	get_tree().quit()

extends Node

const PORTRAIT = preload("res://scripts/ui/zombie_loot_portrait.gd")
const LOOT_WINDOW = preload("res://scripts/ui/humanoid_loot_window_ui.gd")


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var portrait := PORTRAIT.new()
	add_child(portrait)
	await get_tree().process_frame
	var valid: bool = portrait._viewport != null and portrait._rig != null
	if valid:
		valid = portrait._viewport.get_camera_3d() != null and portrait._rig.is_inside_tree()
		valid = valid and portrait._rig is PlayerModelRigGLB and (portrait._rig as PlayerModelRigGLB).is_glb
		portrait.hide()
		valid = valid and portrait._viewport.render_target_update_mode == SubViewport.UPDATE_DISABLED
	var window := LOOT_WINDOW.new()
	add_child(window)
	valid = valid and window._portrait != null and window._portrait._rig != null
	print("Zombie loot portrait: ", "OK" if valid else "FAIL")
	portrait.queue_free()
	window.queue_free()
	get_tree().quit(0 if valid else 1)

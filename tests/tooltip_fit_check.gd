extends Node

var failures: int = 0

func _ready() -> void:
	_run.call_deferred()

func _check(ok: bool, label: String) -> void:
	print("PASS " if ok else "FAIL ", label)
	if not ok:
		failures += 1

func _settle() -> void:
	for i in range(5):
		await get_tree().process_frame

func _run() -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(1280, 720)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(vp)
	var tip := ItemTooltipUI.new()
	vp.add_child(tip)
	var fresh := ItemTooltipUI.new()
	vp.add_child(fresh)
	var long_item: ItemData = GameDB.make_item_data("ore_canister")
	var short_item: ItemData = GameDB.make_item_data("ore_korit")
	var long_slot := {"item":long_item, "count":1, "meta":{"total": 75.0, "capacity":100.0, "durability":20.0, "max_durability":100.0, "ores":{"ore_korit":20.0,"ore_lumit":20.0,"ore_vyaznik":20.0,"ore_valf":15.0}}}
	var short_slot := {"item":short_item, "count":1, "meta":{}}
	tip.show_for_slot(long_slot)
	await _settle()
	var long_size := tip.size
	tip.show_for_slot(short_slot)
	fresh.show_for_slot(short_slot)
	await _settle()
	print("SIZE long=", long_size, " after_short=", tip.size, " fresh_short=", fresh.size)
	_check(tip.size.is_equal_approx(fresh.size), "reused tooltip shrinks to same extent as a fresh tooltip")
	_check(tip.size.y < long_size.y, "short item shrinks after long item")
	_check(tip.size.x < long_size.x, "short item width adapts to text")
	_check(tip.size.distance_to(tip.get_combined_minimum_size()) < 1.0, "tooltip has no retained padding beyond combined minimum")
	fresh.hide_tooltip()
	tip.show_for_slot(long_slot)
	await _settle()
	_check(tip.size.is_equal_approx(long_size), "long item expands to its original extent again")
	var motion := InputEventMouseMotion.new()
	motion.position = Vector2(1276, 716)
	motion.global_position = motion.position
	vp.notify_mouse_entered()
	vp.push_input(motion, true)
	await _settle()
	_check(Rect2(Vector2.ZERO, Vector2(vp.size)).encloses(tip.get_global_rect()), "tooltip stays in viewport at bottom-right")
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		var path := "user://tooltip_long_fit.png"
		vp.get_texture().get_image().save_png(path)
		print("TIP_CAPTURE ", ProjectSettings.globalize_path(path))
		tip.show_for_slot(short_slot)
		await _settle()
		await RenderingServer.frame_post_draw
		path = "user://tooltip_short_fit.png"
		vp.get_texture().get_image().save_png(path)
		print("TIP_CAPTURE ", ProjectSettings.globalize_path(path))
	print("RESULT failures=", failures)
	get_tree().quit(1 if failures else 0)

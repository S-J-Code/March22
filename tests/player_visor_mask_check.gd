extends SceneTree
## Checks per-character material isolation and visor power state without a GPU.

var failures: int = 0


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error(message)


func _run() -> void:
	var first := PlayerModelRigGLB.new()
	var second := PlayerModelRigGLB.new()
	root.add_child(first)
	root.add_child(second)
	_check(first.is_glb and second.is_glb, "Player GLB did not load")
	_check(not first._visor_materials.is_empty(), "Missing visor material")
	_check(not second._visor_materials.is_empty(), "Missing second visor material")
	if not first._visor_materials.is_empty() and not second._visor_materials.is_empty():
		var a: StandardMaterial3D = first._visor_materials[0]
		var b: StandardMaterial3D = second._visor_materials[0]
		_check(a != b, "Materials must be independent")
		_check(a.emission_texture != null, "Missing emission mask")
		first.set_suit_powered(false)
		second.set_suit_powered(true)
		_check(not a.emission_enabled and b.emission_enabled, "Power states leaked between rigs")
		first.set_suit_powered(true)
		second.set_suit_powered(false)
		_check(a.emission_enabled and not b.emission_enabled, "Power toggle failed")
	first.queue_free()
	second.queue_free()
	await process_frame
	print("Visor mask check failures=", failures)
	quit(0 if failures == 0 else 1)

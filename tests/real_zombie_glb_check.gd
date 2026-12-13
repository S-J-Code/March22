extends Node

var failures := 0

func check(c: bool, label: String) -> void:
	print(("OK " if c else "FAIL ") + label)
	if not c:
		failures += 1

func _ready() -> void:
	var zombie := PlayerZombie.new()
	add_child(zombie)
	await get_tree().process_frame
	await get_tree().process_frame
	check(zombie._rig is PlayerModelRigGLB and zombie._rig.is_glb, "zombie creates the actual GLB rig")
	if not zombie._rig is PlayerModelRigGLB or not zombie._rig.is_glb:
		get_tree().quit(1)
		return
	var pieces: Array[Node3D] = zombie.detach_limbs_for_gib(true)
	var gibs := 0
	for piece in pieces:
		if piece.name == "LimbGib":
			gibs += 1
		check(piece.has_meta("world_xform"), "piece has world transform")
		piece.free()
	check(gibs == 2, "critical hit detaches an arm and the head from the real mesh")
	check(zombie._rig._cut.size() == 2, "real mesh records both cuts")
	zombie._rig.freeze_corpse()
	check(not zombie._rig._anim.is_playing(), "corpse animation can be frozen")
	zombie.queue_free()
	await get_tree().process_frame
	print("FAILURES: ", failures)
	get_tree().quit(failures)

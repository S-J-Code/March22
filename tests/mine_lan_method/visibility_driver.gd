extends "res://tests/mine_lan_method/cold_driver.gd"

const DELAY_FRAMES: int = 30
var delay_show: bool = false
var visuals: Dictionary = {}
var saved_layers: Dictionary = {}
var mine_seen: bool = false
var shown: bool = false
var ready_draws: int = 0
var first_mine: bool = false
var first_visible: bool = false
var first_post: bool = false
var drawing_visible: bool = false
var visibility_events: Array = []

func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg == "--mine-delay-show":
			delay_show = true
	super()
	get_tree().node_added.connect(_track_mine)
	RenderingServer.frame_pre_draw.connect(_before_mine_draw)
	RenderingServer.frame_post_draw.connect(_after_mine_draw)

func _track_mine(node: Node) -> void:
	if node is MineLevel:
		mine_seen = true
	if not node is VisualInstance3D:
		return
	var parent: Node = node.get_parent()
	while parent != null:
		if parent is MineLevel:
			visuals[node.get_instance_id()] = true
			return
		parent = parent.get_parent()

func _visibility_mark(label: String, extra: Dictionary = {}) -> void:
	var row: Dictionary = {"event": label, "us": Time.get_ticks_usec(),
		"frame": Engine.get_process_frames(), "tick": Engine.get_physics_frames(),
		"ready": ready_sent, "draws_after_ready": ready_draws, "visuals": visuals.size()}
	row.merge(extra)
	visibility_events.append(row)

func _before_mine_draw() -> void:
	if OS.get_thread_caller_id() != OS.get_main_thread_id() or not mine_seen:
		return
	if not first_mine:
		first_mine = true
		_visibility_mark("first_mine_pre")
	if delay_show and not shown and ready_sent and ready_draws >= DELAY_FRAMES:
		for id: int in saved_layers:
			var item: Object = instance_from_id(id)
			if is_instance_valid(item):
				(item as VisualInstance3D).layers = int(saved_layers[id])
		shown = true
		_visibility_mark("visibility_switch", {"restored": saved_layers.size()})
	var nonzero: int = 0
	for id: int in visuals:
		var item: Object = instance_from_id(id)
		if not is_instance_valid(item):
			continue
		var visual: VisualInstance3D = item as VisualInstance3D
		if delay_show and not shown:
			if not saved_layers.has(id):
				saved_layers[id] = visual.layers
			if visual.layers != 0:
				visual.layers = 0
		if visual.layers != 0:
			nonzero += 1
	drawing_visible = not delay_show or shown
	if drawing_visible and ready_sent and not first_visible:
		first_visible = true
		_visibility_mark("first_visible_pre", {"delayed": delay_show})
	_visibility_mark("pre_draw", {"visible": drawing_visible, "nonzero_layers": nonzero})

func _after_mine_draw() -> void:
	if OS.get_thread_caller_id() != OS.get_main_thread_id() or not mine_seen:
		return
	_visibility_mark("post_draw", {"visible": drawing_visible})
	if drawing_visible and first_visible and not first_post:
		first_post = true
		_visibility_mark("first_visible_post")
		_write(role + ".visible.post", {"done": true})
	if ready_sent:
		ready_draws += 1

func _process(delta: float) -> void:
	if FileAccess.file_exists(folder.path_join("stop")):
		var file := FileAccess.open(folder.path_join(role + ".visibility.jsonl"), FileAccess.WRITE)
		if file != null:
			for row: Dictionary in visibility_events:
				file.store_line(JSON.stringify(row))
			file.close()
	var was_ready: bool = ready_sent
	super(delta)
	if ready_sent and not was_ready:
		_visibility_mark("ready")

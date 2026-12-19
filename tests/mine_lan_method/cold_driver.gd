extends "res://tests/mine_lan_method/driver.gd"

var node_counts: Dictionary = {}
var counting: bool = true
var phases: Array = []
var controls_logged: bool = false

class PhaseMarker extends Node:
	var observer: Node
	var label: String
	func _process(_delta: float) -> void:
		observer.call("_phase", label + "_process")
	func _physics_process(_delta: float) -> void:
		observer.call("_phase", label + "_physics")

func _ready() -> void:
	super()
	if output == null:
		return
	get_tree().node_added.connect(_node_added)
	net.connect("shared_expedition_started", _shared_started)
	net.connect("shared_expedition_loaded", _shared_loaded)
	get_tree().process_frame.connect(_phase.bind("process_frame"))
	get_tree().physics_frame.connect(_phase.bind("physics_frame"))
	RenderingServer.frame_pre_draw.connect(_phase.bind("pre_draw"))
	RenderingServer.frame_post_draw.connect(_phase.bind("post_draw"))
	for label: String in ["begin", "end"]:
		var marker := PhaseMarker.new()
		marker.observer = self
		marker.label = label
		marker.process_priority = -100000 if label == "begin" else 100000
		marker.process_physics_priority = marker.process_priority
		get_tree().root.add_child.call_deferred(marker)
	_log("cold_observer", {"epoch_us": int(Time.get_unix_time_from_system() * 1000000.0),
		"ticks_us": Time.get_ticks_usec(), "main_thread": OS.get_main_thread_id()})

func _phase(label: String) -> void:
	if OS.get_thread_caller_id() == OS.get_main_thread_id() and phases.size() < 100000:
		phases.append([label, Time.get_ticks_usec(), Engine.get_process_frames(), Engine.get_physics_frames()])

func _save_phases() -> void:
	var file := FileAccess.open(folder.path_join(role + ".phases.jsonl"), FileAccess.WRITE)
	if file != null:
		for row: Array in phases:
			file.store_line(JSON.stringify(row))
		file.close()

func _node_added(node: Node) -> void:
	if counting:
		var type_name: String = node.get_class()
		node_counts[type_name] = int(node_counts.get(type_name, 0)) + 1

func _shared_started(slot: String, seed_value: int) -> void:
	_log("shared_started", {"slot": slot, "seed": seed_value})

func _shared_loaded(_data: Dictionary, _profile: Dictionary) -> void:
	_log("shared_loaded_signal")

func _process(delta: float) -> void:
	if FileAccess.file_exists(folder.path_join("stop")):
		_log("cold_end", {"nodes": node_counts})
		_save_phases()
		get_tree().quit()
		return
	if role == "host" and not loaded and bool(net.get("handshake_complete")):
		loaded = true
		_log("host_load_start")
		main.call("_on_network_load_requested", "slot_1")
		_log("host_load_end")
	super(delta)
	if ready_sent and not controls_logged and bool(main.get("_gameplay_active")):
		controls_logged = true
		_log("controls_active")
	if ready_sent:
		counting = false

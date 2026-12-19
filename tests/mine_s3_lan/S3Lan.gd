extends SceneTree

func _initialize() -> void:
	call_deferred("_boot")

func _boot() -> void:
	await process_frame
	var options: Dictionary = {}
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--s3-") and arg.contains("="):
			var pair := arg.split("=", true, 1)
			options[pair[0]] = pair[1]
	var net: Node = root.get_node_or_null("Net")
	if net == null:
		push_error("S3 LAN: Net missing")
		quit(2)
		return
	var api: MultiplayerAPI = net.get_multiplayer()
	api.peer_connected.connect(_extend_timeout.bind(api))
	api.connected_to_server.connect(_extend_server_timeout.bind(api))
	var scene: PackedScene = load("res://scenes/main.tscn")
	if scene == null:
		quit(3)
		return
	var main: Node = scene.instantiate()
	root.add_child(main)
	current_scene = main
	var probe_script: Script = load(str(options.get("--s3-probe", "")))
	if probe_script == null:
		push_error("S3 LAN: probe script missing")
		quit(4)
		return
	var probe: Node = probe_script.new()
	probe.name = "S3Probe"
	probe.set("main", main)
	probe.set("net", net)
	probe.set("options", options)
	root.add_child(probe)

func _extend_timeout(peer_id: int, api: MultiplayerAPI) -> void:
	if api.multiplayer_peer is ENetMultiplayerPeer:
		var peer: ENetPacketPeer = (api.multiplayer_peer as ENetMultiplayerPeer).get_peer(peer_id)
		if peer != null:
			peer.set_timeout(16, 30000, 60000)

func _extend_server_timeout(api: MultiplayerAPI) -> void:
	_extend_timeout(1, api)

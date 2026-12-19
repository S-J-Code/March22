extends SceneTree

var main: Node
var net: Node

func _initialize() -> void:
    call_deferred("_run")

func _run() -> void:
    await process_frame
    net = root.get_node_or_null("Net")
    if net == null:
        print("FAIL missing Net autoload")
        quit(2)
        return
    var scene: PackedScene = load("res://scenes/main.tscn")
    if scene == null:
        quit(2)
        return
    main = scene.instantiate()
    root.add_child(main)
    await process_frame
    var args := OS.get_cmdline_user_args()
    var host: bool = args.has("host")
    var result: int = net.call("host_session", 24671) if host else net.call("join_session", "127.0.0.1", 24671)
    if result != OK:
        print("FAIL start ", result)
        quit(2)
        return
    for i in range(200):
        if net.get("handshake_complete"):
            break
        await create_timer(0.05).timeout
    if not net.get("handshake_complete"):
        print("FAIL handshake ", net.get("session_status"))
        quit(3)
        return
    print("HANDSHAKE ", "host" if host else "client")
    if host:
        main.call("_on_network_load_requested", "slot_1")
    for i in range(240):
        if is_instance_valid(main.get("world_manager")) and int(main.get("current_level")) == 1:
            break
        await create_timer(0.05).timeout
    var world: Node = main.get("world_manager")
    if world == null:
        print("FAIL mine load")
        quit(4)
        return
    print("MINE ", "host" if host else "client")
    await create_timer(2.0).timeout
    var coord := Vector2i.ZERO
    var pos := Vector3.ZERO
    var found := false
    for z in range(-2, 3):
        for x in range(-2, 3):
            if found:
                break
            var data: RefCounted = world.call("_get_or_create_data", Vector2i(x, z))
            var density: PackedByteArray = data.get("density")
            for index in range(density.size()):
                if density[index] >= 128:
                    coord = Vector2i(x, z)
                    pos = Vector3(x * 16 + index % 17, 0.0, z * 16 + floori(float(index) / 17.0))
                    found = true
                    break
    if not found:
        print("FAIL no solid cell")
        quit(5)
        return
    print("TARGET ", coord, " ", pos)
    if host:
        var brush: Dictionary = world.call("apply_brush", pos, 1.2, -7.5, -1, true, true, true, -1.0, [], 1.0, 123, false)
        print("HOST_BRUSH ", JSON.stringify(brush))
    else:
        var player: Node = main.get("player")
        if player != null:
            player.call("_tick_network_drill", 0.15)
        await create_timer(2.0).timeout
        net.call("request_network_chunk_snapshot", coord)
        await create_timer(1.0).timeout
        net.call("request_network_chunk_snapshot", coord)
    await create_timer(3.0).timeout
    if not is_instance_valid(world):
        print("FAIL world freed")
        quit(6)
        return
    var checksum: Dictionary = world.call("build_network_chunk_checksum", coord)
    print("FINAL_CHECKSUM ", JSON.stringify(checksum))
    if host:
        await create_timer(10.0).timeout
    quit(0)

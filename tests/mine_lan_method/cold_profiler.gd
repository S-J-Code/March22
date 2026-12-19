extends SceneTree
## Standalone receiver for Godot's remote script/server profiler.

var listeners: Array[TCPServer] = []
var peers: Array[StreamPeerTCP] = []
var buffers: Array[PackedByteArray] = []
var outputs: Array[FileAccess] = []
var folder: String
var native_calls: bool = false

func _initialize() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	folder = args[0]
	native_calls = args.size() > 1 and args[1] == "native"
	for i: int in range(2):
		var server := TCPServer.new()
		if server.listen(26021 + i, "127.0.0.1") != OK:
			quit(2)
			return
		listeners.append(server)
		peers.append(null)
		buffers.append(PackedByteArray())
		outputs.append(FileAccess.open(folder.path_join(["host", "client"][i] + ".profile.jsonl"), FileAccess.WRITE))
	var marker := FileAccess.open(folder.path_join("profiler.ready"), FileAccess.WRITE)
	marker.store_string("ready")
	marker.close()

func _process(_delta: float) -> bool:
	if FileAccess.file_exists(folder.path_join("profiler.stop")):
		for file: FileAccess in outputs:
			file.close()
		return true
	for i: int in range(2):
		if peers[i] == null and listeners[i].is_connection_available():
			peers[i] = listeners[i].take_connection()
			peers[i].put_var(["profiler:servers", 1, [true, [512, native_calls]]])
		var peer: StreamPeerTCP = peers[i]
		if peer == null:
			continue
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			peers[i] = null
			continue
		var available: int = peer.get_available_bytes()
		if available > 0:
			var result: Array = peer.get_data(available)
			if result[0] == OK:
				buffers[i].append_array(result[1])
		var buf: PackedByteArray = buffers[i]
		while buf.size() >= 4:
			var size: int = buf.decode_u32(0)
			if size > 8388608:
				push_error("Invalid debugger packet")
				return true
			if buf.size() < size + 4:
				break
			var message: Variant = bytes_to_var(buf.slice(4, size + 4))
			buf = buf.slice(size + 4)
			if message is Array and message.size() == 3:
				_record(outputs[i], str(message[0]), message[2])
		buffers[i] = buf
	return false

func _record(file: FileAccess, kind: String, data: Array) -> void:
	if kind == "servers:profile_frame":
		# Keep all server timings and functions with >= 0.1 ms inclusive time.
		var idx: int = 7
		for i: int in range(int(data[6])):
			idx += 2 + int(data[idx + 1])
		if idx >= data.size():
			return
		var count: int = int(data[idx])
		var filtered: Array = data.slice(0, idx)
		var funcs: Array = []
		for j: int in range(idx + 1, idx + 1 + count, 5):
			if float(data[j + 3]) >= 0.0001:
				funcs.append_array(data.slice(j, j + 5))
		filtered.append(funcs.size())
		filtered.append_array(funcs)
		file.store_line(JSON.stringify({"kind": kind, "data": filtered}))
	elif kind == "servers:function_signature" or kind == "error":
		file.store_line(JSON.stringify({"kind": kind, "data": data}))
	file.flush()

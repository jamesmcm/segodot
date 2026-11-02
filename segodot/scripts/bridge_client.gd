extends Node
## NDJSON over loopback. All game requests have IDs and bounded deadlines.
signal authenticated(info: Dictionary)
signal response(command: String, data: Dictionary)
signal failed(message: String)
signal command_failed(command: String, code: String, message: String)

const CONNECT_TIMEOUT_MS := 5000
const QUERY_TIMEOUT_MS := 12000
const ACTION_TIMEOUT_MS := 610000
const MAX_RESPONSE_BYTES := 32 * 1024 * 1024
var peer := StreamPeerTCP.new()
var config: Dictionary = {}
var pending: Dictionary = {}
var sequence := 0
var buffer := PackedByteArray()
var connecting := false
var is_authenticated := false
var connect_deadline := 0


func connect_bridge(path: String) -> void:
	disconnect_bridge()
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if (
		not parsed is Dictionary
		or not parsed.get("token") is String
		or not parsed.get("port") is float
	):
		failed.emit("Cannot read connection settings: " + path)
		return
	config = parsed
	if config.get("host", "127.0.0.1") != "127.0.0.1":
		failed.emit("The bridge must use 127.0.0.1.")
		return
	var error := peer.connect_to_host("127.0.0.1", int(config.port))
	if error != OK:
		failed.emit("Cannot connect to the bridge: " + error_string(error))
		return
	connecting = true
	connect_deadline = Time.get_ticks_msec() + CONNECT_TIMEOUT_MS


func disconnect_bridge() -> void:
	peer.disconnect_from_host()
	connecting = false
	is_authenticated = false
	pending.clear()
	buffer.clear()


func request(command: String, arguments: Dictionary = {}) -> int:
	if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return -1
	sequence += 1
	var message := arguments.duplicate()
	message["id"] = sequence
	message["command"] = command
	var write := (
		command
		in [
			"native_action",
			"ui_input",
			"open_system",
			"move_unit",
			"select_unit",
			"planned_move_step",
			"set_frontend_state"
		]
	)
	pending[sequence] = {
		"command": command,
		"deadline": Time.get_ticks_msec() + (ACTION_TIMEOUT_MS if write else QUERY_TIMEOUT_MS)
	}
	var error := peer.put_data((JSON.stringify(message) + "\n").to_utf8_buffer())
	if error != OK:
		_drop("Failed to send request: " + error_string(error))
	return sequence


func _process(_delta: float) -> void:
	peer.poll()
	var status := peer.get_status()
	if connecting:
		if status == StreamPeerTCP.STATUS_CONNECTED:
			connecting = false
			peer.set_no_delay(true)
			request("hello", {"protocol": 1, "token": config.token})
		elif status == StreamPeerTCP.STATUS_ERROR or Time.get_ticks_msec() > connect_deadline:
			_drop("Bridge connection failed. Start tools/launch.py and reconnect.")
		return
	if status != StreamPeerTCP.STATUS_CONNECTED:
		if is_authenticated or not pending.is_empty():
			_drop("Bridge disconnected. Displayed state is a retained snapshot.")
		return
	var available := peer.get_available_bytes()
	if available > 0:
		var received := peer.get_data(mini(available, 1024 * 1024))
		if received[0] != OK:
			_drop("Failed to receive bridge response.")
			return
		buffer.append_array(received[1])
		if buffer.size() > MAX_RESPONSE_BYTES:
			_drop("Bridge response exceeds the 32 MiB limit.")
			return
		var newline := buffer.find(10)
		while newline >= 0:
			var line := buffer.slice(0, newline).get_string_from_utf8()
			buffer = buffer.slice(newline + 1)
			_handle_line(line)
			newline = buffer.find(10)
	for id: int in pending.keys():
		if Time.get_ticks_msec() > pending[id].deadline:
			_drop("Bridge timed out while waiting for the game. Reconnect to retry.")
			return


func _handle_line(line: String) -> void:
	var message: Variant = JSON.parse_string(line)
	if (
		not message is Dictionary
		or not message.get("id") is float
		or not pending.has(int(message.id))
	):
		_drop("Invalid bridge response or unexpected request ID.")
		return
	var id := int(message.id)
	var command: String = pending[id].command
	pending.erase(id)
	if message.get("status") != "ok":
		var error: Dictionary = message.get("error", {})
		command_failed.emit(
			command, str(error.get("code", "error")), str(error.get("message", "Query failed"))
		)
		failed.emit(
			str(error.get("code", "error")) + ": " + str(error.get("message", "Query failed"))
		)
		if command == "hello":
			disconnect_bridge()
		return
	var data: Variant = message.get("data")
	if not data is Dictionary:
		_drop("Bridge response has no data object.")
		return
	if command == "hello":
		if data.get("protocol") != 1:
			_drop("Unsupported bridge protocol.")
			return
		is_authenticated = true
		authenticated.emit(data)
	else:
		response.emit(command, data)


func _drop(message: String) -> void:
	disconnect_bridge()
	failed.emit(message)

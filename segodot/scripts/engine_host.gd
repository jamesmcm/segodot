extends Node
## Own only an engine process started by this Godot instance; reuse existing sessions.
signal connection_ready(path: String)
signal startup_failed(message: String)
var connection_path := ""
var launcher_pid := -1
var phase := ""
var probe := StreamPeerTCP.new()
var deadline := 0
var startup_deadline := 0
var next_probe := 0
var port := 19784
var launch_args: Array = []


func start(path: String, managed: bool) -> void:
	connection_path = path
	if managed or DisplayServer.get_name() == "headless":
		connection_ready.emit(path)
		return
	var config: Variant = (
		JSON.parse_string(FileAccess.get_file_as_string(path))
		if FileAccess.file_exists(path)
		else null
	)
	if config is Dictionary:
		port = int(config.get("port", port))
		launch_args = config.get("launch_args", [])
		_probe("existing")
	else:
		_launch()


func _probe(state: String) -> void:
	probe.disconnect_from_host()
	probe.connect_to_host("127.0.0.1", port)
	phase = state
	deadline = Time.get_ticks_msec() + 1500


func _launch() -> void:
	var script := ProjectSettings.globalize_path("res://../tools/launch.py")
	var arguments: Array = [
		script, "--game-only", "--runtime-dir", connection_path.get_base_dir(), "--port", str(port)
	]
	arguments.append_array(launch_args)
	launcher_pid = OS.create_process("python3", arguments)
	if launcher_pid < 0:
		startup_failed.emit(
			"Could not start the engine launcher. Check Python and the installed game paths."
		)
		phase = ""
		return
	phase = "starting"
	startup_deadline = Time.get_ticks_msec() + 120000
	next_probe = Time.get_ticks_msec() + 1500


func _process(_delta: float) -> void:
	if phase.is_empty():
		if launcher_pid > 0 and not OS.is_process_running(launcher_pid):
			launcher_pid = -1
			get_tree().quit()
		return
	var now := Time.get_ticks_msec()
	if phase == "starting":
		if not OS.is_process_running(launcher_pid):
			launcher_pid = -1
			phase = ""
			(
				startup_failed
				. emit(
					"The background engine exited. See the runtime's game-launch.log and segodot-bridge.log."
				)
			)
		elif now > startup_deadline:
			phase = ""
			startup_failed.emit("Engine startup timed out. Check its logs and reconnect.")
		elif now >= next_probe and FileAccess.file_exists(connection_path):
			_probe("launched")
		return
	probe.poll()
	if probe.get_status() == StreamPeerTCP.STATUS_CONNECTED:
		probe.disconnect_from_host()
		phase = ""
		connection_ready.emit(connection_path)
	elif probe.get_status() == StreamPeerTCP.STATUS_ERROR or now > deadline:
		if phase == "existing":
			_launch()
		else:
			phase = "starting"
			next_probe = now + 1000


func _exit_tree() -> void:
	if launcher_pid > 0 and OS.is_process_running(launcher_pid):
		# SIGTERM lets the launcher clean up its copied-prefix Wine server and private X server.
		OS.execute("/bin/kill", ["-TERM", str(launcher_pid)])

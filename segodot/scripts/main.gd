extends Control

const Bridge = preload("res://scripts/bridge_client.gd")
const World = preload("res://scripts/world_snapshot.gd")
const HexMap = preload("res://scripts/hex_map.gd")
const GameWorkspace = preload("res://scripts/game_workspace.gd")
const NativeDialog = preload("res://scripts/native_dialog.gd")
const EngineHost = preload("res://scripts/engine_host.gd")
const SharedFrames = preload("res://scripts/shared_frames.gd")
const SYSTEMS := ["movement", "battles", "recruitment", "construction", "research", "councils", "decisions", "leaders", "diplomacy", "espionage"]
var bridge: Node
var map_view: Control
var world: RefCounted
var status_label: Label
var summary_label: Label
var inspector: RichTextLabel
var source_label: Label
var connection_path := ""
var snapshot_path := ""
var poll_timer: Timer
var selected := Vector2i(-1, -1)
var tabs: TabContainer
var workspace: Control
var frame: Dictionary = {}
var writable := false
var queued_actions: Array = []
var deferred_system := ""
var next_frame := 0
var want_frame := false
var want_world := false
var selected_unit: Dictionary = {}
var formations: OptionButton
var move_button: Button
var dialog_bridge: Node
var native_dialog: Node
var next_dialog := 0
var queued_dialog_action: Dictionary = {}
var engine_host: Node
var managed_engine := false
var shared_frames := SharedFrames.new()
var input_bridge: Node
var metrics_path := ""
var next_metrics := 0
var input_latencies: Array = []
var last_input_timestamp := 0
var sent_total := 0
var sent_pan := 0
var sent_move := 0
var command_errors := 0

func _ready() -> void:
	DisplayServer.window_set_title("Shadow Empire : Planetary Conquest")
	Engine.max_fps = 60 # Xvfb may not support VSync; avoid an uncapped software render loop.
	connection_path = ProjectSettings.globalize_path("res://../.local/connection.json")
	var args := OS.get_cmdline_user_args()
	managed_engine = args.has("--managed-engine")
	for i in range(args.size() - 1):
		if args[i] == "--connection":
			connection_path = args[i + 1]
		elif args[i] == "--snapshot":
			snapshot_path = args[i + 1]
		elif args[i] == "--metrics-file":
			metrics_path = args[i + 1]
	_build_ui()
	bridge = Bridge.new()
	add_child(bridge)
	bridge.authenticated.connect(_authenticated)
	bridge.response.connect(_response)
	bridge.failed.connect(_failed)
	bridge.command_failed.connect(_command_failed)
	input_bridge = Bridge.new()
	add_child(input_bridge)
	input_bridge.response.connect(_response)
	input_bridge.command_failed.connect(_command_failed)
	input_bridge.failed.connect(_failed)
	dialog_bridge = Bridge.new()
	add_child(dialog_bridge)
	dialog_bridge.failed.connect(_failed)
	dialog_bridge.response.connect(func(command, data):
		if command == "get_dialog": native_dialog.present(data)
		elif command == "dialog_action": next_dialog = 0; want_frame = true; want_world = true)
	native_dialog = NativeDialog.new()
	add_child(native_dialog)
	native_dialog.action.connect(func(arguments): queued_dialog_action = arguments)
	poll_timer = Timer.new()
	poll_timer.wait_time = 3.0
	poll_timer.timeout.connect(_poll)
	add_child(poll_timer)
	engine_host = EngineHost.new()
	add_child(engine_host)
	engine_host.connection_ready.connect(func(_path): _connect())
	engine_host.startup_failed.connect(_failed)
	if snapshot_path.is_empty():
		status_label.text = "Starting Shadow Empire…"
		engine_host.start(connection_path, managed_engine)
	else:
		_open_snapshot(snapshot_path)

func _build_ui() -> void:
	var theme := Theme.new()
	theme.default_font_size = 15
	self.theme = theme
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side: String in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 4)
	add_child(margin)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 4)
	margin.add_child(column)
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 14)
	column.add_child(header)
	var menu := MenuButton.new()
	menu.text = "Game"
	header.add_child(menu)
	var popup := menu.get_popup()
	for label: String in ["Load save…", "Reflow interface to window", "Full screen", "Native map", "Reconnect", "Refresh state", "Open snapshot…"]:
		popup.add_item(label)
	popup.id_pressed.connect(_game_menu)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(spacer)
	var scaling := OptionButton.new()
	for label: String in ["Fit window", "100%", "125%", "150%", "200%"]: scaling.add_item(label)
	scaling.item_selected.connect(func(index):
		workspace.display_scale = [0.0, 1.0, 1.25, 1.5, 2.0][index]
		workspace.view_offset = Vector2.ZERO
		workspace.queue_redraw())
	header.add_child(scaling)
	status_label = Label.new()
	status_label.text = "Starting…"
	status_label.add_theme_font_size_override("font_size", 13)
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(status_label)
	summary_label = Label.new()
	summary_label.text = "Load a save in the original game and enter a human player's turn."
	summary_label.add_theme_color_override("font_color", Color("adbdcb"))
	summary_label.visible = false
	column.add_child(summary_label)
	tabs = TabContainer.new()
	tabs.tabs_visible = false
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(tabs)
	workspace = GameWorkspace.new()
	workspace.name = "Game"
	workspace.input_requested.connect(_ui_input)
	tabs.add_child(workspace)
	var systems := PopupMenu.new()
	popup.add_child(systems)
	for id in range(SYSTEMS.size()):
		systems.add_item(SYSTEMS[id].capitalize(), id)
	systems.id_pressed.connect(_open_system)
	# Optional shortcuts remain in the Game menu; the original toolbar is the main interface.
	popup.add_submenu_node_item("System shortcuts", systems)
	var body := HSplitContainer.new()
	body.name = "Native map"
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.split_offset = 1000
	tabs.add_child(body)
	var map_column := VBoxContainer.new()
	map_column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	map_column.custom_minimum_size.x = 400
	body.add_child(map_column)
	map_view = HexMap.new()
	map_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	map_view.hex_selected.connect(_select_hex)
	map_view.hex_activated.connect(_move_to)
	map_column.add_child(map_view)
	var map_bar := HBoxContainer.new()
	map_column.add_child(map_bar)
	_button(map_bar, "Return to game", func(): tabs.current_tab = 0)
	_button(map_bar, "Fit map", func(): map_view.frame_map())
	var help := Label.new()
	help.text = "  Wheel: zoom  ·  Middle/right drag: pan  ·  Left click: inspect"
	help.add_theme_font_size_override("font_size", 13)
	map_bar.add_child(help)
	var side := VBoxContainer.new()
	side.custom_minimum_size.x = 310
	side.add_theme_constant_override("separation", 12)
	body.add_child(side)
	var heading := Label.new()
	heading.text = "HEX INSPECTOR"
	heading.add_theme_font_size_override("font_size", 18)
	side.add_child(heading)
	inspector = RichTextLabel.new()
	inspector.size_flags_vertical = Control.SIZE_EXPAND_FILL
	inspector.text = "Select a hex to inspect terrain, ownership, roads and your formations."
	inspector.selection_enabled = true
	side.add_child(inspector)
	formations = OptionButton.new()
	formations.item_selected.connect(_formation_selected)
	side.add_child(formations)
	move_button = _button(side, "Move selected formation…", _begin_move)
	move_button.disabled = true
	var limitations := Label.new()
	limitations.text = "Game: original layout, icons and orders.\nNative map: original hex graphics with continuous zoom.\nChanges apply to the loaded copy."
	limitations.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	limitations.add_theme_color_override("font_color", Color("ccb98a"))
	side.add_child(limitations)
	source_label = Label.new()
	source_label.text = "No state loaded"
	source_label.add_theme_font_size_override("font_size", 13)
	column.add_child(source_label)
	source_label.visible = false
	tabs.tab_changed.connect(_tab_changed)

func _tab_changed(index: int) -> void:
	summary_label.visible = index == 1
	source_label.visible = index == 1
	if index == 0: want_frame = true
	else: want_world = true

func _game_menu(id: int) -> void:
	match id:
		0: _choose_save()
		1: _reflow_canvas()
		2: DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED if DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN else DisplayServer.WINDOW_MODE_FULLSCREEN)
		3: tabs.current_tab = 1 if tabs.current_tab == 0 else 0
		4: _connect()
		5: _poll()
		6: _choose_snapshot()

func _button(parent: Node, text: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.pressed.connect(action)
	parent.add_child(button)
	return button

func _connect() -> void:
	poll_timer.stop()
	status_label.text = "Connecting to local Shadow Empire bridge…"
	bridge.connect_bridge(connection_path)
	dialog_bridge.connect_bridge(connection_path)
	input_bridge.connect_bridge(connection_path)

func _authenticated(info: Dictionary) -> void:
	if not str(info.get("icon_png", "")).is_empty():
		var icon := Image.new()
		if icon.load_png_from_buffer(Marshalls.base64_to_raw(info.icon_png)) == OK:
			DisplayServer.set_icon(icon)
	native_dialog.runtime_dir = str(bridge.config.get("runtime_dir", ""))
	writable = not info.get("read_only", true)
	shared_frames.open_file(str(bridge.config.get("frame_path", "")))
	status_label.text = "Background engine connected · %s" % ("orders enabled" if writable else "read-only")
	status_label.visible = false
	want_frame = true
	poll_timer.start()
	_poll()

func _process(_delta: float) -> void:
	if not metrics_path.is_empty() and Time.get_ticks_msec() >= next_metrics:
		next_metrics = Time.get_ticks_msec() + 1000
		var output := FileAccess.open(metrics_path, FileAccess.WRITE)
		if output != null:
			var sorted := input_latencies.duplicate()
			sorted.sort()
			var p50 := 0
			var p95 := 0
			if not sorted.is_empty():
				p50 = int(sorted[int((sorted.size() - 1) * 0.5)])
				p95 = int(sorted[int((sorted.size() - 1) * 0.95)])
			output.store_string(JSON.stringify({"fps": Engine.get_frames_per_second(), "frames_received": shared_frames.received,
				"raw_read_ms": shared_frames.last_read_usec / 1000.0, "texture_upload_ms": workspace.upload_usec / 1000.0,
				"input_to_frame_ms": input_latencies, "input_p50_ms": p50, "input_p95_ms": p95,
				"server_publish_ms": frame.get("last_publish_ms", 0), "server_paint_ms": frame.get("last_paint_ms", 0),
				"server_queue_ms": frame.get("queue_ms", 0), "server_dispatch_ms": frame.get("dispatch_ms", 0),
				"queued_input": queued_actions.size(), "pending_input": input_bridge.pending.size() if input_bridge != null else 0,
				"sent_total": sent_total, "sent_pan": sent_pan, "sent_move": sent_move, "command_errors": command_errors,
				"pending_detail": input_bridge.pending.values() if input_bridge != null else [], "frame": frame.get("frame_id", "")}))
	if bridge != null and bridge.is_authenticated and not shared_frames.path.is_empty():
		var incoming := shared_frames.poll()
		if not incoming.is_empty():
			_response("get_ui_frame", incoming)
			incoming.erase("pixels")
	# Continuous panning may run a few steps ahead. Zoom rebuilds the original map window, so it
	# stays strictly one-at-a-time; clicks and keys stay behind every outstanding command.
	var allowance := 3 if _camera_pipeline_allowed() else 1
	if input_bridge != null and input_bridge.is_authenticated and input_bridge.pending.size() < allowance and not queued_actions.is_empty() and not frame.is_empty():
		var action: Dictionary = _take_next_input()
		if action.command == "ui_input" and action.arguments.get("kind") in ["key", "move", "pan", "zoom", "wheel"]:
			action.arguments["context"] = frame.context
			action.arguments["frame_id"] = frame.frame_id
		input_bridge.request(action.command, action.arguments)
		sent_total += 1
		if action.command == "ui_input" and action.arguments.get("kind") == "pan": sent_pan += 1
		elif action.command == "ui_input" and action.arguments.get("kind") == "move": sent_move += 1
	if dialog_bridge != null and dialog_bridge.is_authenticated and dialog_bridge.pending.is_empty():
		if not queued_dialog_action.is_empty():
			dialog_bridge.request("dialog_action", queued_dialog_action)
			queued_dialog_action = {}
		elif Time.get_ticks_msec() >= next_dialog:
			next_dialog = Time.get_ticks_msec() + 350
			dialog_bridge.request("get_dialog")
	if bridge == null or not bridge.is_authenticated or not bridge.pending.is_empty(): return
	if shared_frames.path.is_empty() and (want_frame or not want_world and tabs.current_tab == 0 and Time.get_ticks_msec() >= next_frame or not deferred_system.is_empty()):
		want_frame = false
		next_frame = Time.get_ticks_msec() + 150
		bridge.request("get_ui_frame", {"last_frame_id": frame.get("frame_id", "")})
	elif want_world:
		want_world = false
		_poll()
	elif tabs.current_tab == 1 and world != null:
		var needed: Array = map_view.needed_tiles()
		if not needed.is_empty() and world.data.has("context"):
			bridge.request("get_map_tiles", {"map": int(world.data.map.index), "context": world.data.context, "hexes": needed})

func _poll() -> void:
	if bridge.is_authenticated and bridge.pending.is_empty():
		bridge.request("get_world_summary")

func _response(command: String, data: Dictionary) -> void:
	if command == "get_world_summary":
		if data.get("ready", false):
			bridge.request("get_snapshot")
		else:
			status_label.text = "Loading copied save… %s" % str(data.get("load_phase", "")) if data.get("loading", false) else "Use Load save or continue in the Game tab."
			status_label.visible = true
	elif command == "get_snapshot":
		_accept_snapshot(data, "Live bridge")
	elif command == "get_hex_details":
		var hex: Dictionary = data.get("hex", {})
		if int(hex.get("x", -1)) == selected.x and int(hex.get("y", -1)) == selected.y:
			_show_hex(hex, data.get("units", []))
	elif command == "get_ui_frame":
		frame = data
		if world != null and not frame.get("busy", false) and frame.get("context", "") != world.data.get("context", ""): want_world = true
		var error: String = workspace.set_frame(data)
		var timestamp := int(data.get("last_input_timestamp", 0))
		if timestamp > last_input_timestamp:
			last_input_timestamp = timestamp
			input_latencies.append(Time.get_ticks_msec() - timestamp)
			if input_latencies.size() > 256: input_latencies.pop_front()
		if not error.is_empty(): status_label.text = error
		else: status_label.visible = false
		if not deferred_system.is_empty():
			var system := deferred_system
			deferred_system = ""
			_queue_action("open_system", {"system": system, "context": frame.context, "frame_id": frame.frame_id})
	elif command == "get_map_tiles":
		var error: String = map_view.accept_tiles(data)
		if not error.is_empty(): status_label.text = error
		source_label.text = "Original game graphics · %d cached hexes · native scaling" % map_view.tiles.size()
	elif command in ["ui_input", "open_system", "select_unit", "move_unit", "load_save", "dialog_action", "resize_canvas"]:
		want_frame = true
		want_world = tabs.current_tab == 1 or command == "load_save"
		if command == "load_save":
			world = null
			map_view.world = null
			map_view.tiles.clear()
			map_view.queue_redraw()
			poll_timer.start()
			status_label.text = "Loading a private copy of the selected save…"

func _command_failed(_command: String, code: String, _message: String) -> void:
	command_errors += 1
	if code in ["stale_frame", "stale_context", "not_ready", "busy"]:
		want_frame = true
		next_frame = Time.get_ticks_msec() + 1000

func _is_presentation(action: Dictionary) -> bool:
	var kind: String = action.arguments.get("kind", "")
	return action.command == "ui_input" and kind in ["move", "pan", "zoom", "wheel"]

func _is_zoom(action: Dictionary) -> bool:
	var kind: String = action.arguments.get("kind", "")
	return action.command == "ui_input" and kind in ["zoom", "wheel"]

func _camera_pipeline_allowed() -> bool:
	if queued_actions.is_empty(): return false
	for queued: Dictionary in queued_actions:
		if not _is_presentation(queued) or _is_zoom(queued): return false
	return true

func _take_next_input() -> Dictionary:
	# A click targets the frame the user saw. Drain ambient camera input after it, never before.
	for i in range(queued_actions.size()):
		var queued: Dictionary = queued_actions[i]
		if not _is_presentation(queued):
			return queued_actions.pop_at(i)
	return queued_actions.pop_front()

func _queue_action(command: String, arguments: Dictionary) -> void:
	var presentation: bool = command == "ui_input" and arguments.get("kind") in ["move", "pan", "zoom", "wheel"]
	if not bridge.is_authenticated or (not writable and command not in ["load_save", "resize_canvas"] and not presentation):
		status_label.text = "Reconnect to an engine with orders enabled."
		return
	if command == "ui_input" and arguments.get("kind") == "move" and not queued_actions.is_empty(): return
	if command == "ui_input" and arguments.get("kind") in ["zoom", "wheel"]:
		# Never queue a burst of expensive original map rebuilds; keep only the newest notch.
		for queued: Dictionary in queued_actions:
			if queued.command == "ui_input" and queued.arguments.get("kind") in ["zoom", "wheel"]:
				queued.arguments["delta"] = arguments.delta
				queued.arguments["x"] = arguments.x
				queued.arguments["y"] = arguments.y
				queued.arguments["client_timestamp"] = Time.get_ticks_msec()
				return
	if command == "ui_input" and arguments.get("kind") == "pan":
		# Keep the latest held direction, never build a backlog of camera movement.
		for queued: Dictionary in queued_actions:
			if queued.command == "ui_input" and queued.arguments.get("kind") == "pan":
				queued.arguments["dx"] = arguments.dx
				queued.arguments["dy"] = arguments.dy
				queued.arguments["client_timestamp"] = Time.get_ticks_msec()
				return
	if command == "ui_input" and arguments.get("repeat", false) and not queued_actions.is_empty():
		var previous: Dictionary = queued_actions.back().arguments
		if previous.get("kind") == "key" and previous.get("key") == arguments.key and previous.get("pressed", false): return
	if queued_actions.size() >= 64:
		status_label.text = "Waiting for the game to process input…"
		return
	arguments["operation_id"] = Crypto.new().generate_random_bytes(16).hex_encode()
	if command == "ui_input" and arguments.get("kind") != "move": arguments["client_timestamp"] = Time.get_ticks_msec()
	queued_actions.append({"command": command, "arguments": arguments})

func _ui_input(arguments: Dictionary) -> void:
	if frame.is_empty(): return
	arguments["context"] = frame.context
	arguments["frame_id"] = frame.frame_id
	_queue_action("ui_input", arguments)

func _open_system(index: int) -> void:
	tabs.current_tab = 0
	deferred_system = SYSTEMS[index]
	want_frame = true

func _formation_selected(index: int) -> void:
	selected_unit = world.units.get(selected, [])[index]
	move_button.disabled = not writable
	if writable: _queue_action("select_unit", _unit_arguments())

func _unit_arguments() -> Dictionary:
	return {"unit": int(selected_unit.index), "origin_x": int(selected_unit.x), "origin_y": int(selected_unit.y), "map": int(world.data.map.index), "context": world.data.get("context", "")}

func _begin_move() -> void:
	map_view.move_mode = not map_view.move_mode
	move_button.text = "Cancel movement selection" if map_view.move_mode else "Move selected formation…"
	status_label.text = "Choose a destination. The original game validates movement and handles any combat."

func _move_to(coord: Vector2i) -> void:
	if selected_unit.is_empty(): return
	var arguments := _unit_arguments()
	arguments.merge({"x": coord.x, "y": coord.y})
	_queue_action("move_unit", arguments)
	map_view.move_mode = false
	move_button.text = "Move selected formation…"

func _choose_save() -> void:
	var dialog := FileDialog.new()
	dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.filters = PackedStringArray(["*.se1 ; Shadow Empire save"])
	if bridge.config.has("save_dir"): dialog.current_dir = str(bridge.config.save_dir)
	dialog.file_selected.connect(func(path): _queue_action("load_save", {"save_path": path}))
	dialog.file_selected.connect(func(_path): dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered_ratio(0.8)

func _reflow_canvas() -> void:
	if frame.is_empty(): return
	var dimensions: Vector2 = workspace.size
	_queue_action("resize_canvas", {"width": clampi(int(dimensions.x), 1280, 3840), "height": clampi(int(dimensions.y), 768, 2160), "context": frame.context})

func _failed(message: String) -> void:
	status_label.text = message
	status_label.visible = true
	if not bridge.is_authenticated:
		poll_timer.stop()
		writable = false

func _accept_snapshot(data: Dictionary, origin: String) -> void:
	var next_world := World.new()
	var error: String = next_world.load_snapshot(data)
	if not error.is_empty():
		status_label.text = "Snapshot rejected: " + error
		return
	world = next_world
	map_view.set_world(world)
	if world.hexes.has(selected):
		map_view.selected = selected
		_show_hex(world.hexes[selected], world.units.get(selected, []))
	summary_label.text = "Round %d  ·  %s  ·  %d × %d hexes  ·  %d formations" % [int(data.get("round", 0)), world.regime_name(int(data.player_regime)), world.width, world.height, data.units.size()]
	status_label.text = "Background engine · orders enabled" if writable else "Snapshot · read-only"
	status_label.visible = false
	source_label.text = "%s (%s)  ·  capture %d  ·  game %s  ·  own formations only" % [origin, str(data.get("source", "unknown")), int(data.get("snapshot_id", 0)), str(data.get("game_version", "unknown"))]
	# Refresh on demand after the first successful snapshot; avoid streaming entire worlds.
	poll_timer.stop()

func _select_hex(coord: Vector2i) -> void:
	selected = coord
	_show_hex(world.hexes[coord], world.units.get(coord, []))
	if bridge.is_authenticated and bridge.pending.is_empty():
		bridge.request("get_hex_details", {"map": int(world.data.map.index), "x": coord.x, "y": coord.y})

func _show_hex(hex: Dictionary, units: Array) -> void:
	formations.clear()
	for unit: Dictionary in units:
		formations.add_item("%s · %d AP" % [str(unit.name), int(unit.get("ap", 0))])
		if not selected_unit.is_empty() and int(selected_unit.index) == int(unit.index):
			selected_unit = unit
			formations.select(formations.item_count - 1)
	move_button.disabled = selected_unit.is_empty() or not writable
	var text := "HEX %d, %d\n\n%s\nVisibility: %s\nOwner: %s\n" % [int(hex.x), int(hex.y), world.terrain_name(hex), str(hex.visibility).capitalize(), world.regime_name(int(hex.get("regime", -1)))]
	if hex.has("location"):
		text += "Settlement: %s\n" % str(hex.location)
	if not str(hex.get("name", "")).is_empty():
		text += "Name: %s\n" % str(hex.name)
	for kind: String in ["roads", "rivers"]:
		var count := 0
		for edge: Variant in hex.get(kind, []):
			if int(edge) >= 0:
				count += 1
		if hex.has(kind):
			text += "%s: %d connected edges\n" % [kind.capitalize(), count]
	text += "\nYOUR FORMATIONS\n"
	if units.is_empty():
		text += "None on this hex."
	for unit: Dictionary in units:
		text += "\n%s%s\nIndex %d · movement AP spent: %d\n" % [str(unit.name), " [HQ]" if unit.get("is_hq", false) else "", int(unit.index), int(unit.get("move_ap_spent", 0))]
	inspector.text = text

func _choose_snapshot() -> void:
	var dialog := FileDialog.new()
	dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.filters = PackedStringArray(["*.json ; Bridge snapshot"])
	dialog.file_selected.connect(_open_snapshot)
	dialog.file_selected.connect(func(_path): dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered_ratio(0.7)

func _open_snapshot(path: String) -> void:
	if not FileAccess.file_exists(path):
		status_label.text = "Snapshot file does not exist: " + path
		return
	var file := FileAccess.open(path, FileAccess.READ)
	if file.get_length() > Bridge.MAX_RESPONSE:
		status_label.text = "Snapshot exceeds 32 MiB."
		return
	var data: Variant = JSON.parse_string(file.get_as_text())
	if not data is Dictionary:
		status_label.text = "Invalid snapshot JSON."
		return
	bridge.disconnect_bridge()
	dialog_bridge.disconnect_bridge()
	input_bridge.disconnect_bridge()
	shared_frames.open_file("")
	writable = false
	poll_timer.stop()
	tabs.current_tab = 1
	_accept_snapshot(data, "Replay: " + path.get_file())

extends Control

const Bridge = preload("res://scripts/bridge_client.gd")
const World = preload("res://scripts/world_snapshot.gd")
const HexMap = preload("res://scripts/hex_map.gd")
const GameWorkspace = preload("res://scripts/game_workspace.gd")
const NativeDialog = preload("res://scripts/native_dialog.gd")
const EngineHost = preload("res://scripts/engine_host.gd")
const BattleReports = preload("res://scripts/battle_reports.gd")
const SharedFrames = preload("res://scripts/shared_frames.gd")
const AudioManager = preload("res://scripts/audio_manager.gd")
const StrategicMap = preload("res://scripts/strategic_map.gd")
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
var next_frame := 0
var want_frame := false
var want_world := false
var want_counters := false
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
var report_panel: Window
var report_bridge: Node
var next_reports := 0
var audio_manager: Node
var audio_bridge: Node
var next_audio := 0
var ui_bridge: Node
var next_ui := 0
var ui_cursor := 0
var strategic_map: Control
var auto_scaling := true
var reflow_pending := false
var next_reflow_check := 0
var runtime_capabilities: Array = []
var render_manifest_context := ""
var want_manifest := false
var sent_total := 0
var sent_pan := 0
var sent_move := 0
var command_errors := 0


func _ready() -> void:
	DisplayServer.window_set_title("Shadow Empire : Planetary Conquest")
	# Present the original composition at native pixels. The project's 1440x900 canvas scaling
	# would otherwise enlarge every control on a 3440x1440 desktop.
	get_viewport().content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	get_viewport().content_scale_size = Vector2i.ZERO
	Engine.max_fps = 60  # Xvfb may not support VSync; avoid an uncapped software render loop.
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
	dialog_bridge.response.connect(
		func(command, data):
			if command == "get_dialog":
				native_dialog.present(data)
			elif command == "dialog_action":
				next_dialog = 0
				want_frame = true
				want_world = true
	)
	report_bridge = Bridge.new()
	add_child(report_bridge)
	report_bridge.failed.connect(func(message): report_panel.status.text = message)
	report_bridge.response.connect(
		func(command, data):
			if command == "get_live_reports":
				report_panel.accept_feed(data)
	)
	report_panel = BattleReports.new()
	add_child(report_panel)
	audio_manager = AudioManager.new()
	add_child(audio_manager)
	audio_bridge = Bridge.new()
	add_child(audio_bridge)
	audio_bridge.failed.connect(func(message): status_label.text = message)
	audio_bridge.response.connect(
		func(command, data):
			if command == "get_audio_events":
				audio_manager.accept_events(data)
	)
	ui_bridge = Bridge.new()
	add_child(ui_bridge)
	ui_bridge.failed.connect(func(message): status_label.text = message)
	ui_bridge.response.connect(
		func(command, data):
			if command != "get_ui_events":
				return
			ui_cursor = maxi(ui_cursor, int(data.get("latest", 0)))
			for event in data.get("events", []):
				_apply_ui_event(str(event.get("kind", "")))
	)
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
	# The original game composition owns the window. SEGODOT options live in the game's own
	# Preferences screen; no extra Godot title/menu frame is drawn around the map.
	status_label = Label.new()
	status_label.text = "Starting…"
	status_label.add_theme_font_size_override("font_size", 13)
	status_label.visible = false
	summary_label = Label.new()
	summary_label.visible = false
	source_label = Label.new()
	source_label.visible = false
	tabs = TabContainer.new()
	tabs.tabs_visible = false
	tabs.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(tabs)
	workspace = GameWorkspace.new()
	workspace.name = "Game"
	workspace.input_requested.connect(_ui_input)
	workspace.camera_requested.connect(_navigate_to)
	tabs.add_child(workspace)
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
	limitations.text = (
		"Game: original layout, icons and orders.\nNative map: GPU terrain, "
		+ "fog and overlays.\nTerrain transitions, roads and formation "
		+ "counters.\nUse the Game view for all orders and map layers."
	)
	limitations.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	limitations.add_theme_color_override("font_color", Color("ccb98a"))
	side.add_child(limitations)
	tabs.tab_changed.connect(_tab_changed)
	# Transient messages only; the game composition remains the visible frame.
	status_label.anchor_left = 0.5
	status_label.anchor_right = 0.5
	status_label.offset_left = -460
	status_label.offset_right = 460
	status_label.offset_top = 8
	status_label.offset_bottom = 44
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status_label.add_theme_color_override("font_color", Color("ffd7a1"))
	status_label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.9))
	status_label.add_theme_constant_override("shadow_offset_x", 1)
	status_label.add_theme_constant_override("shadow_offset_y", 1)
	status_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(status_label)
	strategic_map = StrategicMap.new()
	strategic_map.camera_requested.connect(_navigate_to)
	add_child(strategic_map)
	strategic_map.closed.connect(func(): pass)


func _unhandled_input(event: InputEvent) -> void:
	if (
		event is InputEventKey
		and event.pressed
		and not event.echo
		and event.ctrl_pressed
		and event.keycode == KEY_M
	):
		workspace.toggle_minimap()
		get_viewport().set_input_as_handled()


func _tab_changed(index: int) -> void:
	summary_label.visible = index == 1
	source_label.visible = index == 1
	if index == 0:
		want_frame = true
	else:
		want_world = true


func _apply_ui_event(action: String) -> void:
	match action:
		"load_save":
			_choose_save()
		"reflow":
			_reflow_canvas()
		"fullscreen":
			DisplayServer.window_set_mode(
				(
					DisplayServer.WINDOW_MODE_WINDOWED
					if DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
					else DisplayServer.WINDOW_MODE_FULLSCREEN
				)
			)
		"native_map":
			tabs.current_tab = 1 if tabs.current_tab == 0 else 0
		"strategic_map":
			_toggle_strategic_map()
		"minimap":
			workspace.toggle_minimap()
		"battle_reports":
			report_panel.popup_centered()
		"music":
			_toggle_music()
		"refresh":
			_poll()
		"reconnect":
			_connect()
		"snapshot":
			_choose_snapshot()


func _toggle_strategic_map() -> void:
	if strategic_map.visible:
		strategic_map.visible = false
	elif world != null:
		strategic_map.set_world(world)
		strategic_map.open()
		want_counters = "get_map_counters" in runtime_capabilities


func _toggle_music() -> void:
	if frame.is_empty() or not bridge.is_authenticated:
		return
	var audio: Dictionary = frame.get("audio", {})
	_queue_action(
		"set_audio", {"music": not bool(audio.get("music", false)), "context": frame.context}
	)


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
	report_bridge.disconnect_bridge()


func _authenticated(info: Dictionary) -> void:
	runtime_capabilities = info.get("capabilities", [])
	audio_manager.configure(bridge.config)
	if "get_audio_events" in runtime_capabilities:
		audio_bridge.connect_bridge(connection_path)
	if "get_ui_events" in runtime_capabilities:
		ui_bridge.connect_bridge(connection_path)
	if "get_live_reports" in runtime_capabilities:
		report_bridge.connect_bridge(connection_path)
	if not str(info.get("icon_png", "")).is_empty():
		var icon := Image.new()
		if icon.load_png_from_buffer(Marshalls.base64_to_raw(info.icon_png)) == OK:
			DisplayServer.set_icon(icon)
	native_dialog.runtime_dir = str(bridge.config.get("runtime_dir", ""))
	writable = not info.get("read_only", true)
	shared_frames.open_file(str(bridge.config.get("frame_path", "")))
	status_label.text = (
		"Background engine connected · %s" % ("orders enabled" if writable else "read-only")
	)
	status_label.visible = false
	want_frame = true
	poll_timer.start()
	_poll()


## Keep the original interface at native pixel size on wide windows. The original screen
## controllers lay out toolbars at the edges and give the map the extra width.
func _maybe_auto_scale() -> void:
	if not auto_scaling or frame.is_empty() or reflow_pending:
		return
	if bridge == null or not bridge.is_authenticated:
		return
	var available := workspace.size
	if available.x < 1280 or available.y < 768:
		return
	var ratio := available.x / maxf(1.0, available.y)
	if ratio < 1.95:
		if workspace.display_scale > 0 and frame.width <= available.x + 8:
			workspace.display_scale = 0.0
			workspace.view_offset = Vector2.ZERO
			workspace.queue_redraw()
		return
	var target := Vector2i(
		clampi(int(available.x), 1280, 3840), clampi(int(available.y), 768, 2160)
	)
	if absi(target.x - int(frame.width)) <= 16 and absi(target.y - int(frame.height)) <= 16:
		if workspace.display_scale != 1.0:
			workspace.display_scale = 1.0
			workspace.view_offset = Vector2.ZERO
			workspace.queue_redraw()
		return
	# Reflow mutates the original screen and must not race a popup, order, or AI turn.
	if (
		frame.get("screen", "") != "PlayScreenClass2"
		or frame.get("busy", false)
		or int(frame.get("order_type", 0)) != 0
	):
		workspace.display_scale = 0.0
		return
	if Time.get_ticks_msec() < next_reflow_check:
		return
	next_reflow_check = Time.get_ticks_msec() + 1500
	reflow_pending = true
	workspace.display_scale = 0.0
	workspace.queue_redraw()
	_queue_action(
		"resize_canvas", {"width": target.x, "height": target.y, "context": frame.context}
	)


func _process(_delta: float) -> void:
	_maybe_auto_scale()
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
			output.store_string(
				JSON.stringify(
					{
						"fps": Engine.get_frames_per_second(),
						"frames_received": shared_frames.received,
						"raw_read_ms": shared_frames.last_read_usec / 1000.0,
						"texture_upload_ms": workspace.upload_usec / 1000.0,
						"input_to_frame_ms": input_latencies,
						"input_p50_ms": p50,
						"input_p95_ms": p95,
						"server_publish_ms": frame.get("last_publish_ms", 0),
						"server_paint_ms": frame.get("last_paint_ms", 0),
						"server_queue_ms": frame.get("queue_ms", 0),
						"server_dispatch_ms": frame.get("dispatch_ms", 0),
						"queued_input": queued_actions.size(),
						"pending_input": input_bridge.pending.size() if input_bridge != null else 0,
						"sent_total": sent_total,
						"sent_pan": sent_pan,
						"sent_move": sent_move,
						"command_errors": command_errors,
						"pending_detail":
						input_bridge.pending.values() if input_bridge != null else [],
						"frame": frame.get("frame_id", "")
					}
				)
			)
	if bridge != null and bridge.is_authenticated and not shared_frames.path.is_empty():
		var incoming := shared_frames.poll()
		if not incoming.is_empty():
			_response("get_ui_frame", incoming)
			incoming.erase("pixels")
	# Continuous panning may run a few steps ahead. Zoom rebuilds the original map window, so it
	# stays strictly one-at-a-time; clicks and keys stay behind every outstanding command.
	var allowance := 3 if _camera_pipeline_allowed() else 1
	if (
		input_bridge != null
		and input_bridge.is_authenticated
		and input_bridge.pending.size() < allowance
		and not queued_actions.is_empty()
		and not frame.is_empty()
	):
		var action: Dictionary = _take_next_input()
		if (
			action.command == "ui_input"
			and action.arguments.get("kind") in ["key", "move", "pan", "zoom", "wheel", "center"]
		):
			action.arguments["context"] = frame.context
			action.arguments["frame_id"] = frame.frame_id
		input_bridge.request(action.command, action.arguments)
		sent_total += 1
		if action.command == "ui_input" and action.arguments.get("kind") == "pan":
			sent_pan += 1
		elif action.command == "ui_input" and action.arguments.get("kind") == "move":
			sent_move += 1
	if (
		dialog_bridge != null
		and dialog_bridge.is_authenticated
		and dialog_bridge.pending.is_empty()
	):
		if not queued_dialog_action.is_empty():
			dialog_bridge.request("dialog_action", queued_dialog_action)
			queued_dialog_action = {}
		elif Time.get_ticks_msec() >= next_dialog:
			next_dialog = Time.get_ticks_msec() + 350
			dialog_bridge.request("get_dialog")
	# A queued dialog/query can wait behind synchronous simulation work. Report reads use an
	# independent socket and immutable engine publications, so they never wait for that dispatcher.
	if (
		report_bridge != null
		and report_bridge.is_authenticated
		and report_bridge.pending.is_empty()
		and Time.get_ticks_msec() >= next_reports
	):
		next_reports = Time.get_ticks_msec() + 500
		report_bridge.request(
			"get_live_reports", {"after": report_panel.latest, "epoch": report_panel.epoch}
		)
	if (
		audio_bridge != null
		and audio_bridge.is_authenticated
		and audio_bridge.pending.is_empty()
		and Time.get_ticks_msec() >= next_audio
	):
		next_audio = Time.get_ticks_msec() + 40
		audio_bridge.request("get_audio_events", {"after": audio_manager.last_sequence})
	if (
		ui_bridge != null
		and ui_bridge.is_authenticated
		and ui_bridge.pending.is_empty()
		and Time.get_ticks_msec() >= next_ui
	):
		next_ui = Time.get_ticks_msec() + 100
		ui_bridge.request("get_ui_events", {"after": ui_cursor})
	if bridge == null or not bridge.is_authenticated or not bridge.pending.is_empty():
		return
	if (
		shared_frames.path.is_empty()
		and (
			want_frame
			or not want_world and tabs.current_tab == 0 and Time.get_ticks_msec() >= next_frame
		)
	):
		want_frame = false
		next_frame = Time.get_ticks_msec() + 150
		bridge.request("get_ui_frame", {"last_frame_id": frame.get("frame_id", "")})
	elif want_manifest:
		want_manifest = false
		bridge.request("get_render_manifest")
	elif want_world:
		want_world = false
		_poll()
	elif want_counters and world != null and frame.get("screen", "") == "PlayScreenClass2":
		want_counters = false
		bridge.request(
			"get_map_counters",
			{"context": world.data.context, "graphics_revision": world.data.graphics_revision}
		)
	elif tabs.current_tab == 1 and world != null:
		var needed: Array = map_view.needed_tiles()
		if not needed.is_empty() and world.data.has("context"):
			bridge.request(
				"get_map_tiles",
				{"map": int(world.data.map.index), "context": world.data.context, "hexes": needed}
			)


func _navigate_to(coord: Vector2i) -> void:
	map_view.center_on(coord)
	if frame.get("screen", "") == "PlayScreenClass2" and not frame.get("busy", false):
		_ui_input({"kind": "center", "x": coord.x, "y": coord.y})


func _poll() -> void:
	if bridge.is_authenticated and bridge.pending.is_empty():
		bridge.request("get_world_summary")


func _response(command: String, data: Dictionary) -> void:
	if command == "get_world_summary":
		if data.get("ready", false):
			bridge.request("get_snapshot")
		else:
			status_label.text = (
				"Loading copied save… %s" % str(data.get("load_phase", ""))
				if data.get("loading", false)
				else "Use Load save or continue in the Game tab."
			)
			status_label.visible = true
	elif command == "get_snapshot":
		_accept_snapshot(data, "Live bridge")
	elif command == "get_hex_details":
		var hex: Dictionary = data.get("hex", {})
		if int(hex.get("x", -1)) == selected.x and int(hex.get("y", -1)) == selected.y:
			_show_hex(hex, data.get("units", []))
	elif command == "get_ui_frame":
		frame = data
		audio_manager.apply_state(frame.get("audio", {}))
		if (
			world != null
			and not frame.get("busy", false)
			and (
				frame.get("context", "") != world.data.get("context", "")
				or frame.get("graphics_revision", "") != world.data.get("graphics_revision", "")
			)
		):
			want_world = true
		var error: String = workspace.set_frame(data)
		var timestamp := int(data.get("last_input_timestamp", 0))
		if timestamp > last_input_timestamp:
			last_input_timestamp = timestamp
			input_latencies.append(Time.get_ticks_msec() - timestamp)
			if input_latencies.size() > 256:
				input_latencies.pop_front()
		if not error.is_empty():
			status_label.text = error
		else:
			status_label.visible = false
	elif command == "get_render_manifest":
		var asset_dir := str(bridge.config.get("asset_dir", ""))
		var error: String = map_view.accept_manifest(data, asset_dir)
		strategic_map.accept_manifest(data, asset_dir)
		workspace.accept_manifest(data, asset_dir)
		if not error.is_empty():
			status_label.text = error
		else:
			source_label.text = (
				"Godot shader terrain · native roads and counters · experimental "
				+ "border rendering"
			)
	elif command == "get_map_counters":
		var error: String = map_view.accept_counters(data)
		strategic_map.map_view.accept_counters(data)
		if not error.is_empty():
			status_label.text = error
	elif command == "get_map_tiles":
		var error: String = map_view.accept_tiles(data)
		if not error.is_empty():
			status_label.text = error
		source_label.text = (
			"Original game graphics · %d cached hexes · native scaling" % map_view.tiles.size()
		)
	elif command == "set_audio":
		frame["audio"] = data.get("audio", frame.get("audio", {}))
		audio_manager.apply_state(frame["audio"])
		want_frame = true
	elif (
		command
		in [
			"ui_input",
			"open_system",
			"select_unit",
			"move_unit",
			"load_save",
			"dialog_action",
			"resize_canvas"
		]
	):
		if command == "resize_canvas":
			reflow_pending = false
		want_frame = true
		want_world = tabs.current_tab == 1 or command == "load_save"
		if command == "load_save":
			world = null
			map_view.clear_world()
			workspace.set_world(null)
			strategic_map.set_world(null)
			poll_timer.start()
			status_label.text = "Loading a private copy of the selected save…"


func _command_failed(command: String, code: String, _message: String) -> void:
	command_errors += 1
	if command == "resize_canvas":
		reflow_pending = false
		next_reflow_check = Time.get_ticks_msec() + 4000
	if code in ["stale_frame", "stale_context", "not_ready", "busy"]:
		want_frame = true
		next_frame = Time.get_ticks_msec() + 1000


func _is_presentation(action: Dictionary) -> bool:
	var kind: String = action.arguments.get("kind", "")
	return action.command == "ui_input" and kind in ["move", "pan", "zoom", "wheel", "center"]


func _is_zoom(action: Dictionary) -> bool:
	var kind: String = action.arguments.get("kind", "")
	return action.command == "ui_input" and kind in ["zoom", "wheel"]


func _camera_pipeline_allowed() -> bool:
	if queued_actions.is_empty():
		return false
	for queued: Dictionary in queued_actions:
		if not _is_presentation(queued) or _is_zoom(queued):
			return false
	return true


func _take_next_input() -> Dictionary:
	# A click targets the frame the user saw. Drain ambient camera input after it, never before.
	for i in range(queued_actions.size()):
		var queued: Dictionary = queued_actions[i]
		if not _is_presentation(queued):
			return queued_actions.pop_at(i)
	return queued_actions.pop_front()


func _queue_action(command: String, arguments: Dictionary) -> void:
	var presentation: bool = (
		command == "ui_input"
		and arguments.get("kind") in ["move", "pan", "zoom", "wheel", "center"]
	)
	if (
		not bridge.is_authenticated
		or (not writable and command not in ["load_save", "resize_canvas"] and not presentation)
	):
		status_label.text = "Reconnect to an engine with orders enabled."
		return
	if command == "ui_input" and arguments.get("kind") == "move" and not queued_actions.is_empty():
		return
	if command == "ui_input" and arguments.get("kind") in ["zoom", "wheel"]:
		# Never queue a burst of expensive original map rebuilds; keep only the newest notch.
		for queued: Dictionary in queued_actions:
			if queued.command == "ui_input" and queued.arguments.get("kind") in ["zoom", "wheel"]:
				queued.arguments["delta"] = arguments.delta
				queued.arguments["x"] = arguments.x
				queued.arguments["y"] = arguments.y
				queued.arguments["client_timestamp"] = Time.get_ticks_msec()
				return
	if command == "ui_input" and arguments.get("kind") == "center":
		for queued: Dictionary in queued_actions:
			if queued.command == "ui_input" and queued.arguments.get("kind") == "center":
				queued.arguments["x"] = arguments.x
				queued.arguments["y"] = arguments.y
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
		if (
			previous.get("kind") == "key"
			and previous.get("key") == arguments.key
			and previous.get("pressed", false)
		):
			return
	if queued_actions.size() >= 64:
		status_label.text = "Waiting for the game to process input…"
		return
	arguments["operation_id"] = Crypto.new().generate_random_bytes(16).hex_encode()
	if command == "ui_input" and arguments.get("kind") != "move":
		arguments["client_timestamp"] = Time.get_ticks_msec()
	queued_actions.append({"command": command, "arguments": arguments})


func _ui_input(arguments: Dictionary) -> void:
	if frame.is_empty():
		return
	arguments["context"] = frame.context
	arguments["frame_id"] = frame.frame_id
	_queue_action("ui_input", arguments)


func _formation_selected(index: int) -> void:
	selected_unit = world.units.get(selected, [])[index]
	move_button.disabled = not writable
	if writable:
		_queue_action("select_unit", _unit_arguments())


func _unit_arguments() -> Dictionary:
	return {
		"unit": int(selected_unit.index),
		"origin_x": int(selected_unit.x),
		"origin_y": int(selected_unit.y),
		"map": int(world.data.map.index),
		"context": world.data.get("context", "")
	}


func _begin_move() -> void:
	map_view.move_mode = not map_view.move_mode
	move_button.text = (
		"Cancel movement selection" if map_view.move_mode else "Move selected formation…"
	)
	status_label.text = (
		"Choose a destination. " + "The original game validates movement and handles any combat."
	)


func _move_to(coord: Vector2i) -> void:
	if selected_unit.is_empty():
		return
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
	if bridge.config.has("save_dir"):
		dialog.current_dir = str(bridge.config.save_dir)
	dialog.file_selected.connect(func(path): _queue_action("load_save", {"save_path": path}))
	dialog.file_selected.connect(func(_path): dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered_ratio(0.8)


func _reflow_canvas() -> void:
	if frame.is_empty():
		return
	var dimensions: Vector2 = workspace.size
	reflow_pending = true
	_queue_action(
		"resize_canvas",
		{
			"width": clampi(int(dimensions.x), 1280, 3840),
			"height": clampi(int(dimensions.y), 768, 2160),
			"context": frame.context
		}
	)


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
	want_counters = (
		"get_map_counters" in runtime_capabilities
		and (tabs.current_tab == 1 or strategic_map.visible)
	)
	map_view.set_world(world)
	workspace.set_world(world)
	strategic_map.set_world(world)
	if (
		bridge.is_authenticated
		and "get_render_manifest" in runtime_capabilities
		and render_manifest_context != str(data.get("context", ""))
	):
		render_manifest_context = str(data.get("context", ""))
		want_manifest = true
	if world.hexes.has(selected):
		map_view.selected = selected
		_show_hex(world.hexes[selected], world.units.get(selected, []))
	summary_label.text = (
		"Round %d  ·  %s  ·  %d × %d hexes  ·  %d formations"
		% [
			int(data.get("round", 0)),
			world.regime_name(int(data.player_regime)),
			world.width,
			world.height,
			data.units.size()
		]
	)
	status_label.text = "Background engine · orders enabled" if writable else "Snapshot · read-only"
	status_label.visible = false
	source_label.text = (
		"%s (%s)  ·  capture %d  ·  game %s  ·  own formations only"
		% [
			origin,
			str(data.get("source", "unknown")),
			int(data.get("snapshot_id", 0)),
			str(data.get("game_version", "unknown"))
		]
	)
	# Refresh on demand after the first successful snapshot; avoid streaming entire worlds.
	poll_timer.stop()


func _select_hex(coord: Vector2i) -> void:
	selected = coord
	_show_hex(world.hexes[coord], world.units.get(coord, []))
	if bridge.is_authenticated and bridge.pending.is_empty():
		bridge.request(
			"get_hex_details", {"map": int(world.data.map.index), "x": coord.x, "y": coord.y}
		)


func _show_hex(hex: Dictionary, units: Array) -> void:
	formations.clear()
	for unit: Dictionary in units:
		formations.add_item("%s · %d AP" % [str(unit.name), int(unit.get("ap", 0))])
		if not selected_unit.is_empty() and int(selected_unit.index) == int(unit.index):
			selected_unit = unit
			formations.select(formations.item_count - 1)
	move_button.disabled = selected_unit.is_empty() or not writable
	var text := (
		"HEX %d, %d\n\n%s\nVisibility: %s\nOwner: %s\n"
		% [
			int(hex.x),
			int(hex.y),
			world.terrain_name(hex),
			str(hex.visibility).capitalize(),
			world.regime_name(int(hex.get("regime", -1)))
		]
	)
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
		text += (
			"\n%s%s\nIndex %d · movement AP spent: %d\n"
			% [
				str(unit.name),
				" [HQ]" if unit.get("is_hq", false) else "",
				int(unit.index),
				int(unit.get("move_ap_spent", 0))
			]
		)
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
	if file.get_length() > Bridge.MAX_RESPONSE_BYTES:
		status_label.text = "Snapshot exceeds 32 MiB."
		return
	var data: Variant = JSON.parse_string(file.get_as_text())
	if not data is Dictionary:
		status_label.text = "Invalid snapshot JSON."
		return
	bridge.disconnect_bridge()
	dialog_bridge.disconnect_bridge()
	input_bridge.disconnect_bridge()
	report_bridge.disconnect_bridge()
	shared_frames.open_file("")
	writable = false
	poll_timer.stop()
	tabs.current_tab = 1
	_accept_snapshot(data, "Replay: " + path.get_file())


func _exit_tree() -> void:
	# Status sources are kept for diagnostics without adding another game toolbar.
	for label: Label in [summary_label, source_label]:
		if is_instance_valid(label) and label.get_parent() == null:
			label.free()

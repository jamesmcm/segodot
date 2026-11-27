extends Control
## Default frontend: native map and the original controller's own screen layout,
## artwork, text and hit regions. No bitmap frame polling and no screen composition.

const Bridge = preload("res://scripts/bridge_client.gd")
const World = preload("res://scripts/world_snapshot.gd")
const EngineHost = preload("res://scripts/engine_host.gd")
const NativeView = preload("res://scenes/native_frontend.tscn")
const PlanetPreview = preload("res://scripts/planet_preview.gd")
const GenerationProgress = preload("res://scripts/generation_progress.gd")
const HexMap = preload("res://scripts/hex_map.gd")
const Hud = preload("res://scripts/native_hud.gd")
const NativeDialog = preload("res://scripts/native_dialog.gd")
const AudioManager = preload("res://scripts/audio_manager.gd")
const Reports = preload("res://scripts/battle_reports.gd")
const Minimap = preload("res://scripts/minimap.gd")
const StrategicMap = preload("res://scripts/strategic_map.gd")
const LauncherSettings = preload("res://scripts/launcher_settings.gd")
const Usability = preload("res://scripts/usability_controller.gd")
const UsabilityOptions = preload("res://scripts/usability_settings.gd")

var bridge: Bridge
var input_bridge: Bridge
var dialog_bridge: Bridge
var audio_bridge: Bridge
var report_bridge: Bridge
var ui_bridge: Bridge
var frame_bridge: Bridge
var engine_host: EngineHost
var native_dialog: NativeDialog
var audio_manager: AudioManager
var report_panel: Reports
var map_view: HexMap
var hud: Hud
var minimap: Minimap
var cinematic: TextureRect
var strategic_map: StrategicMap
var toast: Label
var settings := LauncherSettings.new()
var ui_scale := 1.0
var terrain_icons := false
var terrain_mod_dir := ""
var wasd_pan := false

var toast_until := 0

var world: World
var world_timings: Dictionary = {}
var ui: Dictionary = {}
var actions: Array = []
var held_keys: Dictionary = {}
var connection_path := ""
var snapshot_path := ""
var session_ready := false
var usability: Usability

var ui_cursor := 0
var next_events := 0
var next_ui := 0
var next_dialog := 0
var next_audio := 0
var next_report := 0
var next_frame := 0
var cinematic_frame_id := ""
var history_frame_id := ""
var history_camera: Array = []
var dialog_answer: Dictionary = {}
var screen := ""
var preview_active := false
var preview_inline_active := false
var preview_shroud: Label
var inline_shroud: Label
var next_preview := 0
var preview_window: PlanetPreview
var preview_map: HexMap
var preview_button: Button

var want_world := false
var want_counters := false
var last_logistics := -1
var last_operational := false
var want_manifest := false
var manifest_context := ""
var manifest: Dictionary = {}
var last_snapshot_revision := ""
var selected := Vector2i(-1, -1)
var selected_unit := -1

var hover_wanted := Vector2i(-1, -1)
var hover_sent := Vector2i(-2, -2)
var hover_pending := false
var next_hover := 0
var order_active := false

var resize_pending := false
var next_resize_check := 0
var resize_deadline := 0
var busy_active := false
var generation_action_pending := false
var generation_overlay: GenerationProgress
var generation_title: Label
var generation_detail: Label
var next_connect := 0
var ui_session := ""
var ui_serial := -1


func _ready() -> void:
	get_viewport().content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	get_viewport().content_scale_size = Vector2i.ZERO
	DisplayServer.window_set_title("SEGodot — Shadow Empire")
	Engine.max_fps = 60
	connection_path = ProjectSettings.globalize_path("res://../.local/connection.json")
	var args := OS.get_cmdline_user_args()
	for i in range(args.size() - 1):
		if args[i] == "--connection":
			connection_path = args[i + 1]
		elif args[i] == "--snapshot":
			snapshot_path = args[i + 1]
	_load_settings()
	_build_ui()
	bridge = _channel()
	input_bridge = _channel()
	dialog_bridge = _channel()
	audio_bridge = _channel()
	report_bridge = _channel()
	ui_bridge = _channel()
	frame_bridge = _channel()
	bridge.authenticated.connect(_authenticated)
	bridge.response.connect(_response)
	input_bridge.response.connect(_response)
	dialog_bridge.response.connect(
		func(command, data):
			if command == "get_dialog":
				native_dialog.present(data)
			elif command == "dialog_action":
				next_dialog = 0
				next_ui = 0
	)
	audio_bridge.response.connect(func(command, data): audio_manager.accept_events(data))
	report_bridge.response.connect(func(command, data): report_panel.accept_feed(data))
	frame_bridge.response.connect(
		func(command, data):
			if command == "get_native_history":
				_accept_history(data)
			else:
				_accept_cinematic(data)
	)
	ui_bridge.response.connect(
		func(command, data):
			ui_cursor = int(data.get("latest", ui_cursor))
			_accept_generation_progress(data.get("progress", {}))
			for event: Dictionary in data.get("events", []):
				_apply_ui_event(str(event.get("kind", "")))
	)
	engine_host = EngineHost.new()
	add_child(engine_host)
	engine_host.connection_ready.connect(_connect_session)
	engine_host.startup_failed.connect(_error)
	if snapshot_path.is_empty():
		_toast("Starting game engine…", 100000)
		engine_host.start(connection_path, args.has("--managed-engine"))
	else:
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(snapshot_path))
		if data is Dictionary:
			_accept_world(data)
		_toast("Recorded map · read only", 100000)
	get_window().focus_exited.connect(_release_keys)


func _connect_session(path: String) -> void:
	session_ready = true
	bridge.connect_bridge(path)


func _build_ui() -> void:
	# The fixed shell is an editable scene. Engine-described panels and document
	# controls remain dynamic because their geometry belongs to the simulation.
	var view := NativeView.instantiate()
	map_view = view.get_node("Map")
	hud = view.get_node("Hud")
	hud.ui_scale = ui_scale
	hud.frontend_values = _frontend_values()
	map_view.wasd_panning = wasd_pan
	add_child(view)

	cinematic = view.get_node("Cinematic")
	toast = view.get_node("Toast")
	minimap = view.get_node("Map/Minimap")
	# HexMap creates retained rendering layers in _ready(), after scene children.
	# Keep the fixed minimap above those layers in canvas and input order.
	map_view.move_child(minimap, -1)
	strategic_map = view.get_node("StrategicMap")
	native_dialog = view.get_node("Dialogs")
	audio_manager = view.get_node("Audio")
	report_panel = view.get_node("Reports")
	preview_button = view.get_node("PreviewButton")
	preview_window = view.get_node("Preview")
	preview_map = preview_window.map
	preview_shroud = preview_window.shroud
	inline_shroud = view.get_node("InlineShroud")
	generation_overlay = view.get_node("GenerationProgress")
	generation_title = generation_overlay.title_label
	generation_detail = generation_overlay.detail_label

	map_view.hex_clicked.connect(_hex_clicked)
	map_view.hex_hovered.connect(_map_hovered)
	map_view.mouse_exited.connect(_clear_hover)
	map_view.path_changed.connect(hud.set_path_cost)
	map_view.resized.connect(_fit_inline_preview)
	hud.action.connect(_action)
	hud.pointer_blocked.connect(_clear_hover)
	hud.resized.connect(_layout_cinematic)
	minimap.navigate.connect(map_view.center_on)
	strategic_map.camera_requested.connect(map_view.center_on)
	strategic_map.original_requested.connect(_open_original_strategic_map)
	native_dialog.action.connect(_queue_dialog_answer)
	preview_button.pressed.connect(_open_map_preview)
	preview_window.close_requested.connect(_close_map_preview)
	usability = Usability.new()
	view.add_child(usability)
	view.move_child(usability, generation_overlay.get_index())
	usability.attach(self)
	map_view.grab_focus()


func _fit_inline_preview() -> void:
	if preview_inline_active and map_view.world != null:
		map_view.frame_map()


func _open_original_strategic_map() -> void:
	_system("diplomacy")


func _queue_dialog_answer(arguments: Dictionary) -> void:
	dialog_answer = arguments


func _is_generation_action(arguments: Dictionary) -> bool:
	if screen != "RandomScreenClass2" or arguments.get("kind") != "uds":
		return false
	for panel: Dictionary in ui.get("panels", []):
		for document: Dictionary in panel.get("controls", []):
			if document.get("id") != arguments.get("target"):
				continue
			for entry: Dictionary in document.get("uds_controls", []):
				if int(entry.hit) == int(arguments.get("hit", -1)):
					return entry.get("key") == "PHASE" and int(str(entry.get("value", "0"))) >= 3000
	return false


func _accept_generation_progress(progress: Dictionary) -> void:
	if (
		not (generation_action_pending or _preparing_first_turn())
		or not progress.get("active", false)
	):
		return
	generation_overlay.present(progress)


func _preparing_first_turn() -> bool:
	return world == null and screen == "GameLoopScreenClass2" and bool(ui.get("busy", false))


func _finish_generation() -> void:
	generation_action_pending = false
	generation_overlay.hide()


func _channel() -> Bridge:
	var channel := Bridge.new()
	add_child(channel)
	channel.failed.connect(
		func(message):
			if channel == input_bridge and generation_action_pending:
				_finish_generation()
			# Conditional presentation reads can race a controller/timer revision. Their
			# structured handler schedules a fresh snapshot; they are not user errors.
			if channel.get_meta("presentation_failure", false):
				channel.set_meta("presentation_failure", false)
				return
			_error(message)
	)
	channel.command_failed.connect(
		func(command, code, message):
			if usability != null:
				usability.failed(command, code, message)
			# Presentation polls are expected to be rejected while the AI owns the simulation;
			# do not cover the turn playback frame with a repeating busy toast.
			if command == "native_action" and generation_action_pending:
				_finish_generation()
			var presentation: bool = (
				command
				in [
					"get_native_ui",
					"get_dialog",
					"get_snapshot",
					"get_map_preview",
					"get_render_manifest",
					"get_map_counters",
					"get_cinematic_frame",
					"get_native_history",
					"get_live_reports",
					"hover_hex",
					"get_frontend_state",
					"get_unit_guidance",
					"get_management_catalog",
					"get_movement_preview",
					"set_frontend_state",
					"planned_move_step",
					"resize_canvas"
				]
			)
			channel.set_meta(
				"presentation_failure",
				(
					presentation
					and (
						code in ["busy", "not_ready"]
						or (command == "get_map_counters" and code == "stale_context")
					)
				)
			)
			if command == "get_map_counters" and code == "stale_context":
				want_world = true
				want_counters = false
			if command == "get_map_counters" and code in ["busy", "not_ready"]:
				want_counters = true
			if command == "resize_canvas" and code in ["busy", "not_ready"]:
				resize_pending = false
				next_resize_check = Time.get_ticks_msec() + 500
			if code in ["stale_ui", "stale_context", "busy", "not_ready"]:
				next_ui = 0
	)
	return channel


func _authenticated(_info: Dictionary) -> void:
	toast.hide()
	var directory := str(bridge.config.get("asset_dir", ""))
	# Source artwork/fonts are independent of the terrain manifest. The menu has no saved
	# world yet, but its windows still need the installed graphics.
	map_view.terrain_renderer.terrain_mod_dir = terrain_mod_dir
	map_view.terrain_renderer.terrain_icons = terrain_icons
	preview_map.terrain_renderer.terrain_mod_dir = terrain_mod_dir
	preview_map.terrain_renderer.terrain_icons = terrain_icons
	map_view.set_asset_dir(directory)
	hud.set_assets(map_view.assets, directory)
	native_dialog.ui_theme = hud.ui_theme
	if usability != null:
		usability.update_theme(hud.ui_theme)
	if not ui.is_empty():
		hud.set_state(ui, ui.get("panels", []))
	for channel: Node in [
		input_bridge, dialog_bridge, audio_bridge, report_bridge, ui_bridge, frame_bridge
	]:
		channel.connect_bridge(connection_path)
	audio_manager.configure(bridge.config)
	native_dialog.runtime_dir = str(bridge.config.get("runtime_dir", ""))


func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	if input_bridge != null and input_bridge.is_authenticated and input_bridge.pending.is_empty():
		if not actions.is_empty():
			var action: Dictionary = actions.front()
			if usability == null or usability.prepare_action(action):
				actions.pop_front()
				if action.get("command", "native_action") == "native_action":
					if (
						action.get("kind") == "key"
						or (
							action.get("kind") in ["hex", "system"]
							and action.get("_display_screen", "") == ui.get("screen", "")
						)
					):
						action["state_id"] = ui.get("state_id", "")
				action.erase("_display_screen")
				var command: String = action.get("command", "native_action")
				action.erase("command")
				if command == "native_action":
					action["audio_after"] = audio_manager.last_sequence
					action["audio_epoch"] = audio_manager.event_epoch
					if action.get("kind") == "hex" and int(ui.get("order_type", 0)) == 1:
						action["include_move_presentation"] = true
						action["known_counter_assets"] = map_view.assets.known_counter_assets()
						if world != null:
							action["known_snapshot_id"] = world.data.get("snapshot_id", -1)
				if command == "native_action" and _is_generation_action(action):
					generation_action_pending = true
					_accept_generation_progress(
						{"active": true, "title": "Generating planet…", "detail": "Please wait…"}
					)
				input_bridge.request(command, action)
		elif hover_pending:
			hover_pending = false
			var target: Vector2i = hover_wanted
			if target != hover_sent:
				hover_sent = target
				input_bridge.request("hover_hex", {"x": target.x, "y": target.y})
	if (
		session_ready
		and bridge != null
		and not bridge.is_authenticated
		and not bridge.connecting
		and now >= next_connect
	):
		# A launcher host can still be loading its save when the window appears. Retry the
		# loopback connection instead of leaving the frontend on a dead snapshot screen.
		next_connect = now + 1000
		bridge.connect_bridge(connection_path)
	if (
		bridge != null
		and bridge.is_authenticated
		and bridge.pending.is_empty()
		and input_bridge.pending.is_empty()
	):
		var manifest_ready: bool = (
			bool(ui.get("ready", false))
			or ((preview_active or preview_inline_active) and screen == "RandomScreenClass2")
		)
		if want_manifest and manifest_ready:
			want_manifest = false
			bridge.request("get_render_manifest")
		elif want_world and ui.get("ready", false):
			want_world = false
			bridge.request("get_snapshot")
		elif (
			want_counters and world != null and ui.get("ready", false) and not ui.get("busy", false)
		):
			want_counters = false
			bridge.request(
				"get_map_counters",
				{
					"context": world.data.context,
					"graphics_revision": world.data.graphics_revision,
					"raw_rgba": true,
					"known_counter_assets": map_view.assets.known_counter_assets()
				}
			)
		elif (
			(preview_active or preview_inline_active)
			and screen == "RandomScreenClass2"
			and now >= next_preview
		):
			next_preview = now + 1200
			bridge.request("get_map_preview")
		elif now >= next_ui:
			next_ui = now + _ui_interval()
			bridge.request("get_native_ui")
	if (
		dialog_bridge != null
		and dialog_bridge.is_authenticated
		and dialog_bridge.pending.is_empty()
	):
		if not dialog_answer.is_empty():
			dialog_bridge.request("dialog_action", dialog_answer)
			dialog_answer = {}
		elif now >= next_dialog:
			next_dialog = now + 100
			dialog_bridge.request("get_dialog")
	if (
		audio_bridge != null
		and audio_bridge.is_authenticated
		and audio_bridge.pending.is_empty()
		and now >= next_audio
	):
		next_audio = now + 16
		audio_bridge.request(
			"get_audio_events",
			{"after": audio_manager.last_sequence, "epoch": audio_manager.event_epoch}
		)
	if (
		report_bridge != null
		and report_bridge.is_authenticated
		and report_bridge.pending.is_empty()
		and now >= next_report
	):
		next_report = now + 500
		report_bridge.request(
			"get_live_reports", {"after": report_panel.latest, "epoch": report_panel.epoch}
		)
	if (
		ui_bridge != null
		and ui_bridge.is_authenticated
		and ui_bridge.pending.is_empty()
		and now >= next_events
	):
		next_events = now + 250
		ui_bridge.request("get_ui_events", {"after": ui_cursor})
	if (
		frame_bridge != null
		and frame_bridge.is_authenticated
		and frame_bridge.pending.is_empty()
		and now >= next_frame
		and _has_cinematic_screen()
	):
		next_frame = now + (100 if bool(ui.get("busy", false)) else 140)
		frame_bridge.request(
			"get_cinematic_frame", {"last_frame_id": cinematic_frame_id, "raw_rgba": true}
		)
	elif (
		frame_bridge != null
		and frame_bridge.is_authenticated
		and frame_bridge.pending.is_empty()
		and now >= next_frame
		and ui.get("native_history", false)
	):
		next_frame = now + 100
		frame_bridge.request("get_native_history", {"last_frame_id": history_frame_id})
	if world != null and minimap.visible:
		minimap.map.native_view_rect = Rect2(
			-map_view.pan / map_view.zoom, map_view.size / map_view.zoom
		)
		minimap.map.marker_layer.queue_redraw()
	if toast.visible and now >= toast_until:
		toast.visible = false
	if now >= next_resize_check:
		next_resize_check = now + 750
		_maybe_resize()


func _has_cinematic_screen() -> bool:
	return (
		not bool(ui.get("native_history", false))
		and not bool(ui.get("native_cinematic", false))
		and (
			str(ui.get("screen", ""))
			in [
				"DynamicCinematicsScreenClass",
				"CinematicsScreenClass",
				"HistoryScreenClass2",
				"GameLoopScreenClass2"
			]
		)
	)


func _accept_history(data: Dictionary) -> void:
	if not ui.get("native_history", false):
		return
	if data.get("unchanged", false):
		return
	if data.get("world") is Dictionary:
		_accept_world(data.world)
		if data.get("manifest") is Dictionary:
			_response("get_render_manifest", data.manifest)
	if world == null:
		return
	if not map_view.set_history_frame(data):
		return
	history_frame_id = str(data.get("frame_id", ""))
	map_view.visible = true
	hud.visible = true
	cinematic.visible = false
	var camera: Array = data.get("camera", [])
	if camera.size() == 3 and camera != history_camera:
		history_camera = camera.duplicate()
		var source_zoom := 0.25 if int(camera[2]) < 0 else 0.5 if int(camera[2]) == 0 else 1.0
		map_view.zoom = source_zoom * hud.canvas_root.scale.x
		map_view.pan = (
			hud.canvas_root.position
			+ (
				(Vector2(64, 48) - Vector2(float(camera[0]) * 106, float(camera[1]) * 96))
				* map_view.zoom
			)
		)
		map_view._update_camera()


func _accept_cinematic(data: Dictionary) -> void:
	if (
		bool(ui.get("native_cinematic", false))
		or str(data.get("screen", "")) != str(ui.get("screen", ""))
		or data.get("context", "") != ui.get("context", "")
	):
		return
	if bool(data.get("unchanged", false)):
		return
	var frame_image: Image
	var raw_path := str(data.get("rgba_path", ""))
	if (
		raw_path.begins_with("segodot-cache/cinematic-")
		and raw_path.ends_with(".rgba")
		and not raw_path.contains("..")
	):
		var width := int(data.get("width", 0))
		var height := int(data.get("height", 0))
		var bytes := FileAccess.get_file_as_bytes(
			str(bridge.config.get("asset_dir", "")).path_join(raw_path)
		)
		if (
			width < 1
			or height < 1
			or width > 3840
			or height > 2160
			or bytes.size() != width * height * 4
		):
			return
		frame_image = Image.create_from_data(width, height, false, Image.FORMAT_RGBA8, bytes)
	else:
		var png := str(data.get("png", ""))
		if png.is_empty():
			return
		frame_image = Image.new()
		if frame_image.load_png_from_buffer(Marshalls.base64_to_raw(png)) != OK:
			return
	var texture := ImageTexture.create_from_image(frame_image)
	cinematic_frame_id = str(data.get("frame_id", ""))
	cinematic.texture = texture
	cinematic.visible = true
	_layout_cinematic()
	# Progress/history screens have no interactive native panels while the original renderer
	# owns the animation; keep the HUD out of the way. Event/Vidcom screens keep their tabs
	# and Continue control above the composed frame.
	var current_screen := str(ui.get("screen", ""))
	hud.visible = current_screen != "HistoryScreenClass2"
	map_view.visible = false


func _response(command: String, data: Dictionary) -> void:
	if usability != null and usability.accept(command, data):
		return
	match command:
		"get_native_ui":
			_accept_ui(data)
		"native_action":
			if generation_action_pending:
				_finish_generation()
			if data.get("audio_events") is Dictionary:
				audio_manager.accept_events(data.audio_events)
			if data.get("ui") is Dictionary:
				_accept_ui(data.ui)
			if data.get("snapshot") is Dictionary:
				want_world = false
				_accept_world(data.snapshot)
			if data.get("counters") is Dictionary:
				want_counters = false
				_response("get_map_counters", data.counters)
			next_ui = Time.get_ticks_msec() + _ui_interval()
		"resize_canvas":
			resize_pending = false
			next_ui = 0
			next_resize_check = Time.get_ticks_msec() + 500
		"get_snapshot":
			_accept_world(data)
		"get_map_preview":
			_accept_preview(data)
		"get_map_counters":
			if data.has("selected_unit") and int(data.selected_unit) != selected_unit:
				want_counters = true
				return
			var counter_error: String = map_view.accept_counters(data)
			if counter_error.is_empty():
				minimap.accept_counters(data)
				strategic_map.map_view.accept_counters(data)
			else:
				_error(counter_error)
		"get_render_manifest":
			manifest = data
			var directory := str(bridge.config.get("asset_dir", ""))
			var error: String = map_view.accept_manifest(data, directory)
			minimap.accept_manifest(data, directory)
			strategic_map.accept_manifest(data, directory)
			if preview_active:
				preview_map.accept_manifest(data, directory)
			# The art resolver only exists after the manifest; rebuild any panels that were
			# laid out before source images could be resolved.
			hud.set_assets(map_view.assets, directory)
			native_dialog.ui_theme = hud.ui_theme
			if usability != null:
				usability.update_theme(hud.ui_theme)
			if not ui.is_empty():
				hud.set_state(ui, ui.get("panels", []))
			if not error.is_empty():
				_error(error)
		"hover_hex":
			# A newer position may have arrived while this request was in flight.
			hover_pending = hover_wanted != hover_sent
			if world != null and map_view.movement_id.is_empty():
				map_view.set_path(data)
		"select_unit":
			want_world = true
			next_ui = 0
		"load_save":
			world = null
			map_view.visible = false
			map_view.clear_world()
			minimap.set_world(null)
			strategic_map.set_world(null)
			manifest_context = ""
			next_ui = 0


func _ui_interval() -> int:
	if ui.get("battle_animation_active", false):
		return 50
	var page = ui.get("cinematic_page")
	if page is Dictionary and page.get("timer_active", false):
		return clampi(int(page.get("timer_ms", 100)) / 2, 16, 100)
	return (
		140 if ui.get("busy", false) or (order_active and map_view.movement_id.is_empty()) else 800
	)


func _accept_ui(data: Dictionary) -> void:
	if data.get("quit_requested", false):
		get_tree().quit()
		return
	var session := str(data.get("ui_session", ""))
	var serial := int(data.get("ui_serial", -1))
	if not session.is_empty():
		if session == ui_session and serial < ui_serial:
			return
		ui_session = session
		ui_serial = serial
	if not data.get("native_history", false):
		history_frame_id = ""
		history_camera.clear()
		map_view.history_active = false
	var next_screen := str(data.get("screen", ""))
	if next_screen != screen:
		screen = next_screen
		_screen_entered(next_screen)
	ui = data
	if usability != null:
		usability.observe_ui(data)
	preview_button.visible = (
		screen == "RandomScreenClass2" and int(data.get("setup_view_mode", 101)) != 0
	)
	var audio: Dictionary = data.get("audio", {})
	if audio.is_empty():
		audio = {
			"music": bool(data.get("music", false)), "sound": true, "volume": 70, "volume2": 70
		}
	audio_manager.apply_state(audio)
	var panels: Array = data.get("panels", [])
	hud.set_state(data, panels)
	if _preparing_first_turn():
		_accept_generation_progress(
			{"active": true, "title": "Preparing first turn…", "detail": "Please wait…"}
		)
	elif not generation_action_pending:
		generation_overlay.hide()
	_sync_setup_preview(data)
	_layout_cinematic()
	if screen != "HistoryScreenClass2" and not hud.visible:
		hud.visible = true
	if not _has_cinematic_screen():
		cinematic.visible = false
		cinematic_frame_id = ""
		if not hud.visible:
			hud.visible = true
	if _screen_over_map(screen, data):
		map_view.visible = world != null
	elif preview_inline_active:
		map_view.visible = map_view.world != null
	else:
		map_view.visible = false
	var hud_data: Dictionary = data.get("hud", {})
	var layers: Dictionary = hud_data.get("layers", {})
	if not layers.is_empty():
		map_view.set_layers(layers)
		var logistics := int(layers.get("logistics", 0))
		if logistics != last_logistics:
			last_logistics = logistics
			# The overlay values ship with the snapshot, so fetch them after a layer toggle.
			want_world = true
		var operational := bool(layers.get("logistics_range", false))
		if operational != last_operational:
			last_operational = operational
			want_world = true
	if bool(data.get("busy", false)):
		if not busy_active:
			busy_active = true
			_toast("Processing turn…", 100000)
	elif busy_active:
		busy_active = false
		if toast.visible:
			toast.visible = false
	order_active = int(data.get("order_type", 0)) > 0
	map_view.set_movement_field(data.get("movement_field"))
	if not order_active:
		if map_view.path_points.size() > 0:
			map_view.clear_path()
		_clear_hover()
	_layout_hud_insets(panels)
	if (
		data.get("ready", false)
		and not bool(data.get("busy", false))
		and str(data.get("graphics_revision", "")) != last_snapshot_revision
	):
		want_world = true
	selected_unit = int(data.get("hud", {}).get("selected_unit", -1))
	var selected_hex: Array = hud_data.get("selected_hex", [])
	if selected_hex.size() == 2:
		var coord := Vector2i(int(selected_hex[0]), int(selected_hex[1]))
		if map_view.selected != coord:
			if layers.get("logistics_range", false):
				want_world = true
			map_view.selected = coord
			map_view.marker_layer.queue_redraw()
	if map_view.selected_unit != selected_unit:
		if data.get("ready", false) and not data.get("busy", false):
			want_counters = true
		if layers.get("logistics_range", false):
			want_world = true
		map_view.selected_unit = selected_unit
		map_view._redraw_counters()
	if not data.get("native", false):
		_error("Restart the engine with the native interface enabled.")
	if usability != null and usability.hud_hidden:
		hud.hide()


func _layout_cinematic() -> void:
	# A composed fallback frame must use the same letterboxed transform as the
	# semantic HUD. Stretching it across the window while panels scale uniformly
	# made Vidcom art and its native controls drift apart on non-16:9 windows.
	if cinematic == null or hud == null or hud.canvas_root == null:
		return
	cinematic.position = hud.canvas_root.position
	cinematic.scale = hud.canvas_root.scale
	cinematic.size = hud.canvas_root.size


func _sync_setup_preview(data: Dictionary) -> void:
	# RANDOM is the original tab's close control. Show the read-only map page only
	# after that explicit action, with the top RANDOM tab available to reopen setup.
	var inline: bool = screen == "RandomScreenClass2" and int(data.get("setup_view_mode", 101)) == 0
	if inline == preview_inline_active:
		return
	preview_inline_active = inline
	map_view.clear_world()
	map_view.visible = false
	inline_shroud.hide()
	if inline:
		map_view.gameplay_input = false
		next_preview = 0


func _toggle_map_preview() -> void:
	if preview_active:
		_close_map_preview()
	else:
		_open_map_preview()


func _open_map_preview() -> void:
	if screen != "RandomScreenClass2":
		return
	preview_active = true
	next_preview = 0
	preview_window.popup_centered_ratio(0.8)


func _close_map_preview() -> void:
	preview_active = false
	preview_window.close_preview()


func _accept_preview(data: Dictionary) -> void:
	# A response queued before closing the preview or leaving setup must stay hidden.
	if not (preview_active or preview_inline_active) or screen != "RandomScreenClass2":
		return
	if not bool(data.get("available", false)):
		return
	var next := World.new()
	var error: String = next.load_snapshot(data)
	if not error.is_empty():
		_error(error)
		return
	var targets: Array[Control] = []
	if preview_active:
		targets.append(preview_map)
	if preview_inline_active:
		targets.append(map_view)
	for target: Control in targets:
		var first: bool = target.world == null or target.world.data.map != data.get("map", {})
		target.set_world(next)
		if data.get("layers") is Dictionary:
			target.set_layers(data.layers)
		target.visible = true
		if first:
			want_manifest = true
			var camera: Array = data.get("camera", [])
			if target == map_view and camera.size() == 3:
				# The inline RANDOM map is the original map viewport. MINI and the
				# explicit preview window remain fitted whole-planet overviews.
				target.zoom = (
					(0.25 if int(camera[2]) < 0 else 0.5 if int(camera[2]) == 0 else 1.0)
					* hud.canvas_root.scale.x
				)
				target.pan = (
					hud.canvas_root.position
					+ (
						(Vector2(64, 48) - Vector2(float(camera[0]) * 106, float(camera[1]) * 96))
						* target.zoom
					)
				)
				target._update_camera()
			else:
				target.frame_map()
	preview_shroud.visible = preview_active and bool(data.get("shrouded", false))
	inline_shroud.visible = preview_inline_active and bool(data.get("shrouded", false))


func _screen_over_map(current: String, data: Dictionary) -> bool:
	if bool(data.get("native_history", false)):
		return true
	return current in ["PlayScreenClass", "PlayScreenClass2"]


func _screen_entered(next_screen: String) -> void:
	if usability != null and next_screen not in ["PlayScreenClass", "PlayScreenClass2"]:
		usability.hide_windows()
	cinematic.hide()
	cinematic.texture = null
	cinematic_frame_id = ""
	_close_map_preview()
	preview_inline_active = false
	inline_shroud.hide()
	if next_screen in ["FirstScreenClass2", "MainEditScreenClass", "RandomScreenClass2"]:
		_clear_world_display()
	if next_screen not in ["PlayScreenClass", "PlayScreenClass2", "HistoryScreenClass2"]:
		strategic_map.hide()
	next_resize_check = 0


func _clear_world_display() -> void:
	world = null
	preview_active = false
	want_counters = false
	last_snapshot_revision = ""
	manifest_context = ""
	if map_view != null:
		map_view.clear_world()
		map_view.visible = false
		map_view.gameplay_input = true
	if minimap != null:
		minimap.set_world(null)
	if strategic_map != null:
		strategic_map.set_world(null)


func _layout_hud_insets(panels: Array) -> void:
	var right := 201.0
	var bottom := 320.0
	for panel: Dictionary in panels:
		var name := str(panel.get("name", ""))
		var pos: Array = panel.get("position", [0, 0])
		var size: Array = panel.get("size", [0, 0])
		if name == "RightSideBar":
			var canvas_width := float(ui.get("canvas", [1920])[0])
			right = maxf(24.0, canvas_width - float(pos[0]) + 12.0)
		elif name in ["PlayExtraWindowClass2", "UdsOrderWindowClass"]:
			var canvas_height := float(ui.get("canvas", [0, 1080])[1])
			bottom = maxf(bottom, canvas_height - float(pos[1]) + 8.0)
	right *= hud.canvas_root.scale.x
	bottom *= hud.canvas_root.scale.y
	if (
		minimap != null
		and (
			not is_equal_approx(minimap.inset_right, right)
			or not is_equal_approx(minimap.inset_bottom, bottom)
		)
	):
		minimap.inset_right = right
		minimap.inset_bottom = bottom
		minimap.layout()


func _accept_world(data: Dictionary) -> void:
	if bool(data.get("preview", false)):
		return
	# Input and presentation run concurrently. A snapshot queued before an order
	# must not overwrite the newer selection or moved formation in its action UI.
	if (
		not ui.is_empty()
		and ui.get("ready", false)
		and (
			data.get("context", "") != ui.get("context", "")
			or data.get("graphics_revision", "") != ui.get("graphics_revision", "")
		)
	):
		want_world = false
		next_ui = 0
		return
	var next := World.new()
	var started := Time.get_ticks_usec()
	var error: String = (
		next.load_delta(data, world)
		if data.get("type") == "world_delta"
		else next.load_snapshot(data)
	)
	if not error.is_empty():
		if data.get("type") == "world_delta":
			want_world = true
		else:
			_error(error)
		return
	world_timings = {"load_us": Time.get_ticks_usec() - started}
	var first: bool = (
		world == null
		or (
			str(world.data.context).get_slice(":", 0)
			!= str(data.get("context", "")).get_slice(":", 0)
		)
		or world.data.map != data.get("map", {})
	)
	var refresh_counters: bool = (
		first
		or str(data.get("graphics_revision", "")) != last_snapshot_revision
		or map_view.assets.counters.is_empty()
	)
	world = next
	if usability != null:
		usability.world_changed()
	last_snapshot_revision = str(data.get("graphics_revision", ""))
	map_view.gameplay_input = true
	map_view.visible = ui.is_empty() or _screen_over_map(screen, ui)
	started = Time.get_ticks_usec()
	map_view.set_world(world)
	world_timings.main_us = Time.get_ticks_usec() - started
	if not ui.is_empty():
		map_view.selected_unit = int(ui.get("hud", {}).get("selected_unit", -1))
	want_counters = refresh_counters
	started = Time.get_ticks_usec()
	minimap.set_world(world)
	world_timings.minimap_us = Time.get_ticks_usec() - started
	started = Time.get_ticks_usec()
	strategic_map.set_world(world)
	world_timings.strategic_us = Time.get_ticks_usec() - started
	if manifest_context != str(data.get("context", "")):
		manifest_context = str(data.get("context", ""))
		want_manifest = bridge != null and bridge.is_authenticated
	elif not manifest.is_empty():
		map_view.assets.configure_units(world)
		strategic_map.map_view.assets.configure_units(world)
	if first:
		var camera: Array = data.get("camera", [])
		if camera.size() == 3:
			map_view.zoom = 0.25 if int(camera[2]) < 0 else 0.5 if int(camera[2]) == 0 else 1.0
			map_view.pan = (
				(Vector2(64, 48) - Vector2(float(camera[0]) * 106.0, float(camera[1]) * 96.0))
				* map_view.zoom
			)
			map_view._update_camera()
		selected_unit = int(data.get("selected_unit", -1))
		for coord: Vector2i in world.units:
			for unit: Dictionary in world.units[coord]:
				if int(unit.index) == selected_unit:
					selected = coord
					if camera.size() != 3:
						map_view.zoom = 0.8
						map_view.center_on(coord)


func _hex_clicked(coord: Vector2i, button: int) -> void:
	selected = coord
	_clear_hover()
	map_view.set_movement_field(null)
	_action({"kind": "hex", "x": coord.x, "y": coord.y, "button": button})


func _map_hovered(coord: Vector2i) -> void:
	if ui.get("native_history", false):
		return
	if int(ui.get("order_type", 0)) <= 0:
		return
	if coord == hover_wanted:
		return
	hover_wanted = coord
	if map_view.preview_movement(coord):
		hover_pending = false
		return
	hover_pending = true


func _clear_hover() -> void:
	hover_wanted = Vector2i(-1, -1)
	map_view.clear_path()
	if hover_sent == Vector2i(-1, -1):
		return
	hover_pending = true
	if map_view != null:
		map_view.set_hover(Vector2i(-1, -1))


func _maybe_resize() -> void:
	var now := Time.get_ticks_msec()
	if resize_pending:
		if now < resize_deadline:
			return
		resize_pending = false
	if bridge == null or not bridge.is_authenticated:
		return
	if ui.get("busy", false) or int(ui.get("order_type", 0)) > 0:
		return
	if (
		screen != "FirstScreenClass2"
		and not (ui.get("ready", false) and screen in ["PlayScreenClass", "PlayScreenClass2"])
	):
		return
	var canvas: Array = ui.get("canvas", [])
	if canvas.size() != 2:
		return
	var target := Vector2i(
		clampi(roundi(size.x / ui_scale), 1280, 3840), clampi(roundi(size.y / ui_scale), 768, 2160)
	)
	if absi(target.x - int(canvas[0])) < 3 and absi(target.y - int(canvas[1])) < 3:
		return
	resize_pending = true
	resize_deadline = Time.get_ticks_msec() + 4000
	var operation := {
		"command": "resize_canvas",
		"width": target.x,
		"height": target.y,
		"operation_id": Crypto.new().generate_random_bytes(16).hex_encode(),
		"context": ui.get("context", "")
	}
	actions.append(operation)


func _action(arguments: Dictionary) -> void:
	if generation_action_pending:
		return
	if arguments.get("command", "") == "frontend_setting":
		_frontend_setting(arguments)
		return
	# The minimap is a local camera overlay. The S.MAP button uses the original strategic
	# controller and all its filters; F4 remains the freely zoomable camera overview.
	if arguments.get("kind") == "click":
		var label := str(arguments.get("label", "")).to_upper()
		if label == "MINIMAP":
			if screen == "RandomScreenClass2":
				_toggle_map_preview()
			else:
				minimap.visible = not minimap.visible
			return
	if not ui.get("writable", false):
		_error("Wait for the current operation to finish.")
		return
	if actions.size() >= 64:
		_error("Waiting for the engine to process input…")
		return
	if usability != null:
		usability.manual_action(arguments)
	arguments["operation_id"] = Crypto.new().generate_random_bytes(16).hex_encode()
	arguments["context"] = ui.get("context", "")
	arguments["_display_screen"] = ui.get("screen", "")
	if not arguments.has("state_id"):
		arguments["state_id"] = ui.get("state_id", "")
	actions.append(arguments)
	if arguments.get("command", "native_action") == "resize_canvas":
		resize_pending = true


func _key(code: int) -> void:
	_action({"kind": "key", "key": code, "pressed": true})
	_action({"kind": "key", "key": code, "pressed": false})


func _system(system: String) -> void:
	_action({"kind": "system", "system": system})


func _load_settings() -> void:
	var config: Variant = (
		JSON.parse_string(FileAccess.get_file_as_string(connection_path))
		if FileAccess.file_exists(connection_path)
		else {}
	)
	var path: String = (
		str(
			config.get(
				"settings_path", OS.get_environment("HOME").path_join(".segodot/settings.toml")
			)
		)
		if config is Dictionary
		else OS.get_environment("HOME").path_join(".segodot/settings.toml")
	)
	settings.load_file(path)
	wasd_pan = bool(settings.get_value("ui", "wasd_pan", false))
	ui_scale = clampf(float(settings.get_value("ui", "scale", 1.0)), 0.75, 2.0)
	terrain_icons = bool(settings.get_value("ui", "terrain_icons", false))
	terrain_mod_dir = _expand_home(
		str(
			settings.get_value(
				"paths", "terrain_mod_dir", OS.get_environment("HOME").path_join(".segodot/terrain")
			)
		)
	)


func _expand_home(path: String) -> String:
	return OS.get_environment("HOME") + path.substr(1) if path.begins_with("~/") else path


func _frontend_values() -> Dictionary:
	var result := {"scale": ui_scale, "terrain_icons": terrain_icons, "wasd_pan": wasd_pan}
	result["usability"] = UsabilityOptions.load_options(settings)
	for key: String in ["game_dir", "save_dir", "terrain_mod_dir"]:
		result[key] = settings.get_value("paths", key, "")
	return result


func _save_settings() -> void:
	settings.set_value("ui", "wasd_pan", wasd_pan)
	settings.set_value("ui", "scale", ui_scale)
	settings.set_value("ui", "terrain_icons", terrain_icons)
	if settings.save_file() != OK:
		_error("Could not save " + settings.path)


func _frontend_setting(arguments: Dictionary) -> void:
	if arguments.has("event"):
		_apply_ui_event(str(arguments.event))
		return
	var key := str(arguments.get("key", ""))
	if key.begins_with("shortcuts."):
		settings.set_value("shortcuts", key.trim_prefix("shortcuts."), str(arguments.value))
		if settings.save_file() != OK:
			_error("Could not save " + settings.path)
		return
	if key.begins_with("usability."):
		settings.set_value("usability", key.trim_prefix("usability."), arguments.value)
		if settings.save_file() != OK:
			_error("Could not save " + settings.path)
		usability.settings_changed()
		hud.frontend_values = _frontend_values()
		return
	match key:
		"scale":
			ui_scale = clampf(float(arguments.value), 0.75, 2.0)
			usability.update_scale(ui_scale)
			hud.ui_scale = ui_scale
			hud._fit()
			next_resize_check = 0
		"terrain_icons":
			terrain_icons = bool(arguments.value)
			_reload_terrain_mod()
		"wasd_pan":
			_apply_ui_event("wasd_pan")
		"game_dir", "save_dir", "terrain_mod_dir":
			settings.set_value("paths", key, str(arguments.value))
			if key == "terrain_mod_dir":
				terrain_mod_dir = _expand_home(str(arguments.value))
				_reload_terrain_mod()
			_toast("Path saved for the next launch.", 4000)
	_save_settings()
	hud.frontend_values = _frontend_values()
	# Keep the active slider alive during dragging; refresh the pane after the next UI change.


func _reload_terrain_mod() -> void:
	if map_view == null:
		return
	map_view.terrain_renderer.terrain_mod_dir = terrain_mod_dir
	map_view.terrain_renderer.terrain_icons = terrain_icons
	if not manifest.is_empty() and world != null:
		map_view.accept_manifest(manifest, bridge.config.get("asset_dir", ""))


func _apply_ui_event(action: String) -> void:
	if action.begins_with("usability."):
		usability.perform(action.trim_prefix("usability."))
		return
	match action:
		"quit_desktop":
			get_tree().quit()
		"wasd_pan":
			wasd_pan = not wasd_pan
			map_view.wasd_panning = wasd_pan
			map_view.navigation_keys.clear()
			_save_settings()
			_toast(
				(
					"WASD map panning "
					+ ("on · Attack moved to X" if wasd_pan else "off · Attack restored to A")
				),
				5000
			)
		"load_save":
			_load_save()
		"reflow":
			_maybe_resize()
		"fullscreen":
			DisplayServer.window_set_mode(
				(
					DisplayServer.WINDOW_MODE_WINDOWED
					if DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
					else DisplayServer.WINDOW_MODE_FULLSCREEN
				)
			)
		"native_map":
			_key(27)
		"strategic_map":
			if strategic_map.visible:
				strategic_map.hide()
			else:
				strategic_map.open()
		"minimap":
			if screen == "RandomScreenClass2":
				_toggle_map_preview()
			else:
				minimap.visible = not minimap.visible
		"battle_reports":
			report_panel.popup_centered()
		"music":
			_action({"command": "set_audio", "music": not bool(ui.get("music", false))})
		"refresh":
			want_world = true
			next_ui = 0
		"reconnect":
			ui_cursor = 0
			bridge.connect_bridge(connection_path)
		"snapshot":
			if world == null:
				return
			var picker := FileDialog.new()
			picker.access = FileDialog.ACCESS_FILESYSTEM
			picker.file_mode = FileDialog.FILE_MODE_SAVE_FILE
			picker.add_filter("*.json", "World snapshot")
			picker.file_selected.connect(
				func(path):
					var file := FileAccess.open(path, FileAccess.WRITE)
					if file != null:
						file.store_string(JSON.stringify(world.data, "  "))
					picker.queue_free()
			)
			picker.canceled.connect(picker.queue_free)
			add_child(picker)
			picker.popup_centered_ratio(0.7)


func _unhandled_input(event: InputEvent) -> void:
	if not event is InputEventKey or event.echo:
		return
	if generation_overlay.visible:
		get_viewport().set_input_as_handled()
		return
	if usability != null and usability.handle_key(event):
		get_viewport().set_input_as_handled()
		return
	if event.pressed and event.keycode == KEY_ESCAPE and preview_active:
		_close_map_preview()
		get_viewport().set_input_as_handled()
		return
	if event.pressed and event.keycode == KEY_F4 and not event.ctrl_pressed:
		if strategic_map.visible:
			strategic_map.hide()
		else:
			strategic_map.open()
		get_viewport().set_input_as_handled()
		return
	if event.pressed and event.keycode == KEY_ESCAPE and strategic_map.visible:
		strategic_map.hide()
		get_viewport().set_input_as_handled()
		return
	if event.pressed and event.keycode == KEY_F8:
		if screen == "RandomScreenClass2":
			_toggle_map_preview()
		else:
			minimap.visible = not minimap.visible
		get_viewport().set_input_as_handled()
		return
	if event.pressed and event.ctrl_pressed and event.keycode == KEY_M:
		if screen == "RandomScreenClass2":
			_toggle_map_preview()
		else:
			minimap.visible = not minimap.visible
		get_viewport().set_input_as_handled()
		return
	if event.pressed and event.ctrl_pressed and event.keycode == KEY_S:
		_action({"kind": "save"})
		get_viewport().set_input_as_handled()
		return
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit or is_instance_valid(native_dialog.window):
		return
	if (
		wasd_pan
		and not event.shift_pressed
		and not (usability != null and usability.options.get("shortcut_remapping", true))
		and event.keycode in [KEY_W, KEY_A, KEY_S, KEY_D]
	):
		if event.pressed:
			map_view.navigation_keys[event.keycode] = true
		else:
			map_view.navigation_keys.erase(event.keycode)
		get_viewport().set_input_as_handled()
		return
	if wasd_pan and event.keycode == KEY_X:
		# Attack was on A; it moves to X while WASD pans the map.
		_action({"kind": "key", "key": 65, "pressed": event.pressed})
		get_viewport().set_input_as_handled()
		return
	var keys := {
		KEY_ESCAPE: 27,
		KEY_ENTER: 13,
		KEY_KP_ENTER: 13,
		KEY_TAB: 9,
		KEY_SHIFT: 16,
		KEY_CTRL: 17,
		KEY_ALT: 18,
		KEY_DELETE: 46,
		KEY_BACKSPACE: 8,
		KEY_PAGEUP: 33,
		KEY_PAGEDOWN: 34,
		KEY_HOME: 36,
		KEY_END: 35,
		KEY_EQUAL: 187,
		KEY_PLUS: 187,
		KEY_MINUS: 189,
		KEY_UNDERSCORE: 189,
		KEY_COMMA: 188,
		KEY_PERIOD: 190,
		KEY_SLASH: 191,
		KEY_BACKSLASH: 220,
		KEY_BRACKETLEFT: 219,
		KEY_BRACKETRIGHT: 221,
		KEY_APOSTROPHE: 222,
		KEY_SEMICOLON: 186,
		KEY_QUOTELEFT: 192,
		KEY_KP_ADD: 107,
		KEY_KP_SUBTRACT: 109,
		KEY_KP_MULTIPLY: 106,
		KEY_KP_DIVIDE: 111,
		KEY_KP_PERIOD: 110
	}
	var code: int = keys.get(event.keycode, int(event.keycode))
	if event.keycode >= KEY_KP_0 and event.keycode <= KEY_KP_9:
		code = 96 + int(event.keycode - KEY_KP_0)
	if event.keycode >= KEY_F1 and event.keycode <= KEY_F12:
		code = 112 + int(event.keycode - KEY_F1)
	if code < 8 or code > 255:
		return
	if event.pressed:
		held_keys[code] = true
	else:
		held_keys.erase(code)
	var action := {"kind": "key", "key": code, "pressed": event.pressed}
	if event.pressed and event.unicode >= 32:
		action["text"] = char(event.unicode)
	_action(action)
	get_viewport().set_input_as_handled()


func _release_keys() -> void:
	map_view.navigation_keys.clear()
	if usability != null:
		usability.held_shortcuts.clear()
	for code: int in held_keys:
		_action({"kind": "key", "key": code, "pressed": false})
	held_keys.clear()


func _load_save() -> void:
	var picker := FileDialog.new()
	picker.access = FileDialog.ACCESS_FILESYSTEM
	picker.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	picker.add_filter("*.se1", "Shadow Empire saves")
	if bridge != null and bridge.config.has("save_dir"):
		picker.current_dir = str(bridge.config.save_dir)
	picker.file_selected.connect(
		func(path):
			var arguments := {
				"command": "load_save",
				"save_path": path,
				"operation_id": Crypto.new().generate_random_bytes(16).hex_encode()
			}
			actions.append(arguments)
			picker.queue_free()
	)
	picker.canceled.connect(picker.queue_free)
	add_child(picker)
	picker.popup_centered_ratio(0.8)


func _error(message: String) -> void:
	push_warning(message)
	_toast(message, 6000)


func _toast(message: String, duration := 3500) -> void:
	toast.text = message
	toast.visible = true
	toast_until = Time.get_ticks_msec() + duration

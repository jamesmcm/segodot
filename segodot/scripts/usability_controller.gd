extends Control
## Optional frontend services. Engine commands remain on NativeMain's ordered
## input channel; this service never modifies the game snapshot or simulation.

const Options = preload("res://scripts/usability_settings.gd")
const Plans = preload("res://scripts/planned_orders.gd")
const Shortcuts = preload("res://scripts/shortcuts.gd")
const ShortcutEditor = preload("res://scripts/shortcut_editor.gd")
const Capture = preload("res://scripts/map_capture.gd")
const Help = preload("res://scripts/context_help.gd")
const Management = preload("res://scripts/management_browser.gd")
const Guidance = preload("res://scripts/movement_guidance.gd")
const NativeTheme = preload("res://scripts/native_theme.gd")
const InformationWindow = preload("res://scenes/ui/usability_window.tscn")
const DIRECTIONS := [
	"North", "North-east", "South-east", "South", "South-west", "North-west", "Hex centre"
]

var app: Control
var options: Dictionary = {}
var plans := Plans.new()
var windows: Dictionary = {}
var popup: PopupMenu
var popup_actions: Array[Dictionary] = []
var context_hex := Vector2i(-1, -1)
var next_poll := 0
var next_refresh := 0
var view_dirty := true
var force_run := false
var state_revision := 0
var storing_revision := -1
var tracker_list: ItemList
var tracker_search: LineEdit
var tracker_filter: OptionButton
var tracker_detail: RichTextLabel
var tracker_selection := ""
var palette_search: LineEdit
var palette_list: ItemList
var palette_actions: Array[Dictionary] = []
var history: Array[Dictionary] = []
var history_index := -1
var hud_hidden := false
var held_shortcuts: Dictionary = {}
var capture_service := Capture.new()
var help := Help.new()
var guidance := Guidance.new()
var management := Management.new()
var inspector_key := ""
var inspector_data: Dictionary = {}
var storage_error_seen := ""
var welcome_hint_shown := false


func attach(controller: Control) -> void:
	app = controller
	add_child(capture_service)
	add_child(help)
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	options = Options.load_options(app.settings)
	management.attach(app, self)
	add_child(management)
	guidance.attach(app, self)
	add_child(guidance)
	help.configure(app, options)
	help.ui_scale = app.ui_scale
	plans.changed.connect(_plans_changed)
	popup = PopupMenu.new()
	add_child(popup)
	popup.id_pressed.connect(_context_action)
	app.map_view.map_gesture.connect(_map_gesture)
	app.map_view.shortcut_handler = handle_key
	app.map_view.edge_scrolling = bool(options.get("edge_scrolling", false))
	app.map_view.navigation_shortcuts_enabled = not bool(options.get("shortcut_remapping", true))
	app.map_view.edge_scroll_speed = float(options.get("edge_scroll_speed", 650))
	app.map_view.context_menu_input = bool(options.get("context_menus", true))
	app.map_view.planner_input = bool(
		options.get("multi_turn_movement", false) or options.get("queued_strategic_movement", false)
	)


func observe_ui(data: Dictionary) -> void:
	app.map_view.context_menu_input = (
		bool(options.get("context_menus", true)) and int(data.get("order_type", 0)) == 0
	)
	if data.has("frontend_storage_error"):
		var error := str(data.frontend_storage_error)
		if error != storage_error_seen:
			storage_error_seen = error
			plans.storage_error = error
			if not error.is_empty():
				app._toast(error, 9000)
	if not data.get("ready", false):
		return
	if not welcome_hint_shown and options.get("command_palette", true):
		welcome_hint_shown = true
		if not app.toast.visible:
			app._toast("SEGodot · Press Ctrl+K for search & tools, or open PREFS → SEGODOT", 6000)
	var old := plans.epoch
	plans.observe(str(data.get("context", "")), int(data.get("hud", {}).get("player", -1)))
	if old != plans.epoch:
		help.close_all()
		for window: Window in windows.values():
			window.queue_free()
		windows.clear()
		tracker_list = null
		palette_list = null
		history.clear()
		history_index = -1
		force_run = false
		storing_revision = -1
		held_shortcuts.clear()
		inspector_key = ""
		inspector_data.clear()

	if int(data.get("order_type", 0)) != 0:
		var selected := int(data.get("hud", {}).get("selected_unit", -1))
		for unit: Dictionary in Plans.unit_index(app.world).values() if app.world != null else []:
			var key := str(unit.get("unit_key", ""))
			if int(unit.index) == selected and plans.orders.has(key):
				if plans.orders[key].status in ["active", "waiting"]:
					plans.control(key, "pause", current_round())
					_prune_planned_input()
	management.invalidate()
	view_dirty = true


func world_changed() -> void:
	help.refresh_context()
	view_dirty = true


func _ready_map() -> bool:
	return (
		app != null
		and app.world != null
		and app.ui.get("ready", false)
		and not app.ui.get("busy", false)
		and app.screen in ["PlayScreenClass", "PlayScreenClass2"]
		and app.world.data.get("context", "") == app.ui.get("context", "")
	)


func _idle_map() -> bool:
	if not _ready_map() or int(app.ui.get("order_type", 0)) != 0 or app.generation_overlay.visible:
		return false
	if is_instance_valid(app.native_dialog.window):
		return false
	for panel: Dictionary in app.ui.get("panels", []):
		if (
			panel.get("name")
			in [
				"TabManagementWindowClass2",
				"TabPrefsWindowClass2",
				"TabCardsWindowClass2",
				"TabSMapWindowClass2"
			]
		):
			return false
	return true


func _process(_delta: float) -> void:
	if not _ready_map():
		return
	var now := Time.get_ticks_msec()
	if view_dirty and now >= next_refresh:
		next_refresh = now + 300
		view_dirty = false
		_refresh_tracker()
		_refresh_inspector()
		_refresh_notifications()
		_update_route_overlay()
	if app.input_bridge == null or not app.input_bridge.is_authenticated:
		return
	if now < next_poll or not app.actions.is_empty() or not app.input_bridge.pending.is_empty():
		return
	next_poll = now + 150
	if not plans.loaded:
		if not plans.state_pending:
			plans.state_pending = true
			_send({"command": "get_frontend_state"})
		return
	if plans.dirty and storing_revision < 0:
		flush_state()
		return
	if not _idle_map() or not app.ui.get("writable", false) or app.want_world:
		return
	var request := plans.next_request(
		app.world, options, bool(options.get("auto_execute_plans", true)) or force_run
	)
	if not request.is_empty():
		_send(request)
	else:
		force_run = false


func _send(request: Dictionary, first := false) -> void:
	request["operation_id"] = Crypto.new().generate_random_bytes(16).hex_encode()
	request["context"] = app.ui.get("context", "")
	if first:
		app.actions.push_front(request)
	else:
		app.actions.append(request)


func flush_state() -> void:
	if storing_revision >= 0:
		return
	var request := plans.state_request()
	if request.is_empty():
		if (
			not plans.storage_error.is_empty()
			and (not app.toast.visible or app.toast.text != plans.storage_error)
		):
			app._toast(plans.storage_error, 9000)
		return
	storing_revision = state_revision
	_send(request, true)


func prepare_action(request: Dictionary) -> bool:
	# Check at dispatch, after any earlier state acknowledgement. A Save/End Turn
	# already queued while an older metadata write was in flight must see edits
	# made since that write. Metadata requests themselves always pass the barrier.
	if request.get("command", "native_action") not in ["native_action", "ui_input", "open_system"]:
		return true
	if not plans.loaded or not plans.dirty:
		return true
	flush_state()
	return storing_revision < 0


func accept(command: String, data: Dictionary) -> bool:
	if command == "get_management_catalog":
		management.accept(data)
		return true
	if command == "get_unit_guidance":
		guidance.accept(data)
		return true
	if command == "get_hex_details":
		if data.get("context") == app.ui.get("context") and data.get("hex") is Dictionary:
			var hex: Dictionary = data.hex
			if Vector2i(int(hex.x), int(hex.y)) == context_hex:
				inspector_data = data
				view_dirty = true
		return true
	if command == "get_frontend_state":
		if (
			app.world == null
			or str(data.get("context", "")) != str(app.ui.get("context", ""))
			or str(data.get("campaign", "")) != str(app.world.data.get("campaign_id", ""))
		):
			plans.state_pending = false
			return true
		plans.accept_state(data)
		plans.settings_changed(options)
		if not plans.storage_error.is_empty():
			app._toast(plans.storage_error, 9000)
		view_dirty = true
		return true
	if command == "set_frontend_state":
		if str(data.get("scope", "")) == plans.scope and storing_revision == state_revision:
			plans.dirty = false
		storing_revision = -1
		return true
	if command in ["get_movement_preview", "planned_move_step"]:
		if str(data.get("context", "")) != str(app.ui.get("context", "")):
			plans.failed("stale_context", "The active turn changed during the planned order.")
			return true
		plans.accept(command, data, int(app.ui.get("hud", {}).get("round", 0)))
		if data.get("ui") is Dictionary:
			app._accept_ui(data.ui)
		if command == "planned_move_step" and data.get("status") in ["moved", "arrived"]:
			app.want_world = true
			app.want_counters = true
		return true
	return false


func failed(command: String, code: String, message: String) -> void:
	if command == "get_management_catalog":
		management.failed(message)
	if command == "get_unit_guidance":
		guidance.failed()
	if command == "get_frontend_state":
		plans.state_pending = false
	elif command == "set_frontend_state":
		storing_revision = -1
		if code == "stale_context":
			plans.loaded = false
	elif command in ["get_movement_preview", "planned_move_step"]:
		plans.failed(code, message)


func manual_action(arguments: Dictionary) -> void:
	if arguments.get("_planned", false):
		return
	var key := str(selected_unit().get("unit_key", ""))
	var label := str(arguments.get("label", "")).to_lower()
	var manual_move: bool = (
		arguments.get("command") == "move_unit"
		or (arguments.get("kind") == "hex" and int(app.ui.get("order_type", 0)) in [1, 18, 48, 49])
		or (
			arguments.get("kind") == "key"
			and arguments.get("pressed", false)
			and int(arguments.get("key", -1)) in [77, 83]
		)
		or (
			arguments.get("kind") == "click"
			and ["normal move", "strategic move", "group move", "move mode", "attack"].any(
				func(term): return term in label
			)
		)
	)
	if manual_move and plans.orders.has(key):
		plans.control(key, "pause", current_round())
		_prune_planned_input()
	# Saving and ending a turn must see the current in-memory frontend state.
	flush_state()


func selected_unit() -> Dictionary:
	if app.world == null:
		return {}
	for unit: Dictionary in Plans.unit_index(app.world).values():
		if int(unit.index) == app.selected_unit:
			return unit
	return {}


func current_round() -> int:
	return int(app.world.data.round) if app.world != null else 0


func settings_changed() -> void:
	options = Options.load_options(app.settings)
	help.configure(app, options)
	plans.settings_changed(options)
	management.refresh()
	app.map_view.edge_scrolling = bool(options.get("edge_scrolling", false))
	app.map_view.navigation_shortcuts_enabled = not bool(options.get("shortcut_remapping", true))
	app.map_view.edge_scroll_speed = float(options.get("edge_scroll_speed", 650))
	app.map_view.context_menu_input = (
		bool(options.get("context_menus", true)) and int(app.ui.get("order_type", 0)) == 0
	)
	app.map_view.planner_input = bool(
		options.get("multi_turn_movement", false) or options.get("queued_strategic_movement", false)
	)
	_prune_planned_input()
	view_dirty = true


func _plans_changed() -> void:
	state_revision += 1
	view_dirty = true


func _map_gesture(coord: Vector2i, button: int, modifiers: int) -> void:
	if not _ready_map():
		return
	if button == MOUSE_BUTTON_RIGHT and modifiers & KEY_MASK_SHIFT:
		var mode := "strategic" if modifiers & KEY_MASK_CTRL else "normal"
		create_plan(coord, mode, true)
	elif button == MOUSE_BUTTON_RIGHT:
		context_hex = coord
		_open_context()


func create_plan(coord: Vector2i, mode: String, append: bool) -> void:
	var enabled := bool(
		options.get(
			"queued_strategic_movement" if mode == "strategic" else "multi_turn_movement", false
		)
	)
	if not enabled:
		app._toast("Enable this movement feature in PREFS → SEGODOT first.")
		return
	var unit := selected_unit()
	if unit.is_empty():
		app._toast("Select a formation before planning movement.")
		return
	if int(app.ui.get("order_type", 0)) != 0:
		app._key(27)
	var error := plans.create(unit, coord, mode, append, current_round())
	app._toast(
		(
			error
			if not error.is_empty()
			else "Waypoint added. Open Orders & formations to pause, resume or cancel."
		),
		4500
	)
	if error.is_empty():
		tracker_selection = str(unit.unit_key)
		open_tracker()


func _open_context() -> void:
	popup.clear()
	popup_actions.clear()
	var unit := selected_unit()
	var has_unit := not unit.is_empty()
	_add_context("Move here now", {"action": "move"}, has_unit, "Select a formation first.")
	_add_context(
		"Strategic move here now", {"action": "strategic"}, has_unit, "Select a formation first."
	)
	_add_context(
		"Plan normal route / replace route",
		{"action": "plan", "mode": "normal", "append": false},
		has_unit and options.get("multi_turn_movement", false),
		"Enable multi-turn movement and select a formation."
	)
	_add_context(
		"Append normal waypoint",
		{"action": "plan", "mode": "normal", "append": true},
		has_unit and options.get("multi_turn_movement", false),
		"Enable multi-turn movement and select a formation."
	)
	_add_context(
		"Queue strategic deployment",
		{"action": "plan", "mode": "strategic", "append": false},
		has_unit and options.get("queued_strategic_movement", false),
		"Enable queued strategic movement and select a formation."
	)
	for label: String in ["Build road", "Construct asset"]:
		var target := original_control(
			(
				["build road", "construct road", "road construction"]
				if label == "Build road"
				else ["construct asset", "build asset"]
			)
		)
		_add_context(
			label,
			{"action": "original", "target": target},
			not target.is_empty(),
			"The original engine does not currently offer this action."
		)
	popup.add_separator()
	_add_context("Inspect / pin this hex", {"action": "inspect"}, true)
	_add_context(
		"Centre selected formation", {"action": "centre"}, has_unit, "Select a formation first."
	)
	_add_context(
		"Pause selected route",
		{"action": "pause"},
		plans.orders.has(str(unit.get("unit_key", ""))),
		"This formation has no planned route."
	)
	popup.position = get_tree().root.position + Vector2i(get_global_mouse_position())
	popup.popup()


func _add_context(label: String, action: Dictionary, enabled: bool, reason := "") -> void:
	var id := popup_actions.size()
	popup_actions.append(action)
	popup.add_item(label, id)
	var index := popup.item_count - 1
	popup.set_item_disabled(index, not enabled)
	popup.set_item_tooltip(index, reason if not enabled else "")


func _context_action(id: int) -> void:
	if id < 0 or id >= popup_actions.size():
		return
	var action: Dictionary = popup_actions[id]
	match action.action:
		"plan":
			create_plan(context_hex, str(action.mode), bool(action.append))
		"inspect":
			inspect_hex(context_hex)
		"centre":
			centre_selected()
		"pause":
			control_selected("pause")
		"original":
			app._action({"kind": "hex", "x": context_hex.x, "y": context_hex.y, "button": 1})
			app._action({"kind": "click", "target": action.target})
		"move", "strategic":
			var unit := selected_unit()
			if unit.is_empty():
				return
			if action.action == "move":
				var args := Plans.unit_arguments(
					app.world, unit, [context_hex.x, context_hex.y], "normal"
				)
				args["command"] = "move_unit"
				args.erase("mode")
				app._action(args)
			else:
				app._key(83)
				app._action(
					{
						"kind": "hex",
						"x": context_hex.x,
						"y": context_hex.y,
						"button": 2 if app.ui.get("order_target_button", 1) == 2 else 1
					}
				)


func original_control(terms: Array) -> String:
	for panel: Dictionary in app.ui.get("panels", []):
		for control: Dictionary in panel.get("controls", []):
			var text := (
				(str(control.get("label", "")) + " " + str(control.get("description", "")))
				. to_lower()
			)
			if control.get("enabled", true) and terms.any(func(term): return str(term) in text):
				return str(control.get("id", ""))
	return ""


func _window(id: String, title: String, scene: PackedScene = InformationWindow) -> Window:
	if windows.has(id) and is_instance_valid(windows[id]):
		return windows[id]
	var window := scene.instantiate()
	window.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	window.content_scale_factor = app.ui_scale
	if app.hud != null and app.hud.ui_theme != null:
		window.theme = app.hud.ui_theme
	else:
		window.theme = NativeTheme.build("")
	window.panel_id = id
	window.title = title
	add_child(window)
	window.layout_changed.connect(_remember_layout)
	window.window_input.connect(_information_window_key.bind(window))
	windows[id] = window
	return window


func _information_window_key(event: InputEvent, window: Window) -> void:
	if not event is InputEventKey or event.echo:
		return
	if not event.pressed and held_shortcuts.has(event.keycode):
		if handle_key(event):
			window.set_input_as_handled()
		return
	if window.panel_id == "shortcuts" and window.content.get_child_count() > 0:
		if is_instance_valid(window.content.get_child(0).capture_field):
			return
	if event.pressed and event.keycode == KEY_ESCAPE:
		if not help.close_deepest():
			window.hide()
		window.set_input_as_handled()
		return
	var action := Shortcuts.resolve(
		event, app.settings, bool(options.get("modern_shortcuts", false)), app.wasd_pan
	)
	if (
		not action.is_empty()
		and not action.begins_with("engine_")
		and not action.begins_with("pan_")
	):
		if handle_key(event):
			window.set_input_as_handled()


func _show(window: Window) -> void:
	window.popup_centered()
	if options.get("persistent_panels", true):
		window.restore(plans.extra_state.get("panels", {}).get(window.panel_id, []))


func _remember_layout(id: String, rect: Rect2i) -> void:
	if not plans.loaded or not options.get("persistent_panels", true):
		return
	if not plans.extra_state.has("panels"):
		plans.extra_state.panels = {}
	var value := [rect.position.x, rect.position.y, rect.size.x, rect.size.y]
	if plans.extra_state.panels.get(id, []) == value:
		return
	plans.extra_state.panels[id] = value
	plans.mark_dirty()


func _label(parent: Node, text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(label)
	return label


func _button(parent: Node, text: String, callback: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.pressed.connect(callback)
	parent.add_child(button)
	return button


func open_tracker() -> void:
	if not options.get("unit_tracker", true):
		app._toast("Enable the unit tracker in SEGodot settings.")
		return
	var window := _window("units", "Orders & formations")
	if tracker_list == null:
		tracker_search = LineEdit.new()
		tracker_search.placeholder_text = "Search formations or route status…"
		window.content.add_child(tracker_search)
		tracker_search.text_changed.connect(func(_text): _refresh_tracker())
		tracker_filter = OptionButton.new()
		for text: String in [
			"All formations",
			"Needs attention",
			"Planned routes",
			"Low fuel / supply",
			"Ignored / hold",
			"Low ammunition",
			"Reduced HQ command power",
			"Guard mode"
		]:
			tracker_filter.add_item(text)
		window.content.add_child(tracker_filter)
		tracker_filter.item_selected.connect(func(_index): _refresh_tracker())
		tracker_list = ItemList.new()
		tracker_list.custom_minimum_size.y = 250
		window.content.add_child(tracker_list)
		tracker_list.item_selected.connect(_tracker_selected)
		tracker_list.item_activated.connect(func(_index): _go_to_tracker())
		tracker_detail = RichTextLabel.new()
		tracker_detail.fit_content = true
		tracker_detail.selection_enabled = true
		help.bind(tracker_detail)
		window.content.add_child(tracker_detail)
		var row := HFlowContainer.new()
		window.content.add_child(row)
		_button(row, "Go to", _go_to_tracker)
		for action: String in ["pause", "resume", "cancel", "remove_waypoint"]:
			_button(row, action.capitalize().replace("_", " "), func(): control_selected(action))
		_button(row, "Run enabled plans now", func(): force_run = true)
		_button(row, "Clear completed plans", _clear_completed)
		_button(
			row,
			"Pause all plans",
			func():
				plans.pause_all()
				_prune_planned_input()
		)
		var flags := HFlowContainer.new()
		window.content.add_child(flags)
		for flag: String in ["attention", "ignore", "hold", "notify_supply", "clear"]:
			_button(flags, flag.capitalize().replace("_", " "), func(): _flag_selected(flag))
		_label(
			window.content,
			(
				"Shift+right-click adds normal waypoints. "
				+ "Ctrl+Shift+right-click queues strategic deployment. "
				+ "Pause/cancel stops after any engine step already in flight. "
				+ "Plans are saved with your next game save."
			)
		)
	_refresh_tracker()
	_show(window)


func _refresh_tracker() -> void:
	if tracker_list == null or app.world == null:
		return
	tracker_list.clear()
	var units := _tracked_units()
	for key: String in units:
		var unit: Dictionary = units[key]
		var order: Dictionary = plans.orders.get(key, {})
		var flag := str(plans.extra_state.get("unit_flags", {}).get(key, ""))
		var parts: Array[String] = [str(unit.name), "%s AP" % _measured(unit.get("ap", "?"))]
		var status := str(order.get("status", ""))
		if not status.is_empty():
			parts.append(status)
		if not flag.is_empty():
			parts.append(flag)
		var text := " · ".join(parts)
		if (
			not tracker_search.text.is_empty()
			and not tracker_search.text.to_lower() in text.to_lower()
		):
			continue
		var filter := tracker_filter.selected
		if (
			filter == 1
			and not (
				flag == "attention"
				or (int(unit.get("ap", 0)) > 0 and flag not in ["ignore", "hold"])
				or order.get("status") == "paused"
			)
		):
			continue
		if filter == 2 and order.is_empty():
			continue
		if filter == 3 and not _low_supply(unit):
			continue
		if filter == 4 and flag not in ["ignore", "hold"]:
			continue
		if (
			filter == 5
			and not (
				int(unit.get("ammo_capacity", 0)) > 0
				and (
					int(unit.get("ammo", 0)) * 100
					< int(unit.ammo_capacity) * int(options.get("low_supply_threshold", 50))
				)
			)
		):
			continue
		if filter == 6 and (unit.get("hq_power") == null or int(unit.hq_power) >= 100):
			continue
		if filter == 7 and not unit.get("guard", false):
			continue
		var index := tracker_list.add_item(text)
		tracker_list.set_item_metadata(index, key)
		if key == tracker_selection:
			tracker_list.select(index)
	_refresh_tracker_detail()


func _tracker_selected(index: int) -> void:
	tracker_selection = str(tracker_list.get_item_metadata(index))
	_refresh_tracker_detail()


func _refresh_tracker_detail() -> void:
	if tracker_detail == null:
		return
	var order: Dictionary = plans.orders.get(tracker_selection, {})
	var unit: Dictionary = (
		Plans.unit_index(app.world).get(tracker_selection, {}) if app.world != null else {}
	)
	var text := _escape(str(unit.get("name", order.get("name", "Select a formation."))))
	tracker_detail.set_meta("unit_key", tracker_selection)
	if not unit.is_empty():
		var pattern := (
			"\n[url=readiness]Readiness[/url]: %s · [url=morale]Morale[/url]: %s"
			+ " · [url=supply]Fuel received/requested[/url]: %s/%s · Supply: %s/%s"
		)
		text += (
			pattern
			% [
				_measured(unit.get("readiness", "?")),
				_measured(unit.get("morale", "?")),
				_measured(unit.get("fuel_received", "?")),
				_measured(unit.get("fuel_requested", "?")),
				_measured(unit.get("supply_received", "?")),
				_measured(unit.get("supply_requested", "?"))
			]
		)
	if not unit.is_empty():
		text += (
			"\nAmmunition: %s/%s · HQ command power: %s%% · Guard: %s"
			% [
				_measured(unit.get("ammo", "?")),
				_measured(unit.get("ammo_capacity", "?")),
				_measured(unit.get("hq_power", "?")),
				"On" if unit.get("guard", false) else "Off"
			]
		)
	if not order.is_empty():
		text += (
			"\n%s · %s\n%s\nWaypoints: %s"
			% [
				str(order.mode).capitalize(),
				str(order.status),
				_escape(str(order.get("reason", ""))),
				_waypoint_text(order.waypoints)
			]
		)
		if int(order.get("cost", -1)) >= 0:
			var cost := int(order.cost)
			var pattern := (
				"\nNext waypoint: %d AP. Estimate: ≥%d turns at 100 AP/turn; "
				+ "supply, weather and engine rules may change it."
			)
			text += (pattern % [cost, maxi(1, ceili((cost - int(unit.get("ap", 0))) / 100.0) + 1)])
		if int(order.get("required_capacity", -1)) >= 0:
			text += (
				"\nEngine strategic capacity: %d available / %d required."
				% [int(order.get("available_capacity", -1)), int(order.required_capacity)]
			)
	if not plans.storage_error.is_empty():
		text += "\n" + plans.storage_error
	tracker_detail.text = text


func _tracked_units() -> Dictionary:
	var result := Plans.unit_index(app.world) if app.world != null else {}
	for key: String in plans.orders:
		if not result.has(key):
			result[key] = {
				"unit_key": key,
				"name": str(plans.orders[key].get("name", "Formation")) + " (no longer deployed)"
			}
	return result


func _clear_completed() -> void:
	for key: String in plans.orders.keys():
		if plans.orders[key].status == "completed":
			plans.orders.erase(key)
	plans.mark_dirty()


func control_selected(action: String) -> void:
	var key := (
		tracker_selection
		if plans.orders.has(tracker_selection)
		else str(selected_unit().get("unit_key", ""))
	)
	if action in ["resume", "retry"] and app.world != null:
		var unit: Dictionary = Plans.unit_index(app.world).get(key, {})
		if not unit.is_empty() and plans.orders.has(key):
			plans.orders[key].expected = [int(unit.x), int(unit.y)]
	plans.control(key, action, current_round())
	if action in ["pause", "cancel"]:
		_prune_planned_input()


func _prune_planned_input() -> void:
	var removed := false
	for request: Dictionary in app.actions:
		if request.get("_planned", false):
			removed = true
	app.actions = app.actions.filter(func(request): return not request.get("_planned", false))
	if removed:
		plans.pending = ""
		plans.pending_key = ""


func _flag_selected(flag: String) -> void:
	if tracker_selection.is_empty():
		return
	if not plans.extra_state.has("unit_flags"):
		plans.extra_state.unit_flags = {}
	if flag == "clear":
		plans.extra_state.unit_flags.erase(tracker_selection)
	else:
		plans.extra_state.unit_flags[tracker_selection] = flag
	if flag == "hold":
		plans.control(tracker_selection, "pause", current_round())
	plans.mark_dirty()


func _go_to_tracker() -> void:
	if app.world == null:
		return
	var unit: Dictionary = Plans.unit_index(app.world).get(tracker_selection, {})
	if not unit.is_empty():
		_select_formation(unit)


func _select_formation(unit: Dictionary, record := true) -> void:
	app._action(
		{
			"command": "select_unit",
			"unit": int(unit.index),
			"origin_x": int(unit.x),
			"origin_y": int(unit.y),
			"map": int(app.world.data.map.index)
		}
	)
	app.map_view.center_on(Vector2i(int(unit.x), int(unit.y)))
	if record:
		_remember_navigation({"unit_key": str(unit.unit_key)})


func centre_selected() -> void:
	var unit := selected_unit()
	if not unit.is_empty():
		app.map_view.center_on(Vector2i(int(unit.x), int(unit.y)))


func _update_route_overlay() -> void:
	app.map_view.planned_routes = plans.orders.values()
	app.map_view.marker_layer.queue_redraw()


func open_palette() -> void:
	if not options.get("command_palette", true):
		return
	var window := _window("palette", "Search SEGodot · Ctrl+K")
	if palette_list == null:
		palette_search = LineEdit.new()
		palette_search.placeholder_text = "Type to search commands, formations, leaders, zones…"
		window.content.add_child(palette_search)
		palette_search.text_changed.connect(func(_text): _refresh_palette())
		palette_search.text_submitted.connect(func(_text): _activate_selected_palette())
		palette_search.gui_input.connect(_palette_search_input)
		palette_list = ItemList.new()
		palette_list.custom_minimum_size.y = 360
		palette_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
		window.content.add_child(palette_list)
		palette_list.item_activated.connect(_activate_palette)
		_button(window.content, "Open selected", _activate_selected_palette)
	management.request()
	_refresh_palette()
	_show(window)
	palette_search.grab_focus()


func _palette_search_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or palette_list == null:
		return
	if palette_list.item_count == 0:
		return
	if event.keycode in [KEY_DOWN, KEY_UP]:
		var current := (
			palette_list.get_selected_items()[0]
			if not palette_list.get_selected_items().is_empty()
			else 0
		)
		var step := 1 if event.keycode == KEY_DOWN else -1
		var next := clampi(current + step, 0, palette_list.item_count - 1)
		palette_list.select(next)
		palette_list.ensure_current_is_visible()
		palette_search.accept_event()


func _activate_selected_palette() -> void:
	if palette_list == null or palette_list.item_count == 0:
		return
	var index := (
		palette_list.get_selected_items()[0]
		if not palette_list.get_selected_items().is_empty()
		else 0
	)
	_activate_palette(index)


func _commands() -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	for kind: String in Management.CATEGORIES:
		if management.enabled(kind):
			entries.append(
				{
					"label": "Browse " + str(Management.CATEGORIES[kind][0]),
					"action": "browse_" + kind
				}
			)
	(
		entries
		. append_array(
			[
				{"label": "Orders & formations", "action": "units"},
				{"label": "Logistics inspector", "action": "logistics"},
				{"label": "Notifications / end-turn checklist", "action": "notifications"},
				{"label": "Keyboard shortcuts", "action": "shortcuts"},
				{"label": "Centre selected formation", "action": "centre"},
				{"label": "Pause all planned orders", "action": "pause_all"},
				{"label": "Run enabled planned orders now", "action": "run_plans"},
				{"label": "Toggle HUD", "action": "toggle_hud"},
				{"label": "Save viewport screenshot", "action": "screenshot"},
				{"label": "Save whole-map screenshot", "action": "map_screenshot"},
				{"label": "Preferences", "action": "preferences"},
				{"label": "Battle reports", "action": "battle_reports"},
				{"label": "Research", "system": "research"},
				{"label": "Leaders", "system": "leaders"},
				{"label": "Original model / blueprint management", "action": "management"},
				{"label": "Stratagems", "system": "espionage"},
				{"label": "Strategic map filters", "system": "diplomacy"},
			]
		)
	)
	return entries


func _command_shortcut(action: String) -> String:
	if not Shortcuts.LOCAL.has(action):
		return ""
	var entry := {"key": action, "binding": Shortcuts.LOCAL[action][1]}
	var current: Array = Shortcuts.bindings(entry, app.settings)
	var chord := str(current[0]) if not current.is_empty() else ""
	return "  [%s]" % chord if not chord.is_empty() else ""


func _refresh_palette() -> void:
	if palette_list == null:
		return
	palette_list.clear()
	palette_actions.clear()
	var entries := _commands()
	entries.append_array(management.palette_entries())
	if app.world != null:
		for unit: Dictionary in Plans.unit_index(app.world).values():
			entries.append({"label": "Formation · " + str(unit.name), "unit": unit})
		for coord: Vector2i in app.world.hexes:
			var hex: Dictionary = app.world.hexes[coord]
			if hex.get("visibility") == "unknown":
				continue
			var name := str(hex.get("location", hex.get("name", "")))
			if not name.is_empty():
				entries.append(
					{"label": "Place · %s (%d,%d)" % [name, coord.x, coord.y], "hex": coord}
				)
	var query := palette_search.text.to_lower()
	for entry: Dictionary in entries:
		var label := str(entry.label) + _command_shortcut(str(entry.get("action", "")))
		if query.is_empty() or query in label.to_lower():
			palette_actions.append(entry)
			palette_list.add_item(label)
	if palette_list.item_count > 0:
		palette_list.select(0)


func _activate_palette(index: int) -> void:
	if index < 0 or index >= palette_actions.size():
		return
	var entry: Dictionary = palette_actions[index]
	windows.palette.hide()
	if entry.has("entity_kind"):
		management.open(str(entry.entity_kind), int(entry.entity_id))
	elif entry.has("unit"):
		_select_formation(entry.unit)
	elif entry.has("hex"):
		inspect_hex(entry.hex)
	elif entry.has("system"):
		app._system(str(entry.system))
	else:
		perform(str(entry.action))


func perform(action: String) -> void:
	if action.begins_with("browse_"):
		management.open(action.trim_prefix("browse_"))
		return
	match action:
		"units":
			open_tracker()
		"palette":
			open_palette()
		"centre":
			centre_selected()
		"pause_all":
			plans.pause_all()
			_prune_planned_input()
		"run_plans":
			force_run = true
		"logistics":
			open_inspector()
		"notifications":
			open_notifications()
		"preferences":
			app._key(112)
		"shortcuts":
			open_shortcuts()
		"battle_reports":
			app._apply_ui_event("battle_reports")
		"management":
			app._key(78)
		"toggle_hud":
			if options.get("screenshot_tools", true):
				hud_hidden = not hud_hidden
				app.hud.visible = not hud_hidden
		"screenshot", "map_screenshot":
			capture(action == "map_screenshot")


func handle_key(event: InputEventKey) -> bool:
	if event.pressed and event.keycode == KEY_ESCAPE and help.close_deepest():
		return true
	if (
		event.pressed
		and not event.echo
		and plans.loaded
		and options.get("shortcut_remapping", true)
		and (
			Shortcuts.resolve(
				event, app.settings, bool(options.get("modern_shortcuts", false)), app.wasd_pan
			)
			== "pause_all"
		)
	):
		perform("pause_all")
		return true
	if not _ready_map() or is_instance_valid(app.native_dialog.window):
		return false
	if not event.pressed and held_shortcuts.has(event.keycode):
		var released := str(held_shortcuts[event.keycode])
		held_shortcuts.erase(event.keycode)
		if released.begins_with("pan_"):
			app.map_view.navigation_keys.erase(_pan_key(released))
		return true
	if not event.pressed or event.echo:
		return false
	if not options.get("shortcut_remapping", true):
		if event.ctrl_pressed and event.keycode == KEY_K and options.get("command_palette", true):
			open_palette()
			return true
		return false
	var action := Shortcuts.resolve(
		event, app.settings, bool(options.get("modern_shortcuts", false)), app.wasd_pan
	)
	if action.is_empty():
		# Consume replaced/unbound defaults before NativeMain's legacy handlers,
		# including function keys and modifier chords. Unlisted engine chords pass.
		return Shortcuts.is_default_binding(
			event, bool(options.get("modern_shortcuts", false)), app.wasd_pan
		)
	held_shortcuts[event.keycode] = action
	if action.begins_with("pan_"):
		app.map_view.navigation_keys[_pan_key(action)] = true
	elif action.begins_with("engine_"):
		var modifiers := {16: event.shift_pressed, 17: event.ctrl_pressed, 18: event.alt_pressed}
		# Chord modifiers select a binding, rather than accidentally changing the
		# original command into a group order. Restore physically held modifiers.
		if event.shift_pressed or event.ctrl_pressed or event.alt_pressed:
			app._release_keys()
		app._key(int(action.trim_prefix("engine_")))
		held_shortcuts[event.keycode] = action
		for code: int in modifiers:
			if modifiers[code]:
				app.held_keys[code] = true
				app._action({"kind": "key", "key": code, "pressed": true})
	elif action == "history_back":
		navigate_history(-1)
	elif action == "history_forward":
		navigate_history(1)
	elif action == "strategic_map":
		app._apply_ui_event("strategic_map")
	elif action == "minimap":
		app._apply_ui_event("minimap")
	elif action == "save":
		app._action({"kind": "save"})
	else:
		perform(action)
	return true


func _pan_key(action: String) -> int:
	return (
		{"pan_left": KEY_LEFT, "pan_right": KEY_RIGHT, "pan_up": KEY_UP, "pan_down": KEY_DOWN}
		. get(action, 0)
	)


func _low_supply(unit: Dictionary, watch := false) -> bool:
	var threshold := 100.0 if watch else float(options.get("low_supply_threshold", 50))
	for kind: String in ["fuel", "supply"]:
		var requested := float(unit.get(kind + "_requested", 0))
		if requested > 0 and float(unit.get(kind + "_received", 0)) * 100 / requested < threshold:
			return true
	return false


func _remember_navigation(target: Dictionary) -> void:
	if not options.get("navigation_history", true):
		return
	if history_index >= 0 and history[history_index] == target:
		return
	history.resize(history_index + 1)
	history.append(target)
	if history.size() > 64:
		history.pop_front()
	history_index = history.size() - 1


func navigate_history(direction: int) -> void:
	if history.is_empty() or not options.get("navigation_history", true):
		return
	history_index = clampi(history_index + direction, 0, history.size() - 1)
	var target: Dictionary = history[history_index]
	if target.has("unit_key") and app.world != null:
		var unit: Dictionary = Plans.unit_index(app.world).get(target.unit_key, {})
		if not unit.is_empty():
			_select_formation(unit, false)
	elif target.has("entity_kind"):
		management.open(str(target.entity_kind), int(target.entity_id), false)
	elif target.has("hex"):
		inspect_hex(Vector2i(target.hex[0], target.hex[1]), false)


func inspect_hex(coord: Vector2i, record := true) -> void:
	context_hex = coord
	app.map_view.center_on(coord)
	open_inspector()
	if record:
		_remember_navigation({"hex": [coord.x, coord.y]})


func open_inspector() -> void:
	if not options.get("logistics_inspector", true):
		return
	if context_hex.x < 0 or context_hex.y < 0:
		context_hex = app.map_view.selected
	var window := _window("inspector", "Pinned hex / logistics inspector")
	if window.content.get_child_count() == 0:
		var controls := HFlowContainer.new()
		window.content.add_child(controls)
		_button(controls, "Back", func(): navigate_history(-1))
		_button(controls, "Forward", func(): navigate_history(1))
		_button(
			controls,
			"Use selected hex",
			func():
				context_hex = app.map_view.selected
				_refresh_inspector()
		)
		var details := RichTextLabel.new()
		details.name = "Details"
		details.fit_content = true
		details.selection_enabled = true
		help.bind(details)
		window.content.add_child(details)
	_refresh_inspector()
	_show(window)


func _refresh_inspector() -> void:
	if not windows.has("inspector") or app.world == null:
		return
	var details: RichTextLabel = windows.inspector.content.get_node("Details")
	var hex: Dictionary = app.world.hexes.get(context_hex, {})
	if hex.is_empty() or hex.get("visibility") == "unknown":
		details.text = "Select a known hex. Hidden information is unavailable."
		return
	var next_key := (
		"%s:%s:%s"
		% [
			app.world.data.get("graphics_revision", ""),
			app.world.data.get("context", ""),
			context_hex
		]
	)
	if inspector_key != next_key and windows.inspector.visible and _ready_map():
		inspector_key = next_key
		inspector_data.clear()
		if app.input_bridge != null and app.input_bridge.is_authenticated:
			_send(
				{
					"command": "get_hex_details",
					"map": int(app.world.data.map.index),
					"x": context_hex.x,
					"y": context_hex.y
				}
			)
	var hex_name := _escape(str(hex.get("location", hex.get("name", "")))).strip_edges()
	var heading := "Hex (%d,%d)" % [context_hex.x, context_hex.y]
	if not hex_name.is_empty():
		heading += " · " + hex_name
	var lines: Array[String] = [
		heading,
		"Terrain: " + _escape(app.world.terrain_name(hex)),
		"Visibility: " + str(hex.visibility)
	]
	var measurements: Variant = inspector_data.get("logistics")
	if measurements is Dictionary:
		lines.append(
			"[b]Original logistics points[/b]\nConnection: Current / Used / Initial / Preview"
		)
		for row: Dictionary in measurements.get("connections", []):
			var direction := int(row.direction)
			lines.append(
				(
					"%s: %s / %s / %s / %s"
					% [
						DIRECTIONS[clampi(direction, 0, 6)],
						_measured(row.current),
						_measured(row.used),
						_measured(row.initial),
						_measured(row.preview)
					]
				)
			)
		if not measurements.get("preview_available", false):
			lines.append("Enable the original Preview layer to calculate its forecast.")
	if hex.has("logistics_overlay"):
		var overlay: Variant = hex.logistics_overlay
		if overlay is Dictionary:
			lines.append("[url=logistics]Original active logistics layer[/url]")
			for route: Dictionary in overlay.get("routes", []):
				var direction := int(route.get("direction", 6))
				var name := str(DIRECTIONS[clampi(direction, 0, 6)])
				lines.append(
					(
						"%s: %d points · %d initial capacity"
						% [name, int(route.get("points", 0)), int(route.get("capacity", 0))]
					)
				)
	elif not measurements is Dictionary:
		lines.append("Enable an original logistics layer to inspect its measured data here.")
	lines.append(
		(
			"[url=current]Current[/url] is remaining capacity; [url=used]Used[/url] is consumed "
			+ "capacity; [url=initial]Initial[/url] is the start-of-turn network. "
			+ "Compare these before attributing a shortage to stock or transport. "
			+ "[url=preview]Preview[/url] is the engine's forecast."
		)
	)
	for unit: Dictionary in app.world.units.get(context_hex, []):
		var pattern := (
			"%s\n[url=supply]Fuel[/url]: %s received / %s requested\n"
			+ "Supply: %s received / %s requested\n"
			+ "[url=readiness]Readiness[/url]: %s · [url=morale]Morale[/url]: %s"
		)
		lines.append(
			(
				pattern
				% [
					_escape(str(unit.name)),
					_measured(unit.get("fuel_received", "unavailable")),
					_measured(unit.get("fuel_requested", "unavailable")),
					_measured(unit.get("supply_received", "unavailable")),
					_measured(unit.get("supply_requested", "unavailable")),
					_measured(unit.get("readiness", "unavailable")),
					_measured(unit.get("morale", "unavailable"))
				]
			)
		)
	lines.append(
		(
			"Supply figures are original engine values. "
			+ "A specific bottleneck cause cannot be inferred from these figures alone."
		)
	)
	details.text = "\n\n".join(lines)


func open_notifications() -> void:
	if not options.get("notifications", true):
		return
	var window := _window("notifications", "Notifications / end-turn checklist")
	_refresh_notifications()
	_show(window)


func _refresh_notifications() -> void:
	if not windows.has("notifications") or app.world == null:
		return
	var content: VBoxContainer = windows.notifications.content
	for child: Node in content.get_children():
		content.remove_child(child)
		child.queue_free()
	_label(
		content,
		(
			"Advisory only. Remaining AP never prevent ending your turn. "
			+ "Dismissals last for this save branch; snoozes expire next round."
		)
	)
	var notices: Dictionary = plans.extra_state.get("notifications", {})
	for unit: Dictionary in Plans.unit_index(app.world).values():
		var key := str(unit.unit_key)
		var order: Dictionary = plans.orders.get(key, {})
		var reason := ""
		var watched: bool = plans.extra_state.get("unit_flags", {}).get(key, "") == "notify_supply"
		if _low_supply(unit, watched):
			reason = "Fuel or supply received below your configured threshold."
		elif int(unit.get("readiness", 100)) < int(options.get("low_readiness_threshold", 50)):
			reason = "Readiness below your configured threshold."
		elif order.get("status") == "paused":
			reason = "Planned route paused: " + str(order.get("reason", ""))
		if (
			reason.is_empty()
			or str(notices.get(key, "")) == "dismiss"
			or int(notices.get(key, -1)) == current_round()
		):
			continue
		_label(content, str(unit.name) + " · " + reason)
		var row := HFlowContainer.new()
		content.add_child(row)
		_button(row, "Go to", func(): _select_formation(unit))
		_button(row, "Dismiss", func(): _notice_action(key, "dismiss"))
		_button(row, "Snooze this round", func(): _notice_action(key, current_round()))


func _notice_action(key: String, value: Variant) -> void:
	if not plans.extra_state.has("notifications"):
		plans.extra_state.notifications = {}
	plans.extra_state.notifications[key] = value
	plans.mark_dirty()


func open_shortcuts() -> void:
	var window := _window("shortcuts", "Keyboard shortcuts and presets")
	if window.content.get_child_count() == 0:
		var editor := ShortcutEditor.new()
		window.content.add_child(editor)
		editor.configure(app.settings, bool(options.get("modern_shortcuts", false)), app.wasd_pan)
		editor.binding_changed.connect(
			func(key, binding): app._frontend_setting({"key": "shortcuts." + key, "value": binding})
		)
		editor.preset_changed.connect(
			func(modern):
				app._frontend_setting({"key": "usability.modern_shortcuts", "value": modern})
		)
	else:
		window.content.get_child(0).sync(bool(options.get("modern_shortcuts", false)), app.wasd_pan)
	_show(window)


func hide_windows() -> void:
	guidance.clear()
	help.close_all()
	hud_hidden = false
	app.hud.show()
	for window: Window in windows.values():
		window.hide()
	popup.hide()
	held_shortcuts.clear()


func update_scale(value: float) -> void:
	for window: Window in windows.values():
		window.content_scale_factor = value
	help.ui_scale = value
	for entry: Dictionary in help.stack:
		entry.window.content_scale_factor = value


func update_theme(theme_value: Theme) -> void:
	if theme_value == null:
		return
	for window: Window in windows.values():
		if is_instance_valid(window):
			window.theme = theme_value
	for entry: Dictionary in help.stack:
		if is_instance_valid(entry.window):
			entry.window.theme = theme_value


func _escape(value: String) -> String:
	return value.replace("[", "[lb]")


func _measured(value: Variant) -> String:
	if value == null:
		return "unavailable"
	if value is float and is_finite(value) and value == floorf(value):
		return str(int(value))
	return str(value)


func _waypoint_text(points: Array) -> String:
	var names: Array[String] = []
	for point: Array in points:
		names.append("(%d, %d)" % [int(point[0]), int(point[1])])
	return " → ".join(names)


func capture(whole_map: bool) -> void:
	if options.get("screenshot_tools", true) and _ready_map():
		capture_service.choose_path(app, whole_map)

extends SceneTree
## Explicit live write test. Use only an isolated, disposable engine session.
## Example arguments: --exercise-writes --connection /test/connection.json
## --unit 152 --waypoint1 31,39 --waypoint2 31,38 --strategic 2,23

const NativeApp = preload("res://scripts/native_main.gd")
var app: Control
var args: Dictionary = {}
var original_settings := ""
var settings_path := ""


func _initialize() -> void:
	var words := OS.get_cmdline_user_args()
	if not words.has("--exercise-writes"):
		print("Live frontend exercise requires --exercise-writes and a disposable connection.")
		quit(2)
		return
	for index in range(words.size() - 1):
		if words[index].begins_with("--"):
			args[words[index].trim_prefix("--")] = words[index + 1]
	for required: String in ["connection", "unit", "waypoint1", "waypoint2", "strategic"]:
		if not args.has(required):
			push_error("Missing --" + required)
			quit(2)
			return
	call_deferred("run")


func wait_until(predicate: Callable, description: String, seconds := 60) -> bool:
	var deadline := Time.get_ticks_msec() + seconds * 1000
	while Time.get_ticks_msec() < deadline:
		if predicate.call():
			return true
		await process_frame
	push_error("Timed out: " + description)
	finish(1)
	return false


func unit() -> Dictionary:
	if app.world != null:
		for formation: Dictionary in app.usability.plans.unit_index(app.world).values():
			if int(formation.index) == int(args.unit):
				return formation
	return {}


func coord(key: String) -> Vector2i:
	var parts: PackedStringArray = str(args[key]).split(",")
	return Vector2i(int(parts[0]), int(parts[1]))


func at(target: Vector2i) -> bool:
	var formation := unit()
	return not formation.is_empty() and Vector2i(int(formation.x), int(formation.y)) == target


func run() -> void:
	app = NativeApp.new()
	root.add_child(app)
	app.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if not await wait_until(
		func(): return app.usability.plans.loaded and not unit().is_empty(),
		"frontend authentication, snapshot and sidecar load"
	):
		return
	settings_path = app.settings.path
	original_settings = FileAccess.get_file_as_string(settings_path)
	var initial := Vector2i(int(unit().x), int(unit().y))
	var identity := str(unit().unit_key)
	app._key(27)
	app._action(
		{
			"command": "select_unit",
			"unit": int(args.unit),
			"map": 0,
			"origin_x": initial.x,
			"origin_y": initial.y
		}
	)
	if not await wait_until(func(): return app.selected_unit == int(args.unit), "select formation"):
		return
	app._frontend_setting({"key": "usability.multi_turn_movement", "value": true})
	app._frontend_setting({"key": "usability.queued_strategic_movement", "value": true})
	app._frontend_setting({"key": "usability.auto_execute_plans", "value": false})
	app.usability.create_plan(coord("waypoint1"), "normal", false)
	app.usability.create_plan(coord("waypoint2"), "normal", true)
	if not await wait_until(
		func(): return not app.usability.plans.orders[identity].get("preview_needed", true),
		"notify-only original route preview"
	):
		return
	if not at(initial):
		push_error("Notify-only plan moved a formation")
		finish(1)
		return
	print("Notify-only engine preview PASS")
	app._frontend_setting({"key": "usability.auto_execute_plans", "value": true})
	if not await wait_until(func(): return not at(initial), "first normal planned step"):
		return
	app.usability.tracker_selection = identity
	app.usability.control_selected("pause")
	if not await wait_until(
		func(): return app.usability.plans.pending.is_empty(), "in-flight pause"
	):
		return
	if app.usability.plans.orders[identity].status != "paused":
		push_error("Pause was lost on engine completion")
		finish(1)
		return
	print("Live frontend interruption PASS")
	app.usability.control_selected("resume")
	if not await wait_until(
		func(): return app.usability.plans.orders[identity].status == "completed",
		"ordered waypoint completion"
	):
		return
	if not at(coord("waypoint2")):
		push_error("Route completed at the wrong destination")
		finish(1)
		return
	print("Live frontend waypoint execution PASS")
	var before := unit().duplicate(true)
	app.usability.create_plan(coord("strategic"), "strategic", false)
	if not await wait_until(
		func(): return app.usability.plans.orders[identity].status == "waiting",
		"strategic capacity waiting"
	):
		return
	if unit() != before:
		push_error("Waiting strategic order changed formation resources")
		finish(1)
		return
	app._frontend_setting({"key": "usability.queued_strategic_movement", "value": false})
	if app.usability.plans.orders[identity].status != "paused":
		push_error("Disabling queued deployment did not pause it")
		finish(1)
		return
	print("Live frontend strategic waiting and independent toggle PASS")
	if args.has("save"):
		app.usability.plans.extra_state["test_marker"] = "older metadata"
		app.usability.plans.mark_dirty()
		app.usability.flush_state()
		app._action({"kind": "save"})
		app.usability.plans.extra_state.test_marker = "latest queued orders"
		app.usability.plans.mark_dirty()
		if not await wait_until(
			func():
				return (
					is_instance_valid(app.native_dialog.window)
					and app.native_dialog.descriptor.get("kind") == "file"
				),
			"default Save dialog"
		):
			return
		app.dialog_answer = {
			"dialog_id": app.native_dialog.dialog_id, "button": "1", "text": str(args.save)
		}
		var companion := str(args.save) + ".segodot.json"
		if not await wait_until(
			func():
				return FileAccess.file_exists(companion) and app.input_bridge.pending.is_empty(),
			"Save and companion completion"
		):
			return
		var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(companion))
		if not saved.state.values().any(
			func(state): return state.get("test_marker") == "latest queued orders"
		):
			push_error("Save captured older frontend additions")
			finish(1)
			return
		print("Live queued Save captures latest orders and annotations PASS")
	finish(0)


func finish(code: int) -> void:
	if not settings_path.is_empty():
		var file := FileAccess.open(settings_path, FileAccess.WRITE)
		if file != null:
			file.store_string(original_settings)
	if app != null:
		app.queue_free()
	await process_frame
	quit(code)

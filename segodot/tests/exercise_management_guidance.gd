extends SceneTree
## Live UI exercise; selects a formation and opens movement without moving it.
## Use --exercise-writes --connection PATH --config PATH --unit INDEX
## only with a disposable engine session. --output DIR optionally records PNGs.

var app: Control
var args := {}
var failures := 0


func _initialize() -> void:
	var words := OS.get_cmdline_user_args()
	if not words.has("--exercise-writes"):
		quit(2)
		return
	for i in range(words.size() - 1):
		if words[i].begins_with("--"):
			args[words[i].trim_prefix("--")] = words[i + 1]
	if not args.has("connection") or not args.has("unit"):
		quit(2)
		return
	call_deferred("run")


func wait_until(predicate: Callable, label: String) -> bool:
	var deadline := Time.get_ticks_msec() + 60000
	while Time.get_ticks_msec() < deadline:
		if predicate.call():
			return true
		await process_frame
	failures += 1
	push_error("Timed out: " + label)
	return false


func run() -> void:
	root.size = Vector2i(1920, 1080)
	app = preload("res://scripts/native_main.gd").new()
	root.add_child(app)
	app.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if not await wait_until(func(): return app.usability.plans.loaded, "frontend and sidecar"):
		finish()
		return
	var units: Dictionary = app.usability.plans.unit_index(app.world)
	var formation := {}
	for unit: Dictionary in units.values():
		if int(unit.index) == int(args.unit):
			formation = unit
	if formation.is_empty():
		failures += 1
		finish()
		return
	app._key(27)
	app.usability._select_formation(formation)
	if not await wait_until(
		func(): return app.selected_unit == int(args.unit), "formation selection"
	):
		finish()
		return
	app._key(77)
	if not await wait_until(
		func(): return not app.usability.guidance.data.is_empty(), "original movement guidance"
	):
		finish()
		return
	var target := Vector2i(int(formation.x), int(formation.y))
	for cell: Vector2i in app.map_view.movement_cells:
		if int(app.map_view.movement_cells[cell][0]) > 0:
			target = cell
			if (
				int(app.usability.guidance.entrenchment.get(cell, 99999))
				< int(app.usability.guidance.data.get("entrenchment", {}).get("current", 0))
			):
				break
	app.map_view.set_hover(target)
	await process_frame
	await capture("movement-guidance")
	app._key(27)
	app.usability.management.open("model")
	if not await wait_until(
		func(): return not app.usability.management.entries.is_empty(), "management catalog"
	):
		finish()
		return
	for kind: String in app.usability.management.CATEGORIES:
		app.usability.management.open(kind)
		app.usability.management.window.restore([400, 120, 1040, 760])
		app.usability.management._pin()
		await process_frame
		if app.usability.management.rows.item_count < 1:
			failures += 1
			push_error("Empty category: " + kind)
		await capture("management-" + kind)
	app.usability.management.window.hide()
	app.usability.open_palette()
	app.usability.palette_search.text = "Nick Williams"
	await capture("management-search")
	finish()


func capture(label: String) -> void:
	if not args.has("output") or DisplayServer.get_name() == "headless":
		return
	await process_frame
	await RenderingServer.frame_post_draw
	var directory := str(args.output)
	DirAccess.make_dir_recursive_absolute(directory)
	root.get_texture().get_image().save_png(directory.path_join(label + ".png"))


func finish() -> void:
	if is_instance_valid(app):
		app.queue_free()
		await process_frame
	print("Live management/guidance UI: ", "PASS" if failures == 0 else "FAIL")
	quit(0 if failures == 0 else 1)

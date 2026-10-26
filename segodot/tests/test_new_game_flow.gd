extends SceneTree
## Full pointer-driven Siwa creation on a fresh, disposable native host.
const Uds = preload("res://scripts/native_uds.gd")
var app: Control
var errors := 0
var progress_seen := false
var output := "res://../.local/new-game-flow"


func _initialize() -> void:
	call_deferred("run")


func check(value: bool, message: String) -> void:
	if not value:
		push_error(message)
		errors += 1


func wait_until(predicate: Callable, message: String, seconds := 90) -> bool:
	var end := Time.get_ticks_msec() + seconds * 1000
	while not predicate.call() and Time.get_ticks_msec() < end:
		if (
			app.generation_overlay.visible
			and app.generation_title.text not in ["Generating planet…", "Preparing first turn…"]
		):
			progress_seen = true
		await process_frame
	var ok: bool = predicate.call()
	check(ok, message)
	return ok


func settled() -> bool:
	return (
		app.actions.is_empty()
		and app.input_bridge.pending.is_empty()
		and not app.generation_action_pending
	)


func elements() -> Array:
	var result: Array = []
	for panel: Dictionary in app.ui.get("panels", []):
		for entry: Dictionary in panel.get("controls", []):
			result.append_array(entry.get("uds_elements", []))
	return result


func has_text(text: String) -> bool:
	return elements().any(
		func(e): return str(e.get("text", "")).strip_edges().to_upper() == text.to_upper()
	)


func find_doc(label := "", key := "", value := "") -> Dictionary:
	for panel: Dictionary in app.ui.get("panels", []):
		for doc: Dictionary in panel.get("controls", []):
			var by_index: Dictionary = {}
			for e: Dictionary in doc.get("uds_elements", []):
				by_index[int(e.index)] = e
			for entry: Dictionary in doc.get("uds_controls", []):
				if (
					(key.is_empty() or entry.get("key") == key)
					and (value.is_empty() or str(entry.get("value")) == value)
					and (
						label.is_empty()
						or (
							(
								str(by_index.get(int(entry.get("element", -1)), {}).get("text", ""))
								. strip_edges()
								. to_upper()
							)
							== label.to_upper()
						)
					)
				):
					return {"doc": doc, "entry": entry}
	return {}


func click(control: Control) -> void:
	if not is_instance_valid(control):
		check(false, "A pointer target exists")
		return
	for i in range(3):
		await process_frame
	var viewport := control.get_viewport()
	var point := control.get_global_rect().get_center()
	if viewport is Window and viewport != root and root.gui_embed_subwindows:
		point += Vector2(viewport.position)
		viewport = root
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		event.position = point
		viewport.push_input(event, true)
		await process_frame


func button(label: String) -> void:
	await wait_until(settled, "Previous action finishes")
	var target := ""
	for panel: Dictionary in app.ui.get("panels", []):
		for entry: Dictionary in panel.get("controls", []):
			if str(entry.get("label", "")).to_upper() == label.to_upper():
				target = str(entry.id)
	var node: Button
	for candidate: Button in app.hud.find_children("*", "Button", true, false):
		if candidate.get_meta("native_target", "") == target and not target.is_empty():
			node = candidate
	check(node != null, "Original button is available: " + label)
	if node == null:
		return
	await click(node)
	await wait_until(settled, "Original button completes: " + label, 240)


func document(label := "", key := "", value := "", modal := false) -> void:
	print("Document: ", label, " ", key, " ", value)
	await wait_until(settled, "Previous document action finishes")
	var found := find_doc(label, key, value)
	check(
		not found.is_empty(), "Original document control is available: " + str([label, key, value])
	)
	if found.is_empty():
		return
	var widget: Control
	var page: Control
	for candidate: Control in app.hud.find_children("*", "Control", true, false):
		if candidate.get_script() == Uds and candidate.target == str(found.doc.id):
			page = candidate
	if page != null:
		page.scroll.scroll_vertical = maxi(0, int(found.entry.rect[1]) - 25)
		for i in range(3):
			await process_frame
		for candidate: Button in page.find_children("*", "Button", true, false):
			if int(candidate.get_meta("document_element", -1)) == int(found.entry.element):
				widget = candidate
	check(widget != null, "Document has its original pointer hit region")
	if widget == null:
		return
	await click(widget)
	if modal:
		await wait_until(
			func(): return is_instance_valid(app.native_dialog.window), "Original modal opens"
		)
	else:
		await wait_until(settled, "Original document action completes", 240)


func respond(text: String, button_text := "OK") -> void:
	if app.native_dialog.fields.has("text"):
		app.native_dialog.fields.text.text = text
	if app.native_dialog.fields.has("color") and not text.is_empty():
		app.native_dialog.fields.color.color = Color(text)
	var target: Button
	for candidate: Button in app.native_dialog.window.find_children("*", "Button", true, false):
		if candidate.text == button_text:
			target = candidate
	check(target != null, "Native dialog preserves its original accept/cancel action")
	if target != null:
		await click(target)
	await wait_until(
		func(): return settled() and not is_instance_valid(app.native_dialog.window),
		"Dialog response reaches the original controller"
	)


func capture(name: String) -> void:
	for i in range(3):
		await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(output.path_join(name + ".png"))


func preview(hidden: bool) -> void:
	app.preview_button.pressed.emit()
	await wait_until(
		func(): return app.preview_map.world != null and app.preview_map.terrain_renderer.active,
		"Preview receives source terrain"
	)
	check(app.preview_shroud.visible == hidden, "Preview follows the original shroud setting")
	check(not app.map_view.visible, "Setup has no map behind the panel")
	if hidden:
		check(
			app.preview_map.world.data.regimes.is_empty(),
			"Shrouded preview omits hidden political data"
		)
		for hex: Dictionary in app.preview_map.world.hexes.values():
			check(
				hex.visibility == "unknown" and not hex.has("map_sprites"),
				"Shrouded preview omits terrain and scenery"
			)
	else:
		check(
			app.preview_map.world.hexes.values().any(
				func(hex): return hex.has("generation_labels")
			),
			"Visible generation preview preserves the original stage statistics"
		)
	app.preview_window.close_requested.emit()
	await process_frame


func run() -> void:
	root.size = Vector2i(1920, 1080)
	root.position = Vector2i.ZERO
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(output))
	var boot = load("res://scenes/main.tscn").instantiate()
	root.add_child(boot)
	app = boot.get_child(0)
	if not await wait_until(
		func(): return app.screen == "FirstScreenClass2" and Vector2i(app.hud.design) == root.size,
		"Fresh original welcome menu"
	):
		quit(1)
		return
	await button("START NEW GAME")
	await wait_until(func(): return has_text("PLANETARY CLASS"), "Planet classes load")
	await document("SIWA CLASS")
	await wait_until(func(): return has_text("HISTORY CLASS"), "History-class options load")
	await document("CONTINUE")
	await document("", "FOLLOW", "2")
	await document("", "SHROWD", "2")
	await document("", "DEVELOPMENTLEVEL", "0")
	await capture("generation-options")
	for phase: String in ["PLANETOLOGY", "GEOLOGY", "BIOSPHERE", "COLONIZATION", "APOCALYPSE"]:
		await document("CONTINUE")
		await wait_until(
			func(): return has_text(phase), "Detailed generation reaches " + phase, 240
		)
		await capture(phase.to_lower())
		if phase == "GEOLOGY":
			await preview(false)
		if phase == "COLONIZATION":
			await preview(true)
	await document("CONTINUE")
	check(not find_doc("START GAME").is_empty(), "Completed planet offers Start Game")
	check(
		progress_seen, "Original generation progress remains visible during synchronous computation"
	)
	await button("Previous Steps")
	await button("Auxilliary Info")
	await button("Current Step")
	await button("CLOSE TAB")
	await wait_until(
		func(): return app.preview_inline_active and app.map_view.world != null,
		"RANDOM closes setup to the read-only map"
	)
	check(app.inline_shroud.visible, "Original round-zero shrouded map is labelled")
	await button("RANDOM")
	check(not app.map_view.visible, "RANDOM restores setup without a background map")
	await document("START GAME")
	await wait_until(
		func(): return not find_doc("CHANGE REGIME NAME").is_empty(),
		"Regime customization opens",
		240
	)
	await document("CHANGE REGIME NAME", "", "", true)
	await respond("Native Flow Audit")
	await document("CHANGE LEADER TITLE", "", "", true)
	await respond("Steward")
	await document("", "FLAGTYPE", "4")
	var symbol := find_doc("", "SYMBOL")
	check(not symbol.is_empty(), "Heraldry offers alternative symbols")
	if not symbol.is_empty():
		await document("", "SYMBOL", str(symbol.entry.value))
	await document("PRIMARY COLOR", "", "", true)
	await respond("#205aa0", "Select")
	await document("PRIMARY COLOR", "", "", true)
	var rgb: Array = app.native_dialog.descriptor.get("color", [])
	check(
		rgb.size() == 3 and int(rgb[0]) == 32 and int(rgb[1]) == 90 and int(rgb[2]) == 160,
		"Flag colour persists through the original controller"
	)
	await respond("", "Cancel")
	await capture("customization")
	await document("OK")
	for i in range(12):
		if app.screen == "GameLoopScreenClass2":
			break
		if not find_doc("", "CHOICE", "2").is_empty():
			await document("", "CHOICE", "2")
		else:
			await button("Continue")
	await wait_until(
		func(): return app.screen == "GameLoopScreenClass2" and not app.ui.get("busy", true),
		"Initial turn preparation finishes",
		240
	)
	check(not app.generation_overlay.visible, "Progress overlay closes before Start Turn")
	await button("START TURN")
	for i in range(15):
		await wait_until(
			func(): return not app.ui.get("busy", false), "Turn briefing finishes preparing", 240
		)
		if app.ui.get("ready", false):
			break
		if not find_doc("", "CHOICE", "1").is_empty():
			await document("", "CHOICE", "1")
		else:
			await button("Continue")
	await wait_until(
		func():
			return (
				app.ui.get("ready", false)
				and app.world != null
				and not app.map_view.assets.counters.is_empty()
			),
		"First human turn has map and formations",
		120
	)
	check(
		app.screen == "PlayScreenClass2" and app.map_view.visible and not app.cinematic.visible,
		"Creation ends on the playable native map"
	)
	check(
		not app.preview_active and not app.preview_inline_active,
		"Creation previews cannot leak into play"
	)
	check(app.ui.hud.regime == "Native Flow Audit", "Regime name survives into play")
	await capture("playing")
	print("Full new-game pointer flow: ", "PASS" if errors == 0 else "FAIL (%d)" % errors)
	quit(0 if errors == 0 else 1)

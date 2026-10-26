extends SceneTree
## Requires an isolated host on the generated-planet setup screen.
var app: Control
var errors := 0


func _initialize() -> void:
	call_deferred("run")


func check(value: bool, message: String) -> void:
	if not value:
		push_error(message)
		errors += 1


func click_target(id: String) -> void:
	var button: Button
	for candidate: Button in app.hud.find_children("*", "Button", true, false):
		if candidate.get_meta("native_target", "") == id:
			button = candidate
	check(button != null, "Original setup tab has a native pointer target")
	if button == null:
		return
	var at := button.get_global_rect().get_center()
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		event.position = at
		root.push_input(event)
		await process_frame


func tab_target(panel_name: String, label: String) -> String:
	for panel: Dictionary in app.ui.get("panels", []):
		if panel.get("name") != panel_name:
			continue
		for entry: Dictionary in panel.get("controls", []):
			if entry.get("label") == label:
				return str(entry.id)
	return ""


func document_signature() -> String:
	var values: Array = []
	for panel: Dictionary in app.ui.get("panels", []):
		if panel.get("name") != "TabManagementWindowClass2":
			continue
		for entry: Dictionary in panel.get("controls", []):
			for element: Dictionary in entry.get("uds_elements", []):
				values.append(
					[element.get("key", ""), element.get("text", ""), element.get("value", "")]
				)
	return JSON.stringify(values)


func run() -> void:
	root.size = Vector2i(1920, 1080)
	var boot = load("res://scenes/main.tscn").instantiate()
	root.add_child(boot)
	app = boot.get_child(0)
	var deadline := Time.get_ticks_msec() + 30000
	while app.screen.is_empty() and Time.get_ticks_msec() < deadline:
		await process_frame
	check(app.screen == "RandomScreenClass2", "Host is displaying planet setup")
	check(not app.map_view.visible and app.world == null, "Setup has no background map")
	check(app.preview_button.visible and not app.preview_window.visible, "Preview is explicit")
	app.preview_button.pressed.emit()
	deadline = Time.get_ticks_msec() + 30000
	while (
		(app.preview_map.world == null or not app.preview_map.terrain_renderer.active)
		and Time.get_ticks_msec() < deadline
	):
		await process_frame
	check(
		app.preview_window.visible and app.preview_map.world != null,
		"Preview loads the generated planet"
	)
	check(app.preview_map.terrain_renderer.active, "Preview uses the installed terrain artwork")
	check(
		not app.map_view.visible and app.world == null,
		"Opening Preview keeps setup background clear"
	)
	check(not app.preview_map.gameplay_input, "Preview cannot issue game orders")
	for i in range(3):
		await process_frame
	await RenderingServer.frame_post_draw
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path("res://../.local/native-session")
	)
	root.get_texture().get_image().save_png("res://../.local/native-session/planet-setup.png")
	app.preview_window.get_texture().get_image().save_png(
		"res://../.local/native-session/planet-preview.png"
	)
	app.preview_window.close_requested.emit()
	for i in range(3):
		await process_frame
	check(
		not app.preview_active and not app.preview_window.visible and app.preview_map.world == null,
		"Closing Preview clears its map"
	)
	check(not app.map_view.visible, "Closing Preview leaves setup background hidden")
	# Bottom RANDOM closes the document, and top RANDOM must reappear and reopen it.
	var page_before := document_signature()
	for attempt in range(3):
		await click_target(tab_target("TabManagementWindowClass2", "CLOSE TAB"))
		deadline = Time.get_ticks_msec() + 10000
		while (
			(int(app.ui.get("setup_view_mode", -1)) != 0 or app.map_view.world == null)
			and Time.get_ticks_msec() < deadline
		):
			await process_frame
		check(
			app.preview_inline_active and app.map_view.visible and not app.map_view.gameplay_input,
			"Bottom RANDOM opens the original read-only map page"
		)
		if app.map_view.world != null:
			check(
				app.inline_shroud.visible == bool(app.map_view.world.data.get("shrouded", false)),
				"Map page follows the original shroud setting"
			)
		var reopen := tab_target("RandomTopClass", "RANDOM")
		check(not reopen.is_empty(), "Top RANDOM reappears after closing setup")
		await click_target(reopen)
		deadline = Time.get_ticks_msec() + 10000
		while int(app.ui.get("setup_view_mode", -1)) != 101 and Time.get_ticks_msec() < deadline:
			await process_frame
		check(
			(
				not app.preview_inline_active
				and not app.map_view.visible
				and app.map_view.world == null
			),
			"Top RANDOM restores setup and hides the background map"
		)
		check(
			document_signature() == page_before,
			"RANDOM preserves the generation page and selected options"
		)
	print("Native planet preview checks: ", "PASS" if errors == 0 else "FAIL")
	quit(errors)

extends SceneTree
## Fresh disposable native menu host. --quit-menu checks Quit; otherwise checks New Game.
var app: Control


func _initialize() -> void:
	call_deferred("run")


func pointer_click(button: Control) -> void:
	var at := button.get_global_rect().get_center()
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		event.position = at
		root.push_input(event)
		await process_frame


func run() -> void:
	root.size = Vector2i(1654, 1150)
	var boot = load("res://scenes/main.tscn").instantiate()
	root.add_child(boot)
	app = boot.get_child(0)
	var deadline := Time.get_ticks_msec() + 25000
	while app.ui.get("panels", []).is_empty() and Time.get_ticks_msec() < deadline:
		await process_frame
	deadline = Time.get_ticks_msec() + 12000
	while Vector2i(app.hud.design) != Vector2i(1654, 1150) and Time.get_ticks_msec() < deadline:
		await process_frame
	if Vector2i(app.hud.design) != Vector2i(1654, 1150):
		push_error("Menu must reflow before New Game, without ending a turn")
		quit(1)
		return
	var label := "QUIT" if OS.get_cmdline_user_args().has("--quit-menu") else "START NEW GAME"
	var entry: Dictionary = {}
	for panel: Dictionary in app.ui.get("panels", []):
		for control: Dictionary in panel.get("controls", []):
			if control.get("label") == label:
				entry = control
	if entry.is_empty():
		push_error("Original welcome menu must export " + label)
		quit(1)
		return
	var button: Button
	for candidate: Button in app.hud.find_children("*", "Button", true, false):
		if candidate.get_meta("native_target", "") == entry.id:
			button = candidate
	if button == null:
		push_error("Menu button has no native pointer target")
		quit(1)
		return
	await create_timer(0.2).timeout
	await pointer_click(button)
	if label == "QUIT":
		print("Original menu Quit clicked through native pointer")
		await create_timer(5).timeout
		push_error("Quit did not close the native frontend")
		quit(1)
		return
	deadline = Time.get_ticks_msec() + 30000
	while app.ui.get("screen") != "RandomScreenClass2" and Time.get_ticks_msec() < deadline:
		await process_frame
	if app.ui.get("screen") != "RandomScreenClass2":
		push_error("New Game did not open original generation options")
		quit(1)
		return
	if app.map_view.visible or not app.preview_button.visible:
		push_error("Setup must hide the map and offer Preview")
		quit(1)
		return
	var texts: Array[String] = []
	for panel: Dictionary in app.ui.panels:
		for control: Dictionary in panel.get("controls", []):
			if control.type == "uds":
				for element: Dictionary in control.get("uds_elements", []):
					texts.append(str(element.get("text", "")))
	for option: String in ["PLANETARY CLASS", "CORE", "ADDITIONAL", "OCEANIA", "SIWA CLASS"]:
		if option not in texts:
			push_error("Missing original generation option: " + option)
			quit(1)
			return
	print("Native New Game pointer and generation options: PASS")
	quit()

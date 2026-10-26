extends SceneTree
## Requires an open Zone Orders decision on a disposable writable session.
const DocumentSlider = preload("res://scripts/native_uds_slider.gd")
var app: Control
var errors := 0


func _initialize():
	call_deferred("run")


func check(value: bool, message: String):
	if not value:
		push_error(message)
		errors += 1


func salary() -> int:
	for p: Dictionary in app.ui.get("panels", []):
		for e: Dictionary in p.get("controls", []):
			for s: Dictionary in e.get("uds_controls", []):
				if s.get("key") == "SLIDER1":
					return int(s.value)
	return -1


func controls(node: Node) -> Array:
	var found: Array = []
	if node.get_script() == DocumentSlider:
		found.append(node)
	for child in node.get_children():
		found.append_array(controls(child))
	return found


func run():
	root.size = Vector2i(1654, 1150)
	var boot = load("res://scenes/main.tscn").instantiate()
	root.add_child(boot)
	app = boot.get_child(0)
	var end := Time.get_ticks_msec() + 30000
	while (
		(salary() < 0 or Vector2i(app.hud.design) != Vector2i(1654, 1150) or app.resize_pending)
		and Time.get_ticks_msec() < end
	):
		await process_frame
	var original := salary()
	check(original >= 0, "Worker salary comes from the original document")
	var sliders := controls(app.hud)
	check(sliders.size() == 7, "Seven native source-art sliders")
	if sliders.size() == 7:
		var slider: Control = sliders.filter(func(item): return item.get_meta("document_key", "") == "SLIDER1")[0]
		var changed := original + 1 if original < int(slider.maximum) else original - 1
		var point := Vector2(
			(
				slider.size.y
				+ slider.grip / 2
				+ (
					(slider.size.x - slider.grip - 2 * slider.size.y)
					* float(changed - slider.minimum)
					/ (slider.maximum - slider.minimum)
				)
			),
			slider.size.y / 2
		)
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = true
		event.position = point
		slider._gui_input(event)
		event.pressed = false
		slider._gui_input(event)
		end = Time.get_ticks_msec() + 4000
		while salary() != changed and Time.get_ticks_msec() < end:
			await process_frame
		check(
			salary() == changed,
			"Native pointer drag commits the requested salary through the original controller"
		)
		sliders = controls(app.hud)
		slider = sliders.filter(func(item): return item.get_meta("document_key", "") == "SLIDER1")[0]
		slider.committed.emit(original)
		end = Time.get_ticks_msec() + 4000
		while salary() != original and Time.get_ticks_msec() < end:
			await process_frame
		check(salary() == original, "Salary restored")
		# Low values and both endpoints must survive the source slider's arrow zones.
		sliders = controls(app.hud)
		slider = sliders.filter(func(item): return item.get_meta("document_key", "") == "SLIDER1")[0]
		var limit := int(slider.maximum)
		for wanted in [0, 1, 2, limit]:
			sliders = controls(app.hud)
			slider = sliders.filter(func(item): return item.get_meta("document_key", "") == "SLIDER1")[0]
			slider.committed.emit(wanted)
			end = Time.get_ticks_msec() + 4000
			while salary() != wanted and Time.get_ticks_msec() < end:
				await process_frame
			check(
				salary() == wanted,
				"Exact salary value " + str(wanted) + " reaches the original document"
			)
		sliders = controls(app.hud)
		slider = sliders.filter(func(item): return item.get_meta("document_key", "") == "SLIDER1")[0]
		slider.committed.emit(original)
		end = Time.get_ticks_msec() + 4000
		while salary() != original and Time.get_ticks_msec() < end:
			await process_frame
	# Resizing must rebuild the HUD immediately while keeping the actual live
	# document identity, resolved values and original handlers intact.
	var token := ""
	for panel: Dictionary in app.ui.get("panels", []):
		for control: Dictionary in panel.get("controls", []):
			if control.get("type") == "uds":
				token = str(control.get("control_token", ""))
	root.size = Vector2i(3840, 1600)
	end = Time.get_ticks_msec() + 12000
	while Vector2i(app.hud.design) != Vector2i(3840, 1600) and Time.get_ticks_msec() < end:
		await process_frame
	check(
		Vector2i(app.hud.design) == Vector2i(3840, 1600),
		"HUD reflows before ending the turn while a decision is open"
	)
	check(salary() == original, "Resize retains the edited salary")
	var retained := false
	for panel: Dictionary in app.ui.get("panels", []):
		for control: Dictionary in panel.get("controls", []):
			if control.get("control_token") == token:
				retained = true
	check(retained, "Resize keeps the live document and its controller identity")
	for i in range(10):
		await process_frame
	await RenderingServer.frame_post_draw
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path("res://../.local/native-session")
	)
	root.get_texture().get_image().save_png("res://../.local/native-session/zone-orders.png")
	if OS.get_cmdline_user_args().has("--confirm-orders"):
		var confirm: Button
		for button: Button in app.hud.find_children("*", "Button", true, false):
			if button.get_meta("document_key", "") == "CONFIRM":
				confirm = button
		check(confirm != null, "Confirm Orders has a native pointer target")
		if confirm != null:
			var ancestor: Node = confirm.get_parent()
			while ancestor != null:
				if ancestor is ScrollContainer:
					ancestor.scroll_vertical = 0
				ancestor = ancestor.get_parent()
			for i in range(3):
				await process_frame
			var point := confirm.get_global_rect().get_center()
			for pressed in [true, false]:
				var event := InputEventMouseButton.new()
				event.button_index = MOUSE_BUTTON_LEFT
				event.pressed = pressed
				event.position = point
				root.push_input(event)
				await process_frame
			end = Time.get_ticks_msec() + 5000
			var confirmed := false
			while not confirmed and Time.get_ticks_msec() < end:
				await process_frame
				for panel: Dictionary in app.ui.get("panels", []):
					for control: Dictionary in panel.get("controls", []):
						for element: Dictionary in control.get("uds_elements", []):
							if str(element.get("text", "")).contains("wishes have been executed"):
								confirmed = true
			check(confirmed, "Native Confirm Orders pointer executes the original decision")
	print("Native decision pointer checks: ", "PASS" if errors == 0 else "FAIL")
	quit(errors)

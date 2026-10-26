extends SceneTree
## Requires the first human turn with an opening decision on a disposable host.
var app: Control
var errors := 0


func _initialize() -> void:
	call_deferred("run")


func check(value: bool, message: String) -> void:
	if not value:
		push_error(message)
		errors += 1


func documents() -> Dictionary:
	var result := {}
	for panel: Dictionary in app.ui.get("panels", []):
		if panel.get("name") != "TabManagementWindowClass2":
			continue
		for entry: Dictionary in panel.get("controls", []):
			if entry.get("type") == "uds":
				result[str(entry.control_token)] = entry.get("uds_elements", [])
	return result


func run() -> void:
	root.size = Vector2i(1654, 1150)
	var boot = load("res://scenes/main.tscn").instantiate()
	root.add_child(boot)
	app = boot.get_child(0)
	var deadline := Time.get_ticks_msec() + 30000
	while (
		(not app.ui.get("ready", false) or Vector2i(app.hud.design) != Vector2i(1654, 1150))
		and Time.get_ticks_msec() < deadline
	):
		await process_frame
	check(
		Vector2i(app.hud.design) == Vector2i(1654, 1150),
		"Opening-turn HUD reflows without ending the turn"
	)
	var before := documents()
	check(not before.is_empty(), "An opening decision remains displayed")
	root.size = Vector2i(3840, 1600)
	deadline = Time.get_ticks_msec() + 12000
	while Vector2i(app.hud.design) != Vector2i(3840, 1600) and Time.get_ticks_msec() < deadline:
		await process_frame
	check(
		Vector2i(app.hud.design) == Vector2i(3840, 1600),
		"Opening-turn HUD fills an ultrawide window immediately"
	)
	check(
		documents() == before,
		"Resize preserves the original decision, resolved values and control identity"
	)
	check(
		(
			app.hud.canvas_root.position.is_zero_approx()
			and app.hud.canvas_root.scale.is_equal_approx(Vector2.ONE)
		),
		"HUD uses the full viewport at native scale"
	)
	for i in range(3):
		await process_frame
	await RenderingServer.frame_post_draw
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path("res://../.local/native-session")
	)
	root.get_texture().get_image().save_png("res://../.local/native-session/new-game-ultrawide.png")
	print("Native opening-turn resize checks: ", "PASS" if errors == 0 else "FAIL")
	quit(errors)

extends SceneTree
## Requires a writable native host on a disposable save and a real rendering driver.
var app: Control
var artifact_dir := "res://../.local/native-session"
var errors := 0


func check(value: bool, message: String) -> bool:
	if not value:
		errors += 1
		push_error(message)
	return value


func _initialize() -> void:
	call_deferred("run")


func capture(name: String) -> void:
	for i in range(5):
		await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(artifact_dir.path_join(name + ".png"))


func run() -> void:
	root.size = Vector2i(1920, 1080)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(artifact_dir))
	var boot = load("res://scenes/main.tscn").instantiate()
	root.add_child(boot)
	app = boot.get_child(0)
	var deadline := Time.get_ticks_msec() + 30000
	while app.world == null and Time.get_ticks_msec() < deadline:
		await process_frame
	if not check(app.world != null, "Start the native host in a human map turn"):
		quit(1)
		return
	while not app.map_view.terrain_renderer.active and Time.get_ticks_msec() < deadline:
		await process_frame
	check(
		app.ui.native and app.bridge.config.frame_path.is_empty(),
		"Default native session has no bitmap frame stream"
	)
	check(app.map_view.terrain_renderer.active, "Main map uses source terrain shader")
	deadline = Time.get_ticks_msec() + 20000
	while app.map_view.assets.counters.is_empty() and Time.get_ticks_msec() < deadline:
		await process_frame
	check(not app.map_view.assets.counters.is_empty(), "Original counters are composed and loaded")
	await capture("startup-map")
	app.minimap.visible = true
	await capture("minimap-fresh")
	var mini_image: Image = app.minimap.viewport.get_texture().get_image()
	var mini_colors: Dictionary = {}
	for y in range(0, mini_image.get_height(), 8):
		for x in range(0, mini_image.get_width(), 8):
			mini_colors[mini_image.get_pixel(x, y).to_rgba32()] = true
	check(
		mini_colors.size() > 5, "Showing the minimap renders its latest cached world and formations"
	)
	app.minimap.visible = false
	var mini_builds: int = app.minimap.map.overlay_builds
	var units: Array = []
	for stack: Array in app.world.units.values():
		units.append_array(stack)
	var missing_frames := 0
	for unit: Dictionary in units.slice(0, 6):
		var previous_revision: String = app.last_snapshot_revision
		app._action(
			{
				"command": "select_unit",
				"unit": int(unit.index),
				"map": int(app.world.data.map.index),
				"origin_x": int(unit.x),
				"origin_y": int(unit.y)
			}
		)
		deadline = Time.get_ticks_msec() + 15000
		while Time.get_ticks_msec() < deadline:
			await process_frame
			if not app.map_view.assets.counters.has(int(unit.index)):
				missing_frames += 1
			if (
				app.last_snapshot_revision != previous_revision
				and app.map_view.assets.counter_revision == app.last_snapshot_revision
			):
				break
		check(
			app.last_snapshot_revision != previous_revision,
			"Selection refresh reaches the native snapshot"
		)
		check(
			app.map_view.selected_unit == int(unit.index),
			"Native stack displays the controller-selected formation"
		)
	check(
		missing_frames == 0,
		"Formation sprites stay present in every frame during repeated selection"
	)
	check(
		app.minimap.map.overlay_builds == mini_builds,
		"Repeated snapshots retain minimap chunk nodes"
	)
	if (
		not app.map_view.assets.counters.is_empty()
		and not app.minimap.map.assets.counters.is_empty()
	):
		var id: int = app.map_view.assets.counters.keys()[0]
		check(
			app.map_view.assets.counters[id].texture == app.minimap.map.assets.counters[id].texture,
			"Map and minimap share the counter GPU texture"
		)
	await create_timer(2).timeout
	var builds: int = app.map_view.overlay_builds
	var controls: int = app.hud.builds
	var samples: Array[float] = []
	var start := Time.get_ticks_usec()
	var previous := start
	for i in range(120):
		app.map_view.pan += Vector2(2, -1)
		app.map_view.zoom *= 1.001
		app.map_view._update_camera()
		await process_frame
		var now := Time.get_ticks_usec()
		samples.append(float(now - previous) / 1000)
		previous = now
	samples.sort()
	print(
		"Native navigation: ",
		120.0 * 1000000 / (Time.get_ticks_usec() - start),
		" FPS; median ",
		samples[60],
		" ms, p95 ",
		samples[114],
		" ms"
	)
	check(
		app.map_view.overlay_builds == builds and app.hud.builds == controls,
		"Navigation retains world and control commands"
	)
	check(
		(
			app.minimap.viewport.render_target_update_mode
			in [SubViewport.UPDATE_DISABLED, SubViewport.UPDATE_ONCE]
		),
		"Minimap terrain stays cached during camera navigation"
	)
	var old_camera: Vector2 = app.map_view.pan
	var queued: int = app.actions.size()
	app.minimap.navigate.emit(Vector2i(app.world.width / 2, app.world.height / 2))
	check(
		app.map_view.pan != old_camera and app.actions.size() == queued,
		"Minimap camera movement needs no engine action"
	)
	await capture("main-map")
	app.map_view.zoom = 0.8
	app.map_view.center_on(Vector2i(0, app.world.height / 2))
	await capture("wrap")
	app.strategic_map.open()
	check(
		app.strategic_map.map_view.political and app.strategic_map.map_view.city_labels,
		"Strategic map uses nations and settlements"
	)
	await capture("strategic-map")
	app.strategic_map.hide()
	app._key(78)
	deadline = Time.get_ticks_msec() + 15000
	while app.ui.screen != "ManagementScreenClass" and Time.get_ticks_msec() < deadline:
		await process_frame
	check(
		app.ui.screen == "ManagementScreenClass" and app.hud.panel_nodes.size() > 1,
		"Management opens as native window panels"
	)
	await capture("management")
	var leader_target := ""
	for panel: Dictionary in app.ui.panels:
		for entry: Dictionary in panel.get("controls", []):
			if "LEADER MANAGEMENT" in str(entry.get("label", "")):
				leader_target = str(entry.id)
	if not leader_target.is_empty():
		app._action({"kind": "click", "target": leader_target})
		deadline = Time.get_ticks_msec() + 15000
		while Time.get_ticks_msec() < deadline:
			await process_frame
			var found := false
			for panel: Dictionary in app.ui.panels:
				if panel.get("name") == "SpecialWindowClass6":
					found = true
			if found:
				break
		var portraits := 0
		for panel: Dictionary in app.ui.panels:
			if panel.get("name") != "SpecialWindowClass6":
				continue
			for entry: Dictionary in panel.get("texts", []):
				if "segodot-cache" in str(entry.get("image_path", "")):
					portraits += 1
		check(portraits >= 9, "Leader rows receive composed portrait images")
		await capture("leaders")
	app._key(27)
	deadline = Time.get_ticks_msec() + 15000
	while app.ui.screen != "PlayScreenClass2" and Time.get_ticks_msec() < deadline:
		await process_frame
	var has_resource := false
	for key: String in app.hud.panel_nodes.keys():
		if key.begins_with("ResourceWindowClass2"):
			has_resource = true
	check(
		app.ui.screen == "PlayScreenClass2" and has_resource,
		"Escape returns to the native map panes"
	)
	app._key(86)
	deadline = Time.get_ticks_msec() + 15000
	while (
		(
			app.ui.screen != "DynamicCinematicsScreenClass"
			or not (app.cinematic.visible or app.ui.get("native_cinematic", false))
		)
		and Time.get_ticks_msec() < deadline
	):
		await process_frame
	check(
		(app.cinematic.visible or app.ui.get("native_cinematic", false)) and app.hud.visible,
		"Vidcom is drawn natively where supported, with original interaction regions"
	)
	await capture("vidcom")
	app._key(27)
	deadline = Time.get_ticks_msec() + 15000
	while app.ui.screen != "PlayScreenClass2" and Time.get_ticks_msec() < deadline:
		await process_frame
	check(
		app.ui.screen == "PlayScreenClass2" and not app.cinematic.visible,
		"Leaving Vidcom removes the fallback frame"
	)
	boot.queue_free()
	for i in range(3):
		await process_frame
	print("Native session checks: ", "PASS" if errors == 0 else "FAIL")
	quit(0 if errors == 0 else 1)

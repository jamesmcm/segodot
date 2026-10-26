extends SceneTree

const World = preload("res://scripts/world_snapshot.gd")
const HexMap = preload("res://scripts/hex_map.gd")
const GameWorkspace = preload("res://scripts/game_workspace.gd")
var errors := 0


func check(condition: bool, message: String) -> void:
	if not condition:
		push_error(message)
		errors += 1


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var fixture: Dictionary = JSON.parse_string(
		FileAccess.get_file_as_string("res://../protocol/examples/snapshot.json")
	)
	var world := World.new()
	check(world.load_snapshot(fixture).is_empty(), "Protocol example must load")
	check(world.width == 3 and world.height == 2, "Dimensions must be counts, not upper bounds")
	check(
		world.units[Vector2i.ZERO][0].name == "Example formation",
		"Formation must be indexed by game coordinates"
	)
	check(
		world.terrain_name(world.hexes[Vector2i(2, 0)]) == "Sea",
		"Remembered terrain must be preserved"
	)
	var bad := fixture.duplicate(true)
	bad.hexes[1] = bad.hexes[0].duplicate()
	check(not world.load_snapshot(bad).is_empty(), "Duplicate hex must be rejected")
	check(world.hexes.size() == 6, "Invalid input must preserve the last valid snapshot")
	bad = fixture.duplicate(true)
	bad.map.coordinates = "odd-r"
	check(not world.load_snapshot(bad).is_empty(), "Unknown coordinate convention must be rejected")
	bad = fixture.duplicate(true)
	bad.units[0].x = 99
	check(not world.load_snapshot(bad).is_empty(), "Out-of-bounds formation must be rejected")
	bad = fixture.duplicate(true)
	bad.hexes[0].x = {"invalid": true}
	check(
		not world.load_snapshot(bad).is_empty(),
		"Malformed coordinate types must be rejected without conversion errors"
	)
	bad = fixture.duplicate(true)
	bad.hexes[0].roads = [0]
	check(not world.load_snapshot(bad).is_empty(), "Partial edge arrays must be rejected")
	bad = fixture.duplicate(true)
	bad.regimes[0].color[0] = "red"
	check(not world.load_snapshot(bad).is_empty(), "Nonnumeric color channels must be rejected")
	var map := HexMap.new()
	root.add_child(map)
	map.size = Vector2(900, 600)
	map.set_world(world)
	# Known neighbors from the inspected HexNeighbourSameMap, including the parity change.
	check(map.neighbor(Vector2i(34, 39), 1) == Vector2i(35, 38), "Even-column NE is one row up")
	check(
		map.neighbor(Vector2i(35, 39), 1) == Vector2i(36, 39), "Odd-column NE stays in the same row"
	)
	check(map.neighbor(Vector2i(35, 39), 4) == Vector2i(34, 40), "Odd-column SW is one row down")
	check(
		map.neighbor(Vector2i(34, 39), 4) == Vector2i(33, 39),
		"Even-column SW stays in the same row"
	)
	for coord: Vector2i in world.hexes:
		check(
			map.coordinate_at(map.center_of(coord) * map.zoom + map.pan) == coord,
			"Picking must preserve game coordinates"
		)
	var anchor := Vector2(350, 220)
	var before: Vector2 = (anchor - map.pan) / map.zoom
	map.zoom_at(anchor, 1.7)
	check(
		before.distance_to((anchor - map.pan) / map.zoom) < 0.001,
		"Wheel zoom must keep the cursor's world point fixed"
	)
	await process_frame
	var builds: int = map.overlay_builds
	var commands := 0
	for chunk in map.overlay_root.get_children():
		commands += chunk.builds
	for step in range(20):
		map.zoom_at(anchor, 1.01)
	map.pan += Vector2(170, -50)
	map._update_camera()
	await process_frame
	var after_commands := 0
	for chunk in map.overlay_root.get_children():
		after_commands += chunk.builds
	check(
		map.overlay_builds == builds and commands == after_commands,
		"Pan/zoom must reuse retained overlay commands"
	)
	var camera := map.pan
	map.selected = Vector2i.ZERO
	map.set_world(world)
	check(
		map.pan == camera and map.selected == Vector2i.ZERO,
		"Snapshot refresh preserves the camera and selection"
	)
	map.clear_world()
	check(
		map.overlay_root.get_child_count() == 0 and not map.terrain_renderer.visible,
		"Loading clears the old world's terrain and overlays"
	)
	map.free()
	# Initial snapshots arrive while the native tab is hidden and has no laid-out viewport.
	var hidden_parent := Control.new()
	hidden_parent.hide()
	root.add_child(hidden_parent)
	var hidden_map := HexMap.new()
	hidden_parent.add_child(hidden_map)
	hidden_map.size = Vector2(900, 600)
	hidden_map.set_world(world)
	check(hidden_map.frame_when_visible, "Hidden map must defer its first camera fit")
	hidden_parent.show()
	await process_frame
	check(
		not hidden_map.frame_when_visible and hidden_map.zoom > 1.0,
		"Opening the native tab must fit its map after layout"
	)
	hidden_parent.free()
	var workspace := GameWorkspace.new()
	root.add_child(workspace)
	var image := Image.create(1920, 1080, false, Image.FORMAT_RGB8)
	workspace.texture = ImageTexture.create_from_image(image)
	# A fitted bitmap must preserve exact input coordinates, including letterboxing.
	workspace.image_rect = Rect2(0, 45, 1440, 810)
	check(
		workspace.source_point(Vector2(720, 450)) == Vector2i(960, 540),
		"Scaled input must map to the original canvas center"
	)
	check(
		workspace.source_point(Vector2(720, 20)) == Vector2i(-1, -1),
		"Letterbox input must never reach game controls"
	)
	workspace.image_rect = Rect2(-240, -100, 2400, 1350)
	check(
		workspace.source_point(Vector2(960, 575)) == Vector2i(960, 540),
		"Panned and enlarged input must preserve original hit testing"
	)
	var inputs: Array = []
	workspace.input_requested.connect(func(args): inputs.append(args))
	var key := InputEventKey.new()
	key.keycode = KEY_SHIFT
	key.pressed = true
	workspace._gui_input(key)
	key.pressed = false
	workspace._gui_input(key)
	key.keycode = KEY_EQUAL
	key.pressed = true
	workspace._gui_input(key)
	check(
		inputs[0].key == 16 and inputs[0].pressed and not inputs[1].pressed,
		"Modifier down/up must use original Windows key values"
	)
	check(inputs[2].key == 187, "Punctuation shortcuts must use Windows virtual keys")
	workspace._release_keys()
	check(
		not inputs.back().pressed and workspace.held_keys.is_empty(),
		"Lost focus must release original held keys"
	)
	workspace.size = Vector2(1440, 900)
	workspace.set_world(world)
	check(workspace.minimap.visible, "A loaded world displays the native minimap")
	var initial_width: float = workspace.minimap.size.x
	workspace.minimap.expand_button.pressed.emit()
	check(workspace.minimap.size.x > initial_width, "Minimap expands within the available window")
	var targets: Array = []
	workspace.camera_requested.connect(func(coord): targets.append(coord))
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = (
		workspace.minimap.map.center_of(Vector2i(1, 0)) * workspace.minimap.map.zoom
		+ workspace.minimap.map.pan
	)
	workspace.minimap.map._gui_input(click)
	check(
		targets == [Vector2i(1, 0)],
		"Minimap click emits game-native coordinates without clicking controls underneath"
	)
	workspace.toggle_minimap()
	check(
		not workspace.minimap.visible,
		"The minimap toggle hides its controls as well as its drawing"
	)
	workspace.set_world(null)
	check(workspace.minimap.map.world == null, "Loading cannot retain the previous minimap world")
	workspace.free()
	var reports := preload("res://scripts/battle_reports.gd").new()
	root.add_child(reports)
	check(not reports.visible, "Battle reports open on request")
	var battle := {"sequence": 1, "round": 1, "x": 1, "y": 1, "summary": "Battle", "losses": []}
	reports.accept_feed({"epoch": "first", "observer": 0, "reports": [battle]})
	reports.accept_feed({"epoch": "first", "observer": 0, "reports": [battle]})
	check(reports.reports.size() == 1, "Report polling cannot duplicate a completed battle")
	reports.accept_feed({"epoch": "new-save", "observer": 1, "reports": []})
	check(
		reports.reports.is_empty() and not reports.details.text.contains("Hex (1,1)"),
		"Loading resets previous regime's reports and detail"
	)
	reports.free()
	print("Frontend checks: ", "PASS" if errors == 0 else "FAIL (%d)" % errors)
	quit(0 if errors == 0 else 1)

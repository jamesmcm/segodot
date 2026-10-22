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
	var fixture: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://../protocol/examples/snapshot.json"))
	var world := World.new()
	check(world.load_snapshot(fixture).is_empty(), "Protocol example must load")
	check(world.width == 3 and world.height == 2, "Dimensions must be counts, not upper bounds")
	check(world.units[Vector2i.ZERO][0].name == "Example formation", "Formation must be indexed by game coordinates")
	check(world.terrain_name(world.hexes[Vector2i(2, 0)]) == "Sea", "Remembered terrain must be preserved")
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
	check(not world.load_snapshot(bad).is_empty(), "Malformed coordinate types must be rejected without conversion errors")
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
	check(map.neighbor(Vector2i(35, 39), 1) == Vector2i(36, 39), "Odd-column NE stays in the same row")
	check(map.neighbor(Vector2i(35, 39), 4) == Vector2i(34, 40), "Odd-column SW is one row down")
	check(map.neighbor(Vector2i(34, 39), 4) == Vector2i(33, 39), "Even-column SW stays in the same row")
	for coord: Vector2i in world.hexes:
		check(map.coordinate_at(map.center_of(coord) * map.zoom + map.pan) == coord, "Picking must preserve game coordinates")
	var anchor := Vector2(350, 220)
	var before: Vector2 = (anchor - map.pan) / map.zoom
	map.zoom_at(anchor, 1.7)
	check(before.distance_to((anchor - map.pan) / map.zoom) < 0.001, "Wheel zoom must keep the cursor's world point fixed")
	map.free()
	var workspace := GameWorkspace.new()
	root.add_child(workspace)
	var image := Image.create(1920, 1080, false, Image.FORMAT_RGB8)
	workspace.texture = ImageTexture.create_from_image(image)
	# A fitted bitmap must preserve exact input coordinates, including letterboxing.
	workspace.image_rect = Rect2(0, 45, 1440, 810)
	check(workspace.source_point(Vector2(720, 450)) == Vector2i(960, 540), "Scaled input must map to the original canvas center")
	check(workspace.source_point(Vector2(720, 20)) == Vector2i(-1, -1), "Letterbox input must never reach game controls")
	workspace.image_rect = Rect2(-240, -100, 2400, 1350)
	check(workspace.source_point(Vector2(960, 575)) == Vector2i(960, 540), "Panned and enlarged input must preserve original hit testing")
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
	check(inputs[0].key == 16 and inputs[0].pressed and not inputs[1].pressed, "Modifier down/up must use original Windows key values")
	check(inputs[2].key == 187, "Punctuation shortcuts must use Windows virtual keys")
	workspace._release_keys()
	check(not inputs.back().pressed and workspace.held_keys.is_empty(), "Lost focus must release original held keys")
	workspace.free()
	print("Frontend checks: ", "PASS" if errors == 0 else "FAIL (%d)" % errors)
	quit(0 if errors == 0 else 1)

extends Control
signal hex_selected(coord: Vector2i)
signal hex_activated(coord: Vector2i)

const RADIUS := 64.0
const HEX_HEIGHT := 96.0
const COLUMN_STEP := 106.0
const INVALID := Vector2i(-1, -1)
var world: RefCounted
var pan := Vector2(70, 70)
var zoom := 1.0
var selected := INVALID
var dragging := false
var corners := PackedVector2Array()
var font: Font
var tiles: Dictionary = {}
var graphics_revision := ""
var move_mode := false
var navigation_keys: Dictionary = {}
var frame_when_visible := false
var terrain_renderer: ColorRect
const TerrainRenderer = preload("res://scripts/terrain_renderer.gd")

func _ready() -> void:
	terrain_renderer = TerrainRenderer.new()
	add_child(terrain_renderer)
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL
	focus_exited.connect(func(): navigation_keys.clear())
	font = ThemeDB.fallback_font
	corners = PackedVector2Array([Vector2(64, 0), Vector2(42, 48), Vector2(-42, 48), Vector2(-64, 0), Vector2(-42, -48), Vector2(42, -48)])
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	resized.connect(_frame_if_possible)
	visibility_changed.connect(func():
		if is_visible_in_tree(): call_deferred("_frame_if_possible"))

func set_world(value: RefCounted) -> void:
	var first: bool = world == null or world.data.map != value.data.map
	world = value
	var revision: String = str(value.data.get("graphics_revision", ""))
	if revision != graphics_revision:
		tiles.clear()
		graphics_revision = revision
	selected = INVALID
	if terrain_renderer.active: terrain_renderer.set_world(world, _terrain_color)
	if first:
		frame_when_visible = true
		_frame_if_possible()
	queue_redraw()

func accept_manifest(data: Dictionary, directory: String) -> String:
	if world == null or data.get("context", "") != world.data.get("context", ""):
		return ""
	var error: String = terrain_renderer.configure(data, directory)
	if error.is_empty(): terrain_renderer.set_world(world, _terrain_color)
	queue_redraw()
	return error

func center_of(coord: Vector2i) -> Vector2:
	return Vector2(coord.x * COLUMN_STEP, (coord.y + 0.5 * (coord.x & 1)) * HEX_HEIGHT)

func coordinate_at(point: Vector2) -> Vector2i:
	var local := (point - pan) / zoom
	var column := roundi(local.x / COLUMN_STEP)
	var best := INVALID
	var distance := INF
	for x in range(column - 1, column + 2):
		var row := roundi(local.y / HEX_HEIGHT - 0.5 * (x & 1))
		for y in range(row - 1, row + 2):
			var coord := Vector2i(x, y)
			var d := local.distance_squared_to(center_of(coord))
			if d < distance and Geometry2D.is_point_in_polygon(local - center_of(coord), corners):
				distance = d
				best = coord
	if world == null or not world.hexes.has(best):
		return INVALID
	return best

func frame_map() -> void:
	if world == null: return
	if not is_visible_in_tree() or size.x <= 0 or size.y <= 0:
		frame_when_visible = true
		return
	frame_when_visible = false
	var extent := Vector2((world.width - 1) * COLUMN_STEP + 2 * RADIUS, (world.height + 0.5) * HEX_HEIGHT)
	zoom = clampf(minf((size.x - 70) / extent.x, (size.y - 70) / extent.y), 0.025, 2.5)
	pan = (size - extent * zoom) / 2 + Vector2(RADIUS, HEX_HEIGHT / 2) * zoom
	queue_redraw()

func _frame_if_possible() -> void:
	if frame_when_visible and is_visible_in_tree() and size.x > 0 and size.y > 0: frame_map()
	else: queue_redraw()

func zoom_at(point: Vector2, factor: float) -> void:
	var previous := zoom
	zoom = clampf(zoom * factor, 0.025, 4.0)
	pan = point - (point - pan) * zoom / previous
	queue_redraw()

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.pressed: grab_focus()
		if event.button_index in [MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_RIGHT]:
			dragging = event.pressed
		elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_UP:
			zoom_at(event.position, 1.15)
		elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			zoom_at(event.position, 1.0 / 1.15)
		elif event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			selected = coordinate_at(event.position)
			if selected != INVALID:
				hex_selected.emit(selected)
				if move_mode:
					hex_activated.emit(selected)
			queue_redraw()
	elif event is InputEventMouseMotion and dragging:
		pan += event.relative
		queue_redraw()
	elif event is InputEventKey:
		if event.keycode in [KEY_W, KEY_A, KEY_S, KEY_D]:
			if event.pressed: navigation_keys[event.keycode] = true
			else: navigation_keys.erase(event.keycode)
			accept_event()
		elif event.pressed and event.keycode in [KEY_PLUS, KEY_EQUAL, KEY_KP_ADD, KEY_MINUS, KEY_KP_SUBTRACT]:
			zoom_at(size / 2, 1.15 if event.keycode in [KEY_PLUS, KEY_EQUAL, KEY_KP_ADD] else 1.0 / 1.15)
			accept_event()

func _process(delta: float) -> void:
	if not is_visible_in_tree() or navigation_keys.is_empty(): return
	var direction := Vector2(int(navigation_keys.has(KEY_D)) - int(navigation_keys.has(KEY_A)), int(navigation_keys.has(KEY_S)) - int(navigation_keys.has(KEY_W)))
	if direction != Vector2.ZERO:
		pan -= direction.normalized() * 800.0 * delta
		queue_redraw()

func _terrain_color(hex: Dictionary) -> Color:
	if hex.get("visibility") == "unknown":
		return Color("17212c")
	var name: String = world.terrain_name(hex).to_lower()
	var color := Color("8c8961")
	if "sea" in name or "ocean" in name or "water" in name or "lake" in name:
		color = Color("31556d")
	elif "mountain" in name or "volcan" in name:
		color = Color("777b82")
	elif "forest" in name or "jungle" in name:
		color = Color("3f6350")
	elif "hill" in name:
		color = Color("827359")
	elif "desert" in name or "sand" in name or "dune" in name:
		color = Color("b39a6b")
	elif "snow" in name or "ice" in name or "glacier" in name:
		color = Color("a4bcc2")
	elif "plain" in name or "grass" in name:
		color = Color("7a8b59")
	if hex.get("visibility") == "remembered":
		color = color.darkened(0.4)
	return color

func needed_tiles(limit: int = 32) -> Array:
	var result: Array = []
	if world == null or terrain_renderer.active:
		return result
	var viewport := Rect2(-pan / zoom, size / zoom).grow(RADIUS * 2)
	# Start near the center so the area under the cursor fills first.
	var center := coordinate_at(size / 2)
	var candidates: Array = []
	for coord: Vector2i in world.hexes:
		if not tiles.has(coord) and world.hexes[coord].visibility != "unknown" and viewport.has_point(center_of(coord)):
			candidates.append(coord)
	candidates.sort_custom(func(a: Vector2i, b: Vector2i): return a.distance_squared_to(center) < b.distance_squared_to(center))
	for coord: Vector2i in candidates.slice(0, limit):
		result.append({"x": coord.x, "y": coord.y})
	return result

func accept_tiles(data: Dictionary) -> String:
	if world == null or data.get("context", "") != world.data.get("context", ""):
		return ""
	if str(data.get("graphics_revision", "")) != graphics_revision:
		tiles.clear()
		graphics_revision = str(data.get("graphics_revision", ""))
	var image := Image.new()
	var error := image.load_png_from_buffer(Marshalls.base64_to_raw(data.get("png", "")))
	if error != OK:
		return "Cannot decode game map graphics: " + error_string(error)
	image.generate_mipmaps()
	var texture := ImageTexture.create_from_image(image)
	for tile: Dictionary in data.get("tiles", []):
		var rect: Array = tile.rect
		tiles[Vector2i(int(tile.x), int(tile.y))] = {"texture": texture, "rect": Rect2(rect[0], rect[1], rect[2], rect[3])}
	queue_redraw()
	return ""

func neighbor(coord: Vector2i, facing: int) -> Vector2i:
	# Game facings 1..6: N, NE, SE, S, SW, NW. Odd columns are lower.
	var offsets := [Vector2i(0, -1), Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1), Vector2i(-1, 1), Vector2i(-1, 0)]
	var offset: Vector2i = offsets[facing]
	if (coord.x & 1) == 0 and facing in [1, 2, 4, 5]:
		offset.y -= 1
	return coord + offset

func _draw() -> void:
	if not terrain_renderer.active: draw_rect(Rect2(Vector2.ZERO, size), Color("0c131c"))
	else: terrain_renderer.camera(pan, zoom, size)
	if world == null:
		draw_string(font, Vector2(42, 65), "Connect to Shadow Empire or open a recorded snapshot.", HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color("9caebe"))
		return
	draw_set_transform(pan, 0, Vector2.ONE * zoom)
	var viewport := Rect2(-pan / zoom, size / zoom).grow(RADIUS * 2)
	for coord: Vector2i in world.hexes:
		var center := center_of(coord)
		if not viewport.has_point(center):
			continue
		var hex: Dictionary = world.hexes[coord]
		var polygon := PackedVector2Array()
		for corner: Vector2 in corners:
			polygon.append(center + corner)
		if not terrain_renderer.active: draw_colored_polygon(polygon, _terrain_color(hex))
		polygon.append(polygon[0])
		if not terrain_renderer.active and tiles.has(coord):
			var tile: Dictionary = tiles[coord]
			draw_texture_rect_region(tile.texture, Rect2(center - Vector2(64, 48), Vector2(128, 96)), tile.rect)
			if coord == selected:
				draw_polyline(polygon, Color("ffdc82"), 2.0 / zoom, true)
			continue
		if zoom > 0.3:
			draw_polyline(polygon, Color(0.06, 0.09, 0.12, 0.35), 0.8 / zoom, true)
		if int(hex.get("regime", -1)) == int(world.data.player_regime) and hex.visibility != "unknown":
			for facing in range(6):
				var adjacent := neighbor(coord, facing)
				if world.data.map.get("wrap_x", false):
					adjacent.x = posmod(adjacent.x, world.width)
				if int(world.hexes.get(adjacent, {}).get("regime", -1)) != int(hex.regime):
					var edge := (facing + 4) % 6
					draw_line(center + corners[edge], center + corners[(edge + 1) % 6], world.regime_color(int(hex.regime)).lightened(0.2), 1.5 / zoom, true)
		for key: String in ["rivers", "roads"]:
			var edges: Array = hex.get(key, [])
			for facing in range(mini(6, edges.size())):
				if int(edges[facing]) < 0:
					continue
				var edge_center := (center + center_of(neighbor(coord, facing))) / 2
				draw_line(center, edge_center, Color("5d9eae") if key == "rivers" else Color("d6bb84"), 1.5 / zoom, true)
		if hex.has("location"):
			draw_circle(center + Vector2(0, -12), 3.5, Color("f0dba2"))
			if zoom > 0.75:
				draw_string(font, center + Vector2(14, -10), str(hex.location), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color("fff0cf"))
		if world.units.has(coord):
			var stack: Array = world.units[coord]
			var unit: Dictionary = stack[0]
			var rect := Rect2(center - Vector2(11, 7), Vector2(22, 14))
			draw_rect(rect, world.regime_color(int(unit.regime)).darkened(0.4))
			draw_rect(rect, Color("f1dfb3"), false, 1.2 / zoom)
			draw_string(font, center + Vector2(-8, 4), "HQ" if unit.get("is_hq", false) else "×", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color("fff0cf"))
			if stack.size() > 1:
				draw_string(font, center + Vector2(9, -6), str(stack.size()), HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color.WHITE)
		if coord == selected:
			draw_polyline(polygon, Color("ffdc82"), 3.0 / zoom, true)
	draw_set_transform(Vector2.ZERO)

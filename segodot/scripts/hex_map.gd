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
var overview := false
var camera_frame: Dictionary = {}
var navigation_keys: Dictionary = {}
var frame_when_visible := false
var terrain_renderer: ColorRect
const Chunk = preload("res://scripts/map_chunk.gd")
const Assets = preload("res://scripts/map_assets.gd")
var assets := Assets.new()
var overlay_root := Node2D.new()
var marker_layer := Node2D.new()
var detail_chunks: Array[Node2D] = []
var overlay_builds := 0
const TerrainRenderer = preload("res://scripts/terrain_renderer.gd")

func _ready() -> void:
	terrain_renderer = TerrainRenderer.new()
	add_child(terrain_renderer)
	add_child(overlay_root)
	add_child(marker_layer)
	marker_layer.draw.connect(_draw_markers)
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

func clear_world() -> void:
	world = null
	tiles.clear()
	selected = INVALID
	terrain_renderer.visible = false
	_rebuild_overlays()
	_update_camera()

func set_world(value: RefCounted) -> void:
	if world == value: return
	var first: bool = world == null or world.data.map != value.data.map
	world = value
	var revision: String = str(value.data.get("graphics_revision", ""))
	if revision != graphics_revision:
		tiles.clear()
		assets.counters.clear()
		graphics_revision = revision
	if first: selected = INVALID
	if terrain_renderer.active: terrain_renderer.set_world(world, _terrain_color)
	if first:
		frame_when_visible = true
		_frame_if_possible()
	_rebuild_overlays()
	_update_camera()

func accept_counters(data: Dictionary) -> String:
	if world == null or data.get("context", "") != world.data.get("context", "") or data.get("graphics_revision", "") != world.data.get("graphics_revision", ""): return ""
	var error: String = assets.accept_counters(data)
	if error.is_empty(): _rebuild_overlays()
	return error

func accept_manifest(data: Dictionary, directory: String) -> String:
	if world == null or data.get("context", "") != world.data.get("context", ""):
		return ""
	var error: String = terrain_renderer.configure(data, directory)
	if error.is_empty(): terrain_renderer.set_world(world, _terrain_color)
	assets.configure(data, terrain_renderer)
	_rebuild_overlays()
	_update_camera()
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
	zoom = clampf(minf((size.x - (6 if overview else 70)) / extent.x, (size.y - (6 if overview else 70)) / extent.y), 0.025, 2.5)
	pan = (size - extent * zoom) / 2 + Vector2(RADIUS, HEX_HEIGHT / 2) * zoom
	if overview: _rebuild_overlays()
	_update_camera()

func _frame_if_possible() -> void:
	if frame_when_visible and is_visible_in_tree() and size.x > 0 and size.y > 0: frame_map()
	else: _update_camera()

func zoom_at(point: Vector2, factor: float) -> void:
	var previous := zoom
	zoom = clampf(zoom * factor, 0.025, 4.0)
	pan = point - (point - pan) * zoom / previous
	_update_camera()

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.pressed: grab_focus()
		if overview and event.button_index != MOUSE_BUTTON_LEFT: return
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
			_update_camera()
	elif overview and event is InputEventMouseMotion:
		var hovered := coordinate_at(event.position)
		if hovered != INVALID:
			var hex: Dictionary = world.hexes[hovered]
			tooltip_text = "%s (%d, %d)\n%s · %s" % [str(hex.get("location", hex.get("name", "Hex"))), hovered.x, hovered.y, world.terrain_name(hex), world.regime_name(int(hex.regime))]
		else: tooltip_text = ""
		if (event.button_mask & MOUSE_BUTTON_MASK_LEFT) == 0: return
		var coord := coordinate_at(event.position)
		if coord != INVALID and coord != selected:
			selected = coord
			hex_selected.emit(coord)
	elif event is InputEventMouseMotion and dragging:
		pan += event.relative
		_update_camera()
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
		_update_camera()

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
	_rebuild_overlays()
	_update_camera()
	return ""

func neighbor(coord: Vector2i, facing: int) -> Vector2i:
	# Game facings 1..6: N, NE, SE, S, SW, NW. Odd columns are lower.
	var offsets := [Vector2i(0, -1), Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1), Vector2i(-1, 1), Vector2i(-1, 0)]
	var offset: Vector2i = offsets[facing]
	if (coord.x & 1) == 0 and facing in [1, 2, 4, 5]:
		offset.y -= 1
	return coord + offset

func _rebuild_overlays() -> void:
	for child in overlay_root.get_children():
		overlay_root.remove_child(child)
		child.queue_free()
	detail_chunks.clear()
	if world == null: return
	overlay_builds += 1
	var groups: Dictionary = {}
	for coord: Vector2i in world.hexes:
		var key := Vector2i(coord.x / 16, coord.y / 16)
		if not groups.has(key): groups[key] = []
		groups[key].append(coord)
	assets.build_transitions(self, groups, overlay_root)
	for key: Vector2i in groups:
		for detail in [false, true]:
			var chunk := Chunk.new()
			chunk.map = self
			chunk.detail = detail
			chunk.coordinates.assign(groups[key])
			overlay_root.add_child(chunk)
			if detail: detail_chunks.append(chunk)

func _update_camera() -> void:
	if terrain_renderer != null: terrain_renderer.camera(pan, zoom, size)
	overlay_root.position = pan
	overlay_root.scale = Vector2.ONE * zoom
	for chunk: Node2D in detail_chunks: chunk.visible = not overview and zoom > 0.45
	queue_redraw()
	marker_layer.queue_redraw()

func center_on(coord: Vector2i) -> void:
	pan = size / 2 - center_of(coord) * zoom
	_update_camera()

func _draw() -> void:
	if not terrain_renderer.active: draw_rect(Rect2(Vector2.ZERO, size), Color("0c131c"))
	if world == null:
		draw_string(font, Vector2(42, 65), "Connect to Shadow Empire or open a recorded snapshot.", HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color("9caebe"))
		return

func _draw_markers() -> void:
	if world == null: return
	if selected != INVALID and world.hexes.has(selected):
		var polygon := PackedVector2Array()
		for corner: Vector2 in corners: polygon.append((center_of(selected) + corner) * zoom + pan)
		polygon.append(polygon[0])
		marker_layer.draw_polyline(polygon, Color("ffdc82"), 2.0, true)

	if overview: _draw_camera()

func _draw_camera() -> void:
	var camera: Array = camera_frame.get("camera", [])
	var rect: Array = camera_frame.get("map_rect", [])
	if world == null or camera.size() != 3 or rect.size() != 4: return
	var level := clampi(int(camera[2]) + 1, 0, 2)
	var columns: float = float(rect[2]) / [27.0, 53.0, 106.0][level]
	var rows: float = float(rect[3]) / [24.0, 48.0, 96.0][level]
	var origin := Vector2(float(camera[0]) * COLUMN_STEP - 64, float(camera[1]) * HEX_HEIGHT - 48)
	var extent := Vector2(columns * COLUMN_STEP, rows * HEX_HEIGHT)
	var map_width: float = world.width * COLUMN_STEP
	for offset in [-map_width, 0.0, map_width] if world.data.map.get("wrap_x", false) else [0.0]:
		var view := Rect2((origin + Vector2(offset, 0)) * zoom + pan, extent * zoom)
		marker_layer.draw_rect(view, Color(1.0, 0.87, 0.5, 0.10))
		marker_layer.draw_rect(view, Color("ffe39a"), false, 1.5)

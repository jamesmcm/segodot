extends Control
signal hex_selected(coord: Vector2i)
signal hex_activated(coord: Vector2i)
signal hex_clicked(coord: Vector2i, button: int)
signal hex_hovered(coord: Vector2i)
signal path_changed(cost: int)

const RADIUS := 64.0
const HEX_HEIGHT := 96.0
const COLUMN_STEP := 106.0
const CHUNK_SIZE := 8
const INVALID := Vector2i(-1, -1)
var world: RefCounted
var wrap := false
var map_period := 0.0
var wrap_render := true
var pan := Vector2(70, 70)
var zoom := 1.0
var selected := INVALID
var selected_unit := -1
var dragging := false
var corners := PackedVector2Array()
var font: Font
var tiles: Dictionary = {}
var graphics_revision := ""
var move_mode := false
var gameplay_input := false
var wasd_panning := false
var drag_distance := 0.0
var native_view_rect := Rect2()
var overview := false
var fill_map := false
var layers: Dictionary = {}
var logistics_max := 1
var path_points: Array[Vector2i] = []
var path_groups: Array = []
var path_cost := -1
var movement_id := ""
var movement_cells: Dictionary = {}
var hover_coord := INVALID
var political := false
var city_labels := false
var label_locations: Array = []
var nation_centers: Dictionary = {}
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
var rendered_offsets: Array = []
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
	selected_unit = -1
	assets.counters.clear()
	assets.counter_revision = ""
	terrain_renderer.visible = false
	_rebuild_overlays()
	_update_camera()

func set_layers(value: Dictionary) -> void:
	var changed := JSON.stringify(value) != JSON.stringify(layers)
	layers = value.duplicate(true)
	if changed:
		if overlay_root != null:
			for child: Node in overlay_root.get_children(): child.queue_redraw()
		if marker_layer != null: marker_layer.queue_redraw()

func set_world(value: RefCounted) -> void:
	if world == value: return
	var first: bool = world == null or world.data.map != value.data.map or str(world.data.get("context", "")).get_slice(":", 0) != str(value.data.get("context", "")).get_slice(":", 0)
	world = value
	wrap = bool(world.data.map.get("wrap_x", false))
	map_period = float(world.width) * COLUMN_STEP if wrap else 0.0
	logistics_max = 1
	for h: Dictionary in world.hexes.values():
		logistics_max = maxi(logistics_max, int(h.get("logistics", 0)))
	label_locations.clear()
	nation_centers.clear()
	var counts: Dictionary = {}
	for coord: Vector2i in world.hexes:
		var hex: Dictionary = world.hexes[coord]
		if hex.visibility == "unknown": continue
		if hex.has("location"): label_locations.append({"coord": coord, "name": str(hex.location), "city": bool(hex.get("is_city", false))})
		var owner := int(hex.regime)
		if owner >= 0:
			nation_centers[owner] = nation_centers.get(owner, Vector2.ZERO) + center_of(coord)
			counts[owner] = int(counts.get(owner, 0)) + 1
	for owner: int in nation_centers: nation_centers[owner] /= counts[owner]
	label_locations.sort_custom(func(a, b): return int(a.city) > int(b.city))
	var best: Dictionary = {}
	var snapped: Dictionary = {}
	for coord: Vector2i in world.hexes:
		var hex: Dictionary = world.hexes[coord]
		var owner := int(hex.regime)
		if hex.visibility == "unknown" or not nation_centers.has(owner): continue
		var distance: float = center_of(coord).distance_squared_to(nation_centers[owner])
		if distance < float(best.get(owner, INF)):
			best[owner] = distance
			snapped[owner] = center_of(coord)
	nation_centers = snapped
	var revision: String = str(value.data.get("graphics_revision", ""))
	if revision != graphics_revision:
		tiles.clear()
		graphics_revision = revision
	# Keep the last complete counter atlas until its replacement arrives. A selection
	# revision does not remove formations; clearing here made every token flash.
	if first:
		assets.counters.clear()
		assets.counter_revision = ""
	assets.retain_counters(world)
	assets.configure_units(world)
	selected_unit = int(value.data.get("selected_unit", -1))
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

func set_asset_dir(directory: String) -> void:
	if terrain_renderer == null or directory.is_empty(): return
	terrain_renderer.asset_dir = directory
	assets.resolver = terrain_renderer

func accept_manifest(data: Dictionary, directory: String) -> String:
	if world == null or data.get("context", "") != world.data.get("context", ""):
		return ""
	var error: String = terrain_renderer.configure(data, directory)
	if error.is_empty(): terrain_renderer.set_world(world, _terrain_color)
	assets.configure(data, terrain_renderer)
	assets.configure_units(world)
	_rebuild_overlays()
	_update_camera()
	return error

func center_of(coord: Vector2i) -> Vector2:
	return Vector2(coord.x * COLUMN_STEP, (coord.y + 0.5 * (coord.x & 1)) * HEX_HEIGHT)

func coordinate_at(point: Vector2) -> Vector2i:
	var local := (point - pan) / zoom
	var repeat := wrap and wrap_render
	if repeat and map_period > 0.0: local.x = fposmod(local.x, map_period)
	var column := roundi(local.x / COLUMN_STEP)
	var best := INVALID
	var distance := INF
	for x in range(column - 1, column + 2):
		var pick_x := x
		if repeat and world != null: pick_x = posmod(x, world.width)
		var row := roundi(local.y / HEX_HEIGHT - 0.5 * (pick_x & 1))
		for y in range(row - 1, row + 2):
			var coord := Vector2i(pick_x, y)
			var center := Vector2(x * COLUMN_STEP, (y + 0.5 * (pick_x & 1)) * HEX_HEIGHT)
			var d := local.distance_squared_to(center)
			if d < distance and Geometry2D.is_point_in_polygon(local - center, corners):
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
	var fit_x := (size.x - (6 if overview else 70)) / extent.x
	var fit_y := (size.y - (6 if overview else 70)) / extent.y
	zoom = clampf(maxf(fit_x, fit_y) if fill_map else minf(fit_x, fit_y), 0.025, 2.5)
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
			if event.pressed:
				drag_distance = 0.0
			dragging = event.pressed
			if gameplay_input and not event.pressed and event.button_index == MOUSE_BUTTON_RIGHT and drag_distance < 5:
				var coord := coordinate_at(event.position)
				if coord != INVALID: hex_clicked.emit(coord, 2)
		elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_UP:
			zoom_at(event.position, 1.15)
		elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			zoom_at(event.position, 1.0 / 1.15)
		elif event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			selected = coordinate_at(event.position)
			if selected != INVALID:
				hex_selected.emit(selected)
				if gameplay_input: hex_clicked.emit(selected, 1)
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
		drag_distance += event.relative.length()
		pan += event.relative
		_update_camera()
	elif event is InputEventMouseMotion and gameplay_input:
		# Hovering drives the original pathfinding preview; the exact coordinate is sent to
		# the controller so costs and legality stay authoritative.
		var hovered := coordinate_at(event.position)
		hover_coord = hovered
		hex_hovered.emit(hovered)
		marker_layer.queue_redraw()
	elif event is InputEventKey:
		var pan_keys: Array = [KEY_UP, KEY_LEFT, KEY_DOWN, KEY_RIGHT]
		if not gameplay_input or wasd_panning: pan_keys += [KEY_W, KEY_A, KEY_S, KEY_D]
		if event.keycode in pan_keys:
			if event.pressed: navigation_keys[event.keycode] = true
			else: navigation_keys.erase(event.keycode)
			accept_event()
		elif event.pressed and event.keycode in [KEY_PLUS, KEY_EQUAL, KEY_KP_ADD, KEY_MINUS, KEY_KP_SUBTRACT]:
			zoom_at(size / 2, 1.15 if event.keycode in [KEY_PLUS, KEY_EQUAL, KEY_KP_ADD] else 1.0 / 1.15)
			accept_event()

func _process(delta: float) -> void:
	if not is_visible_in_tree() or navigation_keys.is_empty(): return
	var right := navigation_keys.has(KEY_RIGHT) or navigation_keys.has(KEY_D)
	var left := navigation_keys.has(KEY_LEFT) or navigation_keys.has(KEY_A)
	var down := navigation_keys.has(KEY_DOWN) or navigation_keys.has(KEY_S)
	var up := navigation_keys.has(KEY_UP) or navigation_keys.has(KEY_W)
	var direction := Vector2(int(right) - int(left), int(down) - int(up))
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
		if tiles.has(coord) or world.hexes[coord].visibility == "unknown": continue
		var c := center_of(coord)
		for offset: float in _offsets():
			if viewport.has_point(c + Vector2(offset, 0)):
				candidates.append(coord)
				break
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

func _offsets() -> Array:
	if wrap and wrap_render and map_period > 0.0:
		var offsets: Array = []
		var first := mini(-1, floori(-pan.x / zoom / map_period))
		var last := maxi(1, floori((size.x - pan.x) / zoom / map_period))
		for copy in range(first, last + 1): offsets.append(float(copy) * map_period)
		return offsets
	if wrap and wrap_render and map_period == 0.0: return [0.0]
	return [0.0]

func _nearest_wrapped(x: float) -> float:
	if not wrap or map_period <= 0.0: return x
	return fposmod(x, map_period)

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
	rendered_offsets.clear()
	if world == null: return
	overlay_builds += 1
	var groups: Dictionary = {}
	for coord: Vector2i in world.hexes:
		var key := Vector2i(coord.x / CHUNK_SIZE, coord.y / CHUNK_SIZE)
		if not groups.has(key): groups[key] = []
		groups[key].append(coord)
	rendered_offsets = _offsets()
	assets.build_transitions(self, groups, overlay_root, rendered_offsets)
	for offset: float in rendered_offsets:
		for key: Vector2i in groups:
			for detail in [false, true]:
				var chunk := Chunk.new()
				chunk.map = self
				chunk.detail = detail
				chunk.coordinates.assign(groups[key])
				chunk.position = Vector2(offset, 0)
				chunk.set_meta("bounds", chunk_bounds(key))
				chunk.set_meta("offset", offset)
				chunk.set_meta("detail", detail)
				overlay_root.add_child(chunk)
				if detail: detail_chunks.append(chunk)

func _update_camera() -> void:
	# Keep retained seam copies around the camera even after circling the planet.
	if wrap and wrap_render and map_period > 0.0:
		var center_x := (size.x / 2.0 - pan.x) / zoom
		pan.x += floorf(center_x / map_period) * map_period * zoom
		# Very wide/far-zoomed views can span more than the usual three copies.
		# Expand coverage only when needed; ordinary navigation retains its commands.
		if world != null and overlay_root.get_child_count() > 0:
			for offset: float in _offsets():
				if offset not in rendered_offsets:
					_rebuild_overlays()
					break
	if terrain_renderer != null:
		terrain_renderer.camera(pan, zoom, size)
		terrain_renderer.shader_material.set_shader_parameter("wrap_period", map_period if wrap_render else 0.0)
	overlay_root.position = pan
	overlay_root.scale = Vector2.ONE * zoom
	var view := Rect2(-pan / zoom, size / zoom)
	for chunk: Node2D in overlay_root.get_children():
		var offset := float(chunk.get_meta("offset", 0.0))
		var local_view := Rect2(view.position - Vector2(offset, 0), view.size)
		chunk.visible = chunk.get_meta("bounds", Rect2()).intersects(local_view)
		if chunk.get_meta("detail", false): chunk.visible = chunk.visible and not overview and zoom > 0.45
	queue_redraw()
	marker_layer.queue_redraw()

func chunk_bounds(key: Vector2i) -> Rect2:
	return Rect2(Vector2(key.x * CHUNK_SIZE * COLUMN_STEP, key.y * CHUNK_SIZE * HEX_HEIGHT) - Vector2(96, 96),
		Vector2(CHUNK_SIZE * COLUMN_STEP + 192, CHUNK_SIZE * HEX_HEIGHT + 240))

func center_on(coord: Vector2i) -> void:
	pan = size / 2 - center_of(coord) * zoom
	_update_camera()

func _draw() -> void:
	if not terrain_renderer.active: draw_rect(Rect2(Vector2.ZERO, size), Color("0c131c"))
	if world == null:
		draw_string(font, Vector2(42, 65), "Connect to Shadow Empire or open a recorded snapshot.", HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color("9caebe"))
		return

func set_path(data: Dictionary) -> void:
	path_points.clear()
	path_groups.clear()
	for item: Variant in data.get("path", []):
		if item is Array and item.size() == 2:
			path_points.append(Vector2i(int(item[0]), int(item[1])))
	for group: Variant in data.get("group_paths", []):
		var points: Array[Vector2i] = []
		if group is Array:
			for item: Variant in group:
				if item is Array and item.size() == 2: points.append(Vector2i(int(item[0]), int(item[1])))
		if points.size() > 1: path_groups.append(points)
	path_cost = int(data.get("cost", -1))
	var mouse: Variant = data.get("mouse_over", [])
	if mouse is Array and mouse.size() == 2:
		hover_coord = Vector2i(int(mouse[0]), int(mouse[1]))
	else:
		hover_coord = INVALID
	marker_layer.queue_redraw()
	path_changed.emit(path_cost)

func set_movement_field(data: Variant) -> void:
	if not data is Dictionary:
		if movement_id.is_empty(): return
		movement_id = ""
		movement_cells.clear()
		for child: Node2D in overlay_root.get_children(): child.queue_redraw()
		return
	if str(data.get("id", "")) == movement_id: return
	movement_id = str(data.get("id", ""))
	movement_cells.clear()
	for cell: Array in data.get("cells", []):
		if cell.size() >= 5:
			movement_cells[Vector2i(int(cell[0]), int(cell[1]))] = [int(cell[2]), Vector2i(int(cell[3]), int(cell[4])), int(cell[5]) if cell.size() > 5 else 0]
	for child: Node2D in overlay_root.get_children(): child.queue_redraw()

func preview_movement(coord: Vector2i) -> bool:
	if movement_id.is_empty(): return false
	path_points.clear()
	path_groups.clear()
	path_cost = -1
	hover_coord = coord
	var cell: Array = movement_cells.get(coord, [])
	if not cell.is_empty() and int(cell[0]) >= 0 and int(cell[0]) < 9999:
		path_cost = int(cell[0])
		var cursor := coord
		var seen: Dictionary = {}
		while movement_cells.has(cursor) and not seen.has(cursor):
			seen[cursor] = true
			path_points.append(cursor)
			cursor = movement_cells[cursor][1]
	marker_layer.queue_redraw()
	path_changed.emit(path_cost)
	return true

func clear_path() -> void:
	path_points.clear()
	path_groups.clear()
	path_cost = -1
	hover_coord = INVALID
	marker_layer.queue_redraw()
	path_changed.emit(-1)

func set_hover(coord: Vector2i) -> void:
	hover_coord = coord
	marker_layer.queue_redraw()

func _draw_path() -> void:
	_draw_path_line(path_points, Color.WHITE)
	for group: Array in path_groups:
		_draw_path_line(group, Color(1, 1, 1, 0.6))

func _path_facing(here: Vector2i, adjacent: Vector2i) -> int:
	for facing in range(6):
		var candidate := neighbor(here, facing)
		if wrap: candidate.x = posmod(candidate.x, world.width)
		if candidate == adjacent: return facing
	return -1

func _draw_path_line(points: Array, gold: Color) -> void:
	var count := points.size()
	if count < 2: return
	if assets.arrow_sheet != null and assets.arrow_cells.size() == 49:
		for index in range(count):
			var toward_destination := _path_facing(points[index], points[index - 1]) if index > 0 else -1
			var toward_origin := _path_facing(points[index], points[index + 1]) if index + 1 < count else -1
			var sprite := int(assets.arrow_cells[(toward_destination + 1) * 7 + toward_origin + 1]) - 1
			if sprite < 0: continue
			var source := Rect2((sprite % 6) * 128, (sprite / 6) * 96, 128, 96)
			for offset: float in _offsets():
				var at := (center_of(points[index]) - Vector2(64, 48)) * zoom + pan + Vector2(offset * zoom, 0)
				marker_layer.draw_texture_rect_region(assets.arrow_sheet, Rect2(at, Vector2(128, 96) * zoom), source, gold)
		return
	for offset: float in _offsets():
		var shift := Vector2(offset * zoom, 0)
		for index in range(count - 1):
			var here: Vector2 = center_of(points[index]) * zoom + pan + shift
			var prior: Vector2 = center_of(points[index + 1]) * zoom + pan + shift
			if wrap: prior.x = here.x + wrapf(prior.x - here.x, -map_period * zoom / 2.0, map_period * zoom / 2.0)
			marker_layer.draw_line(prior, here, Color(0.15, 0.1, 0.03, 0.8), maxf(4.0, 6.0 * zoom), true)
			marker_layer.draw_line(prior, here, gold, maxf(1.8, 2.6 * zoom), true)
			var direction: Vector2 = (here - prior).normalized()
			if direction != Vector2.ZERO:
				var side := Vector2(-direction.y, direction.x) * maxf(4.0, 6.0 * zoom)
				var tip: Vector2 = here - direction * maxf(12.0, 20.0 * zoom)
				marker_layer.draw_colored_polygon(PackedVector2Array([tip + direction * 8.0 * zoom, tip + side, tip - side]), gold)

func _draw_markers() -> void:
	if world == null or size.x < 16 or size.y < 16: return
	_draw_path()
	for offset: float in _offsets():
		var shift := Vector2(offset * zoom, 0)
		if hover_coord != INVALID and world.hexes.has(hover_coord):
			var hover_poly := PackedVector2Array()
			for corner: Vector2 in corners: hover_poly.append((center_of(hover_coord) + corner) * zoom + pan + shift)
			hover_poly.append(hover_poly[0])
			marker_layer.draw_polyline(hover_poly, Color(1.0, 0.88, 0.55, 0.85), 1.6, true)
		if selected != INVALID and world.hexes.has(selected):
			var polygon := PackedVector2Array()
			for corner: Vector2 in corners: polygon.append((center_of(selected) + corner) * zoom + pan + shift)
			polygon.append(polygon[0])
			marker_layer.draw_polyline(polygon, Color("ffdc82"), 2.0, true)

	var occupied: Array[Rect2] = []
	if city_labels:
		for offset: float in _offsets():
			var shift := Vector2(offset * zoom, 0)
			for location: Dictionary in label_locations:
				var point: Vector2 = center_of(location.coord) * zoom + pan + shift
				if not Rect2(Vector2.ZERO, size).grow(-8).has_point(point): continue
				marker_layer.draw_circle(point, 4.5 if location.city else 2.5, Color("ffe6a8"))
				marker_layer.draw_arc(point, 4.0, 0, TAU, 12, Color("21232c"), 1.5)
				var width: float = font.get_string_size(location.name, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
				var rect := Rect2(point + Vector2(6, -13), Vector2(width + 4, 15))
				var overlaps := false
				for prior: Rect2 in occupied:
					if prior.intersects(rect): overlaps = true; break
				if overlaps: continue
				occupied.append(rect)
				marker_layer.draw_string_outline(font, point + Vector2(6, -2), location.name, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, 4, Color("151c25"))
				marker_layer.draw_string(font, point + Vector2(6, -2), location.name, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color("fff0c8"))
	if political:
		for offset: float in _offsets():
			var shift := Vector2(offset * zoom, 0)
			for owner: int in nation_centers:
				var point: Vector2 = nation_centers[owner] * zoom + pan + shift
				if not Rect2(Vector2.ZERO, size).has_point(point): continue
				var name: String = world.regime_name(owner)
				var name_width: float = font.get_string_size(name, HORIZONTAL_ALIGNMENT_LEFT, -1, 17).x
				point.x -= name_width / 2
				var label_rect := Rect2(point + Vector2(-4, -16), Vector2(name_width + 8, 22))
				var blocked := false
				for prior: Rect2 in occupied:
					if prior.intersects(label_rect): blocked = true; break
				if blocked: continue
				occupied.append(label_rect)
				marker_layer.draw_string_outline(font, point, name, HORIZONTAL_ALIGNMENT_CENTER, -1, 17, 5, Color("15202b"))
				marker_layer.draw_string(font, point, name, HORIZONTAL_ALIGNMENT_CENTER, -1, 17, Color("fff0ce"))
	if overview: _draw_camera()

func _draw_camera() -> void:
	if native_view_rect.has_area():
		marker_layer.draw_rect(Rect2(native_view_rect.position * zoom + pan, native_view_rect.size * zoom), Color("ffe39a"), false, 1.5)
		return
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

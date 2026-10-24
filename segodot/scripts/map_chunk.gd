extends Node2D
## Retained world-space draw commands. Camera movement only changes the parent transform.
var map: Control
var coordinates: Array[Vector2i] = []
var detail := false
var builds := 0

func _draw() -> void:
	builds += 1
	var world: RefCounted = map.world
	if world == null: return
	var show_grid: bool = bool(map.layers.get("grid", true))
	var show_labels: bool = bool(map.layers.get("labels", true))
	var show_units: bool = bool(map.layers.get("units", true))
	var regime_colors: bool = bool(map.layers.get("regime_colors", false))
	var logistics_mode := int(map.layers.get("logistics", 0))
	for coord: Vector2i in coordinates:
		var hex: Dictionary = world.hexes[coord]
		if hex.visibility == "unknown": continue
		var center: Vector2 = map.center_of(coord)
		var polygon := PackedVector2Array()
		for corner: Vector2 in map.corners: polygon.append(center + corner)
		polygon.append(polygon[0])
		if detail:
			if map.political: continue
			if show_grid:
				draw_polyline(polygon, Color(0.06, 0.09, 0.12, 0.42 if regime_colors else 0.30), 0.8, true)
			if show_labels and hex.has("location"):
				draw_string_outline(map.font, center + Vector2(10, -18), str(hex.location), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, 4, Color("25251c"))
				draw_string(map.font, center + Vector2(10, -18), str(hex.location), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color("fff0cf"))
			continue
		if not map.terrain_renderer.active:
			draw_colored_polygon(polygon.slice(0, 6), map._terrain_color(hex))
			if map.tiles.has(coord):
				var tile: Dictionary = map.tiles[coord]
				draw_texture_rect_region(tile.texture, Rect2(center - Vector2(64, 48), Vector2(128, 96)), tile.rect)
		else:
			var shade := Color.WHITE if hex.visibility == "visible" else Color(0.6, 0.6, 0.6)
			map.assets.draw_terrain(self, hex, center, shade, map, coord)
		if not map.overview and map.movement_cells.has(coord):
			var shade_index := int(map.movement_cells[coord][2])
			if shade_index >= 0 and shade_index < map.assets.movement_shades.size():
				var movement_texture: Texture2D = map.assets.movement_shades[shade_index]
				if movement_texture != null: draw_texture_rect(movement_texture, Rect2(center - Vector2(64,48), Vector2(128,96)), false)
		var owner := int(hex.get("regime", -1))
		if (map.overview or map.political or regime_colors) and owner >= 0:
			var tint: Color = world.regime_color(owner)
			tint.a = 0.78 if map.political else (0.38 if map.overview else 0.30)
			draw_colored_polygon(polygon.slice(0, 6), tint)
		if owner >= 0:
			for facing in range(6):
				var adjacent: Vector2i = map.neighbor(coord, facing)
				if world.data.map.get("wrap_x", false): adjacent.x = posmod(adjacent.x, world.width)
				var other: Dictionary = world.hexes.get(adjacent, {})
				if other.get("visibility", "unknown") != "unknown" and int(other.get("regime", -1)) != owner:
					var edge := (facing + 4) % 6
					var width := maxf(2.6, 1.1 / map.zoom) if map.overview or map.political else 2.6
					var a: Vector2 = center + map.corners[edge]
					var b: Vector2 = center + map.corners[(edge + 1) % 6]
					draw_line(a, b, Color(0.03, 0.025, 0.02, 0.75), width + 1.6, true)
					draw_line(a, b, world.regime_color(owner).lightened(0.3), width, true)
		for key: String in ["rivers", "roads"]:
			var edges: Array = hex.get(key, [])
			if map.assets.draw_edges(self, key, edges, center, Color.WHITE): continue
			for facing in range(mini(6, edges.size())):
				if int(edges[facing]) < 0: continue
				var end: Vector2 = (center + map.center_of(map.neighbor(coord, facing))) / 2
				draw_line(center, end, Color("5d9eae") if key == "rivers" else Color("d6bb84"),
					maxf(2.4, 1.0 / map.zoom) if map.overview or map.political else 2.4, true)
		if logistics_mode > 0 and not map.overview:
			_draw_logistics(hex.get("logistics_overlay"), center, logistics_mode)
		if hex.has("location"):
			var radius: float = maxf(3.0, 1.4 / map.zoom) if map.overview else 3.0
			draw_rect(Rect2(center - Vector2.ONE * radius * 1.4, Vector2.ONE * radius * 2.8), Color("25251c"))
			draw_rect(Rect2(center - Vector2.ONE * radius, Vector2.ONE * radius * 2), Color("f0dba2"))
		if show_units and world.contacts.has(coord):
			var contact: Dictionary = world.contacts[coord]
			if map.assets.counters.has(int(contact.get("index", -1))):
				var enemy_counter: Dictionary = map.assets.counters[int(contact.index)]
				draw_texture_rect_region(enemy_counter.texture, Rect2(center - Vector2(40, 40), Vector2(80, 80)), enemy_counter.rect)
				if not contact.get("identified", false):
					draw_string_outline(map.font, center + Vector2(-4, 32), "?", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, 3, Color.BLACK)
					draw_string(map.font, center + Vector2(-4, 32), "?", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color.WHITE)
			else:
				var radius: float = maxf(8.0, 1.8 / map.zoom) if map.overview else 14.0
				draw_rect(Rect2(center - Vector2.ONE * radius, Vector2.ONE * radius * 2), Color("9e4137"))
				if not map.overview: draw_string(map.font, center + Vector2(-4, 5), "?", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color.WHITE)
		if show_units and world.units.has(coord):
			var stack: Array = world.units[coord]
			var unit: Dictionary = stack[0]
			for candidate: Dictionary in stack:
				if int(candidate.index) == map.selected_unit:
					unit = candidate
					break
			if map.overview:
				var radius: float = 1.8 / map.zoom
				draw_rect(Rect2(center - Vector2.ONE * radius, Vector2.ONE * radius * 2), world.regime_color(int(unit.regime)).lightened(0.5))
				continue
			if map.assets.counters.has(int(unit.index)):
				var counter: Dictionary = map.assets.counters[int(unit.index)]
				draw_texture_rect_region(counter.texture, Rect2(center - Vector2(40, 40), Vector2(80, 80)), counter.rect)
				if stack.size() > 1: draw_string(map.font, center + Vector2(30, -32), str(stack.size()), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color.WHITE)
				continue
			map.assets.draw_unit(self, unit, center, world)
			if stack.size() > 1: draw_string(map.font, center + Vector2(28, -30), str(stack.size()), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color.WHITE)

# Original DrawHex LIS geometry at the 128x96 source scale. Retained per chunk,
# so panning/hovering never rebuilds these routes or recomputes logistics.
func _draw_logistics(data: Variant, center: Vector2, mode: int) -> void:
	if not data is Dictionary: return
	var ends := [Vector2(0,-48), Vector2(51.2,-24), Vector2(51.2,24), Vector2(0,48), Vector2(-51.2,24), Vector2(-51.2,-24)]
	for route: Dictionary in data.get("routes", []):
		var direction := int(route.direction)
		var width := float(route.width) * 2.0
		var rgba: Array = route.color
		var color := Color(float(rgba[0])/255.0, float(rgba[1])/255.0, float(rgba[2])/255.0, float(rgba[3])/255.0)
		if direction == 6:
			if width > 0: draw_rect(Rect2(center - Vector2.ONE * width, Vector2.ONE * width * 2), color)
		else:
			var end: Vector2 = center + ends[direction]
			var organic_width: float = float(route.get("organic_width", 0)) * (1.0 / map.zoom if mode == 4 else 2.0)
			if organic_width > 0:
				var organic: Array = route.organic_color
				draw_dashed_line(center, end, Color(float(organic[0])/255.0, float(organic[1])/255.0, float(organic[2])/255.0), organic_width, 6.0, false)
			if width > 0: draw_line(center, end, color, width)
		var asset_width := float(route.get("asset_width", 0)) * 2.0
		if asset_width > 0:
			if direction == 6: draw_rect(Rect2(center - Vector2.ONE * asset_width, Vector2.ONE * asset_width * 2), Color8(225,130,225))
			else: draw_line(center, center + ends[direction], Color8(225,130,225), asset_width)
	if map.zoom < 0.4: return
	_draw_logistics_label(str(data.get("label", "")), center + Vector2(0, 16 if map.zoom >= 0.75 else 32), Color8(0,128,0) if mode == 1 else Color8(150,150,150))
	_draw_logistics_label(str(data.get("organic_label", "")), center - Vector2(0,16 if map.zoom >= 0.75 else 32), Color8(150,150,150))
	_draw_logistics_label(str(data.get("asset_label", "")), center - Vector2(0,4), Color8(50,0,50))

func _draw_logistics_label(label: String, at: Vector2, color: Color) -> void:
	if label.is_empty(): return
	var width: float = map.font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 20).x
	var origin := at + Vector2(-width/2.0, 7)
	draw_string(map.font, origin + Vector2.ONE * 2, label, HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color.BLACK)
	draw_string(map.font, origin, label, HORIZONTAL_ALIGNMENT_LEFT, -1, 20, color)

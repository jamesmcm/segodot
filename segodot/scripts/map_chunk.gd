extends Node2D
## Retained world-space draw commands. Camera movement only changes the parent transform.
var map: Control
var coordinates: Array[Vector2i] = []
var detail := false
var counters := false
var operational := false
var features := false
var builds := 0


func _draw() -> void:
	builds += 1
	var world: RefCounted = map.world
	if world == null:
		return
	var show_grid: bool = bool(map.layers.get("grid", true))
	var show_labels: bool = bool(map.layers.get("labels", true))
	var show_units: bool = bool(map.layers.get("units", true))
	var regime_colors: bool = bool(map.layers.get("regime_colors", false))
	var logistics_mode := int(map.layers.get("logistics", 0))
	for coord: Vector2i in coordinates:
		var hex: Dictionary = world.hexes[coord]
		if hex.visibility == "unknown":
			continue
		var center: Vector2 = map.center_of(coord)
		if counters:
			_draw_counters(world, coord, center, show_units)
			continue
		var polygon := PackedVector2Array()
		for corner: Vector2 in map.corners:
			polygon.append(center + corner)
		polygon.append(polygon[0])
		if operational:
			_draw_operational(hex, center, polygon)
			continue
		if features:
			_draw_features(hex, coord, center, logistics_mode)
			continue
		if detail:
			if map.political:
				continue
			if show_grid:
				if world.data.get("preview", false):
					draw_polyline(polygon, Color(1, 1, 1, 0.65), 1.4, true)
				else:
					draw_polyline(
						polygon, Color(0.06, 0.09, 0.12, 0.42 if regime_colors else 0.30), 0.8, true
					)
			if show_labels:
				_draw_generation_labels(hex, center)
			if show_labels and not str(hex.get("small_label", "")).is_empty():
				var lines: PackedStringArray = str(hex.small_label).to_upper().split("\n")
				var type := int(hex.get("small_label_type", 0))
				var offset := -24.0 if type / 10 == 1 else 24.0 if type / 10 == 2 else 0.0
				var palette := [
					Color.WHITE,
					Color("ff6464"),
					Color.GREEN,
					Color("32649b"),
					Color.YELLOW,
					Color.LIGHT_BLUE
				]
				var color: Color = palette[type % 10] if type % 10 < palette.size() else Color.WHITE
				for index in range(lines.size()):
					var extent: float = (
						map.font.get_string_size(lines[index], HORIZONTAL_ALIGNMENT_LEFT, -1, 22).x
					)
					var at := (
						center
						+ Vector2(-extent / 2, offset + (index - (lines.size() - 1) / 2.0) * 22 + 7)
					)
					draw_string_outline(
						map.font,
						at,
						lines[index],
						HORIZONTAL_ALIGNMENT_LEFT,
						-1,
						22,
						3,
						Color.BLACK
					)
					draw_string(
						map.font, at, lines[index], HORIZONTAL_ALIGNMENT_LEFT, -1, 22, color
					)
			elif show_labels and hex.has("location"):
				draw_string_outline(
					map.font,
					center + Vector2(10, -18),
					str(hex.location),
					HORIZONTAL_ALIGNMENT_LEFT,
					-1,
					14,
					4,
					Color("25251c")
				)
				draw_string(
					map.font,
					center + Vector2(10, -18),
					str(hex.location),
					HORIZONTAL_ALIGNMENT_LEFT,
					-1,
					14,
					Color("fff0cf")
				)
			continue
		if not map.terrain_renderer.active:
			draw_colored_polygon(polygon.slice(0, 6), map._terrain_color(hex))
			if map.tiles.has(coord):
				var tile: Dictionary = map.tiles[coord]
				draw_texture_rect_region(
					tile.texture, Rect2(center - Vector2(64, 48), Vector2(128, 96)), tile.rect
				)
		else:
			var shade := Color.WHITE if hex.visibility == "visible" else Color(0.6, 0.6, 0.6)
			map.assets.draw_terrain(self, hex, center, shade, map, coord)
		if not map.overview and map.movement_cells.has(coord):
			var shade_index := int(map.movement_cells[coord][2])
			if shade_index >= 0 and shade_index < map.assets.movement_shades.size():
				var movement_texture: Texture2D = map.assets.movement_shades[shade_index]
				if movement_texture != null:
					draw_texture_rect(
						movement_texture, Rect2(center - Vector2(64, 48), Vector2(128, 96)), false
					)
		var owner := int(hex.get("regime", -1))
		if (map.overview or map.political or regime_colors) and owner >= 0:
			var tint: Color = world.regime_color(owner)
			tint.a = 0.78 if map.political else (0.38 if map.overview else 0.30)
			draw_colored_polygon(polygon.slice(0, 6), tint)
		if owner >= 0:
			for facing in range(6):
				var adjacent: Vector2i = map.neighbor(coord, facing)
				if world.data.map.get("wrap_x", false):
					adjacent.x = posmod(adjacent.x, world.width)
				var other: Dictionary = world.hexes.get(adjacent, {})
				if (
					other.get("visibility", "unknown") != "unknown"
					and int(other.get("regime", -1)) != owner
				):
					var edge := (facing + 4) % 6
					var width := maxf(2.6, 1.1 / map.zoom) if map.overview or map.political else 2.6
					var a: Vector2 = center + map.corners[edge]
					var b: Vector2 = center + map.corners[(edge + 1) % 6]
					draw_line(a, b, Color(0.03, 0.025, 0.02, 0.75), width + 1.6, true)
					draw_line(a, b, world.regime_color(owner).lightened(0.3), width, true)
				elif (
					not map.overview
					and int(hex.get("zone", 0)) > 0
					and int(other.get("zone", 0)) > 0
					and int(other.zone) != int(hex.zone)
				):
					var borders: Array = (
						map.assets.zone_borders
						if owner == int(world.data.player_regime)
						else map.assets.foreign_zone_borders
					)
					if borders.size() == 6 and borders[facing] != null:
						draw_texture_rect(
							borders[facing],
							Rect2(center - Vector2(64, 48), Vector2(128, 96)),
							false
						)


func _draw_operational(hex: Dictionary, center: Vector2, polygon: PackedVector2Array) -> void:
	if (
		map.layers.get("logistics_range", false)
		and hex.has("operational_logistics")
		and not map.overview
	):
		var distance := int(hex.operational_logistics)
		var color := (
			Color(0, 1, 0, 0.1)
			if distance <= 50
			else (
				Color(1, 1, 0, 0.1)
				if distance <= 66.5
				else (
					Color(0, 1, 1, 0.1)
					if distance <= 83
					else Color(1, 0, 0, 0.1) if distance <= 100 else Color(0, 0, 0, 0.1)
				)
			)
		)
		if map.assets.operational_hex != null:
			draw_texture_rect(
				map.assets.operational_hex,
				Rect2(center - Vector2(64, 48), Vector2(128, 96)),
				false,
				color
			)
		else:
			draw_colored_polygon(polygon.slice(0, 6), color)


func _draw_features(hex: Dictionary, coord: Vector2i, center: Vector2, logistics_mode: int) -> void:
	for key: String in ["rivers", "roads"]:
		var edges: Array = hex.get(key, [])
		if map.assets.draw_edges(self, key, edges, center, Color.WHITE):
			continue
		for facing in range(mini(6, edges.size())):
			if (
				int(edges[facing]) < 0
				or map.assets.edges.get(key, {}).get(int(edges[facing]), {}).get(
					"transparent", false
				)
			):
				continue
			var end: Vector2 = (center + map.center_of(map.neighbor(coord, facing))) / 2
			draw_line(
				center,
				end,
				Color("5d9eae") if key == "rivers" else Color("d6bb84"),
				maxf(2.4, 1.0 / map.zoom) if map.overview or map.political else 2.4,
				true
			)
	if logistics_mode > 0 and not map.overview:
		_draw_logistics(hex.get("logistics_overlay"), center, logistics_mode)
	if not map.overview:
		for sprite: Dictionary in hex.get("map_sprites", []):
			var texture: Texture2D = map.assets.texture_for(str(sprite.path))
			if texture == null:
				continue
			var r: Array = sprite.source
			var c: Array = sprite.color
			draw_texture_rect_region(
				texture,
				Rect2(center - Vector2(64, 48), Vector2(128, 96)),
				Rect2(r[0], r[1], r[2], r[3]),
				Color(c[0], c[1], c[2], c[3])
			)
	if hex.has("location") and hex.get("map_sprites", []).is_empty():
		var radius: float = maxf(3.0, 1.4 / map.zoom) if map.overview else 3.0
		draw_rect(
			Rect2(center - Vector2.ONE * radius * 1.4, Vector2.ONE * radius * 2.8), Color("25251c")
		)
		draw_rect(Rect2(center - Vector2.ONE * radius, Vector2.ONE * radius * 2), Color("f0dba2"))


func _draw_counters(world: RefCounted, coord: Vector2i, center: Vector2, show_units: bool) -> void:
	if show_units and world.contacts.has(coord):
		var contact: Dictionary = world.contacts[coord]
		if map.assets.counters.has(int(contact.get("index", -1))):
			var enemy_counter: Dictionary = map.assets.counters[int(contact.index)]
			draw_texture_rect_region(
				enemy_counter.texture,
				Rect2(center - Vector2(36, 38), Vector2(80, 80)),
				enemy_counter.small_rect if map.zoom <= 0.5 else enemy_counter.rect
			)
		else:
			var radius: float = maxf(8.0, 1.8 / map.zoom) if map.overview else 14.0
			draw_rect(
				Rect2(center - Vector2.ONE * radius, Vector2.ONE * radius * 2), Color("9e4137")
			)
			if not map.overview:
				draw_string(
					map.font,
					center + Vector2(-4, 5),
					"?",
					HORIZONTAL_ALIGNMENT_LEFT,
					-1,
					16,
					Color.WHITE
				)
	if show_units and world.units.has(coord):
		var stack: Array = world.units[coord].duplicate()
		stack.sort_custom(
			func(a, b):
				if int(a.index) == int(b.index):
					return false
				if int(a.index) == map.selected_unit:
					return true
				if int(b.index) == map.selected_unit:
					return false
				return int(a.get("stack_order", a.index)) < int(b.get("stack_order", b.index))
		)
		if map.overview:
			var radius: float = 1.8 / map.zoom
			draw_rect(
				Rect2(center - Vector2.ONE * radius, Vector2.ONE * radius * 2),
				world.regime_color(int(stack[0].regime)).lightened(0.5)
			)
			return
		var depth := mini(3, stack.size() - 1)
		for layer in range(depth, -1, -1):
			var unit: Dictionary = stack[layer]
			var shift := Vector2(depth - 2 * layer, 2 * depth - 4 * layer)
			if map.zoom <= 0.5:
				shift = Vector2.ONE * (2 * depth - 4 * layer)
			var destination := Rect2(center - Vector2(36, 38) + shift, Vector2(80, 80))
			if map.assets.counters.has(int(unit.index)):
				var counter: Dictionary = map.assets.counters[int(unit.index)]
				draw_texture_rect_region(
					counter.texture,
					destination,
					counter.small_rect if map.zoom <= 0.5 else counter.rect
				)
				if map.zoom > 0.5 and int(unit.index) == map.selected_unit:
					draw_rect(Rect2(destination.position, Vector2(74, 74)), Color.WHITE, false, 3)
					draw_rect(
						Rect2(destination.position - Vector2.ONE, Vector2(76, 76)),
						Color.BLACK,
						false,
						1
					)
					draw_rect(
						Rect2(destination.position + Vector2(2, 2), Vector2(70, 70)),
						Color.GRAY,
						false,
						1
					)
			else:
				map.assets.draw_unit(self, unit, center + shift, world)


# Original DrawHex LIS geometry at the 128x96 source scale. Retained per chunk,
# so panning/hovering never rebuilds these routes or recomputes logistics.
func _draw_logistics(data: Variant, center: Vector2, mode: int) -> void:
	if not data is Dictionary:
		return
	var ends := [
		Vector2(0, -48),
		Vector2(51.2, -24),
		Vector2(51.2, 24),
		Vector2(0, 48),
		Vector2(-51.2, 24),
		Vector2(-51.2, -24)
	]
	for route: Dictionary in data.get("routes", []):
		var direction := int(route.direction)
		var width := float(route.width) * 2.0
		var rgba: Array = route.color
		var color := Color(
			float(rgba[0]) / 255.0,
			float(rgba[1]) / 255.0,
			float(rgba[2]) / 255.0,
			float(rgba[3]) / 255.0
		)
		if direction == 6:
			if width > 0:
				draw_rect(Rect2(center - Vector2.ONE * width, Vector2.ONE * width * 2), color)
		else:
			var end: Vector2 = center + ends[direction]
			var organic_width: float = (
				float(route.get("organic_width", 0)) * (1.0 / map.zoom if mode == 4 else 2.0)
			)
			if organic_width > 0:
				var organic: Array = route.organic_color
				draw_dashed_line(
					center,
					end,
					Color(
						float(organic[0]) / 255.0,
						float(organic[1]) / 255.0,
						float(organic[2]) / 255.0
					),
					organic_width,
					6.0,
					false
				)
			if width > 0:
				draw_line(center, end, color, width)
		var asset_width := float(route.get("asset_width", 0)) * 2.0
		if asset_width > 0:
			if direction == 6:
				draw_rect(
					Rect2(center - Vector2.ONE * asset_width, Vector2.ONE * asset_width * 2),
					Color8(225, 130, 225)
				)
			else:
				draw_line(center, center + ends[direction], Color8(225, 130, 225), asset_width)
	if map.zoom < 0.4:
		return
	_draw_logistics_label(
		str(data.get("label", "")),
		center + Vector2(0, 16 if map.zoom >= 0.75 else 32),
		Color8(0, 128, 0) if mode == 1 else Color8(150, 150, 150)
	)
	_draw_logistics_label(
		str(data.get("organic_label", "")),
		center - Vector2(0, 16 if map.zoom >= 0.75 else 32),
		Color8(150, 150, 150)
	)
	_draw_logistics_label(
		str(data.get("asset_label", "")), center - Vector2(0, 4), Color8(50, 0, 50)
	)


func _draw_generation_labels(hex: Dictionary, center: Vector2) -> void:
	var palette := [
		Color.TRANSPARENT, Color.WHITE, Color("96c8ff"), Color.BLACK, Color.RED, Color.YELLOW
	]
	for label: Dictionary in hex.get("generation_labels", []):
		var type := int(label.get("type", 0))
		if type < 1 or type > 10:
			continue
		var color: Color = palette[(type - 1) % 5 + 1]
		var text := str(label.get("text", "")).to_upper()
		var row := int(label.get("row", 0))
		if type <= 5:
			for index in range(mini(5, text.length())):
				var at := center - Vector2(64, 48) + Vector2(14 + index * 20, 36 + row * 48)
				draw_string(
					map.generation_font,
					at + Vector2(2, 2),
					text[index],
					HORIZONTAL_ALIGNMENT_LEFT,
					-1,
					24,
					Color(0, 0, 0, 0.66)
				)
				draw_string(
					map.generation_font, at, text[index], HORIZONTAL_ALIGNMENT_LEFT, -1, 24, color
				)
		else:
			var letter := text.left(1)
			var width: float = (
				map.generation_font.get_string_size(letter, HORIZONTAL_ALIGNMENT_LEFT, -1, 32).x
			)
			var at := center + Vector2(-width / 2, -8 + row * 48)
			draw_string(
				map.generation_font,
				at + Vector2(2, 2),
				letter,
				HORIZONTAL_ALIGNMENT_LEFT,
				-1,
				32,
				Color(0, 0, 0, 0.66)
			)
			draw_string(map.generation_font, at, letter, HORIZONTAL_ALIGNMENT_LEFT, -1, 32, color)


func _draw_logistics_label(label: String, at: Vector2, color: Color) -> void:
	if label.is_empty():
		return
	var width: float = map.font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 20).x
	var origin := at + Vector2(-width / 2.0, 7)
	draw_string(
		map.font, origin + Vector2.ONE * 2, label, HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color.BLACK
	)
	draw_string(map.font, origin, label, HORIZONTAL_ALIGNMENT_LEFT, -1, 20, color)

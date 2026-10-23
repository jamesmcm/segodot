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
	for coord: Vector2i in coordinates:
		var hex: Dictionary = world.hexes[coord]
		if hex.visibility == "unknown": continue
		var center: Vector2 = map.center_of(coord)
		var polygon := PackedVector2Array()
		for corner: Vector2 in map.corners: polygon.append(center + corner)
		polygon.append(polygon[0])
		if detail:
			draw_polyline(polygon, Color(0.06, 0.09, 0.12, 0.35), 0.8, true)
			if hex.has("location"):
				draw_string_outline(map.font, center + Vector2(10, -18), str(hex.location), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, 4, Color("25251c"))
				draw_string(map.font, center + Vector2(10, -18), str(hex.location), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color("fff0cf"))
			continue
		if not map.terrain_renderer.active:
			draw_colored_polygon(polygon.slice(0, 6), map._terrain_color(hex))
			if map.tiles.has(coord):
				var tile: Dictionary = map.tiles[coord]
				draw_texture_rect_region(tile.texture, Rect2(center - Vector2(64, 48), Vector2(128, 96)), tile.rect)
				continue
		var shade := Color.WHITE if hex.visibility == "visible" else Color(0.6, 0.6, 0.6)
		map.assets.draw_terrain(self, hex, center, shade, map, coord)
		var owner := int(hex.get("regime", -1))
		if map.overview and owner >= 0:
			var tint: Color = world.regime_color(owner)
			tint.a = 0.3
			draw_colored_polygon(polygon.slice(0, 6), tint)
		if owner >= 0:
			for facing in range(6):
				var adjacent: Vector2i = map.neighbor(coord, facing)
				if world.data.map.get("wrap_x", false): adjacent.x = posmod(adjacent.x, world.width)
				var other: Dictionary = world.hexes.get(adjacent, {})
				if other.get("visibility", "unknown") != "unknown" and int(other.get("regime", -1)) != owner:
					var edge := (facing + 4) % 6
					draw_line(center + map.corners[edge], center + map.corners[(edge + 1) % 6], world.regime_color(owner).lightened(0.25), (maxf(2.4, 1.0 / map.zoom) if map.overview else 2.4), true)
		for key: String in ["rivers", "roads"]:
			var edges: Array = hex.get(key, [])
			if map.assets.draw_edges(self, key, edges, center, shade): continue
			for facing in range(mini(6, edges.size())):
				if int(edges[facing]) < 0: continue
				var end: Vector2 = (center + map.center_of(map.neighbor(coord, facing))) / 2
				draw_line(center, end, Color("5d9eae") if key == "rivers" else Color("d6bb84"), (maxf(2.4, 1.0 / map.zoom) if map.overview else 2.4), true)
		if hex.has("location"):
			var radius: float = maxf(3.0, 1.4 / map.zoom) if map.overview else 3.0
			draw_rect(Rect2(center - Vector2.ONE * radius * 1.4, Vector2.ONE * radius * 2.8), Color("25251c"))
			draw_rect(Rect2(center - Vector2.ONE * radius, Vector2.ONE * radius * 2), Color("f0dba2"))
		if world.contacts.has(coord):
			var radius: float = maxf(8.0, 1.8 / map.zoom) if map.overview else 14.0
			draw_rect(Rect2(center - Vector2.ONE * radius, Vector2.ONE * radius * 2), Color("9e4137"))
			if not map.overview: draw_string(map.font, center + Vector2(-4, 5), "?", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color.WHITE)
		if world.units.has(coord):
			var stack: Array = world.units[coord]
			var unit: Dictionary = stack[0]
			if map.overview:
				var radius: float = 1.8 / map.zoom
				draw_rect(Rect2(center - Vector2.ONE * radius, Vector2.ONE * radius * 2), world.regime_color(int(unit.regime)).lightened(0.5))
				continue
			if map.assets.counters.has(int(unit.index)):
				var counter: Dictionary = map.assets.counters[int(unit.index)]
				draw_texture_rect_region(counter.texture, Rect2(center - Vector2(40, 40), Vector2(80, 80)), counter.rect)
				if stack.size() > 1: draw_string(map.font, center + Vector2(30, -32), str(stack.size()), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color.WHITE)
				continue
			var rect := Rect2(center - Vector2(20, 13), Vector2(40, 26))
			draw_rect(rect, world.regime_color(int(unit.regime)).darkened(0.45))
			draw_rect(rect, Color("f1dfb3"), false, 1.2)
			draw_string(map.font, center + Vector2(-12, 5), "HQ" if unit.get("is_hq", false) else "×", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color("fff0cf"))
			if stack.size() > 1: draw_string(map.font, center + Vector2(14, -10), str(stack.size()), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color.WHITE)

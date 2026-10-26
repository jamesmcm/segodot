@static_unload extends RefCounted
## Source sprite sheets are loaded once and shared by native/strategic maps.
const TRANSITION_SHADER = preload("res://shaders/terrain_transition.gdshader")
const Patches = preload("res://scripts/terrain_patches.gd")
static var textures: Dictionary = {}
static var counter_atlases: Dictionary = {}
var terrains: Dictionary = {}
var transition_materials: Dictionary = {}
var edges: Dictionary = {}
var counters: Dictionary = {}
var counter_revision := ""
var unit_sprites: Dictionary = {}
var history_textures: Array[ImageTexture] = []
var sheet_cells: Array = []
var resolver: Control
var arrow_sheet: Texture2D
var arrow_cells: Array = []
var movement_shades: Array[Texture2D] = []
var zone_borders: Array[Texture2D] = []
var foreign_zone_borders: Array[Texture2D] = []
var history_attacks: Array[Texture2D] = []
var history_target: Texture2D
var operational_hex: Texture2D


func accept_history(data: Dictionary) -> String:
	var atlases: Array = data.get("atlases", [])
	history_textures.resize(atlases.size())
	for index in range(atlases.size()):
		var atlas: Dictionary = atlases[index]
		var path := str(atlas.get("rgba_path", ""))
		var width := int(atlas.get("width", 0))
		var height := int(atlas.get("height", 0))
		if (
			resolver == null
			or not path.begins_with("segodot-cache/history-")
			or not path.ends_with(".rgba")
			or width < 1
			or height < 1
			or width > 4096
			or height > 16384
		):
			return "Invalid history atlas."
		var bytes := FileAccess.get_file_as_bytes(resolver._resolve(path))
		if bytes.size() != width * height * 4:
			return "Incomplete history atlas."
		var image := Image.create_from_data(width, height, false, Image.FORMAT_RGBA8, bytes)
		var texture: ImageTexture = history_textures[index]
		if texture != null and texture.get_width() == width and texture.get_height() == height:
			texture.update(image)
		else:
			history_textures[index] = ImageTexture.create_from_image(image)
	return ""


func retain_counters(world: RefCounted) -> void:
	var visible: Dictionary = {}
	for stack: Array in world.units.values():
		for unit: Dictionary in stack:
			visible[int(unit.index)] = true
	for contact: Dictionary in world.contacts.values():
		visible[int(contact.get("index", -1))] = true
	for unit: int in counters.keys():
		if not visible.has(unit):
			counters.erase(unit)


func configure_units(world: RefCounted) -> void:
	if resolver == null or world == null:
		return
	unit_sprites.clear()
	for stack: Array in world.units.values():
		for unit: Dictionary in stack:
			var texture := texture_for(str(unit.get("sprite_path", "")))
			if texture != null:
				unit_sprites[int(unit.index)] = texture


func draw_unit(canvas: CanvasItem, unit: Dictionary, center: Vector2, world: RefCounted) -> void:
	var rect := Rect2(center - Vector2(34, 32), Vector2(68, 64))
	var color: Color = world.regime_color(int(unit.regime))
	canvas.draw_rect(Rect2(rect.position + Vector2(3, 4), rect.size), Color(0, 0, 0, 0.65))
	canvas.draw_rect(rect, color.darkened(0.3))
	canvas.draw_rect(rect, Color("d3c6a4"), false, 1.5)
	if unit_sprites.has(int(unit.index)):
		var texture: Texture2D = unit_sprites[int(unit.index)]
		canvas.draw_texture_rect(texture, Rect2(center - Vector2(24, 25), Vector2(48, 42)), false)
	else:
		canvas.draw_string(
			ThemeDB.fallback_font,
			center + Vector2(-15, 4),
			"HQ" if unit.get("is_hq", false) else "×",
			HORIZONTAL_ALIGNMENT_LEFT,
			-1,
			24,
			Color("fff0cf")
		)
	var ap: int = clampi(int(unit.get("ap", 0)), 0, 100)
	canvas.draw_rect(Rect2(center + Vector2(-29, 21), Vector2(58, 5)), Color("101820"))
	canvas.draw_rect(Rect2(center + Vector2(-29, 21), Vector2(58 * ap / 100.0, 5)), Color("a8c96a"))


func known_counter_assets() -> Dictionary:
	var known: Dictionary = {}
	for unit: int in counters:
		if counters[unit].has("asset_id"):
			known[str(unit)] = counters[unit].get("generation", counters[unit].asset_id)
	return known


func accept_counters(data: Dictionary) -> String:
	var entries: Array = data.get("counters", [])
	var partial := bool(data.get("partial", false))
	var next: Dictionary = counters.duplicate() if partial else {}
	if not entries.is_empty():
		var png := str(data.get("png", ""))
		var raw_path := str(data.get("rgba_path", ""))
		if png.is_empty() and raw_path.is_empty():
			return "Cannot decode empty formation graphics."
		var key := (
			str(data.get("asset_id", ""))
			if not raw_path.is_empty()
			else png.sha256_text() + ":" + str(hash(entries))
		)
		var patch: Dictionary = counter_atlases.get(key, {})
		if patch.is_empty():
			var image: Image
			if not raw_path.is_empty():
				if (
					resolver == null
					or not raw_path.begins_with("segodot-cache/counters-")
					or not raw_path.ends_with(".rgba")
					or raw_path.contains("..")
				):
					return "Invalid counter graphics path."
				var width := int(data.get("width", 0))
				var height := int(data.get("height", 0))
				var bytes := FileAccess.get_file_as_bytes(resolver._resolve(raw_path))
				if (
					width < 1
					or height < 1
					or width > 4096
					or height > 16384
					or bytes.size() != width * height * 4
				):
					return "Invalid counter graphics size."
				image = Image.create_from_data(width, height, false, Image.FORMAT_RGBA8, bytes)
			else:
				image = Image.new()
				var error := image.load_png_from_buffer(Marshalls.base64_to_raw(png))
				if error != OK:
					return "Cannot decode formation graphics: " + error_string(error)
			for counter: Dictionary in entries:
				var r: Array = counter.rect
				var small: Array = counter.get("small_rect", r)
				var large_rect := Rect2i(int(r[0]), int(r[1]), int(r[2]), int(r[3]))
				var small_rect := Rect2i(int(small[0]), int(small[1]), int(small[2]), int(small[3]))
				var bounds := large_rect.merge(small_rect)
				if not Rect2i(Vector2i.ZERO, image.get_size()).encloses(bounds):
					return "Counter source region exceeds its image."
				var tile := image.get_region(bounds)
				tile.generate_mipmaps()
				# Keep exact original pixels, but upload just this counter when it changes.
				# A move must not regenerate/upload the whole 16 MiB atlas.
				large_rect.position -= bounds.position
				small_rect.position -= bounds.position
				patch[int(counter.unit)] = {
					"texture": ImageTexture.create_from_image(tile),
					"rect": Rect2(large_rect),
					"small_rect": Rect2(small_rect),
					"asset_id": str(counter.get("asset_id", key + ":" + str(counter.unit))),
					"generation":
					counter.get(
						"generation", counter.get("asset_id", key + ":" + str(counter.unit))
					)
				}
			if counter_atlases.size() >= 2:
				counter_atlases.erase(counter_atlases.keys()[0])
			counter_atlases[key] = patch
		for unit: int in patch:
			next[unit] = patch[unit]
	if partial:
		var members: Dictionary = {}
		for unit in data.get("members", []):
			members[int(unit)] = true
		for unit: int in next.keys():
			if not members.has(unit):
				next.erase(unit)
	counters = next
	counter_revision = str(data.get("graphics_revision", ""))
	return ""


func texture_for(relative: String) -> Texture2D:
	if resolver == null or relative.is_empty() or relative.to_lower().ends_with("/trans.bmp"):
		return null
	var path: String = resolver._resolve(relative)
	if path.is_empty():
		return null
	if not textures.has(path):
		var image := Image.load_from_file(path)
		if image == null or image.is_empty():
			return null
		image.convert(Image.FORMAT_RGBA8)
		image.generate_mipmaps()
		textures[path] = ImageTexture.create_from_image(image)
	return textures[path]


func configure(manifest: Dictionary, renderer: Control) -> void:
	resolver = renderer
	history_attacks.clear()
	for path: String in manifest.get("history_attacks", []):
		history_attacks.append(texture_for(path))
	history_target = texture_for(str(manifest.get("history_target", "")))
	zone_borders.clear()
	foreign_zone_borders.clear()
	for path: String in manifest.get("zone_borders", []):
		zone_borders.append(texture_for(path))
	for path: String in manifest.get("foreign_zone_borders", []):
		foreign_zone_borders.append(texture_for(path))
	operational_hex = texture_for(str(manifest.get("operational_hex", "")))
	arrow_sheet = texture_for(str(manifest.get("arrow_sheet", "")))
	arrow_cells = manifest.get("arrow_cells", [])
	movement_shades.clear()
	for path: String in manifest.get("movement_shades", []):
		movement_shades.append(texture_for(path))
	terrains.clear()
	transition_materials.clear()
	edges.clear()
	sheet_cells = manifest.get("sheet_cells", [])
	for terrain: Dictionary in manifest.get("terrains", []):
		var sprites: Array = []
		for path: String in terrain.get("sprites", []):
			sprites.append(texture_for(path))
		var definition := terrain.duplicate()
		definition["sprites"] = sprites
		definition["pre_hex_texture"] = texture_for(str(terrain.get("pre_hex", "")))
		definition["sheet"] = (
			texture_for(str(terrain.get("border_sheet", "")))
			if terrain.get("use_sheet", false)
			else null
		)
		terrains[int(terrain.index)] = definition
		if terrain.get("use_border", false):
			var source := texture_for(str(terrain.get("texture", "")))
			if source != null and definition.sheet != null:
				var shader := ShaderMaterial.new()
				shader.shader = TRANSITION_SHADER
				shader.set_shader_parameter("terrain_texture", source)
				var effect := Color(1, 1, 1, 0)
				for rule: Dictionary in manifest.get("effects", []):
					if not str(terrain.get("texture_key", "")).to_lower().contains(str(rule.match)):
						continue
					if rule.mode == "gray":
						var strength := float(rule.strength)
						effect.a = 1.0 if strength < 1 or strength >= 255 else strength / 255.0
					else:
						var a: Array = rule["from"]
						var b: Array = rule["to"]
						effect.r *= float(b[0]) / maxf(1, float(a[0]))
						effect.g *= float(b[1]) / maxf(1, float(a[1]))
						effect.b *= float(b[2]) / maxf(1, float(a[2]))
				shader.set_shader_parameter("effect", effect)
				transition_materials[int(terrain.index)] = shader
	for key: String in ["roads", "rivers"]:
		var types: Dictionary = {}
		for entry: Dictionary in manifest.get(key, []):
			var sprites: Array[Texture2D] = []
			var layer_sprites: Array[Texture2D] = []
			for path: String in entry.get("sprites", []):
				sprites.append(texture_for(path))
			for path: String in entry.get("layer_sprites", []):
				layer_sprites.append(texture_for(path))
			types[int(entry.index)] = {
				"texture": texture_for(str(entry.get("sheet", ""))),
				"category": int(entry.get("category", -1)),
				"transparent": bool(entry.get("transparent", false)),
				"sprites": sprites,
				"layer_sprites": layer_sprites,
				"snake_mode": bool(entry.get("snake_mode", false))
			}
		edges[key] = types


func adjacent_hex(map: Control, coord: Vector2i, facing: int) -> Dictionary:
	var adjacent: Vector2i = map.neighbor(coord, facing)
	if map.world.data.map.get("wrap_x", false):
		adjacent.x = posmod(adjacent.x, map.world.width)
	return map.world.hexes.get(adjacent, {})


func draw_terrain(
	canvas: CanvasItem,
	hex: Dictionary,
	center: Vector2,
	shade: Color,
	map: Control,
	coord: Vector2i
) -> void:
	var terrain: Dictionary = terrains.get(int(hex.terrain), {})
	if terrain.get("transparent", false):
		return
	if (
		terrain.get("pre_hex_texture") != null
		and (
			not terrain.get("use_texture", false)
			or terrain.get("regular_pre_hex", false)
			or int(terrain.get("z", 0)) >= 899
		)
	):
		canvas.draw_texture_rect_region(
			terrain.pre_hex_texture,
			Rect2(center - Vector2(64, 48), Vector2(128, 96)),
			Rect2(0, 0, 128, 96),
			shade
		)
	if (
		terrain.get("interior", false)
		and terrain.get("sheet") != null
		and not terrain.get("use_border", false)
		and sheet_cells.size() == 64
	):
		var mask := 0
		for facing in range(6):
			var adjacent := adjacent_hex(map, coord, facing)
			var other := int(adjacent.get("terrain", -1))
			if (
				other < 0
				or other == int(hex.terrain)
				or (
					other in terrain.get("overrides", [])
					and (
						int(terrain.get("extra_exterior", -1)) < 0
						or terrain.get("extra_same", false)
					)
				)
			):
				mask |= 1 << facing
		var cell: Array = sheet_cells[mask]
		canvas.draw_texture_rect_region(
			terrain.sheet,
			Rect2(center - Vector2(64, 48), Vector2(128, 96)),
			Rect2(int(cell[0]) * 128, int(cell[1]) * 96, 128, 96),
			shade
		)
		return
	var sprites: Array = terrain.get("sprites", [])
	var index := int(hex.get("sprite", -1))
	if index < 0 or index >= sprites.size() or sprites[index] == null:
		return
	var texture: Texture2D = sprites[index]
	canvas.draw_texture_rect_region(
		texture, Rect2(center - Vector2(64, 48), Vector2(128, 96)), Rect2(0, 0, 128, 96), shade
	)


func build_transitions(
	map: Control, groups: Dictionary, parent: Node2D, offsets: Array = [0.0]
) -> void:
	if not map.terrain_renderer.active or sheet_cells.size() != 64:
		return
	for material: ShaderMaterial in transition_materials.values():
		material.set_shader_parameter("wrap_period", map.map_period if map.wrap else 0.0)
	var order: Array = transition_materials.keys()
	order.sort_custom(
		func(a, b): return int(terrains[a].get("z", 0)) < int(terrains[b].get("z", 0))
	)
	# Compute from fog-filtered presentation data. Unknown neighbors never disclose terrain.
	var batches: Dictionary = {}
	for group: Vector2i in groups:
		batches[group] = {}
		for coord: Vector2i in groups[group]:
			var hex: Dictionary = map.world.hexes[coord]
			if hex.visibility == "unknown":
				continue
			var own: Dictionary = terrains.get(int(hex.terrain), {})
			var own_border: Dictionary = terrains.get(int(own.get("border_type", -1)), {})
			var masks: Dictionary = {}
			for facing in range(6):
				var other := adjacent_hex(map, coord, facing)
				if other.get("visibility", "unknown") == "unknown":
					continue
				var terrain: Dictionary = terrains.get(int(other.get("terrain", -1)), {})
				var border := int(terrain.get("border_type", -1))
				if (
					not transition_materials.has(border)
					or border == int(own.get("border_type", -1))
				):
					continue
				var candidate: Dictionary = terrains[border]
				if candidate.get("transparent", false):
					continue
				if (
					terrain.get("border_own_z", false)
					and int(terrain.get("z", 0)) <= int(own.get("z", 0))
					and int(hex.terrain) not in terrain.get("overrides", [])
				):
					continue
				if (
					not own_border.is_empty()
					and int(candidate.get("z", 0)) <= int(own_border.get("z", 0))
				):
					continue
				masks[border] = int(masks.get(border, 0)) | (1 << facing)
			for border: int in masks:
				var cell: Array = sheet_cells[masks[border]]
				if not batches[group].has(border):
					batches[group][border] = []
				batches[group][border].append(
					{
						"destination":
						Rect2(map.center_of(coord) - Vector2(64, 48), Vector2(128, 96)),
						"source": Rect2(int(cell[0]) * 128, int(cell[1]) * 96, 128, 96),
						"shade":
						Color.WHITE if hex.visibility == "visible" else Color(0.6, 0.6, 0.6)
					}
				)
	for border: int in order:
		for group: Vector2i in batches:
			if not batches[group].has(border):
				continue
			for offset: float in offsets:
				var patches := Patches.new()
				patches.texture = terrains[border].sheet
				patches.material = transition_materials[border]
				patches.patches = batches[group][border]
				patches.position.x = offset
				patches.set_meta("bounds", map.chunk_bounds(group))
				patches.set_meta("offset", offset)
				patches.set_meta("terrain_transition", true)
				patches.set_meta("group", group)
				parent.add_child(patches)


func draw_edges(
	canvas: CanvasItem, key: String, values: Array, center: Vector2, shade: Color
) -> bool:
	if values.size() != 6 or sheet_cells.size() != 64:
		return false
	var types: Dictionary = edges.get(key, {})
	var drawn: Dictionary = {}
	# A non-sheet type can intentionally reference only transparent source sprites
	# (frozen height edges do this). It is still resolved art, never a blue fallback.
	for id in values:
		if int(id) < 0:
			continue
		var type: Dictionary = types.get(int(id), {})
		if (
			not type.get("transparent", false)
			and type.get("texture") == null
			and type.get("sprites", []).size() != 6
			and type.get("layer_sprites", []).size() != 64
		):
			return false
	for id in values:
		id = int(id)
		if id < 0 or drawn.has(id):
			continue
		drawn[id] = true
		var type: Dictionary = types.get(id, {})
		if type.get("transparent", false):
			continue
		var mask := 0
		for facing in range(6):
			var other := int(values[facing])
			if (
				other == id
				or (
					key == "roads"
					and int(type.category) >= 0
					and other >= 0
					and int(types.get(other, {}).get("category", -1)) == int(type.category)
				)
			):
				mask |= 1 << facing
		if type.get("texture") != null:
			var cell: Array = sheet_cells[mask]
			_draw_edge_sprite(
				canvas,
				type.texture,
				center,
				Rect2(int(cell[0]) * 128, int(cell[1]) * 96, 128, 96),
				shade
			)
		elif type.get("layer_sprites", []).size() == 64:
			var texture: Texture2D = type.layer_sprites[mask]
			if texture != null:
				_draw_edge_sprite(canvas, texture, center, Rect2(0, 0, 128, 96), shade)
		else:
			for facing in range(6):
				if int(values[facing]) != id:
					continue
				var texture: Texture2D = type.sprites[facing]
				if texture == null:
					continue
				var variant := 0
				if type.get("snake_mode", false):
					var previous: bool = int(values[(facing + 5) % 6]) == id
					var following: bool = int(values[(facing + 1) % 6]) == id
					variant = (
						0 if previous and following else 1 if previous else 2 if following else 3
					)
				variant = mini(variant, maxi(0, texture.get_width() / 128 - 1))
				_draw_edge_sprite(canvas, texture, center, Rect2(variant * 128, 0, 128, 96), shade)
	return true


# Original edge art belongs to its receiving hex. Clip the rectangular source
# cell so cliff shadows cannot spill into unknown neighboring terrain.
func _draw_edge_sprite(
	canvas: CanvasItem, texture: Texture2D, center: Vector2, region: Rect2, shade: Color
) -> void:
	var points := PackedVector2Array()
	var uv := PackedVector2Array()
	for corner in [
		Vector2(-64, 0),
		Vector2(-42, -48),
		Vector2(42, -48),
		Vector2(64, 0),
		Vector2(42, 48),
		Vector2(-42, 48)
	]:
		points.append(center + corner)
		uv.append((region.position + corner + Vector2(64, 48)) / texture.get_size())
	canvas.draw_polygon(points, PackedColorArray([shade]), uv, texture)

@static_unload
extends RefCounted
## Source sprite sheets are loaded once and shared by native/strategic maps.
static var textures: Dictionary = {}
static var counter_atlases: Dictionary = {}
const TRANSITION_SHADER = preload("res://shaders/terrain_transition.gdshader")
const Patches = preload("res://scripts/terrain_patches.gd")
var terrains: Dictionary = {}
var transition_materials: Dictionary = {}
var edges: Dictionary = {}
var counters: Dictionary = {}
var counter_revision := ""
var unit_sprites: Dictionary = {}

func retain_counters(world: RefCounted) -> void:
	var visible: Dictionary = {}
	for stack: Array in world.units.values():
		for unit: Dictionary in stack: visible[int(unit.index)] = true
	for contact: Dictionary in world.contacts.values():
		visible[int(contact.get("index", -1))] = true
	for unit: int in counters.keys():
		if not visible.has(unit): counters.erase(unit)

func configure_units(world: RefCounted) -> void:
	if resolver == null or world == null: return
	unit_sprites.clear()
	for stack: Array in world.units.values():
		for unit: Dictionary in stack:
			var texture := texture_for(str(unit.get("sprite_path", "")))
			if texture != null: unit_sprites[int(unit.index)] = texture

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
		canvas.draw_string(ThemeDB.fallback_font, center + Vector2(-15, 4), "HQ" if unit.get("is_hq", false) else "×", HORIZONTAL_ALIGNMENT_LEFT, -1, 24, Color("fff0cf"))
	var ap: int = clampi(int(unit.get("ap", 0)), 0, 100)
	canvas.draw_rect(Rect2(center + Vector2(-29, 21), Vector2(58, 5)), Color("101820"))
	canvas.draw_rect(Rect2(center + Vector2(-29, 21), Vector2(58 * ap / 100.0, 5)), Color("a8c96a"))

func accept_counters(data: Dictionary) -> String:
	var png := str(data.get("png", ""))
	var raw_path := str(data.get("rgba_path", ""))
	if png.is_empty() and raw_path.is_empty(): return "Cannot decode empty formation graphics."
	# All three views share one decode and GPU upload, including the local raw transport.
	var key := str(data.get("asset_id", "")) if not raw_path.is_empty() else png.sha256_text()
	var texture: Texture2D = counter_atlases.get(key)
	if texture == null:
		var image: Image
		if not raw_path.is_empty():
			if resolver == null or not raw_path.begins_with("segodot-cache/counters-") or not raw_path.ends_with(".rgba"): return "Invalid counter graphics path."
			var width := int(data.get("width", 0))
			var height := int(data.get("height", 0))
			var bytes := FileAccess.get_file_as_bytes(resolver._resolve(raw_path))
			if width < 1 or height < 1 or width > 4096 or height > 16384 or bytes.size() != width * height * 4: return "Invalid counter graphics size."
			image = Image.create_from_data(width, height, false, Image.FORMAT_RGBA8, bytes)
		else:
			image = Image.new()
			var error := image.load_png_from_buffer(Marshalls.base64_to_raw(png))
			if error != OK: return "Cannot decode formation graphics: " + error_string(error)
		image.generate_mipmaps()
		texture = ImageTexture.create_from_image(image)
		if counter_atlases.size() >= 2: counter_atlases.erase(counter_atlases.keys()[0])
		counter_atlases[key] = texture

	var next: Dictionary = {}
	for counter: Dictionary in data.get("counters", []):
		var rect: Array = counter.rect
		next[int(counter.unit)] = {"texture": texture, "rect": Rect2(rect[0], rect[1], rect[2], rect[3])}
	counters = next
	counter_revision = str(data.get("graphics_revision", ""))
	return ""

var sheet_cells: Array = []
var resolver: Control
var arrow_sheet: Texture2D
var arrow_cells: Array = []
var movement_shades: Array[Texture2D] = []

func texture_for(relative: String) -> Texture2D:
	if resolver == null or relative.is_empty() or relative.to_lower().ends_with("/trans.bmp"): return null
	var path: String = resolver._resolve(relative)
	if path.is_empty(): return null
	if not textures.has(path):
		var image := Image.load_from_file(path)
		if image == null or image.is_empty(): return null
		image.convert(Image.FORMAT_RGBA8)
		image.generate_mipmaps()
		textures[path] = ImageTexture.create_from_image(image)
	return textures[path]

func configure(manifest: Dictionary, renderer: Control) -> void:
	resolver = renderer
	arrow_sheet = texture_for(str(manifest.get("arrow_sheet", "")))
	arrow_cells = manifest.get("arrow_cells", [])
	movement_shades.clear()
	for path: String in manifest.get("movement_shades", []): movement_shades.append(texture_for(path))
	terrains.clear()
	transition_materials.clear()
	edges.clear()
	sheet_cells = manifest.get("sheet_cells", [])
	for terrain: Dictionary in manifest.get("terrains", []):
		var sprites: Array = []
		for path: String in terrain.get("sprites", []): sprites.append(texture_for(path))
		var definition := terrain.duplicate()
		definition["sprites"] = sprites
		definition["pre_hex_texture"] = texture_for(str(terrain.get("pre_hex", "")))
		definition["sheet"] = texture_for(str(terrain.get("border_sheet", ""))) if terrain.get("use_sheet", false) else null
		terrains[int(terrain.index)] = definition
		if terrain.get("use_border", false):
			var source := texture_for(str(terrain.get("texture", "")))
			if source != null and definition.sheet != null:
				var shader := ShaderMaterial.new()
				shader.shader = TRANSITION_SHADER
				shader.set_shader_parameter("terrain_texture", source)
				var effect := Color(1, 1, 1, 0)
				for rule: Dictionary in manifest.get("effects", []):
					if not str(terrain.get("texture_key", "")).to_lower().contains(str(rule.match)): continue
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
			types[int(entry.index)] = {"texture": texture_for(str(entry.get("sheet", ""))), "category": int(entry.get("category", -1))}
		edges[key] = types

func adjacent_hex(map: Control, coord: Vector2i, facing: int) -> Dictionary:
	var adjacent: Vector2i = map.neighbor(coord, facing)
	if map.world.data.map.get("wrap_x", false): adjacent.x = posmod(adjacent.x, map.world.width)
	return map.world.hexes.get(adjacent, {})

func draw_terrain(canvas: CanvasItem, hex: Dictionary, center: Vector2, shade: Color, map: Control, coord: Vector2i) -> void:
	var terrain: Dictionary = terrains.get(int(hex.terrain), {})
	if terrain.get("transparent", false): return
	if terrain.get("pre_hex_texture") != null and (not terrain.get("use_texture", false) or terrain.get("regular_pre_hex", false) or int(terrain.get("z", 0)) >= 899):
		canvas.draw_texture_rect_region(terrain.pre_hex_texture, Rect2(center - Vector2(64, 48), Vector2(128, 96)), Rect2(0, 0, 128, 96), shade)
	if terrain.get("interior", false) and terrain.get("sheet") != null and not terrain.get("use_border", false) and sheet_cells.size() == 64:
		var mask := 0
		for facing in range(6):
			var adjacent := adjacent_hex(map, coord, facing)
			var other := int(adjacent.get("terrain", -1))
			if other < 0 or other == int(hex.terrain) or (other in terrain.get("overrides", []) and (int(terrain.get("extra_exterior", -1)) < 0 or terrain.get("extra_same", false))): mask |= 1 << facing
		var cell: Array = sheet_cells[mask]
		canvas.draw_texture_rect_region(terrain.sheet, Rect2(center - Vector2(64, 48), Vector2(128, 96)), Rect2(int(cell[0]) * 128, int(cell[1]) * 96, 128, 96), shade)
		return
	var sprites: Array = terrain.get("sprites", [])
	var index := int(hex.get("sprite", -1))
	if index < 0 or index >= sprites.size() or sprites[index] == null: return
	var texture: Texture2D = sprites[index]
	canvas.draw_texture_rect_region(texture, Rect2(center - Vector2(64, 48), Vector2(128, 96)), Rect2(0, 0, 128, 96), shade)

func build_transitions(map: Control, groups: Dictionary, parent: Node2D, offsets: Array = [0.0]) -> void:
	if not map.terrain_renderer.active or sheet_cells.size() != 64: return
	var order: Array = transition_materials.keys()
	order.sort_custom(func(a, b): return int(terrains[a].get("z", 0)) < int(terrains[b].get("z", 0)))
	# Compute from fog-filtered presentation data. Unknown neighbors never disclose terrain.
	var batches: Dictionary = {}
	for group: Vector2i in groups:
		batches[group] = {}
		for coord: Vector2i in groups[group]:
			var hex: Dictionary = map.world.hexes[coord]
			if hex.visibility == "unknown": continue
			var own: Dictionary = terrains.get(int(hex.terrain), {})
			var own_border: Dictionary = terrains.get(int(own.get("border_type", -1)), {})
			var masks: Dictionary = {}
			for facing in range(6):
				var other := adjacent_hex(map, coord, facing)
				if other.get("visibility", "unknown") == "unknown": continue
				var terrain: Dictionary = terrains.get(int(other.get("terrain", -1)), {})
				var border := int(terrain.get("border_type", -1))
				if not transition_materials.has(border) or border == int(own.get("border_type", -1)): continue
				var candidate: Dictionary = terrains[border]
				if candidate.get("transparent", false): continue
				if terrain.get("border_own_z", false) and int(terrain.get("z", 0)) <= int(own.get("z", 0)) and int(hex.terrain) not in terrain.get("overrides", []): continue
				if not own_border.is_empty() and int(candidate.get("z", 0)) <= int(own_border.get("z", 0)): continue
				masks[border] = int(masks.get(border, 0)) | (1 << facing)
			for border: int in masks:
				var cell: Array = sheet_cells[masks[border]]
				if not batches[group].has(border): batches[group][border] = []
				batches[group][border].append({"destination": Rect2(map.center_of(coord) - Vector2(64, 48), Vector2(128, 96)),
					"source": Rect2(int(cell[0]) * 128, int(cell[1]) * 96, 128, 96),
					"shade": Color.WHITE if hex.visibility == "visible" else Color(0.6, 0.6, 0.6)})
	for border: int in order:
		for group: Vector2i in batches:
			if not batches[group].has(border): continue
			for offset: float in offsets:
				var patches := Patches.new()
				patches.texture = terrains[border].sheet
				patches.material = transition_materials[border]
				patches.patches = batches[group][border]
				patches.position.x = offset
				patches.set_meta("bounds", map.chunk_bounds(group))
				patches.set_meta("offset", offset)
				parent.add_child(patches)

func draw_edges(canvas: CanvasItem, key: String, values: Array, center: Vector2, shade: Color) -> bool:
	if values.size() != 6 or sheet_cells.size() != 64: return false
	var types: Dictionary = edges.get(key, {})
	var drawn: Dictionary = {}
	# Missing sheets retain the native line fallback for the whole hex.
	for id in values:
		if int(id) >= 0 and types.get(int(id), {}).get("texture") == null: return false
	for id in values:
		id = int(id)
		if id < 0 or drawn.has(id): continue
		drawn[id] = true
		var type: Dictionary = types[id]
		var mask := 0
		for facing in range(6):
			var other := int(values[facing])
			if other == id or (key == "roads" and int(type.category) >= 0 and other >= 0 and int(types.get(other, {}).get("category", -1)) == int(type.category)):
				mask |= 1 << facing
		var cell: Array = sheet_cells[mask]
		canvas.draw_texture_rect_region(type.texture, Rect2(center - Vector2(64, 48), Vector2(128, 96)), Rect2(int(cell[0]) * 128, int(cell[1]) * 96, 128, 96), shade)
	return true

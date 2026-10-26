@static_unload extends ColorRect
## GPU terrain compositor. Reads installed PNGs and scalar engine metadata; no Mono raster calls.
const TERRAIN_SHADER = preload("res://shaders/terrain.gdshader")
static var texture_cache: Dictionary = {}
var configuration_key := ""
var manifest: Dictionary = {}
var asset_dir := ""
var terrain_mod_dir := ""
var terrain_icons := false
var layers: Dictionary = {}
var cached_entries: Dictionary = {}
var active := false
var shader_material := ShaderMaterial.new()
var cells: ImageTexture
var colors: ImageTexture


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	show_behind_parent = true
	shader_material.shader = TERRAIN_SHADER
	material = shader_material
	visible = false


func _resolve(relative: String) -> String:
	# Do not allow a manifest to escape the selected installed asset tree.
	var normalized := relative.replace("\\", "/")
	if normalized.is_absolute_path() or ".." in normalized.split("/"):
		return ""
	if (
		terrain_icons
		and not terrain_mod_dir.is_empty()
		and normalized.to_lower().begins_with("shadow")
	):
		for root: String in [
			terrain_mod_dir.path_join("GraphicsAlt"), terrain_mod_dir.path_join("graphicsalt")
		]:
			var alternate := _resolve_in(root, normalized)
			if FileAccess.file_exists(alternate):
				return alternate
	return _resolve_in(asset_dir, normalized)


func _resolve_in(root: String, normalized: String) -> String:
	var current := root
	for segment in normalized.split("/", false):
		var candidate := current.path_join(segment)
		if FileAccess.file_exists(candidate) or DirAccess.dir_exists_absolute(candidate):
			current = candidate
			continue
		if not cached_entries.has(current):
			var directory := DirAccess.open(current)
			var entries: Dictionary = {}
			if directory != null:
				for entry in directory.get_directories():
					entries[entry.to_lower()] = entry
				for entry in directory.get_files():
					entries[entry.to_lower()] = entry
			cached_entries[current] = entries
		var entries: Dictionary = cached_entries[current]
		if not entries.has(segment.to_lower()):
			return ""
		current = current.path_join(entries[segment.to_lower()])
	return current


func configure(value: Dictionary, directory: String) -> String:
	var key := (
		directory
		+ terrain_mod_dir
		+ str(terrain_icons)
		+ JSON.stringify([value.get("terrains", []), value.get("effects", [])])
	)
	if active and configuration_key == key:
		return ""
	configuration_key = key
	active = false
	visible = false
	manifest = value
	asset_dir = directory
	layers = {}
	cached_entries.clear()
	if texture_cache.has(key):
		var cached: Dictionary = texture_cache[key]
		layers = cached.layers.duplicate()
		shader_material.set_shader_parameter("terrain_textures", cached.textures)
		shader_material.set_shader_parameter("layer_settings", cached.settings)
		shader_material.set_shader_parameter("layer_count", cached.count)
		active = true
		return ""
	var paths: Dictionary = {}
	var images: Array[Image] = []
	var parameters: Array[Color] = []
	for terrain: Dictionary in manifest.get("terrains", []):
		if not terrain.get("use_texture", false):
			continue
		var relative := str(terrain.get("texture", ""))
		var path := _resolve(relative)
		if path.is_empty():
			continue
		if not paths.has(path):
			var image := Image.load_from_file(path)
			if image == null or image.is_empty():
				continue
			image.convert(Image.FORMAT_RGBA8)
			if image.get_size() != Vector2i(848, 768):
				image.resize(848, 768, Image.INTERPOLATE_LANCZOS)
			image.generate_mipmaps()
			paths[path] = images.size()
			images.append(image)
			var effect := Color(1, 1, 1, 0)
			# Planet color rules are metadata. Apply them on the GPU to the original source PNG.
			for rule: Dictionary in manifest.get("effects", []):
				if not str(terrain.get("texture_key", relative)).to_lower().contains(
					str(rule.match)
				):
					continue
				if rule.mode == "gray":
					var strength := float(rule.strength)
					effect.a = 1.0 if strength < 1 or strength >= 255 else strength / 255.0
				else:
					var source: Array = rule["from"]
					var target: Array = rule["to"]
					effect.r *= float(target[0]) / maxf(1.0, float(source[0]))
					effect.g *= float(target[1]) / maxf(1.0, float(source[1]))
					effect.b *= float(target[2]) / maxf(1.0, float(source[2]))
			parameters.append(effect)
		layers[int(terrain.index)] = paths[path]
	if images.is_empty():
		active = false
		visible = false
		return "No terrain source textures were found in the installed game."
	if images.size() > 254:
		return "Too many terrain texture layers for this renderer."
	var textures := Texture2DArray.new()
	var error := textures.create_from_images(images)
	if error != OK:
		return "Cannot upload terrain textures: " + error_string(error)
	var settings := Image.create(images.size(), 1, false, Image.FORMAT_RGBAF)
	for i in range(parameters.size()):
		settings.set_pixel(i, 0, parameters[i])
	shader_material.set_shader_parameter("terrain_textures", textures)
	var settings_texture := ImageTexture.create_from_image(settings)
	shader_material.set_shader_parameter("layer_settings", settings_texture)
	# Keep at most two world configurations; live views retain their own GPU references.
	if texture_cache.size() >= 2:
		texture_cache.erase(texture_cache.keys()[0])
	texture_cache[key] = {
		"layers": layers.duplicate(),
		"textures": textures,
		"settings": settings_texture,
		"count": float(images.size())
	}
	shader_material.set_shader_parameter("layer_count", float(images.size()))
	active = true
	return ""


func set_world(world: RefCounted, fallback: Callable) -> void:
	if not active:
		return
	var image := Image.create(world.width, world.height, false, Image.FORMAT_RGBA8)
	var palette := Image.create(world.width, world.height, false, Image.FORMAT_RGBA8)
	for coord: Vector2i in world.hexes:
		var hex: Dictionary = world.hexes[coord]
		var visibility: String = hex.visibility
		var layer := int(layers.get(int(hex.terrain), -1))
		image.set_pixelv(
			coord,
			Color(
				float(layer + 1) / 255.0,
				1.0 if visibility == "visible" else 0.5 if visibility == "remembered" else 0.0,
				0,
				1
			)
		)
		var known := hex.duplicate()
		known["visibility"] = "visible"
		palette.set_pixelv(coord, fallback.call(known))
	cells = ImageTexture.create_from_image(image)
	colors = ImageTexture.create_from_image(palette)
	shader_material.set_shader_parameter("map_cells", cells)
	shader_material.set_shader_parameter("fallback_colors", colors)
	shader_material.set_shader_parameter("map_size", Vector2(world.width, world.height))
	shader_material.set_shader_parameter(
		"wrap_period", float(world.width) * 106.0 if world.data.map.get("wrap_x", false) else 0.0
	)
	visible = true


func camera(pan: Vector2, zoom: float, viewport: Vector2) -> void:
	size = viewport
	shader_material.set_shader_parameter("view_size", viewport)
	shader_material.set_shader_parameter("camera_pan", pan)
	shader_material.set_shader_parameter("camera_zoom", zoom)

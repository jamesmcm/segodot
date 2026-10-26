@static_unload extends Control
## Draws the original window/part painting commands with installed source images and fonts.
## Commands are captured from the game's own layout code, so positions, sizes, palette and
## wording stay identical; only the rasterization happens in Godot.
const NativeTheme = preload("res://scripts/native_theme.gd")
const IMAGE_SHADER = preload("res://shaders/native_image.gdshader")
static var font_catalogs: Dictionary = {}
static var font_matches: Dictionary = {}
var commands: Array = []
var assets: RefCounted
var prepared: Array = []
var fonts: Dictionary = {}
var resolved_fonts: Dictionary = {}
var regular: Font = ThemeDB.fallback_font
var bold: Font = ThemeDB.fallback_font
var italic: Font = ThemeDB.fallback_font
var movement_cost := -1


func configure(value: Array, source_assets: RefCounted, split_transforms := true) -> void:
	prepared.clear()
	for child: Node in get_children():
		remove_child(child)
		child.queue_free()
	commands = value
	assets = source_assets
	resolved_fonts = {}
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if assets != null and assets.resolver != null:
		var directory: String = assets.resolver.asset_dir.get_base_dir().path_join("fonts")
		if not font_catalogs.has(directory):
			var catalog: Dictionary = {}
			var plain: Font = NativeTheme.font_for(directory)
			var heavy: Font = NativeTheme.font_for(directory, true)
			var slanted: Font = NativeTheme.font_for(directory, false, true)
			var paths: Array[String] = []
			for source_directory: String in [
				directory, directory.get_base_dir().path_join("win/fonts")
			]:
				if not DirAccess.dir_exists_absolute(source_directory):
					continue
				for filename in DirAccess.get_files_at(source_directory):
					paths.append(source_directory.path_join(filename))
			for path: String in paths:
				var filename := path.get_file()
				if filename.get_extension().to_lower() not in ["ttf", "otf"]:
					continue
				var font := FontFile.new()
				if font.load_dynamic_font(path) != OK:
					continue
				var family := font.get_font_name().to_lower()
				var style := font.get_font_style_name().to_lower()
				var is_bold := "bold" in style
				var is_italic := "italic" in style or "oblique" in style
				catalog[family + ":" + str(is_bold) + ":" + str(is_italic)] = font
				catalog[filename.get_basename().to_lower() + ":" + str(is_bold) + ":" + str(is_italic)] = font
				var aliases := {
					"lmmono-regular": "latin modern mono",
					"lmmonocaps-regular": "latin modern mono caps"
				}
				var basename := filename.get_basename().to_lower()
				if aliases.has(basename):
					catalog[aliases[basename] + ":false:false"] = font
			catalog["*"] = [plain, heavy, slanted]
			font_catalogs[directory] = catalog
		fonts = font_catalogs[directory]
		if not font_matches.has(directory):
			font_matches[directory] = {}
		resolved_fonts = font_matches[directory]
		var trio: Array = fonts.get(
			"*", [ThemeDB.fallback_font, ThemeDB.fallback_font, ThemeDB.fallback_font]
		)
		regular = trio[0]
		bold = trio[1]
		italic = trio[2]
	if (
		split_transforms
		and commands.any(func(entry): return entry.has("color_matrix") or entry.has("native_map"))
	):
		# Keep original paint order while giving transformed images their own material.
		# Plain runs remain one retained canvas item; flags/tints use a small GPU shader.
		var block: Array = []
		for entry: Dictionary in commands:
			if not entry.has("color_matrix") and not entry.has("native_map"):
				block.append(entry)
				continue
			if not block.is_empty():
				_add_run(block)
				block = []
			if entry.has("native_map"):
				_add_map(entry)
				continue
			var run := _add_run([entry])
			var matrix: Array = entry.color_matrix
			if matrix.size() == 25:
				var shader := ShaderMaterial.new()
				shader.shader = IMAGE_SHADER
				for c in range(4):
					shader.set_shader_parameter(
						["red", "green", "blue", "alpha"][c],
						Vector4(matrix[c], matrix[5 + c], matrix[10 + c], matrix[15 + c])
					)
				shader.set_shader_parameter(
					"offset", Vector4(matrix[20], matrix[21], matrix[22], matrix[23])
				)
				run.material = shader
		if not block.is_empty():
			_add_run(block)
		queue_redraw()
		return
	for entry: Dictionary in commands:
		if entry.has("image_path"):
			if assets == null or assets.resolver == null:
				continue
			var texture: Texture2D = assets.texture_for(str(entry.image_path))
			if texture != null:
				prepared.append({"entry": entry, "texture": texture})
		elif entry.has("text") or entry.has("shape") or entry.has("primitives"):
			prepared.append({"entry": entry})
	queue_redraw()


func _add_run(block: Array) -> Control:
	var run := get_script().new() as Control
	run.movement_cost = movement_cost
	add_child(run)
	run.size = size
	run.configure(block, assets, false)
	return run


func _add_map(entry: Dictionary) -> void:
	if assets == null or assets.resolver == null or not assets.resolver.active:
		return
	var terrain := ColorRect.new()
	terrain.mouse_filter = Control.MOUSE_FILTER_IGNORE
	terrain.position = Vector2(entry.x, entry.y)
	terrain.size = Vector2(entry.width, entry.height)
	var shader: ShaderMaterial = assets.resolver.shader_material.duplicate()
	var grid: Array = entry.grid
	shader.set_shader_parameter("view_size", terrain.size)
	shader.set_shader_parameter("camera_pan", Vector2.ZERO)
	shader.set_shader_parameter("camera_zoom", 1.0)
	shader.set_shader_parameter("wrap_period", 0.0)
	shader.set_shader_parameter("overview_grid", Vector4(grid[0], grid[1], grid[2], grid[3]))
	shader.set_shader_parameter("overview_offset", float(entry.get("map_offset", 0)))
	terrain.material = shader
	add_child(terrain)


func _font(entry: Dictionary) -> Font:
	var family := str(entry.get("font_family", "")).to_lower().strip_edges()
	var heavy := bool(entry.get("bold", false))
	var slanted := bool(entry.get("italic", false))
	var key := family + ":" + str(heavy) + ":" + str(slanted)
	if not resolved_fonts.has(key):
		resolved_fonts[key] = _resolve_font(family, heavy, slanted)
	return resolved_fonts[key]


func _resolve_font(family: String, heavy: bool, slanted: bool) -> Font:
	if family.is_empty():
		return bold if heavy and not slanted else italic if slanted and not heavy else regular
	# GDI reports names such as "Arial Narrow by Archivo Narrow"; the first segment is the
	# requested face and the second is the resolved fallback.
	var primary := family.split(" by ")[0]
	var exact := family + ":" + str(heavy) + ":" + str(slanted)
	if fonts.has(exact):
		return fonts[exact]
	var key := primary + ":" + str(heavy) + ":" + str(slanted)
	if fonts.has(key):
		return fonts[key]
	var compact := primary.replace(" ", "")
	for candidate: String in fonts:
		if candidate == "*":
			continue
		var parts: Array = candidate.split(":")
		if parts.size() != 3 or parts[1] != str(heavy) or parts[2] != str(slanted):
			continue
		var name: String = parts[0]
		if name.begins_with(primary) or name.replace(" ", "").begins_with(compact):
			return fonts[candidate]
	# Some bundled faces (e.g. Latin Modern Mono) have no bold/italic file. Preserve
	# the family before falling back to a different face with the requested style.
	for name: String in [family, primary]:
		var plain := name + ":false:false"
		if fonts.has(plain):
			return fonts[plain]
	if heavy and not slanted:
		return bold
	if slanted and not heavy:
		return italic
	return regular


func set_movement_cost(cost: int) -> void:
	movement_cost = cost
	queue_redraw()
	for child in get_children():
		if child.get_script() == get_script():
			child.set_movement_cost(cost)


func _draw() -> void:
	for item: Dictionary in prepared:
		var entry: Dictionary = item.entry
		var point := Vector2(float(entry.get("x", 0)), float(entry.get("y", 0)))
		var color := Color("e5dcc8")
		if entry.get("color") is Array:
			var c: Array = entry.color
			color = Color(float(c[0]), float(c[1]), float(c[2]), float(c[3]))
		if item.has("texture"):
			var region: Array = entry.source_rect
			draw_texture_rect_region(
				item.texture,
				Rect2(point, Vector2(float(entry.width), float(entry.height))),
				Rect2(float(region[0]), float(region[1]), float(region[2]), float(region[3]))
			)
		elif entry.has("primitives"):
			for primitive: Array in entry.primitives:
				var rgba: Array = entry.palette[int(primitive[6])]
				var tint := Color(float(rgba[0]), float(rgba[1]), float(rgba[2]), float(rgba[3]))
				var origin := Vector2(float(primitive[1]), float(primitive[2]))
				var extent := Vector2(float(primitive[3]), float(primitive[4]))
				if int(primitive[0]) == 2:
					draw_line(origin, origin + extent, tint, float(primitive[5]), true)
				elif int(primitive[0]) == 0:
					draw_rect(Rect2(origin, extent), tint)
				else:
					draw_rect(Rect2(origin, extent), tint, false, float(primitive[5]))
		elif entry.has("shape"):
			var extent := Vector2(float(entry.width), float(entry.height))
			var width := float(entry.get("line_width", 1))
			if entry.shape == "line":
				draw_line(point, point + extent, color, width, true)
			elif entry.shape == "rect":
				if entry.get("fill", true):
					draw_rect(Rect2(point, extent), color)
				else:
					draw_rect(Rect2(point, extent), color, false, width)
			elif entry.shape == "ellipse" and extent.x > 0 and extent.y > 0:
				draw_set_transform(point + extent / 2, 0, extent / 2)
				if entry.get("fill", true):
					draw_circle(Vector2.ZERO, 1, color)
				else:
					draw_circle(
						Vector2.ZERO, 1, color, false, width / maxf(extent.x / 2, 0.1), true
					)
				draw_set_transform(Vector2.ZERO)
		else:
			var text := str(entry.text).replace("<FIXEDSYS>", "")
			var font: Font = _font(entry)
			var width_override := -1.0
			if text.begins_with("MOVE MODE"):
				var replacement := (
					"MOVE MODE" + (": " + str(movement_cost) + " AP" if movement_cost >= 0 else "")
				)
				var text_size := maxi(
					1,
					int(
						round(
							float(
								entry.get("font_px", float(entry.get("font_size", 12)) * 4.0 / 3.0)
							)
						)
					)
				)
				point.x -= (
					font.get_string_size(replacement, HORIZONTAL_ALIGNMENT_LEFT, -1, text_size).x
					- font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, text_size).x
				)
				width_override = (
					font.get_string_size(replacement, HORIZONTAL_ALIGNMENT_LEFT, -1, text_size).x
				)
				text = replacement
			# Fonts can be specified in pixels or points. Keep the original physical size.
			var font_size := maxi(
				9,
				int(
					round(
						float(
							entry.get("font_px", float(entry.get("font_size", 14)) * (96.0 / 72.0))
						)
					)
				)
			)
			if entry.has("layout_width"):
				if not item.has("paragraph"):
					var paragraph := TextParagraph.new()
					paragraph.add_string(text, font, font_size)
					paragraph.width = float(entry.layout_width)
					paragraph.alignment = int(entry.get("text_alignment", 0))
					paragraph.break_flags = (
						TextServer.BREAK_MANDATORY
						| TextServer.BREAK_WORD_BOUND
						| TextServer.BREAK_ADAPTIVE
					)
					item["paragraph"] = paragraph
				var paragraph: TextParagraph = item.paragraph
				var vertical := int(entry.get("vertical_alignment", 0))
				if vertical > 0:
					point.y += (
						maxf(0, float(entry.get("layout_height", 0)) - paragraph.get_size().y)
						* (0.5 if vertical == 1 else 1.0)
					)
				paragraph.draw(get_canvas_item(), point, color)
				continue
			var original_width := (
				width_override if width_override >= 0 else float(entry.get("width", 0))
			)
			var measured := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
			# Use a naturally larger, antialiased face first. Only shrink the point size when
			# the original box is genuinely tighter; never horizontally squash glyphs unless
			# the overflow is extreme.
			if original_width > 0.0 and measured > original_width * 1.10:
				var fitted := int(floor(font_size * original_width / measured))
				font_size = maxi(8, fitted)
				measured = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
			var horizontal := 1.0
			if original_width > 0.0 and measured > original_width * 1.18:
				horizontal = original_width / measured
			var anchor_width := maxf(original_width, measured) if original_width > 0.0 else measured
			if entry.get("centered", false):
				point.x -= anchor_width / 2
			for line in text.split("\n"):
				if horizontal != 1.0:
					draw_set_transform(
						point + Vector2(0, font.get_ascent(font_size)), 0, Vector2(horizontal, 1)
					)
					draw_string(
						font, Vector2.ZERO, line, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color
					)
					draw_set_transform(Vector2.ZERO)
				else:
					draw_string(
						font,
						point + Vector2(0, font.get_ascent(font_size)),
						line,
						HORIZONTAL_ALIGNMENT_LEFT,
						-1,
						font_size,
						color
					)
				point.y += font.get_height(font_size)

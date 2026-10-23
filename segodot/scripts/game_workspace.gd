extends Control
## Compatibility surface: original game's bitmap and controllers, with exact scaled input.
signal input_requested(arguments: Dictionary)
var texture: ImageTexture
var image: Image
var frame: Dictionary = {}
var image_rect := Rect2()
var hover_point := Vector2(-1, -1)
var hover_dirty := false
var last_hover_send := 0
var display_scale := 0.0
var view_offset := Vector2.ZERO
var dragging := false
var press_point := Vector2i(-1, -1)
var press_button := 0
var held_keys: Dictionary = {}
var pan_keys: Dictionary = {}
var pan_sent := false
var zoom_pending := 0
var zoom_anchor := Vector2i.ZERO
var upload_usec := 0
var world: RefCounted
var minimap_texture: ImageTexture
var minimap_visible := true
var minimap_context := ""
const HOVER_INTERVAL_MS := 40
const BGRA_SHADER = "shader_type canvas_item; varying vec4 tint; void vertex() { tint = COLOR; } void fragment() { vec4 c = texture(TEXTURE, UV); COLOR = vec4(c.b, c.g, c.r, 1.0) * tint; }"

func _ready() -> void:
	clip_contents = true
	focus_mode = Control.FOCUS_ALL
	mouse_filter = Control.MOUSE_FILTER_STOP
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	# Emit input before the parent flushes the queue in its own _process.
	process_priority = -10
	resized.connect(queue_redraw)
	focus_exited.connect(_release_keys)
	mouse_exited.connect(func():
		hover_dirty = false
		if texture != null: input_requested.emit({"kind": "move", "x": texture.get_width() / 2, "y": texture.get_height() / 2}))

func _release_keys() -> void:
	pan_keys.clear()
	zoom_pending = 0
	for key: int in held_keys:
		input_requested.emit({"kind": "key", "key": key, "pressed": false})
	held_keys.clear()

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_release_keys()

func set_frame(value: Dictionary) -> String:
	var started := Time.get_ticks_usec()
	if value.has("pixels"):
		var width := int(value.width)
		var height := int(value.height)
		if image == null or image.get_width() != width or image.get_height() != height:
			image = Image.create(width, height, false, Image.FORMAT_RGBA8)
			texture = ImageTexture.create_from_image(image)
		image.set_data(width, height, false, Image.FORMAT_RGBA8, value.pixels)
		texture.update(image)
		if material == null:
			var shader := Shader.new()
			shader.code = BGRA_SHADER
			var shader_material := ShaderMaterial.new()
			shader_material.shader = shader
			material = shader_material
	if value.has("png"):
		var loaded := Image.new()
		var error := loaded.load_png_from_buffer(Marshalls.base64_to_raw(value.png))
		if error != OK:
			return "Cannot decode the original interface: " + error_string(error)
		material = null
		image = loaded
		if texture != null and texture.get_size() == Vector2(loaded.get_size()) and texture.get_format() == loaded.get_format(): texture.update(loaded)
		else: texture = ImageTexture.create_from_image(loaded)
	frame = value
	upload_usec = Time.get_ticks_usec() - started
	queue_redraw()
	return ""

func set_world(value: RefCounted) -> void:
	world = value
	if world == null:
		minimap_texture = null
		minimap_context = ""
		queue_redraw()
		return
	var context := str(world.data.get("context", ""))
	if context == minimap_context and minimap_texture != null: return
	minimap_context = context
	var image := Image.create(world.width, world.height, false, Image.FORMAT_RGBA8)
	for coord: Vector2i in world.hexes:
		var hex: Dictionary = world.hexes[coord]
		var color := _minimap_terrain(hex)
		var owner := int(hex.get("regime", -1))
		if owner >= 0 and hex.get("visibility", "") != "unknown":
			color = color.lerp(world.regime_color(owner), 0.45)
		if hex.get("visibility", "") == "remembered": color = color.darkened(0.35)
		image.set_pixelv(coord, color)
	for coord: Vector2i in world.units:
		image.set_pixelv(coord, Color("fff2b8"))
	minimap_texture = ImageTexture.create_from_image(image)
	queue_redraw()

func _minimap_terrain(hex: Dictionary) -> Color:
	if hex.get("visibility", "") == "unknown": return Color("141d27")
	var terrain_name: String = world.terrain_name(hex).to_lower()
	var color := Color("8c8961")
	if "sea" in terrain_name or "ocean" in terrain_name or "water" in terrain_name or "lake" in terrain_name:
		color = Color("31556d")
	elif "mountain" in terrain_name or "volcan" in terrain_name:
		color = Color("777b82")
	elif "forest" in terrain_name or "jungle" in terrain_name:
		color = Color("3f6350")
	elif "hill" in terrain_name:
		color = Color("827359")
	elif "desert" in terrain_name or "sand" in terrain_name or "dune" in terrain_name:
		color = Color("b39a6b")
	elif "snow" in terrain_name or "ice" in terrain_name or "glacier" in terrain_name:
		color = Color("a4bcc2")
	elif "plain" in terrain_name or "grass" in terrain_name:
		color = Color("7a8b59")
	return color

func minimap_rect() -> Rect2:
	if minimap_texture == null: return Rect2()
	var width := clampf(size.x * 0.20, 180.0, 300.0)
	var map_ratio := (float(world.height) * 96.0) / maxf(1.0, float(world.width) * 106.0)
	var height := clampf(width * map_ratio, 80.0, 220.0)
	return Rect2(size - Vector2(width, height) - Vector2(16, 16), Vector2(width, height))

func toggle_minimap() -> void:
	minimap_visible = not minimap_visible
	queue_redraw()

func _draw_minimap() -> void:
	var rect := minimap_rect()
	if rect.size.x <= 0 or rect.size.y <= 0: return
	draw_rect(rect.grow(5), Color(0.02, 0.03, 0.04, 0.86))
	draw_rect(rect.grow(5), Color("7b725d"), false, 1.5)
	draw_string(ThemeDB.fallback_font, rect.position + Vector2(4, -8), "MINIMAP", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color("e6dcc3"))
	draw_texture_rect(minimap_texture, rect, false)
	draw_rect(rect, Color(0.55, 0.51, 0.42, 0.85), false, 1.0)
	var camera: Array = frame.get("camera", [])
	var map_rect: Array = frame.get("map_rect", [])
	if camera.size() == 3 and map_rect.size() == 4:
		var zoom := clampi(int(camera[2]) + 1, 0, 2)
		var column_step: float = [27.0, 53.0, 106.0][zoom]
		var row_step: float = [24.0, 48.0, 96.0][zoom]
		var columns := float(map_rect[2]) / column_step
		var rows := float(map_rect[3]) / row_step
		var view := Rect2(
			rect.position + Vector2(float(camera[0]) / world.width, float(camera[1]) / world.height) * rect.size,
			Vector2(columns / world.width, rows / world.height) * rect.size).intersection(rect)
		draw_rect(view, Color("ffe39a"), false, 1.5)

func source_point(point: Vector2) -> Vector2i:
	if texture == null or not image_rect.has_point(point):
		return Vector2i(-1, -1)
	return Vector2i((point - image_rect.position) * Vector2(texture.get_size()) / image_rect.size)

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color("080c12"))
	if texture == null:
		draw_string(ThemeDB.fallback_font, Vector2(30, 50), "Load a save to open the original game controls here.", HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color("adbccd"))
		return
	var scale_factor := display_scale if display_scale > 0 else minf(size.x / texture.get_width(), size.y / texture.get_height())
	image_rect = Rect2((size - texture.get_size() * scale_factor) / 2 + view_offset, texture.get_size() * scale_factor)
	draw_texture_rect(texture, image_rect, false)
	if minimap_visible: _draw_minimap()

func _process(_delta: float) -> void:
	if not is_visible_in_tree(): return
	if not pan_keys.is_empty():
		var x := int(pan_keys.has(KEY_D)) - int(pan_keys.has(KEY_A))
		var y := int(pan_keys.has(KEY_S)) - int(pan_keys.has(KEY_W))
		if x != 0 or y != 0:
			input_requested.emit({"kind": "pan", "dx": x, "dy": y})
			pan_sent = true
	elif pan_sent:
		pan_sent = false
		hover_dirty = true # Refresh the original hover path once the camera stops.
	if zoom_pending != 0:
		input_requested.emit({"kind": "zoom", "x": zoom_anchor.x, "y": zoom_anchor.y, "delta": 1 if zoom_pending > 0 else -1})
		zoom_pending = 0
	if hover_dirty and not dragging and Time.get_ticks_msec() - last_hover_send >= HOVER_INTERVAL_MS:
		hover_dirty = false
		last_hover_send = Time.get_ticks_msec()
		var point := source_point(hover_point)
		if point.x >= 0: input_requested.emit({"kind": "move", "x": point.x, "y": point.y})

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		if dragging:
			view_offset += event.relative
			queue_redraw()
			return
		hover_point = event.position
		hover_dirty = true
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_MIDDLE:
		dragging = event.pressed
	elif event is InputEventMouseButton and event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT] and not event.pressed:
		if press_button == 0: return
		var point := source_point(event.position)
		if point.x < 0: point = press_point
		var args := {"kind": "drag" if point.distance_to(press_point) > 4 else "click", "x": press_point.x, "y": press_point.y, "button": press_button, "to_x": point.x, "to_y": point.y}
		press_button = 0
		input_requested.emit(args)
		accept_event()
	elif event is InputEventMouseButton and event.pressed:
		grab_focus()
		if event.ctrl_pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			if texture == null: return
			var previous := display_scale if display_scale > 0 else image_rect.size.x / texture.get_width()
			display_scale = clampf(previous * (1.1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.1), 0.35, 3.0)
			view_offset = Vector2.ZERO
			queue_redraw()
			return
		var point := source_point(event.position)
		if point.x < 0:
			return
		if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			if _map_controls_available():
				# Coalesce a burst into one original zoom step per rendered frame.
				if zoom_pending != 0 and signi(zoom_pending) != (1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -1):
					zoom_pending = 0
				zoom_pending = 1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -1
				zoom_anchor = point
			accept_event()
			return
		if event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
			press_point = point
			press_button = 1 if event.button_index == MOUSE_BUTTON_LEFT else 2
			return
		return
	elif event is InputEventKey:
		if _map_controls_available() and not event.ctrl_pressed and not event.alt_pressed:
			if event.keycode in [KEY_W, KEY_A, KEY_S, KEY_D]:
				if event.pressed: pan_keys[event.keycode] = true
				else: pan_keys.erase(event.keycode)
				accept_event()
				return
			if event.keycode in [KEY_EQUAL, KEY_PLUS, KEY_KP_ADD, KEY_MINUS, KEY_UNDERSCORE, KEY_KP_SUBTRACT]:
				if event.pressed and not event.echo:
					zoom_pending = -1 if event.keycode in [KEY_MINUS, KEY_UNDERSCORE, KEY_KP_SUBTRACT] else 1
					zoom_anchor = _map_center()
				accept_event()
				return
		var virtual_key := int(event.keycode)
		var special := {KEY_ESCAPE: 27, KEY_ENTER: 13, KEY_KP_ENTER: 13, KEY_TAB: 9, KEY_BACKSPACE: 8,
			KEY_DELETE: 46, KEY_UP: 38, KEY_DOWN: 40, KEY_LEFT: 37, KEY_RIGHT: 39,
			KEY_HOME: 36, KEY_END: 35, KEY_PAGEUP: 33, KEY_PAGEDOWN: 34,
			KEY_SHIFT: 16, KEY_CTRL: 17, KEY_ALT: 18, KEY_INSERT: 45,
			KEY_EQUAL: 187, KEY_PLUS: 187, KEY_MINUS: 189, KEY_UNDERSCORE: 189,
			KEY_BRACKETLEFT: 219, KEY_BRACKETRIGHT: 221, KEY_BACKSLASH: 220,
			KEY_SEMICOLON: 186, KEY_APOSTROPHE: 222, KEY_COMMA: 188,
			KEY_PERIOD: 190, KEY_SLASH: 191, KEY_QUOTELEFT: 192,
			KEY_KP_ADD: 107, KEY_KP_SUBTRACT: 109, KEY_KP_MULTIPLY: 106,
			KEY_KP_DIVIDE: 111, KEY_KP_PERIOD: 110}
		if special.has(event.keycode):
			virtual_key = special[event.keycode]
		elif event.keycode >= KEY_F1 and event.keycode <= KEY_F12:
			virtual_key = 112 + int(event.keycode - KEY_F1)
		elif event.keycode >= KEY_KP_0 and event.keycode <= KEY_KP_9:
			virtual_key = 96 + int(event.keycode - KEY_KP_0)
		if virtual_key >= 8 and virtual_key <= 255:
			var args := {"kind": "key", "key": virtual_key, "pressed": event.pressed, "repeat": event.echo}
			if event.pressed: held_keys[virtual_key] = true
			else: held_keys.erase(virtual_key)
			if event.pressed and event.unicode >= 32:
				args["text"] = char(event.unicode)
			input_requested.emit(args)
			accept_event()

func _map_controls_available() -> bool:
	return frame.get("screen", "") in ["PlayScreenClass", "PlayScreenClass2"] and not frame.get("busy", false) and not frame.get("map_rect", []).is_empty()

func _map_center() -> Vector2i:
	var rect: Array = frame.get("map_rect", [])
	if rect.size() == 4: return Vector2i(int(rect[0] + rect[2] / 2), int(rect[1] + rect[3] / 2))
	return Vector2i(texture.get_size() / 2) if texture != null else Vector2i.ZERO

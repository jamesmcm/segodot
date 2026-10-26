extends Control
## Native overview shared by the game and native map. It never forwards clicks to UI below it.
signal navigate(coord: Vector2i)
const HexMap = preload("res://scripts/hex_map.gd")
var map: Control
var expand_button: Button
var close_button: Button
var header: Control
var dragging := false
var positioned := false
var manual_position := Vector2.ZERO
var expanded := false
var frame: Dictionary = {}
var world: RefCounted
var viewport: SubViewport
var preview: SubViewportContainer
var marker_clip: Control
var inset_right := 0.0
var inset_bottom := 0.0
var fitted_map: Dictionary = {}
var fitted_size := Vector2.ZERO
var image_refreshes := 0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	map = HexMap.new()
	map.overview = true
	map.wrap_render = false
	preview = SubViewportContainer.new()
	preview.stretch = true
	add_child(preview)
	viewport = SubViewport.new()
	viewport.disable_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	preview.add_child(viewport)
	viewport.add_child(map)
	# Cache the expensive overview terrain/sprites. Only the small camera outline
	# redraws during main-map navigation, outside the cached viewport.
	marker_clip = Control.new()
	marker_clip.clip_contents = true
	marker_clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(marker_clip)
	map.marker_layer.reparent(marker_clip, false)
	map.hex_selected.connect(func(coord): navigate.emit(coord))
	header = Control.new()
	header.mouse_default_cursor_shape = Control.CURSOR_DRAG
	header.gui_input.connect(_drag_header)
	add_child(header)
	expand_button = Button.new()
	expand_button.text = "⤢"
	expand_button.tooltip_text = "Expand / collapse minimap"
	expand_button.pressed.connect(
		func():
			expanded = not expanded
			layout()
	)
	add_child(expand_button)
	close_button = Button.new()
	close_button.text = "×"
	close_button.tooltip_text = "Close minimap"
	close_button.pressed.connect(hide)
	add_child(close_button)
	resized.connect(_fit)
	# SubViewportContainer also changes its update mode during visibility propagation.
	visibility_changed.connect(
		func():
			if not visible:
				dragging = false
			_refresh_image.call_deferred()
	)
	get_parent().resized.connect(layout)
	layout()


func layout() -> void:
	var available: Vector2 = get_parent().size
	var width := minf(640 if expanded else 340, available.x * (0.6 if expanded else 0.28))
	var ratio := 0.6
	if world != null:
		ratio = (world.height + 0.5) * 96.0 / ((world.width - 1) * 106.0 + 128.0)
	var height := minf(width * ratio + 28, available.y * (0.65 if expanded else 0.36))
	size = Vector2(width, maxf(120, height))
	# Keep the overview inside map space, left of the right-hand controls and above
	# the order/status strip. Its old bottom-right anchor covered weather/order buttons.
	var right_margin := 16.0 + inset_right
	var bottom := available.y - 16 - inset_bottom
	var map_rect: Array = frame.get("map_rect", [])
	if map_rect.size() == 4:
		bottom = float(map_rect[1]) + float(map_rect[3]) - 84
	position = (
		_clamped(manual_position)
		if positioned
		else Vector2(maxf(8, available.x - size.x - right_margin), maxf(76, bottom - size.y))
	)
	_fit()


func _clamped(point: Vector2) -> Vector2:
	var room: Vector2 = get_parent().size
	return point.clamp(Vector2.ZERO, Vector2(maxf(0, room.x - size.x), maxf(0, room.y - size.y)))


func _drag_header(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		dragging = event.pressed
		header.accept_event()
	elif event is InputEventMouseMotion and dragging:
		position = _clamped(position + event.relative)
		manual_position = position
		positioned = true
		header.accept_event()


func _fit() -> void:
	if map == null:
		return
	preview.position = Vector2(4, 26)
	preview.size = size - Vector2(8, 30)
	marker_clip.position = preview.position
	marker_clip.size = preview.size
	map.position = Vector2.ZERO
	map.size = size - Vector2(8, 30)
	header.position = Vector2.ZERO
	header.size = Vector2(maxf(1, size.x - 66), 26)
	expand_button.position = Vector2(size.x - 64, 1)
	expand_button.size = Vector2(30, 24)
	close_button.position = Vector2(size.x - 32, 1)
	close_button.size = Vector2(30, 24)
	if world != null and (world.data.map != fitted_map or preview.size != fitted_size):
		map.frame_map()
		fitted_map = world.data.map
		fitted_size = preview.size
		_refresh_image()
	queue_redraw()


func set_world(value: RefCounted) -> void:
	world = value
	if world == null:
		map.clear_world()
	else:
		map.set_world(world)
	if world == null:
		visible = false
	layout()
	_refresh_image()


func _refresh_image() -> void:
	if viewport != null:
		var draw_image := world != null and is_visible_in_tree()
		if draw_image:
			image_refreshes += 1
		viewport.render_target_update_mode = (
			SubViewport.UPDATE_ONCE if draw_image else SubViewport.UPDATE_DISABLED
		)


func accept_counters(data: Dictionary) -> String:
	var error: String = map.accept_counters(data)
	if error.is_empty():
		_refresh_image()
	return error


func accept_manifest(data: Dictionary, directory: String) -> String:
	var error: String = map.accept_manifest(data, directory)
	_refresh_image()
	return error


func set_frame(value: Dictionary) -> void:
	frame = value
	layout()
	map.camera_frame = value
	map.marker_layer.queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.02, 0.03, 0.04, 0.96))
	draw_rect(Rect2(Vector2.ZERO, size), Color("7b725d"), false, 2)
	draw_string(
		ThemeDB.fallback_font,
		Vector2(8, 18),
		"MINIMAP · drag title to move",
		HORIZONTAL_ALIGNMENT_LEFT,
		size.x - 74,
		12,
		Color("e6dcc3")
	)

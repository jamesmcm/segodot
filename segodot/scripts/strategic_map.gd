extends Control
## Floating strategic map. Reuses the continuous native map renderer; the frame is draggable by
## its header, resizable from the lower-right grip, and supports wheel zoom plus right-drag pan.
signal closed
signal camera_requested(coord: Vector2i)
signal original_requested
const HexMap = preload("res://scripts/hex_map.gd")
const MIN_SIZE := Vector2(420, 300)
var panel: PanelContainer
var header: Control
var title: Label
var close_button: Button
var map_view: Control
var detail: Label
var info_panel: PanelContainer
var selected := Vector2i(-1, -1)
var resize_grip: ColorRect
var dragging := false
var resizing := false
var world: RefCounted
var manifest: Dictionary = {}
var asset_dir := ""


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel = PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.add_theme_stylebox_override("panel", _panel_style())
	add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 1)
	panel.add_child(column)
	header = HBoxContainer.new()
	header.custom_minimum_size.y = 30
	header.mouse_filter = Control.MOUSE_FILTER_STOP
	column.add_child(header)
	title = Label.new()
	title.text = "STRATEGIC MAP"
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", Color("e6dcc3"))
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header.add_child(title)
	var original := Button.new()
	original.text = "Filters…"
	original.tooltip_text = "Open the original strategic map controls and thematic filters"
	original.pressed.connect(
		func():
			hide()
			original_requested.emit()
	)
	header.add_child(original)
	var mode := CheckButton.new()
	mode.text = "Nations"
	mode.button_pressed = true
	mode.toggled.connect(
		func(value):
			map_view.political = value
			map_view._rebuild_overlays()
			map_view._update_camera()
	)
	header.add_child(mode)
	close_button = Button.new()
	close_button.text = "×"
	close_button.tooltip_text = "Close the strategic map"
	close_button.custom_minimum_size = Vector2(34, 26)
	close_button.pressed.connect(
		func():
			visible = false
			closed.emit()
	)
	header.add_child(close_button)
	map_view = HexMap.new()
	map_view.political = true
	map_view.fill_map = true
	map_view.wrap_render = false
	map_view.city_labels = true
	map_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	map_view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_child(map_view)
	map_view.hex_selected.connect(_select)
	info_panel = PanelContainer.new()
	info_panel.custom_minimum_size = Vector2(0, 80)
	info_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info_panel.clip_contents = true
	var info_style := StyleBoxFlat.new()
	info_style.bg_color = Color(0.02, 0.025, 0.03, 0.96)
	info_style.border_color = Color("54492f")
	info_style.border_width_top = 1
	info_style.content_margin_left = 10
	info_style.content_margin_right = 10
	info_style.content_margin_top = 5
	info_style.content_margin_bottom = 5
	info_panel.add_theme_stylebox_override("panel", info_style)
	column.add_child(info_panel)
	detail = Label.new()
	detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	detail.custom_minimum_size = Vector2(0, 56)
	detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail.max_lines_visible = 3
	detail.clip_text = true
	detail.add_theme_font_size_override("font_size", 14)
	detail.add_theme_color_override("font_color", Color("e8dcc0"))
	detail.text = "Select a hex to inspect its regime, terrain and known formations."
	info_panel.add_child(detail)
	resize_grip = ColorRect.new()
	resize_grip.color = Color("6f6a5c")
	resize_grip.mouse_filter = Control.MOUSE_FILTER_STOP
	resize_grip.mouse_default_cursor_shape = Control.CURSOR_FDIAGSIZE
	add_child(resize_grip)
	header.gui_input.connect(_header_input)
	resize_grip.gui_input.connect(_grip_input)
	panel.position = Vector2(140, 110)
	panel.size = Vector2(900, 620)
	_layout()
	visible = false


func _panel_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.055, 0.075, 0.095, 0.97)
	style.border_color = Color("7b725d")
	style.set_border_width_all(2)
	style.set_corner_radius_all(4)
	style.content_margin_left = 2
	style.content_margin_right = 2
	style.content_margin_top = 2
	style.content_margin_bottom = 2
	return style


func set_world(value: RefCounted) -> void:
	world = value
	if value == null:
		map_view.clear_world()
		return
	map_view.set_world(value)
	if not manifest.is_empty():
		map_view.accept_manifest(manifest, asset_dir)


func accept_manifest(data: Dictionary, directory: String) -> String:
	manifest = data
	asset_dir = directory
	if world == null:
		return ""
	var error: String = map_view.accept_manifest(data, directory)
	if not error.is_empty():
		return error
	return ""


func _select(coord: Vector2i) -> void:
	selected = coord
	map_view.selected = coord
	map_view.marker_layer.queue_redraw()
	if world != null and world.hexes.has(coord):
		var hex: Dictionary = world.hexes[coord]
		var owner := int(hex.regime)
		var owned := 0
		var cities := 0
		var formations := 0
		for other: Dictionary in world.hexes.values():
			if int(other.regime) == owner and other.visibility != "unknown":
				owned += 1
				if other.get("is_city", false):
					cities += 1
		for stack: Array in world.units.values():
			formations += stack.size()
		var where := str(hex.get("location", ""))
		if where.is_empty():
			where = "open hex"
		var visibility := str(hex.visibility).capitalize()
		detail.text = (
			"%s (%d,%d) · %s · %s\n%s · %d hexes · %d cities · %d own formations · %d contacts"
			% [
				where,
				coord.x,
				coord.y,
				world.terrain_name(hex),
				visibility,
				world.regime_name(owner) if owner >= 0 else "Unclaimed",
				owned,
				cities,
				formations,
				world.contacts.size()
			]
		)
		tooltip_text = detail.text
	camera_requested.emit(coord)


func open() -> void:
	visible = true
	_layout()
	# The info strip changes the map height; frame after the container has laid out.
	if world != null:
		map_view.call_deferred("frame_map")
	if selected != Vector2i(-1, -1):
		_select(selected)


func _layout() -> void:
	panel.position.x = clampf(panel.position.x, 0, maxf(0, size.x - panel.size.x))
	panel.position.y = clampf(panel.position.y, 0, maxf(0, size.y - panel.size.y))
	var grip := Vector2(16, 16)
	resize_grip.position = panel.position + panel.size - grip
	resize_grip.size = grip


func _header_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		dragging = event.pressed
		if dragging:
			raise_window()
	elif event is InputEventMouseMotion and dragging:
		panel.position += event.relative
		_layout()
		get_viewport().set_input_as_handled()


func _grip_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		resizing = event.pressed
		if resizing:
			raise_window()
	elif event is InputEventMouseMotion and resizing:
		panel.size = Vector2(
			clampf(
				panel.size.x + event.relative.x,
				MIN_SIZE.x,
				maxf(MIN_SIZE.x, size.x - panel.position.x)
			),
			clampf(
				panel.size.y + event.relative.y,
				MIN_SIZE.y,
				maxf(MIN_SIZE.y, size.y - panel.position.y)
			)
		)
		_layout()
		get_viewport().set_input_as_handled()


func raise_window() -> void:
	var parent := get_parent()
	if parent != null:
		parent.move_child(self, parent.get_child_count() - 1)


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED and panel != null:
		_layout()

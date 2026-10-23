extends Control
## Native overview shared by the game and native map. It never forwards clicks to UI below it.
signal navigate(coord: Vector2i)
const HexMap = preload("res://scripts/hex_map.gd")
var map: Control
var expand_button: Button
var expanded := false
var frame: Dictionary = {}
var world: RefCounted

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	map = HexMap.new()
	map.overview = true
	add_child(map)
	map.hex_selected.connect(func(coord): navigate.emit(coord))
	expand_button = Button.new()
	expand_button.text = "⤢"
	expand_button.tooltip_text = "Expand / collapse minimap"
	expand_button.pressed.connect(func():
		expanded = not expanded
		layout())
	add_child(expand_button)
	resized.connect(_fit)
	get_parent().resized.connect(layout)
	layout()

func layout() -> void:
	var available: Vector2 = get_parent().size
	var width := minf(720 if expanded else 420, available.x * (0.65 if expanded else 0.32))
	var ratio := 0.6
	if world != null: ratio = (world.height + 0.5) * 96.0 / ((world.width - 1) * 106.0 + 128.0)
	var height := minf(width * ratio + 28, available.y * (0.65 if expanded else 0.36))
	size = Vector2(width, maxf(120, height))
	position = available - size - Vector2(14, 14)
	_fit()

func _fit() -> void:
	if map == null: return
	map.position = Vector2(4, 26)
	map.size = size - Vector2(8, 30)
	expand_button.position = Vector2(size.x - 32, 1)
	expand_button.size = Vector2(30, 24)
	if world != null: map.frame_map()
	queue_redraw()

func set_world(value: RefCounted) -> void:
	world = value
	if world == null:
		map.clear_world()
	else: map.set_world(world)
	visible = world != null
	layout()

func accept_manifest(data: Dictionary, directory: String) -> String:
	return map.accept_manifest(data, directory)

func set_frame(value: Dictionary) -> void:
	frame = value
	map.camera_frame = value
	map.marker_layer.queue_redraw()

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.02, 0.03, 0.04, 0.96))
	draw_rect(Rect2(Vector2.ZERO, size), Color("7b725d"), false, 2)
	draw_string(ThemeDB.fallback_font, Vector2(8, 18), "MINIMAP · click to move camera", HORIZONTAL_ALIGNMENT_LEFT, size.x - 44, 12, Color("e6dcc3"))

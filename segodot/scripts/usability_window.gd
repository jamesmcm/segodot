extends Window
## Reusable non-modal, resizable information window; content comes from adapters.

signal layout_changed(panel_id: String, rect: Rect2i)

@export var panel_id := ""
var last_rect := Rect2i()
@onready var content: VBoxContainer = %Content


func _ready() -> void:
	close_requested.connect(hide)
	size_changed.connect(_remember)


func _process(_delta: float) -> void:
	if visible and Rect2i(position, size) != last_rect:
		_remember()


func restore(rect: Array) -> void:
	if rect.size() != 4:
		return
	var available := get_tree().root.size
	size = Vector2i(
		clampi(int(rect[2]), min_size.x, available.x), clampi(int(rect[3]), min_size.y, available.y)
	)
	position = Vector2i(
		clampi(int(rect[0]), 0, maxi(0, available.x - size.x)),
		clampi(int(rect[1]), 0, maxi(0, available.y - size.y))
	)


func _remember() -> void:
	if visible:
		last_rect = Rect2i(position, size)
		layout_changed.emit(panel_id, last_rect)

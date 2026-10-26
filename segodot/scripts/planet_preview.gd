extends Window
## Read-only planet overview. The controller supplies already shroud-filtered data.

const MapView = preload("res://scripts/hex_map.gd")

@onready var map: MapView = %Map
@onready var shroud: Label = %Shroud


func _ready() -> void:
	map.resized.connect(_fit_map)


func close_preview() -> void:
	hide()
	shroud.hide()
	map.navigation_keys.clear()
	map.clear_world()


func _fit_map() -> void:
	if map.world != null:
		map.frame_map()

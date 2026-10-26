extends Control
## Original slider artwork, with native pointer capture and immediate thumb movement.
signal committed(value: int)
const Art = preload("res://scripts/native_art.gd")
var minimum := 0
var maximum := 100
var value := 0
var editable := true
var dragging := false
var thumb: Control
var grip := 20.0


func configure(entry: Dictionary, commands: Array, assets: RefCounted) -> void:
	set_meta("document_key", str(entry.get("key", "")))
	minimum = int(entry.get("min", 0))
	maximum = int(entry.get("max", 100))
	value = clampi(int(entry.get("value", 0)), minimum, maximum)
	grip = maxf(20, roundf(size.x / 10))
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	focus_mode = Control.FOCUS_ALL
	var base: Array = []
	var handle: Array = []
	var left := INF
	for command: Dictionary in commands:
		var copy := command.duplicate(true)
		if str(copy.get("image_path", "")).to_lower().contains("button marc"):
			handle.append(copy)
			left = minf(left, float(copy.x))
		else:
			base.append(copy)
	var background := Art.new()
	add_child(background)
	background.size = size
	background.configure(base, assets)
	thumb = Art.new()
	add_child(thumb)
	thumb.size = Vector2(grip, size.y)
	for command: Dictionary in handle:
		command.x = float(command.x) - left
	thumb.configure(handle, assets)
	_update_thumb()


func _update_thumb() -> void:
	if thumb == null:
		return
	thumb.position.x = (
		size.y
		+ roundf(
			(
				maxf(0, size.x - grip - 2 * size.y)
				* float(value - minimum)
				/ maxi(1, maximum - minimum)
			)
		)
	)


func _pointer(x: float) -> void:
	value = clampi(
		(
			roundi(
				(x - size.y - grip / 2) / maxf(1, size.x - grip - 2 * size.y) * (maximum - minimum)
			)
			+ minimum
		),
		minimum,
		maximum
	)
	_update_thumb()


func _gui_input(event: InputEvent) -> void:
	if not editable:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			grab_focus()
			if event.position.x < size.y:
				value = maxi(minimum, value - 1)
				_update_thumb()
				committed.emit(value)
			elif event.position.x > size.x - size.y:
				value = mini(maximum, value + 1)
				_update_thumb()
				committed.emit(value)
			else:
				dragging = true
				_pointer(event.position.x)
		elif dragging:
			_pointer(event.position.x)
			dragging = false
			committed.emit(value)
		accept_event()
	elif event is InputEventMouseMotion and dragging:
		_pointer(event.position.x)
		accept_event()
	elif (
		event is InputEventKey
		and event.pressed
		and event.keycode in [KEY_LEFT, KEY_RIGHT, KEY_HOME, KEY_END]
	):
		value = (
			minimum
			if event.keycode == KEY_HOME
			else (
				maximum
				if event.keycode == KEY_END
				else clampi(value + (-1 if event.keycode == KEY_LEFT else 1), minimum, maximum)
			)
		)
		_update_thumb()
		committed.emit(value)
		accept_event()

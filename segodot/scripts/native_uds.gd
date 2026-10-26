extends Control
## Native viewport and per-control hit targets for the original resolved UDS document.
signal action(arguments: Dictionary)
const DocumentSlider = preload("res://scripts/native_uds_slider.gd")
const Art = preload("res://scripts/native_art.gd")
var descriptor: Dictionary
var scroll: ScrollContainer
var target := ""
var state_id := ""
var writable := true


func configure(
	data: Dictionary, assets: RefCounted, id: String, state: String, enabled: bool
) -> void:
	descriptor = data
	target = id
	state_id = state
	writable = enabled
	mouse_filter = Control.MOUSE_FILTER_STOP
	scroll = ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	add_child(scroll)
	var content := Control.new()
	content.custom_minimum_size = Vector2(
		maxf(1, size.x - 18), float(data.get("content_height", size.y))
	)
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.mouse_filter = Control.MOUSE_FILTER_PASS
	scroll.add_child(content)
	var art := Art.new()
	content.add_child(art)
	art.size = content.custom_minimum_size
	var paper: Array = data.get("art", []).duplicate(true)
	var slider_art: Dictionary = {}
	for entry: Dictionary in data.get("uds_controls", []):
		if entry.type != "slider":
			continue
		var r: Array = entry.rect
		var commands: Array = []
		var keep: Array = []
		for command: Dictionary in paper:
			var x := float(command.get("x", -1))
			var y := float(command.get("y", -1))
			if (
				x >= float(r[0])
				and x < float(r[0]) + float(r[2])
				and y >= float(r[1])
				and y < float(r[1]) + float(r[3])
			):
				var copy := command.duplicate(true)
				copy.x = x - float(r[0])
				copy.y = y - float(r[1])
				commands.append(copy)
			else:
				keep.append(command)
		slider_art[int(entry.hit)] = commands
		paper = keep
	art.configure(paper, assets)
	var captions := Art.new()
	content.add_child(captions)
	captions.size = content.custom_minimum_size
	captions.configure(data.get("uds_captions", []), assets)
	for entry: Dictionary in data.get("uds_controls", []):
		var r: Array = entry.rect
		var rect := Rect2(float(r[0]), float(r[1]), float(r[2]), float(r[3]))
		var hit := int(entry.hit)
		var control: Control
		if entry.type == "slider":
			var slider := DocumentSlider.new()
			slider.size = rect.size
			slider.editable = writable and entry.get("enabled", true)
			slider.configure(entry, slider_art.get(hit, []), assets)
			slider.committed.connect(func(value): _submit(hit, value))
			control = slider
		else:
			var button := Button.new()
			button.flat = true
			button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
			button.focus_mode = Control.FOCUS_NONE
			button.disabled = not writable or not entry.get("enabled", true)
			for style: String in ["normal", "hover", "pressed", "focus", "disabled"]:
				button.add_theme_stylebox_override(style, StyleBoxEmpty.new())
			button.pressed.connect(func(): _submit(hit))
			control = button
		content.add_child(control)
		control.set_meta("document_key", str(entry.get("key", "")))
		control.set_meta("document_element", int(entry.get("element", -1)))
		control.position = rect.position
		control.size = rect.size
		control.tooltip_text = str(entry.get("description", entry.get("label", "")))
	scroll.set_deferred("scroll_vertical", int(data.get("scroll_y", 0)))


func _submit(hit: int, value: Variant = null) -> void:
	if not writable:
		return
	var args := {
		"kind": "uds",
		"target": target,
		"hit": hit,
		"scroll_y": scroll.scroll_vertical,
		"state_id": state_id,
		"control_token": str(descriptor.get("control_token", ""))
	}
	if value != null:
		args["value"] = int(value)
	action.emit(args)

extends Node
## Native Godot text and confirmation windows for the original synchronous game prompts.
const NativeTheme = preload("res://scripts/native_theme.gd")
signal action(arguments: Dictionary)
var window: Window
var ui_theme: Theme
var dialog_id := ""
var fields: Dictionary = {}
var descriptor: Dictionary = {}
var runtime_dir := ""


func present(data: Dictionary) -> void:
	if not data.get("active", false):
		if is_instance_valid(window):
			window.queue_free()
		dialog_id = ""
		return
	if data.get("dialog_id", "") == dialog_id:
		return
	if is_instance_valid(window):
		window.queue_free()
	descriptor = data
	dialog_id = str(data.dialog_id)
	fields.clear()
	if data.get("kind") == "file":
		var picker := FileDialog.new()
		picker.title = str(data.get("title", "Shadow Empire"))
		picker.access = FileDialog.ACCESS_FILESYSTEM
		picker.file_mode = (
			FileDialog.FILE_MODE_SAVE_FILE
			if data.get("save", false)
			else FileDialog.FILE_MODE_OPEN_FILE
		)
		var filters: Array = str(data.get("filter", "")).split("|")
		for i in range(0, filters.size() - 1, 2):
			picker.add_filter(str(filters[i + 1]), str(filters[i]))
		var directory := str(data.get("directory", "")).replace("\\", "/")
		if directory.begins_with("Z:"):
			directory = directory.substr(2)
		elif directory.begins_with("C:"):
			directory = runtime_dir.path_join("compatdata/pfx/drive_c").path_join(
				directory.substr(3)
			)
		if DirAccess.dir_exists_absolute(directory):
			picker.current_dir = directory
		picker.current_file = str(data.get("filename", "")).replace("\\", "/").get_file()
		add_child(picker)
		window = picker
		picker.file_selected.connect(
			func(path): action.emit({"dialog_id": dialog_id, "button": "1", "text": path})
		)
		picker.canceled.connect(func(): action.emit({"dialog_id": dialog_id, "button": "2"}))
		picker.popup_centered_ratio(0.8)
		return
	window = Window.new()
	window.theme = ui_theme if ui_theme != null else NativeTheme.build("")
	window.title = str(data.get("title", "Shadow Empire"))
	window.transient = true
	window.exclusive = true
	window.min_size = Vector2i(500, 240)
	window.size = Vector2i(720, 440)
	if data.get("kind") in ["message", "input", "choice", "color"]:
		var lines := 0
		for line: String in str(data.get("prompt", "")).split("\n"):
			lines += maxi(1, ceili(line.length() / 65.0))
		window.min_size = Vector2i(480, 180)
		window.size = Vector2i(
			640, clampi(125 + lines * 26 + (50 if data.kind == "input" else 0), 180, 700)
		)
		if data.kind == "color":
			window.min_size = Vector2i(520, 520)
			window.size = Vector2i(620, 610)
	add_child(window)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side: String in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 18)
	window.add_child(margin)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 12)
	margin.add_child(column)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(scroll)
	var contents := VBoxContainer.new()
	contents.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	contents.add_theme_constant_override("separation", 10)
	scroll.add_child(contents)
	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_END
	column.add_child(buttons)
	if data.get("kind") in ["message", "input", "choice", "color"]:
		var prompt := str(data.get("prompt", ""))
		if not prompt.is_empty():
			_label(contents, prompt)
		if data.kind == "choice":
			var choice := OptionButton.new()
			for entry: Dictionary in data.get("choices", []):
				choice.add_item(str(entry.text), int(entry.id))
			choice.disabled = choice.item_count == 0
			contents.add_child(choice)
			fields["choice"] = choice
		if data.kind == "input":
			var input := LineEdit.new()
			input.text = str(data.get("default", ""))
			input.select_all()
			input.add_theme_font_size_override("font_size", 18)
			contents.add_child(input)
			fields["text"] = input
			input.text_submitted.connect(func(_text): _submit("1"))
			input.call_deferred("grab_focus")
		if data.kind == "color":
			var picker := ColorPicker.new()
			var rgb: Array = data.get("color", [255, 255, 255])
			picker.color = Color8(
				clampi(int(rgb[0]), 0, 255),
				clampi(int(rgb[1]), 0, 255),
				clampi(int(rgb[2]), 0, 255)
			)
			picker.edit_alpha = false
			picker.presets_visible = true
			picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			picker.size_flags_vertical = Control.SIZE_EXPAND_FILL
			contents.add_child(picker)
			fields["color"] = picker
		for button: Dictionary in data.buttons:
			var control := _button(buttons, str(button.text), str(button.id))
			if data.kind == "message" and str(button.id) == str(data.get("default_button", "1")):
				control.call_deferred("grab_focus")
	else:
		for entry: Dictionary in data.get("controls", []):
			var control: Control
			match entry.kind:
				"label":
					_label(contents, str(entry.text))
					continue
				"button":
					_button(
						buttons,
						str(entry.text).replace("&", ""),
						str(entry.id),
						entry.get("enabled", true)
					)
					continue
				"text":
					var text := TextEdit.new()
					text.text = str(entry.text)
					text.editable = not entry.get("read_only", false)
					text.editable = text.editable and entry.get("enabled", true)
					text.custom_minimum_size.y = 100 if "\n" in text.text else 50
					control = text
				"choice":
					var choice := OptionButton.new()
					for option: String in entry.get("items", []):
						choice.add_item(option)
					choice.select(int(entry.get("selected", -1)))
					choice.disabled = not entry.get("enabled", true)
					control = choice
				"check":
					var check := CheckBox.new()
					check.text = str(entry.text)
					check.button_pressed = entry.get("checked", false)
					check.disabled = not entry.get("enabled", true)
					control = check
				"number":
					var number := SpinBox.new()
					number.min_value = float(entry.get("min", 0))
					number.max_value = float(entry.get("max", 100))
					number.value = float(entry.get("value", 0))
					number.editable = entry.get("enabled", true)
					control = number
				_:
					continue
			control.add_theme_font_size_override("font_size", 18)
			contents.add_child(control)
			fields[str(entry.id)] = control
	window.window_input.connect(
		func(event):
			if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
				_close_requested()
				window.set_input_as_handled()
	)
	window.close_requested.connect(_close_requested)
	window.popup_centered()


func _label(parent: Node, text: String) -> void:
	var label := RichTextLabel.new()
	label.text = text.replace("\\n", "\n")
	label.fit_content = true
	label.selection_enabled = true
	label.add_theme_font_size_override("normal_font_size", 18)
	label.custom_minimum_size.x = 430
	parent.add_child(label)


func _button(parent: Node, title: String, id: String, enabled: bool = true) -> Button:
	var button := Button.new()
	button.text = title
	button.disabled = not enabled
	button.custom_minimum_size = Vector2(90, 38)
	button.pressed.connect(func(): _submit(id))
	parent.add_child(button)
	return button


func _submit(button: String) -> void:
	var args := {"dialog_id": dialog_id, "button": button}
	if descriptor.get("kind") == "input" and fields.has("text"):
		args["text"] = fields.text.text
	if descriptor.get("kind") == "choice" and fields.has("choice") and fields.choice.selected >= 0:
		args["text"] = str(fields.choice.get_selected_id())
	if descriptor.get("kind") == "color" and fields.has("color"):
		var chosen: Color = fields.color.color
		args["text"] = (
			"#%02x%02x%02x"
			% [roundi(chosen.r * 255.0), roundi(chosen.g * 255.0), roundi(chosen.b * 255.0)]
		)
	var values := {}
	for id: String in fields:
		var field: Control = fields[id]
		if field is TextEdit or field is LineEdit:
			values[id] = field.text
		elif field is OptionButton:
			values[id] = field.selected
		elif field is CheckBox:
			values[id] = field.button_pressed
		elif field is SpinBox:
			values[id] = field.value
	args["values"] = values
	action.emit(args)


func _close_requested() -> void:
	if descriptor.get("kind") == "form":
		_submit("close")
	else:
		var fallback := "1"
		for button: Dictionary in descriptor.get("buttons", []):
			fallback = str(button.id)
			if fallback == "2":
				break
		_submit(fallback)

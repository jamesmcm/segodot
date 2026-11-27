extends VBoxContainer
## Searchable binding editor shared by the in-game shortcut reference and presets.

signal binding_changed(key: String, binding: String)
signal preset_changed(modern: bool)

const Shortcuts = preload("res://scripts/shortcuts.gd")

var settings: RefCounted
var modern := false
var wasd := false
var preset: OptionButton
var search: LineEdit
var rows: VBoxContainer
var status: Label
var capture_field: LineEdit


func configure(source: RefCounted, modern_preset: bool, wasd_pan: bool) -> void:
	settings = source
	modern = modern_preset
	wasd = wasd_pan
	preset = OptionButton.new()
	preset.add_item("Classic: original commands and arrow-key panning")
	preset.add_item("Modern: WASD panning; Shift+A / Shift+S for attack / strategic move")
	preset.select(1 if modern else 0)
	add_child(preset)
	preset.item_selected.connect(
		func(index):
			modern = index == 1
			preset_changed.emit(modern)
			_refresh()
	)
	search = LineEdit.new()
	search.placeholder_text = "Search shortcuts or keys…"
	add_child(search)
	search.text_changed.connect(func(_text): _refresh())
	status = Label.new()
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.text = (
		"Save a chord such as Ctrl+K or Shift+S, capture keys, "
		+ "or save an empty value to unbind. Custom bindings override presets."
	)
	add_child(status)
	rows = VBoxContainer.new()
	add_child(rows)
	get_window().window_input.connect(_capture)
	_refresh()


func sync(modern_preset: bool, wasd_pan: bool) -> void:
	modern = modern_preset
	wasd = wasd_pan
	if is_instance_valid(preset):
		preset.select(1 if modern else 0)
	capture_field = null
	_refresh()


func _refresh() -> void:
	for child: Node in rows.get_children():
		rows.remove_child(child)
		child.queue_free()
	var query := search.text.to_lower().strip_edges()
	for entry: Dictionary in Shortcuts.definitions(modern, wasd):
		var current := str(settings.get_value("shortcuts", str(entry.key), entry.binding))
		if not query.is_empty():
			var haystack := (
				(str(entry.label) + " " + str(entry.binding) + " " + current).to_lower()
			)
			if not query in haystack:
				continue
		var row := HBoxContainer.new()
		rows.add_child(row)
		var label := Label.new()
		label.text = str(entry.label)
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(label)
		var field := LineEdit.new()
		field.custom_minimum_size.x = 180
		field.text = current
		row.add_child(field)
		var capture := Button.new()
		capture.text = "Capture"
		row.add_child(capture)
		capture.pressed.connect(
			func():
				capture_field = field
				status.text = "Press the desired key combination (Esc cancels)."
		)
		var save := Button.new()
		save.text = "Save"
		row.add_child(save)
		save.pressed.connect(func(): _save(str(entry.key), field.text))
		var reset := Button.new()
		reset.text = "Reset"
		reset.tooltip_text = "Restore preset default (" + str(entry.binding) + ")"
		row.add_child(reset)
		reset.pressed.connect(
			func():
				field.text = str(entry.binding)
				_save(str(entry.key), str(entry.binding))
		)


func _capture(event: InputEvent) -> void:
	if not is_instance_valid(capture_field) or not event is InputEventKey or not event.pressed:
		return
	if event.keycode == KEY_ESCAPE:
		capture_field = null
		status.text = "Capture canceled."
		get_window().set_input_as_handled()
		return
	var chord := Shortcuts.text(event)
	if chord.is_empty():
		return
	capture_field.text = chord
	capture_field = null
	status.text = "Captured " + chord + ". Press Save to apply."
	get_window().set_input_as_handled()


func _save(key: String, raw_binding: String) -> void:
	var binding := raw_binding.strip_edges()
	if not binding.is_empty() and Shortcuts.parse(binding).is_empty():
		status.text = (
			"Unrecognized binding. Use a letter, digit, function key or named key, "
			+ "with Ctrl/Shift/Alt/Meta as needed."
		)
		return
	for entry: Dictionary in Shortcuts.definitions(modern, wasd):
		if (
			entry.key != key
			and not binding.is_empty()
			and Shortcuts.bindings(entry, settings).any(
				func(chord): return Shortcuts.parse(str(chord)) == Shortcuts.parse(binding)
			)
		):
			status.text = (
				"This chord is already assigned to " + str(entry.label) + ". Unbind it first."
			)
			return
	binding_changed.emit(key, binding)
	status.text = "Binding cleared." if binding.is_empty() else "Binding saved."

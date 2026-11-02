extends VBoxContainer
## Searchable binding editor shared by the in-game shortcut reference and presets.

signal binding_changed(key: String, binding: String)
signal preset_changed(modern: bool)

const Shortcuts = preload("res://scripts/shortcuts.gd")

var settings: RefCounted
var modern := false
var wasd := false
var search: LineEdit
var rows: VBoxContainer
var status: Label
var capture_field: LineEdit


func configure(source: RefCounted, modern_preset: bool, wasd_pan: bool) -> void:
	settings = source
	modern = modern_preset
	wasd = wasd_pan
	var preset := OptionButton.new()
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
	search.placeholder_text = "Search shortcuts…"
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


func _refresh() -> void:
	for child: Node in rows.get_children():
		rows.remove_child(child)
		child.queue_free()
	for entry: Dictionary in Shortcuts.definitions(modern, wasd):
		if (
			not search.text.is_empty()
			and not (
				search.text.to_lower() in (str(entry.label) + " " + str(entry.binding)).to_lower()
			)
		):
			continue
		var row := HBoxContainer.new()
		rows.add_child(row)
		var label := Label.new()
		label.text = str(entry.label)
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(label)
		var field := LineEdit.new()
		field.custom_minimum_size.x = 180
		field.text = str(settings.get_value("shortcuts", str(entry.key), entry.binding))
		row.add_child(field)
		var capture := Button.new()
		capture.text = "Capture"
		row.add_child(capture)
		capture.pressed.connect(
			func():
				capture_field = field
				status.text = "Press the desired key combination."
		)
		var save := Button.new()
		save.text = "Save"
		row.add_child(save)
		save.pressed.connect(func(): _save(str(entry.key), field.text))


func _capture(event: InputEvent) -> void:
	if not is_instance_valid(capture_field) or not event is InputEventKey or not event.pressed:
		return
	var chord := Shortcuts.text(event)
	if chord.is_empty():
		return
	capture_field.text = chord
	capture_field = null
	status.text = "Captured " + chord + ". Press Save to apply."
	get_window().set_input_as_handled()


func _save(key: String, binding: String) -> void:
	if not binding.strip_edges().is_empty() and Shortcuts.parse(binding).is_empty():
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
	status.text = "Binding saved."

extends ScrollContainer
signal action(arguments: Dictionary)
const UsabilityOptions = preload("res://scripts/usability_settings.gd")
var values: Dictionary = {}


func configure(settings: Dictionary) -> void:
	values = settings
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 10)
	add_child(column)
	var title := Label.new()
	title.text = "SEGODOT"
	title.add_theme_font_size_override("font_size", 24)
	column.add_child(title)
	var scale_label := Label.new()
	scale_label.text = "Interface scale: %d%%" % roundi(float(values.get("scale", 1.0)) * 100)
	column.add_child(scale_label)
	var slider := HSlider.new()
	slider.min_value = 0.75
	slider.max_value = 2.0
	slider.step = 0.05
	slider.value = float(values.get("scale", 1.0))
	slider.scrollable = false
	slider.custom_minimum_size.y = 26
	slider.value_changed.connect(
		func(value): scale_label.text = "Interface scale: %d%%" % roundi(value * 100)
	)
	slider.gui_input.connect(
		func(event):
			if event is InputEventKey and event.pressed:
				_scale_commit.call_deferred(slider)
	)
	slider.drag_ended.connect(
		func(changed):
			if changed:
				action.emit({"command": "frontend_setting", "key": "scale", "value": slider.value})
	)
	column.add_child(slider)
	for entry: Array in [
		["terrain_icons", "DasTactic terrain icons"], ["wasd_pan", "WASD map panning (Attack: X)"]
	]:
		var check := CheckBox.new()
		check.text = str(entry[1]) + ("  [ON]" if bool(values.get(entry[0], false)) else "  [OFF]")
		check.button_pressed = bool(values.get(entry[0], false))
		check.toggled.connect(
			func(value):
				check.text = str(entry[1]) + ("  [ON]" if value else "  [OFF]")
				action.emit({"command": "frontend_setting", "key": entry[0], "value": value})
		)
		column.add_child(check)
	for entry: Array in [
		["game_dir", "Game files"],
		["save_dir", "Native saved games"],
		["terrain_mod_dir", "Terrain mod"]
	]:
		var label := Label.new()
		label.text = entry[1]
		column.add_child(label)
		var row := HBoxContainer.new()
		column.add_child(row)
		var field := LineEdit.new()
		field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		field.text = str(values.get(entry[0], ""))
		field.tooltip_text = field.text
		row.add_child(field)
		var apply := Button.new()
		apply.text = "Save path"
		row.add_child(apply)
		apply.pressed.connect(
			func():
				action.emit({"command": "frontend_setting", "key": entry[0], "value": field.text})
		)
	var usability: Dictionary = values.get("usability", {})
	var section := Label.new()
	section.text = "USABILITY AND PLANNED ORDERS"
	section.add_theme_font_size_override("font_size", 20)
	column.add_child(section)
	for key: String in UsabilityOptions.OPTIONS:
		var option: Array = UsabilityOptions.OPTIONS[key]
		var toggle := CheckBox.new()
		toggle.text = str(option[1])
		toggle.clip_text = true
		toggle.tooltip_text = str(option[1])
		toggle.button_pressed = bool(usability.get(key, option[0]))
		toggle.toggled.connect(
			func(enabled):
				action.emit(
					{"command": "frontend_setting", "key": "usability." + key, "value": enabled}
				)
		)
		column.add_child(toggle)
	for key: String in UsabilityOptions.SCALARS:
		var row := HBoxContainer.new()
		column.add_child(row)
		var label := Label.new()
		label.text = key.replace("_", " ").capitalize()
		if key in ["entrenchment_loss_threshold", "low_fuel_reserve_threshold"]:
			label.text += " (%)"
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(label)
		var number := SpinBox.new()
		number.min_value = 0
		number.max_value = 5000 if "ms" in key or "speed" in key else 100
		if key == "tooltip_limit":
			number.min_value = 1
			number.max_value = 12
		number.value = float(usability.get(key, UsabilityOptions.SCALARS[key]))
		number.value_changed.connect(
			func(value):
				action.emit(
					{"command": "frontend_setting", "key": "usability." + key, "value": value}
				)
		)
		row.add_child(number)
	for entry: Array in [
		["units", "Orders & formations"],
		["browse_leader", "Browse leaders"],
		["browse_model", "Compare models"],
		["browse_zone", "Zone dashboard and assets"],
		["browse_research", "Research and councils"],
		["browse_card", "Browse stratagems in hand"],
		["browse_unit", "Formation hierarchy"],
		["browse_reference", "Search mechanics reference"],
		["palette", "Search commands"],
		["logistics", "Logistics inspector"],
		["notifications", "Notifications / checklist"],
		["shortcuts", "Keyboard shortcuts"],
		["centre", "Centre selected formation"]
	]:
		var control := Button.new()
		control.text = str(entry[1])
		control.pressed.connect(
			func():
				action.emit({"command": "frontend_setting", "event": "usability." + str(entry[0])})
		)
		column.add_child(control)
	var note := Label.new()
	note.text = (
		"Scale fits the available window. Paths apply on the next launch. "
		+ "Saves can be loaded from any directory."
	)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(note)
	for entry: Array in [
		["load_save", "Load save…"],
		["fullscreen", "Toggle full screen"],
		["minimap", "Toggle minimap"],
		["battle_reports", "Battle reports"],
		["music", "Toggle music"],
		["refresh", "Refresh state"],
		["quit_desktop", "Quit to desktop"]
	]:
		var button := Button.new()
		button.text = entry[1]
		button.pressed.connect(
			func(): action.emit({"command": "frontend_setting", "event": entry[0]})
		)
		column.add_child(button)


func _scale_commit(slider: HSlider) -> void:
	if is_instance_valid(slider):
		action.emit({"command": "frontend_setting", "key": "scale", "value": slider.value})

extends ScrollContainer
signal action(arguments: Dictionary)
const UsabilityOptions = preload("res://scripts/usability_settings.gd")
const DISPLAY_KEYS := [
	"modern_shortcuts",
	"shortcut_remapping",
	"context_menus",
	"edge_scrolling",
]
const DISPLAY_SCALARS := ["edge_scroll_speed"]
const MOVEMENT_KEYS := [
	"hq_range_overlay",
	"terrain_warnings",
	"entrenchment_warnings",
	"fuel_warnings",
	"multi_turn_movement",
	"queued_strategic_movement",
	"auto_execute_plans",
	"stop_near_enemies",
]
const MOVEMENT_SCALARS := [
	"terrain_penalty_threshold",
	"terrain_warning_share",
	"entrenchment_loss_threshold",
	"low_fuel_reserve_threshold",
]
const TOOLS_KEYS := [
	"command_palette",
	"unit_tracker",
	"notifications",
	"logistics_inspector",
	"nested_tooltips",
	"navigation_history",
	"persistent_panels",
	"screenshot_tools",
	"leader_browser",
	"model_comparison",
	"zone_dashboard",
	"research_overview",
	"stratagem_browser",
	"formation_hierarchy",
	"integrated_reference",
]
const TOOLS_SCALARS := [
	"low_supply_threshold",
	"low_readiness_threshold",
	"tooltip_delay_ms",
	"tooltip_lock_ms",
	"tooltip_limit",
]
static var open_sections: Dictionary = {}
var values: Dictionary = {}


func configure(settings: Dictionary) -> void:
	values = settings
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 8)
	add_child(column)
	var title := Label.new()
	title.text = "SEGODOT"
	title.add_theme_font_size_override("font_size", 24)
	column.add_child(title)
	var hint := Label.new()
	hint.text = "Press Ctrl+K in play to search commands, formations and management browsers."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(hint)

	var usability: Dictionary = values.get("usability", {})
	var display_body := _section(column, "Display & controls", true)
	_add_display_controls(display_body, usability)

	var movement_body := _section(column, "Movement guidance & planned orders", true)
	_add_usability_group(movement_body, usability, MOVEMENT_KEYS, MOVEMENT_SCALARS)

	var tools_body := _section(column, "Browsers, tools & overlays", false)
	var extra_keys: Array[String] = []
	for key: String in UsabilityOptions.OPTIONS:
		if not key in DISPLAY_KEYS and not key in MOVEMENT_KEYS and not key in TOOLS_KEYS:
			extra_keys.append(key)
	var extra_scalars: Array[String] = []
	for key: String in UsabilityOptions.SCALARS:
		if not key in DISPLAY_SCALARS and not key in MOVEMENT_SCALARS and not key in TOOLS_SCALARS:
			extra_scalars.append(key)
	_add_usability_group(
		tools_body, usability, TOOLS_KEYS + extra_keys, TOOLS_SCALARS + extra_scalars
	)

	var paths_body := _section(column, "Paths", false)
	_add_path_controls(paths_body)

	var actions_body := _section(column, "Quick actions", true)
	_add_quick_actions(actions_body)


func _section(parent: VBoxContainer, heading: String, expanded: bool) -> VBoxContainer:
	var is_open: bool = bool(open_sections.get(heading, expanded))
	var header := Button.new()
	header.alignment = HORIZONTAL_ALIGNMENT_LEFT
	header.text = ("▾ " if is_open else "▸ ") + heading
	parent.add_child(header)
	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 6)
	body.visible = is_open
	parent.add_child(body)
	header.pressed.connect(
		func():
			body.visible = not body.visible
			open_sections[heading] = body.visible
			header.text = ("▾ " if body.visible else "▸ ") + heading
	)
	return body


func _add_display_controls(body: VBoxContainer, usability: Dictionary) -> void:
	var scale_label := Label.new()
	scale_label.text = "Interface scale: %d%%" % roundi(float(values.get("scale", 1.0)) * 100)
	body.add_child(scale_label)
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
	body.add_child(slider)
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
		body.add_child(check)
	_add_usability_group(body, usability, DISPLAY_KEYS, DISPLAY_SCALARS)


func _add_usability_group(
	body: VBoxContainer, usability: Dictionary, keys: Array, scalars: Array
) -> void:
	for key: String in keys:
		if not UsabilityOptions.OPTIONS.has(key):
			continue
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
		body.add_child(toggle)
	for key: String in scalars:
		if not UsabilityOptions.SCALARS.has(key):
			continue
		var row := HBoxContainer.new()
		body.add_child(row)
		var label := Label.new()
		label.text = key.replace("_", " ").capitalize()
		if key in [
			"entrenchment_loss_threshold",
			"low_fuel_reserve_threshold",
			"terrain_penalty_threshold",
			"terrain_warning_share",
			"low_supply_threshold",
			"low_readiness_threshold",
		]:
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


func _add_path_controls(body: VBoxContainer) -> void:
	for entry: Array in [
		["game_dir", "Game files"],
		["save_dir", "Native saved games"],
		["terrain_mod_dir", "Terrain mod"],
	]:
		var label := Label.new()
		label.text = str(entry[1])
		body.add_child(label)
		var row := HBoxContainer.new()
		body.add_child(row)
		var field := LineEdit.new()
		field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		field.text = str(values.get(entry[0], ""))
		field.tooltip_text = field.text
		row.add_child(field)
		var browse := Button.new()
		browse.text = "Browse…"
		row.add_child(browse)
		browse.pressed.connect(func(): _browse_directory(str(entry[0]), str(entry[1]), field))
		var apply := Button.new()
		apply.text = "Save path"
		row.add_child(apply)
		apply.pressed.connect(
			func():
				action.emit({"command": "frontend_setting", "key": entry[0], "value": field.text})
		)
	var note := Label.new()
	note.text = (
		"Scale fits the available window. Paths apply on the next launch. "
		+ "Saves can be loaded from any directory."
	)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(note)


func _browse_directory(key: String, title: String, field: LineEdit) -> void:
	var picker := FileDialog.new()
	picker.access = FileDialog.ACCESS_FILESYSTEM
	picker.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	picker.title = "Choose " + title
	var initial := field.text.strip_edges()
	if initial.begins_with("~/"):
		initial = OS.get_environment("HOME") + initial.substr(1)
	if not initial.is_empty() and DirAccess.dir_exists_absolute(initial):
		picker.current_dir = initial
	picker.dir_selected.connect(
		func(selected_dir):
			field.text = selected_dir
			field.tooltip_text = selected_dir
			action.emit({"command": "frontend_setting", "key": key, "value": selected_dir})
			picker.queue_free()
	)
	picker.canceled.connect(picker.queue_free)
	add_child(picker)
	picker.popup_centered_ratio(0.65)


func _add_quick_actions(body: VBoxContainer) -> void:
	var tools := HFlowContainer.new()
	body.add_child(tools)
	for entry: Array in [
		["palette", "Search commands (Ctrl+K)"],
		["units", "Orders & formations"],
		["logistics", "Logistics inspector"],
		["notifications", "Notifications"],
		["shortcuts", "Keyboard shortcuts"],
		["centre", "Centre selection"],
		["browse_leader", "Leaders"],
		["browse_model", "Models"],
		["browse_zone", "Zones & assets"],
		["browse_research", "Research & councils"],
		["browse_card", "Stratagems"],
		["browse_unit", "Hierarchy"],
		["browse_reference", "Reference"],
	]:
		var control := Button.new()
		control.text = str(entry[1])
		control.pressed.connect(
			func():
				action.emit({"command": "frontend_setting", "event": "usability." + str(entry[0])})
		)
		tools.add_child(control)
	var session := HFlowContainer.new()
	body.add_child(session)
	for entry: Array in [
		["load_save", "Load save…"],
		["fullscreen", "Toggle full screen"],
		["minimap", "Toggle minimap"],
		["battle_reports", "Battle reports"],
		["music", "Toggle music"],
		["refresh", "Refresh state"],
		["quit_desktop", "Quit to desktop"],
	]:
		var button := Button.new()
		button.text = str(entry[1])
		button.pressed.connect(
			func(): action.emit({"command": "frontend_setting", "event": entry[0]})
		)
		session.add_child(button)


func _scale_commit(slider: HSlider) -> void:
	if is_instance_valid(slider):
		action.emit({"command": "frontend_setting", "key": "scale", "value": slider.value})

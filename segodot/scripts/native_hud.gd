extends Control
## Native presentation of the original screen layout.
## Every panel keeps the original window coordinates, source artwork, text runs and hit
## regions. Godot only supplies the widgets; layout and wording come from the game.

signal action(arguments: Dictionary)
signal pointer_blocked
const Art = preload("res://scripts/native_art.gd")
const NativeTheme = preload("res://scripts/native_theme.gd")
const FrontendSettings = preload("res://scripts/frontend_settings.gd")
const Uds = preload("res://scripts/native_uds.gd")
var frontend_values: Dictionary = {}
var ui_scale := 1.0
var design := Vector2(1920, 1080)
var writable := false
var state_id := ""
var assets: RefCounted
var canvas_root: Control
var panel_hashes: Dictionary = {}
var panel_nodes: Dictionary = {}
var panel_order: Array[String] = []
var ui_theme: Theme
var asset_dir := ""
var screen := ""
var native_cinematic := false
var assets_ready := false
var builds := 0
var movement_cost := -1
var terrain_info: PanelContainer
var terrain_body: TextEdit
var terrain_title: Label
var terrain_anchor := Rect2()


func _show_terrain(entry: Dictionary, anchor: Rect2) -> void:
	if terrain_info == null:
		terrain_info = PanelContainer.new()
		canvas_root.add_child(terrain_info)
		var style := StyleBoxFlat.new()
		style.bg_color = Color("26291ff5")
		style.border_color = Color("a59a74")
		style.set_border_width_all(2)
		style.set_content_margin_all(10)
		terrain_info.add_theme_stylebox_override("panel", style)
		var column := VBoxContainer.new()
		terrain_info.add_child(column)
		var heading := HBoxContainer.new()
		column.add_child(heading)
		terrain_title = Label.new()
		terrain_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		heading.add_child(terrain_title)
		var close := Button.new()
		close.text = "×"
		close.tooltip_text = "Close terrain details"
		close.pressed.connect(terrain_info.hide)
		heading.add_child(close)
		terrain_body = TextEdit.new()
		terrain_body.editable = false
		terrain_body.wrap_mode = TextEdit.LINE_WRAPPING_NONE
		terrain_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
		terrain_body.add_theme_font_size_override("font_size", 16)
		terrain_body.add_theme_color_override("font_readonly_color", Color("e6dcc3"))
		terrain_body.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
		column.add_child(terrain_body)
	var art := Art.new()
	art.configure([], assets)
	terrain_body.add_theme_font_override("font", art._font({"font_family": "Latin Modern Mono"}))
	art.free()
	terrain_title.text = _clean_label(str(entry.get("label", "Terrain modifiers")))
	terrain_body.text = _tooltip(entry)
	# Start with the terrain table. The original hex/zone preamble remains available
	# immediately above it when scrolling, with all original information retained.
	var landscape := terrain_body.text.find("Landscape:")
	terrain_body.set_deferred(
		"scroll_vertical", terrain_body.text.left(landscape).count("\n") if landscape >= 0 else 0
	)
	terrain_anchor = anchor
	terrain_info.show()
	_layout_terrain()


func _layout_terrain() -> void:
	if terrain_info == null:
		return
	terrain_info.size = Vector2(
		minf(1080, design.x - 24), minf(360, maxf(140, terrain_anchor.position.y - 24))
	)
	terrain_info.position = Vector2(
		clampf(terrain_anchor.end.x - terrain_info.size.x, 12, design.x - terrain_info.size.x - 12),
		maxf(12, terrain_anchor.position.y - terrain_info.size.y - 8)
	)


func set_path_cost(cost: int) -> void:
	if movement_cost == cost:
		return
	movement_cost = cost
	for key: String in panel_nodes:
		if not key.begins_with("UdsOrderWindow"):
			continue
		var node: Control = panel_nodes[key]
		if not is_instance_valid(node):
			continue
		for child in node.get_children():
			if child is Art:
				child.set_movement_cost(cost)


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	canvas_root = Control.new()
	canvas_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(canvas_root)
	resized.connect(_fit)
	_fit()


func set_assets(shared_assets: RefCounted, directory: String) -> void:
	var resolver_ready: bool = shared_assets != null and shared_assets.resolver != null
	var changed: bool = shared_assets != assets or (resolver_ready and not assets_ready)
	assets = shared_assets
	assets_ready = resolver_ready
	if directory != asset_dir:
		asset_dir = directory
		ui_theme = NativeTheme.build(directory)
		canvas_root.theme = ui_theme
		changed = true
	if not changed:
		return
	for node: Control in panel_nodes.values():
		if is_instance_valid(node):
			node.queue_free()
	panel_nodes.clear()
	panel_hashes.clear()


func _fit() -> void:
	if canvas_root == null:
		return
	var room := size
	if room.x <= 0 or room.y <= 0 or design.x <= 0 or design.y <= 0:
		return
	var factor := minf(ui_scale, minf(room.x / design.x, room.y / design.y))
	canvas_root.scale = Vector2(factor, factor)
	canvas_root.position = (room - design * factor) / 2.0
	canvas_root.size = design
	_layout_terrain()


func clear() -> void:
	for node: Control in panel_nodes.values():
		if is_instance_valid(node):
			node.queue_free()
	panel_nodes.clear()
	panel_hashes.clear()
	panel_order.clear()
	state_id = ""
	screen = ""
	if terrain_info != null:
		terrain_info.hide()


func set_state(data: Dictionary, panels: Array) -> void:
	state_id = str(data.get("state_id", ""))
	writable = bool(data.get("writable", false))
	screen = str(data.get("screen", ""))
	if terrain_info != null and screen not in ["PlayScreenClass2", "GameLoopScreenClass"]:
		terrain_info.hide()
	var next_native := bool(data.get("native_cinematic", false))
	if next_native != native_cinematic:
		panel_hashes.clear()
	native_cinematic = next_native
	var canvas: Array = data.get("canvas", [])
	if canvas.size() == 2:
		var next := Vector2(float(canvas[0]), float(canvas[1]))
		if next.x >= 320 and next.y >= 240 and next != design:
			design = next
			_fit()
	var seen: Dictionary = {}
	var ordered: Array = panels.duplicate()
	ordered.sort_custom(func(a, b): return int(a.get("order", 0)) < int(b.get("order", 0)))
	for panel: Dictionary in ordered:
		var name := str(panel.get("name", "Window"))
		var key := name + ":" + str(panel.get("order", 0))
		seen[key] = true
		var hash_value := JSON.stringify(panel) + str(writable) + screen
		if (
			panel_hashes.get(key, "") == hash_value
			and panel_nodes.has(key)
			and is_instance_valid(panel_nodes[key])
		):
			continue
		if panel_nodes.has(key):
			var old: Control = panel_nodes[key]
			if is_instance_valid(old):
				old.queue_free()
		var node := _build_panel(panel)
		canvas_root.add_child(node)
		panel_nodes[key] = node
		panel_hashes[key] = hash_value
	for key: String in panel_nodes.keys():
		if seen.has(key):
			continue
		var stale: Control = panel_nodes[key]
		if is_instance_valid(stale):
			stale.queue_free()
		panel_nodes.erase(key)
		panel_hashes.erase(key)
	# Keep the original window order above the map and the screen backdrop below it.
	var index := 0
	for panel: Dictionary in ordered:
		var key := str(panel.get("name", "Window")) + ":" + str(panel.get("order", 0))
		if panel_nodes.has(key) and is_instance_valid(panel_nodes[key]):
			canvas_root.move_child(panel_nodes[key], index)
			index += 1
	if terrain_info != null and terrain_info.visible:
		if ordered.any(func(panel): return str(panel.get("name", "")).begins_with("Tab")):
			terrain_info.hide()
		else:
			for panel: Dictionary in ordered:
				for entry: Dictionary in panel.get("controls", []):
					if not entry.get("terrain_details", false):
						continue
					var r: Array = entry.rect
					var anchor := Rect2(
						_panel_rect(panel).position + Vector2(r[0], r[1]), Vector2(r[2], r[3])
					)
					if (
						terrain_body.text != _tooltip(entry)
						or terrain_anchor != anchor
						or terrain_title.text != _clean_label(str(entry.get("label", "")))
					):
						_show_terrain(entry, anchor)


func _panel_rect(panel: Dictionary) -> Rect2:
	var pos: Array = panel.get("position", [0, 0])
	var dimensions: Array = panel.get("size", [design.x, design.y])
	return Rect2(float(pos[0]), float(pos[1]), float(dimensions[0]), float(dimensions[1]))


func _build_panel(panel: Dictionary) -> Control:
	builds += 1
	var rect := _panel_rect(panel)
	var node := Control.new()
	node.name = str(panel.get("name", "Window")).replace(":", "_")
	node.position = rect.position
	node.size = rect.size
	node.clip_contents = true
	# A panel occupies map space; clicks on its background must not fall through to terrain.
	var sidebar := str(panel.get("name", "")) in ["LeftSideBar", "RightSideBar"]
	# Only the full-screen backdrop is redundant on a composed fallback frame. Windows
	# still contain the document text and controls that the original renderer cannot
	# compose while native drawing is suppressed; hiding them soft-locked Vidcom pages.
	var fallback := (
		not native_cinematic
		and str(panel.get("kind", "")) == "screen"
		and (
			screen
			in ["DynamicCinematicsScreenClass", "CinematicsScreenClass", "GameLoopScreenClass2"]
		)
	)
	var duplicate := bool(panel.get("duplicate", false)) and not fallback
	node.mouse_filter = Control.MOUSE_FILTER_IGNORE if sidebar else Control.MOUSE_FILTER_STOP
	node.mouse_entered.connect(func(): pointer_blocked.emit())
	# Keep the original source alpha, including the transparent space above the bottom bar.
	# A UDS window is already painted into the semantic screen commands; render its
	# controls once instead of drawing the same paper and text twice.
	if not fallback and not duplicate:
		var backdrop := Art.new()
		backdrop.movement_cost = movement_cost
		node.add_child(backdrop)
		backdrop.configure(panel.get("texts", []), assets)
	var controls := Control.new()
	controls.size = rect.size
	controls.mouse_filter = Control.MOUSE_FILTER_IGNORE
	node.add_child(controls)
	for entry: Dictionary in panel.get("controls", []):
		_add_control(controls, entry)
	if fallback:
		# The composed frame already contains its text, artwork and button painting.
		# Retain native hit regions/widgets without drawing a second set over the frame.
		# Controls that the original cannot compose (Continue on fallback pages) are
		# explicitly marked and stay visible so the page is never a soft-lock.
		for child: Control in controls.get_children():
			if not child.get_meta("native_visible", false):
				child.modulate.a = 0.0
	if panel.get("frontend_settings", false):
		var preferences := FrontendSettings.new()
		preferences.position = Vector2(158, 20)
		preferences.size = Vector2(maxf(160, rect.size.x - 180), maxf(100, rect.size.y - 40))
		preferences.action.connect(func(arguments): action.emit(arguments))
		node.add_child(preferences)
		preferences.configure(frontend_values)
	if (
		screen in ["DynamicCinematicsScreenClass", "CinematicsScreenClass"]
		and panel.get("kind", "") == "screen"
	):
		for entry: Dictionary in panel.get("controls", []):
			if entry.get("id", "") != "screen:continue":
				continue
			node.gui_input.connect(
				func(event: InputEvent):
					if (
						writable
						and event is InputEventMouseButton
						and event.pressed
						and event.button_index == MOUSE_BUTTON_LEFT
					):
						action.emit(
							{"kind": "click", "target": "screen:continue", "state_id": state_id}
						)
			)
			break
	return node


func _holder(parent: Control, rect: Array, interactive := true) -> Control:
	var node := Control.new()
	node.position = Vector2(float(rect[0]), float(rect[1]))
	node.size = Vector2(float(rect[2]), float(rect[3]))
	node.mouse_filter = Control.MOUSE_FILTER_PASS if interactive else Control.MOUSE_FILTER_IGNORE
	parent.add_child(node)
	return node


func _add_art(parent: Control, commands: Array) -> void:
	if commands.is_empty():
		return
	var art := Art.new()
	parent.add_child(art)
	art.position = Vector2.ZERO
	art.size = parent.size
	art.clip_contents = true
	art.configure(commands, assets)


func _add_control(parent: Control, entry: Dictionary) -> void:
	var kind := str(entry.get("type", ""))
	var rect: Array = entry.get("rect", [0, 0, 100, 30])
	if float(rect[2]) <= 0 or float(rect[3]) <= 0:
		return
	var id := str(entry.get("id", ""))
	match kind:
		"list":
			_list(parent, entry, rect, id)
		"uds":
			var document := Uds.new()
			parent.add_child(document)
			document.position = Vector2(float(rect[0]), float(rect[1]))
			document.size = Vector2(float(rect[2]), float(rect[3]))
			document.configure(entry, assets, id, state_id, writable)
			document.action.connect(func(arguments): action.emit(arguments))
		"matrix":
			_matrix(parent, entry, rect, id)
		"slider":
			_slider(parent, entry, rect, id)
		"checkbox":
			_checkbox(parent, entry, rect, id)
		"button":
			_button(parent, entry, rect, id)
		"hint":
			if not str(entry.get("description", "")).is_empty():
				var hint := _holder(parent, rect, false)
				hint.mouse_filter = Control.MOUSE_FILTER_PASS
				if entry.get("terrain_details", false):
					hint.set_meta("terrain_details", true)
					hint.mouse_entered.connect(
						func():
							_show_terrain(
								entry,
								Rect2(
									(
										canvas_root.get_global_transform().affine_inverse()
										* hint.global_position
									),
									hint.size
								)
							)
					)
				else:
					hint.tooltip_text = _tooltip(entry)
		"content":
			var content := _holder(parent, rect, false)
			_add_art(content, entry.get("art", entry.get("texts", [])))
		_:
			var fallback := _holder(parent, rect, false)
			_add_art(fallback, entry.get("art", entry.get("texts", [])))


func _button(parent: Control, entry: Dictionary, rect: Array, id: String) -> void:
	var source := str(entry.get("source", ""))
	var commands: Array = entry.get("art", [])
	var hit_region := source in ["hit_region", "part_hit", "screen_hit"]
	var native_button := bool(entry.get("native_button", false))
	var node := _holder(parent, rect, true)
	if native_button:
		node.set_meta("native_visible", true)
	if not commands.is_empty():
		_add_art(node, commands)
	var button := Button.new()
	button.set_meta("native_target", id)
	button.position = Vector2.ZERO
	button.size = node.size
	button.flat = not native_button
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.tooltip_text = _tooltip(entry)
	var label := _clean_label(str(entry.get("label", "")))
	# Captured art already contains the original caption. Only expose text when the
	# controller supplied no painted control, or when the composed fallback cannot
	# render this control at all.
	if native_button or (commands.is_empty() and not hit_region and not label.is_empty()):
		button.text = label
		button.add_theme_font_size_override("font_size", 12 if node.size.y < 30 else 14)
		button.autowrap_mode = TextServer.AUTOWRAP_OFF
		var normal := StyleBoxFlat.new()
		normal.bg_color = Color("221d17")
		normal.border_color = Color("7d6a3f")
		normal.set_border_width_all(1)
		button.add_theme_stylebox_override("normal", normal)
	button.add_theme_stylebox_override("hover", _hover_style())
	button.add_theme_stylebox_override("pressed", _press_style())
	button.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	if hit_region and node.size.x > 300 and node.size.y > 200:
		button.add_theme_stylebox_override("hover", StyleBoxEmpty.new())
		button.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
	button.disabled = not writable or not bool(entry.get("enabled", true))
	if hit_region:
		button.gui_input.connect(
			func(event: InputEvent):
				if (
					event is InputEventMouseButton
					and event.pressed
					and event.button_index == MOUSE_BUTTON_LEFT
				):
					button.set_meta("click_point", event.position)
		)
	button.pressed.connect(
		func():
			var arguments := {
				"kind": "click",
				"target": id,
				"label": _clean_label(str(entry.get("label", ""))),
				"state_id": state_id
			}
			if button.has_meta("click_point"):
				var point: Vector2 = button.get_meta("click_point")
				button.remove_meta("click_point")
				arguments["offset_x"] = clampi(int(point.x), 0, maxi(0, int(node.size.x) - 1))
				arguments["offset_y"] = clampi(int(point.y), 0, maxi(0, int(node.size.y) - 1))
			action.emit(arguments)
	)
	node.add_child(button)


func _list(parent: Control, entry: Dictionary, rect: Array, id: String) -> void:
	var node := _holder(parent, rect, true)
	var commands: Array = entry.get("art", [])
	if not commands.is_empty():
		# The original list paints portraits, icons and column colours into its own bitmap.
		# Keep that art and use a transparent click layer so rows map to the controller's
		# TopItem/ItemSize geometry instead of replacing the table with a generic list.
		_add_art(node, commands)
		var item_size := maxi(1, int(entry.get("item_size", 24)))
		var top_item := int(entry.get("top_item", 0))
		var header := int(entry.get("header", 0))
		var row_count: int = entry.get("rows", []).size()
		var click := Control.new()
		click.position = Vector2.ZERO
		click.size = node.size
		click.mouse_filter = Control.MOUSE_FILTER_STOP
		click.gui_input.connect(
			func(event: InputEvent):
				if not event is InputEventMouseButton or not event.pressed or not writable:
					return
				if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
					action.emit(
						{
							"kind": "scroll",
							"target": id,
							"delta": -1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1,
							"state_id": state_id
						}
					)
					click.accept_event()
					return
				if event.button_index != MOUSE_BUTTON_LEFT:
					return
				var rows_visible := int(entry.get("visible_rows", 1))
				if row_count - 1 > rows_visible and event.position.x >= node.size.x - 20:
					var top := roundi(
						(
							(
								maxf(1, event.position.y - header * item_size)
								/ ((rows_visible + 1) * item_size)
								* (row_count - 1)
							)
							- rows_visible / 2.0
						)
					)
					action.emit(
						{"kind": "scroll", "target": id, "top_item": top, "state_id": state_id}
					)
					return
				if header > 0 and event.position.y < item_size:
					action.emit({"kind": "scroll", "target": id, "delta": -1, "state_id": state_id})
					return
				if header > 0 and event.position.y >= (rows_visible + 2) * item_size:
					action.emit({"kind": "scroll", "target": id, "delta": 1, "state_id": state_id})
					return
				var row := top_item + int(floor(event.position.y / item_size)) - header
				if row >= 0 and row < row_count:
					action.emit({"kind": "select", "target": id, "row": row, "state_id": state_id})
		)
		node.add_child(click)
		return
	var items := ItemList.new()
	items.position = Vector2.ZERO
	items.size = node.size
	items.allow_reselect = true
	items.focus_mode = Control.FOCUS_NONE
	var selected := int(entry.get("selected", -1))
	for index in range(entry.get("rows", []).size()):
		var row: Dictionary = entry.rows[index]
		var text := str(row.get("text", ""))
		var detail := str(row.get("detail", ""))
		items.add_item(text + ("  ·  " + detail if not detail.is_empty() else ""))
		items.set_item_disabled(index, not writable)
		if index == selected:
			items.select(index)
	items.item_selected.connect(
		func(index):
			action.emit({"kind": "select", "target": id, "row": index, "state_id": state_id})
	)
	node.add_child(items)


func _matrix(parent: Control, entry: Dictionary, rect: Array, id: String) -> void:
	var node := _holder(parent, rect, true)
	var tree := Tree.new()
	tree.position = Vector2.ZERO
	tree.size = node.size
	tree.hide_root = true
	tree.select_mode = Tree.SELECT_ROW
	tree.focus_mode = Control.FOCUS_NONE
	var columns: Array = entry.get("columns", []) if entry.get("columns") is Array else []
	var rows: Array = entry.get("rows", [])
	tree.columns = maxi(
		1,
		columns.size() if not columns.is_empty() else (rows[0].size() if not rows.is_empty() else 1)
	)
	tree.column_titles_visible = not columns.is_empty()
	for index in range(columns.size()):
		tree.set_column_title(index, str(columns[index]))
	var root := tree.create_item()
	for row in range(rows.size()):
		var item := tree.create_item(root)
		item.set_metadata(0, row)
		for column in range(mini(rows[row].size(), tree.columns)):
			item.set_text(column, str(rows[row][column]))
		if not writable:
			item.set_selectable(0, false)
	tree.item_selected.connect(
		func():
			if not writable or tree.get_selected() == null:
				return
			action.emit(
				{
					"kind": "cell",
					"target": id,
					"row": int(tree.get_selected().get_metadata(0)),
					"column": tree.get_selected_column(),
					"state_id": state_id
				}
			)
	)
	node.add_child(tree)


func _slider(parent: Control, entry: Dictionary, rect: Array, id: String) -> void:
	var node := _holder(parent, rect, true)
	_add_art(node, entry.get("art", []))
	var slider := HSlider.new()
	slider.position = Vector2(0, maxf(0, node.size.y - 20))
	slider.size = Vector2(node.size.x, 20)
	slider.min_value = float(entry.get("min", 0))
	slider.max_value = float(entry.get("max", 100))
	slider.step = float(entry.get("step", 1))
	slider.value = float(entry.get("value", 0))
	slider.editable = writable
	slider.focus_mode = Control.FOCUS_NONE
	slider.tooltip_text = _tooltip(entry)
	slider.drag_ended.connect(
		func(changed):
			if changed:
				action.emit(
					{
						"kind": "value",
						"target": id,
						"value": int(slider.value),
						"state_id": state_id
					}
				)
	)
	node.add_child(slider)


func _checkbox(parent: Control, entry: Dictionary, rect: Array, id: String) -> void:
	var node := _holder(parent, rect, true)
	var commands: Array = entry.get("art", [])
	if not commands.is_empty():
		_add_art(node, commands)
		var button := Button.new()
		button.position = Vector2.ZERO
		button.size = node.size
		button.flat = true
		button.focus_mode = Control.FOCUS_NONE
		button.tooltip_text = _tooltip(entry)
		button.add_theme_stylebox_override("hover", _hover_style())
		button.add_theme_stylebox_override("pressed", _press_style())
		button.disabled = not writable
		button.pressed.connect(
			func():
				action.emit(
					{
						"kind": "click",
						"target": id,
						"label": _clean_label(str(entry.get("label", ""))),
						"state_id": state_id
					}
				)
		)
		node.add_child(button)
		return
	var check := CheckBox.new()
	check.text = _clean_label(str(entry.get("label", "")))
	check.button_pressed = bool(entry.get("checked", false))
	check.disabled = not writable
	check.focus_mode = Control.FOCUS_NONE
	check.tooltip_text = _tooltip(entry)
	check.pressed.connect(
		func(): action.emit({"kind": "click", "target": id, "state_id": state_id})
	)
	node.add_child(check)


func _hover_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.85, 0.72, 0.42, 0.12)
	style.border_color = Color(0.85, 0.72, 0.42, 0.65)
	style.set_border_width_all(1)
	return style


func _press_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.85, 0.72, 0.42, 0.22)
	style.border_color = Color(0.95, 0.82, 0.52, 0.9)
	style.set_border_width_all(1)
	return style


func _clean_label(value: String) -> String:
	return (
		value
		. replace("<FIXEDSYS>", "")
		. replace("\r\n", " ")
		. replace("\r", " ")
		. replace("\n", " ")
		. strip_edges()
	)


func _tooltip(entry: Dictionary) -> String:
	var text := (
		str(entry.get("description", ""))
		. replace("<FIXEDSYS>", "")
		. replace("\r\n", "\n")
		. replace("\r", "\n")
		. strip_edges()
	)
	if text.is_empty():
		text = (
			str(entry.get("label", ""))
			. replace("<FIXEDSYS>", "")
			. replace("\r\n", "\n")
			. replace("\r", "\n")
			. strip_edges()
		)
	return text

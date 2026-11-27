extends Node
## Advisory movement presentation. Terrain summaries describe the selected
## troops' original modifiers; they do not predict a battle or prevent orders.

var app: Control
var owner_service: Control
var requested := ""
var pending := false
var data: Dictionary = {}
var profiles: Dictionary = {}
var power: Dictionary = {}
var entrenchment: Dictionary = {}
var panel: PanelContainer
var heading: Label
var detail: Label
var active_unit := ""
var previous_options := ""


func attach(controller: Control, service: Control) -> void:
	app = controller
	owner_service = service
	panel = PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	panel.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	panel.position = Vector2(24, 68)
	panel.custom_minimum_size.x = 420
	var style := StyleBoxFlat.new()
	style.bg_color = Color("191510e6")
	style.border_color = Color("7d6a3f")
	style.set_border_width_all(1)
	style.set_corner_radius_all(3)
	panel.add_theme_stylebox_override("panel", style)
	var margin := MarginContainer.new()
	for side: String in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 10)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(margin)
	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(column)
	heading = Label.new()
	heading.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(heading)
	detail = Label.new()
	detail.mouse_filter = Control.MOUSE_FILTER_IGNORE
	detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(detail)
	owner_service.add_child(panel)
	panel.hide()


func _process(_delta: float) -> void:
	if app == null:
		return
	var options: Dictionary = owner_service.options
	var unit: Dictionary = owner_service.selected_unit()
	var moving: bool = int(app.ui.get("order_type", 0)) in [1, 18, 48, 49]
	var route: Dictionary = owner_service.plans.orders.get(str(unit.get("unit_key", "")), {})
	moving = moving or (not route.is_empty() and route.get("status") != "completed")
	var enabled: bool = (
		options.get("hq_range_overlay", true)
		or options.get("terrain_warnings", true)
		or options.get("entrenchment_warnings", true)
		or options.get("fuel_warnings", true)
	)
	if not owner_service._ready_map() or unit.is_empty() or not moving or not enabled:
		clear()
		return
	active_unit = str(unit.unit_key)
	if (
		not data.is_empty()
		and (
			data.get("unit_key") != active_unit
			or [int(data.get("x", -1)), int(data.get("y", -1))] != [int(unit.x), int(unit.y)]
		)
	):
		clear()
		active_unit = str(unit.unit_key)
	var key := (
		"%s:%s:%s:%s:%s"
		% [
			app.ui.get("context", ""),
			active_unit,
			app.world.data.get("graphics_revision", ""),
			int(route.get("cost", 100)),
			route.get("path", []).size()
		]
	)
	if key != requested and not pending and not app.want_world:
		if app.input_bridge != null and app.input_bridge.is_authenticated:
			pending = true
			requested = key
			owner_service._send(
				{
					"command": "get_unit_guidance",
					"unit": int(unit.index),
					"unit_key": active_unit,
					"forecast_ap": clampi(int(route.get("cost", 100)), 0, 9000),
					"forecast_steps": clampi(route.get("path", []).size() - 1, 0, 9000)
				}
			)
	var settings_key := JSON.stringify(
		[
			options.get("terrain_penalty_threshold", 25),
			options.get("terrain_warning_share", 25),
			options.get("terrain_warnings", true),
			options.get("hq_range_overlay", true)
		]
	)
	if settings_key != previous_options:
		previous_options = settings_key
		_rebuild()
	_update_banner()


func accept(value: Dictionary) -> void:
	pending = false
	if (
		active_unit.is_empty()
		or not owner_service._ready_map()
		or value.get("context") != app.ui.get("context")
	):
		return
	var unit: Dictionary = owner_service.selected_unit()
	if (
		value.get("unit_key") != unit.get("unit_key")
		or not int(value.get("map", -1)) == int(app.world.data.map.index)
	):
		requested = ""
		return
	if [int(value.x), int(value.y)] != [int(unit.get("x", -1)), int(unit.get("y", -1))]:
		requested = ""
		return
	data = value
	_rebuild()
	_update_banner()


func failed() -> void:
	pending = false
	requested = ""


func clear() -> void:
	if panel != null:
		panel.hide()
	if app == null or app.map_view == null:
		return
	if not app.map_view.hq_guidance.is_empty() or not app.map_view.terrain_hazards.is_empty():
		app.map_view.hq_guidance = {}
		app.map_view.terrain_hazards = {}
		app.map_view.marker_layer.queue_redraw()
	data = {}
	profiles.clear()
	power.clear()
	entrenchment.clear()
	requested = ""
	active_unit = ""


func _rebuild() -> void:
	profiles = summarize(
		data.get("composition", []),
		float(owner_service.options.get("terrain_penalty_threshold", 25)),
		float(owner_service.options.get("terrain_warning_share", 25))
	)
	entrenchment.clear()
	for cell: Array in data.get("entrenchment", {}).get("cells", []):
		entrenchment[Vector2i(int(cell[0]), int(cell[1]))] = int(cell[2])
	power.clear()
	var hq: Variant = data.get("hq")
	if hq is Dictionary:
		for cell: Array in hq.get("cells", []):
			power[Vector2i(int(cell[0]), int(cell[1]))] = int(cell[2])
	app.map_view.hq_guidance = (
		hq if hq is Dictionary and owner_service.options.get("hq_range_overlay", true) else {}
	)
	var hazards := {}
	if app.world != null and owner_service.options.get("terrain_warnings", true):
		for coord: Vector2i in app.world.hexes:
			var hex: Dictionary = app.world.hexes[coord]
			if hex.get("visibility") == "unknown":
				continue
			var profile: Dictionary = profiles.get(int(hex.terrain), {})
			if profile.get("warning", false):
				hazards[coord] = profile
	app.map_view.terrain_hazards = hazards
	app.map_view.marker_layer.queue_redraw()


func _update_banner() -> void:
	if data.is_empty() or data.get("unit_key") != active_unit:
		panel.hide()
		return
	var target := _target()
	var lines: Array[String] = []
	var hq: Variant = data.get("hq")
	if owner_service.options.get("hq_range_overlay", true) and hq is Dictionary:
		var value := int(power.get(target, hq.get("power", 0)))
		var location := "destination" if power.has(target) else "current"
		lines.append("HQ: %s · %s command power %d%%" % [str(hq.name), location, value])
		lines.append("Green: full command power · Amber: reduced · Supply uses logistics.")
	var profile: Dictionary = app.map_view.terrain_hazards.get(target, {})
	var warning := not profile.is_empty()
	heading.text = "Terrain disadvantage" if warning else "Movement guidance"
	heading.modulate = Color("ff9f80") if warning else Color("bde0bb")
	if warning and app.world != null:
		var hex: Dictionary = app.world.hexes.get(target, {})
		lines.append(
			(
				"%s · %d%% of formation power has a severe terrain penalty"
				% [app.world.terrain_name(hex), roundi(float(profile.affected_share))]
			)
		)
		lines.append(
			"Base attack %s · Defense %s" % [percent(profile.attack), percent(profile.defense)]
		)
		lines.append("Affected: " + ", ".join(profile.affected_names))
		lines.append(
			"Current troop terrain factors; excludes combat, entrenchment and city modifiers."
		)
	var cost := -1
	if app.map_view.movement_cells.has(target) and int(app.ui.get("order_type", 0)) == 1:
		cost = int(app.map_view.movement_cells[target][0])
	var route: Dictionary = owner_service.plans.orders.get(active_unit, {})
	if int(app.ui.get("order_type", 0)) == 0 and route.get("mode") == "normal":
		cost = int(route.get("cost", -1))
	var risks := movement_risks(
		data,
		entrenchment.get(target),
		cost,
		owner_service.options,
		target != Vector2i(int(data.x), int(data.y)),
		_route_steps(target),
		int(app.ui.get("order_type", 0)) == 0
	)
	lines.append_array(risks.lines)
	if risks.warning:
		heading.text = "Movement warning"
		heading.modulate = Color("ff9f80")
	detail.text = "\n".join(lines)
	panel.visible = not lines.is_empty()
	var width := minf(680, maxf(260, app.size.x - 64))
	detail.custom_minimum_size.x = width - 20
	panel.reset_size()
	panel.size.x = width


static func percent(value: Variant) -> String:
	if value == null:
		return "unavailable"
	var delta := roundi((float(value) - 1.0) * 100)
	return ("+" if delta > 0 else "") + str(delta) + "%"


static func summarize(
	composition: Array, threshold: float, affected_threshold: float
) -> Dictionary:
	var result := {}
	for troop: Dictionary in composition:
		var weight := maxf(0, float(troop.get("power", 0)))
		if weight <= 0:
			continue
		for entry: Dictionary in troop.get("terrains", []):
			var terrain := int(entry.terrain)
			if not result.has(terrain):
				result[terrain] = {
					"weight": 0.0,
					"attack_weight": 0.0,
					"defense_weight": 0.0,
					"attack_sum": 0.0,
					"defense_sum": 0.0,
					"affected_weight": 0.0,
					"affected_names": []
				}
			var row: Dictionary = result[terrain]
			row.weight += weight
			var affected := false
			for kind: String in ["attack", "defense"]:
				var factor: Variant = entry.get(kind)
				if (
					not (factor is float or factor is int)
					or not is_finite(float(factor))
					or factor < 0
				):
					continue
				row[kind + "_sum"] += weight * float(factor)
				row[kind + "_weight"] += weight
				if factor < 1.0 and (1.0 - float(factor)) * 100 >= threshold:
					affected = true
			if affected:
				row.affected_weight += weight
				if not str(troop.get("name", "Troops")) in row.affected_names:
					row.affected_names.append(str(troop.get("name", "Troops")))
	for row: Dictionary in result.values():
		row["attack"] = (
			row.attack_sum / row.attack_weight
			if row.attack_weight > 0 and is_equal_approx(row.attack_weight, row.weight)
			else null
		)
		row["defense"] = (
			row.defense_sum / row.defense_weight
			if row.defense_weight > 0 and is_equal_approx(row.defense_weight, row.weight)
			else null
		)
		row["affected_share"] = 100.0 * row.affected_weight / row.weight if row.weight > 0 else 0.0
		row["warning"] = row.affected_weight > 0 and row.affected_share >= affected_threshold
	return result


func _target() -> Vector2i:
	var route: Dictionary = owner_service.plans.orders.get(active_unit, {})
	if int(app.ui.get("order_type", 0)) == 0 and not route.get("waypoints", []).is_empty():
		var point: Array = route.waypoints[0]
		return Vector2i(int(point[0]), int(point[1]))
	return app.map_view.hover_coord


static func movement_risks(
	value: Dictionary,
	after: Variant,
	ap: int,
	options: Dictionary,
	moving: bool,
	steps := -1,
	queued := false
) -> Dictionary:
	var lines: Array[String] = []
	var warning := false
	if not moving:
		return {"lines": lines, "warning": false}
	if options.get("entrenchment_warnings", true) and after != null:
		var current := int(value.get("entrenchment", {}).get("current", 0))
		var loss := maxi(0, current - int(after))
		if loss > 0:
			lines.append(
				(
					"Entrenchment: %d → %d · lose %d points (%.0f%%) on moving"
					% [current, int(after), loss, loss * 100.0 / current]
				)
			)
			warning = (
				loss * 100.0 / current >= float(options.get("entrenchment_loss_threshold", 25))
			)
	var fuel: Variant = value.get("fuel")
	if options.get("fuel_warnings", true) and fuel is Dictionary and fuel.get("kind") == "items":
		var item_risks := item_fuel_risks(fuel, steps, queued, options)
		lines.append_array(item_risks.lines)
		warning = warning or item_risks.warning
	elif options.get("fuel_warnings", true) and fuel is Dictionary and ap > 0:
		var required := -1
		var estimates: Array = fuel.get("by_ap", [])
		if ap < estimates.size():
			required = int(estimates[ap])
		elif ap == int(fuel.get("forecast_ap", -1)):
			required = int(fuel.get("forecast_required", -1))
		if required > 0:
			var available := int(fuel.get("available", 0))
			var left := available - required
			lines.append(
				(
					"Fuel: %d carried · estimated %d for %d AP · %d remaining"
					% [available, required, ap, maxi(0, left)]
				)
			)
			if left <= 0:
				lines.append("Fuel exhaustion risk: estimated movement uses all carried fuel.")
				warning = true
			elif (
				left * 100.0 / maxf(1, available)
				<= float(options.get("low_fuel_reserve_threshold", 20))
			):
				lines.append("Low fuel reserve after this move.")
				warning = true
			(
				lines
				. append(
					(
						"Original standard-move fuel estimate; route, transport and move mode can change use. "
						+ "Future resupply excluded."
					)
				)
			)
	return {"lines": lines, "warning": warning}


func _route_steps(target: Vector2i) -> int:
	var route: Dictionary = owner_service.plans.orders.get(active_unit, {})
	if int(app.ui.get("order_type", 0)) == 0:
		var path: Array = route.get("path", [])
		return path.size() - 1 if path.size() >= 2 and route.get("mode") == "normal" else -1
	if int(app.ui.get("order_type", 0)) != 1:
		return -1
	var origin := Vector2i(int(data.x), int(data.y))
	var cursor := target
	var seen := {}
	while cursor != origin:
		if seen.has(cursor) or not app.map_view.movement_cells.has(cursor):
			return -1
		seen[cursor] = true
		cursor = app.map_view.movement_cells[cursor][1]
	return seen.size()


static func item_fuel_risks(
	fuel: Dictionary, steps: int, queued: bool, options: Dictionary
) -> Dictionary:
	var lines: Array[String] = []
	var warning := false
	if steps <= 0:
		return {"lines": lines, "warning": false}
	for item: Dictionary in fuel.get("items", []):
		var values: Array = []
		if steps < item.get("by_steps", []).size():
			values = item.by_steps[steps]
		elif steps == int(item.get("forecast_steps", -1)):
			values = item.get("forecast", [])
		if values.size() < 5:
			continue
		var expected := float(values[0])
		var low := int(values[3] if queued else values[1])
		var high := int(values[4] if queued else values[2])
		var available := int(item.get("available", 0))
		if high <= 0:
			continue
		var name := str(item.get("name", "Fuel"))
		lines.append(
			(
				"%s: %d carried · ~%.1f for %d hexes (rounding range %d–%d)"
				% [name, available, expected, steps, low, high]
			)
		)
		if expected >= available:
			lines.append(
				"%s exhaustion risk: the route is estimated to use all carried stock." % name
			)
			warning = true
		elif high >= available:
			lines.append("%s may run out along this route due to consumption rounding." % name)
			warning = true
		elif (
			(available - expected) * 100.0 / maxf(1, available)
			<= float(options.get("low_fuel_reserve_threshold", 20))
		):
			lines.append("Low %s reserve after this route." % name.to_lower())
			warning = true
	if not lines.is_empty():
		lines.append(
			"Original per-hex item use; future resupply excluded. Actual rounding can vary."
		)
	return {"lines": lines, "warning": warning}

extends RefCounted
## Frontend-only plans. The engine supplies routes and executes one revalidated
## step per request. Waiting plans retry on a new human turn or explicit Resume.

signal changed

const MAX_ORDERS := 128
const MAX_WAYPOINTS := 16

var orders: Dictionary = {}
var scope := ""
var epoch := ""
var loaded := false
var state_pending := false
var pending := ""
var pending_key := ""
var pending_waypoints: Array = []
var dirty := false
var extra_state: Dictionary = {}
var storage_error := ""


func observe(context: String, player: int) -> void:
	var next := context.get_slice(":", 0) + ":" + str(player)
	if next == epoch:
		return
	epoch = next
	scope = ""
	loaded = false
	state_pending = false
	pending = ""
	pending_key = ""
	pending_waypoints.clear()
	orders.clear()
	extra_state.clear()
	dirty = false
	changed.emit()


func accept_state(data: Dictionary) -> void:
	if data.get("scope", "").is_empty():
		return
	scope = str(data.scope)
	storage_error = str(data.get("storage_error", ""))
	var supplied: Variant = data.get("state", {})
	extra_state = supplied.duplicate(true) if supplied is Dictionary else {}
	for key: String in ["unit_flags", "panels", "notifications"]:
		if extra_state.has(key) and not extra_state[key] is Dictionary:
			extra_state.erase(key)
	var panels: Dictionary = extra_state.get("panels", {})
	for key: Variant in panels.keys():
		var rect: Variant = panels[key]
		if not rect is Array or rect.size() != 4:
			panels.erase(key)
		elif not rect.all(
			func(value): return (value is int or value is float) and is_finite(float(value))
		):
			panels.erase(key)
	var notices: Dictionary = extra_state.get("notifications", {})
	for key: Variant in notices.keys():
		var value: Variant = notices[key]
		if str(value) != "dismiss" and not (value is int or value is float):
			notices.erase(key)
		elif value is float and (not is_finite(value) or value != floorf(value)):
			notices.erase(key)
	var flags: Dictionary = extra_state.get("unit_flags", {})
	for key: Variant in flags.keys():
		if not flags[key] is String:
			flags.erase(key)
	orders.clear()
	pending = ""
	pending_key = ""
	pending_waypoints.clear()
	var saved_orders: Variant = extra_state.get("orders", [])
	if not saved_orders is Array:
		saved_orders = []
	for order: Variant in saved_orders:
		if not order is Dictionary or not order.get("waypoints") is Array:
			continue
		var key := str(order.get("unit_key", ""))
		if key.is_empty() or orders.size() >= MAX_ORDERS:
			continue
		if (
			order.get("mode") not in ["normal", "strategic"]
			or order.waypoints.size() > MAX_WAYPOINTS
		):
			continue
		if (
			not order.waypoints.all(valid_point)
			or not valid_point(order.get("expected"))
			or order.get("status") not in ["active", "waiting", "paused", "completed"]
		):
			continue
		order = order.duplicate(true)
		order["path"] = []
		order["preview_needed"] = true
		orders[key] = order
	loaded = true
	state_pending = false
	changed.emit()


func create(unit: Dictionary, target: Vector2i, mode: String, append: bool, round: int) -> String:
	if not loaded:
		return "Wait for this save's planned orders to load."
	var key := str(unit.get("unit_key", ""))
	if key.is_empty():
		return "The engine did not provide a stable formation identity."
	if not orders.has(key) and orders.size() >= MAX_ORDERS:
		return "The maximum number of planned formations has been reached."
	var order: Dictionary = orders.get(key, {})
	if not append or order.get("mode") != mode or order.get("status") == "completed":
		order = {"unit_key": key, "mode": mode, "waypoints": []}
	if order.waypoints.size() >= MAX_WAYPOINTS:
		return "A plan can contain up to %d waypoints." % MAX_WAYPOINTS
	var point := [target.x, target.y]
	if order.waypoints.is_empty() or order.waypoints.back() != point:
		order.waypoints.append(point)
	(
		order
		. merge(
			{
				"name": str(unit.get("name", "Formation")),
				"status": "active",
				"reason": "",
				"expected": [int(unit.x), int(unit.y)],
				"path": [],
				"preview_needed": true,
				"last_round": round - 1,
				"preview_round": -1,
				"cost": -1,
			},
			true
		)
	)
	orders[key] = order
	mark_dirty()
	return ""


func control(key: String, action: String, round: int) -> void:
	if not orders.has(key):
		return
	var order: Dictionary = orders[key]
	match action:
		"cancel":
			orders.erase(key)
		"pause":
			order.status = "paused"
			order.reason = "Paused by player."
		"resume", "retry":
			order.status = "active"
			order.reason = ""
			order.last_round = round - 1
			order.preview_needed = true
		"remove_waypoint":
			if not order.waypoints.is_empty():
				order.waypoints.pop_back()
			order.preview_needed = true
			if order.waypoints.is_empty():
				orders.erase(key)
	mark_dirty()


func pause_all(reason := "Paused by player.") -> void:
	for order: Dictionary in orders.values():
		if order.status in ["active", "waiting"]:
			order.status = "paused"
			order.reason = reason
	mark_dirty()


func settings_changed(options: Dictionary) -> void:
	for order: Dictionary in orders.values():
		if not enabled(order, options) and order.status in ["active", "waiting"]:
			order.status = "paused"
			order.reason = "This movement feature was disabled in SEGodot settings."
	mark_dirty()


func enabled(order: Dictionary, options: Dictionary) -> bool:
	return bool(
		options.get(
			"queued_strategic_movement" if order.mode == "strategic" else "multi_turn_movement",
			false
		)
	)


func next_request(world: RefCounted, options: Dictionary, execute: bool) -> Dictionary:
	if not loaded or not pending.is_empty() or world == null:
		return {}
	var units := unit_index(world)
	var round := int(world.data.round)
	for key: String in orders:
		var order: Dictionary = orders[key]
		if not enabled(order, options) or order.status not in ["active", "waiting"]:
			continue
		if not units.has(key):
			order.status = "paused"
			order.reason = "Formation is no longer deployed for this player."
			mark_dirty()
			continue
		var unit: Dictionary = units[key]
		if order.get("expected", []) != [int(unit.x), int(unit.y)]:
			order.status = "paused"
			order.reason = "Formation moved outside this plan; review and resume explicitly."
			mark_dirty()
			continue
		while (
			not order.waypoints.is_empty() and order.waypoints.front() == [int(unit.x), int(unit.y)]
		):
			order.waypoints.pop_front()
			order.preview_needed = true
			mark_dirty()
		if order.waypoints.is_empty():
			order.status = "completed"
			order.reason = "Destination reached."
			mark_dirty()
			continue
		if int(order.get("last_round", -1)) == round:
			continue
		var args := unit_arguments(world, unit, order.waypoints.front(), order.mode)
		args["stop_near_enemies"] = bool(options.get("stop_near_enemies", true))
		var command := "get_movement_preview"
		if (
			not bool(order.get("preview_needed", true))
			and int(order.get("preview_round", -1)) == round
		):
			if not execute:
				continue
			command = "planned_move_step"
			var path: Array = order.get("path", [])
			if order.mode == "normal" and path.size() >= 2:
				args["step_x"] = int(path[1][0])
				args["step_y"] = int(path[1][1])
		pending = command
		pending_key = key
		pending_waypoints = order.waypoints.duplicate(true)
		args["command"] = command
		args["_planned"] = true
		return args
	return {}


func accept(command: String, data: Dictionary, round: int) -> void:
	var key := pending_key
	var route_changed: bool = orders.has(key) and orders[key].waypoints != pending_waypoints
	pending = ""
	pending_key = ""
	pending_waypoints.clear()
	if not orders.has(key):
		return
	var order: Dictionary = orders[key]
	if data.get("unit_key") != key:
		order.status = "paused"
		order.reason = "Formation identity changed during execution."
		mark_dirty()
		return
	var interrupted: bool = order.status == "paused"
	order.expected = [int(data.get("x", -1)), int(data.get("y", -1))]
	if route_changed:
		order.path = []
		order.preview_needed = true
		mark_dirty()
		return
	if command == "get_movement_preview" or order.get("path", []).is_empty():
		order.path = data.get("path", []).duplicate(true)
		order.cost = int(data.get("cost", -1))
	elif int(order.get("cost", -1)) >= 0:
		order.cost = maxi(0, int(order.cost) - int(data.get("ap_spent", 0)))
	order["available_capacity"] = int(data.get("available_capacity", -1))
	order["required_capacity"] = int(data.get("required_capacity", -1))
	order.preview_needed = false
	order.preview_round = round
	if interrupted:
		mark_dirty()
		return
	match str(data.get("status", "blocked")):
		"ready":
			order.status = "active"
			order.reason = "Ready; engine revalidates every step."
		"moved", "arrived":
			order.status = "active"
			order.reason = "Following planned route."
			if order.mode == "normal":
				while (
					not order.path.is_empty() and order.path.front().slice(0, 2) != order.expected
				):
					order.path.pop_front()
				if order.path.size() < 2:
					order.preview_needed = true
		"waiting":
			order.status = "waiting"
			order.reason = str(data.get("reason", "Waiting for the next turn."))
			order.last_round = round
		_:
			order.status = "paused"
			order.reason = str(data.get("reason", "The engine interrupted this plan."))
	mark_dirty()


func failed(code: String, message: String) -> void:
	var key := pending_key
	pending = ""
	pending_key = ""
	if orders.has(key) and code not in ["busy", "not_ready"]:
		orders[key].status = "paused"
		orders[key].reason = message
		mark_dirty()


func state_request() -> Dictionary:
	if not loaded or not dirty or scope.is_empty():
		return {}
	var state := extra_state.duplicate(true)
	var saved: Array = []
	for order: Dictionary in orders.values():
		var copy := order.duplicate(true)
		copy.erase("path")
		copy.erase("preview_needed")
		copy.erase("preview_round")
		saved.append(copy)
	state["orders"] = saved
	if JSON.stringify(state).to_utf8_buffer().size() > 58000:
		storage_error = "Frontend state is too large to save; remove unused plans or notes."
		return {}
	return {"command": "set_frontend_state", "scope": scope, "state": state}


func mark_dirty() -> void:
	dirty = true
	changed.emit()


static func unit_index(world: RefCounted) -> Dictionary:
	var result := {}
	for stack: Array in world.units.values():
		for unit: Dictionary in stack:
			result[str(unit.get("unit_key", ""))] = unit
	return result


static func valid_point(point: Variant) -> bool:
	if not point is Array or point.size() != 2:
		return false
	for value: Variant in point:
		if not (value is int or value is float):
			return false
		if (
			not is_finite(float(value))
			or value < 0
			or value > 100000
			or float(value) != floor(float(value))
		):
			return false
	return true


static func unit_arguments(
	world: RefCounted, unit: Dictionary, target: Array, mode: String
) -> Dictionary:
	return {
		"unit": int(unit.index),
		"unit_key": str(unit.unit_key),
		"origin_x": int(unit.x),
		"origin_y": int(unit.y),
		"map": int(world.data.map.index),
		"x": int(target[0]),
		"y": int(target[1]),
		"mode": mode
	}

extends SceneTree

const Plans = preload("res://scripts/planned_orders.gd")
const Shortcuts = preload("res://scripts/shortcuts.gd")
const Settings = preload("res://scripts/launcher_settings.gd")
const Options = preload("res://scripts/usability_settings.gd")
const Help = preload("res://scripts/context_help.gd")
var failures := 0


class PlanWorld:
	extends RefCounted
	var data := {"round": 4, "map": {"index": 0}}
	var formation := {
		"index": 12,
		"unit_key": "2:h:44:0",
		"name": "Test formation",
		"x": 1,
		"y": 2,
		"ap": 20,
		"readiness": 80,
		"morale": 90
	}
	var units: Dictionary

	func _init() -> void:
		units = {Vector2i(1, 2): [formation]}


class HelpApp:
	extends Control
	var world: RefCounted


func _initialize() -> void:
	call_deferred("run")


func check(value: bool, reason: String) -> void:
	if not value:
		failures += 1
		push_error(reason)


func loaded() -> RefCounted:
	var plans := Plans.new()
	plans.observe("campaign:4:2", 2)
	plans.accept_state({"scope": "save-a", "state": {}})
	return plans


func reply(status: String, x := 1, y := 2) -> Dictionary:
	return {
		"unit_key": "2:h:44:0",
		"status": status,
		"x": x,
		"y": y,
		"path": [[1, 2, 0], [2, 2, 10], [3, 2, 20]],
		"cost": 20,
		"ap_spent": 10,
		"reason": "Engine reason"
	}


func key(code: int, ctrl := false, shift := false, alt := false) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	event.alt_pressed = alt
	return event


func run() -> void:
	var world := PlanWorld.new()
	var unit: Dictionary = world.formation
	var identity := str(unit.unit_key)
	var options := {"multi_turn_movement": true, "queued_strategic_movement": true}
	var plans := loaded()
	check(plans.create(unit, Vector2i(3, 2), "normal", true, 4) == "", "Create route")
	plans.create(unit, Vector2i(4, 2), "normal", true, 4)
	check(plans.orders[identity].waypoints == [[3, 2], [4, 2]], "Keep ordered waypoints")
	check(
		plans.next_request(world, options, true).command == "get_movement_preview",
		"Preview before every new-turn execution"
	)
	check(plans.next_request(world, options, true).is_empty(), "Only one outstanding step")
	plans.accept("get_movement_preview", reply("ready"), 4)
	check(plans.next_request(world, options, false).is_empty(), "Notify-only never moves")
	var step: Dictionary = plans.next_request(world, options, true)
	check(step.command == "planned_move_step" and step.step_x == 2, "Execute next route edge only")
	plans.accept("planned_move_step", reply("moved", 2), 4)
	unit.x = 2
	check(plans.orders[identity].path.size() == 2, "Advance cached route after engine move")
	step = plans.next_request(world, options, true)
	check(step.step_x == 3 and step.origin_x == 2, "Revalidate current origin for next step")
	plans.control(identity, "pause", 4)
	plans.accept("planned_move_step", reply("moved", 3), 4)
	unit.x = 3
	check(plans.orders[identity].status == "paused", "In-flight completion preserves interruption")
	check(plans.next_request(world, options, true).is_empty(), "Paused plan cannot execute")
	plans.control(identity, "resume", 4)
	step = plans.next_request(world, options, true)
	check(step.x == 4 and plans.orders[identity].waypoints == [[4, 2]], "Resume advances waypoint")
	plans.accept("get_movement_preview", reply("waiting", 3), 4)
	check(plans.next_request(world, options, true).is_empty(), "Waiting does not retry this round")
	world.data.round = 5
	check(
		plans.next_request(world, options, true).command == "get_movement_preview",
		"Waiting route revalidates after a turn"
	)
	plans.accept("get_movement_preview", reply("blocked", 3), 5)
	check(plans.orders[identity].status == "paused", "Engine unsafe-route result pauses plan")
	plans.control(identity, "resume", 5)
	unit.x = 9
	check(plans.next_request(world, options, true).is_empty(), "External movement interrupts route")
	check(plans.orders[identity].status == "paused", "Unexpected origin requires explicit review")
	unit.x = 3
	plans.create(unit, Vector2i(4, 2), "strategic", false, 5)
	step = plans.next_request(world, options, true)
	check(step.mode == "strategic", "Independent strategic queue command")
	plans.accept("get_movement_preview", reply("waiting", 3), 5)
	var saved: Dictionary = plans.state_request()
	check(not saved.state.orders[0].has("path"), "Sidecars omit transient engine paths")
	var restored := loaded()
	restored.accept_state({"scope": "save-b", "state": saved.state})
	check(
		restored.next_request(world, options, true).is_empty(), "Reload preserves same-round wait"
	)
	world.data.round = 6
	check(
		restored.next_request(world, options, true).mode == "strategic",
		"Strategic queue retries next round"
	)
	restored.accept("get_movement_preview", reply("ready", 3), 6)
	restored.settings_changed({"multi_turn_movement": true, "queued_strategic_movement": false})
	check(restored.orders[identity].status == "paused", "Disabling strategic automation pauses it")
	check(restored.orders.has(identity), "Disabling preserves plan for player review")
	restored.control(identity, "cancel", 6)
	check(restored.orders.is_empty(), "Cancellation removes plan")
	plans.observe("other-save:6:2", 2)
	check(plans.orders.is_empty() and not plans.loaded, "A loaded campaign gets isolated state")
	plans = loaded()
	plans.create(unit, Vector2i(4, 2), "normal", false, 6)
	plans.next_request(world, options, true)
	plans.create(unit, Vector2i(5, 2), "normal", false, 6)
	plans.accept("get_movement_preview", reply("ready", 3), 6)
	check(plans.orders[identity].preview_needed, "Editing in flight invalidates old preview")
	check(plans.orders[identity].path.is_empty(), "Old route cannot survive a waypoint edit")
	plans.accept_state(
		{
			"scope": "bad-data",
			"state":
			{
				"orders":
				[
					{
						"unit_key": identity,
						"mode": "normal",
						"status": "active",
						"expected": [1, 2],
						"waypoints": [["bad", 2]]
					}
				]
			}
		}
	)
	check(plans.orders.is_empty(), "Reject malformed sidecar coordinates")
	plans.accept_state({"scope": "bad-data", "state": {"orders": 12}})
	check(plans.orders.is_empty(), "Reject non-array sidecar orders")
	check(not Plans.valid_point([INF, 2]), "Reject infinite coordinates")

	var settings := Settings.new()
	check(
		Shortcuts.resolve(key(KEY_S), settings, false, false) == "engine_83",
		"Classic S stays strategic"
	)
	check(Shortcuts.resolve(key(KEY_S), settings, true, false) == "pan_down", "Modern S pans")
	check(
		Shortcuts.resolve(key(KEY_S, false, true), settings, true, false) == "engine_83",
		"Modern Shift+S is strategic"
	)
	check(
		Shortcuts.resolve(key(KEY_A, false, true), settings, true, false) == "engine_65",
		"Modern Shift+A is attack"
	)
	settings.set_value("shortcuts", "engine_83", "Ctrl+J")
	check(
		Shortcuts.resolve(key(KEY_J, true), settings, true, false) == "engine_83",
		"User modifier binding"
	)
	check(
		Shortcuts.resolve(key(KEY_S, false, true), settings, true, false) == "",
		"Rebinding removes previous chord"
	)
	check(Shortcuts.parse("Ctrl+S+J").is_empty(), "Reject ambiguous multi-key chord")
	check(Shortcuts.matches(key(KEY_LEFT, false, false, true), "Alt+Left"), "Named modifier chords")
	check(not Shortcuts.matches(key(KEY_S, true, true), "Ctrl+S"), "Modifiers match exactly")
	var defaults := Options.load_options(settings)
	check(
		not defaults.multi_turn_movement and not defaults.queued_strategic_movement,
		"Both movement features default off independently"
	)
	settings.set_value("usability", "multi_turn_movement", true)
	defaults = Options.load_options(settings)
	check(
		defaults.multi_turn_movement and not defaults.queued_strategic_movement,
		"Normal movement toggle leaves strategic queue disabled"
	)

	var app := HelpApp.new()
	app.world = world
	root.add_child(app)
	var help := Help.new()
	app.add_child(help)
	help.configure(app, {"nested_tooltips": true, "tooltip_limit": 2})
	help.open_topic("supply", identity, [], true)
	help.open_topic("logistics", identity, ["supply"], true)
	help.open_topic("current", identity, [], true)
	check(help.stack.size() == 2, "Pinned help respects configured window limit")
	check(
		help.live_text(identity).contains("Test formation"),
		"Contextual help includes real unit values"
	)
	check(help.close_deepest() and help.stack.size() == 1, "Escape closes deepest help window")
	help.configure(app, {"nested_tooltips": false})
	check(help.stack.is_empty(), "Disabling help closes its windows")
	app.queue_free()
	await process_frame
	print("Planned orders, shortcuts and contextual help: ", "PASS" if failures == 0 else "FAIL")
	quit(0 if failures == 0 else 1)

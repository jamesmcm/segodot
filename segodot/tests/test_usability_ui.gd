extends SceneTree
## Exercise services together, including real GPU exports when a display exists.

const World = preload("res://scripts/world_snapshot.gd")
const Options = preload("res://scripts/usability_settings.gd")
var failures := 0


class TestApp:
	extends "res://scripts/native_main.gd"

	func _ready() -> void:
		_build_ui()


func _initialize() -> void:
	call_deferred("run")


func check(value: bool, reason: String) -> void:
	if not value:
		failures += 1
		push_error(reason)


func run() -> void:
	root.size = Vector2i(1440, 900)
	var app := TestApp.new()
	root.add_child(app)
	app.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await process_frame
	var path := "user://usability-ui-test-%d.toml" % Time.get_ticks_usec()
	app.settings.load_file(path)
	app.ui = {
		"ready": true,
		"busy": false,
		"writable": true,
		"context": "fixture:1:0",
		"order_type": 0,
		"hud": {"round": 1, "player": 0, "selected_unit": 0},
		"panels": []
	}
	app.screen = "PlayScreenClass2"
	var data: Dictionary = JSON.parse_string(
		FileAccess.get_file_as_string("res://../protocol/examples/snapshot.json")
	)
	data.context = "fixture:1:0"
	data.campaign_id = "fixture"
	data.read_only = false
	data.units[0].unit_key = "0:h:1:0"
	data.units[0].ap = 100
	data.units[0].readiness = 20
	data.units[0].fuel_requested = 10
	data.units[0].fuel_received = 0
	app._accept_world(data)
	app.selected_unit = 0
	var service: Control = app.usability
	service.observe_ui(app.ui)
	service.plans.accept_state({"scope": "fixture-save", "state": {}})
	app._frontend_setting({"key": "usability.multi_turn_movement", "value": true})
	var persisted := preload("res://scripts/launcher_settings.gd").new()
	persisted.load_file(path)
	var options := Options.load_options(persisted)
	check(
		options.multi_turn_movement and not options.queued_strategic_movement,
		"In-game preference persists independently in TOML"
	)
	service.create_plan(Vector2i(1, 0), "normal", true)
	check(service.plans.orders.size() == 1, "Map gesture creates formation route")
	service._refresh_tracker()
	check(service.tracker_list.item_count == 1, "Tracker shows own formation")
	var detail_text: String = service.tracker_detail.get_parsed_text()
	check(
		detail_text.contains("Readiness: 20") and detail_text.contains("Guard: Off"),
		"Tracker displays contextual readiness and formatted Guard status"
	)
	service.open_palette()
	check(service.palette_list.item_count > 10, "Empty palette query lists commands")
	var has_shortcut_badge := false
	for idx in range(service.palette_list.item_count):
		if "[Ctrl+U]" in service.palette_list.get_item_text(idx):
			has_shortcut_badge = true
			break
	check(has_shortcut_badge, "Command palette shows active keyboard shortcuts")
	var down_key := InputEventKey.new()
	down_key.keycode = KEY_DOWN
	down_key.pressed = true
	service._palette_search_input(down_key)
	check(
		service.palette_list.get_selected_items() == PackedInt32Array([1]),
		"Down arrow in palette search selects next item"
	)
	check(
		not service.tracker_list.get_item_text(0).ends_with("· "),
		"Tracker rows omit dangling separators"
	)
	service.palette_search.text = "Example formation"
	service._refresh_palette()
	check(service.palette_list.item_count == 1, "Palette searches real formation names")
	service.inspect_hex(Vector2i.ZERO)
	service._refresh_inspector()
	var details: RichTextLabel = service.windows.inspector.content.get_node("Details")
	check(
		details.get_parsed_text().contains("10 requested"), "Pinned inspector includes live supply"
	)
	service.open_notifications()
	check(
		service.windows.notifications.content.get_child_count() > 1,
		"Supply/readiness shortfall creates actionable notice"
	)
	service._notice_action("0:h:1:0", 1)
	service._refresh_notifications()
	check(
		service.windows.notifications.content.get_child_count() == 1,
		"Snooze suppresses this round's notice"
	)
	service.open_shortcuts()
	check(
		service.windows.shortcuts.content.get_child_count() == 1, "Searchable shortcut editor opens"
	)
	check(
		service.windows.shortcuts.content.get_child(0).rows.get_child_count() > 20,
		"Empty shortcut query lists bindings"
	)
	var request: Dictionary = service.plans.next_request(app.world, service.options, true)
	service._send(request)
	service.manual_action({"kind": "key", "key": 77, "pressed": true})
	check(
		not app.actions.any(func(action): return action.get("_planned", false)),
		"Manual movement prunes an unsent planner request"
	)
	check(service.plans.pending.is_empty(), "Pruning also releases planner's outstanding request")
	service.control_selected("resume")
	var pause_key := InputEventKey.new()
	pause_key.keycode = KEY_P
	pause_key.ctrl_pressed = true
	pause_key.shift_pressed = true
	pause_key.pressed = true
	service._information_window_key(pause_key, service.windows.units)
	check(
		service.plans.orders["0:h:1:0"].status == "paused",
		"Pause shortcut works while an information window has focus"
	)
	service.control_selected("resume")
	var order_ui: Dictionary = app.ui.duplicate(true)
	order_ui.order_type = 18
	service.observe_ui(order_ui)
	check(
		not app.map_view.context_menu_input, "Original right-click order targeting stays available"
	)
	check(
		service.plans.orders["0:h:1:0"].status == "paused",
		"Original order buttons interrupt a route"
	)
	service.observe_ui(app.ui)
	service.control_selected("resume")
	app._frontend_setting({"key": "usability.multi_turn_movement", "value": false})
	check(
		service.plans.orders["0:h:1:0"].status == "paused", "In-game switch pauses existing route"
	)
	service._update_route_overlay()
	check(app.map_view.planned_routes.size() == 1, "Paused route stays available for review")
	service.update_scale(1.5)
	check(
		service.windows.units.content_scale_factor == 1.5,
		"Frontend scale reaches information windows"
	)
	service.update_scale(1.0)
	# Save can already be queued when edits arrive during a metadata RPC.
	app.actions.clear()
	service.storing_revision = -1
	service.plans.extra_state["save_marker"] = "older"
	service.plans.mark_dirty()
	service.flush_state()
	var older: Dictionary = app.actions.pop_front()
	app.actions.append({"kind": "save"})
	service.plans.extra_state.save_marker = "latest queued orders"
	service.plans.mark_dirty()
	check(not service.prepare_action(app.actions.front()), "Save waits for in-flight metadata")
	service.accept("set_frontend_state", {"scope": older.scope})
	check(
		not service.prepare_action(app.actions.front()),
		"Save waits for edits made during that write"
	)
	check(
		app.actions.front().get("command") == "set_frontend_state",
		"Latest metadata is inserted ahead of the already queued save"
	)
	var latest: Dictionary = app.actions.pop_front()
	check(
		latest.state.save_marker == "latest queued orders", "Save barrier sends current additions"
	)
	check(service.prepare_action(latest), "Metadata itself passes the save barrier")
	service.accept("set_frontend_state", {"scope": latest.scope})
	check(
		service.prepare_action(app.actions.front()),
		"Save proceeds after latest metadata acknowledgement"
	)
	shortcut_checks(app)
	if DisplayServer.get_name() != "headless":
		var map_file := "user://usability-map-test.png"
		var view_file := "user://usability-view-test.png"
		check(
			await service.capture_service.save(app, map_file, true) == OK, "Whole-map PNG capture"
		)
		var image := Image.load_from_file(map_file)
		check(image.get_size() == Vector2i(340, 240), "Whole-map capture includes exact map extent")
		check(
			(
				image.get_pixel(64, 48).get_luminance()
				> image.get_pixel(170, 192).get_luminance() + 0.1
			),
			"Whole-map capture preserves shroud on unknown terrain"
		)
		check(
			await service.capture_service.save(app, view_file, false) == OK,
			"HUD-free viewport capture"
		)
		image = Image.load_from_file(view_file)
		check(image.get_size() == root.size, "Viewport PNG uses actual viewport resolution")
		check(
			service.windows.units.visible, "Capture restores previously visible information panels"
		)
		for file: String in [map_file, view_file]:
			DirAccess.remove_absolute(file)
	guidance_checks(app)
	management_checks(app)
	app.world.units.clear()
	service._refresh_tracker()
	check(service.tracker_list.item_count == 1, "Plans for removed formations remain cancellable")
	service.control_selected("cancel")
	service._refresh_tracker()
	check(service.tracker_list.item_count == 0, "Cancel removes a retired formation's plan")
	var busy_ui: Dictionary = app.ui.duplicate(true)
	busy_ui.ready = false
	busy_ui.frontend_storage_error = "Game saved, but frontend additions could not be saved."
	service.observe_ui(busy_ui)
	check(
		app.toast.text.contains("could not be saved"),
		"Autosave companion errors surface during AI work"
	)
	busy_ui.frontend_storage_error = ""
	service.observe_ui(busy_ui)
	check(service.plans.storage_error.is_empty(), "Successful companion save clears its error")
	app._screen_entered("FirstScreenClass2")
	check(not service.windows.units.visible, "Information windows close on leaving play")
	DirAccess.remove_absolute(path)
	app.queue_free()
	await process_frame
	print("Usability UI and capture checks: ", "PASS" if failures == 0 else "FAIL")
	quit(0 if failures == 0 else 1)


func guidance_checks(app: Control) -> void:
	var service: Control = app.usability
	var guidance: Node = service.guidance
	app.ui.battle_animation_active = true
	check(app._ui_interval() == 50, "Active battle effects poll fast enough to finish visibly")
	app.ui.battle_animation_active = false
	check(app._ui_interval() == 800, "Finished effects restore the normal polling interval")
	app.ui.order_type = 1
	guidance._process(0)
	var reply := {
		"context": app.ui.context,
		"unit_key": "0:h:1:0",
		"map": 0,
		"x": 0,
		"y": 0,
		"hq":
		{
			"index": 1,
			"name": "Assigned HQ",
			"x": 0,
			"y": 0,
			"power": 100,
			"cells": [[0, 0, 100], [1, 0, 60]]
		},
		"composition":
		[
			{
				"name": "Armor",
				"power": 10,
				"terrains":
				[{"terrain": 0, "attack": 0.5, "defense": 1.0}, {"terrain": -1, "attack": 0.1}]
			}
		]
	}
	guidance.accept(reply)
	check(not app.map_view.hq_guidance.is_empty(), "Movement shows assigned-HQ range")
	check(
		not app.map_view.terrain_hazards.has(Vector2i(1, 1)),
		"Terrain warnings exclude unknown hexes"
	)
	app.map_view.hover_coord = Vector2i(1, 0)
	guidance._update_banner()
	check(
		guidance.heading.text == "Terrain disadvantage",
		"Hovered disadvantage creates a highlighted warning"
	)
	check(
		guidance.detail.text.contains("destination command power 60%"),
		"HQ banner uses destination predictor"
	)
	reply["entrenchment"] = {"current": 80, "cells": [[1, 0, 20]]}
	reply["fuel"] = {
		"kind": "items",
		"items":
		[{"name": "Fuel", "available": 1, "by_steps": [[0, 0, 0, 0, 0], [1.2, 0, 2, 0, 2]]}]
	}
	app.map_view.movement_cells = {Vector2i(1, 0): [10, Vector2i.ZERO, 0]}
	guidance.accept(reply)
	check(
		guidance.heading.text == "Movement warning",
		"Fuel and entrenchment risks receive a highlighted heading"
	)
	check(
		(
			guidance.detail.text.contains("lose 60 points")
			and guidance.detail.text.contains("Fuel exhaustion risk")
		),
		"Move info combines actual entrenchment and item-fuel warnings"
	)
	app.ui.order_type = 18
	guidance._update_banner()
	check(
		not guidance.detail.text.contains("Fuel exhaustion risk"),
		"Strategic deployment does not reuse normal fuel estimates"
	)
	app.ui.order_type = 1
	app.map_view.movement_cells[Vector2i(1, 0)][1] = Vector2i(1, 0)
	guidance._update_banner()
	check(
		not guidance.detail.text.contains("Fuel exhaustion risk"),
		"A cyclic predecessor field cannot invent a fuel forecast"
	)
	app.map_view.movement_cells[Vector2i(1, 0)][1] = Vector2i.ZERO
	app._frontend_setting({"key": "usability.hq_range_overlay", "value": false})
	guidance._process(0)
	check(
		app.map_view.hq_guidance.is_empty() and not app.map_view.terrain_hazards.is_empty(),
		"HQ toggle leaves independent terrain warning active"
	)
	app._frontend_setting({"key": "usability.terrain_warnings", "value": false})
	guidance._process(0)
	check(
		guidance.panel.visible and app.map_view.terrain_hazards.is_empty(),
		"Disabling terrain and HQ overlays retains independent fuel/entrenchment advice"
	)
	app._frontend_setting({"key": "usability.entrenchment_warnings", "value": false})
	app._frontend_setting({"key": "usability.fuel_warnings", "value": false})
	guidance._process(0)
	guidance.accept(reply)
	check(not guidance.panel.visible, "Late guidance reply cannot resurrect disabled overlay")
	check(reply.has("composition"), "Clearing advice does not mutate the bridge response")
	app.ui.order_type = 0


func shortcut_checks(app: Control) -> void:
	var service: Control = app.usability
	var shortcuts := preload("res://scripts/shortcuts.gd")
	for binding: String in ["Ctrl+J", ""]:
		app.settings.set_value("shortcuts", "save", binding)
		app.actions.clear()
		var old_save := InputEventKey.new()
		old_save.keycode = KEY_S
		old_save.ctrl_pressed = true
		old_save.pressed = true
		app._unhandled_input(old_save)
		check(app.actions.is_empty(), "Remapping or unbinding Save disables old Ctrl+S")
	app.settings.set_value("shortcuts", "save", "Ctrl+J")
	var new_save := InputEventKey.new()
	new_save.keycode = KEY_J
	new_save.ctrl_pressed = true
	new_save.pressed = true
	app._unhandled_input(new_save)
	check(
		app.actions.any(func(action): return action.get("kind") == "save"),
		"Remapped Save still dispatches the save command"
	)
	app.actions.clear()
	for entry: Array in [["engine_112", KEY_F1], ["strategic_map", KEY_F4], ["minimap", KEY_F8]]:
		app.settings.set_value("shortcuts", entry[0], "")
		var event := InputEventKey.new()
		event.keycode = entry[1]
		event.pressed = true
		var minimap_visible: bool = app.minimap.visible
		var strategic_visible: bool = app.strategic_map.visible
		app._unhandled_input(event)
		check(app.actions.is_empty(), "Unbound function key does not reach the engine")
		check(
			(
				app.minimap.visible == minimap_visible
				and app.strategic_map.visible == strategic_visible
			),
			"Unbound function key does not trigger a legacy map overlay"
		)
	var alias := InputEventKey.new()
	alias.keycode = KEY_M
	alias.ctrl_pressed = true
	alias.pressed = true
	check(service.handle_key(alias), "Unbinding Minimap also consumes old Ctrl+M")
	app.settings.data.shortcuts.erase("minimap")
	check(
		shortcuts.resolve(alias, app.settings, false, false) == "minimap",
		"Default minimap retains its Ctrl+M alias"
	)
	var editor: Control = service.windows.shortcuts.content.get_child(0)
	editor._save("save", "   ")
	check(
		editor.status.text == "Binding cleared."
		and app.settings.get_value("shortcuts", "save") == "",
		"Whitespace-only shortcut unbinds cleanly without false conflicts"
	)
	editor._save("save", "Ctrl+M")
	check(
		editor.status.text.contains("already assigned"),
		"Shortcut conflict checks include default aliases"
	)
	app.settings.set_value("shortcuts", "minimap", "")
	editor._save("save", "Ctrl+M")
	check(
		shortcuts.resolve(alias, app.settings, false, false) == "save",
		"Unbinding a command frees its alias for another command"
	)
	editor.search.text = "Ctrl+M"
	editor._refresh()
	check(editor.rows.get_child_count() == 1, "Shortcut search finds custom saved bindings")
	editor.search.text = ""
	editor._refresh()
	var temp_field := LineEdit.new()
	editor.capture_field = temp_field
	var esc_event := InputEventKey.new()
	esc_event.keycode = KEY_ESCAPE
	esc_event.pressed = true
	editor._capture(esc_event)
	check(editor.capture_field == null, "Escape cancels key capture instead of binding Esc")
	temp_field.free()
	var group_move := InputEventKey.new()
	group_move.keycode = KEY_M
	group_move.shift_pressed = true
	group_move.pressed = true
	check(not service.handle_key(group_move), "Unlisted original modifier chords remain available")
	service.options.shortcut_remapping = false
	var old_save := InputEventKey.new()
	old_save.keycode = KEY_S
	old_save.ctrl_pressed = true
	old_save.pressed = true
	app._unhandled_input(old_save)
	check(
		app.actions.any(func(action): return action.get("kind") == "save"),
		"Disabling remapping restores legacy shortcuts"
	)
	service.options.shortcut_remapping = true
	service.held_shortcuts.clear()
	app.actions.clear()
	for key: String in ["save", "engine_112", "strategic_map", "minimap"]:
		app.settings.data.shortcuts.erase(key)


func management_checks(app: Control) -> void:
	var service: Control = app.usability
	var browser: Node = service.management
	browser.open("model")
	browser.accept(
		{
			"context": app.ui.context,
			"graphics_revision": "opaque-epoch:2",
			"round": 1,
			"entries":
			[
				{
					"kind": "model",
					"id": 1,
					"name": "Test model",
					"summary": "Infantry",
					"facts": {"Soft attack": 30}
				},
				{
					"kind": "leader",
					"id": 2,
					"name": "Test leader",
					"summary": "Governor",
					"facts": {"Relation": 70},
					"links": [{"kind": "zone", "id": 3, "label": "Governed zone"}]
				},
				{
					"kind": "zone",
					"id": 3,
					"name": "Test zone",
					"summary": "Zone",
					"facts": {"Population points": 10}
				}
			]
		}
	)
	check(browser.revision == "opaque-epoch:2", "Graphics revision remains an opaque token")
	check(
		browser.rows.item_count == 1 and browser.details.text.contains("Soft attack: 30"),
		"Management view displays selected original stats"
	)
	browser.open("model", 999999)
	check(
		browser._current().is_empty(),
		"Removed management entity does not silently select another entity"
	)
	browser.open("model", 1)
	browser._pin()
	check(browser.comparison.text.contains("Test model"), "Comparison panel can pin an entry")
	browser.open("leader", 2)
	browser._follow({"kind": "zone", "id": 3})
	check(
		browser.category == "zone" and browser.selected == "zone:3",
		"Management cross-reference opens matching entity"
	)
	service.navigate_history(-1)
	check(
		browser.category == "leader" and browser.selected == "leader:2",
		"Navigation history returns across management categories"
	)
	service.palette_search.text = "Test leader"
	service._refresh_palette()
	check(service.palette_list.item_count == 1, "Global search includes player management entries")
	app._frontend_setting({"key": "usability.nested_tooltips", "value": false})
	browser.open("reference", 0)
	check(
		browser.rows.item_count > 10 and browser.details.text.contains("General reference"),
		"Reference browser works independently of hover tooltips"
	)
	browser.open("leader", 2)
	app._frontend_setting({"key": "usability.leader_browser", "value": false})
	service._refresh_palette()
	check(
		service.palette_list.item_count == 0 and not browser.window.visible,
		"Per-feature toggle hides browser and management search entries"
	)
	var original_context: String = app.ui.context
	var original_round: int = app.world.data.round
	for round: int in [2, 3]:
		var old_window: Window = browser.window
		app.ui.context = "fixture:%d:0" % round
		app.world.data.context = app.ui.context
		app.world.data.round = round
		service.observe_ui(app.ui)
		check(
			old_window.is_queued_for_deletion() and not old_window.visible,
			"Turn changes dispose the old management browser"
		)
		check(
			not service.windows.has("management_browser"),
			"Turn changes remove the disposed browser from the window registry"
		)
		browser.open("model")
		check(browser.window != old_window, "Next turn opens a fresh management browser")
		check(
			browser.search.get_signal_connection_list("text_changed").size() == 1,
			"Search dispatches once after reopening across turns"
		)
		check(browser.sort_order.item_count == 4, "Sort options do not accumulate across turns")
		check(browser.rows.item_count == 0, "Previous turn's catalog is cleared")
	app.ui.context = original_context
	app.world.data.context = original_context
	app.world.data.round = original_round
	service.observe_ui(app.ui)

extends SceneTree
const World = preload("res://scripts/world_snapshot.gd")
class TestApp extends "res://scripts/native_main.gd":
	func _ready() -> void: _build_ui()
class CountingAudio extends "res://scripts/audio_manager.gd":
	var played := 0
	func play_effect(_path: String, _volume: float) -> void: played += 1
var errors := 0
func check(value: bool, message: String) -> void:
	if not value: errors += 1; push_error(message)
func _initialize() -> void: call_deferred("run")
func run() -> void:
	root.size = Vector2i(1440,900)
	var app := TestApp.new()
	app.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(app)
	await process_frame
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://../protocol/examples/snapshot.json"))
	app._accept_world(data)
	var panels := [
		{"name":"ResourceWindowClass2","order":0,"position":[0,0],"size":[1920,75],"texts":[],"controls":[
			{"id":"end","type":"button","label":"End your turn","description":"End your turn","source":"ButtonPartClass","rect":[1856,9,54,39],"art":[]}]},
		{"name":"LeftSideBar","order":1,"position":[0,75],"size":[185,693],"texts":[],"controls":[
			{"id":"left","type":"button","label":"Empire","source":"hit_region","rect":[150,206,35,65],"art":[]}]},
		{"name":"RightSideBar","order":2,"position":[1735,75],"size":[185,693],"texts":[],"controls":[]},
		{"name":"UdsOrderWindowClass","order":3,"position":[0,768],"size":[1920,90],"texts":[],"controls":[]},
		{"name":"PlayExtraWindowClass2","order":4,"position":[0,858],"size":[1920,222],"texts":[],"controls":[
			{"id":"page","type":"button","label":"Troops","source":"ButtonPartClass","rect":[1536,5,44,196],"art":[]}]},
	]
	var ui := {"native":true,"writable":true,"ready":true,"busy":false,"context":"fixture:1:0","state_id":"first",
		"screen":"PlayScreenClass2","canvas":[1920,1080],"order_type":0,
		"audio":{"music":false,"sound":true,"volume":70,"volume2":70},
		"hud":{"selected_unit":-1},"panels":panels}
	app._accept_ui(ui)
	check(app.hud.panel_nodes.size() == 5, "Every original map window is presented as a panel")
	check(app.hud.design == Vector2(1920,1080), "HUD uses the engine canvas coordinate space")
	var right: Control = app.hud.panel_nodes.get("RightSideBar:2")
	check(right != null and right.position == Vector2(1735,75), "Panels retain original window coordinates")
	check(right.mouse_filter == Control.MOUSE_FILTER_IGNORE, "Transparent sidebars leave map space visible and clickable")
	check(app.minimap.inset_right >= 185 and app.minimap.inset_bottom >= 300, "Minimap stays clear of the side and bottom panels")
	app._action({"kind":"click","target":"end","state_id":"first"})
	check(app.actions.back().target == "end", "Original hit regions dispatch their controller id")
	var region_button: Button = app.hud.panel_nodes["LeftSideBar:1"].find_children("*", "Button", true, false)[0]
	var pointer := InputEventMouseButton.new()
	pointer.pressed = true
	pointer.button_index = MOUSE_BUTTON_LEFT
	pointer.position = Vector2(7,10)
	region_button.gui_input.emit(pointer)
	region_button.pressed.emit()
	check(app.actions.back().offset_x == 7 and app.actions.back().offset_y == 10, "Painted hit regions preserve the pointer's position within the control")
	app.actions.clear()
	var key := InputEventKey.new()
	key.keycode = KEY_A; key.pressed = true
	app._unhandled_input(key)
	check(app.actions.back().key == 65, "A reaches the original attack hotkey")
	key.keycode = KEY_SHIFT; app._unhandled_input(key)
	key.pressed = false; app._unhandled_input(key)
	check(app.actions[-2].key == 16 and not app.actions.back().pressed, "Modifier key down/up reach the controller")
	key.keycode = KEY_BRACKETLEFT; key.pressed = true; app._unhandled_input(key)
	check(app.actions.back().key == 219, "Punctuation uses Windows virtual key codes")
	app._release_keys()
	check(app.held_keys.is_empty() and not app.actions.back().pressed, "Losing focus releases held keys")
	var queued := app.actions.size()
	var pan: Vector2 = app.map_view.pan
	app.minimap.navigate.emit(Vector2i(1,0))
	check(app.map_view.pan != pan and app.actions.size() == queued, "Minimap navigation moves only the local camera")
	check(app.minimap.map.marker_layer.get_parent() == app.minimap.marker_clip, "Camera outline updates outside the cached minimap texture")
	app.map_view.set_path({"path":[[3,3],[2,3],[1,3]],"mouse_over":[3,3],"cost":12,"active":true})
	check(app.map_view.path_points.size() == 3 and app.map_view.path_cost == 12, "Original hover path reaches the native map")
	app.map_view.clear_path()
	check(app.map_view.path_points.is_empty(), "Path clears when the order ends")
	var wrapped: Dictionary = data.duplicate(true)
	wrapped.map.wrap_x = true
	var wrap_world := World.new()
	check(wrap_world.load_snapshot(wrapped).is_empty(), "Wrapped fixture loads")
	app.map_view.set_world(wrap_world)
	app.map_view.zoom = 1.0
	app.map_view.pan = Vector2.ZERO
	check(app.map_view.wrap and is_equal_approx(app.map_view.map_period, 3 * 106.0), "Wrap period follows the map width")
	check(app.map_view._offsets().size() >= 3, "Wrapped map renders enough copies to cover wide viewports")
	var seam: Vector2i = app.map_view.coordinate_at(Vector2(3 * 106.0 + 5.0, 24.0))
	check(seam.x == 0 and seam.y == 0, "Picking wraps across the horizontal seam")
	check(app.map_view.coordinate_at(Vector2(3 * 106.0 - 5.0, 24.0)) == Vector2i(0, 0), "Left half of wrapped column zero is pickable")
	check(app.map_view.coordinate_at(Vector2(-5.0, 24.0)) == Vector2i(0, 0), "Negative seam coordinates pick the same tile")
	app.map_view.wrap_render = false
	check(app.map_view.coordinate_at(Vector2(3 * 106.0 + 5.0, 24.0)) == Vector2i(-1,-1), "Finite strategic overviews do not select invisible wrapped copies")
	app.map_view.wrap_render = true
	# A revision must never replace a complete counter with a temporary fallback. Removed
	# and newly hidden contacts must nevertheless vanish as soon as the snapshot changes.
	wrapped["context"] = "counter-session:1:0"
	wrapped["graphics_revision"] = "counter-session:1"
	var counter_world := World.new()
	check(counter_world.load_snapshot(wrapped).is_empty(), "Counter fixture loads")
	app.map_view.set_world(counter_world)
	var counter_image := Image.create(80, 80, false, Image.FORMAT_RGBA8)
	counter_image.fill(Color.GOLD)
	var atlas := {"context":wrapped.context,"graphics_revision":wrapped.graphics_revision,"png":Marshalls.raw_to_base64(counter_image.save_png_to_buffer()),"counters":[{"unit":0,"rect":[0,0,80,80]}]}
	check(app.map_view.accept_counters(atlas).is_empty(), "Counter atlas loads")
	var old_texture: Texture2D = app.map_view.assets.counters[0].texture
	wrapped.graphics_revision = "counter-session:2"
	var refreshed := World.new()
	refreshed.load_snapshot(wrapped)
	app.map_view.set_world(refreshed)
	check(app.map_view.assets.counters.has(0) and app.map_view.assets.counters[0].texture == old_texture, "Selection revision retains the displayed counter atlas")
	var bad_atlas := atlas.duplicate(true)
	bad_atlas.graphics_revision = wrapped.graphics_revision
	bad_atlas.png = ""
	check(not app.map_view.accept_counters(bad_atlas).is_empty() and app.map_view.assets.counters[0].texture == old_texture, "A failed atlas replacement cannot erase displayed counters")
	app.map_view.accept_counters(atlas)
	check(app.map_view.assets.counter_revision == "counter-session:1", "Stale counter responses cannot overwrite a newer snapshot")
	wrapped.units = []
	refreshed = World.new()
	refreshed.load_snapshot(wrapped)
	app.map_view.set_world(refreshed)
	check(app.map_view.assets.counters.is_empty(), "Counters for removed or concealed formations are pruned immediately")
	var retry_channel: Node = app._channel()
	app.want_world = false
	app.want_counters = true
	retry_channel.command_failed.emit("get_map_counters", "stale_context", "Refresh formation graphics")
	retry_channel.failed.emit("stale_context: Refresh formation graphics")
	check(app.want_world and not app.want_counters, "A raced atlas request refreshes the snapshot before retrying")
	app.map_view.set_world(app.world)
	app.map_view.set_path({"path":[[5,5],[4,5]],"group_paths":[[[5,5],[5,4],[4,4]]],"mouse_over":[5,5]})
	check(app.map_view.path_groups.size() == 1, "Group movement paths reach the native map")
	var order_panel: Control = app.hud.panel_nodes["UdsOrderWindowClass:3"]
	order_panel.name = "RenamedAfterPanelReplacement"
	app.map_view.set_path({"path":[[5,5],[4,5]], "mouse_over":[5,5], "cost":37})
	var order_art: Control = order_panel.get_children().filter(func(child): return child.get_script() == preload("res://scripts/native_art.gd"))[0]
	check(order_art.movement_cost == 37, "AP cost reaches the status artwork even when Godot renamed a replaced panel")
	var before_actions: int = app.actions.size()
	app.minimap.visible = false
	app._action({"kind":"click","label":"MINIMAP"})
	check(app.minimap.visible and app.actions.size() == before_actions, "MINI toggles the native minimap without a controller click")
	app._action({"kind":"click","label":"MINIMAP"})
	check(not app.minimap.visible, "MINI closes the native minimap")
	app.strategic_map.visible = false
	app._action({"kind":"click","label":"STRATEGIC MAP"})
	check(not app.strategic_map.visible and app.actions.size() == before_actions + 1, "S.MAP reaches the original strategic controller and filters")
	app.strategic_map.visible = false
	# A management screen keeps its original window placement instead of a generic tab list.
	var management := ui.duplicate(true)
	management.state_id = "management"
	management.screen = "ManagementScreenClass"
	management.panels = [
		{"name":"ManagementScreenClass","order":-1,"kind":"screen","position":[0,0],"size":[1920,1080],"texts":[],"controls":[]},
		{"name":"SpecialWindowClass8","order":0,"position":[500,160],"size":[700,500],"texts":[],"controls":[
			{"id":"list","type":"list","label":"","rect":[10,20,150,150],"rows":[{"text":"Infantry","detail":"","row":0}],"selected":0}]},
	]
	app._accept_ui(management)
	check(app.hud.panel_nodes.has("SpecialWindowClass8:0"), "Management windows use their own rectangle")
	check(app.hud.panel_nodes.size() == 2, "Obsolete map panels are removed on a screen change")
	var builds: int = app.map_view.overlay_builds
	app._accept_ui(management)
	check(app.map_view.overlay_builds == builds, "Stable descriptors retain native controls")
	app.strategic_map.open()
	check(app.strategic_map.map_view.political and app.strategic_map.map_view.city_labels, "Strategic map defaults to nation colours and city labels")
	var cinema := ui.duplicate(true)
	cinema.screen = "DynamicCinematicsScreenClass"
	cinema.ready = false
	cinema.panels = [{"name":"DynamicCinematicsScreenClass","order":-1,"kind":"screen","position":[0,0],"size":[1920,1080],"texts":[],"controls":[
		{"id":"screen:continue","type":"button","label":"Continue","rect":[1,1040,100,30]}]}]
	app._accept_ui(cinema)
	app.actions.clear()
	pointer.position = Vector2(600,300)
	app.hud.panel_nodes["DynamicCinematicsScreenClass:-1"].gui_input.emit(pointer)
	check(app.actions.size() == 1 and app.actions[0].target == "screen:continue", "Clicking cinematic artwork continues through its original controller")
	app.map_view.set_movement_field({"id":"original-field", "cells":[[0,0,0,-1,-1,0], [0,1,10,0,0,0], [1,1,20,0,1,0]]})
	check(app.map_view.preview_movement(Vector2i(1,1)), "An engine movement field handles hover locally")
	check(app.map_view.path_points == [Vector2i(1,1),Vector2i(0,1),Vector2i(0,0)] and app.map_view.path_cost == 20, "Local preview follows original predecessors and cost")
	app.map_view.preview_movement(Vector2i(2,2))
	check(app.map_view.path_points.is_empty() and app.map_view.path_cost == -1, "Unreachable hover clears the previous route")
	app.map_view.set_movement_field(null)
	check(app.map_view.movement_cells.is_empty(), "Changing order invalidates the old predecessor field")
	var audio := CountingAudio.new()
	root.add_child(audio)
	audio.accept_events({"epoch":"first", "latest":2, "events":[{"sequence":2,"kind":"effect","path":"click.wav"}]})
	audio.accept_events({"epoch":"first", "latest":1, "events":[{"sequence":1,"kind":"effect","path":"click.wav"}]})
	check(audio.played == 1 and audio.last_sequence == 2, "A late audio poll cannot replay sounds delivered with an action")
	audio.accept_events({"epoch":"new-save", "latest":1, "events":[{"sequence":1,"kind":"effect","path":"click.wav"}]})
	check(audio.played == 2 and audio.last_sequence == 1, "A new save can restart the sound sequence")
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_8_BITS
	wav.mix_rate = 22050
	wav.data = PackedByteArray([128,128,128,128])
	var sound_path := "user://native-audio-cache-test.wav"
	wav.save_to_wav(sound_path)
	check(audio.load_stream(sound_path) == audio.load_stream(sound_path), "Repeated sound effects reuse the decoded stream")
	DirAccess.remove_absolute(sound_path)
	audio.queue_free()
	var native_event := management.duplicate(true)
	native_event["screen"] = "DynamicCinematicsScreenClass"
	native_event["native_cinematic"] = true
	native_event["panels"] = [{"name":"DynamicCinematicsScreenClass","kind":"screen","order":-1,"position":[0,0],"size":[1920,1080],"texts":[],"controls":[{"id":"screen:continue","source":"screen_hit","type":"button","label":"Continue","enabled":true,"rect":[1,1040,100,30]}]}]
	app._accept_ui(native_event)
	check(not app._has_cinematic_screen() and not app.map_view.visible, "A native event uses source artwork without polling composed frames or showing the map")
	app.actions.clear()
	var native_screen: Control = app.hud.panel_nodes["DynamicCinematicsScreenClass:-1"]
	native_screen.gui_input.emit(pointer)
	check(app.actions.size() == 1 and app.actions[0].target == "screen:continue", "Clicking a native event's background uses the original Continue controller")
	var newer := app.ui.duplicate(true)
	newer["ui_session"] = "test-session"
	newer["ui_serial"] = 2
	newer["state_id"] = "newer"
	app._accept_ui(newer)
	var stale := newer.duplicate(true)
	stale["ui_serial"] = 1
	stale["state_id"] = "stale"
	app._accept_ui(stale)
	check(app.ui.state_id == "newer", "A delayed presentation response cannot roll back an input response")
	app.queue_free()
	for i in range(3): await process_frame
	print("Native frontend checks: ", "PASS" if errors==0 else "FAIL")
	quit(0 if errors==0 else 1)

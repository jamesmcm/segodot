extends Node
## Captures reuse HexMap, including observer-filtered world data and source art.
## Large worlds fit within 8192 pixels per side to bound GPU/readback memory.

const HexMap = preload("res://scripts/hex_map.gd")
const MAX_SIZE := 8192
var capturing := false


func choose_path(app: Control, whole_map: bool) -> void:
	if capturing:
		return
	var picker := FileDialog.new()
	picker.access = FileDialog.ACCESS_FILESYSTEM
	picker.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	picker.add_filter("*.png", "PNG image")
	picker.current_file = (
		("segodot-map-" if whole_map else "segodot-view-")
		+ Time.get_datetime_string_from_system().replace(":", "-")
		+ ".png"
	)
	app.add_child(picker)
	picker.file_selected.connect(
		func(path):
			picker.hide()
			await save(app, path, whole_map)
			picker.queue_free()
	)
	picker.canceled.connect(picker.queue_free)
	picker.popup_centered_ratio(0.7)


func save(app: Control, path: String, whole_map: bool) -> Error:
	if capturing or app.world == null:
		return ERR_BUSY
	if DisplayServer.get_name() == "headless":
		app._toast("Image capture needs a graphical display.")
		return ERR_UNAVAILABLE
	capturing = true
	var image: Image
	if whole_map:
		image = await _map_image(app)
	else:
		var hidden: Array[CanvasItem] = []
		for item: CanvasItem in [app.hud, app.minimap, app.strategic_map]:
			if item.visible:
				hidden.append(item)
				item.hide()
		var windows: Array[Window] = []
		for window: Window in app.usability.windows.values():
			if window.visible:
				windows.append(window)
				window.hide()
		await RenderingServer.frame_post_draw
		image = app.get_viewport().get_texture().get_image()
		for item: CanvasItem in hidden:
			if is_instance_valid(item):
				item.show()
		for window: Window in windows:
			if is_instance_valid(window):
				window.show()
	var error := ERR_CANT_CREATE if image == null or image.is_empty() else image.save_png(path)
	capturing = false
	app._toast(
		"Screenshot saved: " + path if error == OK else "Capture failed: " + error_string(error)
	)
	return error


func _map_image(app: Control) -> Image:
	var world: RefCounted = app.world
	var extent := Vector2(
		(world.width - 1) * HexMap.COLUMN_STEP + 2 * HexMap.RADIUS,
		(world.height + 0.5) * HexMap.HEX_HEIGHT
	)
	var scale := minf(1.0, float(MAX_SIZE) / maxf(extent.x, extent.y))
	var viewport := SubViewport.new()
	viewport.size = Vector2i((extent * scale).ceil())
	viewport.disable_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(viewport)
	var map := HexMap.new()
	map.wrap_render = false
	viewport.add_child(map)
	map.size = Vector2(viewport.size)
	map.set_world(world)
	map.terrain_renderer.terrain_mod_dir = app.map_view.terrain_renderer.terrain_mod_dir
	map.terrain_renderer.terrain_icons = app.map_view.terrain_renderer.terrain_icons
	if not app.manifest.is_empty():
		map.accept_manifest(app.manifest, str(app.bridge.config.get("asset_dir", "")))
	# Reuse the completed counter atlas; never request or expose hidden units.
	map.assets = app.map_view.assets
	map.set_layers(app.map_view.layers)
	map.zoom = scale
	map.pan = Vector2(HexMap.RADIUS, HexMap.HEX_HEIGHT / 2) * scale
	map._rebuild_overlays()
	map._update_camera()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image := viewport.get_texture().get_image()
	viewport.queue_free()
	return image

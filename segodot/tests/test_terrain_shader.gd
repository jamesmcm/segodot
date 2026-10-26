extends SceneTree
## Render real GPU pixels from synthetic source PNGs. Run under Xvfb, not the dummy renderer.
const World = preload("res://scripts/world_snapshot.gd")
const Renderer = preload("res://scripts/terrain_renderer.gd")
var errors := 0
var source: Image


func check(condition: bool, message: String) -> void:
	if not condition:
		push_error(message)
		errors += 1


func near(actual: Color, expected: Color, message: String) -> void:
	check(
		(
			Vector3(actual.r, actual.g, actual.b).distance_to(
				Vector3(expected.r, expected.g, expected.b)
			)
			< 0.025
		),
		message + " actual=" + str(actual) + " expected=" + str(expected)
	)


func rendered() -> Image:
	for i in range(3):
		await process_frame
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


func _initialize() -> void:
	call_deferred("run")


func run() -> void:
	root.content_scale_size = Vector2i.ZERO
	root.size = Vector2i(500, 350)
	var directory := "user://shader-test-" + str(Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(directory)
	source = Image.create(848, 768, false, Image.FORMAT_RGBA8)
	for y in range(768):
		for x in range(848):
			source.set_pixel(x, y, Color(0.2 + x / 1600.0, 0.2 + y / 1600.0, 0.4))
	check(source.save_png(directory.path_join("MixedCase.png")) == OK, "Synthetic texture saves")
	var other := Image.create(848, 768, false, Image.FORMAT_RGBA8)
	other.fill(Color(0.1, 0.6, 0.9))
	other.save_png(directory.path_join("Other.png"))
	var world := World.new()
	var fixture: Dictionary = JSON.parse_string(
		FileAccess.get_file_as_string("res://../protocol/examples/snapshot.json")
	)
	check(world.load_snapshot(fixture).is_empty(), "Fixture loads")
	var renderer := Renderer.new()
	root.add_child(renderer)
	var manifest := {
		"terrains":
		[
			{"index": 0, "texture": "mixedcase.PNG", "use_texture": true},
			{"index": 1, "texture": "Other.png", "use_texture": true}
		],
		"effects": []
	}
	check(
		renderer.configure(manifest, directory).is_empty(), "Case-insensitive source assets upload"
	)
	check(renderer._resolve("../outside.png").is_empty(), "Asset paths cannot traverse to parent")
	check(renderer._resolve("/outside.png").is_empty(), "Absolute asset paths are rejected")
	renderer.set_world(world, func(_hex): return Color.MAGENTA)
	renderer.camera(Vector2(100, 100), 1.0, Vector2(500, 350))
	var pixels: Image = await rendered()
	near(
		pixels.get_pixel(100, 100),
		source.get_pixel(42, 48),
		"GPU samples original world-space texture"
	)
	near(
		pixels.get_pixel(206, 148),
		source.get_pixel(148, 96),
		"Odd-column staggering samples correct cell"
	)
	near(
		pixels.get_pixel(312, 100),
		Color(0.1, 0.6, 0.9) * Color(0.6, 0.6, 0.6, 1),
		"Remembered terrain is darkened once"
	)
	near(
		pixels.get_pixel(206, 244),
		Color(0.047, 0.075, 0.11),
		"Unknown cell never samples source terrain"
	)
	# The same world point keeps its texture when the camera pans and zooms.
	renderer.camera(Vector2(60, 60), 1.5, Vector2(500, 350))
	pixels = await rendered()
	near(
		pixels.get_pixel(219, 132),
		source.get_pixel(148, 96),
		"Zoom and pan preserve world texture alignment"
	)
	fixture.map.wrap_x = true
	check(world.load_snapshot(fixture).is_empty(), "Wrapped shader fixture loads")
	renderer.set_world(world, func(_hex): return Color.MAGENTA)
	# This width is deliberately not a multiple of the eight-column source period.
	# Sample both sides of column zero at the seam, including its left-hand half.
	for copy in [-2, -1, 0, 1, 2]:
		renderer.camera(Vector2(100 - copy * 318, 100), 1.0, Vector2(500, 350))
		pixels = await rendered()
		near(
			pixels.get_pixel(100, 100),
			source.get_pixel(42, 48),
			"Wrapped copies retain canonical terrain texture"
		)
		near(
			pixels.get_pixel(95, 124),
			source.get_pixel(37, 72),
			"Seam bisecting column zero retains source alignment"
		)
	# The real planet is 110 columns wide. Floating-point modulo can round its
	# last unwrapped column back to 110 instead of zero on a hardware GPU.
	var planet := fixture.duplicate(true)
	planet.map.width = 110
	planet.hexes = []
	for y in range(2):
		for x in range(110):
			planet.hexes.append(
				{"x": x, "y": y, "terrain": 0, "regime": 0, "visibility": "visible"}
			)
	var wide_world := World.new()
	check(wide_world.load_snapshot(planet).is_empty(), "110-column GPU seam fixture loads")
	renderer.set_world(wide_world, func(_hex): return Color.MAGENTA)
	for copy in [-1, 0, 1]:
		renderer.camera(Vector2(100 - copy * 11660, 100), 1.0, Vector2(500, 350))
		pixels = await rendered()
		for delta in [-50, -40, -20, -5, 5, 20, 40]:
			near(
				pixels.get_pixel(100 + delta, 124),
				source.get_pixel(posmod(42 + delta, 848), 72),
				"110-column terrain renders both halves of column zero"
			)
	renderer.set_world(world, func(_hex): return Color.MAGENTA)
	renderer.camera(Vector2(100, 100), 1.0, Vector2(500, 350))
	renderer.shader_material.set_shader_parameter("overview_grid", Vector4(48, 48, 100, 100))
	pixels = await rendered()
	near(
		pixels.get_pixel(124, 100),
		source.get_pixel(42, 48),
		"Original overview grid uses canonical source terrain"
	)
	near(
		pixels.get_pixel(172, 124),
		source.get_pixel(148, 96),
		"Overview retains original odd-column staggering"
	)
	renderer.shader_material.set_shader_parameter("overview_grid", Vector4.ZERO)
	var shared := Renderer.new()
	root.add_child(shared)
	check(
		shared.configure(manifest, directory).is_empty(),
		"A second view reuses shared source textures"
	)
	check(
		not renderer.configure({"terrains": []}, directory).is_empty(),
		"Missing sources report failure"
	)
	check(
		not renderer.active and not renderer.visible,
		"Failed reconfiguration cannot display stale terrain"
	)
	check(
		shared.layers.has(0) and shared.layers.has(1),
		"Reconfiguring one view must not invalidate another view's shared layer mapping"
	)
	shared.free()
	renderer.free()
	# Alpha sheets often contain black RGB. The transition shader must use their alpha
	# without multiplying that black into the terrain texture (canvas COLOR includes TEXTURE).
	var backdrop := ColorRect.new()
	backdrop.size = Vector2(500, 350)
	backdrop.color = Color(0.1, 0.2, 0.3)
	root.add_child(backdrop)
	var mask := Image.create(128, 96, false, Image.FORMAT_RGBA8)
	mask.fill(Color(0, 0, 0, 0.5))
	var patches := preload("res://scripts/terrain_patches.gd").new()
	patches.texture = ImageTexture.create_from_image(mask)
	patches.patches = [
		{
			"destination": Rect2(50, 60, 128, 96),
			"source": Rect2(0, 0, 128, 96),
			"shade": Color.WHITE
		}
	]
	var shader := ShaderMaterial.new()
	shader.shader = preload("res://shaders/terrain_transition.gdshader")
	source.generate_mipmaps()
	shader.set_shader_parameter("terrain_texture", ImageTexture.create_from_image(source))
	patches.material = shader
	root.add_child(patches)
	pixels = await rendered()
	near(
		pixels.get_pixel(80, 80),
		source.get_pixel(122, 128).lerp(backdrop.color, 0.5),
		"Terrain transitions use mask alpha and world-space source colour"
	)
	patches.position = Vector2(20, 10)
	patches.scale = Vector2.ONE * 1.5
	pixels = await rendered()
	near(
		pixels.get_pixel(140, 130),
		source.get_pixel(122, 128).lerp(backdrop.color, 0.5),
		"Transition source texture stays attached while panning/zooming"
	)
	# A transition rectangle can cross the seam from the last column into column zero.
	# The receiving half must use column zero's texture phase, even on a 110-column map.
	shader.set_shader_parameter("wrap_period", 11660.0)
	patches.patches = [
		{
			"destination": Rect2(11660 - 64, -48, 128, 96),
			"source": Rect2(0, 0, 128, 96),
			"shade": Color.WHITE
		}
	]
	patches.position = Vector2(100 - 11660, 100)
	patches.scale = Vector2.ONE
	patches.queue_redraw()
	pixels = await rendered()
	near(
		pixels.get_pixel(95, 124),
		source.get_pixel(37, 72).lerp(backdrop.color, 0.5),
		"Left half of a seam transition uses the receiving hex phase"
	)
	near(
		pixels.get_pixel(105, 124),
		source.get_pixel(47, 72).lerp(backdrop.color, 0.5),
		"Right half of a seam transition uses the same texture phase"
	)
	# The neighbouring last-column rectangle reaches into column zero. Its mask
	# must be clipped to its own hex even if the sheet contains alpha outside it.
	patches.patches = [
		{
			"destination": Rect2(11660 - 106 - 64, 0, 128, 96),
			"source": Rect2(0, 0, 128, 96),
			"shade": Color.WHITE
		}
	]
	patches.queue_redraw()
	pixels = await rendered()
	near(
		pixels.get_pixel(48, 124),
		backdrop.color,
		"Last-column transitions cannot spill onto column zero's left half"
	)
	patches.free()
	backdrop.free()
	# Exercise the complete retained map: source transitions must repeat with terrain,
	# not stop at the first world period.
	mask.save_png(directory.path_join("Mask.png"))
	var map := preload("res://scripts/hex_map.gd").new()
	root.add_child(map)
	map.size = Vector2(500, 350)
	map.layers = {"grid": false, "labels": false, "units": false}
	manifest.terrains[0].merge({"border_type": 0, "z": 0})
	manifest.terrains[1].merge(
		{
			"border_type": 1,
			"z": 1,
			"use_border": true,
			"use_sheet": true,
			"border_sheet": "Mask.png"
		}
	)
	manifest["sheet_cells"] = []
	for i in range(64):
		manifest.sheet_cells.append([0, 0])
	fixture.hexes[2].visibility = "visible"
	world = World.new()
	world.load_snapshot(fixture)
	map.set_world(world)
	check(
		map.accept_manifest(manifest, directory).is_empty(),
		"Wrapped map uploads source transitions"
	)
	map.zoom = 1.0
	map.pan = Vector2(60, 100)
	map._update_camera()
	pixels = await rendered()
	near(
		pixels.get_pixel(70, 80),
		Color(0.1, 0.6, 0.9).lerp(source.get_pixel(52, 28), 0.5),
		"Canonical map contains the neighboring terrain transition"
	)
	near(
		pixels.get_pixel(388, 80),
		pixels.get_pixel(70, 80),
		"Wrapped terrain and transitions match the canonical tile"
	)
	var builds: int = map.overlay_builds
	map.pan.x += map.map_period * 20
	map._update_camera()
	pixels = await rendered()
	near(
		pixels.get_pixel(388, 80),
		pixels.get_pixel(70, 80),
		"Repeated world crossings retain seam copies"
	)
	check(map.overlay_builds == builds, "Circling the world does not rebuild overlays")
	map.zoom = 0.25
	map.pan = Vector2(30, 100)
	map._update_camera()
	pixels = await rendered()
	check(map.rendered_offsets.size() >= 7, "Far zoom expands retained copies to fill the viewport")
	near(
		pixels.get_pixel(431, 90),
		pixels.get_pixel(193, 90),
		"Terrain transitions remain present beyond the original three copies"
	)
	# Moving a selected unit changes the operational range across many hexes. Only
	# the tint pass should redraw; terrain, roads and labels remain retained.
	map.zoom = 1.0
	map.pan = Vector2(60, 100)
	map._update_camera()
	pixels = await rendered()
	var untinted := pixels.get_pixel(35, 95)
	map.layers["logistics_range"] = true
	var range_fixture: Dictionary = fixture.duplicate(true)
	range_fixture.hexes[0]["operational_logistics"] = 25
	var range_world := World.new()
	range_world.load_snapshot(range_fixture)
	map.set_world(range_world)
	pixels = await rendered()
	near(
		pixels.get_pixel(35, 95),
		untinted.lerp(Color.GREEN, 0.1),
		"Operational range tint uses original green alpha"
	)
	var retained_commands: Dictionary = {}
	for node in map.overlay_root.get_children():
		if node.has_method("_draw_counters") and not node.counters and not node.operational:
			retained_commands[node] = node.builds
	var retained_cells: Texture2D = map.terrain_renderer.cells
	range_fixture = range_fixture.duplicate(true)
	range_fixture.hexes[0].operational_logistics = 125
	range_world = World.new()
	range_world.load_snapshot(range_fixture)
	map.set_world(range_world)
	pixels = await rendered()
	near(
		pixels.get_pixel(35, 95),
		untinted.lerp(Color.BLACK, 0.1),
		"Operational range colour updates after a move"
	)
	check(
		map.terrain_renderer.cells == retained_cells, "Range updates retain the terrain GPU cells"
	)
	for node in retained_commands:
		check(
			node.builds == retained_commands[node],
			"Range updates retain terrain, roads and label draw commands"
		)
	map.layers["logistics_range"] = false
	# Labels must never cover counter estimates, including at the small-counter LOD.
	map.wrap_render = false
	map.layers = {"grid": false, "labels": true, "units": true}
	world.hexes[Vector2i.ZERO]["small_label"] = "COUNTER"
	world.hexes[Vector2i.ZERO]["small_label_type"] = 0
	var counter_image := Image.create(80, 120, false, Image.FORMAT_RGBA8)
	counter_image.fill(Color.GOLD)
	var counter_texture := ImageTexture.create_from_image(counter_image)
	map.assets.counters[0] = {
		"texture": counter_texture, "rect": Rect2(0, 0, 80, 80), "small_rect": Rect2(0, 80, 40, 40)
	}
	map._rebuild_overlays()
	for counter_zoom in [1.0, 0.4]:
		map.zoom = counter_zoom
		map.pan = Vector2(100, 100)
		map._update_camera()
		pixels = await rendered()
		for py in range(100, 104):
			for px in range(94, 106):
				near(
					pixels.get_pixel(px, py),
					Color.GOLD,
					"Counter remains opaque above labels at zoom " + str(counter_zoom)
				)
	# Counter ordering is local to the map; windows added after the map still cover it.
	var hud_panel := ColorRect.new()
	hud_panel.position = Vector2(85, 85)
	hud_panel.size = Vector2(35, 35)
	hud_panel.color = Color.DARK_RED
	root.add_child(hud_panel)
	pixels = await rendered()
	near(
		pixels.get_pixel(100, 100),
		Color.DARK_RED,
		"HUD panels occlude counters instead of counters escaping above the UI"
	)
	hud_panel.free()
	# Transparent river types are original height/canyon metadata, not missing
	# artwork. They must not become blue fallback spokes, including in a mixed hex.
	map.layers = {"grid": false, "labels": false, "units": false}
	map.zoom = 1.0
	map.pan = Vector2(100, 100)
	map._update_camera()
	map.assets.edges["rivers"] = {4: {"transparent": true, "texture": null}}
	for hex: Dictionary in map.world.hexes.values():
		hex["rivers"] = [-1, -1, -1, -1, -1, -1]
	map._rebuild_overlays()
	var without_rivers: Image = await rendered()
	map.world.hexes[Vector2i.ZERO]["rivers"] = [4, 4, 4, 4, 4, 4]
	map._rebuild_overlays()
	pixels = await rendered()
	check(
		pixels.get_data() == without_rivers.get_data(),
		"Transparent rivers do not draw fallback spokes"
	)
	var river_image := Image.create(128, 96, false, Image.FORMAT_RGBA8)
	river_image.fill(Color.CYAN)
	map.assets.edges.rivers[0] = {
		"transparent": false, "texture": ImageTexture.create_from_image(river_image), "category": -1
	}
	map.world.hexes[Vector2i.ZERO].rivers = [0, -1, -1, -1, -1, -1]
	map._rebuild_overlays()
	var visible_river: Image = await rendered()
	near(visible_river.get_pixel(100, 80), Color.CYAN, "Visible rivers retain source artwork")
	map.world.hexes[Vector2i.ZERO].rivers = [0, 4, 4, -1, -1, -1]
	map._rebuild_overlays()
	pixels = await rendered()
	check(
		pixels.get_data() == visible_river.get_data(),
		"Transparent metadata cannot replace a neighboring visible river with fallback lines"
	)
	# Real dry-world edges use six explicit Trans.bmp sprites and are not marked
	# Transparent in the scenario. Empty source sprites must also suppress fallback.
	map.assets.edges.rivers[5] = {
		"transparent": false, "texture": null, "sprites": [null, null, null, null, null, null]
	}
	map.world.hexes[Vector2i.ZERO].rivers = [0, 5, 5, -1, -1, -1]
	map._rebuild_overlays()
	pixels = await rendered()
	check(
		pixels.get_data() == visible_river.get_data(),
		"Explicit empty river sprites never draw blue spokes or degrade adjacent river artwork"
	)
	map.world.hexes[Vector2i.ZERO].rivers = [5, 5, 5, 5, 5, 5]
	map._rebuild_overlays()
	pixels = await rendered()
	check(
		pixels.get_data() == without_rivers.get_data(),
		"A dry-world hex with only empty river sprites stays unchanged"
	)
	map.assets.edges.rivers[0] = {
		"transparent": false,
		"texture": null,
		"sprites": [ImageTexture.create_from_image(river_image), null, null, null, null, null]
	}
	map.world.hexes[Vector2i.ZERO].rivers = [0, 5, 5, -1, -1, -1]
	map._rebuild_overlays()
	pixels = await rendered()
	check(
		pixels.get_data() == visible_river.get_data(),
		"Non-sheet directional river sprites retain source pixels beside empty edges"
	)
	var snake_image := Image.create(512, 96, false, Image.FORMAT_RGBA8)
	for index in range(4):
		snake_image.fill_rect(
			Rect2i(index * 128, 0, 128, 96), [Color.RED, Color.GREEN, Color.BLUE, Color.CYAN][index]
		)
	map.assets.edges.rivers[0] = {
		"transparent": false,
		"texture": null,
		"sprites": [ImageTexture.create_from_image(snake_image), null, null, null, null, null],
		"snake_mode": true
	}
	map.world.hexes[Vector2i.ZERO].rivers = [0, -1, -1, -1, -1, -1]
	map._rebuild_overlays()
	pixels = await rendered()
	near(
		pixels.get_pixel(100, 80),
		Color.CYAN,
		"Isolated cliff edges use the original snake sprite variant"
	)
	map.world.hexes[Vector2i.ZERO].rivers = [0, 0, -1, -1, -1, 0]
	map._rebuild_overlays()
	pixels = await rendered()
	near(
		pixels.get_pixel(100, 80),
		Color.RED,
		"Connected cliff edges use the matching original snake sprite variant"
	)
	# Source image colour transforms are native, ordered, and include alpha and offsets.
	backdrop = ColorRect.new()
	backdrop.size = Vector2(500, 350)
	backdrop.color = Color(0.1, 0.2, 0.3)
	root.add_child(backdrop)
	var art := preload("res://scripts/native_art.gd").new()
	root.add_child(art)
	var matrix: Array = []
	for i in range(25):
		matrix.append(0.0)
	matrix[0] = 0.5
	matrix[6] = 0.75
	matrix[12] = 0.3
	matrix[18] = 0.5
	matrix[20] = 0.1
	matrix[24] = 1.0
	art.configure(
		[
			{
				"image_path": "MixedCase.png",
				"x": 50,
				"y": 60,
				"width": 128,
				"height": 96,
				"source_rect": [0, 0, 128, 96],
				"color_matrix": matrix
			},
			{"shape": "rect", "x": 100, "y": 80, "width": 8, "height": 8, "color": [0, 1, 0, 1]}
		],
		map.assets
	)
	pixels = await rendered()
	var raw := source.get_pixel(30, 20)
	near(
		pixels.get_pixel(80, 80),
		Color(raw.r * 0.5 + 0.1, raw.g * 0.75, raw.b * 0.3).lerp(backdrop.color, 0.5),
		"Native image shader preserves GDI colour/alpha transforms"
	)
	near(
		pixels.get_pixel(104, 84),
		Color.GREEN,
		"Artwork after a transformed image retains original paint order"
	)
	art.free()
	backdrop.free()
	map.free()
	# Primitive batches must keep opaque/translucent overlap, outlines and antialiased
	# lines pixel-identical to the original individual semantic drawing commands.
	var original_art := preload("res://scripts/native_art.gd").new()
	root.add_child(original_art)
	var primitive_rows: Array = []
	var primitive_commands: Array = []
	var palette: Array = [[0.9, 0.2, 0.1, 1.0], [0.1, 0.8, 0.3, 0.5], [0.2, 0.3, 0.9, 0.8]]
	for i in range(60):
		var kind := i % 3
		var x := 30 + i % 8 * 16
		var y := 30 + i % 7 * 14
		var width := 44 if kind != 2 else 70
		var height := 25 if kind != 2 else -15
		primitive_rows.append([kind, x, y, width, height, 2, palette.size() - 1 - i % 3])
		primitive_commands.append(
			{
				"shape": "line" if kind == 2 else "rect",
				"x": x,
				"y": y,
				"width": width,
				"height": height,
				"line_width": 2,
				"fill": kind == 0,
				"color": palette[palette.size() - 1 - i % 3]
			}
		)
	original_art.configure(primitive_commands, null)
	var original_pixels: Image = await rendered()
	original_art.configure([{"primitives": primitive_rows, "palette": palette}], null)
	pixels = await rendered()
	check(
		(
			pixels.get_region(Rect2i(0, 0, 250, 200)).get_data()
			== original_pixels.get_region(Rect2i(0, 0, 250, 200)).get_data()
		),
		"Batched strategic primitives match original GPU pixels exactly"
	)
	original_art.free()
	DirAccess.remove_absolute(directory.path_join("Mask.png"))
	DirAccess.remove_absolute(directory.path_join("MixedCase.png"))
	DirAccess.remove_absolute(directory.path_join("Other.png"))
	DirAccess.remove_absolute(directory)
	print("GPU terrain checks: ", "PASS" if errors == 0 else "FAIL (%d)" % errors)
	quit(0 if errors == 0 else 1)

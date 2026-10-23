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
	check(Vector3(actual.r, actual.g, actual.b).distance_to(Vector3(expected.r, expected.g, expected.b)) < 0.025,
		message + " actual=" + str(actual) + " expected=" + str(expected))

func rendered() -> Image:
	for i in range(3): await process_frame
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
	var fixture: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://../protocol/examples/snapshot.json"))
	check(world.load_snapshot(fixture).is_empty(), "Fixture loads")
	var renderer := Renderer.new()
	root.add_child(renderer)
	var manifest := {"terrains": [
		{"index": 0, "texture": "mixedcase.PNG", "use_texture": true},
		{"index": 1, "texture": "Other.png", "use_texture": true}], "effects": []}
	check(renderer.configure(manifest, directory).is_empty(), "Case-insensitive source assets upload")
	check(renderer._resolve("../outside.png").is_empty(), "Asset paths cannot traverse to parent")
	check(renderer._resolve("/outside.png").is_empty(), "Absolute asset paths are rejected")
	renderer.set_world(world, func(_hex): return Color.MAGENTA)
	renderer.camera(Vector2(100, 100), 1.0, Vector2(500, 350))
	var pixels: Image = await rendered()
	near(pixels.get_pixel(100, 100), source.get_pixel(42, 48), "GPU samples original world-space texture")
	near(pixels.get_pixel(206, 148), source.get_pixel(148, 96), "Odd-column staggering samples correct cell")
	near(pixels.get_pixel(312, 100), Color(0.1, 0.6, 0.9) * Color(0.6, 0.6, 0.6, 1), "Remembered terrain is darkened once")
	near(pixels.get_pixel(206, 244), Color(0.047, 0.075, 0.11), "Unknown cell never samples source terrain")
	# The same world point keeps its texture when the camera pans and zooms.
	renderer.camera(Vector2(60, 60), 1.5, Vector2(500, 350))
	pixels = await rendered()
	near(pixels.get_pixel(219, 132), source.get_pixel(148, 96), "Zoom and pan preserve world texture alignment")
	fixture.map.wrap_x = true
	check(world.load_snapshot(fixture).is_empty(), "Wrapped shader fixture loads")
	renderer.set_world(world, func(_hex): return Color.MAGENTA)
	# This width is deliberately not a multiple of the eight-column source period.
	# Sample both sides of column zero at the seam, including its left-hand half.
	for copy in [-2, -1, 0, 1, 2]:
		renderer.camera(Vector2(100 - copy * 318, 100), 1.0, Vector2(500, 350))
		pixels = await rendered()
		near(pixels.get_pixel(100, 100), source.get_pixel(42, 48), "Wrapped copies retain canonical terrain texture")
		near(pixels.get_pixel(95, 124), source.get_pixel(37, 72), "Seam bisecting column zero retains source alignment")
	renderer.shader_material.set_shader_parameter("overview_grid", Vector4(48, 48, 100, 100))
	pixels = await rendered()
	near(pixels.get_pixel(124, 100), source.get_pixel(42, 48), "Original overview grid uses canonical source terrain")
	near(pixels.get_pixel(172, 124), source.get_pixel(148, 96), "Overview retains original odd-column staggering")
	renderer.shader_material.set_shader_parameter("overview_grid", Vector4.ZERO)
	var shared := Renderer.new()
	root.add_child(shared)
	check(shared.configure(manifest, directory).is_empty(), "A second view reuses shared source textures")
	check(not renderer.configure({"terrains": []}, directory).is_empty(), "Missing sources report failure")
	check(not renderer.active and not renderer.visible, "Failed reconfiguration cannot display stale terrain")
	check(shared.layers.has(0) and shared.layers.has(1), "Reconfiguring one view must not invalidate another view's shared layer mapping")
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
	patches.patches = [{"destination": Rect2(50, 60, 128, 96), "source": Rect2(0, 0, 128, 96), "shade": Color.WHITE}]
	var shader := ShaderMaterial.new()
	shader.shader = preload("res://shaders/terrain_transition.gdshader")
	source.generate_mipmaps()
	shader.set_shader_parameter("terrain_texture", ImageTexture.create_from_image(source))
	patches.material = shader
	root.add_child(patches)
	pixels = await rendered()
	near(pixels.get_pixel(80, 80), source.get_pixel(122, 128).lerp(backdrop.color, 0.5), "Terrain transitions use mask alpha and world-space source colour")
	patches.position = Vector2(20, 10)
	patches.scale = Vector2.ONE * 1.5
	pixels = await rendered()
	near(pixels.get_pixel(140, 130), source.get_pixel(122, 128).lerp(backdrop.color, 0.5), "Transition source texture stays attached while panning/zooming")
	patches.free()
	backdrop.free()
	# Exercise the complete retained map: source transitions must repeat with terrain,
	# not stop at the first world period.
	mask.save_png(directory.path_join("Mask.png"))
	var map := preload("res://scripts/hex_map.gd").new()
	root.add_child(map)
	map.size = Vector2(500, 350)
	map.layers = {"grid":false,"labels":false,"units":false}
	manifest.terrains[0].merge({"border_type":0,"z":0})
	manifest.terrains[1].merge({"border_type":1,"z":1,"use_border":true,"use_sheet":true,"border_sheet":"Mask.png"})
	manifest["sheet_cells"] = []
	for i in range(64): manifest.sheet_cells.append([0,0])
	fixture.hexes[2].visibility = "visible"
	world = World.new()
	world.load_snapshot(fixture)
	map.set_world(world)
	check(map.accept_manifest(manifest, directory).is_empty(), "Wrapped map uploads source transitions")
	map.zoom = 1.0
	map.pan = Vector2(60,100)
	map._update_camera()
	pixels = await rendered()
	near(pixels.get_pixel(70,80), Color(0.1,0.6,0.9).lerp(source.get_pixel(52,28),0.5), "Canonical map contains the neighboring terrain transition")
	near(pixels.get_pixel(388,80), pixels.get_pixel(70,80), "Wrapped terrain and transitions match the canonical tile")
	var builds: int = map.overlay_builds
	map.pan.x += map.map_period * 20
	map._update_camera()
	pixels = await rendered()
	near(pixels.get_pixel(388,80), pixels.get_pixel(70,80), "Repeated world crossings retain seam copies")
	check(map.overlay_builds == builds, "Circling the world does not rebuild overlays")
	map.zoom = 0.25
	map.pan = Vector2(30,100)
	map._update_camera()
	pixels = await rendered()
	check(map.rendered_offsets.size() >= 7, "Far zoom expands retained copies to fill the viewport")
	near(pixels.get_pixel(431,90), pixels.get_pixel(193,90), "Terrain transitions remain present beyond the original three copies")
	# Source image colour transforms are native, ordered, and include alpha and offsets.
	backdrop = ColorRect.new()
	backdrop.size = Vector2(500,350)
	backdrop.color = Color(0.1,0.2,0.3)
	root.add_child(backdrop)
	var art := preload("res://scripts/native_art.gd").new()
	root.add_child(art)
	var matrix: Array = []
	for i in range(25): matrix.append(0.0)
	matrix[0] = 0.5; matrix[6] = 0.75; matrix[12] = 0.3; matrix[18] = 0.5; matrix[20] = 0.1; matrix[24] = 1.0
	art.configure([
		{"image_path":"MixedCase.png","x":50,"y":60,"width":128,"height":96,"source_rect":[0,0,128,96],"color_matrix":matrix},
		{"shape":"rect","x":100,"y":80,"width":8,"height":8,"color":[0,1,0,1]}], map.assets)
	pixels = await rendered()
	var raw := source.get_pixel(30,20)
	near(pixels.get_pixel(80,80), Color(raw.r * 0.5 + 0.1,raw.g * 0.75,raw.b * 0.3).lerp(backdrop.color,0.5), "Native image shader preserves GDI colour/alpha transforms")
	near(pixels.get_pixel(104,84), Color.GREEN, "Artwork after a transformed image retains original paint order")
	art.free()
	backdrop.free()
	map.free()
	DirAccess.remove_absolute(directory.path_join("Mask.png"))
	DirAccess.remove_absolute(directory.path_join("MixedCase.png"))
	DirAccess.remove_absolute(directory.path_join("Other.png"))
	DirAccess.remove_absolute(directory)
	print("GPU terrain checks: ", "PASS" if errors == 0 else "FAIL (%d)" % errors)
	quit(0 if errors == 0 else 1)

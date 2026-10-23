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
	DirAccess.remove_absolute(directory.path_join("MixedCase.png"))
	DirAccess.remove_absolute(directory.path_join("Other.png"))
	DirAccess.remove_absolute(directory)
	print("GPU terrain checks: ", "PASS" if errors == 0 else "FAIL (%d)" % errors)
	quit(0 if errors == 0 else 1)

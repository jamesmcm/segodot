extends SceneTree


func _initialize():
	var path := "user://settings-roundtrip-test-" + str(Time.get_ticks_usec()) + ".toml"
	var file := FileAccess.open(path, FileAccess.WRITE)
	(
		file
		. store_string(
			"# Keep this comment\n[paths]\nterrain_mod_dir = '~/mod # icons' # comment\n[future]\ndate = 2026-10-24\n[ui]\nscale = 1.25 # comment\nterrain_icons = true\n"
		)
	)
	file.close()
	var settings := preload("res://scripts/launcher_settings.gd").new()
	settings.load_file(path)
	assert(settings.get_value("paths", "terrain_mod_dir") == "~/mod # icons")
	assert(settings.get_value("ui", "scale") == 1.25)
	settings.set_value("ui", "terrain_icons", false)
	assert(settings.save_file() == OK)
	var text := FileAccess.get_file_as_string(path)
	assert(text.contains("date = 2026-10-24"))
	assert(text.contains("# Keep this comment"))
	assert(text.contains("terrain_mod_dir = '~/mod # icons'"))
	DirAccess.remove_absolute(path)
	print("TOML native roundtrip: PASS")
	quit()

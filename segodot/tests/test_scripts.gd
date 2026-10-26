extends SceneTree
## The editor can exit successfully after a script parse error. Check resources
## explicitly so a fresh checkout and CI fail when a script cannot instantiate.


func _initialize() -> void:
	call_deferred("run")


func run() -> void:
	var failures := 0
	var checked := 0
	for directory: String in ["res://scripts", "res://tests", "res://scenes"]:
		for path: String in resource_paths(directory):
			var resource := load(path)
			var valid := resource != null
			if resource is Script or resource is PackedScene:
				valid = resource.can_instantiate()
			if not valid:
				push_error("Cannot load project resource: " + path)
				failures += 1
			checked += 1
	print("Project resource checks: ", "PASS" if failures == 0 else "FAIL", " (", checked, ")")
	quit(0 if failures == 0 else 1)


func resource_paths(directory: String) -> Array[String]:
	var paths: Array[String] = []
	for name: String in DirAccess.get_files_at(directory):
		if name.get_extension() in ["gd", "tscn"]:
			paths.append(directory.path_join(name))
	for name: String in DirAccess.get_directories_at(directory):
		if not name.begins_with("."):
			paths.append_array(resource_paths(directory.path_join(name)))
	return paths

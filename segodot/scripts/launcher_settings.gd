extends RefCounted
## The launcher and frontend share a small TOML schema (paths + UI scalars).
var path := ""
var data: Dictionary = {}
var dirty: Dictionary = {}


func load_file(filename: String) -> void:
	path = filename
	data.clear()
	dirty.clear()
	if not FileAccess.file_exists(path):
		return
	var section := ""
	for raw: String in FileAccess.get_file_as_string(path).split("\n"):
		var line := _without_comment(raw).strip_edges()
		if line.is_empty() or line.begins_with("#"):
			continue
		if line.begins_with("[") and line.ends_with("]"):
			section = line.substr(1, line.length() - 2)
			if not data.has(section):
				data[section] = {}
			continue
		var equals := line.find("=")
		if equals < 1 or section.is_empty():
			continue
		var key := line.left(equals).strip_edges()
		var scalar := line.substr(equals + 1).strip_edges()
		var value: Variant
		if scalar.begins_with("'") and scalar.ends_with("'"):
			value = scalar.substr(1, scalar.length() - 2)
		else:
			var parser := JSON.new()
			if parser.parse(scalar) == OK:
				value = parser.data
		if value != null:
			data[section][key] = value


func get_value(section: String, key: String, fallback: Variant = null) -> Variant:
	return data.get(section, {}).get(key, fallback)


func set_value(section: String, key: String, value: Variant) -> void:
	if not data.has(section):
		data[section] = {}
	data[section][key] = value
	if not dirty.has(section):
		dirty[section] = {}
	dirty[section][key] = value


func _without_comment(line: String) -> String:
	var quote := ""
	var escaped := false
	for i in range(line.length()):
		var c := line[i]
		if escaped:
			escaped = false
			continue
		if c == "\\" and quote == '"':
			escaped = true
			continue
		if quote.is_empty():
			if c == "#":
				return line.left(i)
			if c in ['"', "'"]:
				quote = c
		elif c == quote:
			quote = ""
	return line


func save_file() -> Error:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	# Update only edited keys so comments, unknown TOML values and newer launcher
	# path changes survive a frontend preference write.
	var remaining := dirty.duplicate(true)
	var section := ""
	var original := (
		FileAccess.get_file_as_string(path)
		if FileAccess.file_exists(path)
		else "# SEGodot launcher and native UI settings."
	)
	for raw: String in original.split("\n"):
		var line := _without_comment(raw).strip_edges()
		if line.begins_with("[") and line.ends_with("]"):
			for key: String in remaining.get(section, {}):
				file.store_line(key + " = " + JSON.stringify(remaining[section][key]))
			remaining.erase(section)
			section = line.substr(1, line.length() - 2)
		var equals := line.find("=")
		var key := line.left(equals).strip_edges() if equals > 0 else ""
		if remaining.get(section, {}).has(key):
			file.store_line(key + " = " + JSON.stringify(remaining[section][key]))
			remaining[section].erase(key)
		else:
			file.store_line(raw)
	for key: String in remaining.get(section, {}):
		file.store_line(key + " = " + JSON.stringify(remaining[section][key]))
	remaining.erase(section)
	for extra: String in remaining:
		file.store_line("\n[" + extra + "]")
		for key: String in remaining[extra]:
			file.store_line(key + " = " + JSON.stringify(remaining[extra][key]))
	file.close()
	var result := DirAccess.rename_absolute(path + ".tmp", path)
	if result == OK:
		dirty.clear()
	return result

extends Control


## Native by default; the original bitmap interface is an explicit compatibility option.
func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var compatibility := args.has("--compatibility-ui")
	for i in range(args.size() - 1):
		if args[i] == "--connection" and FileAccess.file_exists(args[i + 1]):
			var config: Variant = JSON.parse_string(FileAccess.get_file_as_string(args[i + 1]))
			if config is Dictionary and not config.get("native_ui", true):
				compatibility = true
	var view: Control = (
		preload("res://scripts/main.gd").new()
		if compatibility
		else preload("res://scripts/native_main.gd").new()
	)
	view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(view)

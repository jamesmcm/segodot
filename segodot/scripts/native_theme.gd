@static_unload extends RefCounted
## Godot theme built from the installed game's fonts and UI palette.
## The original interface is bitmap/text art; native widgets use the same typefaces,
## dark-metal surfaces and brass trim so lists, tables and sliders do not look foreign.

const BG := Color("191510")
const BG_ALT := Color("221d17")
const SURFACE := Color("2a241c")
const BORDER := Color("7d6a3f")
const BORDER_DIM := Color("54492f")
const TEXT := Color("efe4cd")
const MUTED := Color("bfae8c")
const SELECTED := Color("544628")
const HOVER := Color("3a3225")
const ACCENT := Color("d8bd7a")

static var font_cache: Dictionary = {}


static func font_for(directory: String, bold := false, italic := false) -> Font:
	var key := directory + ":" + str(bold) + ":" + str(italic)
	if font_cache.has(key):
		return font_cache[key]
	var files: Array[String] = []
	var candidates := {
		"false:false": ["ARIALN.TTF", "arialn.ttf", "FreeSans.ttf"],
		"true:false": ["ARIALNB.TTF", "arialnb.ttf", "Archivo-SemiBold.ttf"],
		"false:true": ["ARIALNI.TTF", "arialni.ttf", "FreeSans.ttf"],
		"true:true": ["ARIALNBI.TTF", "arialnbi.ttf", "Archivo-SemiBold.ttf"],
	}
	files.assign(candidates[str(bold) + ":" + str(italic)])
	for name: String in files:
		var path := directory.path_join(name)
		if not FileAccess.file_exists(path):
			continue
		var font := FontFile.new()
		if font.load_dynamic_font(path) == OK:
			font.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
			font_cache[key] = font
			return font
	var fallback: Font = ThemeDB.fallback_font
	font_cache[key] = fallback
	return fallback


static func build(asset_dir: String) -> Theme:
	var directory := asset_dir.get_base_dir().path_join("fonts")
	var theme := Theme.new()
	theme.default_font = font_for(directory)
	theme.default_font_size = 15

	var panel := StyleBoxFlat.new()
	panel.bg_color = BG
	panel.border_color = BORDER
	panel.set_border_width_all(1)
	theme.set_stylebox("panel", "PanelContainer", panel)
	theme.set_stylebox("panel", "Panel", panel)

	var button := StyleBoxFlat.new()
	button.bg_color = BG_ALT
	button.border_color = BORDER_DIM
	button.set_border_width_all(1)
	button.content_margin_left = 6
	button.content_margin_right = 6
	button.content_margin_top = 2
	button.content_margin_bottom = 2
	theme.set_stylebox("normal", "Button", button)
	var hover := button.duplicate()
	hover.bg_color = HOVER
	hover.border_color = BORDER
	theme.set_stylebox("hover", "Button", hover)
	var pressed := button.duplicate()
	pressed.bg_color = SELECTED
	pressed.border_color = ACCENT
	theme.set_stylebox("pressed", "Button", pressed)
	var disabled := button.duplicate()
	disabled.bg_color = Color("14110d")
	disabled.border_color = Color("3b3425")
	theme.set_stylebox("disabled", "Button", disabled)
	theme.set_color("font_color", "Button", TEXT)
	theme.set_color("font_hover_color", "Button", Color.WHITE)
	theme.set_color("font_pressed_color", "Button", ACCENT)
	theme.set_color("font_disabled_color", "Button", Color("776c55"))

	for type: String in ["ItemList", "Tree"]:
		var item := StyleBoxFlat.new()
		item.bg_color = Color("120f0c")
		item.border_color = BORDER_DIM
		item.set_border_width_all(1)
		item.content_margin_left = 4
		item.content_margin_right = 4
		item.content_margin_top = 2
		item.content_margin_bottom = 2
		theme.set_stylebox("panel", type, item)
		theme.set_stylebox("focus", type, StyleBoxEmpty.new())
		theme.set_color("font_color", type, TEXT)
		theme.set_color("font_selected_color", type, Color.WHITE)
		theme.set_color("font_disabled_color", type, Color("6f6653"))
		theme.set_color("guide_color", type, Color("2f291f"))
		theme.set_constant("v_separation", type, 3)
		theme.set_font("font", type, font_for(directory))
		theme.set_font_size("font_size", type, 15)

	var selected := StyleBoxFlat.new()
	selected.bg_color = SELECTED
	theme.set_stylebox("selected", "ItemList", selected)
	theme.set_stylebox("selected_focus", "ItemList", selected)
	theme.set_stylebox("hovered", "ItemList", hover)
	theme.set_stylebox("title_button_normal", "Tree", button)
	theme.set_stylebox("title_button_hover", "Tree", hover)
	theme.set_stylebox("title_button_pressed", "Tree", pressed)
	theme.set_color("title_button_color", "Tree", TEXT)
	theme.set_color("font_color", "Label", TEXT)

	var track := StyleBoxFlat.new()
	track.bg_color = Color("120f0c")
	track.border_color = BORDER_DIM
	track.set_border_width_all(1)
	theme.set_stylebox("slider", "HSlider", track)
	theme.set_stylebox("grabber_area", "HSlider", StyleBoxFlat.new())
	var filled := StyleBoxFlat.new()
	filled.bg_color = Color("6d5a30")
	theme.set_stylebox("grabber_area_highlight", "HSlider", filled)

	var check := StyleBoxFlat.new()
	check.bg_color = BG_ALT
	check.border_color = BORDER
	check.set_border_width_all(1)
	theme.set_stylebox("normal", "CheckBox", check)
	theme.set_color("font_color", "CheckBox", TEXT)
	theme.set_color("font_pressed_color", "CheckBox", ACCENT)
	theme.set_font("font", "CheckBox", font_for(directory))
	return theme

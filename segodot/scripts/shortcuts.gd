extends RefCounted
## Declarative keyboard bindings. Input chords are user data; output actions stay
## semantic frontend commands or original Windows virtual-key commands.

const LOCAL := {
	"palette": ["Search / command palette", "Ctrl+K"],
	"units": ["Orders & formations", "Ctrl+U"],
	"logistics": ["Logistics inspector", "Ctrl+L"],
	"notifications": ["Notifications", "Ctrl+Shift+N"],
	"shortcuts": ["Shortcut reference", "Ctrl+Shift+K"],
	"centre": ["Centre selected formation", "Ctrl+Home"],
	"pause_all": ["Pause all planned orders", "Ctrl+Shift+P"],
	"history_back": ["Navigation back", "Alt+Left"],
	"history_forward": ["Navigation forward", "Alt+Right"],
	"strategic_map": ["Strategic overview", "F4"],
	"minimap": ["Minimap / planet preview", "F8"],
	"save": ["Save game", "Ctrl+S"],
	"toggle_hud": ["Toggle HUD", "Ctrl+Shift+H"],
	"screenshot": ["Capture viewport", "Ctrl+Shift+F12"],
	"map_screenshot": ["Capture whole map", "Ctrl+Alt+F12"],
}
const ALIASES := {"minimap": ["Ctrl+M"]}
const ORIGINAL_NAMES := {
	65: "Attack",
	71: "Group move",
	77: "Normal move",
	78: "Management",
	83: "Strategic move",
	86: "Vidcom",
	112: "Preferences",
}
const SPECIAL := {
	"Esc": KEY_ESCAPE,
	"Escape": KEY_ESCAPE,
	"Enter": KEY_ENTER,
	"Tab": KEY_TAB,
	"Space": KEY_SPACE,
	"Left": KEY_LEFT,
	"Right": KEY_RIGHT,
	"Up": KEY_UP,
	"Down": KEY_DOWN,
	"Home": KEY_HOME,
	"End": KEY_END,
	"PageUp": KEY_PAGEUP,
	"PageDown": KEY_PAGEDOWN,
	"Delete": KEY_DELETE,
	"Backspace": KEY_BACKSPACE,
	"Plus": KEY_PLUS,
	"Equal": KEY_EQUAL,
	"Minus": KEY_MINUS,
}


static func definitions(modern: bool, wasd: bool) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for key: String in LOCAL:
		result.append({"key": key, "label": LOCAL[key][0], "binding": LOCAL[key][1]})
	for entry: Array in [
		["left", "Left", "A"], ["right", "Right", "D"], ["up", "Up", "W"], ["down", "Down", "S"]
	]:
		result.append(
			{
				"key": "pan_" + str(entry[0]),
				"label": "Pan " + str(entry[0]),
				"binding": entry[2] if modern or wasd else entry[1]
			}
		)
	for code in range(48, 91):
		if code > 57 and code < 65:
			continue
		var binding := char(code)
		if (modern or wasd) and code in [65, 68, 83, 87]:
			binding = "Shift+" + binding
		if wasd and not modern and code == 65:
			binding = "X"
		if wasd and not modern and code == 88:
			binding = ""
		result.append(
			{
				"key": "engine_" + str(code),
				"label": str(ORIGINAL_NAMES.get(code, "Original key " + char(code))),
				"binding": binding
			}
		)
	for code in range(112, 124):
		if code in [115, 119]:
			continue
		result.append(
			{
				"key": "engine_" + str(code),
				"label": str(ORIGINAL_NAMES.get(code, "Original F%d" % (code - 111))),
				"binding": "F%d" % (code - 111)
			}
		)
	return result


static func parse(binding: String) -> Dictionary:
	if binding.strip_edges().is_empty():
		return {}
	var result := {"key": 0, "ctrl": false, "shift": false, "alt": false, "meta": false}
	for part: String in binding.split("+", false):
		part = part.strip_edges()
		match part.to_lower():
			"ctrl", "control":
				result.ctrl = true
			"shift":
				result.shift = true
			"alt":
				result.alt = true
			"meta", "super", "command":
				result.meta = true
			_:
				if result.key != 0:
					return {}
				if part.length() == 1:
					result.key = part.to_upper().unicode_at(0)
				elif SPECIAL.has(part):
					result.key = SPECIAL[part]
				elif (
					part.to_upper().begins_with("F")
					and part.substr(1).is_valid_int()
					and int(part.substr(1)) in range(1, 13)
				):
					result.key = KEY_F1 + int(part.substr(1)) - 1
				else:
					return {}
	return result if result.key != 0 else {}


static func matches(event: InputEventKey, binding: String) -> bool:
	var chord := parse(binding)
	return (
		not chord.is_empty()
		and int(chord.key) == int(event.keycode)
		and bool(chord.ctrl) == event.ctrl_pressed
		and bool(chord.shift) == event.shift_pressed
		and bool(chord.alt) == event.alt_pressed
		and bool(chord.meta) == event.meta_pressed
	)


static func resolve(event: InputEventKey, settings: RefCounted, modern: bool, wasd: bool) -> String:
	for entry: Dictionary in definitions(modern, wasd):
		for binding: String in bindings(entry, settings):
			if matches(event, binding):
				return str(entry.key)
	return ""


static func default_bindings(entry: Dictionary) -> Array:
	return [str(entry.binding)] + ALIASES.get(str(entry.key), [])


static func bindings(entry: Dictionary, settings: RefCounted) -> Array:
	var custom: Variant = settings.get_value("shortcuts", str(entry.key))
	return default_bindings(entry) if custom == null else [str(custom)]


static func is_default_binding(event: InputEventKey, modern: bool, wasd: bool) -> bool:
	for entry: Dictionary in definitions(modern, wasd):
		for binding: String in default_bindings(entry):
			if matches(event, binding):
				return true
	return false


static func text(event: InputEventKey) -> String:
	var key := ""
	if (
		event.keycode >= KEY_A and event.keycode <= KEY_Z
		or event.keycode >= KEY_0 and event.keycode <= KEY_9
	):
		key = char(event.keycode)
	elif event.keycode >= KEY_F1 and event.keycode <= KEY_F12:
		key = "F%d" % (event.keycode - KEY_F1 + 1)
	else:
		for name: String in SPECIAL:
			if SPECIAL[name] == event.keycode:
				key = name
				break
	if key.is_empty():
		return ""
	return (
		("Ctrl+" if event.ctrl_pressed else "")
		+ ("Shift+" if event.shift_pressed else "")
		+ ("Alt+" if event.alt_pressed else "")
		+ ("Meta+" if event.meta_pressed else "")
		+ key
	)

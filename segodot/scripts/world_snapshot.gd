extends RefCounted
## Read-only presentation model. Coordinates and indices remain game-native.
var data: Dictionary = {}
var hexes: Dictionary = {}
var units: Dictionary = {}
var contacts: Dictionary = {}
var terrains: Dictionary = {}
var regimes: Dictionary = {}
var width := 0
var height := 0

func _integer(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and float(value) == floorf(float(value))

func load_snapshot(value: Dictionary) -> String:
	if value.get("type") != "snapshot" or value.get("protocol") != 1:
		return "Expected a protocol 1 snapshot."
	if not _integer(value.get("round")) or not _integer(value.get("player_regime")) or int(value.player_regime) < 0:
		return "Invalid round or player regime."
	var map: Variant = value.get("map")
	if not map is Dictionary or map.get("coordinates") != "odd-q":
		return "Unsupported map coordinate system."
	for key: String in ["width", "height"]:
		if not _integer(map.get(key)):
			return "Map dimensions must be integers."
		if float(map[key]) != int(map[key]) or int(map[key]) < 1 or int(map[key]) > 512:
			return "Map dimensions must be between 1 and 512."
	if not value.get("hexes") is Array or value.hexes.size() != int(map.width) * int(map.height):
		return "Snapshot does not contain the complete hex grid."
	var next_hexes: Dictionary = {}
	for hex: Variant in value.hexes:
		if not hex is Dictionary or not _integer(hex.get("x")) or not _integer(hex.get("y")) or not _integer(hex.get("terrain")) or not _integer(hex.get("regime")):
			return "Invalid hex entry."
		var coord := Vector2i(int(hex.x), int(hex.y))
		if float(hex.x) != coord.x or float(hex.y) != coord.y or coord.x < 0 or coord.y < 0 or coord.x >= int(map.width) or coord.y >= int(map.height) or next_hexes.has(coord):
			return "Duplicate or out-of-bounds hex coordinate."
		if hex.get("visibility") not in ["visible", "remembered", "unknown"]:
			return "Invalid hex visibility."
		for key: String in ["roads", "rivers"]:
			if not hex.has(key):
				continue
			if not hex[key] is Array or hex[key].size() != 6:
				return "Invalid hex edge array."
			for edge: Variant in hex[key]:
				if not _integer(edge) or int(edge) < -1:
					return "Invalid hex edge type."
		next_hexes[coord] = hex
	for key: String in ["units", "terrains", "regimes"]:
		if not value.get(key) is Array:
			return "Snapshot is missing " + key + "."
	var next_units: Dictionary = {}
	for unit: Variant in value.units:
		if not unit is Dictionary or not unit.has_all(["index", "x", "y", "name", "regime"]):
			return "Invalid unit entry."
		for key: String in ["index", "x", "y", "regime"]:
			if not _integer(unit[key]):
				return "Invalid unit index or coordinate."
		if unit.has("move_ap_spent") and not _integer(unit.move_ap_spent):
			return "Invalid movement AP value."
		var coord := Vector2i(int(unit.x), int(unit.y))
		if not next_hexes.has(coord):
			return "Unit coordinate is outside the map."
		if not next_units.has(coord):
			next_units[coord] = []
		next_units[coord].append(unit)
	if not value.get("contacts", []) is Array: return "Invalid map contacts."
	var next_contacts: Dictionary = {}
	for contact: Variant in value.get("contacts", []):
		if not contact is Dictionary or not _integer(contact.get("x")) or not _integer(contact.get("y")) or not _integer(contact.get("regime")):
			return "Invalid map contact."
		var coord := Vector2i(int(contact.x), int(contact.y))
		if not next_hexes.has(coord): return "Contact coordinate is outside the map."
		# Prefer an identified contact so a known enemy renders its real counter.
		if not next_contacts.has(coord) or (bool(contact.get("identified", false)) and not bool(next_contacts[coord].get("identified", false))):
			next_contacts[coord] = contact
	var next_terrains: Dictionary = {}
	for terrain: Variant in value.terrains:
		if not terrain is Dictionary or not _integer(terrain.get("index")) or not terrain.get("name") is String:
			return "Invalid terrain definition."
		next_terrains[int(terrain.index)] = str(terrain.name)
	var next_regimes: Dictionary = {}
	for regime: Variant in value.regimes:
		if not regime is Dictionary or not regime.has_all(["index", "name", "color"]) or not regime.color is Array or regime.color.size() != 3:
			return "Invalid regime definition."
		if not _integer(regime.index):
			return "Invalid regime index."
		for channel: Variant in regime.color:
			if not _integer(channel) or int(channel) < 0 or int(channel) > 255:
				return "Invalid regime color."
		next_regimes[int(regime.index)] = regime
	data = value
	width = int(map.width)
	height = int(map.height)
	hexes = next_hexes
	units = next_units
	contacts = next_contacts
	terrains = next_terrains
	regimes = next_regimes
	return ""

func terrain_name(hex: Dictionary) -> String:
	return terrains.get(int(hex.get("terrain", -1)), "Unknown")

func regime_name(index: int) -> String:
	if regimes.has(index):
		return str(regimes[index].name)
	return "Unassigned" if index < 0 else "Regime %d" % index

func regime_color(index: int) -> Color:
	if not regimes.has(index):
		return Color("77818d")
	var rgb: Array = regimes[index].color
	return Color(float(rgb[0]) / 255.0, float(rgb[1]) / 255.0, float(rgb[2]) / 255.0)

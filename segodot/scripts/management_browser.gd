extends Node
## Read-only player management views. Original screens perform assignments,
## construction, research changes, design and card play.

const Plans = preload("res://scripts/planned_orders.gd")
const HelpTopics = preload("res://scripts/context_help.gd")
const BrowserScene = preload("res://scenes/ui/management_browser.tscn")
const CATEGORIES := {
	"leader": ["Leaders", "leader_browser"],
	"model": ["Models", "model_comparison"],
	"zone": ["Zones", "zone_dashboard"],
	"asset": ["Assets", "zone_dashboard"],
	"research": ["Research", "research_overview"],
	"council": ["Councils", "research_overview"],
	"card": ["Stratagems", "stratagem_browser"],
	"unit": ["Hierarchy", "formation_hierarchy"],
	"reference": ["Reference", "integrated_reference"]
}

var app: Control
var service: Control
var entries: Array[Dictionary] = []
var lookup: Dictionary = {}
var pending := false
var context := ""
var epoch := ""
var revision := ""
var category := "leader"
var selected := ""
var pinned: Dictionary = {}
var window: Window
var categories: OptionButton
var search: LineEdit
var metric: OptionButton
var sort_order: OptionButton
var rows: ItemList
var details: RichTextLabel
var links: HFlowContainer
var comparison: RichTextLabel
var state: Label


func attach(controller: Control, owner_service: Control) -> void:
	app = controller
	service = owner_service


func enabled(kind: String) -> bool:
	return CATEGORIES.has(kind) and service.options.get(CATEGORIES[kind][1], true)


func invalidate() -> void:
	if epoch == app.ui.get("context", ""):
		return
	epoch = str(app.ui.get("context", ""))
	entries.clear()
	lookup.clear()
	context = ""
	revision = ""
	selected = ""
	pinned = {}
	if is_instance_valid(window):
		window.hide()
		service.windows.erase(window.panel_id)
		window.queue_free()
	window = null


func request(force := false) -> void:
	invalidate()
	if pending or not service._ready_map():
		return
	if (
		not force
		and context == app.ui.get("context", "")
		and revision == str(app.world.data.get("graphics_revision", ""))
	):
		return
	if app.input_bridge == null or not app.input_bridge.is_authenticated:
		return
	pending = true
	service._send({"command": "get_management_catalog"})
	if is_instance_valid(state):
		state.text = "Refreshing player-owned management data…"


func accept(value: Dictionary) -> void:
	pending = false
	if not service._ready_map() or value.get("context") != app.ui.get("context"):
		return
	context = str(value.context)
	revision = str(value.get("graphics_revision", ""))
	entries.assign(value.get("entries", []))
	lookup.clear()
	for entry: Dictionary in entries:
		lookup[key(entry)] = entry
	if not pinned.is_empty() and pinned.get("kind") not in ["unit", "reference"]:
		pinned = lookup.get(key(pinned), {})
	var unavailable: Array = value.get("unavailable", [])
	if is_instance_valid(state):
		state.text = (
			(
				"Round %d · Player-owned data · Refresh after changing original management."
				% int(value.get("round", 0))
			)
			if unavailable.is_empty()
			else "Some original data tables are unavailable in this scenario."
		)
	refresh()
	service._refresh_palette()


func failed(message: String) -> void:
	pending = false
	if is_instance_valid(state):
		state.text = message


func open(kind := "leader", entity_id: Variant = null, record := true) -> void:
	if not enabled(kind) or not service._ready_map():
		return
	invalidate()
	category = kind
	selected = "%s:%d" % [kind, entity_id] if entity_id != null else ""
	if not is_instance_valid(window):
		_build()
	_sync_categories()
	if kind != "reference":
		request()
	refresh()
	service._show(window)
	search.grab_focus()
	if record and entity_id != null:
		service._remember_navigation({"entity_kind": kind, "entity_id": entity_id})


func _build() -> void:
	window = service._window("management_browser", "Management browser", BrowserScene)
	categories = window.get_node("%Category")
	categories.item_selected.connect(_category_changed)
	search = window.get_node("%Search")
	search.text_changed.connect(
		func(_text):
			selected = ""
			refresh()
	)
	metric = window.get_node("%Metric")
	metric.item_selected.connect(func(_index): refresh())
	sort_order = window.get_node("%SortOrder")
	for label: String in ["Name", "Summary", "Lowest value", "Highest value"]:
		sort_order.add_item(label)
	sort_order.item_selected.connect(func(_index): refresh())
	window.get_node("%Refresh").pressed.connect(func(): request(true))
	state = window.get_node("%Status")
	rows = window.get_node("%Rows")
	rows.item_selected.connect(_selected)
	rows.item_activated.connect(_activate)
	details = window.get_node("%Details")
	links = window.get_node("%Links")
	window.get_node("%Pin").pressed.connect(_pin)
	window.get_node("%Clear").pressed.connect(
		func():
			pinned = {}
			_detail()
	)
	comparison = window.get_node("%Comparison")
	window.get_node("%Original").pressed.connect(_original)


func _sync_categories() -> void:
	categories.clear()
	for kind: String in CATEGORIES:
		if enabled(kind):
			var index := categories.item_count
			categories.add_item(CATEGORIES[kind][0])
			categories.set_item_metadata(index, kind)
			if kind == category:
				categories.select(index)


func _category_changed(index: int) -> void:
	category = str(categories.get_item_metadata(index))
	selected = ""
	search.clear()
	refresh()


func refresh() -> void:
	if not is_instance_valid(window):
		return
	if not enabled(category):
		window.hide()
		return
	_sync_categories()
	rows.clear()
	if category == "reference":
		state.text = "General reference · Use original reports for measured causes and final rules."
	elif not pending:
		state.text = "Player-owned data · Refresh after changing original management."
	window.get_node("%Original").text = (
		"Open keyboard shortcuts"
		if category == "reference"
		else "Open original management / orders"
	)
	var source: Array[Dictionary] = hierarchy(app.world) if category == "unit" else _all_entries()
	var fields: Array[String] = []
	for entry: Dictionary in source:
		if entry.get("kind") != category:
			continue
		for field: String in entry.get("facts", {}):
			var value: Variant = entry.facts[field]
			if (value is int or value is float) and not field in fields:
				fields.append(field)
	var previous := metric.get_item_text(metric.selected) if metric.selected >= 0 else ""
	metric.clear()
	for field: String in fields:
		metric.add_item(field)
		if field == previous:
			metric.select(metric.item_count - 1)
	metric.visible = not fields.is_empty()
	var field := metric.get_item_text(metric.selected) if metric.selected >= 0 else ""
	var filtered := filter_entries(source, category, search.text, sort_order.selected, field)
	for entry: Dictionary in filtered:
		var label := str(entry.name)
		if category == "unit" and search.text.is_empty():
			label = "  ".repeat(mini(12, int(entry.get("depth", 0)))) + label
		else:
			label += " · " + str(entry.get("summary", ""))
		var index := rows.add_item(label)
		rows.set_item_metadata(index, entry)
		if key(entry) == selected:
			rows.select(index)
	if rows.item_count > 0 and selected.is_empty():
		rows.select(0)
		selected = key(rows.get_item_metadata(0))
	_detail()


func _selected(index: int) -> void:
	selected = key(rows.get_item_metadata(index))
	_remember_current()
	_detail()


func _current() -> Dictionary:
	if not is_instance_valid(rows) or rows.get_selected_items().is_empty():
		return {}
	return rows.get_item_metadata(rows.get_selected_items()[0])


func _detail() -> void:
	for child: Node in links.get_children():
		links.remove_child(child)
		child.queue_free()
	var entry := _current()
	if entry.is_empty():
		details.text = "No matching player-owned entries."
		comparison.text = ""
		return
	details.text = describe(entry)
	if entry.has("hex"):
		service._button(links, "Go to hex", func(): _activate(rows.get_selected_items()[0]))
	for link: Dictionary in entry.get("links", []):
		if link.kind in ["unit", "reference"] or lookup.has(key(link)):
			service._button(links, str(link.label), func(): _follow(link))
	comparison.text = (
		compare(pinned, entry) if not pinned.is_empty() else "Pin an entry to compare values."
	)


func _activate(index: int) -> void:
	_remember_current()
	var entry: Dictionary = rows.get_item_metadata(index)
	if entry.kind == "unit":
		service._select_formation(entry.unit)
	elif entry.has("hex") and int(entry.get("map", -1)) == int(app.world.data.map.index):
		var hex: Array = entry.hex
		service.inspect_hex(Vector2i(int(hex[0]), int(hex[1])))


func _follow(link: Dictionary) -> void:
	_remember_current()
	if link.kind != "unit":
		open(str(link.kind), int(link.id))
		return
	for unit: Dictionary in Plans.unit_index(app.world).values():
		if int(unit.index) == int(link.id):
			service._select_formation(unit)
			return


func _remember_current() -> void:
	var entry := _current()
	if not entry.is_empty():
		service._remember_navigation({"entity_kind": entry.kind, "entity_id": entry.id})


func _pin() -> void:
	pinned = _current().duplicate(true)
	_detail()


func _original() -> void:
	window.hide()
	if category == "unit":
		service.open_tracker()
	elif category == "reference":
		service.open_shortcuts()
	elif category == "card":
		app._system("espionage")
	else:
		app._key(78)


func palette_entries() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for entry: Dictionary in _all_entries():
		if enabled(str(entry.kind)):
			result.append(
				{
					"label":
					(
						"%s · %s · %s"
						% [CATEGORIES[entry.kind][0], str(entry.name), str(entry.summary)]
					),
					"entity_kind": entry.kind,
					"entity_id": entry.id
				}
			)
	return result


func _all_entries() -> Array[Dictionary]:
	var result: Array[Dictionary] = entries.duplicate()
	result.append_array(reference_entries())
	return result


static func reference_entries() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var topics: Array = HelpTopics.TOPICS.keys()
	var regex := RegEx.new()
	regex.compile("\\[url=([^\\]]+)\\]([^\\[]+)\\[/url\\]")
	for topic: String in topics:
		var body := str(HelpTopics.TOPICS[topic][1])
		var links: Array[Dictionary] = []
		for found: RegExMatch in regex.search_all(body):
			var id := topics.find(found.get_string(1))
			if id >= 0:
				links.append({"kind": "reference", "id": id, "label": found.get_string(2)})
		body = regex.sub(body, "$2", true)
		result.append(
			{
				"kind": "reference",
				"id": topics.find(topic),
				"name": str(HelpTopics.TOPICS[topic][0]),
				"summary": "General reference",
				"description": body,
				"facts": {},
				"links": links
			}
		)
	return result


static func key(entry: Dictionary) -> String:
	return "%s:%d" % [str(entry.get("kind", "")), int(entry.get("id", -1))]


static func filter_entries(
	source: Array[Dictionary], kind: String, query: String, sort_mode: int, field := ""
) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	query = query.to_lower().strip_edges()
	for entry: Dictionary in source:
		if (
			entry.get("kind") == kind
			and (query.is_empty() or query in JSON.stringify(entry).to_lower())
		):
			result.append(entry)
	if kind == "unit" and query.is_empty() and sort_mode == 0:
		return result
	result.sort_custom(
		func(a: Dictionary, b: Dictionary):
			if sort_mode == 1:
				return (
					str(a.get("summary", "")) + str(a.name)
					< str(b.get("summary", "")) + str(b.name)
				)
			if sort_mode >= 2:
				var av: Variant = (
					a.get("facts", {}).get(field) if not field.is_empty() else _primary(a)
				)
				var bv: Variant = (
					b.get("facts", {}).get(field) if not field.is_empty() else _primary(b)
				)
				if av == null or bv == null:
					if av != bv:
						return av != null
				elif av != bv:
					return av < bv if sort_mode == 2 else av > bv
			return str(a.name).naturalnocasecmp_to(str(b.name)) < 0
	)
	return result


static func _primary(entry: Dictionary) -> float:
	var facts: Dictionary = entry.get("facts", {})
	for value: Variant in facts.values():
		if value is float or value is int:
			return float(value)
	return 0.0


static func describe(entry: Dictionary) -> String:
	var lines: Array[String] = [
		str(entry.name), str(entry.get("summary", "")), str(entry.get("description", "")), ""
	]
	for label: String in entry.get("facts", {}):
		lines.append("%s: %s" % [label, _value(entry.facts[label])])
	if not entry.get("log", []).is_empty():
		lines.append("\nOriginal asset log:")
		for line: String in entry.log:
			lines.append(line)
	return "\n".join(lines)


static func _value(value: Variant) -> String:
	if value == null:
		return "unavailable"
	if value is bool:
		return "On" if value else "Off"
	if value is float and is_finite(value) and value == floorf(value):
		return str(int(value))
	return str(value)


static func compare(left: Dictionary, right: Dictionary) -> String:
	if left.get("kind") != right.get("kind"):
		return (
			"Select another %s to compare with %s."
			% [str(left.get("kind", "entry")), str(left.name)]
		)
	if key(left) == key(right):
		return "Pinned %s. Select another entry to compare values." % str(left.name)
	var text := "%s → %s\n" % [str(left.name), str(right.name)]
	var labels: Array = left.get("facts", {}).keys()
	for label: String in right.get("facts", {}):
		if not label in labels:
			labels.append(label)
	for label: String in labels:
		var a: Variant = left.get("facts", {}).get(label)
		var b: Variant = right.get("facts", {}).get(label)
		var delta := ""
		if (a is int or a is float) and (b is int or b is float):
			var difference := float(b) - float(a)
			delta = " (" + ("+" if difference > 0 else "") + _value(difference) + ")"
		text += "%s: %s → %s%s\n" % [label, _value(a), _value(b), delta]
	return text


static func hierarchy(world: RefCounted) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if world == null:
		return result
	var units := {}
	for unit: Dictionary in Plans.unit_index(world).values():
		units[int(unit.index)] = unit
	var children := {}
	var roots: Array[int] = []
	for index: int in units:
		var parent := int(units[index].get("hq", -1))
		if parent == index or not units.has(parent):
			roots.append(index)
		else:
			if not children.has(parent):
				children[parent] = []
			children[parent].append(index)
	var visited := {}
	var stack: Array = []
	roots.sort()
	for index: int in roots:
		stack.push_front([index, 0])
	# A malformed HQ cycle must neither loop forever nor hide formations.
	var remaining: Array = units.keys()
	while not stack.is_empty() or not remaining.is_empty():
		if stack.is_empty():
			stack.append([remaining.pop_front(), 0])
		var next: Array = stack.pop_front()
		var index := int(next[0])
		if visited.has(index):
			continue
		visited[index] = true
		remaining.erase(index)
		var unit: Dictionary = units[index]
		var parent := int(unit.get("hq", -1))
		var entry := {
			"kind": "unit",
			"id": index,
			"name": str(unit.name),
			"unit": unit,
			"depth": int(next[1]),
			"summary": "HQ" if unit.get("is_hq", false) else "Formation",
			"facts":
			{
				"Assigned HQ":
				str(units[parent].name) if units.has(parent) else "None / not deployed on this map",
				"HQ command power (%)": unit.get("hq_power"),
				"AP": unit.get("ap"),
				"Guard mode": unit.get("guard", false),
				"Ammunition": unit.get("ammo"),
				"Ammunition capacity": unit.get("ammo_capacity")
			},
			"links": [],
			"hex": [int(unit.x), int(unit.y)],
			"map": world.data.map.index
		}
		if units.has(parent) and parent != index:
			entry.links.append({"kind": "unit", "id": parent, "label": "Assigned HQ"})
		result.append(entry)
		for child: int in children.get(index, []):
			stack.push_front([child, int(next[1]) + 1])
	return result

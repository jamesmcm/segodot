extends Node
## Declarative help plus explicitly labelled live formation values. All windows
## share one lifecycle: delayed hover, timed lock, pin, nesting and Escape.

const HelpWindow = preload("res://scenes/ui/usability_window.tscn")
const Plans = preload("res://scripts/planned_orders.gd")
const TOPICS := {
	"hq_range":
	[
		"HQ command range",
		(
			"The movement overlay uses the original command-power predictor for the selected "
			+ "formation's assigned HQ. Green cells receive full command power; amber cells "
			+ "receive reduced power. Command range does not measure supply delivery: inspect "
			+ "[url=logistics]logistics[/url] separately."
		)
	],
	"terrain":
	[
		"Terrain and army composition",
		(
			"Movement warnings use the actual troops' base terrain attack and defense factors, "
			+ "weighted by their original power points. A warning highlights troops with a "
			+ "substantial penalty, even when other troops compensate. Configure both penalty "
			+ "severity and affected power share. These are not battle odds; cities, entrenchment, "
			+ "readiness and other combat modifiers remain separate."
		)
	],
	"guard":
	[
		"Guard and frontend Hold",
		(
			"The original game's Guard mode excludes formations from normal unit cycling; the "
			+ "original 0 key toggles it. Guard on an OHQ also affects its subordinate formations. "
			+ "Frontend Hold pauses queued orders for the chosen formation; it does not issue "
			+ "Guard. See [url=orders]Planned orders[/url]."
		)
	],
	"models":
	[
		"Model comparisons",
		(
			"Compare positive operational statistics visible in the original model comparison. "
			+ "Missing data is shown as unavailable. Discovered model types can appear before a "
			+ "design exists. Use original management for design choices, final costs and "
			+ "constraints."
		)
	],
	"assets":
	[
		"Zone assets and production",
		(
			"The zone dashboard reports current population and worker points, happiness and "
			+ "administrative strain. Asset details include the original production modifier, "
			+ "upkeep paid and asset log. Logs describe the recorded production cycle; they are "
			+ "not forecasts. Original management controls construction and budgets."
		)
	],
	"research":
	[
		"Research and councils",
		(
			"The overview lists discovered technologies and current progress. Completed entries "
			+ "have at least 100 progress in the original data. Council details show requested "
			+ "budgets and assigned/received BP, including task allocations. Use original "
			+ "management to change allocations or inspect discovery prerequisites."
		)
	],
	"cards":
	[
		"Stratagems",
		(
			"The browser searches cards currently in your hand and their original descriptions. "
			+ "PP cost is the base cost; other game rules can change the final cost. The original "
			+ "card screen validates targets, rolls and final costs when playing a card."
		)
	],
	"logistics":
	[
		"Logistics",
		(
			"Compare [url=current]Current[/url], [url=used]Used[/url] and "
			+ "[url=initial]Initial[/url] points before interpreting a shortage. "
			+ "[url=preview]Preview[/url] describes the engine's projected network."
		)
	],
	"current":
	[
		"Current points",
		(
			"Remaining transport capacity in the current logistics layer. "
			+ "Compare [url=initial]Initial[/url] and [url=used]Used[/url] points."
		)
	],
	"used":
	[
		"Used points",
		(
			"Transport capacity already consumed. "
			+ "It is capacity usage, rather than the amount of fuel in stock. See [url=supply]Supply[/url]."
		)
	],
	"initial":
	[
		"Initial points",
		(
			"The original network's starting capacity. "
			+ "Compare [url=current]remaining points[/url] and the bottleneck overlay."
		)
	],
	"preview":
	[
		"Preview points",
		(
			"The original engine's projected logistics network. "
			+ "This is not a guarantee of next-turn deliveries or construction completion."
		)
	],
	"supply":
	[
		"Formation supply",
		(
			"Requested and received figures come from the original engine. "
			+ "A shortfall alone does not identify its cause. "
			+ "Check stocks and [url=logistics]logistics[/url]."
		)
	],
	"ap":
	[
		"Action points",
		(
			"The engine validates movement and its AP cost. "
			+ "A route preview is an estimate; terrain, weather, supply and order rules can change it. "
			+ "See [url=orders]Planned orders[/url]."
		)
	],
	"readiness":
	[
		"Readiness",
		(
			"Readiness is reported by the original engine. "
			+ "Review [url=supply]supply[/url] and the original formation reports to investigate changes."
		)
	],
	"morale":
	[
		"Morale",
		(
			"Morale is reported by the original engine. "
			+ "Use the original formation reports for its specific causes and modifiers."
		)
	],
	"orders":
	[
		"Planned orders",
		(
			"The frontend asks the original movement controller to execute "
			+ "one step at a time. Pause, cancel or issue a manual movement order to interrupt. "
			+ "Waiting strategic orders retry after logistics refresh on a new turn."
		)
	],
}
var app: Control
var options: Dictionary = {}
var candidate: Dictionary = {}
var hover_topic := ""
var ui_scale := 1.0
var stack: Array[Dictionary] = []


func configure(controller: Control, settings: Dictionary) -> void:
	app = controller
	options = settings
	if not options.get("nested_tooltips", true):
		close_all()


func bind(label: RichTextLabel, unit_key := "") -> void:
	label.bbcode_enabled = true
	label.meta_hover_started.connect(
		func(meta):
			request(str(meta), str(label.get_meta("unit_key", unit_key)), label.get_window())
	)
	label.meta_hover_ended.connect(func(_meta): _hover_ended())
	label.meta_clicked.connect(
		func(meta): open_topic(str(meta), str(label.get_meta("unit_key", unit_key)), [], true)
	)


func request(topic: String, unit_key: String, source: Window, parents: Array = []) -> void:
	if not options.get("nested_tooltips", true) or not TOPICS.has(topic):
		return
	hover_topic = topic
	var point := source.get_mouse_position()
	if source != get_tree().root:
		point = point * source.content_scale_factor + Vector2(source.position)
	candidate = {
		"topic": topic,
		"unit": unit_key,
		"point": point,
		"parents": parents.duplicate(),
		"at": Time.get_ticks_msec()
	}


func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	if (
		not candidate.is_empty()
		and now - int(candidate.at) >= int(options.get("tooltip_delay_ms", 300))
	):
		var next := candidate.duplicate(true)
		candidate.clear()
		open_topic(str(next.topic), str(next.unit), next.parents, false, next.point)
		if not stack.is_empty():
			stack.back().created = int(next.at)
	var mouse := get_tree().root.get_mouse_position()
	var in_chain := not hover_topic.is_empty()
	for entry: Dictionary in stack:
		var window: Window = entry.window
		if Rect2(Vector2(window.position), Vector2(window.size)).grow(12).has_point(mouse):
			in_chain = true
		if (
			not entry.locked
			and now - int(entry.created) >= int(options.get("tooltip_lock_ms", 700))
		):
			entry.locked = true
			entry.hint.text = "Locked · follow links, pin, or press Escape to close"
	if in_chain:
		for entry: Dictionary in stack:
			entry.last_hover = now
	else:
		for index in range(stack.size() - 1, -1, -1):
			var entry: Dictionary = stack[index]
			var grace := 900 if entry.locked else 400
			if not entry.pinned and now - int(entry.last_hover) > grace:
				_close(index)


func open_topic(
	topic: String, unit_key := "", parents: Array = [], pinned := false, point := Vector2(-1, -1)
) -> void:
	if not options.get("nested_tooltips", true) or not TOPICS.has(topic):
		return
	var limit := clampi(int(options.get("tooltip_limit", 4)), 1, 12)
	if stack.size() >= limit:
		var removable := -1
		for index in range(stack.size()):
			if not stack[index].pinned:
				removable = index
				break
		if removable < 0:
			return
		_close(removable)
	var window := HelpWindow.instantiate()
	window.unfocusable = true
	window.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	window.content_scale_factor = ui_scale
	var hud: Variant = app.get("hud") if app != null else null
	if hud != null and hud.get("ui_theme") != null:
		window.theme = hud.ui_theme
	window.title = str(TOPICS[topic][0])
	window.size = Vector2i(420, 320)
	window.min_size = Vector2i(320, 220)
	add_child(window)
	var ancestry := parents.duplicate()
	ancestry.append(topic)
	var breadcrumb := Label.new()
	breadcrumb.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	breadcrumb.text = " › ".join(ancestry.map(func(key): return str(TOPICS[key][0])))
	window.content.add_child(breadcrumb)
	var body := RichTextLabel.new()
	body.fit_content = true
	body.bbcode_enabled = true
	body.text = "[b]General reference[/b]\n" + str(TOPICS[topic][1])
	body.meta_hover_started.connect(func(meta): request(str(meta), unit_key, window, ancestry))
	body.meta_hover_ended.connect(func(_meta): _hover_ended())
	body.meta_clicked.connect(func(meta): open_topic(str(meta), unit_key, ancestry, true))
	window.content.add_child(body)
	var live := Label.new()
	live.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	live.text = live_text(unit_key)
	window.content.add_child(live)
	var hint := Label.new()
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.text = (
		"Pinned · Escape closes this explanation"
		if pinned
		else "Hover to lock · click a link to pin its explanation"
	)
	window.content.add_child(hint)
	var pin := CheckButton.new()
	pin.text = "Pin this explanation"
	pin.button_pressed = pinned
	window.content.add_child(pin)
	var now := Time.get_ticks_msec()
	var entry := {
		"window": window,
		"created": now,
		"last_hover": now,
		"pinned": pinned,
		"locked": pinned,
		"hint": hint,
		"live": live,
		"unit_key": unit_key
	}
	stack.append(entry)
	pin.toggled.connect(func(value): entry.pinned = value)
	window.close_requested.connect(func(): _close_window(window))
	window.window_input.connect(
		func(event):
			if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
				close_deepest()
	)
	window.popup()
	if point.x < 0:
		point = get_tree().root.get_mouse_position()
	var available := get_tree().root.size
	var max_x := maxi(0, available.x - window.size.x - 8)
	var max_y := maxi(0, available.y - window.size.y - 40)
	var target_y := int(point.y + 20)
	if target_y > max_y:
		target_y = int(point.y) - window.size.y - 16
	window.position = Vector2i(clampi(int(point.x + 16), 8, max_x), clampi(target_y, 8, max_y))


func _measured(value: Variant) -> String:
	if value == null:
		return "?"
	if value is float and is_finite(value) and value == floorf(value):
		return str(int(value))
	return str(value)


func live_text(unit_key: String) -> String:
	if app == null or app.world == null or unit_key.is_empty():
		return ""
	var unit: Dictionary = Plans.unit_index(app.world).get(unit_key, {})
	if unit.is_empty():
		return "Live formation data is no longer available."
	return (
		(
			"Live engine data · %s\nAP: %s · Readiness: %s · Morale: %s\n"
			+ "Fuel received/requested: %s/%s · Supply: %s/%s"
		)
		% [
			unit.name,
			_measured(unit.get("ap")),
			_measured(unit.get("readiness")),
			_measured(unit.get("morale")),
			_measured(unit.get("fuel_received")),
			_measured(unit.get("fuel_requested")),
			_measured(unit.get("supply_received")),
			_measured(unit.get("supply_requested"))
		]
	)


func close_deepest() -> bool:
	candidate.clear()
	hover_topic = ""
	if stack.is_empty():
		return false
	_close(stack.size() - 1)
	return true


func close_all() -> void:
	candidate.clear()
	hover_topic = ""
	while not stack.is_empty():
		_close(stack.size() - 1)


func refresh_context() -> void:
	for entry: Dictionary in stack:
		entry.live.text = live_text(str(entry.unit_key))


func _hover_ended() -> void:
	candidate.clear()
	hover_topic = ""


func _close_window(window: Window) -> void:
	for index in range(stack.size()):
		if stack[index].window == window:
			_close(index)
			return


func _close(index: int) -> void:
	var entry: Dictionary = stack[index]
	stack.remove_at(index)
	entry.window.queue_free()

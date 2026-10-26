extends Window
## Independent native reader for immutable completed reports; stays usable while AI computes.
var epoch := ""
var latest := 0
var reports: Array = []
var list: ItemList
var details: RichTextLabel
var status: Label


func _ready() -> void:
	hide()
	title = "Battle reports"
	size = Vector2i(1000, 700)
	min_size = Vector2i(700, 420)
	close_requested.connect(hide)
	var column := VBoxContainer.new()
	column.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(column)
	status = Label.new()
	status.text = "Completed battle reports appear here as the other regimes take their turns."
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(status)
	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.split_offset = -150
	column.add_child(split)
	list = ItemList.new()
	list.custom_minimum_size.x = 320
	list.fixed_column_width = 320
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.item_selected.connect(_select)
	split.add_child(list)
	details = RichTextLabel.new()
	details.custom_minimum_size.x = 360
	details.selection_enabled = true
	details.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	details.text = (
		"Select a completed battle. Reports contain the information the "
		+ "original game recorded for your regime."
	)
	split.add_child(details)


func accept_feed(data: Dictionary) -> void:
	if epoch != str(data.get("epoch", "")):
		epoch = str(data.get("epoch", ""))
		latest = 0
		reports.clear()
		list.clear()
		details.text = (
			"Select a completed battle. Reports contain the information the "
			+ "original game recorded for your regime."
		)
	var previously_empty := reports.is_empty()
	for report: Dictionary in data.get("reports", []):
		if int(report.sequence) <= latest:
			continue
		reports.append(report)
		var summary := str(report.get("summary", "Battle")).replace("\r", " ").replace("\n", " ")
		if summary.is_empty():
			summary = (
				str(report.get("attacker_name", "Unknown"))
				+ " attacks "
				+ str(report.get("defender_name", "Unknown"))
			)
		list.add_item(
			"Round %d · (%d,%d) · %s" % [int(report.round), int(report.x), int(report.y), summary]
		)
		latest = int(report.sequence)
	while reports.size() > int(data.get("retained_limit", 256)):
		reports.pop_front()
		list.remove_item(0)
	status.text = (
		"%d completed battles · regime %d · reports remain readable during AI processing"
		% [reports.size(), int(data.get("observer", -1))]
	)
	if int(data.get("observer", -1)) < 0:
		status.text = "Waiting for the loaded human player's battle history."
	if previously_empty and not reports.is_empty():
		list.select(reports.size() - 1)
		_select(reports.size() - 1)


func _select(index: int) -> void:
	var report: Dictionary = reports[index]
	var lines: PackedStringArray = [
		"Round %d · Hex (%d,%d)" % [int(report.round), int(report.x), int(report.y)],
		str(report.summary),
		"",
		"Attacker: " + str(report.get("attacker_name", "Unknown")),
		"Defender: " + str(report.get("defender_name", "Unknown")),
		"Winner: " + str(report.get("winner_name", "Unknown")),
		"",
		"Troops at start / lost / surviving:"
	]
	for loss: Dictionary in report.get("losses", []):
		var side := "Attacker" if int(loss.attacker) == 1 else "Defender"
		var counts := (
			"%d / %d / %d" % [int(loss.start), int(loss.dead), int(loss.surviving)]
			if loss.get("known", false)
			else "? / ? / ?"
		)
		lines.append("%s · %s: %s" % [side, str(loss.name), counts])
	lines.append("\nDetailed combat-round replay is not yet available in this native view.")
	if report.get("historical", false):
		lines.append("Loaded from saved history; round is the save's round.")
	details.text = "\n".join(lines)

extends SceneTree

const Guidance = preload("res://scripts/movement_guidance.gd")
const Browser = preload("res://scripts/management_browser.gd")
const World = preload("res://scripts/world_snapshot.gd")
var failures := 0


func check(ok: bool, reason: String) -> void:
	if not ok:
		failures += 1
		push_error(reason)


func _initialize() -> void:
	check_movement_risks()
	check_item_fuel()
	var troops := [
		{"name": "Armor", "power": 30, "terrains": [{"terrain": 1, "attack": 0.5, "defense": 0.8}]},
		{
			"name": "Infantry",
			"power": 70,
			"terrains": [{"terrain": 1, "attack": 1.0, "defense": 1.2}]
		},
		{"name": "Empty", "power": 0, "terrains": [{"terrain": 1, "attack": 0.0}]}
	]
	var profile: Dictionary = Guidance.summarize(troops, 25, 25)[1]
	check(
		profile.warning and profile.affected_names == ["Armor"],
		"A severe minority is not averaged away"
	)
	check(
		is_equal_approx(profile.affected_share, 30),
		"Affected share uses engine power, not troop count"
	)
	check(is_equal_approx(profile.attack, 0.85), "Weighted base attack includes all present troops")
	check(
		not Guidance.summarize(troops, 25, 40)[1].warning,
		"Affected-share setting controls warnings"
	)
	check(not Guidance.summarize(troops, 60, 25)[1].warning, "Severity setting controls warnings")
	var missing: Dictionary = (
		Guidance
		. summarize(
			[
				{
					"name": "Unknown",
					"power": 1,
					"terrains": [{"terrain": 2, "attack": null, "defense": -1}]
				}
			],
			25,
			25
		)[2]
	)
	check(
		not missing.warning and missing.attack == null and missing.defense == null,
		"Missing factors are unavailable, never a penalty"
	)
	check(
		Guidance.percent(0.5) == "-50%" and Guidance.percent(null) == "unavailable",
		"Terrain delta labels distinguish missing data"
	)
	var entries: Array[Dictionary] = [
		{
			"kind": "model",
			"id": 1,
			"name": "Tank 10",
			"summary": "Armor",
			"facts": {"Soft attack": 30}
		},
		{
			"kind": "model",
			"id": 2,
			"name": "Tank 2",
			"summary": "Armor",
			"facts": {"Soft attack": 40}
		},
		{"kind": "leader", "id": 3, "name": "Tank Commander", "facts": {}}
	]
	var filtered := Browser.filter_entries(entries, "model", " armor ", 0)
	check(
		filtered.size() == 2 and filtered[0].id == 2,
		"Management search filters kind and naturally sorts names"
	)
	check(
		Browser.filter_entries(entries, "model", "missing", 0).is_empty(),
		"No spurious empty-search results"
	)
	var model_diff := Browser.compare(entries[0], entries[1])
	check(
		model_diff.contains("+10") and not model_diff.contains("+10.0"),
		"Model comparison shows measured integer difference cleanly"
	)
	check(
		Browser.compare(entries[0], entries[0]).contains("Select another entry"),
		"Pinning an entry prompts to choose a second entry instead of self-comparing"
	)
	check(
		Browser._value(true) == "On" and Browser._value(false) == "Off",
		"Boolean facts render as On/Off instead of raw true/false"
	)
	check(
		Browser.filter_entries(entries, "model", "", 3, "Soft attack")[0].id == 2,
		"Numeric sort uses the chosen stat"
	)
	check(
		Browser.key({"kind": "model", "id": -14}) != Browser.key({"kind": "model", "id": -32}),
		"Undesigned model types retain distinct catalog identities"
	)
	entries[1].facts["Soft attack"] = null
	check(
		Browser.compare(entries[0], entries[1]).contains("unavailable"),
		"Missing comparison data remains unavailable"
	)
	check(
		Browser.filter_entries(entries, "model", "", 2, "Soft attack")[0].id == 1,
		"Unavailable stats sort after measured values"
	)
	var world := World.new()
	var data: Dictionary = JSON.parse_string(
		FileAccess.get_file_as_string("res://../protocol/examples/snapshot.json")
	)
	data.units = [
		{
			"index": 0,
			"unit_key": "hq",
			"name": "SHQ",
			"regime": 0,
			"x": 0,
			"y": 0,
			"hq": -1,
			"is_hq": true
		},
		{
			"index": 1,
			"unit_key": "ohq",
			"name": "OHQ",
			"regime": 0,
			"x": 1,
			"y": 0,
			"hq": 0,
			"is_hq": true
		},
		{"index": 2, "unit_key": "troops", "name": "Troops", "regime": 0, "x": 1, "y": 0, "hq": 1}
	]
	check(world.load_snapshot(data).is_empty(), "Hierarchy fixture loads")
	var hierarchy := Browser.hierarchy(world)
	check(
		hierarchy.size() == 3 and hierarchy[2].depth == 2,
		"Hierarchy follows original HQ membership"
	)
	check(hierarchy[2].facts["Assigned HQ"] == "OHQ", "Hierarchy names the immediate assigned HQ")
	data.units[0].hq = 1
	world.load_snapshot(data)
	hierarchy = Browser.hierarchy(world)
	check(hierarchy.size() == 3, "Cyclic HQ references cannot hide formations or hang browsing")
	var references := Browser.reference_entries()
	check(
		(
			references.size() > 10
			and references.all(func(entry): return not str(entry.description).contains("[url="))
		),
		"Integrated reference is searchable plain text with separate links"
	)
	var hq_help := Browser.filter_entries(references, "reference", "command-power", 0)
	check(
		hq_help.size() == 1 and not hq_help[0].links.is_empty(),
		"Mechanics reference retains cross-topic links"
	)
	print("Management and movement guidance checks: ", "PASS" if failures == 0 else "FAIL")
	quit(0 if failures == 0 else 1)


func check_movement_risks() -> void:
	var values := {
		"entrenchment": {"current": 120},
		"fuel": {"available": 50, "by_ap": [0, 40], "forecast_ap": 500, "forecast_required": 200}
	}
	var result := Guidance.movement_risks(values, 50, -1, {}, true)
	check(
		result.warning and "lose 70 points" in "\n".join(result.lines),
		"Large entrenchment loss is highlighted"
	)
	check(
		not Guidance.movement_risks(values, 110, -1, {}, true).warning,
		"Small entrenchment loss stays informational"
	)
	check(
		not (
			Guidance
			. movement_risks(values, 50, -1, {"entrenchment_loss_threshold": 90}, true)
			. warning
		),
		"Entrenchment threshold controls warning"
	)
	check(
		not Guidance.movement_risks(values, null, -1, {}, true).warning,
		"Unknown destination entrenchment is not invented"
	)
	check(
		not Guidance.movement_risks(values, 0, 1, {}, false).warning,
		"Staying in place never warns about movement loss"
	)
	result = Guidance.movement_risks(values, null, 1, {}, true)
	check(
		result.warning and "Low fuel reserve" in "\n".join(result.lines),
		"A low remaining fuel margin warns before exhaustion"
	)
	values.fuel.available = 40
	result = Guidance.movement_risks(values, null, 1, {}, true)
	check(
		result.warning and "Fuel exhaustion risk" in "\n".join(result.lines),
		"Exactly exhausting fuel is a warning"
	)
	values.fuel.available = 10
	check(
		Guidance.movement_risks(values, null, 1, {}, true).warning,
		"Insufficient carried fuel is a warning"
	)
	values.fuel.available = 100
	check(
		not Guidance.movement_risks(values, null, 1, {}, true).warning,
		"Adequate fuel is informational"
	)
	check(
		Guidance.movement_risks(values, null, 500, {}, true).warning,
		"Multi-turn waypoint uses the matching original prognosis"
	)
	check(
		not Guidance.movement_risks(values, null, 300, {}, true).warning,
		"An unavailable AP forecast does not reuse another destination's cost"
	)
	check(
		not (
			Guidance
			. movement_risks(
				values, 50, 500, {"entrenchment_warnings": false, "fuel_warnings": false}, true
			)
			. warning
		),
		"Both movement-risk switches independently disable advice"
	)
	check(
		Guidance.movement_risks(values, 50, 1, {"fuel_warnings": false}, true).warning,
		"Disabling fuel advice retains entrenchment warnings"
	)


func check_item_fuel() -> void:
	var fuel := {
		"kind": "items",
		"items":
		[
			{
				"name": "Fuel",
				"available": 1,
				"by_steps": [[0, 0, 0, 0, 0], [1.2, 0, 2, 0, 2]],
				"forecast_steps": 10,
				"forecast": [12, 12, 12, 0, 20]
			}
		]
	}
	var result := Guidance.item_fuel_risks(fuel, 1, false, {})
	check(
		result.warning and "Fuel exhaustion risk" in "\n".join(result.lines),
		"Item-based movement uses real carried stock, not the legacy fuel counter"
	)
	fuel.items[0].available = 2
	check(
		Guidance.item_fuel_risks(fuel, 1, false, {}).warning,
		"Possible exhaustion from original per-SF rounding is highlighted"
	)
	fuel.items[0].available = 16
	result = Guidance.item_fuel_risks(fuel, 10, false, {})
	check(not result.warning, "Single-route rounding bounds preserve a sufficient fuel reserve")
	check(
		Guidance.item_fuel_risks(fuel, 10, true, {}).warning,
		"Queued steps account for rounding on every individual move"
	)
	check(
		not Guidance.item_fuel_risks(fuel, -1, false, {}).warning,
		"Unavailable route lengths never reuse unrelated forecasts"
	)
	check(
		not Guidance.item_fuel_risks(fuel, 500, false, {}).warning,
		"An unmatched long route is unavailable"
	)

extends RefCounted
## Public preference keys shared by the usability UI and save-independent config.

const OPTIONS := {
	"entrenchment_warnings": [true, "Warn about entrenchment lost when moving"],
	"fuel_warnings": [true, "Warn about estimated movement fuel exhaustion"],
	"integrated_reference": [true, "Search the integrated mechanics and controls reference"],
	"leader_browser": [true, "Search and compare player-owned leaders"],
	"model_comparison": [true, "Search and compare original model stats"],
	"zone_dashboard": [true, "Compare zones and inspect original asset logs"],
	"research_overview": [true, "Browse discovered research and council allocations"],
	"stratagem_browser": [true, "Search stratagems in hand"],
	"formation_hierarchy": [true, "Browse deployed HQ and formation hierarchy"],
	"hq_range_overlay": [true, "Show assigned HQ command range while moving"],
	"terrain_warnings": [true, "Highlight terrain disadvantages for the selected formation"],
	"multi_turn_movement": [false, "Multi-turn normal movement and waypoints"],
	"queued_strategic_movement":
	[false, "Queue strategic deployment until logistics are available"],
	"auto_execute_plans": [true, "Automatically continue plans on the next human turn"],
	"stop_near_enemies": [true, "Pause planned movement near visible enemy contacts"],
	"edge_scrolling": [false, "Scroll the map at screen edges"],
	"context_menus": [true, "Context-sensitive map right-click menu"],
	"shortcut_remapping": [true, "Rebindable keyboard shortcuts"],
	"modern_shortcuts": [false, "Modern shortcut preset (WASD; Shift+A / Shift+S)"],
	"command_palette": [true, "Search commands, formations, known places and management (Ctrl+K)"],
	"unit_tracker": [true, "Searchable formation and planned-order tracker"],
	"notifications": [true, "Actionable supply and order notifications"],
	"logistics_inspector": [true, "Inspect original logistics and formation supply data"],
	"nested_tooltips": [true, "Interactive, pinnable reference tooltips"],
	"navigation_history": [true, "Back/forward history for inspected hexes and formations"],
	"persistent_panels": [true, "Remember information-panel placement and size"],
	"screenshot_tools": [true, "HUD-free screenshots and map captures"],
}
const SCALARS := {
	"entrenchment_loss_threshold": 25,
	"low_fuel_reserve_threshold": 20,
	"terrain_penalty_threshold": 25,
	"terrain_warning_share": 25,
	"edge_scroll_speed": 650.0,
	"tooltip_delay_ms": 300,
	"tooltip_lock_ms": 700,
	"tooltip_limit": 4,
	"low_supply_threshold": 50,
	"low_readiness_threshold": 50,
}


static func load_options(settings: RefCounted) -> Dictionary:
	var result := {}
	for key: String in OPTIONS:
		var value: Variant = settings.get_value("usability", key, OPTIONS[key][0])
		result[key] = value if value is bool else OPTIONS[key][0]
	for key: String in SCALARS:
		var value: Variant = settings.get_value("usability", key, SCALARS[key])
		if not (value is int or value is float) or not is_finite(float(value)):
			value = SCALARS[key]
		var maximum := 5000.0 if "ms" in key or "speed" in key else 100.0
		result[key] = clampf(float(value), 0, maximum)
	result.tooltip_limit = clampi(int(result.tooltip_limit), 1, 12)
	return result

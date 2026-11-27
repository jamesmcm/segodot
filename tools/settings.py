"""Persistent, versioned launcher/frontend settings. No Wine prefix is required."""

import json
import os
from pathlib import Path
import tempfile
import tomllib

DEFAULT_PATH = Path.home() / ".segodot/settings.toml"

USABILITY_DEFAULTS = {
    "entrenchment_warnings": True,
    "fuel_warnings": True,
    "entrenchment_loss_threshold": 25,
    "low_fuel_reserve_threshold": 20,
    "integrated_reference": True,
    "leader_browser": True,
    "model_comparison": True,
    "zone_dashboard": True,
    "research_overview": True,
    "stratagem_browser": True,
    "formation_hierarchy": True,
    "hq_range_overlay": True,
    "terrain_warnings": True,
    "terrain_penalty_threshold": 25,
    "terrain_warning_share": 25,
    "multi_turn_movement": False,
    "queued_strategic_movement": False,
    "auto_execute_plans": True,
    "stop_near_enemies": True,
    "edge_scrolling": False,
    "context_menus": True,
    "shortcut_remapping": True,
    "modern_shortcuts": False,
    "command_palette": True,
    "unit_tracker": True,
    "notifications": True,
    "logistics_inspector": True,
    "nested_tooltips": True,
    "navigation_history": True,
    "persistent_panels": True,
    "screenshot_tools": True,
    "edge_scroll_speed": 650.0,
    "tooltip_delay_ms": 300,
    "tooltip_lock_ms": 700,
    "tooltip_limit": 4,
    "low_supply_threshold": 50,
    "low_readiness_threshold": 50,
}


def load(path=DEFAULT_PATH):
    path = Path(path).expanduser()
    if not path.exists():
        return {}
    with path.open("rb") as stream:
        return tomllib.load(stream)


def save(path, data):
    path = Path(path).expanduser()
    path.parent.mkdir(parents=True, exist_ok=True)
    lines = ["# SEGodot launcher and native UI settings. Paths may use ~.", ""]
    for section, values in data.items():
        if not isinstance(values, dict):
            continue
        lines.append(f"[{section}]")
        for key, value in values.items():
            if isinstance(value, bool):
                encoded = str(value).lower()
            elif isinstance(value, (int, float)):
                encoded = str(value)
            else:
                encoded = json.dumps(str(value), ensure_ascii=False)
            lines.append(f"{key} = {encoded}")
        lines.append("")
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as stream:
        temporary = stream.name
        stream.write("\n".join(lines))
    os.replace(temporary, path)


def configure(args):
    from discovery import find_game_dir

    data = load(args.config)
    paths = data.setdefault("paths", {})
    ui = data.setdefault("ui", {})
    defaults = {
        "game_dir": str(find_game_dir(getattr(args, "steam_dir", None))),
        "save_dir": str(Path.home() / ".segodot/saves"),
        "terrain_mod_dir": str(Path.home() / ".segodot/terrain"),
    }
    for key, fallback in defaults.items():
        value = getattr(args, key, None) or paths.get(key) or fallback
        value = Path(value).expanduser().resolve()
        setattr(args, key, value)
        paths[key] = str(value)
    godot = getattr(args, "godot", None)
    if godot:
        paths["godot"] = str(godot)
    ui.setdefault("scale", 1.0)
    ui.setdefault("terrain_icons", False)
    ui.setdefault("wasd_pan", False)
    usability = data.setdefault("usability", {})
    for key, value in USABILITY_DEFAULTS.items():
        usability.setdefault(key, value)
    args.config = args.config.expanduser().resolve()
    args.save_dir.mkdir(parents=True, exist_ok=True)
    save(args.config, data)

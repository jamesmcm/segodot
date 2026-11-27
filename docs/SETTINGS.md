# Settings and alternate modes

Preferences are stored in `~/.segodot/settings.toml` and are also available in
**PREFS → SEGODOT**. Path changes apply on the next launch.

```toml
[paths]
game_dir = "~/.steam/steam/steamapps/common/Shadow Empire"
save_dir = "~/.segodot/saves"
terrain_mod_dir = "~/.segodot/terrain"
# Optional explicit Godot 4.7+ binary path (also configurable via --godot or GODOT env)
# godot = "/usr/local/bin/godot"

[ui]
scale = 1.0
terrain_icons = false
wasd_pan = false

[usability]
entrenchment_warnings = true
fuel_warnings = true
entrenchment_loss_threshold = 25 # Percent of current entrenchment lost
low_fuel_reserve_threshold = 20 # Percent of currently carried fuel remaining
hq_range_overlay = true
terrain_warnings = true
terrain_penalty_threshold = 25
terrain_warning_share = 25
leader_browser = true
model_comparison = true
zone_dashboard = true
research_overview = true
stratagem_browser = true
formation_hierarchy = true
integrated_reference = true
multi_turn_movement = false
queued_strategic_movement = false
auto_execute_plans = true
stop_near_enemies = true
edge_scrolling = false
context_menus = true
shortcut_remapping = true
modern_shortcuts = false
command_palette = true
unit_tracker = true
notifications = true
logistics_inspector = true
nested_tooltips = true
navigation_history = true
persistent_panels = true
screenshot_tools = true
edge_scroll_speed = 650.0
tooltip_delay_ms = 300
tooltip_lock_ms = 700
tooltip_limit = 4
low_supply_threshold = 50
low_readiness_threshold = 50

[shortcuts]
# Optional overrides; empty strings unbind an action.
# engine_83 = "Ctrl+J"
```

**PREFS → SEGODOT** adjusts UI scale (75–200%), terrain icons, paths (with
directory pickers), map panning, guidance thresholds and usability tools. Terrain
mods use their `GraphicsAlt` files without overwriting the installation.
`--config PATH` selects an independent profile; `--game-dir`, `--save-dir`,
`--terrain-mod-dir` and `--godot` override saved paths.

## Alternate launch modes

```bash
# Original bitmap interface for comparison or unported screens.
python3 tools/launch.py --compatibility-ui

# Isolated test session. Use a separate port for concurrent sessions.
python3 tools/launch.py --runtime-dir .local/testing --port 19785 \
  --config .local/testing/settings.toml --save-dir .local/testing/saves \
  --read-only --save "/path/to/copy.se1"

# Original Windows executable under Proton, with the compatibility interface.
python3 tools/launch.py --engine proton --current-display
```

For the Proton backend, `--prefix` points to a compatdata directory containing
`pfx/`; `--proton` points to its `proton` executable. Default paths use
`~/.steam/steam/steamapps/`. Use `--private-display` for unattended rendering on
Xvfb, `--game-only` for a supervised engine without Godot, or `--prepare-only` to
stage and build.

Log paths follow `--runtime-dir`. Keep `connection.json` private: it contains the
local bridge credential.

See [INSTALL.md](INSTALL.md) for dependencies and troubleshooting, and
[FEATURES.md](FEATURES.md) for the full control reference.

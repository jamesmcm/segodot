# Changelog

## 0.1.0-alpha.1 — initial Linux preview

### Core frontend & engine host

- Linux x86-64 Godot 4.7+ frontend backed by the installed Shadow Empire
  **1.32d (Steam 1.32.4)** assembly under Mono, with no Wine or Proton window
  required.
- Native GPU terrain map, map navigation, HUD, management controls, dialogs,
  audio and battle reports with live 75–200% UI scaling and immediate reflow.
- New-game planet generation, shroud-aware previews, heraldry and story choices
  through the first turn.
- Safe save loading through private copies, isolated runtime storage, and
  owned-process cleanup.
- Original Save, Ctrl+S and autosaves share `~/.segodot/saves/` and write
  `.se1.segodot.json` companions matched to exact saved bytes (restored cleanly
  from the welcome menu too).
- Fix combat hit effects that never leave the original animation list, clear
  final hit/death frames, and replace retained animation art between frames.

### Usability, planning & management tools

- **Command palette & global search (`Ctrl+K`):** search commands (with live
  shortcut hints), formations, known places, management entities and reference
  topics.
- **Management browsers:** searchable player-owned leaders, models, zones,
  assets (with original production/upkeep logs), research, councils, stratagems
  and deployed HQ hierarchy with side-by-side comparisons and cross-links.
- **Movement guidance:** original HQ command-range overlay, troop-composition
  terrain warnings, destination entrenchment loss and carried-fuel exhaustion
  estimates, with independent switches and thresholds.
- **Planned orders (opt-in):** interruptible multi-turn normal movement waypoints
  and queued strategic deployment validated step-by-step by the original engine.
- **Tracker, notifications & help:** searchable formation tracker, advisory
  supply/order notifications, pinned logistics inspector, nested pinnable
  tooltips, navigation history, HUD-free viewport/whole-map PNG captures,
  classic/modern WASD shortcut presets and full shortcut remapping.
- Cohesive dark-metal/brass theming across Godot overlays and collapsible
  sections with folder pickers in **PREFS → SEGODOT**.

### Linux packaging & multi-distro support

- Auto-discovery of Steam installations (`~/.steam/steam`, `~/.local/share/Steam`,
  Flatpak Steam, and `libraryfolders.vdf`) for Shadow Empire, Proton's
  `Microsoft.VisualBasic.dll`, and bounded/cached `libsteam_api.so` lookup.
- Support `--godot` / `GODOT` / `godot4` and portable Mono 4.8 API assembly
  discovery across Linux distributions.
- Clearer frontend startup/exit diagnostics with `godot-live.log` tails and
  pure-Wayland environment handling.
- Desktop launcher helper (`tools/install_desktop.py` / `make install-desktop`),
  pinned Harmony bootstrap (`tools/bootstrap.py`), environment checker
  (`tools/check_environment.py`), reproducible source release packaging
  (`tools/release.py`), and contributor/installation guides.

This preview supports the documented **1.32d (Steam 1.32.4)** executable. Some
terrain blending, height shading and specialized screens still differ from the
original renderer. The compatibility interface remains available for comparison
and unported workflows.

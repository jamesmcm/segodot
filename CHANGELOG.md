# Changelog

## Unreleased

- Restore save companions through the welcome menu, honor remapped/unbound
  shortcuts, and avoid duplicate management callbacks after turn changes.
- Prepare the first public shared beta: documentation uses portable default paths,
  contains no links to internal planning notes, and source packages include only
  public documentation.
- Document the beta save-backup warning and keep-game-files-out guidance.
- Reorganize the README into a concise overview with feature screenshots; move
  installation, feature and settings details into focused docs pages.
- Ignore installed game content, saves and dependency binaries, and reject them
  from source archives.
- Warn in move info about destination entrenchment loss and estimated fuel
  exhaustion/low reserves, with independent settings and thresholds.
- Fix combat hit effects that never leave the original animation list, clear
  final hit/death frames, and replace retained animation art between frames.

- Add original HQ command-range guidance and troop-composition terrain warnings,
  with independent settings and configurable warning thresholds.
- Add searchable player management browsers, model/leader/zone comparisons,
  asset logs, council allocations, deployed HQ hierarchy and linked reference.
- Extend global search/navigation to management entities, and tracker filters to
  ammunition, HQ command power and original Guard status.

- Require Godot 4.7+; CI runs the standard 4.7.2 build.
- Original Save, Ctrl+S and autosaves share the configurable SEGodot saves folder
  and always write companions, with current queued orders and visible errors.
- Platform roadmap prioritizes Linux, then macOS.

- Optional, interruptible normal-movement plans with ordered waypoints and
  queued strategic deployment, both using the original engine controllers.
- Independent in-game/TOML switches, notify-only execution, plan tracking and
  per-player save sidecars matched to exact saved bytes.
- Context menus, edge scrolling, classic/modern shortcut presets, binding editor,
  command search, formation tracker and advisory supply/order notifications.
- Resizable information windows, navigation history, original logistics values,
  nested contextual help and HUD-free viewport/whole-map PNG captures.

## 0.1.0-alpha.1 — initial preview

- Linux Godot frontend backed by the installed Shadow Empire assembly under Mono.
- Native terrain, map navigation, HUD, management controls, dialogs, audio and reports.
- New-game generation, shroud-aware previews, heraldry and story choices through the first turn.
- Immediate menu and map reflow, retained decision values, and stable report fonts.
- Safe save loading through private copies, isolated runtime storage, and owned-process cleanup.
- Editable frontend, preview and progress scenes; consistent GDScript formatting.
- Pinned dependency setup, environment checks, source release packaging and contributor documentation.

This preview supports the documented 1.32d executable. Some terrain blending,
height shading and specialized screens still differ from the original renderer.
The compatibility interface remains available for comparison and unported workflows.

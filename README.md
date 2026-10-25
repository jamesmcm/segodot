# Shadow Empire Linux frontend

Godot frontend for the original Shadow Empire simulation. The default backend loads the game's assembly directly under Linux Mono, without launching the original executable, Wine, a game window, or an engine X server. Godot and the Mono host remain separate processes because they use different runtimes.

The default interface draws the original screen layout in Godot: resource bar, left and right sidebars, unit/order strip, dialogs, management screens and the main map. Panels keep their original coordinates, source textures, installed fonts and hit regions; the Godot map replaces the GDI map. Camera navigation, hover path previews and music playback stay in the frontend. Original controllers validate orders and run the simulation through semantic actions. Ordinary map/UI presentation uses Godot; unit counters share a cached atlas composed by the original renderer, and cinematic screens retain an explicit composed-frame fallback. `--compatibility-ui` explicitly restores the original bitmap interface.

This is a substantial rendering migration, with remaining compatibility work: the assembly still allocates bitmap-backed layout objects, measures fonts with System.Drawing, and initializes its original asset caches. libgdiplus remains required. Advanced historical combat replay, every specialized widget and exact visual parity have not been fully ported. See [NON_HYBRID.md](NON_HYBRID.md) and [TO_FIX_2026-10-23.md](TO_FIX_2026-10-23.md).

## Run

Requirements: Linux, Godot 4.3+ (tested with 4.7.2), Python 3.11+, Mono `mcs` with .NET Framework 4.8 reference assemblies, libgdiplus/fontconfig, an installed Steam copy of Shadow Empire, Harmony in `seharmony/`, and an implementation of Microsoft.VisualBasic.dll. The host discovers the VB runtime from installed Proton Wine-Mono files; it does not run Proton. Optional matching Windows fonts are read from an existing prefix. Xvfb and a working Proton prefix are needed for the original-game comparison backend.

Steam DLC detection uses a user-installed native `libsteam_api.so`, discovered from installed native Steam games or supplied with `--steam-api PATH`. It queries actual ownership; if Steam is not running or initialization is unavailable, the base game still launches with DLC disabled. Start Steam before launching to enable owned DLC; DLC-dependent saves retain the original ownership checks. No Steam library or proprietary game files are distributed here.

```bash
python tools/launch.py --save "/path/to/save.se1"
```

Godot opens on your current desktop; the library host runs with DISPLAY and WAYLAND_DISPLAY unset. The save is copied and loaded automatically. Without `--save`, use the native **Load…** toolbar button or the translated main menu. You do not need to interact with a separate Windows game window.

You can also start the Godot project directly:

```bash
godot --path segodot
```

It connects to an existing session or starts its own background engine. Closing Godot stops an engine it started; a reused session remains owned by its original launcher. Launching from the Godot editor works the same way. The project uses GDScript; the injected bridge uses C#. Godot .NET is not required.

The first start stages the installation in ignored `.local/` storage. Library mode does not stage a Proton prefix; `--engine proton` also stages a prefix. Subsequent starts reuse the copies. Steam updates do **not** automatically update the staged game. The bridge is gated to the inspected 1.32d executable, assembly `1.0.9669.24910`, with an exact SHA-256 check.

```bash
# Original-game oracle: explicit Proton backend on the current X session.
python tools/launch.py --engine proton --current-display --save "/path/to/save.se1"

# Automated/vision testing: Godot on a private X display; library host needs none.
python tools/launch.py --private-display --save "/path/to/save.se1"

# Independent test runtime and port; gameplay input disabled.
python tools/launch.py --private-display --runtime-dir .local/testing --port 19785 \
  --read-only --save "/path/to/save.se1"

# Explicit original bitmap interface for comparison and unported workflows.
python tools/launch.py --compatibility-ui --save "/path/to/save.se1"
```

Defaults use `~/.steam/steam/steamapps/common/Shadow Empire` and `steamapps/compatdata/1154840`. Override with `--game-dir`, `--prefix` (compatdata containing `pfx/`), `--proton`, `--steam-dir`, or `--port`. `SHADOW_EMPIRE_DIR` also overrides the source installation. `--prepare-only` stages/builds without running apps; `--game-only` starts just the supervised engine and bridge. For a different runtime in Godot, pass `-- --connection /absolute/path/to/connection.json`.


Launcher and native UI preferences are saved as TOML in `~/.segodot/settings.toml`. Use `--config PATH` for an isolated profile. `--game-dir`, `--save-dir`, and `--terrain-mod-dir` override and persist the corresponding paths. A Proton prefix is optional for the native host; it can supply matching fonts, and is required only for the original-game oracle.

```toml
[paths]
game_dir = "~/.steam/steam/steamapps/common/Shadow Empire"
save_dir = "~/.segodot/saves"
terrain_mod_dir = "~/dastacticterrain"

[ui]
scale = 1.0
terrain_icons = false
wasd_pan = false
```

**PREFS → SEGODOT** contains UI scale (75–200%, fitted to the window), the DasTactic terrain toggle, paths, and **Quit to desktop**. The pane scrolls vertically within the original preferences window. Terrain changes apply immediately using the mod's `GraphicsAlt` files; no installed assets are overwritten. Path changes apply on the next launch. UI scale reflows the menu and idle map layout, preserving open decisions and their edited values. Main-map zoom stops at one world width.

Composite decision pages use a Godot scroll viewport, original slider artwork, and individual original button/flag handlers. Zone Orders is checked through governor request, next-turn receipt, native pointer input and original confirmation. Operational-logistics colouring combines with regime colouring; zone borders and special settlement/location sprites come from original map metadata.

The new-game setup screen keeps the map hidden behind the setup panel. Its bottom **RANDOM**
tab closes the panel to show the read-only map page; the top **RANDOM** tab reopens setup.
**Preview map…** (or **MINI / F8**) opens a separate preview. Both views respect the original
shroud setting: before turn one, an unrevealed planet displays **Shrouded Map**. Revealed-map
settings allow the terrain preview; fog of war continues to govern unit visibility.
**Complete after Colonization** shows the early terrain stages and hides the map after colonization,
as in the original. Visible previews include stage statistics and map scenery. Generation and
initial-turn preparation display the original progress messages while input is blocked.
On cinematic/fallback pages, native
document windows (story text, A/B/C choices, customisation) render above the composed scene, and
a `Continue` control is drawn when the original fallback cannot rasterize it. Regime/leader names,
flag colours and symbols use the original controllers plus a native Godot colour picker, so the
customisation page updates its banner and unit colours immediately.

## Controls and fidelity

The main map uses continuous Godot camera movement: **arrows** pan, **wheel or + / −** zoom, and **middle/right drag** pans. The map wraps horizontally at the world seam; terrain, transitions, picking and retained overlays use the same wrapped coordinates. A short right-click invokes the original right-click order mode. Left-click selects a hex or supplies the current order's target. Formation selection, **M** movement and **A** attack use original handlers and their validation/AP costs. The SEGODOT preferences tab has a **WASD map panning** toggle; when enabled W/A/S/D pan and Attack moves to **X**. Other original keys, modifiers, function keys and text prompts are forwarded to the original controllers.

- **Esc** returns to the map/cancels an order; **N** opens management and **V** opens Vidcom. The toolbar exposes loading, saving, management, stratagems, preferences, reports and ending the turn. Native buttons, lists, tables, sliders and checkboxes invoke immutable control IDs validated against the current screen.
- **F4** opens the nation-coloured strategic map, with borders and visible city/settlement labels. Its Nations toggle switches to terrain emphasis. Drag its header or resize grip; wheel zooms and middle/right drag pans. Clicking centers the main camera. Use **S.MAP** or the floating overview’s **Filters…** button for the original Regimes, Zones and Stats controls, rendered natively with their original selection and thematic overlays.
- **F8 / Ctrl+M** toggles the expanded native minimap. Drag its title to move the window; its × button closes it. Click/left-drag inside the map navigates the camera. It includes terrain, fog, ownership, transport, settlements, formations and detected contacts. Terrain/sprites are cached into a viewport; the camera outline updates independently during navigation.
- **Ctrl+S / Save…** opens a native file picker and invokes the original save serializer. Loading always copies the selected save before the original loader can rewrite it.
- Management, research, leaders, blueprints, preferences and stratagem screens reuse the original window layout and painted artwork. Captionless icon buttons, lists, matrices, sliders and checkboxes remain controller-driven. Stratagem cards keep their descriptions and the target regime list selects targets through the original controller. Composed leader/unit portraits and flags are cached once and rendered by Godot. Original modal text, confirmation, choice, colour and file prompts use Godot dialogs.
- Map-layer controls work natively: **Hide Units**, **Hide Labels**, **Show Hex Grid**, **Show Color**/regime tinting, and the five logistics overlays all update the Godot map. Visible enemy contacts use the original recon-limited counters, including unidentified “?” contacts; ownership borders are drawn from the fog-filtered snapshot.
- **F4** toggles the native strategic map; **Esc** closes it. **MINI** and **F8** toggle the minimap. The minimap sits above the bottom panel, not over the right-hand controls.
- Hovering a destination during a movement/group-order shows the original pathfinding preview as arrows in Godot, with the original AP cost in the order bar.
- **New Blueprint** works through native model-type selection and original creation logic, including the model picker when the filter is All.
- **Battle reports** retains completed, fog-filtered battle summaries during AI computation. History and visible AI movement playback use the native map, the original observer-filtered history matrices, source counter assets and native playback controls. Static Vidcom pages use captured source artwork where supported; the remaining cinematic/turn-briefing fallback reuses unchanged frames.
- Music and effects are captured from original `SoundMod` calls and played by Godot from installed assets. Music starts when the original preference is enabled and obeys stop/toggle events across save reloads. Original sound settings and the SEGODOT preferences actions remain connected.

Unit selection retains existing sprites until their replacements arrive, prunes removed/hidden formations immediately and displays the selected unit on top of its stack. Moves transfer only changed counter images; all map views share their GPU uploads. Counter layers stay below dialogs and HUD panels.

Move replies include compact map-field changes when their base snapshot is available. The
minimap retains its geometry across updates and renders its image when visible or changed.
Native table parsing and row-copy acceleration speed up management calculations and turn
processing while retaining the original controllers, scripts, values and save format.
For an original-table comparison, launch with `SEGODOT_ORIGINAL_TABLES=1 python tools/launch.py`.
The terrain badge opens a fixed, scrollable modifier table above the bottom panel. Vidcom
animation frames use the original timers. Strategic-map overlays retain their original draw
order in compact primitive batches. Repeated script searches and document parsing reuse
original results; document controls and arrays are copied independently, with picture metadata
validated before reuse and live data tables parsed afresh. Diagnostic environment switches
`SEGODOT_ORIGINAL_LITERALS`, `SEGODOT_ORIGINAL_SEARCH`, `SEGODOT_ORIGINAL_DOCUMENTS` and
`SEGODOT_ORIGINAL_BLITS` (set to `1`) disable the corresponding new optimization paths.

Startup uses the original welcome menu and new-game generation screens. Quit closes both the native frontend and its host. Zone Orders uses retained document identities so background UI refreshes do not invalidate its sliders or Confirm Orders; salary changes retain the original controller's exact integer values.

The native renderer uses source terrain textures/transitions, roads, rivers and the original composed unit counters (silhouette, pips, numbers and AP bars). It retains world-space draw commands in visible chunks; camera movement does not rebuild the world or ask the engine to paint. Original UI fonts are loaded from the installation and text uses the original font/layout metadata, with repeated GDI layout measurements cached. Exact height/coast shading and every original sprite-composition rule remain visual-port work.

`--compatibility-ui` keeps the former full-canvas/shared-memory interface and its original camera controls for comparison. The Proton comparison backend always selects this interface.

## Assembly host and renderer migration

`python tools/launch.py --engine library` is the default. `--engine proton` retains the original Windows application as a comparison oracle. The host calls the assembly's original load, screen, order and turn-processing methods through a windowless dispatcher. Native Godot dialogs replace VB prompts and file pickers. Vidcom indexing, owned DLC detection and the Mono partial-bitmap-lock issue have compatibility fixes.

For host-only diagnostics on a staged copy:

```bash
bash tools/build_host.sh
cd .local/development/game
env -u DISPLAY mono segodot-host.exe --self-test
env -u DISPLAY mono segodot-host.exe --save /path/to/copy.se1 --hex 35,39
```

Native mode suppresses original screen composition, map painting, hex rasterization and Graphics drawing after asset initialization. Original paint methods that construct interactive layouts are run with raster drawing/copies suppressed; their semantic commands are presented by Godot. This removes GDI presentation from normal navigation without pretending the simulation/controller assembly has no System.Drawing dependency. The compatibility interface retains the original compositor and corrected sprite-copy routines.

## Saves and session ownership

Normal startup and loading use staged game files and copied saves; Proton mode also uses a copied prefix. The original loader **rewrites saves while loading**, so both the native Load save command and intercepted Windows open-file picker copy selected `.se1` files before invoking it. Explicit saving through the game's Save control writes to the location you choose; its default, including autosaves, is `~/.segodot/saves/`.

The authenticated bridge binds only to loopback. Runtime credentials are mode 0600; do not share `connection.json`. Orders require operation IDs and current save/round/player context; native control actions additionally require the displayed screen state identifier (compatibility pointer actions use canvas identifiers). Repeated operations return cached results, and stale actions are rejected. `--read-only` disables gameplay input while retaining loading and canvas reflow.

Closing a launcher-owned Godot window or pressing Ctrl-C stops its Mono host and any owned frontend X server. Proton mode additionally stops its copied-prefix Wine server. `--current-display` borrows the existing X server and preserves it. Session metadata is in `.local/session.json`; logs are `.local/game-launch.log`, `.local/godot-live.log`, and `.local/game/segodot-bridge.log` (or their equivalents under `--runtime-dir`).

## Development and validation

```bash
bash tools/build_bridge.sh
godot --headless --path segodot --editor --import --quit
godot --headless --path segodot --script res://tests/test_frontend.gd
godot --headless --path segodot --script res://tests/test_native_frontend.gd
# Actual shader/pixel validation requires a rendering driver, not Godot's dummy headless renderer:
xvfb-run -a godot --path segodot --script res://tests/test_terrain_shader.gd
xvfb-run -a godot --path segodot --script res://tests/test_native_session.gd -- \
  --managed-engine --connection "$PWD/.local/connection.json"

# Default native host; --exercise-writes requires a disposable copied save:
python tests/test_native_live.py --connection .local/connection.json --exercise-writes -v
python -m unittest discover -s tests -p test_native_numbers.py
python -m unittest discover -s tests -p test_native_tables.py
python -m unittest discover -s tests -p test_native_delta.py
# Fresh disposable menu host (no --save); add --quit-menu to check Quit:
godot --path segodot --script res://tests/test_native_menu.gd -- \
  --managed-engine --connection "$PWD/.local/connection.json"
# Full mouse-driven creation through the first playable turn; requires a fresh disposable menu host:
xvfb-run -a -s "-screen 0 1920x1080x24" godot --path segodot --script res://tests/test_new_game_flow.gd -- \
  --managed-engine --connection "$PWD/.local/connection.json"
# Generated planet setup, then an opening decision on a disposable host:
xvfb-run -a godot --path segodot --script res://tests/test_native_preview.gd -- \
  --managed-engine --connection "$PWD/.local/connection.json"
xvfb-run -a -s "-screen 0 3840x1600x24" godot --path segodot --script res://tests/test_native_start.gd -- \
  --managed-engine --connection "$PWD/.local/connection.json"
# Pending Zone Orders on a disposable save; --confirm-orders executes its decision:
godot --path segodot --script res://tests/test_native_decision.gd -- \
  --managed-engine --connection "$PWD/.local/connection.json" --confirm-orders

# Original-frame suites: launch an isolated --compatibility-ui host in a human turn:
python tests/test_bridge_live.py --connection .local/connection.json -v
python tests/test_workspace_live.py --connection .local/connection.json -v
# Also exercise selection, operation replay, and stale-action guards on a disposable save:
python tests/test_workspace_live.py --connection .local/connection.json --exercise-writes -v

python tools/bridge_client.py get_snapshot --output .local/live-snapshot.json
python tools/benchmark_live.py --connection .local/connection.json --pan-steps 60 --zoom-steps 6
xvfb-run -a godot --path segodot -- --snapshot "$PWD/.local/live-snapshot.json"
```

Offline replay is a read-only native map. A small synthetic fixture is in `protocol/examples/snapshot.json`; [protocol/README.md](protocol/README.md) documents the bridge contract. Proprietary code, assets, saves, Harmony binaries, and local analysis are excluded from version control.

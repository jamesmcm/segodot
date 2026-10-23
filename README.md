# Shadow Empire Linux frontend

Godot frontend for the original Shadow Empire simulation. The default backend loads the game's assembly directly under Linux Mono, without launching the original executable, Wine, a game window, or an engine X server. Godot and the Mono host remain separate processes because they use different runtimes.

The main Game view retains the original screen controllers and offscreen GDI compositor for gameplay compatibility. The experimental **Native map** renders source terrain textures with a Godot GPU shader, with native terrain transitions, source terrain/road/river sheets, labels and cached original formation counters. **Battle reports** is an independent Godot window with completed battle summaries that remain available during AI computation. This is not yet a complete native screen port or verified gameplay parity. See [NON_HYBRID.md](NON_HYBRID.md) and [PROGRESS.md](PROGRESS.md).

## Run

Requirements: Linux, Godot 4.3+ (tested with 4.7.2), Python 3.9+, Mono `mcs` with .NET Framework 4.8 reference assemblies, libgdiplus/fontconfig, an installed Steam copy of Shadow Empire, Harmony in `seharmony/`, and an implementation of Microsoft.VisualBasic.dll. The host discovers the VB runtime from installed Proton Wine-Mono files; it does not run Proton. Optional matching Windows fonts are read from an existing prefix. Xvfb and a working Proton prefix are needed for the original-game comparison backend.

Steam DLC detection uses a user-installed native `libsteam_api.so`, discovered from installed native Steam games or supplied with `--steam-api PATH`. It queries actual ownership; if initialization is unavailable, DLC flags cannot be populated. No Steam library or proprietary game files are distributed here.

```bash
python tools/launch.py --save "/path/to/save.se1"
```

Godot opens on your current desktop; the library host runs with DISPLAY and WAYLAND_DISPLAY unset. The save is copied and loaded automatically. Without `--save`, use **Preferences → SEGODOT → Load save…** or the original main menu in Godot. You do not need to interact with a separate Windows game window.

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

# Higher-resolution original canvas, independently of the Godot window size.
python tools/launch.py --engine-resolution 2560x1440
```

Defaults use `~/.steam/steam/steamapps/common/Shadow Empire` and `steamapps/compatdata/1154840`. Override with `--game-dir`, `--prefix` (compatdata containing `pfx/`), `--proton`, `--steam-dir`, or `--port`. `SHADOW_EMPIRE_DIR` also overrides the source installation. `--prepare-only` stages/builds without running apps; `--game-only` starts just the supervised engine and bridge. For a different runtime in Godot, pass `-- --connection /absolute/path/to/connection.json`.

## Controls and fidelity

Use the original toolbar, sidebars, order buttons, shortcuts, left/right mouse modes, and popup choices in the main Game view. Click the canvas to focus keyboard input. Orders execute through the original game handlers, with their original validation and costs. Native map movement also invokes the original move order; it does not assign unit coordinates directly.

- The Godot window has no extra title/menu frame; the original game composition fills it. On ultrawide displays the original layout is reflowed to the window at native pixel size, so toolbars keep their size and the map gains the extra width. Ctrl-wheel still zooms the presented canvas; middle drag pans it.
- **WASD pans** the original map continuously. The **mouse wheel zooms** around the cursor; **+ / -** (and the keypad equivalents) zoom around the map center. Ordinary wheel input is the original map zoom, not a frontend scaling shortcut.
- The game's own **Preferences** screen has a **SEGODOT** tab: load save, reflow to window, full screen, native map, strategic map, minimap toggle, battle reports, music toggle, refresh, reconnect and snapshot. The same actions are also driven by the authenticated bridge, so no parallel frontend menu is required.
- **Native map** opens continuous GPU zoom and hex inspection, using original source terrain PNGs uploaded directly to a Godot texture array. Godot handles world-space tiling, planet color effects, fog, alpha-mask terrain transitions and source sprite sheets. Camera movement reuses retained world-space draw commands and shared textures; it does not call Mono DrawHex. Formation counters are prepared by the original renderer once per requested graphics revision, then uploaded as a GPU atlas. It is a secondary experimental view; use the main view for complete original workflows.
- **Strategic map** is a floating Godot window opened from the SEGODOT tab. Drag its title bar to move it, drag the lower-right grip to resize, wheel to zoom, and right/middle-drag to pan. Clicking a hex also centers the main game camera. Snapshot refreshes preserve its camera.
- **Minimap** is a larger lower-right native overview over the original composition (Ctrl+M toggles it). Click its upper-right expand button for a larger view. Click or left-drag to move the main map camera. It shows known terrain, ownership colours/borders, roads, rivers, settlements, own formations, detected contacts and the current viewport, including wrapped viewport rectangles.
- **Battle reports** opens completed, fog-filtered battle summaries with troop counts scaled as in the original history panel. An independent connection reads immutable reports during AI work. Detailed combat-round replay is still pending.
- Music and effects are captured from the original `SoundMod` calls in the Mono host and played by Godot from the installed `shadowsound` assets. The original Sound tab controls music/effects and volumes; IrrKlang is never initialized on Linux.
- **New Blueprint** works from the “All” filter: click it, choose a model type in the native picker, then Create. A concrete model-type filter retains the direct original creation path.
- Original text/confirmation prompts and file pickers become native Godot dialogs. Generic modal WinForms controls also have a translation path, but not every form type has been exercised.

Canvas frames travel over a two-slot shared-memory mailbox: the bridge copies the original BGRA bitmap once and the Godot client uploads it with a reusable texture. Socket frame requests carry metadata only. Pan/zoom/hover are dispatched directly to the original controllers without a frame-ticket round trip, and unit selection refreshes only the overlays instead of rebuilding the map window.

Full-canvas presentation is raster based, so enlargement cannot add missing font or sprite detail. Map atlases use the game's largest hex scale. A wheel zoom that changes level must rebuild the original map window, which costs roughly 0.2 s on the original renderer; repeated zoom requests are coalesced rather than queued. Drag gestures currently reach the original controller when released; a complete native, continuously animated renderer and exhaustive interaction parity remain future work.

## Assembly host and renderer migration

`python tools/launch.py --engine library` is the default. `--engine proton` retains the original Windows application as a comparison oracle. The host calls the assembly's original load, screen, order and turn-processing methods through a windowless dispatcher. Native Godot dialogs replace VB prompts and file pickers. Vidcom indexing, owned DLC detection and the Mono partial-bitmap-lock issue have compatibility fixes.

For host-only diagnostics on a staged copy:

```bash
bash tools/build_host.sh
cd .local/development/game
env -u DISPLAY mono segodot-host.exe --self-test
env -u DISPLAY mono segodot-host.exe --save /path/to/copy.se1 --hex 35,39
```

The original GDI terrain fallback still has visible seams under Mono. The native terrain shader avoids that path. Terrain transitions, forest/mountain/field sprites, roads and rivers now use installed source sheets; original own-unit counters are cached in a GPU atlas. Exact height shading, coast treatment, every terrain overlap rule, full strategic overlays and native management screens remain incomplete. Keep the main Game view for workflows that need the original controllers. [NON_HYBRID.md](NON_HYBRID.md) records the architecture, verification and open risks.

## Saves and session ownership

Normal startup and loading use staged game files and copied saves; Proton mode also uses a copied prefix. The original loader **rewrites saves while loading**, so both the native Load save command and intercepted Windows open-file picker copy selected `.se1` files before invoking it. Explicit saving through the game's Save control writes to the location you choose; its default is the isolated runtime's Documents directory.

The authenticated bridge binds only to loopback. Runtime credentials are mode 0600; do not share `connection.json`. Orders require operation IDs and current save/round/player context; pointer actions additionally require the displayed canvas identifier. Repeated operations return cached results, and stale actions are rejected. `--read-only` disables gameplay input while retaining loading and canvas reflow.

Closing a launcher-owned Godot window or pressing Ctrl-C stops its Mono host and any owned frontend X server. Proton mode additionally stops its copied-prefix Wine server. `--current-display` borrows the existing X server and preserves it. Session metadata is in `.local/session.json`; logs are `.local/game-launch.log`, `.local/godot-live.log`, and `.local/game/segodot-bridge.log` (or their equivalents under `--runtime-dir`).

## Development and validation

```bash
bash tools/build_bridge.sh
godot --headless --path segodot --editor --import --quit
godot --headless --path segodot --script res://tests/test_frontend.gd
# Actual shader/pixel validation requires a rendering driver, not Godot's dummy headless renderer:
xvfb-run -a godot --path segodot --script res://tests/test_terrain_shader.gd

# Isolated live game in a human turn:
python tests/test_bridge_live.py --connection .local/connection.json -v
python tests/test_workspace_live.py --connection .local/connection.json -v
# Also exercise selection, operation replay, and stale-action guards on a disposable save:
python tests/test_workspace_live.py --connection .local/connection.json --exercise-writes -v

python tools/bridge_client.py get_snapshot --output .local/live-snapshot.json
python tools/benchmark_live.py --connection .local/connection.json --pan-steps 60 --zoom-steps 6
xvfb-run -a godot --path segodot -- --snapshot "$PWD/.local/live-snapshot.json"
```

Offline replay is a read-only native map. A small synthetic fixture is in `protocol/examples/snapshot.json`; [protocol/README.md](protocol/README.md) documents the bridge contract. Proprietary code, assets, saves, Harmony binaries, and local analysis are excluded from version control.

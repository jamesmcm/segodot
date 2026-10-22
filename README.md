# Shadow Empire Linux frontend

Native Godot presentation for the original Shadow Empire simulation under Proton. The primary view preserves the **original graphics, toolbar, panels, popups, hit testing, and order controllers**. A small Game menu adds scaling, canvas reflow, loading, and an optional native map. Original VB prompts and Windows file dialogs are presented as Godot windows.

This is a working **hybrid frontend**, not a complete independent recreation of every screen. The original renderer still runs in the background. Gameplay remains authoritative in the original engine. Read [PROGRESS.md](PROGRESS.md) for verified behavior and remaining gaps; [PLAN.md](PLAN.md) is the initial architectural proposal.

## Run

Requirements: Linux, Godot 4.3+ (tested with 4.7.2), Python 3.9+, Mono `mcs` with .NET Framework 4.8 reference assemblies, Xvfb, an installed Steam copy of Shadow Empire, a working Proton prefix for app 1154840, Proton Experimental, and the supplied loader in `seharmony/`.

```bash
python tools/launch.py --save "/path/to/save.se1"
```

Godot opens on your current X desktop; the legacy engine runs on a separate private Xvfb display. The save is copied and loaded automatically. Without `--save`, use the native **Game → Load save…** picker or the original main menu in Godot. You do not need to interact with a separate Windows game window.

You can also start the Godot project directly:

```bash
godot --path segodot
```

It connects to an existing session or starts its own background engine. Closing Godot stops an engine it started; a reused session remains owned by its original launcher. Launching from the Godot editor works the same way. The project uses GDScript; the injected bridge uses C#. Godot .NET is not required.

The first start copies the installation and initialized Proton prefix into ignored `.local/` directories, requiring roughly 2–3 GB of space (less with reflinks). Subsequent starts reuse the copies. Steam updates do **not** automatically update the staged game. The bridge is gated to the inspected 1.32d executable, assembly `1.0.9669.24910`, with an exact SHA-256 check.

```bash
# Diagnostic mode: show both apps on your current X session.
python tools/launch.py --current-display --save "/path/to/save.se1"

# Automated/vision testing: both apps on a private X display.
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

- The scaling selector fits the complete canvas or uses 100–200% magnification. Ctrl-wheel scales the interface; middle drag pans an enlarged canvas.
- **WASD pans** the original map continuously. The **mouse wheel zooms** around the cursor; **+ / -** (and the keypad equivalents) zoom around the map center. Ordinary wheel input is the original map zoom, not a frontend scaling shortcut.
- **Game → Reflow interface to window** rebuilds the original layout at the available dimensions, bounded to 1280×768–3840×2160. It requires the idle map with no active order. This changes layout rather than merely enlarging pixels.
- **Game → Native map** opens continuous native zoom and hex inspection, using original 128×96 hex graphics composed from the installed assets. It is a secondary experimental view; use the main view for complete original workflows.
- **Game → System shortcuts** offers convenient controller entry points. Availability depends on the selected unit, zone, and screen; the original controls remain the reference.
- Original text/confirmation prompts and file pickers become native Godot dialogs. Generic modal WinForms controls also have a translation path, but not every form type has been exercised.

Canvas frames travel over a two-slot shared-memory mailbox: the bridge copies the original BGRA bitmap once and the Godot client uploads it with a reusable texture. Socket frame requests carry metadata only. Pan/zoom/hover are dispatched directly to the original controllers without a frame-ticket round trip, and unit selection refreshes only the overlays instead of rebuilding the map window.

Full-canvas presentation is raster based, so enlargement cannot add missing font or sprite detail. Map atlases use the game's largest hex scale. A wheel zoom that changes level must rebuild the original map window, which costs roughly 0.2 s on the original renderer; repeated zoom requests are coalesced rather than queued. Drag gestures currently reach the original controller when released; a complete native, continuously animated renderer and exhaustive interaction parity remain future work.

## Saves and session ownership

Normal startup and loading use copied game files, prefix, and saves. The original loader **rewrites saves while loading**, so both the native Load save command and intercepted Windows open-file picker copy selected `.se1` files before invoking it. Explicit saving through the game's Save control writes to the location you choose; its default is the isolated runtime's Documents directory.

The authenticated bridge binds only to loopback. Runtime credentials are mode 0600; do not share `connection.json`. Orders require operation IDs and current save/round/player context; pointer actions additionally require the displayed canvas identifier. Repeated operations return cached results, and stale actions are rejected. `--read-only` disables gameplay input while retaining loading and canvas reflow.

Closing a launcher-owned Godot window or pressing Ctrl-C stops that launcher's copied-prefix Wine server and private X server. `--current-display` borrows the existing X server and preserves it. Session metadata is in `.local/session.json`; logs are `.local/game-launch.log`, `.local/godot-live.log`, and `.local/game/segodot-bridge.log` (or their equivalents under `--runtime-dir`).

## Development and validation

```bash
bash tools/build_bridge.sh
godot --headless --path segodot --editor --import --quit
godot --headless --path segodot --script res://tests/test_frontend.gd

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

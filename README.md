# SEGodot

A Godot frontend for **Shadow Empire** on Linux. The installed game's simulation
runs under Mono; Godot presents the map, interface, dialogs and audio. The default
backend runs without Wine, a separate game window, or Godot .NET.

**Initial preview: 0.1.0-alpha.1.** New games and existing saves are supported, with
remaining visual and screen compatibility work. This is an unofficial project;
you need your own installed copy of Shadow Empire. Project code is [MIT licensed](LICENSE).

## Requirements

| Dependency | Details |
| --- | --- |
| Linux x86-64 | Current development and live validation platform. |
| Shadow Empire | Steam build **1.32d**, assembly `1.0.9669.24910`. The launcher rejects other executables. |
| Godot | Standard **4.4+** build, `godot` on PATH. Tested with 4.4 and 4.7.2. |
| Python | **3.11+**, available as `python3`. No Python packages needed to launch. |
| Mono | `mono`, `mcs`, and the .NET Framework **4.8 API** reference assemblies. Install your distribution's full Mono development package. |
| Native libraries | `libgdiplus` and fontconfig (`fc-match`). |
| Visual Basic runtime | An implementation of `Microsoft.VisualBasic.dll`. Discovered in installed Steam Proton files, or supplied with `--vb-runtime PATH`. Mono's `*-api` reference DLL cannot run the game. |
| Harmony | Installed by the setup command below. No game files are downloaded. |

Installing Proton through Steam is one way to obtain the Visual Basic runtime;
the default frontend does **not** launch Proton or require a configured Wine prefix.
The optional comparison backend additionally needs Proton, an initialized game
prefix and Xvfb. Private-display rendering tests also need Xvfb.

## Install and launch

Download and extract the source release, or clone this repository. Run these
commands from the extracted repository directory:

```bash
# Download the pinned, checksum-verified Harmony dependency.
python3 tools/bootstrap.py

# Check installed dependencies and the supported game executable.
python3 tools/check_environment.py

# Build automatically and open the welcome menu.
python3 tools/launch.py
```

For a different Steam library, provide the game directory to both commands:

```bash
python3 tools/check_environment.py --game-dir "/mnt/games/steamapps/common/Shadow Empire"
python3 tools/launch.py --game-dir "/mnt/games/steamapps/common/Shadow Empire"
```

The selected game path is saved for subsequent launches. The first launch copies
the game into `.local/game/` and builds the host there; allow disk space for a full
copy. Subsequent launches reuse it. Run `python3 tools/launch.py --help` for all options.

To load a save directly:

```bash
python3 tools/launch.py --save "/path/to/your-save.se1"
```

You can also use **LOAD SAVED GAME** in the welcome menu. The original loader can
rewrite saves, so SEGodot loads a private copy. New saves and autosaves default to
`~/.segodot/saves/`; an explicit Save writes to the path you select.

Start Steam before launching for owned DLC. Native DLC detection needs an installed
64-bit `libsteam_api.so`, discovered from native Steam games or supplied with
`--steam-api PATH`. If Steam initialization is unavailable, the base game starts
with DLC disabled. DLC-dependent saves retain the original ownership checks.

Close the game window or press **Ctrl+C** in the launcher terminal to exit. The
launcher stops the engine and any private display that it owns.

## Start a new game

1. Select **START NEW GAME**, then choose the planetary class, history and generation settings.
2. Continue through generation. **Detailed** lets you inspect each stage; the original generation options and reroll controls remain available.
3. Use **Preview map…**, **MINI**, or **F8** to inspect the planet. The map stays hidden behind the open setup panel. The bottom **RANDOM** tab closes setup to the read-only map page; the top **RANDOM** tab reopens it.
4. Select **START GAME**, customize your regime, flag and leader title, then make the story choices and advance through the opening briefings.
5. Select **START TURN** when prompted and continue into play.

Previews follow the original shroud setting. **Complete after Colonization** reveals
early generation terrain and hides it after colonization; **Know map** permits a
terrain preview. An unrevealed planet displays **Shrouded Map**. Progress messages
remain visible during generation and initial-turn preparation.

## Controls

| Action | Control |
| --- | --- |
| Select a hex or supply an order target | Left click |
| Pan | Arrow keys; middle/right drag |
| Zoom | Mouse wheel or **+ / −** |
| Move / attack | Select a formation, then **M / A** |
| Cancel an order / return to map | **Esc** |
| Management / Vidcom | **N / V** |
| Strategic overview | **F4**; **Esc** closes it |
| Minimap / generation preview | **F8** or **Ctrl+M** |
| Save | **Ctrl+S** or the original Save control |
| Preferences | **PREFS → SEGODOT** for frontend settings |

The strategic overview's **Filters…** button opens the original thematic controls.
Map layers, formation counters, logistics overlays and enemy contacts follow the
engine's visibility rules. Original shortcuts are forwarded unless they control a
local Godot overlay. Enabling **WASD map panning** moves Attack to **X**.

## Settings and alternate modes

Preferences are stored in `~/.segodot/settings.toml`:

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

**PREFS → SEGODOT** adjusts UI scale (75–200%), terrain icons, paths and map panning.
Terrain mods use their `GraphicsAlt` files without overwriting the installation.
Path changes apply at the next launch. `--config PATH` selects an independent
profile; `--game-dir`, `--save-dir` and `--terrain-mod-dir` override saved paths.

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
`~/.steam/steam/steamapps/`. Use `--private-display` for unattended rendering on Xvfb,
`--game-only` for a supervised engine without Godot, or `--prepare-only` to stage and build.

## Troubleshooting and limitations

| Symptom | What to check |
| --- | --- |
| A dependency is missing | Run `python3 tools/check_environment.py`; follow the reported fix. |
| `Microsoft.VisualBasic.dll` is missing | Install Proton in Steam, or pass `--vb-runtime /path/to/an/implementation/Microsoft.VisualBasic.dll`. |
| Missing Harmony | Run `python3 tools/bootstrap.py`. For offline installation, use `--archive /path/to/Harmony-Fat.2.4.2.0.zip`. |
| Unsupported game build | This preview checks the executable's exact version and SHA-256; other versions need an adapter update. |
| Host exits or connection fails | Read `.local/game-launch.log` and `.local/game/segodot-bridge.log`. |
| Frontend fails to start | Read `.local/godot-live.log`; check that the standard Godot executable is on PATH. |
| Another launcher owns the runtime / port | Close its session or choose a different `--runtime-dir` and `--port`. |
| DLC is unavailable | Start Steam and check the native Steam API library; pass `--steam-api PATH` if needed. |

Log paths follow `--runtime-dir`. Keep `connection.json` private: it contains the
local bridge credential. After a Steam update, check compatibility before reusing
staged files. If the executable changes, the native launcher preserves the previous
stage as `game.previous-*` and stages the selected installation again.

Terrain blending, height/coast shading and some specialized widgets still differ
from the original renderer. Some cinematic screens use composed original artwork.
The assembly still uses System.Drawing for layout and cached art, so libgdiplus is
required. This release is a **source preview**, not a standalone replacement for the game.

## Modify or contribute

Open `segodot/project.godot` in the standard Godot editor, or run
`godot --path segodot`. The frontend connects to an existing session or starts an
owned engine through the Python launcher. Set up dependencies first.

- [Godot project guide](docs/GODOT.md): editable scenes, module responsibilities and extension examples.
- [Development and testing](docs/DEVELOPMENT.md): formatting, offline tests, live tests and release packaging.
- [Bridge protocol](protocol/README.md): commands and wire data.
- [Contributing](CONTRIBUTING.md), [changelog](CHANGELOG.md), and [external-file notices](NOTICE.md).

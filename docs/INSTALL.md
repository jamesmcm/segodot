# Installation and troubleshooting

SEGodot requires your own installed copy of Shadow Empire. The game, its assets
and its manuals are not included in this repository or in source releases.

## Requirements

| Dependency | Details |
| --- | --- |
| Linux x86-64 | Current development and live validation platform. SteamOS / Steam Deck is untested. |
| Shadow Empire | Steam build **1.32d (Steam 1.32.4)**, assembly `1.0.9669.24910`. Other builds (including the **1.32e6** open beta) are rejected until validated. |
| Godot | Standard **4.7+** Linux build (`godot` or `godot4` on `PATH`, or pass `--godot PATH` / `GODOT=PATH`). Tested with 4.7.2. [Official Godot Linux downloads](https://godotengine.org/download/linux/) |
| Python | **3.11+**, available as `python3`. No Python packages are needed to launch. |
| Mono | `mono`, `mcs`, and the .NET Framework **4.8 API** reference assemblies. Install your distribution's full Mono development package. |
| Native libraries | `libgdiplus` and fontconfig (`fc-match`). |
| Visual Basic runtime | An implementation of `Microsoft.VisualBasic.dll`. Discovered automatically in installed Steam Proton files (including secondary Steam libraries and Flatpak Steam), or supplied with `--vb-runtime PATH`. Mono's `*-api` reference DLL cannot run the game. |
| Harmony | Installed by `tools/bootstrap.py`. No game files are downloaded. |

Installing Proton through Steam is one way to obtain the Visual Basic runtime. The
default frontend does **not** launch Proton or require a configured Wine prefix.
The optional comparison backend additionally needs Proton, an initialized game
prefix and Xvfb. Private-display rendering tests also need Xvfb.

### Distribution packages

Install the system dependencies first, then install Godot **4.7+** (if your
distribution ships an older Godot version, download the standard Linux x86-64
binary from [godotengine.org](https://godotengine.org/download/linux/) and put
it on `PATH` or pass `--godot /path/to/Godot_v4.7.2-stable_linux.x86_64`):

**Arch Linux / EndeavourOS / CachyOS**

```bash
sudo pacman -S --needed python mono libgdiplus fontconfig godot
```

**Ubuntu / Debian / Pop!_OS / Linux Mint**

```bash
sudo apt-get update
sudo apt-get install -y python3 mono-devel libgdiplus fontconfig
# Download standard Godot 4.7.2+ from https://godotengine.org/download/linux/
```

**Fedora**

```bash
sudo dnf install -y python3 mono-devel libgdiplus fontconfig
# Download standard Godot 4.7.2+ from https://godotengine.org/download/linux/
```

**openSUSE Tumbleweed / Leap**

```bash
sudo zypper install python3 mono-devel libgdiplus fontconfig
# Download standard Godot 4.7.2+ from https://godotengine.org/download/linux/
```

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

Or run `make setup` for the first two steps.

SEGodot automatically scans `~/.steam/steam`, `~/.local/share/Steam`, Flatpak
Steam (`~/.var/app/com.valvesoftware.Steam/...`), and all paths listed in
Steam's `libraryfolders.vdf` for your Shadow Empire installation and Proton VB
runtime. If you installed the game or Godot in a custom location, pass it once:

```bash
python3 tools/check_environment.py --game-dir "/path/to/Shadow Empire" --godot "/path/to/Godot_v4.7.2-stable_linux.x86_64"
python3 tools/launch.py --game-dir "/path/to/Shadow Empire" --godot "/path/to/Godot_v4.7.2-stable_linux.x86_64"
```

Selected paths are saved to `~/.segodot/settings.toml` for subsequent launches.
The first launch copies the game into `.local/game/` and builds the host there;
allow disk space for a full copy. Subsequent launches reuse it. Run
`python3 tools/launch.py --help` for all options.

To load a save directly:

```bash
python3 tools/launch.py --save "/path/to/your-save.se1"
```

You can also use **LOAD SAVED GAME** in the welcome menu.

### Desktop launcher & Steam shortcut

To launch SEGodot from your desktop application menu without opening a terminal:

```bash
python3 tools/install_desktop.py
# Or: make install-desktop
# Pass --godot /path/to/godot if Godot is not on PATH, or --uninstall to remove it.
```

You can also add `python3 /path/to/segodot/tools/launch.py` as a Non-Steam Game
in Steam (with the working directory set to the SEGodot repository).

### Saves and companions

The original loader can rewrite saves, so SEGodot loads a private copy. New saves
and autosaves default to `~/.segodot/saves/`. **Ctrl+S**, the original
**PREFS → Save** button and autosaves share this default. Set `[paths].save_dir`,
use `--save-dir PATH`, or edit **PREFS → SEGODOT** to configure it. Path changes
apply on the next launch. An explicitly selected destination is honored.

Every completed game save automatically includes its SEGodot additions:

```text
campaign.se1
campaign.se1.segodot.json
```

The companion stores queued orders, player flags and panel layouts. It is also
written when there are no additions; no separate save action is needed. Keep both
files together when moving or sharing a save. If a companion cannot be written,
the interface reports that failure while preserving the game save.

### DLC

Start Steam before launching for owned DLC. Native DLC detection needs an installed
64-bit `libsteam_api.so`, discovered from native Steam games or supplied with
`--steam-api PATH`. If Steam initialization is unavailable, the base game starts
with DLC disabled. DLC-dependent saves retain the original ownership checks.

### Exit

Close the game window or press **Ctrl+C** in the launcher terminal to exit. The
launcher stops the engine and any private display that it owns.

## Start a new game

1. Select **START NEW GAME**, then choose the planetary class, history and
   generation settings.
2. Continue through generation. **Detailed** lets you inspect each stage; the
   original generation options and reroll controls remain available.
3. Use **Preview map…**, **MINI**, or **F8** to inspect the planet. The map stays
   hidden behind the open setup panel. The bottom **RANDOM** tab closes setup to
   the read-only map page; the top **RANDOM** tab reopens it.
4. Select **START GAME**, customize your regime, flag and leader title, then make
   the story choices and advance through the opening briefings.
5. Select **START TURN** when prompted and continue into play.

Previews follow the original shroud setting. **Complete after Colonization**
reveals early generation terrain and hides it after colonization; **Know map**
permits a terrain preview. An unrevealed planet displays **Shrouded Map**.
Progress messages remain visible during generation and initial-turn preparation.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| A dependency is missing | Run `python3 tools/check_environment.py`; follow the reported fix. |
| Godot is missing or too old | Download standard Godot 4.7+ from [godotengine.org](https://godotengine.org/download/linux/) and pass `--godot PATH` or set `GODOT=PATH`. |
| Mono 4.8 API assembly not found | Install `mono-devel` (or `mono` on Arch); if installed in a custom prefix, set `MONO_48_API=/path/to/4.8-api`. |
| `Microsoft.VisualBasic.dll` is missing | Install Proton in Steam, or pass `--vb-runtime /path/to/an/implementation/Microsoft.VisualBasic.dll`. |
| Missing Harmony | Run `python3 tools/bootstrap.py`. For offline installation, use `--archive /path/to/Harmony-Fat.2.4.2.0.zip`. |
| Unsupported game build | This preview checks exact version `1.0.9669.24910` (Steam **1.32d / 1.32.4**) and SHA-256; other builds including **1.32e6** need an adapter update. |
| Host exits or connection fails | Read `.local/game-launch.log` and `.local/game/segodot-bridge.log`. |
| Frontend fails to start | Read `.local/godot-live.log`; check that standard Godot 4.7+ is on `PATH` or passed with `--godot`. |
| Another launcher owns the runtime / port | Close its session or choose a different `--runtime-dir` and `--port`. |
| DLC is unavailable | Start Steam and check `check_environment.py` for `libsteam_api.so`; pass `--steam-api PATH` if needed. |

Log paths follow `--runtime-dir`. Keep `connection.json` private: it contains the
local bridge credential. After a Steam update, check compatibility before reusing
staged files. If the executable changes, the native launcher preserves the
previous stage as `game.previous-*` and stages the selected installation again.

## Limitations

Terrain blending, height/coast shading and some specialized widgets still differ
from the original renderer. Some cinematic screens use composed original artwork.
The assembly still uses System.Drawing for layout and cached art, so libgdiplus
is required. This release is a **source preview**, not a standalone replacement
for the game.

See [Features and controls](FEATURES.md), [Settings](SETTINGS.md), and the
[development guide](DEVELOPMENT.md) for the next steps.

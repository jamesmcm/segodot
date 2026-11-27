# SEGodot

A native Linux Godot frontend for **Shadow Empire** — bringing smooth GPU map
navigation, crisp HiDPI/ultrawide UI scaling, instant global search, management
browsers, movement risk warnings, and multi-turn planned orders on top of the
real game engine.

Every rule, AI turn, combat calculation, and `.se1` save still runs inside your
installed copy of Shadow Empire under Mono — with no Wine, no Proton window, and
no Godot .NET required.

**Initial Linux preview: 0.1.0-alpha.1.** New games and existing saves are
supported, with remaining visual and screen compatibility work. This is an
unofficial project; you need your own installed copy of Shadow Empire. Project
code is [MIT licensed](LICENSE).

> **Alpha preview save warning:** Back up existing saves before using SEGodot.
> Loaded saves are copied privately, but Save, Ctrl+S and autosaves write to the
> configured save folder (`~/.segodot/saves` by default). Keep each `.se1` file
> with its `.se1.segodot.json` companion.

![SEGodot native map with a logistics overlay](docs/images/map.webp)

## Why SEGodot vs Vanilla / Proton?

| Area | Vanilla Shadow Empire (Proton) | SEGodot (Linux preview) |
| --- | --- | --- |
| Map pan & zoom | Software GDI+ redraws | GPU-rendered Godot viewport |
| HiDPI & ultrawide scaling | Fixed Windows GDI scaling | Crisp 75–200% live UI scaling & reflow |
| Search & management | Click through nested tabs | **Ctrl+K** global search, filter/sort & side-by-side comparison |
| Movement planning | Single-turn moves only | Optional multi-turn waypoints & queued strategic moves |
| Movement feedback | Manual checks across screens | Live HQ command range, terrain penalty, entrenchment & fuel warnings |
| Controls | Fixed classic hotkeys | Classic or modern WASD preset + full shortcut remapping |
| Simulation & saves | Original engine | Same original assembly & `.se1` save format (+ `.segodot.json` sidecar) |
| Trade-offs | Runs any game patch | Pinned to **1.32d (Steam 1.32.4)**; some terrain shading & screens still differ |

## Highlights

- **Native map & interface:** GPU terrain map, HUD, management screens, dialogs,
  audio and battle reports with live UI scaling.
- **Instant search & comparison:** Searchable browsers for leaders, models,
  zones, assets, research, councils, stratagems and formation hierarchy, with
  side-by-side comparisons and cross-links.
- **Movement guidance:** HQ command-range overlay, troop-composition terrain
  warnings, destination entrenchment loss and fuel exhaustion estimates while
  planning moves.
- **Planned orders (opt-in):** Multi-turn normal movement waypoints and queued
  strategic deployment validated step-by-step by the original engine.
- **Command palette & tracker:** **Ctrl+K** command/entity search, formation
  tracker, advisory notifications, logistics inspector and linked contextual help.
- **Automatic save companions:** Queued orders, player flags and panel layouts
  persist automatically alongside every normal Save, Ctrl+S and autosave.

## Quick start

Requires Linux x86-64, Shadow Empire **1.32d (Steam 1.32.4)**, Godot **4.7+**,
Python **3.11+**, Mono's **.NET Framework 4.8 API** profile, `libgdiplus`, and a
Visual Basic runtime. See the [installation guide](docs/INSTALL.md) for
copy-paste distro package commands (Arch, Ubuntu/Debian, Fedora, openSUSE) and
Godot 4.7+ downloads.

```bash
python3 tools/bootstrap.py
python3 tools/check_environment.py
python3 tools/launch.py
```

Or run `make setup` to bootstrap Harmony and verify your environment in one step.

SEGodot automatically searches `~/.steam/steam`, `~/.local/share/Steam`, Flatpak
Steam and Steam `libraryfolders.vdf` libraries for your game and Proton runtime.
To override paths explicitly, pass `--game-dir`, `--godot`, or `--vb-runtime`.
Run `python3 tools/install_desktop.py` (or `make install-desktop`) to add a
desktop application menu launcher.

The first launch copies the game into `.local/game`; saves default to
`~/.segodot/saves`.

## Screenshots

**Planned orders, logistics and linked help**

![Orders and formations, logistics inspector and supply help](docs/images/planned-orders.webp)

Inspect routes, pause plans and read original logistics values without leaving the
map. Linked help separates general explanations from live campaign data.

**Command palette and global search**

![SEGodot command palette](docs/images/command-palette.webp)

Jump to formations, management entities, planned orders, notifications or
reference topics from **Ctrl+K**.

**Management browser**

![Management browser comparing formations](docs/images/management-browser.webp)

Search and compare player-owned leaders, models, zones, assets, research, councils,
cards and the deployed formation hierarchy.

**Movement guidance**

![HQ command range, terrain and fuel warnings](docs/images/movement-guidance.webp)

HQ command power, terrain penalties, entrenchment loss and fuel estimates are shown
while planning, with independent switches and thresholds.

**New game and heraldry**

![New game regime customization](docs/images/new-game.webp)

Generate a planet, preview it under the original shroud rules, customize the
regime and continue through the first turn.

## Controls

| Action | Control |
| --- | --- |
| Select / order target | Left click |
| Pan / zoom | Arrow keys, middle/right drag, wheel, **+ / −** |
| Move / attack / strategic | **M / A / S** |
| Management / Vidcom | **N / V** |
| Command palette | **Ctrl+K** |
| Orders and formations | **Ctrl+U** |
| Logistics inspector | **Ctrl+L** |
| Notifications / checklist | **Ctrl+Shift+N** |
| Shortcut editor / presets | **Ctrl+Shift+K** |
| Save | **Ctrl+S** |
| Viewport / whole-map PNG | **Ctrl+Shift+F12 / Ctrl+Alt+F12** |
| Preferences | **PREFS → SEGODOT** |

See [Features and controls](docs/FEATURES.md#controls) for the complete shortcut
reference, planned movement and usability tools.

## Settings

Preferences are stored in `~/.segodot/settings.toml` and in
**PREFS → SEGODOT**. Use `--config PATH` for an independent profile. See
[Settings and alternate modes](docs/SETTINGS.md) for all TOML keys, path overrides
and compatibility/Proton launch options.

## Documentation

- [Installation and troubleshooting](docs/INSTALL.md)
- [Features and controls](docs/FEATURES.md)
- [Settings and alternate modes](docs/SETTINGS.md)
- [Godot project guide](docs/GODOT.md)
- [Development and release checks](docs/DEVELOPMENT.md)
- [macOS support investigation](docs/MAC_SUPPORT.md)
- [Bridge protocol](protocol/README.md)
- [Contributing](CONTRIBUTING.md), [changelog](CHANGELOG.md), [notices](NOTICE.md)

## Status and limitations

The source preview supports Linux x86-64 and requires an installed copy of
Shadow Empire. SEGodot checks the executable's assembly version
(`1.0.9669.24910`) and SHA-256. Use the supported Steam build and run
`python3 tools/check_environment.py` after a Steam update or before trying a
different installation. Other executable builds, including the **1.32e6** open
beta, need adapter validation and an update before they can run.
[Steam patch notes](https://steamcommunity.com/app/1154840/eventcomments/564794068433940649/) · [Open beta thread](https://steamcommunity.com/app/1154840/discussions/0/2990917484149750507/)

The preview was live-tested on Arch Linux with the base game. Validation before
a stable release still includes a fresh install on a second Linux distribution,
saves for each of the Oceania and Republica DLCs, and planned orders across
multiple turns. SteamOS / Steam Deck is currently untested (feedback is welcome).
Terrain shading and some specialized screens still differ from the original
renderer. See the [installation limitations](docs/INSTALL.md#limitations).

Apple Silicon is a future target; see the
[macOS support investigation](docs/MAC_SUPPORT.md).

Project code is [MIT licensed](LICENSE). Shadow Empire and its assets remain the
property of their owners; see [NOTICE.md](NOTICE.md). Screenshots show the
installed game rendered through SEGodot.

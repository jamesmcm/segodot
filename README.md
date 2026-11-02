# SEGodot

A Godot frontend for **Shadow Empire** on Linux. The installed game's simulation
runs under Mono; Godot presents the map, interface, dialogs and audio. The default
backend runs without Wine, a separate game window, or Godot .NET.

**Initial preview: 0.1.0-alpha.1.** New games and existing saves are supported,
with remaining visual and screen compatibility work. This is an unofficial
project; you need your own installed copy of Shadow Empire. Project code is
[MIT licensed](LICENSE).

> **Beta save warning:** Back up existing saves before using SEGodot. Loaded saves
> are copied, but Save, Ctrl+S and autosaves write to the configured save folder.
> Keep each `.se1` file with its `.se1.segodot.json` companion.

![SEGodot native map with a logistics overlay](docs/images/map.webp)

## Highlights

- Native terrain map, HUD, management screens, dialogs, audio and reports.
- Planned movement with ordered waypoints and queued strategic deployment.
- Searchable browsers for leaders, models, zones, assets, research, councils and
  stratagems, with comparisons, cross-links and formation hierarchy.
- Command palette, formation tracker, notifications and linked contextual help.
- HQ command-range, terrain, entrenchment and fuel guidance while planning moves.
- Automatic save companions for queued orders, player flags and panel layouts.

## Quick start

Requires Linux x86-64, Shadow Empire **1.32d**, Godot **4.7+**, Python **3.11+**,
Mono **4.8**, `libgdiplus`, and a Visual Basic runtime. See the
[installation guide](docs/INSTALL.md) for the full dependency list.

```bash
python3 tools/bootstrap.py
python3 tools/check_environment.py
python3 tools/launch.py
```

For a game in a different Steam library, add
`--game-dir "/path/to/steamapps/common/Shadow Empire"` to the last two commands.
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
- [Bridge protocol](protocol/README.md)
- [Contributing](CONTRIBUTING.md), [changelog](CHANGELOG.md), [notices](NOTICE.md)

## Status and limitations

Linux is the initial release priority; macOS is the next planned platform. This
release is a **source preview**, not a standalone replacement for Shadow Empire.
Terrain shading and some specialized screens still differ from the original
renderer. See [limitations](docs/INSTALL.md#limitations) for details.

Project code is [MIT licensed](LICENSE). Shadow Empire and its assets remain the
property of their owners; see [NOTICE.md](NOTICE.md). Screenshots show the
installed game rendered through SEGodot.

# Features and controls

SEGodot keeps gameplay rules, visibility decisions and order validation in the
original engine. The frontend adds navigation, planning, management and reference
tools on top of its filtered snapshots.

## Controls

| Action | Control |
| --- | --- |
| Select a hex or supply an order target | Left click |
| Pan | Arrow keys; middle/right drag |
| Zoom | Mouse wheel or **+ / −** |
| Move / attack | Select a formation, then **M / A** |
| Cancel an order / return to map | **Esc** |
| Strategic move | Select a formation, then **S** |
| Management / Vidcom | **N / V** |
| Strategic overview | **F4**; **Esc** closes it |
| Minimap / generation preview | **F8** or **Ctrl+M** |
| Save | **Ctrl+S** or the original Save control |
| Search / command palette | **Ctrl+K** |
| Orders and formations | **Ctrl+U** |
| Logistics inspector | **Ctrl+L** |
| Notifications / checklist | **Ctrl+Shift+N** |
| Shortcut editor / reference | **Ctrl+Shift+K** |
| Centre selection | **Ctrl+Home** |
| Navigation history | **Alt+Left / Alt+Right** |
| Pause all planned orders | **Ctrl+Shift+P** |
| Hide/show HUD | **Ctrl+Shift+H** |
| Viewport / whole-map PNG | **Ctrl+Shift+F12 / Ctrl+Alt+F12** |
| Preferences | **PREFS → SEGODOT** for frontend settings |

The strategic overview's **Filters…** button opens the original thematic controls.
Map layers, formation counters, logistics overlays and enemy contacts follow the
engine's visibility rules. Original shortcuts are forwarded unless they control a
local Godot overlay. The shortcut editor supports modifier chords, conflict
checking, unbinding and classic/modern presets. The **modern preset** uses WASD
for panning and **Shift+A / Shift+S** for Attack / Strategic Move. The older
**WASD map panning** setting retains its Attack-on-X behavior when using the
classic preset.
Rebinding or unbinding a command disables its default chords, including aliases
such as **Ctrl+M** for the minimap.

## Planned movement

Enable **Multi-turn normal movement** and/or **Queue strategic deployment** in
**PREFS → SEGODOT**. These are independent and **both default off**.

- Select a formation and **Shift+right-click** destinations to add ordered normal
  movement waypoints. Right-click menus also offer replace/append actions.
- **Ctrl+Shift+right-click** queues strategic deployment. If current logistics
  cannot carry the formation, it waits and rechecks on the next human turn.
- Open **Orders & formations** (**Ctrl+U**) to inspect the route, pause, resume,
  remove the last waypoint or cancel. A manual M/S movement order interrupts that
  formation's plan. **Ctrl+Shift+P** pauses all plans.
- Turn off **Automatically continue plans** for preview/notification mode. Use
  **Run enabled plans now** when ready to execute; this does not enable either
  movement feature or resume paused orders.

Normal routes use the original pathfinder. Each step rechecks formation identity,
origin, current AP and legality through the original movement controller. Plans
pause for hidden/hostile routes, visible enemy contacts, manual displacement or an
engine rejection. The optional enemy-proximity switch also stops near contacts.
Pause/cancel permits an engine step already in flight to finish. Disabling a
movement feature pauses its plans and keeps them available for review. Movement
planning currently supports the main map and deployed formations; it never
initiates combat. Route costs and arrival estimates cover the next waypoint,
assume 100 AP per turn, and can change.

**Save normally to persist plans.** Original Save, Ctrl+S and autosaves write
`<save>.se1.segodot.json` next to the original save, with per-player plans, flags
and panel placements. Keep the sidecar beside its save when copying or sharing it.
It is matched to the save's exact bytes, campaign and round; an unmatched sidecar
is ignored with an error. Loading an older save restores that branch's plans.
Existing saves without a sidecar start with no frontend plans. The original save
format is unchanged.

## Tracker, notifications and inspector

The tracker provides search, attention/supply/route filters and player flags.
**Hold** pauses frontend plans; the original game's Guard Mode remains separate.
Notifications offer Go to, Dismiss and Snooze, and never block ending a turn.
The pinned inspector displays observer-filtered terrain, logistics and formation
supply values. Linked help supports delayed hover, timed lock, pinning, nested
links and Escape; general explanations are labelled separately from live values.
Information windows can coexist and retain placement with the next save.

## Movement guidance

While moving or inspecting a planned route, **HQ command range** shades known
hexes green for full command power and amber for reduced power. It uses the
selected formation's assigned HQ and the original predictor. This measures
command power; inspect logistics separately for supply. **Terrain warnings**
outline reachable hexes where a significant share of the actual troops has a
severe base terrain penalty. Hover for the affected troops and weighted
attack/defense factors. Both features have independent switches; severity and
affected power share default to 25%. These factors exclude city, entrenchment and
other combat modifiers.

Move info also shows **entrenchment lost** at the destination and highlights
losses of at least 25% of current entrenchment by default. Destination values
include currently visible city terrain; remembered hexes do not reveal unseen
changes. **Fuel warnings** use the formation's carried items and the original
per-hex consumption data for the previewed route. They highlight estimated
exhaustion, possible exhaustion from consumption rounding, and a remaining reserve
of 20% or less. Queued single-hex steps use their own rounding bounds; future
resupply is excluded from waypoint estimates. Strategic deployment does not use
this normal-move fuel estimate. Both warnings have independent switches and
configurable thresholds in **PREFS → SEGODOT** and the `[usability]` TOML section.

## Management and reference

Use **Ctrl+K → Browse…** (or the buttons in **PREFS → SEGODOT**) to open leaders,
models, zones/assets, research, councils, stratagems or the deployed formation
hierarchy. Search descriptions and stats, select a numeric field to sort by, and
**Pin for comparison** before selecting a second entry. Links open related
leaders' formations, councils and governed zones; **Alt+Left/Right** returns
through visited entities. The hierarchy follows assigned HQs and shows command
power, Guard status and ammunition. The tracker also filters low ammunition,
reduced HQ power and Guard mode.

Management views show player-owned data. **Refresh** after changing original
management. Asset details include original production/upkeep logs; model stats
exclude hidden design rolls. Discovered types without a design are labelled.
The card browser shows cards in hand and base PP cost; play cards through the
original controls for final cost and target validation. Original management still
performs design, assignments, construction and allocation changes. Each browser
has its own in-game/TOML switch.

**Ctrl+K → Browse Reference** searches linked mechanics and controls explanations.
Reference text is labelled separately from measured campaign values and works
independently of the hover-tooltip option.

## Capture tools

Screenshots use the currently visible information. Whole-map exports reuse the map
renderer, scale down to at most 8192 pixels per side, and preserve fog of war.
Captures require a graphical display.

See the [Godot project guide](GODOT.md) for module responsibilities and extension
points. Installation and troubleshooting are covered in [INSTALL.md](INSTALL.md);
settings are in [SETTINGS.md](SETTINGS.md).

# Bridge protocol 1

Authenticated TCP on **127.0.0.1**, one UTF-8 JSON object per line, LF delimiter. Private `connection.json` supplies host, port, and token. Requests contain integer `id` and string `command`. Responses echo `id`, with `status: "ok", data: {...}` or `status: "error", error: {code, message}`. Send one pending request per connection.

```json
{"id":1,"command":"hello","protocol":1,"token":"<private session token>"}
```

Hello returns protocol, exact game assembly version, capabilities, and actual `read_only` configuration. Bad credentials/version close the connection. This authenticates the bridge even before a save is ready.

| Command | Arguments | Result |
| --- | --- | --- |
| `get_world_summary` | none | Readiness, round, active regime, screen, map metadata; during loading, loading status |
| `get_snapshot` | Optional `map` | Filtered map, discovered regime colours, current player's formations and visible contact positions, context and graphics revision |
| `get_hex_details` | `x`, `y`, optional `map` | One filtered hex and own formations |
| `get_render_manifest` | none; idle human map or planet setup required | Installed source terrain/road/river paths, terrain ordering/overrides, sprite mask-to-sheet lookup, planet color rules, texture tiling and hex geometry; no Mono raster data |
| `get_live_reports` | Optional `epoch`, `after` sequence | Immutable completed battle summaries for the human observer; available during AI work; `epoch`, `latest`, `oldest`, `retained_limit` and ordered `reports` |
| `get_audio_events` | Optional `after` sequence and `epoch` | Captured original `SoundMod` calls (`effect`, `music`, `stop_music`, `stop_effect`, `stop_all`) with relative asset path, volume and `emitted_at_ms`; served on the socket thread. Epochs distinguish save reloads from out-of-order polls |
| `get_cinematic_frame` | optional `last_frame_id`, `raw_rgba` | On cinematics/history/turn screens, returns `frame_id`, dimensions, screen class and a PNG. Matching pixel content and screen/context return `unchanged: true` without PNG encoding or transfer. Native static pages also reuse the composition until the original controller requests a repaint. Native local clients can request `raw_rgba: true` to receive an `rgba_path` below the configured asset directory, containing exactly `width * height * 4` RGBA8 bytes; two alternating files bound storage. Animated history/progress screens still repaint. In native mode the fallback is an opaque composed screen with transparent native interaction regions above it; UI art/text is not drawn a second time. Ordinary map/UI presentation remains semantic. |
| `hover_hex` | `x`, `y` | Runs the original map hover/pathfinding controller and returns its movement preview (`path`, `move_path`, `group_paths`, `active`, `order_type`, `mouse_over`, `cost`). Presentation-only; no operation ID. Negative coordinates clear the preview. |
| `get_ui_events` | Optional `after` sequence | Actions requested by the SEGODOT tab in the original Preferences screen (`load_save`, `reflow`, `fullscreen`, `native_map`, `strategic_map`, `minimap`, `battle_reports`, `music`, `refresh`, `reconnect`, `snapshot`). Actions are consumed by the query so a restarted frontend cannot replay a toggle. Also returns current `progress: {active,title,detail}` for native planet generation and initial-turn preparation; progress is retained between polls and served directly on the socket thread. |
| `get_runtime_info` | none | Diagnostic backend, owned DLC flags, Vidcom count, fonts and terrain-cache hashes; relatively expensive, not an interactive polling command |
| `get_ui_frame` | Optional `last_frame_id` | Frame metadata, dimensions, frame ID, context, screen, controls, systems, busy/writable flags. With `frame_path` configured, `shared: true` and no PNG; read pixels from the shared mailbox. Without it, the legacy base64 PNG is returned and omitted when the ID is unchanged. |
| `get_map_tiles` | `context`, `map`, `hexes: [{x,y}, ...]` (1–32) | Original 128×96 hex graphics in an 8-column PNG atlas; `tiles` lists coordinates/rectangles |
| `get_map_counters` | `context`, `graphics_revision`, optional `raw_rgba`; idle human map | Own-unit and visible-contact counters prepared with original DrawUnitBig and DrawUnit in a 16-column atlas of 80×120 cells (`rect` selects the 80×80 counter; `small_rect` selects the 40×40 counter); stale revisions are rejected. Godot reuses the atlas during camera movement. Native local clients request `raw_rgba: true` for a bounded local RGBA8 file plus dimensions, `selected_unit` and opaque `asset_id`, avoiding PNG/base64/JSON encoding; the default PNG response remains supported. |
| `get_systems` | none | Controller shortcut catalogue; entries are not assertions of end-to-end test coverage |
| `get_dialog` | none | `active: false` or a native dialog descriptor |
| `get_operation` | `operation_id` | Retained result/error, or `status: "unknown"` |

## Shared frame mailbox

`get_live_reports` uses an independent authenticated connection and bypasses the simulation
dispatcher. Only the completed-report queue is read on the socket thread. An epoch mismatch returns
the retained feed; an unchanged epoch returns sequences greater than `after`. The server retains
256 summaries. Compare `oldest` with the previous sequence to detect missed entries. Loading or
changing the human observer resets the epoch. Seeded saved-history records have `historical: true`;
their `round` is the loaded round rather than a reconstructed historical date. Reports include
attacker/defender/winner names and loss rows (`known`, `start`, `dead`, `surviving`), scaled like the
original history panel. Unknown counts are -1. Raw combat steps are not exposed until their
additional individual-visibility filters are ported; `detail_available` is false.

The frontend uses six channels (queries, input, dialogs, reports, audio events, UI events). The
server accepts up to 12 authenticated clients for frontend plus local monitoring/tests, and bounds
normal queued requests. Audio and UI event feeds are answered on the socket thread, so they keep
flowing while the simulation or a modal prompt occupies the game thread.

When `connection.json` contains `frame_path`, the engine writes the original canvas there and `get_ui_frame` returns metadata only. The file is a two-slot latest-frame mailbox; no PNG, base64, or socket transfer is involved.

- Header, 64 bytes little-endian: `u64 version`, `u32 width`, `u32 height`, `u32 json_len`, `u32 pixel_len`, `u32 slot` (0 or 1), `u32 slot_size`.
- Slot base: `64 + slot * slot_size`. Each slot starts with `u32 json_len`, `u32 pixel_len`, then the UTF-8 metadata object, then `width * height * 4` BGRA pixels (no row padding).
- The writer fills the inactive slot first and then publishes the header. A reader must copy the slot and re-read the header; accept only when the version is unchanged, or the slot was not replaced. `pixel_format` is `bgra8`; the GPU swizzles it.
- The metadata carries `frame_id` (`shared:<version>`), context, graphics revision, camera `[corner_x, corner_y, zoom]`, `map_rect`, screen, busy/writable, last input timestamp, and optional profiling fields (`publish_ms`, `paint_ms`, `queue_ms`, `dispatch_ms`, `shift_ms`).

## Orders and UI

All commands below except `dialog_action` require a unique string `operation_id` (16–128 characters). All except `load_save` require the current `context` from a frame/snapshot. Context contains a process/load epoch, round, and active regime. Unit indices are not permanent identities.

| Command | Additional arguments | Behavior |
| --- | --- | --- |
| `ui_input` | `frame_id`, `kind`, fields below | Original Form1 input handlers |
| `open_system` | `frame_id`, `system` | Original screen/button/shortcut entry point |
| `select_unit` | `unit`, `map`, `origin_x`, `origin_y` | Current player's on-map formation selection |
| `move_unit` | Same as selection plus destination `x`, `y` | Original move key/order and map-controller targeting |
| `load_save` | `save_path` | Copy selected `.se1`, then original menu/load-worker transition |
| `resize_canvas` | `width`, `height` | Reflow menu or idle play layout, retaining live decision documents; 1280×768–3840×2160 |
| `set_audio` | Optional `music`, `sound` booleans | Update `EditObj.IntroSoundOn`/`SoundOn`, persist through the original preference writer, and return the current audio state |
| `dialog_action` | `dialog_id`, `button`, optional `text` / `values` | Answer exactly the active native dialog |

`ui_input` uses original canvas pixel coordinates:

- `click`: `x`, `y`, `button` (1 left, 2 right).
- `drag`: click fields plus `to_x`, `to_y`; an atomic down/move/up gesture, replayed on release.
- `move`: `x`, `y` for hover; isolated backends also synchronize their private X cursor for edge scrolling.
- `center`: hex coordinates `x`, `y`; center the original map through its camera helper without changing selection or simulation state. Used by native minimap and strategic-map clicks.
- `pan`: `dx`, `dy` (-1, 0 or 1). Directly drives the original map keyboard controller and composes one frame per request.
- `zoom` (alias `wheel`): `delta` (-1 or 1), optional `x`, `y` anchor. Directly drives the original map zoom button path; the anchor keeps the cursor's hex centered.
- `wheel`: legacy alias of `zoom`; `x`, `y` and `delta` are accepted.
- `key`: Windows virtual `key` (8–255), optional boolean `pressed`, optional one-character `text`. Omitting `pressed` sends both down/up. True/false preserve held-key semantics.
- `text`: `text`, at most 256 characters, sent through original KeyPress handlers.

Supported system identifiers: `movement`, `battles`, `recruitment`, `construction`, `research`, `councils`, `decisions`, `leaders`, `diplomacy`, `espionage`. Shortcuts depend on original screen/selection state. Research opens the original tech tree; other research allocation flows remain accessible through original council screens. Espionage enters the original stratagem screen.

Pointer/UI actions require a displayed `frame_id`. `center`, `pan`, `zoom`/`wheel`, and hover `move` are presentation input: they are validated against the live context and map rectangle instead of a frame ticket, and are permitted in read-only sessions. The last 128 frame tickets tolerate animation-only bitmap changes while requiring matching action revision, context, screen, control layout, map viewport, zoom, and selection. A changed target produces `stale_frame`. Wrong save/round/player or moved formations cause `stale_context`. The last 256 operation results/errors are retained per process; duplicate IDs with the same request return the prior result, and changed arguments produce `operation_conflict`. Request IDs are excluded from the fingerprint. Fingerprints currently preserve JSON member order. Never invent a new operation ID to blindly retry an uncertain order: inspect `get_operation` and the game first. Cache is in memory and does not survive restart.

Movement returns `moved` only if the formation's coordinates actually changed; `pending` means the original order remains active and may need further original UI interaction; `rejected` means no movement occurred. `applied` for generic UI input means handlers were invoked, not proof that a gameplay transaction completed. Inspect the resulting original screen/state.

## Native dialogs and scheduling

Descriptors have `dialog_id`, `kind`, and `title`. Message/input dialogs contain `prompt`, `default`, and buttons; file dialogs contain `directory`, `filename`, `filter`, and `save`. Standard button IDs follow VB results: OK=1, Cancel=2, Abort=3, Retry=4, Ignore=5, Yes=6, No=7. Input/file answers use `text` with button 1. Choice dialogs contain `prompt`, `choices: [{id, text}]`, and Create/Cancel buttons; button 1 sends the selected choice ID in `text`. The blueprint picker validates that ID against the original available model-type list. Generic forms contain control IDs/types; responses supply edited `values` plus the button ID (or `close`). Unknown/stale dialog IDs are rejected.

The original synchronous call remains suspended while the native dialog is open. Use a **second authenticated connection** to query/answer it; the first connection may still be waiting for the originating action. Nested dialog pumping runs only on the Windows UI thread. During a dialog, other orders are rejected; the last complete canvas remains available.

Simulation queries/orders run on the original UI thread outside startup, load workers, AI/delegate work, and modal operations. Snapshots additionally require an active human play screen. During simulation, presentation queries can be serviced after the original renderer finishes a bitmap, without invoking simulation reads or recompositing concurrently. This is not a general background-safe snapshot API.

Interactive input and dialog traffic use separate queues and are drained before queries, at most one request per idle pump. Up to four clients, 32 queued requests. Requests not started within 8 seconds expire; ordinary transport waits 8.5 seconds. UI/order requests that can open a native modal wait up to 10 minutes once dispatched; Godot allows a corresponding 610-second response deadline. Input limit is 65,536 bytes before LF; response limit is 32 MiB. Authentication timeout is 5 seconds; authenticated idle connections time out after 120 seconds.

Probe responses (`get_world_summary`, `get_ui_frame`) and presentation input responses also carry `queue_ms` and `server_ms` for latency profiling. Cached gameplay results are not modified, so replaying an operation returns the same object.

Errors include `unauthorized`, `protocol_mismatch`, `invalid_request`, `invalid_argument`, `unknown_command`, `not_ready`, `busy`, `read_only`, `stale_context`, `stale_frame`, `stale_dialog`, `operation_conflict`, `order_unavailable`, `operation_failed`, `query_failed`. Arbitrary reflected methods are never exposed. Read-only sessions allow load, layout changes, and safe dialog dismissal (Cancel/No/close or a single OK acknowledgement), but reject gameplay input.

## Snapshot semantics

[examples/snapshot.json](examples/snapshot.json) is synthetic. Record only the `data` object, without credentials.

- `snapshot_id` is a capture sequence, not a simulation revision. `context` changes after load, round or player changes. `graphics_revision` invalidates presentation caches; it is not a complete domain-change journal. There are no deltas yet.
- `round` is `Data.Round`; `player_regime` is active `Data.Turn`.
- Map width/height are counts from array lengths; original fields are inclusive upper bounds. Coordinate convention is `odd-q`: odd columns are half a hex lower. Original large hex bounds are 128×96, column advance 106, row advance 96.
- Hex visibility is `visible`, `remembered`, or `unknown`. Unknown terrain is -1; remembered terrain/owner use original last-known accessors. Only visible hexes include settlement/roads/rivers.
- Roads/rivers contain six indices (-1 absent), ordered N, NE, SE, S, SW, NW. Original facings are 1–6; JSON arrays are 0–5. River manifest entries include `transparent`, six directional `sprites` or 64 mask-indexed `layer_sprites` for non-sheet types. Transparent types and explicit empty/Trans.bmp sprites must never draw fallback lines.
- Unit entries cover current-player formations on the requested map, excluding templates/off-map entries. Fields include index, name, regime, x/y, is_hq, move_ap_spent, and remaining `ap` from the original calculation. No hidden enemy units are published. The full original canvas preserves the engine's visible-enemy display.
- Regime definitions include the active player and discovered owners, with their names and colours.

Compatibility is checked by exact executable SHA-256 and assembly version. An update requires inspecting and validating its hooks; changing only the version check is insufficient.

Snapshots optionally include `contacts: [{x, y, regime}]` for non-owned formations passing the
original `CanWeSeeUnit` test. Contacts intentionally omit unit identity, strength and AP. Own
formations remain in `units`; hex terrain and sprite indices use remembered values under fog.

## Native presentation (default library host)

Connection settings include `native_ui: true` and an empty `frame_path`. Native mode rejects
`get_ui_frame` and `get_map_tiles` with `native_rendering`; clients load installed source assets
instead. `get_map_counters` is available in native mode: the original counter composition is
rasterized and cached so native tokens contain the exact silhouettes, pips and bars.
`raw_rgba: true` requests bounded local RGBA files. Optional `known_counter_assets` maps unit IDs
to opaque asset IDs or numeric generations (including JSON floating point numbers). The response
then has `partial: true`, complete visible `members`, and only changed `counters`. An empty patch
has no image file; retain matching sprites and remove units absent from `members`. Each counter
includes `asset_id`, `generation`, `rect` and `small_rect`. Clients upload changed counters once
and share their textures among views. Proton and `--compatibility-ui` set `native_ui: false`.

`get_map_preview` is the read-only generated-planet snapshot used by the explicit new-game preview
screen. It returns `available`; when true, the payload is a protocol 1 `snapshot` with
`preview: true`, `read_only: true`, original shroud-filtered hexes, no units/contacts, and the
ordinary `map`/`terrains`/`regimes` collections. Outside `RandomScreenClass2`, it returns
`available: false` and no grid. Clients may display it in an explicit preview window or after closing the setup tab, must hide it behind the open setup panel, and must never route preview clicks to order controllers. `shroud`, `fog_of_war`, and `shrouded` describe the original visibility settings; a round-zero shrouded map contains only unknown hexes and no hidden terrain, names, ownership or location data. `get_native_ui.setup_view_mode` is 101 while setup is open and 0 after its RANDOM close tab is clicked; the top RANDOM tab reopens setup.
Visible hexes include normal `map_sprites` and optional `generation_labels: [{text,type,row}]`
from the original generation scripts. `camera` and `layers` retain the original map-page zoom,
position, labels, grid and regime-colouring settings. Shrouded hexes omit these details.

`get_native_ui` returns `native`, `context`, `graphics_revision`, `state_id`, `screen`,
`canvas`, `ready`, `busy`, `writable`, `order_type`, `order_target_button`, `hud`, `music`,
`audio`, `panels` and `rendering`. `canvas` is the original logical screen size; panel and
control rectangles use those pixels. `audio` carries the original `music`, `sound`, `volume`
and `volume2` preferences. `hud.layers` mirrors the original map-layer switches (`units`,
`labels`, `grid`, `regime_colors`, `logistics` mode 1–5, `logistics_range`, `hide_ap`) and
`hud.selected_hex` is authoritative UI selection. The target button respects the original
left/right order preference.

Each panel has an original layout `position`, `size`, window `order`, `kind` (`window` or
`screen`), retained drawing commands in `texts`, and `controls`. A cinematic screen's UDS
window is marked `duplicate: true` because the same paper/text is already in the screen's
semantic commands; clients should skip its backdrop while still creating its controls. A
button with `native_button: true` cannot be composed by the original renderer on the current
fallback page (notably `screen:continue`) and must be drawn by the client. A screen panel with
`composed_fallback: true` omits redundant `texts` because `get_cinematic_frame` supplies that
artwork; its window panels remain semantic. Drawing commands contain
text/font metadata (including the width measured by the original renderer), simple coloured
shapes, or a relative `image_path` and source/destination rectangles. These are semantic drawing
instructions. Composed portraits and flags that exist only as temporary bitmaps are cached as
PNG under `graphics/segodot-cache/` and referenced like source assets; the cache is bounded. All
paths must be resolved beneath the configured asset directory. Commands and controls are retained
until their descriptor changes. Paint-time controller layout is captured with raster drawing
suppressed. Source assets, counters and portraits still compose temporary pixels; unsupported
cinematics retain an original composed-frame fallback.

Overview artwork may batch adjacent rectangle/line commands as `primitives` and a `palette`.
Each primitive is `[kind, x, y, width, height, line_width, palette_index]`, where kind 0 is a
filled rectangle, 1 an outline rectangle and 2 a line (width/height are its endpoint delta).
The palette contains the original RGBA arrays; primitive order is unchanged. Content widgets
consume `art` directly without a duplicate `texts` array. Other widget artwork remains individual
commands so document sliders can split their original hit-region artwork.

`cinematic_page` describes the current Dynamic Vidcom `page`, `timer_active` and `timer_ms`.
Short timed pages are animation frames and advance through the original controller timer;
clients poll faster while that timer is active. Terrain-badge hints marked `terrain_details`
contain the original multiline modifier table, displayed in a fixed, scrollable native panel.

Controls have opaque `id`, `type`, `label`, `description`, `enabled`, `source` and `rect` fields.
Types currently include button, checkbox, list, matrix, slider, uds, content and passive hint. A `uds` document includes `content_height`, `scroll_y`, resolved `uds_captions`, and `uds_controls` (each with original `hit`, rectangle, type, key, limits/value or checked state). Lists
include `rows`, `selected`, `art`, `item_size`, `top_item`, `header` and `visible_rows` so the
original painted table can stay visible while native clicks map to controller rows. Matrices
include `rows` and `columns`; sliders include `min`, `max`, `step`, `value`; checkboxes include
`checked`. `art` carries optional source drawing commands for a control. Captionless controller
buttons stay interactive. Passive hints must never become actionable buttons.

`native_action` requires a unique `operation_id` and current `context`. Supported kinds:

- `key`: Windows virtual `key`, `pressed`, optional single-character `text`.
- `hex`: map `x`, `y`, `button` (1 left, 2 right), current `state_id`.
- `click`: opaque control `target`, current `state_id`.
- `select`: list `target`, zero-based `row`, current `state_id`.
- `cell`: matrix `target`, zero-based `row`/`column`, current `state_id`.
- `value`: slider `target`, integer `value`, current `state_id`.
- `scroll`: painted-list `target`, integer `delta` or `top_item`; changes the viewport without selecting a row.
- `uds`: document `target`, original `hit`, `scroll_y`, optional integer slider `value`, current `state_id`. A matching opaque `control_token` also permits a retained document across unrelated descriptor revisions; a replaced document is rejected.
- `system`: existing system ID in `system`, current `state_id`.
- `save`: opens the native file dialog and invokes the original serializer.

Actions return `status`, `context`, `graphics_revision` and refreshed `ui`. Screen control IDs
are valid only for the displayed state; stale controls produce `stale_ui`. Context, read-only,
busy, operation-conflict and replay protections apply as for existing workspace actions. Keys
are allowed across descriptor changes, but still require the current context. Original
controllers determine order legality and costs; a native hex click scopes a coordinate override
to that one controller call without moving the legacy camera.
Ordinary moves may request `include_move_presentation: true` with `known_counter_assets`;
their response bundles the refreshed `snapshot` and counter patch. Clients can fall back to
normal reads if optional presentation data is absent. Welcome-menu Quit returns
`ui.quit_requested: true` before the host closes its connection.

Move requests can also supply numeric `known_snapshot_id`. If that exact base remains cached
and its context/map matches, the bundled `snapshot` has `type: "world_delta"`,
`base_snapshot_id`, complete current metadata/units/contacts, and `hex_changes` in place of
`hexes`. Each change has `x`, `y`, a `set` dictionary of replacement fields and a `remove`
list. Fields removed by visibility changes must be deleted. Clients validate updates against
the base and retain unchanged hexes; a missing/mismatched base requires a full `get_snapshot`.
Older clients or evicted bases receive an ordinary full snapshot. The host retains at most
three bases and 65,536 hexes in total. Full snapshot road/river arrays are copied from the
simulation so later construction cannot mutate a retained base.

`get_runtime_info` includes diagnostic `table_queries` and `table_parsed_cells`. Native table
acceleration caches parsing of immutable cell strings, with current cell references checked
on each read. It does not cache gameplay query results. Original row allocation/copy semantics
are retained. `SEGODOT_ORIGINAL_TABLES=1` disables both table optimizations for comparison.

`rendering` counters report suppressed compositions/map paints/hex rasters/Graphics draws and
controller layout passes. `frame_stream` is false in native mode. This does not mean the assembly
has no System.Drawing allocations, font measurements or startup asset caches.

Own units additionally include `sprite_path`, relative to installed graphics. Visible enemy
contacts include `index`, `spotted` and `identified`; when `identified` is true they also carry
`name`, `is_hq` and `sprite_path`, so a known enemy uses its real counter instead of `?`. Visible
locations include `is_city`. Names/city markers and transport are restricted to currently visible
hexes; remembered terrain/ownership remain fog-filtered. Known-owner regime definitions contain
their names and colours. Hex entries include `logistics` when a logistics layer is active. Native
map rendering uses these fields for units, labels, hex grid, regime tinting and logistics values.

Native presentation additions (2026-10-23): snapshots include optional `camera: [corner_x, corner_y, original_zoom]` for initial view parity. Native `click` actions accept optional integer `offset_x`/`offset_y` within the displayed target rectangle; the host validates both bounds before dispatching the original pointer handler. Large strategic/target map hit regions use these offsets instead of treating every click as a centre click. Overview artwork can contain `native_map` with the original staggered square-cell `grid`, and image commands can include a 25-element GDI `color_matrix`, applied by Godot.

Counter atlas membership matches exactly the snapshot’s own units and visible contacts, including unidentified contacts rendered with the original recon-limited artwork. Transported enemy units are excluded as they are from `contacts`; artwork does not add identification fields.

Native responsiveness additions (2026-10-24):

- `get_native_ui` includes monotonic `ui_serial` within `ui_session`. Clients discard older
  responses from the same session when input and presentation requests overlap.
- Selection-only hex clicks, key releases and map/navigation hotkeys retain the world
  `graphics_revision`. Descriptor `state_id` still changes with controls. Actions that can
  mutate the simulation continue to invalidate world/counter graphics.
- Ordinary single-unit move mode can provide `movement_field: {id, cells}`. Each cell is
  `[x, y, original_cost, predecessor_x, predecessor_y, shade_index]`; negative predecessor
  coordinates end the trace. This is the original `TempValue`/`TempCameFrom` field, cached
  until the order/unit/world changes. Special/group orders retain `hover_hex`. Actual movement
  always goes through the original controller. The render manifest provides `arrow_sheet`,
  49 `arrow_cells` (destination/origin facings from -1 through 5), and `movement_shades`.
- `native_action` optionally accepts `audio_after` and `audio_epoch` and returns `audio_events`.
  Audio polling remains available independently. Sequence/epoch deduplication prevents a late
  poll from replaying an effect already delivered with an action.
- Known hexes include `logistics_overlay` when an LIS layer is active: seven directional/centre
  routes with original fourth-root line widths, capacity, points, bottleneck percentages,
  RGBA colours, organic dotted widths/colours, asset preview widths, and centre labels. Modes
  are available/used/initial/bottleneck/preview (1–5). Unknown hexes omit this presentation.
  These are original simulation values; the native renderer does not calculate supply.

Native static Vidcom pages can set `native_cinematic: true` in `get_native_ui`. Their existing
semantic screen panel then contains the installed scene image/layers, paper, frames and text,
plus the original click regions. Clients render it as ordinary native art and stop cinematic
frame polling. File-stream-loaded source images and cloned/cropped layers retain their source
identity. Scenes with an unsupported image transform continue to use `get_cinematic_frame`;
`native_cinematic` is a capability for the current page, not a promise about every event.
Text commands include `font_px` to distinguish GDI fonts specified in pixels from points.
The manifest's `fonts` records original font family, size, units and style for comparison.

Native history and map detail additions:

- `get_native_history` requires the original history screen and accepts `last_frame_id`.
  It returns conditional `unchanged`, `frame_id`, original `step`/`steps`/`playing`, observer,
  focus/camera, known regimes, historical owners, bounded local RGBA atlases and counter-token source regions. The first
  response in a history context includes an observer-filtered base `world` and manifest.
  Ownership/force/depth come from the original history matrices, never live AI formations.
  A matching previous `last_frame_id` permits changed owner rows only (`owners_full: false`).
  New readers receive all owner rows (`owners_full: true`); unchanged history bypasses grid scans.
  Safe original playback controls remain available during AI processing; normal orders stay gated.
- Native map hexes may carry `operational_logistics`, `zone`, `small_label`/type and ordered
  `map_sprites` source regions/tints. Own formations include their original `stack_order`.
- Counter asset IDs identify a generation and visible membership; clients must treat them as
  opaque, retain existing sprites until replacement, and reject a stale `selected_unit` style.
  Unchanged assets reuse their bounded local RGBA file and GPU texture.

## Frontend planned orders and save metadata

`get_movement_preview` is an interactive query: it enters and restores the original
M/S movement controller without executing a move. It requires a writable session,
an idle human map, current `context`, `unit`, stable `unit_key`, `origin_x`,
`origin_y`, `map`, destination `x`/`y`, `mode` (`normal` or `strategic`), and optional
`stop_near_enemies` (default true). No operation ID is required for this query.

`planned_move_step` accepts the same arguments plus a replay-safe `operation_id`.
For normal movement, optional `step_x`/`step_y` select the next adjacent cell from
a previously returned path; the engine still revalidates actual AP and legality.
Without a cached step it recomputes the original route. Strategic movement uses
the original capacity prediction and S-order targeting. Main map only; owned,
deployed, non-transported formations only. No planned attacks.

Both return `status` (`ready`, `moved`, `arrived`, `waiting`, `blocked`), `reason`,
identity, actual `x`/`y`, `path` as `[x,y,cumulativeAP]` cells, `cost`, current `ap`,
actual `ap_spent`, `available_capacity`, `required_capacity` and `context`.
Unavailable costs/capacities are -1. Strategic paths are empty. Hidden or hostile
routes are not exported. Mutation replies include current UI/graphics revision.

`get_frontend_state` returns `scope`, `campaign`, `round`, `context`, opaque active
player `state` and `storage_error`. `set_frontend_state` requires `context`,
`operation_id`, matching `scope` and a dictionary `state`. It updates frontend
metadata only and is allowed in read-only simulation sessions. Paired original serialization/compression
hooks write metadata to a versioned `<save>.se1.segodot.json` sidecar,
matched to exact saved bytes by SHA-256. State is isolated by original regime ID.
Neither command modifies the original game save format. Individual frontend
payloads stay below 58 KiB; loaded sidecars are limited to 1 MiB.

Owned/allied visible `get_hex_details` replies include `logistics.connections`,
with direction 0–5 (original directional order) and 6 (centre), and original
`current`, `used`, `initial`, `preview` point values. Unavailable values are null.
Preview is returned only while the original Preview layer is active; stale
scratch arrays are not presented as a fresh forecast. This does not run a new
hypothetical logistics simulation.

All game-save entry points use the configured `save_dir` by default. Every
completed `.se1` serialization/compression pair writes its companion, even with
empty frontend state. Load-time recompression is excluded. `get_native_ui`
includes `frontend_storage_error` (empty on success) so companion failures remain
visible for original Save controls and autosaves.

### Advisory movement and management queries

`get_unit_guidance` takes current `context`, `unit` and stable `unit_key`, and
returns origin/map, actual troop terrain factors and optional assigned-HQ power
cells `[x,y,power]`. Cells exclude unknown terrain. This read-only query accepts
active movement mode and uses the original hypothetical HQ-power routine while
restoring all scratch coordinates. It is not a movement or combat predictor.

`get_management_catalog` takes current `context` and returns player-owned
`entries` (kind/ID/name/summary/description/facts/links), context and opaque
`graphics_revision`. Kinds: leader, model, zone, asset, research, council, card.
Catalog entity IDs are opaque within their kind: undesigned model types use
negative IDs derived from the model type to avoid merging blank original model
IDs. They are not engine command arguments. Null numeric fields mean unavailable. Map links include map and known coordinates;
unit links are re-resolved against the current own-formation snapshot. No complete
multi-regime table or hidden model design stat is exposed. Both queries require
an idle human turn and remain available in read-only sessions.

Own unit snapshots additionally expose `guard`, `hq_power` (nullable), `ammo` and
`ammo_capacity`. These are original values; Guard is not a frontend plan flag.

`get_unit_guidance` also returns `entrenchment.current` and destination
`entrenchment.cells` (`[x,y,level]`), filtered to currently visible hexes because
city terrain affects the result. All predictor scratch positions are restored.
For Shadow Empire, nullable `fuel` has `kind: "items"` and an `items` array.
Each item exposes its ID/name, carried `available` stock and `by_steps` forecasts
for 0–250 route hexes. Each forecast is `[mean, min, max, queued_min, queued_max]`;
normal movement rounds per subformation per route, queued movement rounds per
single-hex execution. Optional `forecast_steps` (0–9000) requests the same bounds
for a longer waypoint; each item returns `forecast_steps` and `forecast`.
The calculation uses original RuleVar[407] item-consumption fields, including
air's original divisor, and never consumes RNG or changes stocks.
Legacy scenarios without item fuel instead return `available`, `by_ap` (0–100),
and `forecast_ap`/`forecast_required` for optional `forecast_ap` (0–9000).
These are advisory estimates that exclude future resupply. Strategic deployment
uses its original logistics controller separately.

Native UI states include `battle_animation_active`. Poll at about 50 ms while it
is true and return to the ordinary idle interval afterward. The combat timer
keeps original progression; only its mistaken position-as-ID removal and final
art restoration are corrected. A clean combat-buffer restore replaces retained
commands so an ended explosion cannot survive in cached panel artwork.

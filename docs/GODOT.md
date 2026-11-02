# Godot project guide

Open `segodot/project.godot` in the standard Godot 4.7 editor. The project uses
GDScript, the GL Compatibility renderer and installed game assets. Godot .NET and
export templates are not needed to run from source.

## Scene structure

`scenes/main.tscn` loads `scripts/frontend.gd`, which selects the native controller
or the compatibility controller from the session configuration.

The native controller (`scripts/native_main.gd`) instantiates
`scenes/native_frontend.tscn`. This editable scene contains:

```text
NativeFrontend
├── Background
├── Map                         hex_map.gd
│   └── Minimap                 minimap.gd
├── Cinematic                   optional composed artwork
├── Hud                         native_hud.gd
├── Toast
├── StrategicMap                strategic_map.gd
├── Dialogs                     native_dialog.gd
├── Audio                       audio_manager.gd
├── Reports                     battle_reports.gd
├── PreviewButton
├── Preview                     ui/planet_preview.tscn
├── InlineShroud
└── GenerationProgress          ui/generation_progress.tscn
```

Use the editor to change fixed node geometry, colors, margins, containers and text.
The preview and progress scenes have small scripts with typed `@onready` references
to unique nodes. Keep the nodes named `Map`, `Shroud`, `Title` and `Detail` when
editing those scenes, or update the corresponding references.

The optional usability controller attaches independent planner, shortcut, help and
capture services. Resizable information windows share
`scenes/ui/usability_window.tscn`; its `%Content` container hosts data-driven panes.
See [SETTINGS.md](SETTINGS.md) for frontend settings and
[protocol/README.md](../protocol/README.md#frontend-planned-orders-and-save-metadata)
for save sidecars.

Original HUD panels, UDS documents and modal forms are constructed dynamically.
Their geometry and available controls come from the original engine, rather than
a fixed scene. Keep this distinction when extending the interface: fixed frontend
UI belongs in scenes; original documents use their supplied descriptors.

## Responsibilities

| Module | Responsibility |
| --- | --- |
| `native_main.gd` | Session coordination, screen transitions, polling, action queues and local shortcuts. |
| `bridge_client.gd` | Authenticated NDJSON transport, request IDs and timeouts. It does not interpret gameplay. |
| `engine_host.gd` | Start or reuse the Python-supervised host; stop only an owned launcher. |
| `world_snapshot.gd` | Validate snapshots and deltas; maintain fog-filtered presentation data. |
| `hex_map.gd` | Shared map/camera, picking and retained overlay layers. Exported presentation options are visible in the inspector. |
| `terrain_renderer.gd`, `shaders/` | GPU terrain composition, asset resolution and image transforms. |
| `map_assets.gd`, `map_chunk.gd` | Cached sheets/counter atlases and retained per-chunk drawing. |
| `native_hud.gd`, `native_art.gd` | Original panel layout, fonts, drawing commands and native hit targets. |
| `native_uds.gd`, `native_uds_slider.gd` | Scrollable engine documents, original button regions and editable sliders. |
| `native_dialog.gd` | Translate original synchronous prompts into Godot dialogs. |
| `planet_preview.gd`, `generation_progress.gd` | Fixed new-game UI with no simulation or visibility logic. |
| `minimap.gd`, `strategic_map.gd` | Local overview windows using the shared map renderer. |
| `launcher_settings.gd`, `frontend_settings.gd` | Shared settings file and preferences controls. |
| `main.gd`, `game_workspace.gd`, `shared_frames.gd` | Explicit compatibility frontend and original bitmap display/input. |

The C# host and bridge under `host/` and `bridge/` call the installed engine. They
supply filtered worlds, original control identities and presentation metadata.
Gameplay orders remain authoritative there. The [protocol](../protocol/README.md)
describes the wire format.

## Common changes

### Restyle generation progress

Open `scenes/ui/generation_progress.tscn`, change the panel or its containers, and
run the project. `generation_progress.gd` only updates the title/detail and shows
the overlay. The root continues to block input during synchronous generation.

### Add a frontend control

1. Add a Button to `scenes/native_frontend.tscn` or an instanced UI scene.
2. Connect its signal in the owning component, or in `native_main.gd` when it coordinates multiple views.
3. For local presentation changes, update the Godot view. For gameplay actions, use the controller's existing action queue and current engine context; do not write directly to snapshots.
4. Keep widgets outside the map's camera-transformed overlay nodes so they stay fixed on screen.

### Add a map overlay

Use the fog-filtered fields in `WorldSnapshot`; add protocol fields in the bridge
first if needed. Draw world-space geometry through the retained chunk/layer system.
Keep camera panning and zooming separate from rebuilding geometry. The same map
renderer is used by play, previews and overviews; account for their layer options
and read-only behavior.

### Add a setting

Update the Python defaults in `tools/settings.py`, the GDScript reader in
`launcher_settings.gd`, and the original-engine SEGODOT preferences descriptor if
the setting should appear there. `native_main.gd` applies frontend changes. Keep
writes compatible with unknown settings and comments; settings tests cover both
readers.

## Conventions

Use tabs, explicit function return types, typed signals and typed collections
where element types are known. GDScript formatting is enforced by `gdformat` from
`requirements-dev.txt`; run `make format` and `make lint` before submitting changes.
Keep signals near the top, followed by constants, exported properties, state and
`@onready` references. Use named callbacks for behavior that needs explanation or
reuse; short, local signal adapters can remain lambdas.

Prefer composition and scenes over inheritance for UI reuse. Use containers for
fixed forms and anchored controls for full-viewport layers. Engine coordinates,
unit IDs, visibility and document tokens are data contracts, not presentation
choices: preserve them when modifying widgets. Tests may instantiate the native
controller without a live bridge, so `_build_ui()` must remain usable independently
of authentication.

# Development and release checks

Complete the dependency setup in [INSTALL.md](INSTALL.md) first, including
Godot 4.7+. Development commands below run from the repository root. Existing game
files are not needed for the synthetic Godot tests; the assembly differential tests
require an installed game and Mono and skip when their prerequisites are
unavailable.

## Tools and offline checks

```bash
python3 -m venv .venv
. .venv/bin/activate
python3 -m pip install -r requirements-dev.txt

make format       # consistent GDScript and Python formatting
make lint         # formatting and GDScript lint checks
make test         # import, synthetic Godot checks and Python/differential tests
make test-gpu     # real shader/pixel checks through Xvfb
```

`make test` invokes the headless renderer; it cannot validate pixels. The separate
GPU test needs Xvfb and a working OpenGL driver, including software Mesa. Test
reports distinguish skipped live tests from executed checks.
The resource check explicitly loads every script and scene: editor import alone
can exit successfully even when a script fails to compile.

For an offline map fixture:

```bash
godot --path segodot -- --snapshot "$PWD/protocol/examples/snapshot.json"
```

The bridge contract is documented in [protocol/README.md](../protocol/README.md).

## Live tests

Use an isolated runtime, configuration and save directory. Tests with
`--exercise-writes` issue real game actions and must only use a disposable copy.
The launcher itself copies loaded saves before the original loader sees them.

Start a host in one terminal:

```bash
python3 tools/launch.py --game-only \
  --runtime-dir .local/testing --port 19785 \
  --config .local/testing/settings.toml --save-dir .local/testing/saves \
  --save "/path/to/disposable-save.se1"
```

Run the integration suite in another:

```bash
python3 tests/test_native_live.py --connection .local/testing/connection.json \
  --exercise-writes -v
```

Some checks need a mature save with logistics routes, available reports and
stratagems. They are not all appropriate for an empty first turn.

For a complete new-game mouse test, restart the disposable host **without**
`--save`, then run:

```bash
xvfb-run -a -s '-screen 0 1920x1080x24' godot --path segodot \
  --script res://tests/test_new_game_flow.gd -- \
  --managed-engine --connection "$PWD/.local/testing/connection.json"
```

Other focused scripts in `segodot/tests/` require specific screen state:

| Script | Starting state |
| --- | --- |
| `test_native_menu.gd` | Fresh welcome menu; `--quit-menu` also exercises Quit. |
| `test_native_preview.gd` | Generated planet on the setup screen. |
| `test_native_start.gd` | First human turn with an open decision; checks ultrawide resizing. |
| `test_native_decision.gd` | Pending Zone Orders; `--confirm-orders` executes the decision. |
| `test_native_session.gd` | Playable human turn with available management features. |

All live Godot scripts take `-- --managed-engine --connection /absolute/path/to/connection.json`.
They produce local artifacts under `.local/`. Keep the original installation and
user save directories out of test output paths.

## Build and compare the engine

The normal launcher builds automatically. To build manually against a staged copy:

```bash
python3 tools/launch.py --prepare-only
bash tools/build_host.sh
# Compile the injected bridge against an installed or copied assembly:
SHADOW_EMPIRE_DIR="/path/to/Shadow Empire" bash tools/build_bridge.sh
```

`tools/build_host.sh` defaults to `.local/game/` and refuses the common installed
Steam paths. Override `SHADOW_EMPIRE_DIR` only with a copied game directory when
building the host: it stages its executable there.

The optional comparison backend builds `tools/proton/Program.cs`, loads the same
bridge and starts the original Windows executable in a copied prefix:

```bash
python3 tools/launch.py --engine proton --private-display \
  --runtime-dir .local/oracle --port 19786 --save "/path/to/disposable-save.se1"
```

Do not run a second launcher on the same runtime or port. Closing Godot or the
launcher stops only its owned processes. Library mode unsets DISPLAY and
WAYLAND_DISPLAY for the engine; Godot still uses the selected frontend display.

Diagnostic switches retain original implementation paths for comparisons:
`SEGODOT_ORIGINAL_TABLES`, `SEGODOT_ORIGINAL_LITERALS`, `SEGODOT_ORIGINAL_SEARCH`,
`SEGODOT_ORIGINAL_DOCUMENTS`, and `SEGODOT_ORIGINAL_BLITS` (set to `1`). Benchmarks
and session comparison tools live under `tools/`.

## Prepare a source release

SEGodot releases are Linux-first source distributions. Godot exports alone are not a
standalone distribution: the Python launcher, Mono host sources and installed
game remain required alongside the Godot project.

1. Update `VERSION`, `config/version` in `segodot/project.godot`, and
   `CHANGELOG.md` together.
2. Run `make lint`, `make test`, `make test-gpu` and the relevant live suites above.
3. Run `make release`, or `python3 tools/release.py` after completed checks.
4. Extract the resulting `dist/segodot-<version>-source.tar.gz` into an empty directory; run the [installation setup](INSTALL.md) and a welcome-menu/new-game smoke test there.
5. Review the archive and its `.sha256` file, release notes, supported game hash and known limitations before tagging or uploading.

If you add a public page under `docs/`, add it to `PUBLIC_DOCS` in
`tools/release.py`; public screenshots belong under `docs/images/` and are packaged
automatically. Packages intentionally omit internal planning notes.

The packaging allowlist includes authored source, scenes, shaders, UIDs,
public documentation, public screenshots and the synthetic protocol fixture. It
excludes installed game files, `.local/`, Godot imports, caches, saves, dependency
binaries, runtime credentials and internal planning notes. `SOURCE_DATE_EPOCH`
controls archive timestamps for reproducible builds. Packaging does not create a
tag or publish a release.

Planner-specific live checks accept campaign coordinates explicitly:

```bash
python3 tests/exercise_planned_orders.py \
  --connection .local/testing/connection.json --output .local/planner-checks \
  --unit UNIT_INDEX --normal-target X Y \
  --waiting-strategic-target X Y --ready-strategic-target X Y
```

Choose an owned deployed formation, a reachable normal destination, a strategic
hex with insufficient capacity and one with sufficient capacity. This moves the
formation and performs an original Save/Load roundtrip into the output directory.
`--end-turn` also exercises the next real human turn.

The frontend/transport integration exercise additionally checks notify-only
previews, interruption, ordered waypoints and the strategic setting switch:

```bash
godot --headless --path segodot \
  --script res://tests/exercise_planned_frontend.gd -- \
  --exercise-writes --connection "$PWD/.local/testing/connection.json" \
  --unit UNIT_INDEX --waypoint1 X,Y --waypoint2 X,Y --strategic X,Y
```

Use a fresh disposable save before each exercise; targets must match its position,
AP and known friendly terrain. The frontend exercise restores its temporary TOML
changes. Add `--save /absolute/path/to/test.se1` to also verify that a queued
Save captures edits made during an older metadata update. See the
[Godot project guide](GODOT.md#common-changes) for the frontend services and
extension points.

For save integration, start a fresh disposable native session with its own
`--save-dir` and run:

```bash
python3 tests/exercise_save_storage.py \
  --connection .local/testing/connection.json --output .local/save-checks --autosave
```

This checks Ctrl+S's save command, the original Save button, configurable defaults,
empty companions, overwrite, explicit destinations, error reporting and reload.
`--autosave` ends the turn to exercise the original autosave controller.

To check the original welcome-menu loading path, start a separate disposable host
without `--save`, then load a disposable copy with nonempty active-player companion
data (for example `original-button.se1` from the save exercise):

```bash
python3 tests/exercise_menu_load.py \
  --connection .local/testing/connection.json \
  --save /absolute/path/to/disposable-save.se1 --output .local/menu-load-checks
```

This verifies companion restoration, a subsequent Save roundtrip, and that the
input save and companion remain unchanged.

# SEGodot

Godot front-end implementation for Shadow Empire.

## Default paths

These assume a Linux Steam installation. Adjust the library or Proton prefix when
your setup differs.

- Game installation: `$HOME/.steam/steam/steamapps/common/Shadow Empire`
- Saved games (Proton prefix): `$HOME/.steam/steam/steamapps/compatdata/1154840/pfx/drive_c/users/steamuser/Documents/My Games/Shadow Empire`
- SEGodot settings: `$HOME/.segodot/settings.toml`
- SEGodot saves: `$HOME/.segodot/saves`
- Runtime staging and logs: `.local/` (git-ignored, created by the launcher)

`steamuser` is Proton's fixed Windows user, not the Linux account name. Override the
game directory with `SHADOW_EMPIRE_DIR`, `--game-dir`, or `[paths].game_dir`.

## Working notes

SEGodot loads private copies of saves; do not modify the installed game or the
user's save directory during tests. See `docs/DEVELOPMENT.md` for setup, test and
release checks.

Back up user saves before live tests. Never point `--save-dir` at the real save
folder for a write-enabled session; use a disposable runtime and save directory.
Save, Ctrl+S and autosaves write to the configured save directory, so do not
commit `.se1` files or their `.segodot.json` companions.

Do not commit ignored runtime files, installed game assets, saves, credentials or
dependency binaries.

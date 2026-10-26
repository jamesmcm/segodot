"""Persistent, versioned launcher/frontend settings. No Wine prefix is required."""

import json
import os
from pathlib import Path
import tempfile
import tomllib

DEFAULT_PATH = Path.home() / ".segodot/settings.toml"


def load(path=DEFAULT_PATH):
    path = Path(path).expanduser()
    if not path.exists():
        return {}
    with path.open("rb") as stream:
        return tomllib.load(stream)


def save(path, data):
    path = Path(path).expanduser()
    path.parent.mkdir(parents=True, exist_ok=True)
    lines = ["# SEGodot launcher and native UI settings. Paths may use ~.", ""]
    for section, values in data.items():
        if not isinstance(values, dict):
            continue
        lines.append(f"[{section}]")
        for key, value in values.items():
            if isinstance(value, bool):
                encoded = str(value).lower()
            elif isinstance(value, (int, float)):
                encoded = str(value)
            else:
                encoded = json.dumps(str(value), ensure_ascii=False)
            lines.append(f"{key} = {encoded}")
        lines.append("")
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as stream:
        temporary = stream.name
        stream.write("\n".join(lines))
    os.replace(temporary, path)


def configure(args):
    data = load(args.config)
    paths = data.setdefault("paths", {})
    ui = data.setdefault("ui", {})
    defaults = {
        "game_dir": str(Path.home() / ".steam/steam/steamapps/common/Shadow Empire"),
        "save_dir": str(Path.home() / ".segodot/saves"),
        "terrain_mod_dir": str(Path.home() / "dastacticterrain"),
    }
    for key, fallback in defaults.items():
        value = getattr(args, key, None) or paths.get(key) or fallback
        value = Path(value).expanduser().resolve()
        setattr(args, key, value)
        paths[key] = str(value)
    ui.setdefault("scale", 1.0)
    ui.setdefault("terrain_icons", False)
    ui.setdefault("wasd_pan", False)
    args.config = args.config.expanduser().resolve()
    args.save_dir.mkdir(parents=True, exist_ok=True)
    save(args.config, data)

#!/usr/bin/env python3
"""Install or remove a Linux desktop application entry for SEGodot."""

import argparse
from pathlib import Path
import shlex
import sys

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_OUTPUT = Path.home() / ".local/share/applications/segodot.desktop"


def render_desktop_entry(root, python_exe, godot=None):
    launch = Path(root).resolve() / "tools/launch.py"
    icon = Path(root).resolve() / "segodot/icon.svg"
    command = [str(python_exe), str(launch)]
    if godot:
        command.extend(["--godot", str(godot)])
    exec_line = " ".join(shlex.quote(part) for part in command)
    return "\n".join(
        [
            "[Desktop Entry]",
            "Type=Application",
            "Name=SEGodot (Shadow Empire)",
            "Comment=Native Linux Godot frontend for Shadow Empire",
            f"Exec={exec_line}",
            f"Path={Path(root).resolve()}",
            f"Icon={icon}",
            "Terminal=false",
            "Categories=Game;StrategyGame;",
            "",
        ]
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--godot", type=str, help="Explicit Godot 4.7+ executable path")
    parser.add_argument(
        "--uninstall", action="store_true", help="Remove the installed desktop entry"
    )
    args = parser.parse_args()
    target = args.output.expanduser().resolve()
    if args.uninstall:
        if target.exists():
            target.unlink()
            print(f"Removed {target}")
        else:
            print(f"No desktop entry found at {target}")
        return 0
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(render_desktop_entry(ROOT, sys.executable, godot=args.godot))
    target.chmod(0o644)
    print(f"Installed desktop entry: {target}")
    print("You can now launch SEGodot from your application menu.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

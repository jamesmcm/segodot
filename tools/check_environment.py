#!/usr/bin/env python3
"""Read-only checks for the Linux native frontend's runtime dependencies."""

import argparse
import ctypes.util
import hashlib
from pathlib import Path
import re
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--config", type=Path, default=Path.home() / ".segodot/settings.toml"
    )
    parser.add_argument("--game-dir", type=Path)
    parser.add_argument("--vb-runtime", type=Path)
    parser.add_argument("--godot", type=str)
    args = parser.parse_args()
    from discovery import (
        find_game_dir,
        find_godot,
        find_mono_vb_reference,
        find_steam_api,
        find_vb_runtime,
    )
    from settings import load

    profile = load(args.config)
    configured_game = profile.get("paths", {}).get("game_dir")
    game = (
        args.game_dir or (Path(configured_game) if configured_game else find_game_dir())
    ).expanduser()
    failures = []

    def check(ok, label, fix):
        print(f"{'OK' if ok else 'MISSING'}: {label}")
        if not ok:
            failures.append(label)
            print(f"  {fix}")

    check(sys.version_info >= (3, 11), "Python 3.11+", "Install Python 3.11 or newer.")
    godot_bin = find_godot(args.godot, profile)
    godot_available = Path(godot_bin).is_file() or bool(shutil.which(godot_bin))
    check(
        godot_available,
        f"godot ({godot_bin})",
        "Install the standard Godot 4.7+ Linux build on PATH or pass --godot PATH.",
    )
    if godot_available:
        version = subprocess.run(
            [godot_bin, "--version"], capture_output=True, text=True, check=True
        ).stdout.strip()
        match = re.match(r"(\d+)\.(\d+)", version)
        check(
            bool(match) and (int(match[1]), int(match[2])) >= (4, 7),
            f"Godot version: {version}",
            "Use the standard Godot 4.7+ build (https://godotengine.org/download/linux/).",
        )
    for name in ("mono", "mcs", "fc-match"):
        check(
            bool(shutil.which(name)),
            name,
            f"Install {name} with your distribution's package manager.",
        )
    check(
        bool(ctypes.util.find_library("gdiplus")), "libgdiplus", "Install libgdiplus."
    )
    references = find_mono_vb_reference()
    check(
        references is not None,
        f"Mono .NET Framework 4.8 reference assemblies ({references or 'not found'})",
        "Install the full Mono development package, including mcs and the 4.8 API profile (or set MONO_48_API).",
    )
    from bootstrap import ASSEMBLY_SHA256

    harmony = ROOT / "seharmony/0Harmony.dll"
    check(
        harmony.is_file()
        and hashlib.sha256(harmony.read_bytes()).hexdigest() == ASSEMBLY_SHA256,
        "Harmony 2.4.2 dependency",
        "Run python3 tools/bootstrap.py.",
    )
    executable = game / "ShadowEmpire.exe"
    check(
        executable.is_file(),
        f"Game installation: {game}",
        'Pass --game-dir "/path/to/Shadow Empire".',
    )
    if executable.is_file():
        adapter = (ROOT / "bridge/GameAdapter.cs").read_text()
        expected = re.search(r'SupportedHash = "([a-f0-9]+)"', adapter)[1]
        check(
            hashlib.sha256(executable.read_bytes()).hexdigest() == expected,
            "Supported Shadow Empire 1.32d (Steam 1.32.4) executable",
            "This preview requires the documented game build; see README.md.",
        )
    if args.vb_runtime:
        runtime = args.vb_runtime.expanduser()
        found = runtime.is_file() and all(
            not part.endswith("-api") for part in runtime.parts
        )
    else:
        found = find_vb_runtime() is not None
    check(
        found,
        "Microsoft.VisualBasic runtime implementation",
        "Install Proton in Steam, or pass --vb-runtime /path/to/an/implementation/Microsoft.VisualBasic.dll to the launcher. Mono's *-api reference DLL is not a runtime.",
    )
    steam_api = find_steam_api()
    if steam_api:
        print(f"OK: Native Steam API for optional DLC checks ({steam_api})")
    else:
        print(
            "INFO: No native 64-bit libsteam_api.so found (base game works; pass --steam-api PATH for Steam DLC)."
        )
    print(
        "\nReady for native startup."
        if not failures
        else f"\nResolve {len(failures)} missing requirement(s) before launching."
    )
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())

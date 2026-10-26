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
    args = parser.parse_args()
    from settings import load

    profile = load(args.config)
    game = (
        args.game_dir
        or Path(
            profile.get("paths", {}).get(
                "game_dir", Path.home() / ".steam/steam/steamapps/common/Shadow Empire"
            )
        )
    ).expanduser()
    failures = []

    def check(ok, label, fix):
        print(f"{'OK' if ok else 'MISSING'}: {label}")
        if not ok:
            failures.append(label)
            print(f"  {fix}")

    check(sys.version_info >= (3, 11), "Python 3.11+", "Install Python 3.11 or newer.")
    for name in ("godot", "mono", "mcs", "fc-match"):
        check(
            bool(shutil.which(name)),
            name,
            f"Install {name} with your distribution's package manager.",
        )
    if shutil.which("godot"):
        version = subprocess.run(
            ["godot", "--version"], capture_output=True, text=True, check=True
        ).stdout.strip()
        match = re.match(r"(\d+)\.(\d+)", version)
        check(
            bool(match) and (int(match[1]), int(match[2])) >= (4, 4),
            f"Godot version: {version}",
            "Use the standard Godot 4.4+ build.",
        )
    check(
        bool(ctypes.util.find_library("gdiplus")), "libgdiplus", "Install libgdiplus."
    )
    references = Path("/usr/lib/mono/4.8-api/Microsoft.VisualBasic.dll")
    check(
        references.is_file(),
        "Mono .NET Framework 4.8 reference assemblies",
        "Install the full Mono development package, including mcs and the 4.8 API profile.",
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
            "Supported Shadow Empire 1.32d executable",
            "This preview requires the documented game build; see README.md.",
        )
    if args.vb_runtime:
        runtime = args.vb_runtime.expanduser()
        found = runtime.is_file() and all(
            not part.endswith("-api") for part in runtime.parts
        )
    else:
        roots = [
            Path.home() / ".steam/steam/steamapps/common",
            Path.home() / ".local/share/Steam/steamapps/common",
        ]
        found = any(
            next(
                root.glob(
                    "Proton*/files/share/wine/mono/**/gac/Microsoft.VisualBasic/*/Microsoft.VisualBasic.dll"
                ),
                None,
            )
            for root in roots
        )
    check(
        found,
        "Microsoft.VisualBasic runtime implementation",
        "Install Proton in Steam, or pass --vb-runtime /path/to/an/implementation/Microsoft.VisualBasic.dll to the launcher. Mono's *-api reference DLL is not a runtime.",
    )
    print(
        "\nReady for native startup."
        if not failures
        else f"\nResolve {len(failures)} missing requirement(s) before launching."
    )
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())

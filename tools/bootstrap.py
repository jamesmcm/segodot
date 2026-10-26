#!/usr/bin/env python3
"""Install the pinned Harmony dependency; no game files are downloaded."""

import argparse
import hashlib
from pathlib import Path
import tempfile
import urllib.request
import zipfile

ROOT = Path(__file__).resolve().parents[1]
VERSION = "2.4.2.0"
URL = f"https://github.com/pardeike/Harmony/releases/download/v{VERSION}/Harmony-Fat.{VERSION}.zip"
SHA256 = "a5fc5f9d9640b927d786a0527faa18bf7aa776788235140c59e9b73de87a7774"
ASSEMBLY_SHA256 = "77e6901ecc606aec66c2a972782a3779e4f50c037d2d165eb7ececdd4d8f794d"


def install(archive, destination):
    """Extract only the verified .NET Framework assembly, never arbitrary ZIP paths."""
    if hashlib.sha256(archive).hexdigest() != SHA256:
        raise ValueError("Harmony archive checksum mismatch; nothing was installed.")
    with tempfile.TemporaryFile() as stream:
        stream.write(archive)
        stream.seek(0)
        with zipfile.ZipFile(stream) as package:
            assembly = package.read("net48/0Harmony.dll")
    destination.mkdir(parents=True, exist_ok=True)
    target = destination / "0Harmony.dll"
    if target.exists():
        if target.read_bytes() == assembly:
            print(f"Harmony {VERSION} is already installed at {target}")
            return
        raise ValueError(
            f"{target} already contains a different assembly; move it aside first."
        )
    with tempfile.NamedTemporaryFile(dir=destination, delete=False) as stream:
        temporary = Path(stream.name)
        stream.write(assembly)
    try:
        temporary.replace(target)
    finally:
        temporary.unlink(missing_ok=True)
    print(f"Installed Harmony {VERSION}: {target}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--archive", type=Path, help="Use an already downloaded official ZIP offline"
    )
    parser.add_argument("--destination", type=Path, default=ROOT / "seharmony")
    args = parser.parse_args()
    try:
        if args.archive:
            archive = args.archive.expanduser().read_bytes()
        else:
            print(f"Downloading Harmony {VERSION} from {URL}", flush=True)
            with urllib.request.urlopen(URL, timeout=120) as response:
                archive = response.read()
        install(archive, args.destination.expanduser().resolve())
    except (OSError, ValueError, KeyError, zipfile.BadZipFile) as error:
        raise SystemExit(str(error)) from error


if __name__ == "__main__":
    main()

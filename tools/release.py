#!/usr/bin/env python3
"""Create a source-only preview archive from an explicit source allowlist."""

import argparse
import gzip
import hashlib
import io
import os
from pathlib import Path
import re
import tarfile

ROOT = Path(__file__).resolve().parents[1]
ROOT_FILES = {
    "AGENTS.md",
    "README.md",
    "VERSION",
    "CHANGELOG.md",
    "NOTICE.md",
    "LICENSE",
    "CONTRIBUTING.md",
    ".editorconfig",
    ".gitattributes",
    ".gitignore",
    "gdlintrc",
    "requirements-dev.txt",
    "Makefile",
}
SOURCE_DIRS = {
    "bridge",
    "host",
    "segodot",
    "protocol",
    "tools",
    "tests",
    "docs",
    ".github",
}
EXTENSIONS = {
    ".cs",
    ".gd",
    ".uid",
    ".gdshader",
    ".tscn",
    ".tres",
    ".godot",
    ".svg",
    ".webp",
    ".sh",
    ".py",
    ".md",
    ".txt",
    ".toml",
    ".cfg",
    ".config",
    ".yml",
    ".yaml",
}
EXCLUDED_DIRS = {
    ".git",
    ".godot",
    ".local",
    ".venv",
    "bin",
    "obj",
    "__pycache__",
    "savedgames",
}
PUBLIC_DOCS = {
    # Keep in sync when adding tracked documentation under docs/.
    "docs/DEVELOPMENT.md",
    "docs/FEATURES.md",
    "docs/GODOT.md",
    "docs/INSTALL.md",
    "docs/MAC_SUPPORT.md",
    "docs/SETTINGS.md",
}


def source_paths(root):
    candidates = [root / name for name in ROOT_FILES]
    for directory in sorted(SOURCE_DIRS):
        base = root / directory
        if base.is_symlink():
            continue
        for current, directories, filenames in os.walk(base):
            directories[:] = sorted(
                name
                for name in directories
                if name not in EXCLUDED_DIRS and not (Path(current) / name).is_symlink()
            )
            candidates.extend(Path(current) / name for name in filenames)
    for path in sorted(candidates):
        relative = path.relative_to(root)
        if (
            path.is_symlink()
            or not path.is_file()
            or set(relative.parts) & EXCLUDED_DIRS
        ):
            continue
        if str(relative) in ROOT_FILES:
            yield path
        elif relative.parts[0] in SOURCE_DIRS and (
            path.suffix in EXTENSIONS
            or path.name == ".gitignore"
            or str(relative) == "protocol/examples/snapshot.json"
        ):
            if relative.parts[0] == "docs":
                is_public_doc = str(relative) in PUBLIC_DOCS
                is_public_image = (
                    relative.parts[1:2] == ("images",)
                    and path.suffix.lower() == ".webp"
                )
                if not (is_public_doc or is_public_image):
                    continue
            yield path


def build(root, output):
    version = (root / "VERSION").read_text().strip()
    if not re.fullmatch(r"\d+\.\d+\.\d+(?:-[a-zA-Z0-9.]+)?", version):
        raise ValueError("VERSION must contain a semantic version")
    output.mkdir(parents=True, exist_ok=True)
    archive = output / f"segodot-{version}-source.tar.gz"
    timestamp = int(os.environ.get("SOURCE_DATE_EPOCH", "0"))
    count = 0
    with (
        archive.open("wb") as stream,
        gzip.GzipFile(
            filename="", mode="wb", fileobj=stream, mtime=timestamp
        ) as compressed,
    ):
        with tarfile.open(
            fileobj=compressed, mode="w", format=tarfile.PAX_FORMAT
        ) as package:
            for path in source_paths(root):
                content = path.read_bytes()
                member = tarfile.TarInfo(
                    f"segodot-{version}/{path.relative_to(root).as_posix()}"
                )
                member.size = len(content)
                member.mode = 0o755 if path.suffix == ".sh" else 0o644
                member.mtime = timestamp
                package.addfile(member, io.BytesIO(content))
                count += 1
    checksum = hashlib.sha256(archive.read_bytes()).hexdigest()
    archive.with_name(archive.name + ".sha256").write_text(
        f"{checksum}  {archive.name}\n"
    )
    print(f"Created {archive} ({count} source files)\nSHA-256: {checksum}")
    return archive


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT / "dist")
    args = parser.parse_args()
    build(ROOT, args.output.expanduser().resolve())


if __name__ == "__main__":
    main()

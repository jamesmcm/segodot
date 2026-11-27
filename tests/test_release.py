"""Source releases must be reproducible and exclude local/proprietary files."""

import hashlib
from pathlib import Path
import sys
import tarfile
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
import bootstrap
import release


class ReleaseTests(unittest.TestCase):
    def test_archive_is_source_only_and_reproducible(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            files = {
                "VERSION": "0.1.0-alpha.1\n",
                "README.md": "Usage",
                "docs/MAC_SUPPORT.md": "Mac support investigation",
                "LICENSE": "MIT",
                "segodot/project.godot": "config_version=5",
                "segodot/scripts/example.gd": "extends Node\n",
                "segodot/scripts/example.gd.uid": "uid://example",
                "tools/proton/example.exe.config": "<configuration/>",
                "protocol/examples/snapshot.json": "{}",
                "docs/GODOT.md": "Architecture",
                "docs/images/example.webp": "synthetic image",
                "docs/PRIVATE_NOTES.md": "local notes",
                ".local/connection.json": "secret",
                ".local/game/ShadowEmpire.exe": "proprietary",
                "segodot/.godot/imported/cache.gd": "generated",
                "host/bin/debug.cs": "generated",
                "bridge/0Harmony.dll": "binary",
                "tests/real-save.se1": "private save",
                "tools/connection.json": "secret",
                "PRIVATE_NOTES.md": "local notes",
            }
            for name, text in files.items():
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(text)
            (root / "segodot/scripts/leak.gd").symlink_to(root / "PRIVATE_NOTES.md")
            (root / "segodot/private").symlink_to(
                root / ".local", target_is_directory=True
            )
            first = release.build(root, root / "dist/first")
            second = release.build(root, root / "dist/second")
            self.assertEqual(first.read_bytes(), second.read_bytes())
            with tarfile.open(first) as archive:
                names = {name.split("/", 1)[1] for name in archive.getnames()}
                expected = {
                    name
                    for name in files
                    if name in release.ROOT_FILES
                    or name in release.PUBLIC_DOCS
                    or name.startswith("docs/images/")
                    or name == "protocol/examples/snapshot.json"
                    or name.startswith(
                        (
                            "segodot/project",
                            "segodot/scripts/",
                            "tools/proton/",
                        )
                    )
                }
                self.assertEqual(names, expected)
                self.assertTrue(all(member.isfile() for member in archive.getmembers()))
                self.assertFalse(
                    {Path(name).suffix.lower() for name in names}
                    & {".exe", ".dll", ".pdb", ".se1", ".pdf"},
                    "Source archives must not contain game files or dependency binaries",
                )
            self.assertTrue(
                first.with_name(first.name + ".sha256")
                .read_text()
                .startswith(hashlib.sha256(first.read_bytes()).hexdigest())
            )

    def test_release_version_matches_godot_project(self):
        version = (ROOT / "VERSION").read_text().strip()
        self.assertIn(
            f'config/version="{version}"', (ROOT / "segodot/project.godot").read_text()
        )

    def test_unverified_dependency_archive_cannot_replace_existing_files(self):
        with tempfile.TemporaryDirectory() as directory:
            destination = Path(directory)
            target = destination / "0Harmony.dll"
            target.write_bytes(b"existing dependency")
            with self.assertRaisesRegex(ValueError, "checksum mismatch"):
                bootstrap.install(b"unverified bytes", destination)
            self.assertEqual(target.read_bytes(), b"existing dependency")


if __name__ == "__main__":
    unittest.main()

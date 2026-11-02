"""Launcher configuration is independent of the Steam compatibility prefix."""

import argparse
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
import settings


class LauncherSettingsTests(unittest.TestCase):
    def test_staging_preserves_save_pairs_and_removes_stale_companions(self):
        from launch import copy_save

        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            original = root / "original.se1"
            staged = root / "staged.se1"
            companion = Path(str(original) + ".segodot.json")
            staged_companion = Path(str(staged) + ".segodot.json")
            original.write_bytes(b"original save")
            companion.write_text('{"orders": [1]}')
            copy_save(original, staged)
            self.assertEqual(staged.read_bytes(), original.read_bytes())
            self.assertEqual(staged_companion.read_bytes(), companion.read_bytes())
            companion.unlink()
            original.write_bytes(b"another save without additions")
            copy_save(original, staged)
            self.assertFalse(staged_companion.exists())
            self.assertEqual(original.read_bytes(), b"another save without additions")

    def test_usability_switches_and_bindings_survive_launcher_configuration(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            path = root / "settings.toml"
            settings.save(
                path,
                {
                    "usability": {
                        "multi_turn_movement": True,
                        "queued_strategic_movement": False,
                        "auto_execute_plans": False,
                        "future_feature": True,
                    },
                    "shortcuts": {"engine_83": "Ctrl+J"},
                },
            )
            args = argparse.Namespace(
                config=path,
                game_dir=root / "game",
                save_dir=root / "saves",
                terrain_mod_dir=root / "mods",
            )
            settings.configure(args)
            saved = settings.load(path)
            self.assertTrue(saved["usability"]["multi_turn_movement"])
            self.assertFalse(saved["usability"]["queued_strategic_movement"])
            self.assertFalse(saved["usability"]["auto_execute_plans"])
            self.assertTrue(saved["usability"]["future_feature"])
            self.assertEqual(saved["shortcuts"]["engine_83"], "Ctrl+J")
            self.assertTrue(set(settings.USABILITY_DEFAULTS) <= set(saved["usability"]))

    def test_native_paths_and_cli_precedence_roundtrip(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            path = root / "settings.toml"
            settings.save(
                path,
                {
                    "paths": {
                        "game_dir": str(root / "game"),
                        "save_dir": str(root / "saves"),
                        "terrain_mod_dir": "~/terrain icons",
                    },
                    "ui": {"scale": 1.25, "terrain_icons": True},
                },
            )
            args = argparse.Namespace(
                config=path,
                game_dir=None,
                save_dir=root / "other saves",
                terrain_mod_dir=None,
            )
            settings.configure(args)
            self.assertEqual(args.game_dir, root / "game")
            self.assertEqual(args.save_dir, root / "other saves")
            self.assertTrue(args.save_dir.is_dir())
            self.assertEqual(args.terrain_mod_dir, Path.home() / "terrain icons")
            loaded = settings.load(path)
            self.assertEqual(loaded["paths"]["save_dir"], str(args.save_dir))
            self.assertEqual(loaded["ui"]["scale"], 1.25)
            self.assertTrue(loaded["ui"]["terrain_icons"])
            self.assertNotIn("prefix", loaded["paths"])

    def test_toml_preserves_literal_paths(self):
        with tempfile.TemporaryDirectory() as temporary:
            path = Path(temporary) / "settings.toml"
            data = {
                "paths": {"game_dir": '/a path/with "quotes" and \\slashes'},
                "ui": {"terrain_icons": False},
            }
            settings.save(path, data)
            self.assertEqual(settings.load(path), data)


class GameStagingTests(unittest.TestCase):
    def test_path_change_keeps_previous_stage_and_uses_new_source(self):
        from library_session import stage_game

        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            first, second, runtime = (
                root / name for name in ("first", "second", "runtime")
            )
            for source in (first, second):
                source.mkdir()
                (source / "ShadowEmpire.exe").write_bytes(b"same executable")
                (source / "source.txt").write_text(source.name)
            runtime.mkdir()
            stage_game(first, runtime)
            (runtime / "game/private-save.se1").write_bytes(b"private save")
            stage_game(second, runtime)
            self.assertEqual((runtime / "game/source.txt").read_text(), "second")
            backups = list(runtime.glob("game.previous-*"))
            self.assertEqual(len(backups), 1)
            self.assertEqual(
                (backups[0] / "private-save.se1").read_bytes(), b"private save"
            )
            stage_game(second, runtime)
            self.assertEqual(len(list(runtime.glob("game.previous-*"))), 1)


class HostStartupErrorsTests(unittest.TestCase):
    def test_startup_failure_includes_host_diagnostic(self):
        from library_session import host_failure

        with tempfile.TemporaryDirectory() as directory:
            runtime = Path(directory)
            path = runtime / "game-launch.log"
            path.write_text("System.InvalidOperationException: Missing dependency\n")
            self.assertIn("Missing dependency", host_failure(runtime, 1))
            self.assertIn(str(path), host_failure(runtime, 1))


if __name__ == "__main__":
    unittest.main()

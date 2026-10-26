#!/usr/bin/env python3
"""Read-only integration checks against a game running an active human turn.

Run: python tests/test_bridge_live.py --connection .local/connection.json
"""

import argparse
import json
from pathlib import Path
import socket
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from bridge_client import BridgeClient, MAX_RESPONSE

CONNECTION = None


class LiveBridgeTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if CONNECTION is None:
            raise unittest.SkipTest("Use --connection to test an isolated live game")
        cls.config = json.loads(CONNECTION.read_text())

    def raw(self, hello):
        sock = socket.create_connection(("127.0.0.1", self.config["port"]), timeout=12)
        self.addCleanup(sock.close)
        stream = sock.makefile("rwb")
        self.addCleanup(stream.close)
        stream.write((json.dumps(hello) + "\n").encode())
        stream.flush()
        return sock, stream, json.loads(stream.readline(MAX_RESPONSE))

    def hello(self, **overrides):
        return dict(
            id=1, command="hello", token=self.config["token"], protocol=1, **overrides
        )

    def test_authentication_and_version(self):
        hello = self.hello()
        hello["token"] = "incorrect-token"
        _, _, response = self.raw(hello)
        self.assertEqual(response["error"]["code"], "unauthorized")
        hello = self.hello()
        hello["protocol"] = 2
        _, _, response = self.raw(hello)
        self.assertEqual(response["error"]["code"], "protocol_mismatch")

    def test_summary_and_snapshot_consistency(self):
        with BridgeClient(CONNECTION) as client:
            summary = client.request("get_world_summary")
            self.assertTrue(
                summary["ready"], "Enter a human turn before running integration checks"
            )
            snapshot = client.request("get_snapshot", map=0)
            world = snapshot["map"]
            self.assertEqual(len(snapshot["hexes"]), world["width"] * world["height"])
            self.assertEqual(snapshot["round"], summary["round"])
            self.assertEqual(snapshot["player_regime"], summary["player_regime"])
            self.assertEqual(snapshot["read_only"], client.hello["read_only"])
            self.assertEqual(world["coordinates"], "odd-q")
            for hex_ in snapshot["hexes"]:
                self.assertIn(hex_["visibility"], ("visible", "remembered", "unknown"))
                if hex_["visibility"] != "visible":
                    self.assertFalse(
                        {"location", "name", "roads", "rivers"} & hex_.keys()
                    )
                if hex_["visibility"] == "unknown":
                    self.assertEqual(hex_["terrain"], -1)
                    self.assertEqual(hex_["regime"], -1)
            for unit in snapshot["units"]:
                self.assertEqual(unit["regime"], snapshot["player_regime"])
                self.assertTrue(0 <= unit["x"] < world["width"])
                self.assertTrue(0 <= unit["y"] < world["height"])
            unit = snapshot["units"][0]
            details = client.request("get_hex_details", map=0, x=unit["x"], y=unit["y"])
            hex_ = next(
                h
                for h in snapshot["hexes"]
                if (h["x"], h["y"]) == (unit["x"], unit["y"])
            )
            self.assertEqual(hex_, details["hex"])
            self.assertIn(unit, details["units"])

    def test_bounds_and_unimplemented_actions(self):
        with BridgeClient(CONNECTION) as client:
            for args in (
                dict(map=-1),
                dict(map=99999),
                dict(map=0, x=-1, y=0),
                dict(map=0, x=0.5, y=0),
            ):
                with self.assertRaisesRegex(RuntimeError, "invalid_argument"):
                    client.request("get_hex_details", **args)
            with self.assertRaisesRegex(RuntimeError, "unknown_command"):
                client.request("invoke_arbitrary_game_method", unit_id=-1)
            self.assertTrue(client.request("get_world_summary")["ready"])

    def test_audio_and_ui_event_feeds(self):
        with BridgeClient(CONNECTION) as client:
            self.assertIn("get_audio_events", client.hello["capabilities"])
            self.assertIn("get_ui_events", client.hello["capabilities"])
            audio = client.request("get_audio_events")
            ui = client.request("get_ui_events")
            self.assertIsInstance(audio["latest"], int)
            self.assertIsInstance(ui["latest"], int)
            self.assertIsInstance(audio["events"], list)
            self.assertIsInstance(ui["events"], list)

    def test_render_manifest_and_report_replay(self):
        with BridgeClient(CONNECTION) as client:
            manifest = client.request("get_render_manifest")
            self.assertEqual(manifest["hex_size"], [128, 96])
            self.assertEqual(manifest["column_step"], 106)
            for terrain in manifest["terrains"]:
                path = terrain["texture"]
                self.assertNotIn("\\", path)
                self.assertFalse(Path(path).is_absolute())
                self.assertNotIn("..", Path(path).parts)
            feed = client.request("get_live_reports")
            self.assertLessEqual(len(feed["reports"]), feed["retained_limit"])
            self.assertEqual(
                [r["sequence"] for r in feed["reports"]],
                sorted({r["sequence"] for r in feed["reports"]}),
            )
            for report in feed["reports"]:
                self.assertEqual(report["observer"], feed["observer"])
                # Raw battle steps contain concealed individuals; the native summary must not
                # export them before the original per-step visibility filters are ported.
                self.assertNotIn("steps", report)
                for loss in report["losses"]:
                    if loss["known"]:
                        self.assertEqual(
                            loss["start"], loss["dead"] + loss["surviving"]
                        )
                    else:
                        self.assertEqual(
                            (loss["start"], loss["dead"], loss["surviving"]),
                            (-1, -1, -1),
                        )
            empty = client.request(
                "get_live_reports", epoch=feed["epoch"], after=feed["latest"]
            )
            self.assertEqual(empty["reports"], [])
            replay = client.request(
                "get_live_reports", epoch="expired", after=feed["latest"]
            )
            self.assertEqual(feed, replay)
        _, _, response = self.raw(dict(id=1, command="get_live_reports"))
        self.assertEqual(response["error"]["code"], "unauthorized")

    def test_fragmented_messages_and_malformed_request(self):
        _, stream, response = self.raw(self.hello())
        self.assertEqual(response["status"], "ok")
        stream.write(b'{"id":2,"command":"get_world_')
        stream.flush()
        stream.write(b'summary"}\n')
        stream.flush()
        self.assertEqual(json.loads(stream.readline(MAX_RESPONSE))["id"], 2)
        stream.write(b"{broken-json}\n")
        stream.flush()
        self.assertEqual(
            json.loads(stream.readline(MAX_RESPONSE))["error"]["code"],
            "invalid_request",
        )
        stream.write(b'{"id":3,"command":"get_world_summary"}\n')
        stream.flush()
        self.assertEqual(json.loads(stream.readline(MAX_RESPONSE))["id"], 3)

    def test_oversized_request_is_disconnected(self):
        _, stream, response = self.raw(self.hello())
        self.assertEqual(response["status"], "ok")
        try:
            stream.write(b"x" * 65537 + b"\n")
            stream.flush()
            self.assertEqual(stream.read(1), b"")
        except (ConnectionResetError, BrokenPipeError):
            pass


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--connection", type=Path, required=True)
    args, remaining = parser.parse_known_args()
    CONNECTION = args.connection
    unittest.main(argv=[sys.argv[0], *remaining])

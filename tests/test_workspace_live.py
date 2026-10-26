#!/usr/bin/env python3
"""Workspace checks. --exercise-writes changes UI selection on a disposable save only."""

import argparse
import base64
import json
from pathlib import Path
import struct
import sys
import time
import unittest
import uuid

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from bridge_client import BridgeClient

CONNECTION = None
WRITES = False


class WorkspaceTests(unittest.TestCase):
    def setUp(self):
        if CONNECTION is None:
            self.skipTest("Supply --connection for an isolated human turn")
        self.config = json.loads(CONNECTION.read_text())
        self.client = BridgeClient(CONNECTION)
        self.addCleanup(self.client.close)

    def assert_shared_frame(self, frame):
        path = Path(self.config["frame_path"])
        with path.open("rb") as stream:
            header = stream.read(64)
            version, width, height, json_size, pixel_size, slot, slot_size = (
                struct.unpack("<QIIIIII", header[:32])
            )
            self.assertEqual(frame["frame_id"], f"shared:{version}")
            self.assertEqual((frame["width"], frame["height"]), (width, height))
            self.assertIn(slot, (0, 1))
            stream.seek(64 + slot * slot_size)
            slot_header = stream.read(8)
            self.assertEqual(struct.unpack("<II", slot_header), (json_size, pixel_size))
            stream.seek(json_size, 1)
            pixels = stream.read(pixel_size)
            self.assertEqual(len(pixels), width * height * 4)
            stream.seek(0)
            self.assertEqual(struct.unpack("<Q", stream.read(8))[0], version)
        self.assertEqual(frame["pixel_format"], "bgra8")

    def frame(self):
        for _ in range(30):
            frame = self.client.request("get_ui_frame")
            if not frame.get("busy", False):
                return frame
            time.sleep(0.1)
        self.fail("Expected an idle human turn")

    def test_original_canvas_and_conditional_fetch(self):
        frame = self.frame()
        if frame.get("shared"):
            self.assert_shared_frame(frame)
            self.assertNotIn("png", frame)
        else:
            png = base64.b64decode(frame["png"])
            self.assertEqual(png[:8], b"\x89PNG\r\n\x1a\n")
            self.assertEqual(
                struct.unpack(">II", png[16:24]), (frame["width"], frame["height"])
            )
        self.assertTrue(frame["controls"])
        self.assertTrue(any("End your turn" in c["label"] for c in frame["controls"]))
        again = self.client.request("get_ui_frame", last_frame_id=frame["frame_id"])
        if again["frame_id"] == frame["frame_id"]:
            self.assertNotIn("png", again)
        elif again.get("shared"):
            self.assert_shared_frame(again)
        else:
            self.assertIn("png", again)  # Original animations can invalidate a canvas.

    def test_view_input_does_not_need_a_frame_ticket(self):
        frame = self.frame()
        result = self.client.request(
            "ui_input",
            operation_id=uuid.uuid4().hex,
            context=frame["context"],
            frame_id="obsolete-canvas",
            kind="pan",
            dx=1,
            dy=0,
        )
        self.assertEqual(result["status"], "applied")
        self.assertIn("server_ms", result)

    def test_original_hex_atlas_and_stale_context(self):
        snapshot = self.client.request("get_snapshot", map=0)
        unit = snapshot["units"][0]
        arguments = dict(
            map=0, context=snapshot["context"], hexes=[dict(x=unit["x"], y=unit["y"])]
        )
        atlas = self.client.request("get_map_tiles", **arguments)
        png = base64.b64decode(atlas["png"])
        self.assertEqual(png[:8], b"\x89PNG\r\n\x1a\n")
        self.assertEqual(struct.unpack(">II", png[16:24]), (1024, 96))
        self.assertEqual(atlas["tiles"][0]["rect"], [0, 0, 128, 96])
        arguments["context"] = "old-save:0:0"
        with self.assertRaisesRegex(RuntimeError, "stale_context"):
            self.client.request("get_map_tiles", **arguments)

    def test_native_counter_atlas_and_revision_guard(self):
        snapshot = self.client.request("get_snapshot")
        arguments = dict(
            context=snapshot["context"], graphics_revision=snapshot["graphics_revision"]
        )
        atlas = self.client.request("get_map_counters", **arguments)
        png = base64.b64decode(atlas["png"])
        self.assertEqual(png[:8], b"\x89PNG\r\n\x1a\n")
        self.assertEqual(struct.unpack(">I", png[16:20])[0], 1280)
        expected = {unit["index"] for unit in snapshot["units"]} | {
            contact["index"] for contact in snapshot.get("contacts", [])
        }
        self.assertEqual(
            {entry["unit"] for entry in atlas["counters"]},
            expected,
            "Counters must cover exactly the snapshot's own units and visible contacts",
        )
        arguments["graphics_revision"] = "old-graphics"
        with self.assertRaisesRegex(RuntimeError, "stale_context"):
            self.client.request("get_map_counters", **arguments)

    def test_minimap_camera_center_is_view_only(self):
        snapshot = self.client.request("get_snapshot")
        frame = self.frame()
        origin = frame["camera"]
        target = snapshot["units"][0]
        result = self.client.request(
            "ui_input",
            operation_id=uuid.uuid4().hex,
            context=frame["context"],
            frame_id="obsolete-canvas",
            kind="center",
            x=target["x"],
            y=target["y"],
        )
        self.assertEqual(result["status"], "applied")
        after = self.client.request("get_snapshot")
        self.assertEqual(after["selected_unit"], snapshot["selected_unit"])
        self.assertEqual(after["graphics_revision"], snapshot["graphics_revision"])
        self.assertEqual(after["units"], snapshot["units"])
        self.assertEqual(len(self.frame()["camera"]), len(origin))
        with self.assertRaisesRegex(RuntimeError, "invalid_argument"):
            self.client.request(
                "ui_input",
                operation_id=uuid.uuid4().hex,
                context=frame["context"],
                kind="center",
                x=-1,
                y=0,
            )

    def test_write_guards_and_duplicate_suppression(self):
        if not WRITES:
            self.skipTest("Requires --exercise-writes and a disposable save")
        snapshot = self.client.request("get_snapshot", map=0)
        unit = snapshot["units"][0]
        arguments = dict(
            operation_id=uuid.uuid4().hex,
            context=snapshot["context"],
            unit=unit["index"],
            map=0,
            origin_x=unit["x"],
            origin_y=unit["y"],
        )
        if self.client.hello["read_only"]:
            with self.assertRaisesRegex(RuntimeError, "read_only"):
                self.client.request("select_unit", **arguments)
            return
        first = self.client.request("select_unit", **arguments)
        self.assertEqual(self.client.request("select_unit", **arguments), first)
        self.assertEqual(
            self.client.request(
                "get_operation", operation_id=arguments["operation_id"]
            )["result"],
            first,
        )
        arguments["origin_x"] += 1
        with self.assertRaisesRegex(RuntimeError, "operation_conflict"):
            self.client.request("select_unit", **arguments)
        frame = self.frame()
        with self.assertRaisesRegex(RuntimeError, "stale_frame"):
            self.client.request(
                "ui_input",
                operation_id=uuid.uuid4().hex,
                context=frame["context"],
                frame_id="obsolete-canvas",
                kind="key",
                key=78,
            )
        arguments.update(operation_id=uuid.uuid4().hex, context="previous-save:0:0")
        with self.assertRaisesRegex(RuntimeError, "stale_context"):
            self.client.request("select_unit", **arguments)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--connection", type=Path, required=True)
    parser.add_argument("--exercise-writes", action="store_true")
    args, remaining = parser.parse_known_args()
    CONNECTION, WRITES = args.connection, args.exercise_writes
    unittest.main(argv=[sys.argv[0], *remaining])

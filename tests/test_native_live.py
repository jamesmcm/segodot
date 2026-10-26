#!/usr/bin/env python3
"""Native-controller integration checks. Writes require an isolated, disposable save."""

import argparse
import json
from pathlib import Path
import sys
import threading
import time
import unittest
import uuid

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from bridge_client import BridgeClient

CONNECTION = None
WRITES = False


class NativeTests(unittest.TestCase):
    def setUp(self):
        if CONNECTION is None:
            self.skipTest("Supply --connection to a native library host")
        self.client = BridgeClient(CONNECTION)
        self.addCleanup(self.client.close)
        self.ui = self.client.request("get_native_ui")
        self.assertTrue(self.ui["native"])

    def action(self, **kwargs):
        ui = self.client.request("get_native_ui")
        return self.client.request(
            "native_action",
            operation_id=uuid.uuid4().hex,
            context=ui["context"],
            state_id=ui["state_id"],
            **kwargs,
        )

    def key(self, key):
        self.action(kind="key", key=key, pressed=True)
        return self.action(kind="key", key=key, pressed=False)["ui"]

    def controls(self, ui=None, panel=None):
        return [
            control
            for p in (ui or self.ui)["panels"]
            if panel is None or p["name"] == panel
            for control in p["controls"]
        ]

    def find(self, label, ui=None, panel=None):
        return next(
            c
            for c in self.controls(ui, panel)
            if label.lower()
            in (c.get("label", "") + " " + c.get("description", "")).lower()
        )

    def writable_map(self):
        if not WRITES:
            self.skipTest("Requires --exercise-writes on a disposable save")
        self.key(27)
        self.assertTrue(self.client.request("get_native_ui")["ready"])
        self.addCleanup(self.key, 27)

    def test_native_transport_and_source_assets(self):
        config = json.loads(CONNECTION.read_text())
        self.assertEqual(config["frame_path"], "")
        self.assertFalse(self.ui["rendering"]["frame_stream"])
        for command in ("get_ui_frame", "get_map_tiles"):
            with self.assertRaisesRegex(RuntimeError, "native_rendering"):
                self.client.request(command)
        if self.ui["ready"]:
            snapshot = self.client.request("get_snapshot")
            counters = self.client.request(
                "get_map_counters",
                context=snapshot["context"],
                graphics_revision=snapshot["graphics_revision"],
            )
            self.assertTrue(counters["counters"])
            raw = self.client.request(
                "get_map_counters",
                context=snapshot["context"],
                graphics_revision=snapshot["graphics_revision"],
                raw_rgba=True,
            )
            pixels = Path(config["asset_dir"]) / raw["rgba_path"]
            self.assertEqual(pixels.stat().st_size, raw["width"] * raw["height"] * 4)
            self.assertTrue(
                any(pixels.read_bytes()[3::4]), "Counter atlas contains visible artwork"
            )
            self.assertEqual(counters["counters"], raw["counters"])
            expected = {u["index"] for u in snapshot["units"]} | {
                u["index"] for u in snapshot.get("contacts", [])
            }
            self.assertEqual({c["unit"] for c in counters["counters"]}, expected)
        if self.ui["ready"]:
            snapshot = self.client.request("get_snapshot")
            self.assertTrue(snapshot["units"])
            self.assertTrue(
                any(
                    u.get("sprite_path", "").endswith(".png") for u in snapshot["units"]
                )
            )

    def test_map_preview_is_scoped_to_planet_setup(self):
        preview = self.client.request("get_map_preview")
        if self.ui["screen"] == "RandomScreenClass2":
            self.assertTrue(preview["available"])
            self.assertTrue(preview["preview"])
            self.assertTrue(preview["read_only"])
            self.assertEqual(
                len(preview["hexes"]),
                preview["map"]["width"] * preview["map"]["height"],
            )
            self.assertEqual(preview["units"], [])
            self.assertEqual(preview["contacts"], [])
            if preview.get("shrouded"):
                self.assertTrue(
                    all(
                        h["visibility"] == "unknown" and h["terrain"] == -1
                        for h in preview["hexes"]
                    )
                )
                self.assertTrue(
                    all(
                        not (
                            {"name", "location", "roads", "rivers", "small_label"}
                            & h.keys()
                        )
                        for h in preview["hexes"]
                    )
                )
                self.assertEqual(preview["regimes"], [])
        else:
            self.assertFalse(preview["available"])
            self.assertNotIn("hexes", preview)

    def test_descriptors_stay_stable_without_input(self):
        again = self.client.request("get_native_ui")
        self.assertEqual(self.ui["state_id"], again["state_id"])
        self.assertEqual(self.ui["panels"], again["panels"])

    def test_counter_patch_pixels_and_unchanged_reads(self):
        self.writable_map()
        world = self.client.request("get_snapshot")
        args = dict(
            context=world["context"],
            graphics_revision=world["graphics_revision"],
            raw_rgba=True,
        )
        full = self.client.request("get_map_counters", **args)
        if not full["counters"]:
            self.skipTest("Save has no visible counters")
        config = json.loads(CONNECTION.read_text())
        full_path = Path(config["asset_dir"]) / full["rgba_path"]
        original = full_path.read_bytes()
        known = {str(c["unit"]): c["asset_id"] for c in full["counters"]}
        same = self.client.request(
            "get_map_counters", known_counter_assets=known, **args
        )
        self.assertTrue(same["partial"])
        self.assertEqual(same["counters"], [])
        self.assertNotIn("rgba_path", same)
        # Godot JSON numbers arrive as floating point (e.g. 42.0).
        numeric = {str(c["unit"]): float(c["generation"]) for c in full["counters"]}
        same = self.client.request(
            "get_map_counters", known_counter_assets=numeric, **args
        )
        self.assertEqual(same["counters"], [])
        chosen = full["counters"][0]
        known.pop(str(chosen["unit"]))
        x, y = chosen["rect"][:2]
        expected = b"".join(
            original[
                ((y + row) * full["width"] + x) * 4 : (
                    (y + row) * full["width"] + x + 80
                )
                * 4
            ]
            for row in range(120)
        )
        for _ in range(3):
            patch = self.client.request(
                "get_map_counters", known_counter_assets=known, **args
            )
            self.assertEqual([c["unit"] for c in patch["counters"]], [chosen["unit"]])
            self.assertEqual((patch["width"], patch["height"]), (80, 120))
            self.assertEqual(
                (Path(config["asset_dir"]) / patch["rgba_path"]).read_bytes(),
                expected,
                "Partial upload retains every original counter pixel",
            )
        self.assertEqual(
            full_path.read_bytes(),
            original,
            "Delta slots cannot overwrite a cached full atlas",
        )
        ids = [c["id"] for c in self.controls()]
        self.assertEqual(len(ids), len(set(ids)))
        self.assertTrue(ids)
        for panel in self.ui["panels"]:
            self.assertEqual(len(panel["position"]), 2)
            self.assertEqual(len(panel["size"]), 2)
            self.assertIn(panel["kind"], ("window", "screen"))
        self.assertEqual(len(self.ui["canvas"]), 2)
        self.assertIn("audio", self.ui)

    def test_cached_counter_pixels_match_fresh_original_draws(self):
        self.writable_map()
        world = self.client.request("get_snapshot")
        full = self.client.request(
            "get_map_counters",
            context=world["context"],
            graphics_revision=world["graphics_revision"],
            raw_rgba=True,
        )
        config = json.loads(CONNECTION.read_text())
        original = (Path(config["asset_dir"]) / full["rgba_path"]).read_bytes()
        # This conservative world revision clears the counter cache without changing
        # any counter artwork; the next read must call the original drawing routines.
        self.client.request(
            "set_audio", context=world["context"], operation_id=uuid.uuid4().hex
        )
        world = self.client.request("get_snapshot")
        fresh = self.client.request(
            "get_map_counters",
            context=world["context"],
            graphics_revision=world["graphics_revision"],
            raw_rgba=True,
        )
        self.assertEqual(
            (Path(config["asset_dir"]) / fresh["rgba_path"]).read_bytes(), original
        )

    def test_reports_keep_original_list_art_and_fonts_after_selection(self):
        self.writable_map()
        current = self.client.request("get_native_ui")
        ui = self.action(kind="click", target=self.find("REP.", current)["id"])["ui"]

        def report_list(state):
            return next(
                c
                for c in self.controls(state, panel="TabManagementWindowClass2")
                if c["source"] == "ListSubPartClass"
            )

        listing = report_list(ui)

        def fonts(control):
            return {
                (run.get("font_family"), run.get("font_px"), run.get("bold"))
                for run in control.get("art", [])
                if run.get("text")
            }

        original = fonts(listing)
        self.assertTrue(original, "Reports must export original list drawing commands")
        available = {row["text"] for row in listing["rows"]}
        # Available reports depend on scenario version and advanced-politics settings.
        titles = [
            title
            for title in (
                "Empire Budget",
                "Political System Report",
                "Empire Dashboard",
            )
            if title in available
        ]
        for row in listing["rows"]:
            if len(titles) >= 3:
                break
            if not row["text"].startswith("---") and row["text"] not in titles:
                titles.append(row["text"])
        self.assertGreaterEqual(len(titles), 2)
        for title in titles + titles[:1]:
            listing = report_list(self.client.request("get_native_ui"))
            row = next(row["row"] for row in listing["rows"] if row["text"] == title)
            ui = self.action(kind="select", target=listing["id"], row=row)["ui"]
            after = report_list(ui)
            self.assertEqual(
                fonts(after),
                original,
                "Selecting a report cannot replace its navigation font or drop its art",
            )
            self.assertTrue(
                any(run.get("text") == title for run in after["art"]),
                "The selected report must retain its original painted label",
            )

    def test_list_scrolling_preserves_selection_and_world(self):
        self.writable_map()
        self.key(78)
        ui = self.client.request("get_native_ui")
        button = self.find("BLUEPRINTS", ui)
        self.action(kind="click", target=button["id"])
        ui = self.client.request("get_native_ui")
        listing = next(
            (
                c
                for c in self.controls(ui)
                if c["type"] == "list" and len(c["rows"]) > c["visible_rows"] + 1
            ),
            None,
        )
        if listing is None:
            self.skipTest("Save has no Blueprint list longer than its viewport")
        original_top, selected = listing["top_item"], listing["selected"]
        revision = ui["graphics_revision"]
        result = self.action(kind="scroll", target=listing["id"], delta=3)["ui"]
        after = next(c for c in self.controls(result) if c["id"] == listing["id"])
        self.assertGreater(after["top_item"], original_top)
        self.assertEqual(after["selected"], selected)
        self.assertEqual(result["graphics_revision"], revision)
        self.action(kind="scroll", target=listing["id"], top_item=original_top)

    def test_native_history_atlas_and_seeking(self):
        self.writable_map()
        player = self.client.request("get_snapshot")["player_regime"]
        self.key(72)
        history = self.client.request("get_native_history")
        self.assertEqual(history["observer"], player)
        config = json.loads(CONNECTION.read_text())
        for atlas in history["atlases"]:
            pixels = (Path(config["asset_dir"]) / atlas["rgba_path"]).read_bytes()
            self.assertEqual(len(pixels), atlas["width"] * atlas["height"] * 4)
            self.assertTrue(any(pixels[3::4]))
        owners = {(row[0], row[1]): row[2] for row in history["owners"]}
        for token in history["tokens"]:
            self.assertGreaterEqual(owners[(token["x"], token["y"])], -1)
        if history["steps"] > 0:
            ui = self.client.request("get_native_ui")
            slider = next(
                c
                for c in self.controls(ui, panel="HistoryOrderWindowClass")
                if c["type"] == "slider"
            )
            step = min(5, history["steps"])
            self.action(kind="value", target=slider["id"], value=step)
            delta = self.client.request(
                "get_native_history", last_frame_id=history["frame_id"]
            )
            merged = {(row[0], row[1]): row for row in history["owners"]}
            merged.update({(row[0], row[1]): row for row in delta["owners"]})
            full = self.client.request("get_native_history")
            self.assertEqual(
                merged,
                {(row[0], row[1]): row for row in full["owners"]},
                "History deltas reproduce the full observer-filtered map",
            )
            self.assertFalse(delta["owners_full"])
            unchanged = self.client.request(
                "get_native_history", last_frame_id=full["frame_id"]
            )
            self.assertTrue(unchanged["unchanged"])
            self.assertNotIn("owners", unchanged)
            self.assertEqual(self.client.request("get_native_history")["step"], step)
            self.action(kind="value", target=slider["id"], value=0)
            self.assertEqual(self.client.request("get_native_history")["step"], 0)

    def test_guard_replay_and_screen_navigation(self):
        self.writable_map()
        ui = self.client.request("get_native_ui")
        args = dict(
            kind="key",
            key=78,
            pressed=True,
            context=ui["context"],
            state_id=ui["state_id"],
            operation_id=uuid.uuid4().hex,
        )
        first = self.client.request("native_action", **args)
        self.assertEqual(first["ui"]["screen"], "ManagementScreenClass")
        self.assertEqual(first, self.client.request("native_action", **args))
        with self.assertRaisesRegex(RuntimeError, "operation_conflict"):
            self.client.request("native_action", **dict(args, key=27))
        stale_target = next(
            c["id"] for c in self.controls(ui) if c["id"].startswith(("2:", "3:"))
        )
        with self.assertRaisesRegex(RuntimeError, "invalid_argument|stale_ui"):
            self.client.request(
                "native_action",
                kind="click",
                target=stale_target,
                state_id=ui["state_id"],
                context=ui["context"],
                operation_id=uuid.uuid4().hex,
            )
        with self.assertRaisesRegex(RuntimeError, "stale_context"):
            self.client.request(
                "native_action",
                kind="key",
                key=27,
                context="old-save",
                state_id=ui["state_id"],
                operation_id=uuid.uuid4().hex,
            )
        self.assertTrue(self.key(27)["ready"])
        vidcom = self.key(86)
        self.assertTrue(
            vidcom["panels"], "Vidcom must export its paint-time text/choices"
        )
        self.assertTrue(self.key(27)["ready"])

    def test_vidcom_timed_pages_advance(self):
        self.writable_map()
        ui = self.key(86)
        try:
            for _ in range(12):
                page = ui.get("cinematic_page") or {}
                if page.get("timer_active") and 0 < page.get("timer_ms", 0) <= 1000:
                    initial = page["page"]
                    deadline = time.monotonic() + 3
                    while time.monotonic() < deadline:
                        time.sleep(0.04)
                        ui = self.client.request("get_native_ui")
                        if (ui.get("cinematic_page") or {}).get("page") != initial:
                            break
                    self.assertNotEqual(
                        (ui.get("cinematic_page") or {}).get("page"),
                        initial,
                        "Original cinematic timers advance without an extra click",
                    )
                    return
                if not any(c["id"] == "screen:continue" for c in self.controls(ui)):
                    break
                ui = self.action(kind="click", target="screen:continue")["ui"]
            self.skipTest(
                "Save has no short timed Vidcom sequence in its first twelve pages"
            )
        finally:
            self.key(27)

    def test_strategic_filters_and_target_map(self):
        self.writable_map()
        ui = self.action(kind="system", system="diplomacy")["ui"]
        panel = next(p for p in ui["panels"] if p["name"] == "TabSMapWindowClass2")
        overview = next(
            c for c in panel["controls"] if c["source"] == "MiniMapPartClass"
        )
        self.assertTrue(
            any(c.get("native_map") for c in overview["art"]),
            "Overview base must use native source terrain",
        )
        self.assertGreater(
            sum(len(c.get("primitives", [c])) for c in overview["art"]),
            4000,
            "The full map's original overlays must survive the old command limit",
        )
        region = self.find("Click to select a Regime", ui)
        with self.assertRaisesRegex(RuntimeError, "invalid_argument"):
            self.action(
                kind="click",
                target=region["id"],
                offset_x=region["rect"][2],
                offset_y=10,
            )
        ui = self.action(
            kind="click",
            target=region["id"],
            offset_x=region["rect"][2] // 3,
            offset_y=region["rect"][3] // 2,
        )["ui"]
        regimes = next(
            c for c in self.controls(ui, "TabSMapWindowClass2") if c["type"] == "list"
        )
        row = regimes["rows"][-1]
        ui = self.action(kind="select", target=regimes["id"], row=row["row"])["ui"]
        for tab in ("Click to select a Zone", "Click to select a specific Stat"):
            ui = self.action(kind="click", target=self.find(tab, ui)["id"])["ui"]
            self.assertTrue(
                any(
                    c["type"] == "list" and c.get("rows")
                    for c in self.controls(ui, "TabSMapWindowClass2")
                )
            )
        stats = next(
            c for c in self.controls(ui, "TabSMapWindowClass2") if c["type"] == "list"
        )
        temperature = next(
            (r for r in stats["rows"] if "temp" in r["text"].lower()), stats["rows"][0]
        )
        ui = self.action(kind="select", target=stats["id"], row=temperature["row"])[
            "ui"
        ]
        self.assertTrue(
            any(
                c["source"] == "MiniMapPartClass" and c.get("art")
                for c in self.controls(ui)
            )
        )
        self.key(27)
        ui = self.action(kind="system", system="espionage")["ui"]
        ui = self.action(
            kind="click", target=self.find("Select or change the Target", ui)["id"]
        )["ui"]
        overview = next(
            c
            for c in self.controls(ui, "TabCardsWindowClass2")
            if c["source"] == "MiniMapPartClass"
        )
        self.assertTrue(any(c.get("native_map") for c in overview["art"]))
        self.assertTrue(
            any(
                c.get("shape") == "rect"
                or any(p[0] in (0, 1) for p in c.get("primitives", []))
                for c in overview["art"]
            ),
            "Original target filters must be present above native terrain",
        )
        self.assertFalse(
            any("image_path" in c for c in overview["art"]),
            "Suppressed DrawHex placeholders must never become overview artwork",
        )

    def test_preferences_slider_and_checkbox(self):
        self.writable_map()
        ui = self.key(112)
        controls = self.controls(ui, "TabPrefsWindowClass2")
        check = next(c for c in controls if c["type"] == "checkbox")
        result = self.action(kind="click", target=check["id"])["ui"]
        changed = next(
            c
            for c in self.controls(result, "TabPrefsWindowClass2")
            if c["id"] == check["id"]
        )
        self.assertNotEqual(check["checked"], changed["checked"])
        self.action(kind="click", target=changed["id"])
        sound = self.find("Preferences Category Sound", result, "TabPrefsWindowClass2")
        ui = self.action(kind="click", target=sound["id"])["ui"]
        slider = next(c for c in self.controls(ui) if c["type"] == "slider")
        ui = self.action(kind="value", target=slider["id"], value=35)["ui"]
        actual = next(c for c in self.controls(ui) if c["id"] == slider["id"])
        self.assertEqual(actual["value"], 35)
        self.action(kind="value", target=actual["id"], value=slider["value"])

    def test_conditional_cinematic_frame(self):
        self.writable_map()
        ui = self.key(86)
        self.assertIn(
            ui["screen"], ("DynamicCinematicsScreenClass", "CinematicsScreenClass")
        )
        first = self.client.request("get_cinematic_frame")
        self.assertTrue(first["png"])
        self.assertFalse(first["unchanged"])
        raw = self.client.request("get_cinematic_frame", raw_rgba=True)
        self.assertEqual(raw["frame_id"], first["frame_id"])
        config = json.loads(CONNECTION.read_text())
        pixels = Path(config["asset_dir"]) / raw["rgba_path"]
        self.assertEqual(pixels.stat().st_size, raw["width"] * raw["height"] * 4)
        self.assertEqual(
            pixels.read_bytes()[3::4], b"\xff" * (raw["width"] * raw["height"])
        )
        for _ in range(20):
            again = self.client.request(
                "get_cinematic_frame", last_frame_id=first["frame_id"]
            )
            if again["unchanged"]:
                self.assertEqual(first["frame_id"], again["frame_id"])
                self.assertNotIn("png", again)
                break
            self.assertTrue(
                again["png"], "Changed cinematic pixels must still be delivered"
            )
            first = again
        else:
            self.fail("The static Vidcom page never reached a reusable frame")

    def test_cached_movement_matches_original_hover(self):
        self.writable_map()
        world = self.client.request("get_snapshot")
        for unit in [u for u in world["units"] if not u["is_hq"] and u["ap"] >= 50][:8]:
            self.client.request(
                "select_unit",
                unit=unit["index"],
                map=world["map"]["index"],
                origin_x=unit["x"],
                origin_y=unit["y"],
                context=world["context"],
                operation_id=uuid.uuid4().hex,
            )
            before = self.client.request("get_native_ui")["graphics_revision"]
            ui = self.key(77)
            field = ui.get("movement_field")
            if field and len(field["cells"]) > 1:
                break
            self.key(27)
        else:
            self.skipTest("Save needs an ordinary mobile formation")
        self.assertEqual(
            before,
            ui["graphics_revision"],
            "Entering move mode and key release must not rebuild the world",
        )
        cells = {(v[0], v[1]): v for v in field["cells"]}
        for target in [xy for xy, v in cells.items() if 0 < v[2] < 999][:8]:
            expected, seen, at = [], set(), target
            while at in cells and at not in seen:
                seen.add(at)
                expected.append(list(at))
                at = tuple(cells[at][3:5])
            original = self.client.request("hover_hex", x=target[0], y=target[1])
            self.assertEqual(original["path"], expected)
            self.assertEqual(original["cost"], cells[target][2])
        self.assertEqual(
            before, self.client.request("get_native_ui")["graphics_revision"]
        )

    def test_logistics_routes_follow_original_layer_controls(self):
        self.writable_map()
        ui = self.client.request("get_native_ui")
        if not any(
            "Bottlenecks" in c.get("label", "")
            for c in self.controls(ui, "RightSideBar")
        ):
            ui = self.action(
                kind="click", target=self.find("MAP LAYERS BAR", ui)["id"]
            )["ui"]
        for label, mode in (
            ("Current Logistical", 1),
            ("Used Logistical", 2),
            ("initial start-of-turn", 3),
            ("Bottlenecks", 4),
            ("preview of upcomming", 5),
        ):
            control = self.find(label, ui, "RightSideBar")
            revision = ui["graphics_revision"]
            ui = self.action(kind="click", target=control["id"])["ui"]
            self.assertEqual(
                revision,
                ui["graphics_revision"],
                "LIS overlays must retain the counter atlas",
            )
            if (
                ui["hud"]["layers"]["logistics"] != mode
            ):  # Toggle off an already active layer, then on.
                ui = self.action(
                    kind="click", target=self.find(label, ui, "RightSideBar")["id"]
                )["ui"]
            self.assertEqual(ui["hud"]["layers"]["logistics"], mode)
            world = self.client.request("get_snapshot")
            routes = [
                r
                for h in world["hexes"]
                for r in (h.get("logistics_overlay") or {}).get("routes", [])
            ]
            self.assertTrue(
                routes,
                "A supply-network save must export directional routes for every LIS layer",
            )
            self.assertTrue(
                all(0 <= r["direction"] <= 6 and r["width"] >= 0 for r in routes)
            )
            self.assertTrue(any(r["width"] > 0 for r in routes))
            self.assertTrue(
                all(
                    "logistics_overlay" not in h
                    for h in world["hexes"]
                    if h["visibility"] == "unknown"
                )
            )
        self.action(
            kind="click",
            target=self.find("preview of upcomming", ui, "RightSideBar")["id"],
        )

    def test_reports_menu_is_painted_before_first_selection(self):
        self.writable_map()
        before = self.client.request("get_native_ui")["graphics_revision"]
        ui = self.action(kind="click", target=self.find("REP.")["id"])["ui"]
        self.assertEqual(
            before,
            ui["graphics_revision"],
            "Opening reports does not change map/counter graphics",
        )
        panel = next(
            p for p in ui["panels"] if p["name"] == "TabManagementWindowClass2"
        )
        menu = next(c for c in panel["controls"] if c["source"] == "ListSubPartClass")
        labels = [str(c.get("text", "")) for c in menu["art"] if "text" in c]
        self.assertTrue(
            labels, "The left menu must paint on first open, without a selection click"
        )
        self.assertTrue(any(c.get("text", "") == "OVERVIEWS" for c in panel["texts"]))
        again = self.client.request("get_native_ui")
        self.assertEqual(ui["panels"], again["panels"])

    def test_movement_through_native_hotkey_and_hex(self):
        self.writable_map()
        world = self.client.request("get_snapshot")
        terrain = {t["index"]: t["name"].lower() for t in world["terrains"]}
        hexes = {(h["x"], h["y"]): h for h in world["hexes"]}
        occupied = {(u["x"], u["y"]) for u in world["units"]}
        choices = []
        for unit in world["units"]:
            if unit["is_hq"] or unit["ap"] < 100:
                continue
            for dy in (-1, 1):
                destination = (unit["x"], unit["y"] + dy)
                h = hexes.get(destination)
                if (
                    h
                    and destination not in occupied
                    and h["regime"] == world["player_regime"]
                    and not any(
                        word in terrain.get(h["terrain"], "")
                        for word in ("sea", "ocean", "mountain", "lake")
                    )
                ):
                    choices.append((unit, destination))
        if not choices:
            self.skipTest(
                "Save needs a formation with full AP and an empty friendly neighbor"
            )
        unit, destination = choices[0]
        self.client.request(
            "select_unit",
            unit=unit["index"],
            map=world["map"]["index"],
            origin_x=unit["x"],
            origin_y=unit["y"],
            context=world["context"],
            operation_id=uuid.uuid4().hex,
        )
        ui = self.key(77)
        self.assertIn(ui["order_type"], (1, 48))
        hover = self.client.request("hover_hex", x=destination[0], y=destination[1])
        self.assertTrue(
            hover["path"] or hover["move_path"],
            "Original pathfinding preview must be exported",
        )
        self.assertGreaterEqual(hover["cost"], 0)
        # Respect the original preference: a selection click can cancel the active order.
        response = self.action(
            kind="hex",
            x=destination[0],
            y=destination[1],
            button=ui["order_target_button"],
            include_move_presentation=True,
            known_snapshot_id=float(world["snapshot_id"]),
        )
        delta = response["snapshot"]
        self.assertEqual(delta["type"], "world_delta")
        self.assertEqual(delta["base_snapshot_id"], world["snapshot_id"])
        after = self.client.request("get_snapshot")
        reconstructed = {(h["x"], h["y"]): h for h in world["hexes"]}
        for change in delta["hex_changes"]:
            coord = (change["x"], change["y"])
            h = reconstructed[coord].copy()
            for key in change["remove"]:
                h.pop(key, None)
            h.update(change["set"])
            reconstructed[coord] = h
        self.assertEqual(reconstructed, {(h["x"], h["y"]): h for h in after["hexes"]})
        for key in after.keys() - {
            "type",
            "hexes",
            "snapshot_id",
            "queue_ms",
            "server_ms",
        }:
            self.assertEqual(delta[key], after[key], key)
        moved = next(u for u in after["units"] if u["index"] == unit["index"])
        self.assertEqual((moved["x"], moved["y"]), destination)
        self.assertLess(moved["ap"], unit["ap"])

    def test_blueprint_creation(self):
        self.writable_map()
        ui = self.key(78)
        ui = self.action(kind="click", target=self.find("BLUEPRINTS", ui)["id"])["ui"]
        models = next(
            c
            for c in self.controls(ui, "SpecialWindowClass8")
            if c["type"] == "list" and any(r["text"] == "All" for r in c["rows"])
        )
        model = next(r for r in models["rows"] if r["text"] == "Infantry")
        ui = self.action(kind="select", target=models["id"], row=model["row"])["ui"]
        create = self.find("Create a new Blueprint based", ui)
        before = [
            t.get("text", "")
            for p in ui["panels"]
            for t in p.get("texts", [])
            if "Blueprint:" in t.get("text", "")
        ]
        ui = self.action(kind="click", target=create["id"])["ui"]
        after = [
            t.get("text", "")
            for p in ui["panels"]
            for t in p.get("texts", [])
            if "Blueprint:" in t.get("text", "")
        ]
        self.assertTrue(after)
        self.assertNotEqual(before, after)

    def test_save_with_native_file_dialog(self):
        self.writable_map()
        runtime = Path(json.loads(CONNECTION.read_text())["runtime_dir"])
        path = runtime / ("native-test-" + uuid.uuid4().hex + ".se1")
        self.addCleanup(path.unlink, missing_ok=True)
        failure = []

        def save():
            try:
                self.action(kind="save")
            except Exception as error:
                failure.append(error)

        worker = threading.Thread(target=save)
        worker.start()
        with BridgeClient(CONNECTION) as dialog_client:
            deadline = time.monotonic() + 10
            dialog = {}
            while time.monotonic() < deadline:
                dialog = dialog_client.request("get_dialog")
                if dialog.get("active"):
                    break
                time.sleep(0.05)
            self.assertEqual(dialog.get("kind"), "file")
            dialog_client.request(
                "dialog_action",
                dialog_id=dialog["dialog_id"],
                button="1",
                text=str(path),
            )
        worker.join(10)
        self.assertFalse(worker.is_alive())
        self.assertEqual(failure, [])
        self.assertGreater(path.stat().st_size, 1000)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--connection", type=Path, required=True)
    parser.add_argument("--exercise-writes", action="store_true")
    args, remaining = parser.parse_known_args()
    CONNECTION, WRITES = args.connection, args.exercise_writes
    unittest.main(argv=[sys.argv[0], *remaining])

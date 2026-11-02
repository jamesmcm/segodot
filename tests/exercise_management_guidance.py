#!/usr/bin/env python3
"""Read-only live management/guidance checks against a ready human turn."""

import argparse
from collections import Counter
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from bridge_client import BridgeClient  # noqa: E402


def exercise(client):
    summary = client.request("get_world_summary")
    assert summary["ready"], "Enter a human turn before running the exercise"
    context = summary["context"]
    before = client.request("get_snapshot", map=0)
    catalog = client.request("get_management_catalog", context=context)
    assert catalog["context"] == context
    assert catalog["player_regime"] == before["player_regime"]
    keys = [(entry["kind"], entry["id"]) for entry in catalog["entries"]]
    assert len(set(keys)) == len(keys), "Management entity identities must be unique"
    assert all(entry["name"] for entry in catalog["entries"])
    for command in ("get_management_catalog", "get_unit_guidance"):
        try:
            client.request(command, context="stale")
        except RuntimeError as error:
            assert "stale_context" in str(error)
        else:
            raise AssertionError("Stale management/guidance request was accepted")
    checked = 0
    for unit in before["units"]:
        if unit.get("hq", -1) < 0:
            continue
        guidance = client.request(
            "get_unit_guidance",
            context=context,
            unit=unit["index"],
            unit_key=unit["unit_key"],
            forecast_ap=500,
            forecast_steps=20,
        )
        assert guidance["unit_key"] == unit["unit_key"]
        assert (guidance["x"], guidance["y"]) == (unit["x"], unit["y"])
        known = {
            (hex_["x"], hex_["y"])
            for hex_ in before["hexes"]
            if hex_["visibility"] != "unknown"
        }
        if guidance["hq"]:
            cells = {(x, y): power for x, y, power in guidance["hq"]["cells"]}
            assert set(cells) <= known, "HQ overlay leaked unknown map cells"
            assert cells[(unit["x"], unit["y"])] == guidance["hq"]["power"]
            assert all(0 <= power <= 100 for power in cells.values())
        try:
            client.request(
                "get_unit_guidance",
                context=context,
                unit=unit["index"],
                unit_key="stale",
            )
        except RuntimeError as error:
            assert "stale_context" in str(error)
        else:
            raise AssertionError("Reused formation identity was accepted")
        visible = {
            (hex_["x"], hex_["y"])
            for hex_ in before["hexes"]
            if hex_["visibility"] == "visible"
        }
        entrenchment = guidance["entrenchment"]
        destinations = {(x, y): level for x, y, level in entrenchment["cells"]}
        assert set(destinations) <= visible, (
            "Entrenchment forecast leaked unseen city terrain"
        )
        if (unit["x"], unit["y"]) in destinations:
            assert destinations[(unit["x"], unit["y"])] == entrenchment["current"]
        if guidance["fuel"]:
            fuel = guidance["fuel"]
            if fuel.get("kind") == "items":
                for item in fuel["items"]:
                    assert item["forecast_steps"] == 20 and len(item["by_steps"]) == 251
                    assert item["by_steps"][0] == [0, 0, 0, 0, 0]
                    mean, low, high, step_low, step_high = item["forecast"]
                    assert low <= mean <= high and step_low <= mean <= step_high
            else:
                assert fuel["forecast_ap"] == 500 and len(fuel["by_ap"]) == 101
                assert (
                    fuel["by_ap"][0] == 0
                    and fuel["forecast_required"] >= fuel["by_ap"][100]
                )
        checked += 1
        if checked == 3:
            break
    after = client.request("get_snapshot", map=0)
    assert before["hexes"] == after["hexes"]
    assert before["units"] == after["units"], "Read-only queries changed formations"
    print("Management entries:", dict(Counter(e["kind"] for e in catalog["entries"])))
    print(f"Read-only management/guidance: PASS ({checked} formation probes)")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--connection", required=True, type=Path)
    args = parser.parse_args()
    with BridgeClient(args.connection) as client:
        exercise(client)


if __name__ == "__main__":
    main()

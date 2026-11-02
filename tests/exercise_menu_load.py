#!/usr/bin/env python3
"""Check companion restoration through LOAD SAVED GAME on a fresh disposable host.

Supply a disposable human-turn save with nonempty active-player frontend data.
The original menu loads it, then Save writes a roundtrip into --output.
"""

import argparse
import hashlib
import json
from pathlib import Path
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from bridge_client import BridgeClient
from exercise_host_orders import with_dialogs
from exercise_planned_orders import click, mutate
from exercise_save_storage import verify


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--connection", type=Path, required=True)
    parser.add_argument("--save", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    save = args.save.resolve()
    companion = Path(str(save) + ".segodot.json")
    original_save = hashlib.sha256(save.read_bytes()).hexdigest()
    original_companion = companion.read_bytes()
    expected = verify(save)
    assert any(expected["state"].values()), "Save must have nonempty frontend data"
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    roundtrip = output / "menu-roundtrip.se1"
    assert roundtrip != save, "Choose an output directory separate from the input save"
    with BridgeClient(args.connection) as client:
        ui = client.request("get_native_ui")
        assert ui["screen"] == "FirstScreenClass2", "Start a fresh host without --save"
    with_dialogs(
        args.connection,
        lambda client: click(client, "LOAD SAVED GAME"),
        lambda query: ("1", str(save)),
    )
    with BridgeClient(args.connection) as client:
        client.socket.settimeout(120)
        deadline = time.monotonic() + 100
        while time.monotonic() < deadline:
            if client.request("get_world_summary").get("ready"):
                break
            time.sleep(0.1)
        else:
            raise AssertionError("Menu load did not reach a human turn")
        restored = client.request("get_frontend_state")
        assert restored["storage_error"] == "", restored
        assert restored["state"] and restored["state"] in expected["state"].values(), (
            "Menu load lost the active player's companion data",
            restored,
        )
    with_dialogs(
        args.connection,
        lambda client: mutate(client, kind="save"),
        lambda query: ("1", str(roundtrip)),
    )
    assert verify(roundtrip)["state"] == expected["state"], (
        "Saving after a menu load must preserve every player's frontend data"
    )
    assert hashlib.sha256(save.read_bytes()).hexdigest() == original_save
    assert companion.read_bytes() == original_companion
    print("Welcome-menu companion restoration and save roundtrip: PASS")


if __name__ == "__main__":
    main()

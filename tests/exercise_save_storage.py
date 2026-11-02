#!/usr/bin/env python3
"""Exercise every native save entry point on a fresh disposable session.

Writes test saves, companions and an overwrite/error fixture. --autosave also
ends the real turn. Supply a separately configured runtime and save directory.
"""

import argparse
import hashlib
import json
from pathlib import Path
import sys
import uuid

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from bridge_client import BridgeClient
from exercise_host_orders import affirmative, with_dialogs
from exercise_planned_orders import close_orders, load, mutate


def control(client, label, exact=True):
    ui = client.request("get_native_ui")
    item = next(
        item
        for panel in ui["panels"]
        for item in panel.get("controls", [])
        if item.get("type") == "button"
        and (
            item.get("label", "").lower() == label.lower()
            if exact
            else item.get("label", "").lower().startswith(label.lower())
        )
    )
    return client.request(
        "native_action",
        context=ui["context"],
        operation_id=uuid.uuid4().hex,
        state_id=ui["state_id"],
        kind="click",
        target=item["id"],
    )


def verify(save):
    companion = Path(str(save) + ".segodot.json")
    assert save.is_file() and companion.is_file(), (save, companion)
    data = json.loads(companion.read_text())
    assert data["save_sha256"] == hashlib.sha256(save.read_bytes()).hexdigest(), data
    return data


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--connection", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--autosave", action="store_true")
    args = parser.parse_args()
    config = json.loads(args.connection.read_text())
    directory = Path(config["save_dir"]).resolve()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    report = {}

    def save(name, original=False):
        def answer(query):
            assert Path(query["directory"]).resolve() == directory, query
            return "1", str(name)

        return with_dialogs(
            args.connection,
            (lambda client: control(client, "Save"))
            if original
            else (lambda client: mutate(client, kind="save")),
            answer,
        )

    # Do not call get/set_frontend_state before this first Save: even a frontend
    # which has not connected must receive a matching empty companion.
    with BridgeClient(args.connection) as client:
        close_orders(client)
    save("empty-companion")
    empty = verify(directory / "empty-companion.se1")
    assert not any(value.get("orders") for value in empty["state"].values()), empty
    report["empty_companion"] = True

    with BridgeClient(args.connection) as client:
        state = client.request("get_frontend_state")
        snapshot = client.request("get_snapshot", map=0)
        formation = next(unit for unit in snapshot["units"] if unit.get("unit_key"))
        additions = {
            "orders": [
                {
                    "unit_key": formation["unit_key"],
                    "name": formation["name"],
                    "mode": "normal",
                    "status": "paused",
                    "expected": [formation["x"], formation["y"]],
                    "waypoints": [[formation["x"], formation["y"]]],
                    "last_round": snapshot["round"],
                }
            ],
            "test_marker": "latest queued orders",
        }
        mutate(client, "set_frontend_state", scope=state["scope"], state=additions)
        mutate(client, kind="key", key=112, pressed=True)
        mutate(client, kind="key", key=112, pressed=False)
    save("original-button", original=True)
    target = directory / "original-button.se1"
    first = verify(target)
    assert additions in first["state"].values(), first
    report["original_save_and_default_directory"] = True
    with BridgeClient(args.connection) as client:
        close_orders(client)
        additions["test_marker"] = "overwritten additions"
        mutate(client, "set_frontend_state", scope=state["scope"], state=additions)
    save("original-button")
    replaced = verify(target)
    assert additions in replaced["state"].values() and replaced != first
    report["overwrite_updates_companion"] = True
    explicit = output / "explicit-location.se1"
    save(explicit)
    assert additions in verify(explicit)["state"].values()
    report["explicit_destination"] = True

    # A companion failure must be reported while preserving the successful game
    # save. The fixture is a directory where the companion file should go.
    broken = directory / "companion-error.se1"
    obstacle = Path(str(broken) + ".segodot.json")
    obstacle.mkdir(exist_ok=True)
    try:
        save(broken)
        assert broken.is_file()
        with BridgeClient(args.connection) as client:
            error = client.request("get_native_ui")["frontend_storage_error"]
            assert "could not be saved" in error, error
        report["companion_error_visible"] = True
    finally:
        obstacle.rmdir()
    save(broken)
    verify(broken)
    with BridgeClient(args.connection) as client:
        assert client.request("get_native_ui")["frontend_storage_error"] == ""
        client.socket.settimeout(120)
        previous_scope = state["scope"]
        load(client, target)
        restored = client.request("get_frontend_state")
        assert restored["state"] == additions and restored["scope"] != previous_scope, (
            restored
        )
        assert verify(target) == replaced, (
            "Load must retain the save's original companion"
        )
    report["reload_restores_orders"] = True

    if args.autosave:
        with BridgeClient(args.connection) as client:
            mutate(client, kind="key", key=112, pressed=True)
            mutate(client, kind="key", key=112, pressed=False)
            ui = client.request("get_native_ui")
            checkbox = next(
                item
                for panel in ui["panels"]
                for item in panel.get("controls", [])
                if item.get("label", "").startswith("Auto-saves are made")
            )
            if not checkbox["checked"]:
                mutate(
                    client, state_id=ui["state_id"], kind="click", target=checkbox["id"]
                )
            close_orders(client)
        with_dialogs(
            args.connection,
            lambda client: control(client, "End your turn.", False),
            affirmative,
        )
        candidates = list(directory.glob("autosave*.se1"))
        assert candidates, directory
        automatic = max(candidates, key=lambda path: path.stat().st_mtime_ns)
        assert additions in verify(automatic)["state"].values()
        report["original_autosave_and_companion"] = str(automatic)
    (output / "save-storage-checks.json").write_text(
        json.dumps(report, indent=2) + "\n"
    )
    print("Default saves, companions, overwrite, error reporting and reload: PASS")


if __name__ == "__main__":
    main()

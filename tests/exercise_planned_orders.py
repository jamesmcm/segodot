#!/usr/bin/env python3
"""Live planner checks on an explicitly supplied disposable native session.

Moves a formation, saves/loads a disposable save, and optionally ends a turn.
Supply coordinates appropriate for the loaded campaign; no user-save defaults.
"""

import argparse
import hashlib
import json
from pathlib import Path
import sys
import time
import uuid

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from bridge_client import BridgeClient
from exercise_host_orders import affirmative, with_dialogs


def mutate(client, command="native_action", **arguments):
    ui = client.request("get_native_ui")
    return client.request(
        command, context=ui["context"], operation_id=uuid.uuid4().hex, **arguments
    )


def close_orders(client):
    for _ in range(2):
        for pressed in (True, False):
            mutate(client, kind="key", key=27, pressed=pressed)


def formation(client, index):
    snapshot = client.request("get_snapshot", map=0)
    return snapshot, next(unit for unit in snapshot["units"] if unit["index"] == index)


def arguments(snapshot, unit, target, mode):
    return dict(
        context=snapshot["context"],
        unit=unit["index"],
        unit_key=unit["unit_key"],
        origin_x=unit["x"],
        origin_y=unit["y"],
        map=0,
        x=target[0],
        y=target[1],
        mode=mode,
        stop_near_enemies=True,
    )


def compact(result):
    return {key: value for key, value in result.items() if key != "ui"}


def click(client, term):
    ui = client.request("get_native_ui")
    control = next(
        control
        for panel in ui["panels"]
        for control in panel.get("controls", [])
        if term.lower()
        in (
            str(control.get("label", "")) + " " + str(control.get("description", ""))
        ).lower()
    )
    return client.request(
        "native_action",
        context=ui["context"],
        operation_id=uuid.uuid4().hex,
        state_id=ui["state_id"],
        kind="click",
        target=control["id"],
    )


def load(client, save):
    client.request("load_save", operation_id=uuid.uuid4().hex, save_path=str(save))
    deadline = time.monotonic() + 100
    while time.monotonic() < deadline:
        if client.request("get_world_summary").get("ready"):
            close_orders(client)
            return
        time.sleep(0.1)
    raise AssertionError("Save did not reach a human map")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--connection", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--unit", type=int, required=True)
    parser.add_argument("--normal-target", type=int, nargs=2, required=True)
    parser.add_argument("--waiting-strategic-target", type=int, nargs=2, required=True)
    parser.add_argument("--ready-strategic-target", type=int, nargs=2, required=True)
    parser.add_argument("--end-turn", action="store_true")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    report = {}
    with BridgeClient(args.connection) as client:
        client.socket.settimeout(120)
        close_orders(client)
        before, unit = formation(client, args.unit)
        selected = client.request("get_native_ui")["hud"]["selected_unit"]
        request = arguments(before, unit, args.normal_target, "normal")
        preview = client.request("get_movement_preview", **request)
        assert preview["status"] == "ready", preview
        assert formation(client, args.unit)[1] == unit, "Preview moved formation"
        operation = uuid.uuid4().hex
        moved = client.request("planned_move_step", **request, operation_id=operation)
        replay = client.request("planned_move_step", **request, operation_id=operation)
        assert moved == replay, "Operation replay must return the same result"
        assert moved["status"] in ("moved", "arrived"), moved
        assert client.request("get_native_ui")["hud"]["selected_unit"] == selected
        current, current_unit = formation(client, args.unit)
        waiting = client.request(
            "planned_move_step",
            operation_id=uuid.uuid4().hex,
            **arguments(
                current, current_unit, args.waiting_strategic_target, "strategic"
            ),
        )
        assert waiting["status"] == "waiting", waiting
        assert waiting["available_capacity"] < waiting["required_capacity"], waiting
        assert formation(client, args.unit)[1] == current_unit, (
            "Waiting consumed unit resources"
        )
        strategic = client.request(
            "planned_move_step",
            operation_id=uuid.uuid4().hex,
            **arguments(
                current, current_unit, args.ready_strategic_target, "strategic"
            ),
        )
        assert strategic["status"] == "arrived", strategic
        report.update(
            normal=compact(moved),
            strategic_wait=compact(waiting),
            strategic_move=compact(strategic),
            operation_replay=True,
        )
        frontend = client.request("get_frontend_state")
        state = {
            "orders": [
                {
                    "unit_key": unit["unit_key"],
                    "mode": "normal",
                    "status": "paused",
                    "expected": [strategic["x"], strategic["y"]],
                    "waypoints": [args.normal_target],
                    "last_round": before["round"],
                }
            ]
        }
        mutate(client, "set_frontend_state", scope=frontend["scope"], state=state)
        try:
            mutate(client, "set_frontend_state", scope="wrong-scope", state=state)
            raise AssertionError("Accepted state from another loaded save")
        except RuntimeError as error:
            assert str(error).startswith("stale_context:"), error
    save = (args.output / "planned-orders.se1").resolve()
    with_dialogs(
        args.connection,
        lambda client: mutate(client, kind="save"),
        lambda query: ("1", str(save)),
    )
    sidecar = Path(str(save) + ".segodot.json")
    data = json.loads(sidecar.read_text())
    assert data["save_sha256"] == hashlib.sha256(save.read_bytes()).hexdigest()
    with BridgeClient(args.connection) as client:
        client.socket.settimeout(120)
        load(client, save)
        restored = client.request("get_frontend_state")
        assert restored["state"] == state
        assert restored["scope"] != frontend["scope"]
        damaged = dict(data, save_sha256="0" * 64)
        try:
            sidecar.write_text(json.dumps(damaged))
            load(client, save)
            rejected = client.request("get_frontend_state")
            assert (
                rejected["state"] == {}
                and "does not match" in rejected["storage_error"]
            )
        finally:
            sidecar.write_text(json.dumps(data))
        load(client, save)
    report["sidecar_roundtrip"] = True
    report["wrong_scope_and_hash_rejected"] = True
    if args.end_turn:
        with_dialogs(
            args.connection, lambda client: click(client, "End your turn."), affirmative
        )
        deadline = time.monotonic() + 480
        transitions = []
        with BridgeClient(args.connection) as client:
            client.socket.settimeout(120)
            while time.monotonic() < deadline:
                summary = client.request("get_world_summary")
                transition = {
                    key: summary.get(key)
                    for key in ("round", "player_regime", "screen", "ready")
                }
                if not transitions or transitions[-1] != transition:
                    transitions.append(transition)
                    print(transition, flush=True)
                if (
                    summary.get("round", 0) > before["round"]
                    and summary.get("player_regime") == before["player_regime"]
                ):
                    if summary["screen"] == "GameLoopScreenClass2":
                        click(client, "Click to start the turn.")
                    elif summary[
                        "screen"
                    ] == "DynamicCinematicsScreenClass" and summary.get("in_turn"):
                        mutate(client, kind="key", key=27, pressed=True)
                if summary.get("ready") and summary["round"] > before["round"]:
                    close_orders(client)
                    current, unit = formation(client, args.unit)
                    preview = client.request(
                        "get_movement_preview",
                        **arguments(current, unit, args.normal_target, "normal"),
                    )
                    assert preview["ap"] > 0, preview
                    report["new_turn_preview"] = preview
                    break
                time.sleep(0.3)
            else:
                raise AssertionError("Next human turn did not become ready")
        report["turn_transitions"] = transitions
    (args.output / "planner-checks.json").write_text(
        json.dumps(report, indent=2) + "\n"
    )
    print("Live planner checks: PASS")


if __name__ == "__main__":
    main()

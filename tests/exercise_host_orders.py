#!/usr/bin/env python3
"""Exercise original controllers on an explicitly supplied disposable session.

This modifies the loaded copy. Modal answers are sent on a separate connection, just as Godot
answers a synchronous game prompt while the action request is still pending.
"""

import argparse
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import sys
import time
import uuid

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from bridge_client import BridgeClient
from compare_sessions import action, capture, click


def with_dialogs(connection, callback, answer):
    with (
        BridgeClient(connection) as client,
        BridgeClient(connection) as dialog,
        ThreadPoolExecutor() as pool,
    ):
        client.socket.settimeout(180)
        future = pool.submit(callback, client)
        seen, prompts = set(), []
        deadline = time.monotonic() + 150
        while not future.done() and time.monotonic() < deadline:
            try:
                query = dialog.request("get_dialog")
            except RuntimeError as error:
                if str(error).startswith("busy:"):
                    continue
                raise
            if query.get("active") and query["dialog_id"] not in seen:
                seen.add(query["dialog_id"])
                prompts.append(query)
                button, text = answer(query)
                dialog.request(
                    "dialog_action",
                    dialog_id=query["dialog_id"],
                    button=button,
                    text=text,
                )
            time.sleep(0.03)
        return future.result(timeout=5), prompts


def affirmative(query):
    ids = [b["id"] for b in query["buttons"]]
    return ("6" if "6" in ids else "1", query.get("default", ""))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--connection", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("flow", choices=("move", "save", "end-turn", "recruit"))
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    report = {}
    with BridgeClient(args.connection) as client:
        client.socket.settimeout(120)
        for _ in range(3):
            action(client, kind="key", key=27)
        before = client.request("get_snapshot", map=0)
    if args.flow == "move":
        unit = next(u for u in before["units"] if u["index"] == 334)
        with BridgeClient(args.connection) as client:
            result = client.request(
                "move_unit",
                operation_id=uuid.uuid4().hex,
                context=before["context"],
                unit=unit["index"],
                map=0,
                origin_x=unit["x"],
                origin_y=unit["y"],
                x=36,
                y=39,
            )
            after = client.request("get_snapshot", map=0)
            moved = next(u for u in after["units"] if u["index"] == unit["index"])
            report = dict(result=result, before=unit, after=moved)
            assert result["status"] == "moved", report
            assert (moved["x"], moved["y"]) == (36, 39) and moved["ap"] < unit["ap"], (
                report
            )
    elif args.flow == "save":
        save = (args.output / "roundtrip.se1").resolve()
        with BridgeClient(args.connection) as client:
            click(client, "PREFERENCES")
        result, prompts = with_dialogs(
            args.connection, lambda c: click(c, "Save"), lambda q: ("1", str(save))
        )
        assert save.is_file() and save.stat().st_size > 10000
        with BridgeClient(args.connection) as client:
            client.socket.settimeout(120)
            client.request(
                "load_save", operation_id=uuid.uuid4().hex, save_path=str(save)
            )
            deadline = time.monotonic() + 90
            while (
                not client.request("get_world_summary").get("ready")
                and time.monotonic() < deadline
            ):
                time.sleep(0.25)
            after = client.request("get_snapshot", map=0)
            for key in ("round", "player_regime", "units", "hexes"):
                assert before[key] == after[key], key
            assert before["context"] != after["context"]
        report = dict(result=result, prompts=prompts, roundtrip=True)
    elif args.flow == "end-turn":
        result, prompts = with_dialogs(
            args.connection, lambda c: click(c, "End your turn."), affirmative
        )
        report = dict(result=result, prompts=prompts)
        with BridgeClient(args.connection) as client:
            deadline = time.monotonic() + 300
            transitions = []
            while time.monotonic() < deadline:
                try:
                    summary = client.request("get_world_summary")
                except RuntimeError as error:
                    if str(error).startswith("busy:"):
                        continue
                    raise
                state = {
                    k: summary.get(k)
                    for k in ("round", "player_regime", "screen", "ready")
                }
                if not transitions or state != transitions[-1]:
                    transitions.append(state)
                    print(state, flush=True)
                if (
                    summary["round"] > before["round"]
                    and summary["player_regime"] == before["player_regime"]
                ):
                    f = client.request("get_ui_frame")
                    if not f["busy"] and f["screen"] == "GameLoopScreenClass2":
                        click(client, "Click to start the turn.")
                    elif (
                        summary["in_turn"]
                        and f["screen"] == "DynamicCinematicsScreenClass"
                    ):
                        action(client, kind="key", key=27)
                if summary.get("ready") and summary["round"] > before["round"]:
                    break
                time.sleep(0.5)
            report["transitions"] = transitions
            report["next_human_turn"] = (
                summary.get("ready") and summary["round"] > before["round"]
            )
            assert report["next_human_turn"], report
    else:
        with BridgeClient(args.connection) as client:
            unit = next(u for u in before["units"] if u["index"] == 150)
            client.request(
                "select_unit",
                operation_id=uuid.uuid4().hex,
                context=before["context"],
                unit=150,
                map=0,
                origin_x=unit["x"],
                origin_y=unit["y"],
            )
            action(client, "open_system", system="recruitment")
            action(client, kind="click", button=1, x=700, y=510)
        result, prompts = with_dialogs(
            args.connection,
            lambda c: action(c, kind="click", button=1, x=1360, y=250),
            affirmative,
        )
        with BridgeClient(args.connection) as client:
            action(client, kind="key", key=27)
            after = client.request("get_snapshot", map=0)
            new_units = [
                u
                for u in after["units"]
                if u["index"] not in {old["index"] for old in before["units"]}
            ]
            report = dict(result=result, prompts=prompts, new_units=new_units)
            assert len(new_units) == 6 and sum(u["is_hq"] for u in new_units) == 1, (
                report
            )
    with BridgeClient(args.connection) as client:
        capture(client, args.connection, args.output / args.flow)
    (args.output / (args.flow + "-report.json")).write_text(
        json.dumps(report, indent=2)
    )
    print(args.flow, "passed", flush=True)


if __name__ == "__main__":
    main()

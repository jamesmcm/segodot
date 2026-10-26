#!/usr/bin/env python3
"""Compare copied-save library/original sessions and capture each controller's output.

Run only against disposable writable sessions. --exercise-ui opens and closes gameplay screens;
this does not claim that opening a screen proves every order on that screen.
"""

import argparse
import json
from pathlib import Path
import struct
import sys
import time
import uuid

from bridge_client import BridgeClient


def frame(client):
    return client.request("get_ui_frame")


def action(client, command="ui_input", **arguments):
    f = frame(client)
    return client.request(
        command,
        operation_id=uuid.uuid4().hex,
        context=f["context"],
        frame_id=f["frame_id"],
        **arguments,
    )


def click(client, term):
    f = frame(client)
    for control in sorted(
        f["controls"], key=lambda c: c["label"].lower() != term.lower()
    ):
        if term.lower() in control["label"].lower():
            return action(
                client,
                kind="click",
                x=control["x"] + max(1, control["width"] // 2),
                y=control["y"] + max(1, control["height"] // 2),
                button=1,
            )
    raise RuntimeError(f"No control matching {term!r}")


def capture(client, connection, destination):
    from PIL import Image

    f = frame(client)
    path = Path(json.loads(connection.read_text())["frame_path"])
    # Check publication both before and after the read. The producer writes the other slot.
    for _ in range(20):
        with path.open("rb") as stream:
            header = stream.read(64)
            seq, width, height, json_size, pixel_size, slot, slot_size = struct.unpack(
                "<QIIIIII", header[:32]
            )
            stream.seek(64 + slot * slot_size + 8)
            metadata = json.loads(stream.read(json_size))
            pixels = stream.read(pixel_size)
            stream.seek(0)
            if stream.read(64) != header:
                continue
        Image.frombytes("RGBA", (width, height), pixels, "raw", "BGRA").save(
            destination.with_suffix(".png")
        )
        destination.with_suffix(".json").write_text(
            json.dumps(dict(frame=f, metadata=metadata), indent=2)
        )
        return f
    raise RuntimeError("Could not capture a stable shared frame")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--library", type=Path, required=True)
    parser.add_argument("--original", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--exercise-ui", action="store_true")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    report = {}
    with BridgeClient(args.library) as library, BridgeClient(args.original) as original:
        clients = [
            ("library", library, args.library),
            ("original", original, args.original),
        ]
        snapshots = [c.request("get_snapshot", map=0) for _, c, _ in clients]
        for key in (
            "game_version",
            "round",
            "player_regime",
            "map",
            "regimes",
            "terrains",
            "units",
            "hexes",
        ):
            report[key] = snapshots[0][key] == snapshots[1][key]
        for name, client, connection in clients:
            capture(client, connection, args.output / (name + "-play"))
        if args.exercise_ui:
            for system in (
                "councils",
                "leaders",
                "research",
                "decisions",
                "recruitment",
                "construction",
            ):
                results = []
                for name, client, connection in clients:
                    try:
                        # Original popup cancellation uses Escape or its exposed Close control.
                        action(client, kind="key", key=27)
                        snapshot = client.request("get_snapshot", map=0)
                        unit = next(u for u in snapshot["units"] if u["index"] == 150)
                        client.request(
                            "select_unit",
                            operation_id=uuid.uuid4().hex,
                            context=snapshot["context"],
                            unit=unit["index"],
                            map=0,
                            origin_x=unit["x"],
                            origin_y=unit["y"],
                        )
                        action(client, "open_system", system=system)
                        time.sleep(
                            0.15
                        )  # Let the screen publish its initial controller output.
                        f = capture(
                            client, connection, args.output / (name + "-" + system)
                        )
                        results.append(
                            dict(
                                screen=f["screen"],
                                order_type=f["order_type"],
                                labels=[c["label"] for c in f["controls"]],
                            )
                        )
                    except Exception as error:
                        results.append(dict(error=str(error)))
                    finally:
                        try:
                            click(client, "close")
                        except RuntimeError:
                            action(client, kind="key", key=27)
                report[system] = dict(
                    match=results[0] == results[1] and "error" not in results[0],
                    library=results[0],
                    original=results[1],
                )
        (args.output / "report.json").write_text(json.dumps(report, indent=2))
        print(
            json.dumps(
                {
                    key: value if isinstance(value, bool) else value["match"]
                    for key, value in report.items()
                },
                indent=2,
            )
        )
        if not all(
            value if isinstance(value, bool) else value["match"]
            for value in report.values()
        ):
            sys.exit(1)


if __name__ == "__main__":
    main()

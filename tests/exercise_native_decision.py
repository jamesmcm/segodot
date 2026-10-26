#!/usr/bin/env python3
"""Check a pending Zone Orders decision on an explicitly disposable writable session.
The test changes and restores salary/policy controls, then confirms the copied orders.
"""

import argparse
import json
from pathlib import Path
import sys
import time
import uuid

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from bridge_client import BridgeClient


def action(client, **kwargs):
    ui = client.request("get_native_ui")
    return client.request(
        "native_action",
        operation_id=uuid.uuid4().hex,
        context=ui["context"],
        state_id=ui["state_id"],
        **kwargs,
    )


def click(client, label):
    ui = client.request("get_native_ui")
    hit = next(
        e
        for panel in ui["panels"]
        for e in panel["controls"]
        if label.lower() in e.get("label", "").lower()
    )
    return action(client, kind="click", target=hit["id"])


def document(client):
    return next(
        e
        for p in client.request("get_native_ui")["panels"]
        for e in p["controls"]
        if e["type"] == "uds"
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--connection", type=Path, required=True)
    parser.add_argument(
        "--zone-orders-row",
        type=int,
        required=True,
        help="Zero-based row in Zone Decisions",
    )
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    with BridgeClient(args.connection) as client:
        action(client, kind="key", key=27)
        click(client, "DEC.")
        click(client, "ZONE DECISIONS")
        ui = client.request("get_native_ui")
        listing = next(
            e
            for p in ui["panels"]
            for e in p["controls"]
            if e["type"] == "list"
            and any("Zone Orders" in r["text"] for r in e["rows"])
        )
        assert "Zone Orders" in listing["rows"][args.zone_orders_row]["text"]
        action(client, kind="select", target=listing["id"], row=args.zone_orders_row)
        doc = document(client)
        sliders = [e for e in doc["uds_controls"] if e["type"] == "slider"]
        assert len(sliders) >= 7
        assert len(doc["uds_captions"]) >= 7
        assert doc["content_height"] >= doc["rect"][3]
        salary = next(e for e in sliders if e["key"] == "SLIDER1")
        before = int(salary["value"])
        changed = min(int(salary["max"]), before + 1)
        # Keep the descriptor's state across an unrelated revision, as a retained
        # Godot document does between polls. Its identity must remain usable.
        old_ui = client.request("get_native_ui")
        action(client, kind="key", key=16, pressed=True)
        client.request(
            "native_action",
            operation_id=uuid.uuid4().hex,
            context=old_ui["context"],
            state_id=old_ui["state_id"],
            control_token=doc["control_token"],
            kind="uds",
            target=doc["id"],
            hit=salary["hit"],
            value=changed,
            scroll_y=0,
        )
        action(client, kind="key", key=16, pressed=False)
        assert (
            int(
                next(
                    e
                    for e in document(client)["uds_controls"]
                    if e.get("key") == "SLIDER1"
                )["value"]
            )
            == changed
        )
        action(
            client,
            kind="uds",
            target=doc["id"],
            hit=salary["hit"],
            value=before,
            scroll_y=0,
        )
        flags = [
            e
            for e in document(client)["uds_controls"]
            if e["type"] == "flag" and e.get("key") == "FLAG"
        ]
        selected = next(e for e in flags if e["checked"])
        alternative = next(e for e in flags if not e["checked"])
        action(
            client, kind="uds", target=doc["id"], hit=alternative["hit"], scroll_y=350
        )
        assert next(
            e
            for e in document(client)["uds_controls"]
            if e["hit"] == alternative["hit"]
        )["checked"]
        action(client, kind="uds", target=doc["id"], hit=selected["hit"], scroll_y=350)
        assert next(
            e for e in document(client)["uds_controls"] if e["hit"] == selected["hit"]
        )["checked"]
        if args.output:
            args.output.write_text(json.dumps(client.request("get_native_ui")))
        confirm = next(
            e for e in document(client)["uds_controls"] if e.get("key") == "CONFIRM"
        )
        started = time.monotonic()
        action(client, kind="uds", target=doc["id"], hit=confirm["hit"], scroll_y=0)
        reply = document(client)
        assert any(
            "wishes have been executed" in e.get("text", "")
            for e in reply["uds_elements"]
        )
        print(
            json.dumps(
                {
                    "decision": "Zone Orders",
                    "sliders": len(sliders),
                    "flags_verified": True,
                    "confirmation_ms": round((time.monotonic() - started) * 1000),
                }
            )
        )


if __name__ == "__main__":
    main()

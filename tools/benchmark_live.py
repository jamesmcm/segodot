#!/usr/bin/env python3
"""Measure the live input-to-frame path. Read-only except for view pan/zoom.

Run against an isolated human turn:
  python tools/benchmark_live.py --connection .local/development/connection.json
"""

import argparse
import json
import os
import socket
import statistics
import struct
import time
from pathlib import Path

HEADER = 64


class Client:
    def __init__(self, connection):
        self.config = json.loads(Path(connection).read_text())
        self.socket = socket.create_connection(
            ("127.0.0.1", self.config["port"]), timeout=12
        )
        self.stream = self.socket.makefile("rwb")
        self.sequence = 0
        self.frame_path = Path(self.config["frame_path"])
        reply = self.request("hello", token=self.config["token"], protocol=1)
        assert reply["status"] == "ok"
        self.hello = reply["data"]

    def request(self, command, **arguments):
        self.sequence += 1
        message = dict(id=self.sequence, command=command, **arguments)
        self.stream.write((json.dumps(message) + "\n").encode())
        self.stream.flush()
        return json.loads(self.stream.readline())

    def send(self, command, **arguments):
        self.sequence += 1
        message = dict(id=self.sequence, command=command, **arguments)
        self.stream.write((json.dumps(message) + "\n").encode())
        self.stream.flush()
        return self.sequence

    def read(self):
        return json.loads(self.stream.readline())

    def frame(self):
        with self.frame_path.open("rb") as stream:
            header = stream.read(HEADER)
            if len(header) != HEADER:
                return None
            version, width, height, json_size, pixel_size, slot, slot_size = (
                struct.unpack("<QIIIIII", header[:32])
            )
            if slot > 1 or slot_size < 8:
                # Legacy single-buffer header: odd versions are mid-write.
                if version % 2:
                    return None
                stream.seek(HEADER)
                metadata = stream.read(json_size)
                stream.seek(0)
                confirmed = struct.unpack("<Q", stream.read(8))[0]
            else:
                stream.seek(HEADER + slot * slot_size + 8)
                metadata = stream.read(json_size)
                stream.seek(0)
                confirmed = struct.unpack("<Q", stream.read(8))[0]
        if version != confirmed:
            return None
        data = json.loads(metadata)
        data["_version"] = version
        data["_pixels"] = pixel_size
        return data


def wait_frame(client, after, timeout=0.25):
    deadline = time.perf_counter() + timeout
    while time.perf_counter() < deadline:
        frame = client.frame()
        if frame and frame["_version"] > after:
            return frame
        time.sleep(0.0005)
    return None


def percentile(values, fraction):
    if not values:
        return None
    ordered = sorted(values)
    return round(ordered[min(len(ordered) - 1, int((len(ordered) - 1) * fraction))], 2)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--connection", type=Path, required=True)
    parser.add_argument("--pan-steps", type=int, default=60)
    parser.add_argument("--zoom-steps", type=int, default=16)
    parser.add_argument("--interval", type=float, default=1 / 60)
    parser.add_argument("--settle", type=float, default=0.02)
    args = parser.parse_args()

    client = Client(args.connection)
    summary = client.request("get_world_summary")
    assert summary["status"] == "ok" and summary["data"]["ready"], summary
    context = summary["data"]["context"]
    frame = client.frame()
    if frame is None:
        raise SystemExit("No shared frame yet; open the Game tab once.")

    started = time.perf_counter()
    window = client.request("get_ui_frame")
    window_ms = (time.perf_counter() - started) * 1000
    encoded = json.dumps(window)
    assert window["status"] == "ok"

    pan = []
    pan_queue = []
    pan_publish = []
    pan_server = []
    pan_wait = []
    failures = []
    publications = 0
    missed = 0
    last = frame["_version"]
    for _ in range(args.pan_steps):
        operation = os.urandom(16).hex()
        start = time.perf_counter()
        client.send(
            "ui_input",
            operation_id=operation,
            context=context,
            frame_id=frame["frame_id"],
            kind="pan",
            dx=1,
            dy=0,
        )
        observed = wait_frame(client, last)
        elapsed = (time.perf_counter() - start) * 1000
        response = client.read()
        if response["status"] != "ok":
            failures.append(response["error"]["code"])
            time.sleep(0.03)
            latest = client.frame()
            if latest is not None:
                last = latest["_version"]
                frame = latest
            continue
        pan.append(elapsed)
        pan_server.append(response.get("data", {}).get("server_ms", 0))
        pan_wait.append(response.get("data", {}).get("queue_ms", 0))
        if observed is not None:
            pan_queue.append(observed.get("queue_ms", 0))
            pan_publish.append(observed.get("last_publish_ms", 0))
        if observed is None:
            missed += 1
        else:
            publications += observed["_version"] - last - 1
            last = observed["_version"]
            frame = observed
        time.sleep(args.settle)
        latest = client.frame()
        if latest is not None:
            last = latest["_version"]
            frame = latest
        time.sleep(max(0.0, args.interval - (time.perf_counter() - start)))

    zoom = []
    for index in range(args.zoom_steps):
        operation = os.urandom(16).hex()
        start = time.perf_counter()
        client.send(
            "ui_input",
            operation_id=operation,
            context=context,
            frame_id=frame["frame_id"],
            kind="wheel",
            delta=1 if index % 2 == 0 else -1,
            x=frame["width"] // 2,
            y=frame["height"] // 2,
        )
        observed = wait_frame(client, last)
        elapsed = (time.perf_counter() - start) * 1000
        response = client.read()
        if response["status"] != "ok":
            failures.append(response["error"]["code"])
            time.sleep(0.03)
            latest = client.frame()
            if latest is not None:
                last = latest["_version"]
                frame = latest
            continue
        zoom.append(elapsed)
        if observed is not None:
            last = observed["_version"]
            frame = observed
        time.sleep(0.08)
        latest = client.frame()
        if latest is not None:
            last = latest["_version"]
            frame = latest

    result = {
        "shared_frames": bool(client.config.get("frame_path")),
        "get_ui_frame_ms": round(window_ms, 2),
        "get_ui_frame_bytes": len(encoded),
        "get_ui_frame_has_png": "png" in window.get("data", {}),
        "failures": failures,
        "pan": {
            "request_queue_p50_ms": percentile(pan_wait, 0.5),
            "server_p50_ms": percentile(pan_server, 0.5),
            "publish_p50_ms": percentile(pan_publish, 0.5),
            "frames": publications,
            "dropped": missed,
            "p50_ms": percentile(pan, 0.5),
            "p95_ms": percentile(pan, 0.95),
            "max_ms": round(max(pan), 2) if pan else None,
        },
        "zoom": {
            "p50_ms": percentile(zoom, 0.5),
            "p95_ms": percentile(zoom, 0.95),
            "max_ms": round(max(zoom), 2) if zoom else None,
        },
        "last_metadata": {
            key: frame.get(key)
            for key in (
                "frame_id",
                "last_publish_ms",
                "last_paint_ms",
                "queue_ms",
                "dispatch_ms",
                "camera",
            )
        },
    }
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Small reference client and snapshot recorder. No third-party dependencies."""

import argparse
import json
from pathlib import Path
import socket

ROOT = Path(__file__).resolve().parents[1]
MAX_RESPONSE = 32 * 1024 * 1024


class BridgeClient:
    def __init__(self, connection):
        config = json.loads(Path(connection).read_text())
        if config.get("host", "127.0.0.1") != "127.0.0.1":
            raise ValueError("Only loopback bridge connections are supported")
        self.socket = socket.create_connection(
            ("127.0.0.1", config["port"]), timeout=12
        )
        self.stream = self.socket.makefile("rwb")
        self.sequence = 0
        self.hello = self.request("hello", token=config["token"], protocol=1)

    def request(self, command, **arguments):
        self.sequence += 1
        self.stream.write(
            (
                json.dumps(dict(id=self.sequence, command=command, **arguments)) + "\n"
            ).encode()
        )
        self.stream.flush()
        raw = self.stream.readline(MAX_RESPONSE + 1)
        if len(raw) > MAX_RESPONSE or not raw.endswith(b"\n"):
            raise ValueError("Truncated or oversized bridge response")
        response = json.loads(raw)
        if response["id"] != self.sequence:
            raise ValueError("Response id mismatch")
        if response["status"] != "ok":
            raise RuntimeError(
                f"{response['error']['code']}: {response['error']['message']}"
            )
        return response["data"]

    def close(self):
        self.stream.close()
        self.socket.close()

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "command",
        choices=["hello", "get_world_summary", "get_snapshot", "get_hex_details"],
        default="get_world_summary",
        nargs="?",
    )
    parser.add_argument(
        "--connection", type=Path, default=ROOT / ".local/connection.json"
    )
    parser.add_argument("--map", type=int)
    parser.add_argument("--x", type=int)
    parser.add_argument("--y", type=int)
    parser.add_argument(
        "--output", type=Path, help="Record response data for frontend replay"
    )
    args = parser.parse_args()
    with BridgeClient(args.connection) as client:
        result = (
            client.hello
            if args.command == "hello"
            else client.request(
                args.command,
                **{
                    k: v
                    for k, v in {"map": args.map, "x": args.x, "y": args.y}.items()
                    if v is not None
                },
            )
        )
    encoded = json.dumps(result, indent=2, ensure_ascii=False) + "\n"
    if args.output:
        args.output.write_text(encoded)
        print(f"Recorded {args.command} to {args.output}")
    else:
        print(encoded, end="")


if __name__ == "__main__":
    main()

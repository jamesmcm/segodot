#!/usr/bin/env python3
"""Build and launch Shadow Empire + Godot on Xvfb or the current X display.

All game files and the Proton prefix are copied into ignored .local/ directories.
The original installation and saves are never used as writable runtime paths.
"""

import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import secrets
import signal
import shutil
import socket
import subprocess
import sys
import time
import tempfile

ROOT = Path(__file__).resolve().parents[1]
LOCAL = ROOT / ".local"
DEFAULT_STEAM = Path.home() / ".steam/steam"


def start_frontend(spawn, command, runtime, env):
    try:
        return spawn(command, "godot-live.log", env=env)
    except FileNotFoundError as error:
        raise SystemExit(
            f"Could not start Godot ({error}). Install Godot 4.7+ on PATH or pass "
            "--godot PATH, and run python3 tools/check_environment.py."
        ) from None
    except OSError as error:
        raise SystemExit(
            f"Could not start Godot ({error}). See {runtime / 'godot-live.log'}."
        ) from None


def check_frontend_exit(frontend, runtime):
    if frontend is None:
        return
    status = frontend.poll()
    if status in (None, 0):
        return
    detail = f"status {status}" if status > 0 else f"signal {-status}"
    path = runtime / "godot-live.log"
    details = (
        "\n".join(path.read_text(errors="replace").splitlines()[-20:])
        if path.exists()
        else ""
    )
    message = f"Godot exited ({detail}). See {path}." + (
        f"\n{details}" if details else ""
    )
    print(message, file=sys.stderr)
    raise SystemExit(status if status > 0 else 128 - status)


def copy_save(source, destination):
    """Stage a save with its companion; never reuse another save's metadata."""
    source, destination = Path(source), Path(destination)
    if source.resolve() == destination.resolve():
        return
    shutil.copy2(source, destination)
    companion = Path(str(source) + ".segodot.json")
    staged_companion = Path(str(destination) + ".segodot.json")
    if companion.is_file():
        shutil.copy2(companion, staged_companion)
    else:
        staged_companion.unlink(missing_ok=True)


def clone(source, destination):
    if destination.exists():
        return
    temporary = destination.with_suffix(".copying")
    if temporary.exists():
        raise RuntimeError(
            f"Incomplete earlier copy at {temporary}; remove it before retrying"
        )
    print(f"Copying {source} to {destination}", flush=True)
    subprocess.run(
        ["cp", "-a", "--reflink=auto", str(source), str(temporary)], check=True
    )
    temporary.rename(destination)


def prepare(args):
    if not (args.game_dir / "ShadowEmpire.exe").is_file():
        raise RuntimeError(f"ShadowEmpire.exe not found in {args.game_dir}")
    if not (args.prefix / "pfx/user.reg").is_file():
        raise RuntimeError(f"Initialized Proton prefix not found in {args.prefix}")
    if args.game_dir.resolve().is_relative_to(
        LOCAL.resolve()
    ) or args.prefix.resolve().is_relative_to(LOCAL.resolve()):
        raise RuntimeError(
            "Source game/prefix must be outside this project's .local runtime directory"
        )
    subprocess.run(
        ["bash", str(ROOT / "tools/build_bridge.sh")],
        check=True,
        env=dict(os.environ, SHADOW_EMPIRE_DIR=str(args.game_dir)),
    )
    subprocess.run(["bash", str(ROOT / "tools/build_proton.sh")], check=True)
    clone(args.game_dir, LOCAL / "game")
    clone(args.prefix, LOCAL / "compatdata")
    # Private copies of Documents are required even if a source prefix used symlinks.
    user_dir = LOCAL / "compatdata/pfx/drive_c/users/steamuser"
    directory = user_dir / "Documents"
    if directory.is_symlink():
        directory.unlink()
        directory.mkdir()
    alias = user_dir / "My Documents"
    if alias.is_symlink():
        alias.unlink()
    elif alias.exists():
        if any(alias.iterdir()):
            raise RuntimeError(
                "The copied prefix has a separate nonempty My Documents folder; migrate it into Documents first"
            )
        alias.rmdir()
    # Proton expects this compatibility alias; a real directory triggers path migration.
    alias.symlink_to("Documents", target_is_directory=True)
    (user_dir / "Documents/My Games/Shadow Empire").mkdir(parents=True, exist_ok=True)
    for name in (
        "ShadowEmpireHarmony.exe",
        "ShadowEmpireHarmony.exe.config",
        "0Harmony.dll",
        "steam_appid.txt",
    ):
        source = ROOT / "seharmony" / name
        subprocess.run(["cp", str(source), str(LOCAL / "game" / name)], check=True)
    mods = LOCAL / "game/HarmonyMods"
    mods.mkdir(exist_ok=True)
    subprocess.run(
        ["cp", str(ROOT / "bridge/bin/Segodot.Bridge.dll"), str(mods)], check=True
    )
    if args.save:
        destination = user_dir / "Documents/My Games/Shadow Empire/segodot-test.se1"
        copy_save(args.save, destination)
        (LOCAL / "game/savedgames").mkdir(exist_ok=True)
        copy_save(args.save, LOCAL / "game/savedgames/segodot-test.se1")
        print(
            "Test save copied as segodot-test.se1 in the isolated Windows Documents folder.",
            flush=True,
        )
    launch_args = [
        "--engine",
        "proton",
        "--game-dir",
        str(args.game_dir),
        "--prefix",
        str(args.prefix),
        "--steam-dir",
        str(args.steam_dir),
        "--proton",
        str(args.proton),
        "--engine-resolution",
        args.engine_resolution,
        "--config",
        str(args.config),
        "--save-dir",
        str(args.save_dir),
    ]
    if args.read_only:
        launch_args.append("--read-only")
    if args.save:
        launch_args.extend(["--save", str(args.save)])
    config = {
        "host": "127.0.0.1",
        "port": args.port,
        "token": secrets.token_hex(32),
        "allow_write": not args.read_only,
        "native_ui": False,
        "frame_path": str(args.frame_path),
        "offscreen_rendering": not args.current_display,
        "virtual_pointer": not args.current_display,
        "startup_save": "savedgames/segodot-test.se1" if args.save else "",
        "save_dir": str(args.save_dir),
        "settings_path": str(args.config),
        "asset_dir": str(args.game_dir / "graphics"),
        "game_dir": str(args.game_dir),
        "runtime_dir": str(LOCAL),
        "launch_args": launch_args,
    }
    for path in (LOCAL / "connection.json", LOCAL / "game/segodot-bridge.json"):
        path.write_text(json.dumps(config) + "\n")
        path.chmod(0o600)
    (LOCAL / "stage.json").write_text(
        json.dumps(
            {
                "game_source": str(args.game_dir),
                "prefix_source": str(args.prefix),
                "runtime_game_sha256": hashlib.sha256(
                    (LOCAL / "game/ShadowEmpire.exe").read_bytes()
                ).hexdigest(),
            },
            indent=2,
        )
        + "\n"
    )


def main():
    global LOCAL
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--version",
        action="version",
        version="SEGodot " + (ROOT / "VERSION").read_text().strip(),
    )
    parser.add_argument(
        "--engine",
        choices=("library", "proton"),
        default="library",
        help="Native assembly host (default) or original Proton oracle",
    )
    parser.add_argument(
        "--steam-api",
        type=Path,
        help="Installed native 64-bit libsteam_api.so for Steam entitlement queries",
    )
    parser.add_argument(
        "--vb-runtime",
        type=Path,
        help="Implementation of Microsoft.VisualBasic.dll (otherwise discovered in installed Proton files)",
    )
    parser.add_argument(
        "--godot",
        type=str,
        default=None,
        help="Godot 4.7+ executable path or command name (overrides GODOT env, saved path, godot, or godot4)",
    )
    parser.add_argument(
        "--game-dir", type=Path, default=os.environ.get("SHADOW_EMPIRE_DIR")
    )
    parser.add_argument(
        "--config", type=Path, default=Path.home() / ".segodot/settings.toml"
    )
    parser.add_argument(
        "--save-dir",
        type=Path,
        help="Default save directory (default ~/.segodot/saves)",
    )
    parser.add_argument(
        "--terrain-mod-dir",
        type=Path,
        help="Optional terrain mod directory containing GraphicsAlt files",
    )
    parser.add_argument(
        "--prefix", type=Path, default=DEFAULT_STEAM / "steamapps/compatdata/1154840"
    )
    parser.add_argument("--steam-dir", type=Path, default=DEFAULT_STEAM)
    parser.add_argument(
        "--proton",
        type=Path,
        default=DEFAULT_STEAM / "steamapps/common/Proton - Experimental/proton",
    )
    parser.add_argument(
        "--save", type=Path, help="Load a private copy of this .se1 save"
    )
    parser.add_argument("--port", type=int, default=19784)
    parser.add_argument("--prepare-only", action="store_true")
    parser.add_argument("--game-only", action="store_true", help="Do not start Godot")
    parser.add_argument(
        "--current-display",
        action="store_true",
        help="Launch both apps on the current DISPLAY instead of starting private Xvfb",
    )
    parser.add_argument(
        "--private-display",
        action="store_true",
        help="Run both apps on private Xvfb (automated testing)",
    )
    parser.add_argument(
        "--runtime-dir", type=Path, default=LOCAL, help="Isolated runtime directory"
    )
    parser.add_argument(
        "--compatibility-ui",
        action="store_true",
        help="Use the original GDI interface as an explicit compatibility view",
    )
    parser.add_argument(
        "--read-only", action="store_true", help="Disable gameplay/input commands"
    )
    parser.add_argument(
        "--engine-resolution",
        default="1920x1080",
        help="Background engine canvas, e.g. 2560x1440",
    )
    parser.add_argument(
        "--metrics-file",
        type=Path,
        help="Write native UI responsiveness counters once per second",
    )
    args = parser.parse_args()
    from settings import configure

    configure(args)
    if args.current_display and args.private_display:
        parser.error("Choose either --current-display or --private-display")
    try:
        engine_width, engine_height = map(int, args.engine_resolution.split("x"))
        if not (1280 <= engine_width <= 3840 and 768 <= engine_height <= 2160):
            raise ValueError()
    except ValueError:
        parser.error(
            "--engine-resolution must be WIDTHxHEIGHT between 1280x768 and 3840x2160"
        )
    LOCAL = args.runtime_dir.expanduser().resolve()
    args.engine_size = (engine_width, engine_height)
    current_display = os.environ.get("DISPLAY", "").strip()
    if args.current_display and not args.prepare_only and not current_display:
        parser.error("--current-display requires DISPLAY to be set to your X session")
    for name in (
        "game_dir",
        "prefix",
        "steam_dir",
        "proton",
        "save",
        "steam_api",
        "vb_runtime",
    ):
        value = getattr(args, name)
        if value is not None:
            setattr(args, name, value.expanduser().resolve())
    if args.engine == "library":
        from library_session import run

        run(args)
        return
    os.umask(0o077)
    LOCAL.mkdir(parents=True, exist_ok=True)
    with (
        (LOCAL / "session.lock").open("w") as lock,
        tempfile.TemporaryDirectory(
            prefix="segodot-", dir="/dev/shm" if Path("/dev/shm").is_dir() else None
        ) as frame_directory,
    ):
        args.frame_path = Path(frame_directory) / "canvas.bgra"
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise SystemExit(
                "Another launcher is already using this isolated runtime."
            ) from None
        # Check before rotating credentials or overwriting the running plugin.
        with socket.socket() as check:
            check.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            try:
                check.bind(("127.0.0.1", args.port))
            except OSError:
                raise SystemExit(
                    f"Port {args.port} is in use; stop the old session or choose --port."
                ) from None
        prepare(args)
        if args.prepare_only:
            print("Prepared isolated runtime in .local/game and .local/compatdata.")
            return
        children = []
        handles = []

        def spawn(command, log, env=None, **kwargs):
            handle = (LOCAL / log).open("w")
            handles.append(handle)
            child = subprocess.Popen(
                command,
                stdout=handle,
                stderr=subprocess.STDOUT,
                env=env,
                start_new_session=True,
                **kwargs,
            )
            children.append(child)
            return child

        def shutdown(*_):
            raise KeyboardInterrupt

        signal.signal(signal.SIGTERM, shutdown)
        signal.signal(signal.SIGINT, shutdown)
        try:
            xvfb = None
            if args.current_display:
                display = current_display
            else:
                # displayfd allocates a private server unless the user opts into DISPLAY.
                read_fd, write_fd = os.pipe()
                xvfb = spawn(
                    [
                        "Xvfb",
                        "-displayfd",
                        str(write_fd),
                        "-screen",
                        "0",
                        args.engine_resolution + "x24",
                        "-nolisten",
                        "tcp",
                    ],
                    "xvfb.log",
                    pass_fds=(write_fd,),
                )
                os.close(write_fd)
                with os.fdopen(read_fd) as pipe:
                    number = pipe.readline().strip()
                if not number.isdigit() or xvfb.poll() is not None:
                    raise RuntimeError("Xvfb did not start; see .local/xvfb.log")
                display = ":" + number
            env = dict(
                os.environ,
                DISPLAY=display,
                STEAM_COMPAT_CLIENT_INSTALL_PATH=str(args.steam_dir),
                STEAM_COMPAT_DATA_PATH=str(LOCAL / "compatdata"),
                WINEDEBUG="-all",
                SteamAppId="1154840",
                SteamGameId="1154840",
            )
            env.pop("WAYLAND_DISPLAY", None)
            game = spawn(
                [str(args.proton), "run", str(LOCAL / "game/ShadowEmpireHarmony.exe")],
                "game-launch.log",
                env=env,
                cwd=LOCAL / "game",
            )
            display_label = (
                "Current X display" if args.current_display else "Private X display"
            )
            print(
                f"{display_label}: {display}. Logs: .local/game-launch.log and .local/godot-live.log",
                flush=True,
            )
            # Wait for the plugin before starting the frontend, whose connection can then authenticate.
            deadline = time.monotonic() + 60
            while time.monotonic() < deadline:
                if game.poll() is not None:
                    raise RuntimeError(
                        "Game exited during startup; see .local/game-launch.log"
                    )
                try:
                    with socket.create_connection(
                        ("127.0.0.1", args.port), timeout=0.2
                    ):
                        break
                except OSError:
                    time.sleep(0.25)
            else:
                raise RuntimeError(
                    "Bridge did not start within 60 seconds; see .local/game/segodot-bridge.log"
                )
            frontend = None
            frontend_display = (
                display
                if args.private_display or args.current_display
                else current_display or display
            )
            if not args.game_only:
                from discovery import find_godot
                from settings import load

                frontend_args = [
                    find_godot(args.godot, load(args.config)),
                    "--path",
                    str(ROOT / "segodot"),
                    "--",
                    "--managed-engine",
                    "--connection",
                    str(LOCAL / "connection.json"),
                ]
                if args.metrics_file:
                    frontend_args.extend(
                        ["--metrics-file", str(args.metrics_file.resolve())]
                    )
                frontend_env = dict(env)
                if frontend_display:
                    frontend_env["DISPLAY"] = frontend_display
                frontend = start_frontend(spawn, frontend_args, LOCAL, frontend_env)
            session = {
                "display": display,
                "launcher_pid": os.getpid(),
                "game_pid": game.pid,
                "frontend_display": frontend_display,
                "frontend_pid": frontend.pid if frontend else None,
                "xvfb_pid": xvfb.pid if xvfb else None,
            }
            (LOCAL / "session.json").write_text(json.dumps(session, indent=2) + "\n")
            print(
                f"Native frontend display: {frontend_display}. Load saves and play from Godot. Ctrl-C stops this session.",
                flush=True,
            )
            while (
                game.poll() is None
                and (xvfb is None or xvfb.poll() is None)
                and (frontend is None or frontend.poll() is None)
            ):
                time.sleep(0.5)
            if game.poll() not in (None, 0):
                raise SystemExit(
                    f"Game exited (status {game.returncode}). See {LOCAL / 'game-launch.log'}."
                )
            check_frontend_exit(frontend, LOCAL)
        except KeyboardInterrupt:
            pass
        finally:
            # Kill only this copied prefix, never a shared Wine server.
            wineserver = args.proton.parent / "files/bin/wineserver"
            if wineserver.is_file():
                try:
                    subprocess.run(
                        [str(wineserver), "-k"],
                        env=dict(os.environ, WINEPREFIX=str(LOCAL / "compatdata/pfx")),
                        stdout=subprocess.DEVNULL,
                        stderr=subprocess.DEVNULL,
                        timeout=10,
                    )
                except subprocess.TimeoutExpired:
                    pass
            for child in reversed(children):
                if child.poll() is None:
                    os.killpg(child.pid, signal.SIGTERM)
                    try:
                        child.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        os.killpg(child.pid, signal.SIGKILL)
                        child.wait()
            for handle in handles:
                handle.close()
            (LOCAL / "session.json").unlink(missing_ok=True)


if __name__ == "__main__":
    main()

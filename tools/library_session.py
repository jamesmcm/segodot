"""Supervise a native Mono assembly session and Godot; the host never receives DISPLAY."""

import fcntl
import hashlib
import json
import os
from pathlib import Path
import secrets
import signal
import socket
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]


def find_steam_api(steam_dir, cache_path=None):
    """Find a user-installed 64-bit native Steamworks library with the needed flat API."""
    from discovery import find_steam_api as discover_steam_api

    return discover_steam_api(extra_steam_dir=steam_dir, cache_path=cache_path)


def stage_game(source, runtime):
    """Keep an installed-path change from silently reusing a different staged game."""
    from launch import clone

    source = source.expanduser().resolve()
    destination = runtime / "game"
    marker = runtime / "game-source.json"
    previous = json.loads(marker.read_text()) if marker.is_file() else {}
    source_hash = hashlib.sha256((source / "ShadowEmpire.exe").read_bytes()).hexdigest()
    staged_exe = destination / "ShadowEmpire.exe"
    changed = previous.get("path", str(source)) != str(source)
    if staged_exe.is_file():
        changed |= hashlib.sha256(staged_exe.read_bytes()).hexdigest() != source_hash
    if destination.exists() and changed:
        backup = runtime / ("game.previous-" + str(time.time_ns()))
        destination.rename(backup)
        print(f"Keeping the previous staged installation at {backup}", flush=True)
    clone(source, destination)
    temporary = marker.with_suffix(".tmp")
    temporary.write_text(
        json.dumps({"path": str(source), "exe_sha256": source_hash}) + "\n"
    )
    temporary.replace(marker)
    return destination


def host_failure(runtime, code):
    path = runtime / "game-launch.log"
    details = (
        "\n".join(path.read_text(errors="replace").splitlines()[-20:])
        if path.exists()
        else ""
    )
    return f"Library host exited (status {code}). See {path}" + (
        f"\n{details}" if details else ""
    )


def run(args):
    from discovery import find_godot, find_vb_runtime
    from launch import check_frontend_exit, start_frontend

    runtime = args.runtime_dir.expanduser().resolve()
    if not (args.game_dir / "ShadowEmpire.exe").is_file():
        raise SystemExit(f"ShadowEmpire.exe not found in {args.game_dir}")
    if args.game_dir.is_relative_to(runtime):
        raise SystemExit("Use an installed source game outside the runtime directory")
    os.umask(0o077)
    runtime.mkdir(parents=True, exist_ok=True)
    with (
        (runtime / "session.lock").open("w") as lock,
        tempfile.TemporaryDirectory(
            prefix="segodot-host-",
            dir="/dev/shm" if Path("/dev/shm").is_dir() else None,
        ) as shared,
    ):
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise SystemExit("Another launcher owns this runtime.") from None
        with socket.socket() as check:
            check.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            try:
                check.bind(("127.0.0.1", args.port))
            except OSError:
                raise SystemExit(f"Port {args.port} is in use.") from None
        stage_game(args.game_dir, runtime)
        # Optional already-installed core fonts provide the same metrics as the reference game.
        # This copies font files only; the host neither stages nor runs a Proton prefix.
        system_fonts = args.prefix / "pfx/drive_c/windows/Fonts"
        fonts_destination = runtime / "game/win/fonts"
        if system_fonts.is_dir() and not fonts_destination.exists():
            import shutil

            fonts_destination.mkdir(parents=True)
            for font in system_fonts.iterdir():
                if font.is_file() and font.name.lower().startswith(
                    ("arial", "georgia", "cour", "segoe", "micross")
                ):
                    shutil.copyfile(font, fonts_destination / font.name.lower())
        subprocess.run(
            ["bash", str(ROOT / "tools/build_host.sh")],
            check=True,
            env=dict(os.environ, SHADOW_EMPIRE_DIR=str(runtime / "game")),
        )
        steam_api = args.steam_api or find_steam_api(
            args.steam_dir, cache_path=runtime / "steam-api-cache.json"
        )
        vb_runtime = args.vb_runtime or find_vb_runtime(args.steam_dir)
        launch_args = [
            "--engine",
            "library",
            "--game-dir",
            str(args.game_dir),
            "--steam-dir",
            str(args.steam_dir),
            "--engine-resolution",
            args.engine_resolution,
            "--config",
            str(args.config),
        ]
        if args.compatibility_ui:
            launch_args.append("--compatibility-ui")
        if args.read_only:
            launch_args.append("--read-only")
        if steam_api:
            launch_args += ["--steam-api", str(steam_api)]
        if vb_runtime:
            launch_args += ["--vb-runtime", str(vb_runtime)]
        if args.save:
            launch_args += ["--save", str(args.save)]
        config = dict(
            host="127.0.0.1",
            port=args.port,
            token=secrets.token_hex(32),
            native_ui=not args.compatibility_ui,
            backend="mono-library",
            allow_write=not args.read_only,
            offscreen_rendering=True,
            virtual_pointer=False,
            startup_save="",
            frame_path=str(Path(shared) / "canvas.bgra")
            if args.compatibility_ui
            else "",
            runtime_dir=str(runtime),
            save_dir=str(args.save_dir),
            settings_path=str(args.config),
            terrain_mod_dir=str(args.terrain_mod_dir),
            asset_dir=str(runtime / "game/graphics"),
            game_dir=str(runtime / "game"),
            launch_args=launch_args,
        )
        for path in (runtime / "connection.json", runtime / "game/segodot-bridge.json"):
            path.write_text(json.dumps(config) + "\n")
            path.chmod(0o600)
        if args.prepare_only:
            print(
                f"Prepared native library host in {runtime}; no Proton prefix required."
            )
            return
        children, handles = [], []

        def spawn(command, log, env, **kwargs):
            handle = (runtime / log).open("w")
            handles.append(handle)
            process = subprocess.Popen(
                command,
                stdout=handle,
                stderr=subprocess.STDOUT,
                env=env,
                start_new_session=True,
                **kwargs,
            )
            children.append(process)
            return process

        def stop(*_):
            raise KeyboardInterrupt

        signal.signal(signal.SIGTERM, stop)
        signal.signal(signal.SIGINT, stop)
        try:
            host_env = dict(os.environ, SteamAppId="1154840", SteamGameId="1154840")
            host_env.pop("DISPLAY", None)
            host_env.pop("WAYLAND_DISPLAY", None)
            command = [
                "mono",
                str(runtime / "game/segodot-host.exe"),
                "--serve",
                "--size",
                args.engine_resolution,
            ]
            if args.compatibility_ui:
                command.append("--compatibility-ui")
            if args.save:
                command += ["--save", str(args.save)]
            if steam_api:
                command += ["--steam-api", str(steam_api)]
            if vb_runtime:
                command += ["--vb-runtime", str(vb_runtime)]
            host = spawn(command, "game-launch.log", host_env, cwd=runtime / "game")
            deadline = time.monotonic() + 90
            while time.monotonic() < deadline:
                if host.poll() is not None:
                    raise SystemExit(host_failure(runtime, host.returncode))
                try:
                    with socket.create_connection(
                        ("127.0.0.1", args.port), timeout=0.2
                    ):
                        break
                except OSError:
                    time.sleep(0.2)
            else:
                raise RuntimeError("Library host startup timed out")
            frontend, xvfb = None, None
            display = os.environ.get("DISPLAY", "")
            if not args.game_only:
                if args.private_display:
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
                        dict(os.environ),
                        pass_fds=(write_fd,),
                    )
                    os.close(write_fd)
                    with os.fdopen(read_fd) as pipe:
                        display = ":" + pipe.readline().strip()
                from settings import load

                frontend_command = [
                    find_godot(getattr(args, "godot", None), load(args.config)),
                    "--path",
                    str(ROOT / "segodot"),
                    "--",
                    "--managed-engine",
                    "--connection",
                    str(runtime / "connection.json"),
                ]
                if args.compatibility_ui:
                    frontend_command.append("--compatibility-ui")
                if args.metrics_file:
                    frontend_command += [
                        "--metrics-file",
                        str(args.metrics_file.resolve()),
                    ]
                frontend_env = dict(os.environ)
                if display:
                    frontend_env["DISPLAY"] = display
                frontend = start_frontend(
                    spawn, frontend_command, runtime, frontend_env
                )
            session = dict(
                backend="mono-library",
                launcher_pid=os.getpid(),
                game_pid=host.pid,
                frontend_pid=frontend.pid if frontend else None,
                frontend_display=display,
                xvfb_pid=xvfb.pid if xvfb else None,
            )
            (runtime / "session.json").write_text(json.dumps(session, indent=2) + "\n")
            print(
                f"Native assembly host ready on port {args.port}; no game window, Wine or engine X server. Logs: {runtime}",
                flush=True,
            )
            while (
                host.poll() is None
                and (frontend is None or frontend.poll() is None)
                and (xvfb is None or xvfb.poll() is None)
            ):
                time.sleep(0.5)
            if host.poll() not in (None, 0):
                raise SystemExit(host_failure(runtime, host.returncode))
            check_frontend_exit(frontend, runtime)
        except KeyboardInterrupt:
            pass
        finally:
            for process in reversed(children):
                if process.poll() is None:
                    os.killpg(process.pid, signal.SIGTERM)
                    try:
                        process.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        os.killpg(process.pid, signal.SIGKILL)
                        process.wait()
            for handle in handles:
                handle.close()
            (runtime / "session.json").unlink(missing_ok=True)

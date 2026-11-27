---
name: Bug report
about: Report a crash, setup problem, or visual/gameplay bug on Linux
title: "[Bug] "
labels: bug
---

## Summary

A clear, concise description of what happened and what you expected.

## Environment

- **SEGodot version / commit:** (`python3 tools/launch.py --version` or `git rev-parse --short HEAD`)
- **Linux distribution:** (e.g. Arch, Ubuntu 24.04, Fedora 42, SteamOS)
- **Desktop / display server:** (e.g. KDE Wayland, GNOME X11, Hyprland)
- **GPU & driver:** (e.g. AMD Mesa, NVIDIA proprietary, Intel)
- **Godot version:** (`godot --version`)
- **Mono version:** (`mono --version | head -n 1`)
- **Shadow Empire install:** (Steam standard / Flatpak Steam / custom library; base game / Oceania / Republica)

## Environment check output

```text
Paste the output of: python3 tools/check_environment.py
```

## Steps to reproduce

1. Launch with `python3 tools/launch.py ...`
2. ...

## Relevant logs

Check `.local/game-launch.log`, `.local/game/segodot-bridge.log`, and `.local/godot-live.log`.
**Do not paste `connection.json`** (it contains your local session token) or attach proprietary game files.

```text
Paste relevant error lines here
```

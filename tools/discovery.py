"""Linux Steam, Mono, and Godot discovery helpers for multi-distro setups."""

import ctypes
import json
import os
from pathlib import Path
import re
import shutil
import subprocess

_STEAM_ROOT_CANDIDATES = (
    ".steam/steam",
    ".local/share/Steam",
    ".var/app/com.valvesoftware.Steam/.local/share/Steam",
    ".var/app/com.valvesoftware.Steam/.steam/steam",
)
_SKIP_SCAN_DIRS = {
    "assets",
    "audio",
    "content",
    "data",
    "fonts",
    "graphics",
    "graphicsalt",
    "maps",
    "media",
    "mods",
    "movies",
    "music",
    "savedgames",
    "saves",
    "screenshots",
    "shaders",
    "sound",
    "sounds",
    "textures",
    "videos",
    "workshop",
}
_STEAM_API_SYMBOLS = (
    "SteamAPI_Init",
    "SteamAPI_SteamApps_v008",
    "SteamAPI_ISteamApps_BIsDlcInstalled",
)
_VDF_PATH_RE = re.compile(r'"path"\s+"((?:\\.|[^"\\])+)"')


def steam_roots(extra_steam_dir=None, home=None):
    """Return existing deduplicated Steam root directories on this system."""
    base_home = Path(home) if home is not None else Path.home()
    candidates = []
    if extra_steam_dir:
        candidates.append(Path(extra_steam_dir).expanduser())
    for relative in _STEAM_ROOT_CANDIDATES:
        candidates.append(base_home / relative)
    roots = []
    seen = set()
    for candidate in candidates:
        if not candidate.is_dir():
            continue
        key = str(candidate.resolve())
        if key not in seen:
            seen.add(key)
            roots.append(candidate.resolve())
    return roots


def parse_library_folders(vdf_path):
    """Extract Steam library root paths from steamapps/libraryfolders.vdf."""
    path = Path(vdf_path)
    if not path.is_file():
        return []
    text = path.read_text(encoding="utf-8", errors="replace")
    folders = []
    for match in _VDF_PATH_RE.finditer(text):
        raw = match.group(1).replace("\\\\", "\\").replace('\\"', '"')
        folders.append(Path(raw).expanduser())
    return folders


def steam_library_dirs(extra_steam_dir=None, home=None):
    """Return deduplicated steamapps/common directories across all Steam libraries."""
    roots = steam_roots(extra_steam_dir=extra_steam_dir, home=home)
    libraries = list(roots)
    for root in roots:
        for vdf in (
            root / "steamapps/libraryfolders.vdf",
            root / "config/libraryfolders.vdf",
        ):
            libraries.extend(parse_library_folders(vdf))
    common_dirs = []
    seen = set()
    for library in libraries:
        common = library / "steamapps/common"
        if not common.is_dir():
            continue
        key = str(common.resolve())
        if key not in seen:
            seen.add(key)
            common_dirs.append(common.resolve())
    return common_dirs


def find_game_dir(extra_steam_dir=None, home=None):
    """Locate an installed Shadow Empire directory across discovered Steam libraries."""
    base_home = Path(home) if home is not None else Path.home()
    for common in steam_library_dirs(extra_steam_dir=extra_steam_dir, home=home):
        candidate = common / "Shadow Empire"
        if (candidate / "ShadowEmpire.exe").is_file():
            return candidate
    return base_home / ".steam/steam/steamapps/common/Shadow Empire"


def find_vb_runtime(extra_steam_dir=None, home=None):
    """Locate a working Microsoft.VisualBasic.dll runtime inside installed Proton files."""
    pattern = "Proton*/files/share/wine/mono/**/gac/Microsoft.VisualBasic/*/Microsoft.VisualBasic.dll"
    for common in steam_library_dirs(extra_steam_dir=extra_steam_dir, home=home):
        match = next(common.glob(pattern), None)
        if match is not None and match.is_file():
            return match
    return None


def _valid_steam_api(path):
    try:
        library = ctypes.CDLL(str(path))
        for symbol in _STEAM_API_SYMBOLS:
            getattr(library, symbol)
        return True
    except (OSError, AttributeError):
        return False


def _scan_dir_for_steam_api(base, max_depth=4):
    """Bounded search for libsteam_api.so, skipping large asset directories."""
    base = Path(base)
    if not base.is_dir():
        return None
    base_depth = len(base.parts)
    for current, directories, filenames in os.walk(base):
        current_path = Path(current)
        depth = len(current_path.parts) - base_depth
        if "libsteam_api.so" in filenames:
            candidate = current_path / "libsteam_api.so"
            if _valid_steam_api(candidate):
                return candidate
        if depth >= max_depth:
            directories[:] = []
            continue
        directories[:] = sorted(
            name
            for name in directories
            if not name.startswith(".") and name.lower() not in _SKIP_SCAN_DIRS
        )
    return None


def find_steam_api(extra_steam_dir=None, cache_path=None, home=None):
    """Find a user-installed 64-bit native Steamworks library without unbounded disk walks."""
    cache = Path(cache_path) if cache_path is not None else None
    if cache is not None and cache.is_file():
        try:
            cached = Path(json.loads(cache.read_text()).get("path", ""))
            if cached.is_file() and _valid_steam_api(cached):
                return cached
        except (OSError, ValueError, TypeError):
            pass

    for common in steam_library_dirs(extra_steam_dir=extra_steam_dir, home=home):
        if not common.is_dir():
            continue
        for entry in sorted(common.iterdir()):
            if not entry.is_dir():
                continue
            found = _scan_dir_for_steam_api(entry, max_depth=4)
            if found is not None:
                if cache is not None:
                    try:
                        cache.parent.mkdir(parents=True, exist_ok=True)
                        cache.write_text(json.dumps({"path": str(found)}) + "\n")
                    except OSError:
                        pass
                return found
    return None


def find_godot(explicit=None, profile=None):
    """Resolve the Godot executable from CLI, GODOT env, saved settings, or PATH."""
    for value in (explicit, os.environ.get("GODOT")):
        if not value:
            continue
        text = str(value).strip()
        if not text:
            continue
        expanded = Path(text).expanduser()
        if expanded.is_file():
            return str(expanded)
        resolved = shutil.which(text)
        if resolved:
            return resolved
        return text
    saved = (profile or {}).get("paths", {}).get("godot")
    if saved:
        text = str(saved).strip()
        if text:
            expanded = Path(text).expanduser()
            if expanded.is_file():
                return str(expanded)
            resolved = shutil.which(text)
            if resolved:
                return resolved
    for name in ("godot", "godot4"):
        resolved = shutil.which(name)
        if resolved:
            return resolved
    return "godot"


def find_mono_vb_reference():
    """Locate Mono's .NET Framework 4.8 API Microsoft.VisualBasic.dll reference assembly."""
    candidates = []
    env_dir = os.environ.get("MONO_48_API", "").strip()
    if env_dir:
        path = Path(env_dir).expanduser()
        candidates.append(
            path if path.name.endswith(".dll") else path / "Microsoft.VisualBasic.dll"
        )
    for libdir in ("/usr/lib", "/usr/lib64", "/usr/local/lib"):
        candidates.append(Path(libdir) / "mono/4.8-api/Microsoft.VisualBasic.dll")
    if shutil.which("pkg-config"):
        result = subprocess.run(
            ["pkg-config", "--variable=libdir", "mono"],
            capture_output=True,
            text=True,
        )
        if result.returncode == 0 and result.stdout.strip():
            candidates.append(
                Path(result.stdout.strip()) / "mono/4.8-api/Microsoft.VisualBasic.dll"
            )
    mcs = shutil.which("mcs")
    if mcs:
        prefix = Path(mcs).resolve().parent.parent
        for libname in ("lib", "lib64"):
            candidates.append(
                prefix / libname / "mono/4.8-api/Microsoft.VisualBasic.dll"
            )
    for candidate in candidates:
        if candidate.is_file():
            return candidate
    return None

#!/usr/bin/env bash
set -euo pipefail
repo_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
game_dir="${SHADOW_EMPIRE_DIR:-$HOME/.steam/steam/steamapps/common/Shadow Empire}"
[ -f "$repo_dir/seharmony/0Harmony.dll" ] || { echo "Run 'python3 tools/bootstrap.py' to install Harmony first." >&2; exit 1; }
[ -f "$game_dir/ShadowEmpire.exe" ] || { echo "Missing $game_dir/ShadowEmpire.exe; set SHADOW_EMPIRE_DIR." >&2; exit 1; }
find_mono_vb_ref() {
    if [ -n "${MONO_48_API:-}" ]; then
        if [ -f "$MONO_48_API" ]; then echo "$MONO_48_API"; return 0; fi
        if [ -f "$MONO_48_API/Microsoft.VisualBasic.dll" ]; then echo "$MONO_48_API/Microsoft.VisualBasic.dll"; return 0; fi
    fi
    for candidate in \
        /usr/lib/mono/4.8-api/Microsoft.VisualBasic.dll \
        /usr/lib64/mono/4.8-api/Microsoft.VisualBasic.dll \
        /usr/local/lib/mono/4.8-api/Microsoft.VisualBasic.dll; do
        [ -f "$candidate" ] && { echo "$candidate"; return 0; }
    done
    if command -v pkg-config >/dev/null 2>&1; then
        libdir="$(pkg-config --variable=libdir mono 2>/dev/null || true)"
        if [ -n "$libdir" ] && [ -f "$libdir/mono/4.8-api/Microsoft.VisualBasic.dll" ]; then
            echo "$libdir/mono/4.8-api/Microsoft.VisualBasic.dll"; return 0
        fi
    fi
    if command -v mcs >/dev/null 2>&1; then
        prefix="$(dirname -- "$(dirname -- "$(realpath "$(command -v mcs)")")")"
        for libname in lib lib64; do
            if [ -f "$prefix/$libname/mono/4.8-api/Microsoft.VisualBasic.dll" ]; then
                echo "$prefix/$libname/mono/4.8-api/Microsoft.VisualBasic.dll"; return 0
            fi
        done
    fi
    return 1
}
vb_ref="$(find_mono_vb_ref)" || {
    echo "Missing Mono .NET Framework 4.8 API Microsoft.VisualBasic.dll reference assembly." >&2
    echo "Install your distribution's full Mono development package or set MONO_48_API." >&2
    exit 1
}
mkdir -p "$repo_dir/bridge/bin"
mcs -sdk:4.8 -target:library -optimize+ -out:"$repo_dir/bridge/bin/Segodot.Bridge.dll" \
    -r:"$repo_dir/seharmony/0Harmony.dll" -r:"$game_dir/ShadowEmpire.exe" \
    -r:System.Windows.Forms -r:System.Drawing -r:System.Web.Extensions \
    -r:"$vb_ref" \
    "$repo_dir"/bridge/*.cs
echo "Built bridge/bin/Segodot.Bridge.dll"

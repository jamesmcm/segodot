#!/usr/bin/env bash
# Build the Mono library host. Proprietary game assemblies are referenced from the
# user's installation and are never copied into source control.
set -euo pipefail
repo_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
# Operate only on a staged/copied game directory; never write into the Steam installation.
game_dir="${SHADOW_EMPIRE_DIR:-$repo_dir/.local/game}"
[ -f "$game_dir/ShadowEmpire.exe" ] || {
    echo "No staged game copy at $game_dir." >&2
    echo "Run 'python tools/launch.py --prepare-only' first, or set SHADOW_EMPIRE_DIR to a copy." >&2
    exit 1
}
# Refuse the actual installation even if the caller supplied it through an environment override.
for installed in "$HOME/.steam/steam/steamapps/common/Shadow Empire" "$HOME/.local/share/Steam/steamapps/common/Shadow Empire"; do
    if [ -d "$installed" ] && [ "$(realpath "$game_dir")" = "$(realpath "$installed")" ]; then
        echo "Refusing to build into the installed game; set SHADOW_EMPIRE_DIR to a staged copy." >&2
        exit 1
    fi
done
harmony="$repo_dir/seharmony/0Harmony.dll"
[ -f "$harmony" ] || harmony="$game_dir/0Harmony.dll"
[ -f "$game_dir/ShadowEmpire.exe" ] || { echo "Missing $game_dir/ShadowEmpire.exe" >&2; exit 1; }
[ -f "$harmony" ] || { echo "Run 'python3 tools/bootstrap.py' to install Harmony first." >&2; exit 1; }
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
mkdir -p "$repo_dir/host/bin"
mcs -sdk:4.8 -target:exe -optimize+ -out:"$repo_dir/host/bin/Segodot.Host.exe" \
    -r:"$game_dir/ShadowEmpire.exe" -r:"$harmony" \
    -r:System.Windows.Forms -r:System.Drawing -r:System.Core -r:System.Web.Extensions \
    -r:"$vb_ref" \
    "$repo_dir"/host/*.cs "$repo_dir"/bridge/*.cs
# The game resolves assets through AppDomain.CurrentDomain.BaseDirectory, so the host executable
# must run from the game directory. This copy is local-only.
# Replace the inode atomically: an existing host may still have its assembly memory-mapped.
staged_host="$game_dir/.segodot-host.$$"
trap 'rm -f -- "$staged_host"' EXIT
cp "$repo_dir/host/bin/Segodot.Host.exe" "$staged_host"
mv -f -- "$staged_host" "$game_dir/segodot-host.exe"
[ -f "$game_dir/0Harmony.dll" ] || cp "$harmony" "$game_dir/0Harmony.dll"
echo "Built host/bin/Segodot.Host.exe and staged $game_dir/segodot-host.exe"

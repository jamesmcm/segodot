#!/usr/bin/env bash
# Build our optional Windows comparison entry point from source.
set -euo pipefail
repo_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
harmony="$repo_dir/seharmony/0Harmony.dll"
[ -f "$harmony" ] || { echo "Run 'python3 tools/bootstrap.py' to install Harmony first." >&2; exit 1; }
mcs -sdk:4.8 -target:winexe -optimize+ -out:"$repo_dir/seharmony/ShadowEmpireHarmony.exe" \
    -r:"$harmony" "$repo_dir/tools/proton/Program.cs"
cp "$repo_dir/tools/proton/ShadowEmpireHarmony.exe.config" "$repo_dir/seharmony/"
printf '1154840\n' > "$repo_dir/seharmony/steam_appid.txt"

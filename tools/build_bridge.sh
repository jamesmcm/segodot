#!/usr/bin/env bash
set -euo pipefail
repo_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
game_dir="${SHADOW_EMPIRE_DIR:-$HOME/.steam/steam/steamapps/common/Shadow Empire}"
mkdir -p "$repo_dir/bridge/bin"
mcs -sdk:4.8 -target:library -optimize+ -out:"$repo_dir/bridge/bin/Segodot.Bridge.dll" \
    -r:"$repo_dir/seharmony/0Harmony.dll" -r:"$game_dir/ShadowEmpire.exe" \
    -r:System.Windows.Forms -r:System.Drawing -r:System.Web.Extensions \
    -r:/usr/lib/mono/4.8-api/Microsoft.VisualBasic.dll \
    "$repo_dir"/bridge/*.cs
echo "Built bridge/bin/Segodot.Bridge.dll"

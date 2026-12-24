#!/bin/bash
set -euo pipefail
GW_GAME_ROOT="$(CDPATH= cd "$(dirname "$0")" && pwd -P)"
GW_APP="$GW_GAME_ROOT/GWD Launcher Mac.app"
[ -d "$GW_APP" ] || { printf 'Run Build-Launcher-Mac.command first.\n' >&2; exit 1; }
export GW_MACOS_GAME_ROOT="$GW_GAME_ROOT"
exec "$GW_APP/Contents/MacOS/Launcher"

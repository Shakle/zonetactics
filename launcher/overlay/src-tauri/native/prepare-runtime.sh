#!/bin/bash
set -euo pipefail
[ "$#" -eq 2 ] || { printf 'Usage: prepare-runtime.sh GAME_ROOT NATIVE_KIT\n' >&2; exit 1; }
GW_GAME_ROOT="$(CDPATH= cd "$1" && pwd -P)"
GW_NATIVE_DIR="$(CDPATH= cd "$2" && pwd -P)"
GW_LOG_MIRROR_DIR="$GW_GAME_ROOT/macos-native/logs"
source "$GW_NATIVE_DIR/macos-common.sh"
gw_require_mac
gw_set_paths
trap 'gw_mirror_logs' EXIT
gw_prepare_runtime
printf '\nGW_NATIVE_RUNTIME=%s\n' "$GW_RUNTIME_ROOT"

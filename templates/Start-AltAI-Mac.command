#!/bin/bash
set -euo pipefail
GW_GAME_ROOT="$(CDPATH= cd "$(dirname "$0")" && pwd -P)"
ADDON_DIR="$GW_GAME_ROOT/addons/alt_ai"

if [ ! -f "$ADDON_DIR/bin/xr_3da" ]; then
    printf 'ERROR: %s/bin/xr_3da not found.\n' "$ADDON_DIR" >&2
    exit 1
fi
if [ ! -d "$ADDON_DIR/gamedata" ]; then
    printf 'ERROR: %s/gamedata not found.\n' "$ADDON_DIR" >&2
    exit 1
fi

GW_GAME_ID="$(printf '%s' "$GW_GAME_ROOT" | /usr/bin/cksum | /usr/bin/awk '{print $1}')"
GW_RUNTIME_ROOT="/Users/Shared/GlobalWarNative-$(id -u)/$GW_GAME_ID"
if [ ! -d "$GW_RUNTIME_ROOT" ]; then
    if [ -f "$GW_GAME_ROOT/macos-native/macos-common.sh" ]; then
        source "$GW_GAME_ROOT/macos-native/macos-common.sh"
        gw_require_mac
        gw_set_paths
        gw_prepare_runtime
    else
        printf 'ERROR: Runtime directory not initialized at %s\n' "$GW_RUNTIME_ROOT" >&2
        exit 1
    fi
fi

ln -sfn "$ADDON_DIR" "$GW_RUNTIME_ROOT/addon_alt_ai"
cp -p "$ADDON_DIR/bin/xr_3da" "$GW_RUNTIME_ROOT/bin/xr_3da_alt_ai"
chmod u+x "$GW_RUNTIME_ROOT/bin/xr_3da_alt_ai"

ARGS=(-fsltx fsgame.ltx -ltx user.ltx -nosplash -addon_gamedata addon_alt_ai/gamedata)
if [ -d "$ADDON_DIR/macos-overlays/gamedata" ]; then
    ARGS+=(-addon_gamedata addon_alt_ai/macos-overlays/gamedata)
fi

cd "$GW_RUNTIME_ROOT"
export SDL_VIDEO_MAC_FULLSCREEN_SPACES=0
exec "$GW_RUNTIME_ROOT/bin/xr_3da_alt_ai" "${ARGS[@]}" "$@"

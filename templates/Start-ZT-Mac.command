#!/bin/bash
set -euo pipefail
SCRIPT_DIR="$(CDPATH= cd "$(dirname "$0")" && pwd -P)"
if [ -f "$SCRIPT_DIR/bin/xr_3da" ] || [ -d "$SCRIPT_DIR/gamedata" ]; then
    ADDON_DIR="$SCRIPT_DIR"
    if [ -f "$(dirname "$ADDON_DIR")/fsgame.ltx" ]; then
        GW_GAME_ROOT="$(dirname "$ADDON_DIR")"
    elif [ -f "$(dirname "$(dirname "$ADDON_DIR")")/fsgame.ltx" ]; then
        GW_GAME_ROOT="$(dirname "$(dirname "$ADDON_DIR")")"
    else
        printf 'ERROR: fsgame.ltx not found in parent Global War folder (expected addons/zonetactics/Start-ZT-Mac.command).\n' >&2
        exit 1
    fi
else
    GW_GAME_ROOT="$SCRIPT_DIR"
    ADDON_DIR="$GW_GAME_ROOT/addons/zonetactics"
fi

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

ln -sfn "$ADDON_DIR" "$GW_RUNTIME_ROOT/addon_zt"
cp -p "$ADDON_DIR/bin/xr_3da" "$GW_RUNTIME_ROOT/bin/xr_3da_zt"
chmod u+x "$GW_RUNTIME_ROOT/bin/xr_3da_zt"

ARGS=(-fsltx fsgame.ltx -ltx user.ltx -nosplash -addon_gamedata addon_zt/gamedata)
if [ -d "$ADDON_DIR/macos-overlays/gamedata" ]; then
    ARGS+=(-addon_gamedata addon_zt/macos-overlays/gamedata)
fi

cd "$GW_RUNTIME_ROOT"
export SDL_VIDEO_MAC_FULLSCREEN_SPACES=0
exec "$GW_RUNTIME_ROOT/bin/xr_3da_zt" "${ARGS[@]}" "$@"

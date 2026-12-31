#!/bin/bash
# Builds GWD Launcher Mac.app and puts it into the game folder; the previous one is kept as a backup.
# GW_LAUNCHER_OUTPUT=<folder> puts it there instead and leaves the launcher of the game alone.
set -euo pipefail
GW_GAME_ROOT="$(CDPATH= cd "$(dirname "$0")" && pwd -P)"
GW_KIT="${GW_LAUNCHER_KIT:-$GW_GAME_ROOT/macos-native}"
GW_SOURCE="${GW_LAUNCHER_SOURCE:-$GW_KIT/launcher-src}"
GW_OUTPUT="${GW_LAUNCHER_OUTPUT:-$GW_GAME_ROOT}"
source "$GW_KIT/macos-common.sh"
gw_require_mac
gw_find_brew
command -v npm >/dev/null 2>&1 || gw_die 'Install Node.js 22 or newer before building the launcher.'
[ "$(node -p 'Number(process.versions.node.split(".")[0])')" -ge 22 ] || gw_die 'Node.js 22 or newer is required.'
if [ -x /opt/homebrew/opt/rustup/bin/cargo ]; then
    export PATH="/opt/homebrew/opt/rustup/bin:$PATH"
fi
if ! command -v cargo >/dev/null 2>&1; then
    gw_install_formulae rustup
    export PATH="/opt/homebrew/opt/rustup/bin:$PATH"
    rustup default stable
fi
GW_STAGE="${GW_LAUNCHER_BUILD_ROOT:-$HOME/Library/Caches/GlobalWarMacBuild}/macos-native"
mkdir -p "$GW_STAGE/launcher-src"
# Files gone from the sources must not stay in the build of a newer version.
rsync -a --delete --exclude .git --exclude node_modules --exclude .pnpm-store --exclude target --exclude build \
    "$GW_SOURCE/" "$GW_STAGE/launcher-src/"
for GW_FILE in macos-common.sh fsgame-macos.ltx user-macos.seed.ltx prepare-resources.py; do
    cp "$GW_KIT/$GW_FILE" "$GW_STAGE/$GW_FILE"
done
rm -rf "$GW_STAGE/prebuilt/bin"
mkdir -p "$GW_STAGE/prebuilt/bin"
cp "$GW_KIT/prebuilt/bin/xr_3da" "$GW_STAGE/prebuilt/bin/"
# .gw_engine.json names the Addons API of the engine, gw_merge finds the conflicts of addons.
for GW_FILE in .gw_engine.json gw_merge; do
    if [ -f "$GW_KIT/prebuilt/bin/$GW_FILE" ]; then
        cp "$GW_KIT/prebuilt/bin/$GW_FILE" "$GW_STAGE/prebuilt/bin/"
    else
        printf 'Note: the engine comes without %s\n' "$GW_FILE"
    fi
done
if [ -f "$GW_KIT/prebuilt/bin/crashpad_handler" ]; then
    cp "$GW_KIT/prebuilt/bin/crashpad_handler" "$GW_STAGE/prebuilt/bin/crashpad_handler.disabled"
fi
cd "$GW_STAGE/launcher-src"
npm ci --no-audit --no-fund --allow-git=root
npm run gen-icons
npm run check
VITE_GW_TARGET_OS=macos npm run tauri -- build --target aarch64-apple-darwin \
    --features native-macos --config src-tauri/tauri.macos.conf.json --bundles app
GW_APP="$GW_OUTPUT/GWD Launcher Mac.app"
GW_BUNDLE="$GW_STAGE/launcher-src/src-tauri/target/aarch64-apple-darwin/release/bundle/macos/GWD Launcher Mac.app"
# Keep the signing identity local to this Mac, outside the shared project.
GW_ID_FILE="$HOME/Library/Application Support/com.ruut.stalker.macpreview/launcher-signing-id"
GW_SIGN_ID="${GW_LAUNCHER_SIGN_ID:-}"
if [ -z "$GW_SIGN_ID" ] && [ -f "$GW_ID_FILE" ]; then
    GW_SIGN_ID="$(cat "$GW_ID_FILE")"
fi
/usr/bin/codesign --force --timestamp=none --sign "${GW_SIGN_ID:--}" "$GW_BUNDLE"
/usr/bin/codesign --verify --strict "$GW_BUNDLE"
mkdir -p "$GW_OUTPUT"
if [ -e "$GW_APP" ]; then
    mv "$GW_APP" "$GW_OUTPUT/.launcher-backup-$(date +%Y%m%d-%H%M%S)"
fi
ditto "$GW_BUNDLE" "$GW_APP"
printf '\nLauncher ready: %s\n' "$GW_APP"

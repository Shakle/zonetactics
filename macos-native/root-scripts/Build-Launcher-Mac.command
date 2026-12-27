#!/bin/bash
set -euo pipefail
GW_GAME_ROOT="$(CDPATH= cd "$(dirname "$0")" && pwd -P)"
source "$GW_GAME_ROOT/macos-native/macos-common.sh"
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
mkdir -p "$GW_STAGE/launcher-src" "$GW_STAGE/prebuilt/bin"
rsync -a --exclude .git --exclude node_modules --exclude .pnpm-store --exclude target --exclude build \
    "$GW_GAME_ROOT/macos-native/launcher-src/" "$GW_STAGE/launcher-src/"
for GW_FILE in macos-common.sh fsgame-macos.ltx user-macos.seed.ltx prepare-resources.py; do
    cp "$GW_GAME_ROOT/macos-native/$GW_FILE" "$GW_STAGE/$GW_FILE"
done
cp "$GW_GAME_ROOT/macos-native/prebuilt/bin/xr_3da" "$GW_STAGE/prebuilt/bin/"
cp "$GW_GAME_ROOT/macos-native/prebuilt/bin/crashpad_handler" "$GW_STAGE/prebuilt/bin/"
cd "$GW_STAGE/launcher-src"
npm ci --no-audit --no-fund
npm run gen-icons
npm run check
VITE_GW_TARGET_OS=macos npm run tauri -- build --target aarch64-apple-darwin \
    --features native-macos --config src-tauri/tauri.macos.conf.json --bundles app
GW_APP="$GW_GAME_ROOT/GWD Launcher Mac.app"
GW_BUNDLE="$GW_STAGE/launcher-src/src-tauri/target/aarch64-apple-darwin/release/bundle/macos/GWD Launcher Mac.app"
# Keep the signing identity local to this Mac, outside the shared project.
GW_ID_FILE="$HOME/Library/Application Support/com.ruut.stalker.macpreview/launcher-signing-id"
GW_SIGN_ID="${GW_LAUNCHER_SIGN_ID:-}"
if [ -z "$GW_SIGN_ID" ] && [ -f "$GW_ID_FILE" ]; then
    GW_SIGN_ID="$(cat "$GW_ID_FILE")"
fi
/usr/bin/codesign --force --timestamp=none --sign "${GW_SIGN_ID:--}" "$GW_BUNDLE"
/usr/bin/codesign --verify --strict "$GW_BUNDLE"
if [ -e "$GW_APP" ]; then
    mv "$GW_APP" "$GW_GAME_ROOT/.launcher-backup-$(date +%Y%m%d-%H%M%S)"
fi
ditto "$GW_BUNDLE" "$GW_APP"
printf '\nLauncher ready: %s\n' "$GW_APP"

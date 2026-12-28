#!/bin/bash
set -euo pipefail
GW_GAME_ROOT="$(CDPATH= cd "$(dirname "$0")" && pwd -P)"
source "$GW_GAME_ROOT/macos-native/macos-common.sh"
gw_require_mac
gw_set_paths
trap 'gw_mirror_logs' EXIT
gw_find_brew
if ! /usr/bin/xcrun --find clang >/dev/null 2>&1; then
    gw_die 'Install Apple Command Line Tools first: xcode-select --install'
fi
gw_install_formulae cmake ninja pkgconf sdl2-compat lzo libogg libvorbis theora openal-soft jpeg-turbo

# Build on the Mac filesystem, including a fresh checkout with Unix line endings.
# Keep local source edits on subsequent runs; never reset or clean this checkout.
GW_BUILD_SOURCE="$GW_RUNTIME_ROOT/build-source"
GW_BUILD_DIR="$GW_RUNTIME_ROOT/build-arm64"
mkdir -p "$GW_RUNTIME_ROOT"
if [ ! -d "$GW_BUILD_SOURCE/.git" ]; then
    git clone --no-checkout --depth 1 --branch globalwar "$GW_REPOSITORY" "$GW_BUILD_SOURCE"
    if ! git -C "$GW_BUILD_SOURCE" cat-file -e "$GW_COMMIT^{commit}" 2>/dev/null; then
        git -C "$GW_BUILD_SOURCE" fetch --depth 1 origin "$GW_COMMIT"
    fi
    git -C "$GW_BUILD_SOURCE" checkout --detach "$GW_COMMIT"
fi
if [ "$(git -C "$GW_BUILD_SOURCE" rev-parse HEAD)" != "$GW_COMMIT" ]; then
    gw_die "The local build checkout has a different revision. Inspect it manually: $GW_BUILD_SOURCE"
fi
git -C "$GW_BUILD_SOURCE" submodule update --init --recursive --depth 1

GW_CMAKE_PREFIX="$GW_BREW_PREFIX;$GW_BREW_PREFIX/opt/sdl2-compat;$GW_BREW_PREFIX/opt/openal-soft;$GW_BREW_PREFIX/opt/jpeg-turbo"
GW_JOBS="${GW_BUILD_JOBS:-4}"
case "$GW_JOBS" in ''|*[!0-9]*|0) gw_die 'GW_BUILD_JOBS must be a positive integer.' ;; esac
{
    cmake -S "$GW_BUILD_SOURCE" -B "$GW_BUILD_DIR" -G Ninja \
        -DCMAKE_BUILD_TYPE=ReleaseMasterGold \
        -DCMAKE_C_FLAGS_RELEASEMASTERGOLD="-O2 -DNDEBUG -fno-strict-aliasing -fno-delete-null-pointer-checks" \
        -DCMAKE_CXX_FLAGS_RELEASEMASTERGOLD="-O2 -DNDEBUG -fno-strict-aliasing -fno-delete-null-pointer-checks" \
        -DCMAKE_UNITY_BUILD=ON \
        -DCMAKE_OSX_ARCHITECTURES=arm64 \
        -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
        -DCMAKE_PREFIX_PATH="$GW_CMAKE_PREFIX" \
        -DOPENAL_INCLUDE_DIR="$GW_BREW_PREFIX/opt/openal-soft/include/AL" \
        -DOPENAL_LIBRARY="$GW_BREW_PREFIX/opt/openal-soft/lib/libopenal.dylib" \
        -DBUILD_SHARED_LIBS=OFF \
        -DXRAY_ENABLE_TRACY=OFF \
        -DWITH_SENTRY=OFF
    cmake --build "$GW_BUILD_DIR" --target xr_3da --parallel "$GW_JOBS"
} 2>&1 | tee "$GW_RUNTIME_ROOT/last-build.log"

GW_BUILT_ENGINE="$GW_BUILD_SOURCE/bin/arm64/ReleaseMasterGold/xr_3da"
if [ ! -f "$GW_BUILT_ENGINE" ]; then
    gw_die "Build finished without the expected executable: $GW_BUILT_ENGINE"
fi
mkdir -p "$GW_RUNTIME_ROOT/bin"
if [ -f "$GW_RUNTIME_ROOT/bin/xr_3da" ]; then
    cp -p "$GW_RUNTIME_ROOT/bin/xr_3da" "$GW_RUNTIME_ROOT/bin/xr_3da.before-build"
fi
cp -p "$GW_BUILT_ENGINE" "$GW_RUNTIME_ROOT/bin/xr_3da"
chmod u+x "$GW_RUNTIME_ROOT/bin/xr_3da"
printf 'Built locally from %s\n' "$GW_COMMIT" > "$GW_RUNTIME_ROOT/engine-origin.txt"
python3 "$GW_GAME_ROOT/macos-native/prepare-game-app.py" "$GW_GAME_ROOT" "$GW_RUNTIME_ROOT" >/dev/null
gw_mirror_logs
printf '\nBuild complete. Run Start-Mac.command to launch.\n'

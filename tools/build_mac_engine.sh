#!/bin/bash
# Build the Mac engine (Apple Silicon) for Global War 2026.12.31-Dev. Usage: tools/build_mac_engine.sh <new build folder>
# Needs Xcode tools and Homebrew: cmake ninja sdl2-compat openal-soft jpeg-turbo lzo libogg libvorbis theora.
set -euo pipefail
ROOT="${1:?Give a build folder}"; PATCH="$(cd "$(dirname "$0")/.." && pwd)/engine/xray-16-zt.patch"; COMMIT=b4f30e6411ff81b84ad4397ec08878122e36e2d7
export PATH="/opt/homebrew/bin:$PATH" HOMEBREW_NO_AUTO_UPDATE=1
B=/opt/homebrew; SRC="$ROOT/src"; OUT="$ROOT/build"
mkdir -p "$ROOT"
if [ ! -d "$SRC/.git" ]; then
    git clone --branch globalwar --filter=blob:none --no-checkout https://github.com/ChugunovRoman/xray-16.git "$SRC"
    git -C "$SRC" checkout --detach "$COMMIT"
    git -C "$SRC" apply "$PATCH"
fi
[ "$(git -C "$SRC" rev-parse HEAD)" = "$COMMIT" ]
git -C "$SRC" submodule update --init --recursive --depth 1
F="-O2 -DNDEBUG -fno-strict-aliasing -fno-delete-null-pointer-checks"
cmake -S "$SRC" -B "$OUT" -G Ninja -DCMAKE_BUILD_TYPE=ReleaseMasterGold \
    -DCMAKE_C_FLAGS_RELEASEMASTERGOLD="$F" -DCMAKE_CXX_FLAGS_RELEASEMASTERGOLD="$F" \
    -DCMAKE_UNITY_BUILD=ON -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
    -DCMAKE_PREFIX_PATH="$B;$B/opt/sdl2-compat;$B/opt/openal-soft;$B/opt/jpeg-turbo" \
    -DOPENAL_INCLUDE_DIR="$B/opt/openal-soft/include/AL" -DOPENAL_LIBRARY="$B/opt/openal-soft/lib/libopenal.dylib" \
    -DBUILD_SHARED_LIBS=OFF -DXRAY_ENABLE_TRACY=OFF -DWITH_SENTRY=OFF
cmake --build "$OUT" --target xr_3da --parallel "${GW_BUILD_JOBS:-6}"
ls -la "$SRC/bin/arm64/ReleaseMasterGold/"
shasum -a 256 "$SRC/bin/arm64/ReleaseMasterGold/xr_3da"

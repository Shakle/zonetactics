#!/bin/bash
# Shared by Start-Mac.command and Build-Mac.command. Compatible with macOS Bash 3.2.
GW_REPOSITORY='https://github.com/ChugunovRoman/xray-16.git'
GW_COMMIT='b4f30e6411ff81b84ad4397ec08878122e36e2d7'

gw_die() {
    printf '\nERROR: %s\n' "$*" >&2
    exit 1
}

gw_require_mac() {
    [ "$(uname -s)" = Darwin ] || gw_die 'Run this script in macOS Terminal, outside Windows/Parallels.'
    [ "$(uname -m)" = arm64 ] || gw_die 'Use a native Apple Silicon Terminal, without Rosetta.'
    GW_MAC_VERSION="$(/usr/bin/sw_vers -productVersion)"
    GW_MAC_MAJOR="${GW_MAC_VERSION%%.*}"
    [ "$GW_MAC_MAJOR" -ge 14 ] || gw_die "This package requires macOS 14 or newer; found $GW_MAC_VERSION."
}

gw_set_paths() {
    GW_NATIVE_DIR="${GW_NATIVE_DIR:-$GW_GAME_ROOT/macos-native}"
    [ -d "$GW_GAME_ROOT/gamedata/configs" ] || gw_die "Game resources are not accessible: $GW_GAME_ROOT/gamedata"
    GW_GAME_ID="$(printf '%s' "$GW_GAME_ROOT" | /usr/bin/cksum | /usr/bin/awk '{print $1}')"
    # X-Ray's cfg_save strips the last dot in an extensionless absolute
    # path. A dotted macOS account name therefore corrupts settings paths.
    GW_RUNTIME_BASE="/Users/Shared/GlobalWarNative-$(id -u)"
    mkdir -p "$GW_RUNTIME_BASE"
    chmod 700 "$GW_RUNTIME_BASE"
    GW_RUNTIME_ROOT="$GW_RUNTIME_BASE/$GW_GAME_ID"
    GW_LEGACY_RUNTIME="$HOME/Library/Application Support/GlobalWarNative/$GW_GAME_ID"
    # The launcher may have made the folder already, for the addons installed before the first start.
    if [ ! -f "$GW_RUNTIME_ROOT/fsgame.ltx" ] && [ -d "$GW_LEGACY_RUNTIME" ]; then
        /usr/bin/ditto "$GW_LEGACY_RUNTIME" "$GW_RUNTIME_ROOT"
    fi
    mkdir -p "$GW_RUNTIME_ROOT"
    printf 'Resources: %s\nNative runtime: %s\n' "$GW_GAME_ROOT" "$GW_RUNTIME_ROOT"
}

gw_find_brew() {
    if [ -x /opt/homebrew/bin/brew ]; then
        GW_BREW=/opt/homebrew/bin/brew
    elif command -v brew >/dev/null 2>&1; then
        GW_BREW="$(command -v brew)"
    else
        gw_die 'Homebrew is required for the native libraries. Install it from https://brew.sh and run this script again.'
    fi
    GW_BREW_PREFIX="$("$GW_BREW" --prefix)"
    [ "$GW_BREW_PREFIX" = /opt/homebrew ] || gw_die "This ARM64 package needs native Homebrew at /opt/homebrew; found $GW_BREW_PREFIX."
    export PATH="$GW_BREW_PREFIX/bin:$GW_BREW_PREFIX/sbin:$PATH"
    export HOMEBREW_NO_AUTO_UPDATE=1
}

gw_install_formulae() {
    for GW_FORMULA in "$@"; do
        if ! "$GW_BREW" list --versions "$GW_FORMULA" >/dev/null 2>&1; then
            printf '\nInstalling native dependency: %s\n' "$GW_FORMULA"
            "$GW_BREW" install "$GW_FORMULA"
        fi
    done
}

gw_link_resource() {
    GW_LINK_SOURCE="$1"
    GW_LINK_DEST="$2"
    if [ -L "$GW_LINK_DEST" ]; then
        [ "$(readlink "$GW_LINK_DEST")" = "$GW_LINK_SOURCE" ] || gw_die "Unexpected resource link: $GW_LINK_DEST"
    elif [ -e "$GW_LINK_DEST" ]; then
        gw_die "Cannot replace an existing runtime resource: $GW_LINK_DEST"
    else
        ln -s "$GW_LINK_SOURCE" "$GW_LINK_DEST"
    fi
}

gw_link_addons() {
    # The official addons of a patch are unpacked into the game folder, and location packs take
    # gigabytes: they stay there. An own folder with addons in the runtime keeps working.
    GW_ADDONS_LINK="$GW_RUNTIME_ROOT/addons"
    [ -d "$GW_GAME_ROOT/addons" ] || return 0
    if [ -L "$GW_ADDONS_LINK" ]; then
        [ "$(readlink "$GW_ADDONS_LINK")" != "$GW_GAME_ROOT/addons" ] || return 0
        rm "$GW_ADDONS_LINK"
    elif [ -e "$GW_ADDONS_LINK" ]; then
        rmdir "$GW_ADDONS_LINK" 2>/dev/null || return 0
    fi
    ln -s "$GW_GAME_ROOT/addons" "$GW_ADDONS_LINK"
}

gw_install_engine_extras() {
    # .gw_engine.json names the Addons API of the engine, gw_merge finds the conflicts of addons.
    # Both come later than the engine itself in older runtimes, so they are not tied to its hash.
    for GW_EXTRA in .gw_engine.json gw_merge; do
        if [ -f "$GW_NATIVE_DIR/prebuilt/bin/$GW_EXTRA" ]; then
            cmp -s "$GW_NATIVE_DIR/prebuilt/bin/$GW_EXTRA" "$GW_RUNTIME_ROOT/bin/$GW_EXTRA" \
                || /usr/bin/ditto "$GW_NATIVE_DIR/prebuilt/bin/$GW_EXTRA" "$GW_RUNTIME_ROOT/bin/$GW_EXTRA"
        else
            rm -f "$GW_RUNTIME_ROOT/bin/$GW_EXTRA"
        fi
    done
}

gw_prepare_runtime() {
    gw_find_brew
    gw_install_formulae sdl2-compat openal-soft lzo libogg libvorbis theora jpeg-turbo
    mkdir -p "$GW_RUNTIME_ROOT/bin" "$GW_RUNTIME_ROOT/gamedata" \
        "$GW_RUNTIME_ROOT/appdata/logs" "$GW_RUNTIME_ROOT/appdata/screenshots" \
        "$GW_RUNTIME_ROOT/appdata/savedgames"

    [ -f "$GW_NATIVE_DIR/prebuilt/bin/xr_3da" ] || gw_die 'The native executable is missing. Run Build-Mac.command.'
    GW_PREBUILT_HASH="$(/usr/bin/shasum -a 256 "$GW_NATIVE_DIR/prebuilt/bin/xr_3da" | /usr/bin/awk '{print $1}')"
    [ "$GW_PREBUILT_HASH" = 09d0fb1aabf4e709211fdb14c6a9177f7b631ecc38899ff59530beba4054f421 ] \
        || gw_die 'The bundled native executable has an unexpected checksum.'
    GW_INSTALL_ENGINE=0
    if [ ! -f "$GW_RUNTIME_ROOT/bin/xr_3da" ]; then
        GW_INSTALL_ENGINE=1
    else
        GW_RUNTIME_HASH="$(/usr/bin/shasum -a 256 "$GW_RUNTIME_ROOT/bin/xr_3da" | /usr/bin/awk '{print $1}')"
        GW_ENGINE_ORIGIN="$(cat "$GW_RUNTIME_ROOT/engine-origin.txt" 2>/dev/null || true)"
        case "$GW_ENGINE_ORIGIN" in
            "Built locally"*) ;;
            *) [ "$GW_RUNTIME_HASH" = "$GW_PREBUILT_HASH" ] || GW_INSTALL_ENGINE=1 ;;
        esac
    fi
    if [ "$GW_INSTALL_ENGINE" -eq 1 ]; then
        printf '\nInstalling the verified native ARM64 engine...\n'
        rm -f "$GW_RUNTIME_ROOT/bin/xr_3da"
        /usr/bin/ditto "$GW_NATIVE_DIR/prebuilt/bin" "$GW_RUNTIME_ROOT/bin"
        printf 'Packaged macOS ARM64 ReleaseMasterGold, commit %s\n' "$GW_COMMIT" > "$GW_RUNTIME_ROOT/engine-origin.txt"
    fi
    gw_install_engine_extras
    # Crashpad startup deadlocks in this prebuilt macOS binary. Keep the
    # original helper for diagnosis without allowing the engine to spawn it.
    if [ -f "$GW_RUNTIME_ROOT/bin/crashpad_handler" ]; then
        mv "$GW_RUNTIME_ROOT/bin/crashpad_handler" "$GW_RUNTIME_ROOT/bin/crashpad_handler.disabled"
    fi
    chmod u+x "$GW_RUNTIME_ROOT/bin/xr_3da"
    if [ -f "$GW_RUNTIME_ROOT/bin/crashpad_handler" ]; then
        chmod u+x "$GW_RUNTIME_ROOT/bin/crashpad_handler"
    fi

    # Configs and shaders can be changed by the game; keep native copies on the Mac.
    # Large immutable resources stay on the disk that is already visible to macOS.
    for GW_RESOURCE in "$GW_GAME_ROOT/gamedata/"*; do
        [ -e "$GW_RESOURCE" ] || continue
        GW_RESOURCE_NAME="${GW_RESOURCE##*/}"
        case "$GW_RESOURCE_NAME" in
            configs|shaders|scripts|fonts)
                if [ ! -e "$GW_RUNTIME_ROOT/gamedata/$GW_RESOURCE_NAME" ]; then
                    /usr/bin/ditto "$GW_RESOURCE" "$GW_RUNTIME_ROOT/gamedata/$GW_RESOURCE_NAME"
                fi
                ;;
            *) gw_link_resource "$GW_RESOURCE" "$GW_RUNTIME_ROOT/gamedata/$GW_RESOURCE_NAME" ;;
        esac
    done
    if [ -d "$GW_GAME_ROOT/database" ]; then
        gw_link_resource "$GW_GAME_ROOT/database" "$GW_RUNTIME_ROOT/database"
    fi
    gw_link_addons
    cp "$GW_NATIVE_DIR/fsgame-macos.ltx" "$GW_RUNTIME_ROOT/fsgame.ltx"
    if [ -f "$GW_GAME_ROOT/openxray_plus.ltx" ] && [ ! -f "$GW_RUNTIME_ROOT/openxray_plus.ltx" ]; then
        cp "$GW_GAME_ROOT/openxray_plus.ltx" "$GW_RUNTIME_ROOT/openxray_plus.ltx"
    fi
    if [ ! -f "$GW_RUNTIME_ROOT/appdata/user.ltx" ]; then
        cp "$GW_NATIVE_DIR/user-macos.seed.ltx" "$GW_RUNTIME_ROOT/appdata/user.ltx"
    fi
    if [ ! -f "$GW_RUNTIME_ROOT/appdata/tmp.ltx" ]; then
        cp "$GW_RUNTIME_ROOT/appdata/user.ltx" "$GW_RUNTIME_ROOT/appdata/tmp.ltx"
    fi
    if [ ! -f "$GW_RUNTIME_ROOT/.saves-imported" ]; then
        for GW_SAVE in "$GW_GAME_ROOT/appdata/savedgames/"*; do
            [ -f "$GW_SAVE" ] || continue
            GW_SAVE_DEST="$GW_RUNTIME_ROOT/appdata/savedgames/${GW_SAVE##*/}"
            [ -e "$GW_SAVE_DEST" ] || cp -p "$GW_SAVE" "$GW_SAVE_DEST"
        done
        touch "$GW_RUNTIME_ROOT/.saves-imported"
    fi
    command -v python3 >/dev/null 2>&1 || gw_die 'Python 3 is required for native resource preparation (available with Xcode Command Line Tools).'
    python3 "$GW_NATIVE_DIR/prepare-resources.py" "$GW_GAME_ROOT" "$GW_RUNTIME_ROOT"
    # The engine's command-line parser splits -fsltx at spaces. Run from the
    # runtime directory and pass a plain relative filename, even if the Mac
    # mount point or Library/Application Support path contains spaces.
    gw_check_libraries
}

gw_check_libraries() {
    GW_LIBRARIES="$(/usr/bin/otool -L "$GW_RUNTIME_ROOT/bin/xr_3da" | /usr/bin/awk 'NR > 1 {print $1}')"
    GW_MISSING=0
    while IFS= read -r GW_LIBRARY; do
        case "$GW_LIBRARY" in
            /opt/homebrew/*)
                if [ ! -f "$GW_LIBRARY" ]; then
                    printf 'Missing library: %s\n' "$GW_LIBRARY" >&2
                    GW_MISSING=1
                fi
                ;;
        esac
    done <<< "$GW_LIBRARIES"
    [ "$GW_MISSING" -eq 0 ] || gw_die 'Some prebuilt dependencies are missing. Run Build-Mac.command to link against your installed libraries.'
}

gw_print_diagnostics() {
    printf '\nmacOS %s, %s\n' "$GW_MAC_VERSION" "$(uname -m)"
    /usr/bin/file "$GW_RUNTIME_ROOT/bin/xr_3da"
    cat "$GW_RUNTIME_ROOT/engine-origin.txt"
    printf '\nNative libraries:\n%s\n' "$GW_LIBRARIES"
}

gw_mirror_logs() {
    # Mirror only diagnostic logs back to the visible game folder when writable.
    # A read-only game disk is supported; the originals remain in the Mac runtime.
    GW_MIRROR_DIR="${GW_LOG_MIRROR_DIR:-$GW_NATIVE_DIR/logs}"
    if mkdir -p "$GW_MIRROR_DIR" 2>/dev/null; then
        for GW_LOG in "$GW_RUNTIME_ROOT/last-launch.log" "$GW_RUNTIME_ROOT/last-build.log" \
            "$GW_RUNTIME_ROOT/engine-origin.txt" "$GW_RUNTIME_ROOT/appdata/logs/"*.log; do
            [ -f "$GW_LOG" ] || continue
            cp "$GW_LOG" "$GW_MIRROR_DIR/${GW_LOG##*/}" 2>/dev/null || true
        done
    fi
}

gw_run_game() {
    gw_print_diagnostics
    # Launch the current engine inside a native bundle for the Dock name/icon.
    # The bundle's main executable remains the native launcher, so a Dock shortcut
    # still starts preparation and debug mode rather than a bare engine.
    GW_ENGINE_EXECUTABLE="$(python3 "$GW_NATIVE_DIR/prepare-game-app.py" "$GW_GAME_ROOT" "$GW_RUNTIME_ROOT")"
    printf '\nStarting Global War directly on macOS...\n'
    printf 'After the game exits, diagnostics will be copied to: %s/logs\n' "$GW_NATIVE_DIR"
    cd "$GW_RUNTIME_ROOT"
    # Real display-mode switch in fullscreen (OS scales a lower vid_mode to the whole screen)
    # instead of a Spaces fullscreen window with the frame stuck in a corner.
    export SDL_VIDEO_MAC_FULLSCREEN_SPACES=0
    set +e
    "$GW_ENGINE_EXECUTABLE" -fsltx fsgame.ltx -ltx user.ltx -nosplash "$@" \
        2>&1 | /usr/bin/tee "$GW_RUNTIME_ROOT/last-launch.log"
    GW_EXIT_CODE=${PIPESTATUS[0]}
    set -e
    gw_mirror_logs
    printf '\nGame exit code: %s\nLogs: %s\n' "$GW_EXIT_CODE" "$GW_RUNTIME_ROOT"
    return "$GW_EXIT_CODE"
}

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

if ! /usr/bin/python3 - "$GW_GAME_ROOT" <<'PY'
import json
import os
import re
import sys
from pathlib import Path

gw_root = Path(sys.argv[1]).resolve()
home = Path.home()

def ci_lookup(base: Path, name: str):
    if not base.is_dir():
        return None
    target = name.lower()
    try:
        for entry in base.iterdir():
            if entry.name.lower() == target:
                return entry
    except OSError:
        return None
    return None

def ci_file_nonempty(base: Path, *parts: str) -> bool:
    cur = base
    for p in parts:
        cur = ci_lookup(cur, p)
        if cur is None:
            return False
    try:
        return cur.is_file() and cur.stat().st_size > 0
    except OSError:
        return False

def ci_dir(base: Path, *parts: str) -> bool:
    cur = base
    for p in parts:
        cur = ci_lookup(cur, p)
        if cur is None:
            return False
    return cur.is_dir()

def has_archive(folder: Path) -> bool:
    if not folder.is_dir():
        return False
    try:
        for entry in folder.iterdir():
            if entry.is_file() and entry.stat().st_size > 0:
                low = entry.name.lower()
                if ".db" in low or low.endswith(".pack"):
                    return True
    except OSError:
        return False
    return False

def is_valid_cop(candidate: Path) -> bool:
    try:
        if not candidate.is_dir():
            return False
        cand_real = candidate.resolve()
        if cand_real == gw_root:
            return False
    except OSError:
        return False

    # Reject Global War / Call of Chernobyl folders
    if ci_file_nonempty(cand_real, "Stalker-CoC.exe") or ci_file_nonempty(cand_real, "openxray_plus.ltx"):
        return False
    if (ci_dir(cand_real, "database", "maps") or ci_dir(cand_real, "database", "config")) and (ci_dir(cand_real, "addons", "zonetactics") or ci_dir(cand_real, "addons", "zt") or ci_dir(cand_real, "addons", "alt_ai")):
        return False

    # Classic CoP
    if ci_file_nonempty(cand_real, "resources", "configs.db") and ci_file_nonempty(cand_real, "levels", "levels.db0"):
        return True
    if ci_file_nonempty(cand_real, "Stalker-COP.exe") and (
        ci_file_nonempty(cand_real, "resources", "configs.db")
        or ci_file_nonempty(cand_real, "resources", "resources.db0")
        or ci_file_nonempty(cand_real, "levels", "levels.db0")
    ):
        return True

    # Enhanced Edition CoP
    has_ee_exe = (
        ci_file_nonempty(cand_real, "bin", "xrEngine.exe")
        or ci_file_nonempty(cand_real, "bin_x64", "xrEngine.exe")
        or ci_file_nonempty(cand_real, "Stalker-COP.exe")
    )
    if has_ee_exe and ci_file_nonempty(cand_real, "fsgame.ltx"):
        res_dir = ci_lookup(cand_real, "resources")
        if (res_dir and has_archive(res_dir)) or has_archive(cand_real):
            return True
    return False

candidates = []
env_dir = os.environ.get("GW_ORIGINAL_COP_DIR", "").strip()
if env_dir:
    candidates.append(Path(env_dir))

cfg_path = home / "Library/Application Support/com.ruut.stalker.macpreview/config.json"
if cfg_path.is_file():
    try:
        cfg = json.loads(cfg_path.read_text(encoding="utf-8"))
        saved = ((cfg.get("run_params") or {}).get("original_cop_path") or "").strip()
        if saved:
            candidates.append(Path(saved))
    except Exception:
        pass

steam_libs = [home / "Library/Application Support/Steam"]
vdf = steam_libs[0] / "steamapps/libraryfolders.vdf"
if vdf.is_file():
    try:
        for m in re.finditer(r'"path"\s+"([^"]+)"', vdf.read_text(encoding="utf-8", errors="ignore")):
            steam_libs.append(Path(m.group(1).replace("\\\\", "\\")))
    except Exception:
        pass

for lib in steam_libs:
    sa = lib / "steamapps"
    for appid in ("41700", "2427430"):
        acf = sa / f"appmanifest_{appid}.acf"
        if acf.is_file():
            try:
                m = re.search(r'"installdir"\s+"([^"]+)"', acf.read_text(encoding="utf-8", errors="ignore"))
                if m:
                    candidates.append(sa / "common" / m.group(1))
            except Exception:
                pass
    candidates.append(sa / "common/Stalker Call of Pripyat")
    candidates.append(sa / "common/S.T.A.L.K.E.R. Call of Prypiat - Enhanced Edition")

for bottles_root in (
    home / "Library/Application Support/CrossOver/Bottles",
    home / "Library/Containers/com.isaacmarovitz.Whisky/Bottles",
):
    if bottles_root.is_dir():
        for bottle in bottles_root.iterdir():
            dc = bottle / "drive_c"
            for sub in (
                "Program Files (x86)/Steam/steamapps/common",
                "Program Files/Steam/steamapps/common",
                "GOG Games",
                "Program Files (x86)/GOG Galaxy/Games",
                "Program Files (x86)/GSC Game World",
                "Program Files/GSC Game World",
            ):
                base = dc / sub
                if base.is_dir():
                    for child in base.iterdir():
                        if child.is_dir():
                            candidates.append(child)

heroic = home / "Games/Heroic"
if heroic.is_dir():
    for child in heroic.iterdir():
        if child.is_dir():
            candidates.append(child)

found = next((str(c) for c in candidates if is_valid_cop(c)), None)
if not found:
    sys.exit(1)
print(found)
PY
then
    cat >&2 <<'MSG'
ERROR: Original S.T.A.L.K.E.R.: Call of Pripyat installation was not detected.
Select your original Call of Pripyat folder in GWD Launcher Mac.app or set GW_ORIGINAL_COP_DIR.
Steam: https://store.steampowered.com/app/41700/
GOG:   https://www.gog.com/en/games?developers=gsc-game-world

ОШИБКА: Не найдена оригинальная игра S.T.A.L.K.E.R.: Зов Припяти.
Укажите папку оригинала в GWD Launcher Mac.app или через переменную GW_ORIGINAL_COP_DIR.
MSG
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

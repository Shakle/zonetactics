#!/usr/bin/env python3
"""Audit and extract the clean Global War Zone Tactics (ZT) gamedata delta."""

from __future__ import annotations

import argparse
from datetime import datetime
import hashlib
import json
from pathlib import Path
import re
import shutil
import sys
import zipfile

DEFAULT_GAME_ROOT = Path("/Volumes/WD 512GB/Global-War-Mac")
DEFAULT_PATCHES_DIR = DEFAULT_GAME_ROOT / "macos-native/patches-0.5.5"
DEFAULT_BACKUPS_DIR = DEFAULT_GAME_ROOT / "macos-native/backups"
MTIME_CUTOFF = datetime(2026, 10, 31, 16, 40, 0).timestamp()

EXCLUDED_BUCKETS = {
    "EXCLUDE_LOCAL_USER",
    "EXCLUDE_ARMAMENT",
    "EXCLUDE_VISUALS",
    "EXCLUDE_SAVE_BREAKING",
}

EXCLUDE_LOCAL_USER_EXACT = {
    "configs/alife.ltx",
    "configs/axr_options.ltx",
    "configs/faction_editor_config.ltx",
    "configs/faction_editor_config.write.ltx",
}

INCLUDE_EXACT = {
    "configs/fonts.ltx",
    "configs/gameplay/dialogs.xml",
    "configs/smart_cover.ltx",
    "configs/system.ltx",
    "configs/game_maps_single.ltx",
    "configs/misc/simulation_objects_props.ltx",
    "configs/misc/sound/script_sound_axr.ltx",
    # 1.0.5 bug-fixed trader/stash/scope/weapon/silencer/ammo configs
    "configs/misc/secret_jupiter.ltx",
    "configs/misc/secret_zaton.ltx",
    "configs/misc/trade/profiles/base.ltx",
    "configs/misc/trade/profiles/outfits.ltx",
    "configs/misc/trade/trade_alfa_wpn.ltx",
    "configs/misc/trade/trade_angel.ltx",
    "configs/misc/trade/trade_darkstalker.ltx",
    "configs/misc/trade/trade_military.ltx",
    "configs/misc/trade/trade_monolith.ltx",
    "configs/misc/trade/trade_nimble.ltx",
    "configs/misc/trade/trade_owl.ltx",
    "configs/misc/trade/trade_spore.ltx",
    "configs/misc/trade/trade_veter.ltx",
    "configs/plugins/nimble_orders.ltx",
    "configs/weapons/ar/w_rpk.ltx",
    "configs/weapons/smg/w_kiparis_m2.ltx",
    "configs/weapons/smg/w_storm.ltx",
    "configs/weapons/weapon_ammo.ltx",
    "configs/weapons/weapon_scopes.ltx",
    "configs/weapons/weapon_silencers.ltx",
    # 1.0.5 cleanly bug-fixed armament configs (other armament/*.ltx remain excluded)
    "configs/misc/armament/alfa.ltx",
    "configs/misc/armament/killer.ltx",
    "configs/misc/armament/monolith.ltx",
    "configs/misc/armament/velhan.ltx",
    "configs/misc/armament/vgr.ltx",
    # 1.0.5-patch1 options UI binding fixes (hud_draw moved to mm_opt_interface)
    "configs/ui/ui_mm_opt.xml",
    "configs/ui/ui_mm_opt_16.xml",
}


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def classify(rel_posix: str) -> str:
    low = rel_posix.lower()
    name = low.rsplit("/", 1)[-1]

    if name == ".ds_store" or low in EXCLUDE_LOCAL_USER_EXACT:
        return "EXCLUDE_LOCAL_USER"
    if low in INCLUDE_EXACT:
        return "INCLUDE_ADDON"
    if (low.startswith("configs/misc/armament/") and low.endswith(".ltx")) or low == "configs/misc/squad_descr/csky_default_squads.ltx":
        return "EXCLUDE_ARMAMENT"
    if low.startswith("configs/gameplay/character_desc_") and low.endswith(".xml"):
        return "EXCLUDE_VISUALS"
    if low == "spawns/all.spawn":
        return "EXCLUDE_SAVE_BREAKING"
    if low.startswith("shaders/gl/") or low.startswith("textures/"):
        return "MACOS_ONLY"
    if low.startswith("configs/text/") and name == "st_zt_macos_sound.xml":
        return "MACOS_ONLY"
    if low.startswith("scripts/") and low.endswith(".script"):
        return "INCLUDE_ADDON"
    if low.startswith("configs/ai_tweaks/") and low.endswith(".ltx"):
        return "INCLUDE_ADDON"
    if low.startswith("configs/creatures/") and low.endswith(".ltx"):
        return "INCLUDE_ADDON"
    if low.startswith("configs/scripts/") and low.endswith(".ltx"):
        return "INCLUDE_ADDON"
    if low.startswith("configs/text/") and low.endswith(".xml"):
        return "INCLUDE_ADDON"
    if low.startswith("configs/zones/") and low.endswith(".ltx"):
        return "INCLUDE_ADDON"
    return "UNCLASSIFIED"


def load_official_patch_hashes(patches_dir: Path) -> dict[str, str]:
    hashes: dict[str, str] = {}
    for idx in range(1, 6):
        zp = patches_dir / f"0.5.5-patch{idx}" / "data1.zip"
        if not zp.is_file():
            continue
        with zipfile.ZipFile(zp, "r") as zf:
            for info in zf.infolist():
                if info.is_dir():
                    continue
                norm = info.filename.replace("\\", "/")
                if norm.lower().startswith("gamedata/"):
                    rel_low = norm[len("gamedata/"):].lower()
                    try:
                        data = zf.read(info)
                    except NotImplementedError as exc:
                        raise RuntimeError(
                            f"Unsupported zip compression in {zp.name} ({info.filename}): "
                            "run this script with Python 3.14+ (e.g. /opt/homebrew/bin/python3.14) for zstd support."
                        ) from exc
                    hashes[rel_low] = sha256_bytes(data)
    return hashes


def collect_earliest_backups(backups_dir: Path) -> dict[str, tuple[float, Path]]:
    earliest: dict[str, tuple[float, Path]] = {}
    if not backups_dir.is_dir():
        return earliest
    for p in backups_dir.rglob("*"):
        if not p.is_file() or p.name == ".DS_Store":
            continue
        parts = p.parts
        # Find the last 'gamedata' directory segment in the backup path
        gd_idx = -1
        for i, part in enumerate(parts):
            if part == "gamedata":
                gd_idx = i
        if gd_idx == -1 or gd_idx + 1 >= len(parts):
            continue
        rel_posix = "/".join(parts[gd_idx + 1:])
        rel_low = rel_posix.lower()
        mtime = p.stat().st_mtime
        prev = earliest.get(rel_low)
        if prev is None or mtime < prev[0]:
            earliest[rel_low] = (mtime, p)
    return earliest


def run_audit(game_root: Path, patches_dir: Path, backups_dir: Path) -> tuple[dict[str, list[dict]], dict[str, str]]:
    gamedata_root = game_root / "gamedata"
    if not gamedata_root.is_dir():
        raise FileNotFoundError(f"Missing gamedata directory: {gamedata_root}")

    patch_hashes = load_official_patch_hashes(patches_dir)
    earliest_backups = collect_earliest_backups(backups_dir)

    candidates: dict[str, tuple[Path, list[str]]] = {}

    for p in sorted(gamedata_root.rglob("*")):
        if not p.is_file():
            continue
        rel_posix = p.relative_to(gamedata_root).as_posix()
        rel_low = rel_posix.lower()
        reasons: list[str] = []

        st = p.stat()
        cur_hash: str | None = None

        if st.st_mtime >= MTIME_CUTOFF:
            cur_hash = sha256_file(p)
            patch_hash = patch_hashes.get(rel_low)
            if patch_hash is None or cur_hash != patch_hash:
                reasons.append("mtime>=2026-10-31T16:40")

        if rel_low in earliest_backups:
            if cur_hash is None:
                cur_hash = sha256_file(p)
            bkp_hash = sha256_file(earliest_backups[rel_low][1])
            patch_hash = patch_hashes.get(rel_low)
            if cur_hash != bkp_hash and (patch_hash is None or cur_hash != patch_hash):
                reasons.append("differs_from_earliest_backup")

        if reasons:
            candidates[rel_posix] = (p, reasons)

    buckets: dict[str, list[dict]] = {
        "INCLUDE_ADDON": [],
        "MACOS_ONLY": [],
        "EXCLUDE_LOCAL_USER": [],
        "EXCLUDE_ARMAMENT": [],
        "EXCLUDE_VISUALS": [],
        "EXCLUDE_SAVE_BREAKING": [],
        "UNCLASSIFIED": [],
    }

    for rel_posix in sorted(candidates.keys()):
        p, reasons = candidates[rel_posix]
        bucket = classify(rel_posix)
        st = p.stat()
        buckets[bucket].append({
            "path": rel_posix,
            "size": st.st_size,
            "mtime": datetime.fromtimestamp(st.st_mtime).isoformat(timespec="seconds"),
            "sha256": sha256_file(p),
            "reasons": reasons,
            "in_official_patch": rel_posix.lower() in patch_hashes,
        })

    return buckets, patch_hashes


def write_reports(dest: Path, buckets: dict[str, list[dict]], patch_count: int) -> None:
    report = {
        "generated_at": datetime.now().isoformat(timespec="seconds"),
        "official_patch_files_indexed": patch_count,
        "counts": {k: len(v) for k, v in buckets.items()},
        "buckets": buckets,
    }
    (dest / "audit-report.json").write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")

    lines = [
        "# Global War Zone Tactics (ZT) Delta Audit Summary",
        "",
        f"- Generated: `{report['generated_at']}`",
        f"- Official patch files indexed (`0.5.5-patch1..5`): `{patch_count}`",
        "",
        "## Counts",
        "",
        "| Bucket | Count |",
        "| --- | ---: |",
    ]
    for bucket, items in buckets.items():
        lines.append(f"| `{bucket}` | {len(items)} |")
    lines.append("")

    for bucket, items in buckets.items():
        lines.append(f"## {bucket} ({len(items)})")
        lines.append("")
        if not items:
            lines.append("_(none)_")
            lines.append("")
            continue
        for item in items:
            tag = " (in official patch)" if item["in_official_patch"] else ""
            lines.append(f"- `{item['path']}` — {item['size']} B, {item['mtime']}{tag}")
        lines.append("")

    (dest / "AUDIT-SUMMARY.md").write_text("\n".join(lines), encoding="utf-8")


def extract_files(game_root: Path, dest: Path, buckets: dict[str, list[dict]]) -> None:
    gamedata_src = game_root / "gamedata"
    include_dst = dest / "gamedata"
    macos_dst = dest / "macos-overlays" / "gamedata"

    if include_dst.exists():
        shutil.rmtree(include_dst)
    if macos_dst.exists():
        shutil.rmtree(macos_dst)
    include_dst.mkdir(parents=True, exist_ok=True)
    macos_dst.mkdir(parents=True, exist_ok=True)

    for item in buckets["INCLUDE_ADDON"]:
        rel = item["path"]
        src = gamedata_src / rel
        dst = include_dst / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src, dst)

    for item in buckets["MACOS_ONLY"]:
        rel = item["path"]
        src = gamedata_src / rel
        dst = macos_dst / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src, dst)

    # Preserve macOS Cyrillic font overlay (matching prepare-resources.py:19) above gamedata/configs/fonts.ltx.
    fonts_src = include_dst / "configs/fonts.ltx"
    if fonts_src.is_file():
        fonts_dst = macos_dst / "configs/fonts.ltx"
        fonts_dst.parent.mkdir(parents=True, exist_ok=True)
        fonts_raw = fonts_src.read_bytes()
        fonts_mac = re.sub(rb"(name\s*=\s*)(Graffiti1CTT|RobotoCondensed)\b", rb"\1Arial", fonts_raw)
        fonts_dst.write_bytes(fonts_mac)


def verify_dest(dest: Path) -> list[str]:
    problems: list[str] = []
    gd = dest / "gamedata"
    if not gd.is_dir():
        return [f"Missing extracted gamedata directory: {gd}"]
    for p in sorted(gd.rglob("*")):
        if not p.is_file():
            continue
        rel = p.relative_to(gd).as_posix()
        bucket = classify(rel)
        if bucket != "INCLUDE_ADDON":
            problems.append(f"Disallowed file in gamedata/: {rel} (bucket={bucket})")
    return problems


def main() -> int:
    parser = argparse.ArgumentParser(description="Audit and extract clean Zone Tactics (ZT) gamedata delta.")
    parser.add_argument("--game-root", type=Path, default=DEFAULT_GAME_ROOT)
    parser.add_argument("--patches-dir", type=Path, default=DEFAULT_PATCHES_DIR)
    parser.add_argument("--backups-dir", type=Path, default=DEFAULT_BACKUPS_DIR)
    parser.add_argument("--extract", type=Path, help="Extract INCLUDE_ADDON and MACOS_ONLY into destination.")
    parser.add_argument("--verify", type=Path, help="Verify destination gamedata/ contains no excluded/unclassified files.")
    parser.add_argument("--strict", action="store_true", help="Exit non-zero on UNCLASSIFIED or disallowed files.")
    args = parser.parse_args()

    if args.verify:
        problems = verify_dest(args.verify)
        if problems:
            for line in problems:
                print(f"ERROR: {line}", file=sys.stderr)
            return 1 if args.strict else 0
        print(f"VERIFY OK: {args.verify / 'gamedata'} contains only INCLUDE_ADDON files.")
        return 0

    buckets, patch_hashes = run_audit(args.game_root, args.patches_dir, args.backups_dir)

    print("=== AUDIT COUNTS ===")
    for k, v in buckets.items():
        print(f"  {k}: {len(v)}")

    if buckets["UNCLASSIFIED"]:
        print("\n=== UNCLASSIFIED FILES ===")
        for item in buckets["UNCLASSIFIED"]:
            print(f"  {item['path']} ({item['size']} B, {item['mtime']}, {','.join(item['reasons'])})")

    if args.extract:
        args.extract.mkdir(parents=True, exist_ok=True)
        write_reports(args.extract, buckets, len(patch_hashes))
        extract_files(args.game_root, args.extract, buckets)
        problems = verify_dest(args.extract)
        if problems:
            for line in problems:
                print(f"ERROR: {line}", file=sys.stderr)
            if args.strict:
                return 2

    if args.strict and buckets["UNCLASSIFIED"]:
        print("STRICT FAIL: unclassified files detected.", file=sys.stderr)
        return 3

    return 0


if __name__ == "__main__":
    raise SystemExit(main())

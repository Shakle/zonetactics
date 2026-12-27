#!/usr/bin/env python3
"""Build verified, offline-installable Global War Zone Tactics (ZT) release archives."""

from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import zipfile

REPO_ROOT = Path(__file__).resolve().parent.parent
DIST_DIR = REPO_ROOT / "dist"
ADDON_PREFIX = "addons/zonetactics"
PYTHON314 = Path("/opt/homebrew/bin/python3.14")
LUAJIT = Path("/opt/homebrew/bin/luajit")


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def run_preflight() -> None:
    py = str(PYTHON314) if PYTHON314.is_file() else sys.executable
    subprocess.run([py, str(REPO_ROOT / "tools/audit_delta.py"), "--verify", str(REPO_ROOT), "--strict"], check=True)

    luajit_bin = str(LUAJIT) if LUAJIT.is_file() else "luajit"
    scripts_dir = REPO_ROOT / "gamedata/scripts"
    count = 0
    for script in sorted(scripts_dir.glob("*.script")):
        subprocess.run([luajit_bin, "-bl", str(script)], stdout=subprocess.DEVNULL, check=True)
        count += 1
    print(f"LuaJIT bytecode check OK ({count} scripts)")

    subprocess.run([luajit_bin, str(REPO_ROOT / "tests/test_gw_ai_medkits.lua"), str(scripts_dir)], check=True)


def pack_zip(
    out_path: Path,
    base_manifest: dict,
    platform_tag: str,
    include_macos_overlay: bool,
    macos_bin: Path | None,
    win_bin_dir: Path | None,
    win_launcher_exe: Path | None = None,
    macos_launcher_app: Path | None = None,
) -> tuple[str, int]:
    entries: list[tuple[str, Path, int]] = []  # (arcname, disk_path, unix_mode)
    files_sha256: dict[str, str] = {}

    def add_addon_file(rel: str, disk_path: Path, mode: int = 0o644) -> None:
        rel_posix = rel.replace("\\", "/")
        arcname = f"{ADDON_PREFIX}/{rel_posix}"
        files_sha256[rel_posix] = sha256_file(disk_path)
        entries.append((arcname, disk_path, mode))

    # Core gamedata overlay
    gd_root = REPO_ROOT / "gamedata"
    for p in sorted(gd_root.rglob("*")):
        if p.is_file() and p.name != ".DS_Store":
            rel = "gamedata/" + p.relative_to(gd_root).as_posix()
            add_addon_file(rel, p)

    # macOS shader/texture case fixes
    if include_macos_overlay:
        mac_root = REPO_ROOT / "macos-overlays/gamedata"
        if mac_root.is_dir():
            for p in sorted(mac_root.rglob("*")):
                if p.is_file() and p.name != ".DS_Store":
                    rel = "macos-overlays/gamedata/" + p.relative_to(mac_root).as_posix()
                    add_addon_file(rel, p)

    # Engine binary payload
    if macos_bin is not None:
        add_addon_file("bin/xr_3da", macos_bin, 0o755)
    if macos_launcher_app is not None:
        app_name = macos_launcher_app.name
        for p in sorted(macos_launcher_app.rglob("*")):
            if p.is_file() and p.name != ".DS_Store":
                mode = 0o755 if (p.stat().st_mode & 0o100) else 0o644
                rel = f"{app_name}/" + p.relative_to(macos_launcher_app).as_posix()
                add_addon_file(rel, p, mode)
    if win_bin_dir is not None:
        for p in sorted(win_bin_dir.rglob("*")):
            if p.is_file() and p.name != ".DS_Store":
                if p.name.lower() == "start-zt.exe":
                    if win_launcher_exe is None:
                        win_launcher_exe = p
                    continue
                rel = "bin/" + p.relative_to(win_bin_dir).as_posix()
                add_addon_file(rel, p)

    # Platform-specific docs and templates
    if platform_tag == "windows-x64":
        readme_src = REPO_ROOT / "templates/README-INSTALL-win64.txt"
        fsgame_src = REPO_ROOT / "templates/fsgame_zt-win64.ltx"
        patch_notes_src = REPO_ROOT / "docs/win64/PATCH-NOTES.md"
        dev_guide_src = REPO_ROOT / "docs/win64/DEVELOPER-GUIDE.md"
        changelog_src = REPO_ROOT / "docs/win64/CHANGELOG.md"
        third_party_src = REPO_ROOT / "docs/win64/THIRD-PARTY-LICENSES.txt"
    elif platform_tag == "macos-arm64":
        readme_src = REPO_ROOT / "templates/README-INSTALL-macos.txt"
        fsgame_src = REPO_ROOT / "templates/fsgame_zt-macos.ltx"
        patch_notes_src = REPO_ROOT / "docs/macos/PATCH-NOTES.md"
        dev_guide_src = REPO_ROOT / "docs/macos/DEVELOPER-GUIDE.md"
        changelog_src = REPO_ROOT / "docs/macos/CHANGELOG.md"
        third_party_src = REPO_ROOT / "docs/macos/THIRD-PARTY-LICENSES.txt"
    else:
        readme_src = REPO_ROOT / "templates/README-INSTALL.txt"
        fsgame_src = REPO_ROOT / "templates/fsgame_zt.ltx"
        patch_notes_src = REPO_ROOT / "docs/PATCH-NOTES.md"
        dev_guide_src = REPO_ROOT / "docs/DEVELOPER-GUIDE.md"
        changelog_src = REPO_ROOT / "CHANGELOG.md"
        third_party_src = REPO_ROOT / "THIRD-PARTY-LICENSES.txt"

    # Helper launchers, docs, and licenses — ALL isolated inside addons/zonetactics/ (zero root files)
    add_addon_file("README-INSTALL.txt", readme_src)
    add_addon_file("PATCH-NOTES.md", patch_notes_src)
    add_addon_file("DEVELOPER-GUIDE.md", dev_guide_src)
    add_addon_file("CHANGELOG.md", changelog_src)
    add_addon_file("LICENSE", REPO_ROOT / "LICENSE")
    add_addon_file("THIRD-PARTY-LICENSES.txt", third_party_src)
    add_addon_file("fsgame_zt.ltx", fsgame_src)

    if platform_tag in ("windows-x64", "any"):
        add_addon_file("Start-ZT.bat", REPO_ROOT / "templates/Start-ZT.bat")
        add_addon_file("Start-ZT-Debug.bat", REPO_ROOT / "templates/Start-ZT-Debug.bat")
    if platform_tag == "windows-x64":
        if win_launcher_exe is None:
            raise FileNotFoundError("Missing Start-ZT.exe for windows-x64 archive (pass --win-launcher-exe or place it in --win-bin-dir).")
        add_addon_file("Start-ZT.exe", win_launcher_exe, 0o755)
    if platform_tag in ("macos-arm64", "any"):
        add_addon_file("Start-ZT-Mac.command", REPO_ROOT / "templates/Start-ZT-Mac.command", 0o755)
        add_addon_file("Start-ZT-Debug-Mac.command", REPO_ROOT / "templates/Start-ZT-Debug-Mac.command", 0o755)

    manifest = dict(base_manifest)
    manifest["platform"] = platform_tag
    manifest["files_sha256"] = dict(sorted(files_sha256.items()))
    manifest_bytes = (json.dumps(manifest, indent=2, ensure_ascii=False) + "\n").encode("utf-8")

    out_path.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(out_path, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as zf:
        zinfo = zipfile.ZipInfo(f"{ADDON_PREFIX}/addon.json")
        zinfo.external_attr = (0o100644 << 16)
        zinfo.compress_type = zipfile.ZIP_DEFLATED
        zf.writestr(zinfo, manifest_bytes)

        for arcname, disk_path, mode in entries:
            zi = zipfile.ZipInfo(arcname)
            zi.compress_type = zipfile.ZIP_DEFLATED
            zi.external_attr = ((0o100000 | mode) << 16)
            zf.writestr(zi, disk_path.read_bytes())

        # Convenience copy of installation instructions right next to addons/ at the archive root.
        readme_zi = zipfile.ZipInfo("README-INSTALL.txt")
        readme_zi.compress_type = zipfile.ZIP_DEFLATED
        readme_zi.external_attr = ((0o100000 | 0o644) << 16)
        zf.writestr(readme_zi, readme_src.read_bytes())

    digest = sha256_file(out_path)
    return digest, out_path.stat().st_size


def main() -> int:
    parser = argparse.ArgumentParser(description="Build Global War Zone Tactics (ZT) release zips.")
    parser.add_argument("--macos-bin", type=Path, help="Path to compiled ARM64 xr_3da.")
    parser.add_argument("--macos-launcher-app", type=Path, help="Path to compiled GWD Launcher Mac.app bundle.")
    parser.add_argument("--win-bin-dir", type=Path, help="Directory with compiled Windows x64 engine exe/dlls.")
    parser.add_argument("--win-launcher-exe", type=Path, help="Path to compiled Windows GUI stub Start-ZT.exe.")
    parser.add_argument("--gamedata-only", action="store_true", help="Build cross-platform gamedata-only zip.")
    parser.add_argument("--skip-checks", action="store_true", help="Skip preflight audit/LuaJIT/unit tests.")
    args = parser.parse_args()

    if not args.skip_checks:
        run_preflight()

    base_manifest = json.loads((REPO_ROOT / "addon.json").read_text(encoding="utf-8"))
    version = base_manifest["version"]

    if args.macos_launcher_app and not args.macos_launcher_app.is_dir():
        raise FileNotFoundError(f"macOS launcher app not found: {args.macos_launcher_app}")

    built: list[tuple[str, str, int]] = []
    if args.macos_bin:
        if not args.macos_bin.is_file():
            raise FileNotFoundError(f"macOS binary not found: {args.macos_bin}")
        name = f"GW-ZT-{version}-macos-arm64.zip"
        digest, size = pack_zip(
            DIST_DIR / name,
            base_manifest,
            "macos-arm64",
            True,
            args.macos_bin,
            None,
            None,
            args.macos_launcher_app,
        )
        built.append((name, digest, size))
        print(f"BUILT {name} ({size} bytes) sha256={digest}")

    if args.win_launcher_exe and not args.win_launcher_exe.is_file():
        raise FileNotFoundError(f"Windows launcher stub not found: {args.win_launcher_exe}")

    if args.win_bin_dir:
        if not args.win_bin_dir.is_dir():
            raise FileNotFoundError(f"Windows bin dir not found: {args.win_bin_dir}")
        name = f"GW-ZT-{version}-win64.zip"
        digest, size = pack_zip(
            DIST_DIR / name,
            base_manifest,
            "windows-x64",
            False,
            None,
            args.win_bin_dir,
            args.win_launcher_exe,
        )
        built.append((name, digest, size))
        print(f"BUILT {name} ({size} bytes) sha256={digest}")

    if not args.macos_bin and not args.win_bin_dir and not args.gamedata_only:
        parser.error("Specify at least one of --macos-bin, --win-bin-dir, or --gamedata-only.")

    if args.gamedata_only:
        name = f"GW-ZT-{version}-gamedata-only.zip"
        digest, size = pack_zip(DIST_DIR / name, base_manifest, "any", True, None, None)
        built.append((name, digest, size))
        print(f"BUILT {name} ({size} bytes) sha256={digest}")

    if built:
        sums = "".join(f"{digest}  {name}\n" for name, digest, _ in built)
        (DIST_DIR / "SHA256SUMS.txt").write_text(sums, encoding="utf-8")
        print(f"Wrote {DIST_DIR / 'SHA256SUMS.txt'}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

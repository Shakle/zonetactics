#!/usr/bin/env python3
"""Export and restore the full Zone Tactics (ZT) development workspace.

Keeps Global War 0.5.5 game assets (database/, vanilla gamedata/) and compiled
binaries out of git while making it possible to restore the patched C++ engine,
macOS Tauri launcher, native scripts, docs, tests, and live QA harness on any
new macOS or Windows machine.
"""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_GAME_ROOT = Path("/Volumes/WD 512GB/Global-War-Mac")

ROOT_SCRIPTS = (
    "Build-Mac.command",
    "Build-Launcher-Mac.command",
    "Start-Launcher-Mac.command",
)

MACOS_NATIVE_FILES = (
    "macos-common.sh",
    "fsgame-macos.ltx",
    "user-macos.seed.ltx",
    "graphics-m2pro-v1.ltx",
    "prepare-resources.py",
    "prepare-game-app.py",
    "test_prepare_resources.py",
    "manifest.json",
    "README.md",
    "MACOS-STATUS.md",
    "GRAPHICS-M2PRO.md",
    "NPC-AI-HANDOFF.md",
)

MACOS_NATIVE_DIRS = (
    "tests",
    "native-qa",
)

SKIP_NAMES = {".DS_Store", "__pycache__"}
SKIP_SUFFIXES = {".pyc", ".o", ".log"}


def should_skip_path(path: Path) -> bool:
    if any(part in SKIP_NAMES for part in path.parts):
        return True
    if path.name in SKIP_NAMES or path.suffix.lower() in SKIP_SUFFIXES:
        return True
    return False


def git_run(
    cwd: Path,
    args: list[str],
    *,
    capture_bytes: bool = False,
    input_bytes: bytes | None = None,
    check: bool = True,
) -> subprocess.CompletedProcess:
    env = {**os.environ, "GIT_TERMINAL_PROMPT": "0"}
    return subprocess.run(
        ["git", "-C", str(cwd), *args],
        env=env,
        input=input_bytes,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=not capture_bytes and input_bytes is None,
        check=check,
    )


def copy_tree_filtered(src: Path, dst: Path) -> int:
    count = 0
    for item in sorted(src.rglob("*")):
        rel = item.relative_to(src)
        if should_skip_path(rel):
            continue
        if item.is_file() or item.is_symlink():
            out = dst / rel
            out.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(item, out, follow_symlinks=False)
            count += 1
    return count


def export_patched_repo(
    *,
    label: str,
    src_repo: Path,
    dest_dir: Path,
    patch_filename: str,
) -> None:
    if not (src_repo / ".git").exists():
        raise FileNotFoundError(f"Missing git repository for {label}: {src_repo}")

    remote_url = git_run(src_repo, ["remote", "get-url", "origin"]).stdout.strip()
    branch = git_run(src_repo, ["rev-parse", "--abbrev-ref", "HEAD"]).stdout.strip()
    base_commit = git_run(src_repo, ["rev-parse", "HEAD"]).stdout.strip()

    # Detect binary modified files via numstat ('-\t-\t<path>').
    numstat = git_run(
        src_repo, ["-c", "core.autocrlf=input", "diff", "--numstat", "-z"]
    ).stdout
    binary_modified: list[str] = []
    # In -z format, entries are NUL-terminated; binary rows look like "-\t-\tpath".
    for entry in numstat.split("\0"):
        if not entry:
            continue
        parts = entry.split("\t", 2)
        if len(parts) == 3 and parts[0] == "-" and parts[1] == "-":
            binary_modified.append(parts[2])
    binary_modified = sorted(set(binary_modified))

    # Generate clean text-only patch excluding binary modified files.
    diff_args = ["-c", "core.autocrlf=input", "diff", "--no-ext-diff", "--", "."]
    for rel in binary_modified:
        diff_args.append(f":(exclude){rel}")
    patch_bytes: bytes = git_run(
        src_repo, diff_args, capture_bytes=True
    ).stdout

    # Collect untracked non-ignored files.
    untracked_raw = git_run(
        src_repo, ["ls-files", "--others", "--exclude-standard", "-z"]
    ).stdout
    added_files: list[str] = []
    for rel in sorted(untracked_raw.split("\0")):
        if not rel:
            continue
        rel_path = Path(rel)
        if should_skip_path(rel_path):
            continue
        if (src_repo / rel_path).is_file():
            added_files.append(rel)

    # Recreate layer directory cleanly.
    if dest_dir.exists():
        shutil.rmtree(dest_dir)
    overlay_dir = dest_dir / "overlay"
    overlay_dir.mkdir(parents=True, exist_ok=True)

    (dest_dir / patch_filename).write_bytes(patch_bytes)

    overlay_files = sorted(set(binary_modified + added_files))
    for rel in overlay_files:
        src_file = src_repo / rel
        dst_file = overlay_dir / rel
        dst_file.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src_file, dst_file)

    metadata = {
        "repository": remote_url,
        "branch": branch,
        "base_commit": base_commit,
        "patch_file": patch_filename,
        "overlay_binary_files": binary_modified,
        "overlay_added_files": added_files,
    }
    (dest_dir / "upstream.json").write_text(
        json.dumps(metadata, indent=2, ensure_ascii=False) + "\n",
        encoding="utf-8",
    )

    print(
        f"EXPORTED {label}: base={base_commit[:7]} ({branch}), "
        f"patch={len(patch_bytes)} B, overlay={len(overlay_files)} files"
    )


def export_macos_native(game_root: Path, dest_dir: Path) -> None:
    src_native = game_root / "macos-native"
    if not src_native.is_dir():
        raise FileNotFoundError(f"Missing macos-native directory: {src_native}")

    if dest_dir.exists():
        shutil.rmtree(dest_dir)
    dest_dir.mkdir(parents=True, exist_ok=True)

    root_scripts_dst = dest_dir / "root-scripts"
    root_scripts_dst.mkdir(parents=True, exist_ok=True)
    scripts_copied = 0
    for name in ROOT_SCRIPTS:
        src = game_root / name
        if not src.is_file():
            raise FileNotFoundError(f"Missing root script: {src}")
        shutil.copy2(src, root_scripts_dst / name)
        scripts_copied += 1

    files_copied = 0
    for name in MACOS_NATIVE_FILES:
        src = src_native / name
        if not src.is_file():
            raise FileNotFoundError(f"Missing macos-native file: {src}")
        shutil.copy2(src, dest_dir / name)
        files_copied += 1

    dir_counts: dict[str, int] = {}
    for dirname in MACOS_NATIVE_DIRS:
        src = src_native / dirname
        if not src.is_dir():
            raise FileNotFoundError(f"Missing macos-native directory: {src}")
        dir_counts[dirname] = copy_tree_filtered(src, dest_dir / dirname)

    print(
        f"EXPORTED macos-native: root-scripts={scripts_copied}, "
        f"files={files_copied}, dirs={dir_counts}"
    )


def cmd_export(args: argparse.Namespace) -> int:
    game_root = args.game_root.resolve()
    if not game_root.is_dir():
        raise FileNotFoundError(f"Game root not found: {game_root}")

    export_patched_repo(
        label="engine",
        src_repo=game_root / "macos-native/engine-src",
        dest_dir=REPO_ROOT / "engine",
        patch_filename="xray-16-zt.patch",
    )
    export_patched_repo(
        label="launcher",
        src_repo=game_root / "macos-native/launcher-src",
        dest_dir=REPO_ROOT / "launcher",
        patch_filename="launcher-gw-zt.patch",
    )
    export_macos_native(game_root, REPO_ROOT / "macos-native")
    print("Workspace export complete.")
    return 0


def restore_patched_repo(
    *,
    label: str,
    layer_dir: Path,
    target_dir: Path,
    force: bool,
    init_submodules: bool,
) -> None:
    meta_path = layer_dir / "upstream.json"
    if not meta_path.is_file():
        raise FileNotFoundError(f"Missing {meta_path}")
    meta = json.loads(meta_path.read_text(encoding="utf-8"))
    repository = meta["repository"]
    base_commit = meta["base_commit"]
    patch_path = layer_dir / meta["patch_file"]
    overlay_dir = layer_dir / "overlay"

    if target_dir.exists():
        if any(target_dir.iterdir()):
            if not force:
                raise RuntimeError(
                    f"Target {label} directory is not empty: {target_dir} "
                    "(pass --force to replace it)."
                )
            shutil.rmtree(target_dir)
        else:
            target_dir.rmdir()

    target_dir.mkdir(parents=True, exist_ok=True)
    print(f"RESTORING {label} -> {target_dir} (base {base_commit[:7]})...")

    git_run(target_dir, ["init"])
    git_run(target_dir, ["config", "core.autocrlf", "input"])
    git_run(target_dir, ["config", "core.eol", "lf"])
    git_run(target_dir, ["remote", "add", "origin", repository])
    git_run(target_dir, ["fetch", "--depth", "1", "origin", base_commit])
    git_run(target_dir, ["checkout", "--detach", base_commit])

    if patch_path.is_file() and patch_path.stat().st_size > 0:
        # Normalize CRLF -> LF when feeding the patch to `git apply` so Windows
        # checkouts with `core.autocrlf=true` or ZIP downloads still apply cleanly
        # onto the LF working tree checked out with `core.autocrlf=input`.
        patch_bytes = patch_path.read_bytes().replace(b"\r\n", b"\n")
        git_run(
            target_dir,
            ["apply", "--whitespace=nowarn", "-"],
            input_bytes=patch_bytes,
        )

    overlay_count = 0
    if overlay_dir.is_dir():
        overlay_count = copy_tree_filtered(overlay_dir, target_dir)

    if init_submodules:
        print(f"  Updating submodules for {label}...")
        git_run(target_dir, ["submodule", "sync", "--recursive"])
        git_run(
            target_dir,
            ["submodule", "update", "--init", "--recursive", "--depth", "1", "--jobs", "4"],
        )

    print(
        f"RESTORED {label}: commit={base_commit[:7]}, overlay={overlay_count} files, "
        f"submodules={'yes' if init_submodules else 'skipped'}"
    )


def restore_macos_native(game_root: Path, src_dir: Path) -> None:
    if not src_dir.is_dir():
        raise FileNotFoundError(f"Missing macos-native snapshot in repo: {src_dir}")

    dst_native = game_root / "macos-native"
    dst_native.mkdir(parents=True, exist_ok=True)

    root_scripts_src = src_dir / "root-scripts"
    for name in ROOT_SCRIPTS:
        src = root_scripts_src / name
        if src.is_file():
            shutil.copy2(src, game_root / name)

    for name in MACOS_NATIVE_FILES:
        src = src_dir / name
        if src.is_file():
            shutil.copy2(src, dst_native / name)

    for dirname in MACOS_NATIVE_DIRS:
        src = src_dir / dirname
        if src.is_dir():
            dst = dst_native / dirname
            if dst.exists():
                shutil.rmtree(dst)
            copy_tree_filtered(src, dst)

    print(f"RESTORED macos-native scripts, docs, tests, and native-qa -> {dst_native}")


def cmd_restore(args: argparse.Namespace) -> int:
    if args.engine_only:
        if args.engine_dir is not None:
            engine_dir = args.engine_dir.resolve()
        elif args.game_root is not None:
            engine_dir = args.game_root.resolve() / "macos-native/engine-src"
        else:
            raise ValueError("--engine-only requires --engine-dir or --game-root.")

        restore_patched_repo(
            label="engine",
            layer_dir=REPO_ROOT / "engine",
            target_dir=engine_dir,
            force=args.force,
            init_submodules=not args.no_submodules,
        )
        print("\nNext steps (Windows engine build):")
        print(
            f'  powershell -ExecutionPolicy Bypass -File "{REPO_ROOT / "tools/build_win64_local.ps1"}" '
            f'-EngineSrc "{engine_dir}" -CopyOutTo "{REPO_ROOT / "win64-bin"}"'
        )
        return 0

    if args.game_root is None:
        raise ValueError("Specify --game-root <path> (or use --engine-only --engine-dir <path>).")

    game_root = args.game_root.resolve()
    game_root.mkdir(parents=True, exist_ok=True)
    engine_dir = (
        args.engine_dir.resolve()
        if args.engine_dir is not None
        else game_root / "macos-native/engine-src"
    )
    launcher_dir = (
        args.launcher_dir.resolve()
        if args.launcher_dir is not None
        else game_root / "macos-native/launcher-src"
    )

    restore_patched_repo(
        label="engine",
        layer_dir=REPO_ROOT / "engine",
        target_dir=engine_dir,
        force=args.force,
        init_submodules=not args.no_submodules,
    )
    if not args.skip_launcher:
        restore_patched_repo(
            label="launcher",
            layer_dir=REPO_ROOT / "launcher",
            target_dir=launcher_dir,
            force=args.force,
            init_submodules=False,
        )
    restore_macos_native(game_root, REPO_ROOT / "macos-native")

    print("\nWorkspace restore complete! (gamedata/ and database/ were not touched.)")
    print("Next steps:")
    print(f"  - macOS engine: build with CMake from {engine_dir} (flags in engine/overlay/.github/workflows/build-zt.yml)")
    if not args.skip_launcher:
        print(f'  - macOS launcher: bash "{game_root / "Build-Launcher-Mac.command"}"')
    print(f'  - Unit tests: luajit "{REPO_ROOT / "tests/test_gw_ai_medkits.lua"}" "{REPO_ROOT / "gamedata/scripts"}"')
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Export/restore Zone Tactics (ZT) engine, launcher, and macOS workspace."
    )
    sub = parser.add_subparsers(dest="command", required=True)

    p_export = sub.add_parser("export", help="Export workspace layers into this repository.")
    p_export.add_argument(
        "--game-root",
        type=Path,
        default=DEFAULT_GAME_ROOT,
        help=f"Path to Global War Mac workspace (default: {DEFAULT_GAME_ROOT}).",
    )
    p_export.set_defaults(func=cmd_export)

    p_restore = sub.add_parser("restore", help="Restore workspace layers onto a new machine.")
    p_restore.add_argument(
        "--game-root",
        type=Path,
        help="Target Global War 0.5.5 root directory.",
    )
    p_restore.add_argument(
        "--engine-only",
        action="store_true",
        help="Restore only the C++ engine tree (for Windows build hosts).",
    )
    p_restore.add_argument(
        "--engine-dir",
        type=Path,
        help="Custom destination for engine-src (default: <game-root>/macos-native/engine-src).",
    )
    p_restore.add_argument(
        "--launcher-dir",
        type=Path,
        help="Custom destination for launcher-src (default: <game-root>/macos-native/launcher-src).",
    )
    p_restore.add_argument(
        "--skip-launcher",
        action="store_true",
        help="Skip restoring launcher-src.",
    )
    p_restore.add_argument(
        "--no-submodules",
        action="store_true",
        help="Skip git submodule update for engine-src.",
    )
    p_restore.add_argument(
        "--force",
        action="store_true",
        help="Replace non-empty target engine-src / launcher-src directories.",
    )
    p_restore.set_defaults(func=cmd_restore)
    return parser


def main() -> int:
    parser = build_parser()
    args = parser.parse_args()
    try:
        return args.func(args)
    except subprocess.CalledProcessError as exc:
        if exc.stderr:
            sys.stderr.write(
                exc.stderr.decode("utf-8", errors="replace")
                if isinstance(exc.stderr, bytes)
                else exc.stderr
            )
        print(f"ERROR: command failed (exit {exc.returncode}): {exc.cmd}", file=sys.stderr)
        return exc.returncode or 1
    except Exception as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())

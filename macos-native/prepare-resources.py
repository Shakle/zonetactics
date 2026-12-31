#!/usr/bin/env python3
"""Synchronize Mac-writable resources, preserving local edits across updates."""
import hashlib
from datetime import datetime
import json
from pathlib import Path
import re
import sys


# The macOS library of the official addon gw_eoc is older than the Windows one: it reads its settings from the former
# folder. The copy lives only in the runtime, so it follows every patch of the game.
FORMER_FOLDERS = {"configs/plugins/gw_eoc/": "configs/misc/gw_eoc/"}


def digest(data):
    return hashlib.sha256(data).hexdigest()


def native_content(key, data):
    if key == "configs/fonts.ltx":
        # A base older than Global War 2026.12.31 has no menu font, and its fonts lacked the Cyrillic glyphs: Arial there.
        # A newer one is left alone: the engine finds its fonts by name, and they have the glyphs.
        if not re.search(rb"^\[hud_font_menu\]", data, re.M):
            data = re.sub(rb"(name\s*=\s*)(Graffiti1CTT|RobotoCondensed)\b", rb"\1Arial", data)
            data += b"\n; Native macOS menu font\n[hud_font_menu]:hud_font_di\n"
    elif key.startswith("configs/text/") and key.endswith("/ui_st_mm.xml"):
        data = re.sub(rb'(<string id="renderer_r3">\s*<text>)[^<]*(</text>)', rb'\1OpenGL (Apple)\2', data)
    elif key == "shaders/gl/common.h":
        data = (b"// Apple GLSL needs defined integer identifiers in #if.\n"
                b"#ifndef SUN_QUALITY\n#define SUN_QUALITY 0\n#endif\n"
                b"#ifndef SSAO_QUALITY\n#define SSAO_QUALITY 0\n#endif\n") + data
    elif key == "shaders/gl/models_lfo_light_dot_weapons.ps":
        # `input` is a reserved identifier in GLSL 4.10.
        data = re.sub(rb"\binput\b", b"input_value", data)
    elif re.fullmatch(r"shaders/gl/iostructs/v_model_\w+\.h", key):
        # Models without skinning declare the normal with three components, and Apple GLSL checks it.
        data = re.sub(rb"^#ifdef[ \t]+SKIN_0[ \t]*(?=\r?\n[^\n]*float3\s+v_model_N\b)",
                      b"#if defined(SKIN_NONE) || defined(SKIN_0)", data, flags=re.M)
    elif key == "scripts/_g.script":
        data = (b"-- Native macOS Lua module search paths.\n"
                b'package.path = package.path .. ";./gamedata/?.script;./gamedata/?.lua"\n') + data
    return data


def game_files(source, folder):
    """The files of a gamedata folder by the keys they get in the runtime."""
    files = {}
    for src in sorted(source.rglob("*")):
        if not src.is_file() or src.name == ".DS_Store":
            continue
        relative = src.relative_to(source).as_posix()
        # Engine lookups lowercase font names on POSIX.
        if folder == "fonts":
            relative = relative.lower()
        files[f"{folder}/{relative}"] = src
    for current, former in FORMER_FOLDERS.items():
        for key in [k for k in files if k.startswith(current)]:
            files.setdefault(former + key[len(current):], files[key])
    return files


def lower_name(path):
    """A Mac disk ignores the case, so a file copied earlier keeps its capitals, and the engine does not find that font."""
    for entry in path.parent.iterdir():
        if entry.name != path.name and entry.name.lower() == path.name and entry.samefile(path):
            entry.rename(path)
            return


def apply_graphics_profile(game, runtime):
    profile = game / "macos-native/graphics-m2pro-v1.ltx"
    if not profile.is_file():
        return
    raw = profile.read_bytes()
    marker = runtime / ".graphics-m2pro-v1-applied.json"
    if marker.exists() and json.loads(marker.read_text()).get("sha256") == digest(raw):
        return
    options = {}
    for line in raw.splitlines():
        line = line.strip()
        if line and not line.startswith(b";"):
            key, value = line.split(None, 1)
            options[key] = value
    backup = runtime / ".native-backups" / ("graphics-" + datetime.now().strftime("%Y%m%d-%H%M%S-%f"))
    backup.mkdir(parents=True)
    written = []
    for name in ("user.ltx", "tmp.ltx"):
        path = runtime / "appdata" / name
        if not path.is_file():
            continue
        data = path.read_bytes()
        (backup / name).write_bytes(data)
        newline = b"\r\n" if b"\r\n" in data else b"\n"
        pending = dict(options)
        lines = []
        for line in data.splitlines(keepends=True):
            tokens = line.strip().split(None, 1)
            if tokens and tokens[0] in options:
                key = tokens[0]
                lines.append(key + b" " + options[key] + newline)
                pending.pop(key, None)
            else:
                lines.append(line)
        output = b"".join(lines)
        if pending:
            if output and not output.endswith(b"\n"):
                output += newline
            output += b"".join(key + b" " + value + newline for key, value in pending.items())
        temp = path.with_suffix(".graphics.tmp")
        temp.write_bytes(output)
        temp.replace(path)
        written.append(name)
    if "user.ltx" not in written:
        raise RuntimeError("Cannot apply graphics profile: user.ltx is missing")
    marker.write_text(json.dumps({"sha256": digest(raw), "backup": str(backup), "files": written}, indent=2) + "\n")
    print(f"Applied M2 Pro graphics at 1280x800. Previous settings: {backup}")


def prepare(game, runtime):
    state_path = runtime / ".native-resource-state.json"
    state = json.loads(state_path.read_text()) if state_path.exists() else {}
    next_state = {}
    conflicts = []
    managed = ("configs", "shaders", "scripts", "fonts")
    for folder in managed:
        source = game / "gamedata" / folder
        target = runtime / "gamedata" / folder
        if target.is_symlink():
            if target.resolve() != source.resolve():
                raise RuntimeError(f"Unexpected resource link: {target}")
            target.unlink()
        target.mkdir(parents=True, exist_ok=True)
        for key, src in game_files(source, folder).items():
            dest = runtime / "gamedata" / key
            raw = src.read_bytes()
            output = native_content(key, raw)
            previous = state.get(key)
            current = dest.read_bytes() if dest.exists() else None
            legacy = []
            if key == "configs/fonts.ltx":
                legacy.append(output.replace(b"; Native macOS menu font", b"; Native engine menu font compatibility"))
            elif key == "shaders/gl/common.h":
                legacy.append(output.replace(b"// Apple GLSL needs defined integer identifiers in #if.",
                    b"// Apple GLSL requires defined integer identifiers in #if expressions.").replace(b"\r\n", b"\n"))
            elif key == "scripts/_g.script":
                legacy.append(output.replace(b"-- Native macOS Lua module search paths.",
                    b"-- Native macOS: LuaJIT needs POSIX module paths."))
            safe = current is None or current in (raw, output, *legacy)
            if previous and current is not None:
                safe = safe or digest(current) == previous["output"]
            # Version metadata travels with the installed addon. A stale
            # runtime copy must never override it, even after manual updates.
            if key == "scripts/gw_zt_version.script" and not safe:
                backup = runtime / ".native-backups" / digest(current) / key
                backup.parent.mkdir(parents=True, exist_ok=True)
                if not backup.exists():
                    backup.write_bytes(current)
                safe = True
            if safe:
                if current != output:
                    dest.parent.mkdir(parents=True, exist_ok=True)
                    dest.write_bytes(output)
                if folder == "fonts":
                    lower_name(dest)
                next_state[key] = {"source": digest(raw), "output": digest(output)}
                incoming = runtime / ".native-updates" / key
                if incoming.exists():
                    incoming.unlink()
            elif previous and previous["source"] == digest(raw):
                next_state[key] = previous
                if (runtime / ".native-updates" / key).exists():
                    conflicts.append(key)
            else:
                # Preserve the player's file and make the incoming update
                # reviewable instead of overwriting local settings.
                incoming = runtime / ".native-updates" / key
                incoming.parent.mkdir(parents=True, exist_ok=True)
                incoming.write_bytes(output)
                conflicts.append(key)
                next_state[key] = previous or {"source": digest(raw), "output": digest(output)}
    for key, previous in state.items():
        if key in next_state:
            continue
        dest = runtime / "gamedata" / key
        kept = runtime / "gamedata" / key.lower()
        if key.lower() in next_state and dest.is_file() and kept.is_file() and dest.samefile(kept):
            continue  # the same file under the key of an earlier version of this script
        if dest.is_file() and digest(dest.read_bytes()) == previous["output"]:
            dest.unlink()
        elif dest.exists():
            conflicts.append(key + " (removed upstream; local edit preserved)")
    tmp = state_path.with_suffix(".tmp")
    tmp.write_text(json.dumps(next_state, sort_keys=True))
    tmp.replace(state_path)
    report = runtime / "resource-update-conflicts.txt"
    report.write_text("\n".join(conflicts) + ("\n" if conflicts else ""))
    if conflicts:
        print(f"Preserved {len(conflicts)} local resource edit(s); see {report}")
    for name in ("user.ltx", "tmp.ltx"):
        profile = runtime / "appdata" / name
        if profile.exists():
            data = profile.read_bytes()
            updated = re.sub(rb"(?m)^renderer\s+renderer_rgl\s*$", b"renderer renderer_r3", data)
            if updated != data:
                profile.write_bytes(updated)

    apply_graphics_profile(game, runtime)


if __name__ == "__main__":
    prepare(Path(sys.argv[1]), Path(sys.argv[2]))

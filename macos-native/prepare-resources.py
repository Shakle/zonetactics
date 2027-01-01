#!/usr/bin/env python3
"""Synchronize Mac-writable resources, preserving local edits across updates."""
import hashlib
from datetime import datetime
import json
import os
from pathlib import Path
import re
import struct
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
    elif key == "shaders/gl/shadow.h":
        # Apple GLSL takes only a constant offset in textureGatherOffset: shift the coordinates by whole texels instead.
        data = re.sub(rb"(?m)^([ \t]*)(float4 v = mask\( lessThanEqual\( tc\.zzzz, )textureGatherOffset\( s_dmap, tc\.xy, int2\( col, row \) \)"
                      rb"( \), float4\(1\.0\), float4\(0\.0\)\);[ \t]*)(\r?\n)",
                      rb"\1// Parallels GL: dynamic gather offsets fail to compile; shift by whole texels.\4"
                      rb"\1float2 gather_tc = tc.xy + float2( col, row ) / float2( textureSize( s_dmap, 0 ) );\4"
                      rb"\1\2textureGather( s_dmap, gather_tc )\3\4", data)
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


# OpenGL on macOS does not take compressed 3D textures.
# The only accepted input is the file of the game, the only accepted output is the file that was played with on a Mac.
VOLUME_TEXTURES = {
    "textures/water/water_sbumpvolume.dds": (
        "97aa08817b473e22c22bf6a7eeb27172b96261b6599905c20cf15b141a0cd72d",
        "22e2963c307feb7b5f552a58a53f8224f17eacb86a808b9fb0bf5b16924112e4"),
}


def c565(v):
    r, g, b = v >> 11, v >> 5 & 63, v & 31
    return b << 3 | b >> 2, g << 2 | g >> 4, r << 3 | r >> 2


def unpack_dxt5(data, w, h, d):
    """All layers of a DXT5 volume without mips as BGRA."""
    out = bytearray(w * h * d * 4)
    pos = 0
    for z in range(d):
        for by in range(0, h, 4):
            for bx in range(0, w, 4):
                a0, a1 = data[pos], data[pos + 1]
                abits = int.from_bytes(data[pos + 2:pos + 8], "little")
                v0, v1, cbits = struct.unpack_from("<HHI", data, pos + 8)
                pos += 16
                if a0 > a1:
                    alpha = [a0, a1] + [((7 - i) * a0 + i * a1) // 7 for i in range(1, 7)]
                else:
                    alpha = [a0, a1] + [((5 - i) * a0 + i * a1) // 5 for i in range(1, 5)] + [0, 255]
                p, q = c565(v0), c565(v1)
                colors = (p, q, tuple((2 * x + y) // 3 for x, y in zip(p, q)),
                          tuple((x + 2 * y) // 3 for x, y in zip(p, q)))
                for i in range(16):
                    o = ((z * h + by + (i >> 2)) * w + bx + (i & 3)) * 4
                    out[o:o + 3] = bytes(colors[cbits >> 2 * i & 3])
                    out[o + 3] = alpha[abits >> 3 * i & 7]
    return bytes(out)


def unpack_volume(raw):
    """A DXT5 volume .dds as an uncompressed one, None for anything else."""
    if len(raw) < 128 or raw[:4] != b"DDS " or raw[84:88] != b"DXT5":
        return None
    h, w = struct.unpack_from("<II", raw, 12)
    d, mips = struct.unpack_from("<II", raw, 24)
    if mips > 1 or len(raw) != 128 + w * h * d:
        return None
    head = bytearray(raw[:128])
    struct.pack_into("<I", head, 20, w * 4)
    struct.pack_into("<IIIIIIII", head, 76, 32, 0x41, 0, 32, 0xff0000, 0xff00, 0xff, 0xff000000)
    return bytes(head) + unpack_dxt5(raw[128:], w, h, d)


def unpack_volume_textures(game, runtime, table=VOLUME_TEXTURES):
    """In the game folder, as in the copy that was played with. The original goes to the runtime first."""
    for key, (source, result) in table.items():
        path = game / "gamedata" / key
        if not path.is_file():
            continue
        try:
            raw = path.read_bytes()
            if digest(raw) != source:
                continue  # done already, or another version of the texture: left alone
            output = unpack_volume(raw)
            if output is None or digest(output) != result:
                print(f"Left as it is: {key}")
                continue
            backup = runtime / ".native-backups" / source / key
            backup.parent.mkdir(parents=True, exist_ok=True)
            if not backup.exists():
                backup.write_bytes(raw)
            temp = path.with_name(path.name + ".tmp")
            temp.write_bytes(output)
            os.replace(temp, path)
            print(f"Unpacked for macOS: {key} (original: {backup})")
        except OSError as error:
            print(f"Left as it is: {key}: {error}")  # a read-only game folder must not stop the start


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

    unpack_volume_textures(game, runtime)
    apply_graphics_profile(game, runtime)


if __name__ == "__main__":
    prepare(Path(sys.argv[1]), Path(sys.argv[2]))

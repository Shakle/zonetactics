#!/usr/bin/env python3
"""Check a faction armament file against the game's system.ltx tree.

Every weapon and addon must exist, the weapon's first ammo must exist, and every
scope must fit a free addon slot the way CWeapon::DeterminateParentSlotForAddon
picks it for NPCs (slot_type match, optional slot_N_addons list, slots of the
weapon's default addons such as the Groza upper receiver).

Usage: check_armament_sections.py <gamedata/configs> <armament.ltx>
"""
import glob
import os
import re
import sys

NAMED_SLOTS = ["bh", "mag", "dtk", "grip", "sight", "tac_grip", "cover", "cev_up", "cev_down"]


class Ini:
    def __init__(self, path):
        self.secs, self.parents, self.seen = {}, {}, set()
        self.load(path)

    def load(self, path):
        path = os.path.normpath(path)
        if path in self.seen or not os.path.exists(path):
            return
        self.seen.add(path)
        cur = None
        for raw in open(path, "rb").read().decode("cp1251", "replace").splitlines():
            line = raw.strip()
            if line.startswith("#include"):
                m = re.search(r'"([^"]+)"', line)
                if m:
                    pattern = os.path.join(os.path.dirname(path), m.group(1).replace("\\", "/"))
                    for inc in sorted(glob.glob(pattern)):
                        self.load(inc)
                continue
            line = line.split(";")[0].strip()
            if not line:
                continue
            m = re.match(r"^!?\[([^\]]+)\]\s*(?::\s*(.*))?$", line)
            if m:
                cur = m.group(1).strip()
                self.secs.setdefault(cur, {})
                if m.group(2):
                    self.parents[cur] = [p.strip() for p in m.group(2).split(",") if p.strip()]
            elif cur is not None:
                key, _, value = line.partition("=")
                self.secs[cur][key.strip()] = value.strip()

    def get(self, sec, key, depth=0):
        if sec not in self.secs or depth > 30:
            return None
        if key in self.secs[sec]:
            return self.secs[sec][key]
        for parent in reversed(self.parents.get(sec, [])):
            value = self.get(parent, key, depth + 1)
            if value is not None:
                return value
        return None


def slot_lines(ini, weapon):
    sect = weapon
    if ini.get(weapon, "addon_slot_1_offset") is None and ini.get(weapon, "parent_section"):
        parent = ini.get(weapon, "parent_section")
        if ini.get(parent, "addon_slot_1_offset") is not None:
            sect = parent
    names, i = [], 1
    while ini.get(sect, "addon_slot_%d_offset" % i) is not None:
        names.append("slot_%d" % i)
        i += 1
    names += ["slot_" + n for n in NAMED_SLOTS if ini.get(sect, "addon_slot_%s_offset" % n) is not None]
    slots = []
    for name in names:
        fields = [f.strip() for f in (ini.get(sect, "addon_%s_offset" % name) or "").split(",")]
        if len(fields) < 7:
            continue
        allowed = ini.get(weapon, name + "_addons") or ini.get(sect, name + "_addons") or ""
        slots.append({"name": name, "type": int(fields[0]), "allowed": [a.strip() for a in allowed.split(",") if a.strip()],
                      "default": ini.get(weapon, name)})
    return slots


def scope_fits(ini, weapon, scope):
    if (ini.get(weapon, "use_attachment_system") or "").lower() not in ("true", "on", "1", "yes"):
        return False
    scope_type = int((ini.get(scope, "slot_type") or "-1").split()[0])
    for slot in slot_lines(ini, weapon):
        if slot["default"]:
            # a default addon occupies the slot and offers its own slot type
            provided = ini.get(slot["default"], "provided_slot_type")
            if provided is not None and int(provided.split()[0]) == scope_type:
                return True
            continue
        if slot["type"] == scope_type and (not slot["allowed"] or scope in slot["allowed"]):
            return True
    return False


def main():
    configs, armament = sys.argv[1], sys.argv[2]
    ini = Ini(os.path.join(configs, "system.ltx"))
    problems, checked = [], set()
    for line in open(armament, "rb").read().decode("cp1251", "replace").splitlines():
        key, _, value = line.split(";")[0].partition("=")
        if not key.strip().startswith(("random", "one_of")):
            continue
        for combo in re.split(r"[,\s]+", value.strip())[::2]:
            if combo in checked:
                continue
            checked.add(combo)
            weapon, *addons = combo.split("|")
            if weapon not in ini.secs:
                problems.append("%s: no weapon section" % combo)
                continue
            ammo = (ini.get(weapon, "ammo_class") or "").split(",")[0].strip()
            if ammo not in ini.secs:
                problems.append("%s: first ammo '%s' does not exist" % (combo, ammo))
            for addon in addons:
                if addon not in ini.secs:
                    problems.append("%s: no addon section %s" % (combo, addon))
                elif ini.get(addon, "slot_type") is not None and not scope_fits(ini, weapon, addon):
                    problems.append("%s: %s does not fit any free slot" % (combo, addon))
    for p in problems:
        print("FAIL " + p)
    print("%d weapon entries checked, %d problems" % (len(checked), len(problems)))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()

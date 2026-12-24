# Scan for == / ~= that may compare engine objects

luabind in this engine has no operators on vector, game_object, server objects and other engine classes:
`==`, `~=`, `..`, `<`, `tostring()`, arithmetic on two *different* objects raise "No such operator defined",
a FATAL inside a stalker action (crash 2026-11-06, gw_smart_cover `spot ~= p`). Use `rawequal` or compare ids.

    cd gamedata/scripts
    luajit ../../macos-native/tests/tools/bc_ops_by_line.lua gw_squad_combat.script ISEQV ISNEV \
      | luajit ../../macos-native/tests/tools/filter_userdata_compare.lua

The first lists every variable-to-variable comparison by line (LuaJIT bytecode), the second drops operands that are
obviously ids, names, numbers or strings. Review what is left by hand. `CAT` instead of `ISEQV ISNEV` lists `..`.
The sim_dynamics fixture traps the same comparisons at run time (`engine_eq_trap`), only for calls from .script code.

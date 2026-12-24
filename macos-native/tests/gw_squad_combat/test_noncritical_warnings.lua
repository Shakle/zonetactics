-- Regression tests for non-critical log warnings fixed in Round 5:
--   1. sr_crow_spawner off-mesh patrol vertex/game_vertex fallback
--   2. Non-CEntity :alive() safety in xr_combat_ignore, gw_combat_wounds,
--      gw_zombied, xr_combat_zombied, and gw_squad_combat.wall_blocks_threat

local passed = 0
local function case(name, fn)
  fn()
  passed = passed + 1
  print("PASS " .. name)
end

local function load_into_env(path, env)
  local f, err = loadfile(path)
  assert(f, err)
  setfenv(f, env)
  f()
  return env
end

-- ============================================================================
-- 1. sr_crow_spawner off-mesh patrol fallback
-- ============================================================================
case("W1_sr_crow_spawner_offmesh_patrol_fallback", function()
  local created = {}
  local calls_gvid_on_bad = 0
  local now = 100000
  local function vec(x, y, z)
    return {
      x = x, y = y, z = z,
      distance_to_sqr = function(a, b)
        local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
        return dx * dx + dy * dy + dz * dz
      end,
    }
  end
  local patrols = {
    mil_crow_spawn_2 = {
      pt = vec(147.42, 6.33, 100.61),
      lvid = 4294967295,
      gvid = 10320,
      forbid_gvid = true,
    },
    mil_crow_spawn_1 = {
      pt = vec(250.0, 0.0, 250.0),
      lvid = 55555,
      gvid = 2170,
      forbid_gvid = false,
    },
  }
  local env = setmetatable({
    time_global = function() return now end,
    level = {valid_vertex = function(lv) return lv ~= nil and lv > 0 and lv < 400000 end},
    game_graph = function()
      return {valid_vertex_id = function(_, gv) return gv ~= nil and gv >= 0 and gv < 5993 end}
    end,
    db = {
      actor = {
        position = function() return vec(0, 0, 0) end,
        level_vertex_id = function() return 22222 end,
        game_vertex_id = function() return 2150 end,
      },
    },
    alife = function()
      return {
        create = function(_, sec, pos, lv, gv)
          created[#created + 1] = {sec = sec, pos = pos, lvid = lv, gvid = gv}
        end,
      }
    end,
    patrol = function(name)
      local p = patrols[name]
      return {
        point = function() return p.pt end,
        level_vertex_id = function() return p.lvid end,
        game_vertex_id = function()
          if p.forbid_gvid then
            calls_gvid_on_bad = calls_gvid_on_bad + 1
            error("game_vertex_id(0) must not be called for off-mesh point")
          end
          return p.gvid
        end,
      }
    end,
    xr_logic = {subscribe_action_for_events = function() end},
  }, {__index = _G})

  -- Minimal X-Ray `class "name"` global helper
  env.class = function(cname)
    local cls = {}
    cls.__index = cls
    setmetatable(cls, {
      __call = function(_, ...)
        local self = setmetatable({}, cls)
        if cls.__init then cls.__init(self, ...) end
        return self
      end,
    })
    env[cname] = cls
  end

  load_into_env("gamedata/scripts/sr_crow_spawner.script", env)
  local obj = {
    level_vertex_id = function() return 11111 end,
    game_vertex_id = function() return 2160 end,
  }
  local ck = env.crowkiller(obj, {path_table = {"mil_crow_spawn_2"}})
  local spawned = ck:check_for_spawn_new_crow()
  assert(spawned == true and #created == 1, "off-mesh crow spawn must succeed via fallback")
  assert(calls_gvid_on_bad == 0, "must not call ptr:game_vertex_id(0) on off-mesh lvid")
  assert(created[1].lvid == 11111 and created[1].gvid == 2160,
    "off-mesh fallback should pick valid restrictor vertex IDs")

  -- Valid patrol point keeps its own lvid/gvid
  local ck2 = env.crowkiller(obj, {path_table = {"mil_crow_spawn_1"}})
  assert(ck2:check_for_spawn_new_crow() == true and #created == 2)
  assert(created[2].lvid == 55555 and created[2].gvid == 2170,
    "on-mesh crow spawn must keep patrol lvid/gvid")

  -- When both patrol AND restrictor are off-mesh, falls back to db.actor valid vertices
  local off_obj = {
    level_vertex_id = function() return 4294967295 end,
    game_vertex_id = function() return 10320 end,
  }
  local ck3 = env.crowkiller(off_obj, {path_table = {"mil_crow_spawn_2"}})
  assert(ck3:check_for_spawn_new_crow() == true and #created == 3)
  assert(created[3].lvid == 22222 and created[3].gvid == 2150,
    "must fall back to db.actor valid vertices when restrictor is also off-mesh")
end)

-- ============================================================================
-- 2. Non-CEntity :alive() safety across combat / wounds / zombied scripts
-- ============================================================================
local function make_non_entity(id)
  return {
    id = function() return id end,
    name = function() return "barrel_" .. tostring(id) end,
    clsid = function() return 999 end,
    character_community = function() return "trader" end,
    position = function() return {x = 1, y = 0, z = 1, distance_to_sqr = function() return 10 end} end,
    alive = function() error("CSciptEntity : cannot access class member Alive!") end,
  }
end

local function make_stalker(id, comm)
  return {
    id = function() return id end,
    name = function() return "stk_" .. tostring(id) end,
    clsid = function() return 101 end,
    character_community = function() return comm or "csky" end,
    position = function() return {x = 0, y = 0, z = 0, distance_to_sqr = function() return 10 end} end,
    alive = function() return true end,
    see = function() return false end,
    relation = function() return 2 end,
    best_enemy = function() return nil end,
    health = 1.0,
    active_item = function() return nil end,
  }
end

local common_clsid = {script_stalker = 101, script_actor = 102, bloodsucker_s = 201, helicopter = 301}
local function is_stalker_fn(o) return o and (o:clsid() == 101 or o:clsid() == 102) end
local function is_monster_fn(o) return o and o:clsid() == 201 end

case("W2_xr_combat_ignore_non_entity_alive_guard", function()
  local env = setmetatable({
    clsid = common_clsid,
    IsStalker = is_stalker_fn,
    IsMonster = is_monster_fn,
    device = function() return {precache_frame = 0} end,
    get_object_squad = function() return nil end,
    ini_file_ex = function() return nil end,
    RegisterScriptCallback = function() end,
    utils = {load_var = function(_, _, d) return d end},
    db = {storage = {[1] = {}, [2] = {overrides = {combat_ignore = {condlist = {}}}}}},
    xr_logic = {pick_section_from_condlist = function() return "false" end},
  }, {__index = _G})
  env.class = function(n) env[n] = {}; env[n].__index = env[n] end

  load_into_env("gamedata/scripts/xr_combat_ignore.script", env)
  local npc = make_stalker(2, "csky")
  local barrel = make_non_entity(777)

  assert(env.is_enemy(npc, barrel) == false, "non-entity enemy must return false without :alive()")
  assert(env.is_enemy(barrel, npc) == false, "non-entity obj must return false without :alive()")
  assert(env.ignore_enemy_by_overrides(npc, barrel) == false, "override check on non-entity enemy must not error")
  assert(env.ignore_enemy_by_overrides(barrel, npc) == false, "override check on non-entity obj must not error")
  env.action_process_enemy.hit_callback({}, npc, 0.5, nil, barrel, 1)

  -- Helicopter IS a CEntity, so is_alive_entity allows helicopter:alive()
  local heli_alive_called = 0
  local heli = {
    id = function() return 888 end,
    clsid = function() return common_clsid.helicopter end,
    alive = function() heli_alive_called = heli_alive_called + 1; return false end,
  }
  assert(env.is_enemy(npc, heli) == false and heli_alive_called == 1,
    "helicopter CEntity must still check :alive()")
end)

case("W3_gw_combat_wounds_non_entity_who", function()
  local env = setmetatable({
    clsid = common_clsid,
    IsStalker = is_stalker_fn,
    IsMonster = is_monster_fn,
    IsWeapon = function() return false end,
    db = {storage = {[2] = {}}},
    xr_wounded = {is_wounded = function() return false end},
    time_global = function() return 10000 end,
  }, {__index = _G})
  load_into_env("gamedata/scripts/gw_combat_wounds.script", env)
  local npc = make_stalker(2)
  local barrel = make_non_entity(777)
  env.before_hit(npc, 0.4, nil, barrel, 5, 5, 1, {})
end)

case("W4_gw_zombied_and_xr_combat_zombied_non_entity_who", function()
  -- gw_zombied alert_horde / npc_on_death_callback
  local z_cbs = {}
  local z3 = make_stalker(3, "zombied")
  z3.position = function() return {x = 2, y = 0, z = 2, distance_to_sqr = function() return 4 end} end
  z3.make_object_visible_somewhen = function() end
  local z_env = setmetatable({
    clsid = common_clsid,
    IsStalker = is_stalker_fn,
    IsMonster = is_monster_fn,
    RegisterScriptCallback = function(k, fn) z_cbs[k] = fn end,
    time_global = function() return 50000 end,
    db = {storage = {[3] = {object = z3}}, OnlineStalkers = {3}},
    level = {object_by_id = function(id) if id == 3 then return z3 end end},
    game_object = {enemy = 2},
    is_story_object = function() return false end,
    get_object_story_id = function() return nil end,
    alife = function() return {has_enough_ids = function() return true end, level_id = function() return 1 end} end,
    ini_file = function() return nil end,
    vector = function() return {set = function(s) return s end} end,
  }, {__index = _G})
  load_into_env("gamedata/scripts/gw_zombied.script", z_env)
  local victim = make_stalker(10, "zombied")
  local barrel = make_non_entity(777)
  assert(z_env.alert_horde(victim, barrel, false) >= 1, "alert_horde must not call :alive() on non-entity threat")
  z_env.npc_on_death_callback(victim, barrel)

  -- xr_combat_zombied action_zombie_shoot:hit_callback
  local xcz_env = setmetatable({
    clsid = common_clsid,
    IsStalker = is_stalker_fn,
    IsMonster = is_monster_fn,
    game_object = {enemy = 2},
    property_evaluator = {},
    action_base = {},
  }, {__index = _G})
  xcz_env.class = function(n)
    local cls = {}
    cls.__index = cls
    xcz_env[n] = cls
    return function() return cls end
  end
  load_into_env("gamedata/scripts/xr_combat_zombied.script", xcz_env)
  local znpc = make_stalker(4, "zombied")
  local act = setmetatable({object = znpc, st = {cur_act = 1}}, xcz_env.action_zombie_shoot)
  act:hit_callback(znpc, 0.2, nil, barrel, 5)
end)

case("W5_gw_squad_combat_wall_blocks_threat_non_entity_who", function()
  local base_dir = (arg[0] and arg[0]:match("^(.*/)")) or "macos-native/tests/gw_squad_combat/"
  arg = {[0] = arg[0], "gamedata/scripts/gw_squad_combat.script", "gamedata/configs/ai_tweaks/gw_squad_combat.ltx"}
  local orig_getenv = os.getenv
  os.getenv = function(k)
    if k == "SIM_SMART_COVER" then return "1" end
    return orig_getenv(k)
  end
  dofile(base_dir .. "sim_dynamics.lua")
  os.getenv = orig_getenv
  local F = assert(GW_COMBAT_FIXTURE)
  F.reset(); F.Q.reset(); F.M.on_game_start()
  local _, men = F.squad("csky_w", 0, 0, 1, 1)
  local npc = men[1]
  local barrel = make_non_entity(777)
  barrel.pos = F.vec(10, 0)
  barrel.position = function() return F.vec(10, 0) end
  local res = F.M.wall_blocks_threat(npc, barrel, F.vec(10, 0))
  assert(type(res) == "boolean", "wall_blocks_threat with non-entity who must return boolean safely")
end)

print(string.format("ALL %d NON-CRITICAL WARNING TESTS PASSED", passed))

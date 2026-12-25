-- Unit & regression tests for Faction Hegemony & dead-faction respawn fixes (Zone Tactics 1.0.4)
--
-- Usage:
--   luajit macos-native/tests/test_hegemony_104.lua gamedata/scripts

local scripts_dir = arg[1] or "gamedata/scripts"

local passed = 0
local function case(name, fn)
  fn()
  passed = passed + 1
  print("PASS " .. name)
end

local function assert_eq(actual, expected, msg)
  if actual ~= expected then
    error(string.format("%s: expected [%s], got [%s]", msg or "assert_eq", tostring(expected), tostring(actual)), 2)
  end
end

local function load_into_env(path, env)
  local fh = assert(io.open(path, "rb"), "cannot open " .. path)
  local src = fh:read("*all")
  fh:close()
  local fn, err = loadstring(src, "@" .. path)
  assert(fn, err)
  setfenv(fn, env)
  fn()
  return env
end

local function make_ctime(sec)
  local t = { _sec = sec or 0 }
  function t:diffSec(other)
    return self._sec - (other and other._sec or 0)
  end
  return t
end

local function make_common_env(opts)
  opts = opts or {}
  local objects = {}
  local callbacks = {}
  local news_log = {}
  local map_spots = {}
  local now_sec = opts.now_sec or 100000
  local now_tg = opts.now_tg or 100000

  local env
  env = {
    pairs = pairs,
    ipairs = ipairs,
    next = next,
    type = type,
    tostring = tostring,
    tonumber = tonumber,
    pcall = pcall,
    select = select,
    assert = assert,
    error = error,
    math = math,
    string = string,
    table = table,
    os = os,
    print = print,
    printf = function() end,
    log = function() end,
    GetString = function(s) return tostring(s) end,
    strformat = function(fmt, ...)
      local ok, res = pcall(string.format, fmt, ...)
      return ok and res or tostring(fmt)
    end,
    empty_table = function(t)
      for k in pairs(t) do t[k] = nil end
    end,
    includes = function(val, ...)
      for i = 1, select("#", ...) do
        if select(i, ...) == val then return true end
      end
      return false
    end,
    MAX_COUNT_ID_SIZE = 65535,
    ini_file = function()
      return {
        section_for_each = function() end,
        r_line_ex = function() return nil, "", "" end,
        r_string_ex = function() return nil end,
        r_bool_ex = function() return false end,
        r_float_ex = function() return 0 end,
        r_u32_ex = function() return 0 end,
        section_exist = function() return false end,
        line_exist = function() return false end,
        line_count = function() return 0 end
      }
    end,
    class = function(name)
      return function(base)
        local cls = {}
        cls.__index = cls
        local target_env = getfenv(2)
        target_env[name] = cls
        return cls
      end
    end,
    cse_alife_online_offline_group = {},
    cse_alife_smart_zone = {},
    device = function() return { precache_frame = 0 } end,
    alife_object = function(id) return objects[id] end,
    IsSquad = function(o) return type(o) == "table" and o._is_squad == true end,
    IsSmart = function(o) return type(o) == "table" and o._is_smart == true end,
    IsStalker = function(o) return type(o) == "table" and o._is_stalker == true end,
    IsLeaderSquad = function(o) return type(o) == "table" and o._is_leader == true end,
    IsSurvivalMode = function() return opts.survival_mode == true end,
    has_alife_info = function() return false end,
    give_info = function() end,
    is_squad_monster = { monster = true },
    squad_community_by_behaviour = setmetatable({}, {
      __index = function(_, k) return k end
    }),
    time_global = function() return now_tg end,
    alife = function()
      return {
        level_id = function() return opts.actor_level_id or 1 end,
        level_name = function(_, lid) return "lvl_" .. tostring(lid) end,
        has_enough_ids = function() return true end,
        actor = function()
          return {
            m_game_vertex_id = opts.actor_level_id or 1,
            position = { distance_to_sqr = function() return 999999 end }
          }
        end
      }
    end,
    game_graph = function()
      return {
        valid_vertex_id = function(_, v) return v ~= nil end,
        vertex = function(_, v)
          return { level_id = function() return v end }
        end
      }
    end,
    game = {
      time = function() return now_sec end,
      get_game_time = function() return make_ctime(now_sec) end
    },
    level = {
      get_time_hours = function() return 12 end,
      map_has_object_spot = function(id, spot)
        return (map_spots[id] and map_spots[id][spot]) and 1 or 0
      end,
      map_add_object_spot = function(id, spot)
        map_spots[id] = map_spots[id] or {}
        map_spots[id][spot] = true
      end,
      map_set_object_spot = function(id, spot)
        map_spots[id] = map_spots[id] or {}
        map_spots[id][spot] = true
      end,
      map_remove_object_spot = function(id, spot)
        if map_spots[id] then map_spots[id][spot] = nil end
      end,
      map_change_spot_hint = function() end
    },
    RegisterScriptCallback = function(name, fn)
      callbacks[name] = callbacks[name] or {}
      callbacks[name][#callbacks[name] + 1] = fn
    end,
    SendScriptCallback = function(name, ...)
      for _, fn in ipairs(callbacks[name] or {}) do
        fn(...)
      end
    end,
    db = {
      storage = {},
      actor = { id = function() return 0 end },
      actor_binder = {
        actor_name = "Marked_One",
        faction_respawn = { zombied = true, monolith = true, freedom = true, dolg = true },
        leader_events = { zombied = "hegemony" },
        leaders_tbl = {},
        events_without_player = false
      }
    },
    axr_main = {
      config = {
        r_value = function(_, _, key, _, default)
          if key == "leaders_faction_zombied_bahavior" then return "hegemony" end
          return default
        end
      },
      alife = { r_value = function(_, _, _, _, default) return default end }
    },
    utils = {
      actor_base_faction = function() return opts.actor_faction or "monolith" end,
      debug = function() end,
      warn = function() end,
      news = function(...) news_log[#news_log + 1] = { "news", ... } end,
      news_icon = function(...) news_log[#news_log + 1] = { "news_icon", ... } end,
      get_smart_type_name = function() return "base" end,
      resolve_board_squad = function(tbl, id) return tbl[id] end,
      round = function(x) return math.floor(x + 0.5) end
    },
    ui_mm_faction_editor = {
      GetName = function(f) return tostring(f) end,
      GetLeaderName = function(f) return "leader_" .. tostring(f) end
    },
    ui_pda_factions_tab = {
      leaders = {
        zombied = { dead = false },
        monolith = { dead = false }
      }
    },
    game_relations = {
      change_relation_with_save = function() end,
      get_factions_community = function() return -1000 end,
      set_factions_community_num_save = function() end,
      is_factions_enemies = function(a, b) return a ~= b end
    },
    sim_tables = {
      factions = { "monolith", "zombied", "freedom", "dolg", "monster" },
      active_factions = { "monolith", "zombied", "freedom", "dolg" },
      active_levels = { 1 }, -- Only level 1 is active; level 2 is off-level!
      registered_squads = {}
    },
    sim_brain = {
      initialized = true,
      actor_faction = opts.actor_faction or "monolith",
      allowed_respawn = function() return true end
    },
    SIMBOARD = {
      smarts = {},
      squads = {},
      setup_squad_and_group = function(self, se)
        se._setup_called = (se._setup_called or 0) + 1
      end
    },
    sim_levels = {
      level_information = {},
      setup_faction_table = function(lvl, fac)
        local li = env.sim_levels.level_information[lvl]
        li.faction_stats[fac] = {
          base_count = 0, resource_count = 0, territory_count = 0,
          lair_count = 0, camp_count = 0, point_count = 0
        }
        return li.faction_stats[fac]
      end
    },
    sim_factions = {
      faction_information = {
        monolith = { base_count = 1, respawn_defend = 100, respawn_attack = 100, passive_npc = 5, active_npc = 0, total_power = 50, squad_count = 1 },
        zombied = { base_count = 2, respawn_defend = 100, respawn_attack = 100, passive_npc = 10, active_npc = 0, total_power = 100, squad_count = 2 },
        freedom = { base_count = 1, respawn_defend = 100, respawn_attack = 100, passive_npc = 5, active_npc = 0, total_power = 50, squad_count = 1 }
      },
      update_calls = 0,
      update = function()
        env.sim_factions.update_calls = env.sim_factions.update_calls + 1
      end,
      get_rand_live_faction = function() return "freedom" end
    },
    sim_offline_control = {
      squads_by_level = {},
      packed_squads_on_level = {},
      packed_npc_on_level = {},
      ocs_power_table = {},
      rebuild_calls = 0,
      estimate_npc_count = function() return 4 end,
      estimate_squad_power = function(_, _, cnt) return 15 + (cnt or 4) * 2 end,
      adjust_packed_counters = function(lvl, fac, sd, nd)
        local soc = env.sim_offline_control
        soc.packed_squads_on_level[lvl] = soc.packed_squads_on_level[lvl] or {}
        soc.packed_npc_on_level[lvl] = soc.packed_npc_on_level[lvl] or {}
        soc.packed_squads_on_level[lvl][fac] = math.max(0, (soc.packed_squads_on_level[lvl][fac] or 0) + (sd or 0))
        soc.packed_npc_on_level[lvl][fac] = math.max(0, (soc.packed_npc_on_level[lvl][fac] or 0) + (nd or 0))
      end,
      rebuild_packed_counters_from_meta = function(source)
        local soc = env.sim_offline_control
        soc.rebuild_calls = soc.rebuild_calls + 1
        soc.packed_squads_on_level = {}
        soc.packed_npc_on_level = {}
        for sid, meta in pairs(source or {}) do
          local sm = objects[sid]
          if sm and type(meta) == "table" then
            local lid = sm.m_game_vertex_id
            for _, e in ipairs(meta) do
              soc.adjust_packed_counters(lid, e.faction, 1, e.npc_count or 0)
            end
          end
        end
      end
    },
    sim_smart = {
      smart_owners = {},
      hunt_by_actor_time = {},
      hunt_by_actor_infinity = {},
      cleared_timers = {},
      clear_owner_timers = function(sid)
        env.sim_smart.cleared_timers[sid] = (env.sim_smart.cleared_timers[sid] or 0) + 1
      end,
      set_owner = function(sm, owner)
        local prev = sm.owning_faction or "none"
        env.sim_smart.smart_owners[sm.id] = owner
        sm.owning_faction = owner
        if prev ~= owner then env.sim_smart.clear_owner_timers(sm.id) end
      end,
      reset_owner = function(sm)
        local prev = sm.owning_faction or "none"
        env.sim_smart.smart_owners[sm.id] = nil
        sm.owning_faction = "none"
        if prev ~= "none" then env.sim_smart.clear_owner_timers(sm.id) end
      end
    },
    smart_terrain = {
      smart_terrain_squad_count = function(tbl)
        local n = 0
        for _ in pairs(tbl or {}) do n = n + 1 end
        return n
      end,
      se_smart_terrain = {}
    },
    gm_actor_hunter = {
      wantedTable = { zombied = { level = 5 }, monolith = {} },
      spawnInterval = { zombied = 999999 },
      hunters_squads = {},
      unregisterFaction = function() end
    },
    sim_squad = {
      removed = {},
      created = {},
      remove_squad = function(sq)
        env.sim_squad.removed[#env.sim_squad.removed + 1] = sq.id
        sq.__gw_released = true
        local fac = sq:get_squad_community()
        if fac and env.sim_tables.registered_squads[fac] then
          env.sim_tables.registered_squads[fac][sq.id] = nil
        end
        env.SIMBOARD.squads[sq.id] = nil
        objects[sq.id] = nil
      end,
      create_squad = function(smart, faction, _, section)
        -- Intentionally reproduce the vanilla bug: ignores `faction` arg and uses section prefix!
        local sec_fac = (type(section) == "string" and string.match(section, "^(.-)_sim_squad_")) or faction
        local new_id = 5000 + #env.sim_squad.created + 1
        local sq = {
          _is_squad = true,
          id = new_id,
          player_id = sec_fac,
          _section = section,
          registered_in_simultaion = true,
          community_changes = {},
          get_squad_community = function(self) return self.player_id end,
          set_squad_community = function(self, nf)
            self.community_changes[#self.community_changes + 1] = nf
            local old = self.player_id
            self.player_id = nf
            if env.sim_tables.registered_squads[old] then
              env.sim_tables.registered_squads[old][self.id] = nil
            end
            env.sim_tables.registered_squads[nf] = env.sim_tables.registered_squads[nf] or {}
            env.sim_tables.registered_squads[nf][self.id] = {}
          end,
          section_name = function(self) return self._section end,
          npc_count = function() return 3 end,
          squad_members = function() return function() return nil end end,
          remove_npc = function() end
        }
        objects[new_id] = sq
        env.sim_squad.created[#env.sim_squad.created + 1] = sq
        env.sim_tables.registered_squads[sec_fac] = env.sim_tables.registered_squads[sec_fac] or {}
        env.sim_tables.registered_squads[sec_fac][new_id] = {}
        return sq
      end
    },
    _objects = objects,
    _callbacks = callbacks,
    _news_log = news_log,
    _map_spots = map_spots,
    _set_now_tg = function(tg) now_tg = tg end,
    _set_now_sec = function(s) now_sec = s end
  }
  env._G = env

  local function load_mod(mod_name, file_name)
    local menv = setmetatable({}, { __index = env })
    load_into_env(scripts_dir .. "/" .. file_name, menv)
    env[mod_name] = menv
    if type(menv.on_game_start) == "function" then
      menv.on_game_start()
    end
    return menv
  end

  env._load_mod = load_mod
  return env
end

local function make_smart(env, id, name, level_id, owner)
  local sm = {
    _is_smart = true,
    id = id,
    m_game_vertex_id = level_id,
    owning_faction = owner,
    show_calls = 0,
    name = function() return name end,
    show = function(self) self.show_calls = self.show_calls + 1 end
  }
  env._objects[id] = sm
  env.SIMBOARD.smarts[id] = { smrt = sm, squads = {}, meta = {}, population = 0 }
  if owner and owner ~= "none" then
    env.sim_smart.smart_owners[id] = owner
  end
  return sm
end

local function make_squad(env, id, faction, section, is_leader)
  local sq = {
    _is_squad = true,
    _is_leader = is_leader == true,
    id = id,
    player_id = faction,
    _section = section or (faction .. "_sim_squad_novice"),
    community_calls = 0,
    members = {
      {
        id = id + 10000,
        object = {
          id = id + 10000,
          _comm = faction,
          name = function() return "npc_" .. tostring(id) end,
          set_community = function(self, f) self._comm = f end,
          community = function(self) return self._comm end
        }
      }
    },
    name = function(self) return "sq_" .. tostring(self.id) end,
    section_name = function(self) return self._section end,
    get_squad_community = function(self) return self.player_id end,
    set_squad_community = function(self, nf)
      self.community_calls = self.community_calls + 1
      local old = self.player_id
      self.player_id = nf
      if env.sim_tables.registered_squads[old] then
        env.sim_tables.registered_squads[old][self.id] = nil
      end
      env.sim_tables.registered_squads[nf] = env.sim_tables.registered_squads[nf] or {}
      env.sim_tables.registered_squads[nf][self.id] = {}
      for _, m in ipairs(self.members) do
        m.object:set_community(nf)
      end
    end,
    npc_count = function(self) return #self.members end,
    squad_members = function(self)
      local i = 0
      return function()
        i = i + 1
        return self.members[i]
      end
    end,
    commander_id = function(self)
      return self.members[1] and self.members[1].id or 65535
    end
  }
  env._objects[id] = sq
  env._objects[id + 10000] = sq.members[1].object
  return sq
end

-- =========================================================================
-- TEST 1: hegemony converts union of live squads + off-level packed meta
-- =========================================================================
case("hegemony absorbs live union, off-level packed garrisons, smart owners, hunters, and counters", function()
  local env = make_common_env()
  local sgp = env._load_mod("sim_garrison_pack", "sim_garrison_pack.script")
  local ev = env._load_mod("gm_faction_leaders_events_after_dead", "gm_faction_leaders_events_after_dead.script")

  local sm_x16 = make_smart(env, 10, "x16_smart", 1, "zombied")
  local sm_yan = make_smart(env, 20, "yan_factory", 2, "zombied")
  local sm_free = make_smart(env, 30, "free_base", 2, "freedom")

  -- Populate level_stats
  env.sim_levels.level_information[2] = { faction_stats = {} }
  local z_stats = env.sim_levels.setup_faction_table(2, "zombied")
  z_stats.base_count = 1
  z_stats.point_count = 2

  -- Live squad 101 in SIMBOARD.squads AND squads_by_level AND registered_squads (must convert ONCE)
  local sq101 = make_squad(env, 101, "zombied")
  env.SIMBOARD.squads[101] = sq101
  env.sim_offline_control.squads_by_level[1] = { [101] = true }
  env.sim_tables.registered_squads.zombied = { [101] = {} }

  -- Live squad 102 ONLY in SIMBOARD.squads
  local sq102 = make_squad(env, 102, "zombied")
  env.SIMBOARD.squads[102] = sq102

  -- Live squad 103 ONLY in squads_by_level[2] (non-active level)
  local sq103 = make_squad(env, 103, "zombied")
  env.sim_offline_control.squads_by_level[2] = { [103] = true }

  -- Live squad 104 ONLY in registered_squads.zombied
  local sq104 = make_squad(env, 104, "zombied")
  env.sim_tables.registered_squads.zombied[104] = {}

  -- Mark sq101 as hunter
  env.gm_actor_hunter.hunters_squads[101] = 101
  sq101.scripted_target = "actor"
  env.sim_smart.hunt_by_actor_time.zombied = 999999
  env.sim_smart.hunt_by_actor_infinity.zombied = true

  -- Packed garrisons on off-level Yantar smart (owned by zombied) + stray packed zombied on freedom smart
  sgp.insert_meta_entry(sm_yan, { section = "zombied_sim_squad_novice", faction = "zombied", power = 25, npc_count = 5 })
  sgp.insert_meta_entry(sm_yan, { section = "zombied_sim_squad_veteran", faction = "zombied", power = 35, npc_count = 4 })
  sgp.insert_meta_entry(sm_free, { section = "zombied_sim_squad_novice", faction = "zombied", power = 20, npc_count = 3 })
  assert_eq(env.sim_offline_control.packed_squads_on_level[2].zombied, 3, "pre packed zombied squads")
  assert_eq(env.sim_offline_control.packed_npc_on_level[2].zombied, 12, "pre packed zombied npcs")

  local victim = { id = function() return 999 end, name = function() return "z_leader" end, community = function() return "zombied" end }
  local killer = { id = function() return 555 end, name = function() return "m_killer" end, community = function() return "actor_monolith" end }

  ev.hegemony(victim, killer, "zombied")

  -- All 4 live squads converted EXACTLY once to normalized "monolith"
  for _, sq in ipairs({ sq101, sq102, sq103, sq104 }) do
    assert_eq(sq:get_squad_community(), "monolith", "sq community " .. sq.id)
    assert_eq(sq.community_calls, 1, "sq converted once " .. sq.id)
  end

  -- Packed entries converted, counters rebuilt
  for _, e in ipairs(sgp.packed_garrisons[sm_yan.id]) do
    assert_eq(e.faction, "monolith", "yan packed faction")
  end
  assert_eq(sgp.packed_garrisons[sm_free.id][1].faction, "monolith", "stray packed converted")
  assert_eq(env.sim_offline_control.packed_squads_on_level[2].zombied or 0, 0, "post packed zombied squads")
  assert_eq(env.sim_offline_control.packed_squads_on_level[2].monolith, 3, "post packed monolith squads")
  assert_eq(env.sim_offline_control.packed_npc_on_level[2].monolith, 12, "post packed monolith npcs")
  assert(env.sim_offline_control.rebuild_calls >= 1, "rebuild_packed_counters_from_meta called")

  -- Smart owners transferred (and freedom's smart NOT stolen!)
  assert_eq(env.sim_smart.smart_owners[sm_x16.id], "monolith", "x16 owner")
  assert_eq(sm_x16.owning_faction, "monolith", "x16 owning_faction")
  assert_eq(env.sim_smart.smart_owners[sm_yan.id], "monolith", "yan owner")
  assert_eq(sm_yan.owning_faction, "monolith", "yan owning_faction")
  assert(sm_x16.show_calls >= 1 and sm_yan.show_calls >= 1, "smart:show refreshed")
  assert_eq(sm_free.owning_faction, "freedom", "freedom smart untouched")

  -- Hunters & respawn cleared, faction eliminated, stats refreshed
  assert_eq(env.gm_actor_hunter.wantedTable.zombied.level, nil, "hunter wanted cleared")
  assert_eq(env.gm_actor_hunter.spawnInterval.zombied, nil, "hunter interval cleared")
  assert_eq(env.gm_actor_hunter.hunters_squads[101], nil, "hunter squad cleared")
  assert_eq(sq101.scripted_target, nil, "hunter scripted_target cleared")
  assert_eq(env.sim_smart.hunt_by_actor_time.zombied, nil, "hunt_by_actor_time cleared")
  assert_eq(env.sim_smart.hunt_by_actor_infinity.zombied, false, "hunt_by_actor_infinity cleared")
  assert_eq(env.db.actor_binder.faction_respawn.zombied, false, "faction_respawn disabled")
  assert_eq(ev.is_faction_eliminated("zombied"), true, "zombied marked eliminated")
  assert_eq(env.sim_levels.level_information[2].faction_stats.zombied.base_count, 0, "old base_count zeroed")
  assert_eq(env.sim_levels.level_information[2].faction_stats.monolith.base_count, 1, "new base_count moved")
  assert_eq(env.sim_levels.level_information[2].faction_stats.monolith.point_count, 2, "new point_count moved")
  assert(env.sim_factions.update_calls >= 1, "sim_factions.update called")
end)

-- =========================================================================
-- TEST 2: sibling events (disbandment, psydecay, dominoes, helpers)
-- =========================================================================
case("sibling events handle off-level packed garrisons and union of squads", function()
  -- disbandment
  do
    local env = make_common_env()
    local sgp = env._load_mod("sim_garrison_pack", "sim_garrison_pack.script")
    local ev = env._load_mod("gm_faction_leaders_events_after_dead", "gm_faction_leaders_events_after_dead.script")
    local sm = make_smart(env, 21, "d_smart", 2, "dolg")
    local sq = make_squad(env, 201, "dolg")
    env.SIMBOARD.squads[201] = sq
    sgp.insert_meta_entry(sm, { section = "dolg_sim_squad_novice", faction = "dolg", power = 20, npc_count = 4 })
    ev.disbandment(nil, nil, "dolg")
    assert_eq(sq:get_squad_community(), "freedom", "disbandment live squad")
    assert_eq(sgp.packed_garrisons[21][1].faction, "freedom", "disbandment packed entry")
    assert_eq(sm.owning_faction, "freedom", "disbandment smart owner")
    assert_eq(ev.is_faction_eliminated("dolg"), true, "disbandment eliminated")
  end

  -- psydecay
  do
    local env = make_common_env()
    local sgp = env._load_mod("sim_garrison_pack", "sim_garrison_pack.script")
    local ev = env._load_mod("gm_faction_leaders_events_after_dead", "gm_faction_leaders_events_after_dead.script")
    local sm = make_smart(env, 22, "p_smart", 2, "dolg")
    local sq = make_squad(env, 202, "dolg")
    env.sim_tables.registered_squads.dolg = { [202] = {} }
    sgp.insert_meta_entry(sm, { section = "dolg_sim_squad_novice", faction = "dolg", power = 20, npc_count = 4 })
    ev.psydecay(nil, nil, "dolg")
    assert_eq(sq:get_squad_community(), "zombied", "psydecay live squad")
    assert_eq(sgp.packed_garrisons[22][1].faction, "zombied", "psydecay packed entry")
    assert_eq(sm.owning_faction, "zombied", "psydecay smart owner")
    assert_eq(ev.is_faction_eliminated("dolg"), true, "psydecay eliminated")
  end

  -- dominoes
  do
    local env = make_common_env()
    local sgp = env._load_mod("sim_garrison_pack", "sim_garrison_pack.script")
    local ev = env._load_mod("gm_faction_leaders_events_after_dead", "gm_faction_leaders_events_after_dead.script")
    local sm = make_smart(env, 23, "dom_smart", 2, "dolg")
    local sq = make_squad(env, 203, "dolg")
    env.SIMBOARD.squads[203] = sq
    sgp.insert_meta_entry(sm, { section = "dolg_sim_squad_novice", faction = "dolg", power = 20, npc_count = 4 })
    ev.dominoes(nil, nil, "dolg")
    assert_eq(env.sim_squad.removed[1], 203, "dominoes removed live squad")
    assert_eq(#sgp.packed_garrisons[23], 0, "dominoes purged packed entry")
    local lvl2 = env.sim_offline_control.packed_squads_on_level[2]
    assert_eq(lvl2 and lvl2.dolg or 0, 0, "dominoes counters zeroed")
    assert_eq(sm.owning_faction, "none", "dominoes reset smart owner")
    assert_eq(env.sim_smart.smart_owners[23], nil, "dominoes cleared smart_owners")
    assert_eq(ev.is_faction_eliminated("dolg"), true, "dominoes eliminated")
  end

  -- collect_faction_squads used by halve/transfer/pick_random_stalker
  do
    local env = make_common_env()
    local ev = env._load_mod("gm_faction_leaders_events_after_dead", "gm_faction_leaders_events_after_dead.script")
    local sq1 = make_squad(env, 301, "dolg")
    local sq2 = make_squad(env, 302, "dolg")
    env.SIMBOARD.squads[301] = sq1
    env.sim_offline_control.squads_by_level[2] = { [302] = true }
    local found = ev.collect_faction_squads("dolg")
    assert_eq(#found, 2, "collect_faction_squads finds both off-level & board squads")
    assert_eq(found[1].id, 301, "sorted id 1")
    assert_eq(found[2].id, 302, "sorted id 2")
  end
end)

-- =========================================================================
-- TEST 3: pack -> unpack preserves converted faction; refill blocked
-- =========================================================================
case("unpack_level enforces entry.faction over raw section prefix and refill skips eliminated factions", function()
  local env = make_common_env({ actor_level_id = 2, now_tg = 10000 })
  local sgp = env._load_mod("sim_garrison_pack", "sim_garrison_pack.script")
  local ev = env._load_mod("gm_faction_leaders_events_after_dead", "gm_faction_leaders_events_after_dead.script")

  local sm_yan = make_smart(env, 40, "yan_factory", 2, "monolith")
  -- Entry was originally zombied_sim_squad_veteran, converted by hegemony to monolith!
  sgp.insert_meta_entry(sm_yan, { section = "zombied_sim_squad_veteran", faction = "monolith", power = 30, npc_count = 3 })

  local unpacked, remaining = sgp.unpack_level(2)
  assert_eq(unpacked, 1, "unpacked count")
  assert_eq(remaining, 0, "remaining count")
  local spawned = env.sim_squad.created[1]
  assert(spawned, "squad created on unpack")
  assert_eq(spawned:get_squad_community(), "monolith", "unpacked squad kept converted faction")
  assert_eq(spawned.community_changes[1], "monolith", "set_squad_community was called to fix section mismatch")

  -- Test refill_packed_smart blocks eliminated faction
  local sm_dead = make_smart(env, 41, "dead_smart", 3, "dolg")
  sgp.insert_meta_entry(sm_dead, { section = "dolg_sim_squad_novice", faction = "dolg", power = 19, npc_count = 1 })
  ev.eliminated_factions.dolg = true
  sgp.refill_packed_smart(sm_dead) -- primes timer
  env._set_now_tg(80000)
  local added = sgp.refill_packed_smart(sm_dead)
  assert_eq(added, 0, "eliminated faction must not refill packed garrison")
  assert_eq(sgp.packed_garrisons[41][1].npc_count, 1, "npc_count unchanged")
end)

-- =========================================================================
-- TEST 4: sim_squad_scripted:set_squad_community moves registry & spots
-- =========================================================================
case("sim_squad_scripted:set_squad_community updates registered_squads, members, team, and map spots", function()
  local env = make_common_env()
  env.system_ini = function()
    return {
      r_string_ex = function(_, sec, key)
        if sec == "game_relations" and key == "communities" then
          return "actor, 0, bandit, 1, dolg, 2, ecolog, 3, freedom, 4, killer, 5, army, 6, monolith, 7, monster, 8, stalker, 9, zombied, 10, csky, 11, actor_isg , 27"
        end
        return nil
      end
    }
  end
  local team_at_setup = nil
  env.SIMBOARD.setup_squad_and_group = function(_, se)
    se._setup_called = (se._setup_called or 0) + 1
    team_at_setup = se.team
  end
  local ss_env = env._load_mod("sim_squad_scripted", "sim_squad_scripted.script")

  -- Prepare mock squad using the real sim_squad_scripted:set_squad_community
  local client_comm = "zombied"
  local client_squad_arg = nil
  local client_group_arg = nil
  local server_comm = "zombied"
  local spots_removed = {}
  local show_calls = 0
  local order = {}

  env.sim_tables.registered_squads.zombied = { [777] = { target = 42, lastState = false } }
  env.db.storage[7770] = {
    object = {
      squad = function() return 3 end,
      group = function() return 1 end,
      -- Strictly enforce OpenXRay's 3-argument SetCharacterCommunity(LPCSTR, int, int) overload
      set_character_community = function(_, nf, sq_num, gr_num)
        assert(type(nf) == "string", "set_character_community arg1 must be string")
        assert(type(sq_num) == "number", "set_character_community arg2 (squad) must be number")
        assert(type(gr_num) == "number", "set_character_community arg3 (group) must be number")
        client_comm = nf
        client_squad_arg = sq_num
        client_group_arg = gr_num
      end
    }
  }
  local se_member = {
    id = 7770,
    team = 10, -- zombied
    squad = 3,
    group = 1,
    name = function() return "z_member" end,
    set_community = function(_, nf) server_comm = nf end
  }
  local sq = {
    id = 777,
    player_id = "zombied",
    registered_in_simultaion = true,
    simulation_spot = "alife_presentation_squad_enemy",
    name = function() return "sq_777" end,
    squad_members = function()
      local done = false
      return function()
        if done then return nil end
        done = true
        return { id = 7770, object = se_member }
      end
    end,
    hide = function(self)
      order[#order + 1] = "hide:" .. tostring(self.player_id)
      spots_removed[#spots_removed + 1] = self.simulation_spot
      self.simulation_spot = nil
    end,
    show = function(self)
      order[#order + 1] = "show:" .. tostring(self.player_id)
      show_calls = show_calls + 1
      self.simulation_spot = "alife_presentation_squad_friend"
    end
  }

  ss_env.sim_squad_scripted.set_squad_community(sq, "monolith")

  assert_eq(sq.player_id, "monolith", "player_id updated")
  assert_eq(client_comm, "monolith", "client community updated")
  assert_eq(client_squad_arg, 3, "client squad arg passed")
  assert_eq(client_group_arg, 1, "client group arg passed")
  assert_eq(server_comm, "monolith", "server community updated")
  assert_eq(se_member.team, 7, "server member team updated to monolith (7)")
  assert_eq(team_at_setup, 7, "team updated BEFORE SIMBOARD:setup_squad_and_group")
  assert_eq(se_member._setup_called, 1, "SIMBOARD:setup_squad_and_group called")
  assert_eq(env.sim_tables.registered_squads.zombied[777], nil, "removed from old registered_squads")
  assert(env.sim_tables.registered_squads.monolith[777], "added to new registered_squads")
  assert_eq(env.sim_tables.registered_squads.monolith[777].target, 42, "preserved registry metadata")
  assert_eq(spots_removed[1], "alife_presentation_squad_enemy", "old spot removed via hide()")
  assert_eq(show_calls, 1, "show() called to refresh spot")
  assert_eq(order[1], "hide:zombied", "hide called before player_id change")
  assert_eq(order[2], "show:monolith", "show called after player_id change")

  -- Also verify offline member (no client_obj) and spaced community entry (actor_isg , 27)
  env.db.storage[7770] = nil
  ss_env.sim_squad_scripted.set_squad_community(sq, "actor_isg")
  assert_eq(se_member.team, 27, "parsed community with space before comma (actor_isg , 27)")
  assert_eq(team_at_setup, 27, "offline member team updated before setup_squad_and_group")
end)

-- =========================================================================
-- TEST 5: offline packed-garrison leader kill triggers hegemony
-- =========================================================================
case("notify_leader_dead_offline_empty_squad passes killer stub for packed garrison kill", function()
  local env = make_common_env()
  local sgp = env._load_mod("sim_garrison_pack", "sim_garrison_pack.script")
  local ev = env._load_mod("gm_faction_leaders_events_after_dead", "gm_faction_leaders_events_after_dead.script")
  local fl = env._load_mod("gm_faction_leaders", "gm_faction_leaders.script")

  local sm_yan = make_smart(env, 50, "yan_factory", 2, "zombied")
  sgp.insert_meta_entry(sm_yan, { section = "zombied_sim_squad_novice", faction = "zombied", power = 20, npc_count = 4 })
  local dead_leader_sq = make_squad(env, 500, "zombied", "zombied_sim_squad_leader", true)

  -- killer_squad is nil because the killer was a packed monolith garrison!
  fl.notify_leader_dead_offline_empty_squad(dead_leader_sq, nil, "actor_monolith")

  assert_eq(env.ui_pda_factions_tab.leaders.zombied.dead, true, "leader marked dead")
  assert_eq(ev.is_faction_eliminated("zombied"), true, "hegemony ran and eliminated zombied")
  assert_eq(sgp.packed_garrisons[50][1].faction, "monolith", "packed garrison absorbed by monolith")
  assert_eq(sm_yan.owning_faction, "monolith", "smart owner transferred to monolith")
end)

-- =========================================================================
-- TEST 6: respawn / spawn / service / hunter guards for eliminated faction
-- =========================================================================
case("sim_smart, smart_terrain, and gm_actor_hunter block eliminated factions", function()
  local env = make_common_env()
  local ev = env._load_mod("gm_faction_leaders_events_after_dead", "gm_faction_leaders_events_after_dead.script")
  env.gm_faction_leaders_events_after_dead = ev
  ev.eliminated_factions.zombied = true

  -- Force faction_respawn true to prove is_faction_eliminated still blocks it!
  env.db.actor_binder.faction_respawn.zombied = true
  env.sim_factions.faction_information.zombied.base_count = 0

  -- Load sim_smart cleanly with minimal extras
  env.gw_location_pack_data = { uniqueSmarts = {} }
  local ss = env._load_mod("sim_smart", "sim_smart.script")
  env.sim_smart = ss
  local sm = make_smart(env, 60, "test_smart", 1, "zombied")

  -- Prime respawn timer then advance past interval
  ss.try_to_respawn_faction(sm)
  env._set_now_sec(200000)
  ss.try_to_respawn_faction(sm)
  assert_eq(#env.sim_squad.created, 0, "try_to_respawn_faction must not respawn eliminated faction")

  ss.spawn_defense_squad(sm)
  ss.spawn_attack_squad(sm)
  ss.check_npc(sm, 0)
  assert_eq(#env.sim_squad.created, 0, "defense/attack/check_npc must not spawn eliminated faction")

  -- gm_actor_hunter.spawn_squads guard
  local ah = env._load_mod("gm_actor_hunter", "gm_actor_hunter.script")
  ah.wantedTable.zombied = { level = 5 }
  ah.spawn_squads("zombied")
  assert_eq(#env.sim_squad.created, 0, "gm_actor_hunter must not spawn eliminated faction")

  -- smart_terrain:try_respawn guard
  local st_env = env._load_mod("smart_terrain", "smart_terrain.script")
  local smart_obj = {
    id = 61,
    disabled = false,
    is_on_actor_level = false,
    respawn_only_level = false,
    respawn_idle = 10,
    last_respawn_update = nil,
    faction = "zombied",
    default_faction = "zombied",
    respawn_params = {
      z_resp = { faction = "zombied", num = "1", squads = { "zombied_sim_squad_novice" } }
    },
    already_spawned = { z_resp = { num = 0 } },
    name = function() return "st_61" end
  }
  env.xr_logic = { pick_section_from_condlist = function(_, _, v) return v end }
  local board_created = 0
  env.SIMBOARD.create_squad = function() board_created = board_created + 1 end
  st_env.se_smart_terrain.try_respawn(smart_obj)
  assert_eq(board_created, 0, "smart_terrain:try_respawn must not spawn eliminated faction")
end)

-- =========================================================================
-- TEST 7: save/load persistence & old-save compatibility
-- =========================================================================
case("eliminated_factions persists via save_state/load_state and handles old saves", function()
  local env = make_common_env()
  local ev = env._load_mod("gm_faction_leaders_events_after_dead", "gm_faction_leaders_events_after_dead.script")
  ev.eliminated_factions.zombied = true

  local m_data = {}
  env.SendScriptCallback("save_state", m_data)
  assert(m_data.gw_eliminated_factions and m_data.gw_eliminated_factions.zombied == true, "saved flag")

  ev.eliminated_factions = {}
  assert_eq(ev.is_faction_eliminated("zombied"), false, "cleared before load")

  env.SendScriptCallback("load_state", m_data)
  assert_eq(ev.is_faction_eliminated("zombied"), true, "restored after load")

  -- Old-save compat: no gw_eliminated_factions, but leaders[f].dead == true + leader_events[f] == "hegemony"
  env.SendScriptCallback("load_state", {})
  env.ui_pda_factions_tab.leaders.zombied.dead = true
  env.db.actor_binder.leader_events.zombied = "hegemony"
  assert_eq(ev.is_faction_eliminated("zombied"), true, "old save compat detects hegemony-dead faction")

  -- Non-eliminating event (e.g. vendeta) with dead leader is NOT treated as eliminated
  env.ui_pda_factions_tab.leaders.monolith = { dead = true }
  env.db.actor_binder.leader_events.monolith = "vendeta"
  assert_eq(ev.is_faction_eliminated("monolith"), false, "vendeta dead leader is not eliminated")
end)

-- =========================================================================
-- TEST 8: stale/orphaned IDs in registered_squads pruned on elimination
-- =========================================================================
case("absorb_faction and dominoes prune stale/orphaned IDs from registered_squads", function()
  local function count_keys(t)
    local n = 0
    for _ in pairs(t or {}) do n = n + 1 end
    return n
  end

  -- hegemony (via absorb_faction)
  do
    local env = make_common_env()
    local ev = env._load_mod("gm_faction_leaders_events_after_dead", "gm_faction_leaders_events_after_dead.script")
    local sq = make_squad(env, 801, "zombied")
    local non_sq = { _is_squad = false, id = 802 }
    env._objects[802] = non_sq
    env.sim_tables.registered_squads.zombied = {
      [801] = {},
      [802] = {}, -- non-squad object
      [9999] = {} -- nil alife_object (stale/orphaned)
    }
    local victim = { id = function() return 999 end, name = function() return "z_leader" end, community = function() return "zombied" end }
    local killer = { id = function() return 555 end, name = function() return "m_killer" end, community = function() return "monolith" end }
    ev.hegemony(victim, killer, "zombied")
    assert_eq(count_keys(env.sim_tables.registered_squads.zombied), 0, "hegemony pruned all stale zombied registry IDs")
    assert_eq(sq:get_squad_community(), "monolith", "live squad converted")
    assert(env.sim_tables.registered_squads.monolith[801], "live squad moved to monolith")
  end

  -- disbandment
  do
    local env = make_common_env()
    local ev = env._load_mod("gm_faction_leaders_events_after_dead", "gm_faction_leaders_events_after_dead.script")
    env.sim_tables.registered_squads.dolg = { [9998] = {} }
    ev.disbandment(nil, nil, "dolg")
    assert_eq(count_keys(env.sim_tables.registered_squads.dolg), 0, "disbandment pruned stale dolg registry ID")
  end

  -- psydecay
  do
    local env = make_common_env()
    local ev = env._load_mod("gm_faction_leaders_events_after_dead", "gm_faction_leaders_events_after_dead.script")
    env.sim_tables.registered_squads.dolg = { [9997] = {} }
    ev.psydecay(nil, nil, "dolg")
    assert_eq(count_keys(env.sim_tables.registered_squads.dolg), 0, "psydecay pruned stale dolg registry ID")
  end

  -- dominoes
  do
    local env = make_common_env()
    local ev = env._load_mod("gm_faction_leaders_events_after_dead", "gm_faction_leaders_events_after_dead.script")
    local sq = make_squad(env, 803, "dolg")
    env.sim_tables.registered_squads.dolg = {
      [803] = {},
      [9996] = {}
    }
    env.SIMBOARD.squads[803] = sq
    ev.dominoes(nil, nil, "dolg")
    assert_eq(count_keys(env.sim_tables.registered_squads.dolg), 0, "dominoes pruned live + stale dolg registry IDs")
  end
end)

print("ALL " .. tostring(passed) .. " HEGEMONY 1.0.4 TESTS PASSED")

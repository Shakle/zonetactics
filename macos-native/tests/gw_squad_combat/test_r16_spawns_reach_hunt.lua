-- Regression tests for Round 16 simulation spawns, Zaton routing, and squad_hunt fixes:
--   1. sim_smart.script: actor proximity spawn guards:
--      - actor_too_close_for_spawn returns false when actor position is unavailable
--      - get_reinforcement_origin skips own bases <=175m from actor (and never redirects onto player's base)
--      - spawn_defense_squad defers cleanly when <=120m from actor without setting defense_timers
--      - spawn_attack_squad uses another safe base >120m if available, else defers without consuming
--        attack_timers / attack_next_update / prioritySmartsTable; hunt_by_actor fallback respects 120m guard
--   2. sim_smart.script: cap concurrent priority attack waves:
--      - note_sent stores faction; pending_arrivals(target, arena_level, faction) filters when faction given
--      - popMaxPriority caps inbound enemy/neutral waves at smart_spawn_limit and rejects full own points
--      - sequential same-tick attack timers see in-flight waves immediately via note_sent
--   3. xr_reach_task.script: level_path-first routing (<=220m) extended to zaton (l10_radar stays game_path-first)
--   4. gw_squad_hunt.script:
--      - close-XZ vertical split guard (|dy| > 6.5 and (|sy-py| > 5.5 or |oy-py| > 5.5)) prevents zat_cave loop
--        while preserving +5.4m 2nd-floor assault within 28m
--      - progressive "no contact" cooldown backoff (1x, 3x, 6x RETRY_MS) and reset on other reasons
--      - surge finish call literal preserved
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_r16_spawns_reach_hunt.lua

local passed = 0
local function case(name, fn)
  fn()
  passed = passed + 1
  print("PASS " .. name)
end

local function make_vec(x, y, z)
  local v = { x = x or 0, y = y or 0, z = z or 0 }
  function v:set(nx, ny, nz) self.x, self.y, self.z = nx, ny, nz; return self end
  function v:distance_to_sqr(o)
    local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z
    return dx * dx + dy * dy + dz * dz
  end
  function v:distance_to(o) return math.sqrt(self:distance_to_sqr(o)) end
  return v
end

local function load_into_env(path, env)
  local f, err = loadfile(path)
  assert(f, err)
  setfenv(f, env)
  f()
  return env
end

local function find_upvalue(fn, name)
  if type(fn) ~= "function" then return nil end
  for i = 1, 100 do
    local n, v = debug.getupvalue(fn, i)
    if not n then break end
    if n == name then return v end
  end
  return nil
end

-- ============================================================================
-- 1 & 2. sim_smart actor proximity guards & concurrent priority wave cap
-- ============================================================================
local function make_sim_smart_env(opts)
  opts = opts or {}
  local now = 1000
  local objects, board, created, logs = {}, {}, {}, {}
  local levels = {}
  local actor_pos = opts.actor_pos
  local db_actor_pos = opts.db_actor_pos
  local actor_vertex = opts.actor_vertex or 999
  local actor_available = opts.actor_available ~= false
  local arena = opts.arena == true
  local priorities = opts.priorities == true
  local fi = {
    respawn_defend = 150,
    respawn_attack = 60,
    faction_passive_npc_limit = 22,
    passive_npc = 40,
  }
  local serial = 500
  local env
  env = {
    GetString = function(s) return s end,
    strformat = string.format,
    MAX_COUNT_ID_SIZE = 65535,
    printf = function(fmt, ...)
      local a = { ... }
      logs[#logs + 1] = fmt:gsub("%%s", function() return tostring(table.remove(a, 1)) end)
    end,
    vector = function() return make_vec(0, 0, 0) end,
    ui_mm_faction_editor = { GetName = function(s) return s end },
    gw_location_pack_data = { uniqueSmarts = {} },
    smart_terrain = { se_smart_terrain = {} },
    gw_squad_reports = {
      gather = function() end,
      attack = function() end,
      order = function() end,
      captured = function() return false end,
      status = function() return nil end,
    },
    gw_squad_roster = {
      count = function(s) return s:npc_count() end,
      departing = function(s, p)
        local t = s.assigned_target_id
        return type(t) == "number" and t >= 0 and t < 65535 and t ~= p.id
      end,
    },
    sim_offline_control = {
      ocs_power_table = {},
      estimate_npc_count = function() return 4 end,
      estimate_squad_power = function() return 10 end,
    },
    sim_offline_to_online = { switch_control_news = function() end },
    SIMBOARD = { smarts = board },
    sim_levels = { level_information = { [1] = { smarts = {} }, [2] = { smarts = {} } } },
    sim_tables = { level_offsets = {} },
    game_graph = function()
      return {
        valid_vertex_id = function(_, id) return type(id) == "number" and id > 0 end,
        vertex = function(_, id) return { level_id = function() return levels[id] or 1 end } end,
      }
    end,
    game_relations = {
      is_factions_enemies = function(a, b) return a ~= b end,
      get_factions_community = function(a, b) return a == b and 5000 or -5000 end,
    },
    time_global = function() return now * 1000 end,
    game = {
      get_game_time = function()
        local t = now
        return { diffSec = function(_, o) return t - o.t end, t = t }
      end,
      time = function() return 0 end,
    },
    level = {
      get_time_hours = function() return 12 end,
      get_game_difficulty = function() return 1 end,
    },
    db = opts.use_empty_db and {} or {
      actor = opts.db_actor_nil and nil or {
        position = function() return db_actor_pos end,
      },
    },
    alife = function()
      return {
        actor = function()
          if not actor_available then return nil end
          return {
            m_game_vertex_id = actor_vertex,
            position = actor_pos,
            community = function() return "csky" end,
          }
        end,
        level_id = function() return 1 end,
        has_enough_ids = function() return true end,
      }
    end,
    alife_object = function(id) return objects[id] end,
    axr_main = {
      config = {
        r_value = function(_, _, key, _, default)
          if key == "enable_arena_mode" then return arena end
          if key == "enable_priorities" then return priorities end
          return default
        end,
      },
    },
    IsSmart = function(o) return type(o) == "table" and o.is_smart == true end,
    IsSquad = function(s) return type(s) == "table" and s.valid == true end,
    IsUniqSquad = function(s) return s.unique == true end,
    utils = {
      get_smart_type_name = function(s) return s.kind end,
      resolve_board_squad = function(t, id) return t[id] end,
      debug = function() end,
      debug_stack = function() end,
      get_random_item_table = function(t)
        for k in pairs(t) do return k end
      end,
    },
    sim_brain = {
      actor_faction = "csky",
      sort_priority_table = function(t)
        table.sort(t, function(a, b) return a[1] < b[1] end)
        return t
      end,
    },
    sim_factions = { faction_information = { csky = fi, stalker = fi, dolg = fi } },
    gm_actor_hunter = { addToHunters = function(sq) sq.hunter_added = true end },
  }

  local function mk_squad(smart, n, faction, sq_opts)
    serial = serial + 1
    sq_opts = sq_opts or {}
    local s = {
      id = serial,
      valid = true,
      n = n,
      faction = faction or "csky",
      current_action = sq_opts.action or 1,
      assigned_target_id = sq_opts.target_id,
      registered_in_simultaion = true,
      unique = sq_opts.unique,
      position = smart.position,
      m_game_vertex_id = sq_opts.gvid or smart.m_game_vertex_id,
    }
    function s:get_squad_community() return self.faction end
    function s:npc_count() return self.n end
    function s:get_script_target() return nil end
    board[smart.id].squads[s.id] = s
    objects[s.id] = s
    return s
  end

  env.sim_squad = {
    get_spawn_section_name = function(f) return f .. "_sim_squad_advanced" end,
    create_squad = function(smart, faction, target)
      local s = mk_squad(smart, 4, faction, { action = target and 0 or 1, target_id = target and target.id or nil })
      created[#created + 1] = { from = smart.id, target = target and target.id or nil, squad = s }
      return s
    end,
  }

  setmetatable(env, { __index = _G })
  load_into_env("gamedata/scripts/sim_smart.script", env)

  local function mk_point(id, kind, x, owner, lvl)
    lvl = lvl or 1
    if lvl ~= 1 then levels[id] = lvl end
    local p = {
      id = id,
      is_smart = true,
      kind = kind,
      owning_faction = owner or "csky",
      position = make_vec(x, 0, 0),
      m_game_vertex_id = id,
      max_population = kind == "base" and 15 or 10,
      props = {
        base = kind == "base" and 1 or 0,
        camp = kind == "camp" and 1 or 0,
        lair = 0,
        resource = 0,
        territory = kind == "territory" and 1 or 0,
      },
      target_smarts = {},
    }
    function p:name() return "smart_" .. self.id end
    objects[id] = p
    board[id] = { squads = {} }
    local list = env.sim_levels.level_information[lvl].smarts
    list[#list + 1] = id
    return p
  end

  return {
    env = env,
    objects = objects,
    board = board,
    created = created,
    logs = logs,
    levels = levels,
    mk_point = mk_point,
    mk_squad = mk_squad,
    advance = function(sec) now = now + sec end,
    set_actor_pos = function(p) actor_pos = p end,
    set_db_actor_pos = function(p) db_actor_pos = p end,
    set_actor_level = function(lvl) levels[actor_vertex] = lvl end,
  }
end

case("R16_1a_actor_too_close_for_spawn_handles_missing_and_fallback_positions", function()
  local fx = make_sim_smart_env({ use_empty_db = true, actor_pos = nil })
  local base = fx.mk_point(1, "base", 10)
  assert(fx.env.actor_too_close_for_spawn(base, 120 ^ 2) == false,
    "missing actor position (empty db & nil actor_se.position) must return false")

  -- Fallback to actor_se.position when db.actor is absent
  local fx2 = make_sim_smart_env({ db_actor_nil = true, actor_pos = make_vec(50, 0, 0) })
  local b2 = fx2.mk_point(1, "base", 0)
  assert(fx2.env.actor_too_close_for_spawn(b2, 120 ^ 2) == true,
    "fallback actor_se.position at 50m must trigger <=120m")
  fx2.set_actor_pos(make_vec(200, 0, 0))
  assert(fx2.env.actor_too_close_for_spawn(b2, 120 ^ 2) == false,
    "actor_se.position at 200m must return false for 120m")

  -- Prefers db.actor:position() over actor_se.position, and respects actor level
  local fx3 = make_sim_smart_env({ db_actor_pos = make_vec(10, 0, 0), actor_pos = make_vec(500, 0, 0) })
  local b3 = fx3.mk_point(1, "base", 0)
  assert(fx3.env.actor_too_close_for_spawn(b3, 120 ^ 2) == true,
    "db.actor:position() must take precedence over distant actor_se.position")
  fx3.set_actor_level(2)
  assert(fx3.env.actor_too_close_for_spawn(b3, 120 ^ 2) == false,
    "actor on different level must return false")
end)

case("R16_1b_get_reinforcement_origin_avoids_175m_player_base", function()
  local fx = make_sim_smart_env({ db_actor_pos = make_vec(1000, 0, 0) })
  local far_timer = fx.mk_point(1, "base", 0)
  local player_base = fx.mk_point(2, "base", 950) -- 50m from actor (<= 175m), closest to target
  local target = fx.mk_point(3, "territory", 1100)

  -- Even though player_base is closest to target, it is within 175m of actor -> must use far_timer
  local origin = fx.env.get_reinforcement_origin(far_timer, target)
  assert(origin.id == far_timer.id,
    "distant timer base must not redirect reinforcement onto a base within 175m of actor")

  -- If another safe own same-level base (>175m from actor) is closer to target than far_timer, pick it
  local mid_safe = fx.mk_point(4, "base", 500) -- 500m from actor (>175m), closer to 1100 than 0
  local origin2 = fx.env.get_reinforcement_origin(far_timer, target)
  assert(origin2.id == mid_safe.id,
    "must pick nearest safe own same-level base >175m from actor")

  -- If player is in the ONLY own base, fall back to smart
  local fx_only = make_sim_smart_env({ db_actor_pos = make_vec(10, 0, 0) })
  local only_base = fx_only.mk_point(10, "base", 0)
  local tgt_only = fx_only.mk_point(11, "territory", 50)
  assert(fx_only.env.get_reinforcement_origin(only_base, tgt_only).id == only_base.id,
    "falls back to smart when no safe base exists")
end)

case("R16_1c_spawn_defense_squad_spawns_immediately_within_70m", function()
  local fx = make_sim_smart_env({ db_actor_pos = make_vec(50, 0, 0) })
  local base = fx.mk_point(1, "base", 0)

  fx.env.spawn_defense_squad(base)
  assert(#fx.created == 1 and fx.env.defense_timers[1] ~= nil,
    "defense spawn within 70m with no alternate base must spawn immediately and set defense_timers")
end)

case("R16_1d_spawn_attack_squad_redirects_or_spawns_immediately", function()
  -- Case 1: alt own base >70m exists -> redirects attack spawn to alt
  local fx = make_sim_smart_env({ db_actor_pos = make_vec(10, 0, 0) })
  local near_base = fx.mk_point(1, "base", 0)
  local safe_base = fx.mk_point(2, "base", 400)
  local enemy = fx.mk_point(3, "territory", 100, "stalker")
  near_base.target_smarts[enemy.id] = true

  fx.env.spawn_attack_squad(near_base)
  assert(#fx.created == 1 and fx.created[1].from == safe_base.id and fx.created[1].target == enemy.id,
    "attack squad must redirect to alternative own same-level base >70m from actor")

  -- Case 2: only own base is within 70m -> spawns immediately, commits timer and consumes priority
  local fx2 = make_sim_smart_env({ db_actor_pos = make_vec(20, 0, 0) })
  local only_base = fx2.mk_point(1, "base", 0)
  local enemy2 = fx2.mk_point(2, "territory", 200, "stalker")
  fx2.env.priorityUp(enemy2.id)

  fx2.env.spawn_attack_squad(only_base)
  assert(#fx2.created == 1 and fx2.created[1].from == only_base.id and fx2.created[1].target == enemy2.id,
    "attack must spawn immediately even when only own base is <=70m from actor")
  assert(fx2.env.attack_timers[only_base.id] ~= nil and fx2.env.prioritySmartsTable[enemy2.id] == 0,
    "immediate attack commits timer and consumes priority")

  -- Case 3: hunt_by_actor_infinity spawns immediately even when smart is <=70m from actor
  local fx3 = make_sim_smart_env({ db_actor_pos = make_vec(30, 0, 0) })
  local hbase = fx3.mk_point(1, "base", 0)
  fx3.env.hunt_by_actor_infinity["csky"] = true
  fx3.env.spawn_attack_squad(hbase)
  assert(#fx3.created == 1 and fx3.created[1].squad.hunter_added == true and fx3.env.attack_timers[hbase.id] ~= nil,
    "hunt_by_actor_infinity must spawn immediately and commit timer when smart is <=70m from actor")
end)

case("R16_2_priority_wave_cap_and_faction_filtered_pending_arrivals", function()
  local fx = make_sim_smart_env({ db_actor_pos = make_vec(9000, 0, 0), priorities = true })
  local b1 = fx.mk_point(1, "base", 0)
  local b2 = fx.mk_point(2, "base", 100)
  local b3 = fx.mk_point(3, "base", 200)
  local enemy_terr = fx.mk_point(4, "territory", 500, "stalker") -- smart_spawn_limit.territory = 2

  -- Also seed a stalker pending arrival on enemy_terr to prove faction filtering isolates csky vs stalker
  local stalker_sq = fx.mk_squad(b1, 3, "stalker", { action = 0, target_id = enemy_terr.id })
  fx.env.note_sent(enemy_terr, stalker_sq, "stalker")
  assert(fx.env.pending_arrivals(enemy_terr) == 1, "1-arg pending_arrivals counts all factions")
  assert(fx.env.pending_arrivals(enemy_terr, 1) == 1, "2-arg pending_arrivals counts all factions on level")
  assert(fx.env.pending_arrivals(enemy_terr, 1, "csky") == 0, "3-arg pending_arrivals filters by faction")

  fx.env.priorityUp(enemy_terr.id)
  fx.env.spawn_attack_squad(b1)
  fx.env.spawn_attack_squad(b2)
  fx.env.spawn_attack_squad(b3) -- 3rd base must see 2 in-flight csky waves and NOT send a 3rd wave!

  local sent_to_terr = 0
  for _, c in ipairs(fx.created) do
    if c.target == enemy_terr.id then sent_to_terr = sent_to_terr + 1 end
  end
  assert(sent_to_terr == 2,
    "sequential same-tick attack timers must cap concurrent priority waves at territory limit=2, got " .. sent_to_terr)
  assert(fx.env.pending_arrivals(enemy_terr, 1, "csky") == 2,
    "note_sent must track enemy target waves immediately")

  -- Own full point is rejected by popMaxPriority
  local own_camp = fx.mk_point(5, "camp", 600, "csky")
  for _ = 1, 4 do fx.mk_squad(own_camp, 4, "csky") end
  fx.env.priorityResetAll()
  fx.env.priorityUp(own_camp.id)
  local before = #fx.created
  fx.env.spawn_attack_squad(b1)
  assert(#fx.created == before, "full own point must be rejected by popMaxPriority")
end)

-- ============================================================================
-- 3. xr_reach_task: zaton <=220m level_path-first routing
-- ============================================================================
case("R16_3_xr_reach_task_zaton_level_path_first_within_220m", function()
  local T = 50000
  local lvl_name = "zaton"
  local npc_pos = make_vec(0, 0, 0)
  local tgt_pos = make_vec(65, 0, 0) -- 65m <= R36 80m flat cap
  local path_failed = false
  local calls = { pt = {}, gv = {}, lv = {} }

  local reach_env
  reach_env = {
    time_global = function() return T end,
    vector = function() return make_vec(0, 0, 0) end,
    MAX_U32_TYPE_SIZE = 4294967295,
    MAX_COUNT_ID_SIZE = 65535,
    INVALID_LEVEL_VERTEX = 4294967295,
    INVALID_GAME_VERTEX = 65535,
    game_object = { level_path = 1, game_path = 2 },
    move = { walk = 1, run = 2, stand = 3, standing = 1 },
    anim = { free = 1 },
    look = { path_dir = 1 },
    action_base = {},
    property_evaluator = {},
    class = function(name)
      local cls = {}; cls.__index = cls
      setmetatable(cls, { __call = function(t, ...) local o = setmetatable({}, t); if o.__init then o:__init(...) end; return o end })
      reach_env[name] = cls
      return function() return cls end
    end,
    alife = function() return { object = function() return nil end } end,
    game_graph = function()
      return {
        valid_vertex_id = function(_, gv) return gv == 10 or gv == 20 end,
        vertex = function(_, gv) return { level_id = function() return 1 end } end,
      }
    end,
    level = {
      name = function() return lvl_name end,
      valid_vertex = function() return true end,
      vertex_in_direction = function() return 4294967295 end,
    },
    utils = {
      send_to_nearest_accessible_vertex = function(_, v) calls.lv[#calls.lv + 1] = v; return v end,
      level_vertex_position = function() return make_vec(0, 0, 0) end,
    },
    gw_squad_combat = {
      nav_direct = function() return false end,
      nav_ladder_pass = function() return nil, nil, false end,
      on_ladder_now = function() return nil end,
    },
  }
  setmetatable(reach_env, { __index = _G })
  load_into_env("gamedata/scripts/xr_reach_task.script", reach_env)

  local set_dest = assert(find_upvalue(reach_env.action_reach_task_location.single_execute, "set_task_destination"))
  local npc = {
    id = function() return 801 end,
    position = function() return npc_pos end,
    level_vertex_id = function() return 1000 end,
    game_vertex_id = function() return 10 end,
    movement_type = function() return 1 end,
    is_builded_path_failed = function() return path_failed end,
    accessible = function() return true end,
    set_path_type = function(_, p) calls.pt[#calls.pt + 1] = p end,
    set_dest_game_vertex_id = function(_, g) calls.gv[#calls.gv + 1] = g end,
    set_desired_position = function() end,
  }
  local tgt = { get_location = function() return tgt_pos, 3885, 20 end }
  local function reset_calls() calls.pt, calls.gv, calls.lv = {}, {}, {} end

  -- zaton at 65m (<=80m, >30m) uses level_path even with different gvid (R36 tightened from 220m to 80m)
  reset_calls()
  set_dest(npc, tgt, "test")
  assert(calls.pt[1] == 1 and calls.lv[1] == 3885 and #calls.gv == 0,
    "zaton within 80m must use level_path first")

  -- zaton path_failed for >=2s falls back to game_path for 30s
  path_failed = true
  reset_calls()
  set_dest(npc, tgt, "test")
  assert(calls.pt[1] == 1, "first failure starts 2s timer while keeping level_path")
  T = T + 2100
  reset_calls()
  set_dest(npc, tgt, "test")
  assert(calls.pt[1] == 2 and calls.gv[1] == 20,
    "zaton 2s path failure must fall back to game_path")
  path_failed = false

  -- zaton beyond 80m (120m) keeps game_path
  tgt_pos = make_vec(120, 0, 0)
  T = T + 31000
  reset_calls()
  set_dest(npc, tgt, "test")
  assert(calls.pt[1] == 2 and calls.gv[1] == 20,
    "zaton beyond 80m must keep game_path")

  -- l10_radar within 220m (100m > 30m) remains game_path-first
  lvl_name = "l10_radar"
  tgt_pos = make_vec(100, 0, 0)
  reset_calls()
  set_dest(npc, tgt, "test")
  assert(calls.pt[1] == 2 and calls.gv[1] == 20,
    "generic level l10_radar must remain game_path-first")
end)

-- ============================================================================
-- 4. gw_squad_hunt: close-XZ vertical guard + progressive "no contact" backoff
-- ============================================================================
case("R16_4_gw_squad_hunt_vertical_split_and_progressive_backoff", function()
  local now = 100000
  local objects, board, combat_at = {}, {}, {}
  local h_env = {
    IsSmart = function(o) return type(o) == "table" and o.kind == "smart" end,
    IsSquad = function(o) return type(o) == "table" and o.kind == "squad" and not o.__gw_released end,
    IsUniqSquad = function() return false end,
    IsLeaderSquad = function() return false end,
    alife_object = function(id) return objects[id] end,
    time_global = function() return now end,
    printf = function() end,
    RegisterScriptCallback = function() end,
    SIMBOARD = { smarts = board },
    sim_offline_control = { squads_by_level = { [1] = {} } },
    sim_tables = { ignore = {} },
    game_graph = function()
      return {
        valid_vertex_id = function() return true end,
        vertex = function() return { level_id = function() return 1 end } end,
      }
    end,
    game_relations = { is_factions_enemies = function(a, b) return a ~= b end },
    gw_squad_roster = { count = function(s) return s.cnt end },
    gw_squad_combat = {
      last_combat_at = function(s) return combat_at[s.id] or 0 end,
      gathering = function() return false end,
      cancel_sector_watch = function() end,
    },
    sim_squad = {
      holds_post = function() return false end,
      player_order_protected = function() return false end,
      set_target = function(sq, target_id)
        sq.assigned_target_id = target_id
        sq.current_target_id = target_id
        return true
      end,
    },
    axr_companions = { companion_squads = {} },
    gm_actor_hunter = { isHuntersSquad = function() return false end },
    ini_file = function()
      return {
        r_bool_ex = function(_, _, _, d) return d end,
        r_float_ex = function() return nil end,
      }
    end,
  }
  setmetatable(h_env, { __index = _G })
  load_into_env("gamedata/scripts/gw_squad_hunt.script", h_env)
  h_env.on_game_start()

  local function mk_pt(id, x, y, z, owner)
    local p = {
      kind = "smart",
      id = id,
      owning_faction = owner,
      position = make_vec(x, y, z),
      m_game_vertex_id = id,
      props = {},
    }
    function p:name() return "pt_" .. id end
    objects[id] = p
    board[id] = { squads = {} }
    return p
  end
  local function mk_sq(id, faction, x, y, z, target, action, cnt)
    local s = {
      kind = "squad",
      id = id,
      faction = faction,
      position = make_vec(x, y, z),
      m_game_vertex_id = id,
      online = true,
      registered_in_simultaion = true,
      current_action = action or 0,
      smart_id = target and target.id or nil,
      assigned_target_id = target and target.id or nil,
      current_target_id = target and target.id or nil,
      cnt = cnt or 3,
      scripted_target = "",
    }
    function s:name() return faction .. "_" .. id end
    function s:section_name() return faction .. "_sim_squad_advanced" end
    function s:get_squad_community() return self.faction end
    objects[id] = s
    h_env.sim_offline_control.squads_by_level[1][id] = true
    if target then board[target.id].squads[id] = s end
    return s
  end

  -- 4a. zat_cave vertical split within <=28m XZ (>6.5m / >5.5m) is NOT hunted
  local cave = mk_pt(10, 0, 0, 0, "bandit")
  local surface_atk = mk_sq(101, "csky", 12, 8.0, 0, cave, 0, 4) -- 12m XZ, +8m Y
  local cave_def = mk_sq(102, "bandit", 2, 0.0, 0, cave, 1, 2) -- inside cave at y=0
  now = now + 20000
  h_env.update(surface_atk)
  assert(not h_env.active(surface_atk.id),
    "close-XZ vertical split (|dy|=8 > 6.5 and |sy-py|=8 > 5.5) must NOT be hunted")

  -- +5.4m cross-floor (Hospital 2nd floor) within 28m IS allowed
  local balcony_def = mk_sq(104, "bandit", 2, 2.6, 0, cave, 1, 2) -- |8.0 - 2.6| = 5.4m <= 6.5m
  now = now + 4000
  h_env.update(surface_atk)
  assert(h_env.active(surface_atk.id) and surface_atk.assigned_target_id == balcony_def.id,
    "+5.4m cross-floor enemy within 28m must remain huntable")
  h_env.cancel_order(surface_atk)
  balcony_def.__gw_released = true
  surface_atk.assigned_target_id, surface_atk.current_target_id = cave.id, cave.id

  -- Same-elevation surface enemy IS hunted even if smart center is 8m underground
  local surface_def = mk_sq(103, "bandit", 15, 8.0, 0, cave, 1, 2)
  now = now + 4000
  h_env.update(surface_atk)
  assert(h_env.active(surface_atk.id) and surface_atk.assigned_target_id == surface_def.id,
    "same-elevation enemy on surface must still be hunted")
  h_env.cancel_order(surface_atk)

  -- 4b. Progressive "no contact" backoff: 1st=60s, 2nd=180s, 3rd=360s, reset on other reason
  local camp = mk_pt(20, 500, 0, 0, "bandit")
  local hunter = mk_sq(201, "csky", 520, 0, 0, camp, 0, 4)
  local target_sq = mk_sq(202, "bandit", 560, 0, 0, camp, 1, 2)

  local function trigger_no_contact()
    now = now + 4000
    h_env.update(hunter)
    assert(h_env.active(hunter.id), "hunt should start")
    now = now + 125000 -- > TIMEOUT_MS (120000) and > QUIET_MS (10000)
    h_env.update(hunter)
    assert(not h_env.active(hunter.id), "hunt should time out with no contact")
  end

  -- 1st no contact -> 60s block
  trigger_no_contact()
  now = now + 50000; h_env.update(hunter); assert(not h_env.active(hunter.id), "1st backoff blocks at 50s")
  now = now + 15000 -- 65s >= 60s
  trigger_no_contact() -- 2nd no contact -> 180s block

  now = now + 120000; h_env.update(hunter); assert(not h_env.active(hunter.id), "2nd backoff still blocks at 120s (<180s)")
  now = now + 65000 -- 185s >= 180s
  trigger_no_contact() -- 3rd no contact -> 360s block

  now = now + 300000; h_env.update(hunter); assert(not h_env.active(hunter.id), "3rd backoff still blocks at 300s (<360s)")
  now = now + 65000 -- 365s >= 360s
  h_env.update(hunter)
  assert(h_env.active(hunter.id), "3rd backoff expires after 360s")

  -- Finish with reason ~= "no contact" ("enemy left the area") resets strike counter back to 1x (60s)
  target_sq.position = make_vec(700, 0, 0) -- > FAR+30 (180m)
  now = now + 4000
  h_env.update(hunter)
  assert(not h_env.active(hunter.id), "enemy leaving area ends hunt")
  target_sq.position = make_vec(560, 0, 0)
  now = now + 65000 -- clear non-no-contact RETRY_MS
  trigger_no_contact() -- reset -> should be 1x = 60s again!
  now = now + 65000
  h_env.update(hunter)
  assert(h_env.active(hunter.id), "strike counter must reset after non-no-contact finish")

  -- Verify surge finish literal untouched
  local f = assert(io.open("gamedata/scripts/gw_squad_hunt.script", "rb"))
  local src = f:read("*a"); f:close()
  assert(src:find('return finish(squad, hunt, "surge started", true)', 1, true),
    "surge finish call literal must remain intact")
end)

print("ALL R16 TESTS PASSED (" .. passed .. " cases)")

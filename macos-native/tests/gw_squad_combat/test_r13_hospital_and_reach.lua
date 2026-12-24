-- Round 13 regression tests: Hospital capture & reach/march cohesion
--   1. xr_reach_task.evaluator_reached_task_location:
--      - squad_fighting(npc) yields blind rear squadmates to gw_squad_combat
--      - current_action == 1 far straggler (>42m territory / >60m base) returns true
--        while established job holders, service squads, and within-radius members stay false
--   2. xr_reach_task.march_lag & commander_execute:
--      - approach.allies_fighting only skips walk when tail gap < 35m
--   3. xr_reach_task.set_task_destination:
--      - l11_hospital same_lvl falls back to level_path (cross-level keeps game_path)
--      - is_builded_path_failed() or <1.5m over 12s stall triggers 20s level_path fallback
--   4. gw_squad_hunt:
--      - non-garrison unowned/hostile hunt requires <=42m and skips |dy|>3.2m when >28m
--      - stores squad.gw_hunt_return_smart and clears it in finish/cancel_order
--   5. sim_squad.squad_update:
--      - lost_squad with nil assist_target returns to same-level gw_hunt_return_smart
--        before falling back to setRandomTarget()
--   6. sim_smart.check_owner:
--      - [base_ownership] rescue extends to territory/camp/point/resource (not lair)
--        and respects hostile presence
--   7. Pure CRLF, xr_reach_task col0_locals == 29, OX+2 <= 198/200, and compile checks

local passed, failed = 0, 0
local function case(name, fn)
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
    print("PASS " .. name)
  else
    failed = failed + 1
    print("FAIL " .. name .. ": " .. tostring(err))
  end
end

local function find_upvalue(fn, target, seen)
  seen = seen or {}
  if type(fn) ~= "function" or seen[fn] then return nil end
  seen[fn] = true
  for i = 1, 80 do
    local n, v = debug.getupvalue(fn, i)
    if not n then break end
    if n == target then return v end
    if type(v) == "function" then
      local nested = find_upvalue(v, target, seen)
      if nested ~= nil then return nested end
    end
  end
  return nil
end

local V = {}
V.__index = V
local function make_vec(x, y, z)
  return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, V)
end
function V:set(a, b, c)
  if type(a) == "table" then
    self.x, self.y, self.z = a.x or 0, a.y or 0, a.z or 0
  else
    self.x, self.y, self.z = a or 0, b or 0, c or 0
  end
  return self
end
function V:distance_to_sqr(o)
  return (self.x - (o.x or 0)) ^ 2 + (self.y - (o.y or 0)) ^ 2 + (self.z - (o.z or 0)) ^ 2
end
function V:distance_to(o)
  return math.sqrt(self:distance_to_sqr(o))
end

local function load_reach_env(overrides)
  local env = {
    _VERSION = _VERSION,
    assert = assert, error = error, ipairs = ipairs, pairs = pairs, next = next,
    tonumber = tonumber, tostring = tostring, type = type,
    setmetatable = setmetatable, getmetatable = getmetatable,
    math = math, string = string, table = table, debug = debug, pcall = pcall,
    super = function() end,
    MAX_U32_TYPE_SIZE = 4294967295, MAX_COUNT_ID_SIZE = 65535,
    time_global = function() return 60000 end,
    printf = function() end,
    vector = function() return make_vec(0, 0, 0) end,
    vector_cross = function() return make_vec(0, 1, 0) end,
    vector_rotate_y = function(v) return make_vec(v.x, v.y, v.z) end,
    yaw_degree = function() return 0 end,
    stalker_ids = {
      action_alife_planner = 1, action_reach_task_location = 2,
      property_alife = 10, property_danger = 11, property_enemy = 12, property_anomaly = 13,
      property_smart_terrain_task = 14, action_smart_terrain_task = 15,
    },
    world_property = function() return {} end,
    game_object = { level_path = 1, game_path = 2, alifeMovementTypeMask = 3, alifeMovementTypeRandom = 4 },
    clsid = { smart_terrain = 10, online_offline_group_s = 11 },
    move = { walk = 0, run = 1, stand = 2, standing = 1, crouch = 2, line = 1 },
    anim = { free = 0, danger = 1, panic = 2 },
    look = { path_dir = 0, direction = 1 },
    object = { idle = 1 },
    IsStalker = function() return true end,
    IsSmart = function(o) return type(o) == "table" and o.is_smart == true end,
    IsSquad = function(o) return type(o) == "table" and o.is_squad == true end,
    IsWounded = function() return false end,
    character_community = function() return "csky" end,
    get_object_squad = function(n) return n._sq end,
    game_relations = { is_factions_friends = function(a, b) return a == b end, is_factions_enemies = function(a, b) return a ~= b end },
    xr_conditions = { surge_started = function() return false end },
    db = { storage = {} },
    alife = function() return { object = function() return nil end } end,
    alife_object = function() return nil end,
    game_graph = function()
      return {
        valid_vertex_id = function(_, gv) return gv ~= nil and gv >= 1 and gv <= 5000 end,
        vertex = function() return { level_id = function() return 1 end } end,
      }
    end,
    level = {
      valid_vertex = function() return true end,
      vertex_in_direction = function() return 4294967295 end,
      object_by_id = function() return nil end,
    },
    simulation_objects = { get_sim_obj_registry = function() return { objects = {} } end },
    utils = {
      send_to_nearest_accessible_vertex = function(_, vid) return vid end,
      level_vertex_position = function() return make_vec(0, 0, 0) end,
      vector_cmp = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end,
    },
    gw_squad_combat = {
      approach_commander = function() return nil end,
      approach_slot = function() return nil end,
      recent_contact = function() return false end,
      combat_active = function() return false end,
      fighting_now = function() return false end,
      squad_fighting = function() return false end,
      nav_ladder_pass = function() return nil, nil, false end,
      on_ladder_now = function() return nil end,
    },
  }
  for k, v in pairs(overrides or {}) do env[k] = v end
  env.class = function(name)
    local cls = {}; cls.__index = cls
    setmetatable(cls, { __call = function(t, ...) local o = setmetatable({}, t); if o.__init then o:__init(...) end; return o end })
    env[name] = cls
    return function() end
  end
  env.property_evaluator = {}
  env.action_base = {}
  env._G = env
  local fn = assert(loadfile("gamedata/scripts/xr_reach_task.script"))
  setfenv(fn, env)
  fn()
  return env
end

-- ============================================================================
-- 1. evaluator_reached_task_location: squad_fighting + current_action==1 catch-up
-- ============================================================================
case("1_eval_squad_fighting_and_action1_stranded_rear_catchup", function()
  local objects = {}
  local squad_fighting_map = {}
  local target_smart = {
    id = 1000, is_smart = true, arrive_dist = 26, m_game_vertex_id = 1,
    owning_faction = "csky", position = make_vec(0, 0, 0),
    props = { territory = 1, base = 0 },
    npc_info = {},
    clsid = function() return 10 end,
    am_i_reached = function() return true end,
  }
  local squad = {
    id = 500, is_squad = true, assigned_target_id = 1000, smart_id = 1000,
    current_action = 1, player_id = "csky",
    _section = "csky_sim_squad_veteran",
    section_name = function(s) return s._section end,
    get_squad_community = function(s) return s.player_id end,
    commander_id = function() return 501 end,
  }
  objects[1000] = target_smart
  objects[500] = squad

  local function mk_npc(id, x)
    objects[id] = { id = id, group_id = 500, m_game_vertex_id = 1 }
    return {
      _pos = make_vec(x, 0, 0),
      id = function() return id end,
      alive = function() return true end,
      position = function(s) return s._pos end,
      game_vertex_id = function() return 1 end,
      best_enemy = function() return nil end,
    }
  end
  local m_rear = mk_npc(504, 70) -- 70m from target (no job)
  local m_mid = mk_npc(505, 50)  -- 50m from target (no job)
  local m_job = mk_npc(506, 70)  -- 70m from target, HAS job
  target_smart.npc_info[506] = { job = "sniper_1" }

  local env = load_reach_env({
    alife = function() return { object = function(_, id) return objects[id] end } end,
    gw_squad_combat = {
      fighting_now = function() return false end,
      squad_fighting = function(n) return squad_fighting_map[n:id()] == true end,
      recent_contact = function() return false end,
      combat_active = function() return false end,
    },
  })
  local function eval(m)
    local ev = env.evaluator_reached_task_location("ev", {})
    ev.object = m
    return ev:evaluate()
  end

  -- 1a. Stranded rear at 70m (>42m) on territory with current_action==1 and no job -> true
  assert(eval(m_rear) == true, "stranded rear at 70m with current_action==1 must catch up")
  -- 1b. Member at 50m (>42m) on territory -> true, but <=60m on base -> false
  assert(eval(m_mid) == true, "50m (>42m) on territory must catch up")
  target_smart.props = { base = 1, territory = 0 }
  assert(eval(m_mid) == false, "50m (<=60m) on base stays false")
  assert(eval(m_rear) == true, "70m (>60m) on base must catch up")
  target_smart.props = { base = 0, territory = 1 }

  -- 1c. Established smart job holder at 70m stays false
  assert(eval(m_job) == false, "job holder at 70m must stay on smart job")

  -- 1d. Service squad stays false even at 70m
  squad._section = "csky_sim_squad_explorer"
  assert(eval(m_rear) == false, "service explorer squad must not be pulled by action==1 catch-up")
  squad._section = "csky_sim_squad_veteran"

  -- 1e. squad_fighting yields blind rear member to gw_squad_combat (both current_action==0 and ==1)
  squad_fighting_map[504] = true
  assert(eval(m_rear) == false, "squad_fighting must yield to gw_squad_combat when action==1")
  squad.current_action = 0
  assert(eval(m_rear) == false, "squad_fighting must yield blind rear member to gw_squad_combat when action==0")
  squad_fighting_map[504] = false
  assert(eval(m_rear) == true, "without squad_fighting, action==0 rear at 70m marches")
end)

-- ============================================================================
-- 2. march_lag & commander_execute: allies_fighting skips walk only if tail < 35m
-- ============================================================================
case("2_march_lag_allies_fighting_35m_tail_gate", function()
  local T = 100000
  local db_tbl = { storage = {} }
  local cur_approach = { phase = "advance", crouch = false, dir = make_vec(0, 0, 1), allies_fighting = true }
  local lpos = {}
  for z = 0, 500 do lpos[100000 + z] = make_vec(0, 0, z) end
  local target = {
    is_smart = true, owning_faction = "monolith", id = 11,
    clsid = function() return 10 end,
    position = make_vec(0, 0, 500),
    get_location = function() return make_vec(0, 0, 500), 100500, 9 end,
  }
  local env = load_reach_env({
    time_global = function() return T end,
    db = db_tbl,
    utils = {
      send_to_nearest_accessible_vertex = function(_, vid) return vid end,
      level_vertex_position = function(v) return lpos[v] or make_vec(0, 0, 0) end,
      vector_cmp = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end,
    },
    simulation_objects = { get_sim_obj_registry = function() return { objects = { [11] = target } } end },
    gw_squad_combat = {
      combat_active = function() return false end,
      recent_contact = function() return false end,
      approach_commander = function() return cur_approach end,
      approach_slot = function() return nil end,
      fighting_now = function() return false end,
      on_ladder_now = function() return nil end,
      nav_ladder_pass = function() return nil, nil, false end,
    },
  })
  local function mk_npc(id, z)
    local n = { _id = id, pos = make_vec(0, 0, z), speed = env.move.run, body = env.move.standing, mental = env.anim.free }
    function n:id() return self._id end
    function n:alive() return true end
    function n:position() return make_vec(self.pos.x, self.pos.y, self.pos.z) end
    function n:direction() return make_vec(0, 0, 1) end
    function n:level_vertex_id() return 100000 + math.floor(self.pos.z + 0.5) end
    function n:location_on_path() return self:level_vertex_id() end
    function n:game_vertex_id() return 9 end
    function n:is_talking() return false end
    function n:accessible() return true end
    function n:best_enemy() return nil end
    function n:set_sight() end
    function n:set_path_type() end
    function n:set_dest_game_vertex_id() end
    function n:set_desired_position() end
    function n:set_desired_direction() end
    function n:set_body_state(x) self.body = x end
    function n:set_movement_type(x) self.speed = x end
    function n:set_mental_state(x) self.mental = x end
    function n:movement_type() return self.speed end
    function n:body_state() return self.body end
    function n:mental_state() return self.mental end
    db_tbl.storage[id] = { object = n }
    return n
  end
  local cmd = mk_npc(101, 200)
  local tail = mk_npc(102, 175) -- 25m behind (< 35m)
  local sq = { id = 100, player_id = "csky", assigned_target_id = 11 }
  function sq:commander_id() return 101 end
  function sq:squad_members()
    local i, ms = 0, { { id = 101 }, { id = 102 } }
    return function() i = i + 1; return ms[i] end
  end
  local act = setmetatable({ object = cmd, st = {} }, { __index = env.action_reach_task_location })

  -- 2a. Tail at 25m (<35m): allies_fighting skips walk -> commander runs
  act:commander_execute(sq)
  assert(cmd.speed == env.move.run and act.st._lag_slow == false,
    "tail gap 25m (<35m) with allies_fighting must keep move.run")

  -- 2b. Tail stretches to 50m (>=35m): commander slows to walk even with allies_fighting
  tail.pos = make_vec(0, 0, 150)
  T = T + 2500
  act:commander_execute(sq)
  assert(cmd.speed == env.move.walk and act.st._lag_slow == true,
    "tail gap 50m (>=35m) with allies_fighting must slow commander to move.walk")
end)

-- ============================================================================
-- 3. set_task_destination: l11_hospital level_path & 12s stall / path_failed fallback
-- ============================================================================
case("3_set_task_destination_hospital_and_stall_fallback", function()
  local T = 50000
  local lvl_name = "l11_hospital"
  local npc_lvl, tgt_lvl = 1, 1
  local npc_pos = make_vec(0, 0, 0)
  local path_failed = false
  local mv_type = 1
  local calls = { pt = {}, gv = {}, lv = {} }

  local env = load_reach_env({
    time_global = function() return T end,
    game_graph = function()
      return {
        valid_vertex_id = function(_, gv) return gv == 10 or gv == 20 end,
        vertex = function(_, gv) return { level_id = function() return gv == 10 and npc_lvl or tgt_lvl end } end,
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
  })
  local set_dest = assert(find_upvalue(env.action_reach_task_location.single_execute, "set_task_destination"))
  local cur_pt = 2
  local npc = {
    id = function() return 701 end,
    position = function() return npc_pos end,
    level_vertex_id = function() return 2413 end,
    game_vertex_id = function() return 10 end,
    movement_type = function() return mv_type end,
    is_builded_path_failed = function() return path_failed end,
    accessible = function() return true end,
    path_type = function() return cur_pt end,
    set_path_type = function(_, p) cur_pt = p; calls.pt[#calls.pt + 1] = p end,
    set_dest_game_vertex_id = function(_, g) calls.gv[#calls.gv + 1] = g end,
    set_desired_position = function() end,
  }
  local tgt = { get_location = function() return make_vec(-86.3, 24.6, 613.9), 3885, 20 end }
  local function reset_calls() calls.pt, calls.gv, calls.lv = {}, {}, {} end

  -- 3a. l11_hospital same_lvl uses level_path(3885) even >30m with nav_direct=false
  reset_calls()
  set_dest(npc, tgt, "test")
  assert(calls.pt[1] == 1 and calls.lv[1] == 3885 and #calls.gv == 0,
    "l11_hospital same_lvl must choose level_path(3885) instead of game_path")

  -- 3b. Cross-level even from l11_hospital keeps game_path
  reset_calls()
  tgt_lvl = 2
  set_dest(npc, tgt, "test")
  assert(calls.pt[1] == 2 and calls.gv[1] == 20 and #calls.lv == 0,
    "cross-level from l11_hospital must still use game_path")
  tgt_lvl = 1

  -- 3c. Other level (l10_radar): starts on game_path, falls back to level_path for 20s after 12s stall
  lvl_name = "l10_radar"
  reset_calls()
  set_dest(npc, tgt, "test")
  assert(calls.pt[1] == 2 and calls.gv[1] == 20, "l10_radar initial call uses game_path")

  -- Move >= 1.5m at +10s -> resets stall timer
  T = T + 10000
  npc_pos = make_vec(2.0, 0, 0)
  reset_calls()
  set_dest(npc, tgt, "test")
  assert(calls.pt[1] == 2, "moving 2m at 10s resets 12s stall timer and keeps game_path")

  -- Stay < 1.5m for 12s -> triggers 20s level_path fallback
  T = T + 12500
  npc_pos = make_vec(2.5, 0, 0) -- 0.5m (< 1.5m)
  reset_calls()
  set_dest(npc, tgt, "test")
  assert(calls.pt[1] == 1 and calls.lv[1] == 3885,
    "stalling <1.5m over 12s on game_path must fall back to level_path")

  -- During 20s fallback window (+10s), holds level_path
  T = T + 10000
  reset_calls()
  set_dest(npc, tgt, "test")
  assert(calls.pt[1] == 1, "must hold level_path fallback for full 20s")

  -- After 20s (+11s = 21s total), resumes game_path
  T = T + 11000
  reset_calls()
  set_dest(npc, tgt, "test")
  assert(calls.pt[1] == 2, "after 20s fallback expires, resumes game_path")

  -- 3d. R36: is_builded_path_failed() on game_path respects 5s post-expiry cooldown + 2s debounce before level_path fallback
  path_failed = true
  reset_calls()
  set_dest(npc, tgt, "test")
  assert(calls.pt[1] == 2, "stale path_failed immediately after until_t expiry must NOT re-arm level_path")
  T = T + 5100 -- past 5s gp_retry_until cooldown
  reset_calls()
  set_dest(npc, tgt, "test")
  assert(calls.pt[1] == 2, "initial game_path path_failed starts 2s debounce while holding game_path")
  T = T + 2100 -- >= 2000ms sustained game_path failure
  reset_calls()
  set_dest(npc, tgt, "test")
  assert(calls.pt[1] == 1 and calls.lv[1] == 3885,
    "sustained >=2000ms game_path is_builded_path_failed() must trigger level_path fallback")
end)

-- ============================================================================
-- 4 & 5. gw_squad_hunt (42m/28m cross-floor, gw_hunt_return_smart) + sim_squad
-- ============================================================================
case("4_5_hunt_hospital_guard_and_sim_squad_return_smart", function()
  local T = 100000
  local objects = {}
  local squads_by_level = { [1] = {} }
  local board_smarts = {}
  local board_squads = {}
  local rand_calls = {}

  local env = {
    _VERSION = _VERSION,
    assert = assert, error = error, ipairs = ipairs, pairs = pairs, next = next,
    tonumber = tonumber, tostring = tostring, type = type, pcall = pcall,
    setmetatable = setmetatable, getmetatable = getmetatable,
    math = math, string = string, table = table,
    MAX_COUNT_ID_SIZE = 65535, MAX_U32_TYPE_SIZE = 4294967295,
    time_global = function() return T end,
    printf = function() end,
    gs = function(s) return s end,
    vector = function() return make_vec(0, 0, 0) end,
    RegisterScriptCallback = function() end,
    SendScriptCallback = function() end,
    GetString = function(s) return s end,
    IsSmart = function(o) return type(o) == "table" and o.is_smart == true end,
    IsSquad = function(o) return type(o) == "table" and o.is_squad == true end,
    IsUniqSquad = function() return false end,
    IsLeaderSquad = function() return false end,
    IsUniqSquadExcludeLeader = function() return false end,
    get_object_story_id = function() return nil end,
    alife_object = function(id) return objects[id] end,
    alife = function() return { object = function(_, id) return objects[id] end } end,
    ini_file = function()
      return {
        r_bool_ex = function(_, _, _, d) return d end,
        r_float_ex = function(_, _, _, d) return d end,
        section_for_each = function() end,
      }
    end,
    game_graph = function()
      return {
        valid_vertex_id = function(_, gv) return gv ~= nil and gv >= 1 and gv <= 5000 end,
        vertex = function(_, gv) return { level_id = function() return gv < 2000 and 1 or 2 end } end,
      }
    end,
    game_relations = {
      is_factions_enemies = function(a, b) return a ~= b and a ~= "none" and b ~= "none" end,
      is_factions_friends = function(a, b) return a == b end,
    },
    xr_conditions = { surge_started = function() return false end },
    psi_storm_manager = { is_started = function() return false end },
    SIMBOARD = {
      smarts = board_smarts,
      squads = board_squads,
      setup_squad_and_group = function() end,
    },
    simulation_objects = { get_sim_obj_registry = function() return { objects = objects } end },
    sim_offline_control = { squads_by_level = squads_by_level, ocs_power_table = {}, specified_power_add = {} },
    sim_tables = { registered_squads = {}, factions = {}, ignore = {} },
    sim_brain = { actor_faction = "csky" },
    sim_smart = { already_captured_smarts = {} },
    sim_squad_scripted = { sim_squad_scripted = {} },
    gw_squad_roster = { count = function(s) return s._cnt or 0 end },
    gw_squad_reports = { order = function() end },
    gw_squad_combat = {
      last_combat_at = function() return 0 end,
      gathering = function() return false end,
      cancel_sector_watch = function() end,
    },
    game = { get_game_time = function() return { diffSec = function() return 0 end } end },
  }
  env._G = env

  local function load_into(path, target_tbl)
    local e = setmetatable(target_tbl or {}, { __index = env })
    local fn = assert(loadfile(path))
    setfenv(fn, e)
    fn()
    return e
  end
  env.sim_squad = load_into("gamedata/scripts/sim_squad.script")
  env.gw_squad_hunt = load_into("gamedata/scripts/gw_squad_hunt.script")
  env.gw_squad_hunt.on_game_start()

  local function mk_smart(id, name, owner, x, y, z, gv)
    local sm = {
      id = id, is_smart = true, _name = name, owning_faction = owner,
      position = make_vec(x, y, z), m_game_vertex_id = gv or 100,
      arrive_dist = 26, online = true, is_on_actor_level = true, props = { territory = 1 },
      name = function(s) return s._name end,
      on_reach_target = function() end,
    }
    objects[id] = sm
    board_smarts[id] = { smrt = sm, squads = {} }
    return sm
  end
  local function mk_sq(id, name, faction, cnt, x, y, z, target, gv)
    local sq = {
      id = id, is_squad = true, _name = name, player_id = faction, _cnt = cnt,
      position = make_vec(x, y, z), m_game_vertex_id = gv or 100,
      online = true, registered_in_simultaion = true, current_action = 0,
      assigned_target_id = target and target.id or nil,
      current_target_id = target and target.id or nil,
      name = function(s) return s._name end,
      section_name = function(s) return s.player_id .. "_sim_squad_veteran" end,
      get_squad_community = function(s) return s.player_id end,
      npc_count = function(s) return s._cnt end,
      squad_members = function() return function() return nil end end,
      assign_smart = function(s, sm) s.smart_id = sm.id end,
      on_reach_target = function() end,
      setRandomTarget = function(s) rand_calls[#rand_calls + 1] = s.id end,
    }
    objects[id] = sq
    board_squads[id] = sq
    squads_by_level[gv and gv >= 2000 and 2 or 1][id] = true
    return sq
  end

  local hos_up = mk_smart(10186, "hos_up_enter", "monolith", -86.3, 24.6, 613.9, 100)
  local other_lvl_smart = mk_smart(20001, "other_lvl", "csky", 0, 0, 0, 2100)
  local atk = mk_sq(64513, "csky_64513", "csky", 4, -86.3, 24.6, 663.9, hos_up, 100) -- 50m from hos_up
  local foe_hi = mk_sq(23144, "mono_23144", "monolith", 2, -86.3, 30.0, 613.9, hos_up, 100) -- y=30 (+5.4m floor)
  foe_hi.current_action = 1; foe_hi.smart_id = hos_up.id
  board_smarts[hos_up.id].squads[foe_hi.id] = foe_hi

  -- 4a. At 50m (>42m) from hostile hos_up_enter, non-garrison hunt does NOT start
  env.gw_squad_hunt.update(atk)
  assert(not env.gw_squad_hunt.active(atk.id), "at 50m (>42m) from hostile point, hunt must not trigger")

  -- 4b. At 35m (>28m, <=42m), cross-floor enemy (|dy|=5.4 > 3.2) is skipped
  atk.position = make_vec(-86.3, 24.6, 648.9) -- 35m away
  T = T + 4000
  env.gw_squad_hunt.update(atk)
  assert(not env.gw_squad_hunt.active(atk.id), "at 35m (>28m), cross-floor enemy (dy=5.4) must be skipped")

  -- 4c. Same-floor enemy (|dy|=1.0 <= 3.2) at 35m IS picked and sets gw_hunt_return_smart
  local foe_same = mk_sq(23145, "mono_23145", "monolith", 2, -86.3, 25.6, 613.9, hos_up, 100)
  foe_same.current_action = 1; foe_same.smart_id = hos_up.id
  board_smarts[hos_up.id].squads[foe_same.id] = foe_same
  T = T + 4000
  env.gw_squad_hunt.update(atk)
  assert(env.gw_squad_hunt.active(atk.id) and atk.assigned_target_id == foe_same.id,
    "same-floor enemy at 35m must be hunted")
  assert(atk.gw_hunt_return_smart == hos_up.id,
    "starting hunt must store squad.gw_hunt_return_smart = point.id")

  -- 4d. finish clears gw_hunt_return_smart and returns to hos_up_enter
  foe_same._cnt = 0
  T = T + 4000
  env.gw_squad_hunt.update(atk)
  assert(not env.gw_squad_hunt.active(atk.id) and atk.gw_hunt_return_smart == nil and atk.assigned_target_id == hos_up.id,
    "finish must clear gw_hunt_return_smart and restore point target")

  -- 4e. At <=28m (20m), cross-floor enemy CAN be picked
  atk.position = make_vec(-86.3, 24.6, 633.9) -- 20m away
  T = T + 4000
  env.gw_squad_hunt.update(atk)
  assert(env.gw_squad_hunt.active(atk.id) and atk.assigned_target_id == foe_hi.id and atk.gw_hunt_return_smart == hos_up.id,
    "within 28m, cross-floor enemy is hunted and sets gw_hunt_return_smart")

  -- 5a. sim_squad.squad_update: if hunted enemy dies without gw_squad_hunt.finish (e.g. player/hunt target lost)
  --     and gw_hunt_return_smart is valid on same level, returns to hos_up instead of setRandomTarget()
  foe_hi.__gw_released = true
  env.sim_squad.squad_update(atk)
  assert(atk.assigned_target_id == hos_up.id and atk.gw_hunt_return_smart == nil and #rand_calls == 0,
    "lost_squad must return to same-level gw_hunt_return_smart without setRandomTarget()")

  -- 5b. Cross-level gw_hunt_return_smart falls back to setRandomTarget() and clears gw_hunt_return_smart
  local foe_tmp = mk_sq(23146, "mono_23146", "monolith", 2, -86.3, 24.6, 613.9, hos_up, 100)
  foe_tmp.__gw_released = true
  atk.current_target_id = foe_tmp.id
  atk.assigned_target_id = foe_tmp.id
  atk.gw_hunt_return_smart = other_lvl_smart.id
  env.sim_squad.squad_update(atk)
  assert(atk.gw_hunt_return_smart == nil and #rand_calls == 1,
    "cross-level gw_hunt_return_smart must clear and fall back to setRandomTarget()")
end)

-- ============================================================================
-- 6. sim_smart.check_owner: empty-point [base_ownership] rescue for non-base smarts
-- ============================================================================
case("6_sim_smart_empty_point_ownership_rescue", function()
  local objects, boards, squads_by_level = {}, {}, { [1] = {} }
  local now = 100000
  local env = {
    _VERSION = _VERSION,
    assert = assert, error = error, ipairs = ipairs, pairs = pairs, next = next,
    tonumber = tonumber, tostring = tostring, type = type,
    setmetatable = setmetatable, getmetatable = getmetatable,
    math = math, string = string, table = table, pcall = pcall,
    MAX_COUNT_ID_SIZE = 65535, MAX_U32_TYPE_SIZE = 4294967295,
    time_global = function() return now end,
    printf = function() end,
    GetString = function(s) return s end,
    alife_object = function(id) return objects[id] end,
    IsSmart = function(o) return type(o) == "table" and o.is_smart == true end,
    IsSquad = function(o) return type(o) == "table" and o.is_squad == true end,
    IsUniqSquad = function() return false end,
    IsLeaderSquad = function() return false end,
    IsUniqSquadExcludeLeader = function() return false end,
    game_graph = function()
      return {
        valid_vertex_id = function(_, gv) return gv == 1 end,
        vertex = function() return { level_id = function() return 1 end } end,
      }
    end,
    game_relations = {
      is_factions_enemies = function(a, b) return a ~= b and a ~= "none" and b ~= "none" end,
      get_factions_community = function() return 0 end,
    },
    SIMBOARD = { smarts = boards },
    sim_offline_control = { squads_by_level = squads_by_level, ocs_power_table = {} },
    sim_tables = { ignore = {}, level_offsets = {} },
    sim_smart_capture = { capture_dist = 1500 },
    sim_squad = { holds_post = function() return false end },
    gw_squad_roster = { count = function(s) return s._cnt or 0 end },
    gw_squad_reports = { captured = function() return false end },
    gw_location_pack_data = { uniqueSmarts = {} },
    smart_terrain = { se_smart_terrain = {} },
    axr_main = { config = { r_value = function(_, _, _, _, d) return d end } },
    sim_factions = { faction_information = {} },
    sim_garrison_pack = {
      get_meta_entries = function() return {} end,
      get_meta_npc_count = function() return 0 end,
    },
    alife = function() return { level_id = function() return 1 end } end,
    sim_offline_to_online = { switch_control_news = function() end },
    utils = {
      debug = function() end,
      debug_stack = function() end,
      resolve_board_squad = function(_, id) return objects[id] end,
      get_smart_type_name = function() return "territory" end,
    },
  }
  env._G = env
  local sm_env = setmetatable({}, { __index = env })
  local fn = assert(loadfile("gamedata/scripts/sim_smart.script"))
  setfenv(fn, sm_env)
  fn()

  local function make_smart(id, props, x)
    local sm = {
      id = id, is_smart = true, _name = "sm_" .. id, owning_faction = "none", last_owner = "none",
      position = make_vec(x or 0, 0, 0), m_game_vertex_id = 1, arrive_dist = 26, props = props,
      name = function(s) return s._name end,
    }
    objects[id] = sm
    boards[id] = { squads = {} }
    return sm
  end
  local function make_sq(id, faction, x, action, tgt_id)
    local sq = {
      id = id, is_squad = true, player_id = faction, _cnt = 3,
      position = make_vec(x, 0, 0), m_game_vertex_id = 1,
      current_action = action, smart_id = nil,
      assigned_target_id = tgt_id, current_target_id = tgt_id,
      registered_in_simultaion = true,
      name = function() return faction .. "_" .. id end,
      section_name = function() return faction .. "_sim_squad_veteran" end,
      get_squad_community = function() return faction end,
    }
    objects[id] = sq
    squads_by_level[1][id] = true
    env.sim_offline_control.ocs_power_table[id] = 100
    return sq
  end

  local function reset_world()
    objects, boards, squads_by_level[1] = {}, {}, {}
    env.SIMBOARD.smarts = boards
  end

  -- 6a. territory, camp, point, resource claim ownership in current_action==0 inside presence radius (~34m <= 38.7m)
  for idx, key in ipairs({ "territory", "camp", "point", "resource" }) do
    reset_world()
    local sm = make_smart(100 + idx, { [key] = 1 }, 0)
    local sq = make_sq(500 + idx, "csky", 34, 0, sm.id) -- 34m (>28.3m dist<800, <=38.7m radius_sqr=1500)
    boards[sm.id].squads[sq.id] = sq
    sm_env.check_owner(sm)
    assert(sm.owning_faction == "csky", key .. " empty-point rescue must claim ownership for csky")
  end

  -- 6b. lair does NOT claim ownership
  reset_world()
  local lair = make_smart(200, { lair = 1 }, 0)
  local lsq = make_sq(600, "csky", 34, 0, lair.id)
  boards[lair.id].squads[lsq.id] = lsq
  sm_env.check_owner(lair)
  assert(lair.owning_faction == "none", "lair must not trigger ownership rescue")

  -- 6c. Hostile combat squad at 42m (at point) blocks territory ownership rescue
  reset_world()
  local hos_up = make_smart(300, { territory = 1 }, 0)
  local hos_main = make_smart(301, { base = 1 }, 52.3)
  local csky = make_sq(700, "csky", 34, 0, hos_up.id) -- 34m (>=28.3m so squadCount empty, <=38.7m rescue radius)
  local mono = make_sq(701, "monolith", 42, 0, hos_up.id)
  boards[hos_up.id].squads[csky.id] = csky
  sm_env.check_owner(hos_up)
  assert(hos_up.owning_faction == "none", "hostile combat squad within 45m must block rescue")

  -- 6d. Hostile squad at neighboring hos_main (52.3m away) does NOT block hos_up_enter rescue
  mono.position = make_vec(52.3, 0, 0)
  mono.assigned_target_id = hos_main.id
  mono.current_target_id = hos_main.id
  mono.smart_id = hos_main.id
  mono.current_action = 1
  boards[hos_main.id].squads[mono.id] = mono
  sm_env.check_owner(hos_up)
  assert(hos_up.owning_faction == "csky", "neighboring enemy >45m away must not block hos_up_enter rescue")
end)

-- ============================================================================
-- 7. Pure CRLF, xr_reach_task col0_locals == 29, OX+2 <= 198/200, loadfile
-- ============================================================================
case("7_crlf_col0_ox2_and_compile", function()
  local files = {
    { path = "gamedata/scripts/xr_reach_task.script", expect_col0 = 29 },
    { path = "gamedata/scripts/gw_squad_hunt.script" },
    { path = "gamedata/scripts/sim_squad.script" },
    { path = "gamedata/scripts/sim_smart.script" },
  }
  for _, spec in ipairs(files) do
    local p = spec.path
    local fh = assert(io.open(p, "rb"), "cannot open " .. p)
    local src = fh:read("*a")
    fh:close()
    local crlf, lf_only, cr_only = 0, 0, 0
    for i = 1, #src do
      local b = src:byte(i)
      if b == 10 then
        if i > 1 and src:byte(i - 1) == 13 then crlf = crlf + 1 else lf_only = lf_only + 1 end
      elseif b == 13 then
        if i == #src or src:byte(i + 1) ~= 10 then cr_only = cr_only + 1 end
      end
    end
    assert(crlf > 0 and lf_only == 0 and cr_only == 0,
      string.format("%s must be pure CRLF (crlf=%d, lf_only=%d, cr_only=%d)", p, crlf, lf_only, cr_only))

    if spec.expect_col0 then
      local col0 = 0
      for line in src:gmatch("([^\r\n]*)\r\n") do
        if line:sub(1, 6) == "local " then col0 = col0 + 1 end
      end
      assert(col0 == spec.expect_col0,
        string.format("%s col0_locals=%d expected %d", p, col0, spec.expect_col0))
    end

    assert(loadstring(src, "@" .. p), p .. " failed loadstring")
    local lo, hi = 0, 200
    while lo < hi do
      local mid = math.floor((lo + hi + 1) / 2)
      local pad = {}
      for i = 1, mid do pad[i] = "local _p" .. i end
      if loadstring("local function _xr_wrap(_p0, _p1)\n" .. table.concat(pad, "; ") .. "\n" .. src .. "\nend") then
        lo = mid
      else
        hi = mid - 1
      end
    end
    local used = 200 - lo
    assert(used <= 198, string.format("%s OX+2 locals=%d/200 exceeds 198", p, used))
    print(string.format("  %s: crlf=%d lf_only=0 cr_only=0 ox2=%d/198", p, crlf, used))
  end
end)

if failed > 0 then
  error(string.format("Round 13 tests: %d passed, %d failed", passed, failed))
end
print(string.format("ALL R13 HOSPITAL & REACH CHECKS PASSED (%d cases)", passed))

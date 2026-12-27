-- Round 15 regression tests: PDA order delays & reach navigation
--   1. sim_combat_manager.far_online_participant_ok / mixed_pair_allowed:
--      - boundary online squad (>=165m) protected by player_order_protected or (gw_order_target ~= nil and current_action == 0) is excluded
--      - offline fights (both offline) remain untouched even when gw_order_target is set
--      - boundary online squad without player order still allows mixed_pair_allowed
--   2. xr_reach_task.march_lag:
--      - fighting_lag is capped at 75000ms so a trailing fighting member cannot hold commander at move.walk indefinitely
--      - after 75s cap, s.ignore_fighting holds commander at move.run during pause_ms even while tail keeps fighting
--      - s.ignore_fighting clears when pause_ms expires or when tail catches up (not still_lagging)
--   3. xr_reach_task.set_task_destination:
--      - jupiter same_lvl <=220m prefers level_path; >220m or cross-level uses game_path
--      - jupiter <=220m: transient path_failed (<2000ms) stays on level_path and resets on success;
--        persistent path_failed (>=2000ms) switches to game_path for 20s (jup_gp_until)
--      - universal anti-ping-pong on ALL levels: inside 20s level_path fallback (until_t),
--        closing >=4m horizontally toward target (with not path_failed) refreshes until_t by +20s
--   4. sim_squad.set_target:
--      - clears mst.reach_task_location (timer, _diag_t, _diag_pos) and mst.reach_task.timer
--      - sets gw_order_target / gw_order_target_name / gw_order_at (and clears pending_player_orders / gw_order_hold_until / gw_order_blocked_target)
--        BEFORE calling cse_alife_online_offline_group.update(squad)
--   5. Pure CRLF, OX+2 <= 198/200, loadstring checks on all 3 owned scripts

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
    tonumber = tonumber, tostring = tostring, type = type, pcall = pcall,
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
-- 1. sim_combat_manager: boundary offline_fight excludes ordered online squads
-- ============================================================================
case("1_sim_combat_manager_boundary_excludes_ordered_online_squad", function()
  local protected_ids = {}
  local fighting_ids = {}
  local actor_pos = make_vec(0, 0, 0)
  local env = {
    _VERSION = _VERSION,
    assert = assert, error = error, ipairs = ipairs, pairs = pairs, next = next,
    tonumber = tonumber, tostring = tostring, type = type, pcall = pcall,
    setmetatable = setmetatable, getmetatable = getmetatable,
    math = math, string = string, table = table,
    MAX_COUNT_ID_SIZE = 65535,
    time_global = function() return 100000 end,
    printf = function() end,
    IsSquad = function(o) return type(o) == "table" and o.is_squad == true end,
    IsSmart = function() return false end,
    alife_object = function() return nil end,
    alife = function() return { actor = function() return { position = actor_pos } end } end,
    db = { actor = { position = function() return actor_pos end } },
    SIMBOARD = { squads = {} },
    game_relations = { get_factions_community = function() return -4000 end },
    sim_offline_control = { ocs_power_table = {}, squads_by_level = {} },
    sim_squad = {
      player_order_protected = function(sq) return protected_ids[sq.id] == true end,
      remove_squad = function() end,
    },
    gw_squad_combat = {
      squad_fighting_id = function(id) return fighting_ids[id] == true end,
    },
    RegisterScriptCallback = function() end,
  }
  env.class = function(name)
    local c = {}; c.__index = c
    setmetatable(c, { __call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end })
    env[name] = c
    return function() end
  end
  env._G = env
  local fn = assert(loadfile("gamedata/scripts/sim_combat_manager.script"))
  setfenv(fn, env)
  fn()

  local offline_enemy = { id = 10, is_squad = true, online = false, position = make_vec(200, 0, 0) }
  local offline_ordered = {
    id = 11, is_squad = true, online = false, position = make_vec(200, 0, 0),
    gw_order_target = 500, current_action = 0,
  }
  protected_ids[11] = true
  assert(env.mixed_pair_allowed(offline_enemy, offline_ordered) == true,
    "pure offline fight must stay allowed even if squad has gw_order_target")

  local far_online = { id = 20, is_squad = true, online = true, position = make_vec(200, 0, 0), current_action = 1 }
  assert(env.mixed_pair_allowed(offline_enemy, far_online) == true,
    "boundary online squad (>=165m) without player order allows mixed_pair_allowed")

  -- Protected via sim_squad.player_order_protected
  protected_ids[20] = true
  assert(env.mixed_pair_allowed(offline_enemy, far_online) == false,
    "boundary online squad with player_order_protected=true must be excluded")
  protected_ids[20] = nil

  -- Protected via gw_order_target ~= nil and current_action == 0 (even when player_order_protected is false)
  far_online.gw_order_target = 501
  far_online.current_action = 0
  assert(env.mixed_pair_allowed(offline_enemy, far_online) == false,
    "boundary online squad with gw_order_target and current_action==0 must be excluded")

  -- At post (current_action == 1) without player_order_protected -> allowed again
  far_online.current_action = 1
  assert(env.mixed_pair_allowed(offline_enemy, far_online) == true,
    "boundary online squad at post (current_action==1) and unprotected is allowed")
end)

-- ============================================================================
-- 2. xr_reach_task.march_lag: fighting_lag capped at 75000ms
-- ============================================================================
case("2_xr_reach_task_march_lag_fighting_cap_75s", function()
  local T = 100000
  local db_tbl = { storage = {} }
  local fighting_map = {}
  local target = {
    is_smart = true, owning_faction = "renegade", id = 11,
    position = make_vec(0, 0, 1000),
    get_location = function() return make_vec(0, 0, 1000), 101000, 9 end,
  }
  local env = load_reach_env({
    time_global = function() return T end,
    db = db_tbl,
    utils = {
      send_to_nearest_accessible_vertex = function(_, vid) return vid end,
      level_vertex_position = function(v) return make_vec(0, 0, v - 100000) end,
      vector_cmp = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end,
    },
    simulation_objects = { get_sim_obj_registry = function() return { objects = { [11] = target } } end },
    gw_squad_combat = {
      combat_active = function() return false end,
      recent_contact = function() return false end,
      approach_commander = function() return nil end,
      approach_slot = function() return nil end,
      fighting_now = function(n) return fighting_map[n:id()] == true end,
      on_ladder_now = function() return nil end,
      nav_ladder_pass = function() return nil, nil, false end,
    },
  })
  local mlag = assert(find_upvalue(env.action_reach_task_location.commander_execute, "march_lag"))
  local lag_state = assert(find_upvalue(mlag, "lag_state"))

  local function mk_npc(id, z)
    local n = { _id = id, pos = make_vec(0, 0, z) }
    function n:id() return self._id end
    function n:alive() return true end
    function n:position() return make_vec(self.pos.x, self.pos.y, self.pos.z) end
    function n:best_enemy() return nil end
    db_tbl.storage[id] = { object = n }
    return n
  end

  local cmd = mk_npc(101, 500)
  local mate = mk_npc(102, 440) -- 60m behind (> LAG.min=16, < LAG.max=150)
  fighting_map[102] = true
  local sq = {
    id = 100,
    commander_id = function() return 101 end,
    squad_members = function()
      local i, ms = 0, { { id = 101 }, { id = 102 } }
      return function() i = i + 1; return ms[i] end
    end,
  }

  -- t=0: fighting tail triggers walk
  local mode, _, ft = mlag(sq, cmd, nil)
  assert(mode == "walk" and ft == true, "initial fighting tail must slow commander to walk")

  -- t=+30s (> LAG.slow_ms=20s): still walks because fighting_lag bypasses slow_ms
  T = T + 30000
  mode, _, ft = mlag(sq, cmd, nil)
  assert(mode == "walk" and ft == true, "at 30s fighting tail still waits (<75s cap)")

  -- t=+76s (> 75000ms): 75s cap triggers pause_ms + ignore_fighting
  T = T + 46000
  mode, _, ft = mlag(sq, cmd, nil)
  assert(mode == false and ft == false, "past 75000ms cap, commander must stop waiting even while tail fights")
  assert(lag_state[100].ignore_fighting == true, "s.ignore_fighting must be set when 75s fighting_lag cap fires")

  -- During 60s pause_ms (+20s), commander still marches (does not walk for fighting tail)
  T = T + 20000
  mode, _, ft = mlag(sq, cmd, nil)
  assert(mode == false and ft == false, "during 60s pause_ms, ignore_fighting keeps commander marching")

  -- Past 60s pause_ms (+45s more = 65s since cap), ignore_fighting clears and new fighting wait can begin
  T = T + 45000
  mode, _, ft = mlag(sq, cmd, nil)
  assert(mode == "walk" and ft == true and lag_state[100].ignore_fighting == nil,
    "after pause_ms expires, ignore_fighting clears and fighting tail can slow commander again")

  -- Cap again, then verify catch-up clears ignore_fighting immediately
  T = T + 76000
  mode = mlag(sq, cmd, nil)
  assert(mode == false and lag_state[100].ignore_fighting == true)
  mate.pos = make_vec(0, 0, 495) -- 5m behind (<= LAG.exit=10)
  T = T + 3000
  mode = mlag(sq, cmd, nil)
  assert(mode == false and lag_state[100].ignore_fighting == nil,
    "catching up (not still_lagging) must clear s.ignore_fighting")
end)

-- ============================================================================
-- 3. xr_reach_task.set_task_destination: Jupiter <=220m & universal anti-ping-pong
-- ============================================================================
case("3_xr_reach_task_jupiter_and_universal_anti_ping_pong", function()
  local T = 50000
  local lvl_name = "jupiter"
  local npc_lvl, tgt_lvl = 1, 1
  local npc_pos = make_vec(0, 0, 0)
  local tgt_pos = make_vec(65, 0, 0) -- 65m (<= R36 80m flat cap)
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
  local uncrouch_until = assert(find_upvalue(set_dest, "uncrouch_until"))

  local function mk_npc(id)
    local cur_pt = 2
    return {
      id = function() return id end,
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
  end
  local tgt = { get_location = function() return tgt_pos, 3885, 20 end }
  local function reset_calls() calls.pt, calls.gv, calls.lv = {}, {}, {} end

  -- 3a. Jupiter same_lvl <= 80m prefers level_path (R36 tightened from 220m to 80m)
  local jup_npc = mk_npc(801)
  reset_calls()
  set_dest(jup_npc, tgt, "test")
  assert(calls.pt[1] == 1 and calls.lv[1] == 3885 and #calls.gv == 0,
    "jupiter same_lvl <=80m must prefer level_path")

  -- 3b. Jupiter same_lvl > 80m uses game_path
  tgt_pos = make_vec(120, 0, 0) -- 120m (> 80m)
  reset_calls()
  set_dest(jup_npc, tgt, "test")
  assert(calls.pt[1] == 2 and calls.gv[1] == 20 and #calls.lv == 0,
    "jupiter same_lvl >80m must use game_path")

  -- 3c. Jupiter cross-level <= 80m uses game_path
  tgt_pos = make_vec(65, 0, 0)
  tgt_lvl = 2
  reset_calls()
  set_dest(jup_npc, tgt, "test")
  assert(calls.pt[1] == 2 and calls.gv[1] == 20,
    "jupiter cross-level <=80m must use game_path")
  tgt_lvl = 1

  -- 3d. Jupiter <= 80m: transient path_failed (<2000ms) stays level_path and resets when ok
  path_failed = true
  reset_calls()
  set_dest(jup_npc, tgt, "test")
  assert(calls.pt[1] == 1, "jupiter initial path_failed must stay on level_path")
  T = T + 1500
  reset_calls()
  set_dest(jup_npc, tgt, "test")
  assert(calls.pt[1] == 1, "jupiter <2000ms path_failed must stay on level_path")
  path_failed = false
  T = T + 200
  set_dest(jup_npc, tgt, "test")
  assert(uncrouch_until["gp_801"] and uncrouch_until["gp_801"].jup_fail_since == nil,
    "jupiter jup_fail_since must reset when path is not failed")

  -- 3e. Jupiter <= 80m: persistent path_failed (>=2000ms) switches to game_path for 30s (R36)
  path_failed = true
  reset_calls()
  set_dest(jup_npc, tgt, "test") -- t=0 fail
  assert(calls.pt[1] == 1)
  T = T + 2000
  reset_calls()
  set_dest(jup_npc, tgt, "test") -- t=+2000ms fail -> switch to game_path for 30s
  assert(calls.pt[1] == 2 and calls.gv[1] == 20,
    "jupiter persistent >=2000ms path_failed must switch to game_path even on same frame")
  T = T + 20000
  reset_calls()
  set_dest(jup_npc, tgt, "test")
  assert(calls.pt[1] == 2 and calls.gv[1] == 20,
    "jupiter must hold game_path during 30s jup_gp_until window")
  T = T + 11000 -- 31s after switch -> expired
  path_failed = false
  reset_calls()
  set_dest(jup_npc, tgt, "test")
  assert(calls.pt[1] == 1 and calls.lv[1] == 3885,
    "jupiter must return to level_path after 30s jup_gp_until expires")

  -- 3f. Universal anti-ping-pong on l10_radar: >=4m progress refreshes 20s level_path fallback
  lvl_name = "l10_radar"
  local rad_npc = mk_npc(802)
  npc_pos = make_vec(0, 0, 0)
  tgt_pos = make_vec(100, 0, 0)
  path_failed = true
  reset_calls()
  set_dest(rad_npc, tgt, "test") -- starts 2s game_path path_failed debounce
  assert(calls.pt[1] == 2)
  T = T + 2100
  reset_calls()
  set_dest(rad_npc, tgt, "test") -- triggers 20s level_path fallback at T, lp_best_d2 = 100^2
  assert(calls.pt[1] == 1)
  path_failed = false

  -- At +15s, close 5m toward target (x=5, dist=95m <= 100-4=96m) -> refreshes until_t to T+20000
  T = T + 15000
  npc_pos = make_vec(5, 0, 0)
  reset_calls()
  set_dest(rad_npc, tgt, "test")
  assert(calls.pt[1] == 1, "inside 20s fallback, making progress holds level_path")

  -- At +10s more (25s since original trigger, 10s since refresh) -> STILL level_path!
  T = T + 10000
  reset_calls()
  set_dest(rad_npc, tgt, "test")
  assert(calls.pt[1] == 1, "closing >=4m must refresh 20s fallback window past original 20s deadline")

  -- If path_failed=true while making progress, must NOT refresh until_t
  local exp_before = uncrouch_until["gp_802"].until_t
  T = T + 5000
  npc_pos = make_vec(20, 0, 0)
  path_failed = true
  set_dest(rad_npc, tgt, "test")
  assert(uncrouch_until["gp_802"].until_t == exp_before,
    "path_failed==true must not refresh anti-ping-pong until_t")

  -- Once 20s from last valid refresh expires without further progress -> resumes game_path & clears lp_best_d2
  path_failed = false
  T = exp_before + 1
  reset_calls()
  set_dest(rad_npc, tgt, "test")
  assert(calls.pt[1] == 2 and uncrouch_until["gp_802"].lp_best_d2 == nil,
    "after refreshed window expires, must resume game_path and clear lp_best_d2")
end)

-- ============================================================================
-- 4. sim_squad.set_target: reach_task_location reset & gw_order_* before offline update
-- ============================================================================
case("4_sim_squad_set_target_reach_reset_and_order_before_update", function()
  local T = 123456
  local objects = {}
  local db_tbl = { storage = {} }
  local seen_in_update = nil
  local save_state_fn = nil

  local env = {
    _VERSION = _VERSION,
    assert = assert, error = error, ipairs = ipairs, pairs = pairs, next = next,
    tonumber = tonumber, tostring = tostring, type = type, pcall = pcall,
    setmetatable = setmetatable, getmetatable = getmetatable,
    math = math, string = string, table = table, debug = debug,
    MAX_COUNT_ID_SIZE = 65535, MAX_U32_TYPE_SIZE = 4294967295,
    time_global = function() return T end,
    printf = function() end,
    gs = function(s) return s end,
    GetString = function(s) return s end,
    IsSmart = function(o) return type(o) == "table" and o.is_smart == true end,
    IsSquad = function(o) return type(o) == "table" and o.is_squad == true end,
    IsUniqSquad = function() return false end,
    IsLeaderSquad = function() return false end,
    alife_object = function(id) return objects[id] end,
    RegisterScriptCallback = function(name, f) if name == "save_state" then save_state_fn = f end end,
    SendScriptCallback = function() end,
    SIMBOARD = { smarts = {}, squads = {}, setup_squad_and_group = function() end },
    sim_brain = { actor_faction = "csky" },
    sim_tables = { registered_squads = { csky = {} }, factions = {}, ignore = {} },
    sim_smart = { already_captured_smarts = {} },
    sim_offline_control = { squads_by_level = {}, ocs_power_table = {}, specified_power_add = {} },
    sim_squad_scripted = { sim_squad_scripted = {} },
    gw_squad_roster = { count = function() return 3 end },
    gw_squad_reports = { order = function() end },
    gw_squad_combat = {
      last_combat_at = function() return 0 end,
      gathering = function() return false end,
      cancel_sector_watch = function() end,
    },
    gw_squad_hunt = { cancel_order = function() end },
    axr_companions = { companion_squads = {} },
    gm_actor_hunter = { isHuntersSquad = function() return false end, hunters_squads = {} },
    game_relations = { is_factions_enemies = function() return false end },
    game_graph = function() return { valid_vertex_id = function() return true end, vertex = function() return { level_id = function() return 1 end } end } end,
    game = { get_game_time = function() return {} end },
    simulation_objects = { get_sim_obj_registry = function() return { objects = objects } end },
    ini_file = function() return { r_bool_ex = function(_, _, _, d) return d end, r_float_ex = function() return nil end } end,
    utils = { debug = function() end },
    db = db_tbl,
    cse_alife_online_offline_group = {
      update = function(sq)
        seen_in_update = {
          gw_order_target = sq.gw_order_target,
          gw_order_target_name = sq.gw_order_target_name,
          gw_order_at = sq.gw_order_at,
          gw_order_hold_until = sq.gw_order_hold_until,
          gw_order_blocked_target = sq.gw_order_blocked_target,
        }
      end,
    },
  }
  env._G = env
  local fn = assert(loadfile("gamedata/scripts/sim_squad.script"))
  setfenv(fn, env)
  fn()

  local pending_orders = assert(find_upvalue(env.set_target, "pending_player_orders"))
  env.on_game_start()
  local order_max = assert(find_upvalue(save_state_fn, "ORDER_MAX_MS"))
  assert(order_max == 600000, "ORDER_MAX_MS must remain 600000")

  local smart_a = { id = 100, is_smart = true, b_registred = true, smart_alife_task = {}, owning_faction = "csky", position = make_vec(0, 0, 0),
    arrive_dist = 50, name = function() return "smart_a" end, on_reach_target = function() end }
  local smart_b = { id = 200, is_smart = true, b_registred = true, smart_alife_task = {}, owning_faction = "bandit", position = make_vec(300, 0, 0),
    arrive_dist = 50, name = function() return "smart_b" end, on_reach_target = function() end }
  objects[100], objects[200] = smart_a, smart_b

  -- 4a. Offline squad player_order sets gw_order_* and clears pending_player_orders BEFORE update()
  local off_sq = {
    id = 501, is_squad = true, online = false, current_action = 1,
    current_target_id = 100, smart_id = 100, position = make_vec(0, 0, 0),
    gw_order_hold_until = 999999, gw_order_blocked_target = 300,
    name = function() return "csky_off_501" end,
    section_name = function() return "csky_sim_squad_novice" end,
    get_squad_community = function() return "csky" end,
    squad_members = function() local i = 0; return function() i = i + 1; return i == 1 and { id = 5011 } or nil end end,
  }
  objects[5011] = { id = 5011 }
  pending_orders[501] = { target = 200, name = "csky_off_501", age = 10, loaded_at = 1 }

  local ok = env.set_target(off_sq, 200, true, "pda")
  assert(ok == true, "set_target must succeed for offline squad")
  assert(seen_in_update ~= nil, "cse_alife_online_offline_group.update must be called for offline squad")
  assert(seen_in_update.gw_order_target == 200 and seen_in_update.gw_order_target_name == "smart_b" and
      seen_in_update.gw_order_at == T and seen_in_update.gw_order_hold_until == nil and
      seen_in_update.gw_order_blocked_target == nil,
    "gw_order_target/name/at and hold/blocked clears must happen BEFORE cse_alife_online_offline_group.update")
  assert(pending_orders[501] == nil, "pending_player_orders must be cleared")

  -- 4b. Online squad clears reach_task.timer AND reach_task_location (timer, _diag_t, _diag_pos)
  local on_sq = {
    id = 502, is_squad = true, online = true, current_action = 1,
    current_target_id = 100, smart_id = 100, position = make_vec(0, 0, 0),
    name = function() return "csky_on_502" end,
    section_name = function() return "csky_sim_squad_novice" end,
    get_squad_community = function() return "csky" end,
    squad_members = function() local i = 0; return function() i = i + 1; return i == 1 and { id = 5021 } or nil end end,
  }
  objects[5021] = { id = 5021 }
  db_tbl.storage[5021] = {
    reach_task = { timer = 999 },
    reach_task_location = { timer = 888, _diag_t = 777, _diag_pos = make_vec(1, 2, 3) },
  }
  assert(env.set_target(on_sq, 200, true, "pda") == true)
  local mst = db_tbl.storage[5021]
  assert(mst._wake_order == true and mst.reach_task.timer == nil and
      mst.reach_task_location.timer == nil and mst.reach_task_location._diag_t == nil and
      mst.reach_task_location._diag_pos == nil,
    "set_target must clear mst.reach_task.timer and mst.reach_task_location timer/_diag_t/_diag_pos")
end)

-- ============================================================================
-- 5. Pure CRLF, OX+2 <= 198/200, and compile checks
-- ============================================================================
case("5_crlf_ox2_and_compile", function()
  local files = {
    { path = "gamedata/scripts/sim_combat_manager.script" },
    { path = "gamedata/scripts/xr_reach_task.script", expect_col0 = 29 },
    { path = "gamedata/scripts/sim_squad.script" },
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
  error(string.format("Round 15 tests: %d passed, %d failed", passed, failed))
end
print(string.format("ALL R15 ORDERS & REACH CHECKS PASSED (%d cases)", passed))

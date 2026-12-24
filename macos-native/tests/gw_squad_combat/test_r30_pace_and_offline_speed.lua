-- Round 30 regression tests: Online Job/March Pace (eliminate 1.1 m/s stroll)
-- & Offline Speed Parity (stalkers, zombied, 16 monster .ltx files)
--
-- Cases:
--   1. R30_1_move_mgr_default_reset_and_distance_rush
--   2. R30_2_xr_animpoint_distance_rush_hysteresis_and_guards
--   3. R30_3_xr_campfire_point_distance_rush_and_urgent
--   4. R30_4_xr_cover_sentry_distance_rush_and_urgent
--   5. R30_5_xr_reach_task_approach_nonsmart_danger_walk_and_col0
--   6. R30_6_post_load_and_online_switch_assigned_target_restore
--   7. R30_7_post_combat_idle_skips_ai_march_schemes
--   8. R30_8_creature_offline_speed_parity_and_crlf
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_r30_pace_and_offline_speed.lua < /dev/null

local passed = 0
local function case(name, fn)
  fn()
  passed = passed + 1
  print("PASS " .. name)
end

local function make_vec(x, y, z)
  local v = { x = x or 0, y = y or 0, z = z or 0 }
  function v:distance_to(o)
    local dx, dy, dz = self.x - (o.x or 0), self.y - (o.y or 0), self.z - (o.z or 0)
    return math.sqrt(dx * dx + dy * dy + dz * dz)
  end
  function v:distance_to_sqr(o)
    local dx, dy, dz = self.x - (o.x or 0), self.y - (o.y or 0), self.z - (o.z or 0)
    return dx * dx + dy * dy + dz * dz
  end
  function v:set(a, b, c)
    if type(a) == "table" then self.x, self.y, self.z = a.x or 0, a.y or 0, a.z or 0
    else self.x, self.y, self.z = a or 0, b or 0, c or 0 end
    return self
  end
  function v:normalize()
    local l = math.sqrt(self.x * self.x + self.y * self.y + self.z * self.z)
    if l > 0 then self.x, self.y, self.z = self.x / l, self.y / l, self.z / l end
    return self
  end
  return v
end

local function make_env(extra)
  local env = {
    _VERSION = _VERSION,
    assert = assert, error = error, ipairs = ipairs, pairs = pairs, next = next,
    tonumber = tonumber, tostring = tostring, type = type, pcall = pcall,
    setmetatable = setmetatable, getmetatable = getmetatable,
    rawequal = rawequal, select = select, unpack = unpack,
    math = math, string = string, table = table,
    vector = function() return make_vec(0, 0, 0) end,
    MAX_COUNT_ID_SIZE = 65535,
    MAX_U32_TYPE_SIZE = 4294967295,
    printf = function() end,
    RegisterScriptCallback = function() end,
    utils = {
      debug = function() end,
      to_str = tostring,
      vector_cmp = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end,
      send_to_nearest_accessible_vertex = function(_, v) return v end,
      level_vertex_position = function() return make_vec(0, 0, 0) end,
      parse_waypoint_data = function() return {}, {} end,
      stalker_at_waypoint = function() return false end,
    },
    alun_utils = { debug_write = function() end },
    db = { actor = {}, storage = {} },
    object = { idle = 0 },
    move = { stand = 0, walk = 1, run = 2, standing = 0, crouch = 1, line = 0 },
    anim = { free = 0, danger = 1, panic = 2 },
    look = { path_dir = 0, direction = 1, danger = 2 },
    game_object = { patrol_path = 1, level_path = 2, game_path = 3, alifeMovementTypeMask = 1 },
    clsid = { online_offline_group_s = 100 },
  }
  env.class = function(name)
    local c = {}
    c.__index = c
    setmetatable(c, {
      __call = function(cls, ...)
        local o = setmetatable({}, cls)
        if o.__init then o:__init(...) end
        return o
      end
    })
    env[name] = c
    return function() end
  end
  env.action_base = { initialize = function() end, execute = function() end, finalize = function() end }
  env.property_evaluator = { __init = function() end }
  env.super = function() end
  if extra then
    for k, v in pairs(extra) do env[k] = v end
  end
  env._G = env
  return env
end

local function load_script(path, env)
  local fn = assert(loadfile(path))
  setfenv(fn, env)
  fn()
  return env
end

local function find_upvalue(fn, target_name, seen, depth)
  seen, depth = seen or {}, depth or 0
  if type(fn) ~= "function" or seen[fn] or depth > 6 then return nil end
  seen[fn] = true
  for i = 1, 90 do
    local n, v = debug.getupvalue(fn, i)
    if not n then break end
    if n == target_name then return v end
    if type(v) == "function" then
      local found = find_upvalue(v, target_name, seen, depth + 1)
      if found ~= nil then return found end
    end
  end
  return nil
end

local function read_all(path)
  local fh = assert(io.open(path, "rb"))
  local s = fh:read("*a")
  fh:close()
  return s
end

-- ============================================================================
-- 1. move_mgr: default moving2/3 = "rush", reset() upgrades slow suggested,
--    update_movement_state() upgrades >12m and preserves 102b compat
-- ============================================================================
case("R30_1_move_mgr_default_reset_and_distance_rush", function()
  local tg = 10000
  local states = {}
  local urgent = false
  local npc_pos = make_vec(0, 0, 0)
  local npc_comm = "csky"
  local npc = {
    id = function() return 1001 end,
    position = function() return npc_pos end,
    level_vertex_id = function() return 10 end,
    character_community = function() return npc_comm end,
    set_callback = function() end,
    set_path_type = function() end,
    set_detail_path_type = function() end,
    set_patrol_path = function() end,
    patrol_path_make_inactual = function() end,
    set_desired_position = function() end,
    set_desired_direction = function() end,
    is_talking = function() return false end,
    accessible = function() return true end,
  }
  local env = make_env({
    time_global = function() return tg end,
    callback = { patrol_path_in_point = 1 },
    patrol = { next = 1, continue = 2, nearest = 3 },
    xr_logic = {
      parse_condlist = function(_, _, _, s) return s end,
      pick_section_from_condlist = function(_, _, c) return c end,
    },
    gw_squad_combat = { is_urgent = function() return urgent end },
    state_mgr = { set_state = function(_, s) states[#states + 1] = s end },
    db = { actor = {}, storage = { [1001] = { object = npc } } },
  })
  load_script("gamedata/scripts/move_mgr.script", env)
  local mm = env.move_mgr(npc)
  mm.state = 1
  mm.cur_state_moving = "patrol"
  mm.patrol_walk = {
    level_vertex_id = function() return 20 end,
    point = function() return make_vec(20, 0, 0) end, -- 20m away (> 12m)
  }
  mm.arrived_to_first_waypoint = function() return false end

  -- 1a. >12m human -> rush
  mm:update_movement_state()
  assert(states[#states] == "rush", "move_mgr >12m patrol must upgrade to rush, got " .. tostring(states[#states]))

  -- 1b. <=12m -> stays patrol
  npc_pos = make_vec(10, 0, 0)
  mm:update_movement_state()
  assert(states[#states] == "patrol", "move_mgr <=12m patrol must stay patrol, got " .. tostring(states[#states]))

  -- 1c. zombied stays patrol even at >12m
  npc_pos = make_vec(0, 0, 0)
  npc_comm = "zombied"
  mm:update_movement_state()
  assert(states[#states] == "patrol", "move_mgr zombied >12m must stay patrol, got " .. tostring(states[#states]))

  -- 1d. 102b compat: mock patrol_walk without :point stays patrol
  npc_comm = "csky"
  mm.patrol_walk = { level_vertex_id = function() return 20 end }
  mm:update_movement_state()
  assert(states[#states] == "patrol", "move_mgr without patrol_walk:point must stay patrol, got " .. tostring(states[#states]))

  -- 1e. urgent always overrides to assault
  urgent = true
  mm:update_movement_state()
  assert(states[#states] == "assault", "move_mgr urgent must use assault, got " .. tostring(states[#states]))

  -- 1f. default_state_moving2/3 upvalues are "rush"; reset() upgrades slow suggested moving & keeps explicit sneak
  assert(find_upvalue(env.move_mgr.reset, "default_state_moving2") == "rush", "default_state_moving2 must be rush")
  assert(find_upvalue(env.move_mgr.reset, "default_state_moving3") == "rush", "default_state_moving3 must be rush")
  mm.object = npc
  mm.validate_paths = function() end
  mm.reset_scheme = function() end
  mm.update_movement_state = function() end
  env.patrol = function() return { count = function() return 1 end, flags = function() return { get = function() return 0 end } end, point = function() return make_vec(0,0,0) end, level_vertex_id = function() return 20 end, name = function() return "p" end } end
  env.patrol = setmetatable({ next = 1, continue = 2, nearest = 3 }, {
    __call = function()
      return { count = function() return 1 end, level_vertex_id = function() return 20 end, point = function() return make_vec(20,0,0) end }
    end
  })
  mm.setup_movement_postpone = false
  mm.reset(mm, "wp", { [0] = {} }, nil, nil, nil, { moving = "patrol" })
  assert(mm.default_state_moving1 == "patrol" and mm.default_state_moving2 == "rush" and mm.default_state_moving3 == "rush",
    "reset() with moving='patrol' must keep moving1=patrol and upgrade moving2/3=rush")
  mm.reset(mm, "wp", { [0] = {} }, nil, nil, nil, { moving = "sneak" })
  assert(mm.default_state_moving1 == "sneak" and mm.default_state_moving2 == "sneak" and mm.default_state_moving3 == "sneak",
    "reset() with moving='sneak' must preserve sneak across all tiers")
end)

-- ============================================================================
-- 2. xr_animpoint: >12m -> "rush" with 12/8m hysteresis, zombied skipped, urgent -> "assault"
-- ============================================================================
case("R30_2_xr_animpoint_distance_rush_hysteresis_and_guards", function()
  local states = {}
  local urgent = false
  local npc_pos = make_vec(0, 0, 0)
  local npc_comm = "csky"
  local npc = {
    id = function() return 2001 end,
    name = function() return "ap_npc" end,
    position = function() return npc_pos end,
    level_vertex_id = function() return 10 end,
    character_community = function() return npc_comm end,
    set_dest_level_vertex_id = function() end,
    set_path_type = function() end,
    is_talking = function() return false end,
  }
  local env = make_env({
    time_global = function() return 20000 end,
    isValidVertex = function() return true end,
    xr_logic = { pick_section_from_condlist = function() return "walk" end },
    gw_squad_combat = { is_urgent = function() return urgent end },
    state_mgr = { set_state = function(_, s) states[#states + 1] = s end },
  })
  load_script("gamedata/scripts/xr_animpoint.script", env)
  local st = {
    reach_movement = "walk",
    reach_distance = 1.0,
    animpoint = { position_vertex = 99, vertex_position = make_vec(20, 0, 0), look_position = make_vec(21, 0, 0) },
  }
  local act = env.action_reach_animpoint(npc, "ap_act", st)
  act.object = npc
  act.st = st
  -- Mock check_position_reached etc. by calling execute directly
  act:execute()
  assert(states[#states] == "rush" and st.__ap_far_run == true, "animpoint 20m away must rush")
  -- Hysteresis holds at 10m (between 8m and 12m)
  npc_pos = make_vec(10, 0, 0)
  act:execute()
  assert(states[#states] == "rush" and st.__ap_far_run == true, "animpoint 10m away must hold rush via hysteresis")
  -- Clears at <= 8m
  npc_pos = make_vec(13, 0, 0) -- 7m away
  act:execute()
  assert(states[#states] == "walk" and st.__ap_far_run == nil, "animpoint 7m away must drop back to walk")
  -- Zombied stays walk even at 20m
  npc_pos = make_vec(0, 0, 0)
  npc_comm = "zombied"
  act:execute()
  assert(states[#states] == "walk", "animpoint zombied 20m away must stay walk")
  -- Urgent -> assault
  npc_comm = "csky"
  urgent = true
  act:execute()
  assert(states[#states] == "assault", "animpoint urgent must use assault")
  -- Finalize clears __ap_far_run
  urgent = false
  act:execute()
  assert(st.__ap_far_run == true)
  act:finalize()
  assert(st.__ap_far_run == nil, "animpoint finalize must clear __ap_far_run")
end)

-- ============================================================================
-- 3. xr_campfire_point: >12m -> "rush", <=12m -> "patrol", urgent -> "assault"
-- ============================================================================
case("R30_3_xr_campfire_point_distance_rush_and_urgent", function()
  local states = {}
  local urgent = false
  local npc_pos = make_vec(0, 0, 0)
  local npc_comm = "csky"
  local npc = {
    id = function() return 3001 end,
    position = function() return npc_pos end,
    level_vertex_id = function() return 10 end,
    path_type = function() return 2 end,
    set_path_type = function() end,
    character_community = function() return npc_comm end,
  }
  local env = make_env({
    time_global = function() return 30000 end,
    utils = {
      send_to_nearest_accessible_vertex = function(_, v) return v end,
      level_vertex_position = function() return make_vec(20, 0, 0) end,
    },
    xr_logic = { pick_section_from_condlist = function() return "patrol" end },
    gw_squad_combat = { is_urgent = function() return urgent end },
    state_mgr = { set_state = function(_, s) states[#states + 1] = s end },
  })
  load_script("gamedata/scripts/xr_campfire_point.script", env)
  local st = { vid = 55, reach_movement = "patrol" }
  local act = env.action_point_campfire(npc, "cp_act", st)
  act.object = npc
  act.st = st
  act:execute()
  assert(states[#states] == "rush", "campfire 20m away must rush, got " .. tostring(states[#states]))
  npc_pos = make_vec(12, 0, 0) -- 8m away
  act:execute()
  assert(states[#states] == "patrol", "campfire 8m away must patrol, got " .. tostring(states[#states]))
  npc_pos = make_vec(0, 0, 0)
  npc_comm = "zombied"
  act:execute()
  assert(states[#states] == "patrol", "campfire zombied must patrol")
  npc_comm = "csky"
  urgent = true
  act:execute()
  assert(states[#states] == "assault", "campfire urgent must assault")
end)

-- ============================================================================
-- 4. xr_cover: sentry >12m -> "rush", <=12m -> "patrol", urgent -> "assault"
-- ============================================================================
case("R30_4_xr_cover_sentry_distance_rush_and_urgent", function()
  local states = {}
  local urgent = false
  local npc_pos = make_vec(0, 0, 0)
  local npc_comm = "csky"
  local npc = {
    id = function() return 4001 end,
    name = function() return "cov_npc" end,
    position = function() return npc_pos end,
    level_vertex_id = function() return 10 end,
    set_path_type = function() end,
    set_dest_level_vertex_id = function() end,
    character_community = function() return npc_comm end,
  }
  local env = make_env({
    time_global = function() return 40000 end,
    utils = { level_vertex_position = function() return make_vec(20, 0, 0) end },
    xr_logic = { is_active = function() return true end, pick_section_from_condlist = function() return "hide_na" end },
    gw_squad_combat = {
      sentry_post = function() return 999, make_vec(20, 1, 50) end,
      is_urgent = function() return urgent end,
    },
    state_mgr = { set_state = function(_, s) states[#states + 1] = s end },
  })
  load_script("gamedata/scripts/xr_cover.script", env)
  local ac = env.action_cover(npc, "ac_r30", { sector = 1, sectors = 2, radius_min = 4, radius_max = 8 })
  ac.object = npc
  ac.base_point = 10
  assert(ac:sentry_post() == true)
  assert(states[#states] == "rush", "sentry_post 20m away must rush, got " .. tostring(states[#states]))
  ac:execute()
  assert(states[#states] == "rush", "cover execute 20m away must rush, got " .. tostring(states[#states]))
  npc_pos = make_vec(12, 0, 0) -- 8m away
  ac:execute()
  assert(states[#states] == "patrol", "cover execute 8m away must patrol, got " .. tostring(states[#states]))
  npc_pos = make_vec(0, 0, 0)
  urgent = true
  ac:sentry_post()
  assert(states[#states] == "assault", "sentry_post urgent must assault")
  ac:execute()
  assert(states[#states] == "assault", "cover execute urgent must assault")
end)

-- ============================================================================
-- 5. xr_reach_task: approach skips walk brake for player_ordered (<=45m),
--    non-smart squad target ignores stale rush_to_target==false,
--    actor target uses attack_pace, march_lag walk uses anim.danger, col0==29
-- ============================================================================
case("R30_5_xr_reach_task_approach_nonsmart_danger_walk_and_col0", function()
  local src = read_all("gamedata/scripts/xr_reach_task.script")
  local col0 = 0
  for ln in src:gmatch("([^\r\n]+)") do
    if ln:match("^local%s+function%s+[%a_]") or ln:match("^local%s+[%a_]") then
      col0 = col0 + 1
    end
  end
  assert(col0 == 29, "xr_reach_task.script col0 must stay 29, got " .. tostring(col0))

  local T = 50000
  local target_obj
  local approach_ret = nil
  local objs = {}
  local function mk_npc(id, z)
    local n = { _id = id, pos = make_vec(0, 0, z), mv = 2, body = 0, mental = 0 }
    function n:id() return self._id end
    function n:name() return "r30_n_" .. self._id end
    function n:position() return self.pos end
    function n:direction() return make_vec(0, 0, 1) end
    function n:level_vertex_id() return 100 + self._id end
    function n:game_vertex_id() return 1 end
    function n:alive() return true end
    function n:is_talking() return false end
    function n:character_community() return "csky" end
    function n:accessible() return true end
    function n:set_desired_position() end
    function n:set_desired_direction() end
    function n:set_path_type() end
    function n:set_dest_level_vertex_id() end
    function n:set_sight() end
    function n:set_body_state(b) self.body = b end
    function n:set_movement_type(m) self.mv = m end
    function n:set_mental_state(m) self.mental = m end
    function n:movement_type() return self.mv end
    function n:target_movement_type() return self.mv end
    function n:mental_state() return self.mental end
    function n:active_item() return nil end
    function n:best_weapon() return nil end
    objs[id] = n
    return n
  end
  local cmd = mk_npc(1, 0)
  local mate = mk_npc(2, -22) -- 22m behind (>16m LAG.min, <=26m stand threshold -> lag == "walk")
  local sq = {
    id = 500, current_action = 0, assigned_target_id = 900,
    gw_order_target = 900, rush_to_target = false,
    commander_id = function() return 1 end,
    get_squad_community = function() return "csky" end,
    get_script_target = function() return nil end,
    npc_count = function() return 2 end,
    squad_members = function()
      local t, i = { { id = 1 }, { id = 2 } }, 0
      return function() i = i + 1; return t[i] end
    end,
    position = make_vec(0, 0, 0),
  }
  local db_tbl = { actor = {}, storage = { [1] = { object = cmd }, [2] = { object = mate } } }
  local env = make_env({
    time_global = function() return T end,
    character_community = function() return "csky" end,
    alife = function() return { object = function(_, id) return id == 900 and target_obj or nil end } end,
    alife_object = function(id) return id == 900 and target_obj or nil end,
    simulation_objects = { get_sim_obj_registry = function() return { objects = { [900] = target_obj } } end },
    game_graph = function() return { valid_vertex_id = function() return true end, vertex = function() return { level_id = function() return 1 end } end } end,
    level = { name = function() return "l12_stancia" end, vertex_id = function() return 500 end, vertex_in_direction = function() return 500 end },
    game_relations = { is_factions_enemies = function(a, b) return a ~= b end, is_factions_friends = function() return false end },
    IsSmart = function(o) return o and o.is_smart == true end,
    IsSquad = function(o) return o and o.is_squad == true end,
    IsWounded = function() return false end,
    xr_conditions = { surge_started = function() return false end },
    gw_squad_combat = {
      approach_commander = function() return approach_ret end,
      recent_contact = function() return false end,
      on_ladder_now = function() return nil end,
      combat_active = function() return false end,
    },
    db = db_tbl,
  })
  load_script("gamedata/scripts/xr_reach_task.script", env)
  local act = env.action_reach_task_location("rt", {})
  act.object = cmd
  act.st = {}

  -- 5a. approach (advance) with player_ordered & 30m tail (<=45m) stays move.run
  target_obj = {
    id = 900, is_smart = true, owning_faction = "bandit",
    position = make_vec(0, 0, 80),
    get_location = function() return make_vec(0, 0, 80), 500, 1 end,
    clsid = function() return 1 end,
  }
  approach_ret = { phase = "advance", crouch = false, dir = make_vec(0, 0, 1), vid = 500 }
  act:commander_execute(sq)
  assert(cmd.mv == env.move.run, "player_ordered approach advance <=45m must stay move.run, got " .. tostring(cmd.mv))

  -- 5b. approach (advance) without player_ordered slows to move.walk
  sq.gw_order_target = nil
  T = T + 5000
  act:commander_execute(sq)
  assert(cmd.mv == env.move.walk, "non-player-ordered approach advance must slow to move.walk")

  -- 5c. march_lag walk uses anim.danger (1.8 m/s) instead of anim.free (1.1 m/s)
  approach_ret = nil
  T = T + 5000
  act:commander_execute(sq)
  assert(cmd.mv == env.move.walk and cmd.mental == env.anim.danger,
    "march_lag walk must set anim.danger (1.8 m/s), got mv=" .. tostring(cmd.mv) .. " mental=" .. tostring(cmd.mental))

  -- 5d. non-smart squad target ignores stale rush_to_target == false
  mate.pos = make_vec(0, 0, -2) -- no lag
  sq.rush_to_target = false
  target_obj = {
    id = 900, is_squad = true, position = make_vec(0, 0, 150),
    get_location = function() return make_vec(0, 0, 150), 500, 1 end,
    clsid = function() return env.clsid.online_offline_group_s end,
  }
  T = T + 5000
  act:commander_execute(sq)
  assert(cmd.mv == env.move.run, "squad target must run even when squad.rush_to_target==false")

  -- 5e. actor target (non-smart, non-squad) uses attack_pace (move.run), not 1.1 m/s stroll
  sq.rush_to_target = nil
  target_obj = {
    id = 900, position = make_vec(0, 0, 150),
    get_location = function() return make_vec(0, 0, 150), 500, 1 end,
    clsid = function() return 777 end,
  }
  T = T + 5000
  act:commander_execute(sq)
  assert(cmd.mv == env.move.run, "non-smart human target must run via attack_pace, got " .. tostring(cmd.mv))
end)

-- ============================================================================
-- 6. sim_squad_scripted.init_squad_on_load & sim_squad.squad_on_switched_to_online
--    restore assigned_target_id immediately
-- ============================================================================
case("R30_6_post_load_and_online_switch_assigned_target_restore", function()
  local sss_src = read_all("gamedata/scripts/sim_squad_scripted.script")
  assert(sss_src:find("self.assigned_target_id = self.assigned_target_id or self.current_target_id or self.latest_target_id", 1, true),
    "sim_squad_scripted:init_squad_on_load must restore assigned_target_id")

  local ss_src = read_all("gamedata/scripts/sim_squad.script")
  local sw_pos = ss_src:find("local function squad_on_switched_to_online", 1, true)
  assert(sw_pos, "squad_on_switched_to_online missing")
  local sw_slice = ss_src:sub(sw_pos, sw_pos + 450)
  assert(sw_slice:find("squad.assigned_target_id == nil and (squad.current_target_id or squad.latest_target_id)", 1, true),
    "squad_on_switched_to_online must restore assigned_target_id when nil")

  -- Execute init_squad_on_load directly via mock env
  local env = make_env({
    sim_board = { get_sim_board = function() return { assign_squad_to_smart = function() end } end },
  })
  env.cse_alife_online_offline_group = {}
  local chunk = assert(loadstring(sss_src:match("(function sim_squad_scripted:init_squad_on_load%(%).-\r?\nend)"), "init_squad_on_load"))
  env.sim_squad_scripted = {}
  setfenv(chunk, env)
  chunk()
  local sq1 = { smart_id = 10, current_target_id = 42, latest_target_id = 99, set_squad_sympathy = function() end }
  env.sim_squad_scripted.init_squad_on_load(sq1)
  assert(sq1.assigned_target_id == 42, "init_squad_on_load must prefer current_target_id")
  local sq2 = { smart_id = 10, current_target_id = nil, latest_target_id = 99, set_squad_sympathy = function() end }
  env.sim_squad_scripted.init_squad_on_load(sq2)
  assert(sq2.assigned_target_id == 99, "init_squad_on_load must fall back to latest_target_id")
end)

-- ============================================================================
-- 7. post_combat_idle: skips 20-25s stroll for transit_march_active & assault_march_active
-- ============================================================================
case("R30_7_post_combat_idle_skips_ai_march_schemes", function()
  local tg = 70000
  local flags = { order = false, transit = false, assault = false }
  local best_e = nil
  local npc = {
    id = function() return 7001 end,
    alive = function() return true end,
    best_enemy = function() return best_e end,
    has_info = function() return false end,
  }
  local env = make_env({
    time_global = function() return tg end,
    get_console = function() return nil end,
    xr_danger = { has_danger = function() return false end },
    xr_conditions = { surge_started = function() return false end },
    IsWounded = function() return false end,
    gw_squad_combat = {
      player_order_active = function() return flags.order end,
      transit_march_active = function() return flags.transit end,
      assault_march_active = function() return flags.assault end,
      combat_active = function() return false end,
    },
    db = { storage = { [7001] = { active_scheme = "reach_task" } } },
  })
  load_script("gamedata/scripts/post_combat_idle.script", env)
  local st = {}
  local ev = env.evaluator_combat_enemy(st, "pci_r30")
  ev.object = npc

  -- Combat clears timer, then idle non-marching NPC arms post_combat_idle
  st.timer = nil
  assert(ev:evaluate() == true and st.timer ~= nil, "idle non-marching NPC must arm post_combat_idle")

  -- transit_march_active disarms immediately to 0 (not nil)
  tg = tg + 500
  flags.transit = true
  assert(ev:evaluate() == false and st.timer == 0, "transit_march_active must disarm post_combat_idle to 0")

  -- Peaceful march ending must NOT trigger fake post_combat_idle
  tg = tg + 500
  flags.transit = false
  assert(ev:evaluate() == false and st.timer == 0, "ending transit_march must not trigger fake post_combat_idle")

  -- Real combat still arms and triggers post_combat_idle
  best_e = { id = function() return 7099 end }
  tg = tg + 500
  assert(ev:evaluate() == true and st.timer == nil, "real combat must arm timer = nil")
  best_e = nil
  tg = tg + 500
  assert(ev:evaluate() == true and st.timer ~= nil and st.timer > tg, "idle after real combat must arm post_combat_idle")

  -- assault_march_active disarms immediately to 0 (not nil)
  tg = tg + 500
  flags.assault = true
  assert(ev:evaluate() == false and st.timer == 0, "assault_march_active must disarm post_combat_idle to 0")

  -- Peaceful assault march ending must NOT trigger fake post_combat_idle
  tg = tg + 500
  flags.assault = false
  assert(ev:evaluate() == false and st.timer == 0, "ending assault_march must not trigger fake post_combat_idle")
end)

-- ============================================================================
-- 8. Creature .ltx offline speed parity & pure CRLF on all 26 R30 files
-- ============================================================================
case("R30_8_creature_offline_speed_parity_and_crlf", function()
  local expected_ltx = {
    ["gamedata/configs/creatures/m_stalker.ltx"] = { 1.65 },
    ["gamedata/configs/creatures/m_stalker_zombied.ltx"] = { 0.85 },
    ["gamedata/configs/creatures/m_dog.ltx"] = { 2.0 },
    ["gamedata/configs/creatures/m_pseudodog.ltx"] = { 2.0 },
    ["gamedata/configs/creatures/m_bloodsucker.ltx"] = { 2.0 },
    ["gamedata/configs/creatures/m_chimera.ltx"] = { 2.0 },
    ["gamedata/configs/creatures/m_snork.ltx"] = { 2.0 },
    ["gamedata/configs/creatures/m_boar.ltx"] = { 2.0 },
    ["gamedata/configs/creatures/m_poltergeist.ltx"] = { 2.0 },
    ["gamedata/configs/creatures/m_flesh.ltx"] = { 1.6 },
    ["gamedata/configs/creatures/m_controller.ltx"] = { 1.6 },
    ["gamedata/configs/creatures/m_burer.ltx"] = { 1.6 },
    ["gamedata/configs/creatures/m_giant.ltx"] = { 1.6 },
    ["gamedata/configs/creatures/m_borya.ltx"] = { 1.6 },
    ["gamedata/configs/creatures/m_tushkano.ltx"] = { 1.6 },
    ["gamedata/configs/creatures/m_rat.ltx"] = { 1.6 },
    ["gamedata/configs/creatures/m_fracture.ltx"] = { 1.8 },
    ["gamedata/configs/creatures/m_zombie.ltx"] = { 1.0, 1.0 },
  }
  for path, vals in pairs(expected_ltx) do
    local s = read_all(path)
    local found = {}
    for v in s:gmatch("\r\ncurrent_level_going_speed%s*=%s*([%d%.]+)") do
      found[#found + 1] = tonumber(v)
    end
    assert(#found == #vals, path .. ": expected " .. #vals .. " current_level_going_speed entries, got " .. #found)
    for i, exp in ipairs(vals) do
      assert(found[i] == exp, path .. "[" .. i .. "]: expected " .. exp .. ", got " .. tostring(found[i]))
      assert(found[i] <= 2.0, path .. ": must be <= 2.0")
    end
  end
  local z = read_all("gamedata/configs/creatures/m_stalker_zombied.ltx")
  assert(tonumber(z:match("\r\ngoing_speed%s*=%s*([%d%.]+)")) == 1.5, "m_stalker_zombied.ltx going_speed must be 1.5")

  -- Pure CRLF check on all 26 modified files
  local all_files = {
    "gamedata/scripts/move_mgr.script",
    "gamedata/scripts/xr_animpoint.script",
    "gamedata/scripts/xr_campfire_point.script",
    "gamedata/scripts/xr_cover.script",
    "gamedata/scripts/xr_reach_task.script",
    "gamedata/scripts/sim_squad_scripted.script",
    "gamedata/scripts/sim_squad.script",
    "gamedata/scripts/post_combat_idle.script",
  }
  for p in pairs(expected_ltx) do all_files[#all_files + 1] = p end
  for _, p in ipairs(all_files) do
    local s = read_all(p)
    local _, crlf = s:gsub("\r\n", "")
    local _, lf = s:gsub("\n", "")
    local _, cr = s:gsub("\r", "")
    assert(lf == crlf and cr == crlf, p .. ": non-CRLF line endings detected")
  end
end)

print("ALL " .. passed .. " R30 TESTS PASSED")

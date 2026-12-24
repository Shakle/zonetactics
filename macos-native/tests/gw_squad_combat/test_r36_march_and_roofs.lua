-- Round 36 regression tests: March Oscillation, Cross-Map Yield Bug, and Sheer-Island Roof Defense-in-Depth
-- Covers all R36 Lua fixes across the 4 owned scripts:
--   1. xr_reach_task.script: LAG.level_path_levels tightened caps (<=80m flat, <=45m elev_split),
--      l11_hospital preserved, forced level_path target-progress stall (4s intermittent fail, 2s continuous -> 30s game_path)
--   2. xr_reach_task.script: self-locking until_t expiry trap (5s gp_retry_until cooldown),
--      >=2000ms game_path-only path_failed debounce, initialize/finalize/target-change gp_<id> & detour resets
--   3. xr_reach_task.script: check_stall_detour blocks game_path and far (>15m) path_failed detours (allows near <=15m),
--      get_npc_command anchors followers near cmd_lvid when commander path_failed or physically move.stand
--   4. sim_squad_scripted.script: never calls set_dest_level_vertex_id(cur_lv) on game_path or active reach_task march
--   5. gw_squad_combat.script: crowd_steer_vid clears/bails on is_builded_path_failed() and never falls back to npc:direction()
--   6. gw_squad_combat.script: ladder_pass checks proximity BEFORE track_busy/until_at; request_yield_target 8m/4m hard cap
--   7. gw_squad_combat.script: can_control_fighter unlocks real_sniper sole survivor or <=35m blind >15s;
--      far_goal / assign_assault pick accessible 3D LOS vantage vertex against sheer-island rooftop target
--   8. gulag_general.script: skips sheer-island jobs in load_job (preserving later reachable indices & sentry fill),
--      rejects sheer jobs in preconditions with safe fallback when no non-sheer jobs exist
--   9. Static invariants across all 4 modified scripts (CRLF, compile, exact col0, OX+2 limits, debug = true)
--
-- Usage:
--   SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/test_r36_march_and_roofs.lua < /dev/null

arg = arg or {}
arg[1] = arg[1] or "gamedata/scripts/gw_squad_combat.script"
arg[2] = arg[2] or "gamedata/configs/ai_tweaks/gw_squad_combat.ltx"
local base_dir = (arg[0] and arg[0]:match("^(.*/)")) or "macos-native/tests/gw_squad_combat/"

local orig_getenv = os.getenv
if orig_getenv("SIM_SMART_COVER") ~= "1" then
  os.getenv = function(k)
    if k == "SIM_SMART_COVER" then return "1" end
    return orig_getenv(k)
  end
end
dofile(orig_getenv("FIXTURE") or (base_dir .. "sim_dynamics.lua"))
os.getenv = orig_getenv

local F = assert(GW_COMBAT_FIXTURE, "GW_COMBAT_FIXTURE missing")
local M, Q, SC, N = F.M, F.Q, F.SC, F.N

local passed = 0
local function case(name, fn)
  fn()
  passed = passed + 1
  print("PASS " .. name)
end

local function find_upvalue(fn, want, seen, depth)
  seen, depth = seen or {}, depth or 0
  if (type(fn) ~= "function" and type(fn) ~= "table") or seen[fn] or depth > 6 then return nil end
  seen[fn] = true
  if type(fn) == "function" then
    for i = 1, 256 do
      local k, v = debug.getupvalue(fn, i)
      if not k then break end
      if k == want then return v end
      if type(v) == "function" or type(v) == "table" then
        local nested = find_upvalue(v, want, seen, depth + 1)
        if nested ~= nil then return nested end
      end
    end
  else
    for _, v in pairs(fn) do
      if type(v) == "function" or type(v) == "table" then
        local nested = find_upvalue(v, want, seen, depth + 1)
        if nested ~= nil then return nested end
      end
    end
  end
  return nil
end

local Vec = {}
Vec.__index = Vec
local function make_vec(x, y, z)
  return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, Vec)
end
function Vec:set(a, b, c)
  if type(a) == "table" then
    self.x, self.y, self.z = a.x or 0, a.y or 0, a.z or 0
  else
    self.x, self.y, self.z = a or 0, b or 0, c or 0
  end
  return self
end
function Vec:sub(a, b)
  if b then
    self.x, self.y, self.z = a.x - b.x, a.y - b.y, a.z - b.z
    return self
  end
  return make_vec(self.x - a.x, self.y - a.y, self.z - a.z)
end
function Vec:add(o) return make_vec(self.x + o.x, self.y + o.y, self.z + o.z) end
function Vec:mul(k) return make_vec(self.x * k, self.y * k, self.z * k) end
function Vec:magnitude() return math.sqrt(self.x * self.x + self.y * self.y + self.z * self.z) end
function Vec:normalize()
  local m = self:magnitude()
  if m > 1e-8 then self.x, self.y, self.z = self.x / m, self.y / m, self.z / m end
  return self
end
function Vec:distance_to_sqr(o)
  local dx, dy, dz = self.x - (o.x or 0), self.y - (o.y or 0), self.z - (o.z or 0)
  return dx * dx + dy * dy + dz * dz
end
function Vec:distance_to(o) return math.sqrt(self:distance_to_sqr(o)) end

local function make_class_fn(env_ref)
  return function(cname)
    local cls = {}
    cls.__index = cls
    cls.__name = cname
    local mt = {
      __call = function(t, ...)
        local inst = setmetatable({}, t)
        if t.__init then t.__init(inst, ...) end
        return inst
      end,
    }
    setmetatable(cls, mt)
    env_ref[cname] = cls
    return function(parent) if parent then mt.__index = parent end; return cls end
  end
end

local function load_script(path, env)
  local chunk, err = loadfile(path)
  assert(chunk, "loadfile failed for " .. path .. ": " .. tostring(err))
  setfenv(chunk, env)
  chunk()
  return env
end

local function build_reach_env()
  local state = {
    now = 100000,
    lvl_name = "l12_stancia_2",
    npc_lvl = 1,
    tgt_lvl = 1,
    path_failed = false,
    nav_direct_val = false,
    vpos_map = {},
    objects = {},
    db_storage = {},
    in_dir_fn = nil,
    cell_width = 4,
  }
  local env
  env = {
    _VERSION = _VERSION,
    assert = assert, error = error, ipairs = ipairs, pairs = pairs, next = next,
    tonumber = tonumber, tostring = tostring, type = type, pcall = pcall,
    setmetatable = setmetatable, getmetatable = getmetatable, rawget = rawget, rawset = rawset,
    math = math, string = string, table = table, debug = debug,
    super = function() end,
    MAX_U32_TYPE_SIZE = 4294967295, MAX_COUNT_ID_SIZE = 65535,
    time_global = function() return state.now end,
    printf = function() end,
    vector = function() return make_vec(0, 0, 0) end,
    vector_cross = function() return make_vec(0, 1, 0) end,
    vector_rotate_y = function(v, deg)
      local rad = (deg or 0) * math.pi / 180
      local c, s = math.cos(rad), math.sin(rad)
      return make_vec((v.x or 0) * c - (v.z or 0) * s, v.y or 0, (v.x or 0) * s + (v.z or 0) * c)
    end,
    yaw_degree = function(a, b)
      local dot = (a.x or 0) * (b.x or 0) + (a.z or 0) * (b.z or 0)
      local ma = math.sqrt((a.x or 0) ^ 2 + (a.z or 0) ^ 2)
      local mb = math.sqrt((b.x or 0) ^ 2 + (b.z or 0) ^ 2)
      if ma < 1e-6 or mb < 1e-6 then return 0 end
      local c = math.max(-1, math.min(1, dot / (ma * mb)))
      return math.deg(math.acos(c))
    end,
    property_evaluator = {},
    action_base = { initialize = function() end, execute = function() end, finalize = function() end },
    stalker_ids = {
      action_alife_planner = 1, property_alife = 2,
      property_smart_terrain_task = 3, action_smart_terrain_task = 4,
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
    game_relations = {
      is_factions_friends = function(a, b) return a == b end,
      is_factions_enemies = function(a, b) return a ~= b and a ~= "none" and b ~= "none" end,
    },
    xr_conditions = { surge_started = function() return false end },
    db = { storage = state.db_storage },
    alife = function() return { object = function(_, id) return state.objects[id] end } end,
    alife_object = function(id) return state.objects[id] end,
    simulation_objects = { get_sim_obj_registry = function() return { objects = state.objects } end },
    game_graph = function()
      return {
        valid_vertex_id = function(_, gv) return gv ~= nil and gv >= 1 end,
        vertex = function(_, gv)
          return { level_id = function() return (gv == 20 or gv == 21) and state.tgt_lvl or state.npc_lvl end }
        end,
      }
    end,
    level = {
      name = function() return state.lvl_name end,
      valid_vertex = function(v) return v ~= nil and v < 4294967295 end,
      vertex_in_direction = function(vid, dir, dist)
        if state.in_dir_fn then return state.in_dir_fn(vid, dir, dist) end
        return 4294967295
      end,
      vertex_position = function(v) return state.vpos_map[v] or make_vec(0, 0, 0) end,
      object_by_id = function(id) return state.db_storage[id] and state.db_storage[id].object or nil end,
    },
    utils = {
      vector_cmp = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end,
      level_vertex_position = function(v) return state.vpos_map[v] or make_vec(0, 0, 0) end,
      send_to_nearest_accessible_vertex = function(npc, v) npc._sent_vid = v; return v end,
    },
    gw_squad_combat = {
      on_ladder_now = function() return nil end,
      nav_confined = function() return false end,
      nav_cell_width = function() return state.cell_width end,
      nav_check_yield = function() return nil end,
      nav_request_yield = function() return false end,
      nav_crowd_steer = function() return nil end,
      nav_ladder_pass = function() return nil, nil, false end,
      nav_direct = function() return state.nav_direct_val end,
      origin_departing = function() return false end,
      fighting_now = function() return false end,
      approach_commander = function() return nil end,
      approach_slot = function() return nil end,
      march_evade_info = function() return nil end,
      recent_contact = function() return false end,
      combat_active = function() return false end,
    },
  }
  env._G = env
  env.class = make_class_fn(env)
  load_script("gamedata/scripts/xr_reach_task.script", env)

  local function make_npc(id, lv, pos, sq)
    local n = {
      _id = id, _lv = lv or 100, _pos = pos or make_vec(0, 0, 0), _sq = sq,
      _gv = 10, _pt = env.game_object.game_path, _mv = env.move.run, _tmv = env.move.run,
      _dir = make_vec(1, 0, 0), _sent_vid = nil, _dest_gv = nil, _path_failed = nil,
      _loc_vid = nil,
    }
    function n:id() return self._id end
    function n:name() return "r36_npc_" .. self._id end
    function n:alive() return true end
    function n:position() return self._pos end
    function n:direction() return self._dir end
    function n:level_vertex_id() return self._lv end
    function n:game_vertex_id() return self._gv end
    function n:accessible() return true end
    function n:is_talking() return false end
    function n:movement_type() return self._mv end
    function n:target_movement_type() return self._tmv end
    function n:set_movement_type(m) self._mv = m; self._tmv = m end
    function n:set_movement_selection_type() end
    function n:set_mental_state() end
    function n:mental_state() return env.anim.free end
    function n:set_body_state() end
    function n:path_type() return self._pt end
    function n:set_path_type(p) self._pt = p end
    function n:set_desired_position() end
    function n:set_desired_direction() end
    function n:set_sight() end
    function n:set_detail_path_type() end
    function n:inactualize_patrol_path() end
    function n:set_dest_game_vertex_id(g) self._dest_gv = g end
    function n:set_dest_level_vertex_id(v) self._sent_vid = v end
    function n:is_builded_path_failed()
      if self._path_failed ~= nil then return self._path_failed end
      return state.path_failed
    end
    function n:location_on_path(_, out)
      local lv_ret = self._loc_vid or self._lv
      if out and state.vpos_map[lv_ret] then out:set(state.vpos_map[lv_ret]) end
      return lv_ret
    end
    function n:best_weapon() return nil end
    function n:set_item() end
    state.db_storage[id] = { object = n, reach_task_location = {} }
    return n
  end

  return env, state, make_npc
end

-- =============================================================================
-- 1. xr_reach_task: LAG.level_path_levels distance caps + l11_hospital + forced level_path progress stall
-- =============================================================================
case("R36_1_reach_task_level_path_caps_hospital_and_progress_stall", function()
  local env, state, make_npc = build_reach_env()
  local set_dest = assert(find_upvalue(env.action_reach_task_location.commander_execute, "set_task_destination"))
  local uncrouch_until = assert(find_upvalue(set_dest, "uncrouch_until"))

  local npc = make_npc(1001, 100, make_vec(0, 0, 0))
  local tgt_pos = make_vec(335, 21.8, 0) -- CNPP-2 aes2_roof_eastpart profile (335m, +21.8m elev_split)
  local tgt = { id = 9001, get_location = function() return tgt_pos, 218825, 20 end }

  -- (a) l12_stancia_2 elev_split at 335m and 60m (>45m) MUST use game_path
  state.lvl_name = "l12_stancia_2"
  set_dest(npc, tgt, "test")
  assert(npc._pt == env.game_object.game_path and npc._dest_gv == 20,
    "CNPP-2 elev_split at 335m must use game_path, not failing direct level_path")

  tgt_pos = make_vec(60, 18.0, 0) -- 60m > 45m elev_split cap (matches 61.4m CNPP-2 cliff!)
  set_dest(npc, tgt, "test")
  assert(npc._pt == env.game_object.game_path, "CNPP-2 elev_split at 60m (>45m) must use game_path")

  -- (b) elev_split within <=45m (40m) uses level_path
  tgt_pos = make_vec(40, 18.0, 0)
  set_dest(npc, tgt, "test")
  assert(npc._pt == env.game_object.level_path and npc._sent_vid == 218825,
    "CNPP-2 elev_split at 40m (<=45m) must use level_path")

  -- (c) flat >80m (100m) uses game_path; flat <=80m (70m) uses level_path
  tgt_pos = make_vec(100, 0, 0)
  set_dest(npc, tgt, "test")
  assert(npc._pt == env.game_object.game_path, "flat 100m (>80m) must use game_path")

  tgt_pos = make_vec(70, 0, 0)
  set_dest(npc, tgt, "test")
  assert(npc._pt == env.game_object.level_path and npc._sent_vid == 218825,
    "flat 70m (<=80m) must use level_path")

  -- (d) l11_hospital stays level_path even at 500m with elev_split (same-level), cross-level keeps game_path
  state.lvl_name = "l11_hospital"
  tgt_pos = make_vec(500, 24.0, 0)
  set_dest(npc, tgt, "test")
  assert(npc._pt == env.game_object.level_path, "l11_hospital same-level must remain level_path")
  state.tgt_lvl = 2
  set_dest(npc, tgt, "test")
  assert(npc._pt == env.game_object.game_path, "l11_hospital cross-level must stay game_path")
  state.tgt_lvl = 1

  -- (e) Forced level_path intermittent path_failed (flickering true/false every 1s so continuous jup_fail_since resets!)
  --     with <2m target progress over >=4000ms MUST cleanly escape to game_path for 30000ms!
  state.lvl_name = "l12_stancia_2"
  local npc2 = make_npc(1002, 100, make_vec(0, 0, 0))
  local tgt2 = { id = 9002, get_location = function() return make_vec(70, 0, 0), 3000, 20 end }
  state.now = 200000
  npc2._path_failed = true
  set_dest(npc2, tgt2, "test") -- t=0: fail starts jup_fail_prog_at
  assert(npc2._pt == env.game_object.level_path)
  -- Simulate short detour clearing path_failed at t=+1000ms, oscillating +/-1m with no net closing toward x=70
  state.now = 201000; npc2._path_failed = false; npc2._pos = make_vec(-1.0, 0, 2.0)
  set_dest(npc2, tgt2, "test")
  assert(uncrouch_until["gp_1002"].jup_fail_since == nil, "continuous jup_fail_since reset by brief clear")
  assert(uncrouch_until["gp_1002"].jup_fail_prog_at == 200000, "jup_fail_prog_at must persist without target progress")
  state.now = 202500; npc2._path_failed = true; npc2._pos = make_vec(0.5, 0, -2.0)
  set_dest(npc2, tgt2, "test")
  assert(npc2._pt == env.game_object.level_path, "at 2.5s (<4s) flickering fail still on level_path")
  state.now = 203500; npc2._path_failed = false; npc2._pos = make_vec(1.0, 0, 1.5)
  set_dest(npc2, tgt2, "test")
  assert(npc2._pt == env.game_object.level_path, "at 3.5s (<4s) still on level_path")
  state.now = 204100; npc2._path_failed = false; npc2._pos = make_vec(0.8, 0, 0.0) -- >=4000ms without >=2m closing!
  set_dest(npc2, tgt2, "test")
  assert(npc2._pt == env.game_object.game_path and npc2._dest_gv == 20,
    "intermittent path_failed with >=4s no target progress must fall back to game_path")
  -- Holds game_path for full 30s window
  state.now = 229000 -- +24.9s (< 30s)
  set_dest(npc2, tgt2, "test")
  assert(npc2._pt == env.game_object.game_path, "must hold game_path through 30s jup_gp_until window")
  state.now = 234200 -- +30.1s (>= 30s)
  set_dest(npc2, tgt2, "test")
  assert(npc2._pt == env.game_object.level_path, "after 30s jup_gp_until expires, resumes level_path")

  -- (f) Making >=2.0m target progress clears jup_fail_prog_at and keeps level_path
  local npc3 = make_npc(1003, 100, make_vec(0, 0, 0))
  state.now = 300000; npc3._path_failed = true
  set_dest(npc3, tgt2, "test")
  state.now = 301500; npc3._path_failed = false; npc3._pos = make_vec(5.0, 0, 0) -- closed 5m >= 2m
  set_dest(npc3, tgt2, "test")
  assert(uncrouch_until["gp_1003"].jup_fail_prog_at == nil, "closing >=2m toward target must clear jup_fail_prog_at")
  state.now = 304500; npc3._path_failed = false
  set_dest(npc3, tgt2, "test")
  assert(npc3._pt == env.game_object.level_path, "after clearing fail progress timer, stays level_path")
end)

-- =============================================================================
-- 2. xr_reach_task: L840/L921 self-locking expiry trap, 2s game_path-only debounce,
--    and gp_<id> / _stall_detour_* clears in initialize(), finalize(), target change
-- =============================================================================
case("R36_2_reach_task_self_lock_trap_debounce_and_state_resets", function()
  local env, state, make_npc = build_reach_env()
  local set_dest = assert(find_upvalue(env.action_reach_task_location.commander_execute, "set_task_destination"))
  local uncrouch_until = assert(find_upvalue(set_dest, "uncrouch_until"))

  state.lvl_name = "l12_stancia_2"
  local npc = make_npc(2001, 100, make_vec(0, 0, 0))
  local tgt = { id = 9100, get_location = function() return make_vec(470, 21.8, 0), 152149, 20 end }

  -- (a) Stale level_path path_failed == true on Frame 1 MUST NOT trigger immediate level_path lock!
  npc._pt = env.game_object.level_path
  npc._path_failed = true
  state.now = 100000
  set_dest(npc, tgt, "test")
  assert(npc._pt == env.game_object.game_path and npc._dest_gv == 20,
    "stale level_path path_failed must NOT lock game_path march into level_path on frame 1")
  assert(not (uncrouch_until["gp_2001"] and uncrouch_until["gp_2001"].until_t),
    "stale level_path failure must NOT arm gs.until_t")

  -- (b) Now on game_path: path_failed == true requires continuous >=2000ms before switching to level_path
  state.now = 100100
  set_dest(npc, tgt, "test") -- t0 on game_path
  assert(npc._pt == env.game_object.game_path, "first tick of game_path failure holds game_path")
  state.now = 101600 -- +1500ms < 2000ms
  set_dest(npc, tgt, "test")
  assert(npc._pt == env.game_object.game_path, "<2000ms game_path failure must hold game_path")
  npc._path_failed = false
  state.now = 101800
  set_dest(npc, tgt, "test")
  assert(uncrouch_until["gp_2001"].gp_fail_since == nil, "clearing path_failed resets gp_fail_since")

  -- Sustained >=2000ms game_path failure triggers 20s level_path fallback
  npc._path_failed = true
  state.now = 102000
  set_dest(npc, tgt, "test")
  assert(npc._pt == env.game_object.game_path)
  state.now = 104000 -- +2000ms
  set_dest(npc, tgt, "test")
  assert(npc._pt == env.game_object.level_path and npc._sent_vid == 152149,
    "sustained >=2000ms game_path failure switches to 20s level_path fallback")
  assert(uncrouch_until["gp_2001"].until_t == 124000)

  -- (c) SELF-LOCKING EXPIRY TRAP: at T=124000 with path_failed STILL true from the failed level_path,
  --     expiry MUST return to game_path, set gp_retry_until = tg + 5000, and NEVER immediately re-arm until_t!
  state.now = 124000
  npc._path_failed = true
  set_dest(npc, tgt, "test")
  assert(npc._pt == env.game_object.game_path and npc._dest_gv == 20,
    "until_t expiry with stale level_path path_failed==true MUST return to game_path, never self-lock!")
  assert(uncrouch_until["gp_2001"].until_t == nil, "until_t must remain nil after expiry")
  assert(uncrouch_until["gp_2001"].gp_retry_until == 129000, "must set 5000ms gp_retry_until cooldown on expiry")

  -- Even on game_path inside 5s cooldown (T=128500), continuous path_failed must NOT re-arm until_t
  state.now = 126000; set_dest(npc, tgt, "test")
  state.now = 128500; set_dest(npc, tgt, "test")
  assert(npc._pt == env.game_object.game_path and uncrouch_until["gp_2001"].until_t == nil,
    "must not re-arm level_path fallback inside 5s gp_retry_until cooldown")

  -- Past 5s cooldown (129000) + 2s continuous game_path failure (131000) -> allowed again
  state.now = 129000; set_dest(npc, tgt, "test")
  assert(npc._pt == env.game_object.game_path)
  state.now = 131000; set_dest(npc, tgt, "test")
  assert(npc._pt == env.game_object.level_path, "after 5s cooldown + 2s sustained game_path fail, fallback allowed again")

  -- (d) Target change (target.id or gv_id) clears gp_<id> AND st._stall_detour_*
  local rt_st = state.db_storage[2001].reach_task_location
  rt_st._stall_detour_vid = 150
  rt_st._stall_detour_until = 140000
  local tgt_b = { id = 9101, get_location = function() return make_vec(470, 21.8, 0), 152149, 20 end }
  state.now = 131500
  npc._path_failed = false
  set_dest(npc, tgt_b, "test")
  assert(npc._pt == env.game_object.game_path, "changing target.id must wipe old until_t and start clean on game_path")
  assert(rt_st._stall_detour_vid == nil, "changing target.id must clear st._stall_detour_vid")

  -- Changing gv_id with same target.id also resets gp_<id>
  uncrouch_until["gp_2001"].until_t = 160000
  rt_st._stall_detour_vid = 155
  local tgt_b_gv = { id = 9101, get_location = function() return make_vec(470, 21.8, 0), 152149, 21 end }
  set_dest(npc, tgt_b_gv, "test")
  assert(npc._pt == env.game_object.game_path and rt_st._stall_detour_vid == nil,
    "changing gv_id must reset gp_<id> and stall detour state")

  -- (e) initialize() and finalize() clear gp_<id>, _stall_detour_*, and manage _reach_active
  uncrouch_until["gp_2001"] = { until_t = 999999, tgt_id = 9101, gv_id = 21 }
  local act = env.action_reach_task_location("rt", rt_st)
  act.object = npc; act.st = rt_st
  rt_st._stall_detour_vid = 156
  act:initialize()
  assert(uncrouch_until["gp_2001"] == nil, "initialize() must clear uncrouch_until['gp_'..id]")
  assert(rt_st._stall_detour_vid == nil, "initialize() must clear _stall_detour_vid")
  assert(rt_st._reach_active == true, "initialize() must set _reach_active = true")
  uncrouch_until["gp_2001"] = { until_t = 999999 }
  act:finalize()
  assert(rt_st._reach_active == nil and uncrouch_until["gp_2001"] == nil,
    "finalize() must clear _reach_active and gp_<id>")
end)

-- =============================================================================
-- 3. xr_reach_task: check_stall_detour guards + get_npc_command stationary/failed guard
-- =============================================================================
case("R36_3_stall_detour_guards_and_get_npc_command_no_ahead_projection", function()
  local env, state, make_npc = build_reach_env()
  local LAG = assert(find_upvalue(env.action_reach_task_location.commander_execute, "LAG"))
  local get_npc_cmd = assert(find_upvalue(env.action_reach_task_location.soldier_execute, "get_npc_command"))

  state.vpos_map[100] = make_vec(0, 0, 0)
  state.vpos_map[108] = make_vec(8, 0, 0)     -- 8m ahead of commander
  state.vpos_map[150] = make_vec(2, 0, 3)     -- detour candidate
  state.vpos_map[200] = make_vec(60, 0, 0)    -- far destination (60m > 15m)
  state.vpos_map[205] = make_vec(8, 0, 0)     -- near destination (8m <= 15m)
  state.vpos_map[301] = make_vec(-1.1, 0, 1.9)  -- lateral/rear formation beside cmd_lvid (100)
  state.vpos_map[302] = make_vec(0.9, 0, 1.9)   -- +2m forward from 301
  state.vpos_map[308] = make_vec(6.9, 0, 1.9)   -- formation beside ahead (108)
  state.vpos_map[309] = make_vec(8.9, 0, 1.9)   -- +2m forward from 308

  state.in_dir_fn = function(vid, dir, dist)
    if vid == 100 and dist and dist >= 7.5 then return 108 end
    if vid == 100 and dist and dist >= 2.0 and dist <= 4.0 then
      if dir and math.abs(dir.z or 0) > 0.3 then return 301 end
      return 150
    end
    if vid == 108 and dist and dist >= 1.5 and dist <= 4.0 then return 308 end
    if vid == 301 and dist == 2 then return 302 end
    if vid == 308 and dist == 2 then return 309 end
    return 150
  end

  local sq = {
    id = 500, assigned_target_id = 9200,
    commander_id = function() return 3001 end,
    squad_members = function()
      local i, ms = 0, { { id = 3001 }, { id = 3002 } }
      return function() i = i + 1; return ms[i] end
    end,
  }
  local cmd = make_npc(3001, 100, make_vec(0, 0, 0), sq)
  local sol = make_npc(3002, 100, make_vec(-2, 0, 0), sq)
  local st = {}

  -- (a) check_stall_detour MUST NOT fire while on game_path (and clears any active detour)
  cmd._pt = env.game_object.game_path
  cmd._path_failed = false
  st._stall_detour_vid = 150; st._stall_detour_until = 120000
  assert(LAG.check_stall_detour(cmd, st, sq, 200, 100000) == false and st._stall_detour_vid == nil,
    "check_stall_detour must bail and clear active detour while on game_path")
  assert(LAG.check_stall_detour(cmd, st, sq, 200, 105000) == false and st._stall_detour_vid == nil,
    "check_stall_detour must never emit detour while on game_path even after 5s")

  -- (b) check_stall_detour MUST NOT fire when path_failed == true and dest > 15m (60m)
  cmd._pt = env.game_object.level_path
  cmd._path_failed = true
  st = {}
  assert(LAG.check_stall_detour(cmd, st, sq, 200, 110000) == false)
  assert(LAG.check_stall_detour(cmd, st, sq, 200, 115000) == false and st._stall_detour_vid == nil,
    "check_stall_detour must NOT emit 3m level_path detour on failed far (>15m) path")

  -- (c) check_stall_detour STILL works when path_failed == true and dest <= 15m (8m doorway jam)
  st = {}
  assert(LAG.check_stall_detour(cmd, st, sq, 205, 120000) == false)
  assert(LAG.check_stall_detour(cmd, st, sq, 205, 124500) == true and st._stall_detour_vid ~= nil,
    "check_stall_detour must still allow local detour when dest <= 15m")

  -- (d) get_npc_command: when commander path_failed == true (even cmd_moving=true), MUST NOT project 8m ahead!
  state.nav_direct_val = true
  cmd._mv = env.move.run; cmd._tmv = env.move.run; cmd._path_failed = true; cmd._loc_vid = 100
  local v_fail = get_npc_cmd(sol, true)
  assert(v_fail == 301 or v_fail == 100,
    "get_npc_command with commander path_failed==true must anchor follower near cmd_lvid (got " .. tostring(v_fail) .. ")")
  assert(v_fail ~= 308 and v_fail ~= 309 and v_fail ~= 108 and v_fail ~= 302,
    "get_npc_command with path_failed must NOT project ahead of commander:direction()")

  -- (e) get_npc_command: when commander physically move.stand (even target_movement_type=run & cmd_moving=true), MUST NOT project ahead!
  cmd._mv = env.move.stand; cmd._tmv = env.move.run; cmd._path_failed = false; cmd._loc_vid = 100
  local v_stand = get_npc_cmd(sol, true)
  assert(v_stand == 301 or v_stand == 100,
    "get_npc_command with commander movement_type()==stand must anchor follower near cmd_lvid (got " .. tostring(v_stand) .. ")")
  assert(v_stand ~= 308 and v_stand ~= 309 and v_stand ~= 108 and v_stand ~= 302,
    "get_npc_command with standing commander must NOT project ahead")

  -- (f) When commander has valid path AND physically moving (move.run), normal 8m ahead formation still works!
  cmd._mv = env.move.run; cmd._tmv = env.move.run; cmd._path_failed = false; cmd._loc_vid = 108
  local v_move = get_npc_cmd(sol, true)
  assert(v_move == 309, "moving commander with valid path must keep normal ahead formation (expected 309, got " .. tostring(v_move) .. ")")
end)

-- =============================================================================
-- 4. sim_squad_scripted: no set_dest_level_vertex_id(cur_lv) on game_path or active reach_task march
-- =============================================================================
case("R36_4_sim_squad_scripted_guards_game_path_and_active_march", function()
  local sq_now = 50000
  local resets = {}
  local cur_pt = 2 -- game_path
  local reach_st = {}
  local has_enemy = false
  local npc_mock = {
    id = function() return 4001 end,
    is_builded_path_failed = function() return true end,
    level_vertex_id = function() return 777 end,
    position = function() return make_vec(10, 0, 10) end,
    path_type = function() return cur_pt end,
    best_enemy = function() return has_enemy and {} or nil end,
    set_dest_level_vertex_id = function(_, v) resets[#resets + 1] = v end,
  }
  local sq_env = {
    _VERSION = _VERSION,
    assert = assert, error = error, ipairs = ipairs, pairs = pairs, next = next,
    tonumber = tonumber, tostring = tostring, type = type, pcall = pcall,
    setmetatable = setmetatable, getmetatable = getmetatable,
    math = math, string = string, table = table,
    time_global = function() return sq_now end,
    GetString = function(x) return x end,
    RegisterScriptCallback = function() end,
    SendScriptCallback = function() end,
    ini_file = function() return { section_for_each = function() end } end,
    cse_alife_online_offline_group = { update = function() end },
    MAX_COUNT_ID_SIZE = 65535,
    game_object = { level_path = 1, game_path = 2 },
    alife_object = function() return nil end,
    alife = function() return { actor = function() return { position = make_vec(0, 0, 0) } end } end,
    sim_brain = { initialized = true },
    simulation_objects = { get_sim_obj_registry = function() return { update_avaliability = function() end } end },
    db = { storage = { [4001] = { object = npc_mock, reach_task_location = reach_st } } },
  }
  sq_env._G = sq_env
  sq_env.class = make_class_fn(sq_env)
  load_script("gamedata/scripts/sim_squad_scripted.script", sq_env)

  local function mk_squad(action, tgt_id)
    return {
      online = true, first_update = true, position = make_vec(0, 0, 0),
      current_action = action, assigned_target_id = tgt_id,
      npc_count = function() return 1 end,
      refresh = function() end,
      squad_members = function()
        local done = false
        return function() if not done then done = true; return { id = 4001 } end end
      end,
      check_invulnerability = function() end,
      get_script_target = function() return nil end,
      generic_update = function() end,
    }
  end

  -- (a) On game_path (even when garrisoned current_action==1): MUST NOT stomp set_dest_level_vertex_id
  local sq1 = mk_squad(1, 500)
  cur_pt = 2; reach_st._reach_active = nil; resets = {}
  sq_now = 50000; sq_env.sim_squad_scripted.update(sq1)
  sq_now = 53500; sq1.__check_time = 0; sq_env.sim_squad_scripted.update(sq1)
  assert(#resets == 0, "sim_squad_scripted MUST NOT call set_dest_level_vertex_id while on game_path")

  -- (b) On level_path while xr_reach_task is active (_reach_active == true): MUST NOT stomp
  cur_pt = 1; reach_st._reach_active = true; resets = {}
  local sq2 = mk_squad(1, 500)
  sq_now = 60000; sq_env.sim_squad_scripted.update(sq2)
  sq_now = 63500; sq2.__check_time = 0; sq_env.sim_squad_scripted.update(sq2)
  assert(#resets == 0, "sim_squad_scripted MUST NOT stomp level_path while reach_task._reach_active is true")

  -- (c) On level_path while marching (current_action==0, assigned_target_id~=nil, not in combat): MUST NOT stomp
  cur_pt = 1; reach_st._reach_active = nil; has_enemy = false; resets = {}
  local sq3 = mk_squad(0, 500)
  sq_now = 70000; sq_env.sim_squad_scripted.update(sq3)
  sq_now = 73500; sq3.__check_time = 0; sq_env.sim_squad_scripted.update(sq3)
  assert(#resets == 0, "sim_squad_scripted MUST NOT stomp level_path during non-combat squad march")

  -- (d) Garrisoned non-marching NPC on level_path (current_action==1, _reach_active==nil): >=2.5s recovery STILL works!
  cur_pt = 1; reach_st._reach_active = nil; resets = {}
  local sq4 = mk_squad(1, 500)
  sq_now = 80000; sq_env.sim_squad_scripted.update(sq4)
  sq_now = 83000; sq4.__check_time = 0; sq_env.sim_squad_scripted.update(sq4)
  assert(#resets == 1 and resets[1] == 777,
    "garrisoned non-marching NPC on level_path must still trigger >=2.5s path recovery")
end)

-- =============================================================================
-- 5. gw_squad_combat: crowd_steer_vid path_failed bailout & no npc:direction() fallback
-- =============================================================================
case("R36_5_crowd_steer_vid_path_failed_and_no_direction_fallback", function()
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil)
  local FIGHT = assert(find_upvalue(M.on_game_start, "FIGHT"))
  local x = 1000
  local _, men = F.squad("r36_cs", x, 0, 2, 1)
  local runner, blocker = men[1], men[2]
  runner.pos = F.vec(x, 0)
  runner.dir = vector():set(0, 0, 1)
  blocker.pos = F.vec(x, 2.2) -- directly ahead on +Z
  blocker.dir = vector():set(0, 0, -1)
  local goal_vid = level.vertex_id(F.vec(x, 12))
  local tg = F.time()

  -- (a) Baseline open ground with valid path steers cleanly
  runner.is_builded_path_failed = function() return false end
  local sv_ok = FIGHT.nav.crowd_steer_vid(runner, goal_vid, tg)
  assert(sv_ok ~= nil, "baseline open-ground crowd_steer_vid with valid path must steer")

  -- (b) When is_builded_path_failed() == true: immediately clears active cs.vid, cools down >=1200ms, returns nil!
  runner.is_builded_path_failed = function() return true end
  local sv_fail = FIGHT.nav.crowd_steer_vid(runner, goal_vid, tg + 100)
  local cs = FIGHT.nav.crowd_steer[runner:id()]
  assert(sv_fail == nil and cs.vid == nil and cs.check_at >= tg + 1300,
    "is_builded_path_failed()==true must clear cs.vid, cool down >=1200ms, and return nil")

  -- (c) When not direct_goal (indirect goal around bend/wall) AND location_on_path returns here/invalid:
  --     MUST return nil — NEVER fall back to arbitrary npc:direction()!
  local orig_direct = FIGHT.nav.direct
  FIGHT.nav.direct = function(a, b)
    if b == goal_vid then return false end
    return orig_direct(a, b)
  end
  local ok_cs, err_cs = pcall(function()
    runner.is_builded_path_failed = function() return false end
    FIGHT.nav.crowd_steer[runner:id()] = nil
    local here_vid = runner:level_vertex_id()
    assert(FIGHT.nav.direct(here_vid, goal_vid) == false, "setup: indirect goal must make direct_goal == false")
    runner.location_on_path = function() return here_vid end -- empty/failed path returns here!
    runner.direction = function() return vector():set(0, 0, 1) end -- arbitrary facing toward blocker
    local sv_nodir = FIGHT.nav.crowd_steer_vid(runner, goal_vid, tg + 2000)
    assert(sv_nodir == nil,
      "crowd_steer_vid with direct_goal==false and location_on_path==here MUST return nil, never fall back to npc:direction()")

    -- Also invalid MAX_U32_TYPE_SIZE from location_on_path -> nil
    FIGHT.nav.crowd_steer[runner:id()] = nil
    runner.location_on_path = function() return MAX_U32_TYPE_SIZE end
    assert(FIGHT.nav.crowd_steer_vid(runner, goal_vid, tg + 2500) == nil,
      "crowd_steer_vid with direct_goal==false and invalid location_on_path MUST return nil")

    -- (d) When not direct_goal AND location_on_path yields a real forward point (>0.5m from pos): steers cleanly!
    FIGHT.nav.crowd_steer[runner:id()] = nil
    local fwd_vid = level.vertex_id(F.vec(x, 8))
    runner.location_on_path = function() return fwd_vid end
    local sv_curved = FIGHT.nav.crowd_steer_vid(runner, goal_vid, tg + 3000)
    assert(sv_curved ~= nil,
      "crowd_steer_vid with direct_goal==false and valid forward location_on_path must still steer")
  end)
  FIGHT.nav.direct = orig_direct
  assert(ok_cs, err_cs)
end)

-- =============================================================================
-- 6. gw_squad_combat: cross-map remote yield bug (ladder_pass proximity + request_yield_target 8m/4m cap)
-- =============================================================================
case("R36_6_cross_map_remote_yield_and_ladder_pass_proximity", function()
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil)
  local FIGHT = assert(find_upvalue(M.on_game_start, "FIGHT"))
  local tg = F.time()

  -- (a) request_yield_target hard cap: >8m XZ or >4m Y rejected immediately without polluting yield_requests/yield_fail
  local _, men = F.squad("r36_ry", 2000, 0, 3, 1)
  local mate, far_req, hi_req = men[1], men[2], men[3]
  mate.pos = vector():set(2000, 0, 0)
  far_req.pos = vector():set(2120, 0, 0)  -- 120m away!
  hi_req.pos = vector():set(2001, 5.5, 0) -- 1m XZ, 5.5m Y (>4.0m)!
  local custom_v = level.vertex_id(F.vec(2003, 0))
  local axis = vector():set(1, 0, 0)
  assert(FIGHT.nav.request_yield_target(far_req, mate, axis, tg, custom_v) == false,
    "request_yield_target MUST reject 120m remote requester even with custom_vid")
  assert(FIGHT.nav.request_yield_target(hi_req, mate, axis, tg, custom_v) == false,
    "request_yield_target MUST reject requester with |dy|=5.5m > 4.0m")
  assert(not (FIGHT.nav.yield_requests and FIGHT.nav.yield_requests[mate:id()]),
    "rejected remote yield must not populate yield_requests")

  -- Nearby requester (<=8m and |dy|<=4m) succeeds!
  far_req.pos = vector():set(2002, 0, 0)
  assert(FIGHT.nav.request_yield_target(far_req, mate, axis, tg, custom_v) == true,
    "request_yield_target must still accept nearby requester (<=8m, |dy|<=4m)")

  -- (b) FIGHT.nav.ladder_pass: remote commander 120m away targeting roof (climb=+18m)
  --     MUST NOT call track_busy, extend b.until_at, mark stalled/jammed, or yield remote climber!
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil)
  tg = F.time()
  local _, lmen = F.squad("r36_lad", 2500, 0, 3, 1)
  local climber, remote_cmd, near_waiter = lmen[1], lmen[2], lmen[3]
  -- Build a real vertical ladder at x=2500, z=10 (y=0 -> y=3.5), roof target far off ladder at z=25 (y=18)
  local foot_v = level.vertex_id(F.vec(2500, 10))
  local head_v = level.vertex_id(F.vec(2500, 12))
  local roof_v = level.vertex_id(F.vec(2500, 25))
  local store = FIGHT.nav.ladders
  store.feet[foot_v] = foot_v
  store.heads[foot_v] = head_v
  store.cells[foot_v] = foot_v
  store.cells[head_v] = foot_v
  local foot_p = vector():set(2500, 0, 10)
  local head_p = vector():set(2500, 3.5, 12)
  local roof_p = vector():set(2500, 18.0, 25)
  local orig_vpos = FIGHT.nav.vpos
  local orig_on_lad = FIGHT.nav.on_ladder_now
  local orig_off_lad = FIGHT.nav.off_ladder
  local orig_lpos = utils.level_vertex_position
  local orig_lzone = FIGHT.nav.ladder_zone
  local custom_pos = { [foot_v] = foot_p, [head_v] = head_p, [roof_v] = roof_p }
  utils.level_vertex_position = function(v) return custom_pos[v] or orig_lpos(v) end
  FIGHT.nav.vpos = function(v) return custom_pos[v] or orig_vpos(v) end
  FIGHT.nav.on_ladder_now = function(o) return o == climber and foot_v or nil end
  FIGHT.nav.off_ladder = function() return level.vertex_id(F.vec(2503, 10)) end
  FIGHT.nav.ladder_zone = function() return nil end

  local ok_lad, err_lad = pcall(function()
    local STAND_MV = (move and move.stand) or 2
    climber.pos = vector():set(2500, 0.5, 10)
    climber.movement_type = function() return STAND_MV end
    -- Seed busy entry owned by climber, already motionless since tg - 5000!
    local init_until = tg + 1500
    store.busy[foot_v] = {
      id = climber:id(), foot = foot_p, head = head_p,
      since = tg - 5000, pos = vector():set(2500, 0.5, 10),
      moved_at = tg - 5000, until_at = init_until,
    }
    store.own[climber:id()] = foot_v

    -- Remote commander at x=2620 (120m away!) targeting roof_v (climb = +18m > ladder_rise)
    remote_cmd.pos = vector():set(2620, 0, 10)
    local rw, _, rblk = FIGHT.nav.ladder_pass(remote_cmd, roof_v, tg)
    assert(rw == nil and rblk == nil, "remote commander 120m away must ignore distant busy ladder")
    assert(store.busy[foot_v].until_at == init_until,
      "remote commander 120m away MUST NOT extend busy ladder b.until_at")
    assert(store.busy[foot_v].stalled == nil,
      "remote commander 120m away MUST NOT call track_busy or flag remote ladder stalled")
    assert(not (store.jammed and store.jammed[foot_v .. ":up"]),
      "remote commander 120m away MUST NOT jam remote ladder")
    assert(FIGHT.nav.check_yield(climber, tg) == nil,
      "remote commander 120m away MUST NOT trigger yield on remote ladder climber")

    -- Local waiter 2m from foot_v (<=5.0m XZ, |dy|<=1.5m) DOES detect stalled climber and trigger yield!
    near_waiter.pos = vector():set(2500, 0, 8)
    local nw, _, nblk = FIGHT.nav.ladder_pass(near_waiter, roof_v, tg)
    assert(nw == nil and nblk == true, "local waiter <=5m must detect stalled climber and get blocked=true")
    assert(store.busy[foot_v].stalled == true, "local waiter <=5m must run track_busy and flag stalled")
    assert(FIGHT.nav.check_yield(climber, tg) ~= nil, "local waiter <=5m must trigger yield on stalled climber")
  end)
  utils.level_vertex_position = orig_lpos
  FIGHT.nav.vpos = orig_vpos
  FIGHT.nav.on_ladder_now = orig_on_lad
  FIGHT.nav.off_ladder = orig_off_lad
  FIGHT.nav.ladder_zone = orig_lzone
  assert(ok_lad, err_lad)
end)

-- =============================================================================
-- 7. gw_squad_combat: rooftop real_sniper unlock + sheer-island vantage in far_goal & assign_assault
-- =============================================================================
case("R36_7_rooftop_sniper_unlock_and_sheer_island_vantage", function()
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil)
  local FIGHT = assert(find_upvalue(M.on_game_start, "FIGHT"))
  local can_ctrl = assert(find_upvalue(M.on_game_start, "can_control_fighter"), "can_control_fighter upvalue missing")
  local roles = assert(find_upvalue(M.get_role, "roles"), "roles upvalue missing")
  local tactics = assert(find_upvalue(M.on_game_start, "tactics"), "tactics upvalue missing")

  -- (a) can_control_fighter on real_sniper in scheme camper
  local x = 3000
  local sq, men = F.squad("r36_snip", x, 0, 2, 1)
  local _, foes = F.enemies(x, 20, 1) -- 20m horizontal
  local sniper, mate, foe = men[1], men[2], foes[1]
  sniper.pos = vector():set(x, 18, 0) -- on 18m roof
  mate.pos = vector():set(x + 5, 0, 0)
  foe.pos = vector():set(x, 0, 20) -- 20m horizontal (<=35m), 18m below
  sniper.enemy = foe
  local st_s = db.storage[sniper:id()]
  st_s.active_scheme = "camper"
  st_s.camper = { sniper = true, locked = nil }
  local orig_is_sniper = tactics.is_sniper
  tactics.is_sniper = function() return true end

  local ok_s, err_s = pcall(function()
    -- Mate alive, sniper SEES foe at 20m -> stays on camper overwatch
    sniper.can_see = true
    assert(can_ctrl(sniper, st_s) == false and not st_s.camper.locked,
      "real_sniper with alive squadmate and LOS must stay on overwatch")

    -- Mate alive, sniper BLIND, foe at 50m (>35m) -> stays on overwatch even after 20s
    sniper.can_see = false
    foe.pos = vector():set(x, 0, 50)
    assert(can_ctrl(sniper, st_s) == false)
    F.advance(20000)
    assert(can_ctrl(sniper, st_s) == false and not st_s.camper.locked,
      "real_sniper blind to >35m enemy with alive mate stays on overwatch")

    -- Mate alive, sniper BLIND, foe within <=35m (20m XZ): stays locked at <=15s, unlocks at >15s!
    foe.pos = vector():set(x, 0, 20)
    assert(can_ctrl(sniper, st_s) == false and not st_s.camper.locked, "t=0 blind <=35m does not unlock immediately")
    F.advance(10000)
    -- Clearing native enemy between fights MUST reset __blind_combat_since so a later enemy does NOT unlock on tick 1!
    sniper.enemy = nil
    assert(can_ctrl(sniper, st_s) == false and st_s.camper.__blind_combat_since == nil,
      "ne==nil between fights must reset st.camper.__blind_combat_since")
    F.advance(10000) -- >15s since old fight started
    sniper.enemy = foe
    assert(can_ctrl(sniper, st_s) == false and not st_s.camper.locked,
      "new enemy after ne==nil gap must start fresh 15s timer rather than instant unlock")
    F.advance(14500)
    assert(can_ctrl(sniper, st_s) == false and not st_s.camper.locked, "t=14.5s blind <=35m stays locked")
    F.advance(1000) -- 15.5s > 15s
    assert(can_ctrl(sniper, st_s) == true and st_s.camper.locked == true,
      "real_sniper blind to enemy <=35m for >15s MUST unlock from camper")

    -- Sole survivor (mate dead!): unlocks IMMEDIATELY even if seeing foe at 50m!
    st_s.camper = { sniper = true, locked = nil }
    foe.pos = vector():set(x, 0, 50)
    sniper.can_see = true
    mate.hp = 0; mate.dead = true -- mate dead -> sniper is sole survivor!
    assert(can_ctrl(sniper, st_s) == true and st_s.camper.locked == true,
      "sole survivor real_sniper in combat MUST unlock from camper immediately")
  end)
  tactics.is_sniper = orig_is_sniper
  assert(ok_s, err_s)

  -- (b) far_goal & assign_assault sheer-island vantage: attacker blind underneath sheer roof wall
  --     must move out to an accessible LOS vantage vertex further from the wall (not blind smart center!)
  F.reset(); Q.reset(); F.walls({}); F.roofs({})
  local sx = 3500
  -- Real sheer-roof elevation profile: roof at y=18m for x <= sx+5, ground at y=0 for x > sx+5
  F.heights(function(px) return px <= sx + 5 and 18.0 or 0 end)
  local _, atk_men = F.squad("r36_atk", sx + 12, 0, 3, 0)
  local _, def_men = F.enemies(sx, 0, 1)
  local roof_foe = def_men[1]
  roof_foe.pos = vector():set(sx, 18.0, 0) -- on sheer island roof at y=18m!
  for i = 1, 3 do
    atk_men[i].pos = vector():set(sx + 10 + i, 0, 0) -- ground right underneath sheer wall (x=sx+11..13)
    atk_men[i].can_see = false
    atk_men[i].enemy = roof_foe
  end
  local sheer_vid = assert(FIGHT.nav.snap(roof_foe.pos), "setup: roof_foe must snap to roof vertex")
  local smart_center_vid = level.vertex_id(F.vec(sx + 11, 0)) -- blind smart center right under wall!
  local fake_home = { m_level_vertex_id = smart_center_vid }

  local orig_sheer = level.is_sheer_island
  local orig_sight = FIGHT.sight_line
  local orig_bullet = FIGHT.bullet_line
  -- Model parapet/eave geometry: points within 24m horizontal of roof_foe have NO upward LOS;
  -- points >= 26m horizontal out in the yard HAVE clear upward LOS & bullet line!
  level.is_sheer_island = function(v)
    local p = utils.level_vertex_position(v)
    return v == sheer_vid or (p and p.y >= 15.0)
  end
  FIGHT.sight_line = function(from, to)
    local hdx, hdz = (from.x - to.x), (from.z - to.z)
    return (hdx * hdx + hdz * hdz) >= 26 ^ 2
  end
  FIGHT.bullet_line = FIGHT.sight_line

  local ok_v, err_v = pcall(function()
    local fg = FIGHT.nav.far_goal(atk_men[1], roof_foe.pos, fake_home, roof_foe:id())
    assert(fg ~= nil, "far_goal against sheer-island rooftop target must find a LOS vantage vertex")
    assert(fg ~= sheer_vid and fg ~= smart_center_vid,
      "far_goal must NOT return sheer_vid or blind smart_center_vid under the wall")
    local fgp = utils.level_vertex_position(fg)
    local hdist = math.sqrt((fgp.x - roof_foe.pos.x) ^ 2 + (fgp.z - roof_foe.pos.z) ^ 2)
    assert(hdist >= 26, string.format("sheer vantage must step out to LOS range >=26m, got %.1fm", hdist))

    -- Once attacker reaches that LOS vantage point, sheer_vantage returns nil (stays and shoots!)
    atk_men[1].pos = vector():set(fgp.x, fgp.y, fgp.z)
    assert(FIGHT.nav.sheer_vantage(atk_men[1], roof_foe.pos) == nil,
      "once already at a LOS vantage point, sheer_vantage returns nil so fighter holds and shoots")

    -- Full squad tick: blind attackers under wall get routed out to distinct LOS vantage points, not stuck under wall!
    atk_men[1].pos = vector():set(sx + 11, 0, 0)
    F.engage(atk_men, def_men)
    for i = 1, 3 do atk_men[i].can_see = false end
    F.tick(atk_men, 250)
    F.tick(atk_men, 500)
    local moved_to_vantage = 0
    for i = 1, 3 do
      local r = roles[atk_men[i]:id()]
      if r and r.anchor then
        local ap = utils.level_vertex_position(r.anchor)
        local hd = math.sqrt((ap.x - roof_foe.pos.x) ^ 2 + (ap.z - roof_foe.pos.z) ^ 2)
        if hd >= 26 then moved_to_vantage = moved_to_vantage + 1 end
      end
    end
    assert(moved_to_vantage >= 2,
      "assign_assault must send blind attackers under sheer wall out to >=26m LOS vantage (got " .. moved_to_vantage .. "/3)")
  end)
  level.is_sheer_island = orig_sheer
  FIGHT.sight_line = orig_sight
  FIGHT.bullet_line = orig_bullet
  F.heights(nil)
  assert(ok_v, err_v)
end)

-- =============================================================================
-- 8. gulag_general: sheer-island job skipping, sentry replacement & precondition fallback
-- =============================================================================
case("R36_8_gulag_general_sheer_island_filtering_and_fallback", function()
  local sheer_lvids = { [740964] = true, [740965] = true, [740966] = true, [740967] = true }
  local patrol_lvids = {
    aes2_eastbase_sniper_1_walk = 740964,  -- sheer island!
    aes2_eastbase_sniper_2_walk = 787880,  -- reachable ground!
    aes2_eastbase_walker_1_walk = 740965,  -- sheer island!
    aes2_eastbase_walker_2_walk = 787881,  -- reachable ground!
    aes2_eastbase_patrol_1_walk = 740966,  -- sheer island!
    aes2_eastbase_camper_1_walk = 740967,  -- sheer island!
    aes2_eastbase_guard_1_walk = 787882,   -- reachable ground!
  }
  local function make_sc_userdata(lvid)
    local u = newproxy(true)
    getmetatable(u).__index = function(_, k)
      if k == "m_level_vertex_id" then return lvid end
      return nil
    end
    return u
  end
  local sc_sheer_ud = make_sc_userdata(740964)
  local sc_surge_sheer_ud = make_sc_userdata(740965)
  local sc_ok_ud = make_sc_userdata(787883)
  assert(type(sc_sheer_ud) == "userdata", "setup: smart cover mock must be real LuaJIT userdata")

  local db_tbl = { storage = {}, dynamic_ltx = {} }
  local gg_env = {
    _VERSION = _VERSION,
    assert = assert, error = error, ipairs = ipairs, pairs = pairs, next = next,
    tonumber = tonumber, tostring = tostring, type = type, pcall = pcall,
    rawget = rawget, rawset = rawset,
    math = math, string = string, table = table,
    MAX_U32_TYPE_SIZE = 4294967295,
    db = db_tbl,
    SIMBOARD = { squads = {} },
    time_global = function() return 10000 end,
    in_time_interval = function() return true end,
    printf = function() end,
    create_ini_file = function(s) return { _raw = s } end,
    ini_file = function() return { section_exist = function() return false end, r_float_ex = function() return 0 end } end,
    ini_file_ex = function() return { section_exist = function() return false end } end,
    game_graph = function() return { vertex = function() return { level_id = function() return 1 end } end } end,
    alife = function() return { level_name = function() return "l12_stancia_2" end } end,
    se_smart_cover = { registered_smartcovers = {
      aes2_eastbase_animpoint_1 = sc_sheer_ud,       -- sheer userdata!
      aes2_eastbase_animpoint_2 = sc_ok_ud,          -- reachable userdata!
      aes2_eastbase_surge_animpoint_1 = sc_surge_sheer_ud, -- sheer surge userdata!
    } },
    xr_conditions = { surge_started = function() return false end },
    xr_gulag = { job_in_restrictor_safe = function() return true end },
    gw_squad_combat = {
      sentry_settings = function() return { base = 4, point = 2, radius_min = 6, radius_max = 12 } end,
      log = function() end,
      rest_prior = function() return 16 end,
    },
    gw_squad_tactics = { shoot_range = function() return 120 end },
    IsWeapon = function() return true end,
    utils = {
      level_patrol_path_exists = function(name) return patrol_lvids[name] ~= nil end,
      parse_waypoint_data = function() return { count = 2 } end,
      is_day = function() return true end,
      debug = function() end,
      warn = function() end,
    },
    patrol = function(name)
      local lv = patrol_lvids[name]
      if not lv then return nil end
      return {
        level_vertex_id = function() return lv end,
        flags = function() return 0 end,
        name = function() return "wp0" end,
      }
    end,
    level = {
      is_sheer_island = function(lv) return sheer_lvids[lv] == true end,
      object_by_id = function() return nil end,
    },
  }
  gg_env._G = gg_env
  load_script("gamedata/scripts/gulag_general.script", gg_env)

  local smart = {
    name = function() return "aes2_eastbase" end,
    max_population = 2,
    m_game_vertex_id = 3584,
    is_on_actor_level = true,
    npc_info = {},
  }
  gg_env.load_job(smart)

  local by_sec = {}
  for _, j in ipairs(smart.stalker_jobs) do by_sec[j.section] = j end

  -- (a) Sheer-island sniper_1, walker_1, patrol_1, camper_1, userdata animpoint_1 & surge_animpoint_1 MUST be skipped!
  assert(by_sec["logic@aes2_eastbase_sniper_1_walk"] == nil, "sheer sniper_1 must be skipped")
  assert(by_sec["logic@aes2_eastbase_walker_1_walk"] == nil, "sheer walker_1 must be skipped")
  assert(by_sec["logic@aes2_eastbase_patrol_1_walk"] == nil, "sheer patrol_1 must be skipped")
  assert(by_sec["logic@aes2_eastbase_camper_1_walk"] == nil, "sheer camper_1 must be skipped")
  assert(by_sec["logic@aes2_eastbase_animpoint_1"] == nil, "sheer userdata animpoint_1 must be skipped")
  assert(by_sec["logic@aes2_eastbase_surge_animpoint_1"] == nil, "sheer userdata surge_animpoint_1 must be skipped")

  -- (b) Subsequent reachable indices (sniper_2, walker_2, guard_1, animpoint_2) MUST still be registered!
  assert(by_sec["logic@aes2_eastbase_sniper_2_walk"] ~= nil, "reachable sniper_2 after sheer sniper_1 must remain")
  assert(by_sec["logic@aes2_eastbase_walker_2_walk"] ~= nil, "reachable walker_2 after sheer walker_1 must remain")
  assert(by_sec["logic@aes2_eastbase_guard_1_walk"] ~= nil, "reachable guard_1 must remain")
  assert(by_sec["logic@aes2_eastbase_animpoint_2"] ~= nil, "reachable userdata animpoint_2 must remain")

  -- (c) Preconditions reject sheer-island job (patrol + userdata smart_cover) when smart is on actor level & has reachable jobs,
  --     AND fall back safely (return true) if smart ONLY has that sheer-island job!
  local se_npc = {
    id = 8801, group_id = 0,
    community = function() return "monolith" end,
    rank = function() return 4000 end,
    section_name = function() return "sim_default_monolith_4" end,
    name = function() return "sim_default_monolith_48801" end,
  }
  local pre_sniper = assert(gg_env.job_info_by_job_type_id[11].precondition_function)
  local pre_walker = assert(gg_env.job_info_by_job_type_id[5].precondition_function)
  local pre_anim = assert(gg_env.job_info_by_job_type_id[7].precondition_function)
  local sheer_job = {
    section = "logic@aes2_eastbase_sniper_1_walk",
    alife_task = { level_vertex_id = function() return 740964 end },
  }
  local ok_job = {
    section = "logic@aes2_eastbase_sniper_2_walk",
    alife_task = { level_vertex_id = function() return 787880 end },
  }
  local sheer_anim_job = { section = "logic@aes2_eastbase_animpoint_1" }
  local ok_anim_job = { section = "logic@aes2_eastbase_animpoint_2" }
  assert(pre_sniper(se_npc, smart, sheer_job) == false,
    "precond_sniper must reject sheer-island job when smart has reachable jobs")
  assert(pre_sniper(se_npc, smart, ok_job) == true,
    "precond_sniper must accept reachable sniper job")
  assert(pre_walker(se_npc, smart, sheer_job) == false,
    "precond_safe_job must reject sheer-island walker job when smart has reachable jobs")
  assert(pre_anim(se_npc, smart, sheer_anim_job) == false,
    "precond_animpoint must reject sheer-island userdata smart cover when smart has reachable jobs")
  assert(pre_anim(se_npc, smart, ok_anim_job) == true,
    "precond_animpoint must accept reachable userdata smart cover")

  -- Safe fallback: actor-level smart whose ONLY job in stalker_jobs is sheer_job must NOT reject it / crash!
  local only_sheer_smart = { is_on_actor_level = true, npc_info = {}, stalker_jobs = { sheer_job } }
  assert(pre_sniper(se_npc, only_sheer_smart, sheer_job) == true,
    "when smart has zero non-sheer jobs, precondition must fall back safely instead of starving all NPCs")

  -- (d) Offline smart on another level (is_on_actor_level == nil/false):
  --     MUST NEVER skip jobs or reject preconditions even when foreign vertex IDs numerically collide with actor-level sheer IDs!
  local offline_smart = {
    name = function() return "aes2_eastbase" end,
    max_population = 2,
    m_game_vertex_id = 9999,
    is_on_actor_level = nil,
    npc_info = {},
  }
  gg_env.load_job(offline_smart)
  local off_by_sec = {}
  for _, j in ipairs(offline_smart.stalker_jobs) do off_by_sec[j.section] = j end
  assert(off_by_sec["logic@aes2_eastbase_sniper_1_walk"] ~= nil,
    "offline smart (is_on_actor_level==nil) must NOT skip sniper_1 on colliding vertex ID")
  assert(off_by_sec["logic@aes2_eastbase_walker_1_walk"] ~= nil,
    "offline smart must NOT skip walker_1 on colliding vertex ID")
  assert(off_by_sec["logic@aes2_eastbase_animpoint_1"] ~= nil,
    "offline smart must NOT skip animpoint_1 on colliding vertex ID")
  assert(off_by_sec["logic@aes2_eastbase_surge_animpoint_1"] ~= nil,
    "offline smart must NOT skip surge_animpoint_1 on colliding vertex ID")
  assert(pre_sniper(se_npc, offline_smart, sheer_job) == true,
    "offline smart precondition must NOT reject job on foreign vertex ID collision")
  assert(pre_walker(se_npc, offline_smart, sheer_job) == true,
    "offline smart walker precondition must NOT reject job on foreign vertex ID collision")
  assert(pre_anim(se_npc, offline_smart, sheer_anim_job) == true,
    "offline smart animpoint precondition must NOT reject job on foreign vertex ID collision")

  -- Mock-safe when level.is_sheer_island is absent
  gg_env.level.is_sheer_island = nil
  assert(pre_sniper(se_npc, smart, sheer_job) == true,
    "when level.is_sheer_island is absent, preconditions remain fully mock-safe")
end)

-- =============================================================================
-- 9. Static invariants across all 4 modified R36 scripts & protected ltx
-- =============================================================================
case("R36_9_static_invariants_crlf_col0_ox2_and_protected_ltx", function()
  local specs = {
    { path = "gamedata/scripts/xr_reach_task.script", expect_col0 = 29, max_total = 197 },
    { path = "gamedata/scripts/gw_squad_combat.script", expect_col0 = 181, max_total = 183 },
    { path = "gamedata/scripts/sim_squad_scripted.script", max_total = 197 },
    { path = "gamedata/scripts/gulag_general.script", max_total = 197 },
  }
  for _, sp in ipairs(specs) do
    local fh = assert(io.open(sp.path, "rb"), "cannot open " .. sp.path)
    local src = fh:read("*a"); fh:close()
    local crlf, bare_lf, bare_cr = 0, 0, 0
    for i = 1, #src do
      local b = src:byte(i)
      if b == 10 then
        if i > 1 and src:byte(i - 1) == 13 then crlf = crlf + 1 else bare_lf = bare_lf + 1 end
      elseif b == 13 then
        if i == #src or src:byte(i + 1) ~= 10 then bare_cr = bare_cr + 1 end
      end
    end
    assert(crlf > 0 and bare_lf == 0 and bare_cr == 0,
      string.format("%s not pure CRLF (crlf=%d bare_lf=%d bare_cr=%d)", sp.path, crlf, bare_lf, bare_cr))
    assert(loadstring(src, "@" .. sp.path), sp.path .. " syntax error")

    local col0 = 0
    for line in (src .. "\n"):gmatch("(.-)\r?\n") do
      if line:match("^local%f[%W]") then col0 = col0 + 1 end
    end
    if sp.expect_col0 then
      assert(col0 == sp.expect_col0, string.format("%s col0=%d expected %d", sp.path, col0, sp.expect_col0))
    end
    local lo, hi = 0, 200
    while lo < hi do
      local mid = math.floor((lo + hi + 1) / 2)
      local pad = {}
      for i = 1, mid do pad[i] = "local _p" .. i end
      if loadstring("local function _w(_p0, _p1)\n" .. table.concat(pad, "; ") .. "\n" .. src .. "\nend") then
        lo = mid
      else
        hi = mid - 1
      end
    end
    local total = 200 - lo
    assert(total <= sp.max_total, string.format("%s ox2 total=%d exceeds %d", sp.path, total, sp.max_total))
  end

  local ltx = assert(io.open("gamedata/configs/ai_tweaks/gw_squad_combat.ltx", "rb")):read("*a")
  assert(ltx:find("debug%s*=%s*true", 1, false), "gw_squad_combat.ltx must keep debug = true")
end)

print(string.format("ALL R36 MARCH & ROOF FIXES PASSED (%d/%d)", passed, passed))

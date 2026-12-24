-- Round 32 regression tests: CNPP 1-Step Stutter (GOAP alife latch) & R29-R31 Regressions
-- Covers ALL 9 fixes across 14 modified scripts + static invariants:
--   1. E2E GOAP round-trip: real state_mgr.script (evaluator_state_mgr_idle_alife) +
--      real xr_reach_task.script (action_reach_task_location:initialize/finalize)
--   2. RPG-only NPC < 15 m stays in evaluator_squad_combat (evaluate()==true) without firing RPG
--   3. FIGHT.nav.yield_tie_blocked honors real LuaJIT newproxy(true) "userdata" ladder climber
--   4. gw_smart_cover.release (12000 / true->30000 / false->nil) & step() 12s ban blocking instant re-entry
--   5. state_mgr_weapon.get_queue_params: 28 Hz cache stability, re-roll after until_tg,
--      fire_queue_params_zombied for stalker_zombied, override[3]==0 apply & restore
--   6. state_mgr act_state_mgr_locked orphan-lock recovery (anim_marker 1|2 @ >=1500ms, anim_cnt==0)
--      & MARKER_IDLE==3 immunity in act_state_mgr_locked + R15 Trace 1 lost-callback recovery in start/stop
--   7. xr_help_wounded -> xr_wounded.eat_medkit(patient, true) heals to 1.0 leaving inventory untouched;
--      self-heal fallback without medkit caps at 0.45 (R33); redundant dying_hit removed
--   8. sim_offline_control grow_packed_zombied_entry increments npc_count, scales power,
--      updates packed_npc_on_level, respects cap 6 & guards, no dead on_offline_kill(entry, ...)
--   9. gw_location_pack_data.labs keeps {24, 25, 26} while release_ids_manager skips {24, 25, 26}
--      in both removeLabsDefenceSquads() and hard_delete_meta_on_labs()
--  10. xr_campfire_point & xr_cover 12 m / 8 m hysteresis + finalize() clear
--  11. Static invariants across all 14 R32 scripts (CRLF, col0, OpenXRay +2 < 198)
--
-- Usage:
--   SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/test_r32_cnpp_stutter_and_regressions.lua < /dev/null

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
  F.reset()
  Q.reset()
  F.routes(nil)
  F.walls({})
  F.roofs({})
  F.heights(nil)
  F.water({})
  F.native_rays(true)
  fn()
  F.routes(nil)
  F.walls({})
  F.roofs({})
  F.heights(nil)
  F.water({})
  passed = passed + 1
  print("PASS " .. name)
end

-- ============================================================================
-- Shared Helpers
-- ============================================================================
local function read_all(path)
  local fh = assert(io.open(path, "rb"), "cannot open " .. path)
  local s = fh:read("*a")
  fh:close()
  return s
end

local function find_upvalue(root, target_name, seen, depth)
  seen, depth = seen or {}, depth or 0
  if (type(root) ~= "function" and type(root) ~= "table") or seen[root] or depth > 6 then return nil end
  seen[root] = true
  if type(root) == "function" then
    for i = 1, 90 do
      local n, v = debug.getupvalue(root, i)
      if not n then break end
      if n == target_name then return v end
      if type(v) == "function" or type(v) == "table" then
        local found = find_upvalue(v, target_name, seen, depth + 1)
        if found ~= nil then return found end
      end
    end
  else
    for _, v in pairs(root) do
      if type(v) == "function" or type(v) == "table" then
        local found = find_upvalue(v, target_name, seen, depth + 1)
        if found ~= nil then return found end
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
function Vec:add(a)
  return make_vec(self.x + a.x, self.y + a.y, self.z + a.z)
end
function Vec:mul(s)
  self.x, self.y, self.z = self.x * s, self.y * s, self.z * s
  return self
end
function Vec:magnitude()
  return math.sqrt(self.x * self.x + self.y * self.y + self.z * self.z)
end
function Vec:normalize()
  local l = self:magnitude()
  if l > 1e-8 then self.x, self.y, self.z = self.x / l, self.y / l, self.z / l end
  return self
end
function Vec:distance_to_sqr(o)
  local dx, dy, dz = self.x - (o.x or 0), self.y - (o.y or 0), self.z - (o.z or 0)
  return dx * dx + dy * dy + dz * dz
end
function Vec:distance_to(o)
  return math.sqrt(self:distance_to_sqr(o))
end
function Vec:setHP(yaw, pitch)
  self.x, self.y, self.z = math.sin(yaw or 0), math.sin(pitch or 0), math.cos(yaw or 0)
  return self
end

local function make_env(extra)
  local env
  env = {
    _VERSION = _VERSION,
    assert = assert, error = error, ipairs = ipairs, pairs = pairs, next = next,
    tonumber = tonumber, tostring = tostring, type = type, pcall = pcall,
    setmetatable = setmetatable, getmetatable = getmetatable, rawget = rawget, rawset = rawset,
    rawequal = rawequal, select = select, unpack = unpack, newproxy = newproxy,
    math = math, string = string, table = table, debug = debug, io = io, os = os,
    MAX_COUNT_ID_SIZE = 65535, MAX_U32_TYPE_SIZE = 4294967295,
    printf = function() end,
    GetString = function(s) return s end,
    RegisterScriptCallback = function() end,
    SendScriptCallback = function() end,
    vector = function() return make_vec(0, 0, 0) end,
    vector_rotate_y = function(v, angle)
      local r = (angle or 0) * 0.017453292519943295
      local c, s = math.cos(r), math.sin(r)
      return make_vec(v.x * c - v.z * s, v.y, v.x * s + v.z * c)
    end,
    super = function() end,
    action_base = { initialize = function() end, execute = function() end, finalize = function() end },
    property_evaluator = {},
    class = function(name)
      local cls = {}
      cls.__index = cls
      setmetatable(cls, {
        __call = function(c, ...)
          local obj = setmetatable({}, c)
          if obj.__init then obj:__init(...) end
          return obj
        end,
      })
      env[name] = cls
      return function() return cls end
    end,
  }
  env._G = env
  for k, v in pairs(extra or {}) do env[k] = v end
  return env
end

local function load_script(path, env)
  local chunk, err = loadfile(path)
  assert(chunk, "loadfile failed for " .. path .. ": " .. tostring(err))
  setfenv(chunk, env)
  chunk()
  return env
end

-- ============================================================================
-- 1. CRITICAL #1 + LOW #10: E2E GOAP Round-Trip (real state_mgr + xr_reach_task)
-- ============================================================================
case("R32_1_e2e_goap_roundtrip_state_mgr_and_xr_reach_task", function()
  local ALIFE_ACTION_ID = 5000
  local STATE_MGR_BASE = 2000
  local cur_action_id = ALIFE_ACTION_ID
  local now = 50000

  local mgr = {
    initialized = function() return true end,
    current_action_id = function() return cur_action_id end,
  }

  local sm_calls = {
    invalidate = 0,
    flush = 0,
    set_state = {},
    anim_set = 0,
    anim_ctrl = 0,
    astate_set = 0,
    astate_ctrl = 0,
  }

  local shared_sm = {
    alife = true,
    combat = true,
    target_state = "animpoint_sit_normal",
    planner = { initialized = function() return false end },
    invalidate_caches = function(self)
      sm_calls.invalidate = sm_calls.invalidate + 1
      self.__eval_cache = {}
      self.__api_cache = {}
      self.__animstate_eval_ttl = nil
    end,
    flush_updates = function()
      sm_calls.flush = sm_calls.flush + 1
    end,
    set_state = function(self, st, _, _, _, extra)
      sm_calls.set_state[#sm_calls.set_state + 1] = { st = st, fast = extra and extra.fast_set }
      self.target_state = st
    end,
    animation = {
      states = { current_state = "sit", target_state = "sit", anim_marker = nil },
      set_state = function(self, a, b)
        assert(a == nil and b == true, "sm.animation:set_state must be called with (nil, true)")
        sm_calls.anim_set = sm_calls.anim_set + 1
        self.states.current_state = nil
        self.states.target_state = nil
      end,
      set_control = function() sm_calls.anim_ctrl = sm_calls.anim_ctrl + 1 end,
    },
    animstate = {
      states = { current_state = "sit", target_state = "sit", anim_marker = nil },
      set_state = function(self, a, b)
        assert(a == nil and b == true, "sm.animstate:set_state must be called with (nil, true)")
        sm_calls.astate_set = sm_calls.astate_set + 1
        self.states.current_state = nil
        self.states.target_state = nil
      end,
      set_control = function() sm_calls.astate_ctrl = sm_calls.astate_ctrl + 1 end,
    },
  }

  local npc_cleared = 0
  local npc_pos = make_vec(10, 0, 10)
  local npc = {
    id = function() return 4101 end,
    name = function() return "csky_cnpp_stalker_1" end,
    alive = function() return true end,
    position = function() return npc_pos end,
    level_vertex_id = function() return 100 end,
    game_vertex_id = function() return 1 end,
    motivation_action_manager = function() return mgr end,
    clear_animations = function() npc_cleared = npc_cleared + 1 end,
    set_desired_position = function() end,
    set_desired_direction = function() end,
    best_weapon = function() return nil end,
    set_item = function() end,
    set_movement_selection_type = function() end,
    set_body_state = function() end,
    set_movement_type = function() end,
    set_mental_state = function() end,
    set_path_type = function() end,
    set_detail_path_type = function() end,
    set_sight = function() end,
    inactualize_patrol_path = function() end,
    set_dest_level_vertex_id = function() end,
    set_dest_game_vertex_id = function() end,
    best_enemy = function() return nil end,
    character_community = function() return "csky" end,
  }

  local shared_db = {
    actor = { id = function() return 0 end },
    storage = { [4101] = { object = npc, state_mgr = shared_sm } },
    actor = { id = function() return 0 end, position = function() return make_vec(0, 0, 0) end },
  }

  local common_globals = {
    time_global = function() return now end,
    db = shared_db,
    xr_actions_id = { alife = ALIFE_ACTION_ID, state_mgr = STATE_MGR_BASE, stohe_meet_base = 3000 },
    xr_evaluators_id = { state_mgr = 2100, stohe_meet_base = 3100, smartcover_action = 3200 },
    xrs_facer = { actid_facer = 8001, actid_steal_up_facer = 8002 },
    xr_danger = { actid = 8003 },
    stalker_ids = {
      action_combat_planner = 100, action_danger_planner = 101,
      action_anomaly_planner = 102, action_alife_planner = ALIFE_ACTION_ID,
      action_gather_items = 103, property_alive = 1,
    },
    game_object = {
      level_path = 1, game_path = 2, patrol_path = 3, movement_type = 1, dummy = 0,
      alifeMovementTypeMask = 1, alifeMovementTypeRandom = 2,
    },
    detail_path_type = { line = 1 },
    move = { stand = 0, walk = 1, run = 2, standing = 1, crouch = 2, line = 1 },
    anim = { free = 0, danger = 1, panic = 2 },
    look = { path_dir = 1, danger = 2, fire_point = 3, cur_dir = 4 },
    object = { idle = 0, aim1 = 1, fire1 = 2, strap = 3, drop = 4 },
    body_state = { standing = 1, crouch = 2 },
    state_lib = { states = { idle = { movement = 0, mental = 0, bodystate = 1, weapon = "strapped" } } },
    state_mgr_weapon = { get_weapon = function() return nil end, strappable_weapon = function() return false end },
    state_mgr_direction = { look_object_type = function() return false end, look_at_object = function() end },
    state_mgr_bodystate = {},
    state_mgr_mental = {},
    state_mgr_movement = {},
    state_mgr_smartcover = {},
    state_mgr_animation = {},
    state_mgr_animstate = {},
    state_mgr_goap = { operators = {}, properties = {} },
    utils = {
      send_to_nearest_accessible_vertex = function(_, vid) return vid end,
      level_vertex_position = function() return make_vec(10, 0, 10) end,
      get_scheme_by_section = function() return nil end,
      debug = function() end,
    },
    level = {
      name = function() return "l12_stancia" end,
      vertex_position = function() return make_vec(10, 0, 10) end,
      object_by_id = function(id) return id == 4101 and npc or nil end,
    },
    alife = function()
      return {
        object = function() return nil end,
        level_id = function() return 17 end,
        level_name = function() return "l12_stancia" end,
      }
    end,
    alife_object = function() return nil end,
    get_object_squad = function() return nil end,
    gw_squad_combat = { nav_on_ladder = function() return false end },
    xr_logic = {},
    xr_wounded = { is_wounded = function() return false end },
    xr_combat_ignore = {},
    SIMBOARD = { smarts = {} },
    smart_terrain = {},
  }

  -- Load REAL state_mgr.script
  local sm_env = make_env(common_globals)
  sm_env.state_mgr = sm_env
  load_script("gamedata/scripts/state_mgr.script", sm_env)

  -- Load REAL xr_reach_task.script sharing exact same db.storage & xr_actions_id
  local rt_env = make_env(common_globals)
  rt_env.state_mgr = sm_env
  load_script("gamedata/scripts/xr_reach_task.script", rt_env)

  -- Instantiate REAL evaluator_state_mgr_idle_alife from state_mgr.script
  local eva_alife = sm_env.evaluator_state_mgr_idle_alife("state_mgr_idle_alife", shared_sm)
  eva_alife.object = npc

  -- Step A: While running xr_actions_id.alife with sm.alife == true, evaluator returns true
  assert(eva_alife:evaluate() == true,
    "pre-initialize: evaluator_state_mgr_idle_alife must return true when cid==alife and sm.alife==true")

  -- Step B: Call REAL action_reach_task_location:initialize()
  local st = {
    _stall_detour_vid = 222,
    _stall_detour_until = 99999,
    _stall_detour_tgt = 777,
    _stall_detour_pos = make_vec(1, 0, 1),
    _stall_detour_at = 45000,
  }
  local act = rt_env.action_reach_task_location("reach_task_location", st)
  act.object = npc
  act.st = st
  act:initialize()

  assert(npc_cleared == 1, "initialize must call npc:clear_animations() off-ladder")
  assert(shared_sm.combat == false, "initialize must clear sm.combat")
  assert(shared_sm.alife == true,
    "CRITICAL: action_reach_task_location:initialize() MUST preserve sm.alife == true!")
  assert(sm_calls.flush == 0,
    "CRITICAL: action_reach_task_location:initialize() MUST NOT call sm:flush_updates()!")
  assert(sm_calls.invalidate >= 1, "initialize must still call sm:invalidate_caches()")
  assert(#sm_calls.set_state == 1 and sm_calls.set_state[1].st == "idle" and sm_calls.set_state[1].fast == true,
    "initialize must still call sm:set_state('idle', ..., {fast_set = true})")
  assert(sm_calls.anim_set == 1 and sm_calls.anim_ctrl == 1, "initialize must reset sm.animation")
  assert(sm_calls.astate_set == 1 and sm_calls.astate_ctrl == 1, "initialize must reset sm.animstate")

  -- E2E GOAP round-trip assertion: evaluator_state_mgr_idle_alife STILL returns true!
  assert(eva_alife:evaluate() == true,
    "CRITICAL E2E GOAP: evaluator_state_mgr_idle_alife:evaluate() MUST STILL return true after reach_task:initialize() so act_state_mgr_to_idle NEVER preempts reach_task!")

  -- Step C: Negative control proving the round-trip test catches the exact R29/R31 bug
  shared_sm.alife = false
  assert(eva_alife:evaluate() == false,
    "control: clearing sm.alife while cid==xr_actions_id.alife MUST cause evaluator_state_mgr_idle_alife to return false (reproducing the 1-step stutter preemption)")
  shared_sm.alife = true
  assert(eva_alife:evaluate() == true, "re-latching sm.alife restores true evaluation")

  -- Step D: finalize() clears _stall_detour_* fields (LOW #10)
  st._stall_detour_vid = 333
  st._stall_detour_until = 88888
  st._stall_detour_tgt = 888
  st._stall_detour_pos = make_vec(5, 0, 5)
  st._stall_detour_at = 49000
  act:finalize()
  assert(st._stall_detour_vid == nil and st._stall_detour_until == nil and
    st._stall_detour_tgt == nil and st._stall_detour_pos == nil and st._stall_detour_at == nil,
    "action_reach_task_location:finalize() must clear all _stall_detour_* fields")
end)

-- ============================================================================
-- 2. HIGH #2: RPG-only NPC < 15 m stays in evaluator_squad_combat without firing
-- ============================================================================
case("R32_2_rpg_only_npc_below_15m_stays_in_squad_combat_no_fire", function()
  local FIGHT = assert(find_upvalue(M.on_game_start, "FIGHT"), "FIGHT upvalue missing")
  local _, men = F.squad("r32_rpg_sq", 1200, 0, 1, 1)
  local _, foes = F.enemies(1200, 10, 1) -- 10 m (< 15 m RPG safety radius)
  local rpg_npc = men[1]
  local foe = foes[1]

  -- Give NPC strictly RPG-7 ONLY (no non-RPG backup)
  local rpg_wpn = {
    id = function() return 99001 end,
    section = function() return "wpn_rpg7" end,
    clsid = function() return clsid and clsid.wpn_rpg7 or nil end,
    get_ammo_in_magazine = function() return 1 end,
    get_state = function() return 0 end,
  }
  rpg_npc.weapon_name = "wpn_rpg7"
  rpg_npc.active_item = function() return rpg_wpn end
  rpg_npc.best_weapon = function() return rpg_wpn end
  rpg_npc.iterate_inventory = function(_, fn, obj)
    fn(obj, rpg_wpn)
  end

  assert(FIGHT.is_rpg_wpn(rpg_wpn) == true, "FIGHT.is_rpg_wpn must recognize wpn_rpg7")
  assert(FIGHT.find_non_rpg_backup(rpg_npc) == nil, "RPG-only NPC must have no non-RPG backup")

  local fire_calls = 0
  local orig_set_item = rpg_npc.set_item
  rpg_npc.set_item = function(self, act_id, ...)
    if act_id == (object and object.fire1 or 2) then fire_calls = fire_calls + 1 end
    if orig_set_item then return orig_set_item(self, act_id, ...) end
  end

  F.engage(men, foes)
  assert(FIGHT.rpg_fire_allowed(rpg_npc, foe:position(), F.time()) == false,
    "FIGHT.rpg_fire_allowed must be false at 10 m (< 15 m)")

  local sc = F.scheme(rpg_npc)
  -- Run multiple ticks and assert evaluator_squad_combat stays true (NO abort to C++ combat!) & zero fire1
  for tick = 1, 5 do
    F.tick(men, 200)
    assert(sc.ev:evaluate() == true,
      "HIGH #2: RPG-only NPC < 15 m MUST stay in evaluator_squad_combat (evaluate()==true) on tick " .. tick)
  end
  assert(fire_calls == 0,
    "HIGH #2: RPG-only NPC < 15 m must NOT fire RPG while repositioning, got fire_calls=" .. tostring(fire_calls))

  -- Control: enemy at 25 m (>= 15 m) allows RPG fire
  assert(FIGHT.rpg_fire_allowed(rpg_npc, F.vec(1200, 25), F.time()) == true,
    "control: FIGHT.rpg_fire_allowed must be true at 25 m (>= 15 m) with no close friendlies")
end)

-- ============================================================================
-- 3. MEDIUM #6: FIGHT.nav.yield_tie_blocked honors real LuaJIT userdata on ladder
-- ============================================================================
case("R32_3_yield_tie_blocked_honors_luajit_userdata_ladder_climber", function()
  local FIGHT = assert(find_upvalue(M.on_game_start, "FIGHT"), "FIGHT upvalue missing")
  local _, men = F.squad("r32_lad_sq", 0, 0, 2, 1)
  local mate = men[1]
  local mate_id = mate:id()
  local tg = F.time()

  -- Build a REAL LuaJIT userdata via newproxy(true) with id > mate_id
  local high_id = mate_id + 5000
  local ud_pos = make_vec(0, 2.0, 0)
  local ud_req = newproxy(true)
  local mt = getmetatable(ud_req)
  mt.__index = {
    id = function() return high_id end,
    name = function() return "ud_ladder_climber" end,
    alive = function() return true end,
    position = function() return ud_pos end,
    level_vertex_id = function() return 100 end,
  }
  assert(type(ud_req) == "userdata", "test requires real LuaJIT userdata via newproxy(true)")

  -- Seed FIGHT.nav.yield_requests[high_id] so yield_tie_blocked evaluates mutual tie-break
  FIGHT.nav.yield_requests = FIGHT.nav.yield_requests or {}
  FIGHT.nav.yield_requests[high_id] = { requester = mate_id, until_at = tg + 5000 }

  -- Confirm off-ladder control first: higher ID loses mutual tie-break
  assert(FIGHT.nav.on_ladder_now(ud_req) == nil, "control: ud_req must not be on ladder yet")
  assert(FIGHT.nav.yield_tie_blocked(ud_req, mate_id, tg, mate) == true,
    "control: off-ladder userdata with higher ID must lose mutual yield tie-break")

  -- Put ud_req on a ladder via on_ladder_now
  local orig_on_ladder = FIGHT.nav.on_ladder_now
  FIGHT.nav.on_ladder_now = function(obj)
    if obj == ud_req then return { id = 1, kind = "ladder" } end
    return nil
  end
  assert(FIGHT.nav.yield_tie_blocked(ud_req, mate_id, tg, mate) == false,
    "MEDIUM #6: real LuaJIT 'userdata' ladder climber MUST NOT be tie-blocked (wins yield priority over off-ladder mate)!")

  -- If BOTH ud_req and mate are on a ladder, normal ID tie-break applies
  FIGHT.nav.on_ladder_now = function(obj)
    if obj == ud_req or obj == mate then return { id = 1, kind = "ladder" } end
    return nil
  end
  assert(FIGHT.nav.yield_tie_blocked(ud_req, mate_id, tg, mate) == true,
    "control: when both climbers are on ladder, higher ID still yields to lower ID")

  FIGHT.nav.on_ladder_now = orig_on_ladder
  FIGHT.nav.yield_requests[high_id] = nil
end)

-- ============================================================================
-- 4. HIGH #4: gw_smart_cover.release bans & step() 12s ban blocks instant re-entry
-- ============================================================================
case("R32_4_smart_cover_release_bans_and_step_no_instant_reentry", function()
  local sc_tg = 100000
  local sc_sees = true
  local sc_ray_hit = -1
  local in_sc = true
  local dest_sc = "sc_blind_1"
  local sc_prof_env = make_env({ move = { run = 2, stand = 1, standing = 1, crouch = 0 } })
  load_script("gamedata/scripts/gw_smart_cover_profiles.script", sc_prof_env)
  local sc_defs = sc_prof_env.definitions()
  sc_defs.combat_front = { loopholes = { { id = "lh_1", fov_direction = make_vec(1, 0, 0) } } }
  local lh_id = "lh_1"

  local sc_wpn = {
    id = function() return 9600 end,
    section = function() return "wpn_ak74" end,
    clsid = function() return 10 end,
    get_ammo_in_magazine = function() return 30 end,
    get_ammo_total = function() return 90 end,
    get_state = function() return 1 end,
  }
  local sc_npc = {
    id = function() return 9500 end,
    name = function() return "sc_r32_npc" end,
    alive = function() return true end,
    position = function() return make_vec(0, 0, 0) end,
    level_vertex_id = function() return 100 end,
    game_vertex_id = function() return 1 end,
    active_item = function() return sc_wpn end,
    best_weapon = function() return sc_wpn end,
    see = function() return sc_sees end,
    memory_time = function() return sc_tg - 500 end,
    in_smart_cover = function() return in_sc end,
    get_dest_smart_cover_name = function() return dest_sc end,
    set_smart_cover_target_idle = function() end,
    set_smart_cover_target_fire = function() end,
    set_smart_cover_target_default = function() end,
    set_smart_cover_target_lookout = function() end,
    set_smart_cover_target_selector = function() end,
    set_smart_cover_target = function() end,
    set_dest_smart_cover = function(_, name) dest_sc = name end,
    set_dest_loophole = function() end,
    use_smart_covers_only = function() end,
    set_movement_type = function() end,
    set_sight = function() end,
    set_item = function() end,
    accessible = function() return true end,
    get_visual_name = function() return "actors\\stalker_csky\\stalker_csky_1" end,
    in_loophole_fov = function() return true end,
    in_loophole_range = function() return true end,
    in_current_loophole_fov = function() return true end,
    in_current_loophole_range = function() return true end,
    character_community = function() return "csky" end,
    relation = function() return 2 end,
    in_smart_cover_loophole = function() return true end,
  }
  local sc_foe = {
    id = function() return 9502 end,
    alive = function() return true end,
    position = function() return make_vec(0, 0, 30) end,
    character_community = function() return "monolith" end,
  }
  local se_cover = {
    id = 9501,
    position = make_vec(0, 0, 0),
    m_level_vertex_id = 100,
    m_game_vertex_id = 1,
    angle = make_vec(0, -math.pi / 2, 0),
    description = function() return "combat_front" end,
    section_name = function() return "smart_cover" end,
    loopholes = { [lh_id] = true },
  }
  local sc_cover_obj = {
    id = function() return 9501 end,
    name = function() return "sc_blind_1" end,
    position = function() return make_vec(0, 0, 0) end,
  }

  local sc_env = make_env({
    time_global = function() return sc_tg end,
    IsStalker = function(o) return o ~= nil end,
    IsMonster = function() return false end,
    IsWeapon = function(w) return w == sc_wpn end,
    IsWounded = function() return false end,
    IsPistol = function() return false end,
    game_object = { enemy = 2, friend = 0 },
    db = {
      used_level_vertex_ids = {},
      storage = {
        [9500] = {
          object = sc_npc,
          smartcover = { cover_name = "sc_blind_1", loophole_name = lh_id },
          state_mgr = { target_state = "smartcover" },
        },
      },
    },
    state_mgr = { set_state = function() end },
    clsid = { wpn_ak74 = 10 },
    move = { stand = 1, walk = 3, run = 2, standing = 1, crouch = 0 },
    look = { fire_point = 1, danger = 2 },
    object = { fire1 = 1, aim1 = 2, idle = 3 },
    utils = { level_vertex_position = function() return make_vec(0, 0, 0) end, debug = function() end },
    level = {
      name = function() return "l12_stancia" end,
      object_by_id = function(id)
        if id == 9500 then return sc_npc end
        if id == 9501 then return sc_cover_obj end
        return nil
      end,
      vertex_id = function() return 100 end,
      vertex_in_direction = function(vid) return vid end,
      vertex_position = function() return make_vec(0, 0, 0) end,
      ray_pick_cover = function() return sc_ray_hit end,
    },
    alife = function()
      return {
        level_id = function() return 1 end,
        object = function(_, id) return id == 9501 and se_cover or nil end,
      }
    end,
    alife_object = function(id) return id == 9501 and se_cover or nil end,
    game_graph = function()
      return {
        valid_vertex_id = function() return true end,
        vertex = function() return { level_id = function() return 1 end } end,
      }
    end,
    se_smart_cover = { registered_smartcovers = { sc_blind_1 = se_cover } },
    smart_covers = { descriptions = sc_defs },
    gw_squad_tactics = {
      sample = function() return { weapon = 9600, round_at = 0 } end,
      under_fire = function() return false end,
      react = function() return nil end,
      order = function() end,
      evidence_at = function() return sc_tg - 500 end,
      safe_lane = function() return true end,
      reserve = function() end,
      indoor = function() return false end,
      recently_fired = function() return false end,
      own_sight = function() return false end,
      weapon_kind = function() return "rifle" end,
      is_sniper = function() return false end,
      firing_range = function() return 60 end,
    },
    rq_target = { rqtStatic = 1, rqtObject = 2, rqtObstacle = 4 },
    ray_pick = function()
      return {
        set_position = function() end,
        set_direction = function() end,
        set_range = function() end,
        set_flags = function() end,
        set_ignore_object = function() end,
        query = function() return sc_ray_hit >= 0 end,
        get_distance = function() return sc_ray_hit end,
      }
    end,
    ini_file = function()
      return {
        r_bool_ex = function(_, sec, _, d)
          if sec == "models" then return true end
          return d
        end,
        r_float_ex = function() return nil end,
        r_string_ex = function() return nil end,
      }
    end,
  })
  load_script("gamedata/scripts/gw_smart_cover.script", sc_env)
  sc_env.configure(sc_env.ini_file())

  local sc_units = assert(find_upvalue(sc_env.release, "units"))
  local sc_failed = assert(find_upvalue(sc_env.release, "failed"))
  local sc_claims = assert(find_upvalue(sc_env.release, "claims"))

  local function seed_unit(extra)
    in_sc = true
    dest_sc = "sc_blind_1"
    sc_units[9500] = {
      id = 9501, name = "sc_blind_1", description = "gw_tactical_low", loophole = lh_id,
      level = 1, pos = make_vec(0, 0, 0), forward = make_vec(0, 0, 1),
      entered = true, arrived = sc_tg - 4000, started = sc_tg - 5000,
      clock_at = sc_tg - 500, sample_at = sc_tg - 500,
      command = "fire", applied = "fire", phase_until = sc_tg + 5000,
      anchor = 100, role = "hold", enemy = 9502,
      storage = sc_env.db.storage[9500].smartcover,
    }
    for k, v in pairs(extra or {}) do sc_units[9500][k] = v end
    sc_claims.sc_blind_1 = 9500
    sc_failed[9500] = nil
  end

  -- (a) Direct release() ban semantics: 12000 -> +12s, true -> +30s, false/0/nil -> nil
  seed_unit()
  sc_env.release(sc_npc, sc_tg, 12000, "test 12s")
  assert(sc_failed[9500] and sc_failed[9500].until_at == sc_tg + 12000,
    "release(..., 12000) must set 12s ban")

  seed_unit()
  sc_env.release(sc_npc, sc_tg, true, "test 30s")
  assert(sc_failed[9500] and sc_failed[9500].until_at == sc_tg + 30000,
    "release(..., true) must set 30s ban")

  for _, val in ipairs({ false, 0 }) do
    seed_unit()
    sc_env.release(sc_npc, sc_tg, val, "test no ban")
    assert(sc_failed[9500] == nil, "release(..., " .. tostring(val) .. ") must NOT set failed[id]")
  end
  seed_unit()
  sc_env.release(sc_npc, sc_tg, nil, "test nil")
  assert(sc_failed[9500] == nil, "release(..., nil) must NOT set failed[id]")

  -- (b) step() exits: no_fire_ms -> 12s ban, no_sight -> 12s ban
  sc_sees, sc_ray_hit = true, -1
  seed_unit({ no_fire_ms = 12000, seen_at = sc_tg })
  sc_env.step(sc_npc, { role = "hold", anchor = 100 }, sc_foe, make_vec(0, 0, 30), sc_tg, {})
  assert(sc_failed[9500] and sc_failed[9500].until_at == sc_tg + 12000,
    "step() no_fire_ms exit must set 12s ban")

  sc_sees, sc_ray_hit = false, -1
  seed_unit({ no_sight_ms = 20000 })
  sc_env.step(sc_npc, { role = "hold", anchor = 100 }, sc_foe, make_vec(0, 0, 30), sc_tg, {})
  assert(sc_failed[9500] and sc_failed[9500].until_at == sc_tg + 12000,
    "step() no_sight exit must set 12s ban")

  -- (c) Re-entry prevention during the 12s ban window, allowed after 12s expires
  local ban_origin_tg = sc_tg
  in_sc, dest_sc = false, nil
  sc_units[9500] = nil
  sc_claims.sc_blind_1 = nil
  sc_env.db.storage[9500].gw_animated_try_at = 0

  -- At +5000ms (< 12000ms ban): step() MUST refuse re-entry into sc_blind_1
  sc_tg = ban_origin_tg + 5000
  local reentered_early = sc_env.step(sc_npc, { role = "hold", anchor = 100 }, sc_foe,
    make_vec(0, 0, 30), sc_tg, { at_cover = true, vid = 100, kind = "window" })
  assert(reentered_early == false and sc_units[9500] == nil,
    "HIGH #4: 12s ban must block instant re-entry into sc_blind_1 at +5s")

  -- At +12001ms (ban expired): step() CAN select sc_blind_1 again
  sc_tg = ban_origin_tg + 12001
  sc_env.db.storage[9500].gw_animated_try_at = 0
  local reentered_after = sc_env.step(sc_npc, { role = "hold", anchor = 100 }, sc_foe,
    make_vec(0, 0, 30), sc_tg, { at_cover = true, vid = 100, kind = "window" })
  assert(reentered_after == true and sc_units[9500] ~= nil and sc_units[9500].name == "sc_blind_1",
    "after 12s ban expires, sc_blind_1 must become selectable again")

  -- blocked_at keeps 30s ban
  sc_tg = 200000
  sc_sees, sc_ray_hit = true, 0.2
  seed_unit({ blocked_at = sc_tg - 5000 })
  sc_env.step(sc_npc, { role = "hold", anchor = 100 }, sc_foe, make_vec(0, 0, 30), sc_tg, {})
  assert(sc_failed[9500] and sc_failed[9500].until_at == sc_tg + 30000,
    "step() blocked_at exit must preserve 30s ban")
end)

-- ============================================================================
-- 5. HIGH #3: state_mgr_weapon.get_queue_params (28 Hz cache, zombied, aim_time)
-- ============================================================================
case("R32_5_state_mgr_weapon_queue_cache_zombied_and_aim_override", function()
  local now = 100000
  local rand_seq = { 2, 700, 5, 1100, 1, 450, 4, 900, 3, 600 }
  local rand_idx = 0
  local rand_calls = 0

  local fqp_regular = {
    auto_min_queue_size_medium = 1, auto_max_queue_size_medium = 6,
    auto_min_queue_interval_medium = 400, auto_max_queue_interval_medium = 1200,
    auto_min_queue_size_close = 3, auto_max_queue_size_close = 8,
    auto_min_queue_interval_close = 200, auto_max_queue_interval_close = 500,
  }
  local fqp_zombied = {
    auto_min_queue_size_medium = 12, auto_max_queue_size_medium = 12,
    auto_min_queue_interval_medium = 150, auto_max_queue_interval_medium = 150,
  }
  local cur_aim = 350
  local wpn_id = 501
  local enemy_z = 22 -- medium band (15 <= d < 30)
  local npc_sec = "stalker"

  local w_env = make_env({
    time_global = function() return now end,
    clsid = { wpn_ak74 = 12 },
    db = { storage = { [701] = {} } },
    gw_squad_tactics = { weapon_kind = function() return "rifle" end },
    math = setmetatable({
      random = function(a, b)
        rand_calls = rand_calls + 1
        rand_idx = (rand_idx % #rand_seq) + 1
        local v = rand_seq[rand_idx]
        if a and b then
          if v < a then v = a end
          if v > b then v = b end
          return v
        end
        return v
      end,
    }, { __index = math }),
    system_ini = function()
      return {
        section_exist = function(_, s)
          return s == "fire_queue_params" or s == "fire_queue_params_zombied"
        end,
        r_string_ex = function(_, s, k)
          if s == "stalker_zombied" and k == "fire_queue_section" then
            return "fire_queue_params_zombied"
          end
          return nil
        end,
        r_float_ex = function(_, s, k)
          if s == "fire_queue_params" then return fqp_regular[k] end
          if s == "fire_queue_params_zombied" then return fqp_zombied[k] end
          return nil
        end,
      }
    end,
  })
  load_script("gamedata/scripts/state_mgr_weapon.script", w_env)

  local wpn = {
    id = function() return wpn_id end,
    section = function() return "wpn_ak74" end,
    clsid = function() return 12 end,
  }
  local enemy = { position = function() return make_vec(0, 0, enemy_z) end }
  local npc = {
    id = function() return 701 end,
    section = function() return npc_sec end,
    position = function() return make_vec(0, 0, 0) end,
    best_weapon = function() return wpn end,
    best_enemy = function() return enemy end,
    aim_time = function(_, _, val)
      if val ~= nil then cur_aim = val end
      return cur_aim
    end,
  }

  -- (a) Initial roll & override[3]==0 applied while saving old_aim_time==350 bound to wpn_id
  local s0, i0 = w_env.get_queue_params(npc, {}, { 8, 150, 0 })
  assert(s0 == 2 and i0 == 700, "initial roll expected (2, 700), got " .. tostring(s0) .. "," .. tostring(i0))
  assert(cur_aim == 0 and w_env.db.storage[701].old_aim_time == 350 and
    w_env.db.storage[701].old_aim_time_wpn_id == 501,
    "override[3]==0 must apply aim_time=0 and save old_aim_time=350 bound to wpn_id=501")
  local rolls_after_init = rand_calls

  -- (b) 28 Hz cache stability across 19 ticks (every 35 ms -> +665 ms < 700 ms): ZERO re-rolls!
  for tick = 1, 19 do
    now = 100000 + tick * 35
    local st_s, st_i = w_env.get_queue_params(npc, {}, { 8, 150, 0 })
    assert(st_s == s0 and st_i == i0,
      "28 Hz tick " .. tick .. " must return cached (2, 700), got " .. tostring(st_s) .. "," .. tostring(st_i))
  end
  assert(rand_calls == rolls_after_init,
    "28 Hz ticks inside until_tg must NOT re-roll math.random (delta=" .. (rand_calls - rolls_after_init) .. ")")

  -- (c) Still cached at 100700 (< 100920 because R33 ttl = q_size * 110 + q_int = 920 ms), re-rolls at >= 100920
  now = 100700
  local sh_s, sh_i = w_env.get_queue_params(npc, {}, { 8, 150, 0 })
  assert(sh_s == s0 and sh_i == i0 and rand_calls == rolls_after_init,
    "at 100700 (< until_tg=100920) must hold cached (2, 700), got " .. tostring(sh_s) .. "," .. tostring(sh_i))
  now = 100920
  local s1, i1 = w_env.get_queue_params(npc, {}, { 8, 150, 0 })
  assert(s1 == 5 and i1 == 1100 and rand_calls > rolls_after_init,
    "at tg >= until_tg (100920) must re-roll new burst (5, 1100), got " .. tostring(s1) .. "," .. tostring(i1))

  -- (d) Immediate invalidation on band change (close: 8 m) and wpn_id change
  now = 100955 -- well inside new until_tg (100920 + 5*110 + 1100 = 102570)
  enemy_z = 8 -- close band
  local sc_s, sc_i = w_env.get_queue_params(npc, {}, { 8, 150, 0 })
  assert(w_env.db.storage[701]._fq_cache.band == "close" and sc_s >= 3 and sc_i <= 500,
    "band change must invalidate _fq_cache immediately")
  enemy_z = 22
  wpn_id = 502
  local rolls_pre_wpn = rand_calls
  w_env.get_queue_params(npc, {}, { 8, 150, 0 })
  assert(rand_calls > rolls_pre_wpn and w_env.db.storage[701]._fq_cache.wpn_id == 502,
    "wpn_id change must invalidate _fq_cache immediately")

  -- (e) stalker_zombied resolves fire_queue_params_zombied
  npc_sec = "stalker_zombied"
  local zs, zi = w_env.get_queue_params(npc, {}, { 8, 150, 0 })
  assert(zs == 12 and zi == 150 and w_env.db.storage[701]._fq_cache.sec == "fire_queue_params_zombied",
    "stalker_zombied must resolve fire_queue_params_zombied (12, 150), got " .. tostring(zs) .. "," .. tostring(zi))

  -- (f) override[3] == nil restores old_aim_time == 350; override == nil restores & clears _fq_cache
  -- Reset wpn_id back to 501 with cur_aim=350 -> apply 0 -> restore via override[3]==nil -> apply 0 -> restore via nil
  wpn_id = 503
  cur_aim = 350
  w_env.db.storage[701].old_aim_time = nil
  w_env.db.storage[701].old_aim_time_wpn_id = nil
  w_env.get_queue_params(npc, {}, { 8, 150, 0 })
  assert(cur_aim == 0 and w_env.db.storage[701].old_aim_time == 350, "re-apply override[3]==0")
  w_env.get_queue_params(npc, {}, { 8, 150 })
  assert(cur_aim == 350 and w_env.db.storage[701].old_aim_time == nil,
    "override[3]==nil must restore old_aim_time=350")
  w_env.get_queue_params(npc, {}, { 8, 150, 0 })
  assert(cur_aim == 0 and w_env.db.storage[701]._fq_cache ~= nil, "override[3]==0 populated cache")
  local ds, di = w_env.get_queue_params(npc, {}, nil)
  assert(ds == 3 and di == 1000 and cur_aim == 350 and w_env.db.storage[701]._fq_cache == nil,
    "override==nil must restore old_aim_time=350, clear _fq_cache, and return 3, 1000")
end)

-- ============================================================================
-- 6. MEDIUM #8: state_mgr orphan-lock recovery & MARKER_IDLE==3 immunity
-- ============================================================================
case("R32_6_state_mgr_orphan_lock_recovery_and_marker_idle_immunity", function()
  local now = 10000
  local anim_cnt = 0
  local planner_cid = nil

  local common = {
    time_global = function() return now end,
    xr_actions_id = { alife = 5000, state_mgr = 2000, stohe_meet_base = 3000 },
    xr_evaluators_id = { state_mgr = 2100, stohe_meet_base = 3100, smartcover_action = 3200 },
    xrs_facer = { actid_facer = 8001, actid_steal_up_facer = 8002 },
    xr_danger = { actid = 8003 },
    stalker_ids = {
      action_combat_planner = 100, action_danger_planner = 101,
      action_anomaly_planner = 102, action_alife_planner = 5000,
      action_gather_items = 103, property_alive = 1,
    },
    game_object = { level_path = 1, game_path = 2, patrol_path = 3, dummy = 0 },
    move = { stand = 0, walk = 1, run = 2, standing = 1, crouch = 2, line = 1 },
    anim = { free = 0, danger = 1, panic = 2 },
    look = { path_dir = 1, danger = 2, fire_point = 3, cur_dir = 4 },
    object = { idle = 0, aim1 = 1, fire1 = 2, strap = 3, drop = 4 },
    body_state = { standing = 1, crouch = 2 },
    state_lib = { states = { idle = { movement = 0, animation = "sit", animstate = "sit" } } },
    state_mgr_weapon = { get_weapon = function() return nil end, strappable_weapon = function() return false end },
    state_mgr_direction = { look_object_type = function() return false end, look_at_object = function() end },
    state_mgr_bodystate = {},
    state_mgr_mental = {},
    state_mgr_movement = {},
    state_mgr_smartcover = {},
    state_mgr_goap = { operators = { locked_animation = 701, locked_animstate = 702 }, properties = {} },
    state_mgr_animation_list = { animations = {} },
    state_mgr_animstate_list = { animations = {} },
    db = { storage = {} },
    utils = { debug = function() end },
    level = { object_by_id = function() return nil end },
    xr_wounded = { is_wounded = function() return false end },
    alife = function() return { object = function() return nil end } end,
  }

  local sm_env = make_env(common)
  sm_env.state_mgr = sm_env
  load_script("gamedata/scripts/state_mgr.script", sm_env)
  local an_env = make_env(common)
  load_script("gamedata/scripts/state_mgr_animation.script", an_env)
  local as_env = make_env(common)
  load_script("gamedata/scripts/state_mgr_animstate.script", as_env)

  local npc = {
    id = function() return 8801 end,
    alive = function() return true end,
    animation_count = function() return anim_cnt end,
    clear_animations = function() end,
  }

  local function make_channel(marker)
    local ch = {
      states = { current_state = "sit", target_state = "sit", anim_marker = marker },
      reset_calls = 0,
      ctrl_calls = 0,
    }
    function ch:set_state(s, fast)
      if s == nil and fast == true then self.reset_calls = self.reset_calls + 1 end
    end
    function ch:set_control() self.ctrl_calls = self.ctrl_calls + 1 end
    return ch
  end

  local function make_st(anim_mk, astate_mk)
    local st = {
      combat = false,
      alife = false,
      target_state = "idle",
      animation = make_channel(anim_mk),
      animstate = make_channel(astate_mk),
      invalidate_calls = 0,
      planner = {
        initialized = function() return planner_cid ~= nil end,
        current_action_id = function() return planner_cid end,
      },
    }
    function st:invalidate_caches()
      self.invalidate_calls = self.invalidate_calls + 1
      self.__animstate_eval_ttl = nil
    end
    return st
  end

  -- (a) act_state_mgr_locked recovers orphan anim_marker == 1 and 2 at >= 1500 ms for both channels
  for _, spec in ipairs({
    { name = "state_mgr_locked_animation", key = "animation", mk = 1, cid = nil },
    { name = "state_mgr_locked_animation", key = "animation", mk = 2, cid = nil },
    { name = "state_mgr_locked_animstate", key = "animstate", mk = 1, cid = nil },
    { name = "state_mgr_locked_animstate", key = "animstate", mk = 2, cid = nil },
    { name = "state_mgr_locked", key = "animstate", mk = 1, cid = 702 }, -- planner cid fallback
  }) do
    planner_cid = spec.cid
    local st = make_st(spec.key == "animation" and spec.mk or nil, spec.key == "animstate" and spec.mk or nil)
    local act = sm_env.act_state_mgr_locked(spec.name, st)
    act.object = npc
    anim_cnt = 0
    now = 10000
    act:initialize()
    act:execute() -- starts timer at 10000
    now = 11499
    act:execute() -- 1499 ms (< 1500 ms) -> MUST NOT clear yet
    assert(st[spec.key].states.anim_marker == spec.mk and st[spec.key].reset_calls == 0,
      spec.name .. " mk=" .. spec.mk .. " must hold during <1500ms grace")

    -- Non-zero animation_count() resets grace timer!
    anim_cnt = 1
    now = 11500
    act:execute()
    anim_cnt = 0
    now = 11600
    act:execute() -- restarts timer at 11600
    now = 13099
    act:execute() -- 1499 ms since restart -> still held
    assert(st[spec.key].states.anim_marker == spec.mk and st[spec.key].reset_calls == 0,
      spec.name .. " mk=" .. spec.mk .. " must reset timer after animation_count() > 0")

    -- At >= 1500 ms continuous animation_count()==0 -> recovers cleanly!
    now = 13100
    act:execute()
    assert(st[spec.key].reset_calls == 1, spec.name .. " must call set_state(nil, true)")
    assert(st[spec.key].states.anim_marker == nil and st[spec.key].states.current_state == nil and
      st[spec.key].states.target_state == nil,
      spec.name .. " must clear anim_marker, current_state, target_state")
    assert(st.invalidate_calls == 1, spec.name .. " must call st:invalidate_caches()")
  end

  -- (b) Skips recovery when alife==true, combat==true, or locked_external/locked_smartcover
  for _, skip_spec in ipairs({
    { name = "state_mgr_locked_animation", alife = true, combat = false },
    { name = "state_mgr_locked_animation", alife = false, combat = true },
    { name = "state_mgr_locked_external", alife = false, combat = false },
    { name = "state_mgr_locked_smartcover", alife = false, combat = false },
  }) do
    planner_cid = 701
    local st = make_st(1, 1)
    st.alife, st.combat = skip_spec.alife, skip_spec.combat
    local act = sm_env.act_state_mgr_locked(skip_spec.name, st)
    act.object = npc
    anim_cnt = 0
    now = 20000; act:initialize(); act:execute()
    now = 25000; act:execute()
    assert(st.animation.states.anim_marker == 1 and st.animation.reset_calls == 0,
      "must skip orphan recovery for " .. skip_spec.name .. " alife=" .. tostring(skip_spec.alife) .. " combat=" .. tostring(skip_spec.combat))
  end

  -- (c) MARKER_IDLE == 3 immunity in act_state_mgr_locked (never clears MARKER_IDLE even after 6000ms)
  planner_cid = nil
  anim_cnt = 0
  local st3 = make_st(3, 3)

  local lk_an = sm_env.act_state_mgr_locked("state_mgr_locked_animation", st3); lk_an.object = npc
  local lk_as = sm_env.act_state_mgr_locked("state_mgr_locked_animstate", st3); lk_as.object = npc
  now = 30000; lk_an:initialize(); lk_an:execute(); lk_as:initialize(); lk_as:execute()
  now = 36000; lk_an:execute(); lk_as:execute()
  assert(st3.animation.states.anim_marker == 3 and st3.animation.reset_calls == 0 and
    st3.animstate.states.anim_marker == 3 and st3.animstate.reset_calls == 0,
    "act_state_mgr_locked MUST NOT clear MARKER_IDLE == 3 even after 6000ms")

  -- (d) R15 Trace 1 preservation: start/stop:execute() recover lost-callback MARKER_IDLE==3 (and 1/2)
  --     when animation_count() == 0, while NOT clearing when animation_count() > 0
  anim_cnt = 1
  local st3_playing = make_st(3, 3)
  local an_stop_play = an_env.act_state_mgr_animation_stop("an_stop_play", st3_playing); an_stop_play.object = npc
  local as_stop_play = as_env.act_state_mgr_animstate_stop("as_stop_play", st3_playing); as_stop_play.object = npc
  an_stop_play:execute()
  as_stop_play:execute()
  assert(st3_playing.animation.states.anim_marker == 3 and st3_playing.animation.reset_calls == 0 and
    st3_playing.animstate.states.anim_marker == 3 and st3_playing.animstate.reset_calls == 0,
    "start/stop must NOT force-reset MARKER_IDLE == 3 while animation_count() > 0")

  anim_cnt = 0
  for _, mk in ipairs({ 1, 2, 3 }) do
    local st_stop = make_st(mk, mk)
    local an_stop = an_env.act_state_mgr_animation_stop("an_stop_" .. mk, st_stop); an_stop.object = npc
    local as_stop = as_env.act_state_mgr_animstate_stop("as_stop_" .. mk, st_stop); as_stop.object = npc
    an_stop:execute()
    as_stop:execute()
    assert(st_stop.animation.states.anim_marker == nil and st_stop.animation.reset_calls == 1,
      "animation_stop must recover lost-callback anim_marker==" .. mk .. " when animation_count()==0")
    assert(st_stop.animstate.states.anim_marker == nil and st_stop.animstate.reset_calls == 1,
      "animstate_stop must recover lost-callback anim_marker==" .. mk .. " when animation_count()==0")

    local st_start = make_st(mk, mk)
    local an_start = an_env.act_state_mgr_animation_start("an_start_" .. mk, st_start); an_start.object = npc
    local as_start = as_env.act_state_mgr_animstate_start("as_start_" .. mk, st_start); as_start.object = npc
    an_start:execute()
    as_start:execute()
    assert(st_start.animation.states.anim_marker == nil and st_start.animation.reset_calls == 1,
      "animation_start must recover lost-callback anim_marker==" .. mk .. " when animation_count()==0")
    assert(st_start.animstate.states.anim_marker == nil and st_start.animstate.reset_calls == 1,
      "animstate_start must recover lost-callback anim_marker==" .. mk .. " when animation_count()==0")
  end
end)

-- ============================================================================
-- 7. MEDIUM #5 + LOW #10: xr_help_wounded -> xr_wounded.eat_medkit(patient, true)
-- ============================================================================
case("R32_7_help_wounded_from_helper_heal_and_self_heal_cap", function()
  local released_ids = {}
  local server_objs = {}
  local next_se_id = 50000

  local function make_patient(pid, hp, has_personal_medkit)
    local personal_med_id = has_personal_medkit and (pid * 10 + 9) or nil
    if personal_med_id then
      server_objs[personal_med_id] = { id = personal_med_id, section = "medkit" }
    end
    local p = {
      health = hp,
      bleeding = 0.2,
      psy_health = 1.0,
      obj_scan_calls = 0,
      id = function() return pid end,
      name = function() return "patient_" .. pid end,
      alive = function() return true end,
      position = function() return make_vec(0, 0, 0) end,
      level_vertex_id = function() return 100 end,
      game_vertex_id = function() return 1 end,
      set_health_ex = function(self, v) self.health = v end,
      object = function(self, sec)
        self.obj_scan_calls = self.obj_scan_calls + 1
        if has_personal_medkit and sec == "medkit" and not released_ids[personal_med_id] then
          return { id = function() return personal_med_id end }
        end
        return nil
      end,
    }
    return p, personal_med_id
  end

  local pat1, pat1_med = make_patient(6101, 0.12, true)  -- helper target WITH personal medkit
  local pat2 = make_patient(6102, 0.12, false)           -- self-heal WITHOUT medkit
  local pat3, pat3_med = make_patient(6103, 0.12, true)  -- self-heal WITH personal medkit
  local helper = {
    id = function() return 6100 end,
    name = function() return "helper_6100" end,
    alive = function() return true end,
    position = function() return make_vec(1, 0, 0) end,
    character_rank = function() return 500 end,
    set_character_rank = function() end,
    relation = function() return 0 end,
    iterate_inventory = function() end,
  }

  local shared_db = {
    actor = { id = function() return 0 end },
    storage = {
      [6100] = { object = helper, help_wounded = { selected_id = 6101, healing_id = 6101 }, state_mgr = {} },
      [6101] = { object = pat1 },
      [6102] = { object = pat2 },
      [6103] = { object = pat3 },
    },
  }

  local common = {
    time_global = function() return 100000 end,
    IsStalker = function(o) return o ~= nil end,
    IsWounded = function(o) return o ~= nil and (o.health or 1) < 0.3 end,
    game_object = { enemy = 2, friend = 0 },
    db = shared_db,
    alife = function()
      return {
        create = function(_, sec)
          next_se_id = next_se_id + 1
          local o = { id = next_se_id, section = sec }
          server_objs[next_se_id] = o
          return o
        end,
      }
    end,
    alife_object = function(id) return server_objs[id] end,
    alife_release = function(se)
      if se and se.id then
        released_ids[se.id] = true
        server_objs[se.id] = nil
      end
    end,
    level = {
      object_by_id = function(id)
        return shared_db.storage[id] and shared_db.storage[id].object or nil
      end,
    },
    xr_sound = { set_sound_play = function() end },
    utils = { save_var = function() end, load_var = function() return nil end, debug = function() end },
    state_mgr = { get_state = function() return "help_wounded" end, set_state = function() end },
    xr_actions_id = { alife = 5000, sid_help_wounded = 6000 },
    xr_evaluators_id = { sid_help_wounded = 6100 },
    stalker_ids = {},
    alun_utils = { collect_sections = function() return {} end },
    ini_file = function()
      return {
        r_bool_ex = function(_, _, _, d) return d end,
        r_float_ex = function() return nil end,
      }
    end,
  }

  local w_env = make_env(common)
  load_script("gamedata/scripts/xr_wounded.script", w_env)
  local hw_env = make_env(common)
  hw_env.xr_wounded = w_env
  load_script("gamedata/scripts/xr_help_wounded.script", hw_env)

  -- Attach real Cwound_manager instances to patients
  for _, p in ipairs({ pat1, pat2, pat3 }) do
    local wst = { hp_state = {}, hp_state_see = {}, hp_victim = {}, hp_cover = {}, hp_fight = {}, psy_state = {} }
    local wm = w_env.Cwound_manager(p, wst)
    wm.can_use_medkit = true
    wst.wound_manager = wm
    shared_db.storage[p:id()].wounded = wst
  end

  -- (a) Helper flow: help_wounded -> xr_wounded.eat_medkit(pat1, true)
  local help_fn = assert(find_upvalue(hw_env, "help_wounded") or hw_env.help_wounded,
    "help_wounded function must be present in xr_help_wounded.script")
  local spawned_before = next_se_id
  help_fn(helper)

  assert(pat1.health == 1,
    "MEDIUM #5: helper heal must restore patient health to 1.0, got " .. tostring(pat1.health))
  assert(pat1.obj_scan_calls == 0,
    "MEDIUM #5: helper heal (from_helper=true) must NOT scan patient inventory, scans=" .. pat1.obj_scan_calls)
  assert(not released_ids[pat1_med] and server_objs[pat1_med] ~= nil,
    "MEDIUM #5: patient's personal medkit must remain UNTOUCHED when healed by helper")
  assert(next_se_id == spawned_before + 1 and released_ids[next_se_id] == true,
    "helper's temporary se_medkit must still be cleaned up as leftover")

  -- (b) Self-heal fallback WITHOUT personal medkit caps at 0.45 (R33)
  w_env.eat_medkit(pat2)
  assert(math.abs(pat2.health - 0.45) < 1e-6,
    "self-heal without personal medkit must cap at 0.45, got " .. tostring(pat2.health))

  -- (c) Self-heal WITH personal medkit heals to 1.0 and consumes patient's medkit
  w_env.eat_medkit(pat3)
  assert(pat3.health == 1 and released_ids[pat3_med] == true,
    "self-heal with personal medkit must heal to 1.0 and release personal medkit")

  -- (d) Redundant dying_hit removed in xr_help_wounded.script while new_hit (1200ms) remains
  local hw_src = read_all("gamedata/scripts/xr_help_wounded.script")
  assert(not hw_src:find("dying_hit", 1, true),
    "LOW #10: redundant dying_hit must be removed from xr_help_wounded.script")
  assert(hw_src:find("recently_hit(npc:id(), 1200)", 1, true),
    "xr_help_wounded.script must keep new_hit (1200ms) check")
end)

-- ============================================================================
-- 8. MEDIUM #7: sim_offline_control grow_packed_zombied_entry
-- ============================================================================
case("R32_8_sim_offline_control_grow_packed_zombied_entry", function()
  local rand_val = 5 -- <= 12 (OFFLINE_RAISE_CHANCE)
  local dead_on_offline_kill_with_entry = 0
  local live_zombied_kill_calls = 0

  local soc_env = make_env({
    time_global = function() return 100000 end,
    math = setmetatable({
      random = function(a, b)
        if a == 100 and b == nil then return rand_val end
        if a == 30 and b == 70 then return 30 end -- guarantees packed garrison wins roll in live battle test
        return a or 0.1
      end,
    }, { __index = math }),
    gw_zombied = {
      OFFLINE_MAX_ZOMBIED_SQUAD_SIZE = 6,
      OFFLINE_RAISE_CHANCE = 12,
      on_offline_kill = function(winner)
        if winner and winner.npc_count ~= nil and winner.player_id == nil then
          dead_on_offline_kill_with_entry = dead_on_offline_kill_with_entry + 1
        else
          live_zombied_kill_calls = live_zombied_kill_calls + 1
        end
      end,
    },
    is_squad_monster = { monster = true, snork = true },
    IsMonster = function(o) return o and o.is_monster == true end,
    axr_companions = { companion_squads = { [999] = true }, non_task_companions = { [888] = true } },
    get_object_story_id = function(id) return id == 777 and "story_obj" or nil end,
    story_objects = { get_story_objects_registry = function() return { get_story_id = function() return nil end } end },
    game_graph = function()
      return {
        valid_vertex_id = function() return true end,
        vertex = function(_, gv) return { level_id = function() return gv end } end,
      }
    end,
    sim_combat_manager = { notify_if_offline_npc_killed_faction_leader = function() end },
    sim_tables = { active_factions = {}, relations = {}, squads_power_by_rank = { zombied = { novice = 10 } } },
    SIMBOARD = { smarts = {} },
    utils = { debug = function() end },
    alife = function() return { level_id = function() return 1 end } end,
    alife_object = function() return nil end,
    IsSmart = function(o) return o ~= nil and o.id == 300 end,
    IsSquad = function(o) return o ~= nil and o.id == 600 end,
    sim_garrison_pack = {},
    sim_offline_to_online = {},
    sim_smart = {},
    axr_main = { config = { r_value = function(_, _, _, _, def) return def or 1 end } },
  })
  load_script("gamedata/scripts/sim_offline_control.script", soc_env)

  local grow_fn = assert(find_upvalue(soc_env.squad_on_update, "grow_packed_zombied_entry"),
    "grow_packed_zombied_entry upvalue must exist in sim_offline_control.script")
  local meta_tick_fn = assert(find_upvalue(soc_env.squad_on_update, "meta_combat_tick"),
    "meta_combat_tick upvalue must exist")

  soc_env.packed_npc_on_level = { [17] = { zombied = 2 } }
  local smart = { id = 300, m_game_vertex_id = 17, name = function() return "aes_smart" end, position = make_vec(0, 0, 0) }
  local entry = { faction = "zombied", section = "zombied_sim_squad_novice", npc_count = 2, power = 24 }
  local loser_sq = {
    id = 500, current_level_id = 17,
    get_squad_community = function() return "csky" end,
    section_name = function() return "csky_sim_squad_novice" end,
  }
  local se_victim = { id = 501, section_name = function() return "sim_default_csky_1" end }

  -- (a) Growth increments npc_count, scales power, and updates packed_npc_on_level
  local prev_power = entry.power
  local grew = grow_fn(smart, entry, loser_sq, se_victim, "csky")
  assert(grew == true, "packed zombied kill must grow entry")
  assert(entry.npc_count == 3, "npc_count must increment 2 -> 3, got " .. tostring(entry.npc_count))
  assert(entry.power > prev_power, "entry.power must scale upward (" .. prev_power .. " -> " .. tostring(entry.power) .. ")")
  assert(soc_env.packed_npc_on_level[17].zombied == 3,
    "packed_npc_on_level[17].zombied must increment 2 -> 3, got " .. tostring(soc_env.packed_npc_on_level[17].zombied))

  -- (b) Respects cap 6 (OFFLINE_MAX_ZOMBIED_SQUAD_SIZE)
  entry.npc_count = 6
  assert(grow_fn(smart, entry, loser_sq, se_victim, "csky") == false and entry.npc_count == 6,
    "must enforce OFFLINE_MAX_ZOMBIED_SQUAD_SIZE cap of 6")

  -- (c) Respects chance (12) and guards (non-zombied winner, zombied/monster victim, protected section, companion, story_id)
  entry.npc_count = 3
  rand_val = 13
  assert(grow_fn(smart, entry, loser_sq, se_victim, "csky") == false and entry.npc_count == 3,
    "roll 13 > 12 must not grow")
  rand_val = 12
  assert(grow_fn(smart, { faction = "monolith", section = "monolith_sim_squad", npc_count = 2, power = 20 },
    loser_sq, se_victim, "csky") == false, "non-zombied entry must not grow")
  assert(grow_fn(smart, entry, loser_sq, se_victim, "zombied") == false, "zombied victim must not grow")
  assert(grow_fn(smart, entry, loser_sq, se_victim, "monster") == false, "monster faction victim must not grow")
  assert(grow_fn(smart, entry, loser_sq, { id = 502, is_monster = true, section_name = function() return "snork" end }, "csky") == false,
    "IsMonster(se_victim) must not grow")
  assert(grow_fn(smart, entry, loser_sq, { id = 503, section_name = function() return "csky_leader" end }, "csky") == false,
    "protected victim section (leader) must not grow")
  assert(grow_fn(smart, { faction = "zombied", section = "zombied_unik_squad", npc_count = 2, power = 20 },
    loser_sq, se_victim, "csky") == false, "protected entry section (unik) must not grow")
  assert(grow_fn(smart, entry, { id = 999, get_squad_community = function() return "csky" end }, se_victim, "csky") == false,
    "companion squad must not grow")
  assert(grow_fn(smart, entry, loser_sq, { id = 777, section_name = function() return "sim_default_csky_1" end }, "csky") == false,
    "story_id victim must not grow")

  -- (d) Live battle path: meta_combat_tick grows packed zombied entry and NEVER calls dead on_offline_kill(entry, ...)
  local live_entry = { faction = "zombied", section = "zombied_sim_squad_novice", npc_count = 2, power = 60 }
  local removed_members = {}
  local members = { { id = 601 }, { id = 602 } }
  local live_sq = {
    id = 600, current_level_id = 17, player_id = "csky", power = 10,
    position = make_vec(0, 0, 0),
    online = false,
    registered_in_simultaion = true,
    meta_combat_smart_id = smart.id,
    gw_meta_roll_at = 90000,
    name = function() return "csky_squad_600" end,
    npc_count = function() return #members end,
    get_squad_community = function() return "csky" end,
    section_name = function() return "csky_sim_squad_novice" end,
    squad_members = function()
      local i = 0
      return function() i = i + 1; return members[i] end
    end,
    remove_npc = function(_, vid)
      removed_members[vid] = true
      for i = #members, 1, -1 do
        if members[i].id == vid then table.remove(members, i); break end
      end
    end,
  }
  soc_env.alife_object = function(id)
    if id == smart.id then return smart end
    if id == live_sq.id then return live_sq end
    return { id = id, section_name = function() return "sim_default_csky_1" end }
  end
  soc_env.sim_garrison_pack = {
    get_meta_entries = function() return { live_entry } end,
    is_combat_meta_entry = function() return true end,
    damage_meta_entry = function() return false end,
    get_meta_smart_ids_on_level = function() return { [smart.id] = true } end,
  }
  soc_env.game_relations = {
    is_factions_enemies = function(a, b) return a ~= b end,
    get_factions_community = function(a, b) return a ~= b and -1000 or 1000 end,
  }
  soc_env.sim_tables = {
    active_factions = { csky = true, zombied = true },
    relations = { csky = { zombied = -1000 } },
    squads_power_by_rank = { zombied = { novice = 10 } },
  }
  soc_env.squads_by_level = { [17] = { [600] = true } }
  soc_env.ocs_power_table = { [600] = 10 }
  rand_val = 1
  meta_tick_fn(live_sq)
  assert(live_entry.npc_count == 3,
    "live meta_combat_tick must grow packed zombied entry (2 -> 3), got " .. tostring(live_entry.npc_count))
  assert(dead_on_offline_kill_with_entry == 0,
    "must NEVER call dead gw_zombied.on_offline_kill(entry, ...) with meta-entry table")
end)

-- ============================================================================
-- 9. LOW #9: gw_location_pack_data.labs keeps {24,25,26} & release_ids_manager skips them
-- ============================================================================
case("R32_9_labs_preservation_and_release_ids_manager_protection", function()
  local pack_env = make_env()
  load_script("gamedata/scripts/gw_location_pack_data.script", pack_env)

  local labs_set = {}
  for _, lid in ipairs(pack_env.labs or {}) do labs_set[lid] = true end
  for _, req in ipairs({ 20, 21, 22, 23, 24, 25, 26, 29, 31 }) do
    assert(labs_set[req], "gw_location_pack_data.labs must include underground level " .. req)
  end

  local removed_squads, removed_meta = {}, {}
  local squads = {
    [1020] = { id = 1020, current_action = 1 },
    [1021] = { id = 1021, current_action = 1 },
    [1024] = { id = 1024, current_action = 1 },
    [1025] = { id = 1025, current_action = 1 },
    [1026] = { id = 1026, current_action = 1 },
    [1031] = { id = 1031, current_action = 1 },
  }
  local smarts = {
    [2020] = { id = 2020, m_game_vertex_id = 20 },
    [2021] = { id = 2021, m_game_vertex_id = 21 },
    [2024] = { id = 2024, m_game_vertex_id = 24 },
    [2025] = { id = 2025, m_game_vertex_id = 25 },
    [2026] = { id = 2026, m_game_vertex_id = 26 },
    [2031] = { id = 2031, m_game_vertex_id = 31 },
  }
  local meta_by_smart = {}
  for sid in pairs(smarts) do
    meta_by_smart[sid] = { { faction = "monolith", npc_count = 4 } }
  end

  local rm_env = make_env({
    sim_tables = { labs = pack_env.labs, factions = {} },
    sim_offline_control = {
      squads_by_level = {
        [20] = { [1020] = true }, [21] = { [1021] = true },
        [24] = { [1024] = true }, [25] = { [1025] = true },
        [26] = { [1026] = true }, [31] = { [1031] = true },
      },
    },
    SIMBOARD = { smarts = { [2020] = {}, [2021] = {}, [2024] = {}, [2025] = {}, [2026] = {}, [2031] = {} } },
    alife = function() return { level_id = function() return 1 end } end,
    alife_object = function(id) return squads[id] or smarts[id] end,
    game_graph = function()
      return { vertex = function(_, gv) return { level_id = function() return gv end } end }
    end,
    IsSquad = function(o) return o ~= nil and squads[o.id] ~= nil end,
    IsSmart = function(o) return o ~= nil and smarts[o.id] ~= nil end,
    IsUniqSquad = function() return false end,
    sim_squad = { remove_squad = function(sq) removed_squads[sq.id] = true end },
    sim_garrison_pack = {
      get_meta_entries = function(sid) return meta_by_smart[sid] or {} end,
      is_combat_meta_entry = function() return true end,
      remove_meta_entry = function(sm, idx)
        removed_meta[sm.id] = (removed_meta[sm.id] or 0) + 1
        table.remove(meta_by_smart[sm.id], idx)
        return true
      end,
    },
  })
  load_script("gamedata/scripts/release_ids_manager.script", rm_env)

  local rm_squads = assert(find_upvalue(rm_env.execute_destroy_callback, "removeLabsDefenceSquads"))
  local rm_proc = assert(find_upvalue(rm_env.execute_destroy_callback, "process_pending_squad_removals"))
  local rm_meta = assert(find_upvalue(rm_env.execute_destroy_callback, "hard_delete_meta_on_labs"))

  rm_squads()
  rm_proc(32)
  assert(removed_squads[1020] and removed_squads[1021] and removed_squads[1031],
    "removeLabsDefenceSquads must clean non-protected labs 20, 21, 31")
  assert(not removed_squads[1024] and not removed_squads[1025] and not removed_squads[1026],
    "removeLabsDefenceSquads must protect levels 24 (Sarcophagus), 25 (Control), 26 (Warlab)")

  local meta_del = rm_meta(24)
  assert(meta_del == 3 and removed_meta[2020] == 1 and removed_meta[2021] == 1 and removed_meta[2031] == 1,
    "hard_delete_meta_on_labs must clean non-protected labs 20, 21, 31")
  assert(not removed_meta[2024] and not removed_meta[2025] and not removed_meta[2026],
    "hard_delete_meta_on_labs must protect levels 24, 25, 26 packed garrisons")
end)

-- ============================================================================
-- 10. LOW #10: xr_campfire_point & xr_cover 12 m / 8 m hysteresis + finalize() clear
-- ============================================================================
case("R32_10_campfire_and_cover_12m_8m_hysteresis_and_finalize_clear", function()
  -- (a) xr_campfire_point.script
  local cp_last_state = nil
  local cp_urgent = false
  local cp_comm = "csky"
  local cp_pos = make_vec(15, 0, 0)
  local cp_tg = 100000
  local cp_npc = {
    id = function() return 7201 end,
    name = function() return "cp_npc" end,
    position = function() return cp_pos end,
    level_vertex_id = function() return 10 end,
    path_type = function() return 1 end,
    set_path_type = function() end,
    character_community = function() return cp_comm end,
  }
  local cp_env = make_env({
    time_global = function() return cp_tg end,
    game_object = { level_path = 1 },
    db = { actor = {} },
    xr_logic = { pick_section_from_condlist = function() return "patrol" end },
    gw_squad_combat = { is_urgent = function() return cp_urgent end },
    utils = {
      level_vertex_position = function() return make_vec(0, 0, 0) end,
      send_to_nearest_accessible_vertex = function(_, vid) return vid end,
    },
    state_mgr = {
      set_state = function(_, s) cp_last_state = s end,
      get_state = function() return cp_last_state end,
    },
    sr_camp = { get_current_camp = function() return nil end },
    xr_actions_id = { alife = 5000, sid_campfire_point = 7000 },
    xr_evaluators_id = { sid_campfire_point = 7100 },
    stalker_ids = {},
    alun_utils = { collect_sections = function() return {} end },
    ini_file = function()
      return {
        r_bool_ex = function(_, _, _, d) return d end,
        r_float_ex = function() return nil end,
      }
    end,
  })
  load_script("gamedata/scripts/xr_campfire_point.script", cp_env)

  local cp_st = { vid = 200, reach_movement = {} }
  local cp_act = cp_env.action_point_campfire(cp_npc, "cp_act", cp_st)
  cp_act.object = cp_npc
  cp_act.st = cp_st

  cp_pos = make_vec(15, 0, 0); cp_act:execute()
  assert(cp_last_state == "rush" and cp_st.__cp_far_run == true, "campfire >12m -> rush")
  cp_pos = make_vec(10, 0, 0); cp_act:execute()
  assert(cp_last_state == "rush" and cp_st.__cp_far_run == true, "campfire 10m holds rush (hysteresis)")
  cp_pos = make_vec(7.5, 0, 0); cp_act:execute()
  assert(cp_last_state == "patrol" and cp_st.__cp_far_run == nil, "campfire <=8m drops to patrol")
  cp_pos = make_vec(10, 0, 0); cp_act:execute()
  assert(cp_last_state == "patrol" and cp_st.__cp_far_run == nil, "campfire 10m stays patrol (hysteresis)")
  cp_pos = make_vec(13, 0, 0); cp_act:execute()
  assert(cp_last_state == "rush" and cp_st.__cp_far_run == true, "campfire >12m re-enters rush")
  cp_act:finalize()
  assert(cp_st.__cp_far_run == nil, "campfire finalize() must clear __cp_far_run")
  cp_st.vid = 200
  cp_pos = make_vec(10, 0, 0); cp_act:execute()
  assert(cp_last_state == "patrol", "campfire after finalize(), 10m starts in patrol")
  cp_pos = make_vec(15, 0, 0); cp_act:execute()
  cp_urgent = true; cp_act:execute()
  assert(cp_last_state == "assault" and cp_st.__cp_far_run == nil, "campfire urgent -> assault & clears flag")
  cp_urgent = false; cp_comm = "zombied"; cp_pos = make_vec(15, 0, 0); cp_act:execute()
  assert(cp_last_state == "patrol" and cp_st.__cp_far_run == nil, "campfire zombied never enters rush")

  -- (b) xr_cover.script
  local cov_last_state = nil
  local cov_urgent = false
  local cov_comm = "csky"
  local cov_pos = make_vec(15, 0, 0)
  local cov_tg = 100000
  local cov_npc = {
    id = function() return 7301 end,
    name = function() return "cov_npc" end,
    position = function() return cov_pos end,
    level_vertex_id = function() return 10 end,
    set_path_type = function() end,
    set_dest_level_vertex_id = function() end,
    character_community = function() return cov_comm end,
  }
  local cov_env = make_env({
    time_global = function() return cov_tg end,
    game_object = { level_path = 1 },
    db = { actor = {} },
    xr_logic = { pick_section_from_condlist = function() return "hide" end },
    gw_squad_combat = {
      is_urgent = function() return cov_urgent end,
      nav_on_ladder = function() return false end,
      nav_ladder_pass = function() return nil end,
    },
    utils = { level_vertex_position = function() return make_vec(0, 0, 0) end },
    state_mgr = { set_state = function(_, s) cov_last_state = s end },
    xr_sound = { set_sound_play = function() end },
    xr_actions_id = { alife = 5000, sid_cover = 7200 },
    xr_evaluators_id = { sid_cover = 7300 },
    stalker_ids = {},
    alun_utils = { collect_sections = function() return {} end },
    ini_file = function()
      return {
        r_bool_ex = function(_, _, _, d) return d end,
        r_float_ex = function() return nil end,
      }
    end,
  })
  load_script("gamedata/scripts/xr_cover.script", cov_env)

  local cov_act = cov_env.action_cover(cov_npc, "cov_act", { anm = {} })
  cov_act.object = cov_npc
  cov_act.cover_vertex_id = 200
  cov_act.cover_position = make_vec(0, 0, 0)
  cov_act.look_target = { look_position = make_vec(0, 0, 50) }

  cov_pos = make_vec(15, 0, 0); cov_tg = 100100; cov_act:execute()
  assert(cov_last_state == "rush" and cov_act.__cov_far_run == true, "xr_cover >12m -> rush")
  cov_pos = make_vec(10, 0, 0); cov_tg = 100200; cov_act:execute()
  assert(cov_last_state == "rush" and cov_act.__cov_far_run == true, "xr_cover 10m holds rush (hysteresis)")
  cov_pos = make_vec(7.5, 0, 0); cov_tg = 100300; cov_act:execute()
  assert(cov_last_state == "patrol" and cov_act.__cov_far_run == nil, "xr_cover <=8m drops to patrol")
  cov_pos = make_vec(10, 0, 0); cov_tg = 100400; cov_act:execute()
  assert(cov_last_state == "patrol" and cov_act.__cov_far_run == nil, "xr_cover 10m stays patrol (hysteresis)")
  cov_pos = make_vec(13, 0, 0); cov_tg = 100500; cov_act:execute()
  assert(cov_last_state == "rush" and cov_act.__cov_far_run == true, "xr_cover >12m re-enters rush")
  cov_act:finalize()
  assert(cov_act.__cov_far_run == nil, "xr_cover finalize() must clear __cov_far_run")
  cov_pos = make_vec(10, 0, 0); cov_tg = 100600; cov_act:execute()
  assert(cov_last_state == "patrol", "xr_cover after finalize(), 10m starts in patrol")
  cov_pos = make_vec(15, 0, 0); cov_tg = 100700; cov_act:execute()
  cov_urgent = true; cov_tg = 100800; cov_act:execute()
  assert(cov_last_state == "assault" and cov_act.__cov_far_run == nil, "xr_cover urgent -> assault & clears flag")
  cov_urgent = false; cov_comm = "zombied"; cov_pos = make_vec(15, 0, 0); cov_tg = 100900; cov_act:execute()
  assert(cov_last_state == "patrol" and cov_act.__cov_far_run == nil, "xr_cover zombied never enters rush")
end)

-- ============================================================================
-- 11. Static Invariants on ALL 14 R32 Modified Scripts
-- ============================================================================
case("R32_11_static_invariants_all_14_scripts", function()
  local scripts = {
    { path = "gamedata/scripts/xr_reach_task.script", exact_col0 = 29 },
    { path = "gamedata/scripts/gw_squad_combat.script", exact_col0 = 181 },
    { path = "gamedata/scripts/gw_smart_cover.script" },
    { path = "gamedata/scripts/xr_campfire_point.script" },
    { path = "gamedata/scripts/xr_cover.script" },
    { path = "gamedata/scripts/state_mgr_weapon.script" },
    { path = "gamedata/scripts/state_mgr.script" },
    { path = "gamedata/scripts/state_mgr_animation.script" },
    { path = "gamedata/scripts/state_mgr_animstate.script" },
    { path = "gamedata/scripts/xr_wounded.script" },
    { path = "gamedata/scripts/xr_help_wounded.script" },
    { path = "gamedata/scripts/sim_offline_control.script" },
    { path = "gamedata/scripts/gw_location_pack_data.script" },
    { path = "gamedata/scripts/release_ids_manager.script" },
  }

  for _, item in ipairs(scripts) do
    local raw = read_all(item.path)
    local stripped = raw:gsub("\r\n", "")
    assert(not stripped:find("\n", 1, true), item.path .. " contains bare LF")
    assert(not stripped:find("\r", 1, true), item.path .. " contains bare CR")

    local col0 = 0
    for line in (raw .. "\r\n"):gmatch("(.-)\r\n") do
      if line:match("^local%s") then col0 = col0 + 1 end
    end
    assert(col0 + 2 < 198, item.path .. " OpenXRay +2 top-level locals >= 198: " .. tostring(col0 + 2))
    if item.exact_col0 then
      assert(col0 == item.exact_col0,
        item.path .. " col0 expected " .. item.exact_col0 .. ", got " .. tostring(col0))
    end
  end
end)

print(string.format("ALL R32 CNPP STUTTER & REGRESSION TESTS PASSED (%d/%d)", passed, passed))

-- Round 29 Gate 2 Shard 1 Regression Tests (Combat Yield, Blind/Return-Fire & Reach Stall Detour)
--
-- Usage:
--   SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/test_r29_shard1_regressions.lua < /dev/null

arg = arg or {}
arg[1] = arg[1] or "gamedata/scripts/gw_squad_combat.script"
arg[2] = arg[2] or "gamedata/configs/ai_tweaks/gw_squad_combat.ltx"
local base = (arg[0] and arg[0]:match("^(.*/)")) or "macos-native/tests/gw_squad_combat/"

local orig_getenv = os.getenv
if orig_getenv("SIM_SMART_COVER") ~= "1" then
  os.getenv = function(k)
    if k == "SIM_SMART_COVER" then return "1" end
    return orig_getenv(k)
  end
end
dofile(os.getenv("FIXTURE") or (base .. "sim_dynamics.lua"))
os.getenv = orig_getenv

local F = assert(GW_COMBAT_FIXTURE, "GW_COMBAT_FIXTURE missing")
local M = F.M
local Q = F.Q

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

local FIGHT = assert(find_upvalue(M.on_game_start, "FIGHT"), "FIGHT upvalue missing")
local roles_tbl = assert(find_upvalue(M.on_game_start, "roles"), "roles upvalue missing")

local function make_smart(x, z, faction, is_base, name)
  local id = F.fresh_id()
  F.smarts[id] = {
    id = id, is_smart = true, owning_faction = faction or "csky",
    position = F.vec(x, z), m_game_vertex_id = 1,
    m_level_vertex_id = level.vertex_id(F.vec(x, z)),
    props = is_base and { base = 1 } or { territory = 1 },
    name = function() return name or ("r29_s1_smart_" .. id) end,
  }
  F.board.smarts[id] = { squads = {} }
  return id, F.smarts[id]
end

local passed, serial = 0, 180000
local function case(name, fn)
  F.reset()
  Q.reset()
  F.routes(nil)
  F.walls({})
  F.roofs({})
  F.heights(nil)
  F.water({})
  F.native_rays(true)
  serial = serial + 2000
  fn(serial)
  F.routes(nil)
  F.walls({})
  F.roofs({})
  F.heights(nil)
  F.water({})
  passed = passed + 1
  print("PASS " .. name)
end

-- Minimal vector & class helpers for xr_reach_task harness
local Vec = {}
Vec.__index = Vec
local function make_vec(x, y, z) return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, Vec) end
function Vec:set(a, b, c)
  if type(a) == "table" then self.x, self.y, self.z = a.x or 0, a.y or 0, a.z or 0
  else self.x, self.y, self.z = a or 0, b or 0, c or 0 end
  return self
end
function Vec:distance_to_sqr(o)
  local dx, dy, dz = self.x - (o.x or 0), self.y - (o.y or 0), self.z - (o.z or 0)
  return dx * dx + dy * dy + dz * dz
end
function Vec:distance_to(o) return math.sqrt(self:distance_to_sqr(o)) end
function Vec:normalize()
  local m = math.sqrt(self.x * self.x + self.y * self.y + self.z * self.z)
  if m > 0 then self.x, self.y, self.z = self.x / m, self.y / m, self.z / m end
  return self
end
function Vec:setHP(yaw, pitch)
  self.x, self.y, self.z = math.sin(yaw or 0), math.sin(pitch or 0), math.cos(yaw or 0)
  return self
end

local function make_class_fn(target_env)
  return function(cname)
    local cls = {}; cls.__index = cls
    local mt = { __call = function(t, ...) local obj = setmetatable({}, t); if obj.__init then obj:__init(...) end; return obj end }
    setmetatable(cls, mt)
    target_env[cname] = cls
    return function(parent) if parent then mt.__index = parent end; return cls end
  end
end

local function build_reach_env()
  local state = {
    now = 100000, lvl_name = "zaton", npc_lvl = 1, tgt_lvl = 1, path_failed = false,
    cell_width_val = 4, cell_width_by_vid = {}, confined_vids = {}, on_ladder_by_id = {},
    yield_vid_by_id = {}, ladder_wait_vid = nil, ladder_wait_blk = false,
    steer_vid_by_dest = {}, nav_direct_val = false, vpos_map = {}, objects = {}, db_storage = {},
    fighting_by_id = {}, in_dir_fn = nil,
  }
  local function reg_v(vid, x, y, z) state.vpos_map[vid] = make_vec(x, y, z); return vid end
  reg_v(100, 0, 0, 0); reg_v(101, 5, 0, 0); reg_v(150, 2, 0, 3); reg_v(151, 2, 0, -3)
  reg_v(200, 100, 0, 0); reg_v(400, 1, 0, 3)

  local env
  env = {
    _VERSION = _VERSION, assert = assert, error = error, ipairs = ipairs, pairs = pairs, next = next,
    tonumber = tonumber, tostring = tostring, type = type, pcall = pcall, setmetatable = setmetatable,
    getmetatable = getmetatable, math = math, string = string, table = table, debug = debug,
    super = function() end, MAX_U32_TYPE_SIZE = 4294967295, MAX_COUNT_ID_SIZE = 65535,
    time_global = function() return state.now end, printf = function() end,
    vector = function() return make_vec(0, 0, 0) end, vector_cross = function() return make_vec(0, 1, 0) end,
    vector_rotate_y = function(v, deg)
      local rad = (deg or 0) * math.pi / 180
      local c, s = math.cos(rad), math.sin(rad)
      return make_vec((v.x or 0) * c - (v.z or 0) * s, v.y or 0, (v.x or 0) * s + (v.z or 0) * c)
    end,
    yaw_degree = function() return 0 end, property_evaluator = {},
    action_base = { initialize = function() end, execute = function() end, finalize = function() end },
    stalker_ids = { action_alife_planner = 1, action_reach_task_location = 2, property_alife = 10, property_danger = 11, property_enemy = 12, property_anomaly = 13, property_smart_terrain_task = 14, action_smart_terrain_task = 15 },
    world_property = function() return {} end,
    game_object = { level_path = 1, game_path = 2, alifeMovementTypeMask = 3, alifeMovementTypeRandom = 4 },
    clsid = { smart_terrain = 10, online_offline_group_s = 11 },
    move = { walk = 0, run = 1, stand = 2, standing = 1, crouch = 2, line = 1 },
    anim = { free = 0, danger = 1, panic = 2 }, look = { path_dir = 0, direction = 1 }, object = { idle = 1 },
    IsStalker = function() return true end, IsSmart = function(o) return type(o) == "table" and o.is_smart == true end,
    IsSquad = function(o) return type(o) == "table" and o.is_squad == true end, IsWounded = function() return false end,
    character_community = function(n) return n._comm or "csky" end, get_object_squad = function(n) return n._sq end,
    game_relations = { is_factions_friends = function(a, b) return a == b end, is_factions_enemies = function(a, b) return a ~= b end },
    xr_conditions = { surge_started = function() return false end },
    db = { storage = state.db_storage },
    alife = function() return { object = function(_, id) return state.objects[id] end } end,
    alife_object = function(id) return state.objects[id] end,
    game_graph = function() return { valid_vertex_id = function(_, gv) return gv ~= nil and gv >= 1 end, vertex = function(_, gv) return { level_id = function() return (gv == 20 and state.tgt_lvl or state.npc_lvl) end } end } end,
    level = {
      name = function() return state.lvl_name end,
      valid_vertex = function(vid) return state.vpos_map[vid] ~= nil end,
      vertex_in_direction = function(vid, dir, dist)
        if state.in_dir_fn then return state.in_dir_fn(vid, dir, dist) end
        if state.confined_vids[vid] then return 4294967295 end
        return 101
      end,
      vertex_position = function(vid) return state.vpos_map[vid] or make_vec(0, 0, 0) end,
      object_by_id = function(id) return state.db_storage[id] and state.db_storage[id].object or nil end,
    },
    simulation_objects = { get_sim_obj_registry = function() return { objects = state.objects } end },
    utils = {
      vector_cmp = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end,
      level_vertex_position = function(vid) return state.vpos_map[vid] or make_vec(0, 0, 0) end,
      send_to_nearest_accessible_vertex = function(npc, vid) npc._sent_vid = vid; return vid end,
    },
    gw_squad_combat = {
      on_ladder_now = function(npc) return state.on_ladder_by_id[npc:id()] end,
      nav_confined = function(_, vid) return state.confined_vids[vid] == true end,
      nav_cell_width = function(vid) return state.cell_width_by_vid[vid] or state.cell_width_val end,
      nav_check_yield = function(npc) return state.yield_vid_by_id[npc:id()] end,
      nav_request_yield = function() return false end,
      nav_crowd_steer = function(_, dest) return state.steer_vid_by_dest[dest] end,
      nav_ladder_pass = function() return state.ladder_wait_vid, nil, state.ladder_wait_blk end,
      nav_direct = function() return state.nav_direct_val end,
      origin_departing = function() return false end,
      fighting_now = function(npc) return state.fighting_by_id[npc:id()] == true end,
      approach_commander = function() return nil end, approach_soldier = function() return nil end,
      march_evade_info = function() return nil end, recent_contact = function() return false end, is_urgent = function() return false end,
    },
  }
  env._G = env; env.class = make_class_fn(env)
  local chunk, err = loadfile("gamedata/scripts/xr_reach_task.script")
  assert(chunk, err); setfenv(chunk, env); chunk()

  local function make_npc(id, vid, pos, sq, opts)
    opts = opts or {}
    local n = {
      _id = id, _vid = vid, _pos = pos or make_vec(0, 0, 0), _sq = sq,
      _mv = env.move.run, _mental = env.anim.free, _body = env.move.standing,
      _talking = false, _path_type = nil, _sent_vid = nil, _gv = opts.gv or 10, _inaccessible = {},
    }
    function n:id() return self._id end; function n:name() return "npc_" .. self._id end
    function n:alive() return true end; function n:position() return self._pos end
    function n:direction() return make_vec(1, 0, 0) end
    function n:location_on_path(_, out) if out then out:set(self._pos) end; return self._vid end
    function n:level_vertex_id() return self._vid end; function n:game_vertex_id() return self._gv end
    function n:accessible(v) return not self._inaccessible[v] end; function n:is_talking() return self._talking end
    function n:movement_type() return self._mv end; function n:set_movement_type(m) self._mv = m end
    function n:set_movement_selection_type() end; function n:mental_state() return self._mental end
    function n:set_mental_state(m) self._mental = m end; function n:set_body_state(b) self._body = b end
    function n:set_path_type(p) self._path_type = p end; function n:path_type() return self._path_type end
    function n:set_desired_position(p) self._desired_pos = p end; function n:set_desired_direction() end
    function n:set_sight() end; function n:set_detail_path_type() end; function n:set_game_dest_vertex() end
    function n:set_dest_game_vertex_id(g) self._dest_gv = g end; function n:path_completed() return false end
    function n:is_builded_path_failed() return state.path_failed end; function n:inactualize_patrol_path() end
    function n:in_restrictions() return "" end; function n:set_dest_level_vertex_id(v) self._sent_vid = v end
    function n:set_item() end; function n:best_weapon() return nil end
    state.db_storage[id] = { object = n }
    return n
  end

  local function make_smart_obj(id, name, faction, x, z, lv, gv)
    local s = {
      id = id, is_smart = true, owning_faction = faction or "csky",
      position = make_vec(x, 0, z), m_level_vertex_id = lv or 200, m_game_vertex_id = gv or 20,
      clsid = function() return env.clsid.smart_terrain end,
      get_location = function() return make_vec(x, 0, z), lv or 200, gv or 20 end,
      get_alife_task = function() return { game_vertex_id = function() return gv or 20 end, level_vertex_id = function() return lv or 200 end, position = function() return make_vec(x, 0, z) end } end,
      name = function() return name end,
    }
    state.objects[id] = s; return s
  end
  return env, state, make_npc, make_smart_obj
end

-- 1. Combat NPCs with r.yield_lane must call note_yield_expired on expiry/release
case("R29_S1_1_combat_yield_lane_calls_note_yield_expired", function(x)
  local _, men = F.squad("s1_c", x, 0, 2, 0)
  local _, foes = F.enemies(x, 40, 1)
  local mate, req = men[1], men[2]
  mate.pos = F.vec(x, 0); req.pos = F.vec(x, 1.5)
  F.engage(men, foes)
  F.tick(men, 250)

  local tg = F.time()
  roles_tbl[mate:id()] = { role = "hold", anchor = mate:level_vertex_id(), target_id = foes[1]:id(), expire = tg + 30000 }
  local STAND_MV = (move and move.stand) or 2
  local WALK_MV = (move and move.walk) or 0
  mate.movement_type = function() return STAND_MV end
  req.movement_type = function() return WALK_MV end

  local south_vid = level.vertex_id(F.vec(x, -8))
  assert(FIGHT.nav.request_yield(req, south_vid, tg) == true)
  local until_at = roles_tbl[mate:id()].yield_lane.until_at
  F.advance(until_at - tg + 50)
  F.scheme(mate).act:execute()
  assert(FIGHT.nav.yield_fail[mate:id()] and FIGHT.nav.yield_fail[mate:id()].count == 1,
    "combat execute() expiring r.yield_lane on stationary mate must call note_yield_expired and increment yield_fail")
end)

-- 2. Early requester pass must keep yield_recent alive past yield_again
case("R29_S1_2_early_pass_bounce_back_survives_yield_again", function(x)
  F.walls({ { x - 1, -1, x - 1, 1.2, 3.0 }, { x + 1, -1, x + 1, 1.2, 3.0 } })
  local base_id = make_smart(x, 0, "csky", true, "s1_base")
  local tgt_id = make_smart(x, 120, "csky", false, "s1_tgt")
  local WALK_MV = (move and move.walk) or 0

  local sq_g, m_g = F.squad("s1_gar", x, 0, 1, 1, base_id)
  sq_g.current_action = 1; sq_g.smart_id = base_id
  local gar = m_g[1]; gar.pos = F.vec(x, 0); gar.movement_type = function() return WALK_MV end

  local sq_m, m_m = F.squad("s1_mar", x, 1.5, 1, 0, nil)
  sq_m.current_action = 0; sq_m.assigned_target_id = tgt_id
  local mar = m_m[1]; mar.pos = F.vec(x, 1.5); mar.movement_type = function() return WALK_MV end

  local tg = F.time()
  local south_vid = level.vertex_id(F.vec(x, -6))
  assert(FIGHT.nav.request_yield(mar, south_vid, tg) == true)
  gar.pos = F.vec(x, 2.5)
  mar.pos = F.vec(x, -5.0) -- early pass at +400ms
  assert(FIGHT.nav.check_yield(gar, tg + 400) == nil)
  mar.pos = F.vec(x, 1.5)
  gar.pos = F.vec(x, 0) -- bounced back to from_vid
  local t_after = (FIGHT.nav.yield_again[gar:id()] or (tg + 6500)) + 50
  assert(FIGHT.nav.request_yield(mar, south_vid, t_after) == false,
    "bounce-back after early requester pass must still trigger yield_recent rejection once yield_again lifts")
end)

-- 3. 3-way ring yield (A->B->C->A) must not yield all 3 simultaneously
case("R29_S1_3_3way_ring_yield_breaks_cycle", function(x)
  local tgt = make_smart(x, 120, "csky", false, "s1_ring")
  local STAND_MV = (move and move.stand) or 2
  local sqA, mA = F.squad("s1_A", x, 0, 1, 0, nil)
  sqA.current_action = 0; sqA.assigned_target_id = tgt
  local A = mA[1]; A.pos = F.vec(x, 0); A.dir = vector():set(0.866, 0, 0.5)
  A.direction = function(s) return s.dir end; A.movement_type = function() return STAND_MV end

  local sqB, mB = F.squad("s1_B", x + 1.4, 0.8, 1, 0, nil)
  sqB.current_action = 0; sqB.assigned_target_id = tgt
  local B = mB[1]; B.pos = F.vec(x + 1.4, 0.8); B.dir = vector():set(-0.866, 0, 0.5)
  B.direction = function(s) return s.dir end; B.movement_type = function() return STAND_MV end

  local sqC, mC = F.squad("s1_C", x, 1.6, 1, 0, nil)
  sqC.current_action = 0; sqC.assigned_target_id = tgt
  local C = mC[1]; C.pos = F.vec(x, 1.6); C.dir = vector():set(0, 0, -1)
  C.direction = function(s) return s.dir end; C.movement_type = function() return STAND_MV end

  local tg = F.time()
  FIGHT.nav.request_yield(A, level.vertex_id(F.vec(x + 6, 3.5)), tg)
  FIGHT.nav.request_yield(B, level.vertex_id(F.vec(x - 6, 3.5)), tg + 50)
  FIGHT.nav.request_yield(C, level.vertex_id(F.vec(x, -6)), tg + 100)
  local yr = FIGHT.nav.yield_requests
  assert(not (yr[A:id()] and yr[B:id()] and yr[C:id()]),
    "3-way ring yield (A->B->C->A) must break cycle rather than placing all 3 NPCs into simultaneous yield")
end)

-- 4. xr_reach_task odd npc:id() must alternate stall detour side on 2nd detour
case("R29_S1_4_odd_id_stall_detour_alternates_side", function()
  local env, state, make_npc, make_smart_obj = build_reach_env()
  make_smart_obj(9001, "s1_dt", "csky", 60, 0, 200, 20)
  local sq = {
    id = 7020, is_squad = true, player_id = "csky", current_action = 0,
    assigned_target_id = 9001, current_target_id = 9001, m_game_vertex_id = 1, rush_to_target = true,
    _members = { 1001 }, commander_id = function(s) return s._members[1] end,
    squad_members = function() local i = 0; return function() i = i + 1; return i == 1 and { id = 1001 } or nil end end,
    get_squad_community = function() return "csky" end,
  }
  state.objects[7020] = sq
  local cmd = make_npc(1001, 100, make_vec(0, 0, 0), sq)
  state.in_dir_fn = function(vid, dir, dist)
    if vid == 100 and dist and dist >= 2.0 then return ((dir.z or 0) > 0) and 150 or 151 end
    return 101
  end
  local act = env.action_reach_task_location(cmd, "cmd", {})
  act.object = cmd; act.st = {}
  state.now = 100000; act:commander_execute(sq)
  state.now = 104100; act:commander_execute(sq)
  local first_vid = act.st._stall_detour_vid
  assert(first_vid == 151)
  state.now = 106200; act:commander_execute(sq) -- expire 2s detour
  state.now = 110500; act:commander_execute(sq) -- past 6s cd -> 2nd detour
  assert(act.st._stall_detour_vid ~= first_vid,
    "odd npc:id() must alternate stall detour side on 2nd detour (got " .. tostring(act.st._stall_detour_vid) .. " twice)")
end)

-- 5. xr_reach_task wait/yield pauses must not count toward 4s mv=1 stall detour
case("R29_S1_5_yield_wait_pause_does_not_trigger_immediate_detour", function()
  local env, state, make_npc, make_smart_obj = build_reach_env()
  make_smart_obj(9001, "s1_wait", "csky", 60, 0, 200, 20)
  local sq = {
    id = 7021, is_squad = true, player_id = "csky", current_action = 0,
    assigned_target_id = 9001, current_target_id = 9001, m_game_vertex_id = 1, rush_to_target = true,
    _members = { 1002 }, commander_id = function(s) return s._members[1] end,
    squad_members = function() local i = 0; return function() i = i + 1; return i == 1 and { id = 1002 } or nil end end,
    get_squad_community = function() return "csky" end,
  }
  state.objects[7021] = sq
  local cmd = make_npc(1002, 100, make_vec(0, 0, 0), sq)
  state.in_dir_fn = function(vid, dir, dist) return (vid == 100 and dist and dist >= 2.0) and 150 or 101 end
  local act = env.action_reach_task_location(cmd, "cmd", {})
  act.object = cmd; act.st = {}
  state.now = 100000; act:commander_execute(sq)
  state.yield_vid_by_id[1002] = 400
  state.now = 102000; act:commander_execute(sq)
  state.now = 104500; act:commander_execute(sq)
  state.yield_vid_by_id[1002] = nil
  cmd._mv = env.move.run
  state.now = 104600; act:commander_execute(sq)
  assert(act.st._stall_detour_vid == nil,
    "4.5s spent yielding on yield_vid must not trigger immediate stall detour on first tick after yield clears")
end)

print(string.format("ALL R29 SHARD 1 REGRESSION CHECKS PASSED (%d/%d)", passed, passed))

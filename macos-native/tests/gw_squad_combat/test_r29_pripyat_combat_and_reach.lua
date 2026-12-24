-- Round 29 regression tests: Pripyat Combat, Reach, Yield Anti-Ping-Pong & Simplification
--
-- Cases:
--   1. R29_1_yield_bounce_back_6s_15s_cd_and_stationary_2fail_preserved
--   2. R29_2_mutual_yield_deadlock_tie_break_lower_id_wins
--   3. R29_3_local_rally_skipped_on_player_order_only
--   4. R29_4_origin_departing_can_return_fire_and_blind_reclaim_cd
--   5. R29_5_xr_reach_task_initialize_clears_state_mgr_off_ladder
--   6. R29_6_commander_execute_player_ordered_lag_walk_bypass_and_guards
--   7. R29_7_commander_4s_stall_detour_exclusions_and_resets
--   8. R29_8_cnpp_use_level_path_all_6_levels
--   9. R29_9_m1_static_invariants_crlf_col0_and_ox2
--
-- Usage:
--   SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/test_r29_pripyat_combat_and_reach.lua < /dev/null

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
local groups_tbl = assert(find_upvalue(M.cancel_sector_watch, "groups"), "groups upvalue missing")
local roles_tbl = assert(find_upvalue(M.on_game_start, "roles"), "roles upvalue missing")

local function make_smart(x, z, faction, is_base, name)
  local id = F.fresh_id()
  F.smarts[id] = {
    id = id, is_smart = true, owning_faction = faction or "csky",
    position = F.vec(x, z), m_game_vertex_id = 1,
    m_level_vertex_id = level.vertex_id(F.vec(x, z)),
    props = is_base and { base = 1 } or { territory = 1 },
    name = function() return name or ("r29_smart_" .. id) end,
  }
  F.board.smarts[id] = { squads = {} }
  return id, F.smarts[id]
end

local passed, serial = 0, 310000
local function case(name, fn)
  F.reset()
  Q.reset()
  F.routes(nil)
  F.walls({})
  F.roofs({})
  F.heights(nil)
  F.water({})
  F.native_rays(true)
  serial = serial + 3000
  fn(serial)
  F.routes(nil)
  F.walls({})
  F.roofs({})
  F.heights(nil)
  F.water({})
  passed = passed + 1
  print("PASS " .. name)
end

-- Simple vector & class helpers for isolated xr_reach_task harness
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
function Vec:distance_to_sqr(o)
  local dx, dy, dz = self.x - (o.x or 0), self.y - (o.y or 0), self.z - (o.z or 0)
  return dx * dx + dy * dy + dz * dz
end
function Vec:distance_to(o)
  return math.sqrt(self:distance_to_sqr(o))
end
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
    local cls = {}
    cls.__index = cls
    local mt = {
      __call = function(t, ...)
        local obj = setmetatable({}, t)
        if obj.__init then obj:__init(...) end
        return obj
      end,
    }
    setmetatable(cls, mt)
    local dst = target_env or getfenv(2)
    dst[cname] = cls
    return function(parent)
      if parent then mt.__index = parent end
      return cls
    end
  end
end

local function build_reach_env()
  local state = {
    now = 100000,
    lvl_name = "zaton",
    npc_lvl = 1,
    tgt_lvl = 1,
    path_failed = false,
    cell_width_val = 4,
    cell_width_by_vid = {},
    confined_vids = {},
    on_ladder_by_id = {},
    yield_vid_by_id = {},
    ladder_wait_vid = nil,
    ladder_wait_blk = false,
    steer_vid_by_dest = {},
    nav_direct_val = false,
    vpos_map = {},
    objects = {},
    db_storage = {},
    fighting_by_id = {},
    in_dir_fn = nil,
    diag_logs = {},
  }
  local function reg_v(vid, x, y, z)
    state.vpos_map[vid] = make_vec(x, y, z)
    return vid
  end
  reg_v(100, 0, 0, 0)
  reg_v(101, 5, 0, 0)
  reg_v(150, 2, 0, 3)   -- off-axis detour candidate
  reg_v(200, 100, 0, 0) -- primary destination
  reg_v(250, 98, 0, 2)  -- steered vertex
  reg_v(300, 40, 0, 0)  -- 40m ahead
  reg_v(301, 0, 0, 0)   -- lagging follower at 40m behind
  reg_v(302, 15, 0, 0)
  reg_v(400, 1, 0, 3)   -- yield step-aside
  reg_v(401, 1, 0, -3)  -- ladder wait vertex

  local env
  env = {
    _VERSION = _VERSION,
    assert = assert, error = error, ipairs = ipairs, pairs = pairs, next = next,
    tonumber = tonumber, tostring = tostring, type = type, pcall = pcall,
    setmetatable = setmetatable, getmetatable = getmetatable,
    math = math, string = string, table = table, debug = debug,
    super = function() end,
    MAX_U32_TYPE_SIZE = 4294967295, MAX_COUNT_ID_SIZE = 65535,
    time_global = function() return state.now end,
    printf = function(fmt, ...)
      state.diag_logs[#state.diag_logs + 1] = string.format(fmt, ...)
    end,
    vector = function() return make_vec(0, 0, 0) end,
    vector_cross = function() return make_vec(0, 1, 0) end,
    vector_rotate_y = function(v, deg)
      local rad = (deg or 0) * math.pi / 180
      local c, s = math.cos(rad), math.sin(rad)
      return make_vec((v.x or 0) * c - (v.z or 0) * s, v.y or 0, (v.x or 0) * s + (v.z or 0) * c)
    end,
    yaw_degree = function() return 0 end,
    property_evaluator = {},
    action_base = { initialize = function() end, execute = function() end, finalize = function() end },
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
    character_community = function(n) return n._comm or "csky" end,
    get_object_squad = function(n) return n._sq end,
    game_relations = {
      is_factions_friends = function(a, b) return a == b end,
      is_factions_enemies = function(a, b) return a ~= b and a ~= "none" and b ~= "none" and not (a == "csky" and b == "stalker") end,
    },
    xr_conditions = { surge_started = function() return false end },
    db = { storage = state.db_storage },
    alife = function() return { object = function(_, id) return state.objects[id] end } end,
    alife_object = function(id) return state.objects[id] end,
    game_graph = function()
      return {
        valid_vertex_id = function(_, gv) return gv ~= nil and gv >= 1 end,
        vertex = function(_, gv)
          return { level_id = function() return (gv == 20 and state.tgt_lvl or state.npc_lvl) end }
        end,
      }
    end,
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
      send_to_nearest_accessible_vertex = function(npc, vid)
        npc._sent_vid = vid
        return vid
      end,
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
      approach_commander = function() return nil end,
      approach_soldier = function() return nil end,
      march_evade_info = function() return nil end,
      recent_contact = function() return false end,
      is_urgent = function() return false end,
    },
  }
  env._G = env
  env.class = make_class_fn(env)
  local chunk, err = loadfile("gamedata/scripts/xr_reach_task.script")
  assert(chunk, "loadfile xr_reach_task failed: " .. tostring(err))
  setfenv(chunk, env)
  chunk()

  local function make_npc(id, vid, pos, sq, opts)
    opts = opts or {}
    local n = {
      _id = id, _vid = vid, _pos = pos or make_vec(0, 0, 0), _sq = sq,
      _mv = env.move.run, _mental = env.anim.free, _body = env.move.standing,
      _talking = false, _desired_pos = "unset", _path_type = nil, _sent_vid = nil,
      _gv = opts.gv or 10, _dest_gv = nil, _inaccessible = {},
    }
    function n:id() return self._id end
    function n:name() return "r29_npc_" .. self._id end
    function n:alive() return true end
    function n:position() return self._pos end
    function n:direction() return make_vec(1, 0, 0) end
    function n:location_on_path(_, out) if out then out:set(self._pos) end; return self._vid end
    function n:level_vertex_id() return self._vid end
    function n:game_vertex_id() return self._gv end
    function n:accessible(v) return not self._inaccessible[v] end
    function n:is_talking() return self._talking end
    function n:movement_type() return self._mv end
    function n:set_movement_type(m) self._mv = m end
    function n:set_movement_selection_type() end
    function n:mental_state() return self._mental end
    function n:set_mental_state(m) self._mental = m end
    function n:set_body_state(b) self._body = b end
    function n:set_path_type(p) self._path_type = p end
    function n:path_type() return self._path_type end
    function n:set_desired_position(p) self._desired_pos = p end
    function n:set_desired_direction() end
    function n:set_sight() end
    function n:set_detail_path_type() end
    function n:set_game_dest_vertex() end
    function n:set_dest_game_vertex_id(g) self._dest_gv = g end
    function n:path_completed() return false end
    function n:is_builded_path_failed() return state.path_failed end
    function n:inactualize_patrol_path() end
    function n:in_restrictions() return "" end
    function n:set_dest_level_vertex_id(v) self._sent_vid = v end
    function n:set_item() end
    function n:best_weapon() return nil end
    if not opts.no_clear_animations then
      n.clear_animations = function(self) self._cleared_anims = (self._cleared_anims or 0) + 1 end
    end
    state.db_storage[id] = { object = n }
    return n
  end

  local function make_smart_obj(id, name, faction, x, z, lv, gv)
    local s = {
      id = id, is_smart = true, owning_faction = faction or "csky",
      position = make_vec(x, 0, z), m_level_vertex_id = lv or 200, m_game_vertex_id = gv or 20,
      clsid = function() return env.clsid.smart_terrain end,
      get_location = function() return make_vec(x, 0, z), lv or 200, gv or 20 end,
      get_alife_task = function()
        return {
          game_vertex_id = function() return gv or 20 end,
          level_vertex_id = function() return lv or 200 end,
          position = function() return make_vec(x, 0, z) end,
        }
      end,
      name = function() return name end,
    }
    state.objects[id] = s
    return s
  end

  return env, state, reg_v, make_npc, make_smart_obj
end

-- ============================================================================
-- 1. Yield bounce-back (cur_vid ~= from_vid -> 6s recent, reject bounce-back
--    + 15s yield_fail cd) while preserving stationary 2-fail path (test_r28:377)
-- ============================================================================
case("R29_1_yield_bounce_back_6s_15s_cd_and_stationary_2fail_preserved", function(x)
  F.walls({
    { x - 1, -1, x - 1, 1.2, 3.0 },
    { x + 1, -1, x + 1, 1.2, 3.0 },
  })
  local base_id = make_smart(x, 0, "csky", true, "r29_gar_base")
  local tgt_id = make_smart(x, 120, "csky", false, "r29_tgt")
  local WALK_MV = (move and move.walk) or 0

  -- Garrison defender yields to marching squad
  local gar_sq, gar_men = F.squad("gar_b", x, 0, 1, 1, base_id)
  gar_sq.current_action = 1; gar_sq.smart_id = base_id
  local gar = gar_men[1]; gar.pos = F.vec(x, 0); gar.movement_type = function() return WALK_MV end
  local mar_sq, mar_men = F.squad("mar_b", x, 1.5, 1, 0, nil)
  mar_sq.current_action = 0; mar_sq.assigned_target_id = tgt_id
  local mar = mar_men[1]; mar.pos = F.vec(x, 1.5); mar.movement_type = function() return WALK_MV end

  local tg = F.time()
  local from_vid = gar:level_vertex_id()
  local south_vid = level.vertex_id(F.vec(x, -6))

  -- (a) Stationary path (cur_vid == from_vid) preserves 2-fail contract (test_r28:377)
  assert(FIGHT.nav.request_yield(mar, south_vid, tg) == true, "initial yield succeeds")
  local req1 = assert(FIGHT.nav.yield_requests[gar:id()])
  local exp1 = req1.until_at + 50
  assert(FIGHT.nav.check_yield(gar, exp1) == nil)
  assert(FIGHT.nav.yield_fail[gar:id()] and FIGHT.nav.yield_fail[gar:id()].count == 1,
    "stationary 1st expiry keeps count=1")
  local t2 = (FIGHT.nav.yield_again[gar:id()] or exp1) + 100
  assert(FIGHT.nav.can_yield_npc(gar, t2) == true, "stationary 1st fail allows 2nd attempt")
  assert(FIGHT.nav.request_yield(mar, south_vid, t2) == true, "2nd yield request after 1 stationary fail succeeds")
  local req2 = assert(FIGHT.nav.yield_requests[gar:id()])
  local exp2 = math.max(req2.until_at, FIGHT.nav.yield_again[gar:id()] or 0) + 100
  assert(FIGHT.nav.can_yield_npc(gar, exp2) == false and FIGHT.nav.yield_fail[gar:id()].count == 2,
    "2nd stationary expiry arms 15s cooldown")

  -- Reset for bounce-back check
  FIGHT.nav.yield_requests = {}
  FIGHT.nav.yield_fail = {}
  FIGHT.nav.yield_again = {}
  if FIGHT.nav.yield_recent then FIGHT.nav.yield_recent = {} end

  -- (b) Bounce-back: gar yields from_vid, steps off (cur_vid ~= from_vid) when yield expires/completes,
  --     then walks straight back onto from_vid within 6000ms -> rejected + arms 15s yield_fail cd!
  local tb = exp2 + 20000
  gar.pos = F.vec(x, 0)
  assert(FIGHT.nav.request_yield(mar, south_vid, tb) == true, "precondition: yield request granted")
  local req_b = assert(FIGHT.nav.yield_requests[gar:id()])
  local orig_vid = req_b.from_vid
  assert(orig_vid == from_vid)

  -- Gar actually stepped aside onto another vertex before expiry
  gar.pos = F.vec(x, 3.0)
  assert(gar:level_vertex_id() ~= orig_vid, "gar moved off from_vid")
  local exp_b = req_b.until_at + 50
  assert(FIGHT.nav.check_yield(gar, exp_b) == nil, "expired yield clears")
  assert(FIGHT.nav.yield_fail[gar:id()] == nil, "moved-off expiry must NOT increment stationary yield_fail")

  -- Wait for yield_again to clear, but stay within 6000ms window of exp_b: gar bounces back to orig_vid!
  local t_bounce = math.max((FIGHT.nav.yield_again[gar:id()] or exp_b) + 50, exp_b + 3000)
  assert(t_bounce < exp_b + 6000, "test precondition: still inside 6000ms bounce-back window")
  gar.pos = F.vec(x, 0) -- back onto orig_vid
  assert(gar:level_vertex_id() == orig_vid)
  local bounced_req = FIGHT.nav.request_yield(mar, south_vid, t_bounce)
  assert(bounced_req == false, "bounce-back onto from_vid within 6000ms must reject re-yielding")
  assert(FIGHT.nav.yield_fail[gar:id()] and FIGHT.nav.yield_fail[gar:id()].count == 2 and
    FIGHT.nav.yield_fail[gar:id()].until_at == t_bounce + 15000,
    "bounce-back rejection must arm 15s (count=2) yield_fail cooldown")
  assert(FIGHT.nav.can_yield_npc(gar, t_bounce + 10000) == false, "blocked inside 15s cooldown")
  assert(FIGHT.nav.can_yield_npc(gar, t_bounce + 15000) == true, "unblocked after 15s cooldown")

  -- (c) Clean completion (requester passed) when cur_vid ~= from_vid also arms bounce-back guard
  FIGHT.nav.yield_requests = {}
  FIGHT.nav.yield_fail = {}
  FIGHT.nav.yield_again = {}
  if FIGHT.nav.yield_recent then FIGHT.nav.yield_recent = {} end
  local tc = t_bounce + 20000
  gar.pos = F.vec(x, 0)
  mar.pos = F.vec(x, 1.5)
  assert(FIGHT.nav.request_yield(mar, south_vid, tc) == true)
  gar.pos = F.vec(x, 3.0) -- stepped aside
  mar.pos = F.vec(x, -4.0) -- requester passed!
  assert(FIGHT.nav.check_yield(gar, tc + 600) == nil, "requester passed ends yield early")
  -- Gar walks right back to orig_vid within 6000ms
  mar.pos = F.vec(x, 1.5)
  gar.pos = F.vec(x, 0)
  local t_clean_bounce = math.max((FIGHT.nav.yield_again[gar:id()] or (tc + 600)) + 50, tc + 3500)
  if t_clean_bounce < (tc + 600) + 6000 then
    assert(FIGHT.nav.request_yield(mar, south_vid, t_clean_bounce) == false,
      "clean-completion bounce-back within 6000ms must also reject and arm 15s cooldown")
  end
end)

-- ============================================================================
-- 2. Mutual yield deadlock tie-break (lower ID wins/proceeds, higher ID yields)
-- ============================================================================
case("R29_2_mutual_yield_deadlock_tie_break_lower_id_wins", function(x)
  F.walls({
    { x - 0.4, -1, x - 0.4, 1.2, 3.0 },
    { x + 0.4, -1, x + 0.4, 1.2, 3.0 },
  })
  local tgt_a = make_smart(x, 120, "csky", false, "r29_tb_a")
  local tgt_b = make_smart(x, -120, "csky", false, "r29_tb_b")
  local WALK_MV = (move and move.walk) or 0

  local sq_low, men_low = F.squad("tb_low", x, 0, 1, 0, nil)
  sq_low.current_action = 0; sq_low.assigned_target_id = tgt_a
  local low = men_low[1]; low.pos = F.vec(x, 0); low.dir = vector():set(0, 0, 1)
  low.direction = function(s) return s.dir end
  low.movement_type = function() return WALK_MV end

  local sq_hi, men_hi = F.squad("tb_hi", x, 1.5, 1, 0, nil)
  sq_hi.current_action = 0; sq_hi.assigned_target_id = tgt_b
  local hi = men_hi[1]; hi.pos = F.vec(x, 1.5); hi.dir = vector():set(0, 0, -1)
  hi.direction = function(s) return s.dir end
  hi.movement_type = function() return WALK_MV end

  assert(low:id() < hi:id(), "precondition: low:id() < hi:id()")
  local tg = F.time()
  local north_vid = level.vertex_id(F.vec(x, 8))
  local south_vid = level.vertex_id(F.vec(x, -8))

  -- (a) Lower ID asks higher ID -> higher ID yields
  assert(FIGHT.nav.request_yield(low, north_vid, tg) == true,
    "lower-ID marching NPC must make higher-ID mate yield")
  assert(FIGHT.nav.yield_requests[hi:id()] ~= nil and FIGHT.nav.yield_requests[hi:id()].requester == low:id())

  -- (b) Higher ID tries to ask lower ID while active/recent mutual yield -> lower ID wins (does NOT yield)
  assert(FIGHT.nav.request_yield(hi, south_vid, tg + 200) == false,
    "higher-ID mate must NOT force lower-ID mate to yield during active mutual yield")
  assert(FIGHT.nav.yield_requests[low:id()] == nil, "lower-ID NPC stays un-yielded")

  -- (c) Even after hi's yield completes/expires cleanly, within 2500ms yield_recent tie-break
  --     must prevent hi from bouncing a yield request back onto lower-ID winner
  hi.pos = F.vec(x, 3.0)
  local req_hi = FIGHT.nav.yield_requests[hi:id()]
  local t_exp = req_hi.until_at + 20
  assert(FIGHT.nav.check_yield(hi, t_exp) == nil)
  hi.pos = F.vec(x, 1.5)
  assert(FIGHT.nav.request_yield(hi, south_vid, t_exp + 500) == false,
    "within 2500ms after hi yielded to low, hi must NOT force lower-ID mate to yield")
  assert(FIGHT.nav.yield_requests[low:id()] == nil, "lower-ID mate holds steady and advances")
end)

-- ============================================================================
-- 3. local_rally bypassed on FIGHT.player_order(squad, tg) only
--    (non-player-ordered contact_squads > 0 still enters local_rally per test_r18:535)
-- ============================================================================
case("R29_3_local_rally_skipped_on_player_order_only", function(x)
  local tid = make_smart(x, 100, "renegade", false, "r29_rally_tgt")
  local gsq = F.enemies(x, 100, 4)
  F.board.smarts[tid] = { squads = { [gsq.id] = true } }

  local first, f1 = F.squad("r29_first", x, 90, 4); first.assigned_target_id = tid
  local _, ffoe = F.enemies(x, 115, 2)
  F.engage(f1, ffoe)
  F.tick(f1, 250)

  -- (a) Player-ordered joining squad with lagging mate >20m behind MUST bypass local_rally
  local second, f2 = F.squad("r29_ord", x + 40, 20, 3)
  second.current_action = 0
  second.assigned_target_id = tid
  second.current_target_id = tid
  second.gw_order_target = tid
  second.gw_order_at = F.time()
  f2[3].pos = F.vec(x + 40, -10) -- 30m behind commander (>20m!)
  F.board.squads = { [first.id] = first, [second.id] = second }

  assert(FIGHT.player_order(second, F.time()) == true, "precondition: player_order active")
  local ap_ord = M.approach_commander(second, f2[1], F.smarts[tid])
  assert(ap_ord ~= nil and ap_ord.phase ~= "gather" and not ap_ord.local_rally and M.gathering(second) == false,
    "player-ordered squad must bypass local_rally gather pause; got phase=" .. tostring(ap_ord and ap_ord.phase))

  -- (b) Non-player-ordered joining squad with identical lagging mate STILL enters local_rally (test_r18:535)
  local third, f3 = F.squad("r29_ai", x + 45, 20, 3)
  third.current_action = 0
  third.assigned_target_id = tid
  third.current_target_id = tid
  third.gw_order_target = nil
  f3[3].pos = F.vec(x + 45, -10)
  F.board.squads[third.id] = third

  assert(FIGHT.player_order(third, F.time()) == false, "precondition: not player_ordered")
  local ap_ai = M.approach_commander(third, f3[1], F.smarts[tid])
  assert(ap_ai ~= nil and ap_ai.phase == "gather" and ap_ai.local_rally == true and M.gathering(third) == true,
    "non-player-ordered joining squad with mate >20m behind must still enter local_rally")
  F.board.squads = nil
end)

-- ============================================================================
-- 4. FIGHT.origin_departing, FIGHT.can_return_fire(..., check_lane),
--    and blind st.bad[st.vid] = tg + 12000 cooldown
-- ============================================================================
case("R29_4_origin_departing_can_return_fire_and_blind_reclaim_cd", function(x)
  -- (a) FIGHT.origin_departing
  assert(type(FIGHT.origin_departing) == "function", "FIGHT.origin_departing helper must exist")
  local orig_id = make_smart(x, 0, "csky", true, "r29_orig")
  local tgt_id = make_smart(x, 140, "bandit", false, "r29_dest")
  local def_sq = F.squad("r29_def", x, -4, 2, 1, orig_id)
  def_sq.online = true; def_sq.current_action = 1; def_sq.smart_id = orig_id
  F.board.smarts[orig_id].squads[def_sq.id] = true

  local sq, men = F.squad("r29_dep", x, 4, 2, 0, orig_id)
  local tg = F.time()
  sq.current_action = 0
  sq.assigned_target_id, sq.current_target_id = tgt_id, tgt_id
  sq.gw_order_target, sq.gw_order_at = nil, nil

  local area_march = { kind = "march", center = F.smarts[tgt_id].position }
  local area_base = { kind = "base", center = F.smarts[tgt_id].position }
  assert(FIGHT.origin_departing(men[1], sq, tg, area_march, true) == true,
    "origin_departing(require_march_auto=true) auto-seeds and returns true inside origin smart")
  assert(FIGHT.origin_departing(men[1], sq, tg, area_base, true) == false,
    "origin_departing(require_march_auto=true) must return false when area.kind ~= 'march'")
  assert(FIGHT.origin_departing(men[1], sq, tg, area_base, false) == true,
    "origin_departing(require_march_auto=false) returns true without area.kind == 'march' restriction")

  local g = assert(groups_tbl[sq.id])
  g.depart_auto = nil
  assert(FIGHT.origin_departing(men[1], sq, tg, area_march, true) == false,
    "origin_departing(require_march_auto=true) gates on ordered_march or depart_auto")
  sq.gw_order_target, sq.gw_order_at = tgt_id, tg
  g.depart_until = tg + 75000
  assert(FIGHT.origin_departing(men[1], sq, tg, area_march, true) == true,
    "origin_departing(require_march_auto=true) returns true with active player_order")

  -- (b) FIGHT.can_return_fire(npc, ene_pos, tg, see, check_lane)
  assert(type(FIGHT.can_return_fire) == "function", "FIGHT.can_return_fire helper must exist")
  local _, rmen = F.squad("r29_rf", x + 300, 0, 2, 0)
  local _, rfoes = F.enemies(x + 300, 30, 1)
  local shooter, buddy, foe = rmen[1], rmen[2], rfoes[1]
  shooter.pos = F.vec(x + 300, 0); shooter.can_see = true
  buddy.pos = F.vec(x + 315, 10) -- clear of firing lane
  foe.pos = F.vec(x + 300, 30)
  F.engage(rmen, rfoes)
  F.tick(rmen, 250)

  local ep = foe:position()
  assert(FIGHT.can_return_fire(shooter, ep, F.time(), true, false),
    "can_return_fire(..., check_lane=false) returns posture on clear lane")
  assert(FIGHT.can_return_fire(shooter, ep, F.time(), true, true),
    "can_return_fire(..., check_lane=true) returns posture when lane is safe")

  -- Move buddy into firing lane -> both answer_posture (internal safe_lane) and check_lane=true block
  buddy.pos = F.vec(x + 300, 10)
  assert(not FIGHT.can_return_fire(shooter, ep, F.time(), true, true),
    "can_return_fire(..., check_lane=true) must block when buddy fouls safe_lane")

  -- Isolate check_lane=true vs false wrapper gate (with answer_posture returning posture)
  local orig_ap = FIGHT.answer_posture
  FIGHT.answer_posture = function() return "stand" end
  assert(FIGHT.can_return_fire(shooter, ep, F.time(), true, false) == "stand",
    "can_return_fire(..., check_lane=false) skips extra safe_lane check")
  assert(not FIGHT.can_return_fire(shooter, ep, F.time(), true, true),
    "can_return_fire(..., check_lane=true) enforces tactics.safe_lane")
  FIGHT.answer_posture = orig_ap

  buddy.pos = F.vec(x + 315, 10)
  db.storage[shooter:id()].rx_dont_shoot = true
  assert(not FIGHT.can_return_fire(shooter, ep, F.time(), true, false),
    "can_return_fire must return falsy when rx_dont_shoot is set")
  db.storage[shooter:id()].rx_dont_shoot = nil

  -- (c) blind st.bad[st.vid] = tg + 12000 on release
  local _, bmen = F.squad("r29_blind", x + 600, 0, 1, 0)
  local _, bfoes = F.enemies(x + 600, 35, 1)
  local bn, bfoe = bmen[1], bfoes[1]
  bn.can_see = false
  F.engage(bmen, bfoes)
  F.tick(bmen, 250)
  local sc = F.scheme(bn)
  local b_tg = F.time()
  local old_vid = level.vertex_id(F.vec(x + 600, 1))
  local old_anchor = level.vertex_id(F.vec(x + 600, 2))
  local new_anchor = level.vertex_id(F.vec(x + 600, 28)) -- > HOLD_SHIFT away
  bn.pos = F.vec(x + 600, 1)
  sc.st.vid = old_vid
  sc.st.kind = "blind"
  sc.st.at_cover = true
  sc.st.anchor = old_anchor
  sc.st.anchor_role = "hold"
  sc.st.blind_since = b_tg - 1500
  sc.st.bad = {}
  sc.st.cover_regular_until = b_tg + 60000
  roles_tbl[bn:id()] = {
    role = "hold", anchor = new_anchor, target_id = bfoe:id(), expire = b_tg + 10000,
  }
  sc.act:execute()
  assert(sc.st.bad and sc.st.bad[old_vid] == b_tg + 12000,
    "blind spot >= 1000ms released on anchor change must arm st.bad[old_vid] = tg + 12000; got " ..
    tostring(sc.st.bad and sc.st.bad[old_vid]))
end)

-- ============================================================================
-- 5. xr_reach_task action_reach_task_location:initialize clears state_mgr
--    animpoint locks when off-ladder (and skips on-ladder + safe on mocks)
-- ============================================================================
case("R29_5_xr_reach_task_initialize_clears_state_mgr_off_ladder", function()
  local env, state, _, make_npc = build_reach_env()
  local npc = make_npc(1001, 100, make_vec(0, 0, 0), nil)

  local sm_calls = { set_state = {}, anim_set = 0, anim_ctrl = 0, astate_set = 0, astate_ctrl = 0 }
  local sm_mock = {
    combat = true, alife = true, target_state = "animpoint_sit_normal",
    set_state = function(self, st, _, _, _, extra)
      sm_calls.set_state[#sm_calls.set_state + 1] = { st = st, fast = extra and extra.fast_set }
      self.target_state = st
    end,
    animation = {
      set_state = function(_, a, b) assert(a == nil and b == true); sm_calls.anim_set = sm_calls.anim_set + 1 end,
      set_control = function() sm_calls.anim_ctrl = sm_calls.anim_ctrl + 1 end,
    },
    animstate = {
      set_state = function(_, a, b) assert(a == nil and b == true); sm_calls.astate_set = sm_calls.astate_set + 1 end,
      set_control = function() sm_calls.astate_ctrl = sm_calls.astate_ctrl + 1 end,
    },
  }
  state.db_storage[1001].state_mgr = sm_mock

  local st = {
    _stall_detour_vid = 150, _stall_detour_until = 200000,
    _stall_detour_tgt = 9001, _stall_detour_pos = { x = 1 }, _stall_detour_at = 50000,
  }
  local act = env.action_reach_task_location("reach", st)
  act.object = npc
  act.st = st

  -- (a) Off-ladder: clears animations, state_mgr combat/anim locks (preserving sm.alife!), and stall-detour fields
  act:initialize()
  assert((npc._cleared_anims or 0) == 1, "off-ladder initialize must call npc:clear_animations()")
  assert(sm_mock.combat == false and sm_mock.alife == true,
    "must clear sm.combat and NEVER clear sm.alife (preempts alife planner via act_state_mgr_to_idle)")
  assert(#sm_calls.set_state == 1 and sm_calls.set_state[1].st == "idle" and sm_calls.set_state[1].fast == true,
    "must reset sm:set_state('idle', ..., {fast_set=true})")
  assert(sm_calls.anim_set == 1 and sm_calls.anim_ctrl == 1, "must clear sm.animation")
  assert(sm_calls.astate_set == 1 and sm_calls.astate_ctrl == 1, "must clear sm.animstate")
  assert(st._stall_detour_vid == nil and st._stall_detour_until == nil and
    st._stall_detour_tgt == nil and st._stall_detour_pos == nil and st._stall_detour_at == nil,
    "initialize must clear _stall_detour_* fields")

  -- (b) On-ladder: must NOT interrupt active climb via clear_animations / state_mgr idle reset
  state.on_ladder_by_id[1001] = 1
  npc._cleared_anims = 0
  sm_mock.target_state = "assault"
  sm_calls = { set_state = {}, anim_set = 0, anim_ctrl = 0, astate_set = 0, astate_ctrl = 0 }
  act:initialize()
  assert(npc._cleared_anims == 0, "on-ladder initialize must NOT call clear_animations()")
  assert(sm_calls.anim_set == 0 and sm_calls.astate_set == 0,
    "on-ladder initialize must NOT reset state_mgr animations")
  state.on_ladder_by_id[1001] = nil

  -- (c) Mock safety: missing clear_animations and partial/nil state_mgr must not error
  local safe_npc = make_npc(1002, 100, make_vec(0, 0, 0), nil, { no_clear_animations = true })
  local safe_act = env.action_reach_task_location("reach_safe", {})
  safe_act.object = safe_npc
  state.db_storage[1002].state_mgr = nil
  safe_act:initialize()
  state.db_storage[1002].state_mgr = { combat = true, alife = true } -- missing set_state / animation / animstate
  safe_act:initialize()
end)

-- ============================================================================
-- 6. commander_execute: player_ordered lag=="walk" wide_gap bypass,
--    preserving hostile lag=="stand" halt and non-ordered allies_fighting walk
-- ============================================================================
case("R29_6_commander_execute_player_ordered_lag_walk_bypass_and_guards", function()
  local env, state, _, make_npc, make_smart_obj = build_reach_env()
  local smart_friendly = make_smart_obj(9001, "r29_friendly", "csky", 100, 0, 200, 20)
  local smart_hostile = make_smart_obj(9002, "r29_hostile", "bandit", 100, 0, 200, 20)

  local sq = {
    id = 7001, is_squad = true, player_id = "csky", current_action = 0,
    assigned_target_id = 9002, current_target_id = 9002,
    m_game_vertex_id = 1, rush_to_target = false,
    _members = { 1001, 1002 },
    commander_id = function(s) return s._members[1] end,
    squad_members = function(s)
      local i = 0
      return function() i = i + 1; local id = s._members[i]; return id and { id = id } end
    end,
    get_squad_community = function() return "csky" end,
  }
  state.objects[7001] = sq

  local cmd = make_npc(1001, 300, make_vec(40, 0, 0), sq)
  local sol = make_npc(1002, 301, make_vec(0, 0, 0), sq) -- 40m behind (> wide_gap=28m)
  local act = env.action_reach_task_location(cmd, "cmd", {})
  act.object = cmd; act.st = {}

  local march_lag_fn = assert(find_upvalue(env.action_reach_task_location.commander_execute, "march_lag"))
  local lag_state = assert(find_upvalue(march_lag_fn, "lag_state"))

  -- (a) player_ordered on non-hostile OR hostile smart outside near_hostile with lag=="walk", wide_gap==true:
  --     must keep move.run (wide_gap does not slow player_ordered when not has_tail)
  sq.assigned_target_id = 9001
  sq.current_target_id = 9001
  sq.gw_order_target = 9001
  sq.rush_to_target = false
  lag_state[sq.id] = nil
  state.now = 110000
  local ml, wg = march_lag_fn(sq, cmd)
  assert(ml == "walk" and wg == true, "precondition: lag=='walk', wide_gap==true")
  act.st = {}
  act:commander_execute(sq)
  assert(cmd._mv == env.move.run,
    "player_ordered with lag=='walk' and wide_gap must keep move.run; got " .. tostring(cmd._mv))

  -- Also on hostile smart > near_hostile (cmd at -50, smart at 100 -> 150m > near_hostile):
  -- rush_to_target = true (non-hostile false), player_ordered == true, lag == "walk" -> keeps move.run!
  sq.assigned_target_id = 9002
  sq.current_target_id = 9002
  sq.gw_order_target = 9002
  sq.rush_to_target = true
  cmd._pos = make_vec(-50, 0, 0)
  sol._pos = make_vec(-90, 0, 0) -- 40m behind, 150m from hostile smart (> near_hostile)
  lag_state[sq.id] = nil
  state.now = 115000
  local ml_h, wg_h = march_lag_fn(sq, cmd)
  assert(ml_h == "walk" and wg_h == true, "precondition: hostile far lag=='walk', wide_gap==true")
  act.st = {}
  act:commander_execute(sq)
  assert(cmd._mv == env.move.run,
    "player_ordered far from hostile smart with lag=='walk' and wide_gap must keep move.run")

  -- (b) Hostile smart within near_hostile (60m): lag == "stand" MUST still halt at move.stand
  cmd._pos = make_vec(40, 0, 0)
  sol._pos = make_vec(0, 0, 0)
  lag_state[sq.id] = nil
  state.now = 120000
  assert(march_lag_fn(sq, cmd) == "stand", "precondition: hostile smart near_hostile yields lag=='stand'")
  act.st = {}
  act:commander_execute(sq)
  assert(cmd._mv == env.move.stand,
    "player_ordered near hostile smart must still honor lag=='stand'")

  -- (c) Non-player-ordered allies_fighting with tail gap >= 35m (test_r13:313): MUST still slow to move.walk
  --     Use distant hostile smart (> near_hostile) so reinforcing_target/non_hostile_rush is false (per R28).
  local ally = {
    id = 7002, is_squad = true, player_id = "csky", current_action = 0,
    assigned_target_id = 9002, position = make_vec(100, 0, 0), _members = { 2001 },
    squad_members = function(s) local i = 0; return function() i = i + 1; return s._members[i] and { id = s._members[i] } end end,
    get_squad_community = function() return "csky" end,
  }
  state.objects[7002] = ally
  make_npc(2001, 200, make_vec(100, 0, 0), ally)
  state.fighting_by_id[2001] = true
  sq.assigned_target_id = 9002
  sq.current_target_id = 9002
  sq.gw_order_target = nil
  sq.rush_to_target = false
  cmd._pos = make_vec(-40, 0, 0) -- 140m from hostile smart (> near_hostile)
  sol._pos = make_vec(-90, 0, 0) -- 50m >= 35m
  lag_state[sq.id] = nil
  state.now = 125000
  act.st = {}
  act:commander_execute(sq)
  assert(cmd._mv == env.move.walk,
    "non-player-ordered allies_fighting with 50m tail gap must still slow to move.walk; got " .. tostring(cmd._mv))

  -- (d) player_ordered with fighting tail (has_tail) MUST still allow move.walk
  sq.gw_order_target = 9001
  state.fighting_by_id[1002] = true
  lag_state[sq.id] = nil
  state.now = 130000
  act.st = {}
  act:commander_execute(sq)
  assert(cmd._mv == env.move.walk, "player_ordered with fighting_tail must still slow to move.walk")
end)

-- ============================================================================
-- 7. 4000ms < 1.5m mv~=stand stall detour + ladder/cell_width<=1/confined/
--    wait_vid/yield_vid exclusions + clear on target change / initialize
-- ============================================================================
case("R29_7_commander_4s_stall_detour_exclusions_and_resets", function()
  local env, state, _, make_npc, make_smart_obj = build_reach_env()
  make_smart_obj(9001, "r29_detour_tgt1", "csky", 60, 0, 200, 20)
  make_smart_obj(9002, "r29_detour_tgt2", "csky", 60, 40, 250, 20)

  local sq = {
    id = 7010, is_squad = true, player_id = "csky", current_action = 0,
    assigned_target_id = 9001, current_target_id = 9001,
    m_game_vertex_id = 1, rush_to_target = true,
    _members = { 1001 },
    commander_id = function(s) return s._members[1] end,
    squad_members = function() local i = 0; return function() i = i + 1; return i == 1 and { id = 1001 } or nil end end,
    get_squad_community = function() return "csky" end,
  }
  state.objects[7010] = sq

  local cmd = make_npc(1001, 100, make_vec(0, 0, 0), sq)
  -- Angular probe from vid 100 returns off-axis candidate 150 (nav_cell_width 4 >= 2)
  state.in_dir_fn = function(vid, dir, dist)
    if vid == 100 then
      if dist and dist >= 2.0 then return 150 end
      return 101 -- not confined
    end
    return 101
  end

  local act = env.action_reach_task_location(cmd, "cmd", {})
  act.object = cmd; act.st = {}

  -- (a) Exclusions must NOT trigger detour even after >= 4000ms without movement
  local function check_excluded(label, setup_fn, teardown_fn)
    act:initialize()
    act.st = {}
    cmd._pos = make_vec(0, 0, 0)
    cmd._mv = env.move.run
    setup_fn()
    state.now = 100000
    act:commander_execute(sq)
    state.now = 104500
    act:commander_execute(sq)
    assert(act.st._stall_detour_vid == nil and cmd._sent_vid ~= 150,
      "stall detour MUST be excluded when " .. label)
    teardown_fn()
  end

  check_excluded("on_ladder_now", function() state.on_ladder_by_id[1001] = 1 end, function() state.on_ladder_by_id[1001] = nil end)
  check_excluded("nav_cell_width<=1", function() state.cell_width_by_vid[100] = 1 end, function() state.cell_width_by_vid[100] = nil end)
  check_excluded("is_confined", function() state.confined_vids[100] = true end, function() state.confined_vids[100] = nil end)
  check_excluded("yield_vid", function() state.yield_vid_by_id[1001] = 400 end, function() state.yield_vid_by_id[1001] = nil end)
  check_excluded("wait_vid", function() state.ladder_wait_vid = 401 end, function() state.ladder_wait_vid = nil end)

  -- (b) Triggers after 4000ms < 1.5m movement when mv ~= stand, routes level_path to candidate 150 for 2000ms
  act:initialize()
  act.st = {}
  cmd._pos = make_vec(0, 0, 0)
  cmd._mv = env.move.run
  state.now = 200000
  act:commander_execute(sq)
  assert(cmd._sent_vid == 200 and act.st._stall_detour_vid == nil, "initial tick routes to dest 200")

  state.now = 203500
  cmd._pos = make_vec(0.5, 0, 0) -- < 1.5m
  act:commander_execute(sq)
  assert(act.st._stall_detour_vid == nil, "< 4000ms stall must not yet trigger detour")

  state.now = 204200 -- >= 4000ms from 200000
  act:commander_execute(sq)
  assert(act.st._stall_detour_vid == 150 and cmd._sent_vid == 150 and cmd._path_type == env.game_object.level_path,
    ">= 4000ms stall with mv~=stand must latch detour vid=150 on level_path; got sent=" .. tostring(cmd._sent_vid))

  -- Holds detour during 2000ms window
  state.now = 205500
  act:commander_execute(sq)
  assert(cmd._sent_vid == 150, "detour holds inside 2000ms window")

  -- Expires after 2000ms and resumes primary destination (200), honoring cooldown
  state.now = 206300
  act:commander_execute(sq)
  assert(act.st._stall_detour_vid == nil and cmd._sent_vid == 200,
    "after 2000ms detour expires, resumes primary dest 200")

  -- (c) Clears immediately when assigned_target_id changes
  state.now = 220000
  act.st = {}
  cmd._pos = make_vec(0, 0, 0)
  act:commander_execute(sq)
  state.now = 224500
  act:commander_execute(sq)
  assert(act.st._stall_detour_vid == 150)
  sq.assigned_target_id = 9002
  sq.current_target_id = 9002
  state.now = 224700
  act:commander_execute(sq)
  assert(act.st._stall_detour_vid == nil and cmd._sent_vid == 250,
    "changing assigned_target_id must clear active stall detour immediately")
end)

-- ============================================================================
-- 8. CNPP use_level_path covers all 6 CNPP levels (same-level -> level_path,
--    cross-level -> game_path)
-- ============================================================================
case("R29_8_cnpp_use_level_path_all_6_levels", function()
  local env, state, _, make_npc, make_smart_obj = build_reach_env()
  local set_dest = assert(find_upvalue(env.action_reach_task_location.commander_execute, "set_task_destination"))
  local npc = make_npc(1001, 100, make_vec(0, 0, 0), nil, { gv = 10 })
  local tgt = make_smart_obj(9001, "r29_cnpp_tgt", "csky", 65, 0, 200, 20)

  local cnpp_levels = {
    "l12_stancia",
    "l12_stancia_2",
    "l12u_sarcofag",
    "l12u_control_monolith",
    "l13_generators",
    "l13u_warlab",
  }
  for _, lvl in ipairs(cnpp_levels) do
    state.lvl_name = lvl
    state.npc_lvl = 1
    state.tgt_lvl = 1
    npc._path_type = nil; npc._sent_vid = nil; npc._dest_gv = nil
    set_dest(npc, tgt, "test_cnpp_same")
    assert(npc._path_type == env.game_object.level_path and npc._sent_vid == 200 and npc._dest_gv == nil,
      lvl .. " same_lvl (>30m, nav_direct=false) must choose level_path(200)")

    state.tgt_lvl = 2
    npc._path_type = nil; npc._sent_vid = nil; npc._dest_gv = nil
    set_dest(npc, tgt, "test_cnpp_cross")
    assert(npc._path_type == env.game_object.game_path and npc._dest_gv == 20,
      lvl .. " cross-level must keep game_path")
  end
end)

-- ============================================================================
-- 9. Static invariants for M1: pure CRLF, luajit -bl, xr_reach_task col0 == 29,
--    gw_squad_combat ox2_file <= 181 & total <= 183
-- ============================================================================
case("R29_9_m1_static_invariants_crlf_col0_and_ox2", function()
  local function read_all(p)
    local fh = assert(io.open(p, "rb"), "cannot open " .. p)
    local s = fh:read("*a")
    fh:close()
    return s
  end

  local specs = {
    { path = "gamedata/scripts/gw_squad_combat.script", max_ox2_file = 181, max_total = 183 },
    { path = "gamedata/scripts/xr_reach_task.script", expect_col0 = 29, max_total = 197 },
  }
  for _, sp in ipairs(specs) do
    local src = read_all(sp.path)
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
    assert(loadstring(src, "@" .. sp.path), sp.path .. " loadstring failed")

    if sp.expect_col0 then
      local col0 = 0
      for line in src:gmatch("([^\r\n]*)\r\n") do
        if line:sub(1, 6) == "local " then col0 = col0 + 1 end
      end
      assert(col0 == sp.expect_col0,
        string.format("%s col0=%d expected %d", sp.path, col0, sp.expect_col0))
    end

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
    local total = 200 - lo
    local ox2_file = total - 2
    assert(total < 198, string.format("%s total=%d >= 198", sp.path, total))
    if sp.max_ox2_file then
      assert(ox2_file <= sp.max_ox2_file and total <= sp.max_total,
        string.format("%s ox2_file=%d total=%d exceeds (%d/%d)",
          sp.path, ox2_file, total, sp.max_ox2_file, sp.max_total))
    end
  end
end)

print(string.format("ALL R29 PRIPYAT COMBAT & REACH TESTS PASSED (%d/%d)", passed, passed))

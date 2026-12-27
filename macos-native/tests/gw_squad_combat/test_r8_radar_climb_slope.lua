-- Round 8 regression tests for Radar climb slope navigation & scheduler fixes:
--   1. FIGHT.nav.direct: follows convex hill height (28.5 deg) while blocking walls/cliffs
--   2. FIGHT.nav.platform_full: skips O(N) FIGHT.each_stalker when pinfo.cap == nil
--   3. FIGHT.nav.ladder_pass: throttles O(N) scan on continuous hills, preserves steep ladders
--   4. FIGHT.nav.crowd_steer_vid: honors check_at throttle BEFORE nav_direct & steers on 25 deg slopes
--   5. FIGHT.nav.other_storey & FIGHT.muzzle_clear: 20 deg hill is not another storey; 1.8m side range
--   6. xr_reach_task: direct-path set_task_destination, get_npc_command, march_lag hysteresis, stall diag
--   7. xr_animpoint: nav_step_dest hops on >22m slope, 1500ms yield threshold, finalize clears nav_hop
--   8. gw_squad_combat: crowd_steer_vid 2D slope checks + steep_vertical in approach_commander/column_vid
--   9. xr_reach_task: commander never freezes on stationary ticks + throttled [reach_diag] stall diagnostic
--  10. xr_reach_task: direct goal pass-through on curved uphill & flat roads (no 18m ping-pong)
--  11. xr_reach_task: soldier_execute march_slot_vid running stability & walk<->run catchup hysteresis
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_r8_radar_climb_slope.lua

arg = arg or {}
if not arg[1] then arg[1] = "gamedata/scripts/gw_squad_combat.script" end
if not arg[2] then arg[2] = "gamedata/configs/ai_tweaks/gw_squad_combat.ltx" end

local base_dir = (arg[0] and arg[0]:match("^(.*/)")) or "macos-native/tests/gw_squad_combat/"
local _orig_getenv = os.getenv
os.getenv = function(k)
  if k == "SIM_SMART_COVER" then return "1" end
  return _orig_getenv(k)
end
dofile(base_dir .. "sim_dynamics.lua")
os.getenv = _orig_getenv

local F = assert(GW_COMBAT_FIXTURE, "GW_COMBAT_FIXTURE missing")
local M, Q, SC = F.M, F.Q, F.SC

local function find_upvalue(fn, target_name, seen, depth)
  seen, depth = seen or {}, depth or 0
  if type(fn) ~= "function" or seen[fn] or depth > 4 then return nil end
  seen[fn] = true
  for i = 1, 120 do
    local n, v = debug.getupvalue(fn, i)
    if not n then break end
    if n == target_name then return v end
    if type(v) == "function" then
      local found = find_upvalue(v, target_name, seen, depth + 1)
      if found ~= nil then return found end
    end
  end
end

local FIGHT = assert(find_upvalue(M.evaluator_squad_combat.evaluate, "FIGHT"))

local passed = 0
local serial = 380000
local function case(name, fn)
  F.reset()
  Q.reset()
  SC.reset()
  F.walls({})
  F.roofs({})
  F.water({})
  F.heights(nil)
  F.routes(nil)
  F.native_rays(true)
  db.level_doors = nil
  FIGHT.nav.doors = {cache = {}, count = 0}
  FIGHT.defense.indoor_cache = {entries = {}, count = 0}
  if FIGHT.nav.ladders then
    FIGHT.nav.ladders.busy = {}
    FIGHT.nav.ladders.own = {}
    FIGHT.nav.ladders.wait_since = {}
    FIGHT.nav.ladders.wait_seen = {}
    FIGHT.nav.ladders.wait_dir = {}
    FIGHT.nav.ladders.waiters = {}
    FIGHT.nav.ladders.climber_scan_at = {}
    FIGHT.nav.ladders.down_scan_at = {}
  end
  FIGHT.nav.crowd_steer = {}
  serial = serial + 3000
  fn(serial)
  F.walls({})
  F.roofs({})
  F.water({})
  F.heights(nil)
  F.routes(nil)
  passed = passed + 1
  print("PASS " .. name)
end

-- ============================================================================
-- 1. FIGHT.nav.direct convex hillside vs wall/cliff
-- ============================================================================
case("R8_1_nav_direct_convex_slope_and_wall", function(x)
  -- Convex hill along z = 0..30: rises steeply at z=10..20 so straight chord from z=0 to z=30 passes underground/into crest
  local function hill_y(_, z)
    if z <= 0 then return 0 end
    if z >= 30 then return 14 end
    -- Convex bump + continuous 25 deg grade: at z=15 chord is at 7.0+0.55=7.55, terrain is at 9.2 (> chord)
    local t = z / 30
    return 14 * (t + 0.08 * math.sin(t * math.pi))
  end
  F.heights(hill_y)
  local orig_solid = FIGHT.solid_distance
  -- Simulate chord hitting convex crest at mid-range (~15m) while sub-segments at local terrain height+0.55 stay clear
  FIGHT.solid_distance = function(from, dir, dist)
    if dist > 20 and math.abs((from.y or 0) - 0.55) < 0.2 then
      return 12.0 -- long chord hits convex hillside hump
    end
    return orig_solid(from, dir, dist)
  end

  local a_vid = level.vertex_id(F.vec(x, 0))
  local b_vid = level.vertex_id(F.vec(x, 30))
  local ok_wrap, err_wrap = pcall(function()
    assert(FIGHT.nav.direct(a_vid, b_vid) == true,
      "FIGHT.nav.direct must clear continuous convex 25-28 deg hillside via vertex-height segments")

    -- Add a real 2.0m wall at z=18.5 intersecting a sub-segment -> must return false
    F.walls({{x - 3, 18.5, x + 3, 18.5, 20.0}})
    FIGHT.nav.direct_cache = nil
    assert(FIGHT.nav.direct(a_vid, b_vid) == false,
      "FIGHT.nav.direct must reject real wall intersecting terrain-following sub-segment")
  end)
  FIGHT.solid_distance = orig_solid
  assert(ok_wrap, err_wrap)
end)

-- ============================================================================
-- 2. FIGHT.nav.platform_full skips O(N) FIGHT.each_stalker when pinfo.cap == nil
-- ============================================================================
case("R8_2_platform_full_skips_each_stalker_when_uncapped", function(x)
  local _, men = F.squad("pf_sq", x, 0, 2, 0)
  local top_vid = level.vertex_id(F.vec(x, 20))
  local top_pos = utils.level_vertex_position(top_vid)
  local pinfo = FIGHT.nav.platform_info(top_vid, top_pos)
  assert(pinfo and pinfo.cap == nil, "open hill destination must have pinfo.cap == nil")

  local scans = 0
  local orig_each = FIGHT.each_stalker
  FIGHT.each_stalker = function(...)
    scans = scans + 1
    return orig_each(...)
  end
  local ok_pf, err_pf = pcall(function()
    local full, cnt, cap = FIGHT.nav.platform_full(men[1], top_vid, top_pos, F.time(), true)
    assert(full == false and cnt == 0 and cap == nil, "uncapped platform_full must return false, 0, nil")
    assert(scans == 0, "uncapped platform_full must NOT invoke FIGHT.each_stalker, got scans=" .. tostring(scans))
  end)
  FIGHT.each_stalker = orig_each
  assert(ok_pf, err_pf)
end)

-- ============================================================================
-- 3. FIGHT.nav.ladder_pass throttles O(N) scan on continuous wide hill
-- ============================================================================
case("R8_3_ladder_pass_throttles_each_stalker_on_hill", function(x)
  F.heights(function(_, z) return math.max(0, z * 0.27) end) -- ~15 deg hillside
  local _, men = F.squad("lad_hill", x, 0, 2, 0)
  local dest_vid = level.vertex_id(F.vec(x, 55)) -- dy = +14.85m (> ladder_rise=1.2m), not steep_vertical
  local scans = 0
  local orig_each = FIGHT.each_stalker
  FIGHT.each_stalker = function(...)
    scans = scans + 1
    return orig_each(...)
  end
  local ok_lp, err_lp = pcall(function()
    for _ = 1, 6 do
      F.advance(250)
      local w, _, blk = FIGHT.nav.ladder_pass(men[1], dest_vid, F.time())
      assert(w == nil and not blk, "open hillside must not return ladder wait or block")
    end
    assert(scans == 1, "ladder_pass on continuous 15 deg hill must throttle each_stalker over 1500ms (1 scan, got " .. tostring(scans) .. ")")
  end)
  FIGHT.each_stalker = orig_each
  assert(ok_lp, err_lp)
end)

-- ============================================================================
-- 4. FIGHT.nav.crowd_steer_vid throttles BEFORE nav_direct & steers on 25 deg hill
-- ============================================================================
case("R8_4_crowd_steer_throttle_order_and_slope", function(x)
  F.heights(function(_, z) return math.max(0, z * 0.45) end) -- ~24.2 deg slope
  local _, men = F.squad("cs_hill", x, 0, 2, 0)
  men[1].pos = F.vec(x, 2); men[1].pos.y = 0.9
  men[2].pos = F.vec(x, 4.2); men[2].pos.y = 4.2 * 0.45 -- 2.2m ahead (along <= 2.8m) on 24 deg slope
  men[2].movement_type = function() return (move and move.stand) or 2 end
  local goal_vid = level.vertex_id(F.vec(x, 25))

  -- First call sets cs.check_at = tg + 400; next 3 calls within 300ms must NOT call FIGHT.nav.direct
  local steer1 = FIGHT.nav.crowd_steer_vid(men[1], goal_vid, F.time())
  assert(steer1 ~= nil, "crowd_steer_vid must steer around ahead blocker on 24 deg slope")

  -- Force cs.vid = nil with active check_at cooldown to verify direct() is NOT called before tg >= check_at
  FIGHT.nav.crowd_steer[men[1]:id()].vid = nil
  FIGHT.nav.crowd_steer[men[1]:id()].check_at = F.time() + 1000
  local direct_calls = 0
  local orig_direct = FIGHT.nav.direct
  FIGHT.nav.direct = function(...)
    direct_calls = direct_calls + 1
    return orig_direct(...)
  end
  local ok_cs, err_cs = pcall(function()
    assert(FIGHT.nav.crowd_steer_vid(men[1], goal_vid, F.time() + 200) == nil)
    assert(FIGHT.nav.crowd_steer_vid(men[1], goal_vid, F.time() + 400) == nil)
    assert(direct_calls == 0, "crowd_steer_vid must skip FIGHT.nav.direct while throttled, got " .. tostring(direct_calls))
  end)
  FIGHT.nav.direct = orig_direct
  assert(ok_cs, err_cs)
end)

-- ============================================================================
-- 5. FIGHT.nav.other_storey & FIGHT.muzzle_clear
-- ============================================================================
case("R8_5_other_storey_slope_and_muzzle_clear_range", function(x)
  -- 20 deg continuous hillside: rise=10, horiz=28 -> NOT other storey
  local p0 = F.vec(x, 0); p0.y = 0
  local p_hill = F.vec(x, 28); p_hill.y = 10
  assert(FIGHT.nav.other_storey(p0, p_hill) == false,
    "20 deg hillside (dy=10 at 28m) must NOT classify as other_storey")
  -- Rooftop 103c geometry: horiz=8.06m, rise=4.0m -> still other_storey
  local p_roof = F.vec(x + 4, -7); p_roof.y = 4.0
  assert(FIGHT.nav.other_storey(p0, p_roof) == true,
    "4m rooftop 8m away must still classify as other_storey")

  -- Distant roadside obstacle at 2.3m (between old 1.8m and 2.75m side_range) no longer blocks wide stand shot,
  -- while close 1.1m corner still clips.
  F.walls({{x - 5, 2.3, x + 0.35, 2.3, 2.5}})
  assert(FIGHT.muzzle_clear(F.vec(x, 0), F.vec(x + 4.0, 20.0), true) == true,
    "distant 2.3m side brush/bank outside 1.8m side_range must not block clear 20m muzzle line")
  F.walls({{x - 5, 1.1, x + 0.15, 1.1, 2.5}})
  assert(FIGHT.muzzle_clear(F.vec(x, 0), F.vec(x + 4.0, 20.0), true) == false,
    "close 1.1m corner within 1.8m side_range must still block wide muzzle_clear")
end)

-- ============================================================================
-- 6 & 7. xr_reach_task (direct-path, formation, march_lag, stall diag) & xr_animpoint
-- ============================================================================
local V = {}
V.__index = V
local function make_vec(x, y, z) return setmetatable({x = x or 0, y = y or 0, z = z or 0}, V) end
function V:set(a, b, c)
  if type(a) == "table" then self.x, self.y, self.z = a.x or 0, a.y or 0, a.z or 0
  else self.x, self.y, self.z = a or 0, b or 0, c or 0 end
  return self
end
function V:sub(a, b)
  if b then self.x, self.y, self.z = (a.x or 0) - (b.x or 0), (a.y or 0) - (b.y or 0), (a.z or 0) - (b.z or 0)
  else self.x, self.y, self.z = self.x - (a.x or 0), self.y - (a.y or 0), self.z - (a.z or 0) end
  return self
end
function V:magnitude() return math.sqrt(self.x * self.x + self.y * self.y + self.z * self.z) end
function V:normalize() local m = self:magnitude(); if m > 0 then self.x, self.y, self.z = self.x / m, self.y / m, self.z / m end; return self end
function V:distance_to_sqr(o) return (self.x - (o.x or 0))^2 + (self.y - (o.y or 0))^2 + (self.z - (o.z or 0))^2 end
function V:distance_to(o) return math.sqrt(self:distance_to_sqr(o)) end

local function make_sandbox(extra)
  local env = {}
  env._G = env
  setmetatable(env, { __index = _G })
  env.vector = function() return make_vec(0, 0, 0) end
  env.vector_rotate_y = function(v, deg)
    local rad = math.rad(deg or 0)
    local c, s = math.cos(rad), math.sin(rad)
    return make_vec(v.x * c - v.z * s, v.y, v.x * s + v.z * c)
  end
  env.vector_cross = function(a, b)
    return make_vec(0, a.z * b.x - a.x * b.z, 0)
  end
  env.yaw_degree = function(a, b)
    local dot = math.max(-1, math.min(1, a.x * b.x + a.z * b.z))
    return math.deg(math.acos(dot))
  end
  env.printf = function() end
  env.MAX_U32_TYPE_SIZE = 4294967295
  env.MAX_COUNT_ID_SIZE = 65535
  env.class = function(name)
    local cls = {}
    cls.__index = cls
    setmetatable(cls, {
      __call = function(t, ...)
        local obj = setmetatable({}, t)
        if obj.__init then obj:__init(...) end
        return obj
      end,
    })
    env[name] = cls
    return function(parent)
      if parent then
        setmetatable(cls, {
          __index = parent,
          __call = function(t, ...)
            local obj = setmetatable({}, t)
            if obj.__init then obj:__init(...) end
            return obj
          end,
        })
      end
    end
  end
  env.super = function() end
  env.property_evaluator = {}
  env.action_base = { initialize = function() end, execute = function() end, finalize = function() end }
  if extra then for k, v in pairs(extra) do env[k] = v end end
  return env
end

do
  local T = 200000
  local db_tbl = { storage = {} }
  local lpos = {}
  -- Straight road up 26 deg hill: vid 1000..1120 along +Z, y = z * 0.48
  for z = 0, 120 do
    lpos[1000 + z] = make_vec(0, z * 0.48, z)
  end
  -- Side slots at z=8..14
  lpos[2001] = make_vec(2.0, 10 * 0.48, 10)
  lpos[2002] = make_vec(2.0, 12 * 0.48, 12)
  -- Stacked storey vertex directly above z=5 (horiz=1.5m, dy=+4.1m above cmd)
  lpos[3000] = make_vec(1.5, 6.5, 5)

  local col_vid = 2001
  local tgt_smart = {
    smart = true, owning_faction = "bandit", id = 55,
    clsid = function() return 1 end,
    position = lpos[1060],
    get_location = function() return lpos[1060], 1060, 9 end,
  }
  local diag_logs = {}
  local sent_vids_6 = {}
  local r_env = make_sandbox({
    time_global = function() return T end,
    printf = function(fmt, ...)
      local ok, s = pcall(string.format, fmt, ...)
      diag_logs[#diag_logs + 1] = ok and s or tostring(fmt)
    end,
    move = { walk = 1, run = 2, stand = 0, standing = 3, crouch = 4 },
    anim = { free = 1, danger = 2, panic = 3 },
    look = { path_dir = 1, direction = 2 },
    game_object = { game_path = 1, level_path = 2 },
    clsid = { smart_terrain = 1, online_offline_group_s = 2 },
    db = db_tbl,
    IsStalker = function() return true end,
    IsWounded = function() return false end,
    IsSmart = function(o) return o and o.smart == true end,
    character_community = function() return "csky" end,
    get_object_squad = function(n) return n._sq end,
    game_relations = { is_factions_friends = function(a, b) return a == b end },
    xr_conditions = { surge_started = function() return false end },
    alife_object = function() return nil end,
    game_graph = function() return { valid_vertex_id = function() return true end, vertex = function() return { level_id = function() return 1 end } end } end,
    level = {
      valid_vertex = function() return true end,
      vertex_in_direction = function(vid, dir, dist)
        if math.abs(dir.x or 0) > 0.3 then return 2001 end
        local z = vid - 1000
        if vid == 2001 then return 2002 end
        local nz = math.max(0, math.min(100, math.floor(z + (dir.z or 1) * dist + 0.5)))
        return 1000 + nz
      end,
    },
    utils = {
      send_to_nearest_accessible_vertex = function(n, v)
        if n and type(n.id) == "function" then sent_vids_6[n:id()] = v end
        return v
      end,
      level_vertex_position = function(v) return lpos[v] or make_vec(0, 0, 0) end,
      vector_cmp = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end,
    },
    simulation_objects = { get_sim_obj_registry = function() return { objects = { [55] = tgt_smart } } end },
    gw_squad_combat = {
      combat_active = function() return false end,
      recent_contact = function() return false end,
      approach_commander = function() return nil end,
      approach_slot = function() return nil end,
      nav_confined = function() return false end,
      nav_bottleneck = function() return false end,
      nav_direct = function() return true end,
    },
  })
  local chunk, err = loadfile("gamedata/scripts/xr_reach_task.script")
  assert(chunk, err)
  setfenv(chunk, r_env); chunk()

  local set_task_dest = assert(find_upvalue(r_env.action_reach_task_location.commander_execute, "set_task_destination"))
  local get_cmd = assert(find_upvalue(r_env.action_reach_task_location.soldier_execute, "get_npc_command"))
  local mlag = assert(find_upvalue(r_env.action_reach_task_location.commander_execute, "march_lag"))

  local function mk_npc(id, lvid)
    local p = lpos[lvid]
    local n = { _id = id, _lv = lvid, pos = make_vec(p.x, p.y, p.z), speed = r_env.move.run }
    function n:id() return self._id end
    function n:alive() return true end
    function n:position() return self.pos end
    function n:direction() return make_vec(0, 0, 1) end
    function n:level_vertex_id() return self._lv end
    function n:dest_level_vertex_id() return self._lv end
    function n:location_on_path(d) return math.min(1060, self._lv + math.floor(d)) end
    function n:game_vertex_id() return 9 end
    function n:is_talking() return false end
    function n:accessible() return true end
    function n:is_builded_path_failed() return false end
    function n:is_body_turning() return false end
    function n:movement_type() return self.speed end
    function n:target_movement_type() return self.speed end
    function n:body_state() return r_env.move.standing end
    function n:best_enemy() return nil end
    function n:set_movement_type(v) self.speed = v end
    function n:set_body_state() end
    function n:set_mental_state() end
    function n:set_path_type() end
    function n:set_desired_position() end
    function n:set_desired_direction() end
    function n:set_dest_game_vertex_id() end
    function n:set_sight() end
    db_tbl.storage[id] = { object = n }
    return n
  end

  local cmd = mk_npc(501, 1005)
  local sub = mk_npc(502, 1000) -- 5m behind, dy = -2.4m (continuous 26 deg hill)
  local sq = { id = 999, player_id = "csky", assigned_target_id = 55 }
  function sq:commander_id() return cmd:id() end
  function sq:squad_members()
    local list = { {id = cmd:id()}, {id = sub:id()} }
    local i = 0
    return function() i = i + 1; return list[i] end
  end
  cmd._sq, sub._sq = sq, sq

  -- 6a. set_task_destination passes goal vertex directly on 26 deg continuous slope and stacked storey (no 18m slicing)
  local sent_6a = set_task_dest(sub, tgt_smart, "6a")
  assert(sent_6a == 1060 and sent_vids_6[502] == 1060,
    "set_task_destination on 26 deg continuous hill must pass direct goal 1060, got " .. tostring(sent_6a))
  local stacked_tgt = { get_location = function() return lpos[3000], 3000, 9 end }
  assert(set_task_dest(sub, stacked_tgt, "6a") == 3000,
    "set_task_destination to stacked storey (horiz=1.5m, dy=4m) must pass exact goal 3000")

  -- 6b. get_npc_command uses side formation (2002) instead of column fallback on 26 deg hill, but collapses on stacked storey
  local slot_v = get_cmd(sub, true)
  assert(slot_v == 2002, "get_npc_command on 26 deg hill (dy=-2.4m) must keep side formation (2002), got " .. tostring(slot_v))
  sub.pos = make_vec(lpos[3000].x, lpos[3000].y, lpos[3000].z)
  sub._lv = 3000
  local col_v = get_cmd(sub, true)
  assert(col_v == 1005, "get_npc_command on stacked floor (horiz=1.5m, dy=3.76m from cmd) must collapse to column_follow_vertex (1005), got " .. tostring(col_v))

  -- 6c. march_lag extends patience during regular non-approach march when lagging mate closes >=4m per 4s,
  --     uses >25m enter / <=16m exit hysteresis, never returns "stand", and abandons stuck mate after >20s
  local cmd_l = mk_npc(601, 1110)
  local sub_l = mk_npc(602, 1000) -- 110m behind (>25m even after 50m advance), not fighting
  local sq_l = { id = 1001, player_id = "csky", assigned_target_id = 55 }
  function sq_l:commander_id() return cmd_l:id() end
  function sq_l:squad_members()
    local list = { {id = cmd_l:id()}, {id = sub_l:id()} }
    local i = 0
    return function() i = i + 1; return list[i] end
  end
  for step_i = 1, 8 do
    T = T + 3000 -- up to 21s elapsed from started (>20s LAG.slow_ms, <=25s regular cap_ms) while closing 5m each tick
    local z_now = step_i * 5
    sub_l.pos = make_vec(0, z_now * 0.48, z_now)
    local mode = mlag(sq_l, cmd_l, nil)
    assert(mode == "walk", "march_lag regular march must extend patience past 20s (up to 25s cap) while mate closes distance (step " .. step_i .. ", mode=" .. tostring(mode) .. ")")
  end
  -- Hysteresis: closing to ~13m holds "walk"; closing to <=10m (z=102 -> 8.8m) releases to false (T += 1500 clears 1000ms cache)
  T = T + 1500
  sub_l.pos = make_vec(0, 98 * 0.48, 98) -- ~13.3m 3D behind (between 10m and 16m, 22.5s <= 25s cap)
  assert(mlag(sq_l, cmd_l, nil) == "walk", "march_lag hysteresis must hold 'walk' at ~13m until <=10m")
  T = T + 1500
  sub_l.pos = make_vec(0, 102 * 0.48, 102) -- ~8.8m 3D behind (<=10m, 24s <= 25s cap)
  assert(mlag(sq_l, cmd_l, nil) == false, "march_lag must release back to run (false) once all mates <=10m")
  -- Re-enter at 40m behind and stall sub_l: after >20s with 0 progress, must stop waiting (ignore_until)
  T = T + 2500
  sub_l.pos = make_vec(0, 70 * 0.48, 70)
  assert(mlag(sq_l, cmd_l, nil) == "walk", "march_lag re-enters 'walk' at 40m (>25m)")
  for _ = 1, 8 do
    T = T + 3000
    local m = mlag(sq_l, cmd_l, nil)
    assert(m ~= "stand", "march_lag must NEVER return 'stand'")
  end
  assert(mlag(sq_l, cmd_l, nil) == false, "march_lag must still abandon truly stuck mate after 20s stall")

  -- 6d. Stationary commander never freezes to move.stand; emits throttled [reach_diag] stall after 12s
  local diag_npc = mk_npc(701, 1000)
  diag_npc._sq = sq
  local diag_sq = { id = 1701, player_id = "csky", assigned_target_id = 55 }
  function diag_sq:commander_id() return diag_npc:id() end
  function diag_sq:squad_members()
    local list = { {id = diag_npc:id()} }
    local i = 0
    return function() i = i + 1; return list[i] end
  end
  local act_diag = setmetatable({ object = diag_npc, st = {} }, { __index = r_env.action_reach_task_location })
  diag_logs = {}
  act_diag:commander_execute(diag_sq)
  assert(diag_npc.speed == r_env.move.run and #diag_logs == 0, "initial tick must run without stall log")
  T = T + 6000
  act_diag:commander_execute(diag_sq)
  assert(diag_npc.speed == r_env.move.run and #diag_logs == 0, "stationary 6s (<12s) must not log stall or stand")
  T = T + 6500 -- 12.5s >= 12s
  act_diag:commander_execute(diag_sq)
  assert(diag_npc.speed == r_env.move.run and #diag_logs == 1 and diag_logs[1]:find("[reach_diag] stall", 1, true),
    "stationary >=12s must emit [reach_diag] stall without freezing to stand")
  T = T + 13000 -- 13s later (<15s throttle from previous log)
  act_diag:commander_execute(diag_sq)
  assert(#diag_logs == 1, "stall diagnostic must be throttled to <= 1 line per 15s")
  passed = passed + 1
  print("PASS R8_6_xr_reach_task_slope_lag_and_diag")
end

-- ============================================================================
-- 7. xr_animpoint: nav_step_dest hops, 1500ms yield delay, finalize clears nav_hop
-- ============================================================================
do
  local T = 300000
  local yield_calls = 0
  local step_calls = 0
  local last_sent_dest
  local a_pos = make_vec(0, 0, 0)
  local d_pos = make_vec(0, 18, 58)
  local anim_npc = {
    _lv = 100,
    position = function() return a_pos end,
    level_vertex_id = function(s) return s._lv end,
    set_dest_level_vertex_id = function(_, v) last_sent_dest = v end,
    set_path_type = function() end,
  }
  local ap_env = make_sandbox({
    time_global = function() return T end,
    game_object = { level_path = 2 },
    db = { actor = {} },
    isValidVertex = function(v) return v ~= nil end,
    xr_logic = { pick_section_from_condlist = function() return "walk" end },
    utils = { level_vertex_position = function(v) return v == 53638 and d_pos or make_vec(0, 5, 18) end },
    state_mgr = { set_state = function() end },
    gw_squad_combat = {
      is_urgent = function() return false end,
      nav_check_yield = function() return nil end,
      nav_ladder_pass = function() return nil end,
      nav_request_yield = function() yield_calls = yield_calls + 1 end,
      nav_step_dest = function(_, st, dv)
        step_calls = step_calls + 1
        st.nav_hop = { step = 54000 }
        return 54000
      end,
      nav_crowd_steer = function(_, v) return v end,
    },
  })
  local chunk_ap, err_ap = loadfile("gamedata/scripts/xr_animpoint.script")
  assert(chunk_ap, err_ap)
  setfenv(chunk_ap, ap_env); chunk_ap()

  local st_ap = {
    animpoint = { position_vertex = 53638, vertex_position = d_pos, calculate_position = function() end },
    reach_movement = {}, reach_distance = 1.0,
  }
  local act_ap = ap_env.action_reach_animpoint(anim_npc, "reach_ap", st_ap)
  act_ap.object = anim_npc
  act_ap:execute()
  assert(step_calls == 1 and last_sent_dest == 54000 and st_ap.nav_hop ~= nil,
    "xr_animpoint must route long dest through nav_step_dest")
  T = T + 700
  act_ap:execute()
  assert(yield_calls == 0, "xr_animpoint must NOT request yield at 700ms (requires >=1500ms)")
  T = T + 900 -- 1600ms total
  act_ap:execute()
  assert(yield_calls == 1, "xr_animpoint must request yield once >=1500ms stationary")
  act_ap:finalize()
  assert(st_ap.nav_hop == nil, "xr_animpoint finalize() must clear st.nav_hop")
  passed = passed + 1
  print("PASS R8_7_xr_animpoint_step_yield_and_finalize")
end

-- ============================================================================
-- 8. gw_squad_combat: crowd_steer_vid 2D slope comparison & steep_vertical at approach_commander / column_vid
-- ============================================================================
case("R8_8_crowd_steer_2d_slope_and_steep_vertical", function(x)
  -- 8a. Steep 28.5 deg slope (tan=0.543) with short 4.6m horizontal goal:
  --     3D distance_to_sqr inflated by +29.5% previously rejected valid 2.8m candidate or prematurely cleared cs.vid.
  F.heights(function(_, z) return math.max(0, z * 0.543) end)
  local _, men = F.squad("cs_steep", x, 0, 2, 0)
  men[1].pos = F.vec(x, 2); men[1].pos.y = 2 * 0.543
  men[2].pos = F.vec(x, 3.8); men[2].pos.y = 3.8 * 0.543
  men[2].movement_type = function() return (move and move.stand) or 2 end
  local goal_vid = level.vertex_id(F.vec(x, 6.6)) -- 4.6m horiz, dy=+2.50m (< 4.6*0.65=2.99)

  local steer1 = FIGHT.nav.crowd_steer_vid(men[1], goal_vid, F.time())
  assert(steer1 ~= nil, "crowd_steer_vid must find steer candidate on 28.5 deg slope with short 4.6m goal")
  -- Advance 0.4m uphill along slope: active steer must stay valid (not cleared by 3D dy^2 inflation)
  men[1].pos = F.vec(x, 2.4); men[1].pos.y = 2.4 * 0.543
  local steer2 = FIGHT.nav.crowd_steer_vid(men[1], goal_vid, F.time() + 100)
  assert(steer2 == steer1,
    "active crowd_steer_vid on 28.5 deg slope must be retained using 2D horizontal distance, got " .. tostring(steer2))

  -- 8b. approach_commander (L7840): 26 deg continuous hillside (dy=+28.8m at 60m) is NOT confined_here -> gathers with lane,
  --     whereas steep vertical cliff (dy=+30m at 35m, 30 > 35*0.65=22.75) IS confined_here -> skips gather & lane.
  local function make_smart(sx, sz, faction, name)
    local hid = F.fresh_id()
    F.smarts[hid] = {
      id = hid, is_smart = true, owning_faction = faction or "bandit",
      position = F.vec(sx, sz),
      props = {},
      m_game_vertex_id = 1,
      name = function() return name or ("smart_" .. hid) end,
    }
    return F.smarts[hid]
  end
  F.heights(function(_, z) return math.max(0, z * 0.48) end)
  local sq_hill, hill_men = F.squad("app_hill", x, 0, 2, 0)
  hill_men[1].pos = F.vec(x, 0); hill_men[1].pos.y = 0
  hill_men[2].pos = F.vec(x, -25); hill_men[2].pos.y = 0 -- lagging mate triggers gather when not confined_here
  local smart_hill = make_smart(x, 60, "bandit", "rad_hill_tgt")
  smart_hill.position.y = 60 * 0.48 -- +28.8m (> 2.5m flat cap, 26 deg < 33 deg)
  sq_hill.assigned_target_id = smart_hill.id
  local app_hill = M.approach_commander(sq_hill, hill_men[1], smart_hill)
  assert(app_hill and app_hill.phase == "gather" and app_hill.lane ~= nil,
    "approach_commander on 26 deg hillside (dy=28.8m at 60m) must NOT treat hill as confined_here, got phase=" ..
    tostring(app_hill and app_hill.phase) .. " lane=" .. tostring(app_hill and app_hill.lane))

  local sq_cliff, cliff_men = F.squad("app_cliff", x + 80, 0, 2, 0)
  cliff_men[1].pos = F.vec(x + 80, 0); cliff_men[1].pos.y = 0
  cliff_men[2].pos = F.vec(x + 80, -25); cliff_men[2].pos.y = 0
  local smart_cliff = make_smart(x + 80, 35, "bandit", "rad_cliff_tgt")
  smart_cliff.position.y = 30.0 -- > 35*0.65=22.75 -> steep_vertical == true
  sq_cliff.assigned_target_id = smart_cliff.id
  local app_cliff = M.approach_commander(sq_cliff, cliff_men[1], smart_cliff)
  assert(app_cliff and app_cliff.phase == "advance" and app_cliff.lane == nil,
    "approach_commander on >33 deg cliff must treat as confined_here (advance, no lateral lane)")

  -- 8c. approach_slot -> column_vid (L8378): accepts 4m ahead hop on 30 deg slope (dy=2.32m > 2.2m, <= 4*0.65=2.6m),
  --     rejects stacked upper-storey ahead vertex (horiz=1m, dy=3.5m).
  F.heights(function(_, z) return math.max(0, z * 0.58) end) -- ~30.1 deg slope
  F.walls({{x + 159.4, -5, x + 159.4, 30, 10}, {x + 160.6, -5, x + 160.6, 30, 10}}) -- 1-cell corridor so confined -> column_vid runs
  local sq_col, col_men = F.squad("col_hill", x + 160, 4, 2, 0)
  col_men[1].pos = F.vec(x + 160, 4); col_men[1].pos.y = 4 * 0.58
  col_men[2].pos = F.vec(x + 160, 2); col_men[2].pos.y = 2 * 0.58
  col_men[1].movement_type = function() return (move and move.run) or 1 end
  local ahead_slope_vid = level.vertex_id(F.vec(x + 160, 8)) -- 4m ahead, dy=+2.32m (>2.2m, <=2.6m)
  col_men[1].location_on_path = function() return ahead_slope_vid end
  local smart_col = make_smart(x + 160, 50, "bandit", "rad_col_tgt")
  smart_col.position.y = 50 * 0.58
  sq_col.assigned_target_id = smart_col.id
  M.approach_commander(sq_col, col_men[1], smart_col)
  local slot_slope = M.approach_slot(sq_col, col_men[2], col_men[1])
  assert(slot_slope == ahead_slope_vid,
    "column_vid on 30 deg hill (dy=2.32m at 4m) must accept ahead vertex " .. tostring(ahead_slope_vid) .. ", got " .. tostring(slot_slope))

  local stacked_vid = 999991
  local orig_lvp = utils.level_vertex_position
  utils.level_vertex_position = function(v)
    if v == stacked_vid then
      local p = F.vec(x + 160, 5); p.y = col_men[1].pos.y + 3.5 -- horiz=1m, dy=+3.5m -> steep_vertical == true
      return p
    end
    return orig_lvp(v)
  end
  col_men[1].location_on_path = function() return stacked_vid end
  local ok_col, err_col = pcall(function()
    local slot_stack = M.approach_slot(sq_col, col_men[2], col_men[1])
    assert(slot_stack ~= stacked_vid, "column_vid must reject stacked upper-storey ahead vertex")
  end)
  utils.level_vertex_position = orig_lvp
  assert(ok_col, err_col)
end)

-- ============================================================================
-- 9, 10, 11. xr_reach_task: non-freezing direct-path march, stall diag reset, soldier_execute stability
-- ============================================================================
do
  local T = 400000
  local db_tbl = { storage = {} }
  local lpos = {}
  -- Curved uphill road (z=0..120, y=z*0.48) + long flat curved road (2000..2300, y=0)
  for z = 0, 120 do
    lpos[1000 + z] = make_vec(0, z * 0.48, z)
  end
  for z = 0, 260 do
    lpos[2000 + z] = make_vec(0, 0, z)
  end
  local direct_allow = false
  local sent_dests = {}
  local diag_logs9 = {}
  local tgt_smart = {
    smart = true, owning_faction = "bandit", id = 88,
    clsid = function() return 1 end,
    position = lpos[1060],
    get_location = function() return lpos[1060], 1060, 9 end,
  }
  local r_env = make_sandbox({
    time_global = function() return T end,
    printf = function(fmt, ...)
      local ok, s = pcall(string.format, fmt, ...)
      diag_logs9[#diag_logs9 + 1] = ok and s or tostring(fmt)
    end,
    move = { walk = 1, run = 2, stand = 0, standing = 3, crouch = 4, line = 1 },
    anim = { free = 1, danger = 2, panic = 3 },
    look = { path_dir = 1, direction = 2 },
    game_object = { game_path = 1, level_path = 2, alifeMovementTypeMask = 3, alifeMovementTypeRandom = 4 },
    clsid = { smart_terrain = 1, online_offline_group_s = 2 },
    db = db_tbl,
    IsStalker = function() return true end,
    IsWounded = function() return false end,
    IsSmart = function(o) return o and o.smart == true end,
    character_community = function() return "csky" end,
    get_object_squad = function(n) return n._sq end,
    game_relations = { is_factions_friends = function(a, b) return a == b end },
    xr_conditions = { surge_started = function() return false end },
    alife_object = function() return nil end,
    game_graph = function() return { valid_vertex_id = function() return true end, vertex = function() return { level_id = function() return 1 end } end } end,
    level = {
      valid_vertex = function() return true end,
      object_by_id = function(id) return db_tbl.storage[id] and db_tbl.storage[id].object or nil end,
      vertex_in_direction = function(vid, dir, dist)
        if vid >= 2000 then
          if not direct_allow then return vid end
          local z = vid - 2000
          return 2000 + math.max(0, math.min(260, math.floor(z + (dir.z or 1) * dist + 0.5)))
        end
        local z = vid - 1000
        return 1000 + math.max(0, math.min(120, math.floor(z + (dir.z or 1) * dist + 0.5)))
      end,
    },
    utils = {
      send_to_nearest_accessible_vertex = function(n, v)
        sent_dests[n:id()] = v
        n._dest = v
        return v
      end,
      level_vertex_position = function(v) return lpos[v] or make_vec(0, 0, 0) end,
      vector_cmp = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end,
    },
    simulation_objects = { get_sim_obj_registry = function() return { objects = { [88] = tgt_smart } } end },
    gw_squad_combat = {
      combat_active = function() return false end,
      recent_contact = function() return false end,
      approach_commander = function() return nil end,
      approach_slot = function() return nil end,
      nav_confined = function() return false end,
      nav_bottleneck = function() return false end,
      nav_direct = function() return direct_allow end,
    },
  })
  local chunk, err = loadfile("gamedata/scripts/xr_reach_task.script")
  assert(chunk, err)
  setfenv(chunk, r_env); chunk()

  local set_task_dest = assert(find_upvalue(r_env.action_reach_task_location.commander_execute, "set_task_destination"))

  local function mk_npc(id, lvid)
    local p = lpos[lvid]
    local n = {
      _id = id, _lv = lvid, _dest = lvid, _path_vid = nil,
      pos = make_vec(p.x, p.y, p.z), speed = r_env.move.run, mental = r_env.anim.free, body = r_env.move.standing,
    }
    function n:id() return self._id end
    function n:alive() return true end
    function n:position() return self.pos end
    function n:direction() return make_vec(0, 0, 1) end
    function n:level_vertex_id() return self._lv end
    function n:dest_level_vertex_id() return self._dest end
    function n:location_on_path(d)
      if self._path_vid then return self._path_vid end
      if self._lv >= 2000 then return math.min(2260, self._lv + math.floor(d)) end
      return math.min(1120, self._lv + math.floor(d))
    end
    function n:game_vertex_id() return 9 end
    function n:is_talking() return false end
    function n:accessible() return true end
    function n:is_builded_path_failed() return false end
    function n:is_body_turning() return false end
    function n:movement_type() return self.speed end
    function n:target_movement_type() return self.speed end
    function n:mental_state() return self.mental end
    function n:body_state() return self.body end
    function n:best_enemy() return nil end
    function n:set_movement_type(v) self.speed = v end
    function n:set_mental_state(v) self.mental = v end
    function n:set_body_state(v) self.body = v end
    function n:set_desired_position() end
    function n:set_desired_direction() end
    function n:set_path_type() end
    function n:set_dest_game_vertex_id() end
    function n:set_sight() end
    db_tbl.storage[id] = { object = n }
    return n
  end

  -- 9. Commander never freezes on stationary ticks; moving >=1.5m resets stall diag timer; soldiers follow normally
  local cmd_d = mk_npc(901, 1000)
  local sol_d = mk_npc(902, 1000)
  local sq_d = { id = 1901, player_id = "csky", assigned_target_id = 88 }
  function sq_d:commander_id() return cmd_d:id() end
  function sq_d:squad_members()
    local list = { {id = cmd_d:id()}, {id = sol_d:id()} }
    local i = 0
    return function() i = i + 1; return list[i] end
  end
  cmd_d._sq, sol_d._sq = sq_d, sq_d
  local act_cd = setmetatable({ object = cmd_d, st = {} }, { __index = r_env.action_reach_task_location })
  local act_sd = setmetatable({ object = sol_d, st = {} }, { __index = r_env.action_reach_task_location })
  diag_logs9 = {}
  act_cd:commander_execute(sq_d)
  T = T + 8000
  act_cd:commander_execute(sq_d)
  assert(cmd_d.speed == r_env.move.run and #diag_logs9 == 0, "8s stationary must stay running with no diag")
  cmd_d.pos = make_vec(0, 2 * 0.48, 2) -- moved 2m (>=1.5m) -> resets 12s timer
  T = T + 5000 -- 13s from start, only 5s since move
  act_cd:commander_execute(sq_d)
  assert(cmd_d.speed == r_env.move.run and #diag_logs9 == 0, "moving >=1.5m must reset 12s stall diagnostic timer")
  T = T + 12500 -- 12.5s stationary at new pos -> emits 1 diag, still running
  act_cd:commander_execute(sq_d)
  assert(cmd_d.speed == r_env.move.run and #diag_logs9 == 1, "12.5s stationary after reset emits 1 diag without stopping")
  act_sd:soldier_execute(sq_d)
  assert(sol_d.speed == r_env.move.run, "soldier must follow moving commander without false stall stop")
  passed = passed + 1
  print("PASS R8_9_nonfreezing_march_and_stall_diag_reset")

  -- 10. Direct goal pass-through eliminates 18m <-> goal_lvid ping-pong on curved outdoor roads
  direct_allow = false
  -- 10a. Curved uphill road (Radar climb, dy = +28.8m, nav_direct=false): sends goal directly every tick
  local climb_npc = mk_npc(910, 1000)
  for step = 0, 3 do
    T = T + 500
    climb_npc._lv = 1000 + step * 10
    climb_npc.pos = make_vec(lpos[climb_npc._lv].x, lpos[climb_npc._lv].y, lpos[climb_npc._lv].z)
    local out = set_task_dest(climb_npc, tgt_smart, "10a")
    climb_npc._dest = out
    assert(out == 1060, "curved uphill road must pass goal 1060 directly without 18m ping-pong, got " .. tostring(out))
  end
  -- 10b. Long flat curved road (>180m, nav_direct=false): sends goal directly
  local long_npc = mk_npc(911, 2000)
  local long_tgt = { get_location = function() return lpos[2240], 2240, 9 end }
  for _ = 1, 4 do
    T = T + 500
    local out = set_task_dest(long_npc, long_tgt, "10b")
    long_npc._dest = out
    assert(out == 2240, "long flat curved road (>180m) must pass goal 2240 directly, got " .. tostring(out))
  end
  -- 10c. Medium flat curved road (120m): passes goal 2120 directly without 18m hop thrash
  local flat_npc = mk_npc(912, 2000)
  local flat_tgt = { get_location = function() return lpos[2120], 2120, 9 end }
  direct_allow = true
  for _ = 1, 4 do
    T = T + 500
    local out = set_task_dest(flat_npc, flat_tgt, "10c")
    assert(out == 2120, "flat road must pass goal 2120 directly to engine A*, got " .. tostring(out))
  end
  passed = passed + 1
  print("PASS R8_10_direct_goal_no_curved_road_pingpong")

  -- 11. soldier_execute: running march_slot_vid 6.5m tolerance + walk<->run catchup hysteresis
  direct_allow = true
  local cmd_s = mk_npc(920, 2016)
  local sol_s = mk_npc(921, 2010)
  local sq_s = { id = 1920, player_id = "csky", assigned_target_id = 88 }
  function sq_s:commander_id() return cmd_s:id() end
  function sq_s:squad_members()
    local list = { {id = cmd_s:id()}, {id = sol_s:id()} }
    local i = 0
    return function() i = i + 1; return list[i] end
  end
  cmd_s._sq, sol_s._sq = sq_s, sq_s
  local act_s = setmetatable({ object = sol_s, st = {} }, { __index = r_env.action_reach_task_location })

  -- 11a. Running commander: march_slot_vid holds across 5.5m shift (<=6.5m), updates past 6.5m
  cmd_s.speed = r_env.move.run
  sol_s.speed = r_env.move.run
  cmd_s._path_vid = 2024 -- slot around 2024
  act_s:soldier_execute(sq_s)
  local first_slot = sent_dests[921]
  assert(first_slot and act_s.st.march_slot_vid == first_slot, "initial running march_slot_vid must latch")
  cmd_s._path_vid = 2029 -- +5.0m shift (>4.5m old cap, <=6.5m new running cap)
  T = T + 250
  act_s:soldier_execute(sq_s)
  assert(sent_dests[921] == first_slot,
    "running march_slot_vid must hold across 5.0m shift (<=6.5m), got " .. tostring(sent_dests[921]) .. " vs " .. tostring(first_slot))
  cmd_s._path_vid = 2032 -- +8.0m shift (>6.5m)
  T = T + 250
  act_s:soldier_execute(sq_s)
  assert(sent_dests[921] ~= first_slot, "running march_slot_vid must advance once shift exceeds 6.5m")

  -- 11b. Walking commander: soldier in formation (cmd_dist=3m, projected slot 8m ahead) stays move.walk,
  --      falls behind to 8m -> move.run, holds move.run at 5m (hysteresis), drops to move.walk at 3.5m.
  act_s.st = {}
  cmd_s.speed = r_env.move.walk
  cmd_s._lv = 2020; cmd_s.pos = make_vec(0, 0, 20)
  cmd_s._path_vid = 2028 -- projected slot 8m ahead of commander -> 11m ahead of soldier at z=17!
  sol_s._lv = 2017; sol_s.pos = make_vec(0, 0, 17); sol_s.speed = r_env.move.walk -- cmd_dist = 3m
  T = T + 250
  act_s:soldier_execute(sq_s)
  assert(sol_s.speed == r_env.move.walk and not act_s.st._catchup_run,
    "soldier 3m behind walking commander must stay move.walk even when projected slot is >5m ahead")

  -- Fall behind to cmd_dist = 8.0m (> 6.5m enter) -> move.run
  sol_s._lv = 2012; sol_s.pos = make_vec(0, 0, 12)
  T = T + 250
  act_s:soldier_execute(sq_s)
  assert(sol_s.speed == r_env.move.run and act_s.st._catchup_run == true,
    "soldier 8m behind walking commander (>6.5m) must enter move.run catchup")

  -- Close to cmd_dist = 5.0m (inside [4.0, 6.5] band) -> holds move.run without oscillating
  sol_s._lv = 2015; sol_s.pos = make_vec(0, 0, 15)
  T = T + 250
  act_s:soldier_execute(sq_s)
  assert(sol_s.speed == r_env.move.run and act_s.st._catchup_run == true,
    "soldier at 5m inside [4.0, 6.5] hysteresis band must hold move.run")

  -- Close to cmd_dist = 3.5m (<= 4.0m exit) -> drops cleanly back to move.walk
  sol_s._lv = 2016; sol_s.pos = make_vec(0, 0, 16.5)
  T = T + 250
  act_s:soldier_execute(sq_s)
  assert(sol_s.speed == r_env.move.walk and not act_s.st._catchup_run,
    "soldier at 3.5m (<=4.0m) must exit catchup back to move.walk")
  passed = passed + 1
  print("PASS R8_11_soldier_execute_slot_stability_and_run_hysteresis")
end

print("ALL R8 RADAR CLIMB SLOPE TESTS PASSED (" .. passed .. " cases)")

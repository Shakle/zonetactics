-- Round 28 regression tests: Online Reinforcement Navigation / Base Departure
-- & End-to-End 3-Script Offline Wake / Scanner / Disengage / Garrison Sweep
--
-- Cases:
--   1. R28_1_spiral_flow_dyd_stall_stand_skip_and_10s_cd
--   2. R28_2_yield_priority_marching_vs_garrison_and_2fail_15s_antispam
--   3. R28_3_origin_depart_75s_any_inside_auto_spawn_and_covered_incoming_fire
--   4. R28_4_xr_reach_task_yield_steer_column_catchup_lag_rush_and_diag
--   5. R28_5_xr_animpoint_yield_and_service_talk_sleep_guards
--   6. R28_6_e2e_offline_create_wake_scanner_combat_register
--   7. R28_7_e2e_scoped_disengage_packed_garrison_sweep_and_far_online
--   8. R28_8_configs_and_static_invariants
--
-- Usage:
--   SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/test_r28_reinforcement_and_offline.lua < /dev/null
--   (also runnable without SIM_SMART_COVER=1)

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

local FIGHT = assert(find_upvalue(M.on_game_start, "FIGHT"), "FIGHT upvalue missing")
local groups_tbl = assert(find_upvalue(M.cancel_sector_watch, "groups"), "groups upvalue missing")
local record_incoming_fire_fn = assert(find_upvalue(M.on_game_start, "record_incoming_fire"), "record_incoming_fire missing")

local function make_smart(x, z, faction, is_base, name)
  local id = F.fresh_id()
  F.smarts[id] = {
    id = id, is_smart = true, owning_faction = faction or "csky",
    position = F.vec(x, z), m_game_vertex_id = 1,
    m_level_vertex_id = level.vertex_id(F.vec(x, z)),
    props = is_base and { base = 1 } or { territory = 1 },
    name = function() return name or ("r28_smart_" .. id) end,
  }
  F.board.smarts[id] = { squads = {} }
  return id, F.smarts[id]
end

local passed = 0
local serial = 290000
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

-- Simple vector class for isolated script environments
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

local function load_into(path, env)
  local chunk, err = loadfile(path)
  assert(chunk, "loadfile failed for " .. path .. ": " .. tostring(err))
  setfenv(chunk, env)
  chunk()
  return env
end

-- ============================================================================
-- 1. gw_squad_combat: spiral store.flow (dy_d, move.stand, stall, skip_down_def, 10s yield_cd)
-- ============================================================================
case("R28_1_spiral_flow_dyd_stall_stand_skip_and_10s_cd", function(x)
  local store = FIGHT.nav.ladders
  store.flow = {}
  store.flow_track = {}
  store.wait_since = {}
  store.wait_seen = {}
  store.yield_cd = {}

  -- Construct a synthetic spiral ladder key in store so we test both write and read paths directly
  local sx = x + 400
  F.heights(function(_, pz)
    if pz <= 0 then return 4.0 end
    if pz >= 6 then return 0.0 end
    return 4.0 * (1.0 - pz / 6.0)
  end)

  local head_vid = level.vertex_id(F.vec(sx, 0))
  local mid_hi_vid = level.vertex_id(F.vec(sx, 1))  -- y ~ 3.33
  local mid_lo_vid = level.vertex_id(F.vec(sx, 2))  -- y ~ 2.67 (still > mid_y=2.0!)
  local foot_vid = level.vertex_id(F.vec(sx, 6))    -- y = 0.0
  local lad_key = mid_hi_vid
  store.cells[mid_hi_vid] = lad_key
  store.heads[lad_key] = head_vid
  store.feet[lad_key] = foot_vid
  store.kind[lad_key] = "spiral"

  local STAND_MV = (move and move.stand) or 2
  local WALK_MV = (move and move.walk) or 0
  local sq_a, men_a = F.squad("sp_a", sx, 1, 1, 0, nil)
  sq_a.current_action = 0
  local npc_a = men_a[1]
  npc_a.pos = F.vec(sx, 1); npc_a.pos.y = 3.33
  npc_a.movement_type = function() return WALK_MV end

  -- (a) dy_d direction: pos.y = 3.33, dest.y = 2.67 (> mid_y = 2.0, yet dy_d = -0.66 < -0.4 -> dir MUST be -1!)
  local tg = F.time()
  FIGHT.nav.ladder_pass(npc_a, mid_lo_vid, tg, nil)
  assert(store.flow[lad_key] ~= nil, "moving spiral NPC with |dy_d|>=0.4 must stamp store.flow")
  assert(store.flow[lad_key].dir == -1,
    "spiral flow dir must use dy_d (dest.y - pos.y < 0 -> -1), not dest_y >= mid_y; got " .. tostring(store.flow[lad_key].dir))

  -- (b) |dy_d| < 0.4 clears own flow and does not re-stamp
  FIGHT.nav.ladder_pass(npc_a, mid_hi_vid, tg + 200, nil)
  assert(store.flow[lad_key] == nil, "|dy_d| < 0.4 must clear own spiral store.flow")

  -- Re-stamp going down, then switch to move.stand -> must immediately clear own flow
  FIGHT.nav.ladder_pass(npc_a, foot_vid, tg + 400, nil)
  assert(store.flow[lad_key] ~= nil and store.flow[lad_key].dir == -1, "re-stamp flow moving down")
  npc_a.movement_type = function() return STAND_MV end
  FIGHT.nav.ladder_pass(npc_a, foot_vid, tg + 600, nil)
  assert(store.flow[lad_key] == nil, "move.stand must immediately expire own spiral store.flow")

  -- (c) Stall expiry (>= 2500ms within < 0.25m) on write path and read path
  npc_a.movement_type = function() return WALK_MV end
  FIGHT.nav.ladder_pass(npc_a, foot_vid, tg + 1000, nil)
  assert(store.flow[lad_key] ~= nil, "walking NPC stamps flow")
  -- Same position 2600ms later -> stalled on write path
  FIGHT.nav.ladder_pass(npc_a, foot_vid, tg + 3600, nil)
  assert(store.flow[lad_key] == nil, "stalled flow holder (>=2500ms without 0.25m move) must expire on write path")
  -- Still stationary -> cannot re-stamp
  FIGHT.nav.ladder_pass(npc_a, foot_vid, tg + 3800, nil)
  assert(store.flow[lad_key] == nil, "stalled flow holder must NOT immediately re-stamp while stationary")

  -- Move >= 0.3m so npc_a becomes active again, stamp flow, then let oncoming npc_b inspect after stall/stand/dead
  local sx2 = x + 600
  F.heights(function(_, pz) return pz <= 2 and 4.0 or 0.0 end)
  local top_vid2 = level.vertex_id(F.vec(sx2, 0))
  local bot_vid2 = level.vertex_id(F.vec(sx2, 4))

  local sq_mar, men_mar = F.squad("mar_up", sx2, 4, 1, 0, nil)
  sq_mar.current_action = 0
  local npc_mar = men_mar[1]
  npc_mar.pos = F.vec(sx2, 4); npc_mar.pos.y = 0.0

  local sq_holder, men_holder = F.squad("mar_hold", sx2 + 5, -10, 1, 0, nil)
  sq_holder.current_action = 0
  local holder = men_holder[1]
  holder.pos = F.vec(sx2 + 5, -10); holder.pos.y = 4.0
  holder.movement_type = function() return STAND_MV end

  local t_read = tg + 5000
  store.flow[8801] = {
    id = holder:id(), dir = -1, until_at = t_read + 5000,
    pos = vector():set(holder.pos), moved_at = t_read,
    foot = vector():set(sx2 + 2, 0.0, 4), head = vector():set(sx2 + 2, 4.0, 0),
  }
  local y_stand = FIGHT.nav.ladder_pass(npc_mar, top_vid2, t_read + 100, nil)
  assert(y_stand == nil and store.flow[8801] == nil, "read path must expire move.stand flow holder and NOT yield")

  -- Stalled flow holder on read path (>= 2500ms)
  holder.movement_type = function() return WALK_MV end
  store.flow[8802] = {
    id = holder:id(), dir = -1, until_at = t_read + 10000,
    pos = vector():set(holder.pos), moved_at = t_read,
    foot = vector():set(sx2 + 2, 0.0, 4), head = vector():set(sx2 + 2, 4.0, 0),
  }
  local y_stalled = FIGHT.nav.ladder_pass(npc_mar, top_vid2, t_read + 2600, nil)
  assert(y_stalled == nil and store.flow[8802] == nil, "read path must expire stalled (>=2500ms) flow holder")

  -- Dead flow holder on read path must expire immediately
  holder.dead = true
  store.flow[88025] = {
    id = holder:id(), dir = -1, until_at = t_read + 10000,
    pos = vector():set(holder.pos), moved_at = t_read + 2600,
    foot = vector():set(sx2 + 2, 0.0, 4), head = vector():set(sx2 + 2, 4.0, 0),
  }
  local y_dead = FIGHT.nav.ladder_pass(npc_mar, top_vid2, t_read + 2700, nil)
  assert(y_dead == nil and store.flow[88025] == nil, "read path must expire dead flow holder")
  holder.dead = nil

  -- (d) skip_down_def for ANY current_action == 0 marching squad (NO player_order) for BOTH climb > 0 AND climb < 0
  local orig_id = make_smart(sx2, 10, "csky", true, "r28_base_def")
  local def_sq, def_men = F.squad("gar_def", sx2 + 2, 10, 1, 1, orig_id)
  def_sq.current_action = 1
  def_sq.smart_id = orig_id
  local def_npc = def_men[1]
  def_npc.movement_type = function() return WALK_MV end

  local t_skip = t_read + 4000
  -- Uphill marching (climb > 0) vs oncoming garrison defender descending (dir = -1)
  store.flow[8803] = {
    id = def_npc:id(), dir = -1, until_at = t_skip + 5000,
    pos = vector():set(def_npc.pos), moved_at = t_skip,
    foot = vector():set(sx2 + 2, 0.0, 4), head = vector():set(sx2 + 2, 4.0, 0),
  }
  assert(FIGHT.nav.ladder_pass(npc_mar, top_vid2, t_skip, nil) == nil,
    "uphill marching squad (current_action==0, no player_order) must NOT yield spiral stair to oncoming garrison defender")

  -- Downhill marching (climb < 0) vs oncoming garrison defender ascending (dir = +1)
  npc_mar.pos = F.vec(sx2, 0); npc_mar.pos.y = 4.0
  store.flow[8804] = {
    id = def_npc:id(), dir = 1, until_at = t_skip + 5000,
    pos = vector():set(def_npc.pos), moved_at = t_skip,
    foot = vector():set(sx2 + 2, 0.0, 4), head = vector():set(sx2 + 2, 4.0, 0),
  }
  assert(FIGHT.nav.ladder_pass(npc_mar, bot_vid2, t_skip, nil) == nil,
    "downhill marching squad (current_action==0, no player_order) must NOT yield spiral stair to oncoming garrison defender")

  -- (e) Unordered current_action == 0 marching squad vs another active marching squad:
  --     yields initially, caps at <= 2000ms, and arms 10000ms store.yield_cd[id]
  store.flow = {}
  store.wait_since = {}
  store.wait_seen = {}
  store.yield_cd = {}
  local t_cd = t_skip + 2000
  store.flow[8805] = {
    id = holder:id(), dir = 1, until_at = t_cd + 15000,
    pos = vector():set(holder.pos), moved_at = t_cd,
    foot = vector():set(sx2 + 2, 0.0, 4), head = vector():set(sx2 + 2, 4.0, 0),
  }
  local y_init = FIGHT.nav.ladder_pass(npc_mar, bot_vid2, t_cd, nil)
  assert(y_init ~= nil, "marching squad yields initially to another moving marching squad")
  -- Advance holder slightly so it is not marked stalled at t_cd + 2100
  holder.pos = F.vec(sx2 + 2.4, 0); holder.pos.y = 4.0
  local y_to = FIGHT.nav.ladder_pass(npc_mar, bot_vid2, t_cd + 2100, nil)
  assert(y_to == nil, "marching squad spiral wait must cap at <= 2000ms")
  assert(store.yield_cd[npc_mar:id()] == t_cd + 2100 + 10000,
    "marching squad timeout must arm 10000ms store.yield_cd[id]; got " .. tostring(store.yield_cd[npc_mar:id()]))
  -- Must stay immune to re-yielding at +8000ms (inside 10s window, past old 4s window)
  holder.pos = F.vec(sx2 + 2.8, 0); holder.pos.y = 4.0
  assert(FIGHT.nav.ladder_pass(npc_mar, bot_vid2, t_cd + 2100 + 8000, nil) == nil,
    "10s store.yield_cd must block re-yielding at +8s")
end)

-- ============================================================================
-- 2. gw_squad_combat: marching-vs-garrison yield priority & 2-fail 15s anti-spam
-- ============================================================================
case("R28_2_yield_priority_marching_vs_garrison_and_2fail_15s_antispam", function(x)
  -- Create a narrow 1-cell hallway with a side pocket at z=2 so yield target exists
  F.walls({
    { x - 1, -1, x - 1, 1.2, 3.0 },
    { x + 1, -1, x + 1, 1.2, 3.0 },
  })
  local base_id = make_smart(x, 0, "csky", true, "r28_gar_base")
  local tgt_id = make_smart(x, 120, "csky", false, "r28_tgt")

  local WALK_MV = (move and move.walk) or 0
  -- Spawn garrison defender FIRST (lower NPC ID) and marching reinforcement SECOND (higher NPC ID)
  local gar_sq, gar_men = F.squad("gar_low", x, 0, 1, 1, base_id)
  gar_sq.current_action = 1
  gar_sq.smart_id = base_id
  local gar = gar_men[1]
  gar.pos = F.vec(x, 0)
  gar.dir = vector():set(0, 0, 1)
  gar.movement_type = function() return WALK_MV end

  local mar_sq, mar_men = F.squad("mar_hi", x, 1.5, 1, 0, nil)
  mar_sq.current_action = 0
  mar_sq.assigned_target_id = tgt_id
  local mar = mar_men[1]
  mar.pos = F.vec(x, 1.5)
  mar.dir = vector():set(0, 0, -1)
  mar.movement_type = function() return WALK_MV end

  assert(mar:id() > gar:id(), "precondition: marching NPC has higher ID than garrison NPC")
  local tg = F.time()
  local north_vid = level.vertex_id(F.vec(x, 6))
  local south_vid = level.vertex_id(F.vec(x, -6))

  -- (a) Garrison defender (lower ID) must NEVER force marching reinforcement (higher ID) to yield
  local gar_asked = FIGHT.nav.request_yield(gar, north_vid, tg)
  assert(gar_asked == false and FIGHT.nav.yield_requests[mar:id()] == nil,
    "off-ladder garrison defender must NOT force marching reinforcement to yield even when oid > nid")

  -- (b) Marching reinforcement (higher ID) MUST push garrison defender (lower ID) aside
  local mar_asked = FIGHT.nav.request_yield(mar, south_vid, tg)
  assert(mar_asked == true and FIGHT.nav.yield_requests[gar:id()] ~= nil,
    "marching reinforcement must push garrison defender aside regardless of ID (oid < nid)")
  assert(FIGHT.nav.yield_requests[gar:id()].from_vid == gar:level_vertex_id(),
    "yield request must record from_vid for fail tracking")

  -- (c) 2-fail 15s anti-spam: garrison stays stuck on same vertex across 2 expired yields
  local req1 = FIGHT.nav.yield_requests[gar:id()]
  local exp1 = req1.until_at + 50
  -- First expiry via check_yield while still on from_vid
  assert(FIGHT.nav.check_yield(gar, exp1) == nil, "expired yield returns nil")
  assert(FIGHT.nav.yield_fail[gar:id()] and FIGHT.nav.yield_fail[gar:id()].count == 1,
    "first unmoved expiry must record yield_fail count=1")

  -- Wait for yield_again to pass -> after only 1 fail, can_yield_npc is still true
  local t2 = (FIGHT.nav.yield_again[gar:id()] or exp1) + 100
  assert(FIGHT.nav.can_yield_npc(gar, t2) == true, "1 failed yield must not yet trigger 2-fail anti-spam")
  assert(FIGHT.nav.request_yield(mar, south_vid, t2) == true, "2nd yield request allowed after 1 fail")

  -- Second expiry via can_yield_npc while still on same from_vid -> count reaches 2, blocked for 15000ms
  local req2 = assert(FIGHT.nav.yield_requests[gar:id()])
  local exp2 = math.max(req2.until_at, FIGHT.nav.yield_again[gar:id()] or 0) + 100
  assert(FIGHT.nav.can_yield_npc(gar, exp2) == false,
    "after 2 consecutive failed yields from same vertex, can_yield_npc must return false (15s anti-spam)")
  assert(FIGHT.nav.yield_fail[gar:id()] and FIGHT.nav.yield_fail[gar:id()].count == 2,
    "yield_fail count must be 2")
  assert(FIGHT.nav.can_yield_npc(gar, exp2 + 10000) == false,
    "must remain blocked at +10s (< 15s anti-spam)")

  -- Clears early if NPC actually moves to a different vertex
  local old_pos = vector():set(gar.pos)
  gar.pos = F.vec(x, 3)
  assert(FIGHT.nav.can_yield_npc(gar, exp2 + 10500) == true,
    "yield_fail anti-spam must clear immediately when NPC changes vertex")
  assert(FIGHT.nav.yield_fail[gar:id()] == nil, "yield_fail entry cleared on vertex change")

  -- Re-verify expiry purely by time (>= 15000ms) while staying on same vertex
  gar.pos = old_pos
  FIGHT.nav.yield_fail[gar:id()] = { vid = gar:level_vertex_id(), count = 2, until_at = exp2 + 15000 }
  assert(FIGHT.nav.can_yield_npc(gar, exp2 + 14900) == false, "still blocked just before 15s")
  assert(FIGHT.nav.can_yield_npc(gar, exp2 + 15000) == true, "unblocked once 15s expires")
end)

-- ============================================================================
-- 3. gw_squad_combat: origin_depart_active 75s, npc==nil any_inside,
--    ensure_origin_depart auto-spawn, and covered-base record_incoming_fire
-- ============================================================================
case("R28_3_origin_depart_75s_any_inside_auto_spawn_and_covered_incoming_fire", function(x)
  local orig_id = make_smart(x, 0, "csky", true, "r28_orig_base")
  local tgt_id = make_smart(x, 140, "bandit", false, "r28_far_tgt")

  -- Garrison defender keeping origin base covered
  local def_sq, def_men = F.squad("orig_def", x, -4, 2, 1, orig_id)
  def_sq.online = true
  def_sq.current_action = 1
  def_sq.smart_id = orig_id
  F.board.smarts[orig_id].squads[def_sq.id] = true

  -- (a) 75s window & npc == nil any_inside after commander exits exit_r
  local ord_sq, ord_men = F.squad("ord_dep", x, 4, 2, 0, orig_id)
  local tg = F.time()
  ord_sq.current_action = 0
  ord_sq.assigned_target_id, ord_sq.current_target_id = tgt_id, tgt_id
  ord_sq.gw_order_target, ord_sq.gw_order_at = tgt_id, tg
  M.cancel_sector_watch(ord_sq, orig_id)

  local g_ord = assert(groups_tbl[ord_sq.id])
  assert(g_ord.depart_origin_id == orig_id and g_ord.depart_until == tg + 75000,
    "depart_until must be tg + 75000; got " .. tostring(g_ord.depart_until and (g_ord.depart_until - tg)))

  -- Move commander past exit_r (65m north), leave member 2 inside origin (10m north)
  local t50 = tg + 50000 -- past old 35s, inside new 75s
  ord_men[1].pos = F.vec(x, 70)
  ord_sq.position = F.vec(x, 70)
  ord_men[2].pos = F.vec(x, 10)
  assert(FIGHT.origin_depart_active(ord_men[1], ord_sq, g_ord, t50) == false,
    "exited commander per-NPC check must return false")
  assert(FIGHT.origin_depart_active(ord_men[2], ord_sq, g_ord, t50) == true,
    "trailing member inside exit_r must still have origin_depart_active == true at +50s")
  assert(FIGHT.origin_depart_active(nil, ord_sq, g_ord, t50) == true,
    "squad-level origin_depart_active(nil, ...) must return true while any_inside even after commander exits")
  assert(g_ord.depart_until ~= nil, "depart_until must NOT be cleared while a member is still inside")

  -- Now move member 2 past exit_r -> clears depart_until early
  ord_men[2].pos = F.vec(x, 70)
  assert(FIGHT.origin_depart_active(nil, ord_sq, g_ord, t50 + 1000) == false,
    "once all members exit, origin_depart_active(nil, ...) returns false")
  assert(g_ord.depart_until == nil, "depart_until clears early once all members exit")

  -- (b) Automatic base-spawned reinforcement (NO player_order, squad.smart_id already overwritten to tgt_id)
  local auto_sq, auto_men = F.squad("auto_reinf", x + 3, 6, 2, 0, nil)
  auto_sq.current_action = 0
  auto_sq.smart_id = tgt_id -- simulates on_reach_target overwriting smart_id before first combat tick
  auto_sq.assigned_target_id = tgt_id
  auto_sq.current_target_id = tgt_id
  auto_sq.gw_order_target = nil
  auto_sq.position = F.vec(x + 3, 6)

  assert(M.origin_departing(auto_sq) == true,
    "origin_departing must auto-arm departure via ensure_origin_depart + SIMBOARD.smarts fallback")
  local g_auto = assert(groups_tbl[auto_sq.id])
  assert(g_auto.depart_origin_id == orig_id and g_auto.depart_auto == true and g_auto.depart_until == tg + 75000,
    "ensure_origin_depart must set depart_origin_id, depart_auto=true, and 75s depart_until")
  assert(FIGHT.depart_auto_chk[auto_sq.id] == tgt_id,
    "depart_auto_chk must cache assigned_target_id to bound rescans")

  local _, flankers = F.enemies(x + 55, 10, 1)
  local flanker = flankers[1]
  flanker.pos = F.vec(x + 55, 10)
  auto_men[1].can_see = false
  assert(M.task_ignores(auto_men[1], flanker) == true,
    "auto-spawned departing reinforcement inside covered base must ignore 55m flanker")

  -- (c) Covered-base record_incoming_fire vs open-field
  -- Covered base: redeploy_until stays intact for 1-2 non-hit shots at 35m (>20m, <=45m) even after 1500ms grace
  g_auto.redeploy_until = tg + 45000
  g_auto.redeploy_at = tg - 3000 -- > 1500ms old
  g_auto.redeploy_from_combat = true
  g_auto.redeploy_hits = 0
  local _, mid_foes = F.enemies(x + 38, 6, 1) -- 35m away (>20m, <=45m so close_or_seen==true)
  local shooter_mid = mid_foes[1]
  record_incoming_fire_fn(auto_men[1], shooter_mid, tg, auto_sq, nil, false, false)
  assert(g_auto.redeploy_until ~= nil and g_auto.redeploy_hits == 0.5,
    "covered base: 1st 35m non-hit shot must NOT cancel redeploy_until")
  record_incoming_fire_fn(auto_men[1], shooter_mid, tg + 200, auto_sq, nil, false, false)
  assert(g_auto.redeploy_until ~= nil and g_auto.redeploy_hits == 1.0,
    "covered base: 2nd 35m non-hit shot (hits=1.0 < 1.5) must NOT cancel redeploy_until")
  record_incoming_fire_fn(auto_men[1], shooter_mid, tg + 400, auto_sq, nil, false, false)
  assert(g_auto.redeploy_until == nil,
    "covered base: 3rd 35m non-hit shot (hits=1.5 >= 1.5) MUST cancel redeploy_until")

  -- Covered base: close ambush (<= 20m) cancels immediately on non-hit
  g_auto.redeploy_until = tg + 45000
  g_auto.redeploy_hits = 0
  local _, close_foes = F.enemies(x + 15, 6, 1) -- ~12m <= 20m
  record_incoming_fire_fn(auto_men[1], close_foes[1], tg + 500, auto_sq, nil, false, false)
  assert(g_auto.redeploy_until == nil, "covered base: close ambush (<=20m) must cancel redeploy_until immediately")

  -- Covered base: confirmed hit cancels immediately even from >20m
  g_auto.redeploy_until = tg + 45000
  g_auto.redeploy_hits = 0
  record_incoming_fire_fn(auto_men[1], shooter_mid, tg + 600, auto_sq, nil, false, true)
  assert(g_auto.redeploy_until == nil, "covered base: confirmed_hit must cancel redeploy_until immediately")

  -- Open field (depart_origin_id == nil): single non-hit shot at 35m after 1500ms grace STILL cancels redeploy_until
  local open_sq, open_men = F.squad("open_dep", x, 80, 1, 0, nil)
  open_sq.current_action = 0
  open_sq.assigned_target_id = tgt_id
  local g_open = groups_tbl[open_sq.id] or {}
  groups_tbl[open_sq.id] = g_open
  g_open.depart_origin_id = nil
  g_open.depart_until = nil
  g_open.redeploy_until = tg + 45000
  g_open.redeploy_at = tg - 3000
  g_open.redeploy_from_combat = true
  g_open.redeploy_hits = 0
  local _, open_foes = F.enemies(x + 35, 80, 1)
  record_incoming_fire_fn(open_men[1], open_foes[1], tg + 700, open_sq, nil, false, false)
  assert(g_open.redeploy_until == nil,
    "open field (depart_origin_id==nil) must still cancel redeploy_until on 35m non-hit after grace")
end)

-- ============================================================================
-- 4. xr_reach_task: yield/anti-deadlock, open nav_crowd_steer, column_follow_vertex,
--    60m catchup, march_lag confined skip, non-hostile rush_to_target, 20s [reach_diag]
-- ============================================================================
case("R28_4_xr_reach_task_yield_steer_column_catchup_lag_rush_and_diag", function()
  local now = 100000
  local diag_logs = {}
  local yield_req_calls = {}
  local yield_vid_by_id = {}
  local steer_vid_by_dest = {}
  local cell_width_val = 4
  local on_ladder_by_id = {}
  local origin_dep_active = false
  local surge_on = false
  local fighting_by_id = {}
  local vpos_map = {}

  local function reg_v(vid, x, y, z)
    vpos_map[vid] = make_vec(x, y, z)
    return vid
  end
  reg_v(100, 0, 0, 0)
  reg_v(101, 5, 0, 0)
  reg_v(102, 10, 0, 0)
  reg_v(200, 100, 0, 0)
  reg_v(250, 98, 0, 2) -- steered vertex
  reg_v(300, 60, 0, 0)
  reg_v(301, 2, 0, 0)
  reg_v(302, 3, 0, 0)
  reg_v(303, 5, 4, 0)  -- higher floor
  reg_v(304, 15, 0, 0)
  reg_v(400, 1, 0, 3)  -- yield step-aside vertex
  reg_v(500, 40, 0, 0)

  local objects = {}
  local db_storage = {}
  local confined_vids = {}

  local env
  env = {
    _VERSION = _VERSION,
    assert = assert, error = error, ipairs = ipairs, pairs = pairs, next = next,
    tonumber = tonumber, tostring = tostring, type = type, pcall = pcall,
    setmetatable = setmetatable, getmetatable = getmetatable,
    math = math, string = string, table = table, debug = debug,
    super = function() end,
    MAX_U32_TYPE_SIZE = 4294967295, MAX_COUNT_ID_SIZE = 65535,
    time_global = function() return now end,
    printf = function(fmt, ...)
      diag_logs[#diag_logs + 1] = string.format(fmt, ...)
    end,
    vector = function() return make_vec(0, 0, 0) end,
    vector_cross = function() return make_vec(0, 1, 0) end,
    vector_rotate_y = function(v) return make_vec(v.x, v.y, v.z) end,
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
    xr_conditions = { surge_started = function() return surge_on end },
    db = { storage = db_storage },
    alife = function() return { object = function(_, id) return objects[id] end } end,
    alife_object = function(id) return objects[id] end,
    game_graph = function()
      return {
        valid_vertex_id = function(_, gv) return gv ~= nil and gv >= 1 end,
        vertex = function() return { level_id = function() return 1 end } end,
      }
    end,
    level = {
      name = function() return "zaton" end,
      valid_vertex = function(vid) return vpos_map[vid] ~= nil end,
      vertex_in_direction = function(vid, dir, dist)
        if confined_vids[vid] then return 4294967295 end
        return 101 -- open space: neighbor exists -> not confined
      end,
      vertex_position = function(vid) return vpos_map[vid] or make_vec(0, 0, 0) end,
      object_by_id = function(id) return db_storage[id] and db_storage[id].object or nil end,
    },
    simulation_objects = { get_sim_obj_registry = function() return { objects = objects } end },
    utils = {
      vector_cmp = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end,
      level_vertex_position = function(vid) return vpos_map[vid] or make_vec(0, 0, 0) end,
      send_to_nearest_accessible_vertex = function(npc, vid)
        npc._sent_vid = vid
        return vid
      end,
    },
    gw_squad_combat = {
      on_ladder_now = function(npc) return on_ladder_by_id[npc:id()] end,
      nav_confined = function(_, vid) return confined_vids[vid] == true end,
      nav_cell_width = function() return cell_width_val end,
      nav_check_yield = function(npc) return yield_vid_by_id[npc:id()] end,
      nav_request_yield = function(npc, dest, tg)
        yield_req_calls[#yield_req_calls + 1] = { id = npc:id(), dest = dest, tg = tg }
        return true
      end,
      nav_crowd_steer = function(_, dest) return steer_vid_by_dest[dest] end,
      nav_ladder_pass = function() return nil end,
      origin_departing = function() return origin_dep_active end,
      fighting_now = function(npc) return fighting_by_id[npc:id()] == true end,
      approach_commander = function() return nil end,
      approach_soldier = function() return nil end,
      march_evade_info = function() return nil end,
      recent_contact = function() return false end,
      is_urgent = function() return false end,
    },
  }
  env._G = env
  env.class = make_class_fn(env)
  load_into("gamedata/scripts/xr_reach_task.script", env)

  local LAG = assert(find_upvalue(env.action_reach_task_location.commander_execute, "LAG"), "LAG upvalue missing")
  local set_task_dest = assert(find_upvalue(env.action_reach_task_location.commander_execute, "set_task_destination"), "set_task_destination missing")
  local col_follow = assert(find_upvalue(env.action_reach_task_location.soldier_execute, "column_follow_vertex"), "column_follow_vertex missing")
  local march_lag_fn = assert(find_upvalue(env.action_reach_task_location.commander_execute, "march_lag"), "march_lag missing")

  local function make_npc(id, vid, pos, sq)
    local n = {
      _id = id, _vid = vid, _pos = pos or make_vec(0, 0, 0), _sq = sq,
      _mv = env.move.run, _mental = env.anim.free, _body = env.move.standing,
      _talking = false, _desired_pos = "unset", _path_type = nil, _sent_vid = nil,
    }
    function n:id() return self._id end
    function n:name() return "npc_" .. self._id end
    function n:alive() return true end
    function n:position() return self._pos end
    function n:direction() return make_vec(1, 0, 0) end
    function n:location_on_path(_, out)
      if out then out:set(self._pos) end
      return self._vid
    end
    function n:level_vertex_id() return self._vid end
    function n:game_vertex_id() return 1 end
    function n:accessible() return true end
    function n:is_talking() return self._talking end
    function n:movement_type() return self._mv end
    function n:set_movement_type(m) self._mv = m end
    function n:mental_state() return self._mental end
    function n:set_mental_state(m) self._mental = m end
    function n:set_body_state(b) self._body = b end
    function n:set_path_type(p) self._path_type = p end
    function n:set_desired_position(p) self._desired_pos = p end
    function n:set_desired_direction() end
    function n:set_sight() end
    function n:set_detail_path_type() end
    function n:set_game_dest_vertex() end
    function n:path_completed() return false end
    function n:in_restrictions() return "" end
    function n:set_dest_level_vertex_id(v) self._sent_vid = v end
    function n:set_item() end
    function n:best_weapon() return nil end
    db_storage[id] = { object = n }
    return n
  end

  local smart_friendly = {
    id = 9001, is_smart = true, owning_faction = "csky", position = make_vec(100, 0, 0),
    m_level_vertex_id = 200, m_game_vertex_id = 1,
    clsid = function() return env.clsid.smart_terrain end,
    get_location = function() return make_vec(100, 0, 0), 200, 1 end,
    get_alife_task = function()
      return { game_vertex_id = function() return 1 end, level_vertex_id = function() return 200 end, position = function() return make_vec(100, 0, 0) end }
    end,
    name = function() return "r28_friendly_smart" end,
  }
  local smart_hostile = {
    id = 9002, is_smart = true, owning_faction = "bandit", position = make_vec(100, 0, 0),
    m_level_vertex_id = 200, m_game_vertex_id = 1,
    clsid = function() return env.clsid.smart_terrain end,
    get_location = function() return make_vec(100, 0, 0), 200, 1 end,
    get_alife_task = function()
      return { game_vertex_id = function() return 1 end, level_vertex_id = function() return 200 end, position = function() return make_vec(100, 0, 0) end }
    end,
    name = function() return "r28_hostile_smart" end,
  }
  objects[9001] = smart_friendly
  objects[9002] = smart_hostile

  local sq = {
    id = 7001, is_squad = true, player_id = "csky", current_action = 0,
    assigned_target_id = 9001, current_target_id = 9001, position = make_vec(0, 0, 0),
    m_game_vertex_id = 1, rush_to_target = true,
    _members = {},
    commander_id = function(s) return s._members[1] end,
    squad_members = function(s)
      local i = 0
      return function() i = i + 1; local id = s._members[i]; return id and { id = id } end
    end,
    get_squad_community = function() return "csky" end,
  }
  objects[7001] = sq

  local cmd = make_npc(1001, 100, make_vec(0, 0, 0), sq)
  local sol1 = make_npc(1002, 301, make_vec(2, 0, 0), sq)
  local sol2 = make_npc(1003, 302, make_vec(3, 0, 0), sq)
  sq._members = { 1001, 1002, 1003 }

  local act_cmd = env.action_reach_task_location(cmd, "cmd", { animation = nil })
  act_cmd.object = cmd
  act_cmd.st = {}
  local act_sol = env.action_reach_task_location(sol2, "sol", { animation = nil })
  act_sol.object = sol2
  act_sol.st = {}

  -- (a1) LAG.request_yield: fires after >= 800ms stall, throttled 1500ms, resets on move.stand
  yield_req_calls = {}
  cmd._mv = env.move.run
  assert(LAG.request_yield(cmd, act_cmd.st, 200, now) == false, "initial tick seeds position")
  assert(LAG.request_yield(cmd, act_cmd.st, 200, now + 700) == false, "< 800ms does not request yield")
  assert(LAG.request_yield(cmd, act_cmd.st, 200, now + 850) == true and #yield_req_calls == 1,
    ">= 800ms stall fires nav_request_yield")
  assert(LAG.request_yield(cmd, act_cmd.st, 200, now + 1500) == false and #yield_req_calls == 1,
    "1500ms throttle prevents immediate duplicate request_yield")
  assert(LAG.request_yield(cmd, act_cmd.st, 200, now + 2400) == true and #yield_req_calls == 2,
    "after 1500ms throttle, request_yield fires again")
  cmd._mv = env.move.stand
  assert(LAG.request_yield(cmd, act_cmd.st, 200, now + 2500) == false and act_cmd.st._ny_pos == nil,
    "move.stand resets yield stall tracker")

  -- (a2) LAG.check_yield anti-deadlock in commander_execute (4500ms cap + 4000ms cooldown; surge/talk skip)
  now = 110000
  cmd._mv = env.move.run
  yield_vid_by_id[1001] = 400
  act_cmd.st = {}
  act_cmd:commander_execute(sq)
  assert(cmd._sent_vid == 400, "commander obeys nav_check_yield")
  -- Still yielding at +4400ms
  now = 114400
  act_cmd:commander_execute(sq)
  assert(cmd._sent_vid == 400, "commander still yielding within 4500ms")
  -- Exceeds 4500ms -> anti-deadlock triggers 4000ms cooldown and commander resumes toward target (200)
  now = 114600
  act_cmd:commander_execute(sq)
  assert(cmd._sent_vid == 200, "commander breaks continuous yield >4500ms and resumes target march")
  assert(act_cmd.st._yield_cd_until == 114600 + 4000, "4000ms _yield_cd_until armed")
  -- Surge & talk skip yield
  now = 120000
  surge_on = true
  act_cmd:commander_execute(sq)
  assert(cmd._sent_vid == 200, "surge skips commander yield")
  surge_on = false
  cmd._talking = true
  act_cmd:commander_execute(sq)
  assert(cmd._mv == env.move.stand and act_cmd.st._yield_since == nil, "talking clears yield")
  cmd._talking = false
  yield_vid_by_id[1001] = nil

  -- (b) Open nav_crowd_steer (LAG.steer_open) in set_task_destination + confined/ladder/narrow skips
  steer_vid_by_dest[200] = 250
  cell_width_val = 4
  cmd._desired_pos = "sentinel"
  set_task_dest(cmd, smart_friendly, "test_open")
  assert(cmd._sent_vid == 250 and cmd._desired_pos == nil,
    "open level_path steers to 250 and clears desired_position")

  -- Narrow cell_width < 3 skips steering
  cell_width_val = 2
  set_task_dest(cmd, smart_friendly, "test_narrow")
  assert(cmd._sent_vid == 200, "cell_width < 3 must skip nav_crowd_steer")
  cell_width_val = 4

  -- On ladder skips steering
  on_ladder_by_id[1001] = 1
  set_task_dest(cmd, smart_friendly, "test_lad")
  assert(cmd._sent_vid == 200, "on_ladder_now must skip nav_crowd_steer")
  on_ladder_by_id[1001] = nil

  -- Confined vertex skips steering
  confined_vids[100] = true
  set_task_dest(cmd, smart_friendly, "test_conf")
  assert(cmd._sent_vid == 200, "is_confined must skip nav_crowd_steer")
  confined_vids[100] = nil
  steer_vid_by_dest[200] = nil

  -- soldier_execute open nav_crowd_steer steers sent vid without polluting st.march_slot_vid
  steer_vid_by_dest[101] = 250
  steer_vid_by_dest[300] = 250
  cmd._pos = make_vec(60, 0, 0); cmd._vid = 300; cmd._mv = env.move.run
  sol1._pos = make_vec(58, 0, 0); sol1._vid = 300; sol1._mv = env.move.run
  sol2._pos = make_vec(40, 0, 0); sol2._vid = 500; sol2._mv = env.move.run
  act_sol.st = {}
  now = 125000
  act_sol:soldier_execute(sq, cmd)
  assert(sol2._sent_vid == 250 and act_sol.st.march_slot_vid ~= 250,
    "soldier_execute open steer must send to 250 without polluting st.march_slot_vid; got sent=" ..
    tostring(sol2._sent_vid) .. " slot=" .. tostring(act_sol.st.march_slot_vid))
  steer_vid_by_dest[101] = nil
  steer_vid_by_dest[300] = nil

  -- (c) column_follow_vertex bypasses + 60m catchup run/sprint + soldier_execute cmd_dist <= 2.6 guard
  -- Commander at x=60 (vid=300), sol2 at x=15 (vid=304):
  cmd._pos = make_vec(60, 0, 0); cmd._vid = 300; cmd._mv = env.move.run
  sol2._pos = make_vec(15, 0, 0); sol2._vid = 304
  -- Case c1: prev_mate (sol1) is farther from commander than sol2 (x=2 vs x=15) -> bypass to commander!
  sol1._pos = make_vec(2, 0, 0); sol1._vid = 301; sol1._mv = env.move.run
  assert(col_follow(sq, sol2, cmd, true) == 300, "column_follow_vertex must bypass prev_mate farther from commander")
  -- Case c2: prev_mate (sol1) is on higher floor (y=4 > 0 + 1.5) while commander is on y=0 -> bypass to commander!
  sol1._pos = make_vec(20, 4, 0); sol1._vid = 303; sol1._mv = env.move.run
  assert(col_follow(sq, sol2, cmd, true) == 300, "column_follow_vertex must bypass prev_mate on higher floor")
  -- Case c3: prev_mate (sol1) is standing while commander is moving -> bypass to commander!
  sol1._pos = make_vec(20, 0, 0); sol1._vid = 301; sol1._mv = env.move.stand
  assert(col_follow(sq, sol2, cmd, true) == 300, "column_follow_vertex must bypass standing prev_mate while cmd_moving")

  -- 60m stairwell catchup: cmd at x=60 (standing!), sol2 confined at x=0 (cmd_dist=60m > LAG.min),
  -- prev_mate sol1 moving at x=3 (vid=302, gap=3m > 0.5) -> sol2 MUST run+sprint (not walk/stand)!
  confined_vids[100] = true
  cmd._pos = make_vec(60, 0, 0); cmd._vid = 300; cmd._mv = env.move.stand
  sol1._pos = make_vec(3, 0, 0); sol1._vid = 302; sol1._mv = env.move.run
  sol2._pos = make_vec(0, 0, 0); sol2._vid = 100; sol2._mv = env.move.walk
  act_sol.st = {}
  now = 130000
  act_sol:soldier_execute(sq, cmd)
  assert(sol2._sent_vid == 302, "precondition: confined stairwell follows prev_mate vid=302 (gap=3m)")
  assert(sol2._mv == env.move.run and sol2._mental == env.anim.panic,
    "60m-behind stairwell soldier with prev_mate 3m ahead must run+sprint even when cmd_mv==move.stand; got mv=" ..
    tostring(sol2._mv) .. " mental=" .. tostring(sol2._mental))
  confined_vids[100] = nil

  -- soldier_execute request_yield gate: within cmd_dist <= 2.6 on flat ground must NOT request yield
  yield_req_calls = {}
  cmd._pos = make_vec(2, 0, 0); cmd._vid = 301; cmd._mv = env.move.run
  sol1._pos = make_vec(2, 0, 0); sol1._vid = 301; sol1._mv = env.move.run
  sol2._pos = make_vec(0, 0, 0); sol2._vid = 100; sol2._mv = env.move.run
  act_sol.st = {}
  act_sol:soldier_execute(sq, cmd)
  now = 131000
  act_sol:soldier_execute(sq, cmd)
  assert(#yield_req_calls == 0, "soldier within cmd_dist <= 2.6m on flat ground must NOT call nav_request_yield")

  -- (d) march_lag confined/ladder skip during origin_depart + non-hostile rush_to_target
  cmd._pos = make_vec(60, 0, 0); cmd._vid = 300; cmd._mv = env.move.run
  sol1._pos = make_vec(0, 0, 0); sol1._vid = 100 -- 60m behind, confined inside origin base
  sol2._pos = make_vec(0, 0, 0); sol2._vid = 100
  confined_vids[100] = true
  origin_dep_active = true
  now = 140000
  local ml_kind = march_lag_fn(sq, cmd)
  assert(not ml_kind, "during origin_depart, confined trailing soldiers must be skipped from march_lag; got " .. tostring(ml_kind))
  -- Preserve s.origin_pause while origin_depart stays true
  local lag_state = assert(find_upvalue(march_lag_fn, "lag_state"), "lag_state upvalue missing")
  lag_state[sq.id] = lag_state[sq.id] or {}
  lag_state[sq.id].origin_pause = true
  lag_state[sq.id].ignore_fighting = true
  march_lag_fn(sq, cmd)
  assert(lag_state[sq.id].origin_pause == true and lag_state[sq.id].ignore_fighting == true,
    "origin_pause and ignore_fighting must NOT be cleared prematurely while origin_depart remains true")
  origin_dep_active = false
  confined_vids[100] = nil

  -- On-ladder trailing soldiers during origin_depart are also skipped from march_lag
  on_ladder_by_id[1002] = 1
  on_ladder_by_id[1003] = 1
  origin_dep_active = true
  lag_state[sq.id] = nil
  now = 145000
  assert(not march_lag_fn(sq, cmd), "during origin_depart, on-ladder trailing soldiers must be skipped from march_lag")
  origin_dep_active = false
  on_ladder_by_id[1002] = nil
  on_ladder_by_id[1003] = nil

  -- Neutral ("none") smart also qualifies as non-hostile rush_to_target
  local orig_owner = smart_friendly.owning_faction
  smart_friendly.owning_faction = "none"
  assert(LAG.is_non_hostile_smart(sq, cmd, smart_friendly) == true, "neutral 'none' smart must be non-hostile")
  smart_friendly.owning_faction = orig_owner

  -- Non-hostile smart rush_to_target: wide open-field gap (40m > wide_gap) keeps move.run (no non-fighting move.walk / move.stand)
  lag_state[sq.id] = nil
  sq.assigned_target_id = 9001 -- friendly csky smart
  sq.rush_to_target = true
  sq.gw_order_target = 9001
  cmd._pos = make_vec(40, 0, 0); cmd._vid = 500
  sol1._pos = make_vec(0, 0, 0); sol1._vid = 100
  sol2._pos = make_vec(0, 0, 0); sol2._vid = 100
  now = 150000
  local ml_walk, wide_g = march_lag_fn(sq, cmd)
  assert(ml_walk == "walk" and wide_g == true,
    "precondition: 40m open-field lag on non-hostile smart produces lag=='walk', wide_gap==true; got " ..
    tostring(ml_walk) .. "," .. tostring(wide_g))
  act_cmd.st = {}
  act_cmd:commander_execute(sq)
  assert(cmd._mv == env.move.run,
    "non-hostile smart with rush_to_target/gw_order_target must keep move.run even on wide_gap")

  -- Hostile smart within near_hostile (60m from target at x=100) still halts at move.stand
  lag_state[sq.id] = nil
  sq.assigned_target_id = 9002 -- hostile bandit smart at x=100 (cmd at x=40 -> 60m <= near_hostile)
  sq.gw_order_target = 9002
  now = 155000
  local ml_hostile = march_lag_fn(sq, cmd)
  assert(ml_hostile == "stand", "precondition: near hostile smart reaches lag=='stand'; got " .. tostring(ml_hostile))
  act_cmd.st = {}
  act_cmd:commander_execute(sq)
  assert(cmd._mv == env.move.stand, "hostile smart must still honor march_lag == 'stand'")

  -- Non-hostile smart with fighting_tail still slows to move.walk
  lag_state[sq.id] = nil
  sq.assigned_target_id = 9001
  sq.gw_order_target = 9001
  fighting_by_id[1002] = true
  now = 160000
  act_cmd.st = {}
  act_cmd:commander_execute(sq)
  assert(cmd._mv == env.move.walk, "fighting_tail on non-hostile smart must still allow move.walk")
  fighting_by_id[1002] = nil

  -- (e) 20s stand/yield [reach_diag]
  diag_logs = {}
  act_cmd.st = {}
  yield_vid_by_id[1001] = 400
  now = 200000
  act_cmd:commander_execute(sq)
  -- Move slightly (< 3m) and stay in yield for 20s (bypassing anti-deadlock via fresh wait or calling check_commander_stall_diag)
  local stall_diag = assert(find_upvalue(env.action_reach_task_location.commander_execute, "check_commander_stall_diag"))
  act_cmd.st = {}
  cmd._pos = make_vec(40, 0, 0); cmd._mv = env.move.stand
  now = 210000
  stall_diag(cmd, act_cmd.st, sq, nil, 200, "yield")
  now = 229000
  stall_diag(cmd, act_cmd.st, sq, nil, 200, "yield")
  assert(#diag_logs == 0, "< 20s stand/yield must not emit [reach_diag]")
  now = 230000
  stall_diag(cmd, act_cmd.st, sq, nil, 200, "yield")
  assert(#diag_logs == 1 and diag_logs[1]:find("%[reach_diag%] stall", 1, false) ~= nil and
    diag_logs[1]:find("phase=yield", 1, true) ~= nil,
    ">= 20s yield must emit [reach_diag] with phase=yield; got " .. tostring(diag_logs[1]))
  -- Reset on moving >= 3m
  diag_logs = {}
  cmd._pos = make_vec(44, 0, 0) -- 4m move
  now = 246000
  stall_diag(cmd, act_cmd.st, sq, nil, 200, "stand")
  now = 260000
  stall_diag(cmd, act_cmd.st, sq, nil, 200, "stand")
  assert(#diag_logs == 0, "moving >= 3m resets 20s stand diag timer")
  now = 266000
  stall_diag(cmd, act_cmd.st, sq, nil, 200, "stand")
  assert(#diag_logs == 1 and diag_logs[1]:find("phase=stand", 1, true) ~= nil,
    ">= 20s stand emits [reach_diag] phase=stand")
end)

-- ============================================================================
-- 5. xr_animpoint: yield + service/explorer/talk/sleep skips
-- ============================================================================
case("R28_5_xr_animpoint_yield_and_service_talk_sleep_guards", function()
  local now = 50000
  local yield_vid = 777
  local urgent_now = false
  local cur_state = "animpoint_sit_normal"
  local last_set_state = nil
  local explorer_flag = false
  local uniq_excl_flag = false
  local db_storage = {}

  local env
  env = {
    _VERSION = _VERSION,
    assert = assert, error = error, ipairs = ipairs, pairs = pairs, next = next,
    tonumber = tonumber, tostring = tostring, type = type, pcall = pcall,
    setmetatable = setmetatable, getmetatable = getmetatable,
    math = math, string = string, table = table,
    super = function() end,
    time_global = function() return now end,
    printf = function() end,
    vector = function() return make_vec(0, 0, 0) end,
    property_evaluator = {},
    action_base = { initialize = function() end, execute = function() end, finalize = function() end },
    game_object = { level_path = 1 },
    xr_actions_id = { animpoint_action = 100 },
    db = { storage = db_storage, actor = {} },
    IsSquad = function(o) return type(o) == "table" and o.is_squad == true end,
    IsUniqSquadExcludeLeader = function() return uniq_excl_flag end,
    get_object_squad = function(n) return n._sq end,
    xr_conditions = { is_npc_explorer = function() return explorer_flag end },
    xr_logic = { pick_section_from_condlist = function() return "walk" end },
    sr_camp = {},
    state_mgr = {
      get_state = function() return cur_state end,
      set_state = function(_, st) last_set_state = st end,
    },
    utils = {
      send_to_nearest_accessible_vertex = function(npc, vid) npc._sent_vid = vid; return vid end,
      level_vertex_position = function(vid)
        if vid == 777 then return make_vec(3, 0, 0) end
        return make_vec(0, 0, 0)
      end,
    },
    gw_squad_combat = {
      nav_check_yield = function() return yield_vid end,
      is_urgent = function() return urgent_now end,
      in_combat = function() return false end,
    },
  }
  env._G = env
  env.class = make_class_fn(env)
  load_into("gamedata/scripts/xr_animpoint.script", env)

  local function make_ap_npc(id, sec, name, opts)
    opts = opts or {}
    local n = {
      _id = id, _sec = sec or "sim_default_csky_1", _name = name or ("csky_" .. id),
      _lv = 10, _pos = make_vec(0, 0, 0), _talking = opts.talking or false, _sq = opts.sq,
      _sent_vid = nil, _path_type = nil,
    }
    function n:id() return self._id end
    function n:section() return self._sec end
    function n:name() return self._name end
    function n:level_vertex_id() return self._lv end
    function n:position() return self._pos end
    function n:is_talking() return self._talking end
    function n:set_path_type(p) self._path_type = p end
    function n:motivation_action_manager()
      return { current_action_id = function() return env.xr_actions_id.animpoint_action + 2 end }
    end
    db_storage[id] = { object = n }
    return n
  end

  local function make_st(npc, ap_act, descr)
    local st = { description = descr or "animpoint_sit", reach_movement = {} }
    local ap = env.animpoint(npc, st)
    ap.started = true
    ap.position = make_vec(0, 0, 0)
    ap.smart_direction = make_vec(0, 0, 1)
    ap.look_position = make_vec(0, 0, 5)
    ap.current_action = ap_act or "animpoint_sit_normal"
    ap.avail_actions = { "animpoint_sit_normal" }
    ap.stopped_count = 0
    ap.started_count = 0
    function ap:stop() self.started = false; self.stopped_count = self.stopped_count + 1 end
    function ap:start() self.started = true; self.started_count = self.started_count + 1 end
    function ap:get_action() return self.current_action end
    st.animpoint = ap
    return st, ap
  end

  -- (a) Regular NPC yields cleanly in execute, position_riched, update, and resumes / finalizes cleanly
  local reg = make_ap_npc(201, "sim_default_csky_2", "sim_default_csky_2_201")
  local st, ap = make_st(reg)
  local act = env.action_animpoint(reg, "ap", st)
  act.object = reg
  act.st = st
  act:execute()
  assert(ap.started == false and ap.stopped_count == 1, "animpoint must stop when yielding")
  assert(st.__ap_yielding == true and reg._sent_vid == 777 and last_set_state == "walk",
    "yielding animpoint NPC must step aside with __ap_yielding=true and reach_mv='walk'")
  assert(ap:position_riched() == false, "position_riched must return false while yielding")
  ap.current_action = nil
  ap:update()
  assert(ap.current_action == nil, "animpoint:update must early-return while yielding")
  ap.current_action = "animpoint_sit_normal"

  -- Urgent yield upgrades walk -> assault
  urgent_now = true
  act:execute()
  assert(last_set_state == "assault", "urgent animpoint yield upgrades walk -> assault")
  urgent_now = false

  -- Clear yield -> resumes animpoint and clears __ap_yielding
  yield_vid = nil
  act:execute()
  assert(st.__ap_yielding == nil and ap.started == true and last_set_state == "animpoint_sit_normal",
    "clearing yield must clear __ap_yielding and restart animpoint")

  -- finalize / net_destroy clear __ap_yielding
  yield_vid = 777
  act:execute()
  assert(st.__ap_yielding == true)
  act:finalize()
  assert(st.__ap_yielding == nil, "finalize must clear __ap_yielding")
  act:execute()
  assert(st.__ap_yielding == true)
  act:net_destroy(reg)
  assert(st.__ap_yielding == nil, "net_destroy must clear __ap_yielding")

  -- (b) Service/trader/mechanic/barmen/medic/explorer, talking, and sleeping NPCs NEVER yield
  yield_vid = 777
  local skip_cases = {
    { label = "trader_section", npc = make_ap_npc(202, "esc_main_trader1", "esc_trader_1") },
    { label = "mechanic_section", npc = make_ap_npc(203, "zat_a2_mechanic", "zat_mech") },
    { label = "barmen_section", npc = make_ap_npc(204, "bar_barmen", "bar_barmen") },
    { label = "medic_section", npc = make_ap_npc(205, "csky_medic", "csky_medic") },
    { label = "medik_section", npc = make_ap_npc(206, "csky_medik", "csky_medik") },
    { label = "doctor_section", npc = make_ap_npc(207, "swamp_doctor", "swamp_doctor") },
    { label = "explorer_section", npc = make_ap_npc(208, "csky_explorer", "csky_explorer") },
    { label = "service_squad", npc = make_ap_npc(209, "sim_default_csky_1", "csky_209",
      { sq = { is_squad = true, section_name = function() return "csky_sim_squad_mechanic" end } }) },
    { label = "talking_npc", npc = make_ap_npc(210, "sim_default_csky_1", "csky_210", { talking = true }) },
    { label = "sleep_action", npc = make_ap_npc(211, "sim_default_csky_1", "csky_211"), ap_act = "animpoint_sit_sleep" },
    { label = "sleep_descr", npc = make_ap_npc(212, "sim_default_csky_1", "csky_212"), descr = "animpoint_sleep_bed" },
  }
  for _, sc in ipairs(skip_cases) do
    local s_st, s_ap = make_st(sc.npc, sc.ap_act, sc.descr)
    local s_act = env.action_animpoint(sc.npc, "ap", s_st)
    s_act.object = sc.npc
    s_act.st = s_st
    last_set_state = nil
    s_act:execute()
    assert(s_st.__ap_yielding == nil and s_ap.stopped_count == 0,
      "animpoint yield MUST skip " .. sc.label)
  end

  -- Sleep detected via state_mgr.get_state
  cur_state = "sleep_sit"
  local slp_npc = make_ap_npc(213, "sim_default_csky_1", "csky_213")
  local slp_st, slp_ap = make_st(slp_npc, "animpoint_sit_normal", "animpoint_sit")
  local slp_act = env.action_animpoint(slp_npc, "ap", slp_st)
  slp_act.object, slp_act.st = slp_npc, slp_st
  slp_act:execute()
  assert(slp_st.__ap_yielding == nil and slp_ap.stopped_count == 0, "sleep state_mgr.get_state must skip yield")
  cur_state = "animpoint_sit_normal"

  -- Explorer via xr_conditions.is_npc_explorer
  explorer_flag = true
  local exp_npc = make_ap_npc(214, "sim_default_csky_1", "csky_214")
  local exp_st, exp_ap = make_st(exp_npc)
  local exp_act = env.action_animpoint(exp_npc, "ap", exp_st)
  exp_act.object, exp_act.st = exp_npc, exp_st
  exp_act:execute()
  assert(exp_st.__ap_yielding == nil and exp_ap.stopped_count == 0, "xr_conditions.is_npc_explorer must skip yield")
  explorer_flag = false
end)

-- ============================================================================
-- Helper: End-to-End 3-Script Offline Harness
-- Loads REAL sim_squad.script + sim_offline_control.script + sim_combat_manager.script
-- in a single shared environment so cross-module calls execute natively!
-- ============================================================================
local function make_e2e_offline_harness()
  local now = 50000
  local objects = {}
  local callbacks = {}
  local cpp_updates = {}
  local meta_entries = {}
  local db_storage = {}
  local actor_pos = make_vec(0, 0, 0)
  local actor_lvl = 1
  local next_id = 3000
  local enemies = {}
  local function set_enemies(a, b)
    enemies[a .. ">" .. b] = true
    enemies[b .. ">" .. a] = true
  end
  set_enemies("csky", "bandit")
  set_enemies("csky", "monolith")
  set_enemies("stalker", "bandit")

  local squad_mt = {}
  squad_mt.__index = squad_mt
  function squad_mt:name() return self._name end
  function squad_mt:section_name() return self._section or (self.faction .. "_sim_squad_novice") end
  function squad_mt:get_squad_community() return self.faction end
  function squad_mt:npc_count() return #self.members end
  function squad_mt:squad_members()
    local i = 0
    return function()
      i = i + 1
      local m = self.members[i]
      return m and { id = m, object = objects[m] }
    end
  end
  function squad_mt:remove_npc(id)
    for i, m in ipairs(self.members) do
      if m == id then table.remove(self.members, i); break end
    end
    objects[id] = nil
    if #self.members == 0 then
      self.__gw_released = true
      objects[self.id] = nil
    end
  end
  function squad_mt:remove_squad()
    self.__gw_released = true
    objects[self.id] = nil
  end
  function squad_mt:update()
    self._script_updates = (self._script_updates or 0) + 1
  end

  local env
  local function spawn_mock_squad(section, smart_name, opts)
    opts = opts or {}
    next_id = next_id + 1
    local id = next_id
    local faction = opts.faction or (section and section:match("^([^_]+)")) or "csky"
    local lvl = opts.lvl or 1
    local pos = opts.pos or make_vec(opts.x or 0, 0, opts.z or 0)
    local n_men = opts.n or 3
    local sq = setmetatable({
      id = id, is_squad = true, faction = faction, player_id = faction,
      _name = (section or (faction .. "_sim_squad")) .. "_" .. id,
      _section = section or (faction .. "_sim_squad_novice"),
      position = pos, online = opts.online == true,
      registered_in_simultaion = true,
      m_game_vertex_id = lvl * 100 + (id % 50),
      current_level_id = opts.current_level_id,
      current_action = opts.action ~= nil and opts.action or 0,
      assigned_target_id = opts.target, current_target_id = opts.target,
      smart_id = opts.smart_id,
      members = {},
    }, squad_mt)
    for _ = 1, n_men do
      next_id = next_id + 1
      sq.members[#sq.members + 1] = next_id
      objects[next_id] = { id = next_id }
    end
    objects[id] = sq
    env.SIMBOARD.squads[id] = sq
    return sq
  end

  local function make_e2e_smart(name, x, z, faction, lvl)
    next_id = next_id + 1
    local id = next_id
    lvl = lvl or 1
    local s = {
      id = id, is_smart = true, b_registred = true, smart_alife_task = {}, _name = name, owning_faction = faction or "none",
      position = make_vec(x or 0, 0, z or 0),
      m_game_vertex_id = lvl * 100 + 1,
      is_on_actor_level = (lvl == actor_lvl),
      arrive_dist = 50, smart_type = "point", props = {}, npc_info = {},
      name = function(self) return self._name end,
      on_reach_target = function(self, sq) sq.smart_id = self.id end,
      am_i_reached = function(self, sq) return sq.position:distance_to_sqr(self.position) <= 50 * 50 end,
      check_owner = function() end,
    }
    objects[id] = s
    env.SIMBOARD.smarts[id] = { smrt = s, squads = {} }
    env.SIMBOARD.smarts_by_names[name] = s
    return s
  end

  env = {
    _VERSION = _VERSION,
    assert = assert, error = error, ipairs = ipairs, pairs = pairs, next = next,
    tonumber = tonumber, tostring = tostring, type = type, pcall = pcall,
    setmetatable = setmetatable, getmetatable = getmetatable, rawget = rawget, rawset = rawset, rawequal = rawequal,
    math = math, string = string, table = table, debug = debug,
    MAX_COUNT_ID_SIZE = 65535, MAX_U32_TYPE_SIZE = 4294967295,
    GetString = function(s) return s end,
    time_global = function() return now end,
    printf = function() end,
    vector = function() return make_vec(0, 0, 0) end,
    IsSquad = function(o) return type(o) == "table" and o.is_squad == true and not o.__gw_released end,
    IsSmart = function(o) return type(o) == "table" and o.is_smart == true end,
    IsLeaderSquad = function() return false end,
    IsUniqSquad = function() return false end,
    alife_object = function(id) return objects[id] end,
    alife = function()
      return {
        level_id = function() return actor_lvl end,
        has_enough_ids = function() return true end,
        actor = function() return { position = actor_pos, m_game_vertex_id = actor_lvl * 100 + 1 } end,
        object = function(_, id) return objects[id] end,
      }
    end,
    game_graph = function()
      return {
        valid_vertex_id = function(_, gv) return type(gv) == "number" and gv >= 100 end,
        vertex = function(_, gv)
          local lv = math.floor(gv / 100)
          return { level_id = function() return lv end }
        end,
      }
    end,
    game_relations = {
      get_factions_community = function(a, b)
        if not a or not b or a == "none" or b == "none" then return nil end
        if a == b then return 1000 end
        return enemies[a .. ">" .. b] and -4000 or 0
      end,
      is_factions_enemies = function(a, b) return enemies[a .. ">" .. b] == true end,
      is_factions_friends = function(a, b) return a == b end,
    },
    game = { get_game_time = function() return {} end },
    db = { storage = db_storage, actor = { position = function() return actor_pos end } },
    SIMBOARD = { smarts = {}, smarts_by_names = {}, squads = {}, setup_squad_and_group = function() end },
    simulation_objects = { get_sim_obj_registry = function() return { objects = objects } end },
    sim_tables = { registered_squads = {}, squads_power_by_rank = {}, factions = {}, ignore = {} },
    sim_brain = { actor_faction = "csky" },
    sim_smart = { already_captured_smarts = {} },
    sim_squad_scripted = { sim_squad_scripted = {} },
    sim_offline_to_online = {
      under_attack_news = function() end,
      under_attack_smart_news = function() end,
      mutant_spawn_news = function() end,
      target_news = function() end,
    },
    sim_garrison_pack = {
      get_meta_smart_ids_on_level = function(lvl)
        local t = {}
        for sid, entries in pairs(meta_entries) do
          local sm = objects[sid]
          if sm and math.floor(sm.m_game_vertex_id / 100) == lvl and #entries > 0 then
            t[sid] = true
          end
        end
        return t
      end,
      get_meta_entries = function(sid) return meta_entries[sid] or {} end,
      damage_meta_entry = function(smart, idx)
        if meta_entries[smart.id] then table.remove(meta_entries[smart.id], idx) end
        return true
      end,
    },
    axr_main = {
      config = { r_value = function(_, _, _, _, def) return def end },
      alife = { r_value = function(_, _, _, _, def) return def end },
    },
    axr_companions = { companion_squads = {} },
    gm_actor_hunter = { isHuntersSquad = function() return false end, hunters_squads = {} },
    gw_squad_combat = { cancel_sector_watch = function() end, last_combat_at = function() return 0 end },
    gw_squad_reports = { order = function() end },
    gw_squad_roster = { count = function(s) return #s.members end },
    ui_mm_faction_editor = {
      GetFactionLeaderBoost = function() return 0 end,
      GetFactionBoost = function() return 0 end,
      GetLeaderName = function() return "nobody" end,
    },
    utils = {
      round = function(v) return math.floor(v + 0.5) end,
      debug = function() end,
      get_smart_type_name = function(s) return s.smart_type end,
    },
    system_ini = function() return { section_exist = function() return false end } end,
    ini_file = function() return { r_bool_ex = function(_, _, _, d) return d end, r_float_ex = function() return nil end } end,
    alun_utils = {
      create_squad = function(sec, smart_name)
        local sm = env.SIMBOARD.smarts_by_names[smart_name]
        local lvl = sm and math.floor(sm.m_game_vertex_id / 100) or 1
        local pos = sm and make_vec(sm.position.x, sm.position.y, sm.position.z) or make_vec(0, 0, 0)
        return spawn_mock_squad(sec, smart_name, { lvl = lvl, pos = pos, smart_id = sm and sm.id })
      end,
    },
    cse_alife_online_offline_group = {
      update = function(sq)
        cpp_updates[sq.id] = (cpp_updates[sq.id] or 0) + 1
      end,
    },
    RegisterScriptCallback = function(cb_name, fn)
      callbacks[cb_name] = callbacks[cb_name] or {}
      callbacks[cb_name][#callbacks[cb_name] + 1] = fn
    end,
    SendScriptCallback = function() end,
  }
  env._G = env
  env.class = make_class_fn(nil)

  local function load_mod(mod_name)
    local menv = setmetatable({}, { __index = env })
    local chunk, err = loadfile("gamedata/scripts/" .. mod_name .. ".script")
    assert(chunk, "loadfile failed for " .. mod_name .. ": " .. tostring(err))
    setfenv(chunk, menv)
    chunk()
    env[mod_name] = menv
    return menv
  end

  local sim_offline_control = load_mod("sim_offline_control")
  local sim_combat_manager = load_mod("sim_combat_manager")
  local sim_squad = load_mod("sim_squad")
  sim_offline_control.on_game_start()
  sim_squad.on_game_start()

  return {
    env = env,
    sim_squad = sim_squad,
    sim_offline_control = sim_offline_control,
    sim_combat_manager = sim_combat_manager,
    objects = objects,
    db_storage = db_storage,
    callbacks = callbacks,
    cpp_updates = cpp_updates,
    meta_entries = meta_entries,
    spawn_mock_squad = spawn_mock_squad,
    make_smart = make_e2e_smart,
    set_time = function(t) now = t end,
    get_time = function() return now end,
    set_actor_pos = function(x, z) actor_pos = make_vec(x, 0, z) end,
    set_actor_lvl = function(lvl) actor_lvl = lvl end,
    fire = function(cb_name, ...)
      for _, fn in ipairs(callbacks[cb_name] or {}) do fn(...) end
    end,
  }
end

-- ============================================================================
-- 6. End-to-End 3-Script Offline: create_squad -> register_fresh_squad,
--    set_target -> drain_offline_wakes (+ squad_on_update), periodic scanner,
--    sim_combat_manager:register waking BOTH offline squad1 & offline opp
-- ============================================================================
case("R28_6_e2e_offline_create_wake_scanner_combat_register", function()
  local H = make_e2e_offline_harness()
  local S, OC, CM = H.sim_squad, H.sim_offline_control, H.sim_combat_manager

  local sm_home = H.make_smart("r28_home", 0, 0, "csky", 1)
  local sm_dest = H.make_smart("r28_dest", 400, 0, "csky", 1)

  -- (a) create_squad registers fresh human squad via register_fresh_squad (and skips trader)
  H.set_time(60000)
  local sq_fresh = S.create_squad(sm_home, "csky", nil, "csky_sim_squad_novice")
  assert(sq_fresh ~= nil, "create_squad must return fresh human squad")
  assert(OC.squads_by_level[1] and OC.squads_by_level[1][sq_fresh.id] == true,
    "create_squad must register human squad in sim_offline_control.squads_by_level[lvl]")
  assert(OC.ocs_power_table[sq_fresh.id] and OC.ocs_power_table[sq_fresh.id] > 0,
    "create_squad must populate ocs_power_table via register_fresh_squad")
  assert(sq_fresh.current_level_id == 1, "register_fresh_squad must set current_level_id")
  assert(sq_fresh.gw_ocs_track ~= nil and sq_fresh.gw_ocs_track.t == 60000,
    "register_fresh_squad must seed gw_ocs_track")

  local sq_trader = S.create_squad(sm_home, "trader", nil, "trader_sim_squad")
  assert(sq_trader ~= nil and not (OC.squads_by_level[1] and OC.squads_by_level[1][sq_trader.id]),
    "trader squad must NOT be registered in squads_by_level")

  -- (b) set_target (non-player order -> tracked_orders_and_assaults EMPTY) queues offline wake
  --     drain_offline_wakes wakes cse_alife_online_offline_group.update AND sim_offline_control.squad_on_update
  H.cpp_updates[sq_fresh.id] = 0
  sq_fresh.gw_ocs_last_scan = nil
  H.set_time(61000)
  S.set_target(sq_fresh, sm_dest.id, false)
  assert(H.cpp_updates[sq_fresh.id] == 1, "set_target performs immediate cpp update on offline squad")
  assert(sq_fresh.gw_ocs_last_scan == nil, "not yet drained on same ms")

  -- Advance past order tick and entry.at < tg -> fire sim_squad's actor_on_update (tick_active_orders -> drain_offline_wakes)
  H.set_time(62000)
  -- Call only sim_squad's actor_on_update (callback #2; #1 is sim_offline_control's scanner)
  assert(#H.callbacks["actor_on_update"] == 2, "expected 2 actor_on_update callbacks (OC + sim_squad)")
  local oc_scan_cb = H.callbacks["actor_on_update"][1]
  local squad_tick_cb = H.callbacks["actor_on_update"][2]
  squad_tick_cb()
  assert(H.cpp_updates[sq_fresh.id] == 2,
    "drain_offline_wakes must invoke cse_alife_online_offline_group.update even when tracked_orders_and_assaults is empty")
  assert(sq_fresh.gw_ocs_last_scan == 62000,
    "drain_offline_wakes must also invoke sim_offline_control.squad_on_update on woken offline squad")

  -- (c) Periodic actor_on_update scanner in sim_offline_control:
  --     throttled 1500ms, respects active budget (8) + idle budget (2), round-robin across ticks,
  --     cleans stale & migrates wrong-level IDs, ignores other levels, discovers offline combat
  OC.squads_by_level = { [1] = {}, [2] = {} }
  OC.rebuild_squads_by_level() -- resets scanner cursors
  OC.squads_by_level = { [1] = {}, [2] = {} }

  local active_sqs, idle_sqs = {}, {}
  for i = 1, 12 do
    local s = H.spawn_mock_squad("csky_sim_squad_novice", "r28_home", { x = 500 + i * 100, z = 0, action = 0, lvl = 1 })
    OC.register_fresh_squad(s)
    active_sqs[i] = s
  end
  for i = 1, 4 do
    local s = H.spawn_mock_squad("csky_sim_squad_novice", "r28_home", { x = 500 + i * 100, z = 500, action = 1, lvl = 1 })
    OC.register_fresh_squad(s)
    idle_sqs[i] = s
  end
  -- Stale ID (missing object) and wrong-level squad listed under lvl 1
  OC.squads_by_level[1][99999] = true
  local wrong_lvl_sq = H.spawn_mock_squad("csky_sim_squad_novice", "r28_home", { x = 0, z = 0, action = 0, lvl = 2 })
  OC.squads_by_level[1][wrong_lvl_sq.id] = true
  local other_lvl_sq = H.spawn_mock_squad("csky_sim_squad_novice", "r28_home", { x = 0, z = 0, action = 0, lvl = 2 })
  OC.register_fresh_squad(other_lvl_sq)

  local function count_scanned(list, at_t)
    local n = 0
    for _, s in ipairs(list) do if s.gw_ocs_last_scan == at_t then n = n + 1 end end
    return n
  end

  -- Tick 1 at t=70000: smoothed Track B scanner budgets 2 active + 1 idle per 400ms tick
  H.set_time(70000)
  oc_scan_cb()
  assert(count_scanned(active_sqs, 70000) == 2, "scanner must respect active budget of 2; got " .. count_scanned(active_sqs, 70000))
  assert(count_scanned(idle_sqs, 70000) == 1, "scanner must respect idle budget of 1; got " .. count_scanned(idle_sqs, 70000))
  assert(other_lvl_sq.gw_ocs_last_scan == nil, "scanner must not scan squads on other levels")

  -- Throttled within 400ms (t=70300) -> 0 scanned
  H.set_time(70300)
  oc_scan_cb()
  assert(count_scanned(active_sqs, 70300) == 0 and count_scanned(idle_sqs, 70300) == 0,
    "scanner must throttle within 400ms")

  -- Ticks 2..6 at 400ms cadence: round-robin advances to cover all 12 active + 4 idle squads
  for step = 1, 5 do
    H.set_time(70000 + step * 400)
    oc_scan_cb()
  end
  local all_active_covered, all_idle_covered = 0, 0
  for _, s in ipairs(active_sqs) do if s.gw_ocs_last_scan ~= nil then all_active_covered = all_active_covered + 1 end end
  for _, s in ipairs(idle_sqs) do if s.gw_ocs_last_scan ~= nil then all_idle_covered = all_idle_covered + 1 end end
  assert(all_active_covered == 12, "round-robin must cover all 12 active squads across 6 ticks; got " .. all_active_covered)
  assert(all_idle_covered == 4, "round-robin must cover all 4 idle squads across 6 ticks; got " .. all_idle_covered)

  -- Ensure stale/wrong-level IDs get cleaned once cursor sweeps past them
  for step = 6, 10 do
    H.set_time(70000 + step * 400); oc_scan_cb()
  end
  assert(OC.squads_by_level[1][99999] == nil, "scanner must clean stale IDs from squads_by_level")
  assert(OC.squads_by_level[1][wrong_lvl_sq.id] == nil and OC.squads_by_level[2][wrong_lvl_sq.id] == true,
    "scanner must migrate wrong-level squad to its true level bucket")

  -- Periodic scanner discovers combat between two moving enemy offline squads on actor's level
  OC.squads_by_level = { [1] = {} }
  OC.rebuild_squads_by_level()
  OC.squads_by_level = { [1] = {} }
  local sq_scan_a = H.spawn_mock_squad("csky_sim_squad_novice", "r28_home", { x = 600, z = 600, action = 0, lvl = 1 })
  local sq_scan_b = H.spawn_mock_squad("bandit_sim_squad_novice", "r28_home", { x = 620, z = 600, action = 0, lvl = 1 })
  OC.register_fresh_squad(sq_scan_a)
  OC.register_fresh_squad(sq_scan_b)
  H.set_time(76000)
  oc_scan_cb()
  assert(sq_scan_a.sim_combat_manager ~= nil and sq_scan_b.sim_combat_manager == sq_scan_a.sim_combat_manager,
    "periodic scanner must discover and launch offline combat between moving hostile squads on actor level")
  sq_scan_a.sim_combat_manager:disband("cleanup")

  -- (d) sim_combat_manager:register(squad1, opp_id) queues offline wake for BOTH offline squad1 and offline garrison opp
  local sq_att = H.spawn_mock_squad("csky_sim_squad_novice", "r28_home", { x = 200, z = 200, action = 0, lvl = 1 })
  local sq_def = H.spawn_mock_squad("bandit_sim_squad_novice", "r28_home", { x = 210, z = 200, action = 1, lvl = 1 })
  OC.register_fresh_squad(sq_att)
  OC.register_fresh_squad(sq_def)
  H.cpp_updates[sq_att.id] = 0
  H.cpp_updates[sq_def.id] = 0

  H.set_time(80000)
  local mgr = CM.sim_combat_manager(sq_att, sq_def)
  mgr:register(sq_att, sq_def.id)
  mgr:register(sq_def, sq_att.id)
  -- Drain offline wakes on next tick -> BOTH offline attacker AND offline garrison defender (action==1) must be woken!
  H.set_time(82000)
  squad_tick_cb()
  assert(H.cpp_updates[sq_att.id] >= 1, "sim_combat_manager:register must wake offline squad1")
  assert(H.cpp_updates[sq_def.id] >= 1,
    "sim_combat_manager:register must wake offline garrison opponent (current_action==1 with active combat manager)")
end)

-- ============================================================================
-- 7. End-to-End 3-Script Offline: Scoped 10s Disengage, Packed Garrison Swept
--    Pass-By + Scoped Disengage, and far_online_participant_ok (150m/fallback/200m/330m)
-- ============================================================================
case("R28_7_e2e_scoped_disengage_packed_garrison_sweep_and_far_online", function()
  local H = make_e2e_offline_harness()
  local S, OC, CM = H.sim_squad, H.sim_offline_control, H.sim_combat_manager

  local sm_far = H.make_smart("r28_far_escape", 900, 0, "csky", 1)
  local sm_m1 = H.make_smart("r28_packed_1", 0, 0, "bandit", 1)
  local sm_m2 = H.make_smart("r28_packed_2", 300, 0, "bandit", 1)

  -- (a) Scoped 10s gw_ocs_disengage_until (squad-vs-squad)
  H.set_time(100000)
  local sq_a = H.spawn_mock_squad("csky_sim_squad_novice", "r28_far_escape", { x = 100, z = 100, action = 0, lvl = 1 })
  local sq_e1 = H.spawn_mock_squad("bandit_sim_squad_novice", "r28_far_escape", { x = 110, z = 100, action = 0, lvl = 1 })
  local sq_e2 = H.spawn_mock_squad("bandit_sim_squad_novice", "r28_far_escape", { x = 500, z = 100, action = 0, lvl = 1 })
  OC.register_fresh_squad(sq_a)
  OC.register_fresh_squad(sq_e1)
  OC.register_fresh_squad(sq_e2)

  -- Engage sq_a with sq_e1 via real squad_on_update
  OC.squad_on_update(sq_a)
  assert(sq_a.sim_combat_manager ~= nil and sq_e1.sim_combat_manager == sq_a.sim_combat_manager,
    "precondition: sq_a and sq_e1 must enter real sim_combat_manager fight")

  -- Player redirects sq_a out of combat -> scoped 10s disengage for sq_e1 ONLY
  H.set_time(101000)
  S.set_target(sq_a, sm_far.id, true, "pda")
  assert(sq_a.sim_combat_manager == nil, "player redirect unregisters sq_a from combat manager")
  assert(sq_a.gw_ocs_disengage_until == 111000,
    "scoped disengage duration must be 10000ms; got " .. tostring(sq_a.gw_ocs_disengage_until and (sq_a.gw_ocs_disengage_until - 101000)))
  assert(sq_a.gw_ocs_disengage_ids and sq_a.gw_ocs_disengage_ids[sq_e1.id] == true,
    "gw_ocs_disengage_ids must scope to disengaged opponent sq_e1")
  assert(sq_a.gw_ocs_disengage_smart_id == nil, "cm disengage clears gw_ocs_disengage_smart_id")

  -- At +2s still next to sq_e1 -> MUST NOT re-lock with sq_e1
  H.set_time(103000)
  OC.squad_on_update(sq_a)
  assert(sq_a.sim_combat_manager == nil, "scoped disengage must block re-lock with disengaged sq_e1 for 10s")

  -- At +2.5s moving next to UNRELATED hostile sq_e2 -> MUST engage sq_e2!
  H.set_time(103500)
  sq_a.position = make_vec(505, 0, 100)
  OC.squad_on_update(sq_a)
  assert(sq_a.sim_combat_manager ~= nil and sq_e2.sim_combat_manager == sq_a.sim_combat_manager,
    "scoped disengage from sq_e1 must NOT block fighting unrelated hostile sq_e2 along new route")

  -- Explicit player reorder back onto disengaged target clears scoped exclusion
  H.set_time(104000)
  S.set_target(sq_a, sm_far.id, true, "pda") -- disengages sq_e2 -> scoped to sq_e2
  assert(sq_a.gw_ocs_disengage_ids and sq_a.gw_ocs_disengage_ids[sq_e2.id] == true)
  sq_e2.on_reach_target = function() end -- allow set_target directly to squad target
  S.set_target(sq_a, sq_e2.id, true, "pda")
  assert(sq_a.gw_ocs_disengage_ids == nil and sq_a.gw_ocs_disengage_until == nil,
    "explicit player reorder back to disengaged opponent clears scoped disengage")

  -- Unscoped legacy gw_ocs_disengage_until (ids==nil, smart_id==nil) still blocks ALL fights
  H.set_time(105000)
  sq_a.gw_ocs_disengage_until = 115000
  sq_a.gw_ocs_disengage_ids = nil
  sq_a.gw_ocs_disengage_smart_id = nil
  sq_a.position = make_vec(505, 0, 100)
  OC.squad_on_update(sq_a)
  assert(sq_a.sim_combat_manager == nil, "unscoped legacy gw_ocs_disengage_until must still block all offline fights")

  -- After expiry (t=116000), sq_a engages normally again
  H.set_time(116000)
  OC.squad_on_update(sq_a)
  assert(sq_a.sim_combat_manager ~= nil, "expired disengage allows combat again")
  sq_a.sim_combat_manager:disband("cleanup")

  -- (b) Packed garrison swept closest_approach_sqr pass-by AND scoped gw_ocs_disengage_smart_id
  H.meta_entries[sm_m1.id] = { { faction = "bandit", npc_count = 3, power = 40 } }
  H.meta_entries[sm_m2.id] = { { faction = "bandit", npc_count = 3, power = 40 } }

  H.set_time(120000)
  local sq_pass = H.spawn_mock_squad("csky_sim_squad_novice", "r28_far_escape", { x = -90, z = 0, action = 0, lvl = 1 })
  OC.register_fresh_squad(sq_pass) -- seeds gw_ocs_track at (-90, 0, t=120000)
  assert(sq_pass.gw_ocs_track and sq_pass.gw_ocs_track.x == -90)

  -- Squad steps straight past sm_m1 (0,0) to (+90, 0) in 15s (instantaneous dist 90m > 75m trigger, swept closest approach = 0m!)
  H.set_time(135000)
  sq_pass.position = make_vec(90, 0, 0)
  OC.squad_on_update(sq_pass)
  assert(sq_pass.meta_combat_smart_id == sm_m1.id,
    "packed garrison meta_smart_in_range must catch swept closest_approach_sqr pass-by even when current pos is 90m away")

  -- Player redirects sq_pass away from sm_m1 -> scoped gw_ocs_disengage_smart_id == sm_m1.id for 10s
  H.set_time(136000)
  S.set_target(sq_pass, sm_far.id, true, "pda")
  assert(sq_pass.meta_combat_smart_id == nil and sq_pass.gw_ocs_disengage_smart_id == sm_m1.id and
    sq_pass.gw_ocs_disengage_until == 146000,
    "redirecting out of meta combat must arm 10s scoped gw_ocs_disengage_smart_id")

  -- At +2s right on top of sm_m1 -> MUST NOT re-lock sm_m1
  H.set_time(138000)
  sq_pass.position = make_vec(5, 0, 0)
  OC.squad_on_update(sq_pass)
  assert(sq_pass.meta_combat_smart_id == nil, "scoped gw_ocs_disengage_smart_id must block re-lock with sm_m1")

  -- At +2.5s moving to DIFFERENT packed garrison sm_m2 (300, 0) -> MUST engage sm_m2!
  H.set_time(138500)
  sq_pass.position = make_vec(305, 0, 0)
  OC.squad_on_update(sq_pass)
  assert(sq_pass.meta_combat_smart_id == sm_m2.id,
    "scoped gw_ocs_disengage_smart_id for sm_m1 must NOT block unrelated packed garrison sm_m2")

  -- (c) far_online_participant_ok & mixed_pair_allowed: 150m threshold, squad_fighting member fallback,
  --     200m player_order_protected excluded, 330m stuck-online ordered squad allowed
  local far_ok = assert(find_upvalue(CM.mixed_pair_allowed, "far_online_participant_ok"),
    "far_online_participant_ok upvalue missing")
  H.set_time(150000)
  H.set_actor_pos(0, 0)
  local sq_on = H.spawn_mock_squad("csky_sim_squad_novice", "r28_far_escape", { x = 140, z = 0, action = 1, online = true, lvl = 1 })
  local sq_off = H.spawn_mock_squad("bandit_sim_squad_novice", "r28_far_escape", { x = 145, z = 0, action = 0, online = false, lvl = 1 })

  -- 140m (< 150m) -> false
  assert(far_ok(sq_on) == false and CM.mixed_pair_allowed(sq_on, sq_off) == false,
    "140m (< 150m) online squad must be excluded")

  -- 155m (>= 150m, not fighting, not ordered) -> true
  sq_on.position = make_vec(155, 0, 0)
  assert(far_ok(sq_on) == true and CM.mixed_pair_allowed(sq_on, sq_off) == true,
    "155m (>= 150m) idle online squad must be allowed")

  -- squad_fighting member fallback when squad_fighting_id is absent
  local fighting_obj_flag = true
  H.env.gw_squad_combat.squad_fighting_id = nil
  H.env.gw_squad_combat.squad_fighting = function(obj) return obj and fighting_obj_flag end
  local m1_id = sq_on.members[1]
  H.db_storage[m1_id] = { object = { id = function() return m1_id end, alive = function() return true end } }
  sq_on.position = make_vec(180, 0, 0)
  assert(far_ok(sq_on) == false and CM.mixed_pair_allowed(sq_on, sq_off) == false,
    "when squad_fighting_id is absent, live member squad_fighting(obj)==true must return false")
  fighting_obj_flag = false
  assert(far_ok(sq_on) == true and CM.mixed_pair_allowed(sq_on, sq_off) == true,
    "when member squad_fighting(obj)==false at 180m, far_online_participant_ok returns true")

  -- 200m with player_order_protected -> excluded (false)
  sq_on.current_action = 0
  sq_on.assigned_target_id = sm_far.id
  sq_on.gw_order_target = sm_far.id
  sq_on.gw_order_at = 150000
  sq_on.position = make_vec(200, 0, 0)
  assert(S.player_order_protected(sq_on) == true, "precondition: real sim_squad.player_order_protected is true")
  assert(far_ok(sq_on) == false and CM.mixed_pair_allowed(sq_on, sq_off) == false,
    "200m player_order_protected online squad (< 315m) must be excluded")

  -- 330m (>= 315m) stuck-online ordered squad -> allowed (true)
  sq_on.position = make_vec(330, 0, 0)
  assert(far_ok(sq_on) == true and CM.mixed_pair_allowed(sq_on, sq_off) == true,
    "330m (>= 315m) stuck-online ordered squad must be allowed into mixed offline combat")
end)

-- ============================================================================
-- 8. Config invariants (m_stalker.ltx, alife.ltx) & static checks on all 8 R28 files
-- ============================================================================
case("R28_8_configs_and_static_invariants", function()
  local function read_all(p)
    local fh = assert(io.open(p, "rb"), "cannot open " .. p)
    local s = fh:read("*a")
    fh:close()
    return s
  end

  -- m_stalker.ltx invariants
  local ms = read_all("gamedata/configs/creatures/m_stalker.ltx")
  local clgs = ms:match("\r\ncurrent_level_going_speed%s*=%s*([%d%.]+)")
  local gs = ms:match("\r\ngoing_speed%s*=%s*([%d%.]+)")
  assert(tonumber(clgs) == 1.65, "m_stalker.ltx current_level_going_speed expected 1.65, got " .. tostring(clgs))
  assert(tonumber(gs) == 3, "m_stalker.ltx going_speed expected 3, got " .. tostring(gs))

  -- alife.ltx invariants
  local al = read_all("gamedata/configs/alife.ltx")
  local sw_d = al:match("switch_distance%s*=%s*([%d%.]+)")
  local sw_f = al:match("switch_factor%s*=%s*([%d%.]+)")
  local pos_i = al:match("position_update_interval_ms%s*=%s*([%d%.]+)")
  assert(tonumber(sw_d) == 250, "alife.ltx switch_distance expected 250, got " .. tostring(sw_d))
  assert(tonumber(sw_f) == 0.25, "alife.ltx switch_factor expected 0.25, got " .. tostring(sw_f))
  assert(tonumber(pos_i) == 2000, "alife.ltx position_update_interval_ms expected 2000, got " .. tostring(pos_i))

  -- Pure CRLF, col0, and OpenXRay +2 local-slot checks across all 8 R28 files
  local specs = {
    { path = "gamedata/scripts/gw_squad_combat.script", script = true, max_ox2_file = 181, max_total = 183 },
    { path = "gamedata/scripts/xr_reach_task.script", script = true, expect_col0 = 29 },
    { path = "gamedata/scripts/xr_animpoint.script", script = true },
    { path = "gamedata/scripts/sim_squad.script", script = true },
    { path = "gamedata/scripts/sim_offline_control.script", script = true },
    { path = "gamedata/scripts/sim_combat_manager.script", script = true },
    { path = "gamedata/configs/creatures/m_stalker.ltx", script = false },
    { path = "gamedata/configs/alife.ltx", script = false },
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

    if sp.script then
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
          string.format("%s ox2_file=%d total=%d exceeds (%d/%d)", sp.path, ox2_file, total, sp.max_ox2_file, sp.max_total))
      end
    end
  end
end)

print(string.format("ALL R28 REINFORCEMENT & OFFLINE TESTS PASSED (%d/%d)", passed, passed))

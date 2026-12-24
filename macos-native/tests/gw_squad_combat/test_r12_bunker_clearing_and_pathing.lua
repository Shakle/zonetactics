-- Round 12 regression tests:
--   1. xr_reach_task.set_task_destination:
--      - same-level far target (>30m) with different game_vertex_id -> game_path (avoids 65500-node A* flood)
--      - same-level walled/indirect target (<=30m, nav_direct=false) with different gvid -> game_path
--      - same-level close+direct target (<=30m, nav_direct=true) -> level_path
--      - same game_vertex_id -> level_path + desired_position
--      - same-level check_ladder_pass wait_lv still yields on ladder before game_path
--   2. gw_squad_combat.sweep_stalled_for_hunt:
--      - returns true after 25s quiet
--      - cancel_sector_watch resets base_quiet_since so player re-order is not immediately hijacked
--      - polling gap > 45s resets base_quiet_since
--   3. FIGHT.nav.entry small-squad walled bunker breach:
--      - 2-fighter and 1-fighter squad attacking a settlement against 1 walled-off enemy at ~44m
--        with outside_working=0, #lanes=0, not sees creates g.entry (until_at=tg+42000, quick=true)
--      - outnumbered cautious non-stale squad (g.cautious=true, g.stale=false) does NOT trigger walled_no_los
--   4. FIGHT.nav.scan_doors db.level_doors filter:
--      - rejects door props on sealed walls where in_v == dvid or in_v is disconnected outdoors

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

-- ============================================================================
-- R12_1: xr_reach_task.set_task_destination game_path vs level_path
-- ============================================================================
case("R12_1_reach_task_game_path_on_far_and_walled_same_level", function()
  local T = 60000
  local calls = { path_type = {}, dest_gv = {}, dest_lv = {}, desired_pos = {}, move_type = {} }
  local npc_gvid, tgt_gvid = 2653, 2800
  local npc_pos = make_vec(78.4, 0.0, 10.5)
  local tgt_pos = make_vec(530.8, -50.3, -264.0)
  local tgt_lvid = 181658
  local nav_direct_val = false
  local wait_lv_val = nil

  local env = {
    _VERSION = _VERSION,
    assert = assert, error = error, ipairs = ipairs, pairs = pairs, next = next,
    tonumber = tonumber, tostring = tostring, type = type,
    setmetatable = setmetatable, getmetatable = getmetatable,
    math = math, string = string, table = table, debug = debug,
    MAX_U32_TYPE_SIZE = 4294967295, MAX_COUNT_ID_SIZE = 65535,
    time_global = function() return T end,
    printf = function() end,
    vector = function() return make_vec(0, 0, 0) end,
    vector_rotate_y = function(v) return make_vec(v.x, v.y, v.z) end,
    xr_actions_id = { reach_task_location = 6 },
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
    IsSquad = function() return false end,
    IsWounded = function() return false end,
    character_community = function() return "csky" end,
    game_relations = { is_factions_friends = function() return false end },
    db = { storage = {} },
    alife = function() return { object = function() return nil end } end,
    game_graph = function()
      return {
        valid_vertex_id = function(_, gv) return gv ~= nil and gv >= 1 and gv <= 5000 end,
        vertex = function() return { level_id = function() return 13 end } end,
      }
    end,
    level = {
      valid_vertex = function() return true end,
      vertex_in_direction = function() return 4294967295 end,
      object_by_id = function() return nil end,
    },
    simulation_objects = { get_sim_obj_registry = function() return { objects = {} } end },
    utils = {
      send_to_nearest_accessible_vertex = function(_, vid) calls.dest_lv[#calls.dest_lv + 1] = vid; return vid end,
      level_vertex_position = function() return make_vec(0, 0, 0) end,
    },
    gw_squad_combat = {
      approach_commander = function() return nil end,
      recent_contact = function() return false end,
      combat_active = function() return false end,
      nav_direct = function() return nav_direct_val end,
      nav_ladder_pass = function() return wait_lv_val, nil, false end,
      on_ladder_now = function() return nil end,
    },
  }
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
  local set_task_destination = assert(
    find_upvalue(env.action_reach_task_location.single_execute, "set_task_destination"),
    "set_task_destination upvalue missing"
  )

  local npc = {
    id = function() return 29054 end,
    position = function() return npc_pos end,
    level_vertex_id = function() return 36845 end,
    game_vertex_id = function() return npc_gvid end,
    set_path_type = function(_, pt) calls.path_type[#calls.path_type + 1] = pt end,
    set_dest_game_vertex_id = function(_, gv) calls.dest_gv[#calls.dest_gv + 1] = gv end,
    set_desired_position = function(_, p) calls.desired_pos[#calls.desired_pos + 1] = p or false end,
    set_movement_type = function(_, mv) calls.move_type[#calls.move_type + 1] = mv end,
    accessible = function() return true end,
  }
  local tgt = { get_location = function() return tgt_pos, tgt_lvid, tgt_gvid end }

  local function reset_calls()
    calls.path_type, calls.dest_gv, calls.dest_lv, calls.desired_pos, calls.move_type = {}, {}, {}, {}, {}
  end

  -- 1a. Same-level far target (28951: 531m away, gvid 2653 -> 2800) must use game_path
  reset_calls()
  npc_gvid, tgt_gvid = 2653, 2800
  npc_pos = make_vec(78.4, 0.0, 10.5)
  tgt_pos = make_vec(530.8, -50.3, -264.0)
  nav_direct_val = true
  local sent, lad = set_task_destination(npc, tgt, "test")
  assert(sent == nil and lad == false, "far target should return nil, false")
  assert(calls.path_type[1] == 2 and calls.dest_gv[1] == 2800 and #calls.dest_lv == 0,
    "far same-level target must use game_path(2800)")

  -- 1b. Same-level walled/indirect target (<=30m, nav_direct=false, gvid 2712 -> 2683) must use game_path
  reset_calls()
  npc_gvid, tgt_gvid = 2712, 2683
  npc_pos = make_vec(12.0, 0.0, -30.0)
  tgt_pos = make_vec(36.4, -0.5, -43.4) -- ~27.8m (within 30m)
  nav_direct_val = false
  sent, lad = set_task_destination(npc, tgt, "test")
  assert(calls.path_type[1] == 2 and calls.dest_gv[1] == 2683 and #calls.dest_lv == 0,
    "walled <=30m target with nav_direct=false must use game_path(2683)")

  -- 1c. Same-level close+direct target (<=30m, nav_direct=true) uses level_path
  reset_calls()
  npc_gvid, tgt_gvid = 2712, 2683
  npc_pos = make_vec(20.0, 0.0, -43.4)
  tgt_pos = make_vec(36.4, -0.5, -43.4) -- 16.4m
  nav_direct_val = true
  sent, lad = set_task_destination(npc, tgt, "test")
  assert(calls.path_type[1] == 1 and calls.dest_lv[1] == tgt_lvid and #calls.dest_gv == 0,
    "close+direct <=30m target must use level_path")

  -- 1d. Same gvid uses level_path + set_desired_position(pos)
  reset_calls()
  npc_gvid, tgt_gvid = 2683, 2683
  npc_pos = make_vec(30.0, -3.4, -50.0)
  tgt_pos = make_vec(36.4, -3.4, -43.4)
  sent, lad = set_task_destination(npc, tgt, "test")
  assert(calls.path_type[1] == 1 and calls.dest_lv[1] == tgt_lvid and calls.desired_pos[1] == tgt_pos,
    "same gvid target must use level_path with exact desired position")

  -- 1e. Same-level ladder_pass returning wait_lv yields on ladder before setting game_path
  reset_calls()
  npc_gvid, tgt_gvid = 2712, 2683
  wait_lv_val = 99999
  sent, lad = set_task_destination(npc, tgt, "test")
  assert(sent == 99999 and lad == true and calls.path_type[1] == 1 and #calls.dest_gv == 0,
    "active ladder wait_lv must take priority via level_path before game_path")
end)

-- ============================================================================
-- Load GW_COMBAT_FIXTURE for R12_2, R12_3, R12_4
-- ============================================================================
local orig_getenv = os.getenv
os.getenv = function(k)
  if k == "SIM_SMART_COVER" then return "1" end
  return orig_getenv(k)
end
arg = {"gamedata/scripts/gw_squad_combat.script", "gamedata/configs/ai_tweaks/gw_squad_combat.ltx"}
dofile("macos-native/tests/gw_squad_combat/sim_dynamics.lua")
os.getenv = orig_getenv

local F = assert(GW_COMBAT_FIXTURE, "GW_COMBAT_FIXTURE missing")
local M, Q = F.M, F.Q
local FIGHT = assert(find_upvalue(M.evaluator_squad_combat.evaluate, "FIGHT"), "FIGHT upvalue missing")

-- ============================================================================
-- R12_2: sweep_stalled_for_hunt resets cleanly on cancel_sector_watch & >12s gap
-- ============================================================================
case("R12_2_sweep_stalled_for_hunt_resets_after_reorder_and_gap", function()
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil)
  local sm_id = F.fresh_id()
  local sm = { id = sm_id, is_smart = true, owning_faction = "monolith", position = F.vec(0, 0), m_game_vertex_id = 1,
    props = { base = 1 }, name = function() return "rad_antenna_monolith" end }
  F.smarts[sm_id] = sm
  local sq, _ = F.squad("csky_27138", 0, -20, 2, 0, sm_id)

  local tg = F.time()
  assert(M.sweep_stalled_for_hunt(sq, sm, tg) == false, "initial poll starts timer")
  for _ = 1, 8 do
    F.advance(3000)
    M.sweep_stalled_for_hunt(sq, sm, F.time())
  end
  F.advance(2000) -- total 26s, polled every <= 3s
  assert(M.sweep_stalled_for_hunt(sq, sm, F.time()) == true, "after 25s quiet, sweep_stalled_for_hunt returns true")

  -- Player re-orders squad -> cancel_sector_watch clears quiet timer
  M.cancel_sector_watch(sq)
  assert(M.sweep_stalled_for_hunt(sq, sm, F.time()) == false,
    "immediately after cancel_sector_watch, sweep_stalled_for_hunt must return false")
  for _ = 1, 6 do
    F.advance(3000)
    assert(M.sweep_stalled_for_hunt(sq, sm, F.time()) == false,
      "before 25s after reset, must still return false")
  end
  F.advance(8000) -- total 26s since reset, gap < 12s
  assert(M.sweep_stalled_for_hunt(sq, sm, F.time()) == true,
    "after full fresh 25s quiet, returns true again")

  -- Polling gap > 45s also resets stale timer
  F.advance(46000)
  assert(M.sweep_stalled_for_hunt(sq, sm, F.time()) == false,
    "after >45s gap since last check, stale timer must reset to false")
end)

-- ============================================================================
-- R12_3: small-squad (1 or 2 fighters) walled bunker breach inside 55m settlement
-- ============================================================================
case("R12_3_small_squad_walled_bunker_breach", function()
  -- Build a walled concrete bunker around (40, 0) with ONE south doorway gap (x=36..38 at z=-6),
  -- attacker outside north-west wall ~44m away (cannot see inside, 0 outside working rifles).
  local function setup_bunker(n_attackers, make_cautious)
    F.reset(); Q.reset(); F.roofs({}); F.heights(nil)
    FIGHT.nav.doors = { cache = {}, count = 0 }
    local walls = {
      { 30,  6, 50,  6, 5 }, -- north wall (solid)
      { 30, -6, 30,  6, 5 }, -- west wall (solid)
      { 50, -6, 50,  6, 5 }, -- east wall (solid)
      { 30, -6, 35, -6, 5 }, -- south wall left of doorway
      { 39, -6, 50, -6, 5 }, -- south wall right of doorway (doorway gap x=35..39 at z=-6)
    }
    F.walls(walls)

    local sm_id = F.fresh_id()
    local sm = {
      id = sm_id, is_smart = true, owning_faction = "monolith",
      position = F.vec(40, 0), m_game_vertex_id = 1,
      props = { base = 1 },
      name = function() return "rad_antenna_monolith" end,
    }
    F.smarts[sm_id] = sm
    F.board.smarts[sm_id] = { smrt = sm, squads = {} }

    local dsq, def = F.squad("apoc_23384", 44, 0, 1, 1, sm_id)
    dsq.player_id = "monolith"
    F.board.smarts[sm_id].squads[dsq.id] = true

    local asq, att = F.squad("csky_att", 0, 0, n_attackers, 0)
    asq.assigned_target_id = sm_id
    F.board.squads = { [asq.id] = asq, [dsq.id] = dsq }
    F.squads[asq.id] = asq
    F.squads[dsq.id] = dsq

    local tg = F.time()
    local tactics_tbl = assert(find_upvalue(FIGHT.nav.entry, "tactics"), "tactics upvalue")
    -- Seed tactics memory via an earlier sighting through the south doorway (37,-8), then step back 44m behind wall
    local saved_pos = att[1].pos
    att[1].pos = vector():set(37, 0, -8)
    tactics_tbl.observe(att[1], def[1], tg, tactics_tbl.begin_decision(tg))
    att[1].pos = saved_pos
    F.advance(500)
    tg = F.time()
    local decision = tactics_tbl.begin_decision(tg)
    local g = { name = asq:name(), cautious = make_cautious and true or nil, stale = false,
      fire_at = 0, contact = tg - 5000 }
    local info = {
      targets = {}, ene_pos = {}, sees = {}, dist = {}, nearest = {},
      enemy_ids = { [def[1]:id()] = true },
    }
    for i, npc in ipairs(att) do
      info.targets[i] = def[1]
      info.ene_pos[i] = vector():set(def[1]:position())
      info.sees[i] = false
      info.dist[i] = npc:position():distance_to(def[1]:position())
      info.nearest[i] = info.dist[i]
    end
    local ctx = {
      entry_home = sm,
      squad = asq,
      nearby = att,
      allies = #att,
      joint_power = make_cautious and 5 or 40,
      enemy_power = 20,
      local_threats = 1,
      enemies = 1,
      decision = decision,
    }
    return g, att, def[1], info, tg, ctx, tactics_tbl, decision
  end

  -- 3a. 2-fighter squad at 44m with walled-off lone defender initiates breach with 42s window
  do
    local g, att, foe, info, tg, ctx = setup_bunker(2, false)
    assert(att[1]:see(foe) == false, "walled enemy must not be visible")
    local ok = FIGHT.nav.entry(g, att, info, tg, ctx)
    assert(ok == true and g.entry ~= nil, "2-fighter squad at 44m against walled bunker defender must breach")
    assert(g.entry.until_at - tg == 42000, "walled breach entry must grant 42000ms detour window, got " .. tostring(g.entry.until_at - tg))
    assert(g.entry.quick == true, "walled breach entry must set quick=true")
  end

  -- 3b. 1-fighter survivor at 44m also initiates walled breach (no companion required)
  do
    local g, att, foe, info, tg, ctx = setup_bunker(1, false)
    local _ = foe
    local ok = FIGHT.nav.entry(g, att, info, tg, ctx)
    assert(ok == true and g.entry ~= nil, "lone fighter assaulting walled bunker at 44m must breach")
  end

  -- 3c. Outnumbered cautious squad (g.cautious=true, g.stale=false) must NOT trigger walled_no_los
  do
    local g, att, foe, info, tg, ctx = setup_bunker(2, true)
    local _ = foe
    local ok = FIGHT.nav.entry(g, att, info, tg, ctx)
    assert(ok == false and g.entry == nil, "cautious non-stale squad must not blind-breach via walled_no_los")
  end
  F.board.squads = nil
end)

-- ============================================================================
-- R12_4: FIGHT.nav.scan_doors rejects db.level_doors props on sealed walls
-- ============================================================================
case("R12_4_scan_doors_rejects_sealed_wall_prop", function()
  F.reset(); Q.reset(); F.roofs({}); F.heights(nil)
  FIGHT.nav.doors = { cache = {}, count = 0 }
  -- Completely enclosed 4-wall sealed room around focus (35, 0) with wall at x=37.3.
  F.walls({
    { 30, -6, 37.3, -6, 5 },
    { 30,  6, 37.3,  6, 5 },
    { 30, -6, 30,    6, 5 },
    { 37.3, -6, 37.3, 6, 5 },
  })
  -- Prop door placed on the outer face of the sealed east wall (38.0, 0) facing focus (35, 0):
  -- inward probe hits wall x=37.3 at dvid=(38,0) so in_v == dvid -> rejected by scan_doors!
  db.level_doors = {
    [9001] = vector():set(38.0, 0, 0),
  }
  local sq, men = F.squad("scanner", 25, 0, 1, 0)
  local _ = sq
  local rec = FIGHT.nav.scan_doors(men[1], vector():set(35, 0, 0), F.time())
  assert(rec ~= nil, "scan_doors returns table")
  for _, e in ipairs(rec.entries) do
    assert(e.door_pos:distance_to_sqr(vector():set(38.0, 0, 0)) >= 2.0 ^ 2,
      "sealed wall db.level_doors prop at (38,0) must be rejected, got entry at " ..
      string.format("(%.1f,%.1f)", e.door_pos.x, e.door_pos.z))
  end
  db.level_doors = nil
end)

if failed > 0 then
  error(string.format("Round 12 tests: %d passed, %d failed", passed, failed))
end
print(string.format("ALL PASSED (%d cases)", passed))

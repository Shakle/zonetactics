-- Comprehensive regression tests for Issue #1: stalkers on ladders (climbing OR descending)
-- MUST ALWAYS finish clearing the entire ladder and step clear of the ladder exit without
-- stopping mid-ladder and plugging it.
--
-- Covers:
--   Group 1: gw_squad_combat mid-descent completion, never-stop invariants, exit clearance,
--            emergency exit fallback, memo/diagonal detection, and multi-tick squad descent
--   Group 2: All 6 external GOAP / march guards (rx_ff, xr_help_wounded, xrs_kill_wounded,
--            post_combat_idle, xr_danger, xr_reach_task): on-ladder vs off-ladder & mock safety
--   Group 3: OpenXRay +2 compile & top-level local count limits for all 7 modified scripts
--
-- Usage:
--   SIM_SMART_COVER=1 /opt/homebrew/bin/luajit macos-native/tests/gw_squad_combat/test_ladder_completion.lua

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
local M, Q, V = F.M, F.Q, F.vec

local function get_upval(fn, target)
  for i = 1, 90 do
    local name, val = debug.getupvalue(fn, i)
    if not name then break end
    if name == target then return val end
  end
  return nil
end

local FIGHT = assert(get_upval(M.evaluator_squad_combat.evaluate, "FIGHT"), "FIGHT upvalue missing")
local ROLES = assert(get_upval(M.get_role, "roles"), "roles upvalue missing")
local HIT_AT = assert(get_upval(M.evaluator_squad_combat.evaluate, "hit_at"), "hit_at upvalue missing")

local STAND_STATES = {
  idle = true,
  threat = true,
  threat_na = true,
  threat_fire = true,
  threat_sniper_fire = true,
  hide = true,
  hide_na = true,
  hide_fire = true,
  hide_sniper_fire = true,
  smartcover = true,
}

local passed, serial = 0, 100000
local function case(name, fn)
  F.reset(); Q.reset(); F.routes(nil); F.walls({})
  if F.water then F.water({}) end
  if F.roofs then F.roofs({}) end
  F.path_around(false); F.heights(nil); F.native_rays(false)
  _G.gw_zombied = nil
  serial = serial + 2000
  local ok, err = pcall(fn, serial)
  _G.gw_zombied = nil
  assert(ok, name .. " FAILED: " .. tostring(err))
  passed = passed + 1
  print("PASS " .. name)
end

local function vid_at(x, z)
  return (math.floor(x + 0.5) + 5000) * 10000 + (math.floor(z + 0.5) + 5000)
end

-- Build a clean vertical ladder between ground (y=0, z=10) and roof (y=4, z=12)
-- with rung at (x, y=2, z=11), open ground at z <= 10, open roof at z >= 12.
local function build_vertical_ladder(x)
  F.walls({
    { x - 12, 11.4, x - 0.6, 11.4, 6 },
    { x + 0.4, 11.4, x + 12, 11.4, 6 },
    { x - 0.6, 9.4, x - 0.6, 11.4, 6 },
    { x + 0.4, 9.4, x + 0.4, 11.4, 6 },
  })
  F.heights(function(px, pz)
    if pz >= 11.5 then return 4.0 end
    if math.abs(px - x) <= 0.5 and pz >= 10.5 then return 2.0 end
    return 0.0
  end)
  F.routes({ x - 12, x + 12, 2, 20 })
  F.native_rays(true)
  local foot_vid = vid_at(x, 10)
  local rung_vid = vid_at(x, 11)
  local head_vid = vid_at(x, 12)
  local roof_vid = vid_at(x, 14)
  local ground_vid = vid_at(x, 7)
  local lk = FIGHT.nav.ladder(rung_vid) or FIGHT.nav.ladder(foot_vid)
  assert(lk, "vertical ladder zone must be discovered")
  local zone = FIGHT.nav.ladder_zone(lk)
  assert(zone, "vertical ladder zone table must exist")
  return {
    x = x, foot = foot_vid, rung = rung_vid, head = head_vid,
    roof = roof_vid, ground = ground_vid, key = lk, zone = zone,
  }
end

local function assert_not_standing(npc, ctx)
  assert(npc.state ~= nil and not STAND_STATES[npc.state],
    string.format("%s: NPC must NOT stop/stand on ladder (state=%s)", ctx, tostring(npc.state)))
end

--==================================================================================================
-- GROUP 1: gw_squad_combat mid-descent completion & never-stop invariants
--==================================================================================================

case("1A_combat_ends_enemy_dies_mid_descent_finishes_ladder_and_clears_exit", function(x)
  local L = build_vertical_ladder(x)
  local _, men = F.squad("lad_end", x, 7, 1)
  local _, foes = F.enemies(x, 3, 1)
  local npc, foe = men[1], foes[1]
  F.engage(men, foes)

  local tg = F.time()
  local sc = F.scheme(npc)
  local st = sc.st
  npc.pos = vector():set(x, 2.0, 11.0)
  st.active = true
  st.vid = L.ground
  st.anchor = L.ground
  st.ladder_dir = -1
  st.ladder_since = tg - 1000
  st.ladder_last_key = L.zone.id
  st.ladder_retreat_key = L.zone.id
  ROLES[npc:id()] = { role = "move", anchor = L.ground, target_id = foe:id(), expire = tg + 6000 }
  assert(FIGHT.nav.on_ladder_now(npc) ~= nil, "setup: NPC must be detected on ladder")

  -- Enemy dies and role is wiped mid-descent!
  foe.dead = true
  npc.enemy = nil
  ROLES[npc:id()] = nil

  -- 1) Evaluator MUST keep combat active (ladder_clear_mode) while mid-ladder
  assert(sc.ev:evaluate() == true, "evaluator must stay true mid-descent when enemy dies / role drops")
  assert(st.ladder_clear_mode == true, "evaluator must arm st.ladder_clear_mode")
  sc.act:execute()
  assert(npc.state == "assault", "execute must drive assault down ladder (got " .. tostring(npc.state) .. ")")
  assert(npc.dest and utils.level_vertex_position(npc.dest).y <= L.zone.low_y + 0.5,
    "descender must keep descending to ground floor exit, not reverse up")

  -- 2) NPC steps off rung/foot cell onto the exit lip (z=9.2 -> vid z=9, 0.8m from foot base z=10, < 1.35m)
  F.advance(250)
  npc.pos = vector():set(x, 0.0, 9.2)
  assert(FIGHT.nav.on_ladder_now(npc) == nil, "setup: NPC physically stepped off rungs onto lip")
  assert(sc.ev:evaluate() == true, "evaluator must stay true on exit lip until >= 1.35m clear")
  sc.act:execute()
  assert(npc.state == "assault", "execute must continue stepping clear of ladder foot lip (got " .. tostring(npc.state) .. ")")
  local dest_pos = utils.level_vertex_position(npc.dest)
  local foot_pos = utils.level_vertex_position(L.foot)
  local dx, dz = dest_pos.x - foot_pos.x, dest_pos.z - foot_pos.z
  assert(dx * dx + dz * dz >= 1.35 ^ 2, "post-exit destination must be >= 1.35m clear of foot exit")

  -- 3) NPC steps clear (>= 1.35m away from foot at z=8.0) -> clean release!
  F.advance(250)
  npc.pos = vector():set(x, 0.0, 8.0)
  assert(sc.ev:evaluate() == false, "evaluator must release cleanly once >= 1.35m clear of ladder exit")
  assert(st.ladder_clear_mode == nil, "ladder_clear_mode must clear after exit clearance")
end)

case("1B_role_expiry_free_cqb_surge_never_drop_mid_descent", function(x)
  local L = build_vertical_ladder(x)
  local _, men = F.squad("lad_abort", x, 7, 1)
  local _, foes = F.enemies(x, 9, 1)
  local npc, foe = men[1], foes[1]
  F.engage(men, foes)

  local sc = F.scheme(npc)
  local st = sc.st
  local function arm_mid_ladder()
    local tg = F.time()
    npc.pos = vector():set(x, 2.0, 11.0)
    npc.enemy = foe
    foe.dead = false
    foe.pos = vector():set(x, 0.0, 9.8) -- < 2.4m horizontal!
    st.active = true
    st.ladder_dir = -1
    st.ladder_since = tg - 500
    st.ladder_last_key = L.zone.id
    st.ladder_retreat_key = L.zone.id
    st.ladder_clear_mode = nil
    st.ladder_exit_base = nil
    st.ladder_exit_vid = nil
    st.ladder_exit_until = nil
  end

  -- (1) Role expired mid-descent
  arm_mid_ladder()
  ROLES[npc:id()] = { role = "move", anchor = L.ground, target_id = foe:id(), expire = F.time() - 50 }
  assert(sc.ev:evaluate() == true, "expired role must NOT abort evaluator mid-ladder")

  -- (2) Role flipped to "free" mid-descent
  arm_mid_ladder()
  ROLES[npc:id()] = { role = "free", anchor = L.ground, target_id = foe:id(), expire = F.time() + 5000 }
  assert(sc.ev:evaluate() == true, "role=='free' must NOT abort evaluator mid-ladder")

  -- (3) CQB close enemy (< 2.4m) mid-descent -> must NOT hand off to native combat on rungs
  arm_mid_ladder()
  ROLES[npc:id()] = { role = "move", anchor = L.ground, target_id = foe:id(), expire = F.time() + 5000 }
  assert(sc.ev:evaluate() == true, "CQB <2.4m enemy must NOT abort evaluator mid-ladder")

  -- (4) Surge started mid-descent -> must finish clearing ladder first
  local orig_surge = _G.surge_manager
  local sm_mod = get_upval(M.evaluator_squad_combat.evaluate, "FIGHT")
  assert(sm_mod ~= nil)
  local env_m = getfenv(M.evaluator_squad_combat.evaluate)
  local old_sm = env_m.surge_manager
  env_m.surge_manager = { is_started = function() return true end }
  local ok_s, err_s = pcall(function()
    arm_mid_ladder()
    ROLES[npc:id()] = { role = "move", anchor = L.ground, target_id = foe:id(), expire = F.time() + 5000 }
    assert(sc.ev:evaluate() == true, "surge_started must NOT dump NPC mid-ladder onto rungs")
  end)
  env_m.surge_manager = old_sm
  _G.surge_manager = orig_surge
  assert(ok_s, err_s)

  -- (5) Once clear of ladder (>= 1.35m from foot), role=='free' releases normally
  F.advance(250)
  npc.pos = vector():set(x, 0.0, 7.5)
  st.ladder_clear_mode = nil
  st.ladder_last_key = nil
  st.ladder_exit_base = nil
  st.ladder_exit_vid = nil
  st.ladder_exit_until = nil
  ROLES[npc:id()] = { role = "free", anchor = L.ground, target_id = foe:id(), expire = F.time() + 5000 }
  assert(sc.ev:evaluate() == false, "off ladder and clear of exit, role=='free' must release normally")
end)

case("1C_transit_lim_timeout_never_falls_through_on_ladder", function(x)
  local L = build_vertical_ladder(x)
  local _, men = F.squad("lad_tlim", x, 7, 1)
  local _, foes = F.enemies(x, 2, 1)
  local npc, foe = men[1], foes[1]
  F.engage(men, foes)

  local tg = F.time()
  local sc = F.scheme(npc)
  local st = sc.st
  npc.pos = vector():set(x, 2.0, 11.0)
  npc.ammo[1] = 0 -- empty mag to catch any reload fallthrough!
  HIT_AT[npc:id()] = tg -- just hit to catch any on_hit/take_cover fallthrough!
  st.active = true
  st.vid = L.ground
  st.anchor = L.ground
  st.ladder_dir = -1
  st.ladder_retreat_key = L.zone.id
  st.ladder_since = tg - 25000 -- exceeds transit_lim!
  st.nav_trail = nil
  ROLES[npc:id()] = { role = "move", anchor = L.ground, target_id = foe:id(), expire = tg + 6000 }

  sc.act:execute()
  assert_not_standing(npc, "transit_lim timeout")
  assert(npc.state == "assault", "transit_lim timeout must keep moving in assault, got " .. tostring(npc.state))
  assert(st.ladder_dir == 1, "transit_lim timeout while descending must flip ladder_dir to +1 (up)")
  assert(st.ladder_since == tg, "transit_lim timeout must reset ladder_since instead of falling through")
  assert(FIGHT.nav.ladders.jammed and FIGHT.nav.ladders.jammed[L.zone.id .. ":dn"] ~= nil,
    "transit_lim timeout must mark failing direction :dn jammed")
  assert(st.vid ~= nil and not FIGHT.nav.ladder(st.vid) and not (FIGHT.nav.ladders.zone_cells and FIGHT.nav.ladders.zone_cells[st.vid]),
    "transit_lim timeout must pick an off-ladder exit vertex")
end)

case("1D_emergency_off_ladder_rescues_when_all_exits_bad_or_claimed", function(x)
  local L = build_vertical_ladder(x)
  local _, men = F.squad("lad_emg", x, 7, 1)
  local _, foes = F.enemies(x, 2, 1)
  local npc, foe = men[1], foes[1]
  F.engage(men, foes)

  local tg = F.time()
  local sc = F.scheme(npc)
  local st = sc.st
  npc.pos = vector():set(x, 2.0, 11.0)
  npc.ammo[1] = 0
  HIT_AT[npc:id()] = tg
  st.active = true
  st.anchor = L.ground
  st.vid = nil
  st.ladder_dir = -1
  st.ladder_retreat_key = L.zone.id
  st.ladder_since = tg - 500
  st.bad = {}
  -- Poison every ground and roof vertex around the ladder in BOTH st.bad AND db.used_level_vertex_ids
  for gx = x - 10, x + 10 do
    for gz = 2, 20 do
      local v = vid_at(gx, gz)
      st.bad[v] = tg + 30000
      F.db.used_level_vertex_ids[v] = 99999
    end
  end
  ROLES[npc:id()] = { role = "move", anchor = L.ground, target_id = foe:id(), expire = tg + 6000 }

  assert(FIGHT.nav.off_ladder(npc, L.zone.id, L.zone.low_y - 2, nil, st.bad) == nil,
    "setup: normal off_ladder must return nil when all exits are bad & claimed")
  local emg = FIGHT.nav.emergency_off_ladder(npc, L.zone.id, L.zone.low_y - 2)
  assert(emg ~= nil and not FIGHT.nav.ladder(emg) and not (FIGHT.nav.ladders.zone_cells and FIGHT.nav.ladders.zone_cells[emg]),
    "emergency_off_ladder must find an accessible non-ladder exit ignoring st.bad & used_level_vertex_ids")

  sc.act:execute()
  assert_not_standing(npc, "emergency_off_ladder")
  assert(npc.state == "assault", "execute must drive assault via emergency_off_ladder, got " .. tostring(npc.state))
  assert(st.vid ~= nil and not FIGHT.nav.ladder(st.vid), "execute must assign rescued off-ladder st.vid")
end)

case("1E_mid_descent_anchor_shift_preserves_downward_dir_and_bottom_retry", function(x)
  local L = build_vertical_ladder(x)
  local _, men = F.squad("lad_dir", x, 7, 2)
  local _, foes = F.enemies(x, 2, 1)
  local npc, blocker, foe = men[1], men[2], foes[1]
  F.engage(men, foes)

  local tg = F.time()
  local sc = F.scheme(npc)
  local st = sc.st
  -- Part 1: Descending from y=2.8 (> mid_y = 2.0!) when role anchor recalculates to roof!
  npc.pos = vector():set(x, 2.8, 11.0)
  blocker.pos = vector():set(x + 8, 0.0, 5.0)
  st.active = true
  st.vid = L.ground
  st.anchor = L.ground
  st.anchor_role = "move"
  st.ladder_dir = -1
  st.ladder_retreat_key = L.zone.id
  st.ladder_since = tg - 500
  ROLES[npc:id()] = { role = "hold", anchor = L.roof, target_id = foe:id(), expire = tg + 6000 }

  sc.act:execute()
  assert(st.ladder_dir == -1, "mid-descent anchor shift to roof must NOT flip committed ladder_dir=-1")
  assert(st.vid == L.ground, "mid-descent anchor shift to roof must keep ground st.vid (got " .. tostring(st.vid) .. ")")
  assert(npc.state == "assault", "must keep descending in assault")

  -- Part 2: Symmetric first-stall bottom-exit retry (st.ladder_bot_retry) + clear_ladder_exit nudge
  blocker.pos = vector():set(x, 0.0, 9.8) -- standing right on bottom exit!
  blocker.movement_type = function() return (move and move.stand) or 2 end
  F.scheme(blocker).st.at_cover = true
  ROLES[blocker:id()] = { role = "hold", anchor = L.foot, target_id = foe:id(), expire = tg + 8000 }

  F.advance(4000) -- > 3200ms since ladder_since
  tg = F.time()
  npc.pos = vector():set(x, 0.8, 10.6) -- near bottom (<= low_y + 1.2)
  assert(FIGHT.nav.on_ladder_now(npc) ~= nil, "setup: NPC must still be on ladder near bottom")
  -- Simulate stall > 1800ms on vertical ladder
  st.nav_trail = {
    dest = st.vid, seen = { [npc:level_vertex_id()] = true },
    pos = vector():set(x, 0.8, 10.6), pos_at = tg - 2500,
    win_pos = vector():set(x, 0.8, 10.6), win_at = tg - 2500,
    at = tg - 2500, last = tg - 200,
  }
  sc.act:execute()
  assert(st.ladder_bot_retry ~= nil, "first bottom-exit stall must arm symmetric st.ladder_bot_retry")
  assert(st.ladder_dir == -1, "first bottom-exit retry must keep descending (ladder_dir == -1)")
  assert(not (FIGHT.nav.ladders.jammed and FIGHT.nav.ladders.jammed[L.zone.id .. ":dn"]),
    "first bottom-exit retry must NOT immediately jam :dn")
  assert(ROLES[blocker:id()].yield_lane ~= nil or (FIGHT.nav.yield_requests and FIGHT.nav.yield_requests[blocker:id()] ~= nil),
    "bottom-exit stall must nudge standing ally at ladder foot via clear_ladder_exit")

  -- Part 3: Second stall after retry -> jams :dn and retreats up cleanly in assault
  F.advance(2500)
  tg = F.time()
  st.nav_trail = {
    dest = st.vid, seen = { [npc:level_vertex_id()] = true },
    pos = vector():set(x, 0.8, 10.6), pos_at = tg - 2500,
    win_pos = vector():set(x, 0.8, 10.6), win_at = tg - 2500,
    at = tg - 2500, last = tg - 200,
  }
  sc.act:execute()
  assert(FIGHT.nav.ladders.jammed and FIGHT.nav.ladders.jammed[L.zone.id .. ":dn"] ~= nil,
    "second bottom-exit stall must mark :dn jammed")
  assert(st.ladder_dir == 1 and st.ladder_retreat_y ~= nil,
    "second bottom-exit stall must flip ladder_dir to +1 and retreat upward")
  assert(npc.state == "assault", "retreat upward must remain in assault")
end)

case("1F_sub_actions_and_finalize_never_stand_on_ladder", function(x)
  local L = build_vertical_ladder(x)
  local _, men = F.squad("lad_sub", x, 7, 1)
  local _, foes = F.enemies(x, 2, 1)
  local npc, foe = men[1], foes[1]
  F.engage(men, foes)

  local sc = F.scheme(npc)
  local st = sc.st
  local function put_mid_ladder()
    local tg = F.time()
    npc.pos = vector():set(x, 2.0, 11.0)
    npc.ammo[1] = 0 -- force reload check if unguarded!
    npc.state = nil
    st.active = true
    st.ladder_dir = -1
    st.ladder_since = tg - 500
    st.ladder_last_key = L.zone.id
    st.ladder_retreat_key = L.zone.id
    st.ladder_clear_mode = nil
    st.vid = L.ground
    return tg
  end

  -- 1) execute_finish when target dies mid-descent -> switches to ladder_clear_mode assault
  local tg = put_mid_ladder()
  foe.dead = true
  ROLES[npc:id()] = { role = "finish", anchor = L.ground, target_id = foe:id(), finish_goal = L.ground, expire = tg + 6000 }
  sc.act:execute()
  assert(npc.state == "assault", "execute_finish stop mid-ladder must drive assault, got " .. tostring(npc.state))
  assert(st.ladder_clear_mode == true, "execute_finish stop mid-ladder must arm ladder_clear_mode")

  -- 2) execute_sweep when timed out / arrived mid-descent -> assault off ladder
  foe.dead = false
  tg = put_mid_ladder()
  ROLES[npc:id()] = {
    role = "sweep", anchor = L.rung, target_id = foe:id(),
    sweep_goal = L.rung, sweep_until = tg - 1, expire = tg + 6000,
  }
  sc.act:execute()
  assert(npc.state == "assault", "execute_sweep stop mid-ladder must drive assault, got " .. tostring(npc.state))

  -- 3) execute_watch mid-descent with empty mag -> must NOT reload/stand on rungs!
  tg = put_mid_ladder()
  ROLES[npc:id()] = {
    role = "watch", anchor = L.rung, target_id = foe:id(),
    watch_pos = vector():set(x, 0, 2), watch_until = tg + 5000, expire = tg + 6000,
  }
  sc.act:execute()
  assert(npc.state == "assault", "execute_watch mid-ladder must move off ladder in assault (got " .. tostring(npc.state) .. ")")
  assert(npc.dest ~= npc:level_vertex_id(), "execute_watch mid-ladder must NOT set_dest_level_vertex_id(lvid)")

  -- 4) yield_unknown_target (enemy nil mid-descent) -> ladder_clear_mode assault
  tg = put_mid_ladder()
  npc.enemy = nil
  foe.dead = true
  ROLES[npc:id()] = { role = "move", anchor = L.ground, target_id = foe:id(), expire = tg + 6000 }
  sc.act:execute()
  assert(npc.state == "assault", "yield_unknown_target mid-ladder must drive assault, got " .. tostring(npc.state))
  assert(st.ladder_clear_mode == true, "yield_unknown_target mid-ladder must arm ladder_clear_mode")

  -- 5) move_to_cover when ladder_pass returns blocked OR wait == lvid -> never threat_na!
  foe.dead = false
  npc.enemy = foe
  tg = put_mid_ladder()
  ROLES[npc:id()] = { role = "move", anchor = L.ground, target_id = foe:id(), expire = tg + 6000 }
  local orig_lp = FIGHT.nav.ladder_pass
  FIGHT.nav.ladder_pass = function() return nil, nil, true end
  local ok_b, err_b = pcall(function()
    sc.act:move_to_cover(npc, ROLES[npc:id()], foe, true, foe:position(), tg)
    assert(npc.state == "assault", "move_to_cover blocked on ladder must drive assault, got " .. tostring(npc.state))
  end)
  FIGHT.nav.ladder_pass = function() return npc:level_vertex_id(), utils.level_vertex_position(L.foot), false end
  local ok_w, err_w = pcall(function()
    npc.state = nil
    sc.act:move_to_cover(npc, ROLES[npc:id()], foe, true, foe:position(), tg)
    assert(npc.state == "assault", "move_to_cover wait==lvid on ladder must drive assault, got " .. tostring(npc.state))
  end)
  FIGHT.nav.ladder_pass = orig_lp
  assert(ok_b, err_b); assert(ok_w, err_w)

  -- 6) execute_entry mid-ladder (cancelled AND active with empty mag) -> never reloads or stops on rungs
  tg = put_mid_ladder()
  local sq_ent = get_object_squad(npc)
  local ent_invalid = {
    vid = L.ground, stage_vid = L.rung, staged = false, started = false, done = false,
    until_at = tg - 1, squad = sq_ent and sq_ent.id, order = sq_ent and sq_ent.assigned_target_id,
    center = utils.level_vertex_position(L.foot), door_pos = utils.level_vertex_position(L.foot),
  }
  ROLES[npc:id()] = { role = "move", anchor = L.ground, target_id = foe:id(), entry = ent_invalid, expire = tg + 6000 }
  sc.act:execute()
  assert(npc.state == "assault", "execute_entry cancelled mid-ladder must fall into ladder assault, got " .. tostring(npc.state))
  tg = put_mid_ladder()
  local ent_valid = {
    vid = L.ground, stage_vid = L.ground, staged = true, started = true, done = false,
    until_at = tg + 6000, squad = sq_ent and sq_ent.id, order = sq_ent and sq_ent.assigned_target_id,
    center = utils.level_vertex_position(L.foot), door_pos = utils.level_vertex_position(L.foot),
  }
  ROLES[npc:id()] = { role = "move", anchor = L.ground, target_id = foe:id(), entry = ent_valid, expire = tg + 6000 }
  sc.act:execute()
  assert(npc.state == "assault", "execute_entry active mid-ladder with empty mag must stay in assault, got " .. tostring(npc.state))

  -- 7) finalize() when preempted mid-ladder -> NEVER calls idle/stand, drives off-ladder assault
  tg = put_mid_ladder()
  npc.dest = nil
  sc.act:finalize()
  assert(npc.state == "assault", "finalize() mid-ladder must set assault, NOT idle (got " .. tostring(npc.state) .. ")")
  assert(npc.dest ~= nil and npc.dest ~= npc:level_vertex_id(),
    "finalize() mid-ladder must assign an off-ladder destination")
end)

case("1G_post_exit_clearance_memo_diagonal_unregistered_and_multi_nudge", function(x)
  local L = build_vertical_ladder(x)
  local _, men = F.squad("lad_clr", x, 7, 4)
  local _, foes = F.enemies(x, 2, 1)
  local descender, follower, b1, b2 = men[1], men[2], men[3], men[4]
  local foe = foes[1]
  F.engage(men, foes)

  local tg = F.time()
  local sc = F.scheme(descender)
  local st = sc.st

  -- 1) Post-exit clearance resists hit, empty mag, and visible close enemy until >= 1.35m clear
  descender.pos = vector():set(x, 2.0, 11.0)
  st.active = true
  st.vid = L.ground
  st.anchor = L.ground
  st.ladder_dir = -1
  st.ladder_since = tg - 800
  st.ladder_retreat_key = L.zone.id
  st.ladder_last_key = L.zone.id
  ROLES[descender:id()] = { role = "move", anchor = L.ground, target_id = foe:id(), expire = tg + 8000 }
  sc.act:execute() -- records ladder_exit_base & ladder_last_key

  F.advance(250)
  tg = F.time()
  descender.pos = vector():set(x, 0.0, 9.2) -- vid z=9, 0.8m from foot base (z=10), off rungs!
  descender.ammo[1] = 0 -- empty mag!
  HIT_AT[descender:id()] = tg -- taking hit!
  foe.pos = vector():set(x, 0.0, 4.0) -- visible enemy 5.6m away!
  sc.act:execute()
  assert(descender.state == "assault",
    "post-exit lip (<1.35m) must keep stepping clear in assault despite hit/empty mag (got " .. tostring(descender.state) .. ")")
  assert(st.ladder_exit_vid ~= nil, "arm_ladder_exit must assign ladder_exit_vid")

  -- Once >= 1.35m clear (z=8.2), exit clearance completes and normal combat resumes
  F.advance(250)
  descender.pos = vector():set(x, 0.0, 8.2)
  descender.ammo[1] = 30
  sc.act:execute()
  assert(st.ladder_exit_vid == nil and st.ladder_exit_base == nil,
    "post-exit clearance must release immediately once >= 1.35m from exit base")

  -- 2) on_ladder_now same-tg memo invalidates on lvid/pos.y change within the SAME tg!
  F.advance(50)
  descender.pos = vector():set(x, 2.0, 11.0)
  assert(FIGHT.nav.on_ladder_now(descender) ~= nil, "memo: on ladder at (x, 2.0, 11.0)")
  descender.pos = vector():set(x, 0.0, 6.0) -- same tg, moved far off ladder!
  assert(FIGHT.nav.on_ladder_now(descender) == nil, "memo must invalidate immediately when lvid/pos.y changes within same tg")

  -- 3) Diagonal neighbor fallback catches mid-descent NPC slightly diagonal from rung with |py - vpos.y| > 0.55
  -- Create a pure ground cell diagonally adjacent to rung (x+1, z=10) at y=0, while NPC is physically at y=1.5
  F.advance(50)
  descender.pos = vector():set(x + 1.0, 1.5, 10.0) -- lvid=(x+1,10) has vpos.y=0, |1.5-0|=1.5 > 0.55, diag neighbor (x,11) is rung!
  -- Temporarily remove the side wall separating (x+1,10) from (x,11) so diagonal ray/vertex_in_direction reaches rung
  F.walls({})
  assert(FIGHT.nav.on_ladder_now(descender) ~= nil,
    "on_ladder_now diagonal fallback must detect mid-descent NPC offset diagonally from rung when |py-vpos.y| > 0.55")

  -- 4) ladder_pass unregistered climber scan uses on_ladder_now (even when lvid flipped to floor cell!)
  F.advance(50)
  tg = F.time()
  FIGHT.nav.ladders.busy = {}
  FIGHT.nav.ladders.own = {}
  -- Descender's lvid is foot (z=10, y=0) but physically mid-air at y=1.5 -> on_ladder_now ~= nil!
  descender.pos = vector():set(x, 1.5, 10.0)
  assert(FIGHT.nav.on_ladder_now(descender) ~= nil, "setup: mid-air climber on foot lvid must trigger on_ladder_now")
  follower.pos = vector():set(x, 0.0, 8.0)
  local w_unreg = FIGHT.nav.ladder_pass(follower, L.roof, tg)
  assert(w_unreg ~= nil, "ladder_pass unregistered scan must detect mid-descent climber via on_ladder_now")

  -- 5) clear_ladder_exit nudges MULTIPLE (2+) standing allies at bottom exit (including flat on exit cell)
  b1.pos = vector():set(x, 0.0, 10.0) -- flat on exit cell
  b2.pos = vector():set(x + 0.8, 0.0, 9.2) -- standing 1.1m beside exit
  b1.movement_type = function() return (move and move.stand) or 2 end
  b2.movement_type = function() return (move and move.stand) or 2 end
  ROLES[b1:id()] = { role = "hold", anchor = L.foot, target_id = foe:id(), expire = tg + 6000 }
  ROLES[b2:id()] = { role = "hold", anchor = L.foot, target_id = foe:id(), expire = tg + 6000 }
  FIGHT.nav.clear_ladder_exit(descender, L.zone, L.ground, tg)
  local nudged = 0
  for _, ally in ipairs({ b1, b2 }) do
    if ROLES[ally:id()].yield_lane ~= nil or (FIGHT.nav.yield_requests and FIGHT.nav.yield_requests[ally:id()] ~= nil) then
      nudged = nudged + 1
    end
  end
  assert(nudged == 2, "clear_ladder_exit must nudge multiple standing allies at ladder exit (nudged=" .. nudged .. ")")
end)

case("1H_multitick_squad_descent_with_mid_descent_combat_end_zero_plugs", function(x)
  local L = build_vertical_ladder(x)
  local _, men = F.squad("lad_sim", x, 14, 2)
  local _, foes = F.enemies(x, 3, 1)
  local lead, mate, foe = men[1], men[2], foes[1]
  lead.pos = vector():set(x, 4.0, 12.2)
  mate.pos = vector():set(x, 4.0, 13.8)
  F.engage(men, foes)

  local tg = F.time()
  local sc1 = F.scheme(lead)
  sc1.st.active = true
  sc1.st.vid = L.ground
  sc1.st.anchor = L.ground
  sc1.st.ladder_dir = -1
  sc1.st.ladder_since = tg
  sc1.st.ladder_retreat_key = L.zone.id
  sc1.st.ladder_last_key = L.zone.id
  ROLES[lead:id()] = { role = "move", anchor = L.ground, target_id = foe:id(), expire = tg + 15000 }
  ROLES[mate:id()] = { role = "move", anchor = L.ground, target_id = foe:id(), expire = tg + 15000 }

  -- Tick lead onto mid-ladder (z=11, y=2), then kill enemy and drop roles mid-descent!
  lead.pos = vector():set(x, 2.0, 11.0)
  foe.dead = true
  lead.enemy = nil
  mate.enemy = nil
  ROLES[lead:id()] = nil
  ROLES[mate:id()] = nil

  local froze_on_ladder = false
  local cleared_exit = false
  local foot_pos = utils.level_vertex_position(L.foot)
  for step = 1, 20 do
    F.advance(250)
    local active = sc1.ev:evaluate()
    if active then
      sc1.act:execute()
    end
    local on_lad = FIGHT.nav.on_ladder_now(lead) ~= nil
    if on_lad and (not active or STAND_STATES[lead.state]) then
      froze_on_ladder = true
      break
    end
    -- Advance lead physically toward lead.dest at assault speed (2.4 m/s * 0.25s = 0.6m)
    if active and lead.dest and lead.state == "assault" then
      local dp = utils.level_vertex_position(lead.dest)
      local dx, dz = dp.x - lead.pos.x, dp.z - lead.pos.z
      local dist = math.sqrt(dx * dx + dz * dz)
      if dist > 0.05 then
        local mv = math.min(dist, 0.6)
        local nx = lead.pos.x + (dx / dist) * mv
        local nz = lead.pos.z + (dz / dist) * mv
        local ny = (nz >= 11.5) and 4.0 or ((math.abs(nx - x) <= 0.5 and nz >= 10.5) and 2.0 or 0.0)
        lead.pos = vector():set(nx, ny, nz)
      end
    end
    local fdx, fdz = lead.pos.x - foot_pos.x, lead.pos.z - foot_pos.z
    if not on_lad and lead.pos.y <= 0.5 and (fdx * fdx + fdz * fdz) >= 1.35 ^ 2 and not sc1.ev:evaluate() then
      cleared_exit = true
      break
    end
  end
  assert(not froze_on_ladder, "stalker must NEVER freeze or stop on ladder rungs after combat ends mid-descent")
  assert(cleared_exit,
    string.format("stalker must descend completely and step >=1.35m clear of ladder foot (final pos=%.1f,%.1f,%.1f)",
      lead.pos.x, lead.pos.y, lead.pos.z))
end)

case("1I_stale_expired_role_never_hijacks_noncombat_climber_while_active_climber_finishes", function(x)
  local L = build_vertical_ladder(x)
  local _, men = F.squad("lad_stale", x, 7, 1)
  local _, foes = F.enemies(x, 2, 1)
  local npc, foe = men[1], foes[1]
  F.engage(men, foes)

  local tg = F.time()
  local sc = F.scheme(npc)
  local st = sc.st

  -- 1) Non-combat marcher (st.active=false) climbing up a ladder while carrying an old expired role
  --    from a prior fight -> evaluator MUST return false and NOT hijack/reverse the climber!
  npc.pos = vector():set(x, 2.0, 11.0)
  npc.enemy = nil
  foe.dead = true
  st.active = false
  st.ladder_clear_mode = nil
  st.ladder_dir = nil
  st.ladder_since = nil
  st.ladder_last_key = nil
  st.vid = nil
  ROLES[npc:id()] = { role = "hold", anchor = L.ground, target_id = foe:id(), expire = tg - 60000 }
  assert(FIGHT.nav.on_ladder_now(npc) ~= nil, "setup: climber must be on ladder")
  assert(sc.ev:evaluate() == false, "stale expired role with st.active=false must NOT hijack non-combat climber")
  assert(st.ladder_clear_mode == nil, "stale expired role must NOT arm ladder_clear_mode")

  -- 2) Even if drive_ladder_clear is called directly with an expired role, it must infer direction
  --    from motion (st.ladder_prev_y) and NEVER from stale r.anchor / st.vid!
  st.ladder_retreat_key = nil
  st.ladder_dir = nil
  st.ladder_prev_y = 1.4 -- climbing upward (1.4 -> 2.0)
  st.vid = L.ground -- stale ground vid (wrong end!)
  assert(FIGHT.nav.drive_ladder_clear(npc, st, ROLES[npc:id()], tg) == true, "drive_ladder_clear returns true on ladder")
  assert(st.ladder_dir == 1, "expired role in drive_ladder_clear must infer upward motion (+1), not stale ground anchor")
  assert(npc.dest and utils.level_vertex_position(npc.dest).y >= L.zone.high_y - 0.5,
    "expired role in drive_ladder_clear must replace stale ground st.vid with top exit")

  -- 3) Active combat descender (st.active=true) whose role expires mid-descent -> STILL finishes downward!
  F.advance(250)
  tg = F.time()
  npc.pos = vector():set(x, 2.0, 11.0)
  st.active = true
  st.ladder_clear_mode = nil
  st.ladder_retreat_key = L.zone.id
  st.ladder_dir = -1
  st.ladder_prev_y = 2.6
  st.ladder_since = tg - 500
  st.ladder_last_key = L.zone.id
  st.vid = L.ground
  ROLES[npc:id()] = { role = "move", anchor = L.roof, target_id = foe:id(), expire = tg - 50 }
  assert(sc.ev:evaluate() == true and st.ladder_clear_mode == true,
    "active combat descender whose role expires mid-descent MUST stay in ladder_clear_mode")
  sc.act:execute()
  assert(st.ladder_dir == -1, "active descender must preserve committed downward direction (-1)")
  assert(npc.state == "assault", "active descender must keep driving assault")
  assert(npc.dest and utils.level_vertex_position(npc.dest).y <= L.zone.low_y + 0.5,
    "active descender must continue toward ground exit")
end)

--==================================================================================================
-- GROUP 2: All 6 External GOAP / March Guards (on-ladder vs off-ladder & mock safety)
--==================================================================================================

local function make_vec(x, y, z)
  local v = { x = x or 0, y = y or 0, z = z or 0 }
  function v:set(a, b, c)
    if type(a) == "table" then self.x, self.y, self.z = a.x, a.y, a.z else self.x, self.y, self.z = a, b, c end
    return self
  end
  function v:sub(a, b)
    if b then self.x, self.y, self.z = a.x - b.x, a.y - b.y, a.z - b.z
    else self.x, self.y, self.z = self.x - a.x, self.y - a.y, self.z - a.z end
    return self
  end
  function v:add(a) self.x, self.y, self.z = self.x + a.x, self.y + a.y, self.z + a.z; return self end
  function v:mul(k) self.x, self.y, self.z = self.x * k, self.y * k, self.z * k; return self end
  function v:magnitude() return math.sqrt(self.x * self.x + self.y * self.y + self.z * self.z) end
  function v:normalize()
    local m = self:magnitude()
    if m > 1e-6 then self.x, self.y, self.z = self.x / m, self.y / m, self.z / m end
    return self
  end
  function v:distance_to_sqr(o)
    local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z
    return dx * dx + dy * dy + dz * dz
  end
  function v:distance_to(o) return math.sqrt(self:distance_to_sqr(o)) end
  function v:dotproduct(o) return self.x * o.x + self.y * o.y + self.z * o.z end
  return v
end

local function make_ext_env(extra)
  local env = {}
  setmetatable(env, { __index = _G })
  env._G = env
  env.vector = function() return make_vec(0, 0, 0) end
  env.vector_rotate_y = function(v, angle)
    local r = math.rad(angle)
    local c, s = math.cos(r), math.sin(r)
    return make_vec(v.x * c - v.z * s, v.y, v.x * s + v.z * c)
  end
  env.class = function(name)
    local cls = {}
    cls.__index = cls
    local function ctor(base)
      if type(base) == "table" then
        setmetatable(cls, {
          __index = base,
          __call = function(_, ...)
            local o = setmetatable({}, cls)
            if o.__init then o:__init(...) end
            return o
          end,
        })
      else
        setmetatable(cls, {
          __call = function(_, ...)
            local o = setmetatable({}, cls)
            if o.__init then o:__init(...) end
            return o
          end,
        })
      end
    end
    ctor(nil)
    env[name] = cls
    return ctor
  end
  env.super = function() end
  env.property_evaluator = { __init = function() end }
  env.action_base = { __init = function() end, initialize = function() end, execute = function() end, finalize = function() end }
  env.world_property = function(k, v) return { k = k, v = v } end
  env.IsStalker = function(o) return o ~= nil end
  env.IsMonster = function() return false end
  env.IsWounded = function(o) return o ~= nil and o._wounded == true end
  env.character_community = function(o) return o and o.character_community and o:character_community() or "stalker" end
  env.printf = function() end
  env.get_console = function() return { get_integer = function() return 150 end, get_bool = function() return false end } end
  env.MAX_U32_TYPE_SIZE = 4294967295
  env.MAX_COUNT_ID_SIZE = 65535
  env.alun_utils = {
    safe_bone_pos = function(o) return o and (o.center and o:center() or o:position()) or make_vec(0, 0, 0) end,
    collect_section = function() return {} end,
    collect_sections = function() return {} end,
    parse_list = function() return {} end,
    squad_in_los = function() return false end,
    accessible = function() return true end,
    try_to_strafe = function() return nil end,
    try_go_position = function() return nil end,
    try_go_aside_object = function() return nil end,
    find_random_cover = function() return 1003 end,
  }
  if extra then
    for k, v in pairs(extra) do env[k] = v end
  end
  return env
end

local function load_ext(path, env)
  local fn = assert(loadfile(path), "failed to load " .. path)
  setfenv(fn, env)
  fn()
  return env
end

case("2A_rx_ff_on_ladder_no_preempt_and_cease_fire_off_ladder_normal", function()
  local now = 10000
  local on_lad = nil
  local idle_calls = 0
  local wpn = { _weapon = true, section = function() return "wpn_ak74" end, get_state = function() return 1 end }
  local enemy = {
    id = function() return 99 end,
    alive = function() return true end,
    position = function() return make_vec(0, 0, 12) end,
    center = function() return make_vec(0, 1, 12) end,
  }
  local shooter = {
    id = function() return 10 end,
    alive = function() return true end,
    position = function() return make_vec(0, 0, 0) end,
    center = function() return make_vec(0, 1, 0) end,
    bone_position = function() return make_vec(0, 1, 0) end,
    accessible = function() return true end,
    direction = function() return make_vec(0, 0, 1) end,
    level_vertex_id = function() return 100 end,
    best_enemy = function() return enemy end,
    best_weapon = function() return wpn end,
    active_item = function() return wpn end,
    relation = function(_, o) return (o:id() == 99) and 2 or 0 end,
    see = function() return true end,
    wounded = function() return false end,
    is_body_turning = function() return false end,
    set_item = function(_, action) if action == 99 then idle_calls = idle_calls + 1 end end,
  }
  local ally = {
    id = function() return 21 end,
    alive = function() return true end,
    wounded = function() return false end,
    position = function() return make_vec(0.1, 0, 1.5) end,
    center = function() return make_vec(0.1, 1, 1.5) end,
  }
  local env = make_ext_env({
    time_global = function() return now end,
    object = { idle = 99 },
    game_object = { friend = 0, neutral = 1, enemy = 2 },
    state_mgr = { set_state = function() end },
    db = {
      storage = { [10] = {}, [21] = { object = ally } },
      OnlineStalkers = { 21 },
      used_level_vertex_ids = {},
      actor = nil,
    },
    alife = function() return nil end,
    rx_utils = {
      is_actor = function() return false end,
      read_from_ini = function(_, _, _, _, d) return d end,
      parse_list = function() return {} end,
      IsTrader = function() return false end,
    },
    rx_ai = {},
    rx_wmgr = {},
    xr_wounded = { is_wounded = function() return false end, is_heavy_wounded_by_id = function() return false end },
    gw_squad_combat = { on_ladder_now = function() return on_lad end },
    ini_file = function() return { section_exist = function() return false end } end,
    system_ini = function()
      return {
        section_exist = function() return false end,
        r_float_ex = function(_, _, _, d) return d end,
        r_bool_ex = function(_, _, _, d) return d end,
        r_string_ex = function(_, _, _, d) return d end,
      }
    end,
    IsWeapon = function(o) return o and o._weapon == true end,
    level = { object_by_id = function() return nil end, ray_vision_transparency = function() return 1.0 end },
    RegisterScriptCallback = function() end,
  })
  env.rx_ai.get_storage = function(id) env.db.storage[id] = env.db.storage[id] or {}; return env.db.storage[id] end
  load_ext("gamedata/scripts/rx_ff.script", env)

  local st = env.db.storage[10]
  local ev = env.evaluator_dont_shoot(shooter, "ev_ff", st)
  ev.object, ev.st = shooter, st

  -- 1) Off ladder -> ally in front cone blocks fire (caches positive for 35ms)
  assert(ev:evaluate() == true, "rx_ff off ladder must return true when ally is in LOS")
  assert(idle_calls >= 1, "rx_ff off ladder must cease weapon fire")

  -- 2) Step onto ladder WITHIN 35ms positive cache -> MUST immediately return false & still cease_weapon_fire!
  now = now + 5
  on_lad = "lad_1"
  local prev_idle = idle_calls
  assert(ev:evaluate() == false, "rx_ff on ladder must bypass positive cache and return false (no action_verso preempt)")
  assert(idle_calls > prev_idle, "rx_ff on ladder must still call cease_weapon_fire(object.idle)")
  assert(st.__hold_until == nil, "rx_ff on ladder must clear __hold_until")

  -- 3) Step back off ladder WITHIN cache window -> MUST immediately return true (no stale false cache!)
  now = now + 5
  on_lad = nil
  assert(ev:evaluate() == true, "rx_ff stepping off ladder must immediately resume FF protection")

  -- 4) Mock safety: gw_squad_combat without on_ladder_now
  env.gw_squad_combat = {}
  now = now + 50
  assert(ev:evaluate() == true, "rx_ff must not error when gw_squad_combat lacks on_ladder_now")
end)

case("2B_xr_help_wounded_ladder_guard_vertical_progress_and_no_rung_kneel", function()
  local now = 20000
  local on_lad = "lad_hw"
  local npc_pos = make_vec(0, 4.0, 0)
  local pat_pos = make_vec(0, 0.0, 1.0)
  local cur_state = "run"
  local last_dest = nil
  local npc = {
    id = function() return 10 end,
    alive = function() return true end,
    position = function() return npc_pos end,
    level_vertex_id = function() return 100 end,
    game_vertex_id = function() return 1 end,
    relation = function() return 0 end,
    best_enemy = function() return nil end,
    best_danger = function() return nil end,
    get_visual_name = function() return "stalker_neutral" end,
    character_community = function() return "stalker" end,
    character_rank = function() return 100 end,
    set_character_rank = function() end,
    active_item = function() return nil end,
    best_weapon = function() return nil end,
    weapon_unstrapped = function() return false end,
    accessible = function() return true end,
    path_type = function() return 1 end,
    set_path_type = function() end,
    set_desired_position = function() end,
    set_desired_direction = function() end,
    set_dest_level_vertex_id = function(_, v) last_dest = v end,
    dest_level_vertex_id = function() return last_dest end,
    is_builded_path_failed = function() return false end,
    use_smart_covers_only = function() end,
  }
  local patient = {
    _wounded = true,
    id = function() return 20 end,
    alive = function() return true end,
    position = function() return pat_pos end,
    level_vertex_id = function() return 200 end,
    game_vertex_id = function() return 1 end,
    character_community = function() return "stalker" end,
  }
  local st = { help_wounded_enabled = true }
  local env = make_ext_env({
    time_global = function() return now end,
    game_object = { friend = 0, neutral = 1, enemy = 2, level_path = 1 },
    danger_object = { grenade = 1 },
    db = {
      actor = { id = function() return 0 end, position = function() return make_vec(500, 0, 500) end },
      OnlineStalkers = { 10, 20 },
      storage = {
        [10] = { object = npc, help_wounded = st },
        [20] = { object = patient, wounded = { not_for_help = false } },
      },
    },
    ini_file = function()
      return {
        r_bool_ex = function(_, _, _, d) return d end,
        r_float_ex = function(_, _, _) return 2 end,
      }
    end,
    xr_danger = { has_danger = function() return false end },
    xr_wounded = { unlock_medkit = function() end, eat_medkit = function() end },
    xr_sound = { set_sound_play = function() end },
    state_mgr = {
      get_state = function() return cur_state end,
      set_state = function(_, s) cur_state = s end,
    },
    alife_object = function(id) return id == 20 and { id = 20 } or nil end,
    utils = {
      vector_copy_by_val = function(p) return make_vec(p.x, p.y, p.z) end,
      level_vertex_position = function(vid) return vid == 200 and pat_pos or make_vec(0, 0, 1.5) end,
      send_to_nearest_accessible_vertex = function(_, vid) last_dest = vid; return vid end,
    },
    level = {
      object_by_id = function(id) return id == 20 and patient or nil end,
      vertex_id = function() return 200 end,
      vertex_in_direction = function(_, _, _) return 201 end,
    },
    gw_squad_combat = {
      fighting_now = function() return false end,
      squad_fighting = function() return false end,
      on_ladder_now = function() return on_lad end,
    },
  })
  load_ext("gamedata/scripts/xr_help_wounded.script", env)

  local ev = env.evaluator_wounded_exist("ev_hw", st)
  ev.object = npc
  local act = env.action_help_wounded("npc", "act_hw", st)
  act.object = npc

  -- 1) On ladder with no selected_id -> evaluator refuses to hijack NPC mid-ladder
  assert(ev:evaluate() == false, "xr_help_wounded must NOT start a new rescue while NPC is on ladder")
  assert(st.selected_id == nil, "selected_id must stay nil on ladder")

  -- 2) Off ladder -> evaluator selects wounded ally normally
  on_lad = nil
  assert(ev:evaluate() == true and st.selected_id == 20, "xr_help_wounded off ladder must select wounded ally")

  -- 3) Already selected -> descending vertical ladder > 2.5s (dx=0, dz=0, dy=-0.5 per 500ms)
  --    MUST NOT falsely stall-cancel!
  on_lad = "lad_hw"
  act:initialize()
  for step = 1, 6 do
    now = now + 500
    npc_pos = make_vec(0, 4.0 - step * 0.5, 0) -- vertical descent only!
    act:execute()
    assert(st.selected_id == 20,
      "vertical ladder descent (|dy|>=0.3) must NOT falsely stall-cancel xr_help_wounded at step " .. step)
  end

  -- 4) Patient within 1.5m while STILL on ladder -> MUST NOT kneel (near_patient suppressed) or stop at lvid!
  npc_pos = make_vec(0, 0.8, 0.5)
  pat_pos = make_vec(0, 0.0, 1.0)
  cur_state = "run"
  last_dest = nil
  now = now + 200
  act:execute()
  assert(cur_state == "run" or cur_state == "assault",
    "xr_help_wounded must NOT kneel into help_victim_* while on ladder (state=" .. tostring(cur_state) .. ")")
  assert(st.healing_id == nil, "healing_id must stay nil while on ladder")
  assert(last_dest ~= npc:level_vertex_id(), "must NOT set_dest_level_vertex_id(lvid) while on ladder")

  -- 5) Off ladder, true stall on flat ground > 2s twice -> cancels cleanly & stops at lvid
  on_lad = nil
  npc_pos = make_vec(10, 0, 10)
  pat_pos = make_vec(20, 0, 20)
  st.move_x, st.move_y, st.move_z, st.move_at = 10, 0, 10, now
  now = now + 2200
  act:execute() -- rotates approach_rot to 1
  assert(st.selected_id == 20 and st.approach_rot == 1, "first flat stall rotates approach")
  now = now + 2200
  act:execute() -- second stall cancels help
  assert(st.selected_id == nil, "true stall off ladder must cancel help_wounded")
  assert(last_dest == npc:level_vertex_id(), "off-ladder stall cancel sets dest to lvid")

  -- 6) Mock safety: gw_squad_combat without on_ladder_now
  env.gw_squad_combat = { fighting_now = function() return false end, squad_fighting = function() return false end }
  st.unreachable_until = nil
  env.db.storage[20].wounded_already_selected = nil
  assert(ev:evaluate() == true, "xr_help_wounded must not error when gw_squad_combat lacks on_ladder_now")
end)

case("2C_xrs_kill_wounded_on_ladder_bypasses_cache_off_ladder_normal", function()
  local now = 30000
  local on_lad = nil
  local wounded_foe = {
    _wounded = true,
    id = function() return 2 end,
    alive = function() return true end,
    position = function() return make_vec(0, 0, 8) end,
    level_vertex_id = function() return 200 end,
    character_community = function() return "bandit" end,
    wounded = function() return true end,
  }
  local wpn_kw = { _weapon = true, id = function() return 9 end, get_state = function() return 0 end, get_ammo_in_magazine = function() return 30 end }
  local npc = {
    id = function() return 1 end,
    alive = function() return true end,
    wounded = function() return false end,
    critically_wounded = function() return false end,
    accessible = function() return true end,
    active_item = function() return wpn_kw end,
    best_weapon = function() return wpn_kw end,
    set_item = function() end,
    position = function() return make_vec(0, 0, 0) end,
    level_vertex_id = function() return 100 end,
    character_community = function() return "stalker" end,
    best_enemy = function() return wounded_foe end,
    relation = function() return 2 end,
    see = function() return true end,
    memory_visible_objects = function() return function() return nil end end,
  }
  local env = make_ext_env({
    time_global = function() return now end,
    object = { idle = 99 },
    game_object = { friend = 0, neutral = 1, enemy = 2 },
    db = {
      storage = { [1] = { object = npc }, [2] = { object = wounded_foe } },
      actor = { id = function() return 0 end },
    },
    alife = function() return nil end,
    alife_object = function() return nil end,
    level = { object_by_id = function(id) return id == 2 and wounded_foe or nil end },
    xr_danger = { has_danger = function() return false end },
    xr_help_wounded = { is_under_help_wounded = function() return false end },
    xr_combat_ignore = { is_enemy = function() return true end },
    xr_wounded = { is_wounded = function(o) return o and o._wounded == true end },
    gw_squad_combat = {
      get_role = function() return "free" end,
      finish_claimed = function() return false end,
      wounded_movement_allowed = function() return true end,
      on_ladder_now = function() return on_lad end,
    },
    state_mgr = { set_state = function() end, get_state = function() return "idle" end },
    utils = { load_var = function() return nil end, level_vertex_position = function() return make_vec(0, 0, 8) end },
    ini_file = function()
      return {
        section_exist = function() return false end,
        r_bool_ex = function(_, _, _, d) return d end,
        r_float_ex = function(_, _, _, d) return d end,
      }
    end,
    RegisterScriptCallback = function() end,
  })
  load_ext("gamedata/scripts/xrs_kill_wounded.script", env)

  local st = env.db.storage[1]
  local ev = env.eva_kill_wounded("ev_kw", st)
  ev.object = npc

  -- 1) Off ladder -> evaluates true (arms 100ms positive cache)
  assert(ev:evaluate() == true, "xrs_kill_wounded off ladder must return true for wounded enemy")

  -- 2) Step onto ladder WITHIN 100ms cache -> MUST bypass cache & return false!
  now = now + 10
  on_lad = "lad_kw"
  assert(ev:evaluate() == false, "xrs_kill_wounded on ladder must bypass positive cache and return false")
  assert(st.selected_id == nil, "xrs_kill_wounded on ladder must clear selected_id")

  -- 3) Step off ladder -> immediately returns true
  now = now + 10
  on_lad = nil
  assert(ev:evaluate() == true, "xrs_kill_wounded off ladder must immediately return true again")

  -- 4) Mock safety: gw_squad_combat without on_ladder_now
  env.gw_squad_combat = {
    get_role = function() return "free" end,
    finish_claimed = function() return false end,
    wounded_movement_allowed = function() return true end,
  }
  now = now + 200
  assert(ev:evaluate() == true, "xrs_kill_wounded must not error when gw_squad_combat lacks on_ladder_now")
end)

case("2D_post_combat_idle_on_ladder_no_stand_timer_off_ladder_normal", function()
  local now = 40000
  local on_lad = nil
  local best_e = nil
  local npc = {
    id = function() return 101 end,
    alive = function() return true end,
    best_enemy = function() return best_e end,
    character_community = function() return "stalker" end,
    has_info = function() return false end,
  }
  local env = make_ext_env({
    time_global = function() return now end,
    get_console = function() return { get_integer = function() return 120 end } end,
    xr_conditions = { surge_started = function() return false end },
    db = { storage = { [101] = { object = npc } } },
    xr_danger = { has_danger = function() return false end },
    xr_wounded = { is_wounded = function() return false end },
    xr_corpse_detection = { is_under_corpse_detection = function() return false end },
    xr_help_wounded = { is_under_help_wounded = function() return false end },
    xrs_kill_wounded = { is_under_kill_wounded = function() return false end },
    gw_squad_combat = {
      combat_active = function() return false end,
      on_ladder_now = function() return on_lad end,
    },
    get_object_squad = function() return nil end,
    ini_file = function() return { r_float_ex = function(_, _, _, d) return d end } end,
  })
  load_ext("gamedata/scripts/post_combat_idle.script", env)

  local st = {}
  local ev = env.evaluator_combat_enemy(st, "ev_pci")
  ev.object = npc

  -- 0) Transition from active combat clears initial timer=0 -> nil
  best_e = { id = function() return 200 end }
  assert(ev:evaluate() == true and st.timer == nil, "active combat clears post_combat_idle timer")

  -- 1) Combat ends off ladder (best_enemy == nil) -> arms 20-25s timer and returns true
  best_e = nil
  now = now + 200
  assert(ev:evaluate() == true and st.timer ~= nil, "post_combat_idle off ladder must arm timer and return true")

  -- 2) Step onto ladder WITHIN cache -> disarms timer to 0, clears animation, returns false (no 20-25s crouch on rungs!)
  local anim_calls = {}
  st.animation = {
    states = { anim_marker = "idle" },
    set_state = function(_, s, f) anim_calls[#anim_calls + 1] = { s = s, f = f } end,
  }
  now = now + 10
  on_lad = "lad_pci"
  assert(ev:evaluate() == false, "post_combat_idle on ladder must return false")
  assert(st.timer == 0, "post_combat_idle on ladder must disarm st.timer to 0")
  assert(st.animation == nil and #anim_calls == 1 and anim_calls[1].s == nil and anim_calls[1].f == true,
    "post_combat_idle on ladder must clear active animation")

  -- 3) Step off ladder -> stays disarmed (no fake restart / ping-pong)
  now = now + 10
  on_lad = nil
  assert(ev:evaluate() == false and st.timer == 0, "post_combat_idle off ladder must not restart cancelled wait")

  -- 3b) Real combat after ladder still arms and triggers post_combat_wait normally
  best_e = { id = function() return 201 end }
  now = now + 200
  assert(ev:evaluate() == true and st.timer == nil, "real combat after ladder must arm timer = nil")
  best_e = nil
  now = now + 200
  assert(ev:evaluate() == true and st.timer ~= nil and st.timer > now,
    "ending real combat after ladder must start post_combat_wait")

  -- 4) Mock safety: gw_squad_combat without on_ladder_now
  env.gw_squad_combat = { combat_active = function() return false end }
  now = now + 500
  assert(ev:evaluate() == true, "post_combat_idle must not error when gw_squad_combat lacks on_ladder_now")
end)

case("2E_xr_danger_on_ladder_bypasses_ttl_cache_off_ladder_normal", function()
  local now = 50000
  local on_lad = nil
  local npc_pos = make_vec(0, 0, 0)
  local src_pos = make_vec(0, 0.2, 8)
  local dep_obj = {
    id = function() return 201 end,
    alive = function() return true end,
    character_community = function() return "bandit" end,
    position = function() return src_pos end,
    clsid = function() return 1 end,
  }
  local bd_obj = {
    type = function() return 8 end,
    position = function() return src_pos end,
    time = function() return now - 100 end,
    object = function() return nil end,
    dependent_object = function() return dep_obj end,
  }
  local npc = {
    id = function() return 101 end,
    alive = function() return true end,
    position = function() return npc_pos end,
    see = function() return false end,
    best_danger = function() return bd_obj end,
    best_danger_snapshot = function() return nil end,
    best_enemy = function() return nil end,
    character_community = function() return "stalker" end,
    relation = function() return 2 end,
    inside = function() return false end,
    in_smart_cover = function() return false end,
    has_info = function() return false end,
  }
  local env = make_ext_env({
    time_global = function() return now end,
    alun_utils = {
      collect_section = function(_, sec)
        if sec == "danger_object" then return { enemy_sound = "2500", sound = "2500", attacked = "2500", grenade = "2500" }
        elseif sec == "danger_inertion" then return { enemy_sound = "10000", sound = "10000", attacked = "10000", grenade = "10000" } end
        return {}
      end,
      safe_bone_pos = function(o) return o and o:position() or make_vec(0, 0, 0) end,
      parse_list = function() return {} end,
      squad_in_los = function() return false end,
      accessible = function() return true end,
    },
    db = {
      storage = { [101] = { danger_flag = false, active_scheme = nil } },
      actor = { id = function() return 0 end, position = function() return make_vec(500, 0, 500) end },
    },
    game_object = { enemy = 2, friend = 0, neutral = 1 },
    danger_object = {
      grenade = 1, entity_corpse = 2, entity_attacked = 3, attacked = 4,
      bullet_ricochet = 5, visual = 6, entity_death = 7, enemy_sound = 8,
      sound = 9, attack_sound = 10, hit = 11,
    },
    stalker_ids = { danger_grenade = 1, danger_attacked = 4 },
    clsid = { script_stalker = 1, actor = 2 },
    level = { get_target_obj = function() end },
    alife = function() return nil end,
    alife_object = function() return nil end,
    xr_combat_ignore = {
      is_enemy = function() return true end,
      npc_in_safe_zone = function() return false end,
      ignore_enemy_by_overrides = function() return false end,
    },
    xr_logic = {
      parse_condlist = function(_, _, _, src) return src end,
      pick_section_from_condlist = function(_, _, cl) return cl end,
    },
    utils = { parse_data = function() return {} end },
    rx_utils = {},
    game_relations = { is_factions_enemies = function(a, b) return a ~= b end },
    surge_manager = { is_started = function() return false end },
    state_mgr = { get_state = function() return "idle" end },
    xr_wounded = { is_wounded = function() return false end, is_heavy_wounded_by_id = function() return false end },
    xr_corpse_detection = { is_under_corpse_detection = function() return false end },
    xr_help_wounded = { is_under_help_wounded = function() return false end },
    xrs_kill_wounded = { is_under_kill_wounded = function() return false end, hostage_list = {} },
    gw_squad_combat = { on_ladder_now = function() return on_lad end },
    bind_stalker = {},
    ini_file = function()
      return {
        section_exist = function() return false end,
        r_float_ex = function(_, _, _, d) return d end,
        r_bool_ex = function(_, _, _, d) return d end,
      }
    end,
    script_server_object_version = function() return 12 end,
    RegisterScriptCallback = function() end,
  })
  load_ext("gamedata/scripts/xr_danger.script", env)

  local st = env.db.storage[101]
  local ev = env.evaluator_danger("ev_danger", st)
  ev.object, ev.a = npc, st

  -- 1) Off ladder -> same-floor danger returns true (arms 150ms TTL cache)
  assert(ev:evaluate() == true, "xr_danger off ladder must detect same-floor danger")

  -- 2) Step onto ladder WITHIN 150ms TTL cache -> MUST bypass cache & return false!
  now = now + 10
  on_lad = "lad_dng"
  assert(ev:evaluate() == false, "xr_danger evaluator_danger on ladder must bypass TTL cache and return false")
  assert(st.danger_flag == false, "xr_danger on ladder must keep danger_flag false")

  -- 2b) evaluator_check_danger also bypasses its TTL cache on ladder
  local ev_chk = env.evaluator_check_danger("ev_chk", st)
  ev_chk.object, ev_chk.a = npc, st
  st.__script_danger_eval_ttl = { result = true, expire = now + 150 }
  assert(ev_chk:evaluate() == false, "xr_danger evaluator_check_danger on ladder must bypass TTL cache and return false")
  assert(st.__script_danger_eval_ttl == nil, "evaluator_check_danger on ladder must clear __script_danger_eval_ttl")

  -- 3) Step off ladder -> immediately returns true
  now = now + 10
  on_lad = nil
  assert(ev:evaluate() == true, "xr_danger off ladder must resume detecting danger immediately")

  -- 4) Mock safety: gw_squad_combat without on_ladder_now
  env.gw_squad_combat = {}
  now = now + 200
  assert(ev:evaluate() == true, "xr_danger must not error when gw_squad_combat lacks on_ladder_now")
end)

case("2F_xr_reach_task_on_ladder_never_move_stand_off_ladder_normal", function()
  local now = 60000
  local on_lad = "lad_rt"
  local soldier_mv = nil
  local soldier_pos = make_vec(10, 2, 10)
  local cmd_pos = make_vec(10, 0, 12)
  local target_pos = make_vec(40, 0, 40)

  local commander = {
    id = function() return 501 end,
    alive = function() return true end,
    is_talking = function() return false end,
    character_community = function() return "csky" end,
    game_vertex_id = function() return 55 end,
    level_vertex_id = function() return 1001 end,
    position = function() return cmd_pos end,
    direction = function() return make_vec(0, 0, 1) end,
    movement_type = function() return 0 end, -- move.stand (halted!)
    mental_state = function() return 1 end,
    accessible = function() return true end,
    set_desired_position = function() end,
    set_desired_direction = function() end,
    set_path_type = function() end,
    set_dest_game_vertex_id = function() end,
    set_sight = function() end,
    set_mental_state = function() end,
    set_movement_type = function() end,
    set_body_state = function() end,
    set_movement_selection_type = function() end,
    inactualize_patrol_path = function() end,
    clear_animations = function() end,
    best_weapon = function() return nil end,
  }
  local soldier = {
    id = function() return 502 end,
    alive = function() return true end,
    is_talking = function() return false end,
    character_community = function() return "csky" end,
    game_vertex_id = function() return 55 end,
    level_vertex_id = function() return 1002 end,
    position = function() return soldier_pos end,
    direction = function() return make_vec(0, 0, 1) end,
    movement_type = function() return 1 end,
    mental_state = function() return 1 end,
    accessible = function() return true end,
    set_desired_position = function() end,
    set_desired_direction = function() end,
    set_detail_path_type = function() end,
    path_type = function() return 1 end,
    set_path_type = function() end,
    set_dest_game_vertex_id = function() end,
    set_dest_level_vertex_id = function() end,
    set_sight = function() end,
    set_mental_state = function() end,
    set_movement_type = function(_, m) soldier_mv = m end,
    set_body_state = function() end,
    set_movement_selection_type = function() end,
    inactualize_patrol_path = function() end,
    clear_animations = function() end,
    best_weapon = function() return nil end,
  }
  local smart_tgt = {
    id = 600, online = true, position = target_pos,
    clsid = function() return 10 end,
    get_location = function() return target_pos, 9991, 55 end,
    am_i_reached = function() return false end,
  }
  local sq = {
    id = 500, assigned_target_id = 600,
    commander_id = function() return 501 end,
    get_script_target = function() return nil end,
    squad_members = function()
      local list = { { id = 501 }, { id = 502 } }
      local i = 0
      return function() i = i + 1; return list[i] end
    end,
    get_npc_command = function() return 1003, make_vec(0, 0, 1) end,
  }
  local objects = {
    [500] = sq,
    [501] = { id = 501, group_id = 500 },
    [502] = { id = 502, group_id = 500 },
    [600] = smart_tgt,
  }
  local env = make_ext_env({
    time_global = function() return now end,
    alife = function() return { object = function(_, id) return objects[id] end } end,
    alife_object = function(id) return objects[id] end,
    db = { storage = { [501] = { object = commander }, [502] = { object = soldier } } },
    simulation_objects = { get_sim_obj_registry = function() return { objects = { [600] = smart_tgt } } end },
    clsid = { smart_terrain = 10, online_offline_group_s = 99 },
    game_object = { level_path = 1, game_path = 2, alifeMovementTypeMask = 3, alifeMovementTypeRandom = 4 },
    look = { path_dir = 1, direction = 2 },
    move = { stand = 0, walk = 1, run = 2, standing = 1, crouch = 2, line = 1 },
    anim = { free = 1, danger = 2, panic = 3 },
    utils = {
      send_to_nearest_accessible_vertex = function(_, vid) return vid end,
      level_vertex_position = function(vid)
        if vid == 1003 then return make_vec(10, 0, 13) end
        return target_pos
      end,
      vector_cmp = function() return true end,
    },
    xr_conditions = { surge_started = function() return false end },
    game_relations = { is_factions_enemies = function(a, b) return a ~= b end },
    gw_squad_combat = {
      combat_active = function() return false end,
      approach_commander = function() return nil end,
      approach_slot = function() return nil end,
      recent_contact = function() return false end,
      on_ladder_now = function() return on_lad end,
    },
    level = {
      object_by_id = function(id) return id == 501 and commander or (id == 502 and soldier or nil) end,
      vertex_in_direction = function() return 1003 end,
    },
    get_object_squad = function() return sq end,
  })
  load_ext("gamedata/scripts/xr_reach_task.script", env)

  local st = {}
  local act = env.action_reach_task_location("act_reach", st)
  act.object = soldier

  -- 1) Soldier on ladder while commander is halted right nearby (and even after 3s in-place!) -> NEVER move.stand!
  act:execute()
  assert(soldier_mv ~= env.move.stand,
    "xr_reach_task soldier on ladder must NOT set move.stand when commander is halted (got " .. tostring(soldier_mv) .. ")")
  now = now + 3500 -- would trigger running_in_place off ladder
  soldier_mv = nil
  act:execute()
  assert(soldier_mv ~= env.move.stand,
    "xr_reach_task running_in_place must NOT set move.stand while soldier is on ladder")

  -- 2) Soldier off ladder while commander is halted nearby -> sets move.stand normally!
  on_lad = nil
  soldier_pos = make_vec(10, 0, 10)
  soldier_mv = nil
  act:execute()
  assert(soldier_mv == env.move.stand,
    "xr_reach_task soldier off ladder near halted commander must preserve move.stand (got " .. tostring(soldier_mv) .. ")")

  -- 3) Alerted no-target path & fake_target on ladder -> never move.stand
  on_lad = "lad_rt"
  sq.assigned_target_id = nil
  env.gw_squad_combat.combat_active = function() return true end
  st._post_alert_desync = true
  soldier_mv = nil
  act:execute()
  assert(soldier_mv ~= env.move.stand,
    "xr_reach_task alerted no-target / fake_target on ladder must NOT set move.stand (got " .. tostring(soldier_mv) .. ")")
  sq.assigned_target_id = 600
  env.gw_squad_combat.combat_active = function() return false end

  -- 4) Mock safety: gw_squad_combat without on_ladder_now
  on_lad = nil
  env.gw_squad_combat = {
    combat_active = function() return false end,
    approach_commander = function() return nil end,
    approach_slot = function() return nil end,
    recent_contact = function() return false end,
  }
  soldier_mv = nil
  act:execute()
  assert(soldier_mv == env.move.stand, "xr_reach_task must not error when gw_squad_combat lacks on_ladder_now")
end)

--==================================================================================================
-- GROUP 3: OpenXRay +2 compile & top-level local count limits for ALL 7 modified scripts
--==================================================================================================

case("3_openxray_compile_and_local_count_all_modified_scripts", function()
  local scripts = {
    { path = "gamedata/scripts/gw_squad_combat.script", max_total = 185 },
    { path = "gamedata/scripts/xr_cover.script", max_total = 195 },
    { path = "gamedata/scripts/gw_smart_cover.script", max_total = 198 },
    { path = "gamedata/scripts/rx_ff.script", max_total = 198 },
    { path = "gamedata/scripts/xr_help_wounded.script", max_total = 198 },
    { path = "gamedata/scripts/xrs_kill_wounded.script", max_total = 198 },
    { path = "gamedata/scripts/post_combat_idle.script", max_total = 198 },
    { path = "gamedata/scripts/xr_danger.script", max_total = 198 },
    { path = "gamedata/scripts/xr_reach_task.script", max_total = 198 },
  }
  for _, item in ipairs(scripts) do
    local fh = assert(io.open(item.path, "rb"), "cannot open " .. item.path)
    local src = fh:read("*a")
    fh:close()
    local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
    assert(fn, item.path .. " failed OpenXRay +2 compile: " .. tostring(cerr))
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
    assert(total <= item.max_total,
      string.format("%s OX+2 local count %d/200 exceeds limit %d/200", item.path, total, item.max_total))
  end
end)

--==================================================================================================
-- GROUP 4: Watchtower Ladder-Top Yielding & xr_cover Escape Regression Tests (4A - 4D)
--==================================================================================================

case("4A_watchtower_on_ladder_request_yield_nudges_roof_lip_blocker_straight_back", function(x)
  local L = build_vertical_ladder(x)
  -- Narrow watchtower roof corridor: roof only extends along +Z (z >= 11.5), walled at x +/- 0.8
  F.walls({
    { x - 12, 11.4, x - 0.6, 11.4, 6 },
    { x + 0.4, 11.4, x + 12, 11.4, 6 },
    { x - 0.6, 9.4, x - 0.6, 18.0, 6 },
    { x + 0.4, 9.4, x + 0.4, 18.0, 6 },
  })
  local _, men = F.squad("wt_yield", x, 14, 2)
  local climber, blocker = men[1], men[2]
  climber.pos = vector():set(x, 2.1, 11.0) -- on ladder 1.9m below roof (> old 1.25m dy limit)
  blocker.pos = vector():set(x, 4.0, 13.0) -- sitting/standing on roof ladder exit lip (off rungs)!
  blocker.movement_type = function() return (move and move.stand) or 0 end
  assert(FIGHT.nav.on_ladder_now(climber) ~= nil, "setup: climber must be detected on ladder")
  assert(FIGHT.nav.on_ladder_now(blocker) == nil, "setup: roof blocker is off ladder rungs")

  local tg = F.time()
  local y_vid = FIGHT.nav.request_yield(climber, vid_at(x, 15), tg)
  local b_yield = FIGHT.nav.check_yield(blocker, tg)
  assert(y_vid ~= nil and b_yield ~= nil,
    "on-ladder request_yield must nudge roof-lip blocker straight back onto roof (dy=1.9m, narrow corner)")
  local b_pos = utils.level_vertex_position(b_yield)
  assert(b_pos and b_pos:distance_to(blocker.pos) >= 2.0,
    "yield destination must move roof blocker >= 2.0m clear of ladder lip, got " ..
    string.format("%.2fm", b_pos and b_pos:distance_to(blocker.pos) or -1))
end)

case("4B_clear_ladder_exit_nudges_moving_ally_off_roof_lip", function(x)
  local L = build_vertical_ladder(x)
  local _, men = F.squad("wt_clr", x, 14, 2)
  local climber, mover = men[1], men[2]
  climber.pos = vector():set(x, 2.5, 11.0)
  mover.pos = vector():set(x, 4.0, 13.0)
  mover.movement_type = function() return (move and move.walk) or 1 end -- not stand_mv!

  local tg = F.time()
  FIGHT.nav.clear_ladder_exit(climber, L.zone, L.roof, tg)
  local m_yield = FIGHT.nav.check_yield(mover, tg)
  assert(m_yield ~= nil, "clear_ladder_exit must nudge moving non-stand ally lingering on ladder exit lip")
  local head_pos = utils.level_vertex_position(L.head)
  local dest_pos = utils.level_vertex_position(m_yield)
  assert(dest_pos and head_pos and dest_pos:distance_to(head_pos) >= 1.8,
    "clear_ladder_exit yield spot must be >= 1.8m clear of exit lip")
end)

case("4C_xr_cover_obeys_yield_and_never_freezes_on_ladder_after_stall", function(x)
  local L = build_vertical_ladder(x)
  local now = 70000
  local head_pos = utils.level_vertex_position(L.head)
  local roof_pos = utils.level_vertex_position(L.roof)
  local rung_pos = utils.level_vertex_position(L.rung)
  local yield_req_count = 0
  local cur_pos = make_vec(head_pos.x, head_pos.y, head_pos.z + 0.1)
  local cur_lvid = L.head
  local last_state, last_dest = nil, nil
  local active_yield = roof_pos and L.roof or nil

  local npc = {
    id = function() return 801 end,
    name = function() return "xr_cover_npc" end,
    alive = function() return true end,
    position = function() return cur_pos end,
    level_vertex_id = function() return cur_lvid end,
    character_community = function() return "csky" end,
    is_talking = function() return false end,
    accessible = function() return true end,
    set_path_type = function() end,
    set_dest_level_vertex_id = function(_, v) last_dest = v end,
    set_desired_direction = function() end,
    best_cover = function() return nil end,
  }
  local on_lad_id = nil
  local storage = { signals = {}, sector = 1, sectors = 4, radius_min = 5, radius_max = 12, anm = "hide" }
  local gwc_stub = {
    on_ladder_now = function() return on_lad_id end,
    nav_check_yield = function() return active_yield end,
    nav_ladder_pass = function() return nil end,
    nav_request_yield = function() yield_req_count = yield_req_count + 1; return active_yield end,
    nav_near_ladder_exit = function() return false end,
    nav_escape_ladder = function() return L.roof end,
    sentry_post = function() return nil end,
    is_urgent = function() return false end,
    alert_direction = function() return nil end,
    sentry_stay = function() return 60000 end,
    log = function() end,
  }
  local env = make_ext_env({
    time_global = function() return now end,
    game_object = { level_path = 1 },
    db = { actor = { id = function() return 0 end }, storage = { [801] = storage } },
    gw_squad_combat = gwc_stub,
    SIMBOARD = { get_smart_by_name = function() return { m_level_vertex_id = L.roof } end },
    xr_logic = {
      is_active = function() return true end,
      pick_section_from_condlist = function(_, _, anm) return anm or "hide" end,
    },
    state_mgr = { set_state = function(_, s) last_state = s end },
    utils = {
      level_vertex_position = function(vid)
        if vid == L.head then return make_vec(head_pos.x, head_pos.y, head_pos.z) end
        if vid == L.rung then return make_vec(rung_pos.x, rung_pos.y, rung_pos.z) end
        return make_vec(roof_pos.x, roof_pos.y, roof_pos.z)
      end,
      send_to_nearest_accessible_vertex = function(_, v) last_dest = v; return v end,
      vector_cmp = function() return false end,
    },
    level = { vertex_in_direction = function() return L.roof end },
  })
  load_ext("gamedata/scripts/xr_cover.script", env)

  local act = env.action_cover("xr_cover_npc", "act_cover", storage)
  act.object = npc
  act.cover_vertex_id = L.head
  act.cover_position = make_vec(head_pos.x, head_pos.y, head_pos.z)
  act.at_cover_post = true

  -- Part 1: Roof blocker in xr_cover MUST obey nav_check_yield and vacate the ladder exit lip!
  act:execute()
  assert(act.at_cover_post == nil, "xr_cover must drop at_cover_post when yielding ladder lip")
  assert(last_dest == L.roof, "xr_cover must move toward yield vertex off ladder lip")

  -- Part 2: Climber on ladder stalls >= 3000ms -> NEVER freezes cover_vertex_id = lvid or at_cover_post = true!
  active_yield = nil
  on_lad_id = L.zone.id
  cur_pos = make_vec(rung_pos.x, rung_pos.y, rung_pos.z)
  cur_lvid = L.rung
  act.cover_vertex_id = L.roof
  act.cover_position = make_vec(roof_pos.x, roof_pos.y, roof_pos.z)
  act.at_cover_post = nil
  act.move_pos, act.move_since = nil, nil

  act:execute() -- seeds move_since = now
  now = now + 700
  act:execute() -- 700ms stall -> nav_request_yield
  assert(yield_req_count >= 1, "xr_cover must call nav_request_yield after 600ms stall")
  now = now + 2600 -- 3300ms total stall on ladder!
  act:execute()
  assert(act.at_cover_post ~= true, "xr_cover must NEVER freeze at_cover_post = true while on ladder")
  assert(act.cover_vertex_id ~= L.rung, "xr_cover must NEVER accept rung lvid as cover_vertex_id on stall")
  assert(last_state == "assault", "xr_cover stalled on ladder must keep moving in assault, got " .. tostring(last_state))
end)

print(string.format("ALL LADDER COMPLETION TESTS PASSED (%d cases)", passed))

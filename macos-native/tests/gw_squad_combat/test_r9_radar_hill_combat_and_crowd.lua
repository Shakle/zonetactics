-- Round 9 regression tests for Radar hill combat reaction, under-fire wakeup,
-- sloped walled/wall_blocks_threat, curved-road crowd_steer_vid, road gather/lanes/yield,
-- and scheduler/logic spike caps:
--   1. Hill combat: no hardcoded pos.y < 2.2/2.4 lobotomy, on_hit never returns early,
--      move_to_cover climbing_dest uses other_storey + steep/indoor/roofed, execute keeps uphill answer,
--      assign_assault preserves committed/screen/sc_allow on visible/hot uphill fighters
--   2. Under-fire wakeup: redeploy_until (non-hostile & hostile) & leader_ahead_disengage break on hits/fire,
--      while preserving quiet R7 3b/3c behavior; order_march_seen relaxes to 58m on active firing enemy
--   3. 3D sloped FIGHT.nav.walled, wall_blocks_threat, indoor_wall_blocked & outdoor near-miss WPN_hit
--   4. FIGHT.nav.crowd_steer_vid on curved Radar roads (cell_width 5 < 8, location_on_path, soft crowd density,
--      4.0m lookahead, 600ms cooldown, 3500ms sticky side, squad parity, walled_corridor skip)
--   5. Radar staging & yield: hidden_gather_vid lateral shift when another squad is nearby,
--      lanes.vertex curved fallback, approach_slot steep_vertical on 29 deg ridge,
--      request_yield_target slope support & check_yield early clear (>2.5m passed)
--   6. Performance caps: update_squad hard upd_count>=2 cap even at next_update==0,
--      close_def_shot 500ms per-(def_sid, who_id) broadcast dedup,
--      ladder_ends step_rise=0.75 skipping 28 deg hills & 1 uncompleted area scan/call
--   7. Pure CRLF and OpenXRay +2 local caps on gw_squad_combat.script (<=185) & gw_squad_tactics.script (<=198)
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_r9_radar_hill_combat_and_crowd.lua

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
local roles_tbl = assert(find_upvalue(M.get_role, "roles"))
local groups_tbl = assert(find_upvalue(M.task_ignores, "groups"))
local hit_at_tbl = assert(find_upvalue(M.action_squad_combat.execute, "hit_at"))
local approaches_tbl = assert(find_upvalue(M.approach_commander, "approaches"))
local lanes_tbl = assert(find_upvalue(M.approach_commander, "lanes"))
local hidden_gather_fn = assert(find_upvalue(M.approach_commander, "hidden_gather_vid"))

local function make_smart(x, z, owner, is_base, name, y)
  local hid = F.fresh_id()
  local pos = F.vec(x, z)
  if y then pos.y = y end
  F.smarts[hid] = {
    id = hid, is_smart = true, owning_faction = owner or "bandit",
    position = pos, m_game_vertex_id = 1,
    m_level_vertex_id = level.vertex_id(pos),
    props = {base = is_base and 1 or 0},
    name = function() return name or ("r9_smart_" .. hid) end,
  }
  F.board.smarts[hid] = {squads = {}}
  return hid, F.smarts[hid]
end

local passed = 0
local serial = 180000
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
  M.on_game_start()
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
-- 1. Hill combat lobotomy removed at negative world Y (l10_radar -32..-12)
-- ============================================================================
case("R9_1_hill_combat_no_negative_y_lobotomy", function(x)
  -- 24 deg Radar uphill slope at negative world Y (-32 -> -12)
  F.heights(function(_, pz) return -32.0 + math.max(0, pz) * 0.45 end)

  local hid = make_smart(x, 45, "bandit", false, "rad2_loner_0000", -11.75)
  local sq, men = F.squad("r9_hill", x, 4, 4, 0, nil)
  sq.assigned_target_id = hid
  local _, foes = F.enemies(x, 24, 2)
  for _, m in ipairs(men) do
    m.pos.y = -32.0 + m.pos.z * 0.45
    m.can_see = true
  end
  for _, e in ipairs(foes) do
    e.pos.y = -32.0 + e.pos.z * 0.45
  end
  F.engage(men, foes)

  -- (1a) action_squad_combat:on_hit at y=-30 with r.hill_push=true & hp=0.85 MUST react (not return early!)
  local a = men[1]
  a.health = 0.85
  local dest_vid = level.vertex_id(F.vec(x, 12))
  roles_tbl[a:id()] = {role = "move", anchor = dest_vid, hill_push = true, expire = F.time() + 6000}
  local sc = F.scheme(a)
  sc.st.vid = dest_vid
  sc.st.kind = "open"
  sc.st.at_cover = nil
  local take_cover_calls = 0
  local orig_tc = sc.act.take_cover
  sc.act.take_cover = function(self, ...)
    take_cover_calls = take_cover_calls + 1
    return orig_tc(self, ...)
  end
  sc.act:on_hit(a, roles_tbl[a:id()], foes[1]:position(), F.time(), foes[1], true)
  sc.act.take_cover = orig_tc
  assert(take_cover_calls == 1,
    "on_hit at Radar y=-30 with hill_push=true and hp=0.85 must call take_cover, got " .. take_cover_calls)

  -- (1b) move_to_cover on 24 deg continuous Radar hill (dy=+3.6m > storey_gap=2.5m at horiz=8m):
  -- climbing_dest must be FALSE -> keeps fire_on_move (assault_fire/raid_fire/sneak_fire) and move_look!
  sc.st.vid = dest_vid
  sc.st.at_cover = nil
  sc.st.escape_until = nil
  roles_tbl[a:id()] = {role = "move", anchor = dest_vid, hill_push = true, objective_push = true, expire = F.time() + 6000}
  sc.act:move_to_cover(a, roles_tbl[a:id()], foes[1], true, foes[1]:position(), F.time())
  assert(a.state == "assault_fire" or a.state == "raid_fire" or a.state == "sneak_fire",
    "24 deg Radar hill bound (dy=3.6m) must keep fire_on_move instead of blind assault, got " .. tostring(a.state))
  assert(a.target ~= nil and (a.target.look_object ~= nil or a.target.look_position ~= nil),
    "24 deg Radar hill bound must keep move_look toward uphill enemy")

  -- True steep multi-storey climb (dy=+4.5m over horiz=3m -> other_storey & steep_vertical): climbing_dest disables fire_on_move
  F.heights(function(_, pz) return pz >= 7 and -27.5 or -32.0 end)
  local roof_vid = level.vertex_id(F.vec(x, 8))
  a.pos = F.vec(x, 4); a.pos.y = -32.0
  a.state = nil
  sc.st.vid = roof_vid
  roles_tbl[a:id()] = {role = "move", anchor = roof_vid, expire = F.time() + 6000}
  sc.act:move_to_cover(a, roles_tbl[a:id()], foes[1], true, foes[1]:position(), F.time())
  assert(a.state == "assault", "true steep multi-storey climb (dy=4.5m at 4m) must keep state=assault, got " .. tostring(a.state))

  -- (1c) execute() at negative Y with uphill destination & uphill enemy MUST NOT wipe answer=nil
  F.heights(function(_, pz) return -32.0 + math.max(0, pz) * 0.45 end)
  a.pos = F.vec(x, 4); a.pos.y = -30.2
  local up_dest = level.vertex_id(F.vec(x, 12))
  roles_tbl[a:id()] = {role = "move", anchor = up_dest, target_id = foes[1]:id(), expire = F.time() + 6000}
  sc.st.vid = up_dest
  sc.st.anchor = up_dest
  sc.st.anchor_role = "move"
  sc.st.at_cover = nil
  sc.st.escape_until = nil
  sc.act:execute()
  assert(sc.st.vid == a:level_vertex_id(),
    "unpinned uphill mover with clear shot at y=-30 must take answer shot (not wiped by vp.y/pos.y<2.4)")

  -- (1d) assign_assault on visible/hot uphill squad at y=-30 keeps hill_push nil and preserves covering fire
  groups_tbl[sq.id] = {name = "r9_hill", seen = {}, next_update = 0, fire_at = F.time(), shooter_id = foes[1]:id()}
  F.tick(men, 250)
  local hill_push_cnt, cover_cnt = 0, 0
  for _, m in ipairs(men) do
    local r = roles_tbl[m:id()]
    if r and r.hill_push then hill_push_cnt = hill_push_cnt + 1 end
    if r and r.role == "cover" then cover_cnt = cover_cnt + 1 end
  end
  assert(hill_push_cnt == 0,
    "visible hot uphill squad at y=-30 must have 0 hill_push overrides, got " .. hill_push_cnt)
  assert(cover_cnt >= 1,
    "visible hot uphill squad must keep >=1 covering rifle instead of pushing everyone blindly, got " .. cover_cnt)
end)

-- ============================================================================
-- 2. Under-fire wakeup: redeploy_until, leader_ahead_disengage, order_march_seen
-- ============================================================================
case("R9_2_under_fire_redeploy_and_leader_ahead_wakeup", function(x)
  -- (2a) Non-hostile 45s redeploy_until: quiet enemy at 20m ignored; confirmed hit immediately breaks redeploy!
  local hid_fr = make_smart(x, 200, "csky", false, "rad_friendly")
  local sq1, m1 = F.squad("r9_red_nh", x, 0, 3, 0, hid_fr)
  sq1.assigned_target_id, sq1.current_target_id, sq1.current_action = hid_fr, hid_fr, 0
  sq1.gw_order_target, sq1.gw_order_at = hid_fr, F.time()
  local _, foes1 = F.enemies(x, 20, 1)
  F.engage(m1, foes1)
  M.cancel_sector_watch(sq1)
  local g1 = groups_tbl[sq1.id]
  assert(g1 and g1.redeploy_until and g1.redeploy_until > F.time(), "45s non-hostile redeploy armed")
  assert(M.task_ignores(m1[1], foes1[1]) == true, "quiet enemy at 20m ignored during non-hostile redeploy")

  -- 1 real bullet hit within 500ms (during redeploy_from_combat) cancels redeploy immediately!
  F.advance(500)
  F.callbacks.npc_on_hit_callback(m1[2], 0.2, F.vec(0, -1), foes1[1], 1)
  assert(g1.redeploy_until == nil, "confirmed hit during redeploy_from_combat must cancel redeploy immediately")
  assert(M.task_ignores(m1[1], foes1[1]) == false, "squadmate must immediately engage shooter after hit cancels redeploy")

  -- (2b) Hostile 7s redeploy_hostile: quiet rear enemy at 18m ignored; squad hit cancels redeploy_hostile!
  local hid_ho = make_smart(x, 140, "bandit", false, "rad_hostile_r9")
  local sq2, m2 = F.squad("r9_red_ho", x + 40, 0, 3, 0, nil)
  sq2.assigned_target_id, sq2.current_target_id, sq2.current_action = hid_ho, hid_ho, 0
  sq2.gw_order_target, sq2.gw_order_at = hid_ho, F.time()
  local _, foes2 = F.enemies(x + 40, -18, 1)
  F.engage(m2, foes2)
  groups_tbl[sq2.id] = {name = "r9_red_ho", combat_at = F.time(), fire_at = F.time(), seen = {}}
  M.cancel_sector_watch(sq2)
  local g2 = groups_tbl[sq2.id]
  assert(g2 and g2.redeploy_hostile == true, "hostile redeploy armed")
  assert(M.task_ignores(m2[2], foes2[1]) == true, "quiet 18m rear enemy stays ignored during 7s hostile redeploy")
  F.advance(300)
  F.callbacks.npc_on_hit_callback(m2[1], 0.25, F.vec(0, 1), foes2[1], 1)
  assert(g2.redeploy_until == nil and M.task_ignores(m2[2], foes2[1]) == false,
    "hit on squadmate must break 7s hostile redeploy for whole squad")

  -- (2c) leader_ahead_disengage: quiet enemy at 55m ignored, active shooter (under_fire_from) overrides disengage!
  local hid_m = make_smart(x + 80, 220, "bandit", false, "rad_march_r9")
  local sq3, m3 = F.squad("r9_dis", x + 80, 0, 3, 0, nil)
  sq3.commander_id = function() return m3[1]:id() end
  sq3.assigned_target_id, sq3.gw_order_target, sq3.gw_order_at = hid_m, hid_m, F.time()
  local _, foes3 = F.enemies(x + 80, -55, 1)
  m3[1].pos = F.vec(x + 80, 60); m3[1].enemy = nil
  m3[2].pos = F.vec(x + 80, 0); m3[2].enemy = foes3[1]; m3[2].can_see = true
  roles_tbl[m3[2]:id()] = {role = "cover", anchor = m3[2]:level_vertex_id(), target_id = foes3[1]:id(), expire = F.time() + 6000}
  assert(M.task_ignores(m3[2], foes3[1]) == true, "quiet 55m enemy still disengages when leader >45m ahead")
  Q.on_hit(m3[2], foes3[1], F.time()) -- marks fired_at -> under_fire_from == true (without personal hit_at!)
  assert(M.task_ignores(m3[2], foes3[1]) == false,
    "active shooter (under_fire_from) must override leader_ahead_disengage")

  -- (2d) order_march_seen relaxes to 58m when visible enemy at 52m is actively firing toward squad
  local hid_o = make_smart(x + 120, 220, "bandit", false, "rad_ord_r9")
  local sq4, m4 = F.squad("r9_ord", x + 120, 0, 2, 0, nil)
  sq4.assigned_target_id, sq4.gw_order_target, sq4.gw_order_at = hid_o, hid_o, F.time()
  local _, foes4 = F.enemies(x + 120, 52, 1)
  m4[1].can_see = true
  foes4[1].direction = function() return F.vec(0, -1) end
  foes4[1].gun_state = 1
  assert(M.task_ignores(m4[1], foes4[1]) == true, "quiet non-firing enemy at 52m stays ignored (>42m order_march_seen)")
  Q.note_evidence(foes4[1]:id(), F.time())
  assert(M.task_ignores(m4[1], foes4[1]) == false,
    "actively firing enemy facing squad at 52m (<=58m) must NOT be ignored on ordered march")
end)

-- ============================================================================
-- 3. 3D sloped FIGHT.nav.walled, wall_blocks_threat, indoor_wall_blocked & WPN_hit
-- ============================================================================
case("R9_3_walled_slope_3d_wall_blocks_threat_and_wpn_hit", function(x)
  -- 26 deg Radar uphill slope: flat horizontal ray hits ground/hillside 2m ahead, pitched 3D ray clears!
  F.heights(function(_, pz) return -25.0 + math.max(0, pz) * 0.48 end)
  local p_lo = F.vec(x, 0); p_lo.y = -25.0
  local p_hi = F.vec(x, 25); p_hi.y = -25.0 + 25 * 0.48
  local p_imp = F.vec(x, 4); p_imp.y = -25.0 + 4 * 0.48

  local orig_pick = level.ray_pick_cover
  -- Simulate Radar hillside: horizontal rays (dir.y < 0.2) hit ground at d=2.2m (off-mesh hillside bank),
  -- while pitched uphill rays (dir.y >= 0.35) clear the slope!
  level.ray_pick_cover = function(from, dir, range)
    if dir and dir.y < 0.20 and range >= 2.0 then
      return 2.2
    end
    return -1
  end
  local orig_nv = FIGHT.nav.nearest_level
  FIGHT.nav.nearest_level = function() return nil end -- simulate off-mesh hillside bank where wall_hit cannot filter via AI mesh

  assert(FIGHT.nav.walled(p_lo, p_hi, 20) == false,
    "FIGHT.nav.walled on 26 deg outdoor slope must pitch 3D ray and clear hillside")
  assert(FIGHT.indoor_wall_blocked(p_lo, p_hi) == false,
    "FIGHT.indoor_wall_blocked on 26 deg outdoor slope must use 3D ray and NOT twist gaze away")

  -- Solid 3.5m vertical wall still blocks even on pitched 3D ray
  level.ray_pick_cover = function(from, dir, range)
    if dir and math.abs(dir.z) > 0.5 and range >= 2.0 then return 3.0 end
    return -1
  end
  assert(FIGHT.nav.walled(p_lo, p_hi, 20) == true,
    "solid vertical wall across 3D pitched ray must still return walled==true")

  -- Restore hooks and test wall_blocks_threat + outdoor near-miss WPN_hit when shooter is hidden behind cliff bend
  FIGHT.nav.nearest_level = orig_nv
  level.ray_pick_cover = orig_pick

  -- Solid cliff/wall at z=12 hides shooter at z=26 from npc at z=0, while bullet lands near npc at z=4 (same side!)
  F.walls({{x - 12, 12, x + 12, 12, 20.0}})
  local _, men = F.squad("r9_imp", x, 0, 2, 0)
  local _, foes = F.enemies(x, 26, 1)
  local npc, foe = men[1], foes[1]
  npc.pos = F.vec(x, 0); npc.pos.y = -25.0
  foe.pos = F.vec(x, 26); foe.pos.y = -25.0 + 26 * 0.48
  npc.can_see = false
  db.storage[foe:id()] = db.storage[foe:id()] or {object = foe}

  assert(M.wall_blocks_threat(npc, foe, nil) == true, "shooter behind solid cliff wall is wall-blocked")
  -- Near-miss impact at z=4 (same side of cliff, uphill on slope) -> 3D bullet_line clears -> NOT wall-blocked!
  assert(M.wall_blocks_threat(npc, foe, p_imp) == false,
    "near-miss WPN_hit on npc's side of sloped road must NOT be wall-blocked")
  -- Point-blank impact (<1.2m at npc's feet) -> NOT wall-blocked!
  local p_feet = F.vec(x, 0.8); p_feet.y = -24.6
  assert(M.wall_blocks_threat(npc, foe, p_feet) == false,
    "point-blank <1.2m WPN_hit must NOT be wall-blocked")

  -- Even if wall_blocks_threat is mocked true, outdoor close WPN_hit still applies under_fire & reveals shooter!
  local orig_wbt = M.wall_blocks_threat
  local orig_tac_gsc = Q.gw_squad_combat
  Q.gw_squad_combat = M
  M.wall_blocks_threat = function() return true end
  local revealed = false
  npc.make_object_visible_somewhen = function(_, w) if w == foe then revealed = true end end
  F.callbacks.npc_on_hear_callback(npc, foe:id(), "WPN_hit", 4 ^ 2, 1.0, p_imp)
  assert(Q.pressure(npc:id(), F.time()) >= 1.1 and Q.fired_at(npc:id(), foe:id(), F.time()),
    "outdoor close WPN_hit must apply pressure and note_shooter")
  assert(M.under_fire_from(npc, foe), "outdoor close WPN_hit must mark under_fire_from")
  assert(revealed == true, "outdoor close WPN_hit must reveal shooter via make_object_visible_somewhen")

  -- Distant through-wall WPN_hit (impact at foe's pos 26m away behind solid wall) stays suppressed!
  local npc2 = men[2]
  npc2.pos = F.vec(x + 2, 0); npc2.pos.y = -25.0; npc2.can_see = false
  F.callbacks.npc_on_hear_callback(npc2, foe:id(), "WPN_hit", 4 ^ 2, 1.0, foe.pos)
  assert(not Q.under_fire(npc2:id(), F.time()),
    "through-wall WPN_hit whose impact pos is 26m away across solid wall must NOT apply under_fire")
  M.wall_blocks_threat = orig_wbt
  Q.gw_squad_combat = orig_tac_gsc
end)

-- ============================================================================
-- 4. FIGHT.nav.crowd_steer_vid on curved Radar roads, density & cooldown
-- ============================================================================
case("R9_4_crowd_steer_curved_road_density_and_cooldown", function(x)
  -- Curved 24 deg uphill Radar road: direct(here, goal_vid) == false while road cell_width == 5 (< 8!)
  F.heights(function(_, pz) return -30.0 + math.max(0, pz) * 0.45 end)
  local sq1, m1 = F.squad("r9_cs1", x, 0, 2, 0)
  local sq2, m2 = F.squad("r9_cs2", x, 3.6, 2, 0) -- blocker 3.6m ahead (> old 2.8m, <= new 4.0m lookahead!)
  local runner, blocker = m1[1], m2[1]
  runner.pos = F.vec(x, 0); runner.pos.y = -30.0
  m1[2].pos = F.vec(x - 12, 0); m1[2].pos.y = -30.0
  blocker.pos = F.vec(x, 3.6); blocker.pos.y = -30.0 + 3.6 * 0.45
  m2[2].pos = F.vec(x + 12, 3.6); m2[2].pos.y = -30.0 + 3.6 * 0.45

  -- Goal is off to the right around a hairpin bend (direct == false); location_on_path points straight along +Z road
  local goal_vid = level.vertex_id(F.vec(x + 40, -10))
  local path_vid = level.vertex_id(F.vec(x, 8))
  runner.location_on_path = function() return path_vid end
  local orig_direct = FIGHT.nav.direct
  FIGHT.nav.direct = function(a, b)
    if b == goal_vid then return false end
    return orig_direct(a, b)
  end

  local tg = F.time()
  local sv = FIGHT.nav.crowd_steer_vid(runner, goal_vid, tg)
  assert(sv ~= nil,
    "crowd_steer_vid must steer on curved road (not direct, cell_width=5<8) with 3.6m ahead blocker")
  local sp = utils.level_vertex_position(sv)
  assert(sp.z >= 1.2 and math.abs(sp.x - x) >= 1.0,
    string.format("curved road steer must advance along location_on_path (+Z) and shift laterally, got (%.2f, %.2f)", sp.x - x, sp.z))

  -- Active curved steer is retained across ticks even though chord distance to hairpin goal_vid increases
  local sv_hold = FIGHT.nav.crowd_steer_vid(runner, goal_vid, tg + 300)
  assert(sv_hold == sv, "active curved crowd_steer_vid must be retained until reached or until_at expires")

  -- After until_at (1100ms) expires, cooldown is 600ms (not 2200ms), and side stays sticky for 3500ms!
  local cs = FIGHT.nav.crowd_steer[runner:id()]
  local sticky_side = cs.side
  assert(FIGHT.nav.crowd_steer_vid(runner, goal_vid, tg + 1200) == nil, "expired steer enters 600ms cooldown")
  assert(cs.check_at <= tg + 1200 + 600, "post-steer cooldown must be <=600ms, got " .. tostring(cs.check_at - (tg + 1200)))
  assert(cs.side_until >= tg + 3500, "sticky side bias must last 3500ms")
  local sv2 = FIGHT.nav.crowd_steer_vid(runner, goal_vid, tg + 1850)
  assert(sv2 ~= nil and FIGHT.nav.crowd_steer[runner:id()].side == sticky_side,
    "after 600ms cooldown crowd_steer_vid re-engages keeping sticky side")

  -- Soft crowd-density penalty: even when ALL candidate lanes have a stalker within 1.2m, picks least-crowded (not nil!)
  FIGHT.nav.crowd_steer = {}
  local _, crowd = F.squad("r9_crowd", x, 3, 6, 0)
  -- Pack 4 stalkers on right (+X) side and only 1 on left (-X) side so all candidates have nearby stalkers
  crowd[1].pos = F.vec(x + 2.5, 2.5); crowd[2].pos = F.vec(x + 3.0, 3.0)
  crowd[3].pos = F.vec(x + 2.0, 3.5); crowd[4].pos = F.vec(x + 3.5, 2.0)
  crowd[5].pos = F.vec(x - 2.6, 2.5); crowd[6].pos = F.vec(x - 3.2, 3.5)
  local sv_dense = FIGHT.nav.crowd_steer_vid(runner, goal_vid, tg + 6000)
  assert(sv_dense ~= nil, "crowded road must pick least-crowded candidate via soft penalty instead of nil")
  local sp_dense = utils.level_vertex_position(sv_dense)
  assert(sp_dense.x < x,
    string.format("soft crowd penalty must prefer less-crowded left side (<%.1f), got %.2f", x, sp_dense.x))

  -- Indoor walled_corridor (3m bunker tunnel) still skips crowd_steer_vid
  FIGHT.nav.crowd_steer = {}
  local orig_wc = FIGHT.nav.walled_corridor
  FIGHT.nav.walled_corridor = function() return true end
  assert(FIGHT.nav.crowd_steer_vid(runner, goal_vid, tg + 9000) == nil,
    "walled_corridor must skip crowd_steer_vid to preserve tunnel breach")
  FIGHT.nav.walled_corridor = orig_wc
  FIGHT.nav.direct = orig_direct
end)

-- ============================================================================
-- 5. Radar roadblock/gather, lanes.vertex fallback, approach_slot & yield
-- ============================================================================
case("R9_5_radar_gather_lane_offset_approach_slot_and_yield", function(x)
  -- (5a) hidden_gather_vid shifts laterally off road centerline when another friendly squad is within 25m
  -- Put a crest wall hiding target so sight_line == false at current lvid
  F.walls({{x - 20, 40, x + 20, 40, 4.0}})
  local _, m1 = F.squad("r9_g1", x, 0, 2, 0)
  local sq1 = get_object_squad(m1[1])
  local tpos = F.vec(x, 80)
  -- Single squad alone: stays at lvid
  local lone_vid = hidden_gather_fn(m1[1], tpos, m1[1]:level_vertex_id(), sq1)
  assert(lone_vid == m1[1]:level_vertex_id(), "lone hidden squad keeps current lvid")
  -- Add another friendly squad 6m away: must shift laterally >= 2.5m off centerline!
  local _, m2 = F.squad("r9_g2", x, -6, 2, 0)
  local shift_vid = hidden_gather_fn(m1[1], tpos, m1[1]:level_vertex_id(), sq1)
  local shift_p = utils.level_vertex_position(shift_vid)
  assert(shift_vid ~= m1[1]:level_vertex_id() and math.abs(shift_p.x - x) >= 2.5,
    string.format("hidden_gather_vid with nearby friendly squad must shift laterally >=2.5m, got dx=%.2f",
      math.abs(shift_p.x - x)))
  F.walls({})

  -- (5b) lanes.vertex fallback yields 4..10m road-edge offset when direct(base, vid) fails over 100m curve
  local hid_t, smart_t = make_smart(x, 120, "bandit", false, "rad2_loner_0002")
  lanes_tbl.by_target[hid_t] = {dir = F.vec(0, 1), perp = F.vec(1, 0), pos = smart_t.position}
  local a_rec = {target = hid_t, lane = 18}
  local orig_direct = FIGHT.nav.direct
  FIGHT.nav.direct = function(u, v)
    -- Simulate curved road: base->18m fails direct, base->6m road edge succeeds direct(origin, cv) only on fallback
    if u == smart_t.m_level_vertex_id then
      local vp = utils.level_vertex_position(v)
      return vp and math.abs(vp.x - x) <= 10.5
    end
    return orig_direct(u, v)
  end
  local lvid_fb = lanes_tbl.vertex(m1[1], a_rec, smart_t)
  FIGHT.nav.direct = orig_direct
  assert(lvid_fb ~= nil, "lanes.vertex must return road-edge lateral offset fallback on curved road")
  local lp_fb = utils.level_vertex_position(lvid_fb)
  assert(math.abs(lp_fb.x - x) >= 3.0 and math.abs(lp_fb.x - x) <= 10.5,
    string.format("lanes.vertex fallback must land 3..10m off centerline, got %.2f", math.abs(lp_fb.x - x)))

  -- (5c) approach_slot on 29 deg Radar ridge (other_storey==true, steep_vertical==false) keeps wide formation!
  F.heights(function(_, pz) return -20.0 + math.max(0, pz) * 0.56 end) -- 29.2 deg ridge
  local hid_r, smart_r = make_smart(x + 40, 120, "bandit", false, "rad_antenna_camper", 47.0)
  local sq_r, mr = F.squad("r9_ridge", x + 40, 0, 3, 0)
  sq_r.assigned_target_id = hid_r
  mr[1].pos = F.vec(x + 40, 7.2); mr[1].pos.y = -20.0 + 7.2 * 0.56 -- dy=4.03m > storey_gap=2.5, horiz=7.2 < 4.03*2.1=8.46 -> other_storey=true!
  mr[2].pos = F.vec(x + 40, 0);   mr[2].pos.y = -20.0
  mr[3].pos = F.vec(x + 40, 0);   mr[3].pos.y = -20.0
  assert(FIGHT.nav.other_storey(mr[2]:position(), mr[1]:position()) == true, "sanity: 29 deg ridge triggers other_storey")
  assert(FIGHT.nav.steep_vertical(mr[2]:position(), mr[1]:position(), FIGHT.storey_gap) == false,
    "sanity: 29 deg ridge is NOT steep_vertical")
  approaches_tbl[sq_r.id] = {
    target = hid_r, target_pos = smart_r.position, phase = "advance",
    dir = F.vec(0, 1), pos = mr[1]:position(), vid = mr[1]:level_vertex_id(),
    column_dist = 0, updated = F.time(),
  }
  local slot2 = M.approach_slot(sq_r, mr[2], mr[1])
  local sp2 = slot2 and utils.level_vertex_position(slot2)
  assert(sp2 and math.abs(sp2.x - (x + 40)) >= 1.5,
    string.format("29 deg ridge approach_slot must stay in wide formation (not single-file column), got dx=%.2f",
      sp2 and math.abs(sp2.x - (x + 40)) or -1))

  -- (5d) request_yield_target on 27 deg slope (dy=1.1m > old 0.75m) & check_yield early clear when requester passes >2.5m
  F.heights(function(_, pz) return -20.0 + math.max(0, pz) * 0.51 end)
  local _, my1 = F.squad("r9_yreq", x + 80, 0, 1, 0)
  local _, my2 = F.squad("r9_yblk", x + 80, 1.5, 1, 0)
  local req_npc, blk_npc = my1[1], my2[1]
  req_npc.pos = F.vec(x + 80, 0); req_npc.pos.y = -20.0
  blk_npc.pos = F.vec(x + 80, 1.5); blk_npc.pos.y = -20.0 + 1.5 * 0.51
  blk_npc.movement_type = function() return 2 end -- move.stand
  local y_ok = FIGHT.nav.request_yield_target(req_npc, blk_npc, F.vec(0, 1), F.time())
  assert(y_ok == true, "request_yield_target must succeed on 27 deg uphill slope")
  assert(FIGHT.nav.check_yield(blk_npc, F.time() + 100) ~= nil, "yield stays active while requester is behind")
  -- Move requester 3.0m past blocker's original position along axis (+Z)
  req_npc.pos = F.vec(x + 80, 4.6); req_npc.pos.y = -20.0 + 4.6 * 0.51
  assert(FIGHT.nav.check_yield(blk_npc, F.time() + 200) == nil,
    "check_yield must clear yield early once requester passes >2.5m ahead of origin")
end)

-- ============================================================================
-- 6. Performance caps: update_squad upd_count>=2, close_def_shot 500ms dedup, ladder_ends
-- ============================================================================
case("R9_6_perf_caps_upd_count_close_def_bcast_and_ladder_ends", function(x)
  -- (6a) update_squad enforces FIGHT.upd_count >= 2 even when g.next_update == 0
  local _, s1m = F.squad("r9_u1", x, 0, 2, 0)
  local _, s2m = F.squad("r9_u2", x + 20, 0, 2, 0)
  local _, s3m = F.squad("r9_u3", x + 40, 0, 2, 0)
  local _, foes = F.enemies(x + 20, 30, 1)
  F.engage(s1m, foes); F.engage(s2m, foes); F.engage(s3m, foes)
  local sq1, sq2, sq3 = get_object_squad(s1m[1]), get_object_squad(s2m[1]), get_object_squad(s3m[1])
  groups_tbl[sq1.id] = {name = "r9_u1", seen = {}, next_update = 0}
  groups_tbl[sq2.id] = {name = "r9_u2", seen = {}, next_update = 0}
  groups_tbl[sq3.id] = {name = "r9_u3", seen = {}, next_update = 0}
  local cur_frame = 777
  local orig_dev = device
  device = function() return {frame = cur_frame} end
  FIGHT.upd_frame, FIGHT.upd_count = nil, nil
  F.callbacks.npc_on_update(s1m[1])
  F.callbacks.npc_on_update(s2m[1])
  F.callbacks.npc_on_update(s3m[1])
  assert(roles_tbl[s1m[1]:id()] ~= nil and roles_tbl[s2m[1]:id()] ~= nil,
    "first 2 next_update==0 squads must wake immediately in same frame (R7_5 preserved)")
  assert(roles_tbl[s3m[1]:id()] == nil,
    "3rd next_update==0 squad in same frame must defer until next frame (upd_count>=2 cap)")
  cur_frame = 778
  F.callbacks.npc_on_update(s3m[1])
  assert(roles_tbl[s3m[1]:id()] ~= nil, "deferred 3rd squad must wake immediately on next frame")
  device = orig_dev

  -- (6b) close_def_shot broadcast is throttled per (def_sid, who_id) for 500ms
  local sid = make_smart(x + 100, 0, "csky", true, "r9_def_base")
  local _, d1m = F.squad("r9_d1", x + 100, 4, 1, 1, sid)
  local _, d2m = F.squad("r9_d2", x + 102, 4, 1, 1, sid)
  local _, d3m = F.squad("r9_d3", x + 104, 4, 1, 1, sid)
  get_object_squad(d1m[1]).assigned_target_id = sid
  get_object_squad(d2m[1]).assigned_target_id = sid
  get_object_squad(d3m[1]).assigned_target_id = sid
  d1m[1].can_see, d2m[1].can_see, d3m[1].can_see = false, false, false
  local _, dfoes = F.enemies(x + 100, 20, 1)
  local dfoe = dfoes[1]
  dfoe.gun_state = 12
  dfoe.direction = function() return F.vec(0, -1) end
  db.storage[dfoe:id()] = db.storage[dfoe:id()] or {object = dfoe}
  local d3_reveals = 0
  d3m[1].make_object_visible_somewhen = function() d3_reveals = d3_reveals + 1 end
  F.callbacks.npc_on_hear_callback(d1m[1], dfoe:id(), "WPN_shoot", 16 ^ 2, 1.0, dfoe.pos)
  assert(d3_reveals == 1, "first close_def_shot must broadcast reveal to garrison ally")
  F.advance(100)
  F.callbacks.npc_on_hear_callback(d2m[1], dfoe:id(), "WPN_shoot", 16 ^ 2, 1.0, dfoe.pos)
  assert(d3_reveals == 1, "second close_def_shot within 500ms must skip redundant OnlineStalkers broadcast")
  F.advance(500)
  F.callbacks.npc_on_hear_callback(d2m[1], dfoe:id(), "WPN_shoot", 16 ^ 2, 1.0, dfoe.pos)
  assert(d3_reveals == 2, "close_def_shot after 500ms cooldown must broadcast again")

  -- (6c) ladder_ends: 28 deg hillside (dy=0.38m/0.7m cell < 0.75m) triggers 0 FIGHT.nav.ladder calls;
  --      and FIGHT.defense.overwatch scans at most 1 uncompleted area per call (not 7!)
  F.heights(function(_, pz) return -30.0 + math.max(0, pz) * 0.54 end) -- 28.4 deg slope
  local lad_calls = 0
  local orig_lad = FIGHT.nav.ladder
  FIGHT.nav.ladder = function(...)
    lad_calls = lad_calls + 1
    return orig_lad(...)
  end
  for _ = 1, 5 do FIGHT.nav.ladder_ends(F.vec(x + 200, 20)) end
  FIGHT.nav.ladder = orig_lad
  assert(lad_calls == 0,
    "ladder_ends on 28.4 deg continuous hillside must trigger 0 FIGHT.nav.ladder calls (step_rise=0.75), got " .. lad_calls)

  -- Verify scan_ladders inside FIGHT.defense.overwatch calls FIGHT.nav.ladder_ends at most ONCE per invocation
  F.heights(nil)
  local le_calls = 0
  local orig_le = FIGHT.nav.ladder_ends
  FIGHT.nav.ladder_ends = function(...)
    le_calls = le_calls + 1
    return nil -- uncompleted area
  end
  local sid_ow = make_smart(x + 300, 0, "csky", true, "r9_ow_cap")
  local _, owm = F.squad("r9_ow", x + 300, 15, 1, 1, sid_ow)
  owm[1].weapon_name = "wpn_ak74m_n|pso2"
  FIGHT.defense.overwatch({name = "r9_ow"}, owm[1], F.smarts[sid_ow].position, F.vec(x + 300, 65), {}, F.time(), F.smarts[sid_ow], 100, true, false)
  FIGHT.nav.ladder_ends = orig_le
  assert(le_calls == 1,
    "scan_ladders must scan at most 1 uncompleted area per call instead of 7, got " .. le_calls)
end)

-- ============================================================================
-- 7. Pure CRLF & OpenXRay +2 local caps
-- ============================================================================
case("R9_7_crlf_and_openxray_local_caps", function()
  local specs = {
    {path = "gamedata/scripts/gw_squad_combat.script", max_locals = 185},
    {path = "gamedata/scripts/gw_squad_tactics.script", max_locals = 198},
  }
  local ju = require("jit.util")
  for _, sp in ipairs(specs) do
    local f = assert(io.open(sp.path, "rb"))
    local raw = f:read("*a")
    f:close()
    local crlf = 0
    for _ in raw:gmatch("\r\n") do crlf = crlf + 1 end
    local lf_total = 0
    for _ in raw:gmatch("\n") do lf_total = lf_total + 1 end
    local cr_total = 0
    for _ in raw:gmatch("\r") do cr_total = cr_total + 1 end
    assert(lf_total == crlf and cr_total == crlf,
      string.format("%s must be pure CRLF (crlf=%d lf=%d cr=%d)", sp.path, crlf, lf_total, cr_total))
    local chunk, err = loadfile(sp.path)
    assert(chunk, sp.path .. " compile error: " .. tostring(err))
    local slots = ju.funcinfo(chunk).stackslots
    assert(slots <= sp.max_locals,
      string.format("%s stackslots %d exceeds cap %d", sp.path, slots, sp.max_locals))
  end
end)

print("ALL R9 RADAR HILL COMBAT & CROWD TESTS PASSED (" .. passed .. " cases)")

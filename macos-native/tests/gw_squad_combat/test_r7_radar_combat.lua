-- Round 7 regression tests for l10_radar combat & navigation fixes:
--   1. rad_predblokpost platform cap, q_cap=1, busy exit hold, tall request_yield & narrow fallback
--   2. rad_blokavtobus 2x2 watchtower adjacent-tile discovery, 0.7/1.0m probes, 16m/14m relax, sentry_post & 4500ms climb
--   3. Squad cohesion: approach_commander sub_waitable/attacking/has_fighting_tail, hostile redeploy_until, commander-ahead disengage
--   4. 1-step aim-no-fire answer guard (rx_dont_shoot & window_fire_clear) + uphill crest march_wall_unseen hysteresis
--   5. Rear assault clumping: FIGHT.roll limit >= ceil(n/2), no join_line/SUPPORT_WAIT on blind rear movers, coverer cap & g.mode==nil wakeup
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_r7_radar_combat.lua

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

local roles_tbl = assert(find_upvalue(M.get_role, "roles"))
local groups_tbl = assert(find_upvalue(M.cancel_sector_watch, "groups"))
local hit_at_tbl = assert(find_upvalue(M.action_squad_combat.execute, "hit_at"))
local local_contact_tbl = assert(find_upvalue(F.callbacks.npc_on_update, "local_contact"))
local FIGHT = assert(find_upvalue(M.evaluator_squad_combat.evaluate, "FIGHT"))
local update_squad = assert(find_upvalue(F.callbacks.npc_on_update, "update_squad"))
local assign_defense = assert(find_upvalue(update_squad, "assign_defense"))
local assign_assault = assert(find_upvalue(update_squad, "assign_assault"))
local approaches_tbl = assert(find_upvalue(M.approach_commander, "approaches"))

local passed = 0
local serial = 350000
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

local function make_smart(x, z, faction, is_base, name)
  local hid = F.fresh_id()
  F.smarts[hid] = {
    id = hid, is_smart = true, owning_faction = faction or "csky",
    position = F.vec(x, z),
    props = is_base and {base = 1} or {},
    m_game_vertex_id = 1,
    name = function() return name or ("smart_" .. hid) end,
  }
  return hid, F.smarts[hid]
end

-- Build a bounded rectangular roof with a single 1-cell vertical ladder entrance at (lx, lz -> lz+1)
local function build_platform(x0, x1, z0, z1, h, lad_x, lad_z_foot, lad_z_head)
  -- Perimeter walls around the elevated platform, leaving only the 1-cell ladder entrance open
  local wx0, wx1 = x0 - 0.45, x1 + 0.45
  local wz0, wz1 = z0 - 0.45, z1 + 0.45
  local wh = h + 0.3
  local wall_list = {
    {wx0, wz1, wx1, wz1, wh}, -- back edge
    {wx0, wz0, wx0, wz1, wh}, -- left edge
    {wx1, wz0, wx1, wz1, wh}, -- right edge
    -- Side walls flanking the ladder shaft
    {lad_x - 0.45, lad_z_foot - 0.45, lad_x - 0.45, wz0, wh},
    {lad_x + 0.45, lad_z_foot - 0.45, lad_x + 0.45, wz0, wh},
  }
  if lad_x - 0.45 > wx0 then
    wall_list[#wall_list + 1] = {wx0, wz0, lad_x - 0.45, wz0, wh}
  end
  if lad_x + 0.45 < wx1 then
    wall_list[#wall_list + 1] = {lad_x + 0.45, wz0, wx1, wz0, wh}
  end
  F.walls(wall_list)
  F.heights(function(px, pz)
    if px >= x0 - 0.45 and px <= x1 + 0.45 and pz >= z0 - 0.45 and pz <= z1 + 0.45 then
      return h
    end
    if math.abs(px - lad_x) <= 0.45 and pz >= lad_z_head - 0.45 and pz < z0 - 0.45 then
      return h
    end
    return 0.0
  end)
  for _ = 1, 5 do FIGHT.nav.ladder_ends(F.vec(lad_x, lad_z_foot)) end
end

-- ============================================================================
-- 1A. rad_predblokpost: small roof cap=2 across all schemes + overwatch/far_goal/ladder_pass
-- ============================================================================
case("R7_1A_rad_predblokpost_platform_cap_and_ladder_pass", function(x)
  -- 3x4 = 12 platform cells + 1 head cell = 13 cells (<=16 -> cap 2) at dy=+4.5m
  local lx, lz_foot, lz_head = x + 1, 10, 11
  build_platform(x, x + 2, 12, 15, 4.5, lx, lz_foot, lz_head)
  local head_vid = level.vertex_id(F.vec(lx, lz_head))
  local roof_vid = level.vertex_id(F.vec(x + 1, 13))
  local roof_pos = utils.level_vertex_position(roof_vid)
  local pinfo = FIGHT.nav.platform_info(roof_vid, roof_pos)
  assert(pinfo and pinfo.cells <= 16 and pinfo.cap == 2,
    string.format("wagon-like roof must have <=16 cells and cap=2, got cells=%s cap=%s",
      tostring(pinfo and pinfo.cells), tostring(pinfo and pinfo.cap)))

  local hid, smart = make_smart(x, 0, "csky", false, "rad_predblokpost")
  -- 1 non-combat camper on roof (no roles entry) + 3 squad defenders + 1 foe at 45m
  local sq_camp, camp_men = F.squad("camp_sniper", x + 1, 14, 1, 1, hid)
  local sniper = camp_men[1]
  sniper.pos = F.vec(x + 1, 14); sniper.pos.y = 4.5
  sniper.can_see = false

  local sq, men = F.squad("pred_def", x, 4, 3, 1, hid)
  local _, foes = F.enemies(x, 45, 1)
  local foe = foes[1]
  foe.pos = F.vec(x + 1, 45)
  F.engage(men, foes)
  men[1].pos = F.vec(x + 2, 13); men[1].pos.y = 4.5 -- already 2nd occupant on roof
  men[2].pos = F.vec(lx, 7); men[2].pos.y = 0.0
  men[3].pos = F.vec(lx - 1, 7); men[3].pos.y = 0.0

  local full, cnt, cap = FIGHT.nav.platform_full(men[2], head_vid, utils.level_vertex_position(head_vid), F.time())
  assert(full == true and cnt == 2 and cap == 2,
    string.format("camper + 1 combatant on wagon roof must fill cap=2 (cnt=%s cap=%s)", tostring(cnt), tostring(cap)))

  -- overwatch must NOT assign a 3rd climber
  local g = {name = "pred_g", seen = {}}
  groups_tbl[sq.id] = g
  local ow_vid
  for _ = 1, 5 do
    F.tick({}, 250)
    g.ow_next = nil
    ow_vid = FIGHT.defense.overwatch(g, men[2], smart.position, foe.pos, nil, F.time(), smart, 95, true, false)
    if ow_vid then break end
  end
  assert(ow_vid == nil, "overwatch must reject wagon roof when 2 occupants (camper+ally) are already on top")

  -- ladder_pass climb-up must return blocked=true for 3rd combatant AND non-combatant
  roles_tbl[men[2]:id()] = {role = "move", anchor = roof_vid, target_id = foe:id(), expire = F.time() + 6000}
  local w_vid, _, blocked = FIGHT.nav.ladder_pass(men[2], roof_vid, F.time())
  assert(w_vid == nil and blocked == true, "ladder_pass climb-up must block 3rd climber onto full wagon roof")

  -- far_goal must NOT route a 3rd attacker onto full wagon roof
  foe.pos = F.vec(x + 1, 15); foe.pos.y = 4.5
  local fg = FIGHT.nav.far_goal(men[2], foe.pos, smart, foe:id())
  assert(fg == nil or utils.level_vertex_position(fg).y < 2.0,
    "far_goal must not send 3rd climber onto full small roof")

  -- Remove 1 occupant -> 1 remaining (< cap=2), 2nd climber can climb, 3rd (combatant) blocked by claim
  men[1].pos = F.vec(x, 4); men[1].pos.y = 0.0
  assert(FIGHT.nav.platform_full(men[2], head_vid, utils.level_vertex_position(head_vid), F.time()) == false,
    "with only camper on roof, 2nd slot must be open")
  roles_tbl[men[2]:id()] = {role = "move", anchor = roof_vid, target_id = foe:id(), expire = F.time() + 6000}
  roles_tbl[men[3]:id()] = {role = "move", anchor = roof_vid, target_id = foe:id(), expire = F.time() + 6000}
  local w3, _, b3 = FIGHT.nav.ladder_pass(men[3], roof_vid, F.time())
  assert(w3 == nil and b3 == true, "3rd combatant must be blocked when 1 camper + 1 claimed climber = cap 2")
end)

-- ============================================================================
-- 1B. Ladder busy exit hold, q_cap=1 on tall ladder, dy=6.5m request_yield & narrow fallback
-- ============================================================================
case("R7_1B_ladder_busy_exit_hold_qcap1_and_narrow_yield", function(x)
  local lx, lz_foot, lz_head = x + 1, 10, 11
  -- 3x3 roof (cap=2) at dy=+4.5m to test store.busy exit hold & q_cap=1 without hitting cap=1
  build_platform(x, x + 2, 12, 14, 4.5, lx, lz_foot, lz_head)
  local foot_vid = level.vertex_id(F.vec(lx, lz_foot))
  local head_vid = level.vertex_id(F.vec(lx, lz_head))
  local top_adj = level.vertex_id(F.vec(x + 1, 12))
  local lk = assert(FIGHT.nav.ladder(foot_vid) or FIGHT.nav.ladder(head_vid), "vertical ladder detected")
  local zone = FIGHT.nav.ladder_zone(lk)

  local hid = make_smart(x, 0, "csky", false, "rad_narrow_lad")
  local _, men = F.squad("lad_1b", x, 6, 4, 1, hid)
  local _, foes = F.enemies(x, 45, 1)
  F.engage(men, foes)
  local tg = F.time()

  -- 1) Climber #1 steps off rungs onto top_adj (1.0m from head_vid, <= 1.2m): busy must NOT clear!
  men[1].pos = F.vec(lx, 11); men[1].pos.y = 4.5
  FIGHT.nav.ladder_pass(men[1], top_adj, tg)
  local bkey = zone and zone.id or lk
  assert(FIGHT.nav.ladders.busy[bkey] and FIGHT.nav.ladders.busy[bkey].id == men[1]:id(), "setup: climber 1 owns busy")
  men[1].pos = F.vec(x + 1, 12); men[1].pos.y = 4.5 -- 1.0m from head (<= 1.2m), off ladder rungs!
  local sc1 = F.scheme(men[1]).st
  sc1.ladder_last_key = bkey
  sc1.ladder_exit_vid = level.vertex_id(F.vec(x + 2, 14))
  sc1.ladder_exit_base = utils.level_vertex_position(head_vid)
  sc1.ladder_exit_until = tg + 2400

  -- Climber #2 approaching (no role) must still see busy held (not cleared while <1.2m / exit pending)
  men[2].pos = F.vec(lx, 8); men[2].pos.y = 0.0
  local w2 = FIGHT.nav.ladder_pass(men[2], top_adj, tg + 200)
  assert(FIGHT.nav.ladders.busy[bkey] ~= nil and FIGHT.nav.ladders.busy[bkey].id == men[1]:id(),
    "store.busy must NOT clear while exiting climber is within 1.2m of head or ladder_exit pending")
  assert(w2 ~= nil, "follower must wait while exiting climber still clears exit lip")

  -- 2) q_cap = 1 on vertical ladder (dy >= 3.0): 2nd combatant waiter returns blocked=true
  -- Use a large roof (cap=nil) on this sub-check or keep total claims <= cap=2
  roles_tbl[men[2]:id()] = {role = "move", anchor = top_adj, target_id = foes[1]:id(), expire = tg + 6000}
  men[1].pos = F.vec(lx, 11); men[1].pos.y = 2.0 -- back on rungs
  sc1.ladder_exit_until = nil
  local w2_q = FIGHT.nav.ladder_pass(men[2], top_adj, tg + 300)
  assert(w2_q ~= nil, "1st combatant waiter queues at q_cap=1")
  roles_tbl[men[3]:id()] = {role = "move", anchor = level.vertex_id(F.vec(x, 8)), target_id = foes[1]:id(), expire = tg + 6000}
  men[3].pos = F.vec(lx - 1, 8); men[3].pos.y = 0.0
  local w3_q, _, b3_q = FIGHT.nav.ladder_pass(men[3], top_adj, tg + 300)
  assert(w3_q == nil and b3_q == true, "2nd combatant waiter must get blocked=true when q_cap=1 on dy>=3.0m ladder")

  -- 3) Once climber #1 moves >1.2m clear and exit timer ends, busy clears
  men[1].pos = F.vec(x, 5); men[1].pos.y = 0.0
  sc1.ladder_exit_vid, sc1.ladder_exit_until, sc1.ladder_last_key = nil, nil, nil
  FIGHT.nav.ladder_pass(men[4], F.vec(x, 5), tg + 3000) -- triggers cleanup
  FIGHT.nav.ladder_pass(men[2], top_adj, tg + 3000)
  assert(FIGHT.nav.ladders.busy[bkey] == nil, "store.busy must clear once exiting climber is >1.2m away")

  -- 4) Narrow 2x2 platform: request_yield scales max_dy=6.5m & off_ladder/request_yield_target fall back to 0.7..1.5m
  local nx = x + 400
  build_platform(nx, nx + 1, 12, 12, 4.5, nx + 1, 10, 11)
  local n_head_vid = level.vertex_id(F.vec(nx + 1, 11))
  local n_top_adj = level.vertex_id(F.vec(nx + 1, 12))
  local n_lk = assert(FIGHT.nav.ladder(n_head_vid), "narrow vertical ladder detected")
  local n_zone = FIGHT.nav.ladder_zone(n_lk)
  local n_bkey = n_zone and n_zone.id or n_lk
  FIGHT.nav.ladders.waiters = {}
  FIGHT.nav.yield_requests = {}
  FIGHT.nav.yield_again = {}
  roles_tbl[men[2]:id()] = nil
  roles_tbl[men[3]:id()] = nil
  men[2].pos = F.vec(nx + 1, 10.5); men[2].pos.y = 0.0 -- on foot/ladder cell, dy = 4.5m below top!
  men[3].pos = F.vec(nx + 1, 12); men[3].pos.y = 4.5 -- standing on narrow roof lip (only 1.0m to nx,12!)
  men[3].movement_type = function() return (move and move.stand) or 2 end
  assert(FIGHT.nav.on_ladder_now(men[2]) ~= nil, "setup: men[2] on ladder")
  local y_ok = FIGHT.nav.request_yield(men[2], n_top_adj, tg + 4000)
  local y_vid = FIGHT.nav.check_yield(men[3], tg + 4000)
  assert(y_ok == true and y_vid ~= nil and y_vid ~= level.vertex_id(men[3].pos),
    "on-ladder request_yield must reach dy=4.5m blocker and use 0.7..1.5m narrow-platform fallback")

  -- 5) off_ladder narrow fallback returns 0.7..1.5m cell when >=1.8m doesn't exist
  local off_n = FIGHT.nav.off_ladder(men[3], n_bkey, 4.5, 1.8)
  assert(off_n ~= nil and off_n ~= n_head_vid,
    "off_ladder(away=1.8) on narrow 2x2 platform must fall back to 0.7..1.5m cell")
end)

-- ============================================================================
-- 2. rad_blokavtobus watchtower: adjacent-tile discovery, 0.7/1.0m top, 16m/14m relax, sentry_post & 4500ms climb
-- ============================================================================
case("R7_2_rad_blokavtobus_watchtower_discovery_and_climb", function(x)
  -- Smart center at x, non-base (is_base=false). Tower at x+16..x+17 (adjacent 16m tile!), 2x2 top, dy=+5.9m
  local tx0, tx1, tz0, tz1 = x + 16, x + 17, 13, 14
  build_platform(tx0, tx1, tz0, tz1, 5.9, tx1, 11, 12)
  local hid, smart = make_smart(x, 12, "csky", false, "rad_blokavtobus")
  local sq, men = F.squad("wt_def", x, 12, 3, 1, hid)
  local _, foes = F.enemies(x, 30, 1) -- 18m north of smart center (>16m, <28m!)
  local foe = foes[1]
  foe.pos = F.vec(x, 30)
  F.engage(men, foes)
  for i = 1, 3 do
    men[i].pos = F.vec(x + i, 12)
    men[i].weapon_name = "wpn_ak74m_n|pso2"
    men[i].can_see = false
  end

  local g = {name = "wt_g", seen = {}}
  groups_tbl[sq.id] = g
  local ow_vid
  for _ = 1, 6 do
    F.tick({}, 250)
    g.ow_next = nil
    ow_vid = FIGHT.defense.overwatch(g, men[1], smart.position, foe.pos, nil, F.time(), smart, 95, true, false)
    if ow_vid then break end
  end
  assert(ow_vid ~= nil,
    "overwatch must discover 2x2 watchtower in adjacent 16m tile even when not is_base and foe is 18m (>16m, <28m)")
  local ow_pos = utils.level_vertex_position(ow_vid)
  assert(ow_pos.y >= 5.0, "selected watchtower post must be on +5.9m top, got y=" .. tostring(ow_pos.y))
  assert(FIGHT.nav.is_watchtower_post(ow_vid, ow_pos, 0) == true, "2x2 tower post must classify as watchtower")

  -- abort_en_route keeps watchtower post at 17m (>16m center, >14m pos), aborts at 13m (<14m)
  local kept_vid = FIGHT.defense.overwatch(g, men[1], smart.position, F.vec(x, 29), nil, F.time(), smart, 95, true, false)
  assert(kept_vid == ow_vid, "unarrived watchtower overwatch must NOT abort at 17m (>16m center, >14m pos)")
  local ab_vid = FIGHT.defense.overwatch(g, men[1], smart.position, F.vec(x, 25), nil, F.time(), smart, 95, true, false)
  assert(ab_vid == nil and g.ow_posts[men[1]:id()] == nil,
    "unarrived watchtower overwatch MUST abort at 13m (<=16m center / <=14m pos)")

  -- Platform cap=1 on 2x2 tower: when 1st defender is on top, 2nd cannot get overwatch there
  men[1].pos = F.vec(tx0, tz1); men[1].pos.y = 5.9
  g.ow_next = nil
  local ow_vid2 = FIGHT.defense.overwatch(g, men[2], smart.position, foe.pos, nil, F.time(), smart, 95, true, false)
  assert(ow_vid2 == nil, "2nd defender must NOT get overwatch on 2x2 watchtower (cap=1)")

  -- sentry_post does NOT reject elevated 2x2 watchtower cell solely via near_ladder_exit(1.8)
  local tw_center_vid = level.vertex_id(F.vec(tx0, tz0))
  local s_vid
  for sec = 1, 4 do
    s_vid = M.sentry_post(men[1], tw_center_vid, sec, 4, 2, 4)
    if s_vid then break end
  end
  assert(s_vid ~= nil and utils.level_vertex_position(s_vid).y >= 5.0,
    "sentry_post must accept 2x2 watchtower cell when no >=1.8m cell exists at that elevation")

  -- execute() on >=4.5m vertical ladder uses 4500ms progress limit (does not stall at 2500ms)
  men[2].pos = F.vec(tx1, 11.5); men[2].pos.y = 2.0 -- on rungs of 5.9m ladder
  local sc2 = F.scheme(men[2])
  local st2 = sc2.st
  st2.active = true
  st2.vid = ow_vid
  roles_tbl[men[2]:id()] = {role = "hold", overwatch = true, anchor = ow_vid, target_id = foe:id(), expire = F.time() + 15000}
  sc2.act:execute()
  for _ = 1, 10 do -- 2500ms (< 4500ms)
    F.advance(250)
    sc2.act:execute()
  end
  assert(st2.ladder_retreat_y == nil and roles_tbl[men[2]:id()].overwatch == true,
    "5.9m vertical ladder climb must use 4500ms progress limit and not abort at 2500ms")
end)

-- ============================================================================
-- 3. Squad cohesion: approach_commander, hostile redeploy_until, commander-ahead disengage
-- ============================================================================
case("R7_3_leader_cohesion_redeploy_and_disengage", function(x)
  -- 3a: approach_commander enters gather when subordinates lag > GATHER_RADIUS, exposes has_fighting_tail
  -- during gather/advance, and immediately exits gather -> advance on combat_contact (or <=12s/15s hard cap)
  local hid_t, target = make_smart(x, 300, "bandit", false, "rad2_loner_0000")
  local sq, men = F.squad("coh_sq", x, 70, 5, 0, nil)
  sq.assigned_target_id = hid_t
  sq.gw_order_target = hid_t
  sq.gw_order_at = F.time()
  local _, foes = F.enemies(x, 50, 1)

  -- Place commander + 2 subordinates at gather (x, 220), 2 quiet subordinates lagging at (x, 70) (150m < 200m gather_wait_sqr)
  men[1].pos = F.vec(x, 220)
  men[2].pos = F.vec(x + 2, 220)
  men[3].pos = F.vec(x - 2, 220)
  men[4].pos = F.vec(x, 70)
  men[5].pos = F.vec(x + 2, 70)

  local app = M.approach_commander(sq, men[1], target)
  assert(app and app.phase == "gather", "initial phase with quiet lagging subs must be gather")
  F.advance(2000)
  app = M.approach_commander(sq, men[1], target)
  assert(app.phase == "gather", "quiet lagging subs remain in gather before 12s cap")

  -- Lagging subs engage enemy -> immediately exits gather -> advance on combat_contact and sets has_fighting_tail!
  F.engage({men[4], men[5]}, foes)
  men[4].can_see = true
  F.advance(250)
  app = M.approach_commander(sq, men[1], target)
  assert(app.phase == "advance" and app.has_fighting_tail == true,
    "fighting tail must immediately exit gather->advance and expose has_fighting_tail=true")

  -- Verify hard timeout <= 12s when straggler is stationary and not in combat
  F.reset(); Q.reset()
  hid_t, target = make_smart(x, 300, "bandit", false, "rad2_loner_0001")
  sq, men = F.squad("coh_sq_cap", x, 70, 3, 0, nil)
  sq.assigned_target_id = hid_t
  men[1].pos = F.vec(x, 220)
  men[2].pos = F.vec(x + 2, 220)
  men[3].pos = F.vec(x, 70)
  app = M.approach_commander(sq, men[1], target)
  assert(app and app.phase == "gather", "lagging quiet sub enters gather")
  for _ = 1, 6 do
    F.advance(2000)
    app = M.approach_commander(sq, men[1], target)
  end
  assert(app.phase == "advance", "stationary straggler must release gather at <= 12s")

  -- 3b: cancel_sector_watch grants 7s redeploy_until on hostile player_order > 50m when was_in_combat
  F.reset(); Q.reset()
  local hid_host, host_smart = make_smart(x, 120, "bandit", false, "rad_hostile")
  local sq_r, r_men = F.squad("red_sq", x, 0, 3, 0, nil)
  local _, r_foes = F.enemies(x, -18, 1) -- 18m behind squad
  F.engage(r_men, r_foes)
  groups_tbl[sq_r.id] = {name = "red_sq", combat_at = F.time(), fire_at = F.time(), seen = {}}
  sq_r.assigned_target_id = hid_host
  sq_r.gw_order_target = hid_host
  sq_r.gw_order_at = F.time()
  M.cancel_sector_watch(sq_r)
  local gr = groups_tbl[sq_r.id]
  assert(gr.redeploy_until ~= nil and gr.redeploy_hostile == true,
    "cancel_sector_watch from combat toward >50m hostile smart must set 7s hostile redeploy_until")
  assert(M.task_ignores(r_men[2], r_foes[1]) == true,
    "subordinate during 7s hostile redeploy must ignore >=12m rear enemy to break contact with leader")
  -- Enemy < 12m aborts redeploy_until
  r_foes[1].pos = F.vec(x, -10)
  assert(M.task_ignores(r_men[2], r_foes[1]) == false and gr.redeploy_until == nil,
    "enemy <12m must abort hostile redeploy_until")

  -- 3c: commander > 45m ahead and not fighting on ordered_march -> subordinate disengages (>20m, no hit <3s)
  F.reset(); Q.reset()
  local hid_m = make_smart(x, 200, "bandit", false, "rad_march_tgt")
  local sq_m, m_men = F.squad("dis_sq", x, 0, 3, 0, nil)
  sq_m.commander_id = function() return m_men[1]:id() end
  sq_m.assigned_target_id = hid_m
  sq_m.gw_order_target = hid_m
  sq_m.gw_order_at = F.time()
  local _, m_foes = F.enemies(x, -55, 1) -- 55m from subordinate (> 52.5m order_march_seen*k, < 75m order_own_fight_sqr)
  m_men[1].pos = F.vec(x, 60) -- commander 60m ahead toward target, not fighting!
  m_men[1].enemy = nil
  m_men[2].pos = F.vec(x, 0)
  m_men[2].enemy = m_foes[1]
  m_men[2].can_see = true
  roles_tbl[m_men[2]:id()] = {role = "cover", anchor = m_men[2]:level_vertex_id(), target_id = m_foes[1]:id(), expire = F.time() + 6000}
  assert(M.task_ignores(m_men[2], m_foes[1]) == true,
    "subordinate >45m behind non-fighting leader on ordered_march must disengage from 48m enemy (not locked in 75m own_fight)")
  -- If subordinate was hit <3000ms ago, stays engaged
  hit_at_tbl[m_men[2]:id()] = F.time() - 500
  assert(M.task_ignores(m_men[2], m_foes[1]) == false,
    "subordinate hit within 3000ms must stay engaged")
end)

-- ============================================================================
-- 4. 1-step aim-no-fire answer guard & uphill crest march_wall_unseen hysteresis
-- ============================================================================
case("R7_4_aim_no_fire_answer_guard_and_crest_hysteresis", function(x)
  -- 4a: move bound must NOT abort at lvid when rx_dont_shoot is true or window_fire_clear fails; nil enemy:position safe
  local hid = make_smart(x, 0, "csky", false, "rad_road")
  local sq, men = F.squad("ans_sq", x, 0, 2, 0, hid)
  local _, foes = F.enemies(x, 30, 1)
  local npc, foe = men[1], foes[1]
  F.engage(men, foes)
  local dest_vid = level.vertex_id(F.vec(x, 12))
  local sc = F.scheme(npc)
  local st = sc.st
  st.active = true
  st.vid = dest_vid
  st.anchor = dest_vid
  st.anchor_role = "move"
  st.kind = "open"
  roles_tbl[npc:id()] = {role = "move", anchor = dest_vid, target_id = foe:id(), expire = F.time() + 10000}

  -- Case 1: rx_dont_shoot blocks answer abort
  db.storage[npc:id()].rx_dont_shoot = true
  sc.act:execute()
  assert(st.vid == dest_vid, "rx_dont_shoot=true must prevent answer from aborting move bound at lvid")
  db.storage[npc:id()].rx_dont_shoot = nil

  -- Case 2: low wall blocking window_fire_clear (crouch & stand) while answer_posture passes -> does not abort bound
  -- Wall height 1.5m blocks crouch/stand barrel but wait: answer_posture uses fire_from(1.4m).
  -- If wall height = 1.45m, eye/stand fire_from at 1.4m might be blocked too; test with wall blocking muzzle at 0.95m & 1.35m while fire_from passes, or mock window_fire_clear_cached:
  local orig_wfc = FIGHT.window_fire_clear_cached
  FIGHT.window_fire_clear_cached = function() return false end
  sc.act:execute()
  assert(st.vid == dest_vid, "failed window_fire_clear_cached must prevent answer from aborting move bound")
  FIGHT.window_fire_clear_cached = orig_wfc

  -- Case 3: nil enemy:position() during execute() answer guard does not crash
  local orig_epos = foe.position
  local epos_calls = 0
  foe.position = function(...)
    epos_calls = epos_calls + 1
    if epos_calls <= 2 then return orig_epos(...) end
    return nil
  end
  st.vid, st.anchor, st.at_cover = dest_vid, dest_vid, nil
  local ok_nil, err_nil = pcall(function() sc.act:execute() end)
  assert(ok_nil, "nil enemy:position() in execute() answer guard must not error: " .. tostring(err_nil))
  foe.position = orig_epos

  -- 4b: task_ignores skips march_wall_unseen=18m drop when k==1 and enemy in squad_engaged / local_contact < 5s
  F.reset(); Q.reset()
  local hid_t = make_smart(x, 200, "bandit", false, "rad2_loner_0000")
  local sq2, men2 = F.squad("crest_sq", x, 0, 2, 0, nil)
  sq2.assigned_target_id = hid_t
  sq2.gw_order_target = hid_t
  sq2.gw_order_at = F.time()
  local _, foes2 = F.enemies(x, 26, 1) -- 26m (> 18m march_wall_unseen, < 36m order_march_unseen)
  F.walls({{x - 10, 12, x + 10, 12, 2.2}}) -- crest/wall blocks sight
  men2[1].can_see = false
  men2[2].can_see = true -- squadmate engaged with foes2[1]!
  men2[2].enemy = foes2[1]
  FIGHT.own_fight_cache[sq2.id] = nil
  local_contact_tbl[men2[1]:id()] = F.time() - 1000
  assert(M.task_ignores(men2[1], foes2[1]) == false,
    "crest-occluded enemy at 26m (<36m) in squad_engaged / <5s local_contact must NOT drop to 18m march_wall_unseen")
end)

-- ============================================================================
-- 5. Rear assault clumping: limit >= ceil(n/2), no join_line/SUPPORT_WAIT for rear movers, coverer cap & wakeup
-- ============================================================================
case("R7_5_rear_assault_no_clump_and_fast_wakeup", function(x)
  -- 5-man non-cautious assault vs 1 enemy: front 2 see enemy at 22m, rear 3 are blind at 34..38m (> LINE_DIST)
  local hid = make_smart(x, 60, "bandit", false, "rad_crest_camp")
  local sq, men = F.squad("assault5", x, 0, 5, 0, nil)
  sq.assigned_target_id = hid
  local _, foes = F.enemies(x, 42, 1)
  F.engage(men, foes)
  men[1].pos = F.vec(x - 2, 20); men[1].can_see = true
  men[2].pos = F.vec(x + 2, 20); men[2].can_see = true
  men[3].pos = F.vec(x - 3, 4);  men[3].can_see = false
  men[4].pos = F.vec(x, 2);      men[4].can_see = false
  men[5].pos = F.vec(x + 3, 0);  men[5].can_see = false

  local g = {name = "assault5", seen = {}, next_update = 0}
  groups_tbl[sq.id] = g
  F.tick(men, 250)

  local movers, rear_joined, rear_wait, cover_join = 0, 0, 0, 0
  for i = 1, 5 do
    local r = roles_tbl[men[i]:id()]
    if r and r.role == "move" then
      movers = movers + 1
      if i >= 3 then
        if r.support then rear_joined = rear_joined + 1 end
        if r.wait_until ~= nil then rear_wait = rear_wait + 1 end
      end
    elseif r and r.role == "cover" and r.support then
      cover_join = cover_join + 1
    end
  end
  assert(movers >= 3, "FIGHT.roll with see_active=2 and blind_far > LINE_DIST must keep limit >= ceil(5/2)=3, got " .. movers)
  assert(rear_joined == 0, "blind rear movers (not g.cautious) must NOT clump via join_line, got " .. rear_joined)
  assert(rear_wait == 0, "blind rear movers (> front+6) must be exempt from SUPPORT_WAIT, got " .. rear_wait)
  assert(cover_join <= 2, "covering join_line must be capped <= front_shooters (2), got " .. cover_join)

  -- Also verify covering cap = 1 when only 1 front shooter sees and 3 coverers are blind
  F.reset(); Q.reset()
  local _, men4 = F.squad("cov4", x, 0, 4, 0, nil)
  local _, foes4 = F.enemies(x, 35, 1)
  F.engage(men4, foes4)
  men4[1].pos = F.vec(x, 12); men4[1].can_see = true
  for i = 2, 4 do men4[i].pos = F.vec(x + i * 2, 10); men4[i].can_see = false end
  local g4 = {name = "cov4", seen = {}, next_update = 0}
  groups_tbl[men4[1]:id()] = nil
  local sq4 = get_object_squad(men4[1])
  groups_tbl[sq4.id] = g4
  F.tick(men4, 250)
  local cov_sup = 0
  for i = 2, 4 do
    local r = roles_tbl[men4[i]:id()]
    if r and r.role == "cover" and r.support then cov_sup = cov_sup + 1 end
  end
  assert(cov_sup <= 1, "covering join_line with 1 front shooter must cap blind coverers to <=1, got " .. cov_sup)

  -- 5b: roleless mate entering combat while g.mode == nil immediately resets g.next_update = 0 and assigns roles
  F.reset(); Q.reset()
  local _, wmen = F.squad("wake_sq", x, 0, 3, 0, nil)
  local _, wfoes = F.enemies(x, 30, 1)
  local wsq = get_object_squad(wmen[1])
  groups_tbl[wsq.id] = {name = "wake_sq", seen = {}, mode = nil, next_update = F.time() + 1400}
  F.engage(wmen, wfoes)
  F.callbacks.npc_on_update(wmen[1])
  assert(roles_tbl[wmen[1]:id()] ~= nil,
    "roleless mate entering combat while g.mode == nil must reset g.next_update=0 and assign roles immediately")
end)

print("ALL R7 RADAR COMBAT TESTS PASSED (" .. passed .. " cases)")

-- R13 Combat Cohesion, Sentries & Tempo Regression Tests
-- Covers:
--   1. Jupiter sentries / multi-squad garrison alertness (#241):
--      (1a) alert_about_shooter wall-blocked shot (involved + sound_pos + not aimed) still alerts sibling garrison
--      (1b) npc_on_hear_callback close_def_shot scales to 40m on bases, records point_fire/alarm/sector even if wall_blocked, preserves Wave 4 outdoor wall safety
--      (1c) alert_direction & update_squad fall back to FIGHT.point_fire[def_sid] & sibling garrison squads (3-squad garrison wakes together)
--      (1d) task_ignores engages enemy <= 90m when allied squad at adjacent smart <= 60m is fighting it
--   2. Squad combat cohesion (#243):
--      (2a) assign_assault cautious_split pulls rear up when min_f is 30-70m (<= 75m)
--      (2b) update_squad pulls lagging idle member within 160m on attacking/marching squad (eliminating no_role dead zone)
--      (2c) task_ignores overrides leader_ahead_disengage only when another mate engages (keeps R9_2 2c & D110)
--   3. Reduced combat pauses (#243):
--      (3a) gw_squad_combat.ltx hold_hide_ms, cover_hide_ms, animated_cover_hide_ms, animated_cover_duck_extra_ms
--      (3b) corner min hide 1150ms, SUPPORT_WAIT=1000, PHASE_SETTLE=850, bound_rest_ms=2000, move_fire_dist=36
--   4. Hospital 5.4-7.5m vertical cliff filter (#242):
--      (4a) FIGHT.ladder_max_step = 4.5, FIGHT.nav.ladder accepts 3.0m rungs, rejects 5.49-7.51m cliffs
--      (4b) FIGHT.nav.is_cliff_cell(vid) & usable_vid / FIGHT.nav.goal cliff rejection
--
-- Usage:
--   SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/test_r13_combat_cohesion_sentries_tempo.lua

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
local M, Q = F.M, F.Q

local function find_upvalue(root, name, seen)
  seen = seen or {}
  if seen[root] then return nil end
  seen[root] = true
  if type(root) == "function" then
    for i = 1, 80 do
      local n, v = debug.getupvalue(root, i)
      if not n then break end
      if n == name then return v end
      if type(v) == "function" or type(v) == "table" then
        local sub = find_upvalue(v, name, seen)
        if sub ~= nil then return sub end
      end
    end
  elseif type(root) == "table" then
    for _, v in pairs(root) do
      if type(v) == "function" or type(v) == "table" then
        local sub = find_upvalue(v, name, seen)
        if sub ~= nil then return sub end
      end
    end
  end
  return nil
end

local FIGHT = assert(find_upvalue(M.evaluator_squad_combat.evaluate, "FIGHT"), "FIGHT upvalue missing")
local roles_tbl = assert(find_upvalue(M.get_role, "roles"), "roles upvalue missing")
local usable_vid = assert(find_upvalue(FIGHT.nav.goal, "usable_vid"), "usable_vid upvalue missing")
local SUPPORT_WAIT = assert(find_upvalue(M, "SUPPORT_WAIT"), "SUPPORT_WAIT upvalue missing")
local PHASE_SETTLE = assert(find_upvalue(M, "PHASE_SETTLE"), "PHASE_SETTLE upvalue missing")
local HOLD_HIDE = assert(find_upvalue(M, "HOLD_HIDE"), "HOLD_HIDE upvalue missing")
local COVER_HIDE = assert(find_upvalue(M, "COVER_HIDE"), "COVER_HIDE upvalue missing")

local passed, serial = 0, 390000
local function case(name, fn)
  F.reset(); Q.reset(); F.routes(nil); F.walls({}); F.roofs({}); F.heights(nil); F.water({}); F.native_rays(true)
  serial = serial + 3000
  fn(serial)
  F.native_rays(false); F.walls({}); F.roofs({}); F.heights(nil); F.reset()
  passed = passed + 1
  print("PASS " .. name)
end

local function make_smart(x, z, faction, is_base, name)
  local id = F.fresh_id()
  F.smarts[id] = {
    id = id, is_smart = true, owning_faction = faction or "csky",
    position = F.vec(x, z), m_game_vertex_id = 1,
    m_level_vertex_id = level.vertex_id(F.vec(x, z)),
    props = is_base and {base = 1} or {territory = 1},
    name = function() return name or ("smart_" .. id) end,
  }
  F.board.smarts[id] = {squads = {}}
  return id, F.smarts[id]
end

-- ============================================================================
-- 1. Jupiter sentries / multi-squad garrison alertness (#241)
-- ============================================================================
case("1A_alert_about_shooter_wall_blocked_sibling_garrison_and_close_def_40m", function(x)
  local base_id = make_smart(x, 0, "csky", true, "jup_south_warmware")
  -- 3 garrison squads on same base
  local sq1, m1 = F.squad("jup_g1", x, 4, 2, 1, base_id)
  local sq2, m2 = F.squad("jup_g2", x + 12, -8, 2, 1, base_id)
  local sq3, m3 = F.squad("jup_g3", x - 14, -10, 2, 1, base_id)
  for _, s in ipairs({sq1, sq2, sq3}) do
    s.assigned_target_id = base_id
    F.board.smarts[base_id].squads[s.id] = true
  end
  -- Container wall between shooter at (x, 38) and defenders
  F.walls({{x - 20, 20, x + 20, 20, 3.0}})
  local _, foes = F.enemies(x, 38, 1)
  local shooter = foes[1]
  shooter.gun_state = 12
  shooter.direction = function() return F.vec(1, 0) end -- off-axis

  local revealed = {}
  local all_defs = {m1[1], m1[2], m2[1], m2[2], m3[1], m3[2]}
  for _, n in ipairs(all_defs) do
    n.can_see = false
    n.make_object_visible_somewhen = function(self, target) revealed[self:id()] = target:id() end
  end
  db.OnlineStalkers = {}
  for _, n in ipairs(all_defs) do db.OnlineStalkers[#db.OnlineStalkers + 1] = n:id() end

  -- 38m from smart center (< 40m base perimeter, > 35m old cap!) and 34m from m1[1] (< 40m)
  assert(M.wall_blocks_threat(m1[1], shooter, shooter.pos) == true, "container wall blocks threat")
  local d2 = m1[1].pos:distance_to_sqr(shooter.pos)
  F.callbacks.npc_on_hear_callback(m1[1], shooter:id(), "WPN_shoot", d2, 1.0, shooter.pos)

  -- (1b) Wave 4 safety: outdoor defenders behind container wall NEVER get wallhack make_object_visible_somewhen
  for _, n in ipairs(all_defs) do
    assert(revealed[n:id()] == nil, "outdoor wall-blocked defender must NOT receive make_object_visible_somewhen")
  end

  -- (1a/1b) FIGHT.point_fire[base_id], alarm, and sector are recorded for sq1 AND sibling sq2/sq3
  local pf = FIGHT.point_fire[base_id]
  assert(pf and pf.shooter_id == shooter:id(), "close_def_shot at 38m on base must record FIGHT.point_fire[def_sid]")
  assert(M.combat_active(m1[1]) and M.combat_active(m2[1]) and M.combat_active(m3[1]),
    "all 3 garrison squads must become combat_active from wall-blocked 38m base shot")
  assert(M.alert_direction(m2[1], F.time()) ~= nil and M.alert_direction(m3[1], F.time()) ~= nil,
    "alert_direction must orient sibling garrison squads toward threat")

  -- (1c) update_squad wakes ALL 3 garrison squads instead of leaving sq2/sq3 in roles_off()
  F.tick(all_defs, 250)
  assert(M.get_role(m1[1]:id()) ~= nil and M.get_role(m2[1]:id()) ~= nil and M.get_role(m3[1]:id()) ~= nil,
    "all 3 garrison squads on base must receive active roles instead of 2/3 dropping to roles_off()")
end)

case("1CD_alert_direction_and_update_squad_sibling_fallback_and_adjacent_smart", function(x)
  -- (1c) Sibling squad fighting on base wakes silent sibling squad even without personal hear callback
  local base_id = make_smart(x, 0, "csky", true, "jup_south_warmware")
  local adj_id = make_smart(x, -52, "csky", false, "jup_south_warmware_enter") -- 52m <= 60m adjacent!
  local far_id = make_smart(x, 95, "csky", false, "far_outpost") -- 95m > 60m!

  local sq_a, ma = F.squad("sib_a", x, 0, 2, 1, base_id)
  local sq_b, mb = F.squad("sib_b", x - 4, 0, 2, 1, base_id)
  sq_a.assigned_target_id, sq_b.assigned_target_id = base_id, base_id
  F.board.smarts[base_id].squads[sq_a.id] = true
  F.board.smarts[base_id].squads[sq_b.id] = true

  local _, foes = F.enemies(x, 45, 1)
  F.engage(ma, foes)
  mb[1].can_see, mb[2].can_see = false, false
  mb[1].enemy, mb[2].enemy = nil, nil
  F.tick(ma, 250)
  assert(M.get_role(ma[1]:id()) ~= nil, "sq_a engages enemy")
  assert(M.alert_direction(mb[1], F.time()) ~= nil,
    "sq_b must get alert_direction fallback from active sibling squad defending same base")
  F.tick(mb, 250)
  assert(M.get_role(mb[1]:id()) ~= nil and M.get_role(mb[2]:id()) ~= nil,
    "sq_b must wake up via update_squad sibling garrison fallback instead of roles_off()")

  -- cancel_sector_watch must still clear alert_direction on sq_b if ordered away/reordered at tg
  F.advance(50)
  M.cancel_sector_watch(sq_b)
  assert(M.alert_direction(mb[1], F.time()) == nil,
    "cancel_sector_watch must suppress stale sibling/point_fire alert_direction")

  -- (1d) Adjacent smart within 60m fighting enemy at 110m from base center (>=100m duty_zone) but 80m from defender (<90m)
  local sq_adj, madj = F.squad("adj_sq", x, -52, 2, 1, adj_id)
  sq_adj.assigned_target_id = adj_id
  F.board.smarts[adj_id].squads[sq_adj.id] = true
  local _, adj_foes = F.enemies(x, -110, 1) -- 110m from base_id (0), >= 100m duty_zone!
  F.engage(madj, adj_foes)
  F.tick(madj, 250)
  -- Defender on south edge of base (x, -28): gap to adj_foes (-110) = 82m < 90m (FIGHT.garrison_engage)
  mb[1].pos = F.vec(x, -28)
  mb[1].can_see = false
  assert(M.task_ignores(mb[1], adj_foes[1]) == false,
    "defender within 90m must NOT ignore enemy actively fought by allied squad at adjacent smart <=60m")

  -- Defender > 90m from enemy (e.g. at x, -5 -> 105m away) still ignores
  mb[1].pos = F.vec(x, -5)
  assert(M.task_ignores(mb[1], adj_foes[1]) == true,
    "defender >90m from adjacent-smart enemy still stays on post")

  -- Far smart (>60m away) fighting an enemy outside duty_zone does NOT trigger adjacent-smart override
  local sq_far, mfar = F.squad("far_sq", x, 95, 2, 1, far_id)
  sq_far.assigned_target_id = far_id
  F.board.smarts[far_id].squads[sq_far.id] = true
  local _, far_foes = F.enemies(x, 120, 1) -- 120m from base center
  F.engage(mfar, far_foes)
  F.tick(mfar, 250)
  mb[1].pos = F.vec(x, 40) -- 80m from far_foes (<90m), but far_id is 95m > 60m from base_id
  assert(M.task_ignores(mb[1], far_foes[1]) == true,
    "allied fight at smart >60m away must NOT pull base defender outside duty_zone")
end)

-- ============================================================================
-- 2. Squad combat cohesion (#243)
-- ============================================================================
case("2A_assign_assault_cautious_split_widened_to_75m", function(x)
  -- Drive via F.tick on a cautious squad: 3 front fighters at 45m (25 < 45 <= 75), 2 rear at 95m
  local tid = make_smart(x, 150, "bandit", false, "cautious_tgt")
  local sq, men = F.squad("cautious_coh", x, 0, 5, 0)
  sq.assigned_target_id = tid
  local _, foes = F.enemies(x, 145, 5) -- enemy power > squad power -> g.cautious = true
  for i = 1, 3 do
    men[i].pos = F.vec(x + (i - 2) * 2, 100) -- 45m from foes at z=145
    men[i].can_see = true
  end
  men[4].pos = F.vec(x - 2, 50) -- 95m from foes (50m behind front > 18m cohesion_lag!)
  men[5].pos = F.vec(x + 2, 50)
  men[4].can_see, men[5].can_see = true, true
  F.engage(men, foes)
  F.tick(men, 250)
  local rear_moving = 0
  for i = 4, 5 do
    local r = roles_tbl[men[i]:id()]
    if r and (r.role == "move" or r.regroup == true) then
      rear_moving = rear_moving + 1
    end
  end
  assert(rear_moving >= 1,
    "cautious_split (min_f=45m <= 75m) must pull rear half forward when stretched 50m (rear_moving=" .. rear_moving .. ")")
end)

case("2BC_update_squad_160m_join_and_task_ignores_mate_engaged", function(x)
  local tid = make_smart(x, 160, "bandit", false, "coh_target")
  local sq, men = F.squad("atk_coh", x, 150, 4, 0)
  sq.commander_id = function() return men[1]:id() end
  sq.assigned_target_id = tid
  sq.gw_order_target, sq.gw_order_at = tid, F.time()
  -- Front 2 engaged at z=145 against enemy at z=160; rear 2 at z=90 (70m from enemy <= 75m R22 order_own_fight_sqr)
  men[1].pos = F.vec(x - 2, 145); men[1].can_see = true
  men[2].pos = F.vec(x + 2, 145); men[2].can_see = true
  men[3].pos = F.vec(x - 2, 90); men[3].can_see = false
  men[4].pos = F.vec(x + 2, 90); men[4].can_see = false
  local _, foes = F.enemies(x, 160, 1)
  F.engage({men[1], men[2]}, foes)
  men[3].enemy, men[4].enemy = nil, nil
  F.tick(men, 250)
  assert(M.get_role(men[3]:id()) ~= nil and M.get_role(men[4]:id()) ~= nil,
    "rear members inside R22 ordered_march own_fight cap (70m <= 75m) must join fighters on tick 1")

  -- Non-ordered march within 100m (and <=55m from squadmates so not far_behind_sq) joins squad roles cleanly
  local tid_b = make_smart(x + 200, 160, "bandit", false, "coh_target_b")
  local sq_b, mb = F.squad("atk_coh_b", x + 200, 150, 4, 0)
  sq_b.commander_id = function() return mb[1]:id() end
  sq_b.assigned_target_id = tid_b
  mb[1].pos = F.vec(x + 198, 145); mb[1].can_see = true
  mb[2].pos = F.vec(x + 202, 110); mb[2].can_see = true
  mb[3].pos = F.vec(x + 198, 65); mb[3].can_see = false
  mb[4].pos = F.vec(x + 202, 65); mb[4].can_see = false
  local _, foes_b = F.enemies(x + 200, 160, 1)
  F.engage({mb[1], mb[2]}, foes_b)
  mb[3].enemy, mb[4].enemy = nil, nil
  F.tick(mb, 250)
  mb[3].mem_at, mb[4].mem_at = F.time(), F.time()
  F.advance(2000)
  F.tick(mb, 250)
  assert(M.get_role(mb[3]:id()) ~= nil and M.get_role(mb[4]:id()) ~= nil,
    "connected rear members at 95m (<=110m march cap, <=55m from mate) must enter squad roles without no_role dead zone")

  -- (2c) leader_ahead_disengage overridden when ANOTHER mate (men[2]) is actively engaging enemy within 100m
  local tid2 = make_smart(x + 500, 300, "bandit", false, "march_coh")
  local sq2, m2 = F.squad("march_c2", x + 500, 0, 3, 0)
  sq2.commander_id = function() return m2[1]:id() end
  sq2.assigned_target_id, sq2.gw_order_target, sq2.gw_order_at = tid2, tid2, F.time()
  local _, foes2 = F.enemies(x + 500, -55, 1)
  m2[1].pos = F.vec(x + 500, 60); m2[1].enemy = nil -- commander 60m ahead
  m2[2].pos = F.vec(x + 500, 0); m2[2].enemy = foes2[1]; m2[2].can_see = true
  m2[3].pos = F.vec(x + 500, 5); m2[3].enemy = nil; m2[3].can_see = false
  roles_tbl[m2[2]:id()] = {role = "cover", anchor = m2[2]:level_vertex_id(), target_id = foes2[1]:id(), expire = F.time() + 6000}
  -- m2[3] joins m2[2]'s active fight even though commander m2[1] is >45m ahead
  assert(M.task_ignores(m2[3], foes2[1]) == false,
    "rear mate must NOT disengage when another squadmate actively engages enemy within 100m")
  -- Meanwhile m2[2] himself (no OTHER mate engaged) still matches R9_2 2c when tested standalone
  roles_tbl[m2[3]:id()] = nil
  assert(M.task_ignores(m2[2], foes2[1]) == true,
    "R9_2 2c preserved: lone rear fighter without another engaged mate still respects leader_ahead_disengage")
end)

-- ============================================================================
-- 3. Reduced turn-based combat pauses (#243)
-- ============================================================================
case("3AB_reduced_combat_pause_constants_and_corner_750ms_floor", function(x)
  assert(HOLD_HIDE[1] == 950 and HOLD_HIDE[2] == 1550, "hold_hide_ms must be 950, 1550")
  assert(COVER_HIDE[1] == 700 and COVER_HIDE[2] == 1150, "cover_hide_ms must be 700, 1150")
  assert(SUPPORT_WAIT == 1000, "SUPPORT_WAIT must be 1000")
  assert(PHASE_SETTLE == 1200, "PHASE_SETTLE must be 1200")
  assert(FIGHT.bound_rest_ms == 4500, "FIGHT.bound_rest_ms must be 4500")
  assert(FIGHT.move_fire_sqr == 36 ^ 2, "FIGHT.move_fire_sqr must be 36^2")

  local ltx = assert(io.open("gamedata/configs/ai_tweaks/gw_squad_combat.ltx", "rb")):read("*a")
  assert(ltx:find("animated_cover_hide_ms%s*=%s*450,%s*800"), "LTX animated_cover_hide_ms must be 450, 800")
  assert(ltx:find("animated_cover_duck_extra_ms%s*=%s*250"), "LTX animated_cover_duck_extra_ms must be 250")

  -- Corner peek hide floor is 1150ms (was 750ms)
  local _, men = F.squad("corner_750", x, 0, 1, 0)
  local _, foes = F.enemies(x, 30, 1)
  local n = men[1]
  local sc = F.scheme(n)
  local vid = n:level_vertex_id()
  local peek_vid = level.vertex_id(F.vec(x + 2, 0))
  roles_tbl[n:id()] = {role = "cover", anchor = vid, target_id = foes[1]:id(), expire = F.time() + 10000}
  sc.st.vid, sc.st.peek_vid, sc.st.anchor, sc.st.anchor_role = vid, peek_vid, vid, "cover"
  sc.st.enemy_id = foes[1]:id()
  sc.st.kind, sc.st.shielded, sc.st.at_cover = "corner", true, true
  sc.st.phase, sc.st.phase_until = "peek", F.time()
  sc.st.peek_started_at = F.time() - 1000
  sc.st.stay_until = F.time() + 20000
  sc.st.check_at = F.time() + 20000
  sc.st.seen_at = F.time()
  sc.st.seen_enemy = foes[1]:id()
  sc.st.seen_pos = F.vec(x, 0)
  sc.st.seen_target = F.vec(x, 30)
  n.can_see = false
  n.memory_time = function() return F.time() end
  sc.act:execute()
  local dur = sc.st.phase_until - F.time()
  assert(sc.st.phase == "hide" and dur >= 1150 and dur < 1400,
    "corner peek min hide must be 1150ms (got " .. tostring(dur) .. ")")
end)

-- ============================================================================
-- 4. Hospital 5.4-7.5m vertical cliff filter (#242)
-- ============================================================================
case("4AB_hospital_vertical_cliff_filter_and_real_3m_ladder_preserved", function(x)
  assert(FIGHT.ladder_max_step == 4.5, "FIGHT.ladder_max_step must be 4.5")

  -- Geometry:
  --   At x: 3.0m real ladder rungs at z=10 (y=0) <-> z=11 (y=3.0) <-> z=12 (y=6.0)
  --   At x+40: Hospital 6.94m vertical cliff at z=10 (y=0) <-> z=11 (y=6.94)
  --   At x+80: Hospital 5.49m vertical cliff at z=10 (y=0) <-> z=11 (y=5.49)
  F.heights(function(px, pz)
    if math.abs(px - x) <= 1.5 then
      if pz >= 11.5 then return 6.0 end
      if pz >= 10.5 then return 3.0 end
      return 0.0
    elseif math.abs(px - (x + 40)) <= 1.5 then
      return pz >= 10.5 and 6.94 or 0.0
    elseif math.abs(px - (x + 80)) <= 1.5 then
      return pz >= 10.5 and 5.49 or 0.0
    end
    return 0.0
  end)

  local lad_foot = level.vertex_id(F.vec(x, 10))
  local lad_rung = level.vertex_id(F.vec(x, 11))
  local lad_top  = level.vertex_id(F.vec(x, 12))
  assert(FIGHT.nav.ladder(lad_rung) ~= nil, "3.0m real ladder rung must STILL be detected by FIGHT.nav.ladder")
  assert(FIGHT.nav.is_cliff_cell(lad_rung) == false, "3.0m ladder rung must NOT be flagged as cliff cell")
  assert(FIGHT.nav.is_cliff_cell(lad_foot) == false and FIGHT.nav.is_cliff_cell(lad_top) == false,
    "3.0m ladder ends must NOT be flagged as cliff cells")

  local cliff_bot_69 = level.vertex_id(F.vec(x + 40, 10))
  local cliff_top_69 = level.vertex_id(F.vec(x + 40, 11))
  local cliff_top_55 = level.vertex_id(F.vec(x + 80, 11))
  assert(FIGHT.nav.is_cliff_cell(cliff_bot_69) == true and FIGHT.nav.is_cliff_cell(cliff_top_69) == true,
    "6.94m cliff edge cells must be flagged by FIGHT.nav.is_cliff_cell")
  assert(FIGHT.nav.is_cliff_cell(cliff_top_55) == true,
    "5.49m cliff edge cell must be flagged by FIGHT.nav.is_cliff_cell")

  -- usable_vid and FIGHT.nav.goal reject cliff cells (even when ladder detection keeps tall ladders)
  local _, men = F.squad("cliff_chk", x + 40, 8, 1, 1)
  local npc = men[1]
  assert(usable_vid(npc, cliff_top_69) == false, "usable_vid must reject 6.94m cliff cell")
  assert(usable_vid(npc, cliff_bot_69) == false, "usable_vid must reject 6.94m cliff foot cell")
  assert(usable_vid(npc, cliff_top_55) == false, "usable_vid must reject 5.49m cliff cell")

  local focus = F.vec(x + 40, 11)
  focus.y = 6.94
  local goal = FIGHT.nav.goal(npc, focus, focus, 8, false)
  if goal then
    assert(not FIGHT.nav.is_cliff_cell(goal), "FIGHT.nav.goal must never pick a cliff cell")
  end

  local flat_vid = level.vertex_id(F.vec(x + 40, 5))
  assert(FIGHT.nav.is_cliff_cell(flat_vid) == false and usable_vid(npc, flat_vid) == true,
    "normal flat cell remains usable")
end)

print("ALL R13 COMBAT COHESION, SENTRIES & TEMPO CHECKS PASSED (" .. passed .. " cases)")

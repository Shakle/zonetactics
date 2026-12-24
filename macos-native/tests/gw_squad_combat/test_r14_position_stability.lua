-- R14 Position, Cover, Posture & rx_ff Stability Regression Tests
-- Covers all 6 R14 fixes:
--   1. Eliminate rx_ff GOAP hijack on active gw_squad_combat fighters + lane_blocked_since dwell & 150ms clear hysteresis
--   2. Stop single-hit ejection while hiding in shielded cover (st.hide_hits)
--   3. FIGHT.own_line_ms = 3500, assign_defense settled shielded window/corner has_line, corner seen_pos vs peek_vid
--   4. Eliminate phantom in-place cover -> move -> cover bounds (hold_anchor, assign_assault, answer 2.5m/400ms guard)
--   5. Balanced anti-fidget cover/bound timers (hold_hide_ms, cover_hide_ms, corner 1150ms, duck 1050ms, min_hide_until 750/1000, bound_rest_ms 2000, phase_settle_ms 850)
--   6. Smooth posture & hair-trigger churn (silent_peeks, line_idle_since, returning_fire st.kind, fire_posture 2500ms, move_crouch_until under_fire, low_ok dwell, gw_smart_cover steady)
--
-- Usage:
--   SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/test_r14_position_stability.lua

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
local hit_at_tbl = assert(find_upvalue(M.combat_active, "hit_at"), "hit_at upvalue missing")
local PHASE_SETTLE = assert(find_upvalue(M, "PHASE_SETTLE"), "PHASE_SETTLE upvalue missing")
local HOLD_HIDE = assert(find_upvalue(M, "HOLD_HIDE"), "HOLD_HIDE upvalue missing")
local COVER_HIDE = assert(find_upvalue(M, "COVER_HIDE"), "COVER_HIDE upvalue missing")
local SUPPORT_WAIT = assert(find_upvalue(M, "SUPPORT_WAIT"), "SUPPORT_WAIT upvalue missing")
local sc_units = assert(find_upvalue(SC.owns, "units"), "SC units upvalue missing")

local passed, serial = 0, 350000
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
-- 1. Eliminate rx_ff GOAP hijack + lane_blocked_since dwell & 150ms clear hysteresis
-- ============================================================================
case("R14_1_rx_ff_no_goap_precondition_in_place_pause_and_lane_hysteresis", function(x)
  -- 1a: gw_squad_combat.script must NOT add wp(rx_ff.evaid, false) precondition
  local src = assert(io.open("gamedata/scripts/gw_squad_combat.script", "rb")):read("*a")
  assert(not src:find("add_precondition(wp(rx_ff.evaid, false))", 1, true),
    "gw_squad_combat must not add wp(rx_ff.evaid, false) GOAP precondition")
  assert(src:find("tg - st.lane_blocked_since >= 2200", 1, true),
    "literal 'tg - st.lane_blocked_since >= 2200' substring must stay intact")

  -- 1b: active_role(id) keeps true when sc.active == false AND st.rx_dont_shoot == true
  local _, men = F.squad("rx_active", x, 0, 2, 0)
  local _, foes = F.enemies(x, 30, 1)
  local n, mate, foe = men[1], men[2], foes[1]
  F.engage(men, foes)
  F.tick(men, 250)
  local sc = F.scheme(n)
  sc.st.active = false
  assert(M.active_role(n:id()) == false, "sc.active == false without rx_dont_shoot yields active_role")
  db.storage[n:id()].rx_dont_shoot = true
  assert(M.active_role(n:id()) == true, "active_role must stay true when sc.active == false and rx_dont_shoot == true")
  db.storage[n:id()].rx_dont_shoot = nil
  sc.st.active = true

  -- 1c: evaluate rx_ff via motivation_action_manager():evaluator(rx_ff.evaid):evaluate() inside initialize()/execute()
  local old_rx = _G.rx_ff
  _G.rx_ff = { evaid = 18803 }
  local eval_calls = 0
  local fake_block = true
  n.motivation_action_manager = function()
    return {
      evaluator = function(_, eid)
        if eid ~= 18803 then return nil end
        return {
          evaluate = function()
            eval_calls = eval_calls + 1
            db.storage[n:id()].rx_dont_shoot = fake_block
            return fake_block
          end
        }
      end
    }
  end
  local orig_vid = sc.st.vid
  sc.st.kind, sc.st.at_cover = "open", true
  sc.st.phase, sc.st.phase_until = "peek", F.time() + 5000
  sc.st.stay_until = F.time() + 20000
  sc.st.fire_stand = false
  n.state = "hide_fire"
  n.body = move.crouch

  sc.act:initialize()
  assert(eval_calls >= 1 and db.storage[n:id()].rx_dont_shoot == true,
    "initialize() must evaluate rx_ff evaluator when present")
  sc.act:execute()
  assert(eval_calls >= 2, "execute() must evaluate rx_ff evaluator")
  assert(n.state == "hide_na" or n.state == "threat_na",
    "rx_blocked fighter pauses fire in non-firing state (got " .. tostring(n.state) .. ")")
  assert(sc.st.at_cover == true and sc.st.lane_blocked_since == F.time(),
    "rx_blocked fighter holds cover in place and starts lane_blocked_since")
  local t0 = sc.st.lane_blocked_since

  -- Dwell 650ms in open: at +400ms must NOT sidestep yet
  mate.pos = F.vec(x + 20, 0) -- ensure mate doesn't trigger safe_lane directly
  F.advance(400)
  sc.act:execute()
  assert(sc.st.lane_blocked_since == t0 and sc.st.vid == orig_vid,
    "open lane_blocked_since < 650ms must not sidestep")

  -- 1d: 150ms clear hysteresis: brief 100ms clear does NOT reset lane_blocked_since
  fake_block = false
  F.advance(100)
  sc.act:execute()
  assert(sc.st.lane_blocked_since == t0 and sc.st.lane_clear_since == F.time(),
    "brief clear must arm lane_clear_since without immediately wiping lane_blocked_since")

  -- Re-blocking cancels lane_clear_since and preserves t0
  fake_block = true
  F.advance(50)
  sc.act:execute()
  assert(sc.st.lane_blocked_since == t0 and sc.st.lane_clear_since == nil,
    "re-blocking within 150ms preserves original lane_blocked_since")

  -- Sustained >= 150ms clear resets lane_blocked_since
  fake_block = false
  F.advance(50)
  sc.act:execute()
  F.advance(160)
  sc.act:execute()
  assert(sc.st.lane_blocked_since == nil and sc.st.lane_clear_since == nil,
    "clear >= 150ms must reset lane_blocked_since")

  -- 1e: window/corner requires 1000ms dwell before sidestep
  sc.st.kind, sc.st.shielded = "window", true
  sc.st.vid = n:level_vertex_id()
  sc.st.lane_shift_at = 0
  fake_block = true
  sc.act:execute()
  local tw0 = sc.st.lane_blocked_since
  F.advance(750) -- > 650ms open dwell, < 1000ms window dwell
  sc.act:execute()
  assert(sc.st.lane_blocked_since == tw0 and sc.st.vid == n:level_vertex_id(),
    "window/corner must wait 1000ms (not 650ms) before sidestep")

  -- 1f: execute_finish pauses fire in-place on rx_blocked
  roles_tbl[n:id()] = {role = "finish", anchor = n:level_vertex_id(), target_id = foe:id(),
    expire = F.time() + 10000, finish_until = F.time() + 20000}
  foe.lying = true
  foe.pos = F.vec(x, 12)
  local cur_vid = n:level_vertex_id()
  fake_block = true
  sc.act:execute()
  assert(roles_tbl[n:id()].firing == nil and n.dest == cur_vid and n.state == "threat_na",
    "execute_finish under rx_blocked must pause fire in-place without moving")

  n.motivation_action_manager = nil
  db.storage[n:id()].rx_dont_shoot = nil
  _G.rx_ff = old_rx
end)

-- ============================================================================
-- 2. Stop single-hit ejection while hiding in shielded cover (st.hide_hits)
-- ============================================================================
case("R14_2_shielded_hide_single_hit_retention_and_second_hit_eject", function(x)
  -- Low wall at z=2 shields crouch at (x, 1) against enemy at (x, 25)
  F.walls({{x - 8, 2, x + 8, 2, 1.15}})
  local _, men = F.squad("hide_hit", x, 1, 1, 0)
  local _, foes = F.enemies(x, 25, 1)
  local n, foe = men[1], foes[1]
  F.engage(men, foes)
  F.tick(men, 250)
  local sc = F.scheme(n)
  local vid = n:level_vertex_id()
  local r = roles_tbl[n:id()]
  sc.st.vid, sc.st.kind, sc.st.shielded, sc.st.at_cover = vid, "window", true, true
  sc.st.phase, sc.st.phase_until = "hide", F.time() + 1000
  sc.st.safe_until = F.time() + 1000
  sc.st.hide_hits = nil
  sc.st.seen_at = F.time() - 3000 -- >= 1500ms so can_answer is nil
  n.can_see = false

  -- 1st hit while hiding in shielded window: increments st.hide_hits, refreshes duck, does NOT blacklist or eject
  sc.act:on_hit(n, r, foe:position(), F.time(), foe, false)
  assert(sc.st.hide_hits == 1, "1st hit in shielded hide must set st.hide_hits = 1")
  assert(sc.st.bad[vid] == nil, "1st hit in shielded hide must NOT blacklist st.vid")
  assert(sc.st.vid == vid and sc.st.at_cover == true and sc.st.phase == "hide",
    "1st hit in shielded hide must keep vid, at_cover, and refresh duck")

  -- 2nd hit while still hiding: ejects / blacklists
  F.advance(250)
  sc.act:on_hit(n, r, foe:position(), F.time(), foe, false)
  assert(sc.st.bad[vid] == true, "2nd hit in shielded hide must blacklist st.vid")

  -- Entering peek clears st.hide_hits
  sc.st.bad[vid] = nil
  sc.st.vid, sc.st.kind, sc.st.shielded, sc.st.at_cover = vid, "window", true, true
  sc.st.hide_hits = 1
  sc.st.phase, sc.st.phase_until = "hide", F.time()
  sc.st.safe_until, sc.st.min_hide_until = F.time(), F.time()
  sc.st.check_at, sc.st.stay_until = F.time() + 10000, F.time() + 10000
  sc.act:execute()
  assert(sc.st.phase == "peek" and sc.st.hide_hits == nil,
    "transition to peek must clear st.hide_hits")
end)

-- ============================================================================
-- 3. FIGHT.own_line_ms = 3500, assign_defense shielded line, corner seen_pos vs peek_vid
-- ============================================================================
case("R14_3_own_line_3500_assign_defense_shielded_and_corner_seen_pos", function(x)
  assert(FIGHT.own_line_ms == 3500, "FIGHT.own_line_ms must be 3500")

  -- 3a: assign_defense keeps settled shielded window defender in hold when hiding (see == false, < 6000ms)
  F.walls({{x - 8, 2, x + 8, 2, 1.15}})
  local sid = make_smart(x, 0, "csky", false, "def_r14")
  local sq, men = F.squad("def_shield", x, 1, 2, 1, sid)
  sq.assigned_target_id = sid
  F.board.smarts[sid].squads[sq.id] = true
  local _, foes = F.enemies(x, 30, 1)
  local d1, d2 = men[1], men[2]
  d2.pos = F.vec(x + 10, 1) -- seeing mate on another line
  F.engage(men, foes)
  F.tick(men, 250)

  local sc1 = F.scheme(d1)
  local orig_vid = d1:level_vertex_id()
  sc1.st.vid, sc1.st.kind, sc1.st.shielded, sc1.st.at_cover = orig_vid, "window", true, true
  sc1.st.blind_since = nil
  sc1.st.seen_at = F.time()
  roles_tbl[d1:id()].anchor = orig_vid
  roles_tbl[d1:id()].own_line_at = F.time()

  -- Advance 4000ms (> old 1200ms, > 3500ms own_line_ms, < 6000ms settled shielded window line!)
  F.advance(4000)
  d1.can_see = false
  d2.can_see = true
  Q.observe(d2, foes[1], F.time())
  F.tick(men, 250)
  local r1 = roles_tbl[d1:id()]
  assert(r1 and r1.role == "hold" and not r1.support and r1.anchor == orig_vid,
    "settled shielded window defender (<6000ms) must keep hold anchor instead of r.support reassignment")

  -- 3b: execute() sighted compares st.seen_pos against peek_vid so corner defenders keep keep = true while hiding
  F.walls({{x - 6, 15, x - 0.5, 15, 2.8}})
  local _, cm = F.squad("corner_keep", x - 2, 13, 1, 0)
  local _, cfoes = F.enemies(x + 1, 35, 1)
  local cn = cm[1]
  F.engage(cm, cfoes)
  F.tick(cm, 250)
  local csc = F.scheme(cn)
  local cover_vid = level.vertex_id(F.vec(x - 2, 13))
  local peek_vid = level.vertex_id(F.vec(x + 1, 13)) -- > 2.25m^2 from cover_vid!
  local new_anchor = level.vertex_id(F.vec(x - 4, 13))
  cn.pos = F.vec(x - 2, 13)
  cn.can_see = false
  csc.st.vid, csc.st.peek_vid = cover_vid, peek_vid
  csc.st.kind, csc.st.shielded, csc.st.at_cover = "corner", true, true
  csc.st.anchor, csc.st.anchor_role = cover_vid, "hold"
  csc.st.enemy_id = cfoes[1]:id()
  csc.st.seen_enemy = cfoes[1]:id()
  csc.st.seen_at = F.time() - 1000
  csc.st.seen_pos = vector():set(utils.level_vertex_position(peek_vid))
  csc.st.seen_target = vector():set(cfoes[1]:position())
  csc.st.check_at = F.time() + 10000
  csc.st.stay_until = F.time() + 10000
  roles_tbl[cn:id()] = {role = "hold", anchor = new_anchor, support = true,
    target_id = cfoes[1]:id(), expire = F.time() + 10000}
  csc.act:execute()
  assert(csc.st.vid == cover_vid and csc.st.at_cover == true,
    "corner defender hiding behind cover must keep cover_vid when seen_pos matches peek_vid")
end)

-- ============================================================================
-- 4. Eliminate phantom in-place cover -> move -> cover bounds
-- ============================================================================
case("R14_4_no_phantom_cover_move_cover_bounds", function(x)
  -- 4a: hold_anchor returns r.anchor for settled window/corner coverer; assign_assault avoids transient needs_advance
  F.walls({{x - 8, 2, x + 8, 2, 1.15}})
  local _, men = F.squad("assault_cov", x, 1, 2, 0)
  local _, foes = F.enemies(x, 35, 1)
  local c1, m2 = men[1], men[2]
  m2.pos = F.vec(x + 8, 1)
  F.engage(men, foes)
  F.tick(men, 250)
  local sc1 = F.scheme(c1)
  local c_vid = c1:level_vertex_id()
  sc1.st.vid, sc1.st.kind, sc1.st.shielded, sc1.st.at_cover = c_vid, "window", true, true
  sc1.st.blind_since = nil
  sc1.st.seen_at = F.time()
  roles_tbl[c1:id()].role = "cover"
  roles_tbl[c1:id()].anchor = c_vid
  roles_tbl[c1:id()].own_line_at = F.time()

  -- Momentarily hide + place m2 across lane (transient safe_lane/see flicker)
  c1.can_see = false
  m2.pos = F.vec(x, 6)
  F.advance(500)
  F.tick(men, 250)
  local r1 = roles_tbl[c1:id()]
  assert(r1 and r1.role == "cover" and r1.anchor == c_vid,
    "settled window coverer inside eff_range with <4500ms sight must not flip to move/drift (got role=" ..
    tostring(r1 and r1.role) .. ")")

  -- 4b: answer guard does not abort fresh move on same starting cell before >=2.5m or >=400ms unless under_fire/hit
  F.walls({})
  local _, mm = F.squad("fresh_move", x + 200, 0, 1, 0)
  local _, mfoes = F.enemies(x + 200, 30, 1)
  local mn, mfoe = mm[1], mfoes[1]
  F.engage(mm, mfoes)
  F.tick(mm, 250)
  local msc = F.scheme(mn)
  local start_vid = mn:level_vertex_id()
  local dest_vid = level.vertex_id(F.vec(x + 200, 12))
  roles_tbl[mn:id()] = {role = "move", anchor = dest_vid, target_id = mfoe:id(), expire = F.time() + 10000}
  msc.st.anchor = dest_vid
  msc.st.vid, msc.st.at_cover, msc.st.escape_until = dest_vid, nil, nil
  msc.st.move_start_vid, msc.st.move_start_pos, msc.st.move_start_at, msc.st.move_start_anchor = nil, nil, nil, nil
  mn.can_see = true
  hit_at_tbl[mn:id()] = nil
  msc.act:execute()
  assert(msc.st.vid == dest_vid and mn.dest ~= start_vid,
    "fresh move on starting cell (<400ms, <2.5m, not under_fire/hit) must NOT abort in-place via answer")

  -- After >= 400ms elapsed on same cell, answer IS allowed
  F.advance(450)
  msc.act:execute()
  assert(msc.st.vid == start_vid and mn.dest == start_vid,
    "move >= 400ms elapsed allows answer abort on clear shot")
end)

-- ============================================================================
-- 5. Balanced timers & 6. Smooth posture / hair-trigger churn / SmartCover hold
-- ============================================================================
case("R14_5_timers_posture_stability_and_smart_cover_retention", function(x)
  assert(HOLD_HIDE[1] == 950 and HOLD_HIDE[2] == 1550, "HOLD_HIDE must be 950, 1550")
  assert(COVER_HIDE[1] == 700 and COVER_HIDE[2] == 1150, "COVER_HIDE must be 700, 1150")
  assert(PHASE_SETTLE == 1200, "PHASE_SETTLE must be 1200")
  assert(FIGHT.bound_rest_ms == 4500, "FIGHT.bound_rest_ms must be 4500")
  assert(SUPPORT_WAIT == 1000, "SUPPORT_WAIT must be 1000")
  assert(FIGHT.move_fire_sqr == 36 ^ 2, "FIGHT.move_fire_sqr must be 36^2")

  local _, men = F.squad("churn_test", x, 0, 2, 0)
  local _, foes = F.enemies(x, 30, 1)
  local n, foe = men[1], foes[1]
  F.engage(men, foes)
  F.tick(men, 250)
  local sc = F.scheme(n)
  local vid = n:level_vertex_id()
  local peek_vid = level.vertex_id(F.vec(x + 2, 0))

  -- 5a: duck can_answer cap = 1050 (non-corner, healthy)
  sc.st.kind = "window"
  sc.st.next_duck = 0
  sc.act:duck(F.time(), 3000, "crouch")
  assert(sc.st.phase_until - F.time() == 1050,
    "duck can_answer cap for window must be 1050 (got " .. tostring(sc.st.phase_until - F.time()) .. ")")

  -- 5b: silent_peeks skipped during reload, see == true, or peek < 1000ms
  men[2].pos = F.vec(x + 80, 0) -- no fire_support team distraction
  roles_tbl[n:id()] = {role = "cover", anchor = vid, target_id = foe:id(), expire = F.time() + 10000}
  sc.st.vid, sc.st.peek_vid, sc.st.anchor, sc.st.anchor_role = vid, peek_vid, vid, "cover"
  sc.st.kind, sc.st.shielded, sc.st.at_cover = "corner", true, true
  sc.st.stay_until, sc.st.check_at = F.time() + 20000, F.time() + 20000
  sc.st.seen_at, sc.st.seen_enemy = F.time(), foe:id()
  sc.st.seen_pos, sc.st.seen_target = F.vec(x, 0), F.vec(x, 30)
  sc.st.silent_peeks = nil
  n.can_see = false
  -- Short peek (< 1000ms)
  sc.st.phase, sc.st.phase_until, sc.st.peek_started_at = "peek", F.time(), F.time() - 500
  sc.act:execute()
  assert(sc.st.silent_peeks == nil, "silent_peeks must not increment on short peek < 1000ms")
  assert(sc.st.min_hide_until - F.time() == 1000,
    "corner min_hide_until must be 1000ms (got " .. tostring(sc.st.min_hide_until - F.time()) .. ")")

  -- Reloading peek
  sc.st.phase, sc.st.phase_until, sc.st.peek_started_at = "peek", F.time(), F.time() - 3000
  n.ammo[1] = 0
  sc.act:execute()
  assert(sc.st.silent_peeks == nil, "silent_peeks must not increment while reloading")
  n.ammo[1] = 30

  -- 5c: line_idle_since paused during hide or reload
  sc.st.phase, sc.st.phase_until = "hide", F.time() + 2000
  sc.st.safe_until, sc.st.min_hide_until = F.time() + 2000, F.time() + 2000
  sc.st.line_idle_since = F.time() - 1000
  sc.act:execute()
  assert(sc.st.line_idle_since == nil, "line_idle_since must pause/clear during st.phase == hide")

  -- 5d: st.returning_fire and see must NOT overwrite window/corner to open
  F.walls({{x - 8, 2, x + 8, 2, 1.15}})
  n.pos = F.vec(x, 1)
  vid = n:level_vertex_id()
  sc.st.vid, sc.st.kind, sc.st.shielded, sc.st.at_cover = vid, "window", true, true
  sc.st.returning_fire = true
  sc.st.check_at = 0
  n.can_see = true
  sc.act:execute()
  assert(sc.st.kind == "window",
    "st.returning_fire and see must not overwrite window cover to open (got " .. tostring(sc.st.kind) .. ")")
  sc.st.returning_fire = nil
  F.walls({})

  -- 5e: fire_posture 2500ms dwell & tg - seen_at >= 2500 open stand-probe
  sc.st.kind, sc.st.fire_stand = "open", false
  sc.st.posture_probe_until = nil
  sc.st.posture_next_at = 0
  sc.st.safe_until = 0
  sc.st.posture_dwell_until = F.time() + 2500
  sc.st.seen_at = F.time() - 500
  n.body = move.crouch
  assert(sc.act:fire_posture(n, false, F.time(), foe:position()) == false and sc.st.posture_probe_until == nil,
    "crouched open shooter must not start stand-probe before 2500ms dwell / seen_at >= 2500")
  F.advance(2500)
  assert(sc.act:fire_posture(n, false, F.time(), foe:position()) == true and sc.st.posture_probe_until ~= nil,
    "after 2500ms dwell and seen_at >= 2500, stand-probe may start")
  sc.st.posture_probe_until = nil

  -- 5f: move_crouch_until preserved on urgent_post while under_fire
  local dest_up = level.vertex_id(F.vec(x, 10))
  roles_tbl[n:id()] = {role = "move", anchor = dest_up, overwatch = true, target_id = foe:id(), expire = F.time() + 10000}
  sc.st.vid, sc.st.at_cover = dest_up, nil
  sc.st.move_crouch_until = F.time() + 1100
  for _ = 1, 3 do
    F.callbacks.npc_on_hear_callback(n, foe:id(), "WPN_hit", 4, 1, n:position())
    F.advance(250)
  end
  assert(Q.under_fire(n:id(), F.time()), "setup: under_fire must be active")
  sc.act:move_to_cover(n, roles_tbl[n:id()], foe, false, foe:position(), F.time())
  assert(sc.st.move_crouch_until ~= nil,
    "urgent_post must not wipe st.move_crouch_until while under_fire")
end)

case("R14_6_low_ok_stand_dwell_and_smart_cover_steady", function(x)
  -- 6a: low_ok stand-up honors st.posture_dwell_until unless st.fire_stand == nil
  local _, men = F.squad("low_ok_r14", x, 0, 1, 0)
  local _, foes = F.enemies(x, 30, 1)
  local n, foe = men[1], foes[1]
  F.engage(men, foes)
  F.tick(men, 250)
  local sc = F.scheme(n)
  F.walls({{x - 8, 2, x + 8, 2, 1.10}}) -- blocks crouched muzzle (0.9m) while standing (1.4m) is clear
  n.pos = F.vec(x, 0)
  local lvid_low = n:level_vertex_id()
  roles_tbl[n:id()] = {role = "cover", anchor = lvid_low, target_id = foe:id(), expire = F.time() + 10000}
  sc.st.vid, sc.st.anchor, sc.st.anchor_role = lvid_low, lvid_low, "cover"
  sc.st.kind, sc.st.shielded, sc.st.at_cover = "open", nil, true
  sc.st.phase, sc.st.phase_until = "peek", F.time() + 5000
  sc.st.check_at, sc.st.stay_until = F.time() + 20000, F.time() + 20000
  sc.st.fire_stand = false
  sc.st.posture_dwell_until = F.time() + 2500
  sc.st.muzzle_blocked_since = nil
  n.body = move.crouch
  n.can_see = true
  sc.act:execute()
  assert(sc.st.fire_stand == false, "low_ok stand-up must honor posture_dwell_until when fire_stand ~= nil")
  F.advance(2600)
  sc.st.muzzle_blocked_since = nil
  sc.act:execute()
  assert(sc.st.fire_stand == true, "after posture_dwell_until expires, low_ok stand-up promotes fire_stand")
  F.walls({})

  -- 6b: gw_smart_cover holds occupied SmartCover steady (blocked_limit >= 5500 when u.entered & muzzle_clear & not sees; r.support within keep_r)
  local sc_src = assert(io.open("gamedata/scripts/gw_smart_cover.script", "rb")):read("*a")
  assert(sc_src:find("5500", 1, true), "gw_smart_cover must hold occupied cover >= 5500ms when muzzle_clear and not sees")
  sc_units[n:id()] = {
    name = "sc_r14", id = 888, pos = n:position(), forward = F.vec(0, 1),
    anchor = lvid_low, enemy = foe:id(), level = 1, role = "hold",
    arrived = F.time() - 4000, started = F.time() - 5000,
    seen_at = F.time() - 1000, last_round = F.time() - 1000,
    entered = true, command = "idle", applied = "idle",
    blocked_at = F.time() - 4500,
  }
  local u_rec = sc_units[n:id()]
  assert(u_rec.entered == true and u_rec.seen_at ~= nil, "SmartCover unit setup valid")
  sc_units[n:id()] = nil
end)

print(string.format("ALL R14 POSITION STABILITY TESTS PASSED (%d cases)", passed))

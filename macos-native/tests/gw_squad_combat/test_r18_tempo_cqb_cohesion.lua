-- Round 18 regression tests for gw_squad_combat.script & gw_squad_combat.ltx:
--   Problem A: upright contact_cover/escape sprint, concurrent cover-runner cap, calm improve_cover,
--              working cover stability & flank hysteresis, blind cover unsticking & synthetic_entry majority.
--   Problem C: close-range muzzle_clear narrow cone, CQB direct-line non-stall, head-on CQB rush hide/duck/wait breakout.
--   Problems B & D: symmetric forward-lead cap, reposition creep cap, pair breaching & flanking,
--                   no premature 10-17m free handoff, generalized lone_doorway_point, finish/sweep/crush/task_ignores/rally.
-- Usage: SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/test_r18_tempo_cqb_cohesion.lua gamedata/scripts/gw_squad_combat.script gamedata/configs/ai_tweaks/gw_squad_combat.ltx
assert(os.getenv("SIM_SMART_COVER") == "1", "requires SIM_SMART_COVER=1")
local base = arg[0]:match("^(.*/)") or ""
arg[1] = arg[1] or "gamedata/scripts/gw_squad_combat.script"
arg[2] = arg[2] or "gamedata/configs/ai_tweaks/gw_squad_combat.ltx"
dofile(os.getenv("FIXTURE") or (base .. "sim_dynamics.lua"))

local F = assert(GW_COMBAT_FIXTURE)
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
end

local roles_tbl = assert(find_upvalue(M.get_role, "roles"))
local groups_tbl = assert(find_upvalue(M.last_combat_at, "groups"))
local hit_at_tbl = assert(find_upvalue(M.recently_hit, "hit_at"))
local FIGHT = assert(find_upvalue(M.evaluator_squad_combat.evaluate, "FIGHT"))
local PHASE_SETTLE = assert(find_upvalue(FIGHT.roll, "PHASE_SETTLE"))
local update_squad_fn = assert(find_upvalue(M.on_game_start, "update_squad"))
local hold_anchor_fn = assert(find_upvalue(update_squad_fn, "hold_anchor"))
local BOUND_SPREAD = assert(find_upvalue(update_squad_fn, "BOUND_SPREAD"))

local function is_firing(npc)
  return npc.state ~= nil and npc.state:find("_fire", 1, true) ~= nil
end

local passed = 0
local serial = 260000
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
  F.reset()
  passed = passed + 1
  print("PASS " .. name)
end

-- ============================================================================
-- 1. Problem A: upright contact_cover/escape sprint, runner cap, calm improve_cover, LTX defaults
-- ============================================================================
case("R18_1_contact_cover_upright_sprint_runner_cap_and_ltx_defaults", function(x)
  assert(FIGHT.bound_rest_ms == 4500, "bound_rest_ms must be 4500, got " .. tostring(FIGHT.bound_rest_ms))
  assert(PHASE_SETTLE == 1200, "PHASE_SETTLE must be 1200, got " .. tostring(PHASE_SETTLE))
  assert(BOUND_SPREAD == 12, "BOUND_SPREAD must be 12, got " .. tostring(BOUND_SPREAD))
  local ltx_src = assert(io.open(arg[2], "rb")):read("*a")
  assert(ltx_src:find("animated_cover_radius%s*=%s*5"), "ltx animated_cover_radius must be 5")
  assert(ltx_src:find("animated_seat_reach%s*=%s*3"), "ltx animated_seat_reach must be 3")

  -- 1a: contact_cover and urgent escape_until move upright (assault/assault_fire), not sneak_run
  local sq, men = F.squad("r18_cc", x, 0, 4, 0)
  local _, foes = F.enemies(x, 30, 2)
  local n1 = men[1]
  local sc1 = F.scheme(n1)
  local dest_vid = level.vertex_id(F.vec(x + 6, 0))
  sc1.st.vid = dest_vid
  sc1.st.move_crouch_until = F.time() + 5000
  sc1.act:move_to_cover(n1, {role = "cover", contact_cover = true}, foes[1], true, foes[1].pos, F.time())
  assert(n1.state == "assault" or n1.state == "assault_fire",
    "contact_cover must sprint upright (assault/assault_fire), got " .. tostring(n1.state))

  sc1.st.escape_until = F.time() + 4000
  sc1.st.move_crouch_until = F.time() + 5000
  sc1.act:move_to_cover(n1, {role = "cover"}, foes[1], true, foes[1].pos, F.time())
  assert(n1.state == "assault" or n1.state == "assault_fire",
    "urgent escape_until must move upright (assault/assault_fire), got " .. tostring(n1.state))

  -- Ordinary role="cover" without contact_cover/escape_until preserves crouch reposition
  sc1.st.escape_until = nil
  sc1.act:move_to_cover(n1, {role = "cover"}, foes[1], true, F.vec(x, 50), F.time())
  assert(n1.state == "sneak_run", "ordinary far cover shift keeps sneak_run, got " .. tostring(n1.state))

  -- 1b: Concurrent cover-runner cap (max(1, n-2)) while hot_sq keeps >=2 shooters fighting
  F.walls({{x - 8, 4, x + 8, 4, 1.0}})
  for i, m in ipairs(men) do
    m.pos = F.vec(x + (i - 2.5) * 3, 0)
    m.ammo[1] = 60
  end
  F.engage(men, foes)
  F.tick(men, 250)
  local g = assert(groups_tbl[sq.id])
  g.fire_at = F.time()
  -- Put 2 of 4 fighters into active cover-running (escape_until) -> cap = max(1, 4-2) = 2 reached!
  for k = 1, 2 do
    local st_k = F.scheme(men[k]).st
    st_k.at_cover = nil
    st_k.escape_until = F.time() + 5000
    st_k.vid = level.vertex_id(F.vec(x + k * 2, 3))
  end
  assert(FIGHT.can_cover_run(men[3], F.time()) == false,
    "4-man hot squad with 2 active runners must cap 3rd runner so >=2 shooters stay fighting")
  local sc3 = F.scheme(men[3])
  sc3.st.at_cover, sc3.st.kind, sc3.st.escape_until = true, "open", nil
  sc3.st.cover_search_at = 0
  local r3 = roles_tbl[men[3]:id()] or {role = "cover", anchor = men[3]:level_vertex_id(), expire = F.time() + 10000}
  roles_tbl[men[3]:id()] = r3
  local took = sc3.act:take_cover(men[3], r3, foes[1].pos, F.time(), foes[1], true)
  assert(took == false and sc3.st.returning_fire == true,
    "take_cover when runner cap reached must return fire instead of emptying the firing line")

  -- 1c: improve_cover must never yank a hot active shooter (sees + recently_fired < 2500)
  for k = 1, 2 do F.scheme(men[k]).st.escape_until = nil end
  men[3].ammo[1] = 59
  Q.sample(men[3], F.time())
  men[3].ammo[1] = 57
  F.advance(250)
  Q.sample(men[3], F.time())
  sc3.st.cover_upgrade_at = 0
  g.cover_step_at = 0
  g.fire_at = F.time()
  assert(sc3.act:improve_cover(men[3], r3, foes[1], foes[1].pos, F.time(), false) == false,
    "improve_cover must not yank active hot shooter who sees and recently fired")
end)

-- ============================================================================
-- 2. Problem A: working cover stability, flank hysteresis (~3.5s), hold_anchor on cst.vid
-- ============================================================================
case("R18_2_working_cover_stability_flank_hysteresis_and_hold_anchor", function(x)
  F.walls({{x - 6, 2, x + 6, 2, 1.05}})
  local _, men = F.squad("r18_hyst", x, 1, 2, 0)
  local _, foes = F.enemies(x, 28, 1)
  local n, foe = men[1], foes[1]
  n.ammo[1] = 60
  F.engage(men, foes)
  F.tick(men, 250)
  local sc = F.scheme(n)
  local orig_vid = n:level_vertex_id()
  roles_tbl[n:id()] = {role = "cover", anchor = level.vertex_id(F.vec(x + 2, 1)), target_id = foe:id(), expire = F.time() + 30000}
  sc.st.vid, sc.st.anchor, sc.st.anchor_role = orig_vid, roles_tbl[n:id()].anchor, "cover"
  sc.st.kind, sc.st.shielded, sc.st.at_cover = "window", true, true
  sc.st.stay_until = F.time() + 45000

  -- 2a: hold_anchor retains working cst.vid even when cst.vid ~= r.anchor
  assert(hold_anchor_fn(n, foe:position(), 27, "cover", foe) == orig_vid,
    "hold_anchor must retain working cst.vid when at_cover in window/corner")

  -- 2b: Flank hysteresis: removing wall while fighter sees & safe_lane clear within 35m holds ~3.5s before repositioning
  F.walls({})
  sc.st.check_at = 0
  F.advance(250)
  sc.act:execute()
  assert(sc.st.vid == orig_vid and sc.st.flanked_since ~= nil,
    "first flanked check with clear sight <=35m must arm st.flanked_since instead of bouncing immediately")

  F.advance(2100) -- 2nd check (< 3500ms)
  sc.act:execute()
  assert(sc.st.vid == orig_vid and sc.st.flanked_since ~= nil,
    "second flanked check at <3500ms must still hold working shot")

  F.advance(2100) -- 3rd check (>= 3500ms)
  sc.act:execute()
  assert(sc.st.flanked_since == nil, "flanked check >= 3500ms must clear flanked_since and reposition")
end)

-- ============================================================================
-- 3. Problem A: blind cover unsticking & synthetic_entry majority check
-- ============================================================================
case("R18_3_blind_cover_unsticking_and_synthetic_entry_majority", function(x)
  -- 3a: synthetic_entry must NOT trigger when 3 of 4 fighters have clear LOS and only 1 is behind a corner
  F.walls({{x - 14, 10, x - 6, 10, 3.0}}) -- wall only blocks leftmost fighter at x-10
  local sq, men = F.squad("r18_syn", x, 0, 4, 0)
  men[1].pos = F.vec(x - 10, 0) -- behind wall
  men[2].pos = F.vec(x + 2, 0)  -- clear LOS
  men[3].pos = F.vec(x + 5, 0)  -- clear LOS
  men[4].pos = F.vec(x + 8, 0)  -- clear LOS
  local _, foes = F.enemies(x + 4, 28, 2)
  F.engage(men, foes)
  men[1].can_see = false
  F.tick(men, 250)
  local g = assert(groups_tbl[sq.id])
  assert(g.entry == nil, "1 walled straggler among 3 clear shooters must NOT trigger synthetic_entry")
  for i = 1, 4 do
    assert(not (roles_tbl[men[i]:id()] and roles_tbl[men[i]:id()].entry_staging),
      "clear street fight must not trap squadmates in entry_staging")
  end

  -- 3b: FIGHT.join_line uses sight_line (reed/bush-blinded fighter within 8m of firing mate gets a move)
  F.reset(); Q.reset()
  F.walls({{x + 998, 5, x + 1002, 5, 2.5, "reed"}}) -- bullets pass, eyes blocked!
  local _, rmen = F.squad("r18_reed", x + 1000, 0, 2, 0)
  local _, rfoes = F.enemies(x + 1000, 32, 1)
  rmen[1].pos = F.vec(x + 1000, 0) -- behind reed
  rmen[2].pos = F.vec(x + 1006, 0) -- 6m away (< 8m!), sees enemy clearly
  F.engage(rmen, rfoes)
  rmen[1].can_see = false
  rmen[2].can_see = true
  Q.observe(rmen[2], rfoes[1], F.time())
  local jvid = FIGHT.join_line(rmen[1], rfoes[1], rfoes[1].pos, rmen, nil, F.time(), nil, false)
  assert(jvid ~= nil, "bush-blinded fighter within 8m of firing mate must get join_line move via sight_line")

  -- 3c: FIGHT.join_line returns route-backed corner-wrap move when direct nav fails around solid wall
  F.reset(); Q.reset()
  F.walls({{x + 2005.5, -2, x + 2005.5, 16, 3.0}}) -- solid dividing wall between blind fighter and mate
  local _, wmen = F.squad("r18_wrap", x + 2000, 0, 2, 0)
  local _, wfoes = F.enemies(x + 2010, 32, 1)
  wmen[1].pos = F.vec(x + 2000, 4) -- behind dividing wall
  wmen[2].pos = F.vec(x + 2010, 4) -- around wall, sees enemy
  F.engage(wmen, wfoes)
  wmen[1].can_see = false
  wmen[2].can_see = true
  local wvid, wroute = FIGHT.join_line(wmen[1], wfoes[1], wfoes[1].pos, wmen, nil, F.time(), nil, false)
  assert(wvid ~= nil and wroute == true, "wall-separated blind fighter must get route-backed join_line wrap")

  -- 3d: no_sight_since grace trims to 4500ms when squad has fresh visual_evidence_at < 3500ms
  F.reset(); Q.reset()
  F.walls({{x + 3000 - 6, 4, x + 3000 + 6, 4, 2.5}})
  local sq_ns, nsmen = F.squad("r18_ns", x + 3000, 0, 2, 0)
  local _, nsfoes = F.enemies(x + 3000, 30, 1)
  nsmen[2].pos = F.vec(x + 3010, 0)
  F.engage(nsmen, nsfoes)
  F.tick(nsmen, 250)
  local sc_ns = F.scheme(nsmen[1])
  nsmen[1].can_see = false
  nsmen[2].can_see = true
  Q.observe(nsmen[2], nsfoes[1], F.time()) -- fresh visual_evidence_at = now
  roles_tbl[nsmen[1]:id()] = {role = "cover", anchor = nsmen[1]:level_vertex_id(), target_id = nsfoes[1]:id(), expire = F.time() + 30000}
  sc_ns.st.vid, sc_ns.st.anchor, sc_ns.st.anchor_role = nsmen[1]:level_vertex_id(), nsmen[1]:level_vertex_id(), "cover"
  sc_ns.st.kind, sc_ns.st.at_cover = "window", true
  sc_ns.st.seen_at = F.time() - 5000 -- > 4500ms (< 8000ms legacy!)
  sc_ns.st.seen_enemy = nil
  sc_ns.st.no_sight_since = nil
  sc_ns.st.stay_until, sc_ns.st.check_at = F.time() + 40000, F.time() + 40000
  sc_ns.act:execute()
  assert(sc_ns.st.no_sight_since == F.time(),
    "with fresh squad visual evidence (<3500ms), 5000ms blind fighter must arm no_sight_since immediately")
  local _ = sq_ns
end)

-- ============================================================================
-- 4. Problem C: CQB narrow muzzle_clear cone & head-on CQB rush break-out
-- ============================================================================
case("R18_4_cqb_muzzle_clear_and_head_on_rush_breakout", function(x)
  -- 4a: 1.1m wide doorway 1.2m ahead, enemy at 3.2m: narrow CQB muzzle_clear MUST return true
  F.walls({
    {x - 4, 1.2, x - 0.55, 1.2, 2.5},
    {x + 0.55, 1.2, x + 4, 1.2, 2.5},
  })
  assert(FIGHT.muzzle_clear(F.vec(x, 0), F.vec(x, 3.2), true, 1.2, false, nil, true) == true,
    "3.2m direct shot through 1.1m doorway with see=true must pass muzzle_clear")
  assert(FIGHT.muzzle_clear(F.vec(x, 0), F.vec(x, 3.2), true) == true,
    "3.2m direct shot through 1.1m doorway must pass narrowed CQB muzzle_clear")
  -- Direct center wall MUST still block
  F.walls({{x - 4, 1.2, x + 4, 1.2, 2.5}})
  assert(FIGHT.muzzle_clear(F.vec(x, 0), F.vec(x, 3.2), true, 1.2, false, nil, true) == false,
    "direct center wall at 1.2m must still fail muzzle_clear")

  -- 4b: Head-on CQB rush <=12m immediately breaks out of hide behind a real window sill, suppresses pressure_hide duck, breaks wait_until, and fires with fast_set
  F.walls({
    {x - 1.5, 1.0, x + 1.5, 1.0, 1.1}, -- real chest-high window sill (hides crouch, clears stand)
    {x - 4, 2.0, x - 0.55, 2.0, 2.5},
    {x + 0.55, 2.0, x + 4, 2.0, 2.5},
  })
  local _, men = F.squad("r18_cqb", x, 0, 1, 0)
  local _, foes = F.enemies(x, 8, 1) -- 8m head-on CQB!
  local n, foe = men[1], foes[1]
  n.ammo[1] = 30
  F.engage(men, foes)
  F.tick(men, 250)
  local sc = F.scheme(n)
  local lvid = n:level_vertex_id()
  roles_tbl[n:id()] = {role = "cover", anchor = lvid, target_id = foe:id(), expire = F.time() + 20000}
  sc.st.vid, sc.st.anchor, sc.st.anchor_role = lvid, lvid, "cover"
  sc.st.kind, sc.st.shielded, sc.st.at_cover = "window", true, true
  sc.st.phase, sc.st.phase_until = "hide", F.time() + 5000
  sc.st.min_hide_until, sc.st.safe_until = F.time() + 4000, F.time() + 4000
  sc.st.stay_until, sc.st.check_at = F.time() + 40000, F.time() + 40000
  n.can_see = true
  -- Feed heavy incoming fire pressure (would normally duck)
  F.callbacks.npc_on_hear_callback(n, foe:id(), "WPN_hit", 1, 1.0, F.vec(x + 0.5, 0.5))
  F.callbacks.npc_on_hear_callback(n, foe:id(), "WPN_hit", 1, 1.0, F.vec(x - 0.5, 0.5))
  sc.act:execute()
  assert(sc.st.phase == "peek" and sc.st.min_hide_until == nil and sc.st.safe_until == nil,
    "CQB <=12m head-on rush must immediately break out of hide and clear min_hide_until/safe_until")
  assert(is_firing(n), "CQB <=12m head-on rush through 1.1m doorway must immediately fire (got " .. tostring(n.state) .. ")")

  -- 4c: CQB <=12m breaks out of r.wait_until and dash_max2 suppression of answer
  F.walls({})
  sc.st.at_cover = nil
  sc.st.vid = level.vertex_id(F.vec(x + 6, 0))
  roles_tbl[n:id()].role = "move"
  roles_tbl[n:id()].wait_until = F.time() + 3000
  sc.act:execute()
  assert(is_firing(n), "CQB <=12m must break out of r.wait_until and shoot immediately (got " .. tostring(n.state) .. ")")
end)

-- ============================================================================
-- 5. Problem D: symmetric forward-lead cap & reposition creep cap
-- ============================================================================
case("R18_5_forward_lead_cap_and_reposition_creep_cap", function(x)
  local sq, men = F.squad("r18_lead", x, 0, 4, 0)
  local _, foes = F.enemies(x, 55, 2)
  -- men[1] is 18m ahead of men[2..4] without a buddy within 16m
  men[1].pos = F.vec(x, 22)
  men[2].pos = F.vec(x - 3, 4)
  men[3].pos = F.vec(x, 2)
  men[4].pos = F.vec(x + 3, 0)
  F.engage(men, foes)
  assert(FIGHT.ahead_of_squad(men[1], foes[1].pos, 13, 16, men) == true,
    "solo fighter 18m ahead of 2nd-closest mate must be flagged ahead_of_squad")
  assert(FIGHT.ahead_of_squad(men[2], foes[1].pos, 13, 16, men) == false,
    "rear mate must NOT be flagged ahead_of_squad")
  -- Bring men[2] forward as a buddy within 10m -> cohesive pair allowed
  men[2].pos = F.vec(x - 3, 20)
  assert(FIGHT.ahead_of_squad(men[1], foes[1].pos, 13, 16, men) == false,
    "fighter with same-floor buddy within 16m at front must not be lead-blocked")

  -- Put men[2] back at z=4 and verify assign_assault holds men[1] in cover instead of solo-bounding
  men[2].pos = F.vec(x - 3, 4)
  F.tick(men, 250)
  local r1 = roles_tbl[men[1]:id()]
  assert(r1 and r1.role == "cover",
    "solo fighter 18m ahead of squad must hold cover instead of chaining solo bounds (got " .. tostring(r1 and r1.role) .. ")")

  -- 5b: route leg ends early in execute() when >20m ahead of all own squadmates
  men[1].pos = F.vec(x, 26)
  local sc1 = F.scheme(men[1])
  local far_goal = level.vertex_id(F.vec(x, 50))
  local rt = {goal = far_goal, origin = F.vec(x, 10), started = F.time(), limit = 40}
  roles_tbl[men[1]:id()] = {role = "move", anchor = far_goal, route = rt, target_id = foes[1]:id(), expire = F.time() + 10000}
  sc1.st.anchor, sc1.st.anchor_role, sc1.st.at_cover = far_goal, "move", nil
  men[1].can_see = false
  sc1.act:execute()
  assert(rt.done == true, "route leg must end early once fighter pulls >20m ahead of all own squadmates")

  -- 5c: reposition clamps closer=false for ahead_of_squad & bounds role="cover" to <=14m of anchor
  local anch_pos = F.vec(x, 22)
  local anch_vid = level.vertex_id(anch_pos)
  local r_cov = {role = "cover", anchor = anch_vid, target_id = foes[1]:id(), expire = F.time() + 10000}
  roles_tbl[men[1]:id()] = r_cov
  men[1].pos = F.vec(x, 22)
  sc1.st.vid = anch_vid
  sc1.act:reposition(men[1], r_cov, foes[1].pos, F.time(), true)
  local picked_pos = utils.level_vertex_position(sc1.st.vid)
  assert(picked_pos:distance_to(anch_pos) <= 14.5,
    string.format("cover reposition must stay within <=14m of anchor (got %.1fm)", picked_pos:distance_to(anch_pos)))
  local _ = sq
end)

-- ============================================================================
-- 6. Problems B & D: pair breaching, pair flanking, no premature 10-17m free, generalized lone_doorway_point
-- ============================================================================
case("R18_6_pair_breach_pinch_and_no_premature_17m_free", function(x)
  -- 6a: No premature 10-17m jump to role="free" on visible human enemy (at 14m, stays in gw_squad_combat!)
  local _, men = F.squad("r18_14m", x, 0, 3, 0)
  local _, foes = F.enemies(x, 14, 1)
  F.engage(men, foes)
  F.tick(men, 250)
  F.advance(1600)
  F.tick(men, 250)
  for i, m in ipairs(men) do
    local role = M.get_role(m:id())
    assert(role ~= "free",
      string.format("fighter %d at 14m (> CLOSE_DIST=10m) must NOT prematurely hand off to role='free' (got %s)", i, tostring(role)))
  end

  -- 6b: Generalized lone_doorway_point blocks role="free" at >=4.5m when threats>=2 and 0 same-floor allies within 22m
  local _, lmen = F.squad("r18_lone", x + 500, 0, 2, 0)
  local _, lfoes = F.enemies(x + 500, 7, 2) -- 7m away (>=4.5m, <10m), 2 threats!
  lmen[1].pos = F.vec(x + 500, 0)
  lmen[2].pos = F.vec(x + 500, -35) -- 35m away (> 22m!)
  F.engage(lmen, lfoes)
  local lone_blk = FIGHT.nav.lone_doorway_point(lmen[1], lfoes[1].pos, lmen, {}, {local_threats = 2, estimate = 2, nearby = lmen})
  assert(lone_blk == true, "detached fighter at 7m vs 2 threats with 0 allies within 22m must block role='free'")
  -- Once buddy closes within 15m (<=22m), free is allowed at <10m
  lmen[2].pos = F.vec(x + 500, -15)
  local pair_blk = FIGHT.nav.lone_doorway_point(lmen[1], lfoes[1].pos, lmen, {}, {local_threats = 2, estimate = 2, nearby = lmen})
  assert(pair_blk == false, "fighter with same-floor buddy within 22m at 7m must not be blocked by lone_doorway_point")

  -- 6c: FIGHT.pinch requires n>=3 and n-pin_count>=2 when estimate>=2 (no solo flanker)
  F.walls({{x + 1000 - 10, 10, x + 1000 + 10, 10, 3.0}})
  local sq_p2, pmen2 = F.squad("r18_p2", x + 1000, 0, 2, 0)
  local _, pfoes2 = F.enemies(x + 1000, 22, 2)
  for _, m in ipairs(pmen2) do m.can_see = false end
  F.engage(pmen2, pfoes2)
  local gp2 = groups_tbl[sq_p2.id] or {name = "p2"}
  local p2_res = FIGHT.pinch(gp2, pmen2, {
    targets = {pfoes2[1], pfoes2[2]},
    ene_pos = {pfoes2[1].pos, pfoes2[2].pos},
    dist = {22, 22}, nearest = {22, 22},
  }, F.time(), {estimate = 2}, true)
  assert(p2_res == nil, "FIGHT.pinch must NOT launch 1 solo flanker in a 2-man squad vs 2 threats")

  local sq_p3, pmen3 = F.squad("r18_p3", x + 1000, 0, 3, 0)
  for _, m in ipairs(pmen3) do m.can_see = false end
  F.engage(pmen3, pfoes2)
  local gp3 = groups_tbl[sq_p3.id] or {name = "p3"}
  local p3_res = FIGHT.pinch(gp3, pmen3, {
    targets = {pfoes2[1], pfoes2[2], pfoes2[1]},
    ene_pos = {pfoes2[1].pos, pfoes2[2].pos, pfoes2[1].pos},
    dist = {22, 22, 22}, nearest = {22, 22, 22},
  }, F.time(), {estimate = 2}, true)
  if p3_res then
    local pins = 0
    for _ in pairs(p3_res.pin_set) do pins = pins + 1 end
    assert(3 - pins >= 2, "FIGHT.pinch vs >=2 threats must send >=2 flankers as a pair (flankers=" .. (3 - pins) .. ")")
  end

  -- 6d: FIGHT.nav.entry pair-breaches on the SAME tick for 2-man squad vs 2 threats through the same door
  F.reset(); Q.reset()
  local bx = x + 1500
  F.walls({
    {bx - 14, 12, bx - 1.5, 12, 3.0},
    {bx + 1.5, 12, bx + 14, 12, 3.0},
    {bx - 14, 12, bx - 14, 30, 3.0},
    {bx + 14, 12, bx + 14, 30, 3.0},
    {bx - 14, 30, bx + 14, 30, 3.0},
  })
  F.routes({bx - 12, bx + 12, 0, 32})
  local hid = F.fresh_id()
  F.smarts[hid] = {
    id = hid, is_smart = true, owning_faction = "bandit", position = F.vec(bx, 22),
    m_game_vertex_id = 1, name = function() return "r18_pair_house" end,
    props = {base = 1, territory = 0},
  }
  local sq_e, emen = F.squad("r18_ent2", bx, 4, 2, 0, hid)
  sq_e.assigned_target_id = hid
  local _, efoes = F.enemies(bx, 22, 2)
  for _, m in ipairs(emen) do m.can_see = false; m.ammo[1] = 30 end
  F.engage(emen, efoes)
  F.tick(emen, 250)
  local ge = assert(groups_tbl[sq_e.id])
  assert(ge.entry ~= nil and ge.entry2 ~= nil,
    "2-man squad breaching vs 2 threats must launch runner + runner2 on the same tick as a pair")
end)

-- ============================================================================
-- 7. Problem D: finish walk cap & hostile guard, sweep pacing, fan_goal, crush proximity, task_ignores, rally
-- ============================================================================
case("R18_7_finish_sweep_fan_crush_task_ignores_and_rally", function(x)
  -- 7a: FIGHT.finish caps solo walk >25m away from mates and blocks walking into live hostile squad <35m
  local sq_f, fmen = F.squad("r18_fin", x, 0, 2, 0)
  local _, ffoes = F.enemies(x, 35, 2)
  local wounded = ffoes[1]
  wounded.lying = true
  wounded.pos = F.vec(x, 35) -- 35m from fmen (>25m cap!)
  ffoes[2].pos = F.vec(x, 200) -- far away initially
  Q.note_down(wounded:id(), F.time())
  fmen[1].can_see, fmen[2].can_see = false, false
  assert(FIGHT.finish.too_far_from_mates(fmen[1], sq_f, wounded.pos, 25) == true,
    "wounded enemy 35m from squadmates must trigger >25m solo walk cap")
  assert(FIGHT.finish.update(fmen[1], db.storage[fmen[1]:id()], F.time(), 60, false) == false,
    "FIGHT.finish.update must refuse solo blind walk >25m away from mates")

  -- Move wounded within 18m (<25m), but put a live hostile within 25m (<35m) of wounded
  wounded.pos = F.vec(x, 18)
  ffoes[2].pos = F.vec(x, 40) -- 22m from wounded (<35m live hostile!)
  FIGHT.finish.next_npc[fmen[1]:id()] = 0
  assert(FIGHT.finish.live_hostile_near(fmen[1], sq_f, wounded.pos, 35, wounded:id()) == true,
    "live hostile 22m from wounded enemy must trigger <35m live-hostile guard")
  assert(FIGHT.finish.update(fmen[1], db.storage[fmen[1]:id()], F.time(), 60, false) == false,
    "FIGHT.finish.update must block walking into live hostile <35m")

  -- 7b: execute_sweep paces lead sweeper when >18m / >26m ahead of nearest own-squad mate
  local _, smen = F.squad("r18_swp", x + 500, 0, 2, 0)
  smen[1].pos = F.vec(x + 500, 22)
  smen[2].pos = F.vec(x + 500, 0) -- 22m behind (>18m, <=26m)
  local sw_goal = level.vertex_id(F.vec(x + 500, 55))
  local r_sw = {role = "sweep", anchor = sw_goal, sweep_focus = F.vec(x + 500, 55),
    sweep_center = F.vec(x + 500, 30), sweep_until = F.time() + 30000, expire = F.time() + 30000}
  roles_tbl[smen[1]:id()] = r_sw
  F.scheme(smen[1]).act:execute_sweep(smen[1], r_sw, F.time())
  assert(smen[1].state == "raid",
    "lead sweeper 22m ahead of mate must pace down to 'raid', got " .. tostring(smen[1].state))
  smen[1].pos = F.vec(x + 500, 30) -- 30m ahead (>26m)
  F.scheme(smen[1]).act:execute_sweep(smen[1], r_sw, F.time())
  assert(smen[1].state == "threat_na",
    "lead sweeper 30m ahead of mate must briefly hold ('threat_na'), got " .. tostring(smen[1].state))
  roles_tbl[smen[1]:id()] = nil

  -- 7c: FIGHT.fan_goal stays narrowed to <=26 deg
  local axis = F.vec(0, 1)
  local fg_goal = FIGHT.fan_goal(smen[1], 4, 5, F.vec(0, 0), F.vec(0, 30), axis, true, true, nil, 0, 30, 1)
  local deg = math.deg(math.acos(math.max(-1, math.min(1, fg_goal.z / math.sqrt(fg_goal.x ^ 2 + fg_goal.z ^ 2)))))
  assert(deg <= 27, string.format("FIGHT.fan_goal angle must be <=26 deg (got %.1f)", deg))

  -- 7d: crush requires >=2 friendly fighters physically within 28m of own.center
  F.reset(); Q.reset()
  local sq_c1, cmen1 = F.squad("r18_c1", x + 1000, 0, 1, 0) -- 1 solo fighter
  local _, cmen2 = F.squad("r18_c2", x + 1042, 0, 4, 0) -- 4 allies 42m away (<=55m support_radius, >28m!)
  local _, cfoes = F.enemies(x + 1000, 40, 1)
  F.engage(cmen1, cfoes)
  F.engage(cmen2, cfoes)
  F.tick(cmen2, 250)
  F.tick(cmen1, 250)
  F.advance(6500)
  update_squad_fn(sq_c1, F.time())
  local gc1 = assert(groups_tbl[sq_c1.id])
  assert(not gc1.crush, "solo fighter with allies >28m away must NOT trigger crush")

  -- 7e: approach_commander joining squad with lagging mate >20m behind does brief local rally
  F.reset(); Q.reset()
  local tid = F.fresh_id()
  local target = {id = tid, is_smart = true, owning_faction = "renegade", position = F.vec(x + 1500, 100),
    m_level_vertex_id = level.vertex_id(F.vec(x + 1500, 100))}
  F.smarts[tid] = target
  local gsq = F.enemies(x + 1500, 100, 4)
  F.board.smarts[tid] = {squads = {[gsq.id] = true}}
  local first, f1 = F.squad("r18_a1", x + 1500, 90, 4); first.assigned_target_id = tid
  local _, ffoe = F.enemies(x + 1500, 115, 2); F.engage(f1, ffoe)
  F.tick(f1, 250)
  local second, f2 = F.squad("r18_a2", x + 1540, 20, 3); second.assigned_target_id = tid
  f2[3].pos = F.vec(x + 1540, -10) -- 30m behind commander (>20m!)
  F.board.squads = {[first.id] = first, [second.id] = second}
  local ap = M.approach_commander(second, f2[1], target)
  assert(ap ~= nil and M.gathering(second) == true,
    "joining squad with mate >20m behind must enter brief local_rally gather phase")
  F.board.smarts[tid] = nil; F.board.squads = nil
  -- 7f: task_ignores raises march_own_fight_sqr to 110m when squad_engaged is true and mate is within 55m
  F.reset(); Q.reset()
  local tid2 = F.fresh_id()
  F.smarts[tid2] = {id = tid2, is_smart = true, owning_faction = "bandit", position = F.vec(x + 2500, 400),
    m_level_vertex_id = level.vertex_id(F.vec(x + 2500, 400))}
  local sq_t, tmen = F.squad("r18_ti", x + 2000, 0, 2, 0)
  sq_t.current_action = 0; sq_t.assigned_target_id = tid2
  tmen[1].pos = F.vec(x + 2000, 30) -- commander 30m ahead (<=55m)
  tmen[2].pos = F.vec(x + 2000, 0)
  local _, tfoes = F.enemies(x + 2000, 95, 1) -- 95m from tmen[2] (>80m legacy, <110m R18!)
  F.engage({tmen[1]}, tfoes)
  tmen[1].can_see = true
  tmen[2].can_see = false
  assert(M.task_ignores(tmen[2], tfoes[1]) == false,
    "marching squadmate within 55m of engaged mate must join own squad fight up to 110m (at 95m)")
end)

print(string.format("ALL R18 TEMPO/CQB/COHESION TESTS PASSED (%d cases)", passed))

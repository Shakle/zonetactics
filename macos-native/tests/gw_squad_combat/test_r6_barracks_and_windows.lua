-- Round 6 regression tests for barracks close-range assault, cover/corner parity,
-- Northern Farmstead indoor/window defense, and tall watchtower (<=20m) overwatch.
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_r6_barracks_and_windows.lua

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
local FIGHT = assert(find_upvalue(M.evaluator_squad_combat.evaluate, "FIGHT"))
local update_squad = assert(find_upvalue(F.callbacks.npc_on_update, "update_squad"))
local assign_defense = assert(find_upvalue(update_squad, "assign_defense"))
local rate_position = assert(find_upvalue(update_squad, "rate_position"))

local passed = 0
local serial = 310000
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
  db.level_doors = nil
  F.walls({})
  F.roofs({})
  F.water({})
  F.heights(nil)
  F.routes(nil)
  passed = passed + 1
  print("PASS " .. name)
end

local function is_firing(npc)
  return npc.state ~= nil and npc.state:find("_fire", 1, true) ~= nil
end

local function make_smart(x, z, owner, is_base, name)
  local sid = F.fresh_id()
  F.smarts[sid] = {
    id = sid,
    is_smart = true,
    owning_faction = owner or "stalker",
    position = F.vec(x, z),
    props = is_base and {base = 1, combat_entry_range = 65} or {base = 0, territory = 1},
    m_game_vertex_id = 1,
    m_level_vertex_id = level.vertex_id(F.vec(x, z)),
    name = function() return name or ("smart_" .. sid) end,
  }
  return sid, F.smarts[sid]
end

-- ============================================================================
-- B1. Barracks RC2: < 10m hit/under-fire attacker must NOT retreat >= 10m in
--     pick() or fire_sidestep()
-- ============================================================================
case("B1_close_range_hit_attacker_no_retreat_and_sidestep", function(x)
  -- Wall/cover 5m behind attacker (12m from defender at z=7)
  F.walls({{x - 6, -5, x + 6, -5, 2.5}})
  local _, men = F.squad("bar_b1", x, 0, 2, 0)
  local _, foes = F.enemies(x, 7, 1)
  local a, foe = men[1], foes[1]
  men[2].pos = F.vec(x + 8, -2) -- non-blocking flank mate
  a.pos = F.vec(x, 0)           -- 7m from defender (< CLOSE_DIST=10)
  a.health = 0.65
  a.can_see = true
  foe.pos = F.vec(x, 7)
  F.engage(men, foes)
  Q.observe(a, foe, F.time())
  hit_at_tbl[a:id()] = F.time() - 400
  Q.on_hit(a, foe, F.time() - 400)

  local sc = F.scheme(a)
  local r = {role = "cover", anchor = a:level_vertex_id(), expire = F.time() + 8000}
  roles_tbl[a:id()] = r
  sc.act:pick(a, r, foe.pos, F.time())
  local picked_pos = utils.level_vertex_position(sc.st.vid)
  assert(picked_pos:distance_to(foe.pos) < 9.5,
    "hit <10m attacker must NOT pick cover >=10m away, got dist=" .. tostring(picked_pos:distance_to(foe.pos)))

  -- fire_sidestep also respects <10m min_enemy_dist
  sc.st.vid = a:level_vertex_id()
  sc.st.kind = "open"
  sc.st.at_cover = true
  local stepped = sc.act:fire_sidestep(a, r, foe.pos, F.time(), true, false)
  if stepped then
    local sp = utils.level_vertex_position(sc.st.vid)
    assert(sp:distance_to(foe.pos) < 10.0 and sp:distance_to(foe.pos) >= 2.5,
      "fire_sidestep <10m attacker must stay in [2.5, 10) range, got " .. tostring(sp:distance_to(foe.pos)))
  end

  sc.act:execute()
  assert(a.state ~= "sneak_run", "hit <10m attacker with clear shot must not crawl in silent sneak_run")
  assert(is_firing(a), "hit <10m attacker must return fire immediately, got " .. tostring(a.state))
end)

-- ============================================================================
-- B2. Barracks RC1: Healthy hit attacker does NOT enter 7s blind flight;
--     short <=3000ms cover step & cover role fires on arrival & 3.5m dash cap
-- ============================================================================
case("B2_healthy_hit_attacker_take_cover_no_7s_blind_flight_and_arrival_return_fire", function(x)
  -- Solid blind wall 6m behind (would lure 11.5m blind fallback previously)
  F.walls({
    {x - 6, -6, x + 6, -6, 3.0},
  })
  local _, men = F.squad("bar_b2a", x, 0, 1, 0)
  local _, foes = F.enemies(x, 14, 1)
  local a, foe = men[1], foes[1]
  a.pos = F.vec(x, 0)
  a.health = 0.85
  a.can_see = true
  F.engage(men, foes)
  Q.observe(a, foe, F.time())
  hit_at_tbl[a:id()] = F.time()
  Q.on_hit(a, foe, F.time())

  local sc = F.scheme(a)
  roles_tbl[a:id()] = {role = "cover", anchor = a:level_vertex_id(), expire = F.time() + 8000}
  sc.st.vid = a:level_vertex_id()
  sc.st.kind = "open"
  sc.st.at_cover = false
  local took = sc.act:take_cover(a, roles_tbl[a:id()], foe.pos, F.time(), foe, true)
  assert(took == false and sc.st.escape_until == nil and sc.st.returning_fire == true,
    "healthy hit attacker with clear shot & no firing shelter must return fire without 7s blind flight")
  sc.act:execute()
  assert(is_firing(a), "healthy hit attacker must fire back immediately, got " .. tostring(a.state))

  -- Part 2: Low firing cover (1.05m sandbag window) -> capped escape_until <= 3000ms (not 7000ms),
  -- and attacking role='cover' enters returning_fire immediately on arrival (no silent duck)
  F.reset(); Q.reset(); F.walls({{x - 3, 2, x + 3, 2, 1.05}})
  local _, men2 = F.squad("bar_b2b", x, -1, 1, 0)
  local _, foes2 = F.enemies(x, 16, 1)
  local a2, foe2 = men2[1], foes2[1]
  a2.pos = F.vec(x, -1.5)
  a2.health = 0.85
  a2.can_see = true
  F.engage(men2, foes2)
  Q.observe(a2, foe2, F.time())
  hit_at_tbl[a2:id()] = F.time()
  Q.on_hit(a2, foe2, F.time())

  local sc2 = F.scheme(a2)
  local r2 = {role = "cover", anchor = a2:level_vertex_id(), expire = F.time() + 10000}
  roles_tbl[a2:id()] = r2
  sc2.st.vid = a2:level_vertex_id()
  sc2.st.kind = "open"
  sc2.st.at_cover = false
  local took2 = sc2.act:take_cover(a2, r2, foe2.pos, F.time(), foe2, true)
  if took2 then
    assert(sc2.st.escape_until ~= nil and (sc2.st.escape_until - F.time()) <= 3000,
      "answering attacker escape_until must be capped <=3000ms, got " .. tostring((sc2.st.escape_until or 0) - F.time()))
    local dest_p = utils.level_vertex_position(sc2.st.vid)
    -- Simulate arrival at sc2.st.vid
    a2.pos = F.vec(dest_p.x, dest_p.z)
    sc2.st.at_cover = false
    sc2.act:execute()
    assert(sc2.st.returning_fire == true and sc2.st.phase == "peek",
      "attacking role='cover' on arrival with clear shot must enter returning_fire instead of silent duck")
  end

  -- Part 3: dash_max2 3.5m fresh-hit cap extends to attacking role='cover'
  local far_win = level.vertex_id(F.vec(x + 6, 1))
  sc2.st.vid = far_win
  sc2.st.kind = "window"
  sc2.st.at_cover = false
  sc2.st.escape_until = nil
  sc2.st.returning_fire = nil
  a2.state = "threat_na"
  a2.body = move.standing
  a2.pos = F.vec(x, 1) -- 6m from far_win (> 3.5m)
  hit_at_tbl[a2:id()] = F.time()
  sc2.act:execute()
  assert(is_firing(a2), "attacking role='cover' >3.5m from cover with fresh hit must stop to return fire, got " .. tostring(a2.state))
end)

-- ============================================================================
-- B3. Barracks RC3: find_peek_vid & fire_sidestep window_fire_clear parity
--     (preserving test_smart_cover_fire.lua:929 wide edge rejection)
-- ============================================================================
case("B3_single_sided_corner_find_peek_vid_and_fire_sidestep_wfc_parity", function(x)
  -- Barracks wall ending at x+0.2, z=4 (height 2.8m)
  F.walls({{x - 6, 4.0, x + 0.2, 4.0, 2.8}})
  local _, men = F.squad("bar_b3", x - 0.5, 2.5, 1, 0)
  local _, foes = F.enemies(x + 3.0, 22.0, 1)
  local a, foe = men[1], foes[1]
  a.pos = F.vec(x - 0.5, 2.5)
  a.can_see = true
  F.engage(men, foes)

  local corner_vid = a:level_vertex_id()
  local kind, _, peek_vid = rate_position(a, corner_vid, foe.pos)
  assert(kind == "corner" and peek_vid ~= nil, "corner behind wall must find peek_vid")
  local peek_pos = utils.level_vertex_position(peek_vid)
  assert(FIGHT.window_fire_clear(peek_pos, foe.pos, true, false) == true,
    "find_peek_vid must select a peek vertex passing wide window_fire_clear")

  -- fire_sidestep also picks a vertex passing window_fire_clear when available
  local sc = F.scheme(a)
  local r = {role = "cover", anchor = corner_vid, expire = F.time() + 10000}
  roles_tbl[a:id()] = r
  sc.st.vid = corner_vid
  sc.st.kind = "open"
  sc.st.at_cover = true
  local stepped = sc.act:fire_sidestep(a, r, foe.pos, F.time(), true, false)
  assert(stepped == true and sc.st.vid ~= corner_vid, "fire_sidestep must find a clear step")
  local ss_pos = utils.level_vertex_position(sc.st.peek_vid or sc.st.vid)
  assert(FIGHT.window_fire_clear(ss_pos, foe.pos, true, sc.st.kind == "window") == true,
    "fire_sidestep destination must pass window_fire_clear")

  -- Preserve test_smart_cover_fire.lua:929: single-sided close edge at 20m still fails wide muzzle_clear
  F.walls({{x - 5, 1.0, x + 0.15, 1.0, 2.5}})
  assert(not FIGHT.window_fire_clear(F.vec(x, 0), F.vec(x + 4.0, 20.0), true, false),
    "preserve test_smart_cover_fire.lua:929 wide edge rejection")
end)

-- ============================================================================
-- B4. Barracks RC4: exit_rx rx_peek_fails hysteresis + 4-attacker convergence
-- ============================================================================
case("B4_multi_attacker_rx_ff_corner_stability_and_convergence", function(x)
  F.walls({{x - 5, 4.0, x + 0.2, 4.0, 2.8}})
  local _, men = F.squad("bar_b4", x - 0.5, 2.5, 4, 0)
  local _, foes = F.enemies(x + 2.0, 14.0, 1)
  local a, foe = men[1], foes[1]
  a.pos = F.vec(x, 3)
  F.engage(men, foes)

  local sc = F.scheme(a)
  local nst = db.storage[a:id()]
  local corner_vid = level.vertex_id(F.vec(x, 3))
  local peek_vid = level.vertex_id(F.vec(x + 1, 3))
  sc.st.vid = corner_vid
  sc.st.peek_vid = peek_vid
  sc.st.kind = "corner"
  sc.st.phase = "peek"
  sc.st.at_cover = true
  sc.st.anchor = corner_vid

  -- First brief rx_ff pass-by must NOT wipe rx_peek or downgrade corner -> open
  nst.rx_dont_shoot = true
  sc.act:finalize()
  assert(sc.st.rx_peek_fails == 1 and sc.st.rx_peek == peek_vid,
    "first exit_rx must preserve st.rx_peek with rx_peek_fails=1")
  nst.rx_dont_shoot = false
  F.advance(200)
  sc.act:initialize()
  assert(sc.st.kind == "corner" and sc.st.peek_vid == peek_vid,
    "initialize from_rx after 1st pass-by must preserve corner & peek_vid")

  -- Second consecutive exit_rx without a shot wipes st.rx_peek
  nst.rx_dont_shoot = true
  sc.act:finalize()
  assert(sc.st.rx_peek == nil and sc.st.rx_peek_fails == nil,
    "second consecutive exit_rx must wipe st.rx_peek and reset rx_peek_fails")
  nst.rx_dont_shoot = false

  -- Clean shot resets rx_peek_fails
  sc.st.rx_peek_fails = 1
  sc.st.vid = corner_vid
  sc.st.peek_vid = peek_vid
  sc.st.kind = "corner"
  sc.st.phase = "peek"
  sc.st.phase_until = F.time() + 5000
  sc.st.at_cover = true
  sc.st.check_at = F.time() + 5000
  sc.st.stay_until = F.time() + 5000
  a.pos = F.vec(x + 1, 3)
  a.can_see = true
  Q.observe(a, foe, F.time())
  men[2].pos = F.vec(x + 20, 0) -- clear lane
  men[3].pos = F.vec(x + 21, 0)
  men[4].pos = F.vec(x + 22, 0)
  roles_tbl[a:id()] = {role = "cover", anchor = corner_vid, expire = F.time() + 10000}
  sc.act:execute()
  F.advance(150)
  a.ammo[1] = a.ammo[1] - 1
  sc.act:execute()
  assert(sc.st.rx_peek_fails == nil, "clean shot must reset st.rx_peek_fails")

  -- 4-attacker barracks convergence around 1 lone defender with passing ally
  F.reset(); Q.reset()
  F.walls({
    {x - 8, 12, x - 3, 12, 2.8},
    {x + 3, 12, x + 8, 12, 2.8},
  })
  local _, att = F.squad("bar_conv", x, 4, 4, 0)
  local _, lone = F.enemies(x, 15, 1)
  att[1].pos = F.vec(x - 4, 4)
  att[2].pos = F.vec(x - 1.5, 6.5) -- ~2.5m / 0.85m off-axis relative to att[1]
  att[3].pos = F.vec(x + 2, 5)
  att[4].pos = F.vec(x + 5, 4)
  for _, m in ipairs(att) do m.can_see = true; m.ammo[1] = 30 end
  lone[1].pos = F.vec(x, 15)
  lone[1].can_see = true
  F.engage(att, lone)
  F.engage(lone, att)
  local shots_att = 0
  for _ = 1, 24 do
    F.tick(att, 250)
    for _, m in ipairs(att) do
      if is_firing(m) then
        shots_att = shots_att + 1
        lone[1].health = lone[1].health - 0.15
        if lone[1].health <= 0 then
          lone[1].dead = true
          break
        end
      end
    end
    if lone[1].dead then break end
  end
  assert(lone[1].dead and shots_att >= 4,
    "4 attackers around 1 lone barracks defender must sustain fire and eliminate defender")
end)

-- ============================================================================
-- NF1. North Farmstead RC1: FIGHT.indoor_look chooses forward West window
--      over rear East doorway (while preserving north wall south redirect)
-- ============================================================================
case("NF1_indoor_look_prefers_forward_window_over_rear_doorway", function(x)
  -- WEST_HOUSE model: x-6..x+6, z=-5..+5, roof=3.4m
  -- West wall (x-6): window sill 1.25m along z=-2..+2
  -- East wall (x+6): doorway gap z=-1..+1 + level_doors entry on East wall
  F.roofs({{x - 6, -5, x + 6, 5, 3.4}})
  F.walls({
    {x - 6, -5, x - 6, -2, 3.4},
    {x - 6, -2, x - 6,  2, 1.25}, -- West window sill
    {x - 6,  2, x - 6,  5, 3.4},
    {x - 6,  5, x + 6,  5, 3.4},
    {x - 6, -5, x + 6, -5, 3.4},
    {x + 6, -5, x + 6, -1, 3.4},
    {x + 6,  1, x + 6,  5, 3.4},
  })
  local _, men = F.squad("nf1", x - 4, 0, 1, 1)
  local _, foes = F.enemies(x - 20, 0, 1) -- enemy 16m West outside West window
  local npc, foe = men[1], foes[1]
  npc.pos = F.vec(x - 4.5, 0) -- 1.5m from West wall, solid jamb/blind angle or crouch wall check
  -- Register East doorway in db.level_doors (10.5m East, behind NPC)
  db.level_doors = {
    [99001] = F.vec(x + 6, 0),
  }
  -- Test from just north of window sill (x-4.5, z=2.2) so direct ray to foe (x-20, 0) hits wall at x-6
  npc.pos = F.vec(x - 4.5, 2.8)
  npc.can_see = false
  local look_pt = FIGHT.indoor_look(npc, {kind = "open"}, npc:position(), foe.pos, F.time())
  assert(look_pt ~= nil, "indoor_look must return a valid look point")
  local axis = vector():sub(foe.pos, npc:position()); axis.y = 0; axis:normalize()
  local ldir = vector():sub(look_pt, npc:position()); ldir.y = 0; ldir:normalize()
  local dot = axis.x * ldir.x + axis.z * ldir.z
  assert(dot > 0.5, "FIGHT.indoor_look must prefer forward West window (dot>0.5) over rear East doorway, got dot=" .. tostring(dot))

  -- Also verify pass-1 forward scan_open_angles beats rear doorway when no window sill exists
  F.walls({
    {x - 6, -5, x - 6, -2, 3.4},
    {x - 6,  2, x - 6,  5, 3.4}, -- wide open doorway West (no sill)
    {x - 6,  5, x + 6,  5, 3.4},
    {x - 6, -5, x + 6, -5, 3.4},
    {x + 6, -5, x + 6, -1, 3.4},
    {x + 6,  1, x + 6,  5, 3.4},
  })
  FIGHT.nav.doors = {cache = {}, count = 0}
  local look_open = FIGHT.indoor_look(npc, {kind = "open"}, npc:position(), foe.pos, F.time() + 100)
  assert(look_open ~= nil and look_open.x < npc.pos.x,
    "pass-1 forward opening must beat rear doorway even without window sill")
end)

-- ============================================================================
-- NF2. North Farmstead RC2: Blind protected indoor anchor must NOT block
--      FIGHT.defense.assign; indoor blind patience shortened to 400ms
-- ============================================================================
case("NF2_blind_protected_indoor_anchor_reassigned_and_400ms_patience", function(x)
  F.roofs({{x - 6, -6, x + 6, 6, 3.4}})
  F.walls({
    {x - 6, -6, x - 6, -4, 3.4},
    {x - 6, -4, x - 6, -1, 1.25}, -- West window (far enough south so NW corner z=4 is genuinely blind)
    {x - 6, -1, x - 6,  6, 3.4},
    {x - 6,  6, x + 6,  6, 3.4},
    {x - 6, -6, x + 6, -6, 3.4},
    {x + 6, -6, x + 6, -1, 3.4},
    {x + 6,  1, x + 6,  6, 3.4},
  })
  local sid = make_smart(x + 8, 0, "stalker", true, "nf_west_house")
  local sq, men = F.squad("nf2_def", x - 4, 4, 1, 1, sid)
  local _, foes = F.enemies(x - 22, 0, 1)
  local def, foe = men[1], foes[1]
  def.pos = F.vec(x - 4, 4) -- behind solid NW wall corner: FIGHT.protected == true, blind!
  def.can_see = false
  F.engage(men, foes)
  assert(FIGHT.protected(def, def:level_vertex_id(), foe.pos) == true,
    "precondition: blind NW indoor cell is protected by wall")
  assert(FIGHT.fire_from(def:position(), foe.pos, true) == false,
    "precondition: blind NW indoor cell has no firing line")

  -- 1) FIGHT.defense.assign shortens indoor blind patience to 400ms
  local g = {name = "nf2_g", seen = {}}
  groups_tbl[sq.id] = g
  assert(FIGHT.defense.assign(g, def, 0, F.smarts[sid].position, foe.pos, F.time(), F.smarts[sid]) == nil,
    "initial tick respects 400ms patience")
  F.advance(450)
  local post_vid = FIGHT.defense.assign(g, def, 0, F.smarts[sid].position, foe.pos, F.time(), F.smarts[sid])
  assert(post_vid ~= nil, "indoor blind defender must get window post after 400ms (not 1500ms)")
  local pk = rate_position(def, post_vid, foe.pos)
  assert(pk == "window" or pk == "corner", "assigned post must be window/corner, got " .. tostring(pk))

  -- 2) assign_defense must NOT keep blind protected old.anchor after brief 2000ms window
  g.def_posts = {}
  g.def_next = {}
  g.def_blind = {}
  roles_tbl[def:id()] = {
    role = "hold",
    anchor = def:level_vertex_id(),
    anchor_at = F.time() - 2500,
    target_id = foe:id(),
    expire = F.time() + 10000,
  }
  local info = {
    targets = {foe}, ene_pos = {foe.pos}, dist = {def:position():distance_to(foe.pos)},
    nearest = {def:position():distance_to(foe.pos)}, sees = {false},
    all_zombied = false,
  }
  assign_defense(g, men, info, F.time(), F.smarts[sid], true, men)
  F.tick({}, 250)
  F.tick({}, 250)
  assign_defense(g, men, info, F.time(), F.smarts[sid], true, men)
  local new_r = roles_tbl[def:id()]
  assert(new_r and new_r.anchor ~= def:level_vertex_id(),
    "blind protected indoor old.anchor must NOT block reassignment to window post")
end)

-- ============================================================================
-- NF3. North Farmstead RC3: close defense shot (< 35m) wakes indoor garrison
--      defender via make_object_visible_somewhen even when wall_blocks_threat
-- ============================================================================
case("NF3_close_def_shot_wakes_indoor_garrison_defender", function(x)
  F.roofs({{x - 6, -6, x + 6, 6, 3.4}})
  F.walls({
    {x - 6, -6, x - 6, 6, 3.4}, -- solid wall between indoor defender and shooter
    {x - 6,  6, x + 6, 6, 3.4},
    {x - 6, -6, x + 6, -6, 3.4},
    {x + 6, -6, x + 6, -1, 3.4},
    {x + 6,  1, x + 6, 6, 3.4},
  })
  local sid = make_smart(x + 8, 0, "stalker", true, "nf_garrison")
  local out_sq, out_sq_m = F.squad("nf3_out", x + 10, 0, 1, 1, sid)
  local in_sq, in_sq_m = F.squad("nf3_in", x, 0, 1, 1, sid)
  out_sq.assigned_target_id = sid
  in_sq.assigned_target_id = sid
  local _, foes = F.enemies(x - 18, 0, 1)
  local out_def, in_def, foe = out_sq_m[1], in_sq_m[1], foes[1]
  foe.gun_state = 12
  out_def.pos = F.vec(x + 10, 10)
  in_def.pos = F.vec(x, 0)
  out_def.can_see = false
  in_def.can_see = false
  db.storage[foe:id()] = db.storage[foe:id()] or {object = foe}

  local in_revealed_target
  in_def.make_object_visible_somewhen = function(_, who)
    in_revealed_target = who
  end
  local out_revealed_target
  out_def.make_object_visible_somewhen = function(_, who)
    out_revealed_target = who
  end

  assert(M.wall_blocks_threat(in_def, foe, foe.pos) == true,
    "wall_blocks_threat must remain true across solid wall")

  -- Outside garrison ally hears close_def_shot -> broadcasts wake-up to indoor garrison defender
  F.callbacks.npc_on_hear_callback(out_def, foe:id(), "WPN_shoot", 28 ^ 2, 1.0, foe.pos)
  assert(in_revealed_target ~= nil and in_revealed_target:id() == foe:id(),
    "same-base close_def_shot broadcast must invoke make_object_visible_somewhen on indoor defender")
  assert(out_revealed_target ~= nil, "outside defender also revealed")

  -- Direct hear on indoor defender when wall_blocked also reveals without triggering under_fire
  in_revealed_target = nil
  F.callbacks.npc_on_hear_callback(in_def, foe:id(), "WPN_shoot", 18 ^ 2, 1.0, foe.pos)
  assert(in_revealed_target ~= nil and in_revealed_target:id() == foe:id(),
    "direct close_def_shot on indoor defender must call make_object_visible_somewhen")
  assert(not Q.under_fire(in_def:id(), F.time()),
    "wall_blocked gunfire must still not mark indoor defender under_fire")
end)

-- ============================================================================
-- NF4. North Farmstead RC4 & RC5: own-building priority, threat-aligned iseeds,
--      and small-room indoor reposition
-- ============================================================================
case("NF4_own_building_priority_threat_seeds_and_small_room_reposition", function(x)
  -- Windowless EAST_BARN near center (x+4..x+9, z=-4..+4) & windowed WEST_HOUSE (x-18..x-12, z=-4..+4)
  F.roofs({
    {x + 4, -4, x + 9, 4, 3.4},
    {x - 18, -4, x - 12, 4, 3.4},
  })
  F.walls({
    -- EAST_BARN solid walls facing West
    {x + 4, -4, x + 4, 4, 3.4},
    {x + 4, -4, x + 9, -4, 3.4},
    {x + 4,  4, x + 9,  4, 3.4},
    {x + 9, -4, x + 9,  4, 3.4},
    -- WEST_HOUSE with West window sill (1.25m)
    {x - 18, -4, x - 18, -1.5, 3.4},
    {x - 18, -1.5, x - 18, 1.5, 1.25},
    {x - 18,  1.5, x - 18, 4, 3.4},
    {x - 18, -4, x - 12, -4, 3.4},
    {x - 18,  4, x - 12,  4, 3.4},
    {x - 12, -4, x - 12, -1, 3.4},
    {x - 12,  1, x - 12,  4, 3.4},
  })
  local sid, smart = make_smart(x, 0, "stalker", true, "nf_farm")
  local sq, men = F.squad("nf4_def", x - 14, 3, 1, 1, sid)
  local _, foes = F.enemies(x - 30, 0, 1) -- 12..16m West of WEST_HOUSE
  local def, foe = men[1], foes[1]
  def.pos = F.vec(x - 14, 3) -- inside WEST_HOUSE NW blind cell
  def.can_see = false
  F.engage(men, foes)

  local post_vid = FIGHT.defense.post(def, smart.position, foe.pos, 0, nil, F.time(), smart)
  assert(post_vid ~= nil, "defense.post must find WEST_HOUSE window post")
  local pp = utils.level_vertex_position(post_vid)
  assert(pp.x <= x - 12 and pp.x >= x - 18,
    "own-building priority + threat-aligned iseeds must pick WEST_HOUSE post, got x=" .. tostring(pp.x - x))

  -- Small 5x5m room indoor reposition (shift_d=4.5, min_dist=1.5)
  F.reset(); Q.reset(); F.roofs({{x - 2.5, -2.5, x + 2.5, 2.5, 3.4}})
  F.walls({
    {x - 2.5, 2.5, x - 0.8, 2.5, 3.4},
    {x - 0.8, 2.5, x + 0.8, 2.5, 1.25}, -- north window sill (1.25m)
    {x + 0.8, 2.5, x + 2.5, 2.5, 3.4},
    {x - 2.5, -2.5, x - 2.5, 2.5, 3.4},
    {x + 2.5, -2.5, x + 2.5, 2.5, 3.4},
    {x - 2.5, -2.5, x + 2.5, -2.5, 3.4},
  })
  local _, rmen = F.squad("nf4_rm", x - 1.5, -1.5, 1, 1)
  local _, rfoes = F.enemies(x, 18, 1)
  local rd, rfoe = rmen[1], rfoes[1]
  rd.pos = F.vec(x - 1.5, -1.5) -- blind SW corner of 5x5m room
  rd.can_see = false
  F.engage(rmen, rfoes)
  local sc = F.scheme(rd)
  local rr = {role = "hold", anchor = rd:level_vertex_id(), expire = F.time() + 10000}
  roles_tbl[rd:id()] = rr
  sc.st.vid = rd:level_vertex_id()
  sc.st.kind = "open"
  sc.st.at_cover = true
  sc.st.bad = {}
  sc.act:reposition(rd, rr, rfoe.pos, F.time(), true)
  local rp = utils.level_vertex_position(sc.st.vid)
  assert(sc.st.vid ~= rd:level_vertex_id() and rp.x >= x - 2.5 and rp.x <= x + 2.5 and rp.z >= -2.5 and rp.z <= 2.5,
    "small-room indoor reposition must find window cell within 1.5..4.5m inside room")
end)

-- ============================================================================
-- WT1. Tall watchtower (16m > 12m, <= 20m) overwatch & ladder_pass
-- ============================================================================
case("WT1_tall_watchtower_20m_overwatch_and_ladder_pass", function(x)
  -- Vertical ladder at (x, z=10..12) rising from y=0 to y=16.0m platform (z>=12)
  F.walls({
    {x - 12, 11.4, x - 0.6, 11.4, 20},
    {x + 0.4, 11.4, x + 12, 11.4, 20},
    {x - 0.6, 9.4, x - 0.6, 11.4, 20},
    {x + 0.4, 9.4, x + 0.4, 11.4, 20},
  })
  F.heights(function(px, pz)
    if pz >= 11.5 then return 16.0 end
    if math.abs(px - x) <= 0.5 and pz >= 10.5 then return 8.0 end
    return 0.0
  end)
  local sid, smart = make_smart(x, 6, "freedom", true, "mil_freedom_tower")
  local sq, men = F.squad("wt1_def", x, 6, 2, 1, sid)
  local _, foes = F.enemies(x, 52, 1)
  local watcher, climber, foe = men[1], men[2], foes[1]
  watcher.pos = F.vec(x, 6)
  watcher.can_see = false
  climber.pos = F.vec(x, 11)
  climber.pos.y = 16.0
  F.engage(men, foes)

  local foot_vid = level.vertex_id(F.vec(x, 10))
  local rung_vid = level.vertex_id(F.vec(x, 11))
  local lk = FIGHT.nav.ladder(rung_vid) or FIGHT.nav.ladder(foot_vid)
  assert(lk ~= nil, "tall tower ladder must be discovered")

  -- ladder_pass detects allied climber at +16m (> 12m, <= 20m)
  local top_vid = level.vertex_id(F.vec(x, 14))
  FIGHT.nav.ladder_pass(watcher, top_vid, F.time())
  local zone = FIGHT.nav.ladder_zone(lk)
  local lstore = FIGHT.nav.ladders
  assert(zone and lstore and lstore.busy[zone.id] and lstore.busy[zone.id].id == climber:id(),
    "ladder_pass must detect unregistered climber at dy=+16.0m (<=20.0m)")

  -- Clear climber so tower is free for overwatch selection
  lstore.busy[zone.id] = nil
  lstore.own[climber:id()] = nil
  climber.pos = F.vec(x - 10, 6)
  climber.pos.y = 0

  local g = {name = "wt1_g", seen = {}}
  groups_tbl[sq.id] = g
  local ow_vid
  for _ = 1, 4 do
    F.tick({}, 250)
    g.ow_next = nil
    ow_vid = FIGHT.defense.overwatch(g, watcher, smart.position, foe.pos, nil, F.time(), smart, 95, true, false)
    if ow_vid then break end
  end
  assert(ow_vid ~= nil, "defense.overwatch must select 16.0m tall watchtower post (<= 20.0m)")
  local ow_pos = utils.level_vertex_position(ow_vid)
  assert(ow_pos.y >= 15.0, "overwatch post must be on 16.0m tower top, got y=" .. tostring(ow_pos.y))
end)

print("ALL R6 BARRACKS AND WINDOWS TESTS PASSED (" .. passed .. " cases)")

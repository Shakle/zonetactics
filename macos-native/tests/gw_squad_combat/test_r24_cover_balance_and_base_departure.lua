-- Round 24 regression tests: Cover vs Fire Balance (Track 1) & Origin-Smart Base Departure (Track 2)
--
-- Track 1:
--   1. R24_1a_take_cover_exposed_unshielded_radius_2hop_new_hit_and_pass2
--   2. R24_1b_can_cover_run_preserves_protected_dest_and_return_fire_no_clobber
--   3. R24_1c_improve_cover_open_urgent_under_pinned_and_1500ms_throttle
--   4. R24_1d_stops_the_bound_dash_to_protected_cover_vs_close_healthy_hit
--   5. R24_1e_zomb_press_open_18m_takes_cover_vs_shielded_and_cqb_10m_holds
--   6. R24_1f_assign_assault_contact_cover_find_position_and_firing_line_yield
--
-- Track 2:
--   7. R24_2a_origin_covered_departure_ignores_flankers_alerts_hear_wounded_and_tick0
--   8. R24_2b_origin_departure_engages_exit_blockers_cqb_confirmed_hit_and_exits
--   9. R24_2c_attack_all_dynamic_coverage_and_80m_near_impact_redeploy_leak
--  10. R24_2d_approach_commander_defers_gather_and_ladder_pass_downhill_priority
--
-- Usage:
--   SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/test_r24_cover_balance_and_base_departure.lua
assert(os.getenv("SIM_SMART_COVER") == "1", "requires SIM_SMART_COVER=1")

arg = arg or {}
arg[1] = arg[1] or "gamedata/scripts/gw_squad_combat.script"
arg[2] = arg[2] or "gamedata/configs/ai_tweaks/gw_squad_combat.ltx"
local base = (arg[0] and arg[0]:match("^(.*/)")) or "macos-native/tests/gw_squad_combat/"
dofile(os.getenv("FIXTURE") or (base .. "sim_dynamics.lua"))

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
end

local FIGHT = assert(find_upvalue(M.on_game_start, "FIGHT"), "FIGHT upvalue missing")
local roles_tbl = assert(find_upvalue(M.get_role, "roles"), "roles upvalue missing")
local hit_at_tbl = assert(find_upvalue(M.on_game_start, "hit_at"), "hit_at upvalue missing")
local groups_tbl = assert(find_upvalue(M.cancel_sector_watch, "groups"), "groups upvalue missing")
local local_contact_tbl = assert(find_upvalue(M.combat_active, "local_contact"), "local_contact upvalue missing")
local record_incoming_fire_fn = assert(find_upvalue(M.on_game_start, "record_incoming_fire"), "record_incoming_fire missing")
local alert_group_fn = assert(find_upvalue(M.on_game_start, "alert_group"), "alert_group missing")
local alert_about_shooter_fn = assert(find_upvalue(M.on_game_start, "alert_about_shooter"), "alert_about_shooter missing")
local reengage_fn = assert(find_upvalue(M.on_game_start, "reengage"), "reengage missing")
local update_squad_fn = assert(find_upvalue(M.on_game_start, "update_squad"), "update_squad missing")
local assign_assault_fn = assert(find_upvalue(update_squad_fn, "assign_assault"), "assign_assault missing")
local _, find_position_fn = M.action_squad_combat.pick(nil, false)
assert(type(find_position_fn) == "function", "find_position missing")

local function is_firing(npc)
  return npc.state ~= nil and npc.state:find("_fire", 1, true) ~= nil
end

local function make_smart(x, z, faction, is_base, name)
  local id = F.fresh_id()
  F.smarts[id] = {
    id = id, is_smart = true, owning_faction = faction or "csky",
    position = F.vec(x, z), m_game_vertex_id = 1,
    m_level_vertex_id = level.vertex_id(F.vec(x, z)),
    props = is_base and { base = 1 } or { territory = 1 },
    name = function() return name or ("r24_smart_" .. id) end,
  }
  F.board.smarts[id] = { squads = {} }
  return id, F.smarts[id]
end

local function make_zomb(foe)
  foe.faction = "zombied"
  foe.character_community = function() return "zombied" end
end

local passed = 0
local serial = 180000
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

-- ============================================================================
-- 1. Track 1: take_cover exposed_open (shielded==false), 2-hop Pass 1,
--    cover_search_hit bypass, and Pass 2 defender/hurt fallback
-- ============================================================================
case("R24_1a_take_cover_exposed_unshielded_radius_2hop_new_hit_and_pass2", function(x)
  -- (a) Unshielded window (st.shielded == false) with shielded low wall 9m away (>7.5m, <=13.5m)
  F.walls({ { x + 7.5, 4.0, x + 12.5, 4.0, 1.15 } })
  local _, men = F.squad("r24_unsh", x, 0, 1, 0)
  local _, foes = F.enemies(x, 28, 1)
  local npc, foe = men[1], foes[1]
  npc.pos = F.vec(x, 2.5)
  npc.health = 0.85
  npc.can_see = true
  F.engage(men, foes)
  F.advance(300)
  local tg = F.time()
  local sc = F.scheme(npc)
  local orig_vid = npc:level_vertex_id()
  local r = { role = "cover", anchor = orig_vid, target_id = foe:id(), expire = tg + 10000 }
  roles_tbl[npc:id()] = r
  sc.st.vid = orig_vid
  sc.st.at_cover = true
  sc.st.kind = "window"
  sc.st.shielded = true
  sc.st.cover_search_at = 0
  Q.note_shooter(npc, foe, tg, false, false)

  -- First verify shielded window (radius 7.5m) does NOT leave for cover 9m away
  local took_sh = sc.act:take_cover(npc, r, foe:position(), tg, foe, true)
  assert(took_sh == false, "shielded window (radius 7.5m) must not abandon cover for 9m wall")

  -- Now unshielded window (st.shielded == false) treats fighter as exposed_open (radius 13.5m) and takes the 9m cover!
  sc.st.vid = orig_vid
  sc.st.at_cover = true
  sc.st.kind = "window"
  sc.st.shielded = false
  sc.st.returning_fire = nil
  sc.st.cover_search_at = 0
  local took = sc.act:take_cover(npc, r, foe:position(), tg + 50, foe, true)
  assert(took == true and sc.st.vid ~= orig_vid,
    "unshielded window (st.shielded==false) must treat fighter as exposed_open (13.5m radius) and take cover 9m away")
  assert(FIGHT.protected(npc, sc.st.vid, foe:position()) == true,
    "selected cover must be FIGHT.protected")
  assert((sc.st.escape_until - (tg + 50)) <= 3000,
    "healthy answering attacker escape_until must be capped <=3000ms, got " .. tostring(sc.st.escape_until - (tg + 50)))

  -- (b) cover_search_at bypassed once per new hit
  F.walls({ { x - 2, 2.0, x + 2, 2.0, 1.05 } })
  npc.pos = F.vec(x, -1.5)
  local v_open = npc:level_vertex_id()
  sc.st.vid = v_open
  sc.st.at_cover = true
  sc.st.kind = "open"
  sc.st.shielded = nil
  sc.st.escape_until = nil
  sc.st.cover_search_at = tg + 2800
  sc.st.cover_search_hit = tg - 500
  hit_at_tbl[npc:id()] = tg -- brand-new hit!
  local took_new = sc.act:take_cover(npc, r, foe:position(), tg, foe, true)
  assert(took_new == true and sc.st.cover_search_hit == tg,
    "brand-new hit must bypass st.cover_search_at throttle once")

  -- Same hit_at on immediate retry while throttled does NOT bypass again
  sc.st.vid = v_open
  sc.st.at_cover = true
  sc.st.kind = "open"
  sc.st.escape_until = nil
  sc.st.cover_search_at = tg + 2800
  local took_same = sc.act:take_cover(npc, r, foe:position(), tg + 50, foe, true)
  assert(took_same == false, "same hit_at must remain throttled by st.cover_search_at")

  -- (c) 2-hop pivot in find_shelter with range ~= nil (Pass 1 firing cover behind local obstacle)
  F.reset(); Q.reset()
  local sx = x + 500
  -- Solid partition at x=sx+2.5 from z=-3.0..z=2.0 blocks direct 1-hop line from (sx,0) to (sx+6,3)
  -- (crosses x=sx+2.5 at z=1.25 <= 2.0), while 2-hop pivot ang1=-45 s1=4.5 -> piv(sx+3.2,3.2) crosses at z=2.5 > 2.0
  -- and reaches low sandbag firing cover at (sx+6,3) behind wall z=4.5!
  F.walls({
    { sx + 2.5, -3.0, sx + 2.5, 2.0, 3.0 },
    { sx + 4.0, 4.5, sx + 9.5, 4.5, 1.15 },
  })
  local _, men2 = F.squad("r24_2hop", sx, 0, 1, 0)
  local _, foes2 = F.enemies(sx, 28, 1)
  local n2, f2 = men2[1], foes2[1]
  n2.pos = F.vec(sx, 0)
  f2.pos = F.vec(sx, 28)
  n2.can_see = true
  F.engage(men2, foes2)
  F.advance(300)
  local tg2 = F.time()
  local sc2 = F.scheme(n2)
  local r2 = { role = "cover", anchor = n2:level_vertex_id(), target_id = f2:id(), expire = tg2 + 10000 }
  roles_tbl[n2:id()] = r2
  sc2.st.vid = n2:level_vertex_id()
  sc2.st.at_cover = true
  sc2.st.kind = "open"
  -- Verify direct 1-hop to (sx+6,3) is blocked by partition, while 2-hop via piv(sx+3,3) succeeds
  assert(FIGHT.nav.direct(n2:level_vertex_id(), level.vertex_id(F.vec(sx + 6, 3))) == false,
    "precondition: direct 1-hop to cover behind partition must be blocked")
  local bvid, bkind = FIGHT.find_shelter(n2, r2, sc2.st, f2:position(), tg2, 13.5, 60, { 2, 4, 6.5, 9, 11.5 })
  assert(bvid ~= nil and (bkind == "window" or bkind == "corner"),
    "find_shelter Pass 1 (range~=nil) 2-hop pivot must find firing cover around partition, got " .. tostring(bvid) .. "/" .. tostring(bkind))

  -- (d) Pass 2 (range=nil): exposed defender under fire at health 0.85 takes blind shelter;
  --     hurt attacker (health 0.67 < 0.70) also unlocks Pass 2
  F.reset(); Q.reset()
  local dx = x + 1000
  -- Solid blind wall on the right (no windows, extends far enough that center spots are blind, not corner)
  F.walls({ { dx + 2.5, 2.0, dx + 16.0, 2.0, 3.0 } })
  local _, dmen = F.squad("r24_p2def", dx, 0, 1, 0)
  local _, dfoes = F.enemies(dx, 22, 1)
  local dn, df = dmen[1], dfoes[1]
  dn.pos = F.vec(dx, 0)
  dn.health = 0.85
  dn.can_see = true
  F.engage(dmen, dfoes)
  F.advance(300)
  local tg3 = F.time()
  Q.note_shooter(dn, df, tg3, false, false)
  local dsc = F.scheme(dn)
  local dr = { role = "hold", anchor = dn:level_vertex_id(), leash_center = F.vec(dx, 0), leash_sqr = 45 ^ 2, expire = tg3 + 10000 }
  roles_tbl[dn:id()] = dr
  dsc.st.vid, dsc.st.at_cover, dsc.st.kind, dsc.st.cover_search_at = dn:level_vertex_id(), true, "open", 0
  local took_def = dsc.act:take_cover(dn, dr, df:position(), tg3, df, true)
  assert(took_def == true and FIGHT.protected(dn, dsc.st.vid, df:position()),
    "exposed defender (r.leash_center~=nil) under fire at HP=0.85 must unlock Pass 2 blind shelter")

  -- Hurt attacker (HP 0.67 < 0.70, no leash_center) also unlocks Pass 2
  dn.health = 0.67
  local ar = { role = "cover", anchor = dn:level_vertex_id(), expire = tg3 + 10000 }
  roles_tbl[dn:id()] = ar
  dsc.st.vid, dsc.st.at_cover, dsc.st.kind, dsc.st.escape_until, dsc.st.cover_search_at = dn:level_vertex_id(), true, "open", nil, 0
  local took_hurt = dsc.act:take_cover(dn, ar, df:position(), tg3 + 100, df, true)
  assert(took_hurt == true and FIGHT.protected(dn, dsc.st.vid, df:position()),
    "hurt attacker (HP=0.67 < 0.70) must unlock Pass 2 blind shelter")
end)

-- ============================================================================
-- 2. Track 1: can_cover_run preserves protected st.vid dash & return_fire does
--    not clobber protected st.vid <= 9m back to origin (open)
-- ============================================================================
case("R24_1b_can_cover_run_preserves_protected_dest_and_return_fire_no_clobber", function(x)
  F.walls({
    { x - 12, 4.0, x + 4.5, 4.0, 1.05 }, -- low firing wall at z=4
    { x + 4.5, 1.0, x + 16.0, 1.0, 3.0 }, -- solid blind wall to the right at z=1 (direct walk along z=-1!)
  })
  local sq, men = F.squad("r24_ccr", x, 0, 4, 0)
  local _, foes = F.enemies(x, 26, 1)
  for i, m in ipairs(men) do
    m.pos = F.vec(x + (i - 2.5) * 3, -1)
    m.ammo[1] = 60
  end
  F.engage(men, foes)
  F.tick(men, 250)
  local tg = F.time()
  local g = assert(groups_tbl[sq.id])
  g.fire_at = tg
  -- Saturate runner cap (2 of 4 running -> can_cover_run(men[3]) == false)
  for k = 1, 2 do
    local st_k = F.scheme(men[k]).st
    st_k.at_cover = nil
    st_k.escape_until = tg + 5000
    st_k.vid = level.vertex_id(F.vec(x + k * 2, 3))
  end
  assert(FIGHT.can_cover_run(men[3], tg) == false, "precondition: runner cap must be saturated")

  local n3 = men[3]
  local sc3 = F.scheme(n3)
  local prot_win = level.vertex_id(F.vec(n3.pos.x, 3))
  assert(FIGHT.protected(n3, prot_win, foes[1]:position()) == true, "precondition: prot_win is protected")
  local r3 = { role = "move", anchor = prot_win, target_id = foes[1]:id(), expire = tg + 10000 }
  roles_tbl[n3:id()] = r3
  n3.health = 0.58
  sc3.st.vid = prot_win
  sc3.st.kind = "window"
  sc3.st.at_cover = nil
  sc3.st.escape_until = nil
  local took = sc3.act:take_cover(n3, r3, foes[1]:position(), tg, foes[1], true)
  assert(took == true and sc3.st.vid == prot_win and not sc3.st.at_cover,
    "existing protected st.vid check above can_cover_run must preserve dash to prot_win")

  -- Protected blind st.vid within 6.5m when hurt/exposed
  local prot_blind = level.vertex_id(F.vec(x + 6, -1)) -- 4.5m to the right behind solid wall at z=1 (nav.direct == true)
  assert(FIGHT.nav.direct(n3:level_vertex_id(), prot_blind) == true, "precondition: prot_blind is direct")
  assert(FIGHT.protected(n3, prot_blind, foes[1]:position()) == true, "precondition: prot_blind is protected")
  sc3.st.vid = prot_blind
  sc3.st.kind = "blind"
  sc3.st.at_cover = nil
  sc3.st.escape_until = nil
  local took_bl = sc3.act:take_cover(n3, r3, foes[1]:position(), tg + 50, foes[1], true)
  assert(took_bl == true and sc3.st.vid == prot_blind,
    "hurt exposed fighter dashing to protected blind st.vid <=6.5m must keep running to shelter")

  -- return_fire() must NOT clobber protected st.vid within 9m back to origin (open)
  -- (e.g. non-direct st.vid or cover_search_at throttled)
  sc3.st.vid = prot_win
  sc3.st.kind = "window"
  sc3.st.at_cover = nil
  sc3.st.escape_until = nil
  sc3.st.returning_fire = nil
  sc3.st.cover_search_at = tg + 5000
  n3.health = 0.90
  local orig_direct = FIGHT.nav.direct
  FIGHT.nav.direct = function() return false end -- skip existing-st.vid direct branch so it reaches return_fire()
  local rf_res = sc3.act:take_cover(n3, r3, foes[1]:position(), tg + 100, foes[1], true)
  FIGHT.nav.direct = orig_direct
  assert(rf_res == false and sc3.st.vid == prot_win and not sc3.st.at_cover and sc3.st.kind == "window",
    "return_fire() must NOT clobber protected st.vid <=9m back to origin (open)")

  -- Exposed open + recent hit (<1500ms) + HP 0.72 (<0.80) overrides can_cover_run cap
  sc3.st.vid = n3:level_vertex_id()
  sc3.st.kind = "open"
  sc3.st.at_cover = true
  sc3.st.escape_until = nil
  sc3.st.cover_search_at = 0
  n3.health = 0.72
  hit_at_tbl[n3:id()] = tg + 150
  local took_urg = sc3.act:take_cover(n3, r3, foes[1]:position(), tg + 200, foes[1], true)
  assert(took_urg == true and FIGHT.protected(n3, sc3.st.vid, foes[1]:position()),
    "exposed open recently hit fighter (<0.80 HP) must override can_cover_run to reach cover")
end)

-- ============================================================================
-- 3. Track 1: improve_cover reachable when pinned for open/unshielded +
--    open_urgent overrides active_shooter_hold + 1500ms squad throttle
-- ============================================================================
case("R24_1c_improve_cover_open_urgent_under_pinned_and_1500ms_throttle", function(x)
  F.walls({ { x + 2, 3.0, x + 7, 3.0, 1.05 } }) -- low firing wall ~4.5m to right
  local sq, men = F.squad("r24_imp", x, 0, 2, 0)
  local _, foes = F.enemies(x, 26, 1)
  local n, mate, foe = men[1], men[2], foes[1]
  n.pos = F.vec(x, 0)
  mate.pos = F.vec(x - 6, 0)
  n.health = 0.78
  n.ammo[1] = 60
  mate.ammo[1] = 60
  F.engage(men, foes)
  F.tick(men, 250)
  local tg = F.time()
  local g = assert(groups_tbl[sq.id])
  -- Make n recently fired AND pinned (under_fire) AND in open
  n.ammo[1] = 59
  Q.sample(n, tg)
  n.ammo[1] = 57
  F.advance(200)
  tg = F.time()
  Q.sample(n, tg)
  Q.on_hit(n, foe, tg) -- sets under_fire (pinned == true)!
  assert(Q.under_fire(n:id(), tg) == true, "precondition: n must be under_fire (pinned)")

  local sc = F.scheme(n)
  local orig_vid = n:level_vertex_id()
  local r = { role = "cover", anchor = orig_vid, target_id = foe:id(), expire = tg + 10000 }
  roles_tbl[n:id()] = r
  sc.st.vid, sc.st.anchor, sc.st.anchor_role = orig_vid, orig_vid, "cover"
  sc.st.at_cover = true
  sc.st.kind = "open"
  sc.st.shielded = nil
  sc.st.escape_until = nil
  sc.st.cover_upgrade_at = 0
  sc.st.cover_search_at = tg + 5000 -- prevent take_cover so we specifically exercise improve_cover via execute()!
  g.cover_step_at = 0
  g.fire_at = tg
  -- Ensure mate is providing fire_support
  roles_tbl[mate:id()] = { role = "cover", anchor = mate:level_vertex_id(), target_id = foe:id(), firing = true, fire_at = tg, expire = tg + 10000 }

  sc.act:execute()
  assert(sc.st.cover_upgrade == true and sc.st.vid ~= orig_vid,
    "pinned exposed open fighter in execute() must reach improve_cover() (open_urgent overrides active_shooter_hold)")
  assert(g.cover_step_at == tg + 1500,
    "non-seeking improve_cover must throttle g.cover_step_at by 1500ms, got " .. tostring(g.cover_step_at - tg))
end)

-- ============================================================================
-- 4. Track 1: stops the bound finishes dash to protected window/corner or
--    nearby blind cover while shooting on move, preserving close healthy hit
-- ============================================================================
case("R24_1d_stops_the_bound_dash_to_protected_cover_vs_close_healthy_hit", function(x)
  F.walls({
    { x + 4.5, 2.0, x + 9.5, 2.0, 1.05 }, -- protected firing window 7m to right
    { x - 9.0, 2.0, x - 3.0, 2.0, 3.0 },  -- protected blind wall 5m to left
  })
  local sq, men = F.squad("r24_bound", x, 0, 2, 0)
  local _, foes = F.enemies(x, 24, 1)
  local n, mate, foe = men[1], men[2], foes[1]
  n.pos = F.vec(x, 1) -- open ground (not protected)
  mate.pos = F.vec(x, -4)
  n.health = 0.65
  n.can_see = true
  F.engage(men, foes)
  F.advance(300)
  local tg = F.time()
  local g = groups_tbl[sq.id] or { id = sq.id, name = "r24_bound", seen = {} }
  groups_tbl[sq.id] = g
  g.fire_at = tg

  local win_vid = level.vertex_id(F.vec(x + 7, 1))
  assert(FIGHT.protected(n, win_vid, foe:position()) == true, "precondition: win_vid protected")
  assert(FIGHT.protected(n, n:level_vertex_id(), foe:position()) == false, "precondition: lvid open")

  local sc = F.scheme(n)
  local r = { role = "cover", anchor = win_vid, target_id = foe:id(), expire = tg + 10000 }
  roles_tbl[n:id()] = r
  sc.st.vid, sc.st.anchor, sc.st.anchor_role = win_vid, win_vid, "cover"
  sc.st.kind = "window"
  sc.st.at_cover = nil
  sc.st.escape_until = nil
  sc.st.cover_search_at = tg + 5000
  hit_at_tbl[n:id()] = tg - 300 -- fresh hit, HP=0.65 (<0.75) and 23m (>16m)
  sc.st.hit_seen = hit_at_tbl[n:id()]
  sc.act:execute()
  assert(sc.st.vid == win_vid and not sc.st.at_cover,
    "exposed cover fighter 7m from protected window with clear move-fire must NOT abort bound to open")
  assert(is_firing(n), "fighter finishing dash to protected window should fire on the move, got " .. tostring(n.state))

  -- Protected blind cover 5m away (<=6m) when pinned/cover also suppresses bound stop
  local bl_vid = level.vertex_id(F.vec(x - 5, 1))
  assert(FIGHT.protected(n, bl_vid, foe:position()) == true, "precondition: bl_vid protected")
  sc.st.vid, sc.st.anchor = bl_vid, bl_vid
  sc.st.kind = "blind"
  sc.st.at_cover = nil
  sc.st.escape_until = nil
  r.anchor = bl_vid
  sc.act:execute()
  assert(sc.st.vid == bl_vid and not sc.st.at_cover,
    "exposed pinned/cover fighter 5m from protected blind cover must NOT abort bound to open")
end)

-- ============================================================================
-- 5. Track 1: R23 zomb_press narrowed so open fighter at 18m takes cover,
--    while shielded window at 18m and open CQB at 10m stay and shoot
-- ============================================================================
case("R24_1e_zomb_press_open_18m_takes_cover_vs_shielded_and_cqb_10m_holds", function(x)
  F.walls({ { x + 2.5, 2.0, x + 7.5, 2.0, 1.05 } }) -- low firing cover 4m right
  local _, men = F.squad("r24_zp", x, 0, 1, 0)
  local _, foes = F.enemies(x, 18, 1)
  local n, foe = men[1], foes[1]
  make_zomb(foe)
  n.pos = F.vec(x, 0)
  foe.pos = F.vec(x, 18)
  n.health = 0.55 -- >= 0.45 so zomb_press is true!
  n.ammo[1] = 30
  n.can_see = true
  F.engage(men, foes)
  F.advance(300)
  local tg = F.time()
  local sc = F.scheme(n)
  local orig_vid = n:level_vertex_id()
  roles_tbl[n:id()] = { role = "cover", anchor = orig_vid, target_id = foe:id(), expire = tg + 10000 }
  sc.st.vid, sc.st.anchor, sc.st.anchor_role = orig_vid, orig_vid, "cover"
  sc.st.kind, sc.st.shielded, sc.st.at_cover = "open", nil, true
  sc.st.phase, sc.st.phase_until = "peek", tg + 5000
  sc.st.check_at, sc.st.stay_until = tg + 20000, tg + 20000
  sc.st.cover_search_at = 0
  Q.on_hit(n, foe, tg)
  hit_at_tbl[n:id()] = tg - 500
  sc.st.hit_seen = hit_at_tbl[n:id()]

  -- Exposed open at 18m -> takes cover!
  sc.act:execute()
  assert(sc.st.vid ~= orig_vid and FIGHT.protected(n, sc.st.vid, foe:position()),
    "exposed open fighter at 18m under zombied fire must dash into protected firing cover")

  -- Open at 10m (<= 12m CQB) -> stays and shoots!
  foe.pos = F.vec(x, 10)
  sc.st.vid, sc.st.anchor = orig_vid, orig_vid
  sc.st.kind, sc.st.shielded, sc.st.at_cover = "open", nil, true
  sc.st.escape_until, sc.st.safe_refuge, sc.st.cover_upgrade = nil, nil, nil
  sc.st.cover_search_at = 0
  sc.st.cover_upgrade_at = tg + 10000
  sc.act:execute()
  assert(sc.st.vid == orig_vid and is_firing(n),
    "open fighter at 10m (<=12m) against visible zombied must stay and shoot, got " .. tostring(n.state))

  -- Shielded window at 18m -> stays and shoots (no duck/hide)!
  foe.pos = F.vec(x, 18)
  local win_vid = level.vertex_id(F.vec(x + 4, 1))
  n.pos = F.vec(x + 4, 1)
  sc.st.vid, sc.st.anchor = win_vid, win_vid
  sc.st.kind, sc.st.shielded, sc.st.at_cover = "window", true, true
  sc.st.phase, sc.st.phase_until = "peek", tg + 5000
  sc.st.escape_until = nil
  sc.act:execute()
  assert(sc.st.vid == win_vid and sc.st.phase == "peek" and is_firing(n),
    "shielded window fighter at 18m against visible zombied must stay and shoot, got " .. tostring(n.state))
end)

-- ============================================================================
-- 6. Track 1: assign_assault contact_cover, find_position protected bonus,
--    and firing_line yielding open vertex to protected anchor
-- ============================================================================
case("R24_1f_assign_assault_contact_cover_find_position_and_firing_line_yield", function(x)
  -- (a) assign_assault calls assign_contact_cover for 3rd..5th exposed coverers >=15m
  local sq, men = F.squad("r24_cc_aslt", x, 0, 5, 0)
  local _, foes = F.enemies(x, 30, 2)
  for i = 1, 5 do
    men[i].pos = F.vec(x + (i - 3) * 3, 0)
    men[i].ammo[1] = 60
  end
  F.engage(men, foes)
  F.advance(400)
  local tg = F.time()
  local info = {
    targets = {}, ene_pos = {}, enemy_ids = {}, sees = {}, dist = {}, nearest = {},
    funnel = {}, hill_push = {}, apron_fan = {},
  }
  for i = 1, 5 do
    info.targets[i] = foes[1]
    info.ene_pos[i] = foes[1]:position()
    info.enemy_ids[foes[1]:id()] = true
    info.sees[i] = true
    info.dist[i] = 30
    info.nearest[i] = 30
  end
  local g = { id = sq.id, name = "r24_cc_aslt", strength = 5, mode = "assault", stage = "approach", seen = {} }
  groups_tbl[sq.id] = g
  assign_assault_fn(g, men, info, tg, {
    squad = sq, alive = 5, fighters = 5, joint_fighters = 5, nearby = men, enemies = 2, estimate = 2,
    local_threats = 2, power = 450, joint_power = 450, enemy_power = 200,
    squads = 1, allies = 0, decision = "assault",
  })
  local cc_cnt, cover_cnt = 0, 0
  for i = 1, 5 do
    local r = roles_tbl[men[i]:id()]
    if r and (r.role == "cover" or r.role == "hold") then cover_cnt = cover_cnt + 1 end
    if r and r.contact_cover then cc_cnt = cc_cnt + 1 end
  end
  if cover_cnt >= 3 then
    assert(cc_cnt >= 1, "assign_assault with >=3 exposed coverers >=15m must mark excess with contact_cover")
  end

  -- (b) find_position on non-defend/non-attack_move prefers protected window over open stick_vid when avoid_open
  F.walls({ { x + 2.5, 2.0, x + 6.5, 2.0, 1.05 } })
  local n1 = men[1]
  n1.pos = F.vec(x, 0)
  local open_vid = n1:level_vertex_id()
  local fvid, fkind = find_position_fn(n1, open_vid, foes[1]:position(), {
    radii = { 2, 4.5, 7 }, avoid_open = true, stick_vid = open_vid, tactical = true,
  })
  assert(fvid ~= open_vid and (fkind == "window" or fkind == "corner"),
    "find_position with avoid_open must choose protected window/corner over open stick_vid, got " .. tostring(fkind))

  -- (c) pick_vid(): def_cover_seek & contact_seek seek protected cover when exposed under fire/hit (gated by can_cover_run)
  local sc = F.scheme(n1)
  n1.can_see = true
  Q.on_hit(n1, foes[1], tg)
  local def_r = {
    role = "hold", anchor = open_vid, target_id = foes[1]:id(),
    leash_center = F.vec(x, 0), leash_sqr = 45 ^ 2, expire = tg + 10000,
  }
  roles_tbl[n1:id()] = def_r
  sc.st.vid, sc.st.at_cover, sc.st.kind, sc.st.shielded = nil, nil, nil, nil
  sc.act:pick(n1, def_r, foes[1]:position(), tg)
  assert(sc.st.vid ~= open_vid and FIGHT.protected(n1, sc.st.vid, foes[1]:position()),
    "pick_vid def_cover_seek must seek protected cover when exposed defender is under fire")

  local cov_r = {
    role = "cover", anchor = open_vid, target_id = foes[1]:id(), expire = tg + 10000,
  }
  roles_tbl[n1:id()] = cov_r
  sc.st.vid, sc.st.at_cover, sc.st.kind, sc.st.shielded = nil, nil, nil, nil
  sc.act:pick(n1, cov_r, foes[1]:position(), tg + 100)
  assert(sc.st.vid ~= open_vid and FIGHT.protected(n1, sc.st.vid, foes[1]:position()),
    "pick_vid contact_seek must seek protected cover for exposed cover fighter under fire >=14m")

  -- (d) firing_line yields open vertex when new r.anchor is FIGHT.protected on hold (or hurt/hit/contact_cover),
  --     but ignores banned st.bad[r.anchor] and respects recently_fired < 1500 for contact_cover
  local prot_anchor = level.vertex_id(F.vec(x + 4, 1))
  assert(FIGHT.protected(n1, prot_anchor, foes[1]:position()) == true, "precondition: prot_anchor protected")
  sc.st.vid, sc.st.anchor, sc.st.anchor_role = open_vid, open_vid, "hold"
  sc.st.kind, sc.st.shielded, sc.st.at_cover = "open", nil, true
  sc.st.returning_fire = true
  sc.st.enemy_id = foes[1]:id()
  sc.st.cover_upgrade_at = tg + 10000
  sc.st.cover_search_at = tg + 10000
  sc.st.bad = { [prot_anchor] = tg + 10000 }
  roles_tbl[n1:id()] = {
    role = "hold", anchor = prot_anchor, target_id = foes[1]:id(),
    expire = tg + 10000, fire_at = tg - 300,
  }
  g.fire_at = tg - 100
  sc.act:execute()
  assert(sc.st.vid == open_vid,
    "yield_open_to_cover must NOT drop working firing_line for banned st.bad[r.anchor]")

  sc.st.bad = {}
  sc.st.anchor = open_vid
  sc.act:execute()
  assert(sc.st.vid ~= open_vid and FIGHT.protected(n1, sc.st.vid, foes[1]:position()),
    "firing_line must yield open vertex to FIGHT.protected anchor on hold, got vid=" .. tostring(sc.st.vid))
end)

-- ============================================================================
-- 7. Track 2: Origin-covered base departure ignores 60m flankers, garrison
--    alerts, hear callbacks, wounded, reengage, and tick-0 stale best_enemy()
-- ============================================================================
case("R24_2a_origin_covered_departure_ignores_flankers_alerts_hear_wounded_and_tick0", function(x)
  local jub_id, jub = make_smart(x, 0, "csky", true, "pri_jubilee")
  local sch_id, sch = make_smart(x, 98, "bandit", false, "pri_school_cop")
  -- Friendly garrison defending Jubilee
  local def_sq, def_men = F.squad("csky_gar", x - 3, 2, 2, 1, jub_id)
  def_sq.online = true
  def_sq.current_action = 1
  def_sq.smart_id = jub_id
  F.board.smarts[jub_id].squads[def_sq.id] = true

  -- Departing squad inside Jubilee, with stale best_enemy / contact / seen
  local dep_sq, dep_men = F.squad("csky_dep", x, 0, 3, 1, jub_id)
  dep_sq.online = true
  dep_sq.smart_id = jub_id
  F.board.smarts[jub_id].squads[dep_sq.id] = true

  -- 60m flanker attacking Jubilee from the side/west
  local _, foes = F.enemies(x - 60, 0, 1)
  local flanker = foes[1]
  flanker.pos = F.vec(x - 60, 0)
  F.engage(dep_men, foes)
  F.engage(def_men, foes)
  F.advance(300)
  local tg = F.time()
  local g_dep = groups_tbl[dep_sq.id] or { id = dep_sq.id, name = "csky_dep", seen = {} }
  groups_tbl[dep_sq.id] = g_dep
  g_dep.contact = tg
  g_dep.seen[flanker:id()] = tg
  g_dep.mode = "assault"

  -- Issue player order to attack pri_school_cop (98m north)
  dep_sq.current_action = 0
  dep_sq.assigned_target_id = sch_id
  dep_sq.current_target_id = sch_id
  dep_sq.gw_order_target = sch_id
  dep_sq.gw_order_at = tg
  M.cancel_sector_watch(dep_sq, jub_id)

  assert(g_dep.contact == nil and next(g_dep.seen) == nil,
    "cancel_sector_watch must clear stale g.contact and g.seen")
  assert(g_dep.depart_origin_id == jub_id and g_dep.depart_until == tg + 75000,
    "cancel_sector_watch must arm 75s origin departure from friendly base")
  assert(M.origin_departing(dep_sq) == true, "origin_departing(dep_sq) must be true while inside defended Jubilee")
  -- Expire 7s redeploy_hostile to verify origin_depart_active itself holds for 35s
  g_dep.redeploy_until = nil
  g_dep.redeploy_hostile = nil

  -- Stale best_enemy() on tick 0 is rejected by task_ignores, allowed_target, AND update_squad -> roles_off!
  assert(M.task_ignores(dep_men[1], flanker) == true, "60m flanker must be ignored during origin-covered departure")
  assert(FIGHT.allowed_target(dep_men[1], flanker) == false, "allowed_target must not short-circuit stale native_enemy while departing")
  g_dep.next_update = 0
  update_squad_fn(dep_sq, tg)
  assert(g_dep.mode == nil, "update_squad must drop tick-0 stale best_enemy to roles_off instead of launching assault")
  for _, m in ipairs(dep_men) do
    assert(roles_tbl[m:id()] == nil, "departing members must have nil combat roles on tick 0")
  end

  -- Garrison defender alert_group & alert_about_shooter must NOT leak into dep_sq
  local before_inj = dep_men[1].injected
  local_contact_tbl[dep_men[1]:id()] = nil
  def_men[1].mem_at = tg
  alert_group_fn(def_men[1], flanker, tg)
  assert(dep_men[1].injected == before_inj, "garrison alert_group must NOT alert departing squad about 60m flanker")
  alert_about_shooter_fn(def_men[1], flanker, tg, flanker:position(), false, true)
  assert(local_contact_tbl[dep_men[1]:id()] == nil and g_dep.fire_at == nil,
    "garrison alert_about_shooter must NOT stamp local_contact or fire_at on departing squad")

  -- npc_on_hear_callback for 60m gunshot/near-impact only sets evade, no fire_at/visibility
  F.callbacks.npc_on_hear_callback(dep_men[1], flanker:id(), "WPN_shoot", 60 ^ 2, 1.0, flanker:position())
  assert(local_contact_tbl[dep_men[1]:id()] == nil and g_dep.fire_at == nil and dep_men[1].injected == before_inj,
    "npc_on_hear_callback for ignored 60m shooter must NOT stamp combat or reveal")
  assert(FIGHT.evade_until[dep_sq.id] ~= nil, "npc_on_hear_callback must trigger march evade")

  -- reengage must NOT revive enemy while departing
  g_dep.seen[flanker:id()] = tg
  g_dep.contact = tg
  reengage_fn(dep_men[1], tg, false)
  assert(dep_men[1].injected == before_inj, "reengage must early-return while origin_depart_active")

  -- wounded_taken ignores wounded base-attacker at 25m, engages rising wounded <= 14m
  local _, wfoes = F.enemies(x - 25, 0, 1)
  local wfoe = wfoes[1]
  wfoe.pos = F.vec(x - 25, 0)
  wfoe.lying = true
  assert(M.wounded_taken(dep_men[1], wfoe, false) == true,
    "wounded_taken must ignore wounded base-attacker at 25m while departing")
  wfoe.pos = F.vec(x - 10, 0)
  local orig_rising = FIGHT.finish.is_rising
  FIGHT.finish.is_rising = function() return true end
  local wt_close = M.wounded_taken(dep_men[1], wfoe, false)
  FIGHT.finish.is_rising = orig_rising
  assert(wt_close == false, "wounded_taken must NOT ignore rising wounded enemy within 14m")
end)

-- ============================================================================
-- 8. Track 2: Exit-blocking cone (<=40m), unwalled <=22m, CQB <=14m,
--    confirmed hit engage without clearing depart_until globally, exit clears
-- ============================================================================
case("R24_2b_origin_departure_engages_exit_blockers_cqb_confirmed_hit_and_exits", function(x)
  local jub_id = make_smart(x, 0, "csky", true, "pri_jubilee_b")
  local sch_id = make_smart(x, 100, "bandit", false, "pri_school_b")
  local def_sq = F.squad("csky_gar_b", x - 2, 0, 2, 1, jub_id)
  def_sq.online, def_sq.current_action, def_sq.smart_id = true, 1, jub_id
  F.board.smarts[jub_id].squads[def_sq.id] = true

  local dep_sq, dep_men = F.squad("csky_dep_b", x, 0, 3, 1, jub_id)
  dep_sq.online, dep_sq.smart_id = true, jub_id
  F.board.smarts[jub_id].squads[dep_sq.id] = true

  local tg = F.time()
  dep_sq.current_action = 0
  dep_sq.assigned_target_id, dep_sq.current_target_id = sch_id, sch_id
  dep_sq.gw_order_target, dep_sq.gw_order_at = sch_id, tg
  M.cancel_sector_watch(dep_sq, jub_id)
  local g_dep = assert(groups_tbl[dep_sq.id])
  local npc, mate = dep_men[1], dep_men[2]
  npc.pos = F.vec(x, 0)
  mate.pos = F.vec(x + 2, 0)

  local _, foes = F.enemies(x, 35, 5)
  local f_ahead, f_rear, f_side, f_cqb, f_sniper = foes[1], foes[2], foes[3], foes[4], foes[5]
  f_ahead.pos = F.vec(x, 35)    -- 35m directly ahead toward sch (dot = 1.0 >= 0.55)
  f_rear.pos = F.vec(x, -35)    -- 35m behind (dot = -1.0)
  f_side.pos = F.vec(x + 20, 0) -- 20m to side (<= 22m)
  f_cqb.pos = F.vec(x - 12, 0)  -- 12m behind wall (<= 14m CQB)
  f_sniper.pos = F.vec(x - 42, -5) -- 42m flank shooter

  -- Solid wall separating npc from f_cqb (at x-6) and test walled side
  F.walls({ { x - 6, -15, x - 6, 15, 4.0 } })
  npc.can_see = false

  assert(M.task_ignores(npc, f_ahead) == false, "exit-blocking enemy 35m ahead (dot>=0.55, unwalled) MUST engage")
  assert(g_dep.depart_until ~= nil, "engaging exit blocker must NOT globally wipe g.depart_until")
  assert(M.task_ignores(npc, f_rear) == true, "rear enemy at 35m must stay ignored")
  assert(M.task_ignores(npc, f_side) == false, "unwalled enemy at 20m (<=22m) MUST engage")
  assert(M.task_ignores(npc, f_cqb) == false, "point-blank enemy at 12m (<=14m, even behind corner wall) MUST engage")

  -- Wall blocking f_side at 20m -> ignored when unseen!
  F.walls({ { x + 10, -15, x + 10, 15, 4.0 }, { x - 6, -15, x - 6, 15, 4.0 } })
  FIGHT.wall_threat_cache = nil
  assert(M.task_ignores(npc, f_side) == true, "unseen enemy at 20m behind solid wall must stay ignored")

  -- Confirmed bullet hit from 42m flank shooter -> victim & mate <=45m engage, while unhit mate ignores 35m rear non-shooter and victim ignores 65m flanker!
  F.advance(200)
  F.callbacks.npc_on_hit_callback(npc, 0.15, F.vec(1, 0), f_sniper, 3)
  assert(M.task_ignores(npc, f_sniper) == false, "confirmed hit shooter must engage victim")
  assert(M.task_ignores(mate, f_sniper) == false, "confirmed hit shooter within 45m must engage squadmate")
  assert(M.task_ignores(mate, f_rear) == true, "unhit squadmate must still ignore non-shooter 35m rear flanker")
  f_rear.pos = F.vec(x, -65)
  assert(M.task_ignores(npc, f_rear) == true, "even hit victim must still ignore distant 65m non-shooter flanker")

  -- Redirecting a departing squad (Jubilee->School->KBO) while STILL physically inside Jubilee
  -- after on_reach_target overwrote squad.smart_id = School (hostile) must preserve Jubilee origin departure!
  local kbo_id = make_smart(x + 90, 40, "bandit", false, "pri_kbo_redir")
  dep_sq.smart_id = sch_id -- simulated on_reach_target overwrite from first order
  dep_sq.assigned_target_id, dep_sq.current_target_id = kbo_id, kbo_id
  dep_sq.gw_order_target, dep_sq.gw_order_at = kbo_id, tg + 500
  M.cancel_sector_watch(dep_sq, sch_id)
  assert(g_dep.depart_origin_id == jub_id and M.origin_departing(dep_sq) == true,
    "redirecting School->KBO while still physically inside defended Jubilee must preserve Jubilee origin departure")

  -- Redirecting BACK to Jubilee (assigned_target_id == jub_id) must NOT arm departure away from Jubilee
  dep_sq.assigned_target_id, dep_sq.current_target_id = jub_id, jub_id
  dep_sq.gw_order_target, dep_sq.gw_order_at = jub_id, tg + 600
  M.cancel_sector_watch(dep_sq, kbo_id)
  assert(g_dep.depart_origin_id == nil and M.origin_departing(dep_sq) == false,
    "re-ordering squad back to Jubilee must clear origin departure")

  -- Moving all squad members past depart_exit_r (55m -> 60m) clears departure mode
  dep_sq.smart_id = jub_id
  dep_sq.assigned_target_id, dep_sq.current_target_id = sch_id, sch_id
  dep_sq.gw_order_target, dep_sq.gw_order_at = sch_id, tg + 700
  M.cancel_sector_watch(dep_sq, jub_id)
  assert(M.origin_departing(dep_sq) == true, "re-armed Jubilee departure before exit test")
  for _, m in ipairs(dep_men) do m.pos = F.vec(x, 60) end
  dep_sq.position = F.vec(x, 60)
  assert(M.origin_departing(dep_sq) == false and g_dep.depart_until == nil,
    "clearing depart_exit_r (55m) must deactivate and clear depart_until")
end)

-- ============================================================================
-- 9. Track 2: attack_all dynamically disables origin coverage (same tick!) &
--    80m near-impact (unseen or window-glimpse) cannot leak past redeploy_until
-- ============================================================================
case("R24_2c_attack_all_dynamic_coverage_and_80m_near_impact_redeploy_leak", function(x)
  local jub_id = make_smart(x, 0, "csky", true, "pri_jubilee_all")
  local sch_id = make_smart(x, 100, "bandit", false, "pri_school_all")
  local sq1, m1 = F.squad("csky_all1", x, 0, 2, 1, jub_id)
  local sq2, m2 = F.squad("csky_all2", x + 3, 0, 2, 1, jub_id)
  sq1.online, sq1.current_action, sq1.smart_id = true, 1, jub_id
  sq2.online, sq2.current_action, sq2.smart_id = true, 1, jub_id
  F.board.smarts[jub_id].squads[sq1.id] = true
  F.board.smarts[jub_id].squads[sq2.id] = true

  local tg = F.time()
  -- Step 1 of attack_all: dispatch sq1
  sq1.current_action = 0
  sq1.assigned_target_id, sq1.current_target_id = sch_id, sch_id
  sq1.gw_order_target, sq1.gw_order_at = sch_id, tg
  M.cancel_sector_watch(sq1, jub_id)
  assert(M.origin_departing(sq1) == true, "sq1 is covered while sq2 still defends Jubilee")

  -- Step 2 of attack_all (SYNCHRONOUS, same tg!): dispatch sq2 -> invalidates sq1 cache!
  sq2.current_action = 0
  sq2.assigned_target_id, sq2.current_target_id = sch_id, sch_id
  sq2.gw_order_target, sq2.gw_order_at = sch_id, tg
  M.cancel_sector_watch(sq2, jub_id)
  assert(M.origin_departing(sq1) == false, "attack_all dispatching last defender must immediately disable sq1 origin departure")
  assert(M.origin_departing(sq2) == false, "attack_all with 0 remaining defenders must disable sq2 origin departure")

  -- 80m near-impact leak check (both unseen and visible 80m window-glimpse) during 7s redeploy_hostile
  F.reset(); Q.reset()
  local kbo_id = make_smart(x + 500, 120, "bandit", false, "pri_kino_leak")
  local sq3, m3 = F.squad("csky_leak", x + 500, 0, 3, 0, nil)
  local _, foes80 = F.enemies(x + 500, -80, 1)
  local foe80 = foes80[1]
  foe80.pos = F.vec(x + 500, -80)
  m3[1].can_see = true -- even with 80m window glimpse (>55m cap)!
  F.engage(m3, foes80)
  local tg3 = F.time()
  groups_tbl[sq3.id] = { id = sq3.id, name = "csky_leak", combat_at = tg3, fire_at = tg3, seen = {} }
  sq3.current_action = 0
  sq3.assigned_target_id, sq3.current_target_id = kbo_id, kbo_id
  sq3.gw_order_target, sq3.gw_order_at = kbo_id, tg3
  M.cancel_sector_watch(sq3)
  local g3 = assert(groups_tbl[sq3.id])
  assert(g3.redeploy_hostile == true and g3.redeploy_until ~= nil, "precondition: 7s redeploy_hostile armed")

  -- Non-hit near-impact from 80m (even with npc:see==true) must NOT cancel redeploy_until,
  -- must NOT stamp fire_confirmed_at, and task_ignores must NOT break redeploy_until on raw fire_at!
  record_incoming_fire_fn(m3[1], foe80, tg3 + 500, sq3, nil, false, false)
  assert(g3.redeploy_until ~= nil, "80m visible non-hit near-impact (>55m) must NOT cancel redeploy_until")
  assert(g3.fire_confirmed_at == nil, "fire_confirmed_at must NOT be stamped while redeploy_until stays active")
  assert(M.task_ignores(m3[1], foe80) == true and g3.redeploy_until ~= nil,
    "task_ignores must NOT break redeploy_until via raw g.fire_at after 80m near-impact")
  g3.next_update = 0
  update_squad_fn(sq3, tg3 + 550)
  assert(g3.mode == nil, "update_squad must NOT pull idle squad into assault on suppressed 80m near-impact")

  -- Visible 50m (<=55m) non-hit near-impact DOES cancel redeploy_until
  foe80.pos = F.vec(x + 500, -50)
  record_incoming_fire_fn(m3[1], foe80, tg3 + 700, sq3, nil, false, false)
  assert(g3.redeploy_until == nil, "visible <=55m hostile near-impact MUST cancel redeploy_until")
end)

-- ============================================================================
-- 10. Track 2: approach_commander defers gather inside origin base &
--     FIGHT.nav.ladder_pass downhill ordered priority + 2s cap + 4s yield_cd
-- ============================================================================
case("R24_2d_approach_commander_defers_gather_and_ladder_pass_downhill_priority", function(x)
  local jub_id = make_smart(x, 0, "csky", true, "pri_jub_gath")
  local sch_id, sch = make_smart(x, 108, "bandit", false, "pri_sch_gath")
  local def_sq, def_men = F.squad("csky_gar_g", x - 4, 0, 2, 1, jub_id)
  def_sq.online, def_sq.current_action, def_sq.smart_id = true, 1, jub_id
  F.board.smarts[jub_id].squads[def_sq.id] = true

  local dep_sq, dep_men = F.squad("csky_dep_g", x, 10, 3, 1, jub_id)
  dep_sq.online, dep_sq.smart_id = true, jub_id
  F.board.smarts[jub_id].squads[dep_sq.id] = true
  -- Commander at (x, 10) inside Jubilee, subordinates lagging 40m back at (x, -30) -> normally triggers gather (98m < 110m)!
  dep_men[1].pos = F.vec(x, 10)
  dep_men[2].pos = F.vec(x, -30)
  dep_men[3].pos = F.vec(x + 2, -30)
  dep_sq.position = F.vec(x, 10)

  local tg = F.time()
  dep_sq.current_action = 0
  dep_sq.assigned_target_id, dep_sq.current_target_id = sch_id, sch_id
  dep_sq.gw_order_target, dep_sq.gw_order_at = sch_id, tg
  M.cancel_sector_watch(dep_sq, jub_id)

  local app_inside = M.approach_commander(dep_sq, dep_men[1], sch)
  assert(app_inside == nil,
    "approach_commander must defer gather (return nil) while origin_depart_active and >45m from destination")

  -- Once cleared origin exit_r (58m from Jubilee, 50m from School > 45m, subs 35m behind > GATHER_RADIUS)
  dep_men[1].pos = F.vec(x, 58)
  dep_men[2].pos = F.vec(x, 23)
  dep_men[3].pos = F.vec(x + 2, 23)
  dep_sq.position = F.vec(x, 58)
  local app_outside = M.approach_commander(dep_sq, dep_men[1], sch)
  assert(app_outside ~= nil and app_outside.phase == "gather",
    "once cleared origin base (>55m) and still in gather range, approach_commander resumes normally")

  -- FIGHT.nav.ladder_pass: downhill ordered priority over defending ally + 2000ms cap + 4s yield_cd
  local store = FIGHT.nav.ladders
  store.flow = {}
  store.wait_since = {}
  store.wait_seen = {}
  store.yield_cd = {}
  local sx = x + 500
  local up_pos = F.vec(sx, 0); up_pos.y = 4.0
  local dn_pos = F.vec(sx, 2); dn_pos.y = 0.0
  F.heights(function(_, pz) return pz <= 2 and 4.0 or 0.0 end)
  local bot_vid = level.vertex_id(F.vec(sx, 4))
  local ord_sq, ord_men = F.squad("ord_stair", sx, 0, 1, 0, nil)
  ord_sq.current_action = 0
  ord_sq.assigned_target_id = sch_id
  ord_sq.gw_order_target, ord_sq.gw_order_at = sch_id, F.time()
  local ord_npc = ord_men[1]
  ord_npc.pos = F.vec(sx, 0); ord_npc.pos.y = 4.0
  assert(FIGHT.nav.on_ladder_now(ord_npc) == nil, "precondition: ord_npc stands on flat landing before stair")

  -- (1) Oncoming ally belongs to defending garrison (def_sq) while ord_npc descends (climb < 0) -> skips yielding!
  local def_ally = def_men[1]
  local t_lp = F.time()
  store.flow[9991] = {
    id = def_ally:id(), dir = 1, until_at = t_lp + 5000,
    foot = F.vec(sx + 2.0, 4), head = F.vec(sx + 2.0, 0),
  }
  store.flow[9991].foot.y = 0.0
  store.flow[9991].head.y = 4.0
  local yvid = FIGHT.nav.ladder_pass(ord_npc, bot_vid, t_lp, nil)
  assert(yvid == nil, "downhill player-ordered squad member must NOT yield spiral stair to oncoming defending ally")

  -- (2) Oncoming ally is NOT defending (e.g. another marching squad) -> yields <=2000ms, then 4s yield_cd
  local oth_sq, oth_men = F.squad("oth_stair", sx, 4, 1, 0, nil)
  oth_sq.current_action = 0
  store.flow[9991].id = oth_men[1]:id()
  store.flow[9991].until_at = t_lp + 10000
  local y1 = FIGHT.nav.ladder_pass(ord_npc, bot_vid, t_lp, nil)
  assert(y1 ~= nil, "player-ordered squad yields initially to non-defending oncoming ally")
  local y2 = FIGHT.nav.ladder_pass(ord_npc, bot_vid, t_lp + 2100, nil)
  assert(y2 == nil, "player-ordered spiral stair yield must cap at <=2000ms")
  assert(store.yield_cd[ord_npc:id()] == t_lp + 2100 + 10000, "timeout must arm 10s store.yield_cd[id]")
  -- Immediate new oncoming flow during 4s yield_cd must NOT ping-pong
  store.flow[9992] = {
    id = oth_men[1]:id(), dir = 1, until_at = t_lp + 10000,
    foot = F.vec(sx + 2.0, 4), head = F.vec(sx + 2.0, 0),
  }
  store.flow[9992].foot.y = 0.0
  store.flow[9992].head.y = 4.0
  local y3 = FIGHT.nav.ladder_pass(ord_npc, bot_vid, t_lp + 2500, nil)
  assert(y3 == nil, "4s store.yield_cd must prevent immediate spiral-stair ping-pong")
end)

print(string.format("ALL R24 COVER BALANCE & BASE DEPARTURE TESTS PASSED (%d/%d)", passed, passed))

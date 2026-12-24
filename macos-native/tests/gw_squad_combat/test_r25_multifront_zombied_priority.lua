-- Round 25 regression tests: Multi-Front Combat Strategy & Close Zombied Priority
--
--   1. R25_1_unseen_rear_zombied_beats_50m_window_in_assign_and_target
--   2. R25_2_50m_window_burst_never_flips_fighter_off_close_zombied
--   3. R25_3_two_front_anti_flip_hysteresis_stability
--   4. R25_4_mixed_squad_role_split_and_small_squad_focus
--   5. R25_5_crossfire_aware_zombied_pullback
--   6. R25_6_find_shelter_dual_front_cover_and_anti_zomb_run
--   7. R25_7_indoor_and_77_1_regression_guards
--
-- Usage:
--   SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/test_r25_multifront_zombied_priority.lua < /dev/null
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

local function make_zomb(foe)
  foe.faction = "zombied"
  foe.character_community = function() return "zombied" end
end

local function make_human(foe)
  foe.faction = "bandit"
  foe.character_community = function() return "bandit" end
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
  passed = passed + 1
  print("PASS " .. name)
end

-- ============================================================================
-- 1. Unseen 6m rear zombied beats 50m visible window shooter in assign() & target()
-- ============================================================================
case("R25_1_unseen_rear_zombied_beats_50m_window_in_assign_and_target", function(x)
  local _, men = F.squad("r25_rear", x, 0, 1, 0)
  local _, foes = F.enemies(x, 0, 2)
  local npc = men[1]
  local zomb, win = foes[1], foes[2]
  make_zomb(zomb)
  make_human(win)
  npc.pos = F.vec(x, 0)
  zomb.pos = F.vec(x + 6, 0)   -- 6m behind fighter
  win.pos = F.vec(x - 50, 0)   -- 50m ahead in window

  local tg = F.time()
  -- Observe zombied 0.5s ago, then lose direct sight (turned away facing window)
  npc.see = function() return true end
  local dec0 = Q.begin_decision(tg)
  Q.track(npc, tg, true)
  Q.observe(npc, zomb, tg, dec0)
  Q.observe(npc, win, tg, dec0)

  F.advance(500)
  tg = F.time()
  npc.see = function(_, e) return e == win end
  npc.enemy = win
  local dec1 = Q.begin_decision(tg)
  Q.observe(npc, win, tg, dec1)
  -- Window shooter fires a non-hit burst at us
  Q.note_shooter(npc, win, tg, false, false)

  local eset = {[zomb:id()] = true, [win:id()] = true}
  local picks = Q.assign(men, eset, tg, dec1)
  assert(picks[1] and picks[1]:id() == zomb:id(),
    "R25_1a: Q.assign must prioritize unseen 6m rear zombied over 50m visible window shooter, got " .. tostring(picks[1] and picks[1]:id()))

  -- Q.target must NOT override assigned rear zombied with 50m visible window shooter (77.1 guard)
  local tgt = Q.target(npc, {target_id = zomb:id()})
  assert(tgt and tgt:id() == zomb:id(),
    "R25_1b: Q.target must hold unseen 6m rear zombied instead of switching to 50m window, got " .. tostring(tgt and tgt:id()))

  -- Also when zombied actually shoots us from 6m behind while fighter is aiming at 50m window,
  -- Q.target must spin around to the 6m zombied even when seen_shooter == false and focus_ready == true.
  Q.reset()
  F.advance(200)
  tg = F.time()
  Q.track(npc, tg, true)
  npc.see = function() return true end
  local dec2 = Q.begin_decision(tg)
  Q.observe(npc, zomb, tg, dec2)
  Q.observe(npc, win, tg, dec2)
  F.advance(300)
  tg = F.time()
  npc.see = function(_, e) return e == win end
  Q.note_shooter(npc, zomb, tg, false, false)
  local tgt2 = Q.target(npc, {target_id = win:id()})
  assert(tgt2 and tgt2:id() == zomb:id(),
    "R25_1c: Q.target must spin off 50m window toward unseen 6m rear zombied shooter, got " .. tostring(tgt2 and tgt2:id()))

  -- Solid wall between fighter and rear 8m zombied outdoors -> do NOT promote unseen through wall
  F.walls({ { x + 3, -4, x + 3, 4, 3.2 } })
  Q.reset()
  F.advance(200)
  tg = F.time()
  zomb.pos = F.vec(x + 8, 0)
  npc.see = function(_, e) return e == win end
  local dec3 = Q.begin_decision(tg)
  npc.mem_at = tg - 400
  npc.mem_pos = vector():set(zomb.pos)
  npc.enemy = zomb
  Q.observe(npc, zomb, tg, dec3)
  Q.observe(npc, win, tg, dec3)
  local picks_wall = Q.assign(men, eset, tg, dec3)
  assert(picks_wall[1] and picks_wall[1]:id() == win:id(),
    "R25_1d: unseen 8m zombied behind solid wall must not beat live 50m visible window shooter")
end)

-- ============================================================================
-- 2. 50m window burst never flips fighter off close 12m zombied
-- ============================================================================
case("R25_2_50m_window_burst_never_flips_fighter_off_close_zombied", function(x)
  local _, men = F.squad("r25_lock", x, 0, 1, 0)
  local _, foes = F.enemies(x, 0, 2)
  local npc = men[1]
  local zomb, win = foes[1], foes[2]
  make_zomb(zomb)
  make_human(win)
  npc.pos = F.vec(x, 0)
  zomb.pos = F.vec(x + 12, 0)
  win.pos = F.vec(x - 50, 0)

  local tg = F.time()
  Q.track(npc, tg, true)
  npc.see = function() return true end
  local dec0 = Q.begin_decision(tg)
  Q.observe(npc, zomb, tg, dec0)
  Q.observe(npc, win, tg, dec0)
  Q.note_shooter(npc, zomb, tg, false, false)
  local eset = {[zomb:id()] = true, [win:id()] = true}
  local p0 = Q.assign(men, eset, tg, dec0)
  assert(p0[1] and p0[1]:id() == zomb:id(), "R25_2 setup: must pick 12m zombied")
  -- Record live sight for focus flicker guard
  Q.target(npc, {target_id = zomb:id()})

  -- Sight flickers off zombied for 0.8s while 50m window shooter fires near-miss burst
  F.advance(800)
  tg = F.time()
  npc.see = function(_, e) return e == win end
  local dec1 = Q.begin_decision(tg)
  Q.observe(npc, win, tg, dec1)
  Q.note_shooter(npc, win, tg, false, false)
  assert(Q.shooter(npc, tg) and Q.shooter(npc, tg):id() == zomb:id(),
    "R25_2a: distant non-hit 50m window burst must not overwrite active 12m zombied shooter")

  local tgt = Q.target(npc, {target_id = zomb:id()})
  assert(tgt and tgt:id() == zomb:id(),
    "R25_2b: Q.target must hold 12m zombied across 0.8s sight flicker against 50m shooter")

  local p1 = Q.assign(men, eset, tg, dec1)
  assert(p1[1] and p1[1]:id() == zomb:id(),
    "R25_2c: Q.assign must stay locked on 12m zombied without flipping to 50m window")
end)

-- ============================================================================
-- 3. Two-front anti-flip hysteresis stability (0 Z<->H flips during hold window)
-- ============================================================================
case("R25_3_two_front_anti_flip_hysteresis_stability", function(x)
  local _, men = F.squad("r25_hyst", x, 0, 2, 0)
  local _, foes = F.enemies(x, 0, 2)
  local zomb, hum = foes[1], foes[2]
  make_zomb(zomb)
  make_human(hum)
  men[1].pos = F.vec(x, 0)
  men[2].pos = F.vec(x, 3)
  zomb.pos = F.vec(x + 15, 1.5)
  hum.pos = F.vec(x - 45, 1.5)

  local eset = {[zomb:id()] = true, [hum:id()] = true}
  local last_pick, flips = {}, 0
  for step = 1, 10 do
    F.advance(450)
    local tg = F.time()
    local dec = Q.begin_decision(tg)
    for _, n in ipairs(men) do
      Q.track(n, tg, true)
      -- Alternate brief sight flickers on zombied and non-hit window bursts
      local see_z = (step % 2 == 1)
      n.see = function(_, e) return e == hum or (see_z and e == zomb) end
      if see_z then Q.observe(n, zomb, tg, dec) end
      Q.observe(n, hum, tg, dec)
      if step % 2 == 0 then
        Q.note_shooter(n, hum, tg, false, false)
      end
    end
    local picks = Q.assign(men, eset, tg, dec)
    for i = 1, 2 do
      local pid = picks[i] and picks[i]:id() or 0
      assert(pid == zomb:id(), "R25_3a: fighter " .. i .. " step " .. step .. " must stay on 15m zombied, got " .. pid)
      if last_pick[i] and last_pick[i] ~= pid then flips = flips + 1 end
      last_pick[i] = pid
    end
  end
  assert(flips == 0, "R25_3b: expected 0 Z<->H flips during hold window, got " .. flips)

  -- Once zombied dies, fighters immediately transition cleanly to the humans
  zomb.dead = true
  F.advance(100)
  local tg_end = F.time()
  local dec_end = Q.begin_decision(tg_end)
  for _, n in ipairs(men) do
    n.see = function(_, e) return e == hum end
    Q.observe(n, hum, tg_end, dec_end)
  end
  local picks_end = Q.assign(men, eset, tg_end, dec_end)
  for i = 1, 2 do
    assert(picks_end[i] and picks_end[i]:id() == hum:id(),
      "R25_3c: fighter " .. i .. " must immediately transition to humans after zombied dies")
  end
end)

-- ============================================================================
-- 4. Mixed-battle squad role split (4 fighters) & small-squad focus (2 fighters)
-- ============================================================================
case("R25_4_mixed_squad_role_split_and_small_squad_focus", function(x)
  -- (a) 4 fighters: 2 near right-flank zombied (20-22m), 2 further back near left-flank humans (35-45m)
  local _, men = F.squad("r25_split", x, 0, 4, 0)
  local _, foes = F.enemies(x, 0, 4)
  local z1, z2, h1, h2 = foes[1], foes[2], foes[3], foes[4]
  make_zomb(z1); make_zomb(z2)
  make_human(h1); make_human(h2)
  men[1].pos = F.vec(x + 10, 0)
  men[2].pos = F.vec(x + 8, 3)
  men[3].pos = F.vec(x - 10, 0)
  men[4].pos = F.vec(x - 12, 3)
  z1.pos = F.vec(x + 30, 0)   -- 20m from m1, 40m from m3
  z2.pos = F.vec(x + 30, 3)   -- 22m from m2, 42m from m4
  h1.pos = F.vec(x - 45, 0)   -- 35m from m3
  h2.pos = F.vec(x - 47, 3)   -- 35m from m4

  local tg = F.time()
  local dec = Q.begin_decision(tg)
  for _, n in ipairs(men) do
    Q.track(n, tg, true)
    n.see = function() return true end
    for _, e in ipairs(foes) do Q.observe(n, e, tg, dec) end
  end
  local eset = {[z1:id()] = true, [z2:id()] = true, [h1:id()] = true, [h2:id()] = true}
  local picks = Q.assign(men, eset, tg, dec)
  local n_z, n_h = 0, 0
  for i = 1, 4 do
    local e = picks[i]
    assert(e ~= nil)
    if e:id() == z1:id() or e:id() == z2:id() then n_z = n_z + 1 else n_h = n_h + 1 end
  end
  assert(n_z >= 2 and n_h >= 1,
    string.format("R25_4a: 4-man squad in mixed battle must split cleanly (got z=%d h=%d)", n_z, n_h))

  -- (b) 2 fighters with zombied at 12m + human at 50m -> BOTH commit to killing the 12m zombied first
  F.reset(); Q.reset()
  local _, sm = F.squad("r25_duo", x + 500, 0, 2, 0)
  local _, sfoes = F.enemies(x + 500, 0, 2)
  local sz, sh = sfoes[1], sfoes[2]
  make_zomb(sz); make_human(sh)
  sm[1].pos = F.vec(x + 500, 0)
  sm[2].pos = F.vec(x + 500, 2)
  sz.pos = F.vec(x + 512, 1)
  sh.pos = F.vec(x + 450, 1)
  tg = F.time()
  dec = Q.begin_decision(tg)
  for _, n in ipairs(sm) do
    Q.track(n, tg, true)
    n.see = function() return true end
    Q.observe(n, sz, tg, dec)
    Q.observe(n, sh, tg, dec)
  end
  local spicks = Q.assign(sm, {[sz:id()] = true, [sh:id()] = true}, tg, dec)
  assert(spicks[1] and spicks[1]:id() == sz:id() and spicks[2] and spicks[2]:id() == sz:id(),
    "R25_4b: 2-man squad with 12m zombied and 50m human must both commit to zombied first")
end)

-- ============================================================================
-- 5. Crossfire-aware zombied pullback (find_spot + try_fallback)
-- ============================================================================
case("R25_5_crossfire_aware_zombied_pullback", function(x)
  -- Fighter at (x, 0). Zombied approaching from east (x+13, 0).
  -- Human window shooter to the west (x-45, 0).
  -- North flank has a wall shielding against the west human (z > 4, x around x-12..x-4)
  -- while straight west pullback stays wide open to the human window.
  F.walls({
    { x - 14, 4.0, x - 14, 16.0, 3.0 }, -- shields positions east of x-14 and z in 4..16 from west human
  })
  local _, men = F.squad("r25_fb", x, 0, 1, 0)
  local _, foes = F.enemies(x, 0, 2)
  local npc, zomb, hum = men[1], foes[1], foes[2]
  make_zomb(zomb); make_human(hum)
  npc.pos = F.vec(x, 0)
  zomb.pos = F.vec(x + 13, 0)
  hum.pos = F.vec(x - 45, 0)
  local tg = F.time()
  FIGHT.geo_begin(tg)
  local vid, cross_exp = FIGHT.zombied.find_spot(
    npc, zomb.pos, 13, {zomb.pos}, tg, nil, nil, nil, 55, nil, {hum.pos})
  FIGHT.geo = nil
  assert(vid ~= nil, "R25_5a: find_spot must find a pullback vertex")
  local q = utils.level_vertex_position(vid)
  assert(not cross_exp and q.z >= 3.5,
    string.format("R25_5a: find_spot must prefer north window-shielded pullback over exposed street (got z=%.1f, cross_exp=%s)",
      q.z, tostring(cross_exp)))

  -- (b) When current position IS shielded from human and ALL pullback spots are exposed to human:
  --     at 13m (> 8.5m) try_fallback cancels exposed pullback; at 7m (<= 8.5m) it pulls back anyway.
  F.walls({
    { x - 2.5, -2.5, x - 2.5, 2.5, 3.0 }, -- shields fighter at (x, 0) from west human (x-45, 0), NOT wide enough for -10m pullback
  })
  npc.pos = F.vec(x, 0)
  zomb.pos = F.vec(x + 13, 0)
  npc.see = function() return true end
  local info = {
    enemy_ids = {[zomb:id()] = true, [hum:id()] = true},
    zomb_threats = {zomb.pos},
    human_threats = {hum.pos},
  }
  FIGHT.zombied.active[npc:id()] = nil
  FIGHT.zombied.cooldown[npc:id()] = nil
  FIGHT.geo_begin(tg)
  local did_fb_13 = FIGHT.zombied.try_fallback(npc, zomb, zomb.pos, info, men, tg, "cover", nil, nil, nil)
  FIGHT.geo = nil
  assert(did_fb_13 == false,
    "R25_5b: at 13m (>8.5m) with shielded current cover and only exposed pullback, try_fallback must stay in cover")

  -- Move zombie to 8m (7.5m fallback_min <= 8m <= 8.5m): melee urgency overrides crossfire caution and pulls back
  F.advance(2500)
  tg = F.time()
  zomb.pos = F.vec(x + 8, 0)
  info.zomb_threats = {zomb.pos}
  FIGHT.geo_begin(tg)
  local did_fb_8 = FIGHT.zombied.try_fallback(npc, zomb, zomb.pos, info, men, tg, "cover", nil, nil, nil)
  FIGHT.geo = nil
  assert(did_fb_8 == true,
    "R25_5c: at 8m (<=8.5m), try_fallback must pull back even under crossfire")
end)

-- ============================================================================
-- 6. FIGHT.find_shelter dual-front cover & refusing to run into flanking zombied
-- ============================================================================
case("R25_6_find_shelter_dual_front_cover_and_anti_zomb_run", function(x)
  -- Fighter at (x, 0), primary human focus north at (x, 40), cross_threat south at (x, -40).
  -- West cover (x-4, 0..+2): L-corner walls protecting BOTH north AND south.
  -- East cover (x+4, 0..+2): wall protecting only north (exposed to south cross_threat).
  F.walls({
    { x - 6.0, 2.0, x - 2.0, 2.0, 2.4 },   -- west north shield
    { x - 6.0, -2.0, x - 2.0, -2.0, 2.4 }, -- west south shield (dual-front!)
    { x + 2.0, 2.0, x + 6.0, 2.0, 2.4 },   -- east north shield only
  })
  local _, men = F.squad("r25_sh", x, 0, 1, 0)
  local npc = men[1]
  npc.pos = F.vec(x, 0)
  local focus = F.vec(x, 40)
  local cross = F.vec(x, -40)
  local tg = F.time()
  local r = {role = "cover", cross_threat = cross}
  local st = {bad = {}, vid = nil}
  local vid = FIGHT.find_shelter(npc, r, st, focus, tg, 10, nil, {3, 5, 7}, nil)
  assert(vid ~= nil, "R25_6a: find_shelter must find cover")
  local p = utils.level_vertex_position(vid)
  assert(p.x < x - 1.0 and FIGHT.protected(npc, vid, cross),
    string.format("R25_6a: find_shelter must prefer dual-front west cover protected from cross_threat (got dx=%.1f)", p.x - x))

  -- (b) Anti-zomb run: only north-shielded cover is right next to a flanking zombied at (x+6, 0) -> must NOT run < 6m into it
  F.walls({
    { x + 4.0, 2.0, x + 8.0, 2.0, 2.4 }, -- only cover is at x+5..x+7, right next to zombied at x+7
  })
  npc.pos = F.vec(x, 0)
  local cz = F.vec(x + 7, 0)
  local r2 = {role = "cover", cross_zomb = cz}
  local vid2 = FIGHT.find_shelter(npc, r2, {bad = {}}, focus, tg, 10, nil, {3, 5, 7}, nil)
  if vid2 ~= nil then
    local p2 = utils.level_vertex_position(vid2)
    assert(p2:distance_to(cz) >= 6.0,
      string.format("R25_6b: find_shelter must refuse running <6m into flanking zombied (dist=%.1f)", p2:distance_to(cz)))
  end
end)

-- ============================================================================
-- 7. Indoor non-window fighter & 77.1 non-zombied regression guards
-- ============================================================================
case("R25_7_indoor_and_77_1_regression_guards", function(x)
  -- (a) Indoor fighter with indoor enemy ignores close outside zombied
  F.walls({
    { x - 7, 4, x + 7, 4, 3.2 },
    { x - 7, -6, x - 7, 4, 3.2 },
    { x + 7, -6, x + 7, 4, 3.2 },
    { x - 7, -6, x + 7, -6, 3.2 },
  })
  F.roofs({ { x - 7, -6, x + 7, 4, 3.2 } })
  local _, men = F.squad("r25_in", x, 0, 1, 0)
  local _, foes = F.enemies(x, 0, 2)
  local npc, foe_in, zomb_out = men[1], foes[1], foes[2]
  make_human(foe_in); make_zomb(zomb_out)
  npc.pos = F.vec(x, -2)
  foe_in.pos = F.vec(x + 2, 2)
  zomb_out.pos = F.vec(x, 7) -- 9m outside north wall
  npc.can_see = false
  local tg = F.time()
  local dec = Q.begin_decision(tg)
  Q.track(npc, tg, true)
  npc.mem_at = tg - 300
  npc.mem_pos = vector():set(zomb_out.pos); npc.enemy = zomb_out; Q.observe(npc, zomb_out, tg, dec)
  npc.mem_pos = vector():set(foe_in.pos); npc.enemy = foe_in; Q.observe(npc, foe_in, tg, dec)
  Q.note_shooter(npc, zomb_out, tg, false, false)
  local picks = Q.assign(men, {[foe_in:id()] = true, [zomb_out:id()] = true}, tg, dec)
  assert(picks[1] and picks[1]:id() == foe_in:id(),
    "R25_7a: indoor non-window fighter must keep prioritizing indoor enemy over outside zombied")

  -- (b) 77.1 guard: 36m non-zombied unseen assigned target still switches immediately to 36m open visible enemy
  F.walls({}); F.roofs({}); Q.reset()
  local _, men2 = F.squad("r25_771", x + 1000, 0, 1, 0)
  local _, foes2 = F.enemies(x + 1000, 35, 2)
  local sh = men2[1]
  local hid, opn = foes2[1], foes2[2]
  make_human(hid); make_human(opn)
  sh.pos = F.vec(x + 1000, 0)
  hid.pos = F.vec(x + 990, 35)
  opn.pos = F.vec(x + 1010, 35)
  sh.see = function(_, e) return e == opn end
  sh.enemy = hid
  local t = Q.target(sh, {target_id = hid:id()})
  assert(t and t:id() == opn:id(),
    "R25_7b: 36m unseen non-zombied target must still switch immediately to open visible 36m enemy")
end)

print("ALL R25 MULTIFRONT TESTS PASSED (" .. passed .. "/7)")

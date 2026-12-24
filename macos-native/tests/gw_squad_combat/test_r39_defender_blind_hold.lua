-- R39 Regression Suite: Rear Base/Camp Defenders Trapped Blind Behind Building
-- (mar_south_hutor barn-between-center-and-attackers geometry, lateral neg_cache scoping,
--  try_post/wing_next vs defense.assign starvation fix, outer-cover fallback inside leash,
--  walled-courtyard safety preservation, and gw_smart_cover weapon-guard verification).
--
-- Usage: luajit macos-native/tests/gw_squad_combat/test_r39_defender_blind_hold.lua

local script_path = "gamedata/scripts/gw_squad_combat.script"
local ltx_path = "gamedata/configs/ai_tweaks/gw_squad_combat.ltx"
local orig_getenv = os.getenv
if orig_getenv("SIM_SMART_COVER") ~= "1" then
  os.getenv = function(k)
    if k == "SIM_SMART_COVER" then return "1" end
    return orig_getenv(k)
  end
end
local saved_arg = arg
arg = {script_path, ltx_path}
dofile("macos-native/tests/gw_squad_combat/sim_dynamics.lua")
arg = saved_arg
os.getenv = orig_getenv

local F = assert(GW_COMBAT_FIXTURE, "sim_dynamics fixture missing")
local M, Q, V = F.M, F.Q, F.vec

local function find_upvalue(fn, name, seen, depth)
  seen = seen or {}
  depth = depth or 0
  if type(fn) ~= "function" or seen[fn] or depth > 6 then return nil end
  seen[fn] = true
  for i = 1, 200 do
    local k, v = debug.getupvalue(fn, i)
    if not k then break end
    if k == name then return v end
    if type(v) == "function" then
      local sub = find_upvalue(v, name, seen, depth + 1)
      if sub ~= nil then return sub end
    end
  end
  return nil
end

local FIGHT = assert(find_upvalue(M.evaluator_squad_combat.evaluate, "FIGHT"), "FIGHT upvalue missing")
local roles_tbl = assert(find_upvalue(M.evaluator_squad_combat.evaluate, "roles"), "roles upvalue missing")
local groups_tbl = assert(find_upvalue(FIGHT.sweep.stop, "groups"), "groups upvalue missing")

local passed = 0
local serial = 260000

local function case(name, fn)
  F.reset()
  Q.reset()
  F.walls({})
  F.roofs({})
  F.heights(nil)
  F.native_rays(true)
  serial = serial + 2000
  local ok, err = pcall(fn, serial)
  F.walls({})
  F.roofs({})
  F.roofs({})
  F.heights(nil)
  F.reset()
  if not ok then
    error("FAIL " .. name .. ": " .. tostring(err), 0)
  end
  passed = passed + 1
  print("PASS " .. name)
end

-- ============================================================================
-- 1. mar_south_hutor barn-between-center-and-attackers geometry:
--    (a) Central barn + extreme outer lateral slot (-17.5): finds real covered flanking corner inside perim!
--    (b) Barn + side walls (SW shed / N fence) blocking all LOS <= 22m, with real cover in west yard
--        at z=26.5 (26.5m: > perim 22m, <= leash 32m): outer-cover fallback deploys both rear blind defenders
--        strictly inside 32m leash even while forward spotter sees enemy and squad is outnumbered!
-- ============================================================================
case("R39_1_marsh_hutor_barn_between_center_and_attackers_cover_deploy", function(x)
  local hid = F.fresh_id()
  local home = {
    id = hid, is_smart = true, owning_faction = "csky", position = V(x, 0),
    props = {camp = 1}, m_game_vertex_id = 1, name = function() return "mar_south_hutor_r39" end,
  }
  F.smarts[hid] = home

  -- 1a. Central barn + west-face cover right at z=20.8 (20-21m <= perim 22m, matching 476202/476199):
  --     extreme outer lateral (-17.5) previously discarded ALL forward seeds (sqrt(21^2+17.5^2)=27.3 > 22m);
  --     with in-circle lateral clamping + reduced blind_walled penalty, it MUST find the west-face cover!
  F.walls({
    {x - 9, 6.0, x + 9, 6.0, 3.5},
    {x - 9, 19.0, x + 9, 19.0, 3.5},
    {x - 9, 6.0, x - 9, 19.0, 3.5},
    {x + 9, 6.0, x + 9, 19.0, 3.5},
    {x - 8, 21.0, x + 8, 21.0, 1.0}, -- west barn face low cover (20-21m <= perim 22m)
  })
  local sq_a, men_a = F.squad("ren_flank", x, -2, 1, 1, hid)
  sq_a.assigned_target_id = hid
  men_a[1].pos = V(x - 3, -2)
  local _, foes_a = F.enemies(x, 60, 2)
  local pvid_flank = FIGHT.defense.post(men_a[1], home.position, foes_a[1].pos, -17.5, nil, F.time(), home, 65, false)
  assert(pvid_flank ~= nil,
    "1a blind rear defender with extreme lateral=-17.5 must find west-face cover inside perim")
  local pf_pos = utils.level_vertex_position(pvid_flank)
  assert(pf_pos:distance_to(home.position) <= 22.5 and pf_pos.z >= 19.0,
    string.format("1a west-face post must be past barn within perim (got dx=%.1f z=%.1f d=%.1f)",
      pf_pos.x - x, pf_pos.z, pf_pos:distance_to(home.position)))

  -- 1b. Full mar_south_hutor compound: barn + side walls block ALL firing lines inside perim (<= 22m),
  --     while real 1.0m low-wall cover exists in the west yard at z=27.0 (26-28m <= 32m leash).
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
  local hid2 = F.fresh_id()
  local home2 = {
    id = hid2, is_smart = true, owning_faction = "csky", position = V(x, 0),
    props = {camp = 1}, m_game_vertex_id = 1, name = function() return "mar_south_hutor_outer_r39" end,
  }
  F.smarts[hid2] = home2
  F.walls({
    -- Solid 3.5m compound wall/barn line at z=21.5 spanning x-24..x+24 (blocks ALL LOS <= perim 22m!),
    -- with a gap past x +/- 24 to walk around to the west yard
    {x - 24, 21.5, x + 24, 21.5, 3.5},
    -- Threat-facing 1.0m low-wall cover in west yard at z=27.5 (27m from center: > perim 22m, <= leash 32m)
    {x - 12, 27.5, x + 12, 27.5, 1.0},
  })

  local sq_d, men_d = F.squad("ren_23008", x, -2, 3, 1, hid2)
  sq_d.assigned_target_id = hid2
  men_d[1].pos = V(x - 3, 2)  -- behind barn wall (blind, walled from enemy)
  men_d[2].pos = V(x + 3, 2)  -- behind barn wall (blind, walled from enemy)
  men_d[3].pos = V(x, 25.5)   -- forward spotter in west yard (like 24706)
  local _, foes = F.enemies(x, 60, 6) -- outnumbered 6 vs 3!

  local pvid_outer = FIGHT.defense.post(men_d[1], home2.position, foes[1].pos, -17.5, nil, F.time(), home2, 65, false)
  assert(pvid_outer ~= nil,
    "1b blind rear defender with zero cover <=22m MUST find west-yard cover inside 32m leash via outer fallback")
  local pv_pos = utils.level_vertex_position(pvid_outer)
  assert(pv_pos.z >= 22.0 and pv_pos:distance_to(home2.position) <= 32.0,
    string.format("1b outer cover post must be in west yard (z>=22) strictly inside 32m leash (got z=%.1f d=%.1f)",
      pv_pos.z, pv_pos:distance_to(home2.position)))

  -- Live multi-tick simulation: rear blind defenders must receive outer covered anchors even while
  -- forward spotter men_d[3] sees the enemy (mate ~= nil) and squad is outnumbered!
  F.engage(men_d, foes)
  men_d[1].can_see = false
  men_d[2].can_see = false
  men_d[3].can_see = true
  for _ = 1, 40 do -- 10s
    F.tick(men_d, 250)
  end

  local assigned_outer = 0
  for i = 1, 2 do
    local m = men_d[i]
    local r = assert(roles_tbl[m:id()], "rear defender retains combat role")
    assert(r.role == "hold", "camp defender must stay in role='hold' (no suicidal move sally), got " .. tostring(r.role))
    local dc = m.pos:distance_to(home2.position)
    assert(dc <= 32.5, string.format("rear defender %s exceeded 32m leash (dist=%.1fm)", m:name(), dc))
    local ap = r.anchor and utils.level_vertex_position(r.anchor)
    if ap and ap.z >= 22.0 and ap:distance_to(home2.position) <= 32.0 then
      assigned_outer = assigned_outer + 1
      assert(r.defend_perim and r.defend_perim >= ap:distance_to(home2.position) - 0.1 and r.defend_perim <= 32.01,
        "r.defend_perim must cover assigned outer covered post without exceeding leash")
    end
  end
  assert(assigned_outer >= 2,
    string.format("both rear blind defenders must deploy to west-yard cover within 10s (got %d/2)", assigned_outer))
end)

-- ============================================================================
-- 2. FIGHT.defense.neg_cache is scoped by lateral bucket:
--    a blocked extreme flank must NOT poison another defender's clean flank!
-- ============================================================================
case("R39_2_neg_cache_scoped_by_lateral_no_cross_flank_poison", function(x)
  local hid = F.fresh_id()
  local home = {
    id = hid, is_smart = true, owning_faction = "csky", position = V(x, 0),
    props = {base = 1}, m_game_vertex_id = 1, name = function() return "base_neg_cache_r39" end,
  }
  F.smarts[hid] = home

  -- Enemy is at (x + 65, 0) so axis = (+1, 0), perp = (0, +1): +side goes +z, -side goes -z.
  -- +z side (z > 0) has zero walls (pure open field -> allow_open=false returns nil and writes neg_cache),
  -- while -z side (z = -24..-10) has a clean 1.0m parapet wall at x = x + 16.
  F.walls({
    {x + 16.5, -24.0, x + 16.5, -10.0, 1.0},
  })

  local _, men = F.squad("neg_test", x, 0, 2, 1, hid)
  local _, foes = F.enemies(x + 65, 0, 2)
  foes[1].pos = V(x + 65, 0)
  men[1].pos = V(x, 22)
  men[2].pos = V(x, -16)
  local tg = F.time()

  FIGHT.defense.neg_cache = {}
  local miss = FIGHT.defense.post(men[1], home.position, foes[1].pos, 22, nil, tg, home, 65, false)
  assert(miss == nil, "precondition: bare +z lateral=22 returns nil and writes neg_cache")
  assert(next(FIGHT.defense.neg_cache) ~= nil, "precondition: neg_cache populated on miss")

  -- Same tick: defender 2 on -z lateral=-16 MUST NOT be poisoned by lateral=+22 miss!
  local hit = FIGHT.defense.post(men[2], home.position, foes[1].pos, -16, nil, tg, home, 65, false)
  assert(hit ~= nil,
    "lateral=+22 neg_cache miss MUST NOT poison lateral=-16 defender on the same smart")
end)

-- ============================================================================
-- 3. try_post & wing cover search must NOT starve FIGHT.defense.assign once blind >= 3.5s,
--    while try_post preserves R4's heavy_search_ok g.def_next = tg + 80 deferral!
-- ============================================================================
case("R39_3_assign_not_starved_by_try_post_or_wing_search", function(x)
  local hid = F.fresh_id()
  local home = {
    id = hid, is_smart = true, owning_faction = "csky", position = V(x, 0),
    props = {camp = 1}, m_game_vertex_id = 1, name = function() return "starve_camp_r39" end,
  }
  F.smarts[hid] = home

  -- Tall 3.5m barn wall at z=8..16; cover wall on west edge at z=20.0 (inside perim 22m).
  F.walls({
    {x - 8, 8.0, x + 8, 8.0, 3.5},
    {x - 8, 16.0, x + 8, 16.0, 3.5},
    {x - 8, 8.0, x - 8, 16.0, 3.5},
    {x + 8, 8.0, x + 8, 16.0, 3.5},
    {x - 8, 20.5, x + 8, 20.5, 1.0},
  })

  local sq, men = F.squad("starve_sq", x, -2, 2, 1, hid)
  sq.assigned_target_id = hid
  men[1].pos = V(x, -2) -- rear blind defender behind barn
  men[2].pos = V(x, 22) -- forward seeing mate (mate ~= nil!)
  local _, foes = F.enemies(x, 58, 3)

  -- Verify R4 contract: try_post still sets g.def_next[id] = tg + 80 when frame budget saturated
  local g_lim = {seen = {}}
  FIGHT.search_frame = 999
  FIGHT.search_count = 99
  local old_dev = _G.device
  _G.device = function() return {frame = 999} end
  local t0 = F.time()
  local tp = FIGHT.defense.try_post(g_lim, men[1], home.position, foes[1].pos, 0, t0, home, 65, false)
  _G.device = old_dev
  FIGHT.search_count = 0
  assert(tp == nil and g_lim.def_next[men[1]:id()] == t0 + 80,
    "R4 contract: try_post must still defer g.def_next = tg + 80 when frame budget saturated")

  -- Live tick with seeing mate: after >= 3.5s blind, FIGHT.defense.assign must run & record g.def_posts
  F.engage(men, foes)
  men[1].can_see = false
  men[2].can_see = true
  for _ = 1, 24 do -- 6.0s (>= 3.5s)
    F.tick(men, 250)
  end
  local g = assert(groups_tbl[sq.id], "group must exist")
  local r1 = assert(roles_tbl[men[1]:id()], "rear defender must have role")
  local ap1 = r1.anchor and utils.level_vertex_position(r1.anchor)
  assert((g.def_posts and g.def_posts[men[1]:id()] ~= nil) or (ap1 and ap1.z >= 18.0),
    "rear blind defender with seeing mate must NOT be starved of defensive post assignment")
end)

-- ============================================================================
-- 4. Walled-courtyard safety:
--    (a) When NO cover exists past a tall wall (pure open ground beyond barn),
--        defender MUST NOT step onto open ground outside the wall!
--    (b) When cover exists ONLY beyond leash (> 32m on small point), MUST NOT exceed leash!
--    (c) When real cover exists INSIDE the courtyard (walled_outside == false),
--        defender keeps interior cover over an outside-wall spot.
-- ============================================================================
case("R39_4_walled_courtyard_safety_no_open_sally_and_interior_preference", function(x)
  -- (a) Tall barn wall with ZERO cover walls beyond it (pure open field past z=18):
  --     FIGHT.defense.post with allow_open=true MUST NOT return an open-ground spot past the wall!
  local hid1 = F.fresh_id()
  local home1 = {
    id = hid1, is_smart = true, owning_faction = "csky", position = V(x, 0),
    props = {camp = 1}, m_game_vertex_id = 1, name = function() return "no_open_outside_r39" end,
  }
  F.smarts[hid1] = home1
  F.walls({
    -- Solid 3.5m courtyard perimeter wall across entire front (z=12, width 80m) with ZERO cover beyond it
    {x - 40, 12.0, x + 40, 12.0, 3.5},
  })
  local _, m1 = F.squad("walled_open", x, 4, 1, 1, hid1)
  local _, f1 = F.enemies(x, 55, 2)
  local p_open = FIGHT.defense.post(m1[1], home1.position, f1[1].pos, 0, nil, F.time(), home1, 65, true)
  if p_open then
    local q = utils.level_vertex_position(p_open)
    assert(q.z <= 12.2,
      string.format("walled_outside must still block open-ground sally past a solid perimeter wall (got z=%.1f)", q.z))
  end

  -- (b) Cover exists ONLY at z=36 (> 32m leash of small point): MUST be rejected (strict leash compliance)!
  F.walls({
    {x - 40, 12.0, x + 40, 12.0, 3.5},
    {x - 10, 36.0, x + 10, 36.0, 1.0}, -- 36m > 32m leash!
  })
  FIGHT.defense.neg_cache = {}
  local p_far = FIGHT.defense.post(m1[1], home1.position, f1[1].pos, 0, nil, F.time() + 3000, home1, 65, false)
  if p_far then
    local q = utils.level_vertex_position(p_far)
    assert(q:distance_to(home1.position) <= 32.01,
      string.format("outer cover fallback must NEVER exceed 32m small-point leash (got %.1fm)", q:distance_to(home1.position)))
  end

  -- (c) Interior parapet cover (z=10, walled_outside==false) vs outer cover beyond tall wall (z=26, walled_outside==true):
  --     interior cover MUST win!
  F.walls({
    {x - 8, 10.0, x + 8, 10.0, 1.0},   -- interior low parapet wall (clear firing line!)
    {x - 20, 16.0, x - 9, 16.0, 3.5},  -- flanking tall wall
    {x - 18, 25.0, x - 10, 25.0, 1.0}, -- cover behind tall wall
  })
  m1[1].pos = V(x, 4)
  FIGHT.defense.neg_cache = {}
  local p_in = FIGHT.defense.post(m1[1], home1.position, f1[1].pos, 0, nil, F.time() + 6000, home1, 65, false)
  assert(p_in ~= nil, "interior cover must be found")
  local q_in = utils.level_vertex_position(p_in)
  assert(q_in.z <= 12.0,
    string.format("defender with clean interior cover must prefer interior cover over outside wall (got z=%.1f)", q_in.z))
end)

-- ============================================================================
-- 5. Intentional gw_smart_cover pistol/short-range weapon safety guards preserved
-- ============================================================================
case("R39_5_smart_cover_weapon_guards_preserved", function()
  local fh = assert(io.open("gamedata/scripts/gw_smart_cover.script", "rb"))
  local src = fh:read("*a")
  fh:close()
  assert(src:find('if kind == "pistol" then return "weapon (pistol)" end', 1, true),
    "gw_smart_cover.script must preserve intentional pistol animation guard")
  assert(src:find('if gw_squad_tactics.firing_range(weapon) < 38 then return "weapon (short range)" end', 1, true),
    "gw_smart_cover.script must preserve intentional short-range weapon guard")
end)

-- ============================================================================
-- 6. Static invariants: pure UTF-8 + CRLF, exact col0=181, ox2<=183/183, clean compile
-- ============================================================================
case("R39_6_static_invariants_crlf_col0_ox2_and_syntax", function()
  local function check_script(path, expect_col0, max_total)
    local fh = assert(io.open(path, "rb"), "cannot open " .. path)
    local src = fh:read("*a")
    fh:close()
    local crlf, bare_lf, bare_cr = 0, 0, 0
    for i = 1, #src do
      local b = src:byte(i)
      if b == 10 then
        if i > 1 and src:byte(i - 1) == 13 then crlf = crlf + 1 else bare_lf = bare_lf + 1 end
      elseif b == 13 then
        if i == #src or src:byte(i + 1) ~= 10 then bare_cr = bare_cr + 1 end
      end
    end
    assert(crlf > 0 and bare_lf == 0 and bare_cr == 0,
      string.format("%s not pure CRLF (crlf=%d bare_lf=%d bare_cr=%d)", path, crlf, bare_lf, bare_cr))
    assert(loadstring(src, "@" .. path), path .. " failed loadstring")
    if expect_col0 then
      local col0 = 0
      for line in src:gmatch("([^\r\n]*)\r\n") do
        if line:sub(1, 6) == "local " then col0 = col0 + 1 end
      end
      assert(col0 == expect_col0, string.format("%s col0=%d expected %d", path, col0, expect_col0))
    end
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
    assert(total <= max_total, string.format("%s ox2=%d > %d", path, total, max_total))
    print(string.format("  %s: crlf=%d bare_lf=0 ox2=%d/%d", path, crlf, total, max_total))
  end

  check_script("gamedata/scripts/gw_squad_combat.script", 181, 183)
  check_script("gamedata/scripts/gw_smart_cover.script", nil, 197)
end)

print(string.format("ALL R39 DEFENDER BLIND-HOLD TESTS PASSED (%d/%d)", passed, passed))

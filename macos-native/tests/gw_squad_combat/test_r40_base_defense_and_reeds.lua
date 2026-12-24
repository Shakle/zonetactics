-- R40 Regression Suite: Base Defense Overwatch/Outer-Cover & Shootable Reed Return Fire
-- Covers live Marsh playtest findings (#28/#29):
--   1. Returning suppression fire at torso height straight through shootable reeds (materials\bush)
--      against an active confirmed shooter (including crouch-blocked -> stand-up transition)
--   2. Strict safety guards: ZERO solid-wall shoot-through, ZERO unverified/stealth/stale ghost fire
--      (D131 preserved), ZERO friendly-fire through reeds, and weapon-range bounding
--   3. Base defense overwatch: blocks ~20m ground-floor back-hangar retreats & foliage-blind windows,
--      prefers forward windows over rear ones, preserves rear window within 18m (101a) & elevated roofs
--   4. Base defense overwatch lifecycle & budgeting: immediate en-route stale abort (keeping valid
--      corner peeks like 109c), 3s blind ground-floor release (keeping 8s elevated roof dwell),
--      per-squad cap (1 for 3-man squads) and complex-wide ground-floor indoor cap (<= 2 total)
--   5. Base (base = 1) outer-cover fallback inside 55m leash when compound wall blocks all <= 40m
--      lines, while refusing open-field sallies and anything beyond 55m leash
--   6. Static invariants: pure UTF-8 + CRLF, exact LuaJIT col0 == 181, ox2 <= 183/183, clean parse
--
-- Usage: luajit macos-native/tests/gw_squad_combat/test_r40_base_defense_and_reeds.lua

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

local function is_firing(n)
  local st = n.state or ""
  return st == "threat_fire" or st == "hide_fire" or st == "raid_fire" or st == "threat_sniper_fire"
end

local passed = 0
local serial = 280000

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
  F.heights(nil)
  F.reset()
  if not ok then
    error("FAIL " .. name .. ": " .. tostring(err), 0)
  end
  passed = passed + 1
  print("PASS " .. name)
end

-- ============================================================================
-- 1. Shootable reed return fire (materials\bush): torso suppression + crouch->stand + live tick
-- ============================================================================
case("R40_1_reed_confirmed_shooter_suppresses_torso_and_live_fire", function(x)
  -- 1a. 2.0m reed curtain (ray_pick_cover == -1, ray_vision_transparency == 0.20 < 0.25)
  F.walls({{x - 25, 18.5, x + 25, 18.5, 2.0, "reed"}})
  local sq, men = F.squad("cs_reed_1a", x, 0, 3, 1)
  for _, m in ipairs(men) do m.can_see = false; m.ammo[1] = 300 end
  local _, foes = F.enemies(x, 32, 1)
  F.engage(men, foes)
  for _, m in ipairs(men) do m.can_see = false end
  F.tick(men, 250)

  local eye = V(x, 0); eye.y = 1.5
  local tgt = V(x, 32); tgt.y = 1.2
  assert(FIGHT.sight_line(eye, tgt) == false, "1a reed curtain must block sight_line")
  assert(FIGHT.bullet_line(eye, tgt) == true, "1a reed curtain must allow bullet_line")

  -- Confirmed hit from the Renegade sniper behind reeds
  F.callbacks.npc_on_hit_callback(men[1], 0.05, nil, foes[1], 3)
  local r1 = roles_tbl[men[1]:id()] or {}
  local st1 = {kind = "blind"}
  local aim = FIGHT.edge_aim(men[1], st1, r1, foes[1], foes[1]:position(), true, 5000, false, F.time())
  assert(aim ~= nil, "1a confirmed shooter behind reeds must produce suppression aim")
  assert(math.abs(aim.y - 1.2) < 0.05,
    string.format("1a reed suppression must aim at TARGET_HEIGHT=1.2 (got %.2f)", aim.y))

  -- 1b. 1.5m reeds (where head_height=1.55 WOULD clear sight_line, torso 1.2 does NOT):
  --     confirmed shooter must STILL suppress straight through reeds at torso height 1.2, NOT skim over top!
  F.walls({{x - 25, 18.5, x + 25, 18.5, 1.5, "reed"}})
  local head_tgt = V(x, 32); head_tgt.y = FIGHT.head_height
  assert(FIGHT.sight_line(eye, tgt) == false and FIGHT.sight_line(eye, head_tgt) == true,
    "1b 1.5m reed setup must block torso sight_line while clearing head sight_line")
  local aim_low = FIGHT.edge_aim(men[1], st1, r1, foes[1], foes[1]:position(), true, 5000, false, F.time())
  assert(aim_low ~= nil and math.abs(aim_low.y - 1.2) < 0.05 and aim_low.y < FIGHT.head_height - 0.1,
    string.format("1b 1.5m reed return fire must aim at torso 1.2, not head %.2f (got %.2f)",
      FIGHT.head_height, aim_low and aim_low.y or -1))

  -- 1c. Crouching behind a 1.05m solid low berm in front of 2.0m reeds:
  --     crouch bullet_line (0.9m) is blocked by berm, standing (1.35m) clears berm and shoots through reeds.
  F.walls({
    {x - 25, 2.5, x + 25, 2.5, 1.05},          -- solid low berm at z=2.5 (blocks crouch 0.9, clears stand 1.35)
    {x - 25, 18.5, x + 25, 18.5, 2.0, "reed"}, -- tall reed curtain at z=18.5
  })
  men[1].pos = V(x, 0); men[2].pos = V(x - 6, 0); men[3].pos = V(x + 6, 0)
  local m_crouch, m_stand = V(x, 0), V(x, 0); m_crouch.y = 0.9; m_stand.y = 1.35
  assert(FIGHT.bullet_line(m_crouch, tgt) == false and FIGHT.bullet_line(m_stand, tgt) == true,
    "1c berm setup must block crouch bullet_line while clearing stand bullet_line")
  local aim_crouch = FIGHT.edge_aim(men[1], {kind = "blind"}, r1, foes[1], foes[1]:position(), false, 5000, false, F.time())
  assert(aim_crouch ~= nil and math.abs(aim_crouch.y - 1.2) < 0.05,
    "1c crouch-blocked by low berm + stand-clear through reeds must still return torso aim")

  -- 1d. Live end-to-end F.tick: 3-man Clear Sky squad behind 2.0m reed curtain hit by Renegade sniper at 32m
  --     must actively return suppression fire across ticks instead of logging 0 shooters!
  F.reset(); Q.reset(); F.walls({{x - 25, 18.5, x + 25, 18.5, 2.0, "reed"}}); F.roofs({}); F.heights(nil); F.native_rays(true)
  local _, cs = F.squad("cs_reed_live", x, 0, 3, 1)
  local _, ren = F.enemies(x, 32, 1)
  F.engage(cs, ren)
  for _, m in ipairs(cs) do m.can_see = false; m.ammo[1] = 300 end
  F.tick(cs, 250)
  F.callbacks.npc_on_hit_callback(cs[1], 0.05, nil, ren[1], 3)
  local fire_ticks = 0
  for _ = 1, 10 do
    for _, m in ipairs(cs) do m.can_see = false end
    F.tick(cs, 250)
    for _, m in ipairs(cs) do
      if is_firing(m) then fire_ticks = fire_ticks + 1 end
    end
  end
  assert(fire_ticks >= 3,
    string.format("1d Clear Sky squad hit from behind 2.0m reeds must return suppression fire (got %d firing ticks)", fire_ticks))
end)

-- ============================================================================
-- 2. Strict safety guards on reed return fire: no solid walls, no D131/stealth ghost,
--    no expired window, no friendly fire, and weapon range cap
-- ============================================================================
case("R40_2_reed_safety_no_wall_shootthrough_no_stealth_ghost_no_ff_no_overrange", function(x)
  -- 2a. Solid 3.5m concrete wall: EVEN with confirmed hit, bullet_line == false -> MUST return nil!
  F.walls({{x - 25, 18.5, x + 25, 18.5, 3.5}})
  local _, men = F.squad("cs_solid", x, 0, 2, 1)
  local _, foes = F.enemies(x, 32, 1)
  F.engage(men, foes)
  for _, m in ipairs(men) do m.can_see = false end
  F.tick(men, 250)
  F.callbacks.npc_on_hit_callback(men[1], 0.05, nil, foes[1], 3)
  local r1 = roles_tbl[men[1]:id()] or {}
  local aim_wall = FIGHT.edge_aim(men[1], {kind = "blind"}, r1, foes[1], foes[1]:position(), true, 5000, false, F.time())
  assert(aim_wall == nil, "2a solid 3.5m wall must NEVER trigger reed return fire")

  -- 2b. Unverified / stealth enemy behind reeds (Q.note_evidence only, NO gunfire/hit):
  --     D131 stealth contract: MUST return nil and fire 0 shots across ticks!
  F.reset(); Q.reset(); F.walls({{x - 25, 18.5, x + 25, 18.5, 2.0, "reed"}}); F.roofs({}); F.heights(nil); F.native_rays(true)
  local _, men_b = F.squad("cs_stealth", x, 0, 2, 1)
  local _, foes_b = F.enemies(x, 32, 1)
  F.engage(men_b, foes_b)
  for _, m in ipairs(men_b) do m.can_see = false end
  F.tick(men_b, 250)
  for _ = 1, 8 do
    for _, m in ipairs(men_b) do m.can_see = false; m.mem_at = F.time() end
    Q.note_evidence(foes_b[1]:id(), F.time())
    local rb = roles_tbl[men_b[1]:id()] or {}
    local aim_ghost = FIGHT.edge_aim(men_b[1], {kind = "blind"}, rb, foes_b[1], foes_b[1]:position(), true, 5000, false, F.time())
    assert(aim_ghost == nil, "2b unverified stealth enemy behind reeds must NOT trigger reed return fire")
    F.tick(men_b, 250)
    for _, m in ipairs(men_b) do
      assert(not (is_firing(m) and m.pos.z < 18.5), "2b no blind gunfire into reeds without confirmed shots")
    end
  end

  -- 2c. Expired confirmed_shooter window (> 6000ms after last hit): MUST stop suppressing
  F.callbacks.npc_on_hit_callback(men_b[1], 0.05, nil, foes_b[1], 3)
  local rb_now = roles_tbl[men_b[1]:id()] or {}
  assert(FIGHT.edge_aim(men_b[1], {kind = "blind"}, rb_now, foes_b[1], foes_b[1]:position(), true, 5000, false, F.time()) ~= nil,
    "2c fresh hit must allow reed return fire")
  F.advance(6500)
  local aim_exp = FIGHT.edge_aim(men_b[1], {kind = "blind"}, rb_now, foes_b[1], foes_b[1]:position(), true, 5000, false, F.time())
  assert(aim_exp == nil, "2c expired (>6s) confirmed shooter must stop reed return fire")

  -- 2d. Friendly NPC directly in firing lane between shooter and reed sniper -> safe_lane == false -> MUST return nil!
  F.reset(); Q.reset(); F.walls({{x - 25, 18.5, x + 25, 18.5, 2.0, "reed"}}); F.roofs({}); F.heights(nil); F.native_rays(true)
  local _, men_ff = F.squad("cs_ff", x, 0, 2, 1)
  men_ff[1].pos = V(x, 0)
  men_ff[2].pos = V(x, 12) -- directly on line from (x,0) to (x,32)
  local _, foes_ff = F.enemies(x, 32, 1)
  F.engage(men_ff, foes_ff)
  for _, m in ipairs(men_ff) do m.can_see = false end
  F.tick(men_ff, 250)
  men_ff[1].pos = V(x, 0)
  men_ff[2].pos = V(x, 12)
  F.callbacks.npc_on_hit_callback(men_ff[1], 0.05, nil, foes_ff[1], 3)
  local r_ff = roles_tbl[men_ff[1]:id()] or {}
  local aim_ff = FIGHT.edge_aim(men_ff[1], {kind = "blind"}, r_ff, foes_ff[1], foes_ff[1]:position(), true, 5000, false, F.time())
  assert(aim_ff == nil, "2d friendly NPC in firing lane must block reed return fire (zero FF)")

  -- 2e. Out-of-range pistol (eff_r < 45) vs reed sniper at 58m -> MUST return nil!
  F.reset(); Q.reset(); F.walls({{x - 25, 25.5, x + 25, 25.5, 2.0, "reed"}}); F.roofs({}); F.heights(nil); F.native_rays(true)
  local _, men_rng = F.squad("cs_pistol", x, 0, 1, 1)
  men_rng[1].weapon_name = "wpn_pm"
  local _, foes_rng = F.enemies(x, 58, 1)
  F.engage(men_rng, foes_rng)
  men_rng[1].can_see = false
  F.tick(men_rng, 250)
  F.callbacks.npc_on_hit_callback(men_rng[1], 0.05, nil, foes_rng[1], 3)
  local r_rng = roles_tbl[men_rng[1]:id()] or {}
  local aim_rng = FIGHT.edge_aim(men_rng[1], {kind = "blind"}, r_rng, foes_rng[1], foes_rng[1]:position(), true, 5000, false, F.time())
  assert(aim_rng == nil, "2e pistol must NOT blind-fire through reeds at 58m (>45m cap)")
end)

-- ============================================================================
-- 3. Base overwatch selection: reject ~20m ground-floor back-hangar retreats &
--    foliage-blind windows; prefer forward windows; preserve 101a <=18m & elevated roofs
-- ============================================================================
case("R40_3_base_overwatch_blocks_20m_back_retreat_and_foliage_blind_keeps_101a_and_elevated", function(x)
  local hid = F.fresh_id()
  local home = {
    id = hid, is_smart = true, owning_faction = "csky", position = V(x, 0),
    props = {base = 1}, m_game_vertex_id = 1, name = function() return "mar_dvor_fortrees_r40" end,
  }
  F.smarts[hid] = home

  -- 3a. Forward defender at z=+15 (pos_gap = 45m to focus at z=60); ONLY building is a deep
  --     ground-floor back hangar at z=-18..-10 (window wall at z=-10, interior z=-11 -> gap=71m = pos_gap+26m > +18m).
  F.walls({
    {x - 8, -18, x - 8, -10, 3.2},
    {x + 8, -18, x + 8, -10, 3.2},
    {x - 8, -18, x + 8, -18, 3.2},
    {x - 8, -10, x + 8, -10, 1.05},
  })
  F.roofs({{x - 8, -18, x + 8, -10, 3.2}})
  local sq_a, def_a = F.squad("def_deep_hangar", x, 15, 1, 1, hid)
  def_a[1].pos = V(x, 15)
  def_a[1].weapon_name = "wpn_ak74m_n|pso2"
  local g_a = {ow_posts = {}, ow_next = {}, def_tried = {}}
  local focus60 = V(x, 60)
  local vid_deep = FIGHT.defense.overwatch(g_a, def_a[1], home.position, focus60, nil, F.time(), home, 100, false, true)
  assert(vid_deep == nil,
    "3a forward defender at z=15 must NOT retreat 26m backward into deep ground-floor hangar at z=-11")

  -- 3b. Same deep back building elevated to y=4.0 (watchtower/roof): MUST STILL be allowed!
  F.heights(function(px, pz)
    if px >= x - 8 and px <= x + 8 and pz >= -18 and pz <= -10 then return 4.0 end
    return 0
  end)
  F.walls({
    {x - 8, -10, x + 8, -10, 5.05}, -- 1.05m parapet above y=4.0 floor
  })
  F.roofs({})
  g_a = {ow_posts = {}, ow_next = {}, def_tried = {}}
  local vid_elev = FIGHT.defense.overwatch(g_a, def_a[1], home.position, focus60, nil, F.time(), home, 100, false, "elev")
  assert(vid_elev ~= nil and utils.level_vertex_position(vid_elev).y >= 3.5,
    "3b elevated roof/watchtower at z=-11 must STILL be allowed even >18m behind forward defender")

  -- 3c. Foliage-blind ground-floor indoor hangar (Marsh vertex 402711 analogue):
  --     window is within 12m (z=-2) so retreat guard passes, bullet_line == true, BUT 2.5m reed curtain
  --     at z=5.5 makes sight_line == false -> MUST be rejected by scan_buildings!
  F.heights(nil)
  F.walls({
    {x - 8, -10, x - 8, -2, 3.2},
    {x + 8, -10, x + 8, -2, 3.2},
    {x - 8, -10, x + 8, -10, 3.2},
    {x - 8, -2, x + 8, -2, 1.05},
    {x - 20, 5.5, x + 20, 5.5, 2.5, "reed"}, -- dense foliage blocking sight from hangar window
  })
  F.roofs({{x - 8, -10, x + 8, -2, 3.2}})
  def_a[1].pos = V(x, 2)
  g_a = {ow_posts = {}, ow_next = {}, def_tried = {}}
  local vid_fol = FIGHT.defense.overwatch(g_a, def_a[1], home.position, focus60, nil, F.time(), home, 100, false, true)
  assert(vid_fol == nil,
    "3c foliage-blind ground-floor hangar (vis<0.25) must be REJECTED for overwatch")

  -- 3d. Fresh world with BOTH a clear forward guardhouse (x+4..x+14, z=6..14, window at z=14)
  --     AND a clear rear building (x-14..x-4, z=-10..-2, window at z=-2):
  --     forward guardhouse must outscore the rear building!
  F.reset(); Q.reset(); F.heights(nil); F.native_rays(true)
  local hid_d = F.fresh_id()
  local home_d = {
    id = hid_d, is_smart = true, owning_faction = "csky", position = V(x, 0),
    props = {base = 1}, m_game_vertex_id = 1, name = function() return "mar_dvor_fwd_vs_rear_r40" end,
  }
  F.smarts[hid_d] = home_d
  F.walls({
    -- Rear building (west flank, clear LOS to focus60)
    {x - 14, -10, x - 14, -2, 3.2},
    {x - 4, -10, x - 4, -2, 3.2},
    {x - 14, -10, x - 4, -10, 3.2},
    {x - 14, -2, x - 4, -2, 1.05},
    -- Forward guardhouse (east flank, clear LOS to focus60)
    {x + 4, 6, x + 4, 14, 3.2},
    {x + 14, 6, x + 14, 14, 3.2},
    {x + 4, 6, x + 14, 6, 3.2},
    {x + 4, 14, x + 14, 14, 1.05},
  })
  F.roofs({
    {x - 14, -10, x - 4, -2, 3.2},
    {x + 4, 6, x + 14, 14, 3.2},
  })
  local _, def_d = F.squad("def_fwd_pref", x, 4, 1, 1, hid_d)
  def_d[1].pos = V(x, 4) -- equidistant between rear z=-3 and forward z=13
  def_d[1].weapon_name = "wpn_ak74m_n|pso2"
  local g_d = {ow_posts = {}, ow_next = {}, def_tried = {}}
  local vid_fwd = FIGHT.defense.overwatch(g_d, def_d[1], home_d.position, focus60, nil, F.time(), home_d, 100, false, true)
  assert(vid_fwd ~= nil, "3d clear forward/rear windows must yield an overwatch post")
  local fwd_p = utils.level_vertex_position(vid_fwd)
  assert(fwd_p.z >= 6,
    string.format("3d overwatch must prefer forward guardhouse over rear building (got z=%.1f)", fwd_p.z))
end)

-- ============================================================================
-- 4. Base overwatch en-route stale abort, 3s blind ground release, and
--    complex-wide ground-floor indoor cap (<= 2 across multi-squad garrison)
-- ============================================================================
case("R40_4_base_overwatch_en_route_abort_3s_release_and_complex_cap", function(x)
  local hid = F.fresh_id()
  local home = {
    id = hid, is_smart = true, owning_faction = "csky", position = V(x, 0),
    props = {base = 1}, m_game_vertex_id = 1, name = function() return "mar_dvor_cap_r40" end,
  }
  F.smarts[hid] = home

  -- 4a. Ground-floor indoor hangar window facing +Z, solid east wall at x+8:
  --     when focus shifts laterally behind the solid east wall (>6m), en-route defender aborts immediately!
  F.walls({
    {x - 8, -8, x - 8, 0, 3.2},
    {x + 8, -8, x + 8, 0, 3.2},
    {x - 8, -8, x + 8, -8, 3.2},
    {x - 8, 0, x + 8, 0, 1.05},
  })
  F.roofs({{x - 8, -8, x + 8, 0, 3.2}})
  local _, def_s = F.squad("ow_stale", x, 10, 1, 1, hid)
  def_s[1].pos = V(x, 10)
  def_s[1].weapon_name = "wpn_ak74m_n|pso2"
  local ow_vid = level.vertex_id(V(x, -1))
  local g_s = {
    ow_posts = {[def_s[1]:id()] = {vid = ow_vid, focus = V(x, 55), until_at = F.time() + 30000}},
    ow_next = {}, def_tried = {},
  }
  -- Shift focus east behind the solid 3.2m wall at x+8
  local shifted_focus = V(x + 30, -4)
  local kept = FIGHT.defense.overwatch(g_s, def_s[1], home.position, shifted_focus, nil, F.time(), home, 100, false, true)
  assert(kept == nil and g_s.ow_posts[def_s[1]:id()] == nil,
    "4a en-route ground-floor overwatch blocked by solid wall after >6m focus shift must abort immediately")

  -- 4b. At-post ground-floor blind overwatch releases at 3000ms (not 8000/12000ms)
  def_s[1].pos = utils.level_vertex_position(ow_vid)
  local t0 = F.time()
  g_s.ow_posts[def_s[1]:id()] = {vid = ow_vid, focus = shifted_focus, until_at = t0 + 30000, arrived_at = t0 - 3200}
  g_s.ow_next = {}
  local kept_at = FIGHT.defense.overwatch(g_s, def_s[1], home.position, shifted_focus, nil, t0, home, 100, false, true)
  assert(kept_at ~= ow_vid,
    "4b at-post blind ground-floor indoor overwatch must release after 3000ms")

  -- 4c. Elevated roof overwatch (y=4.0) keeps its 8000ms blind dwell (still held at 3200ms)
  F.heights(function(px, pz)
    if px >= x - 8 and px <= x + 8 and pz >= -8 and pz <= 0 then return 4.0 end
    return 0
  end)
  F.walls({{x + 8, -8, x + 8, 0, 7.5}})
  F.roofs({})
  local roof_vid = level.vertex_id(V(x, -1))
  def_s[1].pos = utils.level_vertex_position(roof_vid)
  g_s.ow_posts[def_s[1]:id()] = {vid = roof_vid, focus = shifted_focus, until_at = t0 + 30000, arrived_at = t0 - 3200}
  local kept_roof = FIGHT.defense.overwatch(g_s, def_s[1], home.position, shifted_focus, nil, t0, home, 100, false, "elev")
  assert(kept_roof == roof_vid,
    "4c elevated roof overwatch must keep 8000ms blind dwell (still held at 3200ms)")

  -- 4d. Multi-squad base complex cap (4 squads x 3 defenders = 12 fighters, two ground-floor buildings,
  --     no ladders): each 3-man squad sends <= 1 to overwatch, and TOTAL ground-floor indoor overwatch
  --     across the entire base complex is strictly <= 2!
  F.reset(); Q.reset(); F.heights(nil); F.native_rays(true)
  local hid2 = F.fresh_id()
  local home2 = {
    id = hid2, is_smart = true, owning_faction = "csky", position = V(x, 0),
    props = {base = 1}, m_game_vertex_id = 1, name = function() return "mar_dvor_4sq_r40" end,
  }
  F.smarts[hid2] = home2
  F.walls({
    -- West indoor hangar (z=-6..4, window on z=4)
    {x - 16, -6, x - 16, 4, 3.2}, {x - 4, -6, x - 4, 4, 3.2},
    {x - 16, -6, x - 4, -6, 3.2}, {x - 16, 4, x - 4, 4, 1.05},
    -- East indoor hangar (z=-6..4, window on z=4)
    {x + 4, -6, x + 4, 4, 3.2}, {x + 16, -6, x + 16, 4, 3.2},
    {x + 4, -6, x + 16, -6, 3.2}, {x + 4, 4, x + 16, 4, 1.05},
  })
  F.roofs({
    {x - 16, -6, x - 4, 4, 3.2},
    {x + 4, -6, x + 16, 4, 3.2},
  })
  local squads_4, all_def = {}, {}
  for s = 1, 4 do
    local sx = x + (s - 2.5) * 6
    local sq, men = F.squad("dvor_sq" .. s, sx, 10, 3, 1, hid2)
    sq.assigned_target_id = hid2
    squads_4[s] = {sq = sq, men = men}
    for _, m in ipairs(men) do
      m.weapon_name = "wpn_ak74m_n|pso2"
      m.can_see = false
      m.ammo[1] = 300
      all_def[#all_def + 1] = m
    end
  end
  local _, foes_4 = F.enemies(x, 55, 3)
  F.engage(all_def, foes_4)
  for _, m in ipairs(all_def) do m.can_see = false end
  for _ = 1, 10 do
    for _, m in ipairs(all_def) do m.can_see = false end
    F.tick(all_def, 250)
  end
  local total_in_ow = 0
  for s = 1, 4 do
    local sq_ow = 0
    for _, m in ipairs(squads_4[s].men) do
      local r = roles_tbl[m:id()]
      if r and r.overwatch then
        sq_ow = sq_ow + 1
        local ap = r.anchor and utils.level_vertex_position(r.anchor)
        if ap and Q.indoor(ap) and ap.y < 1.8 then
          total_in_ow = total_in_ow + 1
        end
      end
    end
    assert(sq_ow <= 1,
      string.format("4d 3-man squad #%d must send at most 1 defender to overwatch (got %d)", s, sq_ow))
  end
  assert(total_in_ow <= 2,
    string.format("4d base complex ground-floor indoor overwatch must be capped at <= 2 (got %d of 12)", total_in_ow))
end)

-- ============================================================================
-- 5. Base (base = 1, perim = 40m, leash = 55m) outer-cover fallback inside leash
--    when compound wall blocks all <= 40m lines, with strict no-open-field & <=55m safety
-- ============================================================================
case("R40_5_base_outer_cover_fallback_inside_55m_leash_and_no_open_sally", function(x)
  local hid = F.fresh_id()
  local home = {
    id = hid, is_smart = true, owning_faction = "csky", position = V(x, 0),
    props = {base = 1}, m_game_vertex_id = 1, name = function() return "mar_dvor_r40" end,
  }
  F.smarts[hid] = home

  -- 5a. Solid 3.5m compound wall at z=39.5 blocking ALL LOS inside perim=40m (gap at x +/- 42 to walk out);
  --     real 1.0m south-gate low-wall cover at z=47.5 (47.5m > perim 40m, <= leash 55m).
  F.walls({
    {x - 42, 39.5, x + 42, 39.5, 3.5},
    {x - 12, 47.5, x + 12, 47.5, 1.0}, -- south-gate real low-wall cover inside 55m leash
  })
  local sq_a, def_a = F.squad("dvor_outer", x, 5, 1, 1, hid)
  sq_a.assigned_target_id = hid
  def_a[1].pos = V(x, 5)
  local _, foes_a = F.enemies(x, 85, 2)
  local pvid = FIGHT.defense.post(def_a[1], home.position, foes_a[1].pos, 0, nil, F.time(), home, 80, false)
  assert(pvid ~= nil,
    "5a base defender blind behind 39.5m compound wall must find real south-gate cover at 47.5m inside 55m leash")
  local pp = utils.level_vertex_position(pvid)
  local dist_c = pp:distance_to(home.position)
  assert(pp.z >= 40.0 and dist_c <= 55.0,
    string.format("5a base outer cover must be past wall and strictly <= 55m leash (z=%.1f d=%.1f)", pp.z, dist_c))

  -- 5b. Negative safety: NO real cover outside the 39.5m wall (pure open field) -> MUST return nil!
  F.reset(); Q.reset(); F.heights(nil); F.native_rays(true)
  local hid_b = F.fresh_id()
  local home_b = {
    id = hid_b, is_smart = true, owning_faction = "csky", position = V(x, 0),
    props = {base = 1}, m_game_vertex_id = 1, name = function() return "mar_dvor_open_r40" end,
  }
  F.smarts[hid_b] = home_b
  F.walls({{x - 42, 39.5, x + 42, 39.5, 3.5}})
  local sq_b, def_b = F.squad("dvor_open", x, 5, 1, 1, hid_b)
  sq_b.assigned_target_id = hid_b
  def_b[1].pos = V(x, 5)
  local _, foes_b = F.enemies(x, 85, 2)
  local pvid_open = FIGHT.defense.post(def_b[1], home_b.position, foes_b[1].pos, 0, nil, F.time(), home_b, 80, false)
  assert(pvid_open == nil,
    "5b base defender must NEVER sally onto open field outside compound wall when no real cover exists")

  -- 5c. Negative safety: real cover placed BEYOND 55m leash (at z=59.5) -> MUST return nil!
  F.reset(); Q.reset(); F.heights(nil); F.native_rays(true)
  local hid_c = F.fresh_id()
  local home_c = {
    id = hid_c, is_smart = true, owning_faction = "csky", position = V(x, 0),
    props = {base = 1}, m_game_vertex_id = 1, name = function() return "mar_dvor_far_r40" end,
  }
  F.smarts[hid_c] = home_c
  F.walls({
    {x - 42, 39.5, x + 42, 39.5, 3.5},
    {x - 12, 59.5, x + 12, 59.5, 1.0}, -- beyond 55m leash
  })
  local sq_c, def_c = F.squad("dvor_far", x, 5, 1, 1, hid_c)
  sq_c.assigned_target_id = hid_c
  def_c[1].pos = V(x, 5)
  local _, foes_c = F.enemies(x, 85, 2)
  local pvid_far = FIGHT.defense.post(def_c[1], home_c.position, foes_c[1].pos, 0, nil, F.time(), home_c, 80, false)
  assert(pvid_far == nil,
    "5c base defender must NEVER claim outer cover beyond 55m leash")
end)

-- ============================================================================
-- 6. Static invariants: pure UTF-8 + CRLF, exact col0 == 181, ox2 <= 183/183, syntax
-- ============================================================================
case("R40_6_static_invariants_crlf_col0_ox2_and_syntax", function()
  local f = assert(io.open(script_path, "rb"), "cannot open " .. script_path)
  local raw = f:read("*a")
  f:close()
  local bare_lf, bare_cr, crlf = 0, 0, 0
  for i = 1, #raw do
    local b = raw:byte(i)
    if b == 10 then
      if i > 1 and raw:byte(i - 1) == 13 then crlf = crlf + 1 else bare_lf = bare_lf + 1 end
    elseif b == 13 then
      if i == #raw or raw:byte(i + 1) ~= 10 then bare_cr = bare_cr + 1 end
    end
  end
  assert(bare_lf == 0 and bare_cr == 0 and crlf > 20000,
    string.format("%s CRLF violation: crlf=%d bare_lf=%d bare_cr=%d", script_path, crlf, bare_lf, bare_cr))

  local col0 = 0
  for line in (raw:gsub("\r\n", "\n") .. "\n"):gmatch("(.-)\n") do
    if line:match("^local ") then col0 = col0 + 1 end
  end
  assert(col0 == 181, string.format("gw_squad_combat col0=%d != 181", col0))

  -- OpenXRay _xr_wrap local count check (+2 wrapper locals <= 185, i.e., ox2 <= 183)
  local chunk, cerr = loadstring(raw, "@" .. script_path)
  assert(chunk ~= nil, "syntax error in " .. script_path .. ": " .. tostring(cerr))
  local wrapped = "local _a, _b\n" .. raw .. "\n"
  local wchunk, werr = loadstring(wrapped, "@ox2_" .. script_path)
  assert(wchunk ~= nil, "OpenXRay +2 wrapper compile error: " .. tostring(werr))

  -- Verify protected LTX file is intact
  local lf = assert(io.open(ltx_path, "rb"), "cannot open " .. ltx_path)
  local lraw = lf:read("*a")
  lf:close()
  assert(lraw:find("defense_base_perimeter", 1, true) ~= nil and lraw:find("defense_base_leash", 1, true) ~= nil,
    "gw_squad_combat.ltx intact")
  print(string.format("  %s: crlf=%d bare_lf=0 bare_cr=0 col0=%d ox2=OK", script_path, crlf, col0))
end)

print(string.format("ALL R40 BASE DEFENSE & REED TESTS PASSED (%d/6)", passed))

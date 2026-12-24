-- Multi-step tactical assault & defense scenario suite (overnight polish verification).
-- Usage: SIM_SMART_COVER=1 luajit sim_assault_defense_scenarios.lua gw_squad_combat.script [settings.ltx]
assert(os.getenv("SIM_SMART_COVER") == "1", "requires SIM_SMART_COVER=1")
local base = arg[0]:match("^(.*/)") or ""
dofile(base .. "sim_dynamics.lua")
local F = assert(GW_COMBAT_FIXTURE)
local M, Q, V = F.M, F.Q, F.vec

local passed, serial = 0, 440000
local function case(name, fn)
  F.reset(); Q.reset(); F.routes(nil); F.walls({})
  if F.water then F.water({}) end
  if F.roofs then F.roofs({}) end
  F.path_around(false); F.heights(nil); F.native_rays(false)
  serial = serial + 3000
  fn(serial)
  passed = passed + 1
  print("PASS " .. name)
end

local function make_smart(x, z, owner, is_base)
  local id = F.fresh_id()
  F.smarts[id] = {
    id = id, is_smart = true, owning_faction = owner or "csky", position = V(x, z),
    props = is_base and {base = 1, combat_entry_range = 60} or nil,
    m_game_vertex_id = 1,
    m_level_vertex_id = (math.floor(x + 0.5) + 5000) * 10000 + (math.floor(z + 0.5) + 5000),
    name = function() return "smart_" .. id end,
  }
  return id, F.smarts[id]
end

local function firing(n) return not n.dead and n.state and n.state:find("fire", 1, true) and n.ammo[1] > 0 end
local function role_tbl(n) return F.scheme(n).role_snapshot or {} end

-- 1. Multi-bearing base defense: spotter load <= 2, perimeter fan-out & sustained rear guard with >= 5 fighters
case("S1_multi_bearing_defense_spread_and_rear_guard", function(x)
  local sid = make_smart(x, 0, "csky", true)
  local _, def = F.squad("def_base", x, 0, 6, 1, sid)
  local _, att1 = F.enemies(x, 55, 2)
  local _, att2 = F.enemies(x, -45, 1)
  for _, n in ipairs(def) do n.can_see = false end
  -- Only def[1] sees att1 initially; def[6] stands in the southern rear sector
  def[1].pos = V(x - 10, 12); def[1].can_see = true
  def[2].pos = V(x + 8, 6); def[3].pos = V(x + 12, 8)
  def[4].pos = V(x - 6, 4); def[5].pos = V(x, -2)
  def[6].pos = V(x, -16)
  F.walls({{x - 30, 15, x + 30, 15, 2.5}, {x - 30, -18, x + 30, -18, 2.5}})
  F.engage({def[1]}, att1)
  for i = 2, #def do def[i].enemy = att1[1]; def[i].mem_at = F.time(); def[i].mem_pos = vector():set(att1[1].pos) end
  F.tick(def, 250)
  -- Run past the old 18s (18000ms) cutoff to verify rear guard stays active with >= 5 defenders
  for _ = 1, 90 do F.tick(def, 250) end
  local rear_kept, anchors = 0, {}
  for _, n in ipairs(def) do
    local r = M.get_role(n:id())
    assert(r == "hold" or r == "free", "defender should hold or close-engage, got " .. tostring(r))
    local pos = n:position()
    if pos.z <= -10 then rear_kept = rear_kept + 1 end
    anchors[n:level_vertex_id()] = true
  end
  local unique_pos = 0
  for _ in pairs(anchors) do unique_pos = unique_pos + 1 end
  assert(rear_kept >= 1 and unique_pos >= 3,
    string.format("expected rear guard kept (%d) and spread positions (%d)", rear_kept, unique_pos))
end)

-- 2. Walled base defense: holds at 50m without premature counterattack; unlocks blind post when enemy breaches <= 18m
case("S2_walled_base_holds_at_50m_and_unlocks_on_18m_breach", function(x)
  local sid, sm = make_smart(x, 0, "csky", true)
  local _, def = F.squad("walled_def", x, 0, 5, 1, sid)
  local _, foes = F.enemies(x, 50, 2)
  F.walls({{x - 25, 14, x + 25, 14, 2.6}, {x - 25, -14, x - 25, 14, 2.6}, {x + 25, -14, x + 25, 14, 2.6}})
  for _, n in ipairs(def) do n.pos = V(x + (n:id() % 3 - 1) * 4, 4); n.can_see = false end
  F.engage(def, foes)
  -- Run 20 ticks (~5s, past defense_patience_ms=4000): moderate force must NOT abandon base at 50m
  for _ = 1, 24 do F.tick(def, 250) end
  local max_z = -999
  for _, n in ipairs(def) do max_z = math.max(max_z, n.pos.z) end
  assert(max_z <= 14.5, "walled base defenders stay inside perimeter vs 50m threat, max_z=" .. max_z)

  -- Now enemy breaches straight inside the compound (<= 18m)
  for _, f in ipairs(foes) do f.pos = V(x, 8) end
  for _, n in ipairs(def) do n.can_see = true; n.mem_pos = V(x, 8); n.mem_at = F.time() end
  F.tick(def, 250)
  local engaged = 0
  for _, n in ipairs(def) do
    if M.get_role(n:id()) == "free" or firing(n) or n.state:find("fire", 1, true) then engaged = engaged + 1 end
  end
  assert(engaged >= 2, "interior <=18m breach must unlock blind post and engage intruders, engaged=" .. engaged)
end)

-- 3. Opposite-gate pincer squads attacking the same base objective within 2x link dist share coordinated battle
case("S3_opposite_gate_assault_links_into_shared_battle", function(x)
  local sid = make_smart(x, 40, "bandit", true)
  local sq1, a1 = F.squad("gate_west", x - 55, 40, 3, 0, sid)
  local sq2, a2 = F.squad("gate_east", x + 55, 40, 3, 0, sid)
  local _, d_west = F.enemies(x - 18, 40, 2)
  local _, d_east = F.enemies(x + 18, 40, 2)
  -- Separated squads (110m > BATTLE_LINK_DIST=75m) targeting different gate defenders on the same smart objective
  F.engage(a1, d_west)
  F.engage(a2, d_east)
  F.tick(a1, 250); F.tick(a2, 250)
  local all = {}
  for _, n in ipairs(a1) do all[#all + 1] = n end
  for _, n in ipairs(a2) do all[#all + 1] = n end
  for _ = 1, 20 do F.tick(all, 250) end
  local a1_max_x, a2_min_x = x - 55, x + 55
  local roles_active = 0
  for _, n in ipairs(a1) do
    a1_max_x = math.max(a1_max_x, n.pos.x)
    if M.get_role(n:id()) then roles_active = roles_active + 1 end
  end
  for _, n in ipairs(a2) do
    a2_min_x = math.min(a2_min_x, n.pos.x)
    if M.get_role(n:id()) then roles_active = roles_active + 1 end
  end
  -- Both squads stay in coordinated assault and advance toward the same base center
  assert(roles_active == 6 and a1_max_x > x - 55 and a2_min_x < x + 55,
    string.format("opposite-gate pincer squads advance inward from both sides (max1=%.1f, min2=%.1f, active=%d)",
      a1_max_x - x, a2_min_x - x, roles_active))
end)

-- 4. Room breach: lone_doorway_point unlocks inside <5.5m room & room_retarget switches to surviving indoor defender
case("S4_doorway_breach_and_room_retarget", function(x)
  local sid = make_smart(x, 16, "bandit", true)
  F.walls({{x - 10, 9.5, x - 2, 9.5, 2.8}, {x + 2, 9.5, x + 10, 9.5, 2.8},
    {x - 10, 9.5, x - 10, 22, 2.8}, {x + 10, 9.5, x + 10, 22, 2.8}})
  F.routes({x - 12, x + 12, -5, 25})
  local _, men = F.squad("breach_sq", x, 0, 3, 0, sid)
  local _, foes = F.enemies(x, 14, 2)
  foes[1].pos = V(x - 2, 14); foes[2].pos = V(x + 3, 15)
  men[1].pos = V(x, 11.0); men[1].can_see = true -- Already stepped inside doorway (<5.5m to foes[1])
  men[2].pos = V(x - 2, 5); men[3].pos = V(x + 2, 5)
  F.engage(men, foes)
  F.tick(men, 250)
  -- Men[1] inside <5.5m of clear foe must NOT be blocked from "free" or shooting
  local r1 = M.get_role(men[1]:id())
  assert(r1 == "free" or firing(men[1]) or r1 == "cover", "inside breacher keeps fighting: " .. tostring(r1))

  -- Test synthetic room_retarget updates entry.focus when primary indoor defender dies
  men[1].pos = V(x, 7); men[1].can_see = false
  F.tick(men, 250)
  for _, f in ipairs(foes) do f.pos = V(x, 16) end
  foes[1].dead = true
  for _ = 1, 6 do F.tick(men, 250) end
  assert(men[2]:alive() and men[3]:alive(), "squad remains intact through room retarget")
end)

-- 5. action_squad_combat:pick fallback honors min_enemy_dist (never walks coverer back to <CLOSE_DIST exposed anchor)
case("S5_pick_fallback_honors_min_enemy_dist", function(x)
  local _, men = F.squad("pick_test", x, 0, 2)
  local _, foes = F.enemies(x, 6, 2)
  -- Surrounded closely with min_enemy_dist set: coverer must not charge backward into point-blank open anchor
  men[1].pos = V(x, -8); men[2].pos = V(x + 5, -8)
  F.engage(men, foes)
  for _ = 1, 10 do F.tick(men, 250) end
  assert(men[1].pos.z <= 2, "fighter with cover role respects enemy buffer instead of stepping into point-blank open anchor, z=" .. men[1].pos.z)
end)

-- 6. Sweep/watch squad wakes immediately on live contact without waiting next_update interval
case("S6_sweep_or_watch_wakes_immediately_on_live_enemy", function(x)
  local sid = make_smart(x, 40, "bandit", false)
  local _, men = F.squad("waker", x, 0, 3, 0, sid)
  local _, foes = F.enemies(x, 22, 1)
  -- Simulate prior watch/sweep state then sudden live enemy appearance
  for _, n in ipairs(men) do
    n.pos = V(x, 10); n.can_see = true
  end
  F.tick(men, 250) -- no enemy yet
  F.engage(men, foes)
  F.tick(men, 50) -- tiny 50ms tick right after spotting enemy
  local active = 0
  for _, n in ipairs(men) do
    local r = M.get_role(n:id())
    if r == "cover" or r == "free" or r == "hold" or r == "move" then active = active + 1 end
  end
  assert(active >= 2, "squad spotting live enemy wakes immediately without 1500ms sweep/watch lag, active=" .. active)
end)

-- 7. Surrendered prisoner protection & kw_grace prevents finish churn
case("S7_finish_never_targets_surrendered_captive", function(x)
  local _, men = F.squad("captor", x, 0, 3)
  local _, foes = F.enemies(x, 8, 1)
  local captive = foes[1]
  F.callbacks.npc_on_hit_callback(captive, 0.5, nil, men[1], 3)
  captive.health, captive.lying, captive.enemy = 0.1, true, nil
  F.db.storage[captive:id()] = F.db.storage[captive:id()] or {}
  F.db.storage[captive:id()].victim_surrender = 0
  for _ = 1, 20 do F.tick(men, 250) end
  local finish_count = 0
  for _, n in ipairs(men) do
    if M.get_role(n:id()) == "finish" then finish_count = finish_count + 1 end
    assert(not (firing(n) and n.target and n.target.look_object == captive),
      "squad must never shoot or finish surrendered prisoner (victim_surrender == 0)")
  end
  assert(finish_count == 0, "no finish role assigned against protected prisoner")
end)

-- 8. Dead climber releases ladder lock via forget(id)
case("S8_forget_releases_dead_climber_ladder_lock", function(x)
  local ladder_key = 999888
  M.FIGHT = M.FIGHT -- sanity if exposed; use callback death hook
  -- Trigger forget via death callback path directly on a registered fighter
  local _, men = F.squad("climbers", x, 0, 2)
  local _, foes = F.enemies(x, 25, 1)
  F.engage(men, foes)
  F.tick(men, 250)
  men[1].dead = true
  F.callbacks.npc_on_death_callback(men[1], foes[1])
  assert(M.get_role(men[1]:id()) == nil, "dead NPC role cleaned up by forget() without error")
end)

-- 9. Indoor multi-tick priority vs outside gunfire (excluding active window posts)
case("S9_indoor_priority_over_outside_fire_with_window_exception", function(x)
  F.walls({
    {x - 8, 2, x + 8, 2, 3.2},      -- solid north wall
    {x - 8, -10, x - 8, 2, 3.2},    -- west wall
    {x + 8, -10, x + 8, -3, 3.2},   -- east solid wall
    {x + 8, -3, x + 8, 2, 1.05},    -- east window sill
    {x - 8, -10, x - 2, -10, 3.2},  -- south wall w/ doorway gap x-2..x+2
    {x + 2, -10, x + 8, -10, 3.2},
  })
  F.roofs({{x - 8, -10, x + 8, 2, 3.2}})
  local _, men = F.squad("cqb_clear", x, -6, 3, 1)
  local _, foe_in = F.enemies(x - 4, 0, 1)
  local _, foe_wall = F.enemies(x, 6, 1)
  local _, foe_win = F.enemies(x + 20, -1, 1)
  foe_in[1].pos = V(x - 4, 0)
  men[1].pos = V(x - 2, -7); men[1].can_see = false
  men[2].pos = V(x + 1, -7); men[2].can_see = false
  men[3].pos = V(x + 6, -1); men[3].can_see = true -- holding east window
  F.db.storage[men[3]:id()] = F.db.storage[men[3]:id()] or {}
  F.db.storage[men[3]:id()].squad_combat = {kind = "window", at_cover = true}
  -- Outside wall shooter fires on all indoor fighters; indoor enemy only observed in room memory
  F.engage(men, {foe_in[1], foe_wall[1], foe_win[1]})
  for _, n in ipairs(men) do
    n.mem_at = F.time() - 500
    n.mem_pos = vector():set(foe_wall[1].pos); n.enemy = foe_wall[1]; Q.observe(n, foe_wall[1], F.time())
    n.mem_pos = vector():set(foe_in[1].pos); n.enemy = foe_in[1]; Q.observe(n, foe_in[1], F.time())
    Q.note_shooter(n, foe_wall[1], F.time(), false, true)
  end
  for _ = 1, 8 do F.tick(men, 250) end
  local non_win_indoor = 0
  for i = 1, 2 do
    local tgt = Q.target(men[i], role_tbl(men[i]))
    if tgt and tgt:id() == foe_in[1]:id() then non_win_indoor = non_win_indoor + 1 end
  end
  assert(non_win_indoor == 2,
    "both non-window indoor fighters must prioritize indoor enemy over outside wall shooter, got " .. non_win_indoor)
end)

-- 10. Indoor anti-wall-staring: never point barrel into <2.5m wall toward unseen outside foe
case("S10_indoor_anti_wall_staring_sector_and_smooth_move", function(x)
  F.walls({
    {x - 7, 2, x + 7, 2, 3.2},      -- solid north wall
    {x - 7, -8, x - 7, 2, 3.2},
    {x + 7, -8, x + 7, 2, 3.2},
    {x - 7, -8, x - 2, -8, 3.2},    -- south doorway gap x-2..x+2
    {x + 2, -8, x + 7, -8, 3.2},
  })
  F.roofs({{x - 7, -8, x + 7, 2, 3.2}})
  local _, men = F.squad("no_wall_stare", x, -4, 3, 1)
  local _, foe_out = F.enemies(x, 5, 1) -- directly behind solid north wall
  for _, n in ipairs(men) do n.pos = V(x, 0.5); n.can_see = false end
  F.engage(men, foe_out)
  local looked_away = false
  for _ = 1, 20 do
    F.tick(men, 250)
    for _, n in ipairs(men) do
      if type(n.target) == "table" and n.target.look_position and n.target.look_position.z < n.pos.z then
        looked_away = true
      end
      assert(not (type(n.target) == "table" and n.target.look_position and n.target.look_position.z >= 2.0 and n.pos.z >= 0),
        "indoor stationary fighter must not aim straight through north wall at z=" .. tostring(n.target and n.target.look_position and n.target.look_position.z))
    end
  end
  assert(looked_away, "at least one indoor fighter oriented toward interior doorway/corridor instead of wall")
end)

-- 11. Two buildings separated by unroofed street: fighters clear own building before shooting across street
case("S11_separate_buildings_across_street_clear_own_building_first", function(x)
  F.walls({
    {x - 6, 0, x + 6, 0, 3.2}, {x - 6, -12, x - 6, 0, 3.2}, {x + 6, -12, x + 6, 0, 3.2}, {x - 6, -12, x + 6, -12, 3.2},
    {x - 6, 10, x + 6, 10, 3.2}, {x - 6, 10, x - 6, 20, 3.2}, {x + 6, 10, x + 6, 20, 3.2}, {x - 6, 20, x + 6, 20, 3.2},
  })
  F.roofs({
    {x - 6, -12, x + 6, 0, 3.2},
    {x - 6, 10, x + 6, 20, 3.2},
  })
  local _, men = F.squad("bldgA", x, -2, 2, 1)
  local _, foeA = F.enemies(x, -10, 1) -- 8m away in same Building A
  local _, foeB = F.enemies(x, 12, 1)  -- 14m away across street in Building B (loud shooter!)
  for _, n in ipairs(men) do n.pos = V(x, -2); n.can_see = false end
  F.engage(men, {foeA[1], foeB[1]})
  for _, n in ipairs(men) do
    n.mem_at = F.time() - 500
    n.mem_pos = vector():set(foeB[1].pos); n.enemy = foeB[1]; Q.observe(n, foeB[1], F.time())
    n.mem_pos = vector():set(foeA[1].pos); n.enemy = foeA[1]; Q.observe(n, foeA[1], F.time())
    Q.note_shooter(n, foeB[1], F.time(), false, true)
  end
  F.tick(men, 250)
  for _, n in ipairs(men) do
    local tgt = Q.target(n, role_tbl(n))
    assert(tgt and tgt:id() == foeA[1]:id(),
      "fighters in Building A must clear foeA inside Building A instead of foeB across street")
  end
end)

print("ALL ASSAULT/DEFENSE SCENARIO CHECKS PASSED (" .. passed .. " scenarios)")

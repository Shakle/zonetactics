-- Round of 2026-11-15 (game log of 2026-11-14, Darkscape): the check of a known enemy place ("sweep") started 90 m
-- from any hostile point right after "attack" and replaced the assault - fighters walked to the enemy one by one and
-- the rest stood leashed to an area they had not reached; a squad that had come to a hostile point never looked for
-- the last defender.
-- Usage: SIM_SMART_COVER=1 luajit sim_sweep.lua gw_squad_combat.script [settings.ltx]; SIM_SWEEP_CASE=name.
assert(os.getenv('SIM_SMART_COVER') == '1')
local base = arg[0]:match('^(.*/)') or ''
dofile(base .. 'sim_dynamics.lua')
local F = assert(GW_COMBAT_FIXTURE)
local M, Q, V = F.M, F.Q, F.vec
local function upvalue(fn, name)
  for i = 1, 200 do local k, v = debug.getupvalue(fn, i); if not k then break end; if k == name then return v end end
  error('missing upvalue ' .. name)
end
local update = upvalue(F.callbacks.npc_on_update, 'update_squad')
local fight = upvalue(update, 'FIGHT')
local selected = os.getenv('SIM_SWEEP_CASE')
-- x stays below 420000: the fixture packs it into a vertex id that must fit 32 bits
local passed, serial = 0, 300000
local restore
local function case(name, fn)
  if selected and selected ~= name then return end
  F.reset(); Q.reset(); F.routes(nil); F.walls({}); F.heights(nil); F.native_rays(false)
  serial = serial + 2000
  fn(serial)
  if restore then restore(); restore = nil end
  passed = passed + 1; print('PASS ' .. name)
end
local function role(n) return M.get_role(n:id()) end
-- A hostile point; settlement = a base-like place where the old rules stay.
local function point(x, z, settlement)
  local id = F.fresh_id()
  local home = {id = id, is_smart = true, owning_faction = 'renegade', position = V(x, z), m_game_vertex_id = 1,
    props = settlement and {combat_settlement = 1} or {}, name = function() return 'point' .. id end}
  F.smarts[id] = home
  return home
end
-- The squad with no enemy in sight, and a defender who is on the map (marked) or not.
local function scene(x, home, squad_z, enemy_z, marked)
  local sq, men = F.squad('sweepers', x, squad_z, 4, 0)
  sq.assigned_target_id, sq.position = home.id, V(x, squad_z)
  for _, n in ipairs(men) do n.enemy, n.can_see = nil, false end
  local target, foes = F.enemies(x, enemy_z, 1)
  target.position, target.m_game_vertex_id, target.smart_id, target.current_action = V(x, enemy_z), 1, home.id, 1
  target.simulation_spot = marked and 'marker' or nil
  SIMBOARD.squads = {[sq.id] = sq, [target.id] = target}
  local old = {level.map_has_object_spot, game_graph, gw_squad_roster}
  level.map_has_object_spot = function(id) return marked and id == target.id and 1 or 0 end
  game_graph = function() return {valid_vertex_id = function(_, id) return id == 1 end,
    vertex = function() return {level_id = function() return 1 end} end} end
  gw_squad_roster = {count = function(s) return #s.members end}
  restore = function() level.map_has_object_spot, game_graph, gw_squad_roster = old[1], old[2], old[3] end
  return sq, men, target, foes
end
local function sweepers(men)
  local n = 0
  for _, m in ipairs(men) do if role(m) == 'sweep' then n = n + 1 end end
  return n
end

-- The log: "attacks" at 109 m, "secures known enemy area" 5 s later, one fighter walks off, three stand.
case('far_from_a_plain_point_the_squad_attacks_instead_of_checking_places', function(x)
  local home = point(x, 100, false)
  local sq, men = scene(x, home, 20, 100, true)
  F.repeat_ticks(men, 6)
  assert(sweepers(men) == 0, 'a marked defender 80 m away is no reason to drop the attack: ' .. sweepers(men) .. ' check places')
  -- the squad has come to the point: now the place is checked
  for i, n in ipairs(men) do n.pos = V(x + i * 2, 62) end
  sq.position = V(x, 62)
  F.repeat_ticks(men, 6)
  assert(sweepers(men) == #men, 'at the point (38 m) the known place is checked by everybody: ' .. sweepers(men))
end)

case('a_settlement_is_still_checked_from_the_edge_of_its_area', function(x)
  local home = point(x, 100, true)
  local _, men = scene(x, home, 20, 100, true)
  F.repeat_ticks(men, 6)
  assert(sweepers(men) == #men, 'a base or settlement keeps the old rule: ' .. sweepers(men))
end)

-- "Не дочистили одного": the squad stands at the point, the last defender sits 50 m away, unseen and unmarked.
case('a_squad_that_has_come_to_a_hostile_point_looks_for_its_garrison', function(x)
  local home = point(x, 0, false)
  local sq, men, _, foes = scene(x, home, 0, 50, false)
  sq.current_action, sq.smart_id, sq.current_target_id = 1, home.id, home.id
  F.repeat_ticks(men, 6)
  assert(sweepers(men) == #men, 'the garrison of a point that is not taken is looked for: ' .. sweepers(men) .. ' of ' .. #men)
  local ran, walked, nearest = false, false, math.huge
  for _ = 1, 30 * 4 do
    F.tick(men, 250)
    for _, n in ipairs(men) do
      local d = n.pos:distance_to(foes[1].pos)
      nearest = math.min(nearest, d)
      if role(n) == 'sweep' and n.state == 'assault' then ran = true end
      if role(n) == 'sweep' and n.state == 'raid' then walked = true end
      assert(not n.enemy and not n.injected, 'the check grants no magical sight')
    end
  end
  print(string.format('  30 s: the nearest fighter is %.0f m from the hidden defender; ran %s, walked %s', nearest,
    tostring(ran), tostring(walked)))
  assert(nearest <= 15, 'they come to where he is: ' .. nearest)
  assert(ran, 'a far place is reached at a run')
end)

case('a_garrison_does_not_get_this_knowledge_about_attackers', function(x)
  -- the same geometry seen from the other side: a squad at its own point and an unmarked, unseen enemy squad
  -- registered at that point (on its way to attack it) 50 m away
  local home = point(x, 0, false)
  local sq, men = scene(x, home, 0, 50, false)
  home.owning_faction = 'csky'
  sq.current_action, sq.smart_id, sq.current_target_id = 1, home.id, home.id
  F.repeat_ticks(men, 6)
  assert(sweepers(men) == 0, 'defenders do not leave their posts for an enemy nobody has seen or marked')
end)

case('a_leash_keeps_fighters_in_the_area_but_lets_them_in', function(x)
  local _, men = F.squad('leash', x, 0, 1, 0)
  local n, center = men[1], V(x, 100)
  local function at(z) return level.vertex_id(V(x, z)) end
  assert(fight.nav.leashed(n, at(50), center), 'inside the leash')
  assert(fight.nav.leashed(n, at(14), center), 'outside it, but 14 m closer to its centre: the way in is open')
  assert(not fight.nav.leashed(n, at(1), center), 'a step that does not bring him closer is not')
  assert(not fight.nav.leashed(n, at(-10), center), 'nor a step away')
  n.pos = V(x, 70)
  assert(not fight.nav.leashed(n, at(30), center), 'from inside nobody leaves')
end)

-- Log 2026-11-16: "attempt to index field 'sweep_seen' (a nil value)" three times in one session. A cancelled sector
-- watch (the player's repeated order, and since 2026-11-15 every sortie against remnants) dropped the table of
-- sightings but kept the mark of the point, and the next sighting at the same point failed in the middle of the
-- squad's decision.
case('a_cancelled_sector_watch_does_not_break_the_next_sighting', function(x)
  local home = point(x, 60, false)
  local sq, men, _, foes = scene(x, home, 30, 62, true)
  for _, n in ipairs(men) do n.can_see = true; n.ammo[1] = 900 end
  F.engage(men, foes)
  F.repeat_ticks(men, 4) -- the defender is seen near the point: the sighting is on record
  M.cancel_sector_watch(sq)
  F.repeat_ticks(men, 4) -- and he is seen again
  local busy = 0
  for _, n in ipairs(men) do if role(n) then busy = busy + 1 end end
  assert(busy >= 1, 'the squad goes on fighting: ' .. busy)
end)

print(passed .. ' sweep/round-20261115 scenarios passed')

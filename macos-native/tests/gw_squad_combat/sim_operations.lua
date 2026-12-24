-- Squads as an organised force (2026-11-10): who joins a fight, how a distant squad closes in, how several squads
-- share one objective, how a squad keeps together. Scenarios follow the game log of 2026-11-09/10 (Predbannik).
-- Usage: SIM_SMART_COVER=1 luajit sim_operations.lua gw_squad_combat.script [settings.ltx]; SIM_OPS_CASE=name.
assert(os.getenv('SIM_SMART_COVER') == '1')
local base = arg[0]:match('^(.*/)') or ''
dofile(base .. 'sim_dynamics.lua')
local F = assert(GW_COMBAT_FIXTURE)
local M, Q, V = F.M, F.Q, F.vec
local selected = os.getenv('SIM_OPS_CASE')
local passed, serial = 0, 300000
local function case(name, fn)
  if selected and selected ~= name then return end
  F.reset(); Q.reset(); F.routes(nil); F.walls({}); if F.water then F.water({}) end; F.path_around(false)
  serial = serial + 2000
  fn(serial); passed = passed + 1; print('PASS ' .. name)
end
local function smart(x, z, owner)
  local id = F.fresh_id()
  F.smarts[id] = {id = id, is_smart = true, owning_faction = owner, position = V(x, z), m_game_vertex_id = 1,
    m_level_vertex_id = (math.floor(x + 0.5) + 5000) * 10000 + (math.floor(z + 0.5) + 5000),
    name = function() return 'point' .. id end}
  return id, F.smarts[id]
end
local function join(...)
  local all = {}
  for _, list in ipairs({...}) do for _, n in ipairs(list) do all[#all + 1] = n end end
  return all
end
local function blind(list) for _, n in ipairs(list) do n.can_see = false end end
local function mean_z(list) local s = 0; for _, n in ipairs(list) do s = s + n.pos.z end; return s / #list end

-- Log 2026-11-10, squad 23432: a reinforcement crossing its own base was pulled into the garrison's fight with an enemy
-- 130 m away and crept toward it in bounds (131 -> 107 m in a minute) instead of marching on.
case('a_passing_squad_is_not_captured_by_a_distant_fight', function(x)
  local home = smart(x, 0, 'csky')
  local far = smart(x - 150, -200, 'csky')
  local A, post = F.squad('garrison', x, 20, 3, 1, home); A.assigned_target_id = home
  local B, march = F.squad('reinforcement', x + 10, -10, 5, 0); B.assigned_target_id = far
  local _, foes = F.enemies(x, 140, 1)
  blind(post); blind(march)
  F.callbacks.npc_on_hit_callback(post[2], 0.1, nil, foes[1], 3)
  local all = join(post, march)
  F.repeat_ticks(all, 3)
  assert(post[1].enemy == foes[1] or M.get_role(post[1]:id()), 'the garrison answers for its own man')
  for _, n in ipairs(march) do
    assert(not n.enemy and not M.get_role(n:id()),
      'a squad on its way is not put into a fight 150 m away because a neighbour was hit')
    assert(M.task_ignores(n, foes[1]), 'the distant shooter is not its task')
  end
  -- the same squad defends itself as before
  F.callbacks.npc_on_hit_callback(march[3], 0.1, nil, foes[1], 3)
  assert(not M.task_ignores(march[1], foes[1]), 'fire at the squad itself makes the shooter its enemy')
end)

-- Log 2026-11-10: bursts fired "in the direction" of the base from 100-150 m (a 41 degree cone) made the shooter an
-- enemy of every squad there; ten squads "fought" blind 100-150 m from the enemy.
case('a_far_burst_is_an_alarm_not_a_fight', function(x)
  local home = smart(x, 0, 'csky')
  local A, post = F.squad('garrison', x, 0, 3, 1, home); A.assigned_target_id = home
  local _, foes = F.enemies(x, 130, 1)
  local e = foes[1]; e.gun_state = 12; e.direction = function() return V(0, -1) end
  blind(post)
  F.callbacks.npc_on_hear_callback(post[1], e:id(), 'WPN_shoot', 130 ^ 2, 1, e.pos)
  F.tick(post, 250)
  assert(not post[1].enemy and M.task_ignores(post[1], e), 'a burst from 130 m does not make the shooter an enemy')
  assert(M.get_role(post[1]:id()) == 'watch', 'the garrison watches the direction of fire')
  -- a near impact from the same shooter is fire at the squad at any range
  F.callbacks.npc_on_hear_callback(post[1], e:id(), 'WPN_hit', 4, 1, post[1].pos)
  assert(not M.task_ignores(post[1], e), 'a round landing next to the fighter is incoming fire')
end)

-- A squad far from the enemy that neither sees him nor is under fire is approaching, not fighting.
case('a_far_blind_squad_closes_in_together', function(x)
  local _, men = F.squad('far', x, 0, 5)
  local _, foes = F.enemies(x, 130, 2); F.engage(men, foes)
  blind(men)
  F.tick(men, 250)
  local moving = 0
  for _, n in ipairs(men) do if M.get_role(n:id()) == 'move' then moving = moving + 1 end end
  assert(moving == #men, 'beyond the working range, unseen and not under fire, everybody moves: ' .. moving .. ' of ' .. #men)
  F.repeat_ticks(men, 15)
  local slowest = math.huge
  for _, n in ipairs(men) do slowest = math.min(slowest, n.pos.z) end
  print(string.format('  after 15 s: mean advance %.1f m, slowest %.1f m', mean_z(men), slowest))
  assert(slowest >= 35, 'nobody is left behind covering blind: slowest advanced ' .. slowest)
end)

-- ...but inside the working range, or under fire, the squad still moves by fire teams.
case('inside_working_range_the_squad_still_bounds_by_teams', function(x)
  local _, men = F.squad('near', x, 0, 5)
  local _, foes = F.enemies(x, 48, 2); F.engage(men, foes) -- 2026-11-15: 48 m (far_march_dist is 50), was 62
  blind(men)
  F.tick(men, 250)
  local moving = 0
  for _, n in ipairs(men) do if M.get_role(n:id()) == 'move' then moving = moving + 1 end end
  assert(moving >= 1 and moving < #men, 'a covering team stays: moving ' .. moving)
  local _, men2 = F.squad('shot_at', x + 300, 0, 5)
  local _, foes2 = F.enemies(x + 300, 130, 2); F.engage(men2, foes2)
  blind(men2)
  F.callbacks.npc_on_hit_callback(men2[1], 0.1, nil, foes2[1], 3)
  F.tick(men2, 250)
  moving = 0
  for _, n in ipairs(men2) do if M.get_role(n:id()) == 'move' then moving = moving + 1 end end
  assert(moving < #men2, 'a squad that has just been hit does not run forward all at once: moving ' .. moving)
end)

-- An impassable area straight ahead (a pond, a fenced block) with a way around: the bound follows the engine path.
case('a_blocked_bound_goes_around', function(x)
  F.water({{x - 60, 14, x + 30, 44}})
  F.routes({x - 80, x + 80, -20, 90})
  local _, men = F.squad('around', x, 0, 4)
  local _, foes = F.enemies(x, 60, 1); F.engage(men, foes)
  blind(men)
  local best = 0
  local past = 0
  for _ = 1, 75 * 4 do
    F.tick(men, 250)
    past = 0
    for _, n in ipairs(men) do
      best = math.max(best, n.pos.z)
      if n.pos.z > 44 then past = past + 1 end
      assert(not (n.pos.x >= x - 60 and n.pos.x <= x + 30 and n.pos.z >= 14.5 and n.pos.z <= 43.5), 'nobody walks into the water')
    end
  end
  print(string.format('  after 75 s: farthest fighter z = %.1f, %d of %d past the water (14 to 44)', best, past, #men))
  assert(best > 44 and past >= 2, 'the squad gets past the obstacle instead of standing at its edge')
end)

-- Log 2026-11-10, fighter 31340: caught by the fight in a basement 6 m below the yard, he "bounded" to his own vertex
-- for the whole battle: every position on the way out was above both him and the enemy.
case('a_fighter_below_the_enemy_may_climb_out', function(x)
  local _, men = F.squad('pit', x, 0, 1)
  local n = men[1]; n.pos.y = -5.8
  local focus = V(x, 90); focus.y = -3.9
  local yard = V(x, 15); yard.y = -1.0
  F.walls({{x - 50, 40, x + 50, 40, 9}, {x - 50, 85, x + 50, 85, 9}})
  assert(Q.same_combat_floor(n, yard, focus, F.time()), 'far from the target the way out of a pit may rise above the enemy')
  local near = V(x, 80); near.y = -1.0
  assert(not Q.same_combat_floor(n, near, focus, F.time() + 100), 'close to the target the floor still matters')
  -- from the enemy's own level neither the cellar nor the roof is allowed, as before
  local _, men2 = F.squad('level', x + 200, 0, 1)
  local m = men2[1]
  local focus2, cellar, roof = V(x + 200, 90), V(x + 200, 15), V(x + 200, 15)
  cellar.y, roof.y = -4, 4
  F.walls({{x + 150, 40, x + 250, 40, 9}})
  assert(not Q.same_combat_floor(m, cellar, focus2, F.time()) and not Q.same_combat_floor(m, roof, focus2, F.time()),
    'a fighter on the enemy level is not sent to a blind cellar or roof')
end)

-- Log 2026-11-09/10: squads sent to one base from the player's side gathered beside each other (lanes 30 m apart) and
-- went in through the same approach; the military base was stormed by one squad at a time.
local function bearing(target, p)
  local dx, dz = p.x - target.x, p.z - target.z
  local m = math.sqrt(dx * dx + dz * dz)
  return dx / m, dz / m
end
local function angle_between(target, p, q)
  local ax, az = bearing(target, p)
  local bx, bz = bearing(target, q)
  return math.deg(math.acos(math.max(-1, math.min(1, ax * bx + az * bz)))), ax * bz - az * bx
end
local function place(men, pos)
  for i, n in ipairs(men) do n.pos = V(pos.x + (i - 1) * 2, pos.z) end
end
case('squads_gather_locally_without_95m_sector_detours', function(x)
  local tid, target = smart(x, 100, 'renegade')
  local garrison = F.enemies(x, 100, 6)
  F.board.smarts[tid] = {squads = {[garrison.id] = true}}
  local squads, men, ap = {}, {}, {}
  for i = 1, 3 do
    squads[i], men[i] = F.squad('side' .. i, x + (i - 2) * 6, -(i - 1) * 3, 3)
    squads[i].assigned_target_id = tid
    place(men[i], V(x + (i - 2) * 6, -(i - 1) * 3))
    men[i][3].pos = V(x + (i - 2) * 6, -(i - 1) * 3 - 30)
  end
  F.board.squads = {[squads[1].id] = squads[1], [squads[2].id] = squads[2], [squads[3].id] = squads[3]}
  for i = 1, 3 do ap[i] = M.approach_commander(squads[i], men[i][1], target) end
  for i = 1, 3 do
    assert(ap[i] and ap[i].phase == 'gather', 'squad ' .. i .. ' gathers locally when lagging')
    assert(not ap[i].sector and not ap[i].flank_vid and not ap[i].lane_vid, 'no lateral sector detour')
    assert(ap[i].pos:distance_to(men[i][1].pos) <= 10, 'gather vertex stays local (<=10m)')
    assert(ap[i].since <= F.time(), 'no +80s travel timer extension')
  end
  for i = 1, 3 do men[i][3].pos = V(ap[i].pos.x, ap[i].pos.z) end
  F.advance(1000)
  for i = 1, 3 do ap[i] = M.approach_commander(squads[i], men[i][1], target) end
  for i = 1, 3 do assert(ap[i].phase == 'advance' and not ap[i].lane_vid, 'squad ' .. i .. ' advances on assembly') end
  F.board.smarts[tid], F.board.squads = nil, nil
end)

case('assembled_squads_skip_gather_and_advance_straight', function(x)
  local tid, target = smart(x, 100, 'renegade')
  local garrison = F.enemies(x, 100, 6)
  F.board.smarts[tid] = {squads = {[garrison.id] = true}}
  local one, men1 = F.squad('alone', x, 0, 3); one.assigned_target_id = tid
  local a = M.approach_commander(one, men1[1], target)
  assert(a and a.phase == 'advance' and not a.lane_vid, 'assembled squad skips gather and advances straight')
  F.board.smarts[tid] = nil
end)

case('neighbouring_points_are_one_objective', function(x)
  local t1, s1 = smart(x, 100, 'renegade')
  local t2, s2 = smart(x + 40, 100, 'renegade')
  local far_id = smart(x + 300, 100, 'renegade')
  local g1, g2 = F.enemies(x, 100, 4), F.enemies(x + 40, 100, 4)
  F.board.smarts[t1], F.board.smarts[t2], F.board.smarts[far_id] = {squads = {[g1.id] = true}}, {squads = {[g2.id] = true}}, {squads = {}}
  local A, ma = F.squad('to_first', x, 0, 4); A.assigned_target_id = t1
  local B, mb = F.squad('to_second', x + 12, -4, 4); B.assigned_target_id = t2
  F.board.squads = {[A.id] = A, [B.id] = B}
  local a = M.approach_commander(A, ma[1], s1)
  local b = M.approach_commander(B, mb[1], s2)
  assert(a and b and a.op ~= nil and a.op == b.op, 'two points 40 m apart are one operation')
  assert(a.members[t1] and a.members[t2] and not a.members[far_id], 'a point 300 m away is not part of it')
  F.board.smarts[t1], F.board.smarts[t2], F.board.smarts[far_id], F.board.squads = nil, nil, nil, nil
end)

-- "Part of the squad stays covering, a small part runs ahead, and the rest keep covering": riflemen who see the enemy
-- from the far line were "working" and never followed the blind ones who had to close in.
local function firing(n) return n.state and n.state:find('fire', 1, true) end
case('a_rifle_with_a_line_follows_the_squad', function(x)
  local _, men = F.squad('organism', x, 0, 4)
  local _, foes = F.enemies(x, 60, 1); F.engage(men, foes)
  for _, n in ipairs(men) do n.ammo[1] = 600 end
  -- two see the enemy from where they stand, two only from 25 m closer
  local see = F.N.see
  for i = 1, 2 do men[i].see = function(self, e) return self.pos.z > 25 and see(self, e) end end
  local spread, shots = 0, 0
  for k = 1, 40 * 4 do
    for _, n in ipairs(men) do
      if firing(n) and n.ammo[1] > 1 then n.ammo[1] = n.ammo[1] - 1; shots = shots + 1 end
    end
    F.tick(men, 250)
    if k > 60 then
      local lo, hi = math.huge, -math.huge
      for _, n in ipairs(men) do lo, hi = math.min(lo, n.pos.z), math.max(hi, n.pos.z) end
      spread = math.max(spread, hi - lo)
    end
  end
  local rear = math.huge
  for _, n in ipairs(men) do rear = math.min(rear, n.pos.z) end
  print(string.format('  after 40 s: rearmost fighter advanced %.1f m, largest depth of the squad after 15 s %.1f m, firing ticks %d',
    rear, spread, shots))
  assert(rear >= 10, 'the riflemen who saw the enemy from the start line follow the squad: rearmost at ' .. rear)
  assert(shots > 60, 'and the squad keeps firing while it closes in')
end)

-- Reinforcements: an attack already in progress is joined immediately without gather or lateral detour.
case('reinforcements_join_straight_without_lateral_detour', function(x)
  local tid, target = smart(x, 100, 'renegade')
  local garrison = F.enemies(x, 100, 6)
  F.board.smarts[tid] = {squads = {[garrison.id] = true}}
  local first, men1 = F.squad('first_in', x, 0, 4); first.assigned_target_id = tid
  F.board.squads = {[first.id] = first}
  local a = M.approach_commander(first, men1[1], target)
  assert(a and a.phase == 'advance')
  for i = 1, 3 do
    local sq, men = F.squad('late' .. i, x + (i - 2) * 5, -6, 4); sq.assigned_target_id = tid
    men[4].pos = V(x + (i - 2) * 5, -35) -- even with straggler, joins immediately
    F.board.squads[sq.id] = sq
    F.advance(1000)
    M.approach_commander(first, men1[1], target)
    local b = M.approach_commander(sq, men[1], target)
    assert(b and b.phase == 'advance' and not b.lane_vid and not b.flank_vid,
      'a reinforcement goes straight in without gathering or lateral flank detour')
  end
  F.board.smarts[tid], F.board.squads = nil, nil
end)

-- Not only at bases: with an overwhelming advantage a squad presses onto any hostile point instead of shooting at it
-- from the far line for ever.
case('overwhelming_force_presses_an_ordinary_point', function(x)
  local tid, target = smart(x, 48, 'renegade')
  target.props = {}
  local sq, men = F.squad('press', x, 0, 6); sq.assigned_target_id = tid
  local _, foes = F.enemies(x, 48, 1); F.engage(men, foes)
  for _, n in ipairs(men) do n.ammo[1] = 600 end
  local best, shots = 0, 0
  for _ = 1, 30 * 4 do
    for _, n in ipairs(men) do if firing(n) and n.ammo[1] > 1 then n.ammo[1] = n.ammo[1] - 1; shots = shots + 1 end end
    F.tick(men, 250)
    for _, n in ipairs(men) do best = math.max(best, n.pos.z) end
  end
  print(string.format('  6 vs 1 at an ordinary point, 30 s: farthest fighter advanced %.1f m, firing ticks %d', best, shots))
  assert(best >= 10, 'the squad closes in on the point')
  assert(shots > 100, 'under its own fire')
end)

-- Defense. Log 2026-11-10: the garrison of the military base "held its posts" for eight minutes seeing nobody while
-- the attackers were 40-60 m away, and opened fire only at point-blank range.
local function fort(x)
  -- a walled yard with the gate off to one side; a low wall (a parapet) outside on the threatened side. Nothing within
  -- 20 m of the garrison's places has a line to the enemy.
  F.walls({{x - 40, 12.3, x + 30, 12.3, 4}, {x + 34, 12.3, x + 60, 12.3, 4}, {x - 25, 28.3, x + 25, 28.3, 1.0}})
  F.routes({x - 50, x + 70, -40, 70})
  local home = smart(x, 0, 'csky')
  local sq, men = F.squad('fort', x, -12, 4, 1, home); sq.assigned_target_id = home
  local _, foes = F.enemies(x, 50, 2); F.engage(men, foes)
  for _, n in ipairs(men) do n.ammo[1] = 600 end
  return men, foes
end
case('blind_defenders_take_cover_with_a_line', function(x)
  local men, foes = fort(x)
  local shots = 0
  for k = 1, 70 * 4 do
    for _, n in ipairs(men) do if firing(n) and n.ammo[1] > 1 then n.ammo[1] = n.ammo[1] - 1; shots = shots + 1 end end
    F.tick(men, 250)
    for _, n in ipairs(men) do
      assert(n.pos:distance_to(V(x, 0)) <= 60.9, 'a defender stays inside his point')
      assert(n.pos.z < 28.3, 'and does not walk out into the open beyond the parapet')
    end
  end
  local behind = 0
  for _, n in ipairs(men) do
    if n.pos.z > 12.3 and n.pos.z < 28.3 and math.abs(n.pos.x - x) <= 27 then behind = behind + 1 end
  end
  print(string.format('  after 70 s: %d of %d defenders in cover on the threatened side, firing ticks %d', behind, #men, shots))
  assert(behind >= 3, 'the garrison mans the cover on the threatened side: ' .. behind)
  assert(shots > 60, 'and meets the attackers with fire')
end)

case('an_unreachable_post_is_not_offered_again', function(x)
  local men = fort(x)
  F.routes(nil) -- no way round the wall: the posts behind it cannot be reached
  local offered, count, done = {}, 0, #F.logs()
  for k = 1, 150 * 4 do
    F.tick(men, 250)
    for i = done + 1, #F.logs() do
      local name, vid = F.logs()[i]:match('(%S+): takes a defensive post toward the threat, vertex (%d+)')
      if name then
        local key = name .. ':' .. vid
        assert(not offered[key] or F.time() - offered[key] >= 55000,
          name .. ' is sent to the same unreachable post again within a minute')
        offered[key] = F.time()
        count = count + 1
      end
    end
    done = #F.logs()
  end
  print(string.format('  150 s behind a closed wall: %d posts offered, none again within a minute', count))
  assert(count >= 1, 'the scenario does offer posts')
end)

-- All-round defense: the far side of the point is not abandoned for the first contact.
case('the_far_side_keeps_watching', function(x)
  F.walls({{x - 40, 0.3, x + 40, 0.3, 4}})
  F.routes({x - 60, x + 60, -70, 70})
  local home = smart(x, 0, 'csky')
  local sq, men = F.squad('round', x, 20, 5, 1, home); sq.assigned_target_id = home
  men[4].pos, men[5].pos = V(x - 6, -25), V(x + 6, -25)
  local _, north = F.enemies(x, 60, 2); F.engage(men, north)
  for _, n in ipairs(men) do n.ammo[1] = 600 end
  F.repeat_ticks(men, 25)
  local guard
  for i = 4, 5 do if men[i].pos.z < -12 then guard = men[i] end end
  assert(guard, 'one of the two fighters on the far side stays there')
  assert(men[4].pos.z > -12 or men[5].pos.z > -12, 'the other one joins the threatened side: the guard is a third of the squad at most')
  local look = guard.target and guard.target.look_position
  assert(look and look.z < guard.pos.z - 5, 'the guard looks out of the point, not through it')
  local _, south = F.enemies(x, -60, 1)
  guard.enemy, guard.mem_at, guard.mem_pos = south[1], F.time(), V(x, -60)
  local answered = false
  for _ = 1, 16 do
    if firing(guard) and guard.ammo[1] > 1 then guard.ammo[1] = guard.ammo[1] - 1 end
    F.tick(men, 250)
    if firing(guard) and guard.target.look_object and guard.target.look_object:id() == south[1]:id() then answered = true end
  end
  assert(answered, 'and meets an enemy coming from his side')
end)

-- Game log 2026-11-11 (the military base on a plateau with one road and one gate from the player's side): twelve
-- squads of five went up that road one after another over 15 minutes and were worn down one by one.
-- 1. A squad sent to a far point of a base entered the area of its near point before any gathering started.
case('the_approach_is_counted_from_the_nearest_point_of_the_base', function(x)
  local near_id = smart(x, 45, 'renegade')
  local far_id, far = smart(x, 100, 'renegade')
  local g1, g2 = F.enemies(x, 45, 4), F.enemies(x, 100, 4)
  F.board.smarts[near_id], F.board.smarts[far_id] = {squads = {[g1.id] = true}}, {squads = {[g2.id] = true}}
  local sq, men = F.squad('to_the_far_point', x, -80, 4); sq.assigned_target_id = far_id
  F.board.squads = {[sq.id] = sq}
  place(men, V(x, -80))
  assert(M.approach_commander(sq, men[1], far) == nil, '125 m from the near point: still on the march')
  place(men, V(x, -50))
  men[4].pos = V(x, -80) -- lagging straggler triggers local gather at complex boundary
  local a = M.approach_commander(sq, men[1], far)
  assert(a and a.phase == 'gather', '95 m from the near point (150 m from its own target) with straggler the squad gathers')
  F.board.smarts[near_id], F.board.smarts[far_id], F.board.squads = nil, nil, nil
end)

-- 2. Wave hold removed: second squad joins attacking ally immediately without 40s wave wait.
case('second_squad_joins_attack_without_wave_hold', function(x)
  local tid, target = smart(x, 100, 'renegade')
  local garrison = F.enemies(x, 100, 12)
  F.board.smarts[tid] = {squads = {[garrison.id] = true}}
  local A, ma = F.squad('first_in', x, 0, 3); A.assigned_target_id = tid
  local B, mb = F.squad('second', x + 8, -2, 4); B.assigned_target_id = tid
  mb[4].pos = V(x + 8, -30)
  local C, mc = F.squad('third', x - 8, -200, 5); C.assigned_target_id = tid
  F.board.squads = {[A.id] = A, [B.id] = B, [C.id] = C}
  local a = M.approach_commander(A, ma[1], target)
  assert(a and a.phase == 'advance')
  M.approach_commander(A, ma[1], target)
  local b = M.approach_commander(B, mb[1], target)
  assert(b and b.phase == 'advance' and not b.wave_until, 'second squad joins attacking friend immediately without wave hold')
  F.board.smarts[tid], F.board.squads = nil, nil
end)

-- 3. The entrance: a corridor 4 m wide and 12 m long behind a gate. Whoever got a line to the enemy inside it stopped
-- there to shoot - on the one line every defender fires along, and in the way of his own squad.
local function entrance(x, name, n, objective)
  -- the walls lie between the cells of the fixture's 1 m grid: a cell exactly on a wall line is a trap of the fixture
  F.walls({{x - 60, 20.3, x + 27.7, 20.3, 4}, {x + 32.3, 20.3, x + 90, 20.3, 4},
    {x + 27.7, 20.3, x + 27.7, 32.3, 4}, {x + 32.3, 20.3, x + 32.3, 32.3, 4}})
  F.routes({x - 70, x + 100, -20, 90})
  F.native_rays(true)
  local sq, men = F.squad(name, x, 0, n)
  if objective then
    local tid, target = smart(x + 30, 70, 'renegade')
    target.props = {}
    sq.assigned_target_id = tid
  end
  local _, foes = F.enemies(x + 30, 70, 1); F.engage(men, foes)
  for _, m in ipairs(men) do m.ammo[1] = 600 end
  return men
end
local function corridor_run(x, men, seconds)
  local inside_idle, through, last = 0, {}, {}
  for k = 1, seconds * 4 do
    F.tick(men, 250)
    for i, m in ipairs(men) do
      local p = m.pos
      local inside = p.x > x + 27.7 and p.x < x + 32.3 and p.z > 20.3 and p.z < 32.3
      local moved = last[i] and p:distance_to(last[i]) > 0.2
      if inside and not moved and k > 4 then
        inside_idle = inside_idle + 0.25
        if os.getenv('SIM_OPS_WHO') then
          local _, roles = debug.getupvalue(M.get_role, 1)
          local r, st = roles[m:id()] or {}, F.scheme(m).st
          print(string.format('    %.2f s #%d (%.1f, %.1f) %s%s%s%s kind %s at_cover %s', k / 4, i, p.x - x, p.z,
            tostring(r.role), r.objective_push and ' push' or '', r.settled_at and ' settled' or '',
            r.passage and ' in-passage' or '', tostring(st.kind), tostring(st.at_cover)))
        end
      end
      if p.z >= 32.3 then through[i] = true end
      last[i] = vector():set(p)
    end
  end
  local n = 0
  for _ in pairs(through) do n = n + 1 end
  return inside_idle, n
end
-- No objective behind the corridor: whoever has a line through the gate keeps firing from outside; nobody settles inside.
case('nobody_stops_inside_a_narrow_passage', function(x)
  local men = entrance(x, 'corridor', 5)
  local inside_idle, n = corridor_run(x, men, 100)
  print(string.format('  100 s: %d of %d through the corridor, %.1f fighter-seconds standing inside it', n, #men, inside_idle))
  assert(inside_idle <= 8, 'nobody stays in the corridor: ' .. inside_idle .. ' fighter-seconds')
  F.native_rays(false)
end)
-- The hostile point is behind the corridor and the force is overwhelming: the squad goes through, without a stop inside.
case('a_pressing_squad_runs_through_the_passage', function(x)
  local men = entrance(x, 'press_in', 6, true)
  local inside_idle, n = corridor_run(x, men, 100)
  print(string.format('  100 s: %d of %d through the corridor, %.1f fighter-seconds standing inside it', n, #men, inside_idle))
  assert(inside_idle <= 8, 'nobody stays in the corridor: ' .. inside_idle .. ' fighter-seconds')
  assert(n >= 3, 'the squad gets through: ' .. n)
  F.native_rays(false)
end)

-- 4. A ladder. The enemy is on a platform 6 m up; the only way there is one ladder (the cells at x + 30: the foot at
-- z = 29, a rung cell at 30, the head at 31 - 3 m of height per cell, like the AI nodes on the ladders of predban
-- pre_baza2). The face of the platform stops bullets and the eyes below its edge.
local function platform_world(x)
  -- the face lies off the fixture's 0.5 m steps (a wall exactly on one lets a straight walk through - a fixture trap)
  -- (the two short walls are the sides of the ladder: its rung cell has no way off sideways)
  F.walls({{x - 60, 30.4, x + 29.5, 30.4, 6}, {x + 30.5, 30.4, x + 90, 30.4, 6},
    {x + 29.45, 29.45, x + 29.45, 30.4, 6}, {x + 30.55, 29.45, x + 30.55, 30.4, 6}})
  F.routes({x - 40, x + 80, -10, 70})
  F.native_rays(true)
  F.heights(function(px, pz)
    if math.abs(px - (x + 30)) <= 0.5 and pz > 29 and pz < 31 then return (pz - 29) * 3 end
    return pz >= 30.4 and 6 or 0
  end)
end
local function platform(x, name, n, foes_n, start, foe)
  platform_world(x)
  start, foe = start or {30, 0}, foe or {30, 50}
  local sq, men = F.squad(name, x + start[1], start[2], n)
  local tid, target = smart(x + 30, 50, 'renegade')
  target.props = {}
  target.position.y = 6
  sq.assigned_target_id = tid
  local _, foes = F.enemies(x + foe[1], foe[2], foes_n or 1)
  for _, e in ipairs(foes) do e.pos.y = 6 end
  F.engage(men, foes)
  for _, m in ipairs(men) do m.ammo[1] = 900 end
  return men, foes
end
local function ladder_run(x, men, seconds)
  local on_ladder_idle, crowd, up, last, first_up = 0, 0, {}, {}, nil
  for k = 1, seconds * 4 do
    F.tick(men, 250)
    local on = 0
    for i, m in ipairs(men) do
      local p = m.pos
      local ladder = math.abs(p.x - (x + 30)) <= 0.6 and p.z >= 28.5 and p.z <= 31.5
      local moved = last[i] and p:distance_to(last[i]) > 0.2
      if ladder then on = on + 1 end
      if ladder and not moved and k > 4 then
        on_ladder_idle = on_ladder_idle + 0.25
        if os.getenv('SIM_OPS_WHO') then
          local _, roles = debug.getupvalue(M.get_role, 1)
          local r, st = roles[m:id()] or {}, F.scheme(m).st
          print(string.format('    %.2f s #%d (%.1f, %.1f, y %.1f) %s%s kind %s at_cover %s vid %s', k / 4, i, p.x - x, p.z, p.y,
            tostring(r.role), r.route and ' route' or '', tostring(st.kind), tostring(st.at_cover), tostring(st.vid)))
        end
      end
      if p.y > 5.5 and p.z > 31.5 then up[i] = true; first_up = first_up or k / 4 end
      last[i] = vector():set(p)
    end
    if on > 1 then crowd = crowd + 0.25 end
  end
  local n = 0
  for _ in pairs(up) do n = n + 1 end
  return on_ladder_idle, crowd, n, first_up
end
case('a_squad_takes_a_platform_by_its_ladder', function(x)
  local men = platform(x, 'ladder', 5)
  local idle, crowd, n, first = ladder_run(x, men, 150)
  print(string.format('  150 s: %d of %d on the platform (the first after %s s), %.1f fighter-seconds standing on the ladder, ' ..
    '%.1f s with more than one fighter on it', n, #men, tostring(first), idle, crowd))
  assert(n >= 3, 'the squad gets up the ladder: ' .. n)
  assert(idle <= 6, 'nobody stands on the ladder or at its ends: ' .. idle .. ' fighter-seconds')
  assert(crowd <= 5, 'one at a time on the ladder: ' .. crowd .. ' s with more')
  F.native_rays(false)
end)
-- The enemy is on the level above, a few metres away through the edge of the platform: by the straight line he is
-- "at arm's length" (9 m), by the way there - 20 m along the face to the ladder, up it and 20 m back - he is not.
-- The squad must go for the ladder, not stand under him.
case('an_enemy_on_the_storey_above_is_reached_by_the_ladder', function(x)
  local men = platform(x, 'under', 4, 1, {8, 26}, {8, 34})
  local idle, crowd, n, first = ladder_run(x, men, 90)
  print(string.format('  90 s: %d of %d on the platform (the first after %s s), %.1f fighter-seconds standing on the ladder',
    n, #men, tostring(first), idle))
  assert(n >= 2, 'the squad under the platform goes up to the enemy: ' .. n)
  assert(first and first <= 45, 'without a long wait under him: ' .. tostring(first))
  F.native_rays(false)
end)
-- The enemy stands 4 m from the head of the ladder and is not seen from below: whoever climbs is "in close combat"
-- with him before he is off the ladder. He is not handed to the engine's own combat on the ladder (and left standing
-- on it): he gets off first.
case('nobody_is_left_on_a_ladder_in_close_combat', function(x)
  local men = platform(x, 'head', 4, 1, {30, 25}, {30, 35})
  blind(men)
  local idle, crowd, n, first = ladder_run(x, men, 90)
  print(string.format('  90 s: %d of %d on the platform, %.1f fighter-seconds standing on the ladder, %.1f s with more than one on it',
    n, #men, idle, crowd))
  assert(n >= 2, 'the squad goes up: ' .. n)
  assert(idle <= 8, 'nobody stays on the ladder: ' .. idle .. ' fighter-seconds')
  F.native_rays(false)
end)
-- The garrison is on the platform, the enemy is below and out of sight. The only place he can come from is the head
-- of the ladder: up to two defenders take posts 5-12 m from it with a clear line to it and watch it; the rest do not
-- all gather there.
case('defenders_hold_the_head_of_the_ladder', function(x)
  platform_world(x)
  local home, point = smart(x + 30, 45, 'csky')
  point.position.y = 6
  local sq, men = F.squad('garrison_up', x + 30, 48, 5, 1, home)
  sq.assigned_target_id = home
  for _, m in ipairs(men) do m.pos.y = 6; m.ammo[1] = 900 end
  local _, foes = F.enemies(x + 30, 8, 2)
  F.engage(men, foes)
  blind(men)
  local head = V(x + 30, 31); head.y = 6
  local _, roles = debug.getupvalue(M.get_role, 1)
  local holders, watching
  for k = 1, 40 * 4 do
    F.tick(men, 250)
    holders, watching = 0, 0
    for _, m in ipairs(men) do
      local r = roles[m:id()]
      local d = m.pos:distance_to(head)
      if r and r.ladder_hold then
        holders = holders + 1
        local settled = m.pos:distance_to(utils.level_vertex_position(r.anchor)) < 3
        if settled and d >= 4 and d <= 13.5 and m.pos.y > 5.5 and r.rear_look and r.rear_look:distance_to(head) < 1.5 then
          watching = watching + 1
        end
        if os.getenv('SIM_OPS_WHO') and k == 160 then
          local a = utils.level_vertex_position(r.anchor)
          print(string.format('    holder at (%.1f, %.1f), post (%.1f, %.1f), %.1f m from the head, state %s', m.pos.x - x, m.pos.z,
            a.x - x, a.z, d, tostring(m.state)))
        end
      end
    end
    assert(holders <= 2, 'not more than two defenders per ladder: ' .. holders)
  end
  print(string.format('  40 s: %d defenders hold the ladder, %d of them at their posts watching its head', holders, watching))
  assert(holders >= 1 and watching >= 1, 'somebody holds the head of the ladder')
  for _, m in ipairs(men) do
    local onladder = math.abs(m.pos.x - (x + 30)) <= 0.6 and m.pos.z >= 28.5 and m.pos.z <= 31.5
    assert(not onladder, 'nobody stands on the ladder itself')
  end
  F.native_rays(false)
end)

print('ALL OPERATION CHECKS PASSED (' .. passed .. ' cases)')

-- Round of 2026-11-14 (game log of 2026-11-13, Predbannik): wounded enemies left alive behind the attack, a narrow
-- staircase blocked by fighters standing on it, a second squad that walks around while its neighbour fights.
-- Usage: SIM_SMART_COVER=1 luajit sim_finish.lua gw_squad_combat.script [settings.ltx]; SIM_FIN_CASE=name.
assert(os.getenv('SIM_SMART_COVER') == '1')
local base = arg[0]:match('^(.*/)') or ''
dofile(base .. 'sim_dynamics.lua')
local F = assert(GW_COMBAT_FIXTURE)
local M, Q, V = F.M, F.Q, F.vec
local selected = os.getenv('SIM_FIN_CASE')
-- x stays below 420000: the fixture packs it into a vertex id that must fit 32 bits
local passed, serial = 0, 200000
local function case(name, fn)
  if selected and selected ~= name then return end
  F.reset(); Q.reset(); F.routes(nil); F.walls({}); if F.water then F.water({}) end; F.path_around(false)
  F.heights(nil); F.native_rays(false)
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
local function firing(n) return not n.dead and n.state and n.state:find('fire', 1, true) and n.ammo[1] > 0 end
local function role(n) return M.get_role(n:id()) end
-- A lying wounded man: one more second of fire aimed at him (the object or the place where he lies) kills him.
local function fall(victim, by)
  F.callbacks.npc_on_hit_callback(victim, 0.5, nil, by, 3)
  victim.health, victim.lying, victim.enemy = 0.1, true, nil
end
local function aimed_at(n, victim)
  local t = n.target
  if not (firing(n) and t) then return false end
  if t.look_object then return rawequal(t.look_object, victim) end
  return t.look_position ~= nil and math.abs(t.look_position.x - victim.pos.x) < 1 and
    math.abs(t.look_position.z - victim.pos.z) < 1
end
local function run(all, men, victim, seconds, each)
  local hits, killed_at, walked = 0, nil, {}
  for k = 1, seconds * 4 do
    F.tick(all, 250)
    for _, n in ipairs(men) do
      if not victim.dead and aimed_at(n, victim) then hits = hits + 1 end
      if role(n) == 'finish' then walked[n:id()] = true end
    end
    if hits >= 4 and not victim.dead then victim.dead = true; killed_at = k / 4 end
    if each then each(k / 4) end
  end
  local finishers = 0
  for _ in pairs(walked) do finishers = finishers + 1 end
  return killed_at, finishers
end

-- Log 2026-11-13: sim_default_military_255842 fell 38 m from the squad that "took" him, lay 96 s in its sight while it
-- fought his friends, healed and stood up behind the attack. A fighter who does not see a living enemy now shoots
-- the lying one he does see, from where he stands.
case('a_wounded_enemy_in_sight_is_shot_from_the_position', function(x)
  local _, men = F.squad('line', x, 0, 3)
  local _, foes = F.enemies(x, 40, 2)
  local hidden, victim = foes[1], foes[2]
  hidden.pos = V(x + 12, 46); victim.pos = V(x - 4, 22)
  -- the living enemy stands behind a wall: known, not seen
  F.walls({{x + 4, 42, x + 20, 42, 3}})
  for _, n in ipairs(men) do n.enemy = hidden; n.mem_at = F.time(); n.mem_pos = vector():set(hidden.pos); n.ammo[1] = 900 end
  fall(victim, men[1])
  local all = join(men, {victim})
  local killed_at = run(all, men, victim, 20)
  print(string.format('  the lying enemy in sight is dead after %s s', tostring(killed_at)))
  assert(killed_at and killed_at <= 12, 'a wounded enemy in plain sight is finished while the squad fights on: ' .. tostring(killed_at))
  F.repeat_ticks(all, 3)
  local busy = 0
  for _, n in ipairs(men) do if role(n) and role(n) ~= 'finish' then busy = busy + 1 end end
  assert(busy >= 2, 'the squad goes on with its living enemy: ' .. busy)
end)

-- The same man is no target while the fighter sees a living enemy: the firefight comes first.
case('a_living_enemy_in_sight_comes_first', function(x)
  local _, men = F.squad('busy', x, 0, 3)
  local _, foes = F.enemies(x, 40, 2)
  local live, victim = foes[1], foes[2]
  live.pos = V(x + 6, 42); victim.pos = V(x - 4, 22)
  for _, n in ipairs(men) do n.enemy = live; n.mem_at = F.time(); n.mem_pos = vector():set(live.pos); n.ammo[1] = 900 end
  fall(victim, men[1])
  local all = join(men, {victim})
  local at_victim, at_live = 0, 0
  for _ = 1, 40 do
    F.tick(all, 250)
    for _, n in ipairs(men) do
      if aimed_at(n, victim) then at_victim = at_victim + 1 end
      if firing(n) and n.target and n.target.look_object and rawequal(n.target.look_object, live) then at_live = at_live + 1 end
    end
  end
  print(string.format('  10 s: %d fire samples at the living enemy, %d at the lying one', at_live, at_victim))
  assert(at_live >= 6, 'the squad fires at the enemy it sees: ' .. at_live)
  assert(at_victim == 0, 'nobody turns away from a living enemy in sight: ' .. at_victim)
end)

-- Log 2026-11-13, the last point: the only defender left was lying wounded in the bushes; the squad took off its
-- roles, watched the sector for 40 s and went nowhere until the player sent it at him. One fighter now walks up and
-- finishes him (up close he fires into the bush without seeing him); the others keep watching.
case('the_last_wounded_enemy_out_of_sight_is_finished_by_one_fighter', function(x)
  F.native_rays(true)
  local _, men = F.squad('clear', x, 0, 4)
  local _, foes = F.enemies(x, 34, 1)
  local victim = foes[1]
  -- a thicket: bullets pass, eyes do not
  F.walls({{x - 6, 30, x + 6, 30, 2.5, 'reed'}, {x - 6, 38, x + 6, 38, 2.5, 'reed'},
    {x - 6, 30, x - 6, 38, 2.5, 'reed'}, {x + 6, 30, x + 6, 38, 2.5, 'reed'}})
  for _, n in ipairs(men) do n.can_see = false; n.ammo[1] = 900 end
  fall(victim, men[2])
  local all = join(men, {victim})
  local nearest = math.huge
  local killed_at, finishers = run(all, men, victim, 60, function()
    for _, n in ipairs(men) do nearest = math.min(nearest, n.pos:distance_to(victim.pos)) end
  end)
  print(string.format('  the wounded enemy in the thicket is dead after %s s; %d fighter(s) went for him, closest %.1f m',
    tostring(killed_at), finishers, nearest))
  assert(killed_at and killed_at <= 45, 'the last wounded enemy is found and finished: ' .. tostring(killed_at))
  assert(finishers == 1, 'one fighter per wounded enemy, the others hold: ' .. finishers)
  F.repeat_ticks(all, 3)
  for _, n in ipairs(men) do assert(role(n) ~= 'finish', 'the job is over with him') end
end)

-- A wounded friend of the squad, a wounded enemy too far away and the player's hostage are left alone.
case('only_a_known_enemy_within_reach_is_finished', function(x)
  local _, men = F.squad('calm', x, 0, 3)
  local _, foes = F.enemies(x, 150, 1)
  local far = foes[1]
  for _, n in ipairs(men) do n.can_see = false; n.ammo[1] = 900 end
  fall(far, men[1])
  fall(men[3], far)
  local all = join(men, {far})
  local _, finishers = run(all, men, far, 20)
  assert(finishers == 0 and not far.dead, 'a wounded enemy 150 m away is nobody\'s job: ' .. finishers)
  -- an enemy nobody hit and nobody saw lying is not known
  local _, more = F.enemies(x, 30, 1)
  more[1].health, more[1].lying = 0.1, true
  local _, again = run(join(men, more), men, more[1], 10)
  assert(again == 0, 'an unknown wounded enemy is not walked to: ' .. again)
end)

-- Log 2026-11-15, "Lesnaya polyana": a squad on its way fought an enemy squad 80-110 m short of its destination,
-- shot a man 27 m from the nearest fighter, and went on; he lay 91 s, healed and stood up ("не добили раненого в
-- отряде, с которым воевали, ушли"). A wounded enemy outside the area of the destination belonged to nobody
-- (wounded_taken) unless he lay within finish_march_dist (25 m). The men the squad itself fought are its own.
case('a_wounded_enemy_from_the_own_fight_of_a_marching_squad_is_finished', function(x)
  F.native_rays(true)
  local tid = smart(x, 300, 'renegade') -- the destination: the fight is far outside its duty zone
  local squad, men = F.squad('marches', x, 0, 4)
  squad.assigned_target_id, squad.current_action = tid, 0
  local _, foes = F.enemies(x, 42, 1)
  local victim = foes[1]
  for _, n in ipairs(men) do n.ammo[1] = 900 end
  F.engage(men, foes)
  F.repeat_ticks(join(men, foes), 2) -- the squad sees the man it fights
  fall(victim, men[2])
  -- he lies in the grass: bullets pass, eyes do not
  F.walls({{x - 6, 38, x + 6, 38, 2.5, 'reed'}, {x - 6, 46, x + 6, 46, 2.5, 'reed'},
    {x - 6, 38, x - 6, 46, 2.5, 'reed'}, {x + 6, 38, x + 6, 46, 2.5, 'reed'}})
  local gap = math.huge
  for _, n in ipairs(men) do n.enemy = nil; n.can_see = false; gap = math.min(gap, n.pos:distance_to(victim.pos)) end
  assert(gap > 25, 'the scenario needs him farther than finish_march_dist: ' .. gap)
  local all = join(men, {victim})
  local killed_at, finishers = run(all, men, victim, 60)
  print(string.format('  the man shot %.0f m away on the march is dead after %s s; %d fighter(s) went for him', gap,
    tostring(killed_at), finishers))
  assert(killed_at and killed_at <= 45, 'the squad finishes the man it shot before it goes on: ' .. tostring(killed_at))
  assert(finishers == 1, 'one fighter goes, the others do not crowd: ' .. finishers)
end)

-- Log 2026-11-15: dozens of "hits an enemy without a squad role (none): ... controllable false, scheme camper". A
-- fighter on a sentry or sniper post of the point (camper job) fights by his own scheme and is not a squad fighter;
-- while the enemy was only his target the squad counted as out of combat ("roles off, 0 fighters") and the others
-- stood by ("мастер с прицелом стрелял по одному, остальные не помогли").
case('the_fight_of_a_sentry_on_his_post_is_the_fight_of_his_squad', function(x)
  F.native_rays(true)
  local _, men = F.squad('guards', x, 0, 4)
  local _, foes = F.enemies(x, 45, 1)
  local sentry = men[1]
  db.storage[sentry:id()].active_scheme = 'camper'
  for _, n in ipairs(men) do n.ammo[1] = 900 end
  foes[1].ammo[1] = 0 -- he is seen, he does not shoot: nobody is under fire
  F.engage({sentry}, foes)
  -- the others have no target of their own, and the engine does not give them one on a friend's word
  for i = 2, #men do
    men[i].enemy, men[i].can_see = nil, false
    men[i].make_object_visible_somewhen = function() end
  end
  local all = join(men, foes)
  local fighting = {}
  for _ = 1, 40 do
    F.tick(all, 250)
    for i = 2, #men do
      local r = role(men[i])
      if r and r ~= 'watch' and r ~= 'sweep' and r ~= 'finish' then fighting[i] = r end
    end
  end
  local joined = 0
  for _ in pairs(fighting) do joined = joined + 1 end
  print(string.format('  %d of 3 free fighters joined the fight of the sentry; his own role: %s', joined, tostring(role(sentry))))
  assert(joined >= 2, 'the free fighters of the squad fight the enemy of their sentry: ' .. joined)
  assert(role(sentry) == nil, 'the sentry himself stays on his post, under his own scheme')
  db.storage[sentry:id()].active_scheme = nil
end)

local function vpos(vid) return V(math.floor(vid / 10000) - 5000, vid % 10000 - 5000) end

-- Log 2026-11-13, "Логово на окраине": the first squad was already fighting the defenders when the second arrived
-- 109 m from the point. It "joined the friends' attack" by a flank place 84 m to the side, walked there for 40 s,
-- and the first squad went from five fighters to two. One squad fighting alone is now helped by the straight way:
-- the newcomer heads for the place where the friends' enemy is.
case('a_second_squad_goes_to_the_fight_of_the_first', function(x)
  local tid, target = smart(x, 100, 'renegade')
  local garrison, foes = F.enemies(x - 55, 70, 3)
  F.board.smarts[tid] = {squads = {[garrison.id] = true}}
  local first, men1 = F.squad('fights', x - 80, 40, 5); first.assigned_target_id = tid
  local second, men2 = F.squad('arrives', x + 85, 45, 5); second.assigned_target_id = tid
  F.board.squads = {[first.id] = first, [second.id] = second}
  F.engage(men1, foes)
  for _, n in ipairs(men1) do n.ammo[1] = 900 end
  F.repeat_ticks(men1, 2)
  local a
  for _ = 1, 16 do
    F.tick(men1, 250)
    a = M.approach_commander(second, men2[1], target)
  end
  assert(a and a.phase == 'advance', 'the newcomer does not gather while its friends fight: ' .. tostring(a and a.phase))
  assert(a.help_vid, 'it has a help_vid waypoint')
  assert(not a.lane_vid, 'lane_vid is not populated')
  local way = vpos(a.help_vid)
  local fight = V(x - 55, 70)
  print(string.format('  the newcomer heads for a place %.0f m from the friends\' enemy, %.0f m from its own start; crouching %s',
    way:distance_to(fight), way:distance_to(men2[1].pos), tostring(a.crouch)))
  assert(way:distance_to(fight) <= 15, 'the waypoint is the friends\' fight, not a flank place: ' .. way:distance_to(fight))
  assert(not a.crouch, 'and it runs there')
  -- the friends' fight is over: back to the ordinary way to the point
  for _, e in ipairs(foes) do e.dead = true end
  for _, n in ipairs(men1) do n.enemy = nil end
  F.advance(8000)
  for _ = 1, 12 do F.advance(250); a = M.approach_commander(second, men2[1], target) end
  assert(not a.help_vid, 'no fight to go to any more')
  F.board.smarts[tid], F.board.squads = nil, nil
end)

-- "Отряды отлично подошли с двух сторон, один вступил в бой, а второй ждёт со стороны своего сектора": the squad
-- attacked at its own gathering place fights 110-115 m from the point - a few metres outside the distance that
-- counted as "at the target", so its neighbour kept waiting for the common start.
case('a_squad_attacked_at_its_gathering_place_is_not_left_alone', function(x)
  local tid, target = smart(x, 100, 'renegade')
  local garrison, foes = F.enemies(x, 42, 3)
  F.board.smarts[tid] = {squads = {[garrison.id] = true}}
  local first, men1 = F.squad('caught', x, -14, 5); first.assigned_target_id = tid
  local second, men2 = F.squad('waits', x + 88, 40, 5); second.assigned_target_id = tid
  F.board.squads = {[first.id] = first, [second.id] = second}
  local b = M.approach_commander(second, men2[1], target)
  assert(b and b.phase == 'gather', 'the second squad gathers on its own side')
  F.engage(men1, foes)
  for _, n in ipairs(men1) do n.ammo[1] = 900 end
  local went
  for k = 1, 40 do
    F.tick(men1, 250)
    b = M.approach_commander(second, men2[1], target)
    if b.phase == 'advance' and not went then went = k / 4 end
  end
  print(string.format('  the neighbour leaves its gathering place after %s s; waypoint %s', tostring(went),
    b.lane_vid and string.format('%.0f m from the friends\' enemy', vpos(b.lane_vid):distance_to(V(x, 42))) or 'none'))
  assert(went and went <= 5, 'the neighbour goes at once when its friends are attacked: ' .. tostring(went))
  assert(b.help_vid and vpos(b.help_vid):distance_to(V(x, 42)) <= 15, 'and it goes to their fight')
  F.board.smarts[tid], F.board.squads = nil, nil
end)

-- Log 2026-11-13, the wooden staircase from pre_sim_6 up to the village: one column of nav cells (31 cells, 0.3-0.5 m
-- of rise per cell, nothing beside them). Fighters were given posts on it ("hold position 937494 (blind)"), stood
-- there under fire and closed the only way up for everybody behind them. The fixture: 21 cells rising 0.5 m each from
-- the ground to a plateau 10 m up, a rail on both sides (no way off sideways), a cliff face everywhere else.
local function stair_world(x)
  -- the left rail is at -0.6, the right one at +0.4: the fixture rounds a half step toward +x (x - 0.5 is cell x)
  local walls = {{x - 60, 40.4, x - 0.6, 40.4, 13}, {x + 0.4, 40.4, x + 60, 40.4, 13}}
  for z = 20, 40 do
    local top = (z - 20) * 0.5 + 0.3
    walls[#walls + 1] = {x - 0.6, z - 0.4, x - 0.6, z + 0.6, top}
    walls[#walls + 1] = {x + 0.4, z - 0.4, x + 0.4, z + 0.6, top}
  end
  F.walls(walls); F.routes({x - 40, x + 40, -10, 75}); F.native_rays(true)
  F.heights(function(px, pz)
    if pz > 40.4 then return 10 end
    if math.abs(px - x) <= 0.5 and pz >= 20 then return (pz - 20) * 0.5 end
    return 0
  end)
end
local function stair_run(x, men, seconds)
  local idle, up, last, first_up = 0, {}, {}, nil
  for k = 1, seconds * 4 do
    F.tick(men, 250)
    for i, m in ipairs(men) do
      local p = m.pos
      -- the staircase and the cells at its two ends
      local on = math.abs(p.x - x) <= 0.6 and p.z >= 18.6 and p.z <= 41.4
      -- standing = no movement at all: on a slope the fixture's walker finishes every cell with a 0.1 m step
      if on and last[i] and p:distance_to(last[i]) <= 0.05 and k > 4 then
        idle = idle + 0.25
        if os.getenv('SIM_FIN_WHO') then
          local _, roles = debug.getupvalue(M.get_role, 1)
          local r, st = roles[m:id()] or {}, F.scheme(m).st
          print(string.format('    %.2f s #%d (%.1f, %.1f, y %.1f) %s%s kind %s at_cover %s vid %s state %s dest %s', k / 4, i, p.x - x, p.z, p.y,
            tostring(r.role), r.route and ' route' or '', tostring(st.kind), tostring(st.at_cover), tostring(st.vid),
            tostring(m.state), tostring(m.dest)))
        end
      end
      if p.z > 40.5 then up[i] = true; first_up = first_up or k / 4 end
      last[i] = vector():set(p)
    end
  end
  local n = 0
  for _ in pairs(up) do n = n + 1 end
  return idle, n, first_up
end
local function stair_squad(x, name, n, start_z)
  stair_world(x)
  local sq, men = F.squad(name, x, start_z or 8, n)
  local tid, target = smart(x, 55, 'renegade')
  target.props = {}
  target.position.y = 10
  sq.assigned_target_id = tid
  local _, foes = F.enemies(x, 56, 2)
  foes[1].pos, foes[2].pos = V(x - 7, 56), V(x + 7, 56)
  for _, e in ipairs(foes) do e.pos.y = 10 end
  F.engage(men, foes)
  for _, m in ipairs(men) do m.ammo[1] = 900 end
  return men, foes, sq
end
case('nobody_stands_on_a_narrow_staircase', function(x)
  local men = stair_squad(x, 'stairs', 5)
  local cell = (math.floor(x + 0.5) + 5000) * 10000 + (30 + 5000)
  local idle, n, first = stair_run(x, men, 150)
  print(string.format('  150 s: %d of %d up the staircase (the first after %s s), %.1f fighter-seconds standing on it',
    n, #men, tostring(first), idle))
  -- how many climb depends on the firefight (the fixture's enemies do not die; whoever gets a line from below
  -- stays there and fires): the way up must be used and must stay free
  assert(n >= 1, 'the squad uses the staircase: ' .. n)
  assert(idle <= 12, 'nobody stands on the staircase: ' .. idle .. ' fighter-seconds')
  local _, roles = debug.getupvalue(M.get_role, 1)
  for _, m in ipairs(men) do
    local r = roles[m:id()]
    assert(not (r and r.anchor == cell), 'no post on a cell of the staircase')
  end
end)
-- The enemy stands at the very head of the staircase: whoever climbs is in close combat before he is off it.
case('a_fight_at_the_head_of_the_staircase_does_not_block_it', function(x)
  local men, foes = stair_squad(x, 'head', 4, 14)
  foes[1].pos, foes[2].pos = V(x - 3, 45), V(x + 3, 46)
  for _, e in ipairs(foes) do e.pos.y = 10 end
  for _, m in ipairs(men) do m.can_see = false end
  local idle, n = stair_run(x, men, 100)
  print(string.format('  100 s: %d of %d up, %.1f fighter-seconds standing on the staircase', n, #men, idle))
  assert(n >= 1, 'the squad goes up: ' .. n)
  assert(idle <= 12, 'nobody stays on the staircase: ' .. idle .. ' fighter-seconds')
end)
-- Log 2026-11-16, Dark Valley, the bandit base (val_base_zavod), the stairwell at x 39.9..44.1, z -42.0..-39.9: flights
-- one cell wide and four cells long (0.42-0.58 m per cell), a landing strip one cell wide between them, the next
-- flight back. "Сталкеры не могли по лестнице внутри нормально подняться". The inner cells of a flight rise 1.34 m
-- (the foot and the landing are "wide" cells and were not counted): below narrow_stair_rise, so half of the flights
-- were ordinary cells - "cover position 215302 (blind)" at y 1.4, 2.0, 5.0 - and the landing strip always was.
local function well_world(x)
  local H = 13
  F.walls({
    {x - 60, 19.4, x - 0.6, 19.4, H}, {x + 0.4, 19.4, x + 2.4, 19.4, H}, {x + 3.4, 19.4, x + 60, 19.4, H},
    -- rails: -0.6 on the low side of a cell, +0.4 on its high side (the fixture rounds a half step up into the next cell)
    {x - 0.6, 19.4, x - 0.6, 24.4, H}, {x + 0.4, 19.4, x + 0.4, 23.4, H},     -- flight A
    {x + 0.4, 23.4, x + 2.4, 23.4, H}, {x - 0.6, 24.4, x + 3.4, 24.4, H},     -- landing strip
    {x + 2.4, 19.4, x + 2.4, 23.4, H}, {x + 3.4, 19.4, x + 3.4, 24.4, H},     -- flight B
    {x + 1.4, -30, x + 1.4, 19.4, H}})                                         -- the floor above is beside the ground floor
  F.routes({x - 40, x + 40, -20, 40}); F.native_rays(true)
  F.heights(function(px, pz)
    if pz >= 19.5 then
      if pz >= 23.5 then return 2.25 end
      if px < x + 1.5 then return 0.45 * (pz - 19) end
      return 2.25 + 0.45 * (24 - pz)
    end
    return px > x + 1.4 and 4.5 or 0
  end)
end
local function on_well(p, x)
  return p.z >= 19.5 and p.z <= 24.5 and p.x >= x - 0.6 and p.x <= x + 3.4
end
local function well_squad(x, name, n)
  well_world(x)
  local sq, men = F.squad(name, x - 12, 10, n)
  for _, m in ipairs(men) do assert(m.pos.x < x + 1, 'the squad starts on the ground floor') end
  local tid, target = smart(x + 8, 8, 'renegade')
  target.props = {}
  target.position.y = 4.5
  sq.assigned_target_id = tid
  local _, foes = F.enemies(x + 7, 9, 2)
  foes[1].pos, foes[2].pos = V(x + 6, 12), V(x + 10, 6)
  for _, e in ipairs(foes) do e.pos.y = 4.5 end
  F.engage(men, foes)
  for _, m in ipairs(men) do m.ammo[1] = 900 end
  return men, foes, sq
end
local function well_run(x, men, seconds)
  local idle, up, last, first_up, posts = 0, {}, {}, nil, {}
  local _, roles = debug.getupvalue(M.get_role, 1)
  for k = 1, seconds * 4 do
    F.tick(men, 250)
    for i, m in ipairs(men) do
      local p = m.pos
      if on_well(p, x) and last[i] and p:distance_to(last[i]) <= 0.05 and k > 4 then idle = idle + 0.25 end
      if p.z < 19.5 and p.x > x + 1.5 then up[i] = true; first_up = first_up or k / 4 end
      last[i] = vector():set(p)
      local r = roles[m:id()]
      if r and r.anchor and r.role ~= 'finish' and on_well(V(math.floor(r.anchor / 10000) - 5000, r.anchor % 10000 - 5000), x) then
        posts[r.anchor] = (posts[r.anchor] or 0) + 0.25
        if os.getenv('SIM_FIN_WHO') and posts[r.anchor] % 5 == 0.25 then
          local a = V(math.floor(r.anchor / 10000) - 5000, r.anchor % 10000 - 5000)
          print(string.format('    %.2f s #%d at (%.1f, %.1f, y %.1f): %s anchor (%d, %d)%s%s state %s', k / 4, i, p.x - x, p.z, p.y,
            tostring(r.role), a.x - x, a.z, r.route and ' route' or '', r.ladder_wait and ' ladder_wait' or '', tostring(m.state)))
        end
      end
    end
  end
  local n, post_time = 0, 0
  for _ in pairs(up) do n = n + 1 end
  for _, t in pairs(posts) do post_time = post_time + t end
  return idle, n, first_up, post_time
end
case('a_stairwell_with_a_landing_between_two_flights_is_climbed', function(x)
  local men = well_squad(x, 'well', 5)
  for _, m in ipairs(men) do m.can_see = false end -- the floor above is not seen from below
  local idle, n, first, post_time = well_run(x, men, 150)
  print(string.format('  150 s: %d of %d on the floor above (the first after %s s); %.1f fighter-seconds standing in the stairwell, %.1f s with a post in it',
    n, #men, tostring(first), idle, post_time))
  assert(n >= 2, 'the squad goes up the stairwell: ' .. n)
  assert(first and first <= 60, 'and does not wait at its foot: ' .. tostring(first))
  assert(post_time == 0, 'no post on a flight or on the landing between flights: ' .. post_time .. ' s')
  assert(idle <= 12, 'nobody stands in the stairwell: ' .. idle .. ' fighter-seconds')
end)
-- A flat one-cell passage (a gap between two fences) is not a staircase: a post in it stays a post.
case('a_flat_narrow_passage_is_not_a_staircase', function(x)
  local walls = {}
  for z = 20, 30 do
    walls[#walls + 1] = {x - 0.6, z - 0.4, x - 0.6, z + 0.6, 0.3}
    walls[#walls + 1] = {x + 0.4, z - 0.4, x + 0.4, z + 0.6, 0.3}
  end
  F.walls(walls)
  local _, men = F.squad('flat', x, 0, 1)
  local store = (function()
    for i = 1, 60 do
      local name, value = debug.getupvalue(M.evaluator_squad_combat.evaluate, i)
      if not name then break end
      if name == 'FIGHT' then return value end
    end
  end)()
  assert(store, 'the fixture reaches the module settings')
  local cell = (math.floor(x + 0.5) + 5000) * 10000 + (25 + 5000)
  assert(not store.nav.ladder(cell), 'a level passage one cell wide is an ordinary place')
  stair_world(x + 200)
  local stair = (math.floor(x + 200 + 0.5) + 5000) * 10000 + (25 + 5000)
  local key = store.nav.ladder(stair)
  assert(key, 'the staircase is recognised')
  assert(store.nav.ladders.kind[key] == 'file' and key % 10000 - 5000 == 20, 'its key is the lowest cell: ' .. tostring(key % 10000 - 5000))
  assert(store.nav.ladders.heads[key] % 10000 - 5000 == 40, 'its head is the highest one')
  -- the first cell beyond each end is the way onto it: no post there either; the next ones are ordinary ground
  assert(store.nav.ladder((math.floor(x + 200 + 0.5) + 5000) * 10000 + (41 + 5000)) == key, 'the cell at its head belongs to it')
  assert(store.nav.ladder((math.floor(x + 200 + 0.5) + 5000) * 10000 + (19 + 5000)) == key, 'and the cell at its foot')
  assert(not store.nav.ladder((math.floor(x + 200 + 0.5) + 5000) * 10000 + (42 + 5000)), 'the plateau behind it does not')
  assert(not store.nav.ladder((math.floor(x + 200 + 0.5) + 5000) * 10000 + (18 + 5000)), 'nor the ground in front of it')
end)

print(passed .. ' finish/round-20261114 scenarios passed')

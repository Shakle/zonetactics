-- Regressions for target priority and safe dispersal in the stateful combat fixture.
assert(os.getenv('SIM_SMART_COVER') == '1')
local base = arg[0]:match('^(.*/)') or ''
dofile(base .. 'sim_dynamics.lua')
local F = assert(GW_COMBAT_FIXTURE)
local Q = F.Q
local serial, passed = 0, 0
local function case(name, fn)
  F.reset(); serial = serial + 200
  fn(); passed = passed + 1; print('PASS ' .. name)
end
local function setup(distance)
  local _, men = F.squad('assault', serial, 0, 2, 1)
  local _, foes = F.enemies(serial, distance, 1)
  men[1].pos = F.vec(serial, 0); men[2].pos = F.vec(serial, distance / 2)
  F.engage(men, foes)
  local t = F.time()
  for _, n in ipairs(men) do Q.track(n, t, true) end
  return men, foes[1], t
end
case('blocked visible line requires repositioning', function()
  local men, e, t = setup(20)
  assert(not Q.safe_lane(men[1], e.pos, t))
  assert(Q.needs_advance(men[1], e, e.pos, t), 'a friendly blocks the apparent firing post')
  local anchor = men[1]:level_vertex_id()
  local v = Q.deployment(men[1], e, e.pos, anchor, 'deploy', t)
  local p = utils.level_vertex_position(v)
  assert(v ~= anchor and Q.safe_lane(men[1], e.pos, t, p), 'find a safe line from the candidate')
end)
case('close combat permits a safe lateral step', function()
  local men, e, t = setup(10)
  local anchor = men[1]:level_vertex_id()
  local v = Q.deployment(men[1], e, e.pos, anchor, 'deploy', t)
  local p = utils.level_vertex_position(v)
  assert(v ~= anchor and Q.safe_lane(men[1], e.pos, t, p), 'close range must not reject all lateral positions')
  assert(p:distance_to(e.pos) >= 9.5, 'the step must not charge the enemy')
end)
case('unblocked visible line stays in place', function()
  local men, e, t = setup(20)
  men[2].pos = F.vec(serial + 8, 10)
  local anchor = men[1]:level_vertex_id()
  assert(not Q.needs_advance(men[1], e, e.pos, t))
  assert(Q.deployment(men[1], e, e.pos, anchor, 'deploy', t) == anchor)
end)
case('near visible enemy overrides old distant assignment', function()
  local _, men = F.squad('target', serial, 0, 1, 1)
  local _, foes = F.enemies(serial, 50, 2)
  local n, far, near = men[1], foes[1], foes[2]
  far.pos = F.vec(serial, 50); near.pos = F.vec(serial + 2, 5)
  F.engage(men, {far}); local t = F.time()
  Q.track(n, t, true); Q.observe(n, far, t); Q.observe(n, near, t)
  local chosen = Q.target(n, {target_id = far:id()})
  assert(chosen and chosen:id() == near:id(), 'visible immediate threat supersedes a distant assignment')
end)
case('hidden target live coordinates do not suppress a visible threat', function()
  local _, men = F.squad('memory', serial, 0, 1, 1)
  local _, foes = F.enemies(serial, 50, 2)
  local n, far, near = men[1], foes[1], foes[2]
  far.pos = F.vec(serial, 50); near.pos = F.vec(serial + 2, 5)
  F.engage(men, {far}); local t = F.time()
  Q.track(n, t, true); Q.observe(n, far, t)
  far.pos = F.vec(serial, 1) -- unseen movement must not replace the remembered position
  n.see = function(_, obj) return obj:id() == near:id() end
  Q.observe(n, near, t)
  local chosen = Q.target(n, {target_id = far:id()})
  assert(chosen and chosen:id() == near:id(), 'the hidden target is still known at the last observed distance')
end)
case('no accessible safe line does not force a move', function()
  local men, e, t = setup(10)
  local anchor = men[1]:level_vertex_id()
  men[1].accessible = function(_, vid) return vid == anchor end
  assert(Q.deployment(men[1], e, e.pos, anchor, 'deploy', t) == anchor)
  assert(not Q.safe_lane(men[1], e.pos, t), 'remaining stationary does not make the lane safe')
end)
case('recent fire stops counting as cover when a friend crosses', function()
  local men, e, t = setup(20)
  men[2].pos = F.vec(serial + 1.5, 10)
  Q.order(men[1], e.pos, t); Q.sample(men[1], t, true)
  men[1].ammo[1] = men[1].ammo[1] - 1
  F.advance(150); t = F.time(); Q.sample(men[1], t, true)
  assert(Q.covers(men[1], e, e.pos, t), 'a recent clear shot provides cover')
  men[2].pos = F.vec(serial, 10)
  assert(not Q.covers(men[1], e, e.pos, t), 'a crossing friend immediately interrupts cover')
end)
case('many fighters distribute visible targets', function()
  local _, men = F.squad('mass', serial, 0, 24, 1)
  local _, foes = F.enemies(serial, 55, 3)
  local t, known = F.time(), {}
  for _, e in ipairs(foes) do known[e:id()] = true end
  for _, n in ipairs(men) do
    Q.track(n, t, true)
    for _, e in ipairs(foes) do Q.observe(n, e, t) end
  end
  local assigned, count = Q.assign(men, known, t), {}
  for _, e in ipairs(assigned) do count[e:id()] = (count[e:id()] or 0) + 1 end
  for _, e in ipairs(foes) do assert((count[e:id()] or 0) > 0, 'each visible target receives attention') end
end)
print('ALL ' .. passed .. ' ASSAULT TARGET CHECKS PASSED')

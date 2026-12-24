-- Simplified multi-squad assault against a large garrison (no pair_wait deadlock).
assert(os.getenv('SIM_SMART_COVER') == '1')
local base = arg[0]:match('^(.*/)') or ''
dofile(base .. 'sim_dynamics.lua')
local F = assert(GW_COMBAT_FIXTURE)
local M, V = F.M, F.vec
local passed, serial = 0, 400000
function game_graph()
  return {
    valid_vertex_id = function(_, id) return type(id) == 'number' and id > 0 and id < 3 end,
    vertex = function(_, id) return {level_id = function() return id end} end,
  }
end
local last_report
gw_squad_reports.gather = function(_, _, _, _, reason) last_report = reason end

local function setup(enemy_count, allies)
  F.reset(); F.Q.reset(); serial = serial + 2000
  local id = F.fresh_id()
  local p = {
    id = id, is_smart = true, owning_faction = 'renegade', position = V(serial, 100),
    m_game_vertex_id = 1, m_level_vertex_id = (serial + 5000) * 10000 + 5100,
    name = function() return 'objective' end,
  }
  F.smarts[id] = p
  local enemy = F.enemies(serial, 100, enemy_count)
  enemy.m_game_vertex_id = 1
  F.board.smarts[id] = {squads = {[enemy.id] = true}}
  local squads, men = {}, {}
  for i = 1, allies do
    squads[i], men[i] = F.squad('attack' .. i, serial, -250, 5)
    local s = squads[i]
    s.m_game_vertex_id = 1
    s.current_action = 0
    s.assigned_target_id = id
    s.current_target_id = id
    s.gw_order_target = id
    s.gw_order_at = F.time()
  end
  F.board.squads = {}
  for _, s in ipairs(squads) do F.board.squads[s.id] = s end
  local function place(i, x, z)
    local s = squads[i]
    s.position = V(serial + x, z)
    for n, m in ipairs(men[i]) do m.pos = V(serial + x + (n - 1) * 2, z) end
  end
  local function step(i) return M.approach_commander(squads[i], men[i][1], p) end
  return p, squads, men, place, step
end

local function case(name, f)
  f()
  passed = passed + 1
  print('PASS ' .. name)
end

case('assembled_ordered_squad_never_enters_pair_wait_deadlock', function()
  local p, s, m, place, step = setup(20, 3)
  place(1, 0, 0); place(2, 0, -200); place(3, 20, -210)
  local a = assert(step(1))
  assert(a.phase == 'advance' and not a.pair_wait and not a.pair_route and not a.lane_vid,
    'assembled squad against >=20 defenders advances immediately without pair_wait')
end)

case('lagging_straggler_gathers_locally_then_releases_within_12_to_15s', function()
  local p, s, m, place, step = setup(20, 1)
  place(1, 0, 0)
  m[1][5].pos = V(p.position.x, -40)
  local a = assert(step(1))
  assert(a.phase == 'gather' and not a.pair_wait and a.pos:distance_to(m[1][1].pos) <= 10,
    'lagging member triggers local gather without pair_wait')
  assert(last_report == 'allies', 'reports gather status')
  for _ = 1, 10 do F.advance(1000); a = step(1) end
  assert(a.phase == 'gather', 'still gathers at 10s with stationary straggler')
  F.advance(2000); a = step(1)
  assert(a.phase == 'advance', 'hard cap <= 12s releases stationary straggler')
end)

case('closing_in_straggler_caps_at_15s_unconditionally', function()
  local p, s, m, place, step = setup(20, 1)
  place(1, 0, 0)
  m[1][5].pos = V(p.position.x, -80)
  local a = assert(step(1))
  assert(a.phase == 'gather')
  for t = 1, 14 do
    F.advance(1000)
    m[1][5].pos = V(p.position.x, -80 + t * 3) -- actively closing in (>= 2m/s)
    a = step(1)
    assert(a.phase == 'gather', 'allows up to 15s while actively closing in (t=' .. t .. ')')
  end
  F.advance(1000)
  a = step(1)
  assert(a.phase == 'advance', 'hard cap <= 15s releases even while straggler is closing in')
end)

case('assembled_second_squad_attacks_even_if_other_squad_is_distant_or_off_level', function()
  local p, s, m, place, step = setup(20, 2)
  place(1, 0, 0); place(2, 0, -200); s[2].m_game_vertex_id = 2
  local a = assert(step(1))
  assert(a.phase == 'advance' and not a.pair_wait, 'assembled squad advances immediately')
end)

case('a_gathering_squad_can_defend_itself_and_breaks_gather_immediately', function()
  local p, s, m, place, step = setup(20, 2)
  place(1, 0, 0); place(2, 0, -200)
  m[1][5].pos = V(p.position.x, -40)
  local a = assert(step(1))
  assert(a.phase == 'gather')
  local _, enemies = F.enemies(p.position.x, 10, 1)
  F.engage(m[1], enemies); F.tick(m[1], 250)
  assert(M.get_role(m[1][1]:id()) ~= nil, 'the gathering gate does not suppress real combat')
  a = assert(step(1))
  assert(a.phase == 'advance', 'combat contact immediately exits gather -> advance')
end)

case('single_order_and_small_garrison_keep_immediate_advance', function()
  local p, s, m, place, step = setup(3, 1)
  place(1, 0, 0)
  local a = assert(step(1))
  assert(a.phase == 'advance', 'small assembled squad advances immediately')
end)

print('ALL GATHER PAIR CHECKS PASSED (' .. passed .. ' cases)')

-- Stragglers on the march (2026-11-14): the real xr_reach_task.script soldier and commander branches.
-- "На карте пять, а в отряде меньше, либо кто-то сильно отстал": a fighter behind the squad jogged after the commander
-- at the commander's own speed, and stopped wherever he was when the commander stopped.
-- Usage: luajit sim_march_lag.lua <scripts dir>
local scripts = assert(arg[1], 'scripts directory')
local T = 100000
function time_global() return T end
function class(name)
  local env = getfenv(2); local c = {}; c.__index = c; env[name] = c
  return function(base) setmetatable(c, {__index = base}); return c end
end
property_evaluator = {}
action_base = {execute = function() end, finalize = function() end, initialize = function() end}
function printf() end
local V = {}
V.__index = V
function vector() return setmetatable({x = 0, y = 0, z = 0}, V) end
function V:set(a, b, c) if type(a) == 'table' then self.x, self.y, self.z = a.x, a.y, a.z else self.x, self.y, self.z = a, b, c end; return self end
function V:normalize() local m = math.sqrt(self.x ^ 2 + self.y ^ 2 + self.z ^ 2); if m > 0 then self.x, self.y, self.z = self.x / m, self.y / m, self.z / m end; return self end
function V:distance_to_sqr(o) return (self.x - o.x) ^ 2 + (self.y - o.y) ^ 2 + (self.z - o.z) ^ 2 end
function V:distance_to(o) return math.sqrt(self:distance_to_sqr(o)) end
local function at(x, z) return vector():set(x, 0, z) end
function yaw_degree() return 0 end
function vector_cross() return vector():set(0, 1, 0) end
function vector_rotate_y(v) return vector():set(v) end
move = {walk = 1, run = 2, stand = 0, standing = 3, crouch = 4}
anim = {free = 1, danger = 2, panic = 3}
look = {path_dir = 1, direction = 2}
game_object = {game_path = 1, level_path = 2}
clsid = {smart_terrain = 1, online_offline_group_s = 2}
-- a level vertex is its position: one cell per metre along z
local function vid(p) return math.floor(p.z + 0.5) + 100000 end
level = {vertex_in_direction = function(v) return v end}
utils = {send_to_nearest_accessible_vertex = function(_, v) return v end,
  level_vertex_position = function(v) return at(0, v - 100000) end,
  vector_cmp = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end}
db = {storage = {}}
local wounded = {}
function IsWounded(o) return wounded[o:id()] == true end
function IsSmart(o) return o and o.smart == true end
function character_community() return 'csky' end
function get_object_squad(n) return n.squad end
game_relations = {is_factions_friends = function(a, b) return a == b end}
xr_conditions = {surge_started = function() return false end}
local contact = false
gw_squad_combat = {combat_active = function() return false end, recent_contact = function() return contact end,
  approach_commander = function() return nil end, approach_slot = function() return nil end}
local target = {smart = true, owning_faction = 'renegate', id = 11, clsid = function() return 1 end,
  position = at(0, 1000), get_location = function() return at(0, 1000), 100000 + 1000, 9 end}
simulation_objects = {get_sim_obj_registry = function() return {objects = {[11] = target}} end}

local function fighter(id, z)
  local n = {pos = at(0, z), speed = move.run, mental = anim.free}
  function n:id() return id end
  function n:alive() return true end
  function n:position() return vector():set(self.pos) end
  function n:direction() return at(0, 1) end
  function n:level_vertex_id() return vid(self.pos) end
  function n:location_on_path() return vid(self.pos) end
  function n:game_vertex_id() return 9 end
  function n:is_talking() return false end
  function n:accessible() return true end
  function n:set_sight() end
  function n:set_path_type() end
  function n:set_dest_game_vertex_id() end
  function n:set_desired_position() end
  function n:set_desired_direction() end
  function n:set_body_state(x) self.body = x end
  function n:set_movement_type(x) self.speed = x end
  function n:set_mental_state(x) self.mental = x end
  function n:movement_type() return self.speed end
  function n:mental_state() return self.mental end
  db.storage[id] = {object = n}
  return n
end
local env = setmetatable({}, {__index = _G})
setfenv(assert(loadfile(scripts .. '/xr_reach_task.script')), env)()
local reach = env.action_reach_task_location
local serial = 0
local function squad(z, behind)
  serial = serial + 100
  local men = {fighter(serial + 1, z)}
  for i, gap in ipairs(behind) do men[i + 1] = fighter(serial + 1 + i, z - gap) end
  local s = {id = serial, player_id = 'csky', assigned_target_id = 11}
  function s:commander_id() return men[1]:id() end
  function s:squad_members() local i = 0; return function() i = i + 1; return men[i] and {id = men[i]:id()} end end
  for _, n in ipairs(men) do n.squad = s end
  return s, men
end
local function follow(s, n) setmetatable({object = n, st = {}}, {__index = reach}):soldier_execute(s) end
local function lead(s, n) setmetatable({object = n, st = {}}, {__index = reach}):commander_execute(s) end
local passed = 0
local function case(name, fn) T = T + 1000000; contact = false; fn(); passed = passed + 1; print('PASS ' .. name) end

case('a fighter far behind sprints, a fighter in the column keeps the commander\'s pace', function()
  local s, men = squad(500, {4, 60})
  follow(s, men[2])
  assert(men[2].speed == move.run and men[2].mental == anim.free, 'in the column: the commander\'s jog')
  follow(s, men[3])
  assert(men[3].speed == move.run and men[3].mental == anim.panic, 'sixty metres behind: sprint (run/panic)')
  men[3].pos = at(0, 488)
  follow(s, men[3])
  assert(men[3].speed == move.run and men[3].mental == anim.free, 'twelve metres behind: an ordinary run again')
end)

case('a straggler does not stop where the commander\'s halt found him', function()
  local s, men = squad(500, {60})
  men[1].speed = move.stand
  follow(s, men[2])
  assert(men[2].speed == move.run and men[2].mental == anim.panic, 'the commander stands 60 m ahead: the straggler runs to him')
  men[2].pos = at(0, 494)
  follow(s, men[2])
  assert(men[2].speed == move.stand, 'beside the commander he stops with him')
end)

case('after a fight the squad is on its guard, the straggler still sprints', function()
  local s, men = squad(500, {4, 60})
  contact = true
  follow(s, men[2]); follow(s, men[3])
  assert(men[2].mental == anim.danger, 'in the column: weapons ready')
  assert(men[3].mental == anim.panic and men[3].speed == move.run, 'far behind: catching up comes first')
end)

case('the commander walks while somebody is far behind, but not for long', function()
  local s, men = squad(500, {4, 60})
  lead(s, men[1])
  assert(men[1].speed == move.walk, 'a fighter 60 m behind: the commander slows to a walk')
  men[3].pos = at(0, 492)
  T = T + 2500; lead(s, men[1])
  assert(men[1].speed == move.run and men[1].mental == anim.free, 'he has caught up: the jog again')
  -- a fighter who never arrives (stuck) is not waited for: twenty seconds, then a minute of the ordinary pace
  men[3].pos = at(0, 430)
  local walked, jogged = 0, 0
  for _ = 1, 40 do
    T = T + 2500; lead(s, men[1])
    if men[1].speed == move.walk then walked = walked + 2.5 else jogged = jogged + 2.5 end
  end
  print(string.format('  100 s with a stuck straggler: %.1f s at a walk, %.1f s at a jog', walked, jogged))
  assert(walked >= 15 and walked <= 45, 'a bounded slow-down: ' .. walked)
  assert(jogged >= 55, 'the squad goes on: ' .. jogged)
end)

case('wounded, lost and close fighters do not slow the squad', function()
  local s, men = squad(500, {4, 60, 400, 14})
  wounded[men[3]:id()] = true
  lead(s, men[1])
  assert(men[1].speed == move.run, 'a lying wounded man 60 m behind, one 400 m away and one 14 m behind are no reason to walk')
end)

-- 2026-12-15 R10 simplification: xr_reach_task no longer toggles anti-running-in-place halts mid-catchup;
-- a lagging follower keeps running to close the gap and only stands once within LAG.stand (10m) of halted leader.
case('a follower closing a 30m gap keeps running until inside stand radius', function()
  local s, men = squad(500, {30})
  men[1].speed = move.stand
  for _ = 1, 20 do
    T = T + 500; follow(s, men[2])
    assert(men[2].speed == move.run, 'lagging follower keeps move.run without in-place halts')
  end
  men[2].pos = at(0, 494)
  T = T + 500; follow(s, men[2])
  assert(men[2].speed == move.stand, 'inside LAG.stand (6m <= 10m) beside halted commander stops cleanly')
end)

print('ALL MARCH LAG CHECKS PASSED (' .. passed .. ' cases)')

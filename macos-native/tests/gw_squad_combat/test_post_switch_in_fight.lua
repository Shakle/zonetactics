-- A fighter gets another post while his squad leads him. The script then already holds the path of the new post, the
-- engine still the old one, and the engine reports point numbers of the old path. Version 1.0.6 used such a number on the
-- new path after the fight: the path had no such point and the game crashed (CPatrolPoint::level_vertex_id).
-- The real move_mgr.script runs here on a small model of the engine's patrol manager.
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_post_switch_in_fight.lua [move_mgr.script]

local file = arg and arg[1] or "gamedata/scripts/move_mgr.script"
local COUNT = {patrol_8 = 8, patrol_7 = 7, walker_1 = 1}
local NONE = 4294967295
local PATROL, LEVEL = 0, 1
local now, led = 100000, false

function time_global() return now end
function printf() end
MAX_U32_TYPE_SIZE = NONE
level = {object_by_id = function() end}
move = {line = 0}
game_object = {patrol_path = PATROL, level_path = LEVEL}
db = {actor = {}, storage = {}}
xr_logic = {parse_condlist = function(_, _, _, s) return s end, pick_section_from_condlist = function(_, _, c) return c end}
state_mgr = {set_state = function(npc, s) npc.stand = s == "guard" end}
gw_squad_combat = {refuses = function() return led end, is_urgent = function() return false end}

local function vec(x)
  return {x = x, y = 0, z = 0, distance_to = function(a, b) return math.abs(a.x - b.x) end,
    distance_to_sqr = function(a, b) return (a.x - b.x) ^ 2 end}
end
-- point() of the engine falls back to a real point, the other calls read a null vertex: that is the crash
patrol = setmetatable({next = 1, continue = 2, nearest = 3}, {__call = function(_, name)
  local function vertex(i)
    if i < 0 or i >= COUNT[name] then error(("CRASH: point %s of path %s with %d point(s)"):format(i, name, COUNT[name]), 0) end
    return i
  end
  return {count = function() return COUNT[name] end, point = function(_, i) return vec(100 + i * 10) end,
    terminal = function(_, i) return vertex(i) == COUNT[name] - 1 end,
    level_vertex_id = function(_, i) return 1000 + vertex(i) end}
end})
utils = {stalker_at_waypoint = function(npc, p, i) return npc:position():distance_to_sqr(p:point(i)) <= 0.13 end,
  send_to_nearest_accessible_vertex = function(_, vid) return vid end}

local env = setmetatable({}, {__index = _G})
env.this = env
function env.class(name)
  env[name] = setmetatable({}, {__call = function(c, npc)
    local o = setmetatable({}, {__index = c})
    o:__init(npc)
    return o
  end})
end
setfenv(assert(loadfile(file)), env)()

local function info(name)
  local t = {}
  for i = 0, COUNT[name] - 1 do t[i] = {flags = {get = function() return 0 end}} end
  return t
end

local function man(at)
  local n = {x = 100 + at * 10 - 3, target = LEVEL, base = LEVEL, curr = NONE}
  function n:id() return 7 end
  function n:name() return "stalker" end
  function n:position() return vec(self.x) end
  function n:level_vertex_id() return 1 end
  function n:set_callback() end
  function n:set_detail_path_type() end
  function n:set_start_point() end
  function n:set_path_type(t) self.target = t end
  function n:patrol() return self.path end
  function n:patrol_path_make_inactual() self.actual = false end
  function n:get_current_point_index() return self.curr end
  function n:set_patrol_path(name)
    if self.path ~= name then self.path, self.curr = name, NONE end
    self.actual = false
  end
  n.mm = env.move_mgr(n)
  db.storage[7] = {active_scheme = "walker", walker = {signals = {}}, move_mgr = n.mm}
  return n
end
local function reset(n, name) n.mm:reset(name, info(name)) end
-- One frame of the engine. A standing man keeps the path type he had: setup_movement_params is skipped for him
local function frame(n, arrived)
  if not n.stand then n.base = n.target end
  if n.base ~= PATROL or not n.path or n.actual then return end
  local best = 0
  for i = 1, COUNT[n.path] - 1 do
    if math.abs(100 + i * 10 - n.x) < math.abs(100 + best * 10 - n.x) then best = i end
  end
  n.curr, n.actual = best, true
  if arrived then n.mm:waypoint_callback(n, 1, best) end
  n.mm:extrapolate_callback(n)
end

local passed = 0
local function case(name, fn)
  led = false
  local ok, err = pcall(fn)
  if not ok then error("FAIL " .. name .. ": " .. tostring(err), 0) end
  passed = passed + 1
  print("PASS " .. name)
end

local function switched_in_fight(old, new, at)
  local n = man(at)
  reset(n, old)
  frame(n)
  n.mm:update()
  assert(n.mm.current_point_index == at, "setup: on point " .. at .. " of the old post")
  led, n.stand, n.actual = true, true, false
  n:set_path_type(LEVEL)
  reset(n, new)
  assert(n.path == old and n.mm.path_walk == new, "setup: the engine is still on the old path")
  return n
end

for i, pair in ipairs({{"patrol_8", "walker_1", 5}, {"patrol_8", "patrol_7", 7}, {"walker_1", "patrol_8", 0}, {"patrol_8", "patrol_7", 3}}) do
  local old, new, at = pair[1], pair[2], pair[3]
  case(("%d_after_the_fight_from_%s_to_%s"):format(i, old, new), function()
    local n = switched_in_fight(old, new, at)
    frame(n)
    assert(n.mm.current_point_index == nil, "a point of the old path is not taken for one of the new path")
    led = false
    reset(n, new)
    n.mm:update()
    assert(n.path == new, "after the fight the engine goes along the new path")
    n.stand = false
    frame(n)
    n.mm:update()
    assert(n.mm.current_point_index == n.curr and n.curr < COUNT[new], "and its points are taken again")
  end)
end

case("5_arrival_on_the_old_path_before_the_new_post_starts", function()
  local n = switched_in_fight("patrol_8", "walker_1", 5)
  led = false -- the fight is over, but something else (danger, a wounded friend) comes before the post
  frame(n, true)
  assert(n.mm.last_index == nil and n.mm.current_point_index == nil, "not an arrival at the new post")
end)

case("6_the_ordinary_way_along_a_path_is_unchanged", function()
  local n = man(0)
  n.x = 100
  reset(n, "walker_1")
  assert(n.mm.last_index == 0 and n.mm:at_terminal_waypoint(), "he stands at the only point: arrived at once")
  n = man(4)
  reset(n, "patrol_8")
  frame(n, true)
  assert(n.mm.last_index == 4 and n.mm.current_point_index == 4, "an arrival reported by the engine counts")
end)

print(string.format("ALL POST SWITCH TESTS PASSED (%d/%d)", passed, passed))

-- The post must not command a man who fights with his squad: its "guard" pose stopped fighters in the middle of a fight
-- (they stood on their posts until they died). While the squad leads him, orders of other scripts are ignored and the
-- log names who gave them; after the fight the post takes him back.
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_post_orders.lua

arg = arg or {}
if not arg[1] then arg[1] = "gamedata/scripts/gw_squad_combat.script" end
if not arg[2] then arg[2] = "gamedata/configs/ai_tweaks/gw_squad_combat.ltx" end

local base_dir = (arg[0] and arg[0]:match("^(.*/)")) or "macos-native/tests/gw_squad_combat/"
local scripts = arg[1]:match("^(.*/)") or ""
local _orig_getenv = os.getenv
os.getenv = function(k)
  if k == "SIM_SMART_COVER" then return "1" end
  return _orig_getenv(k)
end
dofile(base_dir .. "sim_dynamics.lua")
os.getenv = _orig_getenv

local F = assert(GW_COMBAT_FIXTURE, "GW_COMBAT_FIXTURE missing")
local M, N, db = F.M, F.N, F.db
gw_squad_combat = M
move.line = 0
patrol = {next = 1, continue = 2, nearest = 3}
game_object.patrol_path = 0
function N:set_path_type(value) self.path = value end
function N:set_detail_path_type() end
function N:set_start_point() end
function N:set_patrol_path(name) self.patrol_name = name end

-- The real function every other script orders a pose with; the pose itself is only written down
local file = assert(io.open(scripts .. "state_mgr.script", "rb"))
local source = file:read("*a"):gsub("\r", "")
file:close()
local set_state = assert(source:match("\n(function set_state%(.-\nend)\n"), "state_mgr.set_state not found")
setfenv(assert(loadstring(set_state, "@state_mgr.script")), setmetatable(state_mgr, {__index = _G}))()
local function manager(n)
  local function part() return {states = {}, set_state = function() end, set_control = function() end} end
  return {animation = part(), animstate = part(), set_state = function(self, state, _, _, target, extra)
    n.state, n.target, self.target_state = state, target, state
    self.gw_fire_target_id = extra and extra.gw_fire_target_id
    self.look_object, self.look_position = target and target.look_object, target and target.look_position
  end}
end

-- The real movement of a post
local post = setmetatable({}, {__index = M})
function post.class(name)
  post[name] = setmetatable({}, {__call = function(class, npc)
    local object = setmetatable({}, {__index = class})
    object:__init(npc)
    return object
  end})
end
setfenv(assert(loadfile(scripts .. "move_mgr.script")), post)()
local function post_of(n)
  local p = post.move_mgr(n)
  p.path_walk, p.cur_state_moving, p.cur_state_standing = "post_walk", "patrol", "guard"
  p.patrol_walk = {level_vertex_id = function() return n:level_vertex_id() end, terminal = function() return false end}
  p.standing_on_terminal_waypoint = function() return false end
  p.arrived_to_first_waypoint = function() return true end
  return p
end

local function lines_of(n, text, from)
  local found = {}
  for i = from + 1, #F.logs() do
    if F.logs()[i]:find(n:name() .. ": " .. text, 1, true) then found[#found + 1] = F.logs()[i] end
  end
  return found
end

-- Two fights are comparable only with the same ids and the same clock: the combat spreads its work by both
local function upvalue(fn, value)
  for i = 1, 20 do
    local name, old = debug.getupvalue(fn, i)
    if not name then break end
    if type(old) == "number" then
      if value then debug.setupvalue(fn, i, value) end
      return old
    end
  end
  error("the fixture has changed")
end
local first_id, first_time = upvalue(F.fresh_id), upvalue(F.time)

local RUNS = {assault = true, assault_fire = true, sneak_run = true, raid = true, raid_fire = true, sneak = true, sneak_fire = true}
local passed = 0
-- Four defenders and an attacking squad; order(n) comes from another script between any two ticks of the squad.
local function fight(seconds, order)
  upvalue(F.fresh_id, first_id)
  upvalue(F.time, first_time)
  F.reset(); F.Q.reset(); F.SC.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
  M.on_game_start()
  math.randomseed(7)
  local x, home = 260000, F.fresh_id()
  F.smarts[home] = {is_smart = true, owning_faction = "csky", position = F.vec(x, 0)}
  local _, men = F.squad("post", x, 0, 4, 1, home)
  local _, foes = F.enemies(x, 55, 4)
  F.walls({{x - 7, 4.3, x + 7, 4.3, 3.2}})
  F.engage(men, foes)
  for i, n in ipairs(men) do
    n.pos = F.vec(x - 3 + 2 * i, 0)
    db.storage[n:id()].state_mgr = manager(n)
  end
  local a, from, start, history = men[1], #F.logs(), F.time(), {}
  while F.time() - start < seconds * 1000 do
    F.tick(men, 250)
    -- the game binds the same table to the man's storage and to his action
    for _, n in ipairs(men) do db.storage[n:id()].squad_combat = F.scheme(n).st end
    if F.scheme(a).active then order(a) end
    for _, n in ipairs(men) do
      n.frozen = not RUNS[n.state]
      history[#history + 1] = string.format("%s %s %.2f %.2f", n:name(), tostring(n.state), n.pos.x, n.pos.z)
    end
  end
  assert(F.scheme(a).active, "setup: he must be fighting")
  return a, from, history
end

local function case(name, fn) fn(); passed = passed + 1; print("PASS " .. name) end

case("1_post_does_not_stop_a_fighter", function()
  local ran = 0
  local _, _, alone = fight(20, function(n) if RUNS[n.state] then ran = ran + 1 end end)
  assert(ran > 0, "setup: he must get a run order")
  local p
  local a, from, together = fight(20, function(n)
    p = p and p.object == n and p or post_of(n)
    p:setup_movement_by_patrol_path()
    p.state = 1 -- state_moving
    p:update()
    p:waypoint_callback(n, nil, 0)
    state_mgr.set_state(n, "guard", nil, nil, nil, {fast_set = true})
    assert(n.path ~= game_object.patrol_path and not n.patrol_name, "his path stays with the squad")
  end)
  assert(#lines_of(a, "stalled at combat", from) == 0, "his runs must not be cancelled")
  for i, step in ipairs(alone) do
    assert(together[i] == step, "the fight is the same with the post and without it: " .. step .. " / " .. tostring(together[i]))
  end
end)

case("2_log_names_the_caller_once_in_ten_seconds", function()
  local function foreign_script(n) state_mgr.set_state(n, "guard") end
  local a, from = fight(25, function(n) foreign_script(n); foreign_script(n) end)
  local found = lines_of(a, "fights with his squad, order guard of another script ignored", from)
  assert(#found == 3, "one line in 10 s, got " .. #found)
  assert(found[2]:find("(80 since the last line)", 1, true), "with the number of orders: " .. found[2])
  assert(found[1]:find("called by test_post_orders:", 1, true), "and with the caller: " .. found[1])
end)

case("3_others_and_idle_pass", function()
  local a = fight(5, function() end)
  state_mgr.set_state(a, "idle")
  assert(a.state == "idle", "a reset of the pose is nobody's order")
  state_mgr.set_state(a, "guard")
  assert(a.state == "idle", "setup: the squad leads him")
  F.scheme(a).st.ticking = true -- inside the tick of the squad
  state_mgr.set_state(a, "threat_na")
  assert(a.state == "threat_na", "the squad's own order")
  state_mgr.set_state(a, "guard")
  post_of(a):setup_movement_by_patrol_path()
  assert(a.state == "threat_na" and a.path ~= game_object.patrol_path, "the squad never orders the pose or the path of a post")
  F.scheme(a).st.ticking = nil
  F.advance(3500)
  state_mgr.set_state(a, "guard")
  assert(a.state == "guard", "a squad that has been silent for 3 s does not hold him")
end)

case("4_after_the_fight_the_post_takes_him_back", function()
  local a = fight(5, function() end)
  local p = post_of(a)
  p:setup_movement_by_patrol_path()
  assert(a.path ~= game_object.patrol_path and not a.patrol_name, "setup: the squad leads him")
  F.scheme(a).act:finalize()
  p:setup_movement_by_patrol_path()
  assert(a.path == game_object.patrol_path and a.patrol_name == "post_walk", "he takes his path again")
  assert(a.state == "patrol" or a.state == "assault", "and goes along it, at a run while the alarm lasts: " .. tostring(a.state))
  state_mgr.set_state(a, "guard")
  assert(a.state == "guard", "and stands guard")
end)

print(string.format("ALL POST ORDER TESTS PASSED (%d/%d)", passed, passed))

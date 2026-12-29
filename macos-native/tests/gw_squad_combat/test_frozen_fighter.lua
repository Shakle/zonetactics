-- A frozen fighter (FIGHT.nav.unfreeze): a run is ordered, but the engine still has "stand" as the movement target, so
-- he does not move. After 3.2 s he is reset like at the start of a fight, the order is handed over at once, and the
-- place stays his. A man who is stopped by something else (a wall, a crowd) is treated as before.
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_frozen_fighter.lua

arg = arg or {}
if not arg[1] then arg[1] = "gamedata/scripts/gw_squad_combat.script" end
if not arg[2] then arg[2] = "gamedata/configs/ai_tweaks/gw_squad_combat.ltx" end

local base_dir = (arg[0] and arg[0]:match("^(.*/)")) or "macos-native/tests/gw_squad_combat/"
local _orig_getenv = os.getenv
os.getenv = function(k)
  if k == "SIM_SMART_COVER" then return "1" end
  return _orig_getenv(k)
end
dofile(base_dir .. "sim_dynamics.lua")
os.getenv = _orig_getenv

local F = assert(GW_COMBAT_FIXTURE, "GW_COMBAT_FIXTURE missing")
local N, db = F.N, F.db
move.walk, move.run, move.stand = 0, 1, 2
object = {idle = 0}
state_mgr_goap = {operators = {locked_animation = 7}}
state_mgr_weapon = {weapon_locked = function() return false end}
local MOVES = {assault = 1, assault_fire = 1, sneak_run = 1, raid = 0, raid_fire = 0, sneak = 0, sneak_fire = 0}
state_lib = {states = setmetatable({}, {__index = function(_, name) return {movement = MOVES[name] or move.stand} end})}
function N:movement_type() return self.tmt or move.stand end
function N:target_movement_type() return self.tmt or move.stand end
function N:set_movement_type(value) self.tmt, self.direct = value, true end
function N:set_item() end
function N:motivation_action_manager() return {initialized = function() return true end, current_action_id = function() return 1 end} end
function N:is_weapon_going_to_be_strapped() return false end
function N:target_mental_state() return 0 end
function N:target_body_state() return 1 end

-- A state manager that hands the ordered movement to the engine at every update, unless something holds the man
local function manager(n)
  local function part()
    return {states = {}, set_control = function() end, set_state = function(self, value)
      self.states.current_state, self.states.anim_marker = value, nil
      if not n.dead_planner then n.held = nil end
    end}
  end
  local sm = {animation = part(), animstate = part(), planner = {initialized = function() return true end,
    current_action_id = function() return 7 end}, invalidate_caches = function() end}
  function sm:set_state(state) n.state = state end
  function sm:update() if not n.held then n.tmt = MOVES[n.state] or move.stand end end
  function sm:flush_updates() n.flushed = (n.flushed or 0) + 1; self:update() end
  return setmetatable(sm, {__index = function(_, key) if key == "target_state" then return n.state end end})
end

local function lines_of(n, text, from)
  local found = {}
  for i = from + 1, #F.logs() do
    if F.logs()[i]:find(n:name() .. ": " .. text, 1, true) then found[#found + 1] = F.logs()[i] end
  end
  return found
end

local serial, passed = 240000, 0
-- Four defenders and an attacking squad; hold(n) keeps men[1] on the spot from his first run order on.
local function fight(seconds, hold, each)
  F.reset(); F.Q.reset(); F.SC.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
  math.randomseed(7)
  serial = serial + 2500
  local x, home = serial, F.fresh_id()
  F.smarts[home] = {is_smart = true, owning_faction = "csky", position = F.vec(x, 0)}
  local _, men = F.squad("post", x, 0, 4, 1, home)
  local _, foes = F.enemies(x, 55, 4)
  F.walls({{x - 7, 4.3, x + 7, 4.3, 3.2}})
  F.engage(men, foes)
  for i, n in ipairs(men) do
    n.pos = F.vec(x - 3 + 2 * i, 0)
    db.storage[n:id()].state_mgr = manager(n)
  end
  local a, from, start = men[1], #F.logs(), F.time()
  while F.time() - start < seconds * 1000 do
    F.tick(men, 250)
    for _, n in ipairs(men) do
      if n == a and not a.held_at and MOVES[n.state] then a.held_at = F.time(); hold(a) end
      db.storage[n:id()].state_mgr:update()
      n.frozen = n.tmt == move.stand or n.tmt == nil or n.blocked == true
    end
    if each then each(a, from) end
  end
  assert(a.held_at, "setup: he must get a run order")
  return a, from
end

local function case(name, fn) fn(); passed = passed + 1; print("PASS " .. name) end

case("1_frozen_man_is_released_after_three_seconds", function()
  local place, released
  local a, from = fight(12, function(n) n.held = true; place = F.scheme(n).st.vid end, function(n, first)
    if not released and #lines_of(n, "frozen on the way", first) > 0 then
      released = F.time() - n.held_at
      assert(F.scheme(n).st.vid == place, "he keeps the place he was running to")
      assert(n.tmt == move.run or n.tmt == move.walk, "the engine must have the order now")
    end
  end)
  assert(released and released >= 2900 and released <= 4000, "released about 3 s after the order, got " .. tostring(released))
  assert(not a.held and not a.direct, "the reset pose is enough, no direct order is needed")
  assert(#lines_of(a, "stalled at combat", from) == 0, "his run must not be cancelled")
  assert(lines_of(a, "frozen on the way", from)[1]:find("step=locked_animation", 1, true), "the log names what held him")
end)

case("2_direct_order_when_the_planner_does_not_answer", function()
  local a, from = fight(5, function(n) n.held, n.dead_planner = true, true end)
  assert(#lines_of(a, "frozen on the way", from) == 1 and a.direct, "the movement goes to the engine directly")
  assert(#lines_of(a, "stalled at combat", from) == 0, "his run must not be cancelled")
end)

case("3_blocked_runner_is_treated_as_before", function()
  local a, from = fight(12, function(n) n.blocked = true end)
  assert(#lines_of(a, "frozen on the way", from) == 0 and not a.flushed, "he has the order, nothing to hand over")
  assert(#lines_of(a, "stalled at combat", from) > 0, "his run is cancelled as before")
end)

case("4_animated_cover_is_not_interrupted", function()
  local a, from = fight(5, function(n) n.held = true; n.in_smart_cover = function() return true end end)
  assert(#lines_of(a, "frozen on the way", from) == 0 and not a.flushed, "his animation belongs to the cover")
end)

case("5_second_freeze_on_the_same_way_gives_up_the_place", function()
  local a, from = fight(9, function(n) n.held = true end, function(n)
    if n.flushed == 1 and not n.again then n.again, n.held, n.tmt = true, true, move.stand end
  end)
  assert(#lines_of(a, "frozen on the way", from) >= 1, "setup: released once")
  assert(#lines_of(a, "stalled at combat", from) >= 1, "the second time in 15 s he looks for another place")
end)

print(string.format("ALL FROZEN FIGHTER TESTS PASSED (%d/%d)", passed, passed))

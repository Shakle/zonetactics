-- Orders far from the camera (FIGHT.nav.far_orders): beyond npc_perf_binder_far_dist the engine updates the script of a
-- fighter rarely. A man led by his squad gets the order in the squad's own tick up to far_order_dist from the camera.
-- Close to the camera, beyond that distance and with far_order_dist = 0 nothing changes.
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_far_orders.lua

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
local db = F.db

local function upvalue(fn, name)
  for i = 1, 255 do
    local k, v = debug.getupvalue(fn, i)
    if k == name then return v end
    if not k then return nil end
  end
end
local FIGHT = assert(upvalue(F.M.action_squad_combat.execute, "FIGHT"), "FIGHT not found")
assert(FIGHT.far_order_dist == 200, "the shipped setting is 200 m, got " .. tostring(FIGHT.far_order_dist))

local camera
local old_device = device
device = function()
  local d = setmetatable({}, {__index = old_device and old_device() or nil})
  d.cam_pos = {distance_to_sqr = function() return camera ^ 2 end, distance_to = function() return camera end}
  return d
end

local serial, passed = 340000, 0
-- 10 s of a fight; the engine side updates the pose manager every `period` ms. Returns the updates that came out of
-- the squad's tick, and the longest age of an update seen right after a tick.
local function fight(metres, period)
  camera = metres
  F.reset(); F.Q.reset(); F.SC.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
  math.randomseed(7)
  serial = serial + 2500
  local x, home = serial, F.fresh_id()
  F.smarts[home] = {is_smart = true, owning_faction = "csky", position = F.vec(x, 0)}
  local _, men = F.squad("post", x, 0, 4, 1, home)
  local _, foes = F.enemies(x, 55, 4)
  F.walls({{x - 7, 4.3, x + 7, 4.3, 3.2}})
  F.engage(men, foes)
  local from_tick, oldest = 0, 0
  for i, n in ipairs(men) do
    n.pos = F.vec(x - 3 + 2 * i, 0)
    local function part() return {states = {}, set_control = function() end, set_state = function() end} end
    local sm = {animation = part(), animstate = part(), set_state = function() end, invalidate_caches = function() end,
      flush_updates = function() end, planner = {initialized = function() return false end}}
    sm.__last_planner_update = F.time()
    sm.update = function(self)
      if not n.engine_update then from_tick = from_tick + 1 end
      self.__last_planner_update = F.time()
    end
    db.storage[n:id()].state_mgr = sm
  end
  local start = F.time()
  while F.time() - start < 10000 do
    F.tick(men, 250)
    for _, n in ipairs(men) do
      local sm = db.storage[n:id()].state_mgr
      if db.storage[n:id()].squad_combat and db.storage[n:id()].squad_combat.active then
        oldest = math.max(oldest, F.time() - sm.__last_planner_update)
      end
      if F.time() - (n.engine_at or start) >= period then
        n.engine_at, n.engine_update = F.time(), true
        sm:update()
        n.engine_update = nil
      end
    end
  end
  return from_tick, oldest
end

local function case(name, fn) fn(); passed = passed + 1; print("PASS " .. name) end

case("1_far_from_the_camera_the_order_comes_with_the_tick", function()
  local from_tick, oldest = fight(150, 3000)
  assert(from_tick > 20, "the squad's tick must hand the orders over, got " .. from_tick)
  assert(oldest <= 750, "no order may wait longer than a few ticks, waited " .. oldest)
end)

case("2_beyond_the_distance_as_before", function()
  local from_tick, oldest = fight(230, 3000)
  assert(from_tick == 0 and oldest >= 2500, "nobody is hurried there: " .. from_tick .. ", " .. oldest)
end)

case("3_close_to_the_camera_nothing_is_added", function()
  local from_tick = fight(30, 250)
  assert(from_tick == 0, "the engine updates him often enough, extra updates " .. from_tick)
end)

case("4_switched_off_with_zero", function()
  FIGHT.far_order_dist = 0
  local from_tick = fight(150, 3000)
  FIGHT.far_order_dist = 200
  assert(from_tick == 0, "far_order_dist = 0 is the old behaviour, extra updates " .. from_tick)
end)

device = old_device
print(string.format("ALL FAR ORDER TESTS PASSED (%d/%d)", passed, passed))

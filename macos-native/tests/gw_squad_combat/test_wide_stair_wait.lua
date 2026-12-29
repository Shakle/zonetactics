-- Waiting at a busy wide stair (FIGHT.nav.ladder_wait_spot). Such a stair has several ends next to each other, and the
-- nearest one changes with every step of the waiting man. He must keep the place he has chosen, not run along the steps.
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_wide_stair_wait.lua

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
local function upvalue(fn, name)
  for i = 1, 255 do
    local k, v = debug.getupvalue(fn, i)
    if k == name then return v end
    if not k then return nil end
  end
end
local FIGHT = assert(upvalue(F.M.action_squad_combat.execute, "FIGHT"), "FIGHT not found")

local X, passed = 385000, 0
local function case(name, fn)
  F.reset(); F.Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
  X = X + 100
  fn(X)
  passed = passed + 1
  print("PASS " .. name)
end

local function man(x)
  local _, men = F.squad("stair", x, 20, 1, 0)
  men[1].pos = F.vec(x, 20)
  return men[1]
end
-- The man walks to his place, the nearest end of the stair (z = 21) goes along with him. Returns the turns he makes.
local function walk(n, x, key, seconds)
  local turns, last, spot, seen = 0, nil, nil, {}
  for _ = 1, seconds * 4 do
    local lane = math.max(x - 2, math.min(x + 2, math.floor(n.pos.x + 0.5)))
    spot = FIGHT.nav.ladder_wait_spot(n, key, n:position(), level.vertex_id(F.vec(lane, 21)), F.vec(x, 26), F.time())
    seen[spot] = true
    local goal = utils.level_vertex_position(spot)
    local dx = goal.x - n.pos.x
    if math.abs(dx) > 0.1 then
      local dir = dx > 0 and 1 or -1
      if last and dir ~= last then turns = turns + 1 end
      last = dir
      n.pos = F.vec(n.pos.x + dir * math.min(1, math.abs(dx)), goal.z)
    end
    F.advance(250)
  end
  local places = 0
  for _ in pairs(seen) do places = places + 1 end
  return turns, places, spot
end

case("1_keeps_the_place_while_the_nearest_end_changes", function(x)
  local n = man(x)
  local turns, places = walk(n, x, 770001, 5)
  assert(turns == 0 and places == 1, "one place and no running about, got turns " .. turns .. ", places " .. places)
end)

case("2_another_stair_gets_its_own_place", function(x)
  local n = man(x)
  local _, _, first = walk(n, x, 770002, 1)
  n.pos = F.vec(x + 30, 20)
  local _, _, second = walk(n, x + 30, 770003, 1)
  assert(first ~= second and utils.level_vertex_position(second):distance_to(F.vec(x + 30, 21)) < 6, "the old place is far away")
end)

case("3_a_taken_place_is_left", function(x)
  local n = man(x)
  local _, _, spot = walk(n, x, 770004, 1)
  FIGHT.nav.ladders.waiters[99999] = {vid = spot, pos = utils.level_vertex_position(spot), until_at = F.time() + 5000, key = 770004}
  local _, _, other = walk(n, x, 770004, 1)
  FIGHT.nav.ladders.waiters[99999] = nil
  assert(other ~= spot, "two men must not wait in one place")
end)

print(string.format("ALL WIDE STAIR TESTS PASSED (%d/%d)", passed, passed))

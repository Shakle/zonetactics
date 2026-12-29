-- Fire at a recently seen place (FIGHT.suppress_sqr, gw_smart_cover): attackers with a rifle or a machine gun reach
-- suppress_auto_dist (100 m), everybody else and the garrison keep suppress_max_dist (70 m, 85 m in a hot fight).
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_suppress_range.lua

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
local M, Q = F.M, F.Q

local function upvalue(fn, name)
  for i = 1, 255 do
    local k, v = debug.getupvalue(fn, i)
    if k == name then return v end
    if not k then return nil end
  end
end
local FIGHT = assert(upvalue(M.action_squad_combat.execute, "FIGHT"), "FIGHT not found")
assert(FIGHT.suppress_auto_dist == 100, "the shipped setting is 100 m, got " .. tostring(FIGHT.suppress_auto_dist))

local serial, passed, kind = 420000, 0, "rifle"
local real_kind = Q.weapon_kind
Q.weapon_kind = function() return kind end

local function reset()
  F.reset(); Q.reset(); F.SC.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
  math.randomseed(7)
  serial = serial + 2500
  return serial
end

-- A man in the open line to a place at `metres`, where he saw the enemy a second ago.
local function aims(weapon, role, metres, opts)
  opts = opts or {}
  local x = reset()
  kind = weapon
  local _, men = F.squad("sup", x, 0, 1, 1)
  local _, foes = F.enemies(x, metres, 1)
  F.engage(men, foes)
  local n, e = men[1], foes[1]
  n.can_see, n.mem_at = false, F.time() - 1000
  Q.note_evidence(e:id(), F.time() - 1000)
  local wall = opts.wall and {{x - 20, metres - 5, x + 20, metres - 5, 3}} or {}
  F.walls(wall)
  return FIGHT.edge_aim(n, {kind = "corner"}, {role = role}, e, e.pos, true, opts.memory or 8000, false, F.time()) ~= nil
end

local function case(name, fn) fn(); passed = passed + 1; print("PASS " .. name) end

case("1_attackers_with_automatic_weapons_reach_100_m", function()
  for _, w in ipairs({"rifle", "lmg"}) do
    for _, role in ipairs({"cover", "move"}) do
      assert(aims(w, role, 60), w .. " " .. role .. " at 60 m")
      assert(aims(w, role, 95), w .. " " .. role .. " at 95 m")
      assert(not aims(w, role, 103), w .. " " .. role .. " must stay silent at 103 m")
    end
  end
end)

case("2_other_weapons_as_before", function()
  for _, w in ipairs({"pistol", "shotgun", "smg"}) do
    assert(aims(w, "cover", 60), w .. " at 60 m")
    assert(not aims(w, "cover", 90), w .. " at 90 m")
  end
end)

case("3_the_garrison_as_before", function()
  for _, w in ipairs({"rifle", "lmg"}) do
    assert(aims(w, "hold", 60), w .. " at 60 m")
    assert(not aims(w, "hold", 90), w .. " at 90 m")
  end
end)

case("4_no_blind_fire", function()
  assert(not aims("rifle", "cover", 90, {wall = true}), "not through a wall")
  assert(not aims("rifle", "cover", 90, {memory = 500}), "not at an old memory")
end)

case("5_switched_off_with_zero", function()
  FIGHT.suppress_auto_dist = 0
  local far, near = aims("rifle", "cover", 90), aims("rifle", "cover", 60)
  FIGHT.suppress_auto_dist = 100
  assert(not far and near, "0 is the old behaviour")
end)

Q.weapon_kind = real_kind
print(string.format("ALL SUPPRESS RANGE TESTS PASSED (%d/%d)", passed, passed))

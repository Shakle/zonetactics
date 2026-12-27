-- SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/sim_actor_return_fire.lua gamedata/scripts/gw_squad_combat.script
-- Игрок (story id "actor") дальше 60 м: враг, только пока стреляет по бойцу, его отряду или точке.
assert(os.getenv("SIM_SMART_COVER") == "1")
dofile((arg[0]:match("^(.*/)") or "") .. "sim_dynamics.lua")
local F = assert(GW_COMBAT_FIXTURE)
local cb = F.callbacks
gw_squad_combat = F.M
function class(name)
  local env = getfenv(2)
  local cls = {}
  cls.__index = cls
  env[name] = cls
  return function(parent) setmetatable(cls, {__index = parent}) end
end
local function module(name)
  local env = setmetatable({}, {__index = _G})
  setfenv(assert(loadfile((arg[1]:match("^(.*/)") or "") .. name .. ".script")), env)()
  return env
end
function device() return {precache_frame = 0} end
function alife() return {object = function() end} end
sim_tables = {ignore = {}}
local surge, rain, hour = false, 0, 12
local story = {[0] = "actor"}
function get_object_story_id(id) return story[id] end
level.rain_factor = function() return rain end
level.get_time_hours = function() return hour end
xr_conditions = module("xr_conditions")
xr_conditions.surge_started = function() return surge end
xr_gulag = xr_gulag or {}
xr_gulag.get_npc_smart = function() end
xr_combat_ignore = module("xr_combat_ignore")
gw_companion_alert = module("gw_companion_alert")

local x, passed = 500000, 0
local men, actor, foe
local function is_enemy(npc, who) return xr_combat_ignore.is_enemy(npc, who, true) end
local function hit(npc) cb.npc_on_hit_callback(npc, 0.05, nil, actor, 3) end
local function at(dist) actor.pos = F.vec(x, dist) end
local function case(label, test)
  F.reset(); F.Q.reset(); F.routes(nil); F.walls({})
  surge, rain, hour, story = false, 0, 12, {[0] = "actor"}
  x = x + 1000
  local home = F.fresh_id()
  F.smarts[home] = {id = home, is_smart = true, owning_faction = "csky", position = F.vec(x, 0),
    name = function() return "home" end}
  local squad, list = F.squad("guards", x, 0, 2, 1, home)
  squad.assigned_target_id = home
  men = list
  local _, foes = F.enemies(x, 63, 1)
  foe = foes[1]
  -- _g.IsStalker is true for the real actor (clsid.script_actor)
  actor = setmetatable({_id = 0, is_stalker = true, side = foe.side, pos = F.vec(x, 63), wpn = foe.wpn, ammo = foe.ammo}, F.N)
  db.actor = actor
  for _, n in ipairs(men) do n.can_see = false end
  test()
  print("PASS " .. label)
  passed = passed + 1
end

case("silent actor keeps the 60 m limit", function()
  at(59); assert(is_enemy(men[1], actor))
  for _, d in ipairs({61, 75, 100, 150}) do at(d); assert(not is_enemy(men[1], actor), d .. " m") end
end)
case("actor firing from beyond 60 m is an enemy of the victim and of his squad", function()
  for _, d in ipairs({63, 76, 100}) do
    at(d); hit(men[1])
    assert(is_enemy(men[1], actor), "victim, " .. d .. " m")
    assert(is_enemy(men[2], actor), "squadmate, " .. d .. " m")
  end
end)
case("the hit reveals the actor to the victim", function()
  at(63); hit(men[1])
  assert((men[1].injected or 0) > 0, "make_object_visible_somewhen was not called")
end)
case("the limit returns after the fire stops", function()
  at(63); hit(men[1]); assert(is_enemy(men[1], actor))
  F.advance(11000); assert(is_enemy(men[1], actor), "squad stays hot for battle_hot_ms")
  F.advance(1500); assert(not is_enemy(men[1], actor) and not is_enemy(men[2], actor))
  at(59); assert(is_enemy(men[1], actor), "the old rule inside 60 m")
end)
case("fire at night and in heavy rain is answered too, silence is not", function()
  hour, rain = 23, 0.8
  at(63); assert(not is_enemy(men[1], actor))
  hit(men[1]); assert(is_enemy(men[1], actor))
end)
case("200 m cap and surge still win over incoming fire", function()
  at(201); hit(men[1]); assert(not is_enemy(men[1], actor))
  at(63); hit(men[1]); surge = true; assert(not is_enemy(men[1], actor))
end)
case("story NPC and story squad keep their own 60 m limit", function()
  at(63); hit(men[1]); story[men[1]:id()] = "commander"
  assert(not is_enemy(men[1], actor) and is_enemy(men[2], actor))
end)
case("stalker against stalker is unchanged", function()
  for _, d in ipairs({59, 63, 75}) do foe.pos = F.vec(x, d); assert(is_enemy(men[1], foe), d .. " m") end
  foe.pos = F.vec(x, 63); story[foe:id()] = "quest"
  cb.npc_on_hit_callback(men[1], 0.05, nil, foe, 3)
  assert(not is_enemy(men[1], foe), "a story NPC keeps the limit even while firing")
end)
print(passed .. " actor return fire cases passed")

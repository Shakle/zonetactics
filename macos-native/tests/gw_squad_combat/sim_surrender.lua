-- Run the actual NPC update callback, with deterministic chance and distance.
local script = arg[1] or "gamedata/scripts/xrs_kill_wounded.script"
local update, wounded, rolls, surrenders = nil, true, 0, 0
local distance, armed, roll = 1, true, 100

MAX_COUNT_ID_SIZE = 65535
game_object = {enemy = 2}
sim_brain = {actor_faction = "stalker"}
alun_utils = {parse_list = function() return {} end}
xr_statistic = {inc_counter = function() surrenders = surrenders + 1 end}
IsWounded = function() return wounded end
IsWeapon = function() return true end
character_community = function(npc) return npc:character_community() end

local pos = {distance_to = function() return distance end}
db = {actor = {
  id = function() return 0 end,
  active_item = function() return armed and {} end,
  position = function() return pos end
}}
local npc = {
  character_community = function() return "bandit" end,
  relation = function() return game_object.enemy end,
  position = function() return pos end
}
local env = setmetatable({}, {__index = _G})
env.class = function(name) return function() env[name] = {} end end
env.math = setmetatable({random = function()
  rolls = rolls + 1
  return roll
end}, {__index = math})
env.ini_file = function()
  return {
    r_bool_ex = function() return true end,
    r_float_ex = function(_, _, key)
      if key == "actor_cause_surrender_chance" then return 0.65 end
      if key == "actor_cause_surrender_max_dist" then return 5 end
    end
  }
end
env.RegisterScriptCallback = function(name, callback)
  assert(name == "npc_on_update")
  update = callback
end

setfenv(assert(loadfile(script)), env)()
env.on_game_start()
local state = {victim_surrender = MAX_COUNT_ID_SIZE}
distance = 8
update(npc, state)
distance, armed = 1, false
update(npc, state)
assert(rolls == 0, "distance and weapon checks must not consume the attempt")

armed = true
for _ = 1, 10 do update(npc, state) end
assert(rolls == 1 and surrenders == 0, "a refusal must not be rerolled on every update")

wounded = false
update(npc, state)
wounded, roll = true, 65
for _ = 1, 10 do update(npc, state) end
assert(rolls == 2 and surrenders == 1 and state.victim_surrender == 0,
  "a new wound gets a new attempt, including a roll exactly at 65 percent")

wounded = false
update(npc, state)
assert(state.victim_surrender == nil, "the actor's surrender state ends at recovery")
wounded = true
local captive = {victim_surrender = 100}
update(npc, captive)
assert(captive.victim_surrender == 100 and rolls == 2, "an existing NPC captor keeps control")
print("PASS one surrender roll per wound, with eligibility, recovery and captor checks")

-- Exercise the real medkit plugin, including a timer started before a wound.
local path = assert(arg[1])
local T, consumed, checks = 1000, 0, 0
local E = setmetatable({}, {__index = _G})
function class(name)
  local c = {}; c.__index = c
  setmetatable(c, {__call = function(_, ...) local o = setmetatable({}, c); o:__init(...); return o end})
  E[name] = c
end
function time_global() return T end
function RegisterScriptCallback() end
local conf = {enable = true, in_combat = true, out_combat = true, medkit_health = 60, bandage_bleeding = .1}
function ini_file()
  return {r_bool_ex = function(_, _, k, d) if conf[k] ~= nil then return conf[k] end; return d end,
    r_float_ex = function(_, _, k) return conf[k] end}
end
alun_utils = {get_rank_list = function() return {"novice"} end,
  parse_list = function(_, _, key)
    if key == "medkits" then return {"medkit"} end
    if key == "bandages" then return {"bandage"} end
    return {1000, 1000}
  end}
ranks = {get_obj_rank_name = function() return "novice" end}
gw_squad_combat = {wounded_health = function() return 30 end}
function IsWounded(n) return n.lying == true end
setfenv(assert(loadfile(path)), E)()
E.consume_medkit = function(n, item) consumed = consumed + 1; n.health = .9; n.items[item.name] = nil end
local function setup()
  consumed = 0; T = T + 5000; E.on_game_start()
  local n = {health = .5, bleeding = 0, items = {medkit = {name = "medkit"}, bandage = {name = "bandage"}}}
  function n:alive() return not self.dead end
  function n:character_community() return "csky" end
  function n:best_enemy() return self.enemy end
  function n:critically_wounded() return self.critical == true end
  function n:object(k) return self.items[k] end
  local st = {}; E.npc_update(n, st)
  return n, st
end
local function update(n, st, ms) T = T + (ms or 0); E.npc_update(n, st) end
local function case(name, fn) fn(); checks = checks + 1; print("PASS " .. name) end
case("standing injured fighter still uses his own medkit", function()
  local n, st = setup(); n.enemy = {}; update(n, st); update(n, st, 1100)
  assert(consumed == 1 and n.health == .9)
end)
case("peaceful standing fighter still uses his own medkit", function()
  local n, st = setup(); update(n, st); update(n, st, 1100); assert(consumed == 1)
end)
case("a lying wounded fighter cannot start the short heal timer", function()
  local n, st = setup(); n.lying, n.health = true, .15
  for _ = 1, 10 do update(n, st, 1000) end
  assert(consumed == 0 and n.items.medkit and st.eat_medkit.stage == 0)
end)
case("a hit cancels an already pending medkit before consumption", function()
  local n, st = setup(); update(n, st); assert(st.eat_medkit.stage == 1)
  n.health = .15 -- wound manager has not updated yet
  update(n, st, 1100); assert(consumed == 0 and not st.eat_medkit.item and not st.eat_medkit.timer)
end)
case("wounded state takes priority even after HP rose above the threshold", function()
  local n, st = setup(); update(n, st); n.lying = true; update(n, st, 1100); assert(consumed == 0)
end)
case("critical wound animation cannot be interrupted by the short heal timer", function()
  local n, st = setup(); update(n, st); n.critical = true; update(n, st, 1100); assert(consumed == 0)
end)
case("recovered fighter starts a fresh delay instead of reusing an expired timer", function()
  local n, st = setup(); update(n, st); n.health = .1; update(n, st, 1100)
  n.health = .5; update(n, st, 5000); assert(consumed == 0)
  update(n, st, 1100); assert(consumed == 1)
end)
case("a pending bandage also cannot bypass the wounded scheme", function()
  local n, st = setup(); n.items.medkit, n.health, n.bleeding = nil, .8, .4; update(n, st)
  assert(st.eat_medkit.item == "bandage"); n.health = .2; update(n, st, 1100); assert(consumed == 0)
end)
case("dead fighter does not consume a pending medkit", function()
  local n, st = setup(); update(n, st); n.dead = true; update(n, st, 1100); assert(consumed == 0)
end)
print("ALL SELF HEALING CHECKS PASSED (" .. checks .. " cases)")

-- luajit macos-native/tests/xr_camper/far_answer.lua gamedata/scripts/xr_camper.script
-- Пост кемпера исполняет ответ на дальний обстрел; без него - прежняя логика.
local path = assert(arg[1])
function class(name) return function() _G[name] = {} end end
property_evaluator = {}; action_base = {execute = function() end}
local now, sent = 1000, nil
function time_global() return now end
state_mgr = {set_state = function(_, state, _, _, target, extra) sent = {state = state, target = target, extra = extra} end}
utils = {vector_cmp = function() return true end}
move = {crouch = 2}
level = {high_cover_in_direction = function() return 1 end}
function vector() return {set = function(s, v) s.x, s.y, s.z = v.x, v.y, v.z; return s end, sub = function(s) return s end} end
local answer, asked
gw_squad_combat = {far_post_answer = function(_, e, tg) assert(e and tg == now); asked = asked + 1; return answer and answer[1], answer and answer[2], answer and answer[3] end}
assert(loadfile(path))()
local place = {x = 0, y = 0, z = 100}
local function post(sees, on_place, still)
  sent, asked = nil, 0
  local enemy = {id = function() return 0 end, position = function() return place end}
  local npc = {best_enemy = function() return enemy end, see = function() return sees end, alive = function() return true end,
    memory_time = function() return now end, memory_position = function() return place end, position = function() return {x = 0, y = 0, z = 0} end,
    body_state = function() return 1 end, level_vertex_id = function() return 1 end, id = function() return 7 end, best_weapon = function() end}
  local act = setmetatable({object = npc, a = {sniper = false, shoot = "always", idle = 1e9}, stand = true, enemy_position = place, still = still,
    move_mgr = {continue = function() end, update = function() end}}, {__index = action_patrol})
  function act:on_place() return on_place end
  act:execute()
end
local aim = {x = 2, y = 1.2, z = 100}
answer = {"hide_fire", aim, true}; post(false, true)
assert(sent.state == "hide_fire" and sent.target.look_position == aim and sent.extra.gw_fire_target_id == 0)
answer = {"hide_na", aim, false}; post(false, true)
assert(sent.state == "hide_na" and sent.extra.gw_fire_target_id == nil)
answer = nil; post(false, true); assert(asked == 1 and sent.state == "threat_na", "the old post logic")
answer = {"hide_fire", aim, true}
post(true, true); assert(asked == 0 and sent.state == "threat_fire" and sent.target.look_object, "a visible enemy")
post(false, false); assert(asked == 0, "on the way to the post")
-- остановился в шаге от точки: отвечает через полторы секунды, а пока идёт - нет
local still = {since = now, x = 0, y = 0, z = 0, seen = now}
now = now + 1400; post(false, false, still); assert(asked == 0, "stopped just now")
now = now + 200; still.seen = now - 100; post(false, false, still); assert(asked == 1 and sent.state == "hide_fire", "stopped beside the post")
still = {since = now - 5000, x = 1, y = 0, z = 0, seen = now - 100}; post(false, false, still); assert(asked == 0, "walking")
gw_squad_combat.far_post_answer = nil; post(false, true); assert(sent.state == "threat_na")
print("PASS camper far answer")

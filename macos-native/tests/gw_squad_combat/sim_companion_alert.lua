-- SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/sim_companion_alert.lua gamedata/scripts/gw_squad_combat.script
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
function alife() return {} end
function isValidVertex(id) return type(id) == "number" end
sim_tables = {ignore = {}}
xr_conditions = module("xr_conditions")
xr_logic = {pick_section_from_condlist = function(_, _, value) return value end}
axr_companions = module("axr_companions")
xr_combat_ignore = module("xr_combat_ignore")
gw_companion_alert = module("gw_companion_alert")
local beh = module("axr_beh")
local x, passed = 300000, 0
local n, m, enemy, actor, action
local function hire(npc)
  npc.info = {npcx_is_companion = true}
  function npc:has_info(key) return self.info[key] == true end
  function npc:give_info_portion(k) self.info[k] = true end
  function npc:disable_info_portion(k) self.info[k] = nil end
  axr_companions.non_task_companions[npc:id()] = true
  local st = db.storage[npc:id()]
  st.active_scheme, st.beh = "beh", {wait_animation = "guard"}
  npc.can_see = false
end
local function case(label, test)
  F.reset()
  x = x + 500
  axr_companions.non_task_companions = {}
  xr_combat_ignore.fighting_with_actor_npcs = {}
  local _, team = F.squad("escorts", x, 0, 2, 1)
  n, m = team[1], team[2]
  hire(n); hire(m)
  local _, foes = F.enemies(x, 120, 1)
  enemy = foes[1]
  enemy.gun_state = 12
  function enemy:direction() return F.vec(0, -1) end
  actor = setmetatable({_id = 0, side = n.side, pos = F.vec(x, 0)}, F.N)
  db.actor = actor
  action = setmetatable({object = n, st = db.storage[n:id()].beh}, beh.action_beh)
  test()
  print("PASS " .. label)
  passed = passed + 1
end
local function hit_actor() cb.actor_on_hit_callback(actor, 0.1, nil, enemy, 1) end
local function hear(kind)
  local pos = kind == "WPN_hit" and n.pos or enemy.pos
  cb.npc_on_hear_callback(n, enemy:id(), kind or "WPN_shoot", pos:distance_to_sqr(n.pos), 1, pos)
end
case("120m shooter, repeat burst, no tactical role or forced sight", function()
  hit_actor()
  assert(n.injected == 1 and m.injected == 1 and not n:see(enemy))
  assert(not F.M.get_role(n:id()) and not n.state and not n.dest)
  n.enemy = nil
  hit_actor()
  assert(n.injected == 1)
  F.advance(1600); hit_actor()
  assert(n.injected == 2)
end)
case("hit on escort alerts partner and victim", function()
  cb.npc_on_hit_callback(n, 0.1, nil, enemy, 1)
  assert(n.injected == 1 and m.injected == 1)
end)
case("visual contact shared between hired squads only", function()
  local _, others = F.squad("second", x, 4, 1, 1)
  hire(others[1])
  enemy.pos.z = 65
  F.engage({n}, {enemy})
  cb.npc_on_update(n, db.storage[n:id()])
  assert(not m.injected and not others[1].injected, "stale memory was relayed")
  F.advance(3100); n.can_see = true
  cb.npc_on_update(n, db.storage[n:id()])
  assert(m.injected == 1 and others[1].injected == 1 and not n.injected)
end)
case("wall prevents transfer", function()
  F.walls({{x-10, 4, x+10, 4, 4}})
  hit_actor()
  assert(not n.injected and not m.injected)
end)
case("quest follower and stale registry entry excluded", function()
  axr_companions.non_task_companions[n:id()] = nil
  m.info.npcx_is_companion = false
  -- With the flag gone the normal allied alert still applies to friends.
  function m:relation(o) return o:id() == 0 and 1 or F.N.relation(self, o) end
  axr_companions.non_task_companions[999] = true
  hit_actor()
  assert(not n.injected and not m.injected)
end)
case("hold fire and defend actor only", function()
  axr_companions.set_companion_to_ignore_combat_state(n)
  axr_companions.set_companion_to_attack_only_actor_combat_enemy_state(m)
  cb.npc_on_hit_callback(n, 0.1, nil, enemy, 1)
  assert(not n.injected and not m.injected)
  hit_actor()
  assert(not n.injected and m.injected == 1)
  assert(not xr_combat_ignore.fighting_with_actor_npcs[enemy:id()])
  assert(xr_conditions.is_enemy_fighting_actor(enemy, m))
  F.advance(5100)
  assert(not xr_conditions.is_enemy_fighting_actor(enemy, m))
end)
case("stealth close vs distant enemy and confirmed attacker", function()
  n.info.npcx_beh_substate_stealth = true
  assert(not xr_combat_ignore.is_enemy(n, enemy, true))
  enemy.pos.z = 15
  assert(xr_combat_ignore.is_enemy(n, enemy, true))
  enemy.pos.z = 120
  xr_combat_ignore.fighting_with_actor_npcs[enemy:id()] = true
  hit_actor()
  assert(n.injected == 1)
end)
case("distance limits and existing enemy", function()
  n.pos.z = 36
  m.enemy = n
  hit_actor()
  assert(not n.injected and not m.injected)
  n.pos.z = 0; m.enemy = nil; enemy.pos.z = 180
  F.advance(1600); hit_actor()
  assert(not n.injected and not m.injected)
end)
case("pursuit limit only for unseen shared contact while following", function()
  hit_actor()
  n.pos.z = 40
  assert(not xr_combat_ignore.is_enemy(n, enemy, true))
  n.can_see = true
  assert(xr_combat_ignore.is_enemy(n, enemy, true))
  n.can_see = false
  n.info.npcx_beh_wait = true
  assert(xr_combat_ignore.is_enemy(n, enemy, true))
  n.info.npcx_beh_wait = nil
  enemy.pos.z = 50
  assert(xr_combat_ignore.is_enemy(n, enemy, true))
  enemy.pos.z = 120
  axr_companions.non_task_companions[n:id()] = nil
  assert(xr_combat_ignore.is_enemy(n, enemy, true))
end)
case("wounded, talking, patrol and scripted ignore", function()
  n.lying = true
  m.is_talking = function() return true end
  hit_actor()
  assert(not n.injected and not m.injected)
  n.lying = false; m.is_talking = nil
  n.info.npcx_beh_patrol_mode = true
  db.storage[m:id()].overrides = {combat_ignore = {condlist = "always"}}
  F.advance(1600); hit_actor()
  assert(not n.injected and not m.injected)
end)
case("neutral, dead and zero damage", function()
  cb.actor_on_hit_callback(actor, 0, nil, enemy, 1)
  enemy.side = n.side; hit_actor()
  enemy.side = "renegade"; enemy.dead = true; hit_actor()
  assert(not n.injected and not m.injected)
end)
case("unrelated gunfire, reload and hold fire", function()
  hear("WPN_reload")
  enemy.direction = function() return F.vec(1, 0) end
  hear()
  assert(not action.st.escort_watch)
  n.info.npcx_beh_ignore_actor_enemies = true
  enemy.direction = function() return F.vec(0, -1) end
  hear()
  assert(not action.st.escort_watch and not n.injected)
end)
case("waiting escort faces fixed sound sector without leaving point", function()
  n.info.npcx_beh_wait = true
  hear()
  enemy.pos.z = 200
  action:beh_wait()
  assert(n.state == "hide_na" and n.target.look_position.z == 120 and not n.dest and not n.injected)
  F.advance(2500)
  assert(not gw_companion_alert.watch(action, true) and not action.st.escort_watch)
end)
case("follow takes nearby cover once and yields when player leaves", function()
  local vid = n:level_vertex_id()
  n.pos.z = 3
  local calls = 0
  function n:best_cover()
    calls = calls + 1
    return {level_vertex_id = function() return vid end}
  end
  hear(); action:beh_move(); action:beh_move()
  assert(calls == 1 and n.dest == vid and n.state == "sneak_run" and not n.injected)
  actor.pos.z = -15
  assert(not gw_companion_alert.watch(action, false))
end)
case("impact gives no shooter direction, dismissal cancels watch", function()
  hear("WPN_hit"); action:beh_move()
  assert(n.state == "hide_na" and not n.target and not n.injected and not n.dest)
  axr_companions.non_task_companions[n:id()] = nil
  assert(not gw_companion_alert.watch(action, false))
end)
case("explicit move and new ceasefire order override a pending sound reaction", function()
  hear()
  action.st.rally_lvid = n:level_vertex_id()
  assert(action.st.escort_watch and not gw_companion_alert.watch(action, false))
  action.st.rally_lvid = nil
  F.advance(3000); hear()
  axr_companions.set_companion_to_ignore_combat_state(n)
  assert(action.st.escort_watch and not gw_companion_alert.watch(action, false))
  assert(not n.state and not n.dest and not n.injected)
end)
case("ordinary friend retains the vanilla allied alert alongside a hired escort", function()
  axr_companions.non_task_companions[m:id()] = nil
  m.info.npcx_is_companion = false
  hit_actor()
  assert(m.injected == 1 and n.injected == 1)
  assert(not db.storage[m:id()].beh.escort_contact and db.storage[n:id()].beh.escort_contact)
end)
print("ALL COMPANION CHECKS PASSED (" .. passed .. " cases)")

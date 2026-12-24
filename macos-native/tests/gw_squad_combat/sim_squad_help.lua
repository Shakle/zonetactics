-- Real coordinator + real healing scheme: native post combat reaches a jobless medic.
assert(os.getenv('SIM_SMART_COVER') == '1')
local base = arg[0]:match('^(.*/)') or ''
dofile(base .. 'sim_dynamics.lua')
local F = GW_COMBAT_FIXTURE
assert(type(F.M.squad_fighting) == 'function', 'confirmed squad engagement API is required')
F.reset()
local squad, men = F.squad('medics', 140000, 0, 3, 1)
local _, foes = F.enemies(140000, 25, 1)
local helper, post, patient, enemy = men[1], men[2], men[3], foes[1]
post.enemy = enemy
assert(not F.M.fighting_now(helper), 'fixture: helper has neither native target nor squad role')
assert(F.M.squad_fighting(helper), 'a native camper teammate confirms engagement without a scripted role')
post.can_see = false
assert(not F.M.squad_fighting(helper), 'stale unseen native target without actual shots is not proof')
post.can_see = true; enemy.side = post.side
assert(not F.M.squad_fighting(helper), 'a stale target after relation change cannot confirm battle')
enemy.side = 'enemy'; enemy.lying = true
assert(not F.M.squad_fighting(helper), 'a helpless wounded enemy does not hold the squad in battle')
enemy.lying = false; post.dead = true
assert(not F.M.squad_fighting(helper), 'a dead squadmate cannot confirm battle')
post.dead = false; post.lying = true
assert(not F.M.squad_fighting(helper), 'a helpless wounded teammate cannot confirm battle')
post.lying = false
local member = table.remove(squad.members, 2)
assert(not F.M.squad_fighting(helper), 'removed squadmates are not inherited from cached membership')
table.insert(squad.members, 2, member)
local enemy_id = enemy._id
enemy._id = 0
assert(F.M.squad_fighting(helper), 'a visible hostile actor also confirms engagement')
enemy._id = 41999; enemy.is_stalker = false
local old_monster = IsMonster; IsMonster = function(o) return o == nil and false or rawequal(o, enemy) end
assert(F.M.squad_fighting(helper), 'a visible hostile mutant also confirms engagement')
IsMonster = old_monster; enemy.is_stalker = true
enemy._id = enemy_id
post.can_see = false
F.Q.track(post, F.time(), true); F.Q.sample(post, F.time())
F.advance(250); post.ammo[1] = post.ammo[1] - 1; F.Q.sample(post, F.time())
assert(F.M.squad_fighting(helper), 'actual teammate fire confirms battle during a brief loss of sight')
F.advance(6000)
assert(not F.M.squad_fighting(helper), 'past teammate fire expires')
local roles
for i = 1, 40 do local k, v = debug.getupvalue(F.M.get_role, i); if k == 'roles' then roles = v; break end end
assert(roles)
post.enemy = nil; post.can_see = true
roles[post:id()] = {role = 'cover', target_id = enemy:id(), expire = F.time() + 500}
assert(F.M.squad_fighting(helper), 'a visible coordinated target works without a native target')
F.advance(1000)
assert(not F.M.squad_fighting(helper), 'an expired teammate role cannot keep aid blocked')
roles[post:id()] = nil; post.enemy = enemy
local _, extra = F.enemies(140010, 35, 1)
local hidden_enemy = extra[1]
post.enemy = hidden_enemy
post.see = function(_, who) return rawequal(who, enemy) end
roles[post:id()] = {role = 'cover', target_id = enemy:id(), expire = F.time() + 500}
assert(F.M.squad_fighting(helper), 'a hidden native target cannot hide a different visible role target')
roles[post:id()] = nil; post.see = nil; post.enemy = enemy
post.critically_wounded = function() return true end
assert(not IsWounded(post) and not F.M.squad_fighting(helper), 'native critical wounds are excluded even when IsWounded returns false')
post.critically_wounded = nil
enemy.critically_wounded = function() return true end
assert(not IsWounded(enemy) and not F.M.squad_fighting(helper), 'a critical target is not a confirmed threat')
enemy.critically_wounded = nil

-- Load healing in its own scheme namespace while keeping the real coordinator.
local H = setmetatable({gw_squad_combat = F.M}, {__index = _G})
H.ini_file = function() return {r_bool_ex = function(_, _, k) return k == 'help_in_combat' end,
  r_float_ex = function() return 2 end} end
H.alun_utils = {collect_sections = function() return {} end}
H.xr_danger = {has_danger = function() return false end}
H.alife = function() return {} end
H.class = function(name) return function(parent)
  local cls = {}; cls.__index = cls; setmetatable(cls, {__index = parent}); H[name] = cls
end end
local treatment_state = 'help_victim_2'
H.state_mgr = {get_state = function() return treatment_state end,
  set_state = function(_, s) treatment_state = s end}
helper.get_visual_name = function() return 'guard' end
patient.lying = true; patient.pos = F.vec(140000, 20)
local healed = 0
db.actor = {}
H.alife = function() return {create = function() healed = healed + 1 end} end
H.xr_sound = {set_sound_play = function() end}; H.xr_wounded = {unlock_medkit = function() end}
local scripts = arg[1]:match('^(.*)/[^/]+$')
local chunk = assert(loadfile(arg[3] or scripts .. '/xr_help_wounded.script')); setfenv(chunk, H); chunk()
local function select_patient()
  local st = {help_wounded_enabled = true, selected_id = patient:id()}
  db.storage[patient:id()].wounded = {not_for_help = false}
  db.storage[patient:id()].wounded_already_selected = helper:id()
  db.storage[helper:id()].help_wounded = st
  return st, setmetatable({object = helper, a = st}, {__index = H.evaluator_wounded_exist})
end
local st, evaluator = select_patient()
assert(not evaluator:evaluate() and not st.selected_id and
  not db.storage[patient:id()].wounded_already_selected, 'native teammate combat cancels distant treatment and its reservation')
assert(treatment_state == 'idle', 'the unsafe healing animation is interrupted')
helper.enemy = hidden_enemy; hidden_enemy.can_see = false
st, evaluator = select_patient()
assert(not evaluator:evaluate() and not st.selected_id, 'a hidden personal enemy cannot override a teammate confirmed fight')
helper.enemy = nil
st = select_patient(); treatment_state = 'help_victim_2'; H.help_wounded(helper)
assert(healed == 0 and not st.selected_id, 'native teammate combat is rechecked by the medkit callback')
patient.pos = F.vec(helper.pos.x, helper.pos.z + 2)
st, evaluator = select_patient()
assert(evaluator:evaluate(), 'nearby aid remains allowed during native teammate combat')
patient.pos = F.vec(140000, 20); post.enemy = nil
helper.can_see = false; post.can_see = false
st, evaluator = select_patient()
assert(evaluator:evaluate(), 'treatment resumes after the confirmed fight ends')
enemy.gun_state = 12; enemy.direction = function() return F.vec(1, 0) end
db.OnlineStalkers = {helper:id()}
F.callbacks.npc_on_hear_callback(helper, enemy:id(), 'WPN_shoot', 25^2, 1, enemy.pos)
assert(F.M.combat_active(helper), 'fixture: an audible sound gives readiness')
assert(not F.M.squad_fighting(helper), 'audible sound alone is not confirmed squad combat')
st, evaluator = select_patient()
assert(evaluator:evaluate(), 'a sound alarm alone does not cancel safe treatment')
F.M.on_game_start()
assert(not F.M.squad_fighting(helper), 'load/reset does not retain a confirmed engagement')
print('PASS confirmed native squad combat, lifecycle, actor/mutant and real healing evaluator/callback')

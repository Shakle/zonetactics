-- Stateful regression tests against the real scheme; arg[1] is the script under test.
function class(name) return function(parent)
 local c={};c.__index=c;setmetatable(c,{__index=parent});_G[name]=c
end end
property_evaluator={};action_base={execute=function() end,finalize=function() end}
function ini_file() return {r_bool_ex=function(_,_,key) return key=='help_in_combat' or key=='use_new_anim' end,
 r_float_ex=function(_,_,key) if key=='always_help_distance' then return 900 end;return 2 end} end
alun_utils={collect_sections=function() return {} end}
xr_danger={has_danger=function() return false end}
local fighting=false;gw_squad_combat={fighting_now=function() return fighting end,squad_fighting=function() return false end}
game_object={enemy=2,level_path=1};db={storage={}}
function alife() return {} end
level={};function IsStalker() return true end
function IsWounded(o) return o.wounded==true end
local function point(x) return {x=x,y=0,z=0,distance_to_sqr=function(self,p) return (self.x-p.x)^2 end} end
local seen=true;local foe={see=function() return seen end,alive=function() return true end,wounded=false}
local helper={id=function() return 1 end,alive=function() return true end,wounded=false,
 get_visual_name=function() return 'guard' end,best_enemy=function(self) return self.enemy end,
 relation=function(_,who) return who==foe and 2 or 0 end,position=function() return point(0) end,
 level_vertex_id=function() return 1 end,path_type=function() return 1 end,set_dest_level_vertex_id=function() end}
local patient={id=function() return 2 end,alive=function(self) return not self.dead end,wounded=true,
 position=function(self) return point(self.x) end,x=20}
local state='assault';state_mgr={get_state=function() return state end,set_state=function(_,s) state=s end}
utils={send_to_nearest_accessible_vertex=function(_,v) return v end}
assert(loadfile(arg[1]))()
local function reset(x)
 fighting=false;seen=true;helper.enemy=nil;patient.x=x or 20;patient.dead=false;state='assault'
 db.storage[2]={object=patient,wounded={not_for_help=false},wounded_already_selected=1}
 return {help_wounded_enabled=true,selected_id=2,vertex_position=point(patient.x),vertex_id=123}
end
local function ev(st) return setmetatable({object=helper,a=st},{__index=evaluator_wounded_exist}) end
local function act(st) return setmetatable({object=helper,a=st},{__index=action_help_wounded}) end
local st=reset();helper.enemy=foe
assert(not ev(st):evaluate() and not st.selected_id and not db.storage[2].wounded_already_selected,
 'existing exposed patient must release reservation on enemy contact')
st=reset();helper.enemy=foe;state='help_victim_2';act(st):execute()
assert(not st.selected_id and not db.storage[2].wounded_already_selected and state=='idle',
 'an unsafe in-progress animation is interrupted before it can return early')
st=reset();helper.enemy=foe;act(st):execute()
assert(not st.selected_id and not db.storage[2].wounded_already_selected,'action rechecks when evaluator is not called')
st=reset(2);helper.enemy=foe;assert(ev(st):evaluate() and st.selected_id,'help within 3 m remains allowed in combat')
st=reset();helper.enemy=foe;seen=false;assert(ev(st):evaluate() and st.selected_id,'help behind cover remains allowed')
st=reset();fighting=true;assert(not ev(st):evaluate() and not st.selected_id,'squad combat without native target releases distant patient')
st=reset(2);fighting=true;assert(ev(st):evaluate(),'nearby help allowed in squad combat')
st=reset();assert(ev(st):evaluate(),'alert without true combat does not cancel treatment')
st=reset();foe.wounded=true;helper.enemy=foe;assert(ev(st):evaluate(),'a wounded former enemy is not an active threat')
fighting=true;assert(not ev(st):evaluate(),'an actual squad fight still blocks distant aid even if best enemy is wounded')
foe.wounded=false
st=reset();db.storage[2].wounded.not_for_help=true;assert(not ev(st):evaluate() and not st.selected_id,
 'a previously chosen patient that becomes ineligible is released')
st=reset();db.storage[2].wounded_already_selected=99;act(st):finalize()
assert(db.storage[2].wounded_already_selected==99,'finalization cannot steal another helper reservation')
st=reset();db.storage[2].wounded_already_selected=99;assert(not ev(st):evaluate() and db.storage[2].wounded_already_selected==99,
 'a different helper reservation is not erased')
st=reset();patient.dead=true;state='help_wounded';act(st):execute()
assert(not st.selected_id and state=='idle','invalid patient interrupts animation')
st=reset();st.selected_id=nil;st.nearest_id=2;st.nearest_vertex=123;st.nearest_position=point(20);st.index=1
 db.storage[2].wounded_already_selected=nil;db.OnlineStalkers={};helper.enemy=foe
assert(not ev(st):find_valid_target() and not st.selected_id and not db.storage[2].wounded_already_selected,
 'an old scan candidate cannot be claimed after combat begins')
st=reset();helper.enemy=foe;state='help_victim_2';db.actor={};db.storage[1]={help_wounded=st}
help_wounded(helper)
assert(not st.selected_id and not db.storage[2].wounded_already_selected and state=='idle',
 'the animation callback rechecks contact before spawning a medkit')
st=reset(2);helper.enemy=foe;state='help_victim_2';db.storage[1]={help_wounded=st}
local created=0;alife=function() return {create=function() created=created+1 end} end
-- The script captures alife at load time; replace its upvalue for this isolated callback.
for i=1,20 do local name=debug.getupvalue(help_wounded,i);if not name then break end
 if name=='alife' then debug.setupvalue(help_wounded,i,alife) end end
xr_sound={set_sound_play=function() end};xr_wounded={unlock_medkit=function() end}
patient.level_vertex_id=function() return 1 end;patient.game_vertex_id=function() return 1 end
helper.character_rank=function() return 100 end;helper.set_character_rank=function() end
help_wounded(helper)
assert(created==1 and not st.selected_id and not db.storage[2].wounded_already_selected,
 'a safe nearby animation callback still treats its patient exactly once')

-- Non-grenade danger (attack_sound) must not abort close combat help; grenade danger must abort it.
local danger_kind = 3 -- danger_object.attack_sound (anything ~= grenade=0)
danger_object = {grenade = 0, attack_sound = 3}
xr_danger.has_danger = function() return true end
helper.best_danger = function() return {type = function() return danger_kind end} end
st = reset(2); helper.enemy = foe; state = 'help_victim_2'
assert(ev(st):evaluate() and st.selected_id == 2, 'non-grenade danger must not cancel safe nearby aid')
danger_kind = danger_object.grenade
assert(not ev(st):evaluate() and not st.selected_id and state == 'idle', 'grenade danger must cancel aid')
xr_danger.has_danger = function() return false end; helper.best_danger = nil

-- Adjacent-vertex proximity (<=1.5m same floor) triggers healing animation even if vertex_id ~= lvid
st = reset(1.2); st.vertex_id = 999; state = 'run'
helper.best_weapon = function() return nil end; helper.active_item = function() return nil end
helper.weapon_unstrapped = function() return false end; helper.set_character_rank = function() end
helper.character_rank = function() return 100 end
act(st):execute()
assert(state == 'help_victim_1' or state == 'help_victim_2' or state == 'help_wounded',
 'adjacent-vertex proximity (1.2m) must start treatment animation even when patient occupies target vertex')

-- Atomic eat_medkit call when exposed by xr_wounded
local ate = 0
xr_wounded.eat_medkit = function(o) ate = ate + 1; o.wounded = false end
st = reset(2); helper.enemy = foe; state = 'help_victim_2'; db.storage[1] = {help_wounded = st}
help_wounded(helper)
assert(ate == 1 and patient.wounded == false and not st.selected_id and not db.storage[2].wounded_already_selected,
 'help_wounded must clear wounded state atomically via xr_wounded.eat_medkit')

-- Batched scan & squadmate priority under large db.OnlineStalkers populations (150 NPCs)
MAX_U32_TYPE_SIZE = 4294967295
utils.vector_copy_by_val = function(p) return point(p.x) end
utils.level_vertex_position = function() return point(4) end
level.vertex_id = function() return 10 end
helper.accessible = function() return true end
alife_object = function(id) return {id = id} end
patient.x = 4
patient.wounded = true
patient.alive = function() return true end
local saved_stalkers = db.OnlineStalkers
db.OnlineStalkers = {}
for idx = 1001, 1150 do
  local sid = (idx == 1145) and 2 or idx
  db.OnlineStalkers[#db.OnlineStalkers + 1] = sid
  if sid ~= 2 then
    local healthy = {id = function() return sid end, alive = function() return true end, wounded = false, position = function() return point(50) end}
    db.storage[sid] = {object = healthy, wounded = {not_for_help = false}}
  end
end
st = reset(4); st.selected_id = nil; db.storage[2].wounded_already_selected = nil; st.index = 1
local ev_scan = ev(st)
local evals = 0
local claimed = false
while evals < 10 do
  evals = evals + 1
  if ev_scan:evaluate() then claimed = true; break end
end
assert(claimed and st.selected_id == 2 and evals <= 10,
  string.format('batched scan must claim wounded ally within <=10 evals among 150 online stalkers, claimed=%s evals=%d', tostring(claimed), evals))

-- Same-squad patient must be claimed in 1 evaluation regardless of OnlineStalkers position
local sq_obj = {squad_members = function() local sent = false; return function() if not sent then sent = true; return {id = 2} end end end}
get_object_squad = function(who) return who == helper and sq_obj or nil end
st = reset(4); st.selected_id = nil; db.storage[2].wounded_already_selected = nil; st.index = 1
assert(ev(st):evaluate() and st.selected_id == 2, 'own wounded squadmate must be claimed immediately on first eval')
get_object_squad = nil
db.OnlineStalkers = saved_stalkers

-- Overnight Step 2 checks: other_able==1 branch, 13m point_blank enemy LOS, and dedicated medic vs rifleman priority
do
  local p2_sq_members = {}
  local p2_sq = {
    section_name = function() return 'stalker_sim_squad_novice' end,
    squad_members = function()
      local i = 0
      return function() i = i + 1; return p2_sq_members[i] end
    end
  }
  local p2_med_sq = {
    section_name = function() return 'stalker_sim_squad_medic' end,
    squad_members = function()
      local i = 0
      return function() i = i + 1; return p2_sq_members[i] end
    end
  }
  local mate = {
    id = function() return 3 end, alive = function() return true end, wounded = false,
    position = function() return point(1) end, see = function() return false end,
    active_item = function() return true end, best_enemy = function() return foe end,
    object = function() return nil end, get_visual_name = function() return 'guard' end
  }
  db.storage[3] = {object = mate}
  foe.position = function() return point(30) end

  -- Case A: other_able == 1 (helper + mate + wounded patient), rifleman (non-dedicated) in hot combat
  -- Patient at 3m -> allowed (<= 4m hot); patient at 11m -> blocked (> 4m)
  get_object_squad = function(who) return p2_sq end
  p2_sq_members = {{id = 1}, {id = 2}, {id = 3}}
  db.OnlineStalkers = {1, 2, 3}
  helper.object = function() return nil end
  helper.see = function() return true end
  foe.see = function() return true end
  st = reset(3); helper.enemy = foe
  assert(ev(st):evaluate() == true, 'other_able==1 must allow very close <=4m hot revive')
  st = reset(11); helper.enemy = foe
  assert(ev(st):evaluate() == false, 'other_able==1 non-medic must NOT sprint 11m leaving single rifleman alone under fire')

  -- Case B: dedicated medic (_sim_squad_medic) with other_able == 1 allows 9m hot revive
  get_object_squad = function(who) return who == helper and p2_med_sq or p2_sq end
  st = reset(9); helper.enemy = foe
  assert(ev(st):evaluate() == true, 'dedicated medic with 1 able mate covering allows 9m combat revive')

  -- Case C: 13m point_blank enemy LOS (foe at 11m from patient AND foe sees patient while helper sees foe) blocks revive
  get_object_squad = function(who) return p2_med_sq end
  foe.position = function() return point(20) end -- enemy at x=20, patient at x=9 -> dist = 11m <= 13m
  st = reset(9); helper.enemy = foe; foe.see = function() return true end; helper.see = function() return true end
  assert(ev(st):evaluate() == false, '11m direct enemy LOS on patient + helper seeing enemy must block reckless point_blank revive')

  -- Behind cover (foe cannot see patient) -> allowed
  foe.see = function(_, tgt) return tgt ~= patient end
  st = reset(9); helper.enemy = foe
  assert(ev(st):evaluate() == true, 'same 11m distance behind cover (enemy does not see patient) allows revive')

  get_object_squad = nil
  db.OnlineStalkers = saved_stalkers
  db.storage[3] = nil
end

-- Regression 2026-11-30: medic must exit help_victim_* after revive and must not stay stuck on stale state
st = reset(1.2); st.selected_id = 2; helper.enemy = nil; state = 'run'
act(st):execute()
assert(state == 'help_victim_2' or state == 'help_victim_1' or state == 'help_wounded', 'should enter help animation')
db.storage[1] = {help_wounded = st}
help_wounded(helper)
assert(state == 'idle', 'help_wounded callback must clear help_victim_* state on medic immediately, got ' .. tostring(state))

-- Stale help_victim_2 (from previous patient, healing_id ~= selected_id) must NOT trigger early return stall
patient.wounded = true
st = reset(8); st.vertex_id = 999; state = 'help_victim_2'; st.healing_id = 999
act(st):execute()
assert(state == 'run', 'stale help_victim_* must reset and approach patient instead of returning early stuck, got ' .. tostring(state))

-- Regression Wave 4: no premature 600ms abort while state_mgr starts help_victim_2, completed kneel revives on first heal,
-- and massed allies (other_able >= 3) + action_danger_planner allow combat revives
do
  local tg_now = 2200
  local orig_tg = _G.time_global
  _G.time_global = function() return tg_now end

  -- 1) At t = 1200ms after heal start with anim_marker == nil, must NOT cancel/restart help_victim_2
  st = reset(1.2); helper.enemy = nil; state = 'help_victim_2'
  st.healing_id = 2; st.heal_started_at = 1000
  db.storage[1] = {help_wounded = st, state_mgr = {animation = {states = {anim_marker = nil}}}}
  act(st):execute()
  assert(st.healing_id == 2 and state == 'help_victim_2',
    'must keep in-progress help_victim_2 at 1200ms while state_mgr transitions (no double heal)')

  -- 2) Completed kneel (st.healing_id == selected_id, dist=2.4m) revives on FIRST callback even when foe peeks at 11m
  st = reset(2.4); st.healing_id = 2; helper.enemy = foe; state = 'help_victim_2'
  foe.position = function() return point(13) end
  foe.see = function() return true end; helper.see = function() return true end
  db.storage[1] = {help_wounded = st}
  ate = 0; patient.wounded = true
  help_wounded(helper)
  assert(ate == 1 and patient.wounded == false and not st.selected_id and state == 'idle',
    'completed kneel animation must apply heal once without discarding first injection')

  -- 3) Massed allies (other_able >= 3 across OnlineStalkers) allows 10m combat revive without mutual better_helper deadlock
  local m_sq_members = {{id = 1}, {id = 2}, {id = 3}}
  local m_sq = {
    section_name = function() return 'stalker_sim_squad_novice' end,
    squad_members = function() local i = 0; return function() i = i + 1; return m_sq_members[i] end end
  }
  local eng_foe = {see = function() return true end, alive = function() return true end, wounded = false}
  local eng_mate = {
    id = function() return 3 end, alive = function() return true end, wounded = false,
    position = function() return point(2) end,
    see = function(_, o) return o == eng_foe end,
    best_enemy = function() return eng_foe end,
    relation = function(_, o) return o == eng_foe and 2 or 0 end,
    active_item = function() return true end, object = function() return nil end, get_visual_name = function() return 'guard' end
  }
  local cross1 = {
    id = function() return 11 end, alive = function() return true end, wounded = false,
    position = function() return point(14) end,
    see = function() return false end, best_enemy = function() return nil end,
    active_item = function() return true end, object = function() return nil end, get_visual_name = function() return 'guard' end
  }
  local cross2 = {
    id = function() return 12 end, alive = function() return true end, wounded = false,
    position = function() return point(15) end,
    see = function() return false end, best_enemy = function() return nil end,
    active_item = function() return true end, object = function() return nil end, get_visual_name = function() return 'guard' end
  }
  db.storage[3] = {object = eng_mate}
  db.storage[11] = {object = cross1, help_wounded = {help_wounded_enabled = false}}
  db.storage[12] = {object = cross2, help_wounded = {help_wounded_enabled = false}}
  db.OnlineStalkers = {1, 2, 3, 11, 12}
  get_object_squad = function() return m_sq end
  foe.position = function() return point(28) end
  helper.position = function() return point(0) end
  st = reset(10); helper.enemy = foe; patient.wounded = true
  assert(ev(st):evaluate() == true,
    'massed allies (other_able>=3) must allow 10m combat revive without deadlock from mate engaged with own enemy')

  -- 4) configure_actions must add wounded_exist == false precondition to stalker_ids.action_danger_planner
  local preconds = {}
  world_property = function(k, v) return {k = k, v = v} end
  xr_evaluators_id = {sidor_wounded_base = 100, wounded_exist = 200}
  xr_actions_id = {state_mgr = 300, alife = 400}
  stalker_ids = {action_combat_planner = 500, action_danger_planner = 600}
  local fake_mgr = {
    action = function(_, id)
      preconds[id] = preconds[id] or {}
      return {add_precondition = function(_, p) preconds[id][#preconds[id] + 1] = p end}
    end
  }
  local cfg_npc = {
    get_visual_name = function() return 'guard' end,
    motivation_action_manager = function() return fake_mgr end
  }
  configure_actions(cfg_npc, nil, nil, nil, nil, {action = {add_precondition = function() end}})
  local danger_ok = false
  for _, p in ipairs(preconds[600] or {}) do
    if p.k == 200 and p.v == false then danger_ok = true end
  end
  assert(danger_ok, 'configure_actions must add wounded_exist==false precondition to action_danger_planner')

  get_object_squad = nil
  db.OnlineStalkers = saved_stalkers
  db.storage[3], db.storage[11], db.storage[12] = nil, nil, nil
  _G.time_global = orig_tg
end

-- Wave 5: base-gate / doorway approach near_patient widen, stall heal fallback, rotation & bounded unreachable release
do
  local orig_tg = _G.time_global
  local orig_path_fail = helper.is_builded_path_failed
  local now = 10000
  _G.time_global = function() return now end

  -- 1) Helper stopped at 1.8m (d2=3.24 <= 4.0) with different vertex starts healing immediately
  st = reset(1.8); st.vertex_id = 999; helper.enemy = nil; state = 'run'
  act(st):execute()
  assert(state == 'help_victim_1' or state == 'help_victim_2' or state == 'help_wounded',
    '1.8m blocked-gate proximity must start help animation immediately, got ' .. tostring(state))

  -- 2) Helper stalled at 2.8m (d2=7.84 <= 9.61) for >=1100ms enters help animation instead of poking in place
  st = reset(2.8); st.vertex_id = 999; helper.enemy = nil; state = 'run'
  now = 10000; act(st):execute()
  assert(state == 'run', 'initial tick at 2.8m without stall approaches first, got ' .. tostring(state))
  now = 11200; act(st):execute()
  assert(state == 'help_victim_1' or state == 'help_victim_2' or state == 'help_wounded',
    'stalled helper at 2.8m after 1.2s must enter help animation instead of poking, got ' .. tostring(state))

  -- 3) Helper stalled at 6.0m rotates approach once at 2.1s and releases patient + sets unreachable_until at 4.3s
  st = reset(6.0); st.vertex_id = 999; helper.enemy = nil; state = 'run'
  now = 20000; act(st):execute()
  assert(st.selected_id == 2 and (st.approach_rot or 0) == 0, 'initial distant tick keeps selection cleanly')
  now = 22100; act(st):execute()
  assert(st.selected_id == 2 and st.approach_rot == 1, 'first 2s stall at 6m rotates approach vertex')
  now = 24200; act(st):execute()
  assert(st.selected_id == nil and db.storage[2].wounded_already_selected == nil and
    st.unreachable_until and st.unreachable_until[2] and st.unreachable_until[2] > now,
    'repeated 4.2s approach stall must release reservation and mark patient unreachable')
  assert(not ev(st):evaluate(), 'evaluator must skip patient during unreachable cooldown')

  helper.is_builded_path_failed = orig_path_fail
  _G.time_global = orig_tg
end

print('PASS contact cancellation, ownership, animation, callback, cover, danger, proximity and atomic heal cases')

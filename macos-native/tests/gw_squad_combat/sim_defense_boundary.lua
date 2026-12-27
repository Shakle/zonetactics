assert(os.getenv('SIM_SMART_COVER') == '1')
local base=arg[0]:match('^(.*/)') or ''
dofile(base..'sim_dynamics.lua')
local F=assert(GW_COMBAT_FIXTURE)
local V=F.vec
local x=300000
F.reset();F.Q.reset();F.routes(nil);F.walls({});F.native_rays(false)
local id=F.fresh_id()
F.smarts[id]={id=id,is_smart=true,owning_faction='csky',position=V(x,0),name=function()return 'home'end}
local sq,men=F.squad('guard',x,55,1,1,id);sq.assigned_target_id=id
local _,foes=F.enemies(x,78,1);local n,e=men[1],foes[1]
e.lying=true;n.can_see=false;F.Q.note_down(e:id(),F.time())
F.repeat_ticks(men,20)
assert(n.pos:distance_to(F.smarts[id].position)<=61,'defender must not leave its point to finish a blind wounded enemy')
print('PASS defender finishing remains in its sector')
F.reset();F.Q.reset();F.routes(nil);F.walls({})
id=F.fresh_id();F.smarts[id]={id=id,is_smart=true,owning_faction='csky',position=V(x,0),name=function()return 'home'end}
local arriving,defenders=F.squad('arriving',x,50,1,0,nil);arriving.assigned_target_id=id
local _,attackers=F.enemies(x,75,3);F.engage(defenders,attackers)
F.tick(defenders,250)
local _,roles=debug.getupvalue(F.M.get_role,1)
local r=roles[defenders[1]:id()]
assert(r and r.leash_center and r.leash_center:distance_to(F.smarts[id].position)<.01,
  'a squad already defending its friendly destination retains the point boundary before formal arrival')
print('PASS arriving defenders retain their sector')
F.reset();F.Q.reset();F.routes(nil);F.walls({})
id=F.fresh_id();F.smarts[id]={id=id,is_smart=true,owning_faction='renegade',position=V(x,0),name=function()return 'enemyhome'end}
local assault,attack=F.squad('assault',x,55,1,0,nil);assault.assigned_target_id=id
local _,wounded=F.enemies(x,78,1);wounded[1].lying=true;attack[1].can_see=false;F.Q.note_down(wounded[1]:id(),F.time())
F.repeat_ticks(attack,20)
assert(attack[1].pos.z>61,'an assault still approaches a known wounded enemy')
print('PASS assault may finish outside a defender sector')
F.reset();F.Q.reset();F.routes(nil);F.walls({})
id=F.fresh_id();F.smarts[id]={id=id,is_smart=true,owning_faction='csky',position=V(x,0),name=function()return 'home'end}
local guard,shooters=F.squad('stationary',x,55,1,1,id);guard.assigned_target_id=id
local _,injured=F.enemies(x,65,1);injured[1].lying=true;F.Q.note_down(injured[1]:id(),F.time())
F.repeat_ticks(shooters,3)
assert(shooters[1].pos.z<=60.5 and shooters[1].state and shooters[1].state:find('fire',1,true),
  'a defender can fire from its sector at wounded outside it')
print('PASS defender fires across the sector boundary')
F.reset();F.Q.reset();F.routes(nil);F.walls({})
id=F.fresh_id();F.smarts[id]={id=id,is_smart=true,owning_faction='csky',position=V(x,0),name=function()return 'home'end}
local returning,outside=F.squad('returning',x,75,1,1,id);returning.assigned_target_id=id
local _,threat=F.enemies(x,120,3);F.engage(outside,threat);outside[1].can_see=false
F.repeat_ticks(outside,60)
assert(outside[1].pos.z<72,'a defender already beyond the boundary can return inward under threat')
print('PASS defender returns from outside its sector')
F.reset();F.Q.reset();F.routes(nil);F.walls({})
id=F.fresh_id();F.smarts[id]={id=id,is_smart=true,owning_faction='csky',position=V(x,0),name=function()return 'home'end}
local fired_on,answer=F.squad('answer',x,50,1,1,id);fired_on.assigned_target_id=id
local _,shooters=F.enemies(x,125,2);F.engage(answer,shooters)
F.callbacks.npc_on_hit_callback(answer[1],0.1,nil,shooters[1],3)
assert(not F.M.task_ignores(answer[1],shooters[1]),'the distant attacker remains a valid enemy')
local fired=false
for _=1,80 do
 F.tick(answer,250)
 if answer[1].state and answer[1].state:find('fire',1,true) then fired=true end
 assert(answer[1].pos:distance_to(F.smarts[id].position)<=61,'answering fire does not require pursuing outside the point')
end
assert(fired,'defender can return fire at a distant shooter')
print('PASS defender answers fire from beyond its sector')
-- Actual legacy evaluator and action, alongside the real squad coordinator.
F.reset();F.Q.reset();F.M.on_game_start();F.routes(nil);F.walls({})
id=F.fresh_id();F.smarts[id]={id=id,is_smart=true,owning_faction='csky',position=V(x,0),name=function()return 'home'end}
local legacy_squad,legacy=F.squad('legacy',x,55,1,1,id);legacy_squad.assigned_target_id=id
local _,legacy_targets=F.enemies(x,78,1);local ln,le=legacy[1],legacy_targets[1]
le.lying=true;ln.enemy=le;ln.best_weapon=function(self)return self.wpn end;ln.set_item=function()end
local K=setmetatable({gw_squad_combat=F.M},{__index=_G})
K.class=function(name)return function(parent)local cls={};cls.__index=cls;setmetatable(cls,{__index=parent});K[name]=cls end end
K.ini_file=function()return {r_bool_ex=function(_,_,_,d)return d end,r_float_ex=function()end}end
K.alun_utils={parse_list=function()return {}end}
K.xr_danger={has_danger=function()return false end};K.object={idle=0}
local scripts=arg[1]:match('^(.*)/[^/]+$')
local chunk=assert(loadfile(scripts..'/xrs_kill_wounded.script'));setfenv(chunk,K);chunk()
local ks={force_false=0};local eval=setmetatable({object=ln,st=ks},{__index=K.eva_kill_wounded})
assert(not eval:evaluate(),'legacy wounded evaluator must not pursue a defender target beyond its point')
print('PASS legacy wounded evaluator respects the defense sector')
assert(F.M.wounded_taken(ln,le),'native wounded_taken rejects a defenseless target outside the sector')
le.pos=V(x,58);ks={force_false=0};eval=setmetatable({object=ln,st=ks},{__index=K.eva_kill_wounded})
assert(eval:evaluate(),'nearby wounded inside the sector remains actionable')
local prior=12345;ks.vertex_id=prior;db.used_level_vertex_ids[prior]=ln:id();ln.dest=prior
le.pos=V(x,78)
assert(not eval:evaluate() and ks.selected_id==nil and db.used_level_vertex_ids[prior]==nil and ln.dest==ln:level_vertex_id(),
 'crossing the boundary invalidates the evaluator cache and releases its own reservation')
ks={selected_id=le:id(),vertex_id=23456};db.used_level_vertex_ids[23456]=ln:id();ln.dest=23456
local act=setmetatable({object=ln,st=ks},{__index=K.act_kill_wounded})
act:execute()
assert(not ks.selected_id and not db.used_level_vertex_ids[23456] and ln.dest==ln:level_vertex_id(),
 'legacy active action independently stops when the target crosses the boundary')
le.pos=V(x,58);assert(not F.M.wounded_taken(ln,le),'nearby wounded inside the sector remains an enemy')
le.pos=V(x,78);le.lying=false;assert(not F.M.wounded_taken(ln,le),'living attackers retain native enemy handling')
print('PASS native wounded predicate and cached/action handoff')
-- Exercise the real native enemy-selection hook; only unrelated memory/task filters are held open.
local cw=setmetatable({enemy_forgotten=function()return false end,task_ignores=function()return false end},{__index=F.M})
local I=setmetatable({gw_squad_combat=cw},{__index=_G})
I.class=function(name)local cls={};cls.__index=cls;I[name]=cls;return function(parent)setmetatable(cls,{__index=parent})end end
I.device=function()return {precache_frame=0}end
I.xr_gulag={get_npc_smart=function()return nil end}
I.sim_tables={ignore={}};I.alife=function()return {}end;I.xr_conditions={surge_started=function()return false end}
local ichunk=assert(loadfile(scripts..'/xr_combat_ignore.script'));setfenv(ichunk,I);ichunk()
le.lying=true;le.pos=V(x,78)
assert(not I.is_enemy(ln,le,true),'real native enemy hook excludes helpless wounded outside the sector')
le.pos=V(x,58)
assert(I.is_enemy(ln,le,true),'real native enemy hook keeps nearby wounded inside the sector')
le.pos=V(x,78);le.lying=false
assert(I.is_enemy(ln,le,true),'real native enemy hook keeps an active attacker outside the sector')
print('PASS real native enemy hook respects the wounded-only boundary')

le.lying=true;le.pos=V(x,78)
local gs=get_object_story_id
get_object_story_id=function(i)if i==ln:id() then return 'story' end end
assert(F.M.wounded_movement_allowed(ln,le),'story characters keep their authored combat')
get_object_story_id=gs
legacy_squad.scripted_target='authored'
assert(F.M.wounded_movement_allowed(ln,le),'scripted target keeps its authored movement')
legacy_squad.scripted_target=nil
local uniq,leader=IsUniqSquad,IsLeaderSquad
IsUniqSquad=function(s)return s.id==legacy_squad.id end
assert(F.M.wounded_movement_allowed(ln,le),'unique squads keep their authored movement')
IsUniqSquad=uniq;IsLeaderSquad=function(s)return s.id==legacy_squad.id end
assert(F.M.wounded_movement_allowed(ln,le),'leader squads keep their authored movement')
IsLeaderSquad=leader
local st=db.storage[ln:id()];st.active_scheme='camper'
assert(F.M.wounded_movement_allowed(ln,le),'native camper keeps its authored movement')
st.active_scheme=nil;st.script_combat_type='scripted'
assert(F.M.wounded_movement_allowed(ln,le),'scripted combat keeps its authored movement')
st.script_combat_type=nil
print('PASS story, unique, leader and authored movement exclusions')
get_object_story_id=function(i)if i==legacy_squad.id then return 'story_squad' end end
assert(F.M.wounded_movement_allowed(ln,le),'story squads keep their authored combat')
get_object_story_id=gs
local section=legacy_squad.section_name;legacy_squad.section_name=function()return 'x_sim_squad_medic'end
assert(not F.M.wounded_movement_allowed(ln,le),'1.0.3: service staff never chase wounded enemies')
legacy_squad.section_name=section
local covering=ln.in_smart_cover;ln.in_smart_cover=function()return true end
assert(F.M.wounded_movement_allowed(ln,le),'native smart cover keeps its authored combat')
ln.in_smart_cover=covering
print('PASS story squad, service and native cover exclusions')

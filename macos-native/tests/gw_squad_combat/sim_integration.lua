-- Radio messages are exercised by test_squad_reports; these fixtures isolate tactical/map decisions.
gw_squad_reports={gather=function() end,attack=function() end,order=function() end,
 captured=function() return false end,status=function() return nil end}
-- The real corpse/item evaluators and actions must yield to a local fight before cached loot decisions.
local scripts=assert(arg[1]);local T=1000
function time_global() return T end
function class(name)
 local env=getfenv(2);local c={};c.__index=c;env[name]=c
 return function(base) setmetatable(c,{__index=base});return c end
end
property_evaluator={}
action_base={execute=function() end,finalize=function() end}
function empty_table(t) for k in pairs(t) do t[k]=nil end end
function printf() end
db={storage={},actor={}}
local fighting=true
gw_squad_combat={combat_active=function() return fighting end,recent_contact=function() return false end,player_order_active=function() return false end}
xr_danger={has_danger=function() return false end}
xr_conditions={surge_started=function() return false end}
xr_logic={pick_section_from_condlist=function() return "true" end}
function IsWounded() return false end
function RegisterScriptCallback() end
function ini_file() return {r_bool_ex=function() return true end,r_string_ex=function() return nil end,r_float_ex=function() return nil end} end
alun_utils={collect_section=function() return {} end}
level={}
state_mgr={get_state=function() return "search_corpse" end}
local n={id=function() return 1 end,alive=function() return true end,best_enemy=function() return nil end}
local function load(name)
 local e=setmetatable({}, {__index=_G});setfenv(assert(loadfile(scripts.."/"..name..".script")),e)();return e
end
local corpse=load('xr_corpse_detection')
local item=load('xr_gather_items');item.on_game_start()
local passed=0
local function case(name,fn) fn();passed=passed+1;print("PASS "..name) end
local function storage()
 return {selected_corpse_id=2,selected_id=3,memory={2},__stimer=T-16000,vertex_id=8,vid=8}
end
db.storage[2]={corpse_already_selected=1}
db.storage[1]={active_scheme="idle"}
case("corpse evaluator interrupts a fighter with no personal best_enemy",function()
 local st=storage();local ev=setmetatable({object=n,a=st},{__index=corpse.evaluator_corpse})
 assert(not ev:evaluate());assert(not st.selected_corpse_id and not st.__stimer);assert(not db.storage[2].corpse_already_selected)
end)
case("corpse action cannot finish cached timed looting during combat",function()
 local st=storage();local act=setmetatable({object=n,a=st},{__index=corpse.action_search_corpse})
 act:execute();assert(not st.selected_corpse_id and not st.__stimer)
end)
case("direct corpse transfer callback is guarded",function()
 local st=storage();db.storage[1].corpse_detection=st
 corpse.get_all_from_corpse(n);assert(not st.selected_corpse_id)
end)
case("combat cancellation does not release another looter's reservation",function()
 db.storage[2].corpse_already_selected=99;corpse.cancel_for_combat(n,storage());assert(db.storage[2].corpse_already_selected==99)
end)
case("peaceful corpse evaluator can resume after local contact expires",function()
 fighting=false
 local ev=setmetatable({object=n,a=storage(),find_valid_target=function() return true end},{__index=corpse.evaluator_corpse})
 assert(ev:evaluate());fighting=true
end)
case("gather evaluator interrupts BEFORE its positive TTL cache",function()
 local st=storage();local ev=setmetatable({object=n,st=st,_gather_ttl={result=true,expire=T+10000}},{__index=item.eva_gather_itm})
 assert(not ev:evaluate());assert(not st.selected_id and not ev._gather_ttl)
end)
case("item pickup action cannot finish cached crouch animation",function()
 local st=storage();local act=setmetatable({object=n,st=st},{__index=item.act_gather_itm})
 act:execute();assert(not st.selected_id and not st.__stimer)
end)
case("direct item pickup callback is guarded",function()
 local st=storage();db.storage[1].gather_items=st;item.gather_item(n);assert(not st.selected_id)
end)

-- Exercise the actual commander travel branch, including the old leaked rush variable.
function vector() return {set=function(self) return self end} end
function IsSmart(o) return o and o.smart==true end
game_relations={is_factions_friends=function(a,b) return a=='stalker' and b=='csky' end}
move={walk=1,run=2,stand=0,standing=3,crouch=4};anim={free=1,danger=2,panic=3};look={path_dir=1,direction=2};game_object={game_path=1,level_path=2}
clsid={smart_terrain=1,online_offline_group_s=2}
local slot_distance=12
local routed_vertex
utils={send_to_nearest_accessible_vertex=function(n,v)
  n.route_calls=(n.route_calls or 0)+1
  n.destination=routed_vertex or v
  return n.destination
end,level_vertex_position=function() return {distance_to=function() return slot_distance end} end}
local community="csky"
function character_community() return community end
simulation_objects={get_sim_obj_registry=function() return {objects=targets} end}
local approach_calls,approach=0,nil
gw_squad_combat.approach_commander=function() approach_calls=approach_calls+1;return approach end
gw_squad_combat.approach_slot=function() return 8,assert(approach) end
local function target(owner)
 return {smart=true,owning_faction=owner,clsid=function() return 1 end,
 position={distance_to_sqr=function() return 100 end},get_location=function() return {},8,9 end}
end
targets={[10]=target('csky'),[11]=target('renegate'),[12]=target('stalker')}
local npc={position=function() return {x=0,y=0,z=0} end,id=function() return 1 end,is_talking=function() return false end,game_vertex_id=function() return 9 end,
 set_sight=function() end,set_path_type=function() end,set_dest_game_vertex_id=function() end,
 accessible=function() return true end,set_desired_position=function(self,p) self.desired=p end,
 level_vertex_id=function(self) return self.vid or 8 end,
 set_body_state=function(self,x) self.body=x end,set_movement_type=function(self,x) self.speed=x end,set_mental_state=function(self,x) self.mental=x end,
 movement_type=function(self) return self.speed end,mental_state=function(self) return self.mental end}
local reach=load('xr_reach_task')
local function command(id)
 local act=setmetatable({object=npc,st={}},{__index=reach.action_reach_task_location})
 local squad={player_id='csky',assigned_target_id=id,rush_to_target=true,id=42}
 act:commander_execute(squad)
end
case("reinforcement runs to own base",function() command(10);assert(npc.speed==move.run) end)
case("reinforcement runs to allied base",function() command(12);assert(npc.speed==move.run) end)
case("attack jogs despite earlier rush",function() command(11);assert(npc.speed==move.run and npc.mental==anim.free and npc.body==move.standing) end)
case("defense bypasses assault staging",function()
 approach_calls=0;command(10);assert(approach_calls==0);command(11);assert(approach_calls==1)
end)
case("rush mode does not leak between squads",function()
 rush_to_target=true;command(11);assert(npc.speed==move.run and npc.mental==anim.free)
end)
case("commander jogs to the gathering position",function()
 approach={phase="gather",vid=9,dir={}};npc.vid=8;command(11)
 assert(npc.speed==move.run and npc.mental==anim.danger and npc.body==move.standing)
end)
case("commander still waits crouched at the gathering position",function()
 npc.vid=9;command(11)
 assert(npc.speed==move.stand and npc.mental==anim.danger and npc.body==move.crouch)
end)
case("assault approach uses jog and preserves crouched final approach",function()
 approach={phase="advance",crouch=false};command(11)
 assert(npc.speed==move.run and npc.mental==anim.danger and npc.body==move.standing)
 approach.crouch=true;command(11)
 assert(npc.speed==move.run and npc.mental==anim.danger and npc.body==move.crouch)
 approach=nil;command(11);assert(npc.body==move.standing,"gathering crouch must not leak into ordinary travel")
end)
case("a gather waypoint owns the detail path while advance uses target path",function()
 approach=nil;command(11);assert(npc.destination==8 and npc.desired)
 npc.route_calls=0;approach={phase="advance"};command(11)
 assert(npc.destination==8 and npc.desired and npc.route_calls==1,
   "advance phase routes straight along target destination without lateral lane_vid shove")
 npc.route_calls=0;approach={phase="gather",vid=13,dir={}};command(11)
 assert(npc.destination==13 and not npc.desired and npc.route_calls==1)
 approach=nil
end)
case("an accessible replacement vertex never carries the rejected exact destination",function()
 command(11);assert(npc.desired)
 routed_vertex=12;command(11)
 assert(npc.destination==12 and not npc.desired,"the detail destination must belong to the chosen route")
 routed_vertex=nil
end)
case("zombies keep their ordinary attack walk",function()
 community="zombied";command(11);assert(npc.speed==move.walk and npc.mental==anim.free);community="csky"
end)
case("surge escape keeps its panic sprint",function()
 xr_conditions.surge_started=function() return true end;db.storage[1].surge_timer=T-1
 command(11);assert(npc.speed==move.run and npc.mental==anim.panic)
 xr_conditions.surge_started=function() return false end
end)
local soldier=setmetatable({id=function() return 2 end},{__index=npc})
db.storage[1]={object=npc};db.storage[2]={object=soldier}
local function follow()
 local act=setmetatable({object=soldier,st={}},{__index=reach.action_reach_task_location})
 act:soldier_execute({player_id='csky',assigned_target_id=11,commander_id=function() return 1 end})
end
case("a soldier approaching the gathering slot also jogs",function()
 approach={phase="gather",dir={}};slot_distance=12;follow()
 assert(soldier.speed==move.run and soldier.mental==anim.danger and soldier.body==move.standing)
 slot_distance=2;follow();assert(soldier.speed==move.stand and soldier.body==move.crouch)
end)
case("a soldier follows the final crouched approach at a jog",function()
 approach={phase="advance",crouch=true,dir={}};slot_distance=6;follow()
 assert(soldier.speed==move.run and soldier.mental==anim.danger and soldier.body==move.crouch)
 npc.speed=move.run;slot_distance=2;follow()
 assert(soldier.speed==move.run and soldier.mental==anim.danger and soldier.body==move.crouch)
 npc.speed=move.stand;follow();assert(soldier.speed==move.stand,"a halted commander does not trigger a passing soldier")
end)
case("shared combat alert keeps the leader and follower ready through the actual reach action",function()
 local old_alife=alife
 local squad={player_id='csky',assigned_target_id=11,commander_id=function() return 1 end,id=42}
 alife=function() return {object=function(_,id) return id==42 and squad or {group_id=42} end} end
 approach={phase="advance",crouch=false,dir={}};slot_distance=12
 for _,member in ipairs({npc,soldier}) do
  local action=setmetatable({object=member,st={}},{__index=reach.action_reach_task_location})
  fighting=true;action:execute()
  assert(member.speed==move.run and member.mental==anim.danger and member.body==move.standing)
  fighting=false;action:execute()
  assert(member.speed==move.run and member.mental==anim.danger and member.body==move.standing)
 end
 alife,approach,fighting=old_alife,nil,true
end)
case("an alerted squad without a destination cancels its idle reach animation",function()
 local old_alife=alife
 local squad={commander_id=function() return 1 end,id=42}
 alife=function() return {object=function(_,id) return id==42 and squad or {group_id=42} end} end
 local stopped=false
 local st={timer=T+10000,animation={set_state=function(_,state,force) stopped=state==nil and force end}}
 local action=setmetatable({object=npc,st=st},{__index=reach.action_reach_task_location})
 action:execute()
 assert(stopped and not st.animation and not st.timer and npc.mental==anim.danger and npc.speed==move.stand)
 alife=old_alife
end)
-- The real binder callback must not add queued HP based on the pre-damage amount.
local file=assert(io.open(scripts.."/xr_motivator.script", "r"));local source=file:read("*a");file:close()
local first=assert(source:find("function motivator_binder:hit_callback",1,true))
local last=assert(source:find("function motivator_binder:death_callback",first,true))
motivator_binder={};assert(loadstring(source:sub(first,last-1)))()
xr_wounded={hit_callback=function() end};function IsHelicopter() return false end
local forwarded=0;function SendScriptCallback() forwarded=forwarded+1 end
db.actor={id=function() return 0 end}
local hp=.4
local body=setmetatable({id=function() return 1 end},{__index=function(_,key) if key=="health" then return hp end end,
 __newindex=function(_,key,value) if key=="health" then hp=hp+value else error(key) end end})
case("strong body hits do not add hidden health",function()
 motivator_binder.hit_callback({st={}},body,100,nil,{id=function() return 2 end},3)
 assert(hp==.4 and forwarded==1,"callback must only forward the hit before native HP damage")
end)
case("unknown hit source is safe in binder",function()
 motivator_binder.hit_callback({st={}},body,100,nil,nil,3)
 assert(hp==.4 and forwarded==2)
end)
local function order_chunk(file,first,last,export,env)
 local f=assert(io.open(scripts.."/"..file..".script","r"));local src=f:read("*a");f:close()
 local start=assert(src:find(first,1,true));local finish=assert(src:find(last,start+1,true))
 local chunk=assert(loadstring(src:sub(start,finish-1).."\nreturn "..export))
 return setfenv(chunk,setmetatable(env,{__index=_G}))()
end
case("PDA orders use the same priority for live and packed squads",function()
 local function squad(id)
  return {valid=true,id=id,get_squad_community=function() return "csky" end,
    section_name=function() return "csky_test" end,name=function() return "test_"..id end,
    squad_members=function() return function() end end}
 end
 local live,packed=squad(1),squad(2)
 local trace={}
 local target={id=10,name=function() return "point_10" end,on_reach_target=function() trace[#trace+1]="assigned" end}
 local env={IsSquad=function(s) return s and s.valid end,IsSmart=function(o) return o==target end,
   IsLeaderSquad=function() return false end,safe_squad_section_name=function() return "csky_test" end,
   get_level_id_from_obj=function() return 1 end,
   alife_object=function(id) if id==10 then return target end end,
   sim_smart={},sim_tables={ignore={},registered_squads={csky={}}},followers={},
   printf=function() end,gw_squad_roster={count=function() return 5 end},
   sim_squad_scripted={sim_squad_scripted={}},
   gw_squad_combat={cancel_sector_watch=function(s)
     assert(s.gw_order_target==10 and s.gw_order_at==T)
     trace[#trace+1]="cancel"
   end}}
 -- Load the real module so its private save/assault state stays attached to set_target.
 setfenv(assert(loadfile(scripts.."/sim_squad.script")),setmetatable(env,{__index=_G}))()
 local assign=env.set_target
 env.sim_squad={set_target=assign,squad_on_update=function(s) assert(s==live or s==packed);trace[#trace+1]="update" end}
 local order=order_chunk("pda_pda_flagger","local function set_target(","local function add_item","set_target",env)
 order(live,10)
 assert(table.concat(trace,",")=="assigned,cancel,update","the PDA order is marked before the first update")
 local meta={{faction="csky",section="csky_test"}}
 env.ensure_meta_for_smart=function() return meta end
 env.is_service_section=function() return false end
 env.spawn_from_meta_entry=function() return packed end
 env.remove_meta_entry=function(_,index) table.remove(meta,index) end
 local dispatch=order_chunk("sim_garrison_pack","function spawn_for_order_from_meta(",
   "function ", "spawn_for_order_from_meta",env)
 assert(dispatch(target,10,"defend","One","csky",false)==1 and #meta==0)
 assert(packed.gw_order_target==10 and packed.current_action==0,"packed reinforcements get the PDA priority")
 assert(table.concat(trace,",")=="assigned,cancel,update,assigned,cancel,update")
 order(live,20);assert(#trace==6 and live.gw_order_target==10,"an invalid order leaves the prior assignment")
end)
print("ALL INTEGRATION CHECKS PASSED ("..passed.." cases)")


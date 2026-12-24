-- Real report module, localized text, callbacks and a deterministic radio clock.
local scripts=assert(arg[1], 'scripts directory')
local strings={home='Костёр у церкви',target='Южный хутор',base='База ЧН',other='Другая точка'}
local f=assert(io.open(scripts..'/../configs/text/rus/st_gw_squad_reports.xml','rb'))
local xml=f:read('*a');f:close()
for key,value in xml:gmatch('<string id="([^"]+)">%s*<text>(.-)</text>') do strings[key]=value end
GetString=function(key) return strings[key] or key end
local now,objects,news,callbacks,logs,sms,contact
MAX_COUNT_ID_SIZE=65535
time_global=function() return now end
RegisterScriptCallback=function(key,fn) callbacks[key]=fn end
local V={};V.__index=V
function V:distance_to_sqr(p) return (self.x-p.x)^2+(self.y-p.y)^2+(self.z-p.z)^2 end
local function pos(x,z) return setmetatable({x=x,y=0,z=z or 0},V) end
IsSquad=function(s) return type(s)=='table' and s.squad end
IsSmart=function(s) return type(s)=='table' and s.smart end
IsUniqSquad=function(s) return s.unique end
alife_object=function(id) return objects[id] end
get_object_squad=function(npc) local se=objects[npc:id()];return se and objects[se.group_id] end
game_graph=function() return {valid_vertex_id=function(_,id) return type(id)=='number' and id>0 end,
 vertex=function(_,id) return {level_id=function() return id end} end} end
getSenderSmsIcon=function(faction) return 'ui_icon_news_'..faction end
game_relations={is_factions_enemies=function(a,b) return a~=b and a~='none' and b~='none' end}
sim_brain={actor_faction='csky'}
axr_main={config={r_value=function() return sms end}}
gw_squad_combat={recent_contact=function() return contact end}
printf=function(fmt,...) logs[#logs+1]=string.format(fmt,...) end
utils={news_params=function(caption,message,icon,delay,duration)
 assert(delay==0 and duration==8000 and icon=='ui_icon_news_csky')
 news[#news+1]={caption=caption,message=message,at=now}
end}
callbacks={}
local M=setmetatable({},{__index=_G});local chunk=assert(loadfile(scripts..'/gw_squad_reports.script'));setfenv(chunk,M);chunk()
gw_squad_roster=setmetatable({},{__index=_G})
local roster_chunk=assert(loadfile(scripts..'/gw_squad_roster.script'));setfenv(roster_chunk,gw_squad_roster);roster_chunk()
local function smart(id,name,faction,x,level)
 local s={id=id,smart=true,owning_faction=faction,position=pos(x),m_game_vertex_id=level or 1,name=function() return name end}
 objects[id]=s;SIMBOARD.smarts[id]={smrt=s,squads={}};return s
end
local function member(squad,id,name)
 local se={id=id,group_id=squad.id,position=squad.position,live=true,m_game_vertex_id=1,
  name=function() return name or 'npc_'..id end,character_name=function() return 'Коля Рыбак' end,
  alive=function(self) return self.live end}
 objects[id]=se;squad.ids[#squad.ids+1]=id
 local npc={id=function() return id end,name=se.name,alive=function() return se.live end,position=function() return se.position end}
 db.storage[id]={object=npc}
 return se,npc
end
local function squad(id,faction,n,x,unique,identity)
 local s={id=id,squad=true,online=true,unique=unique,ids={},position=pos(x or 20),m_game_vertex_id=1,
  assigned_target_id=2,current_action=0,name=function() return identity or 'squad_'..id end,
  section_name=function() return (faction or 'csky')..'_sim_squad_veteran' end,
  get_squad_community=function() return faction or 'csky' end}
 function s:npc_count() return #self.ids end
 function s:commander_id() return self.ids[1] end
 function s:squad_members() local i=0;return function() i=i+1;if self.ids[i] then return {id=self.ids[i]} end end end
 objects[id]=s
 for i=1,n or 5 do member(s,id*100+i) end
 return s
end
local home,target,base,own
local function reset()
 now,objects,news,callbacks,logs,sms,contact=100000,{},{},{},{},true,true
 SIMBOARD={smarts={}};db={actor={},storage={}};sim_brain.actor_faction='csky'
 home=smart(1,'home','csky',0);target=smart(2,'target','bandit',100);base=smart(3,'base','csky',-100)
 own=squad(10);SIMBOARD.smarts[2].squads[10]=true
 M.on_game_start()
end
local function tick(delta) now=now+(delta or 0);callbacks.actor_on_update_slow() end
local function contains(message,needle) assert(message:find(needle,1,true),message..' missing '..needle) end
local function attack() M.attack(own,target);tick() end
local function kill(s,id)
 local se=objects[id];se.live=false
 callbacks.npc_on_death_callback(db.storage[id].object)
 for i,v in ipairs(s.ids) do if v==id then table.remove(s.ids,i);break end end
 se.group_id=65535
 callbacks.squad_on_npc_death(s,se,nil)
end
local function capture()
 target.owning_faction='csky'
 return M.captured(target,'bandit')
end
local cases=0
local function case(name,fn) reset();fn();cases=cases+1;print('PASS '..name) end

case('gather report names the commander, nearest point and two missing members',function()
 M.gather(own,target,pos(0),2,'allies');tick(2000);assert(#news==0)
 tick(500);assert(#news==1);contains(news[1].caption,'Коля Рыбак')
 contains(news[1].message,'Костёр у церкви');contains(news[1].message,'Южный хутор');contains(news[1].message,'отряда: 2')
end)
case('a point on another map cannot be named as the rally place',function()
 SIMBOARD.smarts[1]=nil;smart(7,'home','csky',0,2)
 M.gather(own,target,pos(0),2,'allies');tick(2500)
 assert(not news[1].message:find('Костёр у церкви',1,true))
end)
case('unchanged waiting does not repeat and the map status stays current',function()
 for i=1,60 do M.gather(own,target,pos(0),2,'allies');tick(1000) end
 assert(#news==1);M.gather(own,target,pos(0),1,'allies');contains(M.status(own),'отряда: 1')
end)
case('short-lived gathering is replaced by attack before a misleading report can appear',function()
 M.gather(own,target,pos(0),2,'allies');M.attack(own,target);tick(500)
 assert(#news==1);contains(news[1].message,'Пошли в атаку')
 for i=1,30 do M.attack(own,target);tick(1000) end;assert(#news==1)
end)
case('the radio has a five-second global gap',function()
 M.gather(own,target,pos(0),2,'allies');tick(2500)
 M.attack(own,target);tick(4999);assert(#news==1);tick(501);assert(#news==2)
 assert(news[2].at-news[1].at>=5000)
end)
case('missing-member updates are limited and reflect actual latest status',function()
 M.gather(own,target,pos(0),3,'allies');tick(2500)
 M.gather(own,target,pos(0),2,'allies');tick(3000);assert(#news==1)
 tick(22000);assert(#news==2);contains(news[2].message,'отряда: 2')
 M.gather(own,target,pos(0),1,'allies');tick(25000);assert(#news==3)
 M.gather(own,target,pos(0),2,'allies');tick(25000);assert(#news==3)
 M.gather(own,target,pos(0),2,'allies')
 contains(M.status(own),'отряда: 2')
end)
case('waiting for reinforcements and waiting for other squads are distinct',function()
 M.gather(own,target,pos(0),0,'reinforcements');tick(2500)
 contains(news[1].message,'Ждём подкрепления')
 M.gather(own,target,pos(0),0,'allies');tick(25000);contains(news[2].message,'остальных отрядов')
end)
case('hold orders remain explicit even when members of our own squad are missing',function()
 M.gather(own,target,pos(0),2,'hold');tick(2500)
 assert(#news==1);contains(news[1].message,'нового приказа');contains(news[1].message,'отряда: 2')
end)
case('a resumed attack clears a stale gathering update',function()
 attack();M.gather(own,target,pos(0),1,'allies');M.attack(own,target);tick(10000)
 M.attack(own,target)
 assert(#news==1);contains(M.status(own),'Пошли в атаку')
end)
case('capture counts two actual deaths once across client and server callbacks',function()
 attack();kill(own,1002);kill(own,1003);assert(capture());tick(5000)
 assert(#news==2);contains(news[2].message,'взята');contains(news[2].message,'за атаку: 2')
 assert(not M.captured(target,'bandit'));tick(10000);assert(#news==2)
end)
case('wounded members and missing or transferred members do not become invented losses',function()
 attack();db.storage[1002].object.wounded=true;objects[1003]=nil;objects[1004].group_id=77
 callbacks.squad_on_update(own);capture();tick(5000)
 contains(news[2].message,'за атаку: 0')
end)
case('reinforcements do not erase losses',function()
 attack();kill(own,1002);local se=member(own,1070);callbacks.squad_on_add_npc(own,se)
 capture();tick(5000);contains(news[2].message,'за атаку: 1')
end)
case('a new member reusing a released ID can be lost independently',function()
 attack();kill(own,1002);local se=member(own,1002);callbacks.squad_on_add_npc(own,se);kill(own,1002)
 capture();tick(5000);contains(news[2].message,'за атаку: 2')
end)
case('a hostile still at the point delays the secured report',function()
 attack();local foe=squad(20,'bandit',1,100);SIMBOARD.smarts[2].squads[20]=true
 capture();tick(5000);assert(#news==1)
 kill(own,1002);foe.ids={};tick(1000);assert(#news==2);contains(news[2].message,'за атаку: 1')
end)
case('an incoming enemy on another map cannot block a secured report',function()
 attack();local foe=squad(20,'bandit',1,100);foe.m_game_vertex_id=2;SIMBOARD.smarts[2].squads[20]=true
 capture();tick(5000);assert(#news==2)
end)
case('a dead enemy left in the native roster cannot block a secured report',function()
 attack();local foe=squad(20,'bandit',1,100);SIMBOARD.smarts[2].squads[20]=true
 objects[foe.ids[1]].live=false;capture();tick(5000);assert(#news==2)
end)
case('two participating squads report their own losses independently',function()
 local second=squad(11);SIMBOARD.smarts[2].squads[11]=true
 attack();M.attack(second,target);tick(5000)
 kill(own,1002);kill(second,1102);kill(second,1103)
 capture();tick(5000);tick(5000)
 local results={}
 for _,event in ipairs(news) do if event.message:find('взята',1,true) then results[#results+1]=event.message end end
 assert(#results==2)
 assert((results[1]:find('за атаку: 1',1,true) and results[2]:find('за атаку: 2',1,true)) or
   (results[2]:find('за атаку: 1',1,true) and results[1]:find('за атаку: 2',1,true)))
end)
case('loss of ownership before delivery cannot produce a false capture report',function()
 attack();capture();target.owning_faction='bandit';tick(5000);assert(#news==1)
 capture();tick(500);assert(#news==2)
end)
case('unrelated or distant squads do not claim somebody else took the point for them',function()
 attack();own.position=pos(-1000);assert(not capture());tick(5000);assert(#news==1)
end)
case('capture report survives a new order while waiting for the radio',function()
 attack();kill(own,1002);capture();tick(500)
 M.order(own,base);own.assigned_target_id=base.id
 tick(5000);assert(#news==2);contains(news[2].message,'взята');contains(news[2].message,'за атаку: 1')
end)
case('terminal priority works when a lower-index invalid terminal is removed',function()
 attack();M.order(own,base);own.assigned_target_id=base.id
 local second=squad(11);M.attack(second,target);target.owning_faction='csky';M.captured(target,'bandit');tick(500)
 own.assigned_target_id=2;tick(5000)
 contains(news[#news].message,'взята')
end)
case('actual breakoff to a friendly point produces a withdrawal report',function()
 attack();M.order(own,base);own.assigned_target_id=base.id;tick(5000)
 assert(#news==2);contains(news[2].message,'Отходим');contains(news[2].message,'База ЧН')
end)
case('a changed withdrawal destination cancels its queued report',function()
 attack();M.order(own,base);own.assigned_target_id=base.id
 own.assigned_target_id=target.id;tick(5000);assert(#news==1)
end)
case('a new friendly goal farther forward is not called a retreat',function()
 attack();local next_point=smart(4,'other','csky',150)
 M.order(own,next_point);own.assigned_target_id=next_point.id;tick(5000);assert(#news==1)
end)
case('a cancelled rally or a quiet retarget is not described as retreat',function()
 M.gather(own,target,pos(0),2,'allies');M.order(own,base);own.assigned_target_id=base.id;tick(5000);assert(#news==0)
 reset();contact=false;attack();M.order(own,base);own.assigned_target_id=base.id;tick(5000);assert(#news==1)
end)
case('automatic target changes cancel waiting reports too',function()
 M.gather(own,target,pos(0),2,'allies');own.assigned_target_id=base.id;callbacks.squad_on_update(own);tick(5000)
 assert(#news==0 and M.status(own)==nil)
end)
case('a repeated order to the same target does not repeat attack reports',function()
 attack();M.order(own,target);M.attack(own,target);tick(10000);assert(#news==1)
end)
case('enemy, allied other-faction, unique and offline squads cannot start radio operations',function()
 for _,s in ipairs({squad(20,'bandit'),squad(30,'stalker'),squad(40,'csky',5,20,true)}) do M.attack(s,target) end
 own.online=false;M.attack(own,target);tick(5000);assert(#news==0)
end)
case('a faction change, removed squad or reused squad ID cannot send old reports',function()
 M.gather(own,target,pos(0),2,'allies');sim_brain.actor_faction='stalker';tick(5000);assert(#news==0)
 reset();M.gather(own,target,pos(0),2,'allies');callbacks.squad_on_remove(own);objects[own.id]=nil;tick(5000);assert(#news==0)
 reset();M.gather(own,target,pos(0),2,'allies');squad(own.id,'csky',5,20,false,'different_squad');tick(5000);assert(#news==0)
end)
case('SMS off consumes reports without replaying them when enabled',function()
 sms=false;attack();assert(#news==0);sms=true;M.attack(own,target);tick(10000);assert(#news==0)
end)
case('save and load preserve attack losses without replaying an announced attack',function()
 attack();kill(own,1002);local data={};callbacks.save_state(data)
 M.on_game_start();now=0;callbacks.load_state(data);tick(5000);assert(#news==1)
 capture();tick(500);assert(#news==2);contains(news[2].message,'за атаку: 1')
end)
case('a queued capture survives saving after the squad received a new target',function()
 attack();capture();tick(500);M.order(own,base);own.assigned_target_id=base.id
 local data={};callbacks.save_state(data);M.on_game_start();now=0;callbacks.load_state(data);tick(1000)
 assert(#news==2);contains(news[2].message,'взята')
end)
case('an already announced rally is not repeated after loading',function()
 M.gather(own,target,pos(0),2,'allies');tick(2500);local data={};callbacks.save_state(data)
 M.on_game_start();now=0;callbacks.load_state(data)
 M.gather(own,target,pos(0),2,'allies');tick(30000);assert(#news==1)
end)
case('old saves and leaving the game clear transient reports',function()
 M.gather(own,target,pos(0),2,'allies');callbacks.load_state({});tick(5000);assert(#news==0)
 M.gather(own,target,pos(0),2,'allies');callbacks.actor_on_net_destroy();tick(5000);assert(#news==0)
end)
case('observing an already-running fight labels losses as confirmed',function()
 callbacks.squad_on_update(own);tick();contains(news[1].message,'Вступили в бой')
 kill(own,1002);capture();tick(5000);contains(news[2].message,'Подтверждённые потери');contains(news[2].message,': 1')
end)
case('actual map tooltip includes the current report before the radio message arrives',function()
 M.gather(own,target,pos(0),2,'allies')
 sim_squad_scripted={sim_squad_scripted={}};sim_offline_control={ocs_power_table={}}
 gm_actor_hunter={hunters_squads={}};is_squad_monster={};strformat=string.format
 ui_mm_faction_editor={GetName=function(x) return x end}
 game_relations.get_factions_community=function() return 0 end
 IsStalker=function(o) return o and not o.squad and not o.smart end
 IsWounded=function(o) return o.wounded==true end
 alife=function() return {actor=function() return {community=function() return 'csky' end} end} end
 local refill=setmetatable({},{__index=_G})
 setfenv(assert(loadfile(scripts..'/gw_squad_refill.script')),refill)()
 local env=setmetatable({gw_squad_reports=M,gw_squad_refill=refill},{__index=_G})
 local code=assert(loadfile(scripts..'/sim_squad.script'));setfenv(code,env);code()
 local hint=env.map_hint(own.id)
 contains(hint,'Доклад:');contains(hint,'Ждём бойцов своего отряда: 2');assert(#news==0)
end)
case('the real PDA target assignment emits breakoff and preserves the new order',function()
 attack()
 IsLeaderSquad=function() return false end
 sim_tables={ignore={},registered_squads={csky={}}};sim_smart={already_captured_smarts={}}
 SIMBOARD.setup_squad_and_group=function() end
 base.on_reach_target=function() end
 local env=setmetatable({gw_squad_reports=M},{__index=_G})
 local code=assert(loadfile(scripts..'/sim_squad.script'));setfenv(code,env);code()
 env.set_target(own,base.id)
 assert(own.assigned_target_id==base.id and own.current_target_id==base.id and own.current_action==0)
 tick(5000);assert(#news==2);contains(news[2].message,'Отходим')
end)
case('a preceding callback may release the squad without any further native access',function()
 local released=setmetatable({__gw_released=true},{__index=function(_,key) error('native access after release: '..key) end})
 callbacks.squad_on_update(released);tick(5000);assert(#news==0)
end)
print('ALL SQUAD REPORT CHECKS PASSED ('..cases..' cases)')

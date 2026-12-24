-- A squad standing on a point of its faction refills to its full size after a minute without a fight; a fight resets
-- the countdown; dead members still listed by the squad are released. Runs the real gw_squad_refill.script.
local scripts=assert(arg[1], "scripts directory")
local now=0
time_global=function() return now end
MAX_COUNT_ID_SIZE=65535
local logs={}
printf=function(fmt,...) local a={...};logs[#logs+1]=(fmt:gsub('%%s',function() return tostring(table.remove(a,1)) end)) end
local vec={};vec.__index=vec
function vec:distance_to_sqr(o) local dx,dz=self.x-o.x,self.z-o.z;return dx*dx+dz*dz end
local function pos(x,z) return setmetatable({x=x,y=0,z=z or 0},vec) end
local callbacks={}
RegisterScriptCallback=function(name,fn) callbacks[name]=fn end
is_squad_monster={}
sim_brain={actor_faction='csky'}
game_relations={is_factions_enemies=function(a,b) return a~=b end}
local objects,board={},{}
SIMBOARD={smarts=board}
alife_object=function(id) return objects[id] end
local actor_level=1
local graph_levels={}
alife=function() return {level_id=function() return actor_level end} end
game_graph=function() return {valid_vertex_id=function() return true end,
 vertex=function(_,gv) return {level_id=function() return graph_levels[gv] or gv end} end} end
IsSquad=function(o) return type(o)=='table' and o.is_squad==true end
IsSmart=function(o) return type(o)=='table' and o.is_smart==true end
IsUniqSquad=function(s) return s.unique==true end
IsLeaderSquad=function(s) return s.leader==true end
IsStalker=function(o) return type(o)=='table' and o.stalker==true end
IsMonster=function() return false end
IsWounded=function() return false end
db={storage={},actor={position=function() return pos(5000,0) end}}
local contact,roles,forgotten={},{},{}
gw_squad_combat={recent_contact=function() return true end,last_combat_at=function(s) return contact[s.id] or 0 end,
 fighting_now=function(n) return roles[n:id()]~=nil end,get_role=function(id) return roles[id] end,
 enemy_forgotten=function(n) return forgotten[n:id()] end}
local function module(name)
 local env=setmetatable({},{__index=_G})
 setfenv(assert(loadfile(scripts..'/'..name..'.script')),env)()
 return env
end
gw_squad_roster=module('gw_squad_roster')
local strings={}
local xml=assert(io.open(scripts..'/../configs/text/rus/st_sim.xml','rb'))
for key,value in xml:read('*a'):gmatch('<string id="([^"]+)">%s*<text>(.-)</text>') do strings[key]=value end
xml:close()
GetString=function(key) return strings[key] or key end
local serial=100
local function smart(owner,x)
 serial=serial+1
 local s={id=serial,is_smart=true,owning_faction=owner,position=pos(x or 0)}
 function s:name() return 'smart_'..self.id end
 objects[s.id]=s;board[s.id]={squads={}};return s
end
local level_positions={}
local default_level={
 valid_vertex=function(id) return level_positions[id]~=nil end,
 vertex_position=function(id) return level_positions[id] end
}
level=default_level
local function npc(id,alive,group)
 local n={id_=id,stalker=true,alive_=alive~=false}
 function n:alive() return self.alive_ end
 function n:best_enemy() return self.enemy end
 function n:id() return self.id_ end
 function n:position()
  if self.pos_ then return self.pos_ end
  local squad=self.squad_
  if not squad then return pos(0) end
  return squad.position or (squad.current_action==1 and squad.home_.position or nil)
 end
 function n:level_vertex_id()
  if self.lvid_ then return self.lvid_ end
  level_positions[self.id_]=self:position()
  return self.id_
 end
 function n:game_vertex_id() return self.gvid_ or actor_level end
 if group then objects[id]={id=id,group_id=group,alive=function() return n:alive() end} end
 db.storage[id]={object=n};return n
end
local function squad(at,members,faction,opts)
 serial=serial+1;opts=opts or {}
 local s={id=serial,is_squad=true,online=true,current_action=opts.action or 1,smart_id=at and at.id,
  assigned_target_id=opts.target,m_game_vertex_id=opts.level or 1,faction=faction or 'csky',members={},added=0,deaths=0,
  home_=at}
 for i=1,members do serial=serial+1;s.members[i]=serial;npc(serial,true,s.id).squad_=s end
 function s:commander_id() return self.members[1] end
 function s:name() return 'squad_'..self.id end
 function s:get_squad_community() return self.faction end
 function s:section_name() return self.faction..'_sim_squad_novice' end
 function s:npc_count() return #self.members end
 function s:squad_members() local i=0;return function() i=i+1;local m=self.members[i];return m and {id=m} end end
 function s:full_size() return 5 end
 function s:reinforce_at_smart(_,size)
  local n=0;while #self.members<size do serial=serial+1;self.members[#self.members+1]=serial;npc(serial,true,self.id);n=n+1 end
  self.added=self.added+n;return n,'ok'
 end
 function s:on_npc_death(se)
  for i,m in ipairs(self.members) do if m==se.id then table.remove(self.members,i);break end end
  self.deaths=self.deaths+1
 end
 objects[s.id]=s;if at then board[at.id].squads[s.id]=true end
 return s
end
local refill=module('gw_squad_refill')
refill.on_game_start()
local update=assert(callbacks.squad_on_update)
local function run(s,seconds) for _=1,seconds/5 do now=now+5000;update(s) end end
local function status(s) return refill.status(s,s:npc_count()) end
local cases=0
local function case(name,fn) logs={};now=now+1000000;fn();cases=cases+1;print('PASS '..name) end
case('a squad at its point refills after exactly sixty calm seconds',function()
 local p=smart('csky');local s=squad(p,2)
 run(s,60);assert(s:npc_count()==2,'not before sixty calm seconds')
 run(s,5);assert(s:npc_count()==5,'refilled to the full size at sixty calm seconds')
 assert(not status(s))
 assert(logs[#logs]:find('2 -> 5 after 60 s',1,true),logs[#logs])
end)
case('an ongoing fight suspends the countdown and calm starts when it clears',function()
 local p=smart('csky');local s=squad(p,3)
 run(s,50);s.sim_combat_manager={};run(s,10)
 assert(s:npc_count()==3 and status(s)=='Пополнение после боя')
 s.sim_combat_manager.disbanded=true;run(s,5)
 assert(status(s)=='Пополнение через 1:00')
 run(s,55);assert(s:npc_count()==3)
 run(s,5);assert(s:npc_count()==5)
end)
case('a hit between checks restarts the live countdown',function()
 local s=squad(smart('csky'),2)
 run(s,50);assert(status(s)=='Пополнение через 0:15')
 contact[s.id]=now+2500
 run(s,5);assert(status(s)=='Пополнение через 0:58')
 run(s,55);assert(s:npc_count()==2)
 run(s,5);assert(s:npc_count()==5)
end)
case('a fighter who sees an enemy keeps the squad in the fight',function()
 local p=smart('csky');local s=squad(p,3)
 db.storage[s.members[1]].object.enemy=npc(999)
 run(s,400);assert(s:npc_count()==3)
 db.storage[s.members[1]].object.enemy=nil;run(s,65);assert(s:npc_count()==5)
end)
case('enemies coming to the point block the refill',function()
 local p=smart('csky');local s=squad(p,2);squad(p,3,'renegate',{action=0,target=p.id})
 run(s,600);assert(s:npc_count()==2,'the point is under attack')
 assert(status(s)=='Пополнение после боя')
end)
case('a dead attacking squad does not hold up the countdown',function()
 local p=smart('csky');local s=squad(p,2);local enemy=squad(p,1,'renegate',{action=0,target=p.id})
 db.storage[enemy.members[1]].object.alive_=false
 run(s,65);assert(s:npc_count()==5)
end)
case('a sweep and a forgotten native target do not count as a fight',function()
 local s=squad(smart('csky'),2)
 local id=s.members[1];roles[id]='sweep';forgotten[id]=true
 db.storage[id].object.enemy=npc(999)
 run(s,65);assert(s:npc_count()==5)
end)
case('no refill on the way, at a foreign point or on another level; the player nearby does not stop it',function()
 local p=smart('csky');local moving=squad(p,2,'csky',{action=0,target=p.id})
 local foreign=squad(smart('renegate'),2)
 local far=squad(smart('csky'),2,'csky',{level=2})
 local near_point=smart('csky',5010);local near=squad(near_point,2)
 for _=1,130 do now=now+5000;update(moving);update(foreign);update(far);update(near) end
 assert(moving:npc_count()==2 and foreign:npc_count()==2 and far:npc_count()==2,'only a squad standing at its own point')
 assert(near:npc_count()==5,'the player 10 m from the point does not stop the refill (2026-11-15)')
 assert(not status(moving) and not status(foreign) and not status(far))
end)
case('changing points clears the previous deadline',function()
 local s=squad(smart('csky'),2);local second=smart('csky')
 run(s,55);s.smart_id=second.id;assert(not status(s))
 run(s,10);assert(s:npc_count()==2 and status(s)=='Пополнение через 0:55')
 run(s,55);assert(s:npc_count()==5)
end)
case('a refused reinforcement retries without starting a new minute',function()
 local s=squad(smart('csky'),2);local reinforce=s.reinforce_at_smart
 s.reinforce_at_smart=function() return 0,'id_limit' end
 run(s,65);assert(s:npc_count()==2 and status(s)=='Пополнение готово, ждём бойцов')
 s.reinforce_at_smart=reinforce;run(s,5);assert(s:npc_count()==5)
end)
case('only the player faction gets the timer, but other factions still refill',function()
 local s=squad(smart('renegate'),2,'renegate')
 run(s,5);assert(not status(s))
 run(s,60);assert(s:npc_count()==5)
end)
case('services, leaders and full squads are left alone',function()
 local p=smart('csky');local svc=squad(p,1);svc.unique=true;local full=squad(p,5)
 run(svc,400);run(full,400);assert(svc:npc_count()==1 and full.added==0)
end)
case('a dead member still listed by the squad is released',function()
 local p=smart('csky');local s=squad(p,4)
 for i=2,4 do db.storage[s.members[i]].object.alive_=false;objects[s.members[i]]={id=s.members[i]} end
 now=now+5000;update(s)
 assert(s:npc_count()==1 and s.deaths==3,'the squad keeps only the living fighter')
 assert(logs[1]:find('was still listed',1,true),tostring(logs[1]))
end)
case('the actual PDA map hint updates the countdown for a depleted squad',function()
 local s=squad(smart('csky'),2)
 function s:commander_id() return self.members[1] end
 sim_squad_scripted={sim_squad_scripted={}}
 sim_offline_control={ocs_power_table={}}
 gm_actor_hunter={hunters_squads={}}
 ui_mm_faction_editor={GetName=function(x) return x end}
 game_relations.get_factions_community=function() return 0 end
 alife=function() return {level_id=function() return actor_level end,
  actor=function() return {community=function() return 'csky' end} end} end
 gw_squad_reports={status=function() end}
 gw_squad_refill=refill
 strformat=string.format
 local map=module('sim_squad')
 run(s,5)
 assert(map.map_hint(s.id):find('Пополнение через 1:00',1,true))
 now=now+1000
 assert(map.map_hint(s.id):find('Пополнение через 0:59',1,true) and s:npc_count()==2)
end)
-- 2026-11-14: a squad tied to its point refills without having "arrived" (commander within 26 m of the centre), and
-- the newcomers appear where the player does not see them instead of not appearing at all.
local function vector3(x,y,z)
 local v=setmetatable({x=x or 0,y=y or 0,z=z or 0},vec)
 function v:set(a,b,c) self.x,self.y,self.z=a,b,c;return self end
 function v:magnitude() return math.sqrt(self.x^2+self.y^2+self.z^2) end
 function v:normalize() local m=self:magnitude();self.x,self.y,self.z=self.x/m,self.y/m,self.z/m;return self end
 return v
end
local function world(blind_beyond_x)
 -- a flat grid of 1 m cells along x and z; a wall at x = blind_beyond_x hides everything behind it from the player
 vector=function() return vector3() end
 -- vertex ids stay below 2^32, like the engine's
 local function vid(x,z) return math.floor(x+0.5)*1000+(math.floor(z+0.5)+500) end
 local function at(v) return pos(math.floor(v/1000),v%1000-500) end
 utils={level_vertex_position=at}
 level={valid_vertex=function(v) return v>=0 and v<4294967295 end,vertex_position=at,
  vertex_in_direction=function(base,dir,dist) local p=at(base);return vid(p.x+dir.x*dist,p.z+dir.z*dist) end,
  ray_vision_transparency=function(from,dir,range)
   if not blind_beyond_x then return 1 end
   local to=from.x+dir.x*range
   return ((from.x<blind_beyond_x)~=(to<blind_beyond_x)) and 0 or 1
  end}
 return vid
end
local function no_world() vector,utils,level,device=nil,nil,default_level,nil end
local function place_of(s)
 local seen
 local original=s.reinforce_at_smart
 s.reinforce_at_smart=function(self,sm,size,place) seen=place or false;return original(self,sm,size) end
 return function() return seen end
end
case('a squad tied to its point refills without having arrived there',function()
 local p=smart('csky');local near=squad(p,2,'csky',{action=0,target=p.id});near.position=pos(60,20)
 local away=squad(p,2,'csky',{action=0,target=p.id});away.position=pos(400,0)
 local leaving=squad(p,2,'csky',{action=0,target=smart('renegate').id});leaving.position=pos(20,0)
 local unknown=squad(p,2,'csky',{action=0,target=p.id})
 run(near,55);assert(near:npc_count()==2 and status(near)=='Пополнение через 0:10','the same minute: '..tostring(status(near)))
 run(near,10);assert(near:npc_count()==5,'60 m from the centre of its own point is at the point')
 for _=1,30 do now=now+5000;update(away);update(leaving);update(unknown) end
 assert(away:npc_count()==2,'a squad still 400 m away is on its way, not at the point')
 assert(leaving:npc_count()==2,'a squad sent elsewhere is leaving')
 assert(unknown:npc_count()==2 and not status(unknown),'no position, no guess')
 near=squad(p,3,'csky',{action=nil});near.position=pos(-40,0)
 run(near,65);assert(near:npc_count()==5,'between two orders the squad still belongs to its point')
end)
case('newcomers appear beside the squad, in the player\'s sight or not',function()
 local vid=world(nil)
 local p=smart('csky',5010);p.m_level_vertex_id,p.m_game_vertex_id=vid(5010,0),7
 -- the player stands 12 m from the squad and looks at it
 local s=squad(p,2);s.position=pos(5012,0)
 function s:commander_id() return self.members[1] end
 local chief=db.storage[s.members[1]].object
 graph_levels[8]=actor_level
 chief.pos_,chief.lvid_,chief.gvid_=pos(5012,0),vid(5012,0),8
 local se=objects[s.members[1]]
 se.position,se.m_level_vertex_id,se.m_game_vertex_id=chief.pos_,chief.lvid_,chief.gvid_
 local place=place_of(s)
 run(s,65)
 local where=place()
 assert(s:npc_count()==5 and where,'refilled with the player 12 m away')
 assert(where.lvid==vid(5012,0) and where.gvid==8 and where.pos:distance_to_sqr(pos(5012,0))<1,'at the commander\'s place')
 no_world()
end)
case('a squad standing aside gets its newcomers next to itself',function()
 local vid=world(nil)
 local p=smart('csky',20000);p.m_level_vertex_id,p.m_game_vertex_id=vid(20000,0),3
 local s=squad(p,2,'csky',{action=0,target=p.id});s.position=pos(20080,0)
 function s:commander_id() return self.members[1] end
 local chief=db.storage[s.members[1]].object
 graph_levels[4]=actor_level
 chief.pos_,chief.lvid_,chief.gvid_=pos(20080,0),vid(20080,0),4
 local se=objects[s.members[1]]
 se.position,se.m_level_vertex_id,se.m_game_vertex_id=chief.pos_,chief.lvid_,chief.gvid_
 local place=place_of(s)
 run(s,65)
 local where=place()
 assert(s:npc_count()==5 and where,'refilled')
 assert(where.pos:distance_to_sqr(pos(20080,0))<1 and where.gvid==4 and where.lvid==vid(20080,0),
  'beside the squad, not at the centre of the point 80 m away')
 no_world()
end)
case('online recruits use the live commander after leaving the old base',function()
 local vid=world(nil)
 local p=smart('csky',400);p.m_level_vertex_id,p.m_game_vertex_id=vid(400,0),1
 local s=squad(p,3);s.position=pos(100,0)
 local id=s:commander_id()
 local chief=db.storage[id].object
 chief.pos_,chief.lvid_,chief.gvid_=pos(420,0),vid(420,0),1
 local se=objects[id]
 se.position,se.m_level_vertex_id,se.m_game_vertex_id=pos(100,0),vid(100,0),1
 local place=place_of(s)
 run(s,65)
 local where=place()
 assert(s:npc_count()==5 and where and where.pos:distance_to_sqr(pos(420,0))<1 and where.lvid==vid(420,0),
  'new recruits would otherwise take command back at the old base')
 no_world()
end)
case('missing and mismatched live locations wait for a coherent client sample',function()
 local vid=world(nil)
 local p=smart('csky',400);p.m_level_vertex_id,p.m_game_vertex_id=vid(400,0),1
 local s=squad(p,3);s.position=pos(410,0)
 local id=s:commander_id()
 local chief=db.storage[id].object
 db.storage[id]=nil
 local place=place_of(s)
 run(s,65)
 assert(s:npc_count()==3 and not place(),'missing online object does not spawn remotely')
 db.storage[id]={object=chief}
 chief.pos_,chief.lvid_,chief.gvid_=pos(410,0),vid(100,0),1
 run(s,5)
 assert(s:npc_count()==3 and not place(),'old level vertex does not match current coordinates')
 chief.lvid_,chief.gvid_=vid(410,0),2
 run(s,5)
 assert(s:npc_count()==3 and not place(),'game vertex on another level')
 chief.gvid_=1
 run(s,5)
 assert(s:npc_count()==5 and place().lvid==vid(410,0),'retry at the next check without restarting the minute')
 no_world()
end)
case('an offline squad without a commander location uses a nearby validated smart vertex',function()
 local p=smart('csky',30000);p.m_level_vertex_id,p.m_game_vertex_id=30000,1
 level_positions[30000]=p.position
 local s=squad(p,2);s.online=false;s.position=pos(30000,0)
 local place=place_of(s)
 run(s,65)
 local where=place()
 assert(s:npc_count()==5 and where and where.lvid==30000 and where.gvid==1)
end)
case('an offline squad beyond the smart fallback radius waits for its commander location',function()
 local p=smart('csky',30000);p.m_level_vertex_id,p.m_game_vertex_id=30000,1
 level_positions[30000]=p.position
 local s=squad(p,2);s.online=false;s.position=pos(30050,0)
 local place=place_of(s)
 run(s,65)
 assert(s:npc_count()==2 and not place())
 local chief=objects[s:commander_id()]
 local place_id=30050
 level_positions[place_id]=s.position
 chief.position,chief.m_level_vertex_id,chief.m_game_vertex_id=s.position,place_id,1
 run(s,5)
 assert(s:npc_count()==5 and place().lvid==place_id,'offline refills still use their coherent server position')
end)
print('ALL SQUAD REFILL CHECKS PASSED ('..cases..' cases)')

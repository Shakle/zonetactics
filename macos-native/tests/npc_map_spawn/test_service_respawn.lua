-- Run the real check_npc path, service accounting and live-roster checks without the game.
local scripts=assert(arg[1],"scripts directory")
local V={};V.__index=V
function vector() return setmetatable({x=0,y=0,z=0},V) end
function V:set(x,y,z) self.x,self.y,self.z=x,y,z;return self end
function V:distance_to_sqr(p) return (self.x-p.x)^2+(self.y-p.y)^2+(self.z-p.z)^2 end
V.__eq=function() error("engine vectors cannot be compared by ==") end
local function pos(x) return vector():set(x,0,0) end
GetString=function(s) return s end
MAX_COUNT_ID_SIZE=65535
smart_terrain={se_smart_terrain={}}
local objects,created,logs,now,serial,explorers,packed
gw_location_pack_data={uniqueSmarts={}}
SIMBOARD={smarts={}}
sim_offline_control={squads_by_level={}}
sim_brain={actor_faction="csky"}
sim_factions={faction_information={csky={respawn_unique=10},army={respawn_unique=10},stalker={respawn_unique=10}}}
db={storage={}}
IsSmart=function(s) return s and s.is_smart or false end
IsSquad=function(s) return s and s.is_squad or false end
alife_object=function(id) return objects[id] end
local gg={}
function gg:valid_vertex_id(id) return type(id)=="number" and id>0 and id<100 end
function gg:vertex(id) return {level_id=function() return id end} end
game_graph=function() return gg end
game={get_game_time=function() local t=now;return {t=t,diffSec=function(_,o) return t-o.t end} end}
game_relations={is_factions_enemies=function(a,b)
 return (a=="army" and b~="army") or (b=="army" and a~="army")
end}
function game_relations.get_factions_community(a,b) return game_relations.is_factions_enemies(a,b) and -5000 or 5000 end
axr_main={config={r_value=function(_,_,key,_,default) if key=="enable_spawn_explorers" then return explorers end;return default end}}
printf=function(fmt,...) local a={...};logs[#logs+1]=(fmt:gsub("%%s",function() return tostring(table.remove(a,1)) end)) end
utils={resolve_board_squad=function(ids,id) local s=objects[id];if IsSquad(s) then return s end;ids[id]=nil end}
gw_squad_combat={combat_active=function(n) return n.fighting==true end}
sim_garrison_pack={get_meta_service_counts=function() return packed end}
local roster={};local chunk=assert(loadfile(scripts.."/gw_squad_roster.script"));setfenv(chunk,setmetatable(roster,{__index=_G}));chunk()
gw_squad_roster=roster
assert(loadfile(scripts.."/sim_smart.script"))()

local function point(id,x,owner)
 local p={id=id,is_smart=true,online=true,level_id=1,m_game_vertex_id=1,position=pos(x or 0),owning_faction=owner or "csky",
  props={base=1,camp=0,lair=0,territory=0,resource=0}}
 function p:name() return "base_"..self.id end
 objects[id]=p;SIMBOARD.smarts[id]={squads={}}
 uniqueSmarts[p:name()]={1,1,1,1,1}
 return p
end
local function squad(p,faction,x,opts)
 opts=opts or {};serial=serial+1
 local s={id=serial,is_squad=true,online=opts.online~=false,position=pos(x or p.position.x),m_game_vertex_id=opts.level or 1,
  faction=faction or p.owning_faction,smart_id=opts.target or p.id,assigned_target_id=opts.target or p.id,members={}}
 function s:get_squad_community() return self.faction end
 function s:name() return (self.section or self.faction.."_sim_squad_novice")..self.id end
 function s:npc_count() return #self.members end -- may still include dead/recycled members
 function s:squad_members() local i=0;return function() i=i+1;return self.members[i] and {id=self.members[i]} end end
 serial=serial+1;local member_id=serial;s.members[1]=member_id
 local se={id=member_id,group_id=s.id,alive_=true};function se:alive() return self.alive_ end
 objects[member_id]=se
 local npc={pos=s.position,alive_=true};function npc:alive() return self.alive_ end;function npc:position() return self.pos end
 db.storage[member_id]={object=npc}
 objects[s.id]=s
 if not opts.unassigned then SIMBOARD.smarts[p.id].squads[s.id]=s end
 local ids=sim_offline_control.squads_by_level[s.m_game_vertex_id] or {};sim_offline_control.squads_by_level[s.m_game_vertex_id]=ids;ids[s.id]=true
 return s,npc,se
end
sim_squad={create_squad=function(p,faction,_,section)
 local s=squad(p,faction);s.section=section
 created[#created+1]={smart=p.id,faction=faction,section=section,squad=s}
 return s
end}
local function reset()
 objects,created,logs,now,serial,explorers,packed={},{},{},0,100,true,{}
 SIMBOARD.smarts={};sim_offline_control.squads_by_level={};db.storage={};sim_brain.actor_faction="csky"
 uniqueSmarts={};unique_check_timers={};unique_check_next_update={}
end
local selected=os.getenv("SIM_CASE");local cases=0
local function case(name,fn)
 if selected and not name:find(selected,1,true) then return end
 reset();fn();cases=cases+1;print("PASS "..name)
end
local function poll(p,count)
 for _=1,count or 1 do check_npc(p);now=now+1 end
end
local function assert_services(n,faction)
 assert(#created==n,"expected "..n.." service creations, got "..#created)
 for _,s in ipairs(created) do assert(s.faction==(faction or "csky")) end
end
case("peace restores all six service types exactly once",function()
 local p=point(1);poll(p);assert_services(6);poll(p,20);assert_services(6)
end)
case("an attacking squad blocks every service even between shots",function()
 local p=point(1);squad(p,"army",120);poll(p,1200);assert_services(0)
 assert(unique_check_timers[p.id]==nil,"a siege must not consume the pending respawn timer")
 assert(#logs==1,"one pause message, not one per update")
end)
case("a missing specialist cannot bypass its timer during an attack",function()
 local p=point(1);poll(p);assert_services(6)
 local dead=created[2].squad -- mechanic, after explorer
 objects[dead.id]=nil;SIMBOARD.smarts[p.id].squads[dead.id]=nil
 squad(p,"army",100);local timer=unique_check_timers[p.id]
 poll(p,10);assert_services(6);assert(rawequal(timer,unique_check_timers[p.id]))
end)
case("nearby attackers outside the base board still block respawn",function()
 local p=point(1);squad(p,"army",40,{unassigned=true,target=99});poll(p);assert_services(0)
end)
case("the last dead defender is not needed to keep a siege blocked",function()
 local p=point(1);local g,_,dead=squad(p,"csky");dead.alive_=false
 squad(p,"army",100);poll(p);assert_services(0)
end)
case("the death of the final attacker releases restoration despite stale npc_count",function()
 local p=point(1);local e,n,se=squad(p,"army",100);poll(p);assert_services(0)
 se.alive_=false;n.alive_=false;assert(e:npc_count()==1)
 poll(p);assert_services(6);poll(p);assert_services(6)
end)
case("withdrawal releases the existing pending timer",function()
 local p=point(1);local e=squad(p,"army",120);poll(p);assert_services(0)
 e.position=pos(300);poll(p);assert_services(6)
end)
case("capture restores services for the current owner",function()
 local p=point(1);squad(p,"army",100);poll(p);assert_services(0)
 p.owning_faction="army";sim_brain.actor_faction="army";poll(p);assert_services(6,"army")
end)
case("manual capture blocks services until completed",function()
 local p=point(1);p.manual_capture=10000;poll(p);assert_services(0)
 p.manual_capture=nil;poll(p);assert_services(6)
end)
case("ownership transition blocks services until completed",function()
 local p=point(1);p.time_to_capture=10000;poll(p);assert_services(0)
 p.time_to_capture=nil;poll(p);assert_services(6)
end)
case("a nearby friendly or neutral squad is not an attack",function()
 local p=point(1);squad(p,"stalker",20);poll(p);assert_services(6)
end)
case("distant assignments and other levels do not freeze a peaceful base",function()
 local p=point(1);squad(p,"army",400);squad(p,"army",20,{level=2});poll(p);assert_services(6)
end)
case("a peaceful enemy garrison at another point is not a siege",function()
 local p=point(1);squad(p,"army",120,{unassigned=true,target=99});poll(p);assert_services(6)
end)
case("combat at the base catches a shooter from another point",function()
 local p=point(1);local _,n=squad(p,"csky");n.fighting=true
 squad(p,"army",120,{unassigned=true,target=99});poll(p);assert_services(0)
 n.fighting=false;poll(p);assert_services(6)
end)
case("an active offline combat manager blocks until disbanded",function()
 local p=point(1);local g=squad(p,"csky",0,{online=false});g.sim_combat_manager={}
 poll(p);assert_services(0);g.sim_combat_manager.disbanded=true;poll(p);assert_services(6)
end)
case("a recycled member id does not manufacture a living attacker",function()
 local p=point(1);local e,_,se=squad(p,"army",100);se.group_id=e.id+10;poll(p);assert_services(6)
end)
case("stale entries are never dereferenced",function()
 local p=point(1)
 SIMBOARD.smarts[p.id].squads[65500]=setmetatable({},{__index=function() error("released object") end})
 sim_offline_control.squads_by_level[1]={[65500]=true};poll(p);assert_services(6)
end)
case("an attack preserves existing services and creates no replacements",function()
 local p=point(1);poll(p);local retained={}
 for _,s in ipairs(created) do retained[s.squad.id]=objects[s.squad.id] end
 squad(p,"army",100);now=1000;poll(p);assert_services(6)
 for id,s in pairs(retained) do assert(rawequal(objects[id],s)) end
end)
case("hiring a trader cannot force a spawn during an attack",function()
 local p=point(1);uniqueSmarts[p:name()]=nil;explorers=false
 local e=squad(p,"army",100);spawnTraderOnSmart(p);assert_services(0)
 e.position=pos(300);poll(p);assert_services(1)
 assert(created[1].section=="csky_sim_squad_trader")
end)
case("hiring a mechanic cannot force a spawn during an attack",function()
 local p=point(1);uniqueSmarts[p:name()]=nil;explorers=false
 local e=squad(p,"army",100);spawnMechanicOnSmart(p);assert_services(0)
 e.position=pos(300);poll(p);assert_services(1)
 assert(created[1].section=="csky_sim_squad_mechanic")
end)
case("offline and disabled faction checks remain dormant",function()
 local p=point(1);p.online=false;poll(p);assert_services(0)
 p.online=true;p.owning_faction="disabled";poll(p);assert_services(0)
end)
case("an attack at one base does not suspend another base",function()
 local a=point(1);local b=point(2,500);squad(a,"army",100)
 poll(a);assert_services(0);poll(b);assert_services(6)
 for _,s in ipairs(created) do assert(s.smart==b.id) end
end)
case("packed services still occupy their slots",function()
 local p=point(1);packed={trader=1,mechanic=1,barmen=1,medik=1,unik=1,explorer=1}
 poll(p);assert_services(0)
end)
case("a guide retains its original peaceful respawn timer",function()
 local p=point(1);uniqueSmarts[p:name()]={0,0,0,0,0};poll(p);assert_services(1)
 local guide=created[1].squad;objects[guide.id]=nil;SIMBOARD.smarts[p.id].squads[guide.id]=nil
 now=1;poll(p);assert_services(1);now=601;poll(p);assert_services(2)
end)
assert(not selected or cases>0,"unknown SIM_CASE")
print("ALL SERVICE RESPAWN CHECKS PASSED ("..cases.." cases)")

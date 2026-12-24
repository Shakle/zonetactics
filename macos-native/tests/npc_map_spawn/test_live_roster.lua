-- Radio messages are exercised by test_squad_reports; these fixtures isolate tactical/map decisions.
gw_squad_reports={gather=function() end,attack=function() end,order=function() end,
 captured=function() return false end,status=function() return nil end}
local scripts=assert(arg[1], 'scripts directory')
local objects={};local meta={};db={storage={},actor={}};MAX_COUNT_ID_SIZE=65535
GetString=function(s) return s end;strformat=string.format
local V={};V.__index=V
function V:distance_to_sqr(p) return (self.x-p.x)^2+(self.y-p.y)^2+(self.z-p.z)^2 end
local function pos(x) return setmetatable({x=x,y=0,z=0},V) end
alife_object=function(id) return objects[id] end
IsWounded=function(npc) return npc.wounded==true end
IsSquad=function(o) return type(o)=='table' and o.squad==true end
IsUniqSquad=function(o) return o.unique==true end
IsStalker=function(o) return o~=nil and not o.squad end
local function module(name)
 local path=scripts
 if os.getenv('GW_BASELINE') and (name=='sim_smart' or name=='sim_squad') then path=os.getenv('GW_BASELINE') end
 local env=setmetatable({},{__index=_G});local c=assert(loadfile(path..'/'..name..'.script'));setfenv(c,env);c();return env
end
gw_squad_roster=module('gw_squad_roster')
gw_squad_refill=module('gw_squad_refill')
local board={squads={}};local smart={id=1,max_population=10,owning_faction='csky'}
SIMBOARD={smarts={[1]=board}};gw_location_pack_data={uniqueSmarts={}};smart_terrain={se_smart_terrain={}}
utils={get_smart_type_name=function() return 'point' end,resolve_board_squad=function(_,id) return objects[id] end}
sim_garrison_pack={get_meta_entries=function() return meta end,is_combat_meta_entry=function(e) return e.combat end,
 get_meta_npc_count=function() local n=0;for _,e in ipairs(meta) do n=n+(e.npc_count or 0) end;return n end}
local smarts=module('sim_smart')
local function squad(id,n)
 local sq={id=id,squad=true,online=true,current_action=1,registered_in_simultaion=true,assigned_target_id=1,ids={}}
 function sq:npc_count() return #self.ids end
 function sq:commander_id() return self.ids[1] end
 function sq:get_squad_community() return 'csky' end
 function sq:get_script_target() return nil end
 function sq:squad_members() local i=0;return function() i=i+1;if self.ids[i] then return {id=self.ids[i]} end end end
 function sq:section_name() return 'csky_sim_squad_veteran' end
 for i=1,n do
  local mid=id*100+i;sq.ids[i]=mid
  local se={id=mid,group_id=id,live=true,position=pos(i),character_name=function() return 'Commander' end}
  function se:alive() return self.live end
  objects[mid]=se
  local npc={live=true,p=se.position,alive=function(self) return self.live end,position=function(self) return self.p end}
  db.storage[mid]={object=npc}
 end
 objects[id]=sq;board.squads[id]=sq;return sq
end
local cases=0
local function case(name,fn) objects={};db.storage={};board.squads={};meta={};fn();cases=cases+1;print('PASS '..name) end
case('one survivor in a five-member native roster counts as one',function()
 local sq=squad(10,5)
 for i=2,5 do objects[sq.ids[i]].live=false end
 assert(sq:npc_count()==5 and gw_squad_roster.count(sq)==1)
 local here,way=smarts.squad_people(smart,'csky');assert(here==1 and way==0)
end)
case('client death wins over a delayed server death flag',function()
 local sq=squad(10,5);for i=2,5 do db.storage[sq.ids[i]].object.live=false end
 assert(gw_squad_roster.count(sq)==1)
end)
case('missing and reused IDs cannot inflate the old squad',function()
 local sq=squad(10,3);objects[sq.ids[2]]=nil;objects[sq.ids[3]].group_id=99
 assert(gw_squad_roster.count(sq)==1 and #sq.ids==3,'tooltip must not mutate membership')
end)
case('offline living members still count without client objects',function()
 local sq=squad(10,5);sq.online=false;db.storage={};assert(gw_squad_roster.count(sq)==5)
end)
case('wounded and separated members have explicit details',function()
 local sq=squad(10,5);db.storage[sq.ids[2]].object.wounded=true;db.storage[sq.ids[5]].object.p=pos(200)
 local total,wounded,nearby=gw_squad_roster.count(sq,true);assert(total==5 and wounded==1 and nearby==4)
end)
case('one living squad and an empty squad show one, not two',function()
 local a=squad(10,1);local b=squad(20,5);for _,id in ipairs(b.ids) do objects[id].live=false end
 assert(smarts.get_squad_count_without_unique(smart,'csky')==1)
 local free,limit,own,people,occupied=smarts.map_spawn_capacity(smart,'csky')
 assert(free==1 and limit==2 and own==1 and people==1 and occupied==1)
end)
case('a departing squad is not counted as a stationary garrison',function()
 squad(10,1);squad(20,5).assigned_target_id=2
 assert(smarts.get_squad_count_without_unique(smart,'csky')==1)
 assert(smarts.squad_people(smart,'csky')==1)
end)
case('living arrivals and packed survivors count once; empty packed groups do not',function()
 squad(10,1).current_action=0;meta={{faction='csky',combat=true,npc_count=2},{faction='csky',combat=true,npc_count=0}}
 assert(smarts.get_squad_count_without_unique(smart,'csky')==1 and smarts.squads_on_the_way(smart,'csky')==1)
 local here,way=smarts.squad_people(smart,'csky');assert(here==2 and way==1)
 local _,_,_,people,occupied=smarts.map_spawn_capacity(smart,'csky');assert(people==3 and occupied==2)
end)
case('actual squad tooltip reports one survivor and refreshes through the provider',function()
 local sq=squad(10,5);for i=2,5 do objects[sq.ids[i]].live=false end
 sim_squad_scripted={sim_squad_scripted={}}
 sim_offline_control={ocs_power_table={}};gm_actor_hunter={hunters_squads={}};is_squad_monster={}
 ui_mm_faction_editor={GetName=function(x) return x end}
 game_relations={get_factions_community=function() return 0 end}
 alife=function() return {actor=function() return {community=function() return 'csky' end} end} end
 local squads=module('sim_squad');sq.get_squad_relation=nil
 local text=squads.map_hint(sq.id);assert(text:find('st_sim_squad_in: 1',1,true),text)
 objects[sq.ids[2]].live=true
 text=squads.map_hint(sq.id);assert(text:find('st_sim_squad_in: 2',1,true),text)
end)
print('ALL LIVE ROSTER CHECKS PASSED ('..cases..' cases)')

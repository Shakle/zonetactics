-- Actual sim_smart ownership, live roster and normal defense production, without launching the game.
local scripts=assert(arg[1]);local selected=os.getenv('SIM_OCCUPATION_CASE')
local objects,boards,metas,created,news,logs={},{},{},{},0,{}
local now=100000;MAX_COUNT_ID_SIZE=65535
GetString=function(s) return s end
gw_location_pack_data={uniqueSmarts={}};smart_terrain={se_smart_terrain={}}
db={storage={},actor={}};sim_brain={actor_faction='csky'}
sim_tables={ignore={},level_offsets={}}
sim_offline_control={ocs_power_table={},squads_by_level={}}
gw_squad_reports={captured=function() return false end}
sim_offline_to_online={switch_control_news=function() news=news+1 end}
local V={};V.__index=V
function V:distance_to_sqr(p) return (self.x-p.x)^2+(self.y-p.y)^2+(self.z-p.z)^2 end
local function pos(x,z) return setmetatable({x=x,y=0,z=z or 0},V) end
function time_global() return now end
function alife_object(id) return objects[id] end
function IsSmart(p) return p and p.smart==true end
function IsSquad(p) return p and p.squad==true end
function IsUniqSquad(s) return s.unique==true end
function IsLeaderSquad(s) return s.leader==true end
function IsWounded(n) return false end
function game_graph() return {valid_vertex_id=function(_,id) return id==1 or id==2 end,
 vertex=function(_,id) assert(id==1 or id==2,'invalid game graph vertex');return {level_id=function() return id end} end} end
function alife() return {level_id=function() return 1 end,has_enough_ids=function() return true end} end
game={get_game_time=function() local t=now;return {diffSec=function(_,other) return (t-other.t)/1000 end,t=t} end}
game_relations={is_factions_enemies=function(a,b) return a~=b end}
utils={get_smart_type_name=function(p) return p.kind end,debug=function() end,debug_stack=function() end,
 resolve_board_squad=function(_,id) return objects[id] end}
axr_main={config={r_value=function(_,_,_,_,default) return default end}}
sim_garrison_pack={get_meta_entries=function(id) return metas[id] or {} end,
 remove_meta_entry=function(p,i) table.remove(metas[p.id],i) end,
 get_meta_npc_count=function() return 0 end,is_combat_meta_entry=function(e) return e.combat end}
sim_factions={faction_information={army={faction_passive_npc_limit=1000,passive_npc=0,respawn_defend=1}}}
function printf(fmt,...) local args={...};logs[#logs+1]=(fmt:gsub('%%s',function() return tostring(table.remove(args,1)) end)) end
local function load(name)
 local env=setmetatable({}, {__index=_G});setfenv(assert(loadfile(scripts..'/'..name..'.script')),env)();return env
end
gw_squad_roster=load('gw_squad_roster')
local S=load('sim_smart')
sim_smart=S
local C=load('sim_smart_capture')
sim_smart_capture=C
local serial=100
local function point(id,kind,x,owner)
 local p={id=id,smart=true,kind=kind or 'base',position=pos(x or 0),m_game_vertex_id=1,owning_faction=owner or 'none',
  max_population=35,arrive_dist=26,props={base=kind=='base' and 1 or 0,camp=0,lair=0,resource=0,territory=0}}
 function p:name() return self.id==1 and 'esc_military_blokpost' or 'smart_'..self.id end
 objects[id]=p;boards[id]={squads={}};return p
end
local function squad(faction,x,n,opts)
 opts=opts or {};serial=serial+1;local id=serial
 local s={id=id,squad=true,position=pos(x),m_game_vertex_id=opts.level or 1,
  current_action=opts.action or 0,smart_id=opts.target or 2,assigned_target_id=opts.target or 2,
  current_target_id=opts.target or 2,registered_in_simultaion=not opts.unregistered,ids={},
  unique=opts.unique,leader=opts.leader,section=opts.section or faction..'_sim_squad_zelen'}
 function s:name() return self.section..self.id end
 function s:section_name() return self.section end
 function s:get_squad_community() return faction end
 function s:npc_count() return #self.ids end
 function s:get_script_target() return nil end
 function s:squad_members() local i=0;return function() i=i+1;if self.ids[i] then return {id=self.ids[i]} end end end
 for i=1,n do
  local mid=id*100+i;s.ids[i]=mid
  objects[mid]={id=mid,group_id=id,alive=function() return true end}
 end
 objects[id]=s;sim_offline_control.squads_by_level[s.m_game_vertex_id]=sim_offline_control.squads_by_level[s.m_game_vertex_id] or {}
 sim_offline_control.squads_by_level[s.m_game_vertex_id][id]=true
 sim_offline_control.ocs_power_table[id]=n*100
 return s
end
sim_squad={remove_squad=function(s) objects[s.id]=nil end,get_spawn_section_name=function(f) return f..'_sim_squad_zelen' end,
 create_squad=function(p,f)
  local s=squad(f,p.position.x,3,{target=p.id,action=1});boards[p.id].squads[s.id]=s
  created[#created+1]=s;return s
 end}
local p
local function reset()
 now=now+20000
 objects,boards,metas,created,news,logs={},{},{},{},0,{}
 SIMBOARD={smarts=boards};db.storage={};sim_offline_control.squads_by_level={};sim_offline_control.ocs_power_table={}
 S.smart_owners={};S.defense_timers={};S.defense_next_update={}
 p=point(1,'base',0);point(2,'base',200,'csky')
end
local cases=0
local function case(name,fn)
 if selected and not name:find(selected,1,true) then return end
 reset();fn();cases=cases+1;print('PASS '..name)
end
case('an army squad targeting an empty base captures it inside its arrival footprint',function()
 local s=squad('army',32,2,{target=1});s.smart_id=2;S.check_owner(p)
 assert(p.owning_faction=='army' and S.smart_owners[1]=='army' and p.defense_count==1 and p.defense_power==200)
 assert(s.assigned_target_id==1 and s.current_target_id==1 and s.smart_id==2 and s.current_action==0)
 assert(not boards[1].squads[s.id] and news==1 and #created==0)
end)
case('a squad passing through an empty smart with another target does not capture it',function()
 for _,kind in ipairs({'base','territory','camp','point','resource'}) do
  for _,x in ipairs({10,32}) do
   reset();p.kind=kind;p.props.base=0;p.props[kind]=1
   local s=squad('army',x,2,{target=2});S.check_owner(p)
   assert(p.owning_faction=='none' and news==0 and s.assigned_target_id==2)
  end
 end
end)
case('ordering all squads off an owned base immediately releases ownership even while departing',function()
 local s=squad('army',10,2,{target=1,action=1});boards[1].squads[s.id]=s
 S.check_owner(p);assert(p.owning_faction=='army' and news==1)
 boards[1].squads[s.id]=nil
 s.assigned_target_id=2;s.current_target_id=2;s.current_action=0
 S.check_owner(p)
 assert(p.owning_faction=='none' and news==2)
end)
case('a departing squad still on the board with another target does not hold ownership',function()
 local s=squad('army',10,2,{target=1,action=1});boards[1].squads[s.id]=s
 S.check_owner(p);assert(p.owning_faction=='army' and news==1)
 s.assigned_target_id=2;s.current_target_id=2;s.current_action=0
 S.check_owner(p)
 assert(p.owning_faction=='none' and news==2)
end)
case('the occupied base stays owned on subsequent checks without duplicate capture news',function()
 squad('army',10,2,{target=1});S.check_owner(p);S.check_owner(p)
 assert(p.owning_faction=='army' and news==1)
end)
case('normal base reinforcement starts once occupation establishes an owner',function()
 squad('army',10,1,{target=1});S.check_owner(p);S.spawn_defense_squad(p)
 assert(p.owning_faction=='army' and #created==1 and created[1]:get_squad_community()=='army')
 S.spawn_defense_squad(p);assert(#created==1,'normal cooldown must still apply')
end)
case('a newly occupied secure base can raise its guard despite an exhausted faction cap',function()
 squad('army',10,1,{target=1});S.check_owner(p)
 local fi=sim_factions.faction_information.army;fi.passive_npc=1000;S.spawn_defense_squad(p);fi.passive_npc=0
 assert(p.owning_faction=='army' and #created==1)
end)
case('only a successful packed insertion starts the off-level defense timer',function()
 p.owning_faction='army';p.m_game_vertex_id=2
 sim_offline_control.estimate_npc_count=function() return 3 end
 sim_offline_control.estimate_squad_power=function() return 300 end
 sim_garrison_pack.insert_meta_entry=function() return false end
 S.spawn_defense_squad(p)
 assert(not S.defense_timers[1], 'a failed off-level insertion has no production cooldown')
 sim_garrison_pack.insert_meta_entry=function(_,entry)
  assert(entry.faction=='army' and entry.npc_count==3)
  metas[1]={entry};return true
 end
 now=now+11000;S.spawn_defense_squad(p)
 assert(metas[1] and S.defense_timers[1].t==now and #created==0,'successful meta insert advances the same production clock')
 sim_garrison_pack.insert_meta_entry=nil
end)
case('standing near the base outside its arrival footprint does not capture it',function()
 squad('army',40,3,{target=1});S.check_owner(p);assert(p.owning_faction=='none' and news==0)
end)
case('a custom arrival radius is respected',function()
 p.arrive_dist=50;squad('army',45,2,{target=1});S.check_owner(p);assert(p.owning_faction=='army')
end)
case('another level and stale level-index entries cannot capture the point',function()
 local s=squad('army',10,3,{level=2,target=1});sim_offline_control.squads_by_level[1]={[s.id]=true,[9999]=true}
 S.check_owner(p);assert(p.owning_faction=='none')
end)
case('an invalid graph vertex in a stale level index is ignored safely',function()
 local s=squad('army',10,3,{target=1});s.m_game_vertex_id=65535
 S.check_owner(p);assert(p.owning_faction=='none')
end)
case('dead missing and recycled member IDs do not create a living occupation',function()
 local s=squad('army',10,3,{target=1})
 objects[s.ids[1]].alive=function() return false end;objects[s.ids[2]]=nil;objects[s.ids[3]].group_id=9999
 assert(s:npc_count()==3 and gw_squad_roster.count(s)==0)
 S.check_owner(p);assert(p.owning_faction=='none')
end)
case('a dead online member wins over the delayed server alive flag',function()
 local s=squad('army',10,1,{target=1});db.storage[s.ids[1]]={object={alive=function() return false end}}
 S.check_owner(p);assert(p.owning_faction=='none')
end)
case('services leaders unique squads and unregistered squads cannot establish ownership alone',function()
 for _,opts in ipairs({{target=1,section='army_sim_squad_trader'},{target=1,section='army_sim_squad_mechanic'},
  {target=1,section='army_sim_squad_barmen'},{target=1,section='army_sim_squad_medik'},{target=1,section='army_sim_squad_explorer'},
  {target=1,unique=true},{target=1,leader=true},{target=1,unregistered=true}}) do
  reset();squad('army',10,1,opts);S.check_owner(p);assert(p.owning_faction=='none')
 end
end)
case('monster zombie and ignored squads do not capture neutral bases through the fallback',function()
 for _,f in ipairs({'monster','zombied','trader'}) do reset();squad(f,10,2,{target=1});S.check_owner(p);assert(p.owning_faction=='none') end
 reset();squad('army',10,2,{target=1});sim_tables.ignore.army_sim_squad_zelen=true;S.check_owner(p)
 sim_tables.ignore.army_sim_squad_zelen=nil;assert(p.owning_faction=='none')
end)
case('mixed living factions leave the empty base contested',function()
 squad('army',10,3,{target=1});squad('csky',-10,1,{target=1});S.check_owner(p);assert(p.owning_faction=='none' and news==0)
end)
case('a nearby hostile unique service also prevents a free capture',function()
 squad('army',10,3,{target=1});squad('csky',-10,1,{unique=true,section='csky_sim_squad_trader'})
 S.check_owner(p);assert(p.owning_faction=='none')
end)
case('dead foreign occupants do not keep the base contested',function()
 squad('army',10,2,{target=1});local other=squad('csky',-10,1,{target=1});objects[other.ids[1]].alive=function() return false end
 S.check_owner(p);assert(p.owning_faction=='army')
end)
case('existing assigned garrisons retain their normal ownership rules',function()
 local s=squad('csky',0,1,{target=1,action=1});boards[1].squads[s.id]=s
 squad('army',10,3,{target=1});S.check_owner(p);assert(p.owning_faction=='csky')
end)
case('packed garrisons retain ownership without physical recovery',function()
 metas[1]={{faction='csky',npc_count=3,power=300,combat=true}};squad('army',10,3,{target=1})
 S.check_owner(p);assert(p.owning_faction=='csky')
end)
case('manual captures and pending capture state are preserved',function()
 squad('army',10,3,{target=1});p.manual_capture=now+10000;S.check_owner(p);assert(p.owning_faction=='none')
 p.manual_capture=nil;p.time_to_capture=now+10000;S.check_owner(p);assert(p.owning_faction=='none')
end)
case('territories and ordinary points ignore squads passing through with another target',function()
 for _,kind in ipairs({'base','territory','point','camp','resource'}) do
  reset();p.kind=kind;p.props.base=0;p.props[kind]=1;squad('army',10,3,{target=2})
  S.check_owner(p);assert(p.owning_faction=='none')
 end
end)
case('a missing board or level index does not invent ownership',function()
 squad('army',10,3,{target=1});SIMBOARD.smarts[1]=nil;S.check_owner(p);assert(p.owning_faction=='none')
 reset();squad('army',10,3,{target=1});sim_offline_control.squads_by_level=nil;S.check_owner(p);assert(p.owning_faction=='none')
end)
case('moving away releases a solely physical occupation under the original empty-base policy',function()
 local s=squad('army',10,2,{target=1});S.check_owner(p);s.position=pos(50);S.check_owner(p)
 assert(p.owning_faction=='none' and news==2)
end)
local function start_at_point(manual)
 p.online=true
 local money, captures, events=10000,0,{}
 db.actor={position=function() return p.position end,money=function() return money end,
  give_money=function(_,amount) money=money+amount end}
 sim_brain.initialized=true
 sim_factions.faction_information.csky={base_count=0}
 axr_main.config.r_value=function(_,_,key,_,default) if key=='enable_manual_capture' then return manual end;return default end
 utils.smart_capture_news=function() end
 strformat=string.format
 has_alife_info=function() return false end
 xr_statistic={inc_smart=function() captures=captures+1 end}
 SendScriptCallback=function(name) events[name]=(events[name] or 0)+1 end
 local function update()
  S.check_owner(p)
  C.smart_terrain_on_update(p)
 end
 return update,function() return money,captures end,events
end
case('capture cancels instead of creating a squad at a territory taken by bandits',function()
 p.kind='territory';p.props.base=0
 local update,result,events=start_at_point(true)
 update();assert(p.manual_capture and #created==0)
 local bandits=squad('bandit',10,3,{target=p.id,action=1});boards[p.id].squads[bandits.id]=bandits
 now=now+C.capture_time+1;update()
 local money,captures=result()
 assert(p.owning_faction=='bandit' and not p.manual_capture)
 assert(#created==0 and money==10000 and captures==0,'no spawn or payment on a point the enemy took')
 assert(events.smart_terrain_on_capture_aborted==1 and not events.smart_terrain_on_capture_finished)
end)
case('a hostile squad inside a neutral territory stops capture with another destination',function()
 p.kind='territory';p.props.base=0
 local update,result=start_at_point(true)
 local bandits=squad('bandit',30,3)
 update();assert(not p.manual_capture,'a neutral map marker does not make an occupied point empty')
 bandits.position=pos(60);update();assert(p.manual_capture)
 bandits.position=pos(30);now=now+C.capture_time+1;update()
 local money,captures=result()
 assert(not p.manual_capture and #created==0 and money==10000 and captures==0)
end)
case('an arriving Clear Sky squad prevents a redundant capture squad',function()
 p.kind='territory';p.props.base=0
 local update,result=start_at_point(true)
 update();assert(p.manual_capture)
 local friendly=squad('csky',15,3,{target=p.id,action=1});boards[p.id].squads[friendly.id]=friendly
 now=now+C.capture_time+1;update()
 local money,captures=result()
 assert(p.owning_faction=='csky' and not p.manual_capture and #created==0 and money==10000 and captures==0)
end)
case('dead and off-level squads do not block capture of a genuinely free point',function()
 p.kind='territory';p.props.base=0
 local update,result=start_at_point(true)
 local dead=squad('bandit',12,1);objects[dead.ids[1]].alive=function() return false end
 local elsewhere=squad('bandit',0,3,{level=2});sim_offline_control.squads_by_level[1][elsewhere.id]=true
 update();assert(p.manual_capture)
 now=now+C.capture_time+1;update();update()
 local money,captures=result()
 assert(p.owning_faction=='csky' and #created==1 and money==7000 and captures==1)
end)
case('an expired slow capture cannot spawn its first base squad after enemy occupation',function()
 local update,result=start_at_point(false)
 update();assert(p.manual_capture)
 local bandits=squad('bandit',5,3,{target=p.id,action=1});boards[p.id].squads[bandits.id]=bandits
 now=now+C.capture_time+1;update()
 local money,captures=result()
 assert(p.owning_faction=='bandit' and not p.manual_capture and not S.already_captured_smarts[p.id])
 assert(#created==0 and money==10000 and captures==0)
end)
case('capture that cannot spawn spends no money and records no success',function()
 p.kind='territory';p.props.base=0
 local update,result,events=start_at_point(true)
 update();assert(p.manual_capture)
 local create=sim_squad.create_squad
 sim_squad.create_squad=function() return nil end
 now=now+C.capture_time+1;update()
 sim_squad.create_squad=create
 local money,captures=result()
 assert(not p.manual_capture and #created==0 and money==10000 and captures==0)
 assert(events.smart_terrain_on_capture_aborted==1 and not events.smart_terrain_on_capture_finished)
 update();assert(p.manual_capture and #created==0)
 now=now+C.capture_time+1;update();assert(#created==1)
end)
case('a freshly captured cave keeps both player squads when reinforcement arrives',function()
 p.kind='lair';p.props.base=0;p.props.lair=1
 local update,result=start_at_point(true)
 update();assert(p.manual_capture)
 now=now+C.capture_time+1;update()
 assert(#created==1)
 local garrison=created[1]
 local relief=squad('csky',10,5,{target=p.id,action=1});boards[p.id].squads[relief.id]=relief
 update()
 assert(objects[garrison.id] and objects[relief.id],"cave capacity must never delete the player's live squads")
 assert(p.owning_faction=='csky' and select(2,result())==1)
 assert(S.map_spawn_capacity(p,'csky')==0,"the lair still refuses additional regular spawns")
end)
case('a hostile garrison cleanup does not remove a packed player squad',function()
 p.kind='lair';p.owning_faction='army'
 local a=squad('army',5,3,{target=p.id,action=1})
 local b=squad('army',7,3,{target=p.id,action=1})
 boards[p.id].squads={[a.id]=a,[b.id]=b}
 metas[p.id]={{faction='csky',npc_count=5,combat=true}}
 S.check_owner(p)
 assert(#metas[p.id]==1,"the opponent's overpopulation must not delete a packed player squad")
 assert((objects[a.id]~=nil)~=(objects[b.id]~=nil),"the owning non-player faction still keeps its own limit")
end)
assert(cases>0,'unknown SIM_OCCUPATION_CASE')
print('ALL BASE OCCUPATION CHECKS PASSED ('..cases..' cases)')

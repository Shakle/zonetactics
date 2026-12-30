-- Radio messages are exercised by test_squad_reports; these fixtures isolate tactical/map decisions.
gw_squad_reports={gather=function() end,attack=function() end,order=function() end,
 captured=function() return false end,status=function() return nil end}
-- Other map scenarios control population explicitly; live-object validation is covered in test_live_roster.lua.
gw_squad_roster={count=function(s) return s:npc_count() end,
 departing=function(s,p) local t=s.assigned_target_id;return type(t)=='number' and t>=0 and t<65535 and t~=p.id end}
-- Captured points refill their garrison and reinforcements leave from the nearest own base.
local scripts=assert(arg[1], "scripts directory")
GetString=function(s) return s end
strformat=string.format
ui_mm_faction_editor={GetName=function(s)return s end}

gw_location_pack_data={uniqueSmarts={}};smart_terrain={se_smart_terrain={}}
MAX_COUNT_ID_SIZE=65535
local logs={}
printf=function(fmt,...) local a={...};logs[#logs+1]=(fmt:gsub('%%s',function() return tostring(table.remove(a,1)) end)) end
local vec={};vec.__index=vec
function vec:set(x,y,z) self.x,self.y,self.z=x,y,z;return self end
function vec:distance_to_sqr(o) local dx,dy,dz=self.x-o.x,self.y-o.y,self.z-o.z;return dx*dx+dy*dy+dz*dz end
vector=function() return setmetatable({x=0,y=0,z=0},vec) end
local function pos(x) return vector():set(x,0,0) end
local objects,board,created={},{},{}
local arena=false; local priorities=false; local levels={}
SIMBOARD={smarts=board}
sim_levels={level_information={[1]={smarts={}}}}
sim_tables={level_offsets={}}
game_graph=function()
 return {valid_vertex_id=function(_,id) return type(id)=="number" and id>0 end,vertex=function(_,id) return {level_id=function() return levels[id] or 1 end} end}
end
game_relations={is_factions_enemies=function(a,b) return a~=b end, get_factions_community=function()return 5000 end}
local now=0
function time_global() return now*1000 end
game={get_game_time=function() local t=now;return {diffSec=function(_,o) return t-o.t end,t=t} end,time=function() return 0 end}
level={get_time_hours=function() return 12 end,get_game_difficulty=function() return 1 end}
alife=function() return {actor=function() return {m_game_vertex_id=999,community=function()return 'csky' end} end,level_id=function() return 1 end,has_enough_ids=function() return true end} end
alife_object=function(id) return objects[id] end
axr_main={config={r_value=function(_,_,key,_,default) if key=="enable_arena_mode" then return arena elseif key=="enable_priorities" then return priorities end return default end}}
IsSmart=function(o) return type(o)=='table' and o.is_smart==true end
IsSquad=function(s) return type(s)=='table' and s.valid==true end
IsUniqSquad=function(s) return s.unique==true end
utils={get_smart_type_name=function(s) return s.kind end,resolve_board_squad=function(t,id) return t[id] end,
 debug=function() end,debug_stack=function() end,
 get_random_item_table=function(t) assert(next(t), "native random selection cannot use an empty table"); for k in pairs(t) do return k end end}
sim_brain={actor_faction='csky',sort_priority_table=function(t) table.sort(t,function(a,b) return a[1]<b[1] end);return t end}
local fi={}
sim_factions={faction_information={csky=fi,stalker=fi}}
local serial=100
local function squad(smart,n,faction,opts)
 serial=serial+1;opts=opts or {}
 local s={id=serial,valid=true,n=n,faction=faction or 'csky',current_action=1,registered_in_simultaion=true,unique=opts.unique,position=smart.position,m_game_vertex_id=1}
 function s:get_squad_community() return self.faction end
 function s:npc_count() return self.n end
 function s:get_script_target() return nil end
 board[smart.id].squads[s.id]=s;objects[s.id]=s;return s
end
sim_squad={get_spawn_section_name=function(f) return f..'_sim_squad_advanced' end,
 create_squad=function(smart,faction,target)
  local s=squad(smart,faction=='csky' and 5 or 3,faction)
  created[#created+1]={from=smart.id,target=target and target.id};return s
 end}
local f=assert(io.open(scripts..'/sim_smart.script'));local source=f:read('*a');f:close()
assert(loadstring(source))()
local function point(id,kind,x,owner)
 local p={id=id,is_smart=true,kind=kind,owning_faction=owner or 'csky',position=pos(x),m_game_vertex_id=id,max_population=kind=='base' and 15 or 10,
  props={base=kind=='base' and 1 or 0,camp=kind=='camp' and 1 or 0,lair=0,resource=0,territory=kind=='territory' and 1 or 0},
  target_smarts={}}
 function p:name() return 'smart_'..self.id end
 objects[id]=p;board[id]={squads={}}
 local list=sim_levels.level_information[1].smarts;list[#list+1]=id
 return p
end
local cases=0
local function reset()
 objects,created,logs={},{},{};arena=false;priorities=false;levels={};priorityResetAll();for k in pairs(board) do board[k]=nil end
 sim_levels.level_information[1].smarts={};now=now+20
 for k in pairs(defense_timers) do defense_timers[k]=nil end
 for k in pairs(defense_next_update) do defense_next_update[k]=nil end
 for k in pairs(attack_timers) do attack_timers[k]=nil end
 fi.respawn_defend,fi.respawn_attack,fi.faction_passive_npc_limit,fi.passive_npc=150,60,22,40
end
local only=os.getenv('SIM_CASE')
local function case(name,fn)
 if only and not name:find(only,1,true) then return end
 reset();fn();cases=cases+1;print('PASS '..name)
end
local function defend(p) now=now+1000000;spawn_defense_squad(p) end
case('captured camp fills its four squad slots',function()
 local camp=point(1,'camp',0);squad(camp,5)
 defend(camp);assert(#created==1);defend(camp);assert(#created==2);defend(camp);assert(#created==3)
 defend(camp);assert(#created==3,'four squads fill the local cap')
end)
case('three-man factions fill squad slots without a fighter cutoff',function()
 local camp=point(1,'camp',0,'stalker');squad(camp,3,'stalker')
 defend(camp);defend(camp);assert(#created==2,'six fighters do not stop further local defense')
end)
case('services do not count as a combat squad but still use the native ceiling',function()
 local camp=point(1,'camp',0);squad(camp,5);squad(camp,1,'csky',{unique=true})
 defend(camp);assert(#created==1)
 reset();camp=point(1,'camp',0);camp.max_population=2;squad(camp,5);squad(camp,1,'csky',{unique=true})
 defend(camp);assert(#created==0,'native max_population stays a ceiling')
end)
case('a secure base above faction cap fills every free slot',function()
 local base=point(1,'base',0);squad(base,5)
 defend(base);defend(base);assert(#created==2,'above-cap base may produce beyond two squads')
end)
case('the faction cap does not prevent defense production',function()
 local base=point(1,'base',0);squad(base,2);squad(base,2)
 defend(base);assert(#created==1 and defense_timers[1],'global cap must not block production')
end)
case('waiting for faction statistics does not consume the defense timer',function()
 local base=point(1,'base',0)
 fi.respawn_defend,fi.faction_passive_npc_limit,fi.passive_npc=0,0,0
 spawn_defense_squad(base)
 assert(not defense_timers[1] and not defense_next_update[1] and #created==0,'uninitialized 0/0 is not a production attempt')
 fi.respawn_defend,fi.faction_passive_npc_limit,fi.passive_npc=150,22,10
 spawn_defense_squad(base)
 assert(#created==1 and defense_timers[1].t==now and defense_next_update[1]==150)
end)
case('a failed creation is retried shortly without consuming a full defense period',function()
 local base=point(1,'base',0);fi.passive_npc=10
 local old=sim_squad.create_squad
 local attempts=0
 sim_squad.create_squad=function() attempts=attempts+1 end
 local last={t=now-1000000};defense_timers[1]=last;defense_next_update[1]=fi.respawn_defend
 spawn_defense_squad(base);spawn_defense_squad(base)
 assert(attempts==1 and defense_timers[1]==last,'failed creation keeps the due clock and waits before retrying')
 sim_squad.create_squad=old
 now=now+11;spawn_defense_squad(base)
 assert(#created==1 and defense_timers[1].t==now,'a due base can produce as soon as the blocker clears')
end)
case('assigned reinforcements reserve local defense slots',function()
 local base=point(1,'base',0);squad(base,5)
 for _=1,4 do local coming=squad(base,5);coming.current_action=0;coming.assigned_target_id=1 end
 defend(base);assert(#created==0 and not defense_timers[1],'a full set of incoming squads reserves the slots')
end)
case('attacked single base defers defense without consuming timer; safe alt base redirects',function()
 local base=point(1,'base',0);squad(base,5)
 local hostile=squad(base,3,'army');hostile.position,hostile.m_game_vertex_id,hostile.assigned_target_id=pos(12),1,base.id
 defend(base);assert(#created==0,'1.0.4: actively attacked single base defers direct defense spawn')
 local safe=point(2,'base',1000)
 defend(base);assert(#created==1 and created[1].from==safe.id and created[1].target==base.id,'1.0.4: attacked base redirects defense spawn to safe own base on same level')
end)
case('refusals of the player faction are logged with a reason',function()
 local camp=point(1,'camp',0);for _=1,4 do squad(camp,5) end
 defend(camp);assert(#created==0 and logs[#logs]:find('smart_1',1,true) and logs[#logs]:find('squad limit',1,true),logs[#logs])
end)
case('reinforcement to an own point leaves from the nearest own base',function()
 local main=point(1,'base',0);local front=point(2,'base',1000);local post=point(3,'territory',1100)
 main.target_smarts[3]=true;spawn_attack_squad(main)
 assert(#created==1 and created[1].from==2 and created[1].target==3,'must spawn at the front base')
 assert(logs[#logs]:find('smart_2',1,true),logs[#logs])
end)
case('attack on an enemy point and reinforcement near the timer base stay put',function()
 local main=point(1,'base',0);point(2,'base',1000);point(4,'territory',1200,'renegate')
 main.target_smarts[4]=true;spawn_attack_squad(main)
 assert(created[1].from==1 and created[1].target==4)
 reset();main=point(1,'base',0);point(2,'base',1000);point(3,'territory',100)
 main.target_smarts[3]=true;spawn_attack_squad(main);assert(created[1].from==1)
end)
case('foreign and captured-in-progress bases are not used as origin',function()
 local main=point(1,'base',0);point(2,'base',1000,'renegate');point(5,'base',1050,'none');point(3,'territory',1100)
 main.target_smarts[3]=true;spawn_attack_squad(main);assert(created[1].from==1)
end)
case('origin search tolerates bases without a cached global position',function()
 local main=point(1,'base',0);local front=point(2,'base',1000);local post=point(3,'territory',1100)
 assert(front.global_position==nil and post.global_position==nil)
 main.target_smarts[3]=true;spawn_attack_squad(main);assert(created[1].from==2)
end)
case('non-arena reinforcements respect the same native service ceiling as defense',function()
 local main=point(1,'base',0);local camp=point(3,'camp',100);camp.max_population=4
 for _=1,3 do squad(camp,5) end
 squad(camp,1,'csky',{unique=true})
 assert(own_point_full(camp,'csky'),'service uses the last native slot in normal mode too')
 main.target_smarts[camp.id]=true;spawn_attack_squad(main)
 assert(#created==0,'attack production cannot bypass the native ceiling')
end)
case('attack timer does not reinforce a full own point',function()
 local main=point(1,'base',0);local camp=point(3,'camp',100)
 for _=1,4 do squad(camp,5) end
 main.target_smarts[3]=true;spawn_attack_squad(main)
 assert(#created==0,'a full camp gets no fifth squad from the attack timer')
 assert(logs[#logs]:find('smart_3 is full',1,true) and logs[#logs]:find('sends nobody',1,true),logs[#logs])
end)
case('squads already on the way count as the garrison of the point',function()
 local main=point(1,'base',0);local camp=point(3,'camp',100)
 for _=1,3 do squad(camp,5) end
 local coming=squad(camp,5);coming.current_action=0;coming.assigned_target_id=3
 assert(get_squad_count_without_unique(camp,'csky')==3,'the dispatch menu counts the standing squads')
 assert(squads_on_the_way(camp,'csky')==1,'the coming squad is shown separately')
 main.target_smarts[3]=true;spawn_attack_squad(main)
 assert(#created==0,'three standing and one coming fill a camp')
end)
case('attack timers firing in a row do not overfill one own point',function()
 local a=point(1,'base',0);local b=point(2,'base',50);local c=point(5,'base',90);local post=point(3,'territory',100)
 for _,base in ipairs({a,b,c}) do base.target_smarts[3]=true end
 spawn_attack_squad(a);spawn_attack_squad(b);spawn_attack_squad(c)
 assert(#created==2,'a territory holds two squads: the third base sends nobody, got '..#created)
 assert(pending_arrivals(post)==2,'both are remembered until they show up in the list of the point')
 -- the squads register at the point: they are counted there, not twice
 for id,s in pairs(objects) do if s.id>100 and s.faction=='csky' and not board[3].squads[id] then
   for _,bd in pairs(board) do bd.squads[id]=nil end
   board[3].squads[id]=s;s.current_action=0;s.assigned_target_id=3 end end
 assert(pending_arrivals(post)==0 and squads_on_the_way(post,'csky')==2)
 spawn_attack_squad(a);assert(#created==2,'still full')
end)
case('a full point hands the attack spawn to another own point',function()
 local main=point(1,'base',0);local camp=point(3,'camp',100);point(4,'territory',150)
 for _=1,4 do squad(camp,5) end
 main.target_smarts[3]=true;main.target_smarts[4]=true
 spawn_attack_squad(main)
 assert(#created==1 and created[1].target==4,'the squad goes where it is needed')
 assert(logs[#logs]:find('attack timer sends a squad to smart_4',1,true),logs[#logs])
end)
case('under the defense tactic a base never picks itself as the target',function()
 local f=assert(io.open(scripts..'/gm_find_tardets_for_smarts.script'));local src=f:read('*a');f:close()
 local saved={alife=alife,db=db,game_relations=game_relations,sim_smart=sim_smart,links=sim_tables.level_links}
 alife=function() return {level_name=function() return 'k00_marsh' end,level_id=function() return 1 end,
  has_enough_ids=function() return true end} end
 db={actor_binder={faction_tactics={csky='defense'}}}
 game_relations={get_factions_community=function(a,b) return a==b and 5000 or -5000 end}
 sim_smart=_G;sim_tables.level_links={[1]={}}
 local env=setmetatable({},{__index=_G});local chunk=assert(loadstring(src));setfenv(chunk,env);chunk()
 local fortress=point(2,'base',0);point(3,'camp',120);point(4,'territory',300,'renegate')
 get_smart_global_position(fortress)
 local seen={}
 for _=1,20 do for _,t in ipairs(env.find_targets(fortress)) do seen[t[2]]=true end end
 alife,db,game_relations,sim_smart,sim_tables.level_links=saved.alife,saved.db,saved.game_relations,saved.sim_smart,saved.links
 assert(not seen[2],'the fortress no longer reinforces itself through its attack timer')
 assert(seen[3],'it sends reinforcements to its own camp')
 assert(not seen[4],'the defense tactic does not attack')
end)
case('arena keeps the targets of every level inside that level, whatever level the actor is on',function()
 local f=assert(io.open(scripts..'/gm_find_tardets_for_smarts.script'));local src=f:read('*a');f:close()
 local saved={alife=alife,db=db,game_relations=game_relations,sim_smart=sim_smart,links=sim_tables.level_links,info=sim_levels.level_information}
 alife=function() return {level_name=function() return 'k00_marsh' end,level_id=function() return 1 end,
  has_enough_ids=function() return true end} end
 db={actor_binder={faction_tactics={csky='proffi'}}}
 game_relations={get_factions_community=function(a,b) return a==b and 5000 or -5000 end}
 sim_smart=_G;sim_tables.level_links={[1]={[2]=true},[2]={[1]=true}}
 local env=setmetatable({},{__index=_G});local chunk=assert(loadstring(src));setfenv(chunk,env);chunk()
 local home=point(2,'base',0);point(3,'camp',120,'renegate');local remote=point(4,'base',300);point(5,'camp',400,'renegate')
 levels[4],levels[5]=2,2;sim_levels.level_information={[1]={smarts={2,3}},[2]={smarts={4,5}}}
 get_smart_global_position(home);get_smart_global_position(remote)
 local function seen(base) local s={};for _,t in ipairs(env.find_targets(base)) do s[t[2]]=true end;return s end
 arena=true;local a,b=seen(home),seen(remote);arena=false;local c=seen(remote)
 alife,db,game_relations,sim_smart,sim_tables.level_links=saved.alife,saved.db,saved.game_relations,saved.sim_smart,saved.links
 sim_levels.level_information=saved.info
 assert(a[3] and not a[5] and not a[4],'the base next to the actor stays on its level')
 assert(b[5] and not b[3] and not b[2],'a base on another level has targets there and only there')
 assert(c[5] and c[3],'without arena mode the neighbour level is a target too')
end)
case('arena priority chooses local order without consuming remote order',function()
 arena=true
 local main=point(1,'base',0);point(2,'camp',10,'stalker');point(3,'camp',20,'stalker');levels[2]=2
 priorityUp(2);priorityUp(2);priorityUp(3)
 spawn_attack_squad(main)
 assert(#created==1 and created[1].target==3,'local priority should be selected')
 assert(prioritySmartsTable[2]==2 and prioritySmartsTable[3]==0,'remote priority must remain intact')
end)
case('arena ignores stale remote targets and chooses local fallback',function()
 arena=true
 local main=point(1,'base',0);point(2,'camp',10,'stalker');point(3,'camp',20,'stalker');levels[2]=2
 main.target_smarts[2]=true;main.target_smarts[3]=true
 spawn_attack_squad(main)
 assert(#created==1 and created[1].target==3,'stale remote target cannot be chosen')
end)
case('arena rejects a remote replacement for a full local point',function()
 arena=true
 local main=point(1,'base',0);local full=point(2,'camp',10);point(3,'camp',20,'stalker');levels[3]=2
 for _=1,4 do squad(full,5) end
 main.target_smarts[2]=true;main.target_smarts[3]=true
 spawn_attack_squad(main)
 assert(#created==0,'remote fallback must not spawn')
end)
case('arena with only a stale remote target does not call random on an empty list',function()
 arena=true
 local main=point(1,'base',0);point(2,'camp',10,'stalker');levels[2]=2
 main.target_smarts[2]=true;spawn_attack_squad(main)
 assert(#created==0,'no eligible target should create no squad')
end)
case('arena persistent remote priority stays queued without a local target',function()
 arena=true;priorities=true
 local main=point(1,'base',0);point(2,'camp',10,'stalker');levels[2]=2
 priorityUp(2);spawn_attack_squad(main)
 assert(#created==0 and prioritySmartsTable[2]==1,'remote persistent order stays queued')
end)
case('arena keeps nearest same-level base for own-point reinforcement',function()
 arena=true
 local main=point(1,'base',0);local near=point(2,'base',90);local target=point(3,'camp',100)
 main.target_smarts[3]=true;spawn_attack_squad(main)
 assert(#created==1 and created[1].from==near.id and created[1].target==target.id,'local reinforcement should use nearby base')
end)
case('arena validates the final reinforcement origin',function()
 arena=true
 local main=point(1,'base',0);local target=point(2,'camp',10);local remote=point(3,'base',20);levels[3]=2
 main.target_smarts[2]=true
 local saved=get_reinforcement_origin;get_reinforcement_origin=function() return remote end
 spawn_attack_squad(main);get_reinforcement_origin=saved
 assert(#created==0,'cross-level final origin must be rejected')
end)
case('nonarena priorities still permit cross-level orders',function()
 local main=point(1,'base',0);point(2,'camp',10,'stalker');levels[2]=2
 priorityUp(2);spawn_attack_squad(main)
 assert(#created==1 and created[1].target==2 and prioritySmartsTable[2]==0)
end)
case('tooltip clears stale full reason immediately after a slot opens',function()
 local p=point(1,'camp',0);local list={};for i=1,4 do list[i]=squad(p,5) end
 spawn_defense_squad(p);local full=get_simulation_info(p);assert(full:find('st_gw_defense_limit',1,true))
 board[p.id].squads[list[4].id]=nil;local open=get_simulation_info(p)
 assert(not open:find('st_gw_defense_limit',1,true) and open:find('st_sim_smart_def_squad_timer',1,true),'limit hint must reflect the live slot without waiting for next spawn check')
end)
case('tooltip never reports faction cap when local slots are available',function()
 local p=point(1,'base',0);squad(p,2);squad(p,2);spawn_defense_squad(p);local hint=get_simulation_info(p)
 assert(not hint:find('st_gw_defense_cap',1,true) and hint:find('st_sim_smart_def_squad_timer',1,true))
end)
case('arena tooltip counts local garrison and reservations only',function()
 arena=true;local p=point(1,'camp',0);point(2,'base',10);levels[2]=2;squad(p,5)
 for _=1,3 do local x=squad(p,5);x.current_action=0;x.assigned_target_id=p.id;x.m_game_vertex_id=2 end
 local hint=get_simulation_info(p)
 assert(hint:find('ui_st_debug_flagger_combat: 1/4',1,true) and hint:find('ui_st_debug_flagger_free: 3',1,true),hint)
end)
-- Packed garrisons for the points of the other levels
local function with_packs(fn)
 local packs={};local oldpack,oldoffline=sim_garrison_pack,sim_offline_control
 sim_garrison_pack={get_meta_entries=function(id) packs[id]=packs[id] or {};return packs[id] end,
  insert_meta_entry=function(smart,entry) local list=sim_garrison_pack.get_meta_entries(smart.id);list[#list+1]=entry;return true end}
 sim_offline_control={estimate_npc_count=function() return 5 end,estimate_squad_power=function() return 25 end}
 local ok,why=pcall(fn,packs);sim_garrison_pack,sim_offline_control=oldpack,oldoffline;assert(ok,why)
end
case('arena factories fight the war of a level without the actor, inside that level',function()
 arena=true;local remote=point(2,'base',0);levels[2]=2;local near=point(3,'camp',10,'stalker');levels[3]=2
 local far=point(4,'camp',20,'stalker');levels[4]=3;local home=point(5,'camp',30,'stalker')
 for _,p in ipairs({near,far,home}) do remote.target_smarts[p.id]=true end
 with_packs(function(packs)
  for i=1,5 do
   now=now+1000000;spawn_defense_squad(remote);spawn_attack_squad(remote)
   assert(#created==i and created[i].from==remote.id and created[i].target==near.id,'only the target of its own level')
  end
  assert(#packs[2]==5 and defense_timers[2] and attack_timers[2],'the garrison grows as packed records, not as live squads')
 end)
end)
case('arena garrison of another level stops at the limit of the point',function()
 arena=true;local camp=point(2,'camp',0);levels[2]=2;local base=point(3,'base',50);levels[3]=2
 with_packs(function(packs)
  for _=1,40 do defend(camp);defend(base) end
  assert(#packs[2]==4 and #packs[3]==5 and #created==0,'camp '..#packs[2]..', base '..#packs[3])
 end)
end)
case('arena keeps the local garrison full when the faction is far above its cap on all levels',function()
 arena=true;fi.passive_npc,fi.faction_passive_npc_limit=1530,264
 local post=point(1,'camp',0);local other=point(2,'base',10);levels[2]=2
 with_packs(function(packs)
  for _=1,8 do defend(other);defend(post) end
  assert(#created==4 and #packs[2]==5,'the point of the actor gets its four squads, got '..#created)
 end)
end)
case('arena attack reinforcement of another level counts the squads of that level',function()
 arena=true;local base=point(2,'base',0);levels[2]=2;local post=point(3,'territory',10);levels[3]=2;base.target_smarts[post.id]=true
 for _=1,2 do local s=squad(post,5);s.m_game_vertex_id=2 end
 spawn_attack_squad(base);assert(#created==0,'two squads of that level fill the territory')
 reset();arena=true;base=point(2,'base',0);levels[2]=2;post=point(3,'territory',10);levels[3]=2;base.target_smarts[post.id]=true
 for _=1,2 do local s=squad(post,5);s.m_game_vertex_id=1 end
 spawn_attack_squad(base);assert(#created==1 and created[1].target==post.id,'squads that are on the level of the actor do not')
end)
case('arena hunters of the actor leave only from the level of the actor',function()
 local hunted=0;gm_actor_hunter={addToHunters=function() hunted=hunted+1 end}
 for _,hunt in ipairs({hunt_by_actor_infinity,hunt_by_actor_time}) do
  hunted=0;reset();arena=true;hunt.csky=hunt==hunt_by_actor_time and 1000 or true
  local remote=point(2,'base',0);levels[2]=2
  spawn_attack_squad(remote);assert(#created==0 and hunted==0,'nobody leaves another level to hunt the actor')
  local near=point(3,'camp',10,'stalker');levels[3]=2;remote.target_smarts[near.id]=true;now=now+20
  spawn_attack_squad(remote);assert(#created==1 and created[1].target==near.id and hunted==0,'it fights its own war instead')
  local home=point(1,'base',0);spawn_attack_squad(home);assert(#created==2 and hunted==1,'the level of the actor hunts')
  arena=false;now=now+1000000;spawn_attack_squad(remote);assert(hunted==2,'without arena mode everybody hunts')
  hunt.csky=nil
 end
 gm_actor_hunter=nil
end)
case('arena priority of the player sends a base of another level that has no targets of its own',function()
 arena=true;priorities=true;local base=point(2,'base',0);levels[2]=2;local enemy=point(3,'camp',10,'stalker');levels[3]=2
 local home=point(1,'base',0);priorityUp(enemy.id)
 spawn_attack_squad(home);assert(#created==0,'the base of the actor does not cross to that level')
 spawn_attack_squad(base);assert(#created==1 and created[1].from==base.id and created[1].target==enemy.id,'the base of that level attacks')
end)
-- Under the defense tactic the attack timer helps other own points; in arena mode the enemies of the level never leave it
local function on_defense(fn) local saved=db;db={actor_binder={faction_tactics={csky='defense'}}};local ok,why=pcall(fn);db=saved;assert(ok,why) end
case('arena base on the defense tactic with nobody to help refills itself up to its limit',function()
 arena=true;local base=point(2,'base',0);levels[2]=2;local far=point(4,'camp',20);levels[4]=3;base.target_smarts[far.id]=true
 on_defense(function() with_packs(function(packs)
  sim_garrison_pack.get_meta_npc_count=function() return 0 end
  for i=1,5 do now=now+10000;spawn_attack_squad(base);assert(#packs[2]==i and attack_timers[2].t==now,'squad '..i) end
  for _=1,10 do now=now+10000;spawn_attack_squad(base) end
  assert(#packs[2]==5 and #created==0,'the limit of the base holds, no live squads: '..#packs[2])
  assert(get_simulation_info(base):find('st_gw_attack_full',1,true),get_simulation_info(base))
  packs[2][5]=nil;now=now+11;spawn_attack_squad(base);assert(#packs[2]==5,'a loss is replaced at once: the timer was due')
  packs[2][5]=nil;now=now+11;spawn_attack_squad(base);assert(#packs[2]==4,'the next one waits for the timer')
 end) end)
end)
case('arena base on the defense tactic helps its other points before itself',function()
 arena=true;local base=point(2,'base',0);local camp=point(3,'camp',10);levels[2],levels[3]=2,2;base.target_smarts[camp.id]=true
 on_defense(function() with_packs(function(packs)
  spawn_attack_squad(base);assert(#created==1 and created[1].target==camp.id and not packs[2],'the camp has room')
  for _=1,4 do squad(camp,5).m_game_vertex_id=3 end
  now=now+10000;spawn_attack_squad(base);assert(#created==1 and #packs[2]==1,'the camp is full: the base takes the squad')
 end) end)
end)
case('a base refills itself only in arena mode, on the defense tactic and away from the actor',function()
 local function idle(why,tactic,on,level)
  reset();arena=on;local base=point(2,'base',0);levels[2]=level;db={actor_binder={faction_tactics={csky=tactic}}}
  with_packs(function(packs) spawn_attack_squad(base);assert(not packs[2] and #created==0 and not attack_timers[2],why) end)
 end
 local saved=db;local ok,why=pcall(function()
  idle('the defense timer is enough on the level of the actor','defense',true,1)
  idle('without arena mode the attackers spread over the neighbour levels','defense',false,2)
  idle('another tactic attacks','proffi',true,2)
 end);db=saved;assert(ok,why)
end)
case('arena factories wait for a valid point vertex',function()
 arena=true;local p=point(1,'base',0);local target=point(2,'camp',10);p.target_smarts[target.id]=true
 p.m_game_vertex_id=-1;spawn_defense_squad(p);spawn_attack_squad(p)
 assert(#created==0 and not defense_timers[1] and not attack_timers[1])
 p.m_game_vertex_id=1;now=now+20;spawn_defense_squad(p);spawn_attack_squad(p)
 assert(#created==2 and defense_timers[1] and attack_timers[1],'the timers were not consumed')
end)
case('arena tooltip shows the production of a point on another level',function()
 arena=true;local base=point(2,'base',0);levels[2]=2;local post=point(3,'camp',10,'stalker');levels[3]=2;base.target_smarts[post.id]=true
 with_packs(function() sim_garrison_pack.get_meta_npc_count=function() return 0 end
  spawn_defense_squad(base);spawn_attack_squad(base);local hint=get_simulation_info(base)
  assert(hint:find('st_sim_smart_attack_squad_timer',1,true) and hint:find('st_sim_smart_def_squad_timer',1,true),hint)
 end)
end)
case('arena factories both produce on the actor map',function()
 arena=true;local base=point(1,'base',0);local target=point(2,'territory',10,'stalker');base.target_smarts[target.id]=true
 spawn_defense_squad(base);spawn_attack_squad(base);assert(#created==2 and defense_timers[1] and attack_timers[1])
end)
case('arena defense ignores remote board and pending squads',function()
 arena=true;local localpoint=point(1,'camp',0);local remote=point(2,'base',10);levels[2]=2;squad(localpoint,5)
 for _=1,3 do local incoming=squad(localpoint,5);incoming.current_action=0;incoming.assigned_target_id=localpoint.id;incoming.m_game_vertex_id=2 end
 for _=1,3 do local incoming=squad(remote,5);incoming.m_game_vertex_id=2;note_sent(localpoint,incoming) end
 assert(map_spawn_capacity(localpoint,'csky',1)==3 and pending_arrivals(localpoint,1)==0,'only local squads reserve arena slots')
 spawn_defense_squad(localpoint);assert(#created==1,'remote reservations cannot fill local arena defense capacity')
end)
case('arena attack reinforcement ignores remote reservations',function()
 arena=true;local target=point(1,'camp',10);local remote=point(2,'base',1000);levels[2]=2;local origin=point(3,'base',0);origin.target_smarts[target.id]=true;squad(target,5)
 for _=1,3 do local x=squad(target,5);x.current_action=0;x.assigned_target_id=target.id;x.m_game_vertex_id=2 end
 for _=1,3 do local x=squad(remote,5);x.m_game_vertex_id=2;note_sent(target,x) end
 spawn_attack_squad(origin);assert(#created==1 and created[1].target==target.id,'remote reservations must not fill the local target')
end)
case('arena reserves uncertain locations conservatively',function()
 arena=true;local p=point(1,'camp',0);local remote=point(2,'base',10);squad(p,5)
 for _=1,3 do local x=squad(remote,5);x.m_game_vertex_id=nil;note_sent(p,x) end
 spawn_defense_squad(p);assert(#created==0,'unknown incoming location must not exceed the local cap')
end)
case('world mode can still produce on a remote map',function()
 local remote=point(2,'base',0);local target=point(3,'territory',10,'stalker');levels[2]=2;levels[3]=2;remote.target_smarts[target.id]=true
 local oldpack,oldoffline=sim_garrison_pack,sim_offline_control;local packed=0
 sim_garrison_pack={insert_meta_entry=function() packed=packed+1;return true end};sim_offline_control={estimate_npc_count=function()return 3 end,estimate_squad_power=function()return 1 end}
 spawn_defense_squad(remote);spawn_attack_squad(remote);sim_garrison_pack,sim_offline_control=oldpack,oldoffline
 assert(packed==1 and #created==1 and defense_timers[2] and attack_timers[2])
end)
case('global faction cap must not block a free defense slot',function()
 for _,faction in ipairs({'csky','stalker','bandit','army','killer','monolith','dolg','freedom','ecolog','renegate','greh','isg','zombied'}) do
  reset();sim_factions.faction_information[faction]=fi;local base=point(1,'base',0,faction);squad(base,2,faction);squad(base,2,faction);defend(base)
  assert(#created==1,'free slot above passive cap must spawn for '..faction)
 end
end)
case('local squad capacity counts incoming reservations and service slots',function()
 local p=point(1,'camp',0);squad(p,5);local incoming=squad(p,3);incoming.current_action=0;incoming.assigned_target_id=p.id
 squad(p,1,'csky',{unique=true});p.max_population=3;defend(p);assert(#created==0,'service and incoming consume native slots')
end)
case('five fighters cannot stop a nonfull camp',function()
 local p=point(1,'camp',0);squad(p,5);squad(p,5);defend(p);assert(#created==1,'ten soldiers in two squads leave two of four local slots')
end)
case('human background garrison is not trimmed to five fighters',function()
 local p=point(1,'base',0,'stalker');local x=squad(p,8,'stalker');local removed=0
 function x:section_name() return 'stalker_sim_squad_veteran' end
 function x:squad_members() local done=false;return function() if not done then done=true;return {id=999} end end end
 function x:remove_npc() removed=removed+1 end
 smart_control(p);assert(removed==0,'regular non-csky garrison must not lose fighters')
end)
case('ownership transition clears stale attack and defense timers while same owner keeps them',function()
 local base=point(1,'base',0,'angel')
 attack_timers[1]={t=now-99999};attack_next_update[1]=60
 defense_timers[1]={t=now-99999};defense_next_update[1]=150
 set_owner(base,'angel')
 assert(attack_timers[1] and defense_timers[1],'same-owner set_owner must keep active timers')
 reset_owner(base)
 assert(not attack_timers[1] and not attack_next_update[1],'reset_owner from non-none must clear stale attack timers')
 assert(not defense_timers[1] and not defense_next_update[1],'reset_owner from non-none must clear stale defense timers')
 set_owner(base,'csky')
 attack_timers[1]={t=now};attack_next_update[1]=60
 set_owner(base,'stalker')
 assert(not attack_timers[1] and not attack_next_update[1],'direct owner switch must clear previous faction timers')
end)
case('lone base under arena defense reports no targets instead of timer zero until a local target exists',function()
 arena=true
 local saved_db=db
 db={actor_binder={faction_tactics={csky='defense'}}}
 local base=point(1,'base',0,'csky')
 local remote=point(2,'camp',100,'csky');levels[2]=2
 spawn_attack_squad(base)
 assert(#created==0 and not attack_timers[1],'no local targets must not spawn or consume attack_timers')
 assert(logs[#logs] and logs[#logs]:find('no targets',1,true),tostring(logs[#logs]))
 local hint=get_simulation_info(base)
 assert(hint:find('st_gw_attack_no_targets',1,true) and not hint:find('st_sim_smart_attack_squad_timer',1,true),hint)
 -- Even if a zeroed timer somehow exists, tooltip still shows no targets rather than 0
 attack_timers[1]={t=now-7200};attack_next_update[1]=60
 local zero_hint=get_simulation_info(base)
 assert(zero_hint:find('st_gw_attack_no_targets',1,true) and not zero_hint:find('st_sim_smart_attack_squad_timer',1,true),zero_hint)
 -- Adding a same-level own point clears the no-targets blocker and spawns/runs normal countdown
 local near=point(3,'camp',100,'csky');base.target_smarts[near.id]=true
 attack_timers[1]=nil;attack_next_update[1]=nil;now=now+15
 spawn_attack_squad(base)
 assert(#created==1 and created[1].target==near.id and attack_timers[1],'same-level target must start attack spawns')
 local ready_hint=get_simulation_info(base)
 assert(ready_hint:find('st_sim_smart_attack_squad_timer',1,true) and not ready_hint:find('st_gw_attack_no_targets',1,true),ready_hint)
 db=saved_db
end)
print('ALL BASE SPAWN CHECKS PASSED ('..cases..' cases)')

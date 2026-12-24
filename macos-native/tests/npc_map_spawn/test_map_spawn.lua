-- Radio messages are exercised by test_squad_reports; these fixtures isolate tactical/map decisions.
gw_squad_reports={gather=function() end,attack=function() end,order=function() end,
 captured=function() return false end,status=function() return nil end}
-- Other map scenarios control population explicitly; live-object validation is covered in test_live_roster.lua.
gw_squad_roster={count=function(s) return s:npc_count() end,
 departing=function(s,p) local t=s.assigned_target_id;return type(t)=='number' and t>=0 and t<65535 and t~=p.id end}
-- One-click fill repeats normal squad spawning under the original point-type squad limits.
local scripts=assert(arg[1], "scripts directory"); local reference=arg[2] or scripts
GetString=function(id)
  if id=="ui_st_debug_flagger_squads" then return "Отряды" end
  if id=="ui_st_debug_flagger_combat" then return "Боевые отряды" end
  if id=="ui_st_debug_flagger_free" then return "Свободно" end
  if id=="ui_st_debug_flagger_service" then return "Служебные" end
  if id=="ui_st_debug_flagger_capacity" then return "Бойцы" end
  if id=="ui_st_debug_flagger_on_way" then return "в пути" end
  return id
end
gw_location_pack_data={uniqueSmarts={}};smart_terrain={se_smart_terrain={}}
MAX_COUNT_ID_SIZE=65535
local board={squads={}}
local function pos(x)
 return {x=x,distance_to_sqr=function(self,p) return (self.x-p.x)^2 end}
end
local smart={id=1,max_population=10,owning_faction='csky',type_name='point',position=pos(0),m_game_vertex_id=1}
SIMBOARD={smarts={[1]=board}}
function game_graph()
 return {valid_vertex_id=function(_,id) return id==1 or id==2 end,
  vertex=function(_,id) return {level_id=function() return id end} end}
end
game_relations={is_factions_enemies=function(a,b) return a=='army' and b=='csky' end}
local meta={}
sim_garrison_pack={get_meta_entries=function() return meta end,is_combat_meta_entry=function(e) return e.combat end}
utils={get_smart_type_name=function(s) return s.type_name end,resolve_board_squad=function(s,id) return s[id] end}
IsSquad=function(s) return type(s)=='table' and s.valid end
IsUniqSquad=function(s) return s.unique==true end
local nextid=0
local function squad(n,unique,faction)
  nextid=nextid+1
  local s={id=nextid,valid=true,unique=unique,current_action=0,registered_in_simultaion=true,n=n,faction=faction or 'csky'}
  s.position,s.m_game_vertex_id=pos(0),1
  function s:get_squad_community() return self.faction end
  function s:npc_count() return self.n end
  function s:get_script_target() return self.script_target end
  function s:remove_npc() error("one-click fill must never trim a squad") end
  board.squads[s.id]=s;return s
end
local calls,spawn_size,fail,empty=0,3,false,false
local enough_ids=true
axr_main={alife={r_value=function(_,_,key,_,default) return default end}}
alife=function() return {has_enough_ids=function() return enough_ids end} end
printf=function() end
sim_squad={get_spawn_section_name=function(f) return f..'_sim_squad_novice' end,
 create_squad=function(_,f) calls=calls+1;if fail then error('spawn refused') end;return squad(empty and 0 or spawn_size,false,f) end,
 remove_squad=function(s) board.squads[s.id]=nil end}
local source_file=assert(io.open(scripts..'/sim_smart.script'));local source=source_file:read('*a');source_file:close()
assert(loadstring(source))()
local cases=0
local function reset(kind,native)
 board.squads={};board.population=nil;meta={};calls=0;spawn_size=3;fail=false;empty=false;enough_ids=true
 smart.type_name,smart.max_population,smart.owning_faction=kind or 'point',native or 10,'csky'
 sim_squad.get_spawn_section_name=function(f) return f..'_sim_squad_novice' end
end
local function count() local s,n=0,0;for _,x in pairs(board.squads) do s=s+1;n=n+x.n end;return s,n end
local function case(name,fn)
 local selected=os.getenv('SIM_SPAWN_CASE')
 if selected and not name:find(selected,1,true) then return end
 reset();fn();cases=cases+1;print("PASS "..name)
end
case("point formerly shown as 1/10 fills squad slots, not ten people",function()
 squad(3);assert(map_spawn_faction(smart,'csky',true)==1)
 local s,n=count();assert(s==2 and n==6 and smart.max_population==10)
end)
case("base formerly shown as 1/33 fills original five squad slots",function()
 reset('base',33);spawn_size=4;squad(4)
 assert(map_spawn_faction(smart,'csky',true)==4)
 local s,n=count();assert(s==5 and n==20 and smart.max_population==33)
end)
case("camp keeps original four-squad limit and whole squads",function()
 reset('camp',10);squad(3);assert(map_spawn_faction(smart,'csky',true)==3)
 local s,n=count();assert(s==4 and n==12)
end)
case("repeat full click never exceeds existing slots",function()
 assert(map_spawn_faction(smart,'csky',true)==2);local before=calls
 assert(map_spawn_faction(smart,'csky',true)==0 and calls==before)
end)
case("ordinary spawn creates just one squad",function()
 reset('base',33);assert(map_spawn_faction(smart,'csky',false)==1 and calls==1)
end)
case("packed defenders reserve ordinary slots, services are preserved",function()
 squad(2,true);meta={{faction='csky',combat=true,npc_count=4}}
 assert(map_spawn_faction(smart,'csky',true)==1)
 local free,limit,s,n=map_spawn_capacity(smart,'csky');assert(free==0 and limit==2 and s==3 and n==9)
end)
case("incoming reservations are counted before action changes to defense",function()
 local incoming=squad(3);incoming.assigned_target_id=1
 assert(map_spawn_faction(smart,'csky',true)==1)
end)
case("outgoing force leaves a slot",function()
 local outgoing=squad(3);outgoing.assigned_target_id=2
 assert(map_spawn_faction(smart,'csky',true)==2)
end)
case("distant attackers do not reserve the village's defense slots",function()
 reset('base',15)
 for _=1,3 do squad(5).current_action=1;squad(1,true) end
 for _,distance in ipairs({246,343,410}) do
  local enemy=squad(3,false,'army')
  enemy.position,enemy.assigned_target_id=pos(distance),smart.id
 end
 board.population=9
 local free,limit,own,people,occupied,service=map_spawn_capacity(smart,'csky')
 assert(free==2 and limit==5 and own==6 and people==18 and occupied==3 and service==3,
  "distant enemy orders must not consume defense slots")
 assert(map_spawn_faction(smart,'csky',true)==2)
 assert(map_spawn_faction(smart,'csky',false)==0)
end)
case("a hostile physically at the point counts, an overlapping position on another level does not",function()
 reset('point',3)
 squad(5).current_action=1
 local enemy=squad(3,false,'army')
 enemy.position,enemy.assigned_target_id=pos(18),smart.id
 assert(map_spawn_capacity(smart,'csky')==0)
 enemy.m_game_vertex_id=2
 assert(map_spawn_capacity(smart,'csky')==1)
end)
case("empty and departing groups do not consume the live native limit",function()
 reset('base',3)
 squad(1,true)
 squad(0)
 squad(5).assigned_target_id=2
 board.population=3
 assert(map_spawn_capacity(smart,'csky')==2,"a stale native count must not hide vacant places")
end)
case("native tighter squad ceiling is respected without rewriting it",function()
 reset('base',1);assert(map_spawn_faction(smart,'csky',true)==1 and smart.max_population==1)
end)
case("spawn refusal and empty groups stop a bounded fill",function()
 fail=true;assert(map_spawn_faction(smart,'csky',true)==0 and calls==1)
 reset();empty=true;assert(map_spawn_faction(smart,'csky',true)==0 and calls==1);assert(count()==0)
end)
case("leaders and foreign faction sections cannot be spawned by fill",function()
 sim_squad.get_spawn_section_name=function() return 'csky_sim_squad_leader' end
 assert(map_spawn_faction(smart,'csky',true)==0 and calls==0)
 sim_squad.get_spawn_section_name=function() return 'bandit_sim_squad_novice' end
 assert(map_spawn_faction(smart,'csky',true)==0 and calls==0)
end)
case("tooltip uses same capacity for all owners",function()
 -- standing squads match the dispatch menu; a squad still on its way is shown apart, its slot is taken
 squad(3).current_action=1;squad(4).assigned_target_id=smart.id
 local a=assert(source:find('  -- Эти же цифры использует кнопка заполнения',1,true))
 local b=assert(source:find('  if smart.owning_faction == "none" then',a,true))
 local hint=assert(loadstring('return function(smart)\nlocal props="";local gs=GetString;local arena_production_level=function() return true,nil end\n'..source:sub(a,b-1)..'\nreturn props\nend'))()
 sim_brain={actor_faction='csky'}
 local value=hint(smart);assert(value=='Боевые отряды: 1/2 (+1 в пути); Бойцы: 3 (+4 в пути)\\nСвободно: 0; Служебные: 0\\n',value)
 smart.owning_faction='none'
 local enemy=squad(3,false,'army')
 enemy.position,enemy.assigned_target_id=pos(200),smart.id
 value=hint(smart)
 assert(value=='Боевые отряды: 1/2 (+1 в пути); Бойцы: 7\\nСвободно: 0; Служебные: 0\\n',value)
end)
case("native population and unique consume real native capacity",function()
 reset('base',3);squad(2,true);squad(1,true);squad(1,true);board.population=3
 local free,limit,_,_,combat,service=map_spawn_capacity(smart,'csky')
 assert(free==0 and limit==0 and combat==0 and service==3)
 local count,reason=map_spawn_faction(smart,'csky',true);assert(count==0 and reason=='full')
end)
case("a scripted visitor is exempt from the native limit",function()
 reset('base',1);squad(1,true).script_target='actor'
 assert(map_spawn_capacity(smart,'csky')==1)
end)
case("ID exhaustion and error have explicit distinct reasons",function()
 enough_ids=false;local count,reason=map_spawn_faction(smart,'csky',true)
 assert(count==0 and reason=='id_limit' and calls==0)
 enough_ids=true;fail=true;count,reason=map_spawn_faction(smart,'csky',true)
 assert(count==0 and reason=='error' and calls==1)
end)
case("zero native limit and no faction return clear outcomes",function()
 reset('base',0);local n,reason=map_spawn_faction(smart,'csky',true)
 assert(n==0 and reason=='full' and calls==0)
 n,reason=map_spawn_faction(smart,nil,true);assert(n==0 and reason=='no_faction')
end)
case("capacity works without a player faction and accounts for native service slots",function()
 reset('base',3);squad(5,true);board.population=1
 local free,limit,_,people,occupied,service=map_spawn_capacity(smart,nil)
 assert(free==2 and limit==2 and people==5 and occupied==0 and service==1)
end)
case("ordinary Clear Sky count and background protection are restricted to known ranks",function()
 local f=assert(io.open(scripts..'/sim_squad_scripted.script'));local spawn=f:read('*a'):gsub('\r\n','\n');f:close()
 local rankline=assert(spawn:match('(local csky_regular_sections = {}.-)\n\n'))
 local ranks=assert(loadstring(rankline..'\nreturn csky_regular_sections'))()
 assert(ranks.csky_sim_squad_novice and ranks.csky_sim_squad_masleg)
 assert(not ranks.csky_sim_squad_leader and not ranks.csky_sim_squad_unik and not ranks.csky_sim_squad_rpg_1)
 local snippet=assert(spawn:match('(    local configured = count or ini:r_string_ex.-)    count = alun_utils.str_explode'))
 local run=assert(loadstring('return function(fac,settings_id,count,ini,csky_regular_sections,printf)\n'..snippet..'\nreturn count end'))()
 local ini={r_string_ex=function() return '2,3' end}
 assert(run('csky','csky_sim_squad_novice','1,2',ini,ranks,printf)=='5,5')
 assert(run('csky','csky_sim_squad_leader','1,2',ini,ranks,printf)=='1,2')
 assert(run('stalker','csky_sim_squad_novice','1,2',ini,ranks,printf)=='1,2')
 assert(source:find('faction == "monster" or (is_squad_monster and is_squad_monster[faction])',1,true))
end)
case("background control preserves human members and retains monster trimming",function()
 local s=squad(5);s.current_action=1;s.section_name=function() return 'csky_sim_squad_veteran' end
 local removed=0;s.remove_npc=function() removed=removed+1 end
 s.squad_members=function() local done=false;return function() if not done then done=true;return {id=42} end end end
 smart.name=function() return 'test' end;smart.last_npc_check=nil
 time_global=function() return 100 end;alife_object=function(id) return board.squads[id] end
 game_relations={is_factions_enemies=function() return false end};sim_brain={actor_faction='csky'}
 npc_count_passive=function() return 12 end
 smart_control(smart);assert(removed==0)
 s.section_name=function() return 'csky_sim_squad_veteran_custom' end;smart.last_npc_check=nil
 smart_control(smart);assert(removed==0,'custom human squads are not trimmed either')
 s.get_squad_community=function() return 'stalker' end;s.section_name=function() return 'stalker_sim_squad_veteran' end;smart.owning_faction='stalker'
 smart.last_npc_check=nil;smart_control(smart);assert(removed==0,'other human factions are not trimmed')
 s.get_squad_community=function() return 'monster' end;s.section_name=function() return 'monster_sim_squad_veteran' end
 is_squad_monster={monster=true};smart.last_npc_check=nil;game_relations.is_factions_enemies=function()return true end
 smart_control(smart);assert(removed==1,'existing monster trim remains')
end)
case("create_squad handles engine nil in ordinary and monster paths",function()
 local f=assert(io.open(scripts..'/sim_squad.script'));local text=f:read('*a'):gsub('\r\n','\n');f:close()
 local chunk=assert(text:match('(function create_squad%(.+.-)\nfunction remove_squad'))
 local factory=assert(loadstring(chunk..'\nreturn create_squad'))()
 local old_utils,old_section=alun_utils,get_spawn_section_name
 alun_utils={create_squad=function() return nil end}
 get_spawn_section_name=function() return 'csky_sim_squad_novice' end
 alife=function() return {has_enough_ids=function() return true end} end
 smart.name=function() return 'test' end
 assert(factory(smart,'csky',nil,nil,nil,1)==nil)
 assert(factory(smart,'monster',nil,'simulation_boar',nil,1)==nil)
 alun_utils,get_spawn_section_name=old_utils,old_section
end)
case("one-click menu uses the player's current faction",function()
 local file=assert(io.open(reference..'/pda_pda_flagger.script'));local text=file:read('*a');file:close()
 local chunk=assert(text:match('(local function spawn_squad%([^\n]+.-)\nlocal function select_smart'))
 local community='actor_csky';local news, logs={},{}
 alife=function() return {actor=function() return {community=function() return community end} end,has_enough_ids=function() return true end} end
 sim_smart={map_spawn_faction=map_spawn_faction}
 gs=GetString;db={actor={give_game_news=function(_,title,message,icon,faction) news[#news+1]={title,message,icon,faction} end}}
 getSenderSmsIcon=function() return 'icon' end
 printf=function(fmt,...) logs[#logs+1]=string.format(fmt,...) end
 local click=assert(loadstring(chunk..'\nreturn spawn_squad'))()
 fail=true;click(smart,true)
 assert(news[1][2]=='ui_st_debug_flagger_spawn_result: 0. ui_st_debug_flagger_reason_error')
 assert(news[1][4]=='csky' and logs[1]:find('spawn refused',1,true))
 fail=false;community='actor_freedom';click(smart,false)
 assert(news[2][2]=='ui_st_debug_flagger_spawn_result: 1. ui_st_debug_flagger_reason_ok')
 assert(news[2][4]=='freedom' and board.squads[nextid].faction=='freedom')
end)
print('ALL SPAWN CORRECTION CHECKS PASSED ('..cases..' cases)')


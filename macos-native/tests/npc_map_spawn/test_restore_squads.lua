-- Radio messages are exercised by test_squad_reports; these fixtures isolate tactical/map decisions.
gw_squad_reports={gather=function() end,attack=function() end,order=function() end,
 captured=function() return false end,status=function() return nil end}
-- Other map scenarios control population explicitly; live-object validation is covered in test_live_roster.lua.
gw_squad_roster={count=function(s) return s:npc_count() end,
 departing=function(s,p) local t=s.assigned_target_id;return type(t)=='number' and t>=0 and t<65535 and t~=p.id end}
local scripts=assert(arg[1])
local function read(name) local f=assert(io.open(scripts..'/'..name..'.script'));local s=f:read('*a'):gsub('\r\n','\n');f:close();return s end
GetString=function(s)return s end
printf=function()end
gw_location_pack_data={uniqueSmarts={}};smart_terrain={se_smart_terrain={}}
MAX_COUNT_ID_SIZE=65535
IsSquad=function(s)return type(s)=='table' and s.valid end
IsUniqSquad=function(s)return s.unique end
local objects,meta,serial,fail_after,enough,registered,updated
local smart={id=1,position={},m_level_vertex_id=10,m_game_vertex_id=20}
function smart:register_npc(n) assert(n.group_id);registered=registered+1 end
SIMBOARD={smarts={[1]={squads={}}},setup_squad_and_group=function(_,n) assert(n.group_id) end}
utils={resolve_board_squad=function(t,id)return t[id]end,parse_names=function(s)local a={};for w in s:gmatch('[^,%s]+')do a[#a+1]=w end;return a end}
axr_main={alife={r_value=function(_,_,_,_,default)return default end}}
alife=function()return {has_enough_ids=function()return enough end,create=function()return nil end}end
alife_object=function(id)return objects[id]end
sim_offline_control={calculate_squad_power=function(s)s.power=15+s.n*2 end}
cse_alife_online_offline_group={update=function()updated=updated+1 end}
system_ini=function()return {section_exist=function()return true end,r_string_ex=function(_,section,key)if key=='npc_random' and not section:find('fixed')then return 'sim_novice,sim_veteran' end end}end
sim_squad_scripted={}
local source=read('sim_squad_scripted')
local start=assert(source:find('function sim_squad_scripted:reinforce_at_smart',1,true))
local stop=assert(source:find('function sim_squad_scripted:create_npc',start,true))
assert(loadstring(source:sub(start,stop-1)))()
local function squad(n,section,faction)
 serial=serial+1
 local s={id=serial,n=n,valid=true,smart_id=1,assigned_target_id=1,section=section or 'csky_sim_squad_novice',faction=faction or 'csky',calls=0}
 function s:npc_count()return self.n end
 function s:section_name()return self.section end
 function s:get_squad_community()return self.faction end
 s.reinforce_at_smart=sim_squad_scripted.reinforce_at_smart
 function s:add_squad_member(section,pos,lvid,gvid)
  self.calls=self.calls+1;if fail_after and self.calls>fail_after then return nil end
  assert(pos==smart.position and lvid==10 and gvid==20)
  self.n=self.n+1;serial=serial+1;objects[serial]={id=serial,group_id=self.id};return serial
 end
 function s:squad_members() local i=0;local total=self.n;return function() i=i+1;if i<=total then return {id=i} end end end
 function s:remove_npc()self.n=self.n-1 end
 function s:set_squad_relation()end
 function s:refresh()end
 SIMBOARD.smarts[1].squads[s.id]=s;objects[s.id]=s;return s
end
sim_garrison_pack={is_service_section=function(s)return s:find('leader') or s:find('trader')end,get_meta_entries=function()return meta end}
sim_squad={remove_squad=function(s) SIMBOARD.smarts[1].squads[s.id]=nil end}
local spawn_count=3
local spawn_failed=false
local function spawn_from_meta_entry(_,e) if spawn_failed then return nil end;return squad(spawn_count,e.section,e.faction)end
local function remove_meta_entry(_,i)return table.remove(meta,i)end
local packed=read('sim_garrison_pack')
local a=assert(packed:find('function restore_meta_squad',1,true));local b=assert(packed:find('function spawn_for_order_from_meta',a,true))
local env=setmetatable({get_level_id_from_obj=function() return 1 end,spawn_from_meta_entry=spawn_from_meta_entry,remove_meta_entry=remove_meta_entry,get_meta_entries=function()return meta end,is_combat_meta_entry=function(e)return not sim_garrison_pack.is_service_section(e.section)end},{__index=_G})
local chunk=assert(loadstring(packed:sub(a,b-1)));setfenv(chunk,env);chunk();sim_garrison_pack.restore_meta_squad=env.restore_meta_squad
assert(loadstring(read('sim_smart')))()
local count=0
local function case(name,fn)
 objects={};meta={};serial=10;fail_after=nil;enough=true;registered=0;updated=0;spawn_failed=false;spawn_count=3;sim_offline_control.squads_by_level={};SIMBOARD.smarts[1].squads={}
 fn();count=count+1;print('PASS '..name)
end
case('live survivors and squad identity remain, only missing members added',function()
 local s=squad(3);local id=s.id;local n,added,reason=map_restore_squads(smart,'csky')
 assert(n==1 and added==2 and reason=='ok' and s.id==id and s.n==5 and s.smart_id==1 and s.assigned_target_id==1)
 assert(registered==2 and updated==1 and s.power==25)
 n,added=map_restore_squads(smart,'csky');assert(n==0 and added==0 and s.calls==2)
end)
case('full, unique, foreign, outgoing and unrelated squads are preserved',function()
 local full=squad(6);local unique=squad(2);unique.unique=true
 local foreign=squad(2,'bandit_sim_squad_novice','bandit');local outgoing=squad(2);outgoing.assigned_target_id=2
 local other=squad(2);other.smart_id=2;local leader=squad(1,'csky_sim_squad_leader');local fixed=squad(2,'csky_sim_squad_fixed')
 local n,added=map_restore_squads(smart,'csky');assert(n==0 and added==0 and full.n==6)
 for _,s in ipairs({unique,foreign,outgoing,other,leader,fixed})do assert(s.calls==0)end
end)
case('ID exhaustion and partial failure are bounded and repeatable',function()
 local s=squad(2);enough=false;local n,added,why=map_restore_squads(smart,'csky');assert(n==0 and added==0 and why=='id_limit')
 enough=true;fail_after=1;n,added,why=map_restore_squads(smart,'csky');assert(n==0 and added==1 and s.n==3 and why=='refused')
 fail_after=nil;n,added=map_restore_squads(smart,'csky');assert(n==1 and added==2 and s.n==5)
end)
case('packed incomplete groups materialize once, then refill at same point',function()
 meta={{section='csky_sim_squad_novice',faction='csky',npc_count=2},{section='csky_sim_squad_veteran',faction='csky',npc_count=4},{section='csky_sim_squad_novice',faction='csky',npc_count=5}}
 local n,added=map_restore_squads(smart,'csky');assert(n==2 and added==4 and #meta==1 and meta[1].npc_count==5)
 for _,s in pairs(SIMBOARD.smarts[1].squads)do assert(s.n==5 and s.smart_id==1 and s.assigned_target_id==1)end
end)
case('packed creation failure leaves original meta intact',function()
 meta={{section='csky_sim_squad_novice',faction='csky',npc_count=2}};spawn_failed=true
 local n,added,why=map_restore_squads(smart,'csky');assert(n==0 and added==0 and why=='error' and #meta==1)
end)
case('missing board and faction have explicit result',function()
 assert(select(3,map_restore_squads(smart,nil))=='no_faction')
 assert(select(3,map_restore_squads({id=999},'csky'))=='no_board')
end)
case('native nil member creation is safe',function()
 local a=assert(source:find('function sim_squad_scripted:add_squad_member',1,true));local b=assert(source:find('function sim_squad_scripted:reinforce_at_smart',a,true))
 assert(loadstring(source:sub(a,b-1)))()
 assert(sim_squad_scripted.add_squad_member({},'sim_novice',{},10,20)==nil)
end)
case('packed respawn caps only new members and empty failure preserves meta',function()
 meta={{section='csky_sim_squad_novice',faction='csky',npc_count=2}};spawn_count=8
 local n,added=map_restore_squads(smart,'csky');assert(n==1 and added==3 and #meta==0)
 for _,s in pairs(SIMBOARD.smarts[1].squads)do assert(s.n==5 and sim_offline_control.squads_by_level[1][s.id])end
 meta={{section='csky_sim_squad_novice',faction='csky',npc_count=2}};spawn_count=0
 local n,added,why=map_restore_squads(smart,'csky');assert(n==0 and #meta==1 and why=='error')
end)
case('PDA restore uses current faction and displays result',function()
 local text=read('pda_pda_flagger');local a=assert(text:find('local function restore_squads',1,true));local b=assert(text:find('local function select_smart',a,true))
 local captured,news;gs=GetString
 sim_smart={map_restore_squads=function(s,f) captured={s,f};return 2,4,'ok' end}
 alife=function()return {actor=function()return {community=function()return 'actor_csky' end}end}end
 db={actor={give_game_news=function(_,title,message)news=message end}};getSenderSmsIcon=function()return 'icon'end
 local click=assert(loadstring(text:sub(a,b-1)..'\nreturn restore_squads'))();click(smart)
 assert(captured[1]==smart and captured[2]=='csky' and news:find('2') and news:find('4'))
 assert(text:find('add_item("ui_st_debug_flagger_restore"',1,true))
end)
print('ALL RESTORE CHECKS PASSED ('..count..' cases)')

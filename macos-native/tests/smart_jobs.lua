-- Exercises the actual smart_terrain.script methods, with engine APIs stubbed.
local path = assert(arg[1], 'usage: luajit assault_jobs.lua path/to/smart_terrain.script')
MAX_COUNT_ID_SIZE = 65535
clsid = {smart_terrain='smart'}
function ini_file() return {} end
function class(name) return function() _G[name] = {} end end
cse_alife_smart_zone = {STATE_Write=function() end}
db = {storage={}, offline_objects={}}
SIMBOARD = {squads={}}
game_relations = {is_factions_enemies=function(a,b) return a ~= b and a ~= 'neutral' and b ~= 'neutral' end}
gulag_general = {get_job_precondition=function() end, get_job_prior=function() return 1 end}
xr_conditions = {surge_started=function() return false end}
surge_manager = {job_in_surge_cover=function() return false end}
local switched, initialized, log_count = {}, {}, 0
xr_logic = {switch_to_section=function(obj, ini, section) switched[obj:id()] = section end, initialize_obj=function(obj, st, loaded) initialized[obj:id()]=loaded end}
function empty_table(t) if not t then return {} end; for k in pairs(t) do t[k]=nil end; return t end
function printf(fmt, ...) if fmt:find('[smart_jobs]',1,true) then log_count=log_count+1 else error('unexpected printf: '..fmt) end end
function game_graph() return {vertex=function() return {level_id=function() return 1 end} end} end
function IsStalker(_, cls) return cls == 'stalker' end
function IsMonster() return false end
function IsHelicopter() return false end
local objects, story = {}, {}
function get_object_story_id(id) return story[id] end
function alife_object(id) return objects[id] end
function alife() return {has_info=function() return false end} end
local now, hostile = 1000, false
function time_global() return now end
GetString=function(x) return x end
sim_squad_scripted={sim_squad_scripted={}}
sim_smart={hostile_squad_at_point=function() return hostile end}
local env=setmetatable({}, {__index=_G})
local load_squad=assert(loadfile(assert(arg[2]))); setfenv(load_squad,env); load_squad(); sim_squad=env
assert(loadfile(path))()
local next_id = 0
local function make(faction, owner, section, exclusive)
 next_id=next_id+1
 local id=next_id
 local npc={id=id,group_id=id,m_game_vertex_id=1,section_name=function() return section or 'sim_default_csky' end,clsid=function() return 'stalker' end,health=function() return 1 end}
 objects[id]=npc
 local squad={id=id,current_target_id=100,assigned_target_id=100,smart_id=100,current_action=0,get_squad_community=function() return faction end}
 function squad:name() return "test_squad_"..id end
 function squad:squad_members() local done=false; return function() if not done then done=true;return {id=id} end end end
 SIMBOARD.squads[id]=squad
 local job={section='logic@walker', exclusive=exclusive}
 local smart=setmetatable({id=100,owning_faction=owner,online=true,is_on_actor_level=true,m_game_vertex_id=1,arriving_npc={},npc_info={},npc_by_job_section={},stalker_jobs={job},ltx={}}, {__index=se_smart_terrain})
 function smart:am_i_reached() return true end
 function smart:clsid() return 'smart' end
 function smart:name() return 'test_smart' end
 objects[100]=smart
 function smart:setup_logic(obj) obj.activated=true; obj.setup_count=(obj.setup_count or 0)+1 end
 db.storage[id]={object={id=function() return id end}}
 return smart,npc,squad,job
end
local fails=0
local function check(name, fn)
 local ok,err=pcall(fn)
 if ok then print('PASS '..name) else fails=fails+1; print('FAIL '..name..': '..tostring(err)) end
end
local function eq(a,b) assert(a==b, tostring(a)..' ~= '..tostring(b)) end
check('new arrival cannot get ordinary job',function()
 local s,n=make('csky','bandit'); s.arriving_npc[n.id]=n; s:update_jobs(); eq(s.npc_info[n.id].job,nil); eq(s.npc_by_job_section['logic@walker'],nil)
end)
check('direct registration cannot assign a job',function()
 local s,n=make('csky','bandit'); s.b_registred=true; s:register_npc(n); eq(s.npc_info[n.id].job,nil)
end)
check('online spawn does not reactivate a saved job',function()
 local s,n,_,j=make('csky','bandit'); n.m_smart_terrain_id=s.id; db.offline_objects[n.id]={active_section='camper@saved'}; local i=s:fill_npc_info(n); i.job=j; i.begin_job=true; s.npc_info[n.id]=i; s.npc_by_job_section[j.section]=n.id; setup_gulag_and_logic_on_spawn(db.storage[n.id].object,db.storage[n.id],n,0,true); eq(i.job,nil); eq(db.storage[n.id].object.activated,nil); eq(initialized[n.id],false); eq(db.offline_objects[n.id].active_section,nil)
end)
check('fresh online arrival initializes default logic',function()
 local s,n=make('csky','bandit'); n.m_smart_terrain_id=s.id; s.npc_info[n.id]=s:fill_npc_info(n); setup_gulag_and_logic_on_spawn(db.storage[n.id].object,db.storage[n.id],n,0,false); eq(initialized[n.id],false); eq(s.npc_info[n.id].job,nil)
end)
check('neutral spawn with no available jobs initializes generic logic',function()
 local s,n=make('csky','none'); s.stalker_jobs={}; n.m_smart_terrain_id=s.id; s.npc_info[n.id]=s:fill_npc_info(n); setup_gulag_and_logic_on_spawn(db.storage[n.id].object,db.storage[n.id],n,0,false); eq(s.npc_info[n.id].job,nil); eq(initialized[n.id],false)
end)
check('friendly reload with all jobs occupied clears stale saved section',function()
 local s,n,_,j=make('csky','csky'); n.m_smart_terrain_id=s.id; s.npc_info[n.id]=s:fill_npc_info(n); local other={id=990,health=function() return 1 end}; objects[990]=other; s.npc_info[990]={se_obj=other,job=j}; s.npc_by_job_section[j.section]=990; db.offline_objects[n.id]={active_section='camper@old'}; setup_gulag_and_logic_on_spawn(db.storage[n.id].object,db.storage[n.id],n,0,true); eq(s.npc_info[n.id].job,nil); eq(initialized[n.id],false); eq(db.offline_objects[n.id].active_section,nil)
end)
check('saved ordinary job changes to exclusive only once on spawn',function()
 local s,n,_,old=make('csky','bandit'); n.m_smart_terrain_id=s.id; local exclusive={section='logic@exclusive',exclusive=true}; s.stalker_jobs={old,exclusive}; local i=s:fill_npc_info(n); i.job=old; i.begin_job=true; s.npc_info[n.id]=i; s.npc_by_job_section[old.section]=n.id; local client=db.storage[n.id].object; setup_gulag_and_logic_on_spawn(client,db.storage[n.id],n,0,true); eq(i.job,exclusive); eq(client.setup_count,1); eq(initialized[n.id],nil)
end)
check('story and companion jobs stay available',function()
 for _,kind in ipairs({'story','companion'}) do local s,n=make('csky','bandit'); if kind=='story' then story[n.id]='quest_npc' else db.storage[n.id].object.has_info=function(_,info) return info=='npcx_is_companion' end end; s.arriving_npc[n.id]=n; s:update_jobs(); assert(s.npc_info[n.id].job); s:update_jobs(); assert(s.npc_info[n.id].job); eq(switched[n.id],nil) end
end)
check('offline old job is released',function()
 local s,n,_,j=make('csky','bandit'); s.online=false; local i=s:fill_npc_info(n); i.job=j; s.npc_info[n.id]=i; s.npc_by_job_section[j.section]=n.id; s:update_jobs(); eq(i.job,nil); eq(s.npc_by_job_section[j.section],nil)
end)
check('old online job is released and scheme stopped',function()
 local s,n,_,j=make('csky','bandit'); local i=s:fill_npc_info(n); i.job=j; i.begin_job=true; s.npc_info[n.id]=i; s.npc_by_job_section[j.section]=n.id; local before=log_count; s:update_jobs(); eq(i.job,nil); eq(s.npc_by_job_section[j.section],nil); eq(switched[n.id],'nil'); eq(log_count,before+1); s:update_jobs(); eq(log_count,before+1)
end)
check('saved job is released after load',function()
 local s,n,_,j=make('csky','bandit'); function s:find_job_by_section() return j end; s.load_info={[n.id]={job_section=j.section,begin_job=true}}; s:init_npc_after_load(); s:update_jobs(); eq(s.npc_info[n.id].job,nil); eq(switched[n.id],'nil')
end)
check('capture resumes assignments',function()
 local s,n=make('csky','bandit'); s.arriving_npc[n.id]=n; s:update_jobs(); eq(s.npc_info[n.id].job,nil); s.owning_faction='csky'; s:update_jobs(); assert(s.npc_info[n.id].job)
end)
check('ownership becoming hostile releases existing job',function()
 local s,n=make('csky','csky'); s.arriving_npc[n.id]=n; s:update_jobs(); assert(s.npc_info[n.id].job); s.owning_faction='bandit'; s:update_jobs(); eq(s.npc_info[n.id].job,nil); eq(switched[n.id],'nil')
end)
check('offlevel saved post remains evidence across consecutive saves',function()
 local s,n,q=make('csky','csky');s.is_on_actor_level=false;s.stalker_jobs=nil;s.load_info={[n.id]={job_section='logic@old',begin_job=true}};s:init_npc_after_load();eq(s.npc_info[n.id].job,nil);assert(sim_squad.holds_post(q,s));local wrote={};alun_utils={w_stpk=function(_,_,value,label) wrote[label]=value end};s:STATE_Write({});eq(wrote['npc_info.job_section'],'logic@old');s.npc_info={};s.load_info={[n.id]={job_section=wrote['npc_info.job_section']}};s:init_npc_after_load();assert(sim_squad.holds_post(q,s))
end)
check('old active-level jobless registration is not post evidence',function()
 local s,n,q=make('csky','none');s.npc_info[n.id]=s:fill_npc_info(n);assert(not sim_squad.holds_post(q,s))
end)
check('smart-bound hostile squad stays jobless if target temporarily changes',function()
 local s,n,q=make('csky','bandit');q.current_target_id=200;q.assigned_target_id=200;s.arriving_npc[n.id]=n;s:update_jobs();eq(s.npc_info[n.id].job,nil)
end)
check('contested assault stays jobless until enemies gone',function()
 local s,n,q=make('csky','bandit'); s.arriving_npc[n.id]=n; hostile=true; s:update_jobs(); eq(s.npc_info[n.id].job,nil); s.owning_faction='none'; s:update_jobs(); eq(s.npc_info[n.id].job,nil); s.owning_faction='csky'; s:update_jobs(); eq(s.npc_info[n.id].job,nil); hostile=false; now=now+1001; s:update_jobs(); assert(s.npc_info[n.id].job)
end)
check('friendly defender retains active post during attack',function()
 local s,n=make('csky','csky');s.arriving_npc[n.id]=n;hostile=true;s:update_jobs();assert(s.npc_info[n.id].job);s:update_jobs();assert(s.npc_info[n.id].job);hostile=false
end)
check('garrison keeps existing post after ownership changes',function()
 local s,n,q=make('csky','csky');q.current_action=1;s.arriving_npc[n.id]=n;s:update_jobs();assert(s.npc_info[n.id].job);s.owning_faction='bandit';s:update_jobs();assert(s.npc_info[n.id].job)
end)
check('defender and neutral keep jobs',function()
 for _,owner in ipairs({'csky','neutral','none'}) do local s,n=make('csky',owner); s.arriving_npc[n.id]=n; s:update_jobs(); assert(s.npc_info[n.id].job) end
end)
check('service and exclusive jobs remain available',function()
 for _,v in ipairs({{'sim_default_mechanic',false},{'sim_default_unik',false},{'sim_default_csky',true}}) do local s,n=make('csky','bandit',v[1],v[2]); s.arriving_npc[n.id]=n; s:update_jobs(); assert(s.npc_info[n.id].job) end
end)
check('unrelated squad keeps job',function()
 local s,n,q=make('csky','bandit'); q.current_target_id=200;q.assigned_target_id=200;q.smart_id=200; s.arriving_npc[n.id]=n; s:update_jobs(); assert(s.npc_info[n.id].job)
end)
os.exit(fails == 0 and 0 or 1)

-- Read-only probe: actual remove_npc and actual smart unregister_npc, engine APIs stubbed.
local base=assert(arg[1]):gsub('/$','')..'/'
local function class(name) return function() _G[name]={} end end
_G.class=class
GetString=function(x)return x end
RegisterScriptCallback=function() end
ini_file=function()return {section_for_each=function()end}end
cse_alife_online_offline_group={};cse_alife_smart_zone={}; db={storage={}}
MAX_COUNT_ID_SIZE=65535
local objects={}
function alife_object(id) return objects[id] end
function alife() return {} end
function alife_release(o) objects[o.id]=nil end
assert(loadfile(base..'smart_terrain.script'))()
assert(loadfile(base..'sim_squad_scripted.script'))()
local obj={id=21,online=false, smart_terrain_id=function()return 10 end}
local smart=setmetatable({id=10,arriving_npc={},npc_info={[21]={se_obj=obj,job={section='logic@walk'}}},npc_by_job_section={['logic@walk']=21}}, {__index=se_smart_terrain})
local squad=setmetatable({id=99}, {__index=sim_squad_scripted})
function squad:name()return 'test_squad' end
function squad:unregister_member(id) self.removed=id end
function squad:npc_count()return 1 end
objects[10]=smart; objects[21]=obj
squad:remove_npc(21)
print('removed object:', objects[21]==nil, 'unregistered member:',squad.removed)
print('stale npc_info:', smart.npc_info[21]~=nil, 'stale job:',smart.npc_by_job_section['logic@walk'])
assert(not smart.npc_info[21] and not smart.npc_by_job_section['logic@walk'], 'released member remains assigned to smart')

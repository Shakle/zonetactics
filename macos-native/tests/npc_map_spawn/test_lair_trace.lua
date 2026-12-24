local base = (arg[1] or "gamedata/scripts"):gsub("/$", "") .. "/"
local logs, objects, callbacks = {}, {}, {}
function printf(fmt, ...) logs[#logs+1] = string.format(fmt, ...) end
function IsSmart(o) return o and o.kind == 'smart' end
function IsSquad(o) return o and o.kind == 'squad' and not o.released end
function alife_object(id) return objects[id] end
MAX_COUNT_ID_SIZE = 65535
sim_brain = {actor_faction='csky'}
sim_offline_control = {ocs_power_table={}, specified_power_add={}}
sim_tables = {registered_squads={csky={}}, factions={}}
utils = {get_smart_type_name=function(s) return s.smart_type end, debug=function() end}
GetString = function(s) return s end
function RegisterScriptCallback(name, f) callbacks[name]=f end
local function loadscript(path)
  local env = setmetatable({}, {__index=_G})
  local fn = assert(loadfile(path)); setfenv(fn, env); fn(); return env
end
gw_lair_trace = loadscript(base..'gw_lair_trace.script')
local smart = {kind='smart', id=10, owning_faction='none', smart_type='lair', m_game_vertex_id=9, name=function() return 'pre_lair1' end}
objects[10]=smart
local squad = {kind='squad', id=20, smart_id=10, current_target_id=10, assigned_target_id=10, current_action=1, m_game_vertex_id=9, m_level_vertex_id=7, count=5, registered_in_simultaion=true}
function squad:name() return 'csky_sim_squad_20' end
function squad:get_squad_community() return 'csky' end
function squad:npc_count() return self.count end
function squad:section_name() return 'csky_sim_squad_novadvan' end
function squad:hide() self.hidden=true end
function squad:remove_squad() self.released=true end
objects[20]=squad
sim_squad_scripted={sim_squad_scripted={}}

local sq = loadscript(base..'sim_squad.script')
sim_squad = sq
sim_offline_control.ocs_power_table[20]=25
local function contains(needle)
 for _,line in ipairs(logs) do if line:find(needle,1,true) then return true end end
 return false
end
sq.squad_control(squad)
assert(contains('event=state smart=pre_lair1'))
local n=#logs; sq.squad_control(squad); assert(#logs==n, 'unchanged state must not spam')
squad.current_target_id=11; sq.squad_control(squad); assert(#logs==n+1 and contains('current=11'))
sq.on_game_start(); squad.count=4; callbacks.squad_on_npc_death(squad,{id=88},{id=99}); assert(contains('event=npc_death') and contains('npc=88 killer=99'))
squad.count=0; sq.squad_control(squad); assert(squad.released and contains('event=remove') and contains('squad_control power=25 count=0'))
-- A failed logger must not change the removal path.
local bad = {kind='squad', id=21, smart_id=10, current_target_id=10, count=0, get_squad_community=squad.get_squad_community, npc_count=squad.npc_count, name=squad.name, hide=squad.hide, remove_squad=squad.remove_squad}
objects[21]=bad; sim_offline_control.ocs_power_table[21]=25
local old_printf=printf; printf=function() error('logger unavailable') end
sq.squad_control(bad); printf=old_printf; assert(bad.released, 'logging error interrupted removal')
-- Exercise the actual capture path.
local captured = {kind='squad', id=22, smart_id=10, count=5, get_squad_community=squad.get_squad_community, npc_count=squad.npc_count, name=squad.name}
objects[22]=captured
sq.create_squad=function() return captured end
sim_smart={hostile_squad_at_point=function() return false end, already_captured_smarts={}}
time_global=function() return 100 end
smart.manual_capture=50
SendScriptCallback=function() end
xr_statistic={inc_smart=function() end}
db={actor={give_money=function() end}}
local capture=loadscript(base..'sim_smart_capture.script'); capture.send_msg=function() end
capture.finish_manual_capture(smart); assert(contains('event=capture') and smart.manual_capture==nil)
-- Exercise pack/unpack through real functions.
local packing = {kind='squad', id=23, smart_id=10, current_target_id=10, assigned_target_id=10, current_action=1, m_game_vertex_id=9, count=5, registered_in_simultaion=true, get_squad_community=squad.get_squad_community, npc_count=squad.npc_count, name=squad.name, section_name=squad.section_name, hide=squad.hide, remove_squad=squad.remove_squad}
objects[23]=packing; sim_offline_control.ocs_power_table[23]=25
SIMBOARD={smarts={[10]={smrt=smart,squads={[23]=packing}}}}
utils.resolve_board_squad=function(t,id) return t[id] end
IsLeaderSquad=function() return false end
smart_terrain={smart_terrain_squad_count=function() return 0 end}
game_graph=function() return {valid_vertex_id=function() return true end, vertex=function() return {level_id=function() return 3 end} end} end
alife=function() return {level_id=function() return 4 end} end
game={get_game_time=function() return {} end}
local pack=loadscript(base..'sim_garrison_pack.script')
assert(pack.pack_level(3)==1 and packing.released and contains('event=pack'))
local restored = {kind='squad',id=24, smart_id=10, count=5, get_squad_community=squad.get_squad_community, npc_count=squad.npc_count, name=squad.name}
objects[24]=restored; sq.create_squad=function() return restored end
assert(pack.unpack_level(3)==1 and contains('event=unpack'))
gw_location_pack_data={uniqueSmarts={}}
smart_terrain.se_smart_terrain={}
local owner=loadscript(base..'sim_smart.script')
owner.set_owner(smart, 'csky'); assert(smart.owning_faction=='csky' and contains('previous=none next=csky'))
local before=#logs; owner.set_owner(smart, 'csky'); assert(#logs==before, 'same owner must not spam')
owner.reset_owner(smart); assert(smart.owning_faction=='none' and contains('previous=csky next=none'))
print('PASS: capture, state dedup/departure, death, removal, logging failure, pack/unpack and ownership trace')

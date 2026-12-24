-- Exercise the actual pack_level entry point with a settled, otherwise eligible squad.
local scripts = arg[1] or "gamedata/scripts"
local smart = {id = 100, m_game_vertex_id = 1, kind = "smart"}
local squad = {
  id = 101, m_game_vertex_id = 1, kind = "squad", registered_in_simultaion = true,
  current_action = 1, smart_id = smart.id, current_target_id = smart.id
}
function squad:get_squad_community() return "stalker" end
function squad:section_name() return "stalker_sim_squad_veteran" end
function squad:npc_count() return 3 end
function IsSmart(obj) return obj and obj.kind == "smart" end
function IsSquad(obj) return obj and obj.kind == "squad" end
function IsLeaderSquad() return false end
function game_graph()
  return {
    valid_vertex_id = function() return true end,
    vertex = function() return {level_id = function() return 1 end} end
  }
end
function alife() return {level_id = function() return 2 end} end
SIMBOARD = {smarts = {[smart.id] = {smrt = smart, squads = {[squad.id] = true}}}}
utils = {
  resolve_board_squad = function(_, id) if id == squad.id then return squad end end,
  debug = function() end
}
smart_terrain = {smart_terrain_squad_count = function() return 1 end}
sim_offline_control = {ocs_power_table = {[squad.id] = 21}}
sim_squad = {remove_squad = function(member) member.removed = true end}

local pack = setmetatable({}, {__index = _G})
setfenv(assert(loadfile(scripts .. "/sim_garrison_pack.script")), pack)()
squad.meta_combat_smart_id = 200
assert(pack.pack_level(1) == 0 and not squad.removed, "a packed opponent still counts as active combat")
squad.meta_combat_smart_id, squad.sim_combat_manager = nil, {disbanded = false}
assert(pack.pack_level(1) == 0 and not squad.removed, "a live offline fight also blocks packing")
squad.sim_combat_manager.disbanded = true
assert(pack.pack_level(1) == 1 and squad.removed, "packing resumes once the fight is over")
assert(#SIMBOARD.smarts[smart.id].meta == 1)
print("PASS packing waits until both kinds of offline combat end")

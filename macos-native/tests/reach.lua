-- Remnants at a point and "arrived" state (2026-11-15). Runs the real gw_squad_hunt.script and the real
-- sim_squad.squad_update / holds_post.
-- The player's words: "пришли на вражескую точку и прогуливаются ... когда я нажал атаковать конкретно врага, они
-- начали действовать как надо"; "стоит возле заправки, направлен на её захват и не захватывает".
local base = (arg[1] or "gamedata/scripts"):gsub("/$", "") .. "/"
local logs, objects, callbacks, board = {}, {}, {}, {}
function printf(fmt, ...) logs[#logs + 1] = string.format(fmt, ...) end
function IsSmart(o) return type(o) == "table" and o.kind == "smart" end
function IsSquad(o) return type(o) == "table" and o.kind == "squad" and not o.released end
function IsUniqSquad(s) return s.unique == true end
function IsLeaderSquad(s) return s.leader == true end
function alife_object(id) return objects[id] end
MAX_COUNT_ID_SIZE = 65535
local now = 100000
function time_global() return now end
sim_brain = {actor_faction = "csky"}
sim_offline_control = {ocs_power_table = {}, specified_power_add = {}, squads_by_level = {[1] = {}},
  squad_on_update = function() end, calculate_squad_power = function() end}
sim_tables = {registered_squads = {csky = {}, greh = {}}, factions = {}, ignore = {}}
utils = {get_smart_type_name = function(s) return s.smart_type end, debug = function() end}
GetString = function(s) return s end
function RegisterScriptCallback(name, f) callbacks[name] = callbacks[name] or {}; table.insert(callbacks[name], f) end
function SendScriptCallback() end
SIMBOARD = {smarts = board, squads = objects, setup_squad_and_group = function() end}
game_graph = function()
  return {valid_vertex_id = function() return true end,
    vertex = function(_, id) return {level_id = function() return 1 end} end}
end
game_relations = {is_factions_enemies = function(a, b) return a ~= "none" and b ~= "none" and a ~= b end}
game = {get_game_time = function() return {} end}
simulation_objects = {get_sim_obj_registry = function() return {objects = objects} end}
gw_squad_roster = {count = function(s) return s.count end}
sim_smart = {already_captured_smarts = {}}
axr_companions = {companion_squads = {}}
gm_actor_hunter = {isHuntersSquad = function() return false end, hunters_squads = {}}
local combat_at, gathering, cancelled = {}, {}, {}
gw_squad_combat = {
  last_combat_at = function(s) return combat_at[s.id] or 0 end,
  gathering = function(s) return gathering[s.id] == true end,
  cancel_sector_watch = function(s) cancelled[s.id] = (cancelled[s.id] or 0) + 1 end}
local reports = {}
gw_squad_reports = {order = function(s, t) reports[#reports + 1] = {s.id, t.id} end}
function class(name) return function() _G[name]={} end end
cse_alife_online_offline_group={}
clsid={smart_terrain="smart"}
function IsSurvivalMode() return false end
local settings = {}
ini_file = function()
  return {section_for_each=function() end, r_bool_ex = function(_, _, key, default) if settings[key] ~= nil then return settings[key] end return default end,
    r_float_ex = function(_, _, key) return settings[key] end}
end
local vec = {}; vec.__index = vec
function vec:distance_to_sqr(o) local dx, dz = self.x - o.x, self.z - o.z; return dx * dx + dz * dz end
function vec:distance_to(o) return math.sqrt(self:distance_to_sqr(o)) end
local function at(x, z) return setmetatable({x = x, y = 0, z = z or 0}, vec) end

local function loadscript(path)
  local env = setmetatable({}, {__index = _G})
  local fn = assert(loadfile(path)); setfenv(fn, env); fn(); return env
end
sim_squad_scripted = {sim_squad_scripted = {}}
sim_squad = loadscript(assert(arg[2]))
gw_squad_hunt = loadscript(base .. "gw_squad_hunt.script")
gw_squad_hunt.on_game_start()

local serial = 100
local function point(x, owner, props)
  serial = serial + 1
  local p = {kind = "smart", id = serial, owning_faction = owner or "none", position = at(x), m_game_vertex_id = serial,
    arrive_dist = 26, npc_info = {}, props = props or {}, smart_type = "point"}
  function p:name() return "point_" .. self.id end
  function p:am_i_reached(squad) return squad.position:distance_to_sqr(self.position) <= self.arrive_dist ^ 2 end
  function p:on_after_reach(squad) squad.current_target_id = self.id end
  function p:on_reach_target(squad)
    for _, b in pairs(board) do b.squads[squad.id] = nil end
    board[self.id].squads[squad.id] = squad; squad.smart_id = self.id
  end
  objects[p.id] = p; board[p.id] = {squads = {}, smrt = p}
  return p
end
local function squad(faction, x, target, action, count)
  serial = serial + 10
  local s = {kind = "squad", id = serial, faction = faction, position = at(x), m_game_vertex_id = serial, online = true,
    registered_in_simultaion = true, current_action = action or 0, count = count or 5, scripted_target = "",
    smart_id = target and target.id, current_target_id = target and target.id, assigned_target_id = target and target.id,
    members = {serial + 1, serial + 2}}
  function s:name() return faction .. "_sim_squad_advanced" .. self.id end
  function s:section_name() return faction .. "_sim_squad_advanced" end
  function s:get_squad_community() return self.faction end
  function s:npc_count() return self.count end
  function s:commander_id() return self.members[1] end
  function s:squad_members()
    local i = 0
    return function() i = i + 1; if self.members[i] then return {id = self.members[i]} end end
  end
  function s:assign_smart() end
  function s:reset_follow_logic() sim_squad.followers[self.id] = nil; self.follow_reset = (self.follow_reset or 0) + 1 end
  function s:setRandomTarget() self.random_target = true end
  -- a squad as a target: the follower leaves its point (sim_squad_scripted:on_reach_target)
  function s:on_reach_target(other)
    for _, b in pairs(board) do b.squads[other.id] = nil end
    other.smart_id = nil
    sim_squad.followers[other.id] = self.id
  end
  objects[s.id] = s; sim_offline_control.squads_by_level[1][s.id] = true
  sim_tables.registered_squads[faction][s.id] = {}
  if target then board[target.id].squads[s.id] = s end
  return s
end
local function logged(needle)
  for _, line in ipairs(logs) do if line:find(needle, 1, true) then return true end end
  return false
end
local function tick(s, ms) now = now + (ms or 3100); gw_squad_hunt.update(s); if not s.released then sim_squad.squad_update(s) end end
local passed = 0
local failures=0
local function case(name, fn) local ok,err=pcall(fn); if ok then passed=passed+1; print("PASS "..name) else failures=failures+1; print("FAIL "..name..": "..tostring(err)) end end



-- Load real sim_squad_scripted, including its actual two update methods.
assert(loadfile(assert(arg[3])))()
local scripted=sim_squad_scripted
local live=true
sim_smart.hostile_squad_at_point=function() return live end
local function setup(owner)
 local p=point(0,owner);function p:clsid() return 'smart' end;function p:target_precondition() return true end
 local s=squad('csky',0,p,0);return s,p
end
local fails=0
local function test(name,fn) local ok,err=pcall(fn);if ok then print('PASS '..name) else fails=fails+1;print('FAIL '..name..': '..tostring(err)) end end
for _,method in ipairs({'specific_update','generic_update'}) do
 test(method..' blocks hostile then contested until no enemies',function()
  local s,p=setup('greh');live=true
  local function update() if method=='specific_update' then scripted.specific_update(s,p.id) else scripted.generic_update(s) end end
  update();assert(s.current_action==0,'enemy-owned target treated as reached')
  p.owning_faction='none';update();assert(s.current_action==0,'neutral contested target treated as reached')
  p.owning_faction='csky';update();assert(s.current_action==0,'friendly contested target treated as reached')
  live=false;now=now+1001;update();assert(s.current_action==1,'failed to arrive after enemies gone')
 end)
 test(method..' permits friendly settled or empty arrival',function()
  local s,p=setup('csky');live=true;p.npc_info[s.members[1]]={job={}};s.gw_order_target=p.id
  if method=='specific_update' then scripted.specific_update(s,p.id) else scripted.generic_update(s) end
  assert(s.current_action==1,'defender should remain settled')
 end)
end
for _,method in ipairs({'specific_update','generic_update'}) do
 test(method..' preserves unique and companion squads',function()
  for _,kind in ipairs({'unique','companion'}) do
   local s,p=setup('greh'); live=true
   if kind=='unique' then s.unique=true else axr_companions.companion_squads[s.id]=true end
   if method=='specific_update' then scripted.specific_update(s,p.id) else scripted.generic_update(s) end
   assert(s.current_action==1,kind..' should use ordinary reach')
  end
 end)
end
for _,method in ipairs({'specific_update','generic_update'}) do
 test(method..' preserves non-smart targets',function()
  local s,p=setup('greh');p.kind='squad';live=true
  if method=='specific_update' then scripted.specific_update(s,p.id) else scripted.generic_update(s) end
  assert(s.current_action==1,'non-smart target should use its own reach rule')
 end)
end
os.exit(fails==0 and 0 or 1)

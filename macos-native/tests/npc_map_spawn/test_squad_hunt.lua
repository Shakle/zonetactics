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
local settings = {}
ini_file = function()
  return {r_bool_ex = function(_, _, key, default) if settings[key] ~= nil then return settings[key] end return default end,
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
sim_squad = loadscript(base .. "sim_squad.script")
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
local function case(name, fn) fn(); passed = passed + 1; print("ok   " .. name) end

case("a squad whose men hold jobs at the point has arrived (after a load or a repeated order)", function()
  local p = point(0, "none")
  local s = squad("csky", 70, p, 0) -- the commander stands on a post 70 m from the centre
  sim_squad.squad_update(s)
  assert(s.current_action == 0, "far from the centre and nobody registered: still on the way")
  p.npc_info[s.members[2]] = {job = {section = "logic@post"}}
  assert(sim_squad.holds_post(s, p))
  sim_squad.squad_update(s)
  assert(s.current_action == 1, "men on jobs: arrived")
  -- a hostile owner still blocks the arrival
  local q = point(500, "greh")
  local t = squad("csky", 570, q, 0)
  q.npc_info[t.members[1]] = {job = {section = "logic@post"}}
  sim_squad.squad_update(t)
  assert(t.current_action == 0, "a hostile point is not 'arrived' at")
end)

case("attackers at a hostile point go for its surviving garrison and return when it is destroyed", function()
  local p = point(1000, "greh")
  local own = squad("csky", 1020, p, 0)
  own.gw_order_target = p.id -- the player's order
  local garrison = squad("greh", 1075, p, 1, 2) -- two men on posts 75 m from the centre
  combat_at[own.id] = now -- the fight has just ended
  tick(own)
  assert(not gw_squad_hunt.active(own.id), "not within the quiet time")
  tick(own, 10000)
  assert(gw_squad_hunt.active(own.id) and own.assigned_target_id == garrison.id, "targets the garrison squad")
  assert(not gw_squad_hunt.defense_point(own), "an attacking hunt is not a home defense")
  assert(cancelled[own.id] == 1 and logged("goes for greh_sim_squad_advanced" .. garrison.id))
  assert(sim_squad.followers[own.id] == garrison.id and own.gw_order_target == p.id,
    "a temporary hunt keeps the original order")
  -- the garrison dies: back to the point with the player's order, before squad_update picks a random target
  garrison.count = 0
  tick(own)
  assert(not gw_squad_hunt.active(own.id) and own.assigned_target_id == p.id and own.current_action == 0)
  assert(own.gw_order_target == p.id and not own.random_target, "the player's order is restored")
  assert(logged("enemy squad destroyed"))
end)

case("no hunt while gathering, far from the point, at a base, or for a squad that only passes by", function()
  local p = point(2000, "greh")
  local own = squad("csky", 2030, p, 0)
  local garrison = squad("greh", 2060, p, 1, 3)
  gathering[own.id] = true
  tick(own, 20000); assert(not gw_squad_hunt.active(own.id), "gathering")
  gathering[own.id] = nil
  own.position = at(2090)
  tick(own, 20000); assert(not gw_squad_hunt.active(own.id), "90 m from the point")
  own.position = at(2030)
  p.props = {base = 1}
  tick(own, 20000); assert(not gw_squad_hunt.active(own.id), "a base is cleared building by building")
  p.props = {}
  -- an enemy squad marching to the same point, 100 m from it, is not the garrison
  garrison.current_action = 0; garrison.position = at(2100)
  tick(own, 20000); assert(not gw_squad_hunt.active(own.id), "an approaching squad is met by the normal fight")
  garrison.position = at(2040)
  tick(own, 20000); assert(gw_squad_hunt.active(own.id), "an enemy squad right at the point")
end)

case("one squad per lone survivor; a second squad joins against a bigger one", function()
  local p = point(3000, "greh")
  local first, second = squad("csky", 3020, p, 0), squad("csky", 3025, p, 0)
  local garrison = squad("greh", 3050, p, 1, 1)
  tick(first, 20000); tick(second, 20000)
  assert(gw_squad_hunt.active(first.id) and not gw_squad_hunt.active(second.id), "a lone survivor needs one squad")
  garrison.count = 4
  tick(second, 20000)
  assert(gw_squad_hunt.active(second.id), "four defenders: two squads")
end)

case("the hunt ends without contact and the same enemy is left alone for a while; a new order cancels it", function()
  local p = point(4000, "greh")
  local own = squad("csky", 4020, p, 0)
  local garrison = squad("greh", 4100, p, 1, 2)
  tick(own, 20000); assert(gw_squad_hunt.active(own.id))
  tick(own, 60000); assert(gw_squad_hunt.active(own.id), "still within the time limit")
  combat_at[own.id] = now + 60000
  tick(own, 70000); assert(gw_squad_hunt.active(own.id), "a fight is going on: no time-out")
  tick(own, 20000)
  assert(not gw_squad_hunt.active(own.id) and own.assigned_target_id == p.id and logged("no contact"))
  tick(own, 20000); assert(not gw_squad_hunt.active(own.id), "blocked for the retry time")
  tick(own, 60000); assert(gw_squad_hunt.active(own.id), "tries again later")
  -- the player sends the squad elsewhere
  local other = point(4500, "none")
  sim_squad.set_target(own, other.id, true)
  tick(own)
  assert(not gw_squad_hunt.active(own.id) and own.assigned_target_id == other.id, "the new order stands")
end)

case("a garrison goes out only for remnants near the centre and only when another squad stays", function()
  local p = point(5000, "csky")
  local own = squad("csky", 5005, p, 1)
  local enemy = squad("greh", 5040, nil, 0, 1)
  tick(own, 20000); assert(not gw_squad_hunt.active(own.id), "the only squad of the point stays")
  local mate = squad("csky", 5010, p, 1)
  tick(own, 20000); assert(gw_squad_hunt.active(own.id) and logged(", garrison"), "another squad holds the point")
  assert(gw_squad_hunt.defense_point(own) == p, "active garrison hunt retains its actual home")
  local saved = {}; for _, f in ipairs(callbacks.save_state) do f(saved) end
  for _, f in ipairs(callbacks.load_state) do f(saved) end
  assert(gw_squad_hunt.defense_point(own) == p, "garrison home survives save/load")
  local assigned = own.assigned_target_id; own.assigned_target_id = 123456
  assert(not gw_squad_hunt.defense_point(own), "a new assigned task invalidates the old home immediately")
  own.assigned_target_id = assigned
  local current = own.current_target_id; own.current_target_id = 123456
  assert(not gw_squad_hunt.defense_point(own), "a changed current task invalidates the old home immediately")
  own.current_target_id = current
  p.owning_faction = 'greh'
  assert(not gw_squad_hunt.defense_point(own), "captured home invalidates defensive context")
  p.owning_faction = 'csky'
  tick(mate, 20000); assert(not gw_squad_hunt.active(mate.id), "the last squad on the point stays")
  enemy.count = 0
  tick(own)
  assert(own.assigned_target_id == p.id and own.smart_id == p.id and own.current_action == 1, "back on its point at once")
  -- a full enemy squad gathering nearby is not hunted by the garrison
  local q = point(6000, "csky")
  local a, b = squad("csky", 6005, q, 1), squad("csky", 6010, q, 1)
  squad("greh", 6050, nil, 0, 5)
  tick(a, 20000); tick(b, 20000)
  assert(not gw_squad_hunt.active(a.id) and not gw_squad_hunt.active(b.id), "the garrison does not go out to meet an attack")
end)

case("garrison stops hunting when remnants leave the point even during a fight", function()
  local p = point(8000, "csky")
  local own, mate = squad("csky", 8005, p, 1), squad("csky", 8010, p, 1)
  local enemy = squad("greh", 8050, nil, 0, 1)
  tick(own, 20000); assert(gw_squad_hunt.active(own.id), "garrison starts within its sector")
  enemy.position = at(8061); combat_at[own.id] = now
  tick(own, 1000)
  assert(not gw_squad_hunt.active(own.id) and own.assigned_target_id == p.id,
    "the target crossing 60 m ends the garrison pursuit despite fresh contact")
end)

case("attacking a foreign garrison retains its wider pursuit", function()
  local p = point(9000, "greh")
  local own = squad("csky", 9020, p, 0)
  local enemy = squad("greh", 9050, p, 1, 1)
  tick(own, 20000); assert(gw_squad_hunt.active(own.id))
  enemy.position = at(9160); combat_at[own.id] = now
  tick(own, 1000); assert(gw_squad_hunt.active(own.id), "attack keeps the wider limit")
  enemy.position = at(9181); tick(own, 1000)
  assert(not gw_squad_hunt.active(own.id) and own.assigned_target_id == p.id, "attack ends beyond its own limit")
end)

case("the switch turns it off", function()
  settings.hunt_remnants = false
  local off = loadscript(base .. "gw_squad_hunt.script")
  local p = point(7000, "greh")
  local own = squad("csky", 7020, p, 0)
  squad("greh", 7050, p, 1, 2)
  now = now + 30000; off.update(own)
  assert(not off.active(own.id) and own.assigned_target_id == p.id)
  settings.hunt_remnants = nil
end)

print(passed .. " cases passed")

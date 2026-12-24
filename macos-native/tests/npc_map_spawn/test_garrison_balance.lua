-- Garrisons above the squad limit of their point (2026-11-14). Runs the real gw_garrison_balance.script against the
-- real limits and squad counting of sim_smart.script.
-- The player's words: "на маленькой точке с десяток отрядов ... пусть расселяются, а при уходе с локации лишние
-- исчезают".
local scripts = assert(arg[1], 'scripts directory')
gw_squad_reports = {gather = function() end, attack = function() end, order = function() end,
  captured = function() return false end, status = function() return nil end}
gw_squad_roster = {count = function(s) return s:npc_count() end,
  departing = function(s, p) local t = s.assigned_target_id; return type(t) == 'number' and t >= 0 and t < 65535 and t ~= p.id end}
GetString = function(s) return s end
gw_location_pack_data = {uniqueSmarts = {}}; smart_terrain = {se_smart_terrain = {}}
MAX_COUNT_ID_SIZE = 65535
local logs = {}
printf = function(fmt, ...) local a = {...}; logs[#logs + 1] = (fmt:gsub('%%s', function() return tostring(table.remove(a, 1)) end)) end
local vec = {}; vec.__index = vec
function vec:set(x, y, z) self.x, self.y, self.z = x, y, z; return self end
function vec:distance_to_sqr(o) local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z; return dx * dx + dy * dy + dz * dz end
vector = function() return setmetatable({x = 0, y = 0, z = 0}, vec) end
local function pos(x) return vector():set(x, 0, 0) end
local objects, board = {}, {}
SIMBOARD = {smarts = board}
sim_levels = {level_information = {}}
sim_tables = {level_offsets = {}, ignore = {}}
game_graph = function()
  return {valid_vertex_id = function() return true end,
    vertex = function(_, id) return {level_id = function() return objects[id] and objects[id].level or 1 end} end}
end
game_relations = {is_factions_enemies = function(a, b) return a ~= b end}
local now, actor_level = 0, 1
function time_global() return now end
game = {get_game_time = function() return {diffSec = function() return 0 end} end, time = function() return 0 end}
level = {get_time_hours = function() return 12 end}
alife = function() return {level_id = function() return actor_level end, has_enough_ids = function() return true end} end
alife_object = function(id) return objects[id] end
axr_main = {config = {r_value = function(_, _, _, _, default) return default end}}
IsSmart = function(o) return type(o) == 'table' and o.is_smart == true end
IsSquad = function(s) return type(s) == 'table' and s.valid == true end
IsUniqSquad = function(s) return s.unique == true end
IsLeaderSquad = function(s) return s.leader == true end
utils = {get_smart_type_name = function(s) return s.kind end, resolve_board_squad = function(t, id) return objects[id] end,
  debug = function() end, debug_stack = function() end}
sim_brain = {actor_faction = 'csky', sort_priority_table = function(t) return t end}
sim_factions = {faction_information = {}}
axr_companions = {companion_squads = {}}
gm_actor_hunter = {isHuntersSquad = function(s) return s.hunter == true end}
-- packed garrisons: plain lists per smart, the same calls as sim_garrison_pack
local meta = {}
sim_garrison_pack = {
  get_meta_entries = function(id) meta[id] = meta[id] or {}; return meta[id] end,
  is_combat_meta_entry = function(e) return not e.section:find('trader', 1, true) end,
  insert_meta_entry = function(smart, e) local m = sim_garrison_pack.get_meta_entries(smart.id); m[#m + 1] = e; return true end,
  remove_meta_entry = function(smart, i) return table.remove(sim_garrison_pack.get_meta_entries(smart.id), i) end}
local removed, combat_at = {}, {}
gw_squad_combat = {last_combat_at = function(s) return combat_at[s.id] and now - 5000 or 0 end}
sim_squad = {followers = {},
  set_target = function(s, target_id)
    if s.immovable then return nil end
    for _, b in pairs(board) do b.squads[s.id] = nil end
    board[target_id].squads[s.id] = true
    s.current_action, s.current_target_id, s.assigned_target_id, s.scripted_target = 0, target_id, target_id, ''
    s.smart_id = target_id
    return true
  end,
  remove_squad = function(s, why)
    for _, b in pairs(board) do b.squads[s.id] = nil end
    objects[s.id] = nil; s.valid = false; removed[#removed + 1] = s.id
  end}
do
  local f = assert(io.open(scripts .. '/sim_smart.script')); local source = f:read('*a'); f:close()
  assert(loadstring(source))()
end
sim_smart = _G
ini_file = function() return {r_bool_ex = function(_, _, _, d) return d end, r_float_ex = function() return nil end} end
local balance = setmetatable({}, {__index = _G})
setfenv(assert(loadfile(scripts .. '/gw_garrison_balance.script')), balance)()

local serial = 100
local function point(kind, x, owner, lvl)
  serial = serial + 1
  local p = {id = serial, is_smart = true, kind = kind, owning_faction = owner or 'csky', position = pos(x), m_game_vertex_id = serial,
    level = lvl or 1, level_id = lvl or 1, props = {}}
  function p:name() return kind .. '_' .. self.id end
  objects[p.id] = p; board[p.id] = {squads = {}, smrt = p}
  local info = sim_levels.level_information[p.level] or {smarts = {}}
  sim_levels.level_information[p.level] = info
  info.smarts[#info.smarts + 1] = p.id
  return p
end
local function squad(p, n, opts)
  serial = serial + 1; opts = opts or {}
  local s = {id = serial, valid = true, n = n or 5, faction = opts.faction or p.owning_faction, current_action = opts.action or 1,
    registered_in_simultaion = true, smart_id = p.id, current_target_id = p.id, assigned_target_id = p.id,
    unique = opts.unique, leader = opts.leader, hunter = opts.hunter, section = opts.section, scripted_target = opts.scripted}
  function s:get_squad_community() return self.faction end
  function s:npc_count() return self.n end
  function s:section_name() return self.section or (self.faction .. '_sim_squad_novadvan') end
  objects[s.id] = s; board[p.id].squads[s.id] = true
  return s
end
local function packed(p, n, faction, section)
  for _ = 1, n do
    sim_garrison_pack.insert_meta_entry(p, {section = section or ((faction or p.owning_faction) .. '_sim_squad_novadvan'),
      faction = faction or p.owning_faction, npc_count = 5, power = 25})
  end
end
local function here(p, faction) return get_squad_count_without_unique(p, faction or p.owning_faction) end
local function coming(p, faction) return squads_on_the_way(p, faction or p.owning_faction) end
local function arrive(p) for id in pairs(board[p.id].squads) do objects[id].current_action = 1 end end
local function pass(p, seconds) for _ = 1, seconds / 20 do now = now + 20000; balance.update(p) end end
local cases = 0
local function case(name, fn)
  for k in pairs(objects) do objects[k] = nil end
  for k in pairs(board) do board[k] = nil end
  for k in pairs(meta) do meta[k] = nil end
  sim_levels.level_information = {}; removed, combat_at, logs = {}, {}, {}
  axr_companions.companion_squads = {}; sim_squad.followers = {}; actor_level = 1; now = now + 10000000
  fn(); cases = cases + 1; print('PASS ' .. name)
end

case('on the player\'s level a crowd at a small point spreads to own points with room', function()
  local small = point('territory', 0); local base = point('base', 100); local far = point('camp', 400)
  for _ = 1, 10 do squad(small) end
  squad(base); squad(base)
  pass(small, 280)
  assert(here(small) == 10 and #removed == 0, 'five minutes of grace: a strike group may be gathered and sent on')
  pass(small, 40)
  assert(here(small) == 9 and coming(base) == 1, 'then the first squad leaves for the nearest point with room')
  pass(small, 200); arrive(base); arrive(far)
  print(string.format('  after 520 s: %d at the small point, %d at the base, %d at the camp, %d dismissed',
    here(small), here(base), here(far), #removed))
  assert(here(base) == 5, 'the base is filled to its limit of five, not above it')
  assert(here(far) == 4 and here(small) == 3, 'the rest go to the next point with room, one squad per check')
  pass(small, 600); arrive(far)
  assert(here(small) == 3 and here(far) == 4 and here(base) == 5 and #removed == 0,
    'every point is full: the last surplus squad stays and nobody is dismissed while the player is here')
end)

case('squads that just fought, service and special squads are left alone', function()
  local small = point('territory', 0); local base = point('base', 100)
  local a, b = squad(small), squad(small)
  local fresh = squad(small, 3)
  squad(small, 1, {unique = true}); squad(small, 5, {leader = true}); squad(small, 5, {hunter = true})
  squad(small, 2, {section = 'csky_sim_squad_trader'})
  local bought = squad(small); axr_companions.companion_squads[bought.id] = bought
  squad(small, 5, {action = 0})
  combat_at[fresh.id] = true -- its last shot was five seconds ago, all the time
  pass(small, 400)
  assert(coming(base) == 0, 'a squad out of a fight keeps its place until a quiet minute has passed')
  combat_at[fresh.id] = nil
  pass(small, 40)
  assert(fresh.current_target_id == base.id, 'the weakest regular squad is the one that leaves')
  pass(small, 600); arrive(base)
  local moved = 0
  for id in pairs(board[base.id].squads) do moved = moved + 1 end
  assert(moved == 1, 'one regular squad above the limit of two leaves; the leader, the hunters, the trader and the bought squad ' ..
    'neither leave nor count against the garrison: ' .. moved)
  assert(a.current_target_id == small.id and b.current_target_id == small.id, 'the two strongest and oldest squads stay')
end)

case('on a level without the player the surplus is moved as a record or disappears', function()
  local small = point('territory', 0, 'csky', 2); local base = point('base', 100, 'csky', 2)
  local lair = point('lair', 300, 'csky', 2)
  packed(small, 9); packed(base, 3); packed(small, 1, 'csky', 'csky_sim_squad_trader')
  balance.update(small)
  print(string.format('  small point %d, base %d, lair %d packed squads; log: %s', here(small), here(base), here(lair), tostring(logs[#logs])))
  assert(here(small) == 2 and here(base) == 5 and here(lair) == 1, 'limits of the three points are filled')
  assert(#meta[small.id] == 3, 'the packed trader of the point is not a combat squad and stays')
  assert(logs[#logs]:find('3 moved', 1, true) and logs[#logs]:find('4 dismissed', 1, true), logs[#logs])
  -- a live squad that could not be packed is sent on or removed the same way
  local stuck1, stuck2 = squad(small), squad(small)
  lair.kind = 'camp'
  now = now + 30000; balance.update(small)
  assert(#removed == 0 and coming(lair) == 2, 'room appeared at the camp: both walk there')
  local stuck3 = squad(small)
  arrive(lair); now = now + 30000; balance.update(small)
  assert(coming(lair) == 1, 'the camp takes one more')
  local stuck4 = squad(small)
  arrive(lair); now = now + 30000; balance.update(small)
  assert(#removed == 1 and removed[1] == stuck4.id, 'no room left on the level: the squad is dismissed')
  assert(stuck1.valid and stuck2.valid and stuck3.valid)
end)

case('leaving a level trims every point of that level at once and no other level', function()
  local a = point('territory', 0); local b = point('point', 50); local base = point('base', 100)
  local other = point('territory', 0, 'csky', 2)
  packed(a, 6); packed(b, 5); packed(base, 5); packed(other, 7)
  local moved, dropped = balance.level_left(1)
  assert(here(a) == 2 and here(b) == 2 and here(base) == 5, 'every point of the level is at its limit')
  assert(moved == 0 and dropped == 7, 'nothing had room: seven squads disappear - ' .. moved .. ' / ' .. dropped)
  assert(here(other) == 7, 'the other level is not touched by leaving this one')
  assert(logs[#logs]:find('level 1 left', 1, true), logs[#logs])
end)

case('only the owner\'s garrison is counted; points within the limit and ownerless points are untouched', function()
  local camp = point('camp', 0); local wild = point('territory', 50, 'none'); local enemy = point('territory', 80, 'renegate', 2)
  for _ = 1, 4 do squad(camp) end
  for _ = 1, 6 do squad(camp, 5, {faction = 'renegate'}) end
  for _ = 1, 5 do squad(wild) end
  packed(enemy, 5, 'renegate')
  pass(camp, 900); pass(wild, 900)
  assert(here(camp) == 4 and #removed == 0, 'four own squads at a camp are its limit; the attackers are not its garrison')
  local count = 0
  for _ in pairs(board[wild.id].squads) do count = count + 1 end
  assert(count == 5, 'a point without an owner has no garrison to balance')
  balance.update(enemy)
  assert(here(enemy, 'renegate') == 2, 'other factions keep to the same limits when the player is away')
end)

print('ALL GARRISON BALANCE CHECKS PASSED (' .. cases .. ' cases)')

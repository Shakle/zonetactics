-- Regression test for sim_squad.set_target AI order dirty tracking in tick_active_orders.
-- Reproduces bug where online AI orders (player_order=false, source~="remnants") set
-- squad.gw_order_dirty = true without calling track_squad(squad), so tick_active_orders
-- never processes them and leaves gw_order_dirty stuck true.
--
-- Usage:
--   SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/test_r29_ai_order_dirty_tracking.lua < /dev/null

local Vec = {}
Vec.__index = Vec
local function V(x, y, z) return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, Vec) end
function Vec:distance_to_sqr(o)
  local dx, dy, dz = self.x - (o.x or 0), self.y - (o.y or 0), self.z - (o.z or 0)
  return dx * dx + dy * dy + dz * dz
end
function Vec:distance_to(o) return math.sqrt(self:distance_to_sqr(o)) end

local now = 50000
local objects, callbacks = {}, {}
local next_id = 6000
local enemies = { ["csky>monolith"] = true, ["monolith>csky"] = true }

local squad_mt = {}
squad_mt.__index = squad_mt
function squad_mt:name() return self._name end
function squad_mt:section_name() return "csky_sim_squad_veteran" end
function squad_mt:get_squad_community() return self.faction end
function squad_mt:npc_count() return #self.members end
function squad_mt:squad_members()
  local i = 0
  return function() i = i + 1; local m = self.members[i]; return m and { id = m, object = objects[m] } end
end
function squad_mt:update() self._updates = (self._updates or 0) + 1 end
function squad_mt:on_reach_target() end

local env
local function spawn_squad(faction, online, smart_id)
  next_id = next_id + 1
  local id = next_id
  local sq = setmetatable({
    id = id, is_squad = true, faction = faction, player_id = faction,
    _name = faction .. "_squad_" .. id,
    position = V(0, 0, 0), online = online == true,
    registered_in_simultaion = true,
    m_game_vertex_id = 101, current_level_id = 1,
    current_action = 1, smart_id = smart_id,
    current_target_id = smart_id, assigned_target_id = smart_id, latest_target_id = smart_id,
    members = {},
  }, squad_mt)
  for _ = 1, 3 do
    next_id = next_id + 1
    sq.members[#sq.members + 1] = next_id
    objects[next_id] = { id = next_id }
  end
  objects[id] = sq
  env.SIMBOARD.squads[id] = sq
  return sq
end

local function make_smart(name, x, owner)
  next_id = next_id + 1
  local id = next_id
  local s = {
    id = id, is_smart = true, _name = name, owning_faction = owner or "none",
    position = V(x, 0, 0), m_game_vertex_id = 101, is_on_actor_level = true,
    arrive_dist = 50, props = {}, npc_info = {},
    name = function(self) return self._name end,
    on_reach_target = function(self, sq) sq.smart_id = self.id end,
    am_i_reached = function(self, sq) return sq.position:distance_to_sqr(self.position) <= 2500 end,
  }
  objects[id] = s
  env.SIMBOARD.smarts[id] = { smrt = s, squads = {} }
  return s
end

env = {
  _VERSION = _VERSION,
  assert = assert, error = error, ipairs = ipairs, pairs = pairs, next = next,
  tonumber = tonumber, tostring = tostring, type = type, pcall = pcall,
  setmetatable = setmetatable, getmetatable = getmetatable, rawget = rawget, rawset = rawset, rawequal = rawequal,
  math = math, string = string, table = table, debug = debug,
  MAX_COUNT_ID_SIZE = 65535, MAX_U32_TYPE_SIZE = 4294967295,
  GetString = function(s) return s end,
  time_global = function() return now end,
  printf = function() end,
  vector = function() return V(0, 0, 0) end,
  IsSquad = function(o) return type(o) == "table" and o.is_squad == true and not o.__gw_released end,
  IsSmart = function(o) return type(o) == "table" and o.is_smart == true end,
  IsLeaderSquad = function() return false end,
  IsUniqSquad = function() return false end,
  alife_object = function(id) return objects[id] end,
  alife = function() return { level_id = function() return 1 end, has_enough_ids = function() return true end, actor = function() return { position = V(0,0,0), m_game_vertex_id = 101 } end } end,
  game_graph = function() return { valid_vertex_id = function() return true end, vertex = function() return { level_id = function() return 1 end } end } end,
  game_relations = {
    get_factions_community = function(a, b) return enemies[a .. ">" .. b] and -4000 or 0 end,
    is_factions_enemies = function(a, b) return enemies[a .. ">" .. b] == true end,
    is_factions_friends = function(a, b) return a == b end,
  },
  game = { get_game_time = function() return {} end },
  db = { storage = {}, actor = { position = function() return V(0,0,0) end } },
  SIMBOARD = { smarts = {}, smarts_by_names = {}, squads = {}, setup_squad_and_group = function() end },
  simulation_objects = { get_sim_obj_registry = function() return { objects = objects } end },
  sim_tables = { registered_squads = {}, squads_power_by_rank = {}, factions = {}, ignore = {} },
  sim_brain = { actor_faction = "csky" },
  sim_smart = { already_captured_smarts = {} },
  sim_squad_scripted = { sim_squad_scripted = {} },
  sim_offline_to_online = { under_attack_news = function() end, under_attack_smart_news = function() end, mutant_spawn_news = function() end, target_news = function() end },
  sim_garrison_pack = { get_meta_smart_ids_on_level = function() return {} end, get_meta_entries = function() return {} end },
  axr_main = { config = { r_value = function(_, _, _, _, def) return def end }, alife = { r_value = function(_, _, _, _, def) return def end } },
  axr_companions = { companion_squads = {} },
  gm_actor_hunter = { isHuntersSquad = function() return false end, hunters_squads = {} },
  gw_squad_combat = { cancel_sector_watch = function() end, last_combat_at = function() return 0 end },
  gw_squad_reports = { order = function() end },
  gw_squad_roster = { count = function(s) return #s.members end },
  ui_mm_faction_editor = { GetFactionLeaderBoost = function() return 0 end, GetFactionBoost = function() return 0 end, GetLeaderName = function() return "nobody" end },
  utils = { round = function(v) return math.floor(v + 0.5) end, debug = function() end },
  system_ini = function() return { section_exist = function() return false end } end,
  ini_file = function() return { r_bool_ex = function(_, _, _, d) return d end } end,
  cse_alife_online_offline_group = { update = function() end },
  RegisterScriptCallback = function(cb, fn) callbacks[cb] = callbacks[cb] or {}; table.insert(callbacks[cb], fn) end,
  SendScriptCallback = function() end,
}
env._G = env
env.class = function(cname)
  local cls = {}; cls.__index = cls
  setmetatable(cls, { __call = function(t, ...) local o = setmetatable({}, t); if o.__init then o:__init(...) end; return o end })
  getfenv(2)[cname] = cls
  return function() return cls end
end

local function load_mod(name)
  local menv = setmetatable({}, { __index = env })
  local chunk = assert(loadfile("gamedata/scripts/" .. name .. ".script"))
  setfenv(chunk, menv)
  chunk()
  env[name] = menv
  return menv
end

local oc = load_mod("sim_offline_control")
local cm = load_mod("sim_combat_manager")
local S = load_mod("sim_squad")
oc.on_game_start()
S.on_game_start()

local sm_home = make_smart("home", 0, "csky")
local sm_foe = make_smart("foe", 300, "monolith")
local tick = assert(callbacks["actor_on_update"][2], "tick_active_orders callback missing")

local ai_sqs = {}
for i = 1, 12 do
  local sq = spawn_squad("csky", true, sm_home.id)
  assert(S.set_target(sq, sm_foe.id, false, "simulation") == true)
  sq._updates = 0
  ai_sqs[i] = sq
end

now = 51000
tick()
now = 51400
tick()

local updated, dirty = 0, 0
for _, sq in ipairs(ai_sqs) do
  if (sq._updates or 0) > 0 then updated = updated + 1 end
  if sq.gw_order_dirty == true then dirty = dirty + 1 end
end
assert(updated == 12 and dirty == 0,
  string.format("online AI orders must be processed by tick_active_orders (updated=%d/12, still_dirty=%d/12)", updated, dirty))

-- On the subsequent tick, non-assault AI squads without gw_order_target/gw_order_dirty are cleanly untracked.
now = 51800
tick()
print("PASS R29_ai_order_dirty_tracking")

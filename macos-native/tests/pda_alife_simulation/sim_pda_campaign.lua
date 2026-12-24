-- Lightweight time-accelerated PDA & Base Lifecycle Simulation (2026-11-29).
-- Exercises the REAL production scripts together:
--   pda_pda_flagger + sim_squad + smart_terrain + sim_smart + sim_board +
--   gm_find_tardets_for_smarts + sim_garrison_pack + gw_squad_roster +
--   gw_squad_reports + gw_squad_hunt + gw_squad_refill + gw_garrison_balance
-- Usage: luajit macos-native/tests/pda_alife_simulation/sim_pda_campaign.lua gamedata/scripts

local scripts = (arg[1] or "gamedata/scripts"):gsub("/$", "") .. "/"
local configs = scripts:gsub("scripts/$", "") .. "configs/"

-- 1. Localization tables from real Russian XML files --------------------------------------------------------
local strings = {}
for _, xml_name in ipairs({"st_sim.xml", "ui_st_pda_flagger.xml", "st_gw_squad_reports.xml"}) do
  local fh = assert(io.open(configs .. "text/rus/" .. xml_name, "rb"))
  local blob = fh:read("*a")
  fh:close()
  for k, v in blob:gmatch('<string id="([^"]+)">%s*<text>(.-)</text>') do
    strings[k] = v
  end
end
GetString = function(id) return strings[id] or tostring(id) end
strformat = function(fmt, ...)
  local a = {...}
  local i = 0
  return (fmt:gsub("%%[ds]", function(tok)
    i = i + 1
    if tok == "%d" then return tostring(math.floor(tonumber(a[i]) or 0)) end
    return tostring(a[i] or "")
  end))
end
includes = function(val, ...)
  for _, v in ipairs({...}) do if v == val then return true end end
  return false
end

-- 2. Clock, objects, world grid & engine stubs -------------------------------------------------------------
local TG0 = 100000
local clock_sec = 0
local free_ids = 12000
local game_hour = 12
local actor_level = 1
local actor_pos_x, actor_pos_z = 5000, 0
local serial = 2000
local objects, level_smarts, logs, news_feed, spots = {}, {}, {}, {}, {}
local callbacks, mm_opts, alife_opts = {}, {}, {}
local settings = {}
local world_hours = {}

function time_global() return TG0 + clock_sec * 1000 end
game = {
  get_game_time = function()
    local t = clock_sec
    return {
      diffSec = function(_, o) return t - (o and o.t or 0) end,
      t = t,
      get = function() return 2022, 8, 27, game_hour, 0, 0, 0 end,
      load = function(_, data) return {t = tonumber(data) or 0, diffSec = function(_, o) return t - (o and o.t or 0) end} end,
    }
  end,
  time = function() return clock_sec * 1000 end,
  CTime = function() return {t = 0} end,
}

level = {
  get_time_hours = function() return game_hour end,
  get_game_difficulty = function() return 1 end,
  present = function() return true end,
  valid_vertex = function(id) return id ~= nil and id > 0 end,
  vertex_id = function() return 100 end,
  vertex_position = function(id) return (objects[id] and objects[id].position) or vector() end,
  map_set_object_spot = function(id, spot, hint) spots[id] = {spot = spot, hint = hint} end,
  map_add_object_spot = function(id, spot, hint) spots[id] = {spot = spot, hint = hint} end,
  map_change_spot_hint = function(id, spot, hint) if spots[id] then spots[id].hint = hint end end,
  map_remove_object_spot = function(id) spots[id] = nil end,
  map_has_object_spot = function(id, spot) return spots[id] and spots[id].spot == spot and 1 or 0 end,
  map_change_spot_texture = function() end,
  map_change_spot_texture_rect = function() end,
  map_change_spot_size = function() end,
  map_change_spot_color = function() end,
  map_set_spot_hint_provider = function() end,
  object_by_id = function(id) return db.storage[id] and db.storage[id].object end,
}

MAX_COUNT_ID_SIZE = 65535
clsid = {smart_terrain = 101, online_offline_group_s = 102}
DEV_DEBUG = false
IS_SPAWNER_ENABLED = false
alun_utils = {
  findfunction = function() return true end,
  str_explode = function(s) return {s} end,
  execute_script_on_squad = function() end,
}
ui_mm_faction_editor = {
  GetName = function(f)
    local names = {csky = "Чистое Небо", bandit = "Бандиты", stalker = "Одиночки", renegate = "Ренегаты"}
    return names[f] or tostring(f)
  end,
  GetIcon = function() return "ui\\csky" end,
  GetSpotColorR = function() return 255 end,
  GetSpotColorG = function() return 255 end,
  GetSpotColorB = function() return 255 end,
}
function getSenderPdaIcon() return "pda_spot" end
function getSenderSmsIcon(f) return "ui_" .. tostring(f) end
function GetARGB(_, r, g, b) return r + g + b end
function GetCursorPosition() return {x = 0, y = 0} end
function Frect() return {set = function(self) return self end} end
function get_object_story_id() return nil end
function isValidVertex(v) return v ~= nil and v > 0 end
function change_team_squad_group() end
function xr_logic_stub() end
xr_conditions = {surge_started = function() return false end}
xr_logic = {
  parse_condlist = function() return {} end,
  pick_section_from_condlist = function() return "" end,
  configure_schemes = function() end,
  determine_section_to_activate = function() return "logic" end,
  activate_by_section = function() end,
  switch_to_section = function() end,
  initialize_obj = function() end,
}
xrs_kill_wounded = {hostage_list = {}}
xr_combat_ignore = {fighting_with_actor_npcs = {}}
gulag_general = {get_job_precondition = function() end, get_job_prior = function() return 1 end}
surge_manager = {job_in_surge_cover = function() return false end}
axr_companions = {companion_squads = {}, remove_from_actor_squad = function() end}
gm_actor_hunter = {isHuntersSquad = function() return false end, hunters_squads = {}, addToHunters = function() end}
safe_release_manager = {release = function(o) if o then objects[o.id] = nil end end}
gm_faction_leaders_events_after_dead = {sim = {}}
dialogs = {who_is_npc = function(_, n) return n end}
xr_gulag = {get_npc_smart = function() return nil end}
xr_statistic = {inc_smart = function() end}
config_enemyshow = {enemy = true}

function printf(fmt, ...)
  local ok, s = pcall(string.format, fmt, ...)
  logs[#logs + 1] = ok and s or tostring(fmt)
end

function class(name)
  local cls = {}
  cls.__index = cls
  setmetatable(cls, {
    __call = function(_, ...)
      local obj = setmetatable({}, cls)
      if obj.__init then obj:__init(...) end
      return obj
    end
  })
  _G[name] = cls
  return function(base)
    if base then setmetatable(cls, {__index = base, __call = getmetatable(cls).__call}) end
    return cls
  end
end
cse_alife_smart_zone = {}
function cse_alife_smart_zone:STATE_Write() end
function cse_alife_smart_zone:register_npc() end
function cse_alife_smart_zone:unregister_npc() end
cse_alife_online_offline_group = {}
function cse_alife_online_offline_group:update() end
function cse_alife_online_offline_group:switch_offline() end
function cse_alife_online_offline_group:switch_online() end
function cse_alife_online_offline_group:STATE_Write() end
function cse_alife_online_offline_group:STATE_Read() end
function cse_alife_online_offline_group:on_register() end
function cse_alife_online_offline_group:on_unregister() end
function cse_alife_online_offline_group:can_switch_offline() return true end
function cse_alife_online_offline_group:can_switch_online() return true end
function cse_alife_online_offline_group:add_location_type() end
function cse_alife_online_offline_group:clear_location_types() end

local vec = {}
vec.__index = vec
function vec:set(a, b, c)
  if type(a) == "table" then self.x, self.y, self.z = a.x, a.y, a.z else self.x, self.y, self.z = a or 0, b or 0, c or 0 end
  return self
end
function vec:distance_to_sqr(o)
  if type(o) ~= "table" then error("distance_to_sqr got " .. type(o) .. ": " .. debug.traceback("", 2), 2) end
  local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z
  return dx * dx + dy * dy + dz * dz
end
function vec:distance_to(o) return math.sqrt(self:distance_to_sqr(o)) end
function vector() return setmetatable({x = 0, y = 0, z = 0}, vec) end
local function at(x, z) return vector():set(x or 0, 0, z or 0) end

function empty_table(t)
  if type(t) ~= "table" then return {} end
  for k in pairs(t) do t[k] = nil end
  return t
end

function RegisterScriptCallback(name, fn)
  callbacks[name] = callbacks[name] or {}
  table.insert(callbacks[name], fn)
end
function SendScriptCallback(name, ...)
  for _, fn in ipairs(callbacks[name] or {}) do fn(...) end
end

local popup_items = {}
ui_dyn_msg_box = {
  context_menu = function(_, _, items)
    popup_items = {}
    for i, it in ipairs(items or {}) do popup_items[i] = it end
    return popup_items
  end
}

local faction_limits = {
  csky_sim_squad_novice = 5, csky_sim_squad_advanced = 5, csky_sim_squad_advanvet = 5, csky_sim_squad_master = 5,
  bandit_sim_squad_novice = 4, bandit_sim_squad_novadvan = 4, stalker_sim_squad_advanced = 4,
}
function system_ini()
  return {
    r_string_ex = function(_, sec, key)
      if key == "npc_random" then
        return "sim_default_csky_1"
      elseif key == "faction" then
        return sec:match("^(.-)_sim_squad_") or "csky"
      end
      return nil
    end,
    r_float_ex = function() return nil end,
    r_bool_ex = function(_, _, _, d) return d end,
    section_exist = function() return true end,
    r_string = function(_, sec, key)
      if key == "npc_in_squad" then return tostring(faction_limits[sec] or 5) end
    end,
    line_exist = function(_, sec, key)
      return key == "npc_in_squad" and faction_limits[sec] ~= nil
    end,
  }
end

function ini_file(path)
  if path and path:find("gw_squad_combat.ltx", 1, true) then
    return {
      r_bool_ex = function(_, _, k, d) if settings[k] ~= nil then return settings[k] end return d end,
      r_float_ex = function(_, _, k, d) if settings[k] ~= nil then return settings[k] end return d end,
    }
  end
  return {
    r_line = function() return false, "", "" end,
    r_line_ex = function() return false, "", "" end,
    section_exist = function() return false end,
    line_count = function() return 0 end,
    section_for_each = function() end,
  }
end

axr_main = {
  config = {
    r_value = function(_, _, k, t, d)
      if mm_opts[k] ~= nil then return mm_opts[k] end
      if d == nil and type(t) ~= "number" then return t end
      return d
    end,
  },
  alife = {
    r_value = function(_, _, k, t, d)
      if alife_opts[k] ~= nil then return alife_opts[k] end
      if d == nil and type(t) ~= "number" then return t end
      return d
    end,
  },
}

is_squad_monster = {}
function IsSmart(o) return type(o) == "table" and o.kind == "smart" end
function IsSquad(o) return type(o) == "table" and o.kind == "squad" and not o.__gw_released and not o.released end
function IsUniqSquad(s) return s and (s.unique == true or (type(s.section) == "string" and (s.section:find("leader", 1, true) or s.section:find("trader", 1, true) or s.section:find("mechanic", 1, true) or s.section:find("barmen", 1, true) or s.section:find("medik", 1, true) or s.section:find("unik", 1, true) or s.section:find("explorer", 1, true)))) end
function IsLeaderSquad(s) return s and (s.leader == true or (type(s.section) == "string" and s.section:find("_leader", 1, true) ~= nil)) end
function IsStalker(o) return type(o) == "table" and o.stalker == true end
function IsMonster() return false end
function IsWounded(o) return o and o.wounded == true end
function get_object_squad(o)
  local id = o and (type(o.id) == "function" and o:id() or o.id)
  local se = id and objects[id] or o
  local gid = se and se.group_id
  return gid and objects[gid] or nil
end
function alife_object(id) return id and objects[id] or nil end
function alife_release(o)
  if o and o.id then objects[o.id] = nil end
end
function in_time_interval(h1, h2)
  if h1 < h2 then return game_hour >= h1 and game_hour < h2 end
  return game_hour >= h1 or game_hour < h2
end

game_graph = function()
  return {
    valid_vertex_id = function(_, id) return type(id) == "number" and id > 0 end,
    vertex = function(_, id)
      return {level_id = function()
        local o = objects[id]
        if o and o.level_id then return o.level_id end
        if id >= 5000 and id < 10000 then return 2 end
        return 1
      end}
    end,
  }
end
alife = function()
  return {
    level_id = function() return actor_level end,
    level_name = function(_, lid) return lid == 2 and "Агропром" or "Свалка" end,
    has_enough_ids = function(_, n) return free_ids > n end,
    actor = function()
      return {
        id = 0,
        position = at(actor_pos_x, actor_pos_z),
        m_game_vertex_id = actor_level == 2 and 5001 or 1,
        community = function() return "actor_" .. sim_brain.actor_faction end,
      }
    end,
  }
end
game_relations = {
  is_factions_enemies = function(a, b) return a ~= nil and b ~= nil and a ~= "none" and b ~= "none" and a ~= b end,
  is_factions_friends = function(a, b) return a == b end,
  is_factions_neutrals = function(a, b) return a == "none" or b == "none" end,
  is_faction_not_enemy_to_actor = function(f) return f == sim_brain.actor_faction or f == "stalker" end,
  get_factions_community = function(a, b)
    if a and a:sub(1, 6) == "actor_" then a = a:sub(7) end
    if b and b:sub(1, 6) == "actor_" then b = b:sub(7) end
    if a == b then return 5000 end
    if a == "none" or b == "none" then return nil end
    return -5000
  end,
}

db = {
  actor = {
    position = function() return at(actor_pos_x, actor_pos_z) end,
    money = function() return 100000 end,
    give_money = function() end,
    has_info = function() return false end,
    give_game_news = function(_, t, m) news_feed[#news_feed + 1] = {title = t, msg = m} end,
  },
  actor_binder = {faction_tactics = {}},
  storage = {},
  offline_objects = {},
  spawned_vertex_by_id = {},
  smart_terrain_by_id = {},
}

local combat_at, gathering, roles = {}, {}, {}
gw_squad_combat = {
  last_combat_at = function(s) return combat_at[s.id] or 0 end,
  gathering = function(s) return gathering[s.id] == true end,
  cancel_sector_watch = function() end,
  recent_contact = function(id) local s = objects[id]; return s and combat_at[id] and (time_global() - combat_at[id] < 10000) or false end,
  enemy_forgotten = function() return false end,
  combat_active = function() return false end,
  fighting_now = function(npc) return roles[npc:id()] ~= nil end,
  get_role = function(id) return roles[id] end,
}

sim_tables = {
  registered_squads = {csky = {}, bandit = {}, stalker = {}, renegate = {}, trader = {}},
  factions = {"csky", "bandit", "stalker", "renegate"},
  active_factions = {"csky", "bandit", "stalker", "renegate"},
  active_levels = {1, 2},
  level_links = {[1] = {[2] = true}, [2] = {[1] = true}},
  level_offsets = {[1] = {0, 0, 0}, [2] = {50000, 0, 0}},
  ignore = {},
  squad_icons = {csky = "sq_csky", bandit = "sq_bandit", stalker = "sq_stalker"},
  faction_names_buy_squad = {csky = "Чистое Небо", bandit = "Бандиты", none = "Ничейная"},
}
sim_levels = {level_information = {[1] = {smarts = {}}, [2] = {smarts = {}}}}
sim_factions = {faction_information = {}}
sim_brain = {
  initialized = true,
  actor_faction = "csky",
  check_individual_smart_pop = function(s) return s.base_pop or 15 end,
  sort_priority_table = function(t) table.sort(t, function(a, b) return a[1] < b[1] end); return t end,
  allowed_respawn = function() return false end,
}
sim_offline_control = {
  ocs_power_table = {},
  specified_power_add = {},
  squads_by_level = {[1] = {}, [2] = {}},
  squad_on_update = function() end,
  calculate_squad_power = function(s) sim_offline_control.ocs_power_table[s.id] = math.max(10, (s:npc_count() or 1) * 15) end,
  estimate_npc_count = function() return 4 end,
  estimate_squad_power = function() return 60 end,
  get_num_squads_on_level = function() return 0 end,
}
sim_offline_to_online = {switch_control_news = function() end, target_news = function() end, mutant_spawn_news = function() end}

simulation_objects = {
  reg = {objects = objects},
  get_sim_obj_registry = function() return simulation_objects.reg end,
  evaluate_prior = function(self, squad)
    if self.smart_type == "base" then return 100 end
    if self.owning_faction == "none" then return 50 end
    return 30
  end,
  update_avaliability = function() end,
  config = {r_value = function() return "" end},
}
function simulation_objects.reg:register(o) if o and o.id then objects[o.id] = o end end
function simulation_objects.reg:unregister(o) end

utils = {
  get_smart_type_name = function(s) return s.smart_type end,
  resolve_board_squad = function(tbl, id) local o = tbl and tbl[id]; return IsSquad(o) and o or (id and objects[id] and IsSquad(objects[id]) and objects[id] or nil) end,
  debug = function() end,
  debug_stack = function() end,
  warn = function() end,
  round = function(x) return math.floor(x + 0.5) end,
  get_random_item_table = function(t)
    local keys = {}
    for k in pairs(t or {}) do keys[#keys + 1] = k end
    if #keys == 0 then return nil end
    table.sort(keys)
    return keys[1]
  end,
  serialize_timer_map = function(m)
    local out = {}
    for k, v in pairs(m or {}) do out[k] = v.t or 0 end
    return out
  end,
  deserialize_timer_map = function(m)
    local out = {}
    for k, v in pairs(m or {}) do
      local tval = tonumber(v) or 0
      out[k] = {t = tval, diffSec = function(_, o) return clock_sec - (o and o.t or 0) end}
    end
    return out
  end,
  copy_table = function(dst, src) for k, v in pairs(src or {}) do dst[k] = v end end,
  table_has_item = function(t, v) for _, x in pairs(t or {}) do if x == v then return true end end return false end,
  table_remove_item_by_value = function(t, v) for i = #t, 1, -1 do if t[i] == v then table.remove(t, i) end end end,
  get_table_length = function(t) local n = 0; for _ in pairs(t or {}) do n = n + 1 end return n end,
  get_first_item_table = function(t) for _, v in pairs(t or {}) do return v end end,
  isSameFactionSquad = function(s) return IsSquad(s) and s:get_squad_community() == sim_brain.actor_faction end,
  canControlMonsters = function(s) return IsSquad(s) and sim_brain.actor_faction == "osoznanie" and s:get_squad_community() == "monster" end,
  news = function(t, m) news_feed[#news_feed + 1] = {title = t, msg = m} end,
  news_params = function(t, m) news_feed[#news_feed + 1] = {title = t, msg = m} end,
  news_faction = function(t, m) news_feed[#news_feed + 1] = {title = t, msg = m} end,
  smart_capture_news = function(t, m) news_feed[#news_feed + 1] = {title = t, msg = m} end,
  parse_names = function(s)
    local out = {}; for w in tostring(s):gmatch("[^,%s]+") do out[#out + 1] = w end return out
  end,
  level_vertex_position = function(id) return (objects[id] and objects[id].position) or at(0, 0) end,
}

-- 3. Load real game modules --------------------------------------------------------------------------------
local function loadmodule(name)
  local env = setmetatable({}, {__index = _G})
  local fn = assert(loadfile(scripts .. name .. ".script"))
  setfenv(fn, env)
  fn()
  return env
end

gw_location_pack_data = {uniqueSmarts = {}}
smart_terrain = loadmodule("smart_terrain")
smart_terrain.se_smart_terrain = smart_terrain.se_smart_terrain or se_smart_terrain
se_smart_terrain = smart_terrain.se_smart_terrain
sim_board = loadmodule("sim_board")
SIMBOARD = sim_board.get_sim_board()

gw_squad_roster = loadmodule("gw_squad_roster")
gw_squad_reports = loadmodule("gw_squad_reports")
gw_squad_hunt = loadmodule("gw_squad_hunt")
gw_squad_refill = loadmodule("gw_squad_refill")
gm_find_tardets_for_smarts = loadmodule("gm_find_tardets_for_smarts")
sim_garrison_pack = loadmodule("sim_garrison_pack")
sim_smart_capture = loadmodule("sim_smart_capture")
sim_smart = loadmodule("sim_smart")
gw_garrison_balance = loadmodule("gw_garrison_balance")
sim_squad_scripted = {sim_squad_scripted = {}}
sim_squad = loadmodule("sim_squad")
pda_pda_flagger = loadmodule("pda_pda_flagger")

-- Wire SIMBOARD:create_squad -> simulation squad factory so spawn_defense_squad / spawn_attack_squad / refill work end-to-end
local function make_npc(id, faction, smart, squad_id)
  local pos_vec = at(smart.position.x, smart.position.z)
  local n = {id = id, group_id = squad_id, stalker = true, _alive = true, _pos = pos_vec, position = pos_vec,
    m_level_vertex_id = smart.m_level_vertex_id, m_game_vertex_id = smart.m_game_vertex_id, m_smart_terrain_id = 65535, faction = faction}
  function n:alive() return self._alive end
  function n:name() return "npc_" .. self.id end
  function n:character_name() return "Сержант №" .. self.id end
  function n:section_name() return "sim_default_" .. self.faction end
  function n:level_vertex_id() return self.m_level_vertex_id end
  function n:game_vertex_id() return self.m_game_vertex_id end
  function n:best_enemy() return self._enemy end
  objects[id] = n
  local cl = {
    _n = n,
    id = function() return n.id end,
    alive = function() return n._alive end,
    position = function() return n._pos end,
    level_vertex_id = function() return n.m_level_vertex_id end,
    game_vertex_id = function() return n.m_game_vertex_id end,
    best_enemy = function() return n._enemy end,
  }
  db.storage[id] = {object = cl}
  return n
end

local function make_squad_obj(smart, faction, section, count_override, opts)
  opts = opts or {}
  serial = serial + 1
  local sq_id = serial
  local count = count_override or faction_limits[section] or (faction == "csky" and 5 or 4)
  local lid = smart.level_id or game_graph():vertex(smart.m_game_vertex_id):level_id()
  local s = {
    kind = "squad", id = sq_id, section = section, faction = faction, player_id = faction,
    position = at(smart.position.x, smart.position.z),
    m_level_vertex_id = smart.m_level_vertex_id, m_game_vertex_id = smart.m_game_vertex_id,
    current_level_id = lid, online = lid == actor_level, registered_in_simultaion = true,
    current_action = 0, scripted_target = "", smart_id = smart.id,
    current_target_id = smart.id, assigned_target_id = smart.id, latest_target_id = smart.id,
    members = {}, unique = opts.unique, leader = opts.leader, arrive_time = nil, stay_time = nil,
  }
  for _ = 1, count do
    serial = serial + 1
    make_npc(serial, faction, smart, sq_id)
    s.members[#s.members + 1] = serial
  end
  function s:name() return self.section .. sq_id end
  function s:section_name() return self.section end
  function s:get_squad_community() return self.faction end
  function s:npc_count() return #self.members end
  function s:commander_id() return self.members[1] end
  function s:get_script_target() return nil end
  function s:clsid() return clsid.online_offline_group_s end
  function s:squad_members()
    local i = 0
    return function() i = i + 1; if self.members[i] then return {id = self.members[i], object = objects[self.members[i]]} end end
  end
  function s:assign_smart(sm, old_id)
    if sm then self.smart_id = sm.id else self.smart_id = nil end
    for _, mid in ipairs(self.members) do
      local o = objects[mid]
      if o then o.m_smart_terrain_id = sm and sm.id or 65535 end
    end
  end
  function s:set_location_types() end
  function s:set_squad_relation() end
  function s:refresh() end
  function s:hide() spots[self.id] = nil end
  function s:reset_follow_logic() sim_squad.followers[self.id] = nil; self.scripted_target = "" end
  function s:remove_npc(mid)
    for idx, id in ipairs(self.members) do if id == mid then table.remove(self.members, idx); break end end
    objects[mid] = nil; db.storage[mid] = nil
    if #self.members == 0 then self:remove_squad() end
  end
  function s:on_npc_death(se)
    local mid = type(se) == "table" and se.id or se
    for idx, id in ipairs(self.members) do if id == mid then table.remove(self.members, idx); break end end
    SendScriptCallback("squad_on_npc_death", self, {id = mid, name = function() return "npc_" .. tostring(mid) end}, nil)
    if #self.members == 0 then
      SIMBOARD:assign_squad_to_smart(self, nil)
      SIMBOARD.squads[self.id] = nil
      self.__gw_released = true
      objects[self.id] = nil
    end
  end
  function s:remove_squad()
    SendScriptCallback("squad_on_remove", self)
    SIMBOARD:assign_squad_to_smart(self, nil)
    SIMBOARD.squads[self.id] = nil
    for _, mid in ipairs(self.members) do objects[mid] = nil; db.storage[mid] = nil end
    self.members = {}
    self.__gw_released = true
    objects[self.id] = nil
  end
  function s:full_size() return faction_limits[self.section] or 5 end
  function s:add_squad_member(sec, pos, lvid, gvid)
    serial = serial + 1
    local nid = serial
    local n = make_npc(nid, self.faction, {position = pos or self.position, m_level_vertex_id = lvid or self.m_level_vertex_id, m_game_vertex_id = gvid or self.m_game_vertex_id}, self.id)
    n.m_smart_terrain_id = self.smart_id or 65535
    self.members[#self.members + 1] = nid
    SendScriptCallback("squad_on_add_npc", self, n)
    return nid
  end
  function s:reinforce_at_smart(sm, desired, place)
    local added = 0
    for _ = 1, math.max(0, desired - self:npc_count()) do
      self:add_squad_member(nil, place and place.pos or sm.position, place and place.lvid or sm.m_level_vertex_id, place and place.gvid or sm.m_game_vertex_id)
      added = added + 1
    end
    return added, "ok"
  end
  function s:setRandomTarget()
    local best, bd
    for id in ipairs_smarts(lid) do
      local other = objects[id]
      if IsSmart(other) and other.id ~= self.smart_id then
        local d = self.position:distance_to_sqr(other.position)
        if not bd or d < bd then best, bd = other, d end
      end
    end
    if best then sim_squad.set_target(self, best.id, false, "random") end
  end
  function s:am_i_reached(other) return other.position:distance_to_sqr(self.position) <= 25 end
  function s:on_after_reach(other) other.current_target_id = nil end
  function s:on_reach_target(other)
    SIMBOARD:assign_squad_to_smart(other, nil)
    if other.id ~= self.id and not game_relations.is_factions_enemies(other:get_squad_community(), self:get_squad_community()) then
      sim_squad.followers[other.id] = self.id
    end
  end
  function s:specific_update(tid)
    local tgt = tid and objects[tid]
    if not tgt then return end
    self.assigned_target_id = tid
    if self.smart_id ~= tid and IsSmart(tgt) then self:assign_smart(tgt, self.smart_id) end
    if self.current_action == 0 then
      local assault = IsSmart(tgt) and sim_squad.assault_active(self, tgt, self.gw_order_target == tgt.id)
      if not assault and tgt:am_i_reached(self) then
        tgt:on_after_reach(self)
        self.current_target_id = self.assigned_target_id
        self.current_action = 1
        self.stay_time = game.get_game_time()
        if IsSmart(tgt) then sim_squad.settle_player_order(self, tgt) end
      end
    end
  end
  function s:generic_update()
    local ordered = sim_squad.player_order_protected(self)
    self.assigned_target_id = self.assigned_target_id or self.current_target_id
    if self.assigned_target_id then self.latest_target_id = self.assigned_target_id end
    if self.current_action ~= nil then
      local se_target = self.assigned_target_id and objects[self.assigned_target_id]
      if IsSquad(se_target) and not se_target.__gw_released and se_target:npc_count() > 0 then
        -- squad target stays valid while alive
      elseif not (se_target and se_target:target_precondition(self, true)) then
        se_target = nil
      end
      if se_target then
        if self.smart_id ~= self.assigned_target_id and IsSmart(se_target) then
          self:assign_smart(se_target, self.smart_id)
        end
        if self.current_action == 0 then
          local assault = IsSmart(se_target) and sim_squad.assault_active(self, se_target, self.gw_order_target == se_target.id)
          if not assault and se_target:am_i_reached(self) then
            se_target:on_after_reach(self)
            self.current_target_id = self.assigned_target_id
            self.current_action = 1
            self.stay_time = game.get_game_time()
            if IsSmart(se_target) then sim_squad.settle_player_order(self, se_target) end
          end
        end
        return
      end
    end
    if ordered then return end
    self:setRandomTarget()
  end

  objects[sq_id] = s
  SIMBOARD.squads[sq_id] = s
  SIMBOARD:assign_squad_to_smart(s, smart.id)
  sim_offline_control.squads_by_level[lid] = sim_offline_control.squads_by_level[lid] or {}
  sim_offline_control.squads_by_level[lid][sq_id] = true
  return s
end

alun_utils.create_squad = function(sec, smart_name)
  local sm = assert(SIMBOARD.smarts_by_names[smart_name], "unknown smart " .. tostring(smart_name))
  local faction = sec:match("^(.-)_sim_squad_") or "csky"
  return make_squad_obj(sm, faction, sec)
end

-- Helper to iterate level smarts deterministically
function ipairs_smarts(lid)
  local list = (sim_levels.level_information[lid] and sim_levels.level_information[lid].smarts) or {}
  local i = 0
  return function() i = i + 1; return list[i] end
end

local function create_smart(id, name, kind, x, z, owner, opts)
  opts = opts or {}
  local lid = opts.level_id or 1
  local gvid = opts.gvid or (lid == 2 and (5000 + id) or id)
  local p = setmetatable({
    kind = "smart", id = id, smart_type = kind, owning_faction = owner or "none",
    position = at(x, z), level_id = lid, m_game_vertex_id = gvid, m_level_vertex_id = id,
    arrive_dist = opts.arrive_dist or 26, npc_info = {}, max_population = opts.max_pop or (kind == "base" and 15 or 10),
    base_pop = opts.base_pop, target_smarts = {}, online = (lid == actor_level), is_on_actor_level = (lid == actor_level),
    props = {
      base = kind == "base" and 1 or 0, camp = kind == "camp" and 1 or 0,
      resource = kind == "resource" and 1 or 0, territory = kind == "territory" and 1 or 0,
      point = kind == "point" and 1 or 0, lair = kind == "lair" and 1 or 0,
      all = 1, surge = 1,
    },
  }, {__index = se_smart_terrain})
  function p:name() return name end
  function p:clsid() return clsid.smart_terrain end
  objects[id] = p
  db.smart_terrain_by_id[id] = p
  SIMBOARD:register_smart(p)
  sim_levels.level_information[lid].smarts[#sim_levels.level_information[lid].smarts + 1] = id
  p.global_position = sim_smart.get_smart_global_position(p)
  return p
end

-- 4. World reset & time-accelerated simulation driver -------------------------------------------------------
local function init_world()
  clock_sec = 0; free_ids = 12000; game_hour = 12; actor_level = 1; serial = 2000
  objects, logs, news_feed, spots, callbacks = {}, {}, {}, {}, {}
  combat_at, gathering, roles = {}, {}, {}
  mm_opts, alife_opts = {}, {}
  db.storage, db.offline_objects, db.smart_terrain_by_id = {}, {}, {}
  db.actor_binder = {faction_tactics = {csky = "proffi", bandit = "proffi", stalker = "proffi", renegate = "proffi"}}
  sim_levels.level_information = {[1] = {smarts = {}}, [2] = {smarts = {}}}
  sim_offline_control.ocs_power_table = {}
  sim_offline_control.squads_by_level = {[1] = {}, [2] = {}}
  sim_tables.registered_squads = {csky = {}, bandit = {}, stalker = {}, renegate = {}, trader = {}}
  sim_smart.already_captured_smarts = {}
  sim_smart.prioritySmartsTable = {}
  sim_smart.defense_timers = {}; sim_smart.defense_next_update = {}
  sim_smart.attack_timers = {}; sim_smart.attack_next_update = {}
  sim_smart.mutant_timers = {}; sim_smart.mutant_next_update = {}
  sim_smart.respawn_timers = {}; sim_smart.respawn_next_update = {}
  sim_smart.smart_owners = {}
  sim_squad.followers = {}
  sim_garrison_pack.packed_garrisons = {}
  pda_pda_flagger.selectedTargets = {}
  for _, f in ipairs(sim_tables.active_factions) do
    sim_factions.faction_information[f] = {
      respawn_defend = 90, respawn_attack = 60, respawn_unique = 10,
      faction_passive_npc_limit = 22, passive_npc = 10, active_npc = 5, base_count = 1, resource_count = 1,
    }
  end

  SIMBOARD = sim_board.get_sim_board()
  SIMBOARD.smarts = {}; SIMBOARD.smarts_by_names = {}; SIMBOARD.squads = {}; SIMBOARD.tmp_assigned_squad = {}

  sim_smart.on_game_start()
  sim_squad.on_game_start()
  sim_garrison_pack.on_game_start()
  gw_squad_hunt.on_game_start()
  gw_squad_refill.on_game_start()
  gw_squad_reports.on_game_start()
  pda_pda_flagger.on_game_start()
  SendScriptCallback("actor_on_first_update")
  if sim_squad.assault_load_finished then sim_squad.assault_load_finished() end
end

local function step_world(total_sec, dt_sec, opts)
  dt_sec = dt_sec or 5
  opts = opts or {}
  local steps = math.max(1, math.floor(total_sec / dt_sec))
  for _ = 1, steps do
    clock_sec = clock_sec + dt_sec
    local squad_ids = {}
    for id in pairs(SIMBOARD.squads) do squad_ids[#squad_ids + 1] = id end
    table.sort(squad_ids)

    -- 1. Move marching squads at 5 m/s & resolve local combat if enabled
    for _, id in ipairs(squad_ids) do
      local sq = objects[id]
      if IsSquad(sq) and sq.current_action == 0 then
        local tid = sq.current_target_id or sq.assigned_target_id
        local tgt = tid and objects[tid]
        if tgt and tgt.position and sq.position then
          local d = sq.position:distance_to(tgt.position)
          if d > 1 then
            local adv = math.min(d, 5 * dt_sec)
            local ratio = adv / d
            sq.position:set(
              sq.position.x + (tgt.position.x - sq.position.x) * ratio, 0,
              sq.position.z + (tgt.position.z - sq.position.z) * ratio
            )
            for m in sq:squad_members() do
              local no = objects[m.id]
              if no then no._pos:set(sq.position.x, 0, sq.position.z) end
            end
          end
        end
      end
    end

    if opts.combat then
      for _, id in ipairs(squad_ids) do
        local sq = objects[id]
        if IsSquad(sq) then
          for _, oid in ipairs(squad_ids) do
            local foe = oid ~= id and objects[oid]
            if IsSquad(foe) and game_relations.is_factions_enemies(sq:get_squad_community(), foe:get_squad_community()) and
                sq.level_id == foe.level_id and sq.position:distance_to_sqr(foe.position) <= 35 * 35 then
              combat_at[sq.id] = time_global()
              combat_at[foe.id] = time_global()
              if foe:npc_count() > 0 then foe:on_npc_death(foe.members[#foe.members]) end
            end
          end
        end
      end
    end

    -- 2. Squad updates (script callbacks + SIMBOARD target/reach lifecycle)
    for _, id in ipairs(squad_ids) do
      local sq = objects[id]
      if IsSquad(sq) then
        SendScriptCallback("squad_on_update", sq)
        if IsSquad(sq) then
          sim_squad.squad_on_update(sq)
          if IsSquad(sq) and sq.registered_in_simultaion then
            local script_tgt = opts.script_target and opts.script_target(sq)
            if script_tgt then sq:specific_update(script_tgt) else sq:generic_update() end
          end
        end
      end
    end

    -- 3. Smart terrain updates (ownership, defense/attack spawn, garrison balance)
    for _, lid in ipairs(sim_tables.active_levels) do
      for _, sid in ipairs(sim_levels.level_information[lid].smarts) do
        local sm = objects[sid]
        if IsSmart(sm) then sim_smart.smart_terrain_on_update(sm) end
      end
    end

    SendScriptCallback("actor_on_update_slow")
  end
end

local function menu_strings(se_obj)
  popup_items = {}
  SendScriptCallback("map_spot_menu_add_property", nil, se_obj.id, "l02_garbage")
  local out = {}
  for _, it in ipairs(popup_items) do out[it.str_id] = it.func end
  return out, popup_items
end

local passed, failed = 0, 0
local function case(name, fn)
  init_world()
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
    print(string.format("PASS [%02d] %s", passed, name))
  else
    failed = failed + 1
    print(string.format("FAIL %s: %s", name, tostring(err)))
  end
end

-- ===========================================================================================================
-- 8 End-to-End Accelerated Simulation Scenarios
-- ===========================================================================================================

case("01_pda_defence_dispatch_and_anti_hijack", function()
  local base = create_smart(101, "gar_smart_terrain_baraholka", "base", 0, 0, "csky")
  local point_def = create_smart(102, "gar_smart_terrain_point_of_sb", "point", 300, 0, "csky")
  local arriving = make_squad_obj(base, "csky", "csky_sim_squad_advanced")
  arriving.position = at(180, 0); arriving.current_action = 0; arriving.assigned_target_id = base.id; arriving.smart_id = base.id
  local def_sq = make_squad_obj(base, "csky", "csky_sim_squad_advanvet")
  def_sq.current_action = 1; def_sq.smart_id = base.id

  -- Menu check on empty point must NOT show ui_st_flagger_defence_last
  local m_def = menu_strings(def_sq)
  m_def["ui_st_flagger_select_squad"]()
  local m_empty = menu_strings(point_def)
  assert(m_empty["ui_st_flagger_defence"], "squad->smart defence must exist")
  -- Dispatch empty point's own menu must hide "last" when squadCount == 0
  pda_pda_flagger.selectedTargets = {point_def.id}
  local m_zero = menu_strings(base)
  assert(not m_zero["ui_st_flagger_defence_last"], "0-squad smart must not offer 'send last squad'")

  -- Smart->Smart single dispatch from base must move stationary def_sq and NOT hijack arriving 180m squad
  pda_pda_flagger.selectedTargets = {base.id}
  local m_tgt = menu_strings(point_def)
  assert(m_tgt["ui_st_flagger_defence_last"] or m_tgt["ui_st_flagger_defence"], "base with def_sq must offer dispatch")
  local dispatch_fn = m_tgt["ui_st_flagger_defence_last"] or m_tgt["ui_st_flagger_defence"]
  dispatch_fn()
  assert(def_sq.gw_order_target == point_def.id and def_sq.current_action == 0, "def_sq must march")
  assert(arriving.assigned_target_id == base.id and not arriving.gw_order_target, "distant incoming squad must NOT be hijacked")

  -- Check march HUD info & AI override block
  local sq_info = sim_squad.get_simulation_info(def_sq)
  assert(sq_info:find(GetString("st_sim_squad_state_move"), 1, true), sq_info)
  assert(not sim_squad.set_target(def_sq, base.id, false, "garrison_balance"), "auto order must be blocked during player order")

  -- Advance 70s -> def_sq walks 300m at 5m/s, arrives, settles, clears Target, keeps 120s hold
  step_world(70, 5)
  assert(def_sq.current_action == 1 and def_sq.smart_id == point_def.id, "defender must reach and bind to point_def")
  local settled_info = sim_squad.get_simulation_info(def_sq)
  assert(settled_info:find(GetString("st_sim_squad_state_rest"), 1, true), settled_info)
  assert(not settled_info:find(GetString("st_sim_smart_target"), 1, true), "arrived multi-man squad must clear target line")

  -- 1-man arrived squad must also hide Target line
  for i = #def_sq.members, 2, -1 do def_sq:on_npc_death({id = def_sq.members[i]}) end
  local one_info = sim_squad.get_simulation_info(def_sq)
  assert(not one_info:find(GetString("st_sim_smart_target"), 1, true), "1-man arrived squad must clear target line: " .. one_info)
end)

case("02_pda_attack_lair_neighbor_101m_remnant_and_capture", function()
  db.actor_binder.faction_tactics.csky = "passive" -- isolate player PDA order test from automatic base raids
  local forest = create_smart(201, "gar_smart_terrain_forest_lair", "lair", 0, 0, "bandit")
  local plita  = create_smart(202, "gar_smart_terrain_plita", "point", 101, 0, "bandit") -- 101m neighbor
  local base   = create_smart(203, "gar_smart_terrain_baraholka", "base", -200, 0, "csky")

  local plita_gar = make_squad_obj(plita, "bandit", "bandit_sim_squad_novadvan")
  plita_gar.current_action = 1; plita_gar.smart_id = plita.id
  local forest_gar = make_squad_obj(forest, "bandit", "bandit_sim_squad_novice", 2)
  forest_gar.current_action = 1; forest_gar.smart_id = forest.id; forest_gar.position = at(30, 0) -- surviving remnant 30m from forest

  local atk = make_squad_obj(base, "csky", "csky_sim_squad_advanvet", 5)
  local reinf = make_squad_obj(base, "csky", "csky_sim_squad_advanvet", 5)
  atk.current_action = 1; reinf.current_action = 1

  pda_pda_flagger.selectedTargets = {atk.id}
  menu_strings(forest)["ui_st_flagger_attack"]()
  pda_pda_flagger.selectedTargets = {reinf.id}
  sim_squad.set_target(reinf, forest.id, true, "pda:defence")

  step_world(45, 5, {combat = true})
  assert(gw_squad_hunt.active(atk.id) or forest.owning_faction == "csky", "hunt or capture should start cleanly")
  step_world(40, 5, {combat = true})
  assert(forest.owning_faction == "csky", "forest_lair must flip to csky")
  assert(atk.current_action == 1 and atk.smart_id == forest.id, "attacker must settle despite 101m plita bandits")
  assert(reinf.current_action == 1 and reinf.smart_id == forest.id, "reinforcement must settle despite 101m plita bandits")
  assert(plita_gar.members[1] and not plita_gar.__gw_released,
    string.format("101m neighbor bandits on plita untouched: released=%s members=%s pos=%.1f target=%s action=%s",
      tostring(plita_gar.__gw_released), tostring(#plita_gar.members), plita_gar.position.x,
      tostring(plita_gar.assigned_target_id), tostring(plita_gar.current_action)))

  -- Must hold across morning/day/night target_precondition checks
  for _, h in ipairs({7, 14, 23}) do
    game_hour = h
    assert(forest:target_precondition(atk, true), "lair precondition(true) must stay valid at hour " .. h)
  end
end)

case("03_packed_garrison_dispatch_follow_and_redirect", function()
  local depot = create_smart(301, "gar_smart_terrain_depo", "base", 0, 0, "csky")
  local target_sm = create_smart(302, "gar_smart_terrain_ostanovka", "point", 120, 0, "csky")
  local lead = make_squad_obj(depot, "csky", "csky_sim_squad_advanced")
  lead.current_action = 1

  sim_garrison_pack.insert_meta_entry(depot, {section = "csky_sim_squad_master", faction = "csky", power = 80, npc_count = 5})
  pda_pda_flagger.selectedTargets = {depot.id}
  local items = menu_strings(target_sm)
  assert(items["ui_st_flagger_defence_one"] or items["ui_st_flagger_defence_last"] or items["ui_st_flagger_defence"])
  -- Select depot via map spot selection (picks meta entry when live dispatchables absent, or let's empty depot first)
  depot.owning_faction = "csky"
  lead:remove_squad()
  pda_pda_flagger.selectedTargets = {}
  menu_strings(depot)["ui_st_flagger_select_squad"]()
  menu_strings(target_sm)["ui_st_flagger_defence"]()

  local unpacked
  for id, o in pairs(objects) do if IsSquad(o) and o.section == "csky_sim_squad_master" then unpacked = o end end
  assert(unpacked, "packed squad must materialize on PDA dispatch")
  assert(unpacked.gw_order_target == target_sm.id and unpacked.current_action == 0, "unpacked squad must hold pda:packed order and march")
  assert(sim_offline_control.squads_by_level[1][unpacked.id], "unpacked squad must register in squads_by_level")

  -- Follow & cancel redirect
  local ally = make_squad_obj(depot, "csky", "csky_sim_squad_advanced")
  ally.current_action = 1
  pda_pda_flagger.selectedTargets = {unpacked.id}
  menu_strings(ally)["ui_st_flagger_follow"]()
  assert(sim_squad.followers[unpacked.id] == ally.id, "pda:follow attaches follower")
  pda_pda_flagger.selectedTargets = {unpacked.id}
  menu_strings(target_sm)["ui_st_flagger_defence"]()
  assert(sim_squad.followers[unpacked.id] == nil and unpacked.gw_order_target == target_sm.id, "redirect clears follow cleanly")
end)

case("04_refill_countdown_remote_immunity_and_near_combat_pause", function()
  local camp = create_smart(401, "gar_smart_terrain_north_blokpost", "camp", 0, 0, "csky")
  local sq = make_squad_obj(camp, "csky", "csky_sim_squad_novice", 2)
  sq.current_action = 1

  -- Remote enemy 500m away + cross-level enemy still registered on board must NOT freeze refill!
  local far_foe = make_squad_obj(camp, "bandit", "bandit_sim_squad_novice", 3)
  far_foe.position = at(500, 0)
  local off_smart = create_smart(5501, "agr_base", "base", 0, 0, "bandit", {level_id = 2, gvid = 5501})
  local off_foe = make_squad_obj(off_smart, "bandit", "bandit_sim_squad_novice", 2)
  SIMBOARD.smarts[camp.id].squads[off_foe.id] = off_foe

  step_world(30, 5)
  local hint30 = sim_squad.get_simulation_info(sq)
  assert(hint30:find("Пополнение через 0:", 1, true), "remote/cross-level foe must not freeze refill: " .. hint30)
  assert(not hint30:find("Пополнение после боя", 1, true), hint30)

  -- Enemy within 100m DOES pause refill, then leaving restores 60s countdown
  far_foe.position = at(90, 0)
  step_world(10, 5)
  assert(sim_squad.get_simulation_info(sq):find("Пополнение после боя", 1, true), "near foe <150m must pause refill")
  far_foe:remove_squad()
  step_world(65, 5)
  assert(sq:npc_count() == 5, "depleted squad must refill to 5 after 60s calm, got " .. sq:npc_count())
end)

case("05_base_defense_spawn_and_service_leader_ceiling", function()
  -- gar_smart_terrain_2_4 had base_pop=9 which choked on 5-6 service squads before set_max_population >= 12
  local base = create_smart(501, "gar_smart_terrain_2_4", "base", 0, 0, "csky", {base_pop = 9})
  sim_smart.set_max_population(base)
  assert(base.max_population >= 12, "base max_population should accommodate services + 5 combat squads")

  for i = 1, 6 do
    local svc = make_squad_obj(base, "csky", i == 1 and "csky_sim_squad_leader" or "csky_sim_squad_trader", 1, {unique = true, leader = i == 1})
    svc.current_action = 1
  end

  -- Fast-forward 10 hours: base spawns all 5/5 defense squads despite 6 unique/leader squads
  step_world(10 * 3600, 600)
  assert(sim_smart.get_squad_count_without_unique(base, "csky") == 5, "base must reach full 5/5 combat slots")
  local hint = sim_smart.get_simulation_info(base)
  assert(hint:find("Защитный отряд не нужен: на точке предел отрядов", 1, true), hint)
  assert(not hint:find("%-%d"), "tooltip must never print negative timer minutes: " .. hint)

  -- Depart 1 defender via PDA -> next due check refills 4/5 -> 5/5
  local any_combat
  for id, sq in pairs(SIMBOARD.smarts[base.id].squads) do
    if IsSquad(sq) and not IsUniqSquad(sq) then any_combat = sq; break end
  end
  local dst = create_smart(502, "gar_smart_terrain_point_of_sb", "point", 200, 0, "csky")
  sim_squad.set_target(any_combat, dst.id, true, "pda:defence")
  step_world(2 * 3600, 300)
  assert(sim_smart.get_squad_count_without_unique(base, "csky") == 5, "base must replenish freed 5th slot")
end)

case("06_id_budget_2400_dead_zone_and_low_id_recovery", function()
  local base = create_smart(601, "gar_smart_terrain_baraholka", "base", 0, 0, "csky")
  local gar  = make_squad_obj(base, "csky", "csky_sim_squad_advanced"); gar.current_action = 1
  local enemy = create_smart(602, "gar_smart_terrain_plita", "point", 180, 0, "bandit")
  local egar = make_squad_obj(enemy, "bandit", "bandit_sim_squad_novice"); egar.current_action = 1
  base.target_smarts[enemy.id] = true

  -- Dead zone in old code: free_ids = 2400 (between release_ids_manager's 2000 and hardcoded 3000)
  free_ids = 2400
  local before = sim_smart.get_squad_count_without_unique(base, "csky") + sim_smart.squads_on_the_way(base, "csky")
  step_world(30, 5)
  assert(sim_smart.defense_timers[base.id] and sim_smart.attack_timers[base.id],
    "both defense & attack must spawn cleanly inside 2000..2999 free-ID window")
  assert(sim_smart.squads_on_the_way(enemy, "csky") == 1 or sim_smart.squads_on_the_way(base, "csky") >= 1 or sim_smart.get_squad_count_without_unique(base, "csky") > before)

  -- Now simulate temporary genuine shortage (300 free IDs < 500 floor): timers MUST NOT burn!
  sim_smart.defense_timers[base.id] = nil
  sim_smart.attack_timers[base.id] = nil
  free_ids = 300
  step_world(15, 5)
  assert(not sim_smart.defense_timers[base.id] and not sim_smart.attack_timers[base.id],
    "low free IDs must pause without consuming defense/attack timers")

  -- IDs freed back to 2400 -> spawns immediately on next 10s retry window!
  free_ids = 2400
  step_world(15, 5)
  assert(sim_smart.defense_timers[base.id] and sim_smart.attack_timers[base.id],
    "recovery from ID shortage must spawn cleanly without waiting 90+ min")
end)

case("07_defense_tactic_multi_point_reinforce_and_passive_tooltip", function()
  db.actor_binder.faction_tactics.csky = "defense"
  local main  = create_smart(701, "gar_smart_terrain_baraholka", "base", 0, 0, "csky")
  local camp  = create_smart(702, "gar_smart_terrain_lager_holms", "camp", 120, 0, "csky")
  local res   = create_smart(703, "gar_smart_terrain_sniper_point", "resource", 160, 0, "csky")
  -- Pre-fill main & camp so camp overflows to resource!
  for _ = 1, 5 do local s = make_squad_obj(main, "csky", "csky_sim_squad_advanced"); s.current_action = 1 end
  for _ = 1, 4 do local s = make_squad_obj(camp, "csky", "csky_sim_squad_advanced"); s.current_action = 1 end

  -- Frame-1 empty target_smarts must NOT burn attack_timers before set_targets populates
  sim_smart.spawn_attack_squad(main)
  assert(not sim_smart.attack_timers[main.id], "empty target_smarts on frame 1 must not consume attack_timers")

  -- Populate target_smarts via set_targets and fast-forward 10 hours under defense tactic
  for _ = 1, 3 do clock_sec = clock_sec + 11; sim_smart.set_targets(main) end
  assert(main.target_smarts[camp.id] and main.target_smarts[res.id], "defense tactic must retain multiple own smarts")
  step_world(6 * 3600, 300)
  assert(sim_smart.get_squad_count_without_unique(res, "csky") >= 2,
    "defense tactic must overflow reinforcement into resource smart when camp is full")

  -- Passive tactic must hide attack squad timer from tooltip
  db.actor_binder.faction_tactics.csky = "passive"
  local info_passive = sim_smart.get_simulation_info(main)
  assert(not info_passive:find(GetString("st_sim_smart_attack_squad_timer"), 1, true), info_passive)
end)

case("08_surplus_garrison_redistribution_and_pack_saveload_roundtrip", function()
  local pt   = create_smart(801, "gar_smart_terrain_plita", "point", 0, 0, "csky") -- limit 2
  local free = create_smart(802, "gar_smart_terrain_east_south", "camp", 120, 0, "csky") -- limit 4
  local free_hold = make_squad_obj(free, "csky", "csky_sim_squad_advanced"); free_hold.current_action = 1
  for _ = 1, 4 do
    local s = make_squad_obj(pt, "csky", "csky_sim_squad_advanced")
    s.current_action = 1
  end
  assert(sim_smart.get_squad_count_without_unique(pt, "csky") == 4)

  -- Wait past GRACE_MS (300s) + checks -> gw_garrison_balance moves 2 surplus squads to camp (spawn_defense on camp may also fill free slots)
  step_world(400, 20)
  local on_pt = sim_smart.get_squad_count_without_unique(pt, "csky")
  local on_free = sim_smart.get_squad_count_without_unique(free, "csky") + sim_smart.squads_on_the_way(free, "csky")
  assert(on_pt == 2 and on_free >= 3 and on_free <= 4, string.format("expected 2/(3..4) split, got pt=%d free=%d", on_pt, on_free))

  -- Settle, then verify 100% conservation (6 combat + 1 camp explorer) across pack -> save -> load -> unpack level 1
  step_world(40, 10)
  local packable_total = 0
  for _, sq in pairs(SIMBOARD.squads) do
    if IsSquad(sq) and not IsLeaderSquad(sq) then packable_total = packable_total + 1 end
  end
  local packed = sim_garrison_pack.pack_level(1)
  assert(packed == packable_total and packed >= 6,
    "all settled non-leader squads (6 combat + camp explorer) should pack cleanly, packed=" .. tostring(packed) .. " packable=" .. tostring(packable_total))

  local m_data = {}
  SendScriptCallback("save_state", m_data)
  SIMBOARD.smarts[pt.id].meta = nil; SIMBOARD.smarts[free.id].meta = nil
  sim_garrison_pack.packed_garrisons = {}
  SendScriptCallback("load_state", m_data)
  sim_garrison_pack.attach_meta_to_board_smart(pt.id)
  sim_garrison_pack.attach_meta_to_board_smart(free.id)

  local unpacked = sim_garrison_pack.unpack_level(1)
  assert(unpacked == packed, "all combat squads must restore after load + unpack, got " .. tostring(unpacked))
end)

case("09_non_actor_faction_pda_order_relations", function()
  local saved_spawner = IS_SPAWNER_ENABLED
  local saved_actor_faction = sim_brain.actor_faction
  local saved_rel_fn = game_relations.get_factions_community
  local ok, err = pcall(function()
    sim_brain.actor_faction = "csky"
    IS_SPAWNER_ENABLED = true

    local csky_pt = create_smart(901, "gar_smart_terrain_baraholka", "base", 0, 0, "csky")
    local zomb_pt = create_smart(902, "gar_smart_terrain_forest_lair", "lair", 150, 0, "zombied")
    local empty_pt = create_smart(903, "gar_smart_terrain_plita", "point", 300, 0, "none")

    local z1 = make_squad_obj(zomb_pt, "zombied", "zombied_sim_squad_novice", 4); z1.current_action = 1
    local z2 = make_squad_obj(zomb_pt, "zombied", "zombied_sim_squad_advanced", 4); z2.current_action = 1
    local c1 = make_squad_obj(csky_pt, "csky", "csky_sim_squad_advanced", 4); c1.current_action = 1
    local c_atk = make_squad_obj(zomb_pt, "csky", "csky_sim_squad_advanced", 2); c_atk.current_action = 1

    -- 1. Selected zombied squad clicking csky smart must offer attack, not defence
    pda_pda_flagger.selectedTargets = {z1.id}
    local m_csky = menu_strings(csky_pt)
    assert(m_csky["ui_st_flagger_attack"] and not m_csky["ui_st_flagger_defence"],
      "selected zombied squad clicking actor-friendly csky smart must see attack, not defence")
    news_feed = {}
    m_csky["ui_st_flagger_attack"]()
    assert(z1.gw_order_target == csky_pt.id, "z1 must receive attack order onto csky_pt")
    assert(#news_feed > 0 and news_feed[#news_feed].title == "ui_st_flagger_set_target_attack",
      "order news must report attack target, got " .. tostring(news_feed[#news_feed] and news_feed[#news_feed].title))

    -- Re-select z1: check own smart, neutral/empty smart, enemy squad, allied squad, self
    pda_pda_flagger.selectedTargets = {z1.id}
    local m_zomb = menu_strings(zomb_pt)
    assert(m_zomb["ui_st_flagger_defence"] and not m_zomb["ui_st_flagger_attack"],
      "selected zombied squad clicking zombied smart must see defence, not attack")
    local m_empty = menu_strings(empty_pt)
    assert(m_empty["ui_st_flagger_capture"] and not m_empty["ui_st_flagger_attack"] and not m_empty["ui_st_flagger_defence"],
      "selected zombied squad clicking unowned smart must see capture")
    local m_c1 = menu_strings(c1)
    assert(m_c1["ui_st_flagger_attack"] and not m_c1["ui_st_flagger_follow"],
      "selected zombied squad clicking csky squad must see attack, not follow")
    local m_z2 = menu_strings(z2)
    assert(m_z2["ui_st_flagger_follow"] and not m_z2["ui_st_flagger_attack"],
      "selected zombied squad clicking zombied squad must see follow, not attack")
    local m_self = menu_strings(z1)
    assert(not m_self["ui_st_flagger_attack"] and not m_self["ui_st_flagger_follow"],
      "self menu must not offer self-attack or self-follow")

    -- 2. Selected zombied smart clicking csky smart must offer attack & dispatch zombied squad (not csky attacker c_atk)
    pda_pda_flagger.selectedTargets = {zomb_pt.id}
    local m_smart_csky = menu_strings(csky_pt)
    assert(m_smart_csky["ui_st_flagger_attack"] and not m_smart_csky["ui_st_flagger_defence"],
      "selected zombied smart clicking csky smart must offer attack, not defence")
    m_smart_csky["ui_st_flagger_attack"]()
    assert(c_atk.gw_order_target ~= csky_pt.id, "enemy attacker on smart board must not be dispatched")
    assert(z2.gw_order_target == csky_pt.id or z1.gw_order_target == csky_pt.id,
      "zombied garrison squad must be dispatched")

    -- 3. Normal mode (IS_SPAWNER_ENABLED = false): osoznanie controlling monster squad
    IS_SPAWNER_ENABLED = false
    sim_brain.actor_faction = "osoznanie"
    game_relations.get_factions_community = function(a, b)
      if (a == "osoznanie" and b == "monolith") or (a == "monolith" and b == "osoznanie") then return 2000 end
      if (a == "monster" and b == "osoznanie") or (a == "osoznanie" and b == "monster") then return 0 end
      if (a == "monster" and b == "monolith") or (a == "monolith" and b == "monster") then return -4000 end
      return saved_rel_fn(a, b)
    end
    local mono_pt = create_smart(904, "gar_smart_terrain_depo", "base", 450, 0, "monolith")
    local osoz_pt = create_smart(905, "gar_smart_terrain_north_blokpost", "camp", 600, 0, "osoznanie")
    local m1 = make_squad_obj(osoz_pt, "monster", "monster_sim_squad_boar", 3); m1.current_action = 1
    pda_pda_flagger.selectedTargets = {m1.id}
    local m_mono = menu_strings(mono_pt)
    assert(m_mono["ui_st_flagger_attack"] and not m_mono["ui_st_flagger_defence"],
      "osoznanie-controlled monster squad clicking monolith smart must offer attack, not defence")
    local m_osoz = menu_strings(osoz_pt)
    assert(m_osoz["ui_st_flagger_defence"] and not m_osoz["ui_st_flagger_attack"],
      "osoznanie-controlled monster squad clicking osoznanie smart must offer defence")
  end)
  IS_SPAWNER_ENABLED = saved_spawner
  sim_brain.actor_faction = saved_actor_faction
  game_relations.get_factions_community = saved_rel_fn
  assert(ok, err)
end)

case("10_pda_feedback_overlap_and_self_guard", function()
  local saved_spawner = IS_SPAWNER_ENABLED
  local saved_sound_obj = rawget(_G, "sound_object")
  local saved_sound_theme = rawget(_G, "sound_theme")
  local saved_ctx_menu = ui_dyn_msg_box.context_menu
  local saved_news_flag = alife_opts.enable_enable_sms
  local ok, err = pcall(function()
    IS_SPAWNER_ENABLED = false
    sim_brain.actor_faction = "csky"
    mm_opts.enable_enable_sms = true

    local direct_plays, theme_plays = 0, 0
    local fake_theme_snd = {playing = function() return true end, stop = function() end}
    sound_object = setmetatable({s2d = 2}, {
      __call = function()
        return {
          playing = function() return false end,
          stop = function() end,
          play_at_pos = function() direct_plays = direct_plays + 1 end,
        }
      end,
    })
    sound_theme = {theme = {pda_tips = {snd_obj = nil}}}
    local orig_news = utils.news
    utils.news = function(caption, msg)
      orig_news(caption, msg)
      if not sound_theme.theme.pda_tips.snd_obj then
        theme_plays = theme_plays + 1
        sound_theme.theme.pda_tips.snd_obj = fake_theme_snd
      end
    end

    local b1 = create_smart(1001, "gar_smart_terrain_baraholka", "base", 0, 0, "csky")
    local pt1 = create_smart(1002, "gar_smart_terrain_plita", "point", 100, 0, "csky")
    local pt2 = create_smart(1003, "gar_smart_terrain_east_south", "point", 200, 0, "csky")
    local s1 = make_squad_obj(b1, "csky", "csky_sim_squad_advanced", 4); s1.current_action = 1
    local s2 = make_squad_obj(b1, "csky", "csky_sim_squad_advanced", 4); s2.current_action = 1
    local s3 = make_squad_obj(b1, "csky", "csky_sim_squad_advanced", 4); s3.current_action = 1

    -- 1st order: theme plays fresh, fallback does NOT double-play
    pda_pda_flagger.selectedTargets = {s1.id}
    menu_strings(pt1)["ui_st_flagger_defence"]()
    assert(theme_plays == 1 and direct_plays == 0,
      string.format("expected 1 theme / 0 direct on 1st order, got %d / %d", theme_plays, direct_plays))

    -- 2nd consecutive order while pda_tips is blocked/on cooldown: fallback direct sound MUST play
    pda_pda_flagger.selectedTargets = {s2.id}
    menu_strings(pt2)["ui_st_flagger_defence"]()
    assert(theme_plays == 1 and direct_plays == 1,
      string.format("expected fallback direct sound on consecutive 2nd order, got theme=%d direct=%d", theme_plays, direct_plays))

    -- Follow order MUST play direct confirmation sound
    pda_pda_flagger.selectedTargets = {s1.id}
    menu_strings(s3)["ui_st_flagger_follow"]()
    assert(direct_plays == 2, "follow order must play confirmation sound")

    -- Overlapping spots inside same C++ click pass (non-nil ui & same time_global) must NOT stack/overwrite popup
    local opened, hidden = 0, 0
    local active_popup
    ui_dyn_msg_box.context_menu = function(_, _, items)
      opened = opened + 1
      active_popup = {
        shown = true,
        items = items,
        IsShown = function(self) return self.shown end,
        HideDialog = function(self)
          if self.shown then hidden = hidden + 1 end
          self.shown = false
        end,
      }
      return active_popup
    end

    local no_eq_mt = { __eq = function() error("No such operator defined") end }
    local fake_ui_1 = setmetatable({tag = "map_properties_1"}, no_eq_mt)
    local fake_ui_2 = setmetatable({tag = "map_properties_2"}, no_eq_mt)
    pda_pda_flagger.selectedTargets = {s1.id}
    SendScriptCallback("map_spot_menu_add_property", fake_ui_1, s2.id, "l02_garbage")
    SendScriptCallback("map_spot_menu_add_property", fake_ui_2, pt1.id, "l02_garbage")
    assert(opened == 1, "overlapping spot in same click must not open stacked popup or invoke userdata __eq, opened=" .. opened)

    -- Later click (clock_sec + 1) closes old popup before opening the new one
    clock_sec = clock_sec + 1
    SendScriptCallback("map_spot_menu_add_property", fake_ui_2, pt1.id, "l02_garbage")
    assert(opened == 2 and hidden == 1,
      string.format("later click must close previous popup and open new one (opened=%d, hidden=%d)", opened, hidden))
    if active_popup then active_popup:HideDialog() end

    -- Sole selected smart clicking itself must not show defence self-dispatch; dead/released targets pruned
    local stale_dead = make_squad_obj(b1, "csky", "csky_sim_squad_novice", 1)
    stale_dead.__gw_released = true
    pda_pda_flagger.selectedTargets = {pt1.id, stale_dead.id}
    local m_self = menu_strings(pt1)
    assert(not utils.table_has_item(pda_pda_flagger.selectedTargets, stale_dead.id),
      "dead/released squad must be pruned from selectedTargets")
    assert(not m_self["ui_st_flagger_defence"] and not m_self["ui_st_flagger_defence_one"],
      "sole selected smart must not offer self-dispatch onto itself")
    utils.news = orig_news
  end)
  IS_SPAWNER_ENABLED = saved_spawner
  sound_object = saved_sound_obj
  sound_theme = saved_sound_theme
  ui_dyn_msg_box.context_menu = saved_ctx_menu
  mm_opts.enable_enable_sms = saved_news_flag
  assert(ok, err)
end)

print(string.format("TOTAL CAMPAIGN SCENARIOS: %d PASS / %d FAIL", passed, failed))
os.exit(failed == 0 and 0 or 1)

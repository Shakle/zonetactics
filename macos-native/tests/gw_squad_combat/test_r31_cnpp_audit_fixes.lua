-- Round 31 regression tests: CNPP Audit Fixes (P0 #1-#4, P1 #6-#10, P2 #11-#15)
-- & Protected Scope / R30 Non-Regression / Static Invariants
--
-- Usage:
--   SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/test_r31_cnpp_audit_fixes.lua < /dev/null

arg = arg or {}
arg[1] = arg[1] or "gamedata/scripts/gw_squad_combat.script"
arg[2] = arg[2] or "gamedata/configs/ai_tweaks/gw_squad_combat.ltx"
local base_dir = (arg[0] and arg[0]:match("^(.*/)")) or "macos-native/tests/gw_squad_combat/"

local orig_getenv = os.getenv
if orig_getenv("SIM_SMART_COVER") ~= "1" then
  os.getenv = function(k)
    if k == "SIM_SMART_COVER" then return "1" end
    return orig_getenv(k)
  end
end
dofile(orig_getenv("FIXTURE") or (base_dir .. "sim_dynamics.lua"))
os.getenv = orig_getenv

local F = assert(GW_COMBAT_FIXTURE, "GW_COMBAT_FIXTURE missing")
local M, Q, SC, N = F.M, F.Q, F.SC, F.N

local passed = 0
local function case(name, fn)
  F.reset()
  Q.reset()
  F.routes(nil)
  F.walls({})
  F.roofs({})
  F.heights(nil)
  F.water({})
  F.native_rays(true)
  fn()
  F.routes(nil)
  F.walls({})
  F.roofs({})
  F.heights(nil)
  F.water({})
  passed = passed + 1
  print("PASS " .. name)
end

-- ============================================================================
-- Shared Helpers
-- ============================================================================
local function read_all(path)
  local fh = assert(io.open(path, "rb"), "cannot open " .. path)
  local s = fh:read("*a")
  fh:close()
  return s
end

local function file_exists(path)
  local fh = io.open(path, "rb")
  if fh then fh:close(); return true end
  return false
end

local function find_upvalue(root, target_name, seen, depth)
  seen, depth = seen or {}, depth or 0
  if (type(root) ~= "function" and type(root) ~= "table") or seen[root] or depth > 6 then return nil end
  seen[root] = true
  if type(root) == "function" then
    for i = 1, 90 do
      local n, v = debug.getupvalue(root, i)
      if not n then break end
      if n == target_name then return v end
      if type(v) == "function" or type(v) == "table" then
        local found = find_upvalue(v, target_name, seen, depth + 1)
        if found ~= nil then return found end
      end
    end
  else
    for _, v in pairs(root) do
      if type(v) == "function" or type(v) == "table" then
        local found = find_upvalue(v, target_name, seen, depth + 1)
        if found ~= nil then return found end
      end
    end
  end
  return nil
end

local Vec = {}
Vec.__index = Vec
local function make_vec(x, y, z)
  return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, Vec)
end
function Vec:set(a, b, c)
  if type(a) == "table" then
    self.x, self.y, self.z = a.x or 0, a.y or 0, a.z or 0
  else
    self.x, self.y, self.z = a or 0, b or 0, c or 0
  end
  return self
end
function Vec:sub(a, b)
  if b then
    self.x, self.y, self.z = a.x - b.x, a.y - b.y, a.z - b.z
    return self
  end
  return make_vec(self.x - a.x, self.y - a.y, self.z - a.z)
end
function Vec:add(a)
  return make_vec(self.x + a.x, self.y + a.y, self.z + a.z)
end
function Vec:mul(s)
  self.x, self.y, self.z = self.x * s, self.y * s, self.z * s
  return self
end
function Vec:magnitude()
  return math.sqrt(self.x * self.x + self.y * self.y + self.z * self.z)
end
function Vec:normalize()
  local l = self:magnitude()
  if l > 1e-8 then self.x, self.y, self.z = self.x / l, self.y / l, self.z / l end
  return self
end
function Vec:distance_to_sqr(o)
  local dx, dy, dz = self.x - (o.x or 0), self.y - (o.y or 0), self.z - (o.z or 0)
  return dx * dx + dy * dy + dz * dz
end
function Vec:distance_to(o)
  return math.sqrt(self:distance_to_sqr(o))
end
function Vec:setHP(yaw, pitch)
  self.x, self.y, self.z = math.sin(yaw or 0), math.sin(pitch or 0), math.cos(yaw or 0)
  return self
end

local function make_env(extra)
  local env
  env = {
    _VERSION = _VERSION,
    assert = assert, error = error, ipairs = ipairs, pairs = pairs, next = next,
    tonumber = tonumber, tostring = tostring, type = type, pcall = pcall,
    setmetatable = setmetatable, getmetatable = getmetatable, rawget = rawget, rawset = rawset,
    rawequal = rawequal, select = select, unpack = unpack,
    math = math, string = string, table = table, debug = debug, io = io, os = os,
    MAX_COUNT_ID_SIZE = 65535, MAX_U32_TYPE_SIZE = 4294967295,
    printf = function() end,
    GetString = function(s) return s end,
    RegisterScriptCallback = function() end,
    SendScriptCallback = function() end,
    vector = function() return make_vec(0, 0, 0) end,
    vector_rotate_y = function(v, angle)
      local r = (angle or 0) * 0.017453292519943295
      local c, s = math.cos(r), math.sin(r)
      return make_vec(v.x * c - v.z * s, v.y, v.x * s + v.z * c)
    end,
    super = function() end,
    property_evaluator = { __init = function() end, evaluate = function() return false end },
    action_base = { __init = function() end, initialize = function() end, execute = function() end, finalize = function() end },
    world_property = function(k, v) return { k = k, v = v } end,
    object_binder = { __init = function() end, update = function() end },
    empty_table = function(t) if t then for k in pairs(t) do t[k] = nil end return t end return {} end,
  }
  env.class = function(cname)
    local cls = {}
    cls.__index = cls
    local mt = {
      __call = function(c, ...)
        local obj = setmetatable({}, c)
        if obj.__init then obj:__init(...) end
        return obj
      end,
    }
    setmetatable(cls, mt)
    env[cname] = cls
    return function(parent)
      if type(parent) == "table" then mt.__index = parent end
      return cls
    end
  end
  if extra then
    for k, v in pairs(extra) do env[k] = v end
  end
  env._G = env
  return env
end

local function load_script(path, env)
  local chunk = assert(loadfile(path))
  setfenv(chunk, env)
  chunk()
  return env
end

local function parse_ltx_sections(src)
  local secs, cur = {}, nil
  for line in src:gmatch("([^\r\n]+)") do
    local s = (line:match("^(.-)%s*;.*$") or line):match("^%s*(.-)%s*$")
    local sec_name, parent = s:match("^%[([^%]]+)%]%s*:%s*([%w_]+)")
    if not sec_name then sec_name = s:match("^%[([^%]]+)%]") end
    if sec_name then
      cur = { parent = parent, kv = {} }
      secs[sec_name] = cur
    elseif cur and s ~= "" then
      local k, v = s:match("^([%w_]+)%s*=%s*(.-)$")
      if k then cur.kv[k] = v:match("^%s*(.-)%s*$") end
    end
  end
  return secs
end

-- ============================================================================
-- 1. P0 #1: CNPP Surges, Psi-Storms & simulation_objects_props.ltx
-- ============================================================================
case("R31_1_cnpp_surges_psi_storms_and_props", function()
  local cur_lvl = "l12_stancia_2"
  local fake_gt = {
    get = function() return 2012, 5, 1, 12, 0, 0, 0 end,
    set = function() end,
    diffSec = function() return 1 end,
  }
  local surge_skips = 0
  local sm_env = make_env({
    level = {
      name = function() return cur_lvl end,
      get_time_factor = function() return 10 end,
      set_time_factor = function() end,
      set_weather_fx = function() end,
    },
    device = function() return { width = 1920, height = 1080 } end,
    sound_object = function() return { stop = function() end } end,
    alife_storage_manager = { get_state = function() return {} end },
    game_graph = function() return { levels = function() return function() return nil end end } end,
    game_ini = function() return { r_string_ex = function() return nil end } end,
    alife = function() return { level_name = function() return cur_lvl end } end,
    game = { get_game_time = function() return fake_gt end },
    axr_main = { config = { r_value = function(_, _, _, _, def) return def end } },
    xr_statistic = { inc_counter = function() end },
    level_weathers = {
      valid_levels = {
        l12_stancia = true, l12_stancia_2 = true, l13_generators = true, l11_hospital = true,
      },
      get_weather_manager = function() return { forced_weather_change_on_time_change = false } end,
    },
    ini_file = function()
      return {
        section_exist = function() return false end,
        line_exist = function() return false end,
        line_count = function() return 0 end,
      }
    end,
    xr_logic = { parse_condlist = function() return {} end, pick_section_from_condlist = function() return "true" end },
    utils = { save_var = function() end, debug = function() end },
    db = { actor = {} },
    math = setmetatable({ random = math.random }, { __index = math }),
  })
  load_script("gamedata/scripts/surge_manager.script", sm_env)
  local orig_skip_surge = sm_env.CSurgeManager.skip_surge
  sm_env.CSurgeManager.skip_surge = function(self, ...)
    surge_skips = surge_skips + 1
    if orig_skip_surge then pcall(orig_skip_surge, self, ...) end
  end
  sm_env.CSurgeManager.give_surge_hide_task = function() end
  sm_env.CSurgeManager.init_surge_covers = function() end
  sm_env.CSurgeManager.finalize = function() end

  for _, lvl in ipairs({ "l12_stancia_2", "l13_generators", "l11_hospital" }) do
    cur_lvl = lvl
    surge_skips = 0
    local sm = sm_env.CSurgeManager()
    sm.surge_time = 222
    sm:start(true)
    assert(surge_skips >= 1 and not sm.started, "surge_manager must skip surge on " .. lvl)
  end
  cur_lvl = "l12_stancia"
  surge_skips = 0
  local sm_ok = sm_env.CSurgeManager()
  sm_ok.surge_time = 222
  sm_ok:start(true)
  assert(surge_skips == 0 and sm_ok.started == true, "surge_manager must allow surge on l12_stancia")

  -- Psi-storm manager
  local psi_skips = 0
  local pm_env = make_env({
    level = {
      name = function() return cur_lvl end,
      get_time_factor = function() return 10 end,
      set_time_factor = function() end,
      set_weather_fx = function() end,
    },
    device = function() return { width = 1920, height = 1080 } end,
    sound_object = function() return { stop = function() end } end,
    alife_storage_manager = { get_state = function() return {} end },
    game_graph = function() return { levels = function() return function() return nil end end } end,
    game_ini = function() return { r_string_ex = function() return nil end } end,
    alife = function() return { level_name = function() return cur_lvl end } end,
    game = { get_game_time = function() return fake_gt end },
    axr_main = { config = { r_value = function(_, _, _, _, def) return def end } },
    xr_statistic = { inc_counter = function() end },
    level_weathers = {
      valid_levels = {
        l12_stancia = true, l12_stancia_2 = true, l13_generators = true, l11_hospital = true,
      },
      get_weather_manager = function() return { forced_weather_change_on_time_change = false } end,
    },
    surge_manager = { SurgeManager = { ini = {} }, CSurgeManager = {} },
    game_translators = {},
  })
  load_script("gamedata/scripts/psi_storm_manager.script", pm_env)
  pm_env.CPsiStormManager.skip_psi_storm = function(self)
    psi_skips = psi_skips + 1
    self.started = false
    self.finished = true
  end

  for _, lvl in ipairs({ "l12_stancia_2", "l13_generators", "l11_hospital" }) do
    cur_lvl = lvl
    psi_skips = 0
    local pm = pm_env.CPsiStormManager()
    pm:start(true)
    assert(psi_skips >= 1 and not pm.started, "psi_storm_manager must skip psi-storm on " .. lvl)
  end
  cur_lvl = "l12_stancia"
  psi_skips = 0
  local pm_ok = pm_env.CPsiStormManager()
  pm_ok:start(true)
  assert(psi_skips == 0 and pm_ok.started == true, "psi_storm_manager must allow psi-storm on l12_stancia")

  -- simulation_objects_props.ltx
  local props = parse_ltx_sections(read_all("gamedata/configs/misc/simulation_objects_props.ltx"))
  local aes = assert(props["aes_south_base"], "[aes_south_base] missing")
  assert(aes.kv.surge == "1", "[aes_south_base] must have surge = 1, got " .. tostring(aes.kv.surge))
  local sar_p = assert(props["sar_monolith_poltergeists"], "[sar_monolith_poltergeists] missing")
  assert(sar_p.parent == "default_lair" and sar_p.kv.surge == "0",
    "[sar_monolith_poltergeists] must remain default_lair with surge = 0")
end)

-- ============================================================================
-- 2. P0 #2: CNPP Graph Sync, Labs Protection, Warlab Orphans & sim_brain
-- ============================================================================
case("R31_2_cnpp_graph_sync_labs_warlab_and_sim_brain", function()
  local pack_env = make_env()
  load_script("gamedata/scripts/gw_location_pack_data.script", pack_env)

  assert(pack_env.level_links[18] and pack_env.level_links[18][24] == nil,
    "gw_location_pack_data.level_links[18][24] must be removed")
  assert(pack_env.level_links[24] and pack_env.level_links[24][18] == nil,
    "gw_location_pack_data.level_links[24][18] must be removed")
  assert(pack_env.level_links[17][24] == true and pack_env.level_links[18][25] == true,
    "valid CNPP bridge links 17<->24 and 18<->25 must remain intact")

  local labs_set = {}
  for _, lid in ipairs(pack_env.labs or {}) do labs_set[lid] = true end
  for _, req in ipairs({ 20, 21, 22, 23, 24, 25, 26, 29, 31 }) do
    assert(labs_set[req], "labs must include underground level " .. req .. " (Campfire Save Mode & forced-online)")
  end

  -- release_ids_manager must protect {24, 25, 26} in both removeLabsDefenceSquads() and hard_delete_meta_on_labs()
  local queued_squads, removed_meta_smarts = {}, {}
  local mock_squads = {
    [1020] = { id = 1020, current_action = 1 },
    [1024] = { id = 1024, current_action = 1 },
    [1025] = { id = 1025, current_action = 1 },
    [1026] = { id = 1026, current_action = 1 },
    [1031] = { id = 1031, current_action = 1 },
  }
  local mock_smarts = {
    [2020] = { id = 2020, m_game_vertex_id = 20 },
    [2024] = { id = 2024, m_game_vertex_id = 24 },
    [2025] = { id = 2025, m_game_vertex_id = 25 },
    [2026] = { id = 2026, m_game_vertex_id = 26 },
    [2031] = { id = 2031, m_game_vertex_id = 31 },
  }
  local meta_by_smart = {
    [2020] = { { faction = "monolith", npc_count = 3 } },
    [2024] = { { faction = "monolith", npc_count = 3 } },
    [2025] = { { faction = "monolith", npc_count = 3 } },
    [2026] = { { faction = "monolith", npc_count = 3 } },
    [2031] = { { faction = "monolith", npc_count = 3 } },
  }
  local rm_env = make_env({
    sim_tables = { labs = pack_env.labs, factions = {} },
    sim_offline_control = {
      squads_by_level = {
        [20] = { [1020] = true }, [24] = { [1024] = true },
        [25] = { [1025] = true }, [26] = { [1026] = true }, [31] = { [1031] = true },
      },
    },
    SIMBOARD = { smarts = { [2020] = {}, [2024] = {}, [2025] = {}, [2026] = {}, [2031] = {} } },
    alife = function() return { level_id = function() return 1 end } end,
    alife_object = function(id) return mock_squads[id] or mock_smarts[id] end,
    game_graph = function()
      return { vertex = function(_, gv) return { level_id = function() return gv end } end }
    end,
    IsSquad = function(o) return o ~= nil and mock_squads[o.id] ~= nil end,
    IsSmart = function(o) return o ~= nil and mock_smarts[o.id] ~= nil end,
    IsUniqSquad = function() return false end,
    sim_squad = { remove_squad = function(sq) queued_squads[sq.id] = true end },
    sim_garrison_pack = {
      get_meta_entries = function(sid) return meta_by_smart[sid] or {} end,
      is_combat_meta_entry = function() return true end,
      remove_meta_entry = function(sm, idx)
        removed_meta_smarts[sm.id] = (removed_meta_smarts[sm.id] or 0) + 1
        table.remove(meta_by_smart[sm.id], idx)
        return true
      end,
    },
  })
  load_script("gamedata/scripts/release_ids_manager.script", rm_env)
  local rm_squads_fn = assert(find_upvalue(rm_env.execute_destroy_callback, "removeLabsDefenceSquads"))
  local rm_proc_fn = assert(find_upvalue(rm_env.execute_destroy_callback, "process_pending_squad_removals"))
  local rm_meta_fn = assert(find_upvalue(rm_env.execute_destroy_callback, "hard_delete_meta_on_labs"))
  rm_squads_fn()
  rm_proc_fn(32)
  assert(queued_squads[1020] and queued_squads[1031], "removeLabsDefenceSquads must clean non-protected labs 20, 31")
  assert(not queued_squads[1024] and not queued_squads[1025] and not queued_squads[1026],
    "removeLabsDefenceSquads must protect levels 24, 25, 26")
  local rm_meta_cnt = rm_meta_fn(24)
  assert(rm_meta_cnt == 2 and removed_meta_smarts[2020] == 1 and removed_meta_smarts[2031] == 1,
    "hard_delete_meta_on_labs must clean non-protected labs 20, 31")
  assert(not removed_meta_smarts[2024] and not removed_meta_smarts[2025] and not removed_meta_smarts[2026],
    "hard_delete_meta_on_labs must protect levels 24, 25, 26")

  local sar = assert(pack_env.uniqueSmarts and pack_env.uniqueSmarts["sar_monolith_general"],
    "uniqueSmarts must include sar_monolith_general")
  assert(sar[1] == 1 and sar[2] == 1, "sar_monolith_general uniqueSmarts must declare trader + mechanic")

  -- sim_brain EXCLUDED_MUTANT_LEVELS
  local sb_env = make_env({
    ini_file = function() return { r_bool_ex = function(_, _, _, d) return d end } end,
    axr_main = { config = { r_value = function(_, _, _, _, def) return def end } },
    gw_location_pack_data = pack_env,
    alife = function() return { level_name = function(_, id) return id == 26 and "l13u_warlab" or "zaton" end } end,
    sim_tables = { active_factions = {} },
    utils = { debug = function() end },
  })
  load_script("gamedata/scripts/sim_brain.script", sb_env)
  local excl = find_upvalue(sb_env, "EXCLUDED_MUTANT_LEVELS")
  assert(type(excl) == "table" and excl["l13u_warlab"] == true,
    "sim_brain EXCLUDED_MUTANT_LEVELS must include l13u_warlab")
  assert(excl["l12u_sarcofag"] == true and excl["l12u_control_monolith"] == true and excl["l11_hospital"] == true,
    "sim_brain EXCLUDED_MUTANT_LEVELS must preserve existing underground exclusions")

  -- Orphan warlab_s1 / warlab_s2 removed
  assert(not file_exists("gamedata/configs/scripts/warlab/smart/warlab_s1.ltx"),
    "orphan warlab_s1.ltx must be removed from repo")
  assert(not file_exists("gamedata/configs/scripts/warlab/smart/warlab_s2.ltx"),
    "orphan warlab_s2.ltx must be removed from repo")
end)

-- ============================================================================
-- 3. P0 #3: Mixed Mutant Combat Release, Facer Mutant Ban & Panic Guards
-- ============================================================================
case("R31_3_mixed_mutant_combat_facer_and_panic", function()
  -- (a) gw_squad_combat mixed mutant + stalker fight & telekinetic release
  local orig_is_monster = _G.IsMonster
  local orig_clsid = _G.clsid
  _G.clsid = setmetatable({
    burer_s = 8101,
    poltergeist_s = 8102,
    controller_s = 8103,
    bloodsucker_s = 8104,
  }, { __index = orig_clsid or {} })

  local _, men = F.squad("r31_mixed", 500, 0, 2, 1)
  local _, foes = F.enemies(500, 40, 1)
  local npc, stalker_foe = men[1], foes[1]
  F.engage(men, foes)
  F.tick(men, 250)
  local sc = F.scheme(npc)
  assert(sc.active and sc.ev:evaluate() == true, "precondition: fighter in gw_squad_combat vs distant stalker")

  local function mk_mutant(id, x, z, cls, sec)
    local m = {
      _id = id, _name = sec .. "_" .. id, pos = F.vec(x, z),
      _cls = cls, _sec = sec, is_monster = true, side = "monster",
      alive = function(self) return not self.dead end,
      id = function(self) return self._id end,
      name = function(self) return self._name end,
      position = function(self) return vector():set(self.pos) end,
      clsid = function(self) return self._cls end,
      section = function(self) return self._sec end,
      relation = function() return 2 end,
      wounded = function() return false end,
    }
    return m
  end

  _G.IsMonster = function(o) return type(o) == "table" and o.is_monster == true end

  -- Close mutant (12m) visible in memory_visible_objects while best_enemy is stalker -> release to engine
  local close_dog = mk_mutant(990001, 500, 12, 8104, "dog_strong")
  local orig_vis = npc.memory_visible_objects
  npc.memory_visible_objects = function()
    local done = false
    return function()
      if done then return nil end
      done = true
      return { object = function() return close_dog end, level_time = F.time() }
    end
  end
  assert(sc.ev:evaluate() == false,
    "mixed fight with visible living mutant <18m must release fighter to engine combat even when best_enemy is stalker")

  -- Distant telekinetic mutant (35m) visible while best_enemy is stalker -> release
  local burer = mk_mutant(990002, 500, 35, _G.clsid.burer_s, "burer_normal")
  npc.memory_visible_objects = function()
    local done = false
    return function()
      if done then return nil end
      done = true
      return { object = function() return burer end, level_time = F.time() }
    end
  end
  assert(sc.ev:evaluate() == false,
    "mixed fight with telekinetic mutant <45-50m must release fighter to engine combat")

  -- Telekinetic mutant far away (70m) does NOT falsely abort stalker fight
  burer.pos = F.vec(500, 70)
  assert(sc.ev:evaluate() == true,
    "distant telekinetic mutant (>55m) must not release fighter from stalker combat")

  -- Mutant as best_enemy: 17m (<20m) releases, and burer 40m (<50m) releases
  npc.memory_visible_objects = orig_vis
  npc.enemy = close_dog
  close_dog.pos = F.vec(500, 17)
  assert(sc.ev:evaluate() == false, "monster best_enemy <20m must release to engine combat")
  npc.enemy = burer
  burer.pos = F.vec(500, 40)
  assert(sc.ev:evaluate() == false, "telekinetic monster best_enemy <50m must release to engine combat")
  npc.enemy = stalker_foe

  -- Hit callback from monster wakes squad awareness without crashing or registering monster as cover target
  local cb = F.callbacks.npc_on_hit_callback
  if cb then
    cb(npc, 0.1, F.vec(0, 1), close_dog, 1)
  end

  _G.IsMonster = orig_is_monster
  _G.clsid = orig_clsid

  -- (b) xrs_facer: disallow rifle-butt melee on mutants when firearm ready; preserve unarmed/stalker/zombied
  local tg = 200000
  local vars = {}
  local f_env = make_env({
    time_global = function() return tg end,
    IsStalker = function(o, c) local k = c or (o and o:clsid()); return k == 100 or k == 200 end,
    IsMonster = function(o, c) local k = c or (o and o:clsid()); return k == 101 end,
    IsWounded = function(o) return o and o._wounded == true end,
    IsWeapon = function(o) return o and o._weapon == true end,
    game_object = { enemy = 2, friend = 0 },
    move = { stand = 0, standing = 1, run = 2 },
    anim = { free = 1, danger = 2 },
    look = { fire_point = 1, path_dir = 2 },
    object = { aim1 = 1, idle = 0 },
    clsid = { script_stalker = 100 },
    stalker_ids = { property_alive = 1, action_combat_planner = 10, action_danger_planner = 11 },
    xr_evaluators_id = { sidor_wounded_base = 20, state_mgr = 30 },
    xr_actions_id = { alife = 40, state_mgr = 50, stohe_meet_base = 60 },
    state_mgr = { combat_action_ids = {} },
    ranks = { get_obj_rank_name = function() return "veteran" end },
    xr_combat_ignore = { is_enemy = function() return true end },
    level = { add_cam_effector = function() end },
    gw_zombied = { is_rising = function() return false end },
    gw_squad_combat = { on_ladder_now = function() return nil end },
    alun_utils = {
      get_rank_list = function() return { "veteran" } end,
      parse_list = function() return {} end,
      safe_bone_pos = function(o) local p = o:position(); return make_vec(p.x, p.y + 1.5, p.z) end,
      is_actor = function() return false end,
      get_sound = function() return { play_at_pos = function() end } end,
    },
    utils = {
      load_var = function(o, k, d) local t = vars[o:id()]; return t and t[k] ~= nil and t[k] or d end,
      save_var = function(o, k, v) vars[o:id()] = vars[o:id()] or {}; vars[o:id()][k] = v end,
      level_vertex_position = function() return make_vec(0, 0, 2) end,
      send_to_nearest_accessible_vertex = function() end,
    },
    ini_file = function()
      return {
        section_exist = function(_, s) return s == "veteran" or s == "zombied" end,
        r_bool_ex = function(_, s, k, d) if s == "plugin" and k == "enable" then return true end return d == nil and true or d end,
        r_float_ex = function(_, s, k)
          if s == "plugin" and k == "check_period" then return 1500 end
          return ({ power = 40, min_delay = 6000, k_mutant = 3.0, k_friend = 0, k_stalker = 1.5, k_actor = 0.5 })[k]
        end,
      }
    end,
    db = { storage = {} },
    hit = setmetatable({ strike = 1, wound = 2 }, { __call = function() return { bone = function() end } end }),
  })
  load_script("gamedata/scripts/xrs_facer.script", f_env)
  f_env.on_game_start()

  local function mk_facer_npc(id, comm, cls, pos, wpn)
    local o = { _id = id, _comm = comm, _cls = cls, _pos = pos, _wpn = wpn, _be = nil, _see = true, health = 1.0 }
    function o:id() return self._id end
    function o:name() return "fn_" .. self._id end
    function o:character_community() return self._comm end
    function o:clsid() return self._cls end
    function o:alive() return true end
    function o:position() return self._pos end
    function o:best_enemy() return self._be end
    function o:active_item() return self._wpn end
    function o:best_weapon() return self._wpn end
    function o:weapon_unstrapped() return self._wpn ~= nil end
    function o:see() return self._see end
    function o:relation() return 2 end
    function o:level_vertex_id() return 100 end
    function o:accessible() return true end
    f_env.db.storage[id] = { object = o }
    return o
  end

  local ready_wpn = { _weapon = true, get_state = function() return 1 end, get_ammo_in_magazine = function() return 20 end }
  local reload_wpn = { _weapon = true, get_state = function() return 7 end, get_ammo_in_magazine = function() return 0 end }
  local mutant = mk_facer_npc(802, "monster", 101, make_vec(0, 0, 1.2), nil)
  local foe_st = mk_facer_npc(803, "bandit", 100, make_vec(0, 0, 1.2), ready_wpn)
  local stalker = mk_facer_npc(801, "csky", 100, make_vec(0, 0, 0), ready_wpn)
  local ev_facer = f_env.evaluator_facer(stalker, "facer_ev", { check_time = 0 })
  ev_facer.object = stalker
  ev_facer.st.check_time = 0
  ev_facer.st.abtime = 0

  stalker._be = mutant
  assert(ev_facer:evaluate() == false, "xrs_facer must disallow melee on mutant when firearm is ready")
  tg = tg + 2000
  stalker._wpn = reload_wpn
  assert(ev_facer:evaluate() == true, "xrs_facer must still allow melee on mutant when firearm is not ready/empty")
  vars[801] = nil
  tg = tg + 2000
  stalker._wpn = ready_wpn
  stalker._be = foe_st
  assert(ev_facer:evaluate() == true, "xrs_facer must keep armed CQB melee vs stalker <1.5m with see")
  vars[801] = nil
  local zomb = mk_facer_npc(804, "zombied", 100, make_vec(0, 0, 0), ready_wpn)
  local ev_zomb = f_env.evaluator_facer(zomb, "facer_z", { check_time = 0 })
  ev_zomb.object = zomb
  ev_zomb.st.check_time = 0
  ev_zomb.st.abtime = 0
  zomb._be = mk_facer_npc(805, "monster", 101, make_vec(0, 0, 2.2), nil)
  assert(ev_zomb:evaluate() == true, "xrs_facer zombied melee branch (<5.3) must stay intact")

  -- (c) axr_stalker_panic: disabled in gw_squad_combat & safe on nil memory_position
  local gw_active = true
  local p_env = make_env({
    time_global = function() return tg end,
    IsMonster = function(o) return o and o._mon == true end,
    IsStalker = function(o) return o and o._mon ~= true end,
    IsWounded = function() return false end,
    clsid = { bloodsucker_s = 501, pseudodog_s = 502, burer_s = 503, chimera_s = 504,
      controller_s = 505, fracture_s = 506, poltergeist_s = 507, gigant_s = 508,
      snork_s = 509, psy_dog_s = 510, psy_dog_phantom_s = 511 },
    ranks = { get_obj_rank_name = function() return "novice" end },
    game_object = { enemy = 2, level_path = 1 },
    move = { standing = 1, crouch = 2, run = 2, walk = 1 },
    anim = { panic = 2, danger = 1 },
    look = { path_dir = 1 },
    state_mgr = { set_state = function() end },
    alun_utils = { safe_bone_pos = function(o) return o:position() end, debug_write = function() end, is_actor = function() return false end },
    xr_combat_ignore = { is_enemy = function() return true end },
    utils = { level_vertex_position = function() return make_vec(10, 0, 10) end },
    level = {
      high_cover_in_direction = function() return 1.0 end,
      vertex_in_direction = function() return 101 end,
    },
    gw_squad_combat = {
      active_role = function() return gw_active and "attack" or nil end,
      combat_active = function() return gw_active end,
      squad_fighting = function() return gw_active end,
    },
    db = { storage = {}, used_level_vertex_ids = {} },
    stalker_ids = { property_alive = 1, property_danger = 2, property_anomaly = 3,
      action_combat_planner = 10, action_danger_planner = 11 },
    xr_evaluators_id = { sidor_wounded_base = 20, wounded_exist = 21 },
    xr_actions_id = { state_mgr = 30, alife = 40 },
    xr_danger = { actid = 50 },
    schemes = {},
  })
  load_script("gamedata/scripts/axr_stalker_panic.script", p_env)
  local bs = {
    _mon = true, _id = 910,
    id = function(s) return s._id end,
    alive = function() return true end,
    position = function() return make_vec(0, 0, 5) end,
    clsid = function() return p_env.clsid.bloodsucker_s end,
    name = function() return "bs" end,
  }
  local p_npc = {
    _id = 909,
    id = function(s) return s._id end,
    name = function() return "novice_stalker" end,
    alive = function() return true end,
    position = function() return make_vec(0, 0, 0) end,
    game_vertex_id = function() return 1 end,
    level_vertex_id = function() return 100 end,
    direction = function() return make_vec(0, 0, 1) end,
    level_vertex_id = function() return 100 end,
    accessible = function() return true end,
    accessible_nearest = function(_, p) return 101, p end,
    best_enemy = function() return bs end,
    best_danger = function() return nil end,
    active_item = function() return nil end,
    best_weapon = function() return nil end,
    relation = function() return 2 end,
    see = function() return false end,
    memory_position = function() return nil end,
    memory_visible_objects = function() return function() return nil end end,
    memory_sound_objects = function() return function() return nil end end,
    path_type = function() return 1 end,
    set_path_type = function() end,
    set_dest_level_vertex_id = function() end,
    body_state = function() return 1 end,
  }
  p_env.db.storage[909] = { object = p_npc }
  p_env.db.storage[910] = { object = bs }
  local p_st = { target_id = 910 }
  local p_ev = p_env.evaluator_stalker_panic(p_npc, "eva_panic", p_st)
  p_ev.object = p_npc
  gw_active = true
  assert(p_ev:evaluate() == false, "axr_stalker_panic must NOT trigger inside gw_squad_combat squad")
  gw_active = false
  assert(p_ev:evaluate() == true, "axr_stalker_panic must still trigger for non-squad novice vs bloodsucker")

  local p_act = p_env.action_stalker_panic(p_npc, "act_panic", p_st)
  p_act.object = p_npc
  p_act:execute() -- must not crash when see == false and memory_position(enemy) == nil
end)

-- ============================================================================
-- 4. P0 #4: gulag_general.script must NOT call math.randomseed
-- ============================================================================
case("R31_4_gulag_general_no_randomseed", function()
  local rs_calls = 0
  local spy_math = setmetatable({
    randomseed = function() rs_calls = rs_calls + 1 end,
  }, { __index = math })
  local gg_env = make_env({
    math = spy_math,
    os = { time = function() return 123456 end },
    db = { dynamic_ltx = {} },
    game_graph = function() return { vertex = function() return { level_id = function() return 1 end } end } end,
    alife = function() return { level_name = function() return "zaton" end } end,
    create_ini_file = function(s) return { _raw = s } end,
    ini_file = function()
      return {
        section_exist = function() return false end,
        r_string_ex = function() return nil end,
        r_bool_ex = function(_, _, _, d) return d end,
        r_float_ex = function() return nil end,
      }
    end,
    ini_file_ex = function()
      return {
        section_exist = function() return false end,
        r_string_ex = function() return nil end,
        r_bool_ex = function(_, _, _, d) return d end,
      }
    end,
    utils = {
      level_patrol_path_exists = function(p) return p == "g_test_guard_1_walk" or p == "g_test_guard_1_look" end,
    },
    xr_logic = { parse_condlist = function() return {} end },
    gw_squad_combat = { sentry_settings = function() return nil end },
  })
  load_script("gamedata/scripts/gulag_general.script", gg_env)
  local smart = {
    name = function() return "g_test" end,
    ini = nil,
  }
  gg_env.load_job(smart)
  assert(rs_calls == 0, "gulag_general init_guard_jobs must NOT call math.randomseed, got " .. rs_calls)

  local gg_src = read_all("gamedata/scripts/gulag_general.script")
  local guard_fn = assert(gg_src:match("local function init_guard_jobs.-(\r?\nend)"), "init_guard_jobs missing")
  local body = gg_src:match("(local function init_guard_jobs.-\r?\nend)")
  assert(not body:find("math.randomseed", 1, true), "init_guard_jobs source must not contain math.randomseed")
end)

-- ============================================================================
-- 5. P1 #6: gw_squad_tactics BaS Snipers, Shotguns, WP_RPG7 & rpg_safe_blast
-- ============================================================================
case("R31_5_weapons_bas_rpg7_and_safety", function()
  local mock_kinds = {
    wpn_custom_sniper = "w_sniper",
    wpn_custom_shotty = "w_shotgun",
    wpn_custom_smg = "w_smg",
    wpn_custom_pistol = "w_pistol",
  }
  local t_env = make_env({
    time_global = function() return 50000 end,
    clsid = {
      wpn_svu = 11, wpn_svu_s = 12, wpn_svd = 13, wpn_svd_s = 14,
      wpn_vintorez = 15, wpn_vintorez_s = 16,
      wpn_bm16 = 21, wpn_bm16_s = 22, wpn_shotgun = 23, wpn_shotgun_s = 24,
      wpn_auto_shotgun = 25, wpn_auto_shotgun_s = 26,
      wpn_pm = 31, wpn_ak74 = 32,
      wpn_rpg7 = 41, wpn_rpg7_s = 42,
    },
    IsWeapon = function() return true end,
    IsSniper = function(w) return w and w._is_sniper == true end,
    IsStalker = function(o) return o and o._stalker == true end,
    IsMonster = function() return false end,
    IsWounded = function() return false end,
    game_object = { enemy = 2, friend = 0 },
    rq_target = { rqtStatic = 2 },
    db = { storage = {}, OnlineStalkers = {}, actor = nil },
    level = {},
    system_ini = function()
      return {
        section_exist = function(_, s) return mock_kinds[s] ~= nil end,
        line_exist = function(_, s, k) return mock_kinds[s] ~= nil and k == "kind" end,
        r_string_ex = function(_, s, k) return k == "kind" and mock_kinds[s] or nil end,
        r_float_ex = function() return nil end,
      }
    end,
    ini_file = function() return { r_float_ex = function() return nil end, r_bool_ex = function(_, _, _, d) return d end } end,
  })

  -- Ray pick & level.ray_pick_cover that hit wall at wall_x
  local wall_x = nil
  t_env.level.ray_pick_cover = function(from, dir, range)
    if wall_x and from and dir and range then
      local x0, x1 = from.x, from.x + dir.x * range
      if (x0 < wall_x and x1 > wall_x) or (x1 < wall_x and x0 > wall_x) then
        return math.abs(wall_x - from.x)
      end
    end
    return -1
  end
  t_env.ray_pick = function()
    local rp = {}
    function rp:set_position(p) self.p = make_vec(p.x, p.y, p.z) end
    function rp:set_direction(d) self.d = make_vec(d.x, d.y, d.z) end
    function rp:set_range(r) self.r = r end
    function rp:set_flags() end
    function rp:query()
      if wall_x and self.p and self.d and self.r then
        local x0, x1 = self.p.x, self.p.x + self.d.x * self.r
        if (x0 < wall_x and x1 > wall_x) or (x1 < wall_x and x0 > wall_x) then
          return true
        end
      end
      return false
    end
    function rp:get_distance() return wall_x and math.abs(wall_x - self.p.x) or self.r end
    return rp
  end

  load_script("gamedata/scripts/gw_squad_tactics.script", t_env)
  t_env.configure(t_env.ini_file())

  local function mk_wpn(sec, cid, is_sniper)
    return {
      section = function() return sec or "" end,
      clsid = function() return cid end,
      _is_sniper = is_sniper,
    }
  end

  -- BaS snipers (true bolt/semi only; R33: full-auto rifles classify as "rifle")
  local bas_snipers = {
    "wpn_svu", "wpn_sv98", "wpn_awm", "wpn_wa2000",
    "wpn_vpo101", "wpn_mjolnir", "wpn_custom_sniper",
    -- WP_ASHTG / WP_PM BaS snipers (Gate 2 repair)
    "wpn_k98_mod", "wpn_kar98_retrotac", "wpn_karabiner98k", "wpn_karabiner98k_silen98",
    "wpn_sks_b", "wpn_sks_molot", "wpn_sks_tac", "wpn_m24",
    "wpn_vssk",
  }
  for _, sec in ipairs(bas_snipers) do
    local w = mk_wpn(sec, 32)
    assert(t_env.weapon_kind(w) == "sniper" and t_env.is_sniper(w) == true,
      sec .. " must classify as sniper via weapon_kind and is_sniper")
  end
  local full_auto_rifles = {
    "wpn_g3sg1", "wpn_vintorez_isg", "wpn_vintorez_m1",
    "wpn_mk14", "wpn_amb17", "wpn_type63", "wpn_type63_pu",
  }
  for _, sec in ipairs(full_auto_rifles) do
    local w = mk_wpn(sec, 32)
    assert(t_env.weapon_kind(w) == "rifle" and t_env.is_sniper(w) == false,
      sec .. " (full-auto rifle) must classify as rifle with is_sniper==false")
  end
  local lmg_sounds = mk_wpn("wpn_m240_sounds", 32)
  assert(t_env.weapon_kind(lmg_sounds) == "lmg" and not t_env.is_sniper(lmg_sounds),
    "wpn_m240_sounds must remain lmg (must not false-match m24 sniper)")

  local mag_shotguns = { "wpn_aa12", "wpn_usas12", "wpn_vepr", "wpn_vr80", "wpn_custom_shotty" }
  for _, sec in ipairs(mag_shotguns) do
    local w = mk_wpn(sec, 32)
    assert(t_env.weapon_kind(w) == "shotgun", sec .. " must classify as shotgun")
  end

  assert(t_env.weapon_kind(mk_wpn("wpn_custom_smg", 32)) == "smg", "system_ini kind w_smg -> smg")
  assert(t_env.weapon_kind(mk_wpn("wpn_custom_pistol", 32)) == "pistol", "system_ini kind w_pistol -> pistol")

  local rpg_by_cls = mk_wpn("wpn_rpg7", t_env.clsid.wpn_rpg7)
  local rpg_by_sec = mk_wpn("wpn_rpg7", nil)
  assert(t_env.weapon_kind(rpg_by_cls) == "rpg" and not t_env.is_sniper(rpg_by_cls), "WP_RPG7 must classify as rpg")
  assert(t_env.weapon_kind(rpg_by_sec) == "rpg", "wpn_rpg7 section must classify as rpg")
  assert(t_env.shoot_range(rpg_by_cls) >= 110, "RPG shoot_range must be >= 110")

  -- Mock sec == "" isolation
  local mock_sniper = mk_wpn("", nil, true)
  local mock_rifle = mk_wpn("", nil, false)
  assert(t_env.weapon_kind(mock_sniper) == "sniper", "mock sec=='' with IsSniper=true must be sniper")
  assert(t_env.weapon_kind(mock_rifle) == "rifle", "mock sec=='' with IsSniper=false must NOT be poisoned")

  -- rpg_safe_blast tests
  local shooter = {
    _id = 101, _stalker = true,
    id = function(s) return s._id end,
    alive = function() return true end,
    position = function() return make_vec(0, 0, 0) end,
    game_vertex_id = function() return 1 end,
    level_vertex_id = function() return 100 end,
    relation = function(_, o) return o._id == 102 and 0 or 2 end,
  }
  local ally = {
    _id = 102, _stalker = true, _pos = make_vec(0, 0, 80),
    id = function(s) return s._id end,
    alive = function() return true end,
    position = function(s) return s._pos end,
    relation = function() return 0 end,
  }
  t_env.db.OnlineStalkers = { 101, 102 }
  t_env.db.storage[101] = { object = shooter }
  t_env.db.storage[102] = { object = ally }

  -- (1) Self-distance < 15m -> unsafe
  assert(t_env.rpg_safe_blast(shooter, make_vec(0, 0, 12), 51000) == false,
    "rpg_safe_blast must reject target < 15m from shooter")
  -- (2) Clean 30m shot with ally far away -> safe
  assert(t_env.rpg_safe_blast(shooter, make_vec(0, 0, 30), 52000) == true,
    "rpg_safe_blast must allow >=15m shot with no allies in blast/frag zone")
  -- (3) Ally within 9m even behind solid wall -> unsafe
  ally._pos = make_vec(6, 0, 30)
  wall_x = 3
  assert(t_env.rpg_safe_blast(shooter, make_vec(0, 0, 30), 53000) == false,
    "rpg_safe_blast must reject ally within 9m blast radius even behind wall")
  -- (4) Ally at 20m (<36m) with clear LOS -> unsafe
  ally._pos = make_vec(20, 0, 30)
  wall_x = nil
  assert(t_env.rpg_safe_blast(shooter, make_vec(0, 0, 30), 54000) == false,
    "rpg_safe_blast must reject ally within 36m frag radius with clear LOS")
  -- (5) Ally at 20m (<36m) behind solid wall -> safe
  wall_x = 10
  assert(t_env.rpg_safe_blast(shooter, make_vec(0, 0, 30), 55000) == true,
    "rpg_safe_blast must allow shot when ally >9m and <36m is shielded by solid wall")

  -- (6) gw_squad_combat: RPG wielder at <15m does not fire RPG
  local _, men = F.squad("r31_rpg", 1200, 0, 1, 1)
  local _, foes = F.enemies(1200, 10, 1)
  local rpg_npc = men[1]
  rpg_npc.weapon_name = "wpn_rpg7"
  local fire_calls = 0
  local orig_set_item = rpg_npc.set_item
  rpg_npc.set_item = function(self, act, ...)
    if act == (object and object.fire1 or 2) then fire_calls = fire_calls + 1 end
    if orig_set_item then return orig_set_item(self, act, ...) end
  end
  F.engage(men, foes)
  F.tick(men, 250)
  assert(fire_calls == 0, "RPG wielder within 15m of enemy must suppress fire1")

  -- (7) RPG backup weapon retention across state_mgr + answer_posture / ladder_fire / drive_entry guards
  local FIGHT_r5 = assert(find_upvalue(M.on_game_start, "FIGHT"), "FIGHT missing")
  local bak_wpn = {
    id = function() return 88001 end,
    section = function() return "wpn_ak74" end,
    get_state = function() return 1 end,
    get_ammo_in_magazine = function() return 30 end,
    get_ammo_total = function() return 90 end,
  }
  local rpg_wpn_obj = {
    id = function() return 88002 end,
    section = function() return "wpn_rpg7" end,
    get_state = function() return 1 end,
    get_ammo_in_magazine = function() return 1 end,
    get_ammo_total = function() return 2 end,
  }
  local switched_items = {}
  local bak_npc = {
    _id = 88010, pos = F.vec(1250, 0),
    id = function(s) return s._id end,
    position = function(s) return vector():set(s.pos) end,
    best_weapon = function() return rpg_wpn_obj end,
    active_item = function(s) return s._act or rpg_wpn_obj end,
    weapon_unstrapped = function() return true end,
    weapon_strapped = function() return false end,
    is_weapon_going_to_be_strapped = function() return false end,
    iterate_inventory = function(_, fn) fn(nil, rpg_wpn_obj); fn(nil, bak_wpn) end,
    set_item = function(_, act, it) switched_items[#switched_items + 1] = { act = act, item = it } end,
  }
  -- While still holding RPG <15m, answer_posture refuses fire
  assert(FIGHT_r5.answer_posture(bak_npc, F.vec(1250, 10), F.time(), true) == nil,
    "FIGHT.answer_posture must reject RPG fire <15m")
  -- try_switch_rpg_backup records backup & equips bak_wpn; state_mgr_weapon.effective_best_weapon retains it
  local orig_object = _G.object
  _G.object = _G.object or { idle = 1, fire1 = 2, aim1 = 4 }
  local st_bak = {}
  local switched_ok = FIGHT_r5.try_switch_rpg_backup(bak_npc, st_bak, F.time())
  _G.object = orig_object
  assert(switched_ok == true, "FIGHT.try_switch_rpg_backup must switch to non-RPG backup")
  assert(#switched_items == 1 and switched_items[1].item == bak_wpn,
    "try_switch_rpg_backup must call set_item(aim1, bak_wpn)")
  assert(M.rpg_backup_weapon(bak_npc) == bak_wpn,
    "gw_squad_combat.rpg_backup_weapon must return active non-RPG backup")

  local smw_bak_env = make_env({
    gw_squad_combat = M,
    state_lib = { states = { threat_fire = { weapon = "fire" }, assault = { weapon = "unstrapped" } } },
    IsWeapon = function(w) return w == bak_wpn or w == rpg_wpn_obj end,
    db = { storage = { [88010] = {} } },
    system_ini = function() return { section_exist = function() return false end } end,
  })
  load_script("gamedata/scripts/state_mgr_weapon.script", smw_bak_env)
  assert(smw_bak_env.effective_best_weapon(bak_npc) == bak_wpn,
    "state_mgr_weapon.effective_best_weapon must retain non-RPG backup instead of reverting to best_weapon RPG")
  bak_npc._act = bak_wpn
  local ev_smw = smw_bak_env.eva_state_mgr_weapon("ev_w", { target_state = "threat_fire" })
  ev_smw.object = bak_npc
  assert(ev_smw:evaluate() == true,
    "eva_state_mgr_weapon must accept equipped backup rifle across state_mgr ticks")

  -- Verify ladder_fire, wait-support (drive_entry), and attack/defense fire paths guard with rpg_fire_allowed
  local gsc_src_r5 = read_all("gamedata/scripts/gw_squad_combat.script")
  assert(gsc_src_r5:find("if aim and not FIGHT.rpg_fire_allowed(npc, aim, tg)", 1, true),
    "ladder_fire path must guard aim with FIGHT.rpg_fire_allowed")
  assert(gsc_src_r5:find("if answer and (not FIGHT.rpg_fire_allowed(npc, focus, tg)", 1, true),
    "drive_entry wait-support path must guard answer with FIGHT.rpg_fire_allowed")
end)

-- ============================================================================
-- 6. P1 #7: [fire_queue_params] & Check A 550-700ms Timeout
-- ============================================================================
case("R31_6_fire_queue_params_and_check_a_timeout", function()
  -- (a) state_mgr_weapon.get_queue_params reads [fire_queue_params] and preserves rank aim_time
  local queue_ini_vals = {
    pstl_min_queue_size_close = 2, pstl_max_queue_size_close = 2,
    pstl_min_queue_interval_close = 100, pstl_max_queue_interval_close = 100,
    snp_min_queue_size_far = 1, snp_max_queue_size_far = 1,
    snp_min_queue_interval_far = 950, snp_max_queue_interval_far = 950,
    auto_min_queue_size_medium = 4, auto_max_queue_size_medium = 4,
    auto_min_queue_interval_medium = 220, auto_max_queue_interval_medium = 220,
    mchg_min_queue_size_far = 6, mchg_max_queue_size_far = 6,
    mchg_min_queue_interval_far = 140, mchg_max_queue_interval_far = 140,
    shtg_min_queue_size_close = 1, shtg_max_queue_size_close = 1,
    shtg_min_queue_interval_close = 400, shtg_max_queue_interval_close = 400,
  }
  local has_fqp = true
  local wpn_sec, wpn_cls, wpn_id = "wpn_svu", 11, 501
  local cur_aim, enemy_z = 350, 45
  local w_env = make_env({
    clsid = { wpn_svu = 11, wpn_ak74 = 12, wpn_pm = 13, wpn_shotgun = 14 },
    db = { storage = { [701] = {} } },
    gw_squad_tactics = {
      weapon_kind = function(w)
        local s = w:section()
        if s == "wpn_svu" then return "sniper"
        elseif s == "wpn_pk" then return "lmg"
        elseif s == "wpn_pm" then return "pistol"
        elseif s == "wpn_toz" then return "shotgun"
        end
        return "rifle"
      end,
    },
    system_ini = function()
      return {
        section_exist = function(_, s) return has_fqp and s == "fire_queue_params" end,
        line_exist = function(_, s, k) return s == "fire_queue_params" and queue_ini_vals[k] ~= nil end,
        r_float_ex = function(_, s, k) return s == "fire_queue_params" and queue_ini_vals[k] or nil end,
        r_u32_ex = function(_, s, k) return s == "fire_queue_params" and queue_ini_vals[k] or nil end,
      }
    end,
  })
  load_script("gamedata/scripts/state_mgr_weapon.script", w_env)

  local wpn = {
    section = function() return wpn_sec end,
    clsid = function() return wpn_cls end,
    id = function() return wpn_id end,
  }
  local enemy = { position = function() return make_vec(0, 0, enemy_z) end }
  local npc = {
    id = function() return 701 end,
    position = function() return make_vec(0, 0, 0) end,
    game_vertex_id = function() return 1 end,
    level_vertex_id = function() return 100 end,
    best_weapon = function() return wpn end,
    best_enemy = function() return enemy end,
    aim_time = function(_, _, val)
      if val ~= nil then cur_aim = val end
      return cur_aim
    end,
  }

  local qs, qi = w_env.get_queue_params(npc, {}, { 8, 150, 0 })
  assert(qs == 1 and qi == 950, "sniper far must use snp_*_far (1, 950), got " .. tostring(qs) .. "," .. tostring(qi))
  assert(cur_aim == 0 and w_env.db.storage[701].old_aim_time == 350,
    "fire_queue_params path must honor override[3]==0 while saving old_aim_time=350")
  qs, qi = w_env.get_queue_params(npc, {}, { 8, 150 })
  assert(cur_aim == 350 and w_env.db.storage[701].old_aim_time == nil,
    "fire_queue_params path must restore old_aim_time=350 when override[3]==nil")

  wpn_sec, wpn_cls, enemy_z = "wpn_pk", 12, 45
  qs, qi = w_env.get_queue_params(npc, {}, { 8, 150, 0 })
  assert(qs == 6 and qi == 140, "lmg far must use mchg_*_far (6, 140)")

  wpn_sec, wpn_cls, enemy_z = "wpn_pm", 13, 8
  qs, qi = w_env.get_queue_params(npc, {}, { 8, 150, 0 })
  assert(qs == 2 and qi == 100, "pistol close must use pstl_*_close (2, 100)")

  -- Fallback without [fire_queue_params] preserves legacy {8, 150, 0} & nil -> 3, 1000
  has_fqp = false
  qs, qi = w_env.get_queue_params(npc, {}, { 8, 150, 0 })
  assert(qs == 8 and qi == 150 and cur_aim == 0, "legacy fallback without fire_queue_params preserved")
  qs, qi = w_env.get_queue_params(npc, {}, nil)
  assert(qs == 3 and qi == 1000 and cur_aim == 350, "nil override restores old_aim_time and returns 3, 1000")

  -- (b) state_mgr Check A relaxation after 550-700ms wait
  local now = 100000
  local calls = {}
  local head_dir = make_vec(0, 0.06, 0.998)   -- ht_pitch_err = 0.06 (> 0.055 tight, <= 0.08 relaxed)
  local head_tgt = make_vec(0, 0.00, 1.000)   -- ht_dot = 0.998 (>= 0.997 tight)
  local wpn_s = { id = function() return 601 end, get_state = function() return 1 end, get_ammo_in_magazine = function() return 30 end }
  local foe_s = { id = function() return 702 end, alive = function() return true end, position = function() return make_vec(0, 0, 20) end }
  local npc_s = {
    id = function() return 701 end, alive = function() return true end,
    position = function() return make_vec(0, 0, 0) end,
    game_vertex_id = function() return 1 end,
    level_vertex_id = function() return 100 end,
    direction = function() return head_dir end,
    head_orientation = function() return head_dir end,
    head_target_orientation = function() return head_tgt end,
    is_body_turning = function() return false end,
    body_state = function() return 1 end, target_body_state = function() return 1 end,
    movement_type = function() return 1 end,
    weapon_unstrapped = function() return true end, weapon_strapped = function() return false end,
    best_weapon = function() return wpn_s end, active_item = function() return wpn_s end,
    best_enemy = function() return foe_s end, special_danger_move = function() return false end,
    set_item = function(_, act) calls[#calls + 1] = act end,
  }
  local sm_env = make_env({
    time_global = function() return now end,
    object = { idle = 1, fire1 = 2, aim1 = 4 },
    look = { fire_point = 1, danger = 2, path_dir = 3, cur_dir = 4 },
    move = { stand = 1, run = 2, walk = 3, standing = 1, crouch = 0 },
    body_state = { standing = 1, crouch = 0 },
    sight = { danger = 1 },
    game_object = {},
    db = { storage = { [701] = {}, [702] = { object = foe_s } } },
    device = function() return { frame = 10 } end,
    stalker_ids = { action_combat_planner = 1, action_danger_planner = 2, action_anomaly_planner = 3 },
    xrs_facer = { actid_facer = 10, actid_steal_up_facer = 11 },
    xr_danger = { actid = 12 },
    xr_actions_id = { stohe_meet_base = 100 },
    state_mgr = {},
    state_lib = { states = { threat_fire = { weapon = "fire", movement = 1, mental = 1, bodystate = 1, direction = 1 } } },
    state_mgr_goap = { properties = { direction = 10 }, operators = { ["end"] = 1, locked = 2 }, goap_graph = function() end },
    state_mgr_weapon = {
      get_weapon = function() return wpn_s end,
      strappable_weapon = function() return true end,
      weapon_locked = function() return false end,
      get_queue_params = function(_, _, ov) return ov[1], ov[2] end,
      get_idle_state = function() return 1 end,
    },
    state_mgr_animation = {}, state_mgr_animstate = {}, state_mgr_bodystate = {},
    state_mgr_direction = { turn = function() end, look_position_type = function() return 0 end },
    state_mgr_mental = {}, state_mgr_movement = {}, state_mgr_smart_cover = {},
    xr_logic = { pick_section_from_condlist = function() end },
    utils = { vector_cmp = function() return false end },
    level = { object_by_id = function(id) return id == 702 and foe_s or nil end },
    IsWeapon = function(w) return w == wpn_s end,
  })
  load_script("gamedata/scripts/state_mgr.script", sm_env)
  local mgr = sm_env.state_manager(npc_s)
  mgr.target_state = "threat_fire"
  mgr.look_object = 702
  mgr.gw_fire_target_id = 702
  mgr.planner = { initialized = function() return true end, current_action_id = function() return 1 end,
    evaluator = function() return { evaluate = function() return true end } end }
  local act = sm_env.act_state_mgr_end("end", mgr)
  act.object = npc_s; act.st = mgr

  act:execute()
  assert(#calls == 0, "Check A must block on first tick when ht_pitch_err=0.06 > 0.055")
  now = now + 300
  act:execute()
  assert(#calls == 0, "Check A must still block at +300ms (< 350ms)")
  now = now + 60 -- +360ms >= 350ms
  act:execute()
  assert(#calls == 1 and calls[1] == sm_env.object.fire1,
    "Check A must relax at >= 350ms when ht_pitch_err <= 0.08 & ht_dot >= 0.985")

  -- Gross mismatch (ht_pitch_err = 0.22) must NOT fire even after 1000ms
  calls = {}
  head_dir = make_vec(0, 0.22, 0.975)
  mgr._aim_wait_since = nil
  act:execute()
  now = now + 1000
  act:execute()
  assert(#calls == 0, "Check A timeout must NOT allow gross 0.22 pitch mismatch to fire")
end)

-- ============================================================================
-- 7. P1 #8: Medicine (70% Cap + Hit Delay; Medic Interrupt + Completion Rank)
-- ============================================================================
case("R31_7_medicine_70pct_cap_and_medic_interrupt", function()
  local tg = 50000
  local rec_hit = false
  local em_env = make_env({
    time_global = function() return tg end,
    ini_file = function()
      return {
        section_exist = function() return false end,
        r_bool_ex = function(_, _, _, d) return d end,
        r_string_ex = function() return nil end,
        line_count = function() return 0 end,
      }
    end,
    system_ini = function()
      return {
        r_float_ex = function(_, _, k)
          if k == "boost_time" then return 10 end
          if k == "boost_health_restore" then return 0.1 end -- raw_heal = 1.0
          if k == "boost_bleeding_restore" then return 0.05 end
          return 0
        end,
      }
    end,
    move = { run = 2 },
    ranks = { get_obj_rank_name = function() return "veteran" end },
    xr_wounded = { wounded_health = function() return 0.1 end },
    xr_logic = { assign_storage_and_bind = function() return {} end },
    gw_squad_combat = {
      fighting_now = function() return false end,
      recently_hit = function() return rec_hit end,
      wounded_health = function() return 10 end,
    },
    db = { storage = {} },
    stalker_ids = { property_alive = 1 },
    xr_evaluators_id = { sidor_wounded_base = 20 },
    xr_actions_id = { alife = 40 },
    alun_utils = { parse_list = function() return {} end },
    IsWounded = function() return false end,
  })
  load_script("gamedata/scripts/xr_eat_medkit.script", em_env)

  local npc = setmetatable({
    _id = 1001, _hp = 0.30, _eaten = 0,
    id = function(s) return s._id end,
    eat = function(s) s._eaten = s._eaten + 1 end,
    object = function(_, sec) return { section = function() return sec end } end,
    best_enemy = function() return nil end,
    movement_type = function() return 0 end,
    critically_wounded = function() return false end,
  }, {
    __newindex = function(t, k, v)
      if k == "health" then t._hp = t._hp + v -- mimics C++ ChangeHealth(delta)
      else rawset(t, k, v) end
    end,
    __index = function(t, k) if k == "health" then return t._hp end end,
  })
  local med = { section = function() return "medkit" end }
  em_env.consume_medkit(npc, med)
  assert(math.abs(npc._hp - 0.70) < 1e-6,
    "consume_medkit must cap fast heal at 0.70 (70%), got " .. tostring(npc._hp))

  npc._hp = 0.75
  em_env.consume_medkit(npc, med)
  assert(math.abs(npc._hp - 0.75) < 1e-6,
    "consume_medkit must NOT heal above 0.70 when already >= 0.70, got " .. tostring(npc._hp))

  -- Delay once on recently_hit
  local act_med = em_env.eat_medkit("em", {})
  act_med.object = npc
  act_med.stage = 1
  act_med.timer = tg - 10
  act_med.item = "medkit"
  npc._hp = 0.30
  npc._eaten = 0
  rec_hit = true
  act_med:update(npc)
  assert(npc._eaten == 0 and act_med.hit_delayed == true,
    "eat_medkit:update must delay once when recently_hit is true")
  tg = tg + 1300
  rec_hit = false
  act_med:update(npc)
  assert(npc._eaten == 1 and math.abs(npc._hp - 0.70) < 1e-6,
    "eat_medkit:update must consume after hit delay and cap at 0.70")

  -- Mock npc without id() method (102b compat) must not crash
  local no_id_npc = setmetatable({
    _hp = 0.40,
    eat = function() end,
    object = function() return { section = function() return "medkit" end } end,
    best_enemy = function() return nil end,
    movement_type = function() return 0 end,
    critically_wounded = function() return false end,
  }, {
    __newindex = function(t, k, v)
      if k == "health" then t._hp = t._hp + v else rawset(t, k, v) end
    end,
    __index = function(t, k) if k == "health" then return t._hp end end,
  })
  local act_noid = em_env.eat_medkit("em2", {})
  act_noid.stage = 1; act_noid.timer = tg - 10; act_noid.item = "medkit"
  act_noid:update(no_id_npc)
  assert(math.abs(no_id_npc._hp - 0.70) < 1e-6, "no-id mock npc must still heal cleanly to 0.70")

  -- (b) xr_help_wounded: interrupt kneeling medic on new hit + award +10..20 rank on completion
  local hw_tg = 100000
  local hw_hit = false
  local med_state = "idle"
  local rank_val = 100
  local patient_unlocked, patient_ate = false, false
  local hw_env
  hw_env = make_env({
    time_global = function() return hw_tg end,
    IsStalker = function() return true end,
    IsWounded = function(o) return o and o._wounded == true end,
    IsWeapon = function() return true end,
    game_object = { enemy = 2, friend = 0 },
    move = { standing = 1, walk = 1, run = 2 },
    anim = { danger = 1, free = 0 },
    look = { fire_point = 1 },
    character_community = function() return "csky" end,
    alife = function() return { create = function() return { id = 9999 } end } end,
    alife_object = function() return nil end,
    alife_release = function() end,
    xr_sound = { set_sound_play = function() end },
    xr_wounded = {
      unlock_medkit = function() patient_unlocked = true end,
      eat_medkit = function() patient_ate = true end,
    },
    state_mgr = {
      get_state = function() return med_state end,
      set_state = function(_, s) med_state = s end,
    },
    gw_squad_combat = {
      recently_hit = function() return hw_hit end,
      on_ladder_now = function() return nil end,
      combat_active = function() return false end,
      fighting_now = function() return false end,
      squad_fighting = function() return false end,
    },
    utils = {
      load_var = function() return nil end,
      save_var = function() end,
      send_to_nearest_accessible_vertex = function(_, v) return v end,
      level_vertex_position = function() return make_vec(0, 0, 1) end,
    },
    level = { vertex_id = function() return 100 end, vertex_in_direction = function() return 100 end },
    db = { storage = {}, actor = { position = function() return make_vec(999, 0, 999) end, alive = function() return true end } },
    get_object_squad = function() return nil end,
    alun_utils = { debug_write = function() end, collect_sections = function() return {} end },
    ini_file = function() return { r_bool_ex = function(_, _, _, d) return d end, r_float_ex = function() return nil end, r_string_ex = function() return nil end } end,
    game_relations = { is_factions_enemies = function() return false end },
  })
  load_script("gamedata/scripts/xr_help_wounded.script", hw_env)

  local hw_enemy = nil
  local medic = {
    _id = 2001, health = 0.95,
    id = function(s) return s._id end,
    name = function() return "medic" end,
    alive = function() return true end,
    position = function() return make_vec(0, 0, 0) end,
    level_vertex_id = function() return 100 end,
    game_vertex_id = function() return 1 end,
    best_enemy = function() return hw_enemy end,
    best_weapon = function() return {} end,
    active_item = function() return {} end,
    relation = function(_, o) return (o and o._enemy) and 2 or 0 end,
    character_community = function() return "csky" end,
    character_rank = function() return rank_val end,
    set_character_rank = function(_, v) rank_val = v end,
    set_dest_level_vertex_id = function() end,
    set_desired_position = function() end,
    set_desired_direction = function() end,
    set_path_type = function() end,
    accessible = function() return true end,
    animation_count = function() return 1 end,
  }
  local patient = {
    _id = 2002, _wounded = true,
    id = function(s) return s._id end,
    name = function() return "patient" end,
    alive = function() return true end,
    position = function() return make_vec(0, 0, 1.0) end,
    level_vertex_id = function() return 101 end,
    game_vertex_id = function() return 1 end,
    best_enemy = function() return nil end,
    is_talking = function() return false end,
    relation = function() return 0 end,
    character_community = function() return "csky" end,
  }
  hw_env.db.storage[2001] = { object = medic, help_wounded = { selected_id = 2002 } }
  hw_env.db.storage[2002] = { object = patient, wounded = {} }

  local st_hw = hw_env.db.storage[2001].help_wounded
  st_hw.vertex_id = 101
  local act_hw = hw_env.action_help_wounded(medic, "hw", st_hw)
  act_hw.object = medic; act_hw.a = st_hw

  -- Start kneeling animation: rank must NOT be awarded yet
  local rank_before = rank_val
  act_hw:execute()
  assert(st_hw.healing_id == 2002 and med_state:find("help_victim_", 1, true),
    "medic must enter kneeling help_victim state")
  assert(rank_val == rank_before,
    "rank must NOT be awarded on kneeling start (got +" .. (rank_val - rank_before) .. ")")

  -- R33: 0.95 HP scratch with no < 12 m visible enemy holds kneeling treatment
  hw_hit = true
  act_hw:execute()
  assert(st_hw.healing_id == 2002 and st_hw.selected_id == 2002,
    "kneeling medic at 0.95 HP without < 12 m visible enemy must hold on scratch hit")

  -- R33: health < 0.50 + recently_hit(id, 1200) aborts kneeling medic immediately
  medic.health = 0.45
  act_hw:execute()
  assert(st_hw.healing_id == nil and st_hw.selected_id == nil,
    "kneeling medic must immediately cancel help on health < 0.50 + recent hit")

  -- R33: < 12 m live enemy seeing medic also aborts even at 0.95 HP with no recent hit
  medic.health = 0.95
  hw_hit = false
  st_hw.selected_id = 2002; st_hw.vertex_id = 101; st_hw.combat_retry_at = nil
  med_state = "idle"
  hw_tg = hw_tg + 5000
  act_hw:execute()
  assert(st_hw.healing_id == 2002, "medic must re-enter kneeling state")
  hw_enemy = {
    _enemy = true,
    alive = function() return true end,
    position = function() return make_vec(0, 0, 10.0) end,
    see = function() return true end,
  }
  act_hw:execute()
  assert(st_hw.healing_id == nil and st_hw.selected_id == nil,
    "kneeling medic must cancel help when < 12 m live enemy sees medic")
  hw_enemy = nil

  -- Re-heal to completion -> awards +10..20 rank
  hw_hit = false
  st_hw.selected_id = 2002; st_hw.vertex_id = 101; st_hw.combat_retry_at = nil
  med_state = "idle"
  hw_tg = hw_tg + 5000
  act_hw:execute() -- starts healing
  assert(rank_val == rank_before, "still no rank on start")
  hw_tg = hw_tg + 7000 -- beyond timeout_ms (6500)
  act_hw:execute()
  assert(patient_unlocked and patient_ate, "completed treatment must unlock and trigger patient eat_medkit")
  local gained = rank_val - rank_before
  assert(gained >= 10 and gained <= 20, "treatment completion must award +10..20 rank, got " .. tostring(gained))
end)

-- ============================================================================
-- 8. P1 #9: Doors (Cooldown-Guarded Lua Fallback) & ai_space.cpp box.c
-- ============================================================================
case("R31_8_doors_and_climable_box_c", function()
  local door_open_calls, door_close_calls = 0, 0
  local now_tg = 50000
  local actor_pos = make_vec(0, 0, 0)
  local m_env = make_env({
    time_global = function() return now_tg end,
    device = function() return { time_global = function() return now_tg end, precache_frame = 0 } end,
    db = {
      actor = { position = function() return actor_pos end, alive = function() return true end },
      storage = { [3001] = {} },
      level_doors = { [1] = { id = 1 } },
    },
    ph_door = {
      try_to_open_door = function() door_open_calls = door_open_calls + 1 end,
      try_to_close_door = function() door_close_calls = door_close_calls + 1 end,
    },
    xr_sound = { update = function() end },
    xr_meet = { process_npc_usability = function() end },
    sr_light = { check_light = function() end },
    xr_combat_ignore = { fighting_with_actor_npcs = {} },
    stalker_generic = { update_invulnerability = function() end },
    npc_update_profile_begin = function() return nil end,
    npc_update_profile_end = function() end,
    get_object_squad = function() return nil end,
    get_console = function() return nil end,
    npc_in_actor_frustrum = function() return false end,
    callback = {},
  })
  load_script("gamedata/scripts/xr_motivator.script", m_env)
  local npc_m = {
    id = function() return 3001 end,
    name = function() return "door_npc" end,
    alive = function() return true end,
    best_enemy = function() return nil end,
    position = function() return make_vec(0, 0, 0) end,
    game_vertex_id = function() return 1 end,
    level_vertex_id = function() return 100 end,
    motivation_action_manager = function() return nil end,
    is_talking = function() return false end,
  }
  local binder = m_env.motivator_binder(npc_m)
  binder.object = npc_m
  binder.st = m_env.db.storage[3001]
  binder.opened_doors = {}
  -- Near lane with empty opened_doors: runs try_to_open_door, skips try_to_close_door
  binder.__npc_doors_interval, binder.__npc_doors_next = 500, 0
  binder.__npc_medium_interval, binder.__npc_medium_next = 800, 0
  binder.__npc_slow_interval, binder.__npc_slow_next = 1000, 0
  binder.__npc_switch_interval, binder.__npc_switch_next = 800, 0
  binder.__npc_callback_interval, binder.__npc_callback_next = 800, 0
  binder:update(16)
  assert(door_open_calls == 1 and door_close_calls == 0,
    "xr_motivator near lane must call ph_door.try_to_open_door and skip try_to_close_door when opened_doors is empty")
  -- Near lane with tracked opened_doors: calls both open and close fallback
  binder.opened_doors[1] = 0
  binder.__npc_doors_next = 0
  binder:update(16)
  assert(door_open_calls == 2 and door_close_calls == 1,
    "xr_motivator near lane must call ph_door.try_to_close_door when opened_doors is non-empty")
  -- Far lane skips door scan completely
  actor_pos = make_vec(150, 0, 150)
  binder.__npc_doors_next, binder.__npc_slow_next = 0, 0
  binder:update(16)
  assert(door_open_calls == 2 and door_close_calls == 1,
    "xr_motivator far lane must skip Lua door fallback calls")

  -- ph_door.try_to_open_door & try_to_close_door remain intact with cooldown tracking
  local pd_env = make_env({ time_global = function() return now_tg end, db = { level_doors = {} } })
  load_script("gamedata/scripts/ph_door.script", pd_env)
  assert(type(pd_env.try_to_open_door) == "function" and type(pd_env.try_to_close_door) == "function",
    "ph_door.try_to_open_door and try_to_close_door must remain intact")
  local test_st = { not_for_npc = false, locked = false, closed = true, no_force = true }
  local test_act = {
    object = { id = function() return 99 end, set_fastcall = function() end, get_physics_shell = function() return nil end },
    st = test_st,
    show_tips = false,
    joint = { set_max_force_and_velocity = function() end },
    get_physics_object = function() return { set_door_ignore_dynamics = function() end } end,
  }
  test_act.object.get_physics_object = test_act.get_physics_object
  pd_env.action_door.open_door(test_act, true)
  assert(test_st.__last_toggle_tg == now_tg, "action_door:open_door must record __last_toggle_tg")

  -- C++ source checks & mirror parity (repo vs build-source)
  local repo_doors = "macos-native/engine-src/src/xrGame/doors_actor.cpp"
  local build_doors = "/Users/Shared/GlobalWarNative-502/3490178010/build-source/src/xrGame/doors_actor.cpp"
  local repo_ai = "macos-native/engine-src/src/xrGame/ai_space.cpp"
  local build_ai = "/Users/Shared/GlobalWarNative-502/3490178010/build-source/src/xrGame/ai_space.cpp"

  local rd_src = read_all(repo_doors)
  local ra_src = read_all(repo_ai)
  local function norm_nl(s) return (s:gsub("\r\n", "\n")) end
  if file_exists(build_doors) then
    assert(norm_nl(rd_src) == norm_nl(read_all(build_doors)),
      "doors_actor.cpp must match between repo mirror and build-source (normalized newlines)")
  end
  if file_exists(build_ai) then
    assert(norm_nl(ra_src) == norm_nl(read_all(build_ai)),
      "ai_space.cpp must match between repo mirror and build-source (normalized newlines)")
  end

  -- doors_actor.cpp: update_doors must not close already-open doors on approach/pass-through
  local rd_norm = norm_nl(rd_src)
  local upd_doors = assert(rd_norm:match("bool%s+actor::update_doors%s*%([^%)]*%)%s*(%b{})"),
    "actor::update_doors not found in doors_actor.cpp")
  local loop_body = assert(upd_doors:match("for%s*%b()%s*(%b{})"), "update_doors loop missing")
  assert(not loop_body:find("new_doors_to_close", 1, true),
    "doors_actor::update_doors loop must not enqueue new_doors_to_close on open doors while passing/approaching")
  assert(loop_body:find("new_doors_to_open", 1, true) and loop_body:find("distance_to_closed", 1, true),
    "doors_actor::update_doors loop must still track door_state_open via new_doors_to_open")

  -- ai_space.cpp: climable center transforms shapes[0].data.box offset b.c with o_Angle
  assert(ra_src:find("b.c", 1, true) and ra_src:find("o_Angle", 1, true) and ra_src:find("transform_tiny", 1, true),
    "ai_space.cpp climable registration must transform box.c using o_Angle")

  -- Live bin/xr_3da & .app/Contents/MacOS/xr_3da parity when present
  local live_bin = "/Users/Shared/GlobalWarNative-502/3490178010/bin/xr_3da"
  local app_bin = "/Users/Shared/GlobalWarNative-502/3490178010/Global War Mac Debug.app/Contents/MacOS/xr_3da"
  if file_exists(live_bin) and file_exists(app_bin) then
    local fb = assert(io.open(live_bin, "rb"))
    local fa = assert(io.open(app_bin, "rb"))
    assert(fb:seek("end") == fa:seek("end"), "live bin/xr_3da and .app MacOS/xr_3da sizes must match")
    fb:close(); fa:close()
  end
end)

-- ============================================================================
-- 9. P1 #10: Corridors, Stairs, xr_reach_task, state_mgr & anim_marker
-- ============================================================================
case("R31_9_corridors_stairs_reach_and_state_mgr_protections", function()
  local FIGHT = assert(find_upvalue(M.on_game_start, "FIGHT"), "FIGHT upvalue missing")

  -- (a) platform_full relaxed for marching squads (phys_only) vs stationary/role occupants
  F.heights(function(x, z) return (math.abs(x - 100) <= 1.5 and math.abs(z) <= 1.5) and 4 or 0 end)
  local top_vid = level.vertex_id(F.vec(100, 0))
  local top_pos = utils.level_vertex_position(top_vid)
  local _, men_p = F.squad("r31_plat", 100, 10, 2, 1)
  -- Put a virtual role reservation on top_vid (not physically standing there)
  local roles_tbl = assert(find_upvalue(M.on_game_start, "roles"), "roles upvalue missing")
  local dummy_id = F.fresh_id()
  local pinfo = FIGHT.nav.platform_info(top_vid, top_pos)
  assert(pinfo and pinfo.cap, "precondition: elevated 4m platform has platform_info cap")
  local added_dummies = {}
  for i = 1, pinfo.cap do
    local did = F.fresh_id()
    F.db.storage[did] = { object = { side = men_p[1].side, alive = function() return true end, relation = function() return 0 end } }
    roles_tbl[did] = { anchor = top_vid, expire = F.time() + 10000, role = "attack" }
    added_dummies[#added_dummies + 1] = did
  end
  assert(FIGHT.nav.platform_full(men_p[1], top_vid, top_pos, F.time(), false) == true,
    "non-phys platform_full must still respect cap when roles reserve platform")
  assert(FIGHT.nav.platform_full(men_p[1], top_vid, top_pos, F.time(), true) == false,
    "phys_only platform_full (for marching squads on stairs) must ignore non-physical role reservations")
  for _, did in ipairs(added_dummies) do roles_tbl[did] = nil; F.db.storage[did] = nil end
  F.heights(nil)

  -- (b) can_yield_npc displaces companion & native_cover in narrow bottleneck, protects talking
  F.walls({
    { 219.3, -5, 219.3, 15, 4 },
    { 220.7, -5, 220.7, 15, 4 },
  })
  local _, y_men = F.squad("r31_yield", 220, 0, 2, 1)
  local mate = y_men[2]
  mate.pos = F.vec(220, 2)
  local orig_has_info = mate.has_info
  mate.has_info = function(_, k) return k == "npcx_is_companion" end
  local orig_nc = _G.native_cover
  _G.native_cover = { owns = function(id) return id == mate:id() end }
  assert(FIGHT.nav.bottleneck(mate:level_vertex_id()) == true, "precondition: 1.4m alley is bottleneck")
  assert(FIGHT.nav.can_yield_npc(mate, F.time(), true, y_men[1]) == true,
    "can_yield_npc must allow displacing companion/native_cover in narrow bottleneck")
  mate.is_talking = function() return true end
  assert(FIGHT.nav.can_yield_npc(mate, F.time(), true, y_men[1]) == false,
    "can_yield_npc must still protect talking NPC")
  mate.has_info = orig_has_info
  mate.is_talking = function() return false end
  _G.native_cover = orig_nc

  -- (c) deep_indoor & confined bounds (74.1 outdoor=false, underground=true, bottleneck=true)
  F.walls({})
  F.roofs({})
  local out_pos = F.vec(400, 0)
  assert(FIGHT.nav.confined(out_pos, level.vertex_id(out_pos)) == false,
    "open outdoor must NOT be confined")
  F.walls({ { 499.3, -5, 499.3, 15, 4 }, { 500.7, -5, 500.7, 15, 4 } })
  local bn_pos = F.vec(500, 0)
  assert(FIGHT.nav.confined(bn_pos, level.vertex_id(bn_pos)) == true,
    "narrow bottleneck (cw<=2) must be confined")
  -- Shallow outdoor house with doorway must NOT be confined
  F.walls({
    { 594.7, 5.3, 605.3, 5.3, 4 },
    { 594.7, -5.3, 594.7, 5.3, 4 },
    { 605.3, -5.3, 605.3, 5.3, 4 },
    { 594.7, -5.3, 598.7, -5.3, 4 },
    { 601.3, -5.3, 605.3, -5.3, 4 },
  })
  F.roofs({ { 594.5, -5.5, 605.5, 5.5, 3.5 } })
  local shallow_pos = F.vec(600, 0)
  assert(FIGHT.nav.deep_indoor(shallow_pos, level.vertex_id(shallow_pos)) == false,
    "shallow outdoor house with doorway must NOT be deep_indoor")
  assert(FIGHT.nav.confined(shallow_pos, level.vertex_id(shallow_pos)) == false,
    "shallow outdoor house must NOT be confined (must not bind bare tactics.indoor)")

  -- (d) xr_reach_task: indoor step-back >6-8s, get_nav_direct starter slot, invalidate_caches TTL reset
  local rt_now = 100000
  local vmap = {
    [100] = make_vec(0, 0, 0),
    [101] = make_vec(0, 0, -1.25), -- 1.25m step-back vertex
    [200] = make_vec(0, 0, 30),
  }
  local sent_vids = {}
  local cache_invalidated = false
  local r_env = make_env({
    time_global = function() return rt_now end,
    move = { stand = 0, walk = 1, run = 2, standing = 0, crouch = 1, line = 0 },
    anim = { free = 0, danger = 1 },
    look = { path_dir = 0 },
    game_object = { patrol_path = 1, level_path = 2, game_path = 3, alifeMovementTypeMask = 1 },
    utils = {
      level_vertex_position = function(vid) return vmap[vid] or make_vec(0, 0, 0) end,
      send_to_nearest_accessible_vertex = function(_, vid) sent_vids[#sent_vids + 1] = vid; return vid end,
    },
    level = {
      name = function() return "l12u_sarcofag" end,
      vertex_id = function() return 100 end,
      vertex_in_direction = function(vid, d, dist)
        if dist and dist <= 2 and (d.z or 0) < -0.5 then return 101 end
        return 100
      end,
    },
    gw_squad_combat = {
      on_ladder_now = function() return nil end,
      nav_cell_width = function() return 1 end,
      nav_confined = function() return true end,
      nav_direct = function() return false end,
      combat_active = function() return false end,
    },
    db = { storage = {} },
    alife_object = function() return nil end,
    alife = function() return { object = function() return nil end } end,
    simulation_objects = { get_sim_obj_registry = function() return { objects = {} } end },
    game_graph = function() return { valid_vertex_id = function() return true end, vertex = function() return { level_id = function() return 24 end } end } end,
    IsSmart = function() return false end,
    IsSquad = function() return false end,
    IsWounded = function() return false end,
    yaw_degree = function() return 0 end,
    vector_cross = function() return make_vec(0, 1, 0) end,
    xr_conditions = { surge_started = function() return false end },
  })
  load_script("gamedata/scripts/xr_reach_task.script", r_env)
  local LAG = assert(find_upvalue(r_env.action_reach_task_location, "LAG"), "LAG upvalue missing")
  local rt_npc = {
    _id = 4001,
    id = function(s) return s._id end,
    name = function() return "sarc_npc" end,
    position = function() return vmap[100] end,
    direction = function() return make_vec(0, 0, 1) end,
    level_vertex_id = function() return 100 end,
    accessible = function() return true end,
    movement_type = function() return r_env.move.run end,
    target_movement_type = function() return r_env.move.run end,
    alive = function() return true end,
    is_talking = function() return false end,
    best_weapon = function() return nil end,
    active_item = function() return nil end,
    set_item = function() end,
    set_desired_position = function() end,
    set_desired_direction = function() end,
    set_path_type = function() end,
    set_sight = function() end,
    set_body_state = function() end,
    set_detail_path_type = function() end,
    set_mental_state = function() end,
    set_movement_selection_type = function() end,
    set_movement_type = function() end,
    inactualize_patrol_path = function() end,
    clear_animations = function() end,
  }
  local rt_st = {}
  local rt_sq = { id = 1, assigned_target_id = 900 }
  -- Confined stall < 6500ms -> false; >= 6500ms -> step-back (true)
  assert(LAG.check_stall_detour(rt_npc, rt_st, rt_sq, 200, rt_now) == false, "confined stall starts timer cleanly")
  rt_now = rt_now + 5000
  assert(LAG.check_stall_detour(rt_npc, rt_st, rt_sq, 200, rt_now) == false, "confined stall <6.5s must not step back yet")
  rt_now = rt_now + 2000 -- 7000ms total
  assert(LAG.check_stall_detour(rt_npc, rt_st, rt_sq, 200, rt_now) == true and sent_vids[#sent_vids] == 101,
    "confined stall >6.5s must perform gentle 1-1.5m indoor step-back")

  -- action_reach_task_location:initialize resets _idle_combat_ttl via invalidate_caches
  local idle_ev = { _idle_combat_ttl = 999999 }
  r_env.db.storage[4001] = {
    state_mgr = {
      _idle_eval = idle_ev,
      invalidate_caches = function(self)
        cache_invalidated = true
        self._idle_eval._idle_combat_ttl = nil
      end,
      set_state = function() end,
    },
  }
  local act_rt = r_env.action_reach_task_location("rt_init", { squad = { id = 1, commander_id = function() return 4001 end } })
  act_rt.object = rt_npc
  act_rt.squad = { id = 1, commander_id = function() return 4001 end }
  act_rt:initialize()
  assert(cache_invalidated and idle_ev._idle_combat_ttl == nil,
    "action_reach_task_location:initialize must reset _idle_combat_ttl via invalidate_caches")

  -- Runtime get_nav_direct starter-slot wall-rejection in xr_reach_task
  local nav_dir_allow = false
  vmap[150] = make_vec(0, 0, 8)
  local cmd_npc = {
    _id = 4010,
    id = function(s) return s._id end,
    position = function() return make_vec(0, 0, 0) end,
    game_vertex_id = function() return 1 end,
    level_vertex_id = function() return 100 end,
    direction = function() return make_vec(0, 0, 1) end,
    level_vertex_id = function() return 100 end,
    location_on_path = function() return 100 end,
  }
  local fol_npc = {
    _id = 4011,
    id = function(s) return s._id end,
    position = function() return make_vec(0, 0, -2) end,
    direction = function() return make_vec(0, 0, 1) end,
    level_vertex_id = function() return 100 end,
  }
  local starter_sq = {
    id = 4020,
    commander_id = function() return 4010 end,
    npc_count = function() return 2 end,
    squad_members = function()
      local t, i = { { id = 4010 }, { id = 4011 } }, 0
      return function() i = i + 1; return t[i] end
    end,
  }
  r_env.get_object_squad = function() return starter_sq end
  r_env.db.storage[4010] = { object = cmd_npc }
  r_env.db.storage[4011] = { object = fol_npc }
  r_env.gw_squad_combat.nav_confined = function() return false end
  r_env.gw_squad_combat.nav_direct = function(a, b) return nav_dir_allow end
  r_env.level.vertex_in_direction = function(vid, d, dist)
    if vid == 100 and dist == 8 then return 150 end
    return vid
  end
  local get_npc_cmd = assert(find_upvalue(r_env.action_reach_task_location.soldier_execute, "get_npc_command"),
    "get_npc_command upvalue missing")
  local vid_blocked = get_npc_cmd(fol_npc, true)
  assert(vid_blocked == 100,
    "starter-slot fallback must reject behind-wall vertex 150 via get_nav_direct and keep 100, got " .. tostring(vid_blocked))
  nav_dir_allow = true
  local vid_open = get_npc_cmd(fol_npc, true)
  assert(vid_open == 150,
    "starter-slot fallback must accept open vertex 150 when get_nav_direct returns true, got " .. tostring(vid_open))

  -- (e) state_mgr_animation & state_mgr_animstate stuck anim_marker reset
  local anim_env = make_env({
    state_lib = { states = { idle = { animation = nil } } },
    time_global = function() return 10000 end,
  })
  load_script("gamedata/scripts/state_mgr_animation.script", anim_env)
  local anim_npc = { animation_count = function() return 0 end, clear_animations = function() end }
  local anim_st = {
    target_state = "idle",
    animation = { states = { anim_marker = 2, current_state = nil, target_state = nil }, set_state = function() end, set_control = function() end },
  }
  local act_anim_start = anim_env.act_state_mgr_animation_start("as", anim_st)
  act_anim_start.object = anim_npc
  act_anim_start:execute()
  assert(anim_st.animation.states.anim_marker == nil,
    "act_state_mgr_animation_start:execute must reset stuck anim_marker when animation_count()==0")

  local ast_env = make_env({
    state_lib = { states = { idle = { animstate = nil } } },
    time_global = function() return 10000 end,
  })
  load_script("gamedata/scripts/state_mgr_animstate.script", ast_env)
  local ast_st = {
    target_state = "idle",
    animstate = { states = { anim_marker = 2, current_state = nil, target_state = nil }, set_state = function() end, set_control = function() end },
  }
  local act_ast_start = ast_env.act_state_mgr_animstate_start("ast_s", ast_st)
  act_ast_start.object = anim_npc
  act_ast_start:execute()
  assert(ast_st.animstate.states.anim_marker == nil,
    "act_state_mgr_animstate_start:execute must reset stuck anim_marker when animation_count()==0")
  ast_st.animstate.states.anim_marker = 2
  local act_ast_stop = ast_env.act_state_mgr_animstate_stop("ast_e", ast_st)
  act_ast_stop.object = anim_npc
  act_ast_stop:execute()
  assert(ast_st.animstate.states.anim_marker == nil,
    "act_state_mgr_animstate_stop:execute must reset stuck anim_marker when animation_count()==0")

  -- (f) state_mgr reload protection (ws == 14) in set_state & update
  local idle_calls = 0
  local rld_wpn = { id = function() return 601 end, get_state = function() return 14 end, get_ammo_in_magazine = function() return 0 end }
  local rld_npc = {
    id = function() return 701 end, alive = function() return true end,
    position = function() return make_vec(0, 0, 0) end,
    game_vertex_id = function() return 1 end,
    level_vertex_id = function() return 100 end,
    active_item = function() return rld_wpn end, best_weapon = function() return rld_wpn end,
    weapon_unstrapped = function() return true end, weapon_strapped = function() return false end,
    special_danger_move = function() return false end,
    set_item = function(_, act) if act == 1 then idle_calls = idle_calls + 1 end end,
  }
  local rsm_env = make_env({
    time_global = function() return 10000 end,
    object = { idle = 1, fire1 = 2, aim1 = 4 },
    move = { stand = 1, run = 2, walk = 3, standing = 1, crouch = 0 },
    db = { storage = { [701] = {} } },
    device = function() return { frame = 1 } end,
    stalker_ids = { action_combat_planner = 1, action_danger_planner = 2, action_anomaly_planner = 3 },
    xrs_facer = { actid_facer = 10, actid_steal_up_facer = 11 },
    xr_danger = { actid = 12 },
    xr_actions_id = { stohe_meet_base = 100 },
    state_mgr = {},
    state_lib = {
      states = {
        idle = { weapon = "unstrapped", movement = 1 },
        threat_fire = { weapon = "fire", movement = 1, direction = 1 },
        hide = { weapon = "none", movement = 1 },
      },
    },
    state_mgr_goap = { properties = { direction = 10 }, operators = { ["end"] = 1, locked = 2 }, goap_graph = function() end },
    state_mgr_weapon = { get_weapon = function() return rld_wpn end, get_queue_params = function() return 8, 120 end, get_idle_state = function() return 1 end },
    state_mgr_direction = { turn = function() end },
    xr_logic = { pick_section_from_condlist = function() end },
    utils = { vector_cmp = function() return false end },
    IsWeapon = function(w) return w == rld_wpn end,
  })
  load_script("gamedata/scripts/state_mgr.script", rsm_env)
  local rsm = rsm_env.state_manager(rld_npc)
  rsm.target_state = "threat_fire"
  rsm.planner = { initialized = function() return true end, current_action_id = function() return 1 end,
    evaluator = function() return { evaluate = function() return true end } end, update = function() end }
  rsm:set_state("idle")
  rsm:set_state("hide")
  rsm:update()
  assert(idle_calls == 0, "state_mgr set_state/update must NOT cancel active reload (ws==14) with object.idle")

  -- Real state_mgr.bind_manager + state_manager:invalidate_caches() clears all TTLs and caches
  rsm_env.xr_evaluators_id = { state_mgr = 100, stohe_meet_base = 200, sidor_wounded_base = 300, state_mgr_logic_active = 104 }
  rsm_env.xr_actions_id = { state_mgr = 400, alife = 500 }
  rsm_env.state_mgr_weapon = setmetatable({
    get_weapon = function() return rld_wpn end,
    get_queue_params = function() return 8, 120 end,
    get_idle_state = function() return 1 end,
  }, { __index = function() return function() return {} end end })
  local noop_cls = function() return { add_precondition = function() end, add_effect = function() end } end
  for _, mod_tbl in ipairs({ "state_mgr_animation", "state_mgr_animstate", "state_mgr_bodystate",
      "state_mgr_direction", "state_mgr_mental", "state_mgr_movement", "state_mgr_smart_cover" }) do
    rsm_env[mod_tbl] = setmetatable({
      eva_state_mgr_animation = noop_cls, eva_state_mgr_animation_play_now = noop_cls,
      eva_state_mgr_animation_none_now = noop_cls, eva_state_mgr_animation_reset = noop_cls,
      eva_state_mgr_animation_locked = noop_cls, act_state_mgr_animation_start = noop_cls,
      act_state_mgr_animation_stop = noop_cls,
      eva_state_mgr_animstate = noop_cls, eva_state_mgr_animstate_locked = noop_cls,
      eva_state_mgr_animstate_idle = noop_cls, eva_state_mgr_animstate_crouch = noop_cls,
      act_state_mgr_animstate_start = noop_cls, act_state_mgr_animstate_stop = noop_cls,
      eva_state_mgr_bodystate = noop_cls, eva_state_mgr_bodystate_crouch = noop_cls,
      eva_state_mgr_bodystate_standing = noop_cls, eva_state_mgr_bodystate_crouch_now = noop_cls,
      eva_state_mgr_bodystate_standing_now = noop_cls, act_state_mgr_bodystate_crouch = noop_cls,
      act_state_mgr_bodystate_standing = noop_cls,
      eva_state_mgr_direction = noop_cls, eva_state_mgr_direction_search = noop_cls,
      eva_state_mgr_direction_turning = noop_cls, act_state_mgr_direction_turn = noop_cls,
      act_state_mgr_direction_search = noop_cls,
      eva_state_mgr_mental = noop_cls, eva_state_mgr_mental_free = noop_cls,
      eva_state_mgr_mental_danger = noop_cls, eva_state_mgr_mental_panic = noop_cls,
      act_state_mgr_mental_free = noop_cls, act_state_mgr_mental_danger = noop_cls,
      act_state_mgr_mental_panic = noop_cls,
      eva_state_mgr_movement = noop_cls, eva_state_mgr_movement_walk = noop_cls,
      eva_state_mgr_movement_run = noop_cls, eva_state_mgr_movement_stand = noop_cls,
      act_state_mgr_movement_walk = noop_cls, act_state_mgr_movement_run = noop_cls,
      act_state_mgr_movement_stand = noop_cls,
      eva_state_mgr_smart_cover = noop_cls, eva_state_mgr_smart_cover_need = noop_cls,
      eva_state_mgr_smart_cover_locked = noop_cls, act_state_mgr_smart_cover_enter = noop_cls,
      act_state_mgr_smart_cover_exit = noop_cls,
      turn = function() end,
    }, { __index = function() return noop_cls end })
  end
  rsm_env.property_evaluator_const = noop_cls
  rsm_env.act_state_mgr_to_idle.add_precondition = function() end
  rsm_env.act_state_mgr_to_idle.add_effect = function() end
  rsm_env.this = rsm_env
  rsm_env.state_mgr = rsm_env
  rsm_env.cast_planner = function() return { remove_action = function() end } end
  rsm_env.stalker_ids.property_alive = 1
  rsm_env.stalker_ids.property_enemy = 2
  rsm_env.stalker_ids.property_danger = 3
  local bound_mgr_obj = {
    add_evaluator = function() end,
    add_action = function() end,
    action = function() return { add_precondition = function() end, add_effect = function() end } end,
  }
  rld_npc.motivation_action_manager = function() return bound_mgr_obj end
  local real_sm = rsm_env.bind_manager(rld_npc)
  assert(real_sm._idle_eval ~= nil, "bind_manager must wire _idle_eval")
  real_sm._end_eval = real_sm._end_eval or {}
  real_sm._movement_eval = real_sm._movement_eval or {}
  real_sm._idle_eval._idle_combat_ttl = 12345
  real_sm._end_eval._end_ttl = 12345
  real_sm._movement_eval._movement_ttl = 12345
  real_sm.__animstate_eval_ttl = 12345
  real_sm.__eval_cache = { foo = true }
  real_sm.__api_cache = { bar = true }
  real_sm:invalidate_caches()
  assert(real_sm._idle_eval._idle_combat_ttl == nil and real_sm._end_eval._end_ttl == nil and
    real_sm._movement_eval._movement_ttl == nil and real_sm.__animstate_eval_ttl == nil and
    next(real_sm.__eval_cache) == nil and next(real_sm.__api_cache) == nil,
    "real state_manager:invalidate_caches() must clear all TTLs and caches")

  -- (g) state_mgr_weapon old_aim_time scalar + old_aim_time_wpn_id weapon switch safety
  local cur_wid, cur_aim_t = 901, 450
  local st_npc = {}
  local sw_env = make_env({
    db = { storage = { [701] = st_npc } },
    system_ini = function() return { section_exist = function() return false end } end,
  })
  load_script("gamedata/scripts/state_mgr_weapon.script", sw_env)
  local sw_wpn = { id = function() return cur_wid end, section = function() return "wpn_ak74" end }
  local sw_npc = {
    id = function() return 701 end,
    best_weapon = function() return sw_wpn end,
    aim_time = function(_, _, v) if v ~= nil then cur_aim_t = v end return cur_aim_t end,
  }
  sw_env.get_queue_params(sw_npc, {}, { 8, 120, 0 })
  assert(type(st_npc.old_aim_time) == "number" and st_npc.old_aim_time == 450 and st_npc.old_aim_time_wpn_id == 901,
    "old_aim_time must stay scalar number with separate old_aim_time_wpn_id")
  -- Switch to weapon 902 (with its own rank aim_time 700) and restore with nil override -> must NOT overwrite 700 with 450!
  cur_wid, cur_aim_t = 902, 700
  sw_env.get_queue_params(sw_npc, {}, nil)
  assert(cur_aim_t == 700 and st_npc.old_aim_time == nil and st_npc.old_aim_time_wpn_id == nil,
    "switching weapon must clear stale old_aim_time without applying old weapon's aim_time to new weapon")
end)

-- ============================================================================
-- 10. P2 #11-#15: Alert Cooldown, SmartCover, Box, Gather, Offline & Minor
-- ============================================================================
case("R31_10_p2_alert_smartcover_box_gather_offline_and_minor", function()
  -- (a) P2 #11: alert_about_shooter sound_pos cooldown 2500-3000ms
  local hear_alerts = assert(find_upvalue(M.on_game_start, "FIGHT"), "FIGHT missing").hear_alerts
  local _, al_men = F.squad("r31_alert", 800, 0, 2, 1)
  local _, al_foes = F.enemies(800, 35, 1)
  local al_v, al_s = al_men[1], al_foes[1]
  local alert_fn = assert(find_upvalue(F.callbacks.npc_on_hit_callback, "alert_about_shooter"),
    "alert_about_shooter upvalue missing")
  hear_alerts[al_v:id()] = nil
  local t0 = F.time()
  alert_fn(al_v, al_s, t0, al_s:position(), true, false)
  local exp = hear_alerts[al_v:id()]
  assert(exp and (exp - t0) >= 2500 and (exp - t0) <= 3000,
    "alert_about_shooter sound_pos cooldown must be 2500-3000ms, got " .. tostring(exp and (exp - t0)))

  -- (b) P2 #12: gw_smart_cover runtime SC.step no 30s ban on no_sight_ms / no_fire_ms, and "window" crouch fire
  local sc_tg = 100000
  local sc_sees = false
  local sc_under_fire = false
  local sc_sample_round = 0
  local sc_ray_hit = -1
  local sc_prof_env = make_env({ move = { run = 2, stand = 1, standing = 1, crouch = 0 } })
  load_script("gamedata/scripts/gw_smart_cover_profiles.script", sc_prof_env)
  local sc_cover_obj = { id = function() return 9501 end, name = function() return "sc_cov_1" end, position = function() return make_vec(0, 0, 0) end }
  local sc_foe = {
    id = function() return 9502 end,
    alive = function() return true end,
    position = function() return make_vec(0, 0, 30) end,
    character_community = function() return "bandit" end,
  }
  local sc_wpn = {
    id = function() return 9503 end,
    get_state = function() return 1 end,
    get_ammo_in_magazine = function() return 30 end,
    get_ammo_total = function() return 90 end,
  }
  local sc_npc = {
    id = function() return 9500 end,
    name = function() return "sc_test_npc" end,
    alive = function() return true end,
    position = function() return make_vec(0, 0, 0) end,
    game_vertex_id = function() return 1 end,
    level_vertex_id = function() return 100 end,
    see = function() return sc_sees end,
    memory_time = function() return sc_tg - 500 end,
    in_smart_cover = function() return true end,
    active_item = function() return sc_wpn end,
    set_smart_cover_target = function() end,
    set_smart_cover_target_selector = function() end,
    set_smart_cover_target_idle = function() end,
    set_dest_smart_cover = function() end,
    set_dest_loophole = function() end,
    use_smart_covers_only = function() end,
    relation = function() return 2 end,
    character_community = function() return "csky" end,
  }
  local sc_env = make_env({
    time_global = function() return sc_tg end,
    IsStalker = function() return true end,
    IsMonster = function() return false end,
    IsWeapon = function(w) return w == sc_wpn end,
    IsWounded = function() return false end,
    game_object = { enemy = 2, friend = 0 },
    move = { run = 2, stand = 1, standing = 1, crouch = 0 },
    rq_target = { rqtStatic = 2 },
    game_graph = function() return { vertex = function() return { level_id = function() return 1 end } end } end,
    alife = function() return nil end,
    level = {
      name = function() return "zaton" end,
      object_by_id = function(id) return id == 9501 and sc_cover_obj or nil end,
      vertex_id = function() return 100 end,
      ray_pick_cover = function() return sc_ray_hit end,
    },
    utils = { level_vertex_position = function() return make_vec(0, 0, 0) end },
    db = { storage = { [9500] = { object = sc_npc, smartcover = { cover_name = "sc_cov_1", loophole_name = "lh_1" } } } },
    se_smart_cover = { registered_smartcovers = { sc_cov_1 = { id = 9501, m_game_vertex_id = 1, description = function() return "gw_tactical_low" end } } },
    smart_covers = { descriptions = sc_prof_env.definitions() },
    gw_squad_tactics = {
      sample = function() return { weapon = 9503, round_at = sc_sample_round } end,
      under_fire = function() return sc_under_fire end,
      react = function() return nil end,
      order = function() end,
      evidence_at = function() return sc_tg - 500 end,
      safe_lane = function() return true end,
      reserve = function() end,
      indoor = function() return false end,
      recently_fired = function() return false end,
      own_sight = function() return false end,
    },
    state_mgr = { set_state = function() end },
    ray_pick = function()
      return { set_position = function() end, set_direction = function() end, set_range = function() end,
        set_flags = function() end, query = function() return sc_ray_hit >= 0 end,
        get_distance = function() return sc_ray_hit end }
    end,
    ini_file = function() return { r_bool_ex = function(_, _, _, d) return d end, r_float_ex = function() return nil end, r_string_ex = function() return nil end } end,
  })
  load_script("gamedata/scripts/gw_smart_cover.script", sc_env)
  sc_env.configure(sc_env.ini_file())
  local sc_units = assert(find_upvalue(sc_env.release, "units"), "sc_env units missing")
  local sc_failed = assert(find_upvalue(sc_env.release, "failed"), "sc_env failed missing")
  local sc_claims = assert(find_upvalue(sc_env.release, "claims"), "sc_env claims missing")

  local function seed_sc_unit(extra)
    sc_units[9500] = {
      id = 9501, name = "sc_cov_1", description = "gw_tactical_low", loophole = "lh_1",
      level = 1, pos = make_vec(0, 0, 0), forward = make_vec(0, 0, 1),
      entered = true, arrived = sc_tg - 4000, started = sc_tg - 5000,
      clock_at = sc_tg - 500, sample_at = sc_tg - 500,
      command = "fire", applied = "fire", phase_until = sc_tg + 5000,
      anchor = 100, role = "hold", enemy = 9502, storage = sc_env.db.storage[9500].smartcover,
    }
    for k, v in pairs(extra or {}) do sc_units[9500][k] = v end
    sc_claims.sc_cov_1 = 9500
    sc_failed[9500] = nil
  end

  -- (b1) SC.step exit on no_fire_ms > stall_limit -> releases with 12s ban (failed[id].until_at == sc_tg + 12000)
  sc_sees = true
  seed_sc_unit({ no_fire_ms = 12000, seen_at = sc_tg })
  sc_env.step(sc_npc, { role = "hold", anchor = 100 }, sc_foe, make_vec(0, 0, 30), sc_tg, {})
  assert(sc_units[9500] == nil or sc_units[9500].exiting == true,
    "SC.step must release when no_fire_ms > stall_limit")
  assert(sc_failed[9500] ~= nil and sc_failed[9500].until_at == sc_tg + 12000,
    "SC.step no_fire_ms exit must set 12s ban in failed[id]")

  -- (b2) SC.step exit on no_sight > wait -> releases with 12s ban (failed[id].until_at == sc_tg + 12000)
  sc_sees = false
  seed_sc_unit({ no_sight_ms = 20000 })
  sc_env.step(sc_npc, { role = "hold", anchor = 100 }, sc_foe, make_vec(0, 0, 30), sc_tg, {})
  assert(sc_units[9500] == nil or sc_units[9500].exiting == true,
    "SC.step must release when no_sight > wait")
  assert(sc_failed[9500] ~= nil and sc_failed[9500].until_at == sc_tg + 12000,
    "SC.step no_sight exit must set 12s ban in failed[id]")

  -- (b3) SC.step exit on blocked_at >= blocked_limit -> still sets 30s ban in failed[id]
  sc_ray_hit = 0.2 -- muzzle blocked
  seed_sc_unit({ blocked_at = sc_tg - 5000 })
  sc_env.step(sc_npc, { role = "hold", anchor = 100 }, sc_foe, make_vec(0, 0, 30), sc_tg, {})
  assert(sc_units[9500] == nil or sc_units[9500].exiting == true,
    "SC.step must release when blocked_at >= blocked_limit")
  assert(sc_failed[9500] ~= nil and sc_failed[9500].until_at == sc_tg + 30000,
    "SC.step blocked firing line exit must preserve 30s ban in failed[id]")

  -- "window" crouch fire in action_squad_combat:fire_posture
  local _, win_men = F.squad("r31_win", 900, 0, 1, 1)
  local wn = win_men[1]
  local wsc = F.scheme(wn)
  wsc.st.kind = "window"
  wsc.st.at_cover = true
  wn.body_state = function() return move.crouch end
  Q.on_hit(wn, al_foes[1], F.time()) -- under fire
  local fp = wsc.act:fire_posture(wn, true, F.time(), F.vec(900, 30))
  assert(fp == false, "window fire_posture must allow crouching fire (false) when crouched/under fire and clear")

  -- (c) P2 #13: axr_npc_vs_box suppressed in camps, works for isolated stalker; xr_gather_items.ltx 10-15s
  local gather_ltx = parse_ltx_sections(read_all("gamedata/configs/ai_tweaks/xr_gather_items.ltx"))
  local ast = tonumber(gather_ltx.settings and gather_ltx.settings.kv.artifact_search_time)
  assert(ast and ast >= 10000 and ast <= 15000,
    "xr_gather_items.ltx artifact_search_time must be 10000..15000, got " .. tostring(ast))

  local in_camp_scheme = true
  local box_obj = {
    id = function() return 5555 end,
    name = function() return "box_wood_01" end,
    section = function() return "physic_destroyable_object" end,
    get_visual_name = function() return "dynamics\\box\\box_wood_01" end,
    position = function() return make_vec(0, 0, 1.2) end,
    level_vertex_id = function() return 101 end,
    visible = function() return true end,
  }
  local box_npc = {
    id = function() return 5001 end,
    name = function() return "box_stalker" end,
    alive = function() return true end,
    position = function() return make_vec(0, 0, 0) end,
    game_vertex_id = function() return 1 end,
    level_vertex_id = function() return 100 end,
    active_item = function() return { id = function() return 9 end, section = function() return "wpn_ak74" end } end,
    best_enemy = function() return nil end,
    see = function() return true end,
    has_info = function() return false end,
    accessible = function() return true end,
    character_community = function() return "stalker" end,
    iterate_feel_touch = function(_, fn) fn(5555) end,
  }
  local box_env = make_env({
    time_global = function() return 100000 end,
    IsWounded = function() return false end,
    level = {
      object_by_id = function(id) return id == 5555 and box_obj or nil end,
      iterate_nearest = function(_, _, _, fn) fn(box_obj) end,
    },
    db = {
      storage = { [5001] = { active_scheme = "kamp" }, [5555] = { object = box_obj } },
      level_objects = { [5555] = box_obj },
    },
    get_object_squad = function() return nil end,
    gw_squad_combat = { combat_active = function() return false end, player_order_active = function() return false end,
      assault_march_active = function() return false end, transit_march_active = function() return false end },
    xr_logic = { assign_storage_and_bind = function() return {} end },
    alun_utils = { debug_write = function() end },
    stalker_ids = { property_alive = 1, action_combat_planner = 10, action_danger_planner = 11 },
    xr_evaluators_id = { sidor_wounded_base = 20, state_mgr = 30 },
    xr_actions_id = { alife = 40, state_mgr = 50, stohe_meet_base = 60 },
    ini_file = function() return { r_bool_ex = function(_, _, _, d) return d end, r_float_ex = function() return nil end } end,
  })
  load_script("gamedata/scripts/axr_npc_vs_box.script", box_env)
  local b_st = {}
  local b_ev = box_env.evaluator_npc_vs_box(box_npc, "eva_box", b_st)
  b_ev.object = box_npc; b_ev.st = b_st
  assert(b_ev:evaluate() == false, "axr_npc_vs_box must be suppressed in kamp/base scheme")
  -- Isolated non-camp stalker
  b_st.eval_expire = nil
  box_env.db.storage[5001].active_scheme = nil
  assert(b_ev:evaluate() == true, "axr_npc_vs_box must still work for isolated non-camp stalker")

  -- (d) P2 #14: sim_factions, meta_combat_tick, damage_meta_entry, sim_smart.check_owner & gw_garrison_balance
  -- d1. sim_factions single speed_spawn/100 & post-clamp >= 30
  local sf_env = make_env({
    axr_main = { alife = { r_value = function(_, _, _, _, def) return def end },
      config = { r_value = function(_, _, k, _, def) if k == "speed_spawn" then return 50 end return def end } },
    sim_tables = { active_factions = { "stalker" }, active_levels = { 1 } },
    sim_levels = { level_information = { [1] = { faction_stats = {
      stalker = { base_count = 2, resource_count = 0, territory_count = 0, lair_count = 0, camp_count = 0, point_count = 0 }
    } } } },
    sim_offline_control = { calc_npc_on_level = function() return 1, 2, 0 end },
    sim_brain = { actor_faction = "csky" },
    sim_smart = { smart_info = {} },
    gm_actor_hunter = { hasFactionLevel = function() return false end },
    utils = { round = function(v) return math.floor(v + 0.5) end, debug = function() end },
    SIMBOARD = { smarts_by_names = {}, squads = {} },
    IsSquad = function() return false end,
    math = setmetatable({ random = function(a, b) return a end }, { __index = math }),
  })
  load_script("gamedata/scripts/sim_factions.script", sf_env)
  sf_env.faction_information.stalker = {}
  sf_env.update_faction("stalker")
  assert(sf_env.faction_information.stalker.respawn_attack >= 30,
    "sim_factions respawn_attack must clamp >= 30 after base_count<=4 scaling, got " .. tostring(sf_env.faction_information.stalker.respawn_attack))
  local sf_src = read_all("gamedata/scripts/sim_factions.script")
  local _, mult_cnt = sf_src:gsub("speed_spawn / 100", "")
  assert(mult_cnt == 1, "sim_factions must apply (speed_spawn / 100) only once, found " .. mult_cnt)

  -- d2. sim_garrison_pack.damage_meta_entry gentle scaling
  local gp_env = make_env({
    IsSmart = function(o) return o and o.is_smart == true end,
    IsSquad = function() return false end,
    game_graph = function() return { valid_vertex_id = function() return true end, vertex = function() return { level_id = function() return 1 end } end } end,
    sim_smart = { smart_spawn_limit = { base = 5 } },
    utils = { get_smart_type_name = function() return "base" end },
  })
  load_script("gamedata/scripts/sim_garrison_pack.script", gp_env)
  local g_smart = { id = 8801, is_smart = true, m_game_vertex_id = 1 }
  local g_meta = find_upvalue(gp_env.get_meta_entries, "meta_garrisons") or find_upvalue(gp_env.damage_meta_entry, "meta_by_smart")
  -- Use public add/get API or seed via ensure_meta_for_smart
  local entries = gp_env.ensure_meta_for_smart(8801)
  entries[1] = { faction = "bandit", npc_count = 4, power = 40 }
  local p_before = entries[1].power
  gp_env.damage_meta_entry(g_smart, 1)
  local loss = p_before - entries[1].power
  assert(loss >= 2 and loss <= 4,
    "damage_meta_entry for npc_count=4 must lose 2..4 power (aligned with calculate_squad_power), got " .. tostring(loss))

  -- d3. sim_offline_control meta_combat_tick: rolls=1 on just_engaged, flank_bonus, gw_zombied.on_offline_kill
  local oc_tg = 100000
  local on_kill_calls = 0
  local m_entries = { [7701] = { { faction = "bandit", npc_count = 3, power = 30 }, { faction = "bandit", npc_count = 3, power = 30 } } }
  local oc_objs = {}
  local oc_sm = { id = 7701, is_smart = true, position = make_vec(0, 0, 0), m_game_vertex_id = 101,
    name = function() return "oc_sm" end, owning_faction = "bandit" }
  oc_objs[7701] = oc_sm
  local oc_sq = {
    id = 7702, is_squad = true, online = false, registered_in_simultaion = true,
    current_action = 0, current_level_id = 1, m_game_vertex_id = 101,
    position = make_vec(0, 0, 0),
    _members = { { id = 7710 }, { id = 7711 }, { id = 7712 } },
    name = function() return "csky_sq_7702" end,
    section_name = function() return "csky_sim_squad_novice" end,
    get_squad_community = function() return "csky" end,
    npc_count = function(s) return #s._members end,
    squad_members = function(s) local i = 0 return function() i = i + 1 return s._members[i] end end,
    remove_npc = function(s, id) for i, m in ipairs(s._members) do if m.id == id then table.remove(s._members, i); break end end end,
  }
  oc_objs[7702] = oc_sq
  local oc_env = make_env({
    time_global = function() return oc_tg end,
    IsSquad = function(o) return o and o.is_squad == true end,
    IsSmart = function(o) return o and o.is_smart == true end,
    IsLeaderSquad = function() return false end,
    alife_object = function(id) return oc_objs[id] end,
    alife = function() return { level_id = function() return 1 end } end,
    game_graph = function() return { valid_vertex_id = function() return true end, vertex = function() return { level_id = function() return 1 end } end } end,
    game_relations = { get_factions_community = function(a, b) return a == b and 1000 or -4000 end },
    SIMBOARD = { squads = { [7702] = oc_sq }, smarts = {} },
    sim_tables = { squads_power_by_rank = {} },
    ui_mm_faction_editor = { GetFactionLeaderBoost = function() return 0 end, GetFactionBoost = function() return 0 end, GetLeaderName = function() return "x" end },
    utils = { round = function(v) return math.floor(v + 0.5) end, debug = function() end },
    axr_main = { config = { r_value = function(_, _, _, _, def) return def end } },
    gm_actor_hunter = { isHuntersSquad = function() return false end },
    sim_offline_to_online = { under_attack_news = function() end, under_attack_smart_news = function() end },
    sim_combat_manager = { notify_if_offline_npc_killed_faction_leader = function() end },
    gw_zombied = { on_offline_kill = function() on_kill_calls = on_kill_calls + 1 end },
    sim_garrison_pack = {
      get_meta_smart_ids_on_level = function() return { [7701] = true } end,
      get_meta_entries = function(sid) return m_entries[sid] or {} end,
      damage_meta_entry = function(sm, idx)
        local e = m_entries[sm.id][idx]
        e.npc_count = e.npc_count - 1
        if e.npc_count <= 0 then table.remove(m_entries[sm.id], idx); return true end
        return false
      end,
    },
    math = setmetatable({ random = function(_, hi) return hi and 70 or 1 end }, { __index = math }),
  })
  load_script("gamedata/scripts/sim_offline_control.script", oc_env)
  oc_env.register_fresh_squad(oc_sq)
  oc_env.squad_on_update(oc_sq)
  assert(m_entries[7701][1].npc_count == 2 and on_kill_calls == 1,
    "meta_combat_tick just_engaged must fire only 1 roll (not 2) and invoke gw_zombied.on_offline_kill")

  -- Runtime flank_bonus test: with rand=45 and equal power (30 vs 30), 1v1 loses (45<50), 4v1 wins (45+12=57>=50)
  local rand_val = 45
  oc_env.math = setmetatable({ random = function(_, hi) return hi and rand_val or 1 end }, { __index = math })
  local fl_entries = { { faction = "bandit", npc_count = 3, power = 30 } }
  m_entries[7701] = fl_entries
  local fl_sq = {
    id = 7720, is_squad = true, online = false, registered_in_simultaion = true,
    current_action = 0, current_level_id = 1, m_game_vertex_id = 101,
    position = make_vec(0, 0, 0),
    _members = { { id = 7721 }, { id = 7722 }, { id = 7723 } },
    name = function() return "csky_sq_flank" end,
    section_name = function() return "csky_sim_squad_novice" end,
    get_squad_community = function() return "csky" end,
    npc_count = function(s) return #s._members end,
    squad_members = function(s) local i = 0 return function() i = i + 1 return s._members[i] end end,
    remove_npc = function(s, id) for i, m in ipairs(s._members) do if m.id == id then table.remove(s._members, i); break end end end,
  }
  oc_objs[7720] = fl_sq
  oc_env.SIMBOARD.squads[7720] = fl_sq
  oc_env.register_fresh_squad(fl_sq)
  -- Remove previous oc_sq from squads_by_level via unregister or new smart 7705
  local fl_sm = { id = 7705, is_smart = true, position = make_vec(500, 0, 0), m_game_vertex_id = 101,
    name = function() return "fl_sm" end, owning_faction = "bandit" }
  oc_objs[7705] = fl_sm
  fl_sq.position = make_vec(500, 0, 0)
  m_entries[7705] = { { faction = "bandit", npc_count = 3, power = 21 } }
  oc_env.sim_garrison_pack.get_meta_smart_ids_on_level = function() return { [7705] = true } end
  -- With npc_count=3 (live_power == 21, entry_power == 21): 1v1 roll=45 (<50) -> squad loses 1 member
  oc_env.squad_on_update(fl_sq)
  assert(#fl_sq._members == 2 and m_entries[7705][1].npc_count == 3,
    "1v1 meta_combat_tick at roll=45 must lose without flank_bonus")
  -- Add 3 allied squads at fl_sm (allies=4, enemies=1 -> flank_bonus=12 -> 45+12=57>=50) -> garrison loses!
  fl_sq._members = { { id = 7721 }, { id = 7722 }, { id = 7723 } }
  for a_i = 1, 3 do
    local aid = 7730 + a_i
    local asq = {
      id = aid, is_squad = true, online = false, registered_in_simultaion = true,
      current_action = 0, current_level_id = 1, m_game_vertex_id = 101,
      position = make_vec(500, 0, 0), meta_combat_smart_id = 7705,
      name = function() return "csky_ally_" .. aid end,
      section_name = function() return "csky_sim_squad_novice" end,
      get_squad_community = function() return "csky" end,
      npc_count = function() return 3 end,
    }
    oc_objs[aid] = asq
    oc_env.SIMBOARD.squads[aid] = asq
    oc_env.register_fresh_squad(asq)
  end
  oc_tg = oc_tg + 8000
  oc_env.squad_on_update(fl_sq)
  assert(m_entries[7705][1].npc_count == 2,
    "4v1 meta_combat_tick must apply flank_bonus (+12) so roll=45 wins and damages garrison")
  oc_env.math = nil

  -- d4. gw_garrison_balance AI_GRACE_MS (60-90s) vs GRACE_MS (300s) runtime & sim_smart.check_owner defer
  local gb_tg = 100000
  local gb_smart_ai = { id = 8101, is_smart = true, owning_faction = "bandit", props = { base = 1 }, m_game_vertex_id = 101,
    position = make_vec(0, 0, 0), name = function() return "gb_ai" end }
  local gb_smart_act = { id = 8102, is_smart = true, owning_faction = "csky", props = { base = 1 }, m_game_vertex_id = 101,
    position = make_vec(100, 0, 0), name = function() return "gb_act" end }
  local gb_dest_ai = { id = 8103, is_smart = true, owning_faction = "bandit", props = { base = 1 }, m_game_vertex_id = 101,
    position = make_vec(50, 0, 0), name = function() return "gb_dest_ai" end }
  local gb_dest_act = { id = 8104, is_smart = true, owning_faction = "csky", props = { base = 1 }, m_game_vertex_id = 101,
    position = make_vec(150, 0, 0), name = function() return "gb_dest_act" end }
  local gb_board_smarts = {
    [8101] = { smrt = gb_smart_ai, squads = {} },
    [8102] = { smrt = gb_smart_act, squads = {} },
    [8103] = { smrt = gb_dest_ai, squads = {} },
    [8104] = { smrt = gb_dest_act, squads = {} },
  }
  local gb_sent = {}
  local function mk_gb_sq(id, faction, sm_id)
    local sq = {
      id = id, is_squad = true, registered_in_simultaion = true, current_action = 1,
      smart_id = sm_id, current_target_id = sm_id, assigned_target_id = sm_id,
      _sec = faction .. "_sim_squad_novice",
      get_squad_community = function() return faction end,
      section_name = function(s) return s._sec end,
      name = function() return faction .. "_" .. id end,
    }
    gb_board_smarts[sm_id].squads[id] = sq
    return sq
  end
  for i = 1, 6 do mk_gb_sq(8200 + i, "bandit", 8101) end
  for i = 1, 6 do mk_gb_sq(8300 + i, "csky", 8102) end

  local gb_env = make_env({
    time_global = function() return gb_tg end,
    ini_file = function() return { r_bool_ex = function(_, _, _, d) return d end, r_float_ex = function() return nil end } end,
    IsSquad = function(o) return o and o.is_squad == true end,
    IsSmart = function(o) return o and o.is_smart == true end,
    IsUniqSquad = function() return false end,
    IsLeaderSquad = function() return false end,
    alife = function() return { level_id = function() return 1 end } end,
    alife_object = function(id) return gb_board_smarts[id] and gb_board_smarts[id].smrt end,
    sim_levels = { level_information = { [1] = { smarts = { 8101, 8102, 8103, 8104 } } } },
    utils = {
      get_smart_type_name = function() return "base" end,
      resolve_board_squad = function(t, id) return t[id] end,
    },
    gw_squad_roster = { count = function() return 3 end },
    sim_squad = {
      set_target = function(sq, tid) gb_sent[sq.id] = tid; sq.assigned_target_id = tid; return true end,
      remove_squad = function() end,
    },
    sim_smart = {
      smart_spawn_limit = { base = 5 },
      get_squad_count_without_unique = function(sm)
        local c = 0; for _ in pairs(gb_board_smarts[sm.id].squads) do c = c + 1 end; return c
      end,
      squads_on_the_way = function() return 0 end,
    },
    sim_brain = { actor_faction = "csky" },
    SIMBOARD = { smarts = gb_board_smarts },
    game_graph = function() return { valid_vertex_id = function() return true end, vertex = function() return { level_id = function() return 1 end } end } end,
  })
  load_script("gamedata/scripts/gw_garrison_balance.script", gb_env)
  local ai_grace = find_upvalue(gb_env, "AI_GRACE_MS")
  local actor_grace = find_upvalue(gb_env, "GRACE_MS")
  assert(ai_grace and ai_grace >= 60000 and ai_grace <= 90000,
    "gw_garrison_balance AI_GRACE_MS must be 60-90s, got " .. tostring(ai_grace))
  assert(actor_grace == 300000, "gw_garrison_balance actor GRACE_MS must remain 300000")
  -- First tick marks surplus_since = 100000 for both AI and actor surplus squads
  gb_env.update(gb_smart_ai)
  gb_env.update(gb_smart_act)
  assert(next(gb_sent) == nil, "no surplus relocation on first tick")
  -- Advance +80000 ms (> 75000 AI_GRACE_MS, < 300000 actor GRACE_MS)
  gb_tg = gb_tg + 80000
  gb_env.update(gb_smart_ai)
  gb_env.update(gb_smart_act)
  assert(gb_sent[8206] == 8103, "AI faction surplus squad must relocate after >AI_GRACE_MS (80s)")
  assert(gb_sent[8306] == nil, "actor faction surplus squad must NOT relocate before 300s GRACE_MS")

  -- (e) P2 #15: xr_combat_camper nil last_seen_pos safe, xr_wounded draftsman & medkit cap, service_respawn hysteresis
  local cc_env = make_env({
    xr_evaluators_id = { combat_camper_base = 10 },
    xr_actions_id = { combat_camper_base = 20 },
    device = function() return { time_global = function() return 50000 end } end,
    state_mgr = { set_state = function() end },
    abort = function() error("xr_combat_camper must NOT call abort on nil last_seen_pos") end,
  })
  load_script("gamedata/scripts/xr_combat_camper.script", cc_env)
  local cc_act = cc_env.action_look_around("cc", { last_seen_pos = nil })
  cc_act.object = { name = function() return "camper_npc" end, position = function() return make_vec(0, 0, 0) end }
  cc_act.st = { last_seen_pos = nil }
  cc_act.forget_time = 60000
  cc_act.change_dir_time = 40000
  cc_act:execute() -- must return cleanly without calling abort()

  -- xr_wounded: draftsman = self.object and eat_medkit without medkit caps at 0.45 (R33)
  local last_hit_obj = nil
  local w_hp_set = nil
  local w_npc_inv = {}
  local w_env = make_env({
    time_global = function() return 100000 end,
    hit = setmetatable({ wound = 2 }, { __call = function() return {} end }),
    db = { actor = { id = function() return 0 end }, storage = { [6001] = {} } },
    utils = { load_var = function(_, k) if k == "wounded_state" then return "true" end end, save_var = function() end },
    xr_sound = { set_sound_play = function() end },
    alife_object = function(id) return { id = id } end,
    alife_release = function() end,
    ini_file = function() return { r_bool_ex = function(_, _, _, d) return d end, r_float_ex = function() return nil end, r_string_ex = function() return nil end } end,
    xr_logic = { assign_storage_and_bind = function() return {} end, pick_section_from_condlist = function() return "nil" end },
    state_mgr = { get_state = function() return "wounded" end, set_state = function() end },
    gw_squad_combat = { combat_active = function() return false end },
  })
  load_script("gamedata/scripts/xr_wounded.script", w_env)
  local w_npc = {
    _id = 6001, health = 0.15, psy_health = 1.0, bleeding = 0,
    id = function(s) return s._id end,
    name = function() return "w_npc" end,
    alive = function() return true end,
    direction = function() return make_vec(0, 0, 1) end,
    hit = function(_, h) last_hit_obj = h end,
    object = function(_, sec) return w_npc_inv[sec] end,
    set_health_ex = function(_, v) w_hp_set = v end,
  }
  local w_st = {
    hp_state = {}, hp_state_see = {}, psy_state = {},
    hp_victim = {}, hp_cover = {}, hp_fight = {},
    syndrome = {}, help_dialog = {}, use_medkit = false,
  }
  local w_mgr = w_env.Cwound_manager(w_npc, w_st)
  w_st.wound_manager = w_mgr
  w_mgr.can_use_medkit = true
  w_mgr:eat_medkit()
  assert(w_hp_set and math.abs(w_hp_set - 0.45) < 1e-6,
    "xr_wounded eat_medkit without any medkit in inventory must cap at 0.45, got " .. tostring(w_hp_set))
  w_npc_inv["medkit_script"] = { id = function() return 6099 end }
  w_mgr.can_use_medkit = true
  w_mgr:eat_medkit()
  assert(w_hp_set == 1, "xr_wounded eat_medkit WITH medkit_script must keep set_health_ex(1)")

  local act_w = w_env.action_wounded("aw", { wound_manager = w_mgr, use_medkit = false })
  act_w.object = w_npc
  act_w.a = { wound_manager = w_mgr, use_medkit = false }
  act_w:execute()
  assert(last_hit_obj and rawequal(last_hit_obj.draftsman, w_npc),
    "xr_wounded must set h.draftsman = self.object (not db.actor)")

  -- service_respawn hysteresis in sim_smart.script (15-30s)
  local ss_tg = 100000
  local under_atk = true
  local ss_env = make_env({
    time_global = function() return ss_tg end,
    game = { get_game_time = function() return { diffSec = function() return 9999 end } end },
    IsSmart = function(o) return o and o.is_smart == true end,
    IsSquad = function(o) return o and o.is_squad == true end,
    IsLeaderSquad = function() return false end,
    IsUniqSquad = function() return false end,
    SIMBOARD = { smarts = {}, squads = {} },
    sim_factions = { faction_information = { csky = { respawn_unique = 10 } } },
    sim_brain = { actor_faction = "csky" },
    axr_main = { config = { r_value = function(_, _, _, _, def) return def end } },
    sim_squad = { create_squad = function() end, remove_squad = function() end, holds_post = function() return false end },
    gw_location_pack_data = { uniqueSmarts = { test_base = { 1, 1, 0, 0, 0 } } },
    gw_squad_roster = { count = function() return 1 end, departing = function() return false end },
    gw_squad_combat = { combat_active = function() return false end },
    game_relations = {
      is_factions_enemies = function(a, b) return a ~= b end,
      get_factions_community = function(a, b) return a == b and 1000 or -4000 end,
    },
    utils = { resolve_board_squad = function(t, id) return t[id] end, get_smart_type_name = function() return "base" end },
    db = { storage = {} },
    smart_terrain = { se_smart_terrain = {} },
    game_graph = function() return { valid_vertex_id = function() return true end, vertex = function() return { level_id = function() return 1 end } end } end,
    sim_offline_control = { ocs_power_table = {} },
    sim_garrison_pack = { get_meta_service_counts = function() return {} end, get_meta_entries = function() return {} end },
    gw_squad_reports = { captured = function() end },
    sim_offline_to_online = { capture_news = function() end },
  })
  load_script("gamedata/scripts/sim_smart.script", ss_env)
  local svc_sm = {
    id = 7101, is_smart = true, online = true, owning_faction = "csky",
    position = make_vec(0, 0, 0), m_game_vertex_id = 1,
    name = function() return "test_base" end,
  }
  ss_env.SIMBOARD.smarts[7101] = { squads = {} }
  local paused_tbl = assert(find_upvalue(ss_env.check_npc, "service_respawn_paused"), "service_respawn_paused missing")
  -- Override service_point_under_attack via manual_capture flag
  svc_sm.manual_capture = true
  ss_env.check_npc(svc_sm)
  assert(paused_tbl[7101] == "csky", "precondition: service_respawn paused during attack")
  svc_sm.manual_capture = nil -- threat transiently clears
  ss_tg = ss_tg + 5000 -- only 5s (< 15s hysteresis)
  ss_env.check_npc(svc_sm)
  assert(paused_tbl[7101] ~= nil, "service_respawn must hold hysteresis across brief <15s calm")
  ss_tg = ss_tg + 25000 -- > 20s-30s continuous calm
  ss_env.check_npc(svc_sm)
  assert(paused_tbl[7101] == nil, "service_respawn must clear pause after >=20s continuous calm")

  -- sim_smart.check_owner: defers normal surplus to gw_garrison_balance when active, trims when absent (C11)
  local co_removed = 0
  local co_sm = {
    id = 7102, is_smart = true, online = false, owning_faction = "bandit",
    position = make_vec(0, 0, 0), m_game_vertex_id = 1, props = { base = 1 },
    name = function() return "co_base" end,
  }
  local co_squads = {}
  for i = 1, 6 do
    local sid = 7200 + i
    co_squads[sid] = {
      id = sid, is_squad = true, online = false, registered_in_simultaion = true,
      current_action = 1, player_id = "bandit", smart_id = 7102,
      position = make_vec(0, 0, 0), m_game_vertex_id = 1,
      section_name = function() return "bandit_sim_squad_novice" end,
      get_squad_community = function() return "bandit" end,
      npc_count = function() return 1 end,
      squad_members = function() return function() return nil end end,
    }
  end
  ss_env.alife_object = function(id) return co_squads[id] end
  ss_env.SIMBOARD.smarts[7102] = { squads = co_squads }
  ss_env.sim_brain = { actor_faction = "csky" }
  ss_env.sim_squad = { remove_squad = function(sq) co_removed = co_removed + 1; co_squads[sq.id] = nil end, holds_post = function() return false end }
  ss_env.sim_tables = { squads_power_by_rank = {}, registered_squads = {} }
  ss_env.gw_garrison_balance = { is_enabled = function() return true end }
  ss_env.check_owner(co_sm)
  assert(co_removed == 0, "check_owner must defer regular surplus (6 vs limit 5) to active gw_garrison_balance")
  ss_env.gw_garrison_balance = nil
  ss_env.check_owner(co_sm)
  assert(co_removed == 1, "check_owner must still trim surplus when gw_garrison_balance is absent (C11)")
end)

-- ============================================================================
-- 11. Protected Scope, R30 Non-Regression & Static Format / OX2 / col0 Gates
-- ============================================================================
case("R31_11_protected_scope_r30_non_regression_and_static_invariants", function()
  -- Protected: gw_squad_combat.ltx keeps debug = true
  local ltx = parse_ltx_sections(read_all("gamedata/configs/ai_tweaks/gw_squad_combat.ltx"))
  assert(ltx.settings and ltx.settings.kv.debug == "true",
    "gw_squad_combat.ltx MUST keep debug = true (P0 #5 skipped)")

  -- R30 non-regression: xr_reach_task col0 == 29 & post_combat_idle march skips
  local rt_src = read_all("gamedata/scripts/xr_reach_task.script")
  local rt_col0 = 0
  for ln in rt_src:gmatch("([^\r\n]+)") do
    if ln:match("^local%s+function%s+[%a_]") or ln:match("^local%s+[%a_]") then rt_col0 = rt_col0 + 1 end
  end
  assert(rt_col0 == 29, "xr_reach_task.script col0 must stay 29, got " .. rt_col0)

  local pci_src = read_all("gamedata/scripts/post_combat_idle.script")
  assert(pci_src:find("transit_march_active", 1, true) and pci_src:find("assault_march_active", 1, true),
    "post_combat_idle.script must retain R30 march skip guards")

  -- gw_squad_combat.script col0 <= 181
  local gsc_src = read_all("gamedata/scripts/gw_squad_combat.script")
  local gsc_col0 = 0
  for ln in gsc_src:gmatch("([^\r\n]+)") do
    if ln:match("^local%s+function%s+[%a_]") or ln:match("^local%s+[%a_]") then gsc_col0 = gsc_col0 + 1 end
  end
  assert(gsc_col0 <= 181, "gw_squad_combat.script col0 must remain <= 181, got " .. gsc_col0)

  -- Pure CRLF, loadstring compilation, and OpenXRay +2 (< 198) across all R31 target files
  local r31_files = {
    { path = "gamedata/scripts/surge_manager.script", script = true },
    { path = "gamedata/scripts/psi_storm_manager.script", script = true },
    { path = "gamedata/scripts/gw_location_pack_data.script", script = true },
    { path = "gamedata/scripts/sim_brain.script", script = true },
    { path = "gamedata/scripts/gw_squad_combat.script", script = true },
    { path = "gamedata/scripts/xrs_facer.script", script = true },
    { path = "gamedata/scripts/axr_stalker_panic.script", script = true },
    { path = "gamedata/scripts/gulag_general.script", script = true },
    { path = "gamedata/scripts/gw_squad_tactics.script", script = true },
    { path = "gamedata/scripts/state_mgr.script", script = true },
    { path = "gamedata/scripts/state_mgr_weapon.script", script = true },
    { path = "gamedata/scripts/state_mgr_animation.script", script = true },
    { path = "gamedata/scripts/state_mgr_animstate.script", script = true },
    { path = "gamedata/scripts/xr_eat_medkit.script", script = true },
    { path = "gamedata/scripts/xr_help_wounded.script", script = true },
    { path = "gamedata/scripts/xr_motivator.script", script = true },
    { path = "gamedata/scripts/ph_door.script", script = true },
    { path = "gamedata/scripts/xr_reach_task.script", script = true },
    { path = "gamedata/scripts/gw_smart_cover.script", script = true },
    { path = "gamedata/scripts/axr_npc_vs_box.script", script = true },
    { path = "gamedata/scripts/sim_factions.script", script = true },
    { path = "gamedata/scripts/sim_offline_control.script", script = true },
    { path = "gamedata/scripts/sim_garrison_pack.script", script = true },
    { path = "gamedata/scripts/sim_smart.script", script = true },
    { path = "gamedata/scripts/gw_garrison_balance.script", script = true },
    { path = "gamedata/scripts/xr_combat_camper.script", script = true },
    { path = "gamedata/scripts/xr_wounded.script", script = true },
    { path = "gamedata/configs/misc/simulation_objects_props.ltx", script = false },
    { path = "gamedata/configs/ai_tweaks/xr_gather_items.ltx", script = false },
    { path = "gamedata/configs/ai_tweaks/gw_squad_combat.ltx", script = false },
  }

  for _, sp in ipairs(r31_files) do
    local src = read_all(sp.path)
    local crlf, bare_lf, bare_cr = 0, 0, 0
    for i = 1, #src do
      local b = src:byte(i)
      if b == 10 then
        if i > 1 and src:byte(i - 1) == 13 then crlf = crlf + 1 else bare_lf = bare_lf + 1 end
      elseif b == 13 then
        if i == #src or src:byte(i + 1) ~= 10 then bare_cr = bare_cr + 1 end
      end
    end
    assert(crlf > 0 and bare_lf == 0 and bare_cr == 0,
      string.format("%s not pure CRLF (crlf=%d bare_lf=%d bare_cr=%d)", sp.path, crlf, bare_lf, bare_cr))

    if sp.script then
      assert(loadstring(src, "@" .. sp.path), sp.path .. " loadstring failed")
      local lo, hi = 0, 200
      while lo < hi do
        local mid = math.floor((lo + hi + 1) / 2)
        local pad = {}
        for i = 1, mid do pad[i] = "local _p" .. i end
        if loadstring("local function _xr_wrap(_p0, _p1)\n" .. table.concat(pad, "; ") .. "\n" .. src .. "\nend") then
          lo = mid
        else
          hi = mid - 1
        end
      end
      local total = 200 - lo
      assert(total < 198, string.format("%s ox2 total=%d >= 198", sp.path, total))
    end
  end
end)

print(string.format("ALL R31 CNPP AUDIT FIXES PASSED (%d/%d)", passed, passed))

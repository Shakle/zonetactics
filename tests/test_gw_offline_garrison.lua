-- Comprehensive unit tests for Zone Tactics 1.0.3 offline combat, packed garrison,
-- named 1-man officer slot exemption, PDA fighter counts, and Clear Sky vanilla cleanup.
-- Run: luajit tests/test_gw_offline_garrison.lua gamedata/scripts
local scripts_dir = assert(arg[1], "scripts directory required")

local function read_file(path)
  local f = assert(io.open(path, "rb"))
  local s = f:read("*a"):gsub("\r\n", "\n")
  f:close()
  return s
end

local function vec(x, y, z)
  local v = { x = x or 0, y = y or 0, z = z or 0 }
  function v:distance_to_sqr(o)
    local dx = self.x - (o.x or 0)
    local dy = self.y - (o.y or 0)
    local dz = self.z - (o.z or 0)
    return dx * dx + dy * dy + dz * dz
  end
  function v:distance_to(o)
    return math.sqrt(self:distance_to_sqr(o))
  end
  function v:set(nx, ny, nz)
    self.x, self.y, self.z = nx or 0, ny or 0, nz or 0
    return self
  end
  return v
end

local function make_ltx(sections)
  return {
    section_exist = function(_, s) return sections[s] ~= nil end,
    line_exist = function(_, s, k)
      local sec = sections[s]
      return sec ~= nil and sec[k] ~= nil
    end,
    r_string_ex = function(_, s, k)
      local sec = sections[s]
      if not sec or sec[k] == nil then return nil end
      return tostring(sec[k])
    end,
    r_string = function(_, s, k)
      local sec = sections[s]
      assert(sec and sec[k] ~= nil, "missing key " .. tostring(s) .. "." .. tostring(k))
      return tostring(sec[k])
    end,
    r_bool_ex = function(_, s, k, default)
      local sec = sections[s]
      if not sec or sec[k] == nil then return default end
      return sec[k]
    end,
    r_float_ex = function(_, s, k, default)
      local sec = sections[s]
      if not sec or sec[k] == nil then return default end
      return tonumber(sec[k]) or default
    end,
    r_line_ex = function(_, s, idx)
      local sec = sections[s]
      if not sec then return false, nil, nil end
      local keys = {}
      for k in pairs(sec) do keys[#keys + 1] = k end
      table.sort(keys)
      local k = keys[idx + 1]
      return k ~= nil, k, k and tostring(sec[k]) or nil
    end,
    section_for_each = function(_, fn)
      for s in pairs(sections) do fn(s) end
    end,
  }
end

local function default_sys_sections()
  return {
    -- Standard 14 Clear Sky & Alfa & Dead & Bandit combat tiers
    csky_sim_squad_novice = { faction = "csky", npc_random = "sim_default_csky_0", npc_in_squad = "3, 3" },
    csky_sim_squad_advanced = { faction = "csky", npc_random = "sim_default_csky_2", npc_in_squad = "3, 3" },
    csky_sim_squad_veteran = { faction = "csky", npc_random = "sim_default_csky_3", npc_in_squad = "3, 3" },
    csky_sim_squad_master = { faction = "csky", npc_random = "sim_default_csky_4", npc_in_squad = "3, 3" },
    -- Hypothetical 1,1 standard tier (must still NOT be misclassified as named single)
    csky_sim_squad_legend = { faction = "csky", npc_random = "sim_default_csky_5", npc_in_squad = "1, 1" },

    bandit_sim_squad_novice = { faction = "bandit", npc_random = "sim_default_bandit_0", npc_in_squad = "3, 3" },
    bandit_sim_squad_advanced = { faction = "bandit", npc_random = "sim_default_bandit_2", npc_in_squad = "3, 3" },
    bandit_sim_squad_trader = { faction = "bandit", npc = "bandit_trader", npc_in_squad = "1, 1" },
    bandit_sim_squad_mechanic = { faction = "bandit", npc = "bandit_mechanic", npc_in_squad = "1, 1" },
    bandit_sim_squad_barmen = { faction = "bandit", npc = "bandit_barmen", npc_in_squad = "1, 1" },
    bandit_sim_squad_medik = { faction = "bandit", npc = "bandit_medik", npc_in_squad = "1, 1" },
    bandit_sim_squad_explorer = { faction = "bandit", npc = "bandit_explorer", npc_in_squad = "1, 1" },
    bandit_sim_squad_leader = { faction = "bandit", npc = "bandit_leader", npc_in_squad = "1, 1" },

    -- Alfa (jup_factory)
    alfa_sim_squad_advanced = { faction = "alfa", npc_random = "sim_default_alfa_2", npc_in_squad = "3, 3" },
    alfa_sim_squad_veteran = { faction = "alfa", npc_random = "sim_default_alfa_3", npc_in_squad = "3, 3" },
    alfa_sim_squad_leader = { faction = "alfa", npc_random = "sim_default_alfa_leader", npc_in_squad = "1, 1" },
    alfa_sim_squad_trader = { faction = "alfa", npc_random = "sim_default_alfa_trader", npc_in_squad = "1, 1" },
    alfa_sim_squad_mechanic = { faction = "alfa", npc_random = "sim_default_alfa_mechanic", npc_in_squad = "1, 1" },
    alfa_sim_squad_barmen = { faction = "alfa", npc_random = "sim_default_alfa_barmen", npc_in_squad = "1, 1" },
    alfa_sim_squad_medik = { faction = "alfa", npc_random = "sim_default_alfa_medik", npc_in_squad = "1, 1" },
    alfa_sim_squad_explorer = { faction = "alfa", npc_random = "sim_default_alfa_explorer", npc_in_squad = "1, 1" },
    alfa_sim_squad_unik = { faction = "alfa", npc_random = "sim_default_alfa_unik", npc_in_squad = "1, 1" },
    alfa_sim_squad_major_anvil = { faction = "alfa", npc_random = "sim_default_alfa_major_anvil", npc_in_squad = "1, 1" },
    alfa_sim_squad_major_ram = { faction = "alfa", npc_random = "sim_default_alfa_major_ram", npc_in_squad = "1, 1" },
    alfa_sim_squad_general_ironwall = { faction = "alfa", npc_random = "sim_default_alfa_general_ironwall", npc_in_squad = "1, 1" },
    alfa_sim_squad_colonel_breaker = { faction = "alfa", npc_random = "sim_default_alfa_colonel_breaker", npc_in_squad = "1, 1" },
    alfa_sim_squad_colonel_bulwark = { faction = "alfa", npc_random = "sim_default_alfa_colonel_bulwark", npc_in_squad = "1, 1" },

    -- Dead (jup_south_bunker)
    dead_sim_squad_advanced = { faction = "dead", npc_random = "sim_default_dead_2", npc_in_squad = "3, 3" },
    dead_sim_squad_leader = { faction = "dead", npc_random = "sim_default_dead_leader", npc_in_squad = "1, 1" },
    dead_sim_squad_trader = { faction = "dead", npc_random = "sim_default_dead_trader", npc_in_squad = "1, 1" },
    dead_sim_squad_mechanic = { faction = "dead", npc_random = "sim_default_dead_mechanic", npc_in_squad = "1, 1" },
    dead_sim_squad_barmen = { faction = "dead", npc_random = "sim_default_dead_barmen", npc_in_squad = "1, 1" },
    dead_sim_squad_medik = { faction = "dead", npc_random = "sim_default_dead_medik", npc_in_squad = "1, 1" },
    dead_sim_squad_explorer = { faction = "dead", npc_random = "sim_default_dead_explorer", npc_in_squad = "1, 1" },
    dead_sim_squad_voice_of_void = { faction = "dead", npc_random = "sim_default_dead_voice_of_void", npc_in_squad = "1, 1" },
    dead_sim_squad_ash_of_faith = { faction = "dead", npc_random = "sim_default_dead_ash_of_faith", npc_in_squad = "1, 1" },
    dead_sim_squad_shadow_of_exodus = { faction = "dead", npc_random = "sim_default_dead_shadow_of_exodus", npc_in_squad = "1, 1" },

    -- Fixed-npc 1-man and 2-man specials (no npc_in_squad / npc_random)
    bandit_sim_squad_kocherga = { faction = "bandit", npc = "sim_default_bandit_kocherga" },
    bandit_sim_squad_pair = { faction = "bandit", npc = "sim_default_bandit_a, sim_default_bandit_b" },
    bandit_sim_squad_duo_rng = { faction = "bandit", npc_random = "sim_default_bandit_2", npc_in_squad = "1, 2" },

    -- Fantom, Greh, Monsters, Zombied
    fantom_sim_squad_glitch = { faction = "fantom", npc_random = "sim_default_fantom_glitch", npc_in_squad = "1, 1" },
    greh_sim_squad_voron = { faction = "greh", npc_random = "sim_default_greh_voron", npc_in_squad = "1, 1" },
    simulation_bloodsucker = { faction = "monster_predatory_day", npc_random = "bloodsucker_normal", npc_in_squad = "1, 1" },
    monster_sim_squad_boss = { faction = "monster", npc_random = "gigant_normal", npc_in_squad = "1, 1" },
    monster_predatory_day_sim_squad_alpha = { faction = "monster_predatory_day", npc_random = "chimera_normal", npc_in_squad = "1, 1" },
    zombied_sim_squad_advanced = { faction = "zombied", npc_random = "sim_default_zombied_2", npc_in_squad = "3, 3" },
    zombied_sim_squad_boss = { faction = "zombied", npc_random = "sim_default_zombied_boss", npc_in_squad = "1, 1" },
    zombied_sim_squd_zombied_zver = { faction = "zombied", npc_random = "sim_default_zombied_zver", npc_in_squad = "1, 1" },
  }
end

local function make_env(opts)
  opts = opts or {}
  local now = opts.now or 10000
  local actor_level = opts.actor_level or 1
  local objects = {}
  local vertex_to_level = { [1] = 1, [2] = 2, [3] = 3 }
  local callbacks = {}
  local logs = {}
  local debug_logs = {}
  local created_objects = {}
  local removed_squads = {}
  local sent_targets = {}
  local custom_configs = opts.custom_configs or {}
  local sys_sections = opts.sys_sections or default_sys_sections()
  local combat_cfg = opts.combat_cfg or {
    settings = {
      garrison_balance = opts.balance_enabled ~= false,
      garrison_check_ms = 20000,
      garrison_surplus_grace_ms = 300000,
    },
  }
  local relations = opts.relations or {}
  local rng_fn = opts.random_fn

  local function rel_key(a, b) return tostring(a) .. "|" .. tostring(b) end
  local function is_enemy(a, b)
    if not a or not b or a == b then return false end
    local r = relations[rel_key(a, b)] or relations[rel_key(b, a)]
    if r ~= nil then return r < -1000 end
    return a ~= b
  end
  local function rel_value(a, b)
    if a == b then return 1000 end
    local r = relations[rel_key(a, b)] or relations[rel_key(b, a)]
    if r ~= nil then return r end
    return -2000
  end

  local function includes(str, ...)
    for i = 1, select("#", ...) do
      local tok = select(i, ...)
      if string.match(str, tok) or str == tok then return true end
    end
    return false
  end

  local env
  local math_proxy = setmetatable({
    random = function(...)
      if rng_fn then return rng_fn(...) end
      return math.random(...)
    end,
  }, { __index = math })

  env = {
    math = math_proxy,
    table = table,
    string = string,
    os = os,
    pairs = pairs,
    ipairs = ipairs,
    next = next,
    type = type,
    tostring = tostring,
    tonumber = tonumber,
    assert = assert,
    error = error,
    pcall = pcall,
    select = select,
    setmetatable = setmetatable,
    getmetatable = getmetatable,
    MAX_COUNT_ID_SIZE = 65535,
    strformat = string.format,
    GetString = function(s) return tostring(s) end,
    printf = function(fmt, ...)
      local ok, msg = pcall(string.format, tostring(fmt), ...)
      logs[#logs + 1] = ok and msg or tostring(fmt)
    end,
    time_global = function() return now end,
    vector = function() return vec(0, 0, 0) end,
    RegisterScriptCallback = function(name, fn)
      callbacks[name] = callbacks[name] or {}
      callbacks[name][#callbacks[name] + 1] = fn
    end,
    clsid = { smart_terrain = 10, online_offline_group_s = 20, script_trader = 30 },
    is_squad_monster = {
      monster_predatory_day = true,
      monster_predatory_night = true,
      monster_vegetarian = true,
      monster_zombied_day = true,
      monster_zombied_night = true,
      monster_special = true,
      monster = true,
    },
    IsSmart = function(o) return type(o) == "table" and o._is_smart == true end,
    IsSquad = function(o) return type(o) == "table" and o._is_squad == true end,
    IsMonster = function(o) return type(o) == "table" and o._is_monster == true end,
    IsLeaderSquad = function(sq)
      if type(sq) ~= "table" or sq._is_squad ~= true then return false end
      local ok, sn = pcall(function() return sq:section_name() end)
      return ok and type(sn) == "string" and string.find(sn, "_sim_squad_leader") ~= nil
    end,
    IsUniqSquad = function(sq)
      if type(sq) ~= "table" or sq._is_squad ~= true then return false end
      local sec = type(sq.section_name) == "function" and sq:section_name() or sq:name()
      return includes(sec, "trader", "mechanic", "barmen", "medik", "medic", "unik", "explorer", "leader")
    end,
    IsUniqSquadExcludeLeader = function(sq)
      if type(sq) ~= "table" or sq._is_squad ~= true then return false end
      local sec = type(sq.section_name) == "function" and sq:section_name() or sq:name()
      return includes(sec, "trader", "mechanic", "barmen", "medik", "medic", "unik", "explorer")
    end,
    alife = function()
      return {
        level_id = function() return actor_level end,
        has_enough_ids = function() return true end,
        actor = function() return { position = vec(9999, 0, 9999), community = function() return "csky" end } end,
        create = function(_, sec, ...)
          created_objects[#created_objects + 1] = sec
          return { id = 60000 + #created_objects, section_name = function() return sec end }
        end,
        release = function() end,
      }
    end,
    alife_object = function(id) return objects[id] end,
    game_graph = function()
      return {
        valid_vertex_id = function(_, gvid) return vertex_to_level[gvid] ~= nil end,
        vertex = function(_, gvid)
          local lvl = assert(vertex_to_level[gvid], "invalid gvid: " .. tostring(gvid))
          return { level_id = function() return lvl end }
        end,
      }
    end,
    game = {
      get_game_time = function()
        return {
          diffSec = function() return 9999 end,
        }
      end,
      CTime = function() return {} end,
    },
    level = {
      get_time_hours = function() return 12 end,
    },
    system_ini = function()
      if opts.no_system_ini then return nil end
      return make_ltx(sys_sections)
    end,
    config_file_exists = function(path) return custom_configs[path] ~= nil end,
    ini_file = function(path)
      if path == "ai_tweaks\\gw_squad_combat.ltx" then
        return make_ltx(combat_cfg)
      elseif path == "misc\\smart_terrain_masks.ltx" then
        return make_ltx({})
      elseif custom_configs[path] then
        return make_ltx(custom_configs[path])
      end
      return nil
    end,
    SIMBOARD = { smarts = {}, squads = {} },
    gw_location_pack_data = { uniqueSmarts = {} },
    smart_owners = {},
    db = { storage = {}, actor = nil, actor_binder = {}, smart_terrain_by_id = {} },
    axr_main = {
      alife = { r_value = function(_, _, _, _, def) return def end },
      config = { r_value = function(_, _, _, _, def) return def end },
    },
    smart_terrain = {
      se_smart_terrain = {},
      smart_terrain_squad_count = function(sq_tbl)
        local n = 0
        for _ in pairs(sq_tbl or {}) do n = n + 1 end
        return n
      end,
    },
    sim_levels = { level_information = {} },
    sim_factions = { faction_information = {} },
    sim_brain = {
      initialized = true,
      actor_faction = opts.actor_faction or "csky",
      check_individual_smart_pop = function() return 15 end,
    },
    sim_tables = {
      squads_power_by_rank = {
        csky = { novice = 10, advanced = 20, veteran = 30, master = 40, legend = 50 },
        bandit = { novice = 10, advanced = 20, veteran = 30 },
        alfa = { advanced = 25, veteran = 35 },
        dead = { advanced = 25 },
        zombied = { advanced = 15 },
      },
      level_offsets = {},
      ignore = {},
    },
    ui_mm_faction_editor = {
      GetFactionLeaderBoost = function() return 15 end,
      GetFactionBoost = function() return 0 end,
      GetName = function(f) return tostring(f) end,
    },
    game_relations = {
      is_factions_enemies = is_enemy,
      get_factions_community = rel_value,
      is_factions_friends = function(a, b) return a == b end,
      is_factions_neutrals = function() return false end,
    },
    sim_combat_manager = {
      notify_if_offline_npc_killed_faction_leader = function() end,
    },
    sim_offline_to_online = {
      under_attack_smart_news = function() end,
      switch_control_news = function() end,
    },
    sim_smart_capture = {
      capture_dist = 1500,
      smart_terrain_on_update = function() end,
    },
    gw_squad_reports = {
      captured = function() return false end,
    },
    gw_squad_roster = {
      count = function(sq) return sq and sq:npc_count() or 0 end,
      departing = function(sq, smart)
        local t = sq and sq.assigned_target_id
        return type(t) == "number" and t >= 0 and t < 65535 and smart and t ~= smart.id
      end,
    },
    sim_squad = {
      followers = {},
      holds_post = function() return false end,
      player_order_protected = function() return false end,
      set_target = function(sq, target_id, _, reason)
        sent_targets[#sent_targets + 1] = { squad_id = sq.id, target_id = target_id, reason = reason }
        sq.assigned_target_id = target_id
        sq.current_target_id = target_id
        sq.current_action = 0
        return true
      end,
      remove_squad = function(sq, reason)
        removed_squads[#removed_squads + 1] = {
          id = sq.id,
          section = sq:section_name(),
          reason = reason,
        }
        sq.__gw_released = true
        objects[sq.id] = nil
        if sq.smart_id and env.SIMBOARD.smarts[sq.smart_id] then
          env.SIMBOARD.smarts[sq.smart_id].squads[sq.id] = nil
        end
        if env.sim_offline_control and env.sim_offline_control.squads_by_level and sq.current_level_id then
          local t = env.sim_offline_control.squads_by_level[sq.current_level_id]
          if t then t[sq.id] = nil end
        end
      end,
      create_squad = function(smart, faction, _, sec)
        created_objects[#created_objects + 1] = sec
        return nil
      end,
    },
    utils = {
      round = function(x) return math.floor((x or 0) + 0.5) end,
      debug = function(fmt, ...)
        local ok, msg = pcall(string.format, tostring(fmt), ...)
        debug_logs[#debug_logs + 1] = ok and msg or tostring(fmt)
      end,
      debug_stack = function() end,
      error = function(fmt, ...) error("utils.error: " .. string.format(tostring(fmt), ...)) end,
      warn = function() end,
      resolve_board_squad = function(squads, id)
        local obj = objects[id]
        if obj and obj._is_squad and not obj.__gw_released then return obj end
        local raw = squads and squads[id]
        if type(raw) == "table" and raw._is_squad and not raw.__gw_released then return raw end
        return nil
      end,
      get_smart_type_name = function(smart)
        if smart.props then
          for _, k in ipairs({ "base", "camp", "resource", "territory", "point", "lair" }) do
            if (smart.props[k] or 0) > 0 then return k end
          end
        end
        return "base"
      end,
      parse_names = function(s)
        local out = {}
        for tok in tostring(s or ""):gmatch("[^,%s]+") do out[#out + 1] = tok end
        return out
      end,
    },
    alun_utils = {
      str_explode = function(str, sep)
        local out = {}
        for part in tostring(str or ""):gmatch("[^" .. sep .. "]+") do
          out[#out + 1] = part:match("^%s*(.-)%s*$")
        end
        return out
      end,
      load_var = function() end,
    },
    class = function(name)
      return function()
        local cls = {}
        cls.__index = cls
        env[name] = cls
        return cls
      end
    end,
    cse_alife_online_offline_group = {},
  }
  env._G = env

  local function load_mod(filename, global_name)
    local mod_env = setmetatable({}, { __index = env })
    local chunk = assert(loadstring(read_file(scripts_dir .. "/" .. filename), "@" .. filename))
    setfenv(chunk, mod_env)
    chunk()
    if global_name then
      env[global_name] = mod_env
    end
    return mod_env
  end

  local function emit(name, ...)
    for _, fn in ipairs(callbacks[name] or {}) do
      fn(...)
    end
  end

  local function make_smart(o)
    local id = assert(o.id)
    local lvl = o.level_id or 2
    local gvid = o.gvid or lvl
    vertex_to_level[gvid] = lvl
    local smart = {
      _is_smart = true,
      id = id,
      _name = o.name or ("smart_" .. id),
      owning_faction = o.owner or "none",
      last_owner = o.owner or "none",
      props = o.props or { base = 1 },
      max_population = o.max_population or 15,
      position = o.position or vec(0, 0, 0),
      m_game_vertex_id = gvid,
      level_id = lvl,
      arrive_dist = o.arrive_dist or 26,
      manual_capture = o.manual_capture,
      time_to_capture = o.time_to_capture,
      online = o.online or false,
      first_update = o.first_update ~= false,
      name = function(self) return self._name end,
    }
    objects[id] = smart
    env.SIMBOARD.smarts[id] = { smrt = smart, squads = {}, population = 0 }
    env.sim_levels.level_information[lvl] = env.sim_levels.level_information[lvl] or { smarts = {} }
    local smarts_list = env.sim_levels.level_information[lvl].smarts
    smarts_list[#smarts_list + 1] = id
    env.smart_owners[id] = smart.owning_faction ~= "none" and smart.owning_faction or nil
    return smart
  end

  local function make_squad(o)
    local id = assert(o.id)
    local lvl = o.level_id or 2
    local gvid = o.gvid or lvl
    vertex_to_level[gvid] = lvl
    local members = {}
    local n = o.npc_count or 3
    for i = 1, n do
      local mid = id * 10 + i
      members[i] = { id = mid, section_name = function() return o.member_section or "sim_default_stalker" end }
      objects[mid] = members[i]
    end
    local sq = {
      _is_squad = true,
      id = id,
      _name = o.name or (o.section .. tostring(id)),
      _section = assert(o.section),
      _faction = assert(o.faction),
      _members = members,
      player_id = o.faction,
      registered_in_simultaion = o.registered ~= false,
      current_action = o.current_action ~= nil and o.current_action or 1,
      smart_id = o.smart_id,
      current_target_id = o.current_target_id or o.smart_id,
      assigned_target_id = o.assigned_target_id or o.smart_id,
      position = o.position or vec(0, 0, 0),
      m_game_vertex_id = gvid,
      current_level_id = lvl,
      online = o.online or false,
      scripted_target = o.scripted_target,
      meta_combat_smart_id = o.meta_combat_smart_id,
      name = function(self) return self._name end,
      section_name = function(self) return self._section end,
      get_squad_community = function(self) return self._faction end,
      get_script_target = function(self) return self.scripted_target end,
      npc_count = function(self) return #self._members end,
      squad_members = function(self)
        local i = 0
        return function()
          i = i + 1
          return self._members[i]
        end
      end,
      remove_npc = function(self, npc_id)
        for i, m in ipairs(self._members) do
          if m.id == npc_id then
            table.remove(self._members, i)
            objects[npc_id] = nil
            break
          end
        end
        if #self._members == 0 then
          self.__gw_released = true
          objects[self.id] = nil
          if o.poison_on_release then
            -- Simulate Luabind hard-released userdata: forbid any access other than __gw_released.
            local released_flag = true
            for k in pairs(self) do self[k] = nil end
            setmetatable(self, {
              __index = function(_, k)
                if k == "__gw_released" then return released_flag end
                error("USE-AFTER-RELEASE on squad field: " .. tostring(k))
              end,
              __newindex = function(_, k)
                error("USE-AFTER-RELEASE write on squad field: " .. tostring(k))
              end,
            })
          end
        end
      end,
      setRandomTarget = function(self)
        sent_targets[#sent_targets + 1] = { squad_id = self.id, target_id = "random", reason = "setRandomTarget" }
      end,
    }
    objects[id] = sq
    if o.on_board_smart_id then
      env.SIMBOARD.smarts[o.on_board_smart_id].squads[id] = sq
    elseif o.smart_id and o.on_board ~= false and env.SIMBOARD.smarts[o.smart_id] then
      env.SIMBOARD.smarts[o.smart_id].squads[id] = sq
    end
    if o.in_level_index and env.sim_offline_control then
      env.sim_offline_control.squads_by_level[lvl] = env.sim_offline_control.squads_by_level[lvl] or {}
      env.sim_offline_control.squads_by_level[lvl][id] = true
    end
    return sq
  end

  return {
    env = env,
    objects = objects,
    logs = logs,
    debug_logs = debug_logs,
    created_objects = created_objects,
    removed_squads = removed_squads,
    sent_targets = sent_targets,
    set_time = function(t) now = t end,
    set_actor_level = function(l) actor_level = l end,
    set_random = function(fn) rng_fn = fn end,
    set_no_system_ini = function(v) opts.no_system_ini = v end,
    load_mod = load_mod,
    emit = emit,
    make_smart = make_smart,
    make_squad = make_squad,
  }
end

local function load_core_stack(h)
  local pack = h.load_mod("sim_garrison_pack.script", "sim_garrison_pack")
  local ocs = h.load_mod("sim_offline_control.script", "sim_offline_control")
  local smart_mod = h.load_mod("sim_smart.script", "sim_smart")
  local bal = h.load_mod("gw_garrison_balance.script", "gw_garrison_balance")
  pack.on_game_start()
  ocs.on_game_start()
  return pack, ocs, smart_mod, bal
end

local passed = 0
local function test(name, fn)
  fn()
  passed = passed + 1
  print("PASS " .. name)
end

-- ============================================================================
-- 1. Clear Sky 5,5 hardcode removal & gm_armament cleanliness
-- ============================================================================

test("1. sim_squad_scripted removes csky 5,5 hardcode; full_size/create_npc respect vanilla 3,3 and custom override", function()
  local sq_src = read_file(scripts_dir .. "/sim_squad_scripted.script")
  assert(not sq_src:find("csky_regular_sections", 1, true), "csky_regular_sections must be removed")
  assert(not sq_src:find('"5,5"', 1, true), 'hardcoded "5,5" must be removed')
  assert(not sq_src:find("[map_spawn] csky section", 1, true), "csky debug printf must be removed")

  local arm_src = read_file(scripts_dir .. "/gm_armament.script")
  assert(not arm_src:lower():find("csky", 1, true), "gm_armament.script must have zero csky overrides")

  -- Vanilla 3,3
  do
    local h = make_env()
    h.load_mod("sim_squad_scripted.script")
    local cls = assert(h.env.sim_squad_scripted)
    local added = {}
    local self_sq = setmetatable({
      _sec = "csky_sim_squad_advanced",
      _fac = "csky",
      position = vec(1, 2, 3),
      m_level_vertex_id = 10,
      m_game_vertex_id = 1,
      section_name = function(s) return s._sec end,
      get_squad_community = function(s) return s._fac end,
      npc_count = function() return #added end,
      add_squad_member = function(_, sec) added[#added + 1] = sec; return #added end,
      set_squad_relation = function() end,
      refresh = function() end,
    }, { __index = cls })
    assert(self_sq:full_size() == 3, "vanilla csky full_size must be 3, got " .. tostring(self_sq:full_size()))
    self_sq:create_npc(nil, vec(1, 2, 3), 10, 1)
    assert(#added == 3, "vanilla csky create_npc must spawn 3 members, got " .. tostring(#added))
  end

  -- Custom override misc\squad_descr\custom\csky.ltx -> 5,5
  do
    local h = make_env({
      custom_configs = {
        ["misc\\squad_descr\\custom\\csky.ltx"] = {
          csky_sim_squad_advanced = { npc_in_squad = "5, 5" },
        },
      },
    })
    h.load_mod("sim_squad_scripted.script")
    local cls = assert(h.env.sim_squad_scripted)
    local added = {}
    local self_sq = setmetatable({
      _sec = "csky_sim_squad_advanced",
      _fac = "csky",
      position = vec(1, 2, 3),
      m_level_vertex_id = 10,
      m_game_vertex_id = 1,
      section_name = function(s) return s._sec end,
      get_squad_community = function(s) return s._fac end,
      npc_count = function() return #added end,
      add_squad_member = function(_, sec) added[#added + 1] = sec; return #added end,
      set_squad_relation = function() end,
      refresh = function() end,
    }, { __index = cls })
    assert(self_sq:full_size() == 5, "custom csky full_size must be 5, got " .. tostring(self_sq:full_size()))
    self_sq:create_npc(nil, vec(1, 2, 3), 10, 1)
    assert(#added == 5, "custom csky create_npc must spawn 5 members, got " .. tostring(#added))
  end
end)

test("2. sim_offline_control.estimate_npc_count respects vanilla 3,3, custom override, and load_state cache reset", function()
  local custom_tbl = {}
  local h = make_env({ custom_configs = custom_tbl })
  local _, ocs = load_core_stack(h)
  assert(ocs.estimate_npc_count("csky_sim_squad_advanced") == 3, "vanilla csky estimate_npc_count must be 3")
  assert(ocs.estimate_npc_count("csky_sim_squad_advanced", "csky") == 3)

  -- Add custom override and simulate save load resetting cache
  custom_tbl["misc\\squad_descr\\custom\\csky.ltx"] = {
    csky_sim_squad_advanced = { npc_in_squad = "5, 5" },
  }
  h.emit("load_state", {})
  assert(ocs.estimate_npc_count("csky_sim_squad_advanced") == 5, "custom csky override must yield 5 after load_state")

  -- estimate_squad_power smoothly scales with npc_count_override
  local p1 = ocs.estimate_squad_power("csky_sim_squad_advanced", "csky", 1)
  local p2 = ocs.estimate_squad_power("csky_sim_squad_advanced", "csky", 2)
  local p3 = ocs.estimate_squad_power("csky_sim_squad_advanced", "csky", 3)
  assert(p1 < p2 and p2 < p3, string.format("power must scale smoothly: p1=%s p2=%s p3=%s", p1, p2, p3))
end)

-- ============================================================================
-- 2. meta_combat_tick garrison destroyed, service purge, leader protection, Luabind safety
-- ============================================================================

test("3. meta_combat_tick final-roll wipe immediately purges hostile non-leader service meta, resets owner to none, logs garrison destroyed, and transit squad does not capture", function()
  local h = make_env({
    actor_level = 1,
    random_fn = function(a, b)
      if a == 30 and b == 70 then return 70 end -- attacker always wins roll
      return a or 0.9 -- suppress random news
    end,
  })
  local pack, ocs = load_core_stack(h)
  local smart = h.make_smart({ id = 100, name = "gar_bandit_base", owner = "bandit", level_id = 2, position = vec(0, 0, 0) })
  local other_smart = h.make_smart({ id = 101, name = "gar_north", owner = "csky", level_id = 2, position = vec(500, 0, 0) })

  assert(pack.insert_meta_entry(smart, { section = "bandit_sim_squad_novice", faction = "bandit", power = 17, npc_count = 1 }))
  assert(pack.insert_meta_entry(smart, { section = "bandit_sim_squad_trader", faction = "bandit", power = 17, npc_count = 1 }))
  assert(pack.insert_meta_entry(smart, { section = "bandit_sim_squad_mechanic", faction = "bandit", power = 17, npc_count = 1 }))
  assert(pack.insert_meta_entry(smart, { section = "bandit_sim_squad_explorer", faction = "bandit", power = 17, npc_count = 1 }))

  -- Transit attacker passing near smart on its way to other_smart
  local attacker = h.make_squad({
    id = 500,
    section = "csky_sim_squad_veteran",
    faction = "csky",
    npc_count = 3,
    level_id = 2,
    current_action = 0,
    smart_id = other_smart.id,
    assigned_target_id = other_smart.id,
    current_target_id = other_smart.id,
    on_board = false,
    in_level_index = true,
    position = vec(10, 0, 0),
  })

  ocs.squad_on_update(attacker)

  assert(#pack.get_meta_entries(smart.id) == 0, "all hostile non-leader service meta must be purged immediately")
  assert(smart.owning_faction == "none", "ghost base owner must reset to none immediately, got " .. tostring(smart.owning_faction))
  assert(attacker.meta_combat_smart_id == nil, "attacker must disengage immediately")
  assert(#h.created_objects == 0, "transit wipe must create 0 free capture spawns")

  local saw_destroyed, saw_out_of_range = false, false
  for _, line in ipairs(h.logs) do
    if line:find("over (garrison destroyed)", 1, true) then saw_destroyed = true end
    if line:find("over (out of range)", 1, true) then saw_out_of_range = true end
  end
  assert(saw_destroyed, "must log over (garrison destroyed)")
  assert(not saw_out_of_range, "must NOT log over (out of range)")
end)

test("4. meta_combat_tick final-roll wipe with ZERO service entries still calls check_owner and resets owner to none", function()
  local h = make_env({
    actor_level = 1,
    random_fn = function(a, b) return (a == 30 and b == 70) and 70 or (a or 0.9) end,
  })
  local pack, ocs = load_core_stack(h)
  local smart = h.make_smart({ id = 110, name = "esc_outpost", owner = "bandit", level_id = 2, position = vec(0, 0, 0) })
  local dest = h.make_smart({ id = 111, name = "esc_far", owner = "csky", level_id = 2, position = vec(600, 0, 0) })
  assert(pack.insert_meta_entry(smart, { section = "bandit_sim_squad_novice", faction = "bandit", power = 17, npc_count = 1 }))

  local attacker = h.make_squad({
    id = 510,
    section = "csky_sim_squad_veteran",
    faction = "csky",
    npc_count = 3,
    level_id = 2,
    current_action = 0,
    smart_id = dest.id,
    assigned_target_id = dest.id,
    current_target_id = dest.id,
    on_board = false,
    in_level_index = true,
    position = vec(5, 0, 0),
  })

  ocs.squad_on_update(attacker)
  assert(smart.owning_faction == "none", "owner must reset to none even when no service meta existed")
  assert(attacker.meta_combat_smart_id == nil)
end)

test("5. purge_hostile_nonleader_service_meta never deletes faction leader and preserves leader ownership", function()
  local h = make_env({
    actor_level = 1,
    random_fn = function(a, b) return (a == 30 and b == 70) and 70 or (a or 0.9) end,
  })
  local pack, ocs = load_core_stack(h)
  local smart = h.make_smart({ id = 120, name = "bandit_hq", owner = "bandit", level_id = 2, position = vec(0, 0, 0) })
  local dest = h.make_smart({ id = 121, name = "far_smart", owner = "csky", level_id = 2, position = vec(600, 0, 0) })
  assert(pack.insert_meta_entry(smart, { section = "bandit_sim_squad_novice", faction = "bandit", power = 17, npc_count = 1 }))
  assert(pack.insert_meta_entry(smart, { section = "bandit_sim_squad_trader", faction = "bandit", power = 17, npc_count = 1 }))
  assert(pack.insert_meta_entry(smart, { section = "bandit_sim_squad_leader", faction = "bandit", power = 35, npc_count = 1 }))

  local attacker = h.make_squad({
    id = 520,
    section = "csky_sim_squad_veteran",
    faction = "csky",
    npc_count = 3,
    level_id = 2,
    current_action = 0,
    smart_id = dest.id,
    assigned_target_id = dest.id,
    current_target_id = dest.id,
    on_board = false,
    in_level_index = true,
    position = vec(5, 0, 0),
  })

  ocs.squad_on_update(attacker)
  local meta = pack.get_meta_entries(smart.id)
  assert(#meta == 1 and meta[1].section == "bandit_sim_squad_leader", "leader must NEVER be purged; trader must be purged")
  assert(smart.owning_faction == "bandit", "surviving leader keeps base ownership")
end)

test("6. packed named 1-man officer continues defending in meta_combat_tick before trader is purged", function()
  local h = make_env({
    actor_level = 1,
    random_fn = function(a, b) return (a == 30 and b == 70) and 70 or (a or 0.9) end,
  })
  local pack, ocs = load_core_stack(h)
  local smart = h.make_smart({ id = 130, name = "jup_factory", owner = "alfa", level_id = 2, position = vec(0, 0, 0) })
  local dest = h.make_smart({ id = 131, name = "jup_far", owner = "csky", level_id = 2, position = vec(600, 0, 0) })
  assert(pack.insert_meta_entry(smart, { section = "alfa_sim_squad_advanced", faction = "alfa", power = 17, npc_count = 1 }))
  assert(pack.insert_meta_entry(smart, { section = "alfa_sim_squad_major_anvil", faction = "alfa", power = 17, npc_count = 1 }))
  assert(pack.insert_meta_entry(smart, { section = "alfa_sim_squad_trader", faction = "alfa", power = 17, npc_count = 1 }))

  local attacker = h.make_squad({
    id = 530,
    section = "csky_sim_squad_master",
    faction = "csky",
    npc_count = 3,
    level_id = 2,
    current_action = 0,
    smart_id = dest.id,
    assigned_target_id = dest.id,
    current_target_id = dest.id,
    on_board = false,
    in_level_index = true,
    position = vec(5, 0, 0),
  })

  -- Opening roll wipes regular squad only; major_anvil still defends
  h.set_time(10000)
  ocs.squad_on_update(attacker)
  local meta = pack.get_meta_entries(smart.id)
  assert(#meta == 2, "major_anvil and trader must remain while officer defends, got " .. #meta)
  assert(meta[1].section == "alfa_sim_squad_major_anvil")
  assert(attacker.meta_combat_smart_id == smart.id, "attacker must stay engaged with surviving officer")
  assert(smart.owning_faction == "alfa")

  -- Next roll wipes major_anvil -> trader purged and garrison destroyed
  h.set_time(20000)
  ocs.squad_on_update(attacker)
  assert(#pack.get_meta_entries(smart.id) == 0, "trader must be purged once last armed officer falls")
  assert(smart.owning_faction == "none", "owner must reset to none after officer falls")
  assert(attacker.meta_combat_smart_id == nil)
end)

test("7. meta_combat_tick never touches squad userdata after remove_npc destroys its last member", function()
  local h = make_env({
    actor_level = 1,
    random_fn = function(a, b)
      if a == 30 and b == 70 then return 30 end -- attacker loses roll
      if a ~= nil and b == nil then return 1 end -- math.random(#squad_npcs)
      return 0.9
    end,
  })
  local pack, ocs = load_core_stack(h)
  local smart = h.make_smart({ id = 140, name = "strong_base", owner = "alfa", level_id = 2, position = vec(0, 0, 0) })
  local dest = h.make_smart({ id = 141, name = "far", owner = "csky", level_id = 2, position = vec(600, 0, 0) })
  assert(pack.insert_meta_entry(smart, { section = "alfa_sim_squad_veteran", faction = "alfa", power = 80, npc_count = 3 }))

  local doomed = h.make_squad({
    id = 540,
    section = "csky_sim_squad_novice",
    faction = "csky",
    npc_count = 1,
    level_id = 2,
    current_action = 0,
    smart_id = dest.id,
    assigned_target_id = dest.id,
    current_target_id = dest.id,
    on_board = false,
    in_level_index = true,
    position = vec(5, 0, 0),
    poison_on_release = true,
  })

  -- Must not raise USE-AFTER-RELEASE error
  ocs.squad_on_update(doomed)
  assert(doomed.__gw_released == true, "doomed 1-man attacker must be released")
end)

-- ============================================================================
-- 3. Named 1-man officer classification & PDA fighter counts (squad_people)
-- ============================================================================

test("8. is_named_single_section and is_regular_combat_meta_entry classify officers, standard tiers, services, monsters, zombied, and nil system_ini", function()
  local h = make_env({ no_system_ini = true })
  local pack = load_core_stack(h)

  -- Missing system_ini returns false without permanently caching false
  assert(pack.is_named_single_section("alfa_sim_squad_major_anvil") == false)
  h.set_no_system_ini(false)
  assert(pack.is_named_single_section("alfa_sim_squad_major_anvil") == true, "must recover once system_ini exists")

  -- Named 1-man officers & fixed-npc single
  for _, sec in ipairs({
    "alfa_sim_squad_major_anvil",
    "alfa_sim_squad_major_ram",
    "alfa_sim_squad_general_ironwall",
    "alfa_sim_squad_colonel_breaker",
    "alfa_sim_squad_colonel_bulwark",
    "dead_sim_squad_voice_of_void",
    "dead_sim_squad_ash_of_faith",
    "dead_sim_squad_shadow_of_exodus",
    "fantom_sim_squad_glitch",
    "greh_sim_squad_voron",
    "bandit_sim_squad_kocherga",
  }) do
    assert(pack.is_named_single_section(sec) == true, sec .. " must be named single")
    assert(pack.is_combat_meta_entry({ section = sec }) == true, sec .. " must stay combat meta entry")
    assert(pack.is_regular_combat_meta_entry({ section = sec }) == false, sec .. " must NOT be regular combat meta")
  end

  -- Standard tiers (including hypothetical 1,1 legend), multi-man specials, services, leaders, monsters, zombied
  for _, sec in ipairs({
    "alfa_sim_squad_advanced",
    "csky_sim_squad_novice",
    "csky_sim_squad_legend",
    "bandit_sim_squad_pair",
    "bandit_sim_squad_duo_rng",
    "alfa_sim_squad_leader",
    "alfa_sim_squad_trader",
    "alfa_sim_squad_mechanic",
    "alfa_sim_squad_barmen",
    "alfa_sim_squad_medik",
    "alfa_sim_squad_explorer",
    "alfa_sim_squad_unik",
    "simulation_bloodsucker",
    "monster_sim_squad_boss",
    "monster_predatory_day_sim_squad_alpha",
    "zombied_sim_squad_advanced",
    "zombied_sim_squad_boss",
    "zombied_sim_squd_zombied_zver",
    "",
  }) do
    assert(pack.is_named_single_section(sec) == false, sec .. " must NOT be named single")
  end

  assert(pack.is_regular_combat_meta_entry({ section = "alfa_sim_squad_advanced" }) == true)
  assert(pack.is_regular_combat_meta_entry({ section = "alfa_sim_squad_trader" }) == false)
  assert(pack.is_regular_combat_meta_entry({ section = "alfa_sim_squad_leader" }) == false)
end)

test("9. get_combat_meta_npc_count and sim_smart.squad_people exclude packed service NPCs and match live fighter counts", function()
  local h = make_env({ actor_level = 1 })
  local pack, _, smart_mod = load_core_stack(h)
  local packed_smart = h.make_smart({ id = 200, name = "jup_factory_packed", owner = "alfa", level_id = 2 })
  local live_smart = h.make_smart({ id = 201, name = "jup_factory_live", owner = "alfa", level_id = 1 })

  -- Packed: 1 regular (3) + 2 named officers (2) + 1 leader (1) + 5 services (5) = 11 total, 5 fighters
  pack.insert_meta_entry(packed_smart, { section = "alfa_sim_squad_advanced", faction = "alfa", power = 40, npc_count = 3 })
  pack.insert_meta_entry(packed_smart, { section = "alfa_sim_squad_major_anvil", faction = "alfa", power = 25, npc_count = 1 })
  pack.insert_meta_entry(packed_smart, { section = "alfa_sim_squad_major_ram", faction = "alfa", power = 25, npc_count = 1 })
  pack.insert_meta_entry(packed_smart, { section = "alfa_sim_squad_leader", faction = "alfa", power = 35, npc_count = 1 })
  for _, svc in ipairs({ "trader", "mechanic", "barmen", "medik", "explorer" }) do
    pack.insert_meta_entry(packed_smart, { section = "alfa_sim_squad_" .. svc, faction = "alfa", power = 17, npc_count = 1 })
  end

  -- Same exact composition live
  h.make_squad({ id = 601, section = "alfa_sim_squad_advanced", faction = "alfa", npc_count = 3, level_id = 1, smart_id = live_smart.id })
  h.make_squad({ id = 602, section = "alfa_sim_squad_major_anvil", faction = "alfa", npc_count = 1, level_id = 1, smart_id = live_smart.id })
  h.make_squad({ id = 603, section = "alfa_sim_squad_major_ram", faction = "alfa", npc_count = 1, level_id = 1, smart_id = live_smart.id })
  h.make_squad({ id = 604, section = "alfa_sim_squad_leader", faction = "alfa", npc_count = 1, level_id = 1, smart_id = live_smart.id })
  local sid = 605
  for _, svc in ipairs({ "trader", "mechanic", "barmen", "medik", "explorer" }) do
    h.make_squad({ id = sid, section = "alfa_sim_squad_" .. svc, faction = "alfa", npc_count = 1, level_id = 1, smart_id = live_smart.id })
    sid = sid + 1
  end

  assert(pack.get_meta_npc_count(packed_smart.id, "alfa") == 11, "get_meta_npc_count counts all packed NPCs")
  assert(pack.get_combat_meta_npc_count(packed_smart.id, "alfa") == 5, "get_combat_meta_npc_count must exclude services/leader")

  local here_packed, way_packed = smart_mod.squad_people(packed_smart, "alfa")
  local here_live, way_live = smart_mod.squad_people(live_smart, "alfa")
  assert(here_packed == 5 and way_packed == 0, "packed squad_people must be 5, got " .. tostring(here_packed))
  assert(here_live == 5 and way_live == 0, "live squad_people must be 5, got " .. tostring(here_live))

  -- Also verify fallback path in sim_smart.squad_people if get_combat_meta_npc_count is nil
  local saved_fn = pack.get_combat_meta_npc_count
  pack.get_combat_meta_npc_count = nil
  local here_fallback = smart_mod.squad_people(packed_smart, "alfa")
  pack.get_combat_meta_npc_count = saved_fn
  assert(here_fallback == 5, "fallback squad_people must also exclude packed services")
end)

-- ============================================================================
-- 4. jup_factory & jup_south_bunker slot math + gw_garrison_balance + check_owner
-- ============================================================================

test("10. jup_factory capacity math (live & packed, max_pop 15 & 12) and jup_south_bunker never starve regular 5/5 slots", function()
  local h = make_env({ actor_level = 1 })
  local pack, _, smart_mod = load_core_stack(h)

  local officers = {
    "alfa_sim_squad_major_anvil",
    "alfa_sim_squad_major_ram",
    "alfa_sim_squad_general_ironwall",
    "alfa_sim_squad_colonel_breaker",
    "alfa_sim_squad_colonel_bulwark",
  }
  local services = { "trader", "mechanic", "barmen", "medik", "explorer" }

  -- Live jup_factory (max_population = 15): 5 officers + 1 leader + 5 services + 1 regular (3)
  local jf = h.make_smart({ id = 300, name = "jup_factory", owner = "alfa", level_id = 1, max_population = 15 })
  local id = 700
  for _, sec in ipairs(officers) do
    h.make_squad({ id = id, section = sec, faction = "alfa", npc_count = 1, level_id = 1, smart_id = jf.id }); id = id + 1
  end
  h.make_squad({ id = id, section = "alfa_sim_squad_leader", faction = "alfa", npc_count = 1, level_id = 1, smart_id = jf.id }); id = id + 1
  for _, svc in ipairs(services) do
    h.make_squad({ id = id, section = "alfa_sim_squad_" .. svc, faction = "alfa", npc_count = 1, level_id = 1, smart_id = jf.id }); id = id + 1
  end
  h.make_squad({ id = id, section = "alfa_sim_squad_advanced", faction = "alfa", npc_count = 3, level_id = 1, smart_id = jf.id }); id = id + 1

  -- Incoming named officer must NOT count in squads_on_the_way
  h.make_squad({
    id = id, section = "alfa_sim_squad_major_anvil", faction = "alfa", npc_count = 1, level_id = 1,
    smart_id = jf.id, current_action = 0, assigned_target_id = jf.id, current_target_id = jf.id,
  }); id = id + 1
  assert(smart_mod.squads_on_the_way(jf, "alfa") == 0, "incoming named officer must not consume on-the-way regular slot")
  -- Remove the extra incoming mock officer before checking exact 5-officer math
  h.env.SIMBOARD.smarts[jf.id].squads[id - 1] = nil
  h.objects[id - 1] = nil

  local free, limit, _, _, occupied, service = smart_mod.map_spawn_capacity(jf, "alfa")
  assert(free == 4 and limit == 5 and occupied == 1 and service == 11,
    string.format("jup_factory (1 reg): expected free=4 limit=5 occ=1 svc=11, got %s %s %s %s", free, limit, occupied, service))
  assert(smart_mod.get_squad_count_without_unique(jf, "alfa") == 1, "jup_factory regular count must be 1")
  assert(smart_mod.squad_people(jf, "alfa") == 8, "jup_factory fighters must be 8 (3 reg + 5 officers)")

  -- Base minimum max_population = 12 must STILL allow full 5/5 regular slots (12 - 6 = 6 >= 5)
  jf.max_population = 12
  local free12 = smart_mod.map_spawn_capacity(jf, "alfa")
  assert(free12 == 4, "jup_factory at max_population=12 must still have 4 free slots, got " .. tostring(free12))
  jf.max_population = 15

  -- Fill to 5 regular squads (16 total squads on smart!)
  for _ = 1, 4 do
    h.make_squad({ id = id, section = "alfa_sim_squad_veteran", faction = "alfa", npc_count = 3, level_id = 1, smart_id = jf.id }); id = id + 1
  end
  local free5, limit5, _, _, occ5, svc5 = smart_mod.map_spawn_capacity(jf, "alfa")
  assert(free5 == 0 and limit5 == 5 and occ5 == 5 and svc5 == 11,
    string.format("jup_factory (5 reg): expected 0/5 occ=5 svc=11, got free=%s lim=%s occ=%s svc=%s", free5, limit5, occ5, svc5))
  assert(smart_mod.squad_people(jf, "alfa") == 20, "jup_factory (5 reg) fighters must be 20 (15 reg + 5 officers)")

  -- Packed jup_factory: identical math
  local jfp = h.make_smart({ id = 301, name = "jup_factory_packed", owner = "alfa", level_id = 2, max_population = 15 })
  for _, sec in ipairs(officers) do
    pack.insert_meta_entry(jfp, { section = sec, faction = "alfa", power = 25, npc_count = 1 })
  end
  pack.insert_meta_entry(jfp, { section = "alfa_sim_squad_leader", faction = "alfa", power = 35, npc_count = 1 })
  for _, svc in ipairs(services) do
    pack.insert_meta_entry(jfp, { section = "alfa_sim_squad_" .. svc, faction = "alfa", power = 17, npc_count = 1 })
  end
  pack.insert_meta_entry(jfp, { section = "alfa_sim_squad_advanced", faction = "alfa", power = 40, npc_count = 3 })
  local pfree, plim, _, _, pocc, psvc = smart_mod.map_spawn_capacity(jfp, "alfa")
  assert(pfree == 4 and plim == 5 and pocc == 1 and psvc == 11,
    string.format("packed jup_factory: expected 4/5 occ=1 svc=11, got %s %s %s %s", pfree, plim, pocc, psvc))
  assert(smart_mod.get_squad_count_without_unique(jfp, "alfa") == 1)
  assert(smart_mod.squad_people(jfp, "alfa") == 8)

  -- jup_south_bunker (dead): 3 named officers + 1 leader + 5 services + 1 regular
  local jsb = h.make_smart({ id = 302, name = "jup_south_bunker", owner = "dead", level_id = 2, max_population = 15 })
  for _, sec in ipairs({ "dead_sim_squad_voice_of_void", "dead_sim_squad_ash_of_faith", "dead_sim_squad_shadow_of_exodus" }) do
    pack.insert_meta_entry(jsb, { section = sec, faction = "dead", power = 25, npc_count = 1 })
  end
  pack.insert_meta_entry(jsb, { section = "dead_sim_squad_leader", faction = "dead", power = 35, npc_count = 1 })
  for _, svc in ipairs(services) do
    pack.insert_meta_entry(jsb, { section = "dead_sim_squad_" .. svc, faction = "dead", power = 17, npc_count = 1 })
  end
  pack.insert_meta_entry(jsb, { section = "dead_sim_squad_advanced", faction = "dead", power = 40, npc_count = 3 })
  local bfree, blim, _, _, bocc, bsvc = smart_mod.map_spawn_capacity(jsb, "dead")
  assert(bfree == 4 and blim == 5 and bocc == 1 and bsvc == 9,
    string.format("jup_south_bunker: expected 4/5 occ=1 svc=9, got %s %s %s %s", bfree, blim, bocc, bsvc))
  assert(smart_mod.squad_people(jsb, "dead") == 6, "jup_south_bunker fighters must be 6 (3 reg + 3 officers)")
end)

test("11. gw_garrison_balance never counts, moves, or dismisses named officers, leaders, or services (live & packed)", function()
  local h = make_env({ actor_level = 1 })
  local pack, _, _, bal = load_core_stack(h)
  local jf = h.make_smart({ id = 310, name = "jup_factory", owner = "alfa", level_id = 2, max_population = 15 })

  local officers = {
    "alfa_sim_squad_major_anvil",
    "alfa_sim_squad_major_ram",
    "alfa_sim_squad_general_ironwall",
    "alfa_sim_squad_colonel_breaker",
    "alfa_sim_squad_colonel_bulwark",
  }
  local id = 800
  for _, sec in ipairs(officers) do
    h.make_squad({ id = id, section = sec, faction = "alfa", npc_count = 1, level_id = 2, smart_id = jf.id }); id = id + 1
  end
  h.make_squad({ id = id, section = "alfa_sim_squad_leader", faction = "alfa", npc_count = 1, level_id = 2, smart_id = jf.id }); id = id + 1
  h.make_squad({ id = id, section = "alfa_sim_squad_trader", faction = "alfa", npc_count = 1, level_id = 2, smart_id = jf.id }); id = id + 1
  for _ = 1, 5 do
    h.make_squad({ id = id, section = "alfa_sim_squad_advanced", faction = "alfa", npc_count = 3, level_id = 2, smart_id = jf.id }); id = id + 1
  end

  -- Exactly 5 regular + 5 officers + 1 leader + 1 trader -> 0 moved, 0 dismissed
  local moved0, dropped0 = bal.level_left(2)
  assert(moved0 == 0 and dropped0 == 0, "5 regular + 5 officers must not trigger surplus")

  -- Add 1 surplus live regular squad (6th regular) -> dismisses ONLY the regular squad
  h.make_squad({ id = id, section = "alfa_sim_squad_veteran", faction = "alfa", npc_count = 2, level_id = 2, smart_id = jf.id }); id = id + 1
  local moved1, dropped1 = bal.level_left(2)
  assert(moved1 == 0 and dropped1 == 1, "expected exactly 1 surplus regular dismissed, got " .. tostring(dropped1))
  assert(#h.removed_squads == 1 and h.removed_squads[1].section == "alfa_sim_squad_veteran",
    "only regular surplus may be dismissed, got " .. tostring(h.removed_squads[1] and h.removed_squads[1].section))

  -- Now test packed meta: 5 packed officers + 1 packed trader + 6 packed regulars -> dismisses ONLY 1 packed regular
  local jfp = h.make_smart({ id = 311, name = "jup_factory_packed", owner = "alfa", level_id = 3, max_population = 15 })
  for _, sec in ipairs(officers) do
    pack.insert_meta_entry(jfp, { section = sec, faction = "alfa", power = 25, npc_count = 1 })
  end
  pack.insert_meta_entry(jfp, { section = "alfa_sim_squad_trader", faction = "alfa", power = 17, npc_count = 1 })
  for _ = 1, 6 do
    pack.insert_meta_entry(jfp, { section = "alfa_sim_squad_advanced", faction = "alfa", power = 40, npc_count = 3 })
  end
  local pmoved, pdropped = bal.level_left(3)
  assert(pmoved == 0 and pdropped == 1, "packed surplus must drop exactly 1 regular entry")
  local remaining = pack.get_meta_entries(jfp.id)
  assert(#remaining == 11, "5 officers + 1 trader + 5 regulars must remain, got " .. #remaining)
  local kept_officers = 0
  for _, e in ipairs(remaining) do
    if pack.is_named_single_section(e.section) then kept_officers = kept_officers + 1 end
  end
  assert(kept_officers == 5, "all 5 packed named officers must remain intact")
end)

test("12. sim_smart.check_owner protects named officers/leaders from emergency surplus trim AND counts named officers as valid base owners", function()
  local h = make_env({ actor_level = 1, balance_enabled = false })
  local pack, _, smart_mod = load_core_stack(h)
  local jf = h.make_smart({ id = 320, name = "jup_factory", owner = "alfa", level_id = 2, max_population = 15 })

  -- 5 live officers + 1 live leader + 6 live regulars (surplus=1 with balance disabled)
  local id = 900
  for _, sec in ipairs({
    "alfa_sim_squad_major_anvil",
    "alfa_sim_squad_major_ram",
    "alfa_sim_squad_general_ironwall",
    "alfa_sim_squad_colonel_breaker",
    "alfa_sim_squad_colonel_bulwark",
  }) do
    h.make_squad({ id = id, section = sec, faction = "alfa", npc_count = 1, level_id = 2, smart_id = jf.id }); id = id + 1
  end
  h.make_squad({ id = id, section = "alfa_sim_squad_leader", faction = "alfa", npc_count = 1, level_id = 2, smart_id = jf.id }); id = id + 1
  for _ = 1, 6 do
    h.make_squad({ id = id, section = "alfa_sim_squad_advanced", faction = "alfa", npc_count = 3, level_id = 2, smart_id = jf.id }); id = id + 1
  end

  smart_mod.check_owner(jf)
  assert(#h.removed_squads == 1 and h.removed_squads[1].section == "alfa_sim_squad_advanced",
    "check_owner surplus trim must only remove regular squad")
  assert(jf.owning_faction == "alfa")

  -- Smart holding ONLY named officers (live or packed, 0 regulars, 0 leader) keeps ownership
  local off_only = h.make_smart({ id = 321, name = "jup_officer_post", owner = "alfa", level_id = 2 })
  pack.insert_meta_entry(off_only, { section = "alfa_sim_squad_major_anvil", faction = "alfa", power = 25, npc_count = 1 })
  smart_mod.check_owner(off_only)
  assert(off_only.owning_faction == "alfa", "named officer alone must hold smart ownership")
end)

-- ============================================================================
-- 5. Calm offline replenishment (refill_packed_smart) & smart_terrain_on_update hook
-- ============================================================================

test("13. refill_packed_smart replenishes damaged regular packed entries +1/60s, scales power smoothly, updates counters, never touches officers/services, and creates 0 objects", function()
  local h = make_env({ actor_level = 1, now = 10000 })
  local pack, ocs = load_core_stack(h)
  local smart = h.make_smart({ id = 400, name = "mar_csky_outpost", owner = "csky", level_id = 2 })

  pack.insert_meta_entry(smart, { section = "csky_sim_squad_advanced", faction = "csky", power = 20, npc_count = 1 })
  pack.insert_meta_entry(smart, { section = "csky_sim_squad_veteran", faction = "csky", power = 40, npc_count = 2 })
  pack.insert_meta_entry(smart, { section = "alfa_sim_squad_major_anvil", faction = "csky", power = 25, npc_count = 1 })
  pack.insert_meta_entry(smart, { section = "bandit_sim_squad_trader", faction = "csky", power = 17, npc_count = 1 })
  local meta = pack.get_meta_entries(smart.id)
  local start_npc_counter = ocs.packed_npc_on_level[2].csky

  -- First call after load_state / first seen (next_tg == nil): initializes 60s calm grace, returns 0
  assert(pack.refill_packed_smart(smart) == 0, "first call after load must wait full 60s calm grace")
  assert(meta[1].npc_count == 1 and meta[2].npc_count == 2, "no instant heal on load")
  h.set_time(40000)
  assert(pack.refill_packed_smart(smart) == 0, "must stay throttled before 70000")

  -- First calm tick at 70000: +1 to each damaged regular (1->2, 2->3)
  h.set_time(70000)
  local added1 = pack.refill_packed_smart(smart)
  assert(added1 == 2, "expected 2 fighters added on first calm refill, got " .. tostring(added1))
  assert(meta[1].npc_count == 2, "1->2")
  assert(meta[2].npc_count == 3, "2->3")
  assert(meta[3].npc_count == 1, "named officer untouched")
  assert(meta[4].npc_count == 1, "service untouched")
  local p2_expected = ocs.estimate_squad_power("csky_sim_squad_advanced", "csky", 2)
  local p3_expected = ocs.estimate_squad_power("csky_sim_squad_advanced", "csky", 3)
  assert(meta[1].power == p2_expected and p2_expected < p3_expected,
    string.format("partially damaged refill power must be 2-man (%s < %s), got %s", p2_expected, p3_expected, meta[1].power))
  assert(ocs.packed_npc_on_level[2].csky == start_npc_counter + 2, "packed NPC counter must increment by +2")
  assert(#h.created_objects == 0, "offline refill must create ZERO server objects")

  -- Throttled before 60s
  h.set_time(100000)
  assert(pack.refill_packed_smart(smart) == 0, "must throttle within 60s")

  -- Next calm tick at 130000: remaining damaged entry 2->3
  h.set_time(130000)
  local added2 = pack.refill_packed_smart(smart)
  assert(added2 == 1, "expected 1 fighter added on second calm refill, got " .. tostring(added2))
  assert(meta[1].npc_count == 3 and meta[1].power == p3_expected, "must reach full 3-man count & power")
  assert(ocs.packed_npc_on_level[2].csky == start_npc_counter + 3)

  -- Already full at 190000: 0 added (no overfill)
  h.set_time(190000)
  assert(pack.refill_packed_smart(smart) == 0, "must not overfill full squads")
  assert(meta[1].npc_count == 3 and meta[2].npc_count == 3)
end)

test("14. refill_packed_smart blocks actor level, monster/zombied/none, capture, hostiles, active meta_combat, recycled non-squad IDs, and resets timer on damage/load_state", function()
  local h = make_env({ actor_level = 1, now = 10000 })
  local pack, ocs = load_core_stack(h)

  -- 1. Actor level blocked
  local on_actor_lvl = h.make_smart({ id = 410, name = "actor_smart", owner = "csky", level_id = 1 })
  pack.insert_meta_entry(on_actor_lvl, { section = "csky_sim_squad_advanced", faction = "csky", power = 20, npc_count = 1 })
  assert(pack.refill_packed_smart(on_actor_lvl) == 0, "must not refill on actor level")

  -- 2. none, monster, zombied, is_squad_monster blocked
  for idx, fac in ipairs({ "none", "monster", "zombied", "monster_predatory_day" }) do
    local s = h.make_smart({ id = 410 + idx, name = "skip_" .. fac, owner = fac, level_id = 2 })
    pack.insert_meta_entry(s, { section = "zombied_sim_squad_advanced", faction = fac, power = 20, npc_count = 1 })
    assert(pack.refill_packed_smart(s) == 0, "must never refill faction " .. fac)
  end

  -- 3. Calm blockers + recycled C++ userdata safety in squads_by_level
  local s = h.make_smart({ id = 420, name = "contested_smart", owner = "csky", level_id = 2, position = vec(0, 0, 0) })
  pack.insert_meta_entry(s, { section = "csky_sim_squad_advanced", faction = "csky", power = 20, npc_count = 1 })

  -- manual_capture blocks & pushes timer 60s
  s.manual_capture = 1
  assert(pack.refill_packed_smart(s) == 0, "manual_capture must block refill")
  s.manual_capture = nil
  h.set_time(20000)
  assert(pack.refill_packed_smart(s) == 0, "must still wait full 60s after calm check abort")

  -- time_to_capture blocks
  h.set_time(70000)
  s.time_to_capture = 5
  assert(pack.refill_packed_smart(s) == 0, "time_to_capture must block refill")
  s.time_to_capture = nil

  -- hostile squad near point blocks
  h.set_time(130000)
  local enemy = h.make_squad({
    id = 950, section = "bandit_sim_squad_novice", faction = "bandit", npc_count = 3,
    level_id = 2, on_board = false, in_level_index = true, position = vec(20, 0, 0),
  })
  assert(pack.refill_packed_smart(s) == 0, "hostile squad within 150m must block refill")

  -- Move enemy far away (>150m), but keep meta_combat_smart_id == s.id -> still blocked
  enemy.position = vec(500, 0, 0)
  enemy.meta_combat_smart_id = s.id
  h.set_time(190000)
  assert(pack.refill_packed_smart(s) == 0, "active meta_combat_smart_id must block refill")
  enemy.meta_combat_smart_id = nil

  -- Inject a recycled pure-C++ non-squad object into squads_by_level[2]: must NOT error on Luabind fields!
  local recycled_id = 951
  h.objects[recycled_id] = setmetatable({ _is_squad = false }, {
    __index = function(_, k)
      if k == "_is_squad" then return false end
      error("LUABIND ERROR: indexed non-squad field " .. tostring(k))
    end,
  })
  ocs.squads_by_level[2][recycled_id] = true

  -- damage_meta_entry pushes timer forward by 60s
  pack.insert_meta_entry(s, { section = "csky_sim_squad_veteran", faction = "csky", power = 40, npc_count = 3 })
  h.set_time(250000)
  pack.damage_meta_entry(s, 2) -- pushes next_packed_refill_tg[420] to 310000
  h.set_time(280000)
  assert(pack.refill_packed_smart(s) == 0, "damage_meta_entry must delay refill by full 60s")

  -- At 310000, calm + recycled non-squad ID safely skipped -> refills both damaged squads!
  h.set_time(310000)
  assert(pack.refill_packed_smart(s) == 2, "calm refill must succeed after 60s and ignore recycled non-squad ID")

  -- Save/load reset (load_state) and backwards time_global() jump must never stall refill
  -- Note: entry 1 is now 2/3, entry 2 is already 3/3 -> backwards jump refills only entry 1 (2->3)
  h.set_time(315000)
  assert(pack.refill_packed_smart(s) == 0, "throttled before 370000")
  h.set_time(5000) -- backwards jump without load_state (next_tg - tg = 365000 > 60000)
  assert(pack.refill_packed_smart(s) == 1, "backwards time_global jump must not lock out refill")
  assert(pack.get_meta_entries(s.id)[1].npc_count == 3 and pack.get_meta_entries(s.id)[2].npc_count == 3)

  -- Reset via load_state with preserved meta: first call after load waits 60s calm grace (returns 0), then refills +1
  local saved = {}
  h.emit("save_state", saved)
  h.set_time(900000)
  pack.damage_meta_entry(s, 1) -- drops 3->2 and sets next_tg = 960000
  h.emit("load_state", { packed_garrisons = { [420] = { { section = "csky_sim_squad_advanced", faction = "csky", power = 25, npc_count = 2 } } } })
  h.set_time(1000)
  assert(pack.refill_packed_smart(s) == 0, "load_state must clear stale timers and start a fresh 60s calm grace (no instant heal on load)")
  assert(pack.get_meta_entries(s.id)[1].npc_count == 2, "must not heal instantly after load")
  h.set_time(60999)
  assert(pack.refill_packed_smart(s) == 0, "must still wait before 61000")
  h.set_time(61000)
  assert(pack.refill_packed_smart(s) == 1, "must refill +1 once fresh 60s calm grace after load elapses")
end)

test("15. sim_smart.smart_terrain_on_update calls refill_packed_smart after gw_garrison_balance.update", function()
  local h = make_env({ actor_level = 1, now = 10000 })
  local pack, _, smart_mod, bal = load_core_stack(h)
  local smart = h.make_smart({ id = 450, name = "jup_outpost", owner = "csky", level_id = 2, props = { point = 1 } })
  pack.insert_meta_entry(smart, { section = "csky_sim_squad_advanced", faction = "csky", power = 20, npc_count = 1 })

  local order = {}
  local orig_bal = bal.update
  local orig_refill = pack.refill_packed_smart
  bal.update = function(s)
    order[#order + 1] = "balance"
    return orig_bal(s)
  end
  pack.refill_packed_smart = function(s)
    order[#order + 1] = "refill"
    return orig_refill(s)
  end

  -- First update starts 60s calm grace (0 healed), second update at +60s heals +1
  smart_mod.smart_terrain_on_update(smart)

  assert(#order == 2 and order[1] == "balance" and order[2] == "refill",
    "smart_terrain_on_update must call gw_garrison_balance.update then sim_garrison_pack.refill_packed_smart")
  assert(pack.get_meta_entries(smart.id)[1].npc_count == 1, "first update after load must start 60s calm grace")

  h.set_time(70000)
  smart_mod.smart_terrain_on_update(smart)
  assert(#order == 4 and order[3] == "balance" and order[4] == "refill")
  assert(pack.get_meta_entries(smart.id)[1].npc_count == 2, "refill must execute via smart_terrain_on_update after 60s")
end)

-- ============================================================================
-- 6. Campfire chatter & joke frequency moderation (sr_camp.script)
-- ============================================================================

test("16. sr_camp moderates idle/story timing and enforces camp-wide idle chatter cooldown", function()
  local src = read_file(scripts_dir .. "/sr_camp.script")
  assert(src:find("min_time = 25000", 1, true) and src:find("max_time = 40000", 1, true),
    "sr_camp idle state must use 25000..40000 ms")
  assert(src:find('transitions = {"idle", "idle", "harmonica", "guitar"}', 1, true),
    "sr_camp story must not chain story -> story")
  assert(not src:find('if st_name == "story" then', 1, true),
    "sr_camp set_next_state must not double-weight story")
  -- Existing campfire fixes must remain intact
  assert(src:find("sync_nearby_listeners", 1, true), "sync_nearby_listeners must be preserved")
  assert(src:find("get_or_create_smart_camp", 1, true), "get_or_create_smart_camp must be preserved")
  assert(src:find("tick_camp_if_virtual", 1, true), "tick_camp_if_virtual must be preserved")
  assert(src:find("test_story", 1, true), "test_story fallback for non-stalker factions must be preserved")

  local h = make_env({ now = 10000 })
  local plays = 0
  h.env.parse_names = function(s)
    local out = {}
    for tok in tostring(s or ""):gmatch("[^,%s]+") do out[#out + 1] = tok end
    return out
  end
  h.env.sound_manager = {
    get_sound_manager = function()
      return {
        is_finished = function() return true end,
        update = function() end,
        register_npc = function() end,
        unregister_npc = function() end,
        set_storyteller = function() end,
        set_story = function() end,
      }
    end,
  }
  h.env.xr_sound = {
    sound_table = {},
    set_sound_play = function(id, theme)
      if theme == "state" then
        plays = plays + 1
        h.env.xr_sound.sound_table[id] = true
      end
    end,
  }
  h.env.xr_meet = { is_meet = function() return false end }
  h.env.xr_logic = { issue_event = function() end }
  h.env.sound_theme = { theme = {} }
  h.env.db.storage = {}
  local camp_ini_orig = h.env.ini_file
  h.env.ini_file = function(path)
    if path == "scripts\\camp.ltx" then
      return {
        r_string_ex = function(_, _, k)
          if k == "stories" then return "strange_story_1_0" end
          if k == "guitar_themes" then return "test_guitar" end
          if k == "harmonica_themes" then return "test_harmonica" end
          return nil
        end,
      }
    end
    return camp_ini_orig(path)
  end

  h.env.class = function(name)
    local cls = {}
    cls.__index = cls
    h.env[name] = cls
    return function() return cls end
  end
  h.load_mod("sr_camp.script", "sr_camp")
  local fake_obj = { id = function() return 77 end, name = function() return "test_camp" end }
  local camp = h.env.CCampManager
  local inst = setmetatable({}, { __index = camp })
  inst:__init(fake_obj)
  inst.active_state = "idle"
  inst.active_state_time = 999999
  inst.npc = { [10] = { state = "idle" } }
  inst.next_idle_talk_tg = 0

  -- First idle tick at 10000 fires 1 remark
  inst:update()
  assert(plays == 1, "first idle remark should fire, got " .. tostring(plays))

  -- Talker finishes at 11000 -> clears idle_talker and sets camp-wide cooldown (12000..22000 ms)
  h.set_time(11000)
  h.env.xr_sound.sound_table[10] = nil
  inst:update()
  assert(plays == 1, "must NOT immediately fire a second remark after finishing")

  -- Still inside minimum 12000 ms pause (11000 + 11999 = 22999)
  h.set_time(22999)
  inst:update()
  assert(plays == 1, "must stay quiet during camp-wide cooldown")

  -- Past max 22000 ms pause (11000 + 22001 = 33001) -> allowed to speak again
  h.set_time(33001)
  inst:update()
  assert(plays == 2, "must allow idle remark after cooldown elapses, got " .. tostring(plays))

  -- Even if set_sound_play does NOT populate sound_table (per-NPC cooldown reject), camp still waits
  h.env.xr_sound.sound_table[10] = nil
  h.env.xr_sound.set_sound_play = function() plays = plays + 1 end
  h.set_time(33100)
  inst:update() -- clears idle_talker, resets next_idle_talk_tg = 33100 + [12000..22000]
  assert(plays == 2, "no immediate retry after clearing idle_talker")
  h.set_time(55200)
  inst:update() -- fires attempt #3 and sets next_idle_talk_tg = 55200 + [12000..22000]
  assert(plays == 3, "fires attempt #3 after cooldown")
  h.set_time(55300)
  inst:update() -- even without sound_table entry, throttled by next_idle_talk_tg
  assert(plays == 3, "must throttle even when set_sound_play didn't populate sound_table")
end)

print("ALL GW OFFLINE GARRISON TESTS PASSED (" .. passed .. " cases)")

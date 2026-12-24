-- Round 29 regression tests: Offline Pacing, Order Throughput & CNPP Configs
--
-- Cases:
--   1. R29_1_offline_7500ms_roll_backdate_025_and_225_reinforcement_window
--   2. R29_2_set_target_cancel_sector_watch_and_remnants_post_exclusions
--   3. R29_3_tick_active_orders_dirty_priority_budget_6_wake_8_and_non_persistent
--   4. R29_4_cnpp_simulation_objects_props_and_target_maps_invariants
--   5. R29_5_m2_static_invariants_crlf_and_ox2
--
-- Usage:
--   SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/test_r29_orders_offline_and_cnpp.lua < /dev/null

local passed = 0
local function case(name, fn)
  fn()
  passed = passed + 1
  print("PASS " .. name)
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
function Vec:distance_to_sqr(o)
  local dx, dy, dz = self.x - (o.x or 0), self.y - (o.y or 0), self.z - (o.z or 0)
  return dx * dx + dy * dy + dz * dz
end
function Vec:distance_to(o)
  return math.sqrt(self:distance_to_sqr(o))
end

local function make_class_fn()
  return function(cname)
    local cls = {}
    cls.__index = cls
    local mt = {
      __call = function(t, ...)
        local obj = setmetatable({}, t)
        if obj.__init then obj:__init(...) end
        return obj
      end,
    }
    setmetatable(cls, mt)
    getfenv(2)[cname] = cls
    return function(parent)
      if parent then mt.__index = parent end
      return cls
    end
  end
end

local function make_e2e_offline_harness(opts)
  opts = opts or {}
  local now = 50000
  local objects = {}
  local callbacks = {}
  local cpp_updates = {}
  local cancel_watch_calls = {}
  local meta_entries = {}
  local db_storage = {}
  local actor_pos = make_vec(0, 0, 0)
  local actor_lvl = 1
  local next_id = 3000
  local enemies = {}
  local function set_enemies(a, b)
    enemies[a .. ">" .. b] = true
    enemies[b .. ">" .. a] = true
  end
  set_enemies("csky", "bandit")
  set_enemies("csky", "monolith")
  set_enemies("stalker", "bandit")

  local squad_mt = {}
  squad_mt.__index = squad_mt
  function squad_mt:name() return self._name end
  function squad_mt:section_name() return self._section or (self.faction .. "_sim_squad_novice") end
  function squad_mt:get_squad_community() return self.faction end
  function squad_mt:npc_count() return #self.members end
  function squad_mt:squad_members()
    local i = 0
    return function()
      i = i + 1
      local m = self.members[i]
      return m and { id = m, object = objects[m] }
    end
  end
  function squad_mt:remove_npc(id)
    for i, m in ipairs(self.members) do
      if m == id then table.remove(self.members, i); break end
    end
    objects[id] = nil
    if #self.members == 0 then
      self.__gw_released = true
      objects[self.id] = nil
    end
  end
  function squad_mt:remove_squad()
    self.__gw_released = true
    objects[self.id] = nil
  end
  function squad_mt:update()
    self._script_updates = (self._script_updates or 0) + 1
  end

  local env
  local function spawn_mock_squad(section, smart_name, sopts)
    sopts = sopts or {}
    next_id = next_id + 1
    local id = next_id
    local faction = sopts.faction or (section and section:match("^([^_]+)")) or "csky"
    local lvl = sopts.lvl or 1
    local pos = sopts.pos or make_vec(sopts.x or 0, 0, sopts.z or 0)
    local n_men = sopts.n or 3
    local sq = setmetatable({
      id = id, is_squad = true, faction = faction, player_id = faction,
      _name = (section or (faction .. "_sim_squad")) .. "_" .. id,
      _section = section or (faction .. "_sim_squad_novice"),
      position = pos, online = sopts.online == true,
      registered_in_simultaion = true,
      m_game_vertex_id = lvl * 100 + (id % 50),
      current_level_id = sopts.current_level_id,
      current_action = sopts.action ~= nil and sopts.action or 0,
      assigned_target_id = sopts.target, current_target_id = sopts.target,
      smart_id = sopts.smart_id,
      members = {},
    }, squad_mt)
    for _ = 1, n_men do
      next_id = next_id + 1
      sq.members[#sq.members + 1] = next_id
      objects[next_id] = { id = next_id }
    end
    objects[id] = sq
    env.SIMBOARD.squads[id] = sq
    return sq
  end

  local function make_e2e_smart(name, x, z, faction, lvl)
    next_id = next_id + 1
    local id = next_id
    lvl = lvl or 1
    local s = {
      id = id, is_smart = true, _name = name, owning_faction = faction or "none",
      position = make_vec(x or 0, 0, z or 0),
      m_game_vertex_id = lvl * 100 + 1,
      is_on_actor_level = (lvl == actor_lvl),
      arrive_dist = 50, smart_type = "point", props = {}, npc_info = {},
      name = function(self) return self._name end,
      on_reach_target = function(self, sq) sq.smart_id = self.id end,
      am_i_reached = function(self, sq) return sq.position:distance_to_sqr(self.position) <= 50 * 50 end,
      check_owner = function() end,
    }
    objects[id] = s
    env.SIMBOARD.smarts[id] = { smrt = s, squads = {} }
    env.SIMBOARD.smarts_by_names[name] = s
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
    vector = function() return make_vec(0, 0, 0) end,
    IsSquad = function(o) return type(o) == "table" and o.is_squad == true and not o.__gw_released end,
    IsSmart = function(o) return type(o) == "table" and o.is_smart == true end,
    IsLeaderSquad = function() return false end,
    IsUniqSquad = function() return false end,
    alife_object = function(id) return objects[id] end,
    alife = function()
      return {
        level_id = function() return actor_lvl end,
        has_enough_ids = function() return true end,
        actor = function() return { position = actor_pos, m_game_vertex_id = actor_lvl * 100 + 1 } end,
        object = function(_, id) return objects[id] end,
      }
    end,
    game_graph = function()
      return {
        valid_vertex_id = function(_, gv) return type(gv) == "number" and gv >= 100 end,
        vertex = function(_, gv)
          local lv = math.floor(gv / 100)
          return { level_id = function() return lv end }
        end,
      }
    end,
    game_relations = {
      get_factions_community = function(a, b)
        if not a or not b or a == "none" or b == "none" then return nil end
        if a == b then return 1000 end
        return enemies[a .. ">" .. b] and -4000 or 0
      end,
      is_factions_enemies = function(a, b) return enemies[a .. ">" .. b] == true end,
      is_factions_friends = function(a, b) return a == b end,
    },
    game = { get_game_time = function() return {} end },
    db = { storage = db_storage, actor = { position = function() return actor_pos end } },
    SIMBOARD = { smarts = {}, smarts_by_names = {}, squads = {}, setup_squad_and_group = function() end },
    simulation_objects = { get_sim_obj_registry = function() return { objects = objects } end },
    sim_tables = { registered_squads = {}, squads_power_by_rank = {}, factions = {}, ignore = {} },
    sim_brain = { actor_faction = "csky" },
    sim_smart = { already_captured_smarts = {} },
    sim_squad_scripted = { sim_squad_scripted = {} },
    sim_offline_to_online = {
      under_attack_news = function() end,
      under_attack_smart_news = function() end,
      mutant_spawn_news = function() end,
      target_news = function() end,
    },
    sim_garrison_pack = {
      get_meta_smart_ids_on_level = function(lvl)
        local t = {}
        for sid, entries in pairs(meta_entries) do
          local sm = objects[sid]
          if sm and math.floor(sm.m_game_vertex_id / 100) == lvl and #entries > 0 then
            t[sid] = true
          end
        end
        return t
      end,
      get_meta_entries = function(sid) return meta_entries[sid] or {} end,
      damage_meta_entry = function(smart, idx)
        if meta_entries[smart.id] then table.remove(meta_entries[smart.id], idx) end
        return true
      end,
    },
    axr_main = {
      config = { r_value = function(_, _, _, _, def) return def end },
      alife = { r_value = function(_, _, _, _, def) return def end },
    },
    axr_companions = { companion_squads = {} },
    gm_actor_hunter = { isHuntersSquad = function() return false end, hunters_squads = {} },
    gw_squad_combat = {
      cancel_sector_watch = function(sq, from)
        cancel_watch_calls[#cancel_watch_calls + 1] = { id = sq and sq.id, from = from }
      end,
      last_combat_at = function() return 0 end,
    },
    gw_squad_reports = { order = function() end },
    gw_squad_roster = { count = function(s) return #s.members end },
    ui_mm_faction_editor = {
      GetFactionLeaderBoost = function() return 0 end,
      GetFactionBoost = function() return 0 end,
      GetLeaderName = function() return "nobody" end,
    },
    utils = {
      round = function(v) return math.floor(v + 0.5) end,
      debug = function() end,
      get_smart_type_name = function(s) return s.smart_type end,
    },
    system_ini = function() return { section_exist = function() return false end } end,
    ini_file = function() return { r_bool_ex = function(_, _, _, d) return d end, r_float_ex = function() return nil end } end,
    alun_utils = {
      create_squad = function(sec, smart_name)
        local sm = env.SIMBOARD.smarts_by_names[smart_name]
        local lvl = sm and math.floor(sm.m_game_vertex_id / 100) or 1
        local pos = sm and make_vec(sm.position.x, sm.position.y, sm.position.z) or make_vec(0, 0, 0)
        return spawn_mock_squad(sec, smart_name, { lvl = lvl, pos = pos, smart_id = sm and sm.id })
      end,
    },
    cse_alife_online_offline_group = {
      update = function(sq)
        cpp_updates[sq.id] = (cpp_updates[sq.id] or 0) + 1
      end,
    },
    RegisterScriptCallback = function(cb_name, fn)
      callbacks[cb_name] = callbacks[cb_name] or {}
      callbacks[cb_name][#callbacks[cb_name] + 1] = fn
    end,
    SendScriptCallback = function() end,
  }
  env._G = env
  env.class = make_class_fn()

  local function load_mod(mod_name)
    local menv = setmetatable({}, { __index = env })
    local chunk, err = loadfile("gamedata/scripts/" .. mod_name .. ".script")
    assert(chunk, "loadfile failed for " .. mod_name .. ": " .. tostring(err))
    setfenv(chunk, menv)
    chunk()
    env[mod_name] = menv
    return menv
  end

  local sim_offline_control = load_mod("sim_offline_control")
  local sim_combat_manager = load_mod("sim_combat_manager")
  local sim_squad = load_mod("sim_squad")
  sim_offline_control.on_game_start()
  sim_squad.on_game_start()

  return {
    env = env,
    sim_squad = sim_squad,
    sim_offline_control = sim_offline_control,
    sim_combat_manager = sim_combat_manager,
    objects = objects,
    db_storage = db_storage,
    callbacks = callbacks,
    cpp_updates = cpp_updates,
    cancel_watch_calls = cancel_watch_calls,
    meta_entries = meta_entries,
    spawn_mock_squad = spawn_mock_squad,
    make_smart = make_e2e_smart,
    set_time = function(t) now = t end,
    get_time = function() return now end,
    set_actor_pos = function(x, z) actor_pos = make_vec(x, 0, z) end,
    set_actor_lvl = function(lvl) actor_lvl = lvl end,
  }
end

-- ============================================================================
-- 1. Offline 7500ms roll interval, 0.25 initial backdate, META 7500ms,
--    and 2.25-speed reinforcing squad arrival before annihilation
-- ============================================================================
case("R29_1_offline_7500ms_roll_backdate_025_and_225_reinforcement_window", function()
  local H = make_e2e_offline_harness()
  local OC, CM = H.sim_offline_control, H.sim_combat_manager

  -- (a) Verify constants and 0.25 initial backdate on sim_combat_manager
  local roll_iv = assert(find_upvalue(CM.sim_combat_manager.simulate, "ROLL_INTERVAL_MS"), "ROLL_INTERVAL_MS missing")
  assert(roll_iv == 7500, "sim_combat_manager ROLL_INTERVAL_MS must be 7500, got " .. tostring(roll_iv))

  local meta_iv = assert(find_upvalue(OC.squad_on_update, "META_COMBAT_ROLL_INTERVAL_MS"), "META_COMBAT_ROLL_INTERVAL_MS missing")
  assert(meta_iv == 7500, "sim_offline_control META_COMBAT_ROLL_INTERVAL_MS must be 7500, got " .. tostring(meta_iv))

  H.set_time(100000)
  local sq_a = H.spawn_mock_squad("csky_sim_squad_novice", "s1", { x = 500, z = 0, n = 3, action = 0, lvl = 1 })
  local sq_b = H.spawn_mock_squad("bandit_sim_squad_novice", "s2", { x = 510, z = 0, n = 3, action = 0, lvl = 1 })
  OC.register_fresh_squad(sq_a)
  OC.register_fresh_squad(sq_b)

  local mgr = CM.sim_combat_manager()
  mgr:register(sq_a, sq_b.id)
  mgr:register(sq_b, sq_a.id)
  assert(sq_a.gw_ocs_roll_at == 100000 - math.floor(7500 * 0.25),
    "register must backdate gw_ocs_roll_at by 0.25 * 7500; got " .. tostring(sq_a.gw_ocs_roll_at))

  -- Before 5625ms (t=104500): 0 rolls
  H.set_time(104500)
  mgr:simulate(sq_a)
  assert(mgr.losses == 0, "no exchange before 0.75 * 7500ms (~5625ms); got losses=" .. tostring(mgr.losses))

  -- At +5700ms (t=105700): 1st exchange fires
  H.set_time(105700)
  mgr:simulate(sq_a)
  assert(mgr.losses == 1, "1st exchange must fire by +5700ms; got losses=" .. tostring(mgr.losses))

  -- At +12000ms (t=112000, < 5625 + 7500): still 1 loss
  H.set_time(112000)
  mgr:simulate(sq_a)
  assert(mgr.losses == 1, "2nd exchange must wait full 7500ms interval; got losses=" .. tostring(mgr.losses))

  -- At +13200ms (t=113200): 2nd exchange fires
  H.set_time(113200)
  mgr:simulate(sq_a)
  assert(mgr.losses == 2, "2nd exchange fires after 7500ms; got losses=" .. tostring(mgr.losses))
  mgr:disband("cleanup")

  -- (b) Meta combat roll pacing: step_ms = math.max(2000, floor((7500 * 2) / 2)) == 7500
  local sm_meta = H.make_smart("r29_meta", 900, 0, "bandit", 1)
  H.meta_entries[sm_meta.id] = {
    { faction = "bandit", npc_count = 3, power = 30 },
    { faction = "bandit", npc_count = 3, power = 30 },
    { faction = "bandit", npc_count = 3, power = 30 },
  }
  local orig_rand = math.random
  OC.math = setmetatable({ random = function(_, hi) return hi and 65 or 1 end }, { __index = math })
  H.set_time(200000)
  local sq_m = H.spawn_mock_squad("csky_sim_squad_novice", "r29_meta", { x = 900, z = 0, n = 4, action = 0, lvl = 1 })
  OC.register_fresh_squad(sq_m)
  OC.squad_on_update(sq_m) -- opening exchange (R31: just_engaged fires rolls=1 -> 2 entries left)
  local left_after_open = #H.meta_entries[sm_meta.id]
  assert(left_after_open == 2, "precondition: 1 opening roll leaves 2 entries; got " .. left_after_open)

  H.set_time(205000) -- +5000ms (< 7500ms) -> 0 additional rolls
  OC.squad_on_update(sq_m)
  assert(#H.meta_entries[sm_meta.id] == 2, "meta combat must NOT fire roll before 7500ms")

  H.set_time(207500) -- +7500ms -> fires next 1 roll
  OC.squad_on_update(sq_m)
  assert(#H.meta_entries[sm_meta.id] == 1, "meta combat fires next roll at +7500ms")
  OC.math = nil
  math.random = orig_rand

  -- (c) 2.25-speed reinforcing squad starting 36m outside 75m engage radius (111m from battle -> 16s travel)
  --     arrives while 3v3 offline combat is still active (NOT wiped in 5-10s!)
  math.randomseed(2901)
  local t0 = 300000
  H.set_time(t0)
  local sq_hold = H.spawn_mock_squad("csky_sim_squad_novice", "s_hold", { x = 1000, z = 0, n = 3, action = 1, lvl = 1 })
  local sq_foe = H.spawn_mock_squad("bandit_sim_squad_novice", "s_foe", { x = 1010, z = 0, n = 3, action = 0, lvl = 1 })
  local sq_reinf = H.spawn_mock_squad("csky_sim_squad_novice", "s_reinf", { x = 1111, z = 0, n = 3, action = 0, lvl = 1 })
  OC.register_fresh_squad(sq_hold)
  OC.register_fresh_squad(sq_foe)
  OC.register_fresh_squad(sq_reinf)

  OC.squad_on_update(sq_hold)
  assert(sq_hold.sim_combat_manager ~= nil and sq_foe.sim_combat_manager == sq_hold.sim_combat_manager)

  local joined_before_wipe = false
  for sec = 2, 20, 2 do
    local t = t0 + sec * 1000
    H.set_time(t)
    -- Move reinforcing squad west at 2.25 m/s (current_level_going_speed = 2.25)
    local nx = 1111 - 2.25 * sec
    sq_reinf.position = make_vec(nx, 0, 0)
    if not sq_hold.__gw_released then OC.squad_on_update(sq_hold) end
    if not sq_foe.__gw_released then OC.squad_on_update(sq_foe) end
    if not sq_reinf.__gw_released then OC.squad_on_update(sq_reinf) end
    if not sq_hold.__gw_released and not sq_foe.__gw_released and
        sq_reinf.sim_combat_manager == sq_hold.sim_combat_manager then
      joined_before_wipe = true
      break
    end
  end
  assert(joined_before_wipe == true,
    "2.25-speed reinforcing squad 36m outside 75m engage radius (~16s) must join active 3v3 fight before annihilation")
end)

-- ============================================================================
-- 2. sim_squad.set_target: cancel_sector_watch on AI & player orders,
--    excluding source == "remnants" and remaining_on_post == true
-- ============================================================================
case("R29_2_set_target_cancel_sector_watch_and_remnants_post_exclusions", function()
  local H = make_e2e_offline_harness()
  local S = H.sim_squad

  local sm_a = H.make_smart("r29_sm_a", 0, 0, "csky", 1)
  local sm_b = H.make_smart("r29_sm_b", 300, 0, "bandit", 1)

  -- (a) AI order (player_order=false, source="simulation") calls cancel_sector_watch and marks gw_order_dirty
  local sq_ai = H.spawn_mock_squad("csky_sim_squad_novice", "r29_sm_a", { x = 0, z = 0, action = 1, smart_id = sm_a.id, target = sm_a.id })
  local before = #H.cancel_watch_calls
  S.set_target(sq_ai, sm_b.id, false, "simulation")
  assert(#H.cancel_watch_calls == before + 1 and
    H.cancel_watch_calls[#H.cancel_watch_calls].id == sq_ai.id and
    H.cancel_watch_calls[#H.cancel_watch_calls].from == sm_a.id,
    "AI order in set_target must call gw_squad_combat.cancel_sector_watch(squad, from)")
  assert(sq_ai.gw_order_dirty == true, "AI order in set_target must set transient sq.gw_order_dirty = true")

  -- (b) Player order calls cancel_sector_watch and marks gw_order_dirty
  local sq_p = H.spawn_mock_squad("csky_sim_squad_novice", "r29_sm_a", { x = 0, z = 0, action = 1, smart_id = sm_a.id, target = sm_a.id })
  local n_before_p = #H.cancel_watch_calls
  S.set_target(sq_p, sm_b.id, true, "pda")
  assert(#H.cancel_watch_calls == n_before_p + 1 and
    H.cancel_watch_calls[#H.cancel_watch_calls].id == sq_p.id,
    "player order in set_target must call cancel_sector_watch")
  assert(sq_p.gw_order_dirty == true, "player order in set_target must set transient sq.gw_order_dirty = true")

  -- (c) source == "remnants" MUST NOT call cancel_sector_watch and MUST NOT set gw_order_dirty
  local sq_rem = H.spawn_mock_squad("csky_sim_squad_novice", "r29_sm_a", { x = 0, z = 0, action = 1, smart_id = sm_a.id, target = sm_b.id })
  local n_before_rem = #H.cancel_watch_calls
  S.set_target(sq_rem, sm_a.id, false, "remnants")
  assert(#H.cancel_watch_calls == n_before_rem,
    "source == 'remnants' must NOT call cancel_sector_watch")
  assert(sq_rem.gw_order_dirty == nil,
    "source == 'remnants' must NOT set gw_order_dirty")

  -- (d) remaining_on_post == true MUST NOT call cancel_sector_watch and MUST NOT set gw_order_dirty
  local sq_post = H.spawn_mock_squad("csky_sim_squad_novice", "r29_sm_a", { x = 5, z = 0, action = 1, smart_id = sm_a.id, target = sm_a.id })
  local n_before_post = #H.cancel_watch_calls
  S.set_target(sq_post, sm_a.id, true, "pda")
  assert(#H.cancel_watch_calls == n_before_post,
    "remaining_on_post == true must NOT call cancel_sector_watch")
  assert(sq_post.gw_order_dirty == nil,
    "remaining_on_post == true must NOT set gw_order_dirty")
end)

-- ============================================================================
-- 3. Transient gw_order_dirty prioritization in tick_active_orders
--    (budget 6, OFFLINE_WAKE_PER_TICK == 8, cleared after processing, not saved)
-- ============================================================================
case("R29_3_tick_active_orders_dirty_priority_budget_6_wake_8_and_non_persistent", function()
  local H = make_e2e_offline_harness()
  local S = H.sim_squad

  local sm_home = H.make_smart("r29_home", 0, 0, "csky", 1)
  local sm_dest = H.make_smart("r29_dest", 500, 0, "csky", 1)

  assert(#H.callbacks["actor_on_update"] == 2, "expected OC + sim_squad actor_on_update callbacks")
  local squad_tick_cb = H.callbacks["actor_on_update"][2]
  local save_cbs = assert(H.callbacks["save_state"], "save_state callbacks missing")
  local load_cbs = assert(H.callbacks["load_state"], "load_state callbacks missing")
  local function fire_save(m) for _, fn in ipairs(save_cbs) do fn(m) end end
  local function fire_load(m) for _, fn in ipairs(load_cbs) do fn(m) end end

  -- (a) OFFLINE_WAKE_PER_TICK == 8 (10 queued offline non-player squads -> 8 woken on tick 1, 2 on tick 2)
  H.set_time(60000)
  local wake_sqs = {}
  for i = 1, 10 do
    local s = H.spawn_mock_squad("csky_sim_squad_novice", "r29_home", { x = i * 10, z = 0, action = 1, smart_id = sm_home.id, target = sm_home.id })
    S.set_target(s, sm_dest.id, false, "simulation")
    s.gw_ocs_last_scan = nil
    H.cpp_updates[s.id] = 0
    wake_sqs[i] = s
  end

  H.set_time(61000)
  squad_tick_cb()
  local woken_t1 = 0
  for _, s in ipairs(wake_sqs) do
    if (H.cpp_updates[s.id] or 0) >= 1 and s.gw_ocs_last_scan == 61000 then woken_t1 = woken_t1 + 1 end
  end
  assert(woken_t1 == 8, "OFFLINE_WAKE_PER_TICK must wake 8 squads on tick 1; got " .. woken_t1)

  H.set_time(61400)
  squad_tick_cb()
  local woken_all = 0
  for _, s in ipairs(wake_sqs) do
    if (H.cpp_updates[s.id] or 0) >= 1 and s.gw_ocs_last_scan ~= nil then woken_all = woken_all + 1 end
  end
  assert(woken_all == 10, "remaining 2 offline wakes drain on tick 2; got " .. woken_all)

  -- (b) Budget 6 per 350ms tick & gw_order_dirty prioritization over ordinary tracked squads
  local tracked_sqs = {}
  for i = 1, 10 do
    local s = H.spawn_mock_squad("csky_sim_squad_novice", "r29_home", { x = i * 15, z = 50, action = 0, online = true, smart_id = sm_home.id, target = sm_home.id })
    S.set_target(s, sm_dest.id, true, "pda")
    s.gw_order_dirty = nil -- simulate already-processed ordinary tracked squads
    s._script_updates = 0
    tracked_sqs[i] = s
  end
  -- Now mark the LAST 2 (highest IDs) with fresh gw_order_dirty via set_target
  H.set_time(62000)
  S.set_target(tracked_sqs[9], sm_dest.id, true, "pda")
  S.set_target(tracked_sqs[10], sm_dest.id, true, "pda")
  assert(tracked_sqs[9].gw_order_dirty == true and tracked_sqs[10].gw_order_dirty == true)
  tracked_sqs[9]._script_updates = 0
  tracked_sqs[10]._script_updates = 0

  -- Tick 1 at +350ms -> budget is 6, and both dirty squads (9 and 10) MUST be processed first!
  H.set_time(62500)
  squad_tick_cb()
  local upd_t1 = 0
  for _, s in ipairs(tracked_sqs) do upd_t1 = upd_t1 + (s._script_updates or 0) end
  assert(upd_t1 == 6, "tick_active_orders must update 6 squads per 350ms tick; got " .. upd_t1)
  assert(tracked_sqs[9]._script_updates == 1 and tracked_sqs[10]._script_updates == 1,
    "gw_order_dirty squads must be prioritized ahead of ordinary tracked squads")
  assert(tracked_sqs[9].gw_order_dirty == nil and tracked_sqs[10].gw_order_dirty == nil,
    "gw_order_dirty must be cleared after tick_active_orders processes the squad")

  -- Tick 2 at +350ms -> remaining 4 squads processed
  H.set_time(62900)
  squad_tick_cb()
  local upd_total = 0
  for _, s in ipairs(tracked_sqs) do
    if (s._script_updates or 0) >= 1 then upd_total = upd_total + 1 end
  end
  assert(upd_total == 10, "all 10 tracked squads covered across 2 ticks; got " .. upd_total)

  -- (c) gw_order_dirty is transient: never persisted in save_state
  tracked_sqs[1].gw_order_dirty = true
  local m_data = {}
  fire_save(m_data)
  assert(m_data.gw_order_dirty == nil, "save_state must not create top-level gw_order_dirty")
  local saved_entry = assert(m_data.gw_player_orders and m_data.gw_player_orders[tracked_sqs[1].id],
    "save_state persists player order entry")
  assert(saved_entry.gw_order_dirty == nil, "save_state must NOT persist gw_order_dirty in order entry")
  fire_load(m_data)
  assert(tracked_sqs[1].gw_order_dirty ~= false, "load_state completes cleanly")
end)

-- ============================================================================
-- 4. CNPP simulation_objects_props.ltx & simulation_objects.ltx invariants
-- ============================================================================
case("R29_4_cnpp_simulation_objects_props_and_target_maps_invariants", function()
  local function read_all(p)
    local fh = assert(io.open(p, "rb"), "cannot open " .. p)
    local s = fh:read("*a")
    fh:close()
    return s
  end

  -- Parse simulation_objects_props.ltx sections
  local props_src = read_all("gamedata/configs/misc/simulation_objects_props.ltx")
  local props = {}
  local cur_sec
  for line in props_src:gmatch("([^\r\n]+)") do
    local s = line:match("^%s*(.-)%s*$")
    local sec_name, parent = s:match("^%[([^%]]+)%]%s*:%s*([%w_]+)")
    if sec_name then
      cur_sec = { parent = parent, kv = {} }
      props[sec_name] = cur_sec
    elseif s:sub(1, 1) == "[" then
      cur_sec = nil
    elseif cur_sec and s ~= "" and s:sub(1, 1) ~= ";" then
      local k, v = s:match("^([%w_]+)%s*=%s*(.-)$")
      if k then cur_sec.kv[k] = v end
    end
  end

  local expected_props = {
    sar_monolith_general = { parent = "default_base", surge = "0", sim_avail = "true" },
    sar_monolith_poltergeists = { parent = "default_lair", surge = "0", sim_avail = "true" },
    aes2_roof_camp_center = { parent = "default_point", surge = "0", sim_avail = "true" },
    aes2_roof_west = { parent = "default_point", surge = "0", sim_avail = "true" },
    aes2_roof_eastpart = { parent = "default_point", surge = "0", sim_avail = "true" },
    aes2_roof_westpart = { parent = "default_point", surge = "0", sim_avail = "true" },
    warlab_common_consciousness_smart_terrain = { parent = "default_base", surge = "0", sim_avail = "true" },
  }
  for sec, exp in pairs(expected_props) do
    local got = assert(props[sec], "missing section in simulation_objects_props.ltx: " .. sec)
    assert(got.parent == exp.parent,
      string.format("%s expected %s, got %s", sec, exp.parent, tostring(got.parent)))
    assert(got.kv.surge == exp.surge and got.kv.sim_avail == exp.sim_avail,
      string.format("%s must preserve surge=%s sim_avail=%s", sec, exp.surge, exp.sim_avail))
  end

  -- Parse simulation_objects.ltx target_maps
  local sim_src = read_all("gamedata/configs/ai_tweaks/simulation_objects.ltx")
  local maps = {}
  local cur_map
  for line in sim_src:gmatch("([^\r\n]+)") do
    local s = line:match("^%s*(.-)%s*$")
    local sec = s:match("^%[([^%]]+)%]$")
    if sec then
      cur_map = sec
      maps[cur_map] = {}
    elseif cur_map and s ~= "" and s:sub(1, 1) ~= ";" then
      local tm = s:match("^target_maps%s*=%s*(.-)$")
      if tm then
        for tok in tm:gmatch("([^,%s]+)") do
          maps[cur_map][tok] = true
        end
      end
    end
  end

  assert(maps["l12_stancia_2"] and not maps["l12_stancia_2"]["l12u_sarcofag"],
    "[l12_stancia_2] must NOT directly list l12u_sarcofag")
  assert(maps["l12u_sarcofag"] and not maps["l12u_sarcofag"]["l12_stancia_2"],
    "[l12u_sarcofag] must NOT directly list l12_stancia_2")

  for _, req in ipairs({ "l11_hospital", "l12_stancia", "l13_generators", "l12u_control_monolith" }) do
    assert(maps["l12_stancia_2"][req] == true, "[l12_stancia_2] must list " .. req)
  end
  for _, req in ipairs({ "l12_stancia", "l12u_control_monolith" }) do
    assert(maps["l12u_sarcofag"][req] == true, "[l12u_sarcofag] must list " .. req)
  end
  assert(maps["l12u_control_monolith"]["l12_stancia_2"] and maps["l12u_control_monolith"]["l12u_sarcofag"],
    "[l12u_control_monolith] must bridge l12_stancia_2 <-> l12u_sarcofag")
  assert(maps["l12_stancia"]["l12_stancia_2"] and maps["l12_stancia"]["l12u_sarcofag"],
    "[l12_stancia] must bridge l12_stancia_2 <-> l12u_sarcofag")
end)

-- ============================================================================
-- 5. Static invariants for M2: pure CRLF & OpenXRay +2 (< 198)
-- ============================================================================
case("R29_5_m2_static_invariants_crlf_and_ox2", function()
  local function read_all(p)
    local fh = assert(io.open(p, "rb"), "cannot open " .. p)
    local s = fh:read("*a")
    fh:close()
    return s
  end

  local specs = {
    { path = "gamedata/scripts/sim_combat_manager.script", script = true },
    { path = "gamedata/scripts/sim_offline_control.script", script = true },
    { path = "gamedata/scripts/sim_squad.script", script = true },
    { path = "gamedata/configs/misc/simulation_objects_props.ltx", script = false },
    { path = "gamedata/configs/ai_tweaks/simulation_objects.ltx", script = false },
  }
  for _, sp in ipairs(specs) do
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

print(string.format("ALL R29 ORDERS, OFFLINE & CNPP TESTS PASSED (%d/%d)", passed, passed))

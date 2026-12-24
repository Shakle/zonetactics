-- Regression tests for Zone Tactics 1.0.4:
--   1. utils.deserialize_timer_map / utils.sanitize_timer_map (pre-load clock bug)
--   2. sim_brain same-session reload, precache guard, rebuild_squads_by_level, post-load timer sanitization
--   3. sim_smart post-load settle guard (no check_owner timer wipe, no spawns during precache/settle)
--   4. sim_smart.spawn_defense_squad safety (never spawn on attacked smart or actor <=70m without safe alt base)
--   5. sim_smart.service_point_under_attack (no false pauses from distant fights / adjacent enemy garrisons / service squads)
--
-- Usage:
--   luajit macos-native/tests/test_reload_and_service_spawn_104.lua gamedata/scripts

local scripts_dir = arg[1] or "gamedata/scripts"

local passed = 0
local function case(name, fn)
  fn()
  passed = passed + 1
  print("PASS " .. name)
end

local function load_into_env(path, env)
  local fh = assert(io.open(path, "rb"), "cannot open " .. path)
  local src = fh:read("*all")
  fh:close()
  local fn, err = loadstring(src, "@" .. path)
  assert(fn, err)
  setfenv(fn, env)
  fn()
  return env
end

-- Simple deterministic CTime implementation (seconds since 2022-08-01 00:00:00)
local function ctime_to_abs_sec(Y, M, D, h, m, s, ms)
  return ((((Y - 2022) * 365 + (M - 8) * 31 + (D - 1)) * 24 + h) * 60 + m) * 60 + s + (ms or 0) / 1000
end

local function make_ctime(Y, M, D, h, m, s, ms)
  local ct = { Y = Y or 2022, M = M or 8, D = D or 27, h = h or 10, m = m or 0, s = s or 0, ms = ms or 0 }
  function ct:get()
    return self.Y, self.M, self.D, self.h, self.m, self.s, self.ms
  end
  function ct:set(nY, nM, nD, nh, nm, ns, nms)
    if type(nY) ~= "number" or type(nM) ~= "number" or type(nD) ~= "number" then
      error("bad CTime:set arguments")
    end
    self.Y, self.M, self.D, self.h, self.m, self.s, self.ms = nY, nM, nD, nh or 0, nm or 0, ns or 0, nms or 0
  end
  function ct:diffSec(other)
    if type(other) ~= "table" or type(other.get) ~= "function" then
      error("invalid CTime in diffSec")
    end
    local a = ctime_to_abs_sec(self:get())
    local b = ctime_to_abs_sec(other:get())
    return a - b
  end
  function ct:timeToString()
    return string.format("%04d-%02d-%02d %02d:%02d:%02d", self.Y, self.M, self.D, self.h, self.m, self.s)
  end
  return ct
end

local function make_vec(x, y, z)
  local v = { x = x or 0, y = y or 0, z = z or 0 }
  function v:set(a, b, c)
    if type(a) == "table" then self.x, self.y, self.z = a.x, a.y, a.z
    else self.x, self.y, self.z = a, b, c end
    return self
  end
  function v:distance_to_sqr(o)
    local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z
    return dx * dx + dy * dy + dz * dz
  end
  function v:distance_to(o)
    return math.sqrt(self:distance_to_sqr(o))
  end
  return v
end

local function make_utils_env(clock_ref)
  local env
  env = {
    game = {
      CTime = function() return make_ctime(2022, 8, 27, 10, 0, 0, 0) end,
      get_game_time = function() return clock_ref() end,
    },
    MAX_U32_TYPE_SIZE = 4294967295,
    vector = function() return make_vec(0, 0, 0) end,
    printf = function() end,
    editor = function() return false end,
    FS = nil,
  }
  env.utils = env
  setmetatable(env, { __index = _G })
  load_into_env(scripts_dir .. "/utils.script", env)
  return env
end

-- ============================================================================
-- 1. utils.deserialize_timer_map & utils.sanitize_timer_map
-- ============================================================================

case("1a_deserialize_timer_map_preserves_real_save_timers_against_start_time", function()
  -- Simulate C++ load_state clock: alife.ltx start_date/start_time = 27.08.2022 10:00:00
  local now = make_ctime(2022, 8, 27, 10, 0, 0, 0)
  local u = make_utils_env(function() return now end)

  local saved = {
    ["101"] = { Y = 2022, M = 8, D = 28, h = 14, m = 30, s = 0, ms = 0 },
    [202] = { Y = 2022, M = 8, D = 29, h = 9, m = 15, s = 30, ms = 0 },
    ["303"] = { Y = "corrupt", M = 8, D = 28, h = 12, m = 0, s = 0, ms = 0 },
    ["not_a_number"] = { Y = 2022, M = 8, D = 28, h = 12, m = 0, s = 0, ms = 0 },
  }

  local restored = u.deserialize_timer_map(saved)
  assert(restored[101] ~= nil, "string smart_id 101 must be restored")
  assert(restored[202] ~= nil, "numeric smart_id 202 must be restored")
  assert(restored[303] == nil, "malformed CTime table must be skipped (not replaced with start_time + 1h)")

  local Y, M, D, h, m = restored[101]:get()
  assert(Y == 2022 and M == 8 and D == 28 and h == 14 and m == 30,
    "timer 101 must keep exact saved timestamp, got " .. restored[101]:timeToString())

  -- Now simulate C++ time_manager().load(): real game time is 28.08.2022 14:35:00
  now = make_ctime(2022, 8, 28, 14, 35, 0, 0)
  assert(now:diffSec(restored[101]) == 300, "only 5 game minutes elapsed, not instantly expired!")
  assert(now:diffSec(restored[202]) < 0, "timer 202 is genuinely in the future relative to loaded time")

  local _, clamped = u.sanitize_timer_map(restored, now)
  assert(clamped == 1, "only genuinely future timer 202 should be clamped, got " .. tostring(clamped))
  assert(now:diffSec(restored[101]) == 300, "valid past timer 101 must remain untouched")
  assert(now:diffSec(restored[202]) == 0, "future timer 202 must clamp to now (diffSec == 0)")
end)

case("1b_sanitize_timer_map_clamps_corrupt_and_nan_timers", function()
  local now = make_ctime(2022, 8, 28, 14, 35, 0, 0)
  local u = make_utils_env(function() return now end)

  local map = {
    [1] = make_ctime(2022, 8, 28, 14, 0, 0, 0), -- valid past (35 min ago)
    [2] = make_ctime(2022, 8, 28, 18, 0, 0, 0), -- future
    [3] = "garbage",                             -- throws in diffSec
    [4] = { get = function() return 0 / 0 end }, -- NaN-like/error
  }
  local _, clamped = u.sanitize_timer_map(map, now)
  assert(clamped == 3, "expected 3 clamped entries, got " .. tostring(clamped))
  assert(now:diffSec(map[1]) == 2100, "valid timer 1 must stay untouched")
  assert(now:diffSec(map[2]) == 0 and now:diffSec(map[3]) == 0 and now:diffSec(map[4]) == 0)
end)

-- ============================================================================
-- 2. Full sim_brain + sim_smart reload lifecycle harness
-- ============================================================================

local function make_full_env(opts)
  opts = opts or {}
  local now = opts.now or make_ctime(2022, 8, 27, 10, 0, 0, 0)
  local tg = opts.tg or 250000 -- simulate same-session reload where time_global() persists
  local precache = opts.precache or 0
  local serial = 500
  local objects, board, created, logs = {}, {}, {}, {}
  local levels = {}
  local actor_pos = opts.actor_pos or make_vec(1000, 0, 0)
  local actor_vertex = 999
  levels[actor_vertex] = 1
  local rebuild_calls = 0
  local sim_levels_updates = 0
  local sim_factions_updates = 0
  local active_cbs = nil
  local arena = opts.arena or false
  local fi = { respawn_defend = 150, respawn_attack = 60, respawn_unique = 10, passive_npc = 0 }

  local u = make_utils_env(function() return now end)
  local utils_proxy = {
    serialize_timer_map = u.serialize_timer_map,
    deserialize_timer_map = u.deserialize_timer_map,
    sanitize_timer_map = u.sanitize_timer_map,
    get_smart_type_name = function(s) return s.kind or "base" end,
    resolve_board_squad = function(t, id)
      local sq = t[id]
      if type(sq) == "table" and sq.valid then return sq end
      return nil
    end,
    debug = function() end,
    debug_stack = function() end,
    get_random_item_table = function(t) for k in pairs(t) do return k end end,
  }

  local env
  env = {
    gw_location_pack_data = { uniqueSmarts = {} },
    smart_terrain = { se_smart_terrain = {} },
    MAX_COUNT_ID_SIZE = 65535,
    vector = function() return make_vec(0, 0, 0) end,
    device = function() return { precache_frame = precache } end,
    time_global = function() return tg end,
    GetString = function(s) return tostring(s) end,
    strformat = string.format,
    printf = function(fmt, ...)
      local ok, s = pcall(string.format, fmt, ...)
      logs[#logs + 1] = ok and s or tostring(fmt)
    end,
    DEV_DEBUG = false,
    get_console = function() return nil end,
    RegisterScriptCallback = function(name, fn)
      if active_cbs then
        active_cbs[name] = fn
      end
    end,
    SendScriptCallback = function() end,
    get_actor_faction = function() return "csky" end,
    ini_file = function() return { r_string_ex = function() return nil end } end,
    game = {
      CTime = function() return make_ctime(2022, 8, 27, 10, 0, 0, 0) end,
      get_game_time = function() return now end,
      time = function() return 0 end,
    },
    game_graph = function()
      return {
        valid_vertex_id = function(_, v) return type(v) == "number" and v > 0 end,
        vertex = function(_, v) return { level_id = function() return levels[v] or 1 end } end,
      }
    end,
    game_relations = {
      is_factions_enemies = function(a, b) return a ~= b and a ~= "stalker" and b ~= "stalker" end,
      get_factions_community = function(a, b)
        if a == b then return 5000 end
        if a == "stalker" or b == "stalker" then return 0 end
        return -5000
      end,
      is_factions_friends = function(a, b) return a == b end,
      is_factions_neutrals = function(a, b) return a ~= b and (a == "stalker" or b == "stalker") end,
    },
    ui_mm_faction_editor = { GetName = function(f) return f end },
    level = { get_time_hours = function() return 12 end, get_game_difficulty = function() return 1 end },
    db = {
      storage = {},
      actor = { position = function() return actor_pos end },
      actor_binder = { faction_tactics = { csky = "attack" } },
    },
    SIMBOARD = { smarts = board, squads = {}, smarts_by_names = {}, start_position_filled = true },
    sim_tables = {
      active_levels = { 1 },
      factions = { "csky", "bandit", "army", "stalker", "monster" },
      registered_squads = { csky = {}, bandit = {}, army = {}, stalker = {}, monster = {} },
      ignore = {},
      level_offsets = {},
    },
    sim_levels = {
      level_information = { [1] = { smarts = {} }, [2] = { smarts = {} } },
      update = function() sim_levels_updates = sim_levels_updates + 1 end,
    },
    sim_factions = {
      faction_information = { csky = fi, bandit = fi, army = fi, stalker = fi },
      update = function() sim_factions_updates = sim_factions_updates + 1 end,
    },
    sim_offline_control = {
      squads_by_level = {},
      ocs_power_table = {},
      estimate_npc_count = function() return 4 end,
      estimate_squad_power = function() return 100 end,
      get_num_squads_on_level = function() return 0 end,
      rebuild_squads_by_level = function()
        rebuild_calls = rebuild_calls + 1
        env.sim_offline_control.squads_by_level[1] = env.sim_offline_control.squads_by_level[1] or {}
        for id, sq in pairs(env.SIMBOARD.squads) do
          env.sim_offline_control.squads_by_level[1][id] = true
        end
      end,
    },
    sim_offline_to_online = { switch_control_news = function() end },
    gw_squad_reports = {
      gather = function() end, attack = function() end, order = function() end,
      captured = function() return false end, status = function() return nil end,
    },
    gw_squad_roster = {
      count = function(s) return s:npc_count() end,
      departing = function(s, p)
        local t = s.assigned_target_id
        return type(t) == "number" and t >= 0 and t < 65535 and t ~= p.id
      end,
    },
    gw_squad_combat = {
      combat_active = function(npc) return npc.fighting == true end,
    },
    sim_garrison_pack = {
      get_meta_service_counts = function() return {} end,
      get_meta_entries = function() return {} end,
    },
    alife = function()
      return {
        actor = function()
          return {
            m_game_vertex_id = actor_vertex,
            position = actor_pos,
            community = function() return "actor_csky" end,
          }
        end,
        level_id = function() return 1 end,
        level_name = function(_, id) return id == 2 and "jupiter" or "pripyat" end,
        has_enough_ids = function() return true end,
      }
    end,
    alife_object = function(id) return objects[id] end,
    axr_main = {
      config = {
        r_value = function(_, _, key, _, default)
          if key == "enable_arena_mode" then return arena end
          if key == "enable_spawn_explorers" then return false end
          return default
        end,
      },
    },
    IsSmart = function(o) return type(o) == "table" and o.is_smart == true end,
    IsSquad = function(s) return type(s) == "table" and s.valid == true end,
    IsUniqSquad = function(s) return s.unique == true end,
    IsLeaderSquad = function(s) return s.leader == true end,
    IsUniqSquadExcludeLeader = function(s) return s.unique == true and not s.leader end,
    utils = utils_proxy,
  }
  setmetatable(env, { __index = _G })

  local sim_smart_env = setmetatable({}, { __index = env })
  local sim_brain_env = setmetatable({}, { __index = env })
  env.sim_smart = sim_smart_env
  env.sim_brain = sim_brain_env

  local function mk_squad(smart, faction, x, sq_opts)
    sq_opts = sq_opts or {}
    serial = serial + 1
    local sid = serial
    local member_id = sid + 10000
    local npc = {
      fighting = sq_opts.fighting == true,
      alive_ = sq_opts.alive ~= false,
      pos = make_vec(x or smart.position.x, 0, 0),
    }
    function npc:alive() return self.alive_ end
    function npc:position() return self.pos end
    env.db.storage[member_id] = { object = npc }

    local s = {
      id = sid,
      valid = true,
      online = sq_opts.online ~= false,
      faction = faction or smart.owning_faction,
      n = sq_opts.n or 4,
      current_action = sq_opts.action or 1,
      smart_id = sq_opts.smart_id or smart.id,
      assigned_target_id = sq_opts.target_id,
      current_target_id = sq_opts.current_target_id,
      meta_combat_smart_id = sq_opts.meta_combat_smart_id,
      registered_in_simultaion = true,
      unique = sq_opts.unique == true,
      leader = sq_opts.leader == true,
      sec = sq_opts.section or ((faction or smart.owning_faction) .. "_sim_squad_advanced"),
      position = make_vec(x or smart.position.x, 0, 0),
      m_game_vertex_id = sq_opts.gvid or smart.m_game_vertex_id,
      sim_combat_manager = sq_opts.sim_combat_manager,
    }
    function s:get_squad_community() return self.faction end
    function s:npc_count() return self.n end
    function s:section_name() return self.sec end
    function s:name() return self.sec .. self.id end
    function s:get_script_target() return nil end
    function s:squad_members()
      local done = false
      return function()
        if done then return nil end
        done = true
        return { id = member_id }
      end
    end
    objects[sid] = s
    if not sq_opts.unassigned then
      board[smart.id].squads[sid] = s
    end
    env.SIMBOARD.squads[sid] = s
    if sq_opts.index_level ~= false then
      local lvl = levels[s.m_game_vertex_id] or 1
      env.sim_offline_control.squads_by_level[lvl] = env.sim_offline_control.squads_by_level[lvl] or {}
      env.sim_offline_control.squads_by_level[lvl][sid] = true
    end
    return s, npc
  end

  env.sim_squad = {
    holds_post = function() return false end,
    get_spawn_section_name = function(f) return f .. "_sim_squad_advanced" end,
    create_squad = function(smart, faction, target, section)
      local s = mk_squad(smart, faction, smart.position.x, {
        action = target and 0 or 1,
        target_id = target and target.id or smart.id,
        section = section,
      })
      created[#created + 1] = { from = smart.id, target = target and target.id or nil, section = section, squad = s }
      return s
    end,
    remove_squad = function(sq)
      sq.valid = false
      for _, bd in pairs(board) do bd.squads[sq.id] = nil end
      objects[sq.id] = nil
    end,
  }

  local sb_cbs, ss_cbs = {}, {}
  active_cbs = sb_cbs
  load_into_env(scripts_dir .. "/sim_brain.script", sim_brain_env)
  sim_brain_env.on_game_start()
  active_cbs = ss_cbs
  load_into_env(scripts_dir .. "/sim_smart.script", sim_smart_env)
  sim_smart_env.on_game_start()
  active_cbs = nil
  sim_brain_env.actor_faction = "csky"
  assert(type(sb_cbs.load_state) == "function", "sim_brain must register load_state")
  assert(type(sb_cbs.actor_on_first_update) == "function", "sim_brain must register actor_on_first_update")
  assert(type(ss_cbs.load_state) == "function", "sim_smart must register load_state")
  assert(type(ss_cbs.actor_on_first_update) == "function", "sim_smart must register actor_on_first_update")
  sim_smart_env.load_state = ss_cbs.load_state
  sim_smart_env.actor_on_first_update = ss_cbs.actor_on_first_update

  local function mk_point(id, name, kind, x, owner, lvl, unique_spec)
    lvl = lvl or 1
    levels[id] = lvl
    local p = {
      id = id,
      is_smart = true,
      online = true,
      kind = kind or "base",
      owning_faction = owner or "csky",
      level_id = lvl,
      position = make_vec(x or 0, 0, 0),
      m_game_vertex_id = id,
      max_population = (kind == "base") and 15 or 10,
      props = {
        base = (kind == "base") and 1 or 0,
        camp = (kind == "camp") and 1 or 0,
        lair = (kind == "lair") and 1 or 0,
        resource = 0,
        territory = (kind == "territory") and 1 or 0,
      },
      target_smarts = {},
    }
    function p:name() return name or ("smart_" .. self.id) end
    objects[id] = p
    board[id] = { squads = {} }
    env.SIMBOARD.smarts_by_names[p:name()] = p
    local list = env.sim_levels.level_information[lvl].smarts
    list[#list + 1] = id
    if unique_spec then
      sim_smart_env.uniqueSmarts[p:name()] = unique_spec
    end
    return p
  end

  return {
    env = env,
    sb = sim_brain_env,
    ss = sim_smart_env,
    created = created,
    logs = logs,
    objects = objects,
    board = board,
    mk_point = mk_point,
    mk_squad = mk_squad,
    set_now = function(ct) now = ct end,
    set_tg = function(v) tg = v end,
    set_precache = function(v) precache = v end,
    set_actor_pos = function(p) actor_pos = p end,
    get_rebuild_calls = function() return rebuild_calls end,
    get_levels_updates = function() return sim_levels_updates end,
    set_arena = function(v) arena = v end,
  }
end

case("2a_same_session_reload_blocks_precache_and_early_init_and_sanitizes_timers", function()
  -- Save made at 28.08.2022 14:30:00
  local fx = make_full_env({ tg = 250000, precache = 1, now = make_ctime(2022, 8, 27, 10, 0, 0, 0) })
  local base = fx.mk_point(1, "pri_shop_books", "base", 0, "csky", 1, { 1, 0, 0, 0, 0 })
  local expired_base = fx.mk_point(2, "pri_expired", "base", 500, "csky", 1)

  local m_data = {
    simulation = {
      squads = {},
      smart_owners = { [1] = "csky", [2] = "csky" },
      faction_information = fx.env.sim_factions.faction_information,
      defense_timers = {
        ["1"] = { Y = 2022, M = 8, D = 28, h = 14, m = 30, s = 0, ms = 0 }, -- valid: 5m elapsed after load
        ["2"] = { Y = 2022, M = 8, D = 28, h = 10, m = 0, s = 0, ms = 0 },  -- genuinely expired: 4h35m elapsed
      },
      defense_next_update = { [1] = 150, [2] = 150 },
      attack_timers = {
        ["1"] = { Y = 2022, M = 8, D = 28, h = 16, m = 0, s = 0, ms = 0 },  -- genuinely in future after load
      },
      attack_next_update = { [1] = 60 },
      mutant_timers = {},
      mutant_next_update = {},
      respawn_timers = {},
      respawn_next_update = {},
      actor_faction = "csky",
    },
    unique_check_timers = {
      ["1"] = { Y = 2022, M = 8, D = 28, h = 14, m = 30, s = 0, ms = 0 },
    },
    unique_check_next_update = { [1] = 10 },
  }

  -- Load happens while game.get_game_time() == start_time (27.08.2022 10:00:00)!
  fx.sb.load_state(m_data)
  fx.ss.load_state(m_data)
  assert(fx.ss.defense_timers[1]:timeToString() == "2022-08-28 14:30:00", "defense timer 1 preserved during load_state")
  assert(fx.ss.unique_check_timers[1]:timeToString() == "2022-08-28 14:30:00", "unique timer 1 preserved during load_state")

  -- C++ finishes time_manager().load() -> 28.08.2022 14:35:00
  local loaded_now = make_ctime(2022, 8, 28, 14, 35, 0, 0)
  fx.set_now(loaded_now)

  -- Even with tg=250000 (same-session reload) and precache_frame > 0, nothing initializes or spawns
  base.target_smarts = nil
  fx.sb.actor_on_update()
  fx.ss.smart_terrain_on_update(base)
  assert(type(base.target_smarts) == "table", "smart_terrain_on_update must initialize target_smarts even during settle")
  fx.ss.spawn_defense_squad(expired_base)
  assert(fx.sb.initialized == false, "sim_brain must not initialize during precache")
  assert(#fx.created == 0, "no squads may spawn during precache")

  -- Precache ends, but actor_on_first_update has not fired yet -> still blocked
  fx.set_precache(0)
  fx.sb.actor_on_update()
  fx.ss.check_owner(base) -- must NOT wipe smart_owners/defense_timers before settle!
  fx.ss.spawn_defense_squad(expired_base)
  assert(fx.sb.initialized == false, "sim_brain must wait for first update + interval on same-session reload")
  assert(fx.ss.defense_timers[1] ~= nil, "check_owner must not wipe defense_timers during post-load wait")
  assert(base.owning_faction == "csky", "owner must be preserved during post-load wait")
  assert(#fx.created == 0, "no squads may spawn before actor_on_first_update")

  -- actor_on_first_update fires (sim_brain first): rebuilds squads_by_level + sanitizes ALL timers
  fx.sb.actor_on_first_update()
  fx.ss.actor_on_first_update()
  assert(fx.get_rebuild_calls() == 1, "actor_on_first_update must ensure squads_by_level is populated")
  assert(loaded_now:diffSec(fx.ss.defense_timers[1]) == 300, "valid defense timer 1 untouched (5m elapsed)")
  assert(loaded_now:diffSec(fx.ss.attack_timers[1]) == 0, "genuinely future attack timer 1 clamped to now")

  -- Still inside 5s POST_LOAD_SETTLE_MS window -> check_owner/spawns remain deferred
  fx.set_tg(253000)
  fx.ss.check_owner(base)
  fx.ss.spawn_defense_squad(expired_base)
  assert(fx.ss.defense_timers[1] ~= nil and #fx.created == 0, "still deferred inside 5s settle window")

  -- Past 5s POST_LOAD_SETTLE_MS (t=7s) but BEFORE sim_brain.initialized (t=10s):
  -- check_owner must STILL stay deferred after load_state so offline squads cannot wipe timers
  fx.set_tg(257000)
  assert(fx.sb.initialized == false, "precondition: sim_brain not yet initialized at +7s")
  fx.ss.check_owner(base)
  assert(fx.ss.defense_timers[1] ~= nil and base.owning_faction == "csky",
    "check_owner must not wipe timers/owner after load while sim_brain.initialized == false")

  -- Advance past 5s settle and 10s actor_interval -> sim_brain initializes, expired base spawns, valid base waits
  fx.set_tg(260500)
  fx.sb.actor_on_update()
  assert(fx.sb.initialized == true, "sim_brain initializes cleanly after interval post-first-update")

  fx.ss.spawn_defense_squad(base)
  assert(#fx.created == 0, "base with valid saved timer (5m < 150m) must NOT spawn immediately after reload")

  fx.ss.spawn_defense_squad(expired_base)
  assert(#fx.created == 1 and fx.created[1].from == expired_base.id,
    "genuinely expired base (275m > 150m) spawns normally after settle")
end)

case("2b_reverse_actor_on_first_update_callback_order_still_sanitizes_all_timers", function()
  local fx = make_full_env({ tg = 300000, now = make_ctime(2022, 8, 27, 10, 0, 0, 0) })
  fx.mk_point(1, "base_1", "base", 0, "csky", 1)
  local m_data = {
    simulation = {
      squads = {},
      smart_owners = { [1] = "csky" },
      faction_information = fx.env.sim_factions.faction_information,
      defense_timers = { ["1"] = { Y = 2022, M = 8, D = 28, h = 20, m = 0, s = 0, ms = 0 } },
      defense_next_update = { [1] = 150 },
      attack_timers = {}, attack_next_update = {},
      mutant_timers = {}, mutant_next_update = {},
      respawn_timers = {}, respawn_next_update = {},
    },
    unique_check_timers = { ["1"] = { Y = 2022, M = 8, D = 28, h = 21, m = 0, s = 0, ms = 0 } },
    unique_check_next_update = { [1] = 10 },
  }
  fx.sb.load_state(m_data)
  fx.ss.load_state(m_data)

  local loaded_now = make_ctime(2022, 8, 28, 12, 0, 0, 0)
  fx.set_now(loaded_now)

  -- sim_smart.actor_on_first_update fires BEFORE sim_brain.actor_on_first_update
  fx.ss.actor_on_first_update()
  assert(loaded_now:diffSec(fx.ss.defense_timers[1]) == 0, "defense_timers sanitized even when sim_smart fires first")
  assert(loaded_now:diffSec(fx.ss.unique_check_timers[1]) == 0, "unique_check_timers sanitized")
end)

-- ============================================================================
-- 3. spawn_defense_squad safety guards
-- ============================================================================

case("3a_spawn_defense_squad_defers_on_attacked_base_without_alt_and_keeps_timer", function()
  local fx = make_full_env({ now = make_ctime(2022, 8, 28, 12, 0, 0, 0) })
  local base = fx.mk_point(1, "lone_base", "base", 0, "csky", 1)
  local enemy_pt = fx.mk_point(2, "enemy_pt", "territory", 120, "bandit", 1)
  fx.mk_squad(enemy_pt, "bandit", 80, { target_id = base.id }) -- attacking base from 80m

  local old_timer = make_ctime(2022, 8, 28, 8, 0, 0, 0)
  fx.ss.defense_timers[base.id] = old_timer
  fx.ss.defense_next_update[base.id] = 150

  fx.ss.spawn_defense_squad(base)
  assert(#fx.created == 0, "must NOT spawn defense squad directly on top of attacked base with no alt base")
  assert(rawequal(fx.ss.defense_timers[base.id], old_timer), "must NOT consume defense_timers when deferring")
end)

case("3b_spawn_defense_squad_redirects_from_attacked_base_to_safe_alt_base", function()
  local fx = make_full_env({ now = make_ctime(2022, 8, 28, 12, 0, 0, 0) })
  local base = fx.mk_point(1, "front_base", "base", 0, "csky", 1)
  local alt = fx.mk_point(2, "rear_base", "base", 400, "csky", 1)
  local enemy_pt = fx.mk_point(3, "enemy_pt", "territory", 100, "bandit", 1)
  fx.mk_squad(enemy_pt, "bandit", 60, { target_id = base.id })

  fx.ss.spawn_defense_squad(base)
  assert(#fx.created == 1, "should spawn reinforcement from safe alternate base")
  assert(fx.created[1].from == alt.id and fx.created[1].target == base.id,
    "reinforcement must originate at safe rear base targeting front_base")
  assert(fx.ss.defense_timers[base.id] ~= nil, "defense_timers commits after redirect spawn")
end)

case("3c_spawn_defense_squad_defers_hostile_near_actor_and_allows_peaceful_friendly_r17", function()
  -- (a) Hostile single base <=70m from actor with no safe alt base -> defers with "actor nearby"
  local fx_h = make_full_env({ now = make_ctime(2022, 8, 28, 12, 0, 0, 0), actor_pos = make_vec(30, 0, 0) })
  local hostile_base = fx_h.mk_point(1, "bandit_base", "base", 0, "bandit", 1)
  local alt_attacked = fx_h.mk_point(2, "alt_attacked", "base", 400, "bandit", 1)
  local enemy_pt = fx_h.mk_point(3, "enemy_pt", "territory", 480, "army", 1)
  fx_h.mk_squad(enemy_pt, "army", 420, { target_id = alt_attacked.id }) -- only alt base is under attack

  fx_h.ss.spawn_defense_squad(hostile_base)
  assert(#fx_h.created == 0, "hostile base <=70m with no safe alt base must defer")
  assert(fx_h.ss.defense_timers[hostile_base.id] == nil, "must not consume defense_timers")
  local info = fx_h.ss.get_simulation_info(hostile_base)
  assert(info:find("st_gw_defense_wait_actor", 1, true), "PDA hint should report st_gw_defense_wait_actor, got: " .. info)

  -- (b) Peaceful friendly single base <=70m from actor with no alt base -> spawns immediately (R17_1)
  local fx_f = make_full_env({ now = make_ctime(2022, 8, 28, 12, 0, 0, 0), actor_pos = make_vec(30, 0, 0) })
  local friendly_base = fx_f.mk_point(1, "player_base", "base", 0, "csky", 1)
  fx_f.ss.spawn_defense_squad(friendly_base)
  assert(#fx_f.created == 1 and fx_f.created[1].from == friendly_base.id,
    "peaceful friendly single base <=70m must spawn defense (R17_1)")
  assert(fx_f.ss.defense_timers[friendly_base.id] ~= nil, "commits defense_timers")
end)

case("3d_peaceful_base_arena_and_offlevel_packed_defense_still_work", function()
  local fx = make_full_env({ now = make_ctime(2022, 8, 28, 12, 0, 0, 0), actor_pos = make_vec(500, 0, 0) })
  local peaceful = fx.mk_point(1, "peaceful", "base", 0, "csky", 1)
  local enemy_pt = fx.mk_point(2, "neighbor_bandit", "base", 55, "bandit", 1)
  fx.mk_squad(enemy_pt, "bandit", 50, { action = 1, smart_id = enemy_pt.id, target_id = enemy_pt.id })
  -- Unrelated distant fight at 140m
  local far_pt = fx.mk_point(3, "far_fight", "territory", 140, "army", 1)
  fx.mk_squad(far_pt, "army", 140, { fighting = true, action = 1, smart_id = far_pt.id, target_id = far_pt.id })

  fx.ss.spawn_defense_squad(peaceful)
  assert(#fx.created == 1 and fx.created[1].from == peaceful.id,
    "peaceful base with neighbor enemy garrison & distant 140m fight must still spawn defense")

  -- Arena mode on peaceful local base
  local fx_a = make_full_env({ now = make_ctime(2022, 8, 28, 12, 0, 0, 0), actor_pos = make_vec(500, 0, 0), arena = true })
  local arena_base = fx_a.mk_point(1, "arena_base", "base", 0, "csky", 1)
  fx_a.ss.spawn_defense_squad(arena_base)
  assert(#fx_a.created == 1, "arena mode peaceful local base must spawn defense")

  -- Off-level packed garrison defense
  local packed_count = 0
  fx.env.sim_garrison_pack.insert_meta_entry = function() packed_count = packed_count + 1; return true end
  local remote = fx.mk_point(4, "remote_base", "base", 0, "csky", 2)
  fx.ss.spawn_defense_squad(remote)
  assert(packed_count == 1 and fx.ss.defense_timers[remote.id] ~= nil,
    "off-level packed garrison defense must continue working")
end)

-- ============================================================================
-- 4. service_point_under_attack & check_npc false-pause fixes
-- ============================================================================

case("4a_adjacent_enemy_garrison_and_distant_fights_do_not_pause_services", function()
  local fx = make_full_env({ now = make_ctime(2022, 8, 28, 12, 0, 0, 0) })
  -- pri_shop_books at x=0, Bandit shelter directly behind it at x=45 (established bandit garrison at x=40)
  local shop = fx.mk_point(1, "pri_shop_books", "base", 0, "csky", 1, { 1, 1, 0, 0, 0 })
  local shelter = fx.mk_point(2, "pri_bandit_shelter", "base", 45, "bandit", 1)
  fx.mk_squad(shelter, "bandit", 40, { action = 1, smart_id = shelter.id, target_id = shelter.id })

  -- Unrelated faction fighting 140m away (and offline combat manager 100m away)
  local far_army = fx.mk_point(3, "far_army", "territory", 140, "army", 1)
  fx.mk_squad(far_army, "army", 140, { fighting = true, action = 1, smart_id = far_army.id, target_id = far_army.id })
  local far_stalker = fx.mk_point(4, "far_stalker", "territory", 100, "stalker", 1)
  fx.mk_squad(far_stalker, "stalker", 100, { online = false, sim_combat_manager = {}, action = 1, smart_id = far_stalker.id, target_id = far_stalker.id })

  -- Service squad of shop itself marked fighting (including _doctor and name()-fallback) must NOT falsely pause services
  fx.mk_squad(shop, "csky", 5, { fighting = true, unique = true, section = "csky_sim_squad_trader" })
  local doc_sq = fx.mk_squad(shop, "csky", 6, { fighting = true, section = "csky_sim_squad_doctor" })
  doc_sq.section_name = nil -- verify fallback to squad:name()

  fx.ss.check_npc(shop)
  assert(#fx.created == 1 and fx.created[1].section == "csky_sim_squad_mechanic",
    "missing mechanic must spawn despite neighbor garrison, distant fights, and fighting trader/doctor, got " .. #fx.created)
end)

case("4a2_named_combat_officer_still_pauses_service_respawn", function()
  local fx = make_full_env({ now = make_ctime(2022, 8, 28, 12, 0, 0, 0) })
  fx.env.sim_garrison_pack.is_named_single_section = function(sec)
    return sec == "csky_sim_squad_major_anvil"
  end
  local shop = fx.mk_point(1, "pri_shop_books", "base", 0, "csky", 1, { 1, 0, 0, 0, 0 })
  fx.mk_squad(shop, "csky", 10, {
    action = 1, smart_id = shop.id, target_id = shop.id,
    fighting = true, section = "csky_sim_squad_major_anvil",
  })

  fx.ss.check_npc(shop)
  assert(#fx.created == 0, "fighting named combat officer (is_named_single_section == true) must still pause service respawn")
end)

case("4b_real_attack_and_own_garrison_combat_pause_services_and_survive_reload", function()
  local fx = make_full_env({ now = make_ctime(2022, 8, 28, 12, 0, 0, 0) })
  local shop = fx.mk_point(1, "pri_shop_books", "base", 0, "csky", 1, { 1, 1, 0, 0, 0 })
  local g, g_npc = fx.mk_squad(shop, "csky", 10, { action = 1, smart_id = shop.id, target_id = shop.id, fighting = true })

  -- Own combat garrison fighting inside defense radius pauses services
  fx.ss.check_npc(shop)
  assert(#fx.created == 0, "own garrison actively in combat must pause service respawn")

  -- Threat stops -> 20s hysteresis holds pause briefly, then clears
  g_npc.fighting = false
  fx.set_tg(255000)
  fx.ss.check_npc(shop)
  assert(#fx.created == 0, "hysteresis holds pause for <20s")
  fx.set_tg(276000)
  fx.ss.check_npc(shop)
  assert(#fx.created == 2, "services resume after >=20s calm")

  -- Kill mechanic, start real attack, save & reload: must NOT bypass pause
  local mech = fx.created[1].squad
  fx.env.sim_squad.remove_squad(mech)
  local enemy_pt = fx.mk_point(2, "attacker_pt", "territory", 120, "bandit", 1)
  local atk = fx.mk_squad(enemy_pt, "bandit", 110, { target_id = shop.id })

  local m_data = {
    unique_check_timers = { ["1"] = { Y = 2022, M = 8, D = 28, h = 12, m = 0, s = 0, ms = 0 } },
    unique_check_next_update = { [1] = 10 },
  }
  fx.set_now(make_ctime(2022, 8, 27, 10, 0, 0, 0)) -- pre-load clock
  fx.ss.load_state(m_data)
  fx.set_now(make_ctime(2022, 8, 28, 12, 2, 0, 0)) -- loaded clock (2m elapsed)
  fx.ss.actor_on_first_update()
  fx.set_tg(290000) -- past 5s settle

  fx.ss.check_npc(shop)
  assert(#fx.created == 2, "reload during real attack must NOT bypass service respawn pause")
  assert(fx.ss.unique_check_timers[1]:timeToString() == "2022-08-28 12:00:00",
    "unique_check_timers preserved across reload during attack")

  -- Attacker withdraws -> mechanic respawns cleanly
  atk.position = make_vec(300, 0, 0)
  fx.set_tg(295000)
  fx.ss.check_npc(shop)
  assert(#fx.created == 2, "hysteresis holds after attacker withdrawal")
  fx.set_tg(316000)
  fx.ss.check_npc(shop)
  assert(#fx.created == 3, "missing mechanic respawns after calm hysteresis")
end)

print("ALL 1.0.4 RELOAD & SERVICE SPAWN TESTS PASSED (" .. passed .. " cases)")

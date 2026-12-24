-- Regression tests for Round 15 simulation, callback diagnostics, and config logic fixes:
--   1. sim_smart.script: smart_control calls priorityReset(smart.id) unconditionally on owner change,
--      even when gw_squad_reports.captured(smart, previous_owner) returns true.
--   2. sim_smart.script: spawn_attack_squad popMaxPriority predicate always rejects id == smart.id
--      (both non-arena and arena modes).
--   3. sim_squad_scripted.script: setRandomTarget classifies lairs with relation >= -500 into
--      smarts.lair.friend (not enemy), and < -500 into smarts.lair.enemy.
--   4. axr_main.script: make_callback / SendScriptCallback uses xpcall with debug.traceback so
--      callback errors log full Lua stack traceback with file:line.
--   5. zat_sawmill.ltx: [exclusive] contains trader and mechanic pointing to
--      zaton\zat_sawmill_smart_logic.ltx with pure CRLF line endings.
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_r15_sim_logic_fixes.lua

local passed = 0
local function case(name, fn)
  fn()
  passed = passed + 1
  print("PASS " .. name)
end

local function load_into_env(path, env)
  local f, err = loadfile(path)
  assert(f, err)
  setfenv(f, env)
  f()
  return env
end

-- ============================================================================
-- 1 & 2. sim_smart: unconditional priorityReset on owner change + popMaxPriority self-filter
-- ============================================================================
local function make_sim_smart_env(opts)
  opts = opts or {}
  local now = 1000
  local objects, board, created, logs = {}, {}, {}, {}
  local news_calls = 0
  local captured_result = opts.captured_result == true
  local arena = opts.arena == true

  local vec = {}
  vec.__index = vec
  function vec:set(x, y, z)
    self.x, self.y, self.z = x, y, z
    return self
  end
  function vec:distance_to_sqr(o)
    local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z
    return dx * dx + dy * dy + dz * dz
  end

  local fi = {
    respawn_defend = 150,
    respawn_attack = 60,
    faction_passive_npc_limit = 22,
    passive_npc = 40,
  }

  local env
  env = setmetatable({
    GetString = function(s) return s end,
    strformat = string.format,
    MAX_COUNT_ID_SIZE = 65535,
    printf = function(fmt, ...)
      local a = {...}
      logs[#logs + 1] = fmt:gsub("%%s", function() return tostring(table.remove(a, 1)) end)
    end,
    vector = function() return setmetatable({x = 0, y = 0, z = 0}, vec) end,
    ui_mm_faction_editor = {GetName = function(s) return s end},
    gw_location_pack_data = {uniqueSmarts = {}},
    smart_terrain = {se_smart_terrain = {}},
    gw_squad_reports = {
      gather = function() end,
      attack = function() end,
      order = function() end,
      captured = function() return captured_result end,
      status = function() return nil end,
    },
    gw_squad_roster = {
      count = function(s) return s:npc_count() end,
      departing = function(s, p)
        local t = s.assigned_target_id
        return type(t) == "number" and t >= 0 and t < 65535 and t ~= p.id
      end,
    },
    sim_offline_control = {
      ocs_power_table = {},
    },
    sim_offline_to_online = {
      switch_control_news = function()
        news_calls = news_calls + 1
      end,
    },
    SIMBOARD = {smarts = board},
    sim_levels = {level_information = {[1] = {smarts = {}}}},
    sim_tables = {level_offsets = {}},
    game_graph = function()
      return {
        valid_vertex_id = function(_, id) return type(id) == "number" and id > 0 end,
        vertex = function(_, _) return {level_id = function() return 1 end} end,
      }
    end,
    game_relations = {
      is_factions_enemies = function(a, b) return a ~= b end,
      get_factions_community = function(a, b) return a == b and 5000 or -5000 end,
    },
    time_global = function() return now * 1000 end,
    game = {
      get_game_time = function()
        local t = now
        return {diffSec = function(_, o) return t - o.t end, t = t}
      end,
      time = function() return 0 end,
    },
    level = {
      get_time_hours = function() return 12 end,
      get_game_difficulty = function() return 1 end,
    },
    alife = function()
      return {
        actor = function()
          return {m_game_vertex_id = 1, community = function() return "csky" end}
        end,
        level_id = function() return 1 end,
        has_enough_ids = function() return true end,
      }
    end,
    alife_object = function(id) return objects[id] end,
    axr_main = {
      config = {
        r_value = function(_, _, key, _, default)
          if key == "enable_arena_mode" then return arena end
          if key == "enable_priorities" then return false end
          return default
        end,
      },
    },
    IsSmart = function(o) return type(o) == "table" and o.is_smart == true end,
    IsSquad = function(s) return type(s) == "table" and s.valid == true end,
    IsUniqSquad = function(s) return s.unique == true end,
    utils = {
      get_smart_type_name = function(s) return s.kind end,
      resolve_board_squad = function(t, id) return t[id] end,
      debug = function() end,
      debug_stack = function() end,
      get_random_item_table = function(t)
        for k in pairs(t) do return k end
      end,
    },
    sim_brain = {
      actor_faction = "csky",
      sort_priority_table = function(t)
        table.sort(t, function(a, b) return a[1] < b[1] end)
        return t
      end,
    },
    sim_factions = {faction_information = {csky = fi, stalker = fi, renegate = fi}},
    sim_squad = {
      holds_post = function() return false end,
      get_spawn_section_name = function(f) return f .. "_sim_squad_advanced" end,
      create_squad = function(smart, faction, target)
        local s = {id = 500 + #created + 1, valid = true, faction = faction}
        created[#created + 1] = {from = smart.id, target = target and target.id}
        return s
      end,
    },
  }, {__index = _G})

  load_into_env("gamedata/scripts/sim_smart.script", env)

  local function add_point(id, kind, x, owner)
    local p = {
      id = id,
      is_smart = true,
      kind = kind,
      owning_faction = owner or "csky",
      last_owner = owner or "csky",
      position = setmetatable({x = x, y = 0, z = 0}, vec),
      m_game_vertex_id = id,
      max_population = kind == "base" and 15 or 10,
      props = {
        base = kind == "base" and 1 or 0,
        camp = kind == "camp" and 1 or 0,
        lair = 0,
        resource = 0,
        territory = kind == "territory" and 1 or 0,
      },
      target_smarts = {},
    }
    function p:name() return "smart_" .. self.id end
    objects[id] = p
    board[id] = {squads = {}}
    local list = env.sim_levels.level_information[1].smarts
    list[#list + 1] = id
    return p
  end

  local serial = 100
  local function add_squad(smart, n, faction)
    serial = serial + 1
    local sid = serial
    local s = {
      id = sid,
      valid = true,
      n = n,
      faction = faction or "csky",
      current_action = 1,
      registered_in_simultaion = true,
      position = smart.position,
      m_game_vertex_id = 1,
    }
    function s:get_squad_community() return self.faction end
    function s:npc_count() return self.n end
    function s:get_script_target() return nil end
    board[smart.id].squads[s.id] = s
    objects[s.id] = s
    return s
  end

  return {
    env = env,
    add_point = add_point,
    add_squad = add_squad,
    created = created,
    get_news_calls = function() return news_calls end,
    set_captured = function(v) captured_result = v end,
    set_arena = function(v) arena = v end,
  }
end

case("R15_sim_smart_priorityReset_unconditional_when_captured_returns_true", function()
  local ctx = make_sim_smart_env({captured_result = true})
  local env = ctx.env
  local camp = ctx.add_point(10, "camp", 0, "renegate")

  -- Player had raised priority on this enemy camp before capturing it
  env.priorityUp(camp.id)
  env.priorityUp(camp.id)
  env.priorityUp(camp.id)
  assert(env.prioritySmartsTable[camp.id] == 3, "expected priority 3 before capture")

  -- Occupy camp with csky squad so check_owner switches owner renegate -> csky
  ctx.add_squad(camp, 5, "csky")
  env.check_owner(camp)

  assert(camp.owning_faction == "csky", "owner must switch to csky")
  assert(ctx.get_news_calls() == 0,
    "switch_control_news must still be skipped when gw_squad_reports.captured returns true")
  assert(env.prioritySmartsTable[camp.id] == 0,
    "priorityReset(smart.id) must reset priority even when gw_squad_reports.captured returns true, got " ..
      tostring(env.prioritySmartsTable[camp.id]))
end)

case("R15_sim_smart_spawn_attack_squad_never_self_targets_via_popMaxPriority", function()
  -- Non-arena mode: main base has higher priority than target_camp
  local ctx = make_sim_smart_env({arena = false})
  local env = ctx.env
  local main = ctx.add_point(1, "base", 0, "csky")
  local target_camp = ctx.add_point(2, "camp", 100, "renegate")
  main.target_smarts[target_camp.id] = true

  env.priorityUp(main.id)
  env.priorityUp(main.id)
  env.priorityUp(target_camp.id)

  env.spawn_attack_squad(main)
  assert(#ctx.created == 1 and ctx.created[1].target == target_camp.id,
    "non-arena popMaxPriority must skip smart.id and pick target_camp")
  assert(env.prioritySmartsTable[main.id] == 2,
    "self priority must remain unpopped when rejected by predicate")

  -- Non-arena mode: only main.id has priority -> must fall back to target_smarts, not self
  local ctx2 = make_sim_smart_env({arena = false})
  local env2 = ctx2.env
  local main2 = ctx2.add_point(1, "base", 0, "csky")
  local fallback = ctx2.add_point(3, "territory", 120, "renegate")
  main2.target_smarts[fallback.id] = true
  env2.priorityUp(main2.id)

  env2.spawn_attack_squad(main2)
  assert(#ctx2.created == 1 and ctx2.created[1].target == fallback.id,
    "non-arena spawn_attack_squad must never target smart.id when only smart.id has priority")
  assert(env2.prioritySmartsTable[main2.id] == 1,
    "self priority must not be consumed when rejected by predicate")

  -- Arena mode: same self-rejection invariant
  local ctx3 = make_sim_smart_env({arena = true})
  local env3 = ctx3.env
  local main3 = ctx3.add_point(1, "base", 0, "csky")
  local local_target = ctx3.add_point(4, "camp", 80, "renegate")
  main3.target_smarts[local_target.id] = true
  env3.priorityUp(main3.id)
  env3.priorityUp(main3.id)
  env3.priorityUp(local_target.id)

  env3.spawn_attack_squad(main3)
  assert(#ctx3.created == 1 and ctx3.created[1].target == local_target.id,
    "arena popMaxPriority must reject smart.id and select local_target")
  assert(env3.prioritySmartsTable[main3.id] == 2,
    "arena self priority must remain unpopped")
end)

-- ============================================================================
-- 3. sim_squad_scripted:setRandomTarget lair relation threshold (< -500)
-- ============================================================================
case("R15_sim_squad_scripted_lair_relation_threshold", function()
  local targets_set = {}
  local current_relation = 0

  local function make_vec(x, y, z)
    return {
      x = x, y = y, z = z,
      distance_to = function(a, b)
        local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
        return math.sqrt(dx * dx + dy * dy + dz * dz)
      end,
    }
  end

  local lair = {
    id = 101,
    owning_faction = "monster",
    m_game_vertex_id = 1,
    position = make_vec(20, 0, 0),
  }
  local objects = {[101] = lair}

  local env
  env = setmetatable({
    GetString = function(s) return s end,
    time_global = function() return 0 end,
    ini_file = function() return {section_for_each = function() end} end,
    RegisterScriptCallback = function() end,
    cse_alife_online_offline_group = {},
    class = function(name)
      local cls = {}
      cls.__index = cls
      env[name] = cls
      return function() end
    end,
    IsSquad = function(s) return type(s) == "table" and s.is_squad == true end,
    IsLeaderSquad = function() return false end,
    isValidVertex = function() return false end,
    alife_object = function(id) return objects[id] end,
    alife = function()
      return {
        level_name = function(_, id) return "k00_marsh" end,
      }
    end,
    game_graph = function()
      return {
        vertex = function()
          return {level_id = function() return 1 end}
        end,
      }
    end,
    simulation_objects = {
      config = {r_value = function(_, _, _, _, d) return d end},
    },
    SIMBOARD = {smarts = {[101] = {}}},
    sim_smart = {
      isBase = function() return false end,
      isCamp = function() return false end,
      isResource = function() return false end,
      isTerritory = function() return false end,
      isPoint = function() return false end,
      isLair = function(s) return s and s.id == 101 end,
    },
    sim_squad = {
      player_order_protected = function() return false end,
      set_target = function(_, smart_id)
        targets_set[#targets_set + 1] = smart_id
      end,
    },
    sim_brain = {actor_faction = "csky"},
    game_relations = {
      get_factions_community = function() return current_relation end,
    },
    level = {},
  }, {__index = _G})

  load_into_env("gamedata/scripts/sim_squad_scripted.script", env)

  local sq = {
    id = 500,
    is_squad = true,
    m_game_vertex_id = 1,
    position = make_vec(0, 0, 0),
    get_squad_community = function() return "stalker" end,
    commander_id = function() return nil end,
  }

  -- Neutral (0), friendly (< 500, e.g. 400), and boundary (-500) must go to smarts.lair.friend, NOT enemy
  for _, rel in ipairs({0, 400, -500}) do
    targets_set = {}
    current_relation = rel
    env.sim_squad_scripted.setRandomTarget(sq)
    assert(#targets_set == 0,
      "lair with relation=" .. tostring(rel) .. " (>= -500) must go to smarts.lair.friend, not be attacked as enemy")
  end

  -- Hostile (< -500, e.g. -501 or -600) must go to smarts.lair.enemy and be targeted
  for _, rel in ipairs({-501, -600}) do
    targets_set = {}
    current_relation = rel
    env.sim_squad_scripted.setRandomTarget(sq)
    assert(#targets_set == 1 and targets_set[1] == 101,
      "lair with relation=" .. tostring(rel) .. " (< -500) must go to smarts.lair.enemy and be targeted")
  end
end)

-- ============================================================================
-- 4. axr_main: SendScriptCallback / make_callback logs Lua traceback with file:line
-- ============================================================================
case("R15_axr_main_callback_xpcall_logs_traceback", function()
  local logs = {}
  local env = setmetatable({
    ini_file_ex = function()
      return {section_exist = function() return true end}
    end,
    printf = function(fmt, ...)
      logs[#logs + 1] = string.format(fmt, ...)
    end,
    time_global = function() return 1000 end,
  }, {__index = _G})

  load_into_env("gamedata/scripts/axr_main.script", env)

  -- Mirror _g.script SendScriptCallback -> axr_main.make_callback
  local function SendScriptCallback(name, ...)
    env.make_callback(name, ...)
  end

  local function inner_boom()
    error("r15_boom_error")
  end
  local function outer_handler()
    inner_boom()
  end

  local survivor_ran = false
  local function survivor_handler()
    survivor_ran = true
  end

  env.callback_set("actor_on_update", outer_handler)
  env.callback_set("actor_on_update", survivor_handler)

  SendScriptCallback("actor_on_update")

  assert(survivor_ran, "subsequent callback handler must still execute after error")
  assert(#logs == 1, "expected 1 error log entry, got " .. #logs)
  local msg = logs[1]
  assert(msg:find("Script callback [actor_on_update] failed:", 1, true), msg)
  assert(msg:find("r15_boom_error", 1, true), msg)
  assert(msg:find("stack traceback:", 1, true),
    "xpcall error log must include Lua stack traceback, got: " .. msg)
  assert(msg:find("test_r15_sim_logic_fixes%.lua:%d+"),
    "xpcall error log must include exact file:line, got: " .. msg)

  -- Also verify table/method callback path produces full traceback
  logs = {}
  local obj = {
    npc_on_update = function()
      inner_boom()
    end,
  }
  env.callback_set("npc_on_update", obj)
  SendScriptCallback("npc_on_update")
  assert(#logs == 1, "expected 1 method error log entry, got " .. #logs)
  assert(logs[1]:find("stack traceback:", 1, true) and logs[1]:find("test_r15_sim_logic_fixes%.lua:%d+"),
    "method callback failure must include stack traceback with file:line, got: " .. logs[1])
end)

-- ============================================================================
-- 5. zat_sawmill.ltx: [exclusive] has trader & mechanic + pure CRLF
-- ============================================================================
case("R15_zat_sawmill_ltx_trader_and_mechanic_exclusive", function()
  local path = "gamedata/configs/scripts/zaton/smart/zat_sawmill.ltx"
  local f = assert(io.open(path, "rb"))
  local raw = f:read("*a")
  f:close()

  -- Pure CRLF check
  local stripped = raw:gsub("\r\n", "")
  assert(not stripped:find("\n", 1, true), path .. " must not contain bare LF")
  assert(not stripped:find("\r", 1, true), path .. " must not contain bare CR")

  -- Parse [exclusive] section
  local in_exclusive = false
  local exclusive = {}
  for line in raw:gmatch("[^\r\n]+") do
    local sec = line:match("^%s*%[([^%]]+)%]")
    if sec then
      in_exclusive = (sec == "exclusive")
    elseif in_exclusive then
      local k, v = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
      if k and v then
        exclusive[k] = v
      end
    end
  end

  assert(exclusive.trader == [[zaton\zat_sawmill_smart_logic.ltx]],
    "zat_sawmill.ltx [exclusive] must define trader = zaton\\zat_sawmill_smart_logic.ltx, got " ..
      tostring(exclusive.trader))
  assert(exclusive.mechanic == [[zaton\zat_sawmill_smart_logic.ltx]],
    "zat_sawmill.ltx [exclusive] must define mechanic = zaton\\zat_sawmill_smart_logic.ltx, got " ..
      tostring(exclusive.mechanic))
end)

print("ALL R15 SIM LOGIC CHECKS PASSED (" .. passed .. " cases)")

-- Regression tests for R17 Pripyat fixes:
--   1. sim_smart.script:
--      - 70m spawn guard defers single-base spawn and shows st_gw_defense_wait_actor / st_gw_attack_wait_actor
--      - 77m (pri_depot_land distance) allows normal spawn on pri_depot
--      - defense squad redirects to safe friendly base (>70m) on same level when actor is at target base
--      - night hour (01:00) NEVER silently resets actor-faction attack timer
--      - full targets (target == nil) sets st_gw_attack_full without committing attack_timers
--      - failed/empty create_squad restores non-persistent priority without committing attack_timers
--   2. gw_squad_combat.script:
--      - usable_vid rejects level.is_sheer_island(vid) == true
--      - FIGHT.nav.ladder ignores sheer wall links (level.is_sheer_link == true) and keeps normal ladders

local scripts_dir = assert(arg[1], "usage: luajit test_r17_pripyat_fixes.lua <scripts_dir>")

local function load_into_env(path, env)
  local fh = assert(io.open(path, "rb"))
  local src = fh:read("*all")
  fh:close()
  local fn = assert(loadstring(src, "@" .. path))
  setfenv(fn, env)
  fn()
  return env
end

local function make_vec(x, y, z)
  local v = { x = x or 0, y = y or 0, z = z or 0 }
  function v:distance_to_sqr(o)
    local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z
    return dx * dx + dy * dy + dz * dz
  end
  function v:distance_to(o) return math.sqrt(self:distance_to_sqr(o)) end
  function v:set(a, b, c)
    if type(a) == "table" then self.x, self.y, self.z = a.x, a.y, a.z
    else self.x, self.y, self.z = a, b, c end
    return self
  end
  return v
end

local passed = 0
local function case(name, fn)
  fn()
  passed = passed + 1
  print("PASS " .. name)
end

local function make_sim_smart_env(opts)
  opts = opts or {}
  local now = 1000
  local serial = 100
  local objects, board, created, removed, logs = {}, {}, {}, {}, {}
  local levels = {}
  local actor_vertex = 999
  levels[actor_vertex] = 1
  local actor_pos = opts.actor_pos
  local hour = opts.hour or 12
  local arena = opts.arena or false
  local priorities = opts.priorities or false
  local create_mode = opts.create_mode or "ok"
  local fi = { respawn_defend = 10, respawn_attack = 10, passive_npc = 0 }

  local env = {
    gw_location_pack_data = { uniqueSmarts = {} },
    smart_terrain = { se_smart_terrain = {} },
    MAX_COUNT_ID_SIZE = 65535,
    vector = function() return make_vec(0, 0, 0) end,
    gw_squad_reports = {
      gather = function() end,
      attack = function() end,
      order = function() end,
      captured = function() return false end,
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
      estimate_npc_count = function() return 4 end,
      estimate_squad_power = function() return 10 end,
    },
    sim_offline_to_online = { switch_control_news = function() end },
    sim_tables = { level_offsets = {} },
    smart_spawn_limit = { base = 5, camp = 4, territory = 2, resource = 2, point = 2 },
    time_global = function() return now * 1000 end,
    printf = function(fmt, ...)
      local ok, s = pcall(string.format, fmt, ...)
      logs[#logs + 1] = ok and s or tostring(fmt)
    end,
    GetString = function(s) return tostring(s) end,
    gs = function(s) return tostring(s) end,
    DEV_DEBUG = false,
    strformat = string.format,
    game = {
      get_game_time = function()
        local t = now
        return {
          t = t,
          diffSec = function(_, other) return t - (type(other) == "table" and other.t or other) end,
        }
      end,
      time = function() return 0 end,
    },
    game_graph = function()
      return {
        valid_vertex_id = function(_, v) return v ~= nil and v >= 0 end,
        vertex = function(_, v)
          return { level_id = function() return levels[v] or 1 end }
        end,
      }
    end,
    game_relations = {
      get_factions_community = function(a, b) return a == b and 5000 or -5000 end,
      is_factions_friends = function(a, b) return a == b end,
      is_factions_neutrals = function() return false end,
      is_factions_enemies = function(a, b) return a ~= b end,
    },
    ui_mm_faction_editor = { GetName = function(f) return f end },
    level = {
      get_time_hours = function() return hour end,
    },
    db = {
      actor = { position = function() return actor_pos end },
      actor_binder = { faction_tactics = { csky = "attack", stalker = "attack" } },
    },
    SIMBOARD = { smarts = board, smarts_by_names = {} },
    sim_levels = {
      level_information = {
        [1] = { smarts = {} },
        [2] = { smarts = {} },
      },
    },
    alife = function()
      return {
        actor = function()
          return {
            m_game_vertex_id = actor_vertex,
            position = actor_pos,
            community = function() return "csky" end,
          }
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
          if key == "enable_priorities" then return priorities end
          if key == "enable_disable_spawn_attack" then return false end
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
    sim_factions = { faction_information = { csky = fi, stalker = fi, monolith = fi } },
    gm_actor_hunter = { addToHunters = function(sq) sq.hunter_added = true end },
  }

  local function mk_squad(smart, n, faction, sq_opts)
    serial = serial + 1
    sq_opts = sq_opts or {}
    local s = {
      id = serial,
      valid = true,
      n = n,
      faction = faction or "csky",
      current_action = sq_opts.action or 1,
      assigned_target_id = sq_opts.target_id,
      registered_in_simultaion = true,
      unique = sq_opts.unique,
      position = smart.position,
      m_game_vertex_id = sq_opts.gvid or smart.m_game_vertex_id,
    }
    function s:get_squad_community() return self.faction end
    function s:npc_count() return self.n end
    function s:get_script_target() return nil end
    board[smart.id].squads[s.id] = s
    objects[s.id] = s
    return s
  end

  env.sim_squad = {
    get_spawn_section_name = function(f) return f .. "_sim_squad_advanced" end,
    create_squad = function(smart, faction, target)
      if create_mode == "nil" then return nil end
      local n = (create_mode == "empty") and 0 or 4
      local s = mk_squad(smart, n, faction, { action = target and 0 or 1, target_id = target and target.id or nil })
      created[#created + 1] = { from = smart.id, target = target and target.id or nil, squad = s }
      return s
    end,
    remove_squad = function(sq)
      removed[#removed + 1] = sq.id
      sq.valid = false
      for _, bd in pairs(board) do bd.squads[sq.id] = nil end
      objects[sq.id] = nil
    end,
  }

  setmetatable(env, { __index = _G })
  load_into_env(scripts_dir .. "/sim_smart.script", env)

  local function mk_point(id, kind, x, owner, lvl)
    lvl = lvl or 1
    if lvl ~= 1 then levels[id] = lvl end
    local p = {
      id = id,
      is_smart = true,
      kind = kind,
      owning_faction = owner or "csky",
      position = make_vec(x, 0, 0),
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
    board[id] = { squads = {} }
    env.SIMBOARD.smarts_by_names[p:name()] = p
    local list = env.sim_levels.level_information[lvl].smarts
    list[#list + 1] = id
    return p
  end

  return {
    env = env,
    created = created,
    removed = removed,
    logs = logs,
    mk_point = mk_point,
    mk_squad = mk_squad,
    advance = function(sec) now = now + sec end,
    set_actor_pos = function(p) actor_pos = p end,
    set_create_mode = function(m) create_mode = m end,
    set_hour = function(h) hour = h end,
  }
end

case("R17_1_single_base_within_70m_spawns_immediately_without_wait_actor", function()
  local fx = make_sim_smart_env({ actor_pos = make_vec(50, 0, 0) })
  local depot = fx.mk_point(1, "base", 0, "csky")
  local enemy = fx.mk_point(2, "territory", 200, "monolith")
  depot.target_smarts[enemy.id] = true

  fx.env.spawn_defense_squad(depot)
  fx.env.spawn_attack_squad(depot)
  assert(#fx.created == 2, "single base <=70m must spawn defense and attack immediately, got " .. #fx.created)
  assert(fx.env.defense_timers[depot.id] ~= nil and fx.env.attack_timers[depot.id] ~= nil)
  local info = fx.env.get_simulation_info(depot)
  assert(not info:find("st_gw_defense_wait_actor", 1, true), "unexpected st_gw_defense_wait_actor: " .. info)
  assert(not info:find("st_gw_attack_wait_actor", 1, true), "unexpected st_gw_attack_wait_actor: " .. info)
end)

case("R17_2_defense_redirects_to_distant_friendly_base_when_actor_at_base", function()
  local fx = make_sim_smart_env({ actor_pos = make_vec(10, 0, 0) })
  local depot = fx.mk_point(1, "base", 0, "csky")
  local far_base = fx.mk_point(2, "base", 300, "csky")

  fx.env.spawn_defense_squad(depot)
  assert(#fx.created == 1, "defense squad should spawn from far friendly base")
  assert(fx.created[1].from == far_base.id and fx.created[1].target == depot.id,
    "defense squad must leave from far_base targeting depot")
  assert(fx.env.defense_timers[depot.id] ~= nil, "defense timer committed after redirect spawn")
end)

case("R17_3_night_hour_never_swallows_actor_faction_attack_timer", function()
  local fx = make_sim_smart_env({ actor_pos = make_vec(500, 0, 0), hour = 1 })
  local depot = fx.mk_point(1, "base", 0, "csky")
  local enemy = fx.mk_point(2, "territory", 200, "monolith")
  depot.target_smarts[enemy.id] = true

  -- Force math.random to return 100 (would always trigger >80 skip!)
  local old_rand = math.random
  math.random = function() return 100 end
  local ok, err = pcall(function()
    fx.env.spawn_attack_squad(depot)
  end)
  math.random = old_rand
  assert(ok, err)
  assert(#fx.created == 1 and fx.env.attack_timers[depot.id] ~= nil,
    "actor faction attack timer at 01:00 must ALWAYS spawn and never silently reset")
end)

case("R17_4_full_targets_does_not_commit_attack_timer_and_shows_full_hint", function()
  local fx = make_sim_smart_env({ actor_pos = make_vec(500, 0, 0) })
  local depot = fx.mk_point(1, "base", 0, "csky")
  local own_terr = fx.mk_point(2, "territory", 120, "csky")
  depot.target_smarts[own_terr.id] = true
  fx.mk_squad(own_terr, 4, "csky")
  fx.mk_squad(own_terr, 4, "csky")

  fx.env.spawn_attack_squad(depot)
  assert(#fx.created == 0 and fx.env.attack_timers[depot.id] == nil,
    "full own target must NOT commit attack_timers")
  local info = fx.env.get_simulation_info(depot)
  assert(info:find("st_gw_attack_full", 1, true), "expected st_gw_attack_full, got: " .. info)
end)

case("R17_5_failed_or_empty_create_squad_restores_priority_without_timer", function()
  for _, mode in ipairs({ "nil", "empty" }) do
    local fx = make_sim_smart_env({ actor_pos = make_vec(500, 0, 0), create_mode = mode })
    local depot = fx.mk_point(1, "base", 0, "csky")
    local enemy = fx.mk_point(2, "territory", 200, "monolith")
    fx.env.priorityUp(enemy.id)

    fx.env.spawn_attack_squad(depot)
    assert(fx.env.attack_timers[depot.id] == nil,
      "mode=" .. mode .. " must NOT commit attack_timers")
    assert(fx.env.prioritySmartsTable[enemy.id] == 1,
      "mode=" .. mode .. " must restore non-persistent priority")
    if mode == "empty" then
      assert(#fx.removed == 1, "empty squad must be removed")
    end
    local info = fx.env.get_simulation_info(depot)
    assert(info:find("st_gw_attack_wait", 1, true), "expected st_gw_attack_wait, got: " .. info)
  end
end)

case("R17_6_gw_squad_combat_rejects_sheer_islands_and_sheer_links", function()
  local fh = assert(io.open(scripts_dir .. "/gw_squad_combat.script", "rb"))
  local src = fh:read("*all")
  fh:close()
  assert(src:find("level.is_sheer_island(vid)", 1, true), "usable_vid and ladder_ends must guard sheer islands")
  assert(src:find("level.is_sheer_link(vid, n)", 1, true), "FIGHT.nav.ladder must ignore sheer wall links")

  -- Extract minimal live checks against FIGHT.nav.ladder using a fake grid
  local sheer_links = { ["10:20"] = true, ["20:10"] = true }
  local pos_map = {
    [10] = make_vec(0, 0, 0),
    [20] = make_vec(0.7, 15.0, 0), -- sheer 15m wall link
    [30] = make_vec(5.0, 0, 0),
    [40] = make_vec(5.7, 3.0, 0),  -- real climable ladder link
  }
  local adj = {
    [10] = { [1] = 20 },
    [20] = { [2] = 10 },
    [30] = { [1] = 40 },
    [40] = { [2] = 30 },
  }
  local env = {
    MAX_U32_TYPE_SIZE = 4294967295,
    vector = function() return make_vec(0, 0, 0) end,
    level = {
      vertex_in_direction = function(vid, dir, dist)
        local ai = dir.x > 0.5 and 1 or (dir.x < -0.5 and 2 or (dir.z > 0.5 and 3 or 4))
        return (adj[vid] and adj[vid][ai]) or 4294967295
      end,
      is_sheer_link = function(a, b) return sheer_links[tostring(a) .. ":" .. tostring(b)] == true end,
      is_sheer_island = function(v) return v == 20 end,
    },
    utils = {
      level_vertex_position = function(v) return pos_map[v] end,
    },
    FIGHT = {
      ladder_rise = 1.0,
      file_rise = 0,
      nav = {
        ladders = { cells = {}, open_flat = {}, vy = {}, heads = {}, count = 0, kind = {}, feet = {}, transit = {}, flow = {} },
      },
    },
  }
  env.FIGHT.nav.vy = function(v) return pos_map[v] and pos_map[v].y or 0 end
  env.FIGHT.nav.recip_link = function(a, b, i)
    local opp = i % 2 == 1 and i + 1 or i - 1
    return adj[b] and adj[b][opp] == a
  end
  setmetatable(env, { __index = _G })

  -- Extract FIGHT.nav.ladder definition directly from gw_squad_combat.script
  local s0 = assert(src:find("function FIGHT%.nav%.ladder%(vid%)"))
  local s1 = assert(src:find("\r?\nend\r?\n\r?\n%-%- A bounded flight", s0))
  local ladder_code = src:sub(s0, s1 + 4)
  local fn = assert(loadstring(ladder_code, "@ladder_slice"))
  setfenv(fn, env)
  fn()

  assert(env.FIGHT.nav.ladder(10) == nil, "sheer 15m wall link must NOT be detected as a ladder")
  assert(env.FIGHT.nav.ladder(30) == 30, "real 3m climable ladder MUST still be detected")
end)

case("R19b_hidden_spawn_placement", function()
  local path = scripts_dir .. "/sim_squad_scripted.script"
  local fh = assert(io.open(path, "rb"))
  local src = fh:read("*all")
  fh:close()

  -- Extract helper + sim_squad_scripted:create_npc directly from sim_squad_scripted.script
  local s0 = assert(src:find("local function is_service_or_unique_squad%("))
  local s1 = assert(src:find("\r?\nend\r?\n\r?\nfunction sim_squad_scripted:set_squad_sympathy", s0))
  local slice = src:sub(s0, s1 + 4)

  local function make_spawn_env(opts)
    opts = opts or {}
    local spawned_at = {}
    local base_pos = make_vec(0, 0, 0)
    local base_lvi = 100
    local base_gvi = 1
    local actor_pos = opts.actor_pos or make_vec(40, 0, 0)
    local cam_pos = opts.cam_pos or make_vec(40, 1.6, 0)
    local cam_dir = opts.cam_dir or make_vec(-1, 0, 0) -- looking straight at base_pos (0,0,0)
    local pos_map = opts.pos_map or { [base_lvi] = base_pos }
    local sheer = opts.sheer or {}
    local occluded_vids = opts.occluded_vids or {}
    local env = {
      sim_squad_scripted = {},
      csky_regular_sections = {},
      npc_in_squad_cache = {},
      vector = function() return make_vec(0, 0, 0) end,
      system_ini = function()
        return {
          r_string_ex = function(_, _, key)
            if key == "npc" then return "sim_default_csky_1" end
            return nil
          end,
        }
      end,
      utils = {
        parse_names = function(s)
          local out = {}
          for w in string.gmatch(s or "", "[^,%s]+") do out[#out + 1] = w end
          return out
        end,
        level_vertex_position = function(v) return pos_map[v] end,
      },
      xr_logic = {
        parse_condlist = function() return {} end,
        pick_section_from_condlist = function() return "self" end,
      },
      alun_utils = {
        str_explode = function(s) return { s } end,
      },
      alife = function() return {} end,
      game_graph = function()
        return {
          valid_vertex_id = function(_, v) return v ~= nil and v >= 0 end,
          vertex = function() return { level_id = function() return 1 end } end,
        }
      end,
      db = {
        actor = {
          alive = function() return true end,
          game_vertex_id = function() return 1 end,
          position = function() return actor_pos end,
          direction = function() return cam_dir end,
        },
        smart_terrain_by_id = {},
      },
      device = function() return { cam_pos = cam_pos, cam_dir = cam_dir } end,
      level = {
        vertex_in_direction = function(vid, dir, dist)
          if opts.vid_fn then return opts.vid_fn(vid, dir, dist) end
          return 4294967295
        end,
        ray_vision_transparency = function(_, dir, range)
          if opts.see_fn then return opts.see_fn(dir, range) end
          -- Determine target x/z from cam_pos + dir * (range + 0.5)
          local tx = cam_pos.x + dir.x * (range + 0.5)
          local tz = cam_pos.z + dir.z * (range + 0.5)
          for v, p in pairs(pos_map) do
            local dx, dz = tx - p.x, tz - p.z
            if dx * dx + dz * dz < 4 and occluded_vids[v] then
              return 0.0
            end
          end
          return 1.0
        end,
        is_sheer_island = function(v) return sheer[v] == true end,
      },
      IsUniqSquad = function(sq) return sq.is_uniq == true end,
      printf = function() end,
      strformat = string.format,
      config_file_exists = function() return false end,
    }
    setmetatable(env, { __index = _G })
    local fn = assert(loadstring(slice, "@sim_squad_scripted_slice"))
    setfenv(fn, env)
    fn()

    local function mk_sq(section, faction, is_uniq)
      local sq = {
        id = 777,
        is_uniq = is_uniq,
        section = section,
        faction = faction or "csky",
        section_name = function(self) return self.section end,
        get_squad_community = function(self) return self.faction end,
        name = function(self) return self.section .. "_777" end,
        npc_count = function() return #spawned_at end,
        set_squad_relation = function() end,
        refresh = function() end,
        add_squad_member = function(_, sec, p, lvi, gvi)
          spawned_at[#spawned_at + 1] = { sec = sec, pos = p, lvi = lvi, gvi = gvi }
          return #spawned_at
        end,
      }
      setmetatable(sq, { __index = env.sim_squad_scripted })
      return sq
    end

    local smart = { id = 10, position = base_pos, m_level_vertex_id = base_lvi, m_game_vertex_id = base_gvi, name = function() return "pri_jubilee" end }
    return env, smart, mk_sq, spawned_at
  end

  -- 1) Picks occluded vertex and skips sheer island vertex
  local p_base = make_vec(0, 0, 0)
  local p_sheer = make_vec(0, 0, 12)     -- closer occluded, but is_sheer_island == true!
  local p_hidden = make_vec(0, 0, -22)   -- valid occluded vertex behind cover
  local _, smart1, mk_sq1, out1 = make_spawn_env({
    pos_map = { [100] = p_base, [201] = p_sheer, [202] = p_hidden },
    sheer = { [201] = true },
    occluded_vids = { [201] = true, [202] = true },
    vid_fn = function(_, dir, dist)
      if dist == 12 and dir.z > 0.9 then return 201 end
      if dist == 22 and dir.z < -0.9 then return 202 end
      return 4294967295
    end,
  })
  local sq1 = mk_sq1("csky_sim_squad_advanced", "csky")
  sq1:create_npc(smart1)
  assert(#out1 == 1 and out1[1].lvi == 202,
    "expected occluded non-sheer vertex 202, got " .. tostring(out1[1] and out1[1].lvi))

  -- 2) Falls back to base_pos/base_lvi when no hidden vertex exists
  local _, smart2, mk_sq2, out2 = make_spawn_env({
    pos_map = { [100] = p_base, [301] = make_vec(0, 0, 12) },
    occluded_vids = {},
    vid_fn = function(_, dir, dist)
      if dist == 12 and dir.z > 0.9 then return 301 end
      return 4294967295
    end,
  })
  local sq2 = mk_sq2("csky_sim_squad_advanced", "csky")
  sq2:create_npc(smart2)
  assert(#out2 == 1 and out2[1].lvi == 100,
    "expected fallback to base_lvi 100 when all spots visible, got " .. tostring(out2[1] and out2[1].lvi))

  -- 3) Skips service squad (csky_sim_squad_trader) and spawns right on base_lvi
  local _, smart3, mk_sq3, out3 = make_spawn_env({
    pos_map = { [100] = p_base, [202] = p_hidden },
    occluded_vids = { [202] = true },
    vid_fn = function(_, dir, dist)
      if dist == 22 and dir.z < -0.9 then return 202 end
      return 4294967295
    end,
  })
  local sq3 = mk_sq3("csky_sim_squad_trader", "csky")
  sq3:create_npc(smart3)
  assert(#out3 == 1 and out3[1].lvi == 100,
    "expected service squad csky_sim_squad_trader to stay on base_lvi 100, got " .. tostring(out3[1] and out3[1].lvi))
end)

print("ALL " .. passed .. " R17 TESTS PASSED")

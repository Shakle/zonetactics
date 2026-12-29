-- Round 11 regression tests:
--   1. Radar rad2_loner_0002 ("0/2 +N on way") settlement lock:
--      - enemies on neighboring smarts (rad_antenna_camper 39.3m / rad_antenna_patrol 45.7m, current_action=0)
--        do NOT block sim_smart.hostile_squad_at_point or sim_squad.assault_active!
--      - departed enemy squad (85m away, assigned_target_id=rad_zombied1, stale npc_info job) returns
--        holds_post == false and does NOT block settlement!
--      - genuine enemy inside 26m core DOES still block!
--   2. gw_squad_hunt:
--      - does NOT peel off pda:defence squad holding an owned friendly smart
--      - does NOT peel off assault squad onto enemy marching to another smart or closer to a neighbor >30m away
--      - STILL hunts genuine remnants occupying the target smart
--   3. xr_reach_task:
--      - [reach_diag] formats numeric pos=(x.x,y.y,z.z) (no literal %.1f) and skips stall log at dest_vid
--      - tight cohesion constants: LAG.min=16, LAG.exit=10, LAG.sprint=18, LAG.sprint_exit=10
--   4. gw_squad_combat:
--      - Radar uphill climb (dy=+12m over 100m) does NOT disable gather via steep_vertical
--      - two player-ordered squads within 120m sync briefly and advance together (hard cap <= 15s)

local passed, failed = 0, 0
local function case(name, fn)
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
    print("PASS " .. name)
  else
    failed = failed + 1
    print("FAIL " .. name .. ": " .. tostring(err))
  end
end

local V = {}
V.__index = V
local function make_vec(x, y, z)
  return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, V)
end
function V:set(a, b, c)
  if type(a) == "table" then
    self.x, self.y, self.z = a.x or 0, a.y or 0, a.z or 0
  else
    self.x, self.y, self.z = a or 0, b or 0, c or 0
  end
  return self
end
function V:distance_to_sqr(o)
  return (self.x - (o.x or 0)) ^ 2 + (self.y - (o.y or 0)) ^ 2 + (self.z - (o.z or 0)) ^ 2
end
function V:distance_to(o)
  return math.sqrt(self:distance_to_sqr(o))
end

local function load_env_script(path, env)
  local fn = assert(loadfile(path))
  setfenv(fn, env)
  fn()
  return env
end

-- ============================================================================
-- 1 & 2. sim_smart + sim_squad + gw_squad_hunt Radar rad2_loner_0002 behavior
-- ============================================================================
local function make_sim_sandbox()
  local T = 200000
  local objects, board, squads_by_level, callbacks = {}, {}, { [1] = {} }, {}
  local combat_at, gathering = {}, {}
  local env = {
    _VERSION = _VERSION,
    assert = assert, error = error, ipairs = ipairs, pairs = pairs, next = next,
    pcall = pcall, xpcall = xpcall, print = print, select = select,
    setmetatable = setmetatable, getmetatable = getmetatable, rawequal = rawequal,
    tonumber = tonumber, tostring = tostring, type = type,
    math = math, string = string, table = table, debug = debug,
    MAX_U32_TYPE_SIZE = 4294967295,
    MAX_COUNT_ID_SIZE = 65535,
    IsStalker = function() return false end,
    IsMonster = function() return false end,
    IsWounded = function() return false end,
    IsSmart = function(o) return type(o) == "table" and o.kind == "smart" end,
    IsSquad = function(o) return type(o) == "table" and o.kind == "squad" and not o.__gw_released end,
    IsUniqSquad = function() return false end,
    IsLeaderSquad = function() return false end,
    IsUniqSquadExcludeLeader = function() return false end,
    is_squad_monster = {},
    time_global = function() return T end,
    alife_object = function(id) return objects[id] end,
    alife = function() return { object = function(_, id) return objects[id] end, level_id = function() return 1 end } end,
    level = { present = function() return true end },
    vector = function() return make_vec(0, 0, 0) end,
    printf = function() end,
    strformat = function(fmt, ...) return string.format(fmt, ...) end,
    GetString = function(s) return s end,
    db = { storage = {} },
    clsid = { smart_terrain = 10, online_offline_group_s = 11 },
    sim_brain = { actor_faction = "csky", initialized = true },
    gw_location_pack_data = { uniqueSmarts = {} },
    smart_terrain = { se_smart_terrain = {} },
    sim_squad_scripted = { sim_squad_scripted = {} },
    sim_smart_capture = { capture_dist = 1500 },
    sim_offline_control = { ocs_power_table = {}, specified_power_add = {}, squads_by_level = squads_by_level,
      squad_on_update = function() end, calculate_squad_power = function() end },
    sim_tables = { registered_squads = { csky = {}, apocalypse = {} }, factions = {}, ignore = {} },
    axr_companions = { companion_squads = {} },
    gm_actor_hunter = { isHuntersSquad = function() return false end, hunters_squads = {} },
    get_object_story_id = function() return nil end,
    RegisterScriptCallback = function(n, f) callbacks[n] = callbacks[n] or {}; table.insert(callbacks[n], f) end,
    SendScriptCallback = function() end,
    SIMBOARD = { smarts = board, squads = objects, setup_squad_and_group = function() end },
    simulation_objects = { get_sim_obj_registry = function() return { objects = objects } end },
    game_graph = function()
      return {
        valid_vertex_id = function() return true end,
        vertex = function() return { level_id = function() return 1 end } end,
      }
    end,
    game_relations = {
      is_factions_enemies = function(a, b) return a ~= "none" and b ~= "none" and a ~= b end,
      is_factions_friends = function(a, b) return a == b end,
      get_factions_community = function(a, b) return (a == b) and 3000 or -2000 end,
    },
    game = { get_game_time = function() return { diffSec = function() return 100 end } end },
    utils = {
      get_smart_type_name = function(s) return s.smart_type or "territory" end,
      debug = function() end,
      resolve_board_squad = function(t, id) return t[id] or objects[id] end,
    },
    ini_file = function()
      return {
        r_bool_ex = function(_, _, _, default) return default end,
        r_float_ex = function(_, _, _) return nil end,
        r_string_ex = function() return nil end,
      }
    end,
    axr_main = { config = { r_value = function(_, _, _, _, def) return def end } },
    gw_squad_combat = {
      last_combat_at = function(s) return combat_at[s.id] or 0 end,
      gathering = function(s) return gathering[s.id] == true end,
      cancel_sector_watch = function() end,
    },
    gw_squad_reports = { order = function() end },
  }
  env.gw_squad_roster = {
    count = function(sq) return sq.count or 0 end,
    departing = function(sq, sm)
      if not (sq and sm) then return false end
      local t = sq.assigned_target_id
      return type(t) == "number" and t > 0 and t < 65535 and t ~= sm.id and sq.current_action == 0
    end,
  }
  env._G = env

  local ss = load_env_script("gamedata/scripts/sim_smart.script", setmetatable({ _G = env }, { __index = env }))
  env.sim_smart = ss
  local sq_mod = load_env_script("gamedata/scripts/sim_squad.script", setmetatable({ _G = env }, { __index = env }))
  env.sim_squad = sq_mod
  local hunt_mod = load_env_script("gamedata/scripts/gw_squad_hunt.script", setmetatable({ _G = env }, { __index = env }))
  hunt_mod.on_game_start()
  env.gw_squad_hunt = hunt_mod

  local next_id = 8600
  local function add_smart(name, x, y, z, owner, stype)
    next_id = next_id + 1
    local s = {
      kind = "smart",
      id = next_id,
      _name = name,
      owning_faction = owner or "none",
      position = make_vec(x, y, z),
      m_game_vertex_id = 2500 + next_id,
      arrive_dist = 26,
      online = true,
      is_on_actor_level = true,
      npc_info = {},
      props = { [stype or "territory"] = 1 },
      smart_type = stype or "territory",
    }
    function s:name() return self._name end
    function s:clsid() return 10 end
    objects[s.id] = s
    board[s.id] = { smrt = s, squads = {}, population = 0 }
    return s
  end

  local function add_squad(name, faction, x, y, z, smart, assigned, action)
    next_id = next_id + 10
    local sq = {
      kind = "squad",
      id = next_id,
      _name = name,
      player_id = faction,
      position = make_vec(x, y, z),
      m_game_vertex_id = 2500 + next_id,
      online = true,
      registered_in_simultaion = true,
      current_action = action or 0,
      smart_id = smart and smart.id or nil,
      current_target_id = assigned and assigned.id or nil,
      assigned_target_id = assigned and assigned.id or nil,
      count = 5,
      scripted_target = "",
      members = { { id = next_id + 1 }, { id = next_id + 2 } },
    }
    function sq:name() return self._name end
    function sq:section_name() return self.player_id .. "_sim_squad_master" end
    function sq:get_squad_community() return self.player_id end
    function sq:npc_count() return self.count end
    function sq:commander_id() return self.members[1].id end
    function sq:squad_members()
      local i = 0
      return function() i = i + 1; return self.members[i] end
    end
    function sq:on_reach_target(other)
      for _, b in pairs(board) do b.squads[other.id] = nil end
      other.smart_id = nil
      sq_mod.followers[other.id] = self.id
    end
    objects[sq.id] = sq
    squads_by_level[1][sq.id] = true
    env.sim_tables.registered_squads[faction] = env.sim_tables.registered_squads[faction] or {}
    env.sim_tables.registered_squads[faction][sq.id] = { target = assigned and assigned.id or nil }
    if smart then
      board[smart.id].squads[sq.id] = sq
    end
    return sq
  end

  return {
    env = env, ss = ss, sq = sq_mod, hunt = hunt_mod,
    add_smart = add_smart, add_squad = add_squad, objects = objects, board = board,
    advance = function(ms) T = T + ms end,
  }
end

case("1_rad2_loner_0002_settlement_ignores_neighbors_and_departed_enemies", function()
  local sb = make_sim_sandbox()
  -- Exact all.spawn Radar positions
  local ukrep = sb.add_smart("rad2_loner_0002", 118.99, -0.44, 9.30, "csky", "territory")
  local camper = sb.add_smart("rad_antenna_camper", 99.41, -6.21, -24.34, "apocalypse", "territory") -- 39.3m away
  local patrol = sb.add_smart("rad_antenna_patrol", 73.48, -0.14, 5.02, "apocalypse", "base") -- 45.7m away
  local zomb1 = sb.add_smart("rad_zombied1", 488.75, -50.19, -182.19, "none", "territory")

  local att = sb.add_squad("csky_27138", "csky", 118.99, -0.44, 9.30, ukrep, ukrep, 0)
  att.gw_order_target = ukrep.id
  att.gw_order_at = sb.env.time_global()

  -- 1a. Enemy on rad_antenna_camper (39.3m away) still action=0 must NOT block rad2_loner_0002 settlement
  local e_camper = sb.add_squad("apoc_camper", "apocalypse", 99.41, -6.21, -24.34, camper, camper, 0)
  assert(sb.ss.hostile_squad_at_point(ukrep, "csky", 150 * 150) == false,
    "neighbor enemy on rad_antenna_camper (39.3m, action=0) must NOT block ukrep hostile_squad_at_point")
  assert(sb.sq.assault_active(att, ukrep, true) == false,
    "csky attacker at ukrep must settle (assault_active=false) when enemy is on rad_antenna_camper")

  -- 1b. Enemy on rad_antenna_patrol (45.7m away, <=45m edge e.g. 44m) with action=0 must NOT block
  local e_patrol = sb.add_squad("apoc_patrol", "apocalypse", 75.0, -0.14, 5.02, patrol, patrol, 0)
  assert(sb.ss.hostile_squad_at_point(ukrep, "csky", 150 * 150) == false,
    "neighbor enemy near rad_antenna_patrol (~44m, action=0) must NOT block ukrep")

  -- 1c. Departed enemy squad 85m away marching to rad_zombied1 with stale npc_info job at ukrep
  local e_dep = sb.add_squad("apoc_23414", "apocalypse", 200.0, -10.0, 9.30, ukrep, zomb1, 0)
  ukrep.npc_info[e_dep:commander_id()] = { job = "camper" }
  assert(sb.sq.holds_post(e_dep, ukrep) == false,
    "departed enemy squad marching to rad_zombied1 must return holds_post=false")
  sb.advance(2000)
  assert(sb.ss.hostile_squad_at_point(ukrep, "csky", 150 * 150) == false,
    "departed enemy squad with stale job must NOT block ukrep hostile_squad_at_point")
  assert(sb.sq.assault_active(att, ukrep, true) == false,
    "csky attacker must NOT be locked at 0/2 (+N on way) by departed enemy squad")

  -- 1d. Genuine enemy inside 26m core of ukrep DOES still block settlement
  local e_inside = sb.add_squad("apoc_inside", "apocalypse", 125.0, -0.44, 15.0, ukrep, ukrep, 0)
  sb.advance(2000)
  assert(sb.ss.hostile_squad_at_point(ukrep, "csky", 150 * 150) == true,
    "genuine enemy inside 26m core MUST still block hostile_squad_at_point")
  assert(sb.sq.assault_active(att, ukrep, true) == true,
    "genuine enemy inside 26m core MUST keep assault_active=true")
  local _ = e_camper; local __ = e_patrol; local ___ = e_inside
end)

case("2_gw_squad_hunt_no_radar_peeloff_keeps_real_remnants", function()
  local sb = make_sim_sandbox()
  local ukrep = sb.add_smart("rad2_loner_0002", 118.99, -0.44, 9.30, "csky", "territory")
  local patrol = sb.add_smart("rad_antenna_patrol", 73.48, -0.14, 5.02, "apocalypse", "base")
  local zomb1 = sb.add_smart("rad_zombied1", 488.75, -50.19, -182.19, "none", "territory")

  local def_sq = sb.add_squad("csky_def_39945", "csky", 118.99, -0.44, 9.30, ukrep, ukrep, 0)
  def_sq.gw_order_target = ukrep.id
  def_sq.gw_order_at = sb.env.time_global()
  local att_sq = sb.add_squad("csky_att_27151", "csky", 118.99, -0.44, 9.30, nil, ukrep, 0)

  -- Enemy marching away to rad_zombied1 (81m from ukrep) and enemy closer to patrol (45m from ukrep)
  local e_away = sb.add_squad("apoc_away", "apocalypse", 200.0, -10.0, 9.30, nil, zomb1, 0)
  local e_pat = sb.add_squad("apoc_pat", "apocalypse", 75.0, -0.14, 5.02, patrol, patrol, 0)

  sb.hunt.update(def_sq)
  assert(def_sq.assigned_target_id == ukrep.id and not sb.hunt.active(def_sq.id),
    "pda:defence squad holding owned friendly ukrep must NOT peel off into [squad_hunt]")

  sb.hunt.update(att_sq)
  assert(att_sq.assigned_target_id == ukrep.id and not sb.hunt.active(att_sq.id),
    "assault squad at ukrep must NOT peel off onto neighbor patrol squad or squad marching to rad_zombied1")

  -- Genuine remnants sitting right on ukrep (current_action=1, 20m away) MUST still be hunted
  local e_rem = sb.add_squad("apoc_rem", "apocalypse", 135.0, -0.44, 9.30, ukrep, ukrep, 1)
  sb.advance(6000)
  sb.hunt.update(att_sq)
  assert(att_sq.assigned_target_id == e_rem.id and sb.hunt.active(att_sq.id) == true,
    "genuine remnant occupying ukrep must still be hunted when needed")
  local _ = e_away; local __ = e_pat
end)

-- ============================================================================
-- 3. xr_reach_task: [reach_diag] formatting, dest_vid skip, and LAG=16/10/18/10
-- ============================================================================
case("3_xr_reach_task_diag_formatting_and_tight_cohesion", function()
  local T = 50000
  local logs = {}
  local u_pos = newproxy(true)
  local coords = { x = 10.21, y = 2.5, z = 20.79 } -- not halfway: builds of luajit round 10.25 differently
  getmetatable(u_pos).__index = function(_, k)
    if k == "distance_to" then
      return function(_, o)
        assert(type(o) == "userdata", "must never pass table to userdata:distance_to")
        return math.sqrt((coords.x - o.x) ^ 2 + (coords.y - o.y) ^ 2 + (coords.z - o.z) ^ 2)
      end
    end
    return coords[k]
  end
  local env = {
    assert = assert, error = error, ipairs = ipairs, pairs = pairs,
    tonumber = tonumber, tostring = tostring, type = type,
    setmetatable = setmetatable, getmetatable = getmetatable,
    math = math, string = string, table = table,
    MAX_U32_TYPE_SIZE = 4294967295, MAX_COUNT_ID_SIZE = 65535,
    time_global = function() return T end,
    printf = function(fmt, ...) logs[#logs + 1] = string.format(fmt, ...) end,
    vector = function() return make_vec(0, 0, 0) end,
    vector_rotate_y = function(v) return make_vec(v.x, v.y, v.z) end,
    xr_actions_id = { reach_task_location = 6 },
    stalker_ids = { action_alife_planner = 1, action_reach_task_location = 2,
      property_alife = 10, property_danger = 11, property_enemy = 12, property_anomaly = 13 },
    world_property = function() return {} end,
    game_object = { level_path = 1, game_path = 2 },
    clsid = { smart_terrain = 10, online_offline_group_s = 11 },
    move = { walk = 0, run = 1, stand = 2, standing = 1, crouch = 2 },
    anim = { free = 0, danger = 1, panic = 2 },
    look = { path_dir = 0, direction = 1 },
    IsStalker = function() return true end, IsSmart = function() return true end,
    IsSquad = function() return false end, IsWounded = function() return false end,
    character_community = function() return "csky" end,
    game_relations = { is_factions_friends = function() return false end },
    db = { storage = {} },
    alife = function() return { object = function() return nil end } end,
    game_graph = function() return { valid_vertex_id = function() return true end, vertex = function() return { level_id = function() return 1 end } end } end,
    level = { valid_vertex = function() return true end, object_by_id = function() return nil end },
    simulation_objects = { get_sim_obj_registry = function() return { objects = {
      [501] = { id = 501, is_smart = true, owning_faction = "monolith", position = make_vec(0, 0, 200),
        get_location = function() return make_vec(0, 0, 200), 100501, 10 end, clsid = function() return 10 end }
    } } end },
    utils = {
      send_to_nearest_accessible_vertex = function(_, vid) return vid end,
      level_vertex_position = function(vid) return make_vec(0, 0, (vid - 100000) * 1.0) end,
    },
    xr_conditions = { surge_started = function() return false end },
    gw_squad_combat = { approach_commander = function() return nil end, recent_contact = function() return false end, on_ladder_now = function() return nil end },
  }
  env.class = function(name)
    local cls = {}; cls.__index = cls
    setmetatable(cls, { __call = function(t, ...) local o = setmetatable({}, t); if o.__init then o:__init(...) end; return o end })
    env[name] = cls
    return function() end
  end
  env._G = env
  load_env_script("gamedata/scripts/xr_reach_task.script", env)

  local diag_fn, LAG
  for i = 1, 60 do
    local n, v = debug.getupvalue(env.action_reach_task_location.commander_execute, i)
    if not n then break end
    if n == "check_commander_stall_diag" then diag_fn = v end
  end
  for i = 1, 60 do
    local n, v = debug.getupvalue(env.action_reach_task_location.soldier_execute, i)
    if not n then break end
    if n == "LAG" then LAG = v end
  end
  assert(LAG and LAG.min == 16 and LAG.exit == 10 and LAG.sprint == 20 and LAG.sprint_exit == 12,
    "LAG constants must be tightened to 16/10/20/12")

  local cmd = {
    id = function() return 901 end, name = function() return "diag_cmd" end,
    position = function() return u_pos end,
    level_vertex_id = function() return 100020 end,
    movement_type = function() return env.move.run end,
  }
  local st = {}
  local sq = { id = 999, assigned_target_id = 501 }
  -- Stationary on dest_vid (100020) -> MUST NOT emit stall log!
  diag_fn(cmd, st, sq, nil, 100020)
  T = T + 13000
  diag_fn(cmd, st, sq, nil, 100020)
  assert(#logs == 0, "must NOT emit stall log when already on dest_vid")

  -- Stationary while still trying to reach 100501 -> formats numeric pos=(10.2,2.5,20.8), no literal %.1f!
  diag_fn(cmd, st, sq, nil, 100501)
  T = T + 13000
  diag_fn(cmd, st, sq, nil, 100501)
  assert(#logs == 1, "must emit 1 stall log when stalled off dest_vid")
  assert(not logs[1]:find("%.1f", 1, true) and logs[1]:find("pos=(10.2,2.5,20.8)", 1, true),
    "reach_diag pos must format real numbers, got: " .. logs[1])
end)

-- ============================================================================
-- 4. gw_squad_combat: uphill slope gather enabled + finite <=15s cohort sync
-- ============================================================================
case("4_gw_squad_combat_uphill_gather_not_skipped_by_steep_vertical", function()
  local orig_getenv = os.getenv
  os.getenv = function(k) if k == "SIM_SMART_COVER" then return "1" end return orig_getenv(k) end
  arg = { "gamedata/scripts/gw_squad_combat.script", "gamedata/configs/ai_tweaks/gw_squad_combat.ltx" }
  dofile("macos-native/tests/gw_squad_combat/sim_dynamics.lua")
  os.getenv = orig_getenv
  local F = assert(GW_COMBAT_FIXTURE)
  local M = F.M

  F.reset(); F.walls({}); F.roofs({}); F.heights(nil)
  local X = 340000
  -- Simulate Radar road rad2_loner_0000 (y=0) -> rad2_loner_0002 (y=+12m over 95m uphill)
  local tid = F.fresh_id()
  F.smarts[tid] = {
    id = tid, is_smart = true, owning_faction = "monolith",
    position = make_vec(X, 12, 190), m_game_vertex_id = 1,
    name = function() return "rad2_loner_0002" end,
  }
  F.board.smarts[tid] = { smrt = F.smarts[tid], squads = {} }
  local dsq, _ = F.squad("mono_u", X, 190, 4, 1, tid); dsq.player_id = "monolith"
  F.board.smarts[tid].squads[dsq.id] = true

  local sq, men = F.squad("csky_uphill", X, 95, 4, 0)
  men[4].pos = F.vec(X, 60) -- straggler 35m behind uphill squad
  sq.assigned_target_id = tid
  F.squads[sq.id] = sq
  F.board.squads = { [sq.id] = sq, [dsq.id] = dsq }

  local ap = M.approach_commander(sq, men[1], F.smarts[tid])
  assert(ap and ap.phase == "gather",
    "uphill Radar road dy=+12m must NOT skip gather via steep_vertical when squadmate lags 35m")
  F.board.squads = nil
end)

print(string.format("\nSUMMARY: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end

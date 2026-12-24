-- Regression tests for Round 7:
--   1. xr_reach_task: march_lag fighting tail (no 60s timeout, stand when alone or behind > near,
--      preserve {4,60}="walk", honor stand/walk under allies_fighting & evade, nil-safe mocks)
--   2. xr_reach_task: running_in_place 4500ms threshold for move.walk / move.crouch creep
--   3. xr_reach_task, xr_cover, move_mgr, xr_animpoint, xr_patrol: honor 3rd return `blocked` from nav_ladder_pass
--   4. xr_cover: elevated watchtower nav_near_ladder_exit does NOT evict off platform onto ground
--   5. sim_squad: squad_control calls restore_player_order immediately (even when __lock == true)
--   6. state_mgr: preserves last_fire_target_id / last_fire_cleared_at across <400ms non-fire flicker
--   7. Pure CRLF (lf_only=0, cr_only=0), Lua compile, and OX+2 <= 198/200 on all 7 modified scripts
--
-- Usage: luajit macos-native/tests/gw_squad_combat/test_r7_march_and_blocked_ladder.lua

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
function V:sub(a, b)
  if b then
    self.x, self.y, self.z = (a.x or 0) - (b.x or 0), (a.y or 0) - (b.y or 0), (a.z or 0) - (b.z or 0)
  else
    self.x, self.y, self.z = self.x - (a.x or 0), self.y - (a.y or 0), self.z - (a.z or 0)
  end
  return self
end
function V:magnitude()
  return math.sqrt(self.x * self.x + self.y * self.y + self.z * self.z)
end
function V:normalize()
  local m = self:magnitude()
  if m > 0 then self.x, self.y, self.z = self.x / m, self.y / m, self.z / m end
  return self
end
function V:distance_to_sqr(o)
  return (self.x - (o.x or 0)) ^ 2 + (self.y - (o.y or 0)) ^ 2 + (self.z - (o.z or 0)) ^ 2
end
function V:distance_to(o)
  return math.sqrt(self:distance_to_sqr(o))
end

local function make_env(extra)
  local env = {}
  env._G = env
  setmetatable(env, { __index = _G })
  env.vector = function() return make_vec(0, 0, 0) end
  env.vector_rotate_y = function(v) return make_vec(v.x, v.y, v.z) end
  env.vector_cross = function() return make_vec(0, 1, 0) end
  env.yaw_degree = function() return 0 end
  env.printf = function() end
  env.MAX_U32_TYPE_SIZE = 4294967295
  env.MAX_COUNT_ID_SIZE = 65535
  env.class = function(name)
    local cls = {}
    cls.__index = cls
    setmetatable(cls, {
      __call = function(t, ...)
        local obj = setmetatable({}, t)
        if obj.__init then obj:__init(...) end
        return obj
      end,
    })
    env[name] = cls
    return function(parent)
      if parent then
        setmetatable(cls, {
          __index = parent,
          __call = function(t, ...)
            local obj = setmetatable({}, t)
            if obj.__init then obj:__init(...) end
            return obj
          end,
        })
      end
    end
  end
  env.super = function() end
  env.property_evaluator = {}
  env.action_base = { initialize = function() end, execute = function() end, finalize = function() end }
  if extra then
    for k, v in pairs(extra) do env[k] = v end
  end
  return env
end

local function load_in_env(path, env)
  local chunk, err = loadfile(path)
  assert(chunk, "loadfile failed for " .. path .. ": " .. tostring(err))
  setfenv(chunk, env)
  chunk()
  return env
end

local function find_upvalue(fn, target)
  for i = 1, 80 do
    local n, v = debug.getupvalue(fn, i)
    if not n then break end
    if n == target then return v end
  end
  return nil
end

--==================================================================================================
-- 1. xr_reach_task: march_lag fighting tail, stand/walk modes, evade & allies_fighting honoring
--==================================================================================================
case("1_xr_reach_task_march_lag_fighting_tail_and_commander_honoring", function()
  local T = 100000
  local fighting_ids = {}
  local ladder_ids = {}
  local cur_approach = nil
  local cur_evade = nil
  local recent_c = false
  local db_tbl = { storage = {} }

  local lpos = {}
  for z = 0, 1000 do
    lpos[100000 + z] = make_vec(0, 0, z)
  end

  local target = {
    smart = true, owning_faction = "bandit", id = 11,
    clsid = function() return 1 end,
    position = make_vec(0, 0, 1000),
    get_location = function() return make_vec(0, 0, 1000), 101000, 9 end,
  }

  local env = make_env({
    time_global = function() return T end,
    move = { walk = 1, run = 2, stand = 0, standing = 3, crouch = 4 },
    anim = { free = 1, danger = 2, panic = 3 },
    look = { path_dir = 1, direction = 2 },
    game_object = { game_path = 1, level_path = 2 },
    clsid = { smart_terrain = 1, online_offline_group_s = 2 },
    db = db_tbl,
    IsWounded = function() return false end,
    IsSmart = function(o) return o and o.smart == true end,
    character_community = function() return "csky" end,
    get_object_squad = function(n) return n._sq end,
    game_relations = { is_factions_friends = function(a, b) return a == b end },
    xr_conditions = { surge_started = function() return false end },
    alife_object = function() return nil end,
    game_graph = function()
      return { valid_vertex_id = function() return true end, vertex = function() return { level_id = function() return 1 end } end }
    end,
    level = {
      valid_vertex = function() return true end,
      vertex_in_direction = function(v) return v end,
    },
    utils = {
      send_to_nearest_accessible_vertex = function(_, v) return v end,
      level_vertex_position = function(v) return lpos[v] or make_vec(0, 0, 0) end,
      vector_cmp = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end,
    },
    simulation_objects = { get_sim_obj_registry = function() return { objects = { [11] = target } } end },
    gw_squad_combat = {
      combat_active = function() return false end,
      recent_contact = function() return recent_c end,
      approach_commander = function() return cur_approach end,
      approach_slot = function() return nil end,
      fighting_now = function(n) return fighting_ids[n:id()] == true end,
      on_ladder_now = function(n) return ladder_ids[n:id()] end,
      march_evade_info = function() return cur_evade end,
    },
  })
  load_in_env("gamedata/scripts/xr_reach_task.script", env)

  local function mk_npc(id, z)
    local n = {
      _id = id, pos = make_vec(0, 0, z), speed = env.move.run,
      body = env.move.standing, mental = env.anim.free, _be = nil,
    }
    function n:id() return self._id end
    function n:alive() return true end
    function n:position() return make_vec(self.pos.x, self.pos.y, self.pos.z) end
    function n:direction() return make_vec(0, 0, 1) end
    function n:level_vertex_id() return 100000 + math.floor(self.pos.z + 0.5) end
    function n:location_on_path() return self:level_vertex_id() end
    function n:game_vertex_id() return 9 end
    function n:is_talking() return false end
    function n:accessible() return true end
    function n:is_body_turning() return false end
    function n:best_enemy() return self._be end
    function n:set_sight() end
    function n:set_path_type() end
    function n:set_dest_game_vertex_id() end
    function n:set_desired_position() end
    function n:set_desired_direction() end
    function n:set_body_state(x) self.body = x end
    function n:set_movement_type(x) self.speed = x end
    function n:set_mental_state(x) self.mental = x end
    function n:movement_type() return self.speed end
    function n:body_state() return self.body end
    function n:mental_state() return self.mental end
    db_tbl.storage[id] = { object = n }
    return n
  end

  local serial = 100
  local function mk_squad(z, behind)
    serial = serial + 10
    local men = { mk_npc(serial + 1, z) }
    for i, g in ipairs(behind) do
      men[i + 1] = mk_npc(serial + 1 + i, z - g)
    end
    local sq = { id = serial, player_id = "csky", assigned_target_id = 11 }
    function sq:commander_id() return men[1]:id() end
    function sq:squad_members()
      local i = 0
      return function() i = i + 1; return men[i] and { id = men[i]:id() } end
    end
    return sq, men
  end

  local function lead(sq, cmd)
    setmetatable({ object = cmd, st = {} }, { __index = env.action_reach_task_location }):commander_execute(sq)
  end

  -- (a) {4, 60} with 1 near + 1 behind fighting_now: mode is "walk", never times out to ignore_until over 75s!
  local sq1, m1 = mk_squad(500, { 4, 60 })
  fighting_ids[m1[3]:id()] = true
  for _ = 1, 30 do
    T = T + 2500
    lead(sq1, m1[1])
    assert(m1[1].speed == env.move.walk, "1a {4,60} fighting tail must keep walk past 60s timeout, got " .. tostring(m1[1].speed))
  end

  -- (b) behind_count > near_count (1 near + 2 behind, 1 fighting via best_enemy): R10 march_lag caps slowdown at "walk" (never freezes to stand!)
  T = T + 10000
  local sq2, m2 = mk_squad(500, { 4, 55, 70 })
  m2[4]._be = { id = function() return 9999 end }
  cur_approach = { phase = "advance", crouch = false, dir = make_vec(0, 0, 1), allies_fighting = true }
  lead(sq2, m2[1])
  assert(m2[1].speed == env.move.walk, "1b behind>near fighting tail must force walk (never stand) even when allies_fighting=true")

  -- (c) Commander on ladder (lad_c) keeps move.walk as well
  T = T + 2500
  ladder_ids[m2[1]:id()] = 777
  lead(sq2, m2[1])
  assert(m2[1].speed == env.move.walk, "1c commander on ladder keeps walk when fighting tail lags")
  ladder_ids[m2[1]:id()] = nil

  -- (d) Normal march with evade active: fighting tail (via evade.has_fighting_tail or fighting_now) slows to walk
  cur_approach = nil
  cur_evade = { strong = false, has_fighting_tail = true }
  T = T + 10000
  local sq3, m3 = mk_squad(500, { 4, 60 })
  fighting_ids[m3[3]:id()] = true
  lead(sq3, m3[1])
  assert(m3[1].speed == env.move.walk, "1d normal march with evade + fighting tail must slow to walk")

  -- alone fighting tail during evade -> move.walk (no stand deadlock)
  T = T + 10000
  local sq4, m4 = mk_squad(500, { 65 })
  fighting_ids[m4[2]:id()] = true
  lead(sq4, m4[1])
  assert(m4[1].speed == env.move.walk, "1d normal march with evade + alone fighting tail slows to walk")

  -- Nil-safe mock: gw_squad_combat without fighting_now / on_ladder_now / march_evade_info
  cur_evade = nil
  env.gw_squad_combat = {
    combat_active = function() return false end,
    recent_contact = function() return false end,
    approach_commander = function() return nil end,
    approach_slot = function() return nil end,
  }
  T = T + 10000
  local sq5, m5 = mk_squad(500, { 60 })
  m5[2]._be = { id = function() return 8888 end }
  lead(sq5, m5[1])
  assert(m5[1].speed == env.move.walk, "1e nil-safe fallback using mate:best_enemy() must slow to walk")
end)

--==================================================================================================
-- 2. xr_reach_task: running_in_place removed in R10; check_commander_stall_diag emits diagnostic at >=12s
--==================================================================================================
case("2_xr_reach_task_stall_diag_replaces_running_in_place", function()
  local T = 50000
  local diag_logs = {}
  local env = make_env({
    time_global = function() return T end,
    printf = function(fmt, ...) diag_logs[#diag_logs + 1] = string.format(fmt, ...) end,
    move = { walk = 1, run = 2, stand = 0, standing = 3, crouch = 4 },
    anim = { free = 1, danger = 2, panic = 3 },
    look = { path_dir = 1, direction = 2 },
    game_object = { game_path = 1, level_path = 2 },
    clsid = { smart_terrain = 1, online_offline_group_s = 2 },
    db = { storage = {} },
    IsWounded = function() return false end,
    IsSmart = function() return false end,
    character_community = function() return "csky" end,
    game_relations = { is_factions_friends = function() return false end },
    xr_conditions = { surge_started = function() return false end },
    utils = { level_vertex_position = function() return make_vec(0, 0, 0) end },
    gw_squad_combat = {},
  })
  load_in_env("gamedata/scripts/xr_reach_task.script", env)
  assert(find_upvalue(env.action_reach_task_location.commander_execute, "running_in_place") == nil,
    "running_in_place must be removed in R10 xr_reach_task")
  local diag = assert(find_upvalue(env.action_reach_task_location.commander_execute, "check_commander_stall_diag"),
    "check_commander_stall_diag upvalue")

  local st = {}
  local walker = {
    id = function() return 201 end,
    name = function() return "diag_cmd" end,
    position = function() return make_vec(0, 0, 0) end,
    level_vertex_id = function() return 100 end,
    movement_type = function() return env.move.walk end,
  }
  local sq = { id = 700, assigned_target_id = 11 }
  diag(walker, st, sq, nil)
  T = T + 11000
  diag(walker, st, sq, nil)
  assert(#diag_logs == 0, "must not emit [reach_diag] before 12000ms")
  T = T + 1500
  diag(walker, st, sq, nil)
  assert(#diag_logs == 1 and diag_logs[1]:find("%[reach_diag%] stall") ~= nil,
    "must emit [reach_diag] stall at >=12000ms without stopping NPC")
end)

--==================================================================================================
-- 3. xr_reach_task: honors 3rd return `blocked` from nav_ladder_pass at all 4 call sites
--==================================================================================================
case("3_xr_reach_task_honors_nav_ladder_pass_blocked", function()
  local T = 10000
  local db_tbl = { storage = {} }
  local lpos = {
    [100] = make_vec(0, 0, 0),
    [200] = make_vec(0, 5, 20),
    [300] = make_vec(0, 5, 30),
  }
  local cur_approach = nil
  local cur_slot = nil
  local sent_vids = {}
  local target = {
    smart = true, owning_faction = "bandit", id = 11,
    clsid = function() return 1 end,
    position = make_vec(0, 5, 30),
    get_location = function() return make_vec(0, 5, 30), 300, 9 end,
  }
  local env = make_env({
    time_global = function() return T end,
    move = { walk = 1, run = 2, stand = 0, standing = 3, crouch = 4 },
    anim = { free = 1, danger = 2, panic = 3 },
    look = { path_dir = 1, direction = 2 },
    game_object = { game_path = 1, level_path = 2 },
    clsid = { smart_terrain = 1, online_offline_group_s = 2 },
    db = db_tbl,
    IsWounded = function() return false end,
    IsSmart = function(o) return o and o.smart == true end,
    character_community = function() return "csky" end,
    get_object_squad = function(n) return n._sq end,
    game_relations = { is_factions_friends = function(a, b) return a == b end },
    xr_conditions = { surge_started = function() return false end },
    alife_object = function() return nil end,
    game_graph = function()
      return { valid_vertex_id = function() return true end, vertex = function() return { level_id = function() return 1 end } end }
    end,
    level = {
      valid_vertex = function() return true end,
      vertex_in_direction = function(v) return v end,
    },
    utils = {
      send_to_nearest_accessible_vertex = function(npc, v) sent_vids[npc:id()] = v; return v end,
      level_vertex_position = function(v) return lpos[v] or make_vec(0, 0, 0) end,
      vector_cmp = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end,
    },
    simulation_objects = { get_sim_obj_registry = function() return { objects = { [11] = target } } end },
    gw_squad_combat = {
      combat_active = function() return false end,
      recent_contact = function() return false end,
      approach_commander = function() return cur_approach end,
      approach_slot = function() return cur_slot, cur_approach end,
      nav_ladder_pass = function() return nil, make_vec(0, 5, 20), true end,
    },
  })
  load_in_env("gamedata/scripts/xr_reach_task.script", env)

  local check_lp = assert(find_upvalue(env.action_reach_task_location.commander_execute, "set_task_destination"),
    "set_task_destination upvalue")
  local raw_check = assert(find_upvalue(check_lp, "check_ladder_pass"), "check_ladder_pass upvalue")
  local w, fe, blk = raw_check({}, 300, T)
  assert(w == nil and fe ~= nil and blk == true, "check_ladder_pass must preserve 3rd return blocked=true")

  local function mk_unit(id)
    local u = { _id = id, speed = env.move.run, body = env.move.standing, mental = env.anim.free }
    function u:id() return self._id end
    function u:alive() return true end
    function u:position() return make_vec(0, 0, 0) end
    function u:direction() return make_vec(0, 0, 1) end
    function u:level_vertex_id() return 100 end
    function u:location_on_path() return 200 end
    function u:game_vertex_id() return 9 end
    function u:is_talking() return false end
    function u:accessible() return true end
    function u:set_sight() end
    function u:set_path_type() end
    function u:set_dest_game_vertex_id() end
    function u:set_desired_position() end
    function u:set_desired_direction() end
    function u:set_body_state(x) self.body = x end
    function u:set_movement_type(x) self.speed = x end
    function u:set_mental_state(x) self.mental = x end
    function u:movement_type() return self.speed end
    function u:mental_state() return self.mental end
    db_tbl.storage[id] = { object = u }
    return u
  end

  local cmd = mk_unit(301)
  local sol = mk_unit(302)
  local sq = { id = 300, player_id = "csky", assigned_target_id = 11 }
  cmd._sq, sol._sq = sq, sq
  function sq:commander_id() return 301 end
  function sq:squad_members()
    local i, ms = 0, { { id = 301 }, { id = 302 } }
    return function() i = i + 1; return ms[i] end
  end

  -- 1) commander_execute via set_task_destination (approach == nil)
  cur_approach = nil
  setmetatable({ object = cmd, st = {} }, { __index = env.action_reach_task_location }):commander_execute(sq)
  assert(sent_vids[301] == 100 and cmd.speed == env.move.stand,
    "set_task_destination blocked ladder must hold at current lvid 100 with stand")

  -- 2) commander_execute via approach waypoint
  sent_vids[301] = nil; cmd.speed = env.move.run
  cur_approach = { phase = "advance", lane_vid = 200, dir = make_vec(0, 0, 1) }
  setmetatable({ object = cmd, st = {} }, { __index = env.action_reach_task_location }):commander_execute(sq)
  assert(sent_vids[301] == 100 and cmd.speed == env.move.stand,
    "commander waypoint blocked ladder must hold at current lvid 100 with stand")

  -- 3) soldier_execute via approach slot
  sent_vids[302] = nil; sol.speed = env.move.run
  cur_slot = 200
  setmetatable({ object = sol, st = {} }, { __index = env.action_reach_task_location }):soldier_execute(sq)
  assert(sent_vids[302] == 100 and sol.speed == env.move.stand,
    "soldier slot blocked ladder must hold at current lvid 100 with stand")

  -- 4) soldier_execute via normal march (slot == nil)
  sent_vids[302] = nil; sol.speed = env.move.run; cmd.speed = env.move.run
  cur_approach = nil; cur_slot = nil
  setmetatable({ object = sol, st = {} }, { __index = env.action_reach_task_location }):soldier_execute(sq)
  assert(sent_vids[302] == 100 and sol.speed == env.move.stand,
    "soldier march blocked ladder must hold at current lvid 100 with stand")
end)

--==================================================================================================
-- 4. xr_cover, move_mgr, xr_animpoint, xr_patrol honor blocked=true + xr_cover watchtower elevation
--==================================================================================================
case("4_schemes_honor_blocked_ladder_and_xr_cover_watchtower_elevation", function()
  local T = 50000

  -- 4a. xr_cover: blocked ladder holds at lvid, and elevated watchtower is not evicted to ground
  do
    local sent_vid, dest_vid, last_state = nil, nil, nil
    local lpos = {
      [216103] = make_vec(601.0, -44.41, 14.88), -- watchtower top cell near ladder exit
      [217502] = make_vec(600.0, -50.30, 14.88), -- ground cell below tower
      [215755] = make_vec(600.3, -44.41, 14.18), -- same-elevation tower cell
      [100] = make_vec(590.0, -50.30, 14.0),
    }
    local near_exit = { [216103] = true }
    local cov_npc = {
      id = function() return 401 end,
      name = function() return "cov_401" end,
      position = function() return lpos[100] end,
      level_vertex_id = function() return 100 end,
      accessible = function() return true end,
      best_cover = function() return { level_vertex_id = function() return 216103 end, position = function() return lpos[216103] end } end,
      set_path_type = function() end,
      set_desired_direction = function() end,
      set_dest_level_vertex_id = function(_, v) dest_vid = v end,
      character_community = function() return "csky" end,
      is_talking = function() return false end,
    }
    local alt_cand = 217502
    local esc_cand = 217502
    local cov_env = make_env({
      time_global = function() return T end,
      game_object = { level_path = 1 },
      level = { vertex_in_direction = function() return alt_cand end },
      utils = {
        level_vertex_position = function(v) return lpos[v] end,
        send_to_nearest_accessible_vertex = function(_, v) sent_vid = v; return v end,
        vector_cmp = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end,
      },
      xr_logic = { is_active = function() return true end, pick_section_from_condlist = function() return "hide_na" end },
      SIMBOARD = { get_smart_by_name = function() return { m_level_vertex_id = 100 } end },
      state_mgr = { set_state = function(_, s) last_state = s end },
      gw_squad_combat = {
        nav_near_ladder_exit = function(v) return near_exit[v] == true end,
        nav_escape_ladder = function() return esc_cand end,
        nav_ladder_pass = function() return nil, make_vec(601, -44.41, 14.88), true end,
        is_urgent = function() return false end,
      },
    })
    load_in_env("gamedata/scripts/xr_cover.script", cov_env)

    local ac = cov_env.action_cover("cov_401", "ac_401", { smart = "rad_blokavtobus", radius_min = 4, radius_max = 8, anm = "hide_na" })
    ac.object = cov_npc
    ac:activate_scheme()
    assert(ac.cover_vertex_id == 216103,
      "4a ground alt/esc must NOT evict off elevated watchtower 216103, got " .. tostring(ac.cover_vertex_id))

    -- When same-elevation cell 215755 exists, shifting is allowed
    alt_cand = 215755
    ac:activate_scheme()
    assert(ac.cover_vertex_id == 215755,
      "4a same-elevation cell 215755 should be accepted, got " .. tostring(ac.cover_vertex_id))

    -- Blocked ladder during execute holds at lvid 100 with guard
    dest_vid, sent_vid, last_state = nil, nil, nil
    ac:execute()
    assert(sent_vid == 100 and dest_vid == nil and last_state == "guard",
      "4a xr_cover blocked ladder must hold at lvid 100 with guard, got sent=" .. tostring(sent_vid) .. " state=" .. tostring(last_state))
  end

  -- 4b. move_mgr: blocked ladder holds at lvid with __ladder_restore = true and guard
  do
    local sent_vid, last_state = nil, nil
    local m_npc = {
      id = function() return 402 end,
      level_vertex_id = function() return 102 end,
      position = function() return make_vec(0, 0, 0) end,
      set_desired_position = function() end,
      set_desired_direction = function() end,
      set_path_type = function() end,
      is_talking = function() return false end,
    }
    local mm_env = make_env({
      time_global = function() return T end,
      game_object = { patrol_path = 1, level_path = 2 },
      move = { line = 1 },
      patrol = { next = 1, continue = 2, nearest = 3 },
      callback = { patrol_path_in_point = 1 },
      utils = {
        send_to_nearest_accessible_vertex = function(_, v) sent_vid = v; return v end,
        level_vertex_position = function() return make_vec(0, 0, 0) end,
      },
      xr_logic = { pick_section_from_condlist = function(_, _, c) return c end },
      db = { actor = {}, storage = { [402] = { object = m_npc } } },
      state_mgr = { set_state = function(_, s) last_state = s end },
      gw_squad_combat = {
        is_urgent = function() return false end,
        nav_ladder_pass = function() return nil, make_vec(0, 5, 10), true end,
      },
    })
    load_in_env("gamedata/scripts/move_mgr.script", mm_env)
    local mm = mm_env.move_mgr(m_npc)
    mm.state = 1 -- state_moving
    mm.patrol_walk = { level_vertex_id = function() return 502 end }
    mm:update()
    assert(mm.__ladder_restore == true and sent_vid == 102 and last_state == "guard",
      "4b move_mgr blocked ladder must hold at lvid 102 with __ladder_restore=true and guard")
  end

  -- 4c. xr_animpoint: blocked ladder holds at lvid with guard
  do
    local dest_vid, last_state = nil, nil
    local ap_npc = {
      id = function() return 403 end,
      level_vertex_id = function() return 103 end,
      position = function() return make_vec(0, 0, 0) end,
      set_dest_level_vertex_id = function(_, v) dest_vid = v end,
      set_path_type = function() end,
    }
    local ap_env = make_env({
      time_global = function() return T end,
      game_object = { level_path = 2 },
      isValidVertex = function() return true end,
      utils = { level_vertex_position = function() return make_vec(0, 0, 0) end },
      xr_logic = { pick_section_from_condlist = function() return "walk" end },
      db = { actor = {}, storage = {} },
      state_mgr = { set_state = function(_, s) last_state = s end },
      gw_squad_combat = {
        is_urgent = function() return false end,
        nav_ladder_pass = function() return nil, make_vec(0, 5, 10), true end,
      },
    })
    load_in_env("gamedata/scripts/xr_animpoint.script", ap_env)
    local act = ap_env.action_reach_animpoint(ap_npc, "act_ap", { animpoint = { position_vertex = 503 }, reach_movement = {} })
    act.object = ap_npc
    act:execute()
    assert(dest_vid == 103 and last_state == "guard",
      "4c xr_animpoint blocked ladder must hold at lvid 103 with guard, got dest=" .. tostring(dest_vid))
  end

  -- 4d. xr_patrol: blocked ladder holds at lvid with guard
  do
    local sent_vid, last_state = nil, nil
    local pt_npc = {
      id = function() return 404 end,
      level_vertex_id = function() return 104 end,
      position = function() return make_vec(0, 0, 0) end,
      set_path_type = function() end,
    }
    local pt_env = make_env({
      time_global = function() return T end,
      game_object = { level_path = 2 },
      utils = { send_to_nearest_accessible_vertex = function(_, v) sent_vid = v; return v end },
      xr_logic = { try_switch_to_another_section = function() return false end },
      db = {
        actor = {},
        storage = { [404] = { object = pt_npc, move_mgr = { standing_on_terminal_waypoint = function() return false end } } },
      },
      state_mgr = { set_state = function(_, s) last_state = s end },
      gw_squad_combat = {
        nav_ladder_pass = function() return nil, make_vec(0, 5, 10), true end,
      },
    })
    load_in_env("gamedata/scripts/xr_patrol.script", pt_env)
    local patrols_tbl = assert(find_upvalue(pt_env.action_patrol.execute, "patrols"), "patrols upvalue")
    patrols_tbl.pkey = {
      get_npc_command = function() return 504, make_vec(0, 0, 1), "patrol" end,
      set_command = function() end,
    }
    local act = pt_env.action_patrol(pt_npc, "act_pt", { patrol_key = "pkey" })
    act.object = pt_npc
    act.time_to_update = 0
    act:execute()
    assert(sent_vid == 104 and last_state == "guard",
      "4d xr_patrol blocked ladder must hold at lvid 104 with guard, got sent=" .. tostring(sent_vid))
  end
end)

--==================================================================================================
-- 5. sim_squad.squad_control calls restore_player_order immediately even when __lock == true
--==================================================================================================
case("5_sim_squad_squad_control_restores_pending_player_order", function()
  local T = 20000
  local smart_tgt = {
    id = 8618, smart = true, owning_faction = "bandit",
    name = function() return "rad2_loner_0000" end,
    clsid = function() return 1 end,
  }
  local sq = {
    id = 53257,
    __lock = true,
    online = true,
    current_action = 0,
    current_target_id = 8618,
    assigned_target_id = 8618,
    name = function() return "csky_sim_squad_master53257" end,
    get_squad_community = function() return "csky" end,
    npc_count = function() return 5 end,
    squad_members = function() return function() return nil end end,
  }
  local objs = { [8618] = smart_tgt, [53257] = sq }
  local callbacks = {}
  local sim_env = make_env({
    time_global = function() return T end,
    alife_object = function(id) return objs[id] end,
    alife = function() return { object = function(_, id) return objs[id] end } end,
    IsSmart = function(o) return o and o.smart == true end,
    IsSquad = function(o) return o == sq end,
    SIMBOARD = { squads = { [53257] = sq }, smarts = {} },
    sim_squad_scripted = { sim_squad_scripted = {} },
    sim_tables = { registered_squads = { csky = {} }, ignore = {}, factions = {} },
    sim_offline_control = { ocs_power_table = { [53257] = 500 }, calculate_squad_power = function() end },
    RegisterScriptCallback = function(name, fn) callbacks[name] = fn end,
    initializeSpawnProps = function() end,
    utils = { debug = function() end },
    game_relations = { is_factions_enemies = function() return true end },
  })
  load_in_env("gamedata/scripts/sim_squad.script", sim_env)
  sim_env.on_game_start()

  callbacks.load_state({
    gw_player_orders = {
      [53257] = { name = "csky_sim_squad_master53257", target = 8618, target_name = "rad2_loner_0000", age = 4000 },
    },
  })
  assert(sq.gw_order_target == nil, "before squad_control, gw_order_target is nil after load_state")
  T = T + 500
  sim_env.squad_control(sq)
  assert(sq.gw_order_target == 8618, "squad_control must restore gw_order_target immediately, got " .. tostring(sq.gw_order_target))
  assert(sq.gw_order_at == T - 4500, "squad_control must restore gw_order_at with elapsed age, got " .. tostring(sq.gw_order_at))
end)

--==================================================================================================
-- 6. state_mgr preserves last_fire_target_id / last_fire_cleared_at across <400ms non-fire flicker
--==================================================================================================
case("6_state_mgr_preserves_fire_target_across_brief_non_fire_transition", function()
  local now = 50000
  local calls = {}
  local head_dir = make_vec(0, 0, 1)
  local wpn = {
    _weapon = true, id = function() return 601 end,
    get_state = function() return 1 end,
    get_ammo_in_magazine = function() return 30 end,
  }
  local enemy = { id = function() return 702 end, alive = function() return true end, position = function() return make_vec(0, 0, 20) end }
  local enemy2 = { id = function() return 703 end, alive = function() return true end, position = function() return make_vec(0, 0, 20) end }
  local npc = {
    id = function() return 701 end,
    position = function() return make_vec(0, 0, 0) end,
    direction = function() return head_dir end,
    head_orientation = function() return head_dir end,
    is_body_turning = function() return false end,
    weapon_unstrapped = function() return true end,
    weapon_strapped = function() return false end,
    best_weapon = function() return wpn end,
    active_item = function() return wpn end,
    best_enemy = function() return enemy end,
    special_danger_move = function() return false end,
    set_item = function(_, act) calls[#calls + 1] = act end,
  }
  local objs = { [702] = enemy, [703] = enemy2 }
  local sm_env = make_env({
    time_global = function() return now end,
    object = { idle = 1, fire1 = 2, aim1 = 4 },
    look = { fire_point = 1, danger = 2, path_dir = 3, cur_dir = 4 },
    move = { stand = 1, run = 2, walk = 3, standing = 1 },
    body_state = { standing = 1 },
    sight = { danger = 1 },
    game_object = {},
    db = { storage = { [701] = {}, [702] = { object = enemy }, [703] = { object = enemy2 } } },
    device = function() return { frame = 10 } end,
    stalker_ids = { action_combat_planner = 1, action_danger_planner = 2, action_anomaly_planner = 3 },
    xrs_facer = { actid_facer = 10, actid_steal_up_facer = 11 },
    xr_danger = { actid = 12 },
    xr_actions_id = { stohe_meet_base = 100 },
    state_mgr = { cached_eval = function(_, _, fn, ...) return fn(...) end },
    state_lib = {
      states = {
        idle = { weapon = "unstrapped", movement = 1, mental = 1, bodystate = 1 },
        threat_na = { weapon = "unstrapped", movement = 1, mental = 1, bodystate = 1 },
        assault = { weapon = "unstrapped", movement = 2, mental = 1, bodystate = 1 },
        threat_fire = { weapon = "fire", movement = 1, mental = 1, bodystate = 1, direction = 1 },
      },
    },
    state_mgr_goap = { properties = { direction = 10 }, operators = { ["end"] = 1, locked = 2 }, goap_graph = function() end },
    state_mgr_weapon = {
      get_weapon = function() return wpn end,
      strappable_weapon = function() return true end,
      weapon_locked = function() return false end,
      get_queue_params = function() return 6, 220, 0 end,
      get_idle_state = function() return 1 end,
    },
    state_mgr_animation = {},
    state_mgr_animstate = {},
    state_mgr_bodystate = {},
    state_mgr_direction = { turn = function() end, look_position_type = function() return 0 end },
    state_mgr_mental = {},
    state_mgr_movement = {},
    state_mgr_smart_cover = {},
    xr_logic = { pick_section_from_condlist = function() end },
    level = { object_by_id = function(id) return objs[id] end },
    IsWeapon = function(w) return w == wpn end,
  })
  load_in_env("gamedata/scripts/state_mgr.script", sm_env)

  local mgr = sm_env.state_manager(npc)
  mgr.planner = {
    initialized = function() return true end,
    current_action_id = function() return 1 end,
    evaluator = function() return { evaluate = function() return true end } end,
  }
  local act = sm_env.act_state_mgr_end("end", mgr)
  act.object = npc

  -- Acquire target 702 -> brief threat_na (<400ms) -> reacquire 702: no 200ms _retarget_until!
  mgr:set_state("threat_fire", nil, nil, { look_object = enemy }, { gw_fire_target_id = 702 })
  assert(mgr._retarget_until == now + 200)
  now = now + 100
  mgr:set_state("threat_na", nil, nil, { look_object = enemy })
  assert(mgr.last_fire_target_id == 702 and mgr.last_fire_cleared_at == now)
  now = now + 200 -- 200ms < 400ms (with an intermediate assault state)
  mgr:set_state("assault", nil, nil, { look_object = enemy })
  now = now + 50 -- 250ms < 400ms total since cleared
  mgr:set_state("threat_fire", nil, nil, { look_object = enemy }, { gw_fire_target_id = 702 })
  assert(mgr._retarget_until == nil, "re-acquiring same target <400ms must NOT restart 200ms _retarget_until")
  calls = {}
  act:execute()
  assert(#calls == 1 and calls[1] == sm_env.object.fire1, "immediate fire1 on <400ms same-target reacquire")

  -- Reacquire DIFFERENT target 703 <400ms -> still sets 200ms _retarget_until
  now = now + 100
  mgr:set_state("threat_na", nil, nil, { look_object = enemy })
  now = now + 150
  mgr:set_state("threat_fire", nil, nil, { look_object = enemy2 }, { gw_fire_target_id = 703 })
  assert(mgr._retarget_until == now + 200, "different target after threat_na must set 200ms _retarget_until")

  -- Reacquire same target 703 at +450ms (<1800ms) -> still skips 200ms _retarget_until
  now = now + 100
  mgr:set_state("threat_na", nil, nil, { look_object = enemy2 })
  now = now + 450
  mgr:set_state("threat_fire", nil, nil, { look_object = enemy2 }, { gw_fire_target_id = 703 })
  assert(mgr._retarget_until == nil, "re-acquiring same target <1800ms must NOT restart 200ms _retarget_until")

  -- Reacquire same target 703 after >=1800ms -> sets 200ms _retarget_until
  now = now + 100
  mgr:set_state("threat_na", nil, nil, { look_object = enemy2 })
  now = now + 1850
  mgr:set_state("threat_fire", nil, nil, { look_object = enemy2 }, { gw_fire_target_id = 703 })
  assert(mgr._retarget_until == now + 200, "re-acquiring same target >=1800ms must set 200ms _retarget_until")
end)

--==================================================================================================
-- 7. Pure CRLF, Lua compile, and OpenXRay +2 wrapper local limits (<= 198/200) on all 7 scripts
--==================================================================================================
case("7_crlf_compile_and_openxray_locals_all_7_scripts", function()
  local files = {
    "gamedata/scripts/xr_reach_task.script",
    "gamedata/scripts/sim_squad.script",
    "gamedata/scripts/state_mgr.script",
    "gamedata/scripts/xr_cover.script",
    "gamedata/scripts/move_mgr.script",
    "gamedata/scripts/xr_animpoint.script",
    "gamedata/scripts/xr_patrol.script",
  }
  for _, p in ipairs(files) do
    local f = assert(io.open(p, "rb"), "cannot open " .. p)
    local src = f:read("*a")
    f:close()
    local crlf, lf_only, cr_only = 0, 0, 0
    for i = 1, #src do
      local b = src:byte(i)
      if b == 10 then
        if i > 1 and src:byte(i - 1) == 13 then crlf = crlf + 1 else lf_only = lf_only + 1 end
      elseif b == 13 then
        if i == #src or src:byte(i + 1) ~= 10 then cr_only = cr_only + 1 end
      end
    end
    assert(crlf > 0 and lf_only == 0 and cr_only == 0,
      string.format("%s must be pure CRLF (crlf=%d, lf_only=%d, cr_only=%d)", p, crlf, lf_only, cr_only))
    local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
    assert(fn, p .. " failed OX+2 compile: " .. tostring(cerr))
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
    assert(total <= 198, string.format("%s OX+2 locals %d/200 exceeds 198/200", p, total))
    print(string.format("  %s: crlf=%d lf_only=%d cr_only=%d ox2=%d/200", p, crlf, lf_only, cr_only, total))
  end
end)

print(string.format("\nSUMMARY: %d passed, %d failed", passed, failed))
assert(failed == 0, "one or more cases failed")

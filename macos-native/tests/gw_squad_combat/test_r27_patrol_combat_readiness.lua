-- Round 27 regression tests: Patrol / Walker / Garrison Combat Readiness During Nearby Firefights
--
--   1. R27_1_xr_patrol_commander_and_follower_alert_and_resume
--   2. R27_2_xr_walker_alert_direction_and_resume
--   3. R27_3_alert_direction_and_is_urgent_nearby_assault_and_adjacent_smart
--   4. R27_4_idle_garrison_squad_wakes_without_prior_fighter_squad
--   5. R27_5_xr_danger_ltx_rain_and_ricochet_thresholds
--
-- Usage:
--   SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/test_r27_patrol_combat_readiness.lua < /dev/null
assert(os.getenv("SIM_SMART_COVER") == "1", "requires SIM_SMART_COVER=1")

arg = arg or {}
arg[1] = arg[1] or "gamedata/scripts/gw_squad_combat.script"
arg[2] = arg[2] or "gamedata/configs/ai_tweaks/gw_squad_combat.ltx"
local base = (arg[0] and arg[0]:match("^(.*/)")) or "macos-native/tests/gw_squad_combat/"
dofile(os.getenv("FIXTURE") or (base .. "sim_dynamics.lua"))

local F = assert(GW_COMBAT_FIXTURE, "GW_COMBAT_FIXTURE missing")
local M = F.M
local Q = F.Q

local function find_upvalue(root, name, seen, depth)
  seen, depth = seen or {}, depth or 0
  if seen[root] or depth > 6 then return nil end
  seen[root] = true
  if type(root) == "function" then
    for i = 1, 90 do
      local n, v = debug.getupvalue(root, i)
      if not n then break end
      if n == name then return v end
      if type(v) == "function" or type(v) == "table" then
        local sub = find_upvalue(v, name, seen, depth + 1)
        if sub ~= nil then return sub end
      end
    end
  elseif type(root) == "table" then
    for _, v in pairs(root) do
      if type(v) == "function" or type(v) == "table" then
        local sub = find_upvalue(v, name, seen, depth + 1)
        if sub ~= nil then return sub end
      end
    end
  end
  return nil
end

local FIGHT = assert(find_upvalue(M.evaluator_squad_combat.evaluate, "FIGHT"), "FIGHT upvalue missing")
local battle_squads = assert(find_upvalue(M.is_urgent, "battle_squads"), "battle_squads upvalue missing")
local groups_tbl = assert(find_upvalue(M.is_urgent, "groups"), "groups upvalue missing")
local fighter_squad = assert(find_upvalue(M.callbacks and M.callbacks.npc_on_update or M.enemy_forgotten, "fighter_squad"), "fighter_squad upvalue missing")
local local_contact = assert(find_upvalue(M.is_urgent, "local_contact"), "local_contact upvalue missing")

local function make_isolated_env(extra)
  local env = {}
  env._G = env
  setmetatable(env, { __index = _G })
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
  env.printf = function() end
  env.abort = function(msg, ...) error(string.format(msg, ...)) end
  if extra then
    for k, v in pairs(extra) do env[k] = v end
  end
  return env
end

local function load_script_env(path, env)
  local chunk, err = loadfile(path)
  assert(chunk, "loadfile failed for " .. path .. ": " .. tostring(err))
  setfenv(chunk, env)
  chunk()
  return env
end

local function make_smart(x, z, faction, is_base, name)
  local id = F.fresh_id()
  F.smarts[id] = {
    id = id, is_smart = true, owning_faction = faction or "csky",
    position = F.vec(x, z), m_game_vertex_id = 1,
    m_level_vertex_id = level.vertex_id(F.vec(x, z)),
    props = is_base and { base = 1 } or { territory = 1 },
    name = function() return name or ("smart_" .. id) end,
  }
  F.board.smarts[id] = { squads = {} }
  return id, F.smarts[id]
end

local passed, serial = 0, 260000
local function case(name, fn)
  F.reset(); Q.reset(); F.routes(nil); F.walls({}); F.roofs({}); F.heights(nil); F.water({}); F.native_rays(true)
  serial = serial + 3000
  fn(serial)
  F.native_rays(false); F.walls({}); F.roofs({}); F.heights(nil); F.reset()
  passed = passed + 1
  print("PASS " .. name)
end

-- ============================================================================
-- 1. R27_1_xr_patrol_commander_and_follower_alert_and_resume
-- ============================================================================
case("R27_1_xr_patrol_commander_and_follower_alert_and_resume", function()
  local now = 100000
  local sector = nil
  local urgent = false
  local on_lad = nil
  local cur_state = "patrol"
  local set_calls = {}
  local cont_calls, upd_calls = 0, 0
  local patrol_cmds = {}
  local cmd_vertex = 555

  local function mk_vec(x, y, z)
    local v = { x = x or 0, y = y or 0, z = z or 0 }
    function v:set(a, b, c)
      if type(a) == "table" then self.x, self.y, self.z = a.x or 0, a.y or 0, a.z or 0
      else self.x, self.y, self.z = a or 0, b or 0, c or 0 end
      return self
    end
    function v:normalize() return self end
    return v
  end

  local npc_pos = mk_vec(0, 0, 0)
  local function mk_npc(id)
    return {
      id = function() return id end,
      alive = function() return true end,
      position = function() return npc_pos end,
      direction = function() return mk_vec(0, 0, 1) end,
      level_vertex_id = function() return 100 end,
      movement_type = function() return 1 end,
      set_path_type = function() end,
      set_desired_direction = function() end,
      set_desired_position = function() end,
      is_talking = function() return false end,
    }
  end

  local cmd_npc = mk_npc(101)
  local fol_npc = mk_npc(102)
  local mm_cmd = {
    check_nav_yield = function() return false end,
    continue = function() cont_calls = cont_calls + 1 end,
    update = function() upd_calls = upd_calls + 1 end,
  }
  local mm_fol = {
    check_nav_yield = function() return false end,
    continue = function() end,
    update = function() end,
  }

  local env = make_isolated_env({
    time_global = function() return now end,
    vector = function() return mk_vec(0, 0, 0) end,
    move = { stand = 0, walk = 1, run = 2 },
    game_object = { level_path = 2 },
    db = { storage = { [101] = { move_mgr = mm_cmd }, [102] = { move_mgr = mm_fol } } },
    utils = {
      send_to_nearest_accessible_vertex = function(_, v) return v end,
      vector_cmp = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end,
    },
    xr_sound = { set_sound_play = function() end },
    state_mgr = {
      get_state = function() return cur_state end,
      set_state = function(npc, st, _, _, target, extra)
        cur_state = st
        set_calls[#set_calls + 1] = { id = npc:id(), state = st, target = target, extra = extra }
      end,
    },
    gw_squad_combat = {
      on_ladder_now = function() return on_lad end,
      alert_direction = function() return sector end,
      is_urgent = function() return urgent end,
      nav_check_yield = function() return nil end,
      nav_ladder_pass = function() return nil end,
      nav_crowd_steer = function(_, v) return v end,
    },
  })
  load_script_env("gamedata/scripts/xr_patrol.script", env)

  local patrols_tbl = assert(find_upvalue(env.action_commander.execute, "patrols"), "patrols upvalue missing")
  local pkey = "test_patrol"
  patrols_tbl[pkey] = {
    set_command = function(_, _, st) patrol_cmds[#patrol_cmds + 1] = st end,
    get_npc_command = function() return cmd_vertex, mk_vec(0, 0, 1), "patrol" end,
    remove_npc = function() end,
  }

  local cmd_act = env.action_commander(cmd_npc, "cmd", { patrol_key = pkey, formation = "back", silent = true })
  cmd_act.object = cmd_npc
  local fol_act = env.action_patrol(fol_npc, "fol", { patrol_key = pkey })
  fol_act.object = fol_npc
  fol_act.time_to_update = now + 1000 -- throttled!

  -- Alert active: BOTH commander and follower react immediately (follower bypasses 1000ms throttle!)
  local look_pt = mk_vec(30, 1, 20)
  sector = look_pt
  urgent = true
  cmd_act:execute()
  assert(set_calls[#set_calls].id == 101 and set_calls[#set_calls].state == "threat_na",
    "commander must hold threat_na on alert_direction")
  assert(set_calls[#set_calls].target and set_calls[#set_calls].target.look_position == look_pt,
    "commander must face alert_direction")
  assert(patrol_cmds[#patrol_cmds] == "threat_na", "commander must propagate threat_na to PatrolManager")
  assert(upd_calls == 0, "commander must pause move_mgr:update during alert_direction")

  fol_act:execute()
  assert(set_calls[#set_calls].id == 102 and set_calls[#set_calls].state == "threat_na",
    "follower must immediately hold threat_na on alert_direction even inside 1000ms throttle")
  assert(fol_act.time_to_update == 0, "follower alert resets time_to_update to 0")

  -- Alert clears while urgent remains true: commander calls continue(), upgrades guard->threat_na;
  -- follower immediately upgrades patrol->assault without waiting 1000ms!
  sector = nil
  cur_state = "guard"
  cmd_act:execute()
  assert(cont_calls == 1, "commander must call move_mgr:continue() after alert expires")
  assert(upd_calls == 1, "commander resumes move_mgr:update()")
  assert(set_calls[#set_calls].state == "threat_na", "urgent commander upgrades guard -> threat_na")

  fol_act.time_to_update = now + 1000
  fol_act.__urgent_patrol = nil
  set_calls = {}
  fol_act:execute()
  assert(#set_calls > 0 and set_calls[#set_calls].state == "assault",
    "urgent follower without alert_direction must immediately upgrade patrol -> assault, got " ..
      tostring(set_calls[#set_calls] and set_calls[#set_calls].state))

  -- On ladder: alert_direction is ignored so climber doesn't freeze in threat_na
  sector = look_pt
  urgent = false
  on_lad = 777
  fol_act.time_to_update = now - 10
  set_calls = {}
  fol_act:execute()
  assert(#set_calls > 0 and set_calls[#set_calls].state == "patrol",
    "follower on ladder must not freeze in threat_na")

  -- Urgent clears: follower returns to patrol
  on_lad = nil
  sector = nil
  urgent = false
  fol_act.__urgent_patrol = true
  fol_act.time_to_update = now + 1000
  set_calls = {}
  fol_act:execute()
  assert(#set_calls > 0 and set_calls[#set_calls].state == "patrol",
    "calm follower must revert to patrol when urgency clears")
end)

-- ============================================================================
-- 2. R27_2_xr_walker_alert_direction_and_resume
-- ============================================================================
case("R27_2_xr_walker_alert_direction_and_resume", function()
  local now = 200000
  local sector = nil
  local on_lad = nil
  local cur_state = "patrol"
  local set_calls = {}
  local cont_calls, upd_calls, unreg_calls = 0, 0, 0

  local npc = {
    id = function() return 201 end,
    alive = function() return true end,
    position = function() return { x = 0, y = 0, z = 0 } end,
  }
  local mm = {
    check_nav_yield = function() return false end,
    continue = function() cont_calls = cont_calls + 1 end,
    update = function() upd_calls = upd_calls + 1 end,
  }
  local camp = {
    unregister_npc = function() unreg_calls = unreg_calls + 1 end,
    register_npc = function() end,
  }
  local env = make_isolated_env({
    time_global = function() return now end,
    db = { storage = { [201] = { move_mgr = mm } } },
    xr_animpoint_predicates = { associations = { walker_camp = {} } },
    sr_camp = { get_current_camp = function() return nil end },
    state_mgr = {
      get_state = function() return cur_state end,
      set_state = function(_, st, _, _, target, extra)
        cur_state = st
        set_calls[#set_calls + 1] = { state = st, target = target, extra = extra }
      end,
    },
    gw_squad_combat = {
      on_ladder_now = function() return on_lad end,
      alert_direction = function() return sector end,
    },
  })
  load_script_env("gamedata/scripts/xr_walker.script", env)
  local act = env.action_walker_activity(npc, "walker", { use_camp = false })
  act.object = npc
  act.in_camp = true
  act.camp = camp

  -- Alert active: unregisters from camp, sets threat_na, skips move_mgr:update
  local look_pt = { x = 25, y = 1, z = -10 }
  sector = look_pt
  act:execute()
  assert(unreg_calls == 1 and act.in_camp == nil and act.camp == nil,
    "walker must unregister from camp on alert_direction")
  assert(upd_calls == 0, "walker must skip move_mgr:update during alert_direction")
  assert(set_calls[#set_calls].state == "threat_na" and set_calls[#set_calls].target.look_position == look_pt,
    "walker must face alert_direction in threat_na")

  -- Sleeping walker ignores alert_direction
  cur_state = "sleep"
  set_calls = {}
  act:execute()
  assert(upd_calls == 1, "sleeping walker must not jump into threat_na")

  -- Ladder climber ignores alert_direction (and triggers continue on previous hold clear)
  cur_state = "patrol"
  on_lad = 888
  act.__alert_hold = true
  cont_calls = 0
  act:execute()
  assert(cont_calls == 1 and act.__alert_hold == nil,
    "walker resuming after alert must call move_mgr:continue()")
  assert(upd_calls == 2, "walker on ladder must continue move_mgr:update()")

  -- Alert expires cleanly after hold
  on_lad = nil
  sector = look_pt
  act:execute()
  assert(act.__alert_hold == true)
  sector = nil
  cont_calls = 0
  act:execute()
  assert(cont_calls == 1 and act.__alert_hold == nil,
    "walker must call move_mgr:continue() when alert expires")
end)

-- ============================================================================
-- 3. R27_3_alert_direction_and_is_urgent_nearby_assault_and_adjacent_smart
-- ============================================================================
case("R27_3_alert_direction_and_is_urgent_nearby_assault_and_adjacent_smart", function(x)
  local base_a = make_smart(x, 0, "csky", true, "r27_base_a")
  local smart_b = make_smart(x, 45, "csky", false, "r27_adj_b") -- 45m <= 65m
  local smart_c = make_smart(x, 50, "bandit", false, "r27_hostile_c") -- 50m <= 65m
  local sq_def, def_men = F.squad("r27_def", x, 0, 2, 1, base_a)
  sq_def.assigned_target_id = base_a
  local def = def_men[1]
  def.can_see = false

  assert(M.alert_direction(def, F.time()) == nil and M.is_urgent(def, F.time()) == false,
    "peacetime defender starts calm")

  -- Friendly assault battle within 65m wakes defender
  local sq_atk_id = F.fresh_id()
  battle_squads[sq_atk_id] = {
    mode = "assault", faction = "csky", updated = F.time(),
    center = F.vec(x, 40), enemy_center = F.vec(x, 62),
  }
  local ad = M.alert_direction(def, F.time())
  assert(ad ~= nil and math.abs(ad.z - 62) < 1, "defender must face nearby friendly assault enemy_center")
  assert(M.is_urgent(def, F.time()) == true, "defender must be urgent during nearby assault battle")

  -- Hostile battle within 65m also wakes defender
  battle_squads[sq_atk_id] = {
    mode = "assault", faction = "bandit", updated = F.time(),
    center = F.vec(x, 42), enemy_center = F.vec(x, 120),
  }
  local ad_h = M.alert_direction(def, F.time())
  assert(ad_h ~= nil and math.abs(ad_h.z - 42) < 1, "defender must face nearby hostile battle center")
  assert(M.is_urgent(def, F.time()) == true, "defender must be urgent during nearby hostile battle")

  -- Moving squad (current_action == 0) still gets nil from alert_direction
  sq_def.current_action = 0
  assert(M.alert_direction(def, F.time()) == nil, "moving squad must still return nil from alert_direction")
  sq_def.current_action = 1

  -- cancel_sector_watch suppresses stale battle_squads alert
  F.advance(50)
  M.cancel_sector_watch(sq_def)
  assert(M.alert_direction(def, F.time()) == nil, "cancel_sector_watch must suppress stale nearby battle alert")
  assert(M.is_urgent(def, F.time()) == false, "cancel_sector_watch must suppress stale nearby battle urgency")
  battle_squads[sq_atk_id] = nil

  -- local_contact triggers is_urgent (unless cancelled)
  F.advance(50)
  local_contact[def:id()] = F.time()
  assert(M.is_urgent(def, F.time()) == true, "fresh local_contact must trigger is_urgent")
  F.advance(10)
  M.cancel_sector_watch(sq_def)
  assert(M.is_urgent(def, F.time()) == false, "cancel_sector_watch suppresses older local_contact urgency")

  -- Nearby point_fire: friendly smart wakes defender, hostile smart with friendly shooter does NOT
  F.advance(50)
  local _, foes = F.enemies(x, 48, 1)
  FIGHT.point_fire[smart_b] = { shooter_id = foes[1]:id(), at = F.time(), pos = F.vec(x, 48) }
  local ad_pf = M.alert_direction(def, F.time())
  assert(ad_pf ~= nil and math.abs(ad_pf.z - 48) < 1,
    "friendly adjacent smart point_fire must alert defender")
  FIGHT.point_fire[smart_b] = nil

  -- Hostile smart shot by an ALLY (csky) must NOT turn defender toward its own ally!
  local _, allies = F.squad("r27_ally_sh", x, 48, 1, 0)
  FIGHT.point_fire[smart_c] = { shooter_id = allies[1]:id(), at = F.time(), pos = F.vec(x, 48) }
  assert(M.alert_direction(def, F.time()) == nil,
    "hostile smart point_fire caused by friendly shooter must NOT alert defender against ally")
  FIGHT.point_fire[smart_c] = nil
end)

-- ============================================================================
-- 4. R27_4_idle_garrison_squad_wakes_without_prior_fighter_squad
-- ============================================================================
case("R27_4_idle_garrison_squad_wakes_without_prior_fighter_squad", function(x)
  local base_id = make_smart(x, 0, "csky", true, "r27_garr_base")
  local sq_a, ma = F.squad("r27_sib_a", x, 0, 2, 1, base_id)
  local sq_b, mb = F.squad("r27_sib_b", x - 6, -4, 2, 1, base_id)
  sq_a.assigned_target_id, sq_b.assigned_target_id = base_id, base_id
  F.board.smarts[base_id].squads[sq_a.id] = true
  F.board.smarts[base_id].squads[sq_b.id] = true

  local _, foes = F.enemies(x, 40, 1)
  F.engage(ma, foes)
  for _, n in ipairs(mb) do
    n.can_see = false
    n.enemy = nil
    fighter_squad[n:id()] = nil -- simulate brand-new idle garrison squad!
  end
  F.tick(ma, 250)
  assert(M.get_role(ma[1]:id()) == "hold", "sibling A engages enemy")
  -- Simulate a brand-new idle garrison squad spawning/arriving after sibling A is already fighting
  groups_tbl[sq_b.id] = nil
  for _, n in ipairs(mb) do
    n.can_see = false
    n.enemy = nil
    fighter_squad[n:id()] = nil
  end
  assert(fighter_squad[mb[1]:id()] == nil, "precondition: idle squad B has no fighter_squad entry")

  -- Drive npc_on_update on squad B without any personal enemy or hear callback
  F.tick(mb, 250)
  assert(M.get_role(mb[1]:id()) == "hold" and M.get_role(mb[2]:id()) == "hold",
    "idle garrison squad B with nil fighter_squad must wake via has_garrison_wakeup and get hold roles")

  -- Dead enemy does not trigger combat wakeup
  local sq_c, mc = F.squad("r27_dead_c", x + 6, -4, 2, 1, base_id)
  sq_c.assigned_target_id = base_id
  F.board.smarts[base_id].squads[sq_c.id] = true
  for _, n in ipairs(ma) do n.enemy = nil end
  foes[1].dead = true
  FIGHT.point_fire[base_id] = { shooter_id = foes[1]:id(), at = F.time(), pos = foes[1].pos }
  battle_squads[sq_a.id] = nil
  battle_squads[sq_b.id] = nil
  for _, n in ipairs(mc) do n.can_see = false; n.enemy = nil; fighter_squad[n:id()] = nil end
  F.advance(500)
  assert(FIGHT.has_garrison_wakeup(sq_c, mc[1], nil, F.time()) == false,
    "dead shooter must not trigger has_garrison_wakeup")
  FIGHT.point_fire[base_id] = nil

  -- Quiet 120m off-axis shot still yields watch (not hold)
  local sq_q, mq = F.squad("r27_quiet", x, -400, 2, 1)
  local _, qfoes = F.enemies(x, -280, 1)
  qfoes[1].gun_state = 12
  qfoes[1].direction = function() return F.vec(1, 0) end
  for _, n in ipairs(mq) do n.can_see = false; n.enemy = nil end
  db.OnlineStalkers = { mq[1]:id() }
  F.callbacks.npc_on_hear_callback(mq[1], qfoes[1]:id(), "WPN_shoot", 120 ^ 2, 1, qfoes[1].pos)
  F.tick(mq, 250)
  for _, n in ipairs(mq) do
    assert(M.get_role(n:id()) == "watch", "quiet 120m off-axis shot must still produce watch, got " .. tostring(M.get_role(n:id())))
  end
end)

-- ============================================================================
-- 5. R27_5_xr_danger_ltx_rain_and_ricochet_thresholds
-- ============================================================================
case("R27_5_xr_danger_ltx_rain_and_ricochet_thresholds", function()
  local f = assert(io.open("gamedata/configs/ai_tweaks/xr_danger.ltx", "r"))
  local text = f:read("*a"):gsub("\r\n", "\n")
  f:close()
  local sec = assert(text:match("%[danger_object%](.*)$"), "missing [danger_object]")
  local kv = {}
  for line in sec:gmatch("[^\n]+") do
    local k, v = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
    if k then kv[k] = v end
  end
  assert(tonumber(kv.bullet_ricochet) >= 400, "bullet_ricochet must be >= 400, got " .. tostring(kv.bullet_ricochet))
  local atk_hr = tonumber(assert(kv.attack_sound):match("{=is_heavy_rain}%s*(%d+)"))
  local atk_r = tonumber(kv.attack_sound:match("{=is_rain}%s*(%d+)"))
  assert(atk_hr >= 3025 and atk_r >= 4225, "attack_sound rain thresholds too low: " .. tostring(kv.attack_sound))
  local ea_hr = tonumber(assert(kv.entity_attacked):match("{=is_heavy_rain}%s*(%d+)"))
  assert(ea_hr >= 2025, "entity_attacked heavy rain threshold too low: " .. tostring(kv.entity_attacked))
  local ed_hr = tonumber(assert(kv.entity_death):match("{=is_heavy_rain}%s*(%d+)"))
  assert(ed_hr >= 1225, "entity_death heavy rain threshold too low: " .. tostring(kv.entity_death))
  -- Rain stealth values for footsteps/general sounds preserved
  assert(tonumber(assert(kv.enemy_sound):match("{=is_heavy_rain}%s*(%d+)")) == 900, "enemy_sound heavy rain stealth preserved")
  assert(tonumber(kv.enemy_sound:match("{=is_rain}%s*(%d+)")) == 2500, "enemy_sound rain stealth preserved")
  assert(tonumber(assert(kv.sound):match("{=is_heavy_rain}%s*(%d+)")) == 900, "sound heavy rain stealth preserved")
  assert(tonumber(kv.sound:match("{=is_rain}%s*(%d+)")) == 2500, "sound rain stealth preserved")
end)

print(string.format("ALL R27 PATROL COMBAT READINESS TESTS PASSED (%d/5)", passed))

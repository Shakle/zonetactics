-- Round 34 regression tests: Standing Wounded NPC Fixes
-- Covers all R34 fixes across the 4 modified scripts:
--   1. xr_camper.script: former camper wounded (inactive + IsWounded == true) and
--      with corpse_detection.selected_corpse_id -> evaluator_end == true
--   2. xr_camper.script: active camper in close combat wounded (locked=true,
--      rx_dont_shoot=true, enemy inside radius, IsWounded == true) ->
--      evaluator_end == false, evaluator_close_combat == false, locked == nil,
--      __blind_combat_since == nil; non-wounded active camper inside radius still
--      returns evaluator_end == false, evaluator_close_combat == true
--   3. xr_wounded.script: GOAP BFS check on add_to_binder -> action_wounded has
--      property_puzzle_solved = true effect and solves in 1 step iff
--      property_alive == true and sidor_wounded_base == true
--   4. xr_wounded.script: evaluator_can_fight refreshes wound_manager:update() on
--      stale "true" at health=0.24 and returns false; at health=0.85 returns true
--      without calling update
--   5. state_mgr_weapon.script: eva_state_mgr_weapon returns true immediately for
--      wounded with active_item() ~= nil, target_state="wounded_heavy",
--      current_state=nil, anim_marker=nil; non-wounded returns false
--   6. state_mgr.script: same-state set_state for wounded_heavy (weapon="none")
--      with ws==12 calls set_item(object.idle, nil); threat_na
--      (weapon="unstrapped") calls set_item(object.idle, active)
--   7. xr_wounded.script: action_wounded:execute() sight type guard resets sight
--      to look.cur_dir when m_object == nil and m_sight_type ~= look.cur_dir
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_r34_standing_wounded.lua < /dev/null

local passed = 0
local function case(name, fn)
  fn()
  passed = passed + 1
  print("PASS " .. name)
end

local function assert_eq(actual, expected, msg)
  if actual ~= expected then
    error(string.format("%s: expected %s, got %s", msg or "assert_eq", tostring(expected), tostring(actual)), 2)
  end
end

local function make_pos(x, y, z)
  local p = { x = x or 0, y = y or 0, z = z or 0 }
  function p:distance_to(o)
    local dx = self.x - (o.x or 0)
    local dy = self.y - (o.y or 0)
    local dz = self.z - (o.z or 0)
    return math.sqrt(dx * dx + dy * dy + dz * dz)
  end
  function p:distance_to_sqr(o)
    local dx = self.x - (o.x or 0)
    local dy = self.y - (o.y or 0)
    local dz = self.z - (o.z or 0)
    return dx * dx + dy * dy + dz * dz
  end
  return p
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
    MAX_COUNT_ID_SIZE = 65535,
    printf = function() end,
    super = function() end,
    time_global = function() return 10000 end,
    vector = function() return make_pos(0, 0, 0) end,
    property_evaluator = {},
    action_base = {
      initialize = function() end,
      execute = function() end,
      finalize = function() end,
    },
    world_property = function(k, v) return { k = k, v = v } end,
    object = { idle = 1, fire1 = 12, fire2 = 13 },
    look = { cur_dir = 7, point = 3, search = 2 },
    stalker_ids = {
      property_alive = 1,
      property_enemy = 2,
      property_danger = 3,
      property_puzzle_solved = 99,
      action_combat_planner = 100,
      action_danger_planner = 101,
      action_anomaly_planner = 102,
    },
    xrs_facer = { actid_facer = 110, actid_steal_up_facer = 111 },
    xr_danger = { actid = 120 },
    xr_evaluators_id = {
      sidor_wounded_base = 200,
      stohe_camper_base = 300,
    },
    xr_actions_id = {
      sidor_act_wounded_base = 400,
      alife = 500,
      state_mgr = 600,
      stohe_meet_base = 700,
    },
    db = { storage = {} },
    utils = {
      vars = {},
      load_var = function(o, k)
        local t = env.utils.vars[o:id()]
        return t and t[k]
      end,
      save_var = function(o, k, v)
        local id = o:id()
        env.utils.vars[id] = env.utils.vars[id] or {}
        env.utils.vars[id][k] = v
      end,
    },
    IsWeapon = function(o) return o and o.__is_weapon == true end,
    IsStalker = function() return true end,
    character_community = function() return "monolith" end,
    gw_squad_combat = {
      wounded_health = function() return 30 end,
      squad_fighting = function() return false end,
    },
    xr_logic = {
      is_active = function() return false end,
    },
    xr_sound = {
      set_sound_play = function() end,
    },
    state_lib = {
      states = {
        wounded_heavy = { weapon = "none", animation = "wounded_heavy_1", direction = nil },
        prisoner = { weapon = "none", animation = "prisoner_1" },
        threat_na = { weapon = "unstrapped", animation = nil },
        idle = { weapon = "strapped", animation = nil },
      },
    },
    state_mgr = {
      set_state = function() end,
    },
  }
  env.class = function(name)
    local cls = {}
    cls.__index = cls
    setmetatable(cls, {
      __call = function(c, ...)
        local obj = setmetatable({}, c)
        if obj.__init then obj:__init(...) end
        return obj
      end,
    })
    env[name] = cls
    return cls
  end
  env._G = env
  if extra then
    for k, v in pairs(extra) do env[k] = v end
  end
  return env
end

local function load_script(path, env)
  local chunk, err = loadfile(path)
  assert(chunk, "loadfile failed for " .. path .. ": " .. tostring(err))
  setfenv(chunk, env)
  chunk()
  return env
end

-- ============================================================================
-- Case 1: xr_camper former camper wounded & corpse_detection -> evaluator_end == true
-- ============================================================================
case("R34_1_camper_former_wounded_and_corpse_detection_end_true", function()
  local wounded_flag = true
  local active_flag = false
  local env = make_env({
    IsWounded = function() return wounded_flag end,
    xr_logic = { is_active = function() return active_flag end },
  })
  load_script("gamedata/scripts/xr_camper.script", env)

  local npc = {
    id = function() return 530213 end,
    alive = function() return true end,
  }
  env.db.storage[530213] = { corpse_detection = { selected_corpse_id = 777 } }
  local st = { radius = 10 }
  local eva = env.evaluator_end("camper_end", st)
  eva.object = npc

  assert_eq(eva:evaluate(), true, "former camper wounded with corpse_detection must end camper scheme")
  wounded_flag = false
  assert_eq(eva:evaluate(), true, "former camper with corpse_detection must still end camper scheme")
  env.db.storage[530213].corpse_detection = nil
  wounded_flag = true
  assert_eq(eva:evaluate(), true, "former camper wounded without corpse_detection must end camper scheme")
  active_flag = true
  assert_eq(eva:evaluate(), false, "active camper must keep evaluator_end == false")
end)

-- ============================================================================
-- Case 2: xr_camper active camper close combat wounded vs non-wounded
-- ============================================================================
case("R34_2_camper_active_close_combat_wounded_clears_lock_and_returns_false", function()
  local wounded_flag = true
  local env = make_env({
    IsWounded = function() return wounded_flag end,
    xr_logic = { is_active = function() return true end },
  })
  load_script("gamedata/scripts/xr_camper.script", env)

  local enemy = { position = function() return make_pos(2, 0, 0) end }
  local npc = {
    id = function() return 35083 end,
    alive = function() return true end,
    position = function() return make_pos(0, 0, 0) end,
    best_enemy = function() return enemy end,
  }
  env.db.storage[35083] = { rx_dont_shoot = true }
  local st = { radius = 10, locked = true, __blind_combat_since = 9000 }

  local eva_end = env.evaluator_end("camper_end", st)
  eva_end.object = npc
  local eva_cc = env.evaluator_close_combat("camper_cc", st)
  eva_cc.object = npc

  assert_eq(eva_end:evaluate(), false, "active wounded camper evaluator_end")
  assert_eq(eva_cc:evaluate(), false, "active wounded camper evaluator_close_combat")
  assert_eq(st.locked, nil, "wounded camper must clear st.locked")
  assert_eq(st.__blind_combat_since, nil, "wounded camper must clear st.__blind_combat_since")

  wounded_flag = false
  env.db.storage[35083].rx_dont_shoot = nil
  assert_eq(eva_end:evaluate(), false, "active non-wounded camper evaluator_end")
  assert_eq(eva_cc:evaluate(), true, "active non-wounded camper inside radius evaluator_close_combat")
end)

-- ============================================================================
-- Case 3: xr_wounded add_to_binder GOAP 1-step BFS check
-- ============================================================================
case("R34_3_wounded_action_sets_puzzle_solved_1step_bfs", function()
  local env = make_env()
  load_script("gamedata/scripts/xr_wounded.script", env)

  local actions = {}
  local evaluators = {}
  local manager = {
    add_evaluator = function(_, id, eva) evaluators[id] = eva end,
    add_action = function(_, id, act) actions[id] = act end,
  }
  local function attach_goap(act)
    act._pre = {}
    act._eff = {}
    act.add_precondition = function(self, p) self._pre[#self._pre + 1] = p end
    act.add_effect = function(self, e) self._eff[#self._eff + 1] = e end
    return act
  end
  local orig_action_wounded = env.action_wounded
  env.action_wounded = function(...)
    return attach_goap(orig_action_wounded(...))
  end

  local npc = { motivation_action_manager = function() return manager end }
  local temp = {}
  env.add_to_binder(npc, nil, "wounded", nil, {}, temp)

  local act = actions[env.xr_actions_id.sidor_act_wounded_base]
  assert(act, "action_wounded not registered")
  local has_puzzle = false
  for _, e in ipairs(act._eff) do
    if e.k == env.stalker_ids.property_puzzle_solved and e.v == true then
      has_puzzle = true
    end
  end
  assert_eq(has_puzzle, true, "action_wounded must add property_puzzle_solved=true effect")

  local function bfs_1step(state, goal_k, goal_v)
    if state[goal_k] == goal_v then return 0 end
    local ok = true
    for _, p in ipairs(act._pre) do
      if state[p.k] ~= p.v then ok = false break end
    end
    if not ok then return nil end
    for _, e in ipairs(act._eff) do
      if e.k == goal_k and e.v == goal_v then return 1 end
    end
    return nil
  end

  local sid_w = env.xr_evaluators_id.sidor_wounded_base
  local p_alive = env.stalker_ids.property_alive
  local p_goal = env.stalker_ids.property_puzzle_solved

  assert_eq(bfs_1step({ [p_alive] = true, [sid_w] = true }, p_goal, true), 1,
    "alive+wounded solves puzzle_solved in 1 step")
  assert_eq(bfs_1step({ [p_alive] = false, [sid_w] = true }, p_goal, true), nil,
    "dead+wounded cannot run action_wounded")
  assert_eq(bfs_1step({ [p_alive] = true, [sid_w] = false }, p_goal, true), nil,
    "alive+not wounded cannot run action_wounded")
end)

-- ============================================================================
-- Case 4: xr_wounded evaluator_can_fight refreshes stale wounded_fight
-- ============================================================================
case("R34_4_wounded_evaluator_can_fight_refreshes_on_low_hp", function()
  local env = make_env()
  load_script("gamedata/scripts/xr_wounded.script", env)

  local update_calls = 0
  local npc = {
    id = function() return 404 end,
    alive = function() return true end,
    character_community = function() return "monolith" end,
    health = 0.24,
  }
  env.utils.save_var(npc, "wounded_fight", "true")

  local st = {
    wounded_set = true,
    wound_manager = {
      update = function()
        update_calls = update_calls + 1
        if npc.health <= 0.30 then
          env.utils.save_var(npc, "wounded_fight", "false")
        else
          env.utils.save_var(npc, "wounded_fight", "true")
        end
      end,
    },
  }
  local eva = env.evaluator_can_fight("can_fight", st)
  eva.object = npc

  assert_eq(eva:evaluate(), false, "stale true at health=0.24 must refresh and return false")
  assert_eq(update_calls, 1, "wound_manager:update() must be called once on low HP")

  npc.health = 0.85
  env.utils.save_var(npc, "wounded_fight", "true")
  assert_eq(eva:evaluate(), true, "healthy NPC returns true")
  assert_eq(update_calls, 1, "wound_manager:update() must NOT be called at health=0.85")
end)

-- ============================================================================
-- Case 5: state_mgr_weapon eva_state_mgr_weapon immediate wounded bypass
-- ============================================================================
case("R34_5_state_mgr_weapon_wounded_immediate_none_bypass", function()
  local env = make_env()
  load_script("gamedata/scripts/state_mgr_weapon.script", env)
  env.state_mgr_weapon = env

  local is_wounded = true
  local wpn = { __is_weapon = true, id = function() return 10 end }
  local npc = {
    active_item = function() return wpn end,
    best_weapon = function() return wpn end,
    wounded = function() return is_wounded end,
    weapon_strapped = function() return false end,
    weapon_unstrapped = function() return true end,
    is_weapon_going_to_be_strapped = function() return false end,
  }
  local st = {
    target_state = "wounded_heavy",
    animation = { states = { current_state = nil, anim_marker = nil } },
  }
  local eva = env.eva_state_mgr_weapon("eva_wpn", st)
  eva.object = npc

  assert_eq(eva:evaluate(), true, "wounded with active item and wounded_heavy must return true immediately")
  is_wounded = false
  assert_eq(eva:evaluate(), false, "non-wounded with active item and weapon=none must return false")
end)

-- ============================================================================
-- Case 6: state_mgr set_state same-state cease-fire hides weapon when goal=="none"
-- ============================================================================
case("R34_6_state_mgr_same_state_cease_fire_respects_weapon_none", function()
  local env = make_env()
  load_script("gamedata/scripts/state_mgr.script", env)

  local calls = {}
  local wpn = {
    __is_weapon = true,
    id = function() return 11 end,
    get_state = function() return 12 end,
  }
  local npc = {
    id = function() return 606 end,
    name = function() return "mono_606" end,
    alive = function() return true end,
    active_item = function() return wpn end,
    set_item = function(_, action_id, item)
      calls[#calls + 1] = { action_id = action_id, item = item }
    end,
    in_smart_cover = function() return false end,
  }
  local sm = setmetatable({
    npc = npc,
    target_state = "wounded_heavy",
    combat = false,
  }, { __index = env.state_manager })

  sm:set_state("wounded_heavy")
  assert_eq(#calls, 1, "wounded_heavy same-state ws==12 calls set_item once")
  assert_eq(calls[1].action_id, env.object.idle, "wounded_heavy calls object.idle")
  assert_eq(calls[1].item, nil, "wounded_heavy (weapon='none') must pass nil item to hide weapon")

  calls = {}
  sm.target_state = "threat_na"
  sm:set_state("threat_na")
  assert_eq(#calls, 1, "threat_na same-state ws==12 calls set_item once")
  assert_eq(calls[1].action_id, env.object.idle, "threat_na calls object.idle")
  assert_eq(calls[1].item, wpn, "threat_na (weapon='unstrapped') must keep active item")
end)

-- ============================================================================
-- Case 7: xr_wounded action_wounded:execute() sight type guard
-- ============================================================================
case("R34_7_wounded_execute_resets_mismatched_sight_type", function()
  local env = make_env()
  load_script("gamedata/scripts/xr_wounded.script", env)

  local sight_calls = {}
  local npc = {
    id = function() return 707 end,
    alive = function() return true end,
    health = 0.20,
    active_item = function() return nil end,
    in_smart_cover = function() return false end,
    wounded = function() return true end,
    movement_enabled = function() end,
    sight_params = function() return { m_object = nil, m_sight_type = env.look.point } end,
    set_sight = function(_, d, p, f)
      sight_calls[#sight_calls + 1] = { d = d, p = p, f = f }
    end,
  }
  env.db.storage[707] = {}
  env.utils.save_var(npc, "wounded_state", "wounded_heavy")

  local st = {
    wounded_set = true,
    use_medkit = false,
    autoheal = false,
    wound_manager = {
      can_use_medkit = false,
      update = function() end,
      eat_medkit = function() return false end,
    },
  }
  local act = env.action_wounded("wounded_act", st)
  act.object = npc
  act:execute()

  assert_eq(#sight_calls, 1, "mismatched sight_type must trigger set_sight")
  assert_eq(sight_calls[1].d, env.look.cur_dir, "must reset sight to look.cur_dir")
  assert_eq(sight_calls[1].p, nil, "must pass nil position")
  assert_eq(sight_calls[1].f, 0, "must pass 0 flag")
end)

print(string.format("SUMMARY: %d/%d PASS", passed, passed))

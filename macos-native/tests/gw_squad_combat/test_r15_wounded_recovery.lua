-- Regression tests for Round 15 wounded stalker stand-up & recovery fixes:
--   1. state_mgr_animation.script:
--      - eva_state_mgr_animation_locked ignores MARKER_IDLE (3) so animation_stop is never blocked behind locked_animation
--      - act_state_mgr_animation_stop:execute() force-resets stuck animation when anim_marker ~= nil and animation_count() == 0
--   2. xr_wounded.script:
--      - reset_wounded_state_mgr(npc, force_idle) clears animations, sets move.standing/move.stand, marks _wake_order,
--        resets state_mgr caches/flags/animstate/animation, and (when force_idle) sets "idle" + flush_updates(4)
--      - action_wounded:execute() when wounded_state == "nil" calls reset_wounded_state_mgr(npc, true) (not "hide_no_wpn")
--      - Cwound_manager:eat_medkit() calls reset_wounded_state_mgr(self.npc, true) and clears persistent bleeding (1 -> 100)
--      - action_wounded:finalize() calls reset_wounded_state_mgr(self.object, false) when alive and (not is_wounded or wounded/prisoner anim)
--   3. xr_help_wounded.script:
--      - consider_wounded_candidate validates wounded_already_selected owner and clears stale/dead/offline locks
--   4. Static & OpenXRay +2-local compile checks on all modified scripts
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_r15_wounded_recovery.lua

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
  local dx, dy, dz = self.x - (o.x or 0), self.y - (o.y or 0), self.z - (o.z or 0)
  return dx * dx + dy * dy + dz * dz
end
function V:distance_to(o)
  return math.sqrt(self:distance_to_sqr(o))
end

local function make_env(extra)
  local env
  env = {
    math = math,
    string = string,
    table = table,
    pairs = pairs,
    ipairs = ipairs,
    type = type,
    tostring = tostring,
    tonumber = tonumber,
    next = next,
    select = select,
    pcall = pcall,
    assert = assert,
    error = error,
    print = print,
    setmetatable = setmetatable,
    getmetatable = getmetatable,
    unpack = unpack,
    vector = function() return make_vec(0, 0, 0) end,
    vector_rotate_y = function(v) return make_vec(v.x, v.y, v.z) end,
    printf = function() end,
    callstack = function() end,
    get_console = function() return nil end,
    npc_update_profile_begin = function() return nil end,
    npc_update_profile_end = function() end,
    super = function() end,
    class = function(name)
      local cls = {}
      cls.__index = cls
      local mt = {
        __call = function(t, ...)
          local inst = setmetatable({}, t)
          if inst.__init then inst:__init(...) end
          return inst
        end,
      }
      setmetatable(cls, mt)
      env[name] = cls
      return function(parent)
        if parent then
          mt.__index = parent
        end
        return cls
      end
    end,
    property_evaluator = {},
    action_base = {
      initialize = function() end,
      execute = function() end,
      finalize = function() end,
      add_precondition = function() end,
      add_effect = function() end,
    },
    world_property = function(id, val) return { id = id, val = val } end,
    world_state = function()
      local ws = { props = {} }
      function ws:add_property(p) self.props[p.id] = p.val end
      return ws
    end,
  }
  env._G = env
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

local function make_planner_ctor(forced_action_id)
  return function()
    local p = { evaluators = {}, actions = {}, _init = true, _cur = forced_action_id }
    function p:setup(npc) self._npc = npc end
    function p:add_evaluator(id, ev) ev.object = self._npc; self.evaluators[id] = ev end
    function p:add_action(id, act)
      act.object = self._npc
      act.add_precondition = function() end
      act.add_effect = function() end
      self.actions[id] = act
    end
    function p:remove_action(id) self.actions[id] = nil end
    function p:evaluator(id) return self.evaluators[id] end
    function p:action(id) return self.actions[id] end
    function p:set_goal_world_state() end
    function p:initialized() return self._init end
    function p:current_action_id() return self._cur end
    function p:update()
      self._updates = (self._updates or 0) + 1
    end
    return p
  end
end

local function build_full_state_wounded_env()
  local now = 50000
  local frame = 1
  local db_storage = {}
  local released = {}
  local se_objs = {}
  local next_se = 9000

  local state_lib = {
    states = {
      idle = { weapon = "unstrapped", movement = 1, mental = 0, bodystate = 1, animstate = nil, animation = nil, fast_set = true },
      hide_no_wpn = { weapon = "none", movement = 1, mental = 1, bodystate = 0, animstate = nil, animation = nil, fast_set = true },
      wounded_heavy = { weapon = "none", movement = 1, mental = 1, bodystate = 0, animstate = nil, animation = "wounded_heavy", fast_set = true },
      wounded_heavy_2 = { weapon = "none", movement = 1, mental = 1, bodystate = 0, animstate = nil, animation = "wounded_heavy_2", fast_set = true },
      prisoner = { weapon = "none", movement = 1, mental = 1, bodystate = 0, animstate = nil, animation = "prisoner", fast_set = true },
    },
  }

  local anim_list = {
    animations = {
      wounded_heavy = {
        prop = { maxidle = 1, sumidle = 1, rnd = 100 },
        into = { [0] = { "wounded_in" } },
        idle = { [0] = "wounded_idle" },
        out = { [0] = { "wounded_out" } },
      },
      wounded_heavy_2 = {
        prop = { maxidle = 1, sumidle = 1, rnd = 100 },
        into = { [0] = { "wounded_in_2" } },
        idle = { [0] = "wounded_idle_2" },
        out = { [0] = { "wounded_out_2" } },
      },
      prisoner = {
        prop = { maxidle = 1, sumidle = 1, rnd = 100 },
        into = { [0] = { "prisoner_in" } },
        idle = { [0] = "prisoner_idle" },
        out = { [0] = { "prisoner_out" } },
      },
    },
  }

  local function stub_eval_cls()
    return function()
      return { evaluate = function() return true end }
    end
  end
  local function stub_act_cls()
    return function()
      return {
        add_precondition = function() end,
        add_effect = function() end,
        initialize = function() end,
        execute = function() end,
        finalize = function() end,
      }
    end
  end

  local env = make_env({
    time_global = function() return now end,
    device = function() return { frame = frame, precache_frame = 0 } end,
    move = { stand = 1, walk = 2, run = 3, standing = 1, crouch = 2 },
    anim = { free = 0, danger = 1, panic = 2 },
    body_state = { standing = 1, crouch = 2 },
    sight = { danger = 1 },
    look = { cur_dir = 0 },
    object = { idle = 0, fire1 = 1 },
    callback = { script_animation = 1 },
    stalker_ids = {
      property_alive = 1,
      property_enemy = 2,
      property_danger = 3,
      action_combat_planner = 101,
      action_danger_planner = 102,
      action_anomaly_planner = 103,
      action_alife_planner = 104,
      action_gather_items = 105,
    },
    xr_actions_id = { state_mgr = 200, alife = 210, stohe_meet_base = 300, animpoint_action = 400 },
    xr_evaluators_id = { state_mgr = 500, stohe_wounded_base = 600 },
    game_object = { enemy = 2, neutral = 1, friend = 0, level_path = 1 },
    xrs_facer = { actid_facer = 701, actid_steal_up_facer = 702 },
    xr_danger = { actid = 703 },
    MAX_COUNT_ID_SIZE = 65535,
    IsStalker = function() return true end,
    IsWeapon = function() return false end,
    character_community = function(n) return n._community or "stalker" end,
    action_planner = make_planner_ctor(nil),
    state_lib = state_lib,
    state_mgr_animation_list = anim_list,
    state_mgr_animstate_list = { animations = {} },
    state_mgr_weapon = {
      eva_state_mgr_weapon = stub_eval_cls(),
      eva_state_mgr_weapon_locked = stub_eval_cls(),
      eva_state_mgr_weapon_strapped = stub_eval_cls(),
      eva_state_mgr_weapon_strapped_now = stub_eval_cls(),
      eva_state_mgr_weapon_unstrapped = stub_eval_cls(),
      eva_state_mgr_weapon_unstrapped_now = stub_eval_cls(),
      eva_state_mgr_weapon_none = stub_eval_cls(),
      eva_state_mgr_weapon_none_now = stub_eval_cls(),
      eva_state_mgr_weapon_drop = stub_eval_cls(),
      eva_state_mgr_weapon_fire = stub_eval_cls(),
      act_state_mgr_weapon_unstrapp = stub_act_cls(),
      act_state_mgr_weapon_strapp = stub_act_cls(),
      act_state_mgr_weapon_none = stub_act_cls(),
      act_state_mgr_weapon_drop = stub_act_cls(),
      get_weapon = function() return nil end,
      weapon_locked = function() return false end,
      strappable_weapon = function() return true end,
    },
    state_mgr_movement = {
      eva_state_mgr_movement = stub_eval_cls(),
      eva_state_mgr_movement_walk = stub_eval_cls(),
      eva_state_mgr_movement_run = stub_eval_cls(),
      eva_state_mgr_movement_stand = stub_eval_cls(),
      eva_state_mgr_movement_stand_now = stub_eval_cls(),
      act_state_mgr_movement_walk = stub_act_cls(),
      act_state_mgr_movement_walk_turn = stub_act_cls(),
      act_state_mgr_movement_walk_search = stub_act_cls(),
      act_state_mgr_movement_run = stub_act_cls(),
      act_state_mgr_movement_run_turn = stub_act_cls(),
      act_state_mgr_movement_run_search = stub_act_cls(),
      act_state_mgr_movement_stand = stub_act_cls(),
      act_state_mgr_movement_stand_turn = stub_act_cls(),
      act_state_mgr_movement_stand_search = stub_act_cls(),
    },
    state_mgr_mental = {
      eva_state_mgr_mental = stub_eval_cls(),
      eva_state_mgr_mental_free = stub_eval_cls(),
      eva_state_mgr_mental_free_now = stub_eval_cls(),
      eva_state_mgr_mental_danger = stub_eval_cls(),
      eva_state_mgr_mental_danger_now = stub_eval_cls(),
      eva_state_mgr_mental_panic = stub_eval_cls(),
      eva_state_mgr_mental_panic_now = stub_eval_cls(),
      act_state_mgr_mental_free = stub_act_cls(),
      act_state_mgr_mental_danger = stub_act_cls(),
      act_state_mgr_mental_panic = stub_act_cls(),
    },
    state_mgr_bodystate = {
      eva_state_mgr_bodystate = stub_eval_cls(),
      eva_state_mgr_bodystate_crouch = stub_eval_cls(),
      eva_state_mgr_bodystate_standing = stub_eval_cls(),
      eva_state_mgr_bodystate_crouch_now = stub_eval_cls(),
      eva_state_mgr_bodystate_standing_now = stub_eval_cls(),
      act_state_mgr_bodystate_crouch = stub_act_cls(),
      act_state_mgr_bodystate_crouch_danger = stub_act_cls(),
      act_state_mgr_bodystate_standing = stub_act_cls(),
      act_state_mgr_bodystate_standing_free = stub_act_cls(),
    },
    state_mgr_direction = {
      eva_state_mgr_direction = stub_eval_cls(),
      eva_state_mgr_direction_search = stub_eval_cls(),
      act_state_mgr_direction_turn = stub_act_cls(),
      act_state_mgr_direction_search = stub_act_cls(),
      turn = function() end,
      look_position_type = function() return 0 end,
    },
    state_mgr_smartcover = {
      eva_state_mgr_smartcover = stub_eval_cls(),
      eva_state_mgr_smartcover_need = stub_eval_cls(),
      eva_state_mgr_in_smartcover = stub_eval_cls(),
      act_state_mgr_smartcover_enter = stub_act_cls(),
      act_state_mgr_smartcover_exit = stub_act_cls(),
    },
    state_mgr_smart_cover = {},
    xr_logic = { pick_section_from_condlist = function(_, _, s) return s end },
    xr_sound = { set_sound_play = function() end },
    gw_squad_combat = { wounded_health = function() return 20 end },
    utils = {
      to_str = tostring,
      load_var = function(n, k) return n._vars[k] end,
      save_var = function(n, k, v) n._vars[k] = v end,
      parse_syn_data = function() return {} end,
      parse_data = function(_, s)
        local out = {}
        for dist, value in (s or ""):gmatch("(%d+)|([^|]+)") do
          local st_name, snd = value:match("^([^@]+)@(.+)$")
          out[#out + 1] = { dist = tonumber(dist), state = st_name or value, sound = snd }
        end
        return out
      end,
      vector_cmp = function(a, b) return a and b and a.x == b.x and a.y == b.y and a.z == b.z end,
      send_to_nearest_accessible_vertex = function() end,
    },
    db = { actor = { _id = 0, id = function() return 0 end }, storage = db_storage },
    alife = function()
      return {
        create = function(_, sec)
          next_se = next_se + 1
          local se = { id = next_se, sec = sec }
          se_objs[se.id] = se
          return se
        end,
        object = function(_, id) return se_objs[id] end,
        release = function(_, se) if se then released[se.id] = true; se_objs[se.id] = nil end end,
      }
    end,
    alife_object = function(id) return se_objs[id] end,
    alife_release = function(se)
      if se then
        released[se.id] = true
        se_objs[se.id] = nil
        if se._owner and se._sec then se._owner._items[se._sec] = nil end
      end
    end,
    level = { object_by_id = function(id) return db_storage[id] and db_storage[id].object or nil end },
    CreateTimeEvent = function() end,
    RemoveTimeEvent = function() end,
  })

  env.math.mod = math.fmod
  env.state_mgr_animation = env
  env.state_mgr_animstate = env
  env.state_mgr_goap = env
  env.state_mgr = env
  env.xr_wounded = env

  load_in_env("gamedata/scripts/state_mgr_animation.script", env)
  load_in_env("gamedata/scripts/state_mgr_animstate.script", env)
  load_in_env("gamedata/scripts/state_mgr_goap.script", env)
  load_in_env("gamedata/scripts/state_mgr.script", env)
  load_in_env("gamedata/scripts/xr_wounded.script", env)

  local function make_npc(id, opts)
    opts = opts or {}
    local raw_bleeding = opts.bleeding or 0
    local npc_tbl = {
      _id = id,
      _name = "stalker_" .. tostring(id),
      _community = opts.community or "stalker",
      _vars = {},
      _items = {},
      _calls = {},
      _anim_count = opts.anim_count or 0,
      _wounded_flag = opts.wounded_flag == true,
      _movement_enabled = opts.movement_enabled ~= false,
      _can_trade = true,
      _can_talk = false,
      _body_state = nil,
      _movement_type = nil,
      _mental_state = nil,
      _callbacks = {},
      health = opts.health or 1.0,
      psy_health = opts.psy_health or 1.0,
    }
    local npc = setmetatable({}, {
      __index = function(_, k)
        if k == "bleeding" then return raw_bleeding end
        return npc_tbl[k]
      end,
      __newindex = function(_, k, v)
        if k == "bleeding" then
          -- Simulate OpenXRay bleeding setter: small value (1) only partially reduces heavy bleeding; 100 clears it.
          raw_bleeding = math.max(0, raw_bleeding - v)
          return
        end
        npc_tbl[k] = v
      end,
    })
    function npc:id() return self._id end
    function npc:name() return self._name end
    function npc:alive() return self.health > 0 end
    function npc:clsid() return 1 end
    function npc:see() return false end
    function npc:best_enemy() return nil end
    function npc:best_weapon() return nil end
    function npc:active_item() return nil end
    function npc:weapon_strapped() return true end
    function npc:weapon_unstrapped() return false end
    function npc:critically_wounded() return false end
    function npc:in_smart_cover() return false end
    function npc:is_body_turning() return false end
    function npc:target_movement_type() return self._movement_type or 1 end
    function npc:special_danger_move() return false end
    function npc:level_vertex_id() return 100 end
    function npc:game_vertex_id() return 10 end
    function npc:position() return make_vec(0, 0, 0) end
    function npc:direction() return make_vec(0, 0, 1) end
    function npc:inactualize_patrol_path() end
    function npc:set_path_type() end
    function npc:set_desired_position() end
    function npc:set_desired_direction() end
    function npc:set_sight() end
    function npc:set_item() end
    function npc:set_start_dialog() end
    function npc:restore_default_start_dialog() end
    function npc:set_health_ex(v) self.health = v end
    function npc:object(sec) return self._items[sec] end
    function npc:iterate_inventory(fn)
      for _, itm in pairs(self._items) do fn(nil, itm) end
    end
    function npc:animation_count() return self._anim_count end
    function npc:add_animation() self._anim_count = self._anim_count + 1 end
    function npc:clear_animations()
      self._anim_count = 0
      self._calls[#self._calls + 1] = "clear_animations"
    end
    function npc:set_body_state(v)
      self._body_state = v
      self._calls[#self._calls + 1] = "set_body_state:" .. tostring(v)
    end
    function npc:set_movement_type(v)
      self._movement_type = v
      self._calls[#self._calls + 1] = "set_movement_type:" .. tostring(v)
    end
    function npc:set_mental_state(v)
      self._mental_state = v
      self._calls[#self._calls + 1] = "set_mental_state:" .. tostring(v)
    end
    function npc:set_callback(cb, fn, obj) self._callbacks[cb] = { fn = fn, obj = obj } end
    function npc:wounded(v)
      if v ~= nil then self._wounded_flag = v end
      return self._wounded_flag
    end
    function npc:movement_enabled(v)
      if v ~= nil then self._movement_enabled = v end
      return self._movement_enabled
    end
    function npc:enable_trade() self._can_trade = true end
    function npc:disable_trade() self._can_trade = false end
    function npc:enable_talk() self._can_talk = true end
    function npc:disable_talk() self._can_talk = false end
    function npc:motivation_action_manager()
      return {
        initialized = function() return true end,
        current_action_id = function() return 210 end,
      }
    end
    return npc
  end

  local function setup_stalker(id, opts)
    local npc = make_npc(id, opts)
    local w_st = {}
    db_storage[id] = { object = npc, wounded = w_st }
    local sm = env.state_manager(npc)
    db_storage[id].state_mgr = sm
    env.init_wounded(npc, nil, "nil", w_st, "wounded")
    w_st.wound_manager = env.Cwound_manager(npc, w_st)
    w_st.wound_manager:update()
    local act = env.action_wounded("wounded", w_st)
    act.object = npc
    return npc, sm, w_st, act
  end

  return {
    env = env,
    db_storage = db_storage,
    se_objs = se_objs,
    released = released,
    setup_stalker = setup_stalker,
    advance_time = function(dt) now = now + (dt or 100); frame = frame + 1 end,
    add_medkit = function(npc, sec)
      next_se = next_se + 1
      local mid = next_se
      local itm = { id = function() return mid end, section = function() return sec end }
      npc._items[sec] = itm
      se_objs[mid] = { id = mid, sec = sec, _owner = npc, _sec = sec }
      return itm
    end,
  }
end

--------------------------------------------------------------------------------
-- 1. Repro Trace 1: eva_state_mgr_animation_locked ignores MARKER_IDLE (3) and
--    act_state_mgr_animation_stop:execute() force-resets stuck animation
--------------------------------------------------------------------------------
case("1_repro_trace1_animation_locked_marker_idle_and_stop_force_reset", function()
  local h = build_full_state_wounded_env()
  local npc, sm = h.setup_stalker(101, { health = 1.0 })

  -- Check GOAP graph wired real evaluator & action
  local eval_locked = sm.planner:evaluator(h.env.properties["animation_locked"])
  local act_stop = sm.planner:action(h.env.operators["animation_stop"])
  assert(eval_locked and act_stop, "state_mgr_goap must register animation_locked and animation_stop")

  -- MARKER_IDLE (3) must NOT lock animation_locked (otherwise animation_stop is blocked behind locked_animation)
  sm.animation.states.current_state = "wounded_heavy"
  sm.animation.states.target_state = "wounded_heavy"
  sm.animation.states.anim_marker = 3
  assert(eval_locked:evaluate() == false,
    "eva_state_mgr_animation_locked must return false for MARKER_IDLE (3)")

  -- MARKER_IN (1) and MARKER_OUT (2) still lock normally
  sm.animation.states.anim_marker = 1
  assert(eval_locked:evaluate() == true, "MARKER_IN (1) must remain locked")
  sm.animation.states.anim_marker = 2
  assert(eval_locked:evaluate() == true, "MARKER_OUT (2) must remain locked")
  sm.animation.states.anim_marker = nil
  assert(eval_locked:evaluate() == false, "nil anim_marker must not be locked")

  -- If animation_count() > 0 while playing out animation (MARKER_OUT = 2), execute() waits for callback
  sm.animation.states.current_state = "wounded_heavy"
  sm.animation.states.target_state = nil
  sm.animation.states.anim_marker = 2
  npc._anim_count = 1
  act_stop:execute()
  assert(sm.animation.states.anim_marker == 2 and sm.animation.states.current_state == "wounded_heavy",
    "act_state_mgr_animation_stop:execute() must not force-reset while animation_count() > 0")

  -- Lost callback / zero animation_count() with stuck anim_marker (2 or 3) -> execute() force-resets cleanly
  for _, stuck_marker in ipairs({ 2, 3 }) do
    sm.animation.states.current_state = "wounded_heavy"
    sm.animation.states.target_state = "wounded_heavy"
    sm.animation.states.anim_marker = stuck_marker
    sm.animstate.states.anim_marker = 3
    npc._anim_count = 0
    npc._calls = {}
    act_stop:execute()
    assert(sm.animation.states.current_state == nil, "force-reset must nil animation.states.current_state")
    assert(sm.animation.states.target_state == nil, "force-reset must nil animation.states.target_state")
    assert(sm.animation.states.anim_marker == nil, "force-reset must nil animation.states.anim_marker")
    assert(sm.animstate.states.anim_marker == nil, "set_control() must clear animstate anim_marker")
    assert(npc._calls[1] == "clear_animations", "force-reset via set_state(nil, true) must clear_animations")
  end
end)

--------------------------------------------------------------------------------
-- 2. Repro Trace 2: action_wounded:execute() when wounded_state == "nil"
--    calls reset_wounded_state_mgr(npc, true) instead of "hide_no_wpn"
--------------------------------------------------------------------------------
case("2_repro_trace2_execute_wounded_state_nil_resets_and_flushes_idle", function()
  local h = build_full_state_wounded_env()
  local npc, sm, w_st, act = h.setup_stalker(102, { health = 0.1, wounded_flag = true })
  act:initialize()

  -- Simulate stuck lying state + stale state_mgr caches when passive regen or script clears wounded_state
  sm.combat = true
  sm.alife = true
  sm.__last_planner_update = 49999
  sm.__animstate_eval_ttl = { result = false, expire = 99999 }
  sm.__eval_cache = { stale = true }
  sm.__api_cache = { stale = true }
  sm._end_eval._end_ttl = { result = false, expire = 99999 }
  sm._movement_eval._movement_ttl = { result = false, expire = 99999 }
  sm.animstate.states.current_state = "sit"
  sm.animstate.states.target_state = "sit"
  sm.animstate.states.anim_marker = 3
  sm.animation.states.current_state = "wounded_heavy"
  sm.animation.states.target_state = "wounded_heavy"
  sm.animation.states.anim_marker = 3
  npc._anim_count = 2
  npc._calls = {}

  -- External heal / recovery sets health = 1 and updates wound_manager -> wounded_state == "nil"
  npc.health = 1.0
  w_st.wound_manager:update()
  assert(h.env.utils.load_var(npc, "wounded_state") == "nil")
  local updates_before = sm.planner._updates or 0

  act:execute()

  assert(npc:wounded() == false, "wounded flag must be false")
  assert(npc:movement_enabled() == true, "movement_enabled must be true")
  assert(h.db_storage[102]._wake_order == true, "_wake_order must be set on recovery")
  assert(npc._body_state == h.env.move.standing, "body state must reset to move.standing")
  assert(npc._movement_type == h.env.move.stand, "movement type must reset to move.stand")
  assert(npc._anim_count == 0, "clear_animations must zero anim_count")
  assert(sm.combat == false and sm.alife == false, "sm.combat and sm.alife must be cleared")
  assert(sm.__last_planner_update == 50000 and sm.__animstate_eval_ttl == nil,
    "flush_updates must refresh __last_planner_update (got " .. tostring(sm.__last_planner_update) .. ") and clear animstate TTL")
  assert(sm._end_eval._end_ttl == nil and sm._movement_eval._movement_ttl == nil,
    "_end_eval and _movement_eval TTLs must be cleared")
  assert(next(sm.__eval_cache) == nil and next(sm.__api_cache) == nil,
    "__eval_cache and __api_cache must be cleared")
  assert(sm.animstate.states.current_state == nil and sm.animstate.states.target_state == nil and
    sm.animstate.states.anim_marker == nil, "animstate must be reset to nil")
  assert(sm.animation.states.current_state == nil and sm.animation.states.target_state == nil and
    sm.animation.states.anim_marker == nil, "animation must be reset to nil")
  assert(sm.target_state == "idle", "target_state must be 'idle', not 'hide_no_wpn': got " .. tostring(sm.target_state))
  assert((sm.planner._updates or 0) > updates_before, "flush_updates(4) must pump state_mgr planner")
end)

--------------------------------------------------------------------------------
-- 3. Repro Trace 3: Cwound_manager:eat_medkit() resets state_mgr to idle,
--    flushes updates, and clears persistent bleeding (1 -> 100)
--------------------------------------------------------------------------------
case("3_repro_trace3_eat_medkit_resets_state_mgr_and_clears_bleeding", function()
  local h = build_full_state_wounded_env()
  local npc, sm, w_st, act = h.setup_stalker(103, { health = 0.1, psy_health = 0.2, bleeding = 2.5 })
  h.add_medkit(npc, "medkit_script")
  act:initialize()

  sm.combat = true
  sm.alife = true
  sm.__last_planner_update = 49999
  sm.__animstate_eval_ttl = { result = false, expire = 99999 }
  sm._end_eval._end_ttl = { result = false, expire = 99999 }
  sm._movement_eval._movement_ttl = { result = false, expire = 99999 }
  sm.animation.states.current_state = "wounded_heavy"
  sm.animation.states.target_state = "wounded_heavy"
  sm.animation.states.anim_marker = 3
  sm.animstate.states.current_state = "sit"
  sm.animstate.states.anim_marker = 2
  h.db_storage[103].wounded_already_selected = 555

  w_st.use_medkit = true
  w_st.wound_manager:unlock_medkit()
  local updates_before = sm.planner._updates or 0

  -- Trigger eat_medkit via action_wounded:execute() L406 path
  act:execute()

  assert(npc.health == 1, "eat_medkit must restore full health")
  assert(npc.bleeding == 0, "eat_medkit bleeding 1 -> 100 fallback must clear persistent bleeding (got " .. tostring(npc.bleeding) .. ")")
  assert(npc.psy_health == 1, "eat_medkit must restore psy_health")
  assert(npc:object("medkit_script") == nil, "medkit_script must be consumed")
  assert(h.db_storage[103].wounded_already_selected == nil, "wounded_already_selected must be cleared")
  assert(h.db_storage[103]._wake_order == true, "_wake_order must be set")
  assert(npc:wounded() == false and npc:movement_enabled() == true, "wounded=false and movement_enabled=true")
  assert(npc._body_state == h.env.move.standing and npc._movement_type == h.env.move.stand,
    "eat_medkit must stand body/movement states up")
  assert(sm.combat == false and sm.alife == false, "sm.combat/alife must be cleared")
  assert(sm.animation.states.current_state == nil and sm.animation.states.anim_marker == nil,
    "eat_medkit must clear wounded animation")
  assert(sm.animstate.states.current_state == nil and sm.animstate.states.anim_marker == nil,
    "eat_medkit must clear animstate")
  assert(sm.target_state == "idle", "eat_medkit must transition to 'idle', not 'hide_no_wpn'")
  assert((sm.planner._updates or 0) > updates_before, "eat_medkit must flush state_mgr planner updates")
end)

--------------------------------------------------------------------------------
-- 4. Repro Trace 4: action_wounded:finalize() clears stuck wounded/prisoner
--    state_mgr for living NPCs, never sets idle, and never touches corpses
--------------------------------------------------------------------------------
case("4_repro_trace4_finalize_clears_living_wounded_anim_and_skips_corpse", function()
  local h = build_full_state_wounded_env()

  -- 4a: Living NPC already healed (is_wounded == false), finalize() clears stuck state_mgr without forcing target_state="idle"
  local npc1, sm1, w1, act1 = h.setup_stalker(104, { health = 0.1 })
  act1:initialize()
  npc1.health = 1.0
  w1.wound_manager:update()
  assert(h.env.is_wounded(npc1) == false)
  sm1.target_state = "raid" -- another scheme already picked next state
  sm1.combat = true
  sm1.__last_planner_update = 49999
  sm1.__animstate_eval_ttl = { result = false, expire = 99999 }
  sm1._end_eval._end_ttl = { result = false, expire = 99999 }
  sm1._movement_eval._movement_ttl = { result = false, expire = 99999 }
  sm1.animation.states.current_state = "wounded_heavy_2"
  sm1.animation.states.target_state = "wounded_heavy_2"
  sm1.animation.states.anim_marker = 3
  npc1._calls = {}
  h.db_storage[104]._wake_order = nil

  act1:finalize()

  assert(h.db_storage[104]._wake_order == true, "finalize() must set _wake_order for living recovered NPC")
  assert(sm1.combat == false and sm1.__last_planner_update == nil and sm1.__animstate_eval_ttl == nil and
    sm1._end_eval._end_ttl == nil and sm1._movement_eval._movement_ttl == nil,
    "finalize() must clear state_mgr flags, planner throttle, and evaluator TTLs")
  assert(sm1.animation.states.current_state == nil and sm1.animation.states.anim_marker == nil,
    "finalize() must reset state_mgr animations")
  assert(npc1._body_state == h.env.move.standing and npc1._movement_type == h.env.move.stand,
    "finalize() must reset body_state/movement_type to standing/stand")
  assert(sm1.target_state == "raid", "finalize() must pass force_idle=false so next scheme target_state is preserved")

  -- 4b: Living NPC still marked wounded momentarily, but current_state starts with "wounded" or "prisoner"
  for _, anim_name in ipairs({ "wounded_heavy", "prisoner" }) do
    local npc2, sm2, _, act2 = h.setup_stalker(105, { health = 0.1 })
    act2:initialize()
    assert(h.env.is_wounded(npc2) == true)
    sm2.animation.states.current_state = anim_name
    sm2.animation.states.target_state = anim_name
    sm2.animation.states.anim_marker = 3
    h.db_storage[105]._wake_order = nil

    act2:finalize()
    assert(sm2.animation.states.current_state == nil and sm2.animation.states.anim_marker == nil,
      "finalize() must clear stuck '" .. anim_name .. "' animation even if is_wounded was still true")
    assert(h.db_storage[105]._wake_order == true, "finalize() must set _wake_order on '" .. anim_name .. "' exit")
  end

  -- 4c: Dead NPC -> finalize() must NOT call reset_wounded_state_mgr (no clear_animations / standing corpse)
  local npc3, sm3, _, act3 = h.setup_stalker(106, { health = 0.1 })
  act3:initialize()
  sm3.animation.states.current_state = "wounded_heavy"
  sm3.animation.states.anim_marker = 3
  npc3.health = 0 -- killed
  npc3._calls = {}
  h.db_storage[106]._wake_order = nil

  act3:finalize()
  assert(sm3.animation.states.current_state == "wounded_heavy",
    "finalize() must NOT reset state_mgr animations on a corpse")
  assert(h.db_storage[106]._wake_order == nil, "finalize() must NOT set _wake_order on a corpse")
  for _, c in ipairs(npc3._calls) do
    assert(c ~= "clear_animations" and not c:find("^set_body_state"),
      "finalize() must not call clear_animations or set_body_state on a corpse: " .. c)
  end
end)

--------------------------------------------------------------------------------
-- 5. Stale wounded_already_selected recovery in xr_help_wounded.script
--------------------------------------------------------------------------------
case("5_xr_help_wounded_stale_wounded_already_selected_recovery", function()
  local se_objects = { [10] = { id = 10 }, [20] = { id = 20 }, [30] = { id = 30 } }
  local db_storage = {}

  local function make_stalker(id, alive, wounded, pos_x)
    return {
      _id = id,
      _alive = alive,
      _wounded = wounded,
      _pos = make_vec(pos_x or 0, 0, 0),
      id = function(s) return s._id end,
      name = function(s) return "sim_default_stalker_" .. tostring(s._id) end,
      character_community = function() return "stalker" end,
      alive = function(s) return s._alive end,
      wounded = function(s) return s._wounded end,
      get_visual_name = function() return "stalker_regular" end,
      best_enemy = function() return nil end,
      best_danger = function() return nil end,
      relation = function() return 0 end,
      position = function(s) return s._pos end,
      accessible = function() return true end,
      level_vertex_id = function(s) return s._id * 10 end,
    }
  end

  local helper = make_stalker(10, true, false, 0)
  local patient = make_stalker(20, true, true, 3)
  local old_helper = make_stalker(30, false, false, 5) -- dead helper

  local env = make_env({
    time_global = function() return 10000 end,
    MAX_U32_TYPE_SIZE = 4294967295,
    MAX_COUNT_ID_SIZE = 65535,
    IsStalker = function() return true end,
    IsWounded = function(o) return o and o.wounded and o:wounded() == true end,
    game_object = { enemy = 2, level_path = 1 },
    danger_object = { grenade = 0 },
    ini_file = function()
      return {
        r_bool_ex = function(_, _, k) return k == "help_in_combat" or k == "use_new_anim" end,
        r_float_ex = function(_, _, k) return k == "anim_combat_type" and 2 or 1 end,
      }
    end,
    alun_utils = { collect_sections = function() return {} end },
    xr_danger = { has_danger = function() return false end },
    xr_conditions = { is_npc_explorer = function() return false end },
    gw_squad_combat = { fighting_now = function() return false end, squad_fighting = function() return false end },
    state_mgr = { get_state = function() return "idle" end, set_state = function() end },
    get_object_squad = function() return nil end,
    level = { vertex_id = function() return 200 end },
    alife = function() return { object = function(_, id) return se_objects[id] end } end,
    alife_object = function(id) return se_objects[id] end,
    utils = {
      vector_copy_by_val = function(v) return make_vec(v.x, v.y, v.z) end,
      level_vertex_position = function() return make_vec(3, 0, 0) end,
    },
    db = { OnlineStalkers = { 10, 20 }, storage = db_storage },
  })
  load_in_env("gamedata/scripts/xr_help_wounded.script", env)

  local function run_eval(lock_val, old_helper_setup)
    local st = { help_wounded_enabled = true }
    db_storage[10] = { object = helper, help_wounded = st }
    db_storage[20] = { object = patient, wounded = { not_for_help = false }, wounded_already_selected = lock_val }
    if old_helper_setup then
      old_helper_setup()
    else
      db_storage[30] = nil
    end
    local ev = env.evaluator_wounded_exist("wounded_exist", st, helper)
    ev.object = helper
    return ev:evaluate(), st
  end

  -- 5a: Dead helper lock -> cleared and patient selected
  local ok1, st1 = run_eval(30, function()
    old_helper._alive = false
    db_storage[30] = { object = old_helper, help_wounded = { selected_id = 20 } }
  end)
  assert(ok1 == true and st1.selected_id == 20 and db_storage[20].wounded_already_selected == 10,
    "dead helper lock must be cleared and patient re-selected")

  -- 5b: Offline/missing helper storage lock -> cleared and patient selected
  local ok2, st2 = run_eval(999, nil)
  assert(ok2 == true and st2.selected_id == 20 and db_storage[20].wounded_already_selected == 10,
    "missing/offline helper lock must be cleared and patient re-selected")

  -- 5c: Helper alive but dropped/changed selected_id -> cleared and patient selected
  local ok3, st3 = run_eval(30, function()
    old_helper._alive = true
    db_storage[30] = { object = old_helper, help_wounded = { selected_id = nil } }
  end)
  assert(ok3 == true and st3.selected_id == 20 and db_storage[20].wounded_already_selected == 10,
    "abandoned helper lock (selected_id ~= patient) must be cleared and patient re-selected")

  -- 5d: Valid alive helper actively targeting patient -> lock preserved, new helper skips
  local ok4, st4 = run_eval(30, function()
    old_helper._alive = true
    db_storage[30] = { object = old_helper, help_wounded = { selected_id = 20 } }
  end)
  assert(ok4 == false and st4.selected_id == nil and db_storage[20].wounded_already_selected == 30,
    "valid active helper lock must be respected")
end)

--------------------------------------------------------------------------------
-- 6. Static checks: pure CRLF, luajit loadfile, OpenXRay +2 local wrapper < 198
--------------------------------------------------------------------------------
case("6_static_crlf_and_openxray_local_limit", function()
  local targets = {
    "gamedata/scripts/state_mgr_animation.script",
    "gamedata/scripts/xr_wounded.script",
    "gamedata/scripts/xr_help_wounded.script",
  }
  for _, path in ipairs(targets) do
    local fh = assert(io.open(path, "rb"))
    local data = fh:read("*a")
    fh:close()

    local crlf = 0
    for _ in string.gmatch(data, "\r\n") do crlf = crlf + 1 end
    local lf_only, cr_only = 0, 0
    for i = 1, #data do
      local b = string.byte(data, i)
      if b == 10 and (i == 1 or string.byte(data, i - 1) ~= 13) then
        lf_only = lf_only + 1
      elseif b == 13 and (i == #data or string.byte(data, i + 1) ~= 10) then
        cr_only = cr_only + 1
      end
    end
    assert(crlf > 0 and lf_only == 0 and cr_only == 0,
      string.format("%s must be pure CRLF (crlf=%d lf_only=%d cr_only=%d)", path, crlf, lf_only, cr_only))

    local col0 = 0
    for line in string.gmatch(data, "([^\r\n]+)") do
      if string.match(line, "^local%s+") then col0 = col0 + 1 end
    end
    assert(col0 + 2 < 198, string.format("%s top-level locals+2=%d >= 198", path, col0 + 2))

    assert(loadfile(path), "loadfile failed for " .. path)
    local fn, err = loadstring("local function _xr_wrap(_p0, _p1)\n" .. data .. "\nend")
    assert(fn, "OpenXRay +2 local wrapper compile failed for " .. path .. ": " .. tostring(err))
  end
end)

print(string.format("\nSUMMARY: %d passed, %d failed", passed, failed))
assert(failed == 0, "R15 wounded recovery tests failed")

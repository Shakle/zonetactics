-- Focused unit tests for NPC door system & #104 / R31 regression
-- Usage (from repo root):
--   luajit macos-native/tests/test_doors_fallback_104.lua < /dev/null

local Vec = {}
Vec.__index = Vec
local function make_vec(x, y, z)
  return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, Vec)
end
function Vec:distance_to_sqr(o)
  local dx = self.x - (o.x or 0)
  local dy = self.y - (o.y or 0)
  local dz = self.z - (o.z or 0)
  return dx * dx + dy * dy + dz * dz
end

local function make_env(extra)
  local env
  env = {
    _VERSION = _VERSION,
    assert = assert, error = error, ipairs = ipairs, pairs = pairs, next = next,
    tonumber = tonumber, tostring = tostring, type = type, pcall = pcall,
    setmetatable = setmetatable, getmetatable = getmetatable, rawget = rawget, rawset = rawset,
    math = math, string = string, table = table,
    printf = function() end,
    SendScriptCallback = function() end,
    RegisterScriptCallback = function() end,
    UnregisterScriptCallback = function() end,
    super = function() end,
    object_binder = { __init = function() end, update = function() end, net_destroy = function() end },
    vector = function() return make_vec(0, 0, 0) end,
    IsStalker = function(o) return o and o._is_stalker == true end,
    IsMonster = function(o) return o and o._is_monster == true end,
    callback = {},
  }
  env.class = function(cname)
    local cls = {}
    cls.__index = cls
    local mt = {
      __call = function(c, ...)
        local obj = setmetatable({}, c)
        if obj.__init then obj:__init(...) end
        return obj
      end,
    }
    setmetatable(cls, mt)
    env[cname] = cls
    return function(parent)
      if type(parent) == "table" then mt.__index = parent end
      return cls
    end
  end
  if extra then
    for k, v in pairs(extra) do env[k] = v end
  end
  env._G = env
  return env
end

local function load_script(path, env)
  local chunk = assert(loadfile(path))
  setfenv(chunk, env)
  chunk()
  return env
end

local passed = 0
local function case(name, fn)
  fn()
  passed = passed + 1
  print("PASS " .. name)
end

local function make_door_fixture(id, pos, opts)
  opts = opts or {}
  local f = {
    id = id,
    pos = pos,
    uses = 0,
    ignore_dyn = false,
    ignore_dyn_calls = {},
    fixed = opts.fixed or false,
    fix_calls = 0,
    release_calls = 0,
    on_open_calls = 0,
    on_close_calls = 0,
    angle = opts.angle or 0,
    axis_args = {},
    low_limits = opts.low_limits or 0,
    hi_limits = opts.hi_limits or 1.5,
    try_switch_result = (opts.try_switch_result == nil) and true or opts.try_switch_result,
    last_fastcall = nil,
    unregistered = 0,
    locked_for_npc = false,
  }
  local door_st = {
    not_for_npc = opts.not_for_npc == true,
    locked = opts.locked == true,
    closed = (opts.closed == nil) and true or opts.closed,
    no_force = opts.no_force == true,
    hit_on_bone = opts.hit_on_bone or {},
    ini = opts.ini,
    slider = opts.slider == true,
    __has_center = opts.has_center == true,
  }
  local ph_element = {
    is_fixed = function() return f.fixed end,
    fix = function() f.fixed = true; f.fix_calls = f.fix_calls + 1 end,
    release_fixed = function() f.fixed = false; f.release_calls = f.release_calls + 1 end,
  }
  local ph_shell = {
    get_element_by_bone_name = function() return ph_element end,
    get_joint_by_bone_name = function() return f.joint end,
  }
  local ph_obj = {
    set_door_ignore_dynamics = function()
      f.ignore_dyn = true
      f.ignore_dyn_calls[#f.ignore_dyn_calls + 1] = true
    end,
    unset_door_ignore_dynamics = function()
      f.ignore_dyn = false
      f.ignore_dyn_calls[#f.ignore_dyn_calls + 1] = false
    end,
  }
  local door_obj = {
    id = function() return id end,
    name = function() return "door_" .. tostring(id) end,
    set_fastcall = function(_, fn, obj) f.last_fastcall = { fn = fn, obj = obj } end,
    get_physics_shell = function() return ph_shell end,
    get_physics_object = function() return ph_obj end,
    on_door_is_open = function() f.on_open_calls = f.on_open_calls + 1 end,
    on_door_is_closed = function() f.on_close_calls = f.on_close_calls + 1 end,
    set_tip_text = function() end,
    set_nonscript_usable = function() end,
    unregister_door_for_npc = function() f.unregistered = f.unregistered + 1 end,
    register_door_for_npc = function() end,
    is_door_locked_for_npc = function() return f.locked_for_npc end,
    lock_door_for_npc = function() f.locked_for_npc = true end,
    unlock_door_for_npc = function() f.locked_for_npc = false end,
    position = function() return f.pos end,
    center = function() return f.pos end,
    get_visual_name = function() return opts.visual or "dynamics\\door\\door_wood_small" end,
  }
  f.joint = {
    set_max_force_and_velocity = function() end,
    get_limits = function(_, lo, hi) return f.low_limits, f.hi_limits end,
    get_axis_angle = function(_, axis)
      f.axis_args[#f.axis_args + 1] = axis
      return f.angle
    end,
  }
  local door_act = {
    object = door_obj,
    st = door_st,
    show_tips = false,
    initialized = true,
    joint = f.joint,
    low_limits = f.low_limits,
    hi_limits = f.hi_limits,
    block = false,
    try_switch = function(s)
      if not f.try_switch_result then return false end
      f.uses = f.uses + 1
      s.st.closed = not s.st.closed
      if opts.on_switch then opts.on_switch(s) end
      return true
    end,
  }
  door_st.door_action = door_act
  f.st = door_st
  f.act = door_act
  f.obj = door_obj
  return f
end

local function make_rig(initial_tg, door_opts)
  local rig = {
    tg = initial_tg or 0,
    actor_pos = make_vec(20, 0, 0),
    actor_alive = true,
    door_pos = make_vec(0, 0, 2.0),
    npc_pos = make_vec(0, 0, 0),
    npc_enemy = nil,
    npc_alive = true,
    npc_in_frustum = false,
    game_time = 100,
  }
  local d1 = make_door_fixture(901, rig.door_pos, door_opts or { no_force = true })
  local env
  env = make_env({
    time_global = function() return rig.tg end,
    device = function() return { time_global = function() return rig.tg end, precache_frame = 0 } end,
    game = { get_game_time = function() return rig.game_time end },
    db = {
      actor = {
        id = function() return 0 end,
        position = function() return rig.actor_pos end,
        alive = function() return rig.actor_alive end,
      },
      level_doors = { [901] = rig.door_pos },
      storage = {
        [901] = { ph_door = d1.st, activation_game_time = 0 },
        [4000] = {},
      },
      OnlineStalkers = {},
    },
    xr_sound = { update = function() end, set_sound_play = function() end, stop_sounds_by_id = function() end },
    xr_meet = { process_npc_usability = function() end },
    sr_light = { check_light = function() end },
    xr_combat_ignore = { fighting_with_actor_npcs = {} },
    stalker_generic = { update_invulnerability = function() end },
    npc_update_profile_begin = function() return nil end,
    npc_update_profile_end = function() end,
    get_object_squad = function() return nil end,
    get_console = function() return nil end,
    npc_in_actor_frustrum = function() return rig.npc_in_frustum end,
    alife_storage_manager = { get_state = function() return {} end },
    trade_manager = { on_npc_death = function() end },
  })
  local pd_env = make_env({
    time_global = function() return rig.tg end,
    game = env.game,
    db = env.db,
    xr_sound = env.xr_sound,
    xr_logic = env.xr_logic or {
      try_switch_to_another_section = function() return false end,
      switch_to_section = function() return true end,
      pick_section_from_condlist = function(_, _, cl) return cl end,
      assign_storage_and_bind = function(_, _, _, _) return {} end,
      cfg_get_switch_conditions = function() return {} end,
      cfg_get_condlist = function() return nil end,
      subscribe_action_for_events = function() end,
    },
    utils = { parse_data_1v = function() return {} end },
    IsStalker = env.IsStalker,
    IsMonster = env.IsMonster,
  })
  load_script("gamedata/scripts/ph_door.script", pd_env)
  setmetatable(d1.act, { __index = pd_env.action_door })
  env.ph_door = pd_env

  load_script("gamedata/scripts/xr_motivator.script", env)

  local npc = {
    _is_stalker = true,
    id = function() return 4000 end,
    name = function() return "test_npc" end,
    alive = function() return rig.npc_alive end,
    best_enemy = function() return rig.npc_enemy end,
    position = function() return rig.npc_pos end,
    game_vertex_id = function() return 1 end,
    level_vertex_id = function() return 100 end,
    motivation_action_manager = function() return nil end,
    is_talking = function() return false end,
    set_tip_text_default = function() end,
  }
  env.db.storage[4000].object = npc
  local binder = env.motivator_binder(npc)
  binder.object = npc
  binder.st = env.db.storage[4000]

  rig.env = env
  rig.pd = pd_env
  rig.d1 = d1
  rig.door_st = d1.st
  rig.door_act = d1.act
  rig.npc = npc
  rig.binder = binder
  return rig
end

-- (a) Near living NPC opens closed unlocked door (including startup tg near 0)
case("104_a_near_npc_opens_closed_unlocked_door", function()
  local r = make_rig(0)
  r.binder:update(16)
  assert(r.door_st.closed == false and r.d1.uses == 1,
    "near living NPC must open closed unlocked door even at tg=0")
  assert(r.binder.opened_doors[901] == r.pd.AUTO_CLOSE_DELAY_MS,
    "opened_doors must track sliding 25s hold timer")
  assert(r.door_st.__npc_opened == true, "must mark __npc_opened")
end)

-- (b) Combat NPC opens closed unlocked door from 4.2m XZ
case("104_b_combat_npc_opens_closed_unlocked_door", function()
  local r = make_rig(10000)
  r.actor_pos = make_vec(200, 0, 200)
  r.npc_pos = make_vec(0, 0, -2.2) -- 4.2m XZ from door (0,0,2.0)
  r.npc_enemy = { id = function() return 5000 end, alive = function() return true end }
  r.binder:update(16)
  assert(r.door_st.closed == false and r.d1.uses == 1,
    "combat NPC within 4.5m XZ must open closed unlocked door on near cadence")
end)

-- (c) locked / not_for_npc stays closed
case("104_c_locked_and_not_for_npc_stay_closed", function()
  local r1 = make_rig(10000, { locked = true })
  r1.binder:update(16)
  assert(r1.door_st.closed == true and r1.d1.uses == 0, "locked door must stay closed")

  local r2 = make_rig(10000, { not_for_npc = true })
  r2.binder:update(16)
  assert(r2.door_st.closed == true and r2.d1.uses == 0, "not_for_npc door must stay closed")
end)

-- (d) Instant mid-close reversal + 250ms open debounce + 1500ms close cooldown
case("104_d_mid_close_reversal_and_cooldowns", function()
  local r = make_rig(20000, { no_force = false, angle = 0.5 })
  r.door_act:close_door(true)
  assert(r.door_st.__last_toggle_tg == 20000 and r.door_act.block == true)
  -- Immediately re-opened by NPC (no 1500ms wait after close!)
  r.tg = 20050
  r.binder:update(16)
  assert(r.door_st.closed == false and r.d1.uses == 1,
    "NPC must open closed door immediately without waiting 1500ms after close_door")

  -- Mid-close reversal when st.closed == false and self.block == true
  r.door_act.block = true
  r.door_act.__active_swing_kind = "close"
  r.tg = 20100
  local rev = r.door_act:request_open_for_npc(20100, 25000)
  assert(rev == true and r.door_act.block == false and r.door_act.__active_swing_kind == "open",
    "mid-close door must reverse open immediately")

  -- Close respects 1500ms close cooldown
  r.door_st.__hold_until_tg = 20000
  r.binder.opened_doors[901] = 20000
  r.npc_pos = make_vec(0, 0, -10.0)
  r.tg = 20800
  r.binder:update(16)
  assert(r.door_st.closed == false, "close cooldown must hold until 1500ms after last toggle")
  r.tg = 21650
  r.binder:update(16)
  assert(r.door_st.closed == true and r.binder.opened_doors[901] == nil,
    "door must close once 1500ms close cooldown expires")
end)

-- (e) Sliding 25s close defer for actor (6m) & ally (6m) & combat NPC (12m), then close
case("104_e_sliding_close_defer_and_combat_hold", function()
  local r = make_rig(30000)
  r.binder:update(16) -- opens at 30000, hold_until = 55000
  assert(r.door_st.closed == false and r.d1.uses == 1 and r.binder.opened_doors[901] == 55000)

  -- Primary NPC leaves (>6m), actor stands 5.0m away -> slides hold by +25s
  r.npc_pos = make_vec(0, 0, -10.0)
  r.actor_pos = make_vec(0, 0, 7.0) -- 5.0m XZ from door (0,0,2)
  r.tg = 55500
  r.binder:update(16)
  assert(r.door_st.closed == false and r.door_st.__hold_until_tg == 80500,
    "actor within 6.0m XZ must defer close by 25s")

  -- Move actor away, place living combat NPC 10.0m away -> still held!
  r.actor_pos = make_vec(40, 0, 0)
  r.env.db.storage[4001] = {
    object = {
      _is_stalker = true,
      alive = function() return true end,
      position = function() return make_vec(0, 0, 12.0) end, -- 10.0m XZ from door
      best_enemy = function() return { id = function() return 99 end } end,
    },
  }
  r.env.db.OnlineStalkers = { 4001 }
  r.tg = 81000
  r.binder:update(16)
  assert(r.door_st.closed == false and r.door_st.__hold_until_tg == 106000,
    "OnlineStalkers fast-path combat NPC within 12m must hold door open")

  -- Move combat NPC out of range and advance past hold timer -> closes cleanly
  r.env.db.storage[4001].object.position = function() return make_vec(0, 0, 20.0) end
  r.tg = 107000
  r.binder:update(16)
  assert(r.door_st.closed == true and r.d1.uses == 2 and r.binder.opened_doors[901] == nil,
    "door must close cleanly once actor and nearby/combat NPCs clear")
end)

-- (f) Far-lane skips; medium lane uses run_medium (800ms); nil opened_doors recreated
case("104_f_far_lane_skips_and_medium_lane_uses_run_medium", function()
  local r = make_rig(40000)
  r.actor_pos = make_vec(150, 0, 150) -- >80m, outside frustum -> far
  r.binder:update(16)
  assert(r.door_st.closed == true and r.d1.uses == 0, "far-lane NPC must skip door scan")

  r.actor_pos = make_vec(60, 0, 0) -- medium lane
  r.binder.opened_doors = nil
  r.binder.__npc_medium_interval = 800
  r.binder.__npc_medium_next = 40800
  r.binder:update(16)
  assert(r.door_st.closed == true and r.d1.uses == 0, "medium-lane NPC waits for run_medium")
  r.tg = 40800
  r.binder:update(16)
  assert(r.door_st.closed == false and r.d1.uses == 1 and type(r.binder.opened_doors) == "table",
    "medium-lane NPC opens door on run_medium and recreates nil opened_doors")
end)

-- (g) Direct use_callback: NPC never toggles open door closed; actor always bypasses cooldown; no __eq
case("104_g_direct_use_callback_idempotency_and_actor_override", function()
  local r = make_rig(50000)
  local no_eq_mt = { __eq = function() error("No such operator defined") end }
  setmetatable(r.env.db.actor, no_eq_mt)
  r.env.db.actor.id = function() return 0 end
  local actor_wrapper = setmetatable({ id = function() return 0 end }, no_eq_mt)
  local other_npc = setmetatable({ _is_stalker = true, id = function() return 4001 end }, no_eq_mt)

  r.door_act:use_callback(r.door_act.object, other_npc)
  assert(r.door_st.closed == false and r.d1.uses == 1)

  -- NPC calling use_callback on already-open door must NOT close it!
  r.tg = 50169
  r.door_act:use_callback(r.door_act.object, other_npc)
  assert(r.door_st.closed == false and r.d1.uses == 1,
    "non-actor NPC use_callback on open door must extend hold, NOT toggle closed")

  -- nil-initiator within 1500ms ignored
  r.tg = 50300
  r.door_act:use_callback(r.door_act.object, nil)
  assert(r.door_st.closed == false and r.d1.uses == 1)

  -- Player manual Use bypasses cooldown immediately
  r.tg = 50400
  r.door_act:use_callback(r.door_act.object, actor_wrapper)
  assert(r.door_st.closed == true and r.d1.uses == 2 and r.door_st.__actor_closing_tg == 50400)

  -- 100ms after player close, NPC must NOT undo player's manual close
  r.tg = 50500
  r.door_act:use_callback(r.door_act.object, other_npc)
  assert(r.door_st.closed == true and r.d1.uses == 2)

  -- 1600ms after player close: still within 2000ms ACTOR_CLOSE_GRACE_MS -> stays closed
  r.tg = 52000
  r.door_act:use_callback(r.door_act.object, other_npc)
  assert(r.door_st.closed == true and r.d1.uses == 2)

  -- After 2000ms ACTOR_CLOSE_GRACE_MS, NPC can open again
  r.tg = 52500
  r.door_act:use_callback(r.door_act.object, other_npc)
  assert(r.door_st.closed == false and r.d1.uses == 3)
end)

-- (h) Tall top-pivoted pri_a16 door + 2D XZ distance + asymmetric Y filter
case("104_h_tall_top_pivoted_door_xz_and_asymmetric_y", function()
  local r = make_rig(10000, { no_force = true, has_center = false })
  r.door_pos.x, r.door_pos.y, r.door_pos.z = 0, 2.17, 2.0
  -- 2nd floor (+2.72m above pivot): MUST NOT open
  r.npc_pos = make_vec(0, 4.89, 2.0)
  r.binder:update(16)
  assert(r.door_st.closed == true, "2nd floor NPC (+2.72m) must NOT open door")
  -- Basement (-5.67m): MUST NOT open
  r.tg = 10300
  r.npc_pos = make_vec(0, -3.50, 2.0)
  r.binder:update(16)
  assert(r.door_st.closed == true, "basement NPC must NOT open door")
  -- Ground courtyard exterior (y=-0.55 -> dy=-2.72m, 3.0m XZ away!): MUST open!
  r.tg = 10600
  r.npc_pos = make_vec(0, -0.55, -1.0)
  r.binder:update(16)
  assert(r.door_st.closed == false, "courtyard NPC (dy=-2.72m, 3.0m XZ) MUST open tall top-pivoted door")

  -- With center() (y=0.87): accepts -1.5m (y=-0.63), rejects +2.5m (y=3.37) and -3.5m (y=-2.63)
  local r2 = make_rig(10000, { no_force = true, has_center = true })
  r2.door_pos.x, r2.door_pos.y, r2.door_pos.z = 0, 0.87, 2.0
  r2.npc_pos = make_vec(0, 3.37, 2.0)
  r2.binder:update(16)
  assert(r2.door_st.closed == true, "center mode must reject +2.5m")
  r2.tg = 10300
  r2.npc_pos = make_vec(0, -2.63, 2.0)
  r2.binder:update(16)
  assert(r2.door_st.closed == true, "center mode must reject -3.5m")
  r2.tg = 10600
  r2.npc_pos = make_vec(0, -0.63, 2.0)
  r2.binder:update(16)
  assert(r2.door_st.closed == false, "center mode must accept -1.5m")
end)

-- (i) Paired double doors: sibling open, no blind-toggle self-slam, coordinated close, player F closes both
case("104_i_paired_double_doors_and_xr_conditions", function()
  local r = make_rig(10000, { no_force = true })
  local d2 = make_door_fixture(902, make_vec(1.8, 0, 2.0), { no_force = true })
  setmetatable(d2.act, { __index = r.pd.action_door })
  r.env.db.level_doors[902] = d2.pos
  r.env.db.storage[902] = { ph_door = d2.st, activation_game_time = 0 }

  -- NPC opens L -> R also opens!
  r.npc_pos = make_vec(-0.5, 0, 0.5)
  r.binder:update(16)
  assert(r.door_st.closed == false and d2.st.closed == false,
    "opening left double-door leaf must also open unlocked right sibling")

  -- xr_conditions.is_door_blocked_by_npc returns false when closed, true when held open
  local cond_env = make_env({ db = r.env.db, ph_door = r.pd })
  load_script("gamedata/scripts/xr_conditions.script", cond_env)
  assert(cond_env.is_door_blocked_by_npc(nil, r.d1.obj) == true, "open held door must report blocked=true")
  -- Temporarily test closed state
  d2.st.closed = true
  assert(cond_env.is_door_blocked_by_npc(nil, d2.obj) == false, "closed door must report blocked=false (never block sibling!)")
  d2.st.closed = false

  -- Hold open when NPC stands near R only (far from L)
  r.npc_pos = make_vec(0, 0, -10.0)
  r.actor_pos = make_vec(3.0, 0, 2.0) -- near R (1.2m from R, 3.0m from L)
  r.tg = 36000
  r.binder:update(16)
  assert(r.door_st.closed == false and d2.st.closed == false, "activity near sibling R must hold L & R open")

  -- Move actor away and expire -> both close together
  r.actor_pos = make_vec(50, 0, 0)
  r.tg = 62000
  r.binder:update(16)
  assert(r.door_st.closed == true and d2.st.closed == true, "both sibling leaves must close together when clear")

  -- Player opens L then closes L -> stamps __actor_closing_tg on BOTH L and R
  r.tg = 70000
  r.door_act:use_callback(r.d1.obj, r.env.db.actor)
  d2.st.closed = false
  r.tg = 70100
  r.door_act:use_callback(r.d1.obj, r.env.db.actor)
  assert(r.door_st.__actor_closing_tg == 70100 and d2.st.__actor_closing_tg == 70100,
    "player closing L must stamp __actor_closing_tg on sibling R too")
end)

-- (j) on_game_timer deferral in action_door:update()
case("104_j_on_game_timer_deferral", function()
  local r = make_rig(10000, { no_force = true, closed = false })
  r.pd.xr_logic.try_switch_to_another_section = function() return false end
  r.door_st.__hold_until_tg = 25000
  r.game_time = 150
  r.tg = 15000
  r.door_act:update(16)
  assert(r.env.db.storage[901].activation_game_time == 150,
    "action_door:update must refresh activation_game_time while held open")

  -- Expire hold and ensure nobody is near -> stops refreshing
  r.tg = 30000
  r.game_time = 200
  r.actor_pos = make_vec(50, 0, 0)
  r.npc_pos = make_vec(-50, 0, 0)
  r.door_act:update(16)
  assert(r.env.db.storage[901].activation_game_time == 150,
    "action_door:update must stop refreshing activation_game_time once clear & expired")
end)

-- (k) hit_on_bone firefight guard + locked padlock preservation
case("104_k_hit_on_bone_firefight_guard_and_padlock", function()
  local switched_to = nil
  local r = make_rig(10000, {
    no_force = false,
    closed = false,
    hit_on_bone = { [1] = { state = "ph_door@free" }, [2] = { state = "ph_door@free" } },
  })
  r.pd.xr_logic.switch_to_section = function(_, _, sec) switched_to = sec; return true end
  local shooter = { _is_stalker = true, id = function() return 4001 end }
  r.door_act:hit_callback(r.d1.obj, 10, nil, shooter, 1)
  assert(switched_to == nil and r.door_st.__combat_hold_until_tg == 35000,
    "NPC bullet hitting open unlocked door must suppress ph_door@free and extend combat hold")

  -- Player stray bullet hitting open unlocked door also suppressed
  r.door_act:hit_callback(r.d1.obj, 10, nil, r.env.db.actor, 2)
  assert(switched_to == nil, "bullet on open unlocked door must not drop to ph_door@free")

  -- Locked door bone-2 padlock shooting MUST STILL WORK!
  local r2 = make_rig(10000, {
    no_force = false,
    locked = true,
    closed = true,
    hit_on_bone = { [2] = { state = "ph_door@close" } },
  })
  local padlock_sec = nil
  r2.pd.xr_logic.switch_to_section = function(_, _, sec) padlock_sec = sec; return true end
  r2.door_act:hit_callback(r2.d1.obj, 10, nil, shooter, 2)
  assert(padlock_sec == "ph_door@close", "shooting bone 2 on locked door MUST still unlock it")
end)

-- (l) get_axis_angle(0), set_door_ignore_dynamics always on swing, fix()/release_fixed(), timeout fallback
case("104_l_physics_axis_fix_and_timeout_fallback", function()
  local r = make_rig(10000, { no_force = false, closed = false, fixed = false, angle = 0.5 })
  r.door_act:open_door(true)
  assert(r.d1.ignore_dyn == true, "open_door MUST call set_door_ignore_dynamics even when unfixed")
  -- Open fastcall checks angle using axis 0 (never 90!)
  assert(r.door_act:open_fastcall() == false)
  for _, ax in ipairs(r.d1.axis_args) do
    assert(ax == 0, "must never pass axis 90 to get_axis_angle")
  end
  -- Reach open limit -> fixes bone + unsets ignore_dynamics + notifies C++
  r.d1.angle = 1.45 -- within 0.08 rad of 1.5
  assert(r.door_act:open_fastcall() == true)
  assert(r.d1.fixed == true and r.d1.ignore_dyn == false and r.d1.on_open_calls == 1)

  -- Close releases fixed bone + sets ignore_dynamics; timeout unsets ignore_dynamics even if stuck at 0.6 rad!
  r.d1.angle = 0.6
  r.tg = 11000
  r.door_act:close_door(true)
  assert(r.d1.fixed == false and r.d1.ignore_dyn == true)
  assert(r.door_act:fastcall() == false)
  r.tg = 13500 -- > 2200ms timeout
  assert(r.door_act:fastcall() == true)
  assert(r.d1.ignore_dyn == false and r.door_act.block == false and r.d1.on_close_calls == 1,
    "close timeout fallback MUST unset door_ignore_dynamics and sync C++")
end)

-- (m) failed try_switch no cooldown stamp, on_net_destroy cleanup, 4 new furniture visuals
case("104_m_failed_switch_cleanup_and_furniture_visuals", function()
  local r = make_rig(10000, { try_switch_result = false })
  local ok = r.door_act:request_open_for_npc(10000, 25000)
  assert(ok == false and r.door_st.__last_toggle_tg == nil,
    "failed try_switch must NOT stamp __last_toggle_tg")

  r.pd.on_net_destroy(r.d1.obj)
  assert(r.env.db.level_doors[901] == nil and r.d1.unregistered == 1,
    "on_net_destroy must clean db.level_doors and call unregister_door_for_npc")

  local furniture = {
    "dynamics\\door\\stol_6_ph_door",
    "dynamics\\door\\stol_7_ph_door",
    "dynamics\\door\\tumba_village_100x90_ph_door_l",
    "dynamics\\door\\tumba_village_100x90_ph_door_r",
    "dynamics\\kitchen_room\\freezer",
  }
  for _, vis in ipairs(furniture) do
    local d = make_door_fixture(950, make_vec(0, 0, 0), { visual = vis })
    local st_out = {}
    local fake_ini = {
      r_bool_ex = function(_, _, _, def) return def end,
      r_string_ex = function() return nil end,
    }
    r.pd.xr_logic.assign_storage_and_bind = function() return st_out end
    r.pd.set_scheme(d.obj, fake_ini, "ph_door", "ph_door@close", "")
    assert(st_out.not_for_npc == true, "furniture visual must default not_for_npc=true: " .. vis)
  end
end)

-- (n) AUTO_CLOSE_ENABLED=false keeps door open; is_closed_door_between detects closed door only
case("104_n_no_autoclose_mode_and_closed_door_los", function()
  local r = make_rig(10000, { no_force = true })
  r.pd.AUTO_CLOSE_ENABLED = false
  r.binder:update(16)
  assert(r.door_st.closed == false)
  r.npc_pos = make_vec(0, 0, -20.0)
  r.actor_pos = make_vec(50, 0, 0)
  r.tg = 999999
  r.binder:update(16)
  assert(r.door_st.closed == false, "AUTO_CLOSE_ENABLED=false must never auto-close door")

  -- Closed door between shooter and target
  local r2 = make_rig(10000, { closed = true })
  assert(r2.pd.is_closed_door_between(make_vec(0, 0, -2), make_vec(0, 0, 6)) == true,
    "must detect closed door between shooter and target")
  assert(r2.pd.is_closed_door_between(make_vec(5, 0, -2), make_vec(5, 0, 6)) == false,
    "must not flag parallel line 5m away from door")
  r2.door_st.closed = false
  assert(r2.pd.is_closed_door_between(make_vec(0, 0, -2), make_vec(0, 0, 6)) == false,
    "open door must not block LOS")
end)

-- (o) #44 defect fixes: is_closed_door_between rejects side/furniture/2nd-floor; update() auto-closes orphaned doors
case("104_o_defect_44_los_precision_and_door_update_autoclose", function()
  local r = make_rig(10000, { closed = true, has_center = true })
  -- Side door 1.1m laterally from shooter (near raw_t=0) must NOT block hallway shot
  r.door_pos.x, r.door_pos.y, r.door_pos.z = 1.1, 1.0, 0.0
  assert(r.pd.is_closed_door_between(make_vec(0, 0, 0), make_vec(0, 0, 10)) == false,
    "side door beside shooter must NOT block hallway LOS")
  -- Endpoint-adjacent door (<0.35m from shooter) must NOT block shot
  r.door_pos.x, r.door_pos.y, r.door_pos.z = 0.0, 1.0, 0.2
  assert(r.pd.is_closed_door_between(make_vec(0, 0, 0), make_vec(0, 0, 10)) == false,
    "door within 0.35m of ray endpoint must NOT block LOS")
  -- Furniture door directly on ray MUST NOT block LOS
  r.door_pos.x, r.door_pos.y, r.door_pos.z = 0.0, 1.0, 5.0
  r.door_st.__is_furniture = true
  assert(r.pd.is_closed_door_between(make_vec(0, 0, 0), make_vec(0, 0, 10)) == false,
    "closed furniture prop must NOT block LOS")
  r.door_st.__is_furniture = false
  -- 2nd-floor closed door directly above 1st-floor ray MUST NOT block LOS
  r.door_pos.x, r.door_pos.y, r.door_pos.z = 0.0, 4.0, 5.0
  assert(r.pd.is_closed_door_between(make_vec(0, 0, 0), make_vec(0, 0, 10)) == false,
    "2nd-floor closed door must NOT block 1st-floor LOS")
  -- Same-storey real door directly between shooter and target MUST block LOS
  r.door_pos.x, r.door_pos.y, r.door_pos.z = 0.0, 1.0, 5.0
  assert(r.pd.is_closed_door_between(make_vec(0, 0, 0), make_vec(0, 0, 10)) == true,
    "same-storey real closed door strictly between shooter and target MUST block LOS")

  -- Orphaned on_use-only door (e.g. C++-opened or dead opener with empty opened_doors)
  -- closes cleanly via action_door:update(delta) once 25s sliding hold expires
  local ro = make_rig(10000, { no_force = true, closed = false })
  local d2 = make_door_fixture(902, make_vec(1.8, 0, 2.0), { no_force = true, closed = false })
  setmetatable(d2.act, { __index = ro.pd.action_door })
  ro.env.db.level_doors[902] = d2.pos
  ro.env.db.storage[902] = { ph_door = d2.st, activation_game_time = 0 }
  ro.door_st.__npc_opened = true
  ro.door_st.__hold_until_tg = 35000
  d2.st.__npc_opened = true
  d2.st.__hold_until_tg = 35000
  ro.actor_pos = make_vec(50, 0, 0)
  ro.npc_pos = make_vec(-50, 0, 0)

  -- Before hold expires: stays open
  ro.tg = 30000
  ro.door_act:update(16)
  assert(ro.door_st.closed == false and d2.st.closed == false, "must stay open before hold expires")

  -- After hold expires (>1000ms after previous poll): closes self AND unlocked sibling together!
  ro.tg = 36000
  ro.door_act:update(16)
  assert(ro.door_st.closed == true and d2.st.closed == true,
    "action_door:update must auto-close orphaned NPC-opened door + paired sibling once clear & expired")
end)

print(string.format("OK %d/%d tests passed", passed, passed))

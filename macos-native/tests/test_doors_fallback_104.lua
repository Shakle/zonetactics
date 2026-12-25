-- Focused unit tests for NPC door fallback regression (#104 / R31 regression)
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

local function make_rig(initial_tg)
  local rig = {
    tg = initial_tg or 0,
    actor_pos = make_vec(5, 0, 0),
    actor_alive = true,
    door_pos = make_vec(0, 0, 2.0),
    door_uses = 0,
    npc_pos = make_vec(0, 0, 0),
    npc_enemy = nil,
    npc_alive = true,
    npc_in_frustum = false,
  }
  local door_st = { not_for_npc = false, locked = false, closed = true, no_force = true }
  local door_obj = {
    id = function() return 901 end,
    set_fastcall = function() end,
    get_physics_shell = function() return nil end,
    get_physics_object = function() return { set_door_ignore_dynamics = function() end } end,
  }
  local door_act = {
    object = door_obj,
    st = door_st,
    show_tips = false,
    joint = { set_max_force_and_velocity = function() end },
    try_switch = function(s)
      rig.door_uses = rig.door_uses + 1
      s.st.closed = not s.st.closed
      return true
    end,
  }
  local env
  env = make_env({
    time_global = function() return rig.tg end,
    device = function() return { time_global = function() return rig.tg end, precache_frame = 0 } end,
    db = {
      actor = {
        position = function() return rig.actor_pos end,
        alive = function() return rig.actor_alive end,
      },
      level_doors = { [901] = rig.door_pos },
      storage = {
        [901] = { ph_door = { door_action = door_act } },
        [4000] = {},
      },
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
    db_del_noop = nil,
  })
  local pd_env = make_env({
    time_global = function() return rig.tg end,
    db = env.db,
    xr_sound = env.xr_sound,
    IsStalker = env.IsStalker,
    IsMonster = env.IsMonster,
  })
  load_script("gamedata/scripts/ph_door.script", pd_env)
  setmetatable(door_act, { __index = pd_env.action_door })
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
  rig.door_st = door_st
  rig.door_act = door_act
  rig.npc = npc
  rig.binder = binder
  return rig
end

-- (a) Near living NPC opens closed unlocked door (including startup tg near 0)
case("104_a_near_npc_opens_closed_unlocked_door", function()
  local r = make_rig(0)
  r.binder:update(16)
  assert(r.door_st.closed == false and r.door_uses == 1,
    "near living NPC must open closed unlocked door even at tg=0")
  assert(r.binder.opened_doors[901] == 2500,
    "opened_doors must track hold timer tg + 2500")
end)

-- (b) Combat NPC opens closed unlocked door
case("104_b_combat_npc_opens_closed_unlocked_door", function()
  local r = make_rig(10000)
  r.actor_pos = make_vec(200, 0, 200) -- far from actor, but combat forces near lane
  r.npc_enemy = { id = function() return 5000 end, alive = function() return true end }
  r.binder:update(16)
  assert(r.door_st.closed == false and r.door_uses == 1,
    "combat NPC must open closed unlocked door on near cadence")
end)

-- (c) locked / not_for_npc stays closed
case("104_c_locked_and_not_for_npc_stay_closed", function()
  local r1 = make_rig(10000)
  r1.door_st.locked = true
  r1.binder:update(16)
  assert(r1.door_st.closed == true and r1.door_uses == 0,
    "locked door must stay closed")

  local r2 = make_rig(10000)
  r2.door_st.not_for_npc = true
  r2.binder:update(16)
  assert(r2.door_st.closed == true and r2.door_uses == 0,
    "not_for_npc door must stay closed")
end)

-- (d) Recent C++ toggle (<1500ms) is NOT double-toggled by Lua
case("104_d_recent_toggle_cooldown_prevents_double_toggle", function()
  local r = make_rig(20000)
  -- Simulate C++ closing the door right before Lua update
  r.door_act:close_door(true)
  assert(r.door_st.__last_toggle_tg == 20000, "close_door must record __last_toggle_tg")
  r.tg = 21499
  r.binder:update(16)
  assert(r.door_st.closed == true and r.door_uses == 0,
    "Lua must NOT toggle door within 1500ms of close_door")
  -- Once cooldown expires (>=1500ms), Lua opens cleanly
  r.tg = 22000
  r.binder:update(16)
  assert(r.door_st.closed == false and r.door_uses == 1,
    "Lua must open door once 1500ms cooldown expires")

  -- Simulate C++ opening the door just before Lua tries to close it
  r.door_st.closed = false
  r.door_act:open_door(true)
  assert(r.door_st.__last_toggle_tg == 22000, "open_door must record __last_toggle_tg")
  r.binder.opened_doors[901] = 22000
  r.npc_pos = make_vec(0, 0, -5.0)
  r.actor_pos = make_vec(10, 0, 10)
  r.tg = 23000
  r.binder:update(16)
  assert(r.door_st.closed == false and r.door_uses == 1,
    "Lua must NOT close door within 1500ms of open_door")
  r.tg = 23600
  r.binder:update(16)
  assert(r.door_st.closed == true and r.door_uses == 2 and r.binder.opened_doors[901] == nil,
    "Lua must close door once 1500ms cooldown expires and clear opened_doors")
end)

-- (e) After cooldown expires, NPC leaving (>3.5m) closes door while nearby actor or NPC defers close
case("104_e_close_defer_for_actor_and_npc_then_close", function()
  local r = make_rig(30000)
  r.binder:update(16) -- opens at 30000, hold_until = 32500
  assert(r.door_st.closed == false and r.door_uses == 1)

  -- Primary NPC leaves (>3.5m), but actor stands within 3.5m -> defer
  r.npc_pos = make_vec(0, 0, -5.0)
  r.actor_pos = make_vec(0, 0, 4.5) -- 2.5m from door (0,0,2)
  r.tg = 33000
  r.binder:update(16)
  assert(r.door_st.closed == false and r.door_uses == 1 and r.binder.opened_doors[901] == 34200,
    "nearby actor within 3.5m must defer close by 1200ms")

  -- Move actor away, place another living NPC within 3.5m -> still defer
  r.actor_pos = make_vec(20, 0, 0)
  r.env.db.storage[4001] = {
    object = {
      _is_stalker = true,
      alive = function() return true end,
      position = function() return make_vec(0, 0, 5.0) end, -- 3.0m from door
    },
  }
  r.tg = 34500
  r.binder:update(16)
  assert(r.door_st.closed == false and r.door_uses == 1 and r.binder.opened_doors[901] == 35700,
    "nearby living NPC within 3.5m must defer close by 1200ms")

  -- Move other NPC away (>3.5m) and advance past hold timer -> closes cleanly
  r.env.db.storage[4001].object.position = function() return make_vec(0, 0, 10.0) end
  r.tg = 36000
  r.binder:update(16)
  assert(r.door_st.closed == true and r.door_uses == 2 and r.binder.opened_doors[901] == nil,
    "door must close once actor and nearby NPCs clear 3.5m")
end)

-- (f) Far-lane NPC skips door scan; nil opened_doors is safely recreated; medium lane uses run_slow
case("104_f_far_lane_skips_and_medium_lane_throttled", function()
  local r = make_rig(40000)
  r.actor_pos = make_vec(150, 0, 150) -- >80m and outside frustum -> far lane
  r.binder:update(16)
  assert(r.door_st.closed == true and r.door_uses == 0,
    "far-lane NPC must skip door scan")

  -- Medium lane (60m away) runs on run_slow cadence
  r.actor_pos = make_vec(60, 0, 0)
  r.binder.opened_doors = nil -- verify nil safety
  r.binder.__npc_slow_interval = 3500
  r.binder.__npc_slow_next = 45000
  r.binder:update(16)
  assert(r.door_st.closed == true and r.door_uses == 0,
    "medium-lane NPC must wait for run_slow")
  r.tg = 45000
  r.binder:update(16)
  assert(r.door_st.closed == false and r.door_uses == 1 and type(r.binder.opened_doors) == "table",
    "medium-lane NPC must open door on run_slow and recreate nil opened_doors")
end)

-- (g) Direct non-actor use_callback within 1500ms is ignored (fixes 169ms double-toggle);
--     actor manual use_callback ALWAYS succeeds immediately with zero cooldown.
--     Guards against Luabind CScriptGameObject missing __eq ("No such operator defined").
case("104_g_direct_use_callback_cooldown_vs_actor_override", function()
  local r = make_rig(50000)
  local no_eq_mt = { __eq = function() error("No such operator defined") end }
  setmetatable(r.env.db.actor, no_eq_mt)
  r.env.db.actor.id = function() return 0 end
  local actor_wrapper = setmetatable({ id = function() return 0 end }, no_eq_mt)
  local other_npc = setmetatable({ id = function() return 4001 end }, no_eq_mt)

  -- Initial automated open via C++/bind_physic_object path (actor arg = other_npc)
  r.door_act:use_callback(r.door_act.object, other_npc)
  assert(r.door_st.closed == false and r.door_uses == 1 and r.door_st.__last_toggle_tg == 50000,
    "initial non-actor use_callback must open door and stamp __last_toggle_tg")

  -- 169ms later: non-actor NPC use_callback MUST be ignored
  r.tg = 50169
  r.door_act:use_callback(r.door_act.object, other_npc)
  assert(r.door_st.closed == false and r.door_uses == 1,
    "non-actor use_callback within 1500ms must be ignored (prevents 169ms double-toggle)")

  -- 300ms later: nil-initiator use_callback (on_change_state / script) MUST also be ignored
  r.tg = 50300
  r.door_act:use_callback(r.door_act.object, nil)
  assert(r.door_st.closed == false and r.door_uses == 1,
    "nil-initiator use_callback within 1500ms must be ignored")

  -- 400ms later: player manual Use (same id as db.actor) MUST succeed immediately
  r.tg = 50400
  r.door_act:use_callback(r.door_act.object, actor_wrapper)
  assert(r.door_st.closed == true and r.door_uses == 2 and r.door_st.__last_toggle_tg == 50400,
    "actor manual use_callback must bypass 1500ms cooldown immediately")

  -- 100ms after player toggle: non-actor use_callback MUST NOT undo player's manual action
  r.tg = 50500
  r.door_act:use_callback(r.door_act.object, other_npc)
  assert(r.door_st.closed == true and r.door_uses == 2,
    "non-actor use_callback within 1500ms of player toggle must be ignored")

  -- After 1500ms from player toggle: non-actor use_callback works again
  r.tg = 51900
  r.door_act:use_callback(r.door_act.object, other_npc)
  assert(r.door_st.closed == false and r.door_uses == 3 and r.door_st.__last_toggle_tg == 51900,
    "non-actor use_callback must work again once 1500ms cooldown expires")
end)

print(string.format("OK %d/%d tests passed", passed, passed))

-- Regression tests for:
--   1. Stuck medkit cleanup on interrupted buddy-heal (state_mgr_animation_list, state_mgr_animation, xr_help_wounded)
--   2. Explorer/service squad skip in xr_help_wounded (while dedicated _sim_squad_medic still heals)
--   3. Fire tempo fixes (state_mgr_weapon aim_time restore bug, state_mgr aim dot/settle/retarget)
--   4. rx_ff cone-before-raycast & 2D coarse reject FPS fix + backstop refinement
--   5. xr_motivator is_bucket_due no catch-up backlog death spiral
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_medkit_and_tempo.lua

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

local function make_vec(x, y, z)
  local v = { x = x or 0, y = y or 0, z = z or 0 }
  function v:set(a, b, c)
    if type(a) == "table" then
      self.x, self.y, self.z = a.x or 0, a.y or 0, a.z or 0
    else
      self.x, self.y, self.z = a or 0, b or 0, c or 0
    end
    return self
  end
  function v:distance_to_sqr(o)
    local dx, dy, dz = self.x - (o.x or 0), self.y - (o.y or 0), self.z - (o.z or 0)
    return dx * dx + dy * dy + dz * dz
  end
  function v:distance_to(o)
    return math.sqrt(self:distance_to_sqr(o))
  end
  return v
end

local function make_env(extra)
  local env = {}
  env._G = env
  setmetatable(env, { __index = _G })
  env.vector = function() return make_vec(0, 0, 0) end
  env.printf = function() end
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
  env.action_base = {
    initialize = function() end,
    execute = function() end,
    finalize = function() end,
  }
  env.utils = {
    copy_table = function(dst, src)
      for k, v in pairs(src or {}) do dst[k] = v end
    end,
    vector_copy_by_val = function(v) return make_vec(v.x, v.y, v.z) end,
    vector_cmp = function(a, b)
      return a and b and a.x == b.x and a.y == b.y and a.z == b.z
    end,
  }
  if extra then
    for k, v in pairs(extra) do env[k] = v end
  end
  return env
end

local function load_in_env(path, env)
  local chunk, err = loadfile(path)
  assert(chunk, "loadfile failed for " .. path .. ": " .. tostring(err))
  setfenv(chunk, env)
  return chunk()
end

--------------------------------------------------------------------------------
-- 1. state_mgr_animation_list + state_mgr_animation: cr_medical_2 fast_set,
--    universal MARKER_IN {a=sec} fallback, async delayed_attach race & leak guard,
--    and multi-item async-release safe detach
--------------------------------------------------------------------------------
case("1_cr_medical_2_out_and_fast_set_interrupt_detaches_and_releases", function()
  local released_ids = {}
  local se_objects = {}
  local online_objects = {}
  local inv_items = {}
  local time_events = {}
  local removed_events = {}
  local next_se_id = 5000
  local now = 1000

  local function make_item(id, sec, attached)
    local itm = {
      _id = id, _sec = sec, _attached = attached or false,
      id = function(s) return s._id end,
      section = function(s) return s._sec end,
      enable_attachable_item = function(s, v) s._attached = v end,
    }
    return itm
  end

  local cleared_anims = 0
  local npc = {
    _id = 101, _alive = true,
    id = function(s) return s._id end,
    name = function() return "helper_101" end,
    alive = function(s) return s._alive end,
    clear_animations = function() cleared_anims = cleared_anims + 1 end,
    active_item = function() return nil end,
    weapon_strapped = function() return true end,
    object = function(_, sec)
      for _, itm in ipairs(inv_items) do
        if itm._sec == sec then return itm end
      end
      return nil
    end,
    iterate_inventory = function(_, fn)
      for _, itm in ipairs(inv_items) do fn(nil, itm) end
    end,
  }

  local env = make_env({
    time_global = function() return now end,
    xr_help_wounded = { help_wounded = function() end },
    xr_gather_items = { gather_item = function() end },
    xr_corpse_detection = { get_corpse_checked = function() end },
    xr_kamp = { kamp_stalkers = {} },
    state_mgr_animation_list_animpoint = { add_animation_list = function() return {} end },
    state_mgr_scenario = { add_animation_list = function() return {} end },
    state_mgr_pri_a15 = { add_animation_list = function() return {} end },
    db = { storage = { [101] = { object = npc } } },
    level = {
      object_by_id = function(id)
        if id == 101 then return npc end
        return online_objects[id]
      end,
    },
    alife = function()
      return {
        create = function(_, sec)
          next_se_id = next_se_id + 1
          local se = { id = next_se_id, sec = sec }
          se_objects[se.id] = se
          return se
        end,
        object = function(_, id) return se_objects[id] end,
        release = function(_, se)
          if se then
            released_ids[se.id] = true
            se_objects[se.id] = nil
          end
        end,
      }
    end,
    alife_object = function(id) return se_objects[id] end,
    alife_release = function(se)
      if se then
        released_ids[se.id] = true
        se_objects[se.id] = nil
      end
    end,
    CreateTimeEvent = function(ev_id, act_id, delay, fn, ...)
      time_events[ev_id] = { act_id = act_id, delay = delay, fn = fn, args = { ... } }
    end,
    RemoveTimeEvent = function(ev_id, act_id)
      if time_events[ev_id] and time_events[ev_id].act_id == act_id then
        removed_events[ev_id] = true
        time_events[ev_id] = nil
      end
    end,
  })

  local anim_list_env = make_env({
    animations = {},
    sr_camp = {},
    xr_effects = {},
    axr_turn_on_campfire = {},
    xr_help_wounded = env.xr_help_wounded,
    xr_gather_items = env.xr_gather_items,
    xr_corpse_detection = env.xr_corpse_detection,
    state_mgr_animation_list_animpoint = env.state_mgr_animation_list_animpoint,
    state_mgr_scenario = env.state_mgr_scenario,
    state_mgr_pri_a15 = env.state_mgr_pri_a15,
  })
  load_in_env("gamedata/scripts/state_mgr_animation_list.script", anim_list_env)
  assert(anim_list_env.animations.cr_medical_2.out ~= nil and
    anim_list_env.animations.cr_medical_2.out[0] ~= nil and
    anim_list_env.animations.cr_medical_2.out[0][1].d == "medkit_script",
    "cr_medical_2 must define out = {[0] = {{d = 'medkit_script'}}}")

  env.state_mgr_animation_list = anim_list_env
  load_in_env("gamedata/scripts/state_mgr_animation.script", env)

  local sm = {}
  local anim = env.animation(npc, sm, "state_mgr_animation_list")
  sm.animation = anim
  env.db.storage[101].state_mgr = sm

  -- (a) Interrupt cr_medical_2 during MARKER_IN with 2 online medkit_script duplicates
  --     Note: alife_release does NOT synchronously remove from inv_items (matches C++ GE_DESTROY!).
  local m1 = make_item(6001, "medkit_script", true)
  local m2 = make_item(6002, "medkit_script", true)
  se_objects[6001] = { id = 6001 }
  se_objects[6002] = { id = 6002 }
  online_objects[6001] = m1
  online_objects[6002] = m2
  inv_items = { m1, m2 }

  anim.states.anim_marker = 1 -- MARKER_IN
  anim.states.target_state = "cr_medical_2"
  anim.states.current_state = nil
  anim:set_state(nil, true)
  assert(cleared_anims == 1, "fast_set must clear_animations")
  assert(m1._attached == false and m2._attached == false, "all duplicate medkit_script items must be disabled")
  assert(released_ids[6001] and released_ids[6002], "all duplicate medkit_script server objects must be released")
  assert(anim.states.anim_marker == nil and anim.states.target_state == nil and anim.states.current_state == nil,
    "fast_set must clear anim_marker, target_state, current_state")

  -- (b) Universal MARKER_IN fallback when a custom animation has {a = "hand_radio"} and out == nil
  inv_items = {}
  local radio = make_item(6003, "hand_radio", true)
  se_objects[6003] = { id = 6003 }
  online_objects[6003] = radio
  inv_items = { radio }
  anim_list_env.animations.test_no_out = {
    prop = { maxidle = 1, sumidle = 1, rnd = 100 },
    into = { [0] = { "draw_0", { a = "hand_radio" }, "draw_1" } },
    out = nil,
  }
  anim.states.anim_marker = 1
  anim.states.target_state = "test_no_out"
  anim.states.current_state = nil
  anim:set_state(nil, true)
  assert(radio._attached == false and released_ids[6003],
    "universal MARKER_IN fallback must detach+release {a = sec} even when state.out == nil")

  -- (c) Async delayed_attach race: {a = "medkit_script"} creates offline se_itm -> fast_set before online
  inv_items = {}
  time_events = {}
  removed_events = {}
  anim.states.anim_marker = 1
  anim.states.target_state = "cr_medical_2"
  anim:process_special_action({ a = "medkit_script" })
  local pid = anim.pending_attach["medkit_script"]
  assert(pid ~= nil and se_objects[pid] ~= nil and time_events[pid] ~= nil,
    "offline spawn must register pending_attach and CreateTimeEvent")
  local ev_fn = time_events[pid].fn
  local ev_args = time_events[pid].args

  -- While still valid & offline, delayed_attach returns false (wait next frame)
  assert(ev_fn(unpack(ev_args)) == false, "valid offline item must return false to retry next frame")

  -- Interrupt with fast_set BEFORE item spawns online
  anim:set_state(nil, true)
  assert(anim.pending_attach["medkit_script"] == nil, "fast_set must clear pending_attach")
  assert(removed_events[pid] == true, "fast_set must call RemoveTimeEvent for pending delayed_attach")
  assert(released_ids[pid] == true and se_objects[pid] == nil, "fast_set must release pending offline se_itm")

  -- Even if delayed_attach runs after external release (se_itm == nil), it must return true (never leak!)
  assert(ev_fn(unpack(ev_args)) == true, "delayed_attach with already-gone se_itm must return true to prevent TimeEvent leak")

  -- (d) Stale state race: se_itm still exists & comes online AFTER animation switched away without RemoveTimeEvent
  inv_items = {}
  time_events = {}
  anim.states.anim_marker = 1
  anim.states.target_state = "cr_medical_2"
  anim:process_special_action({ a = "medkit_script" })
  local pid2 = anim.pending_attach["medkit_script"]
  local ev2 = time_events[pid2]
  local late_itm = make_item(pid2, "medkit_script", false)
  online_objects[pid2] = late_itm
  -- Simulate non-fast state exit (e.g. target_state changed to nil before detach ran)
  anim.states.target_state = nil
  local done2 = ev2.fn(unpack(ev2.args))
  assert(done2 == true, "stale-state delayed_attach must return true")
  assert(late_itm._attached == false, "stale-state delayed_attach must NEVER enable_attachable_item(true)")
  assert(released_ids[pid2] == true and se_objects[pid2] == nil, "stale-state delayed_attach must release se_itm")

  -- (e) Dead NPC race: NPC dies while se_itm is pending
  time_events = {}
  anim.states.anim_marker = 1
  anim.states.target_state = "cr_medical_2"
  anim:process_special_action({ a = "medkit_script" })
  local pid3 = anim.pending_attach["medkit_script"]
  local ev3 = time_events[pid3]
  local dead_itm = make_item(pid3, "medkit_script", false)
  online_objects[pid3] = dead_itm
  npc._alive = false
  local done3 = ev3.fn(unpack(ev3.args))
  assert(done3 == true and dead_itm._attached == false and released_ids[pid3] == true,
    "dead-NPC delayed_attach must release item without attaching and return true")

  -- (f) Happy path: NPC alive, animation still cr_medical_2, item comes online -> attaches & clears pending_attach
  npc._alive = true
  time_events = {}
  anim.states.anim_marker = 1
  anim.states.target_state = "cr_medical_2"
  anim:process_special_action({ a = "medkit_script" })
  local pid4 = anim.pending_attach["medkit_script"]
  local ev4 = time_events[pid4]
  local ok_itm = make_item(pid4, "medkit_script", false)
  online_objects[pid4] = ok_itm
  local done4 = ev4.fn(unpack(ev4.args))
  assert(done4 == true and ok_itm._attached == true and anim.pending_attach["medkit_script"] == nil,
    "valid delayed_attach must attach online item, clear pending_attach, and return true")
end)

--------------------------------------------------------------------------------
-- 2. xr_help_wounded: cancel_help / finalize after raw clear_animations() +
--    explorer / service squad skip (while dedicated _sim_squad_medic still heals)
--------------------------------------------------------------------------------
case("2_xr_help_wounded_cancel_help_sweep_and_explorer_skip", function()
  local cur_state = "help_victim_2"
  local anim_fast_sets = 0
  local released_ids = {}
  local se_objects = { [20] = { id = 20 }, [7101] = { id = 7101 }, [7102] = { id = 7102 } }

  local mk1 = {
    _attached = true,
    id = function() return 7101 end,
    section = function() return "medkit_script" end,
    enable_attachable_item = function(s, v) s._attached = v end,
  }
  local mk2 = {
    _attached = true,
    id = function() return 7102 end,
    section = function() return "medkit_script" end,
    enable_attachable_item = function(s, v) s._attached = v end,
  }
  local inv = { mk1, mk2 }
  local npc_name = "sim_default_csky_2_1001"
  local sq_sec = "csky_sim_squad_advanced"

  local helper = {
    _id = 10,
    id = function(s) return s._id end,
    name = function() return npc_name end,
    character_community = function() return "csky" end,
    alive = function() return true end,
    wounded = function() return false end,
    get_visual_name = function() return "guard" end,
    best_enemy = function() return nil end,
    relation = function() return 0 end,
    position = function() return make_vec(0, 0, 0) end,
    accessible = function() return true end,
    level_vertex_id = function() return 10 end,
    path_type = function() return 1 end,
    set_dest_level_vertex_id = function() end,
    clear_animations = function() end,
    object = function(_, sec)
      for _, itm in ipairs(inv) do if itm:section() == sec then return itm end end
      return nil
    end,
    iterate_inventory = function(_, fn)
      for _, itm in ipairs(inv) do fn(nil, itm) end
    end,
  }
  local patient = {
    _id = 20,
    id = function(s) return s._id end,
    alive = function() return true end,
    wounded = function() return true end,
    position = function() return make_vec(0, 0, 2) end,
    level_vertex_id = function() return 20 end,
  }

  local anim_mock = {
    states = { anim_marker = 1, target_state = "cr_medical_2", current_state = nil },
    set_state = function(self, s, fast)
      if s == nil and fast == true then
        anim_fast_sets = anim_fast_sets + 1
        self.states.anim_marker = nil
        self.states.target_state = nil
        self.states.current_state = nil
      end
    end,
  }

  local squad_mock = {
    section_name = function() return sq_sec end,
    squad_members = function()
      local i = 0
      local list = { { id = 10 }, { id = 20 } }
      return function() i = i + 1; return list[i] end
    end,
  }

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
    xr_conditions = {
      is_npc_explorer = function(_, npc)
        return npc:name():find("sim_default_" .. npc:character_community() .. "_explorer", 1, true) ~= nil
      end,
    },
    gw_squad_combat = { fighting_now = function() return false end, squad_fighting = function() return false end },
    state_mgr = {
      get_state = function() return cur_state end,
      set_state = function(_, s) cur_state = s end,
    },
    get_object_squad = function() return squad_mock end,
    level = { vertex_id = function() return 20 end },
    alife = function()
      return {
        object = function(_, id) return se_objects[id] end,
        release = function(_, se) released_ids[se.id] = true; se_objects[se.id] = nil end,
      }
    end,
    alife_object = function(id) return se_objects[id] end,
    alife_release = function(se) released_ids[se.id] = true; se_objects[se.id] = nil end,
    db = {
      OnlineStalkers = { 10, 20 },
      storage = {
        [10] = { object = helper, state_mgr = { animation = anim_mock } },
        [20] = { object = patient, wounded = { not_for_help = false }, wounded_already_selected = 10 },
      },
    },
  })
  env.utils.level_vertex_position = function() return make_vec(0, 0, 2) end
  load_in_env("gamedata/scripts/xr_help_wounded.script", env)

  -- (a) Simulate xrs_facer calling raw clear_animations() and changing state to "punch",
  --     then action_help_wounded:finalize() runs cancel_help
  helper:clear_animations()
  cur_state = "punch" -- state_mgr no longer says help_victim_2, but anim_mock still stuck in cr_medical_2 MARKER_IN + medkits on npc!
  local st = { help_wounded_enabled = true, selected_id = 20, healing_id = 20 }
  local act = env.action_help_wounded("helper", "act_help", st)
  act.object = helper
  act:finalize()
  assert(anim_fast_sets == 1 and anim_mock.states.anim_marker == nil,
    "cancel_help/finalize must force sm.animation:set_state(nil, true) when stuck in cr_medical_2")
  assert(mk1._attached == false and mk2._attached == false,
    "cancel_help/finalize must sweep & disable ALL lingering medkit_script items after raw clear_animations()")
  assert(released_ids[7101] and released_ids[7102],
    "cancel_help/finalize must release ALL lingering medkit_script server objects")
  assert(env.db.storage[20].wounded_already_selected == nil, "reservation must be released")

  -- (b) Explorer (xr_conditions.is_npc_explorer) must skip buddy-healing
  npc_name = "sim_default_csky_explorer1234"
  sq_sec = "csky_sim_squad_explorer"
  local st_exp = { help_wounded_enabled = true, index = 1 }
  local ev_exp = env.evaluator_wounded_exist("ev_exp", st_exp)
  ev_exp.object = helper
  assert(ev_exp:evaluate() == false, "explorer NPC must NOT perform buddy-healing")

  -- (c) Non-medic service squads (trader, mechanic, barmen, medik) must skip buddy-healing
  for _, srv in ipairs({ "csky_sim_squad_trader", "csky_sim_squad_mechanic", "csky_sim_squad_barmen", "csky_sim_squad_medik" }) do
    npc_name = "sim_default_csky_service_01"
    sq_sec = srv
    assert(ev_exp:evaluate() == false, "service squad " .. srv .. " must NOT perform buddy-healing")
  end

  -- (d) Dedicated medic (_sim_squad_medic) MUST still be allowed to buddy-heal!
  npc_name = "sim_default_csky_medic_01"
  sq_sec = "csky_sim_squad_medic"
  assert(ev_exp:evaluate() == true and st_exp.selected_id == 20,
    "dedicated _sim_squad_medic must still be allowed to buddy-heal")
end)

--------------------------------------------------------------------------------
-- 3. state_mgr_weapon.get_queue_params: aim_time = 0 not overwritten back to 500
--------------------------------------------------------------------------------
case("3_state_mgr_weapon_aim_time_zero_preserved_and_restored_on_nil", function()
  local cur_aim_time = 500
  local aim_calls = {}
  local wpn = { _id = 501 }
  local npc = {
    id = function() return 42 end,
    best_weapon = function() return wpn end,
    aim_time = function(_, w, val)
      assert(w == wpn, "aim_time must be called with best_weapon")
      if val ~= nil then
        cur_aim_time = val
        aim_calls[#aim_calls + 1] = val
      end
      return cur_aim_time
    end,
  }
  local env = make_env({
    db = { storage = { [42] = {} } },
    state_lib = { states = {} },
    weapon_states = {},
  })
  load_in_env("gamedata/scripts/state_mgr_weapon.script", env)

  -- First call with {6, 220, 0}: must set aim_time = 0 and KEEP it at 0 (not immediately restore 500!)
  local q1, q2 = env.get_queue_params(npc, { animation = nil }, { 6, 220, 0 })
  assert(q1 == 6 and q2 == 220, "must return queue params (6, 220)")
  assert(cur_aim_time == 0, "aim_time must remain 0 after get_queue_params with {6,220,0}, got " .. tostring(cur_aim_time))
  assert(#aim_calls == 1 and aim_calls[1] == 0, "aim_time must be set once to 0, not overwritten back to 500")
  assert(env.db.storage[42].old_aim_time == 500, "old_aim_time (500) must stay saved for later restore")

  -- Second consecutive call with {6, 220, 0}: idempotent, stays 0, preserves original old_aim_time=500
  env.get_queue_params(npc, { animation = nil }, { 6, 220, 0 })
  assert(cur_aim_time == 0 and #aim_calls == 1 and env.db.storage[42].old_aim_time == 500,
    "repeated {6,220,0} call must keep aim_time=0 and original old_aim_time=500")

  -- Call with a[3] == nil: restores old_aim_time = 500 and clears storage
  local r1, r2 = env.get_queue_params(npc, { animation = nil }, { 4, 400 })
  assert(r1 == 4 and r2 == 400 and cur_aim_time == 500 and env.db.storage[42].old_aim_time == nil,
    "a[3]==nil must restore old_aim_time=500 and clear saved old_aim_time")

  -- Call with {6, 220, 0} followed by override==nil: restores old_aim_time = 500
  env.get_queue_params(npc, { animation = nil }, { 6, 220, 0 })
  assert(cur_aim_time == 0)
  local d1, d2 = env.get_queue_params(npc, { animation = nil }, nil)
  assert(d1 == 3 and d2 == 1000 and cur_aim_time == 500 and env.db.storage[42].old_aim_time == nil,
    "a==nil must restore old_aim_time=500 and return default (3, 1000)")
end)

--------------------------------------------------------------------------------
-- 4. state_mgr fire tempo: distant dot 0.98, _turn_acquire < 0.85,
--    _turn_settle_until 110ms, _retarget_until 150/200ms
--------------------------------------------------------------------------------
case("4_state_mgr_fire_tempo_dot_settle_and_retarget_windows", function()
  local now = 50000
  local calls = {}
  local head_dir = make_vec(0, 0, 1)
  local wpn_state = 1
  local wpn = {
    _weapon = true, id = function() return 601 end,
    get_state = function() return wpn_state end,
    get_ammo_in_magazine = function() return 30 end,
  }
  local enemy = { id = function() return 702 end, alive = function() return true end, position = function() return make_vec(0, 0, 20) end }
  local enemy2 = { id = function() return 703 end, alive = function() return true end, position = function() return make_vec(0, 0, 20) end }
  local npc = {
    id = function() return 701 end,
    position = function() return make_vec(0, 0, 0) end,
    direction = function() return head_dir end,
    head_orientation = function() return head_dir end,
    is_body_turning = function() return true end,
    weapon_unstrapped = function() return true end,
    weapon_strapped = function() return false end,
    best_weapon = function() return wpn end,
    active_item = function() return wpn end,
    best_enemy = function() return enemy end,
    special_danger_move = function() return false end,
    set_item = function(_, act) calls[#calls + 1] = act end,
  }
  local objs = { [702] = enemy, [703] = enemy2 }
  local env = make_env({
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
  load_in_env("gamedata/scripts/state_mgr.script", env)

  local mgr = env.state_manager(npc)
  mgr.planner = {
    initialized = function() return true end,
    current_action_id = function() return 1 end,
    evaluator = function() return { evaluate = function() return true end } end,
  }
  mgr.target_state = "idle"

  -- Small misalignment (dot = 0.90 >= 0.85) on move->fire must NOT arm _turn_acquire; _retarget_until == now + 200
  head_dir = make_vec(0.436, 0, 0.90)
  mgr:set_state("threat_fire", nil, nil, { look_object = enemy }, { gw_fire_target_id = 702 })
  assert(mgr._turn_acquire == nil, "dot=0.90 (>=0.85) must not arm _turn_acquire")
  assert(mgr._retarget_until == now + 200, "initial fire target must set 200ms _retarget_until, got " .. tostring(mgr._retarget_until - now))

  -- Retarget to enemy2: _retarget_until == now + 150
  mgr:set_state("threat_fire", nil, nil, { look_object = enemy2 }, { gw_fire_target_id = 703 })
  assert(mgr._retarget_until == now + 150, "retarget must set 150ms _retarget_until, got " .. tostring(mgr._retarget_until - now))

  -- Distant dot = 0.985 (>= 0.98, < old 0.992) must allow immediate fire1!
  local act = env.act_state_mgr_end("end", mgr)
  act.object = npc
  head_dir = make_vec(0.172, 0, 0.985)
  calls = {}
  act:execute()
  assert(#calls == 1 and calls[1] == env.object.fire1, "distant dot=0.985 (>=0.98) must fire immediately")

  -- Large turn (dot = 0.5 < 0.85) arms _turn_acquire -> settles in 110ms (aim1 at +80ms, fire1 at +115ms)
  mgr.gw_fire_target_id = nil
  mgr.target_state = "idle"
  head_dir = make_vec(0.866, 0, 0.5)
  mgr:set_state("threat_fire", nil, nil, { look_object = enemy }, { gw_fire_target_id = 702 })
  assert(mgr._turn_acquire == true, "dot=0.5 (<0.85) must arm _turn_acquire")
  head_dir = make_vec(0, 0, 1)
  calls = {}
  act:execute()
  assert(#calls == 1 and calls[1] == env.object.aim1, "snap turn starts 110ms aim1 settle")
  now = now + 80
  calls = {}
  act:execute()
  assert(#calls == 1 and calls[1] == env.object.aim1, "at +80ms (<110ms) settle holds aim1")
  now = now + 35 -- +115ms >= 110ms
  calls = {}
  act:execute()
  assert(#calls == 1 and calls[1] == env.object.fire1, "at +115ms (>=110ms) fire1 begins")
end)

--------------------------------------------------------------------------------
-- 5. rx_ff: cone-before-raycast & 2D coarse reject = ZERO wasted raycasts/bone
--    lookups for out-of-cone friendlies, plus narrowed behind-target backstop
--------------------------------------------------------------------------------
case("5_rx_ff_cone_before_raycast_zero_wasted_rays_and_encircling_backstop", function()
  local now = 10000
  local ray_calls = 0
  local bone_calls = 0
  local pick_cover_ret = -1.0
  local be_pos = make_vec(0, 0, 15)
  local be = {
    _id = 900, _see = true,
    id = function(s) return s._id end,
    alive = function() return true end,
    position = function() return be_pos end,
    center = function() return make_vec(be_pos.x, be_pos.y + 1.0, be_pos.z) end,
  }
  local shooter = {
    _id = 10,
    id = function(s) return s._id end,
    alive = function() return true end,
    position = function() return make_vec(0, 0, 0) end,
    direction = function() return make_vec(0, 0, 1) end,
    center = function() return make_vec(0, 1.0, 0) end,
    bone_position = function() return make_vec(0, 1.0, 0) end,
    accessible = function() return true end,
    level_vertex_id = function() return 1 end,
    best_enemy = function() return be end,
    active_item = function()
      return { _weapon = true, section = function() return "wpn_ak74" end, get_state = function() return 1 end }
    end,
    set_item = function() end,
    relation = function(_, o) return (o and o._friend) and 0 or 2 end,
    see = function(_, o) return o and o._see == true end,
  }
  local function make_friend(fid, x, y, z, can_see)
    return {
      _id = fid, _friend = true, _see = can_see,
      id = function(s) return s._id end,
      alive = function() return true end,
      wounded = function() return false end,
      position = function() return make_vec(x, y, z) end,
      center = function() return make_vec(x, y + 1.0, z) end,
    }
  end

  local env = make_env({
    time_global = function() return now end,
    MAX_U32_TYPE_SIZE = 4294967295,
    object = { idle = 99 },
    game_object = { friend = 0, enemy = 2, neutral = 1 },
    state_mgr = { set_state = function() end },
    db = { storage = { [10] = {} }, OnlineStalkers = {}, used_level_vertex_ids = {}, actor = nil },
    alife = function() return nil end,
    IsStalker = function() return true end,
    IsWeapon = function(o) return o and o._weapon == true end,
    alun_utils = {
      safe_bone_pos = function(obj, bone)
        if obj ~= be then bone_calls = bone_calls + 1 end
        return obj:center()
      end,
    },
    level = {
      object_by_id = function() return nil end,
      ray_pick_cover = function()
        ray_calls = ray_calls + 1
        return pick_cover_ret
      end,
    },
    RegisterScriptCallback = function() end,
  })
  load_in_env("gamedata/scripts/rx_ff.script", env)

  local function set_friends(list)
    env.db.OnlineStalkers = {}
    for _, f in ipairs(list) do
      local fid = f:id()
      env.db.OnlineStalkers[#env.db.OnlineStalkers + 1] = fid
      env.db.storage[fid] = { object = f }
    end
  end

  local st = env.db.storage[10]
  local ev = env.evaluator_dont_shoot(shooter, "ev_ff", st)
  ev.object = shooter
  ev.st = st

  -- (a) 20 unseen out-of-cone friendlies in the front hemisphere (z=4..14, x=±4..±15):
  --     Must return false with ZERO raycasts AND ZERO safe_bone_pos calls!
  local out_of_cone = {}
  for i = 1, 20 do
    local side = (i % 2 == 0) and 1 or -1
    out_of_cone[i] = make_friend(100 + i, side * (4.0 + i * 0.5), 0, 4.0 + (i % 10), false)
  end
  set_friends(out_of_cone)
  ray_calls, bone_calls = 0, 0
  assert(ev:evaluate() == false, "out-of-cone friendlies must not block fire")
  assert(ray_calls == 0, "out-of-cone unseen friendlies must incur ZERO raycasts, got " .. ray_calls)
  assert(bone_calls == 0, "2D coarse cone reject must skip safe_bone_pos for out-of-cone friendlies, got " .. bone_calls)

  -- (b) Unseen friendly just outside exact front cone (x=1.6m at z=8m: inside coarse 2.27m, outside exact 1.07m):
  --     Must STILL incur ZERO raycasts because exact perp_sqr check runs before has_clear_backstop!
  now = now + 600
  set_friends({ make_friend(201, 1.6, 0, 8.0, false) })
  ray_calls = 0
  assert(ev:evaluate() == false, "ally at perp=1.6m (>1.07m) at z=8m must not block")
  assert(ray_calls == 0, "ally outside exact front cone must incur ZERO has_clear_backstop raycasts, got " .. ray_calls)

  -- (c) Unseen friendly INSIDE front cone (x=0.3m at z=8m): MUST raycast and block when open, allow when behind wall
  now = now + 600
  set_friends({ make_friend(202, 0.3, 0, 8.0, false) })
  ray_calls = 0
  pick_cover_ret = -1.0
  assert(ev:evaluate() == true, "unseen ally inside front cone with open LOS must block fire")
  assert(ray_calls >= 1, "unseen ally inside front cone must run backstop raycast")

  now = now + 600
  pick_cover_ret = 2.0
  ray_calls = 0
  assert(ev:evaluate() == false, "unseen ally inside front cone behind solid wall must allow fire")
  assert(ray_calls >= 1)

  -- (d) Backstop refinement: encircling friendlies 3.0m off-axis behind target (z=35) or 40m behind 15m target (z=55)
  --     must NOT silence shooter, while ally directly behind target (x=0.5, z=22) MUST still block!
  pick_cover_ret = -1.0
  now = now + 600
  set_friends({
    make_friend(203, 3.0, 0, 35.0, false), -- 20m behind target, 3.0m off-axis (> 2.5m narrowed backstop cap)
    make_friend(204, 0.2, 0, 55.0, false), -- 40m behind 15m target (> 45m narrowed backstop depth)
  })
  assert(ev:evaluate() == false, "encircling off-axis / far-behind friendlies must not silence shooter")

  now = now + 600
  set_friends({ make_friend(205, 0.5, 0, 22.0, false) }) -- 7m directly behind target
  assert(ev:evaluate() == true, "ally directly behind target at 22m must still block fire")
end)

--------------------------------------------------------------------------------
-- 6. xr_motivator.is_bucket_due: no catch-up backlog death spiral under load
--------------------------------------------------------------------------------
case("6_xr_motivator_is_bucket_due_no_catchup_backlog", function()
  local now = 1000
  local env = make_env({
    time_global = function() return now end,
    get_console = function() return nil end,
    object_binder = {},
    db = { storage = {}, actor = nil },
    RegisterScriptCallback = function() end,
    npc_in_actor_frustrum = function() return false end,
    gw_squad_combat = { combat_active = function() return false end },
  })
  load_in_env("gamedata/scripts/xr_motivator.script", env)

  -- Extract local is_bucket_due via upvalues of should_run_slow -> motivator_binder:update
  local is_bucket_due
  local function find_upvalue(fn, target, depth, seen)
    if type(fn) ~= "function" or depth > 5 or seen[fn] then return nil end
    seen[fn] = true
    for i = 1, 60 do
      local k, v = debug.getupvalue(fn, i)
      if not k then break end
      if k == target then return v end
      if type(v) == "function" then
        local found = find_upvalue(v, target, depth + 1, seen)
        if found then return found end
      end
    end
    return nil
  end
  is_bucket_due = find_upvalue(env.motivator_binder.update, "is_bucket_due", 0, {})
  assert(type(is_bucket_due) == "function", "must locate is_bucket_due in xr_motivator.script")

  local self_st = {}
  -- Initial setup at t=1000 with object_id=8 (offset=0), interval=1000 -> due immediately at t=1000
  assert(is_bucket_due(self_st, "__npc_slow", 8, 1000) == true, "initial tick with offset 0 is due")
  assert(self_st.__npc_slow_next == 2000, "next due time should be 2000")

  -- Simulate massive 5-second lag spike / scheduler stall (t jumps from 1000 to 6500)
  now = 6500
  assert(is_bucket_due(self_st, "__npc_slow", 8, 1000) == true, "bucket is due after 5.5s stall")
  assert(self_st.__npc_slow_next == 7500,
    "next_key must jump to now + interval (7500), NOT old_next + interval (3000), got " .. tostring(self_st.__npc_slow_next))

  -- Consecutive 30ms frames right after stall must NOT fire catch-up backlog bursts!
  for step = 1, 10 do
    now = now + 30
    assert(is_bucket_due(self_st, "__npc_slow", 8, 1000) == false,
      "frame +" .. (step * 30) .. "ms after stall must NOT fire catch-up burst")
  end

  -- Once full interval elapses (t=7500), it fires cleanly once again
  now = 7500
  assert(is_bucket_due(self_st, "__npc_slow", 8, 1000) == true, "fires cleanly once full interval elapses")
  assert(self_st.__npc_slow_next == 8500)
end)

print(string.format("\nSUMMARY: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end

-- Regression tests for #243 Part B (R13 fire tempo & rx_ff hold window):
--   1. rx_ff.script: st.__hold_until reduced from tg + 500 to tg + (gw_active and 160 or 260)
--   2. state_mgr.script: recent_same retarget-skip window raised from < 400 to < 1800ms,
--      while preserving initial (200ms), target-switch (150ms), and _turn_settle_until (110ms)
--   3. state_mgr.script + state_mgr_weapon.script: default burst queue {8, 120 + (id % 5) * 15, 0}
--      gives 8-round bursts, 120-180ms staggered pauses, and aim_time = 0 preserved
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_r13_tempo_and_ff.lua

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
-- 1. rx_ff.script: st.__hold_until = tg + (gw_active and 160 or 260)
--------------------------------------------------------------------------------
case("1_rx_ff_hold_until_160_gw_active_and_260_legacy", function()
  local now = 10000
  local gw_role = true
  local be = {
    _id = 900,
    id = function(s) return s._id end,
    alive = function() return true end,
    position = function() return make_vec(0, 0, 20) end,
    center = function() return make_vec(0, 1.0, 20) end,
  }
  local wpn = {
    _weapon = true,
    id = function() return 501 end,
    section = function() return "wpn_ak74" end,
    get_state = function() return 12 end, -- eFire so gw_active evaluates even in non-fire sm state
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
    active_item = function() return wpn end,
    set_item = function() end,
    relation = function(_, o) return (o and o._friend) and 0 or 2 end,
    see = function() return true end,
  }
  local ally = {
    _id = 21,
    _friend = true,
    id = function(s) return s._id end,
    alive = function() return true end,
    wounded = function() return false end,
    position = function() return make_vec(0.1, 0, 5) end,
    center = function() return make_vec(0.1, 1.0, 5) end,
  }

  local env = make_env({
    time_global = function() return now end,
    MAX_U32_TYPE_SIZE = 4294967295,
    object = { idle = 99 },
    game_object = { friend = 0, enemy = 2, neutral = 1 },
    state_mgr = { get_state = function() return "threat_fire" end, set_state = function() end },
    gw_squad_combat = {
      active_role = function() return gw_role end,
      get_role = function() return gw_role and "hold" or nil end,
    },
    db = {
      storage = { [10] = {} },
      OnlineStalkers = {},
      used_level_vertex_ids = {},
      actor = nil,
    },
    alife = function() return nil end,
    IsStalker = function() return true end,
    IsWeapon = function(o) return o and o._weapon == true end,
    alun_utils = {
      safe_bone_pos = function(obj) return obj:center() end,
    },
    level = {
      object_by_id = function() return nil end,
      ray_pick_cover = function() return -1.0 end,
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

  -- (a) Active gw_squad_combat fighter: __hold_until == tg + 160
  gw_role = true
  set_friends({ ally })
  assert(ev:evaluate() == true, "ally in LOS must block fire")
  assert(st.__hold_until == now + 160,
    "gw_active fighter must set __hold_until = tg + 160, got " .. tostring(st.__hold_until - now))

  -- Ally leaves LOS; hold persists while < 160ms, releases immediately at >= 160ms
  st.vertex_id = 55
  set_friends({})
  now = now + 100
  assert(ev:evaluate() == true, "gw_active hold persists at +100ms (<160ms)")
  now = now + 60 -- +160ms
  assert(ev:evaluate() == false, "gw_active hold must release at +160ms (no 500ms freeze)")
  assert(st.__hold_until == nil, "__hold_until must be cleared after release")

  -- (b) Legacy / non-gw_active NPC: __hold_until == tg + 260
  gw_role = false
  now = now + 500
  set_friends({ ally })
  assert(ev:evaluate() == true, "legacy ally in LOS must block fire")
  assert(st.__hold_until == now + 260,
    "non-gw_active shooter must set __hold_until = tg + 260, got " .. tostring(st.__hold_until - now))

  st.vertex_id = 56
  set_friends({})
  now = now + 200
  assert(ev:evaluate() == true, "non-gw_active hold persists at +200ms (<260ms)")
  now = now + 60 -- +260ms
  assert(ev:evaluate() == false, "non-gw_active hold must release at +260ms")
end)

--------------------------------------------------------------------------------
-- 2. state_mgr.script: recent_same < 1800ms across cover duck / rx_ff crossing
--    while keeping initial (200ms), target-switch (150ms), and _turn_settle_until (110ms)
--------------------------------------------------------------------------------
case("2_state_mgr_recent_same_1800ms_and_turn_settle_preserved", function()
  local now = 50000
  local calls = {}
  local head_dir = make_vec(0, 0, 1)
  local wpn = {
    _weapon = true,
    id = function() return 601 end,
    get_state = function() return 1 end,
    get_ammo_in_magazine = function() return 30 end,
  }
  local enemy1 = { id = function() return 702 end, alive = function() return true end, position = function() return make_vec(0, 0, 20) end }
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
    best_enemy = function() return enemy1 end,
    special_danger_move = function() return false end,
    set_item = function(_, act) calls[#calls + 1] = act end,
  }
  local objs = { [702] = enemy1, [703] = enemy2 }
  local env = make_env({
    time_global = function() return now end,
    object = { idle = 1, fire1 = 2, aim1 = 4 },
    look = { fire_point = 1, danger = 2, path_dir = 3, cur_dir = 4 },
    move = { stand = 1, run = 2, walk = 3, standing = 1 },
    body_state = { standing = 1 },
    sight = { danger = 1 },
    game_object = {},
    db = { storage = { [701] = {}, [702] = { object = enemy1 }, [703] = { object = enemy2 } } },
    device = function() return { frame = 10 } end,
    stalker_ids = { action_combat_planner = 1, action_danger_planner = 2, action_anomaly_planner = 3 },
    xrs_facer = { actid_facer = 10, actid_steal_up_facer = 11 },
    xr_danger = { actid = 12 },
    xr_actions_id = { stohe_meet_base = 100 },
    state_mgr = { cached_eval = function(_, _, fn, ...) return fn(...) end },
    state_lib = {
      states = {
        idle = { weapon = "unstrapped", movement = 1, mental = 1, bodystate = 1 },
        hide_na = { weapon = "unstrapped", movement = 1, mental = 1, bodystate = 1 },
        threat_fire = { weapon = "fire", movement = 1, mental = 1, bodystate = 1, direction = 1 },
      },
    },
    state_mgr_goap = { properties = { direction = 10 }, operators = { ["end"] = 1, locked = 2 }, goap_graph = function() end },
    state_mgr_weapon = {
      get_weapon = function() return wpn end,
      strappable_weapon = function() return true end,
      weapon_locked = function() return false end,
      get_queue_params = function(_, _, ov) return ov[1], ov[2] end,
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
  local act = env.act_state_mgr_end("end", mgr)
  act.object = npc

  -- Initial fire target -> 200ms _retarget_until
  mgr:set_state("threat_fire", nil, nil, { look_object = enemy1 }, { gw_fire_target_id = 702 })
  assert(mgr._retarget_until == now + 200, "initial target must set 200ms _retarget_until")

  -- Cover duck (hide_na) clears fire target; 1650ms later (< 1800ms) resuming SAME target 702 skips 200ms penalty!
  now = now + 100
  mgr:set_state("hide_na", nil, nil, { look_object = enemy1 })
  assert(mgr.last_fire_target_id == 702 and mgr.last_fire_cleared_at == now)

  now = now + 1650 -- 1650ms < 1800ms (typical cover duck duration)
  mgr:set_state("threat_fire", nil, nil, { look_object = enemy1 }, { gw_fire_target_id = 702 })
  assert(mgr._retarget_until == nil,
    "resuming same target after 1650ms (<1800ms) cover duck must clear _retarget_until")
  calls = {}
  act:execute()
  assert(#calls == 1 and calls[1] == env.object.fire1,
    "immediate fire1 after <1800ms cover duck on same target")

  -- Direct target switch 702 -> 703 -> 150ms _retarget_until
  now = now + 100
  mgr:set_state("threat_fire", nil, nil, { look_object = enemy2 }, { gw_fire_target_id = 703 })
  assert(mgr._retarget_until == now + 150, "direct target switch must keep 150ms _retarget_until")

  -- Clearing and resuming DIFFERENT target within <1800ms -> 200ms _retarget_until
  now = now + 100
  mgr:set_state("hide_na", nil, nil, { look_object = enemy2 })
  now = now + 500
  mgr:set_state("threat_fire", nil, nil, { look_object = enemy1 }, { gw_fire_target_id = 702 })
  assert(mgr._retarget_until == now + 200, "different target after clear must still set 200ms _retarget_until")

  -- Clearing and resuming SAME target after >= 1800ms -> 200ms _retarget_until
  now = now + 100
  mgr:set_state("hide_na", nil, nil, { look_object = enemy1 })
  now = now + 1800
  mgr:set_state("threat_fire", nil, nil, { look_object = enemy1 }, { gw_fire_target_id = 702 })
  assert(mgr._retarget_until == now + 200, "same target after >=1800ms must set 200ms _retarget_until")

  -- _turn_settle_until = 110ms remains intact when dot < 0.85
  mgr.gw_fire_target_id = nil
  mgr.target_state = "idle"
  head_dir = make_vec(0.866, 0, 0.5)
  mgr:set_state("threat_fire", nil, nil, { look_object = enemy1 }, { gw_fire_target_id = 702 })
  assert(mgr._turn_acquire == true, "large turn (<0.85) must still arm _turn_acquire")
  head_dir = make_vec(0, 0, 1)
  calls = {}
  act:execute()
  assert(#calls == 1 and calls[1] == env.object.aim1, "starts 110ms aim1 settle")
  assert(mgr._turn_settle_until == now + 110, "_turn_settle_until must remain 110ms")
end)

--------------------------------------------------------------------------------
-- 3. state_mgr.script + state_mgr_weapon.script: staggered burst queue
--    {8, 120 + (self.object:id() % 5) * 15, 0} with aim_time = 0 preserved
--------------------------------------------------------------------------------
case("3_state_mgr_staggered_8_round_burst_and_zero_aim_time", function()
  local expected_pauses = {
    [100] = 120, -- 100 % 5 == 0 -> 120ms
    [101] = 135, -- 101 % 5 == 1 -> 135ms
    [102] = 150, -- 102 % 5 == 2 -> 150ms
    [103] = 165, -- 103 % 5 == 3 -> 165ms
    [104] = 180, -- 104 % 5 == 4 -> 180ms
  }

  local seen_pauses = {}
  for npc_id, exp_pause in pairs(expected_pauses) do
    local now = 60000
    local cur_aim_time = 500
    local fire_args = nil
    local wpn = {
      _weapon = true,
      id = function() return 800 + npc_id end,
      get_state = function() return 1 end,
      get_ammo_in_magazine = function() return 30 end,
    }
    local enemy = {
      id = function() return 900 end,
      alive = function() return true end,
      position = function() return make_vec(0, 0, 20) end,
    }
    local npc = {
      id = function() return npc_id end,
      position = function() return make_vec(0, 0, 0) end,
      direction = function() return make_vec(0, 0, 1) end,
      head_orientation = function() return make_vec(0, 0, 1) end,
      is_body_turning = function() return false end,
      weapon_unstrapped = function() return true end,
      weapon_strapped = function() return false end,
      best_weapon = function() return wpn end,
      active_item = function() return wpn end,
      best_enemy = function() return enemy end,
      special_danger_move = function() return false end,
      aim_time = function(_, w, val)
        assert(w == wpn)
        if val ~= nil then cur_aim_time = val end
        return cur_aim_time
      end,
      set_item = function(_, act, item, q1, q2)
        if act == 2 then
          fire_args = { act = act, item = item, q1 = q1, q2 = q2 }
        end
      end,
    }

    local db_tbl = { storage = { [npc_id] = {}, [900] = { object = enemy } } }
    local weapon_env = make_env({
      db = db_tbl,
      state_lib = { states = {} },
      weapon_states = {},
    })
    load_in_env("gamedata/scripts/state_mgr_weapon.script", weapon_env)

    local env = make_env({
      time_global = function() return now end,
      object = { idle = 1, fire1 = 2, aim1 = 4 },
      look = { fire_point = 1, danger = 2, path_dir = 3, cur_dir = 4 },
      move = { stand = 1, run = 2, walk = 3, standing = 1 },
      body_state = { standing = 1 },
      sight = { danger = 1 },
      game_object = {},
      db = db_tbl,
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
      state_mgr_weapon = weapon_env,
      state_mgr_animation = {},
      state_mgr_animstate = {},
      state_mgr_bodystate = {},
      state_mgr_direction = { turn = function() end, look_position_type = function() return 0 end },
      state_mgr_mental = {},
      state_mgr_movement = {},
      state_mgr_smart_cover = {},
      xr_logic = { pick_section_from_condlist = function() end },
      level = { object_by_id = function(id) return id == 900 and enemy or nil end },
      IsWeapon = function(w) return w == wpn end,
    })
    load_in_env("gamedata/scripts/state_mgr.script", env)

    local mgr = env.state_manager(npc)
    mgr.planner = {
      initialized = function() return true end,
      current_action_id = function() return 1 end,
      evaluator = function() return { evaluate = function() return true end } end,
    }
    local act = env.act_state_mgr_end("end", mgr)
    act.object = npc

    mgr:set_state("threat_fire", nil, nil, { look_object = enemy }, { gw_fire_target_id = 900 })
    act:execute()

    assert(fire_args ~= nil, "must invoke set_item(fire1, ...) for npc " .. npc_id)
    assert(fire_args.q1 == 8, "burst count must be 8, got " .. tostring(fire_args.q1))
    assert(fire_args.q2 == exp_pause,
      string.format("npc %d pause must be %d, got %s", npc_id, exp_pause, tostring(fire_args.q2)))
    assert(cur_aim_time == 0, "aim_time must be set to 0 during burst fire, got " .. tostring(cur_aim_time))
    assert(db_tbl.storage[npc_id].old_aim_time == 500, "old_aim_time must be preserved as 500")
    seen_pauses[fire_args.q2] = true

    -- Leaving fire restores old_aim_time via get_queue_params(..., nil)
    local d1, d2 = weapon_env.get_queue_params(npc, { animation = nil }, nil)
    assert(d1 == 3 and d2 == 1000 and cur_aim_time == 500 and db_tbl.storage[npc_id].old_aim_time == nil,
      "leaving fire must restore old_aim_time=500")
  end

  local distinct = 0
  for _ in pairs(seen_pauses) do distinct = distinct + 1 end
  assert(distinct == 5, "expected 5 distinct staggered pause buckets (120..180ms), got " .. distinct)
end)

print(string.format("\nSUMMARY: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end

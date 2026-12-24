-- Round 26 regression tests: 3D aiming before fire (pitch + engine target + pose/run settle)
--
--   1. R26_1_vertical_pitch_sky_and_floor_blocked_even_when_yaw_aligned
--   2. R26_2_head_target_orientation_exact_engine_gate
--   3. R26_3_vertical_retarget_arms_turn_acquire_and_settle
--   4. R26_4_crouch_stand_pose_transition_holds_aim1_with_200ms_cap
--   5. R26_5_run_to_stand_raises_aim1_before_fire
--   6. R26_6_anti_stall_safety_on_geometric_mismatch
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_r26_3d_aim_before_fire.lua < /dev/null

local function make_vec(x, y, z)
  return {
    x = x or 0, y = y or 0, z = z or 0,
    set = function(self, a, b, c)
      if type(a) == "table" then self.x, self.y, self.z = a.x, a.y, a.z
      else self.x, self.y, self.z = a, b, c end
      return self
    end,
    sub = function(self, a, b)
      self.x, self.y, self.z = a.x - b.x, a.y - b.y, a.z - b.z
      return self
    end,
    normalize = function(self)
      local l = math.sqrt(self.x * self.x + self.y * self.y + self.z * self.z)
      if l > 1e-8 then self.x, self.y, self.z = self.x / l, self.y / l, self.z / l end
      return self
    end,
  }
end

local function make_env(extra)
  local env
  env = setmetatable({
    class = function(name)
      local cls = {}
      local mt = {
        __call = function(_, ...)
          local obj = setmetatable({}, { __index = cls })
          if obj.__init then obj:__init(...) end
          return obj
        end,
      }
      setmetatable(cls, mt)
      env[name] = cls
      return function(base)
        if base then mt.__index = base end
      end
    end,
    property_evaluator = { __init = function() end },
    action_base = { __init = function() end, initialize = function() end, execute = function() end, finalize = function() end },
    super = function() end,
    printf = function() end,
    vector = function() return make_vec(0, 0, 0) end,
    math = math, table = table, string = string, pairs = pairs, ipairs = ipairs,
    type = type, tostring = tostring, tonumber = tonumber, pcall = pcall, next = next,
    select = select, setmetatable = setmetatable, getmetatable = getmetatable,
  }, { __index = _G })
  for k, v in pairs(extra or {}) do env[k] = v end
  return env
end

local function new_rig(opts)
  opts = opts or {}
  local now = 100000
  local calls = {}
  local flags = {
    turning = false,
    wpn_state = 1,
    mag_ammo = 30,
    body_st = 1,      -- move.standing
    tgt_body_st = 1,
    mv_type = 1,      -- move.stand
  }
  local head_dir = make_vec(0, 0, 1)
  local head_tgt = opts.with_head_target and make_vec(0, 0, 1) or nil
  local npc_pos = make_vec(0, 0, 0)
  local enemy_pos = make_vec(0, 0, 20)
  local wpn = {
    _weapon = true,
    id = function() return 601 end,
    get_state = function() return flags.wpn_state end,
    get_ammo_in_magazine = function() return flags.mag_ammo end,
  }
  local enemy = {
    id = function() return 702 end,
    alive = function() return true end,
    position = function() return enemy_pos end,
  }
  local npc = {
    id = function() return 701 end,
    alive = function() return true end,
    position = function() return npc_pos end,
    direction = function() return head_dir end,
    head_orientation = function() return head_dir end,
    is_body_turning = function() return flags.turning end,
    body_state = function() return flags.body_st end,
    target_body_state = function() return flags.tgt_body_st end,
    movement_type = function() return flags.mv_type end,
    weapon_unstrapped = function() return true end,
    weapon_strapped = function() return false end,
    best_weapon = function() return wpn end,
    active_item = function() return wpn end,
    best_enemy = function() return enemy end,
    special_danger_move = function() return false end,
    set_item = function(_, act) calls[#calls + 1] = act end,
  }
  if opts.with_head_target then
    npc.head_target_orientation = function() return head_tgt end
  end
  local objs = { [702] = enemy }
  local env = make_env({
    time_global = function() return now end,
    object = { idle = 1, fire1 = 2, aim1 = 4 },
    look = { fire_point = 1, danger = 2, path_dir = 3, cur_dir = 4 },
    move = { stand = 1, run = 2, walk = 3, standing = 1, crouch = 0 },
    body_state = { standing = 1, crouch = 0 },
    sight = { danger = 1 },
    game_object = {},
    db = { storage = { [701] = {}, [702] = { object = enemy } } },
    device = function() return { frame = 10 } end,
    stalker_ids = { action_combat_planner = 1, action_danger_planner = 2, action_anomaly_planner = 3 },
    xrs_facer = { actid_facer = 10, actid_steal_up_facer = 11 },
    xr_danger = { actid = 12 },
    xr_actions_id = { stohe_meet_base = 100 },
    state_mgr = { cached_eval = function(_, _, fn, ...) return fn(...) end },
    state_lib = {
      states = {
        idle = { weapon = "unstrapped", movement = 1, mental = 1, bodystate = 1 },
        assault = { weapon = "unstrapped", movement = 2, mental = 1, bodystate = 1 },
        hide_na = { weapon = "unstrapped", movement = 1, mental = 1, bodystate = 0 },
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
    utils = { vector_cmp = function() return false end },
    level = { object_by_id = function(id) return objs[id] end },
    IsWeapon = function(w) return w == wpn end,
  })
  local chunk = assert(loadfile("gamedata/scripts/state_mgr.script"))
  setfenv(chunk, env)
  chunk()

  local mgr = env.state_manager(npc)
  mgr.planner = {
    initialized = function() return true end,
    current_action_id = function() return 1 end,
    evaluator = function() return { evaluate = function() return true end } end,
  }
  local act = env.act_state_mgr_end("end", mgr)
  act.object = npc
  act.st = mgr

  return {
    env = env, mgr = mgr, act = act, npc = npc, enemy = enemy, flags = flags,
    calls = calls,
    clear_calls = function() for i = #calls, 1, -1 do calls[i] = nil end end,
    advance = function(ms) now = now + ms end,
    time = function() return now end,
    set_head = function(x, y, z) head_dir = make_vec(x, y, z) end,
    set_head_tgt = function(x, y, z) head_tgt = make_vec(x, y, z) end,
    set_enemy_pos = function(x, y, z) enemy_pos = make_vec(x, y, z) end,
  }
end

local passed = 0
local function case(name, fn)
  fn()
  passed = passed + 1
  print("PASS " .. name)
end

-- 1. Sky / floor pitch mismatch blocked even when yaw aligned & is_body_turning()==false
case("R26_1_vertical_pitch_sky_and_floor_blocked_even_when_yaw_aligned", function()
  local r = new_rig()
  r.mgr.target_state = "threat_fire"
  r.mgr.look_object = 702
  r.mgr.gw_fire_target_id = 702
  r.flags.turning = false
  r.mgr._retarget_until = nil
  r.set_enemy_pos(0, 0, 20)

  -- +20 deg skyward pitch (yaw perfectly aligned) -> blocked
  r.set_head(0, 0.34, 0.94)
  r.clear_calls()
  r.act:execute()
  assert(#r.calls == 0, "skyward +20 deg pitch must block fire1 even when is_body_turning()==false")

  -- Active eFire (ws=12) while pitched -18 deg downward -> stops to idle
  r.flags.wpn_state = 12
  r.set_head(0, -0.31, 0.95)
  r.clear_calls()
  r.act:execute()
  assert(#r.calls == 1 and r.calls[1] == r.env.object.idle,
    "downward -18 deg pitch during eFire must cease to object.idle")

  -- Level to ~1.1 deg (y=0.02) -> immediately fires fire1
  r.flags.wpn_state = 1
  r.set_head(0, 0.02, 0.9998)
  r.clear_calls()
  r.act:execute()
  assert(#r.calls == 1 and r.calls[1] == r.env.object.fire1,
    "aligned pitch (y=0.02) must immediately resume fire1")
end)

-- 2. Exact C++ engine head_target_orientation gate (yaw + pitch)
case("R26_2_head_target_orientation_exact_engine_gate", function()
  local r = new_rig({ with_head_target = true })
  r.mgr.target_state = "threat_fire"
  r.mgr.look_object = 702
  r.mgr.gw_fire_target_id = 702
  r.flags.turning = false
  r.set_enemy_pos(0, 6.8, 20) -- 2nd-floor window ~19 deg elevation
  r.set_head_tgt(0, 0.32, 0.947)
  r.set_head(0, 0.10, 0.995)  -- still climbing (ht_pitch_err = 0.22 > 0.04)

  r.clear_calls()
  r.act:execute()
  assert(#r.calls == 0, "head_orientation climbing toward head_target_orientation must block fire1")

  -- Converged within threshold (ht_pitch_err = 0.02 <= 0.04)
  r.set_head(0, 0.30, 0.954)
  r.clear_calls()
  r.act:execute()
  assert(#r.calls == 1 and r.calls[1] == r.env.object.fire1,
    "once head_orientation converges to head_target_orientation, fire1 starts immediately")
end)

-- 3. Vertical retarget (2nd-floor -> ground) arms _turn_acquire and 110ms aim1 settle
case("R26_3_vertical_retarget_arms_turn_acquire_and_settle", function()
  local r = new_rig()
  r.mgr.target_state = "idle"
  r.set_enemy_pos(0, 0, 20)
  r.set_head(0, 0.35, 0.937) -- looking up at 2nd floor window
  r.mgr:set_state("threat_fire", nil, nil, { look_object = r.enemy }, { gw_fire_target_id = 702 })
  assert(r.mgr._turn_acquire == true, "vertical pitch jump >=0.12 must arm _turn_acquire")

  -- Pitch finishes descending to ground enemy -> enters 110ms object.aim1 settle
  r.set_head(0, 0.01, 0.9999)
  r.clear_calls()
  r.act:execute()
  assert(#r.calls == 1 and r.calls[1] == r.env.object.aim1,
    "aligned vertical retarget must hold object.aim1 during 110ms settle")

  r.advance(120)
  r.clear_calls()
  r.act:execute()
  assert(#r.calls == 1 and r.calls[1] == r.env.object.fire1,
    "after 110ms settle, fire1 begins")
end)

-- 4. Crouch <-> stand body_state transition holds aim1 with 200ms safety cap
case("R26_4_crouch_stand_pose_transition_holds_aim1_with_200ms_cap", function()
  local r = new_rig()
  r.mgr.target_state = "threat_fire"
  r.mgr.look_object = 702
  r.mgr.gw_fire_target_id = 702
  r.flags.body_st = 0     -- crouch
  r.flags.tgt_body_st = 1 -- standing
  r.set_head(0, 0, 1)

  r.clear_calls()
  r.act:execute()
  assert(#r.calls == 1 and r.calls[1] == r.env.object.aim1,
    "mid crouch->stand transition must hold object.aim1")

  -- Complete pose transition before 200ms -> fires immediately
  r.flags.body_st = 1
  r.clear_calls()
  r.act:execute()
  assert(#r.calls == 1 and r.calls[1] == r.env.object.fire1,
    "completing body_state transition must immediately fire")

  -- Safety cap: if stuck mid-transition >200ms, never stalls permanently
  r.flags.body_st = 0
  r.clear_calls()
  r.act:execute()
  assert(#r.calls == 1 and r.calls[1] == r.env.object.aim1)
  r.advance(220)
  r.clear_calls()
  r.act:execute()
  assert(#r.calls == 1 and r.calls[1] == r.env.object.fire1,
    "pose transition guard must release after 200ms safety cap")
end)

-- 5. Run -> stand transition holds aim1 up to 160ms before firing
case("R26_5_run_to_stand_raises_aim1_before_fire", function()
  local r = new_rig()
  r.mgr.target_state = "assault" -- movement = move.run (2)
  r.flags.mv_type = 2            -- still running
  r.set_head(0, 0, 1)
  r.mgr:set_state("threat_fire", nil, nil, { look_object = r.enemy }, { gw_fire_target_id = 702 })
  assert(r.mgr._need_aim_raise ~= nil, "assault->threat_fire must arm _need_aim_raise")

  r.clear_calls()
  r.act:execute()
  assert(#r.calls == 1 and r.calls[1] == r.env.object.aim1,
    "while still in move.run after assault->threat_fire, must hold object.aim1")

  -- Once stopped (movement_type == move.stand) -> fires immediately
  r.flags.mv_type = 1
  r.clear_calls()
  r.act:execute()
  assert(#r.calls == 1 and r.calls[1] == r.env.object.fire1,
    "once stopped in move.stand and aligned, fire1 begins immediately")

  -- If still in move.run past 160ms -> cap releases
  r.mgr.target_state = "assault"
  r.mgr.gw_fire_target_id = nil
  r.flags.mv_type = 2
  r.mgr:set_state("threat_fire", nil, nil, { look_object = r.enemy }, { gw_fire_target_id = 702 })
  r.advance(170)
  r.clear_calls()
  r.act:execute()
  assert(#r.calls == 1 and r.calls[1] == r.env.object.fire1,
    "after 160ms raise cap, fire1 must not stall")
end)

-- 6. Anti-stall safety on Check B geometric mismatch
case("R26_6_anti_stall_safety_on_geometric_mismatch", function()
  local r = new_rig() -- no head_target_orientation
  r.mgr.target_state = "threat_fire"
  r.mgr.look_object = 702
  r.mgr.gw_fire_target_id = 702
  r.set_enemy_pos(0, 0, 20)
  r.set_head(0, 0.08, 0.9968) -- yaw=1.0, slight pitch mismatch > 0.045

  r.clear_calls()
  r.act:execute()
  assert(#r.calls == 0, "first tick of geometric pitch mismatch must hold fire")

  r.advance(560)
  r.clear_calls()
  r.act:execute()
  assert(#r.calls == 1 and r.calls[1] == r.env.object.fire1,
    "after 550ms with yaw dot >= 0.95, anti-stall safety must allow fire1")
end)

print("ALL R26 3D AIMING TESTS PASSED (" .. passed .. "/6)")

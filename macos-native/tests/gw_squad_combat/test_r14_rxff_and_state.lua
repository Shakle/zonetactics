-- Regression tests for R14 rx_ff & state_mgr fixes:
--   1. rx_ff.script:374 hold_cone = self.st.__verso_active == true (burst_r stays stable past 160ms hold expiry)
--   2. rx_ff.script:578 gw_active and st.__verso_active ~= true (action_verso re-evaluates check_all_in_los instead of blind 160ms self-abort, while fresh non-firing gw_active fighter is still not hijacked)
--   3. state_mgr.script act_state_mgr_end:execute() synchronously guards object.fire1 on db.storage[sid].rx_dont_shoot -> object.idle
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_r14_rxff_and_state.lua

local passed = 0
local function case(name, fn)
  fn()
  passed = passed + 1
  print("PASS " .. name)
end

local V = {}
V.__index = V
local function make_vec(x, y, z)
  return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, V)
end
function V:set(x, y, z)
  if type(x) == "table" then
    self.x, self.y, self.z = x.x or 0, x.y or 0, x.z or 0
  else
    self.x, self.y, self.z = x or 0, y or 0, z or 0
  end
  return self
end
function V:sub(a, b)
  if b then
    self.x, self.y, self.z = a.x - b.x, a.y - b.y, a.z - b.z
  else
    self.x, self.y, self.z = self.x - a.x, self.y - a.y, self.z - a.z
  end
  return self
end
function V:magnitude()
  return math.sqrt(self.x * self.x + self.y * self.y + self.z * self.z)
end
function V:normalize()
  local m = self:magnitude()
  if m > 1e-6 then
    self.x, self.y, self.z = self.x / m, self.y / m, self.z / m
  end
  return self
end
function V:distance_to(o)
  local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z
  return math.sqrt(dx * dx + dy * dy + dz * dz)
end
function V:distance_to_sqr(o)
  local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z
  return dx * dx + dy * dy + dz * dz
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
    class = function(name)
      local cls = {}
      cls.__index = cls
      setmetatable(cls, {
        __call = function(c, ...)
          local inst = setmetatable({}, c)
          if inst.__init then inst:__init(...) end
          return inst
        end,
      })
      env[name] = cls
      return cls
    end,
    property_evaluator = { __init = function() end, evaluate = function() return false end },
    action_base = { __init = function() end, initialize = function() end, execute = function() end, finalize = function() end },
    super = function() end,
    world_property = function(k, v) return { k = k, v = v } end,
    vector = function() return make_vec(0, 0, 0) end,
    vector_rotate_y = function(v, deg)
      local a = math.rad(deg)
      local c, s = math.cos(a), math.sin(a)
      return make_vec(v.x * c - v.z * s, v.y, v.x * s + v.z * c)
    end,
    printf = function() end,
    MAX_U32_TYPE_SIZE = 4294967295,
    IsStalker = function(o) return o and o._stalker ~= false and not o._monster and not o._non_living end,
    IsMonster = function(o) return o and o._monster == true end,
    IsWeapon = function(o) return o and o._weapon == true end,
    move = { stand = 0, walk = 1, run = 2, crouch = 3, standing = 4 },
    game_object = { friend = 0, neutral = 1, enemy = 2 },
    object = { idle = 99, fire1 = 100, aim1 = 101 },
    stalker_ids = { action_combat_planner = 89, action_danger_planner = 90, action_anomaly_planner = 91 },
    alun_utils = {
      safe_bone_pos = function(o) return o:center() end,
      vector_copy_by_val = function(v) return make_vec(v.x, v.y, v.z) end,
      try_to_strafe = function() return nil end,
      try_go_aside_object = function() return nil end,
      parse_list = function() return {} end,
    },
    utils = {
      level_vertex_position = function(vid) return make_vec(0, 0, vid * 0.7) end,
      send_to_nearest_accessible_vertex = function(_, vid) return vid end,
    },
    ini_file = function()
      return {
        section_exist = function() return false end,
        r_float_ex = function(_, _, _, d) return d end,
        r_bool_ex = function(_, _, _, d) return d end,
        r_string_ex = function(_, _, _, d) return d end,
      }
    end,
    system_ini = function()
      return {
        section_exist = function() return false end,
        r_float_ex = function(_, _, _, d) return d end,
        r_bool_ex = function(_, _, _, d) return d end,
        r_string_ex = function(_, _, _, d) return d end,
      }
    end,
  }
  if extra then
    for k, v in pairs(extra) do
      env[k] = v
    end
  end
  env._G = env
  return env
end

local function load_in_env(path, env)
  local chunk = assert(loadfile(path))
  setfenv(chunk, env)
  return chunk()
end

local function build_rx_ff_harness(opts)
  opts = opts or {}
  local now = opts.now or 10000
  local wpn_state = opts.wpn_state or 12
  local sm_state = opts.initial_sm_state or "threat_fire"
  local gw_active = opts.gw_active ~= false
  local strafe_vid = opts.strafe_vid

  local enemy_pos = make_vec(0, 0, 20)
  local enemy = {
    _id = 900,
    id = function(s) return s._id end,
    alive = function() return true end,
    position = function() return enemy_pos end,
    center = function() return make_vec(enemy_pos.x, enemy_pos.y + 1.0, enemy_pos.z) end,
  }
  local wpn = {
    _weapon = true,
    id = function() return 501 end,
    section = function() return "wpn_ak74" end,
    get_state = function() return wpn_state end,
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
    level_vertex_id = function() return 100 end,
    best_enemy = function() return enemy end,
    active_item = function() return wpn end,
    target_body_state = function() return 4 end,
    is_body_turning = function() return false end,
    in_smart_cover = function() return false end,
    use_smart_covers_only = function() end,
    set_item = function(_, act)
      if act == 99 then wpn_state = 1 end
    end,
    relation = function(_, o) return (o and o._friend) and 0 or 2 end,
    see = function() return true end,
  }

  local storage_10 = {}
  local env = make_env({
    time_global = function() return now end,
    db = {
      storage = {
        [10] = storage_10,
        [900] = { object = enemy },
      },
      OnlineStalkers = {},
      used_level_vertex_ids = {},
      actor = nil,
    },
    alife = function() return nil end,
    rx_utils = {
      is_actor = function() return false end,
      read_from_ini = function(_, _, _, _, d) return d end,
      parse_list = function() return {} end,
      IsTrader = function() return false end,
    },
    rx_ai = {},
    rx_wmgr = {},
    xr_wounded = { is_wounded = function() return false end, is_heavy_wounded_by_id = function() return false end },
    gw_squad_combat = {
      active_role = function() return gw_active end,
      get_role = function() return gw_active and "cover" or "free" end,
    },
    gw_smart_cover = { owns = function() return false end },
    level = {
      object_by_id = function(id) return id == 900 and enemy or nil end,
      ray_vision_transparency = function() return 1.0 end,
    },
    RegisterScriptCallback = function() end,
  })
  local sm_obj = {
    look_object = 900,
    gw_fire_target_id = 900,
  }
  storage_10.state_mgr = sm_obj
  env.state_mgr = {
    get_state = function() return sm_state end,
    set_state = function(_, s, _, _, target, extra)
      sm_state = s
      if target then
        sm_obj.look_position = target.look_position
        sm_obj.look_object = target.look_object and target.look_object:id() or nil
      end
      if extra and extra.gw_fire_target_id then
        sm_obj.gw_fire_target_id = extra.gw_fire_target_id
      elseif not string.find(s, "fire", 1, true) then
        sm_obj.gw_fire_target_id = nil
      end
    end,
  }
  env.rx_ai.get_storage = function(id)
    env.db.storage[id] = env.db.storage[id] or {}
    return env.db.storage[id]
  end
  env.alun_utils.try_to_strafe = function() return strafe_vid end
  env.alun_utils.try_go_aside_object = function() return strafe_vid end

  load_in_env("gamedata/scripts/rx_ff.script", env)

  local ev = env.evaluator_dont_shoot(shooter, "ev_ff", storage_10)
  ev.object, ev.st = shooter, storage_10
  local act = env.action_verso(shooter, "act_ff", storage_10)
  act.object, act.st = shooter, storage_10

  local function set_ally(x, y, z)
    if not x then
      env.db.OnlineStalkers = {}
      return
    end
    local ally = {
      _id = 21,
      _friend = true,
      id = function(s) return s._id end,
      alive = function() return true end,
      wounded = function() return false end,
      position = function() return make_vec(x, y, z) end,
      center = function() return make_vec(x, y + 1.0, z) end,
    }
    env.db.OnlineStalkers = { 21 }
    env.db.storage[21] = { object = ally }
  end

  return {
    env = env,
    ev = ev,
    act = act,
    st = storage_10,
    set_ally = set_ally,
    step_time = function(dt) now = now + dt end,
    set_sm_state = function(s) sm_state = s end,
    set_wpn_state = function(s) wpn_state = s end,
  }
end

--------------------------------------------------------------------------------
-- 1. rx_ff.script:374 hold_cone keeps burst_r stable past 160ms expiry while
--    __verso_active == true (even with valid strafe vertex_id ~= nil)
--------------------------------------------------------------------------------
case("1_rx_ff_hold_cone_stable_across_160ms_re_eval", function()
  local h = build_rx_ff_harness({
    initial_sm_state = "threat_fire",
    wpn_state = 12,
    strafe_vid = 250, -- valid non-nil vertex so validate() returns true during __hold_until
  })
  -- Ally at along=3.5m, perp=0.78m: inside burst_r (0.82m) but outside gw_r (0.7375m)
  h.set_ally(0.78, 0, 3.5)
  assert(h.ev:evaluate() == true, "initial burst_r cone must block ally at perp=0.78m, along=3.5m")
  h.act:initialize()
  h.act:execute()
  assert(h.st.__verso_active == true, "action_verso must set __verso_active = true")
  assert(h.st.vertex_id == 250, "valid strafe vertex must be retained")

  -- Advance past 160ms __hold_until (ws==1, sm_state=="raid"): must re-evaluate check_all_in_los with burst_r, not shrink to gw_r!
  h.step_time(170)
  assert(h.ev:evaluate() == true, "hold_cone must keep burst_r active past 160ms while __verso_active == true")
  assert(h.st.rx_dont_shoot == true, "rx_dont_shoot must remain true while ally stays in burst_r")

  -- Negative control: ally moves clear of burst_r (perp=1.5m), then hold expires -> clean release
  h.set_ally(1.5, 0, 3.5)
  h.step_time(170)
  assert(h.ev:evaluate() == false, "once ally clears burst_r and hold expires, rx_ff must release")
  h.act:finalize()
  assert(h.st.__verso_active == nil and h.st.rx_dont_shoot == false, "finalize and release must clear flags")
end)

--------------------------------------------------------------------------------
-- 2. rx_ff.script:578 action_verso does NOT blindly self-abort at 160ms when
--    __verso_active == true, while fresh non-firing gw_active is still unhijacked
--------------------------------------------------------------------------------
case("2_rx_ff_no_blind_160ms_self_abort_while_verso_active", function()
  -- (a) Fresh non-firing gw_active fighter must still NOT be hijacked
  local h_fresh = build_rx_ff_harness({
    initial_sm_state = "hide_na",
    wpn_state = 1,
    strafe_vid = 250,
  })
  h_fresh.set_ally(0.2, 0, 2.0)
  assert(h_fresh.ev:evaluate() == false, "fresh non-firing hide_na fighter must not be hijacked")

  -- (b) Fighter already in action_verso (__verso_active == true, ws == 1, sm_state == "raid")
  local h = build_rx_ff_harness({
    initial_sm_state = "threat_fire",
    wpn_state = 12,
    strafe_vid = 250,
  })
  h.set_ally(0.2, 0, 2.0)
  assert(h.ev:evaluate() == true)
  h.act:initialize()
  h.act:execute() -- sets sm_state="raid", ws=1

  -- At +160ms, __hold_until expires while ally is still at (0.2, 0, 2.0)
  h.step_time(160)
  assert(h.ev:evaluate() == true, "action_verso must NOT blindly self-abort at 160ms while ally is still in LOS")
  -- At +320ms, still held while ally remains in LOS
  h.step_time(160)
  assert(h.ev:evaluate() == true, "action_verso must continue holding at +320ms while ally remains in LOS")

  -- Ally exits LOS -> after current 160ms hold expires, ev:evaluate() returns false
  h.set_ally(3.0, 0, 2.0)
  h.step_time(170)
  assert(h.ev:evaluate() == false, "action_verso must release cleanly once ally clears LOS and hold expires")
  h.act:finalize()
end)

--------------------------------------------------------------------------------
-- 3. state_mgr.script: act_state_mgr_end:execute() synchronously blocks
--    object.fire1 and issues object.idle when db.storage[id].rx_dont_shoot
--------------------------------------------------------------------------------
case("3_state_mgr_end_synchronous_rx_dont_shoot_guard", function()
  local now = 50000
  local calls = {}
  local dir_ready = true
  local wpn = {
    _weapon = true,
    id = function() return 601 end,
    get_state = function() return 1 end,
    get_ammo_in_magazine = function() return 30 end,
  }
  local enemy = {
    id = function() return 702 end,
    alive = function() return true end,
    position = function() return make_vec(0, 0, 20) end,
  }
  local npc = {
    id = function() return 701 end,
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
    set_item = function(_, act) calls[#calls + 1] = act end,
  }
  local db_storage = { [701] = { rx_dont_shoot = false }, [702] = { object = enemy } }
  local env = make_env({
    time_global = function() return now end,
    object = { idle = 1, fire1 = 2, aim1 = 4 },
    look = { fire_point = 1, danger = 2, path_dir = 3, cur_dir = 4 },
    move = { stand = 1, run = 2, walk = 3, standing = 1 },
    body_state = { standing = 1 },
    sight = { danger = 1 },
    db = { storage = db_storage },
    device = function() return { frame = 10 } end,
    xrs_facer = { actid_facer = 10, actid_steal_up_facer = 11 },
    xr_danger = { actid = 12 },
    xr_actions_id = { stohe_meet_base = 100 },
    state_mgr = { cached_eval = function(_, _, fn, ...) return fn(...) end },
    state_lib = {
      states = {
        idle = { weapon = "unstrapped", movement = 1, mental = 1, bodystate = 1 },
        threat_fire = { weapon = "fire", movement = 1, mental = 1, bodystate = 1, direction = 1 },
        hide_sniper_fire = { weapon = "sniper_fire", movement = 1, mental = 1, bodystate = 1, direction = 1 },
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
    level = { object_by_id = function(id) return id == 702 and enemy or nil end },
    IsWeapon = function(w) return w == wpn end,
  })
  load_in_env("gamedata/scripts/state_mgr.script", env)

  local mgr = env.state_manager(npc)
  mgr.planner = {
    initialized = function() return true end,
    current_action_id = function() return 1 end,
    evaluator = function() return { evaluate = function() return dir_ready end } end,
  }
  local act = env.act_state_mgr_end("end", mgr)
  act.object = npc

  -- Clear lane -> issues fire1
  mgr:set_state("threat_fire", nil, nil, { look_object = enemy }, { gw_fire_target_id = 702 })
  now = now + 250 -- past initial 200ms _retarget_until
  calls = {}
  act:execute()
  assert(#calls == 1 and calls[1] == env.object.fire1, "clear lane must issue object.fire1")

  -- Synchronous rx_dont_shoot = true between gw_squad_combat ticks -> immediately object.idle, never fire1
  db_storage[701].rx_dont_shoot = true
  calls = {}
  act:execute()
  assert(#calls == 1 and calls[1] == env.object.idle,
    "rx_dont_shoot == true in threat_fire must synchronously issue object.idle")

  -- Same guard for sniper_fire and even when direction evaluator is false
  mgr.target_state = "hide_sniper_fire"
  dir_ready = false
  calls = {}
  act:execute()
  assert(#calls == 1 and calls[1] == env.object.idle,
    "rx_dont_shoot == true in hide_sniper_fire must issue object.idle regardless of direction eval")

  -- Clear rx_dont_shoot -> resumes fire1
  dir_ready = true
  db_storage[701].rx_dont_shoot = false
  mgr.target_state = "threat_fire"
  calls = {}
  act:execute()
  assert(#calls == 1 and calls[1] == env.object.fire1, "clearing rx_dont_shoot must resume object.fire1")
end)

--------------------------------------------------------------------------------
-- 4. Static checks: pure CRLF, luajit -bl, ox2 < 198 on rx_ff.script & state_mgr.script
--------------------------------------------------------------------------------
case("4_static_crlf_and_local_count_rxff_and_state_mgr", function()
  for _, path in ipairs({ "gamedata/scripts/rx_ff.script", "gamedata/scripts/state_mgr.script" }) do
    local f = assert(io.open(path, "rb"))
    local data = f:read("*a")
    f:close()
    local crlf = 0
    for _ in string.gmatch(data, "\r\n") do crlf = crlf + 1 end
    local lf_only = 0
    local i = 1
    while i <= #data do
      local b = string.byte(data, i)
      if b == 10 and (i == 1 or string.byte(data, i - 1) ~= 13) then
        lf_only = lf_only + 1
      end
      i = i + 1
    end
    local cr_only = 0
    i = 1
    while i <= #data do
      local b = string.byte(data, i)
      if b == 13 and (i == #data or string.byte(data, i + 1) ~= 10) then
        cr_only = cr_only + 1
      end
      i = i + 1
    end
    assert(crlf > 0 and lf_only == 0 and cr_only == 0,
      string.format("%s pure CRLF violation: crlf=%d lf_only=%d cr_only=%d", path, crlf, lf_only, cr_only))

    local col0 = 0
    for line in string.gmatch(data, "([^\r\n]+)") do
      if string.match(line, "^local%s+") then
        col0 = col0 + 1
      end
    end
    assert(col0 + 2 < 198, string.format("%s ox2=%d >= 198", path, col0 + 2))
    assert(loadfile(path), "loadfile failed for " .. path)
  end
end)

print(string.format("\nALL R14 RX_FF & STATE_MGR TESTS PASSED (%d cases)", passed))

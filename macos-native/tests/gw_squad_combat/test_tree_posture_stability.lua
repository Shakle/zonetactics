-- Regression tests for Issue 2 (rapid crouch/stand oscillation behind tree cover while shooting)
-- and xrs_kill_wounded non-living memory_visible_objects() :alive() guard.
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_tree_posture_stability.lua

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
    stalker_ids = { action_combat_planner = 89 },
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

local CROUCH_SET = {
  hide = true,
  hide_na = true,
  hide_fire = true,
  hide_sniper_fire = true,
  sneak = true,
  sneak_run = true,
  sneak_fire = true,
}

local function build_rx_ff_harness(opts)
  opts = opts or {}
  local now = opts.now or 10000
  local wpn_state = opts.wpn_state or 12
  local target_body = opts.initial_body or 3 -- move.crouch
  local sm_state = opts.initial_sm_state or "hide_fire"
  local sm_look_pos = opts.look_pos
  local sm_look_obj = opts.look_obj
  local sm_fire_target_id = opts.fire_target_id
  local sm_history = {}
  local body_history = { target_body }
  local gw_active = opts.gw_active ~= false
  local strafe_vid = opts.strafe_vid

  local enemy_pos = make_vec(0, 0, 20)
  local enemy = {
    _id = 900,
    _see = opts.see_enemy ~= false,
    id = function(s) return s._id end,
    alive = function() return true end,
    position = function() return enemy_pos end,
    center = function() return make_vec(enemy_pos.x, enemy_pos.y + 1.0, enemy_pos.z) end,
  }
  local wpn = {
    _weapon = true,
    section = function() return "wpn_ak74" end,
    get_state = function() return wpn_state end,
  }
  local shooter_pos = make_vec(0, 0, 0)
  local shooter = {
    _id = 10,
    id = function(s) return s._id end,
    alive = function() return true end,
    position = function() return shooter_pos end,
    direction = function() return make_vec(0, 0, 1) end,
    center = function() return make_vec(0, 1.0, 0) end,
    bone_position = function()
      local y = (target_body == 3) and 0.85 or 1.40
      return make_vec(0, y, 0)
    end,
    accessible = function() return true end,
    level_vertex_id = function() return 100 end,
    best_enemy = function() return enemy end,
    active_item = function() return wpn end,
    target_body_state = function() return target_body end,
    is_body_turning = function() return false end,
    in_smart_cover = function() return false end,
    use_smart_covers_only = function() end,
    set_item = function(_, act)
      if act == 99 then wpn_state = 1 end
    end,
    relation = function(_, o) return (o and o._friend) and 0 or 2 end,
    see = function(_, o) return o and o._see == true end,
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
    look_position = sm_look_pos,
    look_object = sm_look_obj,
    gw_fire_target_id = sm_fire_target_id,
  }
  storage_10.state_mgr = sm_obj
  env.state_mgr = {
    get_state = function() return sm_state end,
    set_state = function(_, s, _, _, target, extra)
      sm_state = s
      sm_history[#sm_history + 1] = s
      local next_body = CROUCH_SET[s] and 3 or 4
      if next_body ~= target_body then
        target_body = next_body
        body_history[#body_history + 1] = target_body
      end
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

  local function count_body_flips()
    local flips = 0
    for i = 2, #body_history do
      if body_history[i] ~= body_history[i - 1] then
        flips = flips + 1
      end
    end
    return flips
  end

  return {
    env = env,
    ev = ev,
    act = act,
    st = storage_10,
    shooter = shooter,
    enemy = enemy,
    set_ally = set_ally,
    step_time = function(dt) now = now + dt end,
    set_wpn_state = function(s) wpn_state = s end,
    get_sm_state = function() return sm_state end,
    get_body = function() return target_body end,
    sm_history = sm_history,
    count_body_flips = count_body_flips,
  }
end

-- 1. Suppressing behind tree trunk/foliage (see_enemy = false, lpos = aim):
--    Before fix: rx_ff switched to standing "threat" -> dropped rx_dont_shoot after 35ms -> gw_squad_combat re-entered "hide_fire" -> 35ms crouch/stand ping-pong.
--    After fix: zero crouch/stand flips, zero 35ms or 500ms planner ping-pong, clean release when ally clears.
case("1_suppress_unseen_at_tree_no_35ms_pingpong_and_crouch_preserved", function()
  local h = build_rx_ff_harness({
    see_enemy = false,
    initial_body = 3,
    initial_sm_state = "hide_fire",
    look_pos = make_vec(0, 1.2, 20),
    fire_target_id = 900,
    wpn_state = 12,
    strafe_vid = nil,
  })
  -- Ally stacked at tree trunk 0.55m ahead-side: inside rx_ff (<0.75m), outside safe_lane if needed.
  h.set_ally(0.35, 0, 0.40)

  local evals = {}
  local verso_running = false
  local active_runs, cur_run = {}, 0
  for tick = 1, 60 do -- 60 * 35ms = 2100ms
    local blocked = h.ev:evaluate()
    evals[tick] = blocked
    if blocked then
      if not verso_running then
        verso_running = true
        h.act:initialize()
        cur_run = 0
      end
      cur_run = cur_run + 1
      h.act:execute()
    else
      if verso_running then
        active_runs[#active_runs + 1] = cur_run
        verso_running = false
        h.act:finalize()
      end
      -- Simulate gw_squad_combat resuming crouched suppressive fire
      h.set_wpn_state(12)
      h.env.state_mgr.set_state(h.shooter, "hide_fire", nil, nil,
        { look_position = make_vec(0, 1.2, 20) }, { fast_set = true, gw_fire_target_id = 900 })
    end
    h.step_time(35)
  end

  if verso_running and cur_run > 0 then
    active_runs[#active_runs + 1] = cur_run
  end
  assert(evals[1] == true, "initial tick must block friendly fire")
  assert(#active_runs >= 1, "expected at least one hold window")
  for i, len in ipairs(active_runs) do
    assert(len >= 14, string.format("hold window #%d dropped early after %d ticks (%dms) — 35ms ping-pong!", i, len, len * 35))
  end
  assert(h.count_body_flips() == 0, "crouched tree fighter must NOT oscillate crouch<->standing (got " .. h.count_body_flips() .. " flips)")
  assert(h.get_sm_state() == "hide_na" or h.get_sm_state() == "hide_fire",
    "crouched state must stay hide_na/hide_fire, got " .. tostring(h.get_sm_state()))
  assert(h.get_body() == 3, "target_body_state must remain move.crouch")

  -- Negative control: once ally steps clear of fire lane after hold expires, rx_ff releases cleanly
  h.set_ally(5.0, 0, 0.40)
  h.step_time(600)
  assert(h.ev:evaluate() == false, "once ally clears lane after hold expires, rx_ff must release")
  if verso_running then h.act:finalize() end
  assert(h.st.rx_dont_shoot == false, "rx_dont_shoot flag must clear on release")
end)

-- 2. Visible enemy with cramped tree vertices (try_go_aside_object == nil -> st.vertex_id == nil):
--    Ally at along=3.5m, perp=0.78m sits in the burst_r (0.82m) vs gw_r (0.7375m) cone gap!
--    Before fix: ceasing fire shrank ws 12->1 -> gw_r dropped ally out of cone -> 35ms oscillation!
--    After fix: hold_active holds for 500ms even with vertex_id == nil and action_verso keeps hide_na.
case("2_visible_enemy_nil_strafe_and_cone_band_no_35ms_pingpong", function()
  local h = build_rx_ff_harness({
    see_enemy = true,
    initial_body = 3,
    initial_sm_state = "hide_fire",
    look_obj = 900,
    fire_target_id = 900,
    wpn_state = 12,
    strafe_vid = nil,
  })
  -- At along=3.5m: gw_r = 0.65 + 3.5*0.025 = 0.7375m; burst_r = 0.75 + 3.5*0.02 = 0.82m.
  -- At perp=0.78m: burst_r triggers rx_ff while gw_r (after cease_weapon_fire) would NOT!
  h.set_ally(0.78, 0, 3.5)

  assert(h.ev:evaluate() == true, "burst_r cone must block ally at perp=0.78m, along=3.5m")
  h.act:initialize()
  h.act:execute()
  assert(h.get_sm_state() == "hide_na", "crouched fighter must enter hide_na, got " .. tostring(h.get_sm_state()))

  for _ = 1, 10 do -- 10 * 40ms = 400ms (inside 500ms hold)
    h.step_time(40)
    assert(h.ev:evaluate() == true, "500ms hold must persist even when st.vertex_id is nil and ws==1")
    h.act:execute()
  end
  h.act:finalize()
  assert(h.count_body_flips() == 0, "must have zero crouch/stand flips during 500ms hold")

  -- Also check when moving strafe vertex IS found: must use crouch sneak_run, not standing raid
  local h_move = build_rx_ff_harness({
    see_enemy = true,
    initial_body = 3,
    initial_sm_state = "hide_fire",
    look_obj = 900,
    fire_target_id = 900,
    wpn_state = 12,
    strafe_vid = 250,
  })
  h_move.set_ally(0.2, 0, 1.5)
  assert(h_move.ev:evaluate() == true)
  h_move.act:initialize()
  h_move.act:execute()
  assert(h_move.get_sm_state() == "sneak_run", "moving action_verso from crouch must use sneak_run, got " .. tostring(h_move.get_sm_state()))
  h_move.act:finalize()
  assert(h_move.count_body_flips() == 0, "moving strafe from crouch must not stand up")
end)

-- 3. Negative control: standing fighter in gw_squad_combat keeps threat/raid
case("3_standing_fighter_keeps_threat_and_raid", function()
  local h_stand = build_rx_ff_harness({
    see_enemy = true,
    initial_body = 4, -- move.standing
    initial_sm_state = "threat_fire",
    look_obj = 900,
    fire_target_id = 900,
    wpn_state = 12,
    strafe_vid = nil,
  })
  h_stand.set_ally(0.2, 0, 1.5)
  assert(h_stand.ev:evaluate() == true)
  h_stand.act:execute()
  assert(h_stand.get_sm_state() == "threat", "standing fighter must keep threat, got " .. tostring(h_stand.get_sm_state()))

  local h_stand_move = build_rx_ff_harness({
    see_enemy = true,
    initial_body = 4,
    initial_sm_state = "threat_fire",
    look_obj = 900,
    fire_target_id = 900,
    wpn_state = 12,
    strafe_vid = 250,
  })
  h_stand_move.set_ally(0.2, 0, 1.5)
  assert(h_stand_move.ev:evaluate() == true)
  h_stand_move.act:execute()
  assert(h_stand_move.get_sm_state() == "raid", "standing moving fighter must keep raid, got " .. tostring(h_stand_move.get_sm_state()))
end)

-- 4. Negative control: non-firing gw_squad_combat fighter (not previously held by rx_ff) is not hijacked
case("4_non_firing_gw_fighter_is_not_hijacked", function()
  local h = build_rx_ff_harness({
    see_enemy = true,
    initial_body = 3,
    initial_sm_state = "hide_na",
    wpn_state = 1,
  })
  h.set_ally(0.2, 0, 1.5)
  assert(h.ev:evaluate() == false, "fresh non-firing hide_na gw_squad_combat fighter must not be hijacked by action_verso")
end)

-- 5. xrs_kill_wounded: memory_visible_objects() must check (IsStalker(o) or IsMonster(o)) BEFORE o:alive()
case("5_xrs_kill_wounded_guards_non_living_objects_before_alive", function()
  local alive_calls_on_non_living = 0
  local non_living_obj = {
    _non_living = true,
    id = function() return 5001 end,
    alive = function()
      alive_calls_on_non_living = alive_calls_on_non_living + 1
      error("CSciptEntity : cannot access class member Alive!")
    end,
  }
  local enemy_stalker = {
    _stalker = true,
    id = function() return 5002 end,
    alive = function() return true end,
    wounded = function() return false end,
    position = function() return make_vec(0, 0, 10) end,
  }
  local wounded_target = {
    _stalker = true,
    id = function() return 5003 end,
    alive = function() return true end,
    wounded = function() return true end,
    position = function() return make_vec(0, 0, 6) end,
  }
  local wpn_kw = { _weapon = true, get_ammo_in_magazine = function() return 30 end, get_state = function() return 1 end }
  local npc = {
    id = function() return 100 end,
    alive = function() return true end,
    wounded = function() return false end,
    position = function() return make_vec(0, 0, 0) end,
    best_enemy = function() return nil end,
    active_item = function() return wpn_kw end,
    best_weapon = function() return wpn_kw end,
    relation = function(_, o) return (o:id() == 5002 or o:id() == 5003) and 2 or 0 end,
    see = function(_, o) return o:id() == 5002 or o:id() == 5003 end,
    memory_visible_objects = function()
      local items = {
        { object = function() return non_living_obj end },
        { object = function() return enemy_stalker end },
      }
      local i = 0
      return function()
        i = i + 1
        return items[i]
      end
    end,
  }
  local env = make_env({
    time_global = function() return 50000 end,
    db = { storage = { [100] = {}, [5003] = { object = wounded_target } }, actor = nil },
    xr_wounded = { is_wounded = function(o) return o and o:id() == 5003 end },
    xr_combat_ignore = { is_enemy = function() return true end },
    xr_danger = { has_danger = function() return false end },
    xr_evaluators_id = { sidor_wounded_base = 10, wounded_exist = 11, state_mgr = 20 },
    xr_actions_id = { stohe_meet_base = 30, state_mgr = 40, alife = 50 },
    utils = {
      load_var = function(_, k)
        if k == "wounded_victim" then return 5003 end
        return nil
      end,
      save_var = function() end,
    },
    get_object_story_id = function() return nil end,
    character_community = function() return "stalker" end,
    state_mgr = { combat_action_ids = {} },
    RegisterScriptCallback = function() end,
  })
  load_in_env("gamedata/scripts/xrs_kill_wounded.script", env)
  env.on_game_start()

  local kw_st = {}
  local eva = env.eva_kill_wounded("eva_kw", kw_st)
  eva.object, eva.st = npc, kw_st
  local ok, res = pcall(function() return eva:evaluate() end)
  assert(ok, "eva_kill_wounded must not error on non-living visible objects: " .. tostring(res))
  assert(alive_calls_on_non_living == 0, "o:alive() must never be called on non-stalker/non-monster entities")
  assert(res == false, "standing visible enemy stalker must abort kill_wounded safely")
end)

print(string.format("ALL TREE POSTURE STABILITY TESTS PASSED (%d cases)", passed))

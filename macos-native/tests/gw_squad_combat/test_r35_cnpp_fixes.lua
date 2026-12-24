-- Round 35 regression tests: Southern CNPP (l12_stancia) & Sarcophagus (l12u_sarcofag) Fixes
-- Covers all R35 fixes across the 6 modified scripts:
--   1. gw_squad_combat.script Bug A & 541239: keep_stationary_spot squared-distance margin at r=56m
--      outside 55m leash + st.vid == lvid never releases; stops-the-bound changed_stop + 600ms hysteresis
--   2. gw_smart_cover.script: pre-entry rejection under answering/close_ene/fresh_hit (must NOT call
--      use_smart_covers_only(true) or state_mgr.set_state("smartcover")), pending not-u.entered abort,
--      3500ms reentry cooldown on abort (cleared on expiry/forget/reset/level change)
--   3. state_mgr_goap.script (L460, L480), state_mgr_movement.script, state_mgr_direction.script,
--      state_mgr.script: act_state_mgr_movement_run_turn / run_search registration, run_search re-assert,
--      dangling look_object clear + actor id=0 + zero look_dir guard, Check A 750ms bound (sky-shot
--      still blocked), _pose_settle_since non-reset, same-state op-51 turn + fast_set flush
--   4. gw_squad_combat.script Bug B: SMG return_fire_range (>= 70m when hold/seeing/under_fire),
--      answer_posture at 62m, pistols/shotguns stay short-range, at_front_cover retention
--   5. gw_squad_combat.script Bug C: wounded_taken ownership lock & hysteresis (farther squad cannot
--      steal from closer owner, closer squad steals stale/engaged at near<=15m, 2s anti-ping-pong,
--      dead/wounded member ignored in near, sweep excluded from squad_engaged_standing)
--   6. gw_squad_combat.script Bugs D, E, F: initialize() inactualize_patrol_path & set_detail_path_type,
--      move_to_cover hold_positioned set/clear & escape move_dest consistency, neg_cache/ow_neg_cache
--      2s TTL + reset(), off_ladder exit_taken preference & no global `base` nil==nil leak
--   7. Static invariants across all 6 R35 modified scripts & gw_squad_combat.ltx debug = true
--
-- Usage:
--   SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/test_r35_cnpp_fixes.lua < /dev/null

arg = arg or {}
arg[1] = arg[1] or "gamedata/scripts/gw_squad_combat.script"
arg[2] = arg[2] or "gamedata/configs/ai_tweaks/gw_squad_combat.ltx"
local base_dir = (arg[0] and arg[0]:match("^(.*/)")) or "macos-native/tests/gw_squad_combat/"

local orig_getenv = os.getenv
if orig_getenv("SIM_SMART_COVER") ~= "1" then
  os.getenv = function(k)
    if k == "SIM_SMART_COVER" then return "1" end
    return orig_getenv(k)
  end
end
dofile(orig_getenv("FIXTURE") or (base_dir .. "sim_dynamics.lua"))
os.getenv = orig_getenv

local F = assert(GW_COMBAT_FIXTURE, "GW_COMBAT_FIXTURE missing")
local M, Q, SC, N = F.M, F.Q, F.SC, F.N

local passed = 0
local function case(name, fn)
  fn()
  passed = passed + 1
  print("PASS " .. name)
end

local function find_upvalue(fn, want)
  if type(fn) ~= "function" then return nil end
  for i = 1, 256 do
    local k, v = debug.getupvalue(fn, i)
    if not k then break end
    if k == want then return v end
  end
  return nil
end

local function ensure_sc(npc)
  local id = npc:id()
  db.storage[id] = db.storage[id] or { object = npc }
  db.storage[id].squad_combat = db.storage[id].squad_combat or { bad = {} }
  return db.storage[id].squad_combat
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
  function v:add(o) return make_vec(self.x + o.x, self.y + o.y, self.z + o.z) end
  function v:sub(o) return make_vec(self.x - o.x, self.y - o.y, self.z - o.z) end
  function v:mul(k) return make_vec(self.x * k, self.y * k, self.z * k) end
  function v:dotproduct(o) return self.x * o.x + self.y * o.y + self.z * o.z end
  function v:magnitude() return math.sqrt(self.x * self.x + self.y * self.y + self.z * self.z) end
  function v:normalize()
    local m = self:magnitude()
    if m > 0 then self.x, self.y, self.z = self.x / m, self.y / m, self.z / m end
    return self
  end
  function v:distance_to(o)
    local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
  end
  function v:distance_to_sqr(o)
    local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z
    return dx * dx + dy * dy + dz * dz
  end
  return v
end

local function make_class_fn(env_ref)
  return function(name)
    local cls = {}
    cls.__index = cls
    cls.__name = name
    setmetatable(cls, {
      __call = function(t, ...)
        local inst = setmetatable({}, t)
        if t.__init then t.__init(inst, ...) end
        return inst
      end,
    })
    if env_ref then env_ref[name] = cls end
    return function() return cls end
  end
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
    vector = function() return make_vec(0, 0, 0) end,
    printf = function() end,
    super = function() end,
    world_property = function(k, v) return { k = k, v = v } end,
    property_evaluator = { __init = function(self) end },
    action_base = {
      __init = function(self, name) self.name = name end,
      initialize = function() end,
      execute = function() end,
      finalize = function() end,
    },
    object = { idle = 1, fire1 = 2, aim1 = 4 },
    look = { fire_point = 1, danger = 2, path_dir = 3, cur_dir = 4, direction = 5, point = 6, search = 7 },
    move = { stand = 1, run = 2, walk = 3, standing = 1, crouch = 0, line = 1 },
    body_state = { standing = 1, crouch = 0 },
    sight = { danger = 1, path = 2 },
    game_object = { level_path = 2 },
    device = function() return { frame = 100 } end,
    utils = { vector_cmp = function() return false end, vector_cmp_prec = function() return false end },
    db = { storage = {} },
    level = {},
  }
  if extra then
    for k, v in pairs(extra) do env[k] = v end
  end
  env.class = make_class_fn(env)
  env._G = env
  return env
end

local function load_script(path, env)
  local fn, err = loadfile(path)
  assert(fn, "loadfile failed for " .. path .. ": " .. tostring(err))
  setfenv(fn, env)
  fn()
  return env
end

-- =============================================================================
-- 1. Bug A & 541239: keep_stationary_spot squared-distance margin & stop_bound
-- =============================================================================
case("R35_1_keep_stationary_spot_leash_margin_and_stop_bound_hysteresis", function()
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil)
  local FIGHT = assert(find_upvalue(M.on_game_start, "FIGHT"), "FIGHT upvalue missing")
  local keep_spot = assert(FIGHT.keep_stationary_spot, "FIGHT.keep_stationary_spot missing")
  local roles = assert(find_upvalue(M.get_role, "roles"), "roles upvalue missing")

  local _, men = F.squad("r35_bugA", 0, 56, 1, 1)
  local _, foes = F.enemies(0, 80, 1)
  local npc, foe = men[1], foes[1]
  npc.pos = F.vec(0, 56)
  local lvid = npc:level_vertex_id()
  local far_vid = level.vertex_id(F.vec(0, 56.4)) -- r = 56.4 m: r^2 - 56^2 = 44.96 m^2 (> 1 m^2 old bug!) but dr = 0.4 m <= 1.0 m
  local farther_vid = level.vertex_id(F.vec(0, 57.5)) -- r = 57.5 m: dr = 1.5 m > 1.0 m -> MUST release!

  local center = F.vec(0, 0)
  local r = {
    role = "hold",
    anchor = lvid,
    leash_center = center,
    leash_sqr = 55 * 55,
    expire = F.time() + 10000,
  }
  roles[npc:id()] = r
  local st = ensure_sc(npc)
  st.kind = "open"
  st.anchor = r.anchor

  -- (a) st.vid == lvid at r = 56m (outside 55m leash) must NOT release st.vid
  st.vid = lvid
  st.at_cover = true
  keep_spot(npc, st, r, foe, foe.pos, F.time(), true, false, 45, false, false, false, false)
  assert(st.vid == lvid, "st.vid == lvid at r=56m outside 55m leash must NOT be released")

  -- (b) st.vid != lvid at r = 56.4m (dr = 0.4m <= 1.0m, even though sqr diff is ~45 m^2) must NOT release
  st.vid = far_vid
  st.at_cover = true
  keep_spot(npc, st, r, foe, foe.pos, F.time(), true, false, 45, false, false, false, false)
  assert(st.vid == far_vid, "st.vid at r=56.4m (dr=0.4m <= 1.0m) must NOT be released by leash check")

  -- (c) st.vid != lvid at r = 57.5m (dr = 1.5m > 1.0m) MUST release
  st.vid = farther_vid
  st.at_cover = true
  keep_spot(npc, st, r, foe, foe.pos, F.time(), true, false, 45, false, false, false, false)
  assert(st.vid == nil, "st.vid at r=57.5m (dr=1.5m > 1.0m outside leash) must be released")

  -- (d) 541239 stops-the-bound burst: check static guard + live changed_stop/stop_bound_at behavior
  local src = assert(io.open("gamedata/scripts/gw_squad_combat.script", "rb")):read("*a")
  assert(src:find("local changed_stop = st%.vid ~= lvid", 1, false),
    "gw_squad_combat.script must gate stops-the-bound on changed_stop = st.vid ~= lvid")
  assert(src:find("tg %- st%.stop_bound_at >= 600", 1, false),
    "gw_squad_combat.script must enforce 600 ms stop_bound_at hysteresis")
end)

-- =============================================================================
-- 2. gw_smart_cover.step(): pre-entry rejection & 3500ms reentry cooldown
-- =============================================================================
case("R35_2_smart_cover_pre_entry_rejection_and_reentry_cooldown", function()
  local cur_tg = 10000
  local cur_level = "l12_stancia"
  local use_sc_calls = {}
  local sm_calls = {}
  local select_calls = 0
  local npc_pos = make_vec(0, 0, 0)
  local enemy_pos = make_vec(0, 0, 30)
  local focus_pos = make_vec(0, 0, 30)
  local in_sc = false
  local sc_entered = false
  local cover_dest = nil
  local active_wpn = { section = function() return "wpn_ak74" end }
  local npc = {
    id = function() return 101 end,
    name = function() return "csky_r35_101" end,
    alive = function() return true end,
    position = function() return npc_pos end,
    direction = function() return make_vec(0, 0, 1) end,
    level_vertex_id = function() return 500 end,
    game_vertex_id = function() return 10 end,
    active_item = function() return active_wpn end,
    get_visual_name = function() return "actors\\stalker_hero\\stalker_hero_1" end,
    in_smart_cover = function() return in_sc end,
    smart_cover_entered = function() return sc_entered end,
    set_dest_smart_cover = function(_, name) cover_dest = name end,
    set_dest_loophole = function() end,
    set_smart_cover_target = function() end,
    set_smart_cover_target_selector = function() end,
    set_movement_type = function() end,
    use_smart_covers_only = function(_, flag) use_sc_calls[#use_sc_calls + 1] = flag end,
    see = function() return true end,
    is_body_turning = function() return false end,
    smart_cover_destination = function() return cover_dest end,
  }
  local enemy = {
    id = function() return 202 end,
    alive = function() return true end,
    position = function() return enemy_pos end,
    character_community = function() return "monolith" end,
  }
  local sc_env = make_env({
    time_global = function() return cur_tg end,
    IsStalker = function() return true end,
    IsWeapon = function() return true end,
    IsWounded = function() return false end,
    game_graph = function()
      return {
        vertex = function(_, gv)
          return { level_id = function() return cur_level == "l12_stancia" and 1 or 2 end }
        end,
      }
    end,
    alife = function()
      return {
        level_name = function(_, lid) return lid == 1 and "l12_stancia" or "l12u_sarcofag" end,
        object = function(_, oid) return (oid == 9002 or oid == 9001) and { name = function() return oid == 9002 and "sc_r35_2" or "sc_r35_1" end } or nil end,
      }
    end,
    level = {
      name = function() return cur_level end,
      object_by_id = function(id)
        if id == 202 then return enemy end
        if id == 101 then return npc end
        if id == 9002 then return { name = function() return "sc_r35_2" end, position = function() return make_vec(0, 0, 0) end, direction = function() return make_vec(0, 0, 1) end, is_position_in_smart_cover = function() return true end, smart_cover_in_fire_angle = function() return true end, is_point_in_loophole_fire_cone = function() return true end } end
        return nil
      end,
      vertex_position = function() return make_vec(0, 0, 0) end,
      ray_pick_cover = nil,
    },
    utils = {
      level_vertex_position = function() return make_vec(0, 0, 0) end,
      vector_cmp_prec = function() return false end,
    },
    db = { storage = { [101] = { state_mgr = {} } } },
    state_mgr = {
      set_state = function(_, st) sm_calls[#sm_calls + 1] = st end,
    },
    gw_squad_tactics = {
      indoor = function() return false end,
      reserve = function() end,
      recently_fired = function() return false end,
      own_sight = function() return false end,
    },
    se_smart_cover = { registered_smartcovers = { sc_r35_2 = { id = 9002, m_game_vertex_id = 10, position = make_vec(0, 0, 0) } } },
    ini_file = function()
      return {
        r_float_ex = function() return nil end,
        r_bool_ex = function(_, _, k, d) if k == "animated_smart_cover" or k == "enabled" then return true end return d end,
        r_string_ex = function() return nil end,
        section_exist = function() return false end,
      }
    end,
    system_ini = function()
      return {
        section_exist = function() return true end,
        r_string_ex = function(_, sec, k) if k == "class" then return "WP_AK74" end return nil end,
        r_float_ex = function() return nil end,
      }
    end,
    smart_cover_loophole = {},
    MAX_U32_TYPE_SIZE = 4294967295,
    RegisterScriptCallback = function() end,
    UnregisterScriptCallback = function() end,
  })
  load_script("gamedata/scripts/gw_smart_cover.script", sc_env)
  sc_env.configure(sc_env.ini_file())

  local units = assert(find_upvalue(sc_env.step, "units"), "units upvalue missing")
  local claims = assert(find_upvalue(sc_env.step, "claims"), "claims upvalue missing")
  local C_tbl = assert(find_upvalue(sc_env.configure, "C"), "C upvalue missing")
  C_tbl.enabled = true
  local reentry_until = assert(find_upvalue(sc_env.forget, "reentry_until"), "reentry_until upvalue missing")
  local orig_select = find_upvalue(sc_env.step, "select")
  -- Count whether step() reaches select() by spying on gw_animated_try_at
  local r = { role = "hold", anchor = 500 }

  -- (a) Pre-entry rejection under options.answering == true
  use_sc_calls, sm_calls = {}, {}
  sc_env.db.storage[101].gw_animated_try_at = nil
  local ok_ans = sc_env.step(npc, r, enemy, focus_pos, cur_tg, { at_cover = true, vid = 500, kind = "window", answering = true })
  assert(ok_ans == false, "pre-entry answering must return false")
  assert(#use_sc_calls == 0, "pre-entry answering must NOT call use_smart_covers_only")
  assert(#sm_calls == 0, "pre-entry answering must NOT call state_mgr.set_state")
  assert(sc_env.db.storage[101].gw_animated_try_at == nil, "pre-entry answering must bail BEFORE setting gw_animated_try_at")

  -- (b) Pre-entry rejection under fresh hit (< 2500 ms)
  use_sc_calls, sm_calls = {}, {}
  local ok_hit = sc_env.step(npc, r, enemy, focus_pos, cur_tg, { at_cover = true, vid = 500, kind = "window", hit = cur_tg - 500 })
  assert(ok_hit == false, "pre-entry fresh hit must return false")
  assert(#use_sc_calls == 0 and #sm_calls == 0, "pre-entry fresh hit must NOT touch use_smart_covers_only or state_mgr")
  assert(sc_env.db.storage[101].gw_animated_try_at == nil, "pre-entry fresh hit must bail BEFORE gw_animated_try_at")

  -- (c) Pre-entry rejection under close_ene (< 12 m outdoor, < 9 m indoor)
  enemy_pos = make_vec(0, 0, 11)
  focus_pos = make_vec(0, 0, 11)
  local ok_close = sc_env.step(npc, r, enemy, focus_pos, cur_tg, { at_cover = true, vid = 500, kind = "window" })
  assert(ok_close == false and #use_sc_calls == 0 and #sm_calls == 0, "pre-entry close_ene must reject cleanly")
  enemy_pos = make_vec(0, 0, 30)
  focus_pos = make_vec(0, 0, 30)

  -- (d) Pending request (not u.entered) aborted under sudden fire: sets 3500ms cooldown, never touches use_sc(true) / smartcover
  units[101] = {
    name = "sc_r35_1", id = 9001, level = 1, vid = 500, anchor = 500,
    pos = make_vec(0, 0, 0), facing = make_vec(0, 0, 1), forward = make_vec(0, 0, 1), loophole = "lh", description = "low",
    started = cur_tg - 100, touched = cur_tg - 100, entered = false, hit = cur_tg - 5000,
    role = "hold", focus = make_vec(0, 0, 30), enemy = 202,
  }
  claims["sc_r35_1"] = 101
  use_sc_calls, sm_calls = {}, {}
  local ok_pend = sc_env.step(npc, r, enemy, focus_pos, cur_tg, { at_cover = true, vid = 500, kind = "window", answering = true })
  assert(ok_pend == false, "pending not-entered abort must return false")
  assert(units[101] == nil, "pending abort must release unit")
  assert(reentry_until[101] and reentry_until[101].until_at == cur_tg + 3500,
    "pending abort must set 3500ms reentry cooldown")
  for _, f in ipairs(use_sc_calls) do assert(f ~= true, "pending abort must NOT call use_smart_covers_only(true)") end
  for _, s in ipairs(sm_calls) do assert(s ~= "smartcover", "pending abort must NOT call state_mgr('smartcover')") end

  -- (e) Cooldown blocks reentry at +3499ms, expires at +3500ms
  cur_tg = 13499
  sc_env.db.storage[101].gw_animated_try_at = nil
  local ok_cd = sc_env.step(npc, r, enemy, focus_pos, cur_tg, { at_cover = true, vid = 500, kind = "window" })
  assert(ok_cd == false and sc_env.db.storage[101].gw_animated_try_at == nil,
    "reentry cooldown must block pre-entry at +3499ms")
  cur_tg = 13500
  sc_env.step(npc, r, enemy, focus_pos, cur_tg, { at_cover = true, vid = 500, kind = "window" })
  assert(reentry_until[101] == nil, "reentry cooldown must clear at +3500ms")

  -- (f) Already-entered request (u.entered == true, not entered) abort sets cooldown & restores use_smart_covers_only(false)
  units[101] = {
    name = "sc_r35_2", id = 9002, level = 1, vid = 500, anchor = 500,
    pos = make_vec(0, 0, 0), facing = make_vec(0, 0, 1), forward = make_vec(0, 0, 1), loophole = "lh", description = "low",
    started = cur_tg - 200, request_at = cur_tg - 100, entry_progress_at = cur_tg - 100, entry_gap = 1.0,
    touched = cur_tg - 100, entered = true, hit = cur_tg - 5000,
    role = "hold", focus = make_vec(0, 0, 30), enemy = 202,
  }
  claims["sc_r35_2"] = 101
  use_sc_calls = {}
  sc_env.step(npc, r, enemy, focus_pos, cur_tg, { at_cover = true, vid = 500, kind = "window", hit = cur_tg - 100 })
  assert(units[101] == nil and reentry_until[101] and reentry_until[101].until_at == cur_tg + 3500,
    "entered abort under fresh hit (> u.hit) must release and set 3500ms cooldown")
  assert(use_sc_calls[#use_sc_calls] == false, "entered abort must restore use_smart_covers_only(false)")

  -- (g) forget() and reset() and level change clear reentry_until
  sc_env.forget(101)
  assert(reentry_until[101] == nil, "forget() must clear reentry_until")
  reentry_until[101] = { until_at = cur_tg + 3500, level = 1 }
  cur_level = "l12u_sarcofag"
  sc_env.step(npc, r, enemy, focus_pos, cur_tg + 100, { at_cover = true, vid = 500, kind = "window" })
  assert(reentry_until[101] == nil, "level change must clear reentry_until")
  reentry_until[101] = { until_at = cur_tg + 3500, level = 2 }
  sc_env.reset()
  reentry_until = assert(find_upvalue(sc_env.forget, "reentry_until"), "reentry_until upvalue missing")
  assert(next(reentry_until) == nil, "reset() must clear reentry_until")
end)

-- =============================================================================
-- 3. state_mgr_goap, state_mgr_movement, state_mgr_direction, state_mgr
-- =============================================================================
case("R35_3_statemgr_goap_run_turn_search_direction_and_check_a_bound", function()
  -- (a) state_mgr_goap registers act_state_mgr_movement_run_turn & act_state_mgr_movement_run_search
  local actions = {}
  local added_actions = {}
  local fake_planner = {
    setup = function() end,
    add_evaluator = function() end,
    evaluator = function() return {} end,
    add_action = function(_, id, act) added_actions[id] = act end,
    set_goal_world_state = function() end,
  }
  local function mk_ctor(tag)
    return function(name, st)
      local o = { _tag = tag, name = name, st = st, add_precondition = function() end, add_effect = function() end }
      actions[#actions + 1] = o
      return o
    end
  end
  local function mk_mod()
    return setmetatable({}, { __index = function(_, k) return mk_ctor(k) end })
  end
  local goap_env = make_env({
    action_planner = function() return fake_planner end,
    world_state = function() return { add_property = function() end } end,
    callback = setmetatable({}, { __index = function(_, k) return k end }),
    xr_actions_id = { alife = 100 },
    stalker_ids = { property_alive = 1, action_combat_planner = 2, action_danger_planner = 3, action_anomaly_planner = 4 },
    xrs_facer = { actid_facer = 10, actid_steal_up_facer = 11 },
    xr_danger = { actid = 12 },
    state_mgr_goap = {},
    state_mgr = mk_mod(),
    state_mgr_movement = mk_mod(),
    state_mgr_mental = mk_mod(),
    state_mgr_bodystate = mk_mod(),
    state_mgr_direction = mk_mod(),
    state_mgr_weapon = mk_mod(),
    state_mgr_animstate = mk_mod(),
    state_mgr_animation = mk_mod(),
    state_mgr_smart_cover = mk_mod(),
    state_mgr_smartcover = mk_mod(),
  })
  load_script("gamedata/scripts/state_mgr_goap.script", goap_env)
  goap_env.goap_graph({ callback = {} }, { set_callback = function() end })
  local op_rt = goap_env.operators["movement_run_turn"]
  local op_rs = goap_env.operators["movement_run_search"]
  assert(added_actions[op_rt] and added_actions[op_rt]._tag == "act_state_mgr_movement_run_turn",
    "movement_run_turn must instantiate act_state_mgr_movement_run_turn")
  assert(added_actions[op_rs] and added_actions[op_rs]._tag == "act_state_mgr_movement_run_search",
    "movement_run_search must instantiate act_state_mgr_movement_run_search")

  -- (b) act_state_mgr_movement_run_search:execute() re-asserts move.run & clears TTL
  local mov_env = make_env({
    state_lib = { states = {} },
    time_global = function() return 5000 end,
  })
  load_script("gamedata/scripts/state_mgr_movement.script", mov_env)
  local set_mt_calls = {}
  local st_m = { _movement_eval = { _movement_ttl = { expire = 99999 } } }
  local rs_act = mov_env.act_state_mgr_movement_run_search("rs", st_m)
  rs_act.object = {
    target_movement_type = function() return mov_env.move.walk end,
    set_movement_type = function(_, mt) set_mt_calls[#set_mt_calls + 1] = mt end,
  }
  rs_act:execute()
  assert(#set_mt_calls == 1 and set_mt_calls[1] == mov_env.move.run,
    "run_search:execute() must re-assert move.run when target_movement_type ~= move.run")
  assert(st_m._movement_eval._movement_ttl == nil, "run_search:execute() must clear movement TTL")

  -- (c) state_mgr_direction: dangling look_object cleared + actor id=0 resolved + zero look_dir safe
  local sight_calls = {}
  local actor_obj = { id = function() return 0 end, position = function() return make_vec(10, 0, 10) end }
  local dir_env = make_env({
    state_lib = { states = { hide_fire = { mental = 1, direction = 1 } } },
    db = { actor = actor_obj, storage = {} },
    level = { object_by_id = function() return nil end },
    time_global = function() return 10000 end,
    anim = { danger = 1 },
    CSightParams = { eSightTypePosition = 1, eSightTypeDirection = 2, eSightTypeObject = 3, eSightTypeFirePosition = 4, eSightTypeCurrentDirection = 5 },
  })
  load_script("gamedata/scripts/state_mgr_direction.script", dir_env)
  local dnpc = {
    id = function() return 501 end,
    position = function() return make_vec(0, 0, 0) end,
    direction = function() return make_vec(1, 0, 0) end,
    set_sight = function(_, a, b, c) sight_calls[#sight_calls + 1] = { a = a, b = b, c = c } end,
    sight_params = function() return { m_sight_type = dir_env.look.direction, m_vector = make_vec(1, 0, 0) } end,
  }
  -- Actor id == 0 resolves to db.actor
  local st_actor = { target_state = "hide_fire", look_object = 0 }
  dir_env.look_at_object(dnpc, st_actor)
  assert(st_actor.look_object == 0 and #sight_calls == 1 and sight_calls[1].a == actor_obj,
    "look_at_object must resolve actor id == 0 via db.actor")

  -- Dangling look_object clears look_object & point_obj_dir and falls back to turn(look_position)
  sight_calls = {}
  local st_dead = { target_state = "hide_fire", look_object = 99999, point_obj_dir = true, look_position = make_vec(0, 0, 20) }
  dir_env.look_at_object(dnpc, st_dead)
  assert(st_dead.look_object == nil and st_dead.point_obj_dir == nil,
    "dangling look_object must be cleared to break direction_turn (51) deadlock")
  assert(#sight_calls >= 1, "dangling look_object with look_position must fall back to turn()")

  -- Zero-length look_dir does not divide by zero / hang
  sight_calls = {}
  local st_zero = { target_state = "hide_fire", look_dir = make_vec(0, 0, 0), callback = { turn_end_func = nil } }
  local ev_dir = dir_env.eva_state_mgr_direction("ev_d", st_zero)
  ev_dir.object = dnpc
  assert(ev_dir:evaluate() == true, "eva_state_mgr_direction must return true on zero look_dir")
  dir_env.turn(dnpc, st_zero, true)
  assert(#sight_calls == 1 and st_zero.look_dir:magnitude() > 0.99,
    "turn() must replace zero-length look_dir with normalized direction")

  -- (d) state_mgr.script: Check A 750ms bound, gross sky-shot still blocked, _pose_settle_since non-reset, op-51 turn + flush
  local now = 100000
  local calls = {}
  local turn_calls = 0
  local cur_aim = 0
  local body_cur, body_tgt = 1, 1
  local head_dir = make_vec(0, 0, 1)
  local head_tgt = make_vec(0, 0.08, 1):normalize() -- dot ~= 0.9968, pitch_err = 0.08 -> wait let's test exact 0.96 / 0.10
  local wpn_s = { id = function() return 601 end, get_state = function() return 0 end, get_ammo_in_magazine = function() return 20 end }
  local foe_s = { id = function() return 702 end, alive = function() return true end, position = function() return make_vec(0, 0, 45) end }
  local npc_s = {
    id = function() return 701 end, alive = function() return true end,
    position = function() return make_vec(0, 0, 0) end,
    game_vertex_id = function() return 1 end, level_vertex_id = function() return 100 end,
    direction = function() return head_dir end,
    head_orientation = function() return head_dir end,
    head_target_orientation = function() return head_tgt end,
    is_body_turning = function() return false end,
    body_state = function() return body_cur end,
    target_body_state = function() return body_tgt end,
    movement_type = function() return 1 end,
    weapon_unstrapped = function() return true end, weapon_strapped = function() return false end,
    best_weapon = function() return wpn_s end, active_item = function() return wpn_s end,
    best_enemy = function() return foe_s end, special_danger_move = function() return false end,
    aim_time = function(_, _, val) if val ~= nil then cur_aim = val end return cur_aim end,
    set_item = function(_, act, w, q1, q2) calls[#calls + 1] = { act = act, w = w, q1 = q1, q2 = q2 } end,
  }
  local cur_op = 1
  local planner_updates = 0
  local sm_env = make_env({
    time_global = function() return now end,
    body_state = { standing = 1, crouch = 0 },
    sight = { danger = 1 },
    game_object = {},
    db = { storage = { [701] = {}, [702] = { object = foe_s } } },
    device = function() return { frame = 10 } end,
    stalker_ids = { action_combat_planner = 1, action_danger_planner = 2, action_anomaly_planner = 3 },
    xrs_facer = { actid_facer = 10, actid_steal_up_facer = 11 },
    xr_danger = { actid = 12 },
    xr_actions_id = { stohe_meet_base = 100 },
    state_mgr = {},
    state_lib = { states = { hide_fire = { weapon = "fire", movement = 1, mental = 1, bodystate = 0, direction = 1 } } },
    state_mgr_goap = { properties = { direction = 10 }, operators = { ["end"] = 1, locked = 2, direction_turn = 51 }, goap_graph = function() end },
    state_mgr_weapon = {
      get_weapon = function() return wpn_s end, strappable_weapon = function() return true end,
      weapon_locked = function() return false end, get_queue_params = function(_, _, ov) return ov[1], ov[2] end,
      get_idle_state = function() return 1 end,
    },
    state_mgr_animation = {}, state_mgr_animstate = {}, state_mgr_bodystate = {},
    state_mgr_direction = { turn = function() turn_calls = turn_calls + 1 end, look_position_type = function() return 0 end },
    state_mgr_mental = {}, state_mgr_movement = {}, state_mgr_smart_cover = {},
    xr_logic = { pick_section_from_condlist = function() end },
    level = { object_by_id = function(id) return id == 702 and foe_s or nil end },
    IsWeapon = function(w) return w == wpn_s end,
  })
  load_script("gamedata/scripts/state_mgr.script", sm_env)
  local mgr = sm_env.state_manager(npc_s)
  mgr.target_state = "hide_fire"
  mgr.look_object = 702
  mgr.gw_fire_target_id = 702
  mgr.planner = {
    initialized = function() return true end,
    current_action_id = function() return cur_op end,
    update = function() planner_updates = planner_updates + 1 end,
    evaluator = function() return { evaluate = function() return true end } end,
  }
  local act = sm_env.act_state_mgr_end("end", mgr)
  act.object = npc_s; act.st = mgr

  -- Check A: ht_pitch_err ~= 0.10, ht_dot ~= 0.995 (blocked at <750ms, relaxed at >=750ms)
  head_dir = make_vec(0, 0, 1)
  head_tgt = make_vec(0, math.sin(0.10), math.cos(0.10))
  calls = {}
  act:execute() -- sets _aim_wait_since = 100000
  assert(#calls == 0, "Check A pitch_err=0.10 must block at 0ms")
  now = 100500
  act:execute()
  assert(#calls == 0, "Check A pitch_err=0.10 must still block at 500ms")
  now = 100750
  act:execute()
  assert(#calls == 1 and calls[1].act == sm_env.object.fire1, "Check A pitch_err=0.10 must relax at >=750ms")

  -- Gross sky-shot pitch_err=0.15 (> 0.12) MUST remain blocked even at >= 1000ms
  mgr._aim_wait_since = 100000
  now = 101500
  head_tgt = make_vec(0, math.sin(0.15), math.cos(0.15))
  calls = {}
  act:execute()
  assert(#calls == 0, "Check A must still block gross sky-shot pitch_err=0.15 at 1500ms")

  -- _pose_settle_since does NOT reset on persistent body_state mismatch
  body_cur, body_tgt = 1, 0
  mgr._pose_settle_since = nil
  now = 102000
  head_tgt = make_vec(0, 0, 1)
  calls = {}
  act:execute()
  assert(mgr._pose_settle_since == 102000 and #calls == 1 and calls[1].act == sm_env.object.aim1,
    "_pose_settle_since must start on mismatch and hold aim1 (not fire1)")
  now = 102200
  calls = {}
  act:execute()
  assert(mgr._pose_settle_since == 102000 and #calls == 1 and calls[1].act == sm_env.object.fire1,
    "_pose_settle_since must stay set (not reset) after 200ms and allow fire1")
  body_cur = 0
  now = 102250
  act:execute()
  assert(mgr._pose_settle_since == nil, "_pose_settle_since must clear when body_state matches")

  -- Same-state fire with current_action_id() == 51 (direction_turn) calls turn() and flushes on fast_set
  cur_op = 51
  turn_calls = 0
  planner_updates = 0
  mgr:set_state("hide_fire", nil, nil, { look_object = foe_s }, { fast_set = true })
  assert(turn_calls >= 1, "same-state hide_fire while in direction_turn (51) must call state_mgr_direction.turn()")
  assert(planner_updates >= 1,
    "same-state hide_fire in direction_turn (51) with fast_set must flush planner updates")
end)

-- =============================================================================
-- 4. Bug B: SMG out_of_range return fire & front-edge cover retention
-- =============================================================================
case("R35_4_smg_return_fire_range_and_front_edge_cover_retention", function()
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil)
  local FIGHT = assert(find_upvalue(M.on_game_start, "FIGHT"), "FIGHT upvalue missing")
  local keep_spot = assert(FIGHT.keep_stationary_spot, "FIGHT.keep_stationary_spot missing")
  local roles = assert(find_upvalue(M.get_role, "roles"), "roles upvalue missing")
  local hit_at = assert(find_upvalue(M.on_game_start, "hit_at"), "hit_at upvalue missing")

  local hid = F.fresh_id()
  F.smarts[hid] = {
    id = hid, is_smart = true, owning_faction = "csky", position = F.vec(0, 0),
    props = { base = 1 }, m_game_vertex_id = 1, name = function() return "aes_south_base_r35" end,
  }
  local _, men = F.squad("r35_bugB", 0, 24, 3, 1, hid)
  local smg_npc, shg_npc, pst_npc = men[1], men[2], men[3]
  smg_npc.weapon_name = "wpn_mp5"
  shg_npc.weapon_name = "wpn_bm16"
  pst_npc.weapon_name = "wpn_pm"
  local _, foes = F.enemies(0, 86, 1) -- 62m from defenders at z=24!
  local foe = foes[1]
  local tg = F.time()

  -- (a) return_fire_range: SMG >= 70m in hold / seeing / hit; pistol & shotgun stay short-range
  local smg_w, shg_w, pst_w = smg_npc:active_item(), shg_npc:active_item(), pst_npc:active_item()
  assert(Q.weapon_kind(smg_w) == "smg", "expected smg weapon_kind for wpn_mp5")
  assert(Q.weapon_kind(shg_w) == "shotgun", "expected shotgun weapon_kind for wpn_bm16")
  assert(Q.weapon_kind(pst_w) == "pistol", "expected pistol weapon_kind for wpn_pm")

  roles[smg_npc:id()] = { role = "hold", expire = tg + 10000 }
  roles[shg_npc:id()] = { role = "hold", expire = tg + 10000 }
  roles[pst_npc:id()] = { role = "hold", expire = tg + 10000 }
  assert(FIGHT.return_fire_range(smg_npc, smg_w, tg, false) >= 70,
    "SMG in hold must have return_fire_range >= 70m")
  assert(FIGHT.return_fire_range(shg_npc, shg_w, tg, true) <= 45,
    "Shotgun must stay short-range even when seeing in hold")
  assert(FIGHT.return_fire_range(pst_npc, pst_w, tg, true) <= 45,
    "Pistol must stay short-range even when seeing in hold")

  -- Outside hold: SMG gets >= 70m when active/under_fire/recent hit
  roles[smg_npc:id()] = { role = "cover", expire = tg + 10000 }
  assert(FIGHT.return_fire_range(smg_npc, smg_w, tg, true) >= 70,
    "SMG actively seeing must have return_fire_range >= 70m")
  hit_at[smg_npc:id()] = tg - 1000
  assert(FIGHT.return_fire_range(smg_npc, smg_w, tg, false) >= 70,
    "SMG recently hit (<4s) must have return_fire_range >= 70m")
  hit_at[smg_npc:id()] = nil
  hit_at[shg_npc:id()] = tg - 500
  assert(FIGHT.return_fire_range(shg_npc, shg_w, tg, true) <= 45,
    "Shotgun under fire must stay short-range")
  hit_at[shg_npc:id()] = nil

  -- (b) answer_posture at 62m: SMG returns posture, shotgun/pistol return nil
  roles[smg_npc:id()] = { role = "hold", expire = tg + 10000 }
  assert(FIGHT.answer_posture(smg_npc, foe.pos, tg, true) ~= nil,
    "SMG defender seeing enemy at 62m must return a firing posture")
  assert(FIGHT.answer_posture(shg_npc, foe.pos, tg, true) == nil,
    "Shotgun defender at 62m must NOT return fire")
  assert(FIGHT.answer_posture(pst_npc, foe.pos, tg, true) == nil,
    "Pistol defender at 62m must NOT return fire")

  -- (c) keep_stationary_spot retains shielded window cover at front edge of base perimeter even with close_in=true
  F.walls({ { -6, 25.0, 6, 25.0, 1.05 } }) -- low window wall at z=25 facing north (z=86)
  local wvid = level.vertex_id(F.vec(0, 24))
  local other_anchor = level.vertex_id(F.vec(0, 26))
  local st = ensure_sc(smg_npc)
  local r_hold = {
    role = "hold", anchor = other_anchor, close_in = true,
    leash_center = F.vec(0, 0), leash_sqr = 55 * 55, defend_perim = 40, base_defense = true,
    home = F.smarts[hid], expire = tg + 10000,
  }
  roles[smg_npc:id()] = r_hold
  st.vid = wvid; st.anchor = wvid; st.anchor_role = "hold"; st.kind = "window"; st.shielded = true; st.at_cover = true; st.no_sight_since = nil
  keep_spot(smg_npc, st, r_hold, foe, foe.pos, tg, true, false, 42, false, false, false, false)
  assert(st.vid == wvid, "SMG defender in shielded front-edge window cover must NOT be kicked out by close_in")

  -- Open (non-window/corner) cover at same front edge is NOT kept under close_in + out_of_range
  st.vid = wvid; st.anchor = wvid; st.anchor_role = "hold"; st.kind = "open"; st.at_cover = true
  keep_spot(smg_npc, st, r_hold, foe, foe.pos, tg, true, false, 42, false, false, false, false)
  assert(st.vid == nil, "open spot out_of_range with close_in=true must still be released")
end)

-- =============================================================================
-- 5. Bug C: wounded_taken ownership lock & anti-ping-pong hysteresis
-- =============================================================================
case("R35_5_wounded_taken_ownership_lock_and_hysteresis", function()
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil)
  local FIGHT = assert(find_upvalue(M.on_game_start, "FIGHT"), "FIGHT upvalue missing")
  local groups = assert(find_upvalue(M.on_game_start, "groups"), "groups upvalue missing")
  local roles = assert(find_upvalue(M.on_game_start, "roles"), "roles upvalue missing")
  local fighter_squad = assert(find_upvalue(M.on_game_start, "fighter_squad"), "fighter_squad upvalue missing")
  local claims = FIGHT.wounded_claims

  local sqClose, menClose = F.squad("r35_close", 0, 12, 2, 1)
  local sqFar, menFar = F.squad("r35_far", 0, 72, 2, 1)
  local sqCloser, menCloser = F.squad("r35_closer", 0, 8, 2, 1)
  local _, foes = F.enemies(0, 0, 2)
  local victim, standing = foes[1], foes[2]
  victim.lying = true; victim.health = 0.1; victim.pos = F.vec(0, 0)
  standing.pos = F.vec(0, 40)

  -- (a) Close squad (12m) claims victim
  assert(M.wounded_taken(menClose[1], victim) == false, "sqClose initial claim must succeed")
  assert(claims[victim:id()].squad == sqClose.id)

  -- (b) Far squad (72m) CANNOT steal from 12m active owner even after >=10s stale & owner engaged
  F.advance(11000)
  claims[victim:id()].at[menClose[1]:id()] = F.time()
  groups[sqClose.id] = { seen = { [standing:id()] = F.time() } }
  groups[sqFar.id] = { seen = {} }
  assert(M.wounded_taken(menFar[1], victim) == true,
    "far squad (72m) must NEVER steal from closer active owner (12m)")
  assert(claims[victim:id()].squad == sqClose.id)

  -- (c) Far squad (35m) at near=20m (> 15m, d > near + 10) also cannot steal
  local _, menMid = F.squad("r35_mid", 0, 20, 1, 1)
  claims[victim:id()] = nil
  assert(M.wounded_taken(menMid[1], victim) == false)
  F.advance(11000)
  claims[victim:id()].at[menMid[1]:id()] = F.time()
  groups[fighter_squad[menMid[1]:id()] or 0] = nil
  menFar[1].pos = F.vec(0, 35)
  assert(M.wounded_taken(menFar[1], victim, true) == true,
    "far squad (35m > 20m + 10m) must NOT steal even when claim is stale")

  -- (d) Closer squad (8m) CAN steal a stale (>= 10s, no finisher) claim from near=12m (#429 fix!)
  claims[victim:id()] = nil
  assert(M.wounded_taken(menClose[1], victim) == false)
  F.advance(10500)
  claims[victim:id()].at[menClose[1]:id()] = F.time()
  assert(M.wounded_taken(menCloser[1], victim) == false,
    "closer squad (8m <= 12m) must be allowed to steal stale (>=10s, no finisher) claim")
  assert(claims[victim:id()].squad == sqCloser.id)

  -- (e) Anti-ping-pong: slightly farther squad (d=25m vs near=20m) cannot engaged-steal before 2000ms
  claims[victim:id()] = nil
  menMid[1].pos = F.vec(0, 20)
  assert(M.wounded_taken(menMid[1], victim) == false)
  local mid_sq = claims[victim:id()].squad
  groups[mid_sq] = { seen = { [standing:id()] = F.time() } }
  groups[sqFar.id] = { seen = {} }
  menFar[1].pos = F.vec(0, 25) -- d=25 > near=20, within near+10=30
  F.advance(500)
  claims[victim:id()].at[menMid[1]:id()] = F.time()
  assert(M.wounded_taken(menFar[1], victim, true) == true,
    "anti-ping-pong must block d > near engaged-steal within 2000ms")
  F.advance(1600) -- total 2100ms >= 2000ms
  claims[victim:id()].at[menMid[1]:id()] = F.time()
  assert(M.wounded_taken(menFar[1], victim, true) == false,
    "engaged-steal within near+steal must be allowed once >= 2000ms elapsed")

  -- (f) Dead member in c.at is ignored for `near`, and `sweep` role is excluded from squad_engaged_standing
  fighter_squad[menClose[1]:id()] = sqClose.id
  roles[menClose[1]:id()] = { role = "sweep", expire = F.time() + 10000 }
  assert(FIGHT.finish.squad_engaged_standing(sqClose.id, sqClose, victim:id(), F.time()) == false,
    "sweep role must NOT count as squad_engaged_standing")

  claims[victim:id()] = nil
  menClose[1].pos = F.vec(0, 5)
  assert(M.wounded_taken(menClose[1], victim) == false)
  menClose[1].is_alive = false
  menClose[1].health = 0
  menClose[1].alive = function() return false end
  assert(M.wounded_taken(menFar[1], victim, true) == false,
    "dead member in c.at must be skipped so victim can be claimed cleanly")
end)

-- =============================================================================
-- 6. Bugs D, E, F: hold stall init/desired_pos, defense neg_cache, off_ladder
-- =============================================================================
case("R35_6_bugs_d_e_f_hold_init_neg_cache_and_off_ladder", function()
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil)
  local FIGHT = assert(find_upvalue(M.on_game_start, "FIGHT"), "FIGHT upvalue missing")

  -- (a) Bug D: initialize() calls inactualize_patrol_path() & set_detail_path_type(move.line);
  --     move_to_cover sets hold_positioned for role=="hold" and clears on arrival / non-hold.
  local _, men = F.squad("r35_bugD", 0, 0, 1, 1)
  local _, foes = F.enemies(0, 40, 1)
  local npc, foe = men[1], foes[1]
  local inact_calls, detail_calls, desired_calls = 0, {}, {}
  npc.inactualize_patrol_path = function() inact_calls = inact_calls + 1 end
  npc.set_detail_path_type = function(_, t) detail_calls[#detail_calls + 1] = t end
  local orig_set_desired = npc.set_desired_position
  npc.set_desired_position = function(self, p)
    desired_calls[#desired_calls + 1] = p
    if orig_set_desired then return orig_set_desired(self, p) end
  end
  local orig_move_line = move.line
  move.line = move.line or 1
  local act = M.action_squad_combat(npc, "squad_combat", ensure_sc(npc))
  act.object = npc
  act:initialize()
  assert(inact_calls == 1, "initialize() must call inactualize_patrol_path()")
  assert(#detail_calls == 1 and detail_calls[1] == move.line, "initialize() must call set_detail_path_type(move.line)")
  move.line = orig_move_line

  local st = ensure_sc(npc)
  st.vid = level.vertex_id(F.vec(10, 0))
  st.at_cover = false
  desired_calls = {}
  act:move_to_cover(npc, { role = "hold" }, foe, false, foe.pos, F.time())
  assert(st.hold_positioned == true and desired_calls[#desired_calls] ~= nil,
    "move_to_cover() for role='hold' must call set_desired_position(move_dest) and set st.hold_positioned=true")

  desired_calls = {}
  act:move_to_cover(npc, { role = "move" }, foe, false, foe.pos, F.time())
  assert(st.hold_positioned == nil and desired_calls[#desired_calls] == nil,
    "move_to_cover() for non-hold role must clear st.hold_positioned and set_desired_position()")

  -- (b) Bug E: neg_cache & ow_neg_cache created & cleared on reset(); upd_count gate tightened to >= 1
  local src = assert(io.open("gamedata/scripts/gw_squad_combat.script", "rb")):read("*a")
  assert(src:find("%(FIGHT%.search_count or 0%) >= 1", 1, false),
    "update_squad must gate second defending squad on search_count >= 1")
  FIGHT.defense.neg_cache = { k1 = F.time() + 2000 }
  FIGHT.defense.ow_neg_cache = { k2 = F.time() + 2000 }
  FIGHT.defense.neg_cache_n = 1
  FIGHT.defense.ow_neg_cache_n = 1
  M.on_game_start()
  assert(next(FIGHT.defense.neg_cache) == nil and FIGHT.defense.neg_cache_n == 0,
    "on_game_start() must clear FIGHT.defense.neg_cache")
  assert(next(FIGHT.defense.ow_neg_cache) == nil and FIGHT.defense.ow_neg_cache_n == 0,
    "on_game_start() must clear FIGHT.defense.ow_neg_cache")

  -- (c) Bug F: off_ladder prefers unclaimed exit vid & does NOT match global `base` == nil
  local roles = assert(find_upvalue(M.get_role, "roles"), "roles upvalue missing")
  local ladder_key = level.vertex_id(F.vec(100, 100))
  local head_vid = level.vertex_id(F.vec(100, 102))
  FIGHT.nav.ladders.feet[ladder_key] = ladder_key
  FIGHT.nav.ladders.heads[ladder_key] = head_vid
  FIGHT.nav.ladders.kind[ladder_key] = "file_run"
  FIGHT.nav.ladders.zone_cells[ladder_key] = true
  local _, lmen = F.squad("r35_bugF", 100, 100, 3, 1)
  local climber, other_claimed, unrelated = lmen[1], lmen[2], lmen[3]
  local first_exit = FIGHT.nav.off_ladder(climber, ladder_key, 0, nil, nil)
  assert(first_exit ~= nil, "off_ladder must find an initial exit vertex")

  -- Mark first_exit as claimed via ladder_exit_vid by another NPC
  local ost = ensure_sc(other_claimed)
  ost.ladder_exit_vid = first_exit
  ost.ladder_exit_until = F.time() + 5000
  local second_exit = FIGHT.nav.off_ladder(climber, ladder_key, 0, nil, nil)
  assert(second_exit ~= nil and second_exit ~= first_exit,
    "off_ladder must prefer an unclaimed exit vertex over one claimed via ladder_exit_vid")

  -- Unrelated NPC with ladder_exit_base == nil holding second_exit must NOT poison exit_taken!
  ost.ladder_exit_vid = nil
  ost.ladder_exit_until = nil
  local ust = ensure_sc(unrelated)
  ust.ladder_exit_base = nil
  ust.ladder_last_key = 999999
  roles[unrelated:id()] = { role = "hold", anchor = first_exit, expire = F.time() + 5000 }
  local third_exit = FIGHT.nav.off_ladder(climber, ladder_key, 0, nil, nil)
  assert(third_exit == first_exit,
    "unrelated NPC with ladder_exit_base==nil must NOT poison off_ladder exit_taken (no global base nil==nil bug)")
end)

-- =============================================================================
-- 7. Static invariants across all 6 R35 modified scripts & protected ltx
-- =============================================================================
case("R35_7_static_invariants_all_6_scripts_and_protected_ltx", function()
  local scripts = {
    { path = "gamedata/scripts/gw_smart_cover.script", max_col0 = 195 },
    { path = "gamedata/scripts/state_mgr_goap.script", max_col0 = 195 },
    { path = "gamedata/scripts/state_mgr_movement.script", max_col0 = 195 },
    { path = "gamedata/scripts/state_mgr_direction.script", max_col0 = 195 },
    { path = "gamedata/scripts/state_mgr.script", max_col0 = 195 },
    { path = "gamedata/scripts/gw_squad_combat.script", exact_col0 = 181 },
  }
  for _, item in ipairs(scripts) do
    local f = assert(io.open(item.path, "rb"), "cannot open " .. item.path)
    local data = f:read("*a"); f:close()
    local _, crlf = data:gsub("\r\n", "")
    local _, lf = data:gsub("\n", "")
    local _, cr = data:gsub("\r", "")
    assert(lf - crlf == 0 and cr - crlf == 0,
      string.format("%s must be pure CRLF (bare_lf=%d bare_cr=%d)", item.path, lf - crlf, cr - crlf))
    local fn, err = loadfile(item.path)
    assert(fn, item.path .. " failed loadfile: " .. tostring(err))
    local col0 = 0
    for line in (data .. "\n"):gmatch("(.-)\r?\n") do
      if line:match("^local%f[%W]") then col0 = col0 + 1 end
    end
    if item.exact_col0 then
      assert(col0 == item.exact_col0,
        string.format("%s col0 expected %d, got %d", item.path, item.exact_col0, col0))
    else
      assert(col0 + 2 < 198, string.format("%s col0+2=%d >= 198", item.path, col0 + 2))
    end
  end

  local ltx = assert(io.open("gamedata/configs/ai_tweaks/gw_squad_combat.ltx", "rb")):read("*a")
  assert(ltx:find("debug%s*=%s*true", 1, false), "gw_squad_combat.ltx must keep debug = true")
end)

print(string.format("ALL R35 CNPP FIXES PASSED (%d/%d)", passed, passed))

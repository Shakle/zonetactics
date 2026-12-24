-- Regression tests for Round 20:
--   1. state_mgr_direction.script: zero horizontal overlap (ppos == npos) never produces NaN and aligns cleanly
--   2. xr_help_wounded.script:
--      - armed helper with weapon_unstrapped()==false picks help_victim_2 (not slow help_victim_1)
--      - safe look_dir (or nil on <0.2m overlap) and clears stale non-help animations
--      - kneeling helper hitting timeout while near_heal & safe completes heal via help_wounded(npc)
--      - marching helper ignores unrelated stranger at 20m, heals stranger at 8m, heals own squadmate at 25m
--   3. gw_squad_combat.script + distraction schemes:
--      - transit_march_active true for AI reinforcement 100m away, false <=30m or current_action==1
--      - axr_npc_vs_box, xr_corpse_detection, xr_gather_items, axr_turn_on_campfire, xr_meet return false during transit_march_active
--   4. xr_reach_task.script:
--      - pripyat and l11_pripyat use level_path within 220m (350m if |dy|>=3.5m), 2s path_failed fallback to game_path; l10_radar stays game_path-first
--      - gs.until_t refreshes on vertical stair descent (|dy| drops >= 2.0m) even when 2D d2 stays flat
--      - march_lag skips slowdown inside is_confined stairwell when not fighting_lag, bypasses slowdown when target_allies_fighting and tail <35m,
--        and caps non-fighting progress-extended slowdown at 25s (keeping 75s cap for fighting_lag)
--
-- Usage:
--   SIM_SMART_COVER=1 /opt/homebrew/bin/luajit macos-native/tests/gw_squad_combat/test_r20_heal_and_march.lua

local scripts = "gamedata/scripts"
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
function V:set(a, b, c)
  if type(a) == "table" then self.x, self.y, self.z = a.x or 0, a.y or 0, a.z or 0
  else self.x, self.y, self.z = a or 0, b or 0, c or 0 end
  return self
end
function V:sub(a, b)
  if b then
    self.x, self.y, self.z = (a.x or 0) - (b.x or 0), (a.y or 0) - (b.y or 0), (a.z or 0) - (b.z or 0)
  else
    self.x, self.y, self.z = self.x - (a.x or 0), self.y - (a.y or 0), self.z - (a.z or 0)
  end
  return self
end
function V:normalize()
  local m = math.sqrt(self.x * self.x + self.y * self.y + self.z * self.z)
  if m == 0 then
    self.x, self.y, self.z = 0 / 0, 0 / 0, 0 / 0
  else
    self.x, self.y, self.z = self.x / m, self.y / m, self.z / m
  end
  return self
end
function V:distance_to_sqr(o)
  local dx, dy, dz = self.x - (o.x or 0), self.y - (o.y or 0), self.z - (o.z or 0)
  return dx * dx + dy * dy + dz * dz
end
function V:distance_to(o) return math.sqrt(self:distance_to_sqr(o)) end
local function is_nan(x) return x ~= x end

local function make_class_fn(env)
  return function(name)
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
      if parent then mt.__index = parent end
      return cls
    end
  end
end

local function load_into(path, env)
  local fh = assert(io.open(path, "rb"))
  local src = fh:read("*all")
  fh:close()
  local fn = assert(loadstring(src, "@" .. path))
  setfenv(fn, env)
  fn()
  return env
end

local function find_upvalue(fn, target_name)
  for i = 1, 80 do
    local n, v = debug.getupvalue(fn, i)
    if not n then return nil end
    if n == target_name then return v end
  end
end

-- ============================================================================
-- 1. state_mgr_direction: zero horizontal overlap never produces NaN
-- ============================================================================
case("R20_1_state_mgr_direction_zero_overlap_no_nan", function()
  local last_sight_dir = nil
  local cb_called = 0
  local env
  env = {
    math = math, type = type, tostring = tostring, pairs = pairs, ipairs = ipairs,
    setmetatable = setmetatable,
    super = function() end,
    property_evaluator = {},
    action_base = {},
    CSightParams = { eSightTypeAnimationDirection = 1, eSightTypePosition = 2 },
    look = { path_dir = 0, direction = 3 },
    vector = function() return make_vec(0, 0, 0) end,
    utils = {
      vector_cmp = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end,
      vector_cmp_prec = function(a, b, p)
        return math.abs(a.x - b.x) <= p and math.abs(a.y - b.y) <= p and math.abs(a.z - b.z) <= p
      end,
    },
    state_lib = { states = { help_victim_2 = { weapon = "unstrapped", animation = "cr_medical_2" } } },
    db = { storage = {} },
    level = {},
  }
  env.class = make_class_fn(env)
  load_into(scripts .. "/state_mgr_direction.script", env)

  local npc = {
    position = function() return make_vec(10, 5, 20) end,
    direction = function() return make_vec(0, 0, 1) end,
    sight_params = function() return { m_sight_type = 3, m_vector = make_vec(1, 0, 0) } end,
    set_sight = function(_, _, dir) last_sight_dir = dir end,
  }
  local st = {
    target_state = "help_victim_2",
    look_position = make_vec(10, 5, 20), -- exact horizontal overlap
    callback = { turn_end_func = function() cb_called = cb_called + 1 end },
  }
  local ev = setmetatable({ object = npc, st = st }, { __index = env.eva_state_mgr_direction })
  assert(ev:evaluate() == true, "zero overlap must evaluate aligned instead of NaN deadlock")
  assert(cb_called == 1, "callback must fire when overlap is treated as aligned")

  st.look_position = make_vec(10, 5, 20)
  env.turn(npc, st, false)
  assert(last_sight_dir and not is_nan(last_sight_dir.x) and not is_nan(last_sight_dir.z),
    "turn() on zero overlap must emit finite direction vector")
  assert(math.abs(last_sight_dir.z - 1) < 1e-4, "fallback direction must follow npc:direction()")
end)

-- ============================================================================
-- 2. xr_help_wounded: fast help_victim_2, safe look_dir, stale anim clear,
--    timeout completion, and march stranger detour cap
-- ============================================================================
case("R20_2_xr_help_wounded_look_anim_timeout_and_march_cap", function()
  local now = 10000
  local state = "run"
  local last_extra, last_look
  local cleared_anim, cleared_animstate = 0, 0
  local ate = 0
  local transit = false
  local created = 0
  local db_tbl = { actor = {}, storage = {}, OnlineStalkers = {} }

  local env
  env = {
    math = math, string = string, table = table, pairs = pairs, ipairs = ipairs,
    type = type, tostring = tostring, tonumber = tonumber, setmetatable = setmetatable,
    super = function() end,
    property_evaluator = {},
    action_base = { initialize = function() end, execute = function() end, finalize = function() end },
    vector = function() return make_vec(0, 0, 0) end,
    vector_rotate_y = function(v) return make_vec(v.x, v.y, v.z) end,
    time_global = function() return now end,
    printf = function() end,
    ini_file = function()
      return {
        r_bool_ex = function(_, _, k) return k == "help_in_combat" or k == "use_new_anim" end,
        r_float_ex = function(_, _, k) if k == "always_help_distance" then return 900 end; return 2 end,
      }
    end,
    alun_utils = { collect_sections = function() return {} end },
    xr_danger = { has_danger = function() return false end },
    xr_sound = { set_sound_play = function() end },
    xr_wounded = {
      unlock_medkit = function() end,
      eat_medkit = function(o) ate = ate + 1; o.wounded = false end,
    },
    gw_squad_combat = {
      fighting_now = function() return false end,
      squad_fighting = function() return false end,
      transit_march_active = function() return transit end,
    },
    game_object = { enemy = 2, level_path = 1 },
    MAX_COUNT_ID_SIZE = 65535,
    MAX_U32_TYPE_SIZE = 4294967295,
    db = db_tbl,
    alife = function() return { create = function() created = created + 1; return { id = 999 } end } end,
    alife_object = function(id) return { id = id } end,
    alife_release = function() end,
    level = { vertex_id = function() return 10 end, object_by_id = function() return nil end },
    IsStalker = function() return true end,
    IsWounded = function(o) return o.wounded == true end,
    state_mgr = {
      get_state = function() return state end,
      set_state = function(_, s, _, _, look, extra) state = s; last_look = look; last_extra = extra end,
    },
    utils = {
      send_to_nearest_accessible_vertex = function(_, v) return v end,
      vector_copy_by_val = function(v) return make_vec(v.x, v.y, v.z) end,
      level_vertex_position = function() return make_vec(0, 0, 0) end,
    },
    get_object_squad = function(who) return who._sq end,
  }
  env.class = make_class_fn(env)
  load_into(scripts .. "/xr_help_wounded.script", env)

  local helper = {
    _pos = make_vec(0, 0, 0),
    _sq = { id = 1, squad_members = function() return function() return nil end end },
    id = function() return 1 end,
    alive = function() return true end,
    get_visual_name = function() return "guard" end,
    best_enemy = function() return nil end,
    relation = function() return 0 end,
    position = function(self) return self._pos end,
    level_vertex_id = function() return 1 end,
    path_type = function() return 1 end,
    set_dest_level_vertex_id = function() end,
    best_weapon = function() return { id = 50 } end,
    active_item = function() return nil end,
    weapon_unstrapped = function() return false end,
    character_rank = function() return 100 end,
    set_character_rank = function() end,
    accessible = function() return true end,
    animation_count = function() return 0 end,
  }
  local patient = {
    _pos = make_vec(1.5, 0, 0),
    _sq = { id = 2 },
    wounded = true,
    id = function() return 2 end,
    alive = function() return true end,
    position = function(self) return self._pos end,
    level_vertex_id = function() return 2 end,
    game_vertex_id = function() return 1 end,
  }
  db_tbl.storage[1] = {
    object = helper,
    help_wounded = { help_wounded_enabled = true, selected_id = 2, vertex_id = 2, vertex_position = make_vec(1.5, 0, 0) },
    state_mgr = {
      animstate = { states = { current_state = "sit", target_state = nil }, set_state = function() cleared_animstate = cleared_animstate + 1 end },
      animation = { states = { current_state = "search_corpse", target_state = nil, anim_marker = nil }, set_state = function() cleared_anim = cleared_anim + 1 end },
    },
  }
  db_tbl.storage[2] = { object = patient, wounded = { not_for_help = false }, wounded_already_selected = 1 }

  local st = db_tbl.storage[1].help_wounded
  local act = setmetatable({ object = helper, a = st }, { __index = env.action_help_wounded })
  act:execute()
  assert(state == "help_victim_2", "armed helper with weapon_unstrapped()==false must pick fast help_victim_2, got " .. tostring(state))
  assert(cleared_animstate == 1 and cleared_anim == 1, "must clear stale animstate and non-help animation before healing")
  assert(last_look and last_look.look_dir and math.abs(last_look.look_dir.x - 1) < 1e-4, "must pass normalized look_dir")

  -- Timeout completion when kneeling safely at near_heal
  now = now + 6600
  act:execute()
  assert(ate == 1 and created == 1 and patient.wounded == false and st.selected_id == nil,
    "safe near_heal timeout must complete heal via help_wounded(npc) instead of abandoning patient")

  -- Overlapping patient (<0.2m) passes nil look
  patient.wounded = true
  patient._pos = make_vec(0.05, 0, 0)
  st.selected_id = 2; st.healing_id = nil; st.heal_started_at = nil; state = "run"; last_look = "sentinel"
  db_tbl.storage[2].wounded_already_selected = 1
  act:execute()
  assert(state == "help_victim_2" and last_look == nil, "overlapping patient (<0.2m) must pass nil look")

  -- Marching stranger detour cap: 20m stranger ignored, 8m stranger allowed, 25m squadmate allowed
  transit = true
  db_tbl.OnlineStalkers = { 2 }
  local function can_claim_at(x, same_sq)
    patient._pos = make_vec(x, 0, 0)
    patient._sq = { id = same_sq and 1 or 2 }
    patient.wounded = true
    env.utils.level_vertex_position = function() return make_vec(x, 0, 0) end
    local s = { help_wounded_enabled = true, index = 1 }
    db_tbl.storage[1].help_wounded = s
    db_tbl.storage[2].wounded_already_selected = nil
    local ev = setmetatable({ object = helper, a = s }, { __index = env.evaluator_wounded_exist })
    return ev:evaluate() == true and s.selected_id == 2
  end
  assert(can_claim_at(20, false) == false, "marching helper must ignore unrelated wounded stranger at 20m")
  assert(can_claim_at(8, false) == true, "marching helper may help wounded stranger right along path at 8m")
  assert(can_claim_at(25, true) == true, "marching helper still helps own wounded squadmate at 25m")
end)

-- ============================================================================
-- 3. transit_march_active + distraction scheme gating
-- ============================================================================
case("R20_3_transit_march_and_distraction_gates", function()
  local gw_src = assert(io.open(scripts .. "/gw_squad_combat.script", "rb")):read("*all")
  local s0 = assert(gw_src:find("function transit_march_active%(npc%)"))
  local s1 = assert(gw_src:find("\r?\nend\r?\n\r?\n%-%- Отряд идёт к цели", s0))
  local slice = gw_src:sub(s0, s1 + 4)

  local smart_tgt = {
    id = 50, is_smart = true, owning_faction = "csky", arrive_dist = 26,
    position = make_vec(100, 0, 0),
  }
  local sq = {
    id = 10, player_id = "csky", current_action = 0, assigned_target_id = 50,
    position = make_vec(0, 0, 0),
  }
  local npc = {
    _pos = make_vec(0, 0, 0),
    position = function(self) return self._pos end,
    alive = function() return true end,
    id = function() return 101 end,
    best_enemy = function() return nil end,
    active_item = function() return { id = 1 } end,
    is_talking = function() return false end,
  }
  local gw_env = {
    ENABLED = true,
    BATTLE_TTL = 10000,
    FIGHT = {
      hot_ms = 8000,
      point_fire = {},
      ops = { same_level = function() return true end },
      mutual_friends = function(a, b) return a == b end,
    },
    battle_squads = {},
    is_squad_monster = {},
    is_service_squad = function() return false end,
    friendly = function(a, b) return a == b end,
    get_object_squad = function() return sq end,
    IsSquad = function(o) return o == sq end,
    IsSmart = function(o) return o == smart_tgt end,
    alife_object = function(id) return id == 50 and smart_tgt or nil end,
    time_global = function() return 10000 end,
    type = type, math = math, pairs = pairs, tonumber = tonumber,
  }
  local fn = assert(loadstring(slice, "@gw_transit_slice"))
  setfenv(fn, gw_env)
  fn()

  assert(gw_env.transit_march_active(npc) == true, "friendly reinforcement 100m away must be transit marching")
  npc._pos = make_vec(70, 0, 0) -- 30m <= 35m arrive buffer
  assert(gw_env.transit_march_active(npc) == false, "within 35m of target smart must stop transit march flag")
  npc._pos = make_vec(0, 0, 0)
  sq.current_action = 1
  assert(gw_env.transit_march_active(npc) == false, "stationed squad (current_action==1) is not transit marching")
  sq.current_action = 0
  assert(gw_env.transit_march_active(npc) == true)

  -- target_allies_fighting
  assert(gw_env.target_allies_fighting(sq, smart_tgt) == false)
  gw_env.FIGHT.point_fire[50] = { at = 9000 }
  assert(gw_env.target_allies_fighting(sq, smart_tgt) == true, "recent point_fire on friendly target marks allies fighting")
  gw_env.FIGHT.point_fire[50] = nil
  gw_env.battle_squads[99] = { updated = 9500, faction = "csky", center = make_vec(120, 0, 0) }
  assert(gw_env.target_allies_fighting(sq, smart_tgt) == true, "allied battle_squads within 90m marks allies fighting")

  -- Verify all 5 distraction schemes return false when transit_march_active == true
  local gw_mock = {
    combat_active = function() return false end,
    player_order_active = function() return false end,
    assault_march_active = function() return false end,
    transit_march_active = function() return true end,
  }
  local function mk_distract_env(extra)
    local e = {
      math = math, string = string, table = table, pairs = pairs, ipairs = ipairs,
      type = type, tostring = tostring, tonumber = tonumber, setmetatable = setmetatable,
      super = function() end,
      property_evaluator = {},
      action_base = {},
      time_global = function() return 10000 end,
      printf = function() end,
      IsStalker = function() return true end,
      IsWounded = function() return false end,
      character_community = function() return "csky" end,
      get_object_story_id = function() return nil end,
      get_object_squad = function() return sq end,
      gw_squad_combat = gw_mock,
      xr_wounded = { is_wounded = function() return false end },
      xr_danger = { has_danger = function() return false end },
      xr_conditions = { surge_started = function() return false end },
      xr_logic = { is_active = function() return true end },
      db = { storage = { [101] = { object = npc } }, actor = { id = function() return 0 end, position = function() return make_vec(5, 0, 0) end } },
      level = {},
      alife = function() return {} end,
      alife_object = function() return nil end,
      ini_file = function() return { r_bool_ex = function(_, _, _, d) return d end, r_float_ex = function() return nil end, r_string_ex = function() return nil end } end,
      alun_utils = { collect_sections = function() return {} end },
      empty_table = function(t) for k in pairs(t) do t[k] = nil end end,
    }
    e.class = make_class_fn(e)
    if extra then for k, v in pairs(extra) do e[k] = v end end
    return e
  end

  local box_env = load_into(scripts .. "/axr_npc_vs_box.script", mk_distract_env({
    find_box_target = function() error("must not scan boxes during transit march") end,
  }))
  npc.iterate_feel_touch = function() error("must not scan boxes during transit march") end
  local box_ev = setmetatable({ object = npc, st = {} }, { __index = box_env.evaluator_npc_vs_box })
  assert(box_ev:evaluate() == false, "axr_npc_vs_box must return false during transit_march_active")

  local camp_env = load_into(scripts .. "/axr_turn_on_campfire.script", mk_distract_env())
  local camp_ev = setmetatable({ object = npc, st = {} }, { __index = camp_env.eva_turn_on_campfire })
  assert(camp_ev:evaluate() == false, "axr_turn_on_campfire must return false during transit_march_active")

  local meet_env = load_into(scripts .. "/xr_meet.script", mk_distract_env({
    xr_actions_id = { animpoint_action = 50, stohe_meet_base = 100, corpse_exist = 200, wounded_exist = 300, state_mgr = 400, alife = 500 },
    xr_evaluators_id = { stohe_meet_base = 100, sidor_wounded_base = 200, wounded_exist = 300 },
    stalker_ids = { action_combat_planner = 1, action_danger_planner = 2, action_gather_items = 3, property_alive = 4 },
    game_object = { enemy = 2 },
    db = {
      storage = { [101] = { object = npc } },
      actor = { id = function() return 0 end, alive = function() return true end, position = function() return make_vec(5, 0, 0) end },
    },
  }))
  local meet_a = { meet_set = true, gtfo = true, dtimer = 12345, meet_manager = { update = function() end } }
  local meet_ev = setmetatable({ object = npc, a = meet_a }, { __index = meet_env.evaluator_contact })
  assert(meet_ev:evaluate() == false and meet_a.gtfo == nil and meet_a.dtimer == nil,
    "xr_meet must return false and clear gtfo/dtimer during transit_march_active")

  local corpse_env = load_into(scripts .. "/xr_corpse_detection.script", mk_distract_env({
    xr_corpse_detection = {},
  }))
  local corpse_cbl = assert(find_upvalue(corpse_env.get_all_from_corpse, "combat_blocks_loot"))
  assert(corpse_cbl(npc) == true, "xr_corpse_detection combat_blocks_loot must return true during transit_march_active")

  local gather_env = load_into(scripts .. "/xr_gather_items.script", mk_distract_env({
    xr_gather_items = {},
  }))
  local gather_cbl = assert(find_upvalue(gather_env.gather_item, "combat_blocks_loot"))
  assert(gather_cbl(npc) == true, "xr_gather_items combat_blocks_loot must return true during transit_march_active")
end)

-- ============================================================================
-- 4. xr_reach_task: Pripyat level_path-first, vertical descent refresh, march_lag
-- ============================================================================
case("R20_4_xr_reach_task_pripyat_and_march_lag", function()
  local T = 100000
  local lvl_name = "pripyat"
  local path_failed = false
  local npc_pos = make_vec(0, 15, 0)
  local tgt_pos = make_vec(260, 0, 0) -- 260m XZ, |dy|=15m >= 3.5m -> within 350m!
  local calls = { pt = {}, gv = {}, lv = {} }
  local confined = false
  local allies_fighting = false
  local db_tbl = { storage = {} }
  local tgt_smart = {
    is_smart = true, id = 11, owning_faction = "csky",
    position = make_vec(0, 0, 1000),
    get_location = function() return tgt_pos, 3885, 20 end,
  }
  local env
  env = {
    math = math, string = string, table = table, pairs = pairs, ipairs = ipairs,
    type = type, tostring = tostring, tonumber = tonumber, setmetatable = setmetatable,
    super = function() end,
    property_evaluator = {},
    action_base = { initialize = function() end, execute = function() end, finalize = function() end },
    vector = function() return make_vec(0, 0, 0) end,
    yaw_degree = function() return 0 end,
    vector_cross = function() return make_vec(0, 1, 0) end,
    vector_rotate_y = function(v) return make_vec(v.x, v.y, v.z) end,
    time_global = function() return T end,
    printf = function() end,
    MAX_COUNT_ID_SIZE = 65535,
    MAX_U32_TYPE_SIZE = 4294967295,
    move = { walk = 1, run = 2, stand = 0, standing = 3, crouch = 4, line = 1 },
    anim = { free = 1, danger = 2, panic = 3 },
    look = { path_dir = 1, direction = 2 },
    game_object = { level_path = 1, game_path = 2, alifeMovementTypeMask = 1, alifeMovementTypeRandom = 2 },
    clsid = { smart_terrain = 1, online_offline_group_s = 2 },
    game_graph = function()
      return {
        valid_vertex_id = function() return true end,
        vertex = function() return { level_id = function() return 1 end } end,
      }
    end,
    game_relations = { is_factions_friends = function(a, b) return a == b end, is_factions_enemies = function(a, b) return a ~= b end },
    level = {
      name = function() return lvl_name end,
      valid_vertex = function() return true end,
      vertex_in_direction = function(v) return v end,
    },
    utils = {
      send_to_nearest_accessible_vertex = function(_, lvid) calls.lv[#calls.lv + 1] = lvid; return lvid end,
      level_vertex_position = function(v) return make_vec(0, 0, v - 100000) end,
      vector_cmp = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end,
    },
    db = db_tbl,
    IsWounded = function() return false end,
    IsSmart = function(o) return o and o.is_smart == true end,
    character_community = function() return "csky" end,
    simulation_objects = { get_sim_obj_registry = function() return { objects = { [11] = tgt_smart } } end },
    alife_object = function(id) return id == 11 and tgt_smart or nil end,
    gw_squad_combat = {
      combat_active = function() return false end,
      recent_contact = function() return false end,
      approach_commander = function() return nil end,
      approach_slot = function() return nil end,
      fighting_now = function() return false end,
      on_ladder_now = function() return nil end,
      nav_ladder_pass = function() return nil, nil, false end,
      nav_confined = function() return confined end,
      target_allies_fighting = function() return allies_fighting end,
    },
  }
  env.class = make_class_fn(env)
  load_into(scripts .. "/xr_reach_task.script", env)

  local set_dest = assert(find_upvalue(env.action_reach_task_location.single_execute, "set_task_destination"))
  local mlag = assert(find_upvalue(env.action_reach_task_location.commander_execute, "march_lag"))

  local cur_pt = 2
  local npc = {
    id = function() return 101 end,
    alive = function() return true end,
    position = function() return npc_pos end,
    level_vertex_id = function() return 2413 end,
    game_vertex_id = function() return 10 end,
    movement_type = function() return 2 end,
    is_builded_path_failed = function() return path_failed end,
    accessible = function() return true end,
    best_enemy = function() return nil end,
    path_type = function() return cur_pt end,
    set_path_type = function(_, p) cur_pt = p; calls.pt[#calls.pt + 1] = p end,
    set_dest_game_vertex_id = function(_, g) calls.gv[#calls.gv + 1] = g end,
    set_desired_position = function() end,
  }
  local function reset_calls() calls.pt, calls.gv, calls.lv = {}, {}, {} end

  -- 4a) R36: pripyat elev_split >45m (260m) uses game_path (prevents 65k A* cliff); <=45m (40m) uses level_path
  reset_calls(); set_dest(npc, tgt_smart, "test")
  assert(calls.pt[1] == 2 and calls.gv[1] == 20, "pripyat elev_split beyond 45m (260m) must use game_path")
  tgt_pos = make_vec(40, 0, 0)
  reset_calls(); set_dest(npc, tgt_smart, "test")
  assert(calls.pt[1] == 1 and calls.lv[1] == 3885, "pripyat elev_split within 45m must use level_path")

  -- 4b) l11_pripyat at 65m flat (<=80m) uses level_path; >80m uses game_path
  lvl_name = "l11_pripyat"; npc_pos = make_vec(0, 0, 0); tgt_pos = make_vec(65, 0, 0)
  reset_calls(); set_dest(npc, tgt_smart, "test")
  assert(calls.pt[1] == 1, "l11_pripyat within 80m flat must use level_path")

  -- 4c) l10_radar fallback refreshes gs.until_t on vertical descent (|dy| drops >= 2.0m) even when 2D d2 stays flat
  lvl_name = "l10_radar"; npc_pos = make_vec(0, 12, 0); tgt_pos = make_vec(100, 0, 0)
  cur_pt = 2
  path_failed = true
  reset_calls(); set_dest(npc, tgt_smart, "test") -- starts 2s game_path debounce
  assert(calls.pt[1] == 2, "initial game_path path_failed holds game_path during 2s debounce")
  T = T + 2100
  reset_calls(); set_dest(npc, tgt_smart, "test")
  assert(calls.pt[1] == 1, "sustained >=2s path_failed on game_path triggers 20s level_path fallback on l10_radar")
  path_failed = false
  T = T + 15000
  npc_pos = make_vec(0, 9.5, 0) -- descended 2.5m vertically, 2D d2 still 100^2!
  reset_calls(); set_dest(npc, tgt_smart, "test")
  assert(calls.pt[1] == 1, "vertical descent >=2m keeps level_path fallback active")
  T = T + 10000 -- 25s since start, only 10s since vertical refresh -> still level_path!
  reset_calls(); set_dest(npc, tgt_smart, "test")
  assert(calls.pt[1] == 1, "gs.until_t must have refreshed +20s on vertical descent")

  -- 4d) march_lag skips slowdown when confined (stairwell), bypasses when allies fighting at target, caps non-fighting at 25s
  local cmd = {
    _pos = make_vec(0, 0, 500),
    id = function() return 201 end, alive = function() return true end,
    position = function(self) return self._pos end, level_vertex_id = function() return 100500 end,
  }
  local mate = {
    _pos = make_vec(0, 0, 470), -- 30m behind (< 35m tail_close)
    id = function() return 202 end, alive = function() return true end,
    position = function(self) return self._pos end, best_enemy = function() return nil end,
  }
  db_tbl.storage[201] = { object = cmd }
  db_tbl.storage[202] = { object = mate }
  local sq = {
    id = 200, player_id = "csky", assigned_target_id = 11,
    commander_id = function() return 201 end,
    squad_members = function()
      local i, ms = 0, { { id = 201 }, { id = 202 } }
      return function() i = i + 1; return ms[i] end
    end,
  }
  confined = true; allies_fighting = false
  local mode = mlag(sq, cmd, nil)
  assert(mode == false, "march_lag must NOT slow commander inside confined stairwell when not fighting")

  confined = false; allies_fighting = true; T = T + 3000
  mode = mlag(sq, cmd, nil)
  assert(mode == false, "march_lag must NOT slow reinforcing commander when allies are fighting at target and tail <35m")

  -- Non-fighting progress-extended slowdown capped at 25s
  allies_fighting = false
  local sq2 = {
    id = 205, player_id = "csky", assigned_target_id = 11,
    commander_id = function() return 201 end,
    squad_members = sq.squad_members,
  }
  mate._pos = make_vec(0, 0, 440) -- 60m behind
  T = T + 3000
  mode = mlag(sq2, cmd, nil)
  assert(mode == "walk", "initial non-fighting straggler slows commander")
  for step = 1, 10 do
    T = T + 3000
    mate._pos = make_vec(0, 0, 440 + step * 4) -- steady 4m progress every 3s, always >= 20m behind cmd (z=500)
    mode = mlag(sq2, cmd, nil)
  end
  -- Total elapsed = 30s > 25s non-fighting cap
  assert(mode == false, "non-fighting progress-extended march_lag must release after 25s cap")
end)

print("ALL " .. passed .. " R20 TESTS PASSED")

-- Regression tests for:
--   1. Guide (explorer) & service containment in gulag_general, xr_danger, xr_corpse_detection, xr_gather_items
--   2. Defender point leash in xr_danger, xr_corpse_detection, xr_gather_items (<=30m non-base / <=55m base, mock-safe)
--   3. 5-man squad straggler march/arrival cohesion in xr_reach_task + smart_terrain & OnlineStalkers optimization
--   4. Authored combat_front loopholes selecting *_attack_shoot_1 (no 0-shot *_attack_shoot_0)
--   5. CRLF (lf_only == 0) and OpenXRay +2 local limits (<= 198/200) on all 10 modified scripts
--
-- Usage: luajit macos-native/tests/gw_squad_combat/test_guide_and_march_cohesion.lua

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
  if type(a) == "table" then
    self.x, self.y, self.z = a.x or 0, a.y or 0, a.z or 0
  else
    self.x, self.y, self.z = a or 0, b or 0, c or 0
  end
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
function V:magnitude()
  return math.sqrt(self.x * self.x + self.y * self.y + self.z * self.z)
end
function V:normalize()
  local m = self:magnitude()
  if m > 0 then
    self.x, self.y, self.z = self.x / m, self.y / m, self.z / m
  end
  return self
end
function V:distance_to_sqr(o)
  return (self.x - (o.x or 0)) ^ 2 + (self.y - (o.y or 0)) ^ 2 + (self.z - (o.z or 0)) ^ 2
end
function V:distance_to(o)
  return math.sqrt(self:distance_to_sqr(o))
end

local function make_class_fn(env)
  return function(name)
    local cls = {}
    cls.__index = cls
    local mt = {
      __call = function(c, ...)
        local obj = setmetatable({}, c)
        if obj.__init then obj:__init(...) end
        return obj
      end
    }
    setmetatable(cls, mt)
    env[name] = cls
    return function(base)
      if base then mt.__index = base end
      return cls
    end
  end
end

local function load_in_env(path, overrides)
  local env = setmetatable({}, { __index = _G })
  env.class = make_class_fn(env)
  env.super = function() end
  env.property_evaluator = {}
  env.action_base = { initialize = function() end, execute = function() end, finalize = function() end }
  env.vector = function() return make_vec(0, 0, 0) end
  env.vector_rotate_y = function(v, deg)
    local rad = (deg or 0) * 0.017453292519943295
    local c, s = math.cos(rad), math.sin(rad)
    return make_vec((v.x or 0) * c - (v.z or 0) * s, v.y or 0, (v.x or 0) * s + (v.z or 0) * c)
  end
  env.empty_table = function(t)
    if not t then return {} end
    for k in pairs(t) do t[k] = nil end
    return t
  end
  env.printf = function() end
  env.MAX_COUNT_ID_SIZE = 65535
  env.MAX_U32_TYPE_SIZE = 4294967295
  for k, v in pairs(overrides or {}) do
    env[k] = v
  end
  local chunk = assert(loadfile(path))
  setfenv(chunk, env)
  chunk()
  return env
end

--==================================================================================================
-- 1. gulag_general: explorers excluded from patrol/collector/guard/sniper/camper/sentry,
--    allowed on safe animpoint/campfire jobs; regular stalkers unaffected
--==================================================================================================
case("1_gulag_general_explorer_excluded_from_outdoor_combat_jobs", function()
  local db_tbl = { storage = {} }
  local simboard = { squads = {} }
  local env = load_in_env("gamedata/scripts/gulag_general.script", {
    db = db_tbl,
    SIMBOARD = simboard,
    level = { object_by_id = function(id) return db_tbl.storage[id] and db_tbl.storage[id].object end },
    xr_conditions = {
      surge_started = function() return false end,
      is_npc_explorer = function(_, npc)
        if not npc or not npc:name() then return false end
        local comm = npc:character_community()
        return string.find(npc:name(), "sim_default_" .. comm .. "_explorer", 1, true) ~= nil
      end,
    },
    gw_squad_tactics = { shoot_range = function() return 150 end },
    IsWeapon = function(w) return w ~= nil end,
    IsPistol = function() return false end,
    IsShotgun = function() return false end,
  })

  local jobs = env.job_info_by_job_type_id
  local outdoor_ids = {
    { id = 4, name = "collector" },
    { id = 5, name = "walker" },
    { id = 6, name = "patrol" },
    { id = 9, name = "guard" },
    { id = 10, name = "follower" },
    { id = 11, name = "sniper" },
    { id = 12, name = "camper" },
    { id = 20, name = "sentry" },
  }

  -- Online explorer equipped with rifle + detector + high rank
  local exp_online_se = {
    id = 101,
    group_id = 501,
    community = function() return "csky" end,
    rank = function() return 9000 end,
    section_name = function() return "sim_default_csky_explorer" end,
    name = function() return "sim_default_csky_explorer101" end,
  }
  db_tbl.storage[101] = {
    object = {
      id = function() return 101 end,
      name = function() return "sim_default_csky_explorer101" end,
      character_community = function() return "csky" end,
      object = function(_, sec) return sec == "detector_elite" and {} or nil end,
      active_item = function() return { section = function() return "wpn_svd" end } end,
      best_weapon = function() return { section = function() return "wpn_svd" end } end,
    }
  }

  -- Offline explorer (not in db.storage)
  local exp_offline_se = {
    id = 102,
    group_id = 502,
    community = function() return "stalker" end,
    rank = function() return 9000 end,
    section_name = function() return "sim_default_stalker_explorer" end,
    name = function() return "sim_default_stalker_explorer102" end,
  }
  simboard.squads[502] = { section_name = function() return "stalker_sim_squad_explorer" end }

  -- Regular combat stalker with detector + rifle + high rank
  local reg_se = {
    id = 103,
    group_id = 503,
    community = function() return "csky" end,
    rank = function() return 9000 end,
    section_name = function() return "sim_default_csky_3" end,
    name = function() return "sim_default_csky_3103" end,
  }
  db_tbl.storage[103] = {
    object = {
      id = function() return 103 end,
      name = function() return "sim_default_csky_3103" end,
      character_community = function() return "csky" end,
      object = function(_, sec) return sec == "detector_elite" and {} or nil end,
      active_item = function() return { section = function() return "wpn_svd" end } end,
      best_weapon = function() return { section = function() return "wpn_svd" end } end,
    }
  }

  local smart = { npc_info = {} }
  for _, info in ipairs(outdoor_ids) do
    local pre = assert(jobs[info.id].precondition_function, "missing precond for " .. info.name)
    assert(pre(exp_online_se, smart, {}) == false, "online explorer must be excluded from " .. info.name)
    assert(pre(exp_offline_se, smart, {}) == false, "offline explorer must be excluded from " .. info.name)
    assert(pre(reg_se, smart, {}) == true, "regular stalker must still qualify for " .. info.name)
  end

  -- Explorers remain eligible for safe animpoint (7) and campfire/generic point (0, 1)
  local pre_anim = assert(jobs[7].precondition_function, "missing precond_animpoint")
  assert(pre_anim(exp_online_se, smart, {}) == true, "online explorer must qualify for animpoint")
  assert(pre_anim(exp_offline_se, smart, {}) == true, "offline explorer must qualify for animpoint")
  assert(jobs[0].precondition_function == nil and jobs[1].precondition_function == nil,
    "campfire/generic points remain open to explorers")
end)

--==================================================================================================
-- 2. xr_danger: explorer skips corpse chase; service & defender movement capped inside point leash
--    (mock-safe with gw_squad_combat == nil AND with optional gw_squad_combat leash helper)
--==================================================================================================
case("2_xr_danger_explorer_corpse_skip_and_defender_leash", function()
  local now = 50000
  local objects = {}
  local squads = {}
  local db_tbl = { storage = {}, used_level_vertex_ids = {} }
  local sent_lvid, last_state = nil, nil
  local vid_positions = {
    [10] = make_vec(2, 0, 0),    -- inside 15m service leash
    [12] = make_vec(8, 0, 0),    -- inside 15m service leash
    [20] = make_vec(20, 0, 0),   -- inside 30m small-point leash
    [25] = make_vec(25, 0, 0),   -- inside 30m small-point leash
    [45] = make_vec(45, 0, 0),   -- outside 30m small-point leash, inside 55m base leash
    [70] = make_vec(70, 0, 0),   -- outside 55m base leash
  }

  local danger_types = {
    grenade = 1, entity_corpse = 2, entity_attacked = 3, attacked = 4,
    bullet_ricochet = 5, enemy_sound = 6, attack_sound = 7, entity_death = 8,
    hit = 9, sound = 10, visual = 11,
  }

  local function make_env(gsc_override)
    return load_in_env("gamedata/scripts/xr_danger.script", {
      time_global = function() return now end,
      danger_object = danger_types,
      ini_file = function() return {} end,
      alun_utils = {
        collect_section = function(_, sec)
          if sec == "danger_inertion" then
            return { entity_corpse = "60000", grenade = "15000", attacked = "15000" }
          end
          return { entity_corpse = "10000", grenade = "10000", attacked = "10000" }
        end,
        try_to_strafe = function() return nil end,
        try_go_backward = function() return nil end,
        try_go_cover = function() return nil end,
        accessible = function() return true end,
      },
      xr_logic = {
        parse_condlist = function(_, _, _, src) return src end,
        pick_section_from_condlist = function(_, _, cl) return cl end,
      },
      xr_combat_ignore = {
        is_enemy = function() return true end,
        ignore_enemy_by_overrides = function() return false end,
        npc_in_safe_zone = function() return false end,
      },
      xr_corpse_detection = { is_under_corpse_detection = function() return false end },
      xr_help_wounded = { is_under_help_wounded = function() return false end },
      xr_wounded = { is_heavy_wounded_by_id = function() return false end },
      xrs_kill_wounded = { is_under_kill_wounded = function() return false end, hostage_list = {} },
      xr_conditions = {
        is_npc_explorer = function(_, n)
          return n and n:name() and n:name():find("_explorer", 1, true) ~= nil
        end,
      },
      gw_squad_combat = gsc_override,
      game_object = { enemy = 2, level_path = 1 },
      move = { line = 1 },
      game = { get_game_time = function() return { diffSec = function() return 10 end } end },
      db = db_tbl,
      SIMBOARD = { squads = squads },
      alife_object = function(id) return objects[id] end,
      alife = function() return { object = function(_, id) return objects[id] end } end,
      get_object_squad = function(n) return squads[n._sq_id] end,
      IsStalker = function(o) return o ~= nil end,
      IsMonster = function() return false end,
      IsWounded = function() return false end,
      character_community = function(o) return o._comm or "csky" end,
      get_console = function() return nil end,
      random_choice = function(a, b, c) return a or b or c end,
      state_mgr = {
        get_state = function() return "idle" end,
        set_state = function(_, s) last_state = s end,
      },
      utils = {
        vector_copy_by_val = function(v) return make_vec(v.x, v.y, v.z) end,
        level_vertex_position = function(vid) return vid_positions[vid] end,
        send_to_nearest_accessible_vertex = function(_, vid) sent_lvid = vid; return vid end,
      },
      level = {
        object_by_id = function(id) return db_tbl.storage[id] and db_tbl.storage[id].object end,
        vertex_position = function(vid) return vid_positions[vid] end,
        vertex_in_direction = function(_, dir, dist)
          -- Return inside vertex (12) when moving inward (-X), outside (70) when moving outward (+X)
          if dir and (dir.x or 0) < 0 then return 12 end
          return 70
        end,
      },
    })
  end

  local small_smart = { id = 900, position = make_vec(0, 0, 0), props = { base = 0 } }
  local base_smart = { id = 901, position = make_vec(0, 0, 0), props = { base = 1 } }
  objects[900] = small_smart
  objects[901] = base_smart

  local killer = {
    _comm = "bandit",
    id = function() return 300 end,
    alive = function() return true end,
    position = function() return make_vec(60, 0, 0) end,
  }
  db_tbl.storage[300] = { object = killer }

  local function make_corpse(cid, lvid, pos)
    local c = {
      _comm = "csky",
      id = function() return cid end,
      alive = function() return false end,
      death_time = function() return now - 1000 end,
      position = function() return pos end,
      level_vertex_id = function() return lvid end,
    }
    db_tbl.storage[cid] = {
      object = c,
      death_time = 100,
      death_by_id = 300,
      killer_last_known_position = make_vec(70, 0, 0),
    }
    return c
  end

  local corpse_near = make_corpse(301, 20, make_vec(20, 0, 0))
  local corpse_mid = make_corpse(302, 45, make_vec(45, 0, 0))
  local corpse_far = make_corpse(303, 70, make_vec(70, 0, 0))

  local function make_danger(dtype, obj, dep, pos)
    return {
      type = function() return dtype end,
      object = function() return obj end,
      dependent_object = function() return dep end,
      position = function() return pos end,
      time = function() return now - 500 end,
    }
  end

  -- 2a. Explorer with gw_squad_combat == nil skips corpse danger AND direct corpse action never chases
  local env = make_env(nil)
  squads[601] = { id = 601, current_action = 1, smart_id = 901, section_name = function() return "csky_sim_squad_explorer" end }
  local cur_danger = make_danger(danger_types.entity_corpse, corpse_near, killer, make_vec(20, 0, 0))
  local explorer = {
    _comm = "csky", _sq_id = 601,
    id = function() return 201 end,
    name = function() return "sim_default_csky_explorer201" end,
    section = function() return "sim_default_csky_explorer" end,
    character_community = function() return "csky" end,
    alive = function() return true end,
    position = function() return make_vec(2, 0, 0) end,
    direction = function() return make_vec(1, 0, 0) end,
    level_vertex_id = function() return 10 end,
    accessible = function() return true end,
    has_info = function() return false end,
    relation = function() return 2 end,
    see = function() return false end,
    best_enemy = function() return nil end,
    best_danger = function() return cur_danger end,
    best_danger_snapshot = function() return nil end,
    path_type = function() return 1 end,
    set_path_type = function() end,
    set_detail_path_type = function() end,
    set_desired_direction = function() end,
    clear_animations = function() end,
    vertex_in_direction = function(_, _, dir)
      if dir and (dir.x or 0) < 0 then return 12 end
      return 70
    end,
  }
  db_tbl.storage[201] = { object = explorer, state_mgr = {
    set_state = function(_, s) last_state = s end,
    animation = { set_state = function() end, set_control = function() end },
    animstate = { set_state = function() end, set_control = function() end },
  } }

  local est = { stage = 1 }
  local ev_exp = env.evaluator_danger("eva_d", est, explorer)
  ev_exp.object = explorer
  assert(ev_exp:evaluate() == false, "2a explorer must ignore entity_corpse danger")

  -- Even if action_danger executes directly on entity_corpse, explorer must hold at own lvid (10), not chase corpse (20)
  sent_lvid, last_state = nil, nil
  local act_exp = env.action_danger("act_d", est)
  act_exp.object = explorer
  act_exp:execute()
  assert(sent_lvid == 10 and last_state == "hide_na", "2a explorer must not chase corpse in script_action_danger_corpse")

  -- 2b. Explorer grenade flee vertex outside 15m leash is clamped inside 15m service leash
  local nade = { id = function() return 399 end, position = function() return make_vec(14, 0, 0) end }
  cur_danger = make_danger(danger_types.grenade, killer, nade, make_vec(14, 0, 0))
  est.stage = 1
  est.lvid = nil
  sent_lvid = nil
  explorer.position = function() return make_vec(12, 0, 0) end
  explorer.vertex_in_direction = function(_, _, dir)
    -- Initial away-from-grenade flee returns 70 (outside leash); inward fallback returns 12 (8m <= 15m)
    if dir and (dir.x or 0) < 0 then return 12 end
    return 70
  end
  act_exp:execute()
  assert(sent_lvid ~= 70 and (sent_lvid == 12 or sent_lvid == 10 or sent_lvid == nil),
    "2b explorer grenade flee must never leave 15m service leash (got " .. tostring(sent_lvid) .. ")")
  if sent_lvid then
    assert(vid_positions[sent_lvid]:distance_to(base_smart.position) <= 15,
      "2b explorer flee destination must be <= 15m from base home")
  end

  -- 2c. Regular defender on small point (base=0 -> 30m leash): 45m corpse rejected, 20m corpse accepted
  squads[602] = { id = 602, current_action = 1, smart_id = 900, section_name = function() return "csky_sim_squad_master" end }
  local def_small = {
    _comm = "csky", _sq_id = 602,
    id = function() return 202 end,
    name = function() return "sim_default_csky_3202" end,
    section = function() return "sim_default_csky_3" end,
    character_community = function() return "csky" end,
    alive = function() return true end,
    position = function() return make_vec(10, 0, 0) end,
    direction = function() return make_vec(1, 0, 0) end,
    level_vertex_id = function() return 10 end,
    accessible = function() return true end,
    has_info = function() return false end,
    relation = function() return 2 end,
    see = function() return false end,
    best_enemy = function() return nil end,
    best_danger = function() return cur_danger end,
    best_danger_snapshot = function() return nil end,
    path_type = function() return 1 end,
    set_path_type = function() end,
    clear_animations = function() end,
    vertex_in_direction = function() return 70 end, -- always tries to flee outside leash (70m)
  }
  db_tbl.storage[202] = { object = def_small, state_mgr = {
    set_state = function(_, s) last_state = s end,
    animation = { set_state = function() end, set_control = function() end },
    animstate = { set_state = function() end, set_control = function() end },
  } }

  cur_danger = make_danger(danger_types.entity_corpse, corpse_mid, killer, make_vec(45, 0, 0))
  local st_s = {}
  local ev_s = env.evaluator_danger("eva_s", st_s, def_small)
  ev_s.object = def_small
  assert(ev_s:evaluate() == false, "2c small-point defender must reject corpse at 45m (>30m leash)")

  now = now + 1000
  cur_danger = make_danger(danger_types.entity_corpse, corpse_near, killer, make_vec(20, 0, 0))
  assert(ev_s:evaluate() == true, "2c small-point defender allows corpse at 20m (<=30m leash)")

  -- Grenade flee on small point: rejects 70m vertex, either picks inward vertex <=30m or holds hide_na
  cur_danger = make_danger(danger_types.grenade, killer, nade, make_vec(12, 0, 0))
  st_s.stage = 1
  st_s.lvid = nil
  sent_lvid, last_state = nil, nil
  local act_s = env.action_danger("act_s", st_s)
  act_s.object = def_small
  act_s:execute()
  assert(sent_lvid ~= 70, "2c small-point defender must never flee to 70m outside 30m leash")
  if sent_lvid then
    assert(vid_positions[sent_lvid]:distance_to(small_smart.position) <= 30,
      "2c small-point defender flee vertex must stay <= 30m from small point")
  end

  -- When even level.vertex_in_direction only yields out-of-leash 70m, defender holds hide_na in place
  local orig_lvl_vid = env.level.vertex_in_direction
  env.level.vertex_in_direction = function() return 70 end
  st_s.stage = 1
  st_s.lvid = nil
  sent_lvid, last_state = nil, nil
  act_s:execute()
  env.level.vertex_in_direction = orig_lvl_vid
  assert(sent_lvid == nil and last_state == "hide_na",
    "2c when all flee vertices leave 30m leash, small-point defender must hold hide_na instead of fleeing out")

  -- 2d. Base defender (base=1 -> 55m leash): 45m corpse accepted, 70m corpse rejected
  squads[603] = { id = 603, current_action = 1, smart_id = 901, section_name = function() return "csky_sim_squad_master" end }
  local def_base = setmetatable({ _sq_id = 603, id = function() return 203 end }, { __index = def_small })
  db_tbl.storage[203] = { object = def_base }
  local st_b = {}
  local ev_b = env.evaluator_danger("eva_b", st_b, def_base)
  ev_b.object = def_base
  now = now + 1000
  cur_danger = make_danger(danger_types.entity_corpse, corpse_mid, killer, make_vec(45, 0, 0))
  assert(ev_b:evaluate() == true, "2d base defender accepts corpse at 45m (<=55m leash)")
  local st_b2 = {}
  local ev_b2 = env.evaluator_danger("eva_b2", st_b2, def_base)
  ev_b2.object = def_base
  now = now + 1000
  cur_danger = make_danger(danger_types.entity_corpse, corpse_far, killer, make_vec(70, 0, 0))
  assert(ev_b2:evaluate() == false, "2d base defender rejects corpse at 70m (>55m leash)")

  -- 2e. Optional gw_squad_combat.defense_leash_sqr helper respected when present
  local env_helper = make_env({
    defense_leash_sqr = function() return 15 * 15 end,
  })
  local st_h = {}
  local ev_h = env_helper.evaluator_danger("eva_h", st_h, def_small)
  ev_h.object = def_small
  now = now + 1000
  cur_danger = make_danger(danger_types.entity_corpse, corpse_near, killer, make_vec(20, 0, 0))
  assert(ev_h:evaluate() == false, "2e gw_squad_combat.defense_leash_sqr(15m) rejects 20m corpse")
end)

--==================================================================================================
-- 3. xr_corpse_detection & xr_gather_items: disabled for explorer/service, leashed for defenders
--==================================================================================================
case("3_corpse_detection_and_gather_items_explorer_and_defender_leash", function()
  local now = 10000
  local objects = {}
  local squads = {}
  local db_tbl = { storage = {}, actor = { id = function() return 0 end } }
  local small_smart = { id = 910, position = make_vec(0, 0, 0), props = { base = 0 } }
  local base_smart = { id = 911, position = make_vec(0, 0, 0), props = { base = 1 } }
  objects[910], objects[911] = small_smart, base_smart

  local function make_npc(id, sec, sq_id, sq_sec, smart_id, action)
    squads[sq_id] = {
      id = sq_id, current_action = action, smart_id = smart_id, assigned_target_id = smart_id,
      section_name = function() return sq_sec end,
    }
    local n = {
      _sq_id = sq_id,
      id = function() return id end,
      name = function() return sec .. tostring(id) end,
      section = function() return sec end,
      get_visual_name = function() return "v" end,
      character_community = function() return "csky" end,
      alive = function() return true end,
      position = function() return make_vec(2, 0, 0) end,
      level_vertex_id = function() return 1 end,
      best_enemy = function() return nil end,
      active_item = function() return nil end,
      see = function() return true end,
      memory_visible_objects = function() return function() return nil end end,
    }
    db_tbl.storage[id] = { object = n, active_scheme = "idle" }
    return n
  end

  local exp_npc = make_npc(401, "sim_default_csky_explorer", 701, "csky_sim_squad_explorer", 911, 1)
  local trd_npc = make_npc(402, "sim_default_csky_trader", 702, "csky_sim_squad_trader", 911, 1)
  local def_small = make_npc(403, "sim_default_csky_3", 703, "csky_sim_squad_master", 910, 1)
  local def_base = make_npc(404, "sim_default_csky_3", 704, "csky_sim_squad_master", 911, 1)
  local attacker = make_npc(405, "sim_default_csky_3", 705, "csky_sim_squad_master", 910, 0)

  -- Corpses at 22m, 38m, 45m, 60m from origin
  local corpse_pos_map = {
    [501] = make_vec(22, 0, 0),
    [502] = make_vec(38, 0, 0),
    [503] = make_vec(45, 0, 0),
    [504] = make_vec(60, 0, 0),
  }
  for cid, cpos in pairs(corpse_pos_map) do
    local cobj = {
      id = function() return cid end,
      alive = function() return false end,
      position = function() return cpos end,
      level_vertex_id = function() return cid end,
    }
    db_tbl.storage[cid] = { object = cobj }
  end

  -- Load xr_corpse_detection with gw_squad_combat == nil (mock-safe!)
  local cd_env = load_in_env("gamedata/scripts/xr_corpse_detection.script", {
    time_global = function() return now end,
    db = db_tbl,
    SIMBOARD = { squads = squads },
    alife_object = function(id) return objects[id] end,
    get_object_squad = function(n) return squads[n._sq_id] end,
    gw_squad_combat = nil,
    xr_danger = { has_danger = function() return false end },
    xr_conditions = {
      surge_started = function() return false end,
      is_npc_explorer = function(_, n) return n and n:name():find("_explorer", 1, true) ~= nil end,
    },
    xr_logic = { pick_section_from_condlist = function() return "true" end },
    IsStalker = function() return true end,
    IsMonster = function() return false end,
    IsWounded = function() return false end,
    character_community = function() return "csky" end,
    RegisterScriptCallback = function() end,
    ini_file = function()
      return {
        r_float_ex = function(_, _, k) return k == "always_detect_dist" and 4900 or nil end,
        r_string_ex = function() return "rush" end,
        r_bool_ex = function() return false end,
        line_exist = function() return false end,
      }
    end,
    system_ini = function() return { section_for_each = function() end } end,
    alun_utils = {
      collect_section = function() return {} end,
      safe_bone_pos = function(c) return c:position() end,
      valid_vertex = function() return true end,
    },
    utils = { valid_vertex = function() return true end },
    level = {
      vertex_id = function(pos)
        for cid, p in pairs(corpse_pos_map) do if p == pos then return cid end end
        return 501
      end,
      vertex_position = function(vid) return corpse_pos_map[vid] end,
      object_by_id = function(id) return db_tbl.storage[id] and db_tbl.storage[id].object end,
    },
  })
  cd_env.on_game_start()
  for cid in pairs(corpse_pos_map) do cd_env.set_valuable_loot(cid, true) end

  -- 3a. Explorer and trader never evaluate corpse detection as true and clear stale reservation
  db_tbl.storage[501].corpse_already_selected = 401
  local st_exp = { selected_corpse_id = 501, enabled = "true", analse_mode = "false" }
  local ev_cd_exp = cd_env.evaluator_corpse("cd_exp", st_exp, exp_npc)
  ev_cd_exp.object = exp_npc
  assert(ev_cd_exp:evaluate() == false and st_exp.selected_corpse_id == nil and db_tbl.storage[501].corpse_already_selected == nil,
    "3a explorer must disable corpse looting and release reservation")

  local st_trd = { selected_corpse_id = 501, enabled = "true", analse_mode = "false" }
  local ev_cd_trd = cd_env.evaluator_corpse("cd_trd", st_trd, trd_npc)
  ev_cd_trd.object = trd_npc
  assert(ev_cd_trd:evaluate() == false and st_trd.selected_corpse_id == nil,
    "3a service trader must disable corpse looting")

  -- 3b. Small-point defender (30m leash) rejects 38m corpse, accepts 22m corpse
  local function eval_corpse_target(npc, cid)
    db_tbl.storage[cid].corpse_already_selected = nil
    local st = { enabled = "true", analse_mode = "false", memory = { cid }, index = 1, __dtimer = now - 1 }
    local ev = cd_env.evaluator_corpse("cd_t", st, npc)
    ev.object = npc
    ev:evaluate() -- scan entry 1
    now = now + 300
    return ev:evaluate(), st
  end

  local ok38 = eval_corpse_target(def_small, 502)
  assert(ok38 == false, "3b small-point defender must reject corpse at 38m (>30m leash)")
  local ok22, st22 = eval_corpse_target(def_small, 501)
  assert(ok22 == true and st22.selected_corpse_id == 501, "3b small-point defender accepts corpse at 22m (<=30m leash)")
  db_tbl.storage[501].corpse_already_selected = nil

  -- 3c. Base defender (55m leash) accepts 45m corpse, rejects 60m corpse
  local ok45, st45 = eval_corpse_target(def_base, 503)
  assert(ok45 == true and st45.selected_corpse_id == 503, "3c base defender accepts corpse at 45m (<=55m leash)")
  db_tbl.storage[503].corpse_already_selected = nil
  local ok60 = eval_corpse_target(def_base, 504)
  assert(ok60 == false, "3c base defender rejects corpse at 60m (>55m leash)")

  -- 3d. Attacker (action=0) not leashed to non-friendly smart
  local ok_atk = eval_corpse_target(attacker, 502)
  assert(ok_atk == true, "3d non-defending attacker is not bound by small-point defense leash")
  db_tbl.storage[502].corpse_already_selected = nil

  -- Now test xr_gather_items with gw_squad_combat == nil (mock-safe!)
  local item_pos_map = {
    [801] = make_vec(20, 0, 0),
    [802] = make_vec(35, 0, 0),
    [803] = make_vec(45, 0, 0),
    [804] = make_vec(60, 0, 0),
  }
  local item_objs = {}
  for iid, ipos in pairs(item_pos_map) do
    objects[iid] = { id = iid, parent_id = 65535, clsid = function() return 1 end }
    item_objs[iid] = {
      id = function() return iid end,
      section = function() return "medkit" end,
      name = function() return "medkit_" .. iid end,
      get_visual_name = function() return "v" end,
      position = function() return ipos end,
      level_vertex_id = function() return iid end,
      game_vertex_id = function() return 1 end,
    }
  end

  local gi_env = load_in_env("gamedata/scripts/xr_gather_items.script", {
    time_global = function() return now end,
    db = db_tbl,
    SIMBOARD = { squads = squads },
    alife_object = function(id) return objects[id] end,
    get_object_squad = function(n) return squads[n._sq_id] end,
    get_object_story_id = function() return nil end,
    gw_squad_combat = nil,
    xr_danger = { has_danger = function() return false end },
    xr_conditions = {
      surge_started = function() return false end,
      is_npc_explorer = function(_, n) return n and n:name():find("_explorer", 1, true) ~= nil end,
    },
    xr_logic = { pick_section_from_condlist = function() return "true" end },
    IsWounded = function() return false end,
    IsWeapon = function() return false end,
    IsArtefact = function() return false end,
    get_console = function() return nil end,
    RegisterScriptCallback = function() end,
    ini_file = function()
      return {
        r_bool_ex = function(_, _, k, d)
          if k == "enable" then return true end
          if k == "use_xr_corpse_detection_loot_table" then return false end
          return d or false
        end,
        r_string_ex = function() return "rush" end,
        r_float_ex = function(_, _, k) return k == "max_detect_dist" and 4900 or 3 end,
      }
    end,
    alun_utils = {
      collect_section = function(_, sec)
        if sec == "lootable" then return { medkit = true } end
        return {}
      end,
      valid_vertex = function() return true end,
    },
    utils = { valid_vertex = function() return true end, debug = function() end },
    level = {
      object_by_id = function(id) return item_objs[id] end,
      vertex_id = function(pos)
        for iid, p in pairs(item_pos_map) do if p == pos then return iid end end
        return 801
      end,
      vertex_position = function(vid) return item_pos_map[vid] end,
    },
  })
  gi_env.on_game_start()

  -- Explorer & trader blocked before TTL cache
  local gst_exp = { selected_id = 801, stage = 1 }
  local ev_gi_exp = gi_env.eva_gather_itm("gi_exp", gst_exp, exp_npc)
  ev_gi_exp.object = exp_npc
  ev_gi_exp._gather_ttl = { result = true, expire = now + 9999 }
  assert(ev_gi_exp:evaluate() == false and gst_exp.selected_id == nil and ev_gi_exp._gather_ttl == nil,
    "3a explorer must disable gather_items and invalidate TTL cache")

  local gst_trd = { selected_id = 801, stage = 1 }
  local ev_gi_trd = gi_env.eva_gather_itm("gi_trd", gst_trd, trd_npc)
  ev_gi_trd.object = trd_npc
  assert(ev_gi_trd:evaluate() == false and gst_trd.selected_id == nil,
    "3a service trader must disable gather_items")

  local function eval_item_target(npc, iid)
    local st = { stage = 0, memory = { iid }, index = 1, __dtimer = now - 1 }
    local ev = gi_env.eva_gather_itm("gi_t", st, npc)
    ev.object = npc
    ev:evaluate() -- scan item 1 (sets nearest_id if within leash, increments index to 2)
    now = now + 300
    ev._gather_ttl = nil
    st.__dtimer = now - 1
    local res = ev:evaluate() -- commit nearest
    gi_env.cancel_for_combat(npc, st)
    return res
  end

  assert(eval_item_target(def_small, 802) == false, "3b small-point defender rejects item at 35m (>30m leash)")
  assert(eval_item_target(def_small, 801) == true, "3b small-point defender accepts item at 20m (<=30m leash)")
  assert(eval_item_target(def_base, 803) == true, "3c base defender accepts item at 45m (<=55m leash)")
  assert(eval_item_target(def_base, 804) == false, "3c base defender rejects item at 60m (>55m leash)")
end)

--==================================================================================================
-- 4. xr_reach_task: 5-man squad stragglers keep marching when commander reached smart
--    (am_i_reached == true), AND friend_close_around uses db.OnlineStalkers with fallback
--==================================================================================================
case("4_xr_reach_task_five_man_stragglers_and_online_stalkers", function()
  local objects = {}
  local fighting_map = {}
  local target_smart = {
    id = 1000,
    arrive_dist = 26,
    m_game_vertex_id = 1,
    position = make_vec(0, 0, 0),
    clsid = function() return 10 end,
    am_i_reached = function() return true end, -- commander already at 15m!
  }
  local squad = {
    id = 500,
    assigned_target_id = 1000,
    current_action = 0, -- attacking / approaching
    commander_id = function() return 501 end,
  }
  objects[1000] = target_smart
  objects[500] = squad

  local db_tbl = { storage = {}, OnlineStalkers = {} }
  local function make_member(id, x, gvid)
    objects[id] = { id = id, group_id = 500, m_game_vertex_id = gvid or 1 }
    local m = {
      _pos = make_vec(x, 0, 0),
      _gvid = gvid or 1,
      _enemy = nil,
      id = function() return id end,
      alive = function() return true end,
      position = function(s) return s._pos end,
      game_vertex_id = function(s) return s._gvid end,
      best_enemy = function(s) return s._enemy end,
      relation = function() return 0 end,
    }
    db_tbl.storage[id] = { object = m }
    return m
  end

  -- 5-man squad: commander + 2 forward at 10..15m; 2 stragglers at 70m & 75m
  local m1 = make_member(501, 10)
  local m2 = make_member(502, 14)
  local m3 = make_member(503, 15)
  local m4 = make_member(504, 70)
  local m5 = make_member(505, 75)

  local env = load_in_env("gamedata/scripts/xr_reach_task.script", {
    alife = function() return { object = function(_, id) return objects[id] end } end,
    game_graph = function()
      return {
        vertex = function(_, gv)
          return { level_id = function() return gv == 2 and 2 or 1 end }
        end
      }
    end,
    clsid = { smart_terrain = 10, online_offline_group_s = 99 },
    game_object = { enemy = 2 },
    db = db_tbl,
    IsStalker = function() return true end,
    IsWounded = function() return false end,
    gw_squad_combat = {
      fighting_now = function(n) return fighting_map[n:id()] == true end,
    },
  })

  local function eval_member(m)
    local ev = env.evaluator_reached_task_location("ev_reach", {})
    ev.object = m
    return ev:evaluate()
  end

  -- Forward 3 inside max(26, 30) = 30m -> reached (false)
  assert(eval_member(m1) == false, "4a commander at 10m has reached smart")
  assert(eval_member(m2) == false, "4a forward #2 at 14m has reached smart")
  assert(eval_member(m3) == false, "4a forward #3 at 15m has reached smart")
  -- Rear 2 stragglers at 70m/75m -> must stay true to finish marching!
  assert(eval_member(m4) == true, "4a straggler #4 at 70m must keep marching even when am_i_reached == true")
  assert(eval_member(m5) == true, "4a straggler #5 at 75m must keep marching even when am_i_reached == true")

  -- Once straggler #4 arrives within 30m -> returns false
  m4._pos = make_vec(28, 0, 0)
  assert(eval_member(m4) == false, "4a straggler #4 at 28m (<=30m) finishes reach_task")
  m4._pos = make_vec(70, 0, 0)

  -- In combat (best_enemy or fighting_now) -> returns false (yields to combat)
  m4._enemy = {}
  assert(eval_member(m4) == false, "4a straggler with best_enemy yields reach_task")
  m4._enemy = nil
  fighting_map[504] = true
  assert(eval_member(m4) == false, "4a straggler with fighting_now yields reach_task")
  fighting_map[504] = false

  -- Different level -> returns false
  m4._gvid = 2
  assert(eval_member(m4) == false, "4a cross-level straggler does not trigger same-level catch-up")
  m4._gvid = 1

  -- Garrisoned squad (current_action == 1) -> returns false
  squad.current_action = 1
  assert(eval_member(m4) == false, "4a garrisoned squad (current_action == 1) does not force straggler reach")
  squad.current_action = 0

  -- 4b. R10 simplification: friend_close_around / crowd_steer local-yield halts were removed from xr_reach_task;
  -- verify commander_execute has no removed friend_close_around upvalue and advances cleanly at run pace.
  local function find_upvalue_recursive(fn, target_name, seen)
    seen = seen or {}
    if type(fn) ~= "function" or seen[fn] then return nil end
    seen[fn] = true
    for i = 1, 60 do
      local n, v = debug.getupvalue(fn, i)
      if not n then break end
      if n == target_name then return v end
      if type(v) == "function" then
        local found = find_upvalue_recursive(v, target_name, seen)
        if found then return found end
      end
    end
    return nil
  end
  assert(find_upvalue_recursive(env.action_reach_task_location.commander_execute, "friend_close_around") == nil,
    "4b removed friend_close_around must not exist in simplified xr_reach_task")
  assert(find_upvalue_recursive(env.action_reach_task_location.commander_execute, "running_in_place") == nil,
    "4b removed running_in_place must not exist in simplified xr_reach_task")
end)

--==================================================================================================
-- 5. smart_terrain: straggler arrived_to_smart requires individual distance <= arrive_dist,
--    AND assault_blocks_jobs blocks unconditional [exclusive] camp/animpoint jobs
--==================================================================================================
case("5_smart_terrain_straggler_arrival_and_exclusive_camp_blocking", function()
  local objects = {}
  local db_tbl = { storage = {}, offline_objects = {}, spawned_vertex_by_id = {}, dynamic_ltx = {} }
  local simboard = { squads = {} }
  local switched = {}

  -- First load real gulag_general so we test real add_exclusive_job camp_work jobs too
  local gg_env = load_in_env("gamedata/scripts/gulag_general.script", {
    db = db_tbl,
    SIMBOARD = simboard,
    gw_squad_combat = { rest_prior = function() return 16 end, sentry_settings = function() return nil end },
    xr_conditions = { surge_started = function() return false end },
    xr_logic = {
      parse_condlist = function(_, _, _, s) return s end,
      pick_section_from_condlist = function(_, _, c) return c == "trader_only" and "false" or "true" end,
    },
    getFS = function() return { exist = function() return true end } end,
    utils = {
      level_patrol_path_exists = function() return false end,
      get_scheme_by_section = function(s) return s:match("^([^@]+)") end,
      warn = function() end,
      debug = function() end,
      is_day = function() return true end,
    },
    game_graph = function() return { vertex = function() return { level_id = function() return 1 end } end } end,
    alife = function() return { level_name = function() return "l07_military" end } end,
    create_ini_file = function(txt) return { text = txt } end,
    ini_file_ex = function() return { section_exist = function() return false end } end,
    ini_file = function(path)
      local data = {
        ["logic@mil_camplowland_camp_work_1"] = { active = "animpoint@mil_camplowland_camp_work_1", prior = 45 },
        ["logic@mil_camplowland_trader"] = { active = "animpoint@mil_camplowland_trader", prior = 100, suitable = "trader_only" },
      }
      return {
        r_float_ex = function(_, s, k) return data[s] and data[s][k] end,
        r_string_ex = function(_, s, k) return data[s] and data[s][k] end,
        r_bool_ex = function(_, _, _, d) return d end,
        line_exist = function(_, s, k) return data[s] ~= nil and data[s][k] ~= nil end,
        section_exist = function() return false end,
      }
    end,
  })

  local st_env = load_in_env("gamedata/scripts/smart_terrain.script", {
    clsid = { smart_terrain = 10 },
    cse_alife_smart_zone = {},
    ini_file = function() return {} end,
    db = db_tbl,
    SIMBOARD = simboard,
    gulag_general = gg_env,
    game_relations = { is_factions_enemies = function(a, b) return a ~= b and a ~= "none" and b ~= "none" end },
    xr_conditions = { surge_started = function() return false end },
    surge_manager = { job_in_surge_cover = function() return false end },
    xr_logic = {
      switch_to_section = function(o, _, sec) switched[o:id()] = sec end,
      initialize_obj = function() end,
    },
    game_graph = function() return { vertex = function() return { level_id = function() return 1 end } end } end,
    IsStalker = function(_, cls) return cls == "stalker" end,
    IsMonster = function() return false end,
    IsHelicopter = function() return false end,
    get_object_story_id = function() return nil end,
    alife_object = function(id) return objects[id] end,
    alife = function() return { has_info = function() return false end, level_id = function() return 1 end } end,
    level = { present = function() return true end },
  })

  local smart_ini = {
    section_exist = function(_, s) return s == "smart_terrain" or s == "exclusive" end,
    line_count = function() return 2 end,
    r_line = function(_, _, i)
      if i == 0 then return true, "mil_camplowland_camp_work_1", "military\\mil_camplowland_smart_logic.ltx" end
      return true, "mil_camplowland_trader", "military\\mil_camplowland_smart_logic.ltx"
    end,
    r_string_ex = function() return "military\\mil_camplowland_smart_logic.ltx" end,
    line_exist = function() return false end,
  }
  local smart = setmetatable({
    id = 1000,
    owning_faction = "stalker",
    online = true,
    is_on_actor_level = true,
    arrive_dist = 26,
    position = make_vec(0, 0, 0),
    m_game_vertex_id = 1,
    max_population = 2,
    ini = smart_ini,
    arriving_npc = {},
    npc_info = {},
    npc_by_job_section = {},
    ltx = {},
    name = function() return "mil_camplowland" end,
    clsid = function() return 10 end,
    am_i_reached = function() return true end, -- commander arrived!
    setup_logic = function() end,
  }, { __index = st_env.se_smart_terrain })
  gg_env.load_job(smart)
  objects[1000] = smart

  local sq = {
    id = 500,
    current_action = 0,
    assigned_target_id = 1000,
    current_target_id = 1000,
    smart_id = 1000,
    get_squad_community = function() return "csky" end,
  }
  simboard.squads[500] = sq

  local function make_se(id, x)
    local se = {
      id = id,
      group_id = 500,
      m_game_vertex_id = 1,
      m_smart_terrain_id = 1000,
      position = make_vec(x, 0, 0),
      section_name = function() return "sim_default_csky_3" end,
      community = function() return "csky" end,
      clsid = function() return "stalker" end,
      health = function() return 1 end,
    }
    objects[id] = se
    db_tbl.storage[id] = { object = { id = function() return id end, alive = function() return true end, position = function() return se.position end } }
    return se
  end

  local se_fwd = make_se(501, 15)
  local se_straggler = make_se(504, 70)

  -- 5a. arrived_to_smart requires individual distance <= arrive_dist when on actor level & action ~= 1
  assert(st_env.arrived_to_smart(se_fwd, smart) == true, "5a forward member at 15m has arrived")
  assert(st_env.arrived_to_smart(se_straggler, smart) == false,
    "5a straggler at 70m must NOT count as arrived_to_smart even when squad am_i_reached == true")

  se_straggler.position = make_vec(20, 0, 0)
  assert(st_env.arrived_to_smart(se_straggler, smart) == true, "5a straggler closing to 20m counts as arrived")
  se_straggler.position = make_vec(70, 0, 0)

  sq.current_action = 1
  assert(st_env.arrived_to_smart(se_straggler, smart) == true, "5a garrisoned squad (action==1) counts as arrived")
  sq.current_action = 0

  smart.is_on_actor_level = nil
  assert(st_env.arrived_to_smart(se_straggler, smart) == true, "5a off-level smart keeps squad-level arrival")
  smart.is_on_actor_level = true

  -- 5b. Unconditional [exclusive] camp/animpoint jobs (mil_camplowland_camp_work_1) blocked during assault!
  local camp_job
  for _, j in ipairs(smart.stalker_jobs) do
    if j.section == "logic@mil_camplowland_camp_work_1" then camp_job = j end
  end
  assert(camp_job and camp_job.exclusive == true and camp_job.has_suitable == false,
    "5b gulag_general must tag unconditional exclusive camp_work with has_suitable == false")

  smart.arriving_npc[501] = se_fwd
  smart:update_jobs()
  assert(smart.npc_info[501] ~= nil and smart.npc_info[501].job == nil,
    "5b hostile attacker must NOT receive unconditional [exclusive] mil_camplowland_camp_work_1 during assault")

  -- Direct mock [exclusive] camp/animpoint job without precondition_function also blocked, then released if previously held
  local mock_camp = { section = "logic@mock_camp_work_1", exclusive = true, job_type = "smartcover_job" }
  smart.stalker_jobs = { mock_camp }
  smart.npc_info[501].job = mock_camp
  smart.npc_info[501].begin_job = true
  smart.npc_by_job_section[mock_camp.section] = 501
  smart:update_jobs()
  assert(smart.npc_info[501].job == nil and switched[501] == "nil",
    "5b existing unconditional [exclusive] camp/animpoint job must be released when assault_blocks_jobs is true")

  -- After smart flips to csky, attacker CAN take the camp job
  smart.stalker_jobs = { camp_job }
  smart.owning_faction = "csky"
  smart:update_jobs()
  assert(smart.npc_info[501].job == camp_job,
    "5b once captured by csky, camp_work_1 becomes available again")
end)

--==================================================================================================
-- 6. Authored combat_front loopholes: zero *_attack_shoot_0 entries, always select *_attack_shoot_1
--==================================================================================================
case("6_combat_front_loopholes_no_attack_shoot_0", function()
  local specs = {
    { file = "gamedata/scripts/smart_covers_loophole_stand_front_left.script",   want = "loophole_stand_front_left_attack_shoot_1" },
    { file = "gamedata/scripts/smart_covers_loophole_stand_front_right.script",  want = "loophole_stand_front_right_attack_shoot_1" },
    { file = "gamedata/scripts/smart_covers_loophole_crouch_front_left.script",  want = "loophole_crouch_front_left_attack_shoot_1" },
    { file = "gamedata/scripts/smart_covers_loophole_crouch_front_right.script", want = "loophole_crouch_front_right_attack_shoot_1" },
  }
  for _, spec in ipairs(specs) do
    local env = load_in_env(spec.file, {})
    local lh = env.get_loophole("lh", make_vec(0, 0, 1), make_vec(0, 0, 0), make_vec(-1, 0, 0))
    for _, act_name in ipairs({ "fire", "fire_no_lookout" }) do
      local shoot = assert(lh.actions[act_name] and lh.actions[act_name].animations and lh.actions[act_name].animations.shoot,
        spec.file .. " missing " .. act_name .. ".animations.shoot")
      assert(#shoot == 1 and shoot[1] == spec.want,
        string.format("%s %s.shoot expected {%s}, got {%s}", spec.file, act_name, spec.want, table.concat(shoot, ",")))
      for _, clip in ipairs(shoot) do
        assert(not clip:find("attack_shoot_0", 1, true), spec.file .. " must not contain attack_shoot_0")
      end
    end
  end
end)

--==================================================================================================
-- 6b. axr_turn_on_campfire: explorers/service NPCs never claim campfires; regular stalkers pick
--     nearest unlit fire to smart center and ignore distant road campfires (>55m base / >35m non-base)
--==================================================================================================
case("6b_axr_turn_on_campfire_explorer_excluded_and_nearest_base_fire", function()
  local tg = 10000
  local campfires_tbl = {}
  local db_tbl = { storage = {}, campfire_table_by_smart_names = { rad_entrance = campfires_tbl } }
  local smart = {
    name = function() return "rad_entrance" end,
    position = make_vec(601.5, -51.7, -334.9),
    props = { base = 1 },
    npc_info = {},
  }
  local squads = {}
  local cf_objs = {}
  local function add_fire(id, x, y, z, lv)
    local is_on = false
    local pos = make_vec(x, y, z)
    cf_objs[id] = {
      level_vertex_id = function() return lv end,
      position = function() return pos end,
      get_campfire = function() return { is_on = function() return is_on end, turn_on = function() is_on = true end } end,
    }
    campfires_tbl[id] = {
      object = cf_objs[id],
      campfire = { is_on = function() return is_on end, turn_on = function() is_on = true end },
    }
  end
  -- Far fire (83.5m N) & base fire (26m NE)
  add_fire(9001, 587.6, -54.1, -252.5, 19001)
  add_fire(9002, 622.0, -51.9, -318.8, 19002)

  local env = load_in_env("gamedata/scripts/axr_turn_on_campfire.script", {
    time_global = function() return tg end,
    render_get_dx_level = function() return 0 end,
    game_object = { level_path = 1 },
    world_property = function(k, v) return { k = k, v = v } end,
    xr_gulag = { get_npc_smart = function() return smart end },
    xr_logic = { pick_section_from_condlist = function() return "true" end },
    xr_conditions = {
      is_npc_explorer = function(_, npc)
        return npc and npc:name():find("_explorer", 1, true) ~= nil
      end,
    },
    xr_danger = { has_danger = function() return false end },
    IsWounded = function() return false end,
    is_empty = function(t) return not t or next(t) == nil end,
    get_object_story_id = function() return nil end,
    get_object_squad = function(npc) return npc and squads[npc:id()] or nil end,
    level = { object_by_id = function(id) return cf_objs[id] end },
    db = db_tbl,
  })

  local explorer = {
    id = function() return 701 end,
    name = function() return "sim_default_csky_explorer701" end,
    section = function() return "sim_default_csky_explorer" end,
    alive = function() return true end,
    wounded = function() return false end,
    best_enemy = function() return nil end,
    position = function() return make_vec(602, -51.7, -335) end,
  }
  squads[701] = { current_action = 1, section_name = function() return "csky_sim_squad_explorer" end }
  smart.npc_info[701] = { job = { exclusive = true, section = "logic@rad_entrance_camp_work_1" } }
  local exp_st = { allow = {}, selected_id = 9001 }
  env.already_selected[9001] = 701
  local exp_eva = env.eva_turn_on_campfire(explorer, "eva_exp", exp_st)
  exp_eva.object = explorer
  assert(exp_eva:find_valid_target() == false, "explorer must not claim campfires")
  tg = tg + 3000
  assert(exp_eva:find_valid_target() == false, "explorer must remain excluded after cooldown even with turn_on_campfire=true")
  assert(exp_st.selected_id == nil and env.already_selected[9001] == nil, "stale campfire claim must be released")

  -- Regular stalker: when only 83.5m fire is unlit, ignore it; when both unlit, pick 26m fire
  local guard = {
    id = function() return 702 end,
    name = function() return "sim_default_csky_2702" end,
    section = function() return "sim_default_csky_2" end,
    alive = function() return true end,
    wounded = function() return false end,
    best_enemy = function() return nil end,
    position = function() return make_vec(602, -51.7, -335) end,
  }
  squads[702] = { current_action = 1, section_name = function() return "csky_sim_squad_master" end }
  smart.npc_info[702] = { job = { exclusive = true, section = "logic@rad_entrance_camp_work_2" } }
  campfires_tbl[9002] = nil
  local g_st = { allow = {} }
  local g_eva = env.eva_turn_on_campfire(guard, "eva_g", g_st)
  g_eva.object = guard
  g_eva:find_valid_target()
  tg = tg + 3000
  assert(g_eva:find_valid_target() == false, "base guard must ignore 83.5m road campfire outside 55m base cap")

  add_fire(9002, 622.0, -51.9, -318.8, 19002)
  assert(g_eva:find_valid_target() == true and g_st.selected_id == 9002,
    "base guard must pick nearest 26m campfire (9002) over 83.5m campfire")
end)

--==================================================================================================
-- 6c. xr_campfire_point: picks nearest campfire to smart center; explorer skips >35m campfires
--==================================================================================================
case("6c_xr_campfire_point_nearest_first_and_explorer_distance_cap", function()
  local far_pos = make_vec(587.6, -54.1, -252.5)
  local near_pos = make_vec(622.0, -51.9, -318.8)
  local smart = {
    name = function() return "rad_entrance" end,
    position = make_vec(601.5, -51.7, -334.9),
  }
  local campfires_tbl = {}
  local squad_map = {}
  local sent_vids = {}
  local v2pos = {
    [1001] = make_vec(589, -54.1, -253), -- near far_pos
    [1002] = make_vec(623, -51.9, -319), -- near near_pos
    [1003] = make_vec(604, -51.7, -336), -- smart fallback
  }
  local function pos_to_vid(p)
    if p:distance_to_sqr(far_pos) <= 100 then return 1001 end
    if p:distance_to_sqr(near_pos) <= 100 then return 1002 end
    return 1003
  end

  local env = load_in_env("gamedata/scripts/xr_campfire_point.script", {
    game_object = { level_path = 1 },
    SIMBOARD = { get_smart_by_name = function() return smart end },
    xr_gulag = { get_npc_smart = function() return smart end },
    xr_logic = { pick_section_from_condlist = function() return "patrol" end },
    xr_conditions = {
      is_npc_explorer = function(_, npc)
        return npc and npc:name():find("_explorer", 1, true) ~= nil
      end,
    },
    get_object_squad = function(npc) return npc and squad_map[npc:id()] or nil end,
    is_empty = function(t) return not t or next(t) == nil end,
    state_mgr = { set_state = function() end },
    utils = {
      send_to_nearest_accessible_vertex = function(npc, vid) sent_vids[npc:id()] = vid; return vid end,
    },
    level = {
      vertex_id = function(p) return pos_to_vid(p) end,
    },
    alun_utils = {
      find_random_cover = function(_, p) return pos_to_vid(p) end,
    },
    db = {
      actor = {},
      campfire_table_by_smart_names = { rad_entrance = campfires_tbl },
    },
  })

  -- Deliberately place far campfire first in iteration order
  campfires_tbl[1] = { object = { position = function() return far_pos end, direction = function() return make_vec(0, 0, 1) end } }
  campfires_tbl[2] = { object = { position = function() return near_pos end, direction = function() return make_vec(0, 0, 1) end } }

  local reg = {
    id = function() return 801 end,
    name = function() return "sim_default_csky_2801" end,
    section = function() return "sim_default_csky_2" end,
    position = function() return make_vec(602, -51.7, -335) end,
    level_vertex_id = function() return 1003 end,
  }
  local reg_st = { smart = "rad_entrance", reach_movement = "patrol" }
  local reg_act = env.action_point_campfire(reg:name(), "act_cfp", reg_st)
  reg_act.object = reg
  reg_act:activate_scheme()
  assert(sent_vids[801] == 1002, "stalker must pick nearest 26m campfire (vid 1002), got " .. tostring(sent_vids[801]))

  -- Explorer with only >35m campfire must fall back to smart.position (1003), not 83.5m fire (1001)
  campfires_tbl[2] = nil
  local exp = {
    id = function() return 802 end,
    name = function() return "sim_default_csky_explorer802" end,
    section = function() return "sim_default_csky_explorer" end,
    position = function() return make_vec(602, -51.7, -335) end,
    level_vertex_id = function() return 1003 end,
  }
  squad_map[802] = { section_name = function() return "csky_sim_squad_explorer" end }
  local exp_st = { smart = "rad_entrance", reach_movement = "patrol" }
  local exp_act = env.action_point_campfire(exp:name(), "act_cfp_exp", exp_st)
  exp_act.object = exp
  exp_act:activate_scheme()
  assert(sent_vids[802] == 1003,
    "explorer must skip >35m campfire and fall back to smart center (vid 1003), got " .. tostring(sent_vids[802]))
end)

--==================================================================================================
-- 7. Pure CRLF (lf_only == 0) and OpenXRay +2 local limit (<= 198/200) on all modified scripts
--==================================================================================================
case("7_crlf_and_openxray_local_limits", function()
  local files = {
    "gamedata/scripts/axr_turn_on_campfire.script",
    "gamedata/scripts/gulag_general.script",
    "gamedata/scripts/xr_campfire_point.script",
    "gamedata/scripts/sim_smart.script",
    "gamedata/scripts/xr_danger.script",
    "gamedata/scripts/xr_corpse_detection.script",
    "gamedata/scripts/xr_gather_items.script",
    "gamedata/scripts/xr_reach_task.script",
    "gamedata/scripts/smart_terrain.script",
    "gamedata/scripts/smart_covers_loophole_stand_front_left.script",
    "gamedata/scripts/smart_covers_loophole_stand_front_right.script",
    "gamedata/scripts/smart_covers_loophole_crouch_front_left.script",
    "gamedata/scripts/smart_covers_loophole_crouch_front_right.script",
  }
  for _, p in ipairs(files) do
    local f = assert(io.open(p, "rb"), "cannot open " .. p)
    local src = f:read("*a")
    f:close()
    local crlf, lf_only = 0, 0
    for i = 1, #src do
      if src:byte(i) == 10 then
        if i > 1 and src:byte(i - 1) == 13 then crlf = crlf + 1 else lf_only = lf_only + 1 end
      end
    end
    assert(crlf > 0 and lf_only == 0,
      string.format("%s line endings must be pure CRLF (crlf=%d, lf_only=%d)", p, crlf, lf_only))
    local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
    assert(fn, p .. " failed OpenXRay +2 compile: " .. tostring(cerr))
    local lo, hi = 0, 200
    while lo < hi do
      local mid = math.floor((lo + hi + 1) / 2)
      local pad = {}
      for i = 1, mid do pad[i] = "local _p" .. i end
      if loadstring("local function _xr_wrap(_p0, _p1)\n" .. table.concat(pad, "; ") .. "\n" .. src .. "\nend") then
        lo = mid
      else
        hi = mid - 1
      end
    end
    local total = 200 - lo
    assert(total <= 198, string.format("%s OX+2 locals %d/200 exceeds 198/200", p, total))
  end
end)

print("ALL GUIDE AND MARCH COHESION CHECKS PASSED (" .. passed .. " cases)")

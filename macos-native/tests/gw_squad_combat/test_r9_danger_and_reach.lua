-- Round 9 regression tests for xr_danger.script and xr_reach_task.script:
--   1. xr_danger: outdoor 25-30 deg uphill gunfire/sound NOT dropped as cross-floor;
--      indoor multi-floor, split-level slab, and steep vertical floors ARE dropped
--   2. xr_danger: on_assault_march WPN_hit 30m (900) wakeup & side_combat 65m (4225)
--      when uphill or under_fire/contact while filtering >65m and flat non-contact side fights
--   3. xr_reach_task: simplified direct-path set_task_destination & formation get_npc_command
--   4. xr_reach_task: non-stopping march_lag (never "stand"), >25m/<=16m hysteresis, allies_fighting push
--   5. Pure CRLF, luajit loadfile, and OpenXRay +2 local limits (<=198/200)
--
-- Usage: luajit macos-native/tests/gw_squad_combat/test_r9_danger_and_reach.lua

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
  if m > 0 then self.x, self.y, self.z = self.x / m, self.y / m, self.z / m end
  return self
end
function V:distance_to_sqr(o)
  return (self.x - (o.x or 0)) ^ 2 + (self.y - (o.y or 0)) ^ 2 + (self.z - (o.z or 0)) ^ 2
end
function V:distance_to(o)
  return math.sqrt(self:distance_to_sqr(o))
end

local function make_env(extra)
  local env = {}
  env._G = env
  setmetatable(env, { __index = _G })
  env.vector = function() return make_vec(0, 0, 0) end
  env.vector_rotate_y = function(v, deg)
    local rad = math.rad(deg or 0)
    local c, s = math.cos(rad), math.sin(rad)
    return make_vec(v.x * c - v.z * s, v.y, v.x * s + v.z * c)
  end
  env.vector_cross = function(a, b)
    return make_vec(0, a.z * b.x - a.x * b.z, 0)
  end
  env.yaw_degree = function(a, b)
    local dot = math.max(-1, math.min(1, a.x * b.x + a.z * b.z))
    return math.deg(math.acos(dot))
  end
  env.printf = function() end
  env.MAX_U32_TYPE_SIZE = 4294967295
  env.MAX_COUNT_ID_SIZE = 65535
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
  env.action_base = { initialize = function() end, execute = function() end, finalize = function() end }
  if extra then
    for k, v in pairs(extra) do env[k] = v end
  end
  return env
end

local function load_in_env(path, env)
  local chunk, err = loadfile(path)
  assert(chunk, "loadfile failed for " .. path .. ": " .. tostring(err))
  setfenv(chunk, env)
  chunk()
  return env
end

local function find_upvalue(fn, target, seen, depth)
  seen, depth = seen or {}, depth or 0
  if type(fn) ~= "function" or seen[fn] or depth > 4 then return nil end
  seen[fn] = true
  for i = 1, 100 do
    local n, v = debug.getupvalue(fn, i)
    if not n then break end
    if n == target then return v end
    if type(v) == "function" then
      local found = find_upvalue(v, target, seen, depth + 1)
      if found ~= nil then return found end
    end
  end
  return nil
end

local DANGER_TYPES = {
  grenade = 1,
  entity_corpse = 2,
  entity_attacked = 3,
  attacked = 4,
  bullet_ricochet = 5,
  enemy_sound = 6,
  attack_sound = 7,
  entity_death = 8,
  hit = 9,
  sound = 10,
  visual = 11,
}

-- ============================================================================
-- 1. xr_danger: outdoor 25-30 deg uphill gunfire/sound NOT dropped as cross-floor,
--    while indoor multi-floor & steep vertical floors ARE dropped
-- ============================================================================
case("R9_1_xr_danger_uphill_vs_indoor_and_steep_cross_floor", function()
  local now = 50000
  local indoor_fn = function() return false end
  local ray_hit = 8.0 -- convex hill crest blocking 0.5m ankle ray!
  local env = make_env({
    time_global = function() return now end,
    danger_object = DANGER_TYPES,
    ini_file = function() return {} end,
    alun_utils = {
      collect_section = function(_, sec)
        if sec == "danger_inertion" then
          return {
            attack_sound = "45000", enemy_sound = "45000", sound = "25000",
            entity_corpse = "120000", entity_attacked = "30000", entity_death = "30000",
          }
        end
        return {
          attack_sound = "5625", enemy_sound = "5625", sound = "5625",
          entity_corpse = "2500", entity_attacked = "2500", entity_death = "1000",
        }
      end,
    },
    xr_logic = {
      parse_condlist = function(_, _, _, src) return src end,
      pick_section_from_condlist = function(_, _, cond) return cond end,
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
    game_object = { enemy = 2, level_path = 1 },
    IsStalker = function() return true end,
    IsMonster = function() return false end,
    IsWounded = function() return false end,
    character_community = function() return "csky" end,
    get_console = function() return nil end,
    db = { storage = {} },
    level = {
      ray_pick_cover = function() return ray_hit end,
    },
    gw_squad_tactics = {
      indoor = function(p) return indoor_fn(p) end,
    },
    RegisterScriptCallback = function() end,
  })
  load_in_env("gamedata/scripts/xr_danger.script", env)

  local sees = false
  local npc_pos = make_vec(0, -36.0, 0)
  local npc = {
    id = function() return 101 end,
    alive = function() return true end,
    position = function() return npc_pos end,
    see = function() return sees end,
    relation = function() return 2 end,
    has_info = function() return false end,
    character_community = function() return "csky" end,
  }
  local function mk_bd(pos)
    local obj = {
      id = function() return 201 end,
      alive = function() return true end,
      position = function() return pos end,
      character_community = function() return "monolith" end,
    }
    return {
      position = function() return pos end,
      object = function() return obj end,
      dependent_object = function() return nil end,
      time = function() return now - 100 end,
    }, pos
  end

  -- 1a. Outdoor 25 deg uphill gunfire (dy=+14m at horiz=30m, negative Radar Y, even with crest ray hit) -> NOT dropped
  local bd_25, p_25 = mk_bd(make_vec(0, -22.0, 30.0))
  assert(env.danger_in_radius(npc, bd_25, DANGER_TYPES.attack_sound, npc_pos, p_25, now) == true,
    "outdoor 25 deg uphill attack_sound must NOT be dropped as cross-floor")
  assert(env.danger_in_radius(npc, bd_25, DANGER_TYPES.enemy_sound, npc_pos, p_25, now) == true,
    "outdoor 25 deg uphill enemy_sound must NOT be dropped as cross-floor when outdoor")

  -- 1b. Outdoor 30.1 deg Radar X-10 ridge gunfire (dy=+14.5m at horiz=25m) -> NOT dropped
  local bd_30, p_30 = mk_bd(make_vec(0, -21.5, 25.0))
  assert(env.danger_in_radius(npc, bd_30, DANGER_TYPES.attack_sound, npc_pos, p_30, now) == true,
    "outdoor 30 deg Radar ridge attack_sound must NOT be dropped as cross-floor")

  -- 1c. Outdoor attacker vs enemy shooting from indoor bunker 35m uphill (horiz=35 > 18) -> NOT dropped
  local p_bunk = make_vec(0, -20.0, 35.0)
  indoor_fn = function(p) return p.z > 25 end
  local bd_bunk, _ = mk_bd(p_bunk)
  assert(env.danger_in_radius(npc, bd_bunk, DANGER_TYPES.attack_sound, npc_pos, p_bunk, now) == true,
    "outdoor climber must hear gunfire from indoor bunker 35m uphill")

  -- 1d. Indoor multi-floor building (Lab X-18 / Barracks / Agroprom): dy=3.5m at horiz=10m -> DROPPED
  indoor_fn = function() return true end
  local p_fl2 = make_vec(0, -32.5, 10.0)
  local bd_fl2, _ = mk_bd(p_fl2)
  assert(env.danger_in_radius(npc, bd_fl2, DANGER_TYPES.attack_sound, npc_pos, p_fl2, now) == false,
    "indoor multi-floor unseen attack_sound (dy=3.5m, horiz=10m) must be dropped")
  assert(env.danger_in_radius(npc, bd_fl2, DANGER_TYPES.enemy_sound, npc_pos, p_fl2, now) == false,
    "indoor multi-floor unseen enemy_sound must be dropped")

  -- Visible indoor cross-floor (open balcony/stairwell) -> KEPT
  sees = true
  assert(env.danger_in_radius(npc, bd_fl2, DANGER_TYPES.attack_sound, npc_pos, p_fl2, now) == true,
    "visible indoor cross-floor danger must still pass")
  sees = false

  -- 1e. Indoor split-level slab (dy=1.75m, horiz=5m): slab blocks, open passes
  local p_split = make_vec(0, -34.25, 5.0)
  local bd_split, _ = mk_bd(p_split)
  ray_hit = 1.5
  assert(env.danger_in_radius(npc, bd_split, DANGER_TYPES.enemy_sound, npc_pos, p_split, now) == false,
    "indoor split-level dy=1.75m behind slab must be dropped")
  ray_hit = -1
  assert(env.danger_in_radius(npc, bd_split, DANGER_TYPES.enemy_sound, npc_pos, p_split, now) == true,
    "indoor split-level dy=1.75m with clear ray must pass")

  -- 1f. Steep vertical outdoor roof/tower (dy=4.0m, horiz=3.0m -> 53 deg) -> DROPPED even outdoor
  indoor_fn = function() return false end
  local p_steep = make_vec(0, -32.0, 3.0)
  local bd_steep, _ = mk_bd(p_steep)
  assert(env.danger_in_radius(npc, bd_steep, DANGER_TYPES.attack_sound, npc_pos, p_steep, now) == false,
    "steep outdoor roof/tower (dy=4m, horiz=3m) unseen sound must be dropped as cross-floor")

  -- 1g. Even with gw_squad_tactics=nil and level.ray_pick_cover=nil, outdoor 25 deg uphill attack_sound passes
  env.gw_squad_tactics = nil
  env.level.ray_pick_cover = nil
  assert(env.danger_in_radius(npc, bd_25, DANGER_TYPES.attack_sound, npc_pos, p_25, now) == true,
    "uphill 25 deg attack_sound must pass even when gw_squad_tactics and ray_pick_cover are absent")
end)

-- ============================================================================
-- 2. xr_danger: on_assault_march WPN_hit 30m (900) & side_combat 65m (4225)
-- ============================================================================
case("R9_2_xr_danger_assault_march_wpn_hit_30m_and_side_combat_65m", function()
  local now = 60000
  local callbacks = {}
  local db_tbl = { storage = {} }
  local player_ord = true
  local assault_m = false
  local under_fire_flag = false
  local recent_c_flag = false
  local tactics_uf = false

  local env = make_env({
    time_global = function() return now end,
    danger_object = DANGER_TYPES,
    ini_file = function() return {} end,
    alun_utils = {
      collect_section = function(_, sec)
        if sec == "danger_inertion" then
          return { attack_sound = "45000", entity_attacked = "30000", entity_death = "30000" }
        end
        return {
          attack_sound = "5625", enemy_sound = "5625", entity_corpse = "2500",
          entity_attacked = "5625", entity_death = "5625",
        }
      end,
    },
    xr_logic = {
      parse_condlist = function(_, _, _, src) return src end,
      pick_section_from_condlist = function(_, _, cond) return cond end,
    },
    xr_combat_ignore = {
      is_enemy = function() return true end,
      ignore_enemy_by_overrides = function() return false end,
      npc_in_safe_zone = function() return false end,
    },
    xr_conditions = {
      is_npc_explorer = function(_, n) return n and n._explorer == true end,
    },
    game_object = { enemy = 2 },
    IsStalker = function() return true end,
    IsMonster = function() return false end,
    IsWounded = function() return false end,
    character_community = function() return "csky" end,
    get_object_squad = function(n) return n._sq end,
    utils = { vector_copy_by_val = function(v) return make_vec(v.x, v.y, v.z) end },
    db = db_tbl,
    gw_squad_combat = {
      player_order_active = function() return player_ord end,
      assault_march_active = function() return assault_m end,
      under_fire_from = function() return under_fire_flag end,
      recent_contact = function() return recent_c_flag end,
      combat_active = function() return false end,
      squad_fighting = function() return false end,
    },
    gw_squad_tactics = {
      indoor = function() return false end,
      under_fire = function() return tactics_uf end,
    },
    RegisterScriptCallback = function(name, fn) callbacks[name] = fn end,
  })
  load_in_env("gamedata/scripts/xr_danger.script", env)
  env.on_game_start()

  local check_script_danger = assert(find_upvalue(env.action_danger.execute, "check_script_danger"))
  local hear_cb = assert(callbacks.npc_on_hear_callback)

  local shooter = {
    id = function() return 301 end,
    alive = function() return true end,
    position = function() return make_vec(0, -10, 45) end,
  }
  db_tbl.storage[301] = { object = shooter }

  local sq = { id = 700 }
  local npc = {
    _sq = sq,
    id = function() return 101 end,
    name = function() return "sim_default_csky_3101" end,
    section = function() return "sim_default_csky_3" end,
    alive = function() return true end,
    character_community = function() return "csky" end,
    best_enemy = function() return nil end,
    relation = function() return 2 end,
    position = function() return make_vec(0, -36, 0) end,
    see = function() return false end,
  }
  local explorer = {
    _explorer = true,
    id = function() return 102 end,
    name = function() return "sim_default_csky_explorer102" end,
    section = function() return "sim_default_csky_explorer" end,
    alive = function() return true end,
    character_community = function() return "csky" end,
    best_enemy = function() return nil end,
    relation = function() return 2 end,
    position = function() return make_vec(0, -36, 0) end,
    see = function() return false end,
  }

  -- 2a. WPN_hit at 25m (dist_sqr=625 < 900) wakes marching squad; 32m (1024 >= 900) ignored
  hear_cb(npc, 301, "WPN_hit", 32 ^ 2, 1.0, make_vec(0, -25, 32))
  assert(check_script_danger(101) == false, "WPN_hit at 32m (>=30m) must not trigger script_danger")
  hear_cb(npc, 301, "WPN_hit", 25 ^ 2, 1.0, make_vec(0, -25, 25))
  assert(check_script_danger(101) == true, "WPN_hit at 25m (<30m) during on_assault_march must wake squad")

  -- 2b. MST_attack at 20m during on_assault_march stays ignored (225 limit); explorer WPN_hit at 20m stays ignored
  env.clear_for_order(101)
  hear_cb(npc, 301, "MST_attack", 20 ^ 2, 1.0, make_vec(0, -36, 20))
  assert(check_script_danger(101) == false, "MST_attack at 20m during on_assault_march remains filtered at 15m")
  hear_cb(explorer, 301, "WPN_hit", 20 ^ 2, 1.0, make_vec(0, -36, 20))
  assert(check_script_danger(102) == false, "explorer/service NPC keeps 15m WPN_hit limit")

  -- 2c. Uphill side_combat within 65m passes (attack_sound, entity_attacked, entity_death); >65m filtered
  local function mk_bd(pos)
    local obj = { id = function() return 301 end, position = function() return pos end }
    return { position = function() return pos end, object = function() return obj end, dependent_object = function() return nil end }
  end
  local npos = npc:position() -- (0, -36, 0)
  local p_up50 = make_vec(0, -16, 45.8) -- dist ~ 50m (<65m), dy = +20m (23.6 deg uphill)
  local bd_up50 = mk_bd(p_up50)
  assert(env.danger_in_radius(npc, bd_up50, DANGER_TYPES.attack_sound, npos, p_up50, now) == true,
    "uphill 50m attack_sound during assault march must wake squad")
  assert(env.danger_in_radius(npc, bd_up50, DANGER_TYPES.entity_attacked, npos, p_up50, now) == true,
    "uphill 50m entity_attacked during assault march must wake squad")
  assert(env.danger_in_radius(npc, bd_up50, DANGER_TYPES.entity_death, npos, p_up50, now) == true,
    "uphill 50m entity_death during assault march must wake squad")
  assert(env.danger_in_radius(npc, bd_up50, DANGER_TYPES.enemy_sound, npos, p_up50, now) == false,
    "passive enemy_sound during assault march remains filtered")
  assert(env.danger_in_radius(npc, bd_up50, DANGER_TYPES.entity_corpse, npos, p_up50, now) == false,
    "entity_corpse during assault march remains filtered")

  local p_up72 = make_vec(0, -6, 65.4) -- dist ~ 72m (>=65m)
  local bd_up72 = mk_bd(p_up72)
  assert(env.danger_in_radius(npc, bd_up72, DANGER_TYPES.attack_sound, npos, p_up72, now) == false,
    "far-off >65m uphill skirmish (72m) must still be filtered on assault march")
  assert(env.danger_in_radius(npc, bd_up72, DANGER_TYPES.entity_attacked, npos, p_up72, now) == false,
    "far-off >65m entity_attacked (72m) must still be filtered on assault march")

  -- 2d. Flat ground 50m without contact still filtered (>=30m), WITH incoming fire or squad contact passes (<65m)
  local p_flat50 = make_vec(50, -36, 0)
  local bd_flat50 = mk_bd(p_flat50)
  assert(env.danger_in_radius(npc, bd_flat50, DANGER_TYPES.attack_sound, npos, p_flat50, now) == false,
    "flat 50m side skirmish with no contact must still be filtered during player order")

  under_fire_flag = true
  assert(env.danger_in_radius(npc, bd_flat50, DANGER_TYPES.attack_sound, npos, p_flat50, now) == true,
    "flat 50m attack_sound with under_fire_from must pass (<65m)")
  assert(env.danger_in_radius(npc, bd_flat50, DANGER_TYPES.entity_attacked, npos, p_flat50, now) == true,
    "flat 50m entity_attacked with under_fire_from must pass (<65m)")
  under_fire_flag = false

  recent_c_flag = true
  assert(env.danger_in_radius(npc, bd_flat50, DANGER_TYPES.entity_death, npos, p_flat50, now) == true,
    "flat 50m entity_death with recent_contact must pass (<65m)")
  recent_c_flag = false

  tactics_uf = true
  assert(env.danger_in_radius(npc, bd_flat50, DANGER_TYPES.attack_sound, npos, p_flat50, now) == true,
    "flat 50m attack_sound with tactics.under_fire must pass (<65m)")
  tactics_uf = false
end)

-- ============================================================================
-- 3. xr_reach_task: simplified direct-path set_task_destination & formation get_npc_command
-- ============================================================================
case("R9_3_xr_reach_task_direct_path_and_formation_command", function()
  local T = 200000
  local db_tbl = { storage = {}, OnlineStalkers = {} }
  local cell_w = 5
  local bottleneck_map = {}
  local confined_flag = false
  local direct_allow_lat = true
  local block_lat_vid = {}

  -- Build 2D grid along 24 deg uphill Radar road: x in {-5..+5} (encoded as xi=x+5 in 0..10), z in 0..120
  -- vid = 10000 + xi * 1000 + z
  local function vid_at(x, z)
    local xi = math.max(0, math.min(10, math.floor(x + 5.5)))
    local zi = math.max(0, math.min(120, math.floor(z + 0.5)))
    return 10000 + xi * 1000 + zi
  end
  local function pos_of(vid)
    local rem = vid - 10000
    local xi = math.floor(rem / 1000)
    local zi = rem % 1000
    local x = xi - 5
    return make_vec(x, zi * 0.44, zi)
  end

  local sent_vids = {}
  local desired_pos_map = {}
  local tgt_vid = vid_at(0, 110)
  local tgt_pos = pos_of(tgt_vid)
  local target_smart = {
    smart = true, id = 53865, owning_faction = "monolith",
    clsid = function() return 1 end,
    position = tgt_pos,
    get_location = function() return tgt_pos, tgt_vid, 9 end,
  }

  local env = make_env({
    time_global = function() return T end,
    move = { walk = 1, run = 2, stand = 0, standing = 3, crouch = 4, line = 1 },
    anim = { free = 1, danger = 2, panic = 3 },
    look = { path_dir = 1, direction = 2 },
    game_object = { game_path = 1, level_path = 2, enemy = 2 },
    clsid = { smart_terrain = 1, online_offline_group_s = 2 },
    db = db_tbl,
    IsStalker = function() return true end,
    IsWounded = function() return false end,
    IsSmart = function(o) return o and o.smart == true end,
    character_community = function() return "csky" end,
    get_object_squad = function(n) return n._sq end,
    game_relations = { is_factions_friends = function(a, b) return a == b end },
    xr_conditions = { surge_started = function() return false end },
    alife_object = function() return nil end,
    game_graph = function()
      return { valid_vertex_id = function() return true end, vertex = function() return { level_id = function() return 1 end } end }
    end,
    level = {
      valid_vertex = function() return true end,
      vertex_in_direction = function(base_v, dir, dist)
        local p = pos_of(base_v)
        local nx = p.x + (dir.x or 0) * dist
        local nz = p.z + (dir.z or 0) * dist
        local out = vid_at(nx, nz)
        if block_lat_vid[out] then return base_v end
        return out
      end,
    },
    utils = {
      send_to_nearest_accessible_vertex = function(n, v)
        sent_vids[n:id()] = v
        return v
      end,
      level_vertex_position = function(v) return pos_of(v) end,
      vector_cmp = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end,
    },
    simulation_objects = { get_sim_obj_registry = function() return { objects = { [53865] = target_smart } } end },
    gw_squad_combat = {
      combat_active = function() return false end,
      recent_contact = function() return false end,
      approach_commander = function() return nil end,
      approach_slot = function() return nil end,
      nav_cell_width = function() return cell_w end,
      nav_bottleneck = function(v) return bottleneck_map[v] == true end,
      nav_confined = function() return confined_flag end,
      nav_direct = function(a, b)
        local pa, pb = pos_of(a), pos_of(b)
        if pa:distance_to_sqr(pb) <= 25 then return direct_allow_lat end
        return false
      end,
    },
  })
  load_in_env("gamedata/scripts/xr_reach_task.script", env)

  local set_task_dest = assert(find_upvalue(env.action_reach_task_location.commander_execute, "set_task_destination"))
  local get_npc_cmd = assert(find_upvalue(env.action_reach_task_location.soldier_execute, "get_npc_command"))

  local function mk_unit(id, sq, x, z)
    local v = vid_at(x, z)
    local n = { _id = id, _sq = sq, _lv = v, pos = pos_of(v), _inaccessible = {} }
    function n:id() return self._id end
    function n:alive() return true end
    function n:position() return self.pos end
    function n:direction() return make_vec(0, 0, 1) end
    function n:level_vertex_id() return self._lv end
    function n:game_vertex_id() return 9 end
    function n:location_on_path(d)
      local p = pos_of(self._lv)
      return vid_at(p.x, math.min(110, p.z + d))
    end
    function n:accessible(vid) return not self._inaccessible[vid] end
    function n:is_builded_path_failed() return false end
    function n:relation() return 0 end
    function n:set_path_type() end
    function n:set_desired_position(p) desired_pos_map[self._id] = p or false end
    function n:set_dest_game_vertex_id() end
    db_tbl.storage[id] = { object = n }
    db_tbl.OnlineStalkers[#db_tbl.OnlineStalkers + 1] = id
    return n
  end

  local sq_even = { id = 100, player_id = "csky", assigned_target_id = 53865 }
  local sq_odd = { id = 101, player_id = "csky", assigned_target_id = 53865 }
  local cmd_e = mk_unit(1001, sq_even, 0, 20)
  local sol_e = mk_unit(1002, sq_even, 0, 18)
  local cmd_o = mk_unit(1011, sq_odd, 0, 17)
  local sol_o = mk_unit(1012, sq_odd, 0, 15)
  sq_even.commander_id = function() return 1001 end
  sq_even.squad_members = function()
    local i, ms = 0, { { id = 1001 }, { id = 1002 } }
    return function() i = i + 1; return ms[i] end
  end
  sq_odd.commander_id = function() return 1011 end
  sq_odd.squad_members = function()
    local i, ms = 0, { { id = 1011 }, { id = 1012 } }
    return function() i = i + 1; return ms[i] end
  end

  -- 3a. Multi-squad road: commanders pass exact target vertex tgt_vid directly to OpenXRay A* without Lua lane overrides
  local v_e = set_task_dest(cmd_e, target_smart, "test")
  local v_o = set_task_dest(cmd_o, target_smart, "test")
  assert(v_e == tgt_vid and v_o == tgt_vid,
    string.format("commanders must pass direct target vertex %d to engine pathing (got %s, %s)", tgt_vid, tostring(v_e), tostring(v_o)))
  assert(desired_pos_map[1001] == tgt_pos and desired_pos_map[1011] == tgt_pos,
    "direct vertex match must set exact target desired_position")

  -- Inaccessible target position clears desired_position while keeping accessible vertex
  cmd_e._inaccessible[tgt_pos] = true
  set_task_dest(cmd_e, target_smart, "test")
  assert(desired_pos_map[1001] == false, "inaccessible desired_position must be cleared")
  cmd_e._inaccessible[tgt_pos] = nil

  -- 3b. Narrow/confined/arrival cases all consistently pass tgt_vid directly
  cell_w = 2
  assert(set_task_dest(cmd_e, target_smart, "test") == tgt_vid)
  cell_w = 5
  confined_flag = true
  assert(set_task_dest(cmd_e, target_smart, "test") == tgt_vid)
  confined_flag = false

  -- 3c. get_npc_command gives follower lateral formation offset without cross-squad lane thrashing
  local sv_e = get_npc_cmd(sol_e, true)
  local pse = pos_of(sv_e)
  assert(math.abs(pse.x) >= 1.0 and pse.z > pos_of(cmd_e:level_vertex_id()).z,
    string.format("follower must get lateral formation offset ahead on road (x=%.1f, z=%.1f)", pse.x, pse.z))
end)

-- ============================================================================
-- 4. xr_reach_task: non-stopping march_lag (never "stand"), >25m/<=16m hysteresis,
--    and allies_fighting straight push
-- ============================================================================
case("R9_4_xr_reach_task_non_stopping_march_lag_and_hysteresis", function()
  local T = 100000
  local db_tbl = { storage = {}, OnlineStalkers = {} }
  local fighting_ids = {}
  local cur_approach = nil
  local cur_evade = nil
  local lpos = {}
  for z = 0, 600 do
    lpos[100000 + z] = make_vec(0, z * 0.45, z) -- ~24.2 deg Radar slope!
  end

  local target = {
    smart = true, owning_faction = "monolith", id = 11,
    clsid = function() return 1 end,
    position = lpos[100550],
    get_location = function() return lpos[100550], 100550, 9 end,
  }

  local env = make_env({
    time_global = function() return T end,
    move = { walk = 1, run = 2, stand = 0, standing = 3, crouch = 4 },
    anim = { free = 1, danger = 2, panic = 3 },
    look = { path_dir = 1, direction = 2 },
    game_object = { game_path = 1, level_path = 2, enemy = 2 },
    clsid = { smart_terrain = 1, online_offline_group_s = 2 },
    db = db_tbl,
    IsStalker = function() return true end,
    IsWounded = function() return false end,
    IsSmart = function(o) return o and o.smart == true end,
    character_community = function() return "csky" end,
    get_object_squad = function(n) return n._sq end,
    game_relations = { is_factions_friends = function(a, b) return a == b end },
    xr_conditions = { surge_started = function() return false end },
    alife_object = function() return nil end,
    game_graph = function()
      return { valid_vertex_id = function() return true end, vertex = function() return { level_id = function() return 1 end } end }
    end,
    level = {
      valid_vertex = function() return true end,
      vertex_in_direction = function(v) return v end,
    },
    utils = {
      send_to_nearest_accessible_vertex = function(_, v) return v end,
      level_vertex_position = function(v) return lpos[v] or make_vec(0, 0, 0) end,
      vector_cmp = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end,
    },
    simulation_objects = { get_sim_obj_registry = function() return { objects = { [11] = target } } end },
    gw_squad_combat = {
      combat_active = function() return false end,
      recent_contact = function() return false end,
      approach_commander = function() return cur_approach end,
      approach_slot = function() return nil end,
      fighting_now = function(n) return fighting_ids[n:id()] == true end,
      march_evade_info = function() return cur_evade end,
    },
  })
  load_in_env("gamedata/scripts/xr_reach_task.script", env)

  local mlag = assert(find_upvalue(env.action_reach_task_location.commander_execute, "march_lag"))

  local function mk_npc(id, sq, z)
    local p = lpos[100000 + z]
    local n = {
      _id = id, _sq = sq,
      pos = make_vec(p.x, p.y, p.z),
      speed = env.move.run, body = env.move.standing, mental = env.anim.free,
    }
    function n:id() return self._id end
    function n:alive() return true end
    function n:position() return self.pos end
    function n:direction() return make_vec(0, 0, 1) end
    function n:level_vertex_id() return 100000 + math.floor(self.pos.z + 0.5) end
    function n:location_on_path() return self:level_vertex_id() end
    function n:game_vertex_id() return 9 end
    function n:is_talking() return false end
    function n:accessible() return true end
    function n:is_body_turning() return false end
    function n:best_enemy() return nil end
    function n:set_sight() end
    function n:set_path_type() end
    function n:set_dest_game_vertex_id() end
    function n:set_desired_position() end
    function n:set_desired_direction() end
    function n:set_body_state(x) self.body = x end
    function n:set_movement_type(x) self.speed = x end
    function n:set_mental_state(x) self.mental = x end
    function n:movement_type() return self.speed end
    function n:body_state() return self.body end
    function n:mental_state() return self.mental end
    db_tbl.storage[id] = { object = n }
    return n
  end

  local sq1 = { id = 200, player_id = "csky", assigned_target_id = 11 }
  local cmd1 = mk_npc(2001, sq1, 300)
  local near1 = mk_npc(2002, sq1, 297)
  local tail1a = mk_npc(2003, sq1, 240)
  local tail1b = mk_npc(2004, sq1, 230)
  fighting_ids[2003] = true
  sq1.commander_id = function() return 2001 end
  sq1.squad_members = function()
    local i, ms = 0, { { id = 2001 }, { id = 2002 }, { id = 2003 }, { id = 2004 } }
    return function() i = i + 1; return ms[i] end
  end

  local function lead(sq, cmd)
    local st = {}
    setmetatable({ object = cmd, st = st }, { __index = env.action_reach_task_location }):commander_execute(sq)
    return st
  end

  -- 4a. Fighting tail >25m behind: march_lag returns "walk" (NEVER "stand")
  assert(mlag(sq1, cmd1, nil) == "walk",
    "march_lag with fighting tail >25m behind must return 'walk', never 'stand'")
  T = T + 2500
  local st_norm = lead(sq1, cmd1)
  assert(cmd1.speed == env.move.walk and st_norm._lag_slow == true,
    "normal march with lagging tail must use move.walk + _lag_slow=true, never move.stand")

  -- Approach advance with allies_fighting=true AND fighting tail -> still "walk" (never "stand")
  cur_approach = { phase = "advance", crouch = false, dir = make_vec(0, 0, 1), allies_fighting = true }
  T = T + 2500
  local st_ft = lead(sq1, cmd1)
  assert(cmd1.speed == env.move.walk and st_ft._lag_slow == true,
    "approach advance with allies_fighting + fighting tail must walk, not stand")

  -- 4b. Approach advance with allies_fighting=true and NO fighting tail:
  --     >=35m tail walks to let rear catch up; <35m tail (z=275) returns false and pushes at move.run!
  fighting_ids[2003] = nil
  T = T + 2500
  assert(mlag(sq1, cmd1, cur_approach) == "walk",
    "march_lag with allies_fighting=true and 70m tail (>=35m) must return 'walk'")
  local st_wait = lead(sq1, cmd1)
  assert(cmd1.speed == env.move.walk and st_wait._lag_slow == true,
    "commander with allies_fighting=true and >=35m tail must walk for rear catch-up")
  tail1a.pos = make_vec(0, 275 * 0.45, 275)
  tail1b.pos = make_vec(0, 275 * 0.45, 275)
  T = T + 2500
  assert(mlag(sq1, cmd1, cur_approach) == false,
    "march_lag with allies_fighting=true and <35m tail must return false (push into fight)")
  local st_push = lead(sq1, cmd1)
  assert(cmd1.speed == env.move.run and st_push._lag_slow == false,
    "commander with allies_fighting=true and <35m tail must push at move.run")

  -- 4c. Non-fighting approach gather en route walks gently (never "stand")
  cur_approach = { phase = "gather", vid = 100400, dir = make_vec(0, 0, 1), en_route = true }
  T = T + 2500
  local st_gath = lead(sq1, cmd1)
  assert(cmd1.speed == env.move.walk and st_gath._lag_slow == true,
    "approach gather en route with stragglers >25m must walk gently, never stand")

  -- 4d. Hysteresis: closing to ~13m (z=288 -> ~13.2m 3D) holds "walk"; closing to <=10m (z=292 -> ~8.8m 3D) releases to move.run
  cur_approach = nil
  tail1a.pos = make_vec(0, 288 * 0.45, 288)
  tail1b.pos = make_vec(0, 288 * 0.45, 288)
  T = T + 2500
  assert(mlag(sq1, cmd1, nil) == "walk", "march_lag hysteresis must hold 'walk' at ~13m until <=10m")
  tail1a.pos = make_vec(0, 292 * 0.45, 292)
  tail1b.pos = make_vec(0, 292 * 0.45, 292)
  T = T + 2500
  assert(mlag(sq1, cmd1, nil) == false, "march_lag must release to false once all tracked members <=10m")
  local st_rel = lead(sq1, cmd1)
  assert(cmd1.speed == env.move.run and st_rel._lag_slow == false,
    "commander must resume move.run once all members are <=10m")
end)

-- ============================================================================
-- 6. check_commander_stall_diag / vec_dist: C++ Fvector userdata vs plain table
-- ============================================================================
case("R9_6_stall_diag_and_vec_dist_strict_userdata_safety", function()
  local T = 50000
  local logs = {}
  local env = make_env({
    time_global = function() return T end,
    printf = function(fmt, ...) logs[#logs + 1] = string.format(fmt, ...) end,
    xr_actions_id = { reach_task_location = 6 },
    stalker_ids = {
      action_alife_planner = 1,
      action_reach_task_location = 2,
      property_alife = 10,
      property_danger = 11,
      property_enemy = 12,
      property_anomaly = 13,
    },
    world_property = function() return {} end,
    game_object = { level_path = 1, game_path = 2 },
    clsid = { smart_terrain = 10, online_offline_group_s = 11 },
    move = { stand = 0, walk = 1, run = 2, standing = 1, crouch = 2 },
    anim = { free = 0, danger = 1, panic = 2 },
    look = { path_dir = 0, direction = 1 },
    IsStalker = function() return true end,
    IsSmart = function() return true end,
    IsSquad = function() return false end,
    IsWounded = function() return false end,
    character_community = function() return "csky" end,
    game_relations = { is_factions_friends = function() return false end },
    db = { storage = {} },
    alife = function() return { object = function() return nil end } end,
    game_graph = function()
      return {
        valid_vertex_id = function() return true end,
        vertex = function() return { level_id = function() return 1 end } end,
      }
    end,
    level = {
      valid_vertex = function() return true end,
      object_by_id = function() return nil end,
    },
    simulation_objects = {
      get_sim_obj_registry = function()
        return {
          objects = {
            [501] = {
              id = 501,
              is_smart = true,
              owning_faction = "monolith",
              position = make_vec(0, 0, 200),
              get_location = function() return make_vec(0, 0, 200), 100501, 10 end,
              clsid = function() return 10 end,
            },
          },
        }
      end,
    },
    utils = {
      send_to_nearest_accessible_vertex = function(_, vid) return vid end,
      level_vertex_position = function(vid) return make_vec(0, 0, (vid - 100000) * 1.0) end,
    },
    xr_conditions = { surge_started = function() return false end },
    gw_squad_combat = {
      approach_commander = function() return nil end,
      recent_contact = function() return false end,
      on_ladder_now = function() return nil end,
    },
  })
  load_in_env("gamedata/scripts/xr_reach_task.script", env)

  -- Create a Lua userdata vector mirroring OpenXRay C++ Fvector luabind type strictness:
  -- calling :distance_to(other) with a plain table MUST throw an error (like luabind SIGSEGV).
  local function make_strict_userdata_vec(x, y, z)
    local u = newproxy(true)
    local mt = getmetatable(u)
    local coords = { x = x, y = y, z = z }
    local methods = {
      distance_to = function(_, other)
        if type(other) ~= "userdata" then
          error("luabind Fvector::distance_to called with non-userdata " .. type(other))
        end
        return math.sqrt((coords.x - other.x) ^ 2 + (coords.y - other.y) ^ 2 + (coords.z - other.z) ^ 2)
      end,
    }
    mt.__index = function(_, k)
      return methods[k] or coords[k]
    end
    mt.__newindex = function(_, k, v)
      coords[k] = v
    end
    return u, coords
  end

  local u_pos, u_coords = make_strict_userdata_vec(10, 2, 20)
  local cmd = {
    id = function() return 3001 end,
    name = function() return "r9_6_cmd" end,
    alive = function() return true end,
    is_talking = function() return false end,
    position = function() return u_pos end,
    direction = function() return make_vec(0, 0, 1) end,
    level_vertex_id = function() return 100020 end,
    game_vertex_id = function() return 10 end,
    accessible = function() return true end,
    movement_type = function(self) return self._mv or env.move.run end,
    set_movement_type = function(self, m) self._mv = m end,
    set_body_state = function() end,
    set_mental_state = function() end,
    set_sight = function() end,
    set_path_type = function() end,
    set_desired_position = function() end,
    set_desired_direction = function() end,
    set_dest_level_vertex_id = function() end,
    best_enemy = function() return nil end,
    best_danger = function() return nil end,
    active_item = function() return nil end,
    character_community = function() return "csky" end,
    _mv = env.move.run,
  }
  env.db.storage[3001] = { object = cmd }
  local sq = {
    id = 777,
    assigned_target_id = 501,
    commander_id = function() return 3001 end,
    squad_members = function()
      local done = false
      return function() if not done then done = true; return { id = 3001 } end end
    end,
    get_squad_community = function() return "csky" end,
  }

  -- Find vec_dist directly via upvalue too
  local vec_dist_fn
  for i = 1, 50 do
    local n, v = debug.getupvalue(env.action_reach_task_location.soldier_execute, i)
    if not n then break end
    if n == "vec_dist" then vec_dist_fn = v; break end
  end
  assert(vec_dist_fn, "vec_dist upvalue missing")
  local d = vec_dist_fn(u_pos, { x = 13, y = 2, z = 24 })
  assert(math.abs(d - 5.0) < 1e-6, "vec_dist must safely compute userdata vs plain table distance: " .. tostring(d))

  local st = {}
  local act = setmetatable({ object = cmd, st = st }, { __index = env.action_reach_task_location })
  -- Tick 1 initializes st._diag_pos = {x,y,z}; Tick 2+ compares u_pos (userdata) vs st._diag_pos (table)
  act:commander_execute(sq)
  T = T + 500
  act:commander_execute(sq)
  assert(st._diag_pos ~= nil, "tick 2 must keep _diag_pos without throwing on userdata vs table")
  -- Still stationary past 12s -> emits 1 throttled [reach_diag] stall log
  T = T + 12500
  act:commander_execute(sq)
  assert(#logs == 1 and logs[1]:find("[reach_diag] stall", 1, true), "must emit 1 [reach_diag] stall log")
  -- Moves >= 1.5m -> resets cleanly
  u_coords.z = 23
  T = T + 200
  act:commander_execute(sq)
  assert(math.abs(st._diag_pos.z - 23) < 1e-6, "stall diag must update _diag_pos after moving >=1.5m")
end)

-- ============================================================================
-- 5. Pure CRLF, luajit loadfile, and OpenXRay +2 local limits on both scripts
-- ============================================================================
case("R9_5_crlf_loadfile_and_openxray_local_limits", function()
  local files = {
    "gamedata/scripts/xr_danger.script",
    "gamedata/scripts/xr_reach_task.script",
  }
  for _, p in ipairs(files) do
    local fh = assert(io.open(p, "rb"), "cannot open " .. p)
    local src = fh:read("*a")
    fh:close()
    local crlf, lf_only, cr_only = 0, 0, 0
    for i = 1, #src do
      local b = src:byte(i)
      if b == 10 then
        if i > 1 and src:byte(i - 1) == 13 then crlf = crlf + 1 else lf_only = lf_only + 1 end
      elseif b == 13 then
        if i == #src or src:byte(i + 1) ~= 10 then cr_only = cr_only + 1 end
      end
    end
    assert(crlf > 0 and lf_only == 0 and cr_only == 0,
      string.format("%s must be pure CRLF (crlf=%d lf_only=%d cr_only=%d)", p, crlf, lf_only, cr_only))
    local fn, cerr = loadfile(p)
    assert(fn, p .. " failed loadfile: " .. tostring(cerr))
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
    local used = 200 - lo
    assert(used <= 198, string.format("%s OX+2 locals %d/200 exceeds 198/200", p, used))
    print(string.format("  %s: crlf=%d lf_only=%d cr_only=%d ox2=%d/200", p, crlf, lf_only, cr_only, used))
  end
end)

print(string.format("\nSUMMARY: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end

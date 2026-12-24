-- Unit & regression tests for Round 6 fixes:
--   1. gw_squad_tactics.script: cell_state / roofed / indoor excludes overhead trees via level.ray_pick_tree
--      while preserving enclosed building roofs and safe fallback when level.ray_pick_tree == nil.
--   2. rx_ff.script: friend_dist <= 3.0 retains safe 0.95m close-range / 0.85m prone protection
--      for both gw_managed and non-gw_managed shooters (plus point-blank <= 0.75m / 0.45m).
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_r6_tactics_and_ff.lua

local base_dir = (arg and arg[0] and arg[0]:match("^(.*/)")) or "macos-native/tests/gw_squad_combat/"
local scripts_dir = (arg and arg[1] and arg[1]:gsub("/$", "") .. "/") or "gamedata/scripts/"

local passed = 0
local function case(name, fn)
  fn()
  passed = passed + 1
  print("PASS " .. name)
end

local V = {}
V.__index = V
local function make_vec(x, y, z)
  if type(x) == "table" then
    return setmetatable({x = x.x or 0, y = x.y or 0, z = x.z or 0}, V)
  end
  return setmetatable({x = x or 0, y = y or 0, z = z or 0}, V)
end
function V:set(x, y, z)
  if type(x) == "table" then
    self.x, self.y, self.z = x.x or 0, x.y or 0, x.z or 0
  else
    self.x, self.y, self.z = x or 0, y or 0, z or 0
  end
  return self
end
function V:add(a, b)
  if b then self.x, self.y, self.z = a.x + b.x, a.y + b.y, a.z + b.z
  else self.x, self.y, self.z = self.x + a.x, self.y + a.y, self.z + a.z end
  return self
end
function V:sub(a, b)
  if b then self.x, self.y, self.z = a.x - b.x, a.y - b.y, a.z - b.z
  else self.x, self.y, self.z = self.x - a.x, self.y - a.y, self.z - a.z end
  return self
end
function V:mul(s) self.x, self.y, self.z = self.x * s, self.y * s, self.z * s; return self end
function V:magnitude() return math.sqrt(self.x * self.x + self.y * self.y + self.z * self.z) end
function V:normalize()
  local m = self:magnitude()
  if m > 1e-6 then self.x, self.y, self.z = self.x / m, self.y / m, self.z / m end
  return self
end
function V:distance_to(o) return math.sqrt((self.x - o.x)^2 + (self.y - o.y)^2 + (self.z - o.z)^2) end
function V:distance_to_sqr(o) return (self.x - o.x)^2 + (self.y - o.y)^2 + (self.z - o.z)^2 end

local function get_upval(fn, target)
  for i = 1, 80 do
    local name, val = debug.getupvalue(fn, i)
    if not name then break end
    if name == target then return val end
  end
  return nil
end

-- ============================================================================
-- Part 1: gw_squad_tactics.script cell_state / roofed / indoor tree filtering
-- ============================================================================

local function load_tactics()
  local cover_fn = function() return -1 end
  local tree_fn = function() return -1 end
  local env = {
    vector = make_vec,
    clsid = {},
    level = {
      ray_pick_cover = function(from, dir, range) return cover_fn(from, dir, range) end,
      ray_pick_tree = function(from, dir, range) return tree_fn(from, dir, range) end,
      ray_vision_transparency = function() return 1.0 end,
    },
    ini_file = function()
      return {
        r_bool_ex = function(_, _, _, d) return d end,
        r_float_ex = function(_, _, _, d) return d end,
      }
    end,
    time_global = function() return 10000 end,
    IsWounded = function() return false end,
    IsStalker = function() return true end,
  }
  setmetatable(env, {__index = _G})
  setfenv(assert(loadfile(scripts_dir .. "gw_squad_tactics.script")), env)()
  env.configure(env.ini_file())
  local cell_state = assert(get_upval(env.indoor, "cell_state"), "cell_state upvalue missing")
  return env, cell_state, function(fn) cover_fn = fn end, function(fn) tree_fn = fn end
end

case("T1_tree_overhead_returns_open_sky_even_with_surrounding_walls", function()
  local T, cell_state, set_cover, set_tree = load_tactics()
  local tree_calls = 0
  local last_origin, last_dir, last_range

  -- Surrounding walls/rocks at 4m in all 8 dirs + tree canopy overhead at 3.7m
  set_cover(function(_, dir)
    if dir.y > 0.5 then return 3.7 end
    return 4.0
  end)
  set_tree(function(origin, dir, range)
    tree_calls = tree_calls + 1
    last_origin, last_dir, last_range = make_vec(origin), make_vec(dir), range
    return 3.7
  end)

  local pos = make_vec(10.5, 2.0, 20.5)
  assert(cell_state(pos) == 1, "tree canopy hit matching up_d must return cell_state 1 (open sky)")
  assert(tree_calls == 1, "expected 1 ray_pick_tree call on uncached cell")
  assert(math.abs(last_origin.y - 3.55) < 1e-4, "up_origin must be at pos.y + 1.55")
  assert(math.abs(last_dir.y - 1.0) < 1e-4 and last_dir.x == 0 and last_dir.z == 0, "up dir must be (0,1,0)")
  assert(math.abs(last_range - 3.85) < 1e-4, "ray_pick_tree range must be up_d + 0.15")
  assert(T.roofed(pos) == false, "tactics.roofed must be false under tree")
  assert(T.indoor(pos) == false, "tactics.indoor must be false under tree")
  assert(tree_calls == 1, "cached cell must not re-query ray_pick_tree")

  -- Boundary within 0.15m tolerance (+0.14m and -0.14m)
  T.reset()
  set_tree(function() return 3.84 end)
  assert(cell_state(make_vec(12.5, 2.0, 20.5)) == 1, "td within +0.14m of up_d must return 1")
  assert(T.indoor(make_vec(12.5, 2.0, 20.5)) == false)

  T.reset()
  set_tree(function() return 3.56 end)
  assert(cell_state(make_vec(14.5, 2.0, 20.5)) == 1, "td within -0.14m of up_d must return 1")
  assert(T.indoor(make_vec(14.5, 2.0, 20.5)) == false)
end)

case("T2_enclosed_building_roof_returns_indoor_when_ray_pick_tree_misses", function()
  local T, cell_state, set_cover, set_tree = load_tactics()
  set_cover(function(_, dir)
    if dir.y > 0.5 then return 3.4 end
    return 4.5
  end)
  set_tree(function() return -1 end)

  local pos = make_vec(-190.0, -16.0, 372.0)
  assert(cell_state(pos) == 3, "solid roof with ray_pick_tree=-1 and 8 walls must return 3")
  assert(T.roofed(pos) == true, "tactics.roofed must be true inside building")
  assert(T.indoor(pos) == true, "tactics.indoor must be true inside building")

  -- Roof at 3.4m while ray_pick_tree reports an unrelated tree far outside +-0.15m
  T.reset()
  set_tree(function() return 1.0 end)
  assert(cell_state(pos) == 3, "mismatched td (|1.0 - 3.4| > 0.15) must not classify roof as tree")
  assert(T.indoor(pos) == true)

  -- Roof without enclosing walls (< 3 horizontal hits) returns state 2 (roofed=true, indoor=false)
  T.reset()
  set_cover(function(_, dir)
    if dir.y > 0.5 then return 3.4 end
    return (dir.z > 0.5) and 3.0 or -1
  end)
  set_tree(function() return -1 end)
  assert(cell_state(pos) == 2, "open porch/canopy without walls must return 2")
  assert(T.roofed(pos) == true)
  assert(T.indoor(pos) == false)
end)

case("T3_nil_ray_pick_tree_falls_back_safely", function()
  local T, cell_state, set_cover = load_tactics()
  T.level.ray_pick_tree = nil

  set_cover(function(_, dir)
    if dir.y > 0.5 then return 3.4 end
    return 4.5
  end)
  local pos = make_vec(5.0, 0.0, 5.0)
  assert(cell_state(pos) == 3, "with ray_pick_tree == nil, enclosed roof must return 3 safely")
  assert(T.indoor(pos) == true)

  T.reset()
  set_cover(function() return -1 end)
  assert(cell_state(pos) == 1, "with ray_pick_tree == nil and open sky, must return 1")
  assert(T.indoor(pos) == false)
end)

-- ============================================================================
-- Part 2: rx_ff.script close-range (friend_dist <= 3.0) safe 0.95m / 0.85m protection
-- ============================================================================

local function setup_rx_ff()
  local now = 20000
  local gw_active_ret = true
  local sm_state_ret = "hide_fire"
  local wpn_state_ret = 1

  local rx_env
  rx_env = {
    time_global = function() return now end,
    MAX_U32_TYPE_SIZE = 4294967295,
    vector = make_vec,
    vector_rotate_y = function(v) return v end,
    object = {idle = 99},
    game_object = {friend = 0, enemy = 2, neutral = 1},
    db = {storage = {[10] = {}}, OnlineStalkers = {}, used_level_vertex_ids = {}},
    alife = function() return nil end,
    rx_utils = {
      is_actor = function() return false end,
      read_from_ini = function(_, _, _, _, d) return d end,
      parse_list = function() return {} end,
      IsTrader = function() return false end,
    },
    rx_ai = {},
    rx_wmgr = {},
    alun_utils = {
      safe_bone_pos = function(obj, bone)
        local p = obj:position()
        if bone == "bip01_spine" or bone == "bip01_r_hand" then
          return make_vec(p.x, p.y + 1.4, p.z)
        end
        return make_vec(p.x, p.y + 1.4, p.z)
      end,
      try_to_strafe = function() return nil end,
      try_go_position = function() return nil end,
      try_go_aside_object = function() return nil end,
    },
    xr_wounded = {is_wounded = function() return false end, is_heavy_wounded_by_id = function() return false end},
    ini_file = function() return {section_exist = function() return false end} end,
    system_ini = function()
      return {
        section_exist = function() return false end,
        r_float_ex = function(_, _, _, d) return d end,
        r_bool_ex = function(_, _, _, d) return d end,
        r_string_ex = function(_, _, _, d) return d end,
      }
    end,
    gw_squad_combat = {active_role = function() return gw_active_ret end},
    state_mgr = {get_state = function() return sm_state_ret end, set_state = function() end},
    IsWeapon = function(o) return o and o._weapon == true end,
    IsStalker = function() return true end,
    level = {
      object_by_id = function() return nil end,
      ray_pick_cover = function() return -1 end,
      ray_vision_transparency = function() return 1.0 end,
    },
    RegisterScriptCallback = function() end,
    super = function() end,
    property_evaluator = {},
    action_base = {},
  }
  rx_env.rx_ai.get_storage = function(id)
    rx_env.db.storage[id] = rx_env.db.storage[id] or {}
    return rx_env.db.storage[id]
  end
  rx_env.class = function(name)
    local c = {}; c.__index = c
    setmetatable(c, {__call = function(cls, ...)
      local o = setmetatable({}, cls)
      if cls.__init then o:__init(...) end
      return o
    end})
    rx_env[name] = c
    return function() end
  end
  setmetatable(rx_env, {__index = _G})
  setfenv(assert(loadfile(scripts_dir .. "rx_ff.script")), rx_env)()

  local enemy = {
    id = function() return 999 end, alive = function() return true end, wounded = function() return false end,
    position = function() return make_vec(0, 0, 14) end,
    center = function() return make_vec(0, 1.4, 14) end,
  }
  local shooter = {
    id = function() return 10 end, alive = function() return true end, wounded = function() return false end,
    position = function() return make_vec(0, 0, 0) end, direction = function() return make_vec(0, 0, 1) end,
    bone_position = function() return make_vec(0, 1.4, 0) end, level_vertex_id = function() return 1 end,
    accessible = function() return true end, best_enemy = function() return enemy end,
    active_item = function() return {_weapon = true, get_state = function() return wpn_state_ret end} end,
    set_item = function() end, relation = function(_, o) return (o and o:id() == 999) and 2 or 0 end,
    see = function() return true end, is_body_turning = function() return false end,
    motivation_action_manager = function() return nil end,
  }
  local st = rx_env.db.storage[10]
  local ev = rx_env.evaluator_dont_shoot(shooter, "ev_ff", st)
  ev.object = shooter
  ev.st = st

  local function set_ally(x, y, z)
    now = now + 1000 -- clear cache and __hold_until
    st.__hold_until = nil
    st.__last_eval_time = nil
    local f = {
      id = function() return 21 end, alive = function() return true end, wounded = function() return false end,
      position = function() return make_vec(x, y, z) end,
    }
    rx_env.db.OnlineStalkers = {21}
    rx_env.db.storage[21] = {object = f}
  end

  local function set_mode(active, sm_state)
    gw_active_ret = active
    sm_state_ret = sm_state
  end

  return ev, set_ally, set_mode
end

case("F1_rx_ff_close_range_retains_095m_protection_for_managed_and_legacy", function()
  local ev, set_ally, set_mode = setup_rx_ff()

  -- friend_dist = sqrt(0.85^2 + 2.0^2) = 2.17m <= 3.0m, perp = 0.85m (<= 0.95m) -> blocked for both
  set_mode(true, "hide_fire")
  set_ally(0.85, 0, 2.0)
  assert(ev:evaluate() == true, "gw_managed=true must retain 0.95m close-range protection and block perp=0.85m")

  set_mode(false, "hide_fire")
  set_ally(0.85, 0, 2.0)
  assert(ev:evaluate() == true, "gw_managed=false must block perp=0.85m (<= 0.95m)")

  set_mode(true, "idle")
  set_ally(0.85, 0, 2.0)
  assert(ev:evaluate() == true, "state_mgr=='idle' must block perp=0.85m (<= 0.95m)")

  -- point-blank 0.45m lateral still blocks for gw_managed=true
  set_mode(true, "hide_fire")
  set_ally(0.45, 0, 0.5)
  assert(ev:evaluate() == true, "gw_managed=true must still block point-blank 0.45m lateral")

  -- perp = 1.00m (> 0.95m) -> allowed for both gw_managed and non-gw_managed
  set_mode(true, "hide_fire")
  set_ally(1.00, 0, 2.0)
  assert(ev:evaluate() == false, "gw_managed=true must allow perp=1.00m (> 0.95m) at friend_dist<=3.0")

  set_mode(false, "idle")
  set_ally(1.00, 0, 2.0)
  assert(ev:evaluate() == false, "gw_managed=false must allow perp=1.00m (> 0.95m)")
end)

case("F2_rx_ff_close_prone_ally_retains_085m_protection_for_managed_and_legacy", function()
  local ev, set_ally, set_mode = setup_rx_ff()

  -- Prone wounded ally: dy = -1.18m, z = 2.0m, 3D perp > 0.95m, friend_dist = sqrt(0.82^2 + (-1.18)^2 + 2.0^2) = 2.46m <= 3.0m
  -- 2D perp = 0.82m (<= 0.85m) -> blocked for both
  set_mode(true, "raid_fire")
  set_ally(0.82, -1.18, 2.0)
  assert(ev:evaluate() == true, "gw_managed=true must retain 0.85m prone protection and block 2D perp=0.82m")

  set_mode(false, "raid_fire")
  set_ally(0.82, -1.18, 2.0)
  assert(ev:evaluate() == true, "gw_managed=false must block prone 2D perp=0.82m (<= 0.85m)")

  -- 2D perp = 0.92m (> 0.85m, 3D perp > 0.95m) -> allowed for both
  set_mode(true, "raid_fire")
  set_ally(0.92, -1.18, 2.0)
  assert(ev:evaluate() == false, "gw_managed=true must allow prone 2D perp=0.92m (> 0.85m)")

  set_mode(false, "raid_fire")
  set_ally(0.92, -1.18, 2.0)
  assert(ev:evaluate() == false, "gw_managed=false must allow prone 2D perp=0.92m (> 0.85m)")
end)

print("ALL R6 TACTICS AND FF CHECKS PASSED (" .. passed .. " cases)")

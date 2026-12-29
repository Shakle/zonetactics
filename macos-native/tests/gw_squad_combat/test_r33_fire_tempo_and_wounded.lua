-- Round 33 regression tests: Fire Tempo ("Turn-Based Shooting") & CNPP Wounded/Finish Fixes
-- Covers ALL R33 fixes across all 9 modified files (2 creature configs + 7 scripts):
--   1. [fire_queue_params] (m_stalker.ltx) & [fire_queue_params_zombied] (m_stalker_zombied.ltx)
--      exact values + preserved current_level_going_speed (1.65 / 0.85)
--   2. gw_squad_tactics.script: full-auto (-1) exclusion from sniper classification,
--      wpn_type63* -> "rifle" (not "pistol"), LMG precedence, bolt/semi snipers -> "sniper",
--      and scope_status == 1 fixed_scope_cache fallback in has_scope()
--   3. state_mgr_weapon.script: eFire (ws == 12) holds _fq_cache without mid-burst re-roll,
--      ttl = q_size * 110 + q_int (fallback 250), defensive full-auto "snp_" -> "auto_"
--   4. state_mgr.script: sniper_fire zeroes aim_time at > 15 m, Check A relaxed (0.992/0.055/350ms),
--      active-burst ws == 12 hysteresis (never tightens CQB), Check B alignment
--   5. gw_squad_combat.script FIGHT.finish: concrete-walled live_hostile_near (<= 18 m blocks,
--      18..35 m behind wall does not block, clear LOS / visible blocks), mate_cap (45 m in
--      assault/defense smart or cleanup with no live standing enemies; 25 m otherwise)
--   6. gw_squad_combat.script FIGHT.finish: stale wounded_taken claim steal (>= 10 s or engaged
--      with standing enemies; active finisher protects claim), can_shoot_afar safe_lane &
--      muzzle_clear + execute_finish 2000 ms retry backoff on live_hostile_near abort
--   7. xr_help_wounded.script (kneeling 0.95 HP hold vs < 0.50 HP hit abort w/ 2500 ms retry vs
--      < 12 m seeing enemy abort; cross-squad 30 m range when fighting or within 45 m of same-level
--      assigned_target_id), xr_wounded.script 0.45 self-heal floor, gw_combat_wounds.script old.at
--      preservation across "low HP" <-> "wounded scheme"
--   8. Static invariants across all 9 R33 modified files (pure CRLF, luajit syntax, col0 & ox2 < 198,
--      gw_squad_combat.script col0 == 181, gw_squad_combat.ltx debug = true)
--
-- Usage:
--   SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/test_r33_fire_tempo_and_wounded.lua < /dev/null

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
  F.reset()
  Q.reset()
  F.routes(nil)
  F.walls({})
  F.roofs({})
  F.heights(nil)
  F.water({})
  F.native_rays(true)
  fn()
  F.routes(nil)
  F.walls({})
  F.roofs({})
  F.heights(nil)
  F.water({})
  passed = passed + 1
  print("PASS " .. name)
end

-- ============================================================================
-- Shared Helpers
-- ============================================================================
local function read_all(path)
  local fh = assert(io.open(path, "rb"), "cannot open " .. path)
  local s = fh:read("*a")
  fh:close()
  return s
end

local function parse_ltx_section(path, target_sec)
  local raw = read_all(path)
  local cur = nil
  local out = {}
  for line in (raw .. "\n"):gmatch("(.-)\n") do
    line = line:gsub("\r$", "")
    local clean = line:gsub(";.*$", ""):match("^%s*(.-)%s*$")
    local sec = clean:match("^%[([^%]]+)%]")
    if sec then
      cur = sec
    elseif cur == target_sec and clean ~= "" then
      local k, v = clean:match("^([^=%s]+)%s*=%s*(.-)%s*$")
      if k and v then out[k] = v end
    end
  end
  return out
end

local function find_upvalue(root, target_name, seen, depth)
  seen, depth = seen or {}, depth or 0
  if (type(root) ~= "function" and type(root) ~= "table") or seen[root] or depth > 6 then return nil end
  seen[root] = true
  if type(root) == "function" then
    for i = 1, 90 do
      local n, v = debug.getupvalue(root, i)
      if not n then break end
      if n == target_name then return v end
      if type(v) == "function" or type(v) == "table" then
        local found = find_upvalue(v, target_name, seen, depth + 1)
        if found ~= nil then return found end
      end
    end
  else
    for _, v in pairs(root) do
      if type(v) == "function" or type(v) == "table" then
        local found = find_upvalue(v, target_name, seen, depth + 1)
        if found ~= nil then return found end
      end
    end
  end
  return nil
end

local Vec = {}
Vec.__index = Vec
local function make_vec(x, y, z)
  return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, Vec)
end
function Vec:set(a, b, c)
  if type(a) == "table" then
    self.x, self.y, self.z = a.x or 0, a.y or 0, a.z or 0
  else
    self.x, self.y, self.z = a or 0, b or 0, c or 0
  end
  return self
end
function Vec:sub(a, b)
  if b then
    self.x, self.y, self.z = a.x - b.x, a.y - b.y, a.z - b.z
    return self
  end
  return make_vec(self.x - a.x, self.y - a.y, self.z - a.z)
end
function Vec:add(a)
  return make_vec(self.x + a.x, self.y + a.y, self.z + a.z)
end
function Vec:mul(s)
  self.x, self.y, self.z = self.x * s, self.y * s, self.z * s
  return self
end
function Vec:magnitude()
  return math.sqrt(self.x * self.x + self.y * self.y + self.z * self.z)
end
function Vec:normalize()
  local l = self:magnitude()
  if l > 1e-8 then self.x, self.y, self.z = self.x / l, self.y / l, self.z / l end
  return self
end
function Vec:distance_to_sqr(o)
  local dx, dy, dz = self.x - (o.x or 0), self.y - (o.y or 0), self.z - (o.z or 0)
  return dx * dx + dy * dy + dz * dz
end
function Vec:distance_to(o)
  return math.sqrt(self:distance_to_sqr(o))
end

local function make_env(extra)
  local env
  env = {
    _VERSION = _VERSION,
    assert = assert, error = error, ipairs = ipairs, pairs = pairs, next = next,
    tonumber = tonumber, tostring = tostring, type = type, pcall = pcall,
    setmetatable = setmetatable, getmetatable = getmetatable, rawget = rawget, rawset = rawset,
    rawequal = rawequal, select = select, unpack = unpack, newproxy = newproxy,
    math = math, string = string, table = table, debug = debug, io = io, os = os,
    MAX_COUNT_ID_SIZE = 65535, MAX_U32_TYPE_SIZE = 4294967295,
    printf = function() end,
    GetString = function(s) return s end,
    RegisterScriptCallback = function() end,
    SendScriptCallback = function() end,
    vector = function() return make_vec(0, 0, 0) end,
    vector_rotate_y = function(v, angle)
      local r = (angle or 0) * 0.017453292519943295
      local c, s = math.cos(r), math.sin(r)
      return make_vec(v.x * c - v.z * s, v.y, v.x * s + v.z * c)
    end,
    property_evaluator = {},
    action_base = {
      initialize = function() end,
      execute = function() end,
      finalize = function() end,
    },
    world_property = function(k, v) return { k = k, v = v } end,
    super = function() end,
  }
  env.class = function(name)
    local cls = {}
    cls.__index = cls
    setmetatable(cls, {
      __call = function(c, ...)
        local obj = setmetatable({}, c)
        if obj.__init then obj:__init(...) end
        return obj
      end,
    })
    env[name] = cls
    return function(base)
      if type(base) == "table" then
        for k, v in pairs(base) do
          if cls[k] == nil then cls[k] = v end
        end
      end
    end
  end
  env._G = env
  if extra then
    for k, v in pairs(extra) do env[k] = v end
  end
  return env
end

local function load_script(path, env)
  local fn, err = loadfile(path)
  assert(fn, "loadfile failed for " .. path .. ": " .. tostring(err))
  setfenv(fn, env)
  fn()
  return env
end

-- ============================================================================
-- 1. Creature LTX [fire_queue_params] & [fire_queue_params_zombied] + going_speed
-- ============================================================================
case("R33_1_fire_queue_params_ltx_and_going_speed", function()
  local stalker_fq = parse_ltx_section("gamedata/configs/creatures/m_stalker.ltx", "fire_queue_params")
  local expected_stalker = {
    pstl_min_queue_size_far = 1, pstl_max_queue_size_far = 2,
    pstl_min_queue_interval_far = 300, pstl_max_queue_interval_far = 520,
    pstl_min_queue_size_medium = 2, pstl_max_queue_size_medium = 3,
    pstl_min_queue_interval_medium = 180, pstl_max_queue_interval_medium = 320,
    pstl_min_queue_size_close = 2, pstl_max_queue_size_close = 4,
    pstl_min_queue_interval_close = 120, pstl_max_queue_interval_close = 200,

    shtg_min_queue_size_far = 1, shtg_max_queue_size_far = 2,
    shtg_min_queue_interval_far = 320, shtg_max_queue_interval_far = 500,
    shtg_min_queue_size_medium = 1, shtg_max_queue_size_medium = 2,
    shtg_min_queue_interval_medium = 200, shtg_max_queue_interval_medium = 350,
    shtg_min_queue_size_close = 1, shtg_max_queue_size_close = 2,
    shtg_min_queue_interval_close = 120, shtg_max_queue_interval_close = 200,

    snp_min_queue_size_far = 1, snp_max_queue_size_far = 1,
    snp_min_queue_interval_far = 850, snp_max_queue_interval_far = 1400,
    snp_min_queue_size_medium = 1, snp_max_queue_size_medium = 1,
    snp_min_queue_interval_medium = 500, snp_max_queue_interval_medium = 850,
    snp_min_queue_size_close = 1, snp_max_queue_size_close = 1,
    snp_min_queue_interval_close = 250, snp_max_queue_interval_close = 420,

    auto_min_queue_size_far = 4, auto_max_queue_size_far = 7,
    auto_min_queue_interval_far = 170, auto_max_queue_interval_far = 300,
    auto_min_queue_size_medium = 5, auto_max_queue_size_medium = 8,
    auto_min_queue_interval_medium = 130, auto_max_queue_interval_medium = 220,
    auto_min_queue_size_close = 6, auto_max_queue_size_close = 10,
    auto_min_queue_interval_close = 90, auto_max_queue_interval_close = 160,

    mchg_min_queue_size_far = 6, mchg_max_queue_size_far = 11,
    mchg_min_queue_interval_far = 150, mchg_max_queue_interval_far = 260,
    mchg_min_queue_size_medium = 8, mchg_max_queue_size_medium = 14,
    mchg_min_queue_interval_medium = 120, mchg_max_queue_interval_medium = 200,
    mchg_min_queue_size_close = 10, mchg_max_queue_size_close = 18,
    mchg_min_queue_interval_close = 90, mchg_max_queue_interval_close = 150,
  }
  for k, exp in pairs(expected_stalker) do
    local got = tonumber(stalker_fq[k])
    assert(got == exp, string.format("m_stalker.ltx [fire_queue_params] %s expected %d, got %s", k, exp, tostring(got)))
  end

  local stalker_base = parse_ltx_section("gamedata/configs/creatures/m_stalker.ltx", "stalker")
  assert(math.abs((tonumber(stalker_base.current_level_going_speed) or 0) - 1.65) < 1e-6,
    "m_stalker.ltx current_level_going_speed must stay 1.65, got " .. tostring(stalker_base.current_level_going_speed))

  local zomb_fq = parse_ltx_section("gamedata/configs/creatures/m_stalker_zombied.ltx", "fire_queue_params_zombied")
  local expected_zomb = {
    snp_min_queue_size_far = 1, snp_max_queue_size_far = 1,
    snp_min_queue_interval_far = 1200, snp_max_queue_interval_far = 2000,
    auto_min_queue_size_far = 3, auto_max_queue_size_far = 6,
    auto_min_queue_interval_far = 300, auto_max_queue_interval_far = 520,
    auto_min_queue_size_medium = 5, auto_max_queue_size_medium = 9,
    auto_min_queue_interval_medium = 240, auto_max_queue_interval_medium = 420,
    auto_min_queue_size_close = 7, auto_max_queue_size_close = 12,
    mchg_min_queue_size_far = 5, mchg_max_queue_size_far = 9,
    mchg_min_queue_interval_far = 260, mchg_max_queue_interval_far = 460,
    mchg_min_queue_size_medium = 7, mchg_max_queue_size_medium = 12,
    mchg_min_queue_interval_medium = 200, mchg_max_queue_interval_medium = 360,
    mchg_min_queue_size_close = 9, mchg_max_queue_size_close = 15,
  }
  for k, exp in pairs(expected_zomb) do
    local got = tonumber(zomb_fq[k])
    assert(got == exp, string.format("m_stalker_zombied.ltx [fire_queue_params_zombied] %s expected %d, got %s", k, exp, tostring(got)))
  end

  local zomb_base = parse_ltx_section("gamedata/configs/creatures/m_stalker_zombied.ltx", "stalker_zombied")
  assert(math.abs((tonumber(zomb_base.going_speed) or 0) - 1.5) < 1e-6,
    "m_stalker_zombied.ltx going_speed must stay 1.5, got " .. tostring(zomb_base.going_speed))
  assert(math.abs((tonumber(zomb_base.current_level_going_speed) or 0) - 0.85) < 1e-6,
    "m_stalker_zombied.ltx current_level_going_speed must stay 0.85, got " .. tostring(zomb_base.current_level_going_speed))
end)

-- ============================================================================
-- 2. gw_squad_tactics: Full-Auto (-1) Exclusion, LMG Precedence & scope_status=1
-- ============================================================================
case("R33_2_tactics_full_auto_exclusion_and_fixed_scope", function()
  local mock_ini_data = {
    wpn_val            = { fire_modes = "1, -1", kind = "w_sniper", weapon_class = "sniper_rifle", scope_status = 2 },
    wpn_val_tac        = { fire_modes = "1, -1", kind = "w_sniper", scope_status = 2 },
    wpn_vintorez       = { fire_modes = "1, -1", kind = "w_sniper", scope_status = 1 },
    wpn_vintorez_isg   = { fire_modes = "1, 2, -1", kind = "w_sniper", scope_status = 2 },
    wpn_vintorez_m1    = { fire_modes = "1, -1", kind = "w_sniper", scope_status = 1 },
    wpn_mk14           = { fire_modes = "1, -1", kind = "w_sniper", scope_status = 2 },
    wpn_g28            = { fire_modes = "1, -1", kind = "w_sniper", scope_status = 2 },
    wpn_g3sg1          = { fire_modes = "1, -1", kind = "w_sniper", scope_status = 1 },
    wpn_amb17_rwap     = { fire_modes = "1, -1", kind = "w_sniper", scope_status = 2 },
    wpn_type63         = { fire_modes = "1, -1", kind = "w_sniper", scope_status = 0 },
    wpn_type63_pu      = { fire_modes = "1, -1", kind = "w_sniper", scope_status = 1 },
    -- Edge case: -10 is NOT -1
    wpn_fake_bolt_neg10 = { fire_modes = "-10, 1", kind = "w_sniper", scope_status = 1 },
    -- True bolt / semi snipers
    wpn_svd            = { fire_modes = "1", kind = "w_sniper", weapon_class = "sniper_rifle", scope_status = 1 },
    wpn_svu            = { fire_modes = "1", kind = "w_sniper", scope_status = 1 },
    wpn_sv98           = { fire_modes = "1", kind = "w_sniper", scope_status = 1 },
    wpn_awm            = { fire_modes = "1", kind = "w_sniper", scope_status = 1 },
    wpn_wa2000         = { fire_modes = "1", kind = "w_sniper", scope_status = 1 },
    wpn_mjolnir        = { fire_modes = "1", kind = "w_sniper", scope_status = 1 },
    wpn_vpo101         = { fire_modes = "1", kind = "w_sniper", scope_status = 2 },
    -- LMGs
    wpn_pkm            = { fire_modes = "-1", kind = "w_rifle", scope_status = 0 },
    wpn_pkp_siber      = { fire_modes = "-1", kind = "w_sniper", scope_status = 0 }, -- even if kind mislabeled, LMG wins
    wpn_m240           = { fire_modes = "-1", kind = "w_rifle", scope_status = 0 },
    wpn_m249           = { fire_modes = "-1", kind = "w_rifle", scope_status = 0 },
    wpn_rpk74          = { fire_modes = "1, -1", kind = "w_rifle", scope_status = 0 },
    wpn_xm250          = { fire_modes = "1, -1", kind = "w_rifle", scope_status = 0 },
  }

  local t_env = make_env({
    clsid = {
      wpn_pm_s = 10, wpn_pm = 11,
      wpn_svd_s = 20, wpn_svd = 21, wpn_svu_s = 22, wpn_vintorez_s = 23, wpn_vintorez = 24,
      wpn_ak74_s = 32, wpn_lr300_s = 33, wpn_val_s = 34,
      wpn_rpg7 = 50, wpn_rpg7_s = 51,
    },
    IsSniper = function(w) return w and w._is_sniper == true end,
    IsStalker = function() return true end,
    IsWounded = function() return false end,
    db = { storage = {}, OnlineStalkers = {} },
    system_ini = function()
      return {
        section_exist = function(_, s) return mock_ini_data[s] ~= nil end,
        line_exist = function(_, s, k) return mock_ini_data[s] ~= nil and mock_ini_data[s][k] ~= nil end,
        r_string_ex = function(_, s, k) return mock_ini_data[s] and mock_ini_data[s][k] or nil end,
        r_float_ex = function(_, s, k) return mock_ini_data[s] and tonumber(mock_ini_data[s][k]) or nil end,
      }
    end,
    ini_file = function() return { r_float_ex = function() return nil end, r_bool_ex = function(_, _, _, d) return d end } end,
  })
  load_script("gamedata/scripts/gw_squad_tactics.script", t_env)
  t_env.configure(t_env.ini_file())

  local function mk_wpn(sec, cid, is_sniper)
    return {
      section = function() return sec or "" end,
      clsid = function() return cid end,
      _is_sniper = is_sniper,
    }
  end

  -- (a) Full-auto BaS/RWAP rifles -> "rifle", is_sniper == false (even with wpn_vintorez / wpn_pm clsid!)
  local full_auto_cases = {
    { "wpn_val", 34 },
    { "wpn_val_tac", 32 },
    { "wpn_vintorez", 23 },      -- sniper_classes[wpn_vintorez_s] overridden by full_auto!
    { "wpn_vintorez_isg", 32 },
    { "wpn_vintorez_m1", 24 },
    { "wpn_mk14", 32 },
    { "wpn_g28", 32 },
    { "wpn_g3sg1", 32 },
    { "wpn_amb17_rwap", 32 },
    { "wpn_type63", 11 },        -- WP_PM clsid must NOT fall through to "pistol"
    { "wpn_type63_pu", 11 },
  }
  for _, c in ipairs(full_auto_cases) do
    local w = mk_wpn(c[1], c[2], true)
    assert(t_env.weapon_kind(w) == "rifle", c[1] .. " must be rifle, got " .. tostring(t_env.weapon_kind(w)))
    assert(t_env.is_sniper(w) == false, c[1] .. " must have is_sniper==false")
  end

  -- (b) Token boundary: -10 must NOT match -1
  local neg10 = mk_wpn("wpn_fake_bolt_neg10", 32)
  assert(t_env.weapon_kind(neg10) == "sniper" and t_env.is_sniper(neg10) == true,
    "fire_modes='-10, 1' must NOT be treated as full-auto -1")

  -- (c) scope_status == 1 fixed_scope_cache fallback in has_scope()
  assert(t_env.has_scope(mk_wpn("wpn_g3sg1", 32)) == true, "wpn_g3sg1 (scope_status=1) must report has_scope==true")
  assert(t_env.has_scope(mk_wpn("wpn_type63_pu", 11)) == true, "wpn_type63_pu (scope_status=1) must report has_scope==true")
  assert(t_env.has_scope(mk_wpn("wpn_type63", 11)) == false, "wpn_type63 (scope_status=0) must report has_scope==false")

  -- (d) True bolt/semi snipers stay "sniper" / is_sniper == true
  for _, sec in ipairs({ "wpn_svd", "wpn_svu", "wpn_sv98", "wpn_awm", "wpn_wa2000", "wpn_mjolnir", "wpn_vpo101" }) do
    local w = mk_wpn(sec, 20)
    assert(t_env.weapon_kind(w) == "sniper" and t_env.is_sniper(w) == true,
      sec .. " must classify as sniper with is_sniper==true")
  end

  -- (e) LMGs take precedence over sniper branches and stay "lmg"
  for _, sec in ipairs({ "wpn_pkm", "wpn_pkp_siber", "wpn_m240", "wpn_m249", "wpn_rpk74", "wpn_xm250" }) do
    local w = mk_wpn(sec, 20) -- even with sniper clsid!
    assert(t_env.weapon_kind(w) == "lmg" and t_env.is_sniper(w) == false,
      sec .. " must classify as lmg with is_sniper==false")
  end

  -- (f) No-system_ini mock: wpn_type63 with WP_PM clsid STILL returns "rifle" (never "pistol")
  t_env.system_ini = nil
  t_env.reset()
  local w_t63_noini = mk_wpn("wpn_type63", 11)
  assert(t_env.weapon_kind(w_t63_noini) == "rifle",
    "wpn_type63 with WP_PM clsid and no system_ini must still classify as rifle, got " .. tostring(t_env.weapon_kind(w_t63_noini)))
end)

-- ============================================================================
-- 3. state_mgr_weapon: eFire (ws==12) Hold, TTL = q_size*110 + q_int, Defensive Full-Auto
-- ============================================================================
case("R33_3_state_mgr_weapon_efire_hold_ttl_and_defensive_full_auto", function()
  local now = 100000
  local wpn_state = 0
  local wpn_id = 501
  local wpn_sec = "wpn_ak74"
  local wpn_cid = 32
  local enemy_z = 40
  local rand_calls = 0
  local roll_seq = {
    { 4, 300 }, -- roll 1: ttl = 4*110 + 300 = 740 -> until_tg = 100740
    { 6, 200 }, -- roll 2: ttl = 6*110 + 200 = 860
    { 5, 0 },   -- roll 3: q_int == 0 fallback 250 -> ttl = 5*110 + 250 = 800
    { 7, 180 }, -- roll 4
  }
  local roll_idx = 0

  local mock_wpn_cfg = {
    wpn_g3sg1       = { fire_modes = "1, -1 ; full auto", kind = "w_sniper" },
    wpn_vintorez    = { fire_modes = "1, -1", kind = "w_sniper" },
    wpn_svd         = { fire_modes = "1", kind = "w_sniper" },
    wpn_rpg7        = { fire_modes = "1", kind = "w_explosive" },
    wpn_rpg7_auto   = { fire_modes = "1, -1", kind = "w_explosive" },
  }
  local fq_tbl = {
    auto_far = { 4, 7, 170, 300 },
    auto_close = { 6, 10, 90, 160 },
    snp_far = { 1, 1, 850, 1400 },
  }

  local force_tactics_kind = nil
  local w_env = make_env({
    time_global = function() return now end,
    clsid = { wpn_vintorez = 24, wpn_svd = 21, wpn_rpg7 = 50 },
    db = { storage = { [701] = {} } },
    gw_squad_tactics = {
      weapon_kind = function() return force_tactics_kind end,
    },
    math = setmetatable({
      random = function(a, b)
        rand_calls = rand_calls + 1
        local pair_i = math.floor((rand_calls - 1) / 2) + 1
        local slot = ((rand_calls - 1) % 2) + 1
        if roll_seq[pair_i] then
          return roll_seq[pair_i][slot]
        end
        return a or 1
      end,
    }, { __index = math }),
    system_ini = function()
      return {
        section_exist = function(_, s) return s == "fire_queue_params" or s == "stalker" or mock_wpn_cfg[s] ~= nil end,
        line_exist = function(_, s, k)
          if s == "stalker" and k == "fire_queue_section" then return true end
          if mock_wpn_cfg[s] and mock_wpn_cfg[s][k] ~= nil then return true end
          return s == "fire_queue_params"
        end,
        r_string_ex = function(_, s, k)
          if s == "stalker" and k == "fire_queue_section" then return "fire_queue_params" end
          if mock_wpn_cfg[s] then return mock_wpn_cfg[s][k] end
          return nil
        end,
        r_u32 = function(_, s, k)
          if s ~= "fire_queue_params" then return 0 end
          local pref, kind_part, band = k:match("^([a-z]+_)([a-z_]+)_(far|medium|close)$")
          local entry = pref and band and fq_tbl[pref .. band] or fq_tbl.auto_far
          if kind_part == "min_queue_size" then return entry[1] end
          if kind_part == "max_queue_size" then return entry[2] end
          if kind_part == "min_queue_interval" then return entry[3] end
          if kind_part == "max_queue_interval" then return entry[4] end
          return 0
        end,
      }
    end,
  })
  load_script("gamedata/scripts/state_mgr_weapon.script", w_env)

  local wpn = {
    id = function() return wpn_id end,
    section = function() return wpn_sec end,
    clsid = function() return wpn_cid end,
    get_state = function() return wpn_state end,
  }
  local enemy = { position = function() return make_vec(0, 0, enemy_z) end }
  local npc = {
    id = function() return 701 end,
    section = function() return "stalker" end,
    position = function() return make_vec(0, 0, 0) end,
    best_weapon = function() return wpn end,
    best_enemy = function() return enemy end,
    aim_time = function() return 0 end,
  }

  -- (a) Initial roll: (4, 300) -> ttl = 4*110 + 300 = 740 -> until_tg = 100740
  local s0, i0 = w_env.get_queue_params(npc, {}, { 8, 150, 0 })
  assert(s0 == 4 and i0 == 300, "initial roll expected (4, 300), got " .. tostring(s0) .. "," .. tostring(i0))
  assert(w_env.db.storage[701]._fq_cache.until_tg == 100740,
    "expected until_tg=100740 (q_size*110 + q_int = 740), got " .. tostring(w_env.db.storage[701]._fq_cache.until_tg))
  local rolls_after_1 = rand_calls

  -- (b) While actively firing (ws == 12), MUST hold cached (4, 300) even PAST until_tg AND across band change!
  wpn_state = 12
  now = 102000 -- well past 100740
  enemy_z = 8  -- changed from far -> close!
  local sf, if_ = w_env.get_queue_params(npc, {}, { 8, 150, 0 })
  assert(sf == 4 and if_ == 300 and rand_calls == rolls_after_1,
    "eFire==12 must hold _fq_cache without mid-burst re-roll even past until_tg/band change")
  assert(w_env.db.storage[701]._fq_cache.firing == true, "cache.firing must be true while ws==12")

  -- (c) Leaving eFire (ws == 0) while tg < until_tg holds cache; once tg >= until_tg re-rolls
  wpn_state = 0
  enemy_z = 40
  now = 100739
  local sh, ih = w_env.get_queue_params(npc, {}, { 8, 150, 0 })
  assert(sh == 4 and ih == 300 and rand_calls == rolls_after_1, "tg=100739 < 100740 must still return cached")
  assert(w_env.db.storage[701]._fq_cache.firing == false, "cache.firing must clear when ws ~= 12")

  now = 100740
  local s1, i1 = w_env.get_queue_params(npc, {}, { 8, 150, 0 })
  assert(s1 == 6 and i1 == 200 and rand_calls > rolls_after_1, "tg=100740 >= until_tg must cleanly re-roll (6, 200)")

  -- (d) q_int == 0 fallback 250 -> ttl = 5*110 + 250 = 800
  wpn_id = 502 -- weapon swap invalidates even if ws == 12
  wpn_state = 12
  now = 101000
  local s2, i2 = w_env.get_queue_params(npc, {}, { 8, 150, 0 })
  assert(s2 == 5 and i2 == 0 and w_env.db.storage[701]._fq_cache.until_tg == 101800,
    "q_int==0 must use 250ms fallback -> ttl=800 (until_tg=101800), got " .. tostring(w_env.db.storage[701]._fq_cache.until_tg))

  -- (e) Defensive full-auto guard in weapon_queue_prefix: "snp_" -> "auto_" when fire_modes has -1
  wpn_state = 0
  now = 105000
  force_tactics_kind = "sniper" -- simulate upstream reporting sniper
  wpn_id = 601; wpn_sec = "wpn_g3sg1"; wpn_cid = 32
  w_env.get_queue_params(npc, {}, { 8, 150, 0 })
  assert(w_env.db.storage[701]._fq_cache.prefix == "auto_",
    "defensive full-auto guard must map full-auto wpn_g3sg1 from snp_ -> auto_, got " .. tostring(w_env.db.storage[701]._fq_cache.prefix))

  -- Also via clsid.wpn_vintorez when tactics returns nil
  force_tactics_kind = nil
  wpn_id = 602; wpn_sec = "wpn_vintorez"; wpn_cid = 24
  w_env.get_queue_params(npc, {}, { 8, 150, 0 })
  assert(w_env.db.storage[701]._fq_cache.prefix == "auto_",
    "clsid.wpn_vintorez with fire_modes=-1 must resolve auto_, got " .. tostring(w_env.db.storage[701]._fq_cache.prefix))

  -- True semi sniper stays "snp_"
  wpn_id = 603; wpn_sec = "wpn_svd"; wpn_cid = 21
  w_env.get_queue_params(npc, {}, { 8, 150, 0 })
  assert(w_env.db.storage[701]._fq_cache.prefix == "snp_",
    "true semi sniper wpn_svd must keep snp_, got " .. tostring(w_env.db.storage[701]._fq_cache.prefix))

  -- RPG / explosive stays "snp_" even if fire_modes had -1
  wpn_id = 604; wpn_sec = "wpn_rpg7"; wpn_cid = 50
  w_env.get_queue_params(npc, {}, { 8, 150, 0 })
  assert(w_env.db.storage[701]._fq_cache.prefix == "snp_",
    "wpn_rpg7 must stay snp_, got " .. tostring(w_env.db.storage[701]._fq_cache.prefix))
end)

-- ============================================================================
-- 4. state_mgr: sniper_fire aim_time=0 at >15m, Check A (0.992/0.055/350ms),
--    Active-Burst ws==12 Hysteresis & Check B Alignment
-- ============================================================================
case("R33_4_state_mgr_sniper_fire_and_check_a_b_hysteresis", function()
  local now = 100000
  local calls = {}
  local wpn_state = 0
  local cur_aim = 500
  local foe_z = 45.0
  local head_dir = make_vec(0, 0.0, 1.0)
  local head_tgt = make_vec(0, 0.0, 1.0)
  local wpn_s = {
    id = function() return 601 end,
    get_state = function() return wpn_state end,
    get_ammo_in_magazine = function() return 20 end,
  }
  local foe_s = {
    id = function() return 702 end,
    alive = function() return true end,
    position = function() return make_vec(0, 0, foe_z) end,
  }
  local npc_s = {
    id = function() return 701 end,
    alive = function() return true end,
    position = function() return make_vec(0, 0, 0) end,
    game_vertex_id = function() return 1 end,
    level_vertex_id = function() return 100 end,
    direction = function() return head_dir end,
    head_orientation = function() return head_dir end,
    head_target_orientation = function() return head_tgt end,
    is_body_turning = function() return false end,
    body_state = function() return 1 end,
    target_body_state = function() return 1 end,
    movement_type = function() return 1 end,
    weapon_unstrapped = function() return true end,
    weapon_strapped = function() return false end,
    best_weapon = function() return wpn_s end,
    active_item = function() return wpn_s end,
    best_enemy = function() return foe_s end,
    special_danger_move = function() return false end,
    aim_time = function(_, _, val)
      if val ~= nil then cur_aim = val end
      return cur_aim
    end,
    set_item = function(_, act, w, q1, q2) calls[#calls + 1] = { act = act, w = w, q1 = q1, q2 = q2 } end,
  }
  local sm_env = make_env({
    time_global = function() return now end,
    object = { idle = 1, fire1 = 2, aim1 = 4 },
    look = { fire_point = 1, danger = 2, path_dir = 3, cur_dir = 4 },
    move = { stand = 1, run = 2, walk = 3, standing = 1, crouch = 0 },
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
    state_lib = {
      states = {
        threat_fire = { weapon = "fire", movement = 1, mental = 1, bodystate = 1, direction = 1 },
        threat_sniper_fire = { weapon = "sniper_fire", movement = 1, mental = 1, bodystate = 1, direction = 1 },
      },
    },
    state_mgr_goap = { properties = { direction = 10 }, operators = { ["end"] = 1, locked = 2 }, goap_graph = function() end },
    state_mgr_weapon = {
      get_weapon = function() return wpn_s end,
      strappable_weapon = function() return true end,
      weapon_locked = function() return false end,
      get_queue_params = function(_, _, ov) return ov[1], ov[2] end,
      get_idle_state = function() return 1 end,
    },
    state_mgr_animation = {}, state_mgr_animstate = {}, state_mgr_bodystate = {},
    state_mgr_direction = { turn = function() end, look_position_type = function() return 0 end },
    state_mgr_mental = {}, state_mgr_movement = {}, state_mgr_smart_cover = {},
    xr_logic = { pick_section_from_condlist = function() end },
    utils = { vector_cmp = function() return false end },
    level = { object_by_id = function(id) return id == 702 and foe_s or nil end },
    IsWeapon = function(w) return w == wpn_s end,
  })
  load_script("gamedata/scripts/state_mgr.script", sm_env)
  local mgr = sm_env.state_manager(npc_s)
  mgr.look_object = 702
  mgr.gw_fire_target_id = 702
  mgr.planner = {
    initialized = function() return true end,
    current_action_id = function() return 1 end,
    evaluator = function() return { evaluate = function() return true end } end,
  }
  local act = sm_env.act_state_mgr_end("end", mgr)
  act.object = npc_s; act.st = mgr

  -- (a) sniper_fire zeroes aim_time at 45 m (> 15 m), saves old_aim_time bound to wpn:id(), passes (1, 900)
  mgr.target_state = "threat_sniper_fire"
  foe_z = 45.0
  head_dir = make_vec(0, 0, 1)
  head_tgt = make_vec(0, 0, 1)
  calls = {}
  act:execute()
  assert(cur_aim == 0, "sniper_fire at 45 m (> 15 m) must zero aim_time(wpn, 0), got " .. tostring(cur_aim))
  assert(sm_env.db.storage[701].old_aim_time == 500 and sm_env.db.storage[701].old_aim_time_wpn_id == 601,
    "sniper_fire must save old_aim_time=500 bound to wpn_id=601")
  assert(#calls == 1 and calls[1].act == sm_env.object.fire1 and calls[1].q1 == 1 and calls[1].q2 == 900,
    "sniper_fire at 45 m must fire with (1, 900)")

  -- (b) Check A >= 15 m relaxed threshold: ht_dot=0.994 (>= 0.992), ht_pitch_err=0.050 (<= 0.055) fires immediately!
  mgr.target_state = "threat_fire"
  foe_z = 40.0
  wpn_state = 0
  mgr._aim_wait_since = nil
  head_dir = make_vec(0.10, 0.050, 0.9937) -- yaw dot ~0.995 >= 0.992, pitch err 0.050 <= 0.055
  head_tgt = make_vec(0.0, 0.0, 1.0)
  calls = {}
  act:execute()
  assert(#calls == 1 and calls[1].act == sm_env.object.fire1,
    "Check A at 40 m with ht_dot>=0.992 & ht_pitch_err=0.050<=0.055 must fire immediately")

  -- (c) Check A timeout 350 ms + Check B alignment (pitch_err = 0.068 > 0.055, <= 0.08)
  mgr._aim_wait_since = nil
  head_dir = make_vec(0.14, 0.068, 0.9878) -- yaw dot ~0.990 (< 0.992, >= 0.985), pitch err 0.068 (> 0.055, <= 0.08)
  calls = {}
  act:execute()
  assert(#calls == 0, "Check A must block initially when ht_dot=0.990<0.992 & ht_pitch=0.068>0.055")
  now = now + 300
  act:execute()
  assert(#calls == 0, "Check A must still block at +300 ms (< 350 ms)")
  now = now + 50 -- exact +350 ms
  act:execute()
  assert(#calls == 1 and calls[1].act == sm_env.object.fire1,
    "Check A + Check B must relax and fire at +350 ms when pitch_err=0.068 <= 0.08")

  -- (d) Active-burst hysteresis (ws == 12): fires immediately without idle abort at ht_dot=0.987, pitch_err=0.075
  wpn_state = 12
  mgr._aim_wait_since = nil
  head_dir = make_vec(0.16, 0.075, 0.9843) -- yaw dot ~0.987 (>= 0.985), pitch err 0.075 (<= 0.08)
  calls = {}
  act:execute()
  assert(#calls == 1 and calls[1].act == sm_env.object.fire1,
    "active-burst ws==12 hysteresis must hold fire1 at ht_dot=0.987 & pitch_err=0.075 without dropping to idle")

  -- (e) CQB preservation: at 3 m (d=9 < 25 -> req_ht_dot=0.96, req_ht_pitch=0.11), ws==12 NEVER tightens CQB
  foe_z = 3.0
  wpn_state = 12
  mgr._aim_wait_since = nil
  head_dir = make_vec(0.24, 0.10, 0.9656) -- yaw dot ~0.970 (>= 0.96), pitch err 0.10 (<= 0.11)
  calls = {}
  act:execute()
  assert(#calls == 1 and calls[1].act == sm_env.object.fire1,
    "active-burst hysteresis must NOT tighten CQB thresholds (3 m, ht_dot=0.97, pitch=0.10)")

  -- (f) Gross pitch error (0.15 > 0.08) at 40 m STILL blocks even while ws == 12
  foe_z = 40.0
  wpn_state = 12
  mgr._aim_wait_since = nil
  head_dir = make_vec(0.0, 0.15, 0.9887)
  calls = {}
  act:execute()
  assert(#calls == 1 and calls[1].act == sm_env.object.idle,
    "gross 0.15 pitch error at 40 m must drop active burst (ws==12) to object.idle, got " .. tostring(calls[1] and calls[1].act))
end)

-- ============================================================================
-- 5. gw_squad_combat FIGHT.finish: Concrete-Walled live_hostile_near & mate_cap
-- ============================================================================
case("R33_5_gw_squad_combat_live_hostile_near_and_mate_cap", function()
  local FIGHT = assert(find_upvalue(M.on_game_start, "FIGHT"), "FIGHT upvalue missing")
  local groups = assert(find_upvalue(M.on_game_start, "groups"), "groups upvalue missing")
  local roles = assert(find_upvalue(M.on_game_start, "roles"), "roles upvalue missing")

  local sq, men = F.squad("r33_fin_sq", 100, 0, 3, 1)
  local esq, foes = F.enemies(100, 36, 2)
  local npc = men[1]
  local victim = foes[1]
  local guard = foes[2]
  victim.lying = true
  victim.health = 0.12
  victim.pos = F.vec(100, 36)

  -- Concrete wall between victim (100, 36) and guard at (100, 60) [24 m from victim]
  F.walls({ { 90, 48, 110, 48, 4 } })
  guard.pos = F.vec(100, 60)
  npc.can_see = false
  guard.can_see = false

  -- (a) live_hostile_near: 18..35 m behind concrete wall (24 m) does NOT block!
  assert(FIGHT.finish.live_hostile_near(npc, sq, victim:position(), 35, victim:id()) == false,
    "hostile 24 m behind concrete wall (18..35 m, no LOS) must NOT block live_hostile_near")

  -- (b) live_hostile_near: <= 18 m (15 m) STILL blocks even behind concrete wall!
  F.walls({ { 90, 43, 110, 43, 4 } })
  guard.pos = F.vec(100, 51) -- 15 m from victim (36 -> 51)
  assert(FIGHT.finish.live_hostile_near(npc, sq, victim:position(), 35, victim:id()) == true,
    "hostile 15 m (<= 18 m) must ALWAYS block live_hostile_near even behind wall")

  -- (c) live_hostile_near: 18..35 m (24 m) with clear LOS DOES block!
  F.walls({})
  guard.pos = F.vec(100, 60) -- 24 m, open sight line
  assert(FIGHT.finish.live_hostile_near(npc, sq, victim:position(), 35, victim:id()) == true,
    "hostile 24 m with clear LOS must block live_hostile_near")

  -- (c2) live_hostile_near via SIMBOARD.squads (member not in db.storage): 24 m behind wall does NOT block, clear LOS blocks!
  local saved_guard_st = db.storage[guard:id()]
  local saved_board_squads = SIMBOARD.squads
  db.storage[guard:id()] = nil
  esq.position = F.vec(100, 60)
  SIMBOARD.squads = { [esq.id] = esq }
  F.walls({ { 90, 48, 110, 48, 4 } })
  assert(FIGHT.finish.live_hostile_near(npc, sq, victim:position(), 35, victim:id()) == false,
    "SIMBOARD.squads hostile 24 m behind concrete wall must NOT block live_hostile_near")
  F.walls({})
  assert(FIGHT.finish.live_hostile_near(npc, sq, victim:position(), 35, victim:id()) == true,
    "SIMBOARD.squads hostile 24 m with clear LOS must block live_hostile_near")
  SIMBOARD.squads = saved_board_squads
  db.storage[guard:id()] = saved_guard_st

  -- (d) mate_cap: inside assault smart (current_action==0, assigned_target_id==smart) -> 45 m
  local sm_id = F.fresh_id()
  local smart = {
    id = sm_id, is_smart = true, owning_faction = "monolith",
    position = F.vec(100, 38), m_game_vertex_id = 1,
    name = function() return "aes_monolit_out" end,
  }
  F.smarts[sm_id] = smart
  sq.current_action = 0
  sq.assigned_target_id = sm_id
  local cap_smart = FIGHT.finish.mate_cap(npc, sq, victim, victim:position(), F.time())
  assert(cap_smart == 45, "mate_cap inside squad's assault smart must be 45, got " .. tostring(cap_smart))
  assert(FIGHT.finish.too_far_from_mates(npc, sq, victim:position(), cap_smart) == false,
    "36 m victim inside assault smart must pass too_far_from_mates with mate_cap=45")

  -- (e) mate_cap: outside smart, cleanup mode (sole surviving wounded enemy or watch role, no live seen) -> 45 m
  sq.current_action = 1
  sq.assigned_target_id = nil
  sq.smart_id = nil
  guard.dead = true -- victim is now sole surviving wounded member of esq
  local cap_cleanup = FIGHT.finish.mate_cap(npc, sq, victim, victim:position(), F.time())
  assert(cap_cleanup == 45, "mate_cap during cleanup (no live standing enemies) must be 45, got " .. tostring(cap_cleanup))

  -- (f) mate_cap: live standing enemy recently seen in groups[sq.id].seen -> stays 25 m!
  guard.dead = false
  groups[sq.id] = { seen = { [guard:id()] = F.time() } }
  local cap_live_seen = FIGHT.finish.mate_cap(npc, sq, victim, victim:position(), F.time())
  assert(cap_live_seen == 25, "mate_cap when live standing enemy is recently seen must stay 25, got " .. tostring(cap_live_seen))

  -- (g) mate_cap: non-home, non-cleanup (no group, no watch role, live standing squadmate in esq) -> 25 m
  groups[sq.id] = nil
  roles[npc:id()] = nil
  local cap_default = FIGHT.finish.mate_cap(npc, sq, victim, victim:position(), F.time())
  assert(cap_default == 25, "mate_cap outside smart with live enemy squadmate must stay 25, got " .. tostring(cap_default))
end)

-- ============================================================================
-- 6. gw_squad_combat FIGHT.finish: Stale wounded_taken Steal, safe_lane/muzzle_clear & 2000ms Backoff
-- ============================================================================
case("R33_6_gw_squad_combat_wounded_taken_steal_and_afar_backoff", function()
  local FIGHT = assert(find_upvalue(M.on_game_start, "FIGHT"), "FIGHT upvalue missing")
  local groups = assert(find_upvalue(M.on_game_start, "groups"), "groups upvalue missing")
  local roles = assert(find_upvalue(M.on_game_start, "roles"), "roles upvalue missing")
  local fighter_squad = assert(find_upvalue(M.on_game_start, "fighter_squad"), "fighter_squad upvalue missing")
  local claims = assert(FIGHT.wounded_claims, "FIGHT.wounded_claims missing")

  local sqA, menA = F.squad("r33_sqA", 200, 0, 2, 1)
  local sqB, menB = F.squad("r33_sqB", 200, -10, 2, 1) -- farther than sqA (dB = 30m, dA = 20m -> dB + steal >= dA)
  local esq, foes = F.enemies(200, 20, 2)
  local victim = foes[1]
  local standing = foes[2]
  victim.lying = true; victim.health = 0.1
  victim.pos = F.vec(200, 20)
  standing.pos = F.vec(200, 60)

  -- (a) Squad A claims victim at t0
  assert(M.wounded_taken(menA[1], victim) == false, "Squad A initial claim must succeed (wounded_taken == false)")
  assert(claims[victim:id()] and claims[victim:id()].squad == sqA.id and claims[victim:id()].since == F.time(),
    "claim must record squad=sqA.id and since=tg")

  -- (b) At t0 + 2000 (not stale, Squad A not engaged): Squad B CANNOT steal
  F.advance(2000)
  assert(M.wounded_taken(menB[1], victim) == true, "Squad B must NOT steal fresh unengaged claim at +2s")

  -- (c) Active finisher protects claim even past >= 10 s!
  local tg_now = F.time()
  fighter_squad[menA[1]:id()] = sqA.id
  roles[menA[1]:id()] = { role = "finish", target_id = victim:id(), expire = tg_now + 20000, finish_squad = sqA.id }
  F.advance(9000) -- total +11s >= 10s, refresh Squad A heartbeat so claim doesn't expire
  claims[victim:id()].at[menA[1]:id()] = F.time()
  assert(M.wounded_taken(menB[1], victim) == true,
    "active finisher in Squad A must protect claim even after >= 10 s")

  -- (d) Remove active finisher -> at >= 10 s without finisher, Squad B STEALS claim!
  roles[menA[1]:id()] = nil
  assert(M.wounded_taken(menB[1], victim) == false,
    "stale claim (>= 10 s with no active finisher) must be stealable by Squad B")
  assert(claims[victim:id()].squad == sqB.id, "Squad B must now own claim")

  -- (e) Engaged-with-standing steal: Squad B is engaged with standing enemy, Squad A is free -> Squad A steals at +2s!
  F.advance(2000)
  claims[victim:id()].at[menB[1]:id()] = F.time()
  groups[sqB.id] = { seen = { [standing:id()] = F.time() } }
  groups[sqA.id] = { seen = {} }
  -- Even if Squad A is farther than Squad B, Squad A steals because Squad B is engaged with standing enemies
  menA[1].pos = F.vec(200, -15) -- 35 m vs Squad B's 30 m
  assert(M.wounded_taken(menA[1], victim) == false,
    "Squad A (not engaged) must steal claim from Squad B (engaged with standing enemy, no finisher)")
  assert(claims[victim:id()].squad == sqA.id, "Squad A must now own stolen claim")

  -- If challenger is ALSO engaged with standing enemy -> must NOT steal before 10 s
  groups[sqA.id] = { seen = { [standing:id()] = F.time() } }
  groups[sqB.id] = { seen = { [standing:id()] = F.time() } }
  F.advance(1000)
  claims[victim:id()].at[menA[1]:id()] = F.time()
  assert(M.wounded_taken(menB[1], victim) == true,
    "engaged challenger must NOT steal engaged holder's fresh claim")

  -- (f) can_shoot_afar checks safe_lane & muzzle_clear, and execute_finish sets 2000 ms retry backoff on live_hostile_near abort
  groups[sqA.id] = nil
  groups[sqB.id] = nil
  local sqC, menC = F.squad("r33_sqC", 300, 0, 2, 1)
  local shooter, blocker = menC[1], menC[2]
  local _, foesC = F.enemies(300, 15, 2)
  local v2, h2 = foesC[1], foesC[2]
  F.callbacks.npc_on_hit_callback(v2, 0.5, nil, shooter, 3)
  v2.lying = true; v2.health = 0.1; v2.enemy = nil
  v2.pos = F.vec(300, 15)
  h2.pos = F.vec(300, 25) -- 10 m (<= 18 m) from v2 -> live_hostile_near == true!
  shooter.pos = F.vec(300, 0)
  blocker.pos = F.vec(300, 6) -- directly in firing lane between shooter (0) and v2 (15) -> safe_lane == false!
  shooter.ammo[1] = 30
  shooter.can_see = true
  Q.downed()[v2:id()] = F.time()
  local shooter_st = db.storage[shooter:id()]

  -- Wall behind v2 (z=20) hides h2 (z=25, 10 m <= 18 m from v2) from shooter's sight so standing_threat is false,
  -- while live_hostile_near is STILL true (<= 18 m always blocks)!
  F.walls({ { 290, 20, 310, 20, 4 } })
  -- Verify tactics.safe_lane is indeed false with blocker in lane
  assert(Q.safe_lane(shooter, v2:position(), F.time(), nil, nil, true) == false,
    "fixture sanity: friendly blocker directly in lane must make tactics.safe_lane == false")
  -- Run FIGHT.finish.update: because safe_lane is false, can_shoot_afar must be false, and live_hostile_near blocks walk -> NO finish role assigned!
  FIGHT.finish.next_npc[shooter:id()] = 0
  assert(FIGHT.finish.update(shooter, shooter_st, F.time(), 45) == false and M.get_role(shooter:id()) ~= "finish",
    "can_shoot_afar must reject shot when tactics.safe_lane is blocked, preventing finish assignment while live_hostile_near")

  -- Also test muzzle_clear rejection in can_shoot_afar: move blocker aside, place 2.5m-tall wall 0.25m in front of shooter's muzzle
  blocker.pos = F.vec(310, 0)
  F.walls({ { 290, 20, 310, 20, 4 }, { 299, 0.25, 301, 0.25, 2.5 } })
  assert(FIGHT.muzzle_clear(shooter:position(), v2:position(), true, 0.35) == false,
    "fixture sanity: wall at 0.25 m must make FIGHT.muzzle_clear == false")
  FIGHT.finish.next_npc[shooter:id()] = 0
  assert(FIGHT.finish.update(shooter, shooter_st, F.time(), 45) == false and M.get_role(shooter:id()) ~= "finish",
    "can_shoot_afar must also reject shot when FIGHT.muzzle_clear is false")

  -- Positive control: remove front wall (keep rear wall hiding h2) -> safe_lane & muzzle_clear both true -> can_shoot_afar succeeds!
  F.walls({ { 290, 20, 310, 20, 4 } })
  FIGHT.finish.next_npc[shooter:id()] = 0
  assert(FIGHT.finish.update(shooter, shooter_st, F.time(), 45) == true and M.get_role(shooter:id()) == "finish",
    "control: with clear safe_lane & muzzle_clear, can_shoot_afar must allow finish assignment")

  -- Now test execute_finish 2000 ms retry backoff when blocker enters lane so shot is blocked and live_hostile_near aborts walk:
  blocker.pos = F.vec(300, 6) -- blocks safe_lane so shot==false, falls through to live_hostile_near walk check
  local tg_bo = F.time()
  local sc = F.scheme(shooter)
  local r_fin = {
    role = "finish", target_id = v2:id(), enemy_pos = v2:position(),
    expire = tg_bo + 15000, finish_until = tg_bo + 15000, finish_squad = sqC.id,
  }
  roles[shooter:id()] = r_fin
  sc.act:execute_finish(shooter, r_fin, tg_bo)
  local fail_until = FIGHT.finish.failed[shooter:id()] and FIGHT.finish.failed[shooter:id()][v2:id()]
  assert(fail_until and fail_until >= tg_bo + 2000,
    "execute_finish live_hostile_near abort must set 2000 ms retry backoff in fin.failed, got " .. tostring(fail_until))
  assert(M.get_role(shooter:id()) ~= "finish", "execute_finish must stop finish role on live_hostile_near abort")
end)

-- ============================================================================
-- 7. xr_help_wounded (Kneel & Cross-Squad 30 m), xr_wounded (0.45) & gw_combat_wounds (old.at)
-- ============================================================================
case("R33_7_help_wounded_kneel_cross_squad_wounded_floor_and_telemetry", function()
  -- (a) xr_help_wounded kneeling hold/abort + 2500 ms retry backoff + cross-squad 30 m objective range
  local hw_tg = 100000
  local hw_hit = false
  local hw_fighting = false
  local hw_marching = true
  local hw_enemy = nil
  local med_state = "idle"
  local helper_sec = "sim_default_csky_5" -- non-medic fighter
  local target_lvl = 1
  local target_pos = make_vec(0, 0, 100) -- 100 m away initially

  local helper = {
    _id = 3001, health = 0.95,
    id = function(s) return s._id end,
    name = function() return "helper_csky" end,
    section = function() return helper_sec end,
    alive = function() return true end,
    position = function() return make_vec(0, 0, 0) end,
    level_vertex_id = function() return 100 end,
    game_vertex_id = function() return 1 end,
    best_enemy = function() return hw_enemy end,
    best_weapon = function() return {} end,
    active_item = function() return {} end,
    relation = function(_, o) return (o and o._enemy) and 2 or 0 end,
    character_community = function() return "csky" end,
    character_rank = function() return 100 end,
    set_character_rank = function() end,
    set_dest_level_vertex_id = function() end,
    set_desired_position = function() end,
    set_desired_direction = function() end,
    set_path_type = function() end,
    accessible = function() return true end,
    animation_count = function() return 1 end,
    see = function() return false end,
  }
  local patient = {
    _id = 3002, _wounded = true,
    id = function(s) return s._id end,
    name = function() return "patient_other_sq" end,
    alive = function() return true end,
    position = function() return make_vec(0, 0, 16.0) end, -- 16 m (> 10 m march cap, <= 18 m combat cap & <= 30 m full range)
    level_vertex_id = function() return 102 end,
    game_vertex_id = function() return 1 end,
    best_enemy = function() return nil end,
    is_talking = function() return false end,
    relation = function() return 0 end,
    character_community = function() return "csky" end,
  }
  local function mk_mate(mid, xoff)
    return {
      _id = mid, health = 1.0,
      id = function(s) return s._id end,
      name = function() return "cover_mate_" .. mid end,
      alive = function() return true end,
      position = function() return make_vec(xoff, 0, 0) end,
      relation = function() return 0 end,
      best_enemy = function() return nil end,
      active_item = function() return {} end,
    }
  end
  local cover_m1, cover_m2, cover_m3 = mk_mate(3003, 2), mk_mate(3004, -2), mk_mate(3005, 4)
  local helper_sq = {
    id = 8001, assigned_target_id = 9001, m_game_vertex_id = 1,
    squad_members = function()
      local list = { { id = 3001 }, { id = 3003 }, { id = 3004 }, { id = 3005 } }
      local i = 0
      return function() i = i + 1; return list[i] end
    end,
  }
  local patient_sq = { id = 8002, m_game_vertex_id = 1 }
  local target_smart = { id = 9001, m_game_vertex_id = 2, position = target_pos }

  local hw_env = make_env({
    time_global = function() return hw_tg end,
    IsStalker = function() return true end,
    IsWounded = function(o) return o and o._wounded == true end,
    IsWeapon = function() return true end,
    game_object = { enemy = 2, friend = 0 },
    move = { standing = 1, walk = 1, run = 2 },
    anim = { danger = 1, free = 0 },
    look = { fire_point = 1 },
    character_community = function() return "csky" end,
    alife = function() return { create = function() return { id = 9999 } end } end,
    alife_object = function(id)
      if id == 3002 then return { id = 3002 } end
      if id == 9001 then target_smart.position = target_pos; return target_smart end
      return nil
    end,
    alife_release = function() end,
    game_graph = function()
      return {
        valid_vertex_id = function() return true end,
        vertex = function(_, gv)
          return { level_id = function() return gv == 1 and 1 or target_lvl end }
        end,
      }
    end,
    xr_sound = { set_sound_play = function() end },
    xr_wounded = { unlock_medkit = function() end, eat_medkit = function() end },
    state_mgr = {
      get_state = function() return med_state end,
      set_state = function(_, s) med_state = s end,
    },
    gw_squad_combat = {
      recently_hit = function() return hw_hit end,
      on_ladder_now = function() return nil end,
      combat_active = function() return false end,
      fighting_now = function() return hw_fighting end,
      squad_fighting = function() return false end,
      transit_march_active = function() return hw_marching end,
    },
    utils = {
      load_var = function() return nil end,
      save_var = function() end,
      vector_copy_by_val = function(v) return make_vec(v.x, v.y, v.z) end,
      send_to_nearest_accessible_vertex = function(_, v) return v end,
      level_vertex_position = function() return make_vec(0, 0, 16.0) end,
    },
    level = { vertex_id = function() return 102 end, vertex_in_direction = function() return 102 end },
    db = {
      storage = {
        [3001] = { object = helper, help_wounded = {} },
        [3002] = { object = patient, wounded = {} },
        [3003] = { object = cover_m1, help_wounded = {} },
        [3004] = { object = cover_m2, help_wounded = {} },
        [3005] = { object = cover_m3, help_wounded = {} },
      },
      OnlineStalkers = { 3001, 3002, 3003, 3004, 3005 },
      actor = { position = function() return make_vec(999, 0, 999) end, alive = function() return true end },
    },
    get_object_squad = function(o)
      if o == helper then return helper_sq end
      if o == patient then return patient_sq end
      return nil
    end,
    alun_utils = { debug_write = function() end, collect_sections = function() return {} end },
    ini_file = function() return { r_bool_ex = function(_, _, _, d) return d end, r_float_ex = function() return nil end, r_string_ex = function() return nil end } end,
    game_relations = { is_factions_enemies = function() return false end },
  })
  load_script("gamedata/scripts/xr_help_wounded.script", hw_env)

  -- Test cross-squad 30 m objective range via real consider_wounded_candidate upvalue!
  local consider = assert(find_upvalue(hw_env.evaluator_wounded_exist.find_valid_target, "consider_wounded_candidate"),
    "consider_wounded_candidate upvalue missing")
  local st_hw = hw_env.db.storage[3001].help_wounded
  local eva = hw_env.evaluator_wounded_exist("ev_hw", st_hw, helper)
  eva.object = helper

  -- (a1) Marching far from objective (100 m), not fighting -> 20 m cross-squad rejected (10 m cap)
  st_hw.nearest_dist, st_hw.nearest_id = nil, nil
  hw_fighting = false; target_pos = make_vec(0, 0, 100); target_lvl = 1
  consider(eva, helper, 3002)
  assert(st_hw.nearest_id == nil, "open-road march 100 m from objective must still cap cross-squad help at 10 m")

  -- (a2) fighting_now == true -> 20 m cross-squad ALLOWED (30 m range)
  st_hw.nearest_dist, st_hw.nearest_id = nil, nil
  hw_fighting = true
  consider(eva, helper, 3002)
  assert(st_hw.nearest_id == 3002, "cross-squad help at 20 m must be allowed when fighting_now==true")

  -- (a3) Within 45 m (30 m) of same-level assigned_target_id -> 25 m cross-squad ALLOWED (full 30 m range)
  patient.position = function() return make_vec(0, 0, 25.0) end
  hw_env.utils.level_vertex_position = function() return make_vec(0, 0, 25.0) end
  st_hw.nearest_dist, st_hw.nearest_id = nil, nil
  hw_fighting = false; target_pos = make_vec(0, 0, 30); target_lvl = 1
  consider(eva, helper, 3002)
  assert(st_hw.nearest_id == 3002, "cross-squad help at 25 m (<= 30 m) must be allowed within 45 m of same-level assigned_target_id")

  -- (a4) Within 45 m coords but DIFFERENT level_id -> REJECTED
  st_hw.nearest_dist, st_hw.nearest_id = nil, nil
  target_lvl = 2
  consider(eva, helper, 3002)
  assert(st_hw.nearest_id == nil, "cross-level assigned_target_id must NOT unlock 30 m cross-squad range")
  hw_env.utils.level_vertex_position = function() return make_vec(0, 0, 1.0) end

  -- (b) Kneeling abort rules: move patient right next to helper (1.0 m)
  patient.position = function() return make_vec(0, 0, 1.0) end
  st_hw.selected_id = 3002; st_hw.vertex_id = 102; st_hw.combat_retry_at = nil
  local act_hw = hw_env.action_help_wounded(helper, "hw", st_hw)
  act_hw.object = helper; act_hw.a = st_hw
  act_hw:execute()
  assert(st_hw.healing_id == 3002, "helper must start kneeling treatment")

  -- 0.95 HP scratch hit + no <12 m seeing enemy -> HOLDS
  helper.health = 0.95; hw_hit = true; hw_enemy = nil
  act_hw:execute()
  assert(st_hw.healing_id == 3002, "0.95 HP scratch hit must NOT abort kneeling treatment")

  -- Enemy at 14 m (>= 12 m) seeing helper at 0.95 HP (no hit) -> HOLDS
  hw_hit = false
  hw_enemy = { _enemy = true, alive = function() return true end, position = function() return make_vec(0, 0, 14.0) end, see = function() return true end }
  act_hw:execute()
  assert(st_hw.healing_id == 3002, "14 m (>= 12 m) seeing enemy must NOT abort kneeling treatment at 0.95 HP")

  -- Enemy at 10 m (< 12 m) NOT seeing helper -> HOLDS
  hw_enemy = { _enemy = true, alive = function() return true end, position = function() return make_vec(0, 0, 10.0) end, see = function() return false end }
  act_hw:execute()
  assert(st_hw.healing_id == 3002, "10 m enemy NOT seeing helper must NOT abort kneeling treatment")

  -- Enemy at 10 m (< 12 m) SEEING helper -> ABORTS + sets non-medic retry backoff 2500 ms!
  hw_enemy = { _enemy = true, alive = function() return true end, position = function() return make_vec(0, 0, 10.0) end, see = function() return true end }
  act_hw:execute()
  assert(st_hw.healing_id == nil and st_hw.selected_id == nil, "< 12 m enemy seeing helper must abort kneeling")
  assert(st_hw.combat_retry_at == hw_tg + 2500,
    "non-medic interrupt retry backoff must be 2500 ms, got " .. tostring(st_hw.combat_retry_at and (st_hw.combat_retry_at - hw_tg)))

  -- Restart kneel, then < 0.50 HP + recent hit -> ABORTS with 2500 ms retry
  hw_enemy = { _enemy = true, alive = function() return true end, position = function() return make_vec(0, 0, 30.0) end, see = function() return false end }
  hw_hit = false; helper.health = 0.95
  st_hw.selected_id = 3002; st_hw.vertex_id = 102; st_hw.combat_retry_at = nil; med_state = "idle"
  hw_tg = hw_tg + 5000
  act_hw:execute()
  assert(st_hw.healing_id == 3002, "re-entered kneeling treatment")
  helper.health = 0.45; hw_hit = true
  act_hw:execute()
  assert(st_hw.healing_id == nil and st_hw.combat_retry_at == hw_tg + 2500,
    "< 0.50 HP + recent hit must abort kneeling with 2500 ms retry backoff")

  -- (c) xr_wounded.script: 0.45 no-medkit self-heal floor
  local w_hp = nil
  local w_env = make_env({
    time_global = function() return 100000 end,
    db = { actor = { id = function() return 0 end }, storage = { [6101] = {} } },
    utils = { load_var = function() return nil end, save_var = function() end },
    xr_sound = { set_sound_play = function() end },
    alife_object = function(id) return { id = id } end,
    alife_release = function() end,
    ini_file = function() return { r_bool_ex = function(_, _, _, d) return d end, r_float_ex = function() return nil end, r_string_ex = function() return nil end } end,
    xr_logic = { assign_storage_and_bind = function() return {} end, pick_section_from_condlist = function() return "nil" end },
    state_mgr = { get_state = function() return "wounded" end, set_state = function() end },
    gw_squad_combat = { combat_active = function() return false end },
  })
  load_script("gamedata/scripts/xr_wounded.script", w_env)
  local w_npc = {
    _id = 6101, health = 0.12, psy_health = 1.0, bleeding = 0,
    id = function(s) return s._id end, name = function() return "w_self" end,
    alive = function() return true end, object = function() return nil end,
    set_health_ex = function(_, v) w_hp = v end,
  }
  local w_mgr = w_env.Cwound_manager(w_npc, { hp_state = {}, hp_state_see = {}, psy_state = {}, hp_victim = {}, hp_cover = {}, hp_fight = {} })
  w_mgr.can_use_medkit = true
  w_mgr:eat_medkit()
  assert(w_hp and math.abs(w_hp - 0.45) < 1e-6, "xr_wounded no-medkit self-heal floor must be 0.45, got " .. tostring(w_hp))

  -- (d) gw_combat_wounds.script: old.at preservation across "low HP" <-> "wounded scheme"
  local logs = {}
  local is_wounded_flag = false
  local crit_flag = false
  local cw_env = make_env({
    printf = function(fmt, ...) logs[#logs + 1] = string.format(fmt, ...) end,
    time_global = function() return 1000 end, -- the debug lines carry the time
    xr_wounded = { is_wounded = function() return is_wounded_flag end },
  })
  load_script("gamedata/scripts/gw_combat_wounds.script", cw_env)
  cw_env.configure(0, 30, true)
  local obs_npc = {
    _id = 4001, health = 0.25,
    id = function(s) return s._id end,
    name = function() return "csky_530219" end,
    alive = function() return true end,
    critically_wounded = function() return crit_flag end,
  }
  -- Forward: low HP (t=10000) -> wounded scheme (t=32000) -> ended (t=51000) => 41000 ms
  cw_env.sample(obs_npc, 10000)
  obs_npc.health = 0.31; is_wounded_flag = true
  cw_env.sample(obs_npc, 32000)
  obs_npc.health = 1.0; is_wounded_flag = false
  cw_env.sample(obs_npc, 51000)
  assert(logs[#logs]:find("ended after 41000 ms", 1, true),
    "low HP -> wounded scheme must preserve old.at (expected 41000 ms), got: " .. tostring(logs[#logs]))

  -- Reverse: wounded scheme (t=60000) -> low HP (t=70000) -> ended (t=85000) => 25000 ms
  obs_npc.health = 0.35; is_wounded_flag = true
  cw_env.sample(obs_npc, 60000)
  obs_npc.health = 0.25; is_wounded_flag = false
  cw_env.sample(obs_npc, 70000)
  obs_npc.health = 1.0
  cw_env.sample(obs_npc, 85000)
  assert(logs[#logs]:find("ended after 25000 ms", 1, true),
    "wounded scheme -> low HP must preserve old.at (expected 25000 ms), got: " .. tostring(logs[#logs]))

  -- Critical animation transition resets timer (only low HP <-> wounded scheme preserves old.at)
  obs_npc.health = 0.50; crit_flag = true
  cw_env.sample(obs_npc, 90000)
  obs_npc.health = 0.20; crit_flag = false
  cw_env.sample(obs_npc, 95000)
  obs_npc.health = 1.0
  cw_env.sample(obs_npc, 100000)
  assert(logs[#logs]:find("ended after 5000 ms", 1, true),
    "critical animation -> low HP must reset timer (expected 5000 ms), got: " .. tostring(logs[#logs]))
end)

-- ============================================================================
-- 8. Static Invariants on ALL 9 R33 Modified Files + Untouched Config Guards
-- ============================================================================
case("R33_8_static_invariants_all_9_files_and_untouched_guards", function()
  local files = {
    { path = "gamedata/configs/creatures/m_stalker.ltx", is_script = false },
    { path = "gamedata/configs/creatures/m_stalker_zombied.ltx", is_script = false },
    { path = "gamedata/scripts/gw_squad_tactics.script", is_script = true },
    { path = "gamedata/scripts/state_mgr_weapon.script", is_script = true },
    { path = "gamedata/scripts/state_mgr.script", is_script = true },
    { path = "gamedata/scripts/gw_squad_combat.script", is_script = true, exact_col0 = 181 },
    { path = "gamedata/scripts/xr_help_wounded.script", is_script = true },
    { path = "gamedata/scripts/xr_wounded.script", is_script = true },
    { path = "gamedata/scripts/gw_combat_wounds.script", is_script = true },
  }

  for _, item in ipairs(files) do
    local raw = read_all(item.path)
    local stripped = raw:gsub("\r\n", "")
    assert(not stripped:find("\n", 1, true), item.path .. " contains bare LF")
    assert(not stripped:find("\r", 1, true), item.path .. " contains bare CR")

    if item.is_script then
      local fn, err = loadfile(item.path)
      assert(fn, item.path .. " syntax check failed: " .. tostring(err))
      local col0 = 0
      for line in (raw .. "\r\n"):gmatch("(.-)\r\n") do
        if line:match("^local%s") then col0 = col0 + 1 end
      end
      assert(col0 + 2 < 198, item.path .. " OpenXRay +2 top-level locals >= 198: " .. tostring(col0 + 2))
      if item.exact_col0 then
        assert(col0 == item.exact_col0,
          item.path .. " col0 expected " .. item.exact_col0 .. ", got " .. tostring(col0))
      end
    end
  end

  local sc_cfg = parse_ltx_section("gamedata/configs/ai_tweaks/gw_squad_combat.ltx", "settings")
  assert(sc_cfg.debug == "true", "gw_squad_combat.ltx debug must remain true, got " .. tostring(sc_cfg.debug))
end)

print(string.format("ALL R33 FIRE TEMPO & WOUNDED TESTS PASSED (%d/%d)", passed, passed))

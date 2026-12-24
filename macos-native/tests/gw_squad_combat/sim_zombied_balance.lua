-- Zombied Balance & Combat Simulation Suite (2026-12-07).
-- Reads live workspace .ltx and .script configs and runs three coupled verification layers:
--   0. Live config audit & exact CoP SBoneProtections EHP scorecard
--   1. Online multi-seed ballistic & tactical arena (7 scenarios x 100 seeds + A/B standoff/fallback comparison)
--   2. Real production gw_squad_combat.script + sim_dynamics.lua (GW_COMBAT_FIXTURE) integration checks (L2_T1..L2_T6)
--   3. Real production offline A-Life simulation (sim_tables + sim_offline_control + sim_combat_manager + gw_zombied)
--
-- Usage:
--   SIM_SMART_COVER=1 /opt/homebrew/bin/luajit macos-native/tests/gw_squad_combat/sim_zombied_balance.lua \
--     gamedata/scripts/gw_squad_combat.script gamedata/configs/ai_tweaks/gw_squad_combat.ltx gamedata/scripts
-- Or simply:
--   SIM_SMART_COVER=1 /opt/homebrew/bin/luajit macos-native/tests/gw_squad_combat/sim_zombied_balance.lua

assert(os.getenv("SIM_SMART_COVER") == "1", "requires SIM_SMART_COVER=1")

arg = arg or {}
if not arg[1] then arg[1] = "gamedata/scripts/gw_squad_combat.script" end
if not arg[2] then arg[2] = "gamedata/configs/ai_tweaks/gw_squad_combat.ltx" end
if not arg[3] then arg[3] = "gamedata/scripts" end

local base_dir = (arg[0] and arg[0]:match("^(.*/)")) or "macos-native/tests/gw_squad_combat/"
local scripts_dir = arg[3]:gsub("/$", "") .. "/"
local configs_dir = scripts_dir:gsub("scripts/$", "configs/")

--==================================================================================================
-- SECTION 0: LIVE LTX / SCRIPT PARSER & EXACT ENGINE EHP SCORECARD
--==================================================================================================

local function trim(s)
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function read_all(path)
  local f = assert(io.open(path, "rb"), "cannot open file: " .. path)
  local s = f:read("*a")
  f:close()
  return s
end

local function parse_ltx(path)
  local txt = read_all(path)
  local secs = {}
  local cur = nil
  for line in txt:gmatch("[^\r\n]+") do
    local clean = trim(line:gsub(";.*$", ""))
    if clean ~= "" then
      local hdr, inherit = clean:match("^%[([^%]]+)%]%s*:?%s*(.*)$")
      if hdr then
        cur = trim(hdr)
        local rec = secs[cur] or { parents = {}, keys = {} }
        if inherit and inherit ~= "" then
          for p in inherit:gmatch("[^,]+") do
            local pt = trim(p)
            if pt ~= "" then rec.parents[#rec.parents + 1] = pt end
          end
        end
        secs[cur] = rec
      elseif cur then
        local k, v = clean:match("^([^=%s]+)%s*=%s*(.-)%s*$")
        if k then
          secs[cur].keys[k] = trim(v)
        end
      end
    end
  end
  return secs
end

local function ltx_get(ltx, sec, key, seen)
  local rec = ltx[sec]
  if not rec then return nil end
  if rec.keys[key] ~= nil then return rec.keys[key] end
  seen = seen or {}
  if seen[sec] then return nil end
  seen[sec] = true
  for _, p in ipairs(rec.parents) do
    local v = ltx_get(ltx, p, key, seen)
    if v ~= nil then return v end
  end
  return nil
end

local function ltx_num(ltx, sec, key, def)
  local v = ltx_get(ltx, sec, key)
  return tonumber(v) or def
end

local function ltx_bool(ltx, sec, key, def)
  local v = ltx_get(ltx, sec, key)
  if v == "true" or v == "1" or v == "on" then return true end
  if v == "false" or v == "0" or v == "off" then return false end
  return def
end

local function parse_bone_pair(ltx, sec, bone)
  local v = ltx_get(ltx, sec, bone)
  if not v then return 1.0, 0.0 end
  local a, b = v:match("^%s*([%-%d%.]+)%s*,%s*([%-%d%.]+)")
  return tonumber(a) or 1.0, tonumber(b) or 0.0
end

local fe_ltx = parse_ltx(configs_dir .. "faction_editor_config.ltx")
local dmg_ltx = parse_ltx(configs_dir .. "creatures/damages.ltx")
local zmb_ltx = parse_ltx(configs_dir .. "creatures/m_stalker_zombied.ltx")
local stk_ltx = parse_ltx(configs_dir .. "creatures/m_stalker.ltx")
local sc_ltx = parse_ltx(arg[2])

local gz_src = read_all(scripts_dir .. "gw_zombied.script")
local cw_src = read_all(scripts_dir .. "gw_combat_wounds.script")
local xw_src = read_all(scripts_dir .. "xr_wounded.script")

local function script_num(src, name, def)
  local v = src:match(name .. "%s*=%s*([%-%d%.]+)")
  return tonumber(v) or def
end

local LIVE = {
  -- gw_zombied
  ONLINE_RAISE_CHANCE   = script_num(gz_src, "ONLINE_RAISE_CHANCE", 75),
  OFFLINE_RAISE_CHANCE  = script_num(gz_src, "OFFLINE_RAISE_CHANCE", 25),
  PSI_AURA_RADIUS       = script_num(gz_src, "PSI_AURA_RADIUS", 8),
  MIN_RAISE_DELAY_MS    = script_num(gz_src, "MIN_RAISE_DELAY_MS", 3000),
  MAX_RAISE_DELAY_MS    = script_num(gz_src, "MAX_RAISE_DELAY_MS", 7000),
  DORMANT_CORPSE_TTL_MS = script_num(gz_src, "DORMANT_CORPSE_TTL_MS", 210000),
  DORMANT_SCAN_INTERVAL_MS = script_num(gz_src, "DORMANT_SCAN_INTERVAL_MS", 500),
  WAVE_STAGGER_STEP_MS  = script_num(gz_src, "WAVE_STAGGER_STEP_MS", 1500),
  WAVE_STAGGER_MAX_MS   = script_num(gz_src, "WAVE_STAGGER_MAX_MS", 4500),
  MIN_TURN_MS           = script_num(gz_src, "MIN_TURN_MS", 4500),
  MAX_TURN_MS           = script_num(gz_src, "MAX_TURN_MS", 7000),
  STANDUP_MS            = script_num(gz_src, "STANDUP_MS", 2400),
  RISING_FIRST_PULSE_MS = script_num(gz_src, "RISING_FIRST_PULSE_MS", 2200),
  RISING_HP             = script_num(gz_src, "RISING_HP", 0.38),
  STANDUP_HP            = script_num(gz_src, "STANDUP_HP", 0.56),
  RISEN_HP              = script_num(gz_src, "RISEN_HP", 0.72),
  LIVING_SEE_DIST       = script_num(gz_src, "LIVING_SEE_DIST", 17),
  MAX_ZOMBIED_SQUAD_SIZE= script_num(gz_src, "MAX_ZOMBIED_SQUAD_SIZE", 8),
  OFFLINE_MAX_ZOMBIED_SQUAD_SIZE = script_num(gz_src, "OFFLINE_MAX_ZOMBIED_SQUAD_SIZE", 6),
  MAX_RAISED_PER_LEVEL  = script_num(gz_src, "MAX_RAISED_PER_LEVEL", 22),
  -- gw_combat_wounds
  SW_CHANCE             = tonumber(cw_src:match("return%s+true,%s*(%d+),%s*%d+,%s*true")) or 35,
  -- xr_wounded
  SW_DELAY_MIN_MS       = tonumber((xw_src:match("__zomb_rise_at%s*=.-math%.random%((%d+),%s*%d+%)"))) or 8000,
  SW_DELAY_MAX_MS       = tonumber((xw_src:match("__zomb_rise_at%s*=.-math%.random%(%d+,%s*(%d+)%)"))) or 12000,
  SW_RISE_HP            = tonumber(xw_src:match("set_health_ex%(math%.max%(npc%.health%s*or%s*0,%s*([%d%.]+)%)%)")) or 0.38,
  -- m_stalker_zombied / m_stalker
  ZOMB_REGEN_V          = ltx_num(zmb_ltx, "stalker_zombied_condition", "health_restore_v", 0.0008),
  STK_REGEN_V           = ltx_num(stk_ltx, "stalker_condition", "health_restore_v", 0.00003),
  ZOMB_SPEED_FWD        = ltx_num(zmb_ltx, "stalker_zombied_movement_speeds", "danger_stand_walk_forward", 1.35),
  STK_SPEED_RUN         = ltx_num(stk_ltx, "stalker_movement_speeds", "danger_stand_run_forward", 3.6),
  ZOMB_DISP_WALK        = ltx_num(zmb_ltx, "stalker_zombied", "disp_walk_stand", 7.2),
  ZOMB_DISP_STAND       = ltx_num(zmb_ltx, "stalker_zombied", "disp_stand_stand", 5.2),
  ZOMB_SCOPE_K          = ltx_num(zmb_ltx, "stalker_zombied", "disp_scope_k", 1.0),
  STK_DISP_WALK         = ltx_num(stk_ltx, "stalker", "disp_walk_stand", 3.5),
  STK_DISP_STAND        = ltx_num(stk_ltx, "stalker", "disp_stand_stand", 2.5),
  STK_SCOPE_K           = ltx_num(stk_ltx, "stalker", "disp_scope_k", 0.65),
  ZOMB_Q_MED_MIN        = ltx_num(zmb_ltx, "fire_queue_params_zombied", "auto_min_queue_size_medium", 5),
  ZOMB_Q_MED_MAX        = ltx_num(zmb_ltx, "fire_queue_params_zombied", "auto_max_queue_size_medium", 9),
  ZOMB_Q_MED_IV_MIN     = ltx_num(zmb_ltx, "fire_queue_params_zombied", "auto_min_queue_interval_medium", 600),
  ZOMB_Q_MED_IV_MAX     = ltx_num(zmb_ltx, "fire_queue_params_zombied", "auto_max_queue_interval_medium", 980),
  STK_Q_MED_MIN         = ltx_num(stk_ltx, "fire_queue_params", "auto_min_queue_size_medium", 3),
  STK_Q_MED_MAX         = ltx_num(stk_ltx, "fire_queue_params", "auto_max_queue_size_medium", 6),
  STK_Q_MED_IV_MIN      = ltx_num(stk_ltx, "fire_queue_params", "auto_min_queue_interval_medium", 200),
  STK_Q_MED_IV_MAX      = ltx_num(stk_ltx, "fire_queue_params", "auto_max_queue_interval_medium", 600),
  -- gw_squad_combat.ltx zombied spacing
  KEEP_DISTANCE         = ltx_bool(sc_ltx, "gw_squad_combat", "zombied_keep_distance", true),
  STANDOFF_RIFLE        = ltx_num(sc_ltx, "gw_squad_combat", "zombied_standoff_rifle", 26),
  STANDOFF_CLOSE        = ltx_num(sc_ltx, "gw_squad_combat", "zombied_standoff_close", 15),
  FALLBACK_RIFLE        = ltx_num(sc_ltx, "gw_squad_combat", "zombied_fallback_rifle", 16),
  FALLBACK_CLOSE        = ltx_num(sc_ltx, "gw_squad_combat", "zombied_fallback_close", 11),
  FALLBACK_MIN          = ltx_num(sc_ltx, "gw_squad_combat", "zombied_fallback_min", 7.5),
  FALLBACK_STEP         = ltx_num(sc_ltx, "gw_squad_combat", "zombied_fallback_step", 11),
  FALLBACK_CD           = ltx_num(sc_ltx, "gw_squad_combat", "zombied_fallback_cd", 12000) / 1000,
  FALLBACK_HOLD         = ltx_num(sc_ltx, "gw_squad_combat", "zombied_fallback_hold", 3200) / 1000,
  RISING_FINISH_DIST    = ltx_num(sc_ltx, "gw_squad_combat", "zombied_rising_finish_dist", 17),
}

local function fe_power(faction)
  return ltx_num(fe_ltx, faction, "power", 10), ltx_num(fe_ltx, faction, "power_leader", 20)
end

local function fe_fwi(faction, rank)
  if rank == "leader" then
    return ltx_num(fe_ltx, faction, "fire_wound_immunity_leader", 0.14)
  end
  return ltx_num(fe_ltx, faction .. "_" .. rank, "fire_wound_immunity", 0.5)
end

local function dmg_profile(sec)
  local hit_frac = ltx_num(dmg_ltx, sec, "hit_fraction_npc", 0.5)
  local t_scale, t_armor = parse_bone_pair(dmg_ltx, sec, "bip01_spine")
  local h_scale, h_armor = parse_bone_pair(dmg_ltx, sec, "bip01_head")
  local l_scale, l_armor = parse_bone_pair(dmg_ltx, sec, "bip01_l_thigh")
  return {
    sec = sec,
    hit_frac = hit_frac,
    torso = { scale = t_scale, armor = t_armor },
    head  = { scale = h_scale, armor = h_armor },
    limb  = { scale = l_scale, armor = l_armor },
  }
end

-- Exact CoP / OpenXRay SBoneProtections::getBoneArmor bullet penetration formula:
--   if bone_armor ~= 0:
--     ap_k = (ap > bone_armor) and max(hit_frac, (ap - bone_armor) / ap) or hit_frac
--   else:
--     ap_k = 1.0
--   health_loss = raw_hit * ap_k * bone_scale * fire_wound_immunity
local function calc_hit_damage(raw_hit, ap, bone_scale, bone_armor, hit_frac, fwi)
  local ap_k = 1.0
  if math.abs(bone_armor) > 1e-6 then
    if ap > bone_armor then
      ap_k = math.max(hit_frac, (ap - bone_armor) / ap)
    else
      ap_k = hit_frac
    end
  end
  return raw_hit * ap_k * bone_scale * fwi
end

print(string.rep("=", 96))
print("ЗОМБИ-СИМУЛЯЦИЯ GLOBAL WAR (живые .ltx и .script)")
print(string.format(
  "Конфиг: power zombied=%d (leader=%d), online_raise=%d%%, offline_raise=%d%%, cap=%d, psi=%dm",
  select(1, fe_power("zombied")), select(2, fe_power("zombied")),
  LIVE.ONLINE_RAISE_CHANCE, LIVE.OFFLINE_RAISE_CHANCE, LIVE.MAX_ZOMBIED_SQUAD_SIZE, LIVE.PSI_AURA_RADIUS))
print(string.format(
  "Второе дыхание: %d%% (задержка %.1f-%.1fс, HP=%.2f) | Дистанцирование: keep_dist=%s (standoff=%dm, fb=%dm, min=%.1fm, step=%dm, cd=%.0fs)",
  LIVE.SW_CHANCE, LIVE.SW_DELAY_MIN_MS / 1000, LIVE.SW_DELAY_MAX_MS / 1000, LIVE.SW_RISE_HP,
  tostring(LIVE.KEEP_DISTANCE), LIVE.STANDOFF_RIFLE, LIVE.FALLBACK_RIFLE, LIVE.FALLBACK_MIN, LIVE.FALLBACK_STEP, LIVE.FALLBACK_CD))
print(string.rep("-", 96))
print(string.format("%-18s | %-6s | %-8s | %-9s | %-8s | %-9s | %-8s",
  "Тир / Фракция", "FWI", "Торс(КПД)", "Гол(КПД)", "Выстр/т", "Выстр/г", "Торс EHP"))
print(string.rep("-", 96))

local REF_HIT, REF_AP = 0.52, 0.45 -- типовой 5.45x39 AK-74 FMJ
local tier_specs = {
  { label = "Zombied Novice",   fac = "zombied", rank = "novice",      dmg = "stalker_zombied_1" },
  { label = "Stalker Novice",   fac = "stalker", rank = "novice",      dmg = "stalker_neutral_1" },
  { label = "Zombied Exp",      fac = "zombied", rank = "experienced", dmg = "stalker_zombied_2" },
  { label = "Stalker Exp",      fac = "stalker", rank = "experienced", dmg = "stalker_neutral_2" },
  { label = "Zombied Veteran",  fac = "zombied", rank = "veteran",     dmg = "stalker_zombied_3" },
  { label = "Stalker Veteran",  fac = "stalker", rank = "veteran",     dmg = "stalker_neutral_3" },
  { label = "Zombied Master",   fac = "zombied", rank = "master",      dmg = "stalker_zombied_4" },
  { label = "Stalker Master",   fac = "stalker", rank = "master",      dmg = "stalker_neutral_4" },
  { label = "Zombied Legend",   fac = "zombied", rank = "legend",      dmg = "stalker_zombied_4" },
  { label = "Living Exo (M4)",  fac = "monolith",rank = "legend",      dmg = "stalker_monolith_4" },
}

local tier_ehp = {}
for _, ts in ipairs(tier_specs) do
  local fwi = fe_fwi(ts.fac, ts.rank)
  local dp = dmg_profile(ts.dmg)
  local tdmg = calc_hit_damage(REF_HIT, REF_AP, dp.torso.scale, dp.torso.armor, dp.hit_frac, fwi)
  local hdmg = calc_hit_damage(REF_HIT, REF_AP, dp.head.scale, dp.head.armor, dp.hit_frac, fwi)
  local ehp = 1.0 / math.max(tdmg, 1e-4)
  tier_ehp[ts.label] = ehp
  print(string.format("%-18s | %.3f  | %5.2f/%4.2f| %5.2f/%4.2f| %7.1f | %8.1f | %7.2f",
    ts.label, fwi, dp.torso.armor, dp.hit_frac, dp.head.armor, dp.hit_frac,
    1.0 / math.max(tdmg, 1e-4), 1.0 / math.max(hdmg, 1e-4), ehp))
end

local function check_ehp_ratio(a, b, lo, hi)
  local r = tier_ehp[a] / tier_ehp[b]
  assert(r >= lo and r <= hi, string.format("EHP ratio %s/%s = %.2f outside [%.2f, %.2f]", a, b, r, lo, hi))
  return r
end
print(string.format("Соотношение торсового EHP (AK-74): Nov=%.2fx, Exp=%.2fx, Vet=%.2fx, Mas=%.2fx, Leg/Exo=%.2fx",
  check_ehp_ratio("Zombied Novice", "Stalker Novice", 1.3, 2.5),
  check_ehp_ratio("Zombied Exp", "Stalker Exp", 1.3, 2.5),
  check_ehp_ratio("Zombied Veteran", "Stalker Veteran", 1.3, 2.5),
  check_ehp_ratio("Zombied Master", "Stalker Master", 1.3, 2.5),
  check_ehp_ratio("Zombied Legend", "Living Exo (M4)", 0.5, 1.3)))

--==================================================================================================
-- LAYER 1: ONLINE MULTI-SEED BALLISTIC & TACTICAL ARENA (Monte-Carlo)
--==================================================================================================

local function make_rng(seed)
  local state = (seed % 2147483647)
  if state <= 0 then state = 1 end
  return function(a, b)
    state = (state * 48271) % 2147483647
    local u = state / 2147483647
    if not a then return u end
    if not b then return 1 + math.floor(u * a) end
    return a + math.floor(u * (b - a + 1))
  end
end

local WEAPONS = {
  ak74u    = { name = "AK-74u",   kind = "rifle",   hit = 0.45, ap = 0.36, mag = 30, rpm = 650, eff = 38, scoped = false },
  mp5      = { name = "MP5",      kind = "smg",     hit = 0.41, ap = 0.25, mag = 30, rpm = 750, eff = 30, scoped = false },
  toz34    = { name = "TOZ-34",   kind = "shotgun", hit = 0.68, ap = 0.22, mag = 2,  rpm = 120, eff = 22, scoped = false },
  ak74     = { name = "AK-74",    kind = "rifle",   hit = 0.52, ap = 0.45, mag = 30, rpm = 600, eff = 48, scoped = false },
  ak74_scp = { name = "AK-74+опт",kind = "rifle",   hit = 0.52, ap = 0.45, mag = 30, rpm = 600, eff = 55, scoped = true  },
  val      = { name = "AS Val",   kind = "rifle",   hit = 0.59, ap = 0.62, mag = 20, rpm = 750, eff = 52, scoped = true  },
  abakan   = { name = "AN-94",    kind = "rifle",   hit = 0.55, ap = 0.52, mag = 30, rpm = 600, eff = 55, scoped = true  },
}

local function make_unit(id, team, faction, rank, dmg_sec, wpn, x, z, is_exo)
  local is_z = (faction == "zombied")
  local fwi = fe_fwi(faction, rank)
  return {
    id = id,
    team = team,
    faction = faction,
    rank = rank,
    is_zombied = is_z,
    is_exo = is_exo == true,
    fwi = fwi,
    dmg = dmg_profile(dmg_sec),
    wpn = wpn,
    x = x,
    z = z,
    home_x = x,
    home_z = z,
    health = 1.0,
    alive = true,
    wounded = false,   -- Second Wind down on ground
    sw_done = false,
    sw_rise_at = nil,
    rising_stage = nil, -- nil | "ground" | "standup" (post-mortem rising)
    rising_done_at = nil,
    standup_at = nil,
    ammo = wpn.mag,
    reload_until = 0,
    next_burst_at = 0,
    burst_left = 0,
    next_shot_at = 0,
    peek_phase_at = 0,
    peeking = true,
    fb_until = 0,
    fb_cd_until = 0,
    fb_dir_x = 0,
    fb_dir_z = 0,
    in_cover = false,
    worn = false,
  }
end

local function dist2d(ax, az, bx, bz)
  local dx, dz = ax - bx, az - bz
  return math.sqrt(dx * dx + dz * dz)
end

local function unit_dispersion_rad(u, moving, in_cover)
  local base_deg
  if u.is_zombied then
    base_deg = moving and LIVE.ZOMB_DISP_WALK or LIVE.ZOMB_DISP_STAND
    -- gm_armament strips scopes from zombied, and disp_scope_k=1.0 anyway
    if u.worn then base_deg = base_deg * 1.12 end
  else
    base_deg = moving and LIVE.STK_DISP_WALK or LIVE.STK_DISP_STAND
    if in_cover then base_deg = base_deg * 0.85 end
    if u.wpn.scoped then base_deg = base_deg * LIVE.STK_SCOPE_K end
  end
  return math.rad(base_deg)
end

local function burst_params(u, d)
  if u.is_zombied then
    if d <= 15 then
      return 7, 12, 0.38, 0.65
    elseif d <= 30 then
      return LIVE.ZOMB_Q_MED_MIN, LIVE.ZOMB_Q_MED_MAX, LIVE.ZOMB_Q_MED_IV_MIN / 1000, LIVE.ZOMB_Q_MED_IV_MAX / 1000
    else
      return 3, 6, 0.85, 1.35
    end
  else
    if d <= 15 then
      return 4, 8, 0.30, 0.50
    elseif d <= 30 then
      return LIVE.STK_Q_MED_MIN, LIVE.STK_Q_MED_MAX, LIVE.STK_Q_MED_IV_MIN / 1000, LIVE.STK_Q_MED_IV_MAX / 1000
    else
      return 3, 5, 0.40, 0.90
    end
  end
end

local function run_arena_trial(scn, keep_distance, seed)
  local rng = make_rng(seed)
  local dt = 0.25
  local max_t = 180.0
  local units = {}
  local dormant = {} -- post-proximity triggered corpses incubating to Stage 2
  local unrolled_corpses = {} -- dormant battlefield corpses awaiting living zombied proximity
  local next_dormant_scan_t = 0
  local next_id = 100
  local stats = {
    headshots_by_z = 0, shots_hit_by_z = 0,
    headshots_by_s = 0, shots_hit_by_s = 0,
    sw_triggers = 0, sw_finished = 0, sw_rose = 0,
    raise_queued = 0, raise_finished = 0, raise_rose = 0,
    fallbacks = 0, min_dist = 999,
  }

  scn.setup(units, function(...)
    next_id = next_id + 1
    return next_id
  end, rng)

  local z_squad_size = 0
  local total_raised_level = 0
  for _, u in ipairs(units) do
    if u.team == "zombied" then z_squad_size = z_squad_size + 1 end
    u.next_burst_at = (rng() * 0.6)
    u.peek_phase_at = (rng() * 1.4)
  end

  local t = 0
  local winner = nil
  while t < max_t do
    t = t + dt

    -- Periodic proximity scan of unrolled non-headshot corpses (matches gw_zombied.scan_dormant_corpses)
    if #unrolled_corpses > 0 and t >= next_dormant_scan_t then
      next_dormant_scan_t = t + LIVE.DORMANT_SCAN_INTERVAL_MS / 1000
      local wave_idx = 0
      for i = #unrolled_corpses, 1, -1 do
        local c = unrolled_corpses[i]
        if t > c.expire_at then
          table.remove(unrolled_corpses, i)
        elseif z_squad_size > 0 and z_squad_size < LIVE.MAX_ZOMBIED_SQUAD_SIZE
            and total_raised_level < LIVE.MAX_RAISED_PER_LEVEL then
          local near_z = false
          for _, zc in ipairs(units) do
            if zc.alive and zc.is_zombied and not zc.wounded
                and dist2d(zc.x, zc.z, c.x, c.z) <= LIVE.PSI_AURA_RADIUS then
              near_z = true
              break
            end
          end
          if near_z then
            table.remove(unrolled_corpses, i) -- one-time roll per corpse
            if rng(1, 100) <= LIVE.ONLINE_RAISE_CHANCE then
              wave_idx = wave_idx + 1
              local stagger = math.min((wave_idx - 1) * LIVE.WAVE_STAGGER_STEP_MS, LIVE.WAVE_STAGGER_MAX_MS) / 1000
              stats.raise_queued = stats.raise_queued + 1
              dormant[#dormant + 1] = {
                x = c.x, z = c.z, rank = c.rank, dmg_sec = c.dmg_sec, wpn = c.wpn,
                rise_at = t + (LIVE.MIN_RAISE_DELAY_MS + rng() * (LIVE.MAX_RAISE_DELAY_MS - LIVE.MIN_RAISE_DELAY_MS)) / 1000 + stagger,
              }
            end
          end
        end
      end
    end

    -- Update triggered corpses -> Stage 2 rising on ground
    for i = #dormant, 1, -1 do
      local c = dormant[i]
      if t >= c.rise_at then
        table.remove(dormant, i)
        if z_squad_size > 0 and z_squad_size < LIVE.MAX_ZOMBIED_SQUAD_SIZE and total_raised_level < LIVE.MAX_RAISED_PER_LEVEL then
          next_id = next_id + 1
          z_squad_size = z_squad_size + 1
          total_raised_level = total_raised_level + 1
          local zu = make_unit(next_id, "zombied", "zombied", c.rank, c.dmg_sec, c.wpn, c.x, c.z, false)
          zu.health = LIVE.RISING_HP
          zu.wounded = true
          zu.sw_done = true
          zu.worn = true
          zu.rising_stage = "ground"
          local turn_dur = (LIVE.MIN_TURN_MS + rng() * (LIVE.MAX_TURN_MS - LIVE.MIN_TURN_MS)) / 1000
          zu.standup_at = t + turn_dur
          zu.rising_done_at = zu.standup_at + LIVE.STANDUP_MS / 1000
          zu.next_burst_at = zu.rising_done_at + 0.3
          units[#units + 1] = zu
        end
      end
    end

    -- Progress rising / Second Wind states & passive regeneration
    for _, u in ipairs(units) do
      if u.alive then
        if u.rising_stage == "ground" and t >= u.standup_at then
          u.rising_stage = "standup"
          u.health = math.max(u.health, LIVE.STANDUP_HP)
        elseif u.rising_stage == "standup" and t >= u.rising_done_at then
          u.rising_stage = nil
          u.wounded = false
          u.health = math.max(u.health, LIVE.RISEN_HP)
          stats.raise_rose = stats.raise_rose + 1
        elseif not u.rising_stage and u.wounded and u.sw_rise_at and t >= u.sw_rise_at then
          u.wounded = false
          u.sw_done = true
          u.sw_rise_at = nil
          u.health = math.max(u.health, LIVE.SW_RISE_HP)
          stats.sw_rose = stats.sw_rose + 1
        end
        if not u.wounded then
          local rv = u.is_zombied and LIVE.ZOMB_REGEN_V or LIVE.STK_REGEN_V
          u.health = math.min(1.0, u.health + rv * dt)
          if not u.is_zombied and t >= u.peek_phase_at then
            u.peeking = not u.peeking
            u.peek_phase_at = t + (u.peeking and (0.9 + rng() * 0.6) or (0.8 + rng() * 0.8))
          end
        end
      end
    end

    -- Count active fighters per side
    local z_active, s_active, z_down = 0, 0, 0
    for _, u in ipairs(units) do
      if u.alive then
        if u.team == "zombied" then
          if u.wounded then z_down = z_down + 1 else z_active = z_active + 1 end
        else
          s_active = s_active + 1
        end
      end
    end

    if s_active == 0 then
      winner = "zombied"
      break
    end
    if z_active == 0 and z_down == 0 and #dormant == 0 then
      winner = "stalker"
      break
    end

    -- Helper: find nearest standing / downed enemies
    local active_fallbacks = 0
    for _, u in ipairs(units) do
      if u.alive and u.team == "stalker" and t < u.fb_until then
        active_fallbacks = active_fallbacks + 1
      end
    end
    local max_fb = math.max(1, math.floor(math.max(1, s_active) / 2))

    -- Movement & combat decision per unit
    for _, u in ipairs(units) do
      if u.alive and not u.wounded then
        local nearest_opp, nearest_d = nil, 1e9
        local nearest_down, down_d = nil, 1e9
        local z_threats = {}
        for _, v in ipairs(units) do
          if v.alive and v.team ~= u.team then
            local d = dist2d(u.x, u.z, v.x, v.z)
            if v.wounded then
              if d < down_d then nearest_down, down_d = v, d end
            else
              if d < nearest_d then nearest_opp, nearest_d = v, d end
              if u.team == "stalker" then
                z_threats[#z_threats + 1] = v
                if d < stats.min_dist then stats.min_dist = d end
              end
            end
          end
        end

        local moving = false
        if u.is_zombied then
          -- Zombied walk relentlessly toward living enemy
          if nearest_opp and nearest_d > 1.8 then
            local spd = (u.burst_left > 0) and (LIVE.ZOMB_SPEED_FWD * 0.72) or LIVE.ZOMB_SPEED_FWD
            local ux, uz = (nearest_opp.x - u.x) / nearest_d, (nearest_opp.z - u.z) / nearest_d
            u.x = u.x + ux * spd * dt
            u.z = u.z + uz * spd * dt
            moving = true
          end
          u.in_cover = false
        else
          -- Living stalker with optional keep_distance + bounded fallback
          local stand_dist = (u.wpn.kind == "smg" or u.wpn.kind == "shotgun") and LIVE.STANDOFF_CLOSE or LIVE.STANDOFF_RIFLE
          local fb_dist    = (u.wpn.kind == "smg" or u.wpn.kind == "shotgun") and LIVE.FALLBACK_CLOSE or LIVE.FALLBACK_RIFLE
          if t < u.fb_until then
            local nx = u.x + u.fb_dir_x * 3.4 * dt
            local nz = u.z + u.fb_dir_z * 3.4 * dt
            if scn.walkable(nx, nz) then
              u.x, u.z = nx, nz
              moving = true
              u.in_cover = false
            else
              u.fb_until = t
            end
          elseif keep_distance and nearest_opp and nearest_d <= fb_dist and nearest_d >= LIVE.FALLBACK_MIN
              and t >= u.fb_cd_until and active_fallbacks < max_fb then
            -- Match gw_squad_combat.script find_spot: candidate must move away from ALL nearby zombied threats
            local ax, az = (u.x - nearest_opp.x) / nearest_d, (u.z - nearest_opp.z) / nearest_d
            local tx = u.x + ax * LIVE.FALLBACK_STEP
            local tz = u.z + az * LIVE.FALLBACK_STEP
            local min_z_req = math.max(nearest_d + 4.0, LIVE.FALLBACK_MIN + 3.5)
            local spot_safe = scn.walkable(tx, tz) and (not scn.leash or dist2d(tx, tz, u.home_x, u.home_z) <= scn.leash)
            if spot_safe then
              for _, zt in ipairs(z_threats) do
                if dist2d(tx, tz, zt.x, zt.z) < min_z_req then
                  spot_safe = false
                  break
                end
              end
            end
            if spot_safe then
              local travel_t = math.min(LIVE.FALLBACK_HOLD, math.max(1.5, LIVE.FALLBACK_STEP / 3.6))
              u.fb_dir_x, u.fb_dir_z = ax, az
              u.fb_until = t + travel_t
              u.fb_cd_until = t + LIVE.FALLBACK_CD
              active_fallbacks = active_fallbacks + 1
              stats.fallbacks = stats.fallbacks + 1
              moving = true
              u.in_cover = false
            end
          elseif nearest_opp then
            local target_line = keep_distance and stand_dist or 16.0
            if nearest_d > target_line then
              local ux, uz = (nearest_opp.x - u.x) / nearest_d, (nearest_opp.z - u.z) / nearest_d
              local nx, nz = u.x + ux * 3.1 * dt, u.z + uz * 3.1 * dt
              if scn.walkable(nx, nz) and (not scn.leash or dist2d(nx, nz, u.home_x, u.home_z) <= scn.leash) then
                u.x, u.z = nx, nz
                moving = true
                u.in_cover = false
              else
                u.in_cover = (rng() < (scn.cover_p or 0.35))
              end
            else
              u.in_cover = (rng() < (scn.cover_p or 0.55))
            end
          elseif nearest_down and down_d > 5.0 then
            local ux, uz = (nearest_down.x - u.x) / down_d, (nearest_down.z - u.z) / down_d
            local nx, nz = u.x + ux * 3.0 * dt, u.z + uz * 3.0 * dt
            if scn.walkable(nx, nz) then u.x, u.z = nx, nz; moving = true end
          end
        end

        -- Target selection: match gw_squad_tactics.target (finish downed/rising <=17m only when no active threat <=26m)
        local target, target_d = nearest_opp, nearest_d
        if not u.is_zombied and nearest_down and down_d <= LIVE.RISING_FINISH_DIST then
          if (not nearest_opp) or nearest_d > 26.0 then
            target, target_d = nearest_down, down_d
          end
        end

        -- Shooting (suppressed while bounding away in tactical fallback, or while ducked in cover)
        local exposed_to_fire = u.is_zombied or (not u.in_cover) or u.peeking
        if target and exposed_to_fire and (u.is_zombied or t >= u.fb_until) and target_d <= u.wpn.eff * 1.15 then
          if t >= u.reload_until then
            if u.ammo <= 0 then
              u.ammo = u.wpn.mag
              u.reload_until = t + (u.is_zombied and 3.4 or 2.5)
              u.burst_left = 0
            else
              if u.burst_left <= 0 and t >= u.next_burst_at then
                local bmin, bmax, ivmin, ivmax = burst_params(u, target_d)
                u.burst_left = math.min(u.ammo, rng(bmin, bmax))
                u.next_burst_at = t + u.burst_left * (60 / u.wpn.rpm) + ivmin + rng() * (ivmax - ivmin)
              end
              -- Fire shots fitting in this dt tick
              local spb = 60 / u.wpn.rpm
              local max_shots = math.max(1, math.floor(dt / spb))
              while u.burst_left > 0 and u.ammo > 0 and max_shots > 0 and target.alive do
                u.burst_left = u.burst_left - 1
                u.ammo = u.ammo - 1
                max_shots = max_shots - 1
                local disp = unit_dispersion_rad(u, moving, u.in_cover)
                local spread_r = math.max(0.24, target_d * math.tan(disp))
                local tgt_hiding = (not target.is_zombied) and target.in_cover and (not target.peeking)
                local t_radius = target.wounded and 0.28 or (tgt_hiding and 0.14 or (target.in_cover and 0.24 or 0.38))
                -- Uniform AI ballistic envelope so .ltx dispersion, scopes, queues & cover determine the spread
                local p_hit = math.min(0.42, math.max(0.015, (t_radius / spread_r) * 0.24))
                if target_d > u.wpn.eff then
                  p_hit = p_hit * 0.45
                end
                if rng() < p_hit then
                  -- Bone zone probability
                  local p_head = u.is_zombied and 0.06 or (target.wounded and 0.28 or 0.16)
                  local rzone = rng()
                  local zone = (rzone < p_head) and "head" or ((rzone < p_head + 0.62) and "torso" or "limb")
                  local bspec = target.dmg[zone]
                  local dmg = calc_hit_damage(u.wpn.hit, u.wpn.ap, bspec.scale, bspec.armor, target.dmg.hit_frac, target.fwi)
                  if u.team == "zombied" then
                    stats.shots_hit_by_z = stats.shots_hit_by_z + 1
                    if zone == "head" then stats.headshots_by_z = stats.headshots_by_z + 1 end
                  else
                    stats.shots_hit_by_s = stats.shots_hit_by_s + 1
                    if zone == "head" then stats.headshots_by_s = stats.headshots_by_s + 1 end
                  end

                  local prev_hp = target.health
                  local rem = prev_hp - dmg
                  if rem <= 0 then
                    -- Second Wind check (living zombied, non-headshot, not yet sw_done)
                    if target.is_zombied and not target.wounded and not target.sw_done and zone ~= "head"
                        and rng(1, 100) <= LIVE.SW_CHANCE then
                      target.wounded = true
                      target.health = rng(14, 24) / 100
                      target.sw_rise_at = t + (LIVE.SW_DELAY_MIN_MS + rng() * (LIVE.SW_DELAY_MAX_MS - LIVE.SW_DELAY_MIN_MS)) / 1000
                      stats.sw_triggers = stats.sw_triggers + 1
                    else
                      if target.wounded then
                        if target.rising_stage then stats.raise_finished = stats.raise_finished + 1
                        else stats.sw_finished = stats.sw_finished + 1 end
                      end
                      target.alive = false
                      target.wounded = false
                      target.health = 0
                      if target.team == "zombied" then z_squad_size = z_squad_size - 1 end
                      -- Proximity-driven post-mortem corpse raising (living stalker dies, non-headshot):
                      -- ONLY roll immediately if a living non-wounded zombied is already within PSI_AURA_RADIUS
                      -- and squad has room; otherwise track unrolled corpse until zombies actually reach it.
                      if not target.is_zombied and zone ~= "head" then
                        local near_psi = false
                        for _, zc in ipairs(units) do
                          if zc.alive and zc.is_zombied and not zc.wounded
                              and dist2d(zc.x, zc.z, target.x, target.z) <= LIVE.PSI_AURA_RADIUS then
                            near_psi = true
                            break
                          end
                        end
                        if near_psi and z_squad_size > 0 and z_squad_size < LIVE.MAX_ZOMBIED_SQUAD_SIZE
                            and total_raised_level < LIVE.MAX_RAISED_PER_LEVEL then
                          if rng(1, 100) <= LIVE.ONLINE_RAISE_CHANCE then
                            stats.raise_queued = stats.raise_queued + 1
                            dormant[#dormant + 1] = {
                              x = target.x, z = target.z, rank = target.rank, dmg_sec = target.dmg.sec, wpn = target.wpn,
                              rise_at = t + (LIVE.MIN_RAISE_DELAY_MS + rng() * (LIVE.MAX_RAISE_DELAY_MS - LIVE.MIN_RAISE_DELAY_MS)) / 1000,
                            }
                          end
                        elseif total_raised_level < LIVE.MAX_RAISED_PER_LEVEL then
                          unrolled_corpses[#unrolled_corpses + 1] = {
                            x = target.x, z = target.z, rank = target.rank, dmg_sec = target.dmg.sec, wpn = target.wpn,
                            expire_at = t + LIVE.DORMANT_CORPSE_TTL_MS / 1000,
                          }
                        end
                      end
                    end
                  else
                    target.health = rem
                  end
                end
              end
            end
          end
        end
      end
    end
  end

  local z_surv, s_surv = 0, 0
  for _, u in ipairs(units) do
    if u.alive then
      if u.team == "zombied" then z_surv = z_surv + 1 else s_surv = s_surv + 1 end
    end
  end
  if not winner then winner = (z_surv >= s_surv) and "zombied" or "stalker" end
  return {
    winner = winner,
    dur = t,
    z_surv = z_surv,
    s_surv = s_surv,
    stats = stats,
  }
end

local ARENA_SCENARIOS = {
  {
    name = "S1_1v1_novice_open",
    leash = nil,
    cover_p = 0.15,
    walkable = function(x, z) return x >= -80 and x <= 80 and z >= -80 and z <= 80 end,
    setup = function(units, uid)
      local zw = { WEAPONS.ak74u, WEAPONS.toz34, WEAPONS.mp5, WEAPONS.ak74u }
      local sw = { WEAPONS.ak74u, WEAPONS.mp5, WEAPONS.ak74u, WEAPONS.toz34 }
      for i = 1, 4 do
        units[#units + 1] = make_unit(uid(), "zombied", "zombied", "novice", "stalker_zombied_1", zw[i], (i - 2.5) * 4, 24)
        units[#units + 1] = make_unit(uid(), "stalker", "stalker", "novice", "stalker_neutral_1", sw[i], (i - 2.5) * 4, 0)
      end
    end,
  },
  {
    name = "S2_1v1_veteran_open",
    leash = nil,
    cover_p = 0.45,
    walkable = function(x, z) return x >= -90 and x <= 90 and z >= -90 and z <= 90 end,
    setup = function(units, uid)
      for i = 1, 4 do
        units[#units + 1] = make_unit(uid(), "zombied", "zombied", "veteran", "stalker_zombied_3", WEAPONS.ak74, (i - 2.5) * 4.5, 32)
        units[#units + 1] = make_unit(uid(), "stalker", "stalker", "veteran", "stalker_neutral_3", WEAPONS.ak74_scp, (i - 2.5) * 4.5, 0)
      end
    end,
  },
  {
    name = "S3_1v1_legend_vs_exo",
    leash = nil,
    cover_p = 0.45,
    walkable = function(x, z) return x >= -90 and x <= 90 and z >= -90 and z <= 90 end,
    setup = function(units, uid)
      for i = 1, 4 do
        units[#units + 1] = make_unit(uid(), "zombied", "zombied", "legend", "stalker_zombied_4", WEAPONS.abakan, (i - 2.5) * 4.5, 34)
        local dmg_s = (i == 1) and "stalker_monolith_4" or "stalker_neutral_4"
        units[#units + 1] = make_unit(uid(), "stalker", "stalker", "legend", dmg_s, WEAPONS.val, (i - 2.5) * 4.5, 0, i == 1)
      end
    end,
  },
  {
    name = "S4_base_defense_1v2",
    leash = 32,
    cover_p = 0.60,
    walkable = function(x, z) return x >= -70 and x <= 70 and z >= -32 and z <= 70 end,
    setup = function(units, uid)
      for i = 1, 8 do
        units[#units + 1] = make_unit(uid(), "zombied", "zombied", "experienced", "stalker_zombied_2", WEAPONS.ak74, (i - 4.5) * 3.5, 25)
      end
      for i = 1, 4 do
        units[#units + 1] = make_unit(uid(), "stalker", "stalker", "experienced", "stalker_neutral_2", WEAPONS.ak74, (i - 2.5) * 4.0, 0)
      end
    end,
  },
  {
    name = "S5_pincer_surround",
    leash = 28,
    cover_p = 0.45,
    walkable = function(x, z) return x >= -60 and x <= 60 and z >= -45 and z <= 45 end,
    setup = function(units, uid)
      for i = 1, 4 do
        units[#units + 1] = make_unit(uid(), "zombied", "zombied", "experienced", "stalker_zombied_2", WEAPONS.ak74, (i - 2.5) * 4, 20)
        units[#units + 1] = make_unit(uid(), "zombied", "zombied", "experienced", "stalker_zombied_2", WEAPONS.ak74, (i - 2.5) * 4, -20)
        units[#units + 1] = make_unit(uid(), "stalker", "stalker", "experienced", "stalker_neutral_2", WEAPONS.ak74, (i - 2.5) * 3.5, 0)
      end
    end,
  },
  {
    name = "S6_cqb_courtyard_1v1",
    leash = 18,
    cover_p = 0.40,
    walkable = function(x, z) return x >= -16 and x <= 16 and z >= -4 and z <= 28 end,
    setup = function(units, uid)
      for i = 1, 4 do
        units[#units + 1] = make_unit(uid(), "zombied", "zombied", "experienced", "stalker_zombied_2", (i % 2 == 0) and WEAPONS.toz34 or WEAPONS.ak74, (i - 2.5) * 3, 15)
        units[#units + 1] = make_unit(uid(), "stalker", "stalker", "experienced", "stalker_neutral_2", (i % 2 == 0) and WEAPONS.toz34 or WEAPONS.ak74, (i - 2.5) * 3, 0)
      end
    end,
  },
  {
    name = "S7_csky_novice_5v4",
    leash = nil,
    cover_p = 0.35,
    walkable = function(x, z) return x >= -80 and x <= 80 and z >= -80 and z <= 80 end,
    setup = function(units, uid)
      for i = 1, 4 do
        units[#units + 1] = make_unit(uid(), "zombied", "zombied", "novice", "stalker_zombied_1", WEAPONS.ak74u, (i - 2.5) * 4, 28)
      end
      for i = 1, 5 do
        units[#units + 1] = make_unit(uid(), "stalker", "csky", "novice", "stalker_nebo_1", WEAPONS.ak74u, (i - 3.0) * 3.5, 0)
      end
    end,
  },
}

local SEEDS = 100
local function run_batch(scn, keep_distance)
  local acc = {
    z_wins = 0, dur = 0, z_surv = 0, s_surv = 0,
    hs_z = 0, hit_z = 0, hs_s = 0, hit_s = 0,
    sw_trig = 0, sw_fin = 0, sw_rose = 0,
    rq = 0, rf = 0, rr = 0, fb = 0, min_d = 0,
  }
  for s = 1, SEEDS do
    local r = run_arena_trial(scn, keep_distance, 91000 + s * 17)
    if r.winner == "zombied" then acc.z_wins = acc.z_wins + 1 end
    acc.dur = acc.dur + r.dur
    acc.z_surv = acc.z_surv + r.z_surv
    acc.s_surv = acc.s_surv + r.s_surv
    acc.hs_z = acc.hs_z + r.stats.headshots_by_z
    acc.hit_z = acc.hit_z + r.stats.shots_hit_by_z
    acc.hs_s = acc.hs_s + r.stats.headshots_by_s
    acc.hit_s = acc.hit_s + r.stats.shots_hit_by_s
    acc.sw_trig = acc.sw_trig + r.stats.sw_triggers
    acc.sw_fin = acc.sw_fin + r.stats.sw_finished
    acc.sw_rose = acc.sw_rose + r.stats.sw_rose
    acc.rq = acc.rq + r.stats.raise_queued
    acc.rf = acc.rf + r.stats.raise_finished
    acc.rr = acc.rr + r.stats.raise_rose
    acc.fb = acc.fb + r.stats.fallbacks
    acc.min_d = acc.min_d + (r.stats.min_dist < 900 and r.stats.min_dist or 0)
  end
  return {
    win_pct = 100 * acc.z_wins / SEEDS,
    dur = acc.dur / SEEDS,
    z_surv = acc.z_surv / SEEDS,
    s_surv = acc.s_surv / SEEDS,
    hs_s_pct = acc.hit_s > 0 and (100 * acc.hs_s / acc.hit_s) or 0,
    sw_trig = acc.sw_trig / SEEDS,
    sw_fin = acc.sw_fin / SEEDS,
    sw_rose = acc.sw_rose / SEEDS,
    rq = acc.rq / SEEDS,
    rf = acc.rf / SEEDS,
    rr = acc.rr / SEEDS,
    fb = acc.fb / SEEDS,
    min_d = acc.min_d / SEEDS,
  }
end

print("\n" .. string.rep("=", 112))
print(string.format("СЛОЙ 1: ОНЛАЙН-АРЕНА (%d прогонов/сценарий, живые статы, keep_distance = true)", SEEDS))
print(string.rep("-", 112))
print(string.format("%-22s | %7s | %6s | %9s | %5s | %11s | %11s | %5s | %6s",
  "Сценарий", "ПобЗ %", "Время", "Выж З/С", "HS_S%", "SW(т/д/в)", "Под(о/д/в)", "Отх", "MinD"))
print(string.rep("-", 112))

local res_on, res_off = {}, {}
for _, scn in ipairs(ARENA_SCENARIOS) do
  local on = run_batch(scn, true)
  local off = run_batch(scn, false)
  res_on[scn.name], res_off[scn.name] = on, off
  print(string.format("%-22s | %6.1f%% | %5.1fs | %4.2f/%4.2f | %4.1f%% | %.2f/%.2f/%.2f | %.2f/%.2f/%.2f | %5.2f | %5.1fm",
    scn.name, on.win_pct, on.dur, on.z_surv, on.s_surv, on.hs_s_pct,
    on.sw_trig, on.sw_fin, on.sw_rose, on.rq, on.rf, on.rr, on.fb, on.min_d))
end

print("\n" .. string.rep("-", 96))
print("A/B СРАВНЕНИЕ МЕХАНИКИ ДИСТАНЦИИ (keep_distance: OFF -> ON):")
print(string.format("%-22s | %15s | %15s | %11s | %13s",
  "Сценарий", "ПобЗ OFF -> ON", "Выж.С OFF -> ON", "Отх OFF->ON", "MinD OFF->ON"))
print(string.rep("-", 96))
for _, scn in ipairs(ARENA_SCENARIOS) do
  local on, off = res_on[scn.name], res_off[scn.name]
  print(string.format("%-22s | %5.1f%% -> %5.1f%% | %5.2f -> %5.2f | %4.2f -> %4.2f | %4.1fm -> %4.1fm",
    scn.name, off.win_pct, on.win_pct, off.s_surv, on.s_surv, off.fb, on.fb, off.min_d, on.min_d))
end

-- Layer 1 structural & balance assertions
assert(res_on["S1_1v1_novice_open"].fb > 0.2 and res_off["S1_1v1_novice_open"].fb == 0,
  "L1: open standoff must trigger fallbacks when ON and 0 when OFF")
assert(res_on["S5_pincer_surround"].fb < res_on["S4_base_defense_1v2"].fb,
  "L1: pincer surround must curb unsafe fallbacks compared to single-direction defense")
assert(res_on["S1_1v1_novice_open"].win_pct <= 75 and res_on["S6_cqb_courtyard_1v1"].win_pct >= 5,
  string.format("L1: unexpected balance collapse (S1=%.1f%%, S6=%.1f%%)",
    res_on["S1_1v1_novice_open"].win_pct, res_on["S6_cqb_courtyard_1v1"].win_pct))
assert(res_on["S4_base_defense_1v2"].win_pct >= 25 and res_on["S5_pincer_surround"].win_pct > res_on["S1_1v1_novice_open"].win_pct,
  "L1: 2v1 horde & pincer must give zombied real win chances over 1v1 open")
print("PASS Layer 1 online Monte-Carlo arena (" .. (#ARENA_SCENARIOS * 2 * SEEDS) .. " battles)")

--==================================================================================================
-- LAYER 2: REAL PRODUCTION gw_squad_combat.script + sim_dynamics.lua (GW_COMBAT_FIXTURE)
--==================================================================================================

dofile(base_dir .. "sim_dynamics.lua")
local F = assert(GW_COMBAT_FIXTURE, "GW_COMBAT_FIXTURE missing after sim_dynamics.lua")
local M, Q, V = F.M, F.Q, F.vec

local function get_roles_table()
  for i = 1, 20 do
    local name, val = debug.getupvalue(M.get_role, i)
    if name == "roles" then return val end
    if not name then break end
  end
  error("cannot locate roles table in gw_squad_combat.get_role")
end

local function tag_comm(list, comm)
  for _, n in ipairs(list) do
    n.character_community = function() return comm end
  end
end

local l2_passed, l2_serial = 0, 310000
local function l2_case(name, fn)
  F.reset(); Q.reset(); F.routes(nil); F.walls({})
  if F.water then F.water({}) end
  if F.roofs then F.roofs({}) end
  F.path_around(false); F.heights(nil); F.native_rays(false)
  _G.gw_zombied = nil
  l2_serial = l2_serial + 4000
  local ok, err = pcall(fn, l2_serial)
  _G.gw_zombied = nil
  assert(ok, name .. " FAILED: " .. tostring(err))
  l2_passed = l2_passed + 1
  print("PASS " .. name)
end

-- L2_T1: Rifle stalkers vs visible zombied hold standoff (~26m) instead of closing into CQB
l2_case("L2_T1_assault_standoff_visible_zombied", function(x)
  local _, men = F.squad("l2_standoff", x, 0, 3)
  local _, foes = F.enemies(x, 42, 2)
  tag_comm(men, "stalker"); tag_comm(foes, "zombied")
  for _, n in ipairs(men) do n.weapon_name = "wpn_ak74" end
  F.engage(men, foes)
  local min_z_dist, firing_ticks = 999, 0
  for _ = 1, 44 do -- 11 seconds
    F.tick(men, 250)
    for _, n in ipairs(men) do
      local d = n.pos:distance_to(foes[1].pos)
      if d < min_z_dist then min_z_dist = d end
      if n.state and n.state:find("_fire", 1, true) then firing_ticks = firing_ticks + 1 end
    end
  end
  assert(firing_ticks > 0 and min_z_dist >= 19.5,
    string.format("standoff vs visible zombied must fire while keeping >=19.5m (min_dist=%.1f, firing_ticks=%d)",
      min_z_dist, firing_ticks))
end)

-- L2_T2: Walled room hides entrant's LOS to zombied -> entrant still takes doorway breach while teammates cover
l2_case("L2_T2_wall_breach_hidden_zombied", function(x)
  local smart_id = F.fresh_id()
  F.smarts[smart_id] = {
    id = smart_id, is_smart = true, owning_faction = "zombied", position = V(x, 16),
    props = { territory = 1 }, m_game_vertex_id = 1, m_level_vertex_id = 1,
    name = function() return "l2_room_" .. smart_id end,
  }
  F.walls({
    { x - 8, 9.3, x + 7, 9.3, 1.05 },
    { x + 9, 9.3, x + 14, 9.3, 2.8 },
    { x - 8, 9.3, x - 8, 22.4, 2.8 },
    { x + 14, 9.3, x + 14, 22.4, 2.8 },
    { x - 8, 22.4, x + 14, 22.4, 2.8 },
  })
  F.routes({ x - 14, x + 20, -5, 28 })
  local sq, men = F.squad("l2_wall", x, 0, 3, 0)
  sq.assigned_target_id = smart_id
  local _, foes = F.enemies(x, 18, 1)
  tag_comm(men, "stalker"); tag_comm(foes, "zombied")
  for _, n in ipairs(men) do n.ammo[1] = 100 end
  men[1].can_see = false
  F.engage(men, foes)
  local entered = false
  for _ = 1, 56 do
    for _, n in ipairs(men) do
      if n.state and n.state:find("_fire", 1, true) and n.ammo[1] > 1 then n.ammo[1] = n.ammo[1] - 1 end
    end
    F.tick(men, 250)
    if men[1].pos.z >= 9.3 then entered = true end
  end
  assert(entered, string.format("unseen entrant vs zombied room must cross doorway (final_z=%.1f)", men[1].pos.z))
end)

-- L2_T3: Base defense fallback when zombied enter <=16m & >7.5m: half-squad cap, leash & 12s cooldown
l2_case("L2_T3_defense_fallback_rotation_leash_cd", function(x)
  local hid = F.fresh_id()
  F.smarts[hid] = {
    id = hid, is_smart = true, owning_faction = "stalker", position = V(x, 0),
    props = { base = 1 }, m_game_vertex_id = 1, m_level_vertex_id = 1,
    name = function() return "l2_base_" .. hid end,
  }
  local _, men = F.squad("l2_def", x, 4, 4, 1, hid)
  local _, foes = F.enemies(x, 15.5, 3) -- dist ~11.5m (between 7.5m and 16m)
  tag_comm(men, "stalker"); tag_comm(foes, "zombied")
  for _, n in ipairs(men) do n.weapon_name = "wpn_ak74" end
  F.engage(men, foes)

  local roles = get_roles_table()
  local peak_fb, fb_seen, fb_npc_id, fb_dist_gain = 0, false, nil, 0
  local start_z_dist = {}
  for _, n in ipairs(men) do start_z_dist[n:id()] = n.pos:distance_to(foes[1].pos) end

  for step = 1, 24 do -- 6 seconds
    F.tick(men, 250)
    local cur_fb = 0
    for _, n in ipairs(men) do
      local r = roles[n:id()]
      if r and r.zomb_fallback then
        cur_fb = cur_fb + 1
        fb_seen = true
        if not fb_npc_id then fb_npc_id = n:id() end
        local d_now = n.pos:distance_to(foes[1].pos) - start_z_dist[n:id()]
        if d_now > fb_dist_gain then fb_dist_gain = d_now end
        assert(n.pos:distance_to(V(x, 0)) <= 45, "fallback must stay inside defense leash")
      end
    end
    if cur_fb > peak_fb then peak_fb = cur_fb end
    assert(cur_fb <= 2, "half-squad cap: at most 2 of 4 defenders may fall back at once, got " .. cur_fb)
  end
  assert(fb_seen and fb_npc_id, "at least one defender must enter zomb_fallback when zombied close inside 16m")
  assert(fb_dist_gain >= 2.0, string.format("fallback must meaningfully increase distance from zombied (gain=%.1f)", fb_dist_gain))

  -- Verify cooldown: after finishing hold (3.2s) and staying inside <16m, the SAME npc cannot immediately re-fallback before 12s
  local re_fb = false
  for _ = 1, 12 do
    F.tick(men, 250)
    local r = roles[fb_npc_id]
    if r and r.zomb_fallback then re_fb = true end
  end
  assert(not re_fb, "same defender must honor zombied_fallback_cd=12s before another fallback")
end)

-- L2_T4: Surrounded refusal (4-way ring threats) AND solid wall behind defender
l2_case("L2_T4_surrounded_and_walled_refusal", function(x)
  -- Subcase A: zombied surrounding N/S/E/W within ~11m -> every candidate spot violates min_z_dist
  local hid = F.fresh_id()
  F.smarts[hid] = {
    id = hid, is_smart = true, owning_faction = "stalker", position = V(x, 0),
    props = { base = 1 }, m_game_vertex_id = 1, m_level_vertex_id = 1,
    name = function() return "l2_pin_" .. hid end,
  }
  local _, men = F.squad("l2_pincer", x, 0, 2, 1, hid)
  men[1].pos = V(x - 1, 0); men[2].pos = V(x + 1, 0)
  local _, foes = F.enemies(x, 11, 4)
  foes[1].pos = V(x, 11); foes[2].pos = V(x, -11); foes[3].pos = V(x + 11, 0); foes[4].pos = V(x - 11, 0)
  tag_comm(men, "stalker"); tag_comm(foes, "zombied")
  F.engage(men, foes)
  for _, n in ipairs(men) do
    for _, f in ipairs(foes) do Q.observe(n, f, F.time()) end
  end
  local roles = get_roles_table()
  for _ = 1, 8 do
    F.tick(men, 250)
    for _, n in ipairs(men) do
      local r = roles[n:id()]
      assert(not (r and r.zomb_fallback), "surrounded defender (N/S/E/W zombied) must NOT trigger zomb_fallback")
    end
  end

  -- Subcase B: solid rear wall at z = -2.5 behind defenders at z = 0, threat at z = +12
  F.reset(); Q.reset()
  F.walls({ { x - 20, -2.5, x + 20, -2.5, 3.0 } })
  local hid2 = F.fresh_id()
  F.smarts[hid2] = {
    id = hid2, is_smart = true, owning_faction = "stalker", position = V(x, 0),
    props = { base = 1 }, m_game_vertex_id = 1, m_level_vertex_id = 1,
    name = function() return "l2_backwall_" .. hid2 end,
  }
  local _, men2 = F.squad("l2_bwall", x, 0, 2, 1, hid2)
  local _, foes2 = F.enemies(x, 12, 1)
  tag_comm(men2, "stalker"); tag_comm(foes2, "zombied")
  F.engage(men2, foes2)
  F.repeat_ticks(men2, 3)
  for _, n in ipairs(men2) do
    assert(n.pos.z >= -2.5, "fallback must never move a defender through a rear wall (z=" .. n.pos.z .. ")")
  end
end)

-- L2_T5: CQB commit when zombied is inside fallback_min (<7.5m)
l2_case("L2_T5_cqb_commit_under_min_dist", function(x)
  local hid = F.fresh_id()
  F.smarts[hid] = {
    id = hid, is_smart = true, owning_faction = "stalker", position = V(x, 0),
    props = { base = 1 }, m_game_vertex_id = 1, m_level_vertex_id = 1,
    name = function() return "l2_cqb_" .. hid end,
  }
  local _, men = F.squad("l2_cqb", x, 0, 3, 1, hid)
  local _, foes = F.enemies(x, 5.5, 2)
  tag_comm(men, "stalker"); tag_comm(foes, "zombied")
  F.engage(men, foes)
  local roles = get_roles_table()
  for _ = 1, 10 do
    F.tick(men, 250)
    for _, n in ipairs(men) do
      local r = roles[n:id()]
      assert(not (r and r.zomb_fallback), "CQB <7.5m must commit to fight rather than fallback")
    end
  end
end)

-- L2_T6: Rising zombied finish alignment at 15.5m (<=17m) vs skipped at 22m (>17m) outside march duty_zone
l2_case("L2_T6_rising_zombied_17m_finish", function(x)
  local sq, men = F.squad("l2_march", x, 0, 2, 0) -- march mode
  local smart_id = F.fresh_id()
  F.smarts[smart_id] = {
    id = smart_id, is_smart = true, owning_faction = "stalker", position = V(x, 250),
    m_game_vertex_id = 1, m_level_vertex_id = 1, name = function() return "far_smart" end,
  }
  sq.assigned_target_id = smart_id
  local _, foes = F.enemies(x, 15.5, 1)
  tag_comm(men, "stalker"); tag_comm(foes, "zombied")
  local rz = foes[1]
  rz.lying = true -- IsWounded(rz) == true
  _G.gw_zombied = { is_rising = function(obj) return obj and obj:id() == rz:id() end }
  -- 1) Real xr_combat_ignore.is_enemy check outside march duty_zone: allowed at <=17m
  assert(xr_combat_ignore.is_enemy(men[1], rz),
    "rising zombied within 17m must pass finish filter even outside march duty_zone")
  -- 2) Real note_rising_zombied -> evaluator_squad_combat post-combat triage assigns 'finish' role at 15.5m
  M.note_rising_zombied(rz, men[1], F.time())
  F.tick(men, 250)
  local saw_finish_15 = false
  for _, n in ipairs(men) do
    if M.get_role(n:id()) == "finish" then saw_finish_15 = true end
  end
  assert(saw_finish_15, "stalker squad must assign 'finish' role to rising zombied at 15.5m (<=17m)")

  -- 3) Outside rising finish distance (22m > 17m) outside march duty_zone:
  --    xr_combat_ignore.is_enemy rejects rising zombied beyond 17m (wounded_taken cutoff),
  --    and beyond finish_march_dist (28m > 25m) post-combat 'finish' role is skipped too.
  F.reset(); Q.reset()
  local sq2, men2 = F.squad("l2_march2", x + 500, 0, 2, 0)
  local smart2 = F.fresh_id()
  F.smarts[smart2] = {
    id = smart2, is_smart = true, owning_faction = "stalker", position = V(x + 500, 250),
    m_game_vertex_id = 1, m_level_vertex_id = 1, name = function() return "far_smart2" end,
  }
  sq2.assigned_target_id = smart2
  local _, foes2 = F.enemies(x + 500, 22.0, 1)
  tag_comm(men2, "stalker"); tag_comm(foes2, "zombied")
  local rz2 = foes2[1]; rz2.lying = true
  _G.gw_zombied = { is_rising = function(obj) return obj and obj:id() == rz2:id() end }
  assert(not xr_combat_ignore.is_enemy(men2[1], rz2),
    "rising zombied beyond 17m (22m) must be ignored outside march duty_zone")
  rz2.pos = V(x + 500, 28.0)
  M.note_rising_zombied(rz2, men2[1], F.time())
  F.tick(men2, 250)
  local saw_finish_far = false
  for _, n in ipairs(men2) do
    if M.get_role(n:id()) == "finish" then saw_finish_far = true end
  end
  assert(not saw_finish_far, "stalker squad must NOT break away to finish rising zombied beyond finish_march_dist (" .. tostring(M.get_role(men2[1]:id())) .. ")")
end)

print(string.format("PASS Layer 2 real gw_squad_combat + sim_dynamics integration (%d/6 scenarios)", l2_passed))

--==================================================================================================
-- LAYER 3: REAL PRODUCTION OFFLINE A-LIFE SIMULATION
--   (sim_tables + sim_offline_control + sim_combat_manager + gw_zombied)
--==================================================================================================

local function run_offline_suite()
  local env3 = setmetatable({}, { __index = _G })
  local now3 = 100000
  local serial3 = 5000
  local objs3 = {}
  local squad_meta3

  env3.time_global = function() return now3 end
  env3.MAX_COUNT_ID_SIZE = 65535
  env3.printf = function() end
  env3.RegisterScriptCallback = function() end
  env3.event_bus = false
  env3.alife_object = function(id) return objs3[id] end
  env3.IsSquad = function(o) return type(o) == "table" and rawget(o, "is_squad") == true and not rawget(o, "__gw_released") end
  env3.IsSmart = function(o) return type(o) == "table" and rawget(o, "is_smart") == true end
  env3.IsLeaderSquad = function() return false end
  env3.IsStalker = function() return true end
  env3.IsMonster = function() return false end
  env3.SIMBOARD = { squads = {}, setup_squad_and_group = function() end }
  env3.game_graph = function()
    return {
      valid_vertex_id = function() return true end,
      vertex = function() return { level_id = function() return 1 end } end,
    }
  end
  env3.level = { object_by_id = function() return nil end }
  env3.surge_manager = { is_started = function() return false end }
  env3.psi_storm_manager = { is_started = function() return false end }
  env3.actor_menu = { dead_body_searching = false }
  env3.alife = function()
    return {
      has_enough_ids = function() return true end,
      object_count = function() return 2000 end,
      object = function(_, oid) return objs3[oid] end,
      create = function(_, sec, pos, lv, gv)
        serial3 = serial3 + 1
        local npc_se = {
          id = serial3,
          section_name = function() return sec end,
          character_rank = function() return 3000 end,
          position = pos,
          m_level_vertex_id = lv,
          m_game_vertex_id = gv,
          online = false,
          alive = function() return true end,
        }
        objs3[serial3] = npc_se
        return npc_se
      end,
      set_switch_online = function() end,
      set_switch_offline = function() end,
      release = function(_, se)
        if se and se.id then objs3[se.id] = nil end
      end,
    }
  end

  local vec3 = {}
  vec3.__index = vec3
  function vec3:distance_to_sqr(o)
    local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z
    return dx * dx + dy * dy + dz * dz
  end
  function vec3:distance_to(o) return math.sqrt(self:distance_to_sqr(o)) end
  local function V3(x, y, z) return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, vec3) end
  env3.vector = function() return { set = function(_, a, b, c)
    if type(a) == "table" then return V3(a.x, a.y, a.z) end
    return V3(a, b, c)
  end } end

  env3.game_relations = {
    get_factions_community = function(a, b)
      if not a or not b then return 0 end
      if a == b then return 1000 end
      return -4000
    end,
  }
  env3.ui_mm_faction_editor = {
    GetFactionBoost = function(fac)
      local p = fe_power(fac)
      return p
    end,
    GetFactionLeaderBoost = function(fac)
      local _, pl = fe_power(fac)
      return pl
    end,
  }
  env3.utils = { round = function(v) return math.floor(v + 0.5) end, debug = function() end }
  env3.axr_main = { config = { r_value = function(_, _, _, _, def) return def end } }
  env3.gm_actor_hunter = { isHuntersSquad = function() return false end }
  env3.sim_offline_to_online = { under_attack_news = function() end, under_attack_smart_news = function() end }
  env3.sim_garrison_pack = {
    get_meta_smart_ids_on_level = function() return {} end,
    get_meta_entries = function() return {} end,
    damage_meta_entry = function() return false end,
  }
  env3.sim_squad = { remove_squad = function(s) s:remove_squad() end }
  env3.system_ini = function() return { section_exist = function() return false end } end
  env3.ini_file = function()
    return { section_exist = function() return false end, section_for_each = function() end,
      r_bool_ex = function(_, _, _, d) return d end, r_float_ex = function(_, _, _, d) return d end }
  end
  env3.xr_sound = { retain_sound = function() end }
  env3.sound_object = function() return { play_at_pos = function() end } end
  env3.particles_object = function() return {} end
  env3.db = { actor = nil, storage = {} }
  env3.gw_location_pack_data = {
    mutants_tier_by_lvl = {}, active_levels = {}, labs = {}, level_links = {}, level_offsets = {},
  }

  function env3.class(name)
    local c = {}
    c.__index = c
    setmetatable(c, {
      __call = function(cls, ...)
        local o = setmetatable({}, cls)
        if cls.__init then o:__init(...) end
        return o
      end
    })
    getfenv(2)[name] = c
    return function() end
  end

  local function load_mod(mod_name)
    local m = setmetatable({}, { __index = env3 })
    local chunk = assert(loadfile(scripts_dir .. mod_name .. ".script"))
    setfenv(chunk, m)()
    env3[mod_name] = m
    return m
  end

  local st_mod = load_mod("sim_tables")
  assert(st_mod.squads_power_by_rank and st_mod.squads_power_by_rank.zombied, "sim_tables missing zombied ranks")
  local gz_mod = load_mod("gw_zombied")
  local soc_mod = load_mod("sim_offline_control")
  local scm_mod = load_mod("sim_combat_manager")

  local sq_cls = {}
  squad_meta3 = { __index = function(s, k)
    if k == "position" then return rawget(s, "_pos") end
    return sq_cls[k]
  end }
  function sq_cls:get_squad_community() return self.faction end
  function sq_cls:npc_count() return #self.members end
  function sq_cls:name() return self.section .. "_" .. self.id end
  function sq_cls:section_name() return self.section end
  function sq_cls:squad_members()
    local i = 0
    return function() i = i + 1; local id = self.members[i]; return id and { id = id } end
  end
  function sq_cls:add_squad_member(sec, pos, lv, gv)
    local se = env3.alife():create(sec, pos, lv, gv)
    self.members[#self.members + 1] = se.id
    self._raised_count = (self._raised_count or 0) + 1
    return se.id
  end
  function sq_cls:remove_npc(id)
    for i, mid in ipairs(self.members) do
      if mid == id then table.remove(self.members, i); break end
    end
    objs3[id] = nil
    if #self.members == 0 then self:remove_squad() end
  end
  function sq_cls:remove_squad()
    rawset(self, "__gw_released", true)
    objs3[self.id] = nil
    env3.SIMBOARD.squads[self.id] = nil
  end

  local function make_off_squad(faction, section, n, x, z, rank_num)
    serial3 = serial3 + 1
    local sq = setmetatable({
      id = serial3, is_squad = true, faction = faction, player_id = faction, section = section,
      members = {}, _pos = V3(x, 0, z), online = false, m_game_vertex_id = 1,
      m_level_vertex_id = 10, current_action = 0, assigned_target_id = 1,
    }, squad_meta3)
    for _ = 1, n do
      serial3 = serial3 + 1
      sq.members[#sq.members + 1] = serial3
      objs3[serial3] = {
        id = serial3, section_name = function() return section end,
        character_rank = function() return rank_num or 3000 end,
        position = sq._pos, m_level_vertex_id = 10, m_game_vertex_id = 1,
      }
    end
    objs3[sq.id] = sq
    env3.SIMBOARD.squads[sq.id] = sq
    return sq
  end

  local function run_offline_battle(z_specs, e_specs, rng)
    objs3 = {}
    env3.SIMBOARD.squads = {}
    soc_mod.ocs_power_table = {}
    local orig_rand = math.random
    math.random = rng

    local z_sqs, e_sqs = {}, {}
    for idx, zs in ipairs(z_specs) do
      z_sqs[#z_sqs + 1] = make_off_squad("zombied", zs.sec, zs.n, idx * 2, 0, zs.rank)
    end
    for idx, es in ipairs(e_specs) do
      e_sqs[#e_sqs + 1] = make_off_squad(es.fac, es.sec, es.n, idx * 2, 10, es.rank)
    end

    local p_z0 = soc_mod.calculate_squad_power(z_sqs[1]) * #z_sqs
    local p_e0 = soc_mod.calculate_squad_power(e_sqs[1]) * #e_sqs

    local cm = scm_mod.sim_combat_manager()
    cm.squads = {}
    for _, s in ipairs(z_sqs) do cm.squads[s.id] = true end
    for _, s in ipairs(e_sqs) do cm.squads[s.id] = true end

    local raises, peak_z = 0, 0
    local function total_z()
      local cnt = 0
      for _, s in ipairs(z_sqs) do
        if not rawget(s, "__gw_released") then cnt = cnt + #s.members end
      end
      return cnt
    end
    local function alive_list(list)
      local out = {}
      for _, s in ipairs(list) do
        if not rawget(s, "__gw_released") and #s.members > 0 then out[#out + 1] = s end
      end
      return out
    end

    for _, s in ipairs(z_sqs) do
      if #s.members > peak_z then peak_z = #s.members end
    end
    local turn = 0
    while turn < 200 do
      turn = turn + 1
      local za, ea = alive_list(z_sqs), alive_list(e_sqs)
      if #za == 0 or #ea == 0 then break end
      local zs_pick = za[math.random(#za)]
      local es_pick = ea[math.random(#ea)]
      if turn % 2 == 1 then
        cm:exchange(zs_pick, es_pick)
      else
        cm:exchange(es_pick, zs_pick)
      end
      for _, s in ipairs(z_sqs) do
        if not rawget(s, "__gw_released") and #s.members > peak_z then peak_z = #s.members end
      end
    end
    for _, s in ipairs(z_sqs) do raises = raises + (s._raised_count or 0) end

    math.random = orig_rand
    local z_rem = total_z()
    local e_rem = 0
    for _, s in ipairs(e_sqs) do
      if not rawget(s, "__gw_released") then e_rem = e_rem + #s.members end
    end
    return {
      z_won = z_rem > 0 and e_rem == 0,
      z_rem = z_rem,
      e_rem = e_rem,
      raises = raises,
      peak_z = peak_z,
      p_z0 = p_z0,
      p_e0 = p_e0,
    }
  end

  local OFFLINE_MATCHUPS = {
    { label = "O1 1v1 Z.Nov(4) vs Stk.Nov(4)",   z = { { sec = "zombied_sim_squad_novice",  n = 4, rank = 1000 } }, e = { { fac = "stalker", sec = "stalker_sim_squad_novice",  n = 4, rank = 1000 } } },
    { label = "O2 1v1 Z.Vet(4) vs Stk.Vet(4)",   z = { { sec = "zombied_sim_squad_veteran", n = 4, rank = 5000 } }, e = { { fac = "stalker", sec = "stalker_sim_squad_veteran", n = 4, rank = 5000 } } },
    { label = "O3 1v1 Z.Mas(4) vs Stk.Mas(4)",   z = { { sec = "zombied_sim_squad_master",  n = 4, rank = 8000 } }, e = { { fac = "stalker", sec = "stalker_sim_squad_master",  n = 4, rank = 8000 } } },
    { label = "O4 1v1 Z.Nov(4) vs CSky.Nov(5)",  z = { { sec = "zombied_sim_squad_novice",  n = 4, rank = 1000 } }, e = { { fac = "csky",    sec = "csky_sim_squad_novice",    n = 5, rank = 1000 } } },
    { label = "O5 1v1 Z.Vet(4) vs Dolg.Vet(3)",  z = { { sec = "zombied_sim_squad_veteran", n = 4, rank = 5000 } }, e = { { fac = "dolg",    sec = "dolg_sim_squad_veteran",    n = 3, rank = 5000 } } },
    { label = "O6 1v1 Z.Mas(4) vs Mono.Mas(3)",  z = { { sec = "zombied_sim_squad_master",  n = 4, rank = 8000 } }, e = { { fac = "monolith",sec = "monolith_sim_squad_master",n = 3, rank = 8000 } } },
    { label = "O7 2v1 2xZ.Nov(8) vs Stk.Nov(4)", z = { { sec = "zombied_sim_squad_novice",  n = 4, rank = 1000 }, { sec = "zombied_sim_squad_novice", n = 4, rank = 1000 } }, e = { { fac = "stalker", sec = "stalker_sim_squad_novice", n = 4, rank = 1000 } } },
    { label = "O8 2v1 2xZ.Nov(8) vs CSky.Nov(5)",z = { { sec = "zombied_sim_squad_novice",  n = 4, rank = 1000 }, { sec = "zombied_sim_squad_novice", n = 4, rank = 1000 } }, e = { { fac = "csky",    sec = "csky_sim_squad_novice",    n = 5, rank = 1000 } } },
    { label = "O10 rad Z.Mas(6) vs CSky.Mas(5)",z = { { sec = "zombied_sim_squad_master",  n = 6, rank = 8000 } }, e = { { fac = "csky",    sec = "csky_sim_squad_master",    n = 5, rank = 8000 } } },
    { label = "O11 rad Z.Mas(3) vs CSky.Zel(5)",z = { { sec = "zombied_sim_squad_master",  n = 3, rank = 8000 } }, e = { { fac = "csky",    sec = "csky_sim_squad_zelen",     n = 5, rank = 1000 } } },
  }

  local TRIALS = 200
  print("\n" .. string.rep("=", 96))
  print(string.format("СЛОЙ 3: ОФФЛАЙН A-LIFE МАТРИЦА (sim_offline_control + sim_combat_manager + gw_zombied, %d боёв)", TRIALS))
  print(string.rep("-", 96))
  print(string.format("%-31s | %11s | %7s | %9s | %8s | %10s",
    "Матчап", "Сила (З:В)", "ПобЗ %", "Выж З/В", "Подн/бой", "Макс.разм"))
  print(string.rep("-", 96))

  local off_results = {}
  for mi, m in ipairs(OFFLINE_MATCHUPS) do
    local wins, zr, er, rz, max_p, pz, pe = 0, 0, 0, 0, 0, 0, 0
    for t = 1, TRIALS do
      local rng = make_rng(700000 + mi * 1000 + t)
      local r = run_offline_battle(m.z, m.e, rng)
      pz, pe = r.p_z0, r.p_e0
      if r.z_won then wins = wins + 1 end
      zr = zr + r.z_rem
      er = er + r.e_rem
      rz = rz + r.raises
      if r.peak_z > max_p then max_p = r.peak_z end
    end
    local wp = 100 * wins / TRIALS
    off_results[m.label] = { win_pct = wp, peak = max_p, pz = pz, pe = pe }
    assert(max_p <= LIVE.OFFLINE_MAX_ZOMBIED_SQUAD_SIZE, "offline zombied squad exceeded OFFLINE_MAX_ZOMBIED_SQUAD_SIZE=" .. LIVE.OFFLINE_MAX_ZOMBIED_SQUAD_SIZE)
    print(string.format("%-31s | %5.0f : %-4.0f | %6.1f%% | %4.2f/%4.2f | %8.2f | %9d",
      m.label, pz, pe, wp, zr / TRIALS, er / TRIALS, rz / TRIALS, max_p))
  end

  -- O9: 3-fight sequential snowball gauntlet for 1 zombied_veteran(4) squad vs 3 fresh stalker_veteran(4)
  local g_surv3, g_peak, g_tot_w = 0, 0, 0
  for t = 1, TRIALS do
    local rng = make_rng(880000 + t)
    local orig_rand = math.random
    math.random = rng
    objs3 = {}; env3.SIMBOARD.squads = {}; soc_mod.ocs_power_table = {}
    local zs = make_off_squad("zombied", "zombied_sim_squad_veteran", 4, 0, 0, 5000)
    local fights_won = 0
    for f = 1, 3 do
      if rawget(zs, "__gw_released") or #zs.members == 0 then break end
      local es = make_off_squad("stalker", "stalker_sim_squad_veteran", 4, 0, 10, 5000)
      local cm = scm_mod.sim_combat_manager()
      cm.squads = { [zs.id] = true, [es.id] = true }
      local turn = 0
      while turn < 120 and not rawget(zs, "__gw_released") and not rawget(es, "__gw_released") do
        turn = turn + 1
        if turn % 2 == 1 then cm:exchange(zs, es) else cm:exchange(es, zs) end
        if not rawget(zs, "__gw_released") and #zs.members > g_peak then g_peak = #zs.members end
      end
      if not rawget(zs, "__gw_released") and #zs.members > 0 then fights_won = fights_won + 1 end
    end
    math.random = orig_rand
    if fights_won == 3 then g_surv3 = g_surv3 + 1 end
    g_tot_w = g_tot_w + fights_won
  end
  print(string.format("%-31s | Поб 3/3 боёв = %5.1f%% | Ср.пройдено = %.2f/3 | Пик размера = %d (лимит %d)",
    "O9 Snowball (3 боя подряд)", 100 * g_surv3 / TRIALS, g_tot_w / TRIALS, g_peak, LIVE.OFFLINE_MAX_ZOMBIED_SQUAD_SIZE))

  assert(g_peak <= LIVE.OFFLINE_MAX_ZOMBIED_SQUAD_SIZE, "O9 snowball must respect offline squad cap " .. LIVE.OFFLINE_MAX_ZOMBIED_SQUAD_SIZE)
  local o1w = off_results["O1 1v1 Z.Nov(4) vs Stk.Nov(4)"].win_pct
  local o7w = off_results["O7 2v1 2xZ.Nov(8) vs Stk.Nov(4)"].win_pct
  local o10 = off_results["O10 rad Z.Mas(6) vs CSky.Mas(5)"]
  local o11 = off_results["O11 rad Z.Mas(3) vs CSky.Zel(5)"]
  assert(o1w >= 5 and o1w <= 55, string.format("L3 O1 1v1 novice win %.1f%% outside [5%%, 55%%]", o1w))
  assert(o7w >= 60, string.format("L3 O7 2v1 novice win %.1f%% below 60%%", o7w))
  assert(o10.pz < o10.pe and o10.win_pct < 25,
    string.format("L3 O10 rad Z.Mas(6) vs CSky.Mas(5) power %.0f:%.0f win %.1f%% must be < 25%%", o10.pz, o10.pe, o10.win_pct))
  assert(o11.pz < o11.pe and o11.win_pct < 25,
    string.format("L3 O11 rad Z.Mas(3) vs CSky.Zel(5) power %.0f:%.0f win %.1f%% must be < 25%%", o11.pz, o11.pe, o11.win_pct))
  print(string.format("PASS Layer 3 real offline A-Life simulation (%d trials/matchup, offline_cap<=%d)", TRIALS, LIVE.OFFLINE_MAX_ZOMBIED_SQUAD_SIZE))
end

run_offline_suite()
print("\nALL ZOMBIED BALANCE & COMBAT SIMULATIONS PASSED!")

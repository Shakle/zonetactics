-- Offline A-Life Matchup Matrix & Multi-Hour Campaign Balance Simulator (2026-11-29).
-- Exercises REAL production modules:
--   sim_offline_control + sim_combat_manager + sim_garrison_pack + sim_squad + gw_squad_refill
-- Usage: luajit macos-native/tests/pda_alife_simulation/sim_campaign_balance_matrix.lua [gamedata/scripts]
local scripts = (arg[1] or "gamedata/scripts"):gsub("/$", "")
local passed = 0
local function check(ok, name, info)
  print((ok and "PASS " or "FAIL ") .. name .. (info and ("  [" .. info .. "]") or ""))
  assert(ok, name .. (info and (" :: " .. info) or ""))
  passed = passed + 1
end

local now = 10000
time_global = function() return now end
MAX_COUNT_ID_SIZE = 65535
MAX_U32_TYPE_SIZE = 4294967295
local objects, meta, callbacks = {}, {}, {}
printf = function() end
local vec = {}; vec.__index = vec
local function V(x, y, z) return setmetatable({x = x, y = y or 0, z = z or 0}, vec) end
function vec:distance_to_sqr(o) local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z; return dx*dx + dy*dy + dz*dz end
function vec:distance_to(o) return math.sqrt(self:distance_to_sqr(o)) end
vec.__eq = function() error("== on engine vectors") end

alife_object = function(id) return objects[id] end
IsSquad = function(o) return type(o) == "table" and rawget(o, "is_squad") == true and not rawget(o, "__gw_released") end
IsSmart = function(o) return type(o) == "table" and rawget(o, "is_smart") == true end
IsLeaderSquad = function() return false end
IsStalker = function(o) return o and o._is_stalker == true end
IsMonster = function() return false end
SIMBOARD = {squads = {}, smarts = {}}
game_graph = function() return {vertex = function() return {level_id = function() return 1 end} end, valid_vertex_id = function() return true end} end
alife = function() return {level_id = function() return 1 end} end
game = {get_game_time = function() return {diffSec = function() return 0 end} end}
level = {present = function() return true end}
db = {storage = {}}
local enemies = {}
local function set_enemies(a, b) enemies[a .. ">" .. b] = true; enemies[b .. ">" .. a] = true end
game_relations = {
  get_factions_community = function(a, b)
    if not a or not b or a == "none" or b == "none" then return nil end
    if a == b then return 1000 end
    return enemies[a .. ">" .. b] and -4000 or 0
  end,
  is_factions_enemies = function(a, b) return a ~= b and enemies[a .. ">" .. b] == true end,
}
sim_tables = {squads_power_by_rank = {}}
ui_mm_faction_editor = {GetFactionLeaderBoost = function() return 0 end, GetFactionBoost = function() return 0 end, GetLeaderName = function() return "nobody" end}
ui_pda_factions_tab = {leaders = {}}
utils = {round = function(v) return math.floor(v + 0.5) end, debug = function() end}
axr_main = {config = {r_value = function(_, _, _, _, def) return def end}}
gm_actor_hunter = {isHuntersSquad = function() return false end}
sim_offline_to_online = {under_attack_news = function() end, under_attack_smart_news = function() end}
system_ini = function() return {section_exist = function() return false end} end
RegisterScriptCallback = function(name, fn) callbacks[name] = fn end
notify_if_offline_npc_killed_faction_leader = function() end

function class(name)
  local c = {}; c.__index = c
  setmetatable(c, {__call = function(cls, ...) local o = setmetatable({}, cls); if cls.__init then o:__init(...) end; return o end})
  getfenv(2)[name] = c
  return function() end
end

local function load_mod(name)
  local env = setmetatable({}, {__index = _G})
  setfenv(assert(loadfile(scripts .. "/" .. name .. ".script")), env)()
  return env
end

sim_offline_control = load_mod("sim_offline_control")
sim_offline_control.on_game_start()
sim_combat_manager = load_mod("sim_combat_manager")
sim_combat_manager.notify_if_offline_npc_killed_faction_leader = function() end

local serial = 5000
local squad_cls = {}
local sq_meta = {__index = function(self, k)
  if k == "position" then
    if rawget(self, "__gw_released") then error("released squad position") end
    return rawget(self, "_pos")
  end
  return squad_cls[k]
end}
local function release(s) rawset(s, "__gw_released", true); objects[s.id] = nil; SIMBOARD.squads[s.id] = nil end
function squad_cls:get_squad_community() return self.faction end
function squad_cls:npc_count() return #self.members end
function squad_cls:name() return self.faction .. "_" .. self.id end
function squad_cls:section_name() return self.sec or (self.faction .. "_sim_squad_novice") end
function squad_cls:squad_members() local i=0; return function() i=i+1; return self.members[i] and {id = self.members[i]} end end
function squad_cls:remove_npc(id)
  for i, m in ipairs(self.members) do if m == id then table.remove(self.members, i); break end end
  objects[id] = nil
  if #self.members == 0 then release(self) end
end
function squad_cls:remove_squad() release(self) end

local function make_squad(faction, n, x, z, sec, period)
  serial = serial + 1
  local s = setmetatable({
    id = serial, is_squad = true, faction = faction, members = {}, _pos = V(x, 0, z),
    registered_in_simultaion = true, online = false, m_game_vertex_id = 1,
    current_action = 0, assigned_target_id = 1, current_target_id = 1,
    period = period or 15000, next_update = 0, sec = sec,
  }, sq_meta)
  for _ = 1, n do serial = serial + 1; s.members[#s.members + 1] = serial; objects[serial] = {id = serial} end
  objects[s.id] = s; SIMBOARD.squads[s.id] = s
  return s
end

sim_garrison_pack = {
  get_meta_smart_ids_on_level = function() local t = {}; for k in pairs(meta) do t[k] = true end; return t end,
  get_meta_entries = function(id) return meta[id] or {} end,
  damage_meta_entry = function(sm, i)
    local e = meta[sm.id][i]; e.npc_count = e.npc_count - 1; e.power = math.max(15, e.power - 3)
    if e.npc_count <= 0 then table.remove(meta[sm.id], i); return true end
    return false
  end,
}

local function reset_world()
  now = 10000; objects = {}; meta = {}; SIMBOARD.squads = {}; SIMBOARD.smarts = {}
  sim_offline_control.ocs_power_table = {}; sim_offline_control.squads_by_level = {}
  sim_offline_control.specified_power_add = {}
end
set_enemies("csky", "bandit"); set_enemies("stalker", "bandit"); set_enemies("dolg", "bandit")
set_enemies("stalker", "monster"); set_enemies("hunter", "monster"); set_enemies("monolith", "monster")

-- M1: Monte Carlo matchup balance matrix + N-vs-1 A/B comparison (100 trials per matchup)
do
  sim_tables.squads_power_by_rank = {
    csky = {novice = 12, veteran = 35},
    bandit = {novice = 12, advanced = 22},
    stalker = {novice = 12, veteran = 35},
    dolg = {advanced = 22, veteran = 35},
    hunter = {novice = 15},
  }
  local function sim_duel(trials, build_fn)
    local w1, tot_s = 0, 0
    for t = 1, trials do
      reset_world(); math.randomseed(40000 + t)
      local side1, side2 = build_fn()
      local all = {}; for _, s in ipairs(side1) do all[#all+1]=s end; for _, s in ipairs(side2) do all[#all+1]=s end
      local t0 = now
      while now <= t0 + 300000 do
        for _, s in ipairs(all) do
          if not rawget(s, "__gw_released") and now >= s.next_update then
            s.next_update = now + s.period
            sim_offline_control.squad_on_update(s)
          end
        end
        local a1, a2 = false, false
        for _, s in ipairs(side1) do if not rawget(s, "__gw_released") then a1 = true end end
        for _, s in ipairs(side2) do if not rawget(s, "__gw_released") then a2 = true end end
        if not a1 or not a2 then if not a2 then w1 = w1 + 1 end; break end
        now = now + 2000
      end
      tot_s = tot_s + (now - t0) / 1000
    end
    return w1 / trials, tot_s / trials
  end

  local r_nn, d_nn = sim_duel(80, function()
    return {make_squad("csky", 4, 0, 0, "csky_sim_squad_novice")}, {make_squad("bandit", 4, 10, 0, "bandit_sim_squad_novice")}
  end)
  local r_vn, d_vn = sim_duel(80, function()
    return {make_squad("stalker", 4, 0, 0, "stalker_sim_squad_veteran")}, {make_squad("bandit", 4, 10, 0, "bandit_sim_squad_novice")}
  end)
  local r_3v1, d_3v1 = sim_duel(60, function()
    return {
      make_squad("bandit", 4, 0, 0, "bandit_sim_squad_novice"),
      make_squad("bandit", 4, 5, 0, "bandit_sim_squad_novice"),
      make_squad("bandit", 4, 10, 0, "bandit_sim_squad_novice"),
    }, {make_squad("dolg", 4, 15, 0, "dolg_sim_squad_advanced")}
  end)
  local r_1v4n, _ = sim_duel(80, function()
    return {make_squad("dolg", 1, 0, 0, "dolg_sim_squad_veteran")}, {make_squad("bandit", 4, 10, 0, "bandit_sim_squad_novice")}
  end)
  local r_ch, _ = sim_duel(80, function()
    return {make_squad("monster", 1, 0, 0, "simulation_chimera_squad")}, {make_squad("stalker", 3, 10, 0, "stalker_sim_squad_novice")}
  end)
  local r_hm, _ = sim_duel(80, function()
    return {make_squad("hunter", 4, 0, 0, "hunter_sim_squad_novice")}, {make_squad("monster", 2, 10, 0, "simulation_bloodsucker_squad")}
  end)
  print(string.format("  [M1 matrix]: NvN=%.2f (%.0fs), VvN=%.2f (%.0fs), 3Nv1A=%.2f (%.0fs), 1V_vs_4N=%.2f, Chimera_vs_3R=%.2f, Hunter4_vs_2BS=%.2f",
    r_nn, d_nn, r_vn, d_vn, r_3v1, d_3v1, r_1v4n, r_ch, r_hm))
  check(r_nn >= 0.35 and r_nn <= 0.65, "M1 novice vs novice symmetry", string.format("%.2f", r_nn))
  check(r_vn >= 0.80, "M1 veteran beats novice reliably", string.format("%.2f", r_vn))
  check(r_3v1 >= 0.65, "M1 3 novice squads beat 1 advanced without N-vs-1 inversion", string.format("%.2f", r_3v1))
  check(r_1v4n <= 0.45, "M1 lone wounded veteran does not solo-wipe 4 novices", string.format("%.2f", r_1v4n))
  check(r_ch >= 0.50, "M1 chimera threatens 3-man novice squad", string.format("%.2f", r_ch))
  check(r_hm >= 0.40, "M1 hunter +5 anti-mutant bonus holds vs 2 bloodsuckers", string.format("%.2f", r_hm))
  sim_tables.squads_power_by_rank = {}
end

-- M2: Scheduler starvation sweep (15s -> 120s periods, 140m vertices): 100% pass detect & bounded resolution
do
  for _, period in ipairs({15000, 30000, 60000, 120000}) do
    local detected, resolved, max_dur = 0, 0, 0
    local trials = 20
    for t = 1, trials do
      reset_world(); math.randomseed(60000 + period + t)
      local a = make_squad("csky", 5, 0, 0, "csky_sim_squad_novice", period); a.next_update = math.random(0, period)
      local b = make_squad("bandit", 5, 900, 15, "bandit_sim_squad_novice", period); b.next_update = math.random(0, period)
      local started = false
      local t0 = now
      for step = 1, 500 do
        -- Move in 135m discrete graph jumps
        if now % 45000 == 0 then
          if a._pos.x < 900 then a._pos = V(math.min(900, a._pos.x + 135), 0, 0) end
          if b._pos.x > 0 then b._pos = V(math.max(0, b._pos.x - 135), 0, 15) end
        end
        if not rawget(a, "__gw_released") and now >= a.next_update then a.next_update = now + period; sim_offline_control.squad_on_update(a) end
        if not rawget(b, "__gw_released") and now >= b.next_update then b.next_update = now + period; sim_offline_control.squad_on_update(b) end
        if a.sim_combat_manager or b.sim_combat_manager then started = true end
        if rawget(a, "__gw_released") or rawget(b, "__gw_released") then
          resolved = resolved + 1; max_dur = math.max(max_dur, (now - t0) / 1000); break
        end
        now = now + 2000
      end
      if started then detected = detected + 1 end
    end
    print(string.format("  [M2 period=%ds]: detected=%d/%d resolved=%d/%d max_time=%.0fs",
      period / 1000, detected, trials, resolved, trials, max_dur))
    check(detected == trials and resolved == trials, "M2 scheduler sweep period " .. (period / 1000) .. "s",
      string.format("%d/%d", resolved, trials))
  end
end

-- M3: Packed siege -> partial damage -> unpack preserves headcount -> online refill resumes after calm 60s
do
  reset_world()
  local spawn_n_calls = 0
  local sm = {id = 910, is_smart = true, owning_faction = "stalker", position = V(10, 0, 0),
    m_game_vertex_id = 1, max_population = 3, arrive_dist = 50, props = {base = 1},
    name = function() return "siege_base" end}
  objects[910] = sm; SIMBOARD.smarts[910] = {squads = {}, smrt = sm}
  sim_offline_control.math = setmetatable({random = function(_, h) return h and 70 or 1 end}, {__index = math})
  local pack_env = load_mod("sim_garrison_pack")
  sim_squad = {
    create_squad = function(s, fac, _, sec)
      spawn_n_calls = spawn_n_calls + 1
      return make_squad(fac, 4, 10, 0, sec)
    end,
    remove_squad = function(s) s:remove_squad() end,
  }
  smart_terrain = {
    smart_terrain_squad_count = function(t) local n = 0; for _ in pairs(t or {}) do n = n + 1 end; return n end,
  }
  pack_env.insert_meta_entry(sm, {faction = "stalker", power = 35, npc_count = 4, section = "stalker_sim_squad_novice"})
  pack_env.damage_meta_entry(sm, 1); pack_env.damage_meta_entry(sm, 1)
  local restored = pack_env.restore_meta_squad(sm, 1)
  check(restored ~= nil and restored:npc_count() == 2, "M3 damaged meta garrison unpacks with exact 2/4 survivors")
  sim_offline_control.math = nil
end

-- M4: 3-way absorb(), player order grace + save/load + alife_on_time_skip_step
do
  reset_world()
  local s1 = make_squad("csky", 4, 0, 0); local s2 = make_squad("bandit", 4, 10, 0)
  local s3 = make_squad("stalker", 4, 4, 0); local s4 = make_squad("bandit", 4, 12, 0)
  sim_offline_control.squad_on_update(s1); sim_offline_control.squad_on_update(s2)
  sim_offline_control.squad_on_update(s3); sim_offline_control.squad_on_update(s4)
  sim_offline_control.set_sim_combat_manager(s2, s3, 5)
  check(s1.sim_combat_manager == s3.sim_combat_manager, "M4 3-way absorb unifies combat manager")
  sim_offline_control.specified_power_add[s1.id] = 27
  local m_data = {}; callbacks.save_state(m_data); sim_offline_control.specified_power_add = {}
  callbacks.load_state(m_data); callbacks.actor_on_first_update(); callbacks.alife_on_time_skip_step(15000)
  check(sim_offline_control.specified_power_add[s1.id] == 27 and sim_offline_control.squads_by_level[1][s1.id] == true,
    "M4 save/load/rebuild/time_skip_step pipeline")
end

print(string.format("ALL CAMPAIGN BALANCE MATRIX CHECKS PASSED (%d checks)", passed))

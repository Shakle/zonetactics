-- Offline squad fights (sim_offline_control + sim_combat_manager), run on the real scripts with an ALife-like stand:
-- the engine moves an offline squad every 5 s and its position is the last game-graph vertex it reached; the script
-- update of a squad (where enemies are looked for and the dice are rolled) comes every `period` ms (20-25 s in the
-- log of 2026-11-08/09). Usage:
--   luajit test_offline_combat.lua <scripts dir> [seed]
-- The previous version (macos-native/backups/offline-combat-20261109/gamedata/scripts) is expected to fail.
local scripts = assert(arg[1], "scripts directory")
local base_seed = tonumber(arg[2]) or 42
local fails, report = 0, {}
local function check(ok, name, info)
  print((ok and "PASS " or "FAIL ") .. name .. (info and ("  " .. info) or ""))
  if not ok then fails = fails + 1 end
end

-- engine stand ---------------------------------------------------------------------------------------------------
local now = 0
time_global = function() return now end
MAX_COUNT_ID_SIZE = 65535
local logs = {}
printf = function(fmt, ...)
  local a = {...}
  local i = 0
  logs[#logs + 1] = (tostring(fmt):gsub("%%s", function() i = i + 1; return tostring(a[i]) end))
end
local vec = {}
vec.__index = vec
local function V(x, y, z) return setmetatable({x = x, y = y or 0, z = z or 0}, vec) end
function vec:distance_to_sqr(o) local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z; return dx * dx + dy * dy + dz * dz end
function vec:distance_to(o) return math.sqrt(self:distance_to_sqr(o)) end
vec.__eq = function() error("== on engine vectors") end

local objects = {}
alife_object = function(id) return objects[id] end
local squad_class = {}
local released_methods = {}
local squad_meta = {__index = function(self, key)
  if key == "position" then
    if rawget(self, "__gw_released") then error("position of a released squad " .. rawget(self, "id")) end
    return rawget(self, "_pos")
  end
  local m = squad_class[key]
  if m and rawget(self, "__gw_released") and not released_methods[key] then
    return function() error("method " .. key .. " of a released squad " .. rawget(self, "id")) end
  end
  return m
end}
IsSquad = function(o) return type(o) == "table" and rawget(o, "is_squad") == true and not rawget(o, "__released_obj") end
IsSmart = function(o) return type(o) == "table" and rawget(o, "is_smart") == true end
IsLeaderSquad = function() return false end
SIMBOARD = {squads = {}}
game_graph = function() return {vertex = function() return {level_id = function() return 1 end} end, valid_vertex_id = function() return true end} end
local enemies = {}
local function set_enemies(a, b) enemies[a .. ">" .. b] = true; enemies[b .. ">" .. a] = true end
game_relations = {get_factions_community = function(a, b)
  if not a or not b or a == "none" or b == "none" then return nil end
  if a == b then return 1000 end
  return enemies[a .. ">" .. b] and -4000 or 0
end}
sim_tables = {squads_power_by_rank = {}}
ui_mm_faction_editor = {GetFactionLeaderBoost = function() return 0 end, GetFactionBoost = function() return 0 end,
  GetLeaderName = function() return "nobody" end}
utils = {round = function(v) return math.floor(v + 0.5) end, debug = function() end}
axr_main = {config = {r_value = function(_, _, _, _, def) return def end}}
gm_actor_hunter = {isHuntersSquad = function() return false end}
sim_offline_to_online = {under_attack_news = function() end, under_attack_smart_news = function() end}
local meta = {}
sim_garrison_pack = {
  get_meta_smart_ids_on_level = function() local t = {}; for id in pairs(meta) do t[id] = true end; return t end,
  get_meta_entries = function(id) return meta[id] or {} end,
  damage_meta_entry = function(smart, idx) table.remove(meta[smart.id], idx); return true end}
sim_squad = {remove_squad = function(s) s:remove_squad() end}
system_ini = function() return {section_exist = function() return false end} end
RegisterScriptCallback = function() end

function class(name)
  local c = {}
  c.__index = c
  setmetatable(c, {__call = function(cls, ...) local o = setmetatable({}, cls); if cls.__init then o:__init(...) end; return o end})
  getfenv(2)[name] = c
  return function() end
end

local function module(name)
  local env = setmetatable({}, {__index = _G})
  setfenv(assert(loadfile(scripts .. "/" .. name .. ".script")), env)()
  return env
end
sim_offline_control = module("sim_offline_control")
sim_combat_manager = module("sim_combat_manager")

-- squads ---------------------------------------------------------------------------------------------------------
local serial = 1000
local function release(s)
  rawset(s, "__gw_released", true)
  objects[s.id] = nil
  SIMBOARD.squads[s.id] = nil
end
function squad_class:get_squad_community() return self.faction end
function squad_class:npc_count() return #self.members end
function squad_class:name() return self.faction .. "_sim_squad_" .. self.id end
function squad_class:section_name() return self.faction .. "_sim_squad_novice" end
function squad_class:squad_members()
  local i = 0
  return function() i = i + 1; local m = self.members[i]; return m and {id = m} end
end
function squad_class:remove_npc(id)
  for i, m in ipairs(self.members) do if m == id then table.remove(self.members, i); break end end
  objects[id] = nil
  self.deaths = (self.deaths or 0) + 1
  if #self.members == 0 then release(self) end
end
function squad_class:remove_squad() release(self) end

local function squad(faction, n, x, z, opts)
  opts = opts or {}
  serial = serial + 1
  local s = setmetatable({id = serial, is_squad = true, faction = faction, members = {}, _pos = V(x, 0, z),
    registered_in_simultaion = true, online = false, m_game_vertex_id = 1, current_action = opts.action or 0,
    current_target_id = opts.target, assigned_target_id = opts.target, period = opts.period or 25000,
    next_update = opts.phase or 0}, squad_meta)
  if opts.no_current_target then s.current_target_id = nil end
  for _ = 1, n do serial = serial + 1; s.members[#s.members + 1] = serial; objects[serial] = {id = serial} end
  objects[s.id] = s
  SIMBOARD.squads[s.id] = s
  return s
end

-- A road of game-graph vertices from (x0, z) to (x1, z), spaced edge_min..edge_max; the squad stands on the last
-- vertex it reached (CALifeGraphRegistry::change sets o_Position to the vertex point).
local function road(x0, x1, z, edge_min, edge_max)
  local pts, dir = {x0}, x1 >= x0 and 1 or -1
  local x = x0
  while (x1 - x) * dir > 0 do
    x = x + dir * math.random(edge_min, edge_max)
    if (x1 - x) * dir < 0 then x = x1 end
    pts[#pts + 1] = x
  end
  return {pts = pts, z = z, dir = dir}
end
local function walk(s, r, speed, t0)
  s.route, s.speed, s.t_start = r, speed or 3, t0 or 0
end
local function move(s)
  local r = s.route
  if not r or rawget(s, "__gw_released") then return end
  local walked = s.speed * math.max(0, now - s.t_start) / 1000
  local x = r.pts[1]
  for i = 2, #r.pts do
    if math.abs(r.pts[i] - r.pts[1]) <= walked then x = r.pts[i] else break end
  end
  s._pos = V(x, 0, r.z)
end

local function in_fight(s)
  local m = rawget(s, "sim_combat_manager")
  return m ~= nil and not m.disbanded
end

-- runs the world until `until_ms`; every 5 s the engine moves all squads, each squad gets its script update by its
-- own period. stop(t) ends the run early
local function run(list, until_ms, stop)
  local step = 1000
  local next_move = 0
  while now <= until_ms do
    if now >= next_move then
      for _, s in ipairs(list) do move(s) end
      next_move = now + 5000
    end
    for _, s in ipairs(list) do
      if not rawget(s, "__gw_released") and now >= s.next_update then
        s.next_update = now + s.period
        move(s)
        sim_offline_control.squad_on_update(s)
      end
    end
    if stop and stop() then return true end
    now = now + step
  end
  return false
end

local function reset()
  now, objects, logs = 0, {}, {}
  SIMBOARD.squads = {}
  meta = {}
  sim_offline_control.ocs_power_table = {}
  sim_offline_control.squads_by_level = {}
end
set_enemies("csky", "stalker")
set_enemies("csky", "bandit")
set_enemies("stalker", "bandit")

-- 1. head-on pass on a road: the fight must start -----------------------------------------------------------------
local function pass_trials(lateral, trials, period, speed)
  local hits = 0
  for t = 1, trials do
    reset()
    math.randomseed(base_seed * 1000 + t)
    local a = squad("csky", 5, 0, 0, {target = 1, period = period, phase = math.random(0, period)})
    local b = squad("stalker", 5, 1500, lateral, {target = 2, period = period, phase = math.random(0, period)})
    walk(a, road(0, 1500, 0, 25, 90), speed or 3, 0)
    walk(b, road(1500, 0, lateral, 25, 90), speed or 3, 0)
    if run({a, b}, 400000, function() return in_fight(a) or in_fight(b) end) then hits = hits + 1 end
  end
  return hits / trials
end
local head_on = pass_trials(20, 200, 25000)
local offset50 = pass_trials(50, 200, 25000)
local slow = pass_trials(20, 200, 60000)
-- time_factor 20 of the working copy (alife.ltx): offline squads walk 6 m/s of real time
local fast = pass_trials(20, 200, 25000, 6)
local fast50 = pass_trials(50, 200, 25000, 6)
local fast_slow = pass_trials(20, 200, 60000, 6)
report[#report + 1] = string.format("head-on rate %.2f, 50 m apart %.2f, updates every 60 s %.2f", head_on, offset50, slow)
report[#report + 1] = string.format("time_factor 20 (6 m/s): head-on %.2f, 50 m apart %.2f", fast, fast50)
check(head_on >= 0.98, "1a a head-on pass on one road starts a fight (updates every 25 s)", string.format("%.2f", head_on))
check(offset50 >= 0.95, "1b passing 50 m apart starts a fight", string.format("%.2f", offset50))
check(slow >= 0.95, "1c with updates every 60 s too", string.format("%.2f", slow))
check(fast >= 0.95 and fast50 >= 0.95, "1d with time_factor 20 (6 m/s offline)", string.format("%.2f / %.2f", fast, fast50))
check(fast_slow >= 0.95, "1e 6 m/s and updates every 60 s", string.format("%.2f", fast_slow))

-- 2. walking past a garrison that stands at its point --------------------------------------------------------------
local function garrison_trials(lateral, trials)
  local hits = 0
  for t = 1, trials do
    reset()
    math.randomseed(base_seed * 2000 + t)
    local g = squad("stalker", 4, 700, lateral, {target = 3, action = 1, phase = math.random(0, 25000)})
    local a = squad("csky", 5, 0, 0, {target = 1, phase = math.random(0, 25000)})
    walk(a, road(0, 1500, 0, 25, 90), 3, 0)
    if run({a, g}, 600000, function() return in_fight(a) or in_fight(g) end) then hits = hits + 1 end
  end
  return hits / trials
end
local garrison = garrison_trials(55, 200)
report[#report + 1] = string.format("garrison 55 m off the road %.2f", garrison)
check(garrison >= 0.95, "2 a squad passing 55 m from a garrison fights it", string.format("%.2f", garrison))

-- 3. no false meeting: one crossing passed 45 s apart (never closer than ~95 m at the same time). Updates every
-- 60 s, so both paths since the last update cross each other on the map - only the time tells them apart
do
  local starts = 0
  for t = 1, 100 do
    reset()
    math.randomseed(base_seed * 3000 + t)
    local a = squad("csky", 5, 0, 0, {target = 1, period = 60000, phase = math.random(0, 60000)})
    local b = squad("stalker", 5, 600, -735, {target = 2, period = 60000, phase = math.random(0, 60000)})
    walk(a, road(0, 1200, 0, 8, 12), 3, 0)
    local old_move = move
    move = function(s)
      if s ~= b then return old_move(s) end
      local z = -735 + 3 * now / 1000
      b._pos = V(600, 0, math.floor(z / 10) * 10)
    end
    if run({a, b}, 500000, function() return in_fight(a) or in_fight(b) end) then starts = starts + 1 end
    move = old_move
  end
  check(starts <= 2, "3 squads crossing one place 45 s apart do not start a fight", starts .. "/100")
end

-- 4. fight length: 5 against 5 of equal strength standing 40 m apart ----------------------------------------------
local function fight_length(period, seed)
  reset()
  math.randomseed(seed)
  local a = squad("csky", 5, 0, 0, {target = 1, period = period, phase = math.random(0, period)})
  local b = squad("stalker", 5, 40, 0, {target = 2, period = period, phase = math.random(0, period)})
  local started
  local ended = run({a, b}, 3600000, function()
    if not started and (in_fight(a) or in_fight(b)) then started = now end
    return started and not in_fight(a) and not in_fight(b) and
      (rawget(a, "__gw_released") or rawget(b, "__gw_released")) and true or false
  end)
  return ended and (now - started) / 1000 or math.huge, a, b
end
for _, period in ipairs({25000, 60000}) do
  local total, worst, n = 0, 0, 20
  for i = 1, n do
    local len = fight_length(period, base_seed * 4000 + i + period)
    total, worst = total + len, math.max(worst, len)
  end
  local avg = total / n
  report[#report + 1] = string.format("5v5 updates every %d s: average %.0f s, longest %.0f s", period / 1000, avg, worst)
  check(avg <= (period == 25000 and 75 or 130) and worst <= (period == 25000 and 150 or 240),
    string.format("4 a 5v5 fight ends in about a minute (updates every %d s)", period / 1000),
    string.format("avg %.0f s, max %.0f s", avg, worst))
end

-- 5. the winner goes on to its own target after the fight ---------------------------------------------------------
do
  local _, a, b = fight_length(25000, base_seed * 5000 + 1)
  local winner = rawget(a, "__gw_released") and b or a
  local home = winner == a and 1 or 2
  check(not in_fight(winner) and winner.assigned_target_id == home,
    "5 the winner leaves the fight with its old target", "target " .. tostring(winner.assigned_target_id))
end

-- 6. several squads in one fight, the target of one is wiped out: the fight must still end -------------------------
do
  local ended_all, n = 0, 20
  for i = 1, n do
    reset()
    math.randomseed(base_seed * 6000 + i)
    local a = squad("csky", 5, 0, 0, {target = 1, phase = 0})
    local e = squad("csky", 5, 30, 0, {target = 1, phase = 7000})
    local b = squad("stalker", 1, 20, 20, {target = 2, phase = 3000})
    local c = squad("stalker", 5, 50, 10, {target = 2, phase = 15000})
    local list = {a, e, b, c}
    local ok = run(list, 1800000, function()
      local any = false
      for _, s in ipairs(list) do if not rawget(s, "__gw_released") and in_fight(s) then any = true end end
      local wiped_side = (rawget(a, "__gw_released") and rawget(e, "__gw_released")) or
        (rawget(b, "__gw_released") and rawget(c, "__gw_released"))
      return wiped_side and not any
    end)
    if ok then ended_all = ended_all + 1 end
  end
  check(ended_all == n, "6 a fight of four squads ends with one side wiped out", ended_all .. "/" .. n)
end

-- 7. a squad that entered a fight without current_target_id can fight again later ----------------------------------
do
  reset()
  math.randomseed(base_seed * 7000)
  local a = squad("csky", 5, 0, 0, {target = 1, phase = 0, no_current_target = true})
  local b = squad("stalker", 1, 30, 0, {target = 2, phase = 5000})
  run({a, b}, 120000)
  if not rawget(b, "__gw_released") then b:remove_squad() end
  local c = squad("bandit", 3, 40, 0, {target = 3, phase = now + 2000})
  local fought = run({a, c}, now + 120000, function() return in_fight(a) or in_fight(c) end)
  check(fought, "7 after a fight entered without current_target_id the squad fights the next enemy")
end

-- 8. a packed garrison kills the last member: the update must not touch the released squad -------------------------
do
  reset()
  math.randomseed(base_seed * 8000)
  local smart = {id = 77, is_smart = true, position = V(10, 0, 0)}
  function smart:name() return "smart_77" end
  objects[77] = smart
  meta[77] = {{faction = "stalker", power = 500, npc_count = 5, section = "stalker_sim_squad_master"}}
  local a = squad("csky", 1, 0, 0, {target = 1, phase = 0})
  local ok, err = pcall(run, {a}, 60000, function() return rawget(a, "__gw_released") end)
  check(ok and rawget(a, "__gw_released"), "8 a squad wiped by a packed garrison is not touched afterwards",
    ok and "" or tostring(err))
end

-- 9. leader deaths caused by packed enemies use the same leader event path as live squad fights ------------------
do
  GetString = function(s) return s == 'st_leader_offline_sim_attribution_msg' and '%s %s %s' or s end
  strformat = string.format
  db = {actor_binder = {leaders_tbl = {}}}
  ui_pda_factions_tab = {leaders = {csky = {dead = false}}}
  ui_mm_faction_editor.GetLeaderName = function() return 'Leader_Name' end
  ui_mm_faction_editor.GetName = function(f) return f end
  local events, news = {}, {}
  gm_faction_leaders_events_after_dead = {startEvent = function(npc, who) events[#events + 1] = {npc = npc, who = who} end}
  utils.news = function(_, msg) news[#news + 1] = msg end
  IsLeaderSquad = function(s) return s.leader == true end
  gm_faction_leaders = module('gm_faction_leaders')

  local rolls = setmetatable({random = function(_, high) return high and 30 or 1 end}, {__index = math})
  sim_offline_control.math = rolls
  for _, case in ipairs({{leader = true, count = 1}, {leader = true, count = 2}, {leader = false, count = 1}}) do
    reset()
    events, news = {}, {}
    ui_pda_factions_tab.leaders.csky.dead = false
    local smart = {id=77, is_smart=true, position=V(10,0,0)}
    function smart:name() return 'smart_77' end
    objects[77] = smart
    meta[77] = {{faction='stalker', power=500, npc_count=5, section='stalker_sim_squad_master'}}
    local s = squad('csky', case.count, 0, 0, {target=1})
    s.leader = case.leader
    for i, id in ipairs(s.members) do
      local member = objects[id]
      local leader = case.leader and i == 1
      function member:section_name() return leader and 'csky_leader' or 'csky_regular' end
      function member:character_community() return 'csky' end
      function member:character_name() return leader and 'Leader_Name' or 'Other' end
    end
    -- One roll is enough even for the non-last-member case.
    axr_main.config.r_value = function(_, _, option, _, default)
      return option == 'meta_combat_rolls_per_update' and 1 or default
    end
    sim_offline_control.squad_on_update(s)
    local expected = case.leader and 1 or 0
    check(s.deaths == 1 and #events == expected and (ui_pda_factions_tab.leaders.csky.dead == true) == case.leader and
      (not case.leader or (events[1].who ~= nil and events[1].who:id() == -1 and
        events[1].who:character_community() == 'stalker' and news[1]:match('stalker$'))),
      string.format('9 packed kill leader=%s members=%d', tostring(case.leader), case.count))
  end
  sim_offline_control.math = nil
  -- A live combat loss still provides the actual server object for the killer.
  reset()
  local killer = squad('stalker', 1, 0, 0)
  function killer:commander_id() return self.members[1] end
  local victim = squad('csky', 1, 0, 0)
  victim.leader = true
  local member = objects[victim.members[1]]
  function member:section_name() return 'csky_leader' end
  function member:character_community() return 'csky' end
  function member:character_name() return 'Leader_Name' end
  events, news = {}, {}
  sim_offline_control.ocs_power_table[killer.id] = 500
  local manager = sim_combat_manager.sim_combat_manager()
  manager:register(victim, killer.id)
  manager:register(killer, victim.id)
  manager:exchange(victim, killer)
  check(#events == 1 and events[1].who == objects[killer.members[1]] and news[1]:match('stalker$'),
    '9 legacy live-killer event retains server object')
end

-- 10. severe ALife starvation (90-120s periods, 140m edges): must detect passes and finish 5v5 -------------------------
do
  reset()
  math.randomseed(base_seed + 10)
  local a = squad("csky", 5, 0, 0, {target = 1, period = 100000, phase = 0})
  local b = squad("stalker", 5, 1200, 15, {target = 2, period = 110000, phase = 15000})
  walk(a, road(0, 1200, 0, 120, 145), 3, 0)
  walk(b, road(1200, 0, 15, 120, 145), 3, 0)
  local started = run({a, b}, 360000, function() return in_fight(a) or in_fight(b) end)
  check(started, "10 starved 100s updates over 140m edges still catch head-on pass")
  local done = run({a, b}, now + 350000, function() return not in_fight(a) and not in_fight(b) end)
  check(done and (rawget(a, "__gw_released") or rawget(b, "__gw_released")),
    "10 starved 5v5 finishes via MAX_ROLLS_PER_UPDATE catch-up without stalling")
end

-- 11. mutant alliance loop immunity + strict 30m mutant engagement radius ----------------------------------------
do
  reset()
  set_enemies("stalker", "monster")
  set_enemies("monolith", "monster")
  xr_combat_ignore = {faction_mutant_alliance = {monolith = true}}
  local mono = squad("monolith", 4, 0, 0, {target = 1})
  local mon = squad("monster", 3, 15, 0, {target = 2})
  sim_offline_control.squad_on_update(mono)
  sim_offline_control.squad_on_update(mon)
  check(not in_fight(mono) and not in_fight(mon),
    "11 faction_mutant_alliance prevents monolith vs monster offline fight loop")

  -- Non-allied human vs monster must respect 30m trigger even though relations are -4000
  reset()
  local h = squad("stalker", 4, 0, 0, {target = 1})
  local m_far = squad("monster", 2, 50, 0, {target = 2})
  sim_offline_control.squad_on_update(h)
  sim_offline_control.squad_on_update(m_far)
  check(not in_fight(h) and not in_fight(m_far), "11 monster vs human 50m apart stays below 30m threshold")
  m_far._pos = V(20, 0, 0)
  sim_offline_control.squad_on_update(h)
  sim_offline_control.squad_on_update(m_far)
  check(in_fight(h) and in_fight(m_far), "11 monster vs human 20m apart engages properly")
  xr_combat_ignore = nil
end

-- 12. chimera power tier & human wounded-squad rank scaling --------------------------------------------------------
do
  reset()
  sim_tables.squads_power_by_rank = {
    stalker = {novice = 12, veteran = 35},
    monster = {novice = 5},
  }
  local chimera = squad("monster", 1, 0, 0)
  function chimera:section_name() return "simulation_chimera_squad" end
  local rookie = squad("stalker", 4, 0, 0)
  function rookie:section_name() return "stalker_sim_squad_novice" end
  local vet3 = squad("stalker", 3, 0, 0)
  function vet3:section_name() return "stalker_sim_squad_veteran" end
  local vet1 = squad("stalker", 1, 0, 0)
  function vet1:section_name() return "stalker_sim_squad_veteran" end
  local p_ch = sim_offline_control.calculate_squad_power(chimera)
  local p_rk = sim_offline_control.calculate_squad_power(rookie)
  local p_v3 = sim_offline_control.calculate_squad_power(vet3)
  local p_v1 = sim_offline_control.calculate_squad_power(vet1)
  check(p_ch >= p_rk, string.format("12 chimera power (%d) competes with rookie squad (%d)", p_ch, p_rk))
  check(p_v1 <= p_v3 - 10, string.format("12 1-man veteran (%d) loses rank edge vs full 3-man (%d)", p_v1, p_v3))
  sim_tables.squads_power_by_rank = {}
end

-- 13. 3v1 novice vs stronger elite avoids 3x self-damage inversion -------------------------------------------------
do
  local allies_wins, tries = 0, 40
  sim_tables.squads_power_by_rank = {bandit = {novice = 15}, dolg = {advanced = 25}}
  for t = 1, tries do
    reset()
    math.randomseed(base_seed * 500 + t)
    local b1 = squad("bandit", 5, 0, 0, {target = 1, period = 10000})
    local b2 = squad("bandit", 5, 5, 0, {target = 1, period = 10000})
    local b3 = squad("bandit", 5, 10, 0, {target = 1, period = 10000})
    function b1:section_name() return "bandit_sim_squad_novice" end
    function b2:section_name() return "bandit_sim_squad_novice" end
    function b3:section_name() return "bandit_sim_squad_novice" end
    local d = squad("dolg", 5, 15, 0, {target = 2, period = 10000})
    function d:section_name() return "dolg_sim_squad_advanced" end
    set_enemies("bandit", "dolg")
    run({b1, b2, b3, d}, 240000, function()
      return rawget(d, "__gw_released") or (rawget(b1, "__gw_released") and rawget(b2, "__gw_released") and rawget(b3, "__gw_released"))
    end)
    if rawget(d, "__gw_released") then allies_wins = allies_wins + 1 end
  end
  check(allies_wins >= 25, string.format("13 3 novice squads (15 men) overwhelm 1 advanced squad (5 men): %d/%d", allies_wins, tries))
  sim_tables.squads_power_by_rank = {}
end

-- 14. protected squads (companion, story ID, shielded, service) stay immune to offline combat ----------------------
do
  reset()
  axr_companions = {companion_squads = {}}
  get_object_story_id = function(id) return id == 999001 and "story_test" or nil end
  local attacker = squad("bandit", 5, 0, 0, {target = 1})
  local comp = squad("stalker", 3, 5, 0, {target = 1})
  axr_companions.companion_squads[comp.id] = true
  local shielded = squad("stalker", 3, 5, 0, {target = 1}); shielded.gw_shielded = true
  local trader = squad("stalker", 2, 5, 0, {target = 1}); function trader:section_name() return "stalker_trader" end
  local story_sq = squad("stalker", 3, 5, 0, {target = 1})
  objects[999001] = story_sq.members[1]; story_sq.members[1] = 999001
  sim_offline_control.squad_on_update(attacker)
  sim_offline_control.squad_on_update(comp)
  sim_offline_control.squad_on_update(shielded)
  sim_offline_control.squad_on_update(trader)
  sim_offline_control.squad_on_update(story_sq)
  check(not in_fight(comp) and not in_fight(shielded) and not in_fight(trader) and not in_fight(story_sq),
    "14 companion, gw_shielded, _trader, and story-ID squads never enter offline combat")
  axr_companions = nil; get_object_story_id = nil
end

-- 15. meta_combat time clock blocks 0ms double rolls & real garrison unpack trims to damaged npc_count ------------
do
  reset()
  local smart = {id = 88, is_smart = true, position = V(10, 0, 0)}
  function smart:name() return "smart_88" end
  objects[88] = smart
  meta[88] = {{faction = "bandit", power = 20, npc_count = 3, section = "bandit_sim_squad_novice"}}
  local attacker = squad("csky", 4, 15, 0, {target = 88})
  local rolls_seen = 0
  local saved_dmg = sim_garrison_pack.damage_meta_entry
  sim_garrison_pack.damage_meta_entry = function(sm, idx) rolls_seen = rolls_seen + 1; return false end
  local rolls_math = setmetatable({random = function(_, high) return high and 70 or 1 end}, {__index = math})
  sim_offline_control.math = rolls_math
  now = 10000
  sim_offline_control.squad_on_update(attacker)
  local first_rolls = rolls_seen
  now = 10050
  sim_offline_control.squad_on_update(attacker)
  check(first_rolls >= 1 and rolls_seen == first_rolls,
    string.format("15 synchronous 50ms follow-up update triggers zero extra meta rolls (%d == %d)", rolls_seen, first_rolls))
  sim_offline_control.math = nil
  sim_garrison_pack.damage_meta_entry = saved_dmg

  -- Test real sim_garrison_pack spawn_from_meta_entry trim on unpack
  local real_pack_env = setmetatable({
    alife_object = function(id) return objects[id] end,
    IsSmart = IsSmart, IsSquad = IsSquad, game_graph = game_graph,
    game = {get_game_time = function() return 0 end},
    sim_squad = {create_squad = function(sm, fac, _, sec) return squad(fac, 4, 10, 0) end},
    sim_offline_control = sim_offline_control,
    system_ini = system_ini, axr_main = axr_main,
    utils = utils, SIMBOARD = SIMBOARD, RegisterScriptCallback = function() end,
  }, {__index = _G})
  setfenv(assert(loadfile(scripts .. "/sim_garrison_pack.script")), real_pack_env)()
  reset()
  objects[89] = {id = 89, is_smart = true, position = V(10, 0, 0), name = function() return "smart_89" end}
  real_pack_env.insert_meta_entry(objects[89], {faction = "stalker", power = 20, npc_count = 2, section = "stalker_sim_squad_novice"})
  local restored = real_pack_env.restore_meta_squad(objects[89], 1)
  check(restored ~= nil and restored:npc_count() == 2,
    "15 restore_meta_squad trims freshly spawned 4-man squad down to damaged entry.npc_count=2")
end

-- 16. absorb() merges two separate active offline combat managers when bridged -------------------------------------
do
  reset()
  local a = squad("csky", 4, 0, 0, {target = 1})
  local b = squad("stalker", 4, 10, 0, {target = 2})
  local c = squad("csky", 4, 5, 0, {target = 3})
  local d = squad("bandit", 4, 12, 0, {target = 4})
  sim_offline_control.squad_on_update(a)
  sim_offline_control.squad_on_update(b)
  sim_offline_control.squad_on_update(c)
  sim_offline_control.squad_on_update(d)
  local m_left = a.sim_combat_manager
  local m_right = c.sim_combat_manager
  check(m_left ~= nil and m_right ~= nil, "16 setup created fights")
  -- Bridge b and c explicitly if not already merged
  sim_offline_control.set_sim_combat_manager(b, c, 5)
  check(a.sim_combat_manager == c.sim_combat_manager and (rawequal(m_left, m_right) or m_left.disbanded or m_right.disbanded),
    "16 overlapping bridged fights absorb into one manager without dual-manager lock")
end

-- 17. disengage grace prevents instant re-lock, specified_power_add saves/loads & rebuild_squads_by_level --------
do
  reset()
  now = 20000
  local pda_sq = squad("csky", 4, 0, 0, {target = 1})
  local foe_sq = squad("bandit", 4, 20, 0, {target = 2})
  pda_sq.gw_ocs_disengage_until = now + 30000
  sim_offline_control.squad_on_update(pda_sq)
  sim_offline_control.squad_on_update(foe_sq)
  check(not in_fight(pda_sq), "17 gw_ocs_disengage_until grace prevents immediate PDA-redirect re-lock")
  sim_offline_control.specified_power_add[pda_sq.id] = 42
  local m_data = {}
  local saved_cbs = {}
  local saved_reg = RegisterScriptCallback
  RegisterScriptCallback = function(name, fn) saved_cbs[name] = fn end
  local soc2 = module("sim_offline_control")
  soc2.on_game_start()
  RegisterScriptCallback = saved_reg
  soc2.specified_power_add[pda_sq.id] = 42
  saved_cbs.save_state(m_data)
  soc2.specified_power_add = {}
  saved_cbs.load_state(m_data)
  check(soc2.specified_power_add[pda_sq.id] == 42, "17 specified_power_add persists across save_state/load_state")
  soc2.squads_by_level = {}
  soc2.rebuild_squads_by_level()
  check(soc2.squads_by_level[1] and soc2.squads_by_level[1][pda_sq.id] == true,
    "17 rebuild_squads_by_level repopulates level index right after load")
end

-- 18. numbers help but do not cancel rank: full garrison of 5 squads against squads coming one by one (2026-12-28) --
do
  local boost = {army = 15, csky = 9}
  local saved_boost = ui_mm_faction_editor.GetFactionBoost
  ui_mm_faction_editor.GetFactionBoost = function(f) return boost[f] or 9 end
  local ranks = {novice = 25, nachunaushu = 27, legend = 37}
  sim_tables.squads_power_by_rank = {army = ranks, csky = ranks}
  set_enemies("army", "csky")
  local function ranked(faction, rank, target, phase)
    local s = squad(faction, 3, 0, 0, {target = target, phase = phase})
    function s:section_name() return faction .. "_sim_squad_" .. rank end
    return s
  end
  local function storm(faction, rank, def_faction, def_rank, waves, seed)
    reset()
    math.randomseed(seed)
    local garrison = {}
    for i = 1, 5 do
      garrison[i] = ranked(def_faction, def_rank, 1, math.random(0, 25000))
      garrison[i].current_action = 1
    end
    local function men()
      local n = 0
      for _, g in ipairs(garrison) do if not rawget(g, "__gw_released") then n = n + g:npc_count() end end
      return n
    end
    for _ = 1, waves do
      local a = ranked(faction, rank, 1, now + math.random(0, 3000))
      local list = {a}
      for _, g in ipairs(garrison) do list[#list + 1] = g end
      run(list, now + 1200000, function() return rawget(a, "__gw_released") or men() == 0 end)
      if men() == 0 then return true end
      now = now + 60000
    end
    return false
  end
  local tries, strong, weak = 100, 0, 0
  for t = 1, tries do
    if storm("army", "legend", "csky", "nachunaushu", 3, base_seed * 900 + t) then strong = strong + 1 end
    if storm("csky", "novice", "army", "legend", 3, base_seed * 901 + t) then weak = weak + 1 end
  end
  check(strong >= 40 and strong <= 90,
    string.format("18 three legend squads one by one take a full experienced base: %d/%d", strong, tries))
  check(weak == 0, string.format("18 three novice squads never take a full legend base: %d/%d", weak, tries))

  -- The same bonus against a packed garrison of equal power: 1 squad against 5 entries needs a roll of 55 (bonus 5),
  -- against 2 entries 54 (bonus 4, as before the cap was lowered).
  local rolls = {{54, false, 5}, {55, true, 5}, {53, false, 2}, {54, true, 2}}
  for _, r in ipairs(rolls) do
    reset()
    local smart = {id = 77, is_smart = true, position = V(10, 0, 0)}
    function smart:name() return "smart_77" end
    objects[77] = smart
    local a = ranked("army", "legend", 1, 0)
    local p = sim_offline_control.calculate_squad_power(a)
    meta[77] = {}
    for i = 1, r[3] do meta[77][i] = {faction = "csky", power = p, npc_count = 3, section = "csky_sim_squad_legend"} end
    sim_offline_control.math = setmetatable({random = function(_, high) return high and r[1] or 1 end}, {__index = math})
    sim_offline_control.squad_on_update(a)
    check((#meta[77] == r[3] - 1) == r[2] and (a.deaths == nil) == r[2],
      string.format("18 packed garrison %d to 1: roll %d %s", r[3], r[1], r[2] and "wins" or "loses"))
  end
  sim_offline_control.math = nil
  ui_mm_faction_editor.GetFactionBoost = saved_boost
  sim_tables.squads_power_by_rank = {}
end

-- 19. Kruglov and Vasilyev hold the scientists' bunker on Yantar, so they fight offline like its garrison (2026-12-28) --
do
  set_enemies("army", "ecolog")
  local function meet(section)
    reset()
    local story = {}
    get_object_story_id = function(id) return story[id] end
    local s = squad("ecolog", 1, 0, 0, {target = 1})
    s.current_action = 1
    function s:section_name() return section end
    story[s.id] = section
    for m in s:squad_members() do story[m.id] = section .. "_npc" end
    local list = {s}
    for i = 1, 4 do list[i + 1] = squad("army", 5, 10, 0, {target = 1, phase = i * 1000}) end
    run(list, now + 1200000, function() return rawget(s, "__gw_released") end)
    get_object_story_id = nil
    return rawget(s, "__gw_released") == true
  end
  check(meet("yan_ecolog_kruglov_squad") and meet("yan_ecolog_vasilyev_squad"),
    "19 Kruglov and Vasilyev can be beaten offline, the bunker can change hands")
  check(not meet("yan_ecolog_semenov_squad"), "19 other story squads stay protected")
end

for _, line in ipairs(report) do print("     " .. line) end
os.exit(fails == 0 and 0 or 1)

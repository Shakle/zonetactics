-- The detailed combat log (gw_combat_log.script): what it writes about every fighter, and that it only reads.
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_combat_log.lua

arg = arg or {}
if not arg[1] then arg[1] = "gamedata/scripts/gw_squad_combat.script" end
if not arg[2] then arg[2] = "gamedata/configs/ai_tweaks/gw_squad_combat.ltx" end

local base_dir = (arg[0] and arg[0]:match("^(.*/)")) or "macos-native/tests/gw_squad_combat/"
local _orig_getenv = os.getenv
os.getenv = function(k)
  if k == "SIM_SMART_COVER" then return "1" end
  return _orig_getenv(k)
end
dofile(base_dir .. "sim_dynamics.lua")
os.getenv = _orig_getenv

local F = assert(GW_COMBAT_FIXTURE, "GW_COMBAT_FIXTURE missing")
local M, N, db = F.M, F.N, F.db
move.walk, move.run, move.stand = 0, 1, 2
local MOVES = {assault = 1, assault_fire = 1, sneak_run = 1, raid = 0, raid_fire = 0, sneak = 0, sneak_fire = 0}
state_lib = {states = setmetatable({}, {__index = function(_, name) return {movement = MOVES[name] or move.stand} end})}
function N:movement_type() return self.tmt or MOVES[self.state] or move.stand end
function N:target_movement_type() return self.tmt or MOVES[self.state] or move.stand end
function N:set_movement_type() end
function N:set_item() end
function N:motivation_action_manager() return {initialized = function() return true end, current_action_id = function() return 1 end} end
function N:is_weapon_going_to_be_strapped() return false end
function N:target_mental_state() return 0 end
function N:target_body_state() return 1 end
function N:get_visual_name() return "actors\\stalker_neutral\\stalker_neutral_1" end
gw_squad_combat = M
object = {idle = 0}
state_mgr_goap = {operators = {}}
state_mgr_weapon = {weapon_locked = function() return false end}
local idle = function() end
local pose = {set_state = idle, set_control = idle, states = {}}
local planner = {initialized = function() return false end}
local real_device = device
device = function()
  local dev = type(real_device) == "function" and real_device() or {}
  return setmetatable({cam_pos = F.vec(0, 0)}, {__index = dev})
end
level.name = level.name or function() return "l01_escape" end
level.get_time_hours, level.get_time_minutes = function() return 11 end, function() return 5 end

-- The module gets its own callback list: the fixture keeps only one function per event, and that one is the combat's
local events = {}
local log = setmetatable({RegisterScriptCallback = function(name, fn) events[name] = fn end}, {__index = _G})
local chunk = assert(loadfile((arg[1]:match("^(.*/)") or "") .. "gw_combat_log.script"))
setfenv(chunk, log)
chunk()

-- Two fights are comparable only with the same ids and the same clock: the combat spreads its work by both
local function upvalue(fn, value)
  for i = 1, 20 do
    local name, old = debug.getupvalue(fn, i)
    if not name then break end
    if type(old) == "number" then
      if value then debug.setupvalue(fn, i, value) end
      return old
    end
  end
  error("the fixture has changed")
end
local first_id, first_time = upvalue(F.fresh_id), nil

local serial, passed = 320000, 0
local function fight(seconds, with_log, each)
  first_time = first_time or upvalue(F.time)
  upvalue(F.fresh_id, first_id)
  upvalue(F.time, first_time)
  F.reset(); F.Q.reset(); F.SC.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
  gw_combat_log = with_log and log or nil
  M.on_game_start()
  math.randomseed(11)
  local x, home = serial, F.fresh_id()
  F.smarts[home] = {is_smart = true, owning_faction = "csky", position = F.vec(x, 0), name = function() return "esc_atp" end}
  local squad, men = F.squad("post", x, 0, 4, 1, home)
  local _, foes = F.enemies(x, 55, 4)
  F.walls({{x - 7, 4.3, x + 7, 4.3, 3.2}})
  F.engage(men, foes)
  for i, n in ipairs(men) do
    n.pos = F.vec(x - 3 + 2 * i, 0)
    db.storage[n:id()].state_mgr = setmetatable({animation = pose, animstate = pose, planner = planner, set_state = idle,
      invalidate_caches = idle, flush_updates = idle}, {__index = function(_, key)
      if key == "target_state" then return n.state end
      if key == "__last_planner_update" then return F.time() - 200 end
    end})
  end
  local from, track, start = #F.logs(), {}, F.time()
  while F.time() - start < seconds * 1000 do
    if each then each(men, foes, F.time() - start) end
    F.tick(men, 250)
    if with_log then events.actor_on_update() end
    for _, n in ipairs(men) do
      track[#track + 1] = string.format("%s %s %.2f %.2f %s", tostring(n.state), tostring(n.dest and n.dest - 0), n.pos.x - x, n.pos.z, tostring(n.wants))
    end
  end
  return {men = men, foes = foes, from = from, track = track, home = F.smarts[home]}
end

local function lines(from, text)
  local found = {}
  for i = from + 1, #F.logs() do
    local s = F.logs()[i]
    if s:find("[gw_combat_log]", 1, true) and s:find(text, 1, true) then found[#found + 1] = s end
  end
  return found
end

local function silence(seconds)
  for _ = 1, seconds do F.advance(1000); events.actor_on_update() end
end

local function case(name, fn) serial = serial + 2500; fn(); passed = passed + 1; print("PASS " .. name) end

case("1_who_fights_and_what_each_man_does", function()
  local w = fight(25, true)
  local start = lines(w.from, "fight starts: squad ")
  assert(#start == 1 and start[1]:find("at point esc_atp (csky)", 1, true), "one line about the squad, with the owner of its point")
  assert(#lines(w.from, " enters the fight of ") == 4, "one line for every man")
  local card = lines(w.from, " enters the fight of ")[1]
  for _, part in ipairs({"rank 6000", "suit stalker_neutral_1", "wpn_ak74", "health 100", "camera ", "post none"}) do
    assert(card:find(part, 1, true), "the card has no '" .. part .. "': " .. card)
  end
  local status = lines(w.from, " men: ")
  assert(#status >= 2 and #status <= 4, "one line for a squad in 10 s, got " .. #status)
  assert(select(2, status[1]:gsub("enemy %d+m[+-] hp", "")) == 4, "every man is in it: " .. status[1])
  assert(status[1]:find("%[gw_combat_log%] %d+%.%d%d squad"), "every line has the time")
end)

case("2_time_without_the_order_is_counted", function()
  local w = fight(20, true, function(men) men[1].tmt, men[1].frozen = move.stand, true end)
  silence(45)
  local own = assert(lines(w.from, "- " .. w.men[1]:name():gsub("^sim_default_", ""))[1], "a line about each man")
  local mate = lines(w.from, "- " .. w.men[2]:name():gsub("^sim_default_", ""))[1]
  assert(tonumber(own:match("stuck (%d+)")) >= 30, "a frozen man is seen at once: " .. own)
  assert(mate:find("stuck 0,", 1, true), "his neighbour is fine: " .. mate)
end)

case("3_shots_hits_and_deaths", function()
  local w = fight(12, true, function(men, foes, at)
    if at == 5000 then men[1].ammo[1] = 25 end
    if at == 6000 then men[1].ammo[1] = 30 end
    if at == 7000 then
      foes[1].weapon_name = "wpn_pkm"
      events.npc_on_hit_callback(men[2], 0.3, nil, foes[1], 1)
      events.npc_on_hit_callback(men[2], 0.3, nil, foes[1], 1)
      events.npc_on_hit_callback(men[2], 0.3, nil, foes[2], 1)
      events.npc_on_hit_callback(men[3], 0.1, nil, men[1], 1)
      events.npc_on_hit_callback(foes[1], 0.3, nil, men[1], 1)
      events.npc_on_death_callback(men[2], foes[1])
      events.npc_on_death_callback(foes[1], men[1])
      men[2].dead = true
    end
  end)
  local killed = lines(w.from, "killed: ")
  assert(#killed == 2, "both deaths are written")
  local short = function(n) return (n:name():gsub("^sim_default_", "")) end
  assert(killed[1]:find("killed: " .. short(w.men[2]) .. " (", 1, true) and killed[1]:find("wpn_pkm", 1, true), killed[1])
  assert(killed[1]:find(short(w.foes[1]) .. " x2, " .. short(w.foes[2]) .. " x1", 1, true), "who hit him: " .. killed[1])
  assert(killed[2]:find("not in a squad fight", 1, true), killed[2])
  assert(#lines(w.from, "friendly fire: " .. short(w.men[3])) == 1, "a hit on a friend is written")
  w.home.owning_faction = "army"
  silence(45)
  local total = assert(lines(w.from, "fight over: ")[1], "the total of the fight")
  for _, part in ipairs({"at point esc_atp (army)", "fighters 4, killed 1,", "shots 5, reloads 1, hits 1, kills 1, taken 4, friendly 1,"}) do
    assert(total:find(part, 1, true), "the total has no '" .. part .. "': " .. total)
  end
  local n = #F.logs()
  silence(45)
  assert(#lines(n, "fight over") == 0, "a fight is closed once")
end)

case("4_where_the_player_is", function()
  local n = #F.logs()
  db.actor = {id = function() return 0 end, alive = function() return true end, health = 0.75, position = function() return F.vec(10, 20) end,
    level_vertex_id = function() return 77 end, active_item = function() return nil end}
  silence(62)
  db.actor = nil
  local own = lines(n, "player: ")
  assert(#own >= 1 and #own <= 2, "once a minute while nobody fights, got " .. #own)
  for _, part in ipairs({"l01_escape", "at 10,0,20, vertex 77", "health 75", "no weapon", "game time 11:05", "squads fighting 0"}) do
    assert(own[1]:find(part, 1, true), "no '" .. part .. "' in: " .. own[1])
  end
end)

case("5_an_error_in_the_log_does_not_stop_the_fight", function()
  local w = fight(8, true, function(men, _, at)
    if at == 4000 then men[1].get_visual_name = nil; men[1].movement_type = nil; log.squad("x", men, {}, F.time()) end
  end)
  assert(#lines(w.from, "switched off after an error") == 1, "the reason is written once")
  local last = F.scheme(w.men[1])
  assert(last.active and w.men[1].state, "he goes on fighting")
end)

case("6_off_means_silent", function()
  local w = fight(8, true, function(_, _, at) if at == 0 then events = {actor_on_update = events.actor_on_update}; M.set_debug(false) end end)
  events.actor_on_update()
  assert(#lines(w.from, "") == 0, "no lines without the debug log")
  assert(events.npc_on_hit_callback == nil, "and no callbacks")
  M.set_debug(true)
end)

case("7_the_log_changes_nothing_in_the_fight", function()
  local a = fight(40, false)
  local b = fight(40, true)
  assert(#a.track == #b.track and #a.track > 0)
  for i = 1, #a.track do assert(a.track[i] == b.track[i], "step " .. i .. ": " .. a.track[i] .. " / " .. b.track[i]) end
end)

case("8_the_log_goes_on_when_the_player_is_dead", function()
  local w = fight(12, true, function() events.actor_on_update = idle end) -- his updates have stopped
  for _ = 1, 45 do F.advance(1000); events.npc_on_update() end
  assert(#lines(w.from, "fight over: ") >= 1, "the totals are written without him")
end)

print(string.format("ALL COMBAT LOG TESTS PASSED (%d/%d)", passed, passed))

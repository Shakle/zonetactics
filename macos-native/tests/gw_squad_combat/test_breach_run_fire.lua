-- Fire on the run in a base breach (execute_entry, FIGHT.breach_run_fire): a breacher who sees the enemy ahead fires
-- beyond move_fire_dist like a fighter on an ordinary bound, and saves most of the magazine for the entrance.
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_breach_run_fire.lua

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
local M, Q, SC = F.M, F.Q, F.SC

local function find_upvalue(fn, target_name, seen, depth)
  seen, depth = seen or {}, depth or 0
  if type(fn) ~= "function" or seen[fn] or depth > 3 then return nil end
  seen[fn] = true
  for i = 1, 80 do
    local n, v = debug.getupvalue(fn, i)
    if not n then break end
    if n == target_name then return v end
    if type(v) == "function" then
      local found = find_upvalue(v, target_name, seen, depth + 1)
      if found ~= nil then return found end
    end
  end
end

local roles_tbl = assert(find_upvalue(M.get_role, "roles"))
local hit_at_tbl = assert(find_upvalue(M.action_squad_combat.execute, "hit_at"))
local FIGHT = assert(find_upvalue(M.evaluator_squad_combat.evaluate, "FIGHT"))
assert(FIGHT.breach_run and FIGHT.breach_run.on == true, "breach_run_fire must be on by default")

local passed = 0
local serial = 160000
local function case(name, fn)
  F.reset()
  Q.reset()
  SC.reset()
  F.walls({})
  F.roofs({})
  F.heights(nil)
  F.native_rays(true)
  serial = serial + 2500
  fn(serial)
  passed = passed + 1
  print("PASS " .. name)
end

-- A breacher runs from (x, 0) to the door at (x, 30); the enemy stands at (ex, ez) and is seen.
local function setup(x, ex, ez, opts)
  opts = opts or {}
  local hid = F.fresh_id()
  F.smarts[hid] = {id = hid, is_smart = true, owning_faction = "bandit", position = F.vec(x, 30), props = {base = 1}}
  local sq, men = F.squad("brf" .. hid, x, 0, 2, 0)
  sq.current_action = 0
  sq.assigned_target_id = hid
  local _, foes = F.enemies(ex, ez, 1)
  F.engage(men, foes)
  local a, foe = men[1], foes[1]
  a.pos, men[2].pos = F.vec(x, 0), opts.mate or F.vec(x - 12, -6)
  a.can_see = true
  foe.pos = F.vec(ex, ez)
  a.ammo[1] = opts.ammo or 30
  local entry_vid = level.vertex_id(F.vec(x, 36))
  local r = {
    role = "move", anchor = entry_vid, objective_push = true,
    entry = {
      vid = entry_vid, stage_vid = level.vertex_id(F.vec(x, 30)), started = true, base_breach = opts.breach ~= false, quick = true,
      door_pos = F.vec(x, 30), focus = foe.pos, until_at = F.time() + 20000,
      squad = sq.id, order = hid, center = F.vec(x, 30), home = hid,
    },
    expire = F.time() + 20000,
  }
  roles_tbl[a:id()] = r
  hit_at_tbl[a:id()] = opts.hit_ms and F.time() - opts.hit_ms or nil
  return {a = a, foe = foe, r = r, sc = F.scheme(a)}
end

-- One tick (50 ms) of the entry at the running speed of 3.6 m/s.
local function tick(w, see)
  if see == nil then see = true end
  w.a.can_see = see
  assert(w.sc.act:execute_entry(w.a, w.r, w.foe, see, w.foe.pos, F.time()) == true, "the breach must go on")
  assert(w.r.entry and not w.r.entry.done, "the entry must not be cancelled")
  local state = tostring(w.a.state)
  assert(state == "assault" or state == "assault_fire", "a breacher keeps running, got " .. state)
  F.advance(50)
  w.a.pos = F.vec(w.a.pos.x, w.a.pos.z + 0.18)
  return state == "assault_fire", w.a.target and w.a.target.look_object == w.foe
end

-- Runs the entry for ms, returns the time of the first burst after the start (nil: silent), and whether he always faced the enemy
local function run(w, ms)
  local t0, first, faced = F.time(), nil, true
  while F.time() - t0 <= ms do
    local fires, looks = tick(w)
    faced = faced and looks
    if fires and not first then first = F.time() - 50 - t0 end
  end
  return first, faced
end

case("1_enemy_ahead_at_54m_fires_on_the_run_after_a_look", function(x)
  local w = setup(x, x, 54)
  local first, faced = run(w, 1800)
  assert(first and first >= 900 and first <= 1000, "first burst after 0.9 s of view, got " .. tostring(first))
  assert(faced, "he must face the enemy on the run before the burst too")
end)

case("2_view_timer_restarts_after_the_enemy_is_lost", function(x)
  local w = setup(x, x, 54)
  assert(run(w, 1200), "setup: he fires")
  for _ = 1, 11 do tick(w, false) end
  local first = run(w, 1500)
  assert(first and first >= 900, "a new view starts the delay again, got " .. tostring(first))
end)

case("3_side_enemy_does_not_turn_the_runner", function(x)
  local w = setup(x, x + 45, 20)
  local first, faced = run(w, 1800)
  assert(not first and not faced, "beyond 45 deg he runs on: a side run is almost twice slower")
end)

case("4_no_fire_through_a_friend", function(x)
  local w = setup(x, x, 50, {mate = F.vec(x, 28)})
  assert(not run(w, 1800), "a friend in the lane holds the fire")
end)

case("5_most_of_the_magazine_is_kept_for_the_entrance", function(x)
  local w = setup(x, x, 50, {ammo = 21})
  local first, faced = run(w, 1800)
  assert(not first and faced, "70% of the magazine or less: he runs on in silence and faces the enemy")
  w.a.ammo[1] = 22
  assert(tick(w), "one round above the reserve: he fires")
  w.a.ammo[1] = 5
  w.foe.pos = F.vec(x, w.a.pos.z + 20)
  assert(tick(w), "near the entrance the last rounds are used as before")
end)

case("6_firefight_working_range_and_short_delay", function(x)
  local w = setup(x, x, 64)
  assert(not run(w, 1800), "a calm breacher does not fire beyond 55 m")
  w = setup(x + 1000, x + 1000, 64, {hit_ms = 2600})
  local first = run(w, 1000)
  assert(first and first >= 250 and first <= 350, "under fire: working range after 0.25 s, got " .. tostring(first))
end)

case("7_ordinary_entry_and_switch_keep_the_old_rule", function(x)
  local w = setup(x, x, 50, {breach = false})
  local first, faced = run(w, 1800)
  assert(not first and not faced, "an ordinary entry is unchanged")
  FIGHT.breach_run.on = false
  w = setup(x + 1000, x + 1000, 50)
  first, faced = run(w, 1800)
  FIGHT.breach_run.on = true
  assert(not first and not faced, "breach_run_fire = false: silent beyond move_fire_dist as before")
end)

print(string.format("ALL BREACH RUN FIRE TESTS PASSED (%d cases)", passed))

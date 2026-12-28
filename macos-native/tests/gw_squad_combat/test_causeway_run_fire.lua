-- Fire on the run on an open walkway one cell wide (FIGHT.causeway_silent): a fighter crossing it fires at an enemy
-- ahead, on an entry and on an ordinary bound, instead of running in silence until the enemy is within 4-6 m.
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_causeway_run_fire.lua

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
local FIGHT = assert(find_upvalue(M.evaluator_squad_combat.evaluate, "FIGHT"))
assert(FIGHT.causeway_fire == true, "causeway_run_fire must be on by default")

local passed = 0
local serial = 260000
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
  F.water({})
  passed = passed + 1
  print("PASS " .. name)
end

-- A dry walkway one cell wide along x from z = 2 to z = 40 with water on both sides, the fighter stands on it at z = 10.
local function setup(x, ex, ez, opts)
  opts = opts or {}
  F.advance(250) -- the positions of friends for safe_lane are indexed every 200 ms
  F.water({{x - 40, 2, x - 0.45, 40}, {x + 0.45, 2, x + 40, 40}})
  local hid = F.fresh_id()
  F.smarts[hid] = {id = hid, is_smart = true, owning_faction = "bandit", position = F.vec(x, 48), props = {base = 1}}
  local sq, men = F.squad("cwf" .. hid, x, 0, 2, 0)
  sq.current_action = 0
  sq.assigned_target_id = hid
  local _, foes = F.enemies(ex, ez, 1)
  F.engage(men, foes)
  local a, foe = men[1], foes[1]
  a.pos, men[2].pos = F.vec(x, 10), opts.mate or F.vec(x - 6, -6)
  a.can_see = true
  a.ammo[1] = 30
  foe.pos = F.vec(ex, ez)
  assert(FIGHT.nav.open_causeway(a.pos, a:level_vertex_id()), "setup: the fighter stands on an open walkway")
  local far_bank = level.vertex_id(F.vec(x, 42))
  local r = {role = "move", anchor = far_bank, expire = F.time() + 20000}
  if opts.bound then
    local st = F.scheme(a).st
    st.vid, st.anchor, st.kind = far_bank, far_bank, "open"
  else
    r.objective_push = true
    r.entry = {
      vid = level.vertex_id(F.vec(x, 48)), stage_vid = far_bank, started = true, base_breach = opts.breach or nil, quick = opts.breach or nil,
      door_pos = F.vec(x, 42), focus = foe.pos, until_at = F.time() + 20000,
      squad = sq.id, order = hid, center = F.vec(x, 42), home = hid,
    }
  end
  roles_tbl[a:id()] = r
  return {a = a, foe = foe, r = r, act = F.scheme(a).act, bound = opts.bound, mate = men[2]}
end

-- One tick (50 ms) at the running speed of 3.6 m/s; returns whether he fires. He must never stop on the walkway.
local function tick(w)
  if w.bound then
    w.act:move_to_cover(w.a, w.r, w.foe, true, w.foe.pos, F.time())
  else
    assert(w.act:execute_entry(w.a, w.r, w.foe, true, w.foe.pos, F.time()) == true, "the entry must go on")
    assert(w.r.entry and not w.r.entry.done, "the entry must not be cancelled")
  end
  local state = tostring(w.a.state)
  assert(state == "assault" or state == "assault_fire", "he keeps running on the walkway, got " .. state)
  F.advance(50)
  w.a.pos = F.vec(w.a.pos.x, w.a.pos.z + 0.18)
  return state == "assault_fire"
end

-- Runs for ms, returns the time of the first burst after the start (nil: silent)
local function run(w, ms)
  local t0, first = F.time(), nil
  while F.time() - t0 <= ms do
    if tick(w) and not first then first = F.time() - 50 - t0 end
  end
  return first
end

case("1_entry_fires_at_an_enemy_ahead", function(x)
  local first = run(setup(x, x + 4, 40), 1500)
  assert(first and first <= 100, "30 m ahead: he fires at once, got " .. tostring(first))
end)

case("2_bound_fires_at_an_enemy_ahead", function(x)
  local first = run(setup(x, x + 4, 40, {bound = true}), 1500)
  assert(first and first <= 100, "30 m ahead: he fires at once, got " .. tostring(first))
end)

case("3_side_enemy_does_not_turn_the_runner", function(x)
  assert(not run(setup(x, x + 26, 22), 1000), "entry: beyond 45 deg he runs on, a side run is almost twice slower")
  F.water({})
  assert(not run(setup(x + 1000, x + 1026, 22, {bound = true}), 1000), "bound: the same")
end)

case("4_no_fire_through_a_friend_ahead_on_the_walkway", function(x)
  for i, bound in ipairs({false, true}) do
    local x1 = x + (i - 1) * 1000
    F.water({})
    local w = setup(x1, x1, 40, {mate = F.vec(x1, 22), bound = bound})
    assert(not run(w, 1000), "a friend in the lane holds the fire")
    w.mate.pos = F.vec(x1 - 6, -6)
    F.advance(250)
    assert(run(w, 100), "the lane is clear: he fires")
  end
end)

case("5_breach_over_a_walkway_fires_beyond_move_fire_dist", function(x)
  local first = run(setup(x, x, 60, {breach = true}), 1500)
  assert(first and first >= 900 and first <= 1000, "50 m ahead: after 0.9 s of view as on open ground, got " .. tostring(first))
end)

case("6_switch_keeps_the_old_rule", function(x)
  FIGHT.causeway_fire = false
  local ok, err = pcall(function()
    assert(not run(setup(x, x + 4, 40), 1500), "entry: silent")
    F.water({})
    assert(not run(setup(x + 500, x + 504, 40, {bound = true}), 1500), "bound: silent")
    F.water({})
    assert(not run(setup(x + 1000, x + 1000, 60, {breach = true}), 1500), "breach: silent")
    F.water({})
    assert(run(setup(x + 1500, x + 1500, 15.5), 200), "entry: he fires within 6 m as before")
    F.water({})
    assert(run(setup(x + 2000, x + 2000, 13.5, {bound = true}), 100), "bound: he fires within 4 m as before")
  end)
  FIGHT.causeway_fire = true
  assert(ok, err)
end)

print(string.format("ALL CAUSEWAY RUN FIRE TESTS PASSED (%d cases)", passed))

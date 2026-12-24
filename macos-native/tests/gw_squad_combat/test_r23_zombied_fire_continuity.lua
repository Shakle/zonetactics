-- Round 23 regression tests: zombied fire continuity & anti-stare
--   1. R23_1_open_visible_zombied_15m_side_pillar_fires
--   2. R23_2_blocked_crouch_stands_immediately_against_zombied_despite_dwell
--   3. R23_3_zombied_press_never_ducks_or_hides_when_pinned
--   4. R23_4_entry_doorway_and_corner_step_fire_at_close_zombied
--   5. R23_5_fire_watch_preserves_idle_ms_on_target_switch_before_first_shot
--   6. R23_6_fast_lane_blocked_shift_for_zombied
--
-- Usage:
--   SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/test_r23_zombied_fire_continuity.lua
assert(os.getenv("SIM_SMART_COVER") == "1", "requires SIM_SMART_COVER=1")

arg[1] = arg[1] or "gamedata/scripts/gw_squad_combat.script"
arg[2] = arg[2] or "gamedata/configs/ai_tweaks/gw_squad_combat.ltx"
local base = arg[0]:match("^(.*/)") or ""
dofile(os.getenv("FIXTURE") or (base .. "sim_dynamics.lua"))

local F = assert(GW_COMBAT_FIXTURE)
local M = F.M
local Q = F.Q

local function find_upvalue(fn, target_name, seen, depth)
  seen, depth = seen or {}, depth or 0
  if type(fn) ~= "function" or seen[fn] or depth > 6 then return nil end
  seen[fn] = true
  for i = 1, 90 do
    local n, v = debug.getupvalue(fn, i)
    if not n then break end
    if n == target_name then return v end
    if type(v) == "function" then
      local found = find_upvalue(v, target_name, seen, depth + 1)
      if found ~= nil then return found end
    end
  end
end

local FIGHT = assert(find_upvalue(M.on_game_start, "FIGHT"))
local roles_tbl = assert(find_upvalue(M.get_role, "roles"))
local hit_at_tbl = assert(find_upvalue(M.on_game_start, "hit_at"))

local passed = 0
local serial = 60000
local function case(name, fn)
  F.reset()
  Q.reset()
  F.routes(nil)
  F.walls({})
  F.roofs({})
  F.heights(nil)
  F.water({})
  F.native_rays(true)
  serial = serial + 2000
  fn(serial)
  F.routes(nil)
  F.walls({})
  F.roofs({})
  F.heights(nil)
  F.water({})
  passed = passed + 1
  print("PASS " .. name)
end

local function make_zomb(foe)
  foe.faction = "zombied"
  foe.character_community = function() return "zombied" end
end

local function setup_settled(n, foe, role_name, kind, stand_flag)
  local sc = F.scheme(n)
  local lvid = n:level_vertex_id()
  local tg = F.time()
  roles_tbl[n:id()] = { role = role_name or "cover", anchor = lvid, target_id = foe:id(), expire = tg + 15000 }
  sc.st.vid = lvid
  sc.st.anchor = lvid
  sc.st.anchor_role = role_name or "cover"
  sc.st.enemy_id = foe:id()
  sc.st.kind = kind or "open"
  sc.st.shielded = (kind == "window" or kind == "corner") and true or nil
  sc.st.at_cover = true
  sc.st.phase = "peek"
  sc.st.phase_until = tg + 5000
  sc.st.peek_started_at = tg
  sc.st.check_at = tg + 20000
  sc.st.stay_until = tg + 20000
  sc.st.fire_stand = stand_flag
  sc.st.posture_dwell_until = tg + 2500
  sc.st.muzzle_blocked_since = nil
  n.ammo[1] = 30
  n.can_see = true
  return sc
end

case("R23_1_open_visible_zombied_15m_side_pillar_fires", function(x)
  local _, men = F.squad("r23_pillar", x, 0, 1, 0)
  local _, foes = F.enemies(x, 15, 1)
  local n, foe = men[1], foes[1]
  make_zomb(foe)
  n.pos = F.vec(x, 0)
  foe.pos = F.vec(x, 15)
  -- Side pillar 1.2m ahead at x+0.19 (~9 deg off center): blocks wide +-11 deg muzzle_clear, clear on center ray
  F.walls({ { x + 0.19, 1.2, x + 0.45, 1.2, 3.0 } })
  F.engage(men, foes)
  F.advance(300)
  assert(FIGHT.center_muzzle_clear(n:position(), foe:position(), true) == true, "center ray must be clear")
  assert(FIGHT.fire_from(n:position(), foe:position(), true) == true, "fire_from must be clear")
  assert(FIGHT.window_fire_clear(n:position(), foe:position(), true, false) == false,
    "precondition: wide +-11 deg window_fire_clear must clip side pillar")
  local sc = setup_settled(n, foe, "cover", "open", true)
  n.body = move.standing
  sc.act:execute()
  assert(n.state == "threat_fire", "open visible zombied at 15m must fire threat_fire instead of staring: " .. tostring(n.state))
end)

case("R23_2_blocked_crouch_stands_immediately_against_zombied_despite_dwell", function(x)
  local _, men = F.squad("r23_stand", x, 0, 1, 0)
  local _, foes = F.enemies(x, 18, 1)
  local n, foe = men[1], foes[1]
  make_zomb(foe)
  n.pos = F.vec(x, 0)
  foe.pos = F.vec(x, 18)
  -- Low wall at 2m blocks crouched muzzle (0.85m) while standing (1.4m) is clear
  F.walls({ { x - 8, 2, x + 8, 2, 1.05 } })
  F.engage(men, foes)
  F.advance(300)
  local sc = setup_settled(n, foe, "cover", "open", false)
  n.body = move.crouch
  sc.act:execute()
  assert(sc.st.fire_stand == true, "against zombied at 18m must stand up immediately despite posture_dwell_until")
  assert(n.state == "threat_fire", "standing fighter against visible zombied must fire threat_fire: " .. tostring(n.state))

  -- Verify calm 30m non-zombied human still honors posture_dwell_until
  local foe_h = foes[1]
  foe_h.faction = "bandit"
  foe_h.character_community = function() return "bandit" end
  foe_h.pos = F.vec(x, 30)
  sc = setup_settled(n, foe_h, "cover", "open", false)
  n.body = move.crouch
  sc.act:execute()
  assert(sc.st.fire_stand == false, "calm 30m non-zombied human must still honor posture_dwell_until")
end)

case("R23_3_zombied_press_never_ducks_or_hides_when_pinned", function(x)
  local _, men = F.squad("r23_press", x, 0, 1, 0)
  local _, foes = F.enemies(x, 18, 1)
  local n, foe = men[1], foes[1]
  make_zomb(foe)
  n.pos = F.vec(x, 0)
  foe.pos = F.vec(x, 18)
  n.health = 0.85
  F.engage(men, foes)
  F.advance(300)
  local tg = F.time()
  local sc = setup_settled(n, foe, "cover", "window", true)
  n.body = move.standing
  -- Simulate incoming zombied pressure / hit
  Q.note_shooter(n, foe, tg, false, true)
  hit_at_tbl[n:id()] = tg
  sc.act:on_hit(n, roles_tbl[n:id()], foe:position(), tg, foe, true)
  assert(sc.st.phase == "peek", "on_hit against close visible zombied must NOT duck when healthy")

  -- Force phase=hide while loaded -> zomb_press breaks back into peek and fires
  sc.st.phase = "hide"
  sc.st.phase_until = tg + 3000
  sc.st.safe_until = tg + 3000
  sc.st.min_hide_until = tg + 3000
  sc.st.check_at = tg + 20000
  sc.act:execute()
  assert(sc.st.phase == "peek", "loaded healthy fighter must break out of hide against close visible zombied")
  assert(n.state == "threat_fire" or n.state == "hide_fire",
    "must fire threat_fire or crouched hide_fire instead of hide_na: " .. tostring(n.state))

  -- Empty magazine must still hide/reload
  n.ammo[1] = 0
  sc.st.phase = "peek"
  sc.st.phase_until = tg + 5000
  sc.act:execute()
  assert(sc.st.phase == "hide" or n.state == "hide_na" or n.state == "sneak_run", "empty mag must still hide to reload")
end)

case("R23_4_entry_doorway_and_corner_step_fire_at_close_zombied", function(x)
  local sq, men = F.squad("r23_entry_fire", x, 0, 1, 0)
  local _, foes = F.enemies(x, 6, 1)
  local n, foe = men[1], foes[1]
  make_zomb(foe)
  n.pos = F.vec(x, 0)
  foe.pos = F.vec(x, 6)
  -- 1.1m wide doorway at z=1.2m (walls x-10..x-0.55 and x+0.55..x+10)
  F.walls({
    { x - 10, 1.2, x - 0.55, 1.2, 3.0 },
    { x + 0.55, 1.2, x + 10, 1.2, 3.0 },
  })
  F.engage(men, foes)
  F.advance(300)
  local tg = F.time()
  local entry_vid = level.vertex_in_direction(n:level_vertex_id(), F.vec(0, 1), 3)
  local sc = F.scheme(n)
  sc.st.vid = entry_vid
  sc.st.at_cover = nil
  n.ammo[1] = 30
  n.can_see = true
  roles_tbl[n:id()] = {
    role = "move",
    anchor = entry_vid,
    target_id = foe:id(),
    expire = tg + 10000,
    entry = { vid = entry_vid, door_pos = F.vec(x, 1.2), center = F.vec(x, 3), started = true, quick = true, home = -1,
      until_at = tg + 10000, squad = sq.id, order = sq.assigned_target_id },
  }
  local handled = sc.act:execute_entry(n, roles_tbl[n:id()], foe, true, foe:position(), tg)
  assert(handled == true, "execute_entry should drive doorway entry")
  assert(n.state == "assault_fire" or n.state == "raid_fire",
    "entry through doorway with visible zombied 6m ahead must fire: " .. tostring(n.state))

  -- Corner peek step at 10m against zombied with side jambs
  F.walls({
    { x - 10, 1.2, x - 0.55, 1.2, 3.0 },
    { x + 0.55, 1.2, x + 10, 1.2, 3.0 },
  })
  foe.pos = F.vec(x, 10)
  local lvid = n:level_vertex_id()
  local peek_vid = level.vertex_in_direction(lvid, F.vec(1, 0), 1)
  sc = setup_settled(n, foe, "cover", "corner", true)
  sc.st.peek_vid = peek_vid
  sc.st.vid = lvid
  n.body = move.standing
  sc.act:execute()
  assert(n.state == "raid_fire" or n.state == "threat_fire",
    "corner peek step at 10m against visible zombied must fire: " .. tostring(n.state))
end)

case("R23_5_fire_watch_preserves_idle_ms_on_target_switch_before_first_shot", function(x)
  local _, men = F.squad("r23_fw", x, 0, 1, 0)
  local _, foes = F.enemies(x, 18, 2)
  local n, f1, f2 = men[1], foes[1], foes[2]
  make_zomb(f1); make_zomb(f2)
  F.engage(men, foes)
  F.advance(300)
  local tg = F.time()
  local sc = setup_settled(n, f1, "cover", "open", true)
  local w = n:active_item()
  sc.st.fire_watch = { enemy = f1:id(), weapon = w:id(), idle_ms = 1200, retries = 1, last_shot_at = nil, eligible = true, at = tg - 400 }
  local sample_fn = assert(find_upvalue(sc.act.execute, "sample_fire_watch"))
  local fw = sample_fn(sc.st, n, f2, tg, { shot_at = nil, round_at = nil })
  assert(fw.enemy == f2:id(), "fire_watch must update enemy id")
  assert(fw.idle_ms == 1200 and fw.retries == 1, "fire_watch must preserve idle_ms and retries before first shot")
  -- Once a shot WAS fired (last_shot_at ~= nil), switching enemy resets cleanly
  fw.last_shot_at = tg - 500
  local fw2 = sample_fn(sc.st, n, f1, tg + 200, { shot_at = nil, round_at = nil })
  assert(fw2.idle_ms == 0 and fw2.retries == 0, "after last_shot_at ~= nil, switching enemy must reset fire_watch")
end)

case("R23_6_fast_lane_blocked_shift_for_zombied", function(x)
  local _, men = F.squad("r23_lane", x, 0, 2, 0)
  local _, foes = F.enemies(x, 14, 1)
  local n, mate, foe = men[1], men[2], foes[1]
  make_zomb(foe)
  n.pos = F.vec(x, 0)
  mate.pos = F.vec(x, 3) -- directly blocks firing lane
  foe.pos = F.vec(x, 14)
  F.engage(men, foes)
  F.advance(300)
  local tg = F.time()
  local sc = setup_settled(n, foe, "cover", "open", true)
  n.body = move.standing
  sc.st.lane_blocked_since = tg - 460 -- > 450ms zombied dwell, < 1200ms human dwell
  sc.st.lane_shift_at = 0
  local old_vid = n:level_vertex_id()
  sc.act:execute()
  assert(sc.st.vid ~= old_vid, "blocked lane against visible zombied must sidestep after 450ms")
end)

print(string.format("OK %d/%d", passed, passed))

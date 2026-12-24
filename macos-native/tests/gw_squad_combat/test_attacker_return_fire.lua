-- Regression tests for prompt attacker return fire under incoming fire,
-- move_to_cover standing raid_fire fallback & wide look, push_breach pinned return fire,
-- assault WPN_hit / direct-shot reveal, duck blind-hit anti-lock, from_rx fire_stand preservation,
-- and <=2m un-entered SmartCover abort under fresh hit / answering.
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_attacker_return_fire.lua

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

local passed = 0
local serial = 120000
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
  F.walls({})
  F.roofs({})
  F.heights(nil)
  passed = passed + 1
  print("PASS " .. name)
end

local function is_firing(npc)
  return npc.state ~= nil and npc.state:find("_fire", 1, true) ~= nil
end

-- 1. Pinned/hit mover with clear shot answers fire promptly instead of 7s blind escape_until
case("1_attacker_take_cover_no_7s_flight_and_uphill_answer", function(x)
  -- Wall 9m behind attacker would previously lure take_cover into a 7s escape_until flight
  F.walls({{x - 6, -9, x + 6, -9, 3.0}})
  local _, men = F.squad("att1", x, 0, 2, 0)
  local _, foes = F.enemies(x, 22, 1)
  F.engage(men, foes)
  local a = men[1]
  a.pos = F.vec(x, 0)
  a.can_see = true
  foes[1].pos = F.vec(x, 22)
  foes[1].pos.y = 0.8 -- uphill >= 0.5m would also suppress answer on role=="move" when not pinned

  local tgt_vid = level.vertex_id(F.vec(x, 12))
  roles_tbl[a:id()] = {
    role = "move", anchor = tgt_vid, objective_push = true,
    expire = F.time() + 6000,
  }
  local sc = F.scheme(a)
  sc.st.vid = tgt_vid
  sc.st.kind = "open"
  sc.st.at_cover = nil

  -- Hit attacker from uphill enemy
  hit_at_tbl[a:id()] = F.time()
  Q.on_hit(a, foes[1], F.time())
  sc.act:execute()

  assert(not sc.st.escape_until or (sc.st.escape_until - F.time()) <= 1800,
    "attacker with clear shot must never enter 7s escape_until flight: " .. tostring(sc.st.escape_until))
  assert(is_firing(a),
    "pinned/hit uphill attacker with clear shot must return fire immediately, got " .. tostring(a.state))
end)

-- 2. Repeated unseen-shooter hits in duck() do not keep st.phase == "hide" locked for 2-4s indefinitely
case("2_duck_unseen_hit_anti_lock_and_cap", function(x)
  local _, men = F.squad("att2", x, 0, 2, 0)
  local _, foes = F.enemies(x, 25, 1)
  F.engage(men, foes)
  local a = men[1]
  roles_tbl[a:id()] = {role = "move", anchor = a:level_vertex_id(), expire = F.time() + 6000}
  local sc = F.scheme(a)
  sc.st.vid = a:level_vertex_id()
  sc.st.kind = "open"
  sc.st.at_cover = true

  local t0 = F.time()
  sc.act:duck(t0, 3500, nil)
  assert(sc.st.phase == "hide", "first unseen hit enters hide")
  assert(sc.st.phase_until - t0 <= 950,
    "healthy attacker unseen duck delay must be capped <=950ms, got " .. tostring(sc.st.phase_until - t0))

  -- Second hit 400ms later must NOT push safe_until / phase_until back by 3.5s
  F.advance(400)
  local first_until = sc.st.phase_until
  sc.act:duck(F.time(), 3500, nil)
  assert(sc.st.phase_until == first_until,
    "repeated unseen hit during cooldown must NOT re-extend hide lock")
end)

-- 3. Preserve st.fire_stand across from_rx finalize() -> initialize() transitions
case("3_preserve_fire_stand_across_from_rx", function(x)
  local _, men = F.squad("att3", x, 0, 2, 0)
  local a = men[1]
  local sc = F.scheme(a)
  local vid = a:level_vertex_id()
  sc.st.vid = vid
  sc.st.kind = "open"
  sc.st.at_cover = true
  sc.st.anchor = vid
  sc.st.fire_stand = true

  db.storage[a:id()].rx_dont_shoot = true
  sc.act:finalize()
  assert(sc.st.rx_fire_stand == true, "finalize on rx_dont_shoot must save rx_fire_stand")

  db.storage[a:id()].rx_dont_shoot = nil
  sc.act:initialize()
  assert(sc.st.fire_stand == true,
    "initialize from_rx must preserve st.fire_stand instead of wiping to nil")
end)

-- 4. move_to_cover under fire: 0ms long return fire, standing raid_fire fallback over low berm, & wide flank/rear look
case("4_move_to_cover_raid_fire_fallback_and_rear_look", function(x)
  -- Low 1.05m wall blocks crouched 0.85m muzzle ahead while standing 1.4m clears over it
  F.walls({{x - 4, 1.5, x + 4, 1.5, 1.05}})
  local _, men = F.squad("att4", x, 0, 2, 0)
  local _, foes = F.enemies(x, 38, 1) -- > 28m move_fire_sqr: relies on long_cover_fire!
  F.engage(men, foes)
  local a = men[1]
  a.pos = F.vec(x, 0)
  a.can_see = true

  local dest_vid = level.vertex_id(F.vec(x, 10))
  local sc = F.scheme(a)
  sc.st.vid = dest_vid
  sc.st.kind = "open"
  sc.st.at_cover = nil
  local r = {role = "move", anchor = dest_vid, expire = F.time() + 6000}
  roles_tbl[a:id()] = r

  -- Hit / under_fire at 38m behind low wall: tick 0 must immediately use standing "raid_fire" (not "sneak_run" or 250ms stall)
  hit_at_tbl[a:id()] = F.time()
  Q.on_hit(a, foes[1], F.time())
  sc.act:move_to_cover(a, r, foes[1], true, foes[1].pos, F.time())
  assert(a.state == "raid_fire",
    "under_fire mover blocked at crouch height over low wall must promote sneak_fire -> raid_fire on tick 0, got " .. tostring(a.state))

  -- Flank/rear unseen attacker: moving East while hit from West (-x), not seeing shooter -> keep look on shooter
  F.walls({})
  local rear_foe = foes[1]
  rear_foe.pos = F.vec(x - 25, 0)
  a.pos = F.vec(x, 0)
  a.can_see = false
  sc.st.vid = level.vertex_id(F.vec(x + 12, 0))
  sc.st.see_move_at, sc.st.see_move_seen_at = nil, nil
  sc.act:move_to_cover(a, r, rear_foe, false, rear_foe.pos, F.time())
  assert(a.target and a.target.look_position ~= nil,
    "under_fire unseen mover shot from rear/flank must orient look toward shooter instead of clearing look=nil")
end)

-- 5. execute_entry / push_breach under fire returns fire beyond 28m and keeps look when blocked; pinned entry not stuck in threat_na
case("5_push_breach_and_entry_under_fire", function(x)
  local hid = F.fresh_id()
  F.smarts[hid] = {id = hid, is_smart = true, owning_faction = "bandit", position = F.vec(x, 12), props = {base = 1}}
  local sq, men = F.squad("att5", x, 0, 2, 0)
  sq.current_action = 0
  sq.assigned_target_id = hid
  local _, foes = F.enemies(x, 36, 1) -- > 28m move_fire_sqr, <= 65m rifle effective_range
  F.engage(men, foes)
  local a = men[1]
  a.pos = F.vec(x, 0)
  a.can_see = true
  local stage_vid = level.vertex_id(F.vec(x, 12))
  local entry_vid = level.vertex_id(F.vec(x, 18))
  local r = {
    role = "move", anchor = entry_vid, objective_push = true,
    entry = {
      vid = entry_vid, stage_vid = stage_vid, started = true, base_breach = true,
      door_pos = F.vec(x, 12), focus = foes[1].pos, until_at = F.time() + 10000,
      squad = sq.id, order = hid, center = F.vec(x, 12), home = hid,
    },
    expire = F.time() + 6000,
  }
  roles_tbl[a:id()] = r
  hit_at_tbl[a:id()] = F.time()
  Q.on_hit(a, foes[1], F.time())

  local sc = F.scheme(a)
  local ran = sc.act:execute_entry(a, r, foes[1], true, foes[1].pos, F.time())
  assert(ran == true and is_firing(a),
    "push_breach / execute_entry under fire at 36m (>28m) must return fire, got " .. tostring(a.state))

  -- Pinned non-push entry with clear answer_posture at 17064 must return fire instead of silent threat_na
  a.can_see = true
  r.entry = {
    vid = entry_vid, started = false, focus = foes[1].pos, until_at = F.time() + 10000,
    squad = sq.id, order = hid, center = F.vec(x, 12), home = hid,
  }
  sc.st.at_cover, sc.st.safe_refuge, sc.st.returning_fire = nil, nil, nil
  sc.st.cover_search_at = F.time() + 3000 -- force take_cover -> return_fire() or answer path
  sc.act:execute()
  assert(is_firing(a),
    "pinned r.entry with clear firing line must return fire rather than sitting in threat_na, got " .. tostring(a.state))
end)

-- 6. Assault WPN_hit 10-14m radius & unshielded direct WPN_shoot burst reveal via make_object_visible_somewhen
case("6_assault_wpn_hit_15m_and_direct_shot_reveal", function(x)
  local prev_gw = rawget(_G, "gw_squad_combat")
  _G.gw_squad_combat = M
  local ok6, err6 = pcall(function()
    local hid = F.fresh_id()
    F.smarts[hid] = {id = hid, is_smart = true, owning_faction = "bandit", position = F.vec(x, 120), props = {base = 1}}
    local sq, men = F.squad("att6", x, 0, 2, 0)
    sq.current_action = 0
    sq.assigned_target_id = hid
    sq.gw_order_target, sq.gw_order_at = hid, F.time()
    local _, foes = F.enemies(x, 45, 1)
    local shooter = foes[1]
    shooter.gun_state = 12
    shooter.direction = function() return F.vec(0, -1) end

    local revealed = {}
    local a = men[1]
    a.can_see = false
    a.make_object_visible_somewhen = function(_, who) revealed[who:id()] = (revealed[who:id()] or 0) + 1 end

    -- Near-miss WPN_hit at 12m (dist_sqr = 144, inside xr_danger's 15m assault limit)
    F.callbacks.npc_on_hear_callback(a, shooter:id(), "WPN_hit", 12 ^ 2, 1.0, F.vec(x + 12, 0))
    assert(M.under_fire_from(a, shooter) == true and (revealed[shooter:id()] or 0) >= 1,
      "assault squad receiving WPN_hit at 12m must mark under_fire_from and reveal shooter")

    -- Unshielded direct aimed WPN_shoot burst on a fresh attacking squad at 40m must reveal shooter
    local sq2, men2 = F.squad("att6b", x + 150, 0, 1, 0)
    sq2.current_action = 0
    sq2.assigned_target_id = hid
    sq2.gw_order_target, sq2.gw_order_at = hid, F.time()
    local _, foes2 = F.enemies(x + 150, 40, 1)
    local shooter2 = foes2[1]
    shooter2.gun_state = 12
    shooter2.direction = function() return F.vec(0, -1) end
    local b = men2[1]
    b.can_see = false
    revealed[shooter2:id()] = 0
    b.make_object_visible_somewhen = a.make_object_visible_somewhen
    F.callbacks.npc_on_hear_callback(b, shooter2:id(), "WPN_shoot", 40 ^ 2, 1.0, shooter2.pos)
    assert(M.under_fire_from(b, shooter2) == true and (revealed[shooter2:id()] or 0) >= 1,
      "unshielded direct aimed WPN_shoot burst must call make_object_visible_somewhen(who)")

    -- Quiet non-assault NPC at 10m keeps original 8m threshold (no false trigger)
    local _, idle_men = F.squad("idle6", x + 300, 0, 1, 0)
    local idle_n = idle_men[1]
    idle_n.can_see = false
    local idle_rev = 0
    idle_n.make_object_visible_somewhen = function() idle_rev = idle_rev + 1 end
    F.callbacks.npc_on_hear_callback(idle_n, shooter:id(), "WPN_hit", 10 ^ 2, 1.0, F.vec(x + 310, 0))
    assert(idle_rev == 0 and not M.combat_active(idle_n),
      "quiet non-assault NPC receiving WPN_hit at 10m keeps original 8m gate")
  end)
  _G.gw_squad_combat = prev_gw
  assert(ok6, err6)
end)

-- 7. Un-entered <= 2m SmartCover aborts cleanly when assault/answering or fresh hit arrives
case("7_smart_cover_unentered_aborts_under_fire", function(x)
  F.walls({{x - 5, 1, x + 5, 1, 1.0}})
  local _, men = F.squad("att7", x, 0, 1, 1)
  local _, foes = F.enemies(x, 30, 1)
  F.engage(men, foes)
  local a = men[1]
  a.pos = F.vec(x, 0)
  a.can_see = true

  -- Lightweight local SmartCover harness (restored on exit)
  local prev_sc_reg = _G.se_smart_cover
  local prev_alife = _G.alife
  local prev_obj = level.object_by_id
  local prev_pkt = _G.net_packet
  local prev_stpk = _G.stpk_utils
  local prev_sc_desc = _G.smart_covers
  local servers, clients = {}, {}
  local reg = {}
  local seq = 98000
  local sim_sc = {
    create = function(_, sec, pos, vid, gvid)
      seq = seq + 1
      local n = "sc_ret_" .. seq
      local se = {
        id = seq, position = vector():set(pos), m_level_vertex_id = vid, m_game_vertex_id = gvid,
        data = {}, _name = n, loopholes = {},
        name = function(s) return s._name end,
        section_name = function() return sec end,
        angle = vector(),
        clsid = function() return clsid.smart_cover end,
        STATE_Write = function() end,
        STATE_Read = function() end,
        set_available_loopholes = function(s, lp) s.loopholes = lp end,
      }
      servers[se.id] = se
      clients[se.id] = se
      reg[n] = se
      return se
    end,
    set_switch_online = function(_, id, v) if v then clients[id] = servers[id] end end,
    set_switch_offline = function() end,
    level_name = function() return "k00_marsh" end,
    release = function(_, se) servers[se.id], clients[se.id] = nil, nil; reg[se._name] = nil end,
    object = function(_, id) return servers[id] end,
  }
  _G.se_smart_cover = {registered_smartcovers = reg}
  _G.alife = function() return sim_sc end
  level.object_by_id = function(id) return clients[id] or prev_obj(id) end
  _G.net_packet = function()
    return {w_begin = function() end, r_seek = function() end, w_tell = function() return 2 end}
  end
  _G.stpk_utils = {
    parse_cse_alife_object_properties_packet = function() end,
    fill_cse_alife_object_properties_packet = function() end,
    fill_cse_shape_properties_packet = function() end,
    fill_cse_smart_cover_properties_packet = function() end,
    fill_se_smart_cover_properties_packet = function() end,
  }
  local script_root = arg[1]:match("^(.*/)") or "gamedata/scripts/"
  local profile_env = setmetatable({}, {__index = _G})
  setfenv(assert(loadfile(script_root .. "gw_smart_cover_profiles.script")), profile_env)()
  _G.smart_covers = {descriptions = profile_env.definitions()}

  a.get_visual_name = function() return "actors\\stalker_csky\\csky_5_0" end
  a.game_vertex_id = function() return 1 end
  a.gvid, foes[1].gvid = 1, 1
  local prev_actor = db.actor
  db.actor = {
    id = function() return 0 end, alive = function() return true end,
    game_vertex_id = function() return 1 end,
    position = function() return F.vec(x + 500, 500) end,
    character_community = function() return "csky" end,
  }
  a.in_smart_cover = function(self) return self._current ~= nil end
  a.smart_cover_entered = function() return false end -- pending/un-entered entry animation
  a.get_dest_smart_cover_name = function(self) return self._destination or "" end
  a.set_dest_smart_cover = function(self, name)
    self._destination = name
    if not name then self._current = nil elseif not self.delay_entry then self._current = name end
  end
  a.set_dest_loophole = function(self, l) self._loophole = l end
  a.use_smart_covers_only = function(self, v) self._only = v end
  a.set_movement_type = function() end
  a.set_smart_cover_target = function() end
  a.set_smart_cover_target_selector = function() end
  a.set_smart_cover_target_idle = function() end
  a.in_loophole_fov = function() return true end
  a.in_loophole_range = function() return true end
  a.in_current_loophole_fov = function() return true end
  a.in_current_loophole_range = function() return true end
  a.delay_entry = true

  local prev_ini = _G.ini_file
  _G.ini_file = function(path)
    if path and path:find("gw_smart_cover_models", 1, true) then
      return {r_bool_ex = function(_, sec, key) return sec == "models" and key == "actors\\stalker_csky\\csky_5_0" end}
    end
    return prev_ini(path)
  end
  local ok7, err7 = pcall(function()
    SC.configure({
      r_bool_ex = function(_, _, _, default) return default end,
      r_float_ex = function() return nil end,
    })
    Q.observe(a, foes[1], F.time())
    local vid = a:level_vertex_id()
    local r = {role = "cover", anchor = vid, expire = F.time() + 6000, enemy_pos = foes[1].pos}
    local opts = {vid = vid, kind = "window", at_cover = true, pinned = false, storm_push = true}

    -- Case A: starts SmartCover entry before being shot at -> enters un-entered pending state
    local active = SC.step(a, r, foes[1], foes[1].pos, F.time(), opts)
    assert(active == true and SC.owns(a:id()) == true, "setup must enter pending un-entered SmartCover")

    -- Fresh hit arrives <= 2m (`post_close == true`) before smart_cover_entered() completes -> must abort immediately!
    F.advance(200)
    opts.hit = F.time()
    opts.pinned = true
    opts.answering = "stand"
    Q.on_hit(a, foes[1], F.time())
    local still_owning = SC.step(a, r, foes[1], foes[1].pos, F.time(), opts)
    assert(still_owning == false and SC.owns(a:id()) == false,
      "un-entered <=2m SmartCover must abort immediately on fresh hit / answering")

    -- Case B: if fresh hit / answering is already present before step(), SmartCover must not even start
    F.advance(3500)
    opts.hit = F.time()
    local started = SC.step(a, r, foes[1], foes[1].pos, F.time(), opts)
    assert(started == false and SC.owns(a:id()) == false,
      "assault fighter <=2m with fresh hit/answering must not start SmartCover entry")
  end)

  _G.ini_file = prev_ini
  _G.smart_covers = prev_sc_desc
  _G.stpk_utils = prev_stpk
  _G.net_packet = prev_pkt
  _G.se_smart_cover = prev_sc_reg
  _G.alife = prev_alife
  level.object_by_id = prev_obj
  db.actor = prev_actor
  assert(ok7, err7)
end)

print(string.format("ALL ATTACKER RETURN FIRE TESTS PASSED (%d cases)", passed))

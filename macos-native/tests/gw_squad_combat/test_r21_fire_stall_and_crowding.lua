-- Round 21 regression tests:
--   1. state_mgr.script:
--      - act_state_mgr_locked executes rx_dont_shoot immediate stop during ws==12/13
--      - act_state_mgr_locked breaks stuck ws==12 (eFire) with unchanged ammo after 1800ms (2000ms cooldown)
--      - act_state_mgr_locked does NOT reset while ammo keeps dropping
--      - act_state_mgr_end uses 1800ms threshold & 2000ms cooldown
--   2. gw_squad_tactics.script:
--      - safe_lane blocks C++ m_can_kill_member close-proximity bubble:
--        * friendly/actor within 0.55m in any direction (even behind, along=-0.4)
--        * friendly/actor within 0.95m shoulder-to-shoulder (along=0, -0.20)
--      - safe_lane allows: dead ally, enemy, ally on different floor (|dy|>=1.8), ally >0.95m to the side, ally behind at 0.70m (along=-0.6)
--   3. gw_squad_combat.script:
--      - assign_assault anchor deduplication keeps squadmates from sharing identical / <1.3m anchors
--      - action_squad_combat:execute() preserves st.returning_fire / recent r.fire_at spot across move -> cover
--        (still drops blind spots)
--      - recover_fire() uses 1500ms timeout when close (<=28m) or pinned,
--        immediately sidesteps on attempt 1 when an ally/actor is within <1.15m & along > -0.35,
--        resets stuck ws==12 via object.idle before re-arming firing state,
--        and logs full diagnostics [wpn=... ws=... ammo=... sm=.../... ally=...]
--
-- Usage:
--   SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/test_r21_fire_stall_and_crowding.lua
assert(os.getenv("SIM_SMART_COVER") == "1", "requires SIM_SMART_COVER=1")

local passed = 0
local function case(name, fn)
  fn()
  passed = passed + 1
  print("PASS " .. name)
end

-- ============================================================================
-- 1. state_mgr.script: act_state_mgr_locked ws==12/13 watchdog & rx_dont_shoot
-- ============================================================================
do
  local V = {}
  V.__index = V
  local function vec(x, y, z) return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, V) end
  local function make_env(extra)
    local env
    env = {
      math = math, string = string, table = table, pairs = pairs, ipairs = ipairs,
      type = type, tostring = tostring, tonumber = tonumber, next = next,
      select = select, pcall = pcall, assert = assert, error = error, print = print,
      unpack = unpack, setmetatable = setmetatable, getmetatable = getmetatable,
      printf = function() end,
      vector = function() return vec(0, 0, 0) end,
      super = function() end,
      class = function(name)
        local cls = {}
        cls.__index = cls
        setmetatable(cls, {
          __call = function(c, ...)
            local inst = setmetatable({}, c)
            if inst.__init then inst:__init(...) end
            return inst
          end,
        })
        env[name] = cls
        return function(base)
          if type(base) == "table" then
            setmetatable(cls, {
              __index = base,
              __call = function(c, ...)
                local inst = setmetatable({}, c)
                if inst.__init then inst:__init(...) end
                return inst
              end,
            })
          end
          return cls
        end
      end,
      property_evaluator = { __init = function() end, evaluate = function() return false end },
      action_base = { __init = function() end, initialize = function() end, execute = function() end, finalize = function() end },
      world_property = function(k, v) return { k = k, v = v } end,
    }
    if extra then for k, v in pairs(extra) do env[k] = v end end
    return env
  end
  local function load_in_env(path, env)
    local fh = assert(io.open(path, "rb"))
    local src = fh:read("*all")
    fh:close()
    local fn = assert(loadstring(src, "@" .. path))
    setfenv(fn, env)
    fn()
  end

  local function make_sm(now_ref, ws_ref, ammo_ref, rx_ref, target_state)
    local calls = {}
    local wpn = {
      id = function() return 601 end,
      get_state = function() return ws_ref.v end,
      get_ammo_in_magazine = function() return ammo_ref.v end,
    }
    local enemy = { id = function() return 702 end, alive = function() return true end, position = function() return vec(0, 0, 10) end }
    local npc = {
      id = function() return 701 end,
      name = function() return "test_npc" end,
      alive = function() return true end,
      position = function() return vec(0, 0, 0) end,
      direction = function() return vec(0, 0, 1) end,
      head_orientation = function() return vec(0, 0, 1) end,
      is_body_turning = function() return false end,
      weapon_unstrapped = function() return true end,
      weapon_strapped = function() return false end,
      best_weapon = function() return wpn end,
      active_item = function() return wpn end,
      best_enemy = function() return enemy end,
      special_danger_move = function() return false end,
      set_item = function(_, act, item) calls[#calls + 1] = { act, item } end,
      aim_time = function() return 0 end,
    }
    local env = make_env({
      time_global = function() return now_ref.v end,
      object = { idle = 1, fire1 = 2, aim1 = 4 },
      move = { stand = 0, walk = 1, run = 2 },
      db = { storage = { [701] = { rx_dont_shoot = rx_ref.v }, [702] = { object = enemy } } },
      device = function() return { frame = 1 } end,
      stalker_ids = { action_combat_planner = 1, action_danger_planner = 2, action_anomaly_planner = 3 },
      xrs_facer = { actid_facer = 10, actid_steal_up_facer = 11 },
      xr_danger = { actid = 12 },
      xr_actions_id = { stohe_meet_base = 100 },
      state_mgr = {},
      state_lib = {
        states = {
          idle = { weapon = "unstrapped", movement = 0 },
          threat_fire = { weapon = "fire", movement = 0, direction = 1 },
          threat_sniper_fire = { weapon = "sniper_fire", movement = 0, direction = 1 },
        },
      },
      state_mgr_goap = { properties = { direction = 10 }, operators = { ["end"] = 1, locked = 2 }, goap_graph = function() end },
      state_mgr_weapon = {
        get_weapon = function() return wpn end,
        get_queue_params = function() return 8, 120, 0 end,
        get_idle_state = function() return 1 end,
      },
      state_mgr_direction = { turn = function() end },
      IsWeapon = function(w) return w == wpn end,
      level = { object_by_id = function(id) return id == 702 and enemy or nil end },
    })
    load_in_env("gamedata/scripts/state_mgr.script", env)
    local mgr = env.state_manager(npc)
    mgr.target_state = target_state or "threat_fire"
    mgr.combat = false
    mgr.gw_fire_target_id = 702
    mgr.planner = {
      initialized = function() return true end,
      current_action_id = function() return 2 end,
      evaluator = function() return { evaluate = function() return true end } end,
      update = function() end,
    }
    local locked_act = env.act_state_mgr_locked("locked", mgr)
    locked_act.object = npc
    local end_act = env.act_state_mgr_end("end", mgr)
    end_act.object = npc
    return env, mgr, locked_act, end_act, calls
  end

  case("R21_1a_state_mgr_locked_rx_dont_shoot_stops_efire", function()
    local now, ws, ammo, rx = { v = 10000 }, { v = 12 }, { v = 30 }, { v = true }
    local env, _, locked_act, _, calls = make_sm(now, ws, ammo, rx)
    locked_act:execute()
    assert(#calls == 1 and calls[1][1] == env.object.idle,
      "rx_dont_shoot during ws==12 must immediately call object.idle")
  end)

  case("R21_1b_state_mgr_locked_breaks_stuck_ws12_after_1800ms_and_cooldown", function()
    local now, ws, ammo, rx = { v = 10000 }, { v = 12 }, { v = 30 }, { v = false }
    local env, mgr, locked_act, _, calls = make_sm(now, ws, ammo, rx)
    locked_act:execute()
    assert(#calls == 0, "must not reset on first sample")
    now.v = 11799
    locked_act:execute()
    assert(#calls == 0, "must not reset before 1800ms")
    now.v = 11800
    locked_act:execute()
    assert(#calls == 1 and calls[1][1] == env.object.idle, "must reset stuck ws==12 at 1800ms")
    assert(mgr._fire_reset_until == 11920, "must set _fire_reset_until = tg + 120")
    -- Cooldown check: 1900ms later (at 13700) still within 2000ms cooldown -> no reset
    now.v = 13700
    locked_act:execute()
    assert(#calls == 1, "must honor 2000ms reset cooldown")
    -- After cooldown (at 13800) -> resets again
    now.v = 13800
    locked_act:execute()
    assert(#calls == 2 and calls[2][1] == env.object.idle, "must reset again after 2000ms cooldown")
  end)

  case("R21_1c_state_mgr_locked_does_not_reset_when_ammo_drops", function()
    local now, ws, ammo, rx = { v = 10000 }, { v = 12 }, { v = 30 }, { v = false }
    local _, _, locked_act, _, calls = make_sm(now, ws, ammo, rx)
    locked_act:execute()
    now.v = 11000; ammo.v = 29; locked_act:execute()
    now.v = 12500; ammo.v = 28; locked_act:execute()
    now.v = 14000; ammo.v = 27; locked_act:execute()
    assert(#calls == 0, "must never reset ws==12 while ammo is actively dropping")
  end)

  case("R21_1d_state_mgr_end_uses_1800ms_threshold", function()
    local now, ws, ammo, rx = { v = 20000 }, { v = 1 }, { v = 25 }, { v = false }
    local env, mgr, _, end_act, calls = make_sm(now, ws, ammo, rx)
    end_act:execute()
    now.v = 21799; for i = #calls, 1, -1 do calls[i] = nil end; end_act:execute()
    assert(#calls == 0 or calls[1][1] ~= env.object.idle, "end action must wait 1800ms before idle reset")
    now.v = 21800; for i = #calls, 1, -1 do calls[i] = nil end; end_act:execute()
    assert(#calls == 1 and calls[1][1] == env.object.idle, "end action must reset stalled ws==1 at 1800ms")
    assert(mgr._fire_reset_until == 21920)
  end)
end

-- ============================================================================
-- 2 & 3. gw_squad_tactics.script & gw_squad_combat.script tests
-- ============================================================================
local base = arg[0]:match("^(.*/)") or ""
arg[1] = arg[1] or "gamedata/scripts/gw_squad_combat.script"
arg[2] = arg[2] or "gamedata/configs/ai_tweaks/gw_squad_combat.ltx"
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

local roles_tbl = assert(find_upvalue(M.get_role, "roles"))
local groups_tbl = assert(find_upvalue(M.last_combat_at, "groups"))
local update_squad_fn = assert(find_upvalue(M.on_game_start, "update_squad"))
local assign_assault_fn = assert(find_upvalue(update_squad_fn, "assign_assault"))

local serial = 410000
local function combat_case(name, fn)
  F.reset()
  Q.reset()
  F.routes(nil)
  F.walls({})
  F.roofs({})
  F.heights(nil)
  F.water({})
  F.native_rays(true)
  serial = serial + 3000
  fn(serial)
  F.routes(nil)
  F.walls({})
  F.roofs({})
  F.heights(nil)
  F.water({})
  passed = passed + 1
  print("PASS " .. name)
end

combat_case("R21_2_safe_lane_cpp_proximity_bubble", function(x)
  local _, men = F.squad("r21_bubble", x, 0, 2, 0)
  local shooter, mate = men[1], men[2]
  local _, foes = F.enemies(x, 24, 1)
  local foe = foes[1]
  shooter.pos = F.vec(x, 0)
  local target = F.vec(x, 24)

  -- Shoulder-to-shoulder ally (along=0, perp=0.80 < 0.95) -> BLOCKED
  mate.pos = F.vec(x + 0.80, 0)
  F.advance(250); Q.track(mate, F.time(), true)
  assert(Q.safe_lane(shooter, target, F.time()) == false, "ally shoulder-to-shoulder 0.80m (along=0) must block safe_lane")

  -- Slightly behind shoulder (along=-0.20 > -0.25, d2d=0.82 < 0.95) -> BLOCKED
  mate.pos = F.vec(x + 0.80, -0.20)
  F.advance(250); Q.track(mate, F.time(), true)
  assert(Q.safe_lane(shooter, target, F.time()) == false, "ally at 0.82m along=-0.20 must block safe_lane")

  -- Directly behind within 0.55m (along=-0.40, d2d=0.40 < 0.55) -> BLOCKED
  mate.pos = F.vec(x, -0.40)
  F.advance(250); Q.track(mate, F.time(), true)
  assert(Q.safe_lane(shooter, target, F.time()) == false, "ally directly behind at 0.40m must block safe_lane")

  -- Behind at 0.70m (d2d >= 0.55, along=-0.70 <= -0.25) -> ALLOWED
  mate.pos = F.vec(x, -0.70)
  F.advance(250); Q.track(mate, F.time(), true)
  assert(Q.safe_lane(shooter, target, F.time()) == true, "ally behind at 0.70m (along=-0.70) must allow safe_lane")

  -- Side at 1.20m (>= 0.95) -> ALLOWED
  mate.pos = F.vec(x + 1.20, 0)
  F.advance(250); Q.track(mate, F.time(), true)
  assert(Q.safe_lane(shooter, target, F.time()) == true, "ally 1.20m to side must allow safe_lane")

  -- Different floor (|dy|=2.0 >= 1.8) -> ALLOWED
  mate.pos = F.vec(x + 0.50, 0)
  mate.pos.y = 2.0
  F.advance(250); Q.track(mate, F.time(), true)
  assert(Q.safe_lane(shooter, target, F.time()) == true, "ally 2.0m above must allow safe_lane")

  -- Dead ally shoulder-to-shoulder -> ALLOWED
  mate.pos = F.vec(x + 0.40, 0)
  mate.dead = true
  F.advance(250)
  assert(Q.safe_lane(shooter, target, F.time()) == true, "dead ally at 0.40m must allow safe_lane")

  -- Enemy shoulder-to-shoulder -> ALLOWED
  foe.pos = F.vec(x + 0.40, 0)
  F.advance(250)
  assert(Q.safe_lane(shooter, target, F.time()) == true, "enemy at 0.40m must allow safe_lane")
end)

combat_case("R21_3a_assign_assault_anchor_deduplication", function(x)
  local sq, men = F.squad("r21_dedup", x, 0, 5, 0)
  local _, enemies = F.enemies(x, 24, 4)
  for i = 1, #men do
    men[i].pos = F.vec(x, 0)
    men[i].ammo[1] = 60
  end
  for i = 1, #enemies do
    enemies[i].pos = F.vec(x + (i - 2.5) * 3, 24)
    enemies[i].faction = "zombied"
  end
  F.engage(men, enemies)
  F.advance(500)
  local tg = F.time()
  local info = {
    targets = {}, ene_pos = {}, enemy_ids = {}, sees = {}, dist = {}, nearest = {},
    funnel = {}, hill_push = {}, apron_fan = {}, all_zombied = true,
  }
  for i = 1, #men do
    info.targets[i] = enemies[1]
    info.ene_pos[i] = enemies[1]:position()
    info.enemy_ids[enemies[1]:id()] = true
    info.sees[i] = true
    info.dist[i] = 24
    info.nearest[i] = 24
  end
  local g = { id = sq.id, name = "csky_test", strength = 5, mode = "assault", stage = "approach" }
  groups_tbl[sq.id] = g
  assign_assault_fn(g, men, info, tg, {
    squad = sq, alive = 5, fighters = 5, joint_fighters = 5, nearby = men, enemies = 4, estimate = 4,
    local_threats = 4, power = 450, joint_power = 450, enemy_power = 380,
    squads = 1, allies = 0, decision = "assault",
  })
  local seen_vids = {}
  for i = 1, #men do
    local r = roles_tbl[men[i]:id()]
    assert(r and r.anchor, "fighter " .. i .. " must receive an anchor")
    if seen_vids[r.anchor] then
      error("duplicate anchor " .. tostring(r.anchor) .. " assigned to fighter " .. i .. " and " .. seen_vids[r.anchor])
    end
    seen_vids[r.anchor] = i
  end
end)

combat_case("R21_3b_execute_preserves_returning_fire_and_recent_fire_at_not_blind", function(x)
  local sq, men = F.squad("r21_rf", x, 0, 1, 0)
  local npc = men[1]
  local _, foes = F.enemies(x, 18, 1)
  local enemy = foes[1]
  enemy.faction = "zombied"
  F.engage(men, foes)
  local tg = F.time()
  local cur_vid = npc:level_vertex_id()
  local new_anchor = level.vertex_id(F.vec(x + 8, 2))
  local sch = F.scheme(npc)
  local st = sch.st
  st.vid = cur_vid
  st.at_cover = true
  st.kind = "open"
  st.anchor = cur_vid
  st.anchor_role = "move"
  st.returning_fire = true
  st.enemy_id = enemy:id()
  roles_tbl[npc:id()] = {
    role = "cover", anchor = new_anchor, target_id = enemy:id(), expire = tg + 6000,
    fire_at = tg - 500, firing = nil,
  }
  groups_tbl[sq.id] = { id = sq.id, name = "csky_rf", fire_at = tg - 200 }
  sch.act:execute()
  assert(st.vid == cur_vid, "returning_fire / recent fire_at open firing line must be kept across move->cover shift")

  -- Same setup with st.kind == "blind" and no line of sight must NOT keep the blind spot
  st.kind = "blind"
  st.anchor = cur_vid
  st.returning_fire = true
  F.walls({{x - 4, 8, x + 4, 8, 3.0}})
  roles_tbl[npc:id()].anchor = level.vertex_id(F.vec(x + 12, 4))
  sch.act:execute()
  assert(st.vid ~= cur_vid, "blind spot must NOT be preserved by firing_line")
end)

combat_case("R21_3c_recover_fire_fast_timeout_ally_sidestep_and_ws12_idle_reset", function(x)
  local dbg_lines = {}
  local old_printf = printf
  local saved_dbg = find_upvalue(M.action_squad_combat.recover_fire, "DEBUG")
  if type(M.set_debug) == "function" then M.set_debug(true) end
  _G.printf = function(fmt, ...)
    if type(fmt) == "string" and fmt:find("gw_squad_combat", 1, true) then
      dbg_lines[#dbg_lines + 1] = string.format(fmt, ...)
    end
  end

  local _, men = F.squad("r21_rec", x, 0, 2, 0)
  local npc, mate = men[1], men[2]
  npc.pos = F.vec(x, 0)
  mate.pos = F.vec(x + 0.75, 0)
  local _, foes = F.enemies(x, 20, 1)
  local enemy = foes[1]
  enemy.faction = "zombied"
  F.engage(men, foes)
  local wpn = npc:active_item()
  local wpn_state, wpn_ammo = 12, 25
  wpn.get_state = function() return wpn_state end
  wpn.get_ammo_in_magazine = function() return wpn_ammo end
  wpn.section = function() return "wpn_ak74" end
  npc.best_weapon = function() return wpn end
  local sch = F.scheme(npc)
  local st = sch.st
  local tg = F.time()
  st.vid = npc:level_vertex_id()
  st.at_cover = true
  st.kind = "open"
  st.fire_watch = {
    enemy = enemy:id(), weapon = wpn:id(), idle_ms = 1500, retries = 0,
    previous_eligible = true, at = tg - 100,
  }
  local r = { role = "cover", anchor = st.vid, target_id = enemy:id(), expire = tg + 6000 }
  roles_tbl[npc:id()] = r
  -- Case 1: crowded ally at 0.75m (along=0) -> triggers sidestep on attempt 1 at 1500ms!
  local handled = sch.act:recover_fire(npc, r, enemy, enemy:position(), true, tg, false)
  assert(handled == true, "recover_fire must trigger at 1500ms when enemy <=28m and sidestep for crowded ally")
  local found_sidestep = false
  for _, line in ipairs(dbg_lines) do
    if line:find("sidesteps", 1, true) and line:find("wpn=wpn_ak74", 1, true) and line:find("ws=12", 1, true) and line:find("ammo=25", 1, true) then
      found_sidestep = true
    end
  end
  assert(found_sidestep, "expected diagnostic sidestep log line with [wpn=wpn_ak74 ws=12 ammo=25 ...], got: " .. table.concat(dbg_lines, " | "))

  -- Case 2: no crowded ally, stuck ws==12 -> calls object.idle before re-arming and logs diagnostics
  mate.pos = F.vec(x + 10, 0)
  dbg_lines = {}
  local set_item_calls = {}
  local orig_set_item = npc.set_item
  npc.set_item = function(self, act, item, ...)
    set_item_calls[#set_item_calls + 1] = act
    return orig_set_item and orig_set_item(self, act, item, ...)
  end
  local r_env = getfenv(M.action_squad_combat.recover_fire)
  local saved_obj = r_env.object
  r_env.object = r_env.object or { idle = 1, aim1 = 4, fire1 = 2 }
  st.fire_recovery = nil
  st.fire_recovery_at = 0
  st.fire_watch = {
    enemy = enemy:id(), weapon = wpn:id(), idle_ms = 1600, retries = 0,
    previous_eligible = true, at = tg + 4000,
  }
  wpn_state = 12
  local handled2 = sch.act:recover_fire(npc, r, enemy, enemy:position(), true, tg + 4100, false)
  assert(handled2 == true, "recover_fire must handle stalled ws==12 at 1600ms")
  assert(set_item_calls[1] == r_env.object.idle, "must issue object.idle first to clear stuck ws==12, got " .. tostring(set_item_calls[1]))
  r_env.object = saved_obj
  local found_diag = false
  for _, line in ipairs(dbg_lines) do
    if line:find("retries posture and aim", 1, true) and line:find("wpn=wpn_ak74", 1, true) and line:find("ws=12", 1, true) and line:find("ally=", 1, true) then
      found_diag = true
    end
  end
  assert(found_diag, "expected diagnostic retries log line, got: " .. table.concat(dbg_lines, " | "))

  _G.printf = old_printf
  if type(M.set_debug) == "function" then M.set_debug(saved_dbg == true) end
end)

print(string.format("OK %d R21 checks passed", passed))

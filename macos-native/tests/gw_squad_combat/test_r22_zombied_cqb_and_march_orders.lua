-- Round 22 regression tests:
--   1. xrs_facer.script:
--      - zombied fallback loads norm_torso_<slot>_attack_0 when norm_facer_* yields animation_count()==0
--      - zombied windup works at <2.3m (dist^2 < 5.3) even when npc:see(target) flickers false
--      - when even norm_torso_*_attack_0 fails (animation_count()==0), zomb_anim_fallback waits past hit_time,
--        delivers exactly one hit, and cancels on next tick (no double hit, no stall)
--      - non-zombied humans remain strict (require npc:see(target) and npc:animation_count() ~= 0)
--   2. gw_squad_combat.script (Option A: zombied_fallback_min stays 7.5 for outdoor base defense):
--      - FIGHT.zombied.try_fallback allows 3.5-6m pullback during r.entry (seen/unwalled), clearing r.entry
--      - FIGHT.zombied.try_fallback allows 3.5-6m pullback indoors / when home_pos == nil and bypasses cap <=6.5m
--      - FIGHT.zombied.find_spot Pass 2 finds short CQB fallback spots allowing narrow_lane when Pass 1 returns nil
--      - Outdoor base defense (home_pos ~= nil, not indoor, no r.entry) still blocks fallback at 5.5m (<7.5m)
--   3. gw_squad_combat.script (player orders / marching hijack):
--      - record_incoming_fire does NOT cancel redeploy_until on unseen 81m non-hit
--      - record_incoming_fire DOES cancel redeploy_until on confirmed hit or unseen <=45m fire
--      - task_ignores ignores unseen 95-150m enemy during ordered_march (does not inflate to 160^2 / 110^2)
--      - update_squad releases roles_off() on marching squad when visible_count==0, not hot, min_near > 75m
--
-- Usage:
--   SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/test_r22_zombied_cqb_and_march_orders.lua
assert(os.getenv("SIM_SMART_COVER") == "1", "requires SIM_SMART_COVER=1")

local passed = 0
local function case(name, fn)
  fn()
  passed = passed + 1
  print("PASS " .. name)
end

-- ============================================================================
-- 1. xrs_facer.script: zombied melee animation fallback & strict humans
-- ============================================================================
do
  local V = {}
  V.__index = V
  local function vec(x, y, z) return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, V) end
  function V:sub(o) return vec(self.x - o.x, self.y - o.y, self.z - o.z) end
  function V:distance_to_sqr(o)
    local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z
    return dx * dx + dy * dy + dz * dz
  end
  function V:distance_to_xz(o)
    local dx, dz = self.x - o.x, self.z - o.z
    return math.sqrt(dx * dx + dz * dz)
  end

  local function load_facer(now_ref, added_anims, anim_accept_fn, storage, vars)
    local env
    env = {
      math = math, string = string, table = table, pairs = pairs, ipairs = ipairs,
      type = type, tostring = tostring, tonumber = tonumber, next = next,
      select = select, pcall = pcall, assert = assert, error = error, print = print,
      setmetatable = setmetatable, getmetatable = getmetatable,
      time_global = function() return now_ref.t end,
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
      anim = { free = 0, danger = 1 },
      move = { stand = 0, standing = 0, run = 1 },
      look = { fire_point = 1, path_dir = 2 },
      object = { aim1 = 1, idle = 2 },
      game_object = { enemy = 2, level_path = 0 },
      clsid = { script_stalker = 10 },
      ranks = { get_obj_rank_name = function() return "experienced" end },
      IsStalker = function(o) return o ~= nil end,
      IsMonster = function() return false end,
      IsWeapon = function() return true end,
      IsWounded = function() return false end,
      db = { storage = storage },
      utils = {
        load_var = function(o, k, d) local t = vars[o:id()]; if t and t[k] ~= nil then return t[k] end; return d end,
        save_var = function(o, k, v) vars[o:id()] = vars[o:id()] or {}; vars[o:id()][k] = v end,
      },
      alun_utils = {
        safe_bone_pos = function(o) return o:position() end,
        add_anim = function(npc, a)
          if not a then return end
          added_anims[#added_anims + 1] = a
          if anim_accept_fn(a) then
            npc._anim_count = npc._anim_count + 1
          end
        end,
        get_sound = function() return nil end,
        is_actor = function() return false end,
        get_rank_list = function() return { "experienced" } end,
        parse_list = function() return {} end,
      },
      state_mgr = { combat_action_ids = {} },
      RegisterScriptCallback = function() end,
      ini_file = function()
        return {
          r_bool_ex = function(_, s, k, d) return k == "enable" and true or d end,
          r_float_ex = function(_, s, k)
            local m = { check_period = 350, power = 24, k_stalker = 1.4, k_actor = 0.7, k_mutant = 2.0, k_friend = 0, min_delay = 1800 }
            return m[k]
          end,
          section_exist = function(_, s) return s == "zombied" or s == "experienced" end,
        }
      end,
      hit = setmetatable({ wound = 1, strike = 2 }, {
        __call = function()
          local h = {}
          function h:bone(b) self.bone_name = b end
          return h
        end
      }),
      level = { add_cam_effector = function() end },
    }
    local fh = assert(io.open("gamedata/scripts/xrs_facer.script", "rb"))
    local src = fh:read("*all")
    fh:close()
    local fn = assert(loadstring(src, "@xrs_facer.script"))
    setfenv(fn, env)
    fn()
    env.on_game_start()
    return env
  end

  local function make_npc(id, community, pos, sees, slot)
    local hits = {}
    local npc = {
      _id = id,
      _comm = community,
      _pos = pos,
      _sees = sees,
      _anim_count = 0,
      _slot = slot or 2,
      _hits = hits,
      _wpn = { animation_slot = function() return slot or 2 end, get_state = function() return 0 end },
    }
    function npc:id() return self._id end
    function npc:character_community() return self._comm end
    function npc:alive() return true end
    function npc:position() return self._pos end
    function npc:bone_position() return self._pos end
    function npc:see() return self._sees end
    function npc:mental_state() return 1 end
    function npc:active_item() return self._wpn end
    function npc:best_weapon() return self._wpn end
    function npc:weapon_unstrapped() return true end
    function npc:clear_animations() self._anim_count = 0 end
    function npc:animation_count() return self._anim_count end
    function npc:set_desired_position() end
    function npc:set_desired_direction() end
    function npc:set_movement_type() end
    function npc:set_body_state() end
    function npc:set_item() end
    function npc:set_sight() end
    function npc:clsid() return 10 end
    function npc:relation() return 2 end
    function npc:hit(hi) hits[#hits + 1] = hi end
    function npc:name() return "npc_" .. tostring(self._id) end
    return npc
  end

  case("R22_1a_zombied_norm_torso_fallback_without_see", function()
    local now = { t = 1000 }
    local anims = {}
    local storage, vars = {}, {}
    local env = load_facer(now, anims, function(a) return a:match("^norm_torso_%d+_attack_0$") ~= nil end, storage, vars)
    local zomb = make_npc(1, "zombied", vec(0, 0, 0), false, 3)
    local victim = make_npc(2, "stalker", vec(1.8, 0, 0), true, 2)
    storage[1] = { object = zomb, facer = {} }
    storage[2] = { object = victim }
    vars[1] = { facer_target = 2 }
    local act = env.action_facer(zomb, "act_facer", storage[1].facer)
    act.object = zomb
    act:initialize()
    act:execute()
    local found_torso = false
    for i = 1, #anims do
      if anims[i] == "norm_torso_3_attack_0" then found_torso = true end
    end
    assert(found_torso, "zombied must fall back to norm_torso_3_attack_0 when norm_facer_* fails")
    assert(zomb:animation_count() == 1, "zombied animation_count must be 1 after fallback anim")
    assert(act.zomb_anim_fallback == nil, "zomb_anim_fallback stays nil when torso anim loaded")
    now.t = 1400
    act:execute()
    assert(#victim._hits == 1, "zombied must deliver hit using norm_torso fallback without see()")
  end)

  case("R22_1b_zombied_zero_anim_fallback_single_hit_then_cancel", function()
    local now = { t = 2000 }
    local anims = {}
    local storage, vars = {}, {}
    local env = load_facer(now, anims, function() return false end, storage, vars)
    local zomb = make_npc(10, "zombied", vec(0, 0, 0), false, 99) -- invalid slot -> clamped to 2
    local victim = make_npc(20, "stalker", vec(1.5, 0, 0), true, 2)
    storage[10] = { object = zomb, facer = {} }
    storage[20] = { object = victim }
    vars[10] = { facer_target = 20 }
    local act = env.action_facer(zomb, "act_facer", storage[10].facer)
    act.object = zomb
    act:initialize()
    act:execute()
    assert(anims[#anims] == "norm_torso_2_attack_0", "invalid slot must clamp to 2")
    assert(act.zomb_anim_fallback == true, "zomb_anim_fallback must be true when no anim accepted")
    now.t = 2150 -- before hit_time (2333): must NOT cancel
    act:execute()
    assert(act.end_time ~= nil, "must not cancel before hit_time under zomb_anim_fallback")
    assert(#victim._hits == 0, "must not hit before hit_time")
    now.t = 2400 -- after hit_time: hit once
    act:execute()
    assert(#victim._hits == 1, "must deliver exactly one hit under zomb_anim_fallback")
    now.t = 2500 -- next tick after hit: must cancel cleanly
    act:execute()
    assert(act.end_time == nil and act.zomb_anim_fallback == nil, "must cancel cleanly after hit")
    now.t = 2600
    assert(#victim._hits == 1, "must not double-hit")
  end)

  case("R22_1c_human_keeps_strict_see_and_anim_count", function()
    local now = { t = 3000 }
    local anims = {}
    local storage, vars = {}, {}
    local env = load_facer(now, anims, function() return false end, storage, vars)
    local human = make_npc(30, "stalker", vec(0, 0, 0), false, 2)
    local victim = make_npc(40, "bandit", vec(1.2, 0, 0), true, 2)
    storage[30] = { object = human, facer = {} }
    storage[40] = { object = victim }
    vars[30] = { facer_target = 40 }
    local act = env.action_facer(human, "act_facer", storage[30].facer)
    act.object = human
    act:initialize()
    act:execute()
    assert(#anims == 0, "human without see() must not start melee windup")
    human._sees = true
    act:execute()
    assert(act.zomb_anim_fallback == nil, "human must never set zomb_anim_fallback")
    now.t = 3400
    act:execute()
    assert(#victim._hits == 0, "human with animation_count()==0 must not deliver hit")
  end)
end

-- ============================================================================
-- 2 & 3. gw_squad_combat.script: zombied CQB fallback & march order protection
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

local FIGHT = assert(find_upvalue(M.on_game_start, "FIGHT"))
local roles_tbl = assert(find_upvalue(M.get_role, "roles"))
local groups_tbl = assert(find_upvalue(M.last_combat_at, "groups"))
local update_squad_fn = assert(find_upvalue(M.on_game_start, "update_squad"))
local task_ignores_fn = assert(M.task_ignores)
local record_incoming_fire_fn = assert(find_upvalue(M.on_game_start, "record_incoming_fire"))

local serial = 40000
local function combat_case(name, fn)
  F.reset()
  Q.reset()
  F.routes(nil)
  F.walls({})
  F.roofs({})
  F.heights(nil)
  F.water({})
  F.native_rays(true)
  serial = serial + 1000
  fn(serial)
  F.routes(nil)
  F.walls({})
  F.roofs({})
  F.heights(nil)
  F.water({})
  passed = passed + 1
  print("PASS " .. name)
end

combat_case("R22_2a_try_fallback_during_entry_and_clears_entry", function(x)
  assert(FIGHT.zombied.fallback_min == 7.5, "Option A requires zombied_fallback_min to stay 7.5")
  local _, men = F.squad("r22_entry", x, 0, 2, 0)
  local npc, mate = men[1], men[2]
  local _, foes = F.enemies(x, 4.0, 1)
  local zomb = foes[1]
  zomb.faction = "zombied"
  zomb.character_community = function() return "zombied" end
  npc.pos = F.vec(x, 0)
  mate.pos = F.vec(x + 2, 0)
  zomb.pos = F.vec(x, 4.0)
  F.engage(men, foes)
  F.advance(400)
  local tg = F.time()
  roles_tbl[npc:id()] = { role = "assault", entry = true, expire = tg + 5000 }
  local info = { zomb_threats = { zomb:position() } }
  FIGHT.zombied.active[npc:id()] = nil
  FIGHT.zombied.cooldown[npc:id()] = nil
  local ok = FIGHT.zombied.try_fallback(npc, zomb, zomb:position(), info, men, tg, "assault", nil, nil, nil)
  assert(ok == true, "try_fallback must succeed at 4.0m during r.entry")
  local r = roles_tbl[npc:id()]
  assert(r and r.zomb_fallback == true, "role must mark zomb_fallback=true")
  assert(r.entry == nil, "set_role must clear r.entry after pullback starts")
  assert(FIGHT.zombied.active[npc:id()] and FIGHT.zombied.active[npc:id()].close == true, "active pullback must remember close=true")
  -- Multi-tick continuation after r.entry has been cleared must keep honoring close pullback
  local ok2 = FIGHT.zombied.try_fallback(npc, zomb, zomb:position(), info, men, tg + 250, "assault", nil, nil, nil)
  assert(ok2 == true, "active close pullback must continue on next tick after r.entry is cleared")
end)

combat_case("R22_2b_indoor_or_assault_bypasses_cap_at_4_5m", function(x)
  local _, men = F.squad("r22_cap", x, 0, 2, 0)
  local npc, mate = men[1], men[2]
  local _, foes = F.enemies(x, 4.5, 1)
  local zomb = foes[1]
  zomb.faction = "zombied"
  zomb.character_community = function() return "zombied" end
  npc.pos = F.vec(x, 0)
  mate.pos = F.vec(x + 2, 0)
  zomb.pos = F.vec(x, 4.5)
  F.roofs({ { x - 20, -20, x + 20, 20, 3.5 } })
  F.walls({
    { x - 10, -14, x - 10, 14, 4 },
    { x + 10, -14, x + 10, 14, 4 },
    { x - 10, 14, x + 10, 14, 4 },
  })
  assert(Q.indoor(npc:position()) == true, "R22_2b fixture must be truly indoor")
  F.engage(men, foes)
  F.advance(400)
  local tg = F.time()
  -- Fill the normal cap (1 of 2 fighters already pulling back)
  FIGHT.zombied.active[mate:id()] = { vid = mate:level_vertex_id(), until_at = tg + 5000 }
  FIGHT.zombied.active[npc:id()] = nil
  FIGHT.zombied.cooldown[npc:id()] = nil
  local info = { zomb_threats = { zomb:position() } }
  local ok = FIGHT.zombied.try_fallback(npc, zomb, zomb:position(), info, men, tg, "assault", nil, nil, nil)
  assert(ok == true, "close_fallback <=6.5m must bypass active_n >= cap")
end)

combat_case("R22_2c_outdoor_base_defense_stays_blocked_at_5_5m", function(x)
  local _, men = F.squad("r22_base", x, 0, 2, 0)
  local npc, mate = men[1], men[2]
  local _, foes = F.enemies(x, 5.5, 1)
  local zomb = foes[1]
  zomb.faction = "zombied"
  zomb.character_community = function() return "zombied" end
  npc.pos = F.vec(x, 0)
  mate.pos = F.vec(x + 2, 0)
  zomb.pos = F.vec(x, 5.5)
  F.engage(men, foes)
  F.advance(400)
  local tg = F.time()
  local info = { zomb_threats = { zomb:position() } }
  FIGHT.zombied.active[npc:id()] = nil
  FIGHT.zombied.cooldown[npc:id()] = nil
  local home_pos = F.vec(x, -10)
  local ok = FIGHT.zombied.try_fallback(npc, zomb, zomb:position(), info, men, tg, "defend", home_pos, 55 ^ 2, 40)
  assert(ok == false, "Option A: outdoor base defense at 5.5m (<7.5m) must NOT fallback")
end)

combat_case("R22_2d_find_spot_pass2_allows_narrow_lane", function(x)
  local _, men = F.squad("r22_pass2", x, 0, 1, 0)
  local npc = men[1]
  local _, foes = F.enemies(x, 4.0, 1)
  local zomb = foes[1]
  zomb.faction = "zombied"
  zomb.character_community = function() return "zombied" end
  npc.pos = F.vec(x, 0)
  zomb.pos = F.vec(x, 4.0)
  local orig_narrow = FIGHT.nav.narrow_lane
  FIGHT.nav.narrow_lane = function() return true end
  local ok_fn = pcall(function()
    local tg = F.time()
    local vid = FIGHT.zombied.find_spot(npc, zomb:position(), 4.0, { zomb:position() }, tg, nil, nil, nil, 30, nil)
    assert(vid ~= nil, "Pass 2 must find a fallback spot even when narrow_lane returns true")
  end)
  FIGHT.nav.narrow_lane = orig_narrow
  assert(ok_fn, "find_spot Pass 2 check failed")
end)

combat_case("R22_3a_redeploy_not_cancelled_by_unseen_81m_nonhit", function(x)
  local sq, men = F.squad("r22_redep", x, 0, 2, 0)
  local npc = men[1]
  local _, foes = F.enemies(x, 81, 1)
  local shooter = foes[1]
  npc.pos = F.vec(x, 0)
  shooter.pos = F.vec(x, 81)
  F.walls({ { x - 10, 40, x + 10, 40, 10 } })
  F.advance(300)
  local tg = F.time()
  local g = { id = sq.id, name = "r22_redep", redeploy_until = tg + 10000, redeploy_at = tg - 3000, redeploy_from_combat = true, redeploy_hits = 0 }
  groups_tbl[sq.id] = g
  -- Unseen 81m non-hit -> must NOT cancel
  record_incoming_fire_fn(npc, shooter, tg, sq, nil, false, false)
  assert(g.redeploy_until ~= nil, "unseen 81m non-hit must NOT cancel redeploy_until")
  -- Confirmed hit -> MUST cancel
  record_incoming_fire_fn(npc, shooter, tg + 100, sq, nil, false, true)
  assert(g.redeploy_until == nil, "confirmed hit MUST cancel redeploy_until")
  -- Reset and test close unseen <=45m fire -> MUST cancel
  g.redeploy_until = tg + 10000
  g.redeploy_at = tg - 3000
  g.redeploy_hits = 0
  shooter.pos = F.vec(x, 35)
  record_incoming_fire_fn(npc, shooter, tg + 200, sq, nil, false, false)
  assert(g.redeploy_until == nil, "close (<=45m) hostile fire MUST cancel redeploy_until")
end)

combat_case("R22_3b_task_ignores_ordered_march_far_enemy", function(x)
  local sq, men = F.squad("r22_ord", x, 0, 2, 0)
  local npc = men[1]
  local _, foes = F.enemies(x, 120, 1)
  local foe = foes[1]
  npc.pos = F.vec(x, 0)
  foe.pos = F.vec(x, 120)
  local dest_id = F.fresh_id()
  local dest = { id = dest_id, is_smart = true, owning_faction = "csky", position = F.vec(x, 130), props = { territory = 1 }, name = function() return "r22_dest" end }
  F.smarts[dest_id] = dest
  sq.current_action = 0
  sq.assigned_target_id = dest.id
  sq.player_id = "csky"
  F.walls({ { x - 15, 60, x + 15, 60, 10 } })
  F.advance(400)
  local tg = F.time()
  sq.gw_order_target = dest.id
  sq.gw_order_at = tg
  assert(FIGHT.player_order(sq, tg) == true, "FIGHT.player_order must be true for R22_3b")
  -- Force squad_engaged to contain foe so we test own_fight_cap / eng_cap specifically
  local orig_eng = FIGHT.squad_engaged
  FIGHT.squad_engaged = function() return { [foe:id()] = true } end
  local ignored
  local ok_p, err_p = pcall(function()
    ignored = task_ignores_fn(npc, foe)
  end)
  FIGHT.squad_engaged = orig_eng
  assert(ok_p, "task_ignores errored: " .. tostring(err_p))
  assert(ignored == true, "ordered_march must ignore unseen enemy at 120m (outside order_own_fight_sqr 75m)")
end)

combat_case("R22_3c_update_squad_releases_far_unseen_march", function(x)
  local sq, men = F.squad("r22_rel", x, 0, 2, 0)
  local _, foes = F.enemies(x, 95, 1)
  local foe = foes[1]
  men[1].pos = F.vec(x, 0)
  men[2].pos = F.vec(x + 2, 0)
  foe.pos = F.vec(x, 95)
  local dest_id = F.fresh_id()
  local dest = { id = dest_id, is_smart = true, owning_faction = "csky", position = F.vec(x, 200), props = { territory = 1 }, name = function() return "r22_rel_dest" end }
  F.smarts[dest_id] = dest
  sq.current_action = 0
  sq.assigned_target_id = dest.id
  sq.player_id = "csky"
  F.walls({ { x - 20, 50, x + 20, 50, 10 } })
  F.engage(men, foes)
  F.advance(400)
  local tg = F.time()
  roles_tbl[men[1]:id()] = { role = "cover", expire = tg + 5000 }
  roles_tbl[men[2]:id()] = { role = "cover", expire = tg + 5000 }
  local g = { id = sq.id, name = "r22_rel", mode = "assault", seen = {}, next_update = 0 }
  groups_tbl[sq.id] = g
  update_squad_fn(sq, tg)
  assert(g.mode == nil, "marching squad with visible_count==0, not hot, min_near=95m (>75m) must call roles_off()")
  assert(roles_tbl[men[1]:id()] == nil and roles_tbl[men[2]:id()] == nil, "roles must be cleared by roles_off()")
end)

print(string.format("OK %d/%d", passed, passed))

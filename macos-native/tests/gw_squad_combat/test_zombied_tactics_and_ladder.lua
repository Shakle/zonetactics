-- Focused unit & integration tests for 3 combat AI improvements:
--   1. hold_flank_fire & allow_open_def vs outnumbered against zombied (preserving human-vs-human behavior & safety gates)
--   2. Finishing lying/rising zombied with STRICT standing-enemy priority (gw_squad_combat, gw_squad_tactics, xrs_kill_wounded)
--   3. Smoother oncoming UP vs DOWN yield on ladders via upper-ally downward destination intent (with anti-deadlock & roof-defender guards)
--
-- Usage:
--   /opt/homebrew/bin/luajit macos-native/tests/gw_squad_combat/test_zombied_tactics_and_ladder.lua
--   SIM_SMART_COVER=1 /opt/homebrew/bin/luajit macos-native/tests/gw_squad_combat/test_zombied_tactics_and_ladder.lua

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
local M, Q, V = F.M, F.Q, F.vec

local function get_upval(fn, target)
  for i = 1, 80 do
    local name, val = debug.getupvalue(fn, i)
    if not name then break end
    if name == target then return val end
  end
  return nil
end

local FIGHT = assert(get_upval(M.evaluator_squad_combat.evaluate, "FIGHT"), "FIGHT upvalue missing")
local ROLES = assert(get_upval(M.get_role, "roles"), "roles upvalue missing")
local HIT_AT = assert(get_upval(M.evaluator_squad_combat.evaluate, "hit_at"), "hit_at upvalue missing")

local function tag_comm(list, comm)
  for _, n in ipairs(list) do
    n.character_community = function() return comm end
  end
end

local passed, serial = 0, 260000
local function case(name, fn)
  F.reset(); Q.reset(); F.routes(nil); F.walls({})
  if F.water then F.water({}) end
  if F.roofs then F.roofs({}) end
  F.path_around(false); F.heights(nil); F.native_rays(false)
  _G.gw_zombied = nil
  serial = serial + 4000
  local ok, err = pcall(fn, serial)
  _G.gw_zombied = nil
  assert(ok, name .. " FAILED: " .. tostring(err))
  passed = passed + 1
  print("PASS " .. name)
end

local function make_home(x, z, props)
  local hid = F.fresh_id()
  F.smarts[hid] = {
    id = hid, is_smart = true, owning_faction = "csky", position = V(x, z),
    props = props or { base = 1 }, m_game_vertex_id = 1, m_level_vertex_id = 1,
    name = function() return "smart_" .. hid end,
  }
  return hid, F.smarts[hid]
end

local function vid_at(x, z)
  return (math.floor(x + 0.5) + 5000) * 10000 + (math.floor(z + 0.5) + 5000)
end

--==================================================================================================
-- GROUP 1: hold_flank_fire & allow_open_def vs outnumbered against zombied
--==================================================================================================

case("1A_hold_flank_fire_keeps_firing_when_outnumbered_by_zombied", function(x)
  F.native_rays(true)
  local hid = make_home(x, 0, { base = 1 })
  -- Low wall to the side (not blocking straight front), so reposition has real cover candidates if triggered
  F.walls({
    { x - 6, 2.4, x - 2, 2.4, 1.1 },
    { x + 2, 2.4, x + 6, 2.4, 1.1 },
  })
  local _, men = F.squad("hf_z", x, 0, 1, 1, hid)
  local _, foes = F.enemies(x, 24, 3) -- 24m (> 20m human flank limit, <= exec_range)
  tag_comm(men, "stalker"); tag_comm(foes, "zombied")
  local npc, z = men[1], foes[1]
  npc.weapon_name = "wpn_ak74"
  npc.ammo[1] = 30
  npc.health = 0.95
  F.engage(men, { z })
  F.tick(men, 250)

  local tg = F.time()
  local sc = F.scheme(npc)
  local st = sc.st
  local start_vid = npc:level_vertex_id()
  ROLES[npc:id()] = {
    role = "hold", anchor = start_vid, target_id = z:id(),
    outnumbered = true, expire = tg + 6000,
    leash_center = V(x, 0), leash_sqr = 45 ^ 2,
  }
  st.vid = start_vid
  st.at_cover = true
  st.kind = "window" -- flanked: rate_position now sees "open"
  st.check_at = 0
  st.stay_until = tg + 30000
  st.bad = {}
  HIT_AT[npc:id()] = nil

  sc.act:execute()
  assert(st.vid == start_vid and st.at_cover == true,
    string.format("outnumbered hold defender vs zombied at 24m must hold_flank_fire without abandoning spot (vid=%s vs %s, at_cover=%s)",
      tostring(st.vid), tostring(start_vid), tostring(st.at_cover)))
  assert(npc.state and npc.state:find("fire", 1, true),
    "outnumbered hold defender vs zombied must stay firing (state=" .. tostring(npc.state) .. ")")
end)

case("1B_hold_flank_fire_preserves_outnumbered_reposition_vs_humans", function(x)
  F.native_rays(true)
  local hid = make_home(x, 0, { base = 1 })
  F.walls({
    { x - 6, 2.4, x - 2, 2.4, 1.1 },
    { x + 2, 2.4, x + 6, 2.4, 1.1 },
  })
  local _, men = F.squad("hf_h", x, 0, 1, 1, hid)
  local _, foes = F.enemies(x, 24, 3)
  tag_comm(men, "stalker"); tag_comm(foes, "bandit")
  local npc, h = men[1], foes[1]
  npc.weapon_name = "wpn_ak74"
  npc.ammo[1] = 30
  npc.health = 0.95
  F.engage(men, { h })
  F.tick(men, 250)

  local tg = F.time()
  local sc = F.scheme(npc)
  local st = sc.st
  local start_vid = npc:level_vertex_id()
  ROLES[npc:id()] = {
    role = "hold", anchor = start_vid, target_id = h:id(),
    outnumbered = true, expire = tg + 6000,
    leash_center = V(x, 0), leash_sqr = 45 ^ 2,
  }
  st.vid = start_vid
  st.at_cover = true
  st.kind = "window"
  st.check_at = 0
  st.stay_until = tg + 30000
  st.bad = {}
  HIT_AT[npc:id()] = nil

  sc.act:execute()
  assert(st.vid ~= start_vid or not st.at_cover,
    "outnumbered hold defender vs human bandits at 24m MUST still reposition off flanked open cover")
end)

case("1C_hold_flank_fire_vs_zombied_respects_hp_hit_pinned_and_safe_lane", function(x)
  F.native_rays(true)
  local hid = make_home(x, 0, { base = 1 })
  F.walls({
    { x - 6, 2.4, x - 2, 2.4, 1.1 },
    { x + 2, 2.4, x + 6, 2.4, 1.1 },
  })
  local _, men = F.squad("hf_gates", x, 0, 2, 1, hid)
  local _, foes = F.enemies(x, 24, 2)
  tag_comm(men, "stalker"); tag_comm(foes, "zombied")
  local npc, ally, z = men[1], men[2], foes[1]
  npc.weapon_name = "wpn_ak74"
  npc.ammo[1] = 30
  ally.pos = V(x + 20, -10) -- out of lane initially
  F.engage(men, { z })
  F.tick(men, 250)

  local function run_gate(mutator, label)
    local tg = F.time()
    local sc = F.scheme(npc)
    local st = sc.st
    local start_vid = vid_at(x, 0)
    npc.pos = V(x, 0)
    npc.health = 0.95
    ally.pos = V(x + 20, -10)
    HIT_AT[npc:id()] = nil
    ROLES[npc:id()] = {
      role = "hold", anchor = start_vid, target_id = z:id(),
      outnumbered = true, expire = tg + 6000,
      leash_center = V(x, 0), leash_sqr = 45 ^ 2,
    }
    st.vid = start_vid
    st.at_cover = true
    st.kind = "window"
    st.check_at = 0
    st.stay_until = tg + 30000
    st.cover_upgrade_at = nil
    st.cover_search_at = 0
    st.safe_refuge, st.escape_until, st.escape_focus = nil, nil, nil
    st.bad = {}
    npc.state = nil
    mutator(tg, st)
    sc.act:execute()
    assert(st.cover_upgrade_at == nil and
        ((st.vid ~= start_vid) or (not st.at_cover) or not (npc.state and npc.state:find("fire", 1, true))),
      label .. ": hold_flank_fire must NOT override safety gate vs zombied (vid=" ..
        tostring(st.vid) .. ", at_cover=" .. tostring(st.at_cover) ..
        ", cover_upgrade_at=" .. tostring(st.cover_upgrade_at) ..
        ", kind=" .. tostring(st.kind) .. ", state=" .. tostring(npc.state) .. ")")
    F.advance(500)
  end

  -- Low HP (<0.65)
  run_gate(function() npc.health = 0.55 end, "HP<0.65")
  -- Recent hit (<3000ms)
  run_gate(function(tg) HIT_AT[npc:id()] = tg - 1000 end, "hit_at<3000ms")
  -- Blocked safe_lane (ally directly in front of muzzle)
  run_gate(function() ally.pos = V(x, 4) end, "blocked_safe_lane")
  -- Pinned under fire (under_fire via recent hostile impacts from 2 shooters)
  run_gate(function()
    for _ = 1, 3 do
      F.callbacks.npc_on_hear_callback(npc, foes[1]:id(), "WPN_hit", 4, 1, npc.pos)
      F.callbacks.npc_on_hear_callback(npc, foes[2]:id(), "WPN_hit", 4, 1, npc.pos)
      F.advance(60)
    end
    assert(Q.under_fire(npc:id(), F.time()), "setup: npc must be under_fire/pinned")
  end, "pinned_under_fire")
end)

case("1D_allow_open_def_outnumbered_zombied_vs_humans", function(x)
  F.native_rays(true)
  -- Wide wall behind center leaves defenders at z=0 blind with no corners in perimeter;
  -- open ground around center (z=12) has clear LOS to z=36 (no cover walls near it).
  F.walls({
    { x - 60, 4.4, x + 60, 4.4, 3.0 },
  })
  local hid = make_home(x, 12, { base = 1 })
  local _, men = F.squad("aod_z", x, 0, 2, 1, hid)
  local _, foes = F.enemies(x, 36, 5) -- outnumbered 2 vs 5, focus <= 45m from center (24m)
  tag_comm(men, "stalker"); tag_comm(foes, "zombied")
  for _, n in ipairs(men) do n.can_see = false; n.ammo[1] = 90 end
  F.engage(men, foes)
  local saw_open_post = false
  local dbg_info = {}
  for k = 1, 36 do
    F.tick(men, 250)
    for _, n in ipairs(men) do
      local r = ROLES[n:id()]
      if r and r.open_post then saw_open_post = true end
      if k == 24 or k == 32 then
        dbg_info[#dbg_info + 1] = string.format("k=%d z=%.1f role=%s out=%s open=%s anc=%s",
          k, n.pos.z, tostring(r and r.role), tostring(r and r.outnumbered), tostring(r and r.open_post),
          tostring(r and r.anchor and (r.anchor % 10000 - 5000)))
      end
    end
  end
  assert(saw_open_post, "outnumbered blind defenders vs pure zombied horde must be allowed open defensive posts: " .. table.concat(dbg_info, " | "))

  -- Same geometry against human bandits within 45m: allow_open_def stays false
  F.reset(); Q.reset(); F.walls({ { x + 300 - 60, 4.4, x + 300 + 60, 4.4, 3.0 } }); F.native_rays(true)
  local hid2 = make_home(x + 300, 12, { base = 1 })
  local _, men2 = F.squad("aod_h", x + 300, 0, 2, 1, hid2)
  local _, foes2 = F.enemies(x + 300, 36, 5)
  tag_comm(men2, "stalker"); tag_comm(foes2, "bandit")
  for _, n in ipairs(men2) do n.can_see = false; n.ammo[1] = 90 end
  F.engage(men2, foes2)
  for _ = 1, 36 do
    F.tick(men2, 250)
    for _, n in ipairs(men2) do
      local r = ROLES[n:id()]
      assert(not (r and r.open_post), "outnumbered blind defenders vs human bandits within 45m must NOT take open_post")
    end
  end
end)

--==================================================================================================
-- GROUP 2: Finishing lying/rising zombied with STRICT standing-enemy priority
--==================================================================================================

case("2A_rising_zombied_finished_cleanly_in_multisquad_without_role_wipe", function(x)
  F.native_rays(true)
  local hid = make_home(x, 0, { base = 1 })
  local _, men = F.squad("fin_rz", x, 0, 3, 1, hid)
  -- Put 3rd ally 30m behind the rising zombie to verify downward safe_lane backstop cap
  men[1].pos = V(x, 0)
  men[2].pos = V(x - 6, 0)
  men[3].pos = V(x, 42)
  local _, foes = F.enemies(x, 12, 1)
  tag_comm(men, "stalker"); tag_comm(foes, "zombied")
  local rz = foes[1]
  rz.lying = true
  rz.health = 0.38
  _G.gw_zombied = { is_rising = function(o) return o ~= nil and o:id() == rz:id() end }

  for _, n in ipairs(men) do n.ammo[1] = 90; n.enemy = rz end
  M.note_rising_zombied(rz, men[1], F.time())

  local fired_at_rz = 0
  local kept_finish = false
  for _ = 1, 16 do
    F.tick(men, 250)
    if M.get_role(men[1]:id()) == "finish" then kept_finish = true end
    for _, n in ipairs(men) do
      if n.state and n.state:find("fire", 1, true) and n.target and
          ((n.target.look_object and rawequal(n.target.look_object, rz)) or n.target.look_position ~= nil) then
        fired_at_rz = fired_at_rz + 1
      end
    end
  end
  assert(kept_finish, "finisher must keep 'finish' role across squadmate update_squad ticks when no standing enemy exists")
  assert(fired_at_rz >= 4, "finisher must shoot rising zombied even with distant ally 30m behind target (shots=" .. fired_at_rz .. ")")

  -- Verify ally directly in front (between shooter and rising zombie) STILL blocks safe_lane
  assert(Q.safe_lane(men[1], rz.pos, F.time(), nil, nil, true) == true, "30m behind lying target must be safe")
  men[3].pos = V(x, 5) -- right between shooter (0) and rising zombie (12)!
  F.advance(200)
  assert(Q.safe_lane(men[1], rz.pos, F.time(), nil, nil, true) == false, "ally between shooter and rising zombie MUST block safe_lane")
  men[3].pos = V(x, 14) -- 2m right behind rising zombie (12)!
  F.advance(200)
  assert(Q.safe_lane(men[1], rz.pos, F.time(), nil, nil, true) == false, "ally 2m behind rising zombie MUST block safe_lane")
end)

case("2B_hold_defender_without_visible_standing_enemy_finishes_rising_zombied", function(x)
  F.native_rays(true)
  local hid = make_home(x, 0, { base = 1 })
  -- Wall hides far standing zombie from men[1], while men[2] fights it; rising zombie lies near men[1]
  F.walls({ { x - 5, 22, x + 5, 22, 3.0 } })
  local _, men = F.squad("fin_split", x, 0, 2, 1, hid)
  men[1].pos = V(x, 0)
  men[2].pos = V(x + 12, 10)
  local _, foes = F.enemies(x, 30, 2)
  tag_comm(men, "stalker"); tag_comm(foes, "zombied")
  local standing_z, rz = foes[1], foes[2]
  standing_z.pos = V(x, 32)
  rz.pos = V(x, 9)
  rz.lying = true
  rz.health = 0.38
  _G.gw_zombied = { is_rising = function(o) return o ~= nil and o:id() == rz:id() end }

  men[1].ammo[1] = 90; men[2].ammo[1] = 90
  men[1].enemy = rz
  men[2].enemy = standing_z
  -- Put men[1] into active "hold" role while squad is fighting (previously triggered skip_fin & skipped elseif has_rising_threat!)
  ROLES[men[1]:id()] = { role = "hold", anchor = men[1]:level_vertex_id(), target_id = standing_z:id(), expire = F.time() + 6000 }
  M.note_rising_zombied(rz, men[1], F.time())

  local men1_finished = false
  for _ = 1, 10 do
    F.tick(men, 250)
    if M.get_role(men[1]:id()) == "finish" then men1_finished = true end
  end
  assert(men1_finished, "hold defender seeing no standing enemy must take 'finish' role on nearby rising zombied even while squadmate fights elsewhere")
end)

case("2C_strict_standing_enemy_priority_aborts_finish_rising_immediately", function(x)
  F.native_rays(true)
  local hid = make_home(x, 0, { base = 1 })
  local _, men = F.squad("prio_st", x, 0, 2, 1, hid)
  local _, foes = F.enemies(x, 18, 2)
  tag_comm(men, "stalker"); tag_comm(foes, "zombied")
  local npc = men[1]
  local standing_z, rz = foes[1], foes[2]
  standing_z.pos = V(x, 18) -- 18m: previously OUTSIDE old 14m abort threshold!
  rz.pos = V(x + 3, 8)
  rz.lying = true; rz.health = 0.38
  _G.gw_zombied = { is_rising = function(o) return o ~= nil and o:id() == rz:id() end }
  npc.ammo[1] = 90

  -- Start with standing_z unseen behind wall so npc takes finish_rising
  F.walls({ { x - 5, 13, x + 5, 13, 3.0 } })
  npc.enemy = rz
  M.note_rising_zombied(rz, npc, F.time())
  F.tick({ npc }, 250)
  assert(M.get_role(npc:id()) == "finish" and ROLES[npc:id()].finish_rising == true,
    "setup: npc must hold finish_rising when standing enemy is unseen behind wall")

  -- Case 2C.1: Standing enemy becomes visible at 18m (while npc.enemy is STILL the wounded rz!)
  F.walls({})
  assert(FIGHT.finish.standing_threat(npc, F.time(), rz, true) == true,
    "visible standing enemy in memory_visible_objects at 18m must trigger standing_threat even if best_enemy is wounded rz")
  assert(FIGHT.finish.has_rising_threat(npc, F.time(), rz) == false,
    "has_rising_threat must return false when standing enemy is visible")
  local ev = M.evaluator_squad_combat(npc, "ev_prio", F.scheme(npc).st)
  ev.object = npc
  assert(ev:evaluate() == false,
    "evaluator_squad_combat must immediately abort finish_rising when standing enemy is visible at 18m")
  -- Also npc_on_update must drop finish role immediately even inside next_npc cooldown
  F.callbacks.npc_on_update(npc, db.storage[npc:id()])
  assert(M.get_role(npc:id()) ~= "finish",
    "npc_on_update must clear finish_rising immediately when standing enemy becomes visible")

  -- Case 2C.2: Under fire / recent hit while standing enemy is unseen behind wall
  F.walls({ { x - 5, 13, x + 5, 13, 3.0 } })
  M.note_rising_zombied(rz, npc, F.time())
  F.tick({ npc }, 250)
  assert(M.get_role(npc:id()) == "finish", "setup 2C.2: npc re-acquires finish when standing enemy hidden again")
  HIT_AT[npc:id()] = F.time()
  assert(FIGHT.finish.standing_threat(npc, F.time(), rz, true) == true,
    "recent hit must trigger standing_threat and abort finish_rising")
  assert(ev:evaluate() == false, "evaluator_squad_combat must abort finish_rising when recently hit")
  HIT_AT[npc:id()] = nil
end)

case("2D_tactics_target_rising_shadowing_and_strict_priority", function(x)
  local _, men = F.squad("tac_rz", x, 0, 1)
  local _, foes = F.enemies(x, 15, 4)
  tag_comm(men, "stalker"); tag_comm(foes, "zombied")
  local npc = men[1]
  local ord_wounded, rising_z, sw_z, live_z = foes[1], foes[2], foes[3], foes[4]
  ord_wounded.character_community = function() return "bandit" end
  ord_wounded.pos = V(x, 6);  ord_wounded.lying = true
  rising_z.pos    = V(x, 10); rising_z.lying = true
  sw_z.pos        = V(x, 12); sw_z.lying = true
  live_z.pos      = V(x, 35); live_z.lying = false
  _G.gw_zombied = { is_rising = function(o) return o ~= nil and o:id() == rising_z:id() end }
  -- Simulate xrs_kill_wounded present on npc storage
  db.storage[npc:id()].kill_wounded = {}

  -- 1) Closer ordinary wounded bandit (6m) must NOT shadow visible rising zombied (10m)
  npc.enemy = live_z
  local chosen = Q.target(npc, { target_id = live_z:id() }, nil, 120)
  assert(chosen == rising_z and Q.finishing(npc:id(), rising_z:id()),
    "closer ordinary wounded (6m) must not shadow visible rising zombied (10m) when live enemy > 26m")

  -- 2) Standing enemy at 18m (<=26m) STRICTLY outranks rising zombied at 10m
  live_z.pos = V(x, 18)
  F.advance(250)
  local chosen_mid = Q.target(npc, { target_id = live_z:id() }, nil, 120)
  assert(chosen_mid == live_z and not Q.finishing(npc:id(), rising_z:id()),
    "visible standing enemy at 18m must strictly beat rising zombied at 10m")

  -- 3) Rising zombied at 15m (>13m, <=20m) with NO living enemy visible is NOT deferred to slow kill_wounded
  rising_z.pos = V(x, 15)
  ord_wounded.dead = true
  live_z.dead = true
  sw_z.dead = true
  npc.enemy = nil
  F.advance(250)
  local chosen_15 = Q.target(npc, {}, nil, 120)
  assert(chosen_15 == rising_z and Q.finishing(npc:id(), rising_z:id()),
    "visible rising zombied at 15m with no standing enemy must be targeted immediately (not deferred to kill_wounded)")

  -- 4) Second Wind downed zombied (not is_rising) at 12m: NEVER beats visible standing enemy (even at 35m),
  --    but IS targeted immediately when no standing enemy is visible
  rising_z.dead = true
  sw_z.dead = false
  live_z.dead = false
  live_z.pos = V(x, 35)
  npc.enemy = live_z
  F.advance(250)
  local chosen_sw_live = Q.target(npc, { target_id = live_z:id() }, nil, 120)
  assert(chosen_sw_live == live_z, "Second Wind downed zombied must NEVER interrupt a visible standing enemy")
  live_z.dead = true
  npc.enemy = nil
  F.advance(250)
  local chosen_sw_clear = Q.target(npc, {}, nil, 120)
  assert(chosen_sw_clear == sw_z, "Second Wind downed zombied with no standing enemy visible must be shot immediately")
end)

case("2E_xrs_kill_wounded_zombied_fast_finish_and_standing_priority", function()
  local kw_tg = 40000
  local kw_states = {}
  local stand_vis = false
  local z_is_rising = true
  local function mkv(vx, vy, vz)
    local t = { x = vx, y = vy, z = vz }
    function t:distance_to(o) local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z; return math.sqrt(dx*dx + dy*dy + dz*dz) end
    function t:distance_to_sqr(o) local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z; return dx*dx + dy*dy + dz*dz end
    function t:sub(a, b) return mkv(a.x - b.x, a.y - b.y, a.z - b.z) end
    return t
  end
  local kw_env
  kw_env = setmetatable({
    time_global = function() return kw_tg end,
    MAX_U32_TYPE_SIZE = 4294967295,
    MAX_COUNT_ID_SIZE = 65535,
    IsStalker = function(o) return o ~= nil end,
    IsMonster = function() return false end,
    IsWeapon = function(o) return o ~= nil end,
    IsWounded = function(o) return o and o._w == true end,
    character_community = function(o) return o:character_community() end,
    get_object_squad = function() return nil end,
    vector = function() return mkv(0, 0, 0) end,
    vector_rotate_y = function(v) return v end,
    game_object = { enemy = 2, level_path = 1 },
    object = { idle = 1 },
    stalker_ids = { property_alive = 1, property_enemy = 2, property_anomaly = 3, action_combat_planner = 4 },
    xr_evaluators_id = { sidor_wounded_base = 10, wounded_exist = 11 },
    xr_actions_id = { stohe_meet_base = 20, state_mgr = 21, alife = 22 },
    property_evaluator = {},
    action_base = { initialize = function() end, execute = function() end, finalize = function() end },
    class = function(name)
      return function(base)
        local c = {}
        c.__index = c
        setmetatable(c, {
          __index = base,
          __call = function(cls, ...)
            local o = setmetatable({}, cls)
            if o.__init then o:__init(...) end
            return o
          end,
        })
        kw_env[name] = c
      end
    end,
    super = function() end,
    printf = function() end,
    RegisterScriptCallback = function() end,
    ini_file = function()
      return {
        r_bool_ex = function() return true end,
        r_float_ex = function(_, _, k, d)
          if k == "min_timer" then return 1500 end
          if k == "max_timer" then return 2500 end
          return d
        end,
      }
    end,
    alun_utils = { parse_list = function() return {} end, try_go_backward = function() end },
    utils = {
      level_vertex_position = function() return mkv(0, 0, 0) end,
      send_to_nearest_accessible_vertex = function(_, v) return v end,
    },
    level = { object_by_id = function() return nil end },
    alife = function() return nil end,
    xr_sound = { set_sound_play = function() end },
    xr_danger = { has_danger = function() return false end },
    state_mgr = { set_state = function(_, s) kw_states[#kw_states + 1] = s end },
    gw_zombied = { is_rising = function(o) return z_is_rising and o:id() == 2 end },
    gw_squad_combat = {
      get_role = function() return "free" end,
      finish_claimed = function() return false end,
      wounded_movement_allowed = function() return true end,
    },
    gw_squad_tactics = { safe_lane = function() return true end },
    db = { storage = { [1] = {}, [2] = {} }, used_level_vertex_ids = {} },
  }, { __index = _G })
  -- Fix `class` upvalue self-reference
  local chunk = assert(loadfile("gamedata/scripts/xrs_kill_wounded.script"))
  setfenv(chunk, kw_env)
  chunk()

  local rz_vo = {
    id = function() return 2 end, alive = function() return true end,
    _w = true, wounded = function() return true end,
    character_community = function() return "zombied" end,
    position = function() return mkv(0, 0, 12) end,
    level_vertex_id = function() return 200 end,
    vertex_in_direction = function() return 201 end,
    bone_position = function() return mkv(0, 0.35, 12) end,
  }
  local live_vo = {
    id = function() return 3 end, alive = function() return true end,
    _w = false, wounded = function() return false end,
    character_community = function() return "zombied" end,
    position = function() return mkv(0, 0, 15) end,
  }
  kw_env.db.storage[2].object = rz_vo
  kw_env.db.storage[3] = { object = live_vo }
  local wpn = { id = function() return 9 end, get_state = function() return 0 end }
  local npc = {
    id = function() return 1 end, alive = function() return true end,
    wounded = function() return false end,
    active_item = function() return wpn end, best_weapon = function() return wpn end,
    set_item = function() end,
    best_enemy = function() return rz_vo end,
    relation = function() return 2 end,
    position = function() return mkv(0, 0, 0) end,
    direction = function() return mkv(0, 0, 1) end,
    level_vertex_id = function() return 100 end,
    path_type = function() return 1 end,
    set_path_type = function() end, inactualize_patrol_path = function() end,
    set_dest_level_vertex_id = function() end,
    bone_position = function() return mkv(0, 1.3, 0) end,
    see = function(_, o) return o == rz_vo or (stand_vis and o == live_vo) end,
    accessible = function() return true end,
    memory_visible_objects = function()
      local list = stand_vis and { { object = function() return rz_vo end }, { object = function() return live_vo end } }
        or { { object = function() return rz_vo end } }
      local i = 0
      return function() i = i + 1; return list[i] end
    end,
  }
  local st = kw_env.db.storage[1]
  local ev = kw_env.eva_kill_wounded("ev_kw", st)
  ev.object = npc
  local act = kw_env.act_kill_wounded("act_kw", st)
  act.object = npc

  -- 1) No standing enemy: evaluates true and fires from place (12m) with fast <=150ms timer
  assert(ev:evaluate() == true, "xrs_kill_wounded must engage rising zombied when no standing enemy exists")
  act:initialize()
  act:execute()
  assert(st.timer ~= nil and (st.timer - kw_tg) <= 150,
    "xrs_kill_wounded must trigger fast <=150ms finish on visible zombied from 12m (delta=" .. tostring(st.timer and (st.timer - kw_tg)) .. ")")
  kw_tg = kw_tg + 200
  act:execute()
  assert(kw_states[#kw_states] == "threat_sniper_fire",
    "xrs_kill_wounded must open fire on rising zombied after <=200ms (got " .. tostring(kw_states[#kw_states]) .. ")")

  -- 2) Standing enemy appears in memory_visible_objects while best_enemy is STILL rz_vo:
  --    BOTH evaluator (even within 100ms cache!) and action MUST immediately yield!
  stand_vis = true
  kw_tg = kw_tg + 10 -- still inside 100ms eval cache!
  assert(ev:evaluate() == false, "eva_kill_wounded must bypass positive cache and immediately yield to visible standing enemy")
  st.selected_id = 2
  act:execute()
  assert(st.selected_id == nil, "act_kill_wounded:execute must immediately release target when standing enemy becomes visible")

  -- 3) Combat-ignored standing enemy in memory_visible_objects must NOT falsely abort kill_wounded
  kw_env.xr_combat_ignore = { is_enemy = function(_, o) return o == rz_vo end }
  kw_tg = kw_tg + 200
  assert(ev:evaluate() == true, "combat-ignored standing object must NOT block xrs_kill_wounded on rising zombied")
end)

case("2F_rising_finish_dist_config_loaded", function()
  assert(FIGHT.finish.rising_dist == 17,
    "FIGHT.finish.rising_dist must load zombied_rising_finish_dist = 17 from gw_squad_combat.ltx, got " .. tostring(FIGHT.finish.rising_dist))
end)

case("2G_execute_downed_safe_lane_and_combat_ignored_standing_filter", function(x)
  F.native_rays(true)
  local hid = make_home(x, 0, { base = 1 })
  local _, men = F.squad("exec_dn", x, 0, 2, 1, hid)
  local _, foes = F.enemies(x, 12, 2)
  tag_comm(men, "stalker"); tag_comm(foes, "zombied")
  local npc, far_ally = men[1], men[2]
  local rz, ignored_live = foes[1], foes[2]
  npc.pos = V(x, 0); npc.ammo[1] = 90
  far_ally.pos = V(x, 42) -- 30m behind lying rz (must NOT block downward shot)
  rz.pos = V(x, 12); rz.lying = true; rz.health = 0.38
  ignored_live.pos = V(x, 95); ignored_live.lying = false -- outside garrison/combat_ignore
  _G.gw_zombied = { is_rising = function(o) return o ~= nil and o:id() == rz:id() end }

  -- 1) Combat-ignored standing entity in memory_visible_objects must NOT trigger standing_threat
  local orig_is_enemy = xr_combat_ignore.is_enemy
  xr_combat_ignore.is_enemy = function(a, b, ...)
    if b and b:id() == ignored_live:id() then return false end
    return orig_is_enemy(a, b, ...)
  end
  local ok_ig, err_ig = pcall(function()
    npc.enemy = rz
    assert(FIGHT.finish.standing_threat(npc, F.time(), rz, true) == false,
      "combat-ignored standing entity in memory_visible_objects must NOT falsely abort rising finish")

    -- 2) action_squad_combat:execute() firing at visible rising zombied via tactics.target
    --    must pass downed=true to safe_lane so distant ally 30m behind does NOT block fire/sidestep
    local tg = F.time()
    local sc = F.scheme(npc)
    local st = sc.st
    local start_vid = npc:level_vertex_id()
    ROLES[npc:id()] = {
      role = "hold", anchor = start_vid, target_id = rz:id(),
      expire = tg + 6000, leash_center = V(x, 0), leash_sqr = 45 ^ 2,
    }
    st.vid = start_vid; st.anchor = start_vid; st.anchor_role = "hold"
    st.at_cover = true; st.kind = "open"; st.bad = {}
    st.stay_until = tg + 30000; st.check_at = tg + 30000
    sc.act:execute()
    assert(npc.state and npc.state:find("fire", 1, true) and st.lane_blocked_since == nil,
      "action_squad_combat:execute must fire at rising zombied with ally 30m behind (state=" ..
        tostring(npc.state) .. ", lane_blocked=" .. tostring(st.lane_blocked_since) .. ")")
  end)
  xr_combat_ignore.is_enemy = orig_is_enemy
  assert(ok_ig, err_ig)
end)

--==================================================================================================
-- GROUP 3: Smoother oncoming UP vs DOWN yield on ladders
--==================================================================================================

-- Build a clean vertical ladder between ground (y=0, z=10) and roof (y=4, z=12)
local function build_ladder_case(x)
  F.walls({
    { x - 12, 11.4, x - 0.6, 11.4, 6 },
    { x + 0.4, 11.4, x + 12, 11.4, 6 },
    { x - 0.6, 9.4, x - 0.6, 11.4, 6 },
    { x + 0.4, 9.4, x + 0.4, 11.4, 6 },
  })
  F.heights(function(px, pz)
    if pz >= 11.5 then return 4.0 end
    if math.abs(px - x) <= 0.5 and pz >= 10.5 then return 2.0 end
    return 0.0
  end)
  F.routes({ x - 12, x + 12, 2, 20 })
  F.native_rays(true)
  local foot_vid = vid_at(x, 10)
  local rung_vid = vid_at(x, 11)
  local head_vid = vid_at(x, 12)
  local roof_vid = vid_at(x, 13)
  local ground_vid = vid_at(x, 8)
  -- Prime ladder zone discovery
  local lk = FIGHT.nav.ladder(rung_vid) or FIGHT.nav.ladder(foot_vid)
  assert(lk, "ladder zone must be discovered")
  local zone = FIGHT.nav.ladder_zone(lk)
  assert(zone, "ladder zone must exist")
  return {
    foot = foot_vid, rung = rung_vid, head = head_vid,
    roof = roof_vid, ground = ground_vid, zone = zone,
  }
end

case("3A_bottom_climber_yields_to_paused_upper_ally_with_downward_dest", function(x)
  local L = build_ladder_case(x)
  local _, men = F.squad("lad_pause", x, 8, 2)
  local climber, descender = men[1], men[2]
  climber.pos = vector():set(x, 0, 9.0)
  descender.pos = vector():set(x, 4, 13.0)
  -- Descender paused for 1 tick (move.stand) facing AWAY from ladder while firing/turning,
  -- but has active downward movement destination!
  descender.movement_type = function() return (move and move.stand) or 2 end
  descender.direction = function() return vector():set(0, 0, 1) end -- facing away while pausing to shoot
  local tg = F.time()

  -- (1) Via st_m.vid below mp.y - ladder_rise
  ROLES[descender:id()] = { role = "move", anchor = L.ground, expire = tg + 6000 }
  F.scheme(descender).st.vid = L.ground
  F.scheme(descender).st.at_cover = false
  local w_vid = FIGHT.nav.ladder_pass(climber, L.roof, tg)
  assert(w_vid ~= nil, "bottom climber must yield to paused upper ally whose st_m.vid is on ground floor")

  -- (2) Via rm.route.goal below mp.y - ladder_rise (even if st_m.vid is nil)
  F.scheme(descender).st.vid = nil
  ROLES[descender:id()] = { role = "move", anchor = L.roof, route = { goal = L.ground, done = false }, expire = tg + 6000 }
  local w_route = FIGHT.nav.ladder_pass(climber, L.roof, tg + 200)
  assert(w_route ~= nil, "bottom climber must yield to paused upper ally whose active route.goal is on ground floor")

  -- (3) Via rm.anchor when st_m.vid is nil and not at_cover
  ROLES[descender:id()] = { role = "hold", anchor = L.ground, expire = tg + 6000 }
  local w_anc = FIGHT.nav.ladder_pass(climber, L.roof, tg + 400)
  assert(w_anc ~= nil, "bottom climber must yield to paused upper ally whose active anchor is on ground floor")

  -- (4) Via rm.finish_goal when rm.role == "finish"
  ROLES[descender:id()] = { role = "finish", anchor = L.roof, finish_goal = L.ground, expire = tg + 6000 }
  local w_fin = FIGHT.nav.ladder_pass(climber, L.roof, tg + 600)
  assert(w_fin ~= nil, "bottom climber must yield to paused upper ally finishing a ground-floor target")
end)

case("3B_roof_defenders_and_guards_never_falsely_freeze_climber", function(x)
  local L = build_ladder_case(x)
  local _, men = F.squad("lad_guard", x, 8, 2)
  local climber, upper = men[1], men[2]
  climber.pos = vector():set(x, 0, 9.0)
  upper.pos = vector():set(x, 4, 13.0)
  upper.movement_type = function() return (move and move.stand) or 2 end
  upper.direction = function() return vector():set(0, 0, -1) end -- facing ladder top!
  local tg = F.time()

  -- (1) Stationary roof sentry with NO role (rm == nil) -> MUST NOT trigger
  ROLES[upper:id()] = nil
  assert(FIGHT.nav.ladder_pass(climber, L.roof, tg) == nil,
    "stationary upper ally with no role must NOT freeze bottom climber")

  -- (2) Elevated-hold roof defender shooting downward (enemy_pos on ground, even if anchor stale lower) -> MUST NOT trigger
  ROLES[upper:id()] = {
    role = "hold", anchor = L.ground, elevated_hold = true,
    enemy_pos = vector():set(x, 0, 4), expire = tg + 6000,
  }
  assert(FIGHT.nav.ladder_pass(climber, L.roof, tg + 100) == nil,
    "elevated_hold roof defender must NEVER falsely trigger down_waiter")

  -- (3) Overwatch defender -> MUST NOT trigger
  ROLES[upper:id()] = { role = "hold", anchor = L.ground, overwatch = true, expire = tg + 6000 }
  assert(FIGHT.nav.ladder_pass(climber, L.roof, tg + 200) == nil,
    "overwatch upper defender must NEVER falsely trigger down_waiter")

  -- (4) Ladder-hold defender watching top of ladder -> MUST NOT trigger
  ROLES[upper:id()] = { role = "hold", anchor = L.ground, ladder_hold = true, expire = tg + 6000 }
  assert(FIGHT.nav.ladder_pass(climber, L.roof, tg + 300) == nil,
    "ladder_hold upper defender must NEVER falsely trigger down_waiter")

  -- (5) Defender whose st_m.vid is on the upper floor (even if rm.anchor was stale on ground floor) -> MUST NOT trigger
  ROLES[upper:id()] = { role = "hold", anchor = L.ground, enemy_pos = vector():set(x, 0, 4), expire = tg + 6000 }
  F.scheme(upper).st.vid = L.roof
  F.scheme(upper).st.at_cover = true
  assert(FIGHT.nav.ladder_pass(climber, L.roof, tg + 400) == nil,
    "upper defender with st_m.vid on upper floor must NOT falsely trigger down_waiter")
  F.scheme(upper).st.vid = nil
  F.scheme(upper).st.at_cover = false

  -- (6) Expired role -> MUST NOT trigger
  ROLES[upper:id()] = { role = "move", anchor = L.ground, expire = tg - 1 }
  assert(FIGHT.nav.ladder_pass(climber, L.roof, tg + 500) == nil,
    "expired role must NOT trigger down_waiter")

  -- (7) Upper ally with no_climb_until active -> MUST NOT trigger
  ROLES[upper:id()] = { role = "move", anchor = L.ground, expire = tg + 6000 }
  F.scheme(upper).st.no_climb_until = tg + 5000
  assert(FIGHT.nav.ladder_pass(climber, L.roof, tg + 600) == nil,
    "upper ally with no_climb_until must NOT trigger down_waiter")
  F.scheme(upper).st.no_climb_until = nil

  -- (8) Upper ally actively walking AWAY from ladder top (dot < -0.2) -> MUST NOT trigger
  upper.movement_type = function() return (move and move.walk) or 1 end
  upper.direction = function() return vector():set(0, 0, 1) end -- walking away (+z) from top at z=12
  assert(FIGHT.nav.ladder_pass(climber, L.roof, tg + 700) == nil,
    "upper ally actively walking AWAY from ladder top must NOT trigger down_waiter")
end)

case("3C_bottom_yield_respects_3500ms_anti_deadlock_cap", function(x)
  local L = build_ladder_case(x)
  local _, men = F.squad("lad_cap", x, 8, 2)
  local climber, descender = men[1], men[2]
  climber.pos = vector():set(x, 0, 9.0)
  descender.pos = vector():set(x, 4, 13.0)
  descender.movement_type = function() return (move and move.stand) or 2 end
  local tg = F.time()
  ROLES[descender:id()] = { role = "move", anchor = L.ground, expire = tg + 10000 }
  F.scheme(descender).st.vid = L.ground
  F.scheme(descender).st.at_cover = false

  -- Yields up to 3500ms
  assert(FIGHT.nav.ladder_pass(climber, L.roof, tg) ~= nil, "initial yield at t=0")
  assert(FIGHT.nav.ladder_pass(climber, L.roof, tg + 1500) ~= nil, "still yields at t=1500ms")
  assert(FIGHT.nav.ladder_pass(climber, L.roof, tg + 3400) ~= nil, "still yields at t=3400ms")
  -- Hard 3500ms cap releases climber so it never deadlocks
  assert(FIGHT.nav.ladder_pass(climber, L.roof, tg + 3600) == nil,
    "bottom yield MUST release after 3500ms anti-deadlock cap")
end)

case("3D_mid_ladder_finisher_not_wiped_by_standing_threat_until_off_ladder", function(x)
  local L = build_ladder_case(x)
  local _, men = F.squad("lad_fin", x, 8, 2)
  local _, foes = F.enemies(x, 16, 2)
  tag_comm(men, "stalker"); tag_comm(foes, "zombied")
  local finisher, mate = men[1], men[2]
  local rz, standing_z = foes[1], foes[2]
  finisher.pos = vector():set(x, 2, 11.0) -- physically mid-ladder on rung cell
  mate.pos = vector():set(x, 0, 7.0)
  rz.pos = vector():set(x, 4, 15.0); rz.lying = true; rz.health = 0.38
  standing_z.pos = vector():set(x, 4, 18.0); standing_z.lying = false
  _G.gw_zombied = { is_rising = function(o) return o ~= nil and o:id() == rz:id() end }
  assert(FIGHT.nav.on_ladder_now(finisher) ~= nil, "setup: finisher must be on ladder")

  local tg = F.time()
  finisher.enemy = standing_z
  ROLES[finisher:id()] = {
    role = "finish", anchor = L.rung, target_id = rz:id(), finish_rising = true,
    finish_until = tg + 30000, expire = tg + 6000,
  }
  -- Mid-ladder: FIGHT.finish.update and npc_on_update MUST NOT wipe finish role to native combat
  FIGHT.finish.update(finisher, db.storage[finisher:id()], tg, 17, true)
  assert(M.get_role(finisher:id()) == "finish", "FIGHT.finish.update must not drop finish role while on ladder")
  F.callbacks.npc_on_update(finisher, db.storage[finisher:id()])
  assert(M.get_role(finisher:id()) == "finish", "npc_on_update must not drop finish role while on ladder")

  -- Once off ladder (ground floor), standing threat immediately clears finish role
  finisher.pos = vector():set(x, 0, 8.0)
  assert(FIGHT.nav.on_ladder_now(finisher) == nil, "setup: finisher must be off ladder")
  F.advance(250)
  F.callbacks.npc_on_update(finisher, db.storage[finisher:id()])
  assert(M.get_role(finisher:id()) ~= "finish", "once off ladder, visible standing enemy must immediately abort finish role")
end)

--==================================================================================================
-- GROUP 4: OpenXRay +2 compile & top-level local count limit (<= 185/200 for gw_squad_combat)
--==================================================================================================

case("4_openxray_compile_and_local_count_limits", function()
  local scripts = {
    { path = "gamedata/scripts/gw_squad_combat.script", max_total = 185 },
    { path = "gamedata/scripts/gw_squad_tactics.script", max_total = 198 },
    { path = "gamedata/scripts/xrs_kill_wounded.script", max_total = 198 },
  }
  for _, item in ipairs(scripts) do
    local fh = assert(io.open(item.path, "rb"), "cannot open " .. item.path)
    local src = fh:read("*a")
    fh:close()
    local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
    assert(fn, item.path .. " failed OpenXRay +2 compile: " .. tostring(cerr))
    local lo, hi = 0, 200
    while lo < hi do
      local mid = math.floor((lo + hi + 1) / 2)
      local pad = {}
      for i = 1, mid do pad[i] = "local _p" .. i end
      if loadstring("local function _xr_wrap(_p0, _p1)\n" .. table.concat(pad, "; ") .. "\n" .. src .. "\nend") then
        lo = mid
      else
        hi = mid - 1
      end
    end
    local total = 200 - lo
    assert(total <= item.max_total,
      string.format("%s OX+2 local count %d/200 exceeds limit %d/200", item.path, total, item.max_total))
  end
end)

print(string.format("ALL ZOMBIED TACTICS & LADDER TESTS PASSED (%d cases)", passed))

-- Regression tests for immediate return fire when a squad is under fire in weapon range.
-- Usage: SIM_SMART_COVER=1 FIXTURE=macos-native/tests/gw_squad_combat/sim_dynamics.lua luajit sim_immediate_return_fire.lua gamedata/scripts/gw_squad_combat.script gamedata/configs/ai_tweaks/gw_squad_combat.ltx
assert(os.getenv("SIM_SMART_COVER") == "1", "requires SIM_SMART_COVER=1")
local base = arg[0]:match("^(.*/)") or ""
dofile(os.getenv("FIXTURE") or (base .. "sim_dynamics.lua"))

local F = assert(GW_COMBAT_FIXTURE)
local M, Q = F.M, F.Q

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

local function vid_of(p)
  return level.vertex_id(p)
end

local function pos_of(vid)
  return utils.level_vertex_position(vid)
end

local function is_firing(npc)
  return npc.state ~= nil and npc.state:find("_fire", 1, true) ~= nil
end

local passed = 0
local serial = 250000
local function case(name, fn)
  F.reset()
  Q.reset()
  F.walls({})
  F.roofs({})
  F.native_rays(true)
  serial = serial + 2000
  fn(serial)
  F.walls({})
  F.roofs({})
  passed = passed + 1
  print("PASS " .. name)
end

-- Case 1: Hot 70m rifle & 48m SMG range symmetry
case("1_hot_range_symmetry_rifles_and_smgs", function(x)
  local sq, men = F.squad("hot_rng", x, 0, 3, 0)
  local _, foes = F.enemies(x, 70, 2)
  F.engage(men, foes)
  assert(Q.firing_range(men[1]:active_item()) == 65, "base rifle firing_range stays 65")
  F.callbacks.npc_on_hit_callback(men[1], 0.05, nil, foes[1], 3)
  F.tick(men, 250)
  local eff = FIGHT.effective_range(men[1], men[1]:active_item(), F.time())
  assert(eff == 85, "hot rifle effective_range must be 85m, got " .. tostring(eff))
  assert(Q.needs_advance(men[1], foes[1], foes[1].pos, F.time(), nil, eff) == false,
    "seeing rifleman under fire at 70m must NOT need advance")
  local fired = 0
  for _, m in ipairs(men) do
    local r = roles_tbl[m:id()]
    assert(r and r.role == "cover", "hot 70m rifle squad holds firing line instead of bounding: " .. tostring(r and r.role))
    if is_firing(m) then fired = fired + 1 end
  end
  assert(fired >= 2, "hot 70m rifle squad must open return fire immediately (got " .. fired .. ")")

  -- SMG at 48m (> 42m base, <= 52m hot)
  F.reset(); Q.reset()
  local _, smg_men = F.squad("smg_hot", x + 500, 0, 2, 0)
  local _, smg_foes = F.enemies(x + 500, 48, 1)
  for _, m in ipairs(smg_men) do m.weapon_name = "wpn_mp5" end
  F.engage(smg_men, smg_foes)
  assert(Q.firing_range(smg_men[1]:active_item()) == 42, "base SMG firing_range stays 42")
  F.callbacks.npc_on_hit_callback(smg_men[1], 0.05, nil, smg_foes[1], 3)
  F.tick(smg_men, 250)
  local smg_eff = FIGHT.effective_range(smg_men[1], smg_men[1]:active_item(), F.time())
  assert(smg_eff == 52, "hot SMG effective_range must be 52m, got " .. tostring(smg_eff))
  assert(Q.needs_advance(smg_men[1], smg_foes[1], smg_foes[1].pos, F.time(), nil, smg_eff) == false,
    "hot SMG at 48m must NOT need advance")
  assert(is_firing(smg_men[1]) or is_firing(smg_men[2]), "hot SMG squad at 48m returns fire immediately")

  -- Non-hot rifle squad at 70m still advances
  F.reset(); Q.reset()
  local _, quiet_men = F.squad("quiet_70", x + 1000, 0, 2, 0)
  local _, quiet_foes = F.enemies(x + 1000, 70, 1)
  F.engage(quiet_men, quiet_foes)
  F.tick(quiet_men, 250)
  local qeff = FIGHT.effective_range(quiet_men[1], quiet_men[1]:active_item(), F.time())
  assert(qeff == 65 and Q.needs_advance(quiet_men[1], quiet_foes[1], quiet_foes[1].pos, F.time(), nil, qeff) == true,
    "non-hot squad at 70m still closes in")
end)

-- Case 2: Settlement assault / crush under unanswered fire establishes return fire before pushing
case("2_settlement_assault_fires_before_objective_push", function(x)
  local tid = F.fresh_id()
  F.smarts[tid] = {
    id = tid, is_smart = true, owning_faction = "bandit",
    position = F.vec(x, 50), props = {base = 1},
    name = function() return "base_test_" .. tid end,
  }
  local sq, men = F.squad("base_att", x, 0, 4, 0)
  sq.current_action = 0
  sq.assigned_target_id = tid
  local _, foes = F.enemies(x, 50, 2)
  F.engage(men, foes)
  F.callbacks.npc_on_hit_callback(men[1], 0.05, nil, foes[1], 3)
  F.tick(men, 250)
  local firing_n, push_n = 0, 0
  for _, m in ipairs(men) do
    local r = roles_tbl[m:id()]
    if is_firing(m) then firing_n = firing_n + 1 end
    if r and r.objective_push then push_n = push_n + 1 end
  end
  assert(firing_n >= 2 and push_n == 0,
    string.format("under unanswered fire, seeing base attackers return fire before pushing (firing=%d push=%d)", firing_n, push_n))

  -- Once shooters actually consume rounds (establishing covering fire), objective push resumes
  for _ = 1, 7 do
    for _, m in ipairs(men) do
      if is_firing(m) then m.ammo[1] = m.ammo[1] - 1 end
    end
    F.tick(men, 250)
  end
  local push_after = 0
  for _, m in ipairs(men) do
    local r = roles_tbl[m:id()]
    if r and r.objective_push then push_after = push_after + 1 end
  end
  assert(push_after >= 1, "once covering rounds are fired, objective_push resumes")
end)

-- Case 3: Hot 60m tick-0 blind contact -> mover cap + immediate answer on spotting (except real <=4.5m wall)
case("3_hot_blind_to_sight_immediate_answer", function(x)
  local _, men = F.squad("blind_hot", x, 0, 5, 0)
  local _, foes = F.enemies(x, 60, 2)
  F.engage(men, foes)
  for _, m in ipairs(men) do m.can_see = false end
  F.callbacks.npc_on_hit_callback(men[1], 0.05, nil, foes[1], 3)
  F.tick(men, 250)
  local movers, covers = 0, 0
  for _, m in ipairs(men) do
    local r = roles_tbl[m:id()]
    if r and r.role == "move" then
      movers = movers + 1
    elseif r and r.role == "cover" then
      covers = covers + 1
    end
  end
  assert(movers <= 2 and covers >= 3,
    string.format("hot 60m squad caps movers <=40%% (movers=%d covers=%d)", movers, covers))

  -- Now fighters spot the shooter on open terrain -> both movers and coverers moving >6m stop & fire immediately!
  for _, m in ipairs(men) do
    m.can_see = true
    local sc = F.scheme(m)
    if sc.st.vid and m:position():distance_to(pos_of(sc.st.vid)) <= 4.5 then
      -- Force a non-protected cover vid 7m away for coverer check
      sc.st.vid = vid_of(F.vec(m.pos.x + 7, m.pos.z + 2))
      sc.st.at_cover = false
      sc.st.kind = "open"
    end
  end
  F.advance(250)
  for _, m in ipairs(men) do F.scheme(m).act:execute() end
  local answered = 0
  for _, m in ipairs(men) do
    if is_firing(m) then answered = answered + 1 end
  end
  assert(answered >= 4, "once visible under fire, movers and un-covered coverers stop and return fire immediately (" .. answered .. "/5)")

  -- Protected solid wall within 4m still lets fighter step into cover rather than freezing in the open
  F.reset(); Q.reset()
  F.walls({{x + 500 - 3, 4.3, x + 500 + 3, 4.3, 1.0}}) -- real low wall 4m ahead -> window
  local _, wmen = F.squad("wall_dash", x + 500, 0, 2, 0)
  local _, wfoes = F.enemies(x + 500, 45, 1)
  F.engage(wmen, wfoes)
  F.tick(wmen, 250)
  wmen[1].pos = F.vec(x + 500, 0.5) -- 3.3m from wall at z=3.8
  local scw = F.scheme(wmen[1])
  scw.ev:evaluate()
  local wall_vid = vid_of(F.vec(x + 500, 3.8))
  roles_tbl[wmen[1]:id()] = {
    role = "move", anchor = wall_vid, target_id = wfoes[1]:id(),
    expire = F.time() + 6000,
  }
  scw.st.vid, scw.st.kind, scw.st.at_cover, scw.st.anchor, scw.st.escape_until = wall_vid, "window", false, wall_vid, nil
  F.callbacks.npc_on_hit_callback(wmen[2], 0.05, nil, wfoes[1], 3)
  F.advance(250)
  scw.act:execute()
  assert(wmen[1].dest == wall_vid, "real protected wall within 4m is still entered instead of stopping short")
end)

-- Case 4: Mover stops via answer and transitions move -> cover: hold_anchor preserves settled cst.vid
case("4_hold_anchor_preserves_settled_answer_vid", function(x)
  local _, men = F.squad("anchor_keep", x, 0, 2, 0)
  local _, foes = F.enemies(x, 55, 1)
  F.engage(men, foes)
  local n = men[1]
  local sc = F.scheme(n)
  local far_move_vid = vid_of(F.vec(x, 14))
  n.pos = F.vec(x, 2)
  local settled_vid = vid_of(n.pos)
  roles_tbl[n:id()] = {
    role = "move", anchor = far_move_vid, target_id = foes[1]:id(),
    expire = F.time() + 6000,
  }
  sc.st.vid = settled_vid
  sc.st.at_cover = true
  sc.st.kind = "open"
  sc.st.anchor = far_move_vid
  F.db.storage[n:id()].squad_combat = sc.st
  F.callbacks.npc_on_hit_callback(n, 0.05, nil, foes[1], 3)
  F.advance(1600)
  F.tick(men, 250)
  local r = roles_tbl[n:id()]
  assert(r and (r.role == "cover" or r.role == "hold"), "after stopping in range, role transitions to cover/hold")
  assert(pos_of(r.anchor):distance_to(F.vec(x, 2)) < 6 and pos_of(r.anchor).z < 10,
    "hold_anchor must keep settled position rather than snapping back to old 14m move anchor (got z=" .. pos_of(r.anchor).z .. ")")
end)

-- Case 5: move_to_cover head-level cover, flicker tolerance, and crouch-berm upgrade
case("5_move_to_cover_head_line_flicker_and_berm", function(x)
  local _, men = F.squad("mtc5", x, 0, 1, 0)
  local _, foes = F.enemies(x, 40, 1)
  local n = men[1]
  F.engage(men, foes)
  F.callbacks.npc_on_hit_callback(n, 0.05, nil, foes[1], 3)
  -- Wall right in front of enemy (z=39.2, height 1.35m): torso at 1.2m is blocked, head at 1.55m is clear!
  F.walls({{x - 3, 39.2, x + 3, 39.2, 1.35}})
  local sc = F.scheme(n)
  sc.st.vid = vid_of(F.vec(x, 12))
  -- Override see() so enemy's head is visible over the 1.35m wall
  local vis = true
  n.see = function() return vis end
  sc.act:move_to_cover(n, {role = "move"}, foes[1], true, foes[1].pos, F.time())
  -- Single-frame flicker (vis=false for 250ms < 500ms) must preserve see_move_at!
  F.advance(200)
  vis = false
  sc.act:move_to_cover(n, {role = "move"}, foes[1], false, foes[1].pos, F.time())
  assert(sc.st.see_move_at ~= nil, "brief <500ms sight flicker must not reset see_move_at")
  F.advance(150)
  vis = true
  sc.act:move_to_cover(n, {role = "move"}, foes[1], true, foes[1].pos, F.time())
  assert(is_firing(n), "hot move_to_cover >28m against head-over-wall enemy must open fire after >=250ms despite brief flicker: " .. tostring(n.state))

  -- Berm right in front of mover (z=1.0, height 1.1m): crouch muzzle 0.85m blocked, stand muzzle 1.4m clear -> upgrades sneak_fire to raid_fire
  F.walls({{x - 3, 1.0, x + 3, 1.0, 1.1}})
  n.pos = F.vec(x, 0)
  foes[1].pos = F.vec(x, 20) -- < 28m so fire_on_move is immediately true
  sc.st.vid = vid_of(F.vec(x + 6, 0))
  F.callbacks.npc_on_hit_callback(n, 0.05, nil, foes[1], 3)
  sc.act:move_to_cover(n, {role = "move"}, foes[1], true, foes[1].pos, F.time())
  assert(n.state == "raid_fire", "crouch-blocked sneak_fire must upgrade to standing raid_fire, got " .. tostring(n.state))
end)

-- Case 6: Watch-role instant wakeup on spotting active shooter (<1500ms UPDATE_INTERVAL)
case("6_watch_instant_wakeup_on_spotting_shooter", function(x)
  local sq, men = F.squad("watch_wake", x, 0, 2, 0)
  local _, foes = F.enemies(x, 55, 1)
  for _, m in ipairs(men) do m.can_see = false; m.make_object_visible_somewhen = function() end end
  foes[1].gun_state = 12
  foes[1].direction = function() return F.vec(0, -1) end
  F.callbacks.npc_on_hear_callback(men[1], foes[1]:id(), "WPN_shoot", 55 ^ 2, 1.0, foes[1].pos)
  F.tick(men, 250)
  assert(M.get_role(men[1]:id()) == "watch", "blind squad enters watch on directional gunshot")
  -- 300ms later (< 1500ms UPDATE_INTERVAL), men[1] turns and sees the shooter
  men[1].can_see = true
  F.tick(men, 300)
  local r1 = M.get_role(men[1]:id())
  assert(r1 == "cover" or r1 == "hold" or r1 == "move",
    "seeing active shooter while hot must wake from watch immediately without waiting 1.5s, got " .. tostring(r1))
  assert(is_firing(men[1]), "woken fighter opens fire immediately")
end)

-- Case 7: Defense at 70m holds and returns fire while hot
case("7_defense_at_70m_holds_and_fires_when_hot", function(x)
  local home = F.fresh_id()
  F.smarts[home] = {is_smart = true, owning_faction = "csky", position = F.vec(x, 0)}
  local _, men = F.squad("def_70", x, 0, 3, 1, home)
  local _, foes = F.enemies(x, 70, 2)
  F.engage(men, foes)
  F.callbacks.npc_on_hit_callback(men[1], 0.05, nil, foes[1], 3)
  F.tick(men, 250)
  local fired = 0
  for _, m in ipairs(men) do
    local r = roles_tbl[m:id()]
    assert(r and r.role == "hold", "hot 70m defender holds post: " .. tostring(r and r.role))
    assert(not r.support, "seeing hot 70m defender is working, not seeking a closer spot")
    if is_firing(m) then fired = fired + 1 end
  end
  assert(fired >= 2, "hot 70m defenders return fire immediately (got " .. fired .. ")")
end)

-- Case 8: Redeploy ambush breakout preserves non-firing withdrawal yet fights back on real hits
case("8_redeploy_ambush_breaks_withdrawal_and_returns_fire", function(x)
  local dest = F.fresh_id()
  F.smarts[dest] = {id = dest, is_smart = true, owning_faction = "none", position = F.vec(x, 160)}
  F.board.smarts[dest] = {squads = {}}
  local sq, men = F.squad("redep_idle", x, 0, 3, 0, dest)
  sq.gw_order_target, sq.gw_order_at = dest, F.time()
  sq.current_target_id, sq.assigned_target_id, sq.current_action = dest, dest, 0
  M.cancel_sector_watch(sq)

  local _, foes_passive = F.enemies(x + 20, 20, 1)
  local _, foes_ambush = F.enemies(x, 45, 2)
  assert(M.task_ignores(men[1], foes_passive[1]) == true,
    "non-firing enemy at 20m stays ignored during initial PDA redeploy")
  F.callbacks.npc_on_hear_callback(men[1], foes_ambush[1]:id(), "WPN_shoot", 45 ^ 2, 1.0, foes_ambush[1].pos)
  F.tick(men, 250)
  assert(M.get_role(men[1]:id()) ~= "watch", "gunshot during redeploy must not stall in watch")

  -- Ambush hit on idle redeploying squad cancels redeploy immediately and returns fire
  F.engage(men, foes_ambush)
  F.callbacks.npc_on_hit_callback(men[1], 0.05, nil, foes_ambush[1], 3)
  assert(M.task_ignores(men[1], foes_ambush[1]) == false,
    "ambush hit on idle redeploying squad must immediately stop ignoring attacker")
  F.tick(men, 250)
  local r1 = roles_tbl[men[1]:id()]
  assert(not (r1 and r1.redeploy), "squad must exit redeploy mode once ambushed")
  local fired = 0
  for _, m in ipairs(men) do
    if is_firing(m) then fired = fired + 1 end
  end
  assert(fired >= 1, "ambushed redeploying squad must return fire (got " .. fired .. ")")

  -- Mid-combat ordered retreat grants brief 3s/1-hit grace, then breaks on 2nd hit
  F.reset(); Q.reset()
  local dest2 = F.fresh_id()
  F.smarts[dest2] = {id = dest2, is_smart = true, owning_faction = "none", position = F.vec(x + 500, 160)}
  F.board.smarts[dest2] = {squads = {}}
  local sq2, men2 = F.squad("redep_retreat", x + 500, 0, 2, 0)
  local _, foes2 = F.enemies(x + 500, 40, 1)
  F.engage(men2, foes2)
  F.tick(men2, 250) -- now actively in combat
  sq2.gw_order_target, sq2.gw_order_at = dest2, F.time()
  sq2.current_target_id, sq2.assigned_target_id, sq2.current_action = dest2, dest2, 0
  M.cancel_sector_watch(sq2)
  F.advance(250)
  F.callbacks.npc_on_hit_callback(men2[1], 0.02, nil, foes2[1], 3)
  assert(M.task_ignores(men2[1], foes2[1]) == true,
    "mid-combat retreat keeps brief 1-hit grace (<3s)")
  F.advance(100)
  F.callbacks.npc_on_hit_callback(men2[2], 0.05, nil, foes2[1], 3)
  assert(M.task_ignores(men2[1], foes2[1]) == false,
    "second hit during mid-combat retreat cancels redeploy grace so squad fights back")
end)

-- Case 9: Multi-shooter tracking, attacking squad inclusion, and direct-hit reveal with existing best_enemy
case("9_multi_shooter_and_attacking_squad_not_ignored", function(x)
  local dest = F.fresh_id()
  F.smarts[dest] = {id = dest, is_smart = true, owning_faction = "bandit", position = F.vec(x, 220)}
  F.board.smarts[dest] = {squads = {}}
  local sq, men = F.squad("multi_hit", x, 0, 3, 0)
  sq.gw_order_target, sq.gw_order_at = dest, F.time()
  sq.current_target_id, sq.assigned_target_id, sq.current_action = dest, dest, 0
  local _, foes = F.enemies(x, 60, 3)

  assert(M.task_ignores(men[1], foes[1]) == true, "peaceful distant enemy at 60m is outside ordered march duty zone")
  F.callbacks.npc_on_hit_callback(men[1], 0.05, nil, foes[1], 3)
  F.advance(50)
  F.callbacks.npc_on_hit_callback(men[2], 0.05, nil, foes[2], 3)

  for i = 1, 3 do
    assert(M.under_fire_from(men[1], foes[i]) == true,
      "attacker squad member #" .. i .. " must remain under_fire_from without overwriting previous shooter")
    assert(M.task_ignores(men[1], foes[i]) == false,
      "attacker squad member #" .. i .. " at 60m must not be ignored by task_ignores")
  end

  -- Killing shooter #2 must preserve shooter #1 in active under_fire_from tracking
  foes[2].dead = true
  F.callbacks.npc_on_death_callback(foes[2], men[1])
  assert(M.under_fire_from(men[1], foes[1]) == true and M.task_ignores(men[1], foes[1]) == false,
    "death of one shooter must not clear remaining active shooter")

  -- Direct hit must reveal new attacker even when victim already has another best_enemy and no role yet
  F.reset(); Q.reset()
  local _, vmen = F.squad("reveal_hit", x + 500, 0, 2, 0)
  local _, vfoes = F.enemies(x + 500, 50, 2)
  vmen[1].enemy = vfoes[1]
  roles_tbl[vmen[1]:id()] = nil
  vmen[1].injected = 0
  F.callbacks.npc_on_hit_callback(vmen[1], 0.05, nil, vfoes[2], 3)
  assert(vmen[1].injected >= 1, "direct hit from new attacker must inject visibility even with existing best_enemy and nil role")
end)

-- Case 10: OpenXRay +2 local wrapper compile check
for _, spath in ipairs({
  "gamedata/scripts/gw_squad_tactics.script",
  "gamedata/scripts/gw_squad_combat.script",
}) do
  local fh = assert(io.open(spath, "rb"), "cannot open " .. spath)
  local src = fh:read("*all")
  fh:close()
  local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
  assert(fn, "10 " .. spath .. " must compile under OpenXRay +2 local limit: " .. tostring(cerr))
end
passed = passed + 1
print("PASS 10_openxray_compile_limit")

print(string.format("ALL IMMEDIATE RETURN FIRE CHECKS PASSED (%d cases)", passed))

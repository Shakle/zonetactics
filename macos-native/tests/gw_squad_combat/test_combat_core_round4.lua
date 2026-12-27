-- Round 4 combat-core regression tests for gw_squad_combat.script:
--   1. Explorer / guide containment (duty_area, task_ignores, wounded_movement_allowed,
--      alert_about_shooter / npc_on_hear_callback skip, service_post home anchor & blind_long guard)
--   2. Small-point defense leash vs large base (props={base=0} vs {base=1}: leash/perimeter,
--      FIGHT.sweep clamp + belongs_to_other_point + no 90m assault/nil ctx.home,
--      assign_defense base_close_r/walled_out/wing_cap2/inward return_vid, sector_leash_sqr)
--   3. Crowd vs 1 live shooting enemy loner (actor_on_hit_callback alert, <35m defended-point
--      gunshot reveal, active-combat service NPC in target_is_hostile / FIGHT.sweep)
--   4. SmartCover stay & fire tempo (storm_push scoping, corner 1400ms hide floor & silent_peeks=2,
--      from_rx initialize skipping set_item when weapon_unstrapped)
--   5. 5-man assault cohesion (attacking squad update_squad 120m join vs idle straggler drop,
--      core_gathered closing grace, FIGHT.pinch 14s cap / <CLOSE_DIST / >cohesion_lag / pin_count<=1,
--      assign_assault front/center <CLOSE_DIST + cautious split + COHESION_DIST regroup <=1 rifle)
--   6. Combat FPS optimizations (wall_blocks_threat dedup + 300ms memo + on_hear 5th return reuse,
--      move_fire_clear dedup + 150ms cache parity, window_fire_clear execute() reuse,
--      static (vid, octant) gate_throat/chokepoint cache, scan_doors nil->npc reuse,
--      FIGHT.geo_pool cross-squad reuse + tree_peek memo, spiral_run/paired_run negative cache,
--      heavy_search_ok gating of defense.try_post / find_position / hold_anchor deployment)
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_combat_core_round4.lua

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
  if type(fn) ~= "function" or seen[fn] or depth > 4 then return nil end
  seen[fn] = true
  for i = 1, 120 do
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
local groups_tbl = assert(find_upvalue(M.cancel_sector_watch, "groups"))
local fighter_squad_tbl = assert(find_upvalue(M.action_squad_combat.execute, "fighter_squad"))
local hit_at_tbl = assert(find_upvalue(M.action_squad_combat.execute, "hit_at"))
local FIGHT = assert(find_upvalue(M.evaluator_squad_combat.evaluate, "FIGHT"))
local update_squad = assert(find_upvalue(F.callbacks.npc_on_update, "update_squad"))
local assign_assault = assert(find_upvalue(update_squad, "assign_assault"))
local squad_mode = assert(find_upvalue(update_squad, "squad_mode"))
local watch_sector = assert(find_upvalue(F.callbacks.npc_on_update, "watch_sector"))
local rate_position = assert(find_upvalue(update_squad, "rate_position"))
local hold_anchor = assert(find_upvalue(update_squad, "hold_anchor"))

local passed = 0
local serial = 260000
local function case(name, fn)
  F.reset()
  Q.reset()
  SC.reset()
  F.walls({})
  F.roofs({})
  F.heights(nil)
  F.routes(nil)
  F.native_rays(true)
  serial = serial + 3000
  fn(serial)
  F.walls({})
  F.roofs({})
  F.heights(nil)
  F.routes(nil)
  passed = passed + 1
  print("PASS " .. name)
end

-- ============================================================================
-- 1. Guide / explorer containment (#113 #1)
-- ============================================================================
case("R4_1A_explorer_duty_area_task_ignores_and_wounded_containment", function(x)
  local hid = F.fresh_id()
  F.smarts[hid] = {
    id = hid, is_smart = true, owning_faction = "csky", position = F.vec(x, 0),
    props = {base = 1}, m_game_vertex_id = 1, name = function() return "mil_farmstead" end,
  }
  local sq_exp, exp_men = F.squad("guide_exp", x, 0, 1, 1, hid)
  sq_exp.assigned_target_id = hid
  sq_exp.section_name = function() return "csky_sim_squad_explorer" end
  local guide = exp_men[1]

  local sq_med, med_men = F.squad("base_med", x + 3, 0, 1, 1, hid)
  sq_med.assigned_target_id = hid
  sq_med.section_name = function() return "csky_sim_squad_medic" end
  local medic = med_men[1]

  -- duty_area returns service area for explorer (not nil!)
  local area = M.duty_area(sq_exp, F.time())
  assert(area and area.kind == "service" and area.center:distance_to(F.smarts[hid].position) < 0.01,
    "explorer duty_area must return tight service area anchored at home")

  -- 1.0.4 service self-defense: enemy at 60m/25m/14m ignored; direct visible threat <=9m engaged; direct hit engages
  local _, foes = F.enemies(x, 60, 1)
  local foe = foes[1]
  assert(M.task_ignores(guide, foe) == true, "explorer must ignore enemy at 60m (no 200m aggro)")
  foe.pos = F.vec(x, 25)
  assert(M.task_ignores(guide, foe) == true, "explorer must ignore enemy at 25m (>9m)")
  foe.pos = F.vec(x, 14)
  assert(M.task_ignores(guide, foe) == true, "1.0.4: explorer ignores enemy at 14m (>9m LOS self-defense)")
  foe.pos = F.vec(x, 8)
  assert(M.task_ignores(guide, foe) == false, "1.0.4: explorer must engage visible enemy inside 9m self-defense zone")
  foe.pos = F.vec(x, 18)
  Q.note_shooter(guide, foe, F.time(), false, true)
  assert(M.task_ignores(guide, foe) == false, "explorer must return fire when directly shot at within 20m")

  -- 1.0.3 wounded_movement_allowed: false for all service squads (explorer and medic)
  foe.lying = true
  foe.pos = F.vec(x, 35)
  assert(M.wounded_movement_allowed(guide, foe) == false,
    "explorer must never chase wounded enemies outside base")
  assert(M.wounded_movement_allowed(medic, foe) == false,
    "1.0.3: medic service squad must never chase wounded enemies outside base")
end)

case("R4_1B_explorer_alert_skip_service_post_home_anchor_and_blind_long_guard", function(x)
  local hid = F.fresh_id()
  F.smarts[hid] = {
    id = hid, is_smart = true, owning_faction = "csky", position = F.vec(x, 0),
    props = {base = 1}, m_game_vertex_id = 1, name = function() return "mil_farmstead" end,
  }
  local sq_exp, exp_men = F.squad("guide_alert", x, 0, 1, 1, hid)
  sq_exp.assigned_target_id = hid
  sq_exp.section_name = function() return "csky_sim_squad_explorer" end
  local guide = exp_men[1]
  guide.can_see = false

  local sq_grd, grd_men = F.squad("guard_alert", x + 5, 0, 1, 1, hid)
  sq_grd.assigned_target_id = hid
  local guard = grd_men[1]
  guard.can_see = false

  local _, foes = F.enemies(x, 55, 1)
  local shooter = foes[1]
  shooter.gun_state = 12
  shooter.direction = function() return F.vec(0, -1) end

  local guide_revealed, guard_revealed = 0, 0
  guide.make_object_visible_somewhen = function() guide_revealed = guide_revealed + 1 end
  guard.make_object_visible_somewhen = function() guard_revealed = guard_revealed + 1 end
  db.OnlineStalkers = {guide:id(), guard:id()}

  -- Hit on guard reveals shooter to guard (or peers), NEVER to explorer via alert_about_shooter
  F.callbacks.npc_on_hit_callback(guard, 0.1, nil, shooter, 3)
  assert(guide_revealed == 0, "alert_about_shooter must skip service/explorer squads")

  -- Gunshot heard directly by explorer must not sound-reveal distant shooter
  F.callbacks.npc_on_hear_callback(guide, shooter:id(), "WPN_shoot", 25 ^ 2, 1, shooter.pos)
  assert(guide_revealed == 0, "npc_on_hear_callback must skip service/explorer sound reveal")

  -- Explorer drifting >15m from home gets service_post anchored to home.position, not drifted npc:position()
  guide.pos = F.vec(x, 26)
  local _, near_foes = F.enemies(x, 28, 1)
  guide.enemy = near_foes[1]
  guide.can_see = true
  F.tick(exp_men, 250)
  local r = roles_tbl[guide:id()]
  assert(r and r.service_post and r.service_post.pos:distance_to(F.smarts[hid].position) <= 1.0,
    "drifted explorer service_post must re-anchor to home.position when >15m from home")
  assert(r.leash_sqr == 15 ^ 2, "explorer service_post leash_sqr must be 15m^2")

  -- blind_long reposition must NOT pull a service_post holder off his anchor
  local sc = F.scheme(guide)
  guide.pos = F.vec(x, 0)
  sc.st.vid = guide:level_vertex_id()
  sc.st.anchor = r.anchor
  sc.st.at_cover = true
  sc.st.kind = "blind"
  sc.st.blind_since = F.time() - 20000
  guide.can_see = false
  local repos_called = 0
  local orig_repos = sc.act.reposition
  sc.act.reposition = function(self, ...) repos_called = repos_called + 1; return orig_repos(self, ...) end
  sc.act:execute()
  sc.act.reposition = orig_repos
  assert(repos_called == 0, "blind_long must NOT trigger reposition on r.service_post")
end)

-- ============================================================================
-- 2. Small-point defense leash vs large base (#113 #2)
-- ============================================================================
case("R4_2A_small_point_vs_base_radii_sector_leash_and_sweep_clamp", function(x)
  local small_id = F.fresh_id()
  local small_smart = {
    id = small_id, is_smart = true, owning_faction = "csky", position = F.vec(x, 0),
    props = {base = 0, territory = 1}, m_game_vertex_id = 1, name = function() return "mil_lowland" end,
  }
  local base_id = F.fresh_id()
  local base_smart = {
    id = base_id, is_smart = true, owning_faction = "csky", position = F.vec(x, 400),
    props = {base = 1}, m_game_vertex_id = 1, name = function() return "mil_farmstead" end,
  }
  local other_id = F.fresh_id()
  local other_smart = {
    id = other_id, is_smart = true, owning_faction = "stalker", position = F.vec(x, 26),
    props = {base = 0, camp = 1}, m_game_vertex_id = 1, name = function() return "mil_neighbor" end,
  }
  F.smarts[small_id] = small_smart
  F.smarts[base_id] = base_smart
  F.smarts[other_id] = other_smart

  assert(FIGHT.defense.leash_sqr(small_smart) == 32 ^ 2, "small point leash must be 32m^2")
  assert(FIGHT.defense.perimeter(small_smart) == 22, "small point perimeter must be 22m")
  assert(FIGHT.defense.leash_sqr(base_smart) == 55 ^ 2, "base leash must stay 55m^2")
  assert(FIGHT.defense.perimeter(base_smart) == 40, "base perimeter must stay 40m")

  -- squad_mode / wounded_movement_allowed / watch_sector use leash_sqr(home) on real smarts
  local sq_arr, men_arr = F.squad("arr_small", x, 40, 1, 0, nil)
  sq_arr.assigned_target_id = small_id
  sq_arr.position = F.vec(x, 40) -- 40m > 32m small-point leash!
  local mode_arr = squad_mode(sq_arr, F.time())
  assert(mode_arr == "assault", "squad 40m from small point (>32m) must not prematurely enter defense")
  sq_arr.position = F.vec(x, 25) -- 25m < 32m
  assert(squad_mode(sq_arr, F.time()) == "defense", "squad 25m from small point (<32m) enters defense")

  local sq_def, men_def = F.squad("def_small", x, 10, 2, 1, small_id)
  sq_def.assigned_target_id = small_id
  local _, wfoes = F.enemies(x, 38, 1)
  wfoes[1].lying = true
  assert(M.wounded_movement_allowed(men_def[1], wfoes[1]) == false,
    "small-point defender must not chase wounded enemy at 38m (>32m leash)")
  wfoes[1].pos = F.vec(x, 25)
  assert(M.wounded_movement_allowed(men_def[1], wfoes[1]) == true,
    "small-point defender may chase wounded enemy inside 32m leash")

  -- watch_sector rejects outside 32m small-point leash and stores r.leash_sqr == 32^2 inside
  local g_def = groups_tbl[sq_def.id] or {seen = {}, next_update = 0}
  groups_tbl[sq_def.id] = g_def
  g_def.sector_pos = F.vec(x, 40)
  g_def.sector_at = F.time()
  g_def.sector_target, g_def.sector_smart, g_def.sector_action = small_id, small_id, 1
  men_def[1].pos = F.vec(x, 38)
  assert(watch_sector(men_def[1], db.storage[men_def[1]:id()], sq_def, F.time()) == false,
    "watch_sector must reject small-point defender outside 32m")
  men_def[1].pos = F.vec(x, 15)
  assert(watch_sector(men_def[1], db.storage[men_def[1]:id()], sq_def, F.time()) == true,
    "watch_sector accepts small-point defender inside 32m")
  assert(roles_tbl[men_def[1]:id()].leash_sqr == 32 ^ 2, "watch_sector must store small-point r.leash_sqr = 32^2")

  -- FIGHT.sweep.known: clamps small-point defending sweep to 32m (never 90m) & skips belongs_to_other_point
  local old_map, old_gg, old_ros = level.map_has_object_spot, game_graph, gw_squad_roster
  local foe_sq, _ = F.enemies(x, 55, 2)
  foe_sq.position, foe_sq.m_game_vertex_id, foe_sq.simulation_spot = F.vec(x, 55), 1, "marker"
  foe_sq.current_action = 1
  level.map_has_object_spot = function(id) return id == foe_sq.id and 1 or 0 end
  game_graph = function() return {valid_vertex_id = function() return true end,
    vertex = function() return {level_id = function() return 1 end} end} end
  gw_squad_roster = {count = function(s) return #s.members end}

  assert(FIGHT.sweep.known(sq_def, small_smart, foe_sq, F.time(), g_def) == nil,
    "small-point defending sweep must NOT accept marked enemy 55m away (>32m leash)")
  -- Enemy at 26m but stationed at neighboring smart (belongs_to_other_point) -> skipped!
  foe_sq.position = F.vec(x, 26)
  foe_sq.smart_id = other_id
  assert(FIGHT.sweep.known(sq_def, small_smart, foe_sq, F.time(), g_def) == nil,
    "defending sweep must skip enemy stationed at another smart (belongs_to_other_point)")
  -- Unattached enemy at 26m inside 32m leash -> accepted
  foe_sq.smart_id = nil
  assert(FIGHT.sweep.known(sq_def, small_smart, foe_sq, F.time(), g_def) ~= nil,
    "small-point defending sweep accepts unattached enemy inside 32m leash")

  -- Base defending sweep still allows 55m marked enemy (not clamped to 32m)
  local sq_base, _ = F.squad("def_base", x, 400, 2, 1, base_id)
  sq_base.assigned_target_id = base_id
  foe_sq.position = F.vec(x, 455) -- 55m from base at z=400
  assert(FIGHT.sweep.known(sq_base, base_smart, foe_sq, F.time(), {seen = {}}) ~= nil,
    "base defending sweep retains wider radius")

  level.map_has_object_spot, game_graph, gw_squad_roster = old_map, old_gg, old_ros
end)

case("R4_2B_small_point_inward_return_while_working_and_no_assault_sweep", function(x)
  local small_id = F.fresh_id()
  local small_smart = {
    id = small_id, is_smart = true, owning_faction = "csky", position = F.vec(x, 0),
    props = {base = 0, territory = 1}, m_game_vertex_id = 1, name = function() return "mil_hill" end,
  }
  F.smarts[small_id] = small_smart

  -- Working defender drifted to 40m (> 32m leash) with enemy at 70m (30m away >= 12m) MUST receive inward return_vid!
  local sq, men = F.squad("over_leash", x, 40, 1, 1, small_id)
  sq.assigned_target_id = small_id
  local _, foes = F.enemies(x, 70, 1)
  F.engage(men, foes)
  men[1].can_see = true
  F.tick(men, 250)
  local r = roles_tbl[men[1]:id()]
  assert(r and r.inward == true and r.anchor ~= nil,
    "working small-point defender outside 32m leash (enemy >= 12m) must receive inward return_vid")
  local ap = utils.level_vertex_position(r.anchor)
  assert(ap.z < 36, "inward return_vid must step back toward small-point center, got z=" .. tostring(ap.z))

  -- When enemy is < 12m away, defender outside leash stays to fight instead of turning back
  foes[1].pos = F.vec(x, 48) -- 8m away (< 12m)
  F.advance(2000)
  F.tick(men, 250)
  local r_close = roles_tbl[men[1]:id()]
  assert(not (r_close and r_close.inward == true),
    "defender with enemy <12m away must not be forced inward")

  -- Small-point active sweep on contact stays in defense mode (never switches to 90m assault!)
  local sq_sw, sw_men = F.squad("sw_small", x, 5, 2, 1, small_id)
  sq_sw.assigned_target_id = small_id
  local foe_sq, sw_foes = F.enemies(x, 25, 1)
  foe_sq.position, foe_sq.m_game_vertex_id, foe_sq.simulation_spot = F.vec(x, 25), 1, "marker"
  foe_sq.current_action = 1
  local old_map, old_gg, old_ros, old_sb = level.map_has_object_spot, game_graph, gw_squad_roster, SIMBOARD.squads
  SIMBOARD.squads = {[sq_sw.id] = sq_sw, [foe_sq.id] = foe_sq}
  level.map_has_object_spot = function(id) return id == foe_sq.id and 1 or 0 end
  game_graph = function() return {valid_vertex_id = function() return true end,
    vertex = function() return {level_id = function() return 1 end} end} end
  gw_squad_roster = {count = function(s) return #s.members end}
  local g_sw = groups_tbl[sq_sw.id] or {seen = {}, next_update = 0}
  groups_tbl[sq_sw.id] = g_sw
  g_sw.sweep = {target = foe_sq.id, home = small_id, order = small_id, until_at = F.time() + 30000, failed = {}}
  F.engage(sw_men, sw_foes)
  F.tick(sw_men, 250)
  assert(g_sw.mode == "defense", "small-point defense sweep contact must stay in defense mode, got " .. tostring(g_sw.mode))
  level.map_has_object_spot, game_graph, gw_squad_roster, SIMBOARD.squads = old_map, old_gg, old_ros, old_sb
end)

-- ============================================================================
-- 3. Crowd engaging 1 live shooting enemy loner (#113 #3)
-- ============================================================================
case("R4_3_actor_hit_alert_close_def_gunshot_and_active_service_hostile", function(x)
  local hid = F.fresh_id()
  local base_smart = {
    id = hid, is_smart = true, owning_faction = "csky", position = F.vec(x, 0),
    props = {base = 1}, m_game_vertex_id = 1, name = function() return "mil_north_farmstead" end,
  }
  F.smarts[hid] = base_smart

  local sq_def, defs = F.squad("crowd_def", x, 0, 2, 1, hid)
  sq_def.assigned_target_id = hid
  local sq_exp, exps = F.squad("crowd_exp", x + 2, 0, 1, 1, hid)
  sq_exp.assigned_target_id = hid
  sq_exp.section_name = function() return "csky_sim_squad_explorer" end

  local _, foes = F.enemies(x, 22, 1)
  local loner = foes[1]
  loner.gun_state = 12
  loner.direction = function() return F.vec(1, 0) end -- aimed off-axis (at actor, not directly at defs[1])

  local rev = {}
  for _, n in ipairs({defs[1], defs[2], exps[1]}) do
    n.can_see = false
    n.make_object_visible_somewhen = function(self, target) rev[self:id()] = target:id() end
  end

  local old_actor = db.actor
  db.actor = {
    id = function() return 0 end,
    name = function() return "actor" end,
    alive = function() return true end,
    position = function() return F.vec(x + 4, 2) end,
    see = function() return false end,
    relation = function(_, o) return o == loner and game_object.enemy or game_object.friend end,
  }
  -- Make defenders friendly to actor
  for _, n in ipairs({defs[1], defs[2], exps[1]}) do
    local orig_rel = n.relation
    n.relation = function(self, o)
      if o == db.actor or (o and o:id() == 0) then return game_object.friend end
      return orig_rel(self, o)
    end
  end
  db.OnlineStalkers = {defs[1]:id(), defs[2]:id(), exps[1]:id()}

  -- 3a: Hostile loner hits actor -> actor_on_hit_callback alerts allied defenders & reveals loner, skips explorer
  assert(type(F.callbacks.actor_on_hit_callback) == "function", "actor_on_hit_callback must be registered")
  F.callbacks.actor_on_hit_callback(db.actor, 0.2, nil, loner, 3)
  assert(rev[defs[1]:id()] == loner:id() and rev[defs[2]:id()] == loner:id(),
    "hostile hit on actor must immediately reveal shooter to nearby allied defenders")
  assert(rev[exps[1]:id()] == nil, "actor_on_hit alert must still skip service/explorer squads")
  assert(Q.fired_at(defs[1]:id(), loner:id(), F.time()),
    "allied defenders on point must record incoming fire when actor is shot on their point")
  db.actor = old_actor

  -- 3b: Close hostile gunshot (<35m from defended point) aimed off-axis still reveals defenders within 35m
  rev = {}
  F.advance(5000)
  F.callbacks.npc_on_hear_callback(defs[1], loner:id(), "WPN_shoot", 22 ^ 2, 1, loner.pos)
  assert(rev[defs[1]:id()] == loner:id() and rev[defs[2]:id()] == loner:id(),
    "close (<35m) unobstructed hostile gunshot at defended point must reveal shooter to nearby defenders")
  assert(rev[exps[1]:id()] == nil, "close defended-point gunshot reveal must still skip service/explorer squads")

  -- 3c: Surviving hostile service NPC actively in combat on captured base is NOT excluded from target_is_hostile / FIGHT.sweep
  local svc_sq, svc_men = F.enemies(x, 12, 1)
  svc_sq.section_name = function() return "stalker_sim_squad_trader" end
  svc_sq.position, svc_sq.m_game_vertex_id, svc_sq.online = F.vec(x, 12), 1, true
  svc_sq.assigned_target_id, svc_sq.current_action = hid, 1
  local old_sb_smarts = SIMBOARD.smarts[hid]
  SIMBOARD.smarts[hid] = {squads = {[sq_def.id] = true, [svc_sq.id] = true}}
  local old_ao = _G.alife_object
  _G.alife_object = function(id)
    if id == svc_sq.id then return svc_sq end
    return old_ao(id)
  end
  -- Passive service NPC (no enemy, no combat): excluded from target_is_hostile
  svc_men[1].enemy = nil
  M.cancel_sector_watch(sq_def)
  assert(FIGHT.target_is_hostile(sq_def, base_smart, F.time()) == false,
    "passive enemy service squad stays excluded from target_is_hostile")
  -- Actively fighting service NPC (best_enemy ~= nil): INCLUDED in target_is_hostile & FIGHT.sweep.known!
  svc_men[1].enemy = defs[1]
  M.cancel_sector_watch(sq_def)
  assert(FIGHT.target_is_hostile(sq_def, base_smart, F.time()) == true,
    "actively fighting hostile service NPC on captured base must NOT be excluded from target_is_hostile")
  local old_gg, old_ros = game_graph, gw_squad_roster
  game_graph = function() return {valid_vertex_id = function() return true end,
    vertex = function() return {level_id = function() return 1 end} end} end
  gw_squad_roster = {count = function(s) return #s.members end}
  assert(FIGHT.sweep.known(sq_def, base_smart, svc_sq, F.time(), {seen = {}}) ~= nil,
    "actively fighting hostile service NPC on captured base must be findable by FIGHT.sweep.known")
  game_graph, gw_squad_roster = old_gg, old_ros
  _G.alife_object = old_ao
  SIMBOARD.smarts[hid] = old_sb_smarts
end)

-- ============================================================================
-- 4. SmartCover stay & fire tempo (#111 A2 & B)
-- ============================================================================
case("R4_4_storm_push_scoping_corner_tempo_and_from_rx_unstrapped", function(x)
  -- 4a: storm_push is FALSE for ordinary mode=="assault" (without stage=="storm"/r.push/r.objective_push)
  local sq, men = F.squad("sc_scope", x, 0, 2, 0)
  local _, foes = F.enemies(x, 30, 1)
  F.engage(men, foes)
  local n = men[1]
  local sc = F.scheme(n)
  local vid = n:level_vertex_id()
  sc.st.active, sc.st.at_cover, sc.st.vid, sc.st.anchor = true, true, vid, vid
  groups_tbl[sq.id] = {name = "sc_scope", mode = "assault", stage = "advance", seen = {}, next_update = 0}
  fighter_squad_tbl[n:id()] = sq.id
  roles_tbl[n:id()] = {role = "cover", anchor = vid, target_id = foes[1]:id(), expire = F.time() + 6000}

  local captured_opts
  local orig_step = SC.step
  SC.step = function(_, _, _, _, _, opts)
    captured_opts = opts
    return true
  end
  sc.act:execute()
  assert(captured_opts and captured_opts.storm_push == false,
    "ordinary mode=='assault' must NOT set storm_push=true")

  groups_tbl[sq.id].stage = "storm"
  captured_opts = nil
  sc.act:execute()
  assert(captured_opts and captured_opts.storm_push == true,
    "stage=='storm' must set storm_push=true")

  groups_tbl[sq.id].stage = "advance"
  roles_tbl[n:id()].objective_push = true
  captured_opts = nil
  sc.act:execute()
  assert(captured_opts and captured_opts.storm_push == true,
    "r.objective_push==true must set storm_push=true")
  SC.step = orig_step

  -- 4b: from_rx initialize skips redundant set_item(object.idle, wpn) when weapon_unstrapped() == true
  local old_object = _G.object
  _G.object = _G.object or {idle = 0}
  local set_item_calls = 0
  n.set_item = function() set_item_calls = set_item_calls + 1 end
  n.weapon_unstrapped = function() return true end
  sc.st.rx_at = F.time() - 200
  sc.act:initialize()
  assert(set_item_calls == 0,
    "initialize() resuming from_rx with weapon_unstrapped()==true must skip redundant set_item(object.idle, wpn)")
  -- Fresh (non-from_rx) initialize still calls set_item
  sc.st.rx_at = nil
  sc.act:initialize()
  _G.object = old_object
  assert(set_item_calls == 1,
    "fresh non-from_rx initialize() must still call set_item(object.idle, wpn)")

  -- 4c: corner silent_peeks requires 2 (not 1) before bailing and hide floor is 750ms (R13 tempo)
  local peek_vid = level.vertex_id(F.vec(x + 2, 0))
  roles_tbl[n:id()] = {role = "cover", anchor = vid, target_id = foes[1]:id(), expire = F.time() + 10000}
  sc.st.vid, sc.st.peek_vid, sc.st.anchor, sc.st.anchor_role = vid, peek_vid, vid, "cover"
  sc.st.enemy_id = foes[1]:id()
  sc.st.kind, sc.st.shielded, sc.st.at_cover = "corner", true, true
  sc.st.phase, sc.st.phase_until = "peek", F.time()
  sc.st.peek_started_at = F.time() - 1000
  sc.st.stay_until = F.time() + 20000
  sc.st.check_at = F.time() + 20000
  sc.st.seen_at = F.time()
  sc.st.seen_enemy = foes[1]:id()
  sc.st.seen_pos = F.vec(x, 0)
  sc.st.seen_target = F.vec(x, 30)
  sc.st.silent_peeks = nil
  n.can_see = false
  n.memory_time = function() return F.time() end
  local orig_repos = sc.act.reposition
  local corner_repos = 0
  sc.act.reposition = function(self, ...) corner_repos = corner_repos + 1; return orig_repos(self, ...) end
  sc.act:execute()
  sc.act.reposition = orig_repos
  assert(corner_repos == 0 and sc.st.silent_peeks == 1 and sc.st.phase == "hide",
    "1st silent corner peek must hide rather than immediately abandoning corner (repos=" ..
    corner_repos .. ", sp=" .. tostring(sc.st.silent_peeks) .. ", ph=" .. tostring(sc.st.phase) .. ")")
  assert(sc.st.phase_until - F.time() >= 750 and sc.st.phase_until - F.time() <= 1500,
    "corner hide floor must be 750ms (R13 tempo), got " .. tostring(sc.st.phase_until - F.time()))
end)

-- ============================================================================
-- 5. 5-man assault cohesion (#110 B1/B2/B3)
-- ============================================================================
case("R4_5A_five_man_update_squad_join_and_pinch_release", function(x)
  local tid = F.fresh_id()
  F.smarts[tid] = {
    id = tid, is_smart = true, owning_faction = "stalker", position = F.vec(x, 120),
    props = {base = 0, camp = 1}, m_game_vertex_id = 1, name = function() return "mil_camplowland" end,
  }
  local sq, men = F.squad("atk5", x, 105, 5, 0)
  sq.assigned_target_id = tid
  -- Lead 3 engage enemy at mil_camplowland (z=120); 2 rear squadmates are 80m behind at z=25 (95m from target <= 120m!)
  for i = 1, 3 do men[i].pos = F.vec(x + (i - 2) * 2, 105) end
  men[4].pos = F.vec(x - 2, 25)
  men[5].pos = F.vec(x + 2, 25)
  local _, foes = F.enemies(x, 120, 2)
  F.engage({men[1], men[2], men[3]}, foes)
  men[4].enemy, men[5].enemy = nil, nil
  men[4].can_see, men[5].can_see = false, false

  F.tick(men, 250)
  assert(M.get_role(men[4]:id()) ~= nil and M.get_role(men[5]:id()) ~= nil,
    "attacking squad rear members within 120m must join fighters instead of being dropped at 55-65m")

  -- Contrast: non-attacking idle straggler 63m behind still drops (preserves 15b invariant)
  local sq_na, na_men = F.squad("non_atk", x + 500, 0, 3, 0)
  local _, na_foes = F.enemies(x + 500, 15, 1)
  na_men[1].enemy = na_foes[1]
  na_men[2].pos = F.vec(x + 500, -2)
  na_men[3].pos = F.vec(x + 500, -63)
  na_men[3].enemy = nil
  na_men[3].make_object_visible_somewhen = function() end
  F.tick(na_men, 250)
  assert(M.get_role(na_men[3]:id()) == nil,
    "non-attacking idle straggler 63m behind must still be dropped")

  -- FIGHT.pinch: superior 5-man caps pin_count <= 1, releases on >18m separation, <CLOSE_DIST, and >=14s timeout
  F.walls({{x + 990, 10, x + 1010, 10, 3.0}})
  local sq_p, pmen = F.squad("pinch5", x + 1000, 0, 5, 0)
  local _, pfoes = F.enemies(x + 1000, 18, 1)
  for i = 1, 5 do
    pmen[i].pos = F.vec(x + 1000 + (i - 3) * 1.5, 0)
    pmen[i].can_see = (i == 1)
  end
  local function make_pinch_info()
    local info = {targets = {}, ene_pos = {}, dist = {}, nearest = {}, sees = {}}
    for i = 1, 5 do
      info.targets[i] = pfoes[1]
      info.ene_pos[i] = pfoes[1].pos
      info.dist[i] = pmen[i].pos:distance_to(pfoes[1].pos)
      info.nearest[i] = info.dist[i]
      info.sees[i] = pmen[i].can_see
    end
    return info
  end
  local gp = {seen = {}}
  local t0 = F.time()
  local pr = FIGHT.pinch(gp, pmen, make_pinch_info(), t0, {decision = Q.begin_decision(t0)}, true)
  assert(pr ~= nil, "superior 5-man squad behind wall must activate pinch")
  local pinned_n = 0
  for _ in pairs(pr.pin_set) do pinned_n = pinned_n + 1 end
  assert(pinned_n == 1, "superior 5-man pinch must cap pin_count <= 1, got " .. pinned_n)

  -- Multi-squad siege against larger garrison (squads >= 2 and estimate >= n) preserves 2-man overwatch
  local gp_multi = {seen = {}}
  local pr_multi = FIGHT.pinch(gp_multi, pmen, make_pinch_info(), t0,
    {decision = Q.begin_decision(t0), squads = 4, estimate = 8}, true)
  assert(pr_multi ~= nil, "multi-squad 5-man siege pinch must still activate")
  local pinned_multi = 0
  for _ in pairs(pr_multi.pin_set) do pinned_multi = pinned_multi + 1 end
  assert(pinned_multi == 2, "multi-squad 5-man siege vs larger garrison must preserve 2 pinners, got " .. pinned_multi)

  -- Timeout release at >= 14s
  assert(FIGHT.pinch(gp, pmen, make_pinch_info(), t0 + 14500, {decision = Q.begin_decision(t0 + 14500)}, true) == nil,
    "FIGHT.pinch must release after 14s cap")

  -- Separation > 18m releases pinch
  local gp2 = {seen = {}}
  assert(FIGHT.pinch(gp2, pmen, make_pinch_info(), t0, {decision = Q.begin_decision(t0)}, true) ~= nil)
  pmen[5].pos = F.vec(x + 1025, 2) -- >20m from pinner at x+997
  assert(FIGHT.pinch(gp2, pmen, make_pinch_info(), t0 + 500, {decision = Q.begin_decision(t0 + 500)}, true) == nil,
    "FIGHT.pinch must release when flanker-to-pinner separation exceeds cohesion_lag (18m)")

  -- Flanker < CLOSE_DIST (10m) releases pinch
  local gp3 = {seen = {}}
  pmen[5].pos = F.vec(x + 1003, 0)
  assert(FIGHT.pinch(gp3, pmen, make_pinch_info(), t0, {decision = Q.begin_decision(t0)}, true) ~= nil)
  pmen[5].pos = F.vec(x + 1000, 11) -- 7m from enemy at z=18 (< 10m CLOSE_DIST)
  assert(FIGHT.pinch(gp3, pmen, make_pinch_info(), t0 + 500, {decision = Q.begin_decision(t0 + 500)}, true) == nil,
    "FIGHT.pinch must release when any non-pinned flanker closes to < CLOSE_DIST (10m)")
end)

case("R4_5B_assign_assault_front_under_close_dist_cautious_split_and_regroup", function(x)
  -- 5-man squad: 3 forward fighters at 8m (< CLOSE_DIST), 2 rear fighters at 40m with clear LOS
  local sq, men = F.squad("coh5", x, 0, 5, 0)
  local _, foes = F.enemies(x, 48, 2)
  for i = 1, 3 do
    men[i].pos = F.vec(x + (i - 2) * 2, 40) -- 8m from enemy at z=48 (< CLOSE_DIST!)
    men[i].can_see = true
  end
  men[4].pos = F.vec(x - 2, 8)  -- 40m from enemy at z=48
  men[5].pos = F.vec(x + 2, 8)  -- 40m from enemy at z=48
  men[4].can_see, men[5].can_see = true, true
  F.engage(men, foes)

  local info = {targets = {}, ene_pos = {}, dist = {}, nearest = {}, sees = {}}
  for i = 1, 5 do
    info.targets[i] = foes[1]
    info.ene_pos[i] = foes[1].pos
    info.dist[i] = men[i].pos:distance_to(foes[1].pos)
    info.nearest[i] = info.dist[i]
    info.sees[i] = true
  end
  local g = {name = "coh5", seen = {}, cautious = true, strength = 5, phase = 1, phase_until = F.time() + 10000}
  groups_tbl[sq.id] = g
  local ctx = {
    fighters = 5, enemies = 2, squads = 1, alive = 5, nearby = men, squad = sq,
    decision = Q.begin_decision(F.time()), power = 3.0, enemy_power = 4.0,
    joint_power = 3.0, joint_fighters = 5, allies = 0, estimate = 2, local_threats = 2,
  }
  assign_assault(g, men, info, F.time(), ctx)

  local rear_closing = 0
  for i = 4, 5 do
    local r = roles_tbl[men[i]:id()]
    if r and (r.role == "move" or r.regroup == true or (r.anchor and utils.level_vertex_position(r.anchor).z > 12)) then
      rear_closing = rear_closing + 1
    end
  end
  assert(rear_closing >= 1,
    "when 3 mates fight at 8m (<CLOSE_DIST), rear shooters at 40m must close up even under g.cautious (rear_closing=" .. rear_closing .. ")")
end)

-- ============================================================================
-- 6. Combat FPS optimizations (#112 #1, #3, #4 — ZERO behavior loss)
-- ============================================================================
case("R4_6A_wall_blocks_threat_dedup_memo_and_on_hear_reuse", function(x)
  F.walls({{x - 10, 10, x + 10, 10, 3.0}})
  local _, men = F.squad("wbt", x, 0, 1, 1)
  local _, foes = F.enemies(x, 22, 1)
  local n, foe = men[1], foes[1]
  n.can_see = false

  local rays = 0
  local orig_pick = level.ray_pick_cover
  level.ray_pick_cover = function(...)
    rays = rays + 1
    return orig_pick(...)
  end

  -- Distinct vector object at same coordinates as foe:position() must skip redundant second check!
  assert(M.wall_blocks_threat(n, foe, nil) == true, "wall between n and foe must block threat")
  local rays_nil = rays
  F.advance(400) -- expire 300ms memo
  local rays_before_copy = rays
  assert(M.wall_blocks_threat(n, foe, F.vec(x, 22)) == true, "distinct Fvector at same pos must block threat")
  local rays_first = rays - rays_before_copy
  assert(rays_first <= rays_nil,
    "distinct Fvector at same pos must skip redundant second check (rays_copy=" .. rays_first .. " vs rays_nil=" .. rays_nil .. ")")
  local rays_after_copy = rays

  -- Second call within 300ms at same quantized position hits memo with ZERO rays!
  F.advance(100)
  assert(M.wall_blocks_threat(n, foe, F.vec(x, 22)) == true, "300ms memo must preserve true parity")
  assert(rays == rays_after_copy, "memoized wall_blocks_threat within 300ms must cast 0 extra rays")

  -- Truly distinct sound pos (>0.5m away) runs the secondary check (> rays_first)
  F.advance(400)
  local rays_before_diff = rays
  assert(M.wall_blocks_threat(n, foe, F.vec(x, 25)) == true, "blocked sound pos 3m away stays blocked")
  assert((rays - rays_before_diff) > rays_first, "distinct pos >0.5m away must still run secondary sight check")

  -- Gaining direct sight immediately overrides cached true -> false with 0 rays!
  local orig_see = n.see
  n.see = function() return true end
  assert(M.wall_blocks_threat(n, foe, F.vec(x, 22)) == false, "direct sight must immediately override wall_blocks_threat")
  n.see = orig_see

  -- npc_on_hear_callback reuses 5th return value from tactics.on_hear without re-calling wall_blocks_threat
  n.can_see = false
  F.advance(500) -- expire 300ms memo
  local rays_before_hear = rays
  foe.gun_state = 12
  foe.direction = function() return F.vec(0, -1) end
  local wbt_calls = 0
  local orig_wbt = M.wall_blocks_threat
  -- Count via ray_pick_cover: tactics.on_hear evaluates wall_blocks_threat once; npc_on_hear_callback reuses 5th return!
  F.callbacks.npc_on_hear_callback(n, foe:id(), "WPN_shoot", 22 ^ 2, 1, foe.pos)
  local rays_after_hear = rays - rays_before_hear
  -- Ambient off-axis shot far from any defended point: 0 rays in on_hear AND 0 rays in npc_on_hear_callback!
  F.advance(500)
  foe.direction = function() return F.vec(1, 0) end
  local rays_before_ambient = rays
  F.callbacks.npc_on_hear_callback(n, foe:id(), "WPN_shoot", 80 ^ 2, 1, F.vec(x, 80))
  local rays_ambient = rays - rays_before_ambient
  assert(rays_ambient == 0,
    "ambient off-axis gunshot outside defended point must cast 0 wall_blocks_threat rays, got " .. rays_ambient)

  level.ray_pick_cover = orig_pick
  M.wall_blocks_threat = orig_wbt
  assert(rays_after_hear <= rays_first + 2,
    "npc_on_hear_callback must not double-evaluate wall_blocks_threat (got " .. rays_after_hear .. " vs " .. rays_first .. ")")
end)

case("R4_6B_move_fire_clear_window_cache_gate_cache_and_geo_pool", function(x)
  local _, men = F.squad("fps_s", x, 0, 2, 1)
  local _, foes = F.enemies(x, 30, 1)
  local n, foe = men[1], foes[1]
  n.can_see = true
  F.engage(men, foes)

  -- 6B.1: move_fire_clear dedup + 150ms cache parity (0 rays on cache hit, invalidates on move/pose)
  local rays = 0
  local orig_pick = level.ray_pick_cover
  level.ray_pick_cover = function(...)
    rays = rays + 1
    return orig_pick(...)
  end
  local dest = level.vertex_id(F.vec(x, 5))
  local sc = F.scheme(n)
  local r1 = FIGHT.move_fire_clear_cached(n, sc.st, n:position(), dest, foe.pos, true, F.time())
  local rays_mfc1 = rays
  assert(r1 == true and rays_mfc1 > 0 and rays_mfc1 <= 50,
    "deduped move_fire_clear must clear open lane with <=50 rays (was 96!), got " .. rays_mfc1)
  local r2 = FIGHT.move_fire_clear_cached(n, sc.st, n:position(), dest, foe.pos, true, F.time() + 50)
  assert(r2 == r1 and rays == rays_mfc1,
    "move_fire_clear_cached within 150ms must return identical result with 0 rays")
  -- Pose change (stand=false) misses cache cleanly
  local r3 = FIGHT.move_fire_clear_cached(n, sc.st, n:position(), dest, foe.pos, false, F.time() + 50)
  assert(r3 == true and rays > rays_mfc1, "stand pose change must invalidate move_fire_clear cache")

  -- 6B.2: window_fire_clear_cached parity & execute() zero duplicate calls when ene_pos == enemy:position()
  sc.st.vid = n:level_vertex_id()
  sc.st.anchor = sc.st.vid
  sc.st.at_cover = true
  sc.st.kind = "open"
  sc.st.fire_stand = false
  roles_tbl[n:id()] = {role = "hold", anchor = sc.st.vid, target_id = foe:id(), expire = F.time() + 10000}
  local rays_wfc_before = rays
  local wfc1 = FIGHT.window_fire_clear_cached(n, sc.st, n:position(), foe.pos, false, false, F.time())
  local rays_wfc1 = rays - rays_wfc_before
  local wfc2 = FIGHT.window_fire_clear_cached(n, sc.st, n:position(), foe.pos, false, false, F.time() + 50)
  assert(wfc1 == true and wfc2 == true and (rays - rays_wfc_before) == rays_wfc1,
    "window_fire_clear_cached within 150ms must return identical result with 0 extra rays")

  -- 6B.3: Static (vid, octant) gate_throat & chokepoint cache when device().frame is present
  F.walls({
    {x - 14, 12.1, x - 1.5, 12.1, 3.0},
    {x + 1.5, 12.1, x + 14, 12.1, 3.0},
  })
  local orig_dev = _G.device
  _G.device = function() return {frame = 42} end
  local gpos = F.vec(x, 12)
  local gvid = level.vertex_id(gpos)
  local gt_before = rays
  local gt1 = FIGHT.nav.gate_throat(gpos, F.vec(x, 25), gvid)
  local gt_rays1 = rays - gt_before
  local gt2 = FIGHT.nav.gate_throat(gpos, F.vec(x, 25), gvid)
  assert(gt1 ~= false and gt2 ~= false and (rays - gt_before) == gt_rays1,
    "static (vid, octant) gate_throat cache must match parity with 0 rays on hit")

  -- 6B.4: FIGHT.geo_pool survives 800ms across squads + caches tree_peek negative result
  local tree_calls = 0
  local orig_tp = SC.tree_peek
  SC.tree_peek = function() tree_calls = tree_calls + 1; return nil end
  F.walls({{x - 10, 5, x + 10, 5, 3.0}}) -- blind wall between (x, 0) and (x, 30)
  FIGHT.geo_begin(F.time())
  local tv = level.vertex_id(F.vec(x, 0))
  rate_position(n, tv, foe.pos, {})
  assert(tree_calls == 1, "first blind rate_position calls tree_peek once")
  FIGHT.geo = nil
  -- Second squad 200ms later shares FIGHT.geo_pool and skips repeat tree_peek!
  FIGHT.geo_begin(F.time() + 200)
  rate_position(men[2], tv, foe.pos, {})
  FIGHT.geo = nil
  assert(tree_calls == 1, "second squad within 800ms must hit FIGHT.geo_pool + no_tree_peek cache (calls=" .. tree_calls .. ")")
  SC.tree_peek = orig_tp

  -- 6B.5: heavy_search_ok gates FIGHT.defense.try_post & hold_anchor deployment when frame budget saturated
  FIGHT.search_frame = 42
  FIGHT.search_count = 99
  local g_lim = {seen = {}}
  local hid = F.fresh_id()
  F.smarts[hid] = {id = hid, is_smart = true, owning_faction = "csky", position = F.vec(x, 0), props = {base = 1}}
  local post_res = FIGHT.defense.try_post(g_lim, n, F.vec(x, 0), foe.pos, 0, F.time(), F.smarts[hid], 65, false)
  assert(post_res == nil and g_lim.def_next[n:id()] == F.time() + 80,
    "FIGHT.defense.try_post must defer via heavy_search_ok + 80ms retry when frame budget is saturated")

  -- 6B.6: scan_doors does not bust cached entries when alternating nil -> npc
  FIGHT.search_frame = 43
  FIGHT.search_count = 0
  _G.device = function() return {frame = 43} end
  F.walls({
    {x - 14, 12.1, x - 1.5, 12.1, 3.0},
    {x + 1.5, 12.1, x + 14, 12.1, 3.0},
    {x - 14, 12.1, x - 14, 34, 3.0},
    {x + 14, 12.1, x + 14, 34, 3.0},
    {x - 14, 34, x + 14, 34, 3.0},
  })
  local rec_nil = FIGHT.nav.scan_doors(nil, F.vec(x, 23), F.time())
  assert(rec_nil ~= nil and rec_nil.with_npc == false, "initial nil scan_doors caches with_npc=false")
  local orig_gt = FIGHT.nav.gate_throat
  local gt_called_on_upgrade = 0
  FIGHT.nav.gate_throat = function(...) gt_called_on_upgrade = gt_called_on_upgrade + 1; return orig_gt(...) end
  local rec_npc = FIGHT.nav.scan_doors(n, F.vec(x, 23), F.time() + 100)
  FIGHT.nav.gate_throat = orig_gt
  assert(rec_npc == rec_nil and rec_npc.with_npc == true and gt_called_on_upgrade == 0,
    "scan_doors(npc) after scan_doors(nil) must reuse cached entries without re-running gate_throat")

  -- 6B.7: spiral_run & paired_run cache negative vertices in FIGHT.nav.ladders
  F.water({
    {x + 50, -10, x + 59.5, 20},
    {x + 61.5, -10, x + 70, 20},
  })
  F.heights(function(px, pz)
    if px >= x + 59.5 and px <= x + 61.5 and pz >= 2 and pz <= 4 then return (pz - 2) * 0.3 end
    return 0
  end)
  local narrow_vid = level.vertex_id(F.vec(x + 60, 2))
  assert(FIGHT.nav.spiral_run(narrow_vid) == false)
  assert(FIGHT.nav.ladders.no_spiral and FIGHT.nav.ladders.no_spiral[narrow_vid] == true,
    "spiral_run negative result on narrow mild slope must be cached in FIGHT.nav.ladders.no_spiral")
  assert(FIGHT.nav.paired_run(narrow_vid) == false)
  assert(FIGHT.nav.ladders.no_paired and FIGHT.nav.ladders.no_paired[narrow_vid] == true,
    "paired_run negative result must be cached in FIGHT.nav.ladders.no_paired")
  F.water({})
  F.heights(nil)

  _G.device = orig_dev
  level.ray_pick_cover = orig_pick
end)

-- ============================================================================
-- 7. OpenXRay +2 local limit (<= 185/200) & pure CRLF check
-- ============================================================================
case("R4_7_openxray_local_cap_and_pure_crlf", function()
  local fh = assert(io.open(arg[1], "rb"))
  local src = fh:read("*all")
  fh:close()
  local lf_only = 0
  for i = 1, #src do
    if src:byte(i) == 10 and (i == 1 or src:byte(i - 1) ~= 13) then
      lf_only = lf_only + 1
    end
  end
  assert(lf_only == 0, "gw_squad_combat.script must preserve pure CRLF (found lf_only=" .. lf_only .. ")")
  local lo, hi = 0, 200
  while lo < hi do
    local mid = math.floor((lo + hi + 1) / 2)
    local pad = {}
    for i = 1, mid do pad[i] = "local _p" .. i end
    if loadstring("local function _w(_a,_b)\n" .. table.concat(pad, "\n") .. "\n" .. src .. "\nend") then
      lo = mid
    else
      hi = mid - 1
    end
  end
  local used = 200 - lo
  assert(used <= 185, "gw_squad_combat.script OX+2 locals must be <= 185/200, got " .. used)
end)

print(string.format("ALL COMBAT CORE ROUND 4 TESTS PASSED (%d cases)", passed))

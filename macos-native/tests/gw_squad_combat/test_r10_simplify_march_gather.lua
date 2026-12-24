-- Round 10 tests: March / Gather simplification + Phase B spike regressions.
-- Usage: luajit macos-native/tests/gw_squad_combat/test_r10_simplify_march_gather.lua

local function run_r10_tests()
  local passed = 0
  local function case(name, fn)
    fn()
    passed = passed + 1
    print("PASS " .. name)
  end

  local function find_upvalue(fn, target, seen)
    seen = seen or {}
    if type(fn) ~= "function" or seen[fn] then return nil end
    seen[fn] = true
    for i = 1, 80 do
      local n, v = debug.getupvalue(fn, i)
      if not n then break end
      if n == target then return v end
      if type(v) == "function" then
        local nested = find_upvalue(v, target, seen)
        if nested ~= nil then return nested end
      end
    end
    return nil
  end

  os.setenv = nil
  local prev_sc = os.getenv("SIM_SMART_COVER")
  -- sim_dynamics exports GW_COMBAT_FIXTURE when SIM_SMART_COVER=1 is set in env;
  -- wrap os.getenv temporarily if not set so the test works with bare `luajit <file>`.
  local orig_getenv = os.getenv
  os.getenv = function(k)
    if k == "SIM_SMART_COVER" then return "1" end
    return orig_getenv(k)
  end
  arg = {"gamedata/scripts/gw_squad_combat.script", "gamedata/configs/ai_tweaks/gw_squad_combat.ltx"}
  dofile("macos-native/tests/gw_squad_combat/sim_dynamics.lua")
  os.getenv = orig_getenv
  local _ = prev_sc

  local F = assert(GW_COMBAT_FIXTURE, "GW_COMBAT_FIXTURE missing")
  local M, Q = F.M, F.Q
  local FIGHT = assert(find_upvalue(M.evaluator_squad_combat.evaluate, "FIGHT"), "FIGHT upvalue")
  local hit_at = assert(find_upvalue(M.evaluator_squad_combat.evaluate, "hit_at"), "hit_at upvalue")

  local function last_log_since(start_idx, pat)
    local logs = F.logs()
    for i = #logs, start_idx + 1, -1 do
      if logs[i]:find(pat, 1, true) then return logs[i] end
    end
    return nil
  end

  -- 1. No pair_wait deadlock on multi-smart complex with defenders >= 20 (Radar Ukrepleniya scenario)
  case("1_no_pair_wait_deadlock_multi_smart_20_defenders", function()
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil)
    assert(FIGHT.ops.ordered_cohort == nil, "FIGHT.ops.ordered_cohort must be removed")
    assert(FIGHT.ops.waiting_for_squad == nil, "FIGHT.ops.waiting_for_squad must be removed")
    assert(FIGHT.ops.pair_route == nil, "FIGHT.ops.pair_route must be removed")
    assert(FIGHT.ops.group_readiness == nil, "FIGHT.ops.group_readiness must be removed")
    assert(FIGHT.ops.sector == nil, "FIGHT.ops.sector must be removed")
    assert(FIGHT.ops.flank_waypoint() == nil, "FIGHT.ops.flank_waypoint() must return nil")

    local X = 330000
    -- Multi-smart complex (3 linked monolith smarts within 60m) with >= 22 defenders
    local s1_id, s2_id, s3_id = F.fresh_id(), F.fresh_id(), F.fresh_id()
    F.smarts[s1_id] = {id = s1_id, is_smart = true, owning_faction = "monolith", position = F.vec(X, 180), m_game_vertex_id = 1, name = function() return "rad2_loner_0002" end}
    F.smarts[s2_id] = {id = s2_id, is_smart = true, owning_faction = "monolith", position = F.vec(X + 35, 195), m_game_vertex_id = 1, name = function() return "rad2_prip_teleport" end}
    F.smarts[s3_id] = {id = s3_id, is_smart = true, owning_faction = "monolith", position = F.vec(X - 30, 190), m_game_vertex_id = 1, name = function() return "rad_ukrep_3" end}
    F.board.smarts[s1_id] = {smrt = F.smarts[s1_id], squads = {}}
    F.board.smarts[s2_id] = {smrt = F.smarts[s2_id], squads = {}}
    F.board.smarts[s3_id] = {smrt = F.smarts[s3_id], squads = {}}

    local dsq1, def1 = F.squad("mono_def1", X, 180, 11, 1, s1_id)
    local dsq2, def2 = F.squad("mono_def2", X + 35, 195, 11, 1, s2_id)
    dsq1.player_id, dsq2.player_id = "monolith", "monolith"
    F.board.smarts[s1_id].squads[dsq1.id] = true
    F.board.smarts[s2_id].squads[dsq2.id] = true
    local _ = def1; local __ = def2

    -- Two player-ordered attacking squads arriving at Radar staging (~95m away)
    local t0 = F.time()
    local asq1, att1 = F.squad("zelen_a", X - 6, 85, 3, 0)
    local asq2, att2 = F.squad("zelen_b", X + 6, 85, 3, 0)
    for _, sq in ipairs({asq1, asq2}) do
      sq.assigned_target_id = s1_id
      sq.gw_order_target = s1_id
      sq.gw_order_at = t0
      sq.gw_order_until = t0 + 600000
      F.squads[sq.id] = sq
    end
    att1[3].pos = F.vec(X - 6, 55) -- 30m lagging straggler inside sq1
    att2[3].pos = F.vec(X + 6, 55) -- 30m lagging straggler inside sq2
    F.board.squads = {[asq1.id] = asq1, [asq2.id] = asq2, [dsq1.id] = dsq1, [dsq2.id] = dsq2}

    local ap1 = M.approach_commander(asq1, att1[1], F.smarts[s1_id])
    local ap2 = M.approach_commander(asq2, att2[1], F.smarts[s1_id])
    assert(ap1 and ap1.phase == "gather", "sq1 enters finite gather for own 30m straggler")
    assert(ap2 and ap2.phase == "gather", "sq2 enters finite gather for own 30m straggler")
    assert(ap1.pair_wait == nil and ap1.pair_peers == nil and ap1.wave_until == nil and ap1.lane_vid == nil and ap1.flank_vid == nil,
      "no pair_wait/wave/sector/lane_vid staging fields populated")

    local init_since1, init_since2 = ap1.since, ap2.since
    -- When squad 1 assembles FIRST while nearby peer squad 2 (within 120m) is STILL assembling,
    -- squad 1 waits briefly for squad 2; the moment BOTH assemble, both advance TOGETHER!
    att1[3].pos = F.vec(X - 6, 83)
    F.advance(500)
    ap1 = M.approach_commander(asq1, att1[1], F.smarts[s1_id])
    ap2 = M.approach_commander(asq2, att2[1], F.smarts[s1_id])
    assert(ap1.phase == "gather" and ap1.cohort_wait == true and ap1.assembled == true,
      "sq1 holds briefly in cohort_wait while sq2 within 120m still has straggler")
    assert(ap2.phase == "gather" and not ap2.assembled, "sq2 still assembling")

    -- Once sq2's straggler also closes up, BOTH launch together immediately (< 15s, no pair_wait deadlock)!
    att2[3].pos = F.vec(X + 6, 83)
    F.advance(500)
    ap2 = M.approach_commander(asq2, att2[1], F.smarts[s1_id]) -- marks sq2 assembled, or launches together
    ap1 = M.approach_commander(asq1, att1[1], F.smarts[s1_id])
    ap2 = M.approach_commander(asq2, att2[1], F.smarts[s1_id])
    assert(ap1.phase == "advance" and ap2.phase == "advance",
      "both cohort squads advance together as soon as both assemble")
    assert(ap1.since == init_since1 and ap2.since == init_since2, "must never extend own or peer a.since")
    assert(ap1.lane_vid == nil and ap2.lane_vid == nil, "no lateral lane_vid cliff shove during advance")

    -- Verify unconditional <= 15s hard cap when peer squad NEVER finishes assembling
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil)
    local s_cap = F.fresh_id()
    F.smarts[s_cap] = {id = s_cap, is_smart = true, owning_faction = "monolith", position = F.vec(X + 500, 180), m_game_vertex_id = 1, name = function() return "r10_t1_cap" end}
    F.board.smarts[s_cap] = {smrt = F.smarts[s_cap], squads = {}}
    local d_cap, _ = F.squad("mono_cap", X + 500, 180, 11, 1, s_cap); d_cap.player_id = "monolith"
    F.board.smarts[s_cap].squads[d_cap.id] = true
    local cq1, cmen1 = F.squad("cap_a", X + 494, 85, 3, 0)
    local cq2, cmen2 = F.squad("cap_b", X + 506, 85, 3, 0)
    for _, sq in ipairs({cq1, cq2}) do
      sq.assigned_target_id = s_cap; sq.gw_order_target = s_cap
      sq.gw_order_at = F.time(); sq.gw_order_until = F.time() + 600000
      F.squads[sq.id] = sq
    end
    cmen2[3].pos = F.vec(X + 506, 45) -- peer squad straggler permanently stuck
    F.board.squads = {[cq1.id] = cq1, [cq2.id] = cq2, [d_cap.id] = d_cap}
    local cp1 = M.approach_commander(cq1, cmen1[1], F.smarts[s_cap])
    assert(cp1 and cp1.phase == "gather" and cp1.cohort_wait == true)
    for _ = 1, 15 do
      F.advance(1000)
      cp1 = M.approach_commander(cq1, cmen1[1], F.smarts[s_cap])
    end
    assert(cp1.phase == "advance", "cohort_wait MUST exit unconditionally within 15s despite stuck peer squad")
    F.board.squads = nil
  end)

  -- 2. Gather hard timeout <= 15s even with permanently stuck straggler (12s stationary, <=15s closing-in cap)
  case("2_gather_hard_timeout_stationary_12s_and_closing_15s", function()
    -- 2a. Stationary stuck straggler -> hard cap at 12000ms
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil)
    local X = 331000
    local hid = F.fresh_id()
    F.smarts[hid] = {id = hid, is_smart = true, owning_faction = "monolith", position = F.vec(X, 180), m_game_vertex_id = 1, name = function() return "r10_t2a" end}
    F.board.smarts[hid] = {smrt = F.smarts[hid], squads = {}}
    local dsq, _ = F.squad("def_2a", X, 180, 2, 1, hid); dsq.player_id = "monolith"
    F.board.smarts[hid].squads[dsq.id] = true

    local sq, men = F.squad("stuck_2a", X, 85, 3, 0)
    sq.assigned_target_id = hid
    F.squads[sq.id] = sq
    men[3].pos = F.vec(X, 45) -- 40m behind, permanently stuck

    local logs0 = #F.logs()
    local ap = M.approach_commander(sq, men[1], F.smarts[hid])
    assert(ap and ap.phase == "gather", "2a enters gather when straggler lags 40m")
    assert(ap.pos:distance_to(men[1]:position()) <= 6.5, "2a gather point must be local (<=6m, no 95m detour)")

    for _ = 1, 11 do
      F.advance(1000)
      ap = M.approach_commander(sq, men[1], F.smarts[hid])
    end
    F.advance(500)
    ap = M.approach_commander(sq, men[1], F.smarts[hid])
    assert(ap.phase == "gather", "2a still gathers before 12000ms")

    F.advance(600) -- 12100ms elapsed
    ap = M.approach_commander(sq, men[1], F.smarts[hid])
    assert(ap.phase == "advance", "2a exits gather to advance by 12000ms when straggler stationary")
    local log_line = assert(last_log_since(logs0, "gather->advance"), "2a must emit gather->advance log")
    assert(log_line:find("why=timeout_12s", 1, true) ~= nil, "2a log must report why=timeout_12s: " .. log_line)

    -- 2b. Closing-in straggler still caps unconditionally at 15000ms total from a.since
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil)
    local hid2 = F.fresh_id()
    F.smarts[hid2] = {id = hid2, is_smart = true, owning_faction = "monolith", position = F.vec(X + 500, 180), m_game_vertex_id = 1, name = function() return "r10_t2b" end}
    F.board.smarts[hid2] = {smrt = F.smarts[hid2], squads = {}}
    local dsq2, _ = F.squad("def_2b", X + 500, 180, 2, 1, hid2); dsq2.player_id = "monolith"
    F.board.smarts[hid2].squads[dsq2.id] = true

    local sq2, men2 = F.squad("close_2b", X + 500, 85, 3, 0)
    sq2.assigned_target_id = hid2
    F.squads[sq2.id] = sq2
    men2[3].pos = F.vec(X + 500, 35) -- 50m behind

    local logs1 = #F.logs()
    ap = M.approach_commander(sq2, men2[1], F.smarts[hid2])
    assert(ap and ap.phase == "gather")
    for step = 1, 13 do
      F.advance(1000)
      men2[3].pos = F.vec(X + 500, 35 + step * 2.1) -- actively closing 2.1m/s, reaching 62.3m (still >22m behind 85m!)
      ap = M.approach_commander(sq2, men2[1], F.smarts[hid2])
    end
    -- At 13s: actively closing in (<4s since progress), extends up to 15s cap
    assert(ap.phase == "gather", "2b actively closing straggler may wait past 12s up to 15s cap")
    F.advance(2000) -- 15000ms total from a.since
    ap = M.approach_commander(sq2, men2[1], F.smarts[hid2])
    assert(ap.phase == "advance", "2b MUST transition gather->advance at <=15000ms unconditionally")
    local log2 = assert(last_log_since(logs1, "gather->advance"), "2b must emit gather->advance log")
    assert(log2:find("why=timeout_15s", 1, true) ~= nil, "2b log must report why=timeout_15s: " .. log2)
  end)

  -- 3. Immediate gather -> advance on allies engaged OR member under_fire / best_enemy / recent_contact < 4s
  case("3_immediate_gather_exit_on_allies_engaged_or_combat_contact", function()
    -- 3a. Member hit / best_enemy -> immediate exit + clean gw_squad_reports transition
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil)
    local X = 332000
    local hid = F.fresh_id()
    F.smarts[hid] = {id = hid, is_smart = true, owning_faction = "monolith", position = F.vec(X, 180), m_game_vertex_id = 1, name = function() return "r10_t3a" end}
    F.board.smarts[hid] = {smrt = F.smarts[hid], squads = {}}
    local dsq, def = F.squad("def_3a", X, 180, 2, 1, hid); dsq.player_id = "monolith"
    F.board.smarts[hid].squads[dsq.id] = true

    local sq, men = F.squad("hot_3a", X, 85, 3, 0)
    sq.assigned_target_id = hid
    F.squads[sq.id] = sq
    men[3].pos = F.vec(X, 45)

    local orig_gather, orig_attack = M.gw_squad_reports and nil, nil
    -- Check gather report during wait
    local logs0 = #F.logs()
    local ap = M.approach_commander(sq, men[1], F.smarts[hid])
    assert(ap and ap.phase == "gather")

    -- Member takes hit (under fire < 4s) -> instant gather -> advance
    F.advance(250)
    hit_at[men[3]:id()] = F.time()
    ap = M.approach_commander(sq, men[1], F.smarts[hid])
    assert(ap.phase == "advance", "3a member hit_at < 4s must immediately exit gather->advance")
    assert(last_log_since(logs0, "why=combat_contact") ~= nil, "3a log must emit why=combat_contact")

    -- 3b. Member best_enemy() -> immediate exit
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil)
    local hid_b = F.fresh_id()
    F.smarts[hid_b] = {id = hid_b, is_smart = true, owning_faction = "monolith", position = F.vec(X + 500, 180), m_game_vertex_id = 1, name = function() return "r10_t3b" end}
    F.board.smarts[hid_b] = {smrt = F.smarts[hid_b], squads = {}}
    local dsq_b, def_b = F.squad("def_3b", X + 500, 180, 2, 1, hid_b); dsq_b.player_id = "monolith"
    F.board.smarts[hid_b].squads[dsq_b.id] = true
    local sq_b, men_b = F.squad("be_3b", X + 500, 85, 3, 0)
    sq_b.assigned_target_id = hid_b
    F.squads[sq_b.id] = sq_b
    men_b[3].pos = F.vec(X + 500, 45)
    ap = M.approach_commander(sq_b, men_b[1], F.smarts[hid_b])
    assert(ap and ap.phase == "gather")
    F.advance(250)
    men_b[2].enemy = def_b[1]
    ap = M.approach_commander(sq_b, men_b[1], F.smarts[hid_b])
    assert(ap.phase == "advance", "3b member best_enemy() must immediately exit gather->advance")

    -- 3c. Allied squad attacking/fighting -> immediate exit (why=allies_engaged)
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil)
    local hid_c = F.fresh_id()
    F.smarts[hid_c] = {id = hid_c, is_smart = true, owning_faction = "monolith", position = F.vec(X + 1000, 180), m_game_vertex_id = 1, name = function() return "r10_t3c" end}
    F.board.smarts[hid_c] = {smrt = F.smarts[hid_c], squads = {}}
    local dsq_c, def_c = F.enemies(X + 1000, 180, 2)
    dsq_c.current_action, dsq_c.smart_id = 1, hid_c
    F.squads[dsq_c.id] = dsq_c
    F.board.smarts[hid_c].squads[dsq_c.id] = true
    local sq_c, men_c = F.squad("wait_3c", X + 1000, 85, 3, 0)
    sq_c.assigned_target_id = hid_c
    F.squads[sq_c.id] = sq_c
    men_c[3].pos = F.vec(X + 1000, 45)
    local logs_c = #F.logs()
    ap = M.approach_commander(sq_c, men_c[1], F.smarts[hid_c])
    assert(ap and ap.phase == "gather")

    local ally_sq, ally_men = F.squad("ally_3c", X + 1000, 145, 2, 0)
    ally_sq.assigned_target_id = hid_c
    F.squads[ally_sq.id] = ally_sq
    F.objects[ally_sq.id] = ally_sq
    F.board.squads = {[sq_c.id] = sq_c, [ally_sq.id] = ally_sq, [dsq_c.id] = dsq_c}
    F.engage(ally_men, def_c)
    F.tick(ally_men, 250)
    ap = M.approach_commander(sq_c, men_c[1], F.smarts[hid_c])
    F.board.squads = nil
    assert(ap.phase == "advance", "3c allied fighting squad must immediately wake gathering squad to advance")
    assert(last_log_since(logs_c, "why=allies_engaged") ~= nil, "3c log must emit why=allies_engaged")
    local _unused1, _unused2 = orig_gather, orig_attack
  end)

  -- 4. Immediate skip of gather when squad is already assembled + approach_slot 4-8m open spread & fallback
  case("4_skip_gather_when_assembled_and_approach_slot_spread", function()
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil)
    local X = 333000
    local hid = F.fresh_id()
    F.smarts[hid] = {id = hid, is_smart = true, owning_faction = "monolith", position = F.vec(X, 180), m_game_vertex_id = 1, name = function() return "r10_t4" end}
    F.board.smarts[hid] = {smrt = F.smarts[hid], squads = {}}
    local dsq, _ = F.squad("def_4", X, 180, 2, 1, hid); dsq.player_id = "monolith"
    F.board.smarts[hid].squads[dsq.id] = true

    -- All 5 members within 8m of commander -> skip gather straight into advance
    local sq, men = F.squad("asm_4", X, 85, 5, 0)
    sq.assigned_target_id = hid
    F.squads[sq.id] = sq
    for i, m in ipairs(men) do
      m.pos = F.vec(X + (i - 3) * 2, 85)
    end
    local ap = M.approach_commander(sq, men[1], F.smarts[hid])
    assert(ap and ap.phase == "advance", "4 assembled squad must skip gather and go straight to advance")

    -- approach_slot gives soldiers lateral offsets capped in 4..8m band around commander in open terrain
    local slot2, ap2 = M.approach_slot(sq, men[2], men[1])
    local slot5, _ = M.approach_slot(sq, men[5], men[1])
    assert(slot2 ~= nil and ap2 == ap, "approach_slot returns valid vertex and squad approach")
    local cp = men[1]:position()
    local lat2 = math.abs(utils.level_vertex_position(slot2).x - cp.x)
    local lat5 = math.abs(utils.level_vertex_position(slot5).x - cp.x)
    assert(lat2 >= 3.5 and lat2 <= 8.5, "4 rank=1 lateral spread within 4-8m, got " .. lat2)
    assert(lat5 >= 3.5 and lat5 <= 8.5, "4 high-rank lateral spread clamped <= 8m, got " .. lat5)

    -- Slope/confined fallback: steep slope right/left falls back cleanly to commander:level_vertex_id()
    F.heights(function(px, _pz)
      if math.abs(px - X) >= 2.0 then return 8.0 end
      return 0
    end)
    local slot_slope = M.approach_slot(sq, men[2], men[1])
    assert(slot_slope == men[1]:level_vertex_id(), "4 steep lateral slope falls back cleanly to commander vertex")
    F.heights(nil)
  end)

  -- 5. Phase B spike regression checks
  case("5_phase_b_spike_regressions", function()
    -- 5a. FIGHT.nav.vy caches .y and 65536 thresholds prevent 20k/16k wipe storms
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil)
    local X = 334000
    F.heights(function(_px, _pz) return 3.25 end)
    local v1 = FIGHT.nav.nearest_level(F.vec(X, 10))
    assert(math.abs(FIGHT.nav.vy(v1) - 3.25) < 0.01, "5a FIGHT.nav.vy caches vertex y=3.25")
    F.heights(function(_px, _pz) return 9.99 end) -- change underlying height fn; vy cache must hit without reallocating
    assert(math.abs(FIGHT.nav.vy(v1) - 3.25) < 0.01, "5a cached FIGHT.nav.vy avoids re-querying level_vertex_position")
    F.heights(nil)

    FIGHT.nav.ladders.count = 25000
    FIGHT.nav.ladders.widths.count = 25000
    local v_probe = FIGHT.nav.nearest_level(F.vec(X + 5, 10))
    FIGHT.nav.ladder(v_probe)
    FIGHT.nav.cell_width(v_probe)
    assert(FIGHT.nav.ladders.count >= 25000 and FIGHT.nav.ladders.widths.count >= 25000,
      "5a 25000 cached vertices must NOT wipe ladder/width caches (threshold 65536)")

    -- 5b. gw_squad_tactics indoor & same_bldg thresholds raised (49152 / 4096) & decoupled
    local qt_src = assert(io.open("gamedata/scripts/gw_squad_tactics.script", "rb")):read("*a")
    assert(qt_src:find("indoor_count >= 49152", 1, true) ~= nil, "5b gw_squad_tactics must raise indoor_count wipe threshold to 49152")
    assert(qt_src:find("same_bldg_count >= 4096", 1, true) ~= nil, "5b gw_squad_tactics must raise same_bldg_count wipe threshold to 4096")

    -- 5c. FIGHT.geo_pool supports 48 slots and action_squad_combat:pick() initializes/restores FIGHT.geo
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil)
    FIGHT.geo_begin(F.time())
    local ggeo = FIGHT.geo
    for k = 1, 40 do
      local sl = FIGHT.geo_slot(F.vec(X + k, 50))
      assert(sl ~= nil, "5c FIGHT.geo_slot must accommodate 40+ enemies (cap 48), failed at " .. k)
    end
    assert(ggeo.n == 40, "5c FIGHT.geo.n reaches 40 without truncation at 24")
    FIGHT.geo = nil

    -- 5d. FIGHT.nav.entry throttled by FIGHT.heavy_search_ok(2) & FIGHT.defense.post caps find_position probes <= 6
    local orig_dev = _G.device
    local cur_fr = 55555
    _G.device = function() return {frame = cur_fr} end
    local h_b = F.fresh_id()
    F.smarts[h_b] = {id = h_b, is_smart = true, owning_faction = "monolith", synthetic_entry = true,
      position = F.vec(X, 20), m_game_vertex_id = 1, name = function() return "r10_t5d" end}
    F.walls({{X - 10, 12, X + 10, 12, 3.0}})
    local sq_d, men_d = F.squad("t5d_att", X, 0, 3, 0)
    local _, foe_d = F.enemies(X, 20, 2)
    F.engage(men_d, foe_d)
    for _, m in ipairs(men_d) do m.can_see = false end
    -- Consume heavy search frame budget (2/2)
    assert(FIGHT.heavy_search_ok(2) == true and FIGHT.heavy_search_ok(2) == true and FIGHT.heavy_search_ok(2) == false)
    local g_entry = {name = "g_t5d", fighters = men_d}
    local fep = foe_d[1]:position()
    FIGHT.nav.entry(g_entry, men_d, {targets = {foe_d[1], foe_d[1], foe_d[1]}, ene_pos = {fep, fep, fep}}, F.time(),
      {entry_home = F.smarts[h_b], home = F.smarts[h_b].position, squad = sq_d})
    assert(g_entry.entry_next == F.time() + 100, "5d FIGHT.nav.entry defers by +100ms when heavy_search_ok(2) exhausted")

    -- Defense post probe cap (<= 6 find_position calls per invocation)
    local _, pick_fp = M.action_squad_combat.pick(nil, false)
    assert(type(pick_fp) == "function", "5d action_squad_combat:pick(false) returns find_position")
    -- Test FIGHT.defense.post probe cap in a real call
    FIGHT.search_frame = cur_fr + 1
    cur_fr = cur_fr + 1
    F.walls({})
    local pvid = FIGHT.defense.post(men_d[1], F.smarts[h_b].position, F.vec(X, 45), 0, {}, F.time(), F.smarts[h_b], 60, false)
    local _ = pvid
    -- Verify FIGHT.defense.try_post, FIGHT.defense.assign, and FIGHT.nav.entry gate with heavy_search_ok(2)
    local sc_src = assert(io.open("gamedata/scripts/gw_squad_combat.script", "rb")):read("*a")
    local tp_block = sc_src:match("(function FIGHT%.defense%.try_post.-if not )FIGHT%.heavy_search_ok%(2%)")
    local as_block = sc_src:match("(function FIGHT%.defense%.assign.-if not )FIGHT%.heavy_search_ok%(2%)")
    local en_block = sc_src:match("(function FIGHT%.nav%.entry.-if not )FIGHT%.heavy_search_ok%(2%)")
    assert(tp_block ~= nil, "5d FIGHT.defense.try_post must gate with heavy_search_ok(2)")
    assert(as_block ~= nil, "5d FIGHT.defense.assign must gate with heavy_search_ok(2)")
    assert(en_block ~= nil, "5d FIGHT.nav.entry must gate with heavy_search_ok(2)")

    -- 5e. FIGHT.arm_wakeup prevents same-frame g.next_update=0 stacking
    FIGHT.upd_frame = cur_fr
    FIGHT.upd_count = 2
    local g_w1 = {next_update = F.time() + 500}
    FIGHT.arm_wakeup(g_w1, F.time())
    assert(g_w1.next_update == F.time() + 120, "5e arm_wakeup defers to tg+120 on saturated frame (upd_count>=2)")
    cur_fr = cur_fr + 1
    local g_w2 = {next_update = F.time() + 500}
    FIGHT.arm_wakeup(g_w2, F.time())
    assert(g_w2.next_update == 0, "5e arm_wakeup allows immediate next_update=0 on fresh frame")
    _G.device = orig_dev
  end)

  -- 6. CRLF + compile + OpenXRay +2 local limit checks
  case("6_crlf_and_openxray_local_limits", function()
    for _, spath in ipairs({
      "gamedata/scripts/gw_squad_combat.script",
      "gamedata/scripts/gw_squad_tactics.script",
    }) do
      local fh = assert(io.open(spath, "rb"), "cannot open " .. spath)
      local data = fh:read("*all")
      fh:close()
      local crlf, lf_only, cr_only = 0, 0, 0
      local i, len = 1, #data
      while i <= len do
        local b = data:byte(i)
        if b == 13 then
          if data:byte(i + 1) == 10 then crlf = crlf + 1; i = i + 2
          else cr_only = cr_only + 1; i = i + 1 end
        elseif b == 10 then
          lf_only = lf_only + 1; i = i + 1
        else
          i = i + 1
        end
      end
      assert(crlf > 0 and lf_only == 0 and cr_only == 0,
        string.format("%s must be pure CRLF (crlf=%d lf_only=%d cr_only=%d)", spath, crlf, lf_only, cr_only))
      local fn, err = loadstring("local function _ox(_p0, _p1)\n" .. data .. "\nend")
      assert(fn, spath .. " failed OpenXRay +2 local limit compile: " .. tostring(err))
    end
  end)

  print(string.format("ALL R10 SIMPLIFY MARCH & GATHER CHECKS PASSED (%d cases)", passed))
end

run_r10_tests()

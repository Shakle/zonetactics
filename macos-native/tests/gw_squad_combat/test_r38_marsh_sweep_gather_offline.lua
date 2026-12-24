-- R38 Regression Suite: Marsh/CNPP/Generators Sweep Offline+Thrash, Cross-Flank Gather,
-- squad_fighting_id Export, and sim_combat_manager Hysteresis Limbo / over(online) Fixes.
--
-- Usage: SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/test_r38_marsh_sweep_gather_offline.lua
-- (Also runnable without SIM_SMART_COVER; loads sim_dynamics.lua automatically.)

local script_path = "gamedata/scripts/gw_squad_combat.script"
local ltx_path = "gamedata/configs/ai_tweaks/gw_squad_combat.ltx"
local orig_getenv = os.getenv
if orig_getenv("SIM_SMART_COVER") ~= "1" then
  os.getenv = function(k)
    if k == "SIM_SMART_COVER" then return "1" end
    return orig_getenv(k)
  end
end
local saved_arg = arg
arg = {script_path, ltx_path}
dofile("macos-native/tests/gw_squad_combat/sim_dynamics.lua")
arg = saved_arg
os.getenv = orig_getenv

local F = assert(GW_COMBAT_FIXTURE, "sim_dynamics fixture missing")
local M, Q, V = F.M, F.Q, F.vec

local function find_upvalue(fn, name, seen, depth)
  seen = seen or {}
  depth = depth or 0
  if type(fn) ~= "function" or seen[fn] or depth > 6 then return nil end
  seen[fn] = true
  for i = 1, 200 do
    local k, v = debug.getupvalue(fn, i)
    if not k then break end
    if k == name then return v end
    if type(v) == "function" then
      local sub = find_upvalue(v, name, seen, depth + 1)
      if sub ~= nil then return sub end
    end
  end
  return nil
end

local FIGHT = assert(find_upvalue(M.evaluator_squad_combat.evaluate, "FIGHT"), "FIGHT upvalue missing")
local roles_tbl = assert(find_upvalue(M.evaluator_squad_combat.evaluate, "roles"), "roles upvalue missing")
local groups_tbl = assert(find_upvalue(FIGHT.sweep.stop, "groups"), "groups upvalue missing")
local approaches_tbl = assert(find_upvalue(M.approach_commander, "approaches"), "approaches upvalue missing")
local function run_execute_sweep(npc, st, r, tg)
  local act = setmetatable({object = npc, st = st}, {__index = M.action_squad_combat})
  return act:execute_sweep(npc, r, tg)
end

local passed = 0
local serial = 220000

local function case(name, fn)
  F.reset()
  Q.reset()
  F.walls({})
  F.roofs({})
  F.heights(nil)
  serial = serial + 1000
  local ok, err = pcall(fn, serial)
  F.walls({})
  F.roofs({})
  F.heights(nil)
  F.reset()
  if not ok then
    error("FAIL " .. name .. ": " .. tostring(err), 0)
  end
  passed = passed + 1
  print("PASS " .. name)
end

local function make_same_level_gg(level_map)
  return function()
    return {
      valid_vertex_id = function(_, id) return type(id) == "number" and id > 0 end,
      vertex = function(_, id)
        return {level_id = function() return (level_map and level_map[id]) or id end}
      end,
    }
  end
end

-- ============================================================================
-- 1. FIGHT.sweep.known skips offline enemy squads (marked, garrison, reported)
--    while keeping online==true and unit-test mock online==nil working.
-- ============================================================================
case("R38_1_sweep_known_skips_offline_and_allows_online_or_nil", function(x)
  local senv = getfenv(FIGHT.sweep.known)
  local sv_spot, sv_ros, sv_gg = senv.level.map_has_object_spot, senv.gw_squad_roster, senv.game_graph
  local ok, err = pcall(function()
    local hid = F.fresh_id()
    local home = {
      id = hid, is_smart = true, owning_faction = "bandit", position = V(x, 0),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "mar_south_hutor" end,
    }
    F.smarts[hid] = home
    local atk = F.squad("csky_24339", x, -10, 3, 0)
    atk.assigned_target_id = hid
    atk.m_game_vertex_id = 1
    local foe, _ = F.enemies(x, 8, 3)
    foe.smart_id = hid
    foe.assigned_target_id = hid
    foe.current_action = 1
    foe.simulation_spot = "bandit_spot"
    foe.m_game_vertex_id = 1

    senv.level.map_has_object_spot = function(id) return id == foe.id and 1 or 0 end
    senv.gw_squad_roster = {count = function(s) return s and s.members and #s.members or 0 end}
    senv.game_graph = make_same_level_gg({[1] = 1})

    local g = {
      sweep_seen_home = hid,
      sweep_seen = {[foe.id] = {pos = V(x, 8), at = F.time(), name = foe:name()}},
    }

    -- Offline enemy (online == false): MUST be rejected across marked, garrison, AND reported
    foe.online = false
    assert(FIGHT.sweep.known(atk, home, foe, F.time(), g) == nil,
      "offline enemy squad (online==false) must NEVER be targeted by FIGHT.sweep.known")

    -- Online enemy (online == true): accepted
    foe.online = true
    assert(FIGHT.sweep.known(atk, home, foe, F.time(), g) ~= nil,
      "online enemy squad (online==true) must be targeted by FIGHT.sweep.known")

    -- Minimal unit-test stub (online == nil): accepted for backward compatibility
    foe.online = nil
    assert(FIGHT.sweep.known(atk, home, foe, F.time(), g) ~= nil,
      "mock enemy squad without .online field (online==nil) must remain compatible")
  end)
  senv.level.map_has_object_spot, senv.gw_squad_roster, senv.game_graph = sv_spot, sv_ros, sv_gg
  assert(ok, err)
end)

-- ============================================================================
-- 2. FIGHT.sweep.update + execute_sweep: no synchronous thrash after clearing,
--    30s sweep_retry engaged, sweep_gen resets st.sweep_scan_at on same anchor,
--    mid-sweep offline stops cleanly, multi-point online sweep advances smoothly.
-- ============================================================================
case("R38_2_sweep_update_no_thrash_retry_cooldown_and_sweep_gen_reset", function(x)
  local senv = getfenv(FIGHT.sweep.update)
  local sv_spot, sv_ros, sv_gg, sv_board = senv.level.map_has_object_spot, senv.gw_squad_roster,
    senv.game_graph, senv.SIMBOARD.squads
  local ok, err = pcall(function()
    local hid = F.fresh_id()
    local home = {
      id = hid, is_smart = true, owning_faction = "bandit", position = V(x, 0),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "gen_smart_terrain_military" end,
    }
    F.smarts[hid] = home
    local atk, men = F.squad("csky_24599", x, -6, 2, 0)
    atk.assigned_target_id = hid
    atk.m_game_vertex_id = 1
    for _, m in ipairs(men) do m.enemy, m.can_see = nil, false end

    -- Enemy squad with 1 member at (x, 4) (we'll mark member dead or co-located so clearing exhausts it)
    local foe1, fmen1 = F.enemies(x, 4, 1)
    foe1.online = true
    foe1.smart_id = hid
    foe1.assigned_target_id = hid
    foe1.current_action = 1
    foe1.simulation_spot = "spot"
    foe1.m_game_vertex_id = 1
    fmen1[1].pos = V(x, 4)
    foe1.position = V(x, 4)

    senv.SIMBOARD.squads = {[atk.id] = atk, [foe1.id] = foe1}
    senv.level.map_has_object_spot = function() return 1 end
    senv.gw_squad_roster = {count = function(s) return s and s.members and #s.members or 0 end}
    senv.game_graph = make_same_level_gg({[1] = 1})

    -- Start sweep session #1
    local t0 = F.time()
    local started = FIGHT.sweep.update(men[1], db.storage[men[1]:id()], t0)
    assert(started == true, "initial sweep on online enemy must start")
    local g = assert(groups_tbl[atk.id], "group must exist")
    assert(g.sweep and g.sweep.target == foe1.id and g.sweep.gen == 1,
      "sweep session #1 must stamp g.sweep.gen == 1")
    local r1 = assert(roles_tbl[men[1]:id()], "fighter must receive sweep role")
    assert(r1.role == "sweep" and r1.sweep_gen == 1, "sweep role must carry sweep_gen == 1")
    local first_anchor = r1.anchor

    -- Teleport fighter onto anchor so execute_sweep enters scan (moving == false)
    local anchor_pos = utils.level_vertex_position(first_anchor)
    men[1].pos = vector():set(anchor_pos)
    local st1 = db.storage[men[1]:id()]
    st1.anchor = nil
    st1.vid = nil
    st1.sweep_gen = nil
    st1.sweep_scan_at = nil

    -- First execute_sweep initializes st.sweep_gen=1 and st.sweep_scan_at=t0
    run_execute_sweep(men[1], st1, r1, t0)
    assert(st1.sweep_gen == 1 and st1.sweep_scan_at == t0,
      "execute_sweep must record sweep_gen and sweep_scan_at on arrival")

    -- Advance 3500ms (>= 3400ms scan): execute_sweep appends focus to check.cleared and sets g.sweep_next = 0
    F.advance(3500)
    local t1 = F.time()
    run_execute_sweep(men[1], st1, r1, t1)
    assert(g.sweep.cleared and #g.sweep.cleared == 1 and g.sweep_next == 0,
      "3400ms scan must record cleared spot and trigger immediate sweep re-evaluation")

    -- Next FIGHT.sweep.update: all positions of foe1 are cleared -> MUST stop with retry=true and return false!
    local cont = FIGHT.sweep.update(men[1], st1, t1)
    assert(cont == false,
      "exhausted sweep MUST return false and NOT synchronously fall through into restarting the same sweep")
    assert(g.sweep == nil, "g.sweep must be cleared after exhausted stop")
    assert(g.sweep_retry and g.sweep_retry[foe1.id] == t1 + 30000,
      "exhausted sweep MUST engage 30s g.sweep_retry cooldown on target")
    assert(roles_tbl[men[1]:id()] == nil, "sweep roles must be released on stop")

    -- 2.5s later (still inside 30s retry): foe1 alone must NOT restart
    F.advance(2500)
    local t2 = F.time()
    assert(FIGHT.sweep.update(men[1], st1, t2) == false,
      "within 30s sweep_retry window, cleared target foe1 must NOT re-trigger sweep")

    -- If a DIFFERENT online enemy squad foe2 exists on the same base, next update cleanly picks foe2 (gen == 2)
    local foe2, fmen2 = F.enemies(x + 12, 6, 1)
    foe2.online = true
    foe2.smart_id = hid
    foe2.assigned_target_id = hid
    foe2.current_action = 1
    foe2.simulation_spot = "spot"
    foe2.m_game_vertex_id = 1
    fmen2[1].pos = V(x + 12, 6)
    foe2.position = V(x + 12, 6)
    senv.SIMBOARD.squads[foe2.id] = foe2
    F.advance(2500)
    local t3 = F.time()
    assert(FIGHT.sweep.update(men[1], st1, t3) == true,
      "different online enemy squad foe2 must still be swept while foe1 is on retry cooldown")
    assert(g.sweep and g.sweep.target == foe2.id and g.sweep.gen == 2,
      "new sweep on foe2 must advance sweep_gen to 2")

    -- Mid-sweep enemy goes offline -> stops cleanly with retry=true and returns false
    foe2.online = false
    F.advance(2500)
    local t4 = F.time()
    assert(FIGHT.sweep.update(men[1], st1, t4) == false,
      "mid-sweep enemy going offline must stop sweep cleanly")
    assert(g.sweep == nil and g.sweep_retry[foe2.id] == t4 + 30000,
      "mid-sweep offline stop must clear g.sweep and engage retry cooldown")

    -- After 30s retry expires for foe1, a new sweep session starts with gen == 3;
    -- even if st1 still holds the EXACT SAME anchor/vid and an old st1.sweep_scan_at,
    -- st1.sweep_gen ~= r.sweep_gen MUST reset st1.sweep_scan_at!
    senv.SIMBOARD.squads[foe2.id] = nil
    F.advance(31000)
    local t5 = F.time()
    assert(FIGHT.sweep.update(men[1], st1, t5) == true,
      "after 30s retry expires, foe1 can be swept in a new session")
    local r3 = assert(roles_tbl[men[1]:id()])
    assert(r3.sweep_gen == 3, "new sweep session must have sweep_gen == 3")
    -- Force identical anchor & stale sweep_scan_at from earlier session
    st1.anchor = r3.anchor
    st1.vid = r3.anchor
    st1.sweep_gen = 1
    st1.sweep_scan_at = t0
    men[1].pos = vector():set(utils.level_vertex_position(r3.anchor))
    run_execute_sweep(men[1], st1, r3, t5)
    assert(st1.sweep_gen == 3 and st1.sweep_scan_at == t5,
      "new sweep_gen on identical anchor MUST reset stale sweep_scan_at instead of firing immediate clear")
    assert(not g.sweep.cleared or #g.sweep.cleared == 0,
      "reset sweep_scan_at must prevent immediate 1-frame clearing on session restart")

    -- Multi-point online sweep (surviving member at another uncleared position, e.g., +20m away):
    -- MUST smoothly advance to the second member without stopping or setting sweep_retry!
    local foe3, fmen3 = F.enemies(x, 10, 2)
    foe3.online = true
    foe3.smart_id = hid
    foe3.assigned_target_id = hid
    foe3.current_action = 1
    foe3.simulation_spot = "spot"
    foe3.m_game_vertex_id = 1
    fmen3[1].pos = V(x, 10)
    fmen3[2].pos = V(x + 22, 18)
    foe3.position = V(x, 10)
    FIGHT.sweep.stop(atk, t5, false)
    g.sweep_retry = {}
    senv.SIMBOARD.squads = {[atk.id] = atk, [foe3.id] = foe3}
    F.advance(2500)
    local t6 = F.time()
    assert(FIGHT.sweep.update(men[1], st1, t6) == true, "multi-point sweep starts")
    g.sweep.cleared = {V(x, 10)}
    g.sweep_next = 0
    F.advance(2500)
    local t7 = F.time()
    assert(FIGHT.sweep.update(men[1], st1, t7) == true,
      "multi-point online sweep must keep running and advance to surviving uncleared member")
    assert(g.sweep and g.sweep.target == foe3.id and not (g.sweep_retry and g.sweep_retry[foe3.id]),
      "valid multi-point advancement must NOT engage sweep_retry")
    local r_multi = assert(roles_tbl[men[1]:id()])
    assert(r_multi.sweep_focus:distance_to(V(x + 22, 18)) < 1.0,
      "multi-point sweep focus must advance to second member's uncleared position")
  end)
  senv.level.map_has_object_spot, senv.gw_squad_roster, senv.game_graph, senv.SIMBOARD.squads =
    sv_spot, sv_ros, sv_gg, sv_board
  assert(ok, err)
end)

-- ============================================================================
-- 3. gw_squad_combat.squad_fighting_id exported global: false during idle/sweep,
--    true during active online engagement (including 1-member squads!).
-- ============================================================================
case("R38_3_squad_fighting_id_export_and_sweep_exclusion", function(x)
  assert(type(M.squad_fighting_id) == "function",
    "gw_squad_combat.squad_fighting_id MUST be exported")

  local sq1, men1 = F.squad("solo_csky", x, 0, 1, 0)
  local _, foes = F.enemies(x, 25, 1)
  local t0 = F.time()

  -- Idle 1-member squad -> false
  assert(M.squad_fighting_id(sq1.id, t0) == false, "idle squad must return false")

  -- Sweep role without visible enemy -> false
  roles_tbl[men1[1]:id()] = {role = "sweep", expire = t0 + 10000, sweep_squad = sq1.id}
  assert(M.squad_fighting_id(sq1.id, t0) == false, "sweep role without online enemy must return false")
  roles_tbl[men1[1]:id()] = nil

  -- 1-member squad actively seeing live online enemy -> true (even though squad_fighting(npc) skips self!)
  F.engage(men1, foes)
  assert(M.squad_fighting_id(sq1.id, t0) == true,
    "1-member squad actively seeing live enemy must return true from squad_fighting_id")

  -- Enemy dies -> false
  foes[1].dead = true
  assert(M.squad_fighting_id(sq1.id, t0 + 100) == false,
    "dead enemy must clear squad_fighting_id to false")

  -- Nil / unknown / released squad -> false
  assert(M.squad_fighting_id(nil, t0) == false, "nil squad_id must return false")
  assert(M.squad_fighting_id(9999999, t0) == false, "unknown squad_id must return false")
  sq1.__gw_released = true
  assert(M.squad_fighting_id(sq1.id, t0) == false, "released squad must return false")
end)

-- ============================================================================
-- 4. approach_commander cohort_wait: preserves sim_gather_pair (200m distant -> advance),
--    preserves R10 (<=120m + 15s cap), AND coordinates cross-flank peers at the objective!
-- ============================================================================
case("R38_4_approach_commander_cohort_wait_flanks_and_distant_compat", function(x)
  local senv = getfenv(M.approach_commander)
  local sv_gg, sv_board = senv.game_graph, senv.SIMBOARD.squads
  local ok, err = pcall(function()
    senv.game_graph = make_same_level_gg({[1] = 1, [2] = 2})

    -- Target base at (x, 100) with strong garrison
    local tid = F.fresh_id()
    local smart = {
      id = tid, is_smart = true, owning_faction = "bandit", position = V(x, 100),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "mar_south_hutor" end,
    }
    F.smarts[tid] = smart
    local def_sq = F.enemies(x, 100, 10)
    def_sq.smart_id = tid
    def_sq.current_action = 1

    -- (a) Cross-flank paired player-ordered squads:
    --     sq1 at (x, 0) (100m south of target), sq2 at (x, 200) (100m north of target).
    --     Distance between sq1 and sq2 is 200m (> 120m!), yet BOTH are within GATHER_START (110m) of target!
    local sq1, m1 = F.squad("flank_south", x, 0, 3, 0)
    local sq2, m2 = F.squad("flank_north", x, 200, 3, 0)
    for _, sq in ipairs({sq1, sq2}) do
      sq.assigned_target_id = tid
      sq.gw_order_target = tid
      sq.gw_order_at = F.time()
      sq.m_game_vertex_id = 1
    end
    -- Give sq2 a straggler so sq2 is still assembling
    m2[3].pos = V(x, 235)
    senv.SIMBOARD.squads = {[sq1.id] = sq1, [sq2.id] = sq2, [def_sq.id] = def_sq}

    local a1 = assert(M.approach_commander(sq1, m1[1], smart))
    assert(a1.phase == "gather" and a1.cohort_wait == true and a1.assembled == true,
      "cross-flank paired squad within GATHER_START of target must trigger cohort_wait (got phase=" ..
        tostring(a1.phase) .. " cohort_wait=" .. tostring(a1.cohort_wait) .. ")")

    local a2 = assert(M.approach_commander(sq2, m2[1], smart))
    assert(a2.phase == "gather" and a2.assembled == false, "sq2 with straggler gathers")

    -- Still holds while sq2 has straggler
    F.advance(2000)
    a1 = assert(M.approach_commander(sq1, m1[1], smart))
    assert(a1.phase == "gather", "sq1 waits briefly for cross-flank peer sq2 to finish assembling")

    -- Once sq2's straggler arrives and sq2 assembles, both launch together!
    m2[3].pos = vector():set(m2[1].pos)
    F.advance(500)
    a2 = assert(M.approach_commander(sq2, m2[1], smart))
    -- Either sq2 detects sq1 assembled and advances (launching sq1 on allies_advancing), or sq1 advances on cohort_assembled
    a1 = assert(M.approach_commander(sq1, m1[1], smart))
    assert(a1.phase == "advance" and a2.phase == "advance",
      "cross-flank peers must launch together once both assemble")

    -- (b) Distant trailing peer (200m behind sq1, 300m from target, NOT staging):
    --     MUST NOT trigger cohort_wait (preserves sim_gather_pair.lua!)
    approaches_tbl[sq1.id] = nil
    approaches_tbl[sq2.id] = nil
    local sq3, m3 = F.squad("lead_solo", x + 300, 0, 3, 0)
    local sq4, _ = F.squad("distant_rear", x + 300, -200, 3, 0)
    local tid2 = F.fresh_id()
    local smart2 = {
      id = tid2, is_smart = true, owning_faction = "bandit", position = V(x + 300, 100),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "mar_far_post" end,
    }
    F.smarts[tid2] = smart2
    local def2 = F.enemies(x + 300, 100, 10)
    def2.smart_id = tid2
    def2.current_action = 1
    for _, sq in ipairs({sq3, sq4}) do
      sq.assigned_target_id = tid2
      sq.gw_order_target = tid2
      sq.gw_order_at = F.time()
      sq.m_game_vertex_id = 1
    end
    senv.SIMBOARD.squads = {[sq3.id] = sq3, [sq4.id] = sq4, [def2.id] = def2}
    local a3 = assert(M.approach_commander(sq3, m3[1], smart2))
    assert(a3.phase == "advance" and not a3.cohort_wait,
      "assembled squad with distant peer 200m behind / 300m from target must advance immediately")
  end)
  senv.game_graph, senv.SIMBOARD.squads = sv_gg, sv_board
  assert(ok, err)
end)

-- ============================================================================
-- 5. sim_combat_manager: hysteresis limbo fix (arrived at target smart in
--    188-312m band), over(online) casualty-shift hysteresis, cross-level guard,
--    and preservation of R15/R28/online-enemy disband contracts.
-- ============================================================================
case("R38_5_sim_combat_manager_hysteresis_limbo_and_over_online_fix", function()
  local now = 500000
  local actor_pos = V(0, 0)
  local objects = {}
  local fighting_ids = {}
  local logs = {}

  local env = setmetatable({
    time_global = function() return now end,
    printf = function(fmt, ...) logs[#logs + 1] = string.format(fmt, ...) end,
    IsSquad = function(o) return type(o) == "table" and o.is_squad == true end,
    alife_object = function(id) return objects[id] end,
    db = {actor = {position = function() return actor_pos end}, storage = {}},
    alife = function() return {actor = function() return {position = actor_pos} end} end,
    game_graph = make_same_level_gg({[1] = 1, [2] = 2}),
    game_relations = {
      get_factions_community = function(a, b) return a == b and 1000 or -1000 end,
    },
    gw_squad_combat = {
      squad_fighting_id = function(id) return fighting_ids[id] == true end,
    },
    sim_squad = {
      player_order_protected = function(sq) return sq.gw_order_target ~= nil and sq.current_action == 0 end,
    },
    sim_offline_control = {
      ocs_power_table = {},
      calculate_squad_power = function(sq) return 30 + (sq:npc_count() * 10) end,
    },
    xr_combat_ignore = {},
  }, {__index = _G})
  -- Minimal LuaJIT class() helper matching X-Ray luabind
  env.class = function(name)
    local cls = {}
    cls.__index = cls
    setmetatable(cls, {
      __call = function(c, ...)
        local self = setmetatable({}, c)
        if c.__init then c.__init(self, ...) end
        return self
      end,
    })
    env[name] = cls
  end
  local chunk = assert(loadfile("gamedata/scripts/sim_combat_manager.script"))
  setfenv(chunk, env)
  chunk()

  local function mk_squad(id, name, comm, x, z, online, count, lvl)
    local members = {}
    for i = 1, count do members[i] = {id = id * 100 + i} end
    local sq = {
      id = id, is_squad = true, _name = name, comm = comm, online = online,
      position = V(x, z), m_game_vertex_id = lvl or 1, current_action = 0,
      members = members,
      name = function(s) return s._name end,
      get_squad_community = function(s) return s.comm end,
      npc_count = function(s) return #s.members end,
      squad_members = function(s)
        local i = 0
        return function() i = i + 1; return s.members[i] end
      end,
      remove_npc = function(s, mid)
        for i = 1, #s.members do
          if s.members[i].id == mid then table.remove(s.members, i); break end
        end
        if #s.members == 0 then s.__gw_released = true; objects[s.id] = nil end
      end,
    }
    objects[id] = sq
    return sq
  end

  local smart_hutor = {id = 500, position = V(265, 0), m_game_vertex_id = 1}
  local smart_far = {id = 501, position = V(900, 0), m_game_vertex_id = 1}
  local smart_other_lvl = {id = 502, position = V(200, 0), m_game_vertex_id = 2}
  objects[500], objects[501], objects[502] = smart_hutor, smart_far, smart_other_lvl

  local sq_on = mk_squad(24339, "csky_sim_squad_zelen24339", "csky", 200, 0, true, 4, 1)
  local sq_off = mk_squad(28258, "bandit_sim_squad_zelen28258", "bandit", 265, 9, false, 4, 1)

  -- (a) Preserved R15/R28: en-route player-ordered squad at 200m (far from target 501) -> FALSE
  sq_on.gw_order_target = 501
  sq_on.assigned_target_id = 501
  assert(env.mixed_pair_allowed(sq_on, sq_off) == false,
    "en-route player-ordered squad at 200m (<315m) must stay protected")

  -- (b) Cross-level coincidence guard: target 502 has same (200, 0) coords on level 2 -> FALSE!
  sq_on.gw_order_target = 502
  sq_on.assigned_target_id = 502
  assert(env.mixed_pair_allowed(sq_on, sq_off) == false,
    "cross-level target at coincidental coordinates must NOT count as arrived")

  -- (c) Marsh limbo fix: sq_on at 265m from actor, 9m from its own target smart 500 (on same level),
  --     facing offline garrison (or sim_offline_control's {online=false} probe) -> TRUE!
  sq_on.gw_order_target = 500
  sq_on.assigned_target_id = 500
  sq_on.position = V(265, 0)
  assert(env.mixed_pair_allowed(sq_on, {online = false}) == true,
    "arrived player-ordered online squad at 265m (>=188m) must pass sim_offline_control {online=false} probe")
  assert(env.mixed_pair_allowed(sq_on, sq_off) == true,
    "arrived player-ordered online squad at 265m must resolve offline garrison instead of deadlocking")

  -- Still blocked below online_distance (180m < 188m) before fight starts
  sq_on.position = V(180, 0)
  smart_hutor.position = V(180, 0)
  assert(env.mixed_pair_allowed(sq_on, sq_off) == false,
    "arrived squad inside online_distance (<188m) must NOT start offline fight")

  -- (d) over(online) oscillation fix (en-route casualty shift across 315m boundary):
  --     Register fight at 316m (>=315m), then shift squad.position back to 305m (within 250m hysteresis).
  --     simulate() MUST NOT disband("online")!
  sq_on.gw_order_target = 501
  sq_on.assigned_target_id = 501
  sq_on.position = V(316, 0)
  sq_off.position = V(320, 0)
  local cm = env.sim_combat_manager()
  cm:register(sq_on, sq_off.id)
  cm:register(sq_off, sq_on.id)
  assert(not cm.disbanded, "fight registered at 316m")

  -- Shift position back to 305m (simulating front-member death shifting centroid by 11m)
  sq_on.position = V(305, 0)
  now = now + 8000
  cm:simulate(sq_on)
  assert(not cm.disbanded,
    "casualty position shift from 316m to 305m (>=250m hysteresis) MUST NOT disband as over(online)")

  -- If player actually walks closer (< 250m for en-route), fight cleanly disbands("online")
  sq_on.position = V(240, 0)
  now = now + 1000
  cm:simulate(sq_on)
  assert(cm.disbanded == true, "closing below 250m hysteresis must cleanly disband en-route mixed fight")
  assert(logs[#logs]:find("over %(online%)"), "expected over (online) disband log")

  -- (e) Unconditional disband when enemy switches online OR squad_fighting_id turns true
  local sq_on2 = mk_squad(24340, "csky_2", "csky", 265, 0, true, 4, 1)
  local sq_off2 = mk_squad(28259, "bandit_2", "bandit", 265, 5, false, 4, 1)
  smart_hutor.position = V(265, 0)
  sq_on2.gw_order_target = 500
  sq_on2.assigned_target_id = 500
  local cm2 = env.sim_combat_manager()
  cm2:register(sq_on2, sq_off2.id)
  cm2:register(sq_off2, sq_on2.id)
  -- Active online combat detected by squad_fighting_id -> disbands immediately
  fighting_ids[sq_on2.id] = true
  cm2:simulate(sq_on2)
  assert(cm2.disbanded == true, "active online combat (squad_fighting_id==true) must disband mixed fight immediately")
  fighting_ids[sq_on2.id] = false

  -- Enemy switches online -> disbands immediately regardless of distance
  local cm3 = env.sim_combat_manager()
  cm3:register(sq_on2, sq_off2.id)
  cm3:register(sq_off2, sq_on2.id)
  sq_off2.online = true
  cm3:simulate(sq_on2)
  assert(cm3.disbanded == true, "offline enemy switching online must disband mixed fight immediately")
end)

-- ============================================================================
-- 6. Static invariants: pure UTF-8 + CRLF, exact col0 counts, OpenXRay +2 slots,
--    and clean LuaJIT compilation.
-- ============================================================================
case("R38_6_static_invariants_crlf_col0_ox2_and_syntax", function()
  local function read_all(p)
    local fh = assert(io.open(p, "rb"), "cannot open " .. p)
    local s = fh:read("*a")
    fh:close()
    return s
  end

  local specs = {
    {path = "gamedata/scripts/gw_squad_combat.script", expect_col0 = 181, max_ox2_file = 181, max_total = 183},
    {path = "gamedata/scripts/sim_combat_manager.script", max_total = 197},
    {path = "gamedata/scripts/xr_reach_task.script", expect_col0 = 29, max_total = 197},
  }
  for _, sp in ipairs(specs) do
    local src = read_all(sp.path)
    local crlf, bare_lf, bare_cr = 0, 0, 0
    for i = 1, #src do
      local b = src:byte(i)
      if b == 10 then
        if i > 1 and src:byte(i - 1) == 13 then crlf = crlf + 1 else bare_lf = bare_lf + 1 end
      elseif b == 13 then
        if i == #src or src:byte(i + 1) ~= 10 then bare_cr = bare_cr + 1 end
      end
    end
    assert(crlf > 0 and bare_lf == 0 and bare_cr == 0,
      string.format("%s not pure CRLF (crlf=%d bare_lf=%d bare_cr=%d)", sp.path, crlf, bare_lf, bare_cr))
    assert(loadstring(src, "@" .. sp.path), sp.path .. " failed loadstring")

    if sp.expect_col0 then
      local col0 = 0
      for line in src:gmatch("([^\r\n]*)\r\n") do
        if line:sub(1, 6) == "local " then col0 = col0 + 1 end
      end
      assert(col0 == sp.expect_col0,
        string.format("%s col0=%d expected %d", sp.path, col0, sp.expect_col0))
    end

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
    local ox2_file = total - 2
    assert(total <= sp.max_total,
      string.format("%s total=%d > max_total=%d", sp.path, total, sp.max_total))
    if sp.max_ox2_file then
      assert(ox2_file <= sp.max_ox2_file,
        string.format("%s ox2_file=%d > max_ox2_file=%d", sp.path, ox2_file, sp.max_ox2_file))
    end
    print(string.format("  %s: crlf=%d bare_lf=0 ox2=%d/%d", sp.path, crlf, total, sp.max_total))
  end
end)

print(string.format("ALL R38 MARSH SWEEP, GATHER & OFFLINE TESTS PASSED (%d/%d)", passed, passed))

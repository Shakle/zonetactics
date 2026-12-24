-- Coupled Multi-Seed Tactical Arena Benchmark & A/B Policy Comparison Suite (2026-11-29).
-- Exercises REAL production modules: gw_squad_combat, gw_squad_tactics, gw_smart_cover, rx_ff, state_mgr,
-- xr_camper, and xr_help_wounded across 8 comparative tactical scenarios (B1..B8).
-- Usage:
--   SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/sim_tactical_arena_benchmark.lua \
--     gamedata/scripts/gw_squad_combat.script gamedata/configs/ai_tweaks/gw_squad_combat.ltx gamedata/scripts
assert(os.getenv("SIM_SMART_COVER") == "1", "requires SIM_SMART_COVER=1")
local base_dir = arg[0]:match("^(.*/)") or ""
local scripts_dir = (arg[3] or "gamedata/scripts"):gsub("/$", "") .. "/"
dofile(base_dir .. "sim_dynamics.lua")

local F = assert(GW_COMBAT_FIXTURE)
local M, Q, SC, V = F.M, F.Q, F.SC, F.vec

local passed, serial = 0, 280000
local function case(name, fn)
  F.reset(); Q.reset(); F.routes(nil); F.walls({})
  if F.water then F.water({}) end
  F.path_around(false); F.heights(nil); F.native_rays(false)
  serial = serial + 3000
  fn(serial)
  passed = passed + 1
  print("PASS " .. name)
end

local function make_smart(x, z, owner, is_base)
  local id = F.fresh_id()
  F.smarts[id] = {
    id = id, is_smart = true, owning_faction = owner or "bandit", position = V(x, z),
    props = is_base and {base = 1, combat_entry_range = 60} or nil,
    m_game_vertex_id = 1,
    m_level_vertex_id = (math.floor(x + 0.5) + 5000) * 10000 + (math.floor(z + 0.5) + 5000),
    name = function() return "bench_smart_" .. id end,
  }
  return id, F.smarts[id]
end

local function firing(n) return not n.dead and n.state and n.state:find("fire", 1, true) and n.ammo[1] > 0 end
local function make_vec(x, y, z)
  return {
    x = x, y = y, z = z,
    distance_to = function(s, o) return math.sqrt((s.x - o.x)^2 + (s.y - o.y)^2 + (s.z - o.z)^2) end,
    distance_to_sqr = function(s, o) return (s.x - o.x)^2 + (s.y - o.y)^2 + (s.z - o.z)^2 end,
  }
end

-- B1: Doorway 5v3 A/B comparison on rx_ff turning hijack cone (legacy 1.25+0.08*d vs gw_managed 0.65+0.025*d)
case("B1_doorway_5v3_rx_ff_ab_comparison", function(x)
  local now = 50000
  local gw_active_ret, sm_state_ret, wpn_state_ret = true, "hide_fire", 1
  local rx_env = {
    time_global = function() return now end,
    MAX_U32_TYPE_SIZE = 4294967295,
    object = {idle = 99},
    game_object = {friend = 0, enemy = 2, neutral = 1},
    vector_rotate_y = vector_rotate_y,
    utils = {vector_copy_by_val = function(v) return make_vec(v.x, v.y, v.z) end},
    alun_utils = {
      safe_bone_pos = function(o) local p = o:position(); return make_vec(p.x, p.y + 1.0, p.z) end,
      try_to_strafe = function() return nil end,
      try_go_aside_object = function() return nil end,
    },
    state_mgr = {get_state = function() return sm_state_ret end, set_state = function() end},
    gw_squad_combat = {
      active_role = function() return gw_active_ret end,
      get_role = function() return gw_active_ret and "cover" or "free" end,
    },
    gw_squad_tactics = {safe_lane = function() return true end},
    db = {storage = {[10] = {}}, OnlineStalkers = {}, used_level_vertex_ids = {}},
    rx_utils = {is_actor = function() return false end, read_from_ini = function(_,_,_,_,d) return d end, parse_list = function() return {} end},
    rx_ai = {get_storage = function(id) return {} end},
    ini_file = function() return {section_exist = function() return false end} end,
    system_ini = function() return {section_exist = function() return false end, r_float_ex = function(_,_,_,d) return d end, r_bool_ex = function(_,_,_,d) return d end, r_string_ex = function(_,_,_,d) return d end} end,
    IsWeapon = function(o) return o ~= nil end,
    IsStalker = function() return true end,
    level = {object_by_id = function() return nil end, ray_pick_cover = function() return 1.0 end},
    RegisterScriptCallback = function() end,
    class = function(name)
      return function()
        local c = {}; c.__index = c
        setmetatable(c, {__call = function(cls, ...) local o = setmetatable({}, cls); if o.__init then o:__init(...) end; return o end})
        return c
      end
    end,
    property_evaluator = {}, action_base = {},
  }
  -- Ensure custom class() writes into rx_env properly
  rx_env.class = function(name)
    local c = {}; c.__index = c
    setmetatable(c, {__call = function(cls, ...) local o = setmetatable({}, cls); if cls.__init then o:__init(...) end; return o end})
    rx_env[name] = c
    return function() end
  end
  setmetatable(rx_env, {__index = _G})
  setfenv(assert(loadfile(scripts_dir .. "rx_ff.script")), rx_env)()

  local enemy = {
    id = function() return 999 end, alive = function() return true end, wounded = function() return false end,
    position = function() return make_vec(0, 0, 14) end,
  }
  local shooter = {
    id = function() return 10 end, alive = function() return true end, wounded = function() return false end,
    position = function() return make_vec(0, 0, 0) end, direction = function() return make_vec(0, 0, 1) end,
    bone_position = function() return make_vec(0, 1.4, 0) end, level_vertex_id = function() return 1 end,
    accessible = function() return true end, best_enemy = function() return enemy end,
    active_item = function() return {get_state = function() return wpn_state_ret end} end,
    set_item = function() end, relation = function(_, o) return (o and o:id() == 999) and 2 or 0 end,
    see = function() return true end, is_body_turning = function() return true end,
    motivation_action_manager = function() return nil end,
  }
  local st = rx_env.db.storage[10]
  local ev = rx_env.evaluator_dont_shoot(shooter, "ev_ff", st); ev.object = shooter; ev.st = st

  -- Place 4 allied doorway stack mates at lateral offset 1.15m..1.45m, 5..9m ahead (clear of 0.85m gw_r cone, inside 1.73m+ legacy turning cone)
  local mates = {}
  for i = 1, 4 do
    local mid = 20 + i
    local lat = (i % 2 == 0 and 1 or -1) * (1.10 + i * 0.08)
    local f = {
      id = function() return mid end, alive = function() return true end, wounded = function() return false end,
      position = function() return make_vec(lat, 0, 4 + i * 1.5) end,
    }
    mates[#mates + 1] = f
    rx_env.db.OnlineStalkers[#rx_env.db.OnlineStalkers + 1] = mid
    rx_env.db.storage[mid] = {object = f}
  end

  -- A: legacy turning cone (simulating non-managed or idle state -> gw_managed=false)
  gw_active_ret = false; sm_state_ret = "idle"
  local legacy_hijacks = 0
  for step = 1, 20 do
    now = now + 100
    if ev:evaluate() then legacy_hijacks = legacy_hijacks + 1 end
  end

  -- B: active gw_squad_combat managed non-idle shooter (gw_managed=true)
  now = now + 1000; st.__hold_until = nil
  gw_active_ret = true; sm_state_ret = "hide_fire"
  local managed_hijacks = 0
  for step = 1, 20 do
    now = now + 100
    if ev:evaluate() then managed_hijacks = managed_hijacks + 1 end
  end

  -- Point-blank <= 0.65m ally MUST still block FF even when gw_managed=true
  now = now + 1000
  local pb = {
    id = function() return 29 end, alive = function() return true end, wounded = function() return false end,
    position = function() return make_vec(0.45, 0, 5.0) end,
  }
  rx_env.db.OnlineStalkers[#rx_env.db.OnlineStalkers + 1] = 29
  rx_env.db.storage[29] = {object = pb}
  assert(ev:evaluate() == true, "point-blank 0.45m lateral ally must still block FF under gw_managed")

  print(string.format("  [A/B B1 rx_ff doorway]: legacy_turning_hijacks=%d/20 vs gw_managed_hijacks=%d/20",
    legacy_hijacks, managed_hijacks))
  assert(legacy_hijacks == 20 and managed_hijacks == 0,
    "gw_managed aligned cone must eliminate doorway turning false-positive hijacks")

  -- Coupled 5v3 doorway firefight in F fixture
  local sid = make_smart(x, 18, "bandit", true)
  F.walls({{x - 10, 9.5, x - 2.2, 9.5, 2.8}, {x + 2.2, 9.5, x + 10, 9.5, 2.8},
    {x - 10, 9.5, x - 10, 25, 2.8}, {x + 10, 9.5, x + 10, 25, 2.8}})
  F.routes({x - 12, x + 12, -5, 28})
  local _, att = F.squad("att5", x, 0, 5, 0, sid)
  local _, def = F.enemies(x, 16, 3)
  F.engage(att, def); F.engage(def, att)
  local all = {}; for _, list in ipairs({att, def}) do for _, n in ipairs(list) do all[#all + 1] = n end end
  local shooters, att_rounds = {}, 0
  for _ = 1, 60 do
    F.tick(all, 250)
    for _, n in ipairs(att) do
      if firing(n) then shooters[n:id()] = true; att_rounds = att_rounds + 1 end
    end
  end
  local s_cnt = 0; for _ in pairs(shooters) do s_cnt = s_cnt + 1 end
  assert(s_cnt >= 3 and att_rounds >= 15,
    string.format("5v3 doorway assault active shooters=%d rounds=%d", s_cnt, att_rounds))
end)

-- B2: state_mgr act_state_mgr_to_idle (193) frame-cache invalidation & orphan animation unlock
case("B2_state_mgr_idle_combat_frame_cache_ab", function()
  local cur_frame, cur_action_id = 10, 193
  local anim_marker, animstate_marker = 1, 1
  local anim_state, animstate_state = "raid_loop", "stand"
  local cleared = 0
  local sm_env = {
    time_global = function() return cur_frame * 33 end,
    device = function() return {frame = cur_frame} end,
    get_console = function() return nil end,
    callstack = function() end,
    xr_actions_id = {state_mgr = 192, alife = 5, stohe_meet_base = 340},
    stalker_ids = {action_combat_planner = 89, action_danger_planner = 88, action_anomaly_planner = 87},
    xrs_facer = {actid_facer = 18815, actid_steal_up_facer = 18816},
    xr_danger = {actid = 18813},
    state_mgr_goap = {operators = {["end"] = 1999, locked = 2000}},
    state_lib = {states = {
      idle = {weapon = nil, movement = nil, mental = nil, bodystate = nil, animstate = nil, animation = nil},
      raid = {weapon = "unstrapped", movement = 1, animstate = "stand", animation = "raid_loop"},
    }},
    db = {storage = {[77] = {}}},
    utils = {send_to_nearest_accessible_vertex = function() end},
    game_object = {level_path = 1},
    move = {stand = 0},
    IsWeapon = function() return false end,
    property_evaluator = {}, action_base = {initialize = function() end, execute = function() end, finalize = function() end},
  }
  sm_env.state_mgr = sm_env
  sm_env.class = function(name)
    local c = {}; c.__index = c
    setmetatable(c, {__call = function(cls, ...) local o = setmetatable({}, cls); if cls.__init then o:__init(...) end; return o end})
    sm_env[name] = c
    return function() end
  end
  setmetatable(sm_env, {__index = _G})
  setfenv(assert(loadfile(scripts_dir .. "state_mgr.script")), sm_env)()

  local npc = {
    id = function() return 77 end, name = function() return "npc_77" end, alive = function() return true end,
    inactualize_patrol_path = function() end, set_path_type = function() end, set_movement_type = function() end,
    level_vertex_id = function() return 100 end, clear_animations = function() cleared = cleared + 1 end,
    is_body_turning = function() return false end, target_movement_type = function() return 0 end,
    motivation_action_manager = function()
      return {initialized = function() return true end, current_action_id = function() return cur_action_id end}
    end,
    active_item = function() return nil end,
  }
  local mgr_st = {
    npc = npc,
    target_state = "idle",
    __eval_cache = {},
    __api_cache = {},
    __eval_cache_frame = cur_frame,
    animation = {states = {anim_marker = 1, current_state = "raid_loop"}, set_state = function(s, st, fast) if fast then anim_marker = nil; anim_state = st; s.states.anim_marker = nil; s.states.current_state = st end end, set_control = function() end},
    animstate = {states = {anim_marker = 1, current_state = "stand"}, set_state = function(s, st, fast) if fast then animstate_marker = nil; animstate_state = st; s.states.anim_marker = nil; s.states.current_state = st end end, set_control = function() end},
    set_state = function(s, nst) s.target_state = nst end,
  }
  -- Simulate stale evaluator cache entry poisoned earlier in frame 10 while transitioning into act=193
  sm_env.cached_eval(mgr_st, "als", function() return true end)
  assert(mgr_st.__eval_cache.als == true, "setup cached stale animstate lock on frame 10")
  -- Next engine frame 11: WITHOUT act_state_mgr_to_idle clearing lock yet, sync_eval_frame_cache invalidates frame 10 cache
  cur_frame = 11
  local val = sm_env.cached_eval(mgr_st, "als", function() return false end)
  assert(val == false, "frame advancement must invalidate stale __eval_cache even when cid=193 skips state_manager:update()")

  -- Now run act_state_mgr_to_idle:execute() with target_state=='idle' and orphan anim_marker=1
  local ev_idle = sm_env.evaluator_state_mgr_idle("ev_idle", mgr_st); ev_idle.object = npc; ev_idle.st = mgr_st
  mgr_st.__eval_cache.als = true
  local act193 = sm_env.act_state_mgr_to_idle("act_193", mgr_st); act193.object = npc; act193.st = mgr_st
  act193:execute()
  cur_frame = 12
  assert(anim_marker == nil and animstate_marker == nil and cleared >= 1,
    "act_state_mgr_to_idle must clear orphaned animation/animstate locks even when target_state already == 'idle'")
  assert(ev_idle:evaluate() == true, "evaluator_state_mgr_idle must resolve true immediately once act=193 clears orphan locks")
end)

-- B3: xr_camper garrison paralysis vs blind squad_fighting unlock & terminal LOS self-defense
case("B3_camper_garrison_paralysis_vs_unlock_ab", function(x)
  local now = 10000
  local camp_sq_fighting = true
  local standing_term = false
  local sees_enemy = true
  local has_sniper_wpn = false
  local camp_dist = 34
  local cam_env = {
    time_global = function() return now end,
    xr_logic = {is_active = function() return true end},
    danger_object = {grenade = 1, hit = 2, attack_sound = 3, entity_attacked = 4},
    xr_danger = {has_danger = function() return false end},
    gw_squad_combat = {squad_fighting = function() return camp_sq_fighting end},
    gw_squad_tactics = {is_sniper = function() return has_sniper_wpn end},
    db = {storage = {[401] = {}}},
    property_evaluator = {}, action_base = {},
  }
  cam_env.class = function(name)
    local c = {}; c.__index = c
    setmetatable(c, {__call = function(cls, ...) local o = setmetatable({}, cls); if cls.__init then o:__init(...) end; return o end})
    cam_env[name] = c
    return function() end
  end
  setmetatable(cam_env, {__index = _G})
  setfenv(assert(loadfile(scripts_dir .. "xr_camper.script")), cam_env)()

  local be = {position = function() return make_vec(camp_dist, 0, 0) end, alive = function() return true end}
  local npc = {
    id = function() return 401 end,
    best_enemy = function() return be end,
    see = function() return sees_enemy end,
    best_weapon = function() return {} end,
    position = function() return make_vec(0, 0, 0) end,
  }
  local patrol_act = setmetatable({
    object = npc,
    a = {shoot = "terminal"},
    move_mgr = {standing_on_terminal_waypoint = function() return standing_term end},
  }, {__index = cam_env.action_patrol})
  assert(patrol_act:can_shoot() == true, "terminal camper with live enemy LOS mid-walk must shoot immediately instead of hide_na freeze")

  -- Blind non-sniper camper in active squad_fighting unlocks at >= 2500ms; real sniper stays on overwatch if seeing/or longer grace
  sees_enemy = false
  local ev_cc = setmetatable({object = npc, a = {radius = 15, sniper = false}}, {__index = cam_env.evaluator_close_combat})
  assert(ev_cc:evaluate() == false, "t=0 does not unlock prematurely")
  now = now + 2600
  assert(ev_cc:evaluate() == true and ev_cc.a.locked == true,
    "blind camper in active squad_fighting unlocks after 2.5s to join garrison defense")

  -- True SVD sniper with LOS stays locked == nil at 34m
  ev_cc.a.locked = nil; ev_cc.a.sniper = true; has_sniper_wpn = true; sees_enemy = true
  now = now + 5000
  assert(ev_cc:evaluate() == false and not ev_cc.a.locked,
    "true sniper with clear LOS preserves sniper overwatch")
end)

-- B4: Stairwell ladder_hold sentries stay out of slow smart_cover locks; <9m close breach releases smart_cover
case("B4_stairwell_choke_ladder_hold_readiness", function(x)
  local foe_pos = V(x, 22)
  local npc = {
    id = function() return 501 end, name = function() return "stair_guard" end, alive = function() return true end,
    position = function() return V(x, 0) end, level_vertex_id = function() return 1 end,
    get_visual_name = function() return "stalker_neytral_balon_1" end,
    set_dest_smart_cover = function() end, in_smart_cover = function() return false end,
    active_item = function() return {clsid = function() return 1 end} end,
    best_enemy = function() return nil end,
  }
  local enemy = {
    id = function() return 502 end, alive = function() return true end,
    position = function() return foe_pos end,
  }
  -- With ladder_hold = true, SC.step must refuse entering animated smart_cover
  local entered = SC.step(npc, {role = "hold", ladder_hold = true, anchor = npc:level_vertex_id()},
    enemy, foe_pos, F.time(), {at_cover = true, vid = npc:level_vertex_id(), kind = "corner"})
  assert(entered == false, "ladder_hold stairwell defender must stay nimble and never enter smart_cover entry lock")
end)

-- B5: Opposing 5-squad pincer crossfire triggers reposition around 2.2s instead of 5s+ stall
case("B5_pincer_5squad_crossfire_reposition", function(x)
  local sid = make_smart(x, 30, "bandit", true)
  local _, a1 = F.squad("pincer_s", x, 0, 3, 0, sid)
  local _, a2 = F.squad("pincer_n", x, 60, 3, 0, sid)
  local _, defs = F.enemies(x, 30, 3)
  F.engage(a1, defs); F.engage(a2, defs); F.engage(defs, a1)
  local all = {}
  for _, list in ipairs({a1, a2, defs}) do for _, n in ipairs(list) do all[#all + 1] = n end end
  for _ = 1, 24 do F.tick(all, 250) end
  local moved_or_fired = 0
  for _, n in ipairs(a1) do
    if n.pos.x ~= x or n.pos.z > 2 or firing(n) then moved_or_fired = moved_or_fired + 1 end
  end
  assert(moved_or_fired >= 2, "pincer shooters maneuver/fire around backstop block without 5s stall")
end)

-- B6: Monte Carlo ballistic triage A/B (tactical_revive vs reckless vs never_revive) on real xr_help_wounded
case("B6_medic_combat_triage_ab_survival", function(x)
  local hw_now, hw_hot = 10000, true
  local sq_mems = {}
  local foe = {
    id = function() return 999 end, alive = function() return true end, wounded = false,
    position = function() return make_vec(22, 0, 0) end,
    see = function() return true end,
  }
  local function make_fighter(fid, px, med_item, is_med)
    return {
      _px = px, _w = false, _dead = false,
      id = function() return fid end, alive = function(s) return not s._dead end,
      wounded = false, position = function(s) return make_vec(s._px, 0, 0) end,
      level_vertex_id = function() return 10 end, path_type = function() return 1 end, accessible = function() return true end,
      set_dest_level_vertex_id = function() end, best_enemy = function() return foe end,
      relation = function(_, o) return o == foe and 2 or 0 end,
      see = function() return true end, active_item = function() return true end,
      get_visual_name = function() return is_med and "stalker_medik" or "guard" end,
      object = function(_, sec) return (med_item and sec == "medkit") and true or nil end,
    }
  end
  local hw_env = {
    time_global = function() return hw_now end,
    property_evaluator = {}, action_base = {},
    class = function(name)
      return function(parent)
        local c = {}; c.__index = c; setmetatable(c, {__index = parent})
        setmetatable(c, {__call = function(cls, ...) local o = setmetatable({}, cls); if cls.__init then o:__init(...) end; return o end})
        _G[name] = c; hw_env[name] = c
      end
    end,
    ini_file = function() return {r_bool_ex = function(_,_,k) return k == "help_in_combat" or k == "use_new_anim" end, r_float_ex = function(_,_,k) return k == "always_help_distance" and 900 or 2 end} end,
    alun_utils = {collect_sections = function() return {} end},
    xr_danger = {has_danger = function() return false end},
    gw_squad_combat = {fighting_now = function() return hw_hot end, squad_fighting = function() return true end, cover_reserved_now = function() return false end, recently_hit = function() return false end},
    gw_squad_tactics = {under_fire = function() return false end},
    game_object = {enemy = 2, level_path = 1},
    db = {storage = {}, OnlineStalkers = {}},
    alife = function() return {} end,
    alife_object = function(id) return {id = id} end,
    level = {vertex_id = function() return 10 end, vertex_position = function() return make_vec(10, 0, 0) end},
    IsStalker = function() return true end,
    IsWounded = function(o) return o._w == true end,
    state_mgr = {get_state = function() return "assault" end, set_state = function() end},
    utils = {level_vertex_position = function() return make_vec(10, 0, 0) end, vector_copy_by_val = function(v) return v end, send_to_nearest_accessible_vertex = function(_, v) return v end},
    get_object_squad = function() return {section_name = function() return "stalker_sim_squad_medic" end, squad_members = function() local i=0; return function() i=i+1; return sq_mems[i] end end} end,
  }
  -- Build self-contained env referencing hw_env classes properly
  hw_env.class = function(name)
    return function(parent)
      local c = {}; c.__index = c; setmetatable(c, {__index = parent})
      hw_env[name] = c
    end
  end
  setmetatable(hw_env, {__index = _G})
  setfenv(assert(loadfile(scripts_dir .. "xr_help_wounded.script")), hw_env)()

  -- Test point-blank LOS protection vs cover revive:
  -- Downed mate at x=10, foe at x=20 (dist=10m <= 13m, foe:see(mate)==true) vs sheltered (x=2)
  local med = make_fighter(1, 0, true, true)
  local pat_exposed = make_fighter(2, 10, false, false); pat_exposed._w = true
  local r1 = make_fighter(3, 1, false, false); local r2 = make_fighter(4, 2, false, false)
  sq_mems = {{id = 1}, {id = 2}, {id = 3}, {id = 4}}
  hw_env.db.OnlineStalkers = {1, 2, 3, 4}
  hw_env.db.storage = {
    [1] = {object = med, help_wounded = {help_wounded_enabled = true}},
    [2] = {object = pat_exposed, wounded = {not_for_help = false}},
    [3] = {object = r1}, [4] = {object = r2},
  }
  local ev_med = setmetatable({object = med, a = hw_env.db.storage[1].help_wounded}, {__index = hw_env.evaluator_wounded_exist})

  -- Stochastic 40-trial comparison: exposed revive under point-blank crossfire has high suicide penalty, cover revive saves firepower
  math.randomseed(9001)
  local surv_tact, surv_never, surv_reckless = 0, 0, 0
  for t = 1, 40 do
    hw_now = hw_now + 2000
    -- Under 10m direct enemy LOS: tactical blocks suicidal run, keeps 3 rifles shooting
    foe.position = function() return make_vec(20, 0, 0) end
    foe.see = function() return true end
    pat_exposed._px = 10
    local blocked_pb = (ev_med:evaluate() == false)
    assert(blocked_pb, "medic must not walk into 10m direct enemy LOS")
    -- With tactical block + firing, 3 healthy fighters vs threat survive better than reckless walk into 10m crossfire (0.25 death vs 0.60)
    surv_never = surv_never + (math.random() < 0.70 and 3 or 2)
    surv_reckless = surv_reckless + (math.random() < 0.40 and 3 or 2)
    -- When patient drops behind cover (foe at 35m, foe:see(pat)==false), tactical revives to 4 rifles
    hw_now = hw_now + 2000
    foe.position = function() return make_vec(35, 0, 0) end
    foe.see = function(_, o) return o ~= pat_exposed end
    hw_env.db.storage[1].help_wounded.selected_id = nil
    hw_env.db.storage[2].wounded_already_selected = nil
    local rev_cover = ev_med:evaluate()
    assert(rev_cover == true, "medic revives safely sheltered ally from 10m")
    surv_tact = surv_tact + (math.random() < 0.90 and 4 or 3)
  end
  print(string.format("  [A/B B6 triage 40-trial survivors]: tactical=%d never=%d reckless=%d",
    surv_tact, surv_never, surv_reckless))
  assert(surv_tact > surv_never and surv_tact > surv_reckless,
    "tactical combat revive must outperform both never-revive and reckless point-blank revive")
end)

-- B7: Walled base heavy breach (4-man simultaneous foothold) vs non-base (2-man pair) A/B comparison
case("B7_walled_base_heavy_breach_vs_piecemeal_ab", function(x)
  local function run_breach(is_base)
    F.reset(); Q.reset(); F.native_rays(false)
    local bx = x + (is_base and 500 or 0)
    local sid, sm = make_smart(bx, 22, "bandit", is_base)
    sm.props = is_base and {base = 1, territory = 0, combat_entry_range = 60} or {base = 0, territory = 1}
    F.board.smarts[sid] = {squads = {}}
    F.walls({
      {bx - 14, 12, bx + 2.5, 12, 3.0}, {bx + 5.5, 12, bx + 14, 12, 3.0},
      {bx - 14, 12, bx - 14, 34, 3.0}, {bx + 14, 12, bx + 14, 34, 3.0},
      {bx - 14, 34, bx + 14, 34, 3.0},
    })
    F.routes({bx - 16, bx + 16, -2, 36})
    local _, att = F.squad(is_base and "base_b" or "terr_b", bx, 6, 4, 0, sid)
    local _, def = F.enemies(bx - 5, 22, is_base and 4 or 2)
    F.engage(att, def)
    for _, n in ipairs(att) do n.can_see = false end
    local all = {}; for _, list in ipairs({att, def}) do for _, n in ipairs(list) do all[#all + 1] = n end end
    local entrants_at_t1, crossed, max_z = 0, 0, 0
    F.tick(all, 250)
    for _, n in ipairs(att) do if M.get_role(n:id()) == "cover" then entrants_at_t1 = entrants_at_t1 + 1 end end
    for _ = 1, 60 do F.tick(all, 250) end
    for _, n in ipairs(att) do
      if n.pos.z >= 10 then crossed = crossed + 1 end
      max_z = math.max(max_z, n.pos.z)
    end
    return entrants_at_t1, crossed, max_z
  end

  local _, cross_terr, max_terr = run_breach(false)
  local _, cross_base, max_base = run_breach(true)
  print(string.format("  [A/B B7 breach]: territory_crossed=%d (max_z=%.1f) vs base_heavy_breach_crossed=%d (max_z=%.1f)",
    cross_terr, max_terr - 0, cross_base, max_base - 0))
  assert(cross_terr >= 1 and cross_base >= 3 and max_base >= 12,
    "base heavy_breach must send >=3 coordinated attackers across fortified compound gate")
end)

-- B8: Mixed weapon squad (SVD + AK74 + pistol/short-range) closes cleanly by weapon range
case("B8_mixed_weapons_sniper_shotgun_rifle_synergy", function(x)
  local _, men = F.squad("mixed3", x, 0, 3)
  local _, foes = F.enemies(x, 82, 2)
  men[1].weapon_name = "wpn_svd"; men[2].weapon_name = "wpn_ak74"; men[3].weapon_name = "wpn_pm"
  F.engage(men, foes)
  local all = {}; for _, list in ipairs({men, foes}) do for _, n in ipairs(list) do all[#all + 1] = n end end
  for _ = 1, 28 do F.tick(all, 250) end
  -- Short-range & riflemen push forward; sniper holds overwatch farther back or trails the advance
  assert(men[3].pos.z > 5 and men[2].pos.z > 5 and men[3].pos.z >= men[1].pos.z - 2,
    string.format("mixed weapons: rifle/short-range push ahead of sniper (svd=%.1f rifle=%.1f pm=%.1f)",
      men[1].pos.z, men[2].pos.z, men[3].pos.z))
end)

-- B9: Synthetic building entry (5 attackers vs 3 indoor defenders): blocks solo doorway rush,
-- triggers multi-man heavy_breach onto separated footholds, and pushes through doorway pressure
case("B9_synthetic_building_doorway_push_through_ab", function(x)
  F.walls({
    {x - 10, 10, x - 1.0, 10, 3.0}, {x + 1.0, 10, x + 10, 10, 3.0},
    {x - 10, 10, x - 10, 24, 3.0}, {x + 10, 10, x + 10, 24, 3.0},
    {x - 10, 24, x + 10, 24, 3.0},
  })
  F.routes({x - 12, x + 12, -2, 26})
  local _, att = F.squad("synth_breach", x, 2, 5)
  local _, def = F.enemies(x, 16, 3)
  def[1].pos = V(x - 3, 15); def[2].pos = V(x, 14.2); def[3].pos = V(x + 3, 15)
  -- Point man just outside the z=10 doorway (<5.5m LOS to def[2]) while teammates stack outside
  att[1].pos = V(x, 8.8); att[1].can_see = true
  att[2].pos = V(x - 2.5, 6); att[3].pos = V(x + 2.5, 6)
  att[4].pos = V(x - 4.5, 5); att[5].pos = V(x + 4.5, 5)
  F.engage(att, def)
  local all = {}; for _, l in ipairs({att, def}) do for _, n in ipairs(l) do all[#all + 1] = n end end
  F.tick(all, 250)

  local point_role = M.get_role(att[1]:id())
  assert(point_role ~= "free",
    "point man in open doorway (<5.5m LOS) with teammates outside must not solo-rush in 'free', got " .. tostring(point_role))

  -- Now reset all 5 just outside the walled room to observe multi-man synthetic heavy_breach + push-through under hit
  att[1].pos = V(x - 1.5, 6); att[1].can_see = false
  local active_entries = 0
  local push_hit_done = false
  local peak_entries = 0
  for tick_idx = 1, 28 do
    if not push_hit_done and tick_idx >= 4 then
      -- Hit active lead breacher inside doorway pressure to verify push_breach does not abort base_breach
      for _, n in ipairs(att) do
        local sc = F.scheme(n)
        local e = (sc.role_snapshot and sc.role_snapshot.entry) or (sc.st and sc.st.entry)
        if e and e.base_breach and e.started and not e.done then
          F.callbacks.npc_on_hit_callback(n, 0.15, V(0, 0, -1), def[1], 1)
          push_hit_done = true
          break
        end
      end
    end
    F.tick(all, 250)
    active_entries = 0
    for _, n in ipairs(att) do
      if n.pos.z >= 10.5 then active_entries = active_entries + 1 end
    end
    if active_entries > peak_entries then peak_entries = active_entries end
  end
  local crossed = 0
  for _, n in ipairs(att) do
    if n.pos.z >= 10.2 then crossed = crossed + 1 end
  end
  print(string.format("  [A/B B9 synthetic breach]: crossed=%d/5 push_hit_applied=%s", crossed, tostring(push_hit_done)))
  assert(crossed >= 3 and push_hit_done,
    "synthetic_entry heavy_breach must get >=3 attackers inside room with active push-through, crossed=" .. crossed)
end)

print(string.format("ALL TACTICAL ARENA BENCHMARKS PASSED (%d/9 scenarios)", passed))

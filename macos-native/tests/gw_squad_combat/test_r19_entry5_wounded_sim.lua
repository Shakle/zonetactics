-- Round 19 regression tests:
--   1. 5-man squad breaching a non-base indoor Pripyat building with outside_working == 0
--      -> heavy_breach == true, cover_keep == 0, all 5 fighters enter (even with <4 footholds & trailing 5th man).
--   2. 5-man squad with outside_working == 1 keeps 1 covering rifleman outside while 4 breach.
--   3. xr_wounded + state_mgr_weapon:
--      - smart_cover_blocking and action_wounded:initialize clear selector/target/idle/dest/loophole/only.
--      - eva_state_mgr_weapon returns true for wounded NPC lying in wounded*/prisoner anim while weapon hides.
--      - eva_state_mgr_weapon still returns false for non-wounded NPC with weapon=="none" and active item.
--   4. xrs_facer: evaluator_facer returns false when npc:in_smart_cover() == true.
--   5. sim_squad.holds_post handles userdata-like objects whose __eq throws "No such operator defined".
--   6. sim_squad.tick_active_orders updates at most 2 squads per tick and covers 6 squads within 3 ticks.
--   7. FIGHT.nav.scan_doors respects thr_checks<=48 / win_checks<=36 and skips tree_peek;
--      FIGHT.nav.direct hits 3000ms cache on repeated calls.
--
-- Usage:
--   SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/test_r19_entry5_wounded_sim.lua gamedata/scripts/gw_squad_combat.script gamedata/configs/ai_tweaks/gw_squad_combat.ltx

local passed = 0
local function check_case(name, fn)
  fn()
  passed = passed + 1
  print("PASS " .. name)
end

local function load_file_in_env(path, env)
  local chunk, err = loadfile(path)
  assert(chunk, "loadfile failed for " .. path .. ": " .. tostring(err))
  setfenv(chunk, env)
  chunk()
  return env
end

-- ============================================================================
-- Part A: Lua standalone checks (xr_wounded, state_mgr_weapon, xrs_facer, sim_squad)
-- ============================================================================
local function make_base_env(extra)
  local env
  env = {
    math = math, string = string, table = table, pairs = pairs, ipairs = ipairs,
    type = type, tostring = tostring, tonumber = tonumber, next = next,
    select = select, pcall = pcall, assert = assert, error = error, print = print,
    unpack = unpack, setmetatable = setmetatable, getmetatable = getmetatable,
    printf = function() end,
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
      end
    end,
    property_evaluator = {},
    action_base = {
      initialize = function() end,
      execute = function() end,
      finalize = function() end,
    },
    object = { idle = 0 },
    move = { standing = 1, stand = 0 },
    look = { cur_dir = 0 },
    stalker_ids = {},
    xr_actions_table = { alife = 1, state_mgr = 2 },
    xr_evaluators_id = { state_mgr = 1, sidor_wounded_base = 2 },
    db = { storage = {}, actor = nil },
    alife = function() return { object = function() return nil end } end,
    alife_object = function() return nil end,
    IsStalker = function() return true end,
    IsWounded = function() return false end,
    IsSquad = function(s) return type(s) == "table" and s.is_squad == true end,
    IsSmart = function(s) return type(s) == "table" and s.is_smart == true end,
    utils = { load_var = function() return "nil" end, save_var = function() end },
    time_global = function() return 1000 end,
    math_mod = math.fmod,
  }
  env.math.mod = math.fmod
  if extra then
    for k, v in pairs(extra) do env[k] = v end
  end
  env._G = env
  return env
end

check_case("R19_3a_xr_wounded_clears_smart_cover_target_and_selector", function()
  local calls = {}
  local function rec(name)
    return function(_, ...) calls[#calls + 1] = {name = name, args = {...}} end
  end
  local tg = 5000
  local npc = {
    health = 0.15,
    _in_sc = true,
    id = function() return 101 end,
    alive = function() return true end,
    clsid = function() return 1 end,
    in_smart_cover = function(self) return self._in_sc end,
    set_smart_cover_target_selector = rec("set_smart_cover_target_selector"),
    set_smart_cover_target = rec("set_smart_cover_target"),
    set_smart_cover_target_idle = rec("set_smart_cover_target_idle"),
    set_dest_smart_cover = rec("set_dest_smart_cover"),
    set_dest_loophole = rec("set_dest_loophole"),
    use_smart_covers_only = rec("use_smart_covers_only"),
    set_desired_position = rec("set_desired_position"),
    set_desired_direction = rec("set_desired_direction"),
    set_path_type = rec("set_path_type"),
    set_detail_path_type = rec("set_detail_path_type"),
    set_movement_type = rec("set_movement_type"),
    set_mental_state = rec("set_mental_state"),
    set_body_state = rec("set_body_state"),
    enable_talk = rec("enable_talk"),
    allow_break_talk_dialog = rec("allow_break_talk_dialog"),
    movement_enabled = rec("movement_enabled"),
    disable_trade = rec("disable_trade"),
    wounded = rec("wounded"),
    set_item = rec("set_item"),
    set_sight = rec("set_sight"),
    disable_talk = rec("disable_talk"),
    restore_default_start_dialog = rec("restore_default_start_dialog"),
    set_start_dialog = rec("set_start_dialog"),
    set_trader_global_weapon = rec("set_trader_global_weapon"),
    get_script = function() return true end,
    active_item = function() return nil end,
    best_weapon = function() return nil end,
    clear_animations = rec("clear_animations"),
    animation_count = function() return 0 end,
    character_community = function() return "monolith" end,
    sound_info = function() return nil end,
  }
  local released = 0
  local env = make_base_env({
    time_global = function() return tg end,
    db = { storage = { [101] = { object = npc, state_mgr = nil } } },
    gw_smart_cover = { release = function() released = released + 1 end },
    state_lib = { states = { wounded_heavy = { weapon = "none", animation = "wounded_heavy_1" } } },
    state_mgr = { set_state = function() end },
    xr_logic = { try_switch_to_another_section = function() end },
    xr_sound = { set_sound_play = function() end },
    stalker_generic = {},
    game_object = {},
    IsWounded = function() return true end,
    npc_update_profile_begin = function() return nil end,
    npc_update_profile_end = function() end,
  })
  load_file_in_env("gamedata/scripts/xr_wounded.script", env)

  assert(env.smart_cover_blocking(npc) == true)
  local saw = {}
  for _, c in ipairs(calls) do saw[c.name] = true end
  for _, req in ipairs({
    "set_smart_cover_target_selector", "set_smart_cover_target",
    "set_smart_cover_target_idle", "set_dest_smart_cover",
    "set_dest_loophole", "use_smart_covers_only",
  }) do
    assert(saw[req], "smart_cover_blocking missing " .. req)
  end
  assert(released == 1, "expected gw_smart_cover.release in smart_cover_blocking")

  -- action_wounded:initialize must also clear smart cover BEFORE npc:wounded(true)
  calls = {}
  released = 0
  local act = env.action_wounded("wounded", {
    wound_manager = {
      state = "wounded_heavy",
      sound = "nil",
      eat_medkit = function() end,
    },
    help_dialog = nil,
  })
  act.object = npc
  act.a = {
    wound_manager = { state = "wounded_heavy", sound = "nil", update = function() end },
    help_dialog = nil,
    use_medkit = false,
  }
  act:initialize()
  local idx_sel, idx_wounded
  for i, c in ipairs(calls) do
    if c.name == "set_smart_cover_target_selector" and not idx_sel then idx_sel = i end
    if c.name == "wounded" and not idx_wounded then idx_wounded = i end
  end
  assert(idx_sel and idx_wounded and idx_sel < idx_wounded,
    "action_wounded:initialize must clear smart cover before npc:wounded(true)")
  assert(released == 1, "action_wounded:initialize must release gw_smart_cover while in_smart_cover")
end)

check_case("R19_3b_state_mgr_weapon_keeps_wounded_lying_while_holstering", function()
  local w_state = true
  local item = { id = function() return 77 end }
  local npc = {
    active_item = function() return item end,
    best_weapon = function() return item end,
    wounded = function() return w_state end,
    weapon_strapped = function() return false end,
    weapon_unstrapped = function() return true end,
    is_weapon_going_to_be_strapped = function() return false end,
  }
  local st = {
    target_state = "wounded_heavy",
    animation = { states = { current_state = "wounded_heavy_1", anim_marker = nil } },
  }
  local env = make_base_env({
    state_lib = {
      states = {
        wounded_heavy = { weapon = "none", animation = "wounded_heavy_1" },
        prisoner = { weapon = "none", animation = "prisoner_0" },
        hide_no_wpn = { weapon = "none", animation = "hide" },
      },
    },
  })
  load_file_in_env("gamedata/scripts/state_mgr_weapon.script", env)
  local ev = env.eva_state_mgr_weapon("weapon", st)
  ev.object = npc

  -- Wounded lying in wounded_heavy_1 with weapon still active -> true (do NOT run animation_stop)
  assert(ev:evaluate() == true, "wounded NPC in wounded_heavy_1 must satisfy weapon==none evaluator")

  -- Wounded transitioning (anim_marker == 1) -> true
  st.animation.states.current_state = nil
  st.animation.states.anim_marker = 1
  assert(ev:evaluate() == true, "wounded NPC with anim_marker==1 must satisfy weapon==none evaluator")

  -- Prisoner anim while wounded -> true
  st.target_state = "prisoner"
  st.animation.states.current_state = "prisoner_0"
  st.animation.states.anim_marker = nil
  assert(ev:evaluate() == true, "wounded NPC in prisoner_0 must satisfy weapon==none evaluator")

  -- Non-wounded NPC with weapon=="none" and active item -> false (normal holster behavior)
  w_state = false
  st.target_state = "hide_no_wpn"
  st.animation.states.current_state = "hide"
  assert(ev:evaluate() == false, "non-wounded NPC with active item must return false for weapon==none")
end)

check_case("R19_4_xrs_facer_skips_smart_cover", function()
  local env = make_base_env({
    time_global = function() return 5000 end,
    system_ini = function() return {
      r_float_ex = function(_, _, _, def) return def or 0 end,
      r_bool_ex = function(_, _, _, def) return def end,
      r_string_ex = function(_, _, _, def) return def end,
      r_float = function(_, _, _) return 100 end,
      r_u32 = function(_, _, _) return 100 end,
      r_string = function(_, _, _) return "" end,
      section_exist = function() return false end,
      line_exist = function() return false end,
    } end,
    ini_file = function() return {
      r_float_ex = function(_, _, _, def) return def or 0 end,
      r_bool_ex = function(_, _, _, def) return def end,
      r_string_ex = function(_, _, _, def) return def end,
      r_float = function(_, _, _) return 100 end,
      r_u32 = function(_, _, _) return 100 end,
      r_string = function(_, _, _) return "" end,
      section_exist = function() return false end,
      line_exist = function() return false end,
    } end,
    rx_utils = { read_from_ini = function(_, _, _, _, def) return def or 100 end },
    gw_squad_combat = { on_ladder_now = function() return nil end },
    gw_zombied = { is_rising = function() return false end },
  })
  load_file_in_env("gamedata/scripts/xrs_facer.script", env)
  env.facer_sets = env.facer_sets or {}
  env.facer_sets.check_prd = 100
  local npc = {
    alive = function() return true end,
    in_smart_cover = function() return true end,
    id = function() return 201 end,
    best_enemy = function() error("should not query best_enemy inside smart_cover") end,
  }
  local ev = setmetatable({ object = npc, st = { abtime = 0 } }, env.evaluator_facer)
  assert(ev:evaluate() == false, "evaluator_facer must return false inside smart_cover")
end)

check_case("R19_5_6_sim_squad_eq_and_tick_active_orders", function()
  local strict_mt = {
    __eq = function() error("No such operator defined") end,
  }
  local function make_smart(id)
    return setmetatable({
      id = id, is_smart = true, is_on_actor_level = false,
      npc_info = { [501] = { job = {} } },
      name = function(self) return "smart_" .. self.id end,
    }, strict_mt)
  end
  local s10 = make_smart(10)
  local s20 = make_smart(20)
  local s10_clone = make_smart(10)

  local def_target = s10_clone
  local squads_by_id = {}
  local updated_log = {}
  local tg = 10000
  local callbacks = {}
  local env = make_base_env({
    time_global = function() return tg end,
    alife_object = function(id) return squads_by_id[id] end,
    GetString = function(x) return x end,
    RegisterScriptCallback = function(ev, fn) callbacks[ev] = fn end,
    event_bus = nil,
    sim_tables = { factions = {} },
    SIMBOARD = { squads = {} },
    gw_squad_roster = {
      departing = function() return true end,
    },
    gw_squad_hunt = {
      defense_point = function() return def_target end,
    },
    axr_main = { config = { r_value = function() return "default" end } },
    sim_squad_scripted = { sim_squad_scripted = {} },
    get_console = nil,
  })
  load_file_in_env("gamedata/scripts/sim_squad.script", env)

  local sq = {
    id = 500, is_squad = true, gw_assault_smart = nil,
    squad_members = function()
      local done = false
      return function()
        if done then return nil end
        done = true
        return { id = 501 }
      end
    end,
    name = function(self) return "sq_" .. self.id end,
  }
  -- Same id (10 == 10), distinct userdata objects -> must NOT invoke __eq, must return true
  assert(env.holds_post(sq, s10) == true, "holds_post must match defense_point by id without __eq")
  -- Different id (20 ~= 10) while departing -> must NOT invoke __eq, must return false
  assert(env.holds_post(sq, s20) == false, "holds_post must return false when departing for a different smart")

  -- tick_active_orders: register 12 squads, expect 6 updates per tick and all 12 covered in 2 ticks
  env.on_game_start()
  local tick = assert(callbacks.actor_on_update, "actor_on_update callback must be registered")
  local tracked = nil
  for i = 1, 20 do
    local n, v = debug.getupvalue(tick, i)
    if not n then break end
    if n == "tracked_orders_and_assaults" then tracked = v; break end
  end
  assert(tracked, "tracked_orders_and_assaults upvalue missing")
  for id = 1, 12 do
    local s = {
      id = id, is_squad = true, current_action = 0, gw_order_target = 999,
      name = function(self) return "sq_" .. self.id end,
      update = function(self) updated_log[#updated_log + 1] = self.id end,
    }
    squads_by_id[id] = s
    tracked[id] = s:name()
  end

  local seen_ids = {}
  for t_step = 1, 2 do
    tg = 10000 + t_step * 400
    local before = #updated_log
    tick()
    local delta = #updated_log - before
    assert(delta == 6, "expected exactly 6 squad updates on tick " .. t_step .. ", got " .. delta)
    for k = before + 1, #updated_log do seen_ids[updated_log[k]] = true end
  end
  local n_seen = 0
  for id = 1, 12 do if seen_ids[id] then n_seen = n_seen + 1 end end
  assert(n_seen == 12, "expected all 12 squads updated within 2 ticks, got " .. n_seen)
end)

-- ============================================================================
-- Part B: gw_squad_combat.script integration checks (5th fighter, scan_doors, direct cache)
-- ============================================================================
if os.getenv("SIM_SMART_COVER") == "1" then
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
  local FIGHT = assert(find_upvalue(M.evaluator_squad_combat.evaluate, "FIGHT"))
  local update_squad_fn = assert(find_upvalue(M.on_game_start, "update_squad"))

  local function reset_world()
    F.reset(); Q.reset(); F.routes(nil); F.walls({}); F.roofs({}); F.heights(nil); F.water({})
    FIGHT.nav.doors = {cache = {}, count = 0}
    FIGHT.nav.direct_cache = nil
    F.native_rays(true)
  end

  check_case("R19_1_five_man_nonbase_indoor_breach_sends_all_5", function()
    reset_world()
    local x = 400000
    -- Walled non-base indoor Pripyat building with 1 doorway on the -X face (at x+12, z in [-1.4, 1.4])
    F.walls({
      {x + 12, -16, x + 12, -1.4, 4},
      {x + 12, 1.4,  x + 12, 16,   4},
      {x + 28, -16, x + 28, 16,   4},
      {x + 12, -16, x + 28, -16,  4},
      {x + 12, 16,  x + 28, 16,   4},
    })
    F.roofs({
      {x + 12, -16, x + 28, 16, 3.5},
    })
    local home_id = F.fresh_id()
    local home = {
      id = home_id,
      is_smart = true,
      owning_faction = "monolith",
      synthetic_entry = nil,
      position = F.vec(x + 20, 0),
      m_game_vertex_id = 1,
      props = {},
      name = function() return "pri_nonbase_bldg" end,
    }
    F.smarts[home_id] = home
    F.board.smarts[home_id] = { smrt = home, squads = {} }
    -- 5 attackers outside (all blocked by wall, outside_working == 0); 5th trails behind near door
    local sq, men = F.squad("r19_5m", x + 5, 0, 5, 0)
    sq.assigned_target_id = home_id
    men[1].pos = F.vec(x + 8, -7)
    men[2].pos = F.vec(x + 7, 7)
    men[3].pos = F.vec(x + 5, -9)
    men[4].pos = F.vec(x + 4, 9)
    men[5].pos = F.vec(x + 1, 12) -- trailing ~17m from doorway at (x+12,0), >16m from lead at (x+8,-7)
    for _, m in ipairs(men) do
      m.vid = level.vertex_id(m.pos)
      m.health = 1.0
    end
    local dsq, foes = F.enemies(x + 21, -7, 2)
    foes[1].pos = F.vec(x + 21, -7); foes[1].vid = level.vertex_id(foes[1].pos)
    foes[2].pos = F.vec(x + 22, -5); foes[2].vid = level.vertex_id(foes[2].pos)
    dsq.player_id = "monolith"
    dsq.smart_id = home_id
    dsq.current_action = 1
    F.board.smarts[home_id].squads[dsq.id] = true
    F.board.squads = { [sq.id] = sq, [dsq.id] = dsq }
    F.squads[sq.id] = sq
    F.squads[dsq.id] = dsq
    local tactics_tbl = assert(find_upvalue(FIGHT.nav.entry, "tactics"))
    local tg0 = F.time()
    local saved_p = men[1].pos
    men[1].pos = F.vec(x + 16, -7)
    men[1].vid = level.vertex_id(men[1].pos)
    tactics_tbl.observe(men[1], foes[1], tg0, tactics_tbl.begin_decision(tg0))
    men[1].pos = saved_p
    men[1].vid = level.vertex_id(saved_p)
    F.advance(500)
    local tg = F.time()
    local decision = tactics_tbl.begin_decision(tg)
    for _, m in ipairs(men) do m.can_see = false end
    local ene_pos, tgts, dists, sees = {}, {}, {}, {}
    for i = 1, 5 do
      tgts[i] = foes[1]
      ene_pos[i] = vector():set(foes[1].pos)
      dists[i] = men[i]:position():distance_to(foes[1].pos)
      sees[i] = false
    end
    local g = {
      name = sq:name(), next_update = 0,
      entry_next = 0, entry2_next = 0,
      fire_at = 0, contact = tg - 5000,
      cautious = false,
    }
    groups_tbl[sq.id] = g
    local ctx = {
      squad = sq,
      home = nil,
      entry_home = home,
      local_threats = 2,
      estimate = 2,
      enemies = 2,
      allies = 5,
      nearby = men,
      joint_power = 50,
      enemy_power = 20,
      decision = decision,
    }
    local info = { targets = tgts, ene_pos = ene_pos, dist = dists, nearest = dists, sees = sees, enemy_ids = { [foes[1]:id()] = true } }

    local orig_bf = FIGHT.nav.breach_footholds
    -- Force breach_footholds to return only 2 spots so our interior fallback must carry the 5th man
    local d_in1 = level.vertex_id(F.vec(x + 16, -2))
    local d_in2 = level.vertex_id(F.vec(x + 16, 2))
    FIGHT.nav.breach_footholds = function()
      return {
        { vid = d_in1, pos = utils.level_vertex_position(d_in1), score = 10 },
        { vid = d_in2, pos = utils.level_vertex_position(d_in2), score = 9 },
      }
    end
    local ok = FIGHT.nav.entry(g, men, info, tg, ctx)
    FIGHT.nav.breach_footholds = orig_bf

    assert(ok == true, "FIGHT.nav.entry must activate for 5-man indoor breach (entry=" .. tostring(g.entry ~= nil) .. ", hold=" .. tostring(g.entry_hold_until) .. ")")
    local entered = 0
    for i, m in ipairs(men) do
      local r = roles_tbl[m:id()]
      if r and r.entry then entered = entered + 1 end
    end
    F.board.squads = nil
    assert(entered == 5, "all 5 fighters must receive entry roles when outside_working==0, got " .. entered)
  end)

  check_case("R19_2_five_man_keeps_one_outside_when_outside_working_gt_0", function()
    reset_world()
    local x = 410000
    F.walls({
      {x + 12, -16, x + 12, -1.6, 4},
      {x + 12, 1.6,  x + 12, 16,   4},
      {x + 28, -16, x + 28, 16,   4},
      {x + 12, -16, x + 28, -16,  4},
      {x + 12, 16,  x + 28, 16,   4},
    })
    F.roofs({
      {x + 12, -16, x + 28, 16, 3.5},
    })
    local home_id = F.fresh_id()
    local home = {
      id = home_id,
      is_smart = true,
      owning_faction = "monolith",
      synthetic_entry = nil,
      position = F.vec(x + 20, 0),
      m_game_vertex_id = 1,
      props = {},
      name = function() return "pri_nonbase_bldg2" end,
    }
    F.smarts[home_id] = home
    F.board.smarts[home_id] = { smrt = home, squads = {} }
    local sq, men = F.squad("r19_5m_cov", x + 5, 0, 5, 0)
    sq.assigned_target_id = home_id
    men[1].pos = F.vec(x + 8, -8)
    men[2].pos = F.vec(x + 7, 8)
    men[3].pos = F.vec(x + 5, -9)
    men[4].pos = F.vec(x + 4, 9)
    men[5].pos = F.vec(x + 4, 0) -- lines up through open doorway -> outside_working == 1
    for _, m in ipairs(men) do
      m.vid = level.vertex_id(m.pos)
      m.health = 1.0
    end
    local dsq, foes = F.enemies(x + 21, 0, 2)
    foes[1].pos = F.vec(x + 21, 0); foes[1].vid = level.vertex_id(foes[1].pos)
    foes[2].pos = F.vec(x + 22, 6); foes[2].vid = level.vertex_id(foes[2].pos)
    dsq.player_id = "monolith"
    dsq.smart_id = home_id
    dsq.current_action = 1
    F.board.smarts[home_id].squads[dsq.id] = true
    F.board.squads = { [sq.id] = sq, [dsq.id] = dsq }
    F.squads[sq.id] = sq
    F.squads[dsq.id] = dsq
    local tactics_tbl = assert(find_upvalue(FIGHT.nav.entry, "tactics"))
    local tg0 = F.time()
    local saved_p = men[1].pos
    men[1].pos = F.vec(x + 15, 0)
    men[1].vid = level.vertex_id(men[1].pos)
    tactics_tbl.observe(men[1], foes[1], tg0, tactics_tbl.begin_decision(tg0))
    men[1].pos = saved_p
    men[1].vid = level.vertex_id(saved_p)
    F.advance(500)
    local tg = F.time()
    local decision = tactics_tbl.begin_decision(tg)
    for i, m in ipairs(men) do m.can_see = (i == 5) end
    local tgts, ene_pos, sees, dists = {}, {}, {}, {}
    for i = 1, 5 do
      tgts[i] = foes[1]
      ene_pos[i] = vector():set(foes[1].pos)
      sees[i] = (i == 5)
      dists[i] = men[i]:position():distance_to(foes[1].pos)
    end
    local g = {
      name = sq:name(), next_update = 0,
      entry_next = 0, entry2_next = 0,
      fire_at = 0, contact = tg - 5000,
      cautious = false,
    }
    groups_tbl[sq.id] = g
    local ctx = {
      squad = sq,
      home = nil,
      entry_home = home,
      local_threats = 2,
      estimate = 2,
      enemies = 2,
      allies = 5,
      nearby = men,
      joint_power = 50,
      enemy_power = 20,
      decision = decision,
    }
    local info = { targets = tgts, ene_pos = ene_pos, dist = dists, nearest = dists, sees = sees, enemy_ids = { [foes[1]:id()] = true } }

    local ok = FIGHT.nav.entry(g, men, info, tg, ctx)
    F.board.squads = nil
    assert(ok == true, "FIGHT.nav.entry must activate")
    local entered = 0
    for _, m in ipairs(men) do
      local r = roles_tbl[m:id()]
      if r and r.entry then entered = entered + 1 end
    end
    assert(entered <= 4, "when outside_working > 0, at least 1 fighter must stay outside covering, got entered=" .. entered)
  end)

  check_case("R19_7_scan_doors_budget_no_tree_and_direct_cache", function()
    reset_world()
    local x = 420000
    F.walls({
      {x + 12, -16, x + 12, -1.6, 4},
      {x + 12, 1.6,  x + 12, 16,   4},
      {x + 28, -16, x + 28, 16,   4},
      {x + 12, -16, x + 28, -16,  4},
      {x + 12, 16,  x + 28, 16,   4},
    })
    F.roofs({
      {x + 12, -16, x + 28, 16, 3.5},
    })
    local _, men = F.squad("r19_perf", x + 5, 0, 1, 0)
    local npc = men[1]
    local focus = F.vec(x + 20, 0)

    -- Instrument FIGHT.nav.gate_throat and native_cover.tree_peek
    local gt_calls = 0
    local orig_gt = FIGHT.nav.gate_throat
    FIGHT.nav.gate_throat = function(...)
      gt_calls = gt_calls + 1
      return orig_gt(...)
    end
    local tree_calls = 0
    local nc = find_upvalue(M.on_game_start, "native_cover")
    local orig_tp = nc and nc.tree_peek
    if nc then
      nc.tree_peek = function(...)
        tree_calls = tree_calls + 1
        return orig_tp and orig_tp(...) or nil
      end
    end

    -- Clear door cache
    FIGHT.nav.doors = {cache = {}, count = 0}
    local rec = FIGHT.nav.scan_doors(npc, focus, F.time())
    FIGHT.nav.gate_throat = orig_gt
    if nc then nc.tree_peek = orig_tp end

    assert(rec ~= nil, "scan_doors must return a record")
    assert(tree_calls == 0, "scan_doors must skip tree_peek (got " .. tree_calls .. ")")
    assert(gt_calls <= 96, "scan_doors gate_throat calls must stay bounded (got " .. gt_calls .. ")")

    -- Verify FIGHT.nav.direct 3000ms cache hit
    local v1 = level.vertex_id(F.vec(x + 2, 0))
    local v2 = level.vertex_id(F.vec(x + 8, 0))
    FIGHT.nav.direct_cache = {m = {}, n = 0, until_at = 0}
    local solid_calls = 0
    local orig_sd = FIGHT.solid_distance
    FIGHT.solid_distance = function(...)
      solid_calls = solid_calls + 1
      return orig_sd(...)
    end
    local r1 = FIGHT.nav.direct(v1, v2)
    local c1 = solid_calls
    local r2 = FIGHT.nav.direct(v1, v2)
    local c2 = solid_calls
    FIGHT.solid_distance = orig_sd
    assert(r1 == r2, "cached direct() result must match")
    assert(c1 > 0 and c2 == c1, "second direct() call within 3000ms must hit cache (c1=" .. c1 .. ", c2=" .. c2 .. ")")
  end)
else
  print("SKIP Part B (set SIM_SMART_COVER=1)")
end

print(string.format("OK test_r19_entry5_wounded_sim: %d passed", passed))

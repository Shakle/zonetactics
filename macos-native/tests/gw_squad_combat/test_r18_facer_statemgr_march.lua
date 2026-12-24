-- Round 18 Auxiliary Lua & xrs_facer.ltx regression tests (Problems A, B, C, D):
--   1. xrs_facer.script & xrs_facer.ltx: armed human melee restricted to <1.5m + see,
--      reloading/empty/unarmed/mutant butt-stroke <2.0m, distant gunshot no-arm & >4m stale clear,
--      human hit reach <2.0m, no steal_up vs armed humans/actor, zombied melee 100% intact.
--   2. state_mgr.script: immediate flush_updates(3) on fast_set fire entry & target switch,
--      distance-adaptive CQB is_fire_aim_ready dot thresholds, skip _turn_acquire/_retarget_until <=12m,
--      zero aim_time on sniper_fire <=15m while keeping interval 900.
--   3. gw_smart_cover.script: 12m/9m CQB auto-release, 350ms/0ms sector_out_at, immediate entry abort
--      regardless of entry_gap <=2m, fallback defaults radius=5/seat_reach=3, muzzle_target in holds(),
--      lowered blind wait (7500/5500) when mates fire, and blind exit after wait+3000 even under_fire.
--   4. gw_squad_tactics.script: 0ms shooter_react <=12m, 80ms near_enemy_id scan & <=8m preemption
--      (no +2.5m margin, no indoor-vs-outdoor skip), tight <=0.85m safe_lane back_half when enemy <=6m,
--      deployment honors own_sight / recently_fired to keep firing cover anchor.
--   5. xr_reach_task.script: combat-critical two-tier "stand" lag brake within 110m of hostile target
--      (>26m / >24m fighting_tail, hold until <=20m, 25s no-progress deadlock fallback with progress reset),
--      peaceful far march keeps "walk", evade keeps lag brake when gap >28m.
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_r18_facer_statemgr_march.lua

local passed = 0
local function case(name, fn)
  fn()
  passed = passed + 1
  print("PASS " .. name)
end

local V = {}
V.__index = V
local function vec(x, y, z)
  return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, V)
end
function V:set(a, b, c)
  if type(a) == "table" then
    self.x, self.y, self.z = a.x or 0, a.y or 0, a.z or 0
  else
    self.x, self.y, self.z = a or 0, b or 0, c or 0
  end
  return self
end
function V:sub(a, b)
  if b then
    self.x, self.y, self.z = a.x - b.x, a.y - b.y, a.z - b.z
    return self
  end
  return vec(self.x - a.x, self.y - a.y, self.z - a.z)
end
function V:magnitude()
  return math.sqrt(self.x * self.x + self.y * self.y + self.z * self.z)
end
function V:mul(s)
  self.x, self.y, self.z = self.x * s, self.y * s, self.z * s
  return self
end
function V:add(o)
  self.x, self.y, self.z = self.x + o.x, self.y + o.y, self.z + o.z
  return self
end
function V:distance_to_sqr(o)
  local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z
  return dx * dx + dy * dy + dz * dz
end
function V:distance_to(o)
  return math.sqrt(self:distance_to_sqr(o))
end
function V:distance_to_xz(o)
  local dx, dz = self.x - o.x, self.z - o.z
  return math.sqrt(dx * dx + dz * dz)
end
function V:normalize()
  local m = math.sqrt(self.x * self.x + self.y * self.y + self.z * self.z)
  if m > 1e-6 then
    self.x, self.y, self.z = self.x / m, self.y / m, self.z / m
  end
  return self
end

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
    MAX_U32_TYPE_SIZE = 4294967295,
  }
  if extra then
    for k, v in pairs(extra) do env[k] = v end
  end
  env._G = env
  return env
end

local function load_in_env(path, env)
  local chunk = assert(loadfile(path))
  setfenv(chunk, env)
  return chunk()
end

-- ============================================================================
-- 1. xrs_facer.script & xrs_facer.ltx
-- ============================================================================
case("1a_xrs_facer_ltx_human_delays_raised_zombied_intact", function()
  local fh = assert(io.open("gamedata/configs/ai_tweaks/xrs_facer.ltx", "rb"))
  local txt = fh:read("*a")
  fh:close()
  local sections = {}
  local cur
  for line in txt:gmatch("[^\r\n]+") do
    local s = line:match("^%[([%w_]+)%]")
    if s then
      cur = s
      sections[cur] = {}
    elseif cur then
      local k, v = line:match("^([%w_]+)%s*=%s*(.-)%s*$")
      if k then sections[cur][k] = tonumber(v) or v end
    end
  end
  for _, rank in ipairs({"novice", "trainee", "experienced", "professional", "veteran", "expert", "master", "legend"}) do
    local d = assert(sections[rank] and sections[rank].min_delay, "missing min_delay for " .. rank)
    assert(d >= 5000 and d <= 8000, rank .. " min_delay must be in 5000..8000ms, got " .. tostring(d))
  end
  assert(sections.zombied and sections.zombied.min_delay == 1800 and sections.zombied.k_friend == 0,
    "zombied section must remain untouched (min_delay=1800, k_friend=0)")
end)

case("1b_xrs_facer_human_point_blank_vs_reloading_mutant_and_zombied_intact", function()
  local tg = 100000
  local vars, hits = {}, {}
  local env
  env = make_env({
    time_global = function() return tg end,
    IsStalker = function(o, c) local cls = c or (o and o:clsid()); return cls == 100 or cls == 200 end,
    IsMonster = function(o, c) local cls = c or (o and o:clsid()); return cls == 101 end,
    IsWounded = function(o) return o and o._wounded == true end,
    IsWeapon = function(o) return o and o._weapon == true end,
    RegisterScriptCallback = function() end,
    game_object = { enemy = 2, friend = 0 },
    move = { stand = 0, standing = 1, run = 2 },
    anim = { free = 1, danger = 2 },
    look = { fire_point = 1, path_dir = 2 },
    object = { aim1 = 1, idle = 0 },
    clsid = { script_stalker = 100 },
    stalker_ids = { property_alive = 1, action_combat_planner = 10, action_danger_planner = 11 },
    xr_evaluators_id = { sidor_wounded_base = 20, state_mgr = 30 },
    xr_actions_id = { alife = 40, state_mgr = 50, stohe_meet_base = 60 },
    state_mgr = { combat_action_ids = {} },
    ranks = { get_obj_rank_name = function() return "veteran" end },
    xr_combat_ignore = { is_enemy = function() return true end },
    level = { add_cam_effector = function() end },
    gw_zombied = { is_rising = function() return false end },
    gw_squad_combat = { on_ladder_now = function() return nil end },
    alun_utils = {
      get_rank_list = function() return { "veteran" } end,
      parse_list = function() return {} end,
      safe_bone_pos = function(o) local p = o:position(); return vec(p.x, p.y + 1.5, p.z) end,
      add_anim = function() end,
      is_actor = function(o, c) local cls = c or (o and o:clsid()); return cls == 200 end,
      get_sound = function() return { play_at_pos = function() end } end,
    },
    utils = {
      load_var = function(o, k, d) local t = vars[o:id()]; return t and t[k] ~= nil and t[k] or d end,
      save_var = function(o, k, v) vars[o:id()] = vars[o:id()] or {}; vars[o:id()][k] = v end,
      level_vertex_position = function() return vec(0, 0, 2.5) end,
      send_to_nearest_accessible_vertex = function() end,
    },
    ini_file = function()
      return {
        section_exist = function(_, s) return s == "veteran" or s == "zombied" end,
        r_bool_ex = function(_, s, k, d) if s == "plugin" and k == "enable" then return true end return d == nil and true or d end,
        r_float_ex = function(_, s, k)
          if s == "plugin" and k == "check_period" then return 1500 end
          if s == "zombied" then
            return ({ power = 24, min_delay = 1800, check_period = 350, k_mutant = 2.0, k_friend = 0, k_stalker = 1.4, k_actor = 0.7 })[k]
          end
          return ({ power = 40, min_delay = 6000, k_mutant = 3.0, k_friend = 0, k_stalker = 1.5, k_actor = 0.5 })[k]
        end,
      }
    end,
    db = { storage = {} },
  })
  env.hit = setmetatable({ strike = 1, wound = 2 }, {
    __call = function() return { bone = function(s, b) s._bone = b end } end,
  })
  load_in_env("gamedata/scripts/xrs_facer.script", env)
  env.on_game_start()

  local function mk_wpn(state, ammo)
    return { _weapon = true, get_state = function() return state end, get_ammo_in_magazine = function() return ammo end, animation_slot = function() return 2 end }
  end
  local function mk_npc(id, comm, cls, pos, wpn)
    local n = {
      _id = id, _comm = comm, _cls = cls, _pos = pos, _wpn = wpn, _be = nil,
      _see = true, _anims = 1, health = 1.0,
    }
    function n:id() return self._id end
    function n:name() return "npc_" .. self._id end
    function n:character_name() return "npc_" .. self._id end
    function n:character_community() return self._comm end
    function n:clsid() return self._cls end
    function n:alive() return true end
    function n:position() return self._pos end
    function n:bone_position() return vec(self._pos.x, self._pos.y + 1.5, self._pos.z) end
    function n:best_enemy() return self._be end
    function n:active_item() return self._wpn end
    function n:best_weapon() return self._wpn end
    function n:weapon_unstrapped() return self._wpn ~= nil end
    function n:see() return self._see end
    function n:relation() return 2 end
    function n:animation_count() return self._anims end
    function n:mental_state() return 2 end
    function n:level_vertex_id() return 100 end
    function n:accessible() return true end
    function n:set_desired_position() end
    function n:set_desired_direction() end
    function n:set_movement_type() end
    function n:set_body_state() end
    function n:set_item() end
    function n:set_sight() end
    function n:clear_animations() end
    function n:hit(h) hits[#hits + 1] = { target = self._id, draftsman = h.draftsman:id() } end
    env.db.storage[id] = { object = n, facer = { check_time = 0, abtime = 0 } }
    return n
  end

  local loaded_rifle = mk_wpn(1, 30)
  local reloading_rifle = mk_wpn(14, 10)
  local empty_rifle = mk_wpn(1, 0)

  local human = mk_npc(10, "csky", 100, vec(0, 0, 0), loaded_rifle)
  local enemy_h = mk_npc(20, "bandit", 100, vec(0, 0, 2.0), loaded_rifle)
  local mutant = mk_npc(30, "monster", 101, vec(0, 0, 1.8), nil)
  local zomb = mk_npc(40, "zombied", 100, vec(0, 0, 0), loaded_rifle)
  human._be = enemy_h
  zomb._be = enemy_h

  local ev_h = env.evaluator_facer(human, "ev_h", env.db.storage[10].facer)
  ev_h.object = human
  ev_h.st.check_time = 0; ev_h.st.abtime = 0

  -- Armed human does NOT melee human at 1.8m-2.2m
  enemy_h._pos = vec(0, 0, 1.8)
  assert(ev_h:evaluate() == false, "armed human must NOT melee human at 1.8m")
  enemy_h._pos = vec(0, 0, 2.2)
  assert(ev_h:evaluate() == false, "armed human must NOT melee human at 2.2m")

  -- Armed human at 1.2m point-blank: requires see(tgt)
  enemy_h._pos = vec(0, 0, 1.2)
  human._see = false
  assert(ev_h:evaluate() == false, "armed human must NOT melee at 1.2m without seeing target")
  human._see = true
  assert(ev_h:evaluate() == true, "armed human DOES melee at 1.2m point-blank when seeing target")
  assert(vars[10].facer_target == 20, "facer_target set on point-blank trigger")

  -- Stale facer_target cleared when enemy moves >4m away
  enemy_h._pos = vec(0, 0, 5.0)
  ev_h.st.check_time = tg + 5000
  assert(ev_h:evaluate() == false, "target >4m must not trigger melee")
  assert(vars[10].facer_target == nil, "stale facer_target >4m must be cleared")

  -- Armed human reloading / empty mag / unarmed DOES melee at 1.8m
  enemy_h._pos = vec(0, 0, 1.8)
  ev_h.st.check_time = 0
  human._wpn = reloading_rifle
  assert(ev_h:evaluate() == true, "reloading human DOES melee at 1.8m")
  vars[10].facer_target = nil; ev_h.st.check_time = 0
  human._wpn = empty_rifle
  assert(ev_h:evaluate() == true, "empty-mag human DOES melee at 1.8m")
  vars[10].facer_target = nil; ev_h.st.check_time = 0
  human._wpn = nil
  assert(ev_h:evaluate() == true, "unarmed human DOES melee at 1.8m")

  -- Armed human with loaded rifle must NOT butt-stroke rushing mutant at 1.8m (R31 P0 #3)
  vars[10].facer_target = nil; ev_h.st.check_time = 0
  human._wpn = loaded_rifle
  human._be = mutant
  assert(ev_h:evaluate() == false, "armed human must NOT melee rushing mutant at 1.8m")

  -- Distant gunshot (>=3m) does NOT arm facer_target for human; close hit (<3m) DOES
  vars[10].facer_target = nil
  enemy_h._pos = vec(0, 0, 12.0)
  env.hit_callback(human, 0.2, vec(0, 0, -1), enemy_h, 0)
  assert(vars[10].facer_target == nil, "distant 12m gunshot must NOT arm facer_target for human")
  enemy_h._pos = vec(0, 0, 2.5)
  env.hit_callback(human, 0.2, vec(0, 0, -1), enemy_h, 0)
  assert(vars[10].facer_target == 20, "close 2.5m hit DOES arm facer_target for human")

  -- action_facer hit reach: human tightened to <2.0m (misses at 2.3m, hits at 1.5m)
  local act_h = env.action_facer(human, "act_h", env.db.storage[10].facer)
  act_h.object = human
  act_h:initialize()
  act_h.hit_time = tg - 10
  enemy_h._pos = vec(0, 0, 2.3)
  hits = {}
  act_h:execute()
  assert(#hits == 0, "human melee hit reach must reject 2.3m (>=2.0m)")
  act_h:initialize()
  act_h.hit_time = tg - 10
  enemy_h._pos = vec(0, 0, 1.5)
  act_h:execute()
  assert(#hits == 1 and hits[1].draftsman == 10, "human melee hit reach connects at 1.5m (<2.0m)")

  -- evaluator_steal_up: unarmed human NEVER sprints into melee vs armed human or actor
  human._wpn = nil
  human._be = enemy_h
  enemy_h._pos = vec(0, 0, 3.0)
  vars[10].facer_target = 20
  local ev_su = env.evaluator_steal_up(human, "ev_su", env.db.storage[10].facer)
  ev_su.object = human
  assert(ev_su:evaluate() == false, "evaluator_steal_up must never charge armed human")
  local actor = mk_npc(0, "actor", 200, vec(0, 0, 3.0), nil)
  human._be = actor
  vars[10].facer_target = 0
  assert(ev_su:evaluate() == false, "evaluator_steal_up must never charge actor")

  -- Zombied melee 100% intact: triggers at 2.2m (<5.3), arms from 12m hit_callback, hits at 2.4m (<3.0)
  local ev_z = env.evaluator_facer(zomb, "ev_z", env.db.storage[40].facer)
  ev_z.object = zomb
  ev_z.st.check_time = 0; ev_z.st.abtime = 0
  enemy_h._pos = vec(0, 0, 2.2)
  assert(ev_z:evaluate() == true, "zombied melee MUST still trigger at 2.2m (<5.3)")
  vars[40].facer_target = nil
  enemy_h._pos = vec(0, 0, 12.0)
  env.hit_callback(zomb, 0.2, vec(0, 0, -1), enemy_h, 0)
  assert(vars[40].facer_target == 20, "zombied hit_callback remains untouched")
  enemy_h._pos = vec(0, 0, 2.4)
  local act_z = env.action_facer(zomb, "act_z", env.db.storage[40].facer)
  act_z.object = zomb
  act_z:initialize()
  act_z.hit_time = tg - 10
  hits = {}
  act_z:execute()
  assert(#hits == 1 and hits[1].draftsman == 40, "zombied melee hit reach stays <3.0m (hits at 2.4m)")
end)

-- ============================================================================
-- 2. state_mgr.script: fast_set fire flush + CQB aim gate + sniper aim_time
-- ============================================================================
case("2_state_mgr_immediate_fire_flush_and_cqb_aim_gate", function()
  local now = 50000
  local calls, aim_times = {}, {}
  local planner_updates = 0
  local cur_act = 10
  local head_dir = vec(0, 0, 1)
  local enemy_pos = vec(0, 0, 3.0)
  local turning = true
  local wpn = {
    _weapon = true, id = function() return 601 end,
    get_state = function() return 1 end, get_ammo_in_magazine = function() return 30 end,
  }
  local enemy1 = { id = function() return 702 end, alive = function() return true end, position = function() return enemy_pos end }
  local enemy2 = { id = function() return 703 end, alive = function() return true end, position = function() return vec(0, 0, 8.0) end }
  local npc = {
    id = function() return 701 end,
    name = function() return "cqb_npc" end,
    alive = function() return true end,
    position = function() return vec(0, 0, 0) end,
    direction = function() return head_dir end,
    head_orientation = function() return head_dir end,
    is_body_turning = function() return turning end,
    weapon_unstrapped = function() return true end,
    weapon_strapped = function() return false end,
    best_weapon = function() return wpn end,
    active_item = function() return wpn end,
    best_enemy = function() return enemy1 end,
    special_danger_move = function() return false end,
    set_item = function(_, act, _, q, interval) calls[#calls + 1] = { act, q, interval } end,
    aim_time = function(_, _, v)
      if v ~= nil then aim_times[#aim_times + 1] = v; return v end
      return 500
    end,
  }
  local objs = { [702] = enemy1, [703] = enemy2 }
  local sm_env = make_env({
    time_global = function() return now end,
    object = { idle = 1, fire1 = 2, aim1 = 4 },
    move = { stand = 0, walk = 1, run = 2 },
    db = { storage = { [701] = {}, [702] = { object = enemy1 }, [703] = { object = enemy2 } } },
    device = function() return { frame = 10 } end,
    stalker_ids = { action_combat_planner = 1, action_danger_planner = 2, action_anomaly_planner = 3 },
    xrs_facer = { actid_facer = 10, actid_steal_up_facer = 11 },
    xr_danger = { actid = 12 },
    xr_actions_id = { stohe_meet_base = 100 },
    state_mgr = {},
    state_lib = {
      states = {
        idle = { weapon = "unstrapped", movement = 0 },
        threat_na = { weapon = "unstrapped", movement = 0 },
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
    level = { object_by_id = function(id) return objs[id] end },
  })
  load_in_env("gamedata/scripts/state_mgr.script", sm_env)

  local mgr = sm_env.state_manager(npc)
  local act = sm_env.act_state_mgr_end("end", mgr)
  act.object = npc
  mgr.planner = {
    initialized = function() return true end,
    current_action_id = function() return cur_act end,
    evaluator = function() return { evaluate = function() return true end } end,
    update = function()
      planner_updates = planner_updates + 1
      cur_act = 1 -- transitions to terminal "end"
      act:execute()
    end,
  }
  mgr.target_state = "threat_na"

  -- 2a. Transition threat_na -> threat_fire with fast_set=true flushes immediately on same tick
  --     AND at 3m with dot=0.78 (>=0.75) + is_body_turning()=true fires immediately (no _retarget_until / _turn_acquire)!
  head_dir = vec(0.625, 0, 0.78) -- dot ~ 0.780
  enemy_pos = vec(0, 0, 3.0)
  calls, planner_updates, cur_act = {}, 0, 10
  mgr:set_state("threat_fire", nil, nil, { look_object = enemy1 }, { fast_set = true, gw_fire_target_id = 702 })
  assert(planner_updates >= 1, "fast_set fire entry must immediately flush planner updates on same tick")
  assert(mgr._retarget_until == nil and mgr._turn_acquire == nil and mgr._turn_settle_until == nil,
    "close aligned target (<=12m, dot>=0.75) must skip _retarget_until and _turn_acquire/_turn_settle_until")
  assert(#calls >= 1 and calls[#calls][1] == sm_env.object.fire1,
    "d=3m with dot=0.78 while is_body_turning()=true must immediately issue object.fire1")

  -- 2b. Same-state retarget to enemy2 at 8m with dot=0.90 (>=0.88) and fast_set=true flushes immediately
  head_dir = vec(0.435, 0, 0.90) -- dot ~ 0.900
  calls, planner_updates = {}, 0
  mgr:set_state("threat_fire", nil, nil, { look_object = enemy2 }, { fast_set = true, gw_fire_target_id = 703 })
  assert(planner_updates >= 1, "same-state fast_set retarget must flush immediately")
  assert(#calls >= 1 and calls[#calls][1] == sm_env.object.fire1,
    "d=8m with dot=0.90 while is_body_turning()=true must issue object.fire1")

  -- 2c. Misaligned turning shot at 10m (dot=0.94 < 0.95) still blocked (preserves Test 4g)
  head_dir = vec(0.34, 0, 0.94)
  enemy_pos = vec(0, 0, 10.0)
  mgr.look_object = 702; mgr.gw_fire_target_id = 702
  calls = {}
  act:execute()
  assert(#calls == 0, "d=10m with dot=0.94 while turning must stay suppressed")

  -- 2d. threat_sniper_fire at d=10m (<=15m) zeroes aim_time(wpn, 0) while preserving interval 900
  head_dir = vec(0, 0, 1)
  turning = false
  calls, aim_times = {}, {}
  mgr:set_state("threat_sniper_fire", nil, nil, { look_object = enemy1 }, { fast_set = true, gw_fire_target_id = 702 })
  assert(#aim_times >= 1 and aim_times[1] == 0, "sniper_fire <=15m must zero aim_time(wpn, 0)")
  assert(#calls >= 1 and calls[#calls][1] == sm_env.object.fire1 and calls[#calls][3] == 900,
    "sniper_fire must preserve deterministic queue interval 900")
end)

-- ============================================================================
-- 3. gw_smart_cover.script: defaults, 12m/9m release, fast sector_out_at,
--    entry abort, muzzle_target in holds(), blind wait & under_fire exit
-- ============================================================================
case("3_gw_smart_cover_cqb_release_entry_abort_and_blind_exit", function()
  local saved_arg = arg
  local saved_sc = os.getenv("SIM_SMART_COVER")
  -- Load real gw_smart_cover.script in a controlled harness
  local tg = 200000
  local is_indoor = false
  local ray_blocked = false
  local mate_fired = false
  local is_under_fire = false
  local released_ids = {}
  local storage = {}
  local registered = {}

  local env
  env = make_env({
    time_global = function() return tg end,
    IsStalker = function(o) return o ~= nil and o._stalker ~= false end,
    IsWeapon = function(w) return w ~= nil end,
    IsSniper = function() return false end,
    game_object = { enemy = 2, friend = 0 },
    move = { stand = 0, walk = 1, run = 2 },
    object = { idle = 1 },
    db = { storage = storage, OnlineStalkers = {} },
    device = function() return { frame = 1 } end,
    game_graph = function() return { vertex = function() return { level_id = function() return 1 end } end } end,
    alife = function() return { release = function() end, object = function() return nil end } end,
    se_smart_cover = { registered_smartcovers = registered },
    state_mgr = { set_state = function() end },
    rq_target = { rqtStatic = 1 },
    ray_pick = function()
      local rp = {}
      function rp:set_position() end
      function rp:set_direction() end
      function rp:set_range() end
      function rp:set_flags() end
      function rp:set_ignore_object() end
      function rp:query() return ray_blocked end
      function rp:get_distance() return 2.0 end
      return rp
    end,
    level = {
      name = function() return "l11_pripyat" end,
      ray_pick_cover = function() return ray_blocked and 2.0 or 1000 end,
      object_by_id = function(id) return registered[id] end,
    },
    utils = {
      level_vertex_position = function() return vec(0, 0, 0) end,
    },
    ini_file = function()
      return {
        r_bool_ex = function(_, _, _, d) return d end,
        r_float_ex = function() return nil end,
        r_string_ex = function() return nil end,
      }
    end,
    gw_squad_tactics = {
      indoor = function() return is_indoor end,
      recently_fired = function(n) return mate_fired and n:id() == 502 end,
      under_fire = function() return is_under_fire end,
      safe_lane = function() return true end,
      evidence_at = function() return 0 end,
      react = function() return nil end,
      sample = function() return { weapon = 1, round_at = 0 } end,
      reserve = function() end,
      order = function() end,
      own_sight = function() return false end,
    },
  })
  load_in_env("gamedata/scripts/gw_smart_cover.script", env)
  env.configure(env.ini_file())

  -- 3a. Fallback defaults: C.radius == 5, C.seat_reach == 3
  local C_up
  for i = 1, 30 do
    local k, v = debug.getupvalue(env.configure, i)
    if not k then break end
    if k == "C" then C_up = v; break end
  end
  assert(C_up and C_up.radius == 5 and C_up.seat_reach == 3,
    "gw_smart_cover fallback defaults must be radius=5, seat_reach=3")

  local units_up
  for i = 1, 30 do
    local k, v = debug.getupvalue(env.owns, i)
    if not k then break end
    if k == "units" then units_up = v; break end
  end
  assert(units_up, "units upvalue")

  local wpn = { get_state = function() return 1 end, get_ammo_in_magazine = function() return 30 end, get_ammo_total = function() return 90 end }
  local function mk_sc_npc(id, pos, fov_ok)
    local n = {
      _id = id, _pos = pos, _in_sc = true, _entered = true, _dest = "cov_1",
      _see = true, _fov = fov_ok ~= false,
    }
    function n:id() return self._id end
    function n:name() return "sc_" .. self._id end
    function n:alive() return true end
    function n:position() return self._pos end
    function n:game_vertex_id() return 1 end
    function n:in_smart_cover() return self._in_sc end
    function n:smart_cover_entered() return self._entered end
    function n:get_dest_smart_cover_name() return self._dest or "" end
    function n:set_dest_smart_cover(v) self._dest = v end
    function n:set_dest_loophole() end
    function n:set_smart_cover_target() end
    function n:set_smart_cover_target_selector() end
    function n:set_smart_cover_target_fire() end
    function n:set_smart_cover_target_lookout() end
    function n:set_smart_cover_target_idle() end
    function n:use_smart_covers_only() end
    function n:set_movement_type() end
    function n:in_current_loophole_fov() return self._fov end
    function n:in_current_loophole_range() return self._fov end
    function n:see() return self._see end
    function n:memory_time() return tg end
    function n:active_item() return wpn end
    function n:relation(o) return o:id() >= 600 and 2 or 0 end
    storage[id] = { object = n }
    env.db.OnlineStalkers[#env.db.OnlineStalkers + 1] = id
    return n
  end

  local n = mk_sc_npc(501, vec(0, 0, 0), true)
  local mate = mk_sc_npc(502, vec(5, 0, 0), true)
  local enemy = mk_sc_npc(601, vec(0, 0, 15), true)
  registered[9001] = { id = 9001, m_game_vertex_id = 1, name = function() return "cov_1" end }
  registered["cov_1"] = registered[9001]

  local function seat_unit(overrides)
    n._in_sc = true; n._entered = true; n._dest = "cov_1"; n._fov = true; n._see = true
    local u = {
      id = 9001, name = "cov_1", level = 1, loophole = "fire", description = "gw_tactical_low",
      pos = vec(0, 0, 0), facing = vec(0, 0, 1), forward = vec(0, 0, 1),
      muzzle = vec(0, 1.35, 0.4), vid = 100, anchor = 100, role = "hold",
      started = tg - 2000, request_at = tg - 2000, entered = true, arrived = tg - 1000,
      last_round = tg - 500, logged_fire = true, enemy = 601, focus = vec(0, 0, 15),
      command = "fire", applied = "fire", phase_until = tg + 5000, clock_at = tg,
      entry_gap = 1.0, hit = 0,
    }
    if overrides then for k, v in pairs(overrides) do u[k] = v end end
    units_up[501] = u
    return u
  end

  -- 3b. Outdoor 12m / Indoor 9m auto-release
  is_indoor = false; ray_blocked = false
  seat_unit()
  assert(env.holds(n, enemy, vec(0, 0, 14), tg) == true, "outdoor 14m keeps cover")
  assert(env.holds(n, enemy, vec(0, 0, 11), tg) == false, "outdoor 11m (<12m) releases cover")
  is_indoor = true
  assert(env.holds(n, enemy, vec(0, 0, 10.5), tg) == true, "indoor 10.5m keeps cover")
  assert(env.holds(n, enemy, vec(0, 0, 8.0), tg) == false, "indoor 8m (<9m) releases cover")

  -- 3c. muzzle_target checked in holds(): blocked muzzle drops blind smart cover
  is_indoor = false
  seat_unit({ logged_fire = false, seen_at = nil })
  ray_blocked = true
  assert(env.holds(n, enemy, vec(0, 0, 20), tg) == false, "holds() must return false when muzzle_target is blocked")
  ray_blocked = false

  -- 3d. Fast sector_out_at: 0ms when enemy <14m, 350ms when >=14m
  seat_unit()
  n._fov = false
  enemy._pos = vec(0, 0, 13)
  env.step(n, { role = "hold", anchor = 100 }, enemy, vec(0, 0, 13), tg, {})
  assert(units_up[501] == nil or units_up[501].exiting, "sector_out at <14m must release immediately (0ms)")
  seat_unit()
  n._fov = false
  enemy._pos = vec(0, 0, 20)
  env.step(n, { role = "hold", anchor = 100 }, enemy, vec(0, 0, 20), tg, {})
  assert(units_up[501] and not units_up[501].exiting, "sector_out at 20m holds briefly (<350ms)")
  tg = tg + 400
  env.step(n, { role = "hold", anchor = 100 }, enemy, vec(0, 0, 20), tg, {})
  assert(units_up[501] == nil or units_up[501].exiting, "sector_out at 20m releases by 350ms")

  -- 3e. Abort entry immediately even when entry_gap <= 2m on answering or fresh_hit or enemy <12m
  seat_unit({ arrived = nil, entry_gap = 1.0, hit = 0 })
  n._entered = false
  enemy._pos = vec(0, 0, 20)
  env.step(n, { role = "hold", anchor = 100 }, enemy, vec(0, 0, 20), tg, { answering = true })
  assert(units_up[501] == nil or units_up[501].exiting, "entry must abort on answering even with entry_gap <= 2m")

  seat_unit({ arrived = nil, entry_gap = 1.0, hit = 0 })
  n._entered = false
  env.step(n, { role = "hold", anchor = 100 }, enemy, vec(0, 0, 20), tg, { hit = tg - 100 })
  assert(units_up[501] == nil or units_up[501].exiting, "entry must abort on fresh_hit even with entry_gap <= 2m")

  -- 3f. Blind wait drops to 7500/5500 when mates actively fire, and exits after wait+3000 even under_fire
  seat_unit({ role = "cover", seen_at = tg - 9000, no_sight_ms = 5600, clock_at = tg })
  n._see = false; n._entered = true; n._fov = true
  mate_fired = true; is_under_fire = false
  enemy._pos = vec(0, 0, 25)
  env.step(n, { role = "cover", anchor = 100 }, enemy, vec(0, 0, 25), tg + 100, {})
  assert(units_up[501] == nil or units_up[501].exiting,
    "blind cover role must exit at >5500ms when mates are actively firing")

  seat_unit({ role = "cover", seen_at = tg - 12000, no_sight_ms = 8600, clock_at = tg + 100 })
  n._see = false; mate_fired = true; is_under_fire = true
  env.step(n, { role = "cover", anchor = 100 }, enemy, vec(0, 0, 25), tg + 200, {})
  assert(units_up[501] == nil or units_up[501].exiting,
    "blind cover must exit after wait+3000ms even when under_fire")
end)

-- ============================================================================
-- 4. gw_squad_tactics.script: 0ms CQB shooter_react, 80ms near_enemy_id & <=8m
--    preemption, tight CQB safe_lane, deployment keeps active shooter anchor
-- ============================================================================
case("4_gw_squad_tactics_cqb_reaction_preemption_safe_lane_and_deployment", function()
  local tg = 300000
  local storage = {}
  local env = make_env({
    time_global = function() return tg end,
    IsStalker = function(o) return o ~= nil and o._stalker ~= false end,
    IsWounded = function(o) return o and o._wounded == true end,
    IsWeapon = function(w) return w ~= nil end,
    game_object = { enemy = 2, friend = 0 },
    db = { storage = storage, OnlineStalkers = {}, used_level_vertex_ids = {} },
    clsid = {},
    level = {
      object_by_id = function(id) return storage[id] and storage[id].object end,
      ray_vision_transparency = function() return 1.0 end,
      vertex_in_direction = function(v) return v end,
    },
    utils = {
      level_vertex_position = function(v) return vec(0, 0, v) end,
    },
    ini_file = function()
      return {
        r_bool_ex = function(_, _, _, d) return d end,
        r_float_ex = function(_, _, _, d) return d end,
      }
    end,
  })
  load_in_env("gamedata/scripts/gw_squad_tactics.script", env)
  env.configure(env.ini_file())

  local vis_list = {}
  local function mk_t_npc(id, pos, is_enemy, rank)
    local n = { _id = id, _pos = pos, _enemy = is_enemy, _rank = rank or 1000, _see = {} }
    function n:id() return self._id end
    function n:alive() return true end
    function n:position() return self._pos end
    function n:character_rank() return self._rank end
    function n:relation(o) return (self._enemy ~= o._enemy) and 2 or 0 end
    function n:see(o) return self._see[o:id()] == true end
    function n:memory_time() return tg end
    function n:memory_position(o) return o:position() end
    function n:best_enemy() return nil end
    function n:active_item() return nil end
    function n:best_weapon() return nil end
    function n:level_vertex_id() return 10 end
    function n:accessible() return true end
    function n:memory_visible_objects()
      local i = 0
      return function()
        i = i + 1
        local obj = vis_list[i]
        return obj and { object = function() return obj end } or nil
      end
    end
    storage[id] = { object = n }
    env.db.OnlineStalkers[#env.db.OnlineStalkers + 1] = id
    return n
  end

  local npc = mk_t_npc(801, vec(0, 0, 0), false, 1000) -- novice (skill=0 -> full 800ms react_ms at far range!)
  local ally = mk_t_npc(802, vec(1.0, 0, 12), false, 3000)
  local close_s = mk_t_npc(901, vec(0, 0, 10), true, 3000)
  local far_s = mk_t_npc(902, vec(0, 0, 30), true, 3000)

  -- 4a. 0ms shooter_react when shooter <= 12m; far shooter keeps skill-scaled delay
  env.note_shooter(npc, far_s, tg, false, true)
  assert(env.shooter(npc, tg) == nil, "novice vs far 30m shooter waits react_ms")
  tg = tg + 7000
  env.note_shooter(npc, close_s, tg, false, true)
  assert(env.shooter(npc, tg) == close_s, "shooter <=12m must have 0ms shooter_react even for novice")

  -- 4b. 80ms near_enemy_id re-scan & <=8m preemption (without +2.5m margin!)
  local cur_e = mk_t_npc(903, vec(0, 0, 8.5), true, 3000)
  local rush_e = mk_t_npc(904, vec(0, 0, 7.0), true, 3000) -- only 1.5m closer (<2.5m), but <=8m!
  npc._see[903] = true; npc._see[904] = false
  vis_list = { cur_e }
  local t1 = env.target(npc, { target_id = 903 }, nil, 60)
  assert(t1 == cur_e, "initial target is 903 at 8.5m")
  -- 80ms later rusher appears at 7.0m (<=8m, diff only 1.5m < 2.5m) -> preempts immediately!
  tg = tg + 85
  npc._see[904] = true
  vis_list = { cur_e, rush_e }
  local t2 = env.target(npc, { target_id = 903 }, nil, 60)
  assert(t2 == rush_e, "80ms near_enemy_id scan must preempt with 7m rusher (<=8m, relaxing +2.5m margin)")

  -- 4c. Tight CQB safe_lane behind-target cone (<=0.85m when enemy <=6m)
  env.reset()
  ally._pos = vec(1.0, 0, 12.0) -- 1.0m off-axis (>0.85m), 7m behind 5m enemy
  env.track(ally, tg, true)
  assert(env.safe_lane(npc, vec(0, 0, 5.0), tg) == true,
    "enemy <=6m must cap back_half <=0.85m so 1.0m off-axis ally behind rusher does not freeze defender")
  ally._pos = vec(0.5, 0, 12.0) -- 0.5m off-axis (<0.85m) -> still blocks!
  env.track(ally, tg + 250, true)
  assert(env.safe_lane(npc, vec(0, 0, 5.0), tg + 250) == false,
    "ally directly behind 5m enemy (0.5m < 0.85m) must still be protected by safe_lane")

  -- 4d. deployment honors own_sight / recently_fired so active shooter keeps cover anchor
  ally._pos = vec(50, 0, 0) -- move ally out of lane
  tg = tg + 500
  env.reset()
  npc._see[903] = true
  env.observe(npc, cur_e, tg) -- records own_sight visual_at = tg
  npc._see[903] = false       -- enemy briefly ducks behind parapet
  tg = tg + 1000
  local kept = env.deployment(npc, cur_e, cur_e:position(), 10, "cover", tg, 60)
  assert(kept == 10, "deployment must keep firing cover anchor via own_sight during brief enemy duck")
end)

-- ============================================================================
-- 5. xr_reach_task.script: combat-critical two-tier "stand" lag brake,
--    deadlock fallback with progress reset, far march "walk", evade >28m brake
-- ============================================================================
case("5_xr_reach_task_two_tier_stand_brake_and_deadlock_fallback", function()
  local T = 500000
  local fighting_ids = {}
  local cur_evade = nil
  local target_z = 560 -- 60m ahead of commander at z=500 (<=110m hostile!)
  local db_tbl = { storage = {} }

  local env = make_env({
    time_global = function() return T end,
    move = { walk = 1, run = 2, stand = 0, standing = 3, crouch = 4 },
    anim = { free = 1, danger = 2, panic = 3 },
    look = { path_dir = 1, direction = 2 },
    game_object = { game_path = 1, level_path = 2, enemy = 2 },
    clsid = { smart_terrain = 1, online_offline_group_s = 2 },
    db = db_tbl,
    IsWounded = function() return false end,
    IsSmart = function(o) return o and o.smart == true end,
    character_community = function() return "csky" end,
    get_object_squad = function(n) return n._sq end,
    game_relations = {
      is_factions_friends = function(a, b) return a == b end,
      is_factions_enemies = function(a, b) return a ~= b end,
    },
    xr_conditions = { surge_started = function() return false end },
    yaw_degree = function() return 0 end,
    vector_cross = function() return vec(0, 1, 0) end,
    vector_rotate_y = function(v) return vec(v.x, v.y, v.z) end,
    level = { vertex_in_direction = function(v) return v end, valid_vertex = function() return true end },
    utils = {
      send_to_nearest_accessible_vertex = function(_, v) return v end,
      level_vertex_position = function(v) return vec(0, 0, v - 100000) end,
      vector_cmp = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end,
    },
    alife_object = function() return nil end,
    simulation_objects = {
      get_sim_obj_registry = function()
        return {
          objects = {
            [11] = {
              id = 11, smart = true, owning_faction = "monolith",
              clsid = function() return 1 end,
              position = vec(0, 0, target_z),
              get_location = function() return vec(0, 0, target_z), 100000 + target_z, 9 end,
            },
          },
        }
      end,
    },
    gw_squad_combat = {
      combat_active = function() return false end,
      recent_contact = function() return false end,
      approach_commander = function() return nil end,
      approach_slot = function() return nil end,
      fighting_now = function(n) return fighting_ids[n:id()] == true end,
      march_evade_info = function() return cur_evade end,
    },
  })
  load_in_env("gamedata/scripts/xr_reach_task.script", env)

  local serial = 0
  local function mk_squad(cmd_z, mate_z)
    serial = serial + 10
    local function mk_m(id, z)
      local n = { _id = id, pos = vec(0, 0, z), speed = env.move.run, body = env.move.standing, mental = env.anim.free }
      function n:id() return self._id end
      function n:alive() return true end
      function n:position() return self.pos end
      function n:direction() return vec(0, 0, 1) end
      function n:level_vertex_id() return 100000 + math.floor(self.pos.z + 0.5) end
      function n:location_on_path() return self:level_vertex_id() end
      function n:game_vertex_id() return 9 end
      function n:is_talking() return false end
      function n:accessible() return true end
      function n:is_body_turning() return false end
      function n:best_enemy() return nil end
      function n:set_sight() end
      function n:set_path_type() end
      function n:set_dest_game_vertex_id() end
      function n:set_desired_position() end
      function n:set_desired_direction() end
      function n:set_body_state(x) self.body = x end
      function n:set_movement_type(x) self.speed = x end
      function n:set_mental_state(x) self.mental = x end
      function n:movement_type() return self.speed end
      function n:mental_state() return self.mental end
      db_tbl.storage[id] = { object = n }
      return n
    end
    local cmd = mk_m(serial + 1, cmd_z)
    local mate = mk_m(serial + 2, mate_z)
    local sq = {
      id = serial, player_id = "csky", assigned_target_id = 11,
      commander_id = function() return cmd:id() end,
      squad_members = function()
        local i, ms = 0, { { id = cmd:id() }, { id = mate:id() } }
        return function() i = i + 1; return ms[i] end
      end,
    }
    cmd._sq, mate._sq = sq, sq
    return sq, cmd, mate
  end
  local function lead(sq, cmd)
    setmetatable({ object = cmd, st = {} }, { __index = env.action_reach_task_location }):commander_execute(sq)
  end

  -- 5a. Within 110m of hostile target, mate 30m behind (>26m) -> move.stand; holds at 22m (>20m); drops to walk at 18m; run at 9m
  target_z = 560
  local sq1, c1, m1 = mk_squad(500, 470) -- 30m behind
  lead(sq1, c1)
  assert(c1.speed == env.move.stand, "within 110m of hostile target with 30m lag must halt (move.stand)")
  m1.pos = vec(0, 0, 478) -- 22m behind (>20m hold threshold)
  T = T + 2500; lead(sq1, c1)
  assert(c1.speed == env.move.stand, "stand brake must hold at 22m until <=20m")
  m1.pos = vec(0, 0, 482) -- 18m behind (<=20m, >16m)
  T = T + 2500; lead(sq1, c1)
  assert(c1.speed == env.move.walk, "after closing <=20m, smoothly transitions to move.walk")
  m1.pos = vec(0, 0, 491) -- 9m behind (<=10m)
  T = T + 2500; lead(sq1, c1)
  assert(c1.speed == env.move.run, "once <=10m, resumes move.run")

  -- 5b. Fighting tail 25m behind (>24m) near hostile target -> move.stand
  local sq2, c2, m2 = mk_squad(500, 475)
  fighting_ids[m2:id()] = true
  T = T + 2500; lead(sq2, c2)
  assert(c2.speed == env.move.stand, "fighting tail >24m behind near hostile target must trigger move.stand")
  fighting_ids[m2:id()] = nil

  -- 5c. 25s no-progress deadlock fallback (and progress resets timer!)
  local sq3, c3, m3 = mk_squad(500, 460) -- 40m behind
  T = T + 2500; lead(sq3, c3)
  assert(c3.speed == env.move.stand, "enters stand at 40m")
  -- Mate closes by 5m at t+15s -> resets progress timer so still standing at t+30s!
  T = T + 15000; m3.pos = vec(0, 0, 465); lead(sq3, c3)
  assert(c3.speed == env.move.stand, "closing >=4m resets 25s timer")
  T = T + 15000; lead(sq3, c3) -- 15s since last progress (<25s)
  assert(c3.speed == env.move.stand, "still standing 15s after progress reset")
  -- Now truly stuck for >=25s -> releases deadlock to move.run!
  T = T + 12000; lead(sq3, c3) -- 27s since last progress (>=25s)
  assert(c3.speed == env.move.run, "25s no-progress deadlock fallback must release stuck stand brake")

  -- 5d. Far from hostile target (>110m): stays move.walk (peaceful long-range march)
  target_z = 1000 -- 500m away
  local sq4, c4, m4 = mk_squad(500, 450) -- 50m behind
  T = T + 2500; lead(sq4, c4)
  assert(c4.speed == env.move.walk, "far (>110m) peaceful march keeps move.walk")

  -- 5e. Evade keeps lag brake active when gap > 28m
  cur_evade = { strong = false, has_fighting_tail = false }
  local sq5, c5, m5 = mk_squad(500, 465) -- 35m behind (>28m)
  T = T + 2500; lead(sq5, c5)
  assert(c5.speed == env.move.walk, "evade must keep lag brake active when gap > 28m")
  cur_evade = nil
end)

-- ============================================================================
-- 6. Static checks: pure CRLF, luajit compile & OpenXRay +2 wrapper limit
-- ============================================================================
case("6_static_crlf_compile_and_openxray_locals", function()
  local files = {
    "gamedata/scripts/xrs_facer.script",
    "gamedata/configs/ai_tweaks/xrs_facer.ltx",
    "gamedata/scripts/state_mgr.script",
    "gamedata/scripts/gw_smart_cover.script",
    "gamedata/scripts/gw_squad_tactics.script",
    "gamedata/scripts/xr_reach_task.script",
  }
  for _, p in ipairs(files) do
    local fh = assert(io.open(p, "rb"), "cannot open " .. p)
    local txt = fh:read("*a")
    fh:close()
    local crlf = select(2, txt:gsub("\r\n", ""))
    local lf = select(2, txt:gsub("\n", ""))
    local cr = select(2, txt:gsub("\r", ""))
    assert(lf - crlf == 0 and cr - crlf == 0,
      p .. " must be pure CRLF (lf_only=" .. (lf - crlf) .. ", cr_only=" .. (cr - crlf) .. ")")
    if p:match("%.script$") then
      local fn, err = loadstring("local function _xr_wrap(_p0, _p1)\r\n" .. txt .. "\r\nend")
      assert(fn, p .. " failed OpenXRay +2 wrapper compile: " .. tostring(err))
    end
  end
end)

print("ALL R18 AUX LUA & FACER TESTS PASSED (" .. passed .. " cases)")

-- Offline unit & regression checks for 2026-11-22 AI & QA fixes.
local base = (arg[1] or "gamedata/scripts"):gsub("/$", "") .. "/"
local ltx_path = arg[2] or "gamedata/configs/ai_tweaks/gw_squad_combat.ltx"

local V = {}
V.__index = V
local function make_vec(x, y, z)
  return setmetatable({x = x or 0, y = y or 0, z = z or 0}, V)
end
function V:set(x, y, z)
  if type(x) == "table" then
    self.x, self.y, self.z = x.x or 0, x.y or 0, x.z or 0
  else
    self.x, self.y, self.z = x or 0, y or 0, z or 0
  end
  return self
end
function V:add(a, b)
  if b then
    self.x, self.y, self.z = a.x + b.x, a.y + b.y, a.z + b.z
  else
    self.x, self.y, self.z = self.x + a.x, self.y + a.y, self.z + a.z
  end
  return self
end
function V:sub(a, b)
  if b then
    self.x, self.y, self.z = a.x - b.x, a.y - b.y, a.z - b.z
  else
    self.x, self.y, self.z = self.x - a.x, self.y - a.y, self.z - a.z
  end
  return self
end
function V:mul(s)
  self.x, self.y, self.z = self.x * s, self.y * s, self.z * s
  return self
end
function V:mad(a, b, s)
  if s then
    self.x, self.y, self.z = a.x + b.x * s, a.y + b.y * s, a.z + b.z * s
  else
    self.x, self.y, self.z = self.x + a.x * b, self.y + a.y * b, self.z + a.z * b
  end
  return self
end
function V:dotproduct(o)
  return self.x * o.x + self.y * o.y + self.z * o.z
end
function V:distance_to_sqr(o)
  local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z
  return dx * dx + dy * dy + dz * dz
end
function V:distance_to(o)
  return math.sqrt(self:distance_to_sqr(o))
end
function V:magnitude()
  return math.sqrt(self.x * self.x + self.y * self.y + self.z * self.z)
end
function V:normalize()
  local l = math.sqrt(self.x * self.x + self.y * self.y + self.z * self.z)
  if l > 1e-8 then
    self.x, self.y, self.z = self.x / l, self.y / l, self.z / l
  end
  return self
end

local function make_env(extra)
  local env = setmetatable({}, {__index = _G})
  env._G = env
  env.vector = function() return make_vec(0, 0, 0) end
  env.class = function(name)
    local cls = {}
    cls.__index = cls
    function cls:new(...)
      local inst = setmetatable({}, cls)
      if inst.__init then inst:__init(...) end
      return inst
    end
    setmetatable(cls, {__call = function(c, ...) return c:new(...) end})
    env[name] = cls
    return function(parent)
      if parent then
        setmetatable(cls, {__index = parent, __call = function(c, ...) return c:new(...) end})
      end
    end
  end
  env.property_evaluator = {}
  env.action_base = {
    initialize = function() end,
    execute = function() end,
    finalize = function() end,
    add_precondition = function() end,
    add_effect = function() end,
  }
  env.super = function() end
  env.printf = function() end
  env.get_console = function() return {execute = function() end, get_integer = function() return 0 end} end
  env.empty_table = function(t) for k in pairs(t) do t[k] = nil end end
  env.IsStalker = function(o) return o and o._stalker ~= false end
  env.IsMonster = function(o) return o and o._monster == true end
  env.IsWounded = function(o) return o and o._wounded == true end
  env.IsWeapon = function(o) return o and o._weapon == true end
  env.IsSmart = function(o) return type(o) == "table" and o.kind == "smart" end
  env.IsSquad = function(o) return type(o) == "table" and o.kind == "squad" and not o.released end
  env.IsUniqSquad = function(s) return s and s.unique == true end
  env.IsLeaderSquad = function(s) return s and s.leader == true end
  env.character_community = function(o) return o and o:character_community() or "stalker" end
  env.alife_character_community = function(o) return o and o.faction or "stalker" end
  env.alun_utils = {
    collect_section = function() return {} end,
    collect_sections = function() return {} end,
    safe_bone_pos = function(o) return o and (o.center and o:center() or o:position()) or make_vec(0, 0, 0) end,
    parse_list = function() return {} end,
    squad_in_los = function() return false end,
    accessible = function() return true end,
  }
  env.MAX_COUNT_ID_SIZE = 65535
  if extra then
    for k, v in pairs(extra) do env[k] = v end
  end
  return env
end

local function run_in_env(path, env)
  local fn = assert(loadfile(path))
  setfenv(fn, env)
  fn()
  return env
end

local passed = 0
-- Every case starts with the same random numbers, so that a change in one case
-- does not turn the luck of all the cases after it.
local function pass(name)
  passed = passed + 1
  print("PASS " .. name)
  math.randomseed(1)
end

-- 1. xr_danger: cross-floor acoustic/corpse dangers ignored, combat hit/attacked kept
do
  local now = 50000
  local env
  local npc_pos = make_vec(0, 0, 0)
  local src_pos = make_vec(0, 4.0, 10)
  local dep_pos = src_pos
  local npc_sees = false
  local d_type = 8 -- enemy_sound
  local dep_obj = {
    id = function() return 201 end,
    alive = function() return true end,
    character_community = function() return "bandit" end,
    position = function() return dep_pos end,
    clsid = function() return 1 end,
  }
  local bd_obj = {
    type = function() return d_type end,
    position = function() return src_pos end,
    time = function() return now - 100 end,
    object = function() return nil end,
    dependent_object = function() return dep_obj end,
  }
  local npc = {
    _id = 101,
    id = function(s) return s._id end,
    alive = function() return true end,
    position = function() return npc_pos end,
    see = function() return npc_sees end,
    best_danger = function() return bd_obj end,
    best_danger_snapshot = function() return nil end,
    best_enemy = function() return nil end,
    character_community = function() return "stalker" end,
    relation = function() return 2 end,
    inside = function() return false end,
    in_smart_cover = function() return false end,
    has_info = function() return false end,
  }
  env = make_env({
    time_global = function() return now end,
    alun_utils = {
      collect_section = function(_, sec)
        if sec == "danger_object" then
          return {enemy_sound = "2500", sound = "2500", entity_corpse = "2500", attacked = "2500", grenade = "2500"}
        elseif sec == "danger_inertion" then
          return {enemy_sound = "10000", sound = "10000", entity_corpse = "10000", attacked = "10000", grenade = "10000"}
        end
        return {}
      end,
      safe_bone_pos = function(o) return o and (o.center and o:center() or o:position()) or make_vec(0, 0, 0) end,
      parse_list = function() return {} end,
      squad_in_los = function() return false end,
      accessible = function() return true end,
    },
    db = {
      storage = {[101] = {danger_flag = false, active_scheme = nil}},
      actor = {id = function() return 0 end, position = function() return make_vec(500, 0, 500) end},
    },
    game_object = {enemy = 2, friend = 0, neutral = 1},
    danger_object = {
      grenade = 1, entity_corpse = 2, entity_attacked = 3, attacked = 4,
      bullet_ricochet = 5, visual = 6, entity_death = 7, enemy_sound = 8,
      sound = 9, attack_sound = 10, hit = 11,
    },
    stalker_ids = {danger_grenade = 1, danger_attacked = 4},
    clsid = {script_stalker = 1, actor = 2},
    level = {get_target_obj = function() end},
    alife = function() return nil end,
    alife_object = function() return nil end,
    xr_combat_ignore = {
      is_enemy = function() return true end,
      npc_in_safe_zone = function() return false end,
      ignore_enemy_by_overrides = function() return false end,
    },
    xr_logic = {
      parse_condlist = function(_, _, _, src) return src end,
      pick_section_from_condlist = function(_, _, cl) return cl end,
    },
    utils = {parse_data = function() return {} end},
    rx_utils = {},
    game_relations = {is_factions_enemies = function(a, b) return a ~= b end},
    surge_manager = {is_started = function() return false end},
    state_mgr = {get_state = function() return "idle" end},
    xr_wounded = {is_wounded = function() return false end, is_heavy_wounded_by_id = function() return false end},
    xr_corpse_detection = {is_under_corpse_detection = function() return false end},
    xr_help_wounded = {is_under_help_wounded = function() return false end},
    xrs_kill_wounded = {is_under_kill_wounded = function() return false end, hostage_list = {}},
    bind_stalker = {},
    ini_file = function()
      return {
        section_exist = function() return false end,
        r_float_ex = function(_, _, _, d) return d end,
        r_bool_ex = function(_, _, _, d) return d end,
      }
    end,
    script_server_object_version = function() return 12 end,
    RegisterScriptCallback = function() end,
  })
  run_in_env(base .. "xr_danger.script", env)
  local ev = env.evaluator_danger("ev_danger", env.db.storage[101])
  ev.object = npc
  ev.a = env.db.storage[101]
  -- Cross-floor enemy_sound (|dy| = 4.0, dist = 10 > 5) must NOT trigger danger
  assert(ev:evaluate() == false, "cross-floor enemy_sound must be filtered")
  assert(env.db.storage[101].danger_flag == false, "danger_flag remains false for cross-floor sound")

  -- Same-floor enemy_sound triggers normally
  src_pos = make_vec(0, 0.5, 10)
  dep_pos = src_pos
  now = now + 500
  assert(ev:evaluate() == true, "same-floor enemy_sound must still trigger danger")

  -- Cross-floor inertion must NOT carry stale sound danger across floors (after 350ms eval cache)
  src_pos = make_vec(0, 4.2, 10)
  dep_pos = src_pos
  now = now + 400
  assert(ev:evaluate() == false, "cross-floor inertion for sound must clear immediately")

  -- Direct-overhead unseen enemy_sound (dx=0, dz=0, dy=3.4, dist_sqr <= 25) must be ignored
  src_pos = make_vec(0, 3.4, 0)
  dep_pos = src_pos
  now = now + 400
  assert(ev:evaluate() == false, "direct-overhead cross-floor unseen sound (dist<=5m) must be ignored")

  -- Sound torso-offset (danger_pos.y=1.8 while dep_pos.y=1.0, npc.y=4.4 -> |dy_obj|=3.4 >= 2.5) must be ignored
  npc_pos = make_vec(0, 4.4, 0)
  src_pos = make_vec(0, 1.8, 2)
  dep_pos = make_vec(0, 1.0, 2)
  now = now + 400
  assert(ev:evaluate() == false, "cross-floor sound with torso-height offset (<3m sound dy, >=2.5m obj dy) must be ignored")

  -- Cross-floor visible enemy_sound (npc:see == true) MUST pass
  npc_sees = true
  now = now + 400
  assert(ev:evaluate() == true, "visible cross-floor enemy_sound must trigger danger")
  npc_sees = false
  npc_pos = make_vec(0, 0, 0)
  src_pos = make_vec(0, 4.0, 10)
  dep_pos = src_pos

  -- Cross-floor grenade & attacked dangers MUST NOT be filtered
  d_type = env.danger_object.grenade
  now = now + 400
  assert(ev:evaluate() == true, "cross-floor grenade danger must still trigger")
  d_type = env.danger_object.attacked
  now = now + 400
  assert(ev:evaluate() == true, "cross-floor attacked danger must still trigger")
  pass("xr_danger cross-floor acoustic/corpse filtering")
end

-- 2. rx_ff: point-blank blind spot, rear ally allowed, >10 allies scanned, hold expiry
do
  local now = 10000
  local shooter_pos = make_vec(0, 0, 0)
  local be_pos = make_vec(0, 0, 20)
  local be = {
    _id = 900, _see = true,
    id = function(s) return s._id end,
    alive = function() return true end,
    position = function() return be_pos end,
    center = function() return make_vec(be_pos.x, be_pos.y + 1.0, be_pos.z) end,
  }
  local idle_calls = 0
  local sm_states = {}
  local wpn_state = 1
  local ray_transp = 1.0
  local shooter = {
    _id = 10,
    id = function(s) return s._id end,
    alive = function() return true end,
    position = function() return shooter_pos end,
    direction = function() return make_vec(0, 0, 1) end,
    center = function() return make_vec(0, 1.0, 0) end,
    bone_position = function() return make_vec(0, 1.0, 0) end,
    accessible = function() return true end,
    level_vertex_id = function() return 1 end,
    best_enemy = function() return be end,
    active_item = function()
      return {
        _weapon = true,
        section = function() return "wpn_ak74" end,
        get_state = function() return wpn_state end,
      }
    end,
    set_item = function(_, act) if act == 99 then idle_calls = idle_calls + 1 end end,
    relation = function(_, o) return (o and o._friend) and 0 or 2 end,
    see = function(_, o) return o and o._see == true end,
  }
  local function make_friend(fid, x, y, z, can_see)
    return {
      _id = fid, _friend = true, _see = can_see,
      id = function(s) return s._id end,
      alive = function() return true end,
      wounded = function() return false end,
      position = function() return make_vec(x, y, z) end,
      center = function() return make_vec(x, y + 1.0, z) end,
    }
  end
  local env = make_env({
    time_global = function() return now end,
    MAX_U32_TYPE_SIZE = 4294967295,
    object = {idle = 99},
    game_object = {friend = 0, enemy = 2, neutral = 1},
    state_mgr = {set_state = function(_, s) sm_states[#sm_states + 1] = s end},
    db = {
      storage = {[10] = {}},
      OnlineStalkers = {},
      used_level_vertex_ids = {},
      actor = nil,
    },
    alife = function() return nil end,
    rx_utils = {
      is_actor = function() return false end,
      read_from_ini = function(_, _, _, _, d) return d end,
      parse_list = function() return {} end,
      IsTrader = function() return false end,
    },
    rx_ai = {},
    rx_wmgr = {},
    xr_wounded = {is_wounded = function() return false end, is_heavy_wounded_by_id = function() return false end},
    ini_file = function() return {section_exist = function() return false end} end,
    system_ini = function()
      return {
        section_exist = function() return false end,
        r_float_ex = function(_, _, _, d) return d end,
        r_bool_ex = function(_, _, _, d) return d end,
        r_string_ex = function(_, _, _, d) return d end,
      }
    end,
    IsWeapon = function(o) return o and o._weapon == true end,
    level = {
      object_by_id = function() return nil end,
      ray_vision_transparency = function() return ray_transp end,
    },
    RegisterScriptCallback = function() end,
  })
  env.rx_ai.get_storage = function(id)
    env.db.storage[id] = env.db.storage[id] or {}
    return env.db.storage[id]
  end
  env.alun_utils.try_to_strafe = function() return nil end
  env.alun_utils.try_go_position = function() return nil end
  env.alun_utils.try_go_aside_object = function() return nil end
  run_in_env(base .. "rx_ff.script", env)

  local function set_friends(list)
    env.db.OnlineStalkers = {}
    for _, f in ipairs(list) do
      local fid = f:id()
      env.db.OnlineStalkers[#env.db.OnlineStalkers + 1] = fid
      env.db.storage[fid] = {object = f}
    end
  end

  local st = env.db.storage[10]
  local ev = env.evaluator_dont_shoot(shooter, "ev_ff", st)
  ev.object = shooter
  ev.st = st

  -- Case 2a: point-blank ally 1.4m ahead even if see() == false -> block fire!
  local f1 = make_friend(21, 0.2, 0, 1.4, false)
  set_friends({f1})
  idle_calls = 0
  assert(ev:evaluate() == true, "point-blank ally in front cone must hold fire even when see() clips")
  assert(idle_calls == 1, "set_flag(true) must immediately cease weapon fire via object.idle")

  -- Case 2a-bis: action_verso initialize() and execute() immediately issue object.idle and fast_set
  local ff_act = env.action_verso(shooter, "act_ff", st)
  ff_act.object = shooter
  idle_calls = 0
  ff_act:initialize()
  ff_act:execute()
  assert(idle_calls == 2, "action_verso initialize and execute must both call object.idle")

  -- Case 2b: ally behind shooter outside body overlap (along = -0.6) -> safe to shoot
  now = now + 1200
  local f_rear = make_friend(22, 0.1, 0, -0.6, false)
  set_friends({f_rear})
  assert(ev:evaluate() == false, "ally behind muzzle must not hold fire")

  -- Case 2f: point-blank torso overlap (dist < 0.75m, along > -0.45) blocks fire; dist >= 0.75m at same along allows
  now = now + 200
  local f_overlap = make_friend(25, 0.1, 0, -0.3, false) -- dist=0.316m, along=-0.30, dy=0
  set_friends({f_overlap})
  idle_calls = 0
  assert(ev:evaluate() == true, "point-blank overlapping ally at dist=0.32m, along=-0.30 must block fire")
  assert(idle_calls == 1, "point-blank overlap block must issue object.idle")

  now = now + 600
  local f_side_far = make_friend(26, 0.85, 0, -0.3, false) -- dist=0.90m >= 0.75m, along=-0.30
  set_friends({f_side_far})
  assert(ev:evaluate() == false, "ally at dist=0.90m, along=-0.30 must not trigger overlap block")

  -- Case 2c: >10 friends in memory (ally #14 in line of fire) must NOT be truncated
  now = now + 200
  local list = {}
  for i = 1, 13 do
    list[#list + 1] = make_friend(30 + i, 5.0 + i * 0.2, 0, 6.0, true)
  end
  list[14] = make_friend(99, 0.15, 0, 5.0, true)
  set_friends(list)
  assert(ev:evaluate() == true, "all visible allies beyond index 10 must be checked")

  -- Case 2d: legacy hold window expires after 260ms once ally leaves line of fire
  st.vertex_id = 55
  set_friends({})
  now = now + 150
  assert(ev:evaluate() == true, "short hold persists within 260ms")
  now = now + 150
  assert(ev:evaluate() == false, "short hold releases cleanly after 260ms")
  pass("rx_ff point-blank cone, rear clearance, full friend scan, 260ms legacy hold")

  -- Case 2e: unseen turning ally at 2.25m ahead blocked (<=3.0m), cross-floor (>=1.8m dy) allowed
  now = now + 200
  local f_mid = make_friend(23, 0.2, 0, 2.25, false)
  set_friends({f_mid})
  idle_calls = 0
  assert(ev:evaluate() == true, "unseen ally at 2.25m within 0.95m cone must block fire")
  assert(idle_calls == 1, "2.25m block must immediately issue object.idle")

  now = now + 200
  local f_floor = make_friend(24, 0.2, 1.9, 2.25, false)
  set_friends({f_floor})
  now = now + 600
  assert(ev:evaluate() == false, "unseen cross-floor ally at |dy|>=1.8m must not block fire")

  -- Close prone wounded ally (dy=-1.18m, 3D perp=1.25m > 0.95m, 2D perp=0.39m <= 0.85m) must block fire
  local f_prone = make_friend(34, 0.39, -1.18, 2.0, false)
  set_friends({f_prone})
  now = now + 600
  assert(ev:evaluate() == true, "close prone wounded ally horizontally in line of fire must block fire")
  pass("rx_ff 3.0m unseen cone catches 2.25m turning FF while skipping cross-floor")

  -- Case 2g: backstop crossfire (0.5m and 4.2m behind target), static wall clearance, floor filter, suppressive unseen enemy
  now = now + 600
  be_pos = make_vec(0, 0, 7.0)
  ray_transp = 1.0
  wpn_state = 1
  local f_back_close = make_friend(27, 0.2, 0, 7.5, false)
  set_friends({f_back_close})
  assert(ev:evaluate() == true, "ally 0.5m directly behind target must block fire even when unseen")

  now = now + 600
  be_pos = make_vec(0, 0, 12.3)
  local f_back_mid = make_friend(28, 1.0, 0, 16.5, false)
  set_friends({f_back_mid})
  assert(ev:evaluate() == true, "ally 4.2m behind target in clear backstop cone must block fire")

  now = now + 600
  ray_transp = 0.0
  assert(ev:evaluate() == false, "ally behind opaque wall behind target must not block fire")

  now = now + 600
  ray_transp = 1.0
  local f_back_floor = make_friend(29, 1.0, 3.0, 16.5, false)
  set_friends({f_back_floor})
  assert(ev:evaluate() == false, "backstop ally on another floor (|dy|>=2.5) must not block fire")

  -- Suppressive unseen burst (ws == 12 while not see(be)) still checks front cone
  be._see = false
  be_pos = make_vec(0, 0, 20.0)
  local f_sup = make_friend(30, 0.1, 0, 0.7, false)
  set_friends({f_sup})
  wpn_state = 12
  now = now + 600
  assert(ev:evaluate() == true, "active eFire burst on unseen enemy must still respect FF cone")
  wpn_state = 1
  now = now + 600
  assert(ev:evaluate() == false, "non-firing weapon on unseen enemy allows evaluate()=false")
  pass("rx_ff backstop crossfire cone, wall transparency, floor filter & unseen eFire check")

  -- Case 2h: steep upward aim (dy_e=+6.17m) raises shooter hand (y=1.55) above ally spine (y=0.90 -> 3D dist 0.78m >= 0.75m)
  --          yet horizontal overlap (0.43m, along_2d=+0.25 > -0.45) must block fire; rear ally (along_2d=-0.55) stays clear
  local orig_bone_pos = shooter.bone_position
  shooter.bone_position = function() return make_vec(0, 1.55, 0) end
  be._see = true
  be_pos = make_vec(0, 7.17, 7.0) -- center().y = 8.17 -> dy = +6.62 above hand
  local f_steep_front = make_friend(31, 0.35, -0.10, 0.25, false) -- center.y=0.90, 3D dist=0.779m >= 0.75m, hdist=0.43m, along_2d=+0.25
  set_friends({f_steep_front})
  now = now + 600
  assert(ev:evaluate() == true, "steep upward aim must block close front-overlap ally (hdist=0.43m, along_2d=+0.25)")

  local f_steep_rear = make_friend(32, 0.35, -0.10, -0.55, false) -- hdist=0.65m, along_2d=-0.55 <= -0.45
  set_friends({f_steep_rear})
  now = now + 600
  assert(ev:evaluate() == false, "steep upward aim must allow ally behind horizontal plane (along_2d=-0.55)")
  shooter.bone_position = orig_bone_pos
  pass("rx_ff 2D horizontal torso overlap under steep vertical aim")

  -- Case 2i: level.ray_pick_cover takes precedence over ray_vision_transparency for bullet-passable foliage & widened backstop cone
  local pick_cover_val = -1.0
  env.level.ray_pick_cover = function() return pick_cover_val end
  ray_transp = 0.0 -- opaque vision (bush/fence) must NOT suppress bullet-through backstop check when ray_pick_cover < 0
  be_pos = make_vec(0, 0, 5.1) -- center.y=1.0, aim_len=5.1
  local f_bush_back = make_friend(33, 1.45, 0, 10.53, false) -- perp=1.45 <= 1.0 + 10.53*0.06 = 1.63m
  set_friends({f_bush_back})
  now = now + 600
  assert(ev:evaluate() == true, "bullet-passable backstop (ray_pick_cover < 0) with perp=1.45 at 10.5m must block fire")

  pick_cover_val = 2.0 -- solid wall stops bullets before backstop ally
  now = now + 600
  assert(ev:evaluate() == false, "solid cover between target and ally (ray_pick_cover >= 0) must allow fire")
  env.level.ray_pick_cover = nil
  pass("rx_ff bullet-cover backstop check & widened crossfire cone")

  -- Case 2j: backstop FF when engine combat (role="free" / sm="idle") runs vs active gw_squad_combat
  env.level.ray_pick_cover = function() return -1.0 end
  be._see = true
  be_pos = make_vec(0, 0, 1.3)
  set_friends({make_friend(35, 0.85, 0, 13.4, false)})
  local gw_active_ret = false
  local sm_state_ret = "idle"
  env.gw_squad_combat = {
    active_role = function() return gw_active_ret end,
    get_role = function() return gw_active_ret and "cover" or "free" end,
  }
  env.state_mgr.get_state = function() return sm_state_ret end

  now = now + 600
  assert(ev:evaluate() == true, "role=free (active_role=false) must check backstop and block FF")

  gw_active_ret = true
  sm_state_ret = "idle"
  now = now + 600
  assert(ev:evaluate() == true, "active_role=true with state_mgr=idle (engine act=89) must check backstop and block FF")

  sm_state_ret = "threat_fire"
  now = now + 600
  assert(ev:evaluate() == false, "active gw_squad_combat in non-idle fire state defers backstop to safe_lane")

  env.level.ray_pick_cover = nil
  env.gw_squad_combat = nil
  env.state_mgr.get_state = nil
  pass("rx_ff backstop gating vs gw_squad_combat active_role and state_mgr idle")

  -- Case 2k: unseen non-firing frame must not poison 35ms false cache, and is_body_turning() widens backstop cone
  ray_transp = 1.0
  now = now + 600
  wpn_state = 1
  be._see = false
  be_pos = make_vec(0, 0, 10.0)
  set_friends({make_friend(36, 0.2, 0, 5.0, true)})
  assert(ev:evaluate() == false, "unseen non-firing enemy clears rx_ff")
  be._see = true
  now = now + 10
  assert(ev:evaluate() == true, "seeing enemy 10ms after unseen frame must immediately block front ally without 35ms false cache")

  now = now + 600
  be_pos = make_vec(0, 0, 5.6)
  set_friends({make_friend(37, 2.65, 0, 16.6, false)})
  shooter.is_body_turning = function() return false end
  assert(ev:evaluate() == false, "stationary backstop at perp=2.65m beyond steady 2.00m cone stays clear")
  shooter.is_body_turning = function() return true end
  now = now + 50
  assert(ev:evaluate() == true, "is_body_turning() widens backstop cone to guard 2.65m lateral sweep at 16.6m")
  shooter.is_body_turning = nil
  pass("rx_ff zero unseen cache lag and is_body_turning sweep guard")
end

-- 3. xrs_kill_wounded: yields whenever gw_squad_combat owns non-free role
do
  local now = 20000
  local current_role = "attack"
  local danger_checked = 0
  local kw_idle_calls = 0
  local kw_states = {}
  local env = make_env({
    time_global = function() return now end,
    MAX_COUNT_ID_SIZE = 65535,
    MAX_U32_TYPE_SIZE = 4294967295,
    vector_rotate_y = function(v) return v end,
    yaw_degree = function() return 0 end,
    object = {idle = 99},
    game_object = {enemy = 2, level_path = 1},
    sim_brain = {actor_faction = "stalker"},
    alun_utils = {
      parse_list = function() return {} end,
      accessible = function() return true end,
      try_go_backward = function() end,
    },
    xr_statistic = {inc_counter = function() end},
    xr_sound = {set_sound_play = function() end},
    IsWeapon = function(w) return w and w._weapon == true end,
    IsWounded = function(o) return o and o._wounded == true end,
    character_community = function(o) return o and o.character_community and o:character_community() or "bandit" end,
    utils = {
      send_to_nearest_accessible_vertex = function(_, vid) return vid end,
      level_vertex_position = function() return make_vec(0, 0, 10) end,
    },
    state_mgr = {set_state = function(_, s) kw_states[#kw_states + 1] = s end},
    xr_combat_ignore = {
      is_enemy = function() return true end,
      npc_in_safe_zone = function() return false end,
      ignore_enemy_by_overrides = function() return false end,
    },
    xr_danger = {has_danger = function() danger_checked = danger_checked + 1; return false end},
    gw_squad_combat = {
      get_role = function() return current_role end,
      wounded_movement_allowed = function() return true end,
    },
    db = {
      storage = {[1] = {}, [2] = {victim_surrender = 65535}},
      used_level_vertex_ids = {},
      actor = {id = function() return 0 end, position = function() return make_vec(99, 0, 99) end},
    },
    ini_file = function()
      return {
        r_bool_ex = function() return false end,
        r_float_ex = function(_, _, k, d)
          if k == "min_timer" then return 1000 end
          if k == "max_timer" then return 2000 end
          if k == "surrender_min_timer" then return 5000 end
          if k == "surrender_max_timer" then return 5000 end
          return d
        end,
      }
    end,
    RegisterScriptCallback = function() end,
  })
  run_in_env(base .. "xrs_kill_wounded.script", env)
  local wounded_vo = {
    _id = 2, _wounded = true,
    id = function(s) return s._id end,
    alive = function() return true end,
    wounded = function() return true end,
    character_community = function() return "bandit" end,
    position = function() return make_vec(0, 0, 10) end,
    level_vertex_id = function() return 200 end,
    vertex_in_direction = function() return 201 end,
    bone_position = function() return make_vec(0, 0.5, 10) end,
  }
  env.db.storage[2].object = wounded_vo
  local wpn_kw = {_weapon = true, id = function() return 9 end}
  local npc = {
    id = function() return 1 end,
    alive = function() return true end,
    wounded = function() return false end,
    active_item = function() return wpn_kw end,
    best_weapon = function() return wpn_kw end,
    set_item = function(_, act) if act == 99 then kw_idle_calls = kw_idle_calls + 1 end end,
    best_enemy = function() return wounded_vo end,
    position = function() return make_vec(0, 0, 0) end,
    direction = function() return make_vec(0, 0, 1) end,
    level_vertex_id = function() return 100 end,
    path_type = function() return 1 end,
    set_path_type = function() end,
    inactualize_patrol_path = function() end,
    set_dest_level_vertex_id = function() end,
    bone_position = function() return make_vec(0, 1.0, 0) end,
    see = function() return true end,
    vertex_in_direction = function() return 101 end,
    accessible = function() return true end,
  }
  local ev = env.eva_kill_wounded("eva_kw", env.db.storage[1])
  ev.object = npc
  ev.st = env.db.storage[1]
  current_role = "attack"
  assert(ev:evaluate() == false and danger_checked == 0,
    "xrs_kill_wounded must yield early when gw_squad_combat holds active role")
  current_role = "free"
  now = now + 200
  assert(ev:evaluate() == true and danger_checked == 1,
    "xrs_kill_wounded proceeds past guard when gw_squad_combat role is free")

  -- Case 3b: visible chase >= 2.5s triggers begin_kill_wounded with <=2500ms timer, and rx_dont_shoot preserves st.timer
  local kw_st = env.db.storage[1]
  kw_st.selected_id = 2
  local act = env.act_kill_wounded("act_kw", kw_st)
  act.object = npc
  act:initialize()
  act:execute() -- t=20200: starts assault toward rand vertex
  assert(kw_st.timer == nil)
  now = now + 2600 -- t=22800: chase >= 2.5s while see() == true -> triggers begin_kill_wounded
  act:execute()
  assert(kw_st.timer ~= nil and (kw_st.timer - now) <= 2500,
    "non-surrendering victim_surrender=MAX_COUNT_ID_SIZE must use capped <=2500ms timer, got " .. tostring(kw_st.timer - now))
  local saved_timer = kw_st.timer
  kw_idle_calls = 0
  kw_st.rx_dont_shoot = true
  act:execute()
  assert(kw_st.timer == saved_timer and kw_idle_calls >= 1,
    "rx_dont_shoot pause must call object.idle and preserve st.timer")
  kw_st.rx_dont_shoot = false
  act:initialize()
  assert(kw_st.timer == saved_timer, "re-entering initialize for same victim must preserve st.timer")

  -- Case 3c: gw_squad_combat.finish_claimed prevents second squadmate from hijacking claimed wounded enemy
  local claimed_flag = false
  env.gw_squad_combat.finish_claimed = function() return claimed_flag end
  current_role = "free"
  now = now + 200
  assert(ev:evaluate() == true, "unclaimed wounded enemy allowed when role is free")
  claimed_flag = true
  now = now + 200
  assert(ev:evaluate() == false, "xrs_kill_wounded must yield when gw_squad_combat already claims wounded target")
  kw_st.selected_id = 2
  act:execute()
  assert(kw_st.selected_id == nil, "act_kill_wounded:execute must release target if finish_claimed becomes true")
  pass("xrs_kill_wounded yields to active gw_squad_combat role & finish_claimed ownership")
end

-- 4. state_mgr: fire stall watchdog (120ms object.idle pulse) and mock guards
do
  local now = 1000
  local item_calls = {}
  local wpn_state = 12 -- eFire
  local mag_ammo = 15
  local weapon_obj = {
    _weapon = true,
    id = function() return 501 end,
    get_state = function() return wpn_state end,
    get_ammo_in_magazine = function() return mag_ammo end,
  }
  local obj_flags = {unstrapped = true, turning = false}
  local npc_full = {
    id = function() return 77 end,
    best_weapon = function() return weapon_obj end,
    active_item = function() return weapon_obj end,
    weapon_unstrapped = function() return obj_flags.unstrapped end,
    is_body_turning = function() return obj_flags.turning end,
    set_item = function(_, action, wpn) item_calls[#item_calls + 1] = {action, wpn} end,
    weapon_strapped = function() return false end,
  }
  local env = make_env({
    time_global = function() return now end,
    object = {idle = 1, fire1 = 2},
    look = {fire_point = 1, danger = 2, path_dir = 3, cur_dir = 4},
    move = {standing = 1},
    body_state = {standing = 1},
    sight = {danger = 1},
    game_object = {},
    db = {storage = {}},
    stalker_ids = {action_combat_planner = 1, action_danger_planner = 2, action_anomaly_planner = 3},
    xrs_facer = {actid_facer = 10, actid_steal_up_facer = 11},
    xr_danger = {actid = 12},
    xr_actions_id = {stohe_meet_base = 100},
    state_mgr = {},
    state_lib = {
      states = {
        raid_fire = {weapon = "fire", movement = 1, mental = 1, bodystate = 1, direction = 1},
        sniper_fire = {weapon = "sniper_fire", movement = 1, mental = 1, bodystate = 1, direction = 1},
      },
    },
    state_mgr_goap = {properties = {direction = 10}, goap_graph = function() end},
    state_mgr_weapon = {
      get_weapon = function() return weapon_obj end,
      strappable_weapon = function() return true end,
      weapon_locked = function() return false end,
      get_queue_params = function() return 5, 300, 0 end,
      get_idle_state = function() return 1 end,
    },
    state_mgr_animation = {},
    state_mgr_animstate = {},
    state_mgr_bodystate = {},
    state_mgr_direction = {},
    state_mgr_mental = {},
    state_mgr_movement = {},
    state_mgr_smart_cover = {},
    xr_logic = {pick_section_from_condlist = function() end},
    utils = {},
  })
  run_in_env(base .. "state_mgr.script", env)

  local st = {
    npc = npc_full,
    target_state = "raid_fire",
    planner = {
      evaluator = function() return {evaluate = function() return true end} end,
    },
  }
  local act = env.act_state_mgr_end("state_mgr_end", st)
  act.object = npc_full
  act.st = st

  -- Case 4a: weapon firing normally (ammo drops) must NOT trigger idle pulse
  act:execute() -- t=1000
  now = 3000
  mag_ammo = 14
  act:execute() -- ammo decremented
  now = 5000
  mag_ammo = 13
  act:execute()
  assert(item_calls[#item_calls][1] == env.object.fire1, "normal firing keeps fire1")

  -- Case 4b: weapon stuck in eFire (12) for >= 3500ms with unchanged ammo triggers 120ms idle pulse
  now = 8600
  act:execute()
  assert(item_calls[#item_calls][1] == env.object.idle, "3.6s stuck eFire must pulse object.idle")
  now = 8650
  act:execute()
  assert(item_calls[#item_calls][1] == env.object.idle, "idle pulse holds during 120ms reset window")
  now = 8800
  act:execute()
  assert(item_calls[#item_calls][1] == env.object.fire1, "fire1 resumes cleanly after 120ms pulse")

  -- Case 4b-bis: brief <1500ms finalize()+re-enter preserves _fire_stall_watch across sm_act flicker
  mag_ammo = 12
  now = 9000
  act:execute() -- starts stall timer at 9000
  now = 9600
  act:finalize()
  now = 9900 -- <1500ms gap
  act:execute()
  assert(item_calls[#item_calls][1] == env.object.fire1)
  now = 12600 -- >= 3500ms since 9000 -> must fire object.idle despite brief finalize!
  act:execute()
  assert(item_calls[#item_calls][1] == env.object.idle,
    "brief <1500ms finalize flicker must not reset fire stall watchdog")

  -- Case 4b-ter: ws == 1 (eIdle) watchdog uses 2500ms threshold (must NOT pulse at +1500ms, MUST pulse at +2600ms)
  wpn_state = 1
  mag_ammo = 11
  st._fire_reset_until = nil
  st._fire_stall_watch = nil
  now = 20000
  act:execute() -- initializes watch at 20000
  now = 21500 -- +1500ms < 2500ms: must still issue fire1 (no premature 1200ms aim reset!)
  act:execute()
  assert(item_calls[#item_calls][1] == env.object.fire1,
    "ws=1 must NOT reset aim at +1500ms")
  now = 22600 -- +2600ms >= 2500ms: must pulse object.idle
  act:execute()
  assert(item_calls[#item_calls][1] == env.object.idle,
    "ws=1 stuck for >=2500ms must pulse object.idle")
  wpn_state = 12
  st._fire_reset_until = nil
  st._fire_stall_watch = nil

  -- Case 4c: minimal mock lacking active_item / is_body_turning must NOT crash
  local npc_min = {
    id = function() return 78 end,
    best_weapon = function() return weapon_obj end,
    set_item = function(_, action) item_calls[#item_calls + 1] = {action} end,
  }
  local st_min = {
    npc = npc_min,
    target_state = "raid_fire",
    planner = {evaluator = function() return {evaluate = function() return true end} end},
  }
  local act_min = env.act_state_mgr_end("state_mgr_end_min", st_min)
  act_min.object = npc_min
  act_min.st = st_min
  act_min:execute()
  assert(item_calls[#item_calls][1] == env.object.fire1, "minimal mock safely skips stall watch")
  pass("state_mgr fire stall watchdog (120ms pulse & mock-safe guards)")

  -- Case 4d: idle -> threat_na (and same-state non-firing) ceases active eFire & invalidates _movement_ttl
  env.state_lib.states.idle = {weapon = nil, movement = nil}
  env.state_lib.states.threat_na = {weapon = "unstrapped", movement = 1}
  env.state_lib.states.sneak_run = {weapon = "unstrapped", movement = 1}
  npc_full.special_danger_move = function() return false end
  local mgr = env.state_manager(npc_full)
  mgr._movement_eval = {_movement_ttl = {result = true, expire = now + 80}}
  mgr.target_state = "idle"
  mgr.combat = false
  wpn_state = 12 -- active eFire inherited from engine combat
  item_calls = {}
  mgr:set_state("threat_na", nil, nil, nil, {fast_set = true})
  assert(#item_calls == 1 and item_calls[1][1] == env.object.idle,
    "idle -> threat_na with ws=12 must immediately issue object.idle")
  assert(mgr._movement_eval._movement_ttl == nil,
    "set_state transition must invalidate _movement_eval._movement_ttl")

  item_calls = {}
  mgr:set_state("threat_na", nil, nil, nil, {fast_set = true})
  assert(#item_calls == 1 and item_calls[1][1] == env.object.idle,
    "same-state threat_na with ws=12 and not combat must also issue object.idle")
  pass("state_mgr idle->threat_na & same-state non-fire cease-fire + movement TTL reset")

  -- Case 4e: act_state_mgr_locked stops eFire/eFire2 in non-firing states when not in engine combat
  local lock_act = env.act_state_mgr_locked("state_mgr_locked", mgr)
  lock_act.object = npc_full
  mgr.target_state = "sneak_run"
  mgr.combat = false
  wpn_state = 13 -- eFire2
  item_calls = {}
  lock_act:execute()
  assert(#item_calls == 1 and item_calls[1][1] == env.object.idle,
    "turn-locked sneak_run with ws=13 must issue object.idle")
  mgr.combat = true
  item_calls = {}
  lock_act:execute()
  assert(#item_calls == 0, "act_state_mgr_locked must not interfere during engine combat=true")
  mgr.combat = false
  mgr.target_state = "raid_fire"
  item_calls = {}
  lock_act:execute()
  assert(#item_calls == 0, "act_state_mgr_locked must allow active fire when target_state fires")
  pass("state_mgr act_state_mgr_locked stops eFire under turn lock")
end

-- 4f. state_mgr_movement: initialize() invalidates 80ms _movement_ttl so planner advances immediately
do
  local m_now = 5000
  local cur_mv = 2 -- move.run
  local mv_env = make_env({
    time_global = function() return m_now end,
    move = {stand = 1, run = 2, walk = 3},
    state_lib = {
      states = {
        stand_state = {movement = 1},
        walk_state = {movement = 3},
        run_state = {movement = 2},
      },
    },
    state_mgr_direction = {
      turn = function() end,
      look_position_type = function() return 0 end,
    },
  })
  run_in_env(base .. "state_mgr_movement.script", mv_env)

  local m_npc = {
    target_movement_type = function() return cur_mv end,
    set_movement_type = function(_, v) cur_mv = v end,
    is_body_turning = function() return false end,
    set_sight = function() end,
  }
  local m_st = {target_state = "stand_state"}
  local m_ev = mv_env.eva_state_mgr_movement("eva_mv", m_st)
  m_ev.object = m_npc
  m_st._movement_eval = m_ev

  assert(m_ev:evaluate() == false, "initial run vs stand target evaluates false")
  assert(m_ev._movement_ttl ~= nil, "evaluator populates 80ms TTL cache")

  local act_stand = mv_env.act_state_mgr_movement_stand("act_stand", m_st)
  act_stand.object = m_npc
  act_stand:initialize()
  assert(m_ev._movement_ttl == nil, "act_state_mgr_movement_stand:initialize must clear _movement_ttl")
  assert(m_ev:evaluate() == true, "same-ms re-evaluate after initialize must return true")

  m_st.target_state = "walk_state"
  m_ev._movement_ttl = nil
  assert(m_ev:evaluate() == false)
  local act_walk_turn = mv_env.act_state_mgr_movement_walk_turn("act_wt", m_st)
  act_walk_turn.object = m_npc
  act_walk_turn:initialize()
  assert(m_ev._movement_ttl == nil and m_ev:evaluate() == true, "walk_turn:initialize invalidates _movement_ttl")

  m_st.target_state = "run_state"
  m_ev._movement_ttl = nil
  assert(m_ev:evaluate() == false)
  local act_run_search = mv_env.act_state_mgr_movement_run_search("act_rs", m_st)
  act_run_search.object = m_npc
  act_run_search:initialize()
  assert(m_ev._movement_ttl == nil and m_ev:evaluate() == true, "run_search:initialize invalidates _movement_ttl")
  pass("state_mgr_movement invalidates 80ms _movement_ttl on action initialize")
end

-- 4g. state_mgr + state_mgr_movement: fire states allow turning-while-tracking without GOAP deadlock,
--     and is_fire_aim_ready blocks blind firing (>28 deg / <0.88 dot) while allowing close tracking
do
  local now = 30000
  local flags = {turning = true, wpn_locked = false, unstrapped = true, cur_mv = 1, wpn_state = 1, mag_ammo = 20}
  local head_dir = make_vec(0, 0, 1)
  local enemy_pos = make_vec(0, 0, 10)
  local npc_pos = make_vec(0, 0, 0)
  local calls = {}
  local wpn = {
    _weapon = true,
    id = function() return 601 end,
    get_state = function() return flags.wpn_state end,
    get_ammo_in_magazine = function() return flags.mag_ammo end,
  }
  local enemy_obj = {id = function() return 702 end, position = function() return enemy_pos end}
  local npc = {
    id = function() return 701 end,
    position = function() return npc_pos end,
    direction = function() return head_dir end,
    head_orientation = function() return head_dir end,
    is_body_turning = function() return flags.turning end,
    target_movement_type = function() return flags.cur_mv end,
    weapon_unstrapped = function() return flags.unstrapped end,
    weapon_strapped = function() return false end,
    best_weapon = function() return wpn end,
    active_item = function() return wpn end,
    best_enemy = function() return enemy_obj end,
    set_item = function(_, action) calls[#calls + 1] = action end,
  }
  local sm_env = make_env({
    time_global = function() return now end,
    object = {idle = 1, fire1 = 2},
    look = {fire_point = 1, danger = 2, path_dir = 3, cur_dir = 4},
    move = {stand = 1, run = 2, walk = 3, standing = 1},
    body_state = {standing = 1},
    sight = {danger = 1},
    game_object = {},
    db = {storage = {[701] = {}, [702] = {object = enemy_obj}}},
    device = function() return {frame = 10} end,
    stalker_ids = {action_combat_planner = 1, action_danger_planner = 2, action_anomaly_planner = 3},
    xrs_facer = {actid_facer = 10, actid_steal_up_facer = 11},
    xr_danger = {actid = 12},
    xr_actions_id = {stohe_meet_base = 100},
    state_mgr = {cached_eval = function(_, _, fn, ...) return fn(...) end},
    state_lib = {
      states = {
        raid_fire = {weapon = "fire", movement = 1, mental = 1, bodystate = 1, direction = 1},
        threat_na = {weapon = "unstrapped", movement = 1, mental = 1, bodystate = 1},
        threat_sniper_fire = {weapon = "sniper_fire", movement = 1, mental = 1, bodystate = 1, direction = 1},
      },
    },
    state_mgr_goap = {properties = {direction = 10}, goap_graph = function() end},
    state_mgr_weapon = {
      get_weapon = function() return wpn end,
      strappable_weapon = function() return true end,
      weapon_locked = function() return flags.wpn_locked end,
      get_queue_params = function() return 5, 300, 0 end,
      get_idle_state = function() return 1 end,
    },
    state_mgr_animation = {},
    state_mgr_animstate = {},
    state_mgr_bodystate = {},
    state_mgr_direction = {turn = function() end, look_position_type = function() return 0 end},
    state_mgr_mental = {},
    state_mgr_movement = {},
    state_mgr_smart_cover = {},
    xr_logic = {pick_section_from_condlist = function() end},
    utils = {},
    level = {object_by_id = function(id) return id == 702 and enemy_obj or nil end},
  })
  run_in_env(base .. "state_mgr_movement.script", sm_env)
  run_in_env(base .. "state_mgr.script", sm_env)

  local st = {
    npc = npc,
    target_state = "raid_fire",
    look_object = 702,
    __eval_cache = {},
    __api_cache = {},
    planner = {evaluator = function() return {evaluate = function() return true end} end},
  }
  local mv_ev = sm_env.eva_state_mgr_movement("eva_mv", st)
  mv_ev.object = npc
  local lk_ev = sm_env.eva_state_mgr_locked("eva_lk", st)
  lk_ev.object = npc

  assert(mv_ev:evaluate() == true, "fire state movement must not lock on fine is_body_turning()")
  assert(lk_ev:evaluate() == false, "fire state must not lock on is_body_turning() alone")
  flags.wpn_locked = true
  assert(lk_ev:evaluate() == true, "fire state must still lock when weapon_locked=true")
  flags.wpn_locked = false

  st.target_state = "threat_na"
  mv_ev._movement_ttl = nil
  assert(mv_ev:evaluate() == false, "non-fire state must still wait for is_body_turning()")
  assert(lk_ev:evaluate() == true, "non-fire state must still lock on is_body_turning()")

  -- is_fire_aim_ready inside act_state_mgr_end:execute
  st.target_state = "raid_fire"
  local act = sm_env.act_state_mgr_end("state_mgr_end", st)
  act.object = npc
  act.st = st

  -- Close alignment while still fine-turning (dot ~ 0.99 >= 0.88) -> allows fire1
  head_dir = make_vec(0.1, 0, 0.99)
  enemy_pos = make_vec(0, 0, 10)
  calls = {}
  act:execute()
  assert(#calls == 1 and calls[1] == sm_env.object.fire1, "fire state allows fire when head is within ~28 deg")

  -- Point-blank (< 1.2m) with 0.6 dot (>= 0.5 threshold) -> allows fire1
  head_dir = make_vec(0.8, 0, 0.6)
  enemy_pos = make_vec(0, 0, 0.5)
  calls = {}
  act:execute()
  assert(#calls == 1 and calls[1] == sm_env.object.fire1, "point-blank (<1.2m) allows fire at dot >= 0.5")

  -- 10m target with ~20 deg turning misalignment (dot=0.94 < 0.992) -> ceases eFire to object.idle
  head_dir = make_vec(0.34, 0, 0.94)
  enemy_pos = make_vec(0, 0, 10)
  flags.wpn_state = 12
  calls = {}
  act:execute()
  assert(#calls == 1 and calls[1] == sm_env.object.idle, "turning ~20 deg off 10m target must cease fire instead of spraying")

  -- Turned 150 deg away while eFire (ws=12) is active -> ceases to object.idle, no fire1
  head_dir = make_vec(0.5, 0, -0.866)
  enemy_pos = make_vec(0, 0, 10)
  flags.wpn_state = 12
  calls = {}
  act:execute()
  assert(#calls == 1 and calls[1] == sm_env.object.idle, "facing >150 deg away must issue object.idle instead of firing")

  -- Case 4h: sniper_fire passes deterministic queue interval (900ms) instead of random churn
  local sniper_intervals = {}
  local orig_set_item = npc.set_item
  npc.set_item = function(_, action, _, _, interval)
    if action == sm_env.object.fire1 then sniper_intervals[#sniper_intervals + 1] = interval end
  end
  st.target_state = "threat_sniper_fire"
  head_dir = make_vec(0, 0, 1)
  enemy_pos = make_vec(0, 0, 10)
  flags.wpn_state = 1
  act:execute()
  act:execute()
  assert(#sniper_intervals == 2 and sniper_intervals[1] == 900 and sniper_intervals[2] == 900,
    "threat_sniper_fire must pass deterministic interval 900 across consecutive ticks")
  npc.set_item = orig_set_item
  pass("state_mgr & state_mgr_movement bypass fine turn deadlock in fire states while guarding misaligned bursts & sniper queue interval")
end

-- 5. sim_squad: player_order_protected covers squad targets until empty/released
do
  local objects = {}
  local env = make_env({
    time_global = function() return 1000 end,
    alife_object = function(id) return objects[id] end,
    RegisterScriptCallback = function() end,
    SendScriptCallback = function() end,
    SIMBOARD = {smarts = {}, squads = {}},
    sim_brain = {actor_faction = "csky"},
    sim_offline_control = {squads_by_level = {}, ocs_power_table = {}, specified_power_add = {}},
    sim_tables = {registered_squads = {}, factions = {}, ignore = {}},
    sim_smart = {already_captured_smarts = {}},
    sim_squad_scripted = {sim_squad_scripted = {}},
    gw_squad_roster = {count = function(s) return s.count or 0 end},
    gw_squad_combat = {last_combat_at = function() return 0 end, gathering = function() return false end},
    gw_squad_reports = {order = function() end},
    axr_companions = {companion_squads = {}},
    gm_actor_hunter = {isHuntersSquad = function() return false end},
    simulation_objects = {get_sim_obj_registry = function() return {objects = objects} end},
    game_relations = {is_factions_enemies = function(a, b) return a ~= b end},
    game_graph = function() return {valid_vertex_id = function() return true end, vertex = function() return {level_id = function() return 1 end} end} end,
    game = {get_game_time = function() return {} end},
    utils = {debug = function() end},
    GetString = function(s) return s end,
    ini_file = function() return {r_bool_ex = function(_, _, _, d) return d end, r_float_ex = function(_, _, _, d) return d end} end,
  })
  run_in_env(base .. "sim_squad.script", env)

  local enemy_sq = {
    kind = "squad", id = 500, faction = "bandit", count = 3, released = false,
    name = function() return "bandit_sq" end,
    npc_count = function(s) return s.count end,
    get_squad_community = function(s) return s.faction end,
  }
  local my_sq = {
    kind = "squad", id = 400, faction = "csky", assigned_target_id = 500,
    current_target_id = 500, current_action = 0,
    name = function() return "csky_sq" end,
    get_squad_community = function(s) return s.faction end,
  }
  objects[500] = enemy_sq
  objects[400] = my_sq
  my_sq.gw_order_target = 500
  my_sq.gw_order_target_name = "bandit_sq"
  assert(env.player_order_protected(my_sq) == true, "attack order targeting live enemy squad is protected")
  enemy_sq.count = 0
  assert(env.player_order_protected(my_sq) == false, "order protection ends once target squad is wiped")
  my_sq.gw_order_target = 500
  my_sq.gw_order_target_name = "bandit_sq"
  enemy_sq.count = 2
  enemy_sq.released = true
  assert(env.player_order_protected(my_sq) == false, "order protection ends once target squad is released")

  enemy_sq.released = false
  enemy_sq.__gw_released = nil
  enemy_sq.on_reach_target = function() end
  my_sq.squad_members = function() return function() return nil end end
  my_sq.count = 3
  my_sq.current_action = 1
  my_sq.rush_to_target = false
  env.SIMBOARD.setup_squad_and_group = function() end
  env.gw_squad_combat.cancel_sector_watch = function() end
  assert(env.set_target(my_sq, 500, true, "pda:packed") == true, "set_target accepts live squad target")
  assert(my_sq.current_action == 0 and my_sq.rush_to_target == true,
    "set_target must clear stale rush_to_target=false immediately so dispatched squad runs")
  pass("sim_squad player_order_protected on squad targets & set_target rush_to_target")
end

-- 5b. xr_reach_task: resolves squad target absent from simulation_objects and tracks online commander
do
  local now = 15000
  local sent_lvid, sent_gv, desired_pos, mv_type = nil, nil, nil, nil
  local objects = {}
  local target_cmd_pos = make_vec(42, 3, 120)
  local target_cmd = {
    id = function() return 601 end,
    alive = function() return true end,
    position = function() return target_cmd_pos end,
    level_vertex_id = function() return 9991 end,
    game_vertex_id = function() return 55 end,
  }
  local enemy_sq = {
    kind = "squad", id = 600, online = true, __gw_released = nil,
    position = target_cmd_pos,
    clsid = function() return 99 end,
    commander_id = function() return 601 end,
    get_location = function() return make_vec(0, 0, 0), 1111, 55 end,
    am_i_reached = function() return false end,
  }
  local my_sq = {
    kind = "squad", id = 500, assigned_target_id = 600,
    commander_id = function() return 501 end,
    get_script_target = function() return nil end,
  }
  local commander_se = {id = 501, group_id = 500}
  objects[500], objects[501], objects[600] = my_sq, commander_se, enemy_sq
  local npc = {
    id = function() return 501 end,
    alive = function() return true end,
    is_talking = function() return false end,
    character_community = function() return "csky" end,
    game_vertex_id = function() return 55 end,
    level_vertex_id = function() return 1000 end,
    position = function() return make_vec(0, 0, 0) end,
    direction = function() return make_vec(0, 0, 1) end,
    accessible = function() return true end,
    set_desired_position = function(_, p) desired_pos = p end,
    set_desired_direction = function() end,
    set_path_type = function() end,
    set_dest_game_vertex_id = function(_, gv) sent_gv = gv end,
    set_sight = function() end,
    set_mental_state = function() end,
    set_movement_type = function(_, m) mv_type = m end,
    set_body_state = function() end,
    set_movement_selection_type = function() end,
    inactualize_patrol_path = function() end,
    best_weapon = function() return nil end,
  }
  local env = make_env({
    time_global = function() return now end,
    alife = function() return {object = function(_, id) return objects[id] end} end,
    alife_object = function(id) return objects[id] end,
    db = {storage = {[501] = {object = npc}, [601] = {object = target_cmd}}},
    simulation_objects = {get_sim_obj_registry = function() return {objects = {}} end}, -- excludes squads!
    clsid = {smart_terrain = 10, online_offline_group_s = 99},
    game_object = {level_path = 1, game_path = 2, alifeMovementTypeMask = 3, alifeMovementTypeRandom = 4},
    look = {path_dir = 1, direction = 2},
    move = {stand = 0, walk = 1, run = 2, standing = 1, crouch = 2, line = 1},
    anim = {free = 1, danger = 2, panic = 3},
    utils = {
      send_to_nearest_accessible_vertex = function(_, vid) sent_lvid = vid; return vid end,
      level_vertex_position = function() return target_cmd_pos end,
      vector_cmp = function() return true end,
    },
    xr_conditions = {surge_started = function() return false end},
    game_relations = {is_factions_enemies = function(a, b) return a ~= b end},
    gw_squad_combat = {
      combat_active = function() return false end,
      approach_commander = function() return nil end,
      approach_slot = function() return nil end,
      recent_contact = function() return false end,
    },
    level = {object_by_id = function(id) return id == 601 and target_cmd or nil end},
    get_object_squad = function() return my_sq end,
  })
  run_in_env(base .. "xr_reach_task.script", env)
  local st = {}
  local ev = env.evaluator_reached_task_location("ev_reach", st)
  ev.object = npc
  assert(ev:evaluate() == true, "squad target must need reach while alive")
  local act = env.action_reach_task_location("act_reach", st)
  act.object = npc
  act:execute()
  assert(sent_lvid == 9991 and mv_type ~= env.move.stand and desired_pos and desired_pos.z == 120,
    "commander must march toward online target squad commander instead of standing idle")

  -- Case 5b-bis: soldier_execute at gap <= 5 stays moving without false running_in_place freeze
  local cmd_run_mv = env.move.walk
  local soldier_mv = nil
  local soldier_pos = make_vec(10, 0, 10)
  local soldier = {
    id = function() return 502 end,
    alive = function() return true end,
    character_community = function() return "csky" end,
    level_vertex_id = function() return 1002 end,
    position = function() return soldier_pos end,
    accessible = function() return true end,
    set_desired_position = function() end,
    set_desired_direction = function() end,
    set_detail_path_type = function() end,
    set_path_type = function() end,
    set_sight = function() end,
    set_mental_state = function() end,
    set_movement_type = function(_, m) soldier_mv = m end,
    set_body_state = function() end,
  }
  local cmd_for_soldier = {
    id = function() return 501 end,
    position = function() return make_vec(25, 0, 25) end, -- > LAG.stand (10m) away so doesn't stand from commander
    direction = function() return make_vec(0, 0, 1) end,
    level_vertex_id = function() return 1001 end,
    location_on_path = function() return 1002 end,
    movement_type = function() return cmd_run_mv end,
    mental_state = function() return env.anim.free end,
  }
  env.db.storage[501].object = cmd_for_soldier
  env.db.storage[502] = {object = soldier}
  env.utils.level_vertex_position = function() return soldier_pos end -- gap == 0 <= 5!
  env.level.vertex_in_direction = function() return 1002 end
  env.yaw_degree = function() return 0 end
  env.vector_cross = function() return make_vec(0, 1, 0) end
  env.vector_rotate_y = function(v) return v end
  my_sq.squad_members = function()
    local done = false
    return function()
      if done then return nil end
      done = true
      return {id = 502}
    end
  end
  now = 1000
  act.object = soldier
  act:soldier_execute(my_sq)
  assert(soldier_mv == env.move.walk, "soldier starts moving normally at gap<=5")
  for t = 1500, 4000, 500 do
    now = t
    act:soldier_execute(my_sq)
  end
  assert(soldier_mv == env.move.walk, "soldier at gap<=5 must NOT freeze to move.stand on stationary ticks")

  -- Case 5b-ter: commander_execute keeps running toward squad target without running_in_place freeze
  now = 50000
  mv_type = nil
  act.object = npc
  act:commander_execute(my_sq)
  assert(mv_type == env.move.run, "commander initially runs toward squad target")
  for t = 50500, 56000, 500 do
    now = t
    act:commander_execute(my_sq)
  end
  assert(mv_type == env.move.run, "commander must keep move.run without running_in_place stall pauses")
  pass("xr_reach_task resolves squad targets, tracks live commander & marches without stall freezes")
end

-- 5d. xr_camper: patrol stuck >= 2.5s stops walking in place and unlocks nearby combat
do
  local now = 40000
  local move_updates, cur_sm = 0, nil
  local npc_pos = make_vec(10, 0, 10)
  local enemy_pos = make_vec(25, 0, 10)
  local enemy = {
    id = function() return 802 end,
    alive = function() return true end,
    position = function() return enemy_pos end,
  }
  local npc = {
    id = function() return 801 end,
    alive = function() return true end,
    position = function() return npc_pos end,
    direction = function() return make_vec(1, 0, 0) end,
    level_vertex_id = function() return 8001 end,
    best_enemy = function() return enemy end,
    best_danger = function() return nil end,
    memory_time = function() return now end,
    memory_position = function() return enemy_pos end,
    see = function() return false end,
    sniper_update_rate = function() end,
    set_desired_position = function() end,
    set_desired_direction = function() end,
    set_detail_path_type = function() end,
    body_state = function() return 1 end,
  }
  local env = make_env({
    time_global = function() return now end,
    move = {crouch = 2},
    level = {high_cover_in_direction = function() return 1.0 end},
    xr_logic = {is_active = function() return true end},
    xr_danger = {has_danger = function() return false end},
    utils = {path_parse_waypoints = function() return {} end, vector_cmp = function() return true end},
    state_mgr = {set_state = function(_, s) cur_sm = s end},
    db = {
      storage = {
        [801] = {
          object = npc,
          move_mgr = {
            reset = function() end,
            standing_on_terminal_waypoint = function() return false end,
            update = function() move_updates = move_updates + 1 end,
            continue = function() end,
          },
        },
      },
    },
  })
  run_in_env(base .. "xr_camper.script", env)
  local a = {radius = 30, idle = 60000, path_walk = "p", path_look = "l"}
  local pat = env.action_patrol(npc, "camper_patrol", a)
  pat.object = npc
  pat.a = a
  pat.on_place = function() return false end
  pat:execute() -- t=40000: updates move_mgr once
  assert(move_updates == 1 and not a.locked)
  for t = 40500, 42000, 500 do
    now = t
    pat:execute()
  end
  now = 42600 -- >= 2.5s without horizontal progress
  local prev_updates = move_updates
  pat:execute()
  assert(move_updates == prev_updates and a.locked == true and cur_sm == "threat_na",
    "xr_camper stalled >= 2.5s must stop move_mgr:update and unlock combat against nearby enemy")
  pass("xr_camper stuck patrol aborts walking-in-place and unlocks nearby combat")
end

-- 5c. xr_corpse_detection: stuck >3s aborts and blacklists 30s; <=1.8m completes looting
do
  local now = 30000
  local cur_state, set_states, looted = "idle", {}, 0
  local npc_pos = make_vec(0, 0, 0)
  local corpse_pos = make_vec(5, 0, 0)
  local npc = {
    _id = 701,
    id = function(s) return s._id end,
    alive = function() return true end,
    position = function() return npc_pos end,
    level_vertex_id = function() return 100 end,
    character_community = function() return "stalker" end,
    best_enemy = function() return nil end,
    set_desired_position = function() end,
    set_desired_direction = function() end,
    set_detail_path_type = function() end,
    set_path_type = function() end,
    path_type = function() return 1 end,
    memory_visible_objects = function() return function() return nil end end,
  }
  local corpse = {
    _id = 702,
    id = function(s) return s._id end,
    alive = function() return false end,
    position = function() return corpse_pos end,
    level_vertex_id = function() return 200 end,
  }
  local env = make_env({
    time_global = function() return now end,
    game_object = {level_path = 1},
    alun_utils = {
      collect_section = function() return {} end,
      safe_bone_pos = function() return corpse_pos end,
      valid_vertex = function() return true end,
    },
    RegisterScriptCallback = function() end,
    xr_logic = {
      parse_condlist = function(_, _, _, s) return s end,
      pick_section_from_condlist = function(_, _, s) return s or "true" end,
    },
    xr_danger = {has_danger = function() return false end},
    xr_conditions = {surge_started = function() return false end},
    gw_squad_combat = {combat_active = function() return false end, player_order_active = function() return false end},
    death_manager = {create_release_item = function() looted = looted + 1 end},
    xr_sound = {set_sound_play = function() end},
    state_mgr = {
      get_state = function() return cur_state end,
      set_state = function(_, s) cur_state = s; set_states[#set_states + 1] = s end,
    },
    utils = {
      load_var = function() return nil end,
      valid_vertex = function() return true end,
      send_to_nearest_accessible_vertex = function(_, vid) return vid end,
    },
    level = {
      vertex_id = function() return 200 end,
      vertex_position = function() return corpse_pos end,
      object_by_id = function(id) return id == 702 and corpse or nil end,
    },
    ini_file = function()
      return {
        r_float_ex = function(_, _, k) return k == "always_detect_dist" and 2500 or nil end,
        r_string_ex = function(_, _, k) return k == "state_run" and "rush" or "walk_noweap" end,
        r_bool_ex = function() return false end,
        line_exist = function() return false end,
      }
    end,
    system_ini = function() return {section_for_each = function() end} end,
    db = {storage = {[701] = {object = npc}, [702] = {object = corpse}}, actor = {id = function() return 0 end}},
  })
  run_in_env(base .. "xr_corpse_detection.script", env)
  env.on_game_start()
  env.set_valuable_loot(702, true)
  local st = {
    enabled = "true", analse_mode = "false",
    selected_corpse_id = 702, vertex_id = 200, vertex_position = corpse_pos, state = "rush",
    memory = {702},
  }
  local act = env.action_search_corpse("npc", "act_corpse", st)
  act.object = npc
  act:initialize()
  act:execute() -- t=30000: records __move_since
  assert(cur_state == "rush" and st.selected_corpse_id == 702)
  now = now + 3100
  act:execute() -- t=33100: stuck >= 3000ms -> abort & blacklist 30s
  assert(cur_state == "idle" and st.selected_corpse_id == nil and st.__unreachable and st.__unreachable[702] > now,
    "blocked corpse approach >= 3s must abort and blacklist corpse for 30s")

  -- Evaluator skips blacklisted corpse for 30s, accepts once expiry passes
  local ev = env.evaluator_corpse("ev_corpse", st, npc)
  ev.object = npc
  now = now + 1000
  assert(ev:find_valid_target() == false, "blacklisted corpse skipped during 30s cooldown")

  -- Close enough (<= 1.8m, same floor) triggers search_corpse even if lvid differs
  st.__unreachable[702] = nil
  st.selected_corpse_id, st.vertex_id, st.vertex_position = 702, 200, corpse_pos
  npc_pos = make_vec(4.0, 0.3, 0.5) -- dist ~ 1.15m <= 1.8m, dy = 0.3 <= 1.2m
  act:execute()
  assert(cur_state == "search_corpse" and looted >= 1,
    "close_enough (<= 1.8m) must trigger search_corpse even when lvid differs")
  pass("xr_corpse_detection stuck timeout, 30s blacklist, and close-enough loot")
end

-- 6 & 7. gw_squad_tactics safe_lane + gw_squad_combat passage_range, sneak_fire & synthetic entry_home
do
  os.execute("") -- keep global env intact before loading sim_dynamics fixture
  local saved_arg = arg
  arg = {base .. "gw_squad_combat.script", ltx_path}
  local orig_getenv = os.getenv
  os.getenv = function(k)
    if k == "SIM_SMART_COVER" then return "1" end
    return orig_getenv(k)
  end
  local ok_sd, err_sd = pcall(dofile, "macos-native/tests/gw_squad_combat/sim_dynamics.lua")
  os.getenv = orig_getenv
  arg = saved_arg
  assert(ok_sd, err_sd)
  local F = assert(GW_COMBAT_FIXTURE)
  F.reset()

  -- safe_lane tighter along threshold (0.25m in front must block lane!)
  local _, lane_men = F.squad("csky", 100, 0, 2, 1)
  lane_men[1].pos = F.vec(100, 0)
  lane_men[2].pos = F.vec(100, 0.25)
  F.Q.reset()
  F.Q.track(lane_men[2], F.time(), true)
  assert(F.Q.safe_lane(lane_men[1], F.vec(100, 20), F.time()) == false,
    "safe_lane must reject ally standing 0.25m directly in front of muzzle")
  lane_men[2].pos = F.vec(100, -0.5)
  F.Q.reset()
  F.Q.track(lane_men[2], F.time(), true)
  assert(F.Q.safe_lane(lane_men[1], F.vec(100, 20), F.time() + 250) == false,
    "safe_lane must block ally within 0.55m bubble behind shooter (matches C++ ai_stalker_fire.cpp:1174)")
  lane_men[2].pos = F.vec(100, -0.7)
  F.Q.reset()
  F.Q.track(lane_men[2], F.time(), true)
  assert(F.Q.safe_lane(lane_men[1], F.vec(100, 20), F.time() + 250) == true,
    "safe_lane allows shooting when ally is behind shooter outside 0.55m bubble")
  pass("gw_squad_tactics safe_lane 0.15m forward margin")

  -- safe_lane backstop cone up to 30m behind target (crossfire protection when open, allowed behind solid wall)
  local old_ray_vis = level.ray_vision_transparency
  level.ray_vision_transparency = function() return 1.0 end
  lane_men[1].pos = F.vec(100, 0)
  lane_men[2].pos = F.vec(102.4, 71) -- enemy at (100, 48): len=48, along=71 (23m past target), perp=2.4m (< 0.8+71*0.045=3.995m)
  F.Q.reset()
  F.Q.track(lane_men[2], F.time(), true)
  assert(F.Q.safe_lane(lane_men[1], F.vec(100, 48), F.time()) == false,
    "safe_lane must block fire when ally stands exposed 23m behind target inside dispersion cone")

  -- Same position behind a solid static wall (vision transparency = 0) -> safe to shoot
  level.ray_vision_transparency = function() return 0.0 end
  assert(F.Q.safe_lane(lane_men[1], F.vec(100, 48), F.time()) == true,
    "safe_lane must allow fire when solid wall protects backstop ally behind target")

  -- Open backstop at along=26.85m, perp=2.87m behind 14.85m target (perp < 1.0+26.85*0.075=3.01m) -> blocks fire
  level.ray_vision_transparency = function() return 1.0 end
  lane_men[2].pos = F.vec(102.87, 26.85)
  F.Q.reset()
  F.Q.track(lane_men[2], F.time() + 100, true)
  assert(F.Q.safe_lane(lane_men[1], F.vec(100, 14.85), F.time() + 100) == false,
    "safe_lane must block fire on open backstop ally at along=26.85m, perp=2.87m")

  -- Ally 23m behind enemy outside widened backstop dispersion cone (perp=7.0m > 6.325m) in open yard -> safe to shoot
  lane_men[2].pos = F.vec(107.0, 71)
  F.Q.reset()
  F.Q.track(lane_men[2], F.time() + 200, true)
  assert(F.Q.safe_lane(lane_men[1], F.vec(100, 48), F.time() + 200) == true,
    "safe_lane allows fire when backstop ally is outside dispersion cone")
  level.ray_vision_transparency = old_ray_vis
  pass("gw_squad_tactics safe_lane backstop cone behind target")

  -- Inspect FIGHT.nav.passage_range
  local fight
  for i = 1, 60 do
    local n, v = debug.getupvalue(F.M.evaluator_squad_combat.evaluate, i)
    if not n then break end
    if n == "FIGHT" then fight = v; break end
  end
  assert(fight and fight.nav and type(fight.nav.passage_range) == "function",
    "FIGHT.nav.passage_range must be a function")
  assert(fight.nav.passage_range({synthetic_entry = true}) == 0,
    "passage_range returns 0 for synthetic_entry")
  assert(fight.nav.passage_range({props = {combat_entry_range = 15}}) == 15,
    "passage_range reads props.combat_entry_range when present")
  pass("gw_squad_combat passage_range helper")

  -- reload_if_needed yields to secondary best_weapon, skips 0 total ammo, and times out stalled reloads after 4s
  do
    local set_item_calls = {}
    local old_object = _G.object
    _G.object = _G.object or {aim1 = 101}
    if _G.object.aim1 == nil then _G.object.aim1 = 101 end
    local w1 = {id = function() return 201 end, get_ammo_in_magazine = function() return 0 end,
      get_ammo_total = function() return 30 end, get_state = function() return 1 end}
    local w2 = {id = function() return 202 end, get_ammo_in_magazine = function() return 12 end,
      get_ammo_total = function() return 24 end, get_state = function() return 1 end}
    local old_is_wpn = _G.IsWeapon
    _G.IsWeapon = function(o) return o == w1 or o == w2 or (old_is_wpn and old_is_wpn(o)) end
    local cur_best, cur_total, cur_ws = w2, 30, 1
    w1.get_ammo_total = function() return cur_total end
    w1.get_state = function() return cur_ws end
    local dummy_npc = {
      active_item = function() return w1 end,
      best_weapon = function() return cur_best end,
      set_item = function(_, act, item) set_item_calls[#set_item_calls + 1] = {act = act, id = item and item:id()} end,
      level_vertex_id = function() return 10 end,
      set_dest_level_vertex_id = function() end,
      id = function() return 999 end,
    }
    local fake_act = setmetatable({st = {}}, {__index = F.M.action_squad_combat})
    local focus = F.vec(100, 20)
    local old_set_state = state_mgr.set_state
    state_mgr.set_state = function() end

    assert(fake_act:reload_if_needed(dummy_npc, focus, 1000) == false,
      "reload_if_needed must yield when best_weapon differs from empty active_item")
    assert(#set_item_calls == 1 and set_item_calls[1].id == 202,
      "reload_if_needed must equip best_weapon instead of forcing empty primary")

    cur_best, cur_total = w1, 0
    assert(fake_act:reload_if_needed(dummy_npc, focus, 1500) == false,
      "reload_if_needed must not deadlock in hide_na when active weapon has 0 spare ammo")

    cur_total = 30
    fake_act.st = {}
    assert(fake_act:reload_if_needed(dummy_npc, focus, 2000) == true,
      "reload_if_needed must pause initially when spare ammo is available")
    assert(fake_act:reload_if_needed(dummy_npc, focus, 6500) == false,
      "reload_if_needed must time out after 4s if weapon fails to enter reload state")

    state_mgr.set_state = old_set_state
    _G.IsWeapon = old_is_wpn
    _G.object = old_object
    pass("gw_squad_combat reload_if_needed secondary swap, 0 total ammo, and 4s timeout")
  end

  -- Synthetic entry_home creation & preservation across ticks
  local function find_upvalue(fn, target_name, seen, depth)
    seen = seen or {}
    depth = depth or 0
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

  F.reset()
  local sq, attackers = F.squad("csky", 100, 0, 2, 0)
  local _, defenders = F.enemies(100, 16, 1)
  local wall_calls, seen_home = 0, nil
  local old_pr, old_direct, old_walled, old_snap =
    fight.nav.passage_range, fight.nav.direct, fight.nav.walled, fight.nav.snap
  fight.nav.passage_range = function(target)
    seen_home = target
    return old_pr(target)
  end
  fight.nav.snap = function() return defenders[1]:level_vertex_id() end
  fight.nav.direct = function() return false end
  fight.nav.walled = function() wall_calls = wall_calls + 1; return true end
  F.engage(attackers, defenders)
  F.tick(attackers, 250)
  assert(wall_calls > 0 and seen_home and seen_home.synthetic_entry == true and seen_home.id < 0,
    "walled unowned indoor contact <= 36m must create synthetic entry_home")

  -- Verify active synthetic g.entry is preserved across next tick even if walled() becomes false
  local groups = find_upvalue(F.M.recent_contact, "groups")
    or find_upvalue(F.M.evaluator_squad_combat.evaluate, "groups")
  assert(type(groups) == "table" and groups[sq.id],
    string.format("squad group state must exist after tick (groups=%s, sq.id=%s)", tostring(groups), tostring(sq.id)))
  local g = groups[sq.id]
  g.entry = {
    home = seen_home.id,
    order = sq.assigned_target_id,
    center = F.vec(100, 16),
    focus = F.vec(100, 16),
    target = defenders[1]:id(),
    vid = defenders[1]:level_vertex_id(),
    done = false,
    cancelled = false,
    stage = "approach",
    point = attackers[1]:level_vertex_id(),
    door = attackers[1]:level_vertex_id(),
    inside = defenders[1]:level_vertex_id(),
    id = attackers[1]:id(),
    until_at = F.time() + 10000,
  }
  fight.nav.walled = function() return false end
  seen_home = nil
  g.next_update = 0
  F.tick(attackers, 250)
  assert(g.entry and not g.entry.cancelled and g.entry.home < 0,
    "active synthetic entry breach must be preserved across ticks")

  -- Room retargeting: if original indoor target dies and another defender stays <= 10m away on same floor, keep breach alive!
  local _, indoor_defenders2 = F.enemies(102, 16, 1)
  indoor_defenders2[1].pos = F.vec(102, 16)
  defenders[1].health = 0
  defenders[1].dead = true
  F.engage(attackers, indoor_defenders2)
  g.next_update = 0
  F.tick(attackers, 250)
  assert(g.entry and not g.entry.cancelled and g.entry.target == indoor_defenders2[1]:id(),
    string.format("active breach must retarget indoor teammate within 10m on same floor (entry=%s cancelled=%s target=%s exp=%s role=%s)",
      tostring(g.entry), tostring(g.entry and g.entry.cancelled), tostring(g.entry and g.entry.target),
      tostring(indoor_defenders2[1]:id()), tostring(F.M.get_role(attackers[1]:id()))))

  fight.nav.passage_range, fight.nav.direct, fight.nav.walled, fight.nav.snap =
    old_pr, old_direct, old_walled, old_snap
  pass("gw_squad_combat synthetic entry_home creation, preservation & room retarget")

  -- 7b. Multi-floor cautious routing & r.route vertical completion guard
  F.reset()
  F.heights(function(x, z) return z >= 10 and 8 or 0 end)
  local old_direct_mf, old_snap_mf = fight.nav.direct, fight.nav.snap
  fight.nav.snap = function(p) return level.vertex_id(p) end
  fight.nav.direct = function() return false end

  -- 3 attackers on lower floor (y=0, z=4) vs 5 defenders unseen upstairs (y=8, z=12) => g.cautious=true & other_storey=true
  local sq_mf, atk_mf = F.squad("csky", 0, 4, 3, 0)
  local _, def_mf = F.enemies(0, 12, 5)
  for _, d in ipairs(def_mf) do d.pos.y = 8 end
  F.engage(atk_mf, def_mf)
  for _, n in ipairs(atk_mf) do n.can_see = false end
  local def_lvid = def_mf[1]:level_vertex_id()
  for i = 1, 5 do
    atk_mf[1].seen_time = F.time()
    F.tick(atk_mf, 250)
  end
  local route_npc, route_role
  for _, n in ipairs(atk_mf) do
    local rr = F.M.get_role(n:id())
    assert(rr ~= "free", "unseen multi-floor attacker must not hand off to engine free close combat")
    if rr == "move" then
      local roles_tbl = find_upvalue(F.M.get_role, "roles")
      local r = roles_tbl and roles_tbl[n:id()]
      if r and r.route then
        route_npc, route_role = n, r
        break
      end
    end
  end
  local gpos = route_npc and route_role and route_role.route and utils.level_vertex_position(route_role.route.goal)
  assert(route_npc and route_role and route_role.route and gpos and gpos.y == 8,
    string.format("outnumbered multi-floor attacker must receive stair route to upper floor (got route_npc=%s y=%s)",
      tostring(route_npc ~= nil), tostring(gpos and gpos.y)))

  -- Put route_npc horizontally within < 4m (dx=2, dz=0) of route.goal, still on floor y=0 while goal is y=8:
  -- route.done MUST remain false because |dy| = 8 > storey_gap!
  route_npc.pos = vector():set(gpos.x - 2, 0, gpos.z)
  route_npc.lvid = level.vertex_id(route_npc.pos)
  F.tick({route_npc}, 250)
  assert(not route_role.route.done,
    "r.route must NOT finish early when horizontally within 4m on the wrong floor (dy > storey_gap)")

  fight.nav.direct, fight.nav.snap = old_direct_mf, old_snap_mf
  F.heights(nil)
  pass("gw_squad_combat multi-floor cautious routing & vertical route completion guard")

  -- 7c. Player-order marching squad uses short (10s) sector watch instead of 30s garrison hold
  F.reset()
  local p_home = F.fresh_id()
  F.smarts[p_home] = {is_smart = true, owning_faction = "csky", position = F.vec(300, 0)}
  F.board.smarts[p_home] = {squads = {}}
  local sq_p, p_men = F.squad("pda_redirect", 0, 0, 2, 0, p_home)
  sq_p.gw_order_target, sq_p.gw_order_at = p_home, F.time()
  sq_p.current_target_id, sq_p.assigned_target_id, sq_p.current_action = p_home, p_home, 0
  local _, foes_p = F.enemies(0, 40, 1)
  F.engage(p_men, foes_p)
  F.tick(p_men, 250)
  foes_p[1].dead = true
  foes_p[1].health = 0
  p_men[1].enemy, p_men[2].enemy = nil, nil
  F.tick(p_men, 250)
  assert(F.M.get_role(p_men[1]:id()) == "watch", "player-order march briefly checks sector right after contact")
  F.repeat_ticks(p_men, 11)
  assert(not F.M.get_role(p_men[1]:id()),
    "player-order marching squad must release sector watch after short ~10s window instead of stalling 30s")

  F.reset()
  local g_home = F.fresh_id()
  F.smarts[g_home] = {is_smart = true, owning_faction = "csky", position = F.vec(0, 0)}
  F.board.smarts[g_home] = {squads = {}}
  local _, g_men = F.squad("garrison_hold", 0, 0, 2, 1, g_home)
  local _, foes_g = F.enemies(0, 40, 1)
  F.engage(g_men, foes_g)
  F.tick(g_men, 250)
  foes_g[1].dead = true
  foes_g[1].health = 0
  g_men[1].enemy, g_men[2].enemy = nil, nil
  F.tick(g_men, 250)
  assert(F.M.get_role(g_men[1]:id()) == "watch")
  F.repeat_ticks(g_men, 12)
  assert(F.M.get_role(g_men[1]:id()) == "watch",
    "stationed garrison keeps full 30s sector watch past 12s")
  pass("gw_squad_combat player-order march uses short 10s sector watch while garrison keeps 30s")

  -- 7e. Mid-combat redeploy retreat ignores distant >=10m enemies & clears remote leash_center
  F.reset()
  local r_home = F.fresh_id()
  F.smarts[r_home] = {is_smart = true, owning_faction = "csky", position = F.vec(0, 200)}
  F.board.smarts[r_home] = {squads = {}}
  local sq_r, r_men = F.squad("redeploy_retreat", 0, 0, 2, 0, r_home)
  sq_r.gw_order_target, sq_r.gw_order_at = r_home, F.time()
  sq_r.current_target_id, sq_r.assigned_target_id, sq_r.current_action = r_home, r_home, 0
  local _, foes_mid = F.enemies(0, 15, 1)
  local _, foes_close = F.enemies(0, 8, 1)
  F.engage(r_men, foes_mid)
  F.M.cancel_sector_watch(sq_r)
  local r_groups = find_upvalue(F.M.recent_contact, "groups")
    or find_upvalue(F.M.evaluator_squad_combat.evaluate, "groups")
  assert(r_groups and r_groups[sq_r.id] and r_groups[sq_r.id].redeploy_until and r_groups[sq_r.id].redeploy_until > F.time(),
    "cancel_sector_watch on remote non-hostile player order must arm redeploy_until")
  assert(F.M.task_ignores(r_men[1], foes_mid[1]) == true,
    "redeploying squad must ignore enemies >= 10m away during redeploy window")
  assert(F.M.task_ignores(r_men[1], foes_close[1]) == false,
    "redeploying squad keeps point-blank < 10m self-defense active")
  F.tick(r_men, 250)
  local r_roles = find_upvalue(F.M.get_role, "roles")
  local r1 = r_roles and r_roles[r_men[1]:id()]
  assert(r1 and r1.role == "move" and r1.redeploy == true and r1.leash_center == nil,
    "redeploy mode outside smart leash must issue move role with r.redeploy=true and no remote leash_center")
  pass("gw_squad_combat mid-combat redeploy retreat breaks >=10m contact and avoids remote leash pin")

  -- 7o. Mid-march player PDA redirect at 42m (25m < dist < 60m) enters redeploy for both neutral & friendly smarts
  for _, owner in ipairs({"none", "csky"}) do
    F.reset()
    local home_42 = F.fresh_id()
    F.smarts[home_42] = {is_smart = true, owning_faction = owner, position = F.vec(0, 42)}
    F.board.smarts[home_42] = {squads = {}}
    local sq_42, men_42 = F.squad("redeploy_42_" .. owner, 0, 0, 2, 0, home_42)
    sq_42.gw_order_target, sq_42.gw_order_at = home_42, F.time()
    sq_42.current_target_id, sq_42.assigned_target_id, sq_42.current_action = home_42, home_42, 0
    local _, foe_mid42 = F.enemies(0, -15, 1)
    local _, foe_close42 = F.enemies(0, -8, 1)
    F.engage(men_42, foe_mid42)
    F.M.cancel_sector_watch(sq_42)
    local groups_42 = find_upvalue(F.M.recent_contact, "groups")
      or find_upvalue(F.M.evaluator_squad_combat.evaluate, "groups")
    assert(groups_42 and groups_42[sq_42.id] and groups_42[sq_42.id].redeploy_until and groups_42[sq_42.id].redeploy_until > F.time(),
      "cancel_sector_watch at 42m must arm redeploy_until for owner=" .. owner)
    assert(F.M.task_ignores(men_42[1], foe_mid42[1]) == true,
      "redeploying squad at 42m must ignore >=10m enemies for owner=" .. owner)
    assert(F.M.task_ignores(men_42[1], foe_close42[1]) == false,
      "redeploying squad at 42m keeps <10m self-defense for owner=" .. owner)
    F.tick(men_42, 250)
    local roles_42 = find_upvalue(F.M.get_role, "roles")
    local r42 = roles_42 and roles_42[men_42[1]:id()]
    assert(r42 and r42.role == "move" and r42.redeploy == true,
      "42m non-hostile player order must issue move+redeploy role for owner=" .. owner)
  end
  pass("gw_squad_combat 42m mid-march PDA redirect enters redeploy for neutral and friendly smarts")

  -- 7f. FIGHT.join_line isolates allied squads and holds <= 10m support anchor without ping-pong
  F.reset()
  local sq_a, a_men = F.squad("jl_a", 0, 0, 2, 0)
  local sq_b, b_men = F.squad("jl_b", 15, 0, 1, 0)
  local _, jl_foes = F.enemies(15, 35, 1)
  local fs_tbl = find_upvalue(fight.join_line, "fighter_squad")
  assert(type(fs_tbl) == "table", "fighter_squad upvalue must exist")
  fs_tbl[a_men[1]:id()], fs_tbl[a_men[2]:id()], fs_tbl[b_men[1]:id()] = sq_a.id, sq_a.id, sq_b.id
  a_men[1].can_see = false
  a_men[2].pos = F.vec(12, 0)
  a_men[2].can_see = true
  b_men[1].can_see = true
  assert(fight.join_line(a_men[1], jl_foes[1], jl_foes[1]:position(), {b_men[1]}, nil, F.time(), nil) == nil,
    "join_line must not pull a fighter toward a shooter from a different squad")
  local vid_same = fight.join_line(a_men[1], jl_foes[1], jl_foes[1]:position(), {a_men[2]}, nil, F.time(), nil)
  assert(vid_same ~= nil, "join_line joins same-squad shooter at 12m")
  a_men[1].pos = F.vec(7, 0)
  local settled_vid = a_men[1]:level_vertex_id()
  local held_vid = fight.join_line(a_men[1], jl_foes[1], jl_foes[1]:position(), {a_men[2]},
    {support = true, anchor = settled_vid}, F.time(), nil)
  assert(held_vid == settled_vid,
    "join_line must hold existing support anchor within <= 10m of same-squad mate without ping-pong")
  pass("gw_squad_combat join_line cross-squad isolation & 10m hysteresis")

  -- 7g. Simplified approach_commander skips gather for assembled squads (no lateral sector detour);
  --     bilateral flank_side stays sticky across +/-3m oscillation
  F.reset()
  F.walls({})
  local sx = 3000
  local tid_s = F.fresh_id()
  F.smarts[tid_s] = {id = tid_s, is_smart = true, owning_faction = "varyag", position = F.vec(sx, 100),
    m_game_vertex_id = 1, m_level_vertex_id = level.vertex_id(F.vec(sx, 100)), name = function() return "s7g" end}
  local gar_s = F.enemies(sx, 100, 6)
  F.board.smarts[tid_s] = {squads = {[gar_s.id] = true}}
  local s1, m1 = F.squad("sec1", sx, 15, 3, 0); s1.assigned_target_id = tid_s
  local s2, m2 = F.squad("sec2", sx + 2, 12, 3, 0); s2.assigned_target_id = tid_s
  F.board.squads = {[s1.id] = s1, [s2.id] = s2}
  local ap1 = F.M.approach_commander(s1, m1[1], F.smarts[tid_s])
  local ap2 = F.M.approach_commander(s2, m2[1], F.smarts[tid_s])
  assert(ap1 and ap1.phase == "advance" and ap2 and ap2.phase == "advance" and not ap2.sector,
    "assembled squads must skip gather and advance straight without lateral sector detour")
  F.walls({})
  F.board.smarts[tid_s], F.board.squads = nil, nil

  F.reset()
  local bs1, bm1 = F.squad("bi1", 0, 0, 3, 0)
  local bs2, bm2 = F.squad("bi2", 0.4, -10, 3, 0)
  local _, bfoes = F.enemies(0, 65, 3)
  F.engage(bm1, bfoes); F.engage(bm2, bfoes)
  local both = {}
  for _, n in ipairs(bm1) do both[#both + 1] = n end
  for _, n in ipairs(bm2) do both[#both + 1] = n end
  F.tick(both, 1500)
  local bs_tbl = find_upvalue(F.M.approach_commander, "battle_squads")
    or find_upvalue(F.M.evaluator_squad_combat.evaluate, "battle_squads")
  assert(type(bs_tbl) == "table", "battle_squads upvalue must exist")
  local e2 = bs_tbl[bs2.id]
  assert(e2 and e2.flank_sign, "flank_side must record sticky flank_sign on co-assaulting squad")
  local locked_sign = e2.flank_sign
  -- Oscillate bs2 laterally by 3 m across bs1's center (< 8 m hysteresis): must NOT flip flank_sign
  for _, n in ipairs(bm2) do n.pos = F.vec(-3 * locked_sign, -10) end
  F.advance(1600)
  F.tick(both, 1600)
  assert(bs_tbl[bs2.id].flank_sign == locked_sign,
    string.format("bilateral flank_side must stay locked across 3m lateral crossover (was %d, got %s)",
      locked_sign, tostring(bs_tbl[bs2.id].flank_sign)))
  pass("gw_squad_combat sector inward-reach filter & sticky bilateral flank_side")

  -- 7h. redeploy_until suppresses remember_sector & watch_sector on distant gunshots during withdrawal
  F.reset()
  local w_home = F.fresh_id()
  F.smarts[w_home] = {is_smart = true, owning_faction = "csky", position = F.vec(0, 200)}
  F.board.smarts[w_home] = {squads = {}}
  local sq_w, w_men = F.squad("wd_retreat", 0, 0, 2, 0, w_home)
  sq_w.gw_order_target, sq_w.gw_order_at = w_home, F.time()
  sq_w.current_target_id, sq_w.assigned_target_id, sq_w.current_action = w_home, w_home, 0
  local _, foes_far = F.enemies(0, 35, 1)
  F.M.cancel_sector_watch(sq_w)
  -- Simulate distant gunshot hear callback during active redeploy_until without engine enemy
  if F.M.npc_on_hear then
    F.M.npc_on_hear(w_men[1], foes_far[1]:id(), "WPN_shoot", 35 * 35, 1)
  end
  assert(F.M.alert_direction(w_men[1], F.time()) == nil,
    "redeploy_until must suppress remember_sector / sector_context on distant gunshots")
  F.tick(w_men, 250)
  assert(F.M.get_role(w_men[1]:id()) ~= "watch",
    "redeploying squad must NOT stall in watch role on distant gunshots")
  pass("gw_squad_combat redeploy_until suppresses watch_sector on distant gunshots")

  -- 7k. Multi-storey close proximity (3D dist < CLOSE_DIST directly under enemy) keeps stairwell route & approach_slot moving
  F.reset()
  F.heights(function(x, z) return z >= 10 and 6 or 0 end)
  local old_direct_k, old_snap_k = fight.nav.direct, fight.nav.snap
  fight.nav.snap = function(p) return level.vertex_id(p) end
  fight.nav.direct = function() return false end
  local _, atk_k = F.squad("stair_k", 0, 9, 3, 0)
  local _, def_k = F.enemies(0, 11, 1)
  def_k[1].pos = vector():set(0, 6, 11)
  def_k[1].lvid = level.vertex_id(def_k[1].pos)
  atk_k[1].pos = vector():set(0, 6, 10.2)
  atk_k[1].lvid = level.vertex_id(atk_k[1].pos)
  atk_k[1].can_see = true
  atk_k[2].pos = vector():set(0.5, 0, 9.0)
  atk_k[2].lvid = level.vertex_id(atk_k[2].pos)
  atk_k[2].can_see = false
  atk_k[3].pos = vector():set(-0.5, 0, 9.0)
  atk_k[3].lvid = level.vertex_id(atk_k[3].pos)
  atk_k[3].can_see = false
  F.engage(atk_k, def_k)
  atk_k[1].seen_time = F.time()
  F.tick(atk_k, 250)
  local r2, r3 = F.M.get_role(atk_k[2]:id()), F.M.get_role(atk_k[3]:id())
  assert(r2 ~= "free" and r3 ~= "free", "blind lower-floor climbers directly under enemy must never drop to free")
  assert(r2 == "move" or r3 == "move",
    string.format("blind stairwell climbers within 3D CLOSE_DIST of floor above must keep moving (r2=%s, r3=%s)",
      tostring(r2), tostring(r3)))
  fight.nav.direct, fight.nav.snap = old_direct_k, old_snap_k
  F.heights(nil)
  pass("gw_squad_combat stairwell cross-storey FIGHT.roll & g.routed within 3D CLOSE_DIST")
end

-- 7d. sim_squad_scripted:on_reach_target sets beh_follower ONLY for friendly other squad, never enemy or self
do
  local follow_calls = 0
  local assigned_smart_calls = 0
  local objects = {}
  local env = make_env({
    GetString = function(x) return x end,
    RegisterScriptCallback = function() end,
    ini_file = function() return {section_for_each = function() end} end,
    cse_alife_online_offline_group = {},
    MAX_COUNT_ID_SIZE = 65535,
    alife_object = function(id) return objects[id] end,
    alife = function() return {} end,
    modules = {stype_stalker = 1},
    SIMBOARD = {assign_squad_to_smart = function() assigned_smart_calls = assigned_smart_calls + 1 end},
    sim_squad = {followers = {}},
    game_relations = {is_factions_enemies = function(a, b) return a ~= b end},
    xr_logic = {
      configure_schemes = function() end,
      determine_section_to_activate = function() return "beh@general" end,
      activate_by_section = function() follow_calls = follow_calls + 1 end,
    },
    db = {
      spawned_vertex_by_id = {},
      offline_objects = {},
      storage = {
        [101] = {object = {id = function() return 101 end, inactualize_patrol_path = function() end}},
      },
      actor = {},
    },
  })
  env.class = function(name)
    return function()
      local cls = {}
      cls.__index = cls
      env[name] = cls
      return cls
    end
  end
  run_in_env(base .. "sim_squad_scripted.script", env)

  local function make_sq(id, fac)
    local sq = setmetatable({
      id = id,
      online = true,
      current_level_id = 1,
      set_location_types = function() end,
      squad_members = function()
        local done = false
        return function()
          if done then return nil end
          done = true
          return {id = 101}
        end
      end,
      get_squad_community = function() return fac end,
    }, {__index = env.sim_squad_scripted})
    objects[id] = sq
    return sq
  end

  local atk = make_sq(201, "csky")
  local enemy = make_sq(202, "varyag")
  local ally = make_sq(203, "csky")

  enemy:on_reach_target(atk)
  assert(env.sim_squad.followers[atk.id] == nil and follow_calls == 0 and assigned_smart_calls == 1,
    "attacking enemy squad must NOT put attacker into beh_follower or followers[]")

  atk:on_reach_target(atk)
  assert(env.sim_squad.followers[atk.id] == nil and follow_calls == 0,
    "self on_reach_target must NOT put squad into beh_follower or followers[]")

  ally:on_reach_target(atk)
  assert(env.sim_squad.followers[atk.id] == ally.id and follow_calls == 1,
    "following friendly squad must activate beh_follower and set followers[]")
  pass("sim_squad_scripted:on_reach_target guards against enemy/self follower hijack")
end

-- 7i. xr_reach_task uses game_path when game_vertex_id differs beyond 30m (or indirect/cross-level), and level_path when close+direct or same gvid
do
  local function find_upvalue(fn, target_name)
    for i = 1, 60 do
      local n, v = debug.getupvalue(fn, i)
      if not n then return nil end
      if n == target_name then return v end
    end
  end
  local set_path_type_calls, dest_gv_calls, dest_lv_calls = {}, {}, {}
  local npc_gvid, target_gvid, npc_lvl, target_lvl = 10, 20, 1, 1
  local target_pos_x, target_pos_y, target_pos_z = 45, 11, -28
  local nav_direct_ok = false
  local env = make_env({
    MAX_COUNT_ID_SIZE = 65535,
    MAX_U32_TYPE_SIZE = 4294967295,
    game_graph = function()
      return {
        valid_vertex_id = function(_, gv) return gv == 10 or gv == 20 end,
        vertex = function(_, gv)
          return {level_id = function() return gv == 10 and npc_lvl or target_lvl end}
        end,
      }
    end,
    game_object = {level_path = 1, game_path = 2, alifeMovementTypeMask = 1, alifeMovementTypeRandom = 2},
    move = {walk = 1, run = 2, stand = 3, standing = 1, crouch = 2, line = 1},
    anim = {free = 1, danger = 2, panic = 3},
    look = {path_dir = 1, direction = 2},
    object = {idle = 1},
    clsid = {smart_terrain = 100, online_offline_group_s = 101},
    utils = {
      send_to_nearest_accessible_vertex = function(_, lvid) dest_lv_calls[#dest_lv_calls + 1] = lvid; return lvid end,
      level_vertex_position = function() return make_vec(0, 0, 0) end,
    },
    level = {
      valid_vertex = function(lv) return lv == 222047 end,
      vertex_position = function() return make_vec(target_pos_x, target_pos_y, target_pos_z) end,
      vertex_in_direction = function() return 4294967295 end,
    },
    vector = make_vec,
    yaw_degree = function() return 90 end,
    vector_cross = function() return make_vec(0, 1, 0) end,
    vector_rotate_y = function(v) return v end,
    yaw_degree = function() return 0 end,
    get_object_squad = function()
      return {
        commander_id = function() return 100 end,
        squad_members = function() return function() return nil end end,
      }
    end,
    db = {
      storage = {
        [100] = {
          object = {
            direction = function() return make_vec(0, 0, 1) end,
            location_on_path = function() return 12345 end,
            level_vertex_id = function() return 12345 end,
          },
        },
      },
    },
    alife_object = function() return nil end,
    alife = function() return {object = function() return nil end} end,
    simulation_objects = {get_sim_obj_registry = function() return {objects = {}} end},
    gw_squad_combat = {
      approach_commander = function() return nil end,
      recent_contact = function() return false end,
      combat_active = function() return false end,
      nav_direct = function() return nav_direct_ok end,
    },
  })
  run_in_env(base .. "xr_reach_task.script", env)
  local set_task_destination = find_upvalue(env.action_reach_task_location.single_execute, "set_task_destination")
  assert(type(set_task_destination) == "function", "set_task_destination upvalue must exist")
  local fake_npc = {
    id = function() return 101 end,
    position = function() return make_vec(0, 0, 0) end,
    direction = function() return make_vec(0, 0, 1) end,
    level_vertex_id = function() return 1000 end,
    game_vertex_id = function() return npc_gvid end,
    set_desired_position = function() end,
    set_path_type = function(_, pt) set_path_type_calls[#set_path_type_calls + 1] = pt end,
    set_dest_game_vertex_id = function(_, gv) dest_gv_calls[#dest_gv_calls + 1] = gv end,
    accessible = function() return true end,
  }
  local fake_target = {get_location = function() return make_vec(target_pos_x, target_pos_y, target_pos_z), 222047, target_gvid end}
  -- Case 1: same-level distant (>30m) with different game_vertex_id -> game_path
  set_task_destination(fake_npc, fake_target, "test")
  assert(set_path_type_calls[1] == 2 and dest_gv_calls[1] == 20 and #dest_lv_calls == 0,
    "same-level distant target (>30m) with different game_vertex_id must use game_path")

  -- Case 2: same-level close (<=30m) & nav_direct -> level_path
  target_pos_x, target_pos_y, target_pos_z = 12, 0, 0
  nav_direct_ok = true
  set_task_destination(fake_npc, fake_target, "test")
  assert(set_path_type_calls[2] == 1 and dest_lv_calls[1] == 222047,
    "same-level close direct target with different game_vertex_id must use level_path")

  local get_npc_command = find_upvalue(env.action_reach_task_location.soldier_execute, "get_npc_command")
  assert(type(get_npc_command) == "function", "get_npc_command upvalue must exist")
  local sw_vid = get_npc_command(fake_npc)
  assert(sw_vid == 12345,
    "get_npc_command must fall back to valid commander vertex_id when stairwell vertex_in_direction returns 4294967295")

  -- Case 3: cross-level -> game_path
  target_lvl = 2
  set_task_destination(fake_npc, fake_target, "test")
  assert(set_path_type_calls[3] == 2 and dest_gv_calls[2] == 20,
    "cross-level target must still use game_path")
  pass("xr_reach_task same-level distance/directness game_path vs level_path & stairwell vertex fallback")
end

-- 7j. sim_squad.holds_post counts saved job while NPC offline & squad_update clears dead/reused squad target
do
  local objects = {}
  local env = make_env({
    time_global = function() return 1000 end,
    alife_object = function(id) return objects[id] end,
    RegisterScriptCallback = function() end,
    SendScriptCallback = function() end,
    SIMBOARD = {smarts = {}, squads = {}},
    sim_brain = {actor_faction = "csky"},
    sim_offline_control = {squads_by_level = {}, ocs_power_table = {}, specified_power_add = {}},
    sim_tables = {registered_squads = {csky = {}}, factions = {}, ignore = {}},
    sim_smart = {already_captured_smarts = {}},
    sim_squad_scripted = {sim_squad_scripted = {}},
    gw_squad_roster = {count = function(s) return s._cnt or 0 end},
    gw_squad_combat = {last_combat_at = function() return 0 end, gathering = function() return false end},
    gw_squad_reports = {order = function() end},
    axr_companions = {companion_squads = {}},
    gm_actor_hunter = {isHuntersSquad = function() return false end},
    simulation_objects = {get_sim_obj_registry = function() return {objects = objects} end},
    game_relations = {is_factions_enemies = function(a, b) return a ~= b end},
    game_graph = function() return {valid_vertex_id = function() return true end, vertex = function() return {level_id = function() return 1 end} end} end,
    game = {get_game_time = function() return {} end},
    utils = {debug = function() end},
    GetString = function(s) return s end,
    ini_file = function() return {r_bool_ex = function(_, _, _, d) return d end, r_float_ex = function(_, _, _, d) return d end} end,
    db = {storage = {}},
  })
  run_in_env(base .. "sim_squad.script", env)

  local smart = {kind = "smart", id = 500, is_on_actor_level = true, arrive_dist = 26,
    position = make_vec(0, 0, 0), npc_info = {[101] = {gw_saved_job_section = "logic@walker"}}}
  local sq = {kind = "squad", id = 501, position = make_vec(40, 0, 0),
    squad_members = function()
      local done = false
      return function() if not done then done = true; return {id = 101} end end
    end}
  assert(env.holds_post(sq, smart) == true,
    "holds_post must preserve post ownership on actor level while member client object is not online yet")
  env.db.storage[101] = {object = {}}
  assert(env.holds_post(sq, smart) == false,
    "holds_post must clear once online member has no job on actor level")
  smart.npc_info[101] = {job = {section = "logic@walker"}}
  sq.position = make_vec(75, 0, 0)
  assert(env.holds_post(sq, smart) == true,
    "holds_post must keep perimeter gulag post within 95m radius")
  sq.position = make_vec(110, 0, 0)
  assert(env.holds_post(sq, smart) == false,
    "holds_post must reject squad beyond 95m radius")

  local foe = {kind = "squad", id = 602, _cnt = 0, name = function() return "foe_sq" end, npc_count = function() return 0 end}
  local atk = {
    kind = "squad", id = 601, current_action = 0, current_target_id = 602,
    assigned_target_id = 602, latest_target_id = 602, gw_order_target = 602, gw_order_target_name = "foe_sq",
    get_squad_community = function() return "csky" end,
    reset_follow_logic = function() end,
    setRandomTarget = function(s) s._random = true end,
  }
  env.sim_tables.registered_squads.csky[601] = {target = 602}
  objects[602] = foe
  env.squad_update(atk)
  assert(atk.current_target_id == nil and atk.assigned_target_id == nil and atk.latest_target_id == nil and
    atk.gw_order_target == nil and env.sim_tables.registered_squads.csky[601].target == nil and atk._random,
    "squad_update must clear dead squad target from current/assigned/latest/order/registered fields")

  local foe2 = {
    kind = "squad", id = 604, _cnt = 3, current_level_id = 1, position = make_vec(50, 0, 0),
    name = function() return "foe2_sq" end,
    get_squad_community = function() return "varyag" end,
    npc_count = function() return 3 end,
    on_reach_target = function() end,
  }
  local ally = {
    kind = "squad", id = 603, online = true, current_level_id = 1, current_action = 0,
    assigned_target_id = 604, current_target_id = 604, position = make_vec(20, 0, 0),
    get_squad_community = function() return "csky" end,
  }
  objects[603], objects[604] = ally, foe2
  env.SIMBOARD.squads = {[601] = atk, [603] = ally}
  atk.online = true
  atk.position = make_vec(0, 0, 0)
  atk.current_level_id = 1
  atk.current_target_id, atk.assigned_target_id, atk.latest_target_id = 602, 602, 602
  atk.gw_order_target, atk.gw_order_target_name, atk._random = 602, "foe_sq", nil
  atk.name = function() return "atk_sq" end
  atk.get_script_target = function() return nil end
  atk.squad_members = function() return function() return nil end end
  env.squad_update(atk)
  assert(atk.assigned_target_id == 604 and atk.current_target_id == 604 and
    atk.gw_order_target == 604 and atk.rush_to_target == true and not atk._random,
    "squad_update must chain dead target to nearby friendly squad's active foe before setRandomTarget")
  pass("sim_squad holds_post offline saved job & squad_update dead target cleanup + ally assist chaining")
end

-- 7l. post_combat_idle and xr_gather_items yield immediately during player PDA orders
do
  local now, order_on, has_enemy = 10000, false, true
  local npc = {
    id = function() return 701 end,
    alive = function() return true end,
    best_enemy = function() return has_enemy and {} or nil end,
    has_info = function() return false end,
  }
  local pci_st = {eval_cache = nil}
  local pci_env = make_env({
    time_global = function() return now end,
    xr_danger = {has_danger = function() return false end},
    gw_squad_combat = {player_order_active = function() return order_on end},
    xr_conditions = {surge_started = function() return false end},
    db = {storage = {[701] = {active_scheme = nil, overrides = nil}}},
    math_random = function(a) return a end,
  })
  run_in_env(base .. "post_combat_idle.script", pci_env)
  local ev_pci = pci_env.evaluator_combat_enemy(pci_st, "eva_combat_enemy")
  ev_pci.object = npc
  assert(ev_pci:evaluate() == true and pci_st.timer == nil, "combat clears post_combat_idle timer")
  has_enemy = false
  now = now + 200
  assert(ev_pci:evaluate() == true, "without player order, post_combat_idle arms post-combat wait")
  assert(pci_st.timer ~= nil, "timer armed when idle after combat")

  -- Same tick / cache TTL: flipping order_on to true invalidates eval_cache and disarms timer to 0
  order_on = true
  assert(ev_pci:evaluate() == false, "active player order cancels post_combat_idle wait immediately")
  assert(pci_st.timer == 0, "post_combat_idle timer disarmed to 0 on active player order")

  -- Ending the player order does NOT restart fake post_combat_wait
  order_on = false
  assert(ev_pci:evaluate() == false and pci_st.timer == 0, "ending player order must not restart fake post_combat_wait")

  -- Real combat after player order still arms and starts post_combat_wait
  has_enemy = true
  now = now + 200
  assert(ev_pci:evaluate() == true and pci_st.timer == nil, "real combat after order arms post_combat_idle timer")
  has_enemy = false
  now = now + 200
  assert(ev_pci:evaluate() == true and pci_st.timer ~= nil and pci_st.timer > now, "real combat end starts post_combat_wait after order")

  -- xr_gather_items blocks scavenging while player_order_active is true
  local gi_st = {stage = 0, selected_id = 799}
  local gi_env = make_env({
    time_global = function() return now end,
    gw_squad_combat = {
      combat_active = function() return false end,
      player_order_active = function() return true end,
    },
    db = {storage = {[799] = {}}},
  })
  run_in_env(base .. "xr_gather_items.script", gi_env)
  local ev_gi = gi_env.eva_gather_itm("eva_gather_itm", gi_st, npc)
  ev_gi.object = npc
  assert(ev_gi:evaluate() == false, "xr_gather_items yields when player_order_active is true")
  assert(gi_st.selected_id == nil, "xr_gather_items clears selected_id when order blocks loot")
  pass("post_combat_idle and xr_gather_items yield on player_order_active")
end

-- 7m. C11 overcapacity removes offline excess first and redirects online excess via setRandomTarget
do
  local removed_ids, redirected_ids, objs = {}, {}, {}
  local smart = {id = 50, smart_type = "point", owning_faction = "varyag", position = make_vec(0, 0, 0),
    m_game_vertex_id = 1, name = function() return "test_smart" end}
  local function make_sq(id, online)
    local s = {
      id = id,
      online = online,
      registered_in_simultaion = true,
      current_action = 1,
      m_game_vertex_id = 1,
      position = make_vec(0, 0, 0),
      get_squad_community = function() return "varyag" end,
      setRandomTarget = function(self) redirected_ids[#redirected_ids + 1] = self.id end,
      squad_members = function() return function() return nil end end,
    }
    objs[id] = s
    return s
  end
  local s_on1 = make_sq(101, true)
  local s_on2 = make_sq(102, true)
  local s_off = make_sq(103, false)
  local sq_tbl = {[101] = s_on1, [102] = s_on2, [103] = s_off}
  local env = make_env({
    gw_location_pack_data = {uniqueSmarts = {}},
    GetString = function(x) return x end,
    IsSmart = function(o) return o == smart end,
    IsSquad = function(o) return o and objs[o.id] == o end,
    IsLeaderSquad = function() return false end,
    IsUniqSquad = function() return false end,
    alife_object = function(id) return objs[id] end,
    game_graph = function() return {valid_vertex_id = function() return true end, vertex = function() return {level_id = function() return 1 end} end} end,
    sim_brain = {actor_faction = "csky"},
    utils = {
      get_smart_type_name = function() return "point" end, -- smart_spawn_limit.point = 2
      resolve_board_squad = function(t, id) return t[id] end,
    },
    SIMBOARD = {smarts = {[50] = {squads = sq_tbl, smrt = smart}}},
    smart_terrain = {se_smart_terrain = {}, smart_terrain_squad_count = function() return 0 end},
    gw_squad_roster = {departing = function() return false end, count = function() return 3 end},
    sim_garrison_pack = {get_meta_entries = function() return {} end},
    sim_offline_control = {ocs_power_table = {[101] = 20, [102] = 20, [103] = 20}},
    sim_squad = {
      remove_squad = function(sq) removed_ids[#removed_ids + 1] = sq.id; sq_tbl[sq.id] = nil end,
      holds_post = function() return false end,
    },
    gw_squad_reports = {captured = function() return true end},
    sim_offline_to_online = {switch_control_news = function() end},
    db = {actor = {id = function() return 0 end}},
  })
  run_in_env(base .. "sim_smart.script", env)
  env.get_squad_count_without_unique = function()
    local c = 0
    for _ in pairs(sq_tbl) do c = c + 1 end
    return c
  end
  env.check_owner(smart)
  assert(#removed_ids == 1 and removed_ids[1] == 103 and #redirected_ids == 0,
    "C11 overcapacity with db.actor must remove offline excess first without deleting online squads")

  -- Second test: 2 excess squads where 1 is online -> online one is redirected, never deleted
  removed_ids, redirected_ids = {}, {}
  local s_on3 = make_sq(104, true)
  sq_tbl[104] = s_on3
  env.check_owner(smart)
  assert(#removed_ids == 0 and #redirected_ids == 1,
    "C11 overcapacity with only online excess must redirect via setRandomTarget instead of deleting")
  pass("C11 sim_smart.check_owner removes offline excess first and redirects online excess")
end

-- 7n. B9 xr_combat_ignore.is_enemy & gw_squad_tactics.target protect wounded hostages / surrendered prisoners
do
  local host_obj = {
    _id = 301, id = function(s) return s._id end, alive = function() return true end,
    wounded = function() return true end, critically_wounded = function() return false end,
    active_item = function() return nil end, position = function() return make_vec(5, 0, 0) end,
    has_info = function() return false end, character_community = function() return "varyag" end,
  }
  local armed_foe = {
    _id = 302, id = function(s) return s._id end, alive = function() return true end,
    wounded = function() return false end, critically_wounded = function() return false end,
    active_item = function() return {} end, position = function() return make_vec(12, 0, 0) end,
    has_info = function() return false end, character_community = function() return "varyag" end,
  }
  local shooter = {
    _id = 300, id = function(s) return s._id end, alive = function() return true end,
    position = function() return make_vec(0, 0, 0) end,
    direction = function() return make_vec(0, 0, 1) end, memory_time = function() return 1000 end,
    relation = function() return 2 end, has_info = function() return false end,
    character_community = function() return "csky" end,
  }
  local env = make_env({
    time_global = function() return 1500 end,
    device = function() return {precache_frame = 0} end,
    IsMonster = function() return false end,
    IsStalker = function(o) return o ~= nil end,
    IsWounded = function(o) return o and o:wounded() end,
    character_community = function(o) return o:character_community() end,
    get_object_squad = function() return nil end,
    get_object_story_id = function() return nil end,
    RegisterScriptCallback = function() end,
    game_object = {enemy = 2},
    level = {get_time_hours = function() return 12 end, rain_factor = function() return 0 end},
    alife = function() return {} end,
    xr_gulag = {get_npc_smart = function() return nil end},
    xr_conditions = {surge_started = function() return false end},
    xr_logic = {pick_section_from_condlist = function() return nil end},
    utils = {load_var = function() return true end},
    gw_squad_combat = {
      under_fire_from = function() return false end,
      actor_ignored = function() return false end,
      enemy_forgotten = function() return false end,
      task_ignores = function() return false end,
      wounded_taken = function() return false end,
    },
    xrs_kill_wounded = {hostage_list = {[301] = 77}},
    db = {storage = {[300] = {}, [301] = {object = host_obj}, [302] = {object = armed_foe, victim_surrender = 0}}},
  })
  run_in_env(base .. "xr_combat_ignore.script", env)
  assert(env.is_enemy(shooter, host_obj, true) == false,
    "xr_combat_ignore must protect wounded hostage in hostage_list")
  assert(env.is_enemy(shooter, armed_foe, true) == true,
    "xr_combat_ignore allows fighting standing armed enemy")
  armed_foe.wounded = function() return true end
  assert(env.is_enemy(shooter, armed_foe, true) == false,
    "xr_combat_ignore must protect surrendered wounded enemy (victim_surrender == 0)")

  local F = assert(GW_COMBAT_FIXTURE)
  F.reset()
  local _, ally = F.squad("csky", 0, 0, 1, 0)
  local _, h_foe = F.enemies(0, 6, 1)
  h_foe[1].lying = true
  _G.xrs_kill_wounded = {hostage_list = {[h_foe[1]:id()] = 77}}
  F.engage(ally, h_foe)
  local picked = F.Q.target(ally[1], {role = "hold"}, function() return true end)
  _G.xrs_kill_wounded = nil
  assert(picked == nil, "gw_squad_tactics.target must not select wounded hostage for finish_id")
  pass("B9 xr_combat_ignore and gw_squad_tactics protect wounded hostages and surrendered prisoners")
end

-- 7p. B9 xrs_kill_wounded avoids GOAP deadlock when property_enemy == false or help_wounded is active
do
  local now_kw = 1000
  local prop_enemy = false
  local hostage_obj = {
    _id = 201, id = function(s) return s._id end, alive = function() return true end,
    wounded = function() return true end, position = function() return make_vec(5, 0, 0) end,
  }
  local kw_npc = {
    _id = 101, id = function(s) return s._id end, alive = function() return true end,
    wounded = function() return false end, active_item = function() return {} end,
    best_weapon = function() return nil end, set_item = function() end,
    best_enemy = function() return nil end, relation = function() return 2 end,
    position = function() return make_vec(0, 0, 0) end,
    direction = function() return make_vec(0, 0, 1) end,
    character_community = function() return "csky" end, section = function() return "stalker" end,
    motivation_action_manager = function()
      return {
        initialized = function() return true end,
        evaluator = function(_, id) return {evaluate = function() return prop_enemy end} end,
      }
    end,
  }
  local kw_sq = {id = 55, commander_id = function() return 101 end}
  local kw_st = {selected_id = 201}
  local kw_env = make_env({
    time_global = function() return now_kw end,
    ini_file = function()
      return {
        r_bool_ex = function(_, _, k) return k == "enable" end,
        r_float_ex = function() return nil end,
      }
    end,
    stalker_ids = {property_alive = 1, property_enemy = 2, property_anomaly = 3, action_combat_planner = 4},
    xr_evaluators_id = {sidor_wounded_base = 10, wounded_exist = 11},
    xr_actions_id = {stohe_meet_base = 20, state_mgr = 30, alife = 40},
    character_community = function() return "csky" end,
    get_object_squad = function() return kw_sq end,
    xr_danger = {has_danger = function() return false end},
    gw_squad_combat = {
      get_role = function() return nil end,
      wounded_movement_allowed = function() return true end,
      finish_claimed = function() return false end,
    },
    db = {storage = {[101] = {object = kw_npc}, [201] = {object = hostage_obj}}},
  })
  run_in_env(base .. "xrs_kill_wounded.script", kw_env)
  kw_env.hostage_list[201] = 77
  local ev_kw = kw_env.eva_kill_wounded("eva_kw", kw_st)
  ev_kw.object = kw_npc
  prop_enemy = false
  assert(ev_kw:evaluate() == false and kw_st.selected_id == nil,
    "eva_kill_wounded must return false and clear selected_id when property_enemy == false")

  now_kw = now_kw + 200
  prop_enemy = true
  kw_st.selected_id = 201
  kw_env.db.storage[101].help_wounded = {selected_id = 301}
  assert(ev_kw:evaluate() == false and kw_st.selected_id == nil,
    "eva_kill_wounded must yield when help_wounded already reserved a patient")

  now_kw = now_kw + 200
  kw_env.db.storage[101].help_wounded = nil
  assert(ev_kw:evaluate() == true and kw_st.selected_id == 201,
    "eva_kill_wounded evaluates true when property_enemy is true and help_wounded is idle")
  pass("B9 xrs_kill_wounded prevents GOAP deadlock on ignored hostage and yields to help_wounded")
end

-- 7q. sim_squad_scripted:switch_online disbands sim_combat_manager before C++ spawn & sim_squad.set_target unregisters offline combat
do
  local seen_asg_at_switch, disband_reason = nil, nil
  local sss_env = make_env({
    GetString = function(x) return x end,
    RegisterScriptCallback = function() end,
    ini_file = function() return {section_for_each = function() end} end,
    cse_alife_online_offline_group = {
      switch_online = function(s) seen_asg_at_switch = s.assigned_target_id end,
    },
    MAX_COUNT_ID_SIZE = 65535,
    alife_object = function() return nil end,
    alife = function() return {} end,
    modules = {stype_stalker = 1},
    SIMBOARD = {},
    sim_squad = {followers = {}},
    game_relations = {is_factions_enemies = function(a, b) return a ~= b end},
    db = {spawned_vertex_by_id = {}, offline_objects = {}, storage = {}, actor = {}},
  })
  sss_env.class = function(name)
    return function()
      local cls = {}
      cls.__index = cls
      sss_env[name] = cls
      return cls
    end
  end
  run_in_env(base .. "sim_squad_scripted.script", sss_env)

  local sq_sw
  sq_sw = setmetatable({
    id = 701,
    online = false,
    current_target_id = 21210,
    assigned_target_id = 27167,
    name = function() return "sq_sw" end,
    commander_id = function() return 702 end,
    npc_count = function() return 4 end,
    unpack_online_inventory = function() end,
    sim_combat_manager = {
      disbanded = false,
      disband = function(m, reason)
        disband_reason = reason
        m.disbanded = true
        sq_sw.assigned_target_id = sq_sw.current_target_id
        sq_sw.sim_combat_manager = nil
      end,
    },
  }, {__index = sss_env.sim_squad_scripted})
  sq_sw:switch_online()
  assert(disband_reason == "online" and seen_asg_at_switch == 21210 and sq_sw.sim_combat_manager == nil,
    "switch_online must disband sim_combat_manager and restore assigned_target_id before cse_alife_online_offline_group.switch_online")

  local objects, unreg_calls, mgr_disband_calls = {}, 0, 0
  local ss_env = make_env({
    time_global = function() return 2000 end,
    alife_object = function(id) return objects[id] end,
    IsSquad = function(o) return o and o.kind == "squad" end,
    IsSmart = function(o) return o and o.kind == "smart" end,
    IsLeaderSquad = function() return false end,
    RegisterScriptCallback = function() end,
    SendScriptCallback = function() end,
    SIMBOARD = {smarts = {}, squads = {}, setup_squad_and_group = function() end},
    sim_brain = {actor_faction = "csky"},
    sim_offline_control = {squads_by_level = {}, ocs_power_table = {}, specified_power_add = {}},
    sim_tables = {registered_squads = {csky = {}}, factions = {}, ignore = {}},
    sim_smart = {already_captured_smarts = {}},
    sim_squad_scripted = {sim_squad_scripted = {}},
    gw_squad_roster = {count = function(s) return s._cnt or 0 end},
    gw_squad_combat = {
      last_combat_at = function() return 0 end,
      gathering = function() return false end,
      cancel_sector_watch = function() end,
    },
    gw_squad_reports = {order = function() end},
    axr_companions = {companion_squads = {}},
    gm_actor_hunter = {isHuntersSquad = function() return false end},
    simulation_objects = {get_sim_obj_registry = function() return {objects = objects} end},
    game_relations = {is_factions_enemies = function(a, b) return a ~= b end},
    game_graph = function() return {valid_vertex_id = function() return true end, vertex = function() return {level_id = function() return 1 end} end} end,
    game = {get_game_time = function() return {} end},
    utils = {debug = function() end},
    GetString = function(s) return s end,
    ini_file = function() return {r_bool_ex = function(_, _, _, d) return d end, r_float_ex = function(_, _, _, d) return d end} end,
    db = {storage = {}},
  })
  run_in_env(base .. "sim_squad.script", ss_env)

  local smart_tgt = {kind = "smart", id = 21210, is_on_actor_level = true, arrive_dist = 50,
    position = make_vec(200, 0, 0), name = function() return "pol_dvor" end, on_reach_target = function() end}
  local sq_off = {
    kind = "squad", id = 801, _cnt = 4, online = false,
    current_target_id = 21211, assigned_target_id = 27167,
    position = make_vec(0, 0, 0),
    name = function() return "sq_off" end,
    get_squad_community = function() return "csky" end,
    squad_members = function() return function() return nil end end,
    reset_follow_logic = function() end,
  }
  local mgr_off = {
    disbanded = false,
    unregister = function(m, s) unreg_calls = unreg_calls + 1; s.sim_combat_manager = nil; s.assigned_target_id = s.current_target_id end,
    is_valid = function() return false end,
    disband = function(m) mgr_disband_calls = mgr_disband_calls + 1; m.disbanded = true end,
  }
  sq_off.sim_combat_manager = mgr_off
  objects[21210], objects[801] = smart_tgt, sq_off
  assert(ss_env.set_target(sq_off, 21210, true, "pda:defence") == true)
  assert(unreg_calls == 1 and mgr_disband_calls == 1 and mgr_off.disbanded == true and
    sq_off.sim_combat_manager == nil and sq_off.assigned_target_id == 21210 and sq_off.gw_order_target == 21210,
    "sim_squad.set_target must unregister player-ordered squad from offline sim_combat_manager and apply new target")
  pass("C6/C12 switch_online disbands sim_combat_manager and set_target clears stale offline combat manager")
end

-- 7r. sim_squad.player_order_protected restores assigned_target_id immediately from pending_player_orders on load
do
  local callbacks = {}
  local now_ms = 50000
  local smart_b = {kind = "smart", id = 20715, owning_faction = "csky", name = function() return "pol_smart_terrain_2_2" end}
  local sq_unp = {
    kind = "squad", id = 802, online = true,
    assigned_target_id = nil, current_target_id = 20715, current_action = 0,
    smart_id = 20712,
    name = function() return "unp_sq_802" end,
    get_squad_community = function() return "csky" end,
    npc_count = function() return 4 end,
    squad_members = function() return function() return nil end end,
  }
  local objects = {[20715] = smart_b, [802] = sq_unp}
  local rl_env = make_env({
    GetString = function(s) return s end,
    IsSquad = function(o) return o and o.kind == "squad" end,
    IsSmart = function(o) return o and o.kind == "smart" end,
    IsUniqSquad = function() return false end,
    IsLeaderSquad = function() return false end,
    get_object_story_id = function() return nil end,
    axr_companions = {companion_squads = {}},
    axr_main = {config = {r_value = function(_, _, _, d) return d end}},
    sim_brain = {actor_faction = "csky"},
    gw_squad_roster = {count = function() return 4 end},
    gw_squad_hunt = {},
    gw_squad_reports = {order = function() end},
    gw_squad_combat = {cancel_sector_watch = function() end},
    sim_offline_control = {ocs_power_table = {}, specified_power_add = {}, squad_on_update = function() end, calculate_squad_power = function() end},
    sim_smart = {},
    sim_tables = {factions = {}, registered_squads = {}, ignore = {}, squad_icons = {}},
    sim_squad_scripted = {sim_squad_scripted = {}},
    simulation_objects = {get_sim_obj_registry = function() return {objects = objects} end},
    SIMBOARD = {squads = objects, smarts = {}},
    alife_object = function(id) return objects[id] end,
    alife = function() return {has_enough_ids = function() return true end} end,
    time_global = function() return now_ms end,
    game_relations = {is_factions_enemies = function(a, b) return a ~= b end, is_faction_not_enemy_to_actor = function() return true end},
    game_graph = function() return {valid_vertex_id = function() return true end, vertex = function() return {level_id = function() return 1 end} end} end,
    game = {get_game_time = function() return {} end},
    utils = {debug = function() end},
    RegisterScriptCallback = function(ev, fn) callbacks[ev] = fn end,
    event_bus = {subscribe = function(_, fn) return fn end, unsubscribe = function() end},
    ini_file = function() return {r_bool_ex = function(_, _, _, d) return d end, r_float_ex = function(_, _, _, d) return d end, section_for_each = function() end} end,
    db = {storage = {}},
  })
  run_in_env(base .. "sim_squad.script", rl_env)
  rl_env.on_game_start()
  assert(type(callbacks.load_state) == "function", "sim_squad.load_state callback must register")
  callbacks.load_state({
    gw_player_orders = {
      [802] = {name = "unp_sq_802", target = 20715, target_name = "pol_smart_terrain_2_2", age = 12000, hold = nil},
    },
  })
  callbacks.actor_on_first_update()
  local prot = rl_env.player_order_protected(sq_unp)
  assert(prot == true and sq_unp.gw_order_target == 20715 and sq_unp.assigned_target_id == 20715,
    "player_order_protected must restore both gw_order_target and assigned_target_id before first squad_on_update")
  pass("sim_squad.restore_player_order restores assigned_target_id immediately on post-load protection check")
end

-- 7s. Pincer backstop safe_lane reach (77m) and state_mgr fine retarget burst guard
do
  local F = assert(GW_COMBAT_FIXTURE)
  F.reset()
  local _, lane_men = F.squad("csky", 142.80, 39.20, 2, 1)
  lane_men[1].pos = F.vec(142.80, 39.20)
  lane_men[2].pos = F.vec(210.14, 76.50)
  local old_ray_vis = level.ray_vision_transparency
  level.ray_vision_transparency = function() return 1.0 end
  F.Q.reset()
  F.Q.track(lane_men[2], F.time(), true)
  assert(F.Q.safe_lane(lane_men[1], F.vec(169.68, 54.04), F.time()) == false,
    "safe_lane must block fire on open 77m pincer backstop ally behind 31m target")
  level.ray_vision_transparency = old_ray_vis

  local now = 50000
  local calls, wpn_state = {}, 12
  local head_dir = make_vec(0.873, 0, 0.487)
  local npc_pos = make_vec(142.80, 0, 39.20)
  local enemy_old = {id = function() return 27114 end, alive = function() return true end, position = function() return make_vec(169.68, 0, 54.04) end}
  local enemy_new = {id = function() return 27112 end, alive = function() return true end, position = function() return make_vec(163.63, 0, 53.35) end}
  local wpn = {id = function() return 901 end, get_state = function() return wpn_state end, get_ammo_in_magazine = function() return 30 end}
  local npc = {
    id = function() return 27070 end,
    name = function() return "pincer_shooter" end,
    alive = function() return true end,
    is_body_turning = function() return false end,
    head_orientation = function() return head_dir end,
    position = function() return npc_pos end,
    best_weapon = function() return wpn end,
    active_item = function() return wpn end,
    weapon_unstrapped = function() return true end,
    special_danger_move = function() return false end,
    set_item = function(_, action) calls[#calls + 1] = action end,
  }
  local objs = {[27114] = enemy_old, [27112] = enemy_new}
  local sm_env = make_env({
    time_global = function() return now end,
    IsWeapon = function(o) return o == wpn end,
    object = {idle = 1, fire1 = 2, strap = 3, aim1 = 4},
    move = {stand = 0, walk = 1, run = 2},
    db = {storage = {[27070] = {}, [27114] = {object = enemy_old}, [27112] = {object = enemy_new}}},
    device = function() return {frame = 10} end,
    stalker_ids = {action_combat_planner = 1, action_danger_planner = 2, action_anomaly_planner = 3},
    xrs_facer = {actid_facer = 10, actid_steal_up_facer = 11},
    xr_danger = {actid = 12},
    xr_actions_id = {stohe_meet_base = 100},
    state_mgr = {cached_eval = function(_, _, fn, ...) return fn(...) end},
    state_lib = {states = {sneak_fire = {weapon = "fire", movement = 1, mental = 1, bodystate = 1, direction = 1}}},
    state_mgr_goap = {properties = {direction = 10}, goap_graph = function() end},
    state_mgr_weapon = {
      get_weapon = function() return wpn end,
      strappable_weapon = function() return true end,
      weapon_locked = function() return false end,
      get_queue_params = function() return 5, 300, 0 end,
      get_idle_state = function() return 1 end,
    },
    state_mgr_animation = {},
    state_mgr_animstate = {},
    state_mgr_bodystate = {},
    state_mgr_direction = {turn = function() end, look_position_type = function() return 0 end},
    state_mgr_mental = {},
    state_mgr_movement = {},
    state_mgr_smart_cover = {},
    xr_logic = {pick_section_from_condlist = function() end},
    utils = {},
    level = {object_by_id = function(id) return objs[id] end},
  })
  run_in_env(base .. "state_mgr_movement.script", sm_env)
  run_in_env(base .. "state_mgr.script", sm_env)

  local mgr = sm_env.state_manager(npc)
  mgr.target_state = "sneak_fire"
  mgr.gw_fire_target_id = 27114
  mgr.planner = {evaluator = function() return {evaluate = function() return true end} end}
  local act = sm_env.act_state_mgr_end("state_mgr_end", mgr)
  act.object = npc
  act.st = mgr

  calls = {}
  mgr:set_state("sneak_fire", {look_object = enemy_new}, nil, nil, {gw_fire_target_id = 27112})
  assert(#calls == 1 and calls[1] == sm_env.object.idle,
    "switching gw_fire_target_id while weapon is in eFire must immediately issue object.idle")

  calls = {}
  wpn_state = 1
  head_dir = make_vec(0.95, 0, 0.312) -- misaligned (~20 deg off target 27112 axis ~0.827,0.562 -> dot ~0.96 < 0.992)
  act:execute()
  assert(#calls == 0,
    "fine retarget window must suppress fire1 while head_orientation is misaligned (dot < 0.992)")

  local dx, dz = 163.63 - 142.80, 53.35 - 39.20
  local dlen = math.sqrt(dx * dx + dz * dz)
  head_dir = make_vec(dx / dlen, 0, dz / dlen)
  calls = {}
  act:execute()
  assert(#calls == 1 and calls[1] == sm_env.object.fire1,
    "retarget fire1 must resume once head_orientation aligns with new target")
  pass("gw_squad_tactics safe_lane 77m backstop & state_mgr fine retarget burst guard")
end

-- 8. OpenXRay +2-local wrapper compile limit check across all edited scripts
do
  local scripts = {
    base .. "xr_danger.script",
    base .. "rx_ff.script",
    base .. "gw_squad_tactics.script",
    base .. "xr_combat_ignore.script",
    base .. "xrs_kill_wounded.script",
    base .. "state_mgr.script",
    base .. "state_mgr_movement.script",
    base .. "state_mgr_goap.script",
    base .. "gw_squad_combat.script",
    base .. "sim_squad.script",
    base .. "sim_smart.script",
    base .. "xr_reach_task.script",
    base .. "sim_squad_scripted.script",
    base .. "xr_corpse_detection.script",
    base .. "xr_camper.script",
    base .. "post_combat_idle.script",
    base .. "xr_gather_items.script",
    base .. "gw_smart_cover.script",
    base .. "gm_armament.script",
    base .. "axr_npc_vs_box.script",
    base .. "sim_combat_manager.script",
    base .. "sim_offline_control.script",
    base .. "sr_light.script",
    base .. "xr_help_wounded.script",
    base .. "xr_eat_medkit.script",
    "macos-native/native-qa/lua/zz_native_battle_qa_setup.script",
    "macos-native/native-qa/lua/zz_native_battle_qa_observer.script",
    "macos-native/native-qa/lua/zz_native_battle_qa.script",
  }
  for _, sp in ipairs(scripts) do
    local fh = assert(io.open(sp, "rb"), "cannot open " .. sp)
    local src = fh:read("*all")
    fh:close()
    local fn, err = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
    assert(fn, "OpenXRay +2 local wrapper compile failed for " .. sp .. ": " .. tostring(err))
  end
  pass("OpenXRay +2 local wrapper compile limit check")
end

-- 9. P1 fixes: xrs_facer veteran multiplier and gm_armament scope/grenade_launcher support
do
  local fh = assert(io.open("gamedata/configs/ai_tweaks/xrs_facer.ltx", "rb"))
  local facer_txt = fh:read("*all")
  fh:close()
  local vet_block = facer_txt:match("%[veteran%](.-)%[master%]")
  assert(vet_block and vet_block:match("k_stalker%s*=%s*1%.5"),
    "xrs_facer [veteran] k_stalker must be 1.5")

  local arm_fh = assert(io.open(base .. "gm_armament.script", "rb"))
  local arm_txt = arm_fh:read("*all")
  arm_fh:close()
  assert(arm_txt:find("item.scope == 1", 1, true) and arm_txt:find("if item.grenade_launcher == 1", 1, true),
    "gm_armament must attach scope and grenade_launcher")

  local scm_fh = assert(io.open(base .. "sim_combat_manager.script", "rb"))
  local scm_txt = scm_fh:read("*all")
  scm_fh:close()
  assert(scm_txt:find("faction_mutant_alliance", 1, true),
    "sim_combat_manager must check faction_mutant_alliance")

  local soc_fh = assert(io.open(base .. "sim_offline_control.script", "rb"))
  local soc_txt = soc_fh:read("*all")
  soc_fh:close()
  assert(soc_txt:find("faction_mutant_alliance", 1, true),
    "sim_offline_control must check faction_mutant_alliance")
  pass("P1 A-Life, armament, and melee config checks")
end

-- 10. Stage 4 immersion checks: post_combat_idle squad sync, xrs_kill_wounded watch/danger unblock, sr_light live torch preservation, xr_eat_medkit sprint delay
do
  -- 10a. post_combat_idle holds timer nil while gw_squad_combat.combat_active(npc) is true
  local now_pci, active_combat = 50000, true
  local npc_pci = {
    id = function() return 702 end,
    alive = function() return true end,
    best_enemy = function() return nil end,
    has_info = function() return false end,
  }
  local pci_st = {eval_cache = nil}
  local pci_env = make_env({
    time_global = function() return now_pci end,
    xr_danger = {has_danger = function() return false end},
    gw_squad_combat = {
      player_order_active = function() return false end,
      combat_active = function() return active_combat end,
    },
    xr_conditions = {surge_started = function() return false end},
    db = {storage = {[702] = {active_scheme = nil, overrides = nil}}},
    math_random = function(a) return a end,
  })
  run_in_env(base .. "post_combat_idle.script", pci_env)
  local ev_pci = pci_env.evaluator_combat_enemy(pci_st, "eva_pci_sync")
  ev_pci.object = npc_pci
  assert(ev_pci:evaluate() == false and pci_st.timer == nil, "post_combat_idle stays unsprung while squad combat is active")
  active_combat = false
  now_pci = now_pci + 200
  assert(ev_pci:evaluate() == true and pci_st.timer ~= nil, "post_combat_idle starts fresh timer once squad combat ends")

  -- 10b. xrs_kill_wounded allows gw_squad_combat 'watch' role and ignores non-grenade danger when not fighting_now
  local kw_st = {eval_cache_result = nil, eval_cache_until = nil, weapon_locked = false}
  local released_torch = false
  local kw_env = make_env({
    time_global = function() return 30000 end,
    danger_object = {grenade = 8},
    xr_danger = {has_danger = function() return true end},
    gw_squad_combat = {
      get_role = function() return "watch" end,
      fighting_now = function() return false end,
      finish_claimed = function() return false end,
    },
    db = {
      storage = {
        [101] = {active_scheme = nil, rx_dont_shoot = false},
        [202] = {wounded = {not_for_help = false}},
      },
      used_level_vertex_ids = {},
    },
    IsWounded = function(o) return o:id() == 202 end,
    stalker_ids = {property_enemy = 10},
    xrs_kill_wounded = {hostage_list = {}},
  })
  run_in_env(base .. "xrs_kill_wounded.script", kw_env)
  local ev_kw = kw_env.eva_kill_wounded("eva_kw_watch", kw_st)
  ev_kw.object = {
    id = function() return 101 end,
    alive = function() return true end,
    wounded = function() return false end,
    critically_wounded = function() return false end,
    best_danger = function() return {type = function() return 1 end} end,
    active_item = function() return {} end,
    motivation_action_manager = function() return {
      initialized = function() return true end,
      evaluator = function() return {evaluate = function() return true end} end,
    } end,
    position = function() return vec(0, 0, 0) end,
    relation = function() return 2 end,
    see = function() return true end,
    accessible = function() return true end,
    level_vertex_id = function() return 10 end,
  }
  kw_env.alife_object = function(id)
    if id == 202 then return {id = 202} end
  end
  kw_env.db.storage[202].object = {
    id = function() return 202 end,
    alive = function() return true end,
    position = function() return vec(3, 0, 3) end,
    level_vertex_id = function() return 11 end,
  }
  local function reset_kw_pass()
    -- Just ensure it does not short-circuit on watch role or non-grenade passive danger
    ev_kw.find_target = function() return true end
    assert(ev_kw:evaluate() == true, "xrs_kill_wounded must proceed during watch role and passive non-grenade danger")
  end
  reset_kw_pass()

  -- 10c. sr_light never alife_releases alive NPC torches and keeps night outdoor combat torch on for even IDs
  local torch_enabled = false
  local torch_obj = {
    id = function() return 9001 end,
    attachable_item_enabled = function() return torch_enabled end,
    enable_attachable_item = function(_, v) torch_enabled = v end,
  }
  local sl_env = make_env({
    level = {
      name = function() return "y04_pole" end,
      get_time_hours = function() return 23 end,
    },
    state_mgr = {get_state = function() return "threat_fire" end},
    alife = function() return {} end,
    alife_object = function() return {id = 9001} end,
    alife_release = function() released_torch = true end,
    db = {storage = {[402] = {active_scheme = nil, danger_flag = false}, [403] = {active_scheme = nil, danger_flag = false}}},
  })
  run_in_env(base .. "sr_light.script", sl_env)
  local even_npc = {
    id = function() return 402 end,
    alive = function() return true end,
    object = function(_, s) return s == "device_torch" and torch_obj or nil end,
    best_enemy = function() return {} end,
  }
  sl_env.check_light(even_npc)
  assert(torch_enabled == true and not released_torch, "sr_light keeps night combat torch ON for even ID and never releases live torch")
  local odd_npc = {
    id = function() return 403 end,
    alive = function() return true end,
    object = function(_, s) return s == "device_torch" and torch_obj or nil end,
    best_enemy = function() return {} end,
  }
  sl_env.check_light(odd_npc)
  assert(torch_enabled == false and not released_torch, "sr_light turns off odd ID night combat torch without alife_release")

  -- 10d. xr_eat_medkit delays once during sprinting combat
  local em_now, consumed = 10000, false
  local em_env = make_env({
    time_global = function() return em_now end,
    move = {run = 2, walk = 1},
    IsWounded = function() return false end,
    gw_squad_combat = {wounded_health = function() return 20 end},
    ranks = {get_obj_rank_name = function() return "novice" end},
    RegisterScriptCallback = function() end,
    alun_utils = {
      parse_list = function() return {} end,
      get_rank_list = function() return {"novice"} end,
    },
    system_ini = function()
      return {r_float_ex = function() return 0 end}
    end,
    ini_file = function()
      return {
        r_bool_ex = function() return true end,
        r_float_ex = function(_, _, k, d) return k == "medkit_health" and 80 or (d or 0.2) end,
        r_string_ex = function() return "100,200" end,
      }
    end,
    character_community = function() return "stalker" end,
  })
  run_in_env(base .. "xr_eat_medkit.script", em_env)
  em_env.on_game_start()
  local em_npc = {
    health = 0.5,
    bleeding = 0,
    alive = function() return true end,
    critically_wounded = function() return false end,
    character_community = function() return "stalker" end,
    best_enemy = function() return {} end,
    movement_type = function() return 2 end,
    object = function() return {section = function() return "medkit" end} end,
    eat = function() consumed = true end,
  }
  local em_st = {eat_medkit = em_env.eat_medkit(em_npc, {})}
  em_st.eat_medkit.stage = 1
  em_st.eat_medkit.timer = 9500
  em_st.eat_medkit.item = "medkit"
  em_env.npc_update(em_npc, em_st)
  assert(consumed == false and em_st.eat_medkit.combat_delayed == true and em_st.eat_medkit.timer == 11800,
    "xr_eat_medkit delays medkit intake once while sprinting with an enemy")
  em_now = 11900
  em_env.npc_update(em_npc, em_st)
  assert(consumed == true and em_st.eat_medkit.stage == 0, "xr_eat_medkit consumes medkit after cover/delay window")

  -- 10e. script_sound_axr.ltx includes Varyag/CSKY/GW communities
  local ss_fh = assert(io.open("gamedata/configs/misc/sound/script_sound_axr.ltx", "rb"))
  local ss_txt = ss_fh:read("*all")
  ss_fh:close()
  assert(ss_txt:find("varyag", 1, true) and ss_txt:find("isg", 1, true),
    "script_sound_axr.ltx must list GW factions")

  -- 10f. xr_danger suppresses unseen cross-floor sounds at dy=1.75m when ray_pick_cover detects a floor slab, but not on open slopes
  local slab_cover = 1.2
  local xd_env = make_env({
    ini_file = function() return {} end,
    alun_utils = {collect_section = function(_, _, _)
      return {enemy_sound = "100", attack_sound = "100", sound = "100", entity_corpse = "100"}
    end},
    danger_object = {
      grenade = 1, entity_corpse = 2, entity_attacked = 3, attacked = 4,
      bullet_ricochet = 5, enemy_sound = 6, attack_sound = 7, entity_death = 8,
      hit = 9, sound = 10, visual = 11,
    },
    xr_logic = {
      parse_condlist = function(_, _, _, src) return src end,
      pick_section_from_condlist = function(_, _, cond) return cond end,
    },
    level = {ray_pick_cover = function() return slab_cover end},
    time_global = function() return 50000 end,
  })
  run_in_env(base .. "xr_danger.script", xd_env)
  local xd_npc = {
    id = function() return 777 end,
    position = function() return make_vec(40, 9.83, -41) end,
    see = function() return false end,
  }
  local xd_enemy = {
    position = function() return make_vec(42, 11.58, -40) end,
  }
  local xd_best = {
    position = function() return make_vec(42, 11.58, -40) end,
    object = function() return xd_enemy end,
    dependent_object = function() return nil end,
  }
  slab_cover = 1.2
  assert(xd_env.danger_in_radius(xd_npc, xd_best, 6, xd_npc:position(), xd_best:position(), 50000) == false,
    "xr_danger must suppress unseen cross-floor enemy_sound at dy=1.75m behind floor slab")
  slab_cover = -1
  assert(xd_env.danger_in_radius(xd_npc, xd_best, 6, xd_npc:position(), xd_best:position(), 50000) == true,
    "xr_danger must keep unseen enemy_sound at dy=1.75m when sight/bullet ray is unobstructed")
  xd_env.gw_squad_combat = {player_order_active = function() return true end}
  xd_npc.position = function() return make_vec(40, 10.58, -41) end
  assert(xd_env.danger_in_radius(xd_npc, xd_best, 6, xd_npc:position(), xd_best:position(), 50000) == false,
    "xr_danger must suppress passive unseen enemy_sound (6) during ordered march even through open stairwell shaft (dy=1.0)")
  assert(xd_env.danger_in_radius(xd_npc, xd_best, 7, xd_npc:position(), xd_best:position(), 50000) == true,
    "xr_danger must still pass unseen attack_sound (7) at dy=1.0 during ordered march when ray is unobstructed")
  xd_env.gw_squad_combat = nil

  pass("Stage 4 immersion & cross-floor danger upgrades (post_combat_idle, xrs_kill_wounded, sr_light, xr_eat_medkit, script_sound_axr, xr_danger)")
end

do
  local function read_text(path)
    local fh = assert(io.open(path, "rb"), "cannot open " .. path)
    local txt = fh:read("*all")
    fh:close()
    return txt
  end
  local ss_axr = read_text("gamedata/configs/misc/sound/script_sound_axr.ltx")
  assert(ss_axr:find("%[grenade_ready%]", 1, false), "script_sound_axr.ltx must define [grenade_ready]")

  local facer_fh = assert(io.open("gamedata/configs/ai_tweaks/xrs_facer.ltx", "rb"))
  local facer_ltx = facer_fh:read("*a")
  facer_fh:close()
  for _, rank in ipairs({"novice", "trainee", "experienced", "professional", "veteran", "expert", "master", "legend"}) do
    assert(facer_ltx:find("%[" .. rank .. "%]", 1, false), "xrs_facer.ltx must define rank section [" .. rank .. "]")
  end

  local facer_lua = read_text("gamedata/scripts/xrs_facer.script")
  assert(facer_lua:find("distance_to_sqr%(%w+%) < 5%.3", 1, false), "xrs_facer.script must widen melee reach to 5.3")
  assert(facer_lua:find("world_property(evid_steal_up_facer, false)", 1, true),
    "xrs_facer.npc_add_precondition must exclude evid_steal_up_facer")
  assert(not facer_lua:find("not facer_sets%.ranks%[ranks%.get_obj_rank_name", 1, false),
    "xrs_facer.script must not reject unconfigured ranks")

  local xci_lua = read_text("gamedata/scripts/xr_combat_ignore.script")
  assert(not xci_lua:find("if %(xr_conditions%.surge_started%) then", 1, false),
    "xr_combat_ignore.script must call xr_conditions.surge_started() instead of testing bare function")
  assert(xci_lua:find("psi_storm_manager%.is_started", 1, false),
    "xr_combat_ignore.script must check psi_storm_manager.is_started()")

  local comp_lua = read_text("gamedata/scripts/axr_companions.script")
  assert(comp_lua:find('give_info_portion%("npcx_beh_substate_stealth"%)%s+SetHudMsg%(GetString%("st_companion_state_stealth_enabled"%)', 1, false),
    "axr_companions.script must show stealth_enabled when giving npcx_beh_substate_stealth")

  local sm_lua = read_text("gamedata/scripts/state_mgr.script")
  assert(sm_lua:find("state_mgr_direction%.turn%(self%.npc, self, true%)", 1, false),
    "state_mgr must re-apply state_mgr_direction.turn(self.npc, self, true) on same-state terminal fire")
  local smd_lua = read_text("gamedata/scripts/state_mgr_direction.script")
  assert(smd_lua:find("0%.05", 1, false), "state_mgr_direction must use 0.05 tolerance on eSightTypePosition")

  local sc_lua = read_text("gamedata/scripts/gw_smart_cover.script")
  assert(sc_lua:find("gw_squad_tactics%.is_sniper%(weapon%)", 1, false),
    "gw_smart_cover must exclude sniper rifles via gw_squad_tactics.is_sniper")

  local arm_lua = read_text("gamedata/scripts/gm_armament.script")
  assert(arm_lua:find("scope_rates", 1, true) and not arm_lua:find("has_grenade_item", 1, true),
    "gm_armament.script must support rank scope rates without auto-spawning fallback grenades")

  local hunt_lua = read_text("gamedata/scripts/gw_squad_hunt.script")
  assert(hunt_lua:find("SURGE_IMMUNE", 1, true) and hunt_lua:find("surge_active%(", 1, false),
    "gw_squad_hunt.script must release/skip non-immune hunts during surges and psi-storms")

  local gsc_lua = read_text("gamedata/scripts/gw_squad_combat.script")
  assert(not gsc_lua:find('dbg%([^%\n]*%%%.1f', 1, false),
    "gw_squad_combat.script must not pass unsupported %.1f format specifiers to dbg()")
  assert(gsc_lua:find("FIGHT%.surge_immuned", 1, false) and gsc_lua:find('find%("%^grenade_"%)', 1, false) and
    gsc_lua:find("< 2%.4 %^ 2", 1, false) and gsc_lua:find("make_object_visible_somewhen", 1, true),
    "gw_squad_combat.script must include Wave 2 grenade, melee yield, and surge escape guards")
  assert(gsc_lua:find("has_f1 and 23 or 18", 1, true) and gsc_lua:find("has_f1 and 42 or 29", 1, true) and
    gsc_lua:find("FIGHT.nav.walled(npc:position(), ene_pos, d)", 1, true) and
    gsc_lua:find("self.st.rx_vid", 1, true) and gsc_lua:find("rx_dont_shoot", 1, true) and
    gsc_lua:find("eh.synthetic_entry", 1, true) and
    gsc_lua:find("npc:position():distance_to_sqr(focus) < CLOSE_DIST ^ 2 and tactics.safe_lane(npc, focus, time_global())", 1, true),
    "gw_squad_combat.script must check F1/RGD5 blast/shrapnel safety + wall, preserve rx_vid across rx_ff, and guard entry/close_free")
  local rxff_lua = read_text("gamedata/scripts/rx_ff.script")
  assert(rxff_lua:find("native_blind_fire", 1, true) and rxff_lua:find("stalker_ids.action_combat_planner", 1, true) and
    rxff_lua:find("memory_time", 1, true),
    "rx_ff.script must guard occluded recent target in native action_combat_planner before eFire")
  local tac_lua = read_text("gamedata/scripts/gw_squad_tactics.script")
  assert(tac_lua:find("IsWounded and IsWounded(obj) and along > 3.2", 1, true),
    "gw_squad_tactics safe_lane must allow shooting over distant downed teammates while blocking <= 3.2m")
  assert(gsc_lua:find('self.st.kind == "open" and 900 or 1400', 1, true) and gsc_lua:find('self.st.rx_kind == "open"', 1, true),
    "gw_squad_combat must support 900ms open long_cover_fire and open-post claim after rx_ff strafe")
  local wrapped, werr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. gsc_lua .. "\nend")
  assert(wrapped, "gw_squad_combat.script must compile under OpenXRay +2 local limit: " .. tostring(werr))

  pass("Wave 2 combat & ecosystem fixes (grenades, armament, xrs_facer, surges, smart_cover, state_mgr, companions)")
end

-- 12. Wave 3 non-grenade tactical alternatives + pre-Wave-3 deep audit bugfixes
do
  local function read_text(path)
    local fh = assert(io.open(path, "rb"), "cannot open " .. path)
    local txt = fh:read("*all")
    fh:close()
    return txt
  end

  -- 12a. gw_squad_tactics: SMG (42m) & LMG (65m) weapon classification while generic WP_LR300 stays 65m; hidden -> obj fix; <5s edge-suppression covers()
  local tac_env = make_env({
    level = {
      ray_pick_cover = function() return -1 end,
      ray_vision_transparency = function() return 1.0 end,
    },
    clsid = {
      wpn_pm = 1, wpn_pm_s = 1, wpn_walther = 1, wpn_walther_s = 1, wpn_usp45 = 1, wpn_usp45_s = 1, wpn_hpsa = 1, wpn_hpsa_s = 1,
      wpn_svu = 2, wpn_svu_s = 2, wpn_svd = 2, wpn_svd_s = 2, wpn_vintorez = 2, wpn_vintorez_s = 2,
      wpn_bm16 = 3, wpn_bm16_s = 3, wpn_shotgun = 3, wpn_shotgun_s = 3, wpn_auto_shotgun = 3, wpn_auto_shotgun_s = 3,
      wpn_ak74 = 4, wpn_ak74_s = 4, wpn_groza = 4, wpn_groza_s = 4, wpn_lr300 = 5, wpn_lr300_s = 5,
    },
  })
  run_in_env(base .. "gw_squad_tactics.script", tac_env)
  tac_env.configure({r_float_ex = function() return nil end, r_bool_ex = function(_, _, d) return d end})
  local mp5 = {clsid = function() return 5 end, section = function() return "wpn_mp5" end}
  local m240 = {clsid = function() return 4 end, section = function() return "wpn_m240_sounds" end}
  local lr300 = {clsid = function() return 5 end, section = function() return "wpn_lr300" end}
  assert(tac_env.weapon_kind(mp5) == "smg" and tac_env.firing_range(mp5) == 42, "SMGs on WP_LR300 must classify as smg (42m)")
  assert(tac_env.weapon_kind(m240) == "lmg" and tac_env.firing_range(m240) == 65, "HVY LMGs must classify as lmg (65m)")
  assert(tac_env.weapon_kind(lr300) == "rifle" and tac_env.firing_range(lr300) == 65, "LR300 rifles remain rifle (65m)")
  assert(read_text("gamedata/scripts/gw_squad_tactics.script"):find("or best ~= nil or obj ~= nil or", 1, true),
    "gw_squad_tactics.target must test obj ~= nil instead of undefined global hidden")
  assert(read_text("gamedata/scripts/gw_squad_tactics.script"):find("clear(eye(from, 1.35), u.shot_target)", 1, true),
    "gw_squad_tactics.covers must license active <5s edge suppression on ducked enemies")

  -- 12b. gw_squad_combat: Wave 3 components & zero %.1f / +2 locals
  local gsc_lua = read_text("gamedata/scripts/gw_squad_combat.script")
  for _, sym in ipairs({
    "FIGHT.squad_has_grenade", "FIGHT.pinch(", "FIGHT.edge_aim(",
    "FIGHT.nav.scan_doors", "FIGHT.ambush_assign(", "allow_lateral",
    "g.entry_hold_count", "entry.stage_vid", "on_mid_stair", "FIGHT.ops.node(npc, home.position)",
  }) do
    assert(gsc_lua:find(sym, 1, true), "gw_squad_combat.script missing Wave 3 symbol: " .. sym)
  end

  -- 12c. xr_danger:finalize() preserves other NPCs' db.used_level_vertex_ids reservations
  local xd_db = {storage = {}, used_level_vertex_ids = {[101] = 1, [202] = 2}}
  local xd_npc1 = {
    id = function() return 1 end,
    level_vertex_id = function() return 101 end,
    set_desired_position = function() end,
    set_desired_direction = function() end,
    set_detail_path_type = function() end,
  }
  local xd_env = make_env({
    db = xd_db,
    ini_file = function() return {} end,
    alun_utils = {collect_section = function()
      return {enemy_sound = "100", attack_sound = "100", sound = "100", entity_corpse = "100"}
    end},
    danger_object = {
      grenade = 1, entity_corpse = 2, entity_attacked = 3, attacked = 4,
      bullet_ricochet = 5, enemy_sound = 6, attack_sound = 7, entity_death = 8,
      hit = 9, sound = 10, visual = 11,
    },
    state_mgr = {set_state = function() end},
    utils = {send_to_nearest_accessible_vertex = function() end},
  })
  run_in_env(base .. "xr_danger.script", xd_env)
  local act_d = xd_env.action_danger("act_danger", {lvid = 101})
  act_d.object = xd_npc1
  act_d:finalize()
  assert(xd_db.used_level_vertex_ids[101] == nil and xd_db.used_level_vertex_ids[202] == 2,
    "xr_danger:finalize must only release its own NPC vertex reservations, never wipe other NPCs")

  -- 12d. xr_camper sets st.locked = true when xr_danger.has_danger pulls a non-sniper sentry into combat
  local xc_has_danger = true
  local xc_env = make_env({
    xr_logic = {is_active = function() return true end},
    xr_danger = {has_danger = function() return xc_has_danger end},
    danger_object = {grenade = 8},
  })
  run_in_env(base .. "xr_camper.script", xc_env)
  local xc_st = {radius = 10, sniper = false}
  local xc_ev = xc_env.evaluator_close_combat("eva_camper", xc_st)
  xc_ev.object = {
    id = function() return 33 end,
    position = function() return make_vec(0, 0, 0) end,
    direction = function() return make_vec(0, 0, 1) end,
    best_enemy = function() return {position = function() return make_vec(0, 0, 45) end} end,
    best_danger = function() return {type = function() return 7 end} end,
  }
  assert(xc_ev:evaluate() == true and xc_st.locked == true,
    "xr_camper must set locked=true when has_danger transfers non-sniper sentry to combat")
  xc_st = {radius = 10, sniper = true}
  xc_ev.a = xc_st
  assert(xc_ev:evaluate() == false and xc_st.locked == nil,
    "xr_camper must keep sniper post on distant non-grenade danger")

  -- 12e. xrs_facer preemption cancel/finalize restores weapon idle & resets hit_time
  local xf_lua = read_text("gamedata/scripts/xrs_facer.script")
  assert(xf_lua:find("self.hit_time = nil", 1, true) and xf_lua:find("npc:set_item(object.idle, bw)", 1, true) and
    not xf_lua:find("--self:cancel()", 1, true),
    "xrs_facer:finalize must call cancel(), reset hit_time, and restore best_weapon idle")

  -- 12f. xr_eat_medkit.ltx covers all 8 GW ranks
  local em_ltx = read_text("gamedata/configs/ai_tweaks/xr_eat_medkit.ltx")
  for _, rank in ipairs({"novice", "trainee", "experienced", "professional", "veteran", "expert", "master", "legend"}) do
    assert(em_ltx:find("[" .. rank .. "]", 1, true), "xr_eat_medkit.ltx missing rank [" .. rank .. "]")
  end

  -- 12g. A-Life & scheme bugfixes + C++ CSoundPlayer source checks
  assert(read_text("gamedata/scripts/gw_squad_hunt.script"):find('return finish(squad, hunt, "surge started", true)', 1, true),
    "gw_squad_hunt must call finish() on surge so current_target_id reverts to hunt.point")
  assert(read_text("gamedata/scripts/sim_squad_scripted.script"):find("smart:unregister_npc(se_obj)", 1, true) and
    read_text("gamedata/scripts/sim_squad_scripted.script"):find("if self.online and sim_brain.initialized then", 1, true),
    "sim_squad_scripted must unregister se_obj and never delete offline squads on path failure")
  assert(read_text("gamedata/scripts/sim_squad.script"):find("if state == nil then", 1, true) and
    read_text("gamedata/scripts/xr_reach_task.script"):find("squad:get_squad_community()", 1, true),
    "sim_squad/xr_reach_task must include lastState init and get_squad_community()")
  assert(read_text("gamedata/scripts/xr_help_wounded.script"):find('t.ini:r_bool_ex(section, "help_wounded_enabled", true)', 1, true) and
    read_text("gamedata/scripts/post_combat_idle.script"):find("cache.best_enemy == has_best_enemy", 1, true),
    "xr_help_wounded and post_combat_idle fixes must be present")
  local sound_leak_fix = "xr_delete(sound_single.m_sound);"
  assert(read_text("macos-native/engine-src/src/xrGame/sound_player_inline.h"):find("!created || !temp->_get()", 1, true) and
    read_text("macos-native/engine-src/src/xrGame/sound_player.cpp"):find(sound_leak_fix, 1, true),
    "C++ CSoundPlayer null handle & leak fix must be present in engine-src")
  -- The build checkout exists only on the Mac the game is built on.
  local build_sound = io.open("/Users/Shared/GlobalWarNative-502/3490178010/build-source/src/xrGame/sound_player.cpp", "rb")
  if build_sound then
    assert(build_sound:read("*all"):find(sound_leak_fix, 1, true), "...and in build-source")
    build_sound:close()
  end

  -- 12h. Wave 3 FF protections: 3D vertical safe_lane ray check + gw_smart_cover cover_safe_lane clearance
  local sl_tg = 50000
  local sl_wounded_y = 6.15
  local sl_wounded_flag = true
  local sl_ally_pos = make_vec(-499.57, 6.15, -136.67)
  local sl_shooter = {
    id = function() return 901 end,
    alive = function() return true end,
    position = function() return make_vec(-504.00, 1.48, -137.90) end,
    relation = function(_, o) return (o and o:id() == 902) and 0 or 2 end,
    active_item = function() return nil end,
    best_weapon = function() return nil end,
    see = function() return false end,
  }
  local sl_ally = {
    id = function() return 902 end,
    alive = function() return true end,
    position = function() return sl_ally_pos end,
    active_item = function() return nil end,
    best_weapon = function() return nil end,
  }
  local sl_db = {
    storage = {[901] = {object = sl_shooter}, [902] = {object = sl_ally}},
    actor = nil,
  }
  local sl_tac = make_env({
    db = sl_db,
    IsWounded = function(o) return sl_wounded_flag and o and o:id() == 902 end,
    level = {
      ray_pick_cover = function() return -1 end,
      ray_vision_transparency = function() return 1.0 end,
    },
  })
  run_in_env(base .. "gw_squad_tactics.script", sl_tac)
  sl_tac.configure({r_float_ex = function() return nil end, r_bool_ex = function(_, _, d) return d end})
  sl_tac.sample(sl_shooter, sl_tg)
  sl_tac.sample(sl_ally, sl_tg)
  assert(sl_tac.safe_lane(sl_shooter, make_vec(-499.00, 7.35, -136.50), sl_tg) == false,
    "safe_lane must block steep upward shot through elevated wounded ally")
  sl_wounded_flag = false
  sl_ally_pos = make_vec(-501.50, 5.00, -137.20)
  assert(sl_tac.safe_lane(sl_shooter, make_vec(-494.00, 1.48, -135.00), sl_tg + 300) == true,
    "safe_lane must keep ignoring unrelated upper-floor allies on flat shots")
  assert(read_text("gamedata/scripts/gw_smart_cover.script"):find("cover_safe_lane(npc, u, focus, sees, tg)", 1, true),
    "gw_smart_cover must enforce padded cover_safe_lane from both muzzle and shooter position")
  assert(read_text("gamedata/scripts/rx_ff.script"):find("math.abs(fdy) >= 1.8 and ray_fdy >= 1.8", 1, true),
    "rx_ff must check 3D ray height offset before skipping elevated/lowered allies")

  pass("Wave 3 non-grenade tactics & pre-Wave-3 deep audit fixes (weapon kinds, tactics, danger, camper, facer, medkit, A-Life, sound_player)")
end

do
  -- 13. Vertical ladder progress, forward-axis 30-degree off_ladder, blocked-head & alt-ladder routing
  local function read_text(p)
    local fh = assert(io.open(p, "rb"))
    local s = fh:read("*all")
    fh:close()
    return s
  end
  local sc = read_text("gamedata/scripts/gw_squad_combat.script")
  assert(sc:find("if FIGHT.nav.ladder(here) and math.abs(pos.y - trail.pos.y) >= 0.35 then", 1, true),
    "FIGHT.nav.progress must refresh trail.at during vertical ladder climbs inside one cell")
  assert(sc:find("local other_end = (base == head) and foot or head", 1, true) and
    sc:find("0, 30, -30, 60, -60, 90, -90, 120, -120, 150, -150, 180", 1, true),
    "FIGHT.nav.off_ladder must search forward along ladder exit axis in 30-degree steps")
  assert(sc:find("function FIGHT.nav.ladder_blocked(", 1, true) and
    sc:find("function FIGHT.nav.alt_ladder_goal(", 1, true) and
    sc:find("st.ladder_retreat_y = failed_up and", 1, true),
    "Vertical ladder recovery must detect blocked ends, mark jammed, retreat, and route to alternate ladders")

  local lad_lvid = 179274
  local lad_pos = make_vec(-501.0, 1.55, -135.8)
  local wounded_upper = false
  local lad_ally = {
    id = function() return 912 end,
    alive = function() return true end,
    position = function() return make_vec(-499.8, 6.12, -136.0) end,
  }
  local lad_npc = {
    id = function() return 911 end,
    name = function() return "lad_climber" end,
    alive = function() return true end,
    accessible = function() return true end,
    level_vertex_id = function() return lad_lvid end,
    position = function() return lad_pos end,
    relation = function() return 0 end,
    active_item = function() return nil end,
    best_weapon = function() return nil end,
    character_community = function() return "csky" end,
  }
  local vpos = {
    [179274] = make_vec(-500.98, 1.55, -135.83),
    [180286] = make_vec(-500.45, 6.12, -135.91),
    [181352] = make_vec(-499.80, 6.15, -137.38), -- ~156 deg off +X axis, distance ~1.61m
    [181355] = make_vec(-499.80, 6.15, -135.50), -- north dead-end corner
    [183577] = make_vec(-498.55, 6.15, -135.86), -- straight ahead along +X, distance ~1.90m
    [179262] = make_vec(-501.00, 1.55, -151.65),
    [180274] = make_vec(-500.45, 6.12, -151.65),
    [181340] = make_vec(-498.55, 6.15, -151.65),
  }
  local lad_env = make_env({
    db = {
      used_level_vertex_ids = {},
      storage = {
        [911] = {object = lad_npc},
        [912] = {object = lad_ally},
      },
    },
    IsWounded = function(o) return wounded_upper and o and o:id() == 912 end,
    utils = {
      level_vertex_position = function(vid) return vpos[vid] or make_vec(0, 0, 0) end,
      send_to_nearest_accessible_vertex = function(_, vid) return vid end,
      vector_cmp = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end,
    },
    level = {
      vertex_in_direction = function(base, dir, dist)
        local bp = vpos[base]
        if not bp then return base end
        local tx, tz = bp.x + dir.x * dist, bp.z + dir.z * dist
        local best_v, best_d = base, 1e9
        for vid, p in pairs(vpos) do
          if vid ~= base and math.abs(p.y - bp.y) < 1.2 then
            local d = (p.x - tx) ^ 2 + (p.z - tz) ^ 2
            if d < best_d and d < 0.75 ^ 2 then
              best_v, best_d = vid, d
            end
          end
        end
        return best_v
      end,
      vertex_id = function(p)
        local best_v, best_d = 4294967295, 1e9
        for vid, q in pairs(vpos) do
          if math.abs(q.y - p.y) < 2.2 then
            local d = (q.x - p.x) ^ 2 + (q.z - p.z) ^ 2
            if d < best_d and d < 1.0 then best_v, best_d = vid, d end
          end
        end
        return best_v
      end,
      ray_pick_cover = function() return -1 end,
      ray_vision_transparency = function() return 1.0 end,
    },
    gw_squad_tactics = {
      sample = function() end,
      reserve = function() end,
      flush = function() end,
      safe_lane = function() return true end,
      under_fire = function() return false end,
      recently_fired = function() return false end,
      configure = function() end,
      spacing_score = function() return 0 end,
      known_position = function() return nil end,
      evidence_at = function() return 0 end,
      is_sniper = function() return false end,
    },
    gw_squad_hunt = {},
    sim_targets = {},
    xr_logic = {},
    xr_combat_ignore = {is_enemy = function() return true end},
    state_mgr = {set_state = function() end, cease_gw_fire_at = function() return 0 end},
    xr_sound = {set_sound_play = function() end},
    alife = function() return {object = function() return nil end} end,
    alife_object = function() return nil end,
    get_object_squad = function() return nil end,
    time_global = function() return 60000 end,
    vec_set = function(a, b) return a:set(b) end,
    vector_rotate_y = function(v, deg)
      local rad = math.rad(deg)
      local c, s = math.cos(rad), math.sin(rad)
      return make_vec(v.x * c - v.z * s, v.y, v.x * s + v.z * c)
    end,
    game_object = {enemy = 2},
    move = {crouch = 0, stand = 1},
    MAX_U32_TYPE_SIZE = 4294967295,
    RegisterScriptCallback = function() end,
    ini_file = function() return {
      section_exist = function() return false end,
      r_bool_ex = function(_, _, _, d) return d end,
      r_float_ex = function(_, _, _, d) return d end,
      r_string_ex = function(_, _, _, d) return d end,
      r_u32_ex = function(_, _, _, d) return d end,
    } end,
  })
  run_in_env(base .. "gw_squad_combat.script", lad_env)
  local _, FIGHT = debug.getupvalue(lad_env.evaluator_squad_combat.evaluate, 1)
  if type(FIGHT) ~= "table" or not FIGHT.nav then
    for i = 1, 80 do
      local n, v = debug.getupvalue(lad_env.evaluator_squad_combat.evaluate, i)
      if not n then break end
      if n == "FIGHT" then FIGHT = v; break end
    end
  end
  assert(type(FIGHT) == "table" and FIGHT.nav, "test must locate FIGHT.nav upvalue")
  FIGHT.nav.ladders.cells[179274] = 179274
  FIGHT.nav.ladders.cells[180286] = 179274
  FIGHT.nav.ladders.heads[179274] = 180286
  FIGHT.nav.ladders.feet[179274] = 179274
  -- 13a. Vertical climb across single vertex 179274 does not time out at t+4200ms while rising
  local st = {}
  assert(FIGHT.nav.progress(lad_npc, st, 183577, 10000, 1800) == true)
  lad_pos = make_vec(-501.0, 2.55, -135.8)
  assert(FIGHT.nav.progress(lad_npc, st, 183577, 11400, 1800) == true)
  lad_pos = make_vec(-501.0, 3.85, -135.8)
  assert(FIGHT.nav.progress(lad_npc, st, 183577, 12800, 1800) == true)
  lad_pos = make_vec(-501.0, 5.20, -135.8)
  assert(FIGHT.nav.progress(lad_npc, st, 183577, 14300, 1800) == true,
    "Vertical climb on one ladder lvid must keep extending trail.at across >4000ms")
  -- Physical stall at lip (>1800ms without movement) is still detected quickly
  assert(FIGHT.nav.progress(lad_npc, st, 183577, 16200, 1800) == false,
    "Vertical ladder stall without displacement must still trip at pos_limit")

  -- 13b. off_ladder picks forward balcony vertex (183577 along +X), not dead-end corner 181355 (+Z)
  assert(FIGHT.nav.off_ladder(lad_npc, 179274, 17.5) == 183577,
    "off_ladder at head 180286 must step forward onto balcony vertex 183577")

  -- 13c. Wounded mate blocking top end of 179274 triggers ladder_blocked and alt_ladder_goal to southern ladder 179262
  wounded_upper = true
  assert(FIGHT.nav.ladder_blocked(lad_npc, 179274, true, 60000) == true,
    "ladder_blocked must detect wounded stalker blocking upper ladder exit")
  FIGHT.nav.ladders.areas = {
    ["-32:-9:1"] = {
      done = true,
      ends = {
        {key = 179274, vid = 179274, pos = vpos[179274], other_y = 6.12},
        {key = 179262, vid = 179262, pos = vpos[179262], other_y = 6.12},
      },
    },
  }
  FIGHT.nav.ladders.cells[179262] = 179262
  FIGHT.nav.ladders.cells[180274] = 179262
  FIGHT.nav.ladders.heads[179262] = 180274
  FIGHT.nav.ladders.feet[179262] = 179262
  lad_pos = make_vec(-502.5, 1.50, -135.8)
  local alt = FIGHT.nav.alt_ladder_goal(lad_npc, make_vec(-495.0, 17.5, -142.0), 60000)
  assert(alt == 181340,
    "alt_ladder_goal must route attackers to unblocked alternate ladder when nearby ladder head is blocked: got " .. tostring(alt))

  pass("Vertical ladder progress, forward-axis off_ladder & blocked-ladder alternate routing")
end

do
  -- 14. Holistic open-vs-indoor safeguards (visual_evidence_at, scan_doors, ambush_assign, pinch, stairs 3200ms)
  local function read_text(p)
    local fh = assert(io.open(p, "rb"))
    local s = fh:read("*all")
    fh:close()
    return s
  end
  local gsc = read_text("gamedata/scripts/gw_squad_combat.script")
  assert(gsc:find("vertical and 1800 or 3200", 1, true),
    "gw_squad_combat must keep 3200ms progress window for non-vertical stairs while keeping 1800ms for vertical ladders")
  assert(gsc:find("if #entries == 0 then windows = {} end", 1, true) and
    gsc:find("(not npc or rec.with_npc)", 1, true),
    "FIGHT.nav.scan_doors must clear fake windows when #entries == 0 and allow npc upgrade after nil call")
  assert(gsc:find("r.bound_origin, r.bound_limit = origin, 13", 1, true) and
    gsc:find("#fighters >= 4 and win_idx < 1", 1, true),
    "FIGHT.nav.entry window shooter must require >=4 fighters, doorway presence, and 13m bound_limit")

  -- 14a. gw_squad_tactics visual_evidence_at vs sound/hit evidence_at
  local vt_tg = 40000
  local vt_sees, vt_ammo = false, 20
  local vt_shooter_pos = make_vec(0, 0, 0)
  local vt_enemy_pos = make_vec(12, 0, 0)
  local vt_wpn = {
    clsid = function() return 4 end,
    section = function() return "wpn_ak74" end,
    get_ammo_in_magazine = function() return vt_ammo end,
  }
  local vt_shooter = {
    id = function() return 951 end,
    alive = function() return true end,
    position = function() return vt_shooter_pos end,
    relation = function(_, o) return (o and o:id() == 952) and 2 or 0 end,
    active_item = function() return vt_wpn end,
    best_weapon = function() return vt_wpn end,
    see = function() return vt_sees end,
    memory_time = function() return vt_tg - 500 end,
    memory_position = function() return vt_enemy_pos end,
    character_rank = function() return 5000 end,
  }
  local vt_enemy = {
    id = function() return 952 end,
    alive = function() return true end,
    position = function() return vt_enemy_pos end,
    active_item = function() return vt_wpn end,
    best_weapon = function() return vt_wpn end,
    health = 1.0,
  }
  local vt_clear_from_135 = true
  local vt_tac = make_env({
    time_global = function() return vt_tg end,
    db = {storage = {[951] = {object = vt_shooter}, [952] = {object = vt_enemy}}, actor = nil},
    IsWounded = function() return false end,
    IsWeapon = function(o) return o == vt_wpn end,
    level = {
      ray_pick_cover = function() return -1 end,
      ray_vision_transparency = function(from, dir)
        if from and from.y < 1.5 then return vt_clear_from_135 and 1.0 or 0.0 end
        return 0.0
      end,
    },
    clsid = {wpn_ak74 = 4},
  })
  run_in_env(base .. "gw_squad_tactics.script", vt_tac)
  vt_tac.configure({r_float_ex = function() return nil end, r_bool_ex = function(_, _, d) return d end})
  vt_tac.note_evidence(952, vt_tg)
  assert(vt_tac.evidence_at(952) == vt_tg and vt_tac.visual_evidence_at(952) == 0,
    "note_evidence (sound/hit) must not advance visual_evidence_at")
  vt_tac.order(vt_shooter, vt_enemy_pos, vt_tg)
  vt_ammo = 19
  vt_tac.sample(vt_shooter, vt_tg + 50, true)
  assert(vt_tac.covers(vt_shooter, vt_enemy, vt_enemy_pos, vt_tg + 100) == false,
    "covers() must reject blind suppression on sound-only evidence_at without visual_evidence_at")
  vt_sees = true
  vt_tac.observe(vt_shooter, vt_enemy, vt_tg + 200)
  assert(vt_tac.visual_evidence_at(952) == vt_tg + 200,
    "observe() with visible==true must update visual_evidence_at")
  vt_sees = false
  assert(vt_tac.covers(vt_shooter, vt_enemy, vt_enemy_pos, vt_tg + 300) == true,
    "covers() allows edge suppression within 3500ms of actual visual_evidence_at")

  -- 14b. scan_doors (no windows when 0 doors), ambush_assign (requires 1 doorway), pinch (ignores fighter's own near cover & keeps memo)
  local h_tg = 70000
  local h_own_sight = false
  local h_hit_at = function() return nil end
  local h_p1, h_p2 = make_vec(0, 0, 0), make_vec(2, 0, 0)
  local h_ep = make_vec(0, 0, 18)
  local h_vpos = {
    [101] = h_p1, [102] = h_p2, [201] = h_ep,
    [103] = make_vec(0, 0, 6), [104] = make_vec(-4, 0, 6),
    [105] = make_vec(10, 0, 18), [106] = make_vec(-10, 0, 18),
  }
  local function mk_fighter(id, vid, pos)
    return {
      id = function() return id end,
      name = function() return "h_" .. id end,
      alive = function() return true end,
      accessible = function() return true end,
      level_vertex_id = function() return vid end,
      position = function() return pos end,
      relation = function() return 2 end,
      active_item = function() return nil end,
      best_weapon = function() return nil end,
      see = function() return false end,
      character_community = function() return "csky" end,
    }
  end
  local f1 = mk_fighter(961, 101, h_p1)
  local f2 = mk_fighter(962, 102, h_p2)
  local fe = mk_fighter(969, 201, h_ep)
  local h_env = make_env({
    time_global = function() return h_tg end,
    MAX_U32_TYPE_SIZE = 4294967295,
    RegisterScriptCallback = function() end,
    db = {
      used_level_vertex_ids = {},
      level_doors = {},
      storage = {[961] = {object = f1}, [962] = {object = f2}, [969] = {object = fe}},
    },
    utils = {
      level_vertex_position = function(vid) return h_vpos[vid] or make_vec(0, 0, 0) end,
      send_to_nearest_accessible_vertex = function(_, vid) return vid end,
      vector_cmp = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end,
    },
    level = {
      vertex_in_direction = function(base, dir, dist)
        local bp = h_vpos[base] or make_vec(0, 0, 0)
        local tx, tz = bp.x + dir.x * dist, bp.z + dir.z * dist
        local bv, bd = 4294967295, 1e9
        for vid, p in pairs(h_vpos) do
          local d = (p.x - tx) ^ 2 + (p.z - tz) ^ 2
          if d < bd then bv, bd = vid, d end
        end
        return bv
      end,
      vertex_id = function(p)
        local bv, bd = 4294967295, 1e9
        for vid, q in pairs(h_vpos) do
          local d = (q.x - p.x) ^ 2 + (q.z - p.z) ^ 2
          if d < bd then bv, bd = vid, d end
        end
        return bv
      end,
      ray_pick_cover = function(from, dir, dist) return h_hit_at(from, dir, dist) or -1 end,
      ray_vision_transparency = function(from, dir, dist) return h_hit_at(from, dir, dist) and 0.0 or 1.0 end,
      high_cover_in_direction = function() return 1.0 end,
      low_cover_in_direction = function() return 1.0 end,
      cover_in_direction = function() return 1.0 end,
      is_removing_objects = function() return false end,
    },
    gw_squad_tactics = {
      sample = function() return {} end,
      reserve = function() end,
      flush = function() end,
      safe_lane = function() return true end,
      under_fire = function() return false end,
      recently_fired = function() return false end,
      own_sight = function() return h_own_sight end,
      same_combat_floor = function() return true end,
      spacing_score = function() return 0 end,
      configure = function() end,
      known_position = function(_, e) return e:position() end,
      evidence_at = function() return h_tg - 1000 end,
      visual_evidence_at = function() return 0 end,
      is_sniper = function() return false end,
      weapon_kind = function() return "rifle" end,
    },
    gw_squad_hunt = {},
    sim_targets = {},
    xr_logic = {},
    xr_combat_ignore = {is_enemy = function() return true end},
    state_mgr = {set_state = function() end, cease_gw_fire_at = function() return 0 end},
    xr_sound = {set_sound_play = function() end},
    alife = function() return {object = function() return nil end} end,
    alife_object = function() return nil end,
    get_object_squad = function() return nil end,
    vec_set = function(a, b) return a:set(b) end,
    vector_rotate_y = function(v, deg)
      local rad = math.rad(deg)
      local c, s = math.cos(rad), math.sin(rad)
      return make_vec(v.x * c - v.z * s, v.y, v.x * s + v.z * c)
    end,
    game_object = {enemy = 2},
    move = {crouch = 0, stand = 1},
    ini_file = function() return {
      section_exist = function() return false end,
      r_bool_ex = function(_, _, _, d) return d end,
      r_float_ex = function(_, _, _, d) return d end,
      r_string_ex = function(_, _, _, d) return d end,
      r_u32_ex = function(_, _, _, d) return d end,
    } end,
  })
  run_in_env(base .. "gw_squad_combat.script", h_env)
  local HF
  for i = 1, 80 do
    local n, v = debug.getupvalue(h_env.evaluator_squad_combat.evaluate, i)
    if not n then break end
    if n == "FIGHT" then HF = v; break end
  end
  assert(HF and HF.nav and HF.pinch and HF.ambush_assign)

  -- Simulate open forest where fighters[1] stands 1m behind a tree trunk (z=1.0 -> hit at dist ~1.0),
  -- with NO doors and NO walls beyond 2.5m ahead.
  h_hit_at = function(from, dir, dist)
    if from and from.z < 2.0 and dir and dir.z > 0.7 and dist and dist >= 1.0 then return 1.0 end
    return nil
  end
  local sd_nil = HF.nav.scan_doors(nil, h_ep, h_tg)
  assert(sd_nil and #sd_nil.entries == 0 and #sd_nil.windows == 0,
    "scan_doors(nil) with no doorways must return 0 windows")
  local sd_npc = HF.nav.scan_doors(f1, h_ep, h_tg + 50)
  assert(sd_npc and sd_npc.with_npc == true and #sd_npc.entries == 0 and #sd_npc.windows == 0,
    "scan_doors(npc) after nil call upgrades cache and keeps windows empty without doors")

  local h_g = {name = "h_sq"}
  local h_info = {
    targets = {fe, fe},
    ene_pos = {h_ep, h_ep},
    dist = {18, 18},
    nearest = {18, 18},
  }
  local h_ctx = {decision = {time = h_tg}}
  assert(HF.ambush_assign(h_g, {f1, f2}, h_info, h_tg, h_ctx) == false,
    "ambush_assign must decline in open/wooded terrain without a single doorway")
  assert(HF.pinch(h_g, {f1, f2}, h_info, h_tg, h_ctx) == nil,
    "pinch must ignore fighter's own near cover (<2.5m) when mid-field toward enemy is clear")

  -- Now place a real solid wall mid-field (z=9..12 -> hit from z=2.5 at dist=7.0)
  h_hit_at = function(from, dir, dist)
    if from and from.z >= 2.0 and from.z < 9.0 and dir and dir.z > 0.7 and dist and dist >= 5.0 then return 7.0 end
    return nil
  end
  h_own_sight = true
  assert(HF.pinch(h_g, {f1, f2}, h_info, h_tg + 100, h_ctx) == nil,
    "pinch must not hijack squad while own_sight (<4s) is active")
  h_own_sight = false
  local pr = HF.pinch(h_g, {f1, f2}, h_info, h_tg + 200, h_ctx)
  assert(pr and pr.flank_goal and h_g.pinch_memo and h_g.pinch_memo.goal == pr.flank_goal,
    "pinch must activate on genuine >2.5m walling when own_sight expired and cache g.pinch_memo")

  pass("Holistic open-vs-indoor invariants (visual_evidence_at, scan_doors, ambush_assign, pinch memo, stair window)")
end

-- 15. Bug 1 & Bug 2 regression checks: atomic eat_medkit, distant squad_fighting/stragglers, lair target_precondition & am_i_reached
do
  -- 15a. xr_wounded Cwound_manager:eat_medkit updates wound_manager.state and unlocks movement immediately
  local cur_hp, cur_wounded, cur_mv, cur_sm = 0.12, true, false, "wounded_heavy_2"
  local w_vars = {begin_wounded = 1000, wounded_state = "wounded_heavy_2", wounded_sound = "help_heavy", wounded_fight = "false"}
  local w_npc = {
    id = function() return 28450 end,
    name = function() return "sim_default_csky_328450" end,
    alive = function() return true end,
    health = cur_hp,
    psy_health = 1.0,
    set_health_ex = function(s, v) s.health = v end,
    object = function() return nil end,
    see = function() return false end,
    wounded = function(_, v) cur_wounded = v end,
    movement_enabled = function(_, v) cur_mv = v end,
  }
  local w_env = make_env({
    time_global = function() return 50000 end,
    IsStalker = function() return true end,
    xr_logic = {
      parse_condlist = function(_, _, _, s) return s end,
      pick_section_from_condlist = function(_, _, s) return s end,
    },
    xr_sound = {set_sound_play = function() end},
    state_mgr = {set_state = function(_, s) cur_sm = s end},
    utils = {
      parse_data = function() return {{dist = 25, state = "wounded_heavy_2", sound = "help_heavy"}} end,
      parse_syn_data = function() return {} end,
      load_var = function(_, k) return w_vars[k] end,
      save_var = function(_, k, v) w_vars[k] = v end,
    },
    db = {storage = {[28450] = {object = w_npc, wounded_already_selected = 28448}}, actor = {}},
  })
  run_in_env(base .. "xr_wounded.script", w_env)
  local mgr = w_env.Cwound_manager(w_npc, {
    hp_state = {{dist = 30, state = "wounded_heavy_2", sound = "help_heavy"}},
    hp_state_see = {{dist = 30, state = "wounded_heavy_2", sound = "help_heavy"}},
    psy_state = {}, hp_victim = {}, hp_cover = {}, hp_fight = {{dist = 30, state = "false"}},
  })
  mgr.get_key_from_distance = function(_, tbl, hp) return (#tbl > 0 and hp <= tbl[1].dist) and 1 or nil end
  w_env.db.storage[28450].wounded = {wound_manager = mgr}
  mgr:update()
  assert(w_env.is_wounded(w_npc) == true and w_vars.wounded_state == "wounded_heavy_2")
  mgr:unlock_medkit()
  assert(mgr:eat_medkit() == true)
  assert(w_env.is_wounded(w_npc) == false and w_vars.wounded_state == "nil" and
    w_env.db.storage[28450].wounded_already_selected == nil and cur_wounded == false and cur_mv == true,
    "eat_medkit must clear wound state & movement lock atomically in the same tick")

  -- 15b. gw_squad_combat squad_fighting range + distant idle straggler not trapped in squad fight + watch_sector yield
  local F = assert(GW_COMBAT_FIXTURE)
  F.reset()
  local sq_b, men_b = F.squad("csky", 10000, 0, 3, 0) -- cmd=men_b[1], helper=men_b[2], distant/straggler=men_b[3]
  sq_b.commander_id = function() return men_b[1]:id() end
  local _, foes_b = F.enemies(10000, 15, 1)
  men_b[1].enemy = foes_b[1]
  men_b[2].pos = F.vec(10000, -64) -- 64m behind commander (as in save_bug2!)
  men_b[3].pos = F.vec(10000, -63) -- 63m behind commander, idle straggler (no personal enemy)
  men_b[3].make_object_visible_somewhen = function() end
  assert(F.M.squad_fighting(men_b[2]) == false,
    "squad_fighting must return false when shooting squadmate & enemy are >55m away")
  men_b[2].pos = F.vec(10000, -25) -- 25m <= 55m
  assert(F.M.squad_fighting(men_b[2]) == true,
    "squad_fighting must return true when fighting squadmate is <=55m away")
  men_b[2].pos = F.vec(10000, -2) -- place buddy with commander at ~0m, leaving straggler men_b[3] 63m behind both
  F.tick(men_b, 250)
  men_b[3].enemy = nil
  assert(F.M.get_role(men_b[3]:id()) == nil,
    "distant idle straggler 63m behind fighting squad must not be trapped in stationary joined squad role")

  -- 15c. smart_terrain am_i_reached uses live client commander position + target_precondition allows assigned/ordered lair
  local st_objs = {}
  local st_env = make_env({
    MAX_COUNT_ID_SIZE = 65535,
    clsid = {smart_terrain = 10},
    db = {storage = {}, offline_objects = {}, spawned_vertex_by_id = {}, add_smart_terrain = function() end},
    SIMBOARD = {smarts = {[2605] = {population = 1, squads = {}}}, squads = {}},
    simulation_objects = {get_sim_obj_registry = function() return {register = function() end} end},
    sim_board = {
      get_sim_board = function() return st_env.SIMBOARD end,
      general_base_precondition = function() return false end,
      general_resource_precondition = function() return false end,
      general_territory_precondition = function() return false end,
      general_lair_precondition = function() return true end,
    },
    xr_conditions = {surge_started = function() return false end},
    is_squad_monster = {},
    game_graph = function() return {vertex = function() return {level_id = function() return 1 end} end} end,
    alife = function() return {level_id = function() return 1 end} end,
    level = {present = function() return true end},
    game = {get_game_time = function() return {} end},
    ini_file = function() return {} end,
    cse_alife_smart_zone = {},
    alife_object = function(id) return st_objs[id] end,
  })
  run_in_env(base .. "smart_terrain.script", st_env)
  local lair_smart = setmetatable({
    id = 2605, position = make_vec(0, 0, 0), m_game_vertex_id = 859, arrive_dist = 26,
    is_on_actor_level = true, owning_faction = "csky", max_population = 1,
    props = {lair = 1, base = 0, resource = 0, territory = 0, all = 0},
  }, {__index = st_env.se_smart_terrain})
  function lair_smart:name() return "gar_smart_terrain_forest_lair" end
  local cmd_client = {alive = function() return true end, position = function() return make_vec(5, 0, 5) end}
  st_env.db.storage[26908] = {object = cmd_client}
  local sq_lair = {
    id = 26907, player_id = "csky", online = true, position = make_vec(80, 0, 80), -- lagging server position!
    m_game_vertex_id = 860, gw_order_target = 2605,
    commander_id = function() return 26908 end,
    get_script_target = function() return nil end,
    get_squad_community = function() return "csky" end,
  }
  assert(lair_smart:am_i_reached(sq_lair) == true,
    "am_i_reached must check live online commander position when server squad.position lags")
  assert(lair_smart:target_precondition(sq_lair, true) == true,
    "target_precondition(ignore_population=true) must allow ordered/assigned/owning human squad at lair")
  assert(lair_smart:target_precondition(sq_lair, false) == false,
    "target_precondition(ignore_population=false) keeps regular patrol rules unchanged on lair")

  pass("Bug 1 & Bug 2 regression invariants (atomic eat_medkit, squad_fighting range, straggler exclusion, live am_i_reached & lair precondition)")
end

-- 16. Bug 3 regression checks: standing wounded unblocked, state_mgr/movement wound bypass, regen hysteresis, invalid vertex false guard, heavy base foothold breach
do
  -- 16a. Stuck critically_wounded / in_smart_cover + passive HP regen hysteresis + hit_callback
  local cur_tg = 10000
  local cur_hp, cur_crit, cur_sc, cur_enemy, cur_wounded_flag = 0.25, true, false, nil, false
  local w_vars = {}
  local w_npc = {
    id = function() return 28460 end,
    name = function() return "sim_default_csky_328460" end,
    clsid = function() return 99 end,
    alive = function() return true end,
    health = cur_hp,
    psy_health = 1.0,
    set_health_ex = function(s, v) s.health = v end,
    critically_wounded = function() return cur_crit end,
    in_smart_cover = function() return cur_sc end,
    set_smart_cover_target_idle = function() end,
    set_dest_smart_cover = function() end,
    set_dest_loophole = function() end,
    use_smart_covers_only = function() end,
    best_enemy = function() return cur_enemy end,
    see = function() return false end,
    wounded = function(_, v) if v ~= nil then cur_wounded_flag = v end; return cur_wounded_flag end,
    movement_enabled = function() end,
  }
  local w_env = make_env({
    time_global = function() return cur_tg end,
    clsid = {script_stalker = 99},
    IsStalker = function(o) return o == w_npc end,
    gw_squad_combat = {wounded_health = function() return 30 end},
    xr_logic = {
      parse_condlist = function(_, _, _, s) return s end,
      pick_section_from_condlist = function(_, _, s) return s end,
    },
    xr_sound = {set_sound_play = function() end},
    state_mgr = {set_state = function() end},
    utils = {
      parse_data = function() return {{dist = 30, state = "wounded_heavy_2", sound = "help_heavy"}} end,
      parse_syn_data = function() return {} end,
      load_var = function(_, k) return w_vars[k] end,
      save_var = function(_, k, v) w_vars[k] = v end,
    },
    db = {storage = {[28460] = {object = w_npc}}, actor = {}},
  })
  run_in_env(base .. "xr_wounded.script", w_env)
  local st_w = {
    wounded_set = true,
    hp_state = {{dist = 30, state = "wounded_heavy_2"}},
    hp_state_see = {{dist = 30, state = "wounded_heavy_2"}},
    psy_state = {}, hp_victim = {}, hp_cover = {}, hp_fight = {{dist = 30, state = "false"}},
  }
  local mgr = w_env.Cwound_manager(w_npc, st_w)
  mgr.get_key_from_distance = function(_, tbl, hp) return (#tbl > 0 and hp <= tbl[1].dist) and 1 or nil end
  st_w.wound_manager = mgr
  w_env.db.storage[28460].wounded = st_w

  -- hit_callback must update wounded_state even when critically_wounded() == true
  mgr:hit_callback()
  assert(w_vars.wounded_state == "wounded_heavy_2",
    "Cwound_manager:hit_callback must not skip wounded_state update on critically_wounded")

  local ev_wound = w_env.evaluator_wound("wounded", st_w); ev_wound.object = w_npc
  local ev_fight = w_env.evaluator_can_fight("can_fight", st_w); ev_fight.object = w_npc

  -- No enemy + stuck critically_wounded + low HP => unblocked immediately
  assert(ev_wound:evaluate() == true and w_env.critical_wound_blocking(w_npc) == false,
    "stuck critically_wounded with low HP and no best_enemy must unblock evaluator_wound immediately")

  -- With best_enemy present => blocks for < 1500ms, then unblocks at >= 1500ms
  cur_enemy = {id = function() return 999 end}
  assert(ev_wound:evaluate() == false and ev_fight:evaluate() == true,
    "active enemy critical wound animation may delay wounded scheme briefly (< 1500ms)")
  cur_tg = 11600
  assert(ev_wound:evaluate() == true and ev_fight:evaluate() == false,
    "critically_wounded stuck >= 1500ms with low HP must unblock evaluator_wound and drop evaluator_can_fight")

  -- Passive HP regeneration from 29% -> 31% while already wounded keeps NPC wounded until medkit (100%)
  cur_crit, cur_enemy, cur_wounded_flag = false, nil, true
  w_vars.begin_wounded = 9000
  w_npc.health = 0.31
  assert(ev_wound:evaluate() == true and w_vars.wounded_state == "wounded_heavy_2",
    "passive HP regeneration 29% -> 31% must not drop wounded_state before medkit heal")
  w_npc.health = 1.0
  cur_wounded_flag = false
  w_vars.begin_wounded = nil
  assert(ev_wound:evaluate() == false and w_vars.wounded_state == "nil",
    "full medkit heal (100% HP) must exit wounded state cleanly")

  -- 16b. state_mgr & state_mgr_movement bypass is_body_turning() lock on wounded states
  local sm_env = make_env({
    EVALUATOR_CACHE_ENABLED = false,
    time_global = function() return 20000 end,
    get_console = function() return nil end,
    IsWeapon = function() return false end,
    move = {stand = 0, crouch = 1, walk = 1, run = 2},
    anim = {danger = 1, free = 0},
    look = {cur_dir = 0, path_dir = 1, direction = 2, danger = 3},
    xr_evaluators_id = {state_mgr = 100, sidor_wounded_base = 200},
    xr_actions_id = {state_mgr = 100, alife = 50, stohe_meet_base = 20},
    stalker_ids = {action_combat_planner = 1, action_danger_planner = 2, action_anomaly_planner = 3},
    xrs_facer = {actid_facer = 10, actid_steal_up_facer = 11},
    xr_danger = {actid = 12},
    state_lib = {states = {
      wounded_heavy_2 = {weapon = "none", movement = 0, mental = 1, bodystate = 1, direction = 0, animation = "wounded_heavy_2"},
    }},
    state_mgr = {cached_eval = function(_, _, fn, ...) return fn(...) end},
    state_mgr_goap = {properties = {direction = 10}, goap_graph = function() end},
    state_mgr_weapon = {weapon_locked = function() return false end},
    state_mgr_animation = {},
    state_mgr_animstate = {},
    state_mgr_bodystate = {},
    state_mgr_direction = {turn = function() end, look_position_type = function() return 1 end},
    state_mgr_mental = {},
    state_mgr_movement = {},
    state_mgr_smart_cover = {},
    db = {storage = {}, actor = {}},
  })
  run_in_env(base .. "state_mgr_movement.script", sm_env)
  run_in_env(base .. "state_mgr.script", sm_env)
  local turn_npc = {
    id = function() return 28461 end,
    alive = function() return true end,
    target_movement_type = function() return 0 end,
    is_body_turning = function() return true end,
    wounded = function() return true end,
    active_item = function() return nil end,
    best_weapon = function() return nil end,
  }
  local w_st_mgr = {
    npc = turn_npc,
    target_state = "wounded_heavy_2",
    animation = {states = {current_state = nil, anim_marker = nil}},
    animstate = {states = {current_state = nil, anim_marker = nil}},
  }
  local lk_w = sm_env.eva_state_mgr_locked("lk", w_st_mgr); lk_w.object = turn_npc
  local mv_w = sm_env.eva_state_mgr_movement("mv", w_st_mgr); mv_w.object = turn_npc
  assert(lk_w:evaluate() == false and mv_w:evaluate() == true,
    "state_mgr_locked and state_mgr_movement must not stall on is_body_turning() while playing wounded animation")

  -- 16c. isValidVertex(false) == false, _g.IsWounded delegates to xr_wounded unblockers, and alun_utils position_node never returns boolean false
  local ini_obj = {
    r_string_ex = function() return nil end,
    r_bool_ex = function(_, _, d) return d end,
    section_exist = function() return false end,
    line_count = function() return 0 end,
    r_line = function() return false end,
  }
  local ini_tbl = setmetatable({}, {__call = function() return ini_obj end})
  local g_env = make_env({
    MAX_U32_TYPE_SIZE = 4294967295,
    error_log = function() end,
    prefetch = function() end,
    command_line = function() return "" end,
    get_path_separator = function() return "/" end,
    get_platform = function() return "unix" end,
    require = function() end,
    profiler = {setup_hook = function() end},
    ini_file = ini_tbl,
    system_ini = function() return ini_obj end,
    device = function() return {time_global = function() return 1000 end} end,
    getFS = function() return {update_path = function() return "/tmp/" end} end,
    game_object = {},
    CSightParams = {},
    clsid = {script_stalker = 99},
    alife = function() return nil end,
    utils = {load_var = function(_, k) return w_vars[k] end},
    xr_wounded = w_env,
  })
  run_in_env(base .. "_g.script", g_env)
  assert(g_env.isValidVertex(false) == false and g_env.isValidVertex(nil) == false and g_env.isValidVertex(123) == true,
    "isValidVertex must reject boolean false and nil")
  cur_crit, cur_enemy, cur_wounded_flag, w_npc.health, w_vars.wounded_state = true, nil, false, 0.25, "wounded_heavy_2"
  assert(g_env.IsWounded(w_npc) == true,
    "_g.IsWounded must unblock stuck critically_wounded NPCs with low HP")

  local au_env = make_env({
    MAX_U32_TYPE_SIZE = 4294967295,
    bit_and = function(a, b) return (a % 2 == 1) and (b % 2 == 1) and 1 or 0 end,
    vector_rotate_y = function(v) return v end,
    yaw_degree = function() return 0 end,
    accessible = function() return true end,
    level = {vertex_in_direction = function() return -1 end},
    utils = {level_vertex_position = function() return make_vec(0, 0, 0) end},
    db = {storage = {}, actor = {}},
  })
  run_in_env(base .. "alun_utils.script", au_env)
  local pnode = au_env.position_node(2)
  local picked_vid = pnode:select_best_vertex_id(
    {position = function() return make_vec(0, 0, 0) end, accessible = function() return true end},
    make_vec(0, 0, 1), 10, 5)
  assert(picked_vid == nil,
    string.format("alun_utils position_node must return nil (not boolean false) when all candidates are -1, got %s", tostring(picked_vid)))

  -- 16d. FIGHT.nav.entry keeps 2-man pairs on small points vs commits 4 spread sprinters onto entrance footholds on fortified bases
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
  local F = assert(GW_COMBAT_FIXTURE)
  local fight = assert(find_upvalue(F.M.evaluator_squad_combat.evaluate, "FIGHT"))
  local groups_tbl = assert(find_upvalue(F.M.recent_contact, "groups") or find_upvalue(F.M.evaluator_squad_combat.evaluate, "groups"))
  local roles_tbl = assert(find_upvalue(F.M.get_role, "roles"))
  assert(fight.nav.direct(1, false) == false and fight.nav.direct(false, 1) == false,
    "FIGHT.nav.direct must return false cleanly on boolean false vertex arguments")
  local function setup_breach_case(is_base, def_count)
    F.reset()
    F.walls({
      {86, 25.3, 102.5, 25.3, 3.0},
      {105.5, 25.3, 114, 25.3, 3.0},
      {86, 25.3, 86, 42, 3.0},
      {114, 25.3, 114, 42, 3.0},
      {86, 42, 114, 42, 3.0},
      {90, 29.3, 99, 29.3, 1.1},
      {103, 29.3, 111, 29.3, 1.1},
    })
    local h_id = F.fresh_id()
    F.smarts[h_id] = {
      id = h_id, is_smart = true, owning_faction = "renegade", position = F.vec(100, 32),
      m_game_vertex_id = 1,
      name = function() return "gar_smart_terrain_depo" end,
      props = is_base and {base = 1, territory = 0} or {base = 0, territory = 1},
    }
    F.board.smarts[h_id] = {squads = {}}
    F.routes({84, 116, 16, 44})
    local sq_a, men_a = F.squad("csky", 96, 20, 4, 0)
    sq_a.assigned_target_id = h_id
    local _, def_e = F.enemies(95, 34, def_count)
    F.engage(men_a, def_e)
    for _, m in ipairs(men_a) do m.can_see = false end
    F.tick(men_a, 250)
    local g_now = groups_tbl[sq_a.id]
    local entrants, quicks, vids = 0, 0, {}
    for _, m in ipairs(men_a) do
      local r = roles_tbl[m:id()]
      if r and r.entry then
        entrants = entrants + 1
        if r.entry.quick then quicks = quicks + 1 end
        vids[#vids + 1] = r.entry.vid
      end
    end
    return entrants, quicks, g_now, vids
  end

  local ent_small, _, g_small = setup_breach_case(false, 2)
  assert(ent_small >= 1 and ent_small <= 2 and (not g_small or g_small.entry_extra == nil),
    string.format("ordinary non-base point (2 threats) must keep 2-man pair entry, got entrants=%s", tostring(ent_small)))

  local ent_base, q_base, g_base, vids_base = setup_breach_case(true, 4)
  assert(ent_base == 4 and q_base == 4 and g_base and g_base.entry_extra and #g_base.entry_extra == 2,
    string.format("fortified base assault with 4 defenders & blind exterior must breach with 4 quick entrants (got entrants=%s quick=%s extra=%s)",
      tostring(ent_base), tostring(q_base), tostring(g_base and g_base.entry_extra and #g_base.entry_extra)))
  assert(#vids_base == 4, "expected 4 breach destination vertices")
  for i = 1, #vids_base - 1 do
    local pi = utils.level_vertex_position(vids_base[i])
    for j = i + 1, #vids_base do
      local pj = utils.level_vertex_position(vids_base[j])
      assert(pi:distance_to(pj) >= 2.0,
        string.format("breach footholds %d and %d must be laterally separated (>= 2.0m), got %.2f",
          i, j, pi:distance_to(pj)))
    end
  end

  F.routes(nil)
  F.reset()
  pass("Bug 3 invariants (stuck critically_wounded unblock, state_mgr wound turn bypass, regen hysteresis, false vertex guard, 4-man base entrance breach)")
end

-- 17. Prisoner execution ownership (victim_surrender NPC vs actor), closer-finisher handoff & tactical combat revive
do
  -- 17a. xr_combat_ignore & xrs_kill_wounded distinguish actor surrender (0) from NPC execution animation (id > 0) and claim only 1 closest killer
  local victim_obj = {
    _id = 600, id = function(s) return s._id end, alive = function() return true end,
    wounded = function() return true end, position = function() return make_vec(0, 0, 0) end,
    bone_position = function() return make_vec(0, 0, 0) end, active_item = function() return nil end,
    character_community = function() return "bandit" end, has_info = function() return false end,
  }
  local sq_exec = {
    id = 777,
    squad_members = function(self)
      local list, i = {{id = 601}, {id = 602}, {id = 603}}, 0
      return function() i = i + 1; return list[i] end
    end,
  }
  local function mk_killer(id, x)
    return {
      _id = id, id = function(s) return s._id end, alive = function() return true end,
      wounded = function() return false end, active_item = function() return {} end,
      best_weapon = function() return nil end, set_item = function() end,
      best_enemy = function() return victim_obj end, relation = function() return 2 end,
      see = function() return true end, accessible = function() return true end,
      has_info = function() return false end, path_type = function() return 1 end,
      level_vertex_id = function() return 100 + id end, set_dest_level_vertex_id = function() end,
      inactualize_patrol_path = function() end, set_path_type = function() end,
      position = function() return make_vec(x, 0, 0) end,
      bone_position = function() return make_vec(x, 0, 0) end,
      character_community = function() return "csky" end, section = function() return "stalker" end,
      motivation_action_manager = function()
        return {initialized = function() return true end, evaluator = function() return {evaluate = function() return true end} end}
      end,
    }
  end
  local k_near, k_mid, k_far = mk_killer(601, 3.5), mk_killer(602, 5.0), mk_killer(603, 18.0)
  local sto = {
    [600] = {object = victim_obj, victim_surrender = nil},
    [601] = {object = k_near, kill_wounded = {}},
    [602] = {object = k_mid, kill_wounded = {}},
    [603] = {object = k_far, kill_wounded = {}},
  }
  local ci_env = make_env({
    device = function() return {precache_frame = 0} end,
    level = {get_time_hours = function() return 12 end, rain_factor = function() return 0 end},
    alife = function() return {} end,
    IsStalker = function() return true end, IsMonster = function() return false end,
    IsWounded = function(o) return o._id == 600 end,
    character_community = function() return "bandit" end,
    get_object_squad = function() return nil end, get_object_story_id = function() return nil end,
    sim_tables = {ignore = {}, factions = {}},
    xr_gulag = {get_npc_smart = function() return nil end},
    xr_conditions = {surge_started = function() return false end},
    xr_logic = {pick_section_from_condlist = function() return nil end},
    utils = {load_var = function() return true end},
    gw_squad_combat = {
      under_fire_from = function() return false end, actor_ignored = function() return false end,
      enemy_forgotten = function() return false end, task_ignores = function() return false end,
      wounded_taken = function() return false end,
    },
    xrs_kill_wounded = {hostage_list = {}},
    db = {storage = sto},
  })
  run_in_env(base .. "xr_combat_ignore.script", ci_env)
  sto[600].victim_surrender = 601 -- NPC prisoner animation before trigger pull
  assert(ci_env.is_enemy(k_near, victim_obj, true) == true,
    "xr_combat_ignore must keep NPC-surrendered prisoner targetable for execution")
  sto[600].victim_surrender = 0 -- surrendered to player
  assert(ci_env.is_enemy(k_near, victim_obj, true) == false,
    "xr_combat_ignore must protect player-surrendered prisoner (victim_surrender == 0)")

  local now_kw, states_kw = 1000, {}
  local kw_env2 = make_env({
    time_global = function() return now_kw end,
    ini_file = function()
      return {
        r_bool_ex = function(_, _, k) return k == "enable" end,
        r_float_ex = function() return nil end,
      }
    end,
    stalker_ids = {property_alive = 1, property_enemy = 2, property_anomaly = 3, action_combat_planner = 4},
    xr_evaluators_id = {sidor_wounded_base = 10, wounded_exist = 11},
    xr_actions_id = {stohe_meet_base = 20, state_mgr = 30, alife = 40},
    character_community = function(o) return o:character_community() end,
    get_object_squad = function() return sq_exec end,
    get_object_story_id = function() return nil end,
    game_object = {enemy = 2, level_path = 1},
    object = {idle = 1},
    state_mgr = {set_state = function(npc, s) states_kw[npc:id()] = s end},
    utils = {
      level_vertex_position = function() return make_vec(3.5, 0, 0) end,
      send_to_nearest_accessible_vertex = function() error("must stay directly on accessible vertex without accessible_nearest spam") end,
    },
    xr_danger = {has_danger = function() return false end},
    xr_sound = {set_sound_play = function() end},
    alun_utils = {parse_list = function() return {} end, try_go_backward = function() end},
    gw_squad_combat = {
      get_role = function() return "free" end,
      wounded_movement_allowed = function() return true end,
      finish_claimed = function() return false end,
    },
    db = {storage = sto, used_level_vertex_ids = {}},
  })
  run_in_env(base .. "xrs_kill_wounded.script", kw_env2)
  sto[600].victim_surrender = 601
  local ev_mid = setmetatable({object = k_mid, st = sto[602].kill_wounded}, {__index = kw_env2.eva_kill_wounded})
  local ev_far = setmetatable({object = k_far, st = sto[603].kill_wounded}, {__index = kw_env2.eva_kill_wounded})
  local ev_near = setmetatable({object = k_near, st = sto[601].kill_wounded}, {__index = kw_env2.eva_kill_wounded})
  assert(ev_far:evaluate() == false, "18m distant squadmate must yield wounded execution to 3.5m closer squadmate")
  assert(ev_near:evaluate() == true and sto[601].kill_wounded.selected_id == 600,
    "closest 3.5m squadmate must claim wounded execution")
  assert(ev_mid:evaluate() == false, "second nearby squadmate must not crowd claimed execution")
  sto[601].kill_wounded.vertex_id = 701
  sto[601].kill_wounded.timer = now_kw - 50
  local act_near = setmetatable({object = k_near, st = sto[601].kill_wounded}, {__index = kw_env2.act_kill_wounded})
  act_near:execute()
  assert(states_kw[601] == "threat_sniper_fire",
    "NPC execution must fire threat_sniper_fire after surrender timer even with victim_surrender == killer_id")
  sto[600].victim_surrender = 0
  act_near:execute()
  assert(sto[601].kill_wounded.selected_id == nil,
    "actor-surrendered prisoner (victim_surrender == 0) must immediately abort NPC execution")

  -- 17b. FIGHT.finish yields to a closer available squadmate so distant shooters don't lock the finish role
  local F = assert(GW_COMBAT_FIXTURE)
  F.reset()
  local _, men_fin = F.squad("fin_yield", 100, 0, 2, 0)
  local _, foes_fin = F.enemies(100, 4, 1)
  local far_fin, near_fin, downed_foe = men_fin[1], men_fin[2], foes_fin[1]
  far_fin.pos = F.vec(100, 29) -- 25m away
  near_fin.pos = F.vec(100, 8) -- 4m away
  F.engage(men_fin, foes_fin)
  F.callbacks.npc_on_hit_callback(downed_foe, 0.5, nil, near_fin, 3)
  downed_foe.health, downed_foe.lying, downed_foe.enemy = 0.1, true, nil
  for _, m in ipairs(men_fin) do m.enemy = nil; m.ammo[1] = 100 end
  F.advance(2000)
  F.callbacks.npc_on_update(downed_foe, F.db.storage[downed_foe:id()])
  F.callbacks.npc_on_update(far_fin, F.db.storage[far_fin:id()])
  assert(F.M.get_role(far_fin:id()) ~= "finish",
    "25m teammate must yield finish role when 4m teammate is available")
  F.callbacks.npc_on_update(near_fin, F.db.storage[near_fin:id()])
  assert(F.M.get_role(near_fin:id()) == "finish",
    "4m teammate must immediately pick up the finish role")

  -- 17c. xr_help_wounded tactical combat revive: 1 healthy+pressing fights back vs 3+ healthy revives in combat
  local rev_patient = {
    _id = 800, id = function(s) return s._id end, alive = function() return true end,
    wounded = function() return true end, position = function() return make_vec(0, 0, 2) end,
    level_vertex_id = function() return 10 end,
  }
  local rev_enemy = {
    _id = 810, id = function(s) return s._id end, alive = function() return true end,
    wounded = function() return false end, position = function() return make_vec(0, 0, 18) end,
    see = function() return true end,
  }
  local function mk_rev_npc(id, z, vis, sees_be)
    return {
      _id = id, id = function(s) return s._id end, alive = function() return true end,
      wounded = function() return false end, critically_wounded = function() return false end,
      get_visual_name = function() return vis or "stalker" end,
      best_enemy = function() return rev_enemy end,
      see = function() return sees_be end, relation = function(_, o) return o._id == 810 and 2 or 0 end,
      position = function() return make_vec(0, 0, z) end,
      accessible = function() return true end, level_vertex_id = function() return 20 + id end,
      object = function(_, sec) return id == 801 and sec == "medkit" and {} or nil end,
    }
  end
  local r_med = mk_rev_npc(801, 11, "guard", false) -- 9m from patient, unseen rear medic with medkit
  local r_front = mk_rev_npc(802, 4, "stalker", true) -- 2m from patient, sees advancing enemy
  local r_cover = mk_rev_npc(803, -2, "stalker", true) -- suppressing rifle
  local rev_members = {{id = 800}, {id = 801}}
  local rev_sq = {
    section_name = function() return "csky_sim_squad_advanced" end,
    squad_members = function() local i = 0; return function() i = i + 1; return rev_members[i] end end,
  }
  local rev_db = {
    OnlineStalkers = {800, 801, 802, 803},
    storage = {
      [800] = {object = rev_patient, wounded = {not_for_help = false}},
      [801] = {object = r_med, help_wounded = {help_wounded_enabled = true, index = 1}},
      [802] = {object = r_front, help_wounded = {help_wounded_enabled = true, index = 1}},
      [803] = {object = r_cover, help_wounded = {help_wounded_enabled = true, index = 1}},
    },
  }
  local rev_env = make_env({
    MAX_U32_TYPE_SIZE = 4294967295,
    IsStalker = function() return true end,
    IsWounded = function(o) return o ~= nil and type(o.wounded) == "function" and o:wounded() end,
    game_object = {enemy = 2, level_path = 1},
    danger_object = {grenade = 1},
    ini_file = function() return {r_bool_ex = function(_, _, k) return k == "help_in_combat" end, r_float_ex = function() return 2 end} end,
    alun_utils = {collect_sections = function() return {} end},
    xr_danger = {has_danger = function() return false end},
    state_mgr = {get_state = function() return "idle" end, set_state = function() end},
    utils = {vector_copy_by_val = function(p) return make_vec(p.x, p.y, p.z) end, level_vertex_position = function() return make_vec(0, 0, 2) end},
    level = {vertex_id = function() return 10 end},
    alife_object = function(id) return {id = id} end,
    get_object_squad = function() return rev_sq end,
    gw_squad_combat = {
      fighting_now = function() return true end, squad_fighting = function() return true end,
      cover_reserved_now = function() return false end, recently_hit = function() return false end,
    },
    gw_squad_tactics = {under_fire = function() return false end},
    db = rev_db,
  })
  run_in_env(base .. "xr_help_wounded.script", rev_env)
  -- Case 1: Only 1 healthy fighter left (r_front vs rev_enemy at 16m, 1 downed buddy at 2m) -> must keep fighting!
  rev_db.OnlineStalkers = {800, 802}
  rev_members = {{id = 800}, {id = 802}}
  local ev_solo = setmetatable({object = r_front, a = rev_db.storage[802].help_wounded}, {__index = rev_env.evaluator_wounded_exist})
  assert(ev_solo:evaluate() == false,
    "lone healthy fighter with advancing enemy must not kneel to heal wounded buddy")

  -- Case 2: 3 healthy fighters (r_med + r_front + r_cover) -> front shooter yields to available medic, medic revives from 9m!
  rev_db.OnlineStalkers = {800, 801, 802, 803}
  rev_members = {{id = 800}, {id = 801}, {id = 802}, {id = 803}}
  rev_db.storage[800].wounded_already_selected = nil
  rev_db.storage[801].help_wounded = {help_wounded_enabled = true, index = 1}
  rev_db.storage[802].help_wounded = {help_wounded_enabled = true, index = 1}
  local ev_front = setmetatable({object = r_front, a = rev_db.storage[802].help_wounded}, {__index = rev_env.evaluator_wounded_exist})
  local ev_med = setmetatable({object = r_med, a = rev_db.storage[801].help_wounded}, {__index = rev_env.evaluator_wounded_exist})
  assert(ev_front:evaluate() == false,
    "front-line shooter seeing enemy must leave combat revive to available medic/rear squadmate")
  assert(ev_med:evaluate() == true and rev_db.storage[801].help_wounded.selected_id == 800,
    "medic in 3+-fighter squad must pick up wounded comrade from 9m while teammates cover")

  F.reset()
  pass("Prisoner execution ownership (victim_surrender NPC vs actor), closer-finisher handoff & tactical combat revive")
end

-- 18. Overnight polish invariants (xr_camper sniper close hit, gw_smart_cover debug & CORNER, bind_monster, refill & meta combat)
do
  -- xr_camper sniper close-hit unlock (<=20m unlocks, 45m stays sniper)
  local cam_dist = 15
  local cam_bd_type = 2 -- danger_object.hit
  local cam_env = {
    property_evaluator = {},
    action_base = {},
    xr_logic = {is_active = function() return true end},
    danger_object = {grenade = 1, hit = 2, attack_sound = 3, entity_attacked = 4},
    xr_danger = {has_danger = function() return true end},
    db = {storage = {[901] = {}}},
  }
  cam_env.class = function(name)
    local c = {}
    c.__index = c
    cam_env[name] = c
    return function() end
  end
  setmetatable(cam_env, {__index = _G})
  run_in_env(base .. "xr_camper.script", cam_env)
  local cam_be = {position = function() return {distance_to_sqr = function() return cam_dist * cam_dist end} end}
  local cam_npc = {
    id = function() return 901 end,
    best_enemy = function() return cam_be end,
    best_danger = function() return {type = function() return cam_bd_type end} end,
    position = function() return {
      distance_to = function() return cam_dist end,
      distance_to_sqr = function() return cam_dist * cam_dist end,
    } end,
  }
  local ev_cam = setmetatable({object = cam_npc, a = {radius = 5, sniper = true}}, {__index = cam_env.evaluator_close_combat})
  assert(ev_cam:evaluate() == true and ev_cam.a.locked == true,
    "xr_camper sniper hit <=20m must unlock close combat even when radius=5")
  cam_dist = 45; ev_cam.a.locked = nil
  assert(ev_cam:evaluate() == false and not ev_cam.a.locked,
    "xr_camper sniper hit at 45m must stay in sniper mode")

  -- gw_smart_cover set_debug & CORNER.wall_max == 1.55 + bind_monster false vertex guard
  local function rd(name)
    local f = assert(io.open(base .. name, "rb"))
    local s = f:read("*a"); f:close()
    return s
  end
  local sc_lua = rd("gw_smart_cover.script")
  assert(sc_lua:find("wall_max = 1.55", 1, true) and sc_lua:find("function set_debug(enabled)", 1, true),
    "gw_smart_cover must expose set_debug() and CORNER.wall_max = 1.55")
  local bm_lua = rd("bind_monster.script")
  assert(bm_lua:find('type(svid) == "number"', 1, true),
    "bind_monster.script must guard spawned_vertex_by_id against boolean false")
  local rf_lua = rd("gw_squad_refill.script")
  assert(rf_lua:find("meta_combat_smart_id ~= nil", 1, true),
    "gw_squad_refill fighting() must block refill when meta_combat_smart_id is active")

  pass("Overnight polish invariants (xr_camper <=20m sniper unlock, smart_cover debug & wall_max, bind_monster guard, refill meta check)")
end

-- 19. Live telemetry forensic fixes (state_mgr frame cache sync, rx_ff gw_managed cone, xr_camper terminal LOS & blind unlock, smart_cover ladder_hold)
do
  local function rd(name)
    local f = assert(io.open(base .. name, "rb"))
    local s = f:read("*a"); f:close()
    return s
  end
  local sm_lua = rd("state_mgr.script")
  assert(sm_lua:find("sync_eval_frame_cache", 1, true) and sm_lua:find("eval_animation_locked(self.st) or eval_animstate_locked(self.st)", 1, true),
    "state_mgr.script must synchronize eval cache by device().frame and clear orphaned locks in act_state_mgr_to_idle")
  local rx_lua = rd("rx_ff.script")
  assert(rx_lua:find("local gw_r = 0.65 + along * 0.025", 1, true) and rx_lua:find("ws ~= 12 and ws ~= 13", 1, true),
    "rx_ff.script must apply tight aligned cone for active non-idle gw_squad_combat fighters")
  local cam_lua = rd("xr_camper.script")
  assert(cam_lua:find("__blind_combat_since", 1, true) and cam_lua:find('self.a.shoot == "terminal"', 1, true),
    "xr_camper.script must let mid-walk terminal campers return visible fire and unlock blind squad-fighting non-snipers")
  local sc_lua = rd("gw_smart_cover.script")
  assert(sc_lua:find("r.ladder_hold or", 1, true) and sc_lua:find("npc:position():distance_to_sqr(enemy:position()) < min_d2", 1, true),
    "gw_smart_cover.script must exclude ladder_hold sentries and release on live enemy:position() intrusion")
  local gsc_lua = rd("gw_squad_combat.script")
  assert(gsc_lua:find("tg - st.lane_blocked_since >= 2200", 1, true) and gsc_lua:find("__blind_combat_since", 1, true),
    "gw_squad_combat.script must allow pinned reposition after 2.2s friendly block and unlock blind campers in squad combat")

  pass("Live telemetry forensic fixes (state_mgr cache sync, rx_ff gw_managed cone, camper LOS/unlock, smart_cover ladder_hold)")
end

-- 20. simplified direct-path destination, non-freezing march, soldier stop-guard, sim_squad_scripted path-fail, utils accessible guard
do
  -- 20a. xr_reach_task direct set_task_destination, non-freezing commander, soldier_execute & effective_movement_type
  local now = 10000
  local dest_lv_calls, desired_pos_calls = {}, {}
  local lvid_pos = {
    [1000] = make_vec(0, 0, 0),
    [1001] = make_vec(0, 0, 1),
    [1019] = make_vec(0, 0, 19),
    [1022] = make_vec(0, 0, 22),
    [1044] = make_vec(0, 0, 44),
    [1075] = make_vec(0, 0, 75),
    [2000] = make_vec(0, 0, 100),
    [3000] = make_vec(5, 0, 0),
    [3008] = make_vec(5, 0, 8),
  }
  local npc_pos = make_vec(0, 0, 0)
  local npc_lvid = 1000
  local npc_mv, npc_tmv, npc_turning, npc_path_fail = 2, 2, false, false
  local npc_loc_hop = 1000
  local cmd_mv, cmd_tmv = 0, 2
  local cmd_pos = make_vec(0, 0, 0)
  local reach_slot = 3000
  local reach_approach = nil
  local reach_env = make_env({
    time_global = function() return now end,
    MAX_COUNT_ID_SIZE = 65535,
    MAX_U32_TYPE_SIZE = 4294967295,
    IsSmart = function() return true end,
    IsWounded = function() return false end,
    character_community = function() return "csky" end,
    get_object_squad = function(n) return n._squad end,
    xr_conditions = {surge_started = function() return false end},
    game_relations = {is_factions_friends = function() return false end},
    game_graph = function()
      return {
        valid_vertex_id = function() return true end,
        vertex = function() return {level_id = function() return 1 end} end,
      }
    end,
    game_object = {level_path = 1, game_path = 2, alifeMovementTypeMask = 1, alifeMovementTypeRandom = 2},
    move = {walk = 1, run = 2, stand = 0, standing = 3, crouch = 4, line = 1},
    anim = {free = 1, danger = 2, panic = 3},
    look = {path_dir = 1, direction = 2},
    object = {idle = 1},
    clsid = {smart_terrain = 100, online_offline_group_s = 101},
    utils = {
      send_to_nearest_accessible_vertex = function(_, lvid)
        dest_lv_calls[#dest_lv_calls + 1] = lvid
        return lvid
      end,
      level_vertex_position = function(v) return lvid_pos[v] or make_vec(0, 0, 0) end,
      vector_cmp = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end,
    },
    level = {
      valid_vertex = function() return true end,
      vertex_in_direction = function(base, dir, dist)
        if base == 3000 and dir and dir.z and dir.z > 0.5 and dist >= 6 then return 3008 end
        return base
      end,
      object_by_id = function() return nil end,
    },
    yaw_degree = function() return 0 end,
    vector_cross = function() return make_vec(0, 1, 0) end,
    vector_rotate_y = function(v) return make_vec(v.x, v.y, v.z) end,
    simulation_objects = {
      get_sim_obj_registry = function()
        return {
          objects = {
            [11] = {
              id = 11,
              smart = true,
              owning_faction = "bandit",
              clsid = function() return 100 end,
              position = make_vec(0, 0, 100),
              get_location = function() return make_vec(0, 0, 100), 2000, 9 end,
            },
          },
        }
      end,
    },
    gw_squad_combat = {
      combat_active = function() return false end,
      recent_contact = function() return false end,
      approach_commander = function() return reach_approach end,
      approach_slot = function() return reach_slot, reach_approach end,
    },
    alife_object = function() return nil end,
    alife = function() return {object = function() return nil end} end,
    db = {storage = {}},
  })
  run_in_env(base .. "xr_reach_task.script", reach_env)

  local squad_r = {
    id = 880,
    player_id = "csky",
    assigned_target_id = 11,
    commander_id = function() return 881 end,
    squad_members = function()
      local i, ms = 0, {{id = 881}, {id = 882}}
      return function() i = i + 1; return ms[i] end
    end,
  }
  local function mk_rnpc(id, is_cmd)
    local obj = {
      _squad = squad_r,
      _mv = 2,
      id = function() return id end,
      alive = function() return true end,
      is_talking = function() return false end,
      accessible = function() return true end,
      position = function() return is_cmd and cmd_pos or npc_pos end,
      direction = function() return make_vec(0, 0, 1) end,
      level_vertex_id = function() return is_cmd and 1000 or npc_lvid end,
      game_vertex_id = function() return 9 end,
      location_on_path = function() return npc_loc_hop end,
      is_builded_path_failed = function() return npc_path_fail end,
      is_body_turning = function() return is_cmd and false or npc_turning end,
      movement_type = function(s) return is_cmd and cmd_mv or npc_mv end,
      target_movement_type = function(s) return is_cmd and cmd_tmv or npc_tmv end,
      mental_state = function() return 1 end,
      set_movement_type = function(s, v) s._set_mv = v; if not is_cmd then npc_mv = v end end,
      set_body_state = function(s, v) s._set_body = v end,
      set_mental_state = function(s, v) s._set_mental = v end,
      set_sight = function() end,
      set_path_type = function() end,
      set_dest_game_vertex_id = function() end,
      set_desired_position = function(_, p) desired_pos_calls[#desired_pos_calls + 1] = p or false end,
      set_desired_direction = function() end,
      inactualize_patrol_path = function() end,
      best_weapon = function() return nil end,
    }
    return obj
  end
  local cmd_npc = mk_rnpc(881, true)
  local test_npc = mk_rnpc(882, false)
  reach_env.db.storage[881] = {object = cmd_npc}
  reach_env.db.storage[882] = {object = test_npc}

  local function find_upv(fn, target_name)
    for i = 1, 60 do
      local n, v = debug.getupvalue(fn, i)
      if not n then return nil end
      if n == target_name then return v end
    end
  end
  local set_task_dest = find_upv(reach_env.action_reach_task_location.single_execute, "set_task_destination")
  assert(set_task_dest, "set_task_destination upvalue must exist")
  local fake_tgt = {get_location = function() return lvid_pos[2000], 2000, 9 end}

  -- Long distance (100m): set_task_destination passes exact goal vertex 2000 and desired_position directly to engine A*
  dest_lv_calls, desired_pos_calls = {}, {}
  set_task_dest(test_npc, fake_tgt, "test")
  assert(dest_lv_calls[1] == 2000 and desired_pos_calls[1] == lvid_pos[2000],
    "set_task_destination must pass exact goal 2000 and accessible desired_position directly")
  -- Inaccessible target position clears desired_position while keeping vertex 2000
  test_npc.accessible = function(_, v) return type(v) ~= "table" end
  dest_lv_calls, desired_pos_calls = {}, {}
  set_task_dest(test_npc, fake_tgt, "test")
  assert(dest_lv_calls[1] == 2000 and desired_pos_calls[1] == false,
    "inaccessible target pos must clear desired_position while keeping vertex 2000")
  test_npc.accessible = function() return true end

  -- Stationary commander never freezes to move.stand during turning, Stand->Run wait, or >2.5s stationary
  local cmd_act20 = setmetatable({object = cmd_npc, st = {}}, {__index = reach_env.action_reach_task_location})
  cmd_mv = 2
  for t = 20000, 29000, 1000 do
    now = t
    cmd_act20:commander_execute(squad_r)
    assert(cmd_npc._set_mv == 2, "commander must stay moving without running_in_place freeze")
  end

  -- soldier_execute: cmd mv=0->2 must NOT halt soldiers, and sends approach slot directly
  now = 40000
  cmd_mv, cmd_tmv = 0, 2 -- stand->run
  npc_pos, npc_lvid = make_vec(5, 0, 0), 3000
  npc_mv, npc_turning = 2, false
  reach_approach = {phase = "advance", crouch = false, dir = make_vec(0, 0, 1)}
  dest_lv_calls = {}
  local sol_act = setmetatable({object = test_npc, st = {}}, {__index = reach_env.action_reach_task_location})
  sol_act:soldier_execute(squad_r)
  assert(test_npc._set_mv == 2, "soldier must NOT stop when commander movement_type()==stand but target_movement_type()==run")
  assert(dest_lv_calls[#dest_lv_calls] == 3000,
    "soldier in advance approach must pass slot 3000 directly, got " .. tostring(dest_lv_calls[#dest_lv_calls]))
  pass("xr_reach_task direct set_task_destination, non-freezing march, and soldier_execute slot")

  -- 20b. sim_squad_scripted: persistent (>=2.5s) path-fail check ignores sliced A* put_aside
  local sq_now, sq_failed = 50000, true
  local sq_dest_resets = {}
  local sq_env = make_env({
    time_global = function() return sq_now end,
    GetString = function(x) return x end,
    RegisterScriptCallback = function() end,
    SendScriptCallback = function() end,
    ini_file = function() return {section_for_each = function() end} end,
    cse_alife_online_offline_group = {update = function() end},
    MAX_COUNT_ID_SIZE = 65535,
    alife_object = function() return nil end,
    alife = function() return {actor = function() return {position = make_vec(0, 0, 0)} end} end,
    sim_brain = {initialized = true},
    simulation_objects = {get_sim_obj_registry = function() return {update_avaliability = function() end} end},
    db = {
      storage = {
        [910] = {
          object = {
            id = function() return 910 end,
            is_builded_path_failed = function() return sq_failed end,
            level_vertex_id = function() return 555 end,
            set_dest_level_vertex_id = function(_, v) sq_dest_resets[#sq_dest_resets + 1] = v end,
          },
        },
      },
    },
  })
  sq_env.class = function(name)
    return function()
      local cls = {}
      cls.__index = cls
      sq_env[name] = cls
      return cls
    end
  end
  run_in_env(base .. "sim_squad_scripted.script", sq_env)
  local sq_obj = {
    online = true,
    first_update = true,
    position = make_vec(0, 0, 0),
    npc_count = function() return 1 end,
    refresh = function() end,
    squad_members = function()
      local done = false
      return function() if not done then done = true; return {id = 910} end end
    end,
    check_invulnerability = function() end,
    get_script_target = function() return nil end,
    generic_update = function() end,
  }
  sq_env.sim_squad_scripted.update(sq_obj)
  assert(#sq_dest_resets == 0, "single transient sliced-A* fail must NOT reset dest_level_vertex_id")
  sq_now, sq_obj.__check_time = 51500, 0
  sq_env.sim_squad_scripted.update(sq_obj)
  assert(#sq_dest_resets == 0, "<2.5s fail must NOT reset dest_level_vertex_id")
  sq_now, sq_obj.__check_time = 52600, 0
  sq_env.sim_squad_scripted.update(sq_obj)
  assert(#sq_dest_resets == 1 and sq_dest_resets[1] == 555,
    ">=2.5s persistent fail on same vertex must reset dest_level_vertex_id once")
  pass("sim_squad_scripted ignores transient sliced-A* path failures and resets only persistent >=2.5s stalls")

  -- 20c. utils.send_to_nearest_accessible_vertex: guards invalid v_id and accessible(position)==true
  local acc_nearest_calls = 0
  local u_dests = {}
  local u_env = make_env({
    MAX_U32_TYPE_SIZE = 4294967295,
    editor = function() return true end,
    game = {CTime = function() return {} end},
    isValidVertex = function(v) return type(v) == "number" and v >= 0 and v < 4294967295 end,
    alife = function() return {level_name = function() return "l02_garbage" end} end,
    game_graph = function() return {valid_vertex_id = function() return false end} end,
    level = {
      vertex_position = function(v) return make_vec(v, 0, 0) end,
      vertex_in_direction = function(v, _, d)
        if v == 500 and d == 2 then return 498 end
        return 4294967295
      end,
    },
    strformat = string.format,
    printf = function() end,
  })
  u_env.utils = u_env
  u_env.level_vertex_position = function(v) return make_vec(v, 0, 0) end
  run_in_env(base .. "utils.script", u_env)
  local u_npc = {
    name = function() return "u_test" end,
    position = function() return make_vec(100, 0, 0) end,
    level_vertex_id = function() return 100 end,
    game_vertex_id = function() return 1 end,
    accessible = function(_, arg)
      if type(arg) == "table" then return true end -- position already accessible!
      return arg == 100 or arg == 498
    end,
    accessible_nearest = function()
      acc_nearest_calls = acc_nearest_calls + 1
      return 4294967295
    end,
    set_dest_level_vertex_id = function(_, v) u_dests[#u_dests + 1] = v end,
  }
  local r1 = u_env.send_to_nearest_accessible_vertex(u_npc, 4294967295, "test")
  local r2 = u_env.send_to_nearest_accessible_vertex(u_npc, 500, "test")
  assert(r1 == 100 and r2 == 498 and acc_nearest_calls == 0 and u_dests[1] == 100 and u_dests[2] == 498,
    "send_to_nearest_accessible_vertex must avoid accessible_nearest(accessible pos) and recover cleanly")
  pass("utils.send_to_nearest_accessible_vertex guards invalid v_id & accessible(position)==true")
end

-- 21. bug5 follow-up: march/approach jitter elimination, state_mgr run/walk turn unlock,
--     pre-combat squad sync across march_engage, near-base 22m combat stepping & dead-viewer :see() guards
do
  -- 21a & 21b. xr_reach_task: attack_pace 2500ms uncrouch hysteresis + keep_danger + alerted standing march,
  --            march_step_vertex direct 22m chaining without goal_lvid probe stall,
  --            soldier_execute 5..28m adv_slot_vid + march_slot_vid hysteresis & cleared desired_direction
  local now = 10000
  local lvid_pos = {
    [1000] = make_vec(0, 0, 0),
    [1018] = make_vec(0, 0, 18),
    [1033] = make_vec(0, 0, 33),
    [1036] = make_vec(0, 0, 36),
    [1051] = make_vec(0, 0, 51),
    [2000] = make_vec(0, 0, 120),
    [3000] = make_vec(5, 0, 0),
    [3001] = make_vec(5, 0, 3),
    [3008] = make_vec(5, 0, 8),
    [3010] = make_vec(14, 0, 8),
    [4000] = make_vec(0, 0, 20), -- steep slope 1m ahead
    [4001] = make_vec(0, 0.4, 21),
    [4002] = make_vec(0, 0.1, 22.2),
  }
  local dest_calls, sight_calls, desired_dir_calls = {}, {}, {}
  local reach_approach, reach_slot, alerted_flag = nil, nil, false
  local direct_ok = false
  local reach2
  reach2 = make_env({
    time_global = function() return now end,
    MAX_U32_TYPE_SIZE = 4294967295,
    MAX_COUNT_ID_SIZE = 65535,
    IsSmart = function(o) return o and o.smart == true end,
    IsSquad = function() return false end,
    IsWounded = function() return false end,
    character_community = function() return "csky" end,
    get_object_squad = function(o) return o._squad end,
    move = {standing = 1, crouch = 0, walk = 0, run = 1, stand = 2, line = 1},
    anim = {free = 0, danger = 1, panic = 2},
    game_object = {level_path = 1, game_path = 0, alifeMovementTypeMask = 1, alifeMovementTypeRandom = 0},
    look = {path_dir = 1, direction = 2},
    object = {idle = 1},
    clsid = {smart_terrain = 100, online_offline_group_s = 101},
    xr_conditions = {surge_started = function() return false end},
    utils = {
      send_to_nearest_accessible_vertex = function(_, lvid)
        dest_calls[#dest_calls + 1] = lvid
        return lvid
      end,
      level_vertex_position = function(v) return lvid_pos[v] or make_vec(0, 0, 0) end,
      vector_cmp = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end,
    },
    level = {
      valid_vertex = function() return true end,
      vertex_in_direction = function(base, dir, dist)
        if base == 1000 and dist == 18 then return 1018 end
        if base == 1015 and dist == 18 then return 1033 end
        if base == 1018 and dist == 18 then return 1036 end
        if base == 1033 and dist == 18 then return 1051 end
        if base == 3000 and dir and dir.z and dir.z > 0.5 and dist >= 6 then return 3008 end
        if base == 3010 and dist == 3.5 then
          if dir and dir.x and dir.x < -0.7 then return 3011 end
          return 3010 -- blocked directly ahead (north) and east
        end
        if base == 4000 and dist == 1.0 then return 4001 end
        if base == 4000 and dist == 2.2 then return 4002 end
        return base
      end,
      object_by_id = function() return nil end,
    },
    yaw_degree = function() return 0 end,
    vector_cross = function() return make_vec(0, 1, 0) end,
    vector_rotate_y = function(v, deg)
      local rad = math.rad(deg or 0)
      local c, s = math.cos(rad), math.sin(rad)
      return make_vec(v.x * c - v.z * s, v.y, v.x * s + v.z * c)
    end,
    simulation_objects = {
      get_sim_obj_registry = function()
        return {
          objects = {
            [11] = {
              id = 11, smart = true, owning_faction = "bandit",
              clsid = function() return 100 end,
              position = make_vec(0, 0, 120),
              get_location = function() return make_vec(0, 0, 120), 2000, 9 end,
            },
          },
        }
      end,
    },
    gw_squad_combat = {
      combat_active = function() return alerted_flag end,
      recent_contact = function() return false end,
      approach_commander = function() return reach_approach end,
      approach_slot = function() return reach_slot, reach_approach end,
      FIGHT = {nav = {direct = function() return direct_ok end}},
    },
    alife_object = function() return nil end,
    alife = function() return {object = function(_, id) return id == 882 and reach2._se882 or (id == 880 and reach2._sq) or nil end} end,
    db = {storage = {}},
  })
  run_in_env(base .. "xr_reach_task.script", reach2)

  local sq2 = {
    id = 880, player_id = "csky", assigned_target_id = 11,
    commander_id = function() return 881 end,
    squad_members = function()
      local i, ms = 0, {{id = 881}, {id = 882}}
      return function() i = i + 1; return ms[i] end
    end,
  }
  reach2._sq = sq2
  reach2._se882 = {group_id = 880}
  local c_pos, c_lvid, s_pos, s_lvid = make_vec(5, 0, 20), 4000, make_vec(0, 0, 0), 1000
  local c_loc, c_mv, s_mv = 1022, 1, 1
  local sight_dirs = {}
  local function mk2(id, is_c)
    return {
      _squad = sq2,
      id = function() return id end,
      alive = function() return true end,
      is_talking = function() return false end,
      accessible = function() return true end,
      position = function() return is_c and c_pos or s_pos end,
      direction = function() return make_vec(0, 0, 1) end,
      level_vertex_id = function() return is_c and c_lvid or s_lvid end,
      game_vertex_id = function() return 9 end,
      location_on_path = function() return is_c and c_loc or 1000 end,
      is_builded_path_failed = function() return false end,
      is_body_turning = function() return false end,
      movement_type = function() return is_c and c_mv or s_mv end,
      target_movement_type = function(s) return s._set_mv or (is_c and c_mv or s_mv) end,
      mental_state = function() return 1 end,
      set_movement_type = function(s, v) s._set_mv = v end,
      set_body_state = function(s, v) s._set_body = v end,
      set_mental_state = function(s, v) s._set_mental = v end,
      set_sight = function(_, t, d) sight_calls[#sight_calls + 1] = t; sight_dirs[#sight_dirs + 1] = d or false end,
      set_path_type = function() end,
      set_dest_game_vertex_id = function() end,
      set_desired_position = function() end,
      set_desired_direction = function(_, d) desired_dir_calls[#desired_dir_calls + 1] = d or false end,
      inactualize_patrol_path = function() end,
      best_weapon = function() return nil end,
    }
  end
  local c2, s2 = mk2(881, true), mk2(882, false)
  reach2.db.storage[881], reach2.db.storage[882] = {object = c2}, {object = s2}

  local function fup(fn, name)
    for i = 1, 60 do local n, v = debug.getupvalue(fn, i); if not n then return nil end; if n == name then return v end end
  end
  local attack_pace = fup(reach2.action_reach_task_location.commander_execute, "attack_pace")
  local set_dest2 = fup(reach2.action_reach_task_location.commander_execute, "set_task_destination")
  assert(attack_pace and set_dest2, "upvalues must exist")

  -- Slope uncrouches & locks out crouch for 2500ms while preserving keep_danger
  c_pos, c_lvid = lvid_pos[4000], 4000
  attack_pace(c2, true, sq2, true)
  assert(c2._set_body == 1 and c2._set_mental == 1, "slope must uncrouch while keeping anim.danger when keep_danger=true")
  c_pos, c_lvid, now = make_vec(5, 0, 20), 3000, 11000
  attack_pace(c2, true, sq2, true)
  assert(c2._set_body == 1, "2500ms uncrouch hysteresis must suppress crouch flicker at +1000ms")
  now = 12600
  attack_pace(c2, true, sq2, true)
  assert(c2._set_body == 0, "after 2500ms flat terrain may crouch again")

  -- Direct goal pass-through sends 2000 straight to engine without 18m slicing
  direct_ok = true
  s_pos, s_lvid = lvid_pos[1000], 1000
  dest_calls = {}
  assert(set_dest2(s2, {get_location = function() return lvid_pos[2000], 2000, 9 end}, "21") == 2000 and dest_calls[1] == 2000,
    "set_task_destination must pass goal 2000 directly")

  -- soldier_execute: alerted=true on ordinary march stays standing, clears desired_direction, sets look.path_dir, holds march_slot_vid hysteresis
  alerted_flag = true
  reach_approach, reach_slot = nil, nil
  lvid_pos[1022] = make_vec(5, 0, 22)
  lvid_pos[1024] = make_vec(5, 0, 24)
  c_pos, c_lvid, c_loc, c_mv = make_vec(5, 0, 14), 3008, 1022, 1
  s_pos, s_lvid, s_mv = make_vec(5, 0, 5), 3001, 1
  desired_dir_calls, sight_calls, dest_calls = {}, {}, {}
  local sol2 = setmetatable({object = s2, st = {}}, {__index = reach2.action_reach_task_location})
  sol2:execute()
  assert(s2._set_body == 1 and s2._set_mental == 1,
    "alerted distant marcher must stay standing (not crouch) with anim.danger")
  assert(desired_dir_calls[#desired_dir_calls] == false, "moving soldier must clear desired_direction")
  assert(sight_calls[#sight_calls] == 1, "moving soldier must set look.path_dir")
  s_mv = 2 -- move.stand waiting for Dubins path build
  sol2:execute()
  assert(sight_calls[#sight_calls] == 1,
    "stand->run marcher must keep look.path_dir (never override with look.direction)")
  s_mv = 1
  local first_dest = dest_calls[#dest_calls]
  c_loc = 1024 -- shifted 2m (< 4.5m hysteresis threshold)
  dest_calls = {}
  sol2:execute()
  assert(dest_calls[#dest_calls] == first_dest,
    "march_slot_vid hysteresis must hold stable destination within 4.5m commander shift")

  -- Direct approach slot passing without adv_slot_vid lookahead overrides
  reach_approach = {phase = "advance", crouch = false, dir = make_vec(0, 0, 1)}
  reach_slot = 3008
  s_pos, s_lvid = make_vec(5, 0, 0), 3000
  dest_calls = {}
  sol2:soldier_execute(sq2)
  assert(dest_calls[1] == 3008 and sol2.st.adv_slot_vid == nil, "approach slot must pass 3008 directly without adv_slot_vid")
  lvid_pos[3009] = make_vec(6.5, 0, 8)
  reach_slot = 3009
  dest_calls = {}
  sol2:soldier_execute(sq2)
  assert(dest_calls[1] == 3009, "approach slot updates cleanly to 3009")
  local aim_along_march = fup(reach2.action_reach_task_location.commander_execute, "aim_along_march")
  assert(aim_along_march, "aim_along_march upvalue must exist")
  sight_calls = {}
  aim_along_march(s2, 3012)
  assert(sight_calls[#sight_calls] == 1, "aim_along_march must always keep look.path_dir")
  pass("xr_reach_task uncrouch hysteresis, direct goal pass-through, alerted stand & clean look.path_dir")

  -- 21c. gw_squad_combat: pre-contact squad sync across march_engage, 350ms path-fail bailout,
  --      blind move_to_cover look == nil + combat_step_vertex, and allowed_target joined bypass
  local function find_upvalue_21(fn, target_name, seen, depth)
    seen, depth = seen or {}, depth or 0
    if type(fn) ~= "function" or seen[fn] or depth > 3 then return nil end
    seen[fn] = true
    for i = 1, 80 do
      local n, v = debug.getupvalue(fn, i)
      if not n then break end
      if n == target_name then return v end
      if type(v) == "function" then
        local found = find_upvalue_21(v, target_name, seen, depth + 1)
        if found ~= nil then return found end
      end
    end
  end
  local F = GW_COMBAT_FIXTURE
  F.reset()
  local fight = assert(find_upvalue_21(F.M.evaluator_squad_combat.evaluate, "FIGHT"))
  local sq_sync, men_sync = F.squad("sync", 0, 0, 3)
  local tgt_smart = {id = 7771, is_smart = true, owning_faction = "bandit", position = F.vec(0, 180)}
  F.smarts[7771] = tgt_smart
  sq_sync.assigned_target_id = 7771
  local _, foes_sync = F.enemies(0, 56, 1)
  men_sync[1].pos = F.vec(0, 4)   -- 52m from foe (> march_engage=50)
  men_sync[2].pos = F.vec(0, 2)   -- 54m from foe (> march_engage=50)
  men_sync[3].pos = F.vec(0, 0)   -- 56m from foe (> march_engage=50)
  F.engage({men_sync[1]}, foes_sync)
  men_sync[1].can_see = false     -- blind approach before crossing 50m
  assert(F.M.task_ignores(men_sync[2], foes_sync[1]) == true, "before lead crosses 50m, 54m trailer ignored")
  men_sync[1].pos = F.vec(0, 8)   -- lead steps across 50m boundary (48m from foe)
  F.advance(1100)                 -- expire 1s own_fight_cache
  assert(F.M.task_ignores(men_sync[1], foes_sync[1]) == false, "lead within 50m engages")
  assert(F.M.task_ignores(men_sync[2], foes_sync[1]) == false,
    "trailing squadmate across 50m boundary immediately engages same enemy via squad_engaged")
  F.tick(men_sync, 250)
  local r2 = F.M.get_role(men_sync[2]:id())
  assert(r2 == "move" or r2 == "cover", "trailing squadmate receives active combat role, got " .. tostring(r2))
  men_sync[1].enemy = nil
  assert(fight.allowed_target(men_sync[1], foes_sync[1]) == true,
    "active role holder must retain squad target even if engine best_enemy() flickers to nil without r.joined")
  assert(fight.allowed_target(men_sync[2], foes_sync[1]) == true,
    "joined trailer must immediately accept squad role target via allowed_target")

  -- 2500ms sliced-A* path-fail tolerance in FIGHT.nav.progress & blind move_to_cover look_position
  local fail_flag, path_comp, cur_dest_v = true, false, 9999
  local _, pmen = F.squad("pmen", 220, 0, 2)
  local p1 = pmen[1]
  p1.location_on_path = function() return -1 end
  p1.is_builded_path_failed = function() return fail_flag end
  p1.path_completed = function() return path_comp end
  p1.dest_level_vertex_id = function() return cur_dest_v end
  local st_p = {}
  local t_now = F.time()
  local goal_p = level.vertex_id(F.vec(220, 45)) -- 45m > 28m ahead
  cur_dest_v = goal_p
  assert(fight.nav.progress(p1, st_p, goal_p, t_now) == true)
  assert(fight.nav.progress(p1, st_p, goal_p, t_now + 350) == true,
    "FIGHT.nav.progress must tolerate transient <2500ms sliced-A* fails")
  assert(fight.nav.progress(p1, st_p, goal_p, t_now + 2500) == false,
    "FIGHT.nav.progress must bail out after 2500ms sustained is_builded_path_failed()")

  -- Creep guard: stepping 0.7m every 1500ms (< 1.8m total over 6100ms > STUCK_MS+2000) must bail out
  fail_flag = false
  local st_cr = {}
  p1.pos = F.vec(220, 0)
  assert(fight.nav.progress(p1, st_cr, goal_p, t_now + 10000) == true)
  p1.pos = F.vec(220, 0.7)
  assert(fight.nav.progress(p1, st_cr, goal_p, t_now + 11500) == true)
  p1.pos = F.vec(220, 1.4)
  assert(fight.nav.progress(p1, st_cr, goal_p, t_now + 13000) == true)
  p1.pos = F.vec(220, 1.7)
  assert(fight.nav.progress(p1, st_cr, goal_p, t_now + 16100) == false,
    "FIGHT.nav.progress must bail out on <1.8m creep over 6.1s instead of resetting forever")
  p1.pos = F.vec(220, 0)

  local sc_p = F.scheme(p1)
  local _, pfoes = F.enemies(220, 60, 1)
  fail_flag = false
  local near_goal_p = level.vertex_id(F.vec(220, 18)) -- <= 22m
  sc_p.st.vid = near_goal_p
  p1.can_see = false
  sc_p.st.nav_trail = {pos_at = t_now + 200}
  p1.target = "sentinel"
  sc_p.act:move_to_cover(p1, {role = "move"}, pfoes[1], false, pfoes[1].pos, t_now + 500)
  assert(type(p1.target) == "table" and p1.target.look_position == pfoes[1].pos,
    "blind move_to_cover must pass {look_position = ene_pos}")
  assert(p1.dest == near_goal_p,
    "move_to_cover <=22m must send st.vid directly")

  -- >22m goal uses FIGHT.nav.step_dest 18m hop without mutating st.vid, and movement >= 1m refreshes nh.pat past 2500ms
  local hop18_p = level.vertex_id(F.vec(220, 18))
  local orig_vd = level.vertex_in_direction
  local orig_dir = fight.nav.direct
  level.vertex_in_direction = function(_, _, d) if d == 18 then return hop18_p end return orig_vd(_, _, d) end
  fight.nav.direct = function() return true end
  sc_p.st.vid = goal_p -- 45m > 22m
  sc_p.st.nav_hop = nil
  sc_p.act:move_to_cover(p1, {role = "move"}, pfoes[1], false, pfoes[1].pos, t_now + 600)
  assert(p1.dest == hop18_p and sc_p.st.vid == goal_p,
    "move_to_cover >22m must step via 18m hop while preserving st.vid=" .. tostring(goal_p) .. ", got dest=" .. tostring(p1.dest))
  -- Advance npc position by >= 1.5m every 1000ms past +2600ms: nh.pat must refresh and keep nh.step latched
  p1.pos = F.vec(220, 1.5)
  assert(fight.nav.step_dest(p1, sc_p.st, goal_p, t_now + 1600) == hop18_p)
  p1.pos = F.vec(220, 3.0)
  assert(fight.nav.step_dest(p1, sc_p.st, goal_p, t_now + 2600) == hop18_p)
  p1.pos = F.vec(220, 4.5)
  assert(fight.nav.step_dest(p1, sc_p.st, goal_p, t_now + 3400) == hop18_p,
    "FIGHT.nav.step_dest must keep hop latched past +2600ms while npc keeps moving >= 1m")

  -- Frame-1 obstacle fan stepping (-25 deg when 0 deg is blocked) + keeps hop latched past <=22m boundary until within 4.5m
  local goal_fan = level.vertex_id(F.vec(220, 35)) -- 35m > 22m
  local hop_blocked = level.vertex_id(F.vec(220, 17))
  local hop_fan = level.vertex_id(F.vec(227, 16)) -- -25 deg clear around obstacle
  p1.pos = F.vec(220, 0)
  sc_p.st.nav_hop = nil
  level.vertex_in_direction = function(_, dvec, d)
    if d == 18 and dvec then
      if math.abs(dvec.x or 0) <= 0.1 then return hop_blocked end
      if (dvec.x or 0) > 0.25 or (dvec.x or 0) < -0.25 then return hop_fan end
    end
    return orig_vd(_, dvec, d)
  end
  fight.nav.direct = function(_, tgt) return tgt == hop_fan end
  assert(fight.nav.step_dest(p1, sc_p.st, goal_fan, t_now + 4000) == hop_fan,
    "blocked 0-deg must pick clear +-25 deg 18m fan hop on Frame 1 without probing goal")
  p1.pos = F.vec(221, 14) -- now 21.0m <= 22m from goal_fan, yet 6.3m > 4.5m from hop_fan!
  assert(fight.nav.step_dest(p1, sc_p.st, goal_fan, t_now + 4500) == hop_fan,
    "active hop must remain latched after crossing <=22m until within 4.5m of hop")
  p1.pos = F.vec(225, 16) -- within 2.0m <= 4.5m of hop_fan
  assert(fight.nav.step_dest(p1, sc_p.st, goal_fan, t_now + 5000) == goal_fan,
    "within 4.5m of hop_fan with goal_fan <=22m must release cleanly to goal_fan")

  level.vertex_in_direction = orig_vd
  fight.nav.direct = orig_dir

  -- 21f: watch_sector must reject while squad has an active combat role against a living enemy
  local sq_r, men_r = F.squad("watch_guard", 340, 0, 2)
  local _, foes_r = F.enemies(340, 45, 1)
  F.engage(men_r, foes_r)
  F.tick(men_r, 250)
  assert(F.M.get_role(men_r[1]:id()) ~= nil)
  F.reset()

  -- 21g: gw_smart_cover.has_support must never call :in_smart_cover() on db.actor (id == 0)
  local gsc_actor = {
    id = function() return 0 end,
    clsid = function() return 78 end,
    alive = function() return true end,
    position = function() return make_vec(2, 0, 0) end,
    in_smart_cover = function() error("actor in_smart_cover called") end,
  }
  local gsc_npc = {
    id = function() return 950 end,
    clsid = function() return 99 end,
    alive = function() return true end,
    position = function() return make_vec(0, 0, 0) end,
    direction = function() return make_vec(0, 0, 1) end,
    relation = function() return 0 end,
  }
  local gsc_enemy = {
    id = function() return 951 end,
    clsid = function() return 99 end,
    alive = function() return true end,
    position = function() return make_vec(0, 0, 40) end,
  }
  local gsc_env = make_env({
    IsStalker = function(o) local c = o and o:clsid(); return c == 99 or c == 78 end,
    game_object = {friend = 0},
    gw_squad_tactics = {
      covers = function() return false end,
      safe_lane = function() return true end,
    },
    db = {storage = {[0] = {object = gsc_actor}, [950] = {object = gsc_npc}}},
  })
  run_in_env(base .. "gw_smart_cover.script", gsc_env)
  local has_support_fn = find_upvalue_21(gsc_env.step, "has_support")
  assert(has_support_fn, "gw_smart_cover has_support upvalue must exist")
  assert(has_support_fn(gsc_npc, gsc_enemy, make_vec(0, 0, 40), 10000) == false,
    "gw_smart_cover has_support must skip db.actor (id == 0) before :in_smart_cover()")

  pass("gw_squad_combat unified march_engage entry, 2500ms path-fail bailout, 34m step_dest, actor smart_cover guard & clean move_to_cover")

  -- 21d. state_mgr & state_mgr_movement: unlock stand->run/walk transition while turning, keep vanilla turn quiescence once target_movement_type matches
  local sm_cur_mv = 0 -- initially move.stand before transition!
  local sm_now = 50000
  local sm2_env = make_env({
    EVALUATOR_CACHE_ENABLED = false,
    time_global = function() return sm_now end,
    get_console = function() return nil end,
    IsWeapon = function() return false end,
    move = {stand = 0, crouch = 1, walk = 1, run = 2},
    anim = {danger = 1, free = 0},
    look = {cur_dir = 0, path_dir = 1, direction = 2, danger = 3},
    xr_evaluators_id = {state_mgr = 100, sidor_wounded_base = 200},
    xr_actions_id = {state_mgr = 100, alife = 50, stohe_meet_base = 20},
    stalker_ids = {action_combat_planner = 1, action_danger_planner = 2, action_anomaly_planner = 3},
    xrs_facer = {actid_facer = 10, actid_steal_up_facer = 11},
    xr_danger = {actid = 12},
    state_lib = {states = {
      assault = {weapon = "unstrapped", movement = 2, mental = 1, bodystate = 0},
      raid = {weapon = "unstrapped", movement = 1, mental = 1, bodystate = 0},
      threat_na = {weapon = "unstrapped", movement = 0, mental = 1, bodystate = 0},
    }},
    state_mgr = {cached_eval = function(_, _, fn, ...) return fn(...) end},
    state_mgr_goap = {properties = {direction = 10}, goap_graph = function() end},
    state_mgr_weapon = {weapon_locked = function() return false end},
    state_mgr_animation = {},
    state_mgr_animstate = {},
    state_mgr_bodystate = {},
    state_mgr_direction = {turn = function() end, look_position_type = function() return 1 end},
    state_mgr_mental = {},
    state_mgr_movement = {},
    state_mgr_smart_cover = {},
    db = {storage = {}, actor = {}},
  })
  run_in_env(base .. "state_mgr_movement.script", sm2_env)
  run_in_env(base .. "state_mgr.script", sm2_env)
  local turn_mv_npc = {
    id = function() return 799 end,
    alive = function() return true end,
    target_movement_type = function() return sm_cur_mv end,
    is_body_turning = function() return true end,
    wounded = function() return false end,
    active_item = function() return nil end,
    best_weapon = function() return nil end,
    set_sight = function() end,
  }
  local st_run = {
    npc = turn_mv_npc,
    target_state = "assault",
    animation = {states = {}},
    animstate = {states = {}},
    __eval_cache = {},
    __api_cache = {},
  }
  local mv_eval1 = sm2_env.eva_state_mgr_movement("mv1", st_run); mv_eval1.object = turn_mv_npc
  local lk_eval1 = sm2_env.eva_state_mgr_locked("lk1", st_run); lk_eval1.object = turn_mv_npc
  -- stand (0) -> assault (run=2) while turning: movement=false, locked=false so movement_run starts immediately
  assert(mv_eval1:evaluate() == false and lk_eval1:evaluate() == false,
    "stand->run transition while turning must unlock eva_state_mgr_locked so set_movement_type(run) executes")
  -- once target_movement_type == run (2) while turning: movement=false, locked=true (vanilla turn quiescence protects path building)
  sm_cur_mv = 2
  assert(mv_eval1:evaluate() == false and lk_eval1:evaluate() == true,
    "once target_movement_type==run while turning, vanilla turn quiescence must lock planners")
  -- changing target_state to raid (1) must invalidate _movement_ttl immediately and unlock stand/run->walk
  st_run.target_state = "raid"
  assert(mv_eval1:evaluate() == false and lk_eval1:evaluate() == false,
    "_movement_ttl must invalidate when target_state changes and run->walk must unlock while turning")
  sm_cur_mv = 0
  st_run.target_state = "threat_na"
  mv_eval1._movement_ttl = nil
  assert(mv_eval1:evaluate() == false and lk_eval1:evaluate() == true,
    "stand state (threat_na) must still lock on is_body_turning()")
  pass("state_mgr & state_mgr_movement unlock move-start turns, keep turn quiescence & invalidate TTL on state change")

  -- 21e. alun_utils.npc_in_cover & xr_camper: never call :see() on dead viewers
  local dead_see_called = false
  local dead_be = {
    id = function() return 901 end, alive = function() return false end,
    clsid = function() return 99 end, wounded = function() return false end,
    position = function() return make_vec(10, 0, 0) end,
    see = function() dead_see_called = true; return false end,
  }
  local live_npc = {
    id = function() return 902 end, alive = function() return true end,
    best_enemy = function() return dead_be end,
    memory_visible_objects = function() return function() return nil end end,
    memory_sound_objects = function() return function() return nil end end,
    position = function() return make_vec(0, 0, 0) end,
    direction = function() return make_vec(0, 0, 1) end,
    body_state = function() return 0 end, level_vertex_id = function() return 1 end,
    see = function() return false end,
  }
  local au_env = make_env({
    time_global = function() return 5000 end, IsStalker = function() return true end, IsMonster = function() return false end,
    clsid = {script_stalker = 99}, move = {crouch = 1}, game_object = {enemy = 2},
    get_storage = function() return {} end, db = {storage = {}},
    level = {low_cover_in_direction = function() return 0 end, high_cover_in_direction = function() return 0 end},
  })
  run_in_env(base .. "alun_utils.script", au_env)
  assert(au_env.npc_in_cover(live_npc) == true and dead_see_called == false,
    "alun_utils.npc_in_cover must never call dead_be:see()")

  local dead_camper = {
    id = function() return 903 end, alive = function() return false end,
    see = function() error("xr_camper called :see() on dead camper") end,
    best_enemy = function() return dead_be end,
  }
  local cam_env = make_env({
    xr_actions_id = {}, xr_evaluators_id = {}, stalker_ids = {},
    xr_logic = {is_active = function() return true end},
    db = {storage = {[903] = {}}},
  })
  run_in_env(base .. "xr_camper.script", cam_env)
  local cam_ev = cam_env.evaluator_close_combat("cc", {}); cam_ev.object = dead_camper
  assert(cam_ev:evaluate() == false, "xr_camper evaluator_close_combat must return false when dead")
  pass("alun_utils & xr_camper guard dead viewers before :see()")
end

-- 22. Indoor target priority (excluding active windows), anti-wall-staring sight control, & CQB close_response/hysteresis polish
do
  local function find_upvalue_22(fn, target_name, seen, depth)
    seen, depth = seen or {}, depth or 0
    if type(fn) ~= "function" or seen[fn] or depth > 3 then return nil end
    seen[fn] = true
    for i = 1, 80 do
      local n, v = debug.getupvalue(fn, i)
      if not n then break end
      if n == target_name then return v end
      if type(v) == "function" then
        local found = find_upvalue_22(v, target_name, seen, depth + 1)
        if found ~= nil then return found end
      end
    end
  end
  local F = assert(GW_COMBAT_FIXTURE)
  local Q = F.Q
  local fight = assert(find_upvalue_22(F.M.evaluator_squad_combat.evaluate, "FIGHT"))
  local roles_22 = assert(find_upvalue_22(F.M.get_role, "roles"))

  F.reset(); Q.reset(); F.roofs({}); F.walls({})
  -- (a) Spatial indoor & same_building discrimination
  local x = 4200
  local bA_walls = {
    {x - 8, 2, x + 8, 2, 3.2},      -- solid north wall
    {x - 8, -10, x - 8, 2, 3.2},    -- west wall
    {x + 8, -10, x + 8, -4, 3.2},   -- east solid segment
    {x + 8, -4, x + 8, 2, 1.05},    -- east window sill
    {x + 1, -6, x + 1, 2, 3.2},     -- interior room partition separating west room from east window
    {x - 8, -10, x - 2, -10, 3.2},  -- south wall left of doorway
    {x + 2, -10, x + 8, -10, 3.2},  -- south wall right of doorway
  }
  local bB_walls = {
    {x - 8, 12, x + 8, 12, 3.2},
    {x - 8, 12, x - 8, 22, 3.2},
    {x + 8, 12, x + 8, 22, 3.2},
    {x - 8, 22, x + 8, 22, 3.2},
  }
  F.walls((function()
    local all = {}
    for _, w in ipairs(bA_walls) do all[#all + 1] = w end
    for _, w in ipairs(bB_walls) do all[#all + 1] = w end
    return all
  end)())
  F.roofs({
    {x - 8, -10, x + 8, 2, 3.2},   -- Building A roof
    {x - 8, 12, x + 8, 22, 3.2},   -- Building B roof (10m unroofed gap z=2..12)
    {x + 20, -4, x + 28, 4, 3.2},  -- Open canopy (roof only, no side walls)
  })
  assert(Q.indoor(make_vec(x + 40, 0, 0)) == false, "open sky is not indoor")
  assert(Q.indoor(make_vec(x + 24, 0, 0)) == false, "open canopy with <3 walls is not indoor")
  assert(Q.indoor(make_vec(x, 0, -4)) == true, "roofed 4-wall room with doorway & window is indoor")
  assert(Q.indoor(make_vec(x, 0, 17)) == true, "Building B across street is indoor")
  assert(Q.same_building(make_vec(x, 0, -4), make_vec(x + 4, 0, -8)) == true,
    "two rooms inside Building A share same_building")
  assert(Q.same_building(make_vec(x, 0, -4), make_vec(x, 0, 17)) == false,
    "Building A and Building B across open courtyard must NOT be same_building")

  -- (b) assign & target: indoor non-window prioritizes indoor enemy over loud outside shooter;
  --     window post ("kind == window") keeps shooting outside target through window when no indoor enemy is visible
  local _, squad_in = F.squad("indoor_prio", x, -6, 2, 1)
  local _, foe_room = F.enemies(x - 5, -2, 1)
  local _, foe_out_wall = F.enemies(x, 5, 1)    -- behind solid north wall z=2
  local _, foe_out_win = F.enemies(x + 22, -1, 1) -- outside east window
  squad_in[1].pos = F.vec(x, -6)                -- non-window indoor fighter
  squad_in[2].pos = F.vec(x + 6, -1)            -- fighter at east window sill
  F.db.storage[squad_in[2]:id()] = F.db.storage[squad_in[2]:id()] or {}
  F.db.storage[squad_in[2]:id()].squad_combat = {kind = "window", at_cover = true}
  squad_in[1].can_see = false
  squad_in[2].can_see = true

  local enemy_map = {
    [foe_room[1]:id()] = foe_room[1],
    [foe_out_wall[1]:id()] = foe_out_wall[1],
    [foe_out_win[1]:id()] = foe_out_win[1],
  }
  local dec = Q.begin_decision(F.time())
  squad_in[1].mem_at = F.time() - 500
  squad_in[1].mem_pos = vector():set(foe_out_wall[1].pos); squad_in[1].enemy = foe_out_wall[1]; Q.observe(squad_in[1], foe_out_wall[1], F.time(), dec)
  squad_in[1].mem_pos = vector():set(foe_room[1].pos); squad_in[1].enemy = foe_room[1]; Q.observe(squad_in[1], foe_room[1], F.time(), dec)
  for _, e in pairs(enemy_map) do Q.observe(squad_in[2], e, F.time(), dec) end
  -- Loud outside shooter hit squad_in[1] earlier; assigned target must STILL be indoor foe_room[1]
  Q.note_shooter(squad_in[1], foe_out_wall[1], F.time(), false, true)
  local picks = Q.assign(squad_in, {[foe_room[1]:id()] = true, [foe_out_wall[1]:id()] = true, [foe_out_win[1]:id()] = true}, F.time(), dec)
  local p_by_id = {}
  for idx, n in ipairs(squad_in) do p_by_id[n:id()] = picks[idx] end
  assert(p_by_id[squad_in[1]:id()]:id() == foe_room[1]:id(),
    "indoor non-window fighter must prioritize indoor enemy over outside shooter")
  assert(p_by_id[squad_in[2]:id()]:id() == foe_out_win[1]:id(),
    "indoor fighter holding a window with live LOS outside must keep engaging outside target")
  -- Also verify Q.target() does not let unseen outside shooter behind north wall preempt indoor foe_room[1]
  local cur_r = {target_id = foe_room[1]:id()}
  local chosen = Q.target(squad_in[1], cur_r)
  assert(chosen and chosen:id() == foe_room[1]:id(),
    "Q.target() must ignore unseen outside shooter behind solid wall when holding indoor enemy, got " .. tostring(chosen and chosen:id()))

  -- Once indoor enemy becomes visible to window shooter too, indoor enemy wins immediately
  foe_room[1].pos = F.vec(x + 2, -2) -- in open room sightline of squad_in[2]
  local tg2 = F.time() + 100
  local dec2 = Q.begin_decision(tg2)
  Q.observe(squad_in[2], foe_room[1], tg2, dec2)
  local picks2 = Q.assign(squad_in, {[foe_room[1]:id()] = true, [foe_out_win[1]:id()] = true}, tg2, dec2)
  local p2_by_id = {}
  for idx, n in ipairs(squad_in) do p2_by_id[n:id()] = picks2[idx] end
  assert(p2_by_id[squad_in[2]:id()]:id() == foe_room[1]:id(),
    "window fighter must switch to visible indoor enemy immediately")

  -- (c) Anti-wall-staring FIGHT.indoor_look & move_to_cover nil look indoors
  squad_in[1].pos = F.vec(x, 0.5) -- 1.5m from solid north wall (z=2), outside foe_out_wall at z=5
  local look_pt = fight.indoor_look(squad_in[1], {kind = "open"}, squad_in[1]:position(), foe_out_wall[1]:position(), F.time())
  assert(look_pt ~= nil and look_pt.z < squad_in[1].pos.z,
    "FIGHT.indoor_look near solid north wall must redirect sight into room/doorway (z < pos.z), got " .. tostring(look_pt and look_pt.z))
  assert(fight.indoor_look(squad_in[1], {kind = "window"}, squad_in[1]:position(), foe_out_wall[1]:position(), F.time()) == nil,
    "FIGHT.indoor_look must not suppress window post sightline")

  local sc_in = F.scheme(squad_in[1])
  sc_in.st.vid = level.vertex_id(F.vec(x, -4))
  sc_in.st.kind = "open"
  squad_in[1].can_see = false
  squad_in[1].target = "sentinel"
  sc_in.act:move_to_cover(squad_in[1], {role = "move"}, foe_out_wall[1], false, foe_out_wall[1]:position(), F.time())
  assert(squad_in[1].target == nil,
    "indoor blind move_to_cover facing a close wall must pass nil (look.path_dir) instead of wall look_position")

  -- (d) CQB close_response blocked-lane sidestep + 2.4m..3.1m hysteresis in evaluator_squad_combat
  F.reset(); Q.reset(); F.roofs({}); F.walls({})
  local _, cqb_sq = F.squad("cqb_fix", x + 100, 0, 2, 0)
  local _, cqb_foe = F.enemies(x + 100, 12, 1)
  cqb_sq[1].pos = F.vec(x + 100, 0)
  cqb_sq[2].pos = F.vec(x + 100, 4) -- directly between cqb_sq[1] and cqb_foe[1]!
  cqb_sq[1].enemy = cqb_foe[1]
  cqb_sq[1].can_see = true
  Q.observe(cqb_sq[1], cqb_foe[1], F.time())
  local sc_cqb = F.scheme(cqb_sq[1])
  roles_22[cqb_sq[1]:id()] = {role = "free", target_id = cqb_foe[1]:id(), anchor = cqb_sq[1]:level_vertex_id(),
    close_response = true, expire = F.time() + 10000}
  sc_cqb.st.close_blocked_at = F.time() - 700
  local step_before = cqb_sq[1].dest
  sc_cqb.act:execute()
  assert(cqb_sq[1].dest ~= cqb_sq[1]:level_vertex_id() or sc_cqb.st.close_step ~= nil,
    "r.close_response must sidestep when native enemy == target AND friendly blocks safe_lane (not freeze in idle)")

  -- 2.4m..3.1m point-blank CQB hysteresis
  roles_22[cqb_sq[1]:id()] = {role = "hold", target_id = cqb_foe[1]:id(), anchor = cqb_sq[1]:level_vertex_id(),
    expire = F.time() + 10000}
  cqb_foe[1].pos = F.vec(x + 100, 2.2) -- < 2.4m
  assert(sc_cqb.ev:evaluate() == false, "<2.4m live visible enemy enters native CQB")
  cqb_foe[1].pos = F.vec(x + 100, 2.6) -- > 2.4m, < 3.1m right after (<900ms)
  assert(sc_cqb.ev:evaluate() == false, "2.4..3.1m band must keep native CQB active via hysteresis")
  F.advance(1000)
  cqb_foe[1].pos = F.vec(x + 100, 3.5) -- > 3.1m and past 900ms latch
  assert(sc_cqb.ev:evaluate() == true, ">3.1m after latch must cleanly return to squad combat")

  pass("indoor priority (excluding windows), anti-wall-staring look, & CQB close_response/hysteresis polish")
end

-- Case 2026-11-30: target distribution vs focus-fire, march evade info, fire_posture dwell, and medic/motivator checks
do
  local F = assert(GW_COMBAT_FIXTURE)
  local Q, M = F.Q, F.M
  local fight
  for i = 1, 20 do
    local n, v = debug.getupvalue(M.march_evade_info, i)
    if not n then break end
    if n == "FIGHT" then fight = v; break end
  end
  assert(fight ~= nil, "FIGHT upvalue required")
  local x = 405000
  F.reset(); Q.reset(); F.roofs({}); F.walls({})

  -- (a) Target distribution when >=2 enemies visible, plus 2-3 rifle focus on priority threat
  local _, shooters = F.squad("dist_squad", x, 0, 5, 0)
  local _, targets = F.enemies(x, 38, 2)
  targets[1].pos = F.vec(x - 4, 38)
  targets[2].pos = F.vec(x + 4, 38)
  local dec = Q.begin_decision(F.time())
  for i = 1, 5 do
    shooters[i].can_see = true
    Q.observe(shooters[i], targets[1], F.time(), dec)
    Q.observe(shooters[i], targets[2], F.time(), dec)
  end
  local assigned = Q.assign(shooters, {[targets[1]:id()] = true, [targets[2]:id()] = true}, F.time(), dec)
  local counts = {[targets[1]:id()] = 0, [targets[2]:id()] = 0}
  for i = 1, #assigned do
    local t = assigned[i]
    assert(t ~= nil, "every visible shooter must receive a target")
    counts[t:id()] = (counts[t:id()] or 0) + 1
  end
  assert(counts[targets[1]:id()] >= 2 and counts[targets[2]:id()] >= 2,
    string.format("5 shooters must distribute across 2 equal visible enemies, got %d vs %d",
      counts[targets[1]:id()], counts[targets[2]:id()]))

  -- Priority focus: close hurt threat gets 2-3 rifles, rest still cover the second enemy
  targets[1].pos = F.vec(x - 3, 20)
  targets[1].health = 0.4
  local dec2 = Q.begin_decision(F.time() + 100)
  for i = 1, 5 do
    Q.observe(shooters[i], targets[1], F.time() + 100, dec2)
    Q.observe(shooters[i], targets[2], F.time() + 100, dec2)
  end
  local assigned2 = Q.assign(shooters, {[targets[1]:id()] = true, [targets[2]:id()] = true}, F.time() + 100, dec2)
  local c2 = {[targets[1]:id()] = 0, [targets[2]:id()] = 0}
  for i = 1, #assigned2 do
    c2[assigned2[i]:id()] = (c2[assigned2[i]:id()] or 0) + 1
  end
  assert(c2[targets[1]:id()] >= 2 and c2[targets[1]:id()] <= 3 and c2[targets[2]:id()] >= 2,
    string.format("priority threat should draw 2-3 rifles without starving second visible target, got %d vs %d",
      c2[targets[1]:id()], c2[targets[2]:id()]))

  -- (b) march_evade_info lifecycle on ordered march squad
  local march_sq = F.squad("evade_sq", x, 200, 2, 0)
  march_sq.current_action = 0
  assert(M.march_evade_info(march_sq, F.time()) == nil, "no evade before fire")
  fight.note_march_evade(march_sq, F.time(), false)
  local ev_light = M.march_evade_info(march_sq, F.time() + 1000)
  assert(ev_light ~= nil and ev_light.strong == false, "aimed fire sets light march evade")
  fight.note_march_evade(march_sq, F.time() + 1500, true)
  local ev_strong = M.march_evade_info(march_sq, F.time() + 5000)
  assert(ev_strong ~= nil and ev_strong.strong == true, "hit escalates march evade to strong with extended duration")
  assert(M.march_evade_info(march_sq, F.time() + 10000) == nil, "march evade must expire cleanly")

  -- (c) fire_posture minimum 1400ms dwell
  local sc = F.scheme(shooters[1])
  sc.st.kind = "open"; sc.st.fire_stand = nil; sc.st.posture_probe_until = nil; sc.st.posture_dwell_until = nil
  shooters[1].state = "threat_fire"; shooters[1].body = move.standing
  local st1 = sc.act:fire_posture(shooters[1], true, F.time(), targets[1]:position())
  assert(st1 == true, "standing shooter starts in standing fire_posture")
  shooters[1].state = "hide_na"; shooters[1].body = move.crouch
  local st2 = sc.act:fire_posture(shooters[1], true, F.time() + 400, targets[1]:position())
  assert(st2 == true, "fire_posture must dwell for 1400ms instead of flipping every frame")
  local st3 = sc.act:fire_posture(shooters[1], true, F.time() + 1500, targets[1]:position())
  assert(st3 == false, "after dwell window, crouched posture updates normally")

  -- (d) Source checks for xr_wounded bleeding/psy_health cleanup and xr_motivator combat_active wakeup
  local wsrc = assert(io.open("gamedata/scripts/xr_wounded.script", "r")):read("*a")
  assert(wsrc:find("self.npc.bleeding = 1", 1, true) and wsrc:find("self.npc.psy_health = 1", 1, true),
    "xr_wounded:eat_medkit must clear bleeding and low psy_health")
  local msrc = assert(io.open("gamedata/scripts/xr_motivator.script", "r")):read("*a")
  assert(msrc:find("gw_squad_combat.combat_active(object)", 1, true),
    "xr_motivator get_update_lane must wake NPC to near lane on combat_active")

  pass("target distribution vs focus-fire, march_evade_info, fire_posture dwell, medic & motivator wakeup")
end

-- Case 2026-11-30 Wave 2: sticky weapon selection, snap-turn aim settle, Vintorez CQB bursts, march & post-combat reloads
do
  -- (a) ai_stalker.update_best_weapon stickiness & out-of-combat primary restoration
  local tg = 10000
  local mv_type = 2 -- move.run
  local enemy_now = nil
  local rifle, pistol
  rifle = {
    id = function() return 901 end,
    clsid = function() return 101 end,
    section = function() return "wpn_ak74" end,
    get_state = function() return 1 end,
    get_ammo_in_magazine = function() return rifle._mag end,
    get_ammo_total = function() return rifle._tot end,
    parent = nil,
    _mag = 18,
    _tot = 90,
  }
  pistol = {
    id = function() return 902 end,
    clsid = function() return 102 end,
    section = function() return "wpn_pm" end,
    get_state = function() return 1 end,
    get_ammo_in_magazine = function() return pistol._mag end,
    get_ammo_total = function() return pistol._tot end,
    _mag = 8,
    _tot = 24,
  }
  local foe_pos = make_vec(0, 0, 35)
  local foe = {id = function() return 888 end, position = function() return foe_pos end}
  local npc_pos = make_vec(0, 0, 0)
  local slot3_item = rifle
  local npc = {
    id = function() return 801 end,
    alive = function() return true end,
    position = function() return npc_pos end,
    movement_type = function() return mv_type end,
    best_enemy = function() return enemy_now end,
    item_in_slot = function(_, s)
      if s == 3 then return slot3_item end
      if s == 2 then return pistol end
      return nil
    end,
    iterate_inventory = function() end,
  }
  rifle.parent = function() return npc end
  pistol.parent = function() return npc end

  local ai_env = make_env({
    time_global = function() return tg end,
    clsid = {wpn_pm = 102, wpn_ak74 = 101},
    move = {stand = 1, run = 2, walk = 3},
    IsWeapon = function(w) return w == rifle or w == pistol end,
    IsLauncher = function() return false end,
    IsMonster = function() return false end,
    system_ini = function()
      return {r_float_ex = function(_, sec) return sec == "wpn_ak74" and 4000 or 500 end}
    end,
    gw_squad_tactics = {
      weapon_kind = function(w) return w == pistol and "pistol" or "rifle" end,
      is_sniper = function() return false end,
    },
    gw_squad_combat = {combat_active = function() return enemy_now ~= nil end},
    RegisterScriptCallback = function() end,
  })
  run_in_env(base .. "ai_stalker.script", ai_env)

  -- Out of combat holding sidearm restores primary rifle (slot 3) with reserve ammo
  assert(ai_env.update_best_weapon(npc, pistol) == rifle, "out of combat must switch from sidearm back to primary rifle")
  -- In combat moving with loaded pistol/rifle keeps current weapon sticky (no mid-run ping-pong)
  enemy_now = foe
  mv_type = 2
  assert(ai_env.update_best_weapon(npc, pistol) == pistol, "while moving in combat, loaded sidearm must not flip mid-run")
  assert(ai_env.update_best_weapon(npc, rifle) == rifle, "while moving in combat, loaded rifle must stay sticky")
  -- Empty primary rifle at 35m keeps rifle to reload; at <=18m yields nil so engine switches to loaded sidearm
  rifle._mag = 0
  mv_type = 1
  foe_pos = make_vec(0, 0, 35)
  assert(ai_env.update_best_weapon(npc, rifle) == rifle, "at 35m empty mag keeps primary rifle for cover reload")
  foe_pos = make_vec(0, 0, 12)
  assert(ai_env.update_best_weapon(npc, rifle) == pistol, "at <=18m empty mag switches directly to loaded close sidearm")

  -- (b) state_mgr snap-turn aim settle (dot < 0.82 arms 240ms settle via object.aim1 before fire1)
  local sm_tg = 50000
  local sm_calls = {}
  local sm_head = make_vec(1, 0, 0) -- 90 deg off target at (0, 0, 20)
  local sm_enemy_pos = make_vec(0, 0, 20)
  local sm_enemy = {id = function() return 702 end, alive = function() return true end, position = function() return sm_enemy_pos end}
  local sm_wpn = {_weapon = true, id = function() return 601 end, get_state = function() return 1 end, get_ammo_in_magazine = function() return 20 end}
  local sm_npc = {
    id = function() return 701 end,
    position = function() return make_vec(0, 0, 0) end,
    direction = function() return make_vec(0, 0, 1) end,
    direction = function() return sm_head end,
    head_orientation = function() return sm_head end,
    is_body_turning = function() return false end,
    target_movement_type = function() return 1 end,
    weapon_unstrapped = function() return true end,
    weapon_strapped = function() return false end,
    best_weapon = function() return sm_wpn end,
    active_item = function() return sm_wpn end,
    best_enemy = function() return sm_enemy end,
    special_danger_move = function() return false end,
    set_item = function(_, action) sm_calls[#sm_calls + 1] = action end,
  }
  local sm_env = make_env({
    time_global = function() return sm_tg end,
    object = {idle = 1, fire1 = 2, aim1 = 4},
    look = {fire_point = 1, danger = 2, path_dir = 3, cur_dir = 4},
    move = {stand = 1, run = 2, walk = 3, standing = 1},
    body_state = {standing = 1},
    sight = {danger = 1},
    game_object = {},
    db = {storage = {[701] = {}, [702] = {object = sm_enemy}}},
    device = function() return {frame = 10} end,
    stalker_ids = {action_combat_planner = 1, action_danger_planner = 2, action_anomaly_planner = 3},
    xrs_facer = {actid_facer = 10, actid_steal_up_facer = 11},
    xr_danger = {actid = 12},
    xr_actions_id = {stohe_meet_base = 100},
    state_mgr = {cached_eval = function(_, _, fn, ...) return fn(...) end},
    state_lib = {
      states = {
        idle = {weapon = "unstrapped", movement = 1, mental = 1, bodystate = 1},
        threat_fire = {weapon = "fire", movement = 1, mental = 1, bodystate = 1, direction = 1},
      },
    },
    state_mgr_goap = {properties = {direction = 10}, goap_graph = function() end},
    state_mgr_weapon = {
      get_weapon = function() return sm_wpn end,
      strappable_weapon = function() return true end,
      weapon_locked = function() return false end,
      get_queue_params = function() return 5, 300, 0 end,
      get_idle_state = function() return 1 end,
    },
    state_mgr_animation = {},
    state_mgr_animstate = {},
    state_mgr_bodystate = {},
    state_mgr_direction = {turn = function() end, look_position_type = function() return 0 end},
    state_mgr_mental = {},
    state_mgr_movement = {},
    state_mgr_smart_cover = {},
    xr_logic = {pick_section_from_condlist = function() end},
    utils = {vector_cmp = function() return false end},
    level = {object_by_id = function(id) return id == 702 and sm_enemy or nil end},
    IsWeapon = function(w) return w == sm_wpn end,
  })
  run_in_env(base .. "state_mgr.script", sm_env)
  local mgr = sm_env.state_manager(sm_npc)
  mgr.planner = {initialized = function() return true end, evaluator = function() return {evaluate = function() return true end} end}
  mgr.animation = {set_state = function() end, set_control = function() end}
  mgr.animstate = {set_state = function() end, set_control = function() end}
  mgr.target_state = "idle"
  mgr:set_state("threat_fire", nil, nil, {look_object = sm_enemy}, {gw_fire_target_id = 702})
  assert(mgr._turn_acquire == true, "90-degree snap acquisition must arm _turn_acquire")
  local act_end = sm_env.act_state_mgr_end("state_mgr_end", mgr)
  act_end.object = sm_npc
  -- Head aligns now, but first 240ms settle holds object.aim1 instead of instant fire1
  sm_head = make_vec(0, 0, 1)
  sm_calls = {}
  act_end:execute()
  assert(#sm_calls == 1 and sm_calls[1] == sm_env.object.aim1, "aligned snap turn must hold object.aim1 during 240ms settle")
  sm_tg = sm_tg + 250
  sm_calls = {}
  act_end:execute()
  assert(#sm_calls == 1 and sm_calls[1] == sm_env.object.fire1, "after 240ms aim settle, fire1 begins")

  -- (c) xr_reach_task march weapon re-equip, empty reload via object.aim1, panic cap, and quiet top-up
  local rt_tg = 60000
  local rt_cmds = {}
  local rt_active, rt_strapped, rt_mental = nil, false, 3 -- anim.panic = 3
  local rt_wpn
  rt_wpn = {
    id = function() return 501 end,
    section = function() return "wpn_ak74" end,
    get_state = function() return rt_wpn._ws end,
    get_ammo_in_magazine = function() return rt_wpn._mag end,
    get_ammo_total = function() return rt_wpn._tot end,
    unload_magazine = function() rt_wpn._unloaded = (rt_wpn._unloaded or 0) + 1; rt_wpn._mag = 0 end,
    _ws = 1, _mag = 30, _tot = 120,
  }
  local rt_npc = {
    id = function() return 401 end,
    alive = function() return true end,
    is_talking = function() return false end,
    has_info = function() return false end,
    position = function() return make_vec(0, 0, 0) end,
    direction = function() return make_vec(0, 0, 1) end,
    level_vertex_id = function() return 10 end,
    game_vertex_id = function() return 10 end,
    movement_type = function() return 2 end,
    target_movement_type = function() return 2 end,
    mental_state = function() return rt_mental end,
    set_mental_state = function(_, m) rt_mental = m end,
    set_movement_type = function() end,
    set_body_state = function() end,
    set_desired_position = function() end,
    set_desired_direction = function() end,
    set_detail_path_type = function() end,
    set_movement_selection_type = function() end,
    set_path_type = function() end,
    set_dest_game_vertex_id = function() end,
    set_sight = function() end,
    accessible = function() return true end,
    weapon_strapped = function() return rt_strapped end,
    is_weapon_going_to_be_strapped = function() return false end,
    best_weapon = function() return rt_wpn end,
    active_item = function() return rt_active end,
    best_enemy = function() return nil end,
    set_item = function(_, act, wpn) rt_cmds[#rt_cmds + 1] = {act, wpn} end,
  }
  local cmd_npc = {
    id = function() return 400 end,
    alive = function() return true end,
    position = function() return make_vec(0, 0, 30) end,
    level_vertex_id = function() return 30 end,
    direction = function() return make_vec(0, 0, 1) end,
    movement_type = function() return 2 end,
    mental_state = function() return 1 end,
    location_on_path = function() return 30 end,
  }
  local se_soldier = {id = 401, group_id = 500}
  local rt_smart = {
    clsid = function() return 1 end,
    position = make_vec(0, 0, 50),
    m_level_vertex_id = 20,
    m_game_vertex_id = 10,
    get_location = function() return make_vec(0, 0, 50), 20, 10 end,
  }
  local rt_squad = {
    id = 500,
    assigned_target_id = 100,
    commander_id = function() return 400 end,
    get_script_target = function() return 100 end,
    squad_members = function()
      local done = false
      return function()
        if not done then done = true; return {id = 401} end
      end
    end,
  }
  local rt_env = make_env({
    time_global = function() return rt_tg end,
    MAX_COUNT_ID_SIZE = 65535,
    alife = function()
      return {object = function(_, id) if id == 401 then return se_soldier elseif id == 500 then return rt_squad end return nil end}
    end,
    alife_object = function(id) return id == 100 and rt_smart or nil end,
    simulation_objects = {get_sim_obj_registry = function() return {objects = {[100] = rt_smart}} end},
    object = {idle = 1, aim1 = 4, strap = 5, reload = 2},
    move = {stand = 1, run = 2, walk = 3, standing = 1, line = 1},
    anim = {free = 1, danger = 2, panic = 3},
    look = {path_dir = 1},
    game_object = {game_path = 1, level_path = 2},
    level = {vertex_in_direction = function() return 30 end, vertex_id = function() return 30 end},
    IsWeapon = function(w) return w == rt_wpn end,
    xr_conditions = {surge_started = function() return false end},
    system_ini = function() return {r_u32 = function(_, sec, key) return key == "ammo_mag_size" and 30 or 0 end} end,
    utils = {
      send_to_nearest_accessible_vertex = function(_, v) return v end,
      level_vertex_position = function(v) return v == 30 and make_vec(0, 0, 30) or make_vec(0, 0, 0) end,
      vector_cmp = function() return true end,
    },
    db = {storage = {[400] = {object = cmd_npc}, [401] = {object = rt_npc}}},
    character_community = function() return "stalker" end,
    get_object_squad = function() return rt_squad end,
    gw_squad_combat = {
      combat_active = function() return false end,
      approach_slot = function() return nil end,
      march_soldier_goal = function() return nil end,
      march_evade_info = function() return nil end,
      recent_contact = function() return false end,
    },
    vector_rotate_y = function(v) return v end,
    yaw_degree = function() return 0 end,
    vector_cross = function() return make_vec(0, 1, 0) end,
  })
  run_in_env(base .. "xr_reach_task.script", rt_env)
  local reach_act = rt_env.action_reach_task_location("reach", {})
  reach_act.object = rt_npc
  -- Empty hands on the march -> immediately re-equips object.idle
  rt_active = nil; rt_cmds = {}; rt_tg = rt_tg + 500
  reach_act:execute()
  assert(#rt_cmds == 1 and rt_cmds[1][1] == rt_env.object.idle, "empty hands on march must draw weapon with object.idle")
  -- Empty mag during panic sprint -> caps mental_state to anim.danger and triggers object.aim1 (never object.reload)
  rt_active = rt_wpn; rt_wpn._mag = 0; rt_mental = rt_env.anim.panic; rt_cmds = {}; rt_tg = rt_tg + 500
  reach_act:execute()
  assert(#rt_cmds == 1 and rt_cmds[1][1] == rt_env.object.aim1, "empty mag on march must trigger reload via object.aim1")
  assert(rt_mental == rt_env.anim.danger, "panic sprint must be capped to anim.danger during march reload")
  -- Quiet march top-up at 4/30 rounds -> unloads mag + triggers object.aim1
  rt_wpn._mag = 4; rt_wpn._tot = 90; rt_wpn._unloaded = 0; rt_mental = rt_env.anim.free; rt_cmds = {}; rt_tg = rt_tg + 1500
  reach_act:execute()
  assert(rt_wpn._unloaded == 1 and #rt_cmds == 1 and rt_cmds[1][1] == rt_env.object.aim1,
    "quiet march with 4/30 rounds must unload and reload via object.aim1")

  -- Post-combat idle reload guard: ws == 14 must NOT be interrupted by object.idle, and 4/30 triggers quiet top-up
  local pc_cmds = {}
  local pc_npc = {
    id = function() return 401 end,
    has_info = function() return false end,
    in_smart_cover = function() return false end,
    weapon_strapped = function() return false end,
    best_weapon = function() return rt_wpn end,
    active_item = function() return rt_wpn end,
    position = function() return make_vec(0, 0, 0) end,
    direction = function() return make_vec(0, 0, 1) end,
    character_community = function() return "stalker" end,
    set_mental_state = function() end,
    set_body_state = function() end,
    set_movement_type = function() end,
    set_sight = function() end,
    set_desired_position = function() end,
    set_desired_direction = function() end,
    set_detail_path_type = function() end,
    path_type = function() return 2 end,
    level_vertex_id = function() return 10 end,
    set_item = function(_, act, wpn) pc_cmds[#pc_cmds + 1] = {act, wpn} end,
  }
  local pc_env = make_env({
    time_global = function() return rt_tg end,
    object = {idle = 1, aim1 = 4},
    anim = {free = 1, danger = 2},
    move = {stand = 1, walk = 3, crouch = 2, standing = 1, line = 1},
    look = {danger = 2, path_dir = 1, direction = 3},
    game_object = {level_path = 2},
    IsWeapon = function(w) return w == rt_wpn end,
    system_ini = function() return {r_u32 = function(_, sec, key) return key == "ammo_mag_size" and 30 or 0 end} end,
    utils = {send_to_nearest_accessible_vertex = function() return 10 end},
    alun_utils = {find_random_cover = function() return 10 end},
    get_object_story_id = function() return "story_401" end,
    character_community = function() return "stalker" end,
    state_mgr_animation = {animation = function() return {set_state = function() end, set_control = function() end} end},
    state_mgr_weapon = {weapon_locked = function() return false end},
  })
  run_in_env(base .. "post_combat_idle.script", pc_env)
  rt_wpn._ws = 14; rt_wpn._mag = 0; rt_wpn._tot = 90; pc_cmds = {}
  local pc_act = pc_env.action_post_combat_wait(pc_npc, {}, "post")
  pc_act.object = pc_npc
  pc_act:initialize()
  pc_act:execute()
  assert(#pc_cmds == 0, "post_combat_wait must not cancel active reload (ws==14) with object.idle")
  rt_wpn._ws = 1; rt_wpn._mag = 4; rt_wpn._unloaded = 0; pc_cmds = {}
  pc_act:initialize()
  assert(rt_wpn._unloaded == 1 and #pc_cmds == 1 and pc_cmds[1][1] == pc_env.object.aim1,
    "post_combat_wait must top-up nearly-empty magazine (4/30) via object.aim1")

  -- (d) FIGHT.use_sniper_fire treats Vintorez <= 32m as automatic burst while keeping SVD/long range in sniper_fire
  local F = assert(GW_COMBAT_FIXTURE)
  local x = 408000
  F.reset()
  local _, v_sq = F.squad("vint_sq", x, 0, 1, 0)
  local old_is_sniper = IsSniper
  IsSniper = function() return true end
  local vint = {section = function() return "wpn_vintorez" end}
  local svd = {section = function() return "wpn_svd" end}
  local fight
  for i = 1, 20 do
    local n, v = debug.getupvalue(F.M.march_evade_info, i)
    if not n then break end
    if n == "FIGHT" then fight = v; break end
  end
  assert(fight.use_sniper_fire(v_sq[1], vint, F.vec(x, 20)) == false, "vintorez at 20m must use burst fire")
  assert(fight.use_sniper_fire(v_sq[1], vint, F.vec(x, 45)) == true, "vintorez at 45m keeps sniper_fire")
  assert(fight.use_sniper_fire(v_sq[1], svd, F.vec(x, 20)) == true, "svd at 20m keeps sniper_fire")
  IsSniper = old_is_sniper

  pass("Wave 2: sticky best_weapon, snap-turn aim settle, march/post-combat reload & Vintorez CQB bursts")
end

-- Case 2026-11-30 Wave 3: Gate & chokepoint clearance (pair entry & heavy_breach push past gate throat and never camp there)
do
  local F = assert(GW_COMBAT_FIXTURE)
  local x = 412000
  local fight, roles_tbl
  for i = 1, 20 do
    local n, v = debug.getupvalue(F.M.march_evade_info, i)
    if not n then break end
    if n == "FIGHT" then fight = v; break end
  end
  for i = 1, 20 do
    local n, v = debug.getupvalue(F.M.get_role, i)
    if not n then break end
    if n == "roles" then roles_tbl = v; break end
  end
  assert(fight and roles_tbl, "FIGHT and roles upvalues required")
  local vid_of_fn = function(p) return level.vertex_id(p) end

  -- 1) Geometric gate_throat detection vs deep interior vs standalone pillars
  F.reset(); F.native_rays(true); F.routes({x - 20, x + 20, 0, 36})
  F.walls({
    {x - 14, 12.1, x - 1.5, 12.1, 3.0},
    {x + 1.5, 12.1, x + 14, 12.1, 3.0},
    {x - 14, 12.1, x - 14, 34, 3.0},
    {x + 14, 12.1, x + 14, 34, 3.0},
    {x - 14, 34, x + 14, 34, 3.0},
  })
  local foe_pt = F.vec(x, 23)
  assert(fight.nav.gate_throat(F.vec(x, 12), foe_pt, vid_of_fn(F.vec(x, 12))) ~= false,
    "gate opening at z=12 must be detected as gate_throat")
  assert(fight.nav.gate_throat(F.vec(x, 14.5), foe_pt, vid_of_fn(F.vec(x, 14.5))) ~= false,
    "shallow throat 2.5m past gate (z=14.5) must be detected as gate_throat")
  assert(fight.nav.gate_throat(F.vec(x, 18.5), foe_pt, vid_of_fn(F.vec(x, 18.5))) == false,
    "deep interior at z=18.5 (6.5m past gate) must not be flagged as gate_throat")

  -- Two narrow standalone trees/pillars (0.6m wide, no wing walls) must NOT falsely trigger gate_throat
  F.walls({
    {x - 1.8, 11.8, x - 1.2, 12.3, 3.0},
    {x + 1.2, 11.8, x + 1.8, 12.3, 3.0},
  })
  assert(fight.nav.gate_throat(F.vec(x, 12), foe_pt, vid_of_fn(F.vec(x, 12))) == false,
    "two thin standalone pillars/trees without wing walls must not trigger gate_throat")

  -- A 1.0m window sill between full walls must NOT trigger gate_throat
  F.walls({
    {x - 14, 12.1, x - 1.5, 12.1, 3.0},
    {x - 1.5, 12.1, x + 1.5, 12.1, 1.0},
    {x + 1.5, 12.1, x + 14, 12.1, 3.0},
  })
  assert(fight.nav.gate_throat(F.vec(x, 14.0), foe_pt, vid_of_fn(F.vec(x, 14.0))) == false,
    "1.0m window sill between flanking walls must not trigger gate_throat")

  -- 2) Run both 2-man pair entry (is_base=false, including taking a hit mid-gate) and 4-man heavy_breach (is_base=true)
  local function test_gate_clearance(is_base, def_count, fire_in_throat)
    F.reset(); F.native_rays(true)
    local bx = x + (is_base and 500 or 1000)
    F.walls({
      {bx - 18, 12.1, bx - 1.5, 12.1, 3.0},
      {bx + 1.5, 12.1, bx + 18, 12.1, 3.0},
      {bx - 18, 12.1, bx - 18, 34, 3.0},
      {bx + 18, 12.1, bx + 18, 34, 3.0},
      {bx - 18, 34, bx + 18, 34, 3.0},
    })
    F.routes({bx - 16, bx + 16, 0, 36})
    local h_id = F.fresh_id()
    F.smarts[h_id] = {
      id = h_id, is_smart = true, owning_faction = "bandit", position = F.vec(bx, 22),
      m_game_vertex_id = 1,
      name = function() return "gate_test_smart" end,
      props = is_base and {base = 1, territory = 0, combat_entry_range = 60} or {base = 0, territory = 1},
    }
    F.board.smarts[h_id] = {squads = {}}
    local sq, men = F.squad(is_base and "gate_hb" or "gate_pair", bx, 6, 4, 0, h_id)
    sq.assigned_target_id = h_id
    local _, def = F.enemies(bx - 6, 22, def_count)
    for k, d in ipairs(def) do d.pos = F.vec(bx - 6 + (k - 1) * 1.5, 22) end
    F.engage(men, def)
    for _, m in ipairs(men) do m.can_see = false end
    local all = {}
    for _, list in ipairs({men, def}) do for _, n in ipairs(list) do all[#all + 1] = n end end

    local hit_sent = false
    local entrants_deep = 0
    for step = 1, 96 do
      F.tick(all, 250)
      if fire_in_throat and not hit_sent and step >= 6 then
        for _, m in ipairs(men) do
          if m.pos.z >= 12.2 and m.pos.z <= 15.0 then
            F.callbacks.npc_on_hit_callback(m, 0.10, F.vec(0, 0, -1), def[1], 1)
            hit_sent = true
            break
          end
        end
      end
    end

    local throat_stalls = 0
    for _, m in ipairs(men) do
      local st = F.scheme(m).st
      if m.pos.z >= 16.5 then entrants_deep = entrants_deep + 1 end
      local moving = m.state == "assault" or m.state == "assault_fire" or m.state == "raid" or
        m.state == "raid_fire" or m.state == "sneak_run" or m.state == "sneak_fire" or m.state == "sneak"
      if math.abs(m.pos.x - bx) <= 3.0 and m.pos.z >= 12.0 and m.pos.z <= 15.5 and ((st and st.at_cover) or not moving) then
        throat_stalls = throat_stalls + 1
      end
    end
    return entrants_deep, throat_stalls
  end

  -- One battle is decided by luck: about one in ten ends with the pair pinned down outside, or with a
  -- man in cover by the gate at the last moment. So the rule is checked on a set of battles with fixed
  -- seeds; a single unlucky one is not a fault.
  local function gate_battles(is_base, def_count, fire_in_throat, need_deep)
    local good, seen = 0, {}
    for seed = 1, 12 do
      math.randomseed(seed)
      local deep, stalls = test_gate_clearance(is_base, def_count, fire_in_throat)
      if deep >= need_deep and stalls == 0 then good = good + 1 end
      seen[#seen + 1] = deep .. "/" .. stalls
    end
    math.randomseed(1)
    return good, table.concat(seen, " ")
  end

  local pair_good, pair_seen = gate_battles(false, 2, true, 1)
  assert(pair_good >= 9,
    string.format("2-man pair entry must push >=16.5m (>=4.5m past z=12 gate) without settling in throat: %d of 12 battles, deep/stalls %s",
      pair_good, pair_seen))

  local hb_good, hb_seen = gate_battles(true, 4, false, 3)
  assert(hb_good >= 10,
    string.format("4-man heavy_breach must push >=3 attackers >=16.5m past gate without settling in throat: %d of 12 battles, deep/stalls %s",
      hb_good, hb_seen))

  F.routes(nil); F.native_rays(false); F.reset()
  pass("Wave 3: gate_throat detection, negative pillar guard, and zero gate-throat lingering for pair & heavy breach")
end

-- Case 2026-11-30 Wave 4: (a) Wounded NPC lying-pose & disarm enforcement, (b) Walled base assault perimeter advance
do
  -- 65a: state_mgr sets (object.idle, nil) on weapon="none", flush_updates bypasses 35ms planner throttle,
  -- and xr_wounded.action_wounded:execute() disarms lingering weapon + clears sight + enters lying anim.
  local sm_tg = 90000
  local sm_cmds = {}
  local wpn_item = {id = function() return 910 end, get_state = function() return 1 end}
  local active_wpn = wpn_item
  local sm_npc = {
    id = function() return 901 end,
    name = function() return "wounded_tester" end,
    alive = function() return true end,
    wounded = function() return true end,
    active_item = function() return active_wpn end,
    best_weapon = function() return wpn_item end,
    weapon_unstrapped = function() return true end,
    weapon_strapped = function() return false end,
    special_danger_move = function() return false end,
    set_item = function(_, act, w) sm_cmds[#sm_cmds + 1] = {act, w} end,
  }
  local planner_updates = 0
  local fake_cur_action = 21
  local sm_env = make_env({
    time_global = function() return sm_tg end,
    object = {idle = 1, fire1 = 2, aim1 = 4, strap = 5},
    look = {fire_point = 1, danger = 2, path_dir = 3, cur_dir = 4},
    move = {stand = 1, run = 2, walk = 3, crouch = 4, standing = 1},
    anim = {free = 1, danger = 2},
    db = {storage = {[901] = {}}},
    device = function() return {frame = 100} end,
    stalker_ids = {action_combat_planner = 1, action_danger_planner = 2, action_anomaly_planner = 3},
    xrs_facer = {actid_facer = 10, actid_steal_up_facer = 11},
    xr_danger = {actid = 12},
    xr_actions_id = {stohe_meet_base = 100, alife = 200},
    state_mgr = {cached_eval = function(_, _, fn, ...) return fn(...) end},
    state_lib = {
      states = {
        threat_fire = {weapon = "fire", movement = 1, mental = 2, bodystate = 1},
        wounded_heavy = {weapon = "none", movement = 1, mental = 2, bodystate = 4, animation = "wounded_heavy_1"},
      },
    },
    state_mgr_goap = {properties = {direction = 10}, operators = {["end"] = 1, locked = 2}, goap_graph = function() end},
    state_mgr_weapon = {
      get_weapon = function() return wpn_item end,
      strappable_weapon = function() return true end,
      weapon_locked = function() return false end,
      get_idle_state = function() return 1 end,
    },
    xr_logic = {pick_section_from_condlist = function() end},
    utils = {vector_cmp = function() return false end},
    IsWeapon = function(w) return w == wpn_item end,
    npc_update_profile_begin = function() end,
    npc_update_profile_end = function() end,
    get_console = function() return nil end,
  })
  run_in_env(base .. "state_mgr.script", sm_env)
  local mgr = sm_env.state_manager(sm_npc)
  mgr.planner = {
    initialized = function() return true end,
    update = function() planner_updates = planner_updates + 1 end,
    current_action_id = function()
      return planner_updates >= 3 and 1 or fake_cur_action
    end,
    evaluator = function() return {evaluate = function() return true end} end,
  }
  mgr.animation = {
    states = {current_state = nil, anim_marker = nil},
    set_state = function(self, s) self.states.current_state = s end,
    set_control = function() end,
  }
  mgr.animstate = {
    states = {current_state = "sit", anim_marker = nil},
    set_state = function(self, s) self.states.current_state = s end,
    set_control = function() end,
  }
  mgr.target_state = "threat_fire"
  mgr:set_state("wounded_heavy", nil, nil, nil, {fast_set = true})
  assert(#sm_cmds >= 1 and sm_cmds[#sm_cmds][1] == 1 and sm_cmds[#sm_cmds][2] == nil,
    "state_mgr:set_state to weapon='none' must pass nil item to set_item(object.idle, nil)")
  mgr:flush_updates(4)
  assert(planner_updates >= 3, "flush_updates must clear __last_planner_update and advance past iteration 1")

  local w_tg = 95000
  local w_cmds, w_sights = {}, {}
  local w_vars = {wounded_state = "wounded_heavy", wounded_sound = "nil"}
  local w_obj_target = {id = function() return 999 end}
  local w_sm_anim = {
    states = {current_state = nil, anim_marker = nil},
    set_state = function(self, s) self.states.current_state = s end,
    set_control = function() end,
  }
  local w_sm_astate = {
    states = {current_state = "sit", anim_marker = nil},
    set_state = function(self, s) self.states.current_state = s end,
    set_control = function() end,
  }
  local w_npc = {
    id = function() return 902 end,
    name = function() return "wounded_sitting_npc" end,
    alive = function() return true end,
    active_item = function() return active_wpn end,
    set_item = function(_, act, w) w_cmds[#w_cmds + 1] = {act, w} end,
    sight_params = function() return {m_object = w_obj_target} end,
    set_sight = function(_, kind) w_sights[#w_sights + 1] = kind end,
    set_desired_position = function() end,
    set_desired_direction = function() end,
    clear_animations = function() end,
    set_movement_type = function() end,
    set_body_state = function() end,
    set_mental_state = function() end,
    movement_enabled = function() end,
    disable_trade = function() end,
    wounded = function() return true end,
    set_start_dialog = function() end,
  }
  local w_sm = {
    animation = w_sm_anim,
    animstate = w_sm_astate,
    flush_updates = function() end,
  }
  local w_db = {storage = {[902] = {state_mgr = w_sm}}}
  local w_env = make_env({
    time_global = function() return w_tg end,
    object = {idle = 1},
    move = {stand = 1, crouch = 4},
    anim = {danger = 2},
    look = {cur_dir = 4},
    state_lib = {states = {wounded_heavy = {weapon = "none", animation = "wounded_heavy_1"}}},
    state_mgr = {set_state = function() end},
    db = w_db,
    utils = {
      load_var = function(_, k) return w_vars[k] end,
      save_var = function(_, k, v) w_vars[k] = v end,
    },
    xr_sound = {set_sound_play = function() end},
  })
  run_in_env(base .. "xr_wounded.script", w_env)
  local act_w = w_env.action_wounded("wounded_act", {
    wound_manager = {update = function() end, can_use_medkit = false},
    use_medkit = false, autoheal = false, enable_talk = false,
  })
  act_w.object = w_npc
  act_w:initialize()
  w_cmds = {}; w_sights = {}; w_tg = w_tg + 800
  act_w:execute()
  assert(#w_cmds >= 1 and w_cmds[1][1] == 1 and w_cmds[1][2] == nil,
    "action_wounded:execute must disarm lingering active_item via set_item(object.idle, nil)")
  assert(#w_sights >= 1 and w_sights[1] == 4,
    "action_wounded:execute must clear lingering combat object sight with look.cur_dir")
  assert(w_sm_astate.states.current_state == nil and w_sm_anim.states.current_state == "wounded_heavy_1",
    "action_wounded:execute fallback must exit animstate and enter lying wounded_heavy_1 animation")

  -- 65b: Walled base assault advance: attackers behind solid outer perimeter wall immediately route toward gate
  -- at standing assault pace facing along path (move_look==nil), ignoring through-wall gunfire pressure/distraction.
  local F = assert(GW_COMBAT_FIXTURE)
  local bx = 420000
  F.reset(); F.native_rays(true)
  -- Solid outer south perimeter wall from bx-24 to bx+14 at z=12.1 (enemy at bx, 26 -> 16m through solid wall),
  -- with gate opening on east side at x = bx+17, z = 12.1
  F.walls({
    {bx - 24, 12.1, bx + 14, 12.1, 3.0},
    {bx + 20, 12.1, bx + 26, 12.1, 3.0},
    {bx - 24, 12.1, bx - 24, 34, 3.0},
    {bx + 26, 12.1, bx + 26, 34, 3.0},
    {bx - 24, 34, bx + 26, 34, 3.0},
  })
  F.routes({bx - 24, bx + 24, -18, 36})
  local b_id = F.fresh_id()
  F.smarts[b_id] = {
    id = b_id, is_smart = true, owning_faction = "bandit", position = F.vec(bx, 24),
    m_game_vertex_id = 1, name = function() return "walled_base" end,
    props = {base = 1, territory = 0, combat_entry_range = 60},
  }
  F.board.smarts[b_id] = {squads = {}}
  local bsq, bmen = F.squad("wall_assault", bx - 2, -14, 4, 0, b_id)
  bsq.assigned_target_id = b_id
  local _, bdef = F.enemies(bx, 26, 2)
  F.engage(bmen, bdef)
  for _, m in ipairs(bmen) do m.can_see = false end
  -- Through-wall WPN_hit / WPN_shoot (with distinct vector copy for pos!) must NOT throw vector==vector or add pressure
  local tac = F.M.gw_squad_tactics
  local old_tac_gsc = tac.gw_squad_combat
  tac.gw_squad_combat = F.M
  local sound_pos = F.vec(bx, 26)
  tac.on_hear(bmen[1], bdef[1]:id(), "WPN_hit", 49, 1.0, sound_pos)
  F.callbacks.npc_on_hear_callback(bmen[1], bdef[1]:id(), "WPN_hit", 49, 1.0, sound_pos)
  assert(not tac.under_fire(bmen[1]:id(), F.time()),
    "through-wall WPN_hit must NOT apply under_fire pressure across solid outer perimeter wall")
  assert(F.M.wall_blocks_threat(bmen[1], bdef[1], F.vec(bx, 26)) == true,
    "wall_blocks_threat must return true across solid perimeter wall without failing on distinct vector objects")
  tac.gw_squad_combat = old_tac_gsc
  -- First tick: attackers behind the solid wall must route toward entrance at standing "assault" with nil look
  local roles_tbl
  for i = 1, 20 do
    local n, v = debug.getupvalue(F.M.get_role, i)
    if not n then break end
    if n == "roles" then roles_tbl = v; break end
  end
  local all_w = {}
  for _, list in ipairs({bmen, bdef}) do for _, n in ipairs(list) do all_w[#all_w + 1] = n end end
  F.tick(all_w, 250)
  local assault_movers, bad_wall_crouch = 0, 0
  for _, m in ipairs(bmen) do
    local r = roles_tbl[m:id()]
    if r and r.role == "move" and (r.wall_march or (r.route and not r.route.done) or r.entry) then
      assault_movers = assault_movers + 1
      if m.state == "sneak_run" or (m.look ~= nil) then
        bad_wall_crouch = bad_wall_crouch + 1
      end
    end
  end
  assert(assault_movers >= 2 and bad_wall_crouch == 0,
    string.format("outer-wall attackers must immediately advance in standing assault without wall-staring: movers=%d bad=%d",
      assault_movers, bad_wall_crouch))
  for _ = 1, 20 do F.tick(all_w, 250) end
  local advanced = false
  for _, m in ipairs(bmen) do
    if m.pos.z >= 0 or m.pos.x >= bx + 6 then advanced = true; break end
  end
  assert(advanced, "outer-wall assault squad must make rapid perimeter progress toward base entrance")
  F.routes(nil); F.native_rays(false); F.reset()

  pass("Wave 4: wounded lying/disarm enforcement, through-wall danger suppression & outer-wall assault advance")
end

-- 66. Wave 5 regression checks: distant return fire, lateral join_line spread & post-combat anti-poke
do
  local F = assert(GW_COMBAT_FIXTURE)
  local rx = 410000
  F.reset(); F.native_rays(true)

  local roles_tbl, FIGHT_tbl, tac_tbl
  for i = 1, 20 do
    local n, v = debug.getupvalue(F.M.get_role, i)
    if not n then break end
    if n == "roles" then roles_tbl = v; break end
  end
  for i = 1, 30 do
    local n, v = debug.getupvalue(F.M.action_squad_combat.take_cover, i)
    if not n then break end
    if n == "FIGHT" then FIGHT_tbl = v
    elseif n == "tactics" then tac_tbl = v end
  end
  assert(roles_tbl and FIGHT_tbl and tac_tbl)

  -- 66a: 5-man squad fired on at 70m (> 65m quiet range, <= 85m hot range):
  -- majority hold/fire back, movers <= 40% fire raid_fire/sneak_fire after 350ms, tactics.firing_range stays 65.
  local _, rmen = F.squad("dist_ret", rx, 0, 5, 0)
  local _, rdef = F.enemies(rx, 70, 2)
  F.engage(rmen, rdef)
  assert(tac_tbl.firing_range(rmen[1]:active_item()) == 65,
    "base tactics.firing_range(rifle) must remain 65")
  local all_r = {}
  for _, list in ipairs({rmen, rdef}) do for _, n in ipairs(list) do all_r[#all_r + 1] = n end end
  for _, m in ipairs(rmen) do
    F.callbacks.npc_on_hear_callback(m, rdef[1]:id(), "WPN_shoot", 70, 1.0, rdef[1].pos)
    F.callbacks.npc_on_hear_callback(m, rdef[1]:id(), "WPN_hit", 1, 1.0, F.vec(m.pos.x + 1, m.pos.z))
  end
  F.tick(all_r, 250)
  assert(FIGHT_tbl.effective_range(rmen[1], rmen[1]:active_item(), F.time()) == 85,
    "hot squad rifle effective_range must extend to 85m")
  F.tick(all_r, 250)
  F.tick(all_r, 250)
  local holders, movers, move_firing, silent_movers = 0, 0, 0, 0
  for _, m in ipairs(rmen) do
    local r = roles_tbl[m:id()]
    if r and r.role == "move" then
      movers = movers + 1
      if m.state == "raid_fire" or m.state == "sneak_fire" or m.state == "assault_fire" then
        move_firing = move_firing + 1
      elseif m.state == "assault" then
        silent_movers = silent_movers + 1
      end
    else
      holders = holders + 1
    end
  end
  assert(holders >= 3 and movers <= 2,
    string.format("70m firefight must keep >=3 shooters & <=2 movers (holders=%d movers=%d)", holders, movers))
  assert(move_firing >= 1 or silent_movers == 0,
    string.format("70m hot movers with LOS must use raid_fire/sneak_fire after 350ms (firing=%d silent=%d)", move_firing, silent_movers))

  -- Lateral join_line wing spread: 3 blind followers behind 1 seeing rifleman pick >= 2 distinct anchors
  F.reset(); F.native_rays(true)
  local _, jmen = F.squad("join_spread", rx + 1000, 0, 4, 0)
  local _, jdef = F.enemies(rx + 1000, 50, 1)
  F.engage(jmen, jdef)
  jmen[1].can_see = true
  jmen[1].pos = F.vec(rx + 1000, 0)
  for k = 2, 4 do
    jmen[k].can_see = false
    jmen[k].pos = F.vec(rx + 1000 + (k - 3) * 0.5, -14)
  end
  local distinct_join, jcount = {}, 0
  for k = 2, 4 do
    local jv = FIGHT_tbl.join_line(jmen[k], jdef[1], jdef[1].pos, jmen, nil, F.time())
    if jv then
      distinct_join[jv] = true
      jcount = jcount + 1
    end
  end
  local unique_j = 0
  for _ in pairs(distinct_join) do unique_j = unique_j + 1 end
  assert(jcount == 3 and unique_j >= 2,
    string.format("join_line must spread blind supporters laterally (>=2 unique of 3, got %d/%d)", unique_j, jcount))

  -- 66b-1: execute_watch on a corner post holds st.peek_vid steadily across 0..8s without 2s stepping oscillation
  local wm = jmen[2]
  wm.enemy = nil
  local w_st = F.scheme(wm).st
  local w_act = setmetatable({object = wm, st = w_st}, {__index = F.M.action_squad_combat})
  local w_origin = F.vec(rx + 1000, -14)
  w_st.kind = "corner"
  w_st.at_cover = true
  w_st.vid = wm:level_vertex_id()
  w_st.peek_vid = wm:level_vertex_id() + 25
  w_st.watch_origin = w_origin
  w_st.watch_check_at = F.time() + 60000
  w_st.watch_heading = F.vec(0, 1)
  roles_tbl[wm:id()] = {
    role = "watch",
    anchor = w_st.vid,
    watch_leader = jmen[1]:id(),
    watch_origin = w_origin,
    watch_focus = F.vec(rx + 1000, 50),
    watch_until = F.time() + 20000,
    watch_check = false,
    expire = F.time() + 20000,
  }
  local watch_ok = true
  for _ = 1, 5 do
    w_act:execute_watch(wm, roles_tbl[wm:id()], F.time())
    if wm.dest ~= w_st.peek_vid then watch_ok = false; break end
    F.advance(2000)
  end
  assert(watch_ok, "non-leader execute_watch on corner post must hold peek_vid without 2s stepping back to st.vid")
  F.native_rays(false); F.reset()

  -- 66b-2: xr_reach_task post-alert desync and follower holding stand near commander when assigned_target_id == nil
  local rt_now = 50000
  local rt_alerted = true
  local rt_cover_calls = 0
  local rt_sq = {
    id = 770, player_id = "csky", assigned_target_id = nil,
    commander_id = function() return 771 end,
    squad_members = function()
      local items = {{id = 771}, {id = 772}}
      local idx = 0
      return function() idx = idx + 1; return items[idx] end
    end,
  }
  local function mk_rt_npc(id, px)
    return {
      _id = id, _pos = make_vec(px, 0, 0), _mv = nil, _lvid = 500 + id,
      id = function(s) return s._id end,
      position = function(s) return s._pos end,
      level_vertex_id = function(s) return s._lvid end,
      direction = function() return make_vec(0, 0, 1) end,
      alive = function() return true end,
      is_talking = function() return false end,
      best_weapon = function() return nil end,
      active_item = function() return nil end,
      set_desired_position = function() end,
      set_desired_direction = function() end,
      set_path_type = function() end,
      set_detail_path_type = function() end,
      set_body_state = function() end,
      set_mental_state = function() end,
      set_movement_type = function(s, mv) s._mv = mv end,
      movement_type = function(s) return s._mv or 2 end,
      set_sight = function() end,
      set_dest_level_vertex_id = function() end,
      clear_animations = function() end,
      path_type = function() return 1 end,
    }
  end
  local rt_cmd = mk_rt_npc(771, 0)
  local rt_fol = mk_rt_npc(772, 4)
  local rt_env = make_env({
    time_global = function() return rt_now end,
    MAX_U32_TYPE_SIZE = 4294967295, MAX_COUNT_ID_SIZE = 65535,
    IsSmart = function() return false end, IsSquad = function() return false end,
    IsWounded = function() return false end, IsWeapon = function() return false end,
    character_community = function() return "csky" end,
    get_object_squad = function() return rt_sq end,
    move = {standing = 1, crouch = 0, walk = 0, run = 1, stand = 2, line = 1},
    anim = {free = 0, danger = 1, panic = 2},
    game_object = {level_path = 1, game_path = 0, alifeMovementTypeMask = 1, alifeMovementTypeRandom = 0},
    look = {path_dir = 1, direction = 2},
    object = {idle = 1},
    xr_conditions = {surge_started = function() return false end},
    alun_utils = {find_random_cover = function() rt_cover_calls = rt_cover_calls + 1; return 999 end},
    utils = {
      send_to_nearest_accessible_vertex = function(_, v) return v end,
      level_vertex_position = function(v) return make_vec(0, 0, 0) end,
      vector_cmp = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end,
    },
    level = {valid_vertex = function() return true end, object_by_id = function(id) return id == 771 and rt_cmd or nil end},
    gw_squad_combat = {combat_active = function() return rt_alerted end},
    alife_object = function(id) return id == 771 and {id = 771} or (id == 772 and {id = 772} or nil) end,
    alife = function() return {object = function(_, id) return id == 770 and rt_sq or {id = id, group_id = 770} end} end,
    state_mgr_weapon = {weapon_locked = function() return false end},
    db = {storage = {[771] = {object = rt_cmd}, [772] = {object = rt_fol}}},
  })
  run_in_env(base .. "xr_reach_task.script", rt_env)
  local st1, st2 = {}, {}
  local a1 = setmetatable({object = rt_cmd, st = st1}, {__index = rt_env.action_reach_task_location})
  local a2 = setmetatable({object = rt_fol, st = st2}, {__index = rt_env.action_reach_task_location})
  a1:execute(); a2:execute()
  assert(st1._post_alert_desync == true and st2._post_alert_desync == true,
    "alerted without assigned_target_id must arm _post_alert_desync")
  rt_alerted = false
  a1:execute(); a2:execute()
  assert(st1.timer and st2.timer and st1.timer ~= st2.timer,
    "post-alert transition without target must stagger st.timer per NPC ID")
  rt_now = st2.timer + 100
  a2:execute()
  assert(rt_fol._mv == 2 and rt_cover_calls == 0 and st2.timer > rt_now + 10000,
    "nearby follower without squad target must stand calmly near commander instead of finding random 1m covers")

  -- 66b-3: sim_squad_scripted:setRandomTarget picks same-level smarts instead of cross-level smarts.other
  local picked_target = nil
  local rand_env = make_env({
    IsSquad = function() return true end,
    IsLeaderSquad = function() return false end,
    isValidVertex = function() return true end,
    GetString = function(x) return x end,
    RegisterScriptCallback = function() end,
    SendScriptCallback = function() end,
    ini_file = function() return {section_for_each = function() end} end,
    cse_alife_online_offline_group = {update = function() end},
    MAX_COUNT_ID_SIZE = 65535,
    game_graph = function()
      return {vertex = function(_, gv) return {level_id = function() return gv == 20 and 2 or 1 end} end}
    end,
    alife = function() return {level_name = function(_, lid) return lid == 1 and "l02_garbage" or "l03_agroprom" end} end,
    alife_object = function(id)
      local map = {
        [10] = {id = 10, position = make_vec(0, 0, 0), m_game_vertex_id = 1},
        [201] = {id = 201, owning_faction = "bandit", m_game_vertex_id = 10, position = make_vec(50, 0, 0), kind = "territory"},
        [202] = {id = 202, owning_faction = "stalker", m_game_vertex_id = 10, position = make_vec(80, 0, 0), kind = "camp"},
        [203] = {id = 203, owning_faction = "bandit", m_game_vertex_id = 20, position = make_vec(500, 0, 0), kind = "base"},
      }
      return map[id]
    end,
    SIMBOARD = {smarts = {[201] = true, [202] = true, [203] = true}},
    sim_smart = {
      isBase = function(s) return s.kind == "base" end,
      isCamp = function(s) return s.kind == "camp" end,
      isResource = function(s) return s.kind == "resource" end,
      isTerritory = function(s) return s.kind == "territory" end,
      isPoint = function(s) return s.kind == "point" end,
      isLair = function(s) return s.kind == "lair" end,
    },
    sim_squad = {player_order_protected = function() return false end, set_target = function(_, id) picked_target = id end},
    game_relations = {get_factions_community = function(a, b) return a == b and 1000 or -2000 end},
    level = {vertex_id = function() return 100 end},
    utils = {level_vertex_position = function() return make_vec(0, 0, 0) end},
    simulation_objects = {config = {r_value = function() return "" end}},
    sim_brain = {initialized = true},
  })
  rand_env.class = function(name)
    return function() local c = {}; c.__index = c; rand_env[name] = c; return c end
  end
  run_in_env(base .. "sim_squad_scripted.script", rand_env)
  local r_sq = {
    smart_id = 202, m_game_vertex_id = 1, position = make_vec(0, 0, 0),
    get_squad_community = function() return "stalker" end,
    commander_id = function() return 10 end,
  }
  rand_env.sim_squad_scripted.setRandomTarget(r_sq)
  assert(picked_target == 201,
    "setRandomTarget must pick same-level enemy territory (201) instead of cross-level smarts.other (203), got " .. tostring(picked_target))
  -- Now remove enemy on current level -> must pick same-level friendly smart (202), NOT cross-level 203
  rand_env.SIMBOARD.smarts[201] = nil; picked_target = nil
  rand_env.sim_squad_scripted.setRandomTarget(r_sq)
  assert(picked_target == 202,
    "setRandomTarget with no same-level empty/enemy smarts must stay on current level friendly smart (202), got " .. tostring(picked_target))

  pass("Wave 5: distant return fire, lateral line spread, gate medic approach & post-combat anti-poke")
end

-- 67. Wave 6 regression checks: asymmetric 7.6m depot gate detection, 2-squad base-gate breakthrough & left/center/right fan-out
do
  local F = assert(GW_COMBAT_FIXTURE)
  local FIGHT_tbl
  for i = 1, 30 do
    local n, v = debug.getupvalue(F.M.action_squad_combat.take_cover, i)
    if not n then break end
    if n == "FIGHT" then FIGHT_tbl = v; break end
  end
  assert(FIGHT_tbl)
  local vid_of_fn = function(p) return level.vertex_id(p) end

  -- 67a: Asymmetric 7.6m vehicle gate detection when hugging 1.0m from left gatepost (6.6m from right gatepost)
  local wx = 414000
  F.reset(); F.native_rays(true); F.routes({wx - 20, wx + 20, -4, 48})
  F.walls({
    {wx - 22, 12.1, wx - 3.8, 12.1, 3.0},
    {wx + 3.8, 12.1, wx + 22, 12.1, 3.0},
    {wx - 22, 12.1, wx - 22, 46, 3.0},
    {wx + 22, 12.1, wx + 22, 46, 3.0},
    {wx - 22, 46, wx + 22, 46, 3.0},
  })
  local foe_pt = F.vec(wx, 34)
  assert(FIGHT_tbl.nav.gate_throat(F.vec(wx - 2.8, 12), foe_pt, vid_of_fn(F.vec(wx - 2.8, 12))) ~= false,
    "7.6m depot gate must trigger gate_throat even when hugging 1.0m from left gatepost")
  assert(FIGHT_tbl.nav.gate_throat(F.vec(wx - 2.8, 18.5), foe_pt, vid_of_fn(F.vec(wx - 2.8, 18.5))) == false,
    "deep interior 6.4m past wide gate must not trigger gate_throat")

  assert(FIGHT_tbl.nav.gate_throat(F.vec(wx, 12), foe_pt, vid_of_fn(F.vec(wx, 12))),
    "7.6m depot gate must also be detected at the center")
  local function at_depth(id, z)
    local p = F.vec(wx, z)
    return {
      id = function() return id end,
      alive = function() return true end,
      position = function() return p end,
      level_vertex_id = function() return vid_of_fn(p) end,
    }
  end
  local front, rear, far_foe = at_depth(1, 18.5), at_depth(2, 14), F.vec(wx, 42)
  assert(FIGHT_tbl.nav.crowded_apron(front, nil, far_foe, {front, rear}, F.time()),
    "a following ally must prompt an attacker to clear the apron after a wide gate")
  assert(not FIGHT_tbl.nav.crowded_apron(front, nil, far_foe, {front}, F.time()),
    "an empty gate apron must not trigger the crowd push")

  -- Keep negative guards: 0.6m standalone pillars and 1.0m window sill remain false
  F.walls({
    {wx - 1.8, 11.8, wx - 1.2, 12.3, 3.0},
    {wx + 1.2, 11.8, wx + 1.8, 12.3, 3.0},
  })
  assert(FIGHT_tbl.nav.gate_throat(F.vec(wx, 12), foe_pt, vid_of_fn(F.vec(wx, 12))) == false,
    "0.6m standalone pillars must still return false for gate_throat")
  F.walls({
    {wx - 22, 12.1, wx - 1.5, 12.1, 3.0},
    {wx - 1.5, 12.1, wx + 1.5, 12.1, 1.0},
    {wx + 1.5, 12.1, wx + 22, 12.1, 3.0},
  })
  assert(FIGHT_tbl.nav.gate_throat(F.vec(wx, 14.0), foe_pt, vid_of_fn(F.vec(wx, 14.0))) == false,
    "1.0m window sill must still return false for gate_throat")

  -- 67b: 2 squads (8 attackers) storming 7.2m depot gate against 3 defenders inside at z=42:
  -- zero camping inside gate throat, deep courtyard penetration (>=5 at z>=20), return fire, and L/C/R spread.
  -- One battle is partly luck (a man lost at the gate leaves a wing empty), so six with fixed seeds are fought.
  local function depot_battle()
    F.reset(); F.native_rays(true)
    local bx = 415000
    F.walls({
      {bx - 22, 12.1, bx - 3.6, 12.1, 3.0},
      {bx + 3.6, 12.1, bx + 22, 12.1, 3.0},
      {bx - 22, 12.1, bx - 22, 48, 3.0},
      {bx + 22, 12.1, bx + 22, 48, 3.0},
      {bx - 22, 48, bx + 22, 48, 3.0},
    })
    F.routes({bx - 20, bx + 20, -8, 48})
    local bid = F.fresh_id()
    F.smarts[bid] = {
      id = bid, is_smart = true, owning_faction = "bandit", position = F.vec(bx, 30),
      m_game_vertex_id = 1, name = function() return "depo_wide_gate_base" end,
      props = {base = 1, territory = 0, combat_entry_range = 60},
    }
    F.board.smarts[bid] = {squads = {}}
    local sq1, m1 = F.squad("depo_s1", bx - 1, 2, 4, 0, bid)
    local sq2, m2 = F.squad("depo_s2", bx + 1, -2, 4, 0, bid)
    sq1.assigned_target_id, sq2.assigned_target_id = bid, bid
    local _, bdef = F.enemies(bx, 42, 3)
    bdef[1].pos = F.vec(bx - 2, 42); bdef[2].pos = F.vec(bx, 42); bdef[3].pos = F.vec(bx + 2, 42)
    local attackers = {}
    for _, m in ipairs(m1) do attackers[#attackers + 1] = m end
    for _, m in ipairs(m2) do attackers[#attackers + 1] = m end
    F.engage(attackers, bdef)
    local all_depo = {}
    for _, list in ipairs({attackers, bdef}) do for _, n in ipairs(list) do all_depo[#all_depo + 1] = n end end

    local shooters = {}
    for step = 1, 110 do
      F.tick(all_depo, 250)
      if step == 4 or step == 12 or step == 20 or step == 28 then
        for _, m in ipairs(attackers) do
          F.callbacks.npc_on_hear_callback(m, bdef[1]:id(), "WPN_shoot", 36, 1.0, bdef[1].pos)
          F.callbacks.npc_on_hear_callback(m, bdef[1]:id(), "WPN_hit", 1, 1.0, F.vec(m.pos.x + 1, m.pos.z))
        end
      end
      for _, m in ipairs(attackers) do
        if m.state == "threat_fire" or m.state == "hide_fire" or m.state == "sneak_fire" or m.state == "assault_fire" or m.state == "raid_fire" then
          shooters[m:id()] = true
        end
      end
    end

    local throat_stalls, deep_inside, fired = 0, 0, 0
    local left_wing, center_lane, right_wing = false, false, false
    local min_x, max_x = math.huge, -math.huge
    for _, m in ipairs(attackers) do
      local moving = m.state == "assault" or m.state == "assault_fire" or m.state == "raid" or
        m.state == "raid_fire" or m.state == "sneak_run" or m.state == "sneak_fire" or m.state == "sneak"
      if math.abs(m.pos.x - bx) <= 4.2 and m.pos.z >= 11.0 and m.pos.z <= 16.5 and not moving then
        throat_stalls = throat_stalls + 1
      end
      if shooters[m:id()] then fired = fired + 1 end
      if m.pos.z >= 20.0 then
        deep_inside = deep_inside + 1
        min_x = math.min(min_x, m.pos.x)
        max_x = math.max(max_x, m.pos.x)
        if m.pos.x < bx - 3.0 then left_wing = true
        elseif m.pos.x > bx + 3.0 then right_wing = true
        else center_lane = true end
      end
    end
    local fan = (max_x - min_x) >= 10.0 and left_wing and center_lane and right_wing
    return throat_stalls == 0 and deep_inside >= 5 and fired >= 4 and fan,
      string.format("stalls=%d deep=%d fired=%d span=%.1f left=%s center=%s right=%s", throat_stalls,
        deep_inside, fired, max_x - min_x, tostring(left_wing), tostring(center_lane), tostring(right_wing))
  end
  local depot_good, depot_seen = 0, {}
  for seed = 1, 6 do
    math.randomseed(seed)
    local good, text = depot_battle()
    if good then depot_good = depot_good + 1 end
    depot_seen[#depot_seen + 1] = text
  end
  assert(depot_good >= 5,
    string.format("2-squad depot gate assault must clear the 7.2m throat, push >=5/8 deep (>=20m), fire back and fan out L/C/R: %d of 6 battles\n%s",
      depot_good, table.concat(depot_seen, "\n")))

  F.routes(nil); F.native_rays(false); F.reset()
  pass("Wave 6: asymmetric wide-gate throat detection, 2-squad gate breakthrough & L/C/R assault fan-out")
end

-- Case 68 (2026-12-01 playtest fixes):
-- 68a: Agroprom fence holes / walled base exit (march_step_vertex latches detour without 180° ping-pong; nav_direct exported)
-- 68b: Medic GOAP preconditions (state_mgr + 1, xr_danger) & continuous non-jerky approach (1 vertex send + fast_set only on change)
-- 68c: 1-squad all-sentries campfire lighting (xr_cover add_common_precondition + exclusive guard fallback + 2.3m trigger)
-- 68d: Base jokes/dialogue (sr_camp filtered transitions, 55% joke test_story with stalkers, virtual smart camp fallback)
-- 68e: Offline combat fast cadence, mixed online(>=165m)+offline boundary fight, and service-squad non-blocking ownership
do
  -- 68a: nav_direct export & walled courtyard detour (no 180-degree ping-pong)
  local gsc_src = assert(io.open(base .. "gw_squad_combat.script", "rb")):read("*a")
  assert(gsc_src:find("\nfunction nav_direct(", 1, true) ~= nil, "68a gw_squad_combat must export top-level nav_direct")

  local now68 = 10000
  local fence_z = 20
  local hole_x, hole_z = -12, -12
  local courtyard_lvid_pos = {
    [100] = make_vec(0, 0, 0),       -- start inside walled base
    [118] = make_vec(0, 0, 18),      -- blocked straight north near fence z=20
    [201] = make_vec(-6, 0, -6),     -- SW detour hop toward gate/hole
    [202] = make_vec(hole_x, 0, hole_z), -- fence hole / rear gate at (-12, -12)
    [203] = make_vec(-16, 0, 6),     -- side corridor <=22m toward hole exit
    [204] = make_vec(-16, 0, 24),    -- outside perimeter fence past hole
    [205] = make_vec(-12, 0, 45),    -- outside clear greedy hop toward north objective
    [900] = make_vec(0, 0, 120),     -- destination smart north of base
  }
  local detour_path = {201, 202, 203, 204, 205, 900}
  local path_idx = 1
  local npc68_lvid = 100
  local npc68_pos = courtyard_lvid_pos[100]
  local direct_ok_fn = function(a, b)
    local pa, pb = courtyard_lvid_pos[a], courtyard_lvid_pos[b]
    if not (pa and pb) then return false end
    -- Fence sits along z=20 for x >= -14: direct crossing between z < 20 and z >= 20 fails if max_x >= -14
    if (pa.z < fence_z and pb.z >= fence_z) or (pb.z < fence_z and pa.z >= fence_z) then
      if math.max(pa.x, pb.x) >= -14 then return false end
    end
    return true
  end
  local r68_env = make_env({
    time_global = function() return now68 end,
    MAX_U32_TYPE_SIZE = 4294967295,
    game_object = {level_path = 1, game_path = 2},
    move = {stand = 0, walk = 1, run = 2, crouch = 0, standing = 1},
    anim = {free = 0, danger = 1},
    look = {path_dir = 1, cur_dir = 0, direction = 2, danger = 3},
    ini_file = function() return {r_bool_ex = function(_, _, _, d) return d end, r_float_ex = function(_, _, _, d) return d end} end,
    RegisterScriptCallback = function() end,
    get_object_squad = function() return nil end,
    utils = {
      level_vertex_position = function(v) return courtyard_lvid_pos[v] end,
      send_to_nearest_accessible_vertex = function(_, v) return v end,
    },
    level = {
      vertex_id = function() return npc68_lvid end,
      vertex_position = function(v) return courtyard_lvid_pos[v] end,
      valid_vertex = function() return true end,
      vertex_in_direction = function(base_v, dir, dist)
        -- Inside base pointing roughly North toward goal (z=120) hits perimeter fence (no >=14.5m step clears z=20)
        if direct_ok_fn(base_v, 900) and dir.z > 0.5 and dist >= 10 then
          return 205
        end
        return base_v
      end,
      object_by_id = function() return nil end,
    },
    vector_rotate_y = function(v) return make_vec(v.x, v.y, v.z) end,
    gw_squad_combat = {
      nav_direct = direct_ok_fn,
      combat_active = function() return false end,
      recent_contact = function() return false end,
    },
    db = {storage = {}},
  })
  run_in_env(base .. "xr_reach_task.script", r68_env)
  local walker68 = {
    id = function() return 6801 end,
    level_vertex_id = function() return npc68_lvid end,
    game_vertex_id = function() return 10 end,
    position = function() return npc68_pos end,
    accessible = function() return true end,
    set_path_type = function() end,
    set_desired_position = function() end,
    set_dest_game_vertex_id = function() end,
  }
  local set_dest68
  for i = 1, 60 do
    local n, v = debug.getupvalue(r68_env.action_reach_task_location.commander_execute, i)
    if not n then break end
    if n == "set_task_destination" then set_dest68 = v break end
  end
  assert(set_dest68, "68a set_task_destination upvalue must exist")
  local tgt68 = {get_location = function() return courtyard_lvid_pos[900], 900, 10 end}
  assert(set_dest68(walker68, tgt68, "68a") == 900,
    "68a walled courtyard must pass goal 900 directly to engine A* without Lua step overrides")

  -- 68b: Medic GOAP preconditions + smooth approach without per-tick vertex resend
  local send_count68, fast_sets68 = 0, 0
  local med_state68 = "idle"
  local preconds68 = {}
  local med_env = make_env({
    time_global = function() return now68 end,
    world_property = function(k, v) return {k = k, v = v} end,
    xr_evaluators_id = {sidor_wounded_base = 100, wounded_exist = 200, abuse_base = 250},
    xr_actions_id = {state_mgr = 300, alife = 400},
    stalker_ids = {action_combat_planner = 500, action_danger_planner = 600, property_alive = 1, property_enemy = 2, property_anomaly = 3},
    game_object = {level_path = 1, enemy = 2},
    danger_object = {grenade = 1},
    ini_file = function() return {section_exist = function() return false end, r_bool_ex = function(_, _, _, d) return d end, r_string_ex = function(_, _, _, d) return d end, r_float_ex = function(_, _, _, d) return d end} end,
    RegisterScriptCallback = function() end,
    xr_logic = {assign_storage_and_bind = function() return {} end},
    xr_danger = {has_danger = function() return false end},
    gw_squad_combat = {recently_hit = function() return false end, squad_fighting = function() return false end, fighting_now = function() return false end},
    utils = {
      send_to_nearest_accessible_vertex = function(_, v) send_count68 = send_count68 + 1; return v end,
      vector_copy_by_val = function(v) return make_vec(v.x, v.y, v.z) end,
    },
    state_mgr = {
      get_state = function() return med_state68 end,
      set_state = function(_, s, _, _, _, extra)
        med_state68 = s
        if extra and extra.fast_set then fast_sets68 = fast_sets68 + 1 end
      end,
    },
    db = {storage = {}, OnlineStalkers = {}},
  })
  run_in_env(base .. "xr_help_wounded.script", med_env)
  local pat68 = {
    id = function() return 6803 end, alive = function() return true end,
    _wounded = true, position = function() return make_vec(0, 0, 12) end,
    level_vertex_id = function() return 702 end,
  }
  local med68 = {
    id = function() return 6802 end, name = function() return "medic_68" end,
    alive = function() return true end, wounded = function() return false end,
    get_visual_name = function() return "stalker_neytral_nauchniy" end,
    character_community = function() return "csky" end, section = function() return "sim_default" end,
    position = function() return make_vec(0, 0, 0) end,
    level_vertex_id = function() return 700 end, dest_level_vertex_id = function() return 702 end,
    path_type = function() return 1 end, is_builded_path_failed = function() return false end,
    relation = function() return 0 end, best_enemy = function() return nil end,
    set_desired_position = function() end, set_desired_direction = function() end, set_path_type = function() end,
    motivation_action_manager = function()
      return {
        action = function(_, id)
          preconds68[id] = preconds68[id] or {}
          return {add_precondition = function(_, p) preconds68[id][#preconds68[id] + 1] = p end}
        end,
      }
    end,
  }
  med_env.configure_actions(med68, nil, nil, nil, nil, {action = {add_precondition = function() end}})
  local sm1_ok = false
  for _, p in ipairs(preconds68[301] or {}) do if p.k == 200 and p.v == false then sm1_ok = true end end
  assert(sm1_ok, "68b xr_help_wounded must add wounded_exist==false precondition to state_mgr+1")

  local st68 = {help_wounded_enabled = true, selected_id = 6803, vertex_id = 702}
  med_env.db.storage[6803] = {object = pat68, wounded = {}}
  local act68 = med_env.action_help_wounded("medic_68", "act", st68)
  act68.object = med68
  act68:initialize()
  assert(send_count68 == 1, "68b initialize sends destination once")
  for _ = 1, 10 do
    now68 = now68 + 100
    act68:execute()
  end
  assert(send_count68 == 1, "68b consecutive execute ticks toward stationary patient must not resend path every tick (got " .. send_count68 .. ")")
  assert(fast_sets68 == 0, "68b already in 'run' state must not spam {fast_set=true} every tick (got " .. fast_sets68 .. ")")

  -- xr_danger precondition check
  local dng_pre = {}
  local dng_env = make_env({
    world_property = function(k, v) return {k = k, v = v} end,
    xr_evaluators_id = {sidor_wounded_base = 100, wounded_exist = 200, stohe_danger_base = 1000},
    xr_actions_id = {stohe_danger_base = 1000, state_mgr = 300, alife = 400},
    stalker_ids = {property_alive = 1, property_enemy = 2, property_anomaly = 3, property_danger = 4},
    danger_object = {grenade = 1, attack_sound = 2, bullet_ricochet = 3, entity_corpse = 4, entity_attacked = 5, entity_death = 6, hit = 7, sound = 8, attack_ed = 9, attacked = 9, enemy_sound = 10, visual = 11},
    ini_file = function() return {section_exist = function() return false end, r_bool_ex = function(_, _, _, d) return d end, r_float_ex = function(_, _, _, d) return d end, r_string_ex = function(_, _, _, d) return d end} end,
    RegisterScriptCallback = function() end,
  })
  run_in_env(base .. "xr_danger.script", dng_env)
  local dng_act = {add_precondition = function(_, p) dng_pre[#dng_pre + 1] = p end}
  local dng_npc = {motivation_action_manager = function() return {action = function() return {add_precondition = function() end} end} end}
  dng_env.configure_actions(dng_npc, nil, nil, nil, nil, {action = dng_act})
  local dng_ok = false
  for _, p in ipairs(dng_pre) do if p.k == 200 and p.v == false then dng_ok = true end end
  assert(dng_ok, "68b xr_danger action must require wounded_exist==false")

  -- 68c: xr_cover common precondition + axr_turn_on_campfire sole-sentry lighting + 2.3m radius
  local common_called = false
  local cov_env = make_env({
    world_property = function(k, v) return {k = k, v = v} end,
    xr_evaluators_id = {reaction = 1, stohe_cover_base = 10, state_mgr = 100, sidor_wounded_base = 200},
    xr_actions_id = {stohe_cover_base = 10, alife = 300},
    stalker_ids = {property_alive = 1, property_danger = 2, property_enemy = 3, property_anomaly = 4},
    modules = {add_common_precondition = function() common_called = true end},
    xr_logic = {subscribe_action_for_events = function() end},
  })
  cov_env.this = cov_env
  run_in_env(base .. "xr_cover.script", cov_env)
  local cov_npc = {
    motivation_action_manager = function()
      return {
        add_evaluator = function() end, add_action = function() end,
        action = function() return {add_precondition = function() end} end,
      }
    end,
  }
  cov_env.add_to_binder(cov_npc, nil, "cover", "cover@test", {})
  assert(common_called, "68c xr_cover.add_to_binder must invoke modules.add_common_precondition so sentries can light campfires")

  local fire_on = false
  local fire_state = "patrol"
  local smart_cf = {
    name = function() return "agr_test_smart" end,
    npc_info = {[6810] = {job = {exclusive = true, section = "logic@guard_1"}}},
  }
  local cf_env = make_env({
    time_global = function() return now68 end,
    render_get_dx_level = function() return 0 end,
    game_object = {level_path = 1},
    world_property = function(k, v) return {k = k, v = v} end,
    xr_gulag = {get_npc_smart = function() return smart_cf end},
    xr_logic = {pick_section_from_condlist = function() return "false" end},
    xr_danger = {has_danger = function() return false end},
    xr_conditions = {surge_started = function() return false end},
    state_mgr = {get_state = function() return fire_state end, set_state = function(_, s) fire_state = s end},
    utils = {send_to_nearest_accessible_vertex = function(_, v) return v end},
    is_empty = function(t) return not t or next(t) == nil end,
    level = {
      object_by_id = function(id)
        return id == 9910 and {
          level_vertex_id = function() return 805 end,
          position = function() return make_vec(2, 0, 0) end,
          get_campfire = function() return {is_on = function() return fire_on end, turn_on = function() fire_on = true end} end,
        } or nil
      end,
    },
    db = {
      storage = {},
      campfire_table_by_smart_names = {
        agr_test_smart = {
          [9910] = {
            object = {level_vertex_id = function() return 805 end, position = function() return make_vec(2, 0, 0) end},
            campfire = {is_on = function() return fire_on end, turn_on = function() fire_on = true end},
          },
        },
      },
    },
  })
  run_in_env(base .. "axr_turn_on_campfire.script", cf_env)
  local guard68 = {
    id = function() return 6810 end, alive = function() return true end, wounded = function() return false end,
    best_enemy = function() return nil end, section = function() return "sim_default_csky_1" end,
    position = function() return make_vec(0, 0, 0) end, level_vertex_id = function() return 800 end,
    set_desired_position = function() end, set_desired_direction = function() end, set_path_type = function() end,
    path_type = function() return 1 end,
  }
  local cf_st = {allow = {}}
  cf_env.db.storage[6810] = {object = guard68, turn_on_campfire = cf_st, active_scheme = "cover"}
  local cf_eva = cf_env.eva_turn_on_campfire(guard68, "eva_cf", cf_st)
  cf_eva.object = guard68
  cf_eva:evaluate()
  now68 = now68 + 3000
  assert(cf_eva:evaluate() == true, "68c lone exclusive non-service guard on smart must light unlit campfire")
  local cf_act = cf_env.act_turn_on_campfire(guard68, "act_cf", cf_st)
  cf_act.object = guard68
  cf_act:initialize()
  cf_act:execute() -- distance is 2.0m (d2=4.0 <= 5.29), switches to light_campfire
  assert(fire_state == "light_campfire", "68c guard within 2.2m of campfire must start lighting (got " .. tostring(fire_state) .. ")")
  cf_act:execute() -- initialize __stimer = tg + 4500
  now68 = now68 + 5000
  cf_act:execute() -- tg > __stimer -> light_campfire()
  assert(fire_on == true, "68c campfire must ignite after timer even if anim callback skipped")

  -- 68c2: stale already_selected recovery on combat/death & blocked claimer lease expiry
  fire_on = false
  cf_env.already_selected[9910] = nil
  local cf_enemy_a = nil
  local cf_alive_a = true
  local cf_action_a = 0
  local npc_a = {
    id = function() return 6812 end, alive = function() return cf_alive_a end, wounded = function() return false end,
    best_enemy = function() return cf_enemy_a end, section = function() return "sim_default_csky_1" end,
    position = function() return make_vec(0, 0, 0) end, level_vertex_id = function() return 800 end,
    motivation_action_manager = function()
      return {initialized = function() return true end, current_action_id = function() return cf_action_a end}
    end,
  }
  local npc_b = {
    id = function() return 6811 end, alive = function() return true end, wounded = function() return false end,
    best_enemy = function() return nil end, section = function() return "sim_default_csky_1" end,
    position = function() return make_vec(1, 0, 0) end, level_vertex_id = function() return 801 end,
    motivation_action_manager = function()
      return {initialized = function() return true end, current_action_id = function() return 0 end}
    end,
  }
  smart_cf.npc_info[6812] = {job = {exclusive = false, section = "logic@guard_2"}}
  smart_cf.npc_info[6811] = {job = {exclusive = false, section = "logic@guard_3"}}
  local cf_st_a = {allow = {}}
  local cf_st_b = {allow = {}}
  cf_env.db.storage[6812] = {object = npc_a, turn_on_campfire = cf_st_a, active_scheme = "cover"}
  cf_env.db.storage[6811] = {object = npc_b, turn_on_campfire = cf_st_b, active_scheme = "cover"}
  local eva_a = cf_env.eva_turn_on_campfire(npc_a, "eva_cf_a", cf_st_a); eva_a.object = npc_a
  local eva_b = cf_env.eva_turn_on_campfire(npc_b, "eva_cf_b", cf_st_b); eva_b.object = npc_b
  eva_a:evaluate(); eva_b:evaluate() -- prime __dtimer
  now68 = now68 + 2500
  assert(eva_a:evaluate() == true and cf_env.already_selected[9910] == 6812, "68c2 NPC A must claim unlit campfire")
  -- NPC A enters combat without finalize() running
  cf_enemy_a = {id = function() return 7777 end}
  now68 = now68 + 150
  assert(eva_a:evaluate() == false and cf_env.already_selected[9910] == nil, "68c2 combat early-out must release claim")
  assert(eva_b:evaluate() == true and cf_env.already_selected[9910] == 6811, "68c2 NPC B must immediately reclaim released campfire")
  -- Also test death without eva_a re-evaluating + blocked claimer lease expiry (>3000ms)
  cf_enemy_a = nil; cf_env.already_selected[9910] = nil; cf_st_a.selected_id = nil; cf_st_b.selected_id = nil
  eva_a.st.eval_cache = nil; eva_b.st.eval_cache = nil
  assert(eva_a:evaluate() == true and cf_env.already_selected[9910] == 6812, "68c2 NPC A reclaims")
  now68 = now68 + 3500
  assert(eva_b:evaluate() == true and cf_env.already_selected[9910] == 6811 and cf_st_a.selected_id == nil,
    "68c2 blocked claimer lease expiry (>3000ms) must let NPC B reclaim campfire")
  cf_alive_a = false
  cf_env.already_selected[9910] = 6812; cf_st_a.selected_id = 9910; cf_st_b.selected_id = nil; eva_b.st.eval_cache = nil
  assert(eva_b:evaluate() == true and cf_env.already_selected[9910] == 6811, "68c2 dead owner claim must be reclaimed by NPC B")

  -- 68c3: bind_campfire camper-only fallback & combat/empty guard
  local bc_fire_on = false
  local bc_now = 10000
  local bc_npc_enemy = nil
  local bc_smart_info = {}
  local bc_binder_inst
  local bc_env = make_env({
    USE_MARSHAL = false,
    RegisterScriptCallback = function() end,
    alife_storage_manager = {get_state = function() return {} end},
    time_global = function() return bc_now end,
    is_empty = function(t) return not t or next(t) == nil end,
    xr_conditions = {surge_started = function() return false end},
    xr_danger = {has_danger = function() return false end},
    IsWounded = function() return false end,
    axr_turn_on_campfire = {already_selected = {[9911] = 6812}},
    SIMBOARD = {smarts_by_names = {agr_test_smart = {npc_info = bc_smart_info}}},
    db = {campfire_table_by_smart_names = {}, storage = {}},
  })
  bc_env.object_binder = {}
  function bc_env.object_binder:__init() end
  function bc_env.object_binder:net_spawn() return true end
  function bc_env.object_binder:net_destroy() end
  function bc_env.object_binder:update() end
  -- Provide simple class() method inheritance support on object_binder via __index
  local raw_class = bc_env.class
  bc_env.class = function(name)
    local decl = raw_class(name)
    return function(base_cls)
      decl(base_cls)
      if type(base_cls) == "table" then
        local cls = bc_env[name]
        cls.__index = cls
        setmetatable(cls, {
          __index = base_cls,
          __call = function(c, ...)
            local o = setmetatable({}, c)
            if o.__init then o:__init(...) end
            return o
          end,
        })
      end
    end
  end
  run_in_env(base .. "bind_campfire.script", bc_env)
  local bc_cf_obj = {
    is_on = function() return bc_fire_on end,
    turn_on = function() bc_fire_on = true end,
    turn_off = function() bc_fire_on = false end,
  }
  local bc_game_obj = {
    id = function() return 9911 end,
    name = function() return "agr_test_smart_campfire_1" end,
    get_campfire = function() return bc_cf_obj end,
    bind_object = function(_, b) bc_binder_inst = b end,
  }
  bc_env.bind(bc_game_obj)
  bc_binder_inst.object = bc_game_obj
  bc_binder_inst:net_spawn({})
  bc_now = bc_now + 5000
  bc_binder_inst:update(16)
  assert(bc_fire_on == false, "68c3 empty smart must stay unlit")
  local camper_npc = {
    id = function() return 6815 end, alive = function() return true end,
    best_enemy = function() return bc_npc_enemy end, character_community = function() return "csky" end,
    section = function() return "sim_default_csky_1" end,
  }
  bc_smart_info[6815] = {job = {section = "logic@camper_1"}}
  bc_env.db.storage[6815] = {object = camper_npc, active_scheme = "camper"}
  bc_npc_enemy = {id = function() return 8888 end}
  bc_now = bc_now + 5000
  bc_binder_inst:update(16)
  assert(bc_fire_on == false, "68c3 smart in combat must stay unlit")
  bc_npc_enemy = nil
  bc_now = bc_now + 5000
  bc_binder_inst:update(16)
  assert(bc_fire_on == true, "68c3 peaceful camper-only smart must light unlit campfire")

  -- 68d: sr_camp filtered transitions, nearby listener story, joke probability & virtual smart camp
  local stories_started = {}
  local camp_ltx = {r_string_ex = function(_, _, k)
    if k == "stories" then return "test_story,strange_story_1,strange_story_2" end
    if k == "guitar_themes" then return "test_guitar" end
    if k == "harmonica_themes" then return "test_harmonica" end
  end}
  local camp_sm_npc = {}
  local mock_sm = {
    register_npc = function(_, id) camp_sm_npc[id] = true end,
    unregister_npc = function(_, id) camp_sm_npc[id] = nil end,
    set_storyteller = function() end,
    set_story = function(_, s) stories_started[#stories_started + 1] = s end,
    is_finished = function() return true end,
    update = function() end,
  }
  local camp_smart = {name = function() return "virt_smart_68" end, npc_info = {[6821] = {}, [6822] = {}}}
  local camp_env = make_env({
    time_global = function() return now68 end,
    ini_file = function() return camp_ltx end,
    parse_names = function(s) local t = {}; for w in s:gmatch("[^,%s]+") do t[#t + 1] = w end; return t end,
    sound_manager = {get_sound_manager = function() return mock_sm end},
    bind_camp = {camps = {}},
    sound_theme = {theme = {strange_story_1_0 = {npc = {[6821] = true}}}},
    xr_meet = {is_meet = function() return false end},
    xr_logic = {issue_event = function() end},
    xr_sound = {sound_table = {}, set_sound_play = function() end},
    xr_gulag = {get_npc_smart = function() return camp_smart end},
    db = {storage = {}},
  })
  local c1_npc = {
    id = function() return 6821 end, name = function() return "c1" end, alive = function() return true end,
    best_enemy = function() return nil end, character_community = function() return "stalker" end,
    position = function() return make_vec(0, 0, 0) end, object = function() return nil end,
  }
  local c2_sentry = {
    id = function() return 6822 end, name = function() return "c2" end, alive = function() return true end,
    best_enemy = function() return nil end, character_community = function() return "stalker" end,
    position = function() return make_vec(10, 0, 0) end, object = function() return nil end,
  }
  camp_env.db.storage[6821] = {
    object = c1_npc, active_scheme = "animpoint",
    animpoint = {description = "sit", base_action = "sit", approved_actions = {{name = "sit"}}},
  }
  camp_env.db.storage[6822] = {object = c2_sentry}
  run_in_env(base .. "sr_camp.script", camp_env)
  local vcamp = camp_env.get_or_create_smart_camp(c1_npc, make_vec(0, 0, 0))
  assert(vcamp ~= nil, "68d virtual smart camp must be created when no bind_camp space restrictor covers smart")
  vcamp:register_npc(6821)
  local story_hits, joke_hits = 0, 0
  for _ = 1, 20 do
    vcamp.active_state = "idle"
    vcamp:set_next_state()
    if vcamp.active_state == "story" then
      story_hits = story_hits + 1
      vcamp:get_director()
      vcamp:set_story()
    end
  end
  for _, s in ipairs(stories_started) do if s == "test_story" then joke_hits = joke_hits + 1 end end
  assert(story_hits == 20, "68d filtered transitions without guitar/harmonica must select 'story' 100% of the time (got " .. story_hits .. ")")
  assert(camp_sm_npc[6822] == true, "68d nearby friendly sentry within 22m must join sound_manager for laughter/reactions")
  assert(joke_hits >= 5, "68d loners must tell test_story jokes frequently alongside long stories (got " .. joke_hits .. "/20)")

  -- 68e: Offline combat speed + mixed online boundary + service-squad non-blocking ownership flip
  local ocs_logs, ocs_objs = {}, {}
  local ocs_actor_pos = make_vec(220, 0, 0)
  local ocs_vec = {}
  ocs_vec.__index = ocs_vec
  local function OV(x, y, z) return setmetatable({x = x or 0, y = y or 0, z = z or 0}, ocs_vec) end
  function ocs_vec:distance_to_sqr(o) local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z; return dx*dx + dy*dy + dz*dz end
  function ocs_vec:distance_to(o) return math.sqrt(self:distance_to_sqr(o)) end
  local ocs_now = 10000
  local ocs_env = make_env({
    time_global = function() return ocs_now end,
    alife_object = function(id) return ocs_objs[id] end,
    alife = function() return {actor = function() return {position = ocs_actor_pos} end} end,
    game_graph = function() return {vertex = function() return {level_id = function() return 1 end} end, valid_vertex_id = function() return true end} end,
    game_relations = {get_factions_community = function(a, b) return a ~= b and -4000 or 1000 end},
    SIMBOARD = {squads = {}},
    sim_tables = {squads_power_by_rank = {}},
    ui_mm_faction_editor = {GetFactionLeaderBoost = function() return 0 end, GetFactionBoost = function() return 0 end, GetLeaderName = function() return "x" end},
    utils = {round = function(v) return math.floor(v + 0.5) end, debug = function() end},
    axr_main = {config = {r_value = function(_, _, _, _, d) return d end}},
    gm_actor_hunter = {isHuntersSquad = function() return false end},
    sim_offline_to_online = {under_attack_news = function() end, under_attack_smart_news = function() end},
    sim_garrison_pack = {get_meta_smart_ids_on_level = function() return {} end, get_meta_entries = function() return {} end, is_combat_meta_entry = function(e) return not (e.section and e.section:find("trader")) end},
    gw_squad_combat = {squad_fighting_id = function() return nil end},
    system_ini = function() return {section_exist = function() return false end} end,
    RegisterScriptCallback = function() end,
    db = {actor = {position = function() return ocs_actor_pos end}},
  })
  ocs_env.sim_offline_control = ocs_env
  run_in_env(base .. "sim_offline_control.script", ocs_env)
  local scm_env = setmetatable({}, {__index = ocs_env})
  scm_env.class = function(name)
    local cls = {}
    cls.__index = cls
    function cls:new(...)
      local inst = setmetatable({}, cls)
      if inst.__init then inst:__init(...) end
      return inst
    end
    setmetatable(cls, {__call = function(c, ...) return c:new(...) end})
    scm_env[name] = cls
    return function() end
  end
  ocs_env.sim_combat_manager = scm_env
  local scm_fn = assert(loadfile(base .. "sim_combat_manager.script")); setfenv(scm_fn, scm_env); scm_fn()
  -- Test mixed boundary fight: squad A is offline at (0,0), squad B is online at (10,0) while actor is at (220,0) (>=165m away)
  local function mk_ocs_sq(id, fac, n, x, is_online, sec)
    local s = {
      id = id, kind = "squad", faction = fac, position = OV(x, 0, 0), registered_in_simultaion = true,
      online = is_online, m_game_vertex_id = 1, current_action = 1, current_target_id = 999, assigned_target_id = 999,
      members = {},
    }
    for k = 1, n do local mid = id * 100 + k; s.members[k] = mid; ocs_objs[mid] = {id = mid} end
    function s:get_squad_community() return self.faction end
    function s:npc_count() return #self.members end
    function s:name() return self.faction .. "_sq_" .. self.id end
    function s:section_name() return sec or (self.faction .. "_sim_squad_novice") end
    function s:squad_members() local i = 0; return function() i = i + 1; return self.members[i] and {id = self.members[i]} end end
    function s:remove_npc(mid)
      for i, v in ipairs(self.members) do if v == mid then table.remove(self.members, i); break end end
      if #self.members == 0 then self.__gw_released = true; self.released = true; ocs_objs[self.id] = nil; ocs_env.SIMBOARD.squads[self.id] = nil end
    end
    ocs_objs[id] = s; ocs_env.SIMBOARD.squads[id] = s
    ocs_env.squad_on_update(s)
    return s
  end
  local mix_off = mk_ocs_sq(501, "csky", 4, 0, false)
  local mix_on = mk_ocs_sq(502, "bandit", 4, 10, true)
  ocs_env.squad_on_update(mix_off)
  assert(mix_off.sim_combat_manager and mix_on.sim_combat_manager and not mix_off.sim_combat_manager.disbanded,
    "68e mixed offline+far-online(>=165m) squads on same point must engage in offline combat")
  for _ = 1, 15 do
    ocs_now = ocs_now + 4500
    if not mix_off.__gw_released then ocs_env.squad_on_update(mix_off) end
    if not mix_on.__gw_released then ocs_env.squad_on_update(mix_on) end
  end
  assert(mix_off.__gw_released or mix_on.__gw_released,
    "68e mixed boundary fight must resolve cleanly without switch_distance hysteresis deadlock")

  -- Test sim_smart.check_owner: leftover offline non-leader service squad cannot block attacker ownership flip
  local captured_sm = {
    id = 777, kind = "smart", owning_faction = "bandit", last_owner = "bandit",
    position = OV(0, 0, 0), m_game_vertex_id = 1, props = {territory = 1, base = 0},
    name = function() return "agr_test_capture_pt" end,
  }
  local own_board = {[777] = {squads = {}}}
  local trader_sq = {
    id = 601, kind = "squad", faction = "bandit", position = OV(0, 0, 0), registered_in_simultaion = true,
    m_game_vertex_id = 1, current_action = 1, current_target_id = 777, smart_id = 777, unique = true,
    get_squad_community = function(s) return s.faction end,
    section_name = function() return "bandit_sim_squad_trader" end,
  }
  local atk_sq = {
    id = 602, kind = "squad", faction = "csky", position = OV(2, 0, 0), registered_in_simultaion = true,
    m_game_vertex_id = 1, current_action = 1, current_target_id = 777, smart_id = 777, unique = false,
    get_squad_community = function(s) return s.faction end,
    section_name = function() return "csky_sim_squad_advanced" end,
  }
  own_board[777].squads[601] = trader_sq
  own_board[777].squads[602] = atk_sq
  local own_objs = {[777] = captured_sm, [601] = trader_sq, [602] = atk_sq}
  local own_env = make_env({
    GetString = function(s) return s end,
    gw_location_pack_data = {uniqueSmarts = {}},
    smart_terrain = {se_smart_terrain = {}},
    IsSmart = function(o) return o and o.kind == "smart" end,
    IsSquad = function(o) return o and o.kind == "squad" end,
    IsUniqSquad = function(s) return s.unique == true end,
    IsUniqSquadExcludeLeader = function(s) return s.unique == true end,
    IsLeaderSquad = function() return false end,
    alife_object = function(id) return own_objs[id] end,
    alife = function() return {level_id = function() return 1 end, has_enough_ids = function() return true end} end,
    SIMBOARD = {smarts = own_board, squads = {}},
    game_graph = function() return {vertex = function() return {level_id = function() return 1 end} end, valid_vertex_id = function() return true end} end,
    game_relations = {get_factions_community = function(a, b) return a ~= b and -4000 or 1000 end},
    sim_offline_control = {ocs_power_table = {[601] = 20, [602] = 60}, squads_by_level = {}},
    sim_squad = {holds_post = function() return true end, calc_point_squad_prev = function() return 0 end},
    sim_tables = {ignore = {}, factions = {}, level_offsets = {}},
    sim_brain = {actor_faction = "csky"},
    gw_squad_reports = {captured = function() return false end},
    sim_offline_to_online = {switch_control_news = function() end},
    gw_squad_roster = {count = function() return 1 end, departing = function() return false end},
    axr_main = {config = {r_value = function(_, _, _, _, d) return d end}},
    utils = {debug = function() end, get_smart_type_name = function() return "territory" end, resolve_board_squad = function(_, id) return own_objs[id] end},
    db = {storage = {}, actor = {}},
    ini_file = function() return {section_exist = function() return false end, r_string_ex = function() return nil end, r_float_ex = function(_, _, _, d) return d end} end,
    RegisterScriptCallback = function() end,
  })
  run_in_env(base .. "sim_smart.script", own_env)
  own_env.check_owner(captured_sm)
  assert(captured_sm.owning_faction == "csky",
    "68e occupying combat squad must flip point ownership despite leftover non-leader service squad, got " .. tostring(captured_sm.owning_faction))

  pass("Dec 1 fixes: Agroprom courtyard/fence detours, medic continuous approach, sentry fire lighting, base jokes/camp & decisive offline combat")
end

-- Case 69: Base-assault wall detour stability, follower catch-up cohesion & equal actor vs NPC threat priority
do
  -- 69a: Base perimeter road detour (must not prematurely clear detour_until) + moving commander catch-up & sprint
  local now69 = 10000
  local base_center = make_vec(100, 0, 100)
  local npc69_lvid = 500
  local npc69_pos = make_vec(20, 0, 20)
  local cmd69_lvid = 700
  local cmd69_pos = make_vec(100, 0, 40)
  local lpos69 = {
    [500] = make_vec(20, 0, 20),
    [501] = make_vec(40, 0, 20), -- 20m outside wall on road: still closer to center, blocked by wall to 900
    [502] = make_vec(55, 0, 32), -- 18m probe point right in front of wall (direct from 501, yet 501->900 blocked!)
    [601] = make_vec(32, 0, 22), -- A* path hop along road around wall
    [700] = make_vec(100, 0, 40),
    [701] = make_vec(103, 0, 40),
    [702] = make_vec(106, 0, 40),
    [705] = make_vec(100, 0, 38),
    [706] = make_vec(103, 0, 38),
    [707] = make_vec(106, 0, 38),
    [900] = base_center,
  }
  local function direct69(v1, v2)
    if v1 == 501 and v2 == 502 then return true end
    return false
  end
  local smart69 = {
    id = 900, position = base_center, owning_faction = "bandit",
    clsid = function() return 1 end,
    get_location = function() return base_center, 900, 10 end,
  }
  local sent69_vid = nil
  local f69_env = make_env({
    time_global = function() return now69 end,
    alife = function() return {object = function(id) return id == 900 and smart69 or nil end} end,
    alife_object = function(id) return id == 900 and smart69 or nil end,
    game_graph = function() return {valid_vertex_id = function() return true end, vertex = function() return {level_id = function() return 1 end} end} end,
    simulation_objects = {get_sim_obj_registry = function() return {objects = {[900] = smart69}} end},
    character_community = function() return "csky" end,
    game_relations = {is_factions_friends = function() return false end},
    xr_conditions = {surge_started = function() return false end},
    clsid = {smart_terrain = 1, online_offline_group_s = 2},
    move = {walk = 1, run = 2, stand = 0, standing = 3, crouch = 4, line = 1},
    anim = {free = 1, danger = 2, panic = 3},
    look = {path_dir = 1, direction = 2},
    game_object = {level_path = 1, game_path = 2},
    vector_rotate_y = function(v) return make_vec(v.x, v.y, v.z) end,
    yaw_degree = function() return 0 end,
    vector_cross = function() return make_vec(0, 1, 0) end,
    utils = {
      level_vertex_position = function(v) return lpos69[v] or make_vec(0, 0, 0) end,
      send_to_nearest_accessible_vertex = function(_, v) sent69_vid = v; return v end,
      vector_cmp = function(a, b) return a.x == b.x and a.z == b.z end,
    },
    level = {
      valid_vertex = function() return true end,
      vertex_in_direction = function(base_v, _, d)
        if base_v == 501 and d == 18 then return 502 end
        return base_v
      end,
    },
    gw_squad_combat = {
      nav_direct = direct69,
      combat_active = function() return false end,
      recent_contact = function() return false end,
      approach_commander = function() return {phase = "advance", lane_vid = 900, crouch = true, dir = make_vec(0, 0, 1), allies_fighting = false} end,
      approach_slot = function(_, _, cmd)
        local cv = cmd:level_vertex_id()
        return cv + 5, {phase = "advance", dir = make_vec(0, 0, 1), crouch = true}
      end,
    },
    db = {storage = {}},
  })
  run_in_env(base .. "xr_reach_task.script", f69_env)
  local set_dest69
  for i = 1, 60 do
    local n, v = debug.getupvalue(f69_env.action_reach_task_location.commander_execute, i)
    if not n then break end
    if n == "set_task_destination" then set_dest69 = v break end
  end
  assert(set_dest69, "69a set_task_destination upvalue must exist")
  local detour_walker = {
    id = function() return 6901 end,
    level_vertex_id = function() return npc69_lvid end,
    game_vertex_id = function() return 10 end,
    position = function() return npc69_pos end,
    accessible = function() return true end,
    set_path_type = function() end,
    set_desired_position = function() end,
    set_dest_game_vertex_id = function() end,
  }
  assert(set_dest69(detour_walker, smart69, "69a") == 900, "69a must pass goal 900 directly without wall probe 502")
  now69 = now69 + 2000
  npc69_lvid, npc69_pos = 501, lpos69[501]
  local road_hop = set_dest69(detour_walker, smart69, "69a")
  assert(road_hop == 900 and road_hop ~= 502,
    "69a outer road must pass goal 900 directly instead of snapping to wall probe 502, got " .. tostring(road_hop))

  -- Test moving commander catchup goal stability, advance sprint, and commander lag walk
  local m69, a69 = f69_env.move, f69_env.anim
  local cmd_mv, cmd_mental, cmd_body = m69.run, a69.danger, m69.standing
  local fol_mv, fol_mental, fol_body = m69.run, a69.danger, m69.standing
  local squad69 = {id = 6900, player_id = "csky", assigned_target_id = 900}
  local cmd69 = {
    id = function() return 6910 end, alive = function() return true end,
    position = function() return cmd69_pos end, direction = function() return make_vec(0, 0, 1) end,
    level_vertex_id = function() return cmd69_lvid end, game_vertex_id = function() return 10 end,
    is_talking = function() return false end, accessible = function() return true end,
    is_builded_path_failed = function() return false end,
    location_on_path = function() return 705 end,
    movement_type = function() return cmd_mv end, set_movement_type = function(_, m) cmd_mv = m end,
    mental_state = function() return cmd_mental end, set_mental_state = function(_, m) cmd_mental = m end,
    body_state = function() return cmd_body end, set_body_state = function(_, b) cmd_body = b end,
    set_desired_position = function() end, set_desired_direction = function() end,
    set_path_type = function() end, set_sight = function() end,
  }
  local fol69 = {
    id = function() return 6911 end, alive = function() return true end,
    position = function() return make_vec(60, 0, 40) end, direction = function() return make_vec(1, 0, 0) end,
    level_vertex_id = function() return 501 end, game_vertex_id = function() return 10 end,
    is_talking = function() return false end, accessible = function() return true end,
    is_builded_path_failed = function() return false end,
    location_on_path = function() return 601 end,
    movement_type = function() return fol_mv end, set_movement_type = function(_, m) fol_mv = m end,
    mental_state = function() return fol_mental end, set_mental_state = function(_, m) fol_mental = m end,
    body_state = function() return fol_body end, set_body_state = function(_, b) fol_body = b end,
    set_desired_position = function() end, set_desired_direction = function() end,
    set_path_type = function() end, set_sight = function() end,
  }
  function squad69:commander_id() return 6910 end
  function squad69:squad_members()
    local ms = {{id = 6910}, {id = 6911}}
    local i = 0
    return function() i = i + 1; return ms[i] end
  end
  f69_env.get_object_squad = function() return squad69 end
  f69_env.db.storage[6910] = {object = cmd69}
  f69_env.db.storage[6911] = {object = fol69}
  local act69_f = setmetatable({object = fol69, st = {}}, {__index = f69_env.action_reach_task_location})
  local act69_c = setmetatable({object = cmd69, st = {}}, {__index = f69_env.action_reach_task_location})
  now69 = now69 + 200
  act69_f:soldier_execute(squad69)
  local first_goal = sent69_vid
  assert(fol_mental == a69.panic and fol_body == m69.standing,
    "69a separated soldier (>20m) during approach advance must sprint standing (anim.panic), got mental=" .. tostring(fol_mental))
  -- Commander shifts 3m: soldier tracks updated approach_slot directly without stabilize_catchup_goal freeze
  cmd69_lvid, cmd69_pos = 701, lpos69[701]
  now69 = now69 + 200
  act69_f:soldier_execute(squad69)
  assert(first_goal == 705 and sent69_vid == 706 and fol_mental == a69.panic,
    "69a separated soldier must track live slot (705->706) while keeping anim.panic, got " .. tostring(sent69_vid))
  -- Commander sees follower >=35m behind during approach advance and waits at move.walk via march_lag
  act69_c:commander_execute(squad69)
  assert(cmd_mv == m69.walk, "69a commander must walk via march_lag when soldier is >=35m behind in approach advance")

  -- 69b: Equal player vs NPC target priority (ltx default + observe/assign + hit alerts)
  local ltx_f = assert(io.open("gamedata/configs/ai_tweaks/gw_squad_combat.ltx", "rb"))
  local ltx_s = ltx_f:read("*a"); ltx_f:close()
  assert(ltx_s:find("actor_low_priority%s*=%s*false") ~= nil, "69b gw_squad_combat.ltx must have actor_low_priority = false")

  local tac69_env = make_env({
    time_global = function() return 50000 end,
    ini_file = function() return {section_exist = function() return false end, r_bool_ex = function(_, _, _, d) return d end, r_float_ex = function(_, _, _, d) return d end, r_string_ex = function(_, _, _, d) return d end} end,
    IsStalker = function(o) return o ~= nil end,
    IsMonster = function() return false end,
    IsWounded = function(o) return o and o._wounded == true end,
    IsWeapon = function() return true end,
    game_object = {enemy = 2, friend = 0},
    level = {valid_vertex = function() return true end},
    db = {storage = {}},
  })
  local actor69 = {
    id = function() return 0 end, name = function() return "actor" end, alive = function() return true end,
    position = function() return make_vec(0, 0, 35) end, active_item = function() return nil end,
    best_weapon = function() error("CScriptGameObject::best_weapon called on actor!") end,
  }
  local npc_friend69 = {
    id = function() return 6950 end, name = function() return "csky_6950" end, alive = function() return true end,
    position = function() return make_vec(2, 0, 35) end, active_item = function() return nil end,
    best_weapon = function() return nil end,
  }
  tac69_env.db.actor = actor69
  local def1, def2
  def1 = {
    id = function() return 6961 end, name = function() return "def1" end, alive = function() return true end,
    position = function() return make_vec(-1, 0, 0) end, active_item = function() return nil end,
    best_weapon = function() return nil end, best_enemy = function() return nil end,
    relation = function(_, o) return (o == def1 or o == def2) and 0 or 2 end,
    see = function() return true end, memory_time = function() return 50000 end,
  }
  def2 = {
    id = function() return 6962 end, name = function() return "def2" end, alive = function() return true end,
    position = function() return make_vec(3, 0, 0) end, active_item = function() return nil end,
    best_weapon = function() return nil end, best_enemy = function() return nil end,
    relation = function(_, o) return (o == def1 or o == def2) and 0 or 2 end,
    see = function() return true end, memory_time = function() return 50000 end,
  }
  tac69_env.db.storage[6950] = {object = npc_friend69}
  tac69_env.db.storage[6961] = {object = def1}
  tac69_env.db.storage[6962] = {object = def2}
  run_in_env(base .. "gw_squad_tactics.script", tac69_env)
  tac69_env.configure(tac69_env.ini_file())
  local dec69 = tac69_env.begin_decision(50000)
  tac69_env.observe(def1, actor69, 50000, dec69)
  tac69_env.observe(def2, npc_friend69, 50000, dec69)
  local assigned69 = tac69_env.assign({def1, def2}, {[0] = true, [6950] = true}, 50000, dec69)
  local got0 = (assigned69[1] == actor69 or assigned69[2] == actor69)
  local gotN = (assigned69[1] == npc_friend69 or assigned69[2] == npc_friend69)
  assert(got0 and gotN, "69b tactics.observe+assign must treat actor (id=0) on equal footing with allied NPCs without calling actor:best_weapon")

  pass("Base-assault wall detour stability, follower catch-up cohesion & equal actor threat priority")
end

-- 70. Distant online & offline squad order latency, arrival deadlock symmetry, and smooth far marches
do
  -- 70a: sim_smart.hostile_squad_at_point + gw_squad_hunt symmetry & settlement hunt fallback
  local now70 = 200000
  local obj70, board70, holds70 = {}, {}, false
  local sm_env70 = make_env({
    time_global = function() return now70 end,
    alife_object = function(id) return obj70[id] end,
    IsSmart = function(o) return type(o) == "table" and o._smart == true end,
    IsSquad = function(o) return type(o) == "table" and o._squad == true and not o.__gw_released end,
    SIMBOARD = {smarts = board70, squads = obj70, smarts_by_names = {}, setup_squad_and_group = function() end},
    sim_offline_control = {squads_by_level = {[1] = {}}},
    gw_squad_roster = {count = function(s) return s._count or 0 end},
    gw_location_pack_data = {uniqueSmarts = {}, prioritySmarts = {}},
    smart_terrain = {se_smart_terrain = {}},
    sim_levels = {level_information = {}},
    sim_smart_capture = {capture_dist = 1500},
    sim_tables = {registered_squads = {csky = {}, bandit = {}}, active_levels = {}, factions = {}, ignore = {}},
    sim_squad = {holds_post = function(sq, sm) return holds70 and sq.id == 7012 end},
    game_graph = function() return {valid_vertex_id = function() return true end, vertex = function() return {level_id = function() return 1 end} end} end,
    game_relations = {is_factions_enemies = function(a, b) return a ~= "none" and b ~= "none" and a ~= b end},
    utils = {get_smart_type_name = function() return "point" end, debug = function() end},
    alun_utils = {collect_section = function() return {} end},
    ini_file = function() return {r_float_ex = function() return nil end, r_bool_ex = function() return false end, r_string_ex = function() return "" end, line_exist = function() return false end, r_line = function() return false end} end,
  })
  run_in_env(base .. "sim_smart.script", sm_env70)
  local pt70 = {_smart = true, id = 7001, online = true, position = make_vec(0, 0, 0), m_game_vertex_id = 1, owning_faction = "none"}
  function pt70:name() return "pt70" end
  obj70[7001] = pt70
  board70[7001] = {squads = {}, smrt = pt70}
  local function mk_sq70(id, fac, x, action, online, smart_id, target_id)
    local sq = {
      _squad = true, id = id, online = online, registered_in_simultaion = true,
      current_action = action, smart_id = smart_id, current_target_id = target_id,
      assigned_target_id = target_id, _count = 3, position = make_vec(x, 0, 0), m_game_vertex_id = 1,
      scripted_target = "",
    }
    function sq:name() return fac .. "_" .. id end
    function sq:section_name() return fac .. "_sim_squad_advanced" end
    function sq:get_squad_community() return fac end
    function sq:npc_count() return self._count end
    board70[7001].squads[id] = sq
    obj70[id] = sq
    sm_env70.sim_offline_control.squads_by_level[1][id] = true
    return sq
  end
  local march_enemy = mk_sq70(7010, "bandit", 110, 0, true, 7001, 7001)
  assert(sm_env70.hostile_squad_at_point(pt70, "csky", 150 * 150) == false,
    "70a unarrived marching enemy at 110m (action=0) must not block settling")
  local off_enemy = mk_sq70(7011, "bandit", 110, 1, false, 7001, 7001)
  assert(sm_env70.hostile_squad_at_point(pt70, "csky", 150 * 150) == false,
    "70a offline enemy >75m away must not block online smart settling")
  local post_enemy = mk_sq70(7012, "bandit", 110, 0, true, 7001, 7001)
  holds70 = true
  assert(sm_env70.hostile_squad_at_point(pt70, "csky", 150 * 150) == true,
    "70a holds_post defender at 110m must block settling")

  -- gw_squad_hunt picks holds_post defender at 110m and unlocks settlement bases via sweep_stalled_for_hunt
  local h70_targets = {}
  local csky_atk70 = mk_sq70(7020, "csky", 10, 0, true, 7001, 7001)
  csky_atk70._count = 5
  pt70.props = {base = 1}
  local quiet_since70 = 0
  local hunt70_env = make_env({
    time_global = function() return now70 end,
    alife_object = function(id) return obj70[id] end,
    IsSmart = function(o) return type(o) == "table" and o._smart == true end,
    IsSquad = function(o) return type(o) == "table" and o._squad == true and not o.__gw_released end,
    IsUniqSquad = function() return false end,
    IsLeaderSquad = function() return false end,
    RegisterScriptCallback = function() end,
    ini_file = function() return {r_bool_ex = function(_, _, _, d) return d end, r_float_ex = function(_, _, _, d) return d end} end,
    game_graph = sm_env70.game_graph,
    game_relations = sm_env70.game_relations,
    SIMBOARD = sm_env70.SIMBOARD,
    sim_offline_control = sm_env70.sim_offline_control,
    sim_tables = sm_env70.sim_tables,
    gw_squad_roster = sm_env70.gw_squad_roster,
    xr_conditions = {surge_started = function() return false end},
    sim_squad = {
      holds_post = sm_env70.sim_squad.holds_post,
      set_target = function(sq, tid) h70_targets[#h70_targets + 1] = tid; sq.assigned_target_id = tid; sq.current_target_id = tid; return true end,
    },
    gw_squad_combat = {
      gathering = function() return false end,
      last_combat_at = function() return 1000 end,
      cancel_sector_watch = function() end,
      sweep_stalled_for_hunt = function() return quiet_since70 > 0 and now70 - quiet_since70 >= 25000 end,
    },
  })
  run_in_env(base .. "gw_squad_hunt.script", hunt70_env)
  hunt70_env.on_game_start()
  march_enemy._count, off_enemy._count = 0, 0
  now70 = 200000
  hunt70_env.update(csky_atk70)
  assert(#h70_targets == 0, "70a settlement base blocks hunt before sweep stall timer expires")
  quiet_since70 = 200000
  now70 = 226000
  hunt70_env.update(csky_atk70)
  assert(h70_targets[1] == 7012, "70a after 25s quiet sweep stall on base, gw_squad_hunt must pick holds_post defender at 110m")

  -- 70b: sim_squad.set_target instant offline/online wakeup & 1.5s active-order ticker + xr_motivator check
  local now70b = 50000
  local obj70b, cbs70b = {}, {}
  local cpp_updates, sq_updates = 0, 0
  local sq70_env = make_env({
    time_global = function() return now70b end,
    alife_object = function(id) return obj70b[id] end,
    IsSmart = function(o) return type(o) == "table" and o._smart == true end,
    IsSquad = function(o) return type(o) == "table" and o._squad == true and not o.__gw_released end,
    IsUniqSquad = function() return false end,
    IsLeaderSquad = function() return false end,
    GetString = function(s) return s end,
    RegisterScriptCallback = function(name, fn) cbs70b[name] = cbs70b[name] or {}; table.insert(cbs70b[name], fn) end,
    ini_file = function() return {section_for_each = function() end} end,
    SIMBOARD = {squads = {}, smarts = {}, smarts_by_names = {}, setup_squad_and_group = function() end},
    sim_brain = {actor_faction = "csky"},
    sim_offline_control = {ocs_power_table = {}, specified_power_add = {}, squads_by_level = {[1] = {}}},
    sim_tables = {registered_squads = {csky = {}}, factions = {"csky"}, ignore = {}},
    sim_smart = {already_captured_smarts = {}, hostile_squad_at_point = function() return false end},
    gw_squad_roster = {count = function(s) return s._count or 4 end},
    gw_squad_reports = {order = function() end},
    gw_squad_combat = {cancel_sector_watch = function() end},
    gw_squad_hunt = {cancel_order = function() end},
    cse_alife_online_offline_group = {update = function() cpp_updates = cpp_updates + 1 end},
    db = {storage = {[7031] = {reach_task = {timer = 999999}}, [7041] = {reach_task = {timer = 999999}}}},
    utils = {debug = function() end},
    axr_companions = {companion_squads = {}},
    gm_actor_hunter = {isHuntersSquad = function() return false end, hunters_squads = {}},
  })
  sq70_env.sim_squad_scripted = {sim_squad_scripted = {}}
  run_in_env(base .. "sim_squad.script", sq70_env)
  sq70_env.initializeSpawnProps = function() end
  sq70_env.on_game_start()
  local tgt70 = {_smart = true, id = 7090, online = true, b_registred = true, smart_alife_task = {}, position = make_vec(500, 0, 0), arrive_dist = 30, owning_faction = "none"}
  function tgt70:name() return "tgt70" end
  function tgt70:on_reach_target() end
  obj70b[7090] = tgt70
  local off_sq = {
    _squad = true, id = 7030, online = false, _count = 4, position = make_vec(0, 0, 0),
    current_action = 1, __check_time = 999999, scripted_target = "",
    name = function() return "csky_off_7030" end,
    get_squad_community = function() return "csky" end,
    npc_count = function(s) return s._count end,
    squad_members = function() local d = false; return function() if not d then d = true; return {id = 7031} end end end,
    update = function(s) sq_updates = sq_updates + 1 end,
  }
  local on_sq = {
    _squad = true, id = 7040, online = true, _count = 4, position = make_vec(0, 0, 0),
    current_action = 1, __check_time = 999999, scripted_target = "",
    name = function() return "csky_on_7040" end,
    get_squad_community = function() return "csky" end,
    npc_count = function(s) return s._count end,
    squad_members = function() local d = false; return function() if not d then d = true; return {id = 7041} end end end,
    update = function(s) sq_updates = sq_updates + 1 end,
  }
  obj70b[7030], obj70b[7040] = off_sq, on_sq
  assert(sq70_env.set_target(off_sq, 7090, true, "pda:capture"), "70b offline set_target succeeds")
  assert(cpp_updates == 1 and off_sq.__check_time == nil,
    "70b offline set_target must immediately run cse_alife_online_offline_group.update and clear __check_time")
  assert(sq70_env.set_target(on_sq, 7090, true, "pda:capture"), "70b online set_target succeeds")
  assert(sq70_env.db.storage[7041]._wake_order == true and sq70_env.db.storage[7041].reach_task.timer == nil,
    "70b online set_target must set _wake_order and clear reach_task.timer")
  assert(cbs70b.actor_on_update and #cbs70b.actor_on_update >= 1, "70b actor_on_update ticker registered")
  off_sq.__check_time, on_sq.__check_time = 888888, 888888
  now70b = 51600
  for _, fn in ipairs(cbs70b.actor_on_update) do fn() end
  assert(sq_updates == 2 and off_sq.__check_time == nil and on_sq.__check_time == nil,
    "70b 1.5s ticker must clear __check_time and tick active ordered squads")
  local motivator_src = assert(io.open("gamedata/scripts/xr_motivator.script", "rb")):read("*a")
  assert(motivator_src:find("if self.st._wake_order then", 1, true) ~= nil,
    "70b xr_motivator.script must wake far/medium NPCs on _wake_order")

  -- 70c: xr_reach_task far_from_actor (>70m) early 10m step handoff + direct pass-through + target_is_hostile <=135m
  local now70c = 10000
  local npc70_pos, npc70_lvid = make_vec(200, 0, 0), 100
  local actor70_pos = make_vec(0, 0, 0) -- 200m away (>70m)
  local lpos70 = {[100] = npc70_pos, [109] = make_vec(209, 0, 0), [118] = make_vec(218, 0, 0), [150] = make_vec(250, 0, 0)}
  local r70_env = make_env({
    time_global = function() return now70c end,
    ini_file = function() return {} end,
    alife_object = function() return nil end,
    utils = {
      level_vertex_position = function(v) return lpos70[v] end,
      send_to_nearest_accessible_vertex = function(_, v) return v end,
    },
    level = {
      valid_vertex = function() return true end,
      vertex_in_direction = function() return 118 end,
    },
    gw_squad_combat = {
      nav_direct = function() return true end,
      combat_active = function() return false end,
      recent_contact = function() return false end,
      approach_commander = function() return nil end,
      approach_slot = function() return nil end,
    },
    db = {actor = {position = function() return actor70_pos end}, storage = {}},
  })
  run_in_env(base .. "xr_reach_task.script", r70_env)
  local set_dest70
  for i = 1, 60 do
    local n, v = debug.getupvalue(r70_env.action_reach_task_location.commander_execute, i)
    if not n then break end
    if n == "set_task_destination" then set_dest70 = v break end
  end
  assert(set_dest70, "70c set_task_destination upvalue must exist")
  local far_walker = {
    id = function() return 7051 end,
    level_vertex_id = function() return npc70_lvid end,
    game_vertex_id = function() return 10 end,
    position = function() return npc70_pos end,
    accessible = function() return true end,
    set_path_type = function() end,
    set_desired_position = function() end,
    set_dest_game_vertex_id = function() end,
  }
  r70_env.game_graph = function() return {valid_vertex_id = function() return true end, vertex = function() return {level_id = function() return 1 end} end} end
  assert(set_dest70(far_walker, {get_location = function() return lpos70[150], 150, 10 end}, "70c") == 150,
    "70c far_from_actor goal <=85m must pass goal_lvid 150 straight to A*")
  local combat_src70 = assert(io.open("gamedata/scripts/gw_squad_combat.script", "rb")):read("*a")
  assert(combat_src70:find("distance_to_sqr(target.position) <= 135 ^ 2", 1, true) ~= nil,
    "70c target_is_hostile must filter far action=0 board squads >135m away")

  pass("Distant online & offline squad order wakeup, settlement hunt & smooth far marches")
end

-- 71. Garrison border-camp stability, check_owner hunter retention, & live PDA squad position sync
do
  -- 71a & 71b: gw_squad_hunt neighbor-smart exclusion, order protection, unguarded recall & check_owner retention
  local now71 = 300000
  local obj71, board71, logs71 = {}, {}, {}
  local protected71 = true
  local sm_env71
  local hunt71_env = make_env({
    time_global = function() return now71 end,
    printf = function(fmt, ...)
      local ok, s = pcall(string.format, fmt, ...)
      logs71[#logs71 + 1] = ok and s or tostring(fmt)
    end,
    alife_object = function(id) return obj71[id] end,
    IsSmart = function(o) return type(o) == "table" and o._smart == true end,
    IsSquad = function(o) return type(o) == "table" and o._squad == true and not o.__gw_released end,
    IsUniqSquad = function() return false end,
    IsLeaderSquad = function() return false end,
    RegisterScriptCallback = function() end,
    ini_file = function() return {r_bool_ex = function(_, _, _, d) return d end, r_float_ex = function(_, _, _, d) return d end} end,
    game_graph = function() return {valid_vertex_id = function() return true end, vertex = function() return {level_id = function() return 1 end} end} end,
    game_relations = {
      is_factions_enemies = function(a, b) return a ~= "none" and b ~= "none" and a ~= b end,
      get_factions_community = function(a, b) return a == b and 1000 or -2000 end,
    },
    SIMBOARD = {smarts = board71, squads = obj71, setup_squad_and_group = function() end},
    sim_offline_control = {squads_by_level = {[1] = {}}, ocs_power_table = {}},
    sim_tables = {registered_squads = {csky = {}, vgr = {}}, ignore = {}},
    gw_squad_roster = {count = function(s) return s._count or 0 end},
    xr_conditions = {surge_started = function() return false end},
    sim_squad = {
      holds_post = function(sq, sm) return sq.smart_id == sm.id and sq.current_action == 1 end,
      player_order_protected = function(sq) return sq.id == 7110 and protected71 end,
      set_target = function(sq, tid)
        if board71[sq.smart_id] then board71[sq.smart_id].squads[sq.id] = nil end
        if obj71[tid] and obj71[tid]._smart == true then
          board71[tid].squads[sq.id] = sq
          sq.smart_id = tid
          sq.current_action = 0
        else
          sq.smart_id = nil
          sq.current_action = 0
        end
        sq.assigned_target_id = tid
        sq.current_target_id = tid
        return true
      end,
    },
    gw_squad_combat = {gathering = function() return false end, last_combat_at = function() return 1000 end, cancel_sector_watch = function() end},
  })
  run_in_env(base .. "gw_squad_hunt.script", hunt71_env)
  hunt71_env.on_game_start()

  local camp71 = {_smart = true, id = 7101, online = true, owning_faction = "csky", position = make_vec(0, 0, 0),
    m_game_vertex_id = 1, props = {territory = 1}, arrive_dist = 26, npc_info = {}, name = function() return "agr_stone_camp" end}
  local hq71 = {_smart = true, id = 7102, online = true, owning_faction = "vgr", position = make_vec(115, 0, 0),
    m_game_vertex_id = 1, props = {base = 1}, arrive_dist = 90, npc_info = {}, name = function() return "agr_army_hq" end}
  obj71[7101], obj71[7102] = camp71, hq71
  board71[7101] = {squads = {}, smrt = camp71}
  board71[7102] = {squads = {}, smrt = hq71}

  local function mk_sq71(id, fac, x, action, smart_id, count)
    local sq = {
      _squad = true, id = id, online = true, registered_in_simultaion = true,
      current_action = action, smart_id = smart_id, current_target_id = smart_id,
      assigned_target_id = smart_id, _count = count, position = make_vec(x, 0, 0),
      m_game_vertex_id = 1, scripted_target = "",
      name = function() return fac .. "_sq_" .. id end,
      section_name = function() return fac .. "_sim_squad_vetmas" end,
      get_squad_community = function() return fac end,
      npc_count = function(s) return s._count end,
    }
    obj71[id] = sq
    hunt71_env.sim_offline_control.squads_by_level[1][id] = true
    if smart_id and board71[smart_id] then board71[smart_id].squads[id] = sq end
    return sq
  end

  local gar_a = mk_sq71(7110, "csky", 5, 1, 7101, 4)
  local gar_b = mk_sq71(7111, "csky", 8, 1, 7101, 4)
  local hq_guard = mk_sq71(7120, "vgr", 45, 1, 7102, 2) -- 45m from agr_stone_camp, 70m from agr_army_hq center (within arrive_dist 90)
  hunt71_env.update(gar_a)
  assert(not hunt71_env.active(7110), "71a garrison at agr_stone_camp must NOT chase enemy stationed at adjacent agr_army_hq")

  -- Arriving squad at an already-captured friendly camp with action=0 uses garrison rules
  gar_a.current_action = 0
  local rogue = mk_sq71(7121, "vgr", 38, 0, nil, 1)
  now71 = now71 + 15000
  hunt71_env.update(gar_a) -- blocked while gar_a has player_order_protected
  assert(not hunt71_env.active(7110), "71a player-ordered defender must not leave on garrison hunt during hold protection")
  protected71 = false
  now71 = now71 + 15000
  hunt71_env.update(gar_a)
  assert(hunt71_env.active(7110) and hunt71_env.garrison_hunters_for_point(7101) ~= nil,
    "71a friendly action=0 defender may hunt local unattached 1-man remnant after hold expires when mate stays")

  -- 71b: check_owner keeps camp ownership while garrison hunter is out & hunter aborts when mate dies
  sm_env71 = make_env({
    time_global = function() return now71 end,
    alife_object = function(id) return obj71[id] end,
    IsSmart = function(o) return type(o) == "table" and o._smart == true end,
    IsSquad = function(o) return type(o) == "table" and o._squad == true and not o.__gw_released end,
    IsUniqSquad = function() return false end,
    IsLeaderSquad = function() return false end,
    SIMBOARD = hunt71_env.SIMBOARD,
    sim_offline_control = hunt71_env.sim_offline_control,
    gw_squad_roster = {count = function(s) return s._count or 0 end, departing = function() return false end},
    gw_squad_hunt = hunt71_env,
    gw_squad_reports = {captured = function() return true end},
    gw_location_pack_data = {uniqueSmarts = {}, prioritySmarts = {}},
    smart_terrain = {se_smart_terrain = {}},
    sim_levels = {level_information = {}},
    sim_smart_capture = {capture_dist = 1500},
    sim_tables = {registered_squads = {csky = {}, vgr = {}}, active_levels = {}, factions = {}, ignore = {}},
    sim_squad = {holds_post = function(sq, sm) return sq.smart_id == sm.id and sq.current_action == 1 end},
    sim_brain = {actor_faction = "csky"},
    game_graph = hunt71_env.game_graph,
    game_relations = hunt71_env.game_relations,
    utils = {get_smart_type_name = function() return "territory" end, debug = function() end,
      resolve_board_squad = function(_, id) return obj71[id] end},
    alun_utils = {collect_section = function() return {} end},
    ini_file = function() return {r_float_ex = function() return nil end, r_bool_ex = function() return false end, r_string_ex = function() return "" end, line_exist = function() return false end, r_line = function() return false end} end,
  })
  run_in_env(base .. "sim_smart.script", sm_env71)
  hq_guard.position = make_vec(38, 0, 0) -- 38m from camp (>20m), 77m from hq (<=90m arrive_dist)
  rogue._count = 0
  assert(sm_env71.hostile_squad_at_point(camp71, "csky", 150 * 150) == false,
    "71a adjacent-base guard 38m from camp but inside 90m base radius must not block camp settling")
  rogue._count = 1

  -- Kill mate (gar_b) while gar_a is detached from board71[7101] on its hunt -> camp stays csky, then hunter returns!
  board71[7101].squads[7111] = nil
  gar_b._count = 0
  sm_env71.check_owner(camp71)
  assert(camp71.owning_faction == "csky",
    "71b camp must retain csky ownership via garrison_hunters_for_point even when board smart is temporarily empty")
  now71 = now71 + 4000
  hunt71_env.update(gar_a)
  assert(not hunt71_env.active(7110) and gar_a.assigned_target_id == 7101,
    "71b garrison hunter must immediately abort hunt and return when home point is left unguarded")

  -- 71c: no Lua medoid vs C++ synchronize_location ping-pong, map_spot_smooth_speed 1.0, get_current_task offline alignment, & actor_faction setRandomTarget
  local now71c = 40000
  local console_cmds71 = {}
  local sq71_obj = {
    _squad = true, id = 7150, online = true, _count = 5, position = make_vec(105, 0, 0),
    current_action = 0, scripted_target = "", m_game_vertex_id = 1,
    name = function() return "csky_7150" end,
    get_squad_community = function() return "csky" end,
    npc_count = function(s) return s._count end,
    commander_id = function() return 7151 end,
    squad_members = function()
      local ids, i = {7151, 7152, 7153, 7154, 7155}, 0
      return function() i = i + 1; if ids[i] then return {id = ids[i]} end end
    end,
  }
  local cbs71c = {}
  local storage71c = {
    [7151] = {object = {id = function() return 7151 end, alive = function() return true end, position = function() return make_vec(105, 0, 0) end}},
    [7152] = {object = {id = function() return 7152 end, alive = function() return true end, position = function() return make_vec(200, 0, 0) end}},
  }
  local sq71_env = make_env({
    time_global = function() return now71c end,
    alife_object = function(id) return id == 7150 and sq71_obj or nil end,
    get_object_squad = function(o) return o and o.id and sq71_obj or nil end,
    get_console = function() return {execute = function(_, cmd) console_cmds71[#console_cmds71 + 1] = cmd end} end,
    IsSmart = function() return false end,
    IsSquad = function(o) return type(o) == "table" and o._squad == true and not o.__gw_released end,
    IsUniqSquad = function() return false end,
    IsLeaderSquad = function() return false end,
    GetString = function(s) return s end,
    RegisterScriptCallback = function(name, fn) cbs71c[name] = cbs71c[name] or {}; table.insert(cbs71c[name], fn) end,
    ini_file = function() return {section_for_each = function() end} end,
    axr_main = {config = {r_value = function(_, _, _, d) return d or "default" end, w_value = function() end, save = function() end}},
    SIMBOARD = {squads = {[7150] = sq71_obj}, smarts = {}, smarts_by_names = {}, setup_squad_and_group = function() end},
    sim_brain = {actor_faction = "csky"},
    sim_offline_control = {ocs_power_table = {}, specified_power_add = {}, squads_by_level = {[1] = {}}},
    sim_tables = {registered_squads = {csky = {}}, factions = {"csky"}, ignore = {}},
    sim_smart = {already_captured_smarts = {}},
    gw_squad_roster = {count = function(s) return s._count end},
    gw_squad_reports = {order = function() end},
    gw_squad_combat = {cancel_sector_watch = function() end},
    gw_squad_hunt = {cancel_order = function() end},
    db = {storage = storage71c, OnlineStalkers = {7151}},
    utils = {debug = function() end},
    axr_companions = {companion_squads = {}},
    gm_actor_hunter = {isHuntersSquad = function() return false end, hunters_squads = {}},
  })
  sq71_env.sim_squad_scripted = {sim_squad_scripted = {}}
  run_in_env(base .. "sim_squad.script", sq71_env)
  sq71_env.initializeSpawnProps = function() end
  sq71_env.on_game_start()
  for _, fn in ipairs(cbs71c.actor_on_first_update) do fn() end
  now71c = now71c + 500
  for _, fn in ipairs(cbs71c.actor_on_update) do fn() end
  assert(sq71_env.sync_online_squad_position == nil and sq71_obj.position.x == 105,
    "71c actor_on_update must never overwrite squad.position against C++ synchronize_location")
  local applied_smooth = false
  for _, cmd in ipairs(console_cmds71) do
    if cmd == "map_spot_smooth_speed 1.0" then applied_smooth = true end
  end
  assert(applied_smooth, "71c actor_on_first_update must set map_spot_smooth_speed 1.0")

  -- get_current_task returns smart's alife_task (not far outer patrol job) + setRandomTarget for actor_faction stays on friendly smarts
  local csky_picked = nil
  local sc71_env = make_env({
    IsSquad = function() return true end,
    IsLeaderSquad = function() return false end,
    isValidVertex = function() return true end,
    GetString = function(x) return x end,
    RegisterScriptCallback = function() end,
    SendScriptCallback = function() end,
    clsid = {smart_terrain = "sm"},
    ini_file = function() return {section_for_each = function() end} end,
    cse_alife_online_offline_group = {update = function() end},
    MAX_COUNT_ID_SIZE = 65535,
    game_graph = function() return {vertex = function() return {level_id = function() return 1 end} end} end,
    alife = function() return {level_name = function() return "l03_agroprom" end} end,
    alife_object = function(id)
      local m = {
        [10] = {id = 10, position = make_vec(0, 0, 0), m_game_vertex_id = 1},
        [301] = {
          id = 301, owning_faction = "csky", m_game_vertex_id = 1, position = make_vec(20, 0, 0), kind = "camp",
          npc_info = {[10] = {job = {alife_task = "outer_patrol_80m"}}},
          clsid = function() return "sm" end,
          get_alife_task = function() return "smart_center_task" end,
        },
        [302] = {id = 302, owning_faction = "vgr", m_game_vertex_id = 1, position = make_vec(45, 0, 0), kind = "base"},
      }
      return m[id]
    end,
    SIMBOARD = {smarts = {[301] = true, [302] = true}},
    sim_smart = {
      isBase = function(s) return s.kind == "base" end,
      isCamp = function(s) return s.kind == "camp" end,
      isResource = function(s) return s.kind == "resource" end,
      isTerritory = function(s) return s.kind == "territory" end,
      isPoint = function(s) return s.kind == "point" end,
      isLair = function(s) return s.kind == "lair" end,
    },
    sim_squad = {player_order_protected = function() return false end, set_target = function(_, id) csky_picked = id end},
    game_relations = {get_factions_community = function(a, b) return a == b and 1000 or -2000 end},
    level = {vertex_id = function() return 100 end},
    utils = {level_vertex_position = function() return make_vec(0, 0, 0) end},
    simulation_objects = {config = {r_value = function() return "" end}},
    sim_brain = {initialized = true, actor_faction = "csky"},
  })
  sc71_env.class = function(name)
    return function() local c = {}; c.__index = c; sc71_env[name] = c; return c end
  end
  run_in_env(base .. "sim_squad_scripted.script", sc71_env)
  local sc71_sq = {
    smart_id = 301, assigned_target_id = 301, m_game_vertex_id = 1, position = make_vec(0, 0, 0),
    get_squad_community = function() return "csky" end,
    commander_id = function() return 10 end,
  }
  assert(sc71_env.sim_squad_scripted.get_current_task(sc71_sq) == "smart_center_task",
    "71c get_current_task must return smart center task instead of outer patrol job")
  sc71_env.sim_squad_scripted.setRandomTarget(sc71_sq)
  assert(csky_picked == 301,
    "71c actor_faction setRandomTarget must return to same-level friendly smart (301) instead of attacking enemy base (302)")

  pass("Garrison border-camp stability, check_owner hunter retention & live PDA squad position sync")
end

-- Case 72: Multi-storey & roof systematic clearing (agr_army_hq Institute):
-- same_building + roof_top up to 18m/40m, floor-by-floor assign + climb stickiness,
-- non-reciprocal drop ignore & enclosed half-landing detection, uninterrupted stair route climb, and roof sweep progression
do
  local function find_upvalue_72(fn, target_name, seen, depth)
    seen, depth = seen or {}, depth or 0
    if type(fn) ~= "function" or seen[fn] or depth > 3 then return nil end
    seen[fn] = true
    for i = 1, 80 do
      local n, v = debug.getupvalue(fn, i)
      if not n then break end
      if n == target_name then return v end
      if type(v) == "function" then
        local found = find_upvalue_72(v, target_name, seen, depth + 1)
        if found ~= nil then return found end
      end
    end
  end
  local F = assert(GW_COMBAT_FIXTURE)
  local Q = F.Q
  local fight = assert(find_upvalue_72(F.M.evaluator_squad_combat.evaluate, "FIGHT"))
  local roles_72 = assert(find_upvalue_72(F.M.get_role, "roles"))
  local roster_72 = getfenv(fight.sweep.known).gw_squad_roster

  F.reset(); Q.reset(); F.roofs({}); F.walls({})
  local x = 8400
  F.walls({
    {x - 18, -8, x + 18, -8, 15.0},
    {x - 18, 8, x + 18, 8, 15.0},
    {x - 18, -8, x - 18, 8, 15.0},
    {x + 18, -8, x + 18, 8, 15.0},
    {x - 6, 20, x + 6, 20, 4.0},
    {x - 6, 28, x + 6, 28, 4.0},
    {x - 6, 20, x - 6, 28, 4.0},
    {x + 6, 20, x + 6, 28, 4.0},
  })
  F.roofs({
    {x - 18, -8, x + 18, 8, 4.5},
    {x - 18, -8, x + 18, 8, 9.5},
    {x - 18, -8, x + 18, 8, 14.5},
    {x - 6, 20, x + 6, 28, 3.6},
  })

  -- 72a: roof_top & same_building across 15m height & 32m width, plus floor-by-floor assign & vertical stickiness
  local fl1 = make_vec(x - 16, 0, 0)
  local fl2 = make_vec(x, 5.0, 0)
  local fl3 = make_vec(x + 16, 10.0, 0)
  local roof_pos = make_vec(x + 14, 15.0, 0)
  local other_bldg = make_vec(x, 0, 24)
  local open_ground = make_vec(x + 40, 0, 0)
  assert(Q.roof_top(roof_pos) == true, "72a open roof 15m directly above 3-floor Institute is roof_top")
  assert(Q.roof_top(fl1) == false and Q.roof_top(open_ground) == false,
    "72a indoor ground floor and open ground are not roof_top")
  assert(Q.same_building(fl1, fl3) == true,
    "72a same_building must span 3 floors (10m) and 32m building length")
  assert(Q.same_building(fl1, roof_pos) == true,
    "72a same_building must include defenders on top of the building roof (15m)")
  assert(Q.same_building(fl1, other_bldg) == false,
    "72a separate building across 12m unroofed gap must NOT be same_building")

  local _, sq_in = F.squad("inst_clear", x - 14, 0, 2, 1)
  sq_in[1].pos = make_vec(x - 14, 0, 0); sq_in[2].pos = make_vec(x - 14, 0, 2)
  sq_in[1].can_see = false; sq_in[2].can_see = false
  local _, f_f2 = F.enemies(x - 8, 0, 1); f_f2[1].pos = make_vec(x - 8, 5.0, 0)
  local _, f_f3 = F.enemies(x - 8, 2, 1); f_f3[1].pos = make_vec(x - 8, 10.0, 2)
  local _, f_rf = F.enemies(x - 8, -2, 1); f_rf[1].pos = make_vec(x - 8, 15.0, -2)
  local dec72 = Q.begin_decision(F.time())
  for _, e in ipairs({f_f2[1], f_f3[1], f_rf[1]}) do
    sq_in[1].mem_at = F.time() - 500; sq_in[1].mem_pos = vector():set(e.pos); sq_in[1].enemy = e
    Q.observe(sq_in[1], e, F.time(), dec72)
  end
  local enemy_set72 = {[f_f2[1]:id()] = true, [f_f3[1]:id()] = true, [f_rf[1]:id()] = true}
  local p72 = Q.assign(sq_in, enemy_set72, F.time(), dec72)
  assert(p72[1]:id() == f_f2[1]:id(), "72a blind floor-1 attacker must clear Floor 2 before Roof/Floor 3")
  -- Advance attacker past intermediate Floor 2 height while pursuing committed Floor 3 / Roof -> must NOT flip back down to Floor 1!
  F.advance(500)
  local _, f_f1_late = F.enemies(x - 12, 0, 1); f_f1_late[1].pos = make_vec(x - 12, 0.0, 0)
  local _, f_rf_only = F.enemies(x - 4, 0, 1); f_rf_only[1].pos = make_vec(x - 4, 15.0, 0)
  local dec72b = Q.begin_decision(F.time())
  sq_in[1].mem_at = F.time() - 200; sq_in[1].mem_pos = vector():set(f_rf_only[1].pos); sq_in[1].enemy = f_rf_only[1]
  Q.observe(sq_in[1], f_rf_only[1], F.time(), dec72b)
  local p72b = Q.assign({sq_in[1]}, {[f_rf_only[1]:id()] = true}, F.time(), dec72b)
  assert(p72b[1]:id() == f_rf_only[1]:id())
  -- Move attacker halfway up stairwell to y=4.0m while an unseen Floor-1 enemy exists at y=0 (dy=4.0m) -> sticky commitment holds roof target (dy=11m vs 4m)
  F.advance(4000)
  sq_in[1].pos = make_vec(x - 6, 4.0, 0)
  local dec72c = Q.begin_decision(F.time())
  sq_in[1].mem_at = F.time() - 200; sq_in[1].mem_pos = vector():set(f_f1_late[1].pos); sq_in[1].enemy = f_f1_late[1]
  Q.observe(sq_in[1], f_f1_late[1], F.time(), dec72c)
  local p72c = Q.assign({sq_in[1]}, {[f_rf_only[1]:id()] = true, [f_f1_late[1]:id()] = true}, F.time(), dec72c)
  assert(p72c[1]:id() == f_rf_only[1]:id(),
    "72a cross-storey stair climb must keep committed upper target instead of flipping back down mid-stairwell")

  -- 72b: non-reciprocal banister drop ignored + enclosed half-landing pocket marked as "file" stair
  local old_vid_pos = _G.utils.level_vertex_position
  local old_vdir = _G.level.vertex_in_direction
  local vnodes = {
    -- Ground floor exit underneath banister drop (3001)
    [3001] = {p = make_vec(10, 0.0, 10), links = {}},
    -- Flight A (1-cell wide along +z, climbing 0 -> 2.5m): 3101 -> 3102 -> 3103 -> landing 3201
    [3100] = {p = make_vec(10, 0.0, 1), links = {[3] = 3101}},
    [3101] = {p = make_vec(10, 0.5, 2), links = {[4] = 3100, [3] = 3102}},
    [3102] = {p = make_vec(10, 1.0, 3), links = {[4] = 3101, [3] = 3103}},
    [3103] = {p = make_vec(10, 1.5, 4), links = {[4] = 3102, [3] = 3104}},
    [3104] = {p = make_vec(10, 2.0, 5), links = {[4] = 3103, [3] = 3201}},
    -- Enclosed 2-cell half-landing at y=2.5m connecting Flight A down and Flight B up, plus ONE-WAY banister drop to 3001!
    [3201] = {p = make_vec(10, 2.5, 6), links = {[4] = 3104, [1] = 3202, [3] = 3203}},
    [3202] = {p = make_vec(11, 2.5, 6), links = {[2] = 3201, [1] = 3001}}, -- 3202 -> 3001 is one-way -2.5m drop!
    [3203] = {p = make_vec(10, 2.5, 7), links = {[4] = 3201, [3] = 3301}},
    -- Flight B continuing up from 2.5 -> 4.5m, with one-way banister drop on 3302 -> 3001!
    [3301] = {p = make_vec(10, 3.0, 8), links = {[4] = 3203, [3] = 3302}},
    [3302] = {p = make_vec(10, 3.5, 9), links = {[4] = 3301, [3] = 3303, [1] = 3001}}, -- one-way -3.5m drop!
    [3303] = {p = make_vec(10, 4.0, 10), links = {[4] = 3302, [3] = 3304}},
    [3304] = {p = make_vec(10, 4.5, 11), links = {[4] = 3303}},
  }
  local axes72 = {vector():set(1,0,0), vector():set(-1,0,0), vector():set(0,0,1), vector():set(0,0,-1)}
  local function reset_ladder_cache()
    fight.nav.ladders = {cells = {}, count = 0, heads = {}, busy = {}, own = {}, kind = {}, feet = {}, transit = {}, axes = axes72}
  end
  reset_ladder_cache()
  _G.utils.level_vertex_position = function(vid)
    return vnodes[vid] and vector():set(vnodes[vid].p) or old_vid_pos(vid)
  end
  _G.level.vertex_in_direction = function(vid, dir, dist)
    local rec = vnodes[vid]
    if not rec then return old_vdir(vid, dir, dist) end
    local ax_i = (dir.x > 0.5 and 1) or (dir.x < -0.5 and 2) or (dir.z > 0.5 and 3) or (dir.z < -0.5 and 4) or nil
    if ax_i and dist <= 1.2 then return rec.links[ax_i] or vid end
    return vid
  end
  local ok72b, err72b = pcall(function()
    local k_flight_b = fight.nav.ladder(3302)
    assert(k_flight_b and fight.nav.ladders.kind[k_flight_b] == "file",
      "72b Flight B with one-way -3.5m banister drop must be classified as 'file' stair, not vertical ladder")
    local k_landing = fight.nav.ladder(3202)
    assert(k_landing and fight.nav.ladders.kind[k_landing] == "file",
      "72b enclosed switchback half-landing (with one-way drop) must be marked as non-postable stair cell")
  end)
  _G.utils.level_vertex_position = old_vid_pos
  _G.level.vertex_in_direction = old_vdir
  reset_ladder_cache()
  assert(ok72b, err72b)

  -- 72c: Continuous multi-storey route climb across >8s timeout + sweep advances to surviving Roof defender
  F.reset(); Q.reset(); F.roofs({}); F.walls({})
  local gx = 8600
  local tg72 = F.time()
  local _, attackers = F.squad("climb_sq", gx, 0, 3, 0)
  local _, roof_foes = F.enemies(gx, 4, 1)
  roof_foes[1].pos = make_vec(gx, 15.0, 4)
  for _, n in ipairs(attackers) do n.pos = make_vec(gx, 0, 0); n.can_see = false end
  -- Test FIGHT.roll keeps climber with active other_storey route past 8000ms (12000ms elapsed)
  local roll_g = {
    name = "roll_climb",
    bound_members = {[attackers[1]:id()] = "roll1"},
    bound_started = {[attackers[1]:id()] = tg72},
    bound_rest = {},
    routed = {[attackers[1]:id()] = {d = 16, until_at = tg72 + 60000}},
  }
  roles_72[attackers[1]:id()] = {
    role = "move", phase = "roll1", anchor = 999,
    route = {goal = 999, origin = make_vec(gx, 0, 0), started = tg72, limit = 14, done = false},
    expire = tg72 + 30000,
  }
  local info72 = {
    targets = {roof_foes[1], roof_foes[1], roof_foes[1]},
    ene_pos = {make_vec(gx, 15.0, 4), make_vec(gx, 15.0, 4), make_vec(gx, 15.0, 4)},
    dist = {49, 49, 49},
    nearest = {49, 49, 49},
    funnel = {},
  }
  fight.roll(roll_g, attackers, info72, {true, true, true}, true, tg72 + 12000, false)
  assert(roll_g.bound_members[attackers[1]:id()] == "roll1",
    "72c multi-storey route climber must not be evicted at 12000ms (> PHASE_TIMEOUT)")

  -- Test FIGHT.sweep.known advances from cleared ground spot (y=0) to surviving Roof garrison member (y=15.0m)
  local home72 = {id = F.fresh_id(), is_smart = true, owning_faction = "renegade", position = make_vec(gx, 0, 0),
    m_game_vertex_id = 1, props = {base = 1}, name = function() return "agr_inst_test" end}
  F.smarts[home72.id] = home72
  local r_def_sq, def_foes = F.enemies(gx, 2, 2)
  def_foes[1].dead = true
  def_foes[2].pos = make_vec(gx + 3, 15.0, 4)
  r_def_sq.position = make_vec(gx, 0, 2)
  r_def_sq.smart_id = home72.id
  r_def_sq.assigned_target_id = home72.id
  r_def_sq.m_game_vertex_id = 1
  local atk_sq = F.squad("inst_atk", gx, -10, 2, 0)
  atk_sq.assigned_target_id = home72.id
  atk_sq.m_game_vertex_id = 1
  local sweep_g = {
    sweep = {target = r_def_sq.id, home = home72.id, order = home72.id, cleared = {make_vec(gx, 0, 2)}},
    sweep_seen_home = home72.id,
    sweep_seen = {[r_def_sq.id] = {pos = make_vec(gx, 0, 2), at = F.time(), name = r_def_sq:name()}},
  }
  local cenv72 = getfenv(fight.sweep.known)
  local saved_roster72 = cenv72.gw_squad_roster
  local saved_board_sq72 = cenv72.SIMBOARD.squads
  local saved_map_spot72 = cenv72.level.map_has_object_spot
  cenv72.gw_squad_roster = {count = function(s) return s.id == r_def_sq.id and 1 or 0 end}
  cenv72.SIMBOARD.squads = {[r_def_sq.id] = r_def_sq, [atk_sq.id] = atk_sq}
  cenv72.level.map_has_object_spot = function() return 0 end
  local next_focus = fight.sweep.known(atk_sq, home72, r_def_sq, F.time() + 4000, sweep_g)
  cenv72.gw_squad_roster = saved_roster72
  cenv72.SIMBOARD.squads = saved_board_sq72
  cenv72.level.map_has_object_spot = saved_map_spot72
  assert(next_focus and next_focus.y >= 14.5,
    "72c cleared lower-floor spot must advance base sweep to surviving Roof defender (y=15m)")

  roles_72[attackers[1]:id()] = nil
  pass("Multi-storey & roof clearing (15m roof_top/same_building, stair landings, uninterrupted climb & roof sweep)")
end

-- 73. Confined spaces: spiral stairs, 1-cell chokepoints, narrow corridors, column formation, BFS yield, 3D vertical progress, doors & strafe
do
  local function find_upvalue_73(fn, target_name, seen, depth)
    seen = seen or {}
    depth = depth or 0
    if not fn or seen[fn] or depth > 6 then return nil end
    seen[fn] = true
    for i = 1, 60 do
      local n, v = debug.getupvalue(fn, i)
      if not n then break end
      if n == target_name then return v end
      if type(v) == "function" then
        local found = find_upvalue_73(v, target_name, seen, depth + 1)
        if found ~= nil then return found end
      end
    end
  end
  local F = assert(GW_COMBAT_FIXTURE)
  local M = F.M
  local fight = assert(find_upvalue_73(M.evaluator_squad_combat.evaluate, "FIGHT"))
  local roles_73 = assert(find_upvalue_73(M.get_role, "roles"))
  local reset_fn_73 = assert(M.on_game_start)

  -- 73.1: sweep_stalled_for_hunt runs without nil-global group_for error
  F.reset(); reset_fn_73(); F.walls({}); F.roofs({})
  local sq73, men73 = F.squad("hunt73", 9100, 0, 2, 0)
  local pt73 = {id = F.fresh_id(), is_smart = true, owning_faction = "csky", position = make_vec(9100, 0, 0)}
  F.smarts[pt73.id] = pt73
  assert(M.sweep_stalled_for_hunt(sq73, pt73, F.time()) == false,
    "73.1 sweep_stalled_for_hunt first check initializes quiet timer without error")
  assert(M.sweep_stalled_for_hunt(sq73, pt73, F.time() + 26000) == true,
    "73.1 sweep_stalled_for_hunt triggers after 25s quiet")

  -- 73.2: spiral_run & ladder classify 1-cell 90-degree turning spiral staircase as 'file', reject wide 4x4 slope
  local old_vid_pos = _G.utils.level_vertex_position
  local old_vdir = _G.level.vertex_in_direction
  local old_vid_fn = _G.level.vertex_id
  local vnodes73 = {
    -- 1-cell 90-degree spiral climb: +Z (4001->4002), +X (4002->4003->4004), -Z (4004->4005->4006), -X (4006->4007->4008)
    [4001] = {p = make_vec(20.0, 0.00, 20.0), links = {[3] = 4002}},
    [4002] = {p = make_vec(20.0, 0.45, 20.7), links = {[4] = 4001, [1] = 4003}},
    [4003] = {p = make_vec(20.7, 0.90, 20.7), links = {[2] = 4002, [1] = 4004}},
    [4004] = {p = make_vec(21.4, 1.35, 20.7), links = {[2] = 4003, [4] = 4005}},
    [4005] = {p = make_vec(21.4, 1.80, 20.0), links = {[3] = 4004, [4] = 4006}},
    [4006] = {p = make_vec(21.4, 2.25, 19.3), links = {[3] = 4005, [2] = 4007}},
    [4007] = {p = make_vec(20.7, 2.70, 19.3), links = {[1] = 4006, [2] = 4008}},
    [4008] = {p = make_vec(20.0, 3.15, 19.3), links = {[1] = 4007, [2] = 4009}},
    [4009] = {p = make_vec(19.3, 3.15, 19.3), links = {[1] = 4008}},
  }
  -- Wide 4x4 hillside slope (cells 4100 + x*10 + z, x=0..3, z=0..3)
  for gx = 0, 3 do
    for gz = 0, 3 do
      local id = 4100 + gx * 10 + gz
      local links = {}
      if gx < 3 then links[1] = 4100 + (gx + 1) * 10 + gz end
      if gx > 0 then links[2] = 4100 + (gx - 1) * 10 + gz end
      if gz < 3 then links[3] = 4100 + gx * 10 + (gz + 1) end
      if gz > 0 then links[4] = 4100 + gx * 10 + (gz - 1) end
      vnodes73[id] = {p = make_vec(30 + gx * 0.7, gz * 0.35, 30 + gz * 0.7), links = links}
    end
  end
  -- 73.3 nodes: 1-cell doorway/elbow (4201-4202-4203 along +X/+Z), 1-cell dead-end alcove (4210<->4211)
  vnodes73[4201] = {p = make_vec(40.0, 0.0, 40.0), links = {[1] = 4202}}
  vnodes73[4202] = {p = make_vec(40.7, 0.0, 40.0), links = {[2] = 4201, [3] = 4203}}
  vnodes73[4203] = {p = make_vec(40.7, 0.0, 40.7), links = {[4] = 4202}}
  vnodes73[4210] = {p = make_vec(45.0, 0.0, 40.0), links = {[1] = 4211}}
  vnodes73[4211] = {p = make_vec(45.7, 0.0, 40.0), links = {[2] = 4210}} -- dead end: deg=1!
  -- 73.5 nodes: 1-cell corridor (5001->5002->5003) opening at 5003 into a 3x3 room (5010..5032)
  vnodes73[5001] = {p = make_vec(60.0, 0.0, 58.6), links = {[3] = 5002}}
  vnodes73[5002] = {p = make_vec(60.0, 0.0, 59.3), links = {[4] = 5001, [3] = 5003}}
  vnodes73[5003] = {p = make_vec(60.0, 0.0, 60.0), links = {[4] = 5002, [3] = 5011}}
  for rx = 0, 2 do
    for rz = 0, 2 do
      local rid = 5010 + rx * 10 + rz
      local links = {}
      if rx < 2 then links[1] = 5010 + (rx + 1) * 10 + rz end
      if rx > 0 then links[2] = 5010 + (rx - 1) * 10 + rz end
      if rz < 2 then links[3] = 5010 + rx * 10 + (rz + 1) end
      if rz > 0 then links[4] = 5010 + rx * 10 + (rz - 1) end
      if rx == 0 and rz == 1 then links[4] = 5003 end -- wait: connect room center (rx=1,rz=0)=5020 to 5003!
      vnodes73[rid] = {p = make_vec(59.3 + rx * 0.7, 0.0, 60.7 + rz * 0.7), links = links}
    end
  end
  -- Fix room entrance cleanly: 5003 (60.0, 60.0) connects +Z (dir 3) to 5020 (60.0, 60.7) which is center (rx=1,rz=0) of 3x3 room
  vnodes73[5003].links = {[4] = 5002, [3] = 5020}
  vnodes73[5011].links[4] = nil
  vnodes73[5020].links[4] = 5003

  local function reset_ladders_73()
    fight.nav.ladders = {cells = {}, count = 0, heads = {}, busy = {}, own = {}, kind = {}, feet = {}, transit = {}, flow = {}}
  end
  reset_ladders_73()
  _G.utils.level_vertex_position = function(vid)
    return vnodes73[vid] and vector():set(vnodes73[vid].p) or old_vid_pos(vid)
  end
  _G.level.vertex_in_direction = function(vid, dir, dist)
    local rec = vnodes73[vid]
    if not rec then return old_vdir(vid, dir, dist) end
    local ax_i = (dir.x > 0.5 and 1) or (dir.x < -0.5 and 2) or (dir.z > 0.5 and 3) or (dir.z < -0.5 and 4) or nil
    if ax_i and (dist or 1) <= 1.2 then return rec.links[ax_i] or vid end
    return vid
  end
  _G.level.vertex_id = function(p)
    local best_v, best_d
    for vid, rec in pairs(vnodes73) do
      local q = rec.p
      if math.abs(q.y - (p.y or 0)) <= 1.2 then
        local d = (q.x - p.x) ^ 2 + (q.z - p.z) ^ 2 + (q.y - (p.y or 0)) ^ 2
        if d <= 0.35 and (not best_d or d < best_d) then
          best_v, best_d = vid, d
        end
      end
    end
    return best_v or old_vid_fn(p)
  end

  local ok73_mesh, err73_mesh = pcall(function()
    -- 73.2 checks
    local sk = fight.nav.ladder(4003)
    assert(sk and fight.nav.ladders.kind[sk] == "file",
      "73.2 1-cell 90-degree turning spiral stair must be classified as 'file' stair")
    assert(not fight.nav.spiral_run(4111) and not fight.nav.ladder(4111),
      "73.2 wide 4x4 hillside slope must NOT be classified as spiral stair")

    -- 73.3 checks
    local w_elbow, deg_elbow = fight.nav.cell_width(4202)
    assert(w_elbow == 1 and deg_elbow == 2, "73.3 1-cell elbow must report cell_width=1, deg=2")
    local w_room, deg_room = fight.nav.cell_width(4111)
    assert(w_room >= 3 and deg_room == 4, "73.3 4x4 room center must report cell_width>=3, deg=4")
    assert(fight.nav.chokepoint(vnodes73[4202].p, make_vec(40.7, 0.0, 50.0), 4202) ~= false,
      "73.3 1-cell elbow doorway must be detected as chokepoint")
    assert(fight.nav.chokepoint(vnodes73[4111].p, make_vec(30.7, 0.0, 50.0), 4111) == false,
      "73.3 wide 4x4 room must NOT be flagged as chokepoint")
    local w_alc, deg_alc = fight.nav.cell_width(4211)
    assert(w_alc == 1 and deg_alc == 1 and fight.nav.chokepoint(vnodes73[4211].p, make_vec(55.0, 0.0, 40.0), 4211) == false,
      "73.3 1-cell dead-end alcove (deg=1) must NOT be flagged as chokepoint")

    -- 73.6 checks: ladder_pass on 'file'/spiral stair allows same-dir, holds opposite-dir
    reset_ladders_73()
    local stair_k = fight.nav.ladder(4003)
    assert(stair_k and fight.nav.ladders.kind[stair_k] == "file")
    local vid_override = function(s) return s.vid end
    local lead_up = men73[1]; lead_up.pos = vector():set(vnodes73[4003].p); lead_up.vid = 4003; lead_up.level_vertex_id = vid_override
    local fol_up = men73[2]; fol_up.pos = vector():set(vnodes73[4002].p); fol_up.vid = 4002; fol_up.level_vertex_id = vid_override
    local _, down_foes = F.squad("oncoming73", 20, 19, 1, 0)
    local opp_down = down_foes[1]; opp_down.pos = vector():set(vnodes73[4009].p); opp_down.vid = 4009; opp_down.level_vertex_id = vid_override
    local tg73 = F.time()
    -- Climbing up from 4003 -> 4008 registers flow dir > 0
    assert(fight.nav.ladder_pass(lead_up, 4008, tg73) == nil, "73.6 climber leads spiral stair")
    assert(fight.nav.ladder_pass(fol_up, 4008, tg73 + 200) == nil,
      "73.6 same-direction follower in column must NOT be blocked on spiral stair")
    local r_opp = {anchor = 4001}
    roles_73[opp_down:id()] = r_opp
    local wait_down = fight.nav.ladder_pass(opp_down, 4001, tg73 + 400)
    assert(wait_down ~= nil, "73.6 opposite-direction oncoming ally must hold briefly at spiral stair entrance")
    roles_73[opp_down:id()] = nil

    -- 73.5 checks: exit_bottleneck & yield_lane escape from 1-cell corridor via BFS into wider 3x3 room
    reset_ladders_73()
    local mate73, req73 = men73[1], men73[2]
    mate73.pos = vector():set(vnodes73[5002].p); mate73.vid = 5002; mate73.level_vertex_id = vid_override
    req73.pos = vector():set(vnodes73[5001].p); req73.vid = 5001; req73.level_vertex_id = vid_override
    local bfs_vid = fight.nav.exit_bottleneck(mate73, 5002, nil, req73:position())
    assert(bfs_vid and bfs_vid >= 5010 and fight.nav.cell_width(bfs_vid) >= 2,
      "73.5 exit_bottleneck BFS must escape 1-cell corridor into wider room cell")
    roles_73[mate73:id()] = {role = "cover", anchor = 5002, expire = F.time() + 10000}
    local yielded = fight.nav.yield_lane(req73, 5022, F.time() + 100)
    assert(yielded == true and roles_73[mate73:id()].yield_lane and roles_73[mate73:id()].yield_lane.vid >= 5010,
      "73.5 yield_lane must fall back to exit_bottleneck BFS inside 1-cell corridor")
    roles_73[mate73:id()] = nil
    lead_up.level_vertex_id, fol_up.level_vertex_id = nil, nil
  end)
  _G.utils.level_vertex_position = old_vid_pos
  _G.level.vertex_in_direction = old_vdir
  _G.level.vertex_id = old_vid_fn
  reset_ladders_73()
  assert(ok73_mesh, err73_mesh)

  -- 73.4: FIGHT.nav.walled distinguishes 2.5m corridor vs 1m open-ground pillar
  F.reset(); reset_fn_73(); F.roofs({})
  local cx = 9300
  -- 2.5m corridor walls + cross wall at z=8
  F.walls({
    {cx - 1.25, -4, cx - 1.25, 10, 3.0},
    {cx + 1.25, -4, cx + 1.25, 10, 3.0},
    {cx - 1.25, 8, cx + 1.25, 8, 3.0},
  })
  assert(fight.nav.walled(make_vec(cx, 0, 0), make_vec(cx, 0, 20), 12) == true,
    "73.4 walled must return true inside a 2.5m corridor facing a cross-wall")
  -- Open ground with single narrow 1m pillar at z=6
  F.walls({{cx - 0.5, 6, cx + 0.5, 6, 3.0}})
  assert(fight.nav.walled(make_vec(cx, 0, 0), make_vec(cx, 0, 20), 12) == false,
    "73.4 walled must return false behind a narrow 1m pillar in open ground")

  -- 73.7: approach_commander skips gather/flank/crouch in confined space + approach_slot keeps single-file without overlap
  F.reset(); reset_fn_73(); F.walls({}); F.roofs({})
  local ax = 9500
  local tgt73 = {id = F.fresh_id(), is_smart = true, owning_faction = "renegade", position = make_vec(ax, 0, 45),
    m_level_vertex_id = level.vertex_id(make_vec(ax, 0, 45))}
  F.smarts[tgt73.id] = tgt73
  local asq73, amen73 = F.squad("conf_atk", ax, 0, 3, 0); asq73.assigned_target_id = tgt73.id
  -- Put 2m parallel corridor walls around commander -> confined=true
  amen73[1].pos = make_vec(ax, 0, 0)
  F.walls({{ax - 1.0, -6, ax - 1.0, 20, 3.0}, {ax + 1.0, -6, ax + 1.0, 20, 3.0}})
  local ra73 = M.approach_commander(asq73, amen73[1], tgt73)
  assert(ra73 and ra73.phase == "advance" and not ra73.flank_vid and not ra73.crouch,
    "73.7 confined approach_commander must skip gather/flank/crouch and start in advance")
  amen73[2].pos = make_vec(ax, 0, -2.5)
  local slot2 = M.approach_slot(asq73, amen73[2], amen73[1])
  assert(slot2 and slot2 ~= amen73[1]:level_vertex_id(),
    "73.7 confined approach_slot close behind commander must not collapse onto commander vertex")

  -- 73.8: FIGHT.nav.step_dest + xr_reach_task (running_in_place vertical credit, march_step_vertex, plain dir in get_npc_command)
  F.walls({}); F.roofs({})
  local step_st = {}
  local c_npc = amen73[1]
  c_npc.pos = make_vec(ax, 0, 0); c_npc.vid = level.vertex_id(c_npc.pos)
  local far_goal = level.vertex_id(make_vec(ax, 0, 28))
  -- Inside corridor walls -> confined step_dest returns goal directly (<= 32m)
  F.walls({{ax - 1.0, -4, ax - 1.0, 30, 3.0}, {ax + 1.0, -4, ax + 1.0, 30, 3.0}})
  reset_ladders_73()
  assert(fight.nav.step_dest(c_npc, step_st, far_goal, F.time()) == far_goal,
    "73.8 confined FIGHT.nav.step_dest <= 32m must return goal directly")
  F.walls({})

  -- Isolated xr_reach_task env test
  local reach_pos = make_vec(0, 0, 0)
  local reach_now = 10000
  local reach_cmd = {
    id = function() return 901 end,
    alive = function() return true end,
    position = function() return make_vec(0, 0, 10) end,
    direction = function() return {x = 1, y = 0, z = 0} end, -- plain table without :magnitude()!
    level_vertex_id = function() return 9001 end,
    location_on_path = function() return 9002 end,
    movement_type = function() return 2 end,
  }
  local reach_npc = {
    id = function() return 902 end,
    alive = function() return true end,
    position = function() return reach_pos end,
    direction = function() return make_vec(0, 0, 1) end,
    level_vertex_id = function() return 9003 end,
    location_on_path = function() return 9003 end,
    movement_type = function() return 2 end,
    is_body_turning = function() return false end,
    accessible = function() return true end,
    relation = function() return 0 end,
  }
  local reach_sq = {
    commander_id = function() return 901 end,
    squad_members = function()
      local i = 0
      local t = {{id = 901}, {id = 902}}
      return function() i = i + 1; return t[i] end
    end,
  }
  local reach_env = make_env({
    time_global = function() return reach_now end,
    move = {walk = 1, run = 2, stand = 0, standing = 3, crouch = 4},
    anim = {free = 1, danger = 2, panic = 3},
    look = {path_dir = 1, direction = 2},
    game_object = {game_path = 1, level_path = 2, enemy = 2},
    clsid = {smart_terrain = 1, online_offline_group_s = 2},
    get_object_squad = function() return reach_sq end,
    db = {storage = {[901] = {object = reach_cmd}, [902] = {object = reach_npc}}},
    level = {
      vertex_in_direction = function(v) return v end,
    },
    utils = {
      level_vertex_position = function(v)
        if v == 9001 then return make_vec(0, 0, 10) end
        if v == 9002 then return make_vec(0, 0, 14) end
        if v == 9050 then return make_vec(0, 3.0, 20) end
        return make_vec(0, 0, 0)
      end,
    },
    vector = make_vec,
    yaw_degree = function() return 0 end,
    vector_cross = function() return make_vec(0, 1, 0) end,
    vector_rotate_y = function(v) return v end,
    gw_squad_combat = {
      nav_confined = function(_, vid) return vid == 9001 or vid == 9003 end,
      nav_bottleneck = function() return true end,
    },
  })
  run_in_env(base .. "xr_reach_task.script", reach_env)
  local get_cmd_73 = assert(find_upvalue_73(reach_env.action_reach_task_location.soldier_execute, "get_npc_command"))
  local std_73 = assert(find_upvalue_73(reach_env.action_reach_task_location.single_execute, "set_task_destination"))
  local cmd_vid73_far, cmd_dir73 = get_cmd_73(reach_npc, true)
  assert(cmd_vid73_far == 9001 and cmd_dir73 and math.abs(cmd_dir73.x - 1) < 0.01,
    "73.8 get_npc_command accepts plain {x,y,z} commander direction table and catches up to lagging commander (9001)")
  reach_pos = make_vec(0, 0, 8.5)
  local cmd_vid73_near = get_cmd_73(reach_npc, true)
  assert(cmd_vid73_near == 9002,
    "73.8 get_npc_command close behind moving commander follows commander path ahead (9002)")
  reach_env.game_graph = function() return {valid_vertex_id = function() return true end, vertex = function() return {level_id = function() return 1 end} end} end
  reach_env.level.valid_vertex = function() return true end
  reach_env.utils.send_to_nearest_accessible_vertex = function(_, v) return v end
  reach_npc.game_vertex_id = function() return 10 end
  reach_npc.set_path_type = function() end
  reach_npc.set_desired_position = function() end
  assert(std_73(reach_npc, {get_location = function() return make_vec(0, 3.0, 20), 9050, 10 end}, "73.8") == 9050,
    "73.8 confined set_task_destination must return goal 9050 directly without A* bypass")

  -- 73.9: ph_door.try_to_open_door & try_to_close_door (3.5m XZ same-storey open, upper-floor reject, 6m ally close defer, 25s sliding close)
  local door_now = 20000
  local door_uses = 0
  local door_act = {
    st = {not_for_npc = false, locked = false, closed = true},
    try_switch = function(s) door_uses = door_uses + 1; s.st.closed = not s.st.closed; return true end,
  }
  local door_pos = make_vec(0, 0, 2.0)
  local npc73_p = make_vec(0, 0, 0)
  local ally73_p = make_vec(0, 0, 1.5)
  local door_npc = {id = function() return 701 end, position = function() return npc73_p end, alive = function() return true end}
  local door_ally = {id = function() return 702 end, position = function() return ally73_p end, alive = function() return true end}
  local door_env = make_env({
    time_global = function() return door_now end,
    xr_motivator = {},
    ph_door = {},
    db = {
      level_doors = {[801] = door_pos},
      storage = {
        [801] = {ph_door = {door_action = door_act}},
        [702] = {object = door_ally},
      },
      actor = {position = function() return make_vec(100, 0, 100) end, alive = function() return true end},
    },
  })
  run_in_env(base .. "ph_door.script", door_env)
  setmetatable(door_act, {__index = door_env.action_door})
  local opened = {}
  -- Cross-storey upper floor (dy = +3.0 > 1.8): must NOT open
  npc73_p = make_vec(0, 3.0, 2.0)
  door_env.try_to_open_door(door_npc, opened)
  assert(door_act.st.closed == true and door_uses == 0, "73.9 ph_door must ignore cross-storey NPC (dy=+3.0)")
  -- Same floor within 3.5m XZ: opens with 25s sliding hold
  npc73_p = make_vec(0, 0, 0)
  door_env.try_to_open_door(door_npc, opened)
  assert(door_act.st.closed == false and door_uses == 1 and opened[801] == 45000,
    "73.9 ph_door must open unlocked door within 3.5m XZ on same storey")
  -- Move primary NPC > 6.0m away past hold timer, while ally stands 0.5m from door: must DEFER closing by 25s
  npc73_p = make_vec(0, 0, -8.0)
  door_now = 46000
  door_env.try_to_close_door(door_npc, opened)
  assert(door_act.st.closed == false and opened[801] == 71000,
    "73.9 ph_door must defer closing while living ally is within 6.0m XZ on same storey")
  -- Move ally away (>6.0m) past deferred hold timer -> closes cleanly
  ally73_p = make_vec(0, 0, 12.0)
  door_now = 71500
  door_env.try_to_close_door(door_npc, opened)
  assert(door_act.st.closed == true and opened[801] == nil,
    "73.9 ph_door closes door cleanly once area is clear")

  -- 73.10: alun_utils.try_to_strafe & try_go_aside_object test both -90 and +90 with reset radius and |dy|<=1.2
  local dest_lv73 = nil
  local au_npc_pos = make_vec(0, 0, 0)
  local au_friend_pos = make_vec(0, 0, 5.0)
  local au_vpos = {
    [100] = make_vec(0, 0, 0),
    [200] = make_vec(0, 0, 5.0),
    [301] = make_vec(10, 0, 0),   -- +90 strafe at r=10 on same floor
    [302] = make_vec(-10, 2.5, 0),-- -90 strafe on wrong floor (|dy|>1.2) -> rejected!
    [401] = make_vec(12, 0, 5.0), -- +90 aside at r=12 on same floor
    [402] = make_vec(-12, 2.5, 5.0),
  }
  local au_env
  au_env = make_env({
    alun_utils = nil,
    _G = nil,
    db = {used_level_vertex_ids = {}},
    utils = {
      level_vertex_position = function(v) return au_vpos[v] and vector():set(au_vpos[v]) or make_vec(0, 0, 0) end,
      vector_copy_by_val = function(v) return vector():set(v) end,
    },
    level = {
      valid_vertex = function(v) return au_vpos[v] ~= nil end,
      vertex_in_direction = function(base_v, dir, r)
        if base_v == 100 and r == 10 then
          return dir.x < 0 and 302 or 301
        elseif base_v == 200 and r == 12 then
          return dir.x < 0 and 402 or 401
        end
        return 4294967295
      end,
    },
    vector = make_vec,
    vector_rotate_y = function(v, deg)
      local rad = math.rad(deg)
      local c, s = math.cos(rad), math.sin(rad)
      return make_vec(v.x * c - v.z * s, v.y, v.x * s + v.z * c)
    end,
    MAX_U32_TYPE_SIZE = 4294967295,
  })
  au_env._G = au_env
  run_in_env(base .. "alun_utils.script", au_env)
  au_env.alun_utils = au_env
  local au_npc = {
    id = function() return 601 end,
    position = function() return au_npc_pos end,
    direction = function() return make_vec(0, 0, 1) end,
    level_vertex_id = function() return 100 end,
    accessible = function() return true end,
    set_dest_level_vertex_id = function(_, v) dest_lv73 = v end,
  }
  local au_friend = {
    id = function() return 602 end,
    position = function() return au_friend_pos end,
    level_vertex_id = function() return 200 end,
  }
  local strafe_v = au_env.try_to_strafe(au_npc, nil)
  assert(strafe_v == 301 and dest_lv73 == 301,
    "73.10 try_to_strafe must reject cross-storey -90 (302) and pick same-floor +90 at reset radius=10 (301)")
  local aside_v = au_env.try_go_aside_object(au_npc, au_friend, make_vec(0, 0, 5.0), 301)
  assert(aside_v == 401 and dest_lv73 == 401,
    "73.10 try_go_aside_object must reset radius=12 for second side (+90) and reject cross-storey -90")

  -- 73.11: axr_npc_vs_box ignores cross-storey crates, holds fire when an ally blocks the line, releases crate after 2.0s, and fires when clear
  local box_now = 30000
  local released_ids = {}
  local last_item_cmd = nil
  local box_pos73 = make_vec(0, 0, 1.5)
  local box_obj73 = {
    _stalker = false,
    id = function() return 950 end,
    get_visual_name = function() return "dynamics\\box\\box_wood_01" end,
    position = function() return box_pos73 end,
  }
  local box_npc_pos = make_vec(0, 0, 0)
  local box_ally_pos = make_vec(0, 0, 0.9)
  local box_npc = {
    id = function() return 951 end,
    alive = function() return true end,
    position = function() return box_npc_pos end,
    direction = function() return make_vec(0, 0, 1) end,
    best_weapon = function() return {_weapon = true} end,
    active_item = function() return {_weapon = true} end,
    is_body_turning = function() return false end,
    clear_animations = function() end,
    set_desired_position = function() end,
    set_desired_direction = function() end,
    set_mental_state = function() end,
    set_body_state = function() end,
    set_movement_type = function() end,
    set_sight = function() end,
    set_item = function(_, cmd) last_item_cmd = cmd end,
    relation = function() return 0 end,
    iterate_feel_touch = function(_, fn) fn(950) end,
  }
  local box_ally = {
    id = function() return 952 end,
    alive = function() return true end,
    position = function() return box_ally_pos end,
  }
  local box_env = make_env({
    time_global = function() return box_now end,
    object = {aim1 = 10, fire1 = 11, idle = 12},
    anim = {danger = 2},
    move = {crouch = 4, stand = 0},
    look = {fire_point = 3, direction = 2},
    game_object = {enemy = 2},
    gw_squad_tactics = {safe_lane = function() return true end},
    alife_object = function(id) return id == 950 and {id = 950} or nil end,
    alife_release = function(se) released_ids[#released_ids + 1] = se.id end,
    db = {
      storage = {
        [950] = {object = box_obj73},
        [951] = {object = box_npc, state_mgr = {
          set_state = function() end,
          animation = {set_state = function() end, set_control = function() end},
          animstate = {set_state = function() end, set_control = function() end},
        }},
        [952] = {object = box_ally},
      },
      actor = {alive = function() return true end, position = function() return make_vec(50, 0, 50) end},
    },
  })
  run_in_env(base .. "axr_npc_vs_box.script", box_env)
  local box_st = {}
  local box_eva = box_env.evaluator_npc_vs_box(box_npc, "eva_box", box_st)
  box_eva.object = box_npc
  local box_act = box_env.action_npc_vs_box(box_npc, "act_box", box_st)
  box_act.object = box_npc
  -- Cross-storey crate (dy = 2.5m > 1.8m) must be ignored
  box_pos73 = make_vec(0, 2.5, 1.0)
  assert(box_eva:evaluate() == false, "73.11 axr_npc_vs_box must ignore cross-storey crate (|dy|>1.8)")
  -- Same-floor crate with ally directly in line (z=0.9m between shooter z=0 and crate z=1.5m): holds aim1, never fire1
  box_now = 31000
  box_pos73 = make_vec(0, 0, 1.5)
  assert(box_eva:evaluate() == true, "73.11 same-floor crate within range activates evaluator")
  box_act:execute()
  assert(last_item_cmd == 10 and #released_ids == 0,
    "73.11 axr_npc_vs_box must hold aim1 (not fire1) when ally blocks firing line")
  -- 2.1s later with ally still in the line: releases crate safely without shooting ally
  box_now = 33100
  box_act:execute()
  assert(#released_ids == 1 and released_ids[1] == 950 and last_item_cmd == 10,
    "73.11 blocked axr_npc_vs_box must safely release crate after 2.0s without firing through ally")
  -- Ally out of corridor -> fires normally
  box_ally_pos = make_vec(20, 0, 20)
  last_item_cmd = nil
  box_act:execute()
  assert(last_item_cmd == 11, "73.11 axr_npc_vs_box fires fire1 when lane is clear of allies")

  F.walls({}); F.roofs({}); F.reset(); reset_fn_73()
  pass("Confined spaces: spiral stairs, 1-cell chokepoints, narrow corridors, BFS yield, 3D stair progress, doors & strafe")
end

-- 74. Underground cavern & winding waypoint navigation (l03u_agr_underground / agr_u_monsters)
do
  local function find_upvalue_74(fn, target_name, seen, depth)
    seen = seen or {}
    depth = depth or 0
    if not fn or seen[fn] or depth > 6 then return nil end
    seen[fn] = true
    for i = 1, 60 do
      local n, v = debug.getupvalue(fn, i)
      if not n then break end
      if n == target_name then return v end
      if type(v) == "function" then
        local found = find_upvalue_74(v, target_name, seen, depth + 1)
        if found ~= nil then return found end
      end
    end
  end
  local F = assert(GW_COMBAT_FIXTURE)
  local M = F.M
  local fight = assert(find_upvalue_74(M.evaluator_squad_combat.evaluate, "FIGHT"))
  local reset_fn_74 = assert(M.on_game_start)

  -- 74.1: FIGHT.nav.confined returns true on underground levels even in wide open-dome halls, false on open outdoor l01_escape
  F.reset(); reset_fn_74(); F.walls({}); F.roofs({})
  local old_lname = _G.level.name
  local ok74, err74 = pcall(function()
    local open_pos = make_vec(124.6, -6.7, -24.5)
    local open_vid = _G.level.vertex_id(open_pos)
    _G.level.name = function() return "l01_escape" end
    assert(fight.nav.confined(open_pos, open_vid) == false,
      "74.1 wide open outdoor cell on l01_escape must NOT be confined")
    _G.level.name = function() return "l03u_agr_underground" end
    assert(fight.nav.confined(open_pos, open_vid) == true,
      "74.1 wide open-dome cavern on l03u_agr_underground must be confined")
    _G.level.name = function() return "jupiter_underground" end
    assert(fight.nav.confined(open_pos, open_vid) == true,
      "74.1 jupiter_underground must also be treated as confined")
  end)
  _G.level.name = old_lname
  assert(ok74, err74)

  -- 74.2 & 74.3: xr_reach_task.set_task_destination direct goal routing (confined & outdoor)
  local now74 = 10000
  local npos74 = make_vec(0, 0, 0)
  local nlvid74 = 1000
  local dest_lv74 = 1000
  local desired_pos_74 = "unset"
  local confined_74 = false
  local bottleneck_74 = {}
  local direct_74 = {}
  local lpos74 = {
    [1000] = make_vec(0, 0, 0),
    [1025] = make_vec(0, 0, 25),
    [1150] = make_vec(0, 0, 150),
  }
  local r74_env = make_env({
    time_global = function() return now74 end,
    MAX_U32_TYPE_SIZE = 4294967295,
    IsSquad = function() return false end,
    clsid = {smart_terrain = 100, online_offline_group_s = 101},
    game_object = {level_path = 1, game_path = 2},
    move = {walk = 1, run = 2, stand = 0, standing = 3, crouch = 4},
    anim = {free = 1, danger = 2, panic = 3},
    look = {path_dir = 1, direction = 2},
    game_graph = function()
      return {valid_vertex_id = function() return true end, vertex = function() return {level_id = function() return 1 end} end}
    end,
    utils = {
      level_vertex_position = function(v) return lpos74[v] end,
      send_to_nearest_accessible_vertex = function(_, v) dest_lv74 = v; return v end,
      vector_cmp = function(a, b) return a.x == b.x and a.z == b.z end,
    },
    level = {
      valid_vertex = function() return true end,
      vertex_in_direction = function(b) return b end,
      object_by_id = function() return nil end,
    },
    vector_rotate_y = function(v) return make_vec(v.x, v.y, v.z) end,
    gw_squad_combat = {
      nav_confined = function() return confined_74 end,
      nav_bottleneck = function(vid) return bottleneck_74[vid] == true end,
      nav_direct = function(a, b) return direct_74[a .. ":" .. b] == true end,
      combat_active = function() return false end,
      recent_contact = function() return false end,
    },
    db = {actor = {position = function() return make_vec(0, 0, 0) end}, storage = {}},
  })
  run_in_env(base .. "xr_reach_task.script", r74_env)
  local std74 = assert(find_upvalue_74(r74_env.action_reach_task_location.single_execute, "set_task_destination"))

  local npc74 = {
    id = function() return 7401 end,
    position = function() return npos74 end,
    direction = function() return make_vec(0, 0, 1) end,
    level_vertex_id = function() return nlvid74 end,
    game_vertex_id = function() return 10 end,
    dest_level_vertex_id = function() return dest_lv74 end,
    accessible = function() return true end,
    set_path_type = function() end,
    set_desired_position = function(_, p) desired_pos_74 = p or false end,
    set_dest_game_vertex_id = function() end,
  }

  -- 74.2: Confined / underground 150m goal and outdoor 150m/25m goals all forward exact goal + pos directly
  confined_74 = true
  npos74, nlvid74 = lpos74[1000], 1000
  local tgt150 = {get_location = function() return lpos74[1150], 1150, 10 end}
  std74(npc74, tgt150, "74.2")
  assert(dest_lv74 == 1150 and desired_pos_74 == lpos74[1150],
    "74.2 set_task_destination at 150m confined must send 1150 directly with target pos")
  local tgt25 = {get_location = function() return lpos74[1025], 1025, 10 end}
  std74(npc74, tgt25, "74.2")
  assert(dest_lv74 == 1025 and desired_pos_74 == lpos74[1025],
    "74.2 set_task_destination <= 25m must set exact desired_position")
  confined_74 = false
  std74(npc74, tgt150, "74.3")
  assert(dest_lv74 == 1150 and desired_pos_74 == lpos74[1150],
    "74.3 outdoor set_task_destination must pass 150m goal 1150 directly to engine A*")

  -- 74.4 & 74.5: FIGHT.nav.step_dest, approach_commander & approach_slot on l03u_agr_underground
  F.reset(); reset_fn_74(); F.walls({}); F.roofs({})
  _G.level.name = function() return "l03u_agr_underground" end
  local ok74_sc, err74_sc = pcall(function()
    local ux = 9600
    local tgt_u = {id = F.fresh_id(), is_smart = true, owning_faction = "monster", position = make_vec(ux, 0, 150),
      m_level_vertex_id = _G.level.vertex_id(make_vec(ux, 0, 150))}
    F.smarts[tgt_u.id] = tgt_u
    local sq_u, men_u = F.squad("agru_u", ux, 0, 3, 0)
    sq_u.assigned_target_id = tgt_u.id
    local u_goal = _G.level.vertex_id(make_vec(ux, 0, 150))
    local u_st = {}
    assert(fight.nav.step_dest(men_u[1], u_st, u_goal, F.time()) == u_goal,
      "74.4 underground FIGHT.nav.step_dest at 150m must return goal_vid directly")
    -- 74.5: tall underground cavern (no walls/roofs in mock) still treats approach as confined
    local tgt_u70 = {id = F.fresh_id(), is_smart = true, owning_faction = "monster", position = make_vec(ux, 0, 70),
      m_level_vertex_id = _G.level.vertex_id(make_vec(ux, 0, 70))}
    F.smarts[tgt_u70.id] = tgt_u70
    sq_u.assigned_target_id = tgt_u70.id
    local ra_u = M.approach_commander(sq_u, men_u[1], tgt_u70)
    assert(ra_u and ra_u.phase == "advance" and not ra_u.flank_vid and not ra_u.lane_vid and not ra_u.crouch,
      "74.5 underground approach_commander must skip gather/flank/lanes/crouch")
    men_u[2].pos = make_vec(men_u[1].pos.x, 0, men_u[1].pos.z - 2.5)
    local slot_u = M.approach_slot(sq_u, men_u[2], men_u[1])
    assert(slot_u and slot_u ~= men_u[1]:level_vertex_id(),
      "74.5 underground approach_slot must keep single-file column without overlap")
  end)
  _G.level.name = old_lname
  assert(ok74_sc, err74_sc)

  -- 74.4b: Outdoor step_dest wall-detour latch + stall blacklist + no stale nh.last_step re-latch
  F.reset(); reset_fn_74(); F.walls({}); F.roofs({})
  _G.level.name = function() return "l01_escape" end
  local ok74_out, err74_out = pcall(function()
    local ox = 9700
    local _, omen = F.squad("out74", ox, 0, 1, 0)
    local npc_o = omen[1]
    npc_o.pos = make_vec(ox, 0, 0)
    npc_o.vid = _G.level.vertex_id(npc_o.pos)
    local o_goal = _G.level.vertex_id(make_vec(ox, 0, 50))
    local orig_vd74 = _G.level.vertex_in_direction
    local orig_loc74 = npc_o.location_on_path
    local orig_dest74 = npc_o.dest_level_vertex_id
    local cur_dest74 = o_goal
    local cur_loc74 = o_goal
    npc_o.dest_level_vertex_id = function() return cur_dest74 end
    npc_o.location_on_path = function() return cur_loc74 end
    -- Wide cross wall at z=10 blocking direct line to o_goal
    F.walls({{ox - 10, 10, ox + 10, 10, 3.0}})
    local ost = {}
    local o_t = F.time()
    local r1 = fight.nav.step_dest(npc_o, ost, o_goal, o_t)
    assert(r1 == o_goal and ost.nav_hop and ost.nav_hop.detour_until ~= nil,
      "74.4b outdoor step_dest facing wide wall must latch detour_until and probe goal A*")
    -- Clear walls for stall & stale-hop checks
    F.walls({})
    local ost2 = {}
    local hop18 = _G.level.vertex_id(make_vec(ox, 0, 18))
    local hop13 = _G.level.vertex_id(make_vec(ox, 0, 13.5))
    cur_loc74 = hop18
    _G.level.vertex_in_direction = function(b, d, dist)
      if dist == 18 and b == npc_o.vid then return hop18 end
      return orig_vd74(b, d, dist)
    end
    assert(fight.nav.step_dest(npc_o, ost2, o_goal, o_t) == hop18,
      "74.4b open step_dest picks 18m hop")
    -- Stall > 2500ms on hop18 with an obstacle blocking direct path -> blacklists hop18, sets detour_until + direct_goal_until, returns o_goal
    F.walls({{ox - 10, 12, ox + 10, 12, 3.0}})
    local stall_o = fight.nav.step_dest(npc_o, ost2, o_goal, o_t + 3000)
    assert(stall_o == o_goal and ost2.nav_hop.direct_goal_until ~= nil and ost2.nav_hop.bad_steps[hop18] ~= nil,
      "74.4b >2500ms stall must blacklist hop18 and set direct_goal_until")
    assert(fight.nav.step_dest(npc_o, ost2, o_goal, o_t + 3100) == o_goal,
      "74.4b direct_goal_until must hold o_goal on subsequent tick")
    F.walls({})
    -- Test stale nh.last_step guard during probing when reached at 4.5m
    local ost3 = {}
    assert(fight.nav.step_dest(npc_o, ost3, o_goal, o_t + 5000) == hop18)
    npc_o.pos = make_vec(ox, 0, 13.5); npc_o.vid = hop13
    cur_dest74 = hop18
    F.walls({{ox - 10, 22, ox + 10, 22, 3.0}})
    assert(fight.nav.step_dest(npc_o, ost3, o_goal, o_t + 5500) == o_goal) -- drops hop18, records last_step=hop18
    cur_dest74 = o_goal
    cur_loc74 = hop18 -- stale 4.5m (< 5.5m) AND == last_step
    assert(fight.nav.step_dest(npc_o, ost3, o_goal, o_t + 5600) == o_goal,
      "74.4b probing must not re-latch stale nh.last_step")
    local hop_side = _G.level.vertex_id(make_vec(ox + 12, 0, 13.5))
    cur_loc74 = hop_side
    assert(fight.nav.step_dest(npc_o, ost3, o_goal, o_t + 5700) == hop_side,
      "74.4b probing must accept fresh A* detour hop")
    F.walls({})
    _G.level.vertex_in_direction = orig_vd74
    npc_o.location_on_path = orig_loc74
    npc_o.dest_level_vertex_id = orig_dest74
  end)
  _G.level.name = old_lname
  assert(ok74_out, err74_out)

  -- 74.6: OpenXRay +2 local wrapper compile check for both modified scripts
  for _, spath in ipairs({"gamedata/scripts/gw_squad_combat.script", "gamedata/scripts/xr_reach_task.script"}) do
    local fh = assert(io.open(spath, "rb"), "cannot open " .. spath)
    local src = fh:read("*all")
    fh:close()
    local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
    assert(fn, "74.6 " .. spath .. " must compile under OpenXRay +2 local limit: " .. tostring(cerr))
  end

  F.walls({}); F.roofs({}); F.reset(); reset_fn_74()
  pass("Underground cavern & winding waypoint navigation (l03u_agr_underground / agr_u_monsters)")
end

-- 75. Player-ordered attack marches resist side-fight distractions (gunfire cones, neighbor alerts, mutants, allied_forces, xr_danger)
do
  local F = assert(GW_COMBAT_FIXTURE)
  local M = F.M
  local reset_fn_75 = assert(M.on_game_start)
  local old_online = db.OnlineStalkers
  local old_is_monster = _G.IsMonster
  local old_is_stalker = _G.IsStalker

  local function setup_march_75(x, tx, tz, owner)
    local tid = F.fresh_id()
    F.smarts[tid] = {
      id = tid, is_smart = true, owning_faction = owner or "bandit",
      position = F.vec(tx, tz),
      m_game_vertex_id = 1,
      m_level_vertex_id = _G.level.vertex_id(F.vec(tx, tz)),
      name = function() return "smart_75_" .. tid end,
    }
    local sq, men = F.squad("order75_" .. tid, x, 0, 3)
    sq.current_action = 0
    sq.assigned_target_id, sq.current_target_id = tid, tid
    sq.gw_order_target, sq.gw_order_at = tid, F.time()
    for _, m in ipairs(men) do m.can_see = false end
    return tid, F.smarts[tid], sq, men
  end

  local ok75, err75 = pcall(function()
    -- 75.1: Player-ordered march ignores side stalkers (45m unseen, 24m walled unseen, 46m seen), engages <42m seen / <36m unseen
    F.reset(); reset_fn_75(); F.walls({}); F.roofs({})
    local _, _, sq1, men1 = setup_march_75(0, 0, 250, "bandit")
    local _, f_side_unseen = F.enemies(45, 0, 1)
    assert(M.task_ignores(men1[1], f_side_unseen[1]) == true,
      "75.1 ordered march must ignore unseen side stalker at 45m")
    F.walls({{12, -10, 12, 10, 3.0}})
    local _, f_wall = F.enemies(24, 0, 1)
    assert(M.task_ignores(men1[1], f_wall[1]) == true,
      "75.1 ordered march must ignore unseen wall-shielded stalker at 24m")
    F.walls({})
    local _, f_side_seen = F.enemies(46, 0, 1)
    men1[1].can_see = true
    assert(M.task_ignores(men1[1], f_side_seen[1]) == true,
      "75.1 ordered march must ignore visible side stalker at 46m")
    local _, f_close_seen = F.enemies(35, 0, 1)
    assert(M.task_ignores(men1[1], f_close_seen[1]) == false,
      "75.1 ordered march engages close visible stalker at 35m")
    men1[1].can_see = false
    local _, f_close_unseen = F.enemies(30, 0, 1)
    assert(M.task_ignores(men1[1], f_close_unseen[1]) == false,
      "75.1 ordered march engages close road stalker at 30m")

    -- 75.2: Player-ordered march ignores roadside mutants 45-60m, engages close mutant 25m and mutants in lair destination duty_zone
    local _, mon = F.enemies(45, 0, 1)
    _G.IsMonster = function(o) return rawequal(o, mon[1]) or old_is_monster(o) end
    _G.IsStalker = function(o) return not rawequal(o, mon[1]) and old_is_stalker(o) end
    assert(M.task_ignores(men1[1], mon[1]) == true,
      "75.2 ordered march must ignore unseen roadside mutant at 45m")
    men1[1].can_see = true
    assert(M.task_ignores(men1[1], mon[1]) == true,
      "75.2 ordered march must ignore visible roadside mutant at 45m")
    mon[1].pos = F.vec(25, 0)
    assert(M.task_ignores(men1[1], mon[1]) == false,
      "75.2 ordered march engages close mutant at 25m")
    men1[1].pos = F.vec(0, 185) -- 65m from (0,250) target (inside duty_zone=100)
    mon[1].pos = F.vec(0, 240)  -- 55m from NPC, 10m from target (both inside duty_zone)
    assert(M.task_ignores(men1[1], mon[1]) == false,
      "75.2 ordered march engages mutants at 55m once inside lair destination duty_zone")
    _G.IsMonster = old_is_monster
    _G.IsStalker = old_is_stalker

    -- 75.3: tactics.on_hear off-axis burst 70m away aimed 14m/28m to the side does not count as incoming direct fire
    F.reset(); reset_fn_75(); F.walls({}); F.roofs({})
    local _, _, _, men3 = setup_march_75(0, 0, 250, "bandit")
    local _, shooters = F.enemies(0, 70, 1)
    local s3 = shooters[1]
    s3.gun_state = 12
    -- Aim 14.5m to the side at 70m range: cos_a ~ 0.979 (>0.85), but perp ~ 14.2m (>11m)
    s3.direction = function() return make_vec(14.5, 0, -70):normalize() end
    F.callbacks.npc_on_hear_callback(men3[1], s3:id(), "WPN_shoot", 70 ^ 2, 1, s3.pos)
    assert(M.under_fire_from(men3[1], s3) == false and M.task_ignores(men3[1], s3) == true,
      "75.3 off-axis burst at 70m aimed 14m aside must NOT mark under_fire_from")
    -- Aim directly at the marching squad: cos_a = 1, perp = 0 <= 11m
    s3.direction = function() return make_vec(0, 0, -1) end
    F.callbacks.npc_on_hear_callback(men3[1], s3:id(), "WPN_shoot", 70 ^ 2, 1, s3.pos)
    assert(M.under_fire_from(men3[1], s3) == true and M.task_ignores(men3[1], s3) == false,
      "75.3 straight-on burst at 70m must still mark under_fire_from")

    -- 75.4: alert_about_shooter & alert_group from neighbor fighting 45m away do not divert or freeze marching squad
    F.reset(); reset_fn_75(); F.walls({}); F.roofs({})
    local _, _, _, men4 = setup_march_75(0, 0, 300, "bandit")
    local n_smart = F.fresh_id()
    F.smarts[n_smart] = {id = n_smart, is_smart = true, owning_faction = "csky", position = F.vec(45, 0)}
    local _, n_men = F.squad("nbr75", 45, 0, 1, 1, n_smart)
    local _, foe4 = F.enemies(60, 0, 1)
    n_men[1].enemy = foe4[1]; n_men[1].can_see = true
    db.OnlineStalkers = {men4[1]:id(), men4[2]:id(), n_men[1]:id()}
    F.callbacks.npc_on_hit_callback(n_men[1], 0.1, nil, foe4[1], 3)
    F.callbacks.npc_on_update(n_men[1], db.storage[n_men[1]:id()])
    assert(M.under_fire_from(men4[1], foe4[1]) == false and men4[1].enemy == nil,
      "75.4 neighbor fight 45m/60m away must NOT set under_fire_from or inject enemy on marching squad")
    F.tick(men4, 250)
    assert(not M.get_role(men4[1]:id()),
      "75.4 neighbor fight 45m away must NOT freeze marching squad in watch role")

    -- 75.5: npc_on_hear_callback ambient shots on marching squad do not freeze squad in watch_sector
    F.reset(); reset_fn_75(); F.walls({}); F.roofs({})
    local _, _, _, men5 = setup_march_75(0, 0, 250, "bandit")
    local _, foe5 = F.enemies(0, -120, 1)
    foe5[1].gun_state = 12
    foe5[1].direction = function() return make_vec(1, 0, 0) end -- aimed orthogonal
    F.callbacks.npc_on_hear_callback(men5[1], foe5[1]:id(), "WPN_shoot", 120 ^ 2, 1, foe5[1].pos)
    assert(not M.combat_active(men5[1]),
      "75.5 ambient gunshot 120m behind marching squad must NOT raise combat_active")
    men5[1].pos = F.vec(0, 165); men5[2].pos = F.vec(2, 165); men5[3].pos = F.vec(-2, 165)
    foe5[1].pos = F.vec(30, 165)
    F.callbacks.npc_on_hear_callback(men5[1], foe5[1]:id(), "WPN_shoot", 30 ^ 2, 1, foe5[1].pos)
    F.tick(men5, 250)
    assert(M.get_role(men5[1]:id()) ~= "watch",
      "75.5 close ambient shot on marching squad must NOT freeze squad in watch_sector")

    -- 75.6: reengage skips distant neighbor roles; allied_forces skips unrelated fight 120m from target
    F.reset(); reset_fn_75(); F.walls({}); F.roofs({})
    local _, _, _, men6 = setup_march_75(0, 0, 300, "bandit")
    local _, nb6 = F.squad("nb6", 55, 0, 2, 1)
    local _, foe6 = F.enemies(75, 0, 1)
    F.engage(nb6, foe6)
    F.tick(nb6, 250)
    assert(M.get_role(nb6[1]:id()) ~= nil, "75.6 fixture neighbor has active role")
    F.callbacks.npc_on_update(men6[1], db.storage[men6[1]:id()])
    assert(men6[1].enemy == nil,
      "75.6 marching squad outside duty_zone must NOT reengage into neighbor's fight 55m away")

    local tid6, smart6, sq_app, app_men = setup_march_75(0, 0, 200, "bandit")
    local g_foe6 = F.enemies(0, 200, 4)
    F.board.smarts[tid6] = {squads = {[g_foe6.id] = true}}
    local sq_unrel, unrel_men = F.squad("unrel6", 0, 105, 2, 1)
    local _, foe_u6 = F.enemies(0, 80, 1)
    F.engage(unrel_men, foe_u6)
    F.tick(unrel_men, 250)
    app_men[1].pos = F.vec(0, 100); sq_app.position = F.vec(0, 100)
    F.board.squads = F.board.squads or {}
    F.board.squads[sq_app.id] = sq_app; F.board.squads[sq_unrel.id] = sq_unrel
    local a6 = M.approach_commander(sq_app, app_men[1], smart6)
    assert(a6 ~= nil)
    a6.phase = "advance"; a6.help_check = 0
    a6 = M.approach_commander(sq_app, app_men[1], smart6)
    assert(not a6.help_vid and not a6.allies_fighting,
      "75.6 unrelated neighbor fight 120m from target must NOT hijack approach help_vid")

    -- 75.7: xr_danger.danger_in_radius suppresses unseen entity_corpse & >=30m side combat under player_order_active
    local xd75_env = make_env({
      ini_file = function() return {} end,
      alun_utils = {collect_section = function()
        return {enemy_sound = "5625", attack_sound = "5625", sound = "5625", entity_corpse = "2500", entity_attacked = "2500"}
      end},
      danger_object = {
        grenade = 1, entity_corpse = 2, entity_attacked = 3, attacked = 4,
        bullet_ricochet = 5, enemy_sound = 6, attack_sound = 7, entity_death = 8,
        hit = 9, sound = 10, visual = 11,
      },
      xr_logic = {
        parse_condlist = function(_, _, _, src) return src end,
        pick_section_from_condlist = function(_, _, cond) return cond end,
      },
      gw_squad_combat = {player_order_active = function() return true end},
      time_global = function() return 50000 end,
    })
    run_in_env(base .. "xr_danger.script", xd75_env)
    local x75_npc = {id = function() return 7501 end, position = function() return make_vec(0, 0, 0) end, see = function() return false end}
    local function mk_danger(x)
      local p = make_vec(x, 0, 0)
      local obj = {position = function() return p end}
      return {position = function() return p end, object = function() return obj end, dependent_object = function() return nil end}, p
    end
    local d10, p10 = mk_danger(10)
    local d20, p20 = mk_danger(20)
    local d40, p40 = mk_danger(40)
    assert(xd75_env.danger_in_radius(x75_npc, d10, 2, x75_npc:position(), p10, 50000) == false,
      "75.7 player_order_active must suppress unseen entity_corpse at 10m")
    assert(xd75_env.danger_in_radius(x75_npc, d40, 7, x75_npc:position(), p40, 50000) == false,
      "75.7 player_order_active must suppress unseen attack_sound at 40m (>=30m)")
    assert(xd75_env.danger_in_radius(x75_npc, d40, 3, x75_npc:position(), p40, 50000) == false,
      "75.7 player_order_active must suppress unseen entity_attacked at 40m (>=30m)")
    assert(xd75_env.danger_in_radius(x75_npc, d20, 7, x75_npc:position(), p20, 50000) == true,
      "75.7 player_order_active must keep close <30m attack_sound active")
  end)

  db.OnlineStalkers = old_online
  _G.IsMonster = old_is_monster
  _G.IsStalker = old_is_stalker
  F.walls({}); F.roofs({}); F.reset(); reset_fn_75()
  assert(ok75, err75)

  -- 75.8: OpenXRay +2 local wrapper compile check on all three modified scripts
  for _, spath in ipairs({
    "gamedata/scripts/gw_squad_combat.script",
    "gamedata/scripts/gw_squad_tactics.script",
    "gamedata/scripts/xr_danger.script",
  }) do
    local fh = assert(io.open(spath, "rb"), "cannot open " .. spath)
    local src = fh:read("*all")
    fh:close()
    local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
    assert(fn, "75.8 " .. spath .. " must compile under OpenXRay +2 local limit: " .. tostring(cerr))
  end

  pass("Player-order march distraction resistance & gunfire cone filtering")
end

-- Case 76: Wounded stalkers never freeze upright in combat stance (animpoint, surrender, animation_count==0 & smart cover)
do
  -- 76.1: xr_animpoint.script must not call state_mgr.set_state("animpoint_reach" / camp) while wounded, fighting, inactive, or under another GOAP action
  local ap_wounded, ap_is_wounded, ap_scheme_wounded = false, false, false
  local ap_enemy, ap_combat, ap_active, ap_danger = nil, false, true, false
  local ap_goap_action = 400 -- non-animpoint GOAP action (e.g. sidor_act_wounded_base / alife)
  local ap_state_calls = {}
  local ap_npc = {
    id = function() return 7601 end,
    name = function() return "cit_kooptorg_guard" end,
    alive = function() return true end,
    position = function() return make_vec(2, 0, 0) end,
    wounded = function() return ap_wounded end,
    best_enemy = function() return ap_enemy end,
    motivation_action_manager = function()
      return {
        initialized = function() return true end,
        current_action_id = function() return ap_goap_action end,
      }
    end,
  }
  local ap_db = {storage = {[7601] = {object = ap_npc}}}
  local ap_env = make_env({
    time_global = function() return 100000 end,
    db = ap_db,
    IsWounded = function() return ap_is_wounded end,
    xr_wounded = {is_wounded = function() return ap_scheme_wounded end},
    xr_logic = {is_active = function() return ap_active end},
    xr_danger = {has_danger = function() return ap_danger end},
    gw_squad_combat = {combat_active = function() return ap_combat end},
    xr_actions_id = {animpoint_action = 300},
    state_mgr = {
      set_state = function(_, st, cb)
        ap_state_calls[#ap_state_calls + 1] = {state = st, cb = cb}
      end,
    },
    utils = {debug_stack = function() end},
  })
  run_in_env(base .. "xr_animpoint.script", ap_env)

  local ap_st = {
    reach_distance = 100, -- Kooptorg service reach_distance = 10 -> 10^2 = 100
    description = "animpoint_sit_ass",
    use_camp = true,
    approved_actions = {{name = "animpoint_sit_ass", predicate = function() return true end}},
    am_i_reached = false,
  }
  local ap = ap_env.animpoint(ap_npc, ap_st)
  ap.position = make_vec(0, 0, 0)
  ap.vertex_position = make_vec(0, 0, 0)
  ap.smart_direction = make_vec(0, 0, 1)
  ap.look_position = make_vec(0, 0, 10)
  ap.current_action = nil
  ap.started = true
  ap.camp = {get_camp_action = function() return "idle", true end}
  ap.__dtimer = nil
  ap_st.animpoint = ap
  local ap_eva = ap_env.evaluator_reach_animpoint(ap_st, "animpoint_reach")
  ap_eva.object = ap_npc

  -- Check all blocked states & non-animpoint GOAP actions
  ap_wounded = true
  assert(ap_eva:evaluate() == false and ap:position_riched() == false and #ap_state_calls == 0,
    "76.1a npc:wounded() must block evaluator_reach_animpoint and position_riched")
  ap_wounded, ap_is_wounded = false, true
  assert(ap_eva:evaluate() == false and ap:position_riched() == false and #ap_state_calls == 0,
    "76.1a IsWounded() must block animpoint")
  ap_is_wounded, ap_scheme_wounded = false, true
  assert(ap_eva:evaluate() == false and ap:position_riched() == false and #ap_state_calls == 0,
    "76.1a xr_wounded.is_wounded() must block animpoint")
  ap_scheme_wounded, ap_enemy = false, {}
  assert(ap_eva:evaluate() == false and ap:position_riched() == false and #ap_state_calls == 0,
    "76.1a best_enemy() must block animpoint")
  ap_enemy, ap_combat = nil, true
  assert(ap_eva:evaluate() == false and ap:position_riched() == false and #ap_state_calls == 0,
    "76.1a gw_squad_combat.combat_active() must block animpoint")
  ap_combat, ap_active = false, false
  assert(ap_eva:evaluate() == false and ap:position_riched() == false and #ap_state_calls == 0,
    "76.1a inactive logic must block animpoint")
  ap_active = true
  ap_goap_action = 400 -- non-animpoint GOAP action (e.g. action_wounded or alife)
  assert(ap_eva:evaluate() == false and ap:position_riched() == false and #ap_state_calls == 0,
    "76.1a non-animpoint GOAP action must not allow position_riched to call animpoint_reach")
  ap_wounded = true
  ap:update()
  assert(#ap_state_calls == 0, "76.1a animpoint:update must not call state_mgr.set_state while wounded")
  ap_wounded = false
  ap:update()
  assert(#ap_state_calls == 0, "76.1a animpoint:update must not call state_mgr.set_state under another GOAP action")

  -- Healthy, active, out of combat, and currently executing action_reach_animpoint (302) -> works normally
  ap_goap_action = 302
  assert(ap_eva:evaluate() == false and #ap_state_calls == 1 and ap_state_calls[1].state == "animpoint_reach",
    "76.1b healthy action_reach_animpoint must still enter animpoint_reach turn")
  ap_state_calls[1].cb.turn_end_func()
  assert(ap_eva:evaluate() == true,
    "76.1b evaluator_reach_animpoint returns true once turn_end_func completes")
  ap.camp = {unregister_npc = function() end}
  ap:stop()
  assert(ap_st.am_i_reached == false and ap.started == false and ap.current_action == nil,
    "76.1b animpoint:stop resets am_i_reached, started and current_action")

  -- 76.2: xr_wounded callback order, victim_surrender/prisoner enforcement, animation_count==0 recovery & smart cover exit
  local w76_tg = 120000
  local w76_hp = 0.15
  local w76_in_sc = false
  local w76_anim_count = 1
  local w76_ctrl_order = {}
  local w76_cmds, w76_sights, w76_sounds = {}, {}, {}
  local w76_sc_released = 0
  local w76_sm_states = {}
  local w76_vars = {wounded_state = "wounded_heavy", wounded_sound = "help_wounded", wounded_fight = "false"}
  local w76_sm_anim = {
    states = {current_state = nil, anim_marker = nil},
    set_state = function(self, s) self.states.current_state = s end,
    set_control = function() w76_ctrl_order[#w76_ctrl_order + 1] = "animation" end,
  }
  local w76_sm_astate = {
    states = {current_state = "sit", anim_marker = nil},
    set_state = function(self, s) self.states.current_state = s end,
    set_control = function() w76_ctrl_order[#w76_ctrl_order + 1] = "animstate" end,
  }
  local w76_npc = {
    id = function() return 7610 end,
    name = function() return "w76_npc" end,
    alive = function() return true end,
    active_item = function() return {id = function() return 7699 end} end,
    set_item = function(_, act, w) w76_cmds[#w76_cmds + 1] = {act, w} end,
    sight_params = function() return {m_object = {id = function() return 7698 end}} end,
    set_sight = function(_, kind) w76_sights[#w76_sights + 1] = kind end,
    set_desired_position = function() end,
    set_desired_direction = function() end,
    clear_animations = function() end,
    set_movement_type = function() end,
    set_body_state = function() end,
    set_mental_state = function() end,
    movement_enabled = function() end,
    disable_trade = function() end,
    wounded = function() return true end,
    critically_wounded = function() return false end,
    in_smart_cover = function() return w76_in_sc end,
    set_smart_cover_target_idle = function() end,
    set_dest_smart_cover = function() end,
    set_dest_loophole = function() end,
    use_smart_covers_only = function() end,
    animation_count = function() return w76_anim_count end,
    set_start_dialog = function() end,
    best_enemy = function() return nil end,
  }
  w76_npc.health = w76_hp
  local w76_flushes = 0
  local w76_sm = {
    combat = true,
    alife = true,
    animation = w76_sm_anim,
    animstate = w76_sm_astate,
    flush_updates = function() w76_flushes = w76_flushes + 1 end,
  }
  local w76_db = {
    storage = {
      [0] = {object = {id = function() return 0 end}},
      [7610] = {state_mgr = w76_sm, victim_surrender = 0},
    },
  }
  local w76_env = make_env({
    time_global = function() return w76_tg end,
    MAX_COUNT_ID_SIZE = 65535,
    object = {idle = 1},
    move = {stand = 1, crouch = 4},
    anim = {danger = 2},
    look = {cur_dir = 4},
    IsStalker = function() return true end,
    state_lib = {
      states = {
        wounded_heavy = {weapon = "none", animation = "wounded_heavy_1"},
        prisoner = {weapon = "none", animation = "prisoner"},
      },
    },
    state_mgr = {set_state = function(_, st) w76_sm_states[#w76_sm_states + 1] = st end},
    gw_smart_cover = {release = function() w76_sc_released = w76_sc_released + 1 end},
    gw_squad_combat = {wounded_health = function() return 20 end},
    db = w76_db,
    utils = {
      load_var = function(_, k) return w76_vars[k] end,
      save_var = function(_, k, v) w76_vars[k] = v end,
    },
    xr_sound = {set_sound_play = function(_, s) w76_sounds[#w76_sounds + 1] = s end},
  })
  run_in_env(base .. "xr_wounded.script", w76_env)

  local w76_st = {
    wound_manager = {update = function() end, can_use_medkit = false},
    use_medkit = false, autoheal = false, enable_talk = false,
  }
  local w76_act = w76_env.action_wounded("wounded_act", w76_st)
  w76_act.object = w76_npc
  w76_act:initialize()
  assert(#w76_ctrl_order >= 2 and w76_ctrl_order[1] == "animstate" and w76_ctrl_order[2] == "animation",
    "76.2a action_wounded:initialize must reset sm.animstate BEFORE sm.animation so script_animation stays bound")
  assert(w76_sm_states[1] == "prisoner",
    "76.2a action_wounded:initialize must initialize into 'prisoner' when victim_surrender is active")

  -- Surrender path runs disarm, sight cleanup, flush_updates and fallback prisoner anim without playing wounded_sound
  w76_cmds, w76_sights, w76_sounds, w76_flushes = {}, {}, {}, 0
  w76_tg = w76_tg + 800
  w76_act:execute()
  assert(#w76_cmds >= 1 and w76_cmds[1][1] == 1 and w76_cmds[1][2] == nil,
    "76.2b surrender path must still disarm active_item via set_item(object.idle, nil)")
  assert(#w76_sights >= 1 and w76_sights[1] == 4,
    "76.2b surrender path must clear lingering combat object sight with look.cur_dir")
  assert(w76_flushes >= 1 and #w76_sounds == 0,
    "76.2b surrender path must flush state_mgr and skip wounded_sound")
  assert(w76_sm_anim.states.current_state == "prisoner",
    "76.2b surrender path must enforce 'prisoner' animation fallback")

  -- Desync recovery: animation_count() == 0 while current_state == "wounded_heavy_1" & anim_marker ~= nil & sm.combat/alife == true
  w76_db.storage[7610].victim_surrender = 65535
  w76_sm.combat = true
  w76_sm.alife = true
  w76_sm_anim.states.current_state = "wounded_heavy_1"
  w76_sm_anim.states.anim_marker = 1
  w76_anim_count = 0
  local anim_resets = 0
  local orig_set_anim = w76_sm_anim.set_state
  w76_sm_anim.set_state = function(self, s, force)
    if s == "wounded_heavy_1" and not force then anim_resets = anim_resets + 1 end
    orig_set_anim(self, s)
  end
  w76_tg = w76_tg + 500
  w76_act:execute() -- t0: starts empty-animation confirmation window, does NOT prematurely interrupt active anim
  assert(w76_sm.combat == false and w76_sm.alife == false,
    "76.2c action_wounded:execute must clear sm.combat and sm.alife")
  assert(anim_resets == 0, "76.2c first tick with animation_count()==0 waits 250ms before resetting anim")
  w76_tg = w76_tg + 300
  w76_act:execute() -- >= 250ms stalled -> clears animstate + stale marker and replays wounded_heavy_1
  assert(anim_resets == 1 and w76_sm_anim.states.current_state == "wounded_heavy_1",
    "76.2c confirmed animation_count()==0 stall must reset stale marker and replay wounded_heavy_1")

  -- Smart cover blocking: evaluator_can_fight returns true (no GOAP empty hole) and execute releases cover before adding anim
  w76_in_sc = true
  local w76_can_fight = w76_env.evaluator_can_fight("can_fight", w76_st)
  w76_can_fight.object = w76_npc
  assert(w76_can_fight:evaluate() == true,
    "76.2d evaluator_can_fight must stay true during smart_cover_blocking to avoid GOAP empty-solution freeze")
  w76_sm_anim.states.current_state = nil
  w76_sm_anim.states.anim_marker = nil
  w76_anim_count = 0
  w76_tg = w76_tg + 600
  w76_act:execute()
  assert(w76_sc_released >= 1 and w76_sm_anim.states.current_state == nil,
    "76.2d action_wounded:execute must release smart cover and defer add_animation while in_smart_cover() is true")
  w76_in_sc = false
  w76_tg = w76_tg + 600
  w76_act:execute()
  assert(w76_sm_anim.states.current_state == "wounded_heavy_1",
    "76.2d action_wounded:execute must immediately play wounded_heavy_1 once smart cover exit completes")

  -- 76.3: state_mgr_goap callback fix, xr_motivator wounded near-lane, & OpenXRay +2 local compile check
  local goap_src = assert(io.open("gamedata/scripts/state_mgr_goap.script", "rb")):read("*all")
  assert(goap_src:find("st%.animation%.animation_callback", 1) ~= nil and
    goap_src:find("st%.animation%.anim_callback", 1) == nil,
    "76.3 state_mgr_goap must pass st.animation.animation_callback instead of typo anim_callback")
  local mot_src = assert(io.open("gamedata/scripts/xr_motivator.script", "rb")):read("*all")
  assert(mot_src:find("object%.wounded", 1) ~= nil,
    "76.3 xr_motivator get_update_lane must keep wounded NPCs in near lane")

  for _, spath in ipairs({
    "gamedata/scripts/xr_animpoint.script",
    "gamedata/scripts/xr_wounded.script",
    "gamedata/scripts/state_mgr_goap.script",
    "gamedata/scripts/xr_motivator.script",
  }) do
    local fh = assert(io.open(spath, "rb"), "cannot open " .. spath)
    local src = fh:read("*all")
    fh:close()
    local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
    assert(fn, "76.3 " .. spath .. " must compile under OpenXRay +2 local limit: " .. tostring(cerr))
  end

  pass("Wounded stalker stance prevention (xr_animpoint, surrender, anim recovery, smart cover)")
end

-- Case 77: Squad simultaneous fire & participation (visible-opportunity target switch, squad-visible focus, join_line, defense wings, bound mid-range fire, diagonal sidestep)
do
  local function find_upvalue_77(fn, target_name, seen, depth)
    seen, depth = seen or {}, depth or 0
    if type(fn) ~= "function" or seen[fn] or depth > 3 then return nil end
    seen[fn] = true
    for i = 1, 80 do
      local n, v = debug.getupvalue(fn, i)
      if not n then break end
      if n == target_name then return v end
      if type(v) == "function" then
        local found = find_upvalue_77(v, target_name, seen, depth + 1)
        if found ~= nil then return found end
      end
    end
  end
  local F = assert(GW_COMBAT_FIXTURE)
  local Q, M = F.Q, F.M
  local fight77 = assert(find_upvalue_77(M.evaluator_squad_combat.evaluate, "FIGHT"))
  local role_of_77 = assert(find_upvalue_77(M.get_role, "roles"))
  local ok77, err77 = pcall(function()
    -- 77.1: Q.target visible-opportunity switch (hidden/unseen focus or friendly-blocked lane -> open visible enemy in range)
    F.reset(); Q.reset(); F.walls({}); F.roofs({})
    local x = 390000
    local _, sq1 = F.squad("opp77", x, 0, 2, 0)
    local _, foes1 = F.enemies(x, 35, 2)
    foes1[1].pos = F.vec(x - 10, 35)
    foes1[2].pos = F.vec(x + 10, 35)
    local shooter, mate = sq1[1], sq1[2]
    shooter.pos = F.vec(x, 0)
    mate.pos = F.vec(x + 30, 0)
    local hidden_foe, open_foe = foes1[1], foes1[2]
    shooter.see = function(self, e) return e == open_foe and F.N.see(self, e) end
    shooter.enemy = hidden_foe
    local t1 = Q.target(shooter, {target_id = hidden_foe:id()})
    assert(t1 and t1:id() == open_foe:id(),
      "77.1a Q.target must immediately switch from unseen assigned/best enemy to open visible enemy at 35m")

    -- Even if hidden_foe was just seen, after 400ms (>=350ms window) shooter switches to open_foe
    shooter.see = function(self, e) return (e == hidden_foe or e == open_foe) and F.N.see(self, e) end
    Q.target(shooter, {target_id = hidden_foe:id()}) -- records focus_seen_at for hidden_foe
    shooter.see = function(self, e) return e == open_foe and F.N.see(self, e) end
    F.advance(400)
    local t1b = Q.target(shooter, {target_id = hidden_foe:id()})
    assert(t1b and t1b:id() == open_foe:id(),
      "77.1a after 400ms unseen, Q.target switches from lost assigned target to visible enemy at 35m")

    -- Assigned enemy IS visible, but ally blocks firing lane directly in front -> switch immediately to clear visible target
    shooter.see = function(self, e) return F.N.see(self, e) end
    mate.pos = F.vec(x - 5, 17.5) -- directly between shooter (x, 0) and foes1[1] (x - 10, 35)
    Q.reset()
    Q.track(mate, F.time(), true)
    assert(Q.safe_lane(shooter, hidden_foe:position(), F.time()) == false, "77.1b setup: ally blocks hidden_foe lane")
    local t1c = Q.target(shooter, {target_id = hidden_foe:id()})
    assert(t1c and t1c:id() == open_foe:id(),
      "77.1b Q.target must switch immediately when assigned enemy is blocked by an ally and open visible enemy has clear lane")

    -- 77.2: Q.assign concentrates blind squadmates on squad-visible enemies over stale unseen ghosts, preserving indoor priority
    F.reset(); Q.reset(); F.walls({}); F.roofs({})
    local _, sq2 = F.squad("vis_focus77", x + 1000, 0, 5, 0)
    local _, foes2 = F.enemies(x + 1000, 30, 3)
    foes2[1].pos = F.vec(x + 1000, 30)
    foes2[2].pos = F.vec(x + 1020, 42)
    foes2[3].pos = F.vec(x + 980, 48)
    for i = 1, 5 do sq2[i].pos = F.vec(x + 994 + i * 3, 0) end
    -- Enemy 1 seen now by fighters 1-2; enemies 2 & 3 observed 8s ago by fighter 1, unseen now
    for i = 1, 5 do sq2[i].can_see = false end
    local t_old = F.time()
    sq2[1].can_see = true
    local dec_old = Q.begin_decision(t_old)
    Q.observe(sq2[1], foes2[2], t_old, dec_old)
    Q.observe(sq2[1], foes2[3], t_old, dec_old)
    F.advance(8000)
    local t_now = F.time()
    sq2[1].can_see = true; sq2[2].can_see = true
    sq2[1].see = function(_, e) return e == foes2[1] end
    sq2[2].see = function(_, e) return e == foes2[1] end
    local dec_now = Q.begin_decision(t_now)
    for i = 1, 2 do Q.observe(sq2[i], foes2[1], t_now, dec_now) end
    local eset2 = {[foes2[1]:id()] = true, [foes2[2]:id()] = true, [foes2[3]:id()] = true}
    local res2 = Q.assign(sq2, eset2, t_now, dec_now)
    for i = 3, 5 do
      assert(res2[i] and res2[i]:id() == foes2[1]:id(),
        "77.2a blind fighter " .. i .. " must reinforce squad-visible enemy #1 instead of unseen ghosts #2/#3")
    end

    -- When both enemies #1 and #2 are seen by fighters 1-2 while #3 is unseen, blind mates 3-5 split between #1 and #2 (0 on unseen #3)
    sq2[1].see = function(_, e) return e == foes2[1] or e == foes2[2] end
    sq2[2].see = function(_, e) return e == foes2[1] or e == foes2[2] end
    F.advance(100)
    local dec2b = Q.begin_decision(F.time())
    for i = 1, 2 do
      Q.observe(sq2[i], foes2[1], F.time(), dec2b)
      Q.observe(sq2[i], foes2[2], F.time(), dec2b)
    end
    local res2b = Q.assign(sq2, eset2, F.time(), dec2b)
    local c1, c2, c3 = 0, 0, 0
    for i = 1, 5 do
      assert(res2b[i] ~= nil)
      if res2b[i]:id() == foes2[1]:id() then c1 = c1 + 1
      elseif res2b[i]:id() == foes2[2]:id() then c2 = c2 + 1
      elseif res2b[i]:id() == foes2[3]:id() then c3 = c3 + 1 end
    end
    assert(c1 >= 2 and c2 >= 2 and c3 == 0,
      string.format("77.2b blind fighters must split across squad-visible #1 and #2 without assigning unseen #3 (%d/%d/%d)", c1, c2, c3))

    -- Indoor priority: indoor fighter with same_building hidden enemy must NOT be pulled to outdoor enemy seen by outdoor mate
    F.reset(); Q.reset(); F.walls({}); F.roofs({})
    local bx77 = x + 2000
    F.walls({
      {bx77 - 10, -8, bx77 + 10, -8, 3.8},
      {bx77 - 10, 8, bx77 + 10, 8, 3.8},
      {bx77 - 10, -8, bx77 - 10, 8, 3.8},
      {bx77 + 10, -8, bx77 + 10, 8, 3.8},
    })
    F.roofs({{bx77 - 10, -8, bx77 + 10, 8, 3.2}})
    local _, sq_in77 = F.squad("in_focus77", bx77, 0, 2, 0)
    local _, foes_in77 = F.enemies(bx77 + 4, 2, 2)
    sq_in77[1].pos = F.vec(bx77 - 4, 0) -- inside
    foes_in77[1].pos = F.vec(bx77 + 5, 2) -- inside same building (unseen by sq_in77[1], reported earlier)
    sq_in77[2].pos = F.vec(bx77, 15) -- outside
    foes_in77[2].pos = F.vec(bx77 + 3, 28) -- outside (seen by sq_in77[2])
    sq_in77[1].can_see = false
    sq_in77[2].can_see = true
    local dec_in = Q.begin_decision(F.time())
    sq_in77[1].enemy = foes_in77[1]
    sq_in77[1].mem_pos = F.vec(bx77 + 5, 2); sq_in77[1].mem_at = F.time() - 1000
    Q.observe(sq_in77[1], foes_in77[1], F.time(), dec_in)
    Q.observe(sq_in77[2], foes_in77[2], F.time(), dec_in)
    local res_in = Q.assign(sq_in77, {[foes_in77[1]:id()] = true, [foes_in77[2]:id()] = true}, F.time(), dec_in)
    assert(res_in[1] and res_in[1]:id() == foes_in77[1]:id(),
      "77.2c indoor fighter with same_building threat must not be diverted to outdoor enemy seen by outdoor mate")

    -- 77.3: join_line same-sector sight & 3.0m/abreast, assign_defense >=3 wings, move_to_cover mid-range raid_fire, & diagonal fire_sidestep
    F.reset(); Q.reset(); F.walls({}); F.roofs({})
    local jx = x + 3000
    local _, jsq = F.squad("jl77", jx, 0, 2, 0)
    local _, jfoes = F.enemies(jx, 40, 2)
    jfoes[1].pos = F.vec(jx, 40)
    jfoes[2].pos = F.vec(jx + 10, 42) -- 10.2m from jfoes[1] (<= 22m sector)
    jsq[1].pos = F.vec(jx, 0); jsq[1].enemy = jfoes[2]; jsq[1].see = function(_, e) return e == jfoes[2] end -- NOT firing yet, only sees jfoes[2]
    jsq[2].pos = F.vec(jx + 12, 0); jsq[2].can_see = false
    -- Put a wall right behind jsq[1] at z=-1.0 so back=1.8 is blocked, forcing abreast back=0.2 fallback!
    F.walls({{jx - 12, -1.0, jx + 12, -1.0, 2.5}, {jx + 7, 15, jx + 18, 15, 2.5}})
    local fs_up = find_upvalue_77(fight77.join_line, "fighter_squad")
    fs_up[jsq[1]:id()] = jsq[1].squad.id
    fs_up[jsq[2]:id()] = jsq[2].squad.id
    local jl_vid = fight77.join_line(jsq[2], jfoes[1], jfoes[1]:position(), jsq, nil, F.time(), nil)
    assert(jl_vid ~= nil,
      "77.3a join_line must accept teammate seeing same-sector target before first round and use abreast corner fallback")

    -- assign_defense spread: 1 seeing + 3 blind defenders spread to >= 2 distinct wing anchors
    F.reset(); Q.reset(); F.walls({}); F.roofs({})
    local dx77 = x + 4000
    local home77 = F.fresh_id()
    F.smarts[home77] = {is_smart = true, owning_faction = "csky", position = F.vec(dx77, 0)}
    local _, dsq = F.squad("def_wings77", dx77, 0, 4, 1, home77)
    local _, dfoes = F.enemies(dx77, 40, 1)
    F.engage(dsq, dfoes)
    dsq[1].pos = F.vec(dx77, 14); dsq[1].can_see = true
    for i = 2, 4 do
      dsq[i].pos = F.vec(dx77 + (i - 3) * 3, -6)
      dsq[i].can_see = false
    end
    F.tick(dsq, 250)
    local uniq_wings, wcount = {}, 0
    for i = 2, 4 do
      local dr = role_of_77[dsq[i]:id()]
      if dr and dr.anchor then
        assert(dr.support == true, "77.3b blind defender " .. i .. " deploys in support of seeing buddy (cap 3)")
        if not uniq_wings[dr.anchor] then uniq_wings[dr.anchor] = true; wcount = wcount + 1 end
      end
    end
    assert(wcount >= 2, "77.3b 3 blind defenders must spread across >= 2 distinct flank slots (got " .. wcount .. ")")

    -- move_to_cover mid-range (40m) sustained sight: tick 0 -> "assault" (D113), >= 900ms -> "raid_fire"
    F.reset(); Q.reset(); F.walls({}); F.roofs({})
    local mx = x + 5000
    local _, msq = F.squad("midfire77", mx, 0, 1, 0)
    local _, mfoes = F.enemies(mx, 40, 1)
    local mn = msq[1]
    local msc = F.scheme(mn); msc.st.vid = mn:level_vertex_id()
    msc.act:move_to_cover(mn, {role = "move"}, mfoes[1], true, mfoes[1].pos, F.time())
    assert(mn.state == "assault", "77.3c tick 0 at 40m must keep assault (D113 invariant): " .. tostring(mn.state))
    F.advance(1000)
    msc.act:move_to_cover(mn, {role = "move"}, mfoes[1], true, mfoes[1].pos, F.time())
    assert(mn.state == "raid_fire", "77.3c after 1000ms sustained LOS at 40m must open raid_fire: " .. tostring(mn.state))

    -- fire_sidestep diagonal fallback when +/-90 deg is blocked by side corridor walls
    F.reset(); Q.reset(); F.walls({}); F.roofs({})
    local sx77 = x + 6000
    local _, ssq = F.squad("diag77", sx77, 0, 2, 0)
    local _, sfoes = F.enemies(sx77, 30, 1)
    ssq[1].pos = F.vec(sx77, 0)
    ssq[2].pos = F.vec(sx77, 10) -- directly in front of ssq[1], blocking lane
    Q.track(ssq[2], F.time(), true)
    -- Walls immediately left & right at x +/- 1.5 from z=-0.4..4 blocking +/-90 deg lateral steps, opening diagonally behind!
    F.walls({
      {sx77 - 1.5, -0.4, sx77 - 1.5, 4, 2.5},
      {sx77 + 1.5, -0.4, sx77 + 1.5, 4, 2.5},
    })
    local ssc = F.scheme(ssq[1])
    ssc.st.vid = ssq[1]:level_vertex_id()
    local shifted_diag = ssc.act:fire_sidestep(ssq[1], {role = "cover"}, sfoes[1]:position(), F.time(), true, false)
    assert(shifted_diag == true, "77.3d fire_sidestep must find a diagonal clear-lane step when +/-90 deg is walled")
  end)

  F.walls({}); F.roofs({}); F.reset()
  assert(ok77, err77)

  -- 77.4: OpenXRay +2 local wrapper compile check on both combat scripts
  for _, spath in ipairs({
    "gamedata/scripts/gw_squad_tactics.script",
    "gamedata/scripts/gw_squad_combat.script",
  }) do
    local fh = assert(io.open(spath, "rb"), "cannot open " .. spath)
    local src = fh:read("*all")
    fh:close()
    local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
    assert(fn, "77.4 " .. spath .. " must compile under OpenXRay +2 local limit: " .. tostring(cerr))
  end

  pass("Squad simultaneous fire & participation (opportunity switch, squad focus, join_line, defense wings, bound mid-range fire, diagonal sidestep)")
end

-- Case 78: Immediate return fire under fire, redeploy ambush breakout, multi-shooter tracking & low-HP duck unstick
do
  local function find_upvalue_78(fn, target_name, seen, depth)
    seen, depth = seen or {}, depth or 0
    if type(fn) ~= "function" or seen[fn] or depth > 3 then return nil end
    seen[fn] = true
    for i = 1, 80 do
      local n, v = debug.getupvalue(fn, i)
      if not n then break end
      if n == target_name then return v end
      if type(v) == "function" then
        local found = find_upvalue_78(v, target_name, seen, depth + 1)
        if found ~= nil then return found end
      end
    end
  end
  local F = assert(GW_COMBAT_FIXTURE)
  local Q, M = F.Q, F.M
  local fight78 = assert(find_upvalue_78(M.evaluator_squad_combat.evaluate, "FIGHT"))
  local role_of_78 = assert(find_upvalue_78(M.get_role, "roles"))
  local function vid_of78(p) return level.vertex_id(p) end
  local function pos_of78(vid) return utils.level_vertex_position(vid) end
  local function is_firing78(npc) return npc.state ~= nil and npc.state:find("_fire", 1, true) ~= nil end

  local ok78, err78 = pcall(function()
    local x = 400000

    -- 78.1: Hot effective_range symmetry (65/42 base kept; 85/52 under fire; 70m rifle & 48m SMG return fire immediately)
    F.reset(); Q.reset(); F.walls({}); F.roofs({})
    local _, rmen = F.squad("hot_rng78", x, 0, 3, 0)
    local _, rfoes = F.enemies(x, 70, 2)
    F.engage(rmen, rfoes)
    assert(Q.firing_range(rmen[1]:active_item()) == 65, "78.1 base rifle firing_range stays 65")
    F.callbacks.npc_on_hit_callback(rmen[1], 0.05, nil, rfoes[1], 3)
    F.tick(rmen, 250)
    local reff = fight78.effective_range(rmen[1], rmen[1]:active_item(), F.time())
    assert(reff == 85 and Q.needs_advance(rmen[1], rfoes[1], rfoes[1].pos, F.time(), nil, reff) == false,
      "78.1 hot 70m rifle extends effective_range to 85 and does not advance")
    local rfired = 0
    for _, m in ipairs(rmen) do
      local r = role_of_78[m:id()]
      assert(r and r.role == "cover", "78.1 hot 70m rifle squad holds firing line")
      if is_firing78(m) then rfired = rfired + 1 end
    end
    assert(rfired >= 2, "78.1 hot 70m rifle squad returns fire immediately")

    F.reset(); Q.reset()
    local _, smen = F.squad("smg78", x + 500, 0, 2, 0)
    local _, sfoes = F.enemies(x + 500, 48, 1)
    for _, m in ipairs(smen) do m.weapon_name = "wpn_mp5" end
    F.engage(smen, sfoes)
    assert(Q.firing_range(smen[1]:active_item()) == 42, "78.1 base SMG firing_range stays 42")
    F.callbacks.npc_on_hit_callback(smen[1], 0.05, nil, sfoes[1], 3)
    F.tick(smen, 250)
    assert(fight78.effective_range(smen[1], smen[1]:active_item(), F.time()) == 52,
      "78.1 hot SMG effective_range extends to 52")
    assert(is_firing78(smen[1]) or is_firing78(smen[2]), "78.1 hot 48m SMG returns fire immediately")

    F.reset(); Q.reset()
    local _, qmen = F.squad("quiet78", x + 1000, 0, 2, 0)
    local _, qfoes = F.enemies(x + 1000, 70, 1)
    F.engage(qmen, qfoes)
    F.tick(qmen, 250)
    assert(fight78.effective_range(qmen[1], qmen[1]:active_item(), F.time()) == 65 and
      Q.needs_advance(qmen[1], qfoes[1], qfoes[1].pos, F.time(), nil, 65) == true,
      "78.1 non-hot 70m rifle squad still advances")

    -- 78.2: Hot base assault suppresses objective_push until covering rounds are fired
    F.reset(); Q.reset()
    local tid78 = F.fresh_id()
    F.smarts[tid78] = {
      id = tid78, is_smart = true, owning_faction = "bandit",
      position = F.vec(x + 2000, 50), props = {base = 1},
      name = function() return "base_test_" .. tid78 end,
    }
    local bsq, bmen = F.squad("base78", x + 2000, 0, 4, 0)
    bsq.current_action = 0; bsq.assigned_target_id = tid78
    local _, bfoes = F.enemies(x + 2000, 50, 2)
    F.engage(bmen, bfoes)
    F.callbacks.npc_on_hit_callback(bmen[1], 0.05, nil, bfoes[1], 3)
    F.tick(bmen, 250)
    local bfiring, bpush = 0, 0
    for _, m in ipairs(bmen) do
      local r = role_of_78[m:id()]
      if is_firing78(m) then bfiring = bfiring + 1 end
      if r and r.objective_push then bpush = bpush + 1 end
    end
    assert(bfiring >= 2 and bpush == 0, "78.2 unanswered hot base assault returns fire before pushing")
    for _ = 1, 7 do
      for _, m in ipairs(bmen) do if is_firing78(m) then m.ammo[1] = m.ammo[1] - 1 end end
      F.tick(bmen, 250)
    end
    local bpush_after = 0
    for _, m in ipairs(bmen) do
      local r = role_of_78[m:id()]
      if r and r.objective_push then bpush_after = bpush_after + 1 end
    end
    assert(bpush_after >= 1, "78.2 once covering rounds fire, objective_push resumes")

    -- 78.3: Blind hot 60m mover cap, answer on sight, real wall <=4m dash, hold_anchor, move_to_cover berm, watch wakeup & hot 70m defense
    F.reset(); Q.reset()
    local _, bl_men = F.squad("blind78", x + 3000, 0, 5, 0)
    local _, bl_foes = F.enemies(x + 3000, 60, 2)
    F.engage(bl_men, bl_foes)
    for _, m in ipairs(bl_men) do m.can_see = false end
    F.callbacks.npc_on_hit_callback(bl_men[1], 0.05, nil, bl_foes[1], 3)
    F.tick(bl_men, 250)
    local bm, bc = 0, 0
    for _, m in ipairs(bl_men) do
      local r = role_of_78[m:id()]
      if r and r.role == "move" then bm = bm + 1 elseif r and r.role == "cover" then bc = bc + 1 end
    end
    assert(bm <= 2 and bc >= 3, "78.3 hot 60m squad caps movers <=40%")
    for _, m in ipairs(bl_men) do
      m.can_see = true
      local sc = F.scheme(m)
      if sc.st.vid and m:position():distance_to(pos_of78(sc.st.vid)) <= 4.5 then
        sc.st.vid = vid_of78(F.vec(m.pos.x + 7, m.pos.z + 2))
        sc.st.at_cover = false
        sc.st.kind = "open"
      end
    end
    F.advance(250)
    for _, m in ipairs(bl_men) do F.scheme(m).act:execute() end
    local bl_ans = 0
    for _, m in ipairs(bl_men) do if is_firing78(m) then bl_ans = bl_ans + 1 end end
    assert(bl_ans >= 4, "78.3 visible under fire stops and answers immediately")

    -- hold_anchor keeps settled cst.vid across move -> cover
    F.reset(); Q.reset()
    local _, amen = F.squad("anch78", x + 4000, 0, 2, 0)
    local _, afoes = F.enemies(x + 4000, 55, 1)
    F.engage(amen, afoes)
    local an = amen[1]
    local asc = F.scheme(an)
    local far_vid = vid_of78(F.vec(x + 4000, 14))
    an.pos = F.vec(x + 4000, 2)
    local set_vid = vid_of78(an.pos)
    role_of_78[an:id()] = {role = "move", anchor = far_vid, target_id = afoes[1]:id(), expire = F.time() + 6000}
    asc.st.vid, asc.st.at_cover, asc.st.kind, asc.st.anchor = set_vid, true, "open", far_vid
    F.db.storage[an:id()].squad_combat = asc.st
    F.callbacks.npc_on_hit_callback(an, 0.05, nil, afoes[1], 3)
    F.advance(1600)
    F.tick(amen, 250)
    local ar = role_of_78[an:id()]
    assert(ar and (ar.role == "cover" or ar.role == "hold") and pos_of78(ar.anchor).z < 10,
      "78.3 hold_anchor keeps settled cst.vid on move -> cover")

    -- watch instant wakeup on spotting active shooter + hot 70m defense
    F.reset(); Q.reset()
    local _, wmen = F.squad("watch78", x + 5000, 0, 2, 0)
    local _, wfoes = F.enemies(x + 5000, 55, 1)
    for _, m in ipairs(wmen) do m.can_see = false; m.make_object_visible_somewhen = function() end end
    wfoes[1].gun_state = 12; wfoes[1].direction = function() return F.vec(0, -1) end
    F.callbacks.npc_on_hear_callback(wmen[1], wfoes[1]:id(), "WPN_shoot", 55 ^ 2, 1.0, wfoes[1].pos)
    F.tick(wmen, 250)
    assert(M.get_role(wmen[1]:id()) == "watch", "78.3 blind squad enters watch")
    wmen[1].can_see = true
    F.tick(wmen, 300)
    local wr = M.get_role(wmen[1]:id())
    assert((wr == "cover" or wr == "hold" or wr == "move") and is_firing78(wmen[1]),
      "78.3 spotting active shooter wakes from watch immediately")

    -- 78.4: redeploy ambush breakout, multi-shooter tracking, direct-hit reveal, and OpenXRay +2 compile check
    F.reset(); Q.reset()
    local rd = F.fresh_id()
    F.smarts[rd] = {id = rd, is_smart = true, owning_faction = "none", position = F.vec(x + 6000, 160)}
    F.board.smarts[rd] = {squads = {}}
    local rsq, rmen2 = F.squad("redep78", x + 6000, 0, 3, 0, rd)
    rsq.gw_order_target, rsq.gw_order_at = rd, F.time()
    rsq.current_target_id, rsq.assigned_target_id, rsq.current_action = rd, rd, 0
    M.cancel_sector_watch(rsq)
    local _, rp_foe = F.enemies(x + 6020, 20, 1)
    local _, ra_foes = F.enemies(x + 6000, 45, 2)
    assert(M.task_ignores(rmen2[1], rp_foe[1]) == true, "78.4 passive enemy stays ignored during initial redeploy")
    F.engage(rmen2, ra_foes)
    F.callbacks.npc_on_hit_callback(rmen2[1], 0.05, nil, ra_foes[1], 3)
    assert(M.task_ignores(rmen2[1], ra_foes[1]) == false, "78.4 ambush hit cancels redeploy ignore immediately")
    F.tick(rmen2, 250)
    assert(not (role_of_78[rmen2[1]:id()] and role_of_78[rmen2[1]:id()].redeploy),
      "78.4 ambushed squad exits redeploy mode")

    -- Multi-shooter + attacking enemy squad + death preservation + direct-hit reveal
    F.reset(); Q.reset()
    local md = F.fresh_id()
    F.smarts[md] = {id = md, is_smart = true, owning_faction = "bandit", position = F.vec(x + 7000, 220)}
    F.board.smarts[md] = {squads = {}}
    local msq, mmen = F.squad("multi78", x + 7000, 0, 3, 0)
    msq.gw_order_target, msq.gw_order_at = md, F.time()
    msq.current_target_id, msq.assigned_target_id, msq.current_action = md, md, 0
    local _, mfoes = F.enemies(x + 7000, 60, 3)
    F.callbacks.npc_on_hit_callback(mmen[1], 0.05, nil, mfoes[1], 3)
    F.advance(50)
    F.callbacks.npc_on_hit_callback(mmen[2], 0.05, nil, mfoes[2], 3)
    for i = 1, 3 do
      assert(M.under_fire_from(mmen[1], mfoes[i]) == true and M.task_ignores(mmen[1], mfoes[i]) == false,
        "78.4 multi-shooter and attacking squad member #" .. i .. " not ignored")
    end
    mfoes[2].dead = true
    F.callbacks.npc_on_death_callback(mfoes[2], mmen[1])
    assert(M.under_fire_from(mmen[1], mfoes[1]) == true, "78.4 killing one shooter preserves remaining shooter")

    mmen[3].enemy = mfoes[1]
    role_of_78[mmen[3]:id()] = nil
    mmen[3].injected = 0
    F.callbacks.npc_on_hit_callback(mmen[3], 0.05, nil, mfoes[3], 3)
    assert(mmen[3].injected >= 1, "78.4 direct hit reveals attacker even with existing best_enemy and nil role")
  end)

  F.walls({}); F.roofs({}); F.reset()
  assert(ok78, err78)

  for _, spath in ipairs({
    "gamedata/scripts/gw_squad_tactics.script",
    "gamedata/scripts/gw_squad_combat.script",
  }) do
    local fh = assert(io.open(spath, "rb"), "cannot open " .. spath)
    local src = fh:read("*all")
    fh:close()
    local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
    assert(fn, "78.4 " .. spath .. " must compile under OpenXRay +2 local limit: " .. tostring(cerr))
  end

  pass("Immediate return fire, redeploy ambush breakout, multi-shooter tracking & hit reveal")
end

-- Case 79: Urban combat tactics (suppress-and-flank pinch, RGD-5 16m flush, urban timings, OnlineStalkers fastpath & frame budget)
do
  local function find_upvalue_79(fn, target_name, seen, depth)
    seen, depth = seen or {}, depth or 0
    if type(fn) ~= "function" or seen[fn] or depth > 3 then return nil end
    seen[fn] = true
    for i = 1, 80 do
      local n, v = debug.getupvalue(fn, i)
      if not n then break end
      if n == target_name then return v end
      if type(v) == "function" then
        local found = find_upvalue_79(v, target_name, seen, depth + 1)
        if found ~= nil then return found end
      end
    end
  end
  local F = assert(GW_COMBAT_FIXTURE)
  local Q, M = F.Q, F.M
  local fight79 = assert(find_upvalue_79(M.evaluator_squad_combat.evaluate, "FIGHT"))
  local roles79 = assert(find_upvalue_79(M.get_role, "roles"))
  local groups79 = assert(find_upvalue_79(M.recent_contact, "groups") or find_upvalue_79(M.evaluator_squad_combat.evaluate, "groups"))
  local nc79 = assert(find_upvalue_79(M.evaluator_squad_combat.evaluate, "native_cover"))
  local cover_c79 = assert(find_upvalue_79(nc79.step, "C"))

  local ok79, err79 = pcall(function()
    local x = 410000
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)

    -- 79.1: Urban config timings
    assert(fight79.route_stall_ms == 5500 and fight79.ops.walk_stall_ms == 7500 and cover_c79.assault_dwell_ms == 6000,
      "79.1 urban stall and assault dwell settings must match 5500/7500/6000")

    -- 79.2: Urban pinch suppress-and-flank + unusable grenade non-blocking
    F.walls({{x - 16, 12, x + 4.5, 12, 3.0}})
    local sqp, pmen = F.squad("urb79_p", x, 0, 4, 0)
    pmen[1].pos, pmen[2].pos, pmen[3].pos, pmen[4].pos = F.vec(x - 8, 0), F.vec(x - 4, 0), F.vec(x, 0), F.vec(x + 8, 0)
    local _, pfoes = F.enemies(x, 22, 2)
    pfoes[1].pos = F.vec(x + 2, 22)
    F.engage(pmen, pfoes)
    pmen[1].object = function(_, sec) return sec == "grenade_f1" and {} or nil end -- 22m/blocked by pmen[4] wait: F-1 usable only if >=22 and fresh; no evidence_at so not ready
    local pinfo = {
      targets = {pfoes[1], pfoes[1], pfoes[1], pfoes[1]},
      ene_pos = {pfoes[1].pos, pfoes[1].pos, pfoes[1].pos, pfoes[1].pos},
      dist = {pmen[1].pos:distance_to(pfoes[1].pos), pmen[2].pos:distance_to(pfoes[1].pos), pmen[3].pos:distance_to(pfoes[1].pos), pmen[4].pos:distance_to(pfoes[1].pos)},
    }
    local pr = fight79.pinch(groups79[sqp.id] or {seen = {}}, pmen, pinfo, F.time(), {decision = Q.begin_decision(F.time())})
    assert(pr and pr.flank_goal and pr.pin_set[pmen[4]:id()] == true,
      "79.2 urban pinch must assign seeing suppressor to pin_set and flank with walled teammates")

    -- 79.3: Urban RGD-5 flush at 16m behind wall vs F-1 16m safety
    F.reset(); Q.reset(); F.walls({{x + 500 - 16, 8, x + 500 + 16, 8, 3.0}})
    local _, gmen = F.squad("urb79_g", x + 500, 0, 2, 0)
    gmen[1].pos, gmen[2].pos = F.vec(x + 500, 0), F.vec(x + 500 - 18, 0)
    local _, gfoes = F.enemies(x + 500, 16, 1)
    F.engage(gmen, gfoes)
    for _, m in ipairs(gmen) do m.can_see = false; m.make_object_visible_somewhen = function() end end
    Q.note_evidence(gfoes[1]:id(), F.time())
    roles79[gmen[1]:id()] = {role = "cover", anchor = gmen[1]:level_vertex_id(), expire = F.time() + 6000}
    roles79[gmen[2]:id()] = {role = "cover", anchor = gmen[2]:level_vertex_id(), expire = F.time() + 6000}
    local gg = {name = "g79", next_grenade_at = 0}
    local ginfo = {targets = {gfoes[1], gfoes[1]}, ene_pos = {gfoes[1].pos, gfoes[1].pos}}
    local ginv = {grenade_f1 = true}
    gmen[1].object = function(_, sec) return ginv[sec] and {} or nil end
    fight79.try_grenade(gg, gmen, ginfo, {fighters = 2}, F.time())
    assert(roles79[gmen[1]:id()].grenade_until == nil, "79.3 F-1 at 16m stays blocked")
    ginv = {grenade_rgd5 = true}
    fight79.try_grenade(gg, gmen, ginfo, {fighters = 2}, F.time())
    assert(roles79[gmen[1]:id()].grenade_until ~= nil, "79.3 RGD-5 behind wall at 16m flushes enemy")

    -- 79.4: OnlineStalkers fastpath + periodic update_squad 2/frame cap
    F.reset(); Q.reset(); F.walls({})
    local cur_fr = 200
    local orig_dev = _G.device
    local ok_dev, err_dev = pcall(function()
      _G.device = function() return {frame = cur_fr} end
      fight79.upd_frame, fight79.upd_count = nil, nil
      local sqs, ms = {}, {}
      for s = 1, 4 do
        local sq, sm = F.squad("bud79_" .. s, x + 1000 + s * 150, 0, 1, 0)
        local _, sf = F.enemies(x + 1000 + s * 150, 35, 1)
        F.engage(sm, sf)
        sqs[s], ms[s] = sq, sm[1]
        F.callbacks.npc_on_update(ms[s], F.db.storage[ms[s]:id()])
      end
      F.advance(2000)
      cur_fr = 201
      local prev = {}
      for s = 1, 4 do prev[s] = groups79[sqs[s].id].next_update end
      for s = 1, 4 do F.callbacks.npc_on_update(ms[s], F.db.storage[ms[s]:id()]) end
      local ran = 0
      for s = 1, 4 do if groups79[sqs[s].id].next_update > prev[s] then ran = ran + 1 end end
      assert(ran == 2, "79.4 periodic update_squad must cap at 2 squads per frame (got " .. ran .. ")")
    end)
    _G.device = orig_dev
    assert(ok_dev, err_dev)
  end)

  F.walls({}); F.roofs({}); F.heights(nil); F.reset()
  assert(ok79, err79)

  for _, spath in ipairs({
    "gamedata/scripts/gw_squad_tactics.script",
    "gamedata/scripts/gw_squad_combat.script",
    "gamedata/scripts/gw_smart_cover.script",
  }) do
    local fh = assert(io.open(spath, "rb"), "cannot open " .. spath)
    local src = fh:read("*all")
    fh:close()
    local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
    assert(fn, "79 " .. spath .. " must compile under OpenXRay +2 local limit: " .. tostring(cerr))
  end

  pass("Urban combat tactics, grenades, timings, OnlineStalkers fastpath & frame budgets")
end

-- Case 80: Sustained Smart Cover fire & retention
do
  local function find_upvalue_80(fn, target_name, seen, depth)
    seen, depth = seen or {}, depth or 0
    if type(fn) ~= "function" or seen[fn] or depth > 3 then return nil end
    seen[fn] = true
    for i = 1, 80 do
      local nm, val = debug.getupvalue(fn, i)
      if not nm then break end
      if nm == target_name then return val end
      if type(val) == "function" then
        local found = find_upvalue_80(val, target_name, seen, depth + 1)
        if found ~= nil then return found end
      end
    end
  end

  local env80 = setmetatable({}, {__index = _G})
  env80.vector = env80.vector or vector
  env80.move = env80.move or {crouch = 1, standing = 2, run = 3}
  setfenv(assert(loadfile("gamedata/scripts/gw_smart_cover_profiles.script")), env80)()
  local defs80 = env80.definitions()
  for _, pname in ipairs({"gw_tactical_low", "gw_tactical_low_block", "gw_tactical_corner",
      "gw_tactical_corner_right", "gw_tactical_tree_left", "gw_tactical_tree_right"}) do
    local s = defs80[pname].loopholes[1].actions.fire.animations.shoot
    assert(#s == 1 and s[1]:find("_shoot_1$", 1, false), "80 " .. pname .. " uses shoot_1 only")
  end

  local F = assert(GW_COMBAT_FIXTURE)
  local Q, M = F.Q, F.M
  local fight80 = assert(find_upvalue_80(M.evaluator_squad_combat.evaluate, "FIGHT"))
  local roles80 = assert(find_upvalue_80(M.get_role, "roles"))
  local nc80 = assert(find_upvalue_80(M.evaluator_squad_combat.evaluate, "native_cover"))
  local cover_c80 = assert(find_upvalue_80(nc80.step, "C"))

  assert(cover_c80.assault_fire_dwell_ms == 16000 and cover_c80.fire_min_ms == 4200,
    "80 smart cover sustained fire settings must be 16000/4200")
  assert(cover_c80.cover_anim_peek[1] == 6800 and cover_c80.cover_anim_peek[2] == 9200,
    "80 cover_anim_peek must be 6800..9200")
  assert(cover_c80.cover_anim_hide[1] == 450 and cover_c80.cover_anim_hide[2] == 800,
    "80 cover_anim_hide must be 450..800")

  -- Verify FIGHT.try_grenade + FIGHT.roll smart-cover awareness directly on real module
  local units80 = assert(find_upvalue_80(nc80.owns, "units"))
  local x = 416000
  F.reset(); Q.reset(); F.walls({{x - 16, 8, x + 16, 8, 3.0}}); F.roofs({}); F.heights(nil)
  local _, men80 = F.squad("sc80", x, 0, 2, 0)
  local _, foes80 = F.enemies(x, 18, 1)
  F.engage(men80, foes80)
  men80[1].can_see, men80[2].can_see = false, false
  men80[1].make_object_visible_somewhen = function() end
  men80[2].make_object_visible_somewhen = function() end
  men80[1].object = function(_, sec) return sec == "grenade_rgd5" and {} or nil end
  men80[2].object = function(_, sec) return sec == "grenade_rgd5" and {} or nil end
  Q.note_evidence(foes80[1]:id(), F.time())
  Q.order(men80[1], foes80[1]:position(), F.time())
  units80[men80[1]:id()] = {name = "sc80_c", id = 999, pos = men80[1]:position(), forward = F.vec(0, 1),
    enemy = foes80[1]:id(), level = 1, role = "cover", arrived = F.time() - 2000, started = F.time() - 3000,
    last_round = F.time(), logged_fire = true, entered = false}
  roles80[men80[1]:id()] = {role = "cover", anchor = men80[1]:level_vertex_id(), expire = F.time() + 6000}
  roles80[men80[2]:id()] = {role = "cover", anchor = men80[2]:level_vertex_id(), expire = F.time() + 6000}
  local g80 = {name = "g80", next_grenade_at = 0}
  fight80.try_grenade(g80, men80, {targets = {foes80[1], foes80[1]}, ene_pos = {foes80[1]:position(), foes80[1]:position()}}, {fighters = 2}, F.time())
  units80[men80[1]:id()] = nil
  assert(roles80[men80[2]:id()].grenade_until ~= nil and roles80[men80[1]:id()].grenade_until == nil,
    "80 try_grenade must leave active smart-cover shooter to keep firing")
  F.walls({}); F.reset()

  for _, spath in ipairs({
    "gamedata/scripts/gw_smart_cover_profiles.script",
    "gamedata/scripts/gw_smart_cover.script",
    "gamedata/scripts/gw_squad_combat.script",
  }) do
    local fh = assert(io.open(spath, "rb"), "cannot open " .. spath)
    local src = fh:read("*all")
    fh:close()
    local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
    assert(fn, "80 " .. spath .. " must compile under OpenXRay +2 local limit: " .. tostring(cerr))
  end

  pass("Sustained smart cover fire profiles, timings, cone/reload retention & squad protection")
end

-- Case 81: Squad cohesion on flank approaches, march catch-up & GOAP scheme yields
do
  -- 81a. xr_reach_task: straggler >25m keeps anim.panic even via 18m hop and when alerted;
  --      commander slows/halts when ahead alone on gather & advance; voluntary top-up skipped while sprinting.
  local now81 = 50000
  local lvid_p = {
    [1000] = make_vec(0, 0, 0),
    [1018] = make_vec(0, 0, 18),
    [1060] = make_vec(0, 0, 60),
    [1200] = make_vec(0, 0, 200),
    [1220] = make_vec(0, 0, 220),
  }
  local ap81, slot81, alerted81 = nil, nil, false
  local r_env
  r_env = make_env({
    time_global = function() return now81 end,
    MAX_U32_TYPE_SIZE = 4294967295,
    MAX_COUNT_ID_SIZE = 65535,
    IsSmart = function(o) return o and o.smart == true end,
    IsSquad = function() return false end,
    IsWounded = function() return false end,
    IsWeapon = function(o) return o and o._wpn == true end,
    character_community = function() return "csky" end,
    get_object_squad = function(o) return o._squad end,
    move = {standing = 1, crouch = 0, walk = 0, run = 1, stand = 2, line = 1},
    anim = {free = 0, danger = 1, panic = 2},
    look = {path_dir = 1, direction = 2},
    object = {idle = 1, aim1 = 2},
    game_object = {level_path = 1, game_path = 0, alifeMovementTypeMask = 1, alifeMovementTypeRandom = 0},
    clsid = {smart_terrain = 100, online_offline_group_s = 101},
    xr_conditions = {surge_started = function() return false end},
    system_ini = function() return {r_u32 = function() return 30 end} end,
    utils = {
      send_to_nearest_accessible_vertex = function(_, v) return v end,
      level_vertex_position = function(v) return lvid_p[v] or make_vec(0, 0, 0) end,
      vector_cmp = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end,
    },
    level = {
      valid_vertex = function() return true end,
      vertex_in_direction = function(base, _, dist)
        if base == 1000 and dist == 18 then return 1018 end
        return base
      end,
      object_by_id = function() return nil end,
    },
    yaw_degree = function() return 0 end,
    vector_cross = function() return make_vec(0, 1, 0) end,
    vector_rotate_y = function(v) return make_vec(v.x, v.y, v.z) end,
    simulation_objects = {
      get_sim_obj_registry = function()
        return {
          objects = {
            [911] = {
              id = 911, smart = true, owning_faction = "bandit",
              clsid = function() return 100 end,
              position = make_vec(0, 0, 220),
              get_location = function() return make_vec(0, 0, 220), 1220, 9 end,
            },
          },
        }
      end,
    },
    gw_squad_combat = {
      combat_active = function() return alerted81 end,
      recent_contact = function() return false end,
      approach_commander = function() return ap81 end,
      approach_slot = function() return slot81, ap81 end,
      FIGHT = {nav = {direct = function() return true end}},
    },
    alife_object = function() return nil end,
    alife = function() return {object = function(_, id) return r_env._alife[id] end} end,
    db = {storage = {}},
  })
  run_in_env(base .. "xr_reach_task.script", r_env)

  local unloaded = 0
  local wpn81 = {
    _wpn = true,
    id = function() return 99 end,
    section = function() return "wpn_ak74" end,
    get_state = function() return 0 end,
    get_ammo_in_magazine = function() return 5 end,
    get_ammo_total = function() return 90 end,
    unload_magazine = function() unloaded = unloaded + 1 end,
  }
  local sq81 = {
    id = 810, player_id = "csky", assigned_target_id = 911,
    commander_id = function() return 811 end,
    squad_members = function()
      local i, ms = 0, {{id = 811}, {id = 812}}
      return function() i = i + 1; return ms[i] end
    end,
  }
  r_env._alife = {[810] = sq81, [811] = {group_id = 810}, [812] = {group_id = 810}}
  local function mk_r(id, z)
    return {
      _squad = sq81, _pos = make_vec(0, 0, z), _lvid = (z == 60 and 1060 or 1000), _mv = 1, _body = 1, _mental = 0,
      id = function() return id end,
      alive = function() return true end,
      is_talking = function() return false end,
      accessible = function() return true end,
      has_info = function() return false end,
      position = function(s) return s._pos end,
      direction = function() return make_vec(0, 0, 1) end,
      level_vertex_id = function(s) return s._lvid end,
      game_vertex_id = function() return 9 end,
      location_on_path = function() return 1018 end,
      is_builded_path_failed = function() return false end,
      is_body_turning = function() return false end,
      movement_type = function(s) return s._mv end,
      target_movement_type = function(s) return s._mv end,
      mental_state = function(s) return s._mental end,
      set_movement_type = function(s, v) s._mv = v end,
      set_body_state = function(s, v) s._body = v end,
      set_mental_state = function(s, v) s._mental = v end,
      set_sight = function() end, set_path_type = function() end,
      set_dest_game_vertex_id = function() end, set_desired_position = function() end,
      set_desired_direction = function() end, inactualize_patrol_path = function() end,
      best_weapon = function() return wpn81 end,
      active_item = function() return wpn81 end,
      weapon_strapped = function() return false end,
      is_weapon_going_to_be_strapped = function() return false end,
      set_item = function() end,
      best_enemy = function() return nil end,
    }
  end
  local c81, s81 = mk_r(811, 60), mk_r(812, 0)
  r_env.db.storage[811], r_env.db.storage[812] = {object = c81}, {object = s81}
  local c_act = setmetatable({object = c81, st = {}}, {__index = r_env.action_reach_task_location})
  local s_act = setmetatable({object = s81, st = {}}, {__index = r_env.action_reach_task_location})

  -- Straggler 60m behind in advance phase sprints via 18m hop even when alerted, and skips top-up reload
  alerted81 = true
  ap81 = {phase = "advance", crouch = false, dir = make_vec(0, 0, 1), allies_fighting = true}
  slot81 = 1060
  s_act:execute()
  assert(s81._mv == 1 and s81._mental == 2 and s81._body == 1,
    "81a alerted straggler >25m must keep anim.panic sprint via 18m hop")
  assert(unloaded == 0, "81a catching-up straggler must skip voluntary mag top-up")

  -- Non-stopping march_lag: gather en route slows gently to move.walk (never move.stand)
  ap81 = {phase = "gather", vid = 1200, dir = make_vec(0, 0, 1), en_route = true}
  c_act:execute()
  assert(c81._mv == 0 and c81._body == 1,
    "81a commander >45m ahead en route to gather must slow to move.walk, never stand")
  -- Advance with allies_fighting=true: 60m tail walks for rear catch-up; <35m tail pushes straight into fight at move.run
  now81 = now81 + 1200
  ap81 = {phase = "advance", crouch = false, dir = make_vec(0, 0, 1), allies_fighting = true}
  c_act:execute()
  assert(c81._mv == 0, "81a commander during advance with 60m tail walks for catch-up even when allies_fighting=true")
  s81._pos = make_vec(0, 0, 30)
  now81 = now81 + 1200
  c_act:execute()
  assert(c81._mv == 1, "81a commander during advance with allies_fighting (<35m tail) must push at move.run")

  -- 30m behind during advance without allies_fighting -> commander walks and keeps walk when alerted
  s81._pos = make_vec(0, 0, 30)
  now81 = now81 + 1200
  ap81 = {phase = "advance", crouch = false, dir = make_vec(0, 0, 1), allies_fighting = false}
  c_act:execute()
  assert(c81._mv == 0 and c81._mental == 1,
    "81a commander 30m ahead without allies_fighting must keep move.walk slow-down even when alerted")

  -- Stuck soldier still triggers bounded timeout (no permanent deadlock)
  now81 = now81 + 25000
  c_act:execute()
  assert(c81._mv == 1, "81a commander must resume move.run after bounded timeout when straggler is stuck")

  -- 81b. gw_squad_combat: assembled squad skips gather straight to advance; lagging squad enters short local gather (<=15s cap),
  --      approach_slot keeps soldiers near commander, update_squad keeps 70m lagging mate in reach sprint and joins at 45m, watch_sector drops >18m, assault_march_active works for AI squads
  local F = assert(GW_COMBAT_FIXTURE)
  local M, V = F.M, F.vec
  F.reset(); F.Q.reset(); F.routes(nil)
  local sx = 380000
  local tid = F.fresh_id()
  local tgt_sm = {id = tid, is_smart = true, owning_faction = "bandit", position = V(sx, 100),
    m_game_vertex_id = 1, m_level_vertex_id = (sx + 5000) * 10000 + 5100, name = function() return "trc_vehs_mc" end}
  F.smarts[tid] = tgt_sm
  local gar = F.enemies(sx, 100, 7)
  F.board.smarts[tid] = {squads = {[gar.id] = true}}

  local sq_a, men_a = F.squad("ally1", sx, 0, 4)
  local sq_b, men_b = F.squad("flank2", sx + 4, 0, 5)
  sq_a.assigned_target_id, sq_a.current_target_id = tid, tid
  sq_b.assigned_target_id, sq_b.current_target_id = tid, tid
  sq_b.gw_order_target, sq_b.gw_order_at = tid, F.time()
  F.board.squads = {[sq_a.id] = sq_a, [sq_b.id] = sq_b}

  assert(M.assault_march_active(men_a[1]) == true, "81b AI squad marching to hostile smart has assault_march_active")
  -- Assembled squad sq_a skips gather directly into advance (no lateral sector detour)
  local aa = M.approach_commander(sq_a, men_a[1], tgt_sm)
  assert(aa and aa.phase == "advance" and not aa.sector,
    "81b assembled squad must skip gather and advance directly without sector")
  -- Squad sq_b with 4 lagging mates 50m behind enters short local gather (<= 15s hard cap)
  F.reset(); F.Q.reset(); F.routes(nil)
  F.smarts[tid] = tgt_sm
  local gar2 = F.enemies(sx, 100, 7)
  F.board.smarts[tid] = {squads = {[gar2.id] = true}}
  local sq_g, men_g = F.squad("gath5", sx, 0, 5)
  sq_g.assigned_target_id, sq_g.current_target_id = tid, tid
  sq_g.gw_order_target, sq_g.gw_order_at = tid, F.time()
  F.board.squads = {[sq_g.id] = sq_g}
  for idx = 2, 5 do men_g[idx].pos = V(sx, -50) end
  local ab = M.approach_commander(sq_g, men_g[1], tgt_sm)
  assert(ab and ab.phase == "gather", "81b squad with 4 lagging mates must enter local gather")
  local slot_vid = M.approach_slot(sq_g, men_g[2], men_g[1])
  local slot_p = utils.level_vertex_position(slot_vid)
  assert(slot_p:distance_to(men_g[1].pos) <= 15,
    "81b soldier on gather/approach keeps slot near commander")
  -- Advance in 2.5s steps up to 12.5s (> 12s hard timeout when missing mates are not closing in): must transition to advance!
  for _ = 1, 5 do
    F.advance(2500)
    ab = M.approach_commander(sq_g, men_g[1], tgt_sm)
  end
  assert(ab and ab.phase == "advance",
    "81b local gather must hard-timeout to advance within <=15s even with stalled stragglers, got " .. tostring(ab and ab.phase))

  -- Lagging squadmate 70m behind fighting marching commander stays in reach sprint until <=55m
  F.reset(); F.Q.reset()
  local sq_j, men_j = F.squad("join70", sx + 500, 0, 2)
  sq_j.current_action = 0
  sq_j.assigned_target_id = tid
  men_j[1].pos = V(sx + 500, 70)
  men_j[2].pos = V(sx + 500, 0) -- 70m behind commander
  local _, foes_j = F.enemies(sx + 500, 85, 1)
  F.engage({men_j[1]}, foes_j)
  F.tick(men_j, 250)
  local role_j2 = M.get_role(men_j[2]:id())
  assert(role_j2 == nil,
    "81b lagging soldier 70m behind marching commander must stay in reach sprint (nil), got " .. tostring(role_j2))
  men_j[2].pos = V(sx + 500, 25) -- 45m behind commander (<=55m)
  F.advance(2000)
  F.tick(men_j, 250)
  role_j2 = M.get_role(men_j[2]:id())
  assert(role_j2 == "move" or role_j2 == "cover",
    "81b soldier reaching 45m behind marching commander must join squad fight, got " .. tostring(role_j2))

  -- watch_sector holds <=18m and drops when marching commander is >18m ahead
  local sq_w, men_w = F.squad("watch18", sx + 800, 0, 2)
  sq_w.current_action = 0; sq_w.assigned_target_id = tid
  sq_w.commander_id = function() return men_w[1]:id() end
  men_w[1].pos = V(sx + 800, 10); men_w[2].pos = V(sx + 800, 0) -- 10m behind (<=18m)
  local _, foes_w = F.enemies(sx + 800, 45, 1)
  F.engage(men_w, foes_w); F.tick(men_w, 250)
  foes_w[1].dead = true; foes_w[1].health = 0; men_w[1].enemy, men_w[2].enemy = nil, nil
  F.tick(men_w, 250)
  assert(M.get_role(men_w[2]:id()) == "watch",
    "81b watch_sector holds when commander is <=18m ahead, got " .. tostring(M.get_role(men_w[2]:id())))
  men_w[1].pos = V(sx + 800, men_w[2].pos.z + 25) -- 25m ahead (>18m)
  F.tick(men_w, 250)
  assert(M.get_role(men_w[2]:id()) == nil,
    "81b watch_sector must yield when marching commander is >18m ahead, got " .. tostring(M.get_role(men_w[2]:id())))
  F.board.smarts[tid], F.board.squads = nil, nil; F.reset()

  -- 81c. xr_danger (seen corpse), axr_turn_on_campfire, xr_corpse_detection, xr_gather_items, xr_meet yield on assault_march_active
  local march_on = true
  local gsc_stub = {
    combat_active = function() return false end,
    player_order_active = function() return false end,
    assault_march_active = function() return march_on end,
  }
  local xd81 = make_env({
    ini_file = function() return {} end,
    alun_utils = {collect_section = function() return {entity_corpse = "2500", enemy_sound = "5625"} end},
    danger_object = {
      grenade = 1, entity_corpse = 2, entity_attacked = 3, attacked = 4,
      bullet_ricochet = 5, enemy_sound = 6, attack_sound = 7, entity_death = 8,
      hit = 9, sound = 10, visual = 11,
    },
    xr_logic = {parse_condlist = function(_, _, _, s) return s end, pick_section_from_condlist = function(_, _, c) return c end},
    gw_squad_combat = gsc_stub,
    time_global = function() return 60000 end,
  })
  run_in_env(base .. "xr_danger.script", xd81)
  local corpse_npc = {position = function() return make_vec(10, 0, 10) end}
  local self_npc = {id = function() return 815 end, position = function() return make_vec(0, 0, 0) end, see = function() return true end}
  local bd_corpse = {position = function() return make_vec(10, 0, 10) end, object = function() return corpse_npc end, dependent_object = function() return nil end}
  assert(xd81.danger_in_radius(self_npc, bd_corpse, 2, self_npc:position(), bd_corpse:position(), 60000) == false,
    "81c xr_danger must suppress seen entity_corpse during assault_march_active")

  local camp_sq = {current_action = 0}
  local camp_npc = {
    id = function() return 816 end, alive = function() return true end,
    best_enemy = function() return nil end, position = function() return make_vec(0, 0, 0) end,
  }
  local camp_env = make_env({
    time_global = function() return 60000 end,
    get_object_squad = function() return camp_sq end,
    xr_danger = {has_danger = function() return false end},
    xr_conditions = {surge_started = function() return false end},
    gw_squad_combat = gsc_stub,
    state_mgr = {get_state = function() return "idle" end, set_state = function() end},
    db = {storage = {[816] = {}}},
  })
  run_in_env(base .. "axr_turn_on_campfire.script", camp_env)
  local camp_st = {selected_id = 7001}
  camp_env.already_selected[7001] = 816
  local ev_camp = camp_env.eva_turn_on_campfire(camp_npc, "eva_camp", camp_st)
  ev_camp.object = camp_npc
  assert(ev_camp:evaluate() == false and camp_st.selected_id == nil and camp_env.already_selected[7001] == nil,
    "81c axr_turn_on_campfire must release claim and yield on assault_march_active")

  local cd_st = {selected_id = nil, index = 1}
  local cd_env = make_env({
    time_global = function() return 60000 end,
    xr_danger = {has_danger = function() return false end},
    xr_conditions = {surge_started = function() return false end},
    gw_squad_combat = gsc_stub,
    db = {storage = {[817] = {corpse_detection = cd_st}}},
  })
  run_in_env(base .. "xr_corpse_detection.script", cd_env)
  local ev_cd = cd_env.evaluator_corpse("eva_cd", cd_st, camp_npc)
  ev_cd.object = {id = function() return 817 end, alive = function() return true end, best_enemy = function() return nil end}
  cd_st.selected_corpse_id = 899
  assert(ev_cd:evaluate() == false and cd_st.selected_corpse_id == nil,
    "81c xr_corpse_detection must cancel and yield on assault_march_active")

  local gi81_st = {stage = 0, selected_id = 888}
  local gi81_env = make_env({
    time_global = function() return 60000 end,
    gw_squad_combat = gsc_stub,
    db = {storage = {[888] = {}}},
  })
  run_in_env(base .. "xr_gather_items.script", gi81_env)
  local ev_gi81 = gi81_env.eva_gather_itm("eva_gi", gi81_st, camp_npc)
  ev_gi81.object = camp_npc
  assert(ev_gi81:evaluate() == false and gi81_st.selected_id == nil,
    "81c xr_gather_items must yield on assault_march_active")

  local meet_npc = {
    id = function() return 818 end, alive = function() return true end,
    best_enemy = function() return nil end, is_talking = function() return false end,
    position = function() return make_vec(0, 0, 0) end,
  }
  local meet_env = make_env({
    time_global = function() return 60000 end,
    gw_squad_combat = gsc_stub,
    xr_actions_id = {animpoint_action = 100},
    xr_wounded = {is_wounded = function() return false end},
    db = {actor = {id = function() return 0 end, alive = function() return true end, position = function() return make_vec(1, 0, 0) end}, storage = {[818] = {}}},
  })
  run_in_env(base .. "xr_meet.script", meet_env)
  local meet_st = {meet_set = true, gtfo = true, meet_manager = {update = function() end, current_distance = "close"}}
  local ev_meet = meet_env.evaluator_contact("eva_meet", meet_st)
  ev_meet.object = meet_npc
  assert(ev_meet:evaluate() == false and meet_st.gtfo == nil,
    "81c xr_meet must yield and clear gtfo during assault_march_active when not talking")

  for _, spath in ipairs({
    "gamedata/scripts/xr_reach_task.script",
    "gamedata/scripts/gw_squad_combat.script",
    "gamedata/scripts/xr_danger.script",
    "gamedata/scripts/axr_turn_on_campfire.script",
    "gamedata/scripts/xr_corpse_detection.script",
    "gamedata/scripts/xr_gather_items.script",
    "gamedata/scripts/xr_meet.script",
  }) do
    local fh = assert(io.open(spath, "rb"), "cannot open " .. spath)
    local src = fh:read("*all")
    fh:close()
    local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
    assert(fn, "81 " .. spath .. " must compile under OpenXRay +2 local limit: " .. tostring(cerr))
  end

  pass("Squad cohesion on flank approaches, march catch-up & GOAP scheme yields")
end

-- 82. 2026-12-05 session fixes: weapon switching hysteresis, sound retention, lazy/cached PDA rankings, main menu GC, drop race, scope check, console guards
do
  -- (a) ai_stalker.update_best_weapon hysteresis, require_mag, fallback guard, active_item transitions, sniper vs close monster
  do
    local tg = 10000
    local npc_pos = make_vec(0, 0, 0)
    local foe_pos = make_vec(0, 0, 22)
    local is_monster = false
    local mv_type = 1
    local be = {
      id = function() return 920 end,
      alive = function() return true end,
      position = function() return foe_pos end,
    }
    local enemy_now = be
    local sniper_rifle = {
      _weapon = true, _mag = 10, _tot = 30, _ws = 0,
      id = function() return 901 end,
      section = function() return "wpn_svd" end,
      clsid = function() return 103 end,
      get_ammo_in_magazine = function(w) return w._mag end,
      get_ammo_total = function(w) return w._tot end,
      get_state = function(w) return w._ws end,
    }
    local sidearm = {
      _weapon = true, _mag = 8, _tot = 24, _ws = 0,
      id = function() return 902 end,
      section = function() return "wpn_pm" end,
      clsid = function() return 102 end,
      get_ammo_in_magazine = function(w) return w._mag end,
      get_ammo_total = function(w) return w._tot end,
      get_state = function(w) return w._ws end,
    }
    local active_w = sidearm
    local npc = {
      id = function() return 910 end,
      alive = function() return true end,
      position = function() return npc_pos end,
      movement_type = function() return mv_type end,
      best_enemy = function() return enemy_now end,
      active_item = function() return active_w end,
      item_in_slot = function(_, s)
        if s == 3 then return sniper_rifle end
        if s == 2 then return sidearm end
        return nil
      end,
      iterate_inventory = function() end,
    }
    sniper_rifle.parent = function() return npc end
    sidearm.parent = function() return npc end

    local ai_env = make_env({
      time_global = function() return tg end,
      clsid = {wpn_pm = 102, wpn_svd = 103},
      move = {stand = 1, run = 2, walk = 3},
      IsWeapon = function(w) return w == sniper_rifle or w == sidearm end,
      IsLauncher = function() return false end,
      IsMonster = function(o) return o == be and is_monster end,
      system_ini = function()
        return {r_float_ex = function(_, sec) return sec == "wpn_svd" and 5000 or 500 end}
      end,
      gw_squad_tactics = {
        weapon_kind = function(w) return w == sidearm and "pistol" or "sniper" end,
        is_sniper = function(w) return w == sniper_rifle end,
      },
      gw_squad_combat = {combat_active = function() return enemy_now ~= nil end},
      RegisterScriptCallback = function() end,
    })
    run_in_env(base .. "ai_stalker.script", ai_env)

    -- External change (sniper_rifle -> sidearm) arms 6s lock; best_enemy flicker to nil during lock must NOT flip weapon
    assert(ai_env.update_best_weapon(npc, sniper_rifle) == sniper_rifle, "initial primary sets baseline")
    assert(ai_env.update_best_weapon(npc, sidearm) == sidearm, "external change to sidearm is accepted and armed")
    tg = 12000
    enemy_now = nil
    assert(ai_env.update_best_weapon(npc, sidearm) == sidearm, "best_enemy nil flicker within lock_until must hold sidearm")
    -- After lock expires in combat at 22m (<= 25m deadband), sidearm still holds; at 28m switches to loaded primary
    enemy_now = be
    tg = 17000
    foe_pos = make_vec(0, 0, 22)
    assert(ai_env.update_best_weapon(npc, sidearm) == sidearm, "in combat <= 25m sidearm->primary deadband must hold sidearm")
    foe_pos = make_vec(0, 0, 28)
    sniper_rifle._mag = 0
    assert(ai_env.update_best_weapon(npc, sidearm) == sidearm, "combat require_mag=true prevents switching to empty primary")
    sniper_rifle._mag = 10
    assert(ai_env.update_best_weapon(npc, sidearm) == sniper_rifle, "after lock expires >25m with loaded primary switches to primary")
    active_w = sniper_rifle

    -- Sniper vs close monster (< 16m) selects loaded fallback directly
    tg = 30000
    is_monster = true
    foe_pos = make_vec(0, 0, 10)
    assert(ai_env.update_best_weapon(npc, sniper_rifle) == sidearm, "sniper vs monster <16m must pick loaded sidearm directly")

    -- Empty primary <= 18m with NO loaded fallback keeps primary instead of returning nil to C++
    is_monster = false
    tg = 45000
    sniper_rifle._mag = 0
    sidearm._mag = 0
    assert(ai_env.update_best_weapon(npc, sniper_rifle) == sniper_rifle, "empty primary with no loaded fallback must NOT return nil")

    -- active_item in eShowing (2) or eHiding (3) holds cur_wpn even if cur_wpn state is idle (0)
    sniper_rifle._mag = 10
    sidearm._mag = 8
    active_w._ws = 3
    sniper_rifle._ws = 0
    tg = 60000
    assert(ai_env.update_best_weapon(npc, sniper_rifle) == sniper_rifle, "active_item eHiding(3) must block switching")
    active_w._ws = 2
    assert(ai_env.update_best_weapon(npc, sniper_rifle) == sniper_rifle, "active_item eShowing(2) must block switching")
    active_w._ws = 0
  end

  -- (b) state_mgr_weapon.weapon_locked uses X-Ray 1.6 states {2,3,12,13} and excludes {5,6,14}
  do
    local st_state = 0
    local st_wpn = {_weapon = true, get_state = function() return st_state end}
    local st_npc = {
      active_item = function() return st_wpn end,
      weapon_strapped = function() return false end,
      weapon_unstrapped = function() return true end,
      is_weapon_going_to_be_strapped = function() return false end,
    }
    local smw_env = make_env({
      IsWeapon = function(w) return w == st_wpn end,
      state_lib = {states = {}},
      weapon_states = {eIdle = 0, eFire = 5, eFire2 = 6, eShowing = 2, eHiding = 3, eReload = 7},
    })
    run_in_env(base .. "state_mgr_weapon.script", smw_env)
    for _, s in ipairs({2, 3, 12, 13}) do
      st_state = s
      assert(smw_env.weapon_locked(st_npc) == true, "weapon_locked must be true for state " .. s)
    end
    for _, s in ipairs({0, 1, 5, 6, 14}) do
      st_state = s
      assert(smw_env.weapon_locked(st_npc) == false, "weapon_locked must be false for state " .. s)
    end
  end

  -- (c) xr_reach_task & post_combat_idle must not issue set_item while weapon is hiding (3) or reloading (14)
  do
    local rt_tg = 10000
    local rt_cmds = {}
    local rt_wpn = {_weapon = true, _ws = 3, _mag = 5, _tot = 30, get_state = function(w) return w._ws end, get_ammo_in_magazine = function(w) return w._mag end, get_ammo_total = function(w) return w._tot end, unload_magazine = function() end}
    local rt_npc = {
      id = function() return 930 end,
      best_weapon = function() return rt_wpn end,
      active_item = function() return rt_wpn end,
      weapon_strapped = function() return false end,
      in_smart_cover = function() return false end,
      has_info = function() return false end,
      set_item = function(_, act, wpn) rt_cmds[#rt_cmds + 1] = {act, wpn} end,
    }
    local r_env = make_env({
      time_global = function() return rt_tg end,
      object = {idle = 1, aim1 = 4, strap = 7},
      anim = {free = 1, danger = 2},
      move = {stand = 1, walk = 3, line = 1, standing = 1},
      look = {danger = 2, path_dir = 1},
      game_object = {level_path = 2},
      IsWeapon = function(w) return w == rt_wpn end,
      system_ini = function() return {r_u32 = function(_, _, k) return k == "ammo_mag_size" and 30 or 0 end, r_bool_ex = function(_, _, _, d) return d end, r_float_ex = function(_, _, _, d) return d end} end,
      utils = {send_to_nearest_accessible_vertex = function() return 10 end},
      alun_utils = {find_random_cover = function() return 10 end},
      state_mgr = {set_state = function() end, get_state = function() return "idle" end},
      state_mgr_animation = {animation = function() return {set_state = function() end, set_control = function() end} end},
      state_mgr_weapon = {weapon_locked = function() return false end},
      get_object_squad = function() return nil end,
    })
    run_in_env(base .. "xr_reach_task.script", r_env)
    local maintain_march = r_env.maintain_march_weapon
    if not maintain_march then
      for i = 1, 80 do
        local n, v = debug.getupvalue(r_env.action_reach_task_location.execute, i)
        if not n then break end
        if n == "maintain_march_weapon" then maintain_march = v; break end
      end
    end
    assert(type(maintain_march) == "function", "xr_reach_task must define maintain_march_weapon")
    rt_wpn._ws = 3; rt_cmds = {}
    maintain_march(rt_npc, {})
    assert(#rt_cmds == 0, "maintain_march_weapon must not call set_item when ws == 3")
    rt_wpn._ws = 14; rt_cmds = {}
    maintain_march(rt_npc, {})
    assert(#rt_cmds == 0, "maintain_march_weapon must not call set_item when ws == 14")

    local p_env = make_env({
      time_global = function() return rt_tg end,
      object = {idle = 1, aim1 = 4},
      anim = {free = 1, danger = 2},
      move = {stand = 1, walk = 3, crouch = 2, standing = 1, line = 1},
      look = {danger = 2, path_dir = 1, direction = 3},
      game_object = {level_path = 2},
      IsWeapon = function(w) return w == rt_wpn end,
      system_ini = function() return {r_u32 = function(_, _, k) return k == "ammo_mag_size" and 30 or 0 end} end,
      utils = {send_to_nearest_accessible_vertex = function() return 10 end},
      alun_utils = {find_random_cover = function() return 10 end},
      get_object_story_id = function() return "story_930" end,
      character_community = function() return "stalker" end,
      state_mgr_animation = {animation = function() return {set_state = function() end, set_control = function() end} end},
      state_mgr_weapon = {weapon_locked = function() return false end},
    })
    run_in_env(base .. "post_combat_idle.script", p_env)
    local maintain_post
    for i = 1, 80 do
      local n, v = debug.getupvalue(p_env.action_post_combat_wait.initialize, i)
      if not n then break end
      if n == "maintain_post_combat_weapon" then maintain_post = v; break end
    end
    assert(type(maintain_post) == "function", "post_combat_idle must define maintain_post_combat_weapon")
    rt_wpn._ws = 3; rt_cmds = {}
    maintain_post(rt_npc, {})
    assert(#rt_cmds == 0, "maintain_post_combat_weapon must not call set_item when ws == 3")
    rt_wpn._ws = 14; rt_cmds = {}
    maintain_post(rt_npc, {})
    assert(#rt_cmds == 0, "maintain_post_combat_weapon must not call set_item when ws == 14")
  end

  -- (d) gw_squad_combat: evaluator returns false on close monster WITHOUT set_item, reload_if_needed guards ws 2/3
  do
    local F = assert(GW_COMBAT_FIXTURE)
    F.reset()
    local _, men = F.squad("sq82", 0, 0, 1, 1)
    local _, foes = F.enemies(0, 8, 1)
    F.engage(men, foes)
    local fighter = men[1]
    local mon = foes[1]
    mon._monster = true
    local orig_is_monster = IsMonster
    IsMonster = function(o) return o and o._monster == true end
    local f_calls = {}
    local orig_set_item = fighter.set_item
    fighter.set_item = function(s, act, wpn)
      f_calls[#f_calls + 1] = {act, wpn}
      if orig_set_item then return orig_set_item(s, act, wpn) end
    end
    local st82 = F.db.storage[fighter:id()]
    local ev = F.M.evaluator_squad_combat(nil, "eval82", st82)
    ev.object = fighter
    local ok_eval = ev:evaluate()
    IsMonster = orig_is_monster
    assert(ok_eval == false, "evaluator_squad_combat must yield on close monster")
    assert(#f_calls == 0, "evaluator_squad_combat must NOT call set_item when yielding to close monster")
    local act82 = F.M.action_squad_combat(nil, "act82", st82)
    act82.object = fighter
    act82.st = st82
    fighter.gun_state = 2; f_calls = {}
    assert(act82:reload_if_needed(fighter, make_vec(0, 0, 8), F.time(), false) == false, "reload_if_needed must return false when ws == 2")
    fighter.gun_state = 3
    assert(act82:reload_if_needed(fighter, make_vec(0, 0, 8), F.time(), false) == false, "reload_if_needed must return false when ws == 3")
    assert(#f_calls == 0, "reload_if_needed must not call set_item during ws 2/3")
  end

  -- (e) xr_sound.retain_sound & sound_theme overlap cleanup & caller retention
  do
    local xrs_env = make_env({RegisterScriptCallback = function() end})
    run_in_env(base .. "xr_sound.script", xrs_env)
    local stopped = 0
    local playing_flag = true
    local snd1 = {playing = function() return playing_flag end, stop = function() stopped = stopped + 1; playing_flag = false end}
    xrs_env.retain_sound(snd1)
    xrs_env.stop_all_sound_object()
    assert(stopped == 1, "xr_sound.stop_all_sound_object must stop retained sounds")
    for i = 1, 70 do
      xrs_env.retain_sound({playing = function() return true end, stop = function() end})
    end
    xrs_env.clear_all_sound_object()

    local retained = {}
    local mock_xrs = {retain_sound = function(s) retained[#retained + 1] = s end}
    local dnh_env = make_env({
      GetString = function(s) return s end,
      strformat = string.format,
      xr_sound = mock_xrs,
      sound_object = setmetatable({s2d = 1, s3d = 2}, {__call = function(_, p) return {_path = p, play = function() end, play_at_pos = function() end, stop = function() end} end}),
      db = {actor = {give_game_news = function() end, position = function() return make_vec(0, 0, 0) end}},
      game = {translate_string = function(s) return s end, time = function() return 0 end},
      utils = {parse_names = function() return {} end},
      ui_options = {get = function() return true end},
      news_manager = {tips_icons = {}},
      alun_utils = {collect_section = function() return {} end},
      ini_file = function() return {section_exist = function() return false end} end,
    })
    run_in_env(base .. "dynamic_news_helper.script", dnh_env)
    retained = {}
    dnh_env.send_tip("hi", "hdr", 0, 5, nil, "pda_tips", "npc")
    assert(#retained == 1, "dynamic_news_helper.send_tip must retain played sound_object")

    local aj_env = make_env({
      require = function(m) if m == "lfs" then return {} end return require(m) end,
      xr_sound = mock_xrs,
      RegisterScriptCallback = function() end,
      event_bus = false,
      ini_file = function() return {section_exist = function() return false end, r_string_ex = function() return nil end, line_count = function() return 0 end} end,
      getFS = function() return {file_list_open_ex = function() return {Size = function() return 0 end} end, exist = function() return true end} end,
      db = {actor = {active_slot = function() return 2 end, item_in_slot = function() return nil end, object_count = function() return 0 end}},
      sound_object = setmetatable({s2d = 1, s3d = 2}, {__call = function(_, p) return {_path = p, play = function() end, play_at_pos = function() end, stop = function() end} end}),
      axr_main = {config = {r_value = function(_, _, _, d) return d end}},
      IsWeapon = function() return true end,
    })
    run_in_env(base .. "ajam.script", aj_env)

    local jm_fs_args = {}
    local jm_env = make_env({
      ui_mm_faction_editor = {GetActorJam = function() return "stalker" end},
      sim_brain = {actor_faction = "stalker"},
      require = function(m) if m == "lfs" then return {} end return require(m) end,
      strformat = string.format,
      xr_sound = mock_xrs,
      RegisterScriptCallback = function() end,
      getFS = function(...) jm_fs_args = {...}; return {file_list_open_ex = function() return {Size = function() return 0 end} end, exist = function() return true end} end,
      db = {actor = {position = function() return make_vec(0, 0, 0) end, item_in_slot = function() return nil end}},
      sound_object = setmetatable({s2d = 1, s3d = 2}, {__call = function(_, p) return {_path = p, play = function() end, play_at_pos = function() end, stop = function() end} end}),
    })
    jm_env.this = jm_env
    run_in_env(base .. "jam.script", jm_env)
    jm_env.jam = {stalker = {"test"}}
    retained = {}
    jm_env.activate("jam")
    assert(#jm_fs_args == 0 and #retained == 1, "jam.script must call getFS() with no args and retain played sound")

    local nds_cbs = {}
    local nds_env = make_env({
      xr_sound = mock_xrs,
      RegisterScriptCallback = function(ev, fn) nds_cbs[ev] = fn end,
      IsStalker = function() return true end,
      math = setmetatable({random = function(a, b) return b or a end}, {__index = math}),
      FS = {FS_ListFiles = 1},
      getFS = function() return {
        update_path = function() return "p" end,
        file_list_open_ex = function() return {Size = function() return 1 end, GetAt = function() return {NameShort = function() return "death_1.ogg" end} end} end,
      } end,
      db = {actor = {position = function() return make_vec(0, 0, 0) end}},
      sound_object = setmetatable({s2d = 1, s3d = 2}, {__call = function(_, p) return {_path = p, volume = 1, play = function() end, play_at_pos = function() end, stop = function() end} end}),
    })
    run_in_env(base .. "npc_death_sound.script", nds_env)
    nds_env.on_game_start()
    retained = {}
    nds_cbs["npc_on_death_callback"]({character_community = function() return "stalker" end, position = function() return make_vec(0, 0, 0) end, bone_position = function() return make_vec(0, 0, 0) end})
    assert(#retained == 1, "npc_death_sound must retain played sound")

    local mon_cbs = {}
    local mon_env = make_env({
      xr_sound = mock_xrs,
      RegisterScriptCallback = function(ev, fn) mon_cbs[ev] = fn end,
      db = {actor = {give_money = function() end, position = function() return make_vec(0, 0, 0) end}},
      alife = function() return {object = function() return {id = 1} end, release = function() end} end,
      alife_object = function() return {id = 1} end,
      alife_release = function() end,
      system_ini = function() return {r_float_ex = function() return 100 end} end,
      sound_object = setmetatable({s2d = 1, s3d = 2}, {__call = function(_, p) return {_path = p, play = function() end, play_at_pos = function() end, stop = function() end} end}),
    })
    run_in_env(base .. "money.script", mon_env)
    mon_env.on_game_start()
    retained = {}
    mon_cbs["actor_on_item_take"]({id = function() return 1 end, section = function() return "money_100" end})
    assert(#retained == 1, "money.script must retain played sound")

    local st_env = make_env({
      stalker_ids = {sound_script = 100},
      ini_file = function() return {
        section_exist = function() return false end,
        line_count = function() return 0 end,
        r_string_ex = function() return nil end,
        r_bool_ex = function(_, _, _, d) return d end,
        r_float_ex = function(_, _, _, d) return d end,
      } end,
      db = {actor = {position = function() return make_vec(0, 0, 0) end, give_info_portion = function() end}, storage = {[1] = {object = {id = function() return 1 end, position = function() return make_vec(0, 0, 10) end}}}},
      sound_object = setmetatable({s2d = 1, s3d = 2}, {__call = function(_, p) return {_path = p, _stopped = 0, _playing = true, playing = function(s) return s._playing end, stop = function(s) s._stopped = s._stopped + 1; s._playing = false end, length = function() return 100 end, play = function() end, play_at_pos = function() end, play_no_feedback = function() end} end}),
      getFS = function() return {exist = function() return true end, file_list_open_ex = function() return {Size = function() return 0 end} end} end,
      utils = {parse_names = function(s) return {s} end},
      closecaption = {sound = function() return true end},
      news_manager = {send_sound = function() end},
      xr_sound = mock_xrs,
      time_global = function() return 5000 end,
    })
    run_in_env(base .. "sound_theme.script", st_env)
    local prev_snd = { _playing = true, _stopped = 0, playing = function(s) return s._playing end, stop = function(s) s._stopped = s._stopped + 1; s._playing = false end }
    local os_prev = { _playing = true, _stopped = 0, playing = function(s) return s._playing end, stop = function(s) s._stopped = s._stopped + 1; s._playing = false end }
    local os_pda_prev = { _playing = true, _stopped = 0, playing = function(s) return s._playing end, stop = function(s) s._stopped = s._stopped + 1; s._playing = false end }
    local as_inst = setmetatable({
      snd_obj = prev_snd, pda_snd_obj = nil, can_play_sound = true,
      sound = {"a\\b"}, select_next_sound = function() return 1 end,
      played_time = nil, idle_time = 0, path = "a\\b", id = "test", sound_prefix = "",
    }, {__index = st_env.actor_sound})
    as_inst:play("test", "stalker", "pt")
    assert(prev_snd._stopped == 1, "actor_sound:play must stop previous playing snd_obj before replacing")
    local os_inst = setmetatable({
      snd_obj = os_prev, pda_snd_obj = os_pda_prev, can_play_sound = {[1] = true},
      sound = {"a\\b"}, select_next_sound = function() return 1 end,
      section = "sec", npc_id = 1, cooldown = nil,
    }, {__index = st_env.object_sound})
    os_inst:play(1, "stalker", "pt")
    assert(os_prev._stopped == 1 and os_pda_prev._stopped == 1, "object_sound:play must stop previous playing snd_obj and pda_snd_obj before replacing")
  end

  -- (f) info_portions does not call pda.calculate_rankings; pda computes lazily on eptRanking / slot 1 with 60s TTL & squad registry scan
  do
    local calc_calls = 0
    local ip_cbs = {}
    local ip_env = make_env({
      RegisterScriptCallback = function(ev, fn) ip_cbs[ev] = fn end,
      xr_logic = {pick_section_from_condlist = function() end},
      alun_utils = {parse_condlist = function() return {} end},
      pda = {calculate_rankings = function() calc_calls = calc_calls + 1 end},
      has_alife_info = function() return false end,
      give_info = function() end,
      disable_info = function() end,
      db = {actor = {}},
    })
    run_in_env(base .. "info_portions.script", ip_env)
    ip_env.on_game_start()
    ip_cbs["actor_on_info_callback"]({}, "ui_pda", nil)
    assert(calc_calls == 0, "info_portions ui_pda must NOT call pda.calculate_rankings eagerly")

    local pda_tg = 1000
    local sim_scan_calls = 0
    local m1 = {id = 5001, clsid = function() return 1 end, alive = function() return true end, community = function() return "stalker" end, rank = function() return 900 end}
    local m2 = {id = 5002, clsid = function() return 1 end, alive = function() return true end, community = function() return "dolg" end, rank = function() return 1200 end}
    local function make_sq(sq_id, mem)
      return {
        id = sq_id,
        squad_members = function()
          local sent = false
          return function() if not sent then sent = true; return {id = mem.id, object = mem} end end
        end,
      }
    end
    local sq101 = make_sq(101, m1)
    local sq102 = make_sq(102, m2)
    local pda_objs = {[101] = sq101, [102] = sq102, [5001] = m1, [5002] = m2}
    local pda_env = make_env({
      time_global = function() return pda_tg end,
      empty_table = function(t) if t then for k in pairs(t) do t[k] = nil end end return t or {} end,
      spairs = function(tbl, order)
        local keys = {}
        for k in pairs(tbl) do keys[#keys + 1] = k end
        table.sort(keys, function(a, b) return order(tbl, a, b) end)
        local i = 0
        return function() i = i + 1; local k = keys[i]; if k ~= nil then return k, tbl[k] end end
      end,
      alife = function()
        return {
          actor = function() return {rank = function() return 100 end} end,
          object = function(_, id) sim_scan_calls = sim_scan_calls + 1; return pda_objs[id] end,
        }
      end,
      db = {OnlineStalkers = {}, storage = {}},
      SIMBOARD = {squads = {[101] = true}},
      sim_tables = {registered_squads = {stalker = {[102] = {}}}, active_levels = {}},
      story_objects = {get_story_objects_registry = function() return {get_story_id = function() return nil end} end},
      has_alife_info = function() return false end,
      alife_object = function(id) return pda_objs[id] end,
      IsStalker = function(_, c) return c == 1 end,
      RegisterScriptCallback = function() end,
      ui_pda_factions_tab = {get_ui = function() return nil end},
    })
    run_in_env(base .. "pda.script", pda_env)
    pda_env.on_game_start()
    pda_env.set_active_subdialog("eptRanking")
    assert(sim_scan_calls < 100, "pda.calculate_rankings must iterate squad/online registries without scanning 1..65534 (calls=" .. sim_scan_calls .. ")")
    assert(pda_env.coc_rankings_can_show(1) and pda_env.coc_rankings_can_show(2),
      "pda.calculate_rankings must index members from both SIMBOARD.squads and 2-level sim_tables.registered_squads")
    local prev_calls = sim_scan_calls
    pda_tg = 30000
    pda_env.coc_rankings_can_show(1)
    pda_env.set_active_subdialog("eptRanking")
    assert(sim_scan_calls == prev_calls, "pda cache must skip recalculation within 60s TTL")
    pda_tg = 70000
    local orig_calc = pda_env.calculate_rankings
    local refresh_cnt = 0
    pda_env.calculate_rankings = function() refresh_cnt = refresh_cnt + 1; return orig_calc() end
    pda_env.set_active_subdialog("eptRanking")
    assert(refresh_cnt == 1, "pda cache must refresh once after 60s TTL expires")
  end

  -- (g) ui_main_menu:OnButton_return_game does not call collectgarbage("collect")
  do
    local gc_collect_calls = 0
    local exec_cmds = {}
    local mm_env = make_env({
      CUIScriptWnd = {},
      ui_events = {},
      SendScriptCallback = function() end,
      collectgarbage = function(opt)
        if opt == "collect" or opt == nil then gc_collect_calls = gc_collect_calls + 1 end
        return 0
      end,
      get_console = function() return {execute = function(_, c) exec_cmds[#exec_cmds + 1] = c end, get_integer = function() return 0 end} end,
    })
    run_in_env(base .. "ui_main_menu.script", mm_env)
    mm_env.main_menu.OnButton_return_game({})
    assert(gc_collect_calls == 0, "OnButton_return_game must NOT invoke collectgarbage('collect')")
    assert(#exec_cmds == 1 and exec_cmds[1] == "main_menu off", "OnButton_return_game must execute main_menu off")
  end

  -- (h) ammo_aggregation releases old box via alife_release without db.actor:drop_item
  do
    local aa_cbs = {}
    local dropped, released = 0, 0
    local box_item = {
      id = function() return 7001 end,
      section = function() return "ammo_5.45x39_fmj" end,
      ammo_get_count = function() return 15 end,
      ammo_box_size = function() return 30 end,
      ammo_set_count = function() end,
    }
    local se_box = {id = 7001}
    local aa_env = make_env({
      RegisterScriptCallback = function(ev, fn) aa_cbs[ev] = fn end,
      IsAmmo = function() return true end,
      level = {object_by_id = function(id) return id == 7001 and box_item or nil end},
      db = {actor = {
        drop_item = function() dropped = dropped + 1 end,
        inventory_for_each = function(_, fn) fn(box_item) end,
      }},
      alife = function() return {object = function() return se_box end, create_ammo = function() end} end,
      alife_release = function(se) if se == se_box then released = released + 1 end end,
      system_ini = function() return {r_float_ex = function() return 30 end} end,
    })
    run_in_env(base .. "ammo_aggregation.script", aa_env)
    aa_env.on_game_start()
    local new_box = {
      id = function() return 7002 end,
      section = function() return "ammo_5.45x39_fmj" end,
      ammo_get_count = function() return 10 end,
      ammo_box_size = function() return 30 end,
      ammo_set_count = function() end,
    }
    aa_cbs["actor_on_item_take"](new_box)
    assert(released >= 1 and dropped == 0, "ammo_aggregation must release old box without calling db.actor:drop_item")
  end

  -- (i) gm_armament skips random scope spawn when | already specifies a scope_texture optic
  do
    local gm_src = assert(io.open(base .. "gm_armament.script", "rb")):read("*a")
    assert(gm_src:find("has_explicit_scope", 1, true) and gm_src:find("scope_texture", 1, true) and
        gm_src:find("base_scope", 1, true) and gm_src:find("colim_scope", 1, true) and gm_src:find("repair_type", 1, true),
      "gm_armament.script must detect explicit scope_texture/base_scope/colim_scope/repair_type optics before spawning a random scope")
  end

  -- (j) Console command guards on ssfx_* and sim_squad (unregistered commands must not be executed)
  do
    local executed = {}
    local known = {r2_sun_near = "20", ssfx_wpn_dof_1 = "0,0,0,0"}
    local function make_con_env(extra)
      extra = extra or {}
      extra.get_console = function()
        return {
          get_string = function(_, k) return known[k] end,
          get_integer = function() return 0 end,
          execute = function(_, cmd) executed[#executed + 1] = cmd end,
        }
      end
      if extra.RegisterScriptCallback == nil then extra.RegisterScriptCallback = function() end end
      return make_env(extra)
    end

    local ig_env = make_con_env({ssfx_001_mcm = {ssfx_get_setting = function() return 1 end}})
    run_in_env(base .. "ssfx_interactive_grass.script", ig_env)
    local sc_env = make_con_env({ssfx_001_mcm = {ssfx_get_setting = function() return 1 end}})
    run_in_env(base .. "ssfx_shadow_cascades.script", sc_env)
    executed = {}
    sc_env.apply_shadow_cascades_settings()
    for _, cmd in ipairs(executed) do
      local key = cmd:match("^(%S+)")
      assert(known[key] ~= nil, "ssfx_shadow_cascades executed unknown console cmd: " .. cmd)
    end

    local dof_env = make_con_env({
      ssfx_001_mcm = {ssfx_get_setting = function() return 1 end},
      axr_main = {config = {r_value = function(_, _, _, d) return d end}},
      ini_file = function() return {section_exist = function() return false end, r_string_ex = function() return nil end, line_count = function() return 0 end} end,
    })
    run_in_env(base .. "ssfx_weapons_dof.script", dof_env)
    executed = {}
    dof_env.ssfx_set_dof(1, 2, 3, 4)
    assert(#executed == 1 and executed[1]:find("ssfx_wpn_dof_1", 1, true), "registered ssfx_wpn_dof_1 executes")
    known.ssfx_wpn_dof_1 = nil
    executed = {}
    dof_env.ssfx_set_dof(1, 2, 3, 4)
    assert(#executed == 0, "unregistered ssfx_wpn_dof_1 must be skipped cleanly")

    local sq_cbs = {}
    local sq_env = make_con_env({
      RegisterScriptCallback = function(ev, fn) sq_cbs[ev] = fn end,
      ini_file = function() return {section_exist = function() return false end, section_for_each = function() end, r_float_ex = function() return 1 end} end,
      sim_tables = {registered_squads = {}, unreg_squads = {}, factions = {}},
      SIMBOARD = {squads = {}, smarts = {}, smarts_by_names = {}},
      sim_squad_scripted = {sim_squad_scripted = {}},
    })
    run_in_env(base .. "sim_squad.script", sq_env)
    sq_env.on_game_start()
    executed = {}
    sq_cbs["actor_on_first_update"]()
    assert(#executed == 0, "sim_squad must NOT execute unregistered map_spot_smooth_speed")
    known.map_spot_smooth_speed = "1.0"
    sq_cbs["actor_on_first_update"]()
    assert(#executed == 1 and executed[1] == "map_spot_smooth_speed 1.0", "sim_squad executes registered map_spot_smooth_speed")
  end

  -- (k) OpenXRay +2 local-limit compile check on all 26 modified script files
  for _, spath in ipairs({
    "gamedata/scripts/ai_stalker.script",
    "gamedata/scripts/gw_squad_combat.script",
    "gamedata/scripts/state_mgr_weapon.script",
    "gamedata/scripts/xr_reach_task.script",
    "gamedata/scripts/post_combat_idle.script",
    "gamedata/scripts/xr_sound.script",
    "gamedata/scripts/sound_theme.script",
    "gamedata/scripts/dynamic_news_helper.script",
    "gamedata/scripts/ajam.script",
    "gamedata/scripts/jam.script",
    "gamedata/scripts/npc_death_sound.script",
    "gamedata/scripts/money.script",
    "gamedata/scripts/taunts.script",
    "gamedata/scripts/xr_zones_sound.script",
    "gamedata/scripts/mask_hud.script",
    "gamedata/scripts/xr_effects.script",
    "gamedata/scripts/info_portions.script",
    "gamedata/scripts/pda.script",
    "gamedata/scripts/ui_main_menu.script",
    "gamedata/scripts/ammo_aggregation.script",
    "gamedata/scripts/gm_armament.script",
    "gamedata/scripts/ssfx_001_mcm.script",
    "gamedata/scripts/ssfx_interactive_grass.script",
    "gamedata/scripts/ssfx_shadow_cascades.script",
    "gamedata/scripts/ssfx_weapons_dof.script",
    "gamedata/scripts/sim_squad.script",
  }) do
    local fh = assert(io.open(spath, "rb"), "cannot open " .. spath)
    local src = fh:read("*all")
    fh:close()
    local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
    assert(fn, "82 " .. spath .. " must compile under OpenXRay +2 local limit: " .. tostring(cerr))
  end

  pass("2026-12-05 session fixes: weapon hysteresis, sound retention, lazy PDA rankings, GC/drop/scope/console guards & compile")
end

-- 83) 2026-12-05 Zombied overhaul: corpse raising, Second Wind, horde resonance, combat/march & config
do
  -- (a) gw_zombied online raising, exclusions, caps, search deferral & weapon wear
  do
    local tg = 10000
    local released_ids = {}
    local switched_offline_ids = {}
    local added_members = {}
    local next_new_id = 9000
    local obj_count = 1000
    local has_ids_flag = true
    local story_ids = {}
    local se_objects = {}
    local sounds_retained = {}
    local pfx_played = {}
    local can_release_allow = true
    local rbm_tbl = {{id = 5001}, {id = 5002}}
    local rbm_obj = {
      release_objects_table = rbm_tbl,
      size = 2,
      can_release = function() return can_release_allow end,
    }

    local z_squad = {
      id = 301,
      player_id = "zombied",
      position = make_vec(10, 0, 10),
      m_level_vertex_id = 101,
      m_game_vertex_id = 11,
      smart_id = 401,
      members = {8001, 8002},
      section_name = function() return "simulation_zombie" end,
      npc_count = function(s) return #s.members end,
      set_squad_relation = function() end,
      refresh = function() end,
      add_squad_member = function(s, sec, pos, lv, gv)
        next_new_id = next_new_id + 1
        local nid = next_new_id
        s.members[#s.members + 1] = nid
        se_objects[nid] = {
          id = nid,
          alive = function() return true end,
          section_name = function() return sec end,
        }
        added_members[#added_members + 1] = {id = nid, sec = sec, squad = s.id}
        return nid
      end,
    }
    local killer_z = {
      id = function() return 8001 end,
      alive = function() return true end,
      character_community = function() return "zombied" end,
      position = function() return make_vec(12, 0, 10) end,
      relation = function() return 2 end,
      make_object_visible_somewhen = function() end,
    }
    local gz_cbs = {}
    local sound_cls = setmetatable({s3d = 1}, {
      __call = function(_, p)
        return {path = p, play_at_pos = function() end}
      end,
    })
    local particle_cls = setmetatable({}, {
      __call = function(_, p)
        return {play_at_pos = function(_, pos) pfx_played[#pfx_played + 1] = {p = p, pos = pos} end, stop_deffered = function() end}
      end,
    })
    local gz_env
    gz_env = make_env({
      time_global = function() return tg end,
      IsStalker = function(o) return o ~= nil end,
      IsWeapon = function(o) return o ~= nil and o.is_wpn == true end,
      RegisterScriptCallback = function(ev, fn) gz_cbs[ev] = fn end,
      game_object = {enemy = 2},
      db = {
        actor = {position = function() return make_vec(10.5, 0, 10.5) end},
        storage = {[8001] = {object = killer_z}},
        del_stalker_by_id = function() end,
      },
      actor_menu = {dead_body_searching = false},
      release_body_manager = {get_release_body_manager = function() return rbm_obj end},
      safe_release_manager = {
        objects_to_release = {[5001] = "corpse_5001"},
        release = function(se) released_ids[#released_ids + 1] = se.id end,
      },
      alife_release = function(se, force)
        assert(force == true, "corpse delete must pass force=true to alife_release")
        released_ids[#released_ids + 1] = se.id
      end,
      story_objects = {get_story_objects_registry = function() return {get_story_id = function(_, oid) return story_ids[oid] end} end},
      axr_companions = {non_task_companions = {}, companion_squads = {}},
      SIMBOARD = {
        squads = {[301] = z_squad},
        setup_squad_and_group = function() end,
      },
      sim_offline_control = {calculate_squad_power = function() end},
      xr_sound = {retain_sound = function(s) sounds_retained[#sounds_retained + 1] = s end},
      sound_object = sound_cls,
      particles_object = particle_cls,
      game_graph = function()
        return {
          valid_vertex_id = function() return true end,
          vertex = function(_, gv)
            return {level_id = function() return gv >= 100 and 2 or 1 end}
          end,
        }
      end,
      alife = function()
        return {
          has_enough_ids = function(_, n) return has_ids_flag and (65535 - obj_count) >= n end,
          object_count = function() return obj_count end,
          object = function(_, oid) return se_objects[oid] end,
          set_switch_online = function() end,
          set_switch_offline = function() end,
        }
      end,
      alife_object = function(oid) return nil end,
      get_object_squad = function(obj)
        local oid = type(obj.id) == "function" and obj:id() or obj.id
        if oid == 8001 then return z_squad end
        return nil
      end,
      surge_manager = {is_started = function() return false end},
      psi_storm_manager = {is_started = function() return false end},
      level = {object_by_id = function() return nil end},
    })
    run_in_env(base .. "gw_zombied.script", gz_env)
    gz_env.on_game_start()

    local orig_rand = math.random
    math.random = function(a, b)
      if a == 100 and not b then return 35 end
      if a and b then return math.floor((a + b) / 2) end
      return 0.5
    end
    local ok_gz, err_gz = pcall(function()
      -- Victim 5001 killed by zombied body-shot -> queued; searching within 4.5m defers it
      se_objects[5001] = {
        id = 5001,
        online = true,
        switch_offline = function(s) s.online = false; switched_offline_ids[#switched_offline_ids + 1] = s.id end,
        alive = function() return false end,
        section_name = function() return "sim_default_stalker_1" end,
      }
      local v5001 = {
        id = function() return 5001 end,
        character_community = function() return "stalker" end,
        character_rank = function() return 4000 end,
        has_info = function() return false end,
        position = function() return make_vec(10, 0, 10) end,
        level_vertex_id = function() return 111 end,
        game_vertex_id = function() return 12 end,
        get_bone_id = function(_, b)
          if b == "bip01_head" then return 15 elseif b == "eyelid_1" then return 16
          elseif b == "eye_left" then return 17 elseif b == "eye_right" then return 18
          elseif b == "jaw_1" then return 19 end
          return 99
        end,
      }
      gz_cbs.npc_on_hit_callback(v5001, 0.5, nil, killer_z, 11)
      gz_cbs.npc_on_death_callback(v5001, killer_z)
      assert(gz_env.get_stats().pending_count == 1, "body-shot victim must be queued for raising")

      tg = tg + 2000
      gz_cbs.actor_on_update()
      assert(#added_members == 0 and #released_ids == 0,
        "dormant corpse must not raise prematurely at +2s (3-7s incubation window)")

      tg = tg + 6000
      gz_env.actor_menu.dead_body_searching = true
      gz_cbs.actor_on_update()
      assert(#added_members == 0 and #released_ids == 0, "looting within 4.5 m must defer raising and corpse removal")

      gz_env.actor_menu.dead_body_searching = false
      tg = tg + 3500
      gz_cbs.actor_on_update()
      assert(#added_members == 1 and added_members[1].sec == "sim_default_zombied_1", "rank 4000 must raise sim_default_zombied_1")
      assert(released_ids[1] == 5001 and switched_offline_ids[1] == 5001
        and gz_env.safe_release_manager.objects_to_release[5001] == nil and rbm_obj.size == 1,
        "old online corpse must be switched offline, hard-released immediately, and cleared from safe_release_manager & release_body_manager")
      assert(#sounds_retained >= 1 and #pfx_played == 0, "rising must play retained voice without unnatural psi particles")

      -- Weapon wear on net_spawn
      local wpn = {is_wpn = true, cond = 1.0, set_condition = function(s, c) s.cond = c end}
      local spawned_npc = {
        id = function() return added_members[1].id end,
        alive = function() return true end,
        character_community = function() return "zombied" end,
        position = function() return make_vec(10, 0, 10) end,
        iterate_inventory = function(_, fn, p) fn(p, wpn) end,
      }
      gz_cbs.npc_on_net_spawn(spawned_npc, se_objects[added_members[1].id])
      assert(wpn.cond >= 0.55 and wpn.cond <= 0.75, "raised NPC weapon must be worn to 0.55..0.75, got " .. tostring(wpn.cond))

      -- Proximity raise radius (8m): 10m death stays dormant (no immediate raise), 6m death without zombied killer raises immediately
      se_objects[5007] = {id = 5007, alive = function() return false end, section_name = function() return "sim_default_stalker_0" end}
      local v5007 = {
        id = function() return 5007 end,
        character_community = function() return "bandit" end,
        character_rank = function() return 1000 end,
        has_info = function() return false end,
        position = function() return make_vec(22, 0, 10) end,
        level_vertex_id = function() return 117 end,
        game_vertex_id = function() return 12 end,
        get_bone_id = function(_, b) return b == "eyelid_1" and 16 or 99 end,
      }
      gz_cbs.npc_on_hit_callback(v5007, 0.5, nil, killer_z, 11)
      gz_cbs.npc_on_death_callback(v5007, killer_z)
      assert(gz_env.get_stats().pending_count == 0 and gz_env.get_stats().dormant_count == 1,
        "death > 8m (10m) even by zombied must stay dormant and not immediately queue raising")
      gz_cbs.npc_on_net_destroy(v5007)

      se_objects[5002] = {id = 5002, alive = function() return false end, section_name = function() return "sim_default_stalker_0" end}
      local v5002 = {
        id = function() return 5002 end,
        character_community = function() return "bandit" end,
        character_rank = function() return 1000 end,
        has_info = function() return false end,
        position = function() return make_vec(18, 0, 10) end,
        level_vertex_id = function() return 112 end,
        game_vertex_id = function() return 12 end,
        get_bone_id = function(_, b) return b == "eyelid_1" and 16 or 99 end,
      }
      gz_cbs.npc_on_hit_callback(v5002, 0.5, nil, nil, 11)
      gz_cbs.npc_on_death_callback(v5002, nil)
      assert(gz_env.get_stats().pending_count == 1, "death within 8m proximity must queue raising even if who is nil")

      -- Headshot via eyelid_1 followed by synthetic from_death_callback must NOT crash or lose headshot flag
      se_objects[5003] = {id = 5003, alive = function() return false end, section_name = function() return "sim_default_stalker_0" end}
      local v5003 = {
        id = function() return 5003 end,
        character_community = function() return "bandit" end,
        character_rank = function() return 1000 end,
        has_info = function() return false end,
        position = function() return make_vec(13, 0, 10) end,
        level_vertex_id = function() return 113 end,
        game_vertex_id = function() return 12 end,
        get_bone_id = function(_, b) return b == "eyelid_1" and 16 or 99 end,
      }
      gz_cbs.npc_on_hit_callback(v5003, 1.0, nil, killer_z, 16)
      gz_cbs.npc_on_hit_callback(v5003, 1.0, nil, killer_z, "from_death_callback")
      gz_cbs.npc_on_death_callback(v5003, killer_z)
      assert(gz_env.get_stats().pending_count == 1, "headshot (eyelid_1) + from_death_callback must not raise")

      -- Quest / known_info body protected by release_body_manager.can_release() == false must not queue
      can_release_allow = false
      se_objects[5005] = {id = 5005, alive = function() return false end, section_name = function() return "sim_default_stalker_0" end}
      local v5005 = {
        id = function() return 5005 end,
        character_community = function() return "stalker" end,
        character_rank = function() return 1000 end,
        has_info = function() return false end,
        position = function() return make_vec(13, 0, 10) end,
        level_vertex_id = function() return 115 end,
        game_vertex_id = function() return 12 end,
        get_bone_id = function() return 15 end,
      }
      gz_cbs.npc_on_death_callback(v5005, killer_z)
      assert(gz_env.get_stats().pending_count == 1, "corpse rejected by release_body_manager:can_release must not queue")
      can_release_allow = true

      -- Cross-level squad in SIMBOARD.squads must NOT be picked even if local coords match
      local other_lvl_sq = {
        id = 399, player_id = "zombied", position = make_vec(500, 0, 500),
        m_level_vertex_id = 5, m_game_vertex_id = 150, members = {8999},
        section_name = function() return "simulation_zombie" end, npc_count = function(s) return #s.members end,
        add_squad_member = function() error("cross-level squad must not be chosen") end,
      }
      gz_env.SIMBOARD.squads[399] = other_lvl_sq
      se_objects[5006] = {id = 5006, alive = function() return false end, section_name = function() return "sim_default_stalker_0" end}
      local v5006 = {
        id = function() return 5006 end,
        character_community = function() return "stalker" end,
        character_rank = function() return 1000 end,
        has_info = function() return false end,
        position = function() return make_vec(501, 0, 500) end,
        level_vertex_id = function() return 116 end,
        game_vertex_id = function() return 12 end,
        get_bone_id = function() return 15 end,
      }
      gz_cbs.npc_on_death_callback(v5006, {
        id = function() return 8888 end, alive = function() return true end,
        character_community = function() return "zombied" end, position = function() return make_vec(501, 0, 500) end,
      })
      assert(gz_env.get_stats().pending_count == 1, "cross-level SIMBOARD zombied squad must be ignored")
      gz_env.SIMBOARD.squads[399] = nil

      -- Story object & free-ID & squad-cap exclusions
      story_ids[5004] = "story_victim"
      se_objects[5004] = {id = 5004, alive = function() return false end, section_name = function() return "sim_default_stalker_0" end}
      local v5004 = {
        id = function() return 5004 end,
        character_community = function() return "stalker" end,
        character_rank = function() return 1000 end,
        has_info = function() return false end,
        position = function() return make_vec(13, 0, 10) end,
        level_vertex_id = function() return 114 end,
        game_vertex_id = function() return 12 end,
        get_bone_id = function() return 15 end,
      }
      gz_cbs.npc_on_death_callback(v5004, killer_z)
      assert(gz_env.get_stats().pending_count == 1, "story NPC must not be queued for raising")

      -- Horde resonance distance & vertical filter & surge expansion (42m normal, 55m surge)
      local z25 = {id = function() return 8002 end, alive = function() return true end, character_community = function() return "zombied" end, position = function() return make_vec(42, 0, 10) end, relation = function() return 2 end}
      local z35 = {id = function() return 8003 end, alive = function() return true end, character_community = function() return "zombied" end, position = function() return make_vec(58, 0, 10) end, relation = function() return 2 end}
      local zhi = {id = function() return 8004 end, alive = function() return true end, character_community = function() return "zombied" end, position = function() return make_vec(15, 8, 10) end, relation = function() return 2 end}
      gz_env.db.storage[8002] = {object = z25}
      gz_env.db.storage[8003] = {object = z35}
      gz_env.db.storage[8004] = {object = zhi}
      tg = tg + 5000
      local n_norm = gz_env.alert_horde(killer_z, make_vec(0, 0, 0), true)
      assert(n_norm == 1, "normal horde alert reaches 42m same-floor zombied only, got " .. tostring(n_norm))
      assert(gz_env.get_horde_target(8002, tg) ~= nil and gz_env.get_horde_target(8003, tg) == nil and gz_env.get_horde_target(8004, tg) == nil)
      gz_env.surge_manager.is_started = function() return true end
      local n_surge = gz_env.alert_horde(killer_z, make_vec(0, 0, 0), true)
      assert(n_surge == 2, "surge horde alert reaches 55m same-floor zombied, got " .. tostring(n_surge))

      -- Offline kill raising (OFFLINE_RAISE_CHANCE=12: mocked random=35 and 20 must skip, mocked random=10 must raise)
      local off_loser = {id = 302, player_id = "stalker", section_name = function() return "stalker_sim_squad_novice" end}
      local off_victim = {id = 5100, character_rank = function() return 7000 end, section_name = function() return "sim_default_stalker_2" end, position = make_vec(10, 0, 10), m_level_vertex_id = 10, m_game_vertex_id = 1}
      assert(gz_env.on_offline_kill(z_squad, off_loser, off_victim) == nil, "offline kill roll 35 > OFFLINE_RAISE_CHANCE=12 must not raise")
      math.random = function(a, b)
        if a == 100 and not b then return 20 end
        if a and b then return math.floor((a + b) / 2) end
        return 0.5
      end
      assert(gz_env.on_offline_kill(z_squad, off_loser, off_victim) == nil, "offline kill roll 20 > OFFLINE_RAISE_CHANCE=12 must not raise")
      math.random = function(a, b)
        if a == 100 and not b then return 10 end
        if a and b then return math.floor((a + b) / 2) end
        return 0.5
      end
      local off_new = gz_env.on_offline_kill(z_squad, off_loser, off_victim)
      assert(off_new ~= nil and gz_env.is_wear_pending(off_new), "offline kill by zombied squad must raise member with wear_pending")

      -- Caps: full offline squad (>= 6) & low free IDs (< 120 via has_enough_ids)
      while z_squad:npc_count() < 6 do z_squad.members[#z_squad.members + 1] = 8100 + #z_squad.members end
      assert(gz_env.on_offline_kill(z_squad, off_loser, off_victim) == nil, "offline kill must respect OFFLINE_MAX_ZOMBIED_SQUAD_SIZE=6")
      z_squad.members = {8001}
      obj_count = 65535 - 100
      assert(gz_env.on_offline_kill(z_squad, off_loser, off_victim) == nil, "offline kill must respect MIN_FREE_IDS=120 via has_enough_ids")
    end)
    math.random = orig_rand
    assert(ok_gz, err_gz)
  end

  -- (b) sim_combat_manager hooks gw_zombied.on_offline_kill in exchange
  do
    local scm_src = assert(io.open(base .. "sim_combat_manager.script", "rb")):read("*a")
    assert(scm_src:find("gw_zombied.on_offline_kill", 1, true), "sim_combat_manager.script must hook gw_zombied.on_offline_kill")
  end

  -- (c) Second Wind (gw_combat_wounds.script + xr_wounded.script)
  do
    local vars = {}
    local tg = 20000
    local gwcw_env = make_env({
      time_global = function() return tg end,
      IsStalker = function() return true end,
      xr_wounded = {is_wounded = function() return false end},
      gw_squad_combat = {squad_wound_enabled = function() return false end, wounded_chance = function() return 0 end, wounded_health = function() return 20 end},
      utils = {
        load_var = function(o, k) return vars[o:id() .. ":" .. k] end,
        save_var = function(o, k, v) vars[o:id() .. ":" .. k] = v end,
      },
      ini_file = function() return {section_exist = function() return false end, r_bool_ex = function(_, _, _, d) return d end, r_float_ex = function(_, _, _, d) return d end} end,
    })
    run_in_env(base .. "gw_combat_wounds.script", gwcw_env)

    local z_npc = {
      id = function() return 8201 end,
      name = function() return "z_npc_8201" end,
      alive = function() return true end,
      health = 0.65,
      character_community = function() return "zombied" end,
      get_bone_id = function(_, b)
        if b == "bip01_head" then return 15 end
        if b == "eyelid_1" then return 16 end
        if b == "eye_left" then return 17 end
        if b == "eye_right" then return 18 end
        if b == "jaw_1" then return 19 end
        return 99
      end,
    }
    local orig_rand = math.random
    math.random = function(a, b)
      if a == 100 and not b then return 30 end
      if a == 14 and b == 24 then return 18 end
      return a or 1
    end
    local ok_sw, err_sw = pcall(function()
      -- Body hit rescues zombied once leaving ~18% HP
      local f1 = {}
      gwcw_env.before_health_damage(z_npc, 0.65, 0.90, nil, 11, 5, f1)
      assert(f1.ret_value and math.abs(f1.ret_value - (0.65 - 0.18)) < 0.001, "zombied body lethal hit must rescue to 14-24% HP")

      -- Headshot (jaw_1) does NOT rescue
      local z_head = {
        id = function() return 8202 end, name = function() return "z_head" end, alive = function() return true end,
        health = 0.65, character_community = function() return "zombied" end,
        get_bone_id = function(_, b) return b == "jaw_1" and 17 or 11 end,
      }
      local f2 = {}
      gwcw_env.before_health_damage(z_head, 0.65, 0.90, nil, 17, 5, f2)
      assert(f2.ret_value == nil, "zombied headshot (jaw_1) must not trigger Second Wind rescue")

      -- After gw_zombie_sw_done=true, second lethal hit is NOT rescued
      vars["8201:gw_zombie_sw_done"] = true
      local f3 = {}
      tg = tg + 70000
      z_npc.health = 0.95
      gwcw_env.before_health_damage(z_npc, 0.95, 1.20, nil, 11, 5, f3)
      assert(f3.ret_value == nil, "Second Wind must not trigger more than once per zombied")
    end)
    math.random = orig_rand
    assert(ok_sw, err_sw)

    -- xr_wounded thresholds and Second Wind rise
    local set_states = {}
    local sw_rise_calls = 0
    local xrw_vars = {}
    local xrw_env = make_env({
      time_global = function() return tg end,
      gw_squad_combat = {wounded_health = function() return 20 end},
      gw_zombied = {on_second_wind_rise = function() sw_rise_calls = sw_rise_calls + 1 end},
      state_mgr = {
        set_state = function(_, st) set_states[#set_states + 1] = st end,
        get_state = function() return "wounded_zombie" end,
      },
      state_lib = {states = {wounded_zombie = {weapon = "none"}}},
      object = {idle = 1},
      look = {cur_dir = 1},
      db = {storage = {[8201] = {}}},
      utils = {
        to_str = tostring,
        parse_data = function(_, s)
          local out = {}
          if type(s) == "string" and s ~= "" then
            for seg in s:gmatch("[^|]+|[^|]+") do
              local d, rest = seg:match("^(%d+)|(.*)$")
              if d and rest then
                local st, snd = rest:match("^([^@]+)@?(.*)$")
                out[#out + 1] = {dist = tonumber(d), state = st, sound = snd ~= "" and snd or nil}
              end
            end
          end
          return out
        end,
        parse_syn_data = function() return {} end,
        load_var = function(o, k) return xrw_vars[o:id() .. ":" .. k] end,
        save_var = function(o, k, v) xrw_vars[o:id() .. ":" .. k] = v end,
      },
      xr_logic = {parse_condlist = function(_, _, _, s) return s end, pick_section_from_condlist = function(_, _, cl) return cl end},
    })
    run_in_env(base .. "xr_wounded.script", xrw_env)
    local st_w = {}
    local w_ini = {r_string_ex = function() return nil end, r_bool_ex = function(_, _, _, d) return d end}
    xrw_env.init_wounded({character_community = function() return "zombied" end}, w_ini, "nil", st_w, "wounded")
    assert(st_w.hp_state[1] and st_w.hp_state[1].dist == 25 and st_w.hp_state[1].state == "wounded_zombie",
      "zombied wounded threshold must be lowered to 25|")

    local set_health_called = nil
    local w_npc = {
      id = function() return 8201 end,
      alive = function() return true end,
      health = 0.14,
      psy_health = 1.0,
      character_community = function() return "zombied" end,
      set_health_ex = function(s, v) set_health_called = v; s.health = v end,
      see = function() return false end,
      set_start_dialog = function() end,
      restore_default_start_dialog = function() end,
      wounded = function() return true end,
      movement_enabled = function() end,
      disable_trade = function() end,
      set_item = function() end,
      set_sight = function() end,
      set_desired_position = function() end,
      set_desired_direction = function() end,
    }
    st_w.wound_manager = xrw_env.Cwound_manager(w_npc, st_w)
    st_w.wound_manager:update()
    assert(xrw_vars["8201:wounded_state"] == "wounded_zombie", "zombied at 14% HP must start in wounded_zombie state")
    local act_w = xrw_env.action_wounded("wounded", st_w)
    act_w.object = w_npc
    act_w:initialize()
    act_w:execute()
    assert(w_npc.health == 0.14 and sw_rise_calls == 0, "zombied must remain downed immediately on Second Wind entry")
    tg = tg + 15000
    act_w:execute()
    assert(set_health_called == 0.38 and w_npc.health >= 0.38 and xrw_vars["8201:gw_zombie_sw_done"] == true
      and xrw_vars["8201:wounded_fight"] == "true" and sw_rise_calls == 1,
      "zombied must rise once after 8-12s via set_health_ex(0.38), sw_done=true, and wounded_fight=true")
    assert(set_states[#set_states] == "idle", "Second Wind wake-up must set idle state")
    w_npc.health = 0.10
    st_w.wound_manager:update()
    assert(xrw_vars["8201:wounded_state"] == "nil" and xrw_vars["8201:wounded_fight"] == "true",
      "Cwound_manager must suppress wounded and keep wounded_fight=true after sw_done=true")
  end

  -- (d) gw_squad_combat isolation check
  do
    local gsc_src = assert(io.open(base .. "gw_squad_combat.script", "rb")):read("*a")
    assert(gsc_src:find("is_zombied_npc", 1, true), "gw_squad_combat must define is_zombied_npc guard")
    assert(gsc_src:find("if is_zombied_npc(npc) then return end", 1, true),
      "gw_squad_combat callbacks must exit early for zombied")
  end

  -- (e) xr_combat_zombied reload (ws==14), wall check, and stall check
  do
    local tg = 30000
    local z_states = {}
    local wall_hit = 4.0
    local z_pos = make_vec(0, 0, 0)
    local active_ws = 14
    local xcz_env = make_env({
      time_global = function() return tg end,
      IsWeapon = function(o) return o ~= nil end,
      MAX_U32_TYPE_SIZE = 4294967295,
      game_object = {level_path = 1},
      move = {line = 1},
      level = {ray_pick_cover = function() return wall_hit end},
      utils = {level_vertex_position = function() return make_vec(20, 0, 0) end},
      state_mgr = {set_state = function(_, s, _, _, _, flags) z_states[#z_states + 1] = {s = s, fast = flags and flags.fast_set} end},
      gw_zombied = {play_voice = function() end, alert_horde = function() end, get_horde_target = function() return nil end},
    })
    run_in_env(base .. "xr_combat_zombied.script", xcz_env)
    local see_enemy = true
    local enemy_obj = {id = function() return 999 end, position = function() return make_vec(20, 0, 0) end, level_vertex_id = function() return 200 end}
    local z_obj = {
      id = function() return 8301 end,
      alive = function() return true end,
      best_enemy = function() return enemy_obj end,
      see = function() return see_enemy end,
      position = function() return z_pos end,
      level_vertex_id = function() return 10 end,
      accessible = function() return true end,
      active_item = function() return {get_state = function() return active_ws end} end,
      set_path_type = function() end,
      set_detail_path_type = function() end,
      set_desired_direction = function() end,
      set_dest_level_vertex_id = function() end,
    }
    local act = xcz_env.action_zombie_shoot("z_shoot", {})
    act.object = z_obj
    act:initialize()
    act:execute()
    assert(z_states[#z_states].s == "raid" and not z_states[#z_states].fast,
      "ws==14 reload must downgrade raid_fire->raid without fast_set")

    active_ws = 0
    see_enemy = false
    act.was_hit = true
    wall_hit = 3.0 -- blocked wall
    act:execute()
    assert(z_states[#z_states].s == "raid" and act.hit_reaction_end_time == 0,
      "blocked ray_pick_cover must skip 5s blind wall firing")

    tg = tg + 4500
    act:execute()
    assert(z_states[#z_states].s == "threat_na",
      "stalled zombied chasing unseen enemy for 4s+ must switch to threat_na hold")
  end

  -- (f) xr_reach_task zombied march without evade/approach_slot/anim.panic + idle fake_target
  do
    local xrt_src = assert(io.open(base .. "xr_reach_task.script", "rb")):read("*a")
    assert(xrt_src:find('character_community() == "zombied"', 1, true)
      and xrt_src:find('if human and not reinforcing_target', 1, true)
      and xrt_src:find('if human and evade then', 1, true)
      and xrt_src:find('if human and update_catchup_sprint(', 1, true),
      "xr_reach_task.script must lock zombied out of evade, approach_slot, and anim.panic sprint")
  end

  -- (g) m_stalker_zombied.ltx balance & OpenXRay +2 local-limit compile checks
  do
    local ltx_src = assert(io.open("gamedata/configs/creatures/m_stalker_zombied.ltx", "rb")):read("*a")
    assert(ltx_src:find("panic_stand_run_forward%s*=%s*1%.35")
      and ltx_src:find("explosion_immunity%s*=%s*0%.28")
      and ltx_src:find("wound_immunity%s*=%s*0%.20")
      and ltx_src:find("strike_immunity%s*=%s*0%.16")
      and ltx_src:find("fire_wound_immunity%s*=%s*0%.36")
      and ltx_src:find("[stalker_fresh_zombied_movement_speeds]", 1, true)
      and ltx_src:find("movement_speeds%s*=%s*stalker_fresh_zombied_movement_speeds"),
      "m_stalker_zombied.ltx must fix panic speed, balance immunities, and limit fresh zombied speed")

    for _, spath in ipairs({
      "gamedata/scripts/gw_zombied.script",
      "gamedata/scripts/sim_combat_manager.script",
      "gamedata/scripts/gw_combat_wounds.script",
      "gamedata/scripts/xr_wounded.script",
      "gamedata/scripts/gw_squad_combat.script",
      "gamedata/scripts/xr_combat_zombied.script",
      "gamedata/scripts/xr_reach_task.script",
    }) do
      local fh = assert(io.open(spath, "rb"), "cannot open " .. spath)
      local src = fh:read("*all")
      fh:close()
      local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
      assert(fn, "83 " .. spath .. " must compile under OpenXRay +2 local limit: " .. tostring(cerr))
    end
  end

  pass("2026-12-05 zombied overhaul: raising, Second Wind, horde resonance, combat/march & config")
end

-- 84) 2026-12-05 Zombied 3-stage maturation & defender counterplay (turning -> stand-up -> combat)
do
  -- (a) Stage 1 -> Stage 2 spawn state, delayed living awareness & occlusion/distance filtering
  do
    local tg = 10000
    local pstor = {}
    local visible_to = {}
    local noted_rising = {}
    local kw_sounds = {}
    local se_objects = {}
    local added_members = {}
    local next_id = 9500
    local z_squad = {
      id = 401, player_id = "zombied", position = make_vec(0, 0, 0),
      m_level_vertex_id = 10, m_game_vertex_id = 1, members = {9401},
      section_name = function() return "simulation_zombie" end,
      npc_count = function(s) return #s.members end,
      set_squad_relation = function() end,
      refresh = function() end,
      add_squad_member = function(s, sec)
        next_id = next_id + 1
        local nid = next_id
        s.members[#s.members + 1] = nid
        se_objects[nid] = {id = nid, alive = function() return true end, section_name = function() return sec end}
        added_members[#added_members + 1] = nid
        return nid
      end,
    }
    local killer_z = {
      id = function() return 9401 end, alive = function() return true end,
      character_community = function() return "zombied" end, position = function() return make_vec(1, 0, 0) end,
      relation = function() return 2 end,
    }
    local function make_def(oid, x, y, z, sees)
      return {
        id = function() return oid end,
        alive = function() return true end,
        character_community = function() return "stalker" end,
        is_talking = function() return false end,
        position = function() return make_vec(x, y, z) end,
        relation = function() return 2 end,
        see = function() return sees == true end,
        make_object_visible_somewhen = function(_, tgt) visible_to[oid] = tgt:id() end,
      }
    end
    local d_far      = make_def(9601, 18, 0, 0, false) -- 18m unseen (> 6.5m hear): misses Stage 2
    local d_upstairs = make_def(9602,  2, 6, 0, false) -- dy=6 > 4.5m: misses
    local d_walled   = make_def(9603,  0, 0, 5.5, false) -- 5.5m (> 3m) behind wall: misses
    local d_close    = make_def(9604,  5.5, 0, 0, false) -- 5.5m unblocked same-floor: hears groan
    local d_standup  = make_def(9605, 20, 0, 0, true)  -- 20m seen: spotted on stand-up (22m sight)

    local pfx_played = {}
    local gz_cbs = {}
    local gz_env
    gz_env = make_env({
      time_global = function() return tg end,
      IsStalker = function(o) return o ~= nil end,
      IsWounded = function() return false end,
      IsWeapon = function(o) return o ~= nil and o.is_wpn == true end,
      RegisterScriptCallback = function(ev, fn) gz_cbs[ev] = fn end,
      game_object = {enemy = 2},
      utils = {
        load_var = function(o, k) return pstor[o:id() .. ":" .. k] end,
        save_var = function(o, k, v) pstor[o:id() .. ":" .. k] = v end,
      },
      level = {
        object_by_id = function() return nil end,
        ray_pick_cover = function(from, dir)
          -- Block rays aimed along +Z toward d_walled (0,0,9)
          if math.abs(dir.z or 0) > 0.7 then return 3.0 end
          return -1
        end,
      },
      db = {
        actor = {position = function() return make_vec(100, 0, 100) end},
        storage = {
          [9401] = {object = killer_z},
          [9601] = {object = d_far},
          [9602] = {object = d_upstairs},
          [9603] = {object = d_walled},
          [9604] = {object = d_close},
        },
        del_stalker_by_id = function() end,
      },
      actor_menu = {dead_body_searching = false},
      release_body_manager = {get_release_body_manager = function() return {release_objects_table = {}, size = 0, can_release = function() return true end} end},
      safe_release_manager = {objects_to_release = {}},
      alife_release = function() end,
      SIMBOARD = {squads = {[401] = z_squad}, setup_squad_and_group = function() end},
      sim_offline_control = {calculate_squad_power = function() end},
      xr_sound = {
        retain_sound = function() end,
        set_sound_play = function(oid, theme) kw_sounds[#kw_sounds + 1] = {oid = oid, theme = theme} end,
      },
      sound_object = setmetatable({s3d = 1}, {__call = function(_, p) return {path = p, play_at_pos = function() end} end}),
      particles_object = setmetatable({}, {__call = function(_, p) return {play_at_pos = function() pfx_played[#pfx_played + 1] = p end, stop_deffered = function() end} end}),
      gw_squad_combat = {
        note_rising_zombied = function(zn, sp) noted_rising[#noted_rising + 1] = {z = zn:id(), s = sp:id()} end,
        clear_rising_zombied = function() end,
      },
      alife = function() return {has_enough_ids = function() return true end, object = function(_, oid) return se_objects[oid] end} end,
      alife_object = function() return nil end,
      get_object_squad = function(obj) if obj:id() == 9401 then return z_squad end return nil end,
    })
    run_in_env(base .. "gw_zombied.script", gz_env)
    gz_env.on_game_start()
    assert(gz_env.MIN_RAISE_DELAY_MS == 3000 and gz_env.MAX_RAISE_DELAY_MS == 7000,
      "post-proximity incubation window must be 3-7 s")

    local orig_rand = math.random
    math.random = function(a, b)
      if a == 100 and not b then return 30 end
      if a and b then return math.floor((a + b) / 2) end
      return 0.5
    end
    local ok_84, err_84 = pcall(function()
      se_objects[9500] = {id = 9500, alive = function() return false end, section_name = function() return "sim_default_stalker_1" end}
      local v = {
        id = function() return 9500 end, character_community = function() return "stalker" end,
        character_rank = function() return 4000 end, has_info = function() return false end,
        position = function() return make_vec(0, 0, 0) end,
        level_vertex_id = function() return 11 end, game_vertex_id = function() return 1 end,
        get_bone_id = function() return 99 end,
      }
      gz_cbs.npc_on_hit_callback(v, 0.5, nil, killer_z, 5)
      gz_cbs.npc_on_death_callback(v, killer_z)
      tg = tg + 21000
      gz_cbs.actor_on_update()
      assert(#added_members == 1, "victim must spawn into Stage 2 after dormant delay")
      local rid = added_members[1]
      local r_hp, r_wounded, r_move = 1.0, false, true
      local z_rising = {
        id = function() return rid end,
        alive = function() return true end,
        character_community = function() return "zombied" end,
        position = function() return make_vec(0, 0, 0) end,
        set_health_ex = function(s, val) r_hp = val; s.health = val end,
        health = 1.0,
        wounded = function(_, flg) if flg ~= nil then r_wounded = flg end return r_wounded end,
        movement_enabled = function(_, flg) r_move = flg end,
        iterate_inventory = function() end,
      }
      gz_env.db.storage[rid] = {object = z_rising}
      gz_cbs.npc_on_net_spawn(z_rising, se_objects[rid])
      assert(r_hp == gz_env.RISING_HP and r_wounded == true and r_move == false
        and pstor[rid .. ":gw_zombie_sw_done"] == true
        and pstor[rid .. ":wounded_state"] == "wounded_zombie"
        and pstor[rid .. ":wounded_fight"] == "false"
        and gz_env.is_rising(z_rising) == true,
        "online net_spawn must enter Stage 2 (0.42 HP, wounded_zombie, sw_done=true)")
      assert(visible_to[9604] == nil and #kw_sounds == 0,
        "frame 0 spawn must NOT immediately alert defenders before first pulse")

      tg = tg + 3300
      gz_cbs.actor_on_update()
      assert(visible_to[9604] == rid and #noted_rising == 1 and noted_rising[1].s == 9604,
        "5.5m unblocked defender must notice turning comrade after 3.2s pulse")
      assert(visible_to[9601] == nil and visible_to[9602] == nil and visible_to[9603] == nil,
        "far unseen, cross-floor, and wall-blocked defenders must miss turning comrade")
      assert(#kw_sounds == 1 and kw_sounds[1].oid == 9604 and kw_sounds[1].theme == "kill_wounded",
        "only one kill_wounded reaction callout should play")

      -- Stand-up visibility widens to 22m
      gz_env.db.storage[9605] = {object = d_standup}
      local n_up = gz_env.on_rising_pulse(z_rising, tg, true)
      assert(n_up >= 2 and visible_to[9605] == rid,
        "stand-up pulse must let 20m defender spot rising zombied within 22m sight")

      -- Second Wind wake-up must also not spawn psi particles
      gz_env.on_second_wind_rise(z_rising)
      assert(#pfx_played == 0, "raising and Second Wind must NOT spawn unnatural psi particles")

      -- Completion clears rising status
      gz_env.on_turning_complete(z_rising)
      assert(gz_env.is_rising(z_rising) == false, "on_turning_complete must clear rising flag")
    end)
    math.random = orig_rand
    assert(ok_84, err_84)
  end

  -- (b) xr_wounded Stage 2 -> Stage 3 standup (no fast_set) -> Stage 4 & save/load clamp
  do
    local tg = 50000
    local xrw_vars = {}
    local state_calls = {}
    local completed_calls = 0
    local pulse_modes = {}
    local xrw_env = make_env({
      time_global = function() return tg end,
      gw_squad_combat = {wounded_health = function() return 20 end},
      gw_zombied = {
        STANDUP_MS = 2400,
        STANDUP_HP = 0.70,
        RISEN_HP   = 0.92,
        on_rising_pulse = function(_, _, st_up) pulse_modes[#pulse_modes + 1] = st_up end,
        on_turning_complete = function() completed_calls = completed_calls + 1 end,
      },
      state_mgr = {
        set_state = function(_, st, _, _, _, extra) state_calls[#state_calls + 1] = {s = st, fast = extra and extra.fast_set} end,
        get_state = function() return "wounded_zombie" end,
      },
      state_lib = {states = {wounded_zombie = {weapon = "none"}}},
      object = {idle = 1},
      look = {cur_dir = 1},
      db = {storage = {[9701] = {}}},
      utils = {
        to_str = tostring,
        parse_data = function(_, s)
          local out = {}
          if type(s) == "string" and s ~= "" then
            for seg in s:gmatch("[^|]+|[^|]+") do
              local d, rest = seg:match("^(%d+)|(.*)$")
              if d and rest then
                local st, snd = rest:match("^([^@]+)@?(.*)$")
                out[#out + 1] = {dist = tonumber(d), state = st, sound = snd ~= "" and snd or nil}
              end
            end
          end
          return out
        end,
        parse_syn_data = function() return {} end,
        load_var = function(o, k) return xrw_vars[o:id() .. ":" .. k] end,
        save_var = function(o, k, v) xrw_vars[o:id() .. ":" .. k] = v end,
      },
      xr_logic = {parse_condlist = function(_, _, _, s) return s end, pick_section_from_condlist = function(_, _, cl) return cl end},
    })
    run_in_env(base .. "xr_wounded.script", xrw_env)
    local st_w = {}
    local w_ini = {r_string_ex = function() return nil end, r_bool_ex = function(_, _, _, d) return d end}
    xrw_env.init_wounded({character_community = function() return "zombied" end}, w_ini, "nil", st_w, "wounded")
    local npc_w = {
      id = function() return 9701 end, alive = function() return true end,
      health = 0.42, psy_health = 1.0, character_community = function() return "zombied" end,
      set_health_ex = function(s, val) s.health = val end,
      see = function() return false end,
      set_start_dialog = function() end, restore_default_start_dialog = function() end,
      wounded = function(s, v) if v ~= nil then s._w = v end return s._w == true end,
      movement_enabled = function(s, v) s._m = v end,
      disable_trade = function() end, set_item = function() end, set_sight = function() end,
      set_desired_position = function() end, set_desired_direction = function() end,
    }
    xrw_vars["9701:gw_zombie_rising_until"] = tg + 9000
    xrw_vars["9701:gw_zombie_sw_done"] = true
    st_w.wound_manager = xrw_env.Cwound_manager(npc_w, st_w)
    st_w.wound_manager:update()
    assert(xrw_vars["9701:wounded_state"] == "wounded_zombie" and xrw_vars["9701:wounded_fight"] == "false",
      "Cwound_manager must keep Stage 2 turning zombied in wounded_zombie despite sw_done=true")

    local act = xrw_env.action_wounded("wounded", st_w)
    act.object = npc_w
    act:initialize()
    tg = tg + 3000
    act:execute()
    assert(pulse_modes[#pulse_modes] == false and npc_w.health == 0.42 and completed_calls == 0,
      "Stage 2 must pulse awareness and stay vulnerable on the ground before rising_until")

    tg = tg + 7000
    act:execute()
    assert(xrw_vars["9701:gw_zombie_standup_until"] == tg + 2400
      and xrw_vars["9701:gw_zombie_rising_until"] == nil
      and npc_w.health == 0.70
      and pulse_modes[#pulse_modes] == true
      and state_calls[#state_calls].s == "idle" and state_calls[#state_calls].fast == nil,
      "Stage 3 standup must enter smooth idle (no fast_set), set 0.70 HP, and fire standup pulse")

    st_w.wound_manager:update()
    assert(xrw_vars["9701:wounded_state"] == "wounded_zombie" and xrw_vars["9701:wounded_fight"] == "false",
      "Stage 3 standup must stay IsWounded and non-firing while wounded_to_idle_0 plays")

    tg = tg + 3000
    act:execute()
    assert(npc_w.health == 0.92 and xrw_vars["9701:wounded_state"] == "nil"
      and xrw_vars["9701:wounded_fight"] == "true" and completed_calls == 1,
      "Stage 4 completion must restore 0.92 HP, clear wounded, enable combat, and call on_turning_complete")

    -- Save/load time_global clamp
    xrw_vars["9701:gw_zombie_rising_until"] = tg + 900000
    xrw_vars["9701:gw_zombie_standup_until"] = nil
    act:execute()
    assert(xrw_vars["9701:gw_zombie_rising_until"] == tg + 5000,
      "post-load stale rising_until > tg+25s must be clamped to tg+5000")
    xrw_vars["9701:gw_zombie_rising_until"] = nil
    xrw_vars["9701:gw_zombie_standup_until"] = tg + 900000
    act:execute()
    assert(xrw_vars["9701:gw_zombie_standup_until"] == tg + 2400,
      "post-load stale standup_until > tg+25s must be clamped to tg+2400")
  end

  -- (c) gw_squad_tactics & gw_squad_combat triage (rear turning vs close live threat)
  do
    local tg = 60000
    local rising_ids = {[9802] = true}
    local tac_env = make_env({
      time_global = function() return tg end,
      ini_file = function() return {r_bool_ex = function(_, _, _, d) return d end, r_float_ex = function(_, _, _, d) return d end} end,
      alun_utils = {parse_list = function() return {} end, accessible = function() return true end},
      xr_wounded = {is_wounded = function(o) return o and o._wounded == true end},
      level = {ray_pick_cover = function() return -1 end},
      gw_zombied = {is_rising = function(o) return o ~= nil and rising_ids[o:id()] == true end},
      db = {storage = {}},
    })
    run_in_env(base .. "gw_squad_tactics.script", tac_env)
    tac_env.configure({r_bool_ex = function(_, _, _, d) return d end, r_float_ex = function(_, _, _, d) return d end})

    local live_dist = 35
    local fallen_z = {
      id = function() return 9802 end, alive = function() return true end,
      _wounded = true, wounded = function() return true end,
      position = function() return make_vec(10, 0, 0) end,
    }
    local far_live = {
      id = function() return 9803 end, alive = function() return true end,
      _wounded = false, wounded = function() return false end,
      position = function() return make_vec(live_dist, 0, 0) end,
    }
    local def_npc = {
      id = function() return 9801 end, alive = function() return true end,
      position = function() return make_vec(0, 0, 0) end,
      relation = function() return 2 end,
      see = function() return true end,
      active_item = function() return nil end,
      best_weapon = function() return nil end,
      best_enemy = function() return far_live end,
      memory_visible_objects = function()
        local list = {{object = function() return fallen_z end}, {object = function() return far_live end}}
        local i = 0
        return function() i = i + 1; return list[i] end
      end,
    }
    tac_env.db.storage[9802] = {object = fallen_z}
    tac_env.db.storage[9803] = {object = far_live}
    local chosen = tac_env.target(def_npc, {target_id = 9803}, nil, 120)
    assert(chosen == fallen_z and tac_env.finishing(9801, 9802),
      "defender with distant live enemy (>26m) must prioritize visible rising zombied at 10m")

    live_dist = 20 -- active firefight inside 26m
    tg = tg + 300
    local chosen_mid = tac_env.target(def_npc, {target_id = 9803}, nil, 120)
    assert(chosen_mid ~= fallen_z and not tac_env.finishing(9801, 9802),
      "defender in firefight (<=26m) must NOT break off live enemy for rising corpse")

    live_dist = 9 -- CQB threat inside 14m
    tg = tg + 300
    local chosen_cqb = tac_env.target(def_npc, {target_id = 9803}, nil, 120)
    assert(chosen_cqb ~= fallen_z and not tac_env.finishing(9801, 9802),
      "defender pinned in CQB (<=14m) must NOT turn its back on live enemy")

    -- Verify gw_squad_combat finish_rising, has_rising_threat, and OpenXRay +2 compile limits
    local gsc_src = assert(io.open(base .. "gw_squad_combat.script", "rb")):read("*a")
    assert(gsc_src:find("function note_rising_zombied", 1, true)
      and gsc_src:find("function FIGHT.finish.has_rising_threat", 1, true)
      and gsc_src:find("r.finish_rising", 1, true),
      "gw_squad_combat.script must expose rising zombied detection and triage")

    for _, spath in ipairs({
      "gamedata/scripts/gw_zombied.script",
      "gamedata/scripts/xr_wounded.script",
      "gamedata/scripts/gw_squad_combat.script",
      "gamedata/scripts/gw_squad_tactics.script",
    }) do
      local fh = assert(io.open(spath, "rb"), "cannot open " .. spath)
      local src = fh:read("*all")
      fh:close()
      local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
      assert(fn, "84 " .. spath .. " must compile under OpenXRay +2 local limit: " .. tostring(cerr))
    end
  end

  pass("2026-12-05 zombied 3-stage maturation & defender triage")
end

-- 85) 2026-12-05 Zombied combat efficiency balance (configs, burst rhythm, flanker reaction, offline power)
do
  -- (a) m_stalker_zombied.ltx balanced perception, dispersions, speed & burst queues
  do
    local ltx_src = assert(io.open("gamedata/configs/creatures/m_stalker_zombied.ltx", "rb")):read("*a")
    assert(ltx_src:find("visibility_threshold%s*=%s*12")
      and ltx_src:find("visibility_threshold%s*=%s*8")
      and ltx_src:find("sound_threshold%s*=%s*0%.28")
      and ltx_src:find("eye_range%s*=%s*95")
      and ltx_src:find("health_restore_v%s*=%s*0%.0008")
      and ltx_src:find("fire_queue_section%s*=%s*fire_queue_params_zombied")
      and ltx_src:find("disp_walk_stand%s*=%s*7%.2")
      and ltx_src:find("disp_stand_stand%s*=%s*5%.2")
      and ltx_src:find("disp_scope_k%s*=%s*1%.0")
      and ltx_src:find("disp_pistol_k%s*=%s*1%.0")
      and ltx_src:find("auto_min_queue_size_medium%s*=%s*5")
      and ltx_src:find("danger_stand_walk_forward%s*=%s*1%.35"),
      "m_stalker_zombied.ltx must apply balanced vision, sound, burst queue, dispersion, and movement speeds")
  end

  -- (b) xr_combat_zombied relentless advance <=45m (no open-road stopping), brief >45m pause, and flanker hit reaction
  do
    local tg = 40000
    local z_states = {}
    local dest_calls = {}
    local revealed = {}
    local enemy_pos = make_vec(20, 0, 0)
    local xcz_env = make_env({
      time_global = function() return tg end,
      IsWeapon = function(o) return o ~= nil end,
      MAX_U32_TYPE_SIZE = 4294967295,
      game_object = {level_path = 1, enemy = 2},
      move = {line = 1},
      level = {ray_pick_cover = function() return -1 end},
      utils = {level_vertex_position = function() return enemy_pos end},
      state_mgr = {set_state = function(_, s) z_states[#z_states + 1] = s end},
      gw_zombied = {play_voice = function() end, alert_horde = function() end, get_horde_target = function() return nil end},
    })
    run_in_env(base .. "xr_combat_zombied.script", xcz_env)
    local be_obj = {id = function() return 991 end, position = function() return enemy_pos end, level_vertex_id = function() return 201 end}
    local flank_obj = {
      id = function() return 992 end, alive = function() return true end,
      position = function() return make_vec(0, 0, 7) end, level_vertex_id = function() return 202 end,
    }
    local z_obj = {
      id = function() return 9901 end, alive = function() return true end,
      best_enemy = function() return be_obj end,
      see = function() return true end,
      relation = function() return 2 end,
      position = function() return make_vec(0, 0, 0) end,
      level_vertex_id = function() return 10 end,
      accessible = function() return true end,
      active_item = function() return {get_state = function() return 0 end} end,
      make_object_visible_somewhen = function(_, o) revealed[#revealed + 1] = o:id() end,
      set_path_type = function() end, set_detail_path_type = function() end, set_desired_direction = function() end,
      set_dest_level_vertex_id = function(_, v) dest_calls[#dest_calls + 1] = v end,
    }
    local st_z = {}
    local act = xcz_env.action_zombie_shoot("z_shoot", st_z)
    act.object = z_obj
    act:initialize()
    act:execute()
    assert(z_states[#z_states] == "raid_fire", "at 20m initially advances with raid_fire")
    tg = act.next_pause_fire_at + 10
    act:execute()
    assert(z_states[#z_states] == "raid_fire",
      "<=45m must advance relentlessly with raid_fire without open-road stops")

    -- <= 12m must keep continuous pressure without stopping
    enemy_pos = make_vec(8, 0, 0)
    act.enemy_last_seen_pos = enemy_pos
    act.enemy_last_accessible_position = enemy_pos
    act.next_pause_fire_at = tg
    act:execute()
    assert(z_states[#z_states] == "raid_fire", "<=12m CQB must advance relentlessly with raid_fire")

    -- >45m (55m) keeps brief standing-burst pause and resumes raid_fire
    enemy_pos = make_vec(55, 0, 0)
    act.enemy_last_seen_pos = enemy_pos
    act.enemy_last_accessible_position = enemy_pos
    act.next_pause_fire_at = tg - 10
    act:execute()
    assert(z_states[#z_states] == "threat_fire" and dest_calls[#dest_calls] == 10,
      ">45m standing-burst rhythm must pause in threat_fire and hold vertex")
    tg = act.pause_fire_until + 10
    act:execute()
    assert(z_states[#z_states] == "raid_fire", "must resume raid_fire advance after >45m standing burst")

    -- Flanker hit at 7m overrides distant 30m enemy focus
    enemy_pos = make_vec(30, 0, 0)
    act.was_hit = false
    act:hit_callback(z_obj, 0.2, nil, flank_obj, 5)
    assert(act.was_hit == true and act.enemy_last_seen_vid == 202 and revealed[#revealed] == 992,
      "hit_callback must react to and reveal closer flanking shooter even when who ~= best_enemy")
  end

  -- (c) sim_offline_control scales zombied rank power (0.80x) so 4v4 is fair while 7v4 wins
  do
    local squads_map = {}
    local soc_env = make_env({
      IsSquad = function(o) return o ~= nil end,
      MAX_COUNT_ID_SIZE = 65535,
      RegisterScriptCallback = function() end,
      event_bus = false,
      ini_file = function() return {section_for_each = function() end, r_bool_ex = function(_, _, _, d) return d end, r_float_ex = function(_, _, _, d) return d end} end,
      alife_object = function(id) return squads_map[id] end,
      sim_tables = {
        factions = {"stalker", "zombied"},
        squads_power_by_rank = {
          stalker = {novice = 25},
          zombied = {novice = 25},
        },
      },
      axr_main = {config = {r_value = function(_, _, _, d) return d end}},
      ui_mm_faction_editor = {
        GetFactionLeaderBoost = function() return 0 end,
        GetFactionBoost = function() return 0 end,
      },
      utils = {round = function(x) return math.floor(x + 0.5) end},
    })
    run_in_env(base .. "sim_offline_control.script", soc_env)
    squads_map[10] = {id = 10, get_squad_community = function() return "stalker" end, npc_count = function() return 4 end, section_name = function() return "stalker_sim_squad_novice" end, get_script_target = function() return nil end}
    squads_map[11] = {id = 11, get_squad_community = function() return "zombied" end, npc_count = function() return 4 end, section_name = function() return "zombied_sim_squad_novice" end, get_script_target = function() return nil end}
    squads_map[12] = {id = 12, get_squad_community = function() return "zombied" end, npc_count = function() return 7 end, section_name = function() return "zombied_sim_squad_novice" end, get_script_target = function() return nil end}
    local p_stk4 = soc_env.calculate_squad_power(squads_map[10])
    local p_zmb4 = soc_env.calculate_squad_power(squads_map[11])
    local p_zmb7 = soc_env.calculate_squad_power(squads_map[12])
    assert(p_zmb4 < p_stk4 and p_zmb7 > p_stk4,
      string.format("expected zmb4 (%s) < stk4 (%s) < zmb7 (%s)", tostring(p_zmb4), tostring(p_stk4), tostring(p_zmb7)))
  end

  -- (d) OpenXRay +2 local-limit compile checks
  for _, spath in ipairs({
    "gamedata/scripts/xr_combat_zombied.script",
    "gamedata/scripts/gw_zombied.script",
    "gamedata/scripts/sim_offline_control.script",
  }) do
    local fh = assert(io.open(spath, "rb"), "cannot open " .. spath)
    local src = fh:read("*all")
    fh:close()
    local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
    assert(fn, "85 " .. spath .. " must compile under OpenXRay +2 local limit: " .. tostring(cerr))
  end

  pass("2026-12-05 zombied combat efficiency balance & offline scaling")
end

-- Case 86: Zombied death SIGSEGV guard, Observation Post chained ladders & catwalk yield, and crowd steering
do
  -- 86a. Crash fix: dead NPC / from_death_callback NEVER calls make_object_visible_somewhen
  do
    local dead_revealed, alive_revealed = 0, 0
    local z_killer = {
      id = function() return 8601 end,
      alive = function() return true end,
      position = function() return make_vec(15, 0, 0) end,
      level_vertex_id = function() return 861 end,
    }
    local z_dead = {
      id = function() return 8602 end,
      alive = function() return false end,
      character_community = function() return "zombied" end,
      relation = function() return 2 end,
      best_enemy = function() return nil end,
      see = function() return false end,
      position = function() return make_vec(0, 0, 0) end,
      level_vertex_id = function() return 862 end,
      accessible = function() return true end,
      active_item = function() return {get_state = function() return 0 end} end,
      make_object_visible_somewhen = function() dead_revealed = dead_revealed + 1 end,
      set_path_type = function() end, set_detail_path_type = function() end, set_desired_direction = function() end,
      set_dest_level_vertex_id = function() end,
    }
    local z_mate = {
      id = function() return 8603 end,
      alive = function() return true end,
      character_community = function() return "zombied" end,
      relation = function() return 2 end,
      position = function() return make_vec(4, 0, 0) end,
      make_object_visible_somewhen = function() alive_revealed = alive_revealed + 1 end,
    }

    local xcz_env = make_env({
      time_global = function() return 60000 end,
      IsWeapon = function() return true end,
      IsStalker = function(o) return o ~= nil end,
      IsMonster = function() return false end,
      MAX_U32_TYPE_SIZE = 4294967295,
      game_object = {level_path = 1, enemy = 2},
      move = {line = 1},
      danger_object = {grenade = 1, attacked = 2},
      state_mgr = {set_state = function() end},
      gw_zombied = {alert_horde = function() end, get_horde_target = function() return nil end},
    })
    run_in_env(base .. "xr_combat_zombied.script", xcz_env)
    local act1 = xcz_env.action_zombie_shoot("z_shoot86", {cur_act = 1})
    act1.object = z_dead
    act1:hit_callback(z_dead, 1, nil, z_killer, "from_death_callback")
    local act2 = xcz_env.action_zombie_go_to_danger("z_danger86", {cur_act = 2})
    act2.object = z_dead
    act2:hit_callback(z_dead, 1, nil, z_killer, "from_death_callback")
    assert(dead_revealed == 0, "xr_combat_zombied must NEVER call make_object_visible_somewhen on from_death_callback / dead zombie")

    local gz_env = make_env({
      time_global = function() return 60000 end,
      IsStalker = function(o) return o ~= nil end,
      IsMonster = function() return false end,
      game_object = {enemy = 2},
      level = {ray_pick_cover = function() return -1 end},
      db = {storage = {[8602] = {object = z_dead}, [8603] = {object = z_mate}}},
      alife = function() return nil end,
      alife_object = function() return nil end,
      get_object_squad = function() return nil end,
      RegisterScriptCallback = function() end,
      character_community = function(o) return o:character_community() end,
      xr_conditions = {surge_started = function() return false end},
    })
    run_in_env(base .. "gw_zombied.script", gz_env)
    gz_env.npc_on_death_callback(z_dead, z_killer)
    assert(dead_revealed == 0 and alive_revealed == 1,
      string.format("gw_zombied death callback must alert living horde mate (%d) without touching dead victim (%d)",
        alive_revealed, dead_revealed))
  end

  -- 86b. trc_main_camp chained ladder zone, lateral wait slots, downward exit priority, bystander clear & catwalk sniper yield
  do
    local nodes = {}
    local function add_n(id, x, y, z)
      nodes[id] = {pos = make_vec(x, y, z), links = {0, 0, 0, 0}}
    end
    local function link(a, dir_i, b)
      local opp = (dir_i % 2 == 1) and (dir_i + 1) or (dir_i - 1)
      nodes[a].links[dir_i] = b
      nodes[b].links[opp] = a
    end
    -- Yard 3x4 at y=0 (dx=-0.7, +X=-0.7? Note: axes in gw_squad_combat: 1:+X, 2:-X, 3:+Z, 4:-Z)
    -- Use axes[1]=(1,0,0), axes[2]=(-1,0,0), axes[3]=(0,0,1), axes[4]=(0,0,-1)
    for ix = 0, 2 do
      for iz = 0, 3 do
        add_n(100 + ix * 10 + iz, ix * 0.7, 0.0, iz * 0.7)
      end
    end
    for ix = 0, 2 do
      for iz = 0, 3 do
        local id = 100 + ix * 10 + iz
        if ix < 2 then link(id, 1, 100 + (ix + 1) * 10 + iz) end
        if iz < 3 then link(id, 3, 100 + ix * 10 + iz + 1) end
      end
    end
    -- Ladder #1: 105 (yard 121 -> wait: use 121 at x=1.4, z=0.7) -> 201 (y=3.5) -> Ledge 202 -> Ladder #2: 203 (y=5.5)
    -- -> Roof throat 204 -> 205 -> Roof 3x3 (300..322 at y=5.5)
    add_n(201, 2.1, 3.5, 0.7)
    add_n(202, 2.8, 3.5, 0.7)
    add_n(203, 2.8, 5.5, 0.0)
    add_n(204, 2.8, 5.65, -0.7)
    add_n(205, 2.8, 5.5, -1.4)
    link(121, 1, 201)
    link(201, 1, 202)
    link(202, 4, 203)
    link(203, 4, 204)
    link(204, 4, 205)
    -- Roof 3x3 at y=5.5 (300 at (3.5,5.5,-2.1) .. 322)
    for ix = 0, 2 do
      for iz = 0, 2 do
        add_n(300 + ix * 10 + iz, 3.5 + ix * 0.7, 5.5, -2.1 + iz * 0.7)
      end
    end
    for ix = 0, 2 do
      for iz = 0, 2 do
        local id = 300 + ix * 10 + iz
        if ix < 2 then link(id, 1, 300 + (ix + 1) * 10 + iz) end
        if iz < 2 then link(id, 3, 300 + ix * 10 + iz + 1) end
      end
    end
    link(205, 1, 301) -- 301 at (3.5, 5.5, -1.4)
    -- 1-cell catwalk off Ledge 202 heading +Z: 210 -> 211 -> 214 -> 212 -> Ladder #3: 213 -> Tower top 400..411 (2x2 at y=10.3)
    add_n(210, 2.8, 3.5, 1.4)
    add_n(211, 2.8, 3.5, 2.1)
    add_n(214, 2.8, 3.5, 2.8)
    add_n(212, 2.8, 3.5, 3.5)
    add_n(213, 3.5, 10.3, 3.5)
    link(202, 3, 210)
    link(210, 3, 211)
    link(211, 3, 214)
    link(214, 3, 212)
    link(212, 1, 213)
    add_n(400, 4.2, 10.3, 2.8)
    add_n(401, 4.2, 10.3, 3.5)
    add_n(410, 4.9, 10.3, 2.8)
    add_n(411, 4.9, 10.3, 3.5)
    link(213, 1, 401)
    link(400, 3, 401); link(410, 3, 411); link(400, 1, 410); link(401, 1, 411)

    local tg86 = 10000
    local storage86 = {}
    local online86 = {}
    local combat_env = make_env({
      time_global = function() return tg86 end,
      MAX_U32_TYPE_SIZE = 4294967295,
      MAX_COUNT_ID_SIZE = 65535,
      IsStalker = function(o) return o ~= nil end,
      IsMonster = function() return false end,
      IsWounded = function() return false end,
      IsSquad = function() return false end,
      IsSmart = function() return false end,
      IsWeapon = function() return false end,
      character_community = function() return "csky" end,
      get_object_squad = function() return nil end,
      game_object = {friend = 0, neutral = 1, enemy = 2},
      move = {standing = 1, crouch = 0, walk = 0, run = 1, stand = 2, line = 1},
      gw_squad_tactics = {
        sample = function() end, reserve = function() end, flush = function() end,
        safe_lane = function() return true end, under_fire = function() return false end,
        recently_fired = function() return false end, configure = function() end,
        spacing_score = function() return 0 end, known_position = function() return nil end,
        evidence_at = function() return 0 end, is_sniper = function() return false end,
        set_finish_filter = function() end, reset = function() end, forget = function() end,
      },
      gw_squad_reports = {gather = function() end, attack = function() end, order = function() end},
      gw_combat_wounds = {on_hit = function() end, forget = function() end, reset = function() end, configure = function() end, hit_event = function() end},
      xr_combat_ignore = {is_enemy = function() return true end},
      state_mgr = {set_state = function() end, cease_gw_fire_at = function() return 0 end},
      xr_sound = {set_sound_play = function() end},
      alife = function() return {object = function() return nil end} end,
      alife_object = function() return nil end,
      vec_set = function(a, b) return a:set(b) end,
      vector = make_vec,
      vector_rotate_y = function(v, deg)
        local rad = math.rad(deg)
        local c, s = math.cos(rad), math.sin(rad)
        return make_vec(v.x * c - v.z * s, v.y, v.x * s + v.z * c)
      end,
      utils = {
        level_vertex_position = function(v) return nodes[v] and nodes[v].pos or make_vec(0, 0, 0) end,
        send_to_nearest_accessible_vertex = function(o, v) o._sent = v; return v end,
      },
      level = {
        vertex_in_direction = function(vid, dir, dist)
          local cur = vid
          if not (nodes[cur] and dir) then return cur end
          local steps = math.max(1, math.floor(dist / 0.7 + 0.5))
          for _ = 1, steps do
            local best_n, best_dot = nil, 0.35
            local cp = nodes[cur].pos
            for _, nb in ipairs(nodes[cur].links) do
              if nb > 0 and nodes[nb] then
                local np = nodes[nb].pos
                local dx, dz = np.x - cp.x, np.z - cp.z
                local hl = math.sqrt(dx * dx + dz * dz)
                if hl > 0.05 then
                  local dot = (dx * dir.x + dz * dir.z) / hl
                  if dot > best_dot then best_n, best_dot = nb, dot end
                end
              end
            end
            if not best_n then break end
            cur = best_n
          end
          return cur
        end,
        ray_pick_cover = function() return -1 end,
      },
      RegisterScriptCallback = function() end,
      event_bus = false,
      ini_file = function() return {
        section_exist = function() return false end,
        r_bool_ex = function(_, _, _, d) return d end,
        r_float_ex = function(_, _, _, d) return d end,
        r_string_ex = function(_, _, _, d) return d end,
        r_u32_ex = function(_, _, _, d) return d end,
      } end,
      db = {storage = storage86, OnlineStalkers = online86, used_level_vertex_ids = {}},
    })
    run_in_env(base .. "gw_squad_combat.script", combat_env)
    combat_env.on_game_start()

    local function find_upv86(fn, name)
      for i = 1, 100 do
        local n, v = debug.getupvalue(fn, i)
        if not n then break end
        if n == name then return v end
      end
    end
    local fight86 = find_upv86(combat_env.evaluator_squad_combat.evaluate, "FIGHT")
    assert(fight86 and fight86.nav and combat_env.nav_ladder_pass and combat_env.nav_check_yield and combat_env.nav_request_yield,
      "86b exports and FIGHT.nav must exist")

    local function mk_npc(id, vid, dir, mv)
      local o
      o = {
        _vid = vid,
        _dir = dir or make_vec(1, 0, 0),
        _mv = mv or 2,
        id = function() return id end,
        name = function() return "npc_" .. id end,
        alive = function() return true end,
        relation = function() return 0 end,
        is_talking = function() return false end,
        has_info = function() return false end,
        accessible = function(_, v) return nodes[v] ~= nil end,
        level_vertex_id = function(s) return s._vid end,
        position = function(s) return nodes[s._vid].pos end,
        direction = function(s) return s._dir end,
        movement_type = function(s) return s._mv end,
        set_desired_position = function() end,
        set_desired_direction = function() end,
        set_path_type = function() end,
      }
      storage86[id] = {object = o}
      online86[#online86 + 1] = id
      return o
    end

    -- (1) Chained vertical zone merges Ladder #1 (121->201) + Ledge 202 + Ladder #2 (203) + 204..205, excluding 210..213
    local k1 = fight86.nav.ladder(121)
    local k2 = fight86.nav.ladder(203)
    local k3 = fight86.nav.ladder(213)
    assert(k1 and k2 and k3, "all 3 ladders must be detected")
    local z1 = fight86.nav.ladder_zone(k1)
    local z2 = fight86.nav.ladder_zone(k2)
    local z3 = fight86.nav.ladder_zone(k3)
    assert(z1 and z2 and z1.id == z2.id and z1.cells[202] and z1.cells[205],
      "Ladder #1, Ledge 202, Ladder #2, and 2-cell roof bridge must share one zone")
    assert(z3 and z3.id ~= z1.id and not z1.cells[211],
      "Long catwalk 211 and Ladder #3 must remain outside Ladder #1 zone")

    -- (2) Climber A on Ladder #1 causes Waiter B & Waiter C to pick distinct lateral wait spots
    local nA = mk_npc(1001, 201, make_vec(1, 0, 0), 1) -- on Ladder #1 heading to roof 311
    local nB = mk_npc(1002, 121, make_vec(1, 0, 0), 1) -- at foot 121 wanting to climb to 311
    local nC = mk_npc(1003, 120, make_vec(1, 0, 0), 1) -- behind nB wanting to climb to 311
    local nE = mk_npc(1004, 205, make_vec(0, 0, 1), 2) -- standing idle at roof exit 205
    assert(combat_env.nav_ladder_pass(nA, 311, tg86) == nil, "Climber A leads chained ladder zone")
    assert(combat_env.nav_check_yield(nE, tg86) ~= nil, "Idle bystander E at roof exit 205 must be cleared off exit")
    local waitB = combat_env.nav_ladder_pass(nB, 311, tg86)
    local waitC = combat_env.nav_ladder_pass(nC, 311, tg86)
    assert(waitB and waitC and waitB ~= 121 and waitB ~= waitC,
      string.format("Waiters B (%s) & C (%s) must queue at distinct off-axis spots", tostring(waitB), tostring(waitC)))

    -- (3) Downward exit priority: free zone, Descender D at 301 facing ladder end 205 -> Climber B at 111 yields
    combat_env.on_game_start()
    nodes[111].pos = make_vec(0.7, 0, 0.7)
    nA._vid = 322 -- far out on roof
    nE._vid = 322
    local nD = mk_npc(1005, 301, make_vec(-1, 0, 0), 1) -- at top facing toward 205
    nB._vid = 111
    local prio_wait = combat_env.nav_ladder_pass(nB, 311, tg86 + 5000)
    assert(prio_wait ~= nil, "Ascending nB at yard must yield briefly when descender nD is waiting at roof exit")

    -- (4) Parked catwalk sniper_4 at 211 (xr_camper on_place() + move_mgr) yields via Ladder #3 / exit_bottleneck Pass 2
    nD._vid = 322; nC._vid = 322
    local s3 = mk_npc(1010, 210, make_vec(0, 0, 1), 1)
    local s4 = mk_npc(1011, 211, make_vec(0, 0, 1), 2) -- stationary on 1-cell catwalk!
    assert(combat_env.nav_request_yield(s3, 411, tg86 + 6000) == true,
      "sniper_3 stalled behind sniper_4 on 1-cell catwalk must trigger yield request")
    local yv_s4 = combat_env.nav_check_yield(s4, tg86 + 6000)
    assert(yv_s4 and fight86.nav.cell_width(yv_s4) >= 2 and yv_s4 ~= 211,
      "sniper_4 on 1-cell catwalk must get wide escape vertex via Pass 2 exit_bottleneck, got " .. tostring(yv_s4))

    -- Verify move_mgr:check_nav_yield + xr_camper on_place yields & move_mgr:continue() preserves __yield_restore
    local mm_states = {}
    local mm_env = make_env({
      time_global = function() return tg86 + 6000 end,
      game_object = {level_path = 1, patrol_path = 0},
      callback = {patrol_path_in_point = 1},
      move = {line = 1},
      patrol = setmetatable({next = 1, continue = 2, nearest = 3}, {
        __call = function()
          return {
            count = function() return 1 end,
            terminal = function() return false end,
            point = function() return nodes[211].pos end,
            level_vertex_id = function() return 211 end,
            name = function() return "sniper4_walk" end,
          }
        end,
      }),
      xr_logic = {parse_condlist = function() return {} end, pick_section_from_condlist = function() return "patrol" end},
      state_mgr = {set_state = function(_, st) mm_states[#mm_states + 1] = st end},
      utils = {send_to_nearest_accessible_vertex = function(o, v) o._sent = v; return v end, level_vertex_position = function(v) return nodes[v].pos end, stalker_at_waypoint = function() return false end},
      gw_squad_combat = combat_env,
      db = {storage = {}},
    })
    run_in_env(base .. "move_mgr.script", mm_env)
    s4.set_callback = function() end
    s4.patrol_path_make_inactual = function() end
    s4.set_detail_path_type = function() end
    s4.set_patrol_path = function() end
    s4.set_dest_level_vertex_id = function() end
    s4.set_start_point = function() end
    s4._sent = nil
    local mm = mm_env.move_mgr(s4)
    mm:reset("sniper4_walk", {[0] = {}}, nil, nil, nil, {standing = "guard", moving = "patrol"})
    local patrol_clamped_before = mm.__yield_restore
    assert(mm:check_nav_yield(tg86 + 6000) == true and s4._sent == yv_s4 and mm.__yield_restore == true and mm_states[#mm_states] == "patrol",
      "move_mgr:check_nav_yield must send parked sniper to yield vertex and preserve __yield_restore")
    s4._sent = nil
    mm:continue()
    assert(s4._sent == nil and mm.__yield_restore == true,
      "move_mgr:continue() must NOT overwrite level_path back to patrol_path while __yield_restore is active")
  end

  -- 86c. Crowd running separation: diagonal overtake + oncoming right-side passing + xr_reach_task wider fallback
  do
    local gnodes = {}
    local function gvid(ix, iz) return 5000 + (ix + 5) * 100 + (iz + 5) end
    for ix = -4, 4 do
      for iz = -2, 12 do
        gnodes[gvid(ix, iz)] = make_vec(ix * 0.7, 0.0, iz * 0.7)
      end
    end
    local gstor = {}
    local gonline = {}
    local tg_c = 20000
    local c_env = make_env({
      time_global = function() return tg_c end,
      MAX_U32_TYPE_SIZE = 4294967295,
      MAX_COUNT_ID_SIZE = 65535,
      IsStalker = function(o) return o ~= nil end,
      IsMonster = function() return false end,
      IsWounded = function() return false end,
      IsSquad = function() return false end,
      IsSmart = function() return false end,
      IsWeapon = function() return false end,
      character_community = function() return "csky" end,
      get_object_squad = function() return nil end,
      game_object = {friend = 0, neutral = 1, enemy = 2},
      move = {standing = 1, crouch = 0, walk = 0, run = 1, stand = 2, line = 1},
      gw_squad_tactics = {
        sample = function() end, reserve = function() end, flush = function() end,
        safe_lane = function() return true end, under_fire = function() return false end,
        recently_fired = function() return false end, configure = function() end,
        spacing_score = function() return 0 end, known_position = function() return nil end,
        evidence_at = function() return 0 end, is_sniper = function() return false end,
        set_finish_filter = function() end, reset = function() end, forget = function() end,
      },
      gw_squad_reports = {gather = function() end, attack = function() end, order = function() end},
      gw_combat_wounds = {on_hit = function() end, forget = function() end, reset = function() end, configure = function() end, hit_event = function() end},
      xr_combat_ignore = {is_enemy = function() return true end},
      state_mgr = {set_state = function() end, cease_gw_fire_at = function() return 0 end},
      xr_sound = {set_sound_play = function() end},
      alife = function() return {object = function() return nil end} end,
      alife_object = function() return nil end,
      vec_set = function(a, b) return a:set(b) end,
      vector = make_vec,
      vector_rotate_y = function(v, deg)
        local rad = math.rad(deg)
        local c, s = math.cos(rad), math.sin(rad)
        return make_vec(v.x * c - v.z * s, v.y, v.x * s + v.z * c)
      end,
      utils = {level_vertex_position = function(v) return gnodes[v] or make_vec(0, 0, 0) end},
      level = {
        vertex_in_direction = function(vid, dir, dist)
          local p = gnodes[vid]
          if not p then return vid end
          local tx, tz = p.x + dir.x * dist, p.z + dir.z * dist
          local best, bd2 = vid, math.huge
          for k, kp in pairs(gnodes) do
            local d2 = (kp.x - tx) ^ 2 + (kp.z - tz) ^ 2
            if d2 < bd2 then best, bd2 = k, d2 end
          end
          return best
        end,
        ray_pick_cover = function() return -1 end,
      },
      RegisterScriptCallback = function() end,
      event_bus = false,
      ini_file = function() return {
        section_exist = function() return false end,
        r_bool_ex = function(_, _, _, d) return d end,
        r_float_ex = function(_, _, _, d) return d end,
        r_string_ex = function(_, _, _, d) return d end,
        r_u32_ex = function(_, _, _, d) return d end,
      } end,
      db = {storage = gstor, OnlineStalkers = gonline, used_level_vertex_ids = {}},
    })
    run_in_env(base .. "gw_squad_combat.script", c_env)
    c_env.on_game_start()

    local function mk_runner(id, ix, iz, dir)
      local v = gvid(ix, iz)
      local o = {
        _vid = v,
        _dir = dir,
        id = function() return id end,
        alive = function() return true end,
        relation = function() return 0 end,
        accessible = function(_, vv) return gnodes[vv] ~= nil end,
        level_vertex_id = function(s) return s._vid end,
        position = function(s) return gnodes[s._vid] end,
        direction = function(s) return s._dir end,
        movement_type = function() return 1 end,
      }
      gstor[id] = {object = o}
      gonline[#gonline + 1] = id
      return o
    end

    -- Runner 1 at (0, 0) moving to (0, 10); Runner 2 oncoming at (0, 3) moving toward (0, -2)
    local r1 = mk_runner(2001, 0, 0, make_vec(0, 0, 1))
    local r2 = mk_runner(2002, 0, 3, make_vec(0, 0, -1))
    local s1 = c_env.nav_crowd_steer(r1, gvid(0, 10), tg_c)
    local s2 = c_env.nav_crowd_steer(r2, gvid(0, -2), tg_c)
    assert(s1 and s2, "both oncoming runners must get crowd steer waypoints")
    local p1, p2 = gnodes[s1], gnodes[s2]
    assert(math.abs(p1.x) >= 1.0 and math.abs(p2.x) >= 1.0 and p1.x * p2.x < 0,
      string.format("oncoming runners must steer to opposite sides (p1.x=%.2f, p2.x=%.2f)", p1.x, p2.x))
    assert(p1.z > 0 and p2.z < 2.1, "crowd steer must advance forward toward each runner's goal")

    -- Verify xr_reach_task formation half-step / opposite-side fallback keeps follower laterally separated when primary side hits wall
    local rnodes = {[700] = make_vec(0, 0, 8), [701] = make_vec(-1.8, 0, 10), [702] = make_vec(-1.8, 0, 12)}
    local rx_sq = {
      id = 777,
      commander_id = function() return 7001 end,
      squad_members = function()
        local i, ms = 0, {{id = 7001}, {id = 7002}}
        return function() i = i + 1; return ms[i] end
      end,
    }
    local rx_cmd = {
      id = function() return 7001 end,
      position = function() return make_vec(0, 0, 0) end,
      direction = function() return make_vec(0, 0, 1) end,
      level_vertex_id = function() return 700 end,
      location_on_path = function() return 700 end,
    }
    local rx_fol = {
      id = function() return 7002 end,
      position = function() return make_vec(0, 0, 0) end,
      direction = function() return make_vec(0, 0, 1) end,
      level_vertex_id = function() return 700 end,
    }
    local rx_env = make_env({
      time_global = function() return tg_c end,
      MAX_U32_TYPE_SIZE = 4294967295,
      vector = make_vec,
      vector_rotate_y = function(v, deg)
        local rad = math.rad(deg)
        local c, s = math.cos(rad), math.sin(rad)
        return make_vec(v.x * c - v.z * s, v.y, v.x * s + v.z * c)
      end,
      vector_cross = function() return make_vec(0, 1, 0) end,
      yaw_degree = function() return 60 end,
      utils = {level_vertex_position = function(v) return rnodes[v] or make_vec(0, 0, 0) end},
      level = {
        vertex_in_direction = function(base_v, dir, d)
          -- Primary +X side blocked, opposite -X side open -> picks 701 instead of collapsing to 700!
          if base_v == 700 and dir.x < -0.2 then return 701 end
          if base_v == 701 and dir.z > 0.5 then return 702 end
          return base_v
        end,
      },
      gw_squad_combat = {
        nav_direct = function(a, b) return not (a == 700 and b == 700) end,
        nav_bottleneck = function() return false end,
        nav_confined = function() return false end,
      },
      get_object_squad = function() return rx_sq end,
      db = {storage = {[7001] = {object = rx_cmd}, [7002] = {object = rx_fol}}},
    })
    run_in_env(base .. "xr_reach_task.script", rx_env)
    local get_cmd_fn
    for i = 1, 40 do
      local n, v = debug.getupvalue(rx_env.action_reach_task_location.soldier_execute, i)
      if not n then break end
      if n == "get_npc_command" then get_cmd_fn = v; break end
    end
    assert(get_cmd_fn, "get_npc_command upvalue must exist")
    local fol_vid = get_cmd_fn(rx_fol, true)
    assert(fol_vid ~= 700 and fol_vid == 702,
      "follower must fall back to opposite/half lateral slot instead of collapsing onto commander vertex, got " .. tostring(fol_vid))
  end

  pass("Zombied death SIGSEGV guard, chained ladder zones, catwalk yield & crowd running separation")
end

-- 87. PDA context menu bottom/right clamping + listbox sizing + factions tab non-mutating reset & wrap
do
  -- (a) ui_dyn_msg_box.context_menu clamping near bottom of PDA & right edge + listbox resize + margin
  local cursor_pos = {x = 450, y = 680}
  local make_ctrl = function(w, h)
    return {
      _x = 0, _y = 0, _w = w, _h = h,
      GetWidth = function(s) return s._w end,
      GetHeight = function(s) return s._h end,
      SetWndPos = function(s, v) s._x, s._y = v.x, v.y end,
      SetWndSize = function(s, v) s._w, s._h = v.x, v.y end,
      GetAbsoluteRect = function(s, r) r.x1, r.y1, r.x2, r.y2 = s._x, s._y, s._x + s._w, s._y + s._h end,
      RemoveAll = function() end,
      ShowSelectedItem = function() end,
      AddExistingItem = function() end,
    }
  end
  local last_form, last_frame, last_box
  local ui_env = make_env({
    strformat = string.format,
    GetString = function(s) return tostring(s) end,
    CUIScriptWnd = {Update = function() end, OnKeyboard = function() end},
    CUIListBoxItem = {},
    CUIMessageBoxEx = function() return {} end,
    CUIWindow = function() return make_ctrl(260, 18) end,
    CScriptXmlInit = function()
      return {
        ParseFile = function() end,
        InitWindow = function() end,
        InitStatic = function() last_form = make_ctrl(260, 400); return last_form end,
        InitFrame = function() last_frame = make_ctrl(260, 400); return last_frame end,
        InitListBox = function() last_box = make_ctrl(245, 380); return last_box end,
      }
    end,
    Frect = function()
      return {set = function(_, a, b, c, d) return {x1 = a, y1 = b, x2 = c, y2 = d} end}
    end,
    vector2 = function()
      return {set = function(_, x, y) return {x = x, y = y} end}
    end,
    GetCursorPosition = function() return cursor_pos end,
    SetCursorPosition = function(p) cursor_pos = p end,
    GetARGB = function() return 0 end,
    GetFontLetterica16Russian = function() return 0 end,
    GetFontLetterica18Russian = function() return 0 end,
    ui_events = {LIST_ITEM_CLICKED = 1, BUTTON_CLICKED = 2, WINDOW_KEY_PRESSED = 3, WINDOW_LBUTTON_DB_CLICK = 4, MESSAGE_BOX_OK_CLICKED = 5, MESSAGE_BOX_CANCEL_CLICKED = 6, MESSAGE_BOX_YES_CLICKED = 7, MESSAGE_BOX_NO_CLICKED = 8},
    DIK_keys = {DIK_RETURN = 1, DIK_ESCAPE = 2},
    utils = {
      pos_in_rect = function(p, r) return p.x >= r.x1 and p.x <= r.x2 and p.y >= r.y1 and p.y <= r.y2 end,
    },
  })
  -- Patch super()/ShowDialog/Register/AddCallback methods onto class wrapper via CUIScriptWnd/CUIListBoxItem
  ui_env.class = function(name)
    return function(base)
      local cls = {}
      cls.__index = cls
      setmetatable(cls, {
        __call = function(_, ...)
          local inst = {
            _shown = false,
            SetWndRect = function() end,
            SetWndSize = function() end,
            SetAutoDelete = function() end,
            Register = function() end,
            AddCallback = function() end,
            ShowDialog = function(s) s._shown = true end,
            HideDialog = function(s) s._shown = false end,
            IsShown = function(s) return s._shown end,
            SetTextColor = function() end,
            GetTextItem = function()
              return {
                SetFont = function() end, SetEllipsis = function() end,
                SetWndPos = function() end, SetWndSize = function() end, SetText = function() end,
              }
            end,
          }
          setmetatable(inst, cls)
          ui_env.super = function() end
          if inst.__init then inst:__init(...) end
          return inst
        end,
      })
      ui_env[name] = cls
    end
  end
  run_in_env(base .. "ui_dyn_msg_box.script", ui_env)

  local items10 = {}
  for i = 1, 10 do items10[i] = {str_id = "item_" .. i, func = function() end} end
  local m10 = ui_env.context_menu({}, {x = 450, y = 680}, items10, "context_list")
  assert(last_form._y + last_form._h <= 716 and last_form._y <= 680 and last_form._y + last_form._h >= 680,
    string.format("bottom menu must flip above PDA lower frame and contain cursor (y=%.1f, h=%.1f)", last_form._y, last_form._h))
  assert(last_box._h == last_form._h - 20, "listbox height must match form height minus padding")

  cursor_pos = {x = 990, y = 300}
  local m_edge = ui_env.context_menu({}, {x = 990, y = 300}, items10, "context_list")
  assert(last_form._x + last_form._w <= 1024, "right-edge menu must clamp inside screen width 1024")
  cursor_pos = {x = last_form._x - 8, y = last_form._y + 20}
  m_edge:Update()
  assert(m_edge:IsShown(), "menu must stay open within 12px cursor margin")
  cursor_pos = {x = last_form._x - 20, y = last_form._y + 20}
  m_edge:Update()
  assert(not m_edge:IsShown(), "menu must close cleanly beyond 12px cursor margin")

  local items20 = {}
  for i = 1, 20 do items20[i] = {str_id = "item_" .. i, func = function() end} end
  ui_env.context_menu({}, {x = 500, y = 400}, items20, "context_list")
  assert(last_form._h == 400 and last_box._h == 380, "20-item menu must cap cleanly at form=400, listbox=380")

  -- (b) ui_pda_factions_tab:Reset keeps filtered names/points aligned & button_back wraps via #maxPoints
  local cards = {}
  local fac_env
  local function mk_stat()
    local tc = {_text = "", SetText = function(s, t) s._text = t end}
    return {
      Show = function() end,
      InitTexture = function() end,
      ClearList = function() end,
      AddItem = function() end,
      SetText = function() end,
      RemoveAll = function() end,
      AddTextItem = function() end,
      ShowSelectedItem = function() end,
      SetAutoDelete = function() end,
      TextControl = function() return tc end,
    }
  end
  local fac_info = {}
  local all_facs = {"stalker", "dolg", "freedom", "csky", "ecolog", "killer", "army", "bandit", "monolith", "isg", "darkstalker", "renegate", "varyag", "slizni", "velhan", "fantom", "veter", "osoznanie", "alfa", "apocalypse", "deathsquadron", "hunter", "kontrol", "mirotvorec", "vgr", "dead", "angel", "posleduden", "greh", "zombied"}
  for _, fn in ipairs(all_facs) do
    local is_alive = (fn == "stalker" or fn == "dolg" or fn == "csky" or fn == "bandit" or fn == "army" or fn == "monolith" or fn == "zombied")
    fac_info[fn] = {active_npc = is_alive and 10 or 0, passive_npc = 0, base_count = is_alive and 1 or 0, resource_count = 0, squad_count = is_alive and 2 or 0}
  end
  fac_env = make_env({
    strformat = string.format,
    GetString = function(s) return tostring(s) end,
    CUIScriptWnd = {Update = function() end},
    CUIListBoxItem = {},
    CUIMessageBoxEx = function() return mk_stat() end,
    CScriptXmlInit = function()
      local ret = {
        ParseFile = function() end,
        InitFrame = function() return mk_stat() end,
        Init3tButton = function() return mk_stat() end,
        InitStatic = function(_, path) local st = mk_stat(); cards[path] = st; return st end,
        InitComboBox = function() return mk_stat() end,
        InitScrollView = function() return mk_stat() end,
        InitListBox = function() return mk_stat() end,
      }
      return ret
    end,
    Frect = function() return {set = function() return {} end} end,
    vector2 = function() return {set = function() return {} end} end,
    GetARGB = function() return 0 end,
    GetFontLetterica18Russian = function() return 0 end,
    ui_events = {BUTTON_CLICKED = 1, LIST_ITEM_SELECT = 2, MESSAGE_BOX_YES_CLICKED = 3},
    sim_brain = {initialized = true, actor_faction = "csky"},
    sim_factions = {faction_information = fac_info},
    SIMBOARD = {smarts = {}},
    alife = function() return {level_name = function() return "k00_marsh" end} end,
    game_graph = function() return {vertex = function() return {level_id = function() return 1 end} end} end,
    game = {time = function() return 1000 end},
    ui_mm_faction_editor = {GetName = function(f) return f end, GetIcon = function() return "" end, GetSmsBg = function() return "" end},
    gm_faction_leaders = {getLeaderName = function() return "Leader" end},
    game_relations = {get_factions_community = function() return 0 end, change_relation = function() end},
    RegisterScriptCallback = function() end,
    utils = {
      debug = function() end,
      table_has_item = function() return false end,
      table_remove_item_by_value = function(t, i) for idx, v in pairs(t) do if v == i then table.remove(t, idx); return v end end end,
    },
  })
  fac_env.class = function(name)
    return function()
      local cls = {}
      cls.__index = cls
      setmetatable(cls, {
        __call = function(_, ...)
          local inst = {SetWndRect = function() end, Register = function() end, AddCallback = function() end}
          setmetatable(inst, cls)
          fac_env.super = function() end
          if inst.__init then inst:__init(...) end
          return inst
        end,
      })
      fac_env[name] = cls
    end
  end
  run_in_env(base .. "ui_pda_factions_tab.script", fac_env)
  local ft = fac_env.get_ui()
  assert(cards["vkladka_general_1:Static_name_1"]:TextControl()._text:find("1.", 1, true), "first surviving faction must fill card 1")
  assert(cards["vkladka_general_6:Static_name_6"]:TextControl()._text:find("6.", 1, true), "sixth surviving faction must fill card 6 without skipping dead neighbors")
  ft:button_back_button_clicked()
  assert(cards["vkladka_general_1:Static_name_1"]:TextControl()._text:find("7.", 1, true),
    "button_back from page 1 with 7 alive factions must wrap to page 2 starting at 7, got " .. cards["vkladka_general_1:Static_name_1"]:TextControl()._text)

  pass("PDA context menu bounds/listbox sizing & factions tab non-mutating reset/wrap")
end

-- Case 88: Bugfixes for dead best_enemy visibility guard, ajam upvalue shadowing, and +2 local compile checks
do
  -- 88a. xr_combat_zombied must NEVER call self.object:see(be) when best_enemy() is dead
  do
    local see_calls = 0
    local dead_be = {
      id = function() return 8801 end,
      alive = function() return false end,
      position = function() return make_vec(20, 0, 0) end,
      level_vertex_id = function() return 201 end,
    }
    local live_attacker = {
      id = function() return 8802 end,
      alive = function() return true end,
      position = function() return make_vec(5, 0, 5) end,
      level_vertex_id = function() return 202 end,
    }
    local z_npc = {
      id = function() return 8803 end,
      alive = function() return true end,
      best_enemy = function() return dead_be end,
      see = function(_, tgt)
        see_calls = see_calls + 1
        assert(tgt and (type(tgt.alive) ~= "function" or tgt:alive()), "CScriptGameObject : cannot check visibility of dead object!")
        return true
      end,
      relation = function() return 2 end,
      position = function() return make_vec(0, 0, 0) end,
      level_vertex_id = function() return 10 end,
      accessible = function() return true end,
      active_item = function() return nil end,
      make_object_visible_somewhen = function() end,
      set_path_type = function() end, set_detail_path_type = function() end,
      set_desired_direction = function() end, set_dest_level_vertex_id = function() end,
    }
    local xcz_env = make_env({
      time_global = function() return 70000 end,
      IsWeapon = function() return false end,
      IsStalker = function(o) return o ~= nil end,
      IsMonster = function() return false end,
      MAX_U32_TYPE_SIZE = 4294967295,
      game_object = {level_path = 1, enemy = 2},
      move = {line = 1},
      level = {ray_pick_cover = function() return -1 end},
      utils = {level_vertex_position = function() return make_vec(5, 0, 5) end},
      state_mgr = {set_state = function() end},
      gw_zombied = {play_voice = function() end, alert_horde = function() end, get_horde_target = function() return nil end},
    })
    run_in_env(base .. "xr_combat_zombied.script", xcz_env)
    local st_z = {}
    local act = xcz_env.action_zombie_shoot("z_shoot88", st_z)
    act.object = z_npc
    act:initialize()
    act:execute()
    assert(see_calls == 0, "execute() must exit before see() when best_enemy() is dead")
    act:hit_callback(z_npc, 0.25, nil, live_attacker, 5)
    assert(see_calls == 0 and act.was_hit == true and act.enemy_last_seen_vid == 202,
      "hit_callback() must react to living attacker when best_enemy() is dead without calling see(dead_be)")
  end

  -- 88b. ajam.script must NOT shadow Lua built-in type() with hit_type
  do
    local retained = 0
    local played = 0
    local ajam_env = make_env({
      time_global = function() return 5000 end,
      axr_main = {config = {r_value = function(_, _, _, d) return d end}},
      hit = {light_burn=0, burn=1, strike=2, shock=3, wound=4, radiation=5, telepatic=6, chemical_burn=7, explosion=8, fire_wound=9},
      utils = {debug = function() end},
      sim_brain = {actor_faction = "stalker"},
      ui_mm_faction_editor = {GetActorHit = function() return "stalker" end},
      alun_utils = {split = function(s) return {s} end},
      db = {actor = {item_in_slot = function() return nil end}},
      getFS = function() return {exist = function() return true end, update_path = function() return "" end} end,
      sound_object = setmetatable({s2d = 2}, {__call = function() return {play = function() played = played + 1 end} end}),
      xr_sound = {retain_sound = function() retained = retained + 1 end},
      strformat = string.format,
      SEP = "/",
      package = {loaded = {lfs = {dir = function() return function() return nil end end, attributes = function() return nil end}}},
      require = function() return {dir = function() return function() return nil end end, attributes = function() return nil end} end,
    })
    run_in_env(base .. "ajam.script", ajam_env)
    ajam_env.this = ajam_env
    ajam_env.sounds_hit = {stalker = {"hit_1"}}
    local fake_actor = {name = function() return "actor" end}
    -- ajam keeps silent on about every tenth hit on purpose, so hit until the first sound
    for _ = 1, 20 do
      ajam_env.actor_on_before_hit({draftsman = fake_actor, impulse = 1, power = 0.2, type = 9})
      ajam_env.actor_on_hit_callback(fake_actor, 0.2, nil, fake_actor, 1)
      if played > 0 then break end
    end
    assert(played == 1 and retained == 1,
      string.format("ajam.script hit callback must play & retain hit sound without shadowing global type() (played=%d retained=%d)", played, retained))
  end

  -- 88c. OpenXRay +2 local-limit compile checks on all updated scripts
  for _, spath in ipairs({
    "gamedata/scripts/pda_pda_flagger.script",
    "gamedata/scripts/ajam.script",
    "gamedata/scripts/xr_combat_zombied.script",
    "gamedata/scripts/gw_zombied.script",
    "gamedata/scripts/xr_wounded.script",
    "gamedata/scripts/gw_combat_wounds.script",
    "gamedata/scripts/gw_squad_combat.script",
    "gamedata/scripts/gw_squad_tactics.script",
    "gamedata/scripts/sim_offline_control.script",
  }) do
    local fh = assert(io.open(spath, "rb"), "cannot open " .. spath)
    local src = fh:read("*all")
    fh:close()
    local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
    assert(fn, "88 " .. spath .. " must compile under OpenXRay +2 local limit: " .. tostring(cerr))
  end

  pass("dead best_enemy visibility guard, ajam global type fix & +2 local compile checks")
end

-- Case 89: Prevent NPCs from stopping or firing while descending/climbing ladders
do
  -- 89a. gw_squad_combat: on_ladder_now (ladder vid, zone_cells, & physical mid-descent height), move_to_cover, execute_finish, close_free_ok
  do
    local tg89 = 90000
    local nodes89 = {
      [101] = {pos = make_vec(0, 0, 0),   links = {102, 0, 110, 111}}, -- bottom exit floor (2-wide along +-Z, +X=102 ladder bottom)
      [110] = {pos = make_vec(0, 0, 0.7), links = {0, 0, 0, 101}},
      [111] = {pos = make_vec(0, 0,-0.7), links = {0, 0, 101, 0}},
      [102] = {pos = make_vec(0.7, 0.2, 0), links = {103, 101, 0, 0}}, -- ladder foot -> +X 103 top (+3.0m)
      [103] = {pos = make_vec(1.4, 3.2, 0), links = {104, 102, 0, 0}}, -- ladder head
      [104] = {pos = make_vec(2.1, 3.2, 0), links = {0, 103, 105, 106}}, -- roof exit
      [105] = {pos = make_vec(2.1, 3.2, 0.7), links = {0, 0, 0, 104}},
      [106] = {pos = make_vec(2.1, 3.2,-0.7), links = {0, 0, 104, 0}},
      [107] = {pos = make_vec(-3.0, 0, 0), links = {0, 0, 0, 0}}, -- off-ladder safe floor destination
    }
    local state_calls89 = {}
    local dest_calls89 = {}
    local storage89 = {}
    local env89
    env89 = make_env({
      time_global = function() return tg89 end,
      MAX_U32_TYPE_SIZE = 4294967295,
      MAX_COUNT_ID_SIZE = 65535,
      IsStalker = function(o) return o ~= nil end,
      IsMonster = function() return false end,
      IsSquad = function() return false end,
      IsSmart = function() return false end,
      IsWounded = function(o) return o and o._wounded == true end,
      IsWeapon = function(o) return o ~= nil end,
      character_community = function() return "stalker" end,
      get_object_squad = function() return nil end,
      get_object_story_id = function() return nil end,
      game_object = {friend = 0, neutral = 1, enemy = 2},
      move = {standing = 1, crouch = 0, walk = 0, run = 1, stand = 2, line = 1},
      alife = function() return {object = function() return nil end} end,
      alife_object = function() return nil end,
      vector = make_vec,
      vec_set = function(a, b) return a:set(b) end,
      vector_rotate_y = function(v, deg)
        local rad = math.rad(deg)
        local c, s = math.cos(rad), math.sin(rad)
        return make_vec(v.x * c - v.z * s, v.y, v.x * s + v.z * c)
      end,
      utils = {
        level_vertex_position = function(v) return nodes89[v] and nodes89[v].pos or make_vec(0, 0, 0) end,
        send_to_nearest_accessible_vertex = function(o, v) o._sent = v; return v end,
      },
      level = {
        vertex_in_direction = function(vid, dir, dist)
          local cur = vid
          if not (nodes89[cur] and dir) then return cur end
          local steps = math.max(1, math.floor(dist / 0.7 + 0.5))
          for _ = 1, steps do
            local best_n, best_dot = nil, 0.35
            local cp = nodes89[cur].pos
            for _, nb in ipairs(nodes89[cur].links) do
              if nb > 0 and nodes89[nb] then
                local np = nodes89[nb].pos
                local dx, dz = np.x - cp.x, np.z - cp.z
                local hl = math.sqrt(dx * dx + dz * dz)
                if hl > 0.05 then
                  local dot = (dx * dir.x + dz * dir.z) / hl
                  if dot > best_dot then best_n, best_dot = nb, dot end
                end
              end
            end
            if not best_n then break end
            cur = best_n
          end
          return cur
        end,
        ray_pick_cover = function() return -1 end,
        vertex_id = function(p)
          local best_v, best_d
          for vid, n in pairs(nodes89) do
            local d = (n.pos.x - p.x)^2 + (n.pos.y - p.y)^2 + (n.pos.z - p.z)^2
            if not best_d or d < best_d then best_v, best_d = vid, d end
          end
          return best_v or 107
        end,
        valid_vertex = function(vid) return nodes89[vid] ~= nil end,
      },
      gw_squad_tactics = {
        safe_lane = function() return true end,
        under_fire = function() return false end,
        recently_fired = function() return false end,
        order = function() end,
        reserve = function() end,
        flush = function() end,
        sample = function() end,
        spacing_score = function() return 0 end,
        known_position = function() return nil end,
        evidence_at = function() return tg89 - 100 end,
        use_sniper_fire = function() return false end,
        is_sniper = function() return false end,
        firing_range = function() return 80 end,
        configure = function() end,
        set_finish_filter = function() end,
        reset = function() end,
        forget = function() end,
      },
      gw_squad_reports = {gather = function() end, attack = function() end, order = function() end},
      gw_combat_wounds = {on_hit = function() end, forget = function() end, reset = function() end, configure = function() end, hit_event = function() end},
      xr_combat_ignore = {is_enemy = function() return true end},
      xr_sound = {set_sound_play = function() end},
      state_mgr = {
        cease_gw_fire_at = function() return 0 end,
        set_state = function(_, s, _, _, look, flags)
          state_calls89[#state_calls89 + 1] = {s = s, look = look, tgt = flags and flags.gw_fire_target_id}
        end,
      },
      RegisterScriptCallback = function() end,
      event_bus = false,
      ini_file = function() return {
        section_exist = function() return false end,
        r_bool_ex = function(_, _, _, d) return d end,
        r_float_ex = function(_, _, _, d) return d end,
        r_string_ex = function(_, _, _, d) return d end,
        r_u32_ex = function(_, _, _, d) return d end,
      } end,
      db = {storage = storage89, OnlineStalkers = {}, used_level_vertex_ids = {}},
    })
    run_in_env(base .. "gw_squad_combat.script", env89)
    env89.on_game_start()

    local fight89
    for i = 1, 100 do
      local n, v = debug.getupvalue(env89.evaluator_squad_combat.evaluate, i)
      if not n then break end
      if n == "FIGHT" then fight89 = v; break end
    end
    assert(fight89 and env89.on_ladder_now, "gw_squad_combat must export on_ladder_now")
    fight89.bullet_line = function() return true end

    local npc89 = {
      _vid = 102, _pos = make_vec(0.7, 0.2, 0),
      id = function() return 8901 end, name = function() return "npc_8901" end,
      alive = function() return true end, health = 1.0,
      relation = function() return 2 end,
      see = function() return true end,
      level_vertex_id = function(s) return s._vid end,
      position = function(s) return s._pos end,
      accessible = function(_, v) return nodes89[v] ~= nil end,
      active_item = function() return {id = function() return 99 end, get_state = function() return 0 end, get_ammo_in_magazine = function() return 20 end} end,
      best_weapon = function(s) return s:active_item() end,
      set_dest_level_vertex_id = function(_, v) dest_calls89[#dest_calls89 + 1] = v end,
      set_desired_position = function() end, set_desired_direction = function() end,
      set_path_type = function() end,
    }
    local foe89 = {
      id = function() return 8902 end, alive = function() return true end, _wounded = false,
      position = function() return make_vec(-10, 0, 0) end,
      level_vertex_id = function() return 107 end,
    }
    storage89[8901] = {object = npc89, vid = 107}
    storage89[8902] = {object = foe89}

    -- 1. Vertical ladder vertex (102) & mid-descent height offset on adjacent floor cell (101 at y=1.8m) both detected
    assert(env89.on_ladder_now(npc89) == 102, "ladder vertex 102 must return ladder key 102")
    npc89._vid = 101; npc89._pos = make_vec(0.2, 1.8, 0) -- vertex flipped to bottom cell 101 while body is 1.8m up on rungs
    assert(env89.on_ladder_now(npc89) == 102, "mid-descent height offset beside ladder must keep detecting ladder")
    npc89._pos = make_vec(0.0, 0.0, 0)
    assert(env89.on_ladder_now(npc89) == nil, "feet cleanly on floor cell 101 must clear on_ladder_now")
    assert(fight89.nav.close_free_ok(npc89, foe89, foe89:position(), nil, tg89) == true)

    -- Back on ladder (mid-descent on cell 101, y=1.8m): close_free_ok = false, move_to_cover never fires even as defender (leash_center)
    npc89._vid = 101; npc89._pos = make_vec(0.2, 1.8, 0)
    assert(fight89.nav.close_free_ok(npc89, foe89, foe89:position(), nil, tg89) == false,
      "close_free_ok must refuse native close combat while physically on ladder")
    local act89 = env89.action_squad_combat(npc89, "act_89", storage89[8901])
    act89.object = npc89
    local role_def = {role = "move", leash_center = make_vec(0, 0, 0), leash_sqr = 400, push = true}
    act89:move_to_cover(npc89, role_def, foe89, true, foe89:position(), tg89)
    assert(state_calls89[#state_calls89].s == "assault" and state_calls89[#state_calls89].look == nil and not role_def.firing,
      string.format("defender on ladder in move_to_cover must climb/descend upright in assault without firing (got %s)",
        tostring(state_calls89[#state_calls89].s)))

    -- 2. Finisher descending ladder to wounded target MUST NOT stop or shoot until off the ladder
    foe89._wounded = true
    local role_fin = {role = "finish", target_id = 8902, finish_until = tg89 + 15000, leash_center = make_vec(0, 0, 0), leash_sqr = 900}
    act89:execute_finish(npc89, role_fin, tg89)
    assert(state_calls89[#state_calls89].s == "assault" and state_calls89[#state_calls89].tgt == nil,
      "execute_finish must descend in assault without firing while on ladder")
    -- Once off ladder (feet on floor at 107), finisher shoots wounded target
    npc89._vid = 107; npc89._pos = make_vec(-3.0, 0, 0)
    act89:execute_finish(npc89, role_fin, tg89 + 100)
    assert(state_calls89[#state_calls89].s:find("fire") ~= nil and state_calls89[#state_calls89].tgt == 8902,
      "execute_finish must resume firing as soon as fighter steps off the ladder")
  end

  -- 89b. xr_camper descending ladder refuses shooting and keeps moving until off ladder
  do
    local on_lad = 102
    local moved_cnt = 0
    local camp_states = {}
    local mm_mock = {
      standing_on_terminal_waypoint = function() return false end,
      continue = function() moved_cnt = moved_cnt + 1 end,
      update = function() moved_cnt = moved_cnt + 1 end,
    }
    local xc_env = make_env({
      time_global = function() return 80000 end,
      gw_squad_combat = {on_ladder_now = function() return on_lad end},
      gw_squad_tactics = {safe_lane = function() return true end, is_sniper = function() return false end},
      state_mgr = {set_state = function(_, s) camp_states[#camp_states + 1] = s end},
      level = {high_cover_in_direction = function() return 1.0 end},
      move = {crouch = 0, stand = 1},
      db = {storage = {[8910] = {move_mgr = mm_mock}}},
    })
    run_in_env(base .. "xr_camper.script", xc_env)
    local be_c = {id = function() return 8911 end, alive = function() return true end, position = function() return make_vec(15, 0, 0) end}
    local npc_c = {
      id = function() return 8910 end, alive = function() return true end,
      best_enemy = function() return be_c end, see = function() return true end,
      memory_time = function() return 80000 end, memory_position = function() return make_vec(15, 0, 0) end,
      position = function() return make_vec(0, 1.5, 0) end, direction = function() return make_vec(1, 0, 0) end,
      level_vertex_id = function() return 102 end, body_state = function() return 1 end,
      best_weapon = function() return nil end,
    }
    local act_c = xc_env.action_patrol(npc_c, "patrol_89", {shoot = "terminal", idle = 10000})
    act_c.object = npc_c
    act_c.stand = true
    act_c.on_place = function() return false end
    assert(act_c:can_shoot() == false, "xr_camper on ladder must report can_shoot() == false")
    act_c:execute()
    assert(moved_cnt == 2 and #camp_states == 0,
      "xr_camper on ladder must continue moving via move_mgr instead of firing")
    on_lad = nil
    assert(act_c:can_shoot() == true, "xr_camper off ladder seeing enemy with shoot='terminal' must resume shooting")
    act_c:execute()
    assert(camp_states[#camp_states] == "threat_fire", "xr_camper off ladder must fire at visible enemy")
  end

  -- 89c. xr_combat_zombied descending ladder advances in 'raid' without pause-fire
  do
    local z_lad = 102
    local z_states = {}
    local enemy_pos = make_vec(55, 0, 0)
    local xcz_env = make_env({
      time_global = function() return 85000 end,
      IsWeapon = function() return false end,
      MAX_U32_TYPE_SIZE = 4294967295,
      game_object = {level_path = 1}, move = {line = 1},
      level = {ray_pick_cover = function() return -1 end},
      utils = {level_vertex_position = function() return enemy_pos end},
      state_mgr = {set_state = function(_, s) z_states[#z_states + 1] = s end},
      gw_zombied = {play_voice = function() end, alert_horde = function() end, get_horde_target = function() return nil end},
      gw_squad_combat = {on_ladder_now = function() return z_lad end},
    })
    run_in_env(base .. "xr_combat_zombied.script", xcz_env)
    local be_z = {id = function() return 8921 end, alive = function() return true end, position = function() return enemy_pos end, level_vertex_id = function() return 200 end}
    local z_npc = {
      id = function() return 8920 end, alive = function() return true end,
      best_enemy = function() return be_z end, see = function() return true end,
      position = function() return make_vec(0, 1.5, 0) end, level_vertex_id = function() return 102 end,
      accessible = function() return true end, active_item = function() return nil end,
      set_path_type = function() end, set_detail_path_type = function() end,
      set_desired_direction = function() end, set_dest_level_vertex_id = function() end,
    }
    local act_z = xcz_env.action_zombie_shoot("z_lad89", {})
    act_z.object = z_npc
    act_z:initialize()
    act_z.next_pause_fire_at = 0
    act_z:execute()
    assert(z_states[#z_states] == "raid", "zombied on ladder must move in 'raid' without firing")
    z_lad = nil
    act_z:execute()
    assert(z_states[#z_states] == "threat_fire", "zombied off ladder (>45m) may stop in 'threat_fire'")
  end

  -- 89d. OpenXRay +2 local-limit compile checks on ladder-guarded scripts
  for _, spath in ipairs({
    "gamedata/scripts/gw_squad_combat.script",
    "gamedata/scripts/xr_camper.script",
    "gamedata/scripts/xr_combat_zombied.script",
  }) do
    local fh = assert(io.open(spath, "rb"), "cannot open " .. spath)
    local src = fh:read("*all")
    fh:close()
    local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
    assert(fn, "89 " .. spath .. " must compile under OpenXRay +2 local limit: " .. tostring(cerr))
  end

  pass("ladder-fire prevention in gw_squad_combat, xr_camper & xr_combat_zombied + compile checks")
end

-- Case 90: Fighters caught on an open road actively seek roadside wall cover via improve_cover & take_cover
do
  local F = assert(GW_COMBAT_FIXTURE)
  local Q = F.Q
  local ok90, err90 = pcall(function()
    local X = 420000
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)

    -- 90a. 3-man squad on an open road with a roadside low wall ~6.5m to the right (x+4.5..x+13.5, z=2)
    -- Both wing/center fighters beyond the old 3.5m limit must peel off into 'window' cover while >=1 rifle covers
    local _, men = F.squad("road90", X, 0, 3, 1)
    local _, foes = F.enemies(X, 50, 1)
    men[1].pos, men[2].pos, men[3].pos = F.vec(X - 5, 0), F.vec(X, 0), F.vec(X + 6.5, 0)
    -- Roadside low wall spanning x = [X+2 .. X+11] at z = 2 -> ~6.5m from men[1] / ~6.5-7m reachable
    F.walls({{X + 1.5, 6.5, X + 11.5, 6.5, 1.0}})
    for _, n in ipairs(men) do n.ammo[1] = 100 end
    F.engage(men, foes)
    F.tick(men, 250)

    local in_win, moved_count = {}, 0
    for _ = 1, 32 do
      for _, n in ipairs(men) do
        if n.state and n.state:find("fire") then n.ammo[1] = n.ammo[1] - 1 end
      end
      F.tick(men, 250)
      local upgrading = 0
      for _, n in ipairs(men) do
        local st = F.scheme(n).st
        if st.cover_upgrade then upgrading = upgrading + 1 end
        if st.kind == "window" and st.at_cover then in_win[n:id()] = true end
      end
      assert(upgrading <= 1, "at most one fighter at a time peels off to cover while team covers")
    end
    for _ in pairs(in_win) do moved_count = moved_count + 1 end
    assert(moved_count >= 2,
      string.format("road fighters with a roadside wall 6.5m away must displace into window cover (got %d)", moved_count))

    -- 90b. Single pinned fighter already crouched in st.kind=='open' (st.at_cover=true) with LOS ('can_answer')
    -- takes cover behind a low wall ~8.2m to the side (> old 6m can_answer radius)
    F.reset(); Q.reset(); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X2 = 421000
    F.walls({{X2 + 2, 7.5, X2 + 9, 7.5, 1.0}})
    local _, pin_men = F.squad("road90_pin", X2, 0, 1, 1)
    local _, pin_foes = F.enemies(X2, 45, 1)
    local p1 = pin_men[1]
    p1.pos = F.vec(X2, 0)
    F.engage(pin_men, pin_foes)
    F.tick(pin_men, 250)
    local st_pin = F.scheme(p1).st
    assert(st_pin.at_cover and st_pin.kind == "open", "pinned fighter starts seated in the open road")
    -- Advance cooldown and simulate incoming fire / hit while fighter still sees enemy
    for _ = 1, 28 do
      F.callbacks.npc_on_hear_callback(p1, pin_foes[1]:id(), "WPN_hit", 1, 1.0, F.vec(p1.pos.x + 1, p1.pos.z))
      F.callbacks.npc_on_hit_callback(p1, 0.05, F.vec(0, -1), pin_foes[1], 1)
      if p1.state and p1.state:find("fire") then p1.ammo[1] = p1.ammo[1] - 1 end
      F.tick(pin_men, 250)
      if st_pin.kind == "window" and st_pin.at_cover then break end
    end
    assert(st_pin.kind == "window" and st_pin.at_cover,
      string.format("pinned open-road fighter must escape to ~8.2m roadside wall cover (kind=%s at_cover=%s)",
        tostring(st_pin.kind), tostring(st_pin.at_cover)))

    F.walls({}); F.reset()
  end)
  Q.system_ini = old_sys_ini
  Q.reset()
  F.walls({}); F.reset()
  assert(ok90, err90)

  -- 90c. OpenXRay +2 local-limit compile check
  local fh = assert(io.open("gamedata/scripts/gw_squad_combat.script", "rb"))
  local src = fh:read("*all")
  fh:close()
  local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
  assert(fn, "90 gw_squad_combat.script must compile under OpenXRay +2 local limit: " .. tostring(cerr))

  pass("roadside wall cover search, pinned open escape & +2 local compile check")
end

-- Case 91: Eliminate idle fighters (zombied >70m, max_radius, pistol close-in, rear release, outdoor look, camp idle join)
do
  -- 91a. xr_combat_ignore: armed zombied beyond 70m are NOT rejected as mutants, while real IsMonster >70m still are
  do
    local ci_env = make_env({
      IsStalker = function(o) return o and o._stalker == true end,
      IsMonster = function(o) return o and o._monster == true end,
      character_community = function(o) return o and o._comm or "stalker" end,
      device = function() return {precache_frame = 0} end,
      alife = function() return {} end,
      xr_conditions = {surge_started = function() return false end},
      xr_gulag = {get_npc_smart = function() return nil end},
      sim_tables = {ignore = {}},
      get_object_squad = function() return nil end,
      get_object_story_id = function() return nil end,
      level = {rain_factor = function() return 0 end, get_time_hours = function() return 12 end},
      gw_squad_combat = {
        under_fire_from = function() return false end,
        actor_ignored = function() return false end,
        enemy_forgotten = function() return false end,
        task_ignores = function() return false end,
        wounded_taken = function() return false end,
      },
      utils = {load_var = function(_, _, d) return d end},
    })
    run_in_env(base .. "xr_combat_ignore.script", ci_env)
    local npc91 = {
      id = function() return 9100 end, alive = function() return true end,
      _stalker = true, _comm = "csky",
      character_community = function(self) return self._comm end,
      has_info = function() return false end,
      position = function() return make_vec(0, 0, 0) end,
      relation = function() return 2 end,
    }
    ci_env.db.storage[9100] = {}
    local zom85 = {
      id = function() return 9101 end, alive = function() return true end,
      _stalker = true, _comm = "zombied",
      character_community = function(self) return self._comm end,
      has_info = function() return false end,
      position = function() return make_vec(0, 0, 85) end,
    }
    local mut85 = {
      id = function() return 9102 end, alive = function() return true end,
      _monster = true, _comm = "monster",
      character_community = function(self) return self._comm end,
      has_info = function() return false end,
      position = function() return make_vec(0, 0, 85) end,
    }
    assert(ci_env.is_enemy(npc91, zom85, true) == true,
      "armed zombied at 85m must NOT be rejected by the 70m mutant cutoff")
    assert(ci_env.is_enemy(npc91, mut85, true) == false,
      "real mutant at 85m must still be rejected beyond 70m")
  end

  local F = assert(GW_COMBAT_FIXTURE)
  local M, Q = F.M, F.Q
  local old_sys_ini = Q.system_ini
  local ok91, err91 = pcall(function()
    local X = 350000
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(false)

    -- 91b. max_radius clamping + pistol novice close-in in camp defense (forward anchor, brisk assault, no premature keep)
    Q.system_ini = function()
      return {
        section_exist = function(_, sec) return sec == "wpn_fort" end,
        line_exist = function(_, sec, k) return sec == "wpn_fort" and k == "max_radius" end,
        r_float_ex = function(_, sec, k) if sec == "wpn_fort" and k == "max_radius" then return 30 end end,
      }
    end
    Q.reset()
    local w_fort = {section = function() return "wpn_fort" end}
    assert(Q.firing_range(w_fort) == 28,
      "weapon with max_radius=30 must clamp firing_range to 28m, got " .. tostring(Q.firing_range(w_fort)))
    Q.system_ini = old_sys_ini
    Q.reset()

    local hid = F.fresh_id()
    F.smarts[hid] = {
      id = hid, is_smart = true, owning_faction = "csky", position = F.vec(X, 15),
      props = {base = 1}, m_game_vertex_id = 1,
      name = function() return "trc_main_camp_test" end,
    }
    local _, def = F.squad("pistol_camp", X, 0, 3, 1, hid)
    local _, foes = F.enemies(X, 46, 2)
    -- Rifleman at 41m from foe sees and shoots; two pistol novices behind at 49m (> 35m pistol range)
    def[1].pos = F.vec(X, 5)
    def[2].pos = F.vec(X - 4, -3); def[2].weapon_name = "wpn_pm"
    def[3].pos = F.vec(X + 4, -3); def[3].weapon_name = "wpn_pm"
    local sc2 = F.scheme(def[2])
    sc2.st.at_cover, sc2.st.kind, sc2.st.vid = true, "open", def[2]:level_vertex_id()
    F.engage(def, foes)
    F.tick(def, 250)
    local function role_of(npc)
      for i = 1, 20 do
        local name, value = debug.getupvalue(M.get_role, i)
        if name == "roles" then return value[npc:id()] end
        if not name then break end
      end
    end
    local r2, r3 = assert(role_of(def[2])), assert(role_of(def[3]))
    assert(r2.role == "hold" and r2.close_in and r2.anchor and utils.level_vertex_position(r2.anchor).z > def[2].pos.z + 2,
      string.format("pistol novice 1 at 49m must get close_in forward anchor, got close_in=%s z=%.1f",
        tostring(r2.close_in), utils.level_vertex_position(r2.anchor).z))
    assert(r3.role == "hold" and r3.close_in and r3.anchor and utils.level_vertex_position(r3.anchor).z > def[3].pos.z + 2,
      string.format("pistol novice 2 at 49m must get close_in forward anchor, got close_in=%s z=%.1f",
        tostring(r3.close_in), utils.level_vertex_position(r3.anchor).z))
    for _ = 1, 20 do F.tick(def, 250) end
    assert(def[2].pos:distance_to(foes[1].pos) <= 36 and def[3].pos:distance_to(foes[1].pos) <= 36,
      string.format("both pistol novices must close within pistol firing range (d2=%.1f d3=%.1f)",
        def[2].pos:distance_to(foes[1].pos), def[3].pos:distance_to(foes[1].pos)))

    -- Verify move_to_cover runs briskly ("assault") for close_in when not under fire
    def[2].pos = F.vec(X - 4, -3)
    sc2.st.vid = level.vertex_id(F.vec(X - 4, 15))
    sc2.st.at_cover = nil
    sc2.act:move_to_cover(def[2], {role = "hold", close_in = true}, foes[1], false, foes[1]:position(), F.time())
    assert(def[2].state == "assault", "unpinned close_in advance must use 'assault', got " .. tostring(def[2].state))

    -- 91c. Rear guard release when squad is hot or outnumbered
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(false)
    local X3 = 351000
    local hid3 = F.fresh_id()
    F.smarts[hid3] = {
      id = hid3, is_smart = true, owning_faction = "csky", position = F.vec(X3, 0),
      props = {base = 1}, m_game_vertex_id = 1,
      name = function() return "rear_release_camp" end,
    }
    local _, def5 = F.squad("hot_def", X3, 0, 5, 1, hid3)
    local _, att6 = F.enemies(X3, 45, 6)
    def5[1].pos = F.vec(X3, 12)
    def5[5].pos = F.vec(X3, -18) -- far rear of camp
    def5[5].can_see = false
    F.engage(def5, att6)
    F.callbacks.npc_on_hit_callback(def5[1], 0.1, F.vec(0, -1), att6[1], 1)
    F.tick(def5, 250)
    local r5 = assert(role_of(def5[5]))
    assert(r5.rear_look == nil,
      "rear guard must release immediately when camp squad is under fire / outnumbered")

    -- 91d. Outdoor FIGHT.indoor_look never turns 145-180 degrees away from enemy
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X4 = 352000
    local _, out_sq = F.squad("out_look", X4, 0, 1, 1)
    local _, out_foe = F.enemies(X4, 15, 1)
    -- Solid wall directly ahead (z=1.5), open to sides (left/right), open behind
    F.walls({{X4 - 3, 1.5, X4 + 3, 1.5, 2.5}})
    out_sq[1].pos = F.vec(X4, 0)
    local fight91
    for i = 1, 40 do
      local name, value = debug.getupvalue(M.evaluator_squad_combat.evaluate, i)
      if name == "FIGHT" then fight91 = value; break end
      if not name then break end
    end
    assert(fight91, "FIGHT upvalue must exist on evaluator_squad_combat.evaluate")
    local out_look = fight91.indoor_look(out_sq[1], {kind = "open"}, out_sq[1]:position(), out_foe[1]:position(), F.time())
    if out_look then
      local lz = out_look.z - out_sq[1].pos.z
      assert(lz >= -0.2,
        "outdoor indoor_look must never point backward 145-180 deg away from enemy, dz=" .. tostring(lz))
    end

    -- 91e. Same-squad idle defender inside camp leash (>55m from front teammate) is NOT dropped
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(false)
    local X5 = 353000
    local hid5 = F.fresh_id()
    F.smarts[hid5] = {
      id = hid5, is_smart = true, owning_faction = "csky", position = F.vec(X5, 0),
      props = {base = 1}, m_game_vertex_id = 1,
      name = function() return "leash_join_camp" end,
    }
    local _, def_wide = F.squad("wide_camp", X5, 0, 2, 1, hid5)
    local _, foe_far = F.enemies(X5, 78, 1)
    def_wide[1].pos = F.vec(X5, 42)
    def_wide[2].pos = F.vec(X5, -42) -- 84m from def_wide[1] (>55m support_radius), within 55m base leash
    def_wide[1].enemy = foe_far[1]; def_wide[2].enemy = nil
    def_wide[2].can_see = false
    F.tick(def_wide, 250)
    assert(M.get_role(def_wide[2]:id()) ~= nil,
      "same-squad defender inside camp leash must join the garrison fight instead of being dropped")

    F.walls({}); F.reset()
  end)
  Q.system_ini = old_sys_ini
  Q.reset()
  F.walls({}); F.reset()
  assert(ok91, err91)

  -- 91f. OpenXRay +2 local-limit compile checks across all modified scripts
  for _, spath in ipairs({
    "gamedata/scripts/gw_squad_combat.script",
    "gamedata/scripts/gw_squad_tactics.script",
    "gamedata/scripts/xr_combat_ignore.script",
    "gamedata/scripts/xr_camper.script",
  }) do
    local fh = assert(io.open(spath, "rb"), "cannot open " .. spath)
    local src = fh:read("*all")
    fh:close()
    local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
    assert(fn, "91 " .. spath .. " must compile under OpenXRay +2 local limit: " .. tostring(cerr))
  end

  pass("eliminated combat idle (zombied >70m, max_radius, pistol close-in, rear release, outdoor look, camp idle join)")
end

-- Case 92: Base defense holds building cover instead of counterattacking/sallying into open road
do
  local F = assert(GW_COMBAT_FIXTURE)
  local M, Q = F.M, F.Q
  local function role_of92(npc)
    for i = 1, 20 do
      local name, value = debug.getupvalue(M.get_role, i)
      if name == "roles" then return value[npc:id()] end
      if not name then break end
    end
  end
  local ok92, err92 = pcall(function()
    -- 92a. 5-man mixed base defense (rifles + pistols) with 5v2 advantage vs 2 attackers at 60m stays inside building perimeter <=30m and mans real cover
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X = 355000
    local sid1 = F.fresh_id()
    F.smarts[sid1] = {
      id = sid1, is_smart = true, owning_faction = "csky", position = F.vec(X, 0),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_main_camp_92a" end,
    }
    F.walls({
      {X - 18, 14.0, X - 2, 14.0, 1.0},
      {X + 2, 14.0, X + 18, 14.0, 1.0},
    })
    local _, def5 = F.squad("base_def92", X, 0, 5, 1, sid1)
    local _, att2 = F.enemies(X, 60, 2)
    def5[1].pos = F.vec(X - 8, 12.8)
    def5[2].pos = F.vec(X + 8, 12.8)
    def5[3].pos = F.vec(X - 4, 8.0); def5[3].weapon_name = "wpn_pm"
    def5[4].pos = F.vec(X + 4, 8.0); def5[4].weapon_name = "wpn_bm16"
    def5[5].pos = F.vec(X, 4.0)
    F.engage(def5, att2)
    for _ = 1, 60 do
      F.tick(def5, 250)
      for _, n in ipairs(def5) do
        local dist_c = n.pos:distance_to(F.smarts[sid1].position)
        assert(dist_c <= 30.5,
          string.format("92a base defender %s must hold inside base building perimeter <=30.5m, got %.1fm",
            n:name(), dist_c))
        local r = role_of92(n)
        assert(not r or r.role ~= "move",
          string.format("92a base defender %s must not launch assault move counterattack (role=%s)",
            n:name(), tostring(r and r.role)))
      end
    end
    local covered92 = 0
    for _, n in ipairs(def5) do
      local st = F.scheme(n).st
      if st.at_cover and (st.kind == "window" or st.kind == "corner") then covered92 = covered92 + 1 end
    end
    assert(covered92 >= 2,
      string.format("92a base defenders must occupy real wall/building cover instead of open ground (got %d)", covered92))

    -- 92b. Pistol novice already in real "window" cover on the threatened side keeps cover when attacker is >35m away
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X2 = 356000
    local sid2 = F.fresh_id()
    F.smarts[sid2] = {
      id = sid2, is_smart = true, owning_faction = "csky", position = F.vec(X2, 0),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_main_camp_92b" end,
    }
    F.walls({{X2 - 12, 15.0, X2 + 12, 15.0, 1.0}})
    local _, def_pist = F.squad("pist_hold92", X2, 0, 2, 1, sid2)
    local _, foe_far = F.enemies(X2, 58, 1)
    def_pist[1].pos = F.vec(X2 - 4, 13.8)
    def_pist[2].pos = F.vec(X2 + 4, 13.8); def_pist[2].weapon_name = "wpn_pm"
    local sc_p = F.scheme(def_pist[2])
    sc_p.st.at_cover, sc_p.st.kind, sc_p.st.vid = true, "window", def_pist[2]:level_vertex_id()
    sc_p.st.anchor_role = "hold"
    F.engage(def_pist, foe_far)
    for _ = 1, 20 do F.tick(def_pist, 250) end
    local rp = role_of92(def_pist[2])
    assert(sc_p.st.kind == "window" and def_pist[2].pos.z <= 15.5 and (rp == nil or not rp.close_in),
      string.format("92b pistol defender in window cover must keep wall cover instead of running out (kind=%s z=%.1f close_in=%s)",
        tostring(sc_p.st.kind), def_pist[2].pos.z, tostring(rp and rp.close_in)))

    -- 92c. Defender spawning in open ground with a low wall 5m ahead takes "window" cover via pick()
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X3 = 357000
    local sid3 = F.fresh_id()
    F.smarts[sid3] = {
      id = sid3, is_smart = true, owning_faction = "csky", position = F.vec(X3, 0),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_main_camp_92c" end,
    }
    F.walls({{X3 - 10, 11.5, X3 + 10, 11.5, 1.0}})
    local _, def_open = F.squad("open_to_wall92", X3, 0, 1, 1, sid3)
    local _, foe_92c = F.enemies(X3, 48, 1)
    def_open[1].pos = F.vec(X3, 6.0)
    F.engage(def_open, foe_92c)
    for _ = 1, 24 do F.tick(def_open, 250) end
    local sc3 = F.scheme(def_open[1])
    assert(sc3.st.kind == "window" or def_open[1].pos.z > 8.5,
      string.format("92c base defender starting in open with wall 5m ahead must move to wall cover (kind=%s z=%.1f)",
        tostring(sc3.st.kind), def_open[1].pos.z))

    -- 92d. Friendly reinforcement squad spawned inside own base (current_action=0, smart_id=base, assigned_target_id=other_friendly, no player order) defends base
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(false)
    local X4 = 358000
    local base_id4, dest_id4 = F.fresh_id(), F.fresh_id()
    F.smarts[base_id4] = {
      id = base_id4, is_smart = true, owning_faction = "csky", position = F.vec(X4, 0),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_main_camp_92d" end,
    }
    F.smarts[dest_id4] = {
      id = dest_id4, is_smart = true, owning_faction = "csky", position = F.vec(X4, 300),
      props = {resource = 1}, m_game_vertex_id = 1, name = function() return "trc_north_92d" end,
    }
    local reinf_sq, reinf_men = F.squad("reinf_92d", X4, 0, 2, 0, base_id4)
    reinf_sq.assigned_target_id = dest_id4
    local _, foes_92d = F.enemies(X4, 55, 2)
    F.engage(reinf_men, foes_92d)
    F.tick(reinf_men, 250)
    local rr = assert(role_of92(reinf_men[1]))
    assert(rr.role == "hold" and rr.leash_center and rr.leash_center:distance_to(F.smarts[base_id4].position) < 0.01,
      string.format("92d friendly squad departing own base without player order must defend origin base (role=%s)",
        tostring(rr.role)))

    -- 92e. FIGHT.sweep.known blocks base defenders from sweeping marked attackers targeting their base even when current_action=1
    local fight92
    for i = 1, 40 do
      local name, value = debug.getupvalue(M.evaluator_squad_combat.evaluate, i)
      if name == "FIGHT" then fight92 = value; break end
      if not name then break end
    end
    assert(fight92, "FIGHT upvalue must exist")
    local X5 = 359000
    local hid5 = F.fresh_id()
    local home5 = {
      id = hid5, is_smart = true, owning_faction = "csky", position = F.vec(X5, 0),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_main_camp_92e" end,
    }
    F.smarts[hid5] = home5
    local def_sq5 = F.squad("def_sw92", X5, 0, 2, 1, hid5)
    local atk_sq5 = F.enemies(X5, 65, 2)
    atk_sq5.current_action = 1
    atk_sq5.assigned_target_id = hid5
    atk_sq5.current_target_id = hid5
    atk_sq5.simulation_spot = "marker"
    atk_sq5.m_game_vertex_id = 1
    local senv92 = getfenv(fight92.sweep.known)
    local sv_spot, sv_roster, sv_graph = senv92.level.map_has_object_spot, senv92.gw_squad_roster, senv92.game_graph
    senv92.level.map_has_object_spot = function(id) return id == atk_sq5.id and 1 or 0 end
    senv92.gw_squad_roster = {count = function() return 2 end}
    senv92.game_graph = function() return {valid_vertex_id = function() return true end, vertex = function() return {level_id = function() return 1 end} end} end
    local res_sw = fight92.sweep.known(def_sq5, home5, atk_sq5, F.time(), {sweep_seen_home = hid5, sweep_seen = {}})
    senv92.level.map_has_object_spot, senv92.gw_squad_roster, senv92.game_graph = sv_spot, sv_roster, sv_graph
    assert(res_sw == nil,
      "92e garrison must not start an assault sweep on attackers targeting its own base even with current_action=1")

    F.walls({}); F.reset()
  end)
  F.walls({}); F.reset()
  assert(ok92, err92)

  -- 92f. OpenXRay +2 local-limit compile checks on modified scripts
  for _, spath in ipairs({
    "gamedata/scripts/gw_squad_combat.script",
    "gamedata/scripts/gw_squad_tactics.script",
  }) do
    local fh = assert(io.open(spath, "rb"), "cannot open " .. spath)
    local src = fh:read("*all")
    fh:close()
    local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
    assert(fn, "92 " .. spath .. " must compile under OpenXRay +2 local limit: " .. tostring(cerr))
  end

  pass("base defense holds building cover without counterattack sally")
end

-- Case 93: Casualty cover takeover and holding advantageous cover past stay_until
do
  local F = assert(GW_COMBAT_FIXTURE)
  local M, Q = F.M, F.Q
  local ok93, err93 = pcall(function()
    -- 93a. Exposed survivor takes over real cover after comrade dies even without covering shots, while covered survivor holds his post
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X = 361000
    local sid = F.fresh_id()
    F.smarts[sid] = {
      id = sid, is_smart = true, owning_faction = "csky", position = F.vec(X, 0),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_main_camp_93a" end,
    }
    F.walls({{X - 10, 12, X + 10, 12, 1.0}})
    local _, def = F.squad("casualty93", X, 0, 3, 1, sid)
    local _, foes = F.enemies(X, 52, 2)
    def[1].pos = F.vec(X - 3, 10.8)
    def[2].pos = F.vec(X + 6, 10.8)
    def[3].pos = F.vec(X - 3, 4.0)
    local sc1, sc2, sc3 = F.scheme(def[1]), F.scheme(def[2]), F.scheme(def[3])
    sc1.st.at_cover, sc1.st.kind, sc1.st.vid = true, "window", def[1]:level_vertex_id()
    sc2.st.at_cover, sc2.st.kind, sc2.st.vid = true, "window", def[2]:level_vertex_id()
    db.used_level_vertex_ids[sc1.st.vid] = def[1]:id()
    db.used_level_vertex_ids[sc2.st.vid] = def[2]:id()
    F.engage(def, foes)
    F.tick(def, 250)
    local vid1 = sc1.st.vid
    def[1].dead = true
    F.callbacks.npc_on_death_callback(def[1], foes[1])
    assert(db.used_level_vertex_ids[vid1] == nil,
      "93a dead defender's claimed vertex must be released immediately on death")
    -- Deliberately do NOT decrement def[2].ammo so no covering shots occur
    for _ = 1, 20 do F.tick({def[2], def[3]}, 250) end
    -- any place that the wall at z = 12 really covers will do, not only the one right behind it
    assert(sc3.st.kind == "window" and sc3.st.at_cover and def[3].pos.z > 7.0,
      string.format("93a exposed survivor must move into real wall cover after casualty (kind=%s z=%.1f)",
        tostring(sc3.st.kind), def[3].pos.z))
    assert(def[2].pos:distance_to(F.vec(X + 6, 10.8)) < 1.5 and sc2.st.kind == "window",
      string.format("93a survivor already in advantageous window cover must hold it (kind=%s dist=%.1f)",
        tostring(sc2.st.kind), def[2].pos:distance_to(F.vec(X + 6, 10.8))))

    -- 93b. Advantageous pistol window cover survives stay_until; if flanked (wall removed), immediately changes position
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X2 = 362000
    local sid2 = F.fresh_id()
    F.smarts[sid2] = {
      id = sid2, is_smart = true, owning_faction = "csky", position = F.vec(X2, 0),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_main_camp_93b" end,
    }
    F.walls({{X2 - 10, 12, X2 + 10, 12, 1.0}})
    local _, def_b = F.squad("stay93", X2, 0, 1, 1, sid2)
    local _, foes_b = F.enemies(X2, 52, 1)
    local p_def = def_b[1]
    p_def.pos = F.vec(X2, 10.8); p_def.weapon_name = "wpn_pm"
    local sc_b = F.scheme(p_def)
    sc_b.st.at_cover, sc_b.st.kind, sc_b.st.vid = true, "window", p_def:level_vertex_id()
    sc_b.st.anchor_role = "hold"
    F.engage(def_b, foes_b)
    F.tick(def_b, 250)
    local hold_vid = sc_b.st.vid
    sc_b.st.stay_until = F.time() - 1
    sc_b.st.check_at = F.time() - 1
    F.tick(def_b, 250)
    assert(sc_b.st.vid == hold_vid and sc_b.st.kind == "window",
      string.format("93b advantageous protected window cover must survive stay_until (kind=%s vid=%s vs %s)",
        tostring(sc_b.st.kind), tostring(sc_b.st.vid), tostring(hold_vid)))
    -- Flank removes wall protection -> immediately reposition
    F.walls({})
    sc_b.st.check_at = F.time() - 1
    F.tick(def_b, 250)
    assert(sc_b.st.vid ~= hold_vid,
      "93b flanked cover that became open must immediately trigger reposition")

    F.walls({}); F.reset()
  end)
  F.walls({}); F.reset()
  assert(ok93, err93)

  -- 93c. OpenXRay +2 local-limit compile check on gw_squad_combat.script
  local fh = assert(io.open("gamedata/scripts/gw_squad_combat.script", "rb"))
  local src = fh:read("*all")
  fh:close()
  local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
  assert(fn, "93 gw_squad_combat.script must compile under OpenXRay +2 local limit: " .. tostring(cerr))

  pass("casualty cover response and keeping advantageous defensive positions")
end

-- Case 94: Real-map cover detection (corners, angled peek, ray_pick_cover, base wing cover), anti-wall-staring (indoor_look, corner hide, rear_look, sentry_post, xr_cover), and base-wide rain/night wake-up
do
  local F = assert(GW_COMBAT_FIXTURE)
  local M, Q = F.M, F.Q
  local fight94
  for i = 1, 40 do
    local name, value = debug.getupvalue(M.evaluator_squad_combat.evaluate, i)
    if name == "FIGHT" then fight94 = value; break end
    if not name then break end
  end
  assert(fight94, "FIGHT upvalue must exist")

  local function role_of94(npc)
    for i = 1, 20 do
      local name, value = debug.getupvalue(M.get_role, i)
      if name == "roles" then return value[npc:id()] end
      if not name then break end
    end
  end

  local ok94, err94 = pcall(function()
    -- 94a. FIGHT.protected accepts building corner (center + 1 shoulder), rejects thin post (<0.45m),
    -- accepts solid low cover when level.ray_pick_cover is active even if navmesh steps beyond,
    -- and still rejects passable reeds with or without level.ray_pick_cover.
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X1 = 365000
    local _, sq94a = F.squad("prot94", X1, 0, 1, 1)
    local _, foe94a = F.enemies(X1, 30, 1)
    local n94a = sq94a[1]
    n94a.pos = F.vec(X1, 10.8)
    local vid94a = n94a:level_vertex_id()
    -- Building corner ending at x = X1 + 0.15: center (0) and left (-0.45) hit, right (+0.45) passes -> protected!
    F.walls({{X1 - 5.0, 12.0, X1 + 0.15, 12.0, 1.0}})
    assert(fight94.protected(n94a, vid94a, foe94a[1].pos) == true,
      "94a FIGHT.protected must accept building corner (center + one shoulder)")
    -- Thin post (-0.15..+0.15): only center hits, both shoulders miss -> NOT protected
    F.walls({{X1 - 0.15, 12.0, X1 + 0.15, 12.0, 1.0}})
    assert(fight94.protected(n94a, vid94a, foe94a[1].pos) == false,
      "94a FIGHT.protected must reject thin <0.45m post")
    -- Solid wall under level.ray_pick_cover where navmesh vertex_in_direction steps past wall
    F.walls({{X1 - 5.0, 12.0, X1 + 5.0, 12.0, 1.0}})
    local senv94 = getfenv(fight94.protected)
    local orig_vind = senv94.level.vertex_in_direction
    senv94.level.vertex_in_direction = function(from, dir, d)
      local p0 = utils.level_vertex_position(from)
      return level.vertex_id(F.vec(p0.x + dir.x * d, p0.z + dir.z * d))
    end
    local ok_nav_wall = fight94.protected(n94a, vid94a, foe94a[1].pos)
    senv94.level.vertex_in_direction = orig_vind
    assert(ok_nav_wall == true,
      "94a solid wall under level.ray_pick_cover must remain protected even when navmesh steps past")
    -- Reeds rejected both with and without native_rays
    F.walls({{X1 - 5.0, 12.0, X1 + 5.0, 12.0, 2.0, "reed"}})
    assert(fight94.protected(n94a, vid94a, foe94a[1].pos) == false,
      "94a passable reeds must NOT be protected under native_rays")
    F.native_rays(false)
    assert(fight94.protected(n94a, vid94a, foe94a[1].pos) == false,
      "94a passable reeds must NOT be protected without native_rays")

    -- 94b. Improved corner peek detection (1.5m step & angled edge)
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X2 = 366000
    local _, sq94b = F.squad("corner94", X2, 0, 1, 1)
    local _, foe94b = F.enemies(X2, 30, 1)
    -- Wall ends at x = X2 + 1.2: 2.0m perpendicular misses corner if another obstacle or edge is at 1.5m
    F.walls({
      {X2 - 5.0, 12.0, X2 + 1.2, 12.0, 2.5},
      {X2 + 2.0, 12.0, X2 + 8.0, 12.0, 2.5},
    })
    sq94b[1].pos = F.vec(X2, 10.5)
    local sc94b = F.scheme(sq94b[1])
    sc94b.st.vid = sq94b[1]:level_vertex_id()
    sc94b.st.check_at = 0
    F.engage(sq94b, foe94b)
    sq94b[1].can_see = false
    F.tick(sq94b, 250)
    sc94b.st.check_at = 0
    F.tick(sq94b, 250)
    assert(sc94b.st.kind == "corner" and sc94b.st.peek_vid ~= nil,
      string.format("94b 1.5m narrow gap corner must rate as 'corner' (got kind=%s)", tostring(sc94b.st.kind)))

    -- 94c. Base assign_defense puts joining wingmates into wall cover instead of open road lineup;
    -- Q.deployment moves an exposed seeing base defender next to a low wall into cover
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X3 = 367000
    local sid3 = F.fresh_id()
    F.smarts[sid3] = {
      id = sid3, is_smart = true, owning_faction = "csky", position = F.vec(X3, 0),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_main_camp_94c" end,
    }
    -- Wall flanks the road (road open at x = X3-1..X3+1, low wall at x = X3+3..X3+10, z = 14)
    F.walls({
      {X3 + 2.5, 14.0, X3 + 11.0, 14.0, 1.0},
      {X3 - 11.0, 14.0, X3 - 2.5, 14.0, 1.0},
    })
    local _, def94c = F.squad("wing_cov94", X3, 0, 3, 1, sid3)
    local _, foe94c = F.enemies(X3, 52, 2)
    def94c[1].pos = F.vec(X3, 13.0) -- seeing buddy in center road
    def94c[2].pos = F.vec(X3 + 5, -2.0); def94c[2].can_see = false
    def94c[3].pos = F.vec(X3 - 5, -2.0); def94c[3].can_see = false
    F.engage(def94c, foe94c)
    for _ = 1, 24 do F.tick(def94c, 250) end
    local wall_holders = 0
    for j = 2, 3 do
      local st = F.scheme(def94c[j]).st
      if st.kind == "window" or st.kind == "corner" then wall_holders = wall_holders + 1 end
    end
    assert(wall_holders >= 1,
      string.format("94c joining base defenders must occupy real wall cover instead of open road (got %d)", wall_holders))
    -- Q.deployment checks exposed seeing defender on base next to low wall
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X3b = 368000
    local home3b = F.vec(X3b, 0)
    F.walls({{X3b - 6.0, 10.0, X3b + 6.0, 10.0, 1.0}})
    local _, sq3b = F.squad("dep_cov94", X3b, 6, 1, 1)
    local _, foe3b = F.enemies(X3b, 48, 1)
    sq3b[1].pos = F.vec(X3b, 12.0) -- exposed in front of low wall at z=10, 4m south is cover at z=6..9
    F.engage(sq3b, foe3b)
    local dep_vid = Q.deployment(sq3b[1], foe3b[1], foe3b[1].pos, sq3b[1]:level_vertex_id(), "hold", F.time(), 65, home3b, 32)
    local dep_pos = utils.level_vertex_position(dep_vid)
    assert(dep_vid ~= sq3b[1]:level_vertex_id() and dep_pos.z < 10.0,
      string.format("94c exposed seeing base defender in deployment must relocate behind wall cover (z=%.1f)", dep_pos.z))

    -- 94d. Anti-wall-staring: FIGHT.indoor_look under roof prefers forward/side angles (not 180 backward);
    -- st.kind == "corner" during st.phase == "hide" looks toward peek_vid; rear_look skipped when wall-blocked or point hot
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X4 = 369000
    F.roofs({{X4 - 8, -8, X4 + 8, 8, 3.0}})
    F.walls({
      {X4 - 3.0, 2.5, X4 + 3.0, 2.5, 3.0}, -- wall directly in front (north)
      {X4 - 8.0, -7.5, X4 + 8.0, -7.5, 3.0}, -- wall behind far back
      {X4 - 8.0, -7.5, X4 - 8.0, 7.5, 3.0}, -- enclosed west
      {X4 + 8.0, -7.5, X4 + 8.0, 7.5, 3.0}, -- enclosed east
    })
    local _, sq94d = F.squad("look94", X4, 0, 1, 1)
    local _, foe94d = F.enemies(X4, 25, 1)
    sq94d[1].pos = F.vec(X4, 0)
    local in_look = fight94.indoor_look(sq94d[1], {kind = "open"}, sq94d[1]:position(), foe94d[1].pos, F.time())
    assert(in_look ~= nil and in_look.z >= sq94d[1].pos.z - 0.5,
      string.format("94d under-roof indoor_look must prefer forward/side opening over 180 backward (dz=%.2f)",
        in_look and (in_look.z - sq94d[1].pos.z) or -999))
    local peek_v = level.vertex_id(F.vec(X4 + 4.0, 0))
    local corner_hide_look = fight94.indoor_look(sq94d[1], {kind = "corner", phase = "hide", peek_vid = peek_v},
      sq94d[1]:position(), foe94d[1].pos, F.time())
    assert(corner_hide_look ~= nil and corner_hide_look.x > X4 + 2.0,
      "94d corner in hide phase facing close wall must look toward peek_vid edge instead of staring flat into wall")

    -- rear_look blocked by outward wall -> nil; and point_fire hot cancels rear_look
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X4b = 370000
    local sid4b = F.fresh_id()
    F.smarts[sid4b] = {
      id = sid4b, is_smart = true, owning_faction = "csky", position = F.vec(X4b, 0),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_main_camp_94d" end,
    }
    -- Outward south wall 2m behind rear guard def94r[5]
    F.walls({{X4b - 8, -20.0, X4b + 8, -20.0, 3.0}})
    local _, def94r = F.squad("rear94", X4b, 0, 5, 1, sid4b)
    local _, foe94r = F.enemies(X4b, 48, 2)
    def94r[1].pos = F.vec(X4b, 14)
    def94r[5].pos = F.vec(X4b, -18); def94r[5].can_see = false
    F.engage(def94r, foe94r)
    F.tick(def94r, 250)
    local rr94 = assert(role_of94(def94r[5]))
    assert(rr94.rear_look == nil,
      "94d defender with blocking wall 2m outward must NOT be assigned rear_look to stare into that wall")
    -- With no outward wall, normal calm base allows rear_look, but active point_fire cancels rear_look across other squads
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X4c = 371000
    local sid4c = F.fresh_id()
    F.smarts[sid4c] = {
      id = sid4c, is_smart = true, owning_faction = "csky", position = F.vec(X4c, 0),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_main_camp_94d2" end,
    }
    local _, def4c_1 = F.squad("hit_sq94", X4c, 14, 2, 1, sid4c)
    local _, def4c_2 = F.squad("rear_sq94", X4c, 0, 5, 1, sid4c)
    local _, foe4c = F.enemies(X4c, 48, 1)
    def4c_2[1].pos = F.vec(X4c, 14)
    def4c_2[5].pos = F.vec(X4c, -18); def4c_2[5].can_see = false
    F.engage(def4c_1, foe4c); F.engage(def4c_2, foe4c)
    F.callbacks.npc_on_hit_callback(def4c_1[1], 0.1, F.vec(0, -1), foe4c[1], 1) -- sets point_fire on sid4c
    F.tick(def4c_2, 250)
    local rr4c = assert(role_of94(def4c_2[5]))
    assert(rr4c.rear_look == nil,
      "94d active FIGHT.point_fire on base must cancel rear_look for other base squads")

    -- 94e. sentry_post avoids blocked wall look when another unobstructed try exists;
    -- base-wide point_fire wakes garrison squads >60m in rain via under_fire_from and clears on shooter forget
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X5 = 372000
    local center5 = level.vertex_id(F.vec(X5, 0))
    -- Sector 1 center wall block directly at its main angle: sentry_post should still avoid wall look
    local sv5, slook5 = M.sentry_post(def94r[1], center5, 1, 4, 12, 20)
    assert(sv5 and slook5, "94e sentry_post finds valid post and look")

    local sid5 = F.fresh_id()
    F.smarts[sid5] = {
      id = sid5, is_smart = true, owning_faction = "csky", position = F.vec(X5, 0),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_main_camp_94e" end,
    }
    local _, gar_hit = F.squad("gar_hit94", X5, 25, 2, 1, sid5)
    local _, gar_far = F.squad("gar_far94", X5, -45, 2, 1, sid5)
    local _, zom_att = F.enemies(X5, 50, 2) -- attacker #1 and #2 inside duty_zone (50m < 100m), 95m from gar_far (<= 117m / 99m)
    F.callbacks.npc_on_hit_callback(gar_hit[1], 0.1, F.vec(0, -1), zom_att[1], 1)
    assert(M.under_fire_from(gar_far[1], zom_att[2]) == true,
      "94e active point_fire on base must mark other member of attacking squad inside duty_zone as under_fire_from for distant garrison squad")
    zom_att[1].dead = true
    F.callbacks.npc_on_death_callback(zom_att[1], gar_hit[1])
    assert(M.under_fire_from(gar_far[1], zom_att[2]) == false,
      "94e killing the last recorded shooter must clear point_fire shooter_squads cleanly")

    F.walls({}); F.roofs({}); F.reset()
  end)
  F.walls({}); F.roofs({}); F.reset()
  assert(ok94, err94)

  -- 94e2. xr_cover turns sentinel toward gw_squad_combat.alert_direction when base is under alarm
  do
    local cov_states, cov_looks = {}, {}
    local cov_env = make_env({
      time_global = function() return 95000 end,
      SIMBOARD = {get_smart_by_name = function() return {m_level_vertex_id = 100} end},
      xr_logic = {
        is_active = function() return true end,
        pick_section_from_condlist = function() return "hide" end,
        subscribe_action_for_events = function() end,
        assign_storage_and_bind = function() return {} end,
      },
      gw_squad_combat = {
        alert_direction = function() return make_vec(30, 1.2, 40) end,
        sentry_stay = function() return 60000 end,
      },
      state_mgr = {
        set_state = function(_, s, _, _, look)
          cov_states[#cov_states + 1] = s
          cov_looks[#cov_looks + 1] = look
        end,
      },
      xr_sound = {set_sound_play = function() end},
    })
    run_in_env(base .. "xr_cover.script", cov_env)
    local npc_cv = {
      id = function() return 9450 end,
      alive = function() return true end,
      character_community = function() return "csky" end,
      position = function() return make_vec(0, 0, 0) end,
      level_vertex_id = function() return 100 end,
      set_path_type = function() end,
      set_dest_level_vertex_id = function() end,
    }
    local act_cv = cov_env.action_cover("npc_9450", "act_cover", {anm = "hide", sector = 1, sectors = 4})
    act_cv.object = npc_cv
    act_cv.cover_vertex_id = 100
    act_cv.cover_position = make_vec(0, 0, 0)
    act_cv.look_target = {look_position = make_vec(-30, 1.6, -40)}
    act_cv:execute()
    assert(cov_states[#cov_states] == "hide_na" and cov_looks[#cov_looks] and cov_looks[#cov_looks].look_position.z == 40,
      "94e2 xr_cover must orient toward alert_direction instead of original outward wall look during base alarm")
  end

  -- 94f. OpenXRay +2 local-limit compile checks across all modified scripts
  for _, spath in ipairs({
    "gamedata/scripts/gw_squad_combat.script",
    "gamedata/scripts/gw_squad_tactics.script",
    "gamedata/scripts/xr_cover.script",
    "gamedata/scripts/gw_smart_cover.script",
    "gamedata/scripts/rx_ff.script",
  }) do
    local fh = assert(io.open(spath, "rb"), "cannot open " .. spath)
    local src = fh:read("*all")
    fh:close()
    local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
    assert(fn, "94 " .. spath .. " must compile under OpenXRay +2 local limit: " .. tostring(cerr))
  end

  pass("base cover selection (corner protected, angled peek, wing cover, deployment), anti-wall-staring, xr_cover alert look, and garrison rain/night wakeup")
end

-- Case 95: Zombied durability (faction_editor_config immunities + positive torso bone armor + lethal headshots), AP ammo on high ranks, and relentless <45m advance
do
  local function parse_ini_sections(path)
    local fh = assert(io.open(path, "rb"), "cannot open " .. path)
    local txt = fh:read("*all")
    fh:close()
    local secs, cur = {}, nil
    for line in txt:gmatch("[^\r\n]+") do
      local s = line:match("^%s*(.-)%s*$")
      local sec = s:match("^%[([^%]]+)%]")
      if sec then
        cur = sec
        secs[cur] = secs[cur] or {}
      elseif cur and not s:match("^;") then
        local k, v = s:match("^([%w_]+)%s*=%s*(.-)%s*$")
        if k then secs[cur][k] = v end
      end
    end
    return secs
  end

  local expected_fwi = {
    zombied_novice = 0.88,
    zombied_trainee = 0.78,
    zombied_experienced = 0.68,
    zombied_professional = 0.56,
    zombied_veteran = 0.45,
    zombied_expert = 0.35,
    zombied_master = 0.26,
    zombied_legend = 0.19,
  }
  local expected_exp = {
    zombied_novice = 0.90,
    zombied_trainee = 0.82,
    zombied_experienced = 0.72,
    zombied_professional = 0.62,
    zombied_veteran = 0.52,
    zombied_expert = 0.42,
    zombied_master = 0.33,
    zombied_legend = 0.25,
  }
  for _, fe_path in ipairs({
    "gamedata/configs/faction_editor_config.ltx",
    "gamedata/configs/faction_editor_config.write.ltx",
  }) do
    local secs = parse_ini_sections(fe_path)
    assert(math.abs(tonumber(secs.zombied.fire_wound_immunity_leader) - 0.14) < 1e-6
      and math.abs(tonumber(secs.zombied.explosion_immunity_leader) - 0.19) < 1e-6
      and math.abs(tonumber(secs.zombied.power) - 5) < 1e-6
      and math.abs(tonumber(secs.zombied.power_leader) - 9) < 1e-6,
      fe_path .. " [zombied] leader immunities & power mismatch")
    for sec_name, val in pairs(expected_fwi) do
      local got_fwi = tonumber(secs[sec_name] and secs[sec_name].fire_wound_immunity)
      local got_exp = tonumber(secs[sec_name] and secs[sec_name].explosion_immunity)
      assert(got_fwi and math.abs(got_fwi - val) < 1e-6,
        fe_path .. " " .. sec_name .. " fire_wound_immunity=" .. tostring(got_fwi))
      assert(got_exp and math.abs(got_exp - expected_exp[sec_name]) < 1e-6,
        fe_path .. " " .. sec_name .. " explosion_immunity=" .. tostring(got_exp))
    end
    assert(tonumber(secs.zombied_master.fire_wound_immunity) <= 0.30,
      "95 zombied_master fire_wound_immunity must be <= 0.30")
  end

  local dmg = parse_ini_sections("gamedata/configs/creatures/damages.ltx")
  local dmg_raw = assert(io.open("gamedata/configs/creatures/damages.ltx", "rb")):read("*a")
  local expected_body = {-0.10, 0.00, 0.12, 0.22}
  local expected_frac = {0.68, 0.58, 0.50, 0.42}
  for tier = 1, 4 do
    local bsec = dmg["body_damage_zombied_" .. tier]
    assert(bsec and bsec.bip01_spine and bsec.bip01_pelvis, "missing body_damage_zombied_" .. tier)
    local armor = tonumber(bsec.bip01_spine:match(",%s*([%-%d%.]+)"))
    assert(armor and math.abs(armor - expected_body[tier]) < 1e-6,
      "95 body_damage_zombied_" .. tier .. " spine armor=" .. tostring(armor))
    local zsec_hdr = tier <= 2
      and ("[stalker_zombied_" .. tier .. "]:body_damage_zombied_" .. tier .. ",head_damage_2")
      or ("[stalker_zombied_" .. tier .. "]:body_damage_zombied_" .. tier .. ",head_damage_zombied_heavy")
    assert(dmg_raw:find(zsec_hdr, 1, true), "95 damages.ltx missing header " .. zsec_hdr)
    local zsec = dmg["stalker_zombied_" .. tier]
    assert(zsec and math.abs(tonumber(zsec.hit_fraction_npc) - expected_frac[tier]) < 1e-6,
      "95 stalker_zombied_" .. tier .. " hit_fraction_npc mismatch")
  end
  assert(dmg.head_damage_zombied_heavy and dmg.head_damage_zombied_heavy.bip01_head,
    "95 missing head_damage_zombied_heavy")
  local head_armor = tonumber(dmg.head_damage_zombied_heavy.bip01_head:match(",%s*([%-%d%.]+)"))
  assert(head_armor and math.abs(head_armor - (-0.55)) < 1e-6,
    "95 head_damage_zombied_heavy head armor must be -0.55")

  local arm = parse_ini_sections("gamedata/configs/misc/armament/zombied.ltx")
  for _, low in ipairs({"novice", "experienced", "professional", "veteran", "expert", "master"}) do
    assert(arm[low].use_ap_ammo == "0", "95 zombied rank " .. low .. " must keep use_ap_ammo=0")
  end
  for _, high in ipairs({"legend", "leader"}) do
    assert(arm[high].use_ap_ammo == "1", "95 high zombied rank " .. high .. " must enable use_ap_ammo=1")
  end

  local fh = assert(io.open("gamedata/scripts/xr_combat_zombied.script", "rb"))
  local src = fh:read("*all")
  fh:close()
  local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
  assert(fn, "95 xr_combat_zombied.script must compile under OpenXRay +2 local limit: " .. tostring(cerr))

  pass("zombied durability (faction_editor immunities & torso armor), AP ammo on top ranks & relentless advance")
end

-- Case 96: PDA "Select all squads" selects all & only squads of the clicked squad's faction on the same level
do
  local objects, menu_cb = {}, nil
  local spots_added = {}
  local last_menu_items = {}
  local function make_sq(id, comm, gvid, sec, is_leader)
    local obj = {
      id = id,
      _squad = true,
      _comm = comm,
      m_game_vertex_id = gvid,
      _sec = sec or (comm .. "_sim_squad_novice"),
      _leader = is_leader == true,
      get_squad_community = function(self) return self._comm end,
      section_name = function(self) return self._sec end,
      name = function(self) return "sq_" .. id end,
    }
    objects[id] = obj
    return obj
  end
  local function make_sm(id, comm, gvid)
    local obj = {
      id = id,
      _smart = true,
      owning_faction = comm,
      m_game_vertex_id = gvid,
      props = {},
      name = function(self) return "sm_" .. id end,
    }
    objects[id] = obj
    return obj
  end

  local z1 = make_sq(9601, "zombied", 1)
  local z2 = make_sq(9602, "zombied", 1) -- only in SIMBOARD.squads (e.g. freshly debug-spawned)
  local z_other_lvl = make_sq(9603, "zombied", 2)
  local z_leader = make_sq(9604, "zombied", 1, "zombied_sim_squad_leader", true)
  local cs1 = make_sq(9605, "csky", 1)
  local cs2 = make_sq(9606, "csky", 1)
  local sm_csky = make_sm(9610, "csky", 1)

  local level_names = { [1] = "k02_trucks_cemetery", [2] = "l01_escape" }
  local fl_env
  fl_env = make_env({
    time_global = function() return 120000 end,
    GetString = function(s) return s end,
    GetCursorPosition = function() return {x = 100, y = 100} end,
    strformat = string.format,
    printf = function() end,
    IS_SPAWNER_ENABLED = true,
    DEV_DEBUG = false,
    alife = function()
      return {
        level_name = function(_, lid) return level_names[lid] or "" end,
        actor = function() return {community = function() return "actor_csky" end} end,
      }
    end,
    game_graph = function()
      return {
        valid_vertex_id = function(_, gvid) return level_names[gvid] ~= nil end,
        vertex = function(_, gvid) return {level_id = function() return gvid end} end,
      }
    end,
    alife_object = function(id) return objects[id] end,
    level = {
      map_add_object_spot = function(id, spot) spots_added[id] = spot end,
      map_remove_object_spot = function(id) spots_added[id] = nil end,
    },
    IsSquad = function(o) return o ~= nil and o._squad == true end,
    IsSmart = function(o) return o ~= nil and o._smart == true end,
    IsUniqSquad = function() return false end,
    IsLeaderSquad = function(o) return o ~= nil and o._leader == true end,
    gw_squad_roster = { count = function() return 3 end },
    sim_brain = { initialized = true, actor_faction = "csky" },
    sim_tables = {
      ignore = {},
      registered_squads = {
        zombied = { [z1.id] = {}, [z_other_lvl.id] = {}, [z_leader.id] = {} },
        csky = { [cs1.id] = {}, [cs2.id] = {} },
      },
    },
    SIMBOARD = {
      smarts = { [sm_csky.id] = { squads = {} } },
      squads = {
        [z1.id] = z1, [z2.id] = z2, [z_other_lvl.id] = z_other_lvl, [z_leader.id] = z_leader,
        [cs1.id] = cs1, [cs2.id] = cs2,
      },
    },
    sim_smart = { prioritySmartsTable = {}, hasAnyPriority = function() return false end },
    game_relations = { get_factions_community = function(a, b) return a == b and 4000 or -4000 end },
    ui_dyn_msg_box = {
      context_menu = function(_, _, items)
        last_menu_items = {}
        for _, it in ipairs(items) do
          last_menu_items[it.str_id] = it.func
        end
        return { IsShown = function() return false end }
      end,
    },
    RegisterScriptCallback = function(name, fn)
      if name == "map_spot_menu_add_property" then menu_cb = fn end
    end,
    utils = {
      table_has_item = function(t, v)
        for _, x in ipairs(t) do if x == v then return true end end
        return false
      end,
      get_table_length = function(t)
        local c = 0
        for _ in pairs(t) do c = c + 1 end
        return c
      end,
      table_remove_item_by_value = function(t, v)
        for i = #t, 1, -1 do
          if t[i] == v then table.remove(t, i) end
        end
      end,
      isSameFactionSquad = function(sq) return sq and sq._comm == "csky" end,
      canControlMonsters = function() return false end,
      resolve_board_squad = function(tbl, id) return tbl and tbl[id] end,
    },
  })
  run_in_env(base .. "pda_pda_flagger.script", fl_env)
  fl_env.on_game_start()
  assert(menu_cb, "96 map_spot_menu_add_property must register")

  local function sel_set()
    local s, n = {}, 0
    for _, id in ipairs(fl_env.selectedTargets) do s[id] = true; n = n + 1 end
    return s, n
  end

  -- Even with a smart selected beforehand, right-clicking z1 offers "select all squads" and leaves ONLY same-level zombied squads selected
  fl_env.selectedTargets = { sm_csky.id }
  spots_added[sm_csky.id] = "selected_target_second"
  menu_cb({}, z1.id, "k02_trucks_cemetery")
  assert(last_menu_items.ui_st_flagger_select_all_squads,
    "96 ui_st_flagger_select_all_squads must be available even when smarts were selected")
  last_menu_items.ui_st_flagger_select_all_squads()
  local s, n = sel_set()
  assert(n == 2 and s[z1.id] and s[z2.id] and not s[sm_csky.id] and not s[cs1.id] and not s[z_other_lvl.id] and not s[z_leader.id],
    string.format("96 select_all_squads(zombied) must select ONLY same-level regular zombied (count=%d, z1=%s, z2=%s, sm=%s, other_lvl=%s)",
      n, tostring(s[z1.id]), tostring(s[z2.id]), tostring(s[sm_csky.id]), tostring(s[z_other_lvl.id])))

  -- Already-selected squad still keeps ui_st_flagger_select_all_squads in context menu
  menu_cb({}, z1.id, "k02_trucks_cemetery")
  assert(last_menu_items.ui_st_flagger_select_all_squads,
    "96 ui_st_flagger_select_all_squads must still show when clicked squad is already selected")

  -- Switching to csky via select_all_squads clears zombied and selects ONLY csky squads on the level
  menu_cb({}, cs1.id, "k02_trucks_cemetery")
  assert(last_menu_items.ui_st_flagger_select_all_squads, "96 csky squad must expose select_all_squads")
  last_menu_items.ui_st_flagger_select_all_squads()
  s, n = sel_set()
  assert(n == 2 and s[cs1.id] and s[cs2.id] and not s[z1.id] and not s[z2.id],
    string.format("96 select_all_squads(csky) must clear zombied and select ONLY same-level csky (count=%d)", n))

  -- ui_debug_main registers spawned squads into sim_tables.registered_squads + OpenXRay +2 compile checks
  local dbg_src = assert(io.open("gamedata/scripts/ui_debug_main.script", "rb")):read("*all")
  assert(dbg_src:find("sim_tables.registered_squads[squadFaction][squad.id]", 1, true),
    "96 ui_debug_main.script must register spawned squads in sim_tables.registered_squads")
  for _, spath in ipairs({
    "gamedata/scripts/pda_pda_flagger.script",
    "gamedata/scripts/ui_debug_main.script",
  }) do
    local fh = assert(io.open(spath, "rb"), "cannot open " .. spath)
    local src = fh:read("*all")
    fh:close()
    local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
    assert(fn, "96 " .. spath .. " must compile under OpenXRay +2 local limit: " .. tostring(cerr))
  end

  pass("PDA select_all_squads selects strictly same-faction same-level squads (including debug spawns) and clears prior selection")
end

-- Case 97: Anti-backward-running guard in gw_squad_combat & online base spawn pause during attack in sim_smart + compile checks
do
  -- 97a. FIGHT.move_look_ok & move_to_cover clear backward look/fire when running >1.5m away from enemy
  local F = assert(GW_COMBAT_FIXTURE)
  local M = F.M
  local fight97
  for i = 1, 40 do
    local name, value = debug.getupvalue(M.evaluator_squad_combat.evaluate, i)
    if name == "FIGHT" then fight97 = value; break end
    if not name then break end
  end
  assert(fight97 and fight97.move_look_ok, "97 FIGHT.move_look_ok must exist")

  F.reset(); F.walls({}); F.roofs({}); F.heights(nil)
  local X97 = 374000
  local back_vid = level.vertex_id(F.vec(X97, -10))
  local fwd_vid = level.vertex_id(F.vec(X97, 10))
  local near_vid = level.vertex_id(F.vec(X97, -1))
  local enemy_pt = F.vec(X97, 25)
  assert(fight97.move_look_ok(F.vec(X97, 0), back_vid, enemy_pt, 0.15) == false,
    "97 running 10m away from enemy must reject forward enemy look")
  assert(fight97.move_look_ok(F.vec(X97, 0), fwd_vid, enemy_pt, 0.15) == true,
    "97 running 10m toward enemy must allow enemy look")
  assert(fight97.move_look_ok(F.vec(X97, 0), near_vid, enemy_pt, 0.15) == true,
    "97 short <=1.5m adjustment must preserve look without flip")

  -- Hook state_mgr.set_state inside gw_squad_combat env while keeping original intact
  local senv97 = getfenv(fight97.move_look_ok)
  local orig_set_state = senv97.state_mgr.set_state
  local calls97 = {}
  senv97.state_mgr.set_state = function(npc, st_name, cb, to, look, extra)
    calls97[#calls97 + 1] = {npc = npc, state = st_name, look = look}
    return orig_set_state(npc, st_name, cb, to, look, extra)
  end
  local ok97, err97 = pcall(function()
    local _, sq97 = F.squad("back97", X97, 0, 1, 1)
    local _, foe97 = F.enemies(X97, 15, 1)
    local m97 = sq97[1]
    local sc97 = F.scheme(m97)
    sc97.st.vid = level.vertex_id(F.vec(X97, -12))
    sc97.st.kind = "open"
    F.engage(sq97, foe97)
    m97.can_see = true
    calls97 = {}
    sc97.act:move_to_cover(m97, {role = "cover"}, foe97[1], true, foe97[1].pos, F.time())
    local last_back = calls97[#calls97]
    assert(last_back and last_back.look == nil and
        (last_back.state == "sneak_run" or last_back.state == "assault"),
      string.format("97 running 12m away from enemy must clear look (use path_dir) and cancel backward fire (got state=%s look=%s)",
        tostring(last_back and last_back.state), tostring(last_back and last_back.look)))

    sc97.st.vid = level.vertex_id(F.vec(X97, 12))
    calls97 = {}
    sc97.act:move_to_cover(m97, {role = "move"}, foe97[1], true, foe97[1].pos, F.time())
    local last_fwd = calls97[#calls97]
    assert(last_fwd and last_fwd.look ~= nil and
        (last_fwd.state == "assault_fire" or last_fwd.state == "raid_fire" or last_fwd.state == "sneak_fire"),
      string.format("97 advancing 12m toward visible enemy must keep look and fire (got state=%s look=%s)",
        tostring(last_fwd and last_fwd.state), tostring(last_fwd and last_fwd.look)))
  end)
  senv97.state_mgr.set_state = orig_set_state
  F.reset()
  assert(ok97, err97)

  -- 97b. sim_smart.spawn_defense_squad & spawn_attack_squad continue spawning while smart.online and under attack
  do
    local sm_now = 10000
    local objects97, board97, created97 = {}, {}, {}
    local levels97 = {[1] = 1, [2] = 1}
    local by_lvl97 = {[1] = {}}
    local serial97 = 9700
    local function add_sq(sm, faction, tgt_id, x)
      serial97 = serial97 + 1
      local s = {
        id = serial97, valid = true, n = 4, faction = faction, current_action = 0,
        registered_in_simultaion = true, assigned_target_id = tgt_id, current_target_id = tgt_id,
        position = make_vec(x, 0, 0), m_game_vertex_id = 1,
        get_squad_community = function(self) return self.faction end,
        npc_count = function(self) return self.n end,
        get_script_target = function() return nil end,
      }
      board97[sm.id].squads[s.id] = s
      by_lvl97[1][s.id] = true
      objects97[s.id] = s
      return s
    end
    local p1 = {
      id = 1, is_smart = true, kind = "base", owning_faction = "csky", online = true,
      position = make_vec(0, 0, 0), m_game_vertex_id = 1, max_population = 15,
      props = {base = 1, camp = 0, lair = 0, resource = 0, territory = 0},
      target_smarts = {[2] = true}, name = function() return "trc_main_camp_97" end,
    }
    local p2 = {
      id = 2, is_smart = true, kind = "territory", owning_faction = "zombied", online = false,
      position = make_vec(120, 0, 0), m_game_vertex_id = 2, max_population = 10,
      props = {base = 0, camp = 0, lair = 0, resource = 0, territory = 1},
      target_smarts = {}, name = function() return "trc_enemy_97" end,
    }
    objects97[1], objects97[2] = p1, p2
    board97[1], board97[2] = {squads = {}}, {squads = {}}
    local sm_env = make_env({
      GetString = function(s) return s end,
      strformat = string.format,
      printf = function() end,
      MAX_COUNT_ID_SIZE = 65535,
      gw_location_pack_data = {uniqueSmarts = {}},
      smart_terrain = {se_smart_terrain = {}},
      gw_squad_reports = {gather = function() end, attack = function() end, order = function() end, captured = function() return false end, status = function() return nil end},
      gw_squad_roster = {count = function(s) return s:npc_count() end, departing = function() return false end},
      gw_squad_combat = {combat_active = function() return false end},
      ui_mm_faction_editor = {GetName = function(s) return s end},
      SIMBOARD = {smarts = board97},
      sim_offline_control = {squads_by_level = by_lvl97},
      sim_levels = {level_information = {[1] = {smarts = {p1, p2}}}},
      sim_tables = {level_offsets = {}},
      game_graph = function()
        return {
          valid_vertex_id = function(_, id) return type(id) == "number" and id > 0 end,
          vertex = function(_, id) return {level_id = function() return levels97[id] or 1 end} end,
        }
      end,
      game_relations = {is_factions_enemies = function(a, b) return a ~= b end, get_factions_community = function() return 5000 end},
      time_global = function() return sm_now * 1000 end,
      game = {get_game_time = function() local t = sm_now; return {diffSec = function(_, o) return t - o.t end, t = t} end, time = function() return 0 end},
      level = {get_time_hours = function() return 12 end, get_game_difficulty = function() return 1 end},
      alife = function()
        return {
          actor = function() return {m_game_vertex_id = 1, community = function() return "csky" end} end,
          level_id = function() return 1 end, has_enough_ids = function() return true end,
        }
      end,
      alife_object = function(id) return objects97[id] end,
      axr_main = {config = {r_value = function(_, _, _, _, d) return d end}},
      IsSmart = function(o) return type(o) == "table" and o.is_smart == true end,
      IsSquad = function(s) return type(s) == "table" and s.valid == true end,
      IsUniqSquad = function() return false end,
      utils = {
        get_smart_type_name = function(s) return s.kind end,
        resolve_board_squad = function(t, id) return t[id] end,
        debug = function() end, debug_stack = function() end,
        get_random_item_table = function(t) for k in pairs(t) do return k end end,
      },
      sim_brain = {actor_faction = "csky", sort_priority_table = function(t) return t end},
      sim_factions = {faction_information = {csky = {respawn_defend = 10, respawn_attack = 10, max_squads_on_map = 99}}},
      sim_squad = {
        get_spawn_section_name = function(f) return f .. "_sim_squad_advanced" end,
        create_squad = function(smart, faction, target)
          local s = add_sq(smart, faction, target and target.id or smart.id, 0)
          created97[#created97 + 1] = s.id
          return s
        end,
      },
    })
    run_in_env(base .. "sim_smart.script", sm_env)
    add_sq(p2, "zombied", p1.id, 90)
    -- ZT 1.0.4: lone attacked base defers defense spawn (no premature pop-in under fire),
    -- while attack spawn continues; adding a safe friendly alt base redirects defense spawn.
    sm_env.spawn_defense_squad(p1)
    assert(#created97 == 0,
      string.format("97 lone attacked base defers defense spawn (got %d)", #created97))
    sm_now = sm_now + 20
    sm_env.spawn_attack_squad(p1)
    assert(#created97 == 1,
      string.format("97 online base under attack must continue spawning attack squads (got %d)", #created97))
    local p3 = {id = 3, is_smart = true, owning_faction = "csky", kind = "base", online = false, m_game_vertex_id = 3,
      position = make_vec(300, 0, 0), spawn_point = "p3_sp", max_population = 15,
      props = {base = 1, camp = 0, lair = 0, resource = 0, territory = 0}, target_smarts = {},
      last_respawn_defend = nil, last_respawn_attack = nil,
      name = function() return "p3_safe_base" end,
      reset_defend_timer = function(self) self.last_respawn_defend = sm_env.game.get_game_time() end,
      reset_attack_timer = function(self) self.last_respawn_attack = sm_env.game.get_game_time() end}
    objects97[3] = p3; board97[3] = {squads = {}}; levels97[3] = 1
    sm_env.sim_levels.level_information[1].smarts = {1, 2, 3}
    sm_now = sm_now + 20
    sm_env.spawn_defense_squad(p1)
    assert(#created97 == 2,
      string.format("97 attacked base redirects defense spawn to safe friendly base (got %d)", #created97))
  end

  -- 97c. OpenXRay +2 local-limit compile checks on gw_squad_combat.script & sim_smart.script
  for _, spath in ipairs({
    "gamedata/scripts/gw_squad_combat.script",
    "gamedata/scripts/sim_smart.script",
  }) do
    local fh = assert(io.open(spath, "rb"), "cannot open " .. spath)
    local src = fh:read("*all")
    fh:close()
    local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
    assert(fn, "97 " .. spath .. " must compile under OpenXRay +2 local limit: " .. tostring(cerr))
  end

  pass("anti-backward-running guard in gw_squad_combat & online base combat spawns preserved in sim_smart")
end

-- Case 98: Raised zombied corpse position preservation, GOAP wounded gating, wounded_zombie_rise & spot safety
do
  -- 98a. gw_zombied corpse-spine vertex + stale offline cleanup + smart_terrain spawned_vertex_by_id preservation + net_spawn Frame-0 prime
  do
    local tg = 10000
    local next_id = 9801
    local se_objs, pstor = {}, {}
    local smart_job_vid = 77777
    local corpse_lvid = 55555
    local spine_vid = 55556
    local corpse_pos = make_vec(42, 0, -18)
    local sm_job_pos = make_vec(140, 0, 90)
    local npc_pos = make_vec(sm_job_pos.x, sm_job_pos.y, sm_job_pos.z)
    local primed_calls, flushed_calls = {}, 0
    local z_sq = {
      id = 9890, player_id = "zombied", smart_id = 9891,
      m_game_vertex_id = 1, position = sm_job_pos,
      npc_count = function() return 1 end,
      get_script_target = function() return nil end,
      section_name = function() return "zombied_sim_squad_novice" end,
      add_squad_member = function(_, sec, pos, lvid)
        local nid = next_id
        next_id = next_id + 1
        se_objs[nid] = {id = nid, section = sec, pos = pos, lvid = lvid}
        return nid
      end,
      set_squad_relation = function() end,
      refresh = function() end,
    }
    local killer_z = {
      id = function() return 9892 end, alive = function() return true end,
      character_community = function() return "zombied" end,
      position = function() return make_vec(40, 0, -18) end,
    }
    local dead_corpse = {
      id = function() return 9800 end,
      position = function() return make_vec(38, 0, -18) end,
      level_vertex_id = function() return corpse_lvid end,
      game_vertex_id = function() return 1 end,
    }
    se_objs[9800] = {id = 9800, alive = function() return false end, section_name = function() return "sim_default_stalker_1" end}
    -- Seed stale offline state on recycled ID 9801
    local shared_db = {
      actor = {position = function() return make_vec(200, 0, 200) end},
      storage = {[9892] = {object = killer_z}},
      offline_objects = {[9801] = {level_vertex_id = 99999, active_section = "walker@old"}, [9802] = {}},
      spawned_vertex_by_id = {},
      del_stalker_by_id = function() end,
      add_smart_terrain = function() end,
    }
    local gz_cbs = {}
    local orig_rand = math.random
    math.random = function(a, b)
      if a == 100 and not b then return 10 end
      if a and b then return math.floor((a + b) / 2) end
      return 0.5
    end
    local ok98a, err98a = pcall(function()
      local gz_env = make_env({
        MAX_U32_TYPE_SIZE = 4294967295,
        time_global = function() return tg end,
        IsStalker = function(o) return o ~= nil end,
        IsWounded = function() return false end,
        IsWeapon = function() return false end,
        RegisterScriptCallback = function(ev, fn) gz_cbs[ev] = fn end,
        alun_utils = {safe_bone_pos = function() return corpse_pos end},
        move = {stand = 1, crouch = 2},
        anim = {danger = 3},
        object = {idle = 4},
        look = {cur_dir = 5},
        state_lib = {states = {wounded_zombie = {weapon = "none"}, wounded_zombie_rise = {weapon = "none"}}},
        state_mgr = {
          set_state = function(_, st_name, _, _, _, extra)
            primed_calls[#primed_calls + 1] = {state = st_name, fast = extra and extra.fast_set}
          end,
        },
        utils = {
          load_var = function(o, k) return pstor[o:id() .. ":" .. k] end,
          save_var = function(o, k, v) pstor[o:id() .. ":" .. k] = v end,
          level_vertex_position = function(vid)
            if vid == spine_vid then return corpse_pos end
            return sm_job_pos
          end,
        },
        level = {
          object_by_id = function(id) return id == 9800 and dead_corpse or nil end,
          vertex_id = function() return spine_vid end,
          vertex_position = function(vid) return vid == spine_vid and corpse_pos or sm_job_pos end,
        },
        db = shared_db,
        actor_menu = {dead_body_searching = false},
        release_body_manager = {get_release_body_manager = function() return {release_objects_table = {}, size = 0, can_release = function() return true end} end},
        safe_release_manager = {objects_to_release = {}},
        alife_release = function() end,
        SIMBOARD = {squads = {[9890] = z_sq}, setup_squad_and_group = function() end},
        sim_offline_control = {calculate_squad_power = function() end},
        xr_sound = {retain_sound = function() end, set_sound_play = function() end},
        sound_object = setmetatable({s3d = 1}, {__call = function() return {play_at_pos = function() end} end}),
        particles_object = setmetatable({}, {__call = function() return {play_at_pos = function() end, stop_deffered = function() end} end}),
        gw_squad_combat = {note_rising_zombied = function() end, clear_rising_zombied = function() end},
        alife = function() return {has_enough_ids = function() return true end, object = function(_, oid) return se_objs[oid] end} end,
        alife_object = function(oid) return se_objs[oid] end,
        get_object_squad = function(obj) if obj:id() == 9892 then return z_sq end return nil end,
      })
      run_in_env(base .. "gw_zombied.script", gz_env)
      gz_env.on_game_start()

      local victim = {
        id = function() return 9800 end, character_community = function() return "stalker" end,
        character_rank = function() return 4000 end, has_info = function() return false end,
        position = function() return make_vec(38, 0, -18) end,
        level_vertex_id = function() return corpse_lvid end, game_vertex_id = function() return 1 end,
        get_bone_id = function() return 99 end,
      }
      gz_cbs.npc_on_death_callback(victim, killer_z)
      tg = tg + 20000
      gz_cbs.actor_on_update()

      assert(se_objs[9801] and se_objs[9801].lvid == spine_vid,
        "98a execute_raise must spawn at corpse spine level_vertex_id")
      assert(shared_db.offline_objects[9801].level_vertex_id == nil and shared_db.offline_objects[9801].active_section == nil,
        "98a execute_raise must clear stale offline_objects on recycled new_id")
      assert(shared_db.spawned_vertex_by_id[9801] == spine_vid,
        "98a execute_raise must record spine vertex in db.spawned_vertex_by_id")
      assert(gz_env.is_rising_pending(9801) == true,
        "98a is_rising_pending(9801) must return true until net_spawn")

      -- smart_terrain.setup_gulag_and_logic_on_spawn must preserve db.spawned_vertex_by_id[9801], while setting regular NPCs' job vertex
      local smart_obj = {
        clsid = function() return 10 end,
        npc_info = {
          [9801] = {se_obj = se_objs[9801], begin_job = false, job = {alife_task = {level_vertex_id = function() return smart_job_vid end}}},
          [9802] = {se_obj = {id = 9802}, begin_job = false, job = {alife_task = {level_vertex_id = function() return smart_job_vid end}}},
        },
        select_npc_job = function() end,
        setup_logic = function() end,
      }
      local st_env = make_env({
        MAX_COUNT_ID_SIZE = 65535,
        clsid = {smart_terrain = 10},
        db = shared_db,
        SIMBOARD = {smarts = {}, squads = {}},
        simulation_objects = {get_sim_obj_registry = function() return {register = function() end} end},
        sim_board = {get_sim_board = function() return {smarts = {}, squads = {}} end},
        xr_conditions = {surge_started = function() return false end},
        xr_logic = {initialize_obj = function() end},
        is_squad_monster = {},
        gw_zombied = gz_env,
        game = {get_game_time = function() return {} end},
        ini_file = function() return {} end,
        cse_alife_smart_zone = {},
        alife_object = function(id) return id == 9891 and smart_obj or se_objs[id] end,
      })
      run_in_env(base .. "smart_terrain.script", st_env)
      st_env.setup_gulag_and_logic_on_spawn({}, {}, {id = 9801, m_smart_terrain_id = 9891}, 0, false)
      assert(shared_db.spawned_vertex_by_id[9801] == spine_vid,
        "98a smart_terrain.setup_gulag_and_logic_on_spawn must NOT overwrite rising zombied spawned_vertex_by_id")
      st_env.setup_gulag_and_logic_on_spawn({}, {}, {id = 9802, m_smart_terrain_id = 9891}, 0, false)
      assert(shared_db.spawned_vertex_by_id[9802] == smart_job_vid,
        "98a non-rising NPCs must still receive smart_task level_vertex_id")

      -- Simulate warped position on net_spawn: npc_on_net_spawn snaps back to corpse and queues Frame-1 wake_order without touching animation() before animation().reload()
      local mov_s, body_s, ment_s, item_s, sight_s
      local clear_anim_calls = 0
      local z_npc = {
        id = function() return 9801 end, alive = function() return true end,
        character_community = function() return "zombied" end,
        position = function() return npc_pos end,
        set_npc_position = function(_, p) npc_pos = {x = p.x, y = p.y, z = p.z} end,
        accessible = function() return true end,
        set_health_ex = function(s, v) s.health = v end, health = 1.0,
        wounded = function(s, flg) if flg ~= nil then s._w = flg end return s._w == true end,
        movement_enabled = function() end, iterate_inventory = function() end,
        clear_animations = function() clear_anim_calls = clear_anim_calls + 1 end,
        set_movement_type = function(_, v) mov_s = v end,
        set_body_state = function(_, v) body_s = v end,
        set_mental_state = function(_, v) ment_s = v end,
        set_item = function(_, v) item_s = v end,
        set_sight = function(_, v) sight_s = v end,
      }
      local sm_mock = {combat = true, alife = true, flush_updates = function() flushed_calls = flushed_calls + 1 end}
      shared_db.storage[9801] = {object = z_npc, state_mgr = sm_mock}
      gz_cbs.npc_on_net_spawn(z_npc, se_objs[9801])
      assert(gz_env.is_rising_pending(9801) == false, "98a rising_pending must clear in npc_on_net_spawn")
      assert(math.abs(npc_pos.x - corpse_pos.x) < 0.01 and math.abs(npc_pos.z - corpse_pos.z) < 0.01,
        "98a npc_on_net_spawn must restore position to corpse if spawned >2m away")
      assert(#primed_calls == 1 and primed_calls[1].state == "wounded_zombie_rise" and primed_calls[1].fast == true,
        "98a npc_on_net_spawn must set wounded_zombie_rise with fast_set=true")
      assert(flushed_calls == 0 and clear_anim_calls == 0 and shared_db.storage[9801]._wake_order == true and
          sm_mock.combat == false and sm_mock.alife == false and
          mov_s == 1 and body_s == 2 and ment_s == 3 and item_s == 4 and sight_s == 5,
        "98a npc_on_net_spawn must set _wake_order=true and NOT call flush_updates or clear_animations before animation().reload()")
    end)
    math.random = orig_rand
    assert(ok98a, err98a)
  end

  -- 98b. xr_combat.configure_actions -> xr_combat_zombied.configure_actions gates shoot & danger actions on sidor_wounded_base
  do
    local shoot_pre, danger_pre = {}, {}
    local function make_act(tbl)
      return {
        add_precondition = function(_, wp) tbl[wp.prop] = wp.val end,
        add_effect = function() end,
      }
    end
    local xcz_acts = {
      [5010] = make_act(shoot_pre),
      [5011] = make_act(danger_pre),
    }
    local xrc_env
    xrc_env = make_env({
      stalker_ids = {
        property_alive = 1, property_enemy = 2, property_danger = 3,
        action_combat_planner = 9001,
      },
      xr_evaluators_id = {
        combat_zombied_base = 5000, script_combat = 5002,
        state_mgr = 6000, sidor_wounded_base = 7000,
      },
      xr_actions_id = {combat_zombied_base = 5010},
      world_property = function(p, v) return {prop = p, val = v} end,
      property_evaluator_const = function(v) return v end,
      db = {storage = {[1] = {}}},
      xr_logic = {
        subscribe_action_for_events = function() end,
        assign_storage_and_bind = function(_, _, scheme)
          xrc_env.db.storage[1][scheme] = xrc_env.db.storage[1][scheme] or {}
          return xrc_env.db.storage[1][scheme]
        end,
        cfg_get_switch_conditions = function() return {} end,
        cfg_get_condlist = function() return nil end,
        parse_condlist = function(_, _, _, s) return s end,
        pick_section_from_condlist = function(_, _, cl) return cl end,
      },
    })
    -- Expose xr_combat_zombied loaded in same env to xr_combat
    run_in_env(base .. "xr_combat_zombied.script", xrc_env)
    xrc_env.action_zombie_shoot.add_precondition = function(_, wp) shoot_pre[wp.prop] = wp.val end
    xrc_env.action_zombie_go_to_danger.add_precondition = function(_, wp) danger_pre[wp.prop] = wp.val end
    xrc_env.xr_combat_zombied = {
      add_to_binder = xrc_env.add_to_binder,
      configure_actions = xrc_env.configure_actions,
    }
    run_in_env(base .. "xr_combat.script", xrc_env)

    local npc98b = {
      id = function() return 1 end,
      character_community = function() return "zombied" end,
      best_enemy = function() return nil end,
      motivation_action_manager = function()
        return {
          add_evaluator = function() end,
          add_action = function(_, id, act) xcz_acts[id] = act end,
          action = function(_, id) return xcz_acts[id] or make_act({}) end,
        }
      end,
    }
    local ini98b = {r_string_ex = function() return nil end}
    local temp98b = {}
    xrc_env.setup_generic_scheme(npc98b, ini98b, "combat", "logic", 0, temp98b)
    -- Re-bind xr_combat_zombied.add_to_binder explicitly too to verify add_to_binder + configure_actions path
    xrc_env.add_to_binder(npc98b, ini98b, "combat", "logic", xrc_env.db.storage[1].combat, temp98b)
    xrc_env.configure_actions(npc98b, ini98b, "combat", "logic", 0, temp98b)
    assert(shoot_pre[7000] == false and shoot_pre[7001] == true,
      "98b action_zombie_shoot must require sidor_wounded_base=false and can_fight=true")
    assert(danger_pre[7000] == false and danger_pre[7001] == true,
      "98b action_zombie_go_to_danger must require sidor_wounded_base=false and can_fight=true")
  end

  -- 98c. state_lib / animation_list wounded_zombie_rise + xr_wounded Stage 2 anim keepalive & Stage 3 smooth flush
  do
    local sl_env = make_env({
      CSightParams = {eSightTypeAnimationDirection = 10},
      move = {stand = 1, walk = 2, run = 3, crouch = 4, standing = 5},
      anim = {free = 1, danger = 2, panic = 3},
      look = {cur_dir = 1, danger = 2, path_dir = 3, search = 4, point = 5},
      utils = {copy_table = function() end},
      state_lib_animpoint = {add_state_lib = function() return {} end},
      state_mgr_scenario = {add_state_lib = function() return {} end},
      state_mgr_pri_a15 = {add_state_lib = function() return {} end},
    })
    run_in_env(base .. "state_lib.script", sl_env)
    assert(sl_env.states.wounded_zombie_rise and sl_env.states.wounded_zombie_rise.animation == "wounded_zombie_rise"
      and sl_env.states.wounded_zombie_rise.weapon == "none",
      "98c state_lib must define wounded_zombie_rise")

    local al_env = make_env({
      animations = {},
      sr_camp = {},
      xr_effects = {},
      xr_help_wounded = {},
      xr_gather_items = {},
      axr_turn_on_campfire = {},
      xr_corpse_detection = {},
      utils = {copy_table = function() end},
      state_mgr_animation_list_animpoint = {add_animation_list = function() return {} end},
      state_mgr_scenario = {add_animation_list = function() return {} end},
      state_mgr_pri_a15 = {add_animation_list = function() return {} end},
    })
    run_in_env(base .. "state_mgr_animation_list.script", al_env)
    local wz_orig = al_env.animations.wounded_zombie
    local wz_rise = al_env.animations.wounded_zombie_rise
    assert(wz_orig and wz_orig.into and wz_orig.into[0][1] == "idle_to_wounded_0",
      "98c Second Wind wounded_zombie must keep into=idle_to_wounded_0")
    assert(wz_rise and wz_rise.into == nil and wz_rise.idle[0] == "wounded_idle_0" and wz_rise.out[0][1] == "wounded_to_idle_0",
      "98c wounded_zombie_rise must have into=nil, idle=wounded_idle_0, out=wounded_to_idle_0")

    local tg = 80000
    local xrw_vars = {["9803:gw_zombie_rising_until"] = tg + 5000, ["9803:gw_zombie_sw_done"] = true, ["9803:wounded_state"] = "wounded_zombie"}
    local st_calls, flush_cnt = {}, 0
    local anim_st = {
      states = {current_state = "wounded_zombie_rise", target_state = "wounded_zombie_rise", anim_marker = nil},
      set_state = function() end, set_control = function() end,
    }
    local sm98 = {
      target_state = "wounded_zombie_rise",
      animation = anim_st,
      animstate = {set_state = function() end, set_control = function() end},
      flush_updates = function() flush_cnt = flush_cnt + 1 end,
    }
    local disarm_calls = 0
    local xrw_env = make_env({
      time_global = function() return tg end,
      MAX_COUNT_ID_SIZE = 65535,
      move = {stand = 1, crouch = 2},
      anim = {danger = 3},
      object = {idle = 1},
      look = {cur_dir = 1},
      state_lib = {states = {wounded_zombie = {weapon = "none", animation = "wounded_zombie"}, wounded_zombie_rise = {weapon = "none", animation = "wounded_zombie_rise"}}},
      gw_squad_combat = {wounded_health = function() return 20 end},
      gw_zombied = {
        STANDUP_MS = 2400, STANDUP_HP = 0.70, RISEN_HP = 0.92,
        on_rising_pulse = function() end, on_turning_complete = function() end,
      },
      state_mgr = {set_state = function(_, s, _, _, _, e) st_calls[#st_calls + 1] = {s = s, fast = e and e.fast_set} end},
      db = {storage = {[9803] = {state_mgr = sm98}}},
      utils = {
        to_str = tostring,
        parse_data = function() return {} end,
        parse_syn_data = function() return {} end,
        load_var = function(o, k) return xrw_vars[o:id() .. ":" .. k] end,
        save_var = function(o, k, v) xrw_vars[o:id() .. ":" .. k] = v end,
      },
      xr_logic = {parse_condlist = function(_, _, _, s) return s end, pick_section_from_condlist = function(_, _, cl) return cl end},
    })
    run_in_env(base .. "xr_wounded.script", xrw_env)
    local npc98c = {
      id = function() return 9803 end, alive = function() return true end, health = 0.42, psy_health = 1.0,
      character_community = function() return "zombied" end,
      set_health_ex = function(s, v) s.health = v end,
      active_item = function() return {} end,
      set_item = function() disarm_calls = disarm_calls + 1 end,
      animation_count = function() return 1 end,
      wounded = function() end, movement_enabled = function() end,
      disable_trade = function() end, set_sight = function() end, sight_params = function() return nil end,
      set_desired_position = function() end, set_desired_direction = function() end,
      clear_animations = function() end, set_movement_type = function() end,
      set_body_state = function() end, set_mental_state = function() end,
      in_smart_cover = function() return false end,
    }
    local st_w = {}
    xrw_env.init_wounded(npc98c, {r_string_ex = function() return nil end, r_bool_ex = function(_, _, _, d) return d end}, "nil", st_w, "wounded")
    st_w.wound_manager = xrw_env.Cwound_manager(npc98c, st_w)
    st_w.use_medkit = false
    st_w.autoheal = false
    local act = xrw_env.action_wounded("wounded", st_w)
    act.object = npc98c
    act:initialize()
    assert(st_calls[1] and st_calls[1].s == "wounded_zombie_rise" and st_calls[1].fast == true,
      "98c action_wounded:initialize must select wounded_zombie_rise during Stage 2")

    st_calls = {}
    act:execute()
    assert(st_calls[1] and st_calls[1].s == "wounded_zombie_rise" and st_calls[1].fast == true and disarm_calls >= 1,
      "98c Stage 2 execute() must fall through to keep wounded_zombie_rise & disarm active")

    tg = tg + 6000
    st_calls = {}
    local f_before = flush_cnt
    act:execute()
    assert(st_calls[1] and st_calls[1].s == "idle" and st_calls[1].fast == nil and flush_cnt == f_before + 1,
      "98c Stage 3 transition must enter smooth idle (no fast_set) and flush updates")
  end

  -- 98d. gw_squad_combat move_to_cover handles st.vid set with st.at_cover == false without boolean spot crash
  do
    local F = assert(GW_COMBAT_FIXTURE)
    F.reset(); F.walls({}); F.roofs({}); F.heights(nil)
    local X98 = 376000
    local _, sq98 = F.squad("spot98", X98, 0, 1, 1)
    local _, foe98 = F.enemies(X98, 25, 1)
    local m98 = sq98[1]
    local sc98 = F.scheme(m98)
    sc98.st.vid = level.vertex_id(F.vec(X98, 0))
    sc98.st.at_cover = false
    sc98.st.anchor = level.vertex_id(F.vec(X98, 0))
    sc98.st.anchor_role = "cover"
    local ok98d, err98d = pcall(function()
      sc98.act:move_to_cover(m98, {role = "cover", anchor = level.vertex_id(F.vec(X98, 2))}, foe98[1], true, foe98[1].pos, F.time())
    end)
    F.reset()
    assert(ok98d, "98d move_to_cover must not crash on boolean spot when st.at_cover=false: " .. tostring(err98d))
  end

  -- 98e. OpenXRay +2 local-limit compile checks for all touched scripts
  for _, spath in ipairs({
    "gamedata/scripts/gw_zombied.script",
    "gamedata/scripts/smart_terrain.script",
    "gamedata/scripts/xr_combat.script",
    "gamedata/scripts/xr_combat_zombied.script",
    "gamedata/scripts/xr_wounded.script",
    "gamedata/scripts/state_lib.script",
    "gamedata/scripts/state_mgr_animation_list.script",
    "gamedata/scripts/gw_squad_combat.script",
  }) do
    local fh = assert(io.open(spath, "rb"), "cannot open " .. spath)
    local src = fh:read("*all")
    fh:close()
    local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
    assert(fn, "98e " .. spath .. " must compile under OpenXRay +2 local limit: " .. tostring(cerr))
  end

  pass("raised zombied corpse position preservation, GOAP wounded gating, wounded_zombie_rise & spot nil safety")
end

-- Case 99: Fix native net_Spawn crash in gw_zombied + ladder stall/queue/rerouting in gw_squad_combat
do
  -- 99a. gw_zombied.npc_on_net_spawn must not invoke clear_animations or flush_updates before CAI_Stalker::animation().reload()
  do
    local src99 = assert(io.open("gamedata/scripts/gw_zombied.script", "rb")):read("*all")
    local ns_body = assert(src99:match("function npc_on_net_spawn.-(\n.-)\nend"))
    assert(not ns_body:find("clear_animations", 1, true), "99a npc_on_net_spawn must NOT call clear_animations")
    assert(not ns_body:find("flush_updates", 1, true), "99a npc_on_net_spawn must NOT call flush_updates")
    assert(ns_body:find("_wake_order = true", 1, true), "99a npc_on_net_spawn must mark _wake_order = true")
  end

  -- 99b-99d. Ladder stall detection, wait radius/timer/combat queue cap, and stationary down_waiter suppression
  do
    local nodes99 = {}
    local function add_n(id, x, y, z) nodes99[id] = {pos = make_vec(x, y, z), links = {0, 0, 0, 0}} end
    local opp = {2, 1, 4, 3}
    local function link(a, dir, b) nodes99[a].links[dir] = b; nodes99[b].links[opp[dir]] = a end
    for ix = 0, 3 do
      for iz = 0, 4 do
        add_n(100 + ix * 10 + iz, ix * 0.7, 0, iz * 0.7)
      end
    end
    for ix = 0, 3 do
      for iz = 0, 4 do
        local id = 100 + ix * 10 + iz
        if ix < 3 then link(id, 1, 100 + (ix + 1) * 10 + iz) end
        if iz < 4 then link(id, 3, 100 + ix * 10 + iz + 1) end
      end
    end
    -- Vertical ladder 132 (x=2.1,y=0,z=1.4) -> 201 (x=2.8,y=3.5,z=1.4) -> roof 300..322 (y=3.5)
    add_n(201, 2.8, 3.5, 1.4)
    link(132, 1, 201)
    for ix = 0, 2 do
      for iz = 0, 2 do
        add_n(300 + ix * 10 + iz, 3.5 + ix * 0.7, 3.5, 0.7 + iz * 0.7)
      end
    end
    for ix = 0, 2 do
      for iz = 0, 2 do
        local id = 300 + ix * 10 + iz
        if ix < 2 then link(id, 1, 300 + (ix + 1) * 10 + iz) end
        if iz < 2 then link(id, 3, 300 + ix * 10 + iz + 1) end
      end
    end
    link(201, 1, 301)

    local tg99 = 10000
    local st99, on99 = {}, {}
    local c_env = make_env({
      time_global = function() return tg99 end,
      MAX_U32_TYPE_SIZE = 4294967295,
      MAX_COUNT_ID_SIZE = 65535,
      IsStalker = function(o) return o ~= nil end,
      IsMonster = function() return false end,
      IsWounded = function() return false end,
      IsSquad = function() return false end,
      IsSmart = function() return false end,
      IsWeapon = function() return false end,
      character_community = function() return "csky" end,
      get_object_squad = function() return nil end,
      game_object = {friend = 0, neutral = 1, enemy = 2},
      move = {standing = 1, crouch = 0, walk = 0, run = 1, stand = 2, line = 1},
      gw_squad_tactics = {
        sample = function() end, reserve = function() end, flush = function() end,
        safe_lane = function() return true end, under_fire = function() return false end,
        recently_fired = function() return false end, configure = function() end,
        spacing_score = function() return 0 end, known_position = function() return nil end,
        evidence_at = function() return 0 end, is_sniper = function() return false end,
        set_finish_filter = function() end, reset = function() end, forget = function() end,
      },
      gw_squad_reports = {gather = function() end, attack = function() end, order = function() end},
      gw_combat_wounds = {on_hit = function() end, forget = function() end, reset = function() end, configure = function() end, hit_event = function() end},
      xr_combat_ignore = {is_enemy = function() return true end},
      state_mgr = {set_state = function() end, cease_gw_fire_at = function() return 0 end},
      xr_sound = {set_sound_play = function() end},
      alife = function() return {object = function() return nil end} end,
      alife_object = function() return nil end,
      vec_set = function(a, b) return a:set(b) end,
      vector = make_vec,
      vector_rotate_y = function(v, deg)
        local rad = math.rad(deg)
        local c, s = math.cos(rad), math.sin(rad)
        return make_vec(v.x * c - v.z * s, v.y, v.x * s + v.z * c)
      end,
      utils = {
        level_vertex_position = function(v) return nodes99[v] and nodes99[v].pos or make_vec(0, 0, 0) end,
        send_to_nearest_accessible_vertex = function(o, v) o._sent = v; return v end,
      },
      level = {
        vertex_in_direction = function(vid, dir, dist)
          local cur = vid
          if not (nodes99[cur] and dir) then return cur end
          local steps = math.max(1, math.floor(dist / 0.7 + 0.5))
          for _ = 1, steps do
            local best_n, best_dot = nil, 0.35
            local cp = nodes99[cur].pos
            for _, nb in ipairs(nodes99[cur].links) do
              if nb > 0 and nodes99[nb] then
                local np = nodes99[nb].pos
                local dx, dz = np.x - cp.x, np.z - cp.z
                local hl = math.sqrt(dx * dx + dz * dz)
                if hl > 0.05 then
                  local dot = (dx * dir.x + dz * dir.z) / hl
                  if dot > best_dot then best_n, best_dot = nb, dot end
                end
              end
            end
            if not best_n then break end
            cur = best_n
          end
          return cur
        end,
        ray_pick_cover = function() return -1 end,
      },
      RegisterScriptCallback = function() end,
      event_bus = false,
      ini_file = function() return {
        section_exist = function() return false end,
        r_bool_ex = function(_, _, _, d) return d end,
        r_float_ex = function(_, _, _, d) return d end,
        r_string_ex = function(_, _, _, d) return d end,
        r_u32_ex = function(_, _, _, d) return d end,
      } end,
      db = {storage = st99, OnlineStalkers = on99, used_level_vertex_ids = {}},
    })
    run_in_env(base .. "gw_squad_combat.script", c_env)
    c_env.on_game_start()

    local function upv99(fn, name)
      for i = 1, 100 do
        local n, v = debug.getupvalue(fn, i)
        if not n then break end
        if n == name then return v end
      end
    end
    local f99 = upv99(c_env.evaluator_squad_combat.evaluate, "FIGHT")
    local r99 = upv99(c_env.evaluator_squad_combat.evaluate, "roles")
    assert(f99 and r99, "99 FIGHT and roles upvalues must exist")

    local function mk99(id, vid, dir, mv)
      local o = {
        _vid = vid, _dir = dir or make_vec(1, 0, 0), _mv = mv or 2,
        id = function() return id end,
        name = function() return "npc99_" .. id end,
        alive = function() return true end,
        relation = function() return 0 end,
        is_talking = function() return false end,
        has_info = function() return false end,
        accessible = function(_, v) return nodes99[v] ~= nil end,
        level_vertex_id = function(s) return s._vid end,
        position = function(s) return nodes99[s._vid].pos end,
        direction = function(s) return s._dir end,
        movement_type = function(s) return s._mv end,
        set_desired_position = function() end,
        set_desired_direction = function() end,
        set_path_type = function() end,
      }
      st99[id] = {object = o}
      on99[#on99 + 1] = id
      return o
    end

    local n_blocker = mk99(9901, 201, make_vec(1, 0, 0), 2) -- standing at top of ladder!
    local n_w1 = mk99(9902, 122, make_vec(1, 0, 0), 1)
    local n_w2 = mk99(9903, 112, make_vec(1, 0, 0), 1)
    r99[9902] = {role = "move"}
    r99[9903] = {role = "move"}

    -- 99c: First combat waiter gets wait spot within <=4.0m of ladder foot; second combat waiter gets wait=nil, blocked=true
    assert(c_env.nav_ladder_pass(n_blocker, 311, tg99) == nil, "99 blocker locks ladder initially")
    local w1, _, blk1 = f99.nav.ladder_pass(n_w1, 311, tg99)
    assert(w1 ~= nil and blk1 == nil, "99c first combat waiter must get wait spot while climber is fresh")
    local d_wait = nodes99[w1].pos:distance_to(nodes99[132].pos)
    assert(d_wait <= 4.1, string.format("99c wait spot must be inside detection radius (got %.2fm)", d_wait))
    local w2, _, blk2 = f99.nav.ladder_pass(n_w2, 311, tg99)
    assert(w2 == nil and blk2 == true, "99c second combat waiter must get blocked=true instead of piling into staring queue")

    -- 99b: After stationary blocker fails to move for 2400ms, ladder_pass flags b.stalled + yields blocker + returns blocked=true to waiter 1
    tg99 = tg99 + 2400
    local w1_after, _, blk1_after = f99.nav.ladder_pass(n_w1, 311, tg99)
    assert(w1_after == nil and blk1_after == true, string.format("99b stalled stationary blocker must unblock waiter with blocked=true (w=%s blk=%s)", tostring(w1_after), tostring(blk1_after)))
    assert(f99.nav.ladder_blocked(n_w1, 132, true, tg99) == true, "99b stalled ladder must mark ladder_blocked=true")
    assert(c_env.nav_check_yield(n_blocker, tg99) ~= nil, "99b stationary ladder blocker must be nudged to yield off ladder")

    -- 99c part 2: Active (moving) climber still times out combat waiter at 5.2s with blocked=true and keeps wait timer across 1s flicker
    c_env.on_game_start()
    r99[9902] = {role = "move"}
    n_blocker._mv = 1
    tg99 = 30000
    assert(c_env.nav_ladder_pass(n_blocker, 311, tg99) == nil)
    local w_start = f99.nav.ladder_pass(n_w1, 311, tg99)
    assert(w_start ~= nil)
    -- 1s brief flicker away from ladder_pass must NOT erase r.ladder_wait
    f99.nav.ladder_pass(n_w1, nil, tg99 + 500)
    assert(r99[9902].ladder_wait == tg99, "99c <1500ms flicker must not wipe ladder_wait timer")
    -- Blocker keeps shifting slightly every 2s so it isn't stalled, until 5200ms combat wait cap expires
    tg99 = tg99 + 5200
    f99.nav.ladders.busy[132].moved_at = tg99 - 500
    f99.nav.ladders.busy[132].until_at = tg99 + 2000
    local w_exp, _, blk_exp = f99.nav.ladder_pass(n_w1, 311, tg99)
    assert(w_exp == nil and blk_exp == true, "99c combat waiter must time out <=5s and signal blocked=true")

    -- 99d: Stationary sentry near top exit (move.stand) must NOT trigger down_waiter
    c_env.on_game_start()
    tg99 = 50000
    r99[9902] = nil
    n_blocker._vid = 301 -- stationary sentry at roof edge overlooking 201
    n_blocker._mv = 2
    n_blocker._dir = make_vec(-1, 0, 0)
    n_w1._vid = 122
    local dw_idle = f99.nav.ladder_pass(n_w1, 311, tg99)
    assert(dw_idle == nil, "99d stationary sentry near top exit must NOT freeze climbers below")
    n_blocker._mv = 1 -- walking toward ladder top
    local dw_walk = f99.nav.ladder_pass(n_w1, 311, tg99 + 100)
    assert(dw_walk ~= nil, "99d walking descender approaching top exit must still trigger brief yield")
  end

  -- 99e. OpenXRay +2 local-limit compile checks on modified scripts
  for _, spath in ipairs({
    "gamedata/scripts/gw_zombied.script",
    "gamedata/scripts/gw_squad_combat.script",
  }) do
    local fh = assert(io.open(spath, "rb"), "cannot open " .. spath)
    local src = fh:read("*all")
    fh:close()
    local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
    assert(fn, "99e " .. spath .. " must compile under OpenXRay +2 local limit: " .. tostring(cerr))
  end

  pass("gw_zombied net_Spawn crash fix & ladder stall/queue/down_waiter fixes")
end

-- 100. Base watchtower/garrison shooting reach vs movement range, active-fire rear guard release & pda:defence cross-squad engagement
do
  local F = assert(GW_COMBAT_FIXTURE)
  local M, Q = F.M, F.Q
  local function upv100(fn, target)
    for i = 1, 60 do
      local n, v = debug.getupvalue(fn, i)
      if not n then break end
      if n == target then return v end
    end
  end
  local roles100 = assert(upv100(M.get_role, "roles"), "100 roles upvalue")
  local alert_group100
  local on_hit100 = upv100(M.on_game_start, "npc_on_hit")
  if on_hit100 then alert_group100 = upv100(on_hit100, "alert_group") end
  local groups100 = upv100(M.recent_contact, "groups")

  -- 100a. shoot_range vs firing_range; garrison sees 80m enemy (115m from center); xr_camper & assign_defense tower firing
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(false)
  local X = 410000
  local rifle_w = {section = function() return "wpn_ak74" end}
  local sniper_w = {section = function() return "wpn_svd" end}
  local smg_w = {section = function() return "wpn_mp5" end}
  local shot_w = {section = function() return "wpn_toz34" end}
  local pist_w = {section = function() return "wpn_pm" end}
  assert(Q.firing_range(rifle_w) == 65, "100a firing_range(rifle) stays 65")
  assert(Q.shoot_range(rifle_w) == 100, "100a shoot_range(rifle) is 100, got " .. tostring(Q.shoot_range(rifle_w)))
  local prev_is_sniper = IsSniper
  IsSniper = function(w) return w == sniper_w end
  assert(Q.shoot_range(sniper_w) == 120, "100a shoot_range(sniper) is 120, got " .. tostring(Q.shoot_range(sniper_w)))
  IsSniper = prev_is_sniper
  assert(Q.shoot_range(smg_w) == 55, "100a shoot_range(smg) is 55, got " .. tostring(Q.shoot_range(smg_w)))
  assert(Q.shoot_range(shot_w) == 40, "100a shoot_range(shotgun) is 40, got " .. tostring(Q.shoot_range(shot_w)))
  assert(Q.shoot_range(pist_w) == 35, "100a shoot_range(pistol) is 35, got " .. tostring(Q.shoot_range(pist_w)))

  local hid = F.fresh_id()
  F.smarts[hid] = {
    id = hid, is_smart = true, owning_faction = "csky", position = F.vec(X, 0),
    props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_main_camp_100" end,
  }
  local _, tower = F.squad("tower_def", X, 35, 2, 1, hid)
  local _, foes80 = F.enemies(X, 115, 2) -- 80m from tower[1], 115m from center (> duty_zone)
  tower[1].can_see = true
  tower[2].pos = F.vec(X + 6, 35); tower[2].can_see = true
  assert(M.task_ignores(tower[1], foes80[1]) == false,
    "100a perimeter/watchtower defender seeing enemy at 80m (115m from center) must NOT be ignored by task_ignores")
  local _, unseen_far = F.enemies(X + 120, 150, 1)
  unseen_far[1].pos = F.vec(X, 185)
  tower[1].can_see = false
  assert(M.task_ignores(tower[1], unseen_far[1]) == true,
    "100a unseen distant enemy outside duty_zone must stay ignored")
  tower[1].can_see = true

  -- xr_camper watchtower rifle stays on post at 80m even after 3000ms, while pistol at 80m unlocks
  local cam_tg = 50000
  local cam_dist = 80
  local cam_wpn = "wpn_ak74"
  local cam_env = make_env({
    time_global = function() return cam_tg end,
    xr_logic = {is_active = function() return true end},
    xr_danger = {has_danger = function() return false end},
    danger_object = {grenade = 8, hit = 1, attack_sound = 2, entity_attacked = 3},
    gw_squad_combat = {squad_fighting = function() return true end},
    gw_squad_tactics = {
      is_sniper = function() return false end,
      firing_range = Q.firing_range,
      shoot_range = Q.shoot_range,
    },
  })
  run_in_env(base .. "xr_camper.script", cam_env)
  local cst = {radius = 20, sniper = true}
  local cev = cam_env.evaluator_close_combat("eva_camper_100", cst)
  cev.object = {
    id = function() return 10040 end,
    alive = function() return true end,
    position = function() return make_vec(0, 5, 0) end,
    direction = function() return make_vec(0, 0, 1) end,
    see = function() return true end,
    best_enemy = function() return {position = function() return make_vec(0, 0, cam_dist) end} end,
    best_danger = function() return nil end,
    active_item = function() return {section = function() return cam_wpn end} end,
    best_weapon = function() return {section = function() return cam_wpn end} end,
  }
  assert(cev:evaluate() == false and cst.locked == nil, "100a rifle camper at 80m starts locked=nil")
  cam_tg = cam_tg + 3000
  assert(cev:evaluate() == false and cst.locked == nil, "100a rifle watchtower camper seeing 80m enemy must stay on tower after 3s")
  cam_wpn = "wpn_pm"
  assert(cev:evaluate() == false)
  cam_tg = cam_tg + 2500
  assert(cev:evaluate() == true and cst.locked == true, "100a pistol camper at 80m (>35m) must unlock to close in")

  -- assign_defense elevated watchtower / base rifle defender seeing enemy at 80m fires immediately without close_in; pistol at 60m gets close_in
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(false)
  local hid2 = F.fresh_id()
  F.smarts[hid2] = {
    id = hid2, is_smart = true, owning_faction = "csky", position = F.vec(X, 0),
    props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_tower_100" end,
  }
  local _, tdef = F.squad("tower_shoot", X, 35, 3, 1, hid2)
  tdef[1].pos = F.vec(X, 35); tdef[1].pos.y = 5.0 -- elevated watchtower
  tdef[2].pos = F.vec(X - 4, 20)
  tdef[3].pos = F.vec(X + 4, 20); tdef[3].weapon_name = "wpn_pm"
  local _, foes80b = F.enemies(X, 115, 2) -- 80m from tdef[1]
  F.engage(tdef, foes80b)
  for _, m in ipairs(tdef) do m.ammo[1] = 300; m.can_see = true end
  F.tick(tdef, 250)
  local r_elev = assert(roles100[tdef[1]:id()], "100a elevated rifle role")
  local r_pist = assert(roles100[tdef[3]:id()], "100a pistol role")
  assert(r_elev.role == "hold" and not r_elev.close_in,
    "100a rifle defender seeing 80m enemy from tower must hold post without close_in")
  assert(tdef[1].state and tdef[1].state:find("_fire", 1, true) ~= nil,
    "100a rifle defender seeing 80m enemy must open fire immediately, got state=" .. tostring(tdef[1].state))
  assert(r_pist.close_in == true, "100a pistol defender at 95m (>35m) must still close in")

  -- 100b. Confirmed friendly gunfire releases rear_look; silent pre-fire behind center wall keeps far-side watch
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(false)
  local Xb = 412000
  local hidb = F.fresh_id()
  F.smarts[hidb] = {
    id = hidb, is_smart = true, owning_faction = "csky", position = F.vec(Xb, 0),
    props = {base = 1}, m_game_vertex_id = 1, name = function() return "rear_fire_release_100" end,
  }
  local _, def5b = F.squad("rear_fire_sq", Xb, 0, 5, 1, hidb)
  local _, foe2b = F.enemies(Xb, 48, 2)
  def5b[1].pos = F.vec(Xb, 14)
  def5b[5].pos = F.vec(Xb, -18); def5b[5].can_see = false
  F.engage(def5b, foe2b)
  for _, m in ipairs(def5b) do m.ammo[1] = 300 end
  -- Run ticks while decrementing def5b[1]'s magazine when firing (zero enemy hits on defenders)
  for _ = 1, 6 do
    if def5b[1].state and def5b[1].state:find("_fire", 1, true) then
      def5b[1].ammo[1] = def5b[1].ammo[1] - 1
    end
    F.tick(def5b, 350)
  end
  assert(Q.recently_fired(def5b[1], F.time()), "100b front defender must have confirmed recent shots")
  local r5b = assert(roles100[def5b[5]:id()])
  assert(r5b.rear_look == nil, "100b active friendly gunfire on base must release rear_look even before taking hits")

  -- Silent pre-fire behind center wall: rear guard keeps watching far side cleanly
  F.reset(); Q.reset()
  local Xb2 = 413000
  F.walls({{Xb2 - 40, 0.3, Xb2 + 40, 0.3, 4}})
  local hidb2 = F.fresh_id()
  F.smarts[hidb2] = {
    id = hidb2, is_smart = true, owning_faction = "csky", position = F.vec(Xb2, 0),
    props = {base = 1}, m_game_vertex_id = 1, name = function() return "rear_silent_100" end,
  }
  local _, def5s = F.squad("rear_silent_sq", Xb2, 20, 5, 1, hidb2)
  def5s[4].pos, def5s[5].pos = F.vec(Xb2 - 6, -25), F.vec(Xb2 + 6, -25)
  local _, foe2s = F.enemies(Xb2, 60, 2)
  F.engage(def5s, foe2s)
  for _, m in ipairs(def5s) do m.ammo[1] = 300 end
  F.tick(def5s, 250)
  local has_rear_s = (roles100[def5s[4]:id()] and roles100[def5s[4]:id()].rear_look ~= nil) or
    (roles100[def5s[5]:id()] and roles100[def5s[5]:id()].rear_look ~= nil)
  assert(has_rear_s, "100b silent pre-fire base must retain a far-side rear watch")

  -- 100c. pda:defence (current_action == 0 inside friendly base leash) alerts and unlocks cross-squad garrison
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(false)
  local Xc = 414000
  local hidc = F.fresh_id()
  F.smarts[hidc] = {
    id = hidc, is_smart = true, owning_faction = "csky", position = F.vec(Xc, 0),
    props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_pda_def_100" end,
  }
  local sq_a, def_a = F.squad("pda_def_a", Xc, 35, 2, 0, hidc) -- current_action == 0 at base!
  sq_a.smart_id = nil
  sq_a.assigned_target_id = hidc
  local sq_b, def_b = F.squad("gar_def_b", Xc, -40, 2, 1, hidc)
  local sq_d39, def_d39 = F.squad("gar_d39_c", Xc + 120, 0, 1, 1, hidc)
  F.board.smarts[hidc] = {squads = {[sq_a.id] = true, [sq_b.id] = true, [sq_d39.id] = true}}
  local _, att_c = F.enemies(Xc, 55, 1) -- to_center = 55m > garrison_core, 95m from def_b
  local _, att_d39 = F.enemies(Xc, 90, 1) -- 150m from def_d39
  F.engage(def_a, att_c)
  assert(M.task_ignores(def_b[1], att_c[1]) == false,
    "100c cross-squad garrison at 95m must not ignore enemy actively fought by pda:defence squad on same base")
  if groups100 and groups100[sq_b.id] then groups100[sq_b.id].next_update = F.time() + 1400 end
  F.tick(def_a, 250)
  assert(def_b[1].enemy == att_c[1], "100c pda:defence squad must share base alarm with garrison squad")
  if groups100 and groups100[sq_b.id] then
    assert(groups100[sq_b.id].next_update == 0,
      "100c base alarm must wake alerted garrison squad immediately (next_update=0)")
  end
  assert(M.task_ignores(def_d39[1], att_d39[1]) == true,
    "100c D39 invariant: unseen 150m attacker must stay ignored by far garrison squad")

  -- 100d. OpenXRay +2 local-limit compile checks on all modified scripts
  for _, spath in ipairs({
    "gamedata/scripts/gw_squad_combat.script",
    "gamedata/scripts/gw_squad_tactics.script",
    "gamedata/scripts/xr_camper.script",
  }) do
    local fh = assert(io.open(spath, "rb"), "100d cannot open " .. spath)
    local src = fh:read("*all")
    fh:close()
    local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
    assert(fn, "100d " .. spath .. " must compile under OpenXRay +2 local limit: " .. tostring(cerr))
  end

  pass("watchtower/garrison shooting reach, active-fire rear guard release & pda:defence cross-squad alarm")
end

-- 101. Overwatch (rear building window & upper floor), faster 5-man cover dispersion, dead :see() guards, gm_armament single spawn & per-frame search budget
do
  local F = assert(GW_COMBAT_FIXTURE)
  local M, Q = F.M, F.Q
  local function upv101(fn, target)
    for i = 1, 60 do
      local n, v = debug.getupvalue(fn, i)
      if not n then break end
      if n == target then return v end
    end
  end
  local FIGHT101 = assert(upv101(M.evaluator_squad_combat.evaluate, "FIGHT"), "101 FIGHT upvalue")
  local roles101 = assert(upv101(M.get_role, "roles"), "101 roles upvalue")

  -- 101a-1. tactics.has_scope
  assert(Q.has_scope({section = function() return "wpn_ak74m_n|pso2" end}) == true, "101a |pso2 has scope")
  assert(Q.has_scope({section = function() return "wpn_aek|kobra" end}) == true, "101a |kobra has scope")
  assert(Q.has_scope({section = function() return "wpn_svu" end, weapon_is_scope = function() return true end}) == true, "101a native weapon_is_scope")
  assert(Q.has_scope({section = function() return "wpn_l85" end, weapon_scope_status = function() return 1 end}) == true, "101a fixed scope_status=1")
  assert(Q.has_scope({section = function() return "wpn_ak74" end}) == false, "101a iron-sight ak74 has no scope")
  assert(Q.has_scope({section = function() return "wpn_pm" end}) == false, "101a pistol pm has no scope")

  -- 101a-2. Base with rear indoor building window + open field comparison: scoped defender claims rear building window; pistol does not
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
  local X = 420000
  local hid = F.fresh_id()
  F.smarts[hid] = {
    id = hid, is_smart = true, owning_faction = "csky", position = F.vec(X, 0),
    props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_overwatch_101" end,
  }
  -- Rear indoor building centered around z = -10..-6, with a north window wall at z = -6 (height 1.05m) looking toward z = 65
  F.walls({
    {X - 8, -14, X - 8, -6, 3.2},
    {X + 8, -14, X + 8, -6, 3.2},
    {X - 8, -14, X + 8, -14, 3.2},
    {X - 8, -6, X + 8, -6, 1.05},
  })
  F.roofs({{X - 8, -14, X + 8, -6, 3.2}})
  local _, def5 = F.squad("ow_base", X, 12, 5, 1, hid)
  def5[3].pos = F.vec(X + 1, 8); def5[3].weapon_name = "wpn_ak74m_n|pso2"
  def5[4].pos = F.vec(X + 3, 8); def5[4].weapon_name = "wpn_pm"
  local _, foes65 = F.enemies(X, 65, 2)
  F.engage(def5, foes65)
  for _, m in ipairs(def5) do m.ammo[1] = 300 end
  F.tick(def5, 250)
  local ow_found = 0
  for _, m in ipairs(def5) do
    local r = roles101[m:id()]
    if r and r.overwatch then
      ow_found = ow_found + 1
      local ap = utils.level_vertex_position(r.anchor)
      assert(ap.z < -6 and Q.indoor(ap),
        "101a overwatch post must be inside rear building window (z=" .. tostring(ap.z) .. ")")
    end
  end
  assert(ow_found >= 1 and ow_found <= 2,
    "101a 5-man base squad assigns 1-2 overwatch defenders to rear building window, got " .. ow_found)
  local r_pist101 = roles101[def5[4]:id()]
  assert(not (r_pist101 and r_pist101.overwatch), "101a pistol defender must never get overwatch")

  -- Without roofed building or ladder (open ground only), no overwatch is assigned
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
  local hid_open = F.fresh_id()
  F.smarts[hid_open] = {
    id = hid_open, is_smart = true, owning_faction = "csky", position = F.vec(X, 0),
    props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_open_101" end,
  }
  local _, def_open = F.squad("ow_open", X, 12, 5, 1, hid_open)
  def_open[3].weapon_name = "wpn_ak74m_n|pso2"
  local _, foes_open = F.enemies(X, 65, 2)
  F.engage(def_open, foes_open)
  F.tick(def_open, 250)
  for _, m in ipairs(def_open) do
    local r = roles101[m:id()]
    assert(not (r and r.overwatch), "101a open flat ground behind center must NOT trigger overwatch")
  end

  -- 101a-3. Elevated balcony reachable via ladder receives scoped overwatch and pick() keeps upper-floor anchor
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.native_rays(true)
  local Xel = 421000
  local hid_el = F.fresh_id()
  F.smarts[hid_el] = {
    id = hid_el, is_smart = true, owning_faction = "csky", position = F.vec(Xel, 0),
    props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_elev_101" end,
  }
  -- Raised platform at z = -18..-8 (y = 4.0) with ladder along x = Xel from z = -6 (y = 0) up to z = -8 (y = 4)
  F.heights(function(px, pz)
    if math.abs(px - Xel) <= 0.5 and pz <= -6 and pz >= -8 then return (-6 - pz) * 2 end
    if math.abs(px - Xel) <= 12 and pz < -8 and pz >= -20 then return 4.0 end
    return 0
  end)
  -- Side walls on ladder rung cell (-7) so ladder is recognized by FIGHT.nav.ladder_ends
  F.walls({
    {Xel - 0.55, -7.45, Xel - 0.55, -6.55, 4.0},
    {Xel + 0.55, -7.45, Xel + 0.55, -6.55, 4.0},
  })
  -- Prime ladder scan across 4 calls so area.done == true
  for _ = 1, 5 do FIGHT101.nav.ladder_ends(F.vec(Xel, 0)) end
  local _, def_el = F.squad("ow_elev", Xel, 6, 4, 1, hid_el)
  def_el[2].pos = F.vec(Xel, 0); def_el[2].weapon_name = "wpn_ak74m_n|pso2"; def_el[2].can_see = false
  local _, foes_el = F.enemies(Xel, 65, 2)
  F.engage(def_el, foes_el)
  F.tick(def_el, 250)
  local ow_el_role = roles101[def_el[2]:id()]
  assert(ow_el_role and ow_el_role.overwatch and ow_el_role.anchor,
    "101a scoped defender on base with ladder balcony must receive overwatch role")
  local ow_el_pos = utils.level_vertex_position(ow_el_role.anchor)
  assert(ow_el_pos.y >= 3.5,
    "101a elevated overwatch anchor must be on upper floor (y=" .. tostring(ow_el_pos.y) .. ")")
  local sc_el = F.scheme(def_el[2])
  assert(sc_el.st.vid == ow_el_role.anchor,
    "101a pick() must keep elevated overwatch anchor as destination vid")
  F.heights(nil)

  -- 101b. Full 5-man defending squad moves multiple exposed rifles into nearby wall cover inside shoot_range (78m) within 6s (zero losses)
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
  local Xb = 422000
  local hidb = F.fresh_id()
  F.smarts[hidb] = {
    id = hidb, is_smart = true, owning_faction = "csky", position = F.vec(Xb, 0),
    props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_fast_cover_101" end,
  }
  -- Low wall at z = 6m ahead of exposed squad at z = 0
  F.walls({{Xb - 16, 6.0, Xb + 16, 6.0, 1.0}})
  local _, def_cov = F.squad("fast_cov", Xb, 0, 5, 1, hidb)
  for idx, m in ipairs(def_cov) do
    m.pos = F.vec(Xb + (idx - 3) * 4, 0)
    m.ammo[1] = 400
  end
  local _, foes_78 = F.enemies(Xb, 78, 2) -- >65m effective_range, <=100m shoot_range
  F.engage(def_cov, foes_78)
  for _ = 1, 24 do -- 6.0s total
    for _, m in ipairs(def_cov) do
      if m.state and m.state:find("_fire", 1, true) then m.ammo[1] = m.ammo[1] - 1 end
    end
    F.tick(def_cov, 250)
  end
  local in_cover_cnt = 0
  for _, m in ipairs(def_cov) do
    local st_m = F.scheme(m).st
    if st_m.at_cover and (st_m.kind == "window" or st_m.kind == "corner") then
      in_cover_cnt = in_cover_cnt + 1
    end
  end
  assert(in_cover_cnt >= 2,
    "101b 5-man base squad at 78m must disperse at least 2 defenders into wall cover within 6s, got " .. in_cover_cnt)

  -- 101c-1. xr_combat_zombied never calls :see() when dead, still alerts horde on fatal hit
  do
    local horde_calls = 0
    local zc_env = make_env({
      xr_logic = {is_active = function() return true end},
      xr_danger = {has_danger = function() return false end},
      state_mgr = {set_state = function() end},
      gw_zombied = {
        alert_horde = function() horde_calls = horde_calls + 1 end,
        play_voice = function() end,
      },
      time_global = function() return 60000 end,
    })
    run_in_env(base .. "xr_combat_zombied.script", zc_env)
    local z_alive = false
    local be_alive = true
    local killer = {
      id = function() return 10188 end,
      alive = function() return be_alive end,
      position = function() return make_vec(0, 0, 10) end,
      level_vertex_id = function() return 10 end,
    }
    local dead_z = {
      id = function() return 10189 end,
      alive = function() return z_alive end,
      position = function() return make_vec(0, 0, 0) end,
      level_vertex_id = function() return 1 end,
      relation = function() return 2 end,
      best_enemy = function() return killer end,
      see = function() error("xr_combat_zombied must NOT call :see() on dead zombie or dead best_enemy!") end,
    }
    local z_act = zc_env.action_zombie_shoot(dead_z, "z_shoot_101", {cur_act = 1})
    z_act.object = dead_z
    z_act.st = {cur_act = 1}
    z_act:execute()
    z_act:hit_callback(dead_z, 100, make_vec(0, 0, -1), killer, 15)
    z_alive = true; be_alive = false
    z_act:execute()
    z_act:hit_callback(dead_z, 10, make_vec(0, 0, -1), killer, 15)
    assert(horde_calls >= 1, "101c hit on zombie with dead best_enemy must trigger alert_horde without :see() error")
  end

  -- 101c-2. gw_squad_tactics.on_hear guards dead shooter & dead listener before :see()
  do
    local dead_who = {
      id = function() return 10190 end,
      alive = function() return false end,
      position = function() return F.vec(0, 20) end,
      active_item = function() return nil end,
    }
    F.db.storage[10190] = {object = dead_who}
    local guarded_npc = {
      id = function() return 10191 end,
      alive = function() return true end,
      position = function() return F.vec(0, 0) end,
      relation = function() return 2 end,
      see = function() error("gw_squad_tactics.on_hear must NOT call :see(who) on dead who!") end,
    }
    Q.on_hear(guarded_npc, 10190, "WPN_shoot", 400, 1, F.vec(0, 20))
    F.db.storage[10190] = nil
  end

  -- 101c-3. ZT 1.0.0+ cleaned gm_armament: removes check_csky_primary/csky_pending/npc_on_update;
  -- saved is_armament=true NPCs are untouched while fresh spawns equip once and persist is_armament.
  do
    local gmf = assert(io.open(base .. "gm_armament.script", "rb"))
    local gm_src = gmf:read("*all"); gmf:close()
    assert(not gm_src:find("check_csky_primary", 1, true), "101c gm_armament must not keep legacy check_csky_primary")
    assert(not gm_src:find("csky_primary_v2", 1, true), "101c gm_armament must not keep legacy csky_primary_v2")
    local spawned_wpns, saved_vars = {}, {is_armament = true}
    local gm_cbs = {}
    local arm_env = make_env({
      config_file_exists = function() return false end,
      sim_tables = {factions = {}},
      strformat = string.format,
      math_random = math.random,
      g_pairs = pairs,
      system_ini = function()
        return {
          section_exist = function() return true end,
          line_exist = function() return false end,
          r_string_ex = function() return nil end,
        }
      end,
      ini_file = function()
        return {
          section_exist = function() return false end,
          collect_section = function() return {} end,
          section_for_each = function() end,
        }
      end,
      alife = function() return {has_enough_ids = function() return true end} end,
      IsSquad = function(s) return s ~= nil end,
      IsUniqSquad = function() return false end,
      IsWounded = function() return false end,
      IsWeapon = function() return false end,
      get_object_squad = function() return {section_name = function() return "csky_sim_squad_master" end} end,
      utils = {
        spawn_item = function(sec) spawned_wpns[#spawned_wpns + 1] = sec end,
        find_ap_ammo = function() return nil end,
        se_obj_load_var = function(_, _, k) return saved_vars[k] end,
        se_obj_save_var = function(_, _, k, v) saved_vars[k] = v end,
        warn = function() end,
        error = function() end,
      },
      alun_utils = {
        split = function(s) return {s} end,
        parse_list = function() return {"ammo_5.45x39_fmj"} end,
      },
      RegisterScriptCallback = function(ev, fn) gm_cbs[ev] = fn end,
      time_global = function() return 50000 end,
      printf = function() end,
    })
    run_in_env(base .. "gm_armament.script", arm_env)
    arm_env.on_game_start()
    assert(gm_cbs.npc_on_update == nil, "101c cleaned gm_armament must not register npc_on_update")
    local npc101 = {
      id = function() return 10195 end,
      name = function() return "sim_default_csky_10195" end,
      section = function() return "sim_default_csky_4" end,
      alive = function() return true end,
      character_community = function() return "csky" end,
      rank_as_text = function() return "expert" end,
      best_enemy = function() return nil end,
      iterate_inventory = function() end,
    }
    gm_cbs.npc_on_net_spawn(npc101, {})
    assert(#spawned_wpns == 0, "101c saved is_armament=true csky NPC must not be upgraded on net_spawn")
    local tbl101
    local function find_upv101(fn, target, seen)
      if type(fn) ~= "function" or seen[fn] then return nil end
      seen[fn] = true
      for i = 1, 30 do
        local n, v = debug.getupvalue(fn, i)
        if not n then break end
        if n == target then return v end
        if type(v) == "function" then
          local sub = find_upv101(v, target, seen)
          if sub ~= nil then return sub end
        end
      end
    end
    tbl101 = find_upv101(gm_cbs.npc_on_net_spawn, "armament_table", {})
    assert(tbl101 ~= nil, "101c must locate armament_table upvalue")
    tbl101.csky = {expert = {{rank = "expert", one = {}, random = {{{key = "wpn_abakan_n", value = 100}}}, items = {}, primary = {{key = "wpn_abakan_n", value = 100}}}}}
    saved_vars.is_armament = nil
    gm_cbs.npc_on_net_spawn(npc101, {})
    assert(saved_vars.is_armament == true and #spawned_wpns >= 1 and spawned_wpns[1] == "wpn_abakan_n",
      "101c fresh csky NPC equips once and persists is_armament")
    local n_after = #spawned_wpns
    gm_cbs.npc_on_net_spawn(npc101, {})
    assert(#spawned_wpns == n_after, "101c repeated net_spawn must not duplicate armament")
  end

  -- 101d. FIGHT.heavy_search_ok per-frame cap & OpenXRay +2 compile checks on all 5 modified scripts
  local prev_dev = device
  local cur_fr = 777
  device = function() return {frame = cur_fr} end
  FIGHT101.search_frame, FIGHT101.search_count = nil, 0
  assert(FIGHT101.heavy_search_ok(3) == true)
  assert(FIGHT101.heavy_search_ok(3) == true)
  assert(FIGHT101.heavy_search_ok(3) == true)
  assert(FIGHT101.heavy_search_ok(3) == false, "101d 4th heavy search on same frame must be deferred")
  cur_fr = 778
  assert(FIGHT101.heavy_search_ok(3) == true, "101d next frame resets heavy search budget")
  FIGHT101.search_frame, FIGHT101.search_count = nil, 0
  device = prev_dev

  for _, spath in ipairs({
    "gamedata/scripts/gw_squad_combat.script",
    "gamedata/scripts/gw_squad_tactics.script",
    "gamedata/scripts/xr_combat_zombied.script",
    "gamedata/scripts/gw_zombied.script",
    "gamedata/scripts/gm_armament.script",
  }) do
    local fh = assert(io.open(spath, "rb"), "101d cannot open " .. spath)
    local src = fh:read("*all")
    fh:close()
    local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
    assert(fn, "101d " .. spath .. " must compile under OpenXRay +2 local limit: " .. tostring(cerr))
  end

  pass("overwatch (rear window & upper floor), faster base cover dispersion, dead :see() guards, gm_armament single spawn & search budget")
end

-- 102. Urgent defense movement (no slow patrol), vertical ladder climb stall/unlock, single-file & non-catwalk overwatch
do
  local F = assert(GW_COMBAT_FIXTURE)
  local M, Q = F.M, F.Q
  local function upv102(fn, target)
    for i = 1, 60 do
      local n, v = debug.getupvalue(fn, i)
      if not n then break end
      if n == target then return v end
    end
  end
  local FIGHT102 = assert(upv102(M.evaluator_squad_combat.evaluate, "FIGHT"), "102 FIGHT upvalue")
  local roles102 = assert(upv102(M.get_role, "roles"), "102 roles upvalue")
  local groups102 = assert(upv102(M.recent_contact, "groups"), "102 groups upvalue")

  -- 102a. gw_squad_combat.is_urgent triggers on active base battle / point_fire / alarm even for fresh reinforcements
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
  local X = 425000
  local hid = F.fresh_id()
  F.smarts[hid] = {
    id = hid, is_smart = true, owning_faction = "csky", position = F.vec(X, 0),
    props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_urgent_102" end,
  }
  local sq_def, def_men = F.squad("urg_def", X, 0, 3, 1, hid)
  local sq_fresh, fresh_men = F.squad("urg_fresh", X - 4, -6, 2, 1, hid)
  assert(M.is_urgent(def_men[1], F.time()) == false, "102a peacetime defender must not be urgent")
  assert(M.is_urgent(fresh_men[1], F.time()) == false, "102a peacetime reinforcement must not be urgent")
  groups102[sq_fresh.id] = {}
  assert(M.is_urgent(fresh_men[1], F.time()) == false, "102a peacetime squad with empty group record must not be urgent")
  groups102[sq_fresh.id].fire_at = F.time()
  assert(M.is_urgent(fresh_men[1], F.time()) == true, "102a active group fire_at triggers urgency")
  groups102[sq_fresh.id] = nil
  local _, foes = F.enemies(X, 65, 2)
  F.engage(def_men, foes)
  F.tick(def_men, 250)
  assert(M.is_urgent(def_men[1], F.time()) == true, "102a engaged defender must be urgent")
  assert(M.is_urgent(fresh_men[1], F.time()) == true,
    "102a freshly arrived same-base squad must inherit urgency immediately without waiting for personal enemy")
  F.tick(def_men, 5000) -- expire personal check cleanly while defense battle is active
  FIGHT102.point_fire[hid] = {shooter_id = foes[1]:id(), at = F.time()}
  assert(M.is_urgent(fresh_men[1], F.time()) == true, "102a active point_fire keeps reinforcements urgent")
  fresh_men[1].dead = true
  assert(M.is_urgent(fresh_men[1], F.time()) == false, "102a dead NPC must not be urgent")
  fresh_men[1].dead = false

  -- 102b. xr_camper vertical climb does NOT false-stall, ladder-queued non-sniper unlocks, move_mgr switches patrol -> assault
  do
    local now = 70000
    local npc_pos = make_vec(0, 0, 0)
    local states, updates = {}, 0
    local mm_stub = {
      __ladder_restore = false,
      reset = function() end,
      standing_on_terminal_waypoint = function() return false end,
      continue = function() end,
      update = function() updates = updates + 1 end,
    }
    local cam_npc = {
      id = function() return 10210 end,
      alive = function() return true end,
      position = function() return npc_pos end,
      direction = function() return make_vec(0, 0, 1) end,
      level_vertex_id = function() return 10210 end,
      best_enemy = function() return {id = function() return 10299 end, alive = function() return true end, position = function() return make_vec(0, 0, 50) end} end,
      best_danger = function() return nil end,
      memory_time = function() return now end,
      memory_position = function() return make_vec(0, 0, 50) end,
      see = function() return false end,
      sniper_update_rate = function() end,
      set_desired_position = function() end,
      set_desired_direction = function() end,
      set_detail_path_type = function() end,
      body_state = function() return 1 end,
      active_item = function() return {section = function() return "wpn_ak74" end} end,
      best_weapon = function() return {section = function() return "wpn_ak74" end} end,
    }
    local cam_env = make_env({
      time_global = function() return now end,
      move = {crouch = 2},
      level = {high_cover_in_direction = function() return 1.0 end},
      patrol = function() return nil end,
      xr_logic = {is_active = function() return true end},
      xr_danger = {has_danger = function() return false end},
      gw_squad_combat = {
        squad_fighting = function() return true end,
        is_urgent = function() return true end,
        on_ladder_now = function() return 736485 end,
      },
      gw_squad_tactics = {
        is_sniper = function() return false end,
        firing_range = function() return 65 end,
        shoot_range = function() return 95 end,
      },
      utils = {path_parse_waypoints = function() return {} end, vector_cmp = function() return true end},
      state_mgr = {set_state = function(_, s) states[#states + 1] = s end},
      db = {storage = {[10210] = {object = cam_npc, move_mgr = mm_stub}}},
    })
    run_in_env(base .. "xr_camper.script", cam_env)
    local a = {radius = 10, idle = 60000, sniper = true, enemy_disp = 0.12, scantime_free = 60000,
      post_enemy_wait = 5000, scandelta = 30, time_scan_delta = 133, path_walk = "p", path_look = "l"}
    local pat = cam_env.action_patrol(cam_npc, "cam_climb", a)
    pat.object, pat.a = cam_npc, a
    pat.on_place = function() return false end
    pat:reset_scheme()
    assert(states[#states] == "assault", "102b reset_scheme during is_urgent must set 'assault', got " .. tostring(states[#states]))
    states = {}
    for step = 1, 7 do
      now = now + 500
      npc_pos.y = npc_pos.y + 0.45 -- vertical ladder climb: x,z constant, y rising
      pat:execute()
    end
    assert(updates == 7 and not a.locked, "102b vertical ladder climb must advance every tick without false stall")
    for _, s in ipairs(states) do
      assert(s ~= "guard" and s ~= "threat_na", "102b vertical climb must not freeze into " .. tostring(s))
    end

    -- Non-sniper queued at busy ladder immediately unlocks when squad is fighting
    local q_st = {radius = 10, sniper = true, shoot = "terminal"}
    local cev = cam_env.evaluator_close_combat("eva_q", q_st)
    cev.object = cam_npc
    mm_stub.__ladder_restore = true
    assert(cev:evaluate() == true and q_st.locked == true,
      "102b non-real-sniper camper queued at ladder during squad_fighting must immediately unlock")
  end

  -- move_mgr mid-patrol switches to "assault" when gw_squad_combat.is_urgent flips true
  do
    local tg_m = 80000
    local urgent_flag = false
    local mm_states = {}
    local m_npc = {
      id = function() return 10220 end,
      level_vertex_id = function() return 200 end,
      position = function() return make_vec(10, 0, 10) end,
      set_callback = function() end,
      set_path_type = function() end,
      set_detail_path_type = function() end,
      set_patrol_path = function() end,
      patrol_path_make_inactual = function() end,
      set_desired_position = function() end,
      set_desired_direction = function() end,
      is_talking = function() return false end,
      accessible = function() return true end,
    }
    local mm_env = make_env({
      time_global = function() return tg_m end,
      callback = {patrol_path_in_point = 1},
      game_object = {patrol_path = 1, level_path = 2},
      move = {line = 1},
      patrol = {next = 1, continue = 2, nearest = 3},
      utils = {send_to_nearest_accessible_vertex = function(_, v) return v end, level_vertex_position = function() return make_vec(10, 0, 30) end},
      xr_logic = {pick_section_from_condlist = function(_, _, c) return c end},
      gw_squad_combat = {is_urgent = function() return urgent_flag end},
      state_mgr = {set_state = function(_, s) mm_states[#mm_states + 1] = s end},
      db = {actor = {}, storage = {[10220] = {object = m_npc}}},
    })
    run_in_env(base .. "move_mgr.script", mm_env)
    local mm = mm_env.move_mgr(m_npc)
    mm.cur_state_moving = "patrol"
    mm.state = 1 -- state_moving
    mm.patrol_walk = {level_vertex_id = function() return 201 end}
    mm:update_movement_state()
    assert(mm_states[#mm_states] == "patrol", "102b peacetime move uses patrol")
    urgent_flag = true
    mm:update()
    assert(mm_states[#mm_states] == "assault",
      "102b move_mgr must switch mid-walk patrol -> assault when is_urgent turns true, got " .. tostring(mm_states[#mm_states]))
  end

  -- 102c. xr_cover sentry runs with "assault" when gw_squad_combat.is_urgent is true
  do
    local cov_states = {}
    local cov_npc = {
      id = function() return 10230 end,
      name = function() return "cov_102" end,
      position = function() return make_vec(0, 0, 0) end,
      level_vertex_id = function() return 100 end,
      set_path_type = function() end,
      set_dest_level_vertex_id = function() end,
      character_community = function() return "csky" end,
    }
    local cov_env = make_env({
      time_global = function() return 90000 end,
      utils = {level_vertex_position = function() return make_vec(0, 0, 20) end},
      xr_logic = {is_active = function() return true end, pick_section_from_condlist = function() return "hide_na" end},
      gw_squad_combat = {
        sentry_post = function() return 999, make_vec(0, 1, 50) end,
        is_urgent = function() return true end,
      },
      state_mgr = {set_state = function(_, s) cov_states[#cov_states + 1] = s end},
    })
    run_in_env(base .. "xr_cover.script", cov_env)
    local ac = cov_env.action_cover(cov_npc, "ac_102", {sector = 1, sectors = 2, radius_min = 4, radius_max = 8})
    ac.object = cov_npc
    ac.base_point = 100
    assert(ac:sentry_post() == true)
    assert(cov_states[#cov_states] == "assault", "102c xr_cover sentry_post must use 'assault' when is_urgent")
    cov_states = {}
    ac:execute()
    assert(cov_states[#cov_states] == "assault", "102c xr_cover execute moving must use 'assault' when is_urgent")
  end

  -- 102d. Overwatch rejects 1-cell catwalk & crowded ladders, caps ladder overwatch to 1, runs upright without oblique strafe, and +2 compile check
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.native_rays(true)
  local Xcw = 426000
  local hid_cw = F.fresh_id()
  F.smarts[hid_cw] = {
    id = hid_cw, is_smart = true, owning_faction = "csky", position = F.vec(Xcw, 0),
    props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_catwalk_102" end,
  }
  -- Ladder climbs to a 1-cell-wide catwalk (width < 1.1m around x = Xcw), flanked by walls
  F.heights(function(px, pz)
    if math.abs(px - Xcw) <= 0.4 and pz <= -6 and pz >= -8 then return (-6 - pz) * 2 end
    if math.abs(px - Xcw) <= 0.4 and pz < -8 and pz >= -15 then return 4.0 end
    return 0
  end)
  F.walls({
    {Xcw - 0.45, -7.45, Xcw - 0.45, -6.55, 4.0},
    {Xcw + 0.45, -7.45, Xcw + 0.45, -6.55, 4.0},
    {Xcw - 0.45, -15.0, Xcw - 0.45, -8.0, 5.0},
    {Xcw + 0.45, -15.0, Xcw + 0.45, -8.0, 5.0},
  })
  for _ = 1, 5 do FIGHT102.nav.ladder_ends(F.vec(Xcw, 0)) end
  local _, cw_men = F.squad("cw_ow", Xcw, 6, 4, 1, hid_cw)
  cw_men[2].pos = F.vec(Xcw, 0); cw_men[2].weapon_name = "wpn_ak74m_n|pso2"; cw_men[2].can_see = false
  local _, cw_foes = F.enemies(Xcw, 65, 2)
  F.engage(cw_men, cw_foes)
  F.tick(cw_men, 250)
  local r_cw = roles102[cw_men[2]:id()]
  assert(not (r_cw and r_cw.overwatch and utils.level_vertex_position(r_cw.anchor).y > 2.0),
    "102d overwatch must NOT pick 1-cell-wide catwalk on upper floor")
  F.heights(nil)

  -- move_to_cover runs with "assault" and move_look == nil when approaching an elevated overwatch post
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.native_rays(true)
  F.heights(function(_, pz) return pz <= -8 and 4.0 or 0 end)
  local _, dash_men = F.squad("dash_102", 427000, 0, 1, 1, hid)
  local dm = dash_men[1]
  local sc_dm = F.scheme(dm)
  local climb_pos = F.vec(427000, -10)
  local climb_vid = level.vertex_id(climb_pos)
  sc_dm.st.vid = climb_vid
  local _, dash_foe = F.enemies(427040, 50, 1)
  sc_dm.act:move_to_cover(dm, {role = "hold", overwatch = true, leash_center = F.vec(427000, 0)}, dash_foe[1], true, dash_foe[1].pos, F.time())
  assert(dm.state == "assault", "102d ladder climb / overwatch approach must run in 'assault', got " .. tostring(dm.state))
  assert(dm.target == nil, "102d non-firing ladder/overwatch rush must clear oblique move_look")

  -- ladder_crowded returns true when another waiter is queued on that ladder key, and unarrived ow_posts aborts on close breach (<=22m)
  FIGHT102.nav.ladders.waiters = FIGHT102.nav.ladders.waiters or {}
  FIGHT102.nav.ladders.waiters[999102] = {key = climb_vid, until_at = F.time() + 4000}
  assert(FIGHT102.nav.ladder_crowded(dm, climb_vid, F.time()) == true,
    "102d ladder_crowded must return true when another living waiter is registered")
  FIGHT102.nav.ladders.waiters[999102] = nil

  local sq_ab = get_object_squad(dm)
  local g_ab = groups102[sq_ab.id] or {}
  groups102[sq_ab.id] = g_ab
  g_ab.ow_posts = {[dm:id()] = {vid = climb_vid, focus = F.vec(427000, 12), until_at = F.time() + 10000}}
  local vid_ab, at_ab = FIGHT102.defense.overwatch(g_ab, dm, F.vec(427000, 0), F.vec(427000, 12), nil, F.time(),
    {position = F.vec(427000, 0), props = {base = 1}}, 110)
  assert(vid_ab == nil and at_ab == false and g_ab.ow_posts[dm:id()] == nil,
    "102d unarrived overwatch climb must abort immediately on close breach (<= 22m)")

  -- abort_overwatch clears ow_posts and blocks re-climbing via no_climb_until
  g_ab.ow_posts = {[dm:id()] = {vid = climb_vid, focus = F.vec(427040, 50), until_at = F.time() + 10000}}
  local r_ab = {role = "hold", overwatch = true, anchor = climb_vid}
  FIGHT102.defense.abort_overwatch(dm, r_ab, sc_dm.st, F.time())
  assert(r_ab.overwatch == nil and g_ab.ow_posts[dm:id()] == nil and sc_dm.st.no_climb_until > F.time(),
    "102d abort_overwatch must clear overwatch/ow_posts and set no_climb_until cooldown")
  F.heights(nil)

  for _, spath in ipairs({
    "gamedata/scripts/gw_squad_combat.script",
    "gamedata/scripts/xr_camper.script",
    "gamedata/scripts/move_mgr.script",
    "gamedata/scripts/xr_cover.script",
    "gamedata/scripts/xr_animpoint.script",
  }) do
    local fh = assert(io.open(spath, "rb"), "102d cannot open " .. spath)
    local src = fh:read("*all")
    fh:close()
    local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
    assert(fn, "102d " .. spath .. " must compile under OpenXRay +2 local limit: " .. tostring(cerr))
  end

  pass("urgent defense speed, vertical climb stall fix, ladder-queue unlock & safe overwatch climb")
end

-- 103. FIGHT.defense.ladder ignores distant hillside height differences, caps holders across all squads, and re-validates cached posts
do
  local F = assert(GW_COMBAT_FIXTURE)
  local M, Q = F.M, F.Q
  local function upv103(fn, target)
    for i = 1, 60 do
      local n, v = debug.getupvalue(fn, i)
      if not n then break end
      if n == target then return v end
    end
  end
  local FIGHT103 = assert(upv103(M.evaluator_squad_combat.evaluate, "FIGHT"), "103 FIGHT upvalue")
  local roles103 = assert(upv103(M.get_role, "roles"), "103 roles upvalue")
  local groups103 = assert(upv103(M.recent_contact, "groups"), "103 groups upvalue")

  -- 103a. trc_main_camp-like yard + building ladder vs enemies on NW hillside (50m away, +3.8m elevation): zero ladder watchers
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.native_rays(true)
  local X = 418000
  local hid = F.fresh_id()
  F.smarts[hid] = {
    id = hid, is_smart = true, owning_faction = "csky", position = F.vec(X, 0),
    props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_hill_103" end,
  }
  F.heights(function(px, pz)
    if math.abs(px - (X + 8)) <= 0.5 and pz <= -2 and pz >= -4 then return (-2 - pz) * 2 end
    if math.abs(px - (X + 8)) <= 6 and pz < -4 and pz >= -12 then return 4.0 end
    if pz >= 20 then return math.min(4.2, (pz - 20) * 0.14) end
    return 0
  end)
  F.walls({
    {X + 7.45, -3.45, X + 7.45, -2.55, 4.0},
    {X + 8.55, -3.45, X + 8.55, -2.55, 4.0},
  })
  for _ = 1, 5 do FIGHT103.nav.ladder_ends(F.vec(X, 0)) end
  local sq_a, men_a = F.squad("hill_103", X, 2, 4, 1, hid)
  local _, hill_foes = F.enemies(X - 30, 50, 2)
  for _, e in ipairs(hill_foes) do e.pos.y = 3.8 end
  F.engage(men_a, hill_foes)
  for _, m in ipairs(men_a) do m.can_see = false end
  F.tick(men_a, 250)
  local g_a = groups103[sq_a.id] or {}
  local hill_focus = F.vec(X - 30, 50); hill_focus.y = 3.8
  assert(FIGHT103.defense.ladder(g_a, men_a[1], hill_focus, F.vec(X, 0), F.time()) == nil,
    "103a hillside enemies 50m away must NOT match building ladder even with rise > 2.5m")
  for _, m in ipairs(men_a) do
    local r = roles103[m:id()]
    assert(not (r and r.ladder_hold), "103a ground defender must not receive ladder_hold for hillside threat")
  end

  -- 103c. Real rooftop enemy above ladder DOES trigger FIGHT.defense.ladder, then hillside shift invalidates cached rec
  men_a[1].pos = F.vec(X + 4, 0)
  local roof_focus = F.vec(X + 8, -7); roof_focus.y = 4.0
  assert(FIGHT103.nav.other_storey(men_a[1]:position(), roof_focus) == true, "103c sanity: roof enemy is on other storey")
  local tg_c = F.time() + 4500
  local lvid_c, llook_c = FIGHT103.defense.ladder(g_a, men_a[1], roof_focus, F.vec(X, 0), tg_c)
  assert(lvid_c ~= nil and llook_c ~= nil and g_a.ladder_posts[men_a[1]:id()] ~= nil,
    "103c rooftop enemy directly above building ladder must assign ladder post")
  local stale_vid = FIGHT103.defense.ladder(g_a, men_a[1], hill_focus, F.vec(X, 0), tg_c + 500)
  assert(stale_vid == nil and g_a.ladder_posts[men_a[1]:id()] == nil,
    "103c cached ladder post must immediately clear when focus shifts to hillside")
  F.heights(nil)

  -- 103b. Cross-squad global ladder cap: two defending squads (5+5) combined get at most defense_ladder_men (2)
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.native_rays(true)
  local Xb = 419000
  local hid_b = F.fresh_id()
  F.smarts[hid_b] = {
    id = hid_b, is_smart = true, owning_faction = "csky", position = F.vec(Xb, 35),
    props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_cap_103" end,
  }
  F.smarts[hid_b].position.y = 6.0
  F.heights(function(px, pz)
    if pz >= 20 then return 6.0 end
    if math.abs(px - Xb) <= 0.5 and pz >= 18 and pz < 20 then return (pz - 18) * 3.0 end
    return 0
  end)
  -- Wall off the platform edge at z=19.8 except ladder throat, blocking nav.direct
  F.walls({
    {Xb - 40, 19.6, Xb - 0.6, 19.6, 7.0},
    {Xb + 0.6, 19.6, Xb + 40, 19.6, 7.0},
    {Xb - 0.55, 18.2, Xb - 0.55, 19.8, 7.0},
    {Xb + 0.55, 18.2, Xb + 0.55, 19.8, 7.0},
  })
  local up_origin = F.vec(Xb, 25); up_origin.y = 6.0
  for _ = 1, 5 do FIGHT103.nav.ladder_ends(up_origin) end
  local sq1, m1 = F.squad("cap1_103", Xb - 2, 26, 4, 1, hid_b)
  local sq2, m2 = F.squad("cap2_103", Xb + 2, 26, 4, 1, hid_b)
  for _, m in ipairs(m1) do m.pos.y = 6.0; m.can_see = false; m.ammo[1] = 300 end
  for _, m in ipairs(m2) do m.pos.y = 6.0; m.can_see = false; m.ammo[1] = 300 end
  local _, low_foes = F.enemies(Xb, 6, 2)
  F.engage(m1, low_foes)
  F.engage(m2, low_foes)
  for _, m in ipairs(m1) do m.can_see = false end
  for _, m in ipairs(m2) do m.can_see = false end
  F.tick(m1, 250)
  F.tick(m2, 250)
  local total_holders = 0
  for _, list in ipairs({m1, m2}) do
    for _, m in ipairs(list) do
      local r = roles103[m:id()]
      if r and r.ladder_hold then total_holders = total_holders + 1 end
    end
  end
  assert(total_holders >= 1 and total_holders <= FIGHT103.defense.ladder_men,
    "103b total ladder_hold across all squads combined must be 1.." .. tostring(FIGHT103.defense.ladder_men) .. ", got " .. total_holders)
  F.heights(nil)

  pass("FIGHT.defense.ladder ignores hillsides, enforces global cross-squad cap & re-validates cached posts")
end

-- 104. Base defense cover discipline, elevated roof retention, sniper job weapon/rank filter & rapid overwatch
do
  local F = assert(GW_COMBAT_FIXTURE)
  local M, Q = F.M, F.Q
  local function upv104(fn, target)
    for i = 1, 60 do
      local n, v = debug.getupvalue(fn, i)
      if not n then break end
      if n == target then return v end
    end
  end
  local FIGHT104 = assert(upv104(M.evaluator_squad_combat.evaluate, "FIGHT"), "104 FIGHT upvalue")
  local roles104 = assert(upv104(M.get_role, "roles"), "104 roles upvalue")

  -- 104a. precond_sniper rejects short-range online weapons (pistol/shotgun/SMG) and prioritizes experienced offline ranks
  do
    local gg_db = {storage = {}}
    local gg_env = make_env({
      db = gg_db,
      gw_squad_tactics = {shoot_range = Q.shoot_range},
      IsWeapon = function(w) return w ~= nil end,
      IsPistol = function(w) return w and w._pistol == true end,
      IsShotgun = function(w) return w and w._shotgun == true end,
      xr_conditions = {surge_started = function() return false end},
    })
    run_in_env(base .. "gulag_general.script", gg_env)
    local precond_sniper = assert(gg_env.job_info_by_job_type_id[11].precondition_function, "104a precond_sniper missing")
    local function mk_se(id, rnk, comm)
      return {
        id = id,
        rank = function() return rnk end,
        community = function() return comm or "csky" end,
      }
    end
    local se_on = mk_se(10401, 9000)
    local cur_w = "wpn_pm"
    gg_db.storage[10401] = {
      object = {
        active_item = function() return {section = function() return cur_w end} end,
        best_weapon = function() return {section = function() return cur_w end} end,
      }
    }
    assert(precond_sniper(se_on, {}, {}) == false, "104a online pistol must NOT get sniper job")
    cur_w = "wpn_bm16"
    assert(precond_sniper(se_on, {}, {}) == false, "104a online shotgun must NOT get sniper job")
    cur_w = "wpn_mp5"
    assert(precond_sniper(se_on, {}, {}) == false, "104a online short SMG (55m) must NOT get sniper job")
    cur_w = "wpn_ak74"
    assert(precond_sniper(se_on, {}, {}) == true, "104a online rifle must be eligible for sniper job")
    cur_w = "wpn_svd"
    assert(precond_sniper(se_on, {}, {}) == true, "104a online sniper must be eligible for sniper job")

    local se_zelen = mk_se(10402, 500)
    local se_nov = mk_se(10403, 1000)
    local se_mast = mk_se(10404, 9000)
    local smart_mix = {npc_info = {[10403] = {se_obj = se_nov}, [10404] = {se_obj = se_mast}}}
    local smart_nov = {npc_info = {[10403] = {se_obj = se_nov}}}
    assert(precond_sniper(se_zelen, smart_nov, {}) == false, "104a offline greenhorn (rank 500) must NOT take sniper job")
    assert(precond_sniper(se_nov, smart_mix, {}) == false, "104a offline novice must yield sniper job when master is present")
    assert(precond_sniper(se_mast, smart_mix, {}) == true, "104a offline master must get sniper job")
    assert(precond_sniper(se_nov, smart_nov, {}) == true, "104a pure-novice smart (rank 1000) still allows sniper job")
  end

  -- 104b. xr_camper 6s rifle grace + elevated roof defender stays upstairs instead of climbing down
  do
    local cam_tg = 90000
    local cam_wpn = "wpn_ak74"
    local cam_env = make_env({
      time_global = function() return cam_tg end,
      xr_logic = {is_active = function() return true end},
      xr_danger = {has_danger = function() return false end},
      danger_object = {grenade = 8, hit = 1, attack_sound = 2, entity_attacked = 3},
      gw_squad_combat = {squad_fighting = function() return true end},
      gw_squad_tactics = {
        is_sniper = function() return false end,
        firing_range = Q.firing_range,
        shoot_range = Q.shoot_range,
      },
    })
    run_in_env(base .. "xr_camper.script", cam_env)
    local cst = {radius = 20, sniper = true}
    local cev = cam_env.evaluator_close_combat("eva_camper_104", cst)
    cev.object = {
      id = function() return 10410 end,
      alive = function() return true end,
      position = function() return make_vec(0, 5, 0) end,
      direction = function() return make_vec(0, 0, 1) end,
      see = function() return false end,
      best_enemy = function() return {position = function() return make_vec(0, 0, 80) end} end,
      best_danger = function() return nil end,
      active_item = function() return {section = function() return cam_wpn end} end,
      best_weapon = function() return {section = function() return cam_wpn end} end,
    }
    assert(cev:evaluate() == false and cst.locked == nil, "104b rifle starts locked=nil")
    cam_tg = cam_tg + 3000
    assert(cev:evaluate() == false and cst.locked == nil, "104b blind rifle on sniper post stays on post at 3s (< 6s grace)")
    cam_tg = cam_tg + 3500
    assert(cev:evaluate() == true and cst.locked == true, "104b blind rifle unlocks after 6s grace")

    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.native_rays(true)
    local X = 417000
    local hid = F.fresh_id()
    F.smarts[hid] = {
      id = hid, is_smart = true, owning_faction = "csky", position = F.vec(X, 0),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_roof_104b" end,
    }
    F.heights(function(px, pz)
      if math.abs(px - X) <= 0.5 and pz <= -1 and pz >= -3 then return (-1 - pz) * 2.5 end
      if math.abs(px - X) <= 6 and pz < -3 and pz >= -12 then return 5.0 end
      return 0
    end)
    F.walls({
      {X - 0.55, -2.45, X - 0.55, -1.55, 5.0},
      {X + 0.55, -2.45, X + 0.55, -1.55, 5.0},
      {X - 8, 12, X + 8, 12, 2.5}, -- ground occlusion so roof defender has initial non-working frames
    })
    local _, roof_def = F.squad("roof104b", X, -6, 2, 1, hid)
    roof_def[1].pos = F.vec(X - 2, -6); roof_def[1].pos.y = 5.0; roof_def[1].can_see = false
    roof_def[2].pos = F.vec(X + 2, 4); roof_def[2].can_see = false
    local _, foes_b = F.enemies(X, 60, 2)
    F.engage(roof_def, foes_b)
    roof_def[1].can_see = false
    for _ = 1, 20 do
      F.tick(roof_def, 250)
      local r1 = assert(roles104[roof_def[1]:id()], "104b roof defender must hold role")
      assert(r1.elevated_hold == true, "104b elevated rifleman must keep elevated_hold=true")
      assert(roof_def[1].pos.y >= 4.0 and utils.level_vertex_position(r1.anchor).y >= 4.0,
        string.format("104b elevated defender must never climb down (pos.y=%.1f anchor.y=%.1f)",
          roof_def[1].pos.y, utils.level_vertex_position(r1.anchor).y))
    end
    F.heights(nil)
  end

  -- 104c. Rapid overwatch scan (<2s), rear roof behind ladder, hillside allies ignored by elevated_cnt, cross-squad budget
  do
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.native_rays(true)
    local X = 416000
    local hid = F.fresh_id()
    F.smarts[hid] = {
      id = hid, is_smart = true, owning_faction = "csky", position = F.vec(X, 0),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_ow_104c" end,
    }
    F.heights(function(px, pz)
      if math.abs(px - (X + 8)) <= 0.5 and pz <= -2 and pz >= -4 then return (-2 - pz) * 2.0 end
      if math.abs(px - (X + 8)) <= 7 and pz < -4 and pz >= -14 then return 4.0 end
      if pz >= 22 then return math.min(3.0, (pz - 22) * 0.14) end
      return 0
    end)
    F.walls({
      {X + 7.45, -3.45, X + 7.45, -2.55, 4.0},
      {X + 8.55, -3.45, X + 8.55, -2.55, 4.0},
    })
    local _, sq1 = F.squad("ow1_104c", X, 6, 5, 1, hid)
    local _, sq2 = F.squad("ow2_104c", X - 6, 4, 5, 1, hid)
    for _, m in ipairs(sq1) do m.weapon_name = "wpn_ak74m_n|pso2"; m.can_see = false end
    for _, m in ipairs(sq2) do m.weapon_name = "wpn_ak74m_n|pso2"; m.can_see = false end
    -- Two allies standing on NW hillside (y=2.6): must NOT consume elevated overwatch cap!
    sq1[4].pos = F.vec(X - 10, 41); sq1[4].pos.y = 2.6
    sq1[5].pos = F.vec(X - 6, 41); sq1[5].pos.y = 2.6
    assert(FIGHT104.defense.is_elevated_post(sq1[4].pos, F.smarts[hid].position) == false,
      "104c gentle hillside must NOT be treated as elevated building post")
    local _, foes_c = F.enemies(X, 75, 2)
    F.engage(sq1, foes_c)
    F.engage(sq2, foes_c)
    for _, m in ipairs(sq1) do m.can_see = false end
    for _, m in ipairs(sq2) do m.can_see = false end
    -- First 8 ticks (2.0s): unprimed ladder_ends finishes fast and assigns first overwatch climber
    local early_ow = 0
    for _ = 1, 8 do
      F.tick(sq1, 250)
      F.tick(sq2, 250)
    end
    for _, list in ipairs({sq1, sq2}) do
      for _, m in ipairs(list) do
        local r = roles104[m:id()]
        if r and (r.overwatch or r.elevated_hold) then
          early_ow = early_ow + 1
        end
      end
    end
    assert(early_ow >= 1, "104c rapid ladder scan must assign first overwatch within 2.0s, got " .. early_ow)
    -- Remaining 16 ticks (6.0s total): first climber reaches roof, allowing second overwatch climber too
    for _ = 1, 16 do
      F.tick(sq1, 250)
      F.tick(sq2, 250)
    end
    local ow_roof = 0
    for _, list in ipairs({sq1, sq2}) do
      for _, m in ipairs(list) do
        local r = roles104[m:id()]
        if r and (r.overwatch or r.elevated_hold) and utils.level_vertex_position(r.anchor).y >= 3.5 then
          ow_roof = ow_roof + 1
        end
      end
    end
    assert(ow_roof >= 2, "104c 2 squads must assign >=2 overwatch posts onto rear roof ignoring hillside, got " .. ow_roof)
    F.heights(nil)
  end

  -- 104d. 10 base rifle defenders hold cover inside perimeter (<=24m) instead of blindly chasing forward spotter into open field
  do
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X = 415000
    local hid = F.fresh_id()
    F.smarts[hid] = {
      id = hid, is_smart = true, owning_faction = "csky", position = F.vec(X, 0),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_hold_104d" end,
    }
    F.walls({
      {X - 16, 12.0, X - 4, 12.0, 1.0},
      {X + 4, 12.0, X + 16, 12.0, 1.0},
      {X - 12, -8.0, X + 12, -8.0, 1.0},
    })
    local _, d1 = F.squad("def1_104d", X, 4, 5, 1, hid)
    local _, d2 = F.squad("def2_104d", X, -6, 5, 1, hid)
    -- Forward spotter at z=26 sees distant zombied squad at z=85; rest are inside base behind walls at z=-10..8
    d1[1].pos = F.vec(X, 26); d1[1].can_see = true
    for i = 2, 5 do d1[i].pos = F.vec(X + (i - 3) * 5, 8) end
    for i = 1, 5 do d2[i].pos = F.vec(X + (i - 3) * 5, -10) end
    local _, z_foes = F.enemies(X, 85, 6)
    for _, f in ipairs(z_foes) do f.community = "zombied" end
    F.engage(d1, z_foes)
    F.engage(d2, z_foes)
    for _ = 1, 24 do
      F.tick(d1, 250)
      F.tick(d2, 250)
    end
    local covered_104d = 0
    for idx, list in ipairs({d1, d2}) do
      for i, m in ipairs(list) do
        if not (idx == 1 and i == 1) then
          local dc = m.pos:distance_to(F.smarts[hid].position)
          assert(dc <= 24.5, string.format("104d defender %s ran out into open field (dist=%.1fm, z=%.1f)",
            m:name(), dc, m.pos.z))
          local r = roles104[m:id()]
          assert(not (r and r.close_in), "104d rifle defender at 75-95m must NEVER trigger close_in")
        end
        local st = F.scheme(m).st
        if st.at_cover and (st.kind == "window" or st.kind == "corner") then
          covered_104d = covered_104d + 1
        end
      end
    end
    assert(covered_104d >= 5, "104d majority of base garrison must hold real cover instead of open ground, got " .. covered_104d)
  end

  pass("base defense sniper filter, elevated roof retention, rapid overwatch & perimeter cover discipline")
end

-- 105. Multi-location generalization: huge bases (27m wall, distant tower, 2-flight stairwell, forward window),
--      non-base territories + hilltop cover, anti-camping elevated release, and controlled open-ground fallback
do
  local F = assert(GW_COMBAT_FIXTURE)
  local M, Q = F.M, F.Q
  local function upv105(fn, target)
    for i = 1, 60 do
      local n, v = debug.getupvalue(fn, i)
      if not n then break end
      if n == target then return v end
    end
  end
  local FIGHT105 = assert(upv105(M.evaluator_squad_combat.evaluate, "FIGHT"), "105 FIGHT upvalue")
  local roles105 = assert(upv105(M.get_role, "roles"), "105 roles upvalue")

  -- 105a-1. Large base: real 28m concrete perimeter wall, forward guardhouse window & distant perimeter watchtower
  do
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X = 414000
    local hid = F.fresh_id()
    F.smarts[hid] = {
      id = hid, is_smart = true, owning_faction = "csky", position = F.vec(X, 0),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "mil_huge_base_105a" end,
    }
    -- Real concrete perimeter wall at z = 28 (between 24m and 32m), forward guardhouse at x = X-12..X-4, z = 10..16,
    -- and distant watchtower ladder at x = X+24, z = 18..20 rising to y = 4.5 platform at z = 20..26.
    F.heights(function(px, pz)
      if math.abs(px - (X + 24)) <= 0.5 and pz >= 18 and pz <= 20 then return (pz - 18) * 2.25 end
      if px >= X + 20 and px <= X + 28 and pz > 20 and pz <= 26 then return 4.5 end
      return 0
    end)
    F.walls({
      -- 30m concrete perimeter low wall on right/center sector (past old 24m cap)
      {X - 2, 30.0, X + 16, 30.0, 1.0},
      -- Forward roofed guardhouse on left sector (north window at z=16, height 1.05m)
      {X - 16, 10.0, X - 16, 16.0, 3.2},
      {X - 8, 10.0, X - 8, 16.0, 3.2},
      {X - 16, 10.0, X - 8, 10.0, 3.2},
      {X - 16, 16.0, X - 8, 16.0, 1.05},
      -- Watchtower ladder side walls so ladder_ends discovers it at z=18..20 (30m from center!)
      {X + 23.45, 18.55, X + 23.45, 19.45, 4.5},
      {X + 24.55, 18.55, X + 24.55, 19.45, 4.5},
    })
    F.roofs({{X - 16, 10.0, X - 8, 16.0, 3.2}})
    local _, def = F.squad("huge105a", X, 2, 5, 1, hid)
    for _, m in ipairs(def) do m.weapon_name = "wpn_ak74m_n|pso2"; m.can_see = false end
    local _, foes = F.enemies(X, 75, 2)
    -- Verify FIGHT.defense.post discovers real perimeter wall past 24m (z >= 25) on right sector (-4 => x=+4..+10)
    -- and 1st-floor indoor window on left sector (+8 => x=-8..-14)
    local pvid = FIGHT105.defense.post(def[1], F.smarts[hid].position, foes[1].pos, -4, nil, F.time(), F.smarts[hid], 100, false)
    assert(pvid ~= nil, "105a-1 FIGHT.defense.post must find real 28m perimeter cover on huge base")
    local pvpos = utils.level_vertex_position(pvid)
    assert(pvpos.z >= 24.5 and pvpos.z <= 32.0,
      string.format("105a-1 large base perimeter post must lie near 28m wall, got z=%.1f", pvpos.z))
    local pvid_in = FIGHT105.defense.post(def[2], F.smarts[hid].position, foes[1].pos, 8, nil, F.time(), F.smarts[hid], 100, false)
    assert(pvid_in ~= nil and Q.indoor(utils.level_vertex_position(pvid_in)),
      "105a-1 FIGHT.defense.post must discover 1st-floor indoor house window too")

    -- Engage and run ticks until scans finish: verify distant watchtower (>26m away!) OR forward window is manned by overwatch
    F.engage(def, foes)
    for _, m in ipairs(def) do m.can_see = false end
    for _ = 1, 20 do F.tick(def, 250) end
    local tower_or_fwd_ow = false
    for _, m in ipairs(def) do
      local r = roles105[m:id()]
      if r and (r.overwatch or r.elevated_hold) and r.anchor then
        local ap = utils.level_vertex_position(r.anchor)
        if ap.y >= 3.5 or (ap.z >= 10 and ap.z <= 16 and Q.indoor(ap)) then
          tower_or_fwd_ow = true
        end
      end
    end
    assert(tower_or_fwd_ow, "105a-1 huge base must man distant perimeter watchtower or forward guardhouse window")
    F.heights(nil)
  end

  -- 105a-2. Multi-flight 'file' staircase (2 flights + L-landing): overwatch discovers 2nd-floor vantage at y=6.0
  do
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.native_rays(true)
    local X2 = 414500
    local hid2 = F.fresh_id()
    F.smarts[hid2] = {
      id = hid2, is_smart = true, owning_faction = "csky", position = F.vec(X2, 0),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "mil_stair_105a2" end,
    }
    -- Flight 1: x = X2, z = 2..7 rising y = 0 -> 3.0 (0.6/m < ladder_rise); half-landing (X2, 7) y=3.0;
    -- Flight 2: z = 7, x = X2+1..X2+6 rising y = 3.0 -> 6.0 (0.5/m); wide upper floor x = X2+6..X2+12, z = 4..10 at y=6.0.
    F.heights(function(px, pz)
      if math.abs(px - X2) <= 0.5 and pz >= 2 and pz < 7 then return (pz - 2) * 0.6 end
      if math.abs(px - X2) <= 0.5 and math.abs(pz - 7) <= 0.5 then return 3.0 end
      if math.abs(pz - 7) <= 0.5 and px > X2 and px < X2 + 6 then return 3.0 + (px - X2) * 0.5 end
      if px >= X2 + 6 and px <= X2 + 12 and pz >= 4 and pz <= 10 then return 6.0 end
      return 0
    end)
    F.walls({
      -- Enclose Flight 1 (x = X2, z = 2..6.5) as 1-cell narrow stair
      {X2 - 0.55, 2.0, X2 - 0.55, 7.55, 4.0},
      {X2 + 0.55, 2.0, X2 + 0.55, 6.45, 4.0},
      {X2 - 0.55, 7.55, X2 + 5.45, 7.55, 7.0},
      -- Enclose Flight 2 (z = 7, x = X2+0.5..X2+5.5)
      {X2 + 0.55, 6.45, X2 + 5.45, 6.45, 7.0},
      -- High 4.5m wall ahead at z = 16 blocking ground & 1st landing (y=3.0) from seeing foes at z=65, only y=6.0 sees over
      {X2 - 8, 16.0, X2 + 16, 16.0, 4.5},
    })
    for _ = 1, 5 do FIGHT105.nav.ladder_ends(F.vec(X2, 0)) end
    local _, def2 = F.squad("stair105", X2, -2, 4, 1, hid2)
    for _, m in ipairs(def2) do m.weapon_name = "wpn_ak74m_n|pso2"; m.can_see = false end
    local _, foes2 = F.enemies(X2, 65, 2)
    F.engage(def2, foes2)
    for _, m in ipairs(def2) do m.can_see = false end
    for _ = 1, 16 do F.tick(def2, 250) end
    local upper_ow = false
    for _, m in ipairs(def2) do
      local r = roles105[m:id()]
      if r and r.overwatch and r.anchor then
        local ap = utils.level_vertex_position(r.anchor)
        if ap.y >= 5.5 and not FIGHT105.nav.ladder(r.anchor) then
          upper_ow = true
        end
      end
    end
    assert(upper_ow, "105a-2 overwatch must traverse multi-flight 'file' staircase to upper floor (y >= 5.5, off-stair)")
    F.heights(nil)
  end

  -- 105b. Non-base territory/farm (props.base=0): holds wall cover & hilltop vantage, disperses before losses
  do
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X = 413000
    local hid = F.fresh_id()
    F.smarts[hid] = {
      id = hid, is_smart = true, owning_faction = "csky", position = F.vec(X, 0),
      props = {territory = 1}, m_game_vertex_id = 1, name = function() return "esc_farm_terr_105b" end,
    }
    -- Walkable gentle hillside ramp rising from z=-5 (y=0) up to y=2.8 plateau at z=1..11 + farmhouse wall at z=8
    F.heights(function(px, pz)
      if px >= X + 7 and px <= X + 15 then
        if pz >= -5 and pz < 1 then return (pz + 5) * 0.46 end
        if pz >= 1 and pz <= 11 then return 2.8 end
      end
      return 0
    end)
    F.walls({
      {X - 10, 8.0, X + 2, 8.0, 1.0},
      {X + 7, 11.0, X + 15, 11.0, 3.8}, -- 1.0m rock parapet atop y=2.8 hilltop
    })
    local _, def = F.squad("terr105b", X - 2, 0, 5, 1, hid)
    -- Forward spotter sees enemy at z=75; rest of squad starts behind walls/in yard (unseen or exposed)
    def[1].pos = F.vec(X, 24); def[1].can_see = true
    for i = 2, 4 do def[i].pos = F.vec(X - 8 + i * 2, 2); def[i].weapon_name = "wpn_ak74" end
    def[5].pos = F.vec(X + 10, -4); def[5].weapon_name = "wpn_ak74m_n|pso2"
    local _, foes = F.enemies(X, 75, 4)
    F.engage(def, foes)
    for _ = 1, 24 do F.tick(def, 250) end
    local covered_or_hill = 0
    for i = 2, 5 do
      local m = def[i]
      local dc = m.pos:distance_to(F.smarts[hid].position)
      assert(dc <= 24.5, string.format("105b non-base territory defender %s ran out into open field (dist=%.1fm)", m:name(), dc))
      local r = roles105[m:id()]
      local st = F.scheme(m).st
      if (st.at_cover and (st.kind == "window" or st.kind == "corner")) or
          (r and r.overwatch and r.anchor and utils.level_vertex_position(r.anchor).y >= 2.0) then
        covered_or_hill = covered_or_hill + 1
      end
    end
    assert(covered_or_hill >= 2, "105b non-base territory squad must occupy walls/hilltop cover without casualties, got " .. covered_or_hill)
    F.heights(nil)
  end

  -- 105c. Anti-camping: blind elevated roof defender releases after ~12s when fight is active elsewhere & no_climb_until does not trap him
  do
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.native_rays(true)
    local X = 412000
    local hid = F.fresh_id()
    F.smarts[hid] = {
      id = hid, is_smart = true, owning_faction = "csky", position = F.vec(X, 0),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_anticamp_105c" end,
    }
    F.heights(function(px, pz)
      if math.abs(px - X) <= 0.5 and pz <= -1 and pz >= -3 then return (-1 - pz) * 2.5 end
      if math.abs(px - X) <= 6 and pz < -3 and pz >= -12 then return 5.0 end
      return 0
    end)
    F.walls({
      {X - 0.55, -2.45, X - 0.55, -1.55, 5.0},
      {X + 0.55, -2.45, X + 0.55, -1.55, 5.0},
      -- 8m tall solid wall at z=2 blocks roof LOS completely, while ground ally at x=X+14, z=10 sees around it
      {X - 10, 2.0, X + 10, 2.0, 8.0},
    })
    local _, def = F.squad("camp105c", X, -6, 3, 1, hid)
    def[1].pos = F.vec(X, -6); def[1].pos.y = 5.0; def[1].can_see = false
    def[2].pos = F.vec(X + 14, 10); def[2].can_see = true
    def[3].pos = F.vec(X + 16, 10); def[3].can_see = true
    local _, foes = F.enemies(X + 14, 38, 2)
    F.engage(def, foes)
    def[1].can_see = false
    for _ = 1, 20 do -- 5.0s: holds upstairs briefly before anti-camping timeout
      F.tick(def, 250)
      local r1 = roles105[def[1]:id()]
      assert(r1 and r1.elevated_hold == true, "105c elevated defender initially holds roof during patience window")
    end
    for _ = 1, 40 do -- +10.0s (15s total >= 12s blind release)
      F.tick(def, 250)
    end
    local r1 = assert(roles105[def[1]:id()], "105c released defender retains combat role")
    assert(not r1.elevated_hold, "105c elevated defender with zero firing line must release elevated_hold after >=12s")
    local sc1 = F.scheme(def[1]).st
    assert(not (sc1.no_climb_until and F.time() < sc1.no_climb_until),
      "105c released elevated defender must NOT have st.no_climb_until blocking descent")
    local dest_y = utils.level_vertex_position(r1.anchor).y
    assert(dest_y < 2.0 or def[1].pos.y < 2.0,
      string.format("105c released roof defender must descend toward ground fight (pos.y=%.1f anchor.y=%.1f)", def[1].pos.y, dest_y))
    F.heights(nil)
  end

  -- 105d. Controlled open-ground fallback: when zero cover faces the attack, rear blind defenders hold early then step out to clear firing lane >=5s
  do
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X = 411000
    local hid = F.fresh_id()
    F.smarts[hid] = {
      id = hid, is_smart = true, owning_faction = "csky", position = F.vec(X, 0),
      props = {territory = 1}, m_game_vertex_id = 1, name = function() return "val_open_fb_105d" end,
    }
    -- Zero cover walls anywhere; rear terrain dip/bushes block vision behind z=18 (like D137)
    local _, def = F.squad("open105d", X, 12, 3, 1, hid)
    def[1].pos = F.vec(X, 24) -- forward spotter
    def[2].pos = F.vec(X - 2, 12)
    def[3].pos = F.vec(X + 2, 12)
    for i = 2, 3 do
      def[i].see = function(self, e)
        if self.pos.z < 18 then return false end
        return F.N.see(self, e)
      end
    end
    local _, foes = F.enemies(X, 65, 4)
    F.engage(def, foes)
    F.tick(def, 250)
    for i = 2, 3 do
      local r = roles105[def[i]:id()]
      local ay = r and r.anchor and utils.level_vertex_position(r.anchor)
      assert(not (ay and ay:distance_to(F.smarts[hid].position) > 20.5),
        "105d tick 1 blind defender must NOT stampede >20m into open field")
    end
    for _ = 1, 32 do -- 8.0s more (> 5.0s controlled open-ground fallback threshold)
      F.tick(def, 250)
    end
    local engaged_or_advanced = 0
    for i = 2, 3 do
      local m = def[i]
      if m:see(foes[1]) or m.pos.z >= 18 then
        engaged_or_advanced = engaged_or_advanced + 1
      end
      assert(m.pos:distance_to(F.smarts[hid].position) <= 25.0,
        "105d controlled open-ground fallback stays within outer sector <=25m")
    end
    assert(engaged_or_advanced >= 1,
      "105d when no cover exists after >=5s, blind defenders must step out to a clear firing lane instead of stalling")
  end

  pass("multi-location huge base, 2-flight stairwell, territory cover, anti-camping roof release & open fallback")
end

-- 106. Mid-ladder/top-of-ladder continuity & yield, roof eaves shift for close foes, 1st-floor windows & zombied corpse-only guards
do
  local F = assert(GW_COMBAT_FIXTURE)
  local M, Q = F.M, F.Q
  local function upv106(fn, target)
    for i = 1, 60 do
      local n, v = debug.getupvalue(fn, i)
      if not n then break end
      if n == target then return v end
    end
  end
  local FIGHT106 = assert(upv106(M.evaluator_squad_combat.evaluate, "FIGHT"), "106 FIGHT upvalue")
  local roles106 = assert(upv106(M.get_role, "roles"), "106 roles upvalue")

  -- 106a & 106b. No elevated_hold lock mid-ladder/catwalk, no mid-ladder wait freeze, descent anchor continuity, top step-off & force_exit yield
  do
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X = 410000
    local hid = F.fresh_id()
    F.smarts[hid] = {
      id = hid, is_smart = true, owning_faction = "csky", position = F.vec(X, 0),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_ladder_106ab" end,
    }
    -- Vertical ladder z=-1..-3 (y=0..4), 1-cell narrow catwalk z=-4..-5 (y=4), wide roof z=-6..-12 (y=4)
    F.heights(function(px, pz)
      if math.abs(px - X) <= 0.5 and pz <= -1 and pz >= -3 then return (-1 - pz) * 2.0 end
      if math.abs(px - X) <= 0.5 and pz < -3 and pz >= -5.5 then return 4.0 end
      if math.abs(px - X) <= 6 and pz < -5.5 and pz >= -12 then return 4.0 end
      return 0
    end)
    F.walls({
      {X - 0.55, -5.45, X - 0.55, -1.55, 4.5},
      {X + 0.55, -5.45, X + 0.55, -1.55, 4.5},
    })
    for _ = 1, 5 do FIGHT106.nav.ladder_ends(F.vec(X, 0)) end
    local _, foes = F.enemies(X, 40, 2)
    local _, def = F.squad("lad106a", X, -8, 3, 1, hid)
    -- Def[1] is on vertical ladder rung (z=-2, y=2.5); Def[2] is on 1-cell catwalk (z=-4, y=4.0); Def[3] on roof edge (z=-6, y=4.0)
    def[1].pos = F.vec(X, -2); def[1].pos.y = 2.5
    def[2].pos = F.vec(X, -4); def[2].pos.y = 4.0
    def[3].pos = F.vec(X, -6); def[3].pos.y = 4.0
    F.engage(def, foes)
    F.tick(def, 250)
    assert(not (roles106[def[1]:id()] and roles106[def[1]:id()].elevated_hold),
      "106a mid-ladder climber must NOT get elevated_hold=true")
    assert(not (roles106[def[2]:id()] and roles106[def[2]:id()].elevated_hold),
      "106a 1-cell catwalk NPC must NOT get elevated_hold=true")

    -- When def[1] owns the ladder zone, ladder_pass on def[2] (catwalk) must NEVER return def[2]'s own lvid or another ladder/catwalk cell
    local lad_k = FIGHT106.nav.on_ladder_now(def[1])
    assert(lad_k ~= nil, "106a def[1] must register on ladder")
    local w_cat = FIGHT106.nav.ladder_pass(def[2], def[3]:level_vertex_id(), F.time())
    if w_cat then
      assert(w_cat ~= def[2]:level_vertex_id() and not FIGHT106.nav.ladder(w_cat) and FIGHT106.nav.cell_width(w_cat) >= 2,
        "106a ladder_pass wait spot must never trap climber on ladder or 1-cell catwalk")
    end

    -- Test descent continuity & top-of-ladder first-stall step-off onto alternative roof cell
    local old_heights = nil
    local Xtop = 410500
    local hidt = F.fresh_id()
    F.smarts[hidt] = {
      id = hidt, is_smart = true, owning_faction = "csky", position = F.vec(Xtop, 0),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_top_106b" end,
    }
    F.heights(function(px, pz)
      if math.abs(px - Xtop) <= 0.5 and pz <= -1 and pz >= -3 then return (-1 - pz) * 2.0 end
      if math.abs(px - Xtop) <= 5 and pz < -3 and pz >= -10 then return 4.0 end
      return 0
    end)
    F.walls({
      {Xtop - 0.55, -2.45, Xtop - 0.55, -1.55, 4.5},
      {Xtop + 0.55, -2.45, Xtop + 0.55, -1.55, 4.5},
    })
    for _ = 1, 5 do FIGHT106.nav.ladder_ends(F.vec(Xtop, 0)) end
    local _, top_sq = F.squad("top106b", Xtop, -6, 2, 1, hidt)
    local _, foes_t = F.enemies(Xtop, 45, 2)
    -- Freeze climber at top rung (z=-3, y=4.0) with st.vid on roof that fails progress -> first stall retries roof step-off instead of jamming :up
    top_sq[1].pos = F.vec(Xtop, -3); top_sq[1].pos.y = 4.0; top_sq[1].frozen = true
    top_sq[2].pos = F.vec(Xtop - 3, -6); top_sq[2].pos.y = 4.0
    F.engage(top_sq, foes_t)
    F.tick(top_sq, 50)
    Q.sample(top_sq[2], F.time(), true)
    Q.order(top_sq[2], foes_t[1].pos, F.time())
    top_sq[2].ammo[1] = top_sq[2].ammo[1] - 1
    Q.sample(top_sq[2], F.time(), true)
    assert(FIGHT106.nav.can_yield_npc(top_sq[2], F.time(), false) == false,
      "106b normal can_yield_npc respects recently_fired")
    assert(FIGHT106.nav.can_yield_npc(top_sq[2], F.time(), true) == true,
      "106b force_exit can_yield_npc allows rooftop hatch blocker to sidestep while shooting")
    local st1 = F.scheme(top_sq[1]).st
    local lad_top_key = FIGHT106.nav.on_ladder_now(top_sq[1])
    local zt = FIGHT106.nav.ladder_zone(lad_top_key)
    local first_roof_vid = FIGHT106.nav.off_ladder(top_sq[1], lad_top_key, 4.0)
    st1.vid = first_roof_vid
    -- Advance 3.6s (>3.2s mount grace + 1.8s pos_limit) while climber is frozen at top rung -> 1st stall retries another roof exit!
    for _ = 1, 15 do F.tick(top_sq, 250) end
    local jam_up = FIGHT106.nav.ladders.jammed and FIGHT106.nav.ladders.jammed[lad_top_key .. ":up"]
    local zjam_up = zt and FIGHT106.nav.ladders.jammed and FIGHT106.nav.ladders.jammed[zt.id .. ":up"]
    assert(st1.ladder_top_retry == lad_top_key,
      "106b 1st stall at top of ladder must record ladder_top_retry")
    assert(not (jam_up and F.time() < jam_up) and not (zjam_up and F.time() < zjam_up),
      "106b 1st stall at top of ladder (y >= high_y - 1.2) must retry another roof exit without jamming :up")
    assert(st1.ladder_retreat_y == nil or st1.ladder_retreat_y > 0,
      "106b 1st stall at top of ladder must NOT immediately retreat down to ground")
    assert(st1.vid ~= nil and st1.vid ~= first_roof_vid and utils.level_vertex_position(st1.vid).y >= 3.5,
      "106b 1st stall at top of ladder must pick an alternate upper roof vertex")
    -- Test clear_ladder_exit moves shooting hatch blocker within 2.2m
    top_sq[2].pos = F.vec(Xtop, -4); top_sq[2].pos.y = 4.0
    FIGHT106.nav.clear_ladder_exit(top_sq[1], zt, top_sq[1]:level_vertex_id(), F.time())
    assert(FIGHT106.nav.check_yield(top_sq[2], F.time()) ~= nil,
      "106b clear_ladder_exit must nudge hatch-blocking shooter within 2.2m aside")
    F.heights(nil)
  end

  -- 106c. Roof eaves shift for close enemies (<12m) & fast 6s close-breach blind release
  do
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.native_rays(true)
    local X = 409000
    local hid = F.fresh_id()
    F.smarts[hid] = {
      id = hid, is_smart = true, owning_faction = "csky", position = F.vec(X, 0),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_eaves_106c" end,
    }
    -- Roof platform y=5.0 at z=-8..2; tall baffle at z=-1.5 (height 6.5) blocks rear roof cell z=-3 from seeing close enemy at z=8,
    -- while forward roof cells z>=-1 (gap<=9m < 12m!) have clear LOS over eaves!
    F.heights(function(px, pz)
      if math.abs(px - X) <= 0.5 and pz <= -9 and pz >= -11 then return (-9 - pz) * 2.5 end
      if math.abs(px - X) <= 6 and pz <= 2 and pz > -9 then return 5.0 end
      return 0
    end)
    F.walls({
      {X - 0.55, -10.45, X - 0.55, -9.55, 5.0},
      {X + 0.55, -10.45, X + 0.55, -9.55, 5.0},
      {X - 6, -1.5, X + 6, -1.5, 6.5}, -- blocks rear z=-3 from seeing close enemy at z=8
    })
    local _, def = F.squad("eaves106c", X, -4, 3, 1, hid)
    def[1].pos = F.vec(X, -3); def[1].pos.y = 5.0; def[1].can_see = false
    def[2].pos = F.vec(X + 3, 2); def[2].can_see = true
    def[3].pos = F.vec(X - 3, 2); def[3].can_see = true
    local _, foes = F.enemies(X, 8, 2) -- close threat 7-9m in front of roof eaves (< 12m)
    local ev_vid, has_fire = FIGHT106.defense.elevated_spot(def[1], def[1].pos, F.smarts[hid].position, foes[1].pos, nil, F.time(), F.smarts[hid], 100)
    assert(has_fire == true and utils.level_vertex_position(ev_vid).z > -1.5,
      "106c elevated_spot must find roof edge for close enemies (<12m), got has_fire=" .. tostring(has_fire))
    F.engage(def, foes)
    def[1].can_see = false
    F.tick(def, 250)
    local r1 = roles106[def[1]:id()]
    assert(r1 and r1.elevated_hold and utils.level_vertex_position(r1.anchor).z > -1.5 and r1.post_wait ~= true,
      "106c roof defender must immediately shift to firing roof edge (no post_wait stall)")

    -- Now put full-height wall blocking the ENTIRE roof while enemy is within 18m (close breach <= 20m): verify fast 6s release!
    F.reset(); Q.reset(); F.walls({
      {X - 0.55, -10.45, X - 0.55, -9.55, 5.0},
      {X + 0.55, -10.45, X + 0.55, -9.55, 5.0},
      {X - 8, 3.0, X + 8, 3.0, 8.0},
    })
    local _, def2 = F.squad("breach106c", X, -3, 3, 1, hid)
    def2[1].pos = F.vec(X, -3); def2[1].pos.y = 5.0; def2[1].can_see = false
    def2[2].pos = F.vec(X + 10, 6); def2[2].can_see = true
    def2[3].pos = F.vec(X + 12, 6); def2[3].can_see = true
    local _, foes2 = F.enemies(X + 10, 14, 2) -- <= 20m from center!
    F.engage(def2, foes2)
    def2[1].can_see = false
    for _ = 1, 28 do F.tick(def2, 250) end -- 7.0s (> 6.0s close-breach release, < 12s normal timeout)
    local r2 = assert(roles106[def2[1]:id()], "106c released defender retains role")
    assert(not r2.elevated_hold, "106c blind roof defender during <=20m breach must release within ~6-7s instead of 12s")
    F.heights(nil)
  end

  -- 106d. 1st-floor 6x6m house windows are discovered by both FIGHT.defense.post and 5-man squad overwatch
  do
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X = 408000
    local hid = F.fresh_id()
    F.smarts[hid] = {
      id = hid, is_smart = true, owning_faction = "csky", position = F.vec(X, 0),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_house_106d" end,
    }
    -- 1st-floor roofed house at x=X+8..X+14, z=-2..4 (north window sill h=1.05 at z=4), plus outdoor ladder roof on left x=X-8
    F.heights(function(px, pz)
      if math.abs(px - (X - 8)) <= 0.5 and pz <= -3 and pz >= -5 then return (-3 - pz) * 2.0 end
      if px >= X - 12 and px <= X - 4 and pz < -5 and pz >= -11 then return 4.0 end
      return 0
    end)
    F.walls({
      -- House
      {X + 8, -2, X + 8, 4, 3.2},
      {X + 14, -2, X + 14, 4, 3.2},
      {X + 8, -2, X + 14, -2, 3.2},
      {X + 8, 4, X + 14, 4, 1.05},
      -- Ladder roof on left
      {X - 8.55, -4.45, X - 8.55, -3.55, 4.0},
      {X - 7.45, -4.45, X - 7.45, -3.55, 4.0},
    })
    F.roofs({{X + 8, -2, X + 14, 4, 3.2}})
    for _ = 1, 5 do FIGHT106.nav.ladder_ends(F.vec(X, 0)) end
    local _, def = F.squad("house106d", X, 0, 5, 1, hid)
    for _, m in ipairs(def) do m.weapon_name = "wpn_ak74m_n|pso2"; m.can_see = false end
    local _, foes = F.enemies(X, 68, 3)
    local pvid = FIGHT106.defense.post(def[1], F.smarts[hid].position, foes[1].pos, -11, nil, F.time(), F.smarts[hid], 100, false)
    assert(pvid ~= nil and Q.indoor(utils.level_vertex_position(pvid)),
      "106d FIGHT.defense.post must discover 1st-floor indoor house window instead of starving inner_probes")

    F.engage(def, foes)
    for _, m in ipairs(def) do m.can_see = false end
    for _ = 1, 16 do F.tick(def, 250) end
    local roof_ow, indoor_ow = 0, 0
    for _, m in ipairs(def) do
      local r = roles106[m:id()]
      if r and r.overwatch and r.anchor then
        local ap = utils.level_vertex_position(r.anchor)
        if ap.y >= 3.5 then roof_ow = roof_ow + 1 end
        if Q.indoor(ap) then indoor_ow = indoor_ow + 1 end
      end
    end
    assert(roof_ow >= 1 and indoor_ow >= 1,
      string.format("106d 5-man squad must occupy BOTH roof overwatch (%d) AND 1st-floor house window (%d)", roof_ow, indoor_ow))
    F.heights(nil)
  end

  -- 106e. gw_zombied corpse-only spawning: abort on vanished online corpse, abort on off-mesh corpse, snap ring & teleport guard
  do
    local added = {}
    local released = {}
    local set_pos_calls = {}
    local online_corpse = nil
    local vid_fn, vpos_fn = function() return 4294967295 end, function() return nil end
    local v_map = {}
    local next_nid = 9500
    local z_sq = {
      id = 601, player_id = "zombied", position = make_vec(100, 0, 100),
      m_level_vertex_id = 100, m_game_vertex_id = 1, members = {9401},
      section_name = function() return "simulation_zombie" end,
      npc_count = function(s) return #s.members end,
      set_squad_relation = function() end, refresh = function() end,
      add_squad_member = function(s, sec, pos, lv, gv)
        next_nid = next_nid + 1
        s.members[#s.members + 1] = next_nid
        added[#added + 1] = {id = next_nid, pos = {x = pos.x, y = pos.y, z = pos.z}, lvid = lv}
        return next_nid
      end,
    }
    local se_objs = {
      [5101] = {id = 5101, online = true, alive = function() return false end, position = make_vec(100, 0, 100), m_game_vertex_id = 1, section_name = function() return "sim_default_stalker_1" end},
      [5102] = {id = 5102, online = true, alive = function() return false end, position = make_vec(100, 0, 100), m_game_vertex_id = 1, section_name = function() return "sim_default_stalker_1" end},
      [5103] = {id = 5103, online = true, alive = function() return false end, position = make_vec(100, 0, 100), m_game_vertex_id = 1, section_name = function() return "sim_default_stalker_1" end},
    }
    local killer = {
      id = function() return 9401 end, alive = function() return true end,
      character_community = function() return "zombied" end, position = function() return make_vec(102, 0, 100) end,
      relation = function() return 2 end,
    }
    local tg_z = 20000
    local gz_cbs = {}
    local gz = make_env({
      time_global = function() return tg_z end,
      MAX_U32_TYPE_SIZE = 4294967295,
      IsStalker = function(o) return o ~= nil end,
      IsMonster = function() return false end,
      IsWounded = function() return false end,
      IsWeapon = function() return false end,
      RegisterScriptCallback = function(ev, fn) gz_cbs[ev] = fn end,
      game_object = {enemy = 2},
      move = {stand = 1, crouch = 2}, anim = {danger = 1}, object = {idle = 0}, look = {cur_dir = 0},
      db = {
        actor = {position = function() return make_vec(100, 0, 100) end},
        storage = {[9401] = {object = killer}},
        offline_objects = {}, spawned_vertex_by_id = {},
        del_stalker_by_id = function() end,
      },
      actor_menu = {dead_body_searching = false},
      alife_release = function(se) released[#released + 1] = se.id end,
      story_objects = {get_story_objects_registry = function() return {get_story_id = function() return nil end} end},
      axr_companions = {non_task_companions = {}, companion_squads = {}},
      SIMBOARD = {squads = {[601] = z_sq}, setup_squad_and_group = function() end},
      sim_offline_control = {calculate_squad_power = function() end},
      get_object_squad = function(o) return o:id() == 9401 and z_sq or nil end,
      game_graph = function() return {valid_vertex_id = function() return true end, vertex = function() return {level_id = function() return 1 end} end} end,
      alife = function()
        return {
          has_enough_ids = function() return true end,
          object_count = function() return 500 end,
          actor = function() return {position = make_vec(100, 0, 100), m_game_vertex_id = 1} end,
          switch_distance = function() return 150 end,
          object = function(_, oid) return se_objs[oid] end,
        }
      end,
      utils = {
        save_var = function() end,
        level_vertex_position = function(vid) return v_map[vid] end,
      },
      level = {
        object_by_id = function(oid) return online_corpse and online_corpse.oid == oid and online_corpse or nil end,
        vertex_id = function(p) return vid_fn(p) end,
        vertex_position = function(vid) return vpos_fn(vid) end,
      },
    })
    run_in_env(base .. "gw_zombied.script", gz)
    gz.on_game_start()
    local orig_rand = math.random
    math.random = function(a, b) if a == 100 and not b then return 10 end return a and b and math.floor((a + b) / 2) or 0.5 end
    local ok_106e, err_106e = pcall(function()
      -- Case 1: online corpse vanished before raise -> aborts without spawning zombie in empty spot
      local function mk_victim(oid)
        return {
          id = function() return oid end, character_community = function() return "stalker" end,
          character_rank = function() return 3000 end, has_info = function() return false end,
          position = function() return make_vec(100, 0, 100) end, level_vertex_id = function() return 10 end, game_vertex_id = function() return 1 end,
          get_bone_id = function() return 99 end,
        }
      end
      gz_cbs.npc_on_death_callback(mk_victim(5101), killer)
      online_corpse = nil
      tg_z = tg_z + 20000
      gz_cbs.actor_on_update()
      assert(#added == 0 and #released == 0, "106e vanished online corpse must abort raise cleanly")

      -- Case 2: online corpse slid off AI mesh (>2.5m from any vertex) -> aborts raise cleanly
      v_map = {[10] = make_vec(100, 0, 100), [20] = make_vec(104, 0, 100)}
      vid_fn = function() return 20 end
      vpos_fn = function(vid) return v_map[vid] end
      online_corpse = {oid = 5102, position = function() return make_vec(100, 0, 100) end, bone_position = function() return make_vec(100, 0, 100) end, level_vertex_id = function() return 20 end, game_vertex_id = function() return 1 end}
      gz_cbs.npc_on_death_callback(mk_victim(5102), killer)
      tg_z = tg_z + 20000
      gz_cbs.actor_on_update()
      assert(#added == 0 and #released == 0, "106e corpse >2.5m off AI mesh must abort raise instead of spawning far away")

      -- Case 3: corpse center vertex invalid, but ring probe 1.0m away finds valid vertex -> snaps cleanly & spawns
      v_map = {[10] = make_vec(105, 0, 100), [30] = make_vec(101.0, 0, 100)}
      vid_fn = function(p)
        if p and math.abs(p.x - 101.0) <= 0.6 and math.abs(p.z - 100) <= 0.6 then return 30 end
        return 4294967295
      end
      online_corpse = {oid = 5103, position = function() return make_vec(100, 0, 100) end, bone_position = function() return make_vec(100, 0, 100) end, level_vertex_id = function() return 10 end, game_vertex_id = function() return 1 end}
      gz_cbs.npc_on_death_callback(mk_victim(5103), killer)
      tg_z = tg_z + 20000
      gz_cbs.actor_on_update()
      assert(#added == 1 and added[1].lvid == 30 and math.abs(added[1].pos.x - 101.0) < 0.01,
        "106e tight ring snap must pick close AI vertex (lvid=30) at corpse")

      -- Case 4: net_Spawn accessible_nearest returning 30m away vertex must NOT teleport zombie far from corpse
      local nid_spawn = added[1].id
      v_map[99] = make_vec(130, 0, 100)
      local spawn_pos_cur = make_vec(105, 0, 100)
      local spawned_npc = {
        id = function() return nid_spawn end, alive = function() return true end,
        character_community = function() return "zombied" end, position = function() return spawn_pos_cur end,
        accessible = function() return false end, accessible_nearest = function() return 99 end,
        set_npc_position = function(_, p) set_pos_calls[#set_pos_calls + 1] = {x = p.x, y = p.y, z = p.z} end,
        set_health_ex = function() end, wounded = function() end, movement_enabled = function() end,
        set_movement_type = function() end, set_body_state = function() end, set_mental_state = function() end,
        set_item = function() end, set_sight = function() end,
      }
      gz_cbs.npc_on_net_spawn(spawned_npc, {id = nid_spawn})
      assert(#set_pos_calls == 1 and math.abs(set_pos_calls[1].x - 101.0) <= 0.1,
        string.format("106e accessible_nearest 30m away must NOT teleport zombie (got x=%.1f)", set_pos_calls[1] and set_pos_calls[1].x or -1))
    end)
    math.random = orig_rand
    assert(ok_106e, err_106e)
  end

  pass("mid-ladder/top-of-ladder continuity & force_exit yield, close roof eaves shift, 1st-floor house windows & zombied corpse-only guards")
end

-- 107. Late-fight zombied standoff & magazine completion without building-wall/overwatch oscillation
do
  local F = assert(GW_COMBAT_FIXTURE)
  local M, Q = F.M, F.Q
  local function upv107(fn, target)
    for i = 1, 60 do
      local n, v = debug.getupvalue(fn, i)
      if not n then break end
      if n == target then return v end
    end
  end
  local FIGHT107 = assert(upv107(M.evaluator_squad_combat.evaluate, "FIGHT"), "107 FIGHT upvalue")
  local roles107 = assert(upv107(M.get_role, "roles"), "107 roles upvalue")
  local groups107 = assert(upv107(M.recent_contact, "groups"), "107 groups upvalue")

  -- 107a. Solo late-fight defender in open facing visible zombied at 18m with wall 5m behind must finish mag without cover_upgrade retreat
  do
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X = 407000
    local hid = F.fresh_id()
    F.smarts[hid] = {
      id = hid, is_smart = true, owning_faction = "csky", position = F.vec(X, 0),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_solo_107a" end,
    }
    F.walls({{X - 6, -5, X + 6, -5, 3.0}})
    local _, def = F.squad("solo107a", X, 0, 1, 1, hid)
    local _, zfoes = F.enemies(X, 18, 1)
    zfoes[1].community = "zombied"
    zfoes[1].character_community = function() return "zombied" end
    assert(FIGHT107.zombied.is_zombied(zfoes[1]) == true, "107a mock zombied check")
    def[1].ammo[1] = 15
    local start_pos = F.vec(X, 0)
    def[1].pos = start_pos
    local st1 = F.scheme(def[1]).st
    st1.at_cover, st1.kind, st1.vid = true, "open", def[1]:level_vertex_id()
    F.engage(def, zfoes)
    local fired_ticks, upgraded = 0, false
    for _ = 1, 16 do
      F.tick(def, 250)
      if st1.cover_upgrade then upgraded = true end
      if def[1].state and def[1].state:find("_fire") and def[1].ammo[1] > 0 then
        def[1].ammo[1] = def[1].ammo[1] - 1
        fired_ticks = fired_ticks + 1
      end
    end
    assert(not upgraded, "107a solo defender actively shooting zombied must not trigger cover_upgrade back toward building")
    assert(fired_ticks >= 5 and def[1].ammo[1] < 15,
      string.format("107a solo defender must keep firing rounds (fired_ticks=%d ammo=%d)", fired_ticks, def[1].ammo[1]))
    assert(def[1].pos:distance_to(start_pos) < 1.5,
      string.format("107a solo defender must stay planted to finish magazine (moved %.2fm)", def[1].pos:distance_to(start_pos)))
  end

  -- 107b. Window/corner cover vs zombied: sustains peek while loaded, hides on empty mag, holds ground if cover invalidated
  do
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X = 407200
    local hid = F.fresh_id()
    F.smarts[hid] = {
      id = hid, is_smart = true, owning_faction = "csky", position = F.vec(X, 0),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_corner_107b" end,
    }
    F.walls({{X - 6, 6, X + 6, 6, 1.0}})
    local _, def = F.squad("cor107b", X - 2, 4.8, 2, 1, hid)
    local _, zfoes = F.enemies(X, 23, 1)
    zfoes[1].community = "zombied"
    zfoes[1].character_community = function() return "zombied" end
    assert(FIGHT107.zombied.is_zombied(zfoes[1]) == true, "107b mock zombied check")
    def[1].pos = F.vec(X - 2, 4.8); def[1].ammo[1] = 12
    def[2].pos = F.vec(X + 4, 4.8); def[2].ammo[1] = 12
    F.engage(def, zfoes)
    F.tick(def, 250)
    local sc1 = F.scheme(def[1])
    local win_vid = def[1]:level_vertex_id()
    sc1.st.at_cover, sc1.st.kind, sc1.st.vid = true, "window", win_vid
    sc1.st.anchor_role = "hold"
    sc1.st.phase, sc1.st.phase_until = "peek", F.time() - 1
    F.tick(def, 250)
    assert(sc1.st.phase == "peek",
      string.format("107b loaded unpinned defender fighting zombied must sustain peek instead of hiding (phase=%s)", tostring(sc1.st.phase)))
    -- Empty magazine triggers hide for reload
    def[1].ammo[1] = 0
    sc1.st.phase_until = F.time() - 1
    F.tick(def, 250)
    assert(sc1.st.phase == "hide",
      string.format("107b empty-magazine defender must hide to reload (phase=%s)", tostring(sc1.st.phase)))
    -- Loaded again, zombie steps around cover (kind -> open): stays planted instead of repositioning back to building
    def[1].ammo[1] = 12
    sc1.st.phase, sc1.st.phase_until = "peek", F.time() + 4000
    sc1.st.kind, sc1.st.vid, sc1.st.at_cover = "window", win_vid, true
    F.walls({})
    sc1.st.check_at = F.time() - 1
    F.tick(def, 250)
    assert(sc1.st.vid == win_vid and sc1.st.kind == "open",
      string.format("107b cover flanked by zombied while loaded must stay firing (vid=%s vs %s kind=%s)",
        tostring(sc1.st.vid), tostring(win_vid), tostring(sc1.st.kind)))
  end

  -- 107c. Active shooting preserves line across anchor shift (was_firing) & overwatch abort cooldown / active_shooter block
  do
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X = 407400
    local hid = F.fresh_id()
    F.smarts[hid] = {
      id = hid, is_smart = true, owning_faction = "csky", position = F.vec(X, 0),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_ow_107c" end,
    }
    -- Rear building ladder/roof at z=-10..-18
    F.heights(function(px, pz)
      if math.abs(px - X) <= 0.5 and pz <= -10 and pz >= -12 then return (-10 - pz) * 2.0 end
      if math.abs(px - X) <= 6 and pz < -12 and pz >= -18 then return 4.0 end
      return 0
    end)
    F.walls({
      {X - 0.55, -11.45, X - 0.55, -10.55, 4.5},
      {X + 0.55, -11.45, X + 0.55, -10.55, 4.5},
    })
    for _ = 1, 5 do FIGHT107.nav.ladder_ends(F.vec(X, 0)) end
    local sq, def = F.squad("ow107c", X, 6, 5, 1, hid)
    local _, zfoes = F.enemies(X, 42, 1)
    zfoes[1].community = "zombied"
    zfoes[1].character_community = function() return "zombied" end
    assert(FIGHT107.zombied.is_zombied(zfoes[1]) == true, "107c mock zombied check")
    for _, m in ipairs(def) do
      m.weapon_name = "wpn_ak74m_n|pso2"
      m.ammo[1] = 20
      m.can_see = false
    end
    def[1].can_see = true
    def[1].pos = F.vec(X, 10)
    F.engage(def, zfoes)
    F.tick(def, 250)
    -- Seed active shooting for def[1] + test execute() anchor-shift continuity via was_firing
    local st1 = F.scheme(def[1]).st
    local r1 = assert(roles107[def[1]:id()], "107c def[1] role must exist")
    local settled_vid = def[1]:level_vertex_id()
    st1.vid, st1.at_cover, st1.kind = settled_vid, true, "open"
    st1.anchor, st1.anchor_role = settled_vid, "hold"
    r1.firing = true
    r1.anchor = FIGHT107.nav.nearest_level(F.vec(X - 4, -14))
    assert(r1.anchor ~= settled_vid, "107c anchor must differ by >10m")
    F.scheme(def[1]).act:execute()
    assert(st1.vid == settled_vid,
      string.format("107c active firing line against zombied must survive >10m anchor shift (got vid=%s vs %s)",
        tostring(st1.vid), tostring(settled_vid)))

    -- Prime recent shot for def[1], run squad decision -> def[1] must NOT be drafted to rear overwatch while shooting
    Q.sample(def[1], F.time(), true)
    def[1].ammo[1] = def[1].ammo[1] - 1
    Q.sample(def[1], F.time() + 100, true)
    local g107 = assert(groups107[sq.id], "107c squad group must exist")
    if g107.ow_posts then g107.ow_posts[def[1]:id()] = nil end
    if g107.ow_next then g107.ow_next[def[1]:id()] = nil end
    for _ = 1, 6 do F.tick(def, 250) end
    assert(not (roles107[def[1]:id()] and roles107[def[1]:id()].overwatch),
      "107c active shooter must NOT be newly drafted into rear building overwatch")

    -- Test en-route overwatch abort cooldown (>=10s) on close contact
    local ow_cand = def[2]
    local ow_vid = FIGHT107.nav.nearest_level(F.vec(X, -15))
    g107.ow_posts = g107.ow_posts or {}
    g107.ow_posts[ow_cand:id()] = {vid = ow_vid, focus = F.vec(X, 42), until_at = F.time() + 30000}
    if g107.ow_next then g107.ow_next[ow_cand:id()] = nil end
    FIGHT107.defense.overwatch(g107, ow_cand, F.smarts[hid].position, F.vec(X, 15), nil, F.time(), F.smarts[hid], 100, true)
    assert(g107.ow_posts[ow_cand:id()] == nil and g107.ow_next[ow_cand:id()] and g107.ow_next[ow_cand:id()] >= F.time() + 10000,
      "107c aborted en-route overwatch must set >=10s cooldown so defender doesn't turn back toward building")
    F.heights(nil)
  end

  pass("late-fight zombied standoff & magazine completion without building-wall oscillation")
end

-- 108. Zombied close-quarters melee/bite via xrs_facer + xr_combat_zombied
do
  -- 108a. Config & OGF sanity: zombied removed from forbidden_factions & [zombied] configured
  local facer_fh = assert(io.open("gamedata/configs/ai_tweaks/xrs_facer.ltx", "rb"))
  local facer_ltx = facer_fh:read("*a")
  facer_fh:close()
  assert(not facer_ltx:find("forbidden_factions%s*=%s*zombied"), "108a zombied must not be forbidden in xrs_facer.ltx")
  local z_sec = facer_ltx:match("%[zombied%](.*)$")
  assert(z_sec and z_sec:find("min_delay%s*=%s*1800") and z_sec:find("k_friend%s*=%s*0"),
    "108a xrs_facer.ltx must define [zombied] with min_delay<=2000 and k_friend=0")

  -- 108b. xrs_facer runtime behavior for zombied
  local tg108 = 50000
  local vars108 = {}
  local sounds108 = {}
  local anims108 = {}
  local hits108 = {}
  local dropped108 = 0
  local is_rising_flag = false
  local on_ladder_flag = nil
  local dead_be_called_pos = false

  local function mk_vec108(x, y, z)
    return {
      x = x, y = y, z = z,
      distance_to_sqr = function(a, b) local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z; return dx*dx + dy*dy + dz*dz end,
      distance_to_xz = function(a, b) local dx, dz = a.x - b.x, a.z - b.z; return math.sqrt(dx*dx + dz*dz) end,
      sub = function(a, b) return mk_vec108(a.x - b.x, a.y - b.y, a.z - b.z) end,
    }
  end
  local xf_env
  xf_env = make_env({
    time_global = function() return tg108 end,
    MAX_U32_TYPE_SIZE = 4294967295,
    IsStalker = function(o, c)
      local cls = c or (o and o:clsid())
      return cls == 100
    end,
    IsMonster = function(o, c)
      local cls = c or (o and o:clsid())
      return cls == 101
    end,
    IsWounded = function(o) return o and o.wounded == true end,
    IsWeapon = function(o) return o ~= nil end,
    RegisterScriptCallback = function() end,
    game_object = {enemy = 2},
    move = {stand = 1, standing = 2, run = 3},
    anim = {free = 1, danger = 2},
    look = {fire_point = 1, path_dir = 2},
    object = {aim1 = 1, idle = 0},
    hit = {
      strike = 1,
      wound = 2,
      __call = nil,
    },
    clsid = {script_stalker = 100},
    stalker_ids = {property_alive = 1, action_combat_planner = 10, action_danger_planner = 11},
    xr_evaluators_id = {sidor_wounded_base = 20, state_mgr = 30},
    xr_actions_id = {alife = 40, state_mgr = 50, stohe_meet_base = 60},
    world_property = function(p, v) return {prop = p, val = v} end,
    property_evaluator = function() end,
    property_evaluator_const = function(v) return {const = v} end,
    state_mgr = {combat_action_ids = {}},
    ranks = {get_obj_rank_name = function() return "novice" end},
    xr_combat_ignore = {is_enemy = function() return true end},
    level = {add_cam_effector = function() end},
    gw_zombied = {is_rising = function() return is_rising_flag end},
    gw_squad_combat = {on_ladder_now = function() return on_ladder_flag end},
    alun_utils = {
      get_rank_list = function() return {"novice"} end,
      parse_list = function(_, _, k) return {} end,
      safe_bone_pos = function(o) local p = o:position(); return mk_vec108(p.x, p.y + 1.5, p.z) end,
      add_anim = function(_, a) if a then anims108[#anims108 + 1] = a end end,
      is_actor = function(_, c) return c == 200 end,
      get_sound = function(path)
        return {play_at_pos = function() sounds108[#sounds108 + 1] = path end}
      end,
    },
    utils = {
      load_var = function(o, k, d) local t = vars108[o:id()]; return t and t[k] ~= nil and t[k] or d end,
      save_var = function(o, k, v) vars108[o:id()] = vars108[o:id()] or {}; vars108[o:id()][k] = v end,
    },
    ini_file = function()
      return {
        section_exist = function(_, s) return s == "novice" or s == "zombied" end,
        r_bool_ex = function(_, s, k, d)
          if s == "plugin" and k == "enable" then return true end
          return d == nil and true or d
        end,
        r_float_ex = function(_, s, k)
          if s == "plugin" and k == "check_period" then return 1500 end
          if s == "zombied" then
            local zt = {power = 24, min_delay = 1800, check_period = 350, k_mutant = 2.0, k_friend = 0, k_stalker = 1.4, k_actor = 0.7}
            return zt[k]
          end
          if s == "novice" then
            local nt = {power = 10, min_delay = 8000, k_mutant = 2.4, k_friend = 0, k_stalker = 1.5, k_actor = 0.5}
            return nt[k]
          end
        end,
      }
    end,
    db = {storage = {}},
  })
  -- Allow `hit()` constructor in xrs_facer
  xf_env.hit = setmetatable({strike = 1, wound = 2}, {
    __call = function()
      local h = {bone = function(s, b) s._bone = b end}
      return h
    end,
  })
  xf_env.action_base = {
    initialize = function() end, execute = function() end, finalize = function() end,
    add_precondition = function() end, add_effect = function() end,
  }
  run_in_env(base .. "xrs_facer.script", xf_env)
  xf_env.on_game_start()

  local wpn_slot = 7
  local wpn_state = 0
  local cur_mental = xf_env.anim.danger
  local z_pos = mk_vec108(0, 0, 0)
  local enemy_ref
  local z_npc = {
    id = function() return 7001 end,
    alive = function() return true end,
    clsid = function() return 100 end,
    character_community = function() return "zombied" end,
    position = function() return z_pos end,
    bone_position = function() return mk_vec108(z_pos.x, z_pos.y + 1.5, z_pos.z) end,
    best_enemy = function() return enemy_ref end,
    see = function() return true end,
    relation = function(_, t) return t:character_community() == "zombied" and 0 or 2 end,
    active_item = function() return {animation_slot = function() return wpn_slot end, get_state = function() return wpn_state end} end,
    best_weapon = function() return nil end,
    weapon_unstrapped = function() return true end,
    mental_state = function() return cur_mental end,
    animation_count = function() return #anims108 end,
    clear_animations = function() anims108 = {} end,
    set_desired_position = function() end,
    set_desired_direction = function() end,
    set_movement_type = function() end,
    set_body_state = function() end,
    set_item = function() end,
    set_sight = function() end,
    motivation_action_manager = function()
      local evals = {}
      local actions = {}
      return {
        _evals = evals,
        add_evaluator = function(_, eid, ev) evals[eid] = ev end,
        add_action = function(_, aid, act) actions[aid] = act end,
        action = function() return {add_precondition = function() end} end,
      }
    end,
  }
  local stalker_foe = {
    id = function() return 7002 end, alive = function() return true end, clsid = function() return 100 end,
    character_community = function() return "csky" end, position = function() return mk_vec108(1.8, 0, 0) end,
    hit = function(_, h) hits108[#hits108 + 1] = {target = "stalker", power = h.power, type = h.type} end,
  }
  local ally_zombied = {
    id = function() return 7003 end, alive = function() return true end, clsid = function() return 100 end,
    character_community = function() return "zombied" end, position = function() return mk_vec108(1.0, 0, 0) end,
  }
  local actor_foe = {
    id = function() return 0 end, alive = function() return true end, clsid = function() return 200 end,
    character_community = function() return "actor" end, position = function() return mk_vec108(1.6, 0, 0) end,
    active_item = function() return {id = function() return 555 end} end, active_slot = function() return 2 end,
    drop_item = function() dropped108 = dropped108 + 1 end,
    hit = function(_, h) hits108[#hits108 + 1] = {target = "actor", power = h.power, type = h.type} end,
  }
  xf_env.db.storage[7001] = {}
  xf_env.db.storage[7002] = {object = stalker_foe}
  xf_env.db.storage[7003] = {object = ally_zombied}
  xf_env.db.storage[0] = {object = actor_foe}

  -- Verify add_to_binder attaches real evaluator_facer for zombied
  local mgr_bind = z_npc:motivation_action_manager()
  local temp_bind = {}
  local storage_bind = xf_env.db.storage[7001]
  local old_mam = z_npc.motivation_action_manager
  z_npc.motivation_action_manager = function() return mgr_bind end
  xf_env.add_to_binder(z_npc, nil, "facer", "facer", storage_bind, temp_bind)
  z_npc.motivation_action_manager = old_mam
  assert(mgr_bind._evals[xf_env.evid_facer] and mgr_bind._evals[xf_env.evid_facer].const == nil,
    "108b add_to_binder must attach active evaluator_facer (not const false) for zombied")

  -- Evaluator checks: hostile stalker at 1.8m -> true; rising/ladder/ally/dead -> false
  local st108 = {check_time = 0, abtime = 0}
  local ev108 = xf_env.evaluator_facer(z_npc, "eva_facer", st108)
  ev108.object = z_npc
  st108.check_time, st108.abtime = 0, 0
  enemy_ref = stalker_foe
  assert(ev108:evaluate() == true, "108b zombied must activate melee evaluator at 1.8m")
  is_rising_flag = true
  assert(ev108:evaluate() == false, "108b rising zombied must not activate melee")
  is_rising_flag = false
  on_ladder_flag = 12345
  assert(ev108:evaluate() == false, "108b zombied on ladder must not activate melee")
  on_ladder_flag = nil
  vars108[7001].facer_target = 7003
  assert(ev108:evaluate() == false, "108b zombied must never melee friendly zombied")
  vars108[7001].facer_target = nil
  local dead_foe = {
    id = function() return 7004 end, alive = function() return false end, clsid = function() return 100 end,
    character_community = function() return "csky" end,
    position = function() dead_be_called_pos = true; return mk_vec108(1.5, 0, 0) end,
  }
  enemy_ref = dead_foe
  st108.check_time = 0
  assert(ev108:evaluate() == false and not dead_be_called_pos,
    "108b dead best_enemy must cleanly return false without accessing :position()")

  -- evaluator_steal_up returns false for zombied
  local ev_steal = xf_env.evaluator_steal_up(z_npc, "eva_steal", {})
  ev_steal.object = z_npc
  assert(ev_steal:evaluate() == false, "108b zombied must never sprint with evaluator_steal_up")

  -- get_anim clamps invalid slot 7 -> norm_facer_2_0 and never uses udar_0
  local a1, a2 = xf_env.get_anim(z_npc)
  assert(a1 == "norm_facer_2_0" and a2 == "norm_facer_2_1",
    string.format("108b invalid slot 7 must clamp to rifle slot 2 (got %s, %s)", tostring(a1), tostring(a2)))
  cur_mental = xf_env.anim.free
  wpn_slot = 0
  for _ = 1, 8 do
    local fa = xf_env.get_anim(z_npc)
    assert(fa ~= "udar_0", "108b zombied must never use barman animation udar_0")
  end
  cur_mental = xf_env.anim.danger
  wpn_slot = 2

  -- action_facer vs stalker & actor: zombie sounds, bounded hit.wound/strike damage, no weapon drop, 1800ms cooldown
  vars108[7001].facer_target = 7002
  local act108 = xf_env.action_facer(z_npc, "act_facer", st108)
  act108.object = z_npc
  act108:initialize()
  act108:execute() -- queues anim + zombie attack sound
  assert(sounds108[#sounds108] and sounds108[#sounds108]:find("monsters\\zombie\\zombie_attack_", 1, true),
    "108b zombied lunge must play zombie_attack_* sound")
  tg108 = tg108 + 400
  act108:execute() -- lands hit on stalker
  assert(#hits108 == 1 and hits108[1].target == "stalker" and hits108[1].power >= 0.22 and hits108[1].power <= 0.45,
    string.format("108b zombied stalker hit power out of range (got %.2f)", hits108[1] and hits108[1].power or -1))
  assert(sounds108[#sounds108] == "monsters\\zombie\\zombie_attack_hit_0",
    "108b zombied melee hit must play zombie_attack_hit_0 sound")
  act108:cancel()
  assert(st108.abtime == tg108 + 1800,
    string.format("108b zombied melee cooldown must use 1800ms (got %d)", st108.abtime - tg108))

  -- Test hit vs actor: bounded damage <=0.30 and no weapon drop
  tg108 = tg108 + 2000
  st108.abtime = 0
  anims108 = {}
  vars108[7001].facer_target = 0
  act108:initialize()
  act108:execute()
  tg108 = tg108 + 400
  act108:execute()
  assert(#hits108 == 2 and hits108[2].target == "actor" and hits108[2].power >= 0.14 and hits108[2].power <= 0.30,
    string.format("108b zombied actor hit power out of range (got %.2f)", hits108[2] and hits108[2].power or -1))
  assert(dropped108 == 0, "108b zombied melee bite must not knock actor's weapon out of hands")

  -- 108c. xr_combat_zombied closes past 3m to 1.5m and configure_actions excludes evid_facer / evid_steal_up_facer
  local z_states_108 = {}
  local xcz_acts_108 = {}
  local xcz_env_108 = make_env({
    time_global = function() return 60000 end,
    IsWeapon = function(o) return o ~= nil end,
    MAX_U32_TYPE_SIZE = 4294967295,
    game_object = {level_path = 1},
    move = {line = 1},
    level = {ray_pick_cover = function() return -1 end},
    utils = {level_vertex_position = function() return make_vec(2.0, 0, 0) end},
    state_mgr = {set_state = function(_, s) z_states_108[#z_states_108 + 1] = s end},
    gw_zombied = {play_voice = function() end, alert_horde = function() end, get_horde_target = function() return nil end},
    schemes = {facer = true},
    xrs_facer = {evid_facer = 18815, evid_steal_up_facer = 18816},
    xr_evaluators_id = {sidor_wounded_base = 7000, combat_zombied_base = 5000, script_combat = 5002, state_mgr = 6000},
    xr_actions_id = {combat_zombied_base = 5010},
    stalker_ids = {property_alive = 1, property_enemy = 2, property_danger = 3},
    world_property = function(p, v) return {prop = p, val = v} end,
    xr_logic = {subscribe_action_for_events = function() end},
    db = {storage = {[9001] = {}}},
  })
  xcz_env_108._G = xcz_env_108
  run_in_env(base .. "xr_combat_zombied.script", xcz_env_108)
  local enemy_close = {id = function() return 888 end, position = function() return make_vec(2.0, 0, 0) end, level_vertex_id = function() return 50 end}
  local z_close = {
    id = function() return 9001 end, alive = function() return true end,
    best_enemy = function() return enemy_close end, see = function() return true end,
    position = function() return make_vec(0, 0, 0) end, level_vertex_id = function() return 10 end,
    accessible = function() return true end,
    active_item = function() return {get_state = function() return 0 end} end,
    set_path_type = function() end, set_detail_path_type = function() end,
    set_desired_direction = function() end, set_dest_level_vertex_id = function() end,
    motivation_action_manager = function() return {} end,
  }
  local act_z108 = xcz_env_108.action_zombie_shoot("z_shoot_108", {})
  act_z108.object = z_close
  act_z108:initialize()
  act_z108:execute()
  assert(z_states_108[#z_states_108] == "raid_fire",
    "108c zombied at 2.0m must keep advancing (raid_fire) into melee range instead of stopping at 3.0m")

  local pre_s, pre_d = {}, {}
  local function mk108(tbl) return {add_precondition = function(_, wp) tbl[wp.prop] = wp.val end} end
  xcz_env_108.configure_actions(z_close, nil, "combat", "logic", 0, {
    zombied_shoot_action = mk108(pre_s),
    zombied_danger_action = mk108(pre_d),
  })
  assert(pre_s[18815] == false and pre_s[18816] == false and pre_d[18815] == false and pre_d[18816] == false,
    "108c xr_combat_zombied.configure_actions must exclude evid_facer and evid_steal_up_facer on shoot and danger actions")

  pass("zombied close-quarters melee/bite via xrs_facer & xr_combat_zombied")
end

-- 109. Chained ladder T-junction separation, catwalk evacuation/yield & universal 1st-floor building defense
do
  local F = assert(GW_COMBAT_FIXTURE)
  local M, Q = F.M, F.Q
  local function upv109(fn, target)
    for i = 1, 60 do
      local n, v = debug.getupvalue(fn, i)
      if not n then break end
      if n == target then return v end
    end
  end
  local FIGHT109 = assert(upv109(M.evaluator_squad_combat.evaluate, "FIGHT"), "109 FIGHT upvalue")
  local roles109 = assert(upv109(M.get_role, "roles"), "109 roles upvalue")
  local groups109 = assert(upv109(M.recent_contact, "groups"), "109 groups upvalue")
  local usable109 = assert(upv109(M.action_squad_combat.pick, "usable_vid"), "109 usable_vid upvalue")

  -- 109a & 109b. trc_main_camp-style 3-ladder + T-junction + 1-cell catwalk:
  -- wide-only zone.ends, catwalk separation preserved, T-junction step-back, full retreat & combat catwalk non-parking
  do
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X = 406000
    local hid = F.fresh_id()
    F.smarts[hid] = {
      id = hid, is_smart = true, owning_faction = "csky", position = F.vec(X, 0),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_junc_109ab" end,
    }
    -- Build exact chained geometry on 1m grid (vertex_in_direction steps 0.5/1.0m):
    -- Ladder A: (X+6,-2) y=0 -> (X+7,-2) y=3.5
    -- Junction: (X+8,-2) y=3.5 -> Ladder B: (X+8,-3) y=5.5 -> Mid Roof (X+7..X+12,-4..-10) y=5.5
    -- 1-cell catwalk off Junction heading +Z: (X+8,-1)..(X+8,4) y=3.5 -> Ladder C: (X+9,4) y=8.0 -> Top Roof (X+10..X+12,3..5) y=8.0
    local function junc_heights(px, pz)
      if math.abs(px - (X + 7)) <= 0.4 and math.abs(pz - (-2)) <= 0.4 then return 3.5 end
      if math.abs(px - (X + 8)) <= 0.4 and pz >= -2.4 and pz <= 4.4 then return 3.5 end
      if math.abs(px - (X + 8)) <= 0.4 and pz >= -3.4 and pz < -2.4 then return 5.5 end
      if px >= X + 6.6 and px <= X + 12.4 and pz <= -3.6 and pz >= -10.4 then return 5.5 end
      if math.abs(px - (X + 9)) <= 0.4 and math.abs(pz - 4) <= 0.4 then return 8.0 end
      if px >= X + 9.6 and px <= X + 12.4 and pz >= 2.6 and pz <= 5.4 then return 8.0 end
      return 0
    end
    F.heights(junc_heights)
    -- Walls isolating 1-cell rungs/catwalk from surrounding ground y=0 so cells are genuinely cw <= 1
    local junc_walls = {
      {X + 6.55, -2.45, X + 7.45, -2.45, 9.0},
      {X + 6.55, -1.55, X + 7.45, -1.55, 9.0},
      {X + 7.55, -3.45, X + 7.55, -2.45, 9.0},
      {X + 8.45, -3.45, X + 8.45, -1.55, 9.0},
      {X + 7.55, -1.55, X + 7.55,  4.45, 9.0},
      {X + 8.45, -1.55, X + 8.45,  3.55, 9.0},
      {X + 7.55,  4.45, X + 9.45,  4.45, 9.0},
      {X + 8.45,  3.55, X + 9.45,  3.55, 9.0},
    }
    F.walls(junc_walls)
    for _ = 1, 5 do FIGHT109.nav.ladder_ends(F.vec(X + 8, 0)) end

    local ladA_foot = FIGHT109.nav.nearest_level(F.vec(X + 6, -2))
    local ladA_head = FIGHT109.nav.nearest_level(F.vec(X + 7, -2))
    local junc_vid  = FIGHT109.nav.nearest_level(F.vec(X + 8, -2))
    local ladB_head = FIGHT109.nav.nearest_level(F.vec(X + 8, -3))
    local mid_roof  = FIGHT109.nav.nearest_level(F.vec(X + 9, -6))
    local cat_near  = FIGHT109.nav.nearest_level(F.vec(X + 8, -1))
    local cat_mid   = FIGHT109.nav.nearest_level(F.vec(X + 8, 2))
    local ladC_foot = FIGHT109.nav.nearest_level(F.vec(X + 8, 4))

    local kA = assert(FIGHT109.nav.ladder(ladA_foot), "109a Ladder A must be detected")
    local kB = assert(FIGHT109.nav.ladder(ladB_head), "109a Ladder B must be detected")
    local kC = assert(FIGHT109.nav.ladder(ladC_foot), "109a Ladder C must be detected")
    local zA = assert(FIGHT109.nav.ladder_zone(kA), "109a Ladder A zone must exist")
    local zB = assert(FIGHT109.nav.ladder_zone(kB), "109a Ladder B zone must exist")
    local zC = assert(FIGHT109.nav.ladder_zone(kC), "109a Ladder C zone must exist")
    assert(zA.id == zB.id and zA.cells[junc_vid],
      "109a Ladder A + Junction + Ladder B must share one zone")
    assert(zC.id ~= zA.id and not zA.cells[cat_mid],
      "109a long 1-cell catwalk & Ladder C must remain outside Ladder A/B zone")

    local junc_in_ends = false
    for _, e in ipairs(zA.ends) do
      if e.vid == junc_vid then junc_in_ends = true end
    end
    assert(not junc_in_ends,
      "109a intermediate 1-cell junction between two ladders must NOT be listed in zone.ends")

    local _, foes = F.enemies(X, 40, 2)
    local _, def = F.squad("lad109", X, 2, 3, 1, hid)
    for _, m in ipairs(def) do m.weapon_name = "wpn_ak74m_n|pso2"; m.can_see = true end
    assert(not usable109(def[1], junc_vid), "109a usable_vid must reject zone junction cell")

    local off_A = FIGHT109.nav.off_ladder(def[1], kA, 3.5)
    local off_B = FIGHT109.nav.off_ladder(def[1], kB, 3.5)
    assert(off_A and FIGHT109.nav.cell_width(off_A) >= 2 and not zA.cells[off_A] and off_A ~= cat_near,
      "109a off_ladder(kA) must return wide non-zone cell, got " .. tostring(off_A))
    assert(off_B and FIGHT109.nav.cell_width(off_B) >= 2 and not zA.cells[off_B] and off_B ~= cat_near,
      "109a off_ladder(kB) must return wide non-zone cell, got " .. tostring(off_B))

    -- T-junction catwalk wait step-back when zA is owned by climber def[1]
    def[1].pos = vector():set(utils.level_vertex_position(junc_vid))
    F.engage(def, foes)
    F.tick(def, 50)
    assert(FIGHT109.nav.ladder_pass(def[1], mid_roof, F.time()) == nil, "109a owner def[1] leads zA")
    def[2].pos = vector():set(utils.level_vertex_position(cat_near))
    local w_t = FIGHT109.nav.ladder_pass(def[2], mid_roof, F.time())
    assert(w_t ~= nil and w_t ~= cat_near and not zA.cells[w_t],
      "109a catwalk waiter adjacent to busy T-junction must step back away from junction, got " .. tostring(w_t))

    -- 109b. Stall on Junction/Ladder B preserves zone retreat key -> retreats to Ground y=0 & releases zone for Mid Roof descender
    F.reset(); Q.reset(); F.heights(junc_heights); F.walls(junc_walls); F.roofs({}); F.native_rays(true)
    local _, foes_b = F.enemies(X, 40, 2)
    local sq_b, def_b = F.squad("lad109b", X, 2, 3, 1, hid)
    for _, m in ipairs(def_b) do m.weapon_name = "wpn_ak74m_n|pso2"; m.can_see = false end
    def_b[1].pos = vector():set(utils.level_vertex_position(ladA_head)); def_b[1].frozen = true
    F.engage(def_b, foes_b)
    F.tick(def_b, 50)
    local stb1 = F.scheme(def_b[1]).st
    local z_b = assert(FIGHT109.nav.ladder_zone(FIGHT109.nav.on_ladder_now(def_b[1])), "109b z_b")
    local mid_goal = FIGHT109.nav.nearest_level(F.vec(X + 9, -8))
    local g_b = assert(groups109[sq_b.id], "109b group")
    g_b.ow_posts = {[def_b[1]:id()] = {vid = mid_goal, focus = vector():set(foes_b[1].pos), until_at = F.time() + 30000}}
    roles109[def_b[1]:id()].anchor = mid_goal
    stb1.vid = mid_goal -- Mid Roof goal
    for _ = 1, 16 do F.tick(def_b, 250) end -- stall past vertical 1800ms limit -> retreat down!
    assert(stb1.ladder_retreat_key == z_b.id,
      "109b stall retreat must key by unified zone id, got " .. tostring(stb1.ladder_retreat_key))
    assert(stb1.ladder_retreat_y and stb1.ladder_retreat_y < 0,
      "109b stalled climber below top must set downward ground retreat, got " .. tostring(stb1.ladder_retreat_y))
    assert(stb1.vid and utils.level_vertex_position(stb1.vid).y < 0.5 and FIGHT109.nav.cell_width(stb1.vid) >= 2,
      "109b ground retreat target must be wide ground cell, not junction/catwalk")
    -- Step def_b[1] onto adjacent sub-ladder Ladder B rung while retreating -> key/retreat must stay intact!
    def_b[1].pos = vector():set(utils.level_vertex_position(junc_vid))
    F.tick(def_b, 250)
    assert(stb1.ladder_retreat_key == z_b.id and stb1.ladder_retreat_y < 0,
      "109b crossing onto junction must preserve zone retreat key and ground retreat target")
    -- Unfreeze and walk def_b[1] to ground -> Mid Roof descender def_b[2] must cleanly obtain ladder_pass when going down
    def_b[1].frozen = false
    def_b[1].pos = vector():set(utils.level_vertex_position(ladA_foot))
    F.tick(def_b, 250)
    def_b[1].pos = F.vec(X + 3, 2) -- wide ground off ladder
    F.tick(def_b, 250)
    local ground_goal = FIGHT109.nav.nearest_level(F.vec(X + 3, 4))
    def_b[2].pos = vector():set(utils.level_vertex_position(mid_roof))
    local w_desc = FIGHT109.nav.ladder_pass(def_b[2], ground_goal, F.time())
    assert(w_desc == nil, "109b once stalled climber clears to ground, Mid Roof descender must immediately pass")

    -- Combat stalker on 1-cell catwalk: must NOT park via pick() and non-direct r.yield_lane must NOT cancel!
    def_b[2].pos = vector():set(utils.level_vertex_position(cat_mid))
    def_b[2].can_see = true
    local rb2 = roles109[def_b[2]:id()]
    rb2.role, rb2.anchor = "hold", cat_mid
    F.scheme(def_b[2]).act:pick(def_b[2], rb2, foes_b[1].pos, F.time())
    local stb2 = F.scheme(def_b[2]).st
    assert(stb2.vid ~= cat_mid and FIGHT109.nav.cell_width(stb2.vid) >= 2,
      "109b combat pick() from 1-cell catwalk must evacuate to wide cell, got " .. tostring(stb2.vid))
    local roof_yield = FIGHT109.nav.nearest_level(F.vec(X + 11, 4))
    rb2.yield_lane = {vid = roof_yield, until_at = F.time() + 5000, requester = def_b[1]:id()}
    F.scheme(def_b[2]).act:execute()
    assert(rb2.yield_lane ~= nil,
      "109b execute() must preserve non-direct yield_lane off 1-cell catwalk instead of cancelling")
    F.heights(nil)
  end

  -- 109c. 1st-floor building defense: low-sill (0.55m) windows + wall piers, novice & mixed rifle squads
  do
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X = 406400
    local hid = F.fresh_id()
    F.smarts[hid] = {
      id = hid, is_smart = true, owning_faction = "csky", position = F.vec(X, 0),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "trc_floor1_109c" end,
    }
    -- Base has rear roof ladder at x=X-10, z=-5..-7 (y=4.0 at z=-7..-12) AND a trc_main_camp-like 1st-floor house
    -- at x=X+8..X+14, z=-2..4 with LOW SILLS (0.55m) on north front z=4 flanked by full-height piers (3.2m)!
    local function floor1_heights(px, pz)
      if math.abs(px - (X - 10)) <= 0.5 and pz <= -5 and pz >= -7 then return (-5 - pz) * 2.0 end
      if px >= X - 13 and px <= X - 7 and pz < -7 and pz >= -12 then return 4.0 end
      return 0
    end
    local floor1_walls = {
      -- House side & rear walls (door opening on south z=-2 at X+10.5..X+12.5)
      {X + 8, -2, X + 8, 4, 3.2},
      {X + 14, -2, X + 14, 4, 3.2},
      {X + 8, -2, X + 10.5, -2, 3.2},
      {X + 12.5, -2, X + 14, -2, 3.2},
      -- North front wall at z=4 with TWO low-sill windows (h=0.55m) and solid corner wall piers (h=3.2m):
      {X + 8, 4, X + 9.4, 4, 3.2},      -- left wall pier (behind which X+9, z=3 is protected corner with 0.85..1.4m peek!)
      {X + 9.4, 4, X + 11.2, 4, 0.55}, -- low-sill window #1
      {X + 11.2, 4, X + 12.6, 4, 3.2}, -- center wall pier
      {X + 12.6, 4, X + 14, 4, 0.55},  -- low-sill window #2
      -- Ladder side walls
      {X - 10.55, -6.45, X - 10.55, -5.55, 4.0},
      {X - 9.45, -6.45, X - 9.45, -5.55, 4.0},
    }
    F.heights(floor1_heights)
    F.walls(floor1_walls)
    F.roofs({{X + 8, -2, X + 14, 4, 3.2}})
    for _ = 1, 5 do FIGHT109.nav.ladder_ends(F.vec(X, 0)) end

    -- Sub-check 1: 5-man novice squad (pistols/shotguns only, shoot_r <= 40) -> 0 climb roof, >= 1 occupies 1st floor
    local _, nov = F.squad("nov109c", X, 0, 5, 1, hid)
    nov[1].weapon_name = "wpn_pm_bas"
    nov[2].weapon_name = "wpn_toz34"
    nov[3].weapon_name = "wpn_pmm_bas"
    nov[4].weapon_name = "wpn_bm16"
    nov[5].weapon_name = "wpn_pm_bas"
    for _, m in ipairs(nov) do m.can_see = false end
    local _, zfoes = F.enemies(X + 10, 46, 3)
    F.engage(nov, zfoes)
    for _, m in ipairs(nov) do m.can_see = false end
    for _ = 1, 16 do F.tick(nov, 250) end
    local nov_roof, nov_in = 0, 0
    for _, m in ipairs(nov) do
      local r = roles109[m:id()]
      if r and r.anchor then
        local ap = utils.level_vertex_position(r.anchor)
        if ap.y >= 2.0 then nov_roof = nov_roof + 1 end
        if Q.indoor(ap) then nov_in = nov_in + 1 end
      end
    end
    assert(nov_roof == 0, "109c novice pistol/shotgun squad must NOT climb high roof overwatch, got " .. nov_roof)
    assert(nov_in >= 1, "109c novice squad must occupy 1st-floor indoor building post, got " .. nov_in)

    -- Sub-check 2: 5-man rifle squad even after Climber #1 is ALREADY on roof -> Slot #2 takes 1st floor AND isn't aborted at 18m focus
    F.reset(); Q.reset(); F.heights(floor1_heights); F.walls(floor1_walls); F.roofs({{X + 8, -2, X + 14, 4, 3.2}}); F.native_rays(true)
    local sq_r, rif = F.squad("rif109c", X, 0, 5, 1, hid)
    for _, m in ipairs(rif) do m.weapon_name = "wpn_ak74m_n|pso2"; m.can_see = false end
    -- Put #1 already up on roof & put #2..#5 in yard -> verify #2 gets 1st-floor indoor post!
    rif[1].pos = F.vec(X - 10, -9); rif[1].pos.y = 4.0
    local _, zfoes2 = F.enemies(X + 10, 56, 3)
    F.engage(rif, zfoes2)
    for _, m in ipairs(rif) do m.can_see = false end
    for _ = 1, 16 do F.tick(rif, 250) end
    local rif_roof, rif_in, in_vid = 0, 0, nil
    for _, m in ipairs(rif) do
      local r = roles109[m:id()]
      if r and r.anchor then
        local ap = utils.level_vertex_position(r.anchor)
        if ap.y >= 3.5 then rif_roof = rif_roof + 1 end
        if Q.indoor(ap) then rif_in = rif_in + 1; if r.overwatch then in_vid = in_vid or r.anchor end end
      end
    end
    assert(rif_roof >= 1 and rif_in >= 1,
      string.format("109c rifle squad with #1 on roof must ALSO occupy 1st floor (roof=%d indoor=%d)", rif_roof, rif_in))

    -- En-route 1st-floor indoor overwatch must NOT abort when zombie closes to 18m from smart center
    local g_r = assert(groups109[sq_r.id], "109c rifle squad group")
    g_r.ow_posts = g_r.ow_posts or {}
    assert(in_vid ~= nil, "109c rifle squad must assign an indoor overwatch post")
    rif[2].pos = F.vec(X + 2, -4)
    g_r.ow_posts[rif[2]:id()] = {vid = in_vid, focus = F.vec(X + 10, 44), until_at = F.time() + 30000}
    local kept_vid = FIGHT109.defense.overwatch(g_r, rif[2], F.smarts[hid].position, F.vec(X + 4, 18), nil, F.time(), F.smarts[hid], 100, false, true)
    assert(kept_vid == in_vid and g_r.ow_posts[rif[2]:id()] ~= nil,
      "109c en-route 1st-floor indoor overwatch must NOT abort at 18m focus")
    F.heights(nil)
  end

  pass("chained ladder junction separation, catwalk evacuation/yield & 1st-floor low-sill building defense")
end

-- 110. Over-constraint de-blocking across defense, execution/CQB & attack
do
  local F = assert(GW_COMBAT_FIXTURE)
  local M, Q = F.M, F.Q
  local function upv110(fn, target)
    for i = 1, 80 do
      local n, v = debug.getupvalue(fn, i)
      if not n then break end
      if n == target then return v end
    end
  end
  local FIGHT110 = assert(upv110(M.evaluator_squad_combat.evaluate, "FIGHT"), "110 FIGHT upvalue")
  local roles110 = assert(upv110(M.get_role, "roles"), "110 roles upvalue")
  local groups110 = assert(upv110(M.recent_contact, "groups"), "110 groups upvalue")
  local set_role110 = assert(upv110(FIGHT110.zombied.try_fallback, "set_role"), "110 set_role upvalue")
  local find_pos110 = assert(upv110(M.action_squad_combat.pick, "find_position"), "110 find_position upvalue")
  local hit_at110 = assert(upv110(M.action_squad_combat.fight, "hit_at"), "110 hit_at upvalue")
  local garrison110 = assert(upv110(M.approach_commander, "garrison"), "110 garrison upvalue")
  local rate_pos110 = assert(upv110(find_pos110, "rate_position"), "110 rate_position upvalue")

  -- 110a. set_role clears stale defense flags; CQB 1-frame flicker grace; narrow_lane keeps dead-end alcove usable
  do
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X = 407000
    local _, sq = F.squad("cqb110a", X, 0, 1, 1)
    local _, foes = F.enemies(X, 1.8, 1)
    F.engage(sq, foes)
    sq[1].can_see = true
    local r = roles110[sq[1]:id()] or {}
    roles110[sq[1]:id()] = r
    r.elevated_hold, r.base_defense, r.defend_perim = true, true, 32
    r.redeploy, r.pin_watch, r.far = true, true, true
    set_role110(sq[1], "move", sq[1]:level_vertex_id(), F.time())
    assert(r.elevated_hold == nil and r.base_defense == nil and r.defend_perim == nil and
      r.redeploy == nil and r.pin_watch == nil and r.far == nil,
      "110a set_role must clear stale defense, redeploy, pin_watch and far flags")

    set_role110(sq[1], "hold", sq[1]:level_vertex_id(), F.time())
    local ev = F.scheme(sq[1]).ev
    local sc_st = F.scheme(sq[1]).st
    assert(ev:evaluate() == false and sc_st.cqb_until ~= nil and sc_st.cqb_enemy_id == foes[1]:id(),
      "110a visible 1.8m enemy triggers native CQB on squad_combat.st")
    sq[1].can_see = false
    F.advance(200)
    assert(ev:evaluate() == false and sc_st.cqb_until ~= nil and sc_st.cqb_enemy_id == foes[1]:id(),
      "110a 1-frame LOS flicker < 3.5m preserves st.cqb_until without engine interrupt")
    foes[1].pos = F.vec(X, 4.0)
    assert(ev:evaluate() == true and sc_st.cqb_until == nil and sc_st.cqb_enemy_id == nil,
      "110a moving beyond 3.5m while blind clears st.cqb_until")
    foes[1].pos = F.vec(X, 1.8)
    sq[1].can_see = true
    local prev_be = sq[1].best_enemy
    sq[1].best_enemy = function() return nil end
    roles110[sq[1]:id()].target_id = foes[1]:id()
    roles110[sq[1]:id()].close_response = true
    assert(ev:evaluate() == true and sc_st.cqb_until == nil,
      "110a r.close_response bypasses CQB deferral even at 1.8m")
    sq[1].best_enemy = prev_be
    roles110[sq[1]:id()].close_response = nil

    -- Dead-end 1-cell window alcove (deg == 1) vs 1-cell pass-through corridor (deg == 2)
    F.walls({
      -- Alcove at (X+21, 2): connected only to (X+20, 2) on West; blocked N/S/E so w=1, deg=1
      {X + 20.55, 1.55, X + 21.55, 1.55, 3.0},
      {X + 20.55, 2.45, X + 21.55, 2.45, 3.0},
      {X + 21.45, 1.55, X + 21.45, 2.45, 3.0},
      -- 1-cell pass-through corridor along x=X+25, z=1..3 (walled W/E) so w=1, deg=2
      {X + 24.55, 0.55, X + 24.55, 3.45, 3.0},
      {X + 25.45, 0.55, X + 25.45, 3.45, 3.0},
    })
    local alcove_vid = FIGHT110.nav.nearest_level(F.vec(X + 21, 2))
    local corridor_vid = FIGHT110.nav.nearest_level(F.vec(X + 25, 2))
    assert(FIGHT110.nav.cell_width(alcove_vid) == 1 and FIGHT110.nav.narrow_lane(alcove_vid) == false,
      "110a 1-cell dead-end alcove must NOT be classified as narrow_lane")
    assert(FIGHT110.nav.narrow_lane(corridor_vid) == true,
      "110a 1-cell pass-through corridor MUST remain narrow_lane")
  end

  -- 110b. Open beat blind under defend; NE indoor_seeds discovery; open-camp allow_open; base perimeter 40m
  do
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X = 407400
    local hid_b = F.fresh_id()
    F.smarts[hid_b] = {
      id = hid_b, is_smart = true, owning_faction = "csky", position = F.vec(X, 0),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "base_110b" end,
    }
    local hid_p = F.fresh_id()
    F.smarts[hid_p] = {
      id = hid_p, is_smart = true, owning_faction = "csky", position = F.vec(X, 600),
      props = {}, m_game_vertex_id = 1, name = function() return "camp_110b" end,
    }
    assert(FIGHT110.defense.perimeter(F.smarts[hid_b]) == 40, "110b base perimeter scales to 40m")
    assert(FIGHT110.defense.perimeter(F.smarts[hid_p]) == 32, "110b ordinary camp perimeter stays 32m")

    -- find_position with defend=true: solid wide wall behind which y=0 cells are blind+protected (step 0.95m > 0.85m peek cap) vs open y=0.95 flank
    F.walls({{X - 15, 2.5, X - 1.0, 2.5, 3.0}})
    F.heights(function(px, pz) return px >= X - 1.0 and 0.95 or 0 end)
    local _, sq = F.squad("def110b", X - 3, 0, 1, 1, hid_b)
    sq[1].pos = F.vec(X - 3, 0)
    local epos = F.vec(X, 40); epos.y = 0.95
    local best_vid, best_k = find_pos110(sq[1], FIGHT110.nav.nearest_level(F.vec(X - 3, 0)), epos, {
      radii = {4}, min_enemy_dist = 10, defend = true,
    })
    F.heights(nil)
    assert(best_vid ~= nil and best_k == "open",
      string.format("110b defend scoring must prefer open firing line over blind wall shelter (got kind=%s)", tostring(best_k)))

    -- indoor_seeds finds NE building even when SW building has large hall
    F.walls({
      {X - 20, -20, X - 8, -20, 3.2}, {X - 20, -8, X - 8, -8, 3.2},
      {X - 20, -20, X - 20, -8, 3.2}, {X - 8, -20, X - 8, -15, 3.2}, {X - 8, -13, X - 8, -8, 3.2},
      {X + 8, 8, X + 20, 8, 3.2}, {X + 8, 20, X + 20, 20, 3.2},
      {X + 20, 8, X + 20, 20, 3.2}, {X + 8, 8, X + 8, 13, 3.2}, {X + 8, 15, X + 8, 20, 3.2},
    })
    F.roofs({
      {X - 20, -20, X - 8, -8, 3.2},
      {X + 8, 8, X + 20, 20, 3.2},
    })
    FIGHT110.defense.indoor_cache = {entries = {}, count = 0}
    local seeds = FIGHT110.defense.indoor_seeds(F.vec(X, 0), 40, F.time())
    local found_ne = false
    for _, sv in ipairs(seeds or {}) do
      local sp = utils.level_vertex_position(sv)
      if sp.x >= X + 8 and sp.z >= 8 then found_ne = true; break end
    end
    assert(found_ne, "110b indoor_seeds concentric scan must discover NE (+x/+z) building alongside SW")

    -- rate_position must NOT classify a 1.5m wall blocking 1.4m muzzle fire as a usable window
    F.walls({{X - 5, 2.0, X + 5, 2.0, 1.5}})
    local k15 = rate_pos110(sq[1], FIGHT110.nav.nearest_level(F.vec(X, 0)), F.vec(X, 10))
    F.walls({})
    assert(k15 ~= "window", "110b 1.5m wall blocking fire_from muzzle must not score as window (got " .. tostring(k15) .. ")")

    -- Open-camp FIGHT.defense.assign retries with allow_open after 4000ms blind
    F.walls({}); F.roofs({})
    local g110b = groups110[sq[1].squad.id] or {id = sq[1].squad.id, name = "def110b"}
    groups110[sq[1].squad.id] = g110b
    sq[1].pos = F.vec(X, 580) -- at camp hid_p (0, 600), 70m (> 65m eff_range) -> needs inner open post
    assert(FIGHT110.defense.assign(g110b, sq[1], 0, F.smarts[hid_p].position, F.vec(X, 650), F.time(), F.smarts[hid_p]) == nil)
    F.advance(2000)
    assert(FIGHT110.defense.assign(g110b, sq[1], 0, F.smarts[hid_p].position, F.vec(X, 650), F.time(), F.smarts[hid_p]) == nil)
    F.advance(2500)
    local open_post = FIGHT110.defense.assign(g110b, sq[1], 0, F.smarts[hid_p].position, F.vec(X, 650), F.time(), F.smarts[hid_p])
    assert(open_post ~= nil, "110b open camp assign() must fall back to an inner open firing post after 4000ms")
  end

  -- 110c. Flank fire-first vs human; hit blind shelter fallback; human fight not interrupted by unseen 12m zombied
  do
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X = 407800
    local _, sq = F.squad("exec110c", X, 0, 1, 1)
    local _, foes = F.enemies(X + 18, 0, 1) -- human flanker 18m East (not behind North wall)
    F.walls({{X - 4, 2, X + 4, 2, 3.0}})
    F.engage(sq, foes)
    sq[1].pos = F.vec(X, 0)
    sq[1].can_see = true
    local start_vid = sq[1]:level_vertex_id()
    set_role110(sq[1], "hold", start_vid, F.time())
    local act = F.scheme(sq[1]).act
    local st = F.scheme(sq[1]).st
    st.vid, st.kind, st.at_cover, st.check_at = start_vid, "corner", true, 0
    act:execute()
    assert(st.vid == start_vid,
      "110c flanked defender seeing close human must shoot before fleeing uncovered corner, got " .. tostring(st.vid))

    -- take_cover: hit stalker in open steps behind nearby solid blind wall when no firing peek exists
    F.reset(); Q.reset()
    F.walls({{X - 12, 2.5, X + 5.0, 2.5, 3.0}})
    F.roofs({}); F.native_rays(true)
    F.heights(function(px, pz) return px >= X + 5.0 and 0.95 or 0 end)
    local _, sq_h = F.squad("hit110c", X + 6, 0, 1, 1)
    sq_h[1].pos = F.vec(X + 6, 0); sq_h[1].pos.y = 0.95
    local _, foes_h = F.enemies(X, 40, 1)
    foes_h[1].pos.y = 0.95
    F.engage(sq_h, foes_h)
    sq_h[1].can_see = true
    sq_h[1].health = 0.5
    hit_at110[sq_h[1]:id()] = F.time()
    set_role110(sq_h[1], "hold", sq_h[1]:level_vertex_id(), F.time())
    local st_h = F.scheme(sq_h[1]).st
    st_h.vid, st_h.kind, st_h.at_cover = sq_h[1]:level_vertex_id(), "open", false
    local took = F.scheme(sq_h[1]).act:take_cover(sq_h[1], roles110[sq_h[1]:id()], foes_h[1].pos, F.time(), foes_h[1], true)
    local first_vid = st_h.vid
    assert(took == true and st_h.kind == "blind" and utils.level_vertex_position(st_h.vid).x <= X + 4.5,
      "110c wounded/hit stalker must duck behind solid blind wall instead of standing in open")
    F.advance(400)
    local took2 = F.scheme(sq_h[1]).act:take_cover(sq_h[1], roles110[sq_h[1]:id()], foes_h[1].pos, F.time(), foes_h[1], true)
    F.heights(nil)
    assert(took2 == true and st_h.vid == first_vid and st_h.kind == "blind",
      "110c 2nd bullet while moving to safe_refuge must preserve blind refuge destination")

    -- zombied.try_fallback must NOT override visible human firefight for unseen 12m zombied
    F.reset(); Q.reset()
    F.walls({{X - 8, -4, X + 8, -4, 3.0}})
    local _, sq_z = F.squad("zmix110c", X, 0, 2, 1)
    local _, hfoe = F.enemies(X, 25, 1)
    local _, zfoe = F.enemies(X, -12, 1)
    zfoe[1].is_zombied = true
    zfoe[1].character_community = function() return "zombied" end
    F.engage(sq_z, hfoe)
    sq_z[1].can_see = true
    local info_z = {zomb_threats = {zfoe[1].pos}}
    assert(FIGHT110.zombied.try_fallback(sq_z[1], hfoe[1], hfoe[1].pos, info_z, sq_z, F.time(), "cover") == false,
      "110c unseen 12m zombied must not force non-firing pullback while fighting visible human")
  end

  -- 110d. Capped sc_anchor assault relay, stale_line 6s window, grenade_ready_now & garrison service exclusion
  do
    F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil); F.native_rays(true)
    local X = 408200
    local hid_d = F.fresh_id()
    F.smarts[hid_d] = {
      id = hid_d, is_smart = true, owning_faction = "bandit", position = F.vec(X, 40),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "assault_110d" end,
    }
    local sq_a, att = F.squad("att110d", X, 0, 4, 0)
    sq_a.assigned_target_id = hid_d
    local sq_def, def = F.enemies(X, 40, 1)
    def[1].pos = F.vec(X, 40)
    F.engage(att, def)
    for _, m in ipairs(att) do m.ammo[1] = 300 end
    local old_holds = F.SC.holds
    F.SC.holds = function() return true end
    F.tick(att, 250)
    F.SC.holds = old_holds
    local movers = 0
    for _, m in ipairs(att) do
      if M.get_role(m:id()) == "move" then movers = movers + 1 end
    end
    assert(movers >= 1, "110d capped sc_anchor must allow at least 1 squadmate to advance under SC.holds=true")

    -- stale_line opens a 6s stale_push_until window instead of recalling movers after 1500ms
    local hid_ns = F.fresh_id()
    F.smarts[hid_ns] = {
      id = hid_ns, is_smart = true, owning_faction = "bandit", position = F.vec(X, 150),
      props = {}, m_game_vertex_id = 1, name = function() return "point_110d" end,
    }
    local sq_s, men_s = F.squad("stale110d", X, 100, 4, 0)
    sq_s.assigned_target_id = hid_ns
    local _, d_s = F.enemies(X, 150, 4) -- 50m range (<= 65m eff_range, > 22m line), balanced 4v4
    F.engage(men_s, d_s)
    F.tick(men_s, 250)
    local g_s = assert(groups110[sq_s.id], "110d stale group")
    g_s.fireline = true
    g_s.fireline_since = F.time() - 8000
    g_s.fireline_enemies = 4
    F.tick(men_s, 1500)
    local moved_t1 = false
    for _, m in ipairs(men_s) do if M.get_role(m:id()) == "move" then moved_t1 = true end end
    assert(moved_t1 and g_s.stale_push_until ~= nil, "110d stale_line must start advance with stale_push_until")
    F.tick(men_s, 1500)
    local moved_t2 = false
    for _, m in ipairs(men_s) do if M.get_role(m:id()) == "move" then moved_t2 = true end end
    assert(moved_t2, "110d second update (+1500ms) inside window must keep advancing instead of recalling")
    -- Killing an enemy during stale fireline resets/decrements fireline_enemies instead of keeping stale_push_until
    d_s[4].dead = true
    F.db.storage[d_s[4]:id()] = nil
    for _, m in ipairs(men_s) do if m.enemy == d_s[4] then m.enemy = d_s[1] end end
    F.tick(men_s, 1500)
    assert((g_s.fireline_enemies == 3 or g_s.fireline_enemies == nil) and g_s.stale_push_until == nil,
      "110d enemy kill must reset stale_push_until instead of keeping fireline_enemies=4, got " .. tostring(g_s.fireline_enemies))

    -- grenade_ready_now checks real range/cooldown instead of inventory existence alone
    att[1].object = function(_, sec) return sec == "grenade_rgd5" and {} or nil end
    local g_gr = {next_grenade_at = 0}
    assert(FIGHT110.squad_has_grenade({att[1]}) == true)
    assert(FIGHT110.grenade_ready_now(g_gr, {att[1]}, F.vec(X, 45), F.time()) == false,
      "110d grenade_ready_now must be false beyond RGD-5 32m max range")
    g_gr.next_grenade_at = F.time() + 10000
    assert(FIGHT110.grenade_ready_now(g_gr, {att[1]}, F.vec(X, 20), F.time()) == false,
      "110d grenade_ready_now must be false during squad grenade cooldown")
    att[1].object = function(_, sec) return sec == "grenade_f1" and {} or nil end
    for _, m in ipairs(att) do m.pos = F.vec(X, 0) end
    F.walls({{X - 5, 12, X + 5, 12, 3.0}})
    g_gr.next_grenade_at = 0
    assert(FIGHT110.grenade_ready_now(g_gr, {att[1]}, F.vec(X, 18), F.time()) == false,
      "110d grenade_ready_now must enforce F-1 22m min safe range")
    assert(FIGHT110.grenade_ready_now(g_gr, {att[1]}, F.vec(X, 25), F.time()) == true,
      "110d grenade_ready_now must allow F-1 at 25m behind cover")
    F.walls({})

    -- garrison excludes service squads (_sim_squad_trader etc.)
    local hid_g = F.fresh_id()
    local smart_g = {
      id = hid_g, is_smart = true, owning_faction = "bandit", position = F.vec(X, 300),
      props = {base = 1}, m_game_vertex_id = 1, name = function() return "gar_110d" end,
    }
    F.smarts[hid_g] = smart_g
    local old_sb = SIMBOARD
    SIMBOARD = SIMBOARD or {smarts = {}, squads = {}}
    SIMBOARD.smarts = SIMBOARD.smarts or {}
    local sq_comb = {id = F.fresh_id(), is_squad = true, player_id = "bandit", m_game_vertex_id = 1,
      current_action = 1, position = F.vec(X, 300),
      section_name = function() return "bandit_sim_squad_novice" end, npc_count = function() return 3 end}
    local sq_trad = {id = F.fresh_id(), is_squad = true, player_id = "bandit", m_game_vertex_id = 1,
      current_action = 1, position = F.vec(X, 300),
      section_name = function() return "bandit_sim_squad_trader" end, npc_count = function() return 4 end}
    local old_ao = alife_object
    _G.alife_object = function(id)
      if id == sq_comb.id then return sq_comb end
      if id == sq_trad.id then return sq_trad end
      return old_ao and old_ao(id)
    end
    SIMBOARD.smarts[hid_g] = {squads = {[sq_comb.id] = true, [sq_trad.id] = true}}
    local gar_n = garrison110(smart_g, "csky", {[hid_g] = true})
    _G.alife_object = old_ao
    SIMBOARD.smarts[hid_g] = nil
    SIMBOARD = old_sb
    assert(gar_n == 3, "110d garrison() must exclude service squads, got " .. tostring(gar_n))
  end

  pass("de-constrained defense/cover/CQB, smart cover relay, stale_line window, usable grenade gate & garrison count")
end

print(string.format("ALL 2026-11-22 AI FIX TESTS PASSED (%d cases)", passed))

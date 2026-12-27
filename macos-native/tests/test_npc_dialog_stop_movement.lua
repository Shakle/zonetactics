-- Standalone regression tests for NPC dialog stop-movement fix across all 9 modified scripts:
--   xr_meet.script, xr_reach_task.script, xr_danger.script, post_combat_idle.script,
--   xr_help_wounded.script, xr_corpse_detection.script, xr_gather_items.script,
--   axr_npc_vs_box.script, axr_radio_in_heli.script
--
-- Usage (from repo root):
--   luajit macos-native/tests/test_npc_dialog_stop_movement.lua < /dev/null

local MODIFIED_SCRIPTS = {
  "gamedata/scripts/xr_meet.script",
  "gamedata/scripts/xr_reach_task.script",
  "gamedata/scripts/xr_danger.script",
  "gamedata/scripts/post_combat_idle.script",
  "gamedata/scripts/xr_help_wounded.script",
  "gamedata/scripts/xr_corpse_detection.script",
  "gamedata/scripts/xr_gather_items.script",
  "gamedata/scripts/axr_npc_vs_box.script",
  "gamedata/scripts/axr_radio_in_heli.script",
}

local function make_vec(x, y, z)
  local v = { x = x or 0, y = y or 0, z = z or 0 }
  function v:distance_to_sqr(o)
    local dx = self.x - (o.x or 0)
    local dy = self.y - (o.y or 0)
    local dz = self.z - (o.z or 0)
    return dx * dx + dy * dy + dz * dz
  end
  function v:distance_to(o)
    return math.sqrt(self:distance_to_sqr(o))
  end
  function v:sub(o)
    return make_vec(self.x - (o.x or 0), self.y - (o.y or 0), self.z - (o.z or 0))
  end
  function v:add(o)
    return make_vec(self.x + (o.x or 0), self.y + (o.y or 0), self.z + (o.z or 0))
  end
  function v:set(a, b, c)
    if type(a) == "table" then
      self.x, self.y, self.z = a.x or 0, a.y or 0, a.z or 0
    else
      self.x, self.y, self.z = a or 0, b or 0, c or 0
    end
    return self
  end
  function v:magnitude()
    return math.sqrt(self.x * self.x + self.y * self.y + self.z * self.z)
  end
  function v:normalize()
    local m = self:magnitude()
    if m > 0 then self.x, self.y, self.z = self.x / m, self.y / m, self.z / m end
    return self
  end
  function v:mul(s)
    self.x, self.y, self.z = self.x * s, self.y * s, self.z * s
    return self
  end
  return v
end

local function make_base_env(extra)
  local env = setmetatable({}, { __index = _G })
  env.vector = function() return make_vec(0, 0, 0) end
  env.vector_rotate_y = function(v) return make_vec(v.x, v.y, v.z) end
  env.MAX_COUNT_ID_SIZE = 65535
  env.MAX_U32_TYPE_SIZE = 4294967295
  env.game_object = {
    enemy = 2, neutral = 1, friend = 0,
    level_path = 0, patrol_path = 1, game_path = 2,
    stand = 0, crouch = 1,
    talk = 0,
  }
  env.move = {
    line = 0, stand = 0, walk = 1, run = 2, crouch = 0, standing = 1,
  }
  env.look = { path_dir = 0, cur_dir = 1, direction = 2, object = 3, point = 4 }
  env.anim = { free = 0, danger = 1 }
  env.clsid = { script_stalker = 1, actor = 2, script_phys = 3, inventory_box = 4 }
  env.stalker_ids = {
    property_alive = 1, property_enemy = 2, property_danger = 3, property_anomaly = 4,
    property_items = 5, property_smart_terrain_task = 6,
    action_danger_planner = 50, action_combat_planner = 51, action_alife_planner = 52,
    action_smart_terrain_task = 53,
  }
  env.xr_actions_id = {
    alife = 52, state_mgr = 20, animpoint_action = 100, stohe_meet_base = 200,
    corpse_exist = 210, wounded_exist = 220,
  }
  env.xr_evaluators_id = {
    sidor_wounded_base = 30, wounded_exist = 31, abuse_base = 32,
    state_mgr = 20, stohe_meet_base = 200, corpse_exist = 210,
  }
  env.danger_object = {
    bullet_ricochet = 0, attack_sound = 1, entity_attacked = 2, entity_death = 3,
    entity_corpse = 4, attacked = 5, grenade = 6, enemy_sound = 7,
    hit = 8, sound = 9, visual = 10,
  }
  env.property_evaluator = setmetatable({}, { __call = function() return {} end })
  env.action_base = {
    __init = function() end,
    initialize = function() end,
    execute = function() end,
    finalize = function() end,
  }
  env.class = function(name)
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
  end
  env.super = function() end
  env.printf = function() end
  env.empty_table = function(t) for k in pairs(t) do t[k] = nil end end
  env.g_tonumber = tonumber
  env.RegisterScriptCallback = function() end
  env.UnregisterScriptCallback = function() end
  env.SendScriptCallback = function() end
  env.get_object_story_id = function() return nil end
  env.get_object_squad = function() return nil end
  env.character_community = function(o) return o and o._comm or "stalker" end
  env.IsStalker = function(o) return o ~= nil and o._is_stalker ~= false end
  env.IsMonster = function(o) return o ~= nil and o._is_monster == true end
  env.IsWounded = function(o) return o ~= nil and o._wounded == true end
  env.is_service_or_explorer = function() return false end
  env.schemes = {}
  env._G = env
  env.world_property = function(id, val) return { id = id, val = val } end
  env.db = { storage = {}, used_level_vertex_ids = {}, actor = nil }
  env.utils = {
    valid_vertex = function(vid) return vid ~= nil and vid < 4294967295 end,
    send_to_nearest_accessible_vertex = function(_, vid) return vid end,
    debug = function() end,
  }
  env.alun_utils = {
    get_current_action_id = function() return 0 end,
    valid_vertex = function(_, vid) return vid ~= nil and vid < 4294967295 end,
    try_go_backward = function() return 555 end,
    squad_in_los = function() return true end,
    debug_write = function() end,
    collect_sections = function() return {} end,
    collect_section = function() return {} end,
    read_from_ini = function(_, _, _, _, default) return default end,
    parse_condlist = function(s) return { s } end,
  }
  env.xr_logic = {
    pick_section_from_condlist = function(_, _, cl)
      if type(cl) == "table" then return cl[1] end
      return cl
    end,
    parse_condlist = function(_, _, _, s) return { s } end,
  }
  env.xr_wounded = {
    is_wounded = function(o) return o ~= nil and o._wounded == true end,
    restore_help_dialog = function() end,
    is_heavy_wounded_by_id = function() return false end,
  }
  env.xr_sound = { set_sound_play = function() end }
  env.xr_conditions = { surge_started = function() return false end }
  env.xr_combat_ignore = { is_service_npc = function() return false end }
  env.xr_corpse_detection = { evaid = 210, is_under_corpse_detection = function() return false end }
  env.xr_help_wounded = { is_under_help_wounded = function() return false end }
  env.xr_danger = { has_danger = function() return false end }
  env.xr_gather_items = { evaid = 90005 }
  env.state_mgr = {
    get_state = function(o) return o._state or "idle" end,
    set_state = function(o, s, _, _, extr)
      o._set_states = o._set_states or {}
      o._set_states[#o._set_states + 1] = { state = s, extra = extr }
      o._state = s
    end,
    is_npc_in_combat = function() return false end,
  }
  env.level = {
    object_by_id = function() return nil end,
    vertex_id = function() return 10 end,
    vertex_position = function() return make_vec(0, 0, 0) end,
    patrol_path_exists = function() return false end,
    get_time_hours = function() return 12 end,
  }
  env.device = function() return { cam_pos = make_vec(0, 0, 0), cam_dir = make_vec(0, 0, 1), precache_frame = 0 } end
  env.yaw_degree = function() return 0 end
  env.alife = function() return { object = function() return nil end } end
  env.alife_object = function() return nil end
  env.game_relations = { is_factions_enemies = function(a, b) return a ~= b end }
  env.get_console = function()
    return {
      get_integer = function() return 200 end,
      get_bool = function() return false end,
      get_float = function() return 0 end,
    }
  end
  env.ini_file = function()
    return {
      section_exist = function() return false end,
      line_exist = function() return false end,
      r_bool_ex = function(_, _, _, d) return d end,
      r_float_ex = function(_, _, _, d) return d end,
      r_string_ex = function(_, _, _, d) return d end,
    }
  end
  env.ini_sys = env.ini_file()
  if extra then
    for k, v in pairs(extra) do env[k] = v end
  end
  return env
end

local function load_into(path, env)
  local chunk, err = loadfile(path)
  assert(chunk, "failed to load " .. path .. ": " .. tostring(err))
  setfenv(chunk, env)
  chunk()
  return env
end

local function make_action_mock()
  local preconds = {}
  return {
    preconds = preconds,
    add_precondition = function(_, wp) preconds[#preconds + 1] = wp end,
    add_effect = function() end,
  }
end

local function has_precond(action, id, val)
  for _, wp in ipairs(action.preconds) do
    if wp.id == id and wp.val == val then return true end
  end
  return false
end

local function make_npc(id, opts)
  opts = opts or {}
  local calls = {
    move_types = {}, desired_pos = 0, desired_dir = 0,
    inactualize = 0, dest_vids = {}, sights = {},
  }
  local npc = {
    _id = id,
    _alive = opts.alive ~= false,
    _talking = opts.talking == true,
    _wounded = opts.wounded == true,
    _pos = opts.pos or make_vec(0, 0, 0),
    _vid = opts.vid or 100,
    _accessible = opts.accessible ~= false,
    _enemy = opts.enemy,
    _danger = opts.danger,
    _in_smart_cover = opts.in_smart_cover == true,
    _comm = opts.comm or "stalker",
    _state = opts.state or "idle",
    _calls = calls,
    _is_stalker = true,
  }
  function npc:id() return self._id end
  function npc:name() return opts.name or ("npc_" .. self._id) end
  function npc:section() return opts.section or "sim_default_stalker_0" end
  function npc:alive() return self._alive end
  function npc:is_talking() return self._talking end
  function npc:position() return self._pos end
  function npc:level_vertex_id() return self._vid end
  function npc:game_vertex_id() return 1 end
  function npc:accessible(v) return self._accessible and v ~= nil and v < 4294967295 end
  function npc:best_enemy() return self._enemy end
  function npc:best_danger() return self._danger end
  function npc:best_danger_snapshot() return nil end
  function npc:death_time() return opts.death_time or 0 end
  function npc:in_smart_cover() return self._in_smart_cover end
  function npc:see() return opts.see ~= false end
  function npc:has_info(info) return opts.infos and opts.infos[info] or false end
  function npc:relation() return opts.relation or 1 end
  function npc:character_community() return self._comm end
  function npc:set_desired_position(p)
    calls.desired_pos = calls.desired_pos + 1
    calls.last_desired_pos = p
  end
  function npc:set_desired_direction(d)
    calls.desired_dir = calls.desired_dir + 1
    calls.last_desired_dir = d
  end
  function npc:set_movement_type(mt)
    calls.move_types[#calls.move_types + 1] = mt
    calls.last_move_type = mt
  end
  function npc:inactualize_patrol_path()
    calls.inactualize = calls.inactualize + 1
  end
  function npc:set_dest_level_vertex_id(v)
    calls.dest_vids[#calls.dest_vids + 1] = v
    calls.last_dest_vid = v
  end
  function npc:set_sight(...)
    calls.sights[#calls.sights + 1] = { ... }
  end
  function npc:is_there_items_to_pickup() return false end
  function npc:get_visual_name() return "stalker" end
  function npc:motivation_action_manager() return opts.manager end
  function npc:is_talk_enabled() return true end
  function npc:enable_talk() end
  function npc:disable_talk()
    calls.disable_talk = (calls.disable_talk or 0) + 1
  end
  function npc:stop_talk()
    calls.stop_talk = (calls.stop_talk or 0) + 1
    self._talking = false
  end
  function npc:allow_break_talk_dialog() end
  function npc:set_start_dialog() end
  function npc:restore_default_start_dialog() end
  function npc:disable_trade() end
  function npc:enable_trade() end
  function npc:set_tip_text() end
  function npc:set_tip_text_default() end
  function npc:set_nonscript_usable() end
  function npc:bone_position() return self._pos end
  function npc:path_type() return env_path_type or 0 end
  function npc:set_path_type() end
  function npc:set_detail_path_type() end
  function npc:movement_type() return self._calls.last_move_type or 1 end
  return npc
end

local passed = 0
local function case(name, fn)
  fn()
  passed = passed + 1
  print("PASS " .. name)
end

-- =========================================================================
-- 1. Compile / syntax / OpenXRay +2 local-wrap checks on all 9 scripts
-- =========================================================================
case("1_syntax_and_openxray_wrap_all_9_scripts", function()
  for _, path in ipairs(MODIFIED_SCRIPTS) do
    local f, err = loadfile(path)
    assert(f, "luacheck failed for " .. path .. ": " .. tostring(err))
    local fh = assert(io.open(path, "rb"))
    local src = fh:read("*a")
    fh:close()
    local wrapped, werr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend", "@" .. path)
    assert(wrapped, "+2 local wrap failed for " .. path .. ": " .. tostring(werr))
  end
end)

-- =========================================================================
-- 2. xr_meet: instant false->true->false talking, close_distance=0, no 1.2m hysteresis
-- =========================================================================
case("2_xr_meet_instant_talk_transition_and_no_zero_hysteresis", function()
  local tg = 1000
  local env = make_base_env({ time_global = function() return tg end })
  local actor = make_npc(0, { name = "actor", pos = make_vec(1.0, 0, 0) })
  env.db.actor = actor
  load_into("gamedata/scripts/xr_meet.script", env)

  local npc = make_npc(10, { pos = make_vec(0, 0, 0), talking = false })
  local st = {
    meet_set = true,
    use = { "true" },
    close_distance = { "0" },
    far_distance = { "0" },
    close_snd_distance = { "0" },
    far_snd_distance = { "0" },
    reset_distance = 30,
    allow_break = { "true" },
    use_text = { "nil" },
    trade_enable = { "true" },
    meet_dialog = { "nil" },
    snd_on_use = { "nil" },
    close_anim = { "nil" },
    far_anim = { "nil" },
    close_victim = { "nil" },
    far_victim = { "nil" },
    close_snd_hello = { "nil" },
    close_snd_bye = { "nil" },
    meet_on_talking = { "true" },
  }
  env.db.storage[10] = { meet = st }
  local mm = env.Cmeet_manager(npc, st)
  st.meet_manager = mm

  -- Prime __stimer throttle
  mm:update()
  assert(mm.current_distance == nil, "before talking with close_distance=0, current_distance must be nil")

  -- Start talking within the 500ms throttle window: must switch to "close" immediately
  tg = 1050
  npc._talking = true
  mm:update()
  assert(mm.current_distance == "close", "starting talk must bypass 500ms __stimer and become close immediately")

  -- Repeated Dialog -> Trade -> Dialog ticks keep NPC in "close"
  tg = 1100; mm:update()
  assert(mm.current_distance == "close", "must stay close during trade")
  tg = 1200; mm:update()
  assert(mm.current_distance == "close", "must stay close on return from trade to dialog")

  -- Brief flicker true -> false -> true recovers immediately without 500ms lag
  tg = 1220; npc._talking = false; mm:update()
  assert(mm.current_distance == nil,
    "ending talk with close_distance=0 must bypass 500ms __stimer and drop 1.2m hysteresis immediately")
  tg = 1230; npc._talking = true; mm:update()
  assert(mm.current_distance == "close", "flickering back to talking must immediately return to close")

  -- Close dialog for real: actor at 1.0m (<1.2m) must NOT linger in "close" when close_distance=0
  tg = 1250; npc._talking = false; mm:update()
  assert(mm.current_distance == nil, "must not linger in close due to 1.2m hysteresis when close_distance=0")
end)

-- =========================================================================
-- 3. xr_meet: meet_on_talking condlist parsing (table bug fix) + walking barman
-- =========================================================================
case("3_xr_meet_meet_on_talking_condlist_false_vs_true", function()
  local tg = 2000
  local env = make_base_env({ time_global = function() return tg end })
  env.db.actor = make_npc(0, { pos = make_vec(5, 0, 0) })
  load_into("gamedata/scripts/xr_meet.script", env)

  -- Stationary NPC (fold_arms / prisoner) with meet_on_talking={"false"} keeps current_distance nil
  local npc_stat = make_npc(11, { pos = make_vec(0, 0, 0), talking = true, state = "fold_arms" })
  local st_stat = {
    meet_set = true,
    close_distance = { "0" }, far_distance = { "0" },
    close_snd_distance = { "0" }, far_snd_distance = { "0" },
    reset_distance = 30, allow_break = { "true" }, use_text = { "nil" },
    trade_enable = { "true" }, meet_dialog = { "nil" }, snd_on_use = { "nil" },
    close_anim = { "nil" }, far_anim = { "nil" },
    close_victim = { "nil" }, far_victim = { "nil" },
    close_snd_hello = { "nil" }, close_snd_bye = { "nil" },
    meet_on_talking = { "false" },
  }
  local mm_stat = env.Cmeet_manager(npc_stat, st_stat)
  mm_stat:set_start_distance()
  assert(mm_stat.current_distance == nil, "stationary meet_on_talking={\"false\"} must not trigger close on set_start_distance")
  tg = 2600
  mm_stat:update()
  assert(mm_stat.current_distance == nil, "stationary meet_on_talking={\"false\"} must not trigger close on update")

  -- Walking NPC (e.g. bar_barman walking between zones) with meet_on_talking={"false"} still holds "close"
  local npc_walk = make_npc(13, { pos = make_vec(0, 0, 0), talking = true, state = "walk" })
  local mm_walk = env.Cmeet_manager(npc_walk, st_stat)
  mm_walk:update()
  assert(mm_walk.current_distance == "close", "walking NPC with meet_on_talking={\"false\"} must still hold close")

  local npc_true = make_npc(12, { pos = make_vec(0, 0, 0), talking = true })
  local st_true = {
    meet_set = true,
    close_distance = { "0" }, far_distance = { "0" },
    close_snd_distance = { "0" }, far_snd_distance = { "0" },
    reset_distance = 30, allow_break = { "true" }, use_text = { "nil" },
    trade_enable = { "true" }, meet_dialog = { "nil" }, snd_on_use = { "nil" },
    close_anim = { "nil" }, far_anim = { "nil" },
    close_victim = { "nil" }, far_victim = { "nil" },
    close_snd_hello = { "nil" }, close_snd_bye = { "nil" },
    meet_on_talking = { "true" },
  }
  local mm_true = env.Cmeet_manager(npc_true, st_true)
  mm_true:update()
  assert(mm_true.current_distance == "close", "meet_on_talking={\"true\"} must trigger close")
end)

-- =========================================================================
-- 4. xr_meet: action_meet_wait hard-stop, already-"idle", gtfo, commander_threat, finalize
-- =========================================================================
case("4_xr_meet_action_hard_stop_gtfo_commander_threat_and_vertex_guards", function()
  local tg = 3000
  local env = make_base_env({ time_global = function() return tg end })
  local actor = make_npc(0, { pos = make_vec(1, 0, 0) })
  env.db.actor = actor
  load_into("gamedata/scripts/xr_meet.script", env)

  local npc = make_npc(20, { talking = true, state = "idle", vid = 777, accessible = true })
  local st = {
    meet_set = true,
    close_anim = { "nil" }, far_anim = { "nil" },
    close_victim = { "nil" }, far_victim = { "nil" },
    close_snd_hello = { "nil" }, close_snd_bye = { "nil" },
    close_distance = { "0" }, far_distance = { "0" },
    close_snd_distance = { "0" }, far_snd_distance = { "0" },
    reset_distance = 30, allow_break = { "true" }, use_text = { "nil" },
    trade_enable = { "true" }, meet_dialog = { "nil" }, snd_on_use = { "nil" },
    meet_on_talking = { "true" },
    gtfo = true, vertex_id = 888, stage = 1,
  }
  env.db.storage[20] = { meet = st, active_scheme = "walker", state_mgr = { look_object = nil } }
  env.db.used_level_vertex_ids[888] = true
  st.meet_manager = env.Cmeet_manager(npc, st)
  st.meet_manager.current_distance = "close"

  local act = env.action_meet_wait("npc_20", "action_process_meet", st, env.ini_file())
  act.object = npc
  act:initialize()
  assert(npc._calls.last_move_type == env.move.stand, "initialize must set move.stand while talking")
  assert(npc._calls.inactualize == 1, "initialize must call inactualize_patrol_path")
  assert(npc._calls.desired_pos >= 1 and npc._calls.desired_dir >= 1, "initialize must clear desired pos/dir")
  assert(npc._calls.last_dest_vid == 777, "initialize must lock accessible current level vertex")
  assert(#npc._calls.sights >= 1 and npc._calls.sights[1][1] == actor,
    "even when state_mgr state is already idle, initialize must face actor via set_sight")
  assert(npc._set_states and #npc._set_states >= 1 and npc._set_states[1].state == "idle" and
    npc._set_states[1].extra and npc._set_states[1].extra.look_object == actor,
    "enforce_talk_idle_and_look must sync look_object into state_mgr even when cur == idle")

  -- gtfo cleared and vertex released when talking
  act:execute()
  assert(st.gtfo == nil and st.vertex_id == nil and st.stage == 0, "execute must clear gtfo/vertex_id/stage")
  assert(env.db.used_level_vertex_ids[888] == nil, "execute must release gtfo vertex reservation")
  assert(npc._calls.last_move_type == env.move.stand, "execute must keep move.stand with close_anim=nil")

  -- commander_threat cleared, never rushes
  st.commander_threat = true
  st.vertex_id = 889
  st.stage = 1
  env.db.used_level_vertex_ids[889] = true
  npc._set_states = {}
  act:execute()
  assert(st.commander_threat == nil and st.vertex_id == nil and st.stage == 0,
    "execute must clear commander_threat while talking")
  assert(env.db.used_level_vertex_ids[889] == nil, "execute must release commander_threat vertex")
  for _, entry in ipairs(npc._set_states) do
    assert(entry.state ~= "rush", "NPC must never rush during talk")
  end

  -- Inaccessible & invalid vid must NOT call set_dest_level_vertex_id
  local npc_inacc = make_npc(21, { talking = true, vid = 999, accessible = false })
  env.db.storage[21] = { meet = st, active_scheme = "walker" }
  local act_inacc = env.action_meet_wait("npc_21", "action_process_meet", { meet_set = false }, env.ini_file())
  act_inacc.object = npc_inacc
  act_inacc:initialize()
  assert(npc_inacc._calls.last_dest_vid == nil, "inaccessible vid must not call set_dest_level_vertex_id")

  local npc_inv = make_npc(22, { talking = true, vid = 4294967295, accessible = true })
  env.db.storage[22] = { meet = st, active_scheme = "walker" }
  local act_inv = env.action_meet_wait("npc_22", "action_process_meet", { meet_set = false }, env.ini_file())
  act_inv.object = npc_inv
  act_inv:initialize()
  assert(npc_inv._calls.last_dest_vid == nil, "invalid vid must not call set_dest_level_vertex_id")

  -- finalize cleanup
  st.commander_threat = true
  st.vertex_id = 890
  env.db.used_level_vertex_ids[890] = true
  act:finalize()
  assert(st.commander_threat == nil and st._preserve_posture == nil and st._talk_stop_applied == nil)
  assert(st.vertex_id == nil and env.db.used_level_vertex_ids[890] == nil, "finalize must release vertex")
end)

-- =========================================================================
-- 5. xr_meet: meet_set ~= true talking hold & threats/surge/march gates
-- =========================================================================
case("5_xr_meet_meet_set_false_surge_cover_service_and_march_gates", function()
  local tg = 4000
  local surge_on = false
  local in_cover = false
  local is_svc = false
  local combat_role = false
  local env = make_base_env({
    time_global = function() return tg end,
    xr_conditions = { surge_started = function() return surge_on end },
    xr_combat_ignore = { is_service_npc = function() return is_svc end },
    surge_manager = {
      SurgeManager = { pos_in_cover = function() return in_cover end },
    },
    gw_squad_combat = {
      assault_march_active = function() return combat_role == "assault" end,
      transit_march_active = function() return combat_role == "transit" end,
      combat_active = function() return combat_role == "combat" end,
      player_order_active = function() return combat_role == "order" end,
    },
  })
  env.db.actor = make_npc(0, { pos = make_vec(1, 0, 0) })
  load_into("gamedata/scripts/xr_meet.script", env)

  -- meet_set ~= true: false when not talking, true when talking (no crash on nil meet_manager)
  local npc = make_npc(30, { talking = false })
  local st_unset = { meet_set = false }
  env.db.storage[30] = { meet = st_unset }
  local ev_unset = env.evaluator_contact("meet_contact", st_unset)
  ev_unset.object = npc
  assert(ev_unset:evaluate() == false, "meet_set=false must return false when not talking")
  npc._talking = true
  assert(ev_unset:evaluate() == true, "meet_set=false must return true when talking without crashing")

  -- Threats override talk even when meet_set ~= true
  npc._enemy = { id = function() return 99 end }
  assert(ev_unset:evaluate() == false, "best_enemy must override talk")
  npc._enemy = nil
  npc._wounded = true
  assert(ev_unset:evaluate() == false, "wounded must override talk")
  npc._wounded = false

  -- Surge outside cover breaks talk AND calls stop_talk(); inside cover and service NPC stay talkable
  surge_on = true; in_cover = false; is_svc = false
  npc._talking = true; npc._calls.stop_talk = 0; npc._calls.disable_talk = 0
  assert(ev_unset:evaluate() == false, "surge outside cover must override talk")
  assert(npc._calls.stop_talk == 1 and npc._calls.disable_talk == 0,
    "meet_set=false surge outside cover must call stop_talk() without permanently calling disable_talk()")
  in_cover = true; npc._talking = true
  assert(ev_unset:evaluate() == true, "NPC inside surge cover must remain talkable")
  in_cover = false; is_svc = true
  assert(ev_unset:evaluate() == true, "service NPC must remain talkable during surge")
  surge_on = false; is_svc = false

  -- Full meet_set=true checks: surge clears gtfo/dtimer/commander_threat; gw_squad_combat yields when not talking
  local st_full = {
    meet_set = true,
    use = { "true" },
    close_distance = { "0" }, far_distance = { "0" },
    close_snd_distance = { "0" }, far_snd_distance = { "0" },
    reset_distance = 30, allow_break = { "true" }, use_text = { "nil" },
    trade_enable = { "true" }, meet_dialog = { "nil" }, snd_on_use = { "nil" },
    close_anim = { "nil" }, far_anim = { "nil" },
    close_victim = { "nil" }, far_victim = { "nil" },
    close_snd_hello = { "nil" }, close_snd_bye = { "nil" },
    meet_on_talking = { "true" },
    gtfo = true, dtimer = 9999, commander_threat = true,
  }
  st_full.meet_manager = env.Cmeet_manager(npc, st_full)
  env.db.storage[30].meet = st_full
  local ev_full = env.evaluator_contact("meet_contact", st_full)
  ev_full.object = npc

  surge_on = true; in_cover = false; npc._talking = true
  npc._calls.stop_talk = 0; npc._calls.disable_talk = 0
  assert(ev_full:evaluate() == false, "meet_set=true surge outside cover must return false")
  assert(npc._calls.stop_talk == 1 and npc._calls.disable_talk == 1,
    "meet_set=true surge outside cover must call disable_talk() and stop_talk()")
  assert(st_full.gtfo == nil and st_full.dtimer == nil and st_full.commander_threat == nil,
    "surge outside cover must clear gtfo/dtimer/commander_threat")
  surge_on = false

  -- configure_actions adds gw_squad_combat.evaid == false when squad_combat scheme is loaded
  env.schemes["squad_combat"] = true
  env.gw_squad_combat.evaid = 7777
  local meet_act_mock = make_action_mock()
  local mgr_mock = { action = function() return make_action_mock() end }
  local npc_cfg = make_npc(31, { manager = mgr_mock })
  env.configure_actions(npc_cfg, env.ini_file(), "meet", "meet", 0, { action = meet_act_mock })
  assert(has_precond(meet_act_mock, 7777, false),
    "xr_meet.configure_actions must add gw_squad_combat.evaid == false precondition")

  for _, role in ipairs({ "assault", "transit", "combat", "order" }) do
    combat_role = role
    npc._talking = false
    st_full.gtfo = true; st_full.dtimer = 5555
    assert(ev_full:evaluate() == false, role .. " must return false when not talking")
    assert(st_full.gtfo == nil and st_full.dtimer == nil, role .. " must clear gtfo/dtimer")
  end
  combat_role = false
end)

-- =========================================================================
-- 6. xr_meet: stationary posture preservation vs walking/marching NPCs
-- =========================================================================
case("6_xr_meet_stationary_posture_preservation_vs_walking", function()
  local cur_act = 0
  local env = make_base_env({
    time_global = function() return 5000 end,
    alun_utils = {
      get_current_action_id = function() return cur_act end,
      valid_vertex = function() return true end,
    },
  })
  env.db.actor = make_npc(0, { pos = make_vec(1, 0, 0) })
  load_into("gamedata/scripts/xr_meet.script", env)

  local function test_posture(label, setup_fn, should_preserve)
    cur_act = 0
    local npc = make_npc(40, { talking = true, vid = 400 })
    local db_entry = { meet = { meet_set = false } }
    env.db.storage[40] = db_entry
    setup_fn(npc, db_entry)
    local act = env.action_meet_wait("npc_40", "meet", db_entry.meet, env.ini_file())
    act.object = npc
    act:initialize()
    assert(db_entry.meet._preserve_posture == should_preserve,
      label .. ": expected _preserve_posture=" .. tostring(should_preserve) ..
      ", got " .. tostring(db_entry.meet._preserve_posture))
    if should_preserve then
      assert(npc._calls.inactualize == 0, label .. ": preserved posture must not call inactualize_patrol_path")
      assert(npc._calls.last_dest_vid == nil, label .. ": preserved posture must not call set_dest_level_vertex_id")
      assert(npc._calls.last_move_type == env.move.stand, label .. ": preserved posture still sets move.stand")
    else
      assert(npc._calls.inactualize == 1, label .. ": moving scheme must call inactualize_patrol_path")
      assert(npc._calls.last_move_type == env.move.stand, label .. ": moving scheme must set move.stand")
    end
  end

  env.state_lib = {
    states = {
      custom_ap_stand = { movement = env.move.stand, animation = "guard_0" },
      walk = { movement = env.move.walk },
      patrol = { movement = env.move.walk },
      animpoint_reach = { movement = env.move.walk },
    },
  }
  test_posture("animpoint_action+1", function(n) n._state = "custom_standing"; cur_act = env.xr_actions_id.animpoint_action + 1 end, true)
  test_posture("fold_arms", function(n) n._state = "fold_arms" end, true)
  test_posture("jup_b41_novikov_stand", function(n) n._state = "jup_b41_novikov_stand" end, true)
  test_posture("animpoint_custom_stand", function(n, s) s.active_scheme = "animpoint"; n._state = "custom_ap_stand" end, true)
  test_posture("in_smart_cover", function(n) n._in_smart_cover = true end, true)
  test_posture("animstate_sleep", function(_, s) s.state_mgr = { animstate = { states = { current_state = "sleep" } } } end, true)
  test_posture("prisoner_state", function(n) n._state = "prisoner" end, true)
  test_posture("sit_state", function(n) n._state = "sit_ass" end, true)
  test_posture("wounded", function(n) n._wounded = true end, true)

  -- False-positive traps from #20 must all be false (hard-stopped!)
  test_posture("sleeper_walking_to_bed", function(n, s) s.active_scheme = "sleeper"; n._state = "walk" end, false)
  test_posture("smartcover_walking_to_cover", function(n, s) s.active_scheme = "smartcover"; n._in_smart_cover = false; n._state = "walk" end, false)
  test_posture("stale_sleep_animpoint_desc", function(n, s) s.active_scheme = "walker"; s.animpoint = { description = "animpoint_sleep_01" }; n._state = "walk" end, false)
  test_posture("animpoint_reach", function(n, s) s.active_scheme = "animpoint"; n._state = "animpoint_reach" end, false)
  test_posture("reach_animpoint+2", function() cur_act = env.xr_actions_id.animpoint_action + 2 end, false)
  test_posture("walker", function(n, s) s.active_scheme = "walker"; n._state = "patrol" end, false)
  test_posture("patrol", function(n, s) s.active_scheme = "patrol"; n._state = "patrol" end, false)
  test_posture("reach_task", function(n, s) s.active_scheme = "reach_task"; n._state = "walk" end, false)
  test_posture("idle", function(n, s) s.active_scheme = "walker"; n._state = "idle" end, false)
end)

-- =========================================================================
-- 7. xr_reach_task: soldier_execute talking stop & resume
-- =========================================================================
case("7_xr_reach_task_soldier_execute_stops_while_talking", function()
  local surge_on = false
  local in_cover = false
  local commander = make_npc(49, { pos = make_vec(10, 0, 0), vid = 500 })
  local smart_target = {
    id = 100, position = make_vec(50, 0, 0), m_level_vertex_id = 600, m_game_vertex_id = 1,
    clsid = function() return 999 end,
    name = function() return "smart_100" end,
    disabled = false,
  }
  local env = make_base_env({
    time_global = function() return 6000 end,
    squad_npc_order = {},
    xr_conditions = { surge_started = function() return surge_on end },
    surge_manager = { SurgeManager = { pos_in_cover = function() return in_cover end } },
    level = {
      object_by_id = function(id) return id == 49 and commander or nil end,
      vertex_id = function() return 500 end,
      vertex_position = function() return make_vec(10, 0, 0) end,
      patrol_path_exists = function() return false end,
      get_time_hours = function() return 12 end,
    },
    alife_object = function(id) return id == 100 and smart_target or nil end,
    get_object_squad = function() return { id = 1, assigned_target_id = 100, commander_id = function() return 49 end } end,
  })
  load_into("gamedata/scripts/xr_reach_task.script", env)

  local npc = make_npc(50, { talking = true, pos = make_vec(0, 0, 0), vid = 100 })
  local st = {
    _yield_since = 100,
    _lag_slow = true,
    march_slot_vid = 333,
    _catchup_run = true,
  }
  local act = env.action_reach_task_location("npc_50", "reach", st)
  act.object = npc
  act.st = st
  local squad = {
    id = 1, assigned_target_id = 100,
    commander_id = function() return 49 end,
    squad_members = function() return function() return nil end end,
    scripted_target = "smart_100",
  }
  act:soldier_execute(squad)
  assert(npc._calls.last_move_type == env.move.stand, "soldier_execute must set move.stand while talking")
  assert(npc._calls.desired_pos == 1, "soldier_execute must clear desired_position while talking")
  assert(st._yield_since == nil and st._lag_slow == false and st.march_slot_vid == nil and st._catchup_run == nil,
    "soldier_execute must clear catchup/yield/slot/lag state while talking")

  -- Talking hold MUST run before fake_target when assigned_target_id == nil
  local fake_called = false
  local orig_fake = act.fake_target
  act.fake_target = function() fake_called = true end
  act:soldier_execute({ id = 2, assigned_target_id = nil })
  assert(not fake_called, "soldier_execute must hold for talk before calling fake_target")

  -- Surge outside cover MUST bypass talking hold so NPC flees to shelter
  surge_on = true; in_cover = false
  act:soldier_execute({ id = 2, assigned_target_id = nil })
  assert(fake_called, "soldier_execute must bypass talking hold when exposed outside surge cover")
  act.fake_target = orig_fake

  -- Mock NPC missing is_talking must not crash
  local npc_no_talk = make_npc(51, { pos = make_vec(0, 0, 0), vid = 100 })
  npc_no_talk.is_talking = nil
  act.object = npc_no_talk
  surge_on = false; fake_called = false
  act.fake_target = function() fake_called = true end
  act:soldier_execute({ id = 2, assigned_target_id = nil })
  assert(fake_called, "soldier_execute must handle mock NPC without is_talking method")
end)

-- =========================================================================
-- 8. xr_danger: corpse danger suppressed (fresh + latched + TTL), real threats preserved
-- =========================================================================
case("8_xr_danger_corpse_suppressed_real_threats_override", function()
  local tg = 10000
  local env = make_base_env({
    time_global = function() return tg end,
    db = { storage = { [60] = {} }, used_level_vertex_ids = {}, actor = make_npc(0) },
    xr_combat_ignore = {
      is_service_npc = function() return false end,
      is_enemy = function() return true end,
      npc_in_safe_zone = function() return false end,
    },
    alun_utils = {
      get_current_action_id = function() return 0 end,
      valid_vertex = function() return true end,
      debug_write = function() end,
      collect_section = function(_, sec)
        if sec == "danger_inertion" then
          return {
            grenade = "15000", entity_corpse = "120000", entity_attacked = "10000",
            attacked = "10000", bullet_ricochet = "10000", enemy_sound = "10000",
            attack_sound = "10000", entity_death = "10000", hit = "10000",
            sound = "10000", visual = "10000",
          }
        elseif sec == "danger_object" then
          return {
            grenade = "2500", entity_corpse = "2500", entity_attacked = "2500",
            attacked = "2500", bullet_ricochet = "2500", enemy_sound = "2500",
            attack_sound = "2500", entity_death = "2500", hit = "2500",
            sound = "2500", visual = "2500",
          }
        end
        return {}
      end,
      read_from_ini = function(_, _, _, _, d) return d end,
    },
    xr_corpse_detection = { evaid = 210, is_under_corpse_detection = function() return false end },
    character_community = function() return "stalker" end,
    npc_perf_danger_eval_ttl_ms = 200,
    npc_perf_script_danger_eval_ttl_ms = 200,
  })
  env.ini_file = function()
    return {
      section_exist = function() return true end,
      line_exist = function() return true end,
      r_bool_ex = function(_, _, k, d) return k == "ignore_corpse" and false or d end,
      r_float_ex = function(_, _, k, d)
        if k == "ignore_distance_sqr" then return 2500 end
        if k == "inertion" then return 120000 end
        return d
      end,
      r_string_ex = function(_, _, _, d) return d end,
    }
  end
  env.ini_sys = env.ini_file()
  load_into("gamedata/scripts/xr_danger.script", env)

  local corpse_obj = make_npc(61, { alive = false, comm = "stalker", pos = make_vec(1, 0, 0), death_time = tg - 500 })
  local killer_obj = make_npc(62, { alive = true, comm = "bandit", pos = make_vec(3, 0, 0) })
  local function mk_danger(dtype, obj, dep, dtime)
    return {
      type = function() return dtype end,
      object = function() return obj end,
      dependent_object = function() return dep end,
      position = function() return obj:position() end,
      time = function() return dtime end,
      death_time = function() return dtime end,
      perceive_time = function() return dtime end,
    }
  end

  local st = {
    danger_time = tg - 500,
    inertion = 120000,
    type = env.danger_object.entity_corpse,
    last_danger_type = env.danger_object.entity_corpse,
    last_danger_object_id = 61,
    last_eval_time = tg - 50,
    last_eval_result = true,
    __danger_eval_ttl = { result = true, expire = tg + 200, talking = false },
    __script_danger_eval_ttl = { result = true, expire = tg + 200, talking = false },
  }
  local npc = make_npc(60, { talking = true, pos = make_vec(0, 0, 0), relation = 2 })
  npc._danger = mk_danger(env.danger_object.entity_corpse, corpse_obj, killer_obj, tg - 500)

  local ev_d = env.evaluator_danger("danger", st)
  ev_d.object = npc
  assert(ev_d:evaluate() == false, "latched + cached entity_corpse must evaluate false while talking")
  assert(st.type == nil and st.danger_time == nil and st.inertion == nil,
    "talking must clear latched entity_corpse inertion")

  local ev_sd = env.evaluator_check_danger("check_danger", st)
  ev_sd.object = npc
  assert(ev_sd:evaluate() == false, "script entity_corpse danger must evaluate false while talking")
  assert(st.last_script_eval_talking == true, "script danger cache must record talking=true")

  -- Stopping talk inside the 150ms script reuse window must invalidate cached false
  npc._talking = false
  st.__danger_snapshot = nil
  st.__danger_eval_ttl = nil
  st.__script_danger_eval_ttl = nil
  tg = tg + 10
  local _ = ev_sd:evaluate()
  assert(st.last_script_eval_talking == false, "script danger cache must update talking=false on flip")
  npc._talking = true
  st.__danger_snapshot = nil
  st.__danger_eval_ttl = nil
  st.__script_danger_eval_ttl = nil

  -- Real threat (grenade) MUST override talk once past the 200ms TTL cache (still inside 350ms reuse window)
  local gren = make_npc(63, { alive = true, pos = make_vec(2, 0, 0) })
  npc._danger = mk_danger(env.danger_object.grenade, gren, killer_obj, tg)
  tg = tg + 250
  assert(ev_d:evaluate() == true, "grenade danger must override talk")
  assert(ev_sd:evaluate() == true, "script grenade danger must override talk")

  -- Latched real threat (attacked) must NOT be cleared while talking
  st.type = env.danger_object.attacked
  st.danger_time = tg - 100
  st.inertion = 5000
  npc._danger = mk_danger(env.danger_object.attacked, killer_obj, killer_obj, tg - 100)
  tg = tg + 250
  assert(ev_d:evaluate() == true, "latched real danger (attacked) must stay true while talking")
  assert(st.type == env.danger_object.attacked, "real danger latch must not be cleared while talking")

  -- Additional real threat types must override talk
  for _, dtype in ipairs({
    env.danger_object.enemy_sound,
    env.danger_object.bullet_ricochet,
    env.danger_object.entity_attacked,
    env.danger_object.attack_sound,
    env.danger_object.entity_death,
    env.danger_object.hit,
    env.danger_object.sound,
    env.danger_object.visual,
  }) do
    npc._danger = mk_danger(dtype, killer_obj, killer_obj, tg)
    st.type = nil; st.danger_time = nil; st.inertion = nil
    st.__danger_eval_ttl = nil
    tg = tg + 250
    assert(ev_d:evaluate() == true, "danger type " .. tostring(dtype) .. " must override talk")
  end
end)

-- =========================================================================
-- 9. post_combat_idle: TTL bypass, stand still, live enemy override
-- =========================================================================
case("9_post_combat_idle_suppresses_wait_keeps_live_enemy", function()
  local tg = 20000
  local env = make_base_env({
    time_global = function() return tg end,
    npc_perf_evaluator_combat_enemy_cache_ttl_ms = 500,
  })
  load_into("gamedata/scripts/post_combat_idle.script", env)

  local npc = make_npc(70, { talking = false, enemy = nil })
  local st = {
    timer = tg + 20000,
    eval_cache = {
      result = true, expire_time = tg + 500, danger_flag = false,
      best_enemy = false, order_active = false, talking = false,
    },
  }
  env.db.storage[70] = { danger_flag = false }
  local ev = env.evaluator_combat_enemy(st, "combat_enemy")
  ev.object = npc

  -- Still cached true while not talking
  assert(ev:evaluate() == true, "post-combat idle should stay true while not talking")

  -- Flip talking=true: must bypass TTL cache and return false
  npc._talking = true
  assert(ev:evaluate() == false, "post-combat idle must return false immediately when talking with no enemy")

  -- Live enemy MUST still override talk immediately
  npc._enemy = make_npc(71, { alive = true })
  assert(ev:evaluate() == true, "live best_enemy must return true immediately even while talking")

  -- Defense-in-depth in action_post_combat_wait:execute()
  npc._enemy = nil
  local act = env.action_post_combat_wait("npc_70", st)
  act.object = npc
  act.st = st
  act:execute()
  assert(npc._calls.last_move_type == env.move.stand, "action_post_combat_wait must set move.stand while talking")
end)

-- =========================================================================
-- 10. xr_help_wounded, xr_corpse_detection, xr_gather_items, axr_npc_vs_box, axr_radio_in_heli
-- =========================================================================
case("10_aux_schemes_yield_release_own_only_and_preconditions", function()
  local tg = 30000

  -- 10a. xr_help_wounded
  do
    local env = make_base_env({ time_global = function() return tg end })
    load_into("gamedata/scripts/xr_help_wounded.script", env)
    local patient_own = { wounded_already_selected = 80 }
    local patient_other = { wounded_already_selected = 81 }
    env.db.storage[90] = patient_own
    env.db.storage[91] = patient_other

    local npc = make_npc(80, { talking = true })
    local st = { help_wounded_enabled = true, selected_id = 90 }
    local ev = env.evaluator_wounded_exist("wounded_exist", st, npc)
    ev.object = npc
    assert(ev:evaluate() == false, "xr_help_wounded must return false while talking")
    assert(patient_own.wounded_already_selected == nil and st.selected_id == nil,
      "xr_help_wounded must release own reservation")
    assert(patient_other.wounded_already_selected == 81,
      "xr_help_wounded must not release another NPC's reservation")

    local temp = { action = make_action_mock() }
    local danger_act = make_action_mock()
    local mgr = { action = function(_, id) return id == env.stalker_ids.action_danger_planner and danger_act or make_action_mock() end }
    local npc_cfg = make_npc(80, { manager = mgr })
    env.configure_actions(npc_cfg, env.ini_file(), "help_wounded", "help_wounded", 0, temp)
    assert(has_precond(temp.action, env.xr_evaluators_id.stohe_meet_base + 1, false),
      "xr_help_wounded must have stohe_meet_base+1 == false precondition")
  end

  -- 10b. xr_corpse_detection
  do
    local env = make_base_env({ time_global = function() return tg end })
    load_into("gamedata/scripts/xr_corpse_detection.script", env)
    local corpse_own = { corpse_already_selected = 82 }
    local corpse_other = { corpse_already_selected = 83 }
    env.db.storage[92] = corpse_own
    env.db.storage[93] = corpse_other

    local npc = make_npc(82, { talking = true })
    local st = { selected_corpse_id = 92 }
    local ev = env.evaluator_corpse("corpse", st)
    ev.object = npc
    assert(ev:evaluate() == false, "xr_corpse_detection must return false while talking")
    assert(corpse_own.corpse_already_selected == nil and st.selected_corpse_id == nil,
      "xr_corpse_detection must release own reservation")
    assert(corpse_other.corpse_already_selected == 83,
      "xr_corpse_detection must not release another NPC's reservation")
  end

  -- 10c. xr_gather_items
  do
    local env = make_base_env({ time_global = function() return tg end })
    load_into("gamedata/scripts/xr_gather_items.script", env)
    local items_tbl = {}
    for i = 1, 20 do
      local name = debug.getupvalue(env.cancel_for_combat, i)
      if not name then break end
      if name == "Items" then
        debug.setupvalue(env.cancel_for_combat, i, items_tbl)
        break
      end
    end
    items_tbl[94] = 84
    items_tbl[95] = 85

    local npc = make_npc(84, { talking = true })
    local st = { selected_id = 94, gather_items_enabled = { "true" } }
    local ev = env.eva_gather_itm("gather", st, npc)
    ev.object = npc
    ev._gather_ttl = { expire = tg + 500, result = true }
    assert(ev:evaluate() == false, "xr_gather_items must bypass TTL cache and return false while talking")
    assert(ev._gather_ttl == nil, "xr_gather_items must clear _gather_ttl when talking")
    assert(items_tbl[94] == nil and st.selected_id == nil, "xr_gather_items must release own reservation")
    assert(items_tbl[95] == 85, "xr_gather_items must not release another NPC's reservation")
  end

  -- 10d. axr_npc_vs_box
  do
    local env = make_base_env({ time_global = function() return tg end })
    load_into("gamedata/scripts/axr_npc_vs_box.script", env)
    local npc = make_npc(86, { talking = true })
    local st = { eval_expire = tg + 500, eval_result = true }
    local ev = env.evaluator_npc_vs_box(npc, "box", st)
    ev.object = npc
    assert(ev:evaluate() == false, "axr_npc_vs_box must bypass TTL cache and return false while talking")
    assert(st.eval_expire == nil and st.eval_result == false)

    local mgr = { action = function() return make_action_mock() end }
    local npc_cfg = make_npc(86, { manager = mgr })
    local temp = { action = make_action_mock() }
    env.configure_actions(npc_cfg, env.ini_file(), "npc_vs_box", "npc_vs_box", 0, temp)
    assert(has_precond(temp.action, env.xr_evaluators_id.stohe_meet_base + 1, false),
      "axr_npc_vs_box must have stohe_meet_base+1 == false precondition")
  end

  -- 10e. axr_radio_in_heli
  do
    local env = make_base_env({ time_global = function() return tg end })
    load_into("gamedata/scripts/axr_radio_in_heli.script", env)
    local npc = make_npc(87, { talking = true })
    local st = { eval_expire = tg + 500, eval_result = true }
    local ev = env.evaluator_radio_in_heli(npc, "radio", st)
    ev.object = npc
    assert(ev:evaluate() == false, "axr_radio_in_heli must bypass TTL cache and return false while talking")
    assert(st.eval_expire == nil and st.eval_result == false)

    local mgr = { action = function() return make_action_mock() end }
    local npc_cfg = make_npc(87, { manager = mgr })
    local temp = { action = make_action_mock() }
    env.configure_actions(npc_cfg, env.ini_file(), "radio_in_heli", "radio_in_heli", 0, temp)
    assert(has_precond(temp.action, env.xr_evaluators_id.stohe_meet_base + 1, false),
      "axr_radio_in_heli must have stohe_meet_base+1 == false precondition")
  end
end)

print("ALL NPC DIALOG STOP-MOVEMENT TESTS PASSED (" .. passed .. " cases)")

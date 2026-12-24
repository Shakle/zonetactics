-- Comprehensive unit & simulation tests for active SmartCover firing ("peek -> burst -> duck"):
--   Group A: state_mgr.script SmartCover cease-fire exemption & safety invariants
--   Group B: gw_smart_cover.script house-window sill vision, entry dead-time, duck/reload cycle,
--            3D native FOV/range exit, head fallback, ally crossing cease-fire, and full OMF-timed sim
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_smart_cover_fire.lua
--   SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/test_smart_cover_fire.lua gamedata/scripts/gw_squad_combat.script gamedata/configs/ai_tweaks/gw_squad_combat.ltx

arg = arg or {}
if not arg[1] then arg[1] = "gamedata/scripts/gw_squad_combat.script" end
if not arg[2] then arg[2] = "gamedata/configs/ai_tweaks/gw_squad_combat.ltx" end

local base_dir = (arg[0] and arg[0]:match("^(.*/)")) or "macos-native/tests/gw_squad_combat/"
local script_root = arg[1]:match("^(.*/)") or "gamedata/scripts/"

local _orig_getenv = os.getenv
os.getenv = function(k)
  if k == "SIM_SMART_COVER" then return "1" end
  return _orig_getenv(k)
end
dofile(base_dir .. "sim_dynamics.lua")
os.getenv = _orig_getenv

local F = assert(GW_COMBAT_FIXTURE, "GW_COMBAT_FIXTURE missing")
local SC, Q, N = F.SC, F.Q, F.N

local passed = 0
local function case(name, fn)
  fn()
  passed = passed + 1
  print("PASS " .. name)
end

-- ============================================================================
-- Group A: state_mgr.script SmartCover weapon-goal preservation & safety
-- ============================================================================
local function load_state_mgr(opts)
  opts = opts or {}
  local now = opts.now or 10000
  local frame = 1
  local item_calls = {}
  local wpn_state = opts.ws or 12
  local mag_ammo = opts.ammo or 24
  local in_sc = opts.in_smart_cover == true
  local has_in_sc = opts.no_in_smart_cover ~= true
  local wpn = {
    id = function() return 501 end,
    get_state = function() return wpn_state end,
    get_ammo_in_magazine = function() return mag_ammo end,
  }
  local npc_storage = {rx_dont_shoot = opts.rx_dont_shoot}
  local npc = {
    id = function() return 701 end,
    name = function() return "sc_window_npc" end,
    alive = function() return true end,
    active_item = function() return wpn end,
    best_weapon = function() return wpn end,
    weapon_unstrapped = function() return true end,
    weapon_strapped = function() return false end,
    is_weapon_going_to_be_strapped = function() return false end,
    is_body_turning = function() return false end,
    special_danger_move = function() return false end,
    set_item = function(_, action, item) item_calls[#item_calls + 1] = {action, item} end,
    motivation_action_manager = function() return {initialized = function() return true end, current_action_id = function() return 99999 end} end,
  }
  if has_in_sc then
    npc.in_smart_cover = function() return in_sc end
  end

  local env
  env = setmetatable({
    time_global = function() return now end,
    device = function() return {frame = frame} end,
    get_console = function() return nil end,
    npc_update_profile_begin = function() return nil end,
    npc_update_profile_end = function() end,
    printf = function() end,
    callstack = function() end,
    IsWeapon = function(w) return w == wpn end,
    object = {idle = 1, fire1 = 2, aim1 = 3, strap = 4},
    move = {stand = 0, walk = 1, run = 2},
    anim = {free = 0, danger = 1, panic = 2},
    stalker_ids = {action_combat_planner = 10, action_danger_planner = 11, action_anomaly_planner = 12, property_alive = 1, property_enemy = 2, property_danger = 3},
    xrs_facer = {actid_facer = 20, actid_steal_up_facer = 21},
    xr_danger = {actid = 22},
    xr_actions_id = {stohe_meet_base = 30, state_mgr = 40, alife = 50},
    xr_evaluators_id = {state_mgr = 60},
    db = {storage = {[701] = npc_storage}, actor = {id = function() return 0 end, alive = function() return true end}},
    level = {object_by_id = function() return nil end},
    state_lib = {
      states = {
        idle = {weapon = nil, movement = nil},
        smartcover = {weapon = "unstrapped", movement = nil, mental = nil, bodystate = nil, animstate = nil, animation = nil},
        threat_na = {weapon = "unstrapped", movement = 0},
        sneak_run = {weapon = "unstrapped", movement = 2},
        threat_fire = {weapon = "fire", movement = 0},
      },
    },
    state_mgr_goap = {
      properties = {direction = 51},
      operators = {["end"] = 1, locked = 2},
      goap_graph = function(st)
        st.planner = {
          initialized = function() return true end,
          update = function() end,
          current_action_id = function() return 1 end,
          evaluator = function() return {evaluate = function() return true end} end,
        }
      end,
    },
    state_mgr_weapon = {
      weapon_locked = function() return wpn_state == 12 or wpn_state == 13 end,
      get_idle_state = function() return 1 end,
      get_weapon = function(_, _) return wpn end,
      get_queue_params = function(_, _, ov) return ov[1], ov[2] end,
    },
    state_mgr_direction = {turn = function() end},
    state_mgr_animation = {},
    state_mgr_animstate = {},
    state_mgr_bodystate = {},
    state_mgr_mental = {},
    state_mgr_movement = {},
    state_mgr_smart_cover = {},
    xr_logic = {pick_section_from_condlist = function() end},
    utils = {vector_cmp = function() return true end},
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
      return function() return cls end
    end,
    property_evaluator = {},
    action_base = {initialize = function() end, execute = function() end, finalize = function() end},
    super = function() end,
    state_mgr = {},
  }, {__index = _G})
  env.this = env
  setfenv(assert(loadfile(script_root .. "state_mgr.script")), env)()

  local mgr = env.state_manager(npc)
  mgr.combat = false
  local ctl = {
    env = env, mgr = mgr, npc = npc, wpn = wpn, calls = item_calls, storage = npc_storage,
    set_ws = function(v) wpn_state = v end,
    set_in_sc = function(v) in_sc = v end,
    set_time = function(t) now = t; frame = frame + 1 end,
    clear_calls = function() for i = #item_calls, 1, -1 do item_calls[i] = nil end end,
  }
  return ctl
end

case("A1: state_mgr:update preserves SmartCover eFire/eFire2 while stopping non-SmartCover fire", function()
  local c = load_state_mgr({in_smart_cover = true, ws = 12})
  c.mgr.target_state = "smartcover"
  c.mgr:update()
  assert(#c.calls == 0, "active smartcover eFire (ws=12) must not be killed by state_mgr:update()")

  c.set_ws(13)
  c.set_time(10050)
  c.mgr:update()
  assert(#c.calls == 0, "active smartcover eFire2 (ws=13) must not be killed by state_mgr:update()")

  -- Walking to smartcover (in_smart_cover == false) still ceases stray fire.
  c.set_in_sc(false)
  c.set_ws(12)
  c.set_time(10100)
  c.mgr:update()
  assert(#c.calls == 1 and c.calls[1][1] == 1, "pre-entry smartcover (not in_smart_cover) must cease stray eFire")

  -- Non-smartcover states still immediately cease fire.
  c.clear_calls()
  c.set_in_sc(true)
  c.mgr.target_state = "threat_na"
  c.set_time(10150)
  c.mgr:update()
  assert(#c.calls == 1 and c.calls[1][1] == 1, "threat_na must still cease eFire")
end)

case("A2: act_state_mgr_locked allows SmartCover eFire/eFire2 and stops non-SmartCover turn-lock fire", function()
  local c = load_state_mgr({in_smart_cover = true, ws = 12})
  local act = c.env.act_state_mgr_locked("locked", c.mgr)
  act.object = c.npc
  c.mgr.target_state = "smartcover"
  act:execute()
  assert(#c.calls == 0, "act_state_mgr_locked must allow SmartCover eFire")

  c.mgr.target_state = "sneak_run"
  act:execute()
  assert(#c.calls == 1 and c.calls[1][1] == 1, "act_state_mgr_locked must still stop sneak_run eFire")
end)

case("A3: act_state_mgr_end does not overwrite SmartCover eObjectActionFireNoReload or loophole_reload", function()
  local c = load_state_mgr({in_smart_cover = true, ws = 1})
  local act = c.env.act_state_mgr_end("end", c.mgr)
  act.object = c.npc
  c.mgr.target_state = "smartcover"
  act:execute()
  assert(#c.calls == 0, "act_state_mgr_end must not overwrite SmartCover weapon goal with object.idle")

  -- When not yet inside smartcover (approaching), unstrapped idle still applies.
  c.set_in_sc(false)
  act:execute()
  assert(#c.calls == 1 and c.calls[1][1] == 1, "approaching smartcover keeps unstrapped idle")

  -- In ordinary threat_na, unstrapped idle still applies.
  c.clear_calls()
  c.set_in_sc(true)
  c.mgr.target_state = "threat_na"
  act:execute()
  assert(#c.calls == 1 and c.calls[1][1] == 1, "threat_na keeps unstrapped idle")
end)

case("A4: set_state preserves same-state SmartCover fire, ceases entry hip-fire and exit fire", function()
  local c = load_state_mgr({in_smart_cover = false, ws = 12})
  c.mgr.target_state = "threat_fire"
  c.mgr:set_state("smartcover", nil, nil, nil, {fast_set = true})
  assert(#c.calls == 1 and c.calls[1][1] == 1, "transition threat_fire -> smartcover must cease prior hip-fire once")

  -- Same-state set_state("smartcover") while actually in SmartCover keeps active burst alive.
  c.clear_calls()
  c.set_in_sc(true)
  c.mgr:set_state("smartcover", nil, nil, nil, {fast_set = true})
  assert(#c.calls == 0, "same-state smartcover while in_smart_cover must not kill burst")

  -- Exiting SmartCover -> idle immediately ceases fire!
  c.mgr:set_state("idle", nil, nil, nil, {fast_set = true})
  assert(#c.calls == 1 and c.calls[1][1] == 1, "exiting smartcover -> idle must cease active fire immediately")
end)

case("A5: rx_dont_shoot emergency flag overrides SmartCover exemption and ceases fire immediately", function()
  local c = load_state_mgr({in_smart_cover = true, ws = 12, rx_dont_shoot = true})
  c.mgr.target_state = "smartcover"
  c.mgr:update()
  assert(#c.calls == 1 and c.calls[1][1] == 1, "rx_dont_shoot must immediately cease fire even inside SmartCover")
end)

case("A6: state_mgr SmartCover check is mock-safe when npc lacks in_smart_cover", function()
  local c = load_state_mgr({no_in_smart_cover = true, ws = 12})
  c.mgr.target_state = "smartcover"
  c.mgr:update()
  assert(#c.calls == 1 and c.calls[1][1] == 1, "missing in_smart_cover method must fall back safely to cease-fire")
end)

-- ============================================================================
-- Group B: gw_smart_cover.script house-window & active peek-burst-duck tests
-- ============================================================================
local active_gvid = 1
function game_graph()
  return {vertex = function(_, gvid)
    return {level_id = function() return gvid == 1 and 1 or gvid end}
  end}
end
function level.name() return "k00_marsh" end

local scene_walls, servers, clients, released = {}, {}, {}, {}
local next_id = 60000
local visual = "actors\\stalker_csky\\csky_5_0"
local old_ini = ini_file
ini_file = function(path)
  if path:find("gw_smart_cover_models", 1, true) then
    return {r_bool_ex = function(_, _, key) return key == visual end}
  end
  return old_ini(path)
end

local P = {}; P.__index = P
function net_packet() return setmetatable({data = {}, size = 0, cursor = 0}, P) end
function P:put(kind, value, size) self.data[self.size] = {kind = kind, value = value, size = size}; self.size = self.size + size end
function P:get(kind)
  local item = assert(self.data[self.cursor], "read beyond packet")
  assert(item.kind == kind, "packet type mismatch")
  self.cursor = self.cursor + item.size; return item.value
end
function P:w_begin(v) self.data, self.size, self.cursor = {}, 0, 0; self:w_u16(v) end
function P:w_tell() return self.size end
function P:r_seek(v) self.cursor = v end
function P:r_eof() return self.cursor >= self.size end
for _, entry in ipairs({{"u8", 1}, {"u16", 2}, {"u32", 4}, {"s32", 4}, {"float", 4}, {"bool", 1}}) do
  local kind, width = entry[1], entry[2]
  P["w_" .. kind] = function(self, value) self:put(kind, value, width) end
  P["r_" .. kind] = function(self) return self:get(kind) end
end
function P:w_stringZ(value) self:put("string", value, #value + 1) end
function P:r_stringZ() return self:get("string") end
function P:w_vec3(value) self:put("vector", vector():set(value), 12) end
function P:r_vec3() return vector():set(self:get("vector")) end

local packet_env = setmetatable({}, {__index = _G}); packet_env.this = packet_env
setfenv(assert(loadfile(script_root .. "stpk_utils.script")), packet_env)()
stpk_utils = packet_env
local profile_env = setmetatable({}, {__index = _G})
setfenv(assert(loadfile(script_root .. "gw_smart_cover_profiles.script")), profile_env)()
smart_covers = {descriptions = profile_env.definitions()}
se_smart_cover = {registered_smartcovers = {}}
function level.object_by_id(id) return clients[id] or F.objects[id] end

local function create_se(section, pos, vid, gvid)
  next_id = next_id + 1
  local se = {id = next_id, position = vector():set(pos), m_level_vertex_id = vid, m_game_vertex_id = gvid,
    _section = section, _name = section .. next_id, loopholes = {}}
  function se:name() return self._name end
  function se:section_name() return self._section end
  function se:description() return self._description end
  function se:set_available_loopholes(v) self.available = v end
  function se:STATE_Write(packet)
    local data = {game_vertex_id = self.m_game_vertex_id, distance = 0, direct_control = -1,
      level_vertex_id = self.m_level_vertex_id, object_flags = 0x3bf, custom_data = "", story_id = -1,
      spawn_story_id = -1, shapes = {}, description = self._description or "",
      last_description = self.last_description or "", unk2_f32 = 0, enter_min_enemy_distance = 15,
      exit_min_enemy_distance = 10, is_combat_cover = 1, can_fire = 1, loopholes = self.loopholes}
    stpk_utils.fill_cse_alife_object_properties_packet(data, packet)
    stpk_utils.fill_cse_shape_properties_packet(data, packet)
    stpk_utils.fill_cse_smart_cover_properties_packet(data, packet)
    stpk_utils.fill_se_smart_cover_properties_packet(data, packet)
  end
  function se:STATE_Read(packet, size)
    local data = {}
    stpk_utils.parse_cse_alife_object_properties_packet(data, packet)
    local count = packet:r_u8(); data.shapes = {}
    for i = 1, count do
      packet:r_u8()
      data.shapes[i] = {offset = packet:r_vec3(), radius = packet:r_float()}
    end
    stpk_utils.parse_cse_smart_cover_properties_packet(data, packet)
    self._description = data.description
    packet:r_stringZ()
    self.loopholes = {}
    for _ = 1, packet:r_u8() do self.loopholes[packet:r_stringZ()] = packet:r_bool() end
    assert(packet:r_eof() and packet.size == size)
    self.data = data
  end
  servers[se.id] = se; se_smart_cover.registered_smartcovers[se:name()] = se
  return se
end
local sim = {}
function sim:create(section, pos, vid, gvid) return create_se(section, pos, vid, gvid) end
function sim:set_switch_online(id, value)
  local se = assert(servers[id]); se.online = value
  if value then clients[id] = se end
end
function sim:set_switch_offline(id, value) assert(servers[id]); servers[id].switch_offline = value end
function sim:release(se)
  released[#released + 1] = se.id
  servers[se.id], clients[se.id], se_smart_cover.registered_smartcovers[se:name()] = nil, nil, nil
end
function alife() return sim end

local function intersection(a, b, w)
  local rx, rz, sx, sz = b.x - a.x, b.z - a.z, w[3] - w[1], w[4] - w[2]
  local den = rx * sz - rz * sx
  if math.abs(den) < 1e-9 then return nil end
  local t = ((w[1] - a.x) * sz - (w[2] - a.z) * sx) / den
  local u = ((w[1] - a.x) * rz - (w[2] - a.z) * rx) / den
  if t > 0 and t < 1 and u >= 0 and u <= 1 and a.y + (b.y - a.y) * t < w[5] then return t end
end
local old_ray = ray_pick
ray_pick = function()
  local ray = old_ray()
  function ray:query()
    local b = vector():set(self.p.x + self.d.x * self.r, self.p.y + self.d.y * self.r, self.p.z + self.d.z * self.r)
    local best
    for _, wall in ipairs(scene_walls) do
      local t = intersection(self.p, b, wall)
      if t and (not best or t < best) then best = t end
    end
    self.hit_distance = best and best * self.r or self.r
    return best ~= nil
  end
  function ray:get_distance() return self.hit_distance end
  return ray
end
local function walls(v) scene_walls = v; F.walls(v) end
function level.ray_pick_cover(from, direction, range)
  local to = vector():set(from.x + direction.x * range, from.y + direction.y * range, from.z + direction.z * range)
  local best
  for _, wall in ipairs(scene_walls) do
    if not wall.passable and wall.shoot_factor ~= 0 then
      local t = intersection(from, to, wall)
      if t and (not best or t < best) then best = t end
    end
  end
  return best and best * range or -1
end
function level.ray_vision_transparency(from, direction, range)
  local to = vector():set(from.x + direction.x * range, from.y + direction.y * range, from.z + direction.z * range)
  local vis = 1
  for _, wall in ipairs(scene_walls) do
    if intersection(from, to, wall) then vis = vis * (wall.vis or (wall.passable and 0.6 or 0)) end
  end
  return vis
end

function N:get_visual_name() return self.visual or visual end
function N:game_vertex_id() return self.gvid or active_gvid end
function N:in_smart_cover() return self._current ~= nil end
function N:smart_cover_entered() return self._current ~= nil and not self.entry_animation end
function N:get_dest_smart_cover_name() return self._destination or "" end
function N:set_dest_smart_cover(name)
  if name then
    local se = assert(se_smart_cover.registered_smartcovers[name])
    self._destination = name
    if not self.delay_entry then self._current = name; self.pos = vector():set(se.position) end
  else
    self._destination = nil
    if not self.delay_exit then self._current = nil end
  end
end
function N:set_dest_loophole(name) self._loophole = name end
function N:use_smart_covers_only(value) self._only = value end
function N:set_movement_type(value) self._movement = value end
function N:set_smart_cover_target(target) self._target = target end
function N:set_smart_cover_target_selector(fn) self._selector = fn end
function N:set_smart_cover_target_idle() self._command = "idle" end
function N:set_smart_cover_target_fire() self._command = "fire" end
function N:set_smart_cover_target_lookout() self._command = "lookout" end
function N:set_smart_cover_target_fire_no_lookout() self._command = "blind" end
function N:in_loophole_fov(_, _, pos)
  if self._fov_fn then return self._fov_fn(pos) end
  return not self.bad_fov
end
function N:in_loophole_range(_, _, pos)
  if self._range_fn then return self._range_fn(pos) end
  return not self.bad_fov
end
function N:in_current_loophole_fov(pos)
  if self._fov_fn then return self._fov_fn(pos) end
  return not self.bad_fov
end
function N:in_current_loophole_range(pos)
  if self._range_fn then return self._range_fn(pos) end
  return not self.bad_fov
end

local serial = 290000
local function setup_window(options)
  SC.reset(); F.reset(); walls({}); servers, clients, released = {}, {}, {}
  se_smart_cover.registered_smartcovers = {}
  db.storage, db.used_level_vertex_ids = {}, {}
  serial = serial + 100
  local _, men = F.squad("win_squad", serial, 0, 1, 1)
  local _, foes = F.enemies(serial, 40, 1)
  F.engage(men, foes)
  local n, e = men[1], foes[1]
  n.gvid, e.gvid = active_gvid, active_gvid
  db.actor = {
    id = function() return 0 end,
    name = function() return "actor" end,
    alive = function() return true end,
    position = function() return F.vec(serial + 1000, 1000) end,
    game_vertex_id = function() return active_gvid end,
    character_community = function() return "csky" end,
    active_item = function() return nil end,
  }
  -- House window: 1.0 m sill 1 m in front of the fighter.
  walls({{serial - 5, 1, serial + 5, 1, 1.0}})
  local cfg = options or {}
  SC.configure({
    r_bool_ex = function(_, _, k, def) if cfg[k] ~= nil then return cfg[k] end; return def end,
    r_float_ex = function(_, _, k) return cfg[k] end,
  })
  Q.reset()
  if not cfg.skip_observe then Q.observe(n, e, F.time()) end
  local r = {role = cfg.role or "hold", anchor = n:level_vertex_id(), expire = F.time() + 12000, enemy_pos = e:position()}
  local st = {vid = n:level_vertex_id(), kind = "window", at_cover = true}
  return n, e, r, st
end

local function step_cover(n, e, r, st, ms)
  F.advance(ms or 250)
  Q.sample(n, F.time())
  Q.cease(n:id(), F.time())
  local consumed = SC.step(n, r, e, e:position(), F.time(), st)
  if n._selector then n._selector(n) end
  return consumed
end

case("B1: selector enters fire immediately when C++ smart_cover_entered flips true before Lua step()", function()
  local n, e, r, st = setup_window()
  n.entry_animation = true
  assert(step_cover(n, e, r, st))
  assert(n:in_smart_cover() and not n:smart_cover_entered())
  assert(n._command == "idle", "during entry animation selector must keep idle")

  -- C++ on_animation_end finishes entry animation and calls target_selector BEFORE Lua step() runs.
  n.entry_animation = false
  assert(n:smart_cover_entered())
  n._selector(n)
  assert(n._command == "fire", "once smart_cover_entered() is true, selector must immediately target fire (no 2.37s idle_0 wait!)")
end)

case("B2: window crouch-blindness vs player (id==0, evidence_at(0)==0) still rises straight into fire", function()
  local n, _, r, st = setup_window({skip_observe = true})
  local actor_pos = F.vec(serial, 35)
  local actor = {
    id = function() return 0 end,
    name = function() return "actor" end,
    alive = function() return true end,
    pos = vector():set(actor_pos),
    side = "bandit",
    position = function(self) return vector():set(self.pos) end,
    game_vertex_id = function() return active_gvid end,
    character_community = function() return "bandit" end,
    active_item = function() return nil end,
    is_stalker = true,
  }
  db.actor = actor
  r.enemy_pos = actor:position()
  -- Stalker sees player while standing at the window, then starts entry animation.
  n.can_see = true
  n.entry_animation = true
  n.memory_time = function() return F.time() - 500 end
  assert(Q.evidence_at(0) == 0, "player visual observe does not populate evidence[0]")
  assert(step_cover(n, actor, r, st) and SC.owns(n:id()))
  assert(n._command == "idle")

  -- Entry finishes: crouched behind the windowsill, npc:see(actor) drops to FALSE!
  n.can_see = false
  n.entry_animation = false
  assert(step_cover(n, actor, r, st, 700))
  assert(n._command == "fire",
    "window shooter who saw player before crouching into cover must rise into fire, got " .. tostring(n._command))
  assert(r.firing == true, "rising to engage recently seen player counts as firing")
end)

case("B3: pre-entry own_sight vs player preserves sighting across selection when crouching at sill", function()
  local n, _, r, st = setup_window({skip_observe = true})
  local actor_pos = F.vec(serial, 35)
  local actor = {
    id = function() return 0 end,
    name = function() return "actor" end,
    alive = function() return true end,
    pos = vector():set(actor_pos),
    side = "bandit",
    position = function(self) return vector():set(self.pos) end,
    game_vertex_id = function() return active_gvid end,
    character_community = function() return "bandit" end,
    active_item = function() return nil end,
    is_stalker = true,
  }
  db.actor = actor
  r.enemy_pos = actor:position()
  n.can_see = true
  Q.observe(n, actor, F.time()) -- records own_sight for id=0 without writing evidence[0]
  assert(Q.evidence_at(0) == 0 and Q.own_sight(n, 0, F.time()))

  -- Sight drops behind sill 600ms later just as SmartCover is selected.
  n.can_see = false
  n.memory_time = function() return F.time() - 600 end
  assert(step_cover(n, actor, r, st, 600))
  assert(n._command == "fire", "own_sight must carry into SmartCover entry so fighter peeks and fires")
end)

case("B4: 3.1s duck behind windowsill rises directly into fire (no 5.5s lookout detour) then lookouts if truly gone", function()
  local n, e, r, st = setup_window()
  assert(step_cover(n, e, r, st) and n._command == "fire")
  for _ = 1, 4 do n.ammo[1] = n.ammo[1] - 1; assert(step_cover(n, e, r, st, 250)) end

  -- Force a hit-duck (or cover duck) behind the windowsill: can_see drops false while ducked, stale memory.
  n.can_see = false
  n.mem_at = F.time() - 20000
  st.hit = F.time() + 1
  assert(step_cover(n, e, r, st, 250) and n._command == "idle")

  -- Simulate 2.6 s behind the windowsill (> old 2.0 s seen_hold!) while ducked in idle.
  local rose = false
  for _ = 1, 14 do
    assert(step_cover(n, e, r, st, 250))
    if n._command ~= "idle" then
      assert(n._command == "fire",
        "rising after ducking behind windowsill must target fire directly, not lookout (got " .. tostring(n._command) .. ")")
      rose = true
      break
    end
  end
  assert(rose, "shooter must rise back up after crisp cover duck")

  -- Now shooter IS exposed in fire; if enemy genuinely vanished for >= 2.0s exposed, drops cleanly to lookout.
  assert(step_cover(n, e, r, st, 2100))
  assert(n._command == "lookout", "after >=2s exposed without sight, must switch to lookout (got " .. tostring(n._command) .. ")")
end)

case("B5: 3.5s reload behind windowsill stays targeting fire and resumes shooting without lookout detour", function()
  local n, e, r, st = setup_window()
  assert(step_cover(n, e, r, st) and n._command == "fire")
  for _ = 1, 4 do n.ammo[1] = n.ammo[1] - 1; assert(step_cover(n, e, r, st, 250)) end

  -- Weapon enters reload behind windowsill: can_see drops false, memory stale.
  n.can_see = false
  n.mem_at = F.time() - 20000
  n.gun_state = 14
  for _ = 1, 14 do
    assert(step_cover(n, e, r, st, 250))
    assert(n._command == "fire", "during reload behind sill selector must keep fire ready, got " .. tostring(n._command))
  end

  -- Reload finishes after 3.5 s: rises directly into fire!
  n.gun_state = 1
  n.ammo[1] = 30
  assert(step_cover(n, e, r, st, 250))
  assert(n._command == "fire", "after reload behind sill must resume fire directly, got " .. tostring(n._command))
end)

case("B6: target switch clears old seen_at so unseen new enemy is not blind-fired", function()
  local n, e1, r, st = setup_window()
  local _, foes2 = F.enemies(serial + 5, 40, 1)
  local e2 = foes2[1]
  e2.gvid = active_gvid
  F.engage({n}, {e1, e2})
  assert(step_cover(n, e1, r, st) and n._command == "fire")
  for _ = 1, 3 do n.ammo[1] = n.ammo[1] - 1; assert(step_cover(n, e1, r, st, 250)) end

  -- Switch immediately to unseen e2 (stale memory, no evidence): must NOT carry over e1's fresh seen_at!
  n.can_see = false
  n.mem_at = F.time() - 20000
  assert(step_cover(n, e2, r, st, 250))
  assert(n._command ~= "fire", "switching to an unseen new enemy with no fresh evidence must not carry old seen_at into fire, got " .. tostring(n._command))
end)

case("B7: enemy behind 1.3m parapet (chest blocked, head +1.55m clear) keeps firing and aims at head", function()
  local n, e, r, st = setup_window()
  assert(step_cover(n, e, r, st) and n._command == "fire")
  -- Parapet 2m in front of enemy (z=38) height 1.30m blocks chest (1.2m) from muzzle (1.4m), leaves head (1.55m) clear!
  walls({{serial - 5, 1, serial + 5, 1, 1.0}, {serial - 5, 38, serial + 5, 38, 1.30}})
  n.can_see = false
  n.mem_at = F.time()
  Q.note_evidence(e:id(), F.time())
  assert(step_cover(n, e, r, st, 250))
  assert(n._command == "fire", "head-clear enemy behind 1.3m parapet must stay fireable")
  assert(n._target and type(n._target.y) == "number" and math.abs(n._target.y - 1.55) < 0.05,
    "aim target must lift to +1.55m head height when chest is behind parapet")

  -- Raising parapet to 1.65m blocks both chest and head -> ducks to idle.
  walls({{serial - 5, 1, serial + 5, 1, 1.0}, {serial - 5, 38, serial + 5, 38, 1.65}})
  assert(step_cover(n, e, r, st, 250))
  assert(n._command == "idle", "full 1.65m wall blocking chest and head must duck to idle")
end)

case("B8: 2nd-floor window 3D FOV pitch fallback aims at chest vector; true out-of-cone/range exits immediately", function()
  local n, e, r, st = setup_window()
  assert(step_cover(n, e, r, st) and n._command == "fire")

  -- Simulate steep 2nd-floor window: feet (y < 0.5) outside 3D loophole cone, chest (y >= 1.0) inside!
  n._fov_fn = function(pos) return pos.y >= 1.0 end
  assert(SC.holds(n, e, e:position(), F.time()), "chest inside 3D FOV keeps hold")
  assert(step_cover(n, e, r, st, 250) and SC.owns(n:id()) and n._command == "fire")
  assert(not rawequal(n._target, e) and type(n._target.y) == "number" and n._target.y >= 1.0,
    "when enemy feet fall below 3D cone, must pass chest target vector instead of enemy object")

  -- Enemy moves completely outside native loophole 3D FOV -> holds false & step releases immediately!
  n._fov_fn = function() return false end
  assert(not SC.holds(n, e, e:position(), F.time()), "outside native 3D loophole FOV must drop holds()")
  assert(not step_cover(n, e, r, st, 250) and not SC.owns(n:id()),
    "outside native 3D loophole FOV must exit SmartCover immediately")
end)

case("B9: ally crossing mid-burst immediately stops active eFire in selector()", function()
  local old_object = _G.object
  _G.object = _G.object or {idle = 1, fire1 = 2}
  local n, e, r, st = setup_window()
  local stop_calls = {}
  n.set_item = function(_, act, item) stop_calls[#stop_calls + 1] = {act, item} end
  assert(step_cover(n, e, r, st) and n._command == "fire")
  n.gun_state = 12 -- active CWeapon::eFire burst!
  local _, friends = F.squad("mid_burst_ally", serial, 12, 1, 1)
  Q.track(friends[1], F.time(), true)
  n._selector(n)
  local idle_id = _G.object.idle
  _G.object = old_object
  assert(n._command == "idle", "ally crossing must set smartcover target idle")
  assert(#stop_calls >= 1 and stop_calls[#stop_calls][1] == idle_id,
    "ally crossing during ws=12 burst must immediately issue set_item(object.idle, wpn)")
end)

case("B10: hit-hide when not can_answer stays crisp (<= 2.2s, no double idle_0 freeze) and resumes fire", function()
  local n, e, r, st = setup_window({hit_hide_ms = "3500, 4000"})
  assert(step_cover(n, e, r, st) and n._command == "fire")
  n.gun_state = 14 -- not ready -> not can_answer
  st.hit = F.time() + 1
  assert(step_cover(n, e, r, st, 250) and n._command == "idle")
  n.gun_state = 1
  local hidden = 0
  while n._command == "idle" and hidden < 5000 do
    assert(step_cover(n, e, r, st, 100))
    hidden = hidden + 100
  end
  assert(hidden >= 1200 and hidden <= 2200,
    "hit-hide must stay safe (>=1.2s) yet compact (<=2.2s, 1 idle_0 clip), got " .. hidden .. " ms")
  assert(n._command == "fire", "must pop back up into fire cleanly")
end)

case("B11: never-seen blind window exits promptly (<= 7s instead of 14s) and unverified stall exits <= 8s", function()
  -- Never-seen blind hold window:
  local n, e, r, st = setup_window({skip_observe = true})
  n.can_see = false
  n.memory_time = function() return 0 end
  assert(step_cover(n, e, r, st) and SC.owns(n:id()))
  local t0 = F.time()
  while SC.owns(n:id()) and F.time() - t0 < 10000 do
    step_cover(n, e, r, st, 250)
  end
  local blind_dur = F.time() - t0
  assert(not SC.owns(n:id()) and blind_dur <= 7000,
    "never-seen blind window must exit promptly (<=7s), exited at " .. blind_dur .. " ms")

  -- Unverified non-firing seat:
  local n2, e2, r2, st2 = setup_window()
  assert(step_cover(n2, e2, r2, st2) and SC.owns(n2:id()))
  local t1 = F.time()
  while SC.owns(n2:id()) and F.time() - t1 < 12000 do
    step_cover(n2, e2, r2, st2, 250)
  end
  local stall_dur = F.time() - t1
  assert(not SC.owns(n2:id()) and stall_dur <= 8250,
    "unverified non-firing SmartCover must fall back promptly (<=8.25s), exited at " .. stall_dur .. " ms")
end)

case("B12: full 40s OMF-timed window SmartCover + state_mgr simulation (peek -> burst -> duck -> reload)", function()
  local n, e, r, st = setup_window()
  local sm = load_state_mgr({in_smart_cover = false, ws = 1, ammo = 30})
  sm.mgr.target_state = "smartcover"
  -- Model real C++ loophole_2 animation planner & OMF clip timings:
  -- in_front_0=0.67s, attack_in=0.70s, shoot_1=1.03s (8 rounds), attack_idle=0.37s,
  -- attack_out=0.70s, idle_0=2.37s, reload_0=3.0s (auto-triggered at ammo<=6)
  local clip, clip_rem, pose, m_firing = "entry", 670, "idle", true
  local total_rounds, bursts, ducks, reloads, sm_kills = 0, 0, 0, 0, 0
  n.entry_animation = true
  n.ammo[1] = 30
  n.can_see = true -- standing at window sees enemy before entry
  assert(step_cover(n, e, r, st, 100))

  for _ = 1, 400 do -- 40 seconds in 100ms ticks
    F.advance(100)
    local tg = F.time()

    -- Sill vision rule: stalker ONLY sees enemy when risen above the windowsill!
    local risen = (pose == "fire" or clip == "attack_in" or clip == "look_idle")
    n.can_see = risen
    if risen then Q.observe(n, e, tg) end

    -- Step animation timer; C++ planner ONLY switches clips at on_animation_end!
    clip_rem = clip_rem - 100
    if clip == "shoot_1" then
      n.gun_state = 12 -- eFire during marks[2]
      sm.set_ws(12)
      -- Run REAL state_mgr:update() every 100ms tick while firing!
      sm.set_in_sc(n:in_smart_cover())
      sm.set_time(tg)
      sm.clear_calls()
      sm.mgr:update()
      if #sm.calls > 0 then
        sm_kills = sm_kills + 1
      else
        if n.ammo[1] > 0 then
          n.ammo[1] = n.ammo[1] - 1
          total_rounds = total_rounds + 1
        end
      end
    elseif clip == "reload_0" then
      n.gun_state = 14
      sm.set_ws(14)
      sm.set_in_sc(n:in_smart_cover())
      sm.set_time(tg)
      sm.clear_calls()
      sm.mgr:update()
      if #sm.calls > 0 then sm_kills = sm_kills + 1 end
    else
      n.gun_state = 1
      sm.set_ws(1)
      sm.set_in_sc(n:in_smart_cover())
      sm.set_time(tg)
      sm.clear_calls()
      sm.mgr:update()
      if #sm.calls > 0 then sm_kills = sm_kills + 1 end
    end

    if clip_rem <= 0 then
      if clip == "entry" then
        n.entry_animation = false
        -- C++ calls target_selector BEFORE Lua step()!
        n._selector(n)
        pose = "idle"
      elseif clip == "attack_in" then
        pose, m_firing = "fire", true
      elseif clip == "shoot_1" then
        m_firing = false
      elseif clip == "attack_idle" then
        m_firing = true
      elseif clip == "attack_out" then
        pose = "idle"
      elseif clip == "reload_0" then
        n.ammo[1] = 30
        n.gun_state = 1
        reloads = reloads + 1
        pose = "idle"
      end

      -- C++ animation_planner::update() selects next clip based on n._command & ReadyToKill (ammo > 6)
      local ready_to_kill = n.ammo[1] > 6
      if not ready_to_kill then
        if pose == "fire" then
          clip, clip_rem = "attack_out", 700
        else
          clip, clip_rem = "reload_0", 3000
        end
      elseif n._command == "fire" then
        if pose == "idle" then
          clip, clip_rem = "attack_in", 700
        elseif m_firing then
          clip, clip_rem = "shoot_1", 1000
          bursts = bursts + 1
        else
          clip, clip_rem = "attack_idle", 400
        end
      else
        if pose == "fire" then
          clip, clip_rem = "attack_out", 700
        else
          clip, clip_rem = "idle_0", 2400
          ducks = ducks + 1
        end
      end
    end

    -- Lua squad combat runs every 250ms-like cadence (here every 200ms).
    if tg % 200 == 0 then
      Q.sample(n, tg)
      Q.cease(n:id(), tg)
      assert(SC.step(n, r, e, e:position(), tg, st), "working window fighter must keep SmartCover across full fight")
      if n._selector then n._selector(n) end
    end
  end

  assert(sm_kills == 0, "state_mgr must NEVER kill SmartCover firing/reload, killed=" .. sm_kills)
  assert(total_rounds >= 50, "expected active SmartCover bursts (>=50 rounds in 40s), got " .. total_rounds)
  assert(bursts >= 8, "expected multiple full bursts (>=8), got " .. bursts)
  assert(reloads >= 2, "expected clean magazine reloads (>=2), got " .. reloads)
  assert(ducks >= 2, "expected crisp cover ducks between bursts (>=2), got " .. ducks)
end)

-- ============================================================================
-- Group C: Window & SmartCover-Window Shooting Fixes (C1 - C5)
-- ============================================================================
local FIGHT_M = (function()
  for i = 1, 90 do
    local name, val = debug.getupvalue(F.M.evaluator_squad_combat.evaluate, i)
    if not name then break end
    if name == "FIGHT" then return val end
  end
end)()
local ROLES_M = (function()
  for i = 1, 90 do
    local name, val = debug.getupvalue(F.M.get_role, i)
    if not name then break end
    if name == "roles" then return val end
  end
end)()

case("C1: ordinary narrow 0.9m brick window keeps fire open while exposed wall corner stays guarded", function()
  local n, e, _, _ = setup_window()
  F.native_rays(true)
  -- Enable roof ceiling above shooter at (serial, 0) so tactics.indoor(pos) == true even when st.kind == "open"
  local orig_cover_pick = level.ray_pick_cover
  local orig_vis_pick = level.ray_vision_transparency
  F.roofs({{serial - 3, -3, serial + 3, 3, 2.8}})
  level.ray_pick_cover = function(from, direction, range)
    local d = orig_cover_pick(from, direction, range)
    if direction.y > 0.5 and from.x >= serial - 3 and from.x <= serial + 3 and from.z >= -3 and from.z <= 3 then
      local t = (2.8 - from.y) / direction.y
      if t > 0 and t * direction:magnitude() <= range then
        local rd = t * direction:magnitude()
        if d < 0 or rd < d then d = rd end
      end
    end
    return d
  end
  level.ray_vision_transparency = function(from, direction, range)
    return orig_vis_pick(from, direction, range)
  end

  local ok_c1, err_c1 = pcall(function()
    -- 0.9m-wide brick window at z=1.2m (sill=1.0m, full 2.5m brick jambs x <= -0.45 and x >= +0.45)
    -- plus side & back room walls so tactics.indoor(pos) == true cleanly.
    -- Shooter slightly off-center/diagonal (enemy at x+4, z=20): old +-11 deg wide fan hits jambs!
    walls({
      {serial - 5, 1.2, serial - 0.45, 1.2, 2.5},
      {serial - 0.45, 1.2, serial + 0.45, 1.2, 1.0},
      {serial + 0.45, 1.2, serial + 5, 1.2, 2.5},
      {serial - 3, -3, serial - 3, 1.2, 2.5},
      {serial + 3, -3, serial + 3, 1.2, 2.5},
      {serial - 3, -3, serial + 3, -3, 2.5},
    })
    e.pos = F.vec(serial + 4.0, 20)
    n.can_see = true
    Q.observe(n, e, F.time())

    assert(not FIGHT_M.muzzle_clear(n:position(), e:position(), true),
      "precondition: legacy wide +-11 deg muzzle_clear clips 0.9m window jambs")
    assert(FIGHT_M.window_aperture(n:position(), e:position(), "open", true) == true,
      "window_aperture must recognize indoor sill / twin-jamb window even if st.kind=='open'")
    assert(FIGHT_M.window_fire_clear(n:position(), e:position(), true, true) == true,
      "window_fire_clear must clear narrow 0.9m brick window opening")

    local sc = F.scheme(n)
    sc.st.active = true
    sc.st.at_cover = true
    sc.st.vid = n:level_vertex_id()
    sc.st.anchor = sc.st.vid
    sc.st.kind = "open"
    sc.st.fire_stand = true
    ROLES_M[n:id()] = {role = "hold", anchor = sc.st.vid, target_id = e:id(), expire = F.time() + 12000}
    sc.act:execute()
    assert(n.state == "threat_fire", "indoor window shooter must fire (threat_fire), got " .. tostring(n.state))

    -- Contrast: open single-sided wall corner right beside shooter (fresh serial cell, no sill/roof/opposite jamb):
    F.roofs({})
    local n2, e2 = setup_window()
    walls({{serial - 5, 1.0, serial + 0.15, 1.0, 2.5}})
    e2.pos = F.vec(serial + 4.0, 20)
    assert(FIGHT_M.window_aperture(n2:position(), e2:position(), "corner", true) == false,
      "single-sided corner must NOT be classified as a window aperture")
    assert(not FIGHT_M.window_fire_clear(n2:position(), e2:position(), true, false),
      "single-sided close wall edge must still fail wide muzzle_clear")
  end)
  F.roofs({})
  level.ray_pick_cover = orig_cover_pick
  level.ray_vision_transparency = orig_vis_pick
  assert(ok_c1, err_c1)
end)

case("C2: tall 1.32m windowsill uses standing eye/head line (1.52m -> +1.55m) and promotes crouched window shooter", function()
  local n, e, _, _ = setup_window()
  F.native_rays(true)
  -- Sill = 1.32m (blocks 1.4m -> 1.2m downward chest ray at z=1.2m, since 1.4 - 0.16*(1.2/12) < 1.32,Wait: put enemy lower at d=8m!)
  walls({{serial - 5, 1.2, serial + 5, 1.2, 1.32}})
  e.pos = F.vec(serial, 8.0)
  e.pos.y = -0.4 -- lower outside ground so downward chest ray (1.4 -> 0.8) crosses z=1.2 below 1.32m, head (1.52 -> 1.15) clears!
  n.can_see = true
  Q.observe(n, e, F.time())

  assert(not FIGHT_M.muzzle_clear(n:position(), e:position(), true, 1.2, true),
    "precondition: 1.32m sill blocks 1.4m->chest ray to lower exterior ground")
  assert(FIGHT_M.window_fire_clear(n:position(), e:position(), true, true) == true,
    "standing eye/head line (1.52m -> +1.55m) must clear 1.32m sill")

  -- Part 1: st.kind='window' fires standing (threat_fire) over 1.32m sill even when chest ray is blocked!
  local sc = F.scheme(n)
  sc.st.active = true
  sc.st.at_cover = true
  sc.st.vid = n:level_vertex_id()
  sc.st.anchor = sc.st.vid
  sc.st.kind = "window"
  sc.st.fire_stand = false
  ROLES_M[n:id()] = {role = "hold", anchor = sc.st.vid, target_id = e:id(), expire = F.time() + 12000}
  sc.act:execute()
  assert(n.state == "threat_fire", "tall windowsill window shot must enter standing threat_fire, got " .. tostring(n.state))

  -- Part 2: crouched st.kind='open' indoors against 1.32m sill promotes sc.st.fire_stand = true and enters threat_fire!
  local n2, e2 = setup_window()
  local orig_cover_pick = level.ray_pick_cover
  F.roofs({{serial - 3, -3, serial + 3, 3, 2.8}})
  level.ray_pick_cover = function(from, direction, range)
    local d = orig_cover_pick(from, direction, range)
    if direction.y > 0.5 and from.x >= serial - 3 and from.x <= serial + 3 and from.z >= -3 and from.z <= 3 then
      local t = (2.8 - from.y) / direction.y
      if t > 0 and t * direction:magnitude() <= range then
        local rd = t * direction:magnitude()
        if d < 0 or rd < d then d = rd end
      end
    end
    return d
  end
  local ok_p2, err_p2 = pcall(function()
    walls({{serial - 5, 1.2, serial + 5, 1.2, 1.32}})
    e2.pos = F.vec(serial, 8.0)
    e2.pos.y = -0.4
    n2.can_see = true
    n2.body_state = function() return move.crouch end
    Q.observe(n2, e2, F.time())
    local sc2 = F.scheme(n2)
    sc2.st.active = true
    sc2.st.at_cover = true
    sc2.st.vid = n2:level_vertex_id()
    sc2.st.anchor = sc2.st.vid
    sc2.st.enemy_id = e2:id()
    sc2.st.check_at = F.time() + 5000
    sc2.st.kind = "open"
    sc2.st.fire_stand = false
    ROLES_M[n2:id()] = {role = "hold", anchor = sc2.st.vid, target_id = e2:id(), service_post = true, expire = F.time() + 12000}
    sc2.act:execute()
    assert(sc2.st.fire_stand == true, "blocked crouch at tall sill must promote st.fire_stand = true")
    assert(n2.state == "threat_fire", "tall windowsill open-kind standing shot must enter threat_fire, got " .. tostring(n2.state))
  end)
  F.roofs({})
  level.ray_pick_cover = orig_cover_pick
  assert(ok_p2, err_p2)
end)

case("C3: SmartCover laterally centers right-hand loophole_2 barrel in narrow window and declines unshootable slit/tall sill", function()
  -- 0.90m window biased to the right side of fighter so center (x=0) puts right-hand barrel (x=-0.16 in facing +Z)
  -- or mirrored: in facing=(0,0,1), lateral(facing, -1) is (+1,0,0)! Wait: (-fz*-1, 0, fx*-1) = (0,0,0)? Wait: lateral({0,0,1}, -1) = (-1* -1, 0, 0) = (+1, 0, 0).
  -- Let's put right jamb close enough at +0.10m from center (x - 0.80 .. x + 0.10 opening of 0.90m!)
  -- At spot (serial, 0): barrel is at x = serial + 0.16 -> hits right jamb at x >= serial + 0.10!
  -- Lateral shift -0.25m moves fighter to serial - 0.25: barrel is at x = serial - 0.09 -> inside [serial-0.80, serial+0.10] opening!
  local n, e, r, st = setup_window()
  walls({
    {serial - 5, 1.0, serial - 0.80, 1.0, 2.5},
    {serial - 0.80, 1.0, serial + 0.10, 1.0, 0.95},
    {serial + 0.10, 1.0, serial + 5, 1.0, 2.5},
  })
  assert(step_cover(n, e, r, st) and SC.owns(n:id()),
    "SmartCover must laterally shift -0.25m to keep right-offset rifle barrel inside narrow window opening")
  local se = se_smart_cover.registered_smartcovers[n._destination]
  assert(se and se.position.x < serial - 0.15,
    "expected -0.25m shift away from right jamb, got dx=" .. tostring(se and (se.position.x - serial)))

  -- Narrow 0.30m firing slit blocking both shifted positions & barrel -> cleanly declines SmartCover
  local n2, e2, r2, st2 = setup_window()
  walls({
    {serial - 5, 1.0, serial - 0.15, 1.0, 2.5},
    {serial - 0.15, 1.0, serial + 0.15, 1.0, 0.95},
    {serial + 0.15, 1.0, serial + 5, 1.0, 2.5},
  })
  assert(not step_cover(n2, e2, r2, st2) and not SC.owns(n2:id()),
    "0.30m narrow slit blocking loophole_2 rifle barrel must decline SmartCover instead of shooting into brick")

  -- Tall 1.42m windowsill above loophole_2 upper/bore height (1.35m/1.38m) -> declines SmartCover cleanly (handled by ordinary standing)
  local n3, e3, r3, st3 = setup_window()
  walls({{serial - 5, 1.0, serial + 5, 1.0, 1.42}})
  assert(not step_cover(n3, e3, r3, st3) and not SC.owns(n3:id()),
    "1.42m sill blocking loophole_2 upper/bore (1.35m/1.38m) must decline SmartCover")
end)

case("C4: SmartCover live enemy strafe putting right-offset barrel into brick jamb halts fire and exits cleanly", function()
  local old_object = _G.object
  _G.object = _G.object or {idle = 1, fire1 = 2}
  local n, e, r, st = setup_window()
  local stop_calls = {}
  n.set_item = function(_, act, item) stop_calls[#stop_calls + 1] = {act, item} end
  -- Window opening: x in [serial - 0.80, serial + 0.30]; fighter enters straight ahead (z=40)
  walls({
    {serial - 5, 1.0, serial - 0.80, 1.0, 2.5},
    {serial - 0.80, 1.0, serial + 0.30, 1.0, 0.95},
    {serial + 0.30, 1.0, serial + 5, 1.0, 2.5},
  })
  assert(step_cover(n, e, r, st) and n._command == "fire")

  -- Enemy strafes right inside native FOV, just far enough (+X) that centerline low_muzzle (x=0 -> z=1 at x=0.22)
  -- would barely clear x=0.30, while right-offset barrel (x=+0.16 at z=0.22 -> at z=1 crosses x>0.30!) hits right jamb!
  n.gun_state = 12
  e.pos = F.vec(serial + 8.0, 40) -- ray from (0, 0.15) to (8, 40): at z=1.0, x ~ 0.17 (clear); ray from (+0.16, 0.22) at z=1.0, x ~ 0.32 (> 0.30 jamb!)
  r.enemy_pos = e:position()
  local ok_c4, err_c4 = pcall(function()
    step_cover(n, e, r, st, 250)
    assert(n._command == "idle",
      "SmartCover must stop firing immediately when right-offset barrel hits window jamb (got " .. tostring(n._command) .. ")")
    assert(#stop_calls >= 1 and stop_calls[#stop_calls][1] == _G.object.idle,
      "SmartCover selector must issue set_item(object.idle, wpn) when barrel is jamb-blocked")

    -- After 2.5s blocked_limit, cleanly releases SmartCover back to ordinary combat
    for _ = 1, 12 do
      if not SC.owns(n:id()) then break end
      step_cover(n, e, r, st, 250)
    end
    assert(not SC.owns(n:id()), "jamb-blocked SmartCover must exit cleanly after 2.5s blocked_limit")
  end)
  _G.object = old_object
  assert(ok_c4, err_c4)
end)

case("C5: SmartCover entry passes chest vector when feet outside 3D cone and lifts target to +1.55m head when sees==true", function()
  -- Part 1: Entry with feet outside 3D loophole FOV (2nd-floor window) passes chest vector immediately on entry
  local n, e, r, st = setup_window()
  n.entry_animation = true
  n._fov_fn = function(pos) return pos.y >= 1.0 end
  assert(step_cover(n, e, r, st) and SC.owns(n:id()))
  assert(not rawequal(n._target, e) and type(n._target.y) == "number" and n._target.y >= 1.0,
    "initial SmartCover entry target must pass chest vector when feet are below 3D loophole cone")

  -- Part 2: Once entered with sees==true, chest parapet 1.30m + head +1.55m clear -> target MUST lift to +1.55m (even with sees==true!)
  local n2, e2, r2, st2 = setup_window()
  assert(step_cover(n2, e2, r2, st2) and n2._command == "fire")
  walls({{serial - 5, 1, serial + 5, 1, 1.0}, {serial - 5, 38, serial + 5, 38, 1.30}})
  n2.can_see = true -- shooter still sees enemy's upper body/head!
  assert(step_cover(n2, e2, r2, st2, 250))
  assert(n2._command == "fire", "head-clear enemy with sees==true must stay in fire")
  assert(not rawequal(n2._target, e2) and type(n2._target.y) == "number" and math.abs(n2._target.y - 1.55) < 0.05,
    "even when sees==true, blocked chest + clear head must aim at +1.55m head vector instead of raw enemy object")
end)

print("ALL SMART COVER FIRE CHECKS PASSED (" .. passed .. " cases)")

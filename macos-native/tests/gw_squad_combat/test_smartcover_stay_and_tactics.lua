-- Regression & unit tests for:
--   1. gw_smart_cover.script & gw_smart_cover_profiles.script:
--      - reload/duck pause for no_fire_ms & no_sight_ms (even under storm_push 3.5s wait)
--      - enemy-duck behind enemy cover vs near-muzzle brick jamb block distinction
--      - 9m anchor-keep tolerance (aligned with gw_squad_combat 10m keep radius)
--      - proven-cover out-of-cone 1.8s grace vs immediate 90-deg flank release
--      - extended holds() last_round windows & widened 90-deg low_block/tree FOV
--      - FPS optimizations: cheap low_wall before 25-ray room(), 1/frame seat_near budget, dedup low_aim_clear
--   2. gw_squad_tactics.script:
--      - on_hear gating wall_blocks_threat on (impact or aimed or direct_aim) and not sees_who, returning 5th wall_blocked value
--      - stale o.wounded = true recovery via live IsWounded(e) in assign/threat_positions and clear on on_hear/on_hit
--      - crowded safe_lane backstop allowing encircling allies while preserving straight-line 77m backstop safety
--   3. gw_squad_combat.ltx:
--      - small-point defense radii (defense_leash = 32, defense_perimeter = 22) with unchanged base radii (55 / 40)
--
-- Usage:
--   SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/test_smartcover_stay_and_tactics.lua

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
-- Shared SmartCover test harness (matches test_smart_cover_fire.lua)
-- ============================================================================
local active_gvid = 1
function game_graph()
  return {vertex = function(_, gvid)
    return {level_id = function() return gvid == 1 and 1 or gvid end}
  end}
end
function level.name() return "k00_marsh" end

local scene_walls, servers, clients, released = {}, {}, {}, {}
local next_id = 70000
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
local cover_ray_count = 0
function level.ray_pick_cover(from, direction, range)
  cover_ray_count = cover_ray_count + 1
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

local serial = 350000
local function setup_window(options)
  SC.reset(); F.reset(); walls({}); servers, clients, released = {}, {}, {}
  se_smart_cover.registered_smartcovers = {}
  db.storage, db.used_level_vertex_ids = {}, {}
  serial = serial + 200
  local _, men = F.squad("sc_stay", serial, 0, 1, 1)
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
  walls({{serial - 5, 1, serial + 5, 1, 1.0}})
  local cfg = options or {}
  SC.configure({
    r_bool_ex = function(_, _, k, def) if cfg[k] ~= nil then return cfg[k] end; return def end,
    r_float_ex = function(_, _, k) return cfg[k] end,
  })
  Q.reset()
  Q.observe(n, e, F.time())
  local r = {role = cfg.role or "hold", anchor = n:level_vertex_id(), expire = F.time() + 12000, enemy_pos = e:position()}
  local st = {vid = n:level_vertex_id(), kind = "window", at_cover = true, storm_push = cfg.storm_push}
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

-- ============================================================================
-- Group 1: SmartCover sustained stay & FPS optimizations
-- ============================================================================
case("SC1: reload and planned duck behind windowsill pause no_sight_ms and no_fire_ms (even under 3.5s storm_push wait)", function()
  local n, e, r, st = setup_window({role = "cover", storm_push = true})
  assert(step_cover(n, e, r, st) and SC.owns(n:id()) and n._command == "fire")
  for _ = 1, 3 do n.ammo[1] = n.ammo[1] - 1; assert(step_cover(n, e, r, st, 250)) end

  -- 4.5s reload crouched behind windowsill (can_see = false, stale memory, > 3.5s storm_push wait!)
  n.can_see = false
  n.mem_at = F.time() - 20000
  n.gun_state = 14
  for i = 1, 18 do
    assert(step_cover(n, e, r, st, 250), "4.5s reload behind windowsill must not evict SmartCover at tick " .. i)
    assert(SC.owns(n:id()), "must keep SmartCover ownership during reload")
  end

  -- Reload completes -> rises cleanly into fire without tripping no_sight or no_fire during rise
  n.gun_state = 1
  n.ammo[1] = 30
  for i = 1, 4 do
    assert(step_cover(n, e, r, st, 250), "rise after reload must pause timers at tick " .. i)
    assert(SC.owns(n:id()))
  end
  assert(n._command == "fire", "must target fire after reload completes")

  -- Planned hit-duck behind windowsill (can_see = false, >1.3s duck) must NOT evict under 3.5s wait and rises into fire
  st.hit = F.time() + 1
  assert(step_cover(n, e, r, st, 250) and n._command == "idle")
  local rose = false
  for i = 1, 12 do
    assert(step_cover(n, e, r, st, 250), "planned duck + rise must not evict SmartCover at tick " .. i)
    assert(SC.owns(n:id()))
    if n._command ~= "idle" then
      assert(n._command == "fire", "must rise directly into fire after planned duck, got " .. tostring(n._command))
      rose = true
      break
    end
  end
  assert(rose, "must rise back up after planned duck")
end)

case("SC2: enemy ducking behind own cover keeps SmartCover while near-muzzle jamb block exits after 2.5s", function()
  -- Part A: Enemy at z=40 ducks behind own 1.65m parapet at z=38 (not sees)
  local n, e, r, st = setup_window()
  assert(step_cover(n, e, r, st) and SC.owns(n:id()) and n._command == "fire")
  for _ = 1, 3 do n.ammo[1] = n.ammo[1] - 1; assert(step_cover(n, e, r, st, 250)) end
  local orig_cover = n._destination

  walls({{serial - 5, 1, serial + 5, 1, 1.0}, {serial - 5, 38, serial + 5, 38, 1.65}})
  n.can_see = false
  -- Hold for 4.5s (> old 2.5s blocked_limit!): must NOT ban cover for 30s!
  for i = 1, 18 do
    assert(step_cover(n, e, r, st, 250), "enemy ducking behind own cover must not trigger 2.5s ban at tick " .. i)
    assert(SC.owns(n:id()) and n._destination == orig_cover)
    assert(n._command == "idle", "must hold idle instead of shooting into enemy cover")
  end

  -- Enemy pops back up -> shooter immediately resumes fire in the SAME cover
  walls({{serial - 5, 1, serial + 5, 1, 1.0}})
  n.can_see = true
  assert(step_cover(n, e, r, st, 250) and SC.owns(n:id()) and n._destination == orig_cover and n._command == "fire",
    "must resume fire in the same SmartCover when enemy re-emerges")

  -- Part B: Near-muzzle brick jamb obstruction at z=1.0 still exits at 2.5s
  local n2, e2, r2, st2 = setup_window()
  walls({
    {serial - 5, 1.0, serial - 0.80, 1.0, 2.5},
    {serial - 0.80, 1.0, serial + 0.30, 1.0, 0.95},
    {serial + 0.30, 1.0, serial + 5, 1.0, 2.5},
  })
  assert(step_cover(n2, e2, r2, st2) and SC.owns(n2:id()) and n2._command == "fire")
  e2.pos = F.vec(serial + 8.0, 40) -- right-offset barrel clips jamb at z=1.0
  r2.enemy_pos = e2:position()
  local exited = false
  for _ = 1, 12 do
    if not step_cover(n2, e2, r2, st2, 250) then exited = true; break end
  end
  assert(exited and not SC.owns(n2:id()), "persistent near-muzzle brick jamb block must still exit at 2.5s")
end)

case("SC3: 9m anchor-keep tolerance matches gw_squad_combat 10m keep; proven cover has 1.8s out-of-cone grace vs 90-deg flank", function()
  local n, e, r, st = setup_window({animated_cover_radius = 8})
  assert(step_cover(n, e, r, st) and SC.owns(n:id()))
  for _ = 1, 3 do n.ammo[1] = n.ammo[1] - 1; assert(step_cover(n, e, r, st, 250)) end
  local orig_cover = n._destination

  -- 9.0m anchor shift (> old 8m C.radius, <= 10m gw_squad_combat keep radius) must keep SmartCover!
  r.anchor = level.vertex_id(F.vec(serial + 9, 0))
  assert(step_cover(n, e, r, st, 250) and SC.owns(n:id()) and n._destination == orig_cover,
    "9m anchor shift must keep SmartCover instead of dropping into ordinary pose at same cover")

  -- Reset anchor nearby, test brief 350ms out-of-cone grace at >=14m for proven cover (still in front, dot > 0.1)
  r.anchor = level.vertex_id(F.vec(serial, 0))
  n._fov_fn = function() return false end
  assert(SC.holds(n, e, e:position(), F.time()), "proven cover holds during brief 350ms out-of-cone grace")
  assert(step_cover(n, e, r, st, 250) and SC.owns(n:id()), "proven cover stays during brief out-of-cone tick 1 (<350ms)")
  assert(n._command == "idle", "must hold idle (no out-of-cone fire) during grace")
  -- Enemy re-enters cone before 350ms -> resumes fire seamlessly
  n._fov_fn = nil
  assert(step_cover(n, e, r, st, 250) and SC.owns(n:id()) and n._command == "fire",
    "returning to cone within 350ms grace must resume fire without exit or ban")

  -- Enemy leaves cone for >= 350ms -> cleanly releases (without 30s ban)
  n._fov_fn = function() return false end
  local left_grace = false
  for _ = 1, 4 do
    if not step_cover(n, e, r, st, 250) then left_grace = true; break end
  end
  assert(left_grace and not SC.owns(n:id()), "sustained >=350ms out-of-cone must release SmartCover")
  n._fov_fn = nil

  -- 90-degree flank on proven cover releases IMMEDIATELY (no 1.8s grace!)
  local n2, e2, r2, st2 = setup_window({animated_cover_radius = 8})
  assert(step_cover(n2, e2, r2, st2) and SC.owns(n2:id()))
  for _ = 1, 3 do n2.ammo[1] = n2.ammo[1] - 1; assert(step_cover(n2, e2, r2, st2, 250)) end
  e2.pos = F.vec(serial + 40, 0) -- 90 deg flank (dot == 0)
  assert(not SC.holds(n2, e2, e2:position(), F.time()), "90-deg flank must drop holds() immediately")
  assert(not step_cover(n2, e2, r2, st2, 250) and not SC.owns(n2:id()),
    "90-deg flank must exit SmartCover immediately")

  -- 12m anchor shift (> 10m) still releases cleanly
  local n3, e3, r3, st3 = setup_window({animated_cover_radius = 8})
  assert(step_cover(n3, e3, r3, st3) and SC.owns(n3:id()))
  r3.anchor = level.vertex_id(F.vec(serial + 12, 0))
  assert(not step_cover(n3, e3, r3, st3, 250) and not SC.owns(n3:id()),
    "12m anchor shift (>10m) must still release SmartCover")
end)

case("SC4: widened 90-deg low_block/tree profiles and extended holds() last_round patience", function()
  local defs = smart_covers.descriptions
  assert(defs.gw_tactical_low_block.loopholes[1].fov == 90, "low_block fov must be 90")
  assert(defs.gw_tactical_tree_left.loopholes[1].fov == 90, "tree_left fov must be 90")
  assert(defs.gw_tactical_tree_right.loopholes[1].fov == 90, "tree_right fov must be 90")
  assert(defs.gw_tactical_low.loopholes[1].fov == 92, "low wall fov stays 92")

  -- Defender hold lasts 11s since last_round (and 15s while reloading)
  local n, e, r, st = setup_window({role = "hold"})
  assert(step_cover(n, e, r, st) and SC.owns(n:id()))
  for _ = 1, 3 do n.ammo[1] = n.ammo[1] - 1; assert(step_cover(n, e, r, st, 250)) end
  F.advance(11000)
  assert(SC.holds(n, e, e:position(), F.time()), "active defender holds SmartCover across 11s lull (<12s)")
  n.gun_state = 14
  F.advance(4000) -- 15s total while reloading
  assert(SC.holds(n, e, e:position(), F.time()), "reloading defender holds SmartCover at 15s (<16s)")
  n.gun_state = 1
  assert(not SC.holds(n, e, e:position(), F.time()), "non-reloading defender drops hold at 15s (>=12s)")

  -- Active assault coverer retains active_fire (16s dwell) across 9s lull (old 6.5s snapped back to 6s!)
  local n2, e2, r2, st2 = setup_window({role = "cover", smart_cover_assault_dwell_ms = 6000, smart_cover_assault_fire_dwell_ms = 16000})
  assert(step_cover(n2, e2, r2, st2) and SC.owns(n2:id()))
  for _ = 1, 3 do n2.ammo[1] = n2.ammo[1] - 1; assert(step_cover(n2, e2, r2, st2, 250)) end
  F.advance(9000) -- 9.75s arrived, 9.0s since last_round (<10s active_fire window!)
  assert(SC.holds(n2, e2, e2:position(), F.time()), "assault coverer must keep 16s active_fire dwell across 9s lull")
end)

case("SC5: FPS optimizations — cheap low_wall before 25-ray room() and 1/frame seat_near budget", function()
  -- Part A: Open ground (no low wall) must NOT spend 25 rays on room()
  local n, e, _, _ = setup_window()
  walls({})
  cover_ray_count = 0
  local desc = SC.geometry(n:position(), e:position(), "window")
  assert(desc == nil, "open ground has no low wall")
  assert(cover_ray_count <= 4,
    "geometry('window') without low wall must skip 25-ray room(), cast only " .. cover_ray_count .. " rays")

  -- Part B: seat_near is capped at 1 call per frame via C.sel_frame without poisoning seat_miss
  SC.reset(); F.reset(); servers, clients, released = {}, {}, {}
  se_smart_cover.registered_smartcovers = {}
  db.storage, db.used_level_vertex_ids = {}, {}
  serial = serial + 200
  local _, men = F.squad("sc_budget", serial, 0, 2, 1)
  local _, foes = F.enemies(serial, 45, 1)
  F.engage(men, foes)
  local a, b, foe = men[1], men[2], foes[1]
  a.gvid, b.gvid, foe.gvid = active_gvid, active_gvid, active_gvid
  b.pos = F.vec(serial + 8, 0)
  -- Low walls 4.5m ahead of both A and B (requires seat_near with explicit animated_seat_reach=5!)
  walls({{serial - 3, 4.5, serial + 3, 4.5, 1.0}, {serial + 5, 4.5, serial + 11, 4.5, 1.0}})
  SC.configure({r_bool_ex = function(_, _, _, d) return d end, r_float_ex = function(_, _, k) if k == "animated_seat_reach" then return 5 end return nil end})
  Q.reset(); Q.observe(a, foe, F.time()); Q.observe(b, foe, F.time())
  local ra = {role = "hold", anchor = a:level_vertex_id(), expire = F.time() + 12000, enemy_pos = foe:position()}
  local rb = {role = "hold", anchor = b:level_vertex_id(), expire = F.time() + 12000, enemy_pos = foe:position()}
  local sa = {vid = a:level_vertex_id(), kind = "window", at_cover = true}
  local sb = {vid = b:level_vertex_id(), kind = "window", at_cover = true}

  local cur_frame = 900
  local orig_device = _G.device
  _G.device = function() return {frame = cur_frame} end
  local ok_b, err_b = pcall(function()
    local tg = F.time()
    assert(SC.step(a, ra, foe, foe:position(), tg, sa) == true, "1st NPC uses the frame's 1 seat_near slot")
    assert(SC.step(b, rb, foe, foe:position(), tg, sb) == false, "2nd NPC on same frame is deferred by 1/frame seat_near budget")
    local retry_at = db.storage[b:id()].gw_animated_try_at
    assert(retry_at == tg + 120, "deferred NPC must retry in 120ms (got " .. tostring(retry_at and (retry_at - tg)) .. ")")

    -- Next frame + 600ms (past 500ms spawn throttle & 120ms retry): B succeeds (seat_miss was NOT poisoned!)
    cur_frame = 901
    F.advance(600)
    assert(SC.step(b, rb, foe, foe:position(), F.time(), sb) == true,
      "2nd NPC must succeed on next frame after 1/frame seat_near defer")
  end)
  _G.device = orig_device
  assert(ok_b, err_b)
end)

-- ============================================================================
-- Group 2: gw_squad_tactics.script (on_hear dedup, stale wounded, safe_lane)
-- ============================================================================
case("T1: on_hear skips wall_blocks_threat on non-aimed/reload/distant sounds and returns 5th wall_blocked value", function()
  F.reset(); Q.reset(); walls({})
  serial = serial + 200
  local _, men = F.squad("hear_l", serial, 0, 1, 1)
  local _, foes = F.enemies(serial, 40, 1)
  local listener, shooter = men[1], foes[1]
  F.engage(men, foes)

  local wbt_calls = 0
  local wbt_ret = false
  local orig_gsc = F.M.gw_squad_tactics.gw_squad_combat
  F.M.gw_squad_tactics.gw_squad_combat = {
    wall_blocks_threat = function()
      wbt_calls = wbt_calls + 1
      return wbt_ret
    end,
  }
  local ok_t1, err_t1 = pcall(function()
    -- 1. Non-aimed ambient shot (shooter facing 90 deg sideways, listener doesn't see): 0 wall_blocks_threat calls, wb == nil
    listener.can_see = false
    shooter.direction = function() return vector():set(1, 0, 0) end
    wbt_calls = 0
    local who, impact, aimed, direct, wb = Q.on_hear(listener, shooter:id(), "WPN_shoot", 40 ^ 2, 1.0, shooter:position())
    assert(who == shooter and impact == false and aimed == false and direct == false and wb == nil,
      "ambient off-axis shot must return (who, false, false, false, nil)")
    assert(wbt_calls == 0, "ambient non-aimed shot must skip wall_blocks_threat, got " .. wbt_calls)

    -- 2. Reload sound (weapon_state == 14): 0 wall_blocks_threat calls, returns nil
    shooter.gun_state = 14
    shooter.direction = function() return vector():set(0, 0, -1) end
    wbt_calls = 0
    local w_rel = Q.on_hear(listener, shooter:id(), "WPN_shoot", 40 ^ 2, 1.0, shooter:position())
    assert(w_rel == nil and wbt_calls == 0, "reload sound must return nil with 0 wall_blocks_threat calls")
    shooter.gun_state = 1

    -- 3. Distant WPN_hit (12m > 8m non-assault): 0 wall_blocks_threat calls, returns nil
    wbt_calls = 0
    local w_far = Q.on_hear(listener, shooter:id(), "WPN_hit", 12 ^ 2, 1.0, F.vec(serial, 12))
    assert(w_far == nil and wbt_calls == 0, "distant WPN_hit must return nil with 0 wall_blocks_threat calls")

    -- 4. Visible aimed shot (sees_who == true): 0 wall_blocks_threat calls, wb == false
    listener.can_see = true
    wbt_calls = 0
    who, impact, aimed, direct, wb = Q.on_hear(listener, shooter:id(), "WPN_shoot", 40 ^ 2, 1.0, shooter:position())
    assert(who == shooter and aimed == true and direct == true and wb == false,
      "visible aimed shot must return wb == false")
    assert(wbt_calls == 0, "visible aimed shot must skip wall_blocks_threat, got " .. wbt_calls)

    -- 5. Unseen aimed shot with wall blocking: 1 call, returns (who, false, false, false, true)
    listener.can_see = false
    wbt_ret = true
    wbt_calls = 0
    who, impact, aimed, direct, wb = Q.on_hear(listener, shooter:id(), "WPN_shoot", 40 ^ 2, 1.0, shooter:position())
    assert(who == shooter and impact == false and aimed == false and direct == false and wb == true,
      "wall-blocked aimed shot must return (who, false, false, false, true)")
    assert(wbt_calls == 1, "unseen aimed shot must call wall_blocks_threat exactly once, got " .. wbt_calls)

    -- 6. Unseen aimed shot with clear path: 1 call, returns (who, false, true, true, false)
    wbt_ret = false
    wbt_calls = 0
    who, impact, aimed, direct, wb = Q.on_hear(listener, shooter:id(), "WPN_shoot", 40 ^ 2, 1.0, shooter:position())
    assert(who == shooter and impact == false and aimed == true and direct == true and wb == false,
      "clear unseen aimed shot must return (who, false, true, true, false)")
    assert(wbt_calls == 1, "clear unseen aimed shot must call wall_blocks_threat once, got " .. wbt_calls)

    -- 7. Unseen close WPN_hit with wall blocking: 1 call, returns (who, true, false, false, true)
    wbt_ret = true
    wbt_calls = 0
    who, impact, aimed, direct, wb = Q.on_hear(listener, shooter:id(), "WPN_hit", 4 ^ 2, 1.0, F.vec(serial, 4))
    assert(who == shooter and impact == true and aimed == false and direct == false and wb == true,
      "wall-blocked impact must return (who, true, false, false, true)")
    assert(wbt_calls == 1, "unseen impact must call wall_blocks_threat once, got " .. wbt_calls)
  end)
  F.M.gw_squad_tactics.gw_squad_combat = orig_gsc
  assert(ok_t1, err_t1)
end)

case("T2: stale o.wounded = true recovers live in assign()/threat_positions() and clears on on_hear/on_hit", function()
  F.reset(); Q.reset(); walls({})
  serial = serial + 200
  local _, men = F.squad("wnd_sq", serial, 0, 2, 1)
  local _, foes = F.enemies(serial, 30, 1)
  local f1, f2, e = men[1], men[2], foes[1]
  F.engage(men, foes)
  local eset = {[e:id()] = true}

  -- Enemy observed lying wounded -> excluded from assign & threat_positions
  e.lying = true
  Q.observe(f1, e, F.time())
  Q.note_down(e:id(), F.time())
  assert(Q.downed()[e:id()] ~= nil, "downed table records wounded enemy")
  local dec1 = Q.begin_decision(F.time())
  assert(Q.assign(men, eset, F.time(), dec1)[1] == nil, "lying wounded enemy is excluded from assign()")
  assert(#Q.threat_positions(men, eset, F.time(), dec1) == 0, "lying wounded enemy is excluded from threat_positions()")

  -- Enemy heals out of sight (o.wounded is still stale true!) -> live IsWounded(e) recovers assign & threat_positions!
  f1.can_see, f2.can_see = false, false
  e.lying = false
  F.advance(2000)
  local dec2 = Q.begin_decision(F.time())
  local assigned = Q.assign(men, eset, F.time(), dec2)
  assert(assigned[1] == e and assigned[2] == e,
    "healed enemy must be targeted immediately in assign() despite stale o.wounded = true")
  assert(#Q.threat_positions(men, eset, F.time(), dec2) == 1,
    "healed enemy must be reported in threat_positions() despite stale o.wounded = true")

  -- Re-seed stale o.wounded = true & down[e:id()], then healed enemy fires -> on_hear clears down & o.wounded
  f1.can_see = true
  e.lying = true
  Q.observe(f1, e, F.time())
  Q.note_down(e:id(), F.time())
  f1.can_see = false
  e.lying = false
  e.direction = function() return vector():set(0, 0, -1) end
  Q.on_hear(f1, e:id(), "WPN_shoot", 30 ^ 2, 1.0, e:position())
  assert(Q.downed()[e:id()] == nil, "on_hear must clear downed entry when enemy shoots")
  -- Verify observed[e:id()] entry had o.wounded cleared to false
  local obs_tbl
  for i = 1, 60 do
    local nm, val = debug.getupvalue(Q.observe, i)
    if not nm then break end
    if nm == "observed" then obs_tbl = val; break end
  end
  assert(obs_tbl and obs_tbl[e:id()] and obs_tbl[e:id()][f1:id()].wounded == false,
    "on_hear must clear stale o.wounded = false when enemy shoots")

  -- Same for on_hit
  f1.can_see = true
  e.lying = true
  Q.observe(f1, e, F.time())
  Q.note_down(e:id(), F.time())
  f1.can_see = false
  e.lying = false
  Q.on_hit(f1, e, F.time())
  assert(Q.downed()[e:id()] == nil and obs_tbl[e:id()][f1:id()].wounded == false,
    "on_hit must clear stale o.wounded and downed entry when enemy hits")
end)

case("T3: crowded safe_lane backstop frees encircling allies while preserving 77m straight-line backstop safety", function()
  F.reset(); Q.reset(); walls({})
  local old_ray_vis = level.ray_vision_transparency
  level.ray_vision_transparency = function() return 1.0 end
  local ok_t3, err_t3 = pcall(function()
    serial = serial + 200
    local _, men = F.squad("encircle", serial, 0, 2, 1)
    local shooter, ally = men[1], men[2]
    shooter.pos = F.vec(serial, 0)

    -- Encircling teammates 4-6m off-axis behind 25m target (previously blocked by 1.0 + along * 0.075!)
    for _, pt in ipairs({{4.0, 45}, {5.0, 60}, {6.0, 75}}) do
      ally.pos = F.vec(serial + pt[1], pt[2])
      F.advance(250)
      Q.track(ally, F.time(), true)
      assert(Q.safe_lane(shooter, F.vec(serial, 25), F.time()) == true,
        string.format("encircling ally at perp=%.1fm, along=%.1fm behind 25m target must allow fire", pt[1], pt[2]))
    end

    -- Straight-line 77m pincer backstop MUST STILL BLOCK (exact test_ai_fixes_20261122 7s geometry)
    shooter.pos = F.vec(142.80, 39.20)
    ally.pos = F.vec(210.14, 76.50)
    F.advance(250)
    Q.track(ally, F.time(), true)
    assert(Q.safe_lane(shooter, F.vec(169.68, 54.04), F.time()) == false,
      "straight-line 77m pincer backstop behind 31m target MUST still block fire")

    -- Close-to-axis backstop at along=26.85m, perp=2.87m behind 14.85m target MUST still block
    shooter.pos = F.vec(serial, 0)
    ally.pos = F.vec(serial + 2.87, 26.85)
    F.advance(250)
    Q.track(ally, F.time(), true)
    assert(Q.safe_lane(shooter, F.vec(serial, 14.85), F.time()) == false,
      "close-to-axis backstop (along=26.85, perp=2.87) MUST still block")

    -- Front ally between shooter and target MUST still block
    ally.pos = F.vec(serial + 0.4, 10)
    F.advance(250)
    Q.track(ally, F.time(), true)
    assert(Q.safe_lane(shooter, F.vec(serial, 25), F.time()) == false,
      "ally between shooter and target MUST still block")
  end)
  level.ray_vision_transparency = old_ray_vis
  assert(ok_t3, err_t3)
end)

-- ============================================================================
-- Group 3: gw_squad_combat.ltx small-point vs base defense radii
-- ============================================================================
case("L1: gw_squad_combat.ltx tightens non-base defense radii (32/22) and keeps base radii (55/40)", function()
  local fh = assert(io.open(arg[2], "rb"))
  local text = fh:read("*all")
  fh:close()
  local function read_num(key)
    local v = text:match("\n" .. key .. "%s*=%s*([%d%.]+)")
    return v and tonumber(v) or nil
  end
  assert(read_num("defense_leash") == 32, "defense_leash must be 32, got " .. tostring(read_num("defense_leash")))
  assert(read_num("defense_base_leash") == 55, "defense_base_leash must stay 55, got " .. tostring(read_num("defense_base_leash")))
  assert(read_num("defense_perimeter") == 22, "defense_perimeter must be 22, got " .. tostring(read_num("defense_perimeter")))
  assert(read_num("defense_base_perimeter") == 40, "defense_base_perimeter must be 40, got " .. tostring(read_num("defense_base_perimeter")))
  assert(read_num("defense_line_radius") == 32, "defense_line_radius stays 32, got " .. tostring(read_num("defense_line_radius")))
end)

print("ALL SMARTCOVER STAY AND TACTICS CHECKS PASSED (" .. passed .. " cases)")

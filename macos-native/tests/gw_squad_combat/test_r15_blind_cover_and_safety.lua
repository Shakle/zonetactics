-- Round 15 Blind-Cover Retention, Safety Guards & Long Player Order Regression Tests
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_r15_blind_cover_and_safety.lua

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
local M, Q, SC, N = F.M, F.Q, F.SC, F.N

local function find_upvalue(root, name, seen)
  if root == nil then return nil end
  seen = seen or {}
  if seen[root] then return nil end
  seen[root] = true
  if type(root) == "function" then
    for i = 1, 80 do
      local n, v = debug.getupvalue(root, i)
      if not n then break end
      if n == name then return v end
      if type(v) == "function" or type(v) == "table" then
        local sub = find_upvalue(v, name, seen)
        if sub ~= nil then return sub end
      end
    end
  elseif type(root) == "table" then
    for _, v in pairs(root) do
      if type(v) == "function" or type(v) == "table" then
        local sub = find_upvalue(v, name, seen)
        if sub ~= nil then return sub end
      end
    end
  end
  return nil
end

local FIGHT = assert(find_upvalue(M.evaluator_squad_combat.evaluate, "FIGHT"), "FIGHT upvalue missing")
local roles_tbl = assert(find_upvalue(M.get_role, "roles"), "roles upvalue missing")
local hit_at_tbl = assert(find_upvalue(M.combat_active, "hit_at"), "hit_at upvalue missing")
local groups_tbl = assert(find_upvalue(M.combat_active, "groups"), "groups upvalue missing")
local update_squad_fn = assert(find_upvalue(M, "update_squad"), "update_squad upvalue missing")
local hold_anchor_fn = assert(find_upvalue(M, "hold_anchor"), "hold_anchor upvalue missing")
local assign_assault_fn = assert(find_upvalue(M, "assign_assault"), "assign_assault upvalue missing")
local assign_defense_fn = assert(find_upvalue(M, "assign_defense"), "assign_defense upvalue missing")
local sc_units = assert(find_upvalue(SC.owns, "units"), "SC units upvalue missing")

-- SmartCover packet / server / ray stubs (mirrors test_smart_cover_fire.lua Group B)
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
local function set_sc_walls(v) scene_walls = v; F.walls(v) end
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

local passed, serial = 0, 100000
local function case(name, fn)
  SC.reset(); F.reset(); Q.reset(); F.routes(nil); set_sc_walls({}); F.roofs({}); F.heights(nil); F.water({}); F.native_rays(true)
  servers, clients, released = {}, {}, {}
  se_smart_cover.registered_smartcovers = {}
  serial = serial + 3000
  fn(serial)
  F.native_rays(false); set_sc_walls({}); F.roofs({}); F.heights(nil); F.reset()
  passed = passed + 1
  print("PASS " .. name)
end

local function make_smart(x, z, faction, is_base, name)
  local id = F.fresh_id()
  F.smarts[id] = {
    id = id, is_smart = true, owning_faction = faction or "csky",
    position = F.vec(x, z), m_game_vertex_id = 1,
    m_level_vertex_id = level.vertex_id(F.vec(x, z)),
    props = is_base and {base = 1} or {territory = 1},
    name = function() return name or ("smart_" .. id) end,
  }
  F.board.smarts[id] = {squads = {}}
  return id, F.smarts[id]
end

-- ============================================================================
-- 1. r.routed only applies to role == "move" (never leaks to cover/hold)
-- ============================================================================
case("R15_1_routed_restricted_to_move_role", function(x)
  local sq, men = F.squad("routed_leak", x, 0, 3, 0)
  local _, foes = F.enemies(x, 35, 3)
  F.engage(men, foes)
  F.tick(men, 250)
  local g = groups_tbl[sq.id]
  assert(g ~= nil, "squad group must exist")
  g.routed = {
    [men[1]:id()] = {d = 40, until_at = F.time() + 120000},
    [men[2]:id()] = {d = 40, until_at = F.time() + 120000},
    [men[3]:id()] = {d = 40, until_at = F.time() + 120000},
  }
  -- Trigger outnumbered cover/hold via stronger foes on the next update_squad
  local _, extra = F.enemies(x + 4, 35, 3)
  for _, e in ipairs(extra) do foes[#foes + 1] = e end
  F.engage(men, foes)
  F.advance(1600)
  update_squad_fn(sq, F.time())
  local saw_non_move = false
  for _, n in ipairs(men) do
    local r = roles_tbl[n:id()]
    assert(r ~= nil, "role must exist")
    if r.role == "move" then
      assert(r.routed == true, "mover in g.routed must keep r.routed = true")
    else
      saw_non_move = true
      assert(r.routed == nil, "non-mover (" .. tostring(r.role) .. ") must NOT inherit r.routed")
    end
  end
  assert(saw_non_move, "expected at least one non-mover role in outnumbered test")
end)

-- ============================================================================
-- 2. blind_stall unlocks hold_anchor, keep, post_wait, cover_bound, waiting_for_line
--    with 25s st.bad ban while preserving working fighters at repos = 0
-- ============================================================================
case("R15_2_blind_stall_unlocks_and_working_fighter_stays_repos_0", function(x)
  -- 2a: Working window fighter over 12s stays at repos = 0 and st.no_sight_since == nil
  set_sc_walls({{x - 8, 2, x + 8, 2, 1.15}})
  local _, wmen = F.squad("work_win", x, 1, 1, 0)
  local _, wfoes = F.enemies(x, 32, 1)
  local wn, wfoe = wmen[1], wfoes[1]
  F.engage(wmen, wfoes)
  F.tick(wmen, 250)
  local wsc = F.scheme(wn)
  local wvid = wn:level_vertex_id()
  local repos_calls = 0
  local orig_reposition = wsc.act.reposition
  wsc.act.reposition = function(self, ...)
    repos_calls = repos_calls + 1
    return orig_reposition(self, ...)
  end
  roles_tbl[wn:id()] = {role = "hold", anchor = wvid, target_id = wfoe:id(), expire = F.time() + 30000}
  wsc.st.vid, wsc.st.anchor, wsc.st.anchor_role = wvid, wvid, "hold"
  wsc.st.kind, wsc.st.shielded, wsc.st.at_cover = "window", true, true
  wsc.st.stay_until = F.time() + 45000
  wn.can_see = true
  for _ = 1, 48 do
    F.advance(250)
    wsc.act:execute()
  end
  assert(repos_calls == 0 and wsc.st.vid == wvid and wsc.st.no_sight_since == nil,
    "working window fighter must stay at repos=0 and no_sight_since=nil (repos=" .. repos_calls .. ")")

  -- 2b: Recently fired (< 8s) or reloading_idle also keeps no_sight_since == nil
  wn.can_see = false
  wsc.st.seen_at = F.time() - 3000
  F.advance(250)
  wsc.act:execute()
  assert(wsc.st.no_sight_since == nil, "recent seen_at < 8000ms must keep no_sight_since == nil")
  wsc.st.seen_at = F.time() - 10000
  wsc.st.seen_enemy = nil
  wn.ammo[1] = 0
  F.advance(250)
  wsc.act:execute()
  assert(wsc.st.no_sight_since == nil, "reloading_idle must keep no_sight_since == nil")
  wn.ammo[1] = 30
  wsc.act.reposition = orig_reposition

  -- 2c: Dead-blind cover fighter bypasses post_wait, cover_bound, under_fire, waiting_for_line at >=5500ms,
  --     passes closer=true and ban_ms=25000, resets st.no_sight_since on new st.vid
  set_sc_walls({{x + 92, 4, x + 108, 4, 2.5}})
  local _, bmen = F.squad("blind_cov", x + 100, 1, 2, 0)
  local _, bfoes = F.enemies(x + 100, 35, 1)
  local bn, mate, bfoe = bmen[1], bmen[2], bfoes[1]
  mate.pos = F.vec(x + 112, 1)
  F.engage(bmen, bfoes)
  F.tick(bmen, 250)
  local bsc = F.scheme(bn)
  local bvid = bn:level_vertex_id()
  local got_closer, got_ban
  local orig_rep2 = bsc.act.reposition
  bsc.act.reposition = function(self, npc, r, ene_pos, tg, closer, ban_ms)
    got_closer, got_ban = closer, ban_ms
    return orig_rep2(self, npc, r, ene_pos, tg, closer, ban_ms)
  end
  -- Mate fires to create waiting_for_line support
  mate.can_see = true
  Q.sample(mate, F.time())
  Q.order(mate, bfoe:position(), F.time())
  roles_tbl[bn:id()] = {
    role = "cover", anchor = bvid, target_id = bfoe:id(), expire = F.time() + 30000,
    post_wait = true, cover_bound = true,
  }
  hit_at_tbl[bn:id()] = F.time()
  bsc.st.hit_seen = hit_at_tbl[bn:id()]
  bsc.st.vid, bsc.st.anchor, bsc.st.anchor_role = bvid, bvid, "cover"
  bsc.st.kind, bsc.st.shielded, bsc.st.at_cover = "window", true, true
  bsc.st.escape_until, bsc.st.safe_refuge = nil, nil
  bsc.st.stay_until, bsc.st.check_at = F.time() + 45000, F.time() + 45000
  bsc.st.seen_at, bsc.st.seen_enemy, bsc.st.blind_since, bsc.st.no_sight_since = nil, nil, nil, nil
  bn.can_see = false

  -- First execute starts st.no_sight_since
  F.advance(250)
  bsc.act:execute()
  local t_start = bsc.st.no_sight_since
  assert(t_start == F.time(),
    string.format("blind coverer must start st.no_sight_since (nss=%s esc=%s at_cov=%s owns_sc=%s)",
      tostring(t_start), tostring(bsc.st.escape_until), tostring(bsc.st.at_cover), tostring(SC.owns(bn:id()))))
  -- At +5000ms (< 5500ms): still waiting
  F.advance(5000)
  hit_at_tbl[bn:id()] = F.time() -- keep under_fire active
  bsc.st.hit_seen = hit_at_tbl[bn:id()]
  bsc.st.check_at = F.time() + 45000
  Q.order(mate, bfoe:position(), F.time())
  bsc.act:execute()
  assert(bsc.st.vid == bvid, "blind_stall must NOT fire before 5500ms for coverer")

  -- Check hold_anchor & keep unlock threshold (>= 6000ms) while still blind
  local old_nss = bsc.st.no_sight_since
  bsc.st.no_sight_since = F.time() - 5000
  assert(hold_anchor_fn(bn, bfoe:position(), 30, "cover", bfoe) == bvid,
    "hold_anchor must stay locked at < 6000ms no_sight_since")
  bsc.st.no_sight_since = F.time() - 6000
  -- Note: hold_anchor will call tactics.deployment instead of early-returning r.anchor
  -- (may still resolve nearby if no better spot, so also test keep unlock directly below!)
  local new_anchor = level.vertex_id(F.vec(x + 105, 1))
  roles_tbl[bn:id()].anchor = new_anchor
  bsc.st.anchor = bvid
  local t_before_unlock = bsc.st.no_sight_since
  bsc.act:execute()
  assert(bsc.st.vid ~= bvid or bsc.st.no_sight_since ~= t_before_unlock,
    "keep must unlock window/corner when no_sight_since >= 6000ms")

  -- Restore bvid and test blind_stall reposition at >= 5500ms
  roles_tbl[bn:id()] = {
    role = "cover", anchor = bvid, target_id = bfoe:id(), expire = F.time() + 30000,
    post_wait = true, cover_bound = true,
  }
  bsc.st.vid, bsc.st.anchor, bsc.st.anchor_role = bvid, bvid, "cover"
  bsc.st.kind, bsc.st.shielded, bsc.st.at_cover = "window", true, true
  bsc.st.escape_until, bsc.st.safe_refuge, bsc.st.posture_probe_until = nil, nil, nil
  bsc.st.no_sight_since = F.time() - 5600
  bsc.st.stay_until, bsc.st.check_at = F.time() + 45000, F.time() + 45000
  hit_at_tbl[bn:id()] = F.time()
  bsc.st.hit_seen = hit_at_tbl[bn:id()]
  Q.order(mate, bfoe:position(), F.time())
  local prev_t = F.time()
  bsc.act:execute()
  assert(got_closer == true and got_ban == 25000,
    "blind_stall must pass closer=true and ban_ms=25000 (got closer=" .. tostring(got_closer) .. ", ban=" .. tostring(got_ban) .. ")")
  assert(bsc.st.bad[bvid] == prev_t + 25000,
    "blind_stall reposition must ban old vid for 25000ms")
  assert(bsc.st.no_sight_since == nil, "reposition/move_to_cover must reset st.no_sight_since to nil")

  -- 2d: blind_stall respects ladder_hold, rear_look, service_post, probing_posture, escape_until
  bsc.act.reposition = orig_rep2
  for _, flag in ipairs({"ladder_hold", "service_post"}) do
    local called = false
    bsc.act.reposition = function() called = true end
    roles_tbl[bn:id()] = {role = "cover", anchor = bvid, target_id = bfoe:id(), expire = F.time() + 30000, [flag] = true}
    bsc.st.vid, bsc.st.anchor, bsc.st.anchor_role = bvid, bvid, "cover"
    bsc.st.kind, bsc.st.at_cover = "window", true
    bsc.st.no_sight_since = F.time() - 9000
    bsc.act:execute()
    assert(not called, "blind_stall must respect r." .. flag)
  end
  bsc.act.reposition = orig_rep2

  -- 2e: hold without seek waits 7500ms (does not fire at 6000ms, fires at 7500ms)
  local hcalled = false
  bsc.act.reposition = function(self, npc, r, ep, tg, cl, bm)
    hcalled = true
    return orig_rep2(self, npc, r, ep, tg, cl, bm)
  end
  hit_at_tbl[bn:id()] = nil
  bsc.st.escape_until, bsc.st.safe_refuge, bsc.st.posture_probe_until = nil, nil, nil
  bsc.st.blind_since, bsc.st.open_blind_since = nil, nil
  roles_tbl[bn:id()] = {
    role = "hold", anchor = bvid, target_id = bfoe:id(), expire = F.time() + 30000,
    leash_center = F.vec(x + 100, 1), leash_sqr = 25 ^ 2,
  }
  bsc.st.vid, bsc.st.anchor, bsc.st.anchor_role = bvid, bvid, "hold"
  bsc.st.kind, bsc.st.at_cover = "blind", true
  bsc.st.check_at = F.time() + 45000
  bsc.st.posture_next_at = F.time() + 20000
  bsc.st.no_sight_since = F.time() - 6000
  bsc.act:execute()
  assert(not hcalled, "hold (not seek) must wait 7500ms before blind_stall (vid=" .. tostring(bsc.st.vid) .. ")")
  F.advance(1500)
  bsc.act:execute()
  assert(hcalled, string.format("hold (not seek) behind blind cover must trigger blind_stall at 7500ms (nss=%s T=%s probe=%s esc=%s at_cov=%s)",
    tostring(bsc.st.no_sight_since), tostring(F.time()), tostring(bsc.st.posture_probe_until), tostring(bsc.st.escape_until), tostring(bsc.st.at_cover)))
  assert(bsc.st.vid and utils.level_vertex_position(bsc.st.vid):distance_to_sqr(F.vec(x + 100, 1)) <= 25 ^ 2,
    "base defender blind_stall reposition must obey r.leash_center")
  bsc.act.reposition = orig_rep2
  local _ = old_nss
end)

-- ============================================================================
-- 3. FIGHT.defense.assign dead_post + FIGHT.defense.post skips st_dp.bad & tried
-- ============================================================================
case("R15_3_defense_dead_post_bans_25s_and_post_respects_bad_and_tried", function(x)
  local smart_id, home = make_smart(x, 0, "csky", true, "r15_base")
  local sq, men = F.squad("def_dead", x, 0, 1, 1, smart_id)
  local _, foes = F.enemies(x, 45, 1)
  F.engage(men, foes)
  local d = men[1]
  d.pos = F.vec(x, 0)
  d.can_see = false
  F.tick(men, 250)
  local g = groups_tbl[sq.id]
  local post_vid = d:level_vertex_id()
  local focus = foes[1]:position()

  set_sc_walls({{x - 8, 7, x + 8, 7, 1.0}})
  local cand_vid, is_open = FIGHT.defense.post(d, home.position, focus, 0, nil, F.time(), home, 60, true)
  assert(cand_vid ~= nil, "expected a valid defense post candidate")
  -- Skipping via tried[cand_vid]
  local cand_tried = FIGHT.defense.post(d, home.position, focus, 0, {[cand_vid] = true}, F.time(), home, 50, true)
  assert(cand_tried ~= cand_vid, "FIGHT.defense.post must skip tried[vid]")
  -- Skipping via st_dp.bad[cand_vid] while tg < st_dp.bad[cand_vid]
  local st_dp = db.storage[d:id()].squad_combat
  st_dp.bad = {[cand_vid] = F.time() + 25000}
  local cand_bad = FIGHT.defense.post(d, home.position, focus, 0, nil, F.time(), home, 50, true)
  assert(cand_bad ~= cand_vid, "FIGHT.defense.post must skip st_dp.bad[vid] while active")
  -- Once expired, cand_vid is allowed again
  st_dp.bad[cand_vid] = F.time() - 1
  local cand_expired = FIGHT.defense.post(d, home.position, focus, 0, nil, F.time(), home, 50, true)
  assert(cand_expired == cand_vid, "FIGHT.defense.post may reuse cand_vid after ban expiry")

  -- Test dead_post in FIGHT.defense.assign
  g.def_blind = {[d:id()] = {since = F.time() - 5000, seen = F.time()}}
  g.def_posts = {[d:id()] = {vid = post_vid, focus = vector():set(focus), until_at = F.time() + 45000, arrived_at = F.time() - 7500}}
  g.def_tried = {}
  g.def_next = {[d:id()] = F.time() + 5000}
  st_dp.bad = {}
  st_dp.no_sight_since = F.time() - 7500
  local assigned_vid = FIGHT.defense.assign(g, d, 0, home.position, focus, F.time(), home, true)
  assert(assigned_vid == nil and g.def_posts[d:id()] == nil,
    "dead_post at >=7500ms no_sight_since must drop rec")
  assert(g.def_tried[d:id()] and g.def_tried[d:id()][post_vid] == true,
    "dead_post must add rec.vid to g.def_tried")
  assert(st_dp.bad[post_vid] == F.time() + 25000,
    "dead_post must set st_dp.bad[rec.vid] = tg + 25000")
  local _ = is_open
end)

-- ============================================================================
-- 4. gw_smart_cover ally-blocked corridor detection when muzzle_clear & not sees
-- ============================================================================
case("R15_4_smart_cover_ally_blocked_corridor_unseen_enemy", function(x)
  local _, men = F.squad("sc_corridor", x, 0, 2, 1)
  local _, foes = F.enemies(x, 40, 1)
  F.engage(men, foes)
  local n, ally, e = men[1], men[2], foes[1]
  n.gvid, ally.gvid, e.gvid = active_gvid, active_gvid, active_gvid
  db.actor = {
    id = function() return 0 end, name = function() return "actor" end, alive = function() return true end,
    position = function() return F.vec(x + 1000, 1000) end, game_vertex_id = function() return active_gvid end,
    character_community = function() return "csky" end, active_item = function() return nil end,
  }
  set_sc_walls({{x - 5, 1, x + 5, 1, 1.0}})
  SC.configure({
    r_bool_ex = function(_, _, _, def) return def end,
    r_float_ex = function() return nil end,
  })
  Q.observe(n, e, F.time())
  local r = {role = "hold", anchor = n:level_vertex_id(), expire = F.time() + 20000, enemy_pos = e:position()}
  local st = {vid = n:level_vertex_id(), kind = "window", at_cover = true}

  -- Enter cover cleanly (keep ally out of the way initially)
  ally.pos = F.vec(x + 30, 0)
  Q.track(ally, F.time(), true)
  F.advance(250); Q.sample(n, F.time()); Q.cease(n:id(), F.time())
  local ok_sc = SC.step(n, r, e, e:position(), F.time(), st)
  assert(ok_sc and SC.owns(n:id()), "SC.step failed: why=" .. tostring(find_upvalue(SC.owns, "why")))
  F.advance(250); Q.sample(n, F.time()); Q.cease(n:id(), F.time())
  assert(SC.step(n, r, e, e:position(), F.time(), st) and SC.owns(n:id()))
  if n._selector then n._selector(n) end
  local sc_live_units = assert(find_upvalue(SC.owns, "units"))
  local u = sc_live_units[n:id()]
  assert(u ~= nil and u.blocked_at == nil,
    string.format("expected clear lane on entry (blocked_at=%s arrived=%s)", tostring(u and u.blocked_at), tostring(u and u.arrived)))

  -- Enemy ducks / loses sight, AND ally stands directly in firing corridor
  n.can_see = false
  ally.pos = F.vec(n.pos.x, 12)
  Q.track(ally, F.time(), true)
  local exited_at
  for ms = 250, 7000, 250 do
    F.advance(250); Q.sample(n, F.time()); Q.cease(n:id(), F.time())
    SC.step(n, r, e, e:position(), F.time(), st)
    if n._selector then n._selector(n) end
    if ms == 250 then
      assert(sc_live_units[n:id()] and sc_live_units[n:id()].blocked_at ~= nil,
        "ally blocking corridor when muzzle_clear and not sees must set u.blocked_at (not clear to nil)")
    end
    if not SC.owns(n:id()) then
      exited_at = ms
      break
    end
  end
  assert(exited_at ~= nil and exited_at <= 6000,
    "ally-blocked corridor must release SmartCover cleanly (exited_at=" .. tostring(exited_at) .. ")")

  -- Confirm L1633 no_fire_ms gating was NOT altered (hold 14s patience preserved)
  local sc_src = assert(io.open(script_root .. "gw_smart_cover.script", "rb")):read("*a")
  assert(sc_src:find("elseif firing and not reloading and not planned_hide and tg - u.arrived > fire_grace and not rising then", 1, true),
    "gw_smart_cover.script L1633 must keep original firing-only u.no_fire_ms accumulation")
end)

-- ============================================================================
-- 5. Nil-guard at gw_squad_combat.script:13363 (assign_assault covering relief)
-- ============================================================================
case("R15_5_assign_assault_covering_relief_nil_role_guard", function(x)
  local sq, men = F.squad("nil_relief", x, 0, 2, 0)
  local _, foes = F.enemies(x, 30, 1)
  F.engage(men, foes)
  F.tick(men, 250)
  -- men[1] is a covering_rifle whose own sight dropped (advancing[1] == true -> screen = 1).
  -- men[2] has roles[id] == nil yet fired_since is true and sees enemy (advancing[2] == false -> relief = 2 -> stays = 2).
  F.advance(1600)
  roles_tbl[men[1]:id()] = {
    role = "cover", anchor = men[1]:level_vertex_id(), firing = true,
    fire_at = F.time(), target_id = foes[1]:id(), expire = F.time() + 10000,
  }
  roles_tbl[men[2]:id()] = nil
  Q.order(men[1], foes[1]:position(), F.time())
  Q.order(men[2], foes[1]:position(), F.time())
  men[1].can_see = false
  men[2].can_see = true
  local ok, err = pcall(update_squad_fn, sq, F.time())
  assert(ok, "update_squad/assign_assault must not crash on nil roles[stays] (err=" .. tostring(err) .. ")")
  assert(roles_tbl[men[2]:id()] ~= nil, "covering relief must receive a role after update")
end)

-- ============================================================================
-- 6. IsWeapon guard in gw_squad_tactics.has_scope & gw_squad_combat
-- ============================================================================
case("R15_6_scope_non_weapon_is_weapon_guard", function(x)
  -- 6a: gw_squad_tactics.has_scope skips weapon_is_scope / weapon_scope_status when IsWeapon(w) == false
  local non_wpn = {
    id = function() return 99901 end,
    section = function() return "bolt" end,
    clsid = function() return 101 end,
    weapon_is_scope = function() error("CWeapon: cannot access Weapon_IsScopeAttached on non-weapon!") end,
    weapon_scope_status = function() error("CWeapon: cannot access Weapon_Scope_Status on non-weapon!") end,
  }
  local old_IsWeapon = _G.IsWeapon
  _G.IsWeapon = function(o) return o ~= non_wpn and old_IsWeapon(o) end
  local ok, res = pcall(Q.has_scope, non_wpn)
  assert(ok and res == false, "has_scope(non_wpn) must return false without calling CWeapon methods (ok=" .. tostring(ok) .. " res=" .. tostring(res) .. ")")

  -- 6b: FIGHT.defense.overwatch and assign_defense use best_weapon() when active_item() is non-weapon
  local smart_id, home = make_smart(x, 0, "csky", true, "r15_scope_base")
  local sq, men = F.squad("scope_guard", x, 0, 2, 1, smart_id)
  local _, foes = F.enemies(x, 55, 1)
  F.engage(men, foes)
  F.tick(men, 250)
  for _, n in ipairs(men) do
    local real_wpn = n:best_weapon()
    n.active_item = function() return non_wpn end
    n.best_weapon = function() return real_wpn end
  end
  local g = groups_tbl[sq.id]
  g.ow_next = {}
  local ok_ow, err_ow = pcall(FIGHT.defense.overwatch, g, men[1], home.position, foes[1]:position(), nil, F.time() + 5000, home, 90, true, true)
  assert(ok_ow, "FIGHT.defense.overwatch must guard non-weapon active_item (err=" .. tostring(err_ow) .. ")")

  local info = {
    targets = {foes[1], foes[1]},
    ene_pos = {foes[1]:position(), foes[1]:position()},
    dist = {55, 55},
    nearest = {55, 55},
    sight = {false, false},
    enemies = 1,
    power = 2,
    enemy_power = 1,
    nearest_enemy = 55,
  }
  local ctx = {
    home = home.position, home_smart = home,
    power = 2, enemy_power = 1, joint_power = 2, joint_fighters = 2, local_threats = 1, enemies = 1,
  }
  local ok_ad, err_ad = pcall(assign_defense_fn, g, men, info, F.time() + 5000, ctx)
  _G.IsWeapon = old_IsWeapon
  assert(ok_ad, "assign_defense must guard non-weapon active_item (err=" .. tostring(err_ad) .. ")")
end)

-- ============================================================================
-- 7. FIGHT.player_order > 600s when sim_squad.player_order_protected(squad) == true
-- ============================================================================
case("R15_7_player_order_long_duration_with_protected_guards", function()
  local old_sim_squad = _G.sim_squad
  local prot_flag = false
  _G.sim_squad = {
    player_order_protected = function() return prot_flag end,
  }
  local squad = {
    gw_order_target = 500,
    gw_order_at = 1000,
    current_action = 0,
    current_target_id = 500,
    assigned_target_id = 500,
  }
  local tg_long = 1000 + 750000 -- > 600000ms
  assert(FIGHT.player_order(squad, tg_long) == false,
    "without player_order_protected, >600s order expires")

  prot_flag = true
  assert(FIGHT.player_order(squad, tg_long) == true,
    "with player_order_protected==true, >600s active march stays protected")

  -- D199 & action/target guards must still hold
  squad.current_action = 1
  assert(FIGHT.player_order(squad, tg_long) == false, "current_action ~= 0 must fail")
  squad.current_action = 0
  squad.assigned_target_id = 999
  assert(FIGHT.player_order(squad, tg_long) == false, "assigned_target_id ~= target must fail (D199)")
  squad.assigned_target_id = 500
  squad.current_target_id = 999
  assert(FIGHT.player_order(squad, tg_long) == false, "current_target_id ~= target must fail")

  _G.sim_squad = old_sim_squad
end)

-- ============================================================================
-- 8. action_squad_combat:duck 1050ms cap & st.peek_started_at initialization
-- ============================================================================
case("R15_8_duck_1050ms_and_peek_started_at_init", function(x)
  local _, men = F.squad("duck_peek", x, 0, 1, 0)
  local _, foes = F.enemies(x, 30, 1)
  local n, foe = men[1], foes[1]
  F.engage(men, foes)
  F.tick(men, 250)
  local sc = F.scheme(n)

  sc.st.kind = "window"
  sc.st.next_duck = 0
  sc.act:duck(F.time(), 3000, "crouch")
  assert(sc.st.phase == "hide" and sc.st.phase_until - F.time() == 1050,
    "duck can_answer cap for window must be 1050ms (got " .. tostring(sc.st.phase_until - F.time()) .. ")")

  -- take_cover return_fire initializes st.peek_started_at = tg
  sc.st.peek_started_at = nil
  sc.st.at_cover = true
  sc.st.kind = "open"
  sc.st.cover_search_at = F.time() + 5000
  n.can_see = true
  roles_tbl[n:id()] = {role = "cover", anchor = n:level_vertex_id(), target_id = foe:id(), expire = F.time() + 10000}
  sc.act:take_cover(n, roles_tbl[n:id()], foe:position(), F.time(), foe, true)
  assert(sc.st.phase == "peek" and sc.st.peek_started_at == F.time(),
    "take_cover return_fire must initialize st.peek_started_at = tg")

  -- escape arrival in execute initializes st.peek_started_at = tg
  sc.st.peek_started_at = nil
  sc.st.at_cover = nil
  sc.st.vid = n:level_vertex_id()
  sc.st.escape_until = F.time() + 3000
  sc.st.cover_upgrade = nil
  sc.st.stay_until = F.time() + 20000
  sc.st.check_at = F.time() + 20000
  sc.act:execute()
  assert(sc.st.phase == "peek" and sc.st.peek_started_at == F.time(),
    "execute escape arrival peek must initialize st.peek_started_at = tg")
end)

print(string.format("ALL R15 BLIND COVER & SAFETY TESTS PASSED (%d cases)", passed))

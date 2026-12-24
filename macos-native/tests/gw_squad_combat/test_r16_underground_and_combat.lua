-- Round 16 Regression Tests:
--   1. gw_squad_combat: assign_defense center == nil / perim == nil crash guard (10195, 10226)
--   2. xr_motivator: 150ms combat callback throttle + combat_entered & _wake_order bypass
--   3. gw_squad_combat: underground_smart, deep_indoor, underground_site, zat_vnz_u CQB (4.5-6.5m),
--      narrow corridor posts, overwatch skip, exempt_throat, task_ignores vertical ceiling separation
--   4. gw_squad_tactics: same_combat_floor interior ramp tolerance (+-3.5m, grade <= 0.65, jump >= 1.35 rejected)
--   5. gw_smart_cover: indoor close-range entry (>= 6.5m) & retention (>= 5.5m) while preserving outdoor 9/9.5/10m
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_r16_underground_and_combat.lua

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
local assign_defense_fn = assert(find_upvalue(M, "assign_defense"), "assign_defense upvalue missing")
local assign_assault_fn = assert(find_upvalue(M, "assign_assault"), "assign_assault upvalue missing")
local find_position_fn = assert(find_upvalue(M.action_squad_combat.pick_vid, "find_position"), "find_position missing")
local sc_units = assert(find_upvalue(SC.owns, "units"), "SC units upvalue missing")

-- SmartCover packet / server / ray stubs (for SmartCover tests)
local active_gvid = 1
function game_graph()
  return {vertex = function(_, gvid)
    return {level_id = function() return gvid == 1 and 1 or gvid end}
  end}
end
local current_level_name = "k00_marsh"
function level.name() return current_level_name end

local servers, clients, released = {}, {}, {}
local next_id = 75000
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

local function reset_scene()
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.water({}); F.routes(nil); F.heights(nil)
  F.native_rays(false)
  current_level_name = "k00_marsh"
  for k in pairs(roles_tbl) do roles_tbl[k] = nil end
  for k in pairs(hit_at_tbl) do hit_at_tbl[k] = nil end
  for k in pairs(groups_tbl) do groups_tbl[k] = nil end
  for k in pairs(sc_units) do sc_units[k] = nil end
  servers, clients, released = {}, {}, {}
  se_smart_cover.registered_smartcovers = {}
end

local function make_smart(id, name, x, y, z, owner)
  local sm = {
    id = id,
    is_smart = true,
    owning_faction = owner or "csky",
    position = vector():set(x, y, z),
    m_game_vertex_id = 1,
    m_level_vertex_id = level.vertex_id(vector():set(x, y, z)),
    props = {},
    name = function() return name end,
  }
  F.smarts[id] = sm
  return sm
end

local function enclosed_box_walls(cx, cz, half_w, half_d, y_top, door_side)
  local w = {}
  if door_side ~= "n" then w[#w + 1] = {cx - half_w, cz + half_d, cx + half_w, cz + half_d, y_top} end
  if door_side ~= "s" then w[#w + 1] = {cx - half_w, cz - half_d, cx + half_w, cz - half_d, y_top} end
  if door_side ~= "w" then w[#w + 1] = {cx - half_w, cz - half_d, cx - half_w, cz + half_d, y_top} end
  if door_side ~= "e" then w[#w + 1] = {cx + half_w, cz - half_d, cx + half_w, cz + half_d, y_top} end
  return w
end

local passed, failed = 0, 0
local function case(name, fn)
  reset_scene()
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
    print("PASS " .. name)
  else
    failed = failed + 1
    print("FAIL " .. name .. ": " .. tostring(err))
  end
end

-- 1. assign_defense nil center/perim crash guard (lines 10195, 10226)
case("R16_1_assign_defense_nil_perim_no_crash", function()
  local x = 1000
  local home = make_smart(91001, "zat_open_outpost", x, 0, 0, "csky")
  local sq, men = F.squad("def_nil_perim", x, 0, 2)
  sq.smart_id = home.id
  -- Give short-range shotgun/pistol so out_of_range = true at 45m
  for _, m in ipairs(men) do
    m.wpn = {sec = "wpn_pm", is_wpn = true, fire_range = 20}
    function m:active_item() return self.wpn end
    function m:best_weapon() return self.wpn end
    m.can_see = false
  end
  local _, foes = F.enemies(x, 45, 1)
  local tg = F.time()
  local g = {name = "def_nil_perim", faction = "csky", strength = 2, members = {}}
  groups_tbl[sq.id] = g
  local info = {
    targets = {foes[1], foes[1]},
    ene_pos = {foes[1]:position(), foes[1]:position()},
    dist = {45, 45},
    nearest = {45, 45},
    sees = {false, false},
    all_zombied = false,
  }
  -- at_home = false -> center == nil and perim == nil! Previously crashed at line 10195 (math.min(perim, ...)).
  assign_defense_fn(g, men, info, tg, home, false, men, {enemy_power = 1, power = 2})
  for _, m in ipairs(men) do
    assert(roles_tbl[m:id()] and roles_tbl[m:id()].role == "hold", "defender must receive hold role without crashing")
  end
end)

-- 2. xr_motivator 150ms combat callback throttle + combat_entered & _wake_order bypass
case("R16_2_xr_motivator_combat_callback_throttle", function()
  local env = setmetatable({}, {__index = _G})
  local now = 10000
  local callbacks_fired = {}
  local switch_calls = 0
  local combat_type_calls = 0
  local actor_obj = {
    id = function() return 0 end,
    alive = function() return true end,
    position = function() return vector():set(0, 0, 0) end,
  }
  env.time_global = function() return now end
  env.get_console = function() return nil end
  env.npc_update_profile_begin = function() return nil end
  env.npc_update_profile_end = function() end
  env.npc_in_actor_frustrum = function() return true end
  env.SendScriptCallback = function(name, obj)
    callbacks_fired[#callbacks_fired + 1] = {name = name, t = now, id = obj:id()}
  end
  env.xr_sound = {update = function() end}
  env.xr_meet = {process_npc_usability = function() end}
  env.sr_light = {check_light = function() end}
  env.xr_combat_ignore = {fighting_with_actor_npcs = {}}
  env.get_object_squad = function() return nil end
  env.ph_door = {try_to_open_door = function() end, try_to_close_door = function() end}
  env.stalker_generic = {update_invulnerability = function() end}
  env.xr_logic = {
    try_switch_to_another_section = function() switch_calls = switch_calls + 1; return false end,
    pick_section_from_condlist = function() end,
  }
  env.xr_combat = {set_combat_type = function() combat_type_calls = combat_type_calls + 1 end}
  env.db = {actor = actor_obj, storage = {[501] = {active_scheme = "combat", combat = {}}}}
  env.object_binder = {update = function() end}
  env.class = function(cname)
    return function(base_cls)
      local cls = {}
      cls.__index = cls
      setmetatable(cls, {
        __call = function(c, ...)
          local inst = setmetatable({}, c)
          if inst.__init then inst:__init(...) end
          return inst
        end
      })
      env[cname] = cls
      return cls
    end
  end
  env.super = function() end
  env.this = env
  setfenv(assert(loadfile(script_root .. "xr_motivator.script")), env)()

  local enemy_stub = {id = function() return 999 end}
  local npc = {
    _id = 501,
    _enemy = nil,
    id = function(s) return s._id end,
    name = function() return "motivator_npc" end,
    alive = function() return true end,
    position = function() return vector():set(5, 0, 5) end,
    best_enemy = function(s) return s._enemy end,
    is_talking = function() return false end,
    wounded = function() return false end,
    set_tip_text_default = function() end,
  }
  local binder = env.motivator_binder(npc)
  binder.object = npc
  binder.st = env.db.storage[501]

  -- Peaceful near lane: bucket offset for id=501, interval=800 -> 501%8=5 -> offset=500 -> first due at 10500
  binder:update(20)
  assert(#callbacks_fired == 0, "peaceful near before bucket due must not fire")
  now = 10500
  binder:update(20)
  assert(#callbacks_fired == 1, "peaceful near fires at bucket due 10500")
  now = 10700
  binder:update(20)
  assert(#callbacks_fired == 1, "peaceful near stays throttled at +200ms (needs 800ms)")

  -- Sudden combat entry at 10750: must fire BOTH callback and switch immediately!
  now = 10750
  npc._enemy = enemy_stub
  local sw_before = switch_calls
  binder:update(20)
  assert(#callbacks_fired == 2 and callbacks_fired[2].t == 10750, "combat_entered must immediately fire npc_on_update")
  assert(switch_calls > sw_before, "combat_entered must immediately force run_switch")

  -- Ongoing combat in near lane: must fire every 150ms (not 800ms)!
  now = 11050
  binder:update(20)
  local count_at_11050 = #callbacks_fired
  assert(count_at_11050 == 3, "in_combat near must fire within 300ms (150ms interval), got " .. count_at_11050)
  now = 11210
  binder:update(20)
  assert(#callbacks_fired == 4, "in_combat near must fire again after 150ms, got " .. #callbacks_fired)

  -- Peaceful _wake_order bypasses throttle and fires callback immediately
  npc._enemy = nil
  now = 11250
  binder:update(20) -- transition out of combat; peaceful near interval 800 sets next due in future
  local c_before_wake = #callbacks_fired
  now = 11300
  binder.st._wake_order = true
  binder:update(20)
  assert(#callbacks_fired == c_before_wake + 1 and callbacks_fired[#callbacks_fired].t == 11300,
    "_wake_order must immediately fire npc_on_update callback")
end)

-- 3. underground_smart, deep_indoor, underground_site discrimination
case("R16_3_underground_helpers_and_surface_yard_isolation", function()
  -- underground_smart
  assert(FIGHT.nav.underground_smart({name = function() return "zat_vnz_u" end}) == true)
  assert(FIGHT.nav.underground_smart({name = function() return "ZAT_VNZ_U" end}) == true)
  assert(FIGHT.nav.underground_smart({name = function() return "jup_bunker_01" end}) == true)
  assert(FIGHT.nav.underground_smart({name = function() return "zat_cave" end}) == true)
  assert(FIGHT.nav.underground_smart({name = function() return "agroprom_podzem_1" end}) == true)
  assert(FIGHT.nav.underground_smart({name = function() return "lim_tunnel" end}) == true)
  assert(FIGHT.nav.underground_smart({name = function() return "pri_underground" end}) == true)
  assert(FIGHT.nav.underground_smart({name = function() return "zat_vnz" end}) == false)
  assert(FIGHT.nav.underground_smart({name = function() return "zat_b33" end}) == false)
  assert(FIGHT.nav.underground_smart(nil) == false)

  -- deep_indoor: tiny 3x3 shack -> false; multi-cell enclosed hall & indoor corridor -> true; surface house with yard -> false
  local x = 2000
  -- (a0) Tiny 3x3m surface shack centered at (x - 50, 0) (walls at +-1.6m -> indoor_far == 0)
  F.walls(enclosed_box_walls(x - 50, 0, 1.6, 1.6, 4.0, nil))
  F.roofs({{x - 52, -2.0, x - 48, 2.0, 3.5}})
  local shack_pos = vector():set(x - 50, 0, 0)
  local shack_vid = level.vertex_id(shack_pos)
  assert(Q.indoor(shack_pos) == true, "tiny 3x3 shack center is indoor")
  assert(FIGHT.nav.deep_indoor(shack_pos, shack_vid) == false,
    "tiny 3x3m shack (no indoor probe >= 5m) must NOT be deep_indoor")

  -- (a1) Enclosed 12x12m multi-cell indoor hall centered at (x, 0) (probes reach ~6m >= 5m indoors)
  F.walls(enclosed_box_walls(x, 0, 6.3, 6.3, 4.0, nil))
  F.roofs({{x - 6.5, -6.5, x + 6.5, 6.5, 3.5}})
  local box_pos = vector():set(x, 0, 0)
  local box_vid = level.vertex_id(box_pos)
  assert(Q.indoor(box_pos) == true, "enclosed hall is indoor")
  assert(FIGHT.nav.deep_indoor(box_pos, box_vid) == true,
    "enclosed multi-cell hall with indoor probes >= 5m is deep_indoor")
  assert(FIGHT.nav.deep_indoor(box_pos, nil) == false, "deep_indoor requires valid vid")

  -- (b) Long indoor underground corridor along +Z (roofed along whole 20m length)
  F.walls({
    {x + 98 - 2.3, -2.3, x + 98 + 2.3, -2.3, 4.0},
    {x + 98 - 2.3, -2.3, x + 98 - 2.3, 20.3, 4.0},
    {x + 98 + 2.3, -2.3, x + 98 + 2.3, 20.3, 4.0},
    {x + 98 - 2.3, 20.3, x + 98 + 2.3, 20.3, 4.0},
  })
  F.roofs({{x + 98 - 2.5, -2.5, x + 98 + 2.5, 20.5, 3.5}})
  local corr_pos = vector():set(x + 98, 0, 4)
  local corr_vid = level.vertex_id(corr_pos)
  assert(FIGHT.nav.deep_indoor(corr_pos, corr_vid) == true,
    "long indoor corridor where reachable 8m probe stays indoor must be deep_indoor")

  -- (c) Surface house (10x10) with south doorway opening onto outdoor yard (z < -5)
  local hx = x + 200
  local house_w = {
    {hx - 5.3, 5.3, hx + 5.3, 5.3, 4.0},
    {hx - 5.3, -5.3, hx - 5.3, 5.3, 4.0},
    {hx + 5.3, -5.3, hx + 5.3, 5.3, 4.0},
    {hx - 5.3, -5.3, hx - 1.3, -5.3, 4.0},
    {hx + 1.3, -5.3, hx + 5.3, -5.3, 4.0},
  }
  F.walls(house_w)
  F.roofs({{hx - 5.5, -5.5, hx + 5.5, 5.5, 3.5}})
  local house_pos = vector():set(hx, 0, 0)
  local house_vid = level.vertex_id(house_pos)
  assert(Q.indoor(house_pos) == true, "surface house center is indoor")
  assert(FIGHT.nav.deep_indoor(house_pos, house_vid) == false,
    "surface house with doorway to outdoor yard must NOT be deep_indoor")
  local surface_home = make_smart(91002, "zat_vnz", hx, 0, 0, "csky")
  assert(FIGHT.nav.underground_site(house_pos, house_vid, surface_home) == false,
    "zat_vnz surface house with yard must NOT be underground_site")

  local ug_home = make_smart(91003, "zat_vnz_u", x, 0, 0, "csky")
  assert(FIGHT.nav.underground_site(house_pos, house_vid, ug_home) == true,
    "zat_vnz_u smart must be underground_site")
end)

-- 4. zat_vnz_u defense posts: narrow corridors allowed (-3 penalty) & 4.5m min_gap closes 3.5-12m dead-zone
case("R16_4_vnz_u_defense_post_and_find_position_cqb", function()
  local x = 3000
  -- 1-cell wide corridor (walls at x-0.7 and x+0.7 => cell_width == 1, narrow_lane == true)
  -- Enemy is 7m away down the corridor (inside the old 3.5-12m dead-zone!)
  F.walls({
    {x - 0.7, -5.3, x - 0.7, 15.3, 4.0},
    {x + 0.7, -5.3, x + 0.7, 15.3, 4.0},
    {x - 0.7, -5.3, x + 0.7, -5.3, 4.0},
    {x - 0.7, 15.3, x + 0.7, 15.3, 4.0},
  })
  F.roofs({{x - 1.0, -5.5, x + 1.0, 15.5, 3.5}})
  local ug_home = make_smart(91004, "zat_vnz_u", x, 0, 0, "csky")
  local sq, men = F.squad("vnz_u_def", x, 0, 1)
  sq.smart_id = ug_home.id
  local _, foes = F.enemies(x, 7, 1)
  local npc = men[1]
  local focus = foes[1]:position()
  local vid = npc:level_vertex_id()
  assert(FIGHT.nav.narrow_lane(vid) == true, "1-cell underground corridor must be narrow_lane")
  local post_vid, is_open = FIGHT.defense.post(npc, ug_home.position, focus, 0, nil, F.time(), ug_home, 40, true)
  assert(post_vid ~= nil, "FIGHT.defense.post must accept zat_vnz_u narrow corridor post at 7m (4.5m min_gap)")
  local fp_vid = find_position_fn(npc, vid, focus, {radii = {0, 2, 4}, home = ug_home})
  assert(fp_vid ~= nil, "find_position must allow narrow corridor & 4.5m min_enemy_dist in underground_site")

  -- Outdoor find_position with nil min_enemy_dist still enforces CLOSE_DIST (10m)
  F.walls({}); F.roofs({})
  local out_home = make_smart(91005, "zat_field", x + 500, 0, 0, "csky")
  local out_sq, out_men = F.squad("out_fp", x + 500, 0, 1)
  local _, out_foes = F.enemies(x + 500, 7, 1)
  local out_fp = find_position_fn(out_men[1], out_men[1]:level_vertex_id(), out_foes[1]:position(),
    {radii = {0}, home = out_home})
  assert(out_fp == nil, "outdoor find_position must still reject positions < CLOSE_DIST (10m)")
end)

-- 5. assign_defense overwatch skip + CQB (<6.5m underground vs >=3.5m indoor surface) + exempt_throat
case("R16_5_vnz_u_overwatch_skip_cqb_and_exempt_throat", function()
  local x = 4000
  F.walls(enclosed_box_walls(x, 0, 8.3, 8.3, 4.0, nil))
  F.roofs({{x - 8.5, -8.5, x + 8.5, 8.5, 3.5}})
  local ug_home = make_smart(91006, "zat_vnz_u", x, 0, 0, "csky")
  local sq, men = F.squad("vnz_u_cqb", x, 0, 3)
  sq.smart_id = ug_home.id
  -- Put a visible enemy at 5.2m from men[1] (between 3.5m and 6.5m), while men[2], men[3] are blind and far
  men[1].pos = vector():set(x, 0, 0)
  men[2].pos = vector():set(x - 3, 0, -3); men[2].can_see = false
  men[3].pos = vector():set(x + 3, 0, -3); men[3].can_see = false
  local _, foes = F.enemies(x, 5.2, 1)
  local foe = foes[1]
  local tg = F.time()
  local g = {name = "vnz_u_cqb", faction = "csky", strength = 3, members = {}}
  groups_tbl[sq.id] = g
  local info = {
    targets = {foe, foe, foe},
    ene_pos = {foe:position(), foe:position(), foe:position()},
    dist = {5.2, 8.7, 8.7},
    nearest = {5.2, 8.7, 8.7},
    sees = {true, false, false},
    all_zombied = false,
  }
  -- (a) Underground unstrained not-in-shielded-cover at 5.2m (<6.5m) -> close_free_ok == true & role == "free"
  assert(FIGHT.nav.close_free_ok(men[1], foe, foe:position(), ug_home, tg, true) == true,
    "underground CQB < 6.5m when healthy/unstrained must allow close_free_ok")
  assign_defense_fn(g, men, info, tg, ug_home, true, men, {enemy_power = 1, power = 3})
  assert(roles_tbl[men[1]:id()].role == "free", "underground defender at 5.2m must engage CQB (free)")
  for _, m in ipairs(men) do
    assert(not roles_tbl[m:id()].overwatch, "underground_site must skip roof/watchtower overwatch")
  end

  -- (b) Strained (low health < 0.70) at 5.2m -> blocked
  men[1].health = 0.50
  assert(FIGHT.nav.close_free_ok(men[1], foe, foe:position(), ug_home, tg, true) == false,
    "strained underground fighter must NOT free-close at 5.2m")
  assign_defense_fn(g, men, info, tg, ug_home, true, men, {enemy_power = 1, power = 3})
  assert(roles_tbl[men[1]:id()].role ~= "free", "strained underground defender must hold cover instead of free")
  men[1].health = 1.0

  -- (c) Shielded smart cover at 5.2m -> blocked
  F.walls({
    {x - 8.3, -8.3, x + 8.3, -8.3, 4.0},
    {x - 8.3, 8.3, x + 8.3, 8.3, 4.0},
    {x - 8.3, -8.3, x - 8.3, 8.3, 4.0},
    {x + 8.3, -8.3, x + 8.3, 8.3, 4.0},
    {x - 2, 1.5, x + 2, 1.5, 1.2}, -- low cover wall between men[1] (z=0) and foe (z=5.2)
  })
  F.scheme(men[1]).st.at_cover = true
  F.scheme(men[1]).st.kind = "window"
  F.scheme(men[1]).st.vid = men[1]:level_vertex_id()
  assert(FIGHT.nav.close_free_ok(men[1], foe, foe:position(), ug_home, tg, true) == false,
    "shielded smart cover in underground must NOT break cover to free-close")
  F.scheme(men[1]).st.at_cover = nil

  -- (d) Surface indoor house (with yard) at 5.2m (>= 3.5m) -> preserves >= 3.5m protection!
  local sx = x + 400
  F.walls({
    {sx - 5.3, 5.3, sx + 5.3, 5.3, 4.0},
    {sx - 5.3, -5.3, sx - 5.3, 5.3, 4.0},
    {sx + 5.3, -5.3, sx + 5.3, 5.3, 4.0},
    {sx - 5.3, -5.3, sx - 1.3, -5.3, 4.0},
    {sx + 1.3, -5.3, sx + 5.3, -5.3, 4.0},
  })
  F.roofs({{sx - 5.5, -5.5, sx + 5.5, 5.5, 3.5}})
  local surf_home = make_smart(91007, "zat_vnz", sx, 0, 0, "csky")
  local sq_s, men_s = F.squad("surf_in", sx, 0, 1)
  local _, foes_s = F.enemies(sx, 4.5, 1)
  assert(FIGHT.nav.close_free_ok(men_s[1], foes_s[1], foes_s[1]:position(), surf_home, tg, true) == false,
    "non-underground surface house at 4.5m (>= 3.5m) must preserve indoor protection")

  -- (e) exempt_throat in assign_assault for zat_vnz_u doorway/corridor
  local ex = x + 800
  F.walls({
    {ex - 2.3, -5.3, ex + 2.3, -5.3, 4.0},
    {ex - 2.3, 15.3, ex + 2.3, 15.3, 4.0},
    {ex - 2.3, -5.3, ex - 2.3, 15.3, 4.0},
    {ex + 2.3, -5.3, ex + 2.3, 15.3, 4.0},
    {ex - 2.3, 3.3, ex - 0.6, 3.3, 4.0},
    {ex + 0.6, 3.3, ex + 2.3, 3.3, 4.0},
  })
  F.roofs({{ex - 2.5, -5.5, ex + 2.5, 15.5, 3.5}})
  local ug_entry = make_smart(91008, "zat_vnz_u", ex, 0, 12, "renegade")
  local asq, amen = F.squad("ug_assault", ex, 3, 4)
  local _, afoes = F.enemies(ex, 12, 1)
  local ag = {name = "ug_assault", faction = "csky", strength = 4, members = {}}
  groups_tbl[asq.id] = ag
  local ainfo = {
    targets = {afoes[1], afoes[1], afoes[1], afoes[1]},
    ene_pos = {afoes[1]:position(), afoes[1]:position(), afoes[1]:position(), afoes[1]:position()},
    dist = {9, 10, 11, 12},
    nearest = {9, 9, 9, 9},
    sees = {false, false, false, false},
    all_zombied = false,
    funnel = {}, hill_push = {}, apron_fan = {},
  }
  assign_assault_fn(ag, amen, ainfo, tg, {
    squad = asq, entry_home = ug_entry, alive = 4, fighters = 4, estimate = 1,
    joint_power = 4, enemy_power = 1, joint_fighters = 4, local_threats = 1,
    squads = 1, allies = 0, nearby = amen,
  })
  assert(not ainfo.funnel[1], "underground_site zat_vnz_u must exempt throat in assign_assault")
end)

-- 6. task_ignores vertical ceiling separation (zat_vnz_u vs zat_vnz) & outdoor rooftop preservation
case("R16_6_task_ignores_vertical_ceiling_separation", function()
  local x = 5000
  local ug_home = make_smart(91009, "zat_vnz_u", x, -6, 0, "csky")
  local surf_home = make_smart(91010, "zat_vnz", x, 0, 0, "renegade")
  F.board.smarts[ug_home.id] = {squads = {}}
  F.board.smarts[surf_home.id] = {squads = {}}

  -- Enclosed underground room at y = -6 (walls & roof at y = -2.5)
  F.walls(enclosed_box_walls(x, 0, 6.3, 6.3, -1.0, nil))
  F.roofs({{x - 6.5, -6.5, x + 6.5, 6.5, -2.5}})

  local sq_ug, men_ug = F.squad("ug_garrison", x, 0, 1)
  sq_ug.smart_id = ug_home.id; sq_ug.current_action = 1
  men_ug[1].pos = vector():set(x, -6, 0)
  men_ug[1].can_see = false

  local sq_sf, men_sf = F.enemies(x, 2, 1)
  sq_sf.smart_id = surf_home.id; sq_sf.current_action = 1
  men_sf[1].pos = vector():set(x, 0, 2)
  men_sf[1].can_see = false

  -- (a) Underground defender (y=-6) vs surface enemy overhead (y=0) without LOS/fire -> ignored!
  assert(M.task_ignores(men_ug[1], men_sf[1]) == true,
    "zat_vnz_u defender must ignore unseen surface enemy >= 4.5m overhead behind ceiling slab")

  -- (b) Surface defender (y=0) vs underground enemy underfoot (y=-6) without LOS/fire -> ignored!
  assert(M.task_ignores(men_sf[1], men_ug[1]) == true,
    "zat_vnz surface defender must ignore unseen underground enemy >= 4.5m underfoot behind ceiling slab")

  -- (c) If actually seen or under fire -> NOT ignored!
  men_ug[1].can_see = true
  assert(M.task_ignores(men_ug[1], men_sf[1]) == false,
    "ceiling separation must not ignore visible enemy")
  men_ug[1].can_see = false

  -- (d) Outdoor rooftop enemy: both lower (y=0) and upper (y=5.5) are outdoor -> NOT blocked!
  local ox = x + 300
  local out_home = make_smart(91011, "zat_yard", ox, 0, 0, "csky")
  local sq_out, men_out = F.squad("yard_def", ox, 0, 1)
  sq_out.smart_id = out_home.id; sq_out.current_action = 1
  men_out[1].pos = vector():set(ox, 0, 0); men_out[1].can_see = false
  local _, roof_foes = F.enemies(ox, 4, 1)
  roof_foes[1].pos = vector():set(ox, 5.5, 4); roof_foes[1].can_see = false
  assert(M.task_ignores(men_out[1], roof_foes[1]) == false,
    "outdoor yard defender must NOT ignore outdoor rooftop enemy")

  -- (e) Marching squad heading to zat_vnz_u (area.center.y == -6) must NOT ignore enemy inside zat_vnz_u (epos.y == -6)
  local sq_m, men_m = F.squad("march_to_u", ox, -15, 1)
  sq_m.current_action = 0; sq_m.assigned_target_id = ug_home.id
  men_m[1].pos = vector():set(x, 0, -15); men_m[1].can_see = false
  local _, ug_foes = F.enemies(x, 0, 1)
  ug_foes[1].pos = vector():set(x, -6, 0); ug_foes[1].can_see = false
  assert(M.task_ignores(men_m[1], ug_foes[1]) == false,
    "squad marching to zat_vnz_u must NOT ignore enemy at zat_vnz_u center elevation")
end)

-- 7. gw_squad_tactics same_combat_floor interior ramp tolerance
case("R16_7_same_combat_floor_interior_ramp", function()
  local x = 6000
  -- Enclosed interior corridor along +Z from z=0 to z=12 with smooth ramp rising +4.0m (grade 0.57 <= 0.65)
  F.walls({
    {x - 3.3, -2.3, x - 3.3, 14.3, 10.0},
    {x + 3.3, -2.3, x + 3.3, 14.3, 10.0},
    {x - 3.3, -2.3, x + 3.3, -2.3, 10.0},
    {x - 3.3, 14.3, x + 3.3, 14.3, 10.0},
    {x - 3.3, 9.5, x + 3.3, 9.5, 10.0}, -- block clear_to(ramp_pos, focus) so slope/jump check is decisive
  })
  F.roofs({{x - 3.5, -2.5, x + 3.5, 14.5, 9.0}})
  F.heights(function(_, pz)
    if pz <= 0 then return 0 end
    if pz >= 7 then return 4.0 end
    return 4.0 * (pz / 7.0)
  end)
  local sq, men = F.squad("ramp_in", x, 0, 1)
  local npc = men[1]
  npc.pos = vector():set(x, 0, 0)
  local focus = vector():set(x, 0, 12) -- same base floor as npc
  local ramp_pos = vector():set(x, 4.0, 7.0) -- +2.75m beyond hi=1.25 (within +-3.5m, max_dy=4.5, sh=7.0, grade=0.57)
  assert(Q.indoor(npc:position()) == true, "ramp start must be indoor")
  assert(Q.same_combat_floor(npc, ramp_pos, focus, F.time()) == true,
    "interior smooth ramp (+4.0m over 7.0m, grade 0.57) must pass same_combat_floor")

  -- Sudden jump >= 1.35m in 1m step must still be rejected indoors!
  F.heights(function(_, pz)
    if pz < 5.0 then return 0 end
    if pz < 6.0 then return 2.2 end
    return 4.0
  end)
  local _, men2 = F.squad("ramp_cliff", x, 0, 1)
  local npc2 = men2[1]
  npc2.pos = vector():set(x, 0, 0)
  assert(Q.same_combat_floor(npc2, vector():set(x, 4.0, 7.0), focus, F.time()) == false,
    "interior sudden jump >= 1.35m must be rejected by same_combat_floor")

  -- Outdoor slope > +2.0m beyond [lo, hi] remains rejected (outdoor logic untouched)
  F.walls({{x + 300 - 3.3, 9.5, x + 300 + 3.3, 9.5, 10.0}}); F.roofs({})
  F.heights(function(_, pz)
    if pz <= 0 then return 0 end
    if pz >= 7 then return 4.0 end
    return 4.0 * (pz / 7.0)
  end)
  local _, men3 = F.squad("ramp_out", x + 300, 0, 1)
  local npc3 = men3[1]
  npc3.pos = vector():set(x + 300, 0, 0)
  local out_focus = vector():set(x + 300, 0, 12)
  assert(Q.indoor(npc3:position()) == false, "outdoor test must not be indoor")
  assert(Q.same_combat_floor(npc3, vector():set(x + 300, 4.0, 7.0), out_focus, F.time()) == false,
    "outdoor +4.0m slope beyond +-2.0m window must remain false")
end)

-- 8. gw_smart_cover indoor close-range (entry >= 6.5m, stay >= 5.5m; outdoor unchanged 9/9.5/10m)
case("R16_8_smart_cover_indoor_close_range", function()
  local x = 7000
  local function attach_sc_methods(n)
    n.visual = visual
    n.gvid = active_gvid
    n.get_visual_name = function(s) return s.visual end
    n.game_vertex_id = function(s) return s.gvid or active_gvid end
    n.in_smart_cover = function(s) return s._current ~= nil end
    n.smart_cover_entered = function(s) return s._current ~= nil and not s.entry_animation end
    n.get_dest_smart_cover_name = function(s) return s._destination or "" end
    n.set_dest_smart_cover = function(s, name)
      if name then
        local se = assert(se_smart_cover.registered_smartcovers[name])
        s._destination = name
        s._current = name
        s.pos = vector():set(se.position)
      else
        s._destination = nil
        s._current = nil
      end
    end
    n.set_dest_loophole = function(s, name) s._loophole = name end
    n.use_smart_covers_only = function(s, v) s._only = v end
    n.set_movement_type = function(s, v) s._movement = v end
    n.set_smart_cover_target = function(s, t) s._target = t end
    n.set_smart_cover_target_selector = function(s, fn) s._selector = fn end
    n.set_smart_cover_target_idle = function(s) s._command = "idle" end
    n.set_smart_cover_target_fire = function(s) s._command = "fire" end
    n.set_smart_cover_target_lookout = function(s) s._command = "lookout" end
    n.set_smart_cover_target_fire_no_lookout = function(s) s._command = "blind" end
    n.in_loophole_fov = function() return true end
    n.in_loophole_range = function() return true end
  end
  local function setup_sc_pair(cx, enemy_z, is_indoor)
    SC.reset()
    servers, clients, released = {}, {}, {}
    se_smart_cover.registered_smartcovers = {}
    if is_indoor then
      F.walls({
        {cx - 8.3, -4.3, cx + 8.3, -4.3, 4.0},
        {cx - 8.3, 14.3, cx + 8.3, 14.3, 4.0},
        {cx - 8.3, -4.3, cx - 8.3, 14.3, 4.0},
        {cx + 8.3, -4.3, cx + 8.3, 14.3, 4.0},
        {cx - 2.0, 1.0, cx + 2.0, 1.0, 1.0}, -- low wall 1m in front of npc at z=0
      })
      F.roofs({{cx - 8.5, -4.5, cx + 8.5, 14.5, 3.5}})
    else
      F.walls({{cx - 2.0, 1.0, cx + 2.0, 1.0, 1.0}})
      F.roofs({})
    end
    F.native_rays(true)
    SC.configure({
      r_bool_ex = function(_, _, _, default) return default end,
      r_float_ex = function() return nil end,
    })
    local _, friends = F.squad("sc_f_" .. tostring(cx), cx, 0, 1, 1)
    local _, foes = F.enemies(cx, enemy_z, 1)
    F.engage(friends, foes)
    local n, e = friends[1], foes[1]
    e.gvid = active_gvid
    attach_sc_methods(n)
    Q.observe(n, e, F.time())
    local r = {role = "hold", anchor = n:level_vertex_id(), expire = F.time() + 10000, enemy_pos = e:position()}
    local st = {vid = n:level_vertex_id(), kind = "window", at_cover = true}
    return n, e, r, st
  end

  -- (a) Outdoor at 12.0m (< 13m) must refuse SmartCover entry (R18 CQB floor: 13m outdoor / 10m indoor)
  local n_out, e_out, r_out, st_out = setup_sc_pair(x, 12.0, false)
  F.advance(250)
  assert(SC.step(n_out, r_out, e_out, e_out:position(), F.time(), st_out) == false,
    "outdoor SmartCover must refuse entry at 12.0m (< 13m)")

  -- (b) Indoor at 9.5m (< 10m) must refuse SmartCover entry
  local n_in_too_close, e_in_tc, r_in_tc, st_in_tc = setup_sc_pair(x + 200, 9.5, true)
  assert(Q.indoor(n_in_too_close:position()) == true)
  F.advance(250)
  assert(SC.step(n_in_too_close, r_in_tc, e_in_tc, e_in_tc:position(), F.time(), st_in_tc) == false,
    "indoor SmartCover must refuse entry at 9.5m (< 10m)")

  -- (c) Indoor at 10.5m (>= 10m) enters SmartCover, stays at 9.5m (>= 9m), releases at 8.5m (< 9m)
  local n_in, e_in, r_in, st_in = setup_sc_pair(x + 400, 10.5, true)
  F.advance(250)
  assert(SC.step(n_in, r_in, e_in, e_in:position(), F.time(), st_in) == true,
    "indoor SmartCover must allow entry at 10.5m (>= 10m)")
  assert(SC.owns(n_in:id()) == true)

  F.advance(300)
  e_in.pos = vector():set(x + 400, 0, 9.5)
  assert(SC.step(n_in, r_in, e_in, e_in:position(), F.time(), st_in) == true,
    "indoor SmartCover must keep cover at 9.5m (>= 9m)")
  assert(SC.holds(n_in, e_in, e_in:position(), F.time()) == true,
    "SC.holds must agree and keep indoor cover at 9.5m")

  F.advance(300)
  e_in.pos = vector():set(x + 400, 0, 8.5)
  assert(SC.step(n_in, r_in, e_in, e_in:position(), F.time(), st_in) == false,
    "indoor SmartCover must release below 9.0m (at 8.5m)")
  assert(SC.owns(n_in:id()) == false)
end)

print(string.format("R16 UNDERGROUND & COMBAT SUMMARY: %d passed, %d failed", passed, failed))
assert(failed == 0, "R16 underground & combat tests failed")

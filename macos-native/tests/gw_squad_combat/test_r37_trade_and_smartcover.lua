-- R37 regression tests for:
--   1. trade_manager.script: module-level read-only trade_ini_cache via get_trade_ini(cfg)
--      across trade_init, load_state, and load, plus early-return on identical cfg and
--      safe handling of nil/empty/invalid trade configs.
--   2. gw_smart_cover.script: accurate weapon rejection diagnostics ("no active weapon",
--      "weapon (sniper)", "weapon (rpg)", "weapon (pistol)", "weapon (short range)"),
--      RPG exclusion in rifle() / tree_peek(), sniper/pistol exclusion intact,
--      standard rifle allowance, and mock-safe fallback when weapon_kind is absent.
--
-- Usage:
--   luajit macos-native/tests/gw_squad_combat/test_r37_trade_and_smartcover.lua

arg = arg or {}
if not arg[1] then arg[1] = "gamedata/scripts/gw_squad_combat.script" end
if not arg[2] then arg[2] = "gamedata/configs/ai_tweaks/gw_squad_combat.ltx" end

local base_dir = (arg[0] and arg[0]:match("^(.*/)")) or "macos-native/tests/gw_squad_combat/"
local script_root = arg[1]:match("^(.*/)") or "gamedata/scripts/"

local passed = 0
local function case(name, fn)
  fn()
  passed = passed + 1
  print("PASS " .. name)
end

-- ============================================================================
-- Group A: trade_manager.script caching & isolation
-- ============================================================================
local function load_trade_manager()
  local ini_calls = {}
  local total_ini_calls = 0
  local created_inis = {}
  local errors_logged = {}
  local now = 50000
  local game_sec = 100000

  local function make_game_time(sec)
    return {
      sec = sec,
      diffSec = function(self, other)
        return self.sec - (other and other.sec or 0)
      end,
    }
  end

  local cfg_specs = {
    ["misc\\trade\\trade_generic.ltx"] = {
      has_trader = true,
      buy_condition = "trade_generic_buy",
      sell_condition = "trade_generic_sell",
      buy_item_condition_factor = "0.7",
      buy_supplies = "supplies_generic",
      discounts = "discount_generic",
      discount_buy = 0.9,
      discount_sell = 1.1,
    },
    ["misc\\trade\\trade_medic.ltx"] = {
      has_trader = true,
      buy_condition = "trade_medic_buy",
      sell_condition = "trade_medic_sell",
      buy_item_condition_factor = "0.8",
      buy_supplies = "supplies_medic",
      discounts = "discount_medic",
      discount_buy = 0.75,
      discount_sell = 1.25,
    },
    ["misc\\trade\\trade_barmen.ltx"] = {
      has_trader = true,
      buy_condition = "trade_barmen_buy",
      sell_condition = "trade_barmen_sell",
      buy_item_condition_factor = "0.65",
      buy_supplies = "supplies_barmen",
      discounts = "discount_barmen",
      discount_buy = 0.8,
      discount_sell = 1.2,
    },
    ["misc\\trade\\trade_mechanic.ltx"] = {
      has_trader = true,
      buy_condition = "trade_mech_buy",
      sell_condition = "trade_mech_sell",
      buy_item_condition_factor = "0.6",
      buy_supplies = "supplies_mech",
      discounts = "discount_mech",
      discount_buy = 0.85,
      discount_sell = 1.15,
    },
    ["misc\\trade\\broken_no_trader.ltx"] = {
      has_trader = false,
    },
  }

  local function make_ini(cfg)
    local spec = cfg_specs[cfg]
    local obj = {
      _cfg = cfg,
      section_exist = function(_, sec)
        return spec ~= nil and spec.has_trader and sec == "trader"
      end,
      r_string_ex = function(_, sec, key)
        if not spec or sec ~= "trader" then return nil end
        return spec[key]
      end,
      r_float_ex = function(_, sec, key)
        if not spec then return nil end
        if sec == spec.discounts then
          if key == "buy" then return spec.discount_buy end
          if key == "sell" then return spec.discount_sell end
        end
        return nil
      end,
    }
    return obj
  end

  local function make_npc(id, name, community, alive)
    local npc = {
      _id = id,
      _name = name,
      _community = community or "csky",
      _alive = alive ~= false,
      buy_calls = {},
      sell_calls = {},
      supply_calls = {},
      cond_factors = {},
    }
    function npc:id() return self._id end
    function npc:name() return self._name end
    function npc:character_community() return self._community end
    function npc:alive() return self._alive end
    function npc:buy_condition(ini, sect) self.buy_calls[#self.buy_calls + 1] = { ini = ini, sect = sect } end
    function npc:sell_condition(ini, sect) self.sell_calls[#self.sell_calls + 1] = { ini = ini, sect = sect } end
    function npc:buy_supplies(ini, sect) self.supply_calls[#self.supply_calls + 1] = { ini = ini, sect = sect } end
    function npc:buy_item_condition_factor(v) self.cond_factors[#self.cond_factors + 1] = v end
    return npc
  end

  local function make_packet()
    local items, cursor = {}, 1
    local p = {}
    function p:w_bool(v) items[#items + 1] = v end
    function p:w_stringZ(v) items[#items + 1] = v end
    function p:w_s32(v) items[#items + 1] = v end
    function p:r_bool() local v = items[cursor]; cursor = cursor + 1; return v end
    function p:r_stringZ() local v = items[cursor]; cursor = cursor + 1; return v end
    function p:r_s32() local v = items[cursor]; cursor = cursor + 1; return v end
    return p
  end

  local env = {
    _VERSION = _VERSION,
    assert = assert, error = error, ipairs = ipairs, pairs = pairs, next = next,
    tonumber = tonumber, tostring = tostring, type = type, pcall = pcall,
    string = string, table = table, math = math,
    db = {
      actor = { id = function() return 0 end, alive = function() return true end },
      storage = {},
    },
    time_global = function() return now end,
    game = { get_game_time = function() return make_game_time(game_sec) end },
    printf = function() end,
    set_save_marker = function() end,
    empty_table = function(t)
      if not t then return {} end
      for k in pairs(t) do t[k] = nil end
      return t
    end,
    config_file_exists = function(cfg) return cfg_specs[cfg] ~= nil end,
    ini_file = function(cfg)
      total_ini_calls = total_ini_calls + 1
      ini_calls[cfg] = (ini_calls[cfg] or 0) + 1
      local ini = make_ini(cfg)
      created_inis[#created_inis + 1] = ini
      return ini
    end,
    utils = {
      valid_pathname = function(p) return type(p) == "string" and p ~= "" end,
      warn = function() end,
      error = function(fmt, ...) errors_logged[#errors_logged + 1] = string.format(fmt, ...) end,
      get_npc_trade_role = function() return nil end,
      get_community_trade_ini = function() return nil end,
    },
    xr_logic = {
      parse_condlist = function(_, _, _, str) return str end,
      pick_section_from_condlist = function(_, _, condlist) return condlist end,
    },
  }
  env._G = env

  local chunk = assert(loadfile(script_root .. "trade_manager.script"))
  setfenv(chunk, env)()

  return {
    M = env,
    ini_calls = ini_calls,
    get_total_calls = function() return total_ini_calls end,
    created_inis = created_inis,
    errors_logged = errors_logged,
    make_npc = make_npc,
    make_packet = make_packet,
    make_game_time = make_game_time,
    advance_game_sec = function(dt) game_sec = game_sec + dt end,
    advance_ms = function(dt) now = now + dt end,
  }
end

case("trade_manager: trade_init caches ini_file(cfg) across repeated calls and squad NPCs", function()
  local h = load_trade_manager()
  local M = h.M
  local generic = "misc\\trade\\trade_generic.ltx"

  -- First NPC triggers exactly 1 ini_file() parse
  local npc1 = h.make_npc(1001, "sim_csky_1")
  M.trade_init(npc1, generic)
  assert(h.ini_calls[generic] == 1 and h.get_total_calls() == 1,
    "expected exactly 1 ini_file call on first trade_init, got " .. tostring(h.ini_calls[generic]))

  -- Update npc1 to populate buy/sell conditions, supplies, and resupply_time
  M.update(npc1)
  assert(#npc1.buy_calls == 1 and npc1.buy_calls[1].sect == "trade_generic_buy")
  assert(#npc1.sell_calls == 1 and npc1.sell_calls[1].sect == "trade_generic_sell")
  assert(#npc1.supply_calls == 1 and npc1.supply_calls[1].sect == "supplies_generic")
  assert(math.abs(M.get_buy_discount(1001) - 0.9) < 1e-6)
  assert(math.abs(M.get_sell_discount(1001) - 1.1) < 1e-6)

  -- Repeated trade_init with identical cfg (PDA order unregister_npc / holds arrival setup_logic)
  -- must early-return with zero ini_file() calls AND preserve resupply_time / current_buy_supplies
  M.trade_init(npc1, generic)
  M.trade_init(npc1, generic)
  assert(h.ini_calls[generic] == 1 and h.get_total_calls() == 1,
    "repeated trade_init with same cfg must not re-parse ini_file")
  h.advance_game_sec(60)
  M.update(npc1)
  assert(#npc1.supply_calls == 1, "resupply_time must remain preserved across same-cfg trade_init")

  -- 4 more squad members sharing trade_generic.ltx must all reuse the cached ini (0 extra parses)
  local squad = {}
  for i = 2, 5 do
    local npc = h.make_npc(1000 + i, "sim_csky_" .. i)
    squad[i] = npc
    M.trade_init(npc, generic)
    M.update(npc)
    assert(npc.buy_calls[1].ini == npc1.buy_calls[1].ini, "all NPCs must share the read-only cached ini")
    assert(#npc.supply_calls == 1, "each NPC keeps its own independent resupply state")
  end
  assert(h.ini_calls[generic] == 1 and h.get_total_calls() == 1,
    "5-man squad trade_init must call ini_file only once total, got " .. tostring(h.ini_calls[generic]))

  -- Killing npc1 clears only npc1 without affecting squadmates or the shared cache
  M.on_npc_death(npc1)
  assert(M.get_buy_discount(1001) == 1, "dead npc1 trade state must be cleared")
  assert(math.abs(M.get_buy_discount(1002) - 0.9) < 1e-6, "other NPCs must remain unaffected")
  local npc6 = h.make_npc(1006, "sim_csky_6")
  M.trade_init(npc6, generic)
  assert(h.ini_calls[generic] == 1, "cache must survive individual NPC death")
end)

case("trade_manager: distinct cfg paths get separate cache entries and cfg switch stays isolated", function()
  local h = load_trade_manager()
  local M = h.M
  local generic = "misc\\trade\\trade_generic.ltx"
  local medic = "misc\\trade\\trade_medic.ltx"

  local npc_a = h.make_npc(2001, "stalker_a")
  local npc_b = h.make_npc(2002, "stalker_b")
  M.trade_init(npc_a, generic)
  M.trade_init(npc_b, generic)
  M.update(npc_a)
  M.update(npc_b)
  assert(h.ini_calls[generic] == 1 and h.get_total_calls() == 1)

  -- Switch npc_b from generic to medic: parses medic once, resets npc_b state, leaves npc_a untouched
  M.trade_init(npc_b, medic)
  M.update(npc_b)
  assert(h.ini_calls[generic] == 1 and h.ini_calls[medic] == 1 and h.get_total_calls() == 2)
  assert(math.abs(M.get_buy_discount(2001) - 0.9) < 1e-6, "npc_a must still use generic discount")
  assert(math.abs(M.get_buy_discount(2002) - 0.75) < 1e-6, "npc_b must use medic discount")
  assert(npc_b.supply_calls[#npc_b.supply_calls].sect == "supplies_medic",
    "cfg switch must reset per-NPC supply state and load new supplies")

  -- Another medic NPC hits the medic cache
  local npc_c = h.make_npc(2003, "stalker_c")
  M.trade_init(npc_c, medic)
  assert(h.ini_calls[medic] == 1 and h.get_total_calls() == 2)
end)

case("trade_manager: load_state and load share trade_ini_cache with trade_init", function()
  local h = load_trade_manager()
  local M = h.M
  local generic = "misc\\trade\\trade_generic.ltx"
  local barmen = "misc\\trade\\trade_barmen.ltx"
  local mechanic = "misc\\trade\\trade_mechanic.ltx"

  -- Warm generic via trade_init
  local npc1 = h.make_npc(3001, "npc_1")
  M.trade_init(npc1, generic)
  assert(h.ini_calls[generic] == 1)

  -- load_state for generic hits existing cache (0 extra ini_file calls)
  local npc2 = h.make_npc(3002, "npc_2")
  M.db.storage[3002] = { object = npc2 }
  local m_data = {
    trade_manager = {
      cfg_ltx = generic,
      current_buy_condition = "trade_generic_buy",
      current_sell_condition = "trade_generic_sell",
      current_buy_supplies = "supplies_generic",
      resupply_time = h.make_game_time(100000),
    },
  }
  M.load_state(3002, m_data)
  assert(h.ini_calls[generic] == 1, "load_state must reuse cached generic ini")
  assert(m_data.trade_manager == nil, "load_state must consume m_data.trade_manager")
  assert(math.abs(M.get_buy_discount(3002) - 0.9) < 1e-6)

  -- load_state for barmen populates cache once; subsequent load() reuses it
  local npc3 = h.make_npc(3003, "npc_barmen")
  M.db.storage[3003] = { object = npc3 }
  M.load_state(3003, {
    trade_manager = { cfg_ltx = barmen, resupply_time = h.make_game_time(100000) },
  })
  assert(h.ini_calls[barmen] == 1)

  local pkt_barmen = h.make_packet()
  pkt_barmen:w_bool(true)
  pkt_barmen:w_stringZ(barmen)
  pkt_barmen:w_stringZ("trade_barmen_buy")
  pkt_barmen:w_stringZ("trade_barmen_sell")
  pkt_barmen:w_stringZ("supplies_barmen")
  pkt_barmen:w_s32(1000)
  pkt_barmen:w_s32(2000)
  local npc4 = h.make_npc(3004, "npc_barmen_2")
  M.load(npc4, pkt_barmen)
  assert(h.ini_calls[barmen] == 1, "load() must hit cache populated by load_state()")
  assert(#npc4.buy_calls == 1 and npc4.buy_calls[1].sect == "trade_barmen_buy")
  assert(#npc4.sell_calls == 1 and npc4.sell_calls[1].sect == "trade_barmen_sell")
  assert(math.abs(M.get_buy_discount(3004) - 0.8) < 1e-6)

  -- load() for mechanic populates cache once; subsequent trade_init() reuses it
  local pkt_mech = h.make_packet()
  pkt_mech:w_bool(true)
  pkt_mech:w_stringZ(mechanic)
  pkt_mech:w_stringZ("trade_mech_buy")
  pkt_mech:w_stringZ("trade_mech_sell")
  pkt_mech:w_stringZ("supplies_mech")
  pkt_mech:w_s32(-1)
  pkt_mech:w_s32(-1)
  local npc5 = h.make_npc(3005, "npc_mech_1")
  M.load(npc5, pkt_mech)
  assert(h.ini_calls[mechanic] == 1)

  local npc6 = h.make_npc(3006, "npc_mech_2")
  M.trade_init(npc6, mechanic)
  assert(h.ini_calls[mechanic] == 1, "trade_init must hit cache populated by load()")
  assert(h.get_total_calls() == 3, "expected 3 total ini_file parses for 3 distinct cfgs")
end)

case("trade_manager: nil, empty, invalid, and zombied paths are handled safely", function()
  local h = load_trade_manager()
  local M = h.M

  local npc_nil = h.make_npc(4001, "npc_nil")
  M.trade_init(npc_nil, nil)
  assert(h.get_total_calls() == 0, "nil cfg must never invoke ini_file")
  assert(M.get_buy_discount(4001) == 1)

  local npc_empty = h.make_npc(4002, "npc_empty")
  M.trade_init(npc_empty, "")
  assert(h.get_total_calls() == 0, "empty cfg must never invoke ini_file")
  assert(M.get_buy_discount(4002) == 1)

  local npc_zomb = h.make_npc(4003, "npc_zomb", "zombied")
  M.trade_init(npc_zomb, "misc\\trade\\trade_generic.ltx")
  assert(h.get_total_calls() == 0, "zombied NPC must return early before ini_file")

  -- Broken config (missing [trader]) must not leave stale tm[id] or poison cache
  local broken = "misc\\trade\\broken_no_trader.ltx"
  local npc_bad = h.make_npc(4004, "npc_bad")
  M.trade_init(npc_bad, broken)
  assert(h.ini_calls[broken] == 1)
  assert(M.get_buy_discount(4004) == 1)
  assert(#h.errors_logged >= 3, "invalid configs must log utils.error")

  -- Calling again on broken config confirms invalid ini was NOT cached
  M.trade_init(npc_bad, broken)
  assert(h.ini_calls[broken] == 2, "broken config lacking [trader] must not be cached")
end)

-- ============================================================================
-- Group B: gw_smart_cover.script weapon filtering & diagnostic labels
-- ============================================================================
local _orig_getenv = os.getenv
os.getenv = function(k)
  if k == "SIM_SMART_COVER" then return "1" end
  return _orig_getenv(k)
end
dofile(base_dir .. "sim_dynamics.lua")
os.getenv = _orig_getenv

local F = assert(GW_COMBAT_FIXTURE, "GW_COMBAT_FIXTURE missing")
local SC, Q, N = F.SC, F.Q, F.N

-- Extend sim_dynamics fixture with minimal SmartCover native methods + weapon system_ini metadata
local visual = "actors\\stalker_csky\\csky_5_0"
local old_ini = ini_file
ini_file = function(path)
  if path:find("gw_smart_cover_models", 1, true) then
    return { r_bool_ex = function(_, _, key) return key == visual end }
  end
  return old_ini(path)
end

local weapon_meta = {
  wpn_gauss = { kind = "w_sniper", weapon_class = "sniper_rifle", max_radius = 500 },
  wpn_svd = { kind = "w_sniper", weapon_class = "sniper_rifle", max_radius = 200 },
  wpn_rpg7 = { kind = "w_explosive", weapon_class = "heavy_weapon", max_radius = 120 },
  wpn_pm = { kind = "w_pistol", weapon_class = "pistol", max_radius = 50 },
  wpn_bm16 = { kind = "w_shotgun", weapon_class = "shotgun", max_radius = 30 },
  wpn_ak74 = { kind = "w_rifle", weapon_class = "assault_rifle", max_radius = 150 },
}
local old_sys_ini = system_ini
system_ini = function()
  local base_sys = type(old_sys_ini) == "function" and old_sys_ini() or nil
  return {
    section_exist = function(_, sec)
      if weapon_meta[sec] then return true end
      return base_sys and base_sys:section_exist(sec) or false
    end,
    line_exist = function(_, sec, key)
      if weapon_meta[sec] then return weapon_meta[sec][key] ~= nil end
      return base_sys and base_sys:line_exist(sec, key) or false
    end,
    r_string_ex = function(_, sec, key)
      if weapon_meta[sec] then return weapon_meta[sec][key] end
      return base_sys and base_sys:r_string_ex(sec, key) or nil
    end,
    r_float_ex = function(_, sec, key)
      if weapon_meta[sec] then return weapon_meta[sec][key] end
      return base_sys and base_sys:r_float_ex(sec, key) or nil
    end,
  }
end

local P = {}; P.__index = P
function net_packet() return setmetatable({ data = {}, size = 0, cursor = 0 }, P) end
function P:put(kind, value, size) self.data[self.size] = { kind = kind, value = value, size = size }; self.size = self.size + size end
function P:get(kind) local item = assert(self.data[self.cursor]); assert(item.kind == kind); self.cursor = self.cursor + item.size; return item.value end
function P:w_begin(v) self.data, self.size, self.cursor = {}, 0, 0; self:w_u16(v) end
function P:w_tell() return self.size end
function P:r_seek(v) self.cursor = v end
function P:r_eof() return self.cursor >= self.size end
for _, entry in ipairs({ { "u8", 1 }, { "u16", 2 }, { "u32", 4 }, { "s32", 4 }, { "float", 4 }, { "bool", 1 } }) do
  local kind, width = entry[1], entry[2]
  P["w_" .. kind] = function(self, value) self:put(kind, value, width) end
  P["r_" .. kind] = function(self) return self:get(kind) end
end
function P:w_stringZ(value) self:put("string", assert(value), #value + 1) end
function P:r_stringZ() return self:get("string") end
function P:w_vec3(value) self:put("vector", vector():set(assert(value)), 12) end
function P:r_vec3() return vector():set(self:get("vector")) end

local packet_env = setmetatable({}, { __index = _G })
packet_env.this = packet_env
setfenv(assert(loadfile(script_root .. "stpk_utils.script")), packet_env)()
stpk_utils = packet_env

local profile_env = setmetatable({}, { __index = _G })
setfenv(assert(loadfile(script_root .. "gw_smart_cover_profiles.script")), profile_env)()
smart_covers = { descriptions = profile_env.definitions() }
se_smart_cover = { registered_smartcovers = {} }

local servers, clients, next_sc_id = {}, {}, 60000
local scene_walls = {}
local function seg_hit(a, b, w)
  local rx, rz, sx, sz = b.x - a.x, b.z - a.z, w[3] - w[1], w[4] - w[2]
  local den = rx * sz - rz * sx
  if math.abs(den) < 1e-9 then return nil end
  local t = ((w[1] - a.x) * sz - (w[2] - a.z) * sx) / den
  local u = ((w[1] - a.x) * rz - (w[2] - a.z) * rx) / den
  if t > 0 and t < 1 and u >= 0 and u <= 1 and a.y + (b.y - a.y) * t < w[5] then return t end
end
local function pick_solid(from, direction, range, tree_only)
  local to = vector():set(from.x + direction.x * range, from.y + direction.y * range, from.z + direction.z * range)
  local best, mat
  for _, w in ipairs(scene_walls) do
    local t = seg_hit(from, to, w)
    if t and (not best or t < best) then best, mat = t, w end
  end
  return best and (not tree_only or mat.tree) and best * range or -1
end
function level.ray_pick_cover(a, d, r) return pick_solid(a, d, r, false) end
function level.ray_pick_tree(a, d, r) return pick_solid(a, d, r, true) end
function level.ray_vision_transparency(a, d, r) return pick_solid(a, d, r, false) >= 0 and 0 or 1 end
function level.name() return "k00_marsh" end
function level.object_by_id(id) return clients[id] or F.objects[id] end

local sim = {}
function sim:create(section, pos, vid, gvid)
  next_sc_id = next_sc_id + 1
  local se = {
    id = next_sc_id, position = vector():set(pos), m_level_vertex_id = vid, m_game_vertex_id = gvid,
    _section = section, _name = section .. next_sc_id, loopholes = {},
  }
  function se:name() return self._name end
  function se:section_name() return self._section end
  function se:description() return self._description end
  function se:set_available_loopholes(v) self.available = v end
  function se:STATE_Write(packet)
    local data = {
      game_vertex_id = self.m_game_vertex_id, distance = 0, direct_control = -1,
      level_vertex_id = self.m_level_vertex_id, object_flags = 0x3bf, custom_data = "",
      story_id = -1, spawn_story_id = -1, shapes = {}, description = self._description or "",
      last_description = self.last_description or "", unk2_f32 = 0,
      enter_min_enemy_distance = 15, exit_min_enemy_distance = 10,
      is_combat_cover = 1, can_fire = 1, loopholes = self.loopholes,
    }
    stpk_utils.fill_cse_alife_object_properties_packet(data, packet)
    stpk_utils.fill_cse_shape_properties_packet(data, packet)
    stpk_utils.fill_cse_smart_cover_properties_packet(data, packet)
    stpk_utils.fill_se_smart_cover_properties_packet(data, packet)
  end
  function se:STATE_Read(packet)
    local data = {}
    stpk_utils.parse_cse_alife_object_properties_packet(data, packet)
    local count = packet:r_u8()
    for _ = 1, count do packet:r_u8(); packet:r_vec3(); packet:r_float() end
    stpk_utils.parse_cse_smart_cover_properties_packet(data, packet)
    self._description = data.description
    packet:r_stringZ()
    self.loopholes = {}
    for _ = 1, packet:r_u8() do self.loopholes[packet:r_stringZ()] = packet:r_bool() end
  end
  servers[se.id] = se
  se_smart_cover.registered_smartcovers[se:name()] = se
  return se
end
function sim:set_switch_online(id, value) local se = assert(servers[id]); se.online = value; if value then clients[id] = se end end
function sim:set_switch_offline(id, value) servers[id].switch_offline = value end
function sim:release(se) servers[se.id], clients[se.id], se_smart_cover.registered_smartcovers[se:name()] = nil, nil, nil end
function alife() return sim end

function N:get_visual_name() return self.visual or visual end
function N:game_vertex_id() return 1 end
function N:in_smart_cover() return self._current ~= nil end
function N:smart_cover_entered() return self._current ~= nil end
function N:get_dest_smart_cover_name() return self._destination or "" end
function N:set_dest_smart_cover(name)
  if name then
    local se = assert(se_smart_cover.registered_smartcovers[name])
    self._destination = name
    self._current = name
    self.pos = vector():set(se.position)
  else
    self._destination = nil
    self._current = nil
  end
end
function N:set_dest_loophole(name) self._loophole = name end
function N:use_smart_covers_only(v) self._only = v end
function N:set_movement_type(v) self._movement = v end
function N:set_smart_cover_target(v) self._target = v end
function N:set_smart_cover_target_selector(v) self._selector = v end
function N:set_smart_cover_target_idle() self._command = "idle" end
function N:set_smart_cover_target_fire() self._command = "fire" end
function N:set_smart_cover_target_lookout() self._command = "lookout" end
function N:set_smart_cover_target_fire_no_lookout() self._command = "blind" end
function N:in_loophole_fov() return true end
function N:in_loophole_range() return true end

local serial = 220000
local function setup_sc_scene(weapon_name)
  SC.reset(); F.reset()
  servers, clients = {}, {}
  se_smart_cover.registered_smartcovers = {}
  db.storage, db.used_level_vertex_ids = {}, {}
  serial = serial + 100
  local _, men = F.squad("r37_sc", serial, 0, 1, 1)
  local _, foes = F.enemies(serial, 45, 1)
  F.engage(men, foes)
  local n, e = men[1], foes[1]
  n.weapon_name = weapon_name
  db.actor = {
    id = function() return 0 end, alive = function() return true end,
    position = function() return F.vec(serial + 1000, 1000) end,
    game_vertex_id = function() return 1 end, character_community = function() return "csky" end,
  }
  scene_walls = { { serial - 5, 1, serial + 5, 1, 1.0 } }
  F.walls(scene_walls)
  SC.configure({
    r_bool_ex = function(_, _, key, default)
      if key == "debug" then return true end
      return default
    end,
    r_float_ex = function() return nil end,
  })
  Q.reset(); Q.observe(n, e, F.time())
  local r = { role = "hold", anchor = n:level_vertex_id(), expire = F.time() + 6000, enemy_pos = e:position() }
  local st = { vid = n:level_vertex_id(), kind = "window", at_cover = true }
  return n, e, r, st
end

local function capture_step_logs(n, e, r, st)
  local captured = {}
  local orig_printf = printf
  printf = function(fmt, ...)
    local p, i = { ... }, 0
    local msg = (string.gsub(fmt, "%%s", function() i = i + 1; return tostring(p[i]) end))
    captured[#captured + 1] = msg
    return orig_printf(fmt, ...)
  end
  F.advance(250)
  local ok, consumed = pcall(SC.step, n, r, e, e:position(), F.time(), st)
  printf = orig_printf
  assert(ok, consumed)
  return consumed, captured
end

local function has_log_substring(logs, needle)
  for _, line in ipairs(logs) do
    if line:find(needle, 1, true) then return true end
  end
  return false
end

local function make_trunk(cx, cz, radius)
  local sides = {}
  for i = 0, 11 do
    local a, b = i * math.pi / 6, (i + 1) * math.pi / 6
    sides[#sides + 1] = {
      cx + radius * math.cos(a), cz + radius * math.sin(a),
      cx + radius * math.cos(b), cz + radius * math.sin(b),
      5, tree = true,
    }
  end
  return sides
end

case("gw_smart_cover: sniper (wpn_gauss & wpn_svd) rejected with 'weapon (sniper)' label", function()
  for _, sec in ipairs({ "wpn_gauss", "wpn_svd" }) do
    local n, e, r, st = setup_sc_scene(sec)
    local consumed, logs = capture_step_logs(n, e, r, st)
    assert(not consumed and not SC.owns(n:id()), sec .. " must NOT enter SmartCover")
    assert(has_log_substring(logs, ": weapon (sniper)"),
      sec .. " must log 'weapon (sniper)', got: " .. table.concat(logs, " | "))
    assert(not has_log_substring(logs, ": weapon (pistol)"),
      sec .. " must NOT log misleading 'weapon (pistol)'")
    -- tree_peek must also reject sniper
    scene_walls = make_trunk(serial - 0.18, 1.46, 0.47)
    F.walls(scene_walls)
    assert(SC.tree_peek(n, st.vid, e:position()) == nil, sec .. " must be excluded by tree_peek")
  end
end)

case("gw_smart_cover: pistol (wpn_pm) rejected with 'weapon (pistol)' label", function()
  local n, e, r, st = setup_sc_scene("wpn_pm")
  local consumed, logs = capture_step_logs(n, e, r, st)
  assert(not consumed and not SC.owns(n:id()), "pistol must NOT enter SmartCover")
  assert(has_log_substring(logs, ": weapon (pistol)"),
    "pistol must log 'weapon (pistol)', got: " .. table.concat(logs, " | "))
  scene_walls = make_trunk(serial - 0.18, 1.46, 0.47)
  F.walls(scene_walls)
  assert(SC.tree_peek(n, st.vid, e:position()) == nil, "pistol must be excluded by tree_peek")
end)

case("gw_smart_cover: RPG (wpn_rpg7) rejected with 'weapon (rpg)' label and blocked in tree_peek", function()
  local n, e, r, st = setup_sc_scene("wpn_rpg7")
  local consumed, logs = capture_step_logs(n, e, r, st)
  assert(not consumed and not SC.owns(n:id()), "RPG must NOT enter SmartCover")
  assert(has_log_substring(logs, ": weapon (rpg)"),
    "RPG must log 'weapon (rpg)', got: " .. table.concat(logs, " | "))
  scene_walls = make_trunk(serial - 0.18, 1.46, 0.47)
  F.walls(scene_walls)
  assert(SC.tree_peek(n, st.vid, e:position()) == nil, "RPG must be excluded by tree_peek")
end)

case("gw_smart_cover: short-range shotgun (wpn_bm16, fr=28<38) rejected with 'weapon (short range)'", function()
  local n, e, r, st = setup_sc_scene("wpn_bm16")
  assert(Q.firing_range(n:active_item()) < 38, "wpn_bm16 test precondition: firing_range < 38")
  local consumed, logs = capture_step_logs(n, e, r, st)
  assert(not consumed and not SC.owns(n:id()), "wpn_bm16 must NOT enter SmartCover")
  assert(has_log_substring(logs, ": weapon (short range)"),
    "short-range shotgun must log 'weapon (short range)', got: " .. table.concat(logs, " | "))
  scene_walls = make_trunk(serial - 0.18, 1.46, 0.47)
  F.walls(scene_walls)
  assert(SC.tree_peek(n, st.vid, e:position()) == nil, "wpn_bm16 must be excluded by tree_peek")
end)

case("gw_smart_cover: nil active_item and non-weapon item rejected with 'no active weapon'", function()
  -- (a) nil active_item
  local n1, e1, r1, st1 = setup_sc_scene("wpn_ak74")
  n1.wpn = nil
  local consumed1, logs1 = capture_step_logs(n1, e1, r1, st1)
  assert(not consumed1 and not SC.owns(n1:id()))
  assert(has_log_substring(logs1, ": no active weapon"),
    "nil active_item must log 'no active weapon', got: " .. table.concat(logs1, " | "))

  -- (b) non-weapon active item (e.g. bolt/binoculars where IsWeapon returns false)
  local n2, e2, r2, st2 = setup_sc_scene("wpn_ak74")
  local orig_is_weapon = IsWeapon
  IsWeapon = function() return false end
  local ok, consumed2, logs2 = pcall(capture_step_logs, n2, e2, r2, st2)
  IsWeapon = orig_is_weapon
  assert(ok, consumed2)
  assert(not consumed2 and not SC.owns(n2:id()))
  assert(has_log_substring(logs2, ": no active weapon"),
    "non-weapon active_item must log 'no active weapon', got: " .. table.concat(logs2, " | "))
end)

case("gw_smart_cover: standard rifle (wpn_ak74) still enters SmartCover and tree_peek", function()
  local n, e, r, st = setup_sc_scene("wpn_ak74")
  local consumed = capture_step_logs(n, e, r, st)
  assert(consumed and SC.owns(n:id()) and n:in_smart_cover(),
    "standard rifle must enter SmartCover")
  SC.release(n, F.time())
  scene_walls = make_trunk(serial - 0.18, 1.46, 0.47)
  F.walls(scene_walls)
  assert(SC.tree_peek(n, st.vid, e:position()) ~= nil, "standard rifle must remain eligible for tree_peek")
end)

case("gw_smart_cover: mock-safe fallback when gw_squad_tactics.weapon_kind is absent", function()
  local orig_wk, orig_sniper, orig_fr = Q.weapon_kind, Q.is_sniper, Q.firing_range
  local mock_sniper, mock_fr = false, 65
  Q.weapon_kind = nil
  Q.is_sniper = function() return mock_sniper end
  Q.firing_range = function() return mock_fr end
  local ok, err = pcall(function()
    -- Standard rifle still allowed
    mock_sniper, mock_fr = false, 65
    local n1, e1, r1, st1 = setup_sc_scene("wpn_ak74")
    local c1 = capture_step_logs(n1, e1, r1, st1)
    assert(c1 and SC.owns(n1:id()), "rifle must work without weapon_kind")

    -- Sniper still rejected as sniper
    mock_sniper, mock_fr = true, 90
    local n2, e2, r2, st2 = setup_sc_scene("wpn_gauss")
    local c2, logs2 = capture_step_logs(n2, e2, r2, st2)
    assert(not c2 and has_log_substring(logs2, ": weapon (sniper)"),
      "sniper must still log 'weapon (sniper)' without weapon_kind")

    -- Short-range weapon falls back to 'weapon (short range)' without crashing
    mock_sniper, mock_fr = false, 35
    local n3, e3, r3, st3 = setup_sc_scene("wpn_pm")
    local c3, logs3 = capture_step_logs(n3, e3, r3, st3)
    assert(not c3 and has_log_substring(logs3, ": weapon (short range)"),
      "short-range fallback without weapon_kind must log 'weapon (short range)'")
  end)
  Q.weapon_kind, Q.is_sniper, Q.firing_range = orig_wk, orig_sniper, orig_fr
  assert(ok, err)
end)

-- ============================================================================
-- Group C: Static safety & line-ending invariants for modified R37 scripts
-- ============================================================================
case("R37 static invariants: syntax, CRLF, LuaJIT col0 limit, and protected config", function()
  -- gw_smart_cover.script: pure CRLF + col0 + is_sniper(weapon) preserved
  local sc_bytes = assert(io.open(script_root .. "gw_smart_cover.script", "rb")):read("*a")
  local _, sc_crlf = sc_bytes:gsub("\r\n", "")
  local _, sc_lf = sc_bytes:gsub("\n", "")
  local _, sc_cr = sc_bytes:gsub("\r", "")
  assert(sc_lf - sc_crlf == 0 and sc_cr - sc_crlf == 0,
    string.format("gw_smart_cover.script must be pure CRLF (bare_lf=%d bare_cr=%d)", sc_lf - sc_crlf, sc_cr - sc_crlf))
  assert(loadfile(script_root .. "gw_smart_cover.script"), "gw_smart_cover.script must compile")
  local sc_col0 = 0
  for line in (sc_bytes .. "\n"):gmatch("(.-)\r?\n") do
    if line:match("^local%f[%W]") then sc_col0 = sc_col0 + 1 end
  end
  assert(sc_col0 + 2 < 198, "gw_smart_cover.script col0 overflow: " .. sc_col0)
  assert(sc_bytes:find("gw_squad_tactics%.is_sniper%(weapon%)", 1, false),
    "gw_smart_cover.script must retain gw_squad_tactics.is_sniper(weapon)")

  -- trade_manager.script: compiles, col0 safe, single ini_file() call site inside get_trade_ini
  local tm_bytes = assert(io.open(script_root .. "trade_manager.script", "rb")):read("*a")
  assert(loadfile(script_root .. "trade_manager.script"), "trade_manager.script must compile")
  local tm_col0 = 0
  for line in (tm_bytes .. "\n"):gmatch("(.-)\r?\n") do
    if line:match("^local%f[%W]") then tm_col0 = tm_col0 + 1 end
  end
  assert(tm_col0 + 2 < 198, "trade_manager.script col0 overflow: " .. tm_col0)
  local ini_call_count = 0
  for _ in tm_bytes:gmatch("%f[%w_]ini_file%s*%(") do
    ini_call_count = ini_call_count + 1
  end
  assert(ini_call_count == 1, "trade_manager.script must have exactly 1 ini_file() call (inside get_trade_ini), got " .. ini_call_count)

  -- gw_squad_combat.ltx debug = true untouched
  local ltx = assert(io.open("gamedata/configs/ai_tweaks/gw_squad_combat.ltx", "rb")):read("*a")
  assert(ltx:find("debug%s*=%s*true", 1, false), "gw_squad_combat.ltx must keep debug = true")
end)

print(string.format("ALL R37 TRADE & SMARTCOVER TESTS PASSED (%d/%d)", passed, passed))

-- Unit tests for gw_ai_medkits.script, cleaned gm_armament.script, and gw_zt_version.script.
local scripts_dir = assert(arg[1], "scripts directory required")

local function read_file(path)
  local f = assert(io.open(path, "rb"))
  local s = f:read("*a"):gsub("\r\n", "\n")
  f:close()
  return s
end

local function make_ltx(sections)
  return {
    section_exist = function(_, s) return sections[s] ~= nil end,
    line_exist = function(_, s, k)
      local sec = sections[s]
      return sec ~= nil and sec[k] ~= nil
    end,
    line_count = function(_, s)
      local sec = sections[s]
      if not sec then return 0 end
      local n = 0
      for _ in pairs(sec) do n = n + 1 end
      return n
    end,
    r_bool_ex = function(_, s, k, default)
      local sec = sections[s]
      if not sec or sec[k] == nil then return default end
      return sec[k]
    end,
    r_bool = function(_, s, k)
      return sections[s][k]
    end,
    r_float_ex = function(_, s, k, default)
      local sec = sections[s]
      if not sec or sec[k] == nil then return default end
      return tonumber(sec[k]) or default
    end,
    r_u32 = function(_, s, k)
      return assert(tonumber(sections[s][k]))
    end,
    r_string_ex = function(_, s, k)
      local sec = sections[s]
      if not sec or sec[k] == nil then return nil end
      return tostring(sec[k])
    end,
    r_line = function(_, s, idx)
      local sec = sections[s]
      local keys = {}
      for k in pairs(sec or {}) do keys[#keys + 1] = k end
      table.sort(keys)
      local k = keys[idx + 1]
      return k ~= nil, k, k and tostring(sec[k]) or nil
    end,
    section_for_each = function(_, fn)
      for s in pairs(sections) do fn(s) end
    end,
  }
end

local function make_env(opts)
  opts = opts or {}
  local now = 0
  local stored = {}
  local callbacks = {}
  local spawned = {}
  local server_objects = {}
  local next_se_id = 1000
  local released_ids = {}
  local enough_ids = true
  local combat_cfg = opts.combat_cfg or {
    settings = {
      ensure_npc_medkits = true,
      ensure_npc_medkits_min = 1,
      ensure_npc_medkits_keep_vanilla_loot = true,
    }
  }
  local ignore_cfg = opts.ignore_cfg or {
    ignore_npc_names = { ignored_npc = "" },
    ignore_squad_names = { ignored_squad = "" },
  }
  local custom_armament = opts.custom_armament
  local default_armament = opts.default_armament or {
    novice_set = {
      rank = "novice",
      random_0 = "wpn_pm, 100",
    },
    veteran_set = {
      rank = "veteran",
      random_0 = "wpn_ak74, 100",
    },
  }
  local sys_sections = {
    wpn_pm = { ammo_class = "ammo_9x18_fmj", scope_status = "0", silencer_status = "0", grenade_launcher_status = "0" },
    wpn_ak74 = { ammo_class = "ammo_5.45x39_fmj", scope_status = "0", silencer_status = "0", grenade_launcher_status = "0" },
    wpn_custom_rifle = { ammo_class = "ammo_5.45x39_fmj", scope_status = "0", silencer_status = "0", grenade_launcher_status = "0" },
    ["ammo_9x18_fmj"] = {},
    ["ammo_5.45x39_fmj"] = {},
    medkit = {},
    medkit_army = {},
    medkit_scientic = {},
    medkit_script = {},
    bandage = {},
  }

  local function skey(id, name, k) return tostring(id) .. ":" .. tostring(name) .. ":" .. tostring(k) end

  local env = {
    math = math,
    table = table,
    string = string,
    pairs = pairs,
    ipairs = ipairs,
    type = type,
    tostring = tostring,
    tonumber = tonumber,
    assert = assert,
    error = error,
    pcall = pcall,
    strformat = string.format,
    printf = function() end,
    time_global = function() return now end,
    RegisterScriptCallback = function(name, fn)
      callbacks[name] = callbacks[name] or {}
      callbacks[name][#callbacks[name] + 1] = fn
    end,
    IsStalker = function(npc) return npc and npc.is_stalker ~= false end,
    IsSquad = function(sq) return sq and sq.is_squad == true end,
    IsWounded = function(npc) return npc and npc.wounded == true end,
    get_object_squad = function(npc) return npc and npc.squad or nil end,
    alife = function()
      return {
        has_enough_ids = function(_, n) return enough_ids end,
        create = function(_, sec, pos, lvid, gvid, parent_id)
          next_se_id = next_se_id + 1
          local sid = next_se_id
          local se = {
            id = sid,
            parent_id = parent_id,
            _section = sec,
            section_name = function(self) return self._section end,
          }
          server_objects[sid] = se
          spawned[#spawned + 1] = sec
          local owner = opts.npc_by_id and opts.npc_by_id[parent_id]
          if owner then
            owner.inv[#owner.inv + 1] = sec
          end
          return se
        end,
        object = function(_, sid)
          return server_objects[sid]
        end,
        release = function(_, se_obj, _no_assert)
          if se_obj and se_obj.id then
            released_ids[#released_ids + 1] = se_obj.id
            server_objects[se_obj.id] = nil
          end
        end,
      }
    end,
    config_file_exists = function(path)
      if path == "misc\\armament\\custom\\csky.ltx" then
        return custom_armament ~= nil
      end
      return false
    end,
    ini_file = function(path)
      if path == "ai_tweaks\\gw_squad_combat.ltx" then
        if opts.missing_combat_cfg then return nil end
        return make_ltx(combat_cfg)
      elseif path == "misc\\armament\\ignore.ltx" then
        return make_ltx(ignore_cfg)
      elseif path == "misc\\armament\\custom\\csky.ltx" then
        return custom_armament and make_ltx(custom_armament) or nil
      elseif path == "misc\\armament\\csky.ltx" then
        return make_ltx(default_armament)
      end
      return nil
    end,
    system_ini = function()
      return make_ltx(sys_sections)
    end,
    utils = {
      error = function(...) error("utils.error: " .. string.format(...)) end,
      warn = function() end,
      se_obj_load_var = function(id, name, k) return stored[skey(id, name, k)] end,
      se_obj_save_var = function(id, name, k, v) stored[skey(id, name, k)] = v end,
      spawn_item = function(sec, npc)
        spawned[#spawned + 1] = sec
        npc.inv[#npc.inv + 1] = sec
      end,
      find_ap_ammo = function() return nil end,
    },
    alun_utils = {
      split = function(str, sep)
        local out = {}
        local pat = sep == "| " and "[^|]+" or (sep == ", " and "[^,]+" or ("[^" .. sep:gsub("(%W)", "%%%1") .. "]+"))
        for part in str:gmatch(pat) do
          out[#out + 1] = part:match("^%s*(.-)%s*$")
        end
        return out
      end,
      parse_list = function(ini, sec, key)
        local v = ini:r_string_ex(sec, key)
        if not v or v == "" then return {} end
        local out = {}
        for part in v:gmatch("[^,]+") do
          out[#out + 1] = part:match("^%s*(.-)%s*$")
        end
        return out
      end,
      parse_list_str = function(str)
        local out = {}
        local parts = {}
        for part in str:gmatch("[^,]+") do
          parts[#parts + 1] = part:match("^%s*(.-)%s*$")
        end
        for i = 1, #parts, 2 do
          out[#out + 1] = { key = parts[i], value = tonumber(parts[i + 1]) }
        end
        return out
      end,
    },
    sim_tables = { factions = { "csky" } },
    ranks = nil,
  }
  env._G = env

  local serial = 0
  local function emit(name, ...)
    for _, fn in ipairs(callbacks[name] or {}) do
      fn(...)
    end
  end

  local function new_npc(o)
    o = o or {}
    serial = serial + 1
    local id = o.id or serial
    local name = o.name or ("npc_" .. id)
    local npc = {
      inv = o.inv or {},
      is_alive = o.alive ~= false,
      is_stalker = o.is_stalker ~= false,
      community = o.community or "csky",
      rank = o.rank or "veteran",
      enemy = o.enemy,
      wounded = o.wounded or false,
      squad = o.squad or { is_squad = true, _name = "csky_sim_squad_veteran", packed_inventory_state = o.packed },
    }
    function npc:id() return id end
    function npc:name() return name end
    function npc:alive() return self.is_alive end
    function npc:character_community() return self.community end
    function npc:rank_as_text() return self.rank end
    function npc:section() return o.section or "sim_default_csky_3" end
    function npc:position() return { x = 0, y = 0, z = 0 } end
    function npc:level_vertex_id() return 1 end
    function npc:game_vertex_id() return 1 end
    function npc:best_enemy() return self.enemy end
    function npc:iterate_inventory(fn, ctx)
      for _, sec in ipairs(self.inv) do
        local stop = fn(ctx, { section = function() return sec end })
        assert(type(stop) == "boolean", "iterate_inventory callback must return boolean")
        if stop then return end
      end
    end
    if npc.squad and not npc.squad.name then
      local sname = npc.squad._name or "squad_default"
      npc.squad.name = function() return sname end
    end
    opts.npc_by_id = opts.npc_by_id or {}
    opts.npc_by_id[id] = npc
    return npc
  end

  local function load_mod(filename)
    local mod_env = setmetatable({}, { __index = env })
    local chunk = assert(loadstring(read_file(scripts_dir .. "/" .. filename), "@" .. filename))
    setfenv(chunk, mod_env)
    chunk()
    return mod_env
  end

  return {
    env = env,
    callbacks = callbacks,
    spawned = spawned,
    stored = stored,
    server_objects = server_objects,
    released_ids = released_ids,
    set_time = function(t) now = t end,
    set_enough_ids = function(v) enough_ids = v end,
    reset_spawned = function()
      for i = #spawned, 1, -1 do spawned[i] = nil end
    end,
    new_npc = new_npc,
    emit = emit,
    load_mod = load_mod,
    skey = skey,
  }
end

local passed = 0
local function test(name, fn)
  fn()
  passed = passed + 1
  print("PASS " .. name)
end

test("1. fresh stalker with no medkit receives 1 medkit after delay and is not duplicated", function()
  local h = make_env()
  local m = h.load_mod("gw_ai_medkits.script")
  m.on_game_start()
  local npc = h.new_npc({ inv = { "wpn_ak74", "bandage" } })
  h.set_time(1000)
  h.emit("npc_on_net_spawn", npc)
  h.set_time(2000)
  h.emit("npc_on_update", npc)
  assert(#h.spawned == 0, "must wait for initial delay")
  h.set_time(2500)
  h.emit("npc_on_update", npc)
  assert(#h.spawned == 1 and h.spawned[1] == "medkit", "expected 1 medkit")
  assert(h.stored[h.skey(npc:id(), npc:name(), "gw_medkit_ensured")] == true)
  h.set_time(10000)
  h.emit("npc_on_update", npc)
  assert(#h.spawned == 1, "must not duplicate medkit")
end)

test("2. custom armament/custom/csky.ltx weapon is preserved and missing medkit is supplied", function()
  local h = make_env({
    custom_armament = {
      custom_vet = {
        rank = "veteran",
        random_0 = "wpn_custom_rifle, 100",
      }
    }
  })
  local arm = h.load_mod("gm_armament.script")
  local med = h.load_mod("gw_ai_medkits.script")
  arm.on_game_start()
  med.on_game_start()
  local npc = h.new_npc({ inv = {} })
  h.set_time(0)
  h.emit("npc_on_net_spawn", npc)
  assert(npc.inv[1] == "wpn_custom_rifle", "custom weapon must be spawned: " .. tostring(npc.inv[1]))
  h.reset_spawned()
  h.set_time(2000)
  h.emit("npc_on_update", npc)
  assert(#h.spawned == 1 and h.spawned[1] == "medkit", "missing medkit must be supplied")
  assert(npc.inv[1] == "wpn_custom_rifle", "custom weapon must remain untouched")
end)

test("3. stalker carrying medkit, medkit_army, medkit_scientic, or medkit_script gets 0 extra", function()
  for _, mk in ipairs({ "medkit", "medkit_army", "medkit_scientic", "medkit_script" }) do
    local h = make_env()
    local m = h.load_mod("gw_ai_medkits.script")
    m.on_game_start()
    local npc = h.new_npc({ inv = { mk } })
    h.set_time(0)
    h.emit("npc_on_net_spawn", npc)
    h.set_time(2000)
    h.emit("npc_on_update", npc)
    assert(#h.spawned == 0, "expected 0 spawned when carrying " .. mk)
    assert(h.stored[h.skey(npc:id(), npc:name(), "gw_medkit_ensured")] == true)
  end
end)

test("4. zombied, trader, monster, non-stalker, and ignored names/squads receive 0 medkits", function()
  local cases = {
    { community = "zombied" },
    { community = "trader" },
    { community = "monster" },
    { is_stalker = false },
    { name = "my_ignored_npc_1" },
    { squad = { is_squad = true, _name = "my_ignored_squad_9" } },
  }
  for i, o in ipairs(cases) do
    local h = make_env()
    local m = h.load_mod("gw_ai_medkits.script")
    m.on_game_start()
    local npc = h.new_npc(o)
    h.set_time(0)
    h.emit("npc_on_net_spawn", npc)
    h.set_time(5000)
    h.emit("npc_on_update", npc)
    assert(#h.spawned == 0, "case " .. i .. " should receive 0 medkits")
  end
end)

test("5. packed inventory defers check until unpacked and honors restored medkit", function()
  local h = make_env()
  local m = h.load_mod("gw_ai_medkits.script")
  m.on_game_start()
  local npc = h.new_npc({ inv = {}, packed = true })
  h.set_time(0)
  h.emit("npc_on_net_spawn", npc)
  h.set_time(2000)
  h.emit("npc_on_update", npc)
  assert(#h.spawned == 0, "must defer while packed")
  npc.inv[#npc.inv + 1] = "medkit_army"
  npc.squad.packed_inventory_state = false
  h.set_time(5000)
  h.emit("npc_on_update", npc)
  assert(#h.spawned == 0, "must honor restored medkit")
  assert(h.stored[h.skey(npc:id(), npc:name(), "gw_medkit_ensured")] == true)
end)

test("6. combat, wounded, and ID shortage safely defer until clear", function()
  local h = make_env()
  local m = h.load_mod("gw_ai_medkits.script")
  m.on_game_start()
  local npc = h.new_npc({ inv = {}, enemy = {} })
  h.set_time(0)
  h.emit("npc_on_net_spawn", npc)
  h.set_time(2000)
  h.emit("npc_on_update", npc)
  assert(#h.spawned == 0, "defer in combat")
  npc.enemy = nil
  npc.wounded = true
  h.set_time(7000)
  h.emit("npc_on_update", npc)
  assert(#h.spawned == 0, "defer when wounded")
  npc.wounded = false
  h.set_enough_ids(false)
  h.set_time(12000)
  h.emit("npc_on_update", npc)
  assert(#h.spawned == 0, "defer when low on IDs")
  h.set_enough_ids(true)
  h.set_time(17000)
  h.emit("npc_on_update", npc)
  assert(#h.spawned == 1 and h.spawned[1] == "medkit", "spawn once clear")
end)

test("7. death clears gw_medkit_ensured and pending entry", function()
  local h = make_env()
  local m = h.load_mod("gw_ai_medkits.script")
  m.on_game_start()
  local npc1 = h.new_npc({ inv = {} })
  h.set_time(0)
  h.emit("npc_on_net_spawn", npc1)
  h.set_time(2000)
  h.emit("npc_on_update", npc1)
  assert(h.stored[h.skey(npc1:id(), npc1:name(), "gw_medkit_ensured")] == true)
  h.emit("npc_on_death_callback", npc1)
  assert(h.stored[h.skey(npc1:id(), npc1:name(), "gw_medkit_ensured")] == nil)

  local npc2 = h.new_npc({ inv = {} })
  h.set_time(3000)
  h.emit("npc_on_net_spawn", npc2)
  h.emit("squad_on_npc_death", nil, { id = npc2:id(), name = function() return npc2:name() end })
  h.reset_spawned()
  h.set_time(10000)
  h.emit("npc_on_update", npc2)
  assert(#h.spawned == 0, "pending entry must be cleared on squad_on_npc_death")
end)

test("8. config false disables spawning; min=2 tops up 1 existing medkit by 1", function()
  local h_off = make_env({
    combat_cfg = { settings = { ensure_npc_medkits = false, ensure_npc_medkits_min = 2 } }
  })
  local m_off = h_off.load_mod("gw_ai_medkits.script")
  m_off.on_game_start()
  local n_off = h_off.new_npc({ inv = {} })
  h_off.set_time(0)
  h_off.emit("npc_on_net_spawn", n_off)
  h_off.set_time(5000)
  h_off.emit("npc_on_update", n_off)
  assert(#h_off.spawned == 0, "disabled config must spawn 0")

  local h2 = make_env({
    combat_cfg = { settings = { ensure_npc_medkits = true, ensure_npc_medkits_min = 2 } }
  })
  local m2 = h2.load_mod("gw_ai_medkits.script")
  m2.on_game_start()
  local n2 = h2.new_npc({ inv = { "medkit_army" } })
  h2.set_time(0)
  h2.emit("npc_on_net_spawn", n2)
  h2.set_time(2000)
  h2.emit("npc_on_update", n2)
  assert(#h2.spawned == 1 and h2.spawned[1] == "medkit", "expected top-up of 1 medkit")
end)

test("9. cleaned gm_armament.script removes check_csky_primary/csky_pending and does not upgrade saved csky NPCs", function()
  local src = read_file(scripts_dir .. "/gm_armament.script")
  assert(not src:find("check_csky_primary", 1, true), "check_csky_primary must be removed")
  assert(not src:find("csky_pending", 1, true), "csky_pending must be removed")
  assert(not src:find("csky_primary_v2", 1, true), "csky_primary_v2 must be removed")

  local h = make_env()
  local arm = h.load_mod("gm_armament.script")
  arm.on_game_start()
  local npc = h.new_npc({ community = "csky", rank = "veteran", inv = { "wpn_pm" } })
  h.stored[h.skey(npc:id(), npc:name(), "is_armament")] = true
  h.emit("npc_on_net_spawn", npc)
  h.set_time(20000)
  h.emit("npc_on_update", npc)
  assert(#h.spawned == 0, "saved csky NPC must not be upgraded")
end)

test("10. gw_zt_version.script exports Zone Tactics 1.0.1 and localized menu badge", function()
  local h = make_env()
  local v = h.load_mod("gw_zt_version.script")
  assert(v.ADDON_ID == "gw-zt")
  assert(v.NAME == "Zone Tactics", "NAME mismatch: " .. tostring(v.NAME))
  assert(v.VERSION == "1.0.1", "VERSION mismatch: " .. tostring(v.VERSION))
  assert(v.COMPAT_GW == "0.5.5")
  assert(v.LABEL == "Zone Tactics 1.0.1", "LABEL mismatch: " .. tostring(v.LABEL))

  -- Fallback without game.translate_string
  assert(v.get_menu_label() == "Zone Tactics 1.0.1")

  -- Fallback when key is unresolved
  h.env.game = { translate_string = function(k) return k end }
  assert(v.get_menu_label() == "Zone Tactics 1.0.1")

  -- Russian localization
  h.env.game = { translate_string = function(k) return k == "st_gw_addon_menu_badge" and "Тактика Зоны %s" or k end }
  assert(v.get_menu_label() == "Тактика Зоны 1.0.1", "RU badge mismatch: " .. tostring(v.get_menu_label()))

  -- English localization
  h.env.game = { translate_string = function(k) return k == "st_gw_addon_menu_badge" and "Zone Tactics %s" or k end }
  assert(v.get_menu_label() == "Zone Tactics 1.0.1", "EN badge mismatch: " .. tostring(v.get_menu_label()))

  h.env.game = nil
  v.on_game_start()
end)

test("11. script-granted medkit is removed on death while vanilla medkit remains in corpse loot", function()
  local h = make_env({
    combat_cfg = {
      settings = {
        ensure_npc_medkits = true,
        ensure_npc_medkits_min = 2,
        ensure_npc_medkits_keep_vanilla_loot = true,
      }
    }
  })
  local m = h.load_mod("gw_ai_medkits.script")
  m.on_game_start()
  local vanilla_id = 500
  h.server_objects[vanilla_id] = {
    id = vanilla_id,
    parent_id = 1,
    _section = "medkit_army",
    section_name = function(self) return self._section end,
  }
  local npc = h.new_npc({ id = 1, inv = { "medkit_army" } })
  h.set_time(0)
  h.emit("npc_on_net_spawn", npc)
  h.set_time(2000)
  h.emit("npc_on_update", npc)
  assert(#h.spawned == 1 and h.spawned[1] == "medkit", "expected 1 top-up medkit")
  local raw_ids = h.stored[h.skey(npc:id(), npc:name(), "gw_ai_medkit_ids")]
  local granted_id = assert(tonumber(raw_ids), "expected tracked medkit id")
  assert(h.server_objects[granted_id] ~= nil, "granted medkit should exist while alive")
  h.emit("npc_on_death_callback", npc)
  assert(h.server_objects[granted_id] == nil, "granted medkit must be removed on death")
  assert(h.server_objects[vanilla_id] ~= nil, "vanilla medkit must stay in corpse loot")
  assert(#h.released_ids == 1 and h.released_ids[1] == granted_id)
  assert(h.stored[h.skey(npc:id(), npc:name(), "gw_ai_medkit_ids")] == nil)
end)

test("12. consumed, transferred, or recycled medkit IDs are never released on death", function()
  local h = make_env({
    combat_cfg = {
      settings = {
        ensure_npc_medkits = true,
        ensure_npc_medkits_min = 3,
        ensure_npc_medkits_keep_vanilla_loot = true,
      }
    }
  })
  local m = h.load_mod("gw_ai_medkits.script")
  m.on_game_start()
  local npc = h.new_npc({ id = 10, inv = {} })
  h.set_time(0)
  h.emit("npc_on_net_spawn", npc)
  h.set_time(2000)
  h.emit("npc_on_update", npc)
  local ids = {}
  for tok in h.stored[h.skey(npc:id(), npc:name(), "gw_ai_medkit_ids")]:gmatch("%d+") do
    ids[#ids + 1] = tonumber(tok)
  end
  assert(#ids == 3, "expected 3 tracked ids")
  -- ID 1: already consumed
  h.server_objects[ids[1]] = nil
  -- ID 2: transferred to another owner
  h.server_objects[ids[2]].parent_id = 999
  -- ID 3: recycled into a different section
  h.server_objects[ids[3]]._section = "wpn_ak74"

  h.emit("npc_on_death_callback", npc)
  assert(#h.released_ids == 0, "must never release consumed/transferred/recycled IDs")
  assert(h.server_objects[ids[2]] ~= nil, "transferred item must remain")
  assert(h.server_objects[ids[3]] ~= nil, "recycled item must remain")
end)

test("13. keep_vanilla_loot=false leaves script-granted medkit in corpse loot", function()
  local h = make_env({
    combat_cfg = {
      settings = {
        ensure_npc_medkits = true,
        ensure_npc_medkits_min = 1,
        ensure_npc_medkits_keep_vanilla_loot = false,
      }
    }
  })
  local m = h.load_mod("gw_ai_medkits.script")
  m.on_game_start()
  local npc = h.new_npc({ id = 20, inv = {} })
  h.set_time(0)
  h.emit("npc_on_net_spawn", npc)
  h.set_time(2000)
  h.emit("npc_on_update", npc)
  local granted_id = assert(tonumber(h.stored[h.skey(npc:id(), npc:name(), "gw_ai_medkit_ids")]))
  h.emit("npc_on_death_callback", npc)
  assert(#h.released_ids == 0, "must not release when keep_vanilla_loot=false")
  assert(h.server_objects[granted_id] ~= nil, "granted medkit must stay when keep_vanilla_loot=false")
end)

test("14. m_boar.ltx and m_giant.ltx disable broken Run_Attack_* and boar avoids missing critical_hit_torso_0", function()
  local creatures_dir = scripts_dir .. "/../configs/creatures"
  for _, fname in ipairs({ "m_boar.ltx", "m_giant.ltx" }) do
    local txt = read_file(creatures_dir .. "/" .. fname)
    for line in (txt .. "\n"):gmatch("([^\n]*)\n") do
      local code = line:match("^([^;]*)") or ""
      assert(not code:match("^%s*Run_Attack_Dist%s*="), fname .. " must not have active Run_Attack_Dist: " .. line)
      assert(not code:match("^%s*Run_Attack_Delay%s*="), fname .. " must not have active Run_Attack_Delay: " .. line)
    end
  end
  local boar_txt = read_file(creatures_dir .. "/m_boar.ltx")
  for line in (boar_txt .. "\n"):gmatch("([^\n]*)\n") do
    local code = line:match("^([^;]*)") or ""
    assert(not code:find("critical_hit_torso_0", 1, true), "m_boar.ltx must not reference missing critical_hit_torso_0: " .. line)
  end
end)

print("ALL GW ZT ADDON TESTS PASSED (" .. passed .. " cases)")

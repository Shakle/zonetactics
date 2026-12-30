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
  local sys_sections = opts.sys_sections or {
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
    ranks = opts.ranks,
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

test("10. gw_zt_version.script exports Zone Tactics 1.0.6-patch1 and localized menu badge", function()
  local h = make_env()
  local v = h.load_mod("gw_zt_version.script")
  assert(v.ADDON_ID == "gw-zt")
  assert(v.NAME == "Zone Tactics", "NAME mismatch: " .. tostring(v.NAME))
  assert(v.VERSION == "1.0.6-patch1", "VERSION mismatch: " .. tostring(v.VERSION))
  assert(v.BASE_VERSION == "1.0.6", "BASE_VERSION mismatch: " .. tostring(v.BASE_VERSION))
  assert(v.PATCH == 1, "PATCH mismatch: " .. tostring(v.PATCH))
  assert(v.COMPAT_GW == "0.5.5")
  assert(v.LABEL == "Zone Tactics 1.0.6-patch1", "LABEL mismatch: " .. tostring(v.LABEL))

  -- Fallback without game.translate_string
  assert(v.get_menu_label() == "Zone Tactics 1.0.6-patch1")

  -- Fallback when key is unresolved
  h.env.game = { translate_string = function(k) return k end }
  assert(v.get_menu_label() == "Zone Tactics 1.0.6-patch1")

  -- Fallback to base badge when patch template is missing
  h.env.game = { translate_string = function(k) return k == "st_gw_addon_menu_badge" and "Тактика Зоны %s" or k end }
  assert(v.get_menu_label() == "Тактика Зоны 1.0.6-patch1", "RU base badge mismatch: " .. tostring(v.get_menu_label()))

  -- A release without a patch keeps the base badge even when the patch template exists
  v.PATCH = 0
  h.env.game = { translate_string = function(k) return k == "st_gw_addon_menu_badge_patch" and "Тактика Зоны %s - Патч %s" or k == "st_gw_addon_menu_badge" and "Тактика Зоны %s" or k end }
  assert(v.get_menu_label() == "Тактика Зоны 1.0.6-patch1", "RU release badge mismatch: " .. tostring(v.get_menu_label()))

  v.PATCH = 1
  -- Russian patch localization
  h.env.game = { translate_string = function(k) return k == "st_gw_addon_menu_badge_patch" and "Тактика Зоны %s - Патч %s" or k end }
  assert(v.get_menu_label() == "Тактика Зоны 1.0.6 - Патч 1", "RU badge mismatch: " .. tostring(v.get_menu_label()))

  -- English patch localization
  h.env.game = { translate_string = function(k) return k == "st_gw_addon_menu_badge_patch" and "Zone Tactics %s - Patch %s" or k end }
  assert(v.get_menu_label() == "Zone Tactics 1.0.6 - Patch 1", "EN badge mismatch: " .. tostring(v.get_menu_label()))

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

test("14. m_giant.ltx restores Run_Attack_* for constructor compat and m_boar.ltx disables broken Run_Attack_* / critical_hit_torso_0", function()
  local creatures_dir = scripts_dir .. "/../configs/creatures"
  local giant_txt = read_file(creatures_dir .. "/m_giant.ltx")
  local giant_has_dist, giant_has_delay = false, false
  for line in (giant_txt .. "\n"):gmatch("([^\n]*)\n") do
    local code = line:match("^([^;]*)") or ""
    if code:match("^%s*Run_Attack_Dist%s*=") then giant_has_dist = true end
    if code:match("^%s*Run_Attack_Delay%s*=") then giant_has_delay = true end
  end
  assert(giant_has_dist and giant_has_delay, "m_giant.ltx must define Run_Attack_Dist and Run_Attack_Delay for older binaries")

  local boar_txt = read_file(creatures_dir .. "/m_boar.ltx")
  for line in (boar_txt .. "\n"):gmatch("([^\n]*)\n") do
    local code = line:match("^([^;]*)") or ""
    assert(not code:match("^%s*Run_Attack_Dist%s*="), "m_boar.ltx must not have active Run_Attack_Dist: " .. line)
    assert(not code:match("^%s*Run_Attack_Delay%s*="), "m_boar.ltx must not have active Run_Attack_Delay: " .. line)
    assert(not code:find("critical_hit_torso_0", 1, true), "m_boar.ltx must not reference missing critical_hit_torso_0: " .. line)
  end
end)

local function make_strict_stalker(body, mental)
  local move = { standing = 0, crouch = 1, walk = 0, run = 1, stand = 2, line = 0 }
  local anim = { free = 0, danger = 1, panic = 2 }
  local state = { body = body or move.standing, mental = mental or anim.free }
  local npc = {
    _id = 42,
    id = function(self) return self._id end,
    alive = function() return true end,
    clsid = function() return 1 end,
    is_talking = function() return false end,
    mental_state = function() return state.mental end,
    body_state = function() return state.body end,
    target_mental_state = function() return state.mental end,
    target_body_state = function() return state.body end,
    set_body_state = function(_, b)
      if b == move.crouch and state.mental == anim.free then
        error("FATAL: set_body_state(crouch) while mental_state == free")
      end
      state.body = b
    end,
    set_mental_state = function(_, m)
      if m == anim.free and state.body == move.crouch then
        error("FATAL: set_mental_state(free) while body_state == crouch")
      end
      state.mental = m
    end,
    set_movement_type = function() end,
    set_desired_position = function() end,
    set_desired_direction = function() end,
    set_sight = function() end,
    set_path_type = function() end,
    position = function() return { x = 0, y = 0, z = 0, distance_to_sqr = function() return 100 end } end,
    direction = function() return { x = 0, y = 0, z = 1 } end,
    level_vertex_id = function() return 10 end,
    best_weapon = function() return nil end,
    active_item = function() return nil end,
    character_community = function() return "stalker" end,
    section = function() return "sim_default_stalker_0" end,
  }
  return npc, state, move, anim
end

local function make_strict_mutant(id)
  return {
    _id = id or 777,
    id = function(self) return self._id end,
    clsid = function() return 99 end,
    alive = function() return true end,
    section = function() return "boar_normal" end,
    name = function() return "boar_normal_777" end,
    position = function() return { x = 0, y = 0, z = 0, distance_to = function() return 5 end, distance_to_sqr = function() return 25 end } end,
    character_community = function() error("CharacterCommunity available only for InventoryOwner") end,
    active_item = function() error("cannot access class member active_item!") end,
    best_weapon = function() error("cannot access class member best_weapon!") end,
    best_enemy = function() error("cannot access class member best_enemy!") end,
  }
end

test("15. set_body_state/set_mental_state ordering never violates crouch+free invariant", function()
  local rt_src = read_file(scripts_dir .. "/xr_reach_task.script")
  local single_body = assert(rt_src:match("(function action_reach_task_location:single_execute%(se_obj%).-\nend)"))
  local ap_body = assert(rt_src:match("(local function attack_pace%(npc, crouch, squad, keep_danger%).-\nend)"))

  -- Exercise single_execute starting from (crouch, danger)
  do
    local npc, st, move, anim = make_strict_stalker(1, 1)
    local env = setmetatable({
      move = move, anim = anim, MAX_COUNT_ID_SIZE = 65535,
      action_reach_task_location = {},
      alife_object = function() return nil end,
    }, { __index = _G })
    local fn = assert(loadstring(single_body, "single_execute"))
    setfenv(fn, env)
    fn()
    env.action_reach_task_location.single_execute({ object = npc }, {})
    assert(st.body == move.standing and st.mental == anim.free, "single_execute must transition standing then free")
  end

  -- Exercise attack_pace for both crouch=true from (standing,free) and crouch=false from (crouch,danger)
  do
    local npc, st, move, anim = make_strict_stalker(0, 0)
    local env = setmetatable({
      move = move, anim = anim, time_global = function() return 1000 end,
      uncrouch_until = {}, math = math, type = type, level = nil,
      gw_squad_combat = nil,
    }, { __index = _G })
    local fn = assert(loadstring(ap_body .. "\nreturn attack_pace", "attack_pace"))
    setfenv(fn, env)
    local attack_pace = fn()
    attack_pace(npc, true, nil, false)
    assert(st.mental == anim.danger and st.body == move.crouch, "attack_pace(crouch=true) must set danger before crouch")
    attack_pace(npc, false, nil, false)
    assert(st.body == move.standing and st.mental == anim.free, "attack_pace(crouch=false) must set standing before free")
  end

  -- Static check: no script may call set_body_state(move.crouch) before set_mental_state(anim.danger)
  for _, spec in ipairs({
    { file = "xr_wounded.script", bad = "set_body_state%(move%.crouch%) end\n  if type%(npc%.set_mental_state%)" },
    { file = "gw_zombied.script", bad = "set_body_state%(move%.crouch%) end\n%s*if type%(npc%.set_mental_state%)" },
    { file = "xr_reach_task.script", bad = "set_body_state%(move%.crouch%)\n%s*npc:set_mental_state%(anim%.danger%)" },
  }) do
    local src = read_file(scripts_dir .. "/" .. spec.file)
    assert(not src:find(spec.bad), spec.file .. " still sets crouch before danger")
  end

  -- Verify xr_reach_task.script gather crouch has set_mental_state(anim.danger) immediately before it
  assert(rt_src:find("npc:set_mental_state%(anim%.danger%)\n%s*npc:set_body_state%(move%.crouch%)\n%s*npc:set_sight%(look%.direction, approach%.dir%)"),
    "xr_reach_task.script gather crouch must set danger immediately before crouch")
end)

test("16. bind_campfire.script ignores mutants in smart.npc_info and lights campfire for peaceful stalker", function()
  local now = 10000
  local turned_on = false
  local mutant = make_strict_mutant(501)
  local stalker = make_strict_stalker(0, 0)
  stalker._id = 502
  stalker.best_enemy = function() return nil end
  stalker.clsid = function() return 1 end
  stalker.name = function() return "sim_default_stalker_502" end

  local env = setmetatable({
    time_global = function() return now end,
    IsStalker = function(o) return o and o:clsid() == 1 end,
    IsWounded = function() return false end,
    get_object_story_id = function() return nil end,
    xr_conditions = { surge_started = function() return false end },
    xr_danger = { has_danger = function() return false end },
    db = {
      storage = {
        [501] = { object = mutant },
        [502] = { object = stalker },
      },
      campfire_table_by_smart_names = {},
    },
    SIMBOARD = {
      smarts_by_names = {
        test_smart = {
          npc_info = {
            [501] = {},
            [502] = {},
          },
        },
      },
    },
    class = function()
      return function(name)
        return setmetatable({}, { __index = function() return function() end end })
      end
    end,
    object_binder = { update = function() end, net_destroy = function() end },
    level = nil,
  }, { __index = _G })
  -- Provide a real Luabind-style class("name")(base) stub that registers the global class table.
  env.class = function(name)
    return function()
      local cls = {}
      cls.__index = cls
      env[name] = cls
      return cls
    end
  end

  local src = read_file(scripts_dir .. "/bind_campfire.script")
  local fn = assert(loadstring(src, "bind_campfire.script"))
  setfenv(fn, env)
  fn()

  local self = {
    smart_name = "test_smart",
    campfire = {
      is_on = function() return turned_on end,
      turn_on = function() turned_on = true end,
    },
  }
  env.campfire_binder.update(self, 16)
  assert(self.__peaceful_since == 10000, "peaceful stalker must start campfire timer despite mutant in smart.npc_info")
  now = 40000
  env.campfire_binder.update(self, 16)
  assert(turned_on == true, "campfire must turn on after 25s peaceful wait with mutant also in smart.npc_info")
end)

test("17. mutant objects are safe in alun_utils.is_trader, npc_death_sound, dynamic_news_helper.GetWeaponClass", function()
  local mutant = make_strict_mutant(801)
  local clsid_tbl = { script_stalker = 1, script_actor = 2, script_trader = 3, trader = 4 }
  local is_stalker = function(o, c)
    c = c or (o and o:clsid())
    return c == clsid_tbl.script_stalker or c == clsid_tbl.script_actor
  end

  -- alun_utils.is_trader
  do
    local src = read_file(scripts_dir .. "/alun_utils.script")
    local body = assert(src:match("(function is_trader%(%.%.%.%).-\nend)"))
    local env = setmetatable({ clsid = clsid_tbl, IsStalker = is_stalker, db = { storage = {} } }, { __index = _G })
    local fn = assert(loadstring(body .. "\nreturn is_trader", "is_trader"))
    setfenv(fn, env)
    local is_trader = fn()
    assert(is_trader(mutant) == false, "is_trader(mutant) must return false without calling character_community")
    assert(is_trader(nil) == false, "is_trader(nil) must return false")
  end

  -- npc_death_sound.npc_on_death_callback
  do
    local src = read_file(scripts_dir .. "/npc_death_sound.script")
    local env = setmetatable({
      IsStalker = is_stalker,
      math = { random = function() return 1 end },
      db = { actor = { position = function() return { distance_to = function() return 5 end } end } },
      RegisterScriptCallback = function() end,
    }, { __index = _G })
    local cb
    env.RegisterScriptCallback = function(name, f) if name == "npc_on_death_callback" then cb = f end end
    local fn = assert(loadstring(src, "npc_death_sound.script"))
    setfenv(fn, env)
    fn()
    env.on_game_start()
    cb(mutant) -- must not throw
  end

  -- dynamic_news_helper.GetWeaponClass
  do
    local src = read_file(scripts_dir .. "/dynamic_news_helper.script")
    local body = assert(src:match("(function GetWeaponClass%(obj%).-\nend)"))
    local env = setmetatable({ IsStalker = is_stalker }, { __index = _G })
    local fn = assert(loadstring(body .. "\nreturn GetWeaponClass", "GetWeaponClass"))
    setfenv(fn, env)
    local GetWeaponClass = fn()
    assert(GetWeaponClass(mutant) == 1, "GetWeaponClass(mutant) must return 1 without calling active_item")
  end
end)

test("18. regression guards present for active_item and character_community on mutant-reachable paths", function()
  local gsc = read_file(scripts_dir .. "/gw_squad_combat.script")
  assert(gsc:find("IsStalker%(enemy%)%) or %(type%(enemy%.id%) == \"function\" and enemy:id%(%) == 0%)%) and type%(enemy%.active_item%) == \"function\" and enemy:active_item%(%)"),
    "gw_squad_combat.script:1668 must guard enemy:active_item()")
  assert(gsc:find("local function is_zombied_npc%(npc%)\n  return npc and %(type%(IsStalker%) ~= \"function\" or IsStalker%(npc%)%)"),
    "gw_squad_combat.script is_zombied_npc must guard with IsStalker")

  local xci = read_file(scripts_dir .. "/xr_combat_ignore.script")
  assert(xci:find("hostage_list%[ene_id%] and\n%s*%(IsWounded%(enemy%) or not %(%(%(type%(IsStalker%) ~= \"function\" or IsStalker%(enemy%)%) or ene_id == 0%) and type%(enemy%.active_item%) == \"function\" and enemy:active_item%(%)%)%)"),
    "xr_combat_ignore.script:317 must guard enemy:active_item()")

  local sr = read_file(scripts_dir .. "/sr_camp.script")
  assert(sr:find("if type%(IsStalker%) == \"function\" and not IsStalker%(sole_npc%) then return end"),
    "sr_camp.script must guard sole_npc with IsStalker")

  for _, f in ipairs({ "gm_faction_leaders.script", "sim_combat_manager.script" }) do
    local s = read_file(scripts_dir .. "/" .. f)
    assert(s:find("IsStalker%(obj%) or %(type%(obj%.id%) == \"function\" and obj:id%(%) == 0%)"),
      f .. " object_character_community must guard with IsStalker")
  end

  local xrc = read_file(scripts_dir .. "/xr_conditions.script")
  assert(not xrc:find("npc_info%.se_obj:character_community%(%)"),
    "xr_conditions.script must not call npc_info.se_obj:character_community() directly")
  assert(not xrc:find("[^%w_]character_community%(npc_info%.se_obj%)"),
    "xr_conditions.script must use alife_character_community(npc_info.se_obj) for server objects")
  assert(not xrc:find("se_obj:character_community%(%)"),
    "xr_conditions.script must not call se_obj:character_community() on server objects")
  assert(xrc:find("alife_character_community%(npc_info%.se_obj%) ~= p%[2%]"),
    "xr_conditions.script is_only_community_on_jobs must use alife_character_community")
  assert(xrc:find("alife_character_community%(npc_info%.se_obj%) == p%[2%]"),
    "xr_conditions.script is_community_on_jobs must use alife_character_community")
  local arriving_hits = 0
  for _ in xrc:gmatch("alife_character_community%(se_obj%) == p%[2%]") do arriving_hits = arriving_hits + 1 end
  assert(arriving_hits == 2, "xr_conditions.script arriving checks must both use alife_character_community (got " .. arriving_hits .. ")")

  local xf = read_file(scripts_dir .. "/xrs_facer.script")
  assert(xf:find("local function is_zombied_npc%(npc%)\n  return npc ~= nil and %(type%(IsStalker%) ~= \"function\" or IsStalker%(npc%)%)"),
    "xrs_facer.script is_zombied_npc must guard with IsStalker")

  local gz = read_file(scripts_dir .. "/gw_zombied.script")
  assert(gz:find("local function is_zombied_comm%(npc%)\n  if not %(npc and %(type%(IsStalker%) ~= \"function\" or IsStalker%(npc%)%)"),
    "gw_zombied.script is_zombied_comm must guard with IsStalker")
end)

test("19. service squads cannot claim or steal wounded enemies and keep self-defense", function()
  local gsc = read_file(scripts_dir .. "/gw_squad_combat.script")
  local is_svc_src = assert(gsc:match("(local function is_service_squad%(squad%).-\nend)"))
  local wt_src = assert(gsc:match("(function wounded_taken%(npc, enemy, for_finish%).-\nend)"))
  local wma_src = assert(gsc:match("(function wounded_movement_allowed%(npc, enemy%).-\nend)"))

  local now = 10000
  local story_ids = {}
  local control_allowed = true
  local dbg_logs = {}

  local function make_pos(x)
    return {
      x = x, y = 0, z = 0,
      distance_to = function(self, o) return math.abs(self.x - o.x) end,
      distance_to_sqr = function(self, o) local d = self.x - o.x; return d * d end,
    }
  end
  local function make_squad(id, sec)
    return {
      id = id,
      _sec = sec,
      section_name = function(self) return self._sec end,
      name = function(self) return self._sec .. tostring(self.id) end,
    }
  end
  local function make_npc(id, x, squad, opts)
    opts = opts or {}
    return {
      _id = id,
      _pos = make_pos(x),
      _squad = squad,
      _alive = opts.alive ~= false,
      _wounded = opts.wounded == true,
      _is_wounded = opts.is_wounded == true,
      _companion = opts.companion == true,
      id = function(self) return self._id end,
      name = function(self) return "npc_" .. tostring(self._id) end,
      position = function(self) return self._pos end,
      alive = function(self) return self._alive end,
      wounded = function(self) return self._wounded end,
      has_info = function(self, info) return info == "npcx_is_companion" and self._companion end,
    }
  end

  local env = setmetatable({
    ENABLED = true,
    time_global = function() return now end,
    IsStalker = function(o) return o ~= nil end,
    IsSquad = function(sq) return sq ~= nil and sq.id ~= nil end,
    IsWounded = function(o) return o ~= nil and o._is_wounded == true end,
    get_object_squad = function(npc) return npc and npc._squad or nil end,
    get_object_story_id = function(id) return story_ids[id] end,
    is_companion = function(npc) return npc and npc._companion == true end,
    can_control_fighter = function() return control_allowed end,
    duty_area = function() return nil end,
    squad_mode = function() return "patrol", nil end,
    db = { storage = {} },
    dbg = function(fmt, ...) dbg_logs[#dbg_logs + 1] = string.format(fmt, ...) end,
    FIGHT = {
      wounded_claims = {},
      wounded_claim_ms = 8000,
      wounded_steal = 8,
      duty_zone = 45,
      origin_departing = function() return false end,
      finish = {
        rising_dist = 17,
        is_rising = function() return false end,
        mate_cap = function() return 60 end,
        too_far_from_mates = function() return false end,
        live_hostile_near = function() return false end,
        squad_engaged_standing = function() return false end,
        squad_has_finisher = function() return false end,
        busy = function() return false end,
      },
      defense = {
        sector_leash_sqr = function() return 40 * 40 end,
      },
    },
    xrs_kill_wounded = nil,
  }, { __index = _G })

  local chunk = is_svc_src .. "\n" .. wma_src .. "\n" .. wt_src .. "\nreturn wounded_taken, wounded_movement_allowed"
  local fn = assert(loadstring(chunk, "wounded_service_fix"))
  setfenv(fn, env)
  local wounded_taken, wounded_movement_allowed = fn()

  local enemy_wounded = make_npc(44807, 0, nil, { wounded = true, is_wounded = true })
  local enemy_standing = make_npc(44808, 0, nil, { wounded = false, is_wounded = false })
  local enemy_shooting_wounded = make_npc(44809, 0, nil, { wounded = true, is_wounded = false })
  env.db.storage[44807] = { object = enemy_wounded }

  local service_sections = {
    "army_sim_squad_trader",
    "army_sim_squad_barmen",
    "army_sim_squad_medik",
    "army_sim_squad_medic",
    "army_sim_squad_mechanic",
    "army_sim_squad_doctor",
    "army_sim_squad_explorer",
  }

  -- 1. No service squad can create a wounded claim (even with for_finish=true) or pursue via wounded_movement_allowed
  for i, sec in ipairs(service_sections) do
    local sq = make_squad(42800 + i, sec)
    local npc = make_npc(50000 + i, 20, sq)
    env.db.storage[npc._id] = { object = npc }
    assert(wounded_taken(npc, enemy_wounded, false) == true, sec .. " must ignore wounded enemy")
    assert(wounded_taken(npc, enemy_wounded, true) == true, sec .. " must ignore wounded enemy (for_finish)")
    assert(wounded_movement_allowed(npc, enemy_wounded) == false, sec .. " must not allow wounded movement")
    assert(env.FIGHT.wounded_claims[44807] == nil, sec .. " must not populate FIGHT.wounded_claims")
    -- Even if story_id is set or can_control_fighter returns false, service squad stays disallowed
    story_ids[npc._id] = "svc_story_" .. i
    control_allowed = false
    assert(wounded_movement_allowed(npc, enemy_wounded) == false, sec .. " with story_id must not allow wounded movement")
    story_ids[npc._id] = nil
    control_allowed = true
    -- Self-defense preserved for standing and shooting-back wounded enemies
    assert(wounded_taken(npc, enemy_standing, false) == false, sec .. " must keep self-defense vs standing enemy")
    assert(wounded_taken(npc, enemy_shooting_wounded, false) == false, sec .. " must keep self-defense vs shooting-back wounded enemy")
  end
  assert(#dbg_logs == 0, "service squads must not log taking a wounded enemy")

  -- 2. Combat squad claims wounded enemy normally at 74 m
  local combat_sq = make_squad(38145, "army_sim_squad_novice")
  local combat_npc = make_npc(38146, 74, combat_sq)
  env.db.storage[38146] = { object = combat_npc }
  assert(wounded_movement_allowed(combat_npc, enemy_wounded) == true, "combat squad must be allowed to pursue wounded")
  assert(wounded_taken(combat_npc, enemy_wounded, false) == false, "combat squad must claim wounded enemy")
  local claim = env.FIGHT.wounded_claims[44807]
  assert(claim and claim.squad == 38145, "combat squad must own FIGHT.wounded_claims[44807]")
  assert(#dbg_logs == 1 and dbg_logs[1]:find("army_sim_squad_novice38145 takes the wounded", 1, true),
    "combat squad claim must log normally")

  -- 3. Closer trader / barmen / medik cannot steal the active claim from the combat squad
  now = 10500
  local trader = make_npc(42858, 50, make_squad(42857, "army_sim_squad_trader"))
  local barmen = make_npc(42865, 56, make_squad(42864, "army_sim_squad_barmen"))
  local medik = make_npc(42874, 40, make_squad(42873, "army_sim_squad_medik"))
  for _, svc in ipairs({ trader, barmen, medik }) do
    env.db.storage[svc._id] = { object = svc }
    assert(wounded_taken(svc, enemy_wounded, false) == true, svc._squad._sec .. " must not steal active claim")
    assert(wounded_taken(svc, enemy_wounded, true) == true, svc._squad._sec .. " must not steal active claim (for_finish)")
    assert(env.FIGHT.wounded_claims[44807].squad == 38145, "combat squad claim must remain intact")
  end
  -- Combat squad still owns and can engage/finish the wounded enemy
  assert(wounded_taken(combat_npc, enemy_wounded, false) == false, "combat squad must keep its wounded claim")
  assert(wounded_taken(combat_npc, enemy_wounded, true) == false, "combat squad must be able to finish its wounded claim")

  -- 4. A noticeably closer combat squad can still steal normally
  local closer_sq = make_squad(39000, "army_sim_squad_advanced")
  local closer_npc = make_npc(39001, 20, closer_sq)
  env.db.storage[39001] = { object = closer_npc }
  assert(wounded_taken(closer_npc, enemy_wounded, false) == false, "closer combat squad must still steal wounded claim")
  assert(env.FIGHT.wounded_claims[44807].squad == 39000, "closer combat squad must become claim owner")
end)

test("20. gm_armament filters dead legacy scopes and unattachable slot_types while preserving valid scopes", function()
  local function count_item(list, target)
    local n = 0
    for _, s in ipairs(list) do
      if s == target then n = n + 1 end
    end
    return n
  end

  local function roll_weapon(wpn_entry, sys_sections, scope_flag)
    local spawned_all = {}
    local arm_cfg = {
      leader_set = {
        rank = "leader",
        scope = scope_flag or 0,
        random_0 = wpn_entry .. ", 100",
      },
    }
    local h = make_env({
      default_armament = arm_cfg,
      sys_sections = sys_sections,
      ranks = { get_obj_rank_name = function() return "leader" end },
    })
    local arm = h.load_mod("gm_armament.script")
    arm.on_game_start()
    for i = 1, 40 do
      local npc = h.new_npc({
        id = 60000 + i,
        name = "scope_test_npc_" .. i,
        community = "csky",
        rank = "leader",
        section = "sim_default_csky_4_leader",
        inv = {},
      })
      h.emit("npc_on_net_spawn", npc)
      for _, sec in ipairs(npc.inv) do
        spawned_all[#spawned_all + 1] = sec
      end
    end
    return spawned_all
  end

  local base_sections = {
    ["ammo_5.45x39_fmj"] = {},
    addons_table = { ps01 = "scope" },
    wpn_addon_scope = { slot_type = "99999" },
    wpn_addon_scope_bino = { slot_type = "99999" },
    scope_sentinel_99999 = { slot_type = "99999" },
    scope_sentinel_65545 = { slot_type = "65545" },
    scope_not_in_addons = { slot_type = "2" },
    ps01 = { slot_type = "2", addon_type = "base_scope" },
    wpn_stub_fallback = { ammo_class = "ammo_5.45x39_fmj", scope_status = "2", scope_name = "wpn_addon_scope" },
    wpn_stub_bino = { ammo_class = "ammo_5.45x39_fmj", scope_status = "2", scope_name = "wpn_addon_scope_bino" },
    wpn_sent_99999 = { ammo_class = "ammo_5.45x39_fmj", scope_status = "2", scope_name = "scope_sentinel_99999" },
    wpn_sent_65545 = { ammo_class = "ammo_5.45x39_fmj", scope_status = "2", scope_name = "scope_sentinel_65545" },
    wpn_unlisted = { ammo_class = "ammo_5.45x39_fmj", scope_status = "2", scope_name = "scope_not_in_addons" },
    wpn_valid_ps01 = { ammo_class = "ammo_5.45x39_fmj", scope_status = "2", scopes_sect = "wpn_addon_scope,scope_sentinel_99999,ps01" },
  }

  -- 1. defines.ltx fallback wpn_addon_scope must NEVER spawn (both random leader rolls and explicit scope=1)
  assert(count_item(roll_weapon("wpn_stub_fallback", base_sections, 0), "wpn_addon_scope") == 0,
    "wpn_addon_scope fallback must never spawn on leader rolls")
  assert(count_item(roll_weapon("wpn_stub_fallback", base_sections, 1), "wpn_addon_scope") == 0,
    "wpn_addon_scope fallback must never spawn even when scope=1")

  -- 2. wpn_addon_scope_bino, sentinel slot_type 99999/65545, and sections missing from addons_table must spawn 0
  assert(count_item(roll_weapon("wpn_stub_bino", base_sections, 1), "wpn_addon_scope_bino") == 0,
    "wpn_addon_scope_bino must never spawn")
  assert(count_item(roll_weapon("wpn_sent_99999", base_sections, 1), "scope_sentinel_99999") == 0,
    "slot_type=99999 scope must never spawn")
  assert(count_item(roll_weapon("wpn_sent_65545", base_sections, 1), "scope_sentinel_65545") == 0,
    "slot_type=65545 scope must never spawn")
  assert(count_item(roll_weapon("wpn_unlisted", base_sections, 1), "scope_not_in_addons") == 0,
    "scope missing from [addons_table] must never spawn when [addons_table] exists")

  -- 3. Valid attachable scope (ps01 in addons_table=scope, slot_type=2) still spawns and stubs in same list are ignored
  local valid_inv = roll_weapon("wpn_valid_ps01", base_sections, 1)
  assert(count_item(valid_inv, "ps01") == 40, "valid ps01 scope must spawn on all scope=1 rolls")
  assert(count_item(valid_inv, "wpn_addon_scope") == 0 and count_item(valid_inv, "scope_sentinel_99999") == 0,
    "stub scopes in mixed scopes_sect list must be filtered out")

  -- 4. Explicit |ps01 on weapon skips extra random/scope=1 duplicate spawn (only the 1 explicit ps01)
  local explicit_inv = roll_weapon("wpn_valid_ps01|ps01", base_sections, 1)
  assert(count_item(explicit_inv, "ps01") == 40, "explicit |ps01 must not spawn a second duplicate ps01")

  -- 5. Minimal mock ini without [addons_table] still rejects ^wpn_addon_scope & slot_type 99999/65545, allows normal scope
  local no_table_sections = {
    ["ammo_5.45x39_fmj"] = {},
    wpn_addon_scope = { slot_type = "2" },
    scope_sentinel_99999 = { slot_type = "99999" },
    scope_sentinel_65545 = { slot_type = "65545" },
    normal_scope = { slot_type = "2" },
    wpn_nt_stub = { ammo_class = "ammo_5.45x39_fmj", scope_status = "2", scope_name = "wpn_addon_scope" },
    wpn_nt_99999 = { ammo_class = "ammo_5.45x39_fmj", scope_status = "2", scope_name = "scope_sentinel_99999" },
    wpn_nt_65545 = { ammo_class = "ammo_5.45x39_fmj", scope_status = "2", scope_name = "scope_sentinel_65545" },
    wpn_nt_ok = { ammo_class = "ammo_5.45x39_fmj", scope_status = "2", scope_name = "normal_scope" },
  }
  assert(count_item(roll_weapon("wpn_nt_stub", no_table_sections, 1), "wpn_addon_scope") == 0,
    "no addons_table: ^wpn_addon_scope must still be rejected")
  assert(count_item(roll_weapon("wpn_nt_99999", no_table_sections, 1), "scope_sentinel_99999") == 0,
    "no addons_table: slot_type=99999 must still be rejected")
  assert(count_item(roll_weapon("wpn_nt_65545", no_table_sections, 1), "scope_sentinel_65545") == 0,
    "no addons_table: slot_type=65545 must still be rejected")
  assert(count_item(roll_weapon("wpn_nt_ok", no_table_sections, 1), "normal_scope") == 40,
    "no addons_table: valid normal_scope must still spawn")
end)

print("ALL GW ZT ADDON TESTS PASSED (" .. passed .. " cases)")

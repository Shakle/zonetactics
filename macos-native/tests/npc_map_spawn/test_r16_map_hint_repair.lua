-- Regression test for pda.fill_primary_objects() + se_zones.repair_teleport_spot_hints()
-- Verifies that already-attached spots with wiped "no hint" get repaired without duplicating spots.
local scripts_dir = assert(arg[1], "usage: luajit test_r16_map_hint_repair.lua <scripts_dir>")

local spots = {}
local added_calls, changed_calls = 0, 0

local function make_spot_key(id, t) return tostring(id) .. ":" .. tostring(t) end

level = {
  map_has_object_spot = function(id, spot_type)
    return spots[make_spot_key(id, spot_type)] and 1 or 0
  end,
  map_add_object_spot_ser = function(id, spot_type, hint)
    added_calls = added_calls + 1
    spots[make_spot_key(id, spot_type)] = hint
  end,
  map_change_spot_hint = function(id, spot_type, hint)
    changed_calls = changed_calls + 1
    if spots[make_spot_key(id, spot_type)] ~= nil then
      spots[make_spot_key(id, spot_type)] = hint
    end
  end,
  map_remove_object_spot = function(id, spot_type)
    spots[make_spot_key(id, spot_type)] = nil
  end,
}

GetString = function(s) return "TR:" .. tostring(s) end
strformat = string.format
class = function(name)
  return function(...) end
end
cse_anomalous_zone = {}
cse_torrid_zone = {}
cse_zone_visual = {}
cse_alife_space_restrictor = {
  on_register = function() end,
  switch_online = function() end,
}

local teleport_cfg = {
  zat_sr_to_jup = {enable = "true", spot = "level_changer_up", hint = "sr_to_jup_lc"},
  zat_sr_disabled = {enable = "false", spot = "level_changer_down", hint = "sr_disabled_lc"},
}
ini_file = function()
  return {
    section_exist = function(_, name) return teleport_cfg[name] ~= nil end,
    line_exist = function(_, name, key) return teleport_cfg[name] ~= nil and teleport_cfg[name][key] ~= nil end,
    r_string_ex = function(_, name, key) return teleport_cfg[name] and teleport_cfg[name][key] end,
  }
end

db = {actor = {}}
story_objects = {check_spawn_ini_for_story_id = function() end}
xr_logic = {
  parse_condlist = function(_, _, _, v) return v end,
  pick_section_from_condlist = function(_, _, v) return v end,
}

gw_location_pack_data = {
  anomaly_zone_spots = {
    {target = "zat_cave_anomal_zone_spot", hint = "zat_cave_anomal_zone_spot"},
    {target = "zat_circus_anomal_zone_spot", hint = "zat_circus_anomal_zone_spot"},
  }
}

local story_ids = {
  zat_cave_anomal_zone_spot = 101,
  zat_circus_anomal_zone_spot = 102,
  zat_a2_sr_sleep_id = 103,
}
get_story_object_id = function(name) return story_ids[name] end

-- Load real se_zones.script & pda.script into global/module env
local function load_mod(mod_name, path)
  local fh = assert(io.open(path, "rb"))
  local src = fh:read("*all")
  fh:close()
  local env = setmetatable({}, {__index = _G})
  env.class = function(name)
    local cls = {}
    env[name] = cls
    return function(...) end
  end
  local fn = assert(loadstring(src, "@" .. path))
  setfenv(fn, env)
  fn()
  _G[mod_name] = env
  return env
end

local se_zones_mod = load_mod("se_zones", scripts_dir .. "/se_zones.script")
local pda_mod = load_mod("pda", scripts_dir .. "/pda.script")

-- Simulate loaded savegame: spots ALREADY exist, but OnUIReset wiped hints to "no hint"
spots[make_spot_key(101, "primary_object")] = "no hint"
spots[make_spot_key(201, "level_changer_up")] = "no hint"
spots[make_spot_key(202, "level_changer_down")] = "no hint"

-- Simulate server entity registration during load
se_zones_mod.se_restrictor.on_register({id = 201, name = function() return "zat_sr_to_jup" end})
assert(spots[make_spot_key(201, "level_changer_up")] == "TR:sr_to_jup_lc",
  "on_register must repair existing teleport spot hint")
assert(added_calls == 0, "must not duplicate existing teleport spot")

-- Also test disabled teleport removes its spot
se_zones_mod.se_restrictor.on_register({id = 202, name = function() return "zat_sr_disabled" end})
assert(spots[make_spot_key(202, "level_changer_down")] == nil, "disabled teleport must remove spot")

-- Re-wipe teleport 201 hint to simulate OnUIReset before first actor update, then run fill_primary_objects
spots[make_spot_key(201, "level_changer_up")] = "no hint"
added_calls, changed_calls = 0, 0
pda_mod.fill_primary_objects()

assert(spots[make_spot_key(101, "primary_object")] == "zat_cave_anomal_zone_spot",
  "existing primary_object with wiped hint must be repaired")
assert(spots[make_spot_key(102, "primary_object")] == "zat_circus_anomal_zone_spot",
  "missing primary_object must be added with its hint")
assert(spots[make_spot_key(201, "level_changer_up")] == "TR:sr_to_jup_lc",
  "fill_primary_objects must repair wiped teleport hints via se_zones.repair_teleport_spot_hints")
assert(spots[make_spot_key(103, "ui_pda2_actor_sleep_location")] == "st_ui_pda_sleep_place",
  "sleep zone still added normally")
assert(added_calls == 2, "only missing zat_circus + sleep zone added (got " .. added_calls .. ")")
assert(changed_calls == 2, "repaired both existing primary_object and teleport spot (got " .. changed_calls .. ")")

print("PASS test_r16_map_hint_repair (all checks passed)")

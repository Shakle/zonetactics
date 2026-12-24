-- Regression tests for contact-cover split in marching/field squads of 3+ fighters.
-- Usage: SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/test_r16_contact_cover_split.lua gamedata/scripts/gw_squad_combat.script gamedata/configs/ai_tweaks/gw_squad_combat.ltx
assert(os.getenv("SIM_SMART_COVER") == "1", "requires SIM_SMART_COVER=1")
local base = arg[0]:match("^(.*/)") or ""
dofile(os.getenv("FIXTURE") or (base .. "sim_dynamics.lua"))

local F = assert(GW_COMBAT_FIXTURE)
local M = F.M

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

local roles_tbl = assert(find_upvalue(M.get_role, "roles"))
local FIGHT = assert(find_upvalue(M.evaluator_squad_combat.evaluate, "FIGHT"))

local function is_firing(npc)
  return npc.state ~= nil and npc.state:find("_fire", 1, true) ~= nil
end

local passed = 0
local serial = 140000
local function case(name, fn)
  F.reset()
  F.Q.reset()
  F.walls({})
  F.roofs({})
  F.heights(nil)
  F.native_rays(true)
  serial = serial + 2000
  fn(serial)
  F.walls({})
  F.roofs({})
  F.heights(nil)
  F.reset()
  passed = passed + 1
  print("PASS " .. name)
end

-- 1. 5-man squad on an open road at 38m with distinct roadside hard covers within 11m:
--    >=2 fire immediately on tick 1 while exposed teammates fan out to distinct hard covers and fire from cover.
case("1_five_man_squad_two_fire_others_take_distinct_cover", function(x)
  local _, men = F.squad("cc5", x, 0, 5, 0)
  local _, foes = F.enemies(x, 38, 2)
  men[1].pos = F.vec(x - 4, 0)
  men[2].pos = F.vec(x - 2, 0)
  men[3].pos = F.vec(x, 0)
  men[4].pos = F.vec(x + 2, 0)
  men[5].pos = F.vec(x + 4, 0)
  -- Open road in the center (x-4..x+4) with distinct roadside walls on the left & right flanks (within 6-11m)
  F.walls({
    {x - 11, 4.0, x - 6, 4.0, 1.0},
    {x + 6, 4.0, x + 11, 4.0, 1.0},
    {x - 12, 8.0, x - 6, 8.0, 1.0},
    {x + 6, 8.0, x + 12, 8.0, 1.0},
  })
  local start_vids = {}
  for i, n in ipairs(men) do
    n.ammo[1] = 100
    start_vids[i] = n:level_vertex_id()
  end
  F.engage(men, foes)
  F.tick(men, 250)

  local firing_tick1, seek_cnt = 0, 0
  local chosen_dests = {}
  for i, n in ipairs(men) do
    local st = F.scheme(n).st
    local r = roles_tbl[n:id()]
    assert(r ~= nil and (r.role == "cover" or r.role == "hold"), "fighter must enter tactical cover/hold")
    if st.at_cover and is_firing(n) and not r.contact_cover then
      firing_tick1 = firing_tick1 + 1
    end
    if r.contact_cover then
      seek_cnt = seek_cnt + 1
      assert(st.vid ~= nil and st.vid ~= start_vids[i],
        "contact_cover fighter must pick a new cover vid instead of standing in open")
      assert(st.kind == "window" or st.kind == "corner",
        "contact_cover fighter must pick hard cover (got " .. tostring(st.kind) .. ")")
      assert(not st.cover_upgrade, "contact_cover must not set st.cover_upgrade on tick 1")
      chosen_dests[#chosen_dests + 1] = FIGHT.nav.vpos(st.vid)
    end
  end
  assert(firing_tick1 >= 2, "at least 2 fighters must open fire immediately on tick 1 (got " .. firing_tick1 .. ")")
  assert(seek_cnt >= 2, "remaining exposed fighters must scatter to cover (got " .. seek_cnt .. ")")
  for a = 1, #chosen_dests do
    for b = a + 1, #chosen_dests do
      local sep = chosen_dests[a]:distance_to(chosen_dests[b])
      assert(sep >= 2.8, string.format("scattering fighters must pick distinct covers (sep=%.2fm)", sep))
    end
  end

  local covered_firing = {}
  for _ = 1, 24 do
    for _, n in ipairs(men) do
      if is_firing(n) then n.ammo[1] = math.max(10, n.ammo[1] - 1) end
    end
    F.tick(men, 250)
    for _, n in ipairs(men) do
      local st = F.scheme(n).st
      if st.at_cover and (st.kind == "window" or st.kind == "corner") and is_firing(n) then
        covered_firing[n:id()] = true
      end
    end
  end
  local cf_cnt = 0
  for _ in pairs(covered_firing) do cf_cnt = cf_cnt + 1 end
  assert(cf_cnt >= 2, "at least 2 scattering fighters must reach cover and fire from cover (got " .. cf_cnt .. ")")
end)

-- 2. 5-man squad on totally open ground with zero walls:
--    All 5 open fire immediately without running around looking for nonexistent cover.
case("2_five_man_squad_open_field_no_cover_fires_together", function(x)
  local _, men = F.squad("open5", x, 0, 5, 0)
  local _, foes = F.enemies(x, 38, 2)
  men[1].pos = F.vec(x - 10, 0)
  men[2].pos = F.vec(x - 5, 0)
  men[3].pos = F.vec(x, 0)
  men[4].pos = F.vec(x + 5, 0)
  men[5].pos = F.vec(x + 10, 0)
  for _, n in ipairs(men) do n.ammo[1] = 100 end
  F.engage(men, foes)
  F.tick(men, 250)

  local firing_cnt = 0
  for _, n in ipairs(men) do
    local st = F.scheme(n).st
    assert(st.at_cover, "with no hard cover nearby, fighter must settle at open firing line")
    if is_firing(n) then firing_cnt = firing_cnt + 1 end
  end
  assert(firing_cnt >= 4, "with zero walls, open-field squad fires immediately (got " .. firing_cnt .. ")")
end)

-- 3. 5-man squad at point-blank (< 15m) with walls nearby:
--    contact_cover must NOT trigger below 15m.
case("3_five_man_squad_point_blank_skips_contact_cover", function(x)
  local _, men = F.squad("cqb5", x, 0, 5, 0)
  local _, foes = F.enemies(x, 12, 2)
  men[1].pos = F.vec(x - 4, 0)
  men[2].pos = F.vec(x - 2, 0)
  men[3].pos = F.vec(x, 0)
  men[4].pos = F.vec(x + 2, 0)
  men[5].pos = F.vec(x + 4, 0)
  F.walls({
    {x - 6, -4.5, x + 6, -4.5, 1.0},
  })
  for _, n in ipairs(men) do n.ammo[1] = 100 end
  F.engage(men, foes)
  F.tick(men, 250)

  for _, n in ipairs(men) do
    local r = roles_tbl[n:id()]
    assert(not (r and r.contact_cover), "contact_cover must stay inactive below 15m")
  end
end)

-- 4. 2-man squad on open road at 40m with roadside walls nearby:
--    Fewer than 3 fighters -> contact_cover does not trigger, both open fire immediately.
case("4_two_man_squad_both_fire_immediately", function(x)
  local _, men = F.squad("duo", x, 0, 2, 0)
  local _, foes = F.enemies(x, 40, 1)
  men[1].pos = F.vec(x - 2.5, 0)
  men[2].pos = F.vec(x + 2.5, 0)
  F.walls({
    {x - 11, 4.5, x - 6, 4.5, 1.0},
    {x + 6, 4.5, x + 11, 4.5, 1.0},
  })
  for _, n in ipairs(men) do n.ammo[1] = 100 end
  F.engage(men, foes)
  F.tick(men, 250)

  local firing_cnt = 0
  for _, n in ipairs(men) do
    local r = roles_tbl[n:id()]
    assert(not (r and r.contact_cover), "2-man squad must not set contact_cover")
    if is_firing(n) then firing_cnt = firing_cnt + 1 end
  end
  assert(firing_cnt == 2, "both fighters in 2-man squad must fire immediately (got " .. firing_cnt .. ")")
end)

print("All " .. passed .. " R16 contact-cover split checks passed")

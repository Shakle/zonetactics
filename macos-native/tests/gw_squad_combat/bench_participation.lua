-- Participation benchmark: how many fighters of the attacking/defending squads actually fire at the same time.
-- SIM_SMART_COVER=1 luajit bench_participation.lua gw_squad_combat.script gw_squad_combat.ltx
-- Not a pass/fail suite: prints shares used to compare versions of the combat logic.
assert(os.getenv("SIM_SMART_COVER") == "1", "run with SIM_SMART_COVER=1 to load the fixture without its cases")
local base = (arg[0]:match("^(.*/)") or "")
dofile(base .. "sim_dynamics.lua")
local F = assert(GW_COMBAT_FIXTURE)
local M = F.M

local function firing(n)
  return not n.dead and not n.lying and n.ammo[1] > 0 and n.state ~= nil and n.state:find("_fire") ~= nil
end

-- Low walls give windows, tall wall pieces give corners and blind spots, like a village edge in the Marsh.
local function terrain(x0, rows)
  local w = {}
  for _, row in ipairs(rows) do
    local z, h, pieces = row[1], row[2], row[3]
    for _, p in ipairs(pieces) do w[#w + 1] = {x0 + p[1], z, x0 + p[2], z, h} end
  end
  return w
end

local function run(name, groups, foes, seconds, shoot_back)
  local all = {}
  for _, g in ipairs(groups) do for _, n in ipairs(g) do all[#all + 1] = n end end
  local ticks, shooters_sum, half, all_squads, alternation = 0, 0, 0, 0, 0
  local fire_ms, move_ms, idle_ms = {}, {}, {}
  reasons = {}
  local silence, worst_silence = {}, {}
  local close_ticks, mass_run, mass_still = 0, 0, 0
  for gi = 1, #groups do silence[gi], worst_silence[gi] = 0, 0 end
  for k = 1, seconds * 4 do
    F.tick(all, 250)
    if shoot_back and k % 6 == 0 then
      -- the defenders answer: incoming rounds near random attackers create real pressure, no damage
      for i = 1, #all, 3 do
        local n = all[(i + k) % #all + 1]
        if n.enemy then F.callbacks.npc_on_hear_callback(n, n.enemy:id(), "WPN_hit", 4, 1, n.pos) end
      end
    end
    ticks = ticks + 1
    local count, firing_groups, silent_groups = 0, 0, 0
    for gi, g in ipairs(groups) do
      local gf = 0
      for _, n in ipairs(g) do
        local id = n:id()
        if firing(n) then
          count, gf = count + 1, gf + 1
          fire_ms[id] = (fire_ms[id] or 0) + 250
        else
          local r = M.role_of and M.role_of(id)
          local role = M.get_role(id) or "none"
          local st = F.scheme and F.scheme(n) and F.scheme(n).st or {}
          local why
          if role == "move" then
            local waiting = r and r.wait_until and F.time() < r.wait_until
            why = waiting and "move:wait" or (n.dest and n.dest ~= n:level_vertex_id() and "move:run" or "move:there")
          elseif role == "free" or role == "none" then why = role
          elseif not st.at_cover then why = role .. ":walk"
          elseif st.phase == "hide" then why = role .. ":hide"
          elseif n.enemy and not n:see(n.enemy) then why = role .. ":nosight"
          else why = role .. ":other(" .. tostring(n.state) .. ")" end
          reasons[why] = (reasons[why] or 0) + 1
          if role == "move" then move_ms[id] = (move_ms[id] or 0) + 250 else idle_ms[id] = (idle_ms[id] or 0) + 250 end
        end
      end
      if gf > 0 then firing_groups = firing_groups + 1; silence[gi] = 0
      else silent_groups = silent_groups + 1; silence[gi] = silence[gi] + 250 end
      worst_silence[gi] = math.max(worst_silence[gi], silence[gi])
    end
    shooters_sum = shooters_sum + count
    -- synchronization inside the fight zone: half a squad or more running at once / standing silent at once
    for _, g in ipairs(groups) do
      local close, running, silent = true, 0, 0
      for _, n in ipairs(g) do
        if n.enemy and n.pos:distance_to(n.enemy.pos) > 50 then close = false end
        if M.get_role(n:id()) == "move" and not firing(n) then running = running + 1 end
        if not firing(n) then silent = silent + 1 end
      end
      if close then
        close_ticks = close_ticks + 1
        if running * 2 >= #g then mass_run = mass_run + 1 end
        if silent == #g then mass_still = mass_still + 1 end
      end
    end
    if os.getenv("BENCH_TRACE") == name and k % 4 == 0 then
      local row = {}
      for gi, g in ipairs(groups) do
        for _, n in ipairs(g) do
          local role = M.get_role(n:id()) or "-"
          local d = n.enemy and n.pos:distance_to(n.enemy.pos) or 0
          row[#row + 1] = string.format("%s%s%02d", firing(n) and "*" or " ", role:sub(1, 1), math.floor(d))
        end
        row[#row + 1] = "|"
      end
      print(string.format("t=%3ds %s", k / 4, table.concat(row, " ")))
    end
    if count * 2 >= #all then half = half + 1 end
    if firing_groups == #groups then all_squads = all_squads + 1 end
    if firing_groups > 0 and silent_groups > 0 then alternation = alternation + 1 end
  end
  local shares = {}
  for _, n in ipairs(all) do shares[#shares + 1] = (fire_ms[n:id()] or 0) / (seconds * 1000) end
  table.sort(shares)
  local never = 0; for _, s in ipairs(shares) do if s == 0 then never = never + 1 end end
  local ws = {}; for gi = 1, #groups do ws[#ws + 1] = string.format("%.1f", worst_silence[gi] / 1000) end
  print(string.format("%-22s fighters=%2d  mean shooters=%.2f (%.0f%%)  ticks with >=half firing=%.0f%%  all squads firing=%.0f%%" ..
    "  one squad idle while another fires=%.0f%%  fire share min/median=%.2f/%.2f  never fired=%d  worst squad silence s=%s",
    name, #all, shooters_sum / ticks, 100 * shooters_sum / ticks / #all, 100 * half / ticks, 100 * all_squads / ticks,
    100 * alternation / ticks, shares[1], shares[math.floor((#shares + 1) / 2)], never, table.concat(ws, "/")))
  if close_ticks > 0 then
    print(string.format("    in the fight zone: half a squad or more running at once %.0f%%, whole squad silent %.0f%% (of %d squad-ticks)",
      100 * mass_run / close_ticks, 100 * mass_still / close_ticks, close_ticks))
  end
  if os.getenv("BENCH_REASONS") then
    local list, total = {}, 0
    for k, v in pairs(reasons) do list[#list + 1] = {k, v}; total = total + v end
    table.sort(list, function(a, b) return a[2] > b[2] end)
    local out = {}
    for _, e in ipairs(list) do out[#out + 1] = string.format("%s %.0f%%", e[1], 100 * e[2] / (ticks * #all)) end
    print("    not firing (share of all fighter-time): " .. table.concat(out, ", "))
  end
end

local function scenario(name, fn) F.reset(); F.path_around(true); fn(name); F.path_around(false) end
local seconds = tonumber(os.getenv("BENCH_SECONDS") or "60")

scenario("three_squads_assault", function(name)
  local x = 300000
  local groups, all_foes = {}, nil
  local _, foes = F.enemies(x, 95, 4)
  for i, dx in ipairs({-25, 0, 25}) do
    local _, men = F.squad("assault" .. i, x + dx, 0, 4)
    F.engage(men, foes); groups[i] = men
  end
  F.walls(terrain(x, {
    {22, 1.0, {{-40, -28}, {-18, -6}, {4, 16}, {24, 36}}},
    {41, 3.0, {{-34, -30}, {-8, -4}, {12, 16}, {33, 37}}},
    {58, 1.0, {{-38, -22}, {-12, 2}, {10, 26}, {30, 42}}},
    {84, 1.0, {{-12, 12}}}}))
  run(name, groups, foes, seconds, true)
end)

scenario("two_squads_assault", function(name)
  local x = 310000
  local groups = {}
  local _, foes = F.enemies(x, 90, 3)
  for i, dx in ipairs({-15, 15}) do
    local _, men = F.squad("pair" .. i, x + dx, 0, 4)
    F.engage(men, foes); groups[i] = men
  end
  F.walls(terrain(x, {
    {25, 1.0, {{-30, -18}, {-10, 2}, {8, 22}}},
    {47, 3.0, {{-22, -18}, {-2, 2}, {16, 20}}},
    {63, 1.0, {{-28, -10}, {-4, 10}, {14, 28}}}}))
  run(name, groups, foes, seconds, true)
end)

scenario("one_squad_assault", function(name)
  local x = 320000
  local _, foes = F.enemies(x, 85, 3)
  local _, men = F.squad("single", x, 0, 5)
  F.engage(men, foes)
  F.walls(terrain(x, {
    {24, 1.0, {{-20, -8}, {-2, 10}, {14, 24}}},
    {44, 3.0, {{-12, -8}, {6, 10}}},
    {60, 1.0, {{-18, -4}, {2, 18}}}}))
  run(name, {men}, foes, seconds, true)
end)

scenario("garrison_defense", function(name)
  local x = 330000
  local home = F.fresh_id()
  F.smarts[home] = {is_smart = true, owning_faction = "csky", position = F.vec(x, 0)}
  local _, men = F.squad("garrison", x, 0, 5, 1, home)
  local _, foes = F.enemies(x, 60, 4)
  F.engage(men, foes)
  F.walls(terrain(x, {{10.3, 1.0, {{-14, -6}, {-3, 3}, {6, 14}}}, {14, 3.0, {{-20, -16}, {16, 20}}}}))
  run(name, {men}, foes, seconds, true)
end)

-- Marsh: reed belts block the script's static rays (positions look "blind") while the engine's eyes see through
-- them intermittently (fixture walls with w[6] == "reed").
local function reeds(x0, rows)
  local w = {}
  for _, row in ipairs(rows) do
    for _, p in ipairs(row[2]) do w[#w + 1] = {x0 + p[1], row[1], x0 + p[2], row[1], 2.0, "reed"} end
  end
  return w
end

scenario("marsh_reeds_defense", function(name)
  local x = 340000
  local home = F.fresh_id()
  F.smarts[home] = {is_smart = true, owning_faction = "csky", position = F.vec(x, 0)}
  local _, men = F.squad("reed_garrison", x, 0, 5, 1, home)
  local _, foes = F.enemies(x, 45, 4)
  F.engage(men, foes)
  F.walls(reeds(x, {{6, {{-30, 30}}}, {20, {{-25, -5}, {5, 25}}}}))
  run(name, {men}, foes, seconds, true)
end)

scenario("marsh_reeds_assault", function(name)
  local x = 350000
  local groups = {}
  local _, foes = F.enemies(x, 85, 3)
  for i, dx in ipairs({-15, 15}) do
    local _, men = F.squad("reed_assault" .. i, x + dx, 0, 4)
    F.engage(men, foes); groups[i] = men
  end
  local w = reeds(x, {{18, {{-40, -5}, {3, 40}}}, {38, {{-35, 35}}}, {60, {{-40, -10}, {-2, 40}}}})
  w[#w + 1] = {x - 12, 50, x - 4, 50, 1.0}; w[#w + 1] = {x + 4, 50, x + 12, 50, 1.0}
  F.walls(w)
  run(name, groups, foes, seconds, true)
end)

-- Balanced forces (no crush): the previous logic queued the two squads in waves.
scenario("balanced_two_squads", function(name)
  local x = 360000
  local groups = {}
  local _, foes = F.enemies(x, 80, 6)
  for i, dx in ipairs({-15, 15}) do
    local _, men = F.squad("balanced" .. i, x + dx, 0, 3)
    F.engage(men, foes); groups[i] = men
  end
  local w = reeds(x, {{30, {{-40, 40}}}, {52, {{-40, -6}, {6, 40}}}})
  F.walls(w)
  run(name, groups, foes, seconds, true)
end)

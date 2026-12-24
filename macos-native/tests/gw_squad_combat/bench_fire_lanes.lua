-- Actual ammo deltas in a small weapon model, not a count of fire-state commands.
-- The combat scripts, movement, targeting and friendly-fire checks are real; weapon timing is synthetic.
assert(os.getenv("SIM_SMART_COVER") == "1")
local base = arg[0]:match("^(.*/)") or ""
dofile(base .. "sim_dynamics.lua")
local F = assert(GW_COMBAT_FIXTURE)
local Q = F.Q
local seed = tonumber(os.getenv("SIM_SEED")) or 42
local seconds = 40

local function scenario(name, crossing, count, x)
  F.reset(); Q.reset(); db.actor = nil
  local home = F.fresh_id()
  F.smarts[home] = {is_smart = true, owning_faction = "csky", position = F.vec(x, 0)}
  local _, men = F.squad("lane_shooters", x, 0, count, 1, home)
  local _, foes = F.enemies(x, 50, 1)
  F.engage(men, foes)
  local _, screens = F.squad("friendly_screen", x, 20, count, 1, home)
  local screen_positions = {}
  for i, n in ipairs(men) do
    n.ammo[1] = 30
    n.best_weapon = function(self) return self.wpn end
    screens[i].pos = F.vec(x + (n.pos.x - x) * .6, 20)
    screen_positions[i] = vector():set(screens[i].pos)
  end
  local start = F.time()
  local first, rounds, last_round, max_gap, aim_at, previous_target, next_round, reloading = {}, {}, {}, {}, {}, {}, {}, {}, {}
  local silent, worst_silent, shots, ready_silent, moving = 0, 0, 0, 0, 0
  local window_fired, window_share, windows = {}, 0, 0
  for k = 1, seconds * 4 do
    local elapsed = k * 250
    for i, ally in ipairs(screens) do
      if crossing then
        local blocks = elapsed % 10000 <= 500
        ally.pos = vector():set(screen_positions[i])
        if not blocks then ally.pos.x = x + 25 + i * 3 end
      end
      Q.track(ally, F.time(), true)
    end
    for _, n in ipairs(men) do
      local id = n:id()
      if reloading[id] and F.time() >= reloading[id] then
        n.ammo[1], n.gun_state, reloading[id], aim_at[id] = 30, 1, nil, nil
      elseif n.ammo[1] == 0 and not reloading[id] then
        reloading[id], n.gun_state, aim_at[id] = F.time() + 1800 + (id % 4) * 150, 14, nil
      end
    end
    F.tick(men, 250)
    local now, team_round = F.time(), false
    for _, n in ipairs(men) do
      local id = n:id()
      local target = n.target and n.target.look_object or n.enemy
      local fires = n.state and n.state:find("_fire", 1, true) and n.ammo[1] > 0 and not reloading[id]
      local safe = target and Q.safe_lane(n, target:position(), now)
      if fires and safe and n:see(target) then
        if previous_target[id] ~= target:id() then aim_at[id] = nil end
        aim_at[id], previous_target[id] = aim_at[id] or now, target:id()
        if now - aim_at[id] >= 500 and now >= (next_round[id] or 0) then
          -- The model consumes real magazine values observed by gw_squad_tactics.sample on the next update.
          n.ammo[1] = n.ammo[1] - 1
          rounds[id], shots, team_round = (rounds[id] or 0) + 1, shots + 1, true
          first[id] = first[id] or now - start
          max_gap[id] = math.max(max_gap[id] or 0, now - (last_round[id] or start))
          last_round[id], next_round[id], window_fired[id] = now, now + 250 + (id % 3) * 100, true
        end
      else
        aim_at[id] = nil
        if n.ammo[1] > 0 and not reloading[id] then ready_silent = ready_silent + 250 end
      end
      if n.dest and n.dest ~= n:level_vertex_id() then moving = moving + 250 end
    end
    silent = team_round and 0 or silent + 250
    worst_silent = math.max(worst_silent, silent)
    if k % 40 == 0 then
      local active = 0; for _ in pairs(window_fired) do active = active + 1 end
      window_share, windows, window_fired = window_share + active / #men, windows + 1, {}
    end
  end
  local never, all_first, worst_gap = 0, 0, 0
  for _, n in ipairs(men) do
    local id = n:id()
    if not first[id] then never = never + 1 else all_first = math.max(all_first, first[id]) end
    worst_gap = math.max(worst_gap, max_gap[id] or seconds * 1000, F.time() - (last_round[id] or start))
  end
  if never > 0 then all_first = -1 end
  print(string.format("AMMO %s seed=%d fighters=%d rounds=%d all_first_ms=%d never=%d ten_second_share=%.4f worst_team_gap_ms=%d worst_fighter_gap_ms=%d ready_silent_ms=%d moving_ms=%d",
    name, seed, #men, shots, all_first, never, window_share / windows, worst_silent, worst_gap, ready_silent, moving))
end

scenario("standing_friend_three", false, 3, 410000)
scenario("standing_friend_five", false, 5, 420000)
scenario("brief_crossings_three", true, 3, 430000)

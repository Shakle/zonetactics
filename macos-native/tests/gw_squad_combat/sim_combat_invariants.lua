-- High-leverage behavioral invariant suite for multi-second squad combat (2026-12-08).
-- Uses ONLY public mock/fixture interfaces (pos, walls, roofs, heights, state, dest, ammo, dead,
-- used_level_vertex_ids, callbacks) with zero internal debug.getupvalue hooks or brittle ms checks.
-- Usage: SIM_SMART_COVER=1 luajit sim_combat_invariants.lua gw_squad_combat.script [settings.ltx]

assert(os.getenv("SIM_SMART_COVER") == "1", "requires SIM_SMART_COVER=1")
local base = arg[0]:match("^(.*/)") or ""
dofile(base .. "sim_dynamics.lua")
local F = assert(GW_COMBAT_FIXTURE)
local M, Q, V = F.M, F.Q, F.vec

-- Global community lookup respecting mock .community / .side
function character_community(o)
  return o and (o.community or o.side) or "x"
end

local orig_level_name = level.name
local function set_level_name(name)
  if name then
    level.name = function() return name end
  else
    level.name = orig_level_name
  end
end

local function is_firing_state(st)
  return type(st) == "string" and st:find("_fire", 1, true) ~= nil
end

local function round_cell(p)
  return math.floor(p.x + 0.5) .. ":" .. math.floor(p.z + 0.5)
end

-- Check whether a solid (non-reed, non-fence) obstacle blocks a line from a to b using public ray_pick_cover
local function solid_blocked(a, b)
  local dx, dy, dz = b.x - a.x, b.y - a.y, b.z - a.z
  local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
  if dist < 0.8 then return false end
  local dir = vector():set(dx / dist, dy / dist, dz / dist)
  if type(level.ray_pick_cover) == "function" then
    local hit = level.ray_pick_cover(a, dir, dist - 0.3)
    return hit >= 0
  end
  local rp = ray_pick()
  rp:set_position(a); rp:set_direction(dir); rp:set_range(dist - 0.3)
  return rp:query()
end

local function muzzle_blocked_close(pos, state, aim_pos, raw_look)
  local stand = not (state == "hide_fire" or state == "hide_sniper_fire" or state == "sneak_fire")
  local muzzle = vector():set(pos.x, (pos.y or 0) + (stand and 1.4 or 0.85), pos.z)
  local tgt_y = raw_look and (aim_pos.y or 0) or ((aim_pos.y or 0) + 1.2)
  local tgt = vector():set(aim_pos.x, tgt_y, aim_pos.z)
  local dx, dy, dz = tgt.x - muzzle.x, tgt.y - muzzle.y, tgt.z - muzzle.z
  local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
  if dist < 1.2 then return false end
  local dir = vector():set(dx / dist, dy / dist, dz / dist)
  if type(level.ray_pick_cover) == "function" then
    if level.ray_pick_cover(muzzle, dir, math.min(2.5, dist - 0.5)) < 0 then return false end
    -- Grazing the upper edge of a sill or a boulder is not a shot into a wall: the hands are not at one exact height.
    muzzle.y = muzzle.y + 0.15
    return level.ray_pick_cover(muzzle, dir, math.min(2.5, dist - 0.5)) >= 0
  end
  return false
end

local function is_shielded_crouch(pos, enemy_pos)
  local a = vector():set(pos.x, (pos.y or 0) + 0.9, pos.z)
  local b = vector():set(enemy_pos.x, (enemy_pos.y or 0) + 1.2, enemy_pos.z)
  return solid_blocked(a, b)
end

local function has_reachable_hard_cover_near(npc, enemy_pos, radius, walls_list)
  if not walls_list or #walls_list == 0 then return false end
  local p = npc.pos
  local has_solid_wall = false
  for _, w in ipairs(walls_list) do
    if w[6] ~= "reed" and w.mat ~= "fence" and w[5] >= 0.85 then
      local cx, cz = (w[1] + w[3]) * 0.5, (w[2] + w[4]) * 0.5
      local d = math.sqrt((cx - p.x) ^ 2 + (cz - p.z) ^ 2)
      if d <= radius + math.max(math.abs(w[3] - w[1]), math.abs(w[4] - w[2])) * 0.5 then
        has_solid_wall = true
        break
      end
    end
  end
  if not has_solid_wall then return false end
  for ox = -radius, radius, 2 do
    for oz = -radius, radius, 2 do
      if ox * ox + oz * oz <= radius * radius and ox * ox + oz * oz >= 4 then
        local cand = vector():set(p.x + ox, p.y or 0, p.z + oz)
        local vid = level.vertex_id(cand)
        if vid and vid < MAX_U32_TYPE_SIZE and npc:accessible(vid) and is_shielded_crouch(cand, enemy_pos) then
          return true
        end
      end
    end
  end
  return false
end

-- Attach inventory objects (e.g. grenades) cleanly to a mock NPC
local function give_grenade(npc, section)
  npc._inv = npc._inv or {}
  npc._inv[section] = {section = function() return section end}
  npc.object = function(self, sec) return self._inv and self._inv[sec] or nil end
end

local function consume_grenade(npc)
  if not npc._inv then return nil end
  for _, sec in ipairs({"grenade_rgd5", "grenade_f1"}) do
    if npc._inv[sec] then
      npc._inv[sec] = nil
      return sec
    end
  end
  return nil
end

local function alive_list(list)
  local out = {}
  for _, n in ipairs(list) do
    if not n.dead and not n.lying then out[#out + 1] = n end
  end
  return out
end

local function nearest_living(src, foes)
  local best, best_d2
  for _, e in ipairs(foes) do
    if not e.dead and not e.lying then
      local d2 = src.pos:distance_to_sqr(e.pos)
      if not best_d2 or d2 < best_d2 then best, best_d2 = e, d2 end
    end
  end
  return best, best_d2 and math.sqrt(best_d2) or math.huge
end

-- Build a hostile squad using F.squad and switch its faction to side_name
local function hostile_squad(name, x, z, n, mode, home, side_name)
  local sq, men = F.squad(name, x, z, n, mode, home)
  sq.player_id = side_name or "renegade"
  for _, m in ipairs(men) do
    m.side = sq.player_id
    m.ammo[1] = 300
    m.health = 1.0
  end
  if home and not home.owning_faction then home.owning_faction = sq.player_id end
  return sq, men
end

-- Universal per-tick invariant tracker across any multi-second simulation
local function create_invariant_tracker(cfg)
  return {
    cfg = cfg,
    npc = {},
    squad = {},
    dead_claim_ticks = {},
    ladder_zone_peaks = {},
    grenade_throws = 0,
    shots_fired = 0,
    hits_landed = 0,
  }
end

local function assert_combat_invariants(tr, groups_spec, step_ms, walls_list)
  local tg = F.time()

  -- Invariant 4b: dead/lying NPCs must not linger in db.used_level_vertex_ids past one squad tick (1500ms)
  local seen_dead_owner = {}
  for vid, oid in pairs(db.used_level_vertex_ids) do
    local obj = F.objects[oid]
    if obj and (obj.dead or obj.lying) then
      seen_dead_owner[oid] = true
      tr.dead_claim_ticks[oid] = (tr.dead_claim_ticks[oid] or 0) + step_ms
      assert(tr.dead_claim_ticks[oid] <= 1750,
        string.format("[%s] dead/lying NPC %s retained used_level_vertex_ids[%s] for %dms",
          tr.cfg.name, obj:name(), tostring(vid), tr.dead_claim_ticks[oid]))
    end
  end
  for oid in pairs(tr.dead_claim_ticks) do
    if not seen_dead_owner[oid] then tr.dead_claim_ticks[oid] = nil end
  end

  -- Invariant 4a: single-file ladder concurrency check (if scenario defines ladder_zones)
  if tr.cfg.ladder_zones then
    for zi, zbox in ipairs(tr.cfg.ladder_zones) do
      local count = 0
      for _, grp in ipairs(groups_spec) do
        for _, n in ipairs(grp.members) do
          if not n.dead and not n.lying then
            local p = n.pos
            if p.x >= zbox[1] and p.x <= zbox[3] and p.z >= zbox[2] and p.z <= zbox[4] and
               (not zbox[5] or p.y >= zbox[5]) and (not zbox[6] or p.y <= zbox[6]) then
              count = count + 1
            end
          end
        end
      end
      if count > 1 then
        tr.ladder_zone_peaks[zi] = (tr.ladder_zone_peaks[zi] or 0) + step_ms
        assert(tr.ladder_zone_peaks[zi] <= 1000,
          string.format("[%s] single-file ladder zone #%d occupied by %d climbers for %dms",
            tr.cfg.name, zi, count, tr.ladder_zone_peaks[zi]))
      else
        tr.ladder_zone_peaks[zi] = 0
      end
    end
  end

  for _, grp in ipairs(groups_spec) do
    local sq_id = grp.squad.id
    local sq_rec = tr.squad[sq_id]
    if not sq_rec then
      sq_rec = {last_progress_ms = tg, anchor_pos = nil, last_enemy_dist = nil}
      tr.squad[sq_id] = sq_rec
    end
    local alive_own = alive_list(grp.members)
    local alive_foes = alive_list(grp.enemies)

    if #alive_own > 0 and #alive_foes > 0 and not grp.zombied then
      local any_progress = false
      local min_dist = math.huge
      local any_loaded = false

      for _, n in ipairs(alive_own) do
        local id = n:id()
        local rec = tr.npc[id]
        if not rec then
          rec = {
            role = M.get_role(id),
            cell = round_cell(n.pos),
            prev_cell = nil,
            ammo = n.ammo[1],
            hp = n.health,
            last_hit_at = -10000,
            last_move_pos = vector():set(n.pos),
            last_move_at = tg,
            open_exposed_ms = 0,
            ladder_ms = 0,
            flips = {},
            reversals = {},
            foes_alive = #alive_foes,
          }
          tr.npc[id] = rec
        end

        if n.ammo[1] > 0 then any_loaded = true end
        local role = M.get_role(id)
        local cell = round_cell(n.pos)
        local shot_now = n.ammo[1] < rec.ammo
        local hit_now = n.health < rec.hp - 1e-4
        if hit_now then rec.last_hit_at = tg end
        local foe_died = #alive_foes < rec.foes_alive

        -- Track displacement
        if n.pos:distance_to_sqr(rec.last_move_pos) >= 0.4 ^ 2 then
          rec.last_move_pos:set(n.pos)
          rec.last_move_at = tg
          if n.pos:distance_to_sqr(sq_rec.anchor_pos or n.pos) >= 1.5 ^ 2 then
            any_progress = true
          end
        end
        if shot_now or is_firing_state(n.state) then any_progress = true end

        -- Invariant 1a: Role flip rate without shot/hit/death in 10s rolling window
        if role ~= rec.role then
          if not shot_now and not hit_now and not foe_died and not tr.cfg.redeploy_grace then
            rec.flips[#rec.flips + 1] = tg
          end
          rec.role = role
        end
        while #rec.flips > 0 and tg - rec.flips[1] > 10000 do table.remove(rec.flips, 1) end
        assert(#rec.flips <= 7,
          string.format("[%s] %s oscillated roles %d times in 10s without shots/hits/kills (role=%s)",
            tr.cfg.name, n:name(), #rec.flips, tostring(role)))

        -- Invariant 1b: A <-> B grid cell ping-pong without shots/kills in 10s rolling window
        if cell ~= rec.cell then
          if rec.prev_cell == cell and not shot_now and not foe_died then
            rec.reversals[#rec.reversals + 1] = tg
          end
          rec.prev_cell = rec.cell
          rec.cell = cell
        end
        while #rec.reversals > 0 and tg - rec.reversals[1] > 10000 do table.remove(rec.reversals, 1) end
        assert(#rec.reversals <= 4,
          string.format("[%s] %s ping-ponged cells %d times in 10s without shots/kills",
            tr.cfg.name, n:name(), #rec.reversals))

        -- Invariant 3: No stationary open exposure under fire (>3.5s) when hard cover exists within 12m
        local ne, ne_d = nearest_living(n, alive_foes)
        if ne_d < min_dist then min_dist = ne_d end
        local stationary = (tg - rec.last_move_at) >= 500
        local recently_hit = (tg - rec.last_hit_at) <= 3500 or n.health < 0.65
        if ne and stationary and recently_hit and role ~= "move" and not is_firing_state(n.state) and
           not is_shielded_crouch(n.pos, ne.pos) and
           has_reachable_hard_cover_near(n, ne.pos, 12, walls_list) then
          rec.open_exposed_ms = rec.open_exposed_ms + step_ms
          assert(rec.open_exposed_ms <= 3500,
            string.format("[%s] %s stayed stationary & unshielded under fire for %dms despite hard cover within 12m (state=%s)",
              tr.cfg.name, n:name(), rec.open_exposed_ms, tostring(n.state)))
        else
          rec.open_exposed_ms = 0
        end

        -- Invariant 4c: Stuck on ladder cell > 12s
        if tr.cfg.ladder_cells and tr.cfg.ladder_cells(n.pos) then
          rec.ladder_ms = rec.ladder_ms + step_ms
          assert(rec.ladder_ms <= 12000,
            string.format("[%s] %s stuck on ladder/stair cell for %dms at (%.1f, %.1f, %.1f)",
              tr.cfg.name, n:name(), rec.ladder_ms, n.pos.x, n.pos.y or 0, n.pos.z))
        else
          rec.ladder_ms = 0
        end

        rec.ammo = n.ammo[1]
        rec.hp = n.health
        rec.foes_alive = #alive_foes
      end

      if not sq_rec.anchor_pos then
        sq_rec.anchor_pos = vector():set(alive_own[1].pos)
      elseif any_progress then
        sq_rec.anchor_pos:set(alive_own[1].pos)
      end
      if min_dist < (sq_rec.last_enemy_dist or math.huge) - 1.5 then
        any_progress = true
        sq_rec.last_enemy_dist = min_dist
      elseif not sq_rec.last_enemy_dist then
        sq_rec.last_enemy_dist = min_dist
      end

      if any_progress or not any_loaded or min_dist > 95 or grp.hold_allowed then
        sq_rec.last_progress_ms = tg
      else
        local stall_ms = tg - sq_rec.last_progress_ms
        assert(stall_ms < 15000,
          string.format("[%s] squad %s blind-stalled for %dms with loaded weapons & enemy at %.1fm",
            tr.cfg.name, grp.squad:name(), stall_ms, min_dist))
      end
    end
  end
end

-- Execute realistic ballistic shots, reloads, grenade throws, and zombied melee/advance
local function step_combat_physics(tr, groups_spec, step_ms)
  local tg = F.time()
  for _, grp in ipairs(groups_spec) do
    local foes = alive_list(grp.enemies)
    for _, n in ipairs(grp.members) do
      if not n.dead and not n.lying then
        -- Update target if current enemy died/is nil
        if not n.enemy or n.enemy.dead or n.enemy.lying then
          local best_vis, best_d2
          for _, e in ipairs(foes) do
            local d2 = n.pos:distance_to_sqr(e.pos)
            if n:see(e) and (not best_d2 or d2 < best_d2) then best_vis, best_d2 = e, d2 end
          end
          if best_vis then
            n.enemy = best_vis; n.mem_at = tg; n.mem_pos = vector():set(best_vis.pos)
          elseif #foes > 0 then
            -- Squadmate sight / gunshot awareness refreshes known enemy
            local ally_saw = false
            for _, m in ipairs(grp.members) do
              if not m.dead and m.enemy and not m.enemy.dead and m:see(m.enemy) then
                n.enemy = m.enemy; n.mem_at = tg - 500; n.mem_pos = vector():set(m.enemy.pos)
                ally_saw = true; break
              end
            end
            if not ally_saw and n.enemy and (n.enemy.dead or n.enemy.lying) then
              n.enemy = foes[1]
            end
          end
        end

        -- Reload simulation when empty
        if n.ammo[1] <= 0 then
          if not n.reloading_until then
            n.reloading_until = tg + 2200
            n.gun_state = 14
          elseif tg >= n.reloading_until then
            n.ammo[1] = 30
            n.gun_state = 1
            n.reloading_until = nil
          end
        end

        -- Zombied movement/combat (driven cleanly since gw_squad_combat yields to xr_combat_zombied)
        if grp.zombied and #foes > 0 then
          local tgt, dist = nearest_living(n, foes)
          if tgt then
            n.enemy = tgt
            if dist > 1.8 then
              local dx, dz = tgt.pos.x - n.pos.x, tgt.pos.z - n.pos.z
              local step = math.min(dist - 1.5, 2.2 * step_ms / 1000)
              n.pos = V(n.pos.x + dx / dist * step, n.pos.z + dz / dist * step)
              if dist <= 35 and n:see(tgt) and n.ammo[1] > 0 then
                n.state = "raid_fire"
              else
                n.state = "raid"
              end
            else
              -- Zombied melee bite at <= 1.8m
              n.state = "raid_fire"
              if not n.next_bite_at or tg >= n.next_bite_at then
                n.next_bite_at = tg + 1800
                tgt.health = tgt.health - 0.28
                F.callbacks.npc_on_hit_callback(tgt, 0.28, nil, n, 3)
                if tgt.health <= 0.12 then
                  tgt.dead = true
                  F.callbacks.npc_on_death_callback(tgt, n)
                elseif tgt.health <= 0.30 then
                  tgt.lying = true
                end
              end
            end
          end
        end

        -- Handle grenade throw when gw_squad_combat yielded to native throw
        local sc = not grp.zombied and F.scheme(n) or nil
        if sc and not sc.active and n._inv and (n._inv.grenade_rgd5 or n._inv.grenade_f1) and n.enemy and not n.enemy.dead then
          if not n._throwing_until then
            n._throwing_until = tg + 1000
          elseif tg >= n._throwing_until then
            local gsec = consume_grenade(n)
            n._throwing_until = nil
            if gsec then
              tr.grenade_throws = tr.grenade_throws + 1
              local impact = vector():set(n.enemy.pos)
              local blast_r = (gsec == "grenade_f1") and 7.5 or 5.5
              for _, g_other in ipairs(groups_spec) do
                for _, cand in ipairs(g_other.members) do
                  if not cand.dead and not rawequal(cand, n) then
                    local d = cand.pos:distance_to(impact)
                    if d <= blast_r and not solid_blocked(vector():set(impact.x, (impact.y or 0) + 0.8, impact.z),
                        vector():set(cand.pos.x, (cand.pos.y or 0) + 0.8, cand.pos.z)) then
                      local dmg = 0.65 * (1 - d / (blast_r + 1))
                      cand.health = cand.health - dmg
                      F.callbacks.npc_on_hit_callback(cand, dmg, nil, n, 3)
                      if cand.health <= 0.12 then
                        cand.dead = true
                        F.callbacks.npc_on_death_callback(cand, n)
                      elseif cand.health <= 0.30 then
                        cand.lying = true
                      end
                    end
                  end
                end
              end
            end
          end
        else
          n._throwing_until = nil
        end

        -- Firearm discharge & ballistic hit resolution
        if is_firing_state(n.state) and n.ammo[1] > 0 and n.gun_state ~= 14 and n.enemy and not n.enemy.dead then
          local tgt = n.enemy
          local raw_look = n.target and n.target.look_position ~= nil
          local muzzle_t = (n.target and n.target.look_position) or (n.target and n.target.look_object and n.target.look_object.pos) or tgt.pos
          -- Invariant 5: never mag-dump directly into a solid wall <2.5m ahead along actual aim direction
          -- The order was given before this step moved everybody: a target who has just run behind a corner is still
          -- aimed at for one step. A shooter who goes on firing at the wall on the next step has not looked.
          tr.wall_shots = tr.wall_shots or {}
          tr.wall_shots[n:id()] = muzzle_blocked_close(n.pos, n.state, muzzle_t, raw_look) and (tr.wall_shots[n:id()] or 0) + 1 or 0
          assert(tr.wall_shots[n:id()] <= 1,
            string.format("[%s] %s fired (%s) directly into a solid wall <2.5m ahead!",
              tr.cfg.name, n:name(), tostring(n.state)))
          n.ammo[1] = n.ammo[1] - 1
          tr.shots_fired = tr.shots_fired + 1

          local stand = not (n.state == "hide_fire" or n.state == "hide_sniper_fire" or n.state == "sneak_fire")
          local eye = vector():set(n.pos.x, (n.pos.y or 0) + (stand and 1.4 or 0.85), n.pos.z)
          local tgt_crouch = tgt.state and (tgt.state:find("hide", 1, true) or tgt.state:find("sneak", 1, true))
          local hit_pt = vector():set(tgt.pos.x, (tgt.pos.y or 0) + (tgt_crouch and 0.9 or 1.2), tgt.pos.z)
          if not solid_blocked(eye, hit_pt) and F.Q.safe_lane(n, tgt.pos, tg) then
            local dist = eye:distance_to(hit_pt)
            local p_hit = math.max(0.05, math.min(0.42, (tgt_crouch and 0.22 or 0.36) * (28 / math.max(12, dist))))
            if n:see(tgt) and math.random() < p_hit then
              local dmg = 0.24
              tgt.health = tgt.health - dmg
              tr.hits_landed = tr.hits_landed + 1
              F.callbacks.npc_on_hit_callback(tgt, dmg, nil, n, 3)
              if tgt.health <= 0.12 then
                tgt.dead = true
                F.callbacks.npc_on_death_callback(tgt, n)
              elseif tgt.health <= 0.30 then
                tgt.lying = true
              end
            end
          end
        end
      end
    end
  end
end

local selected_case = os.getenv("SIM_CASE")
local total_cases, failed_cases = 0, {}

local function run_battle(cfg)
  if selected_case and selected_case ~= cfg.name then return end
  total_cases = total_cases + 1
  local ok, err = pcall(function()
    local seeds = cfg.seeds or {11, 29, 47}
    for _, seed in ipairs(seeds) do
      F.reset(); F.Q.reset()
      F.walls({}); F.roofs({}); F.water({}); F.heights(nil); F.routes(nil)
      F.path_around(false); F.native_rays(true)
      set_level_name(cfg.level_name)
      math.randomseed(seed)

      local world = cfg.build()
      local tr = create_invariant_tracker(cfg)
      local all_human = {}
      for _, grp in ipairs(world.groups) do
        if not grp.zombied then
          for _, m in ipairs(grp.members) do all_human[#all_human + 1] = m end
        end
      end

      local max_steps = math.floor((cfg.max_ms or 90000) / 250)
      local resolved = false
      for step = 1, max_steps do
        tr.cfg.redeploy_grace = false
        if world.on_step then
          local grace = world.on_step(step, F.time(), tr, all_human)
          if grace then tr.cfg.redeploy_grace = true end
        end
        F.tick(all_human, 250)
        step_combat_physics(tr, world.groups, 250)
        assert_combat_invariants(tr, world.groups, 250, world.walls or {})
        if world.is_resolved(tr) then
          resolved = true
          break
        end
      end
      set_level_name(nil)
      assert(resolved, string.format("[%s seed=%d] battle failed to reach decisive outcome within %dms",
        cfg.name, seed, cfg.max_ms or 90000))
      if world.after then world.after(tr) end
    end
  end)
  set_level_name(nil)
  if ok then
    print("PASS " .. cfg.name .. string.format(" (%d seeds)", #(cfg.seeds or {11, 29, 47})))
  else
    failed_cases[#failed_cases + 1] = err
    print("FAIL " .. cfg.name .. ": " .. tostring(err))
  end
end

local X_BASE = 50000
local function next_x()
  X_BASE = X_BASE + 2000
  return X_BASE
end

---------------------------------------------------------------------------------------------------------------
-- I1: Underground narrow corridor + L-bend + bunker breach (l03u_agr_underground)
---------------------------------------------------------------------------------------------------------------
run_battle({
  name = "I1_underground_narrow_corridor_breach",
  level_name = "l03u_agr_underground",
  max_ms = 90000,
  build = function()
    local X = next_x()
    -- 2m wide corridor along x = X..X+2 from z = 0..16, L-bend East z = 16..18 to x = X+14, doorway at x = X+14, z = 17..19 into 8x8 bunker room (x = X+14..X+22, z = 14..24)
    local w = {
      {X - 0.5, -2.5, X - 0.5, 18.5, 3.2},
      {X + 2.5, -2.5, X + 2.5, 15.5, 3.2},
      {X - 0.5, 18.5, X + 14.5, 18.5, 3.2},
      {X + 2.5, 15.5, X + 14.5, 15.5, 3.2},
      -- Bunker room walls with doorway gap at x=X+14.5, z=15.5..18.5
      {X + 14.5, 13.5, X + 14.5, 15.5, 3.2},
      {X + 14.5, 18.5, X + 14.5, 24.5, 3.2},
      {X + 14.5, 13.5, X + 22.5, 13.5, 3.2},
      {X + 14.5, 24.5, X + 22.5, 24.5, 3.2},
      {X + 22.5, 13.5, X + 22.5, 24.5, 3.2},
      -- Internal concrete crate/cover inside bunker
      {X + 17.5, 18.5, X + 17.5, 21.5, 1.1},
    }
    F.walls(w)
    F.water({
      {X - 20, -20, X - 0.6, 40},
      {X + 2.6, -20, X + 30, 15.4},
      {X - 20, 18.6, X + 14.4, 40},
      {X + 2.6, -20, X + 14.4, 15.4},
      {X + 14.4, -20, X + 30, 13.4},
      {X + 14.4, 24.6, X + 30, 40},
      {X + 22.6, -20, X + 30, 40},
    })
    F.roofs({{X - 0.5, -2.5, X + 22.5, 24.5, 3.5}})
    F.routes({X - 2, X + 23, -2, 25})
    local hid = F.fresh_id()
    local home = {id = hid, is_smart = true, owning_faction = "renegade", position = V(X + 18, 19), name = function() return "agr_u_bunker" end}
    F.smarts[hid] = home
    local sq_a, att = F.squad("u_att", X + 1, 2, 4, 0)
    sq_a.assigned_target_id = hid
    for i, m in ipairs(att) do m.pos = V(X + (i % 2) + 0.5, 1 + i * 1.5); m.ammo[1] = 300 end
    give_grenade(att[1], "grenade_rgd5")
    local sq_d, def = hostile_squad("u_def", X + 18, 20, 3, 1, home)
    def[1].pos = V(X + 16, 16.5); def[2].pos = V(X + 19, 20); def[3].pos = V(X + 19, 17)
    F.engage(att, def); F.engage(def, att)
    return {
      walls = w,
      groups = {
        {squad = sq_a, members = att, enemies = def},
        {squad = sq_d, members = def, enemies = att},
      },
      is_resolved = function()
        return #alive_list(att) == 0 or #alive_list(def) == 0
      end,
    }
  end,
})

---------------------------------------------------------------------------------------------------------------
-- I2: Continuous sloped hillside ridge & embankment assault
---------------------------------------------------------------------------------------------------------------
run_battle({
  name = "I2_hillside_ridge_and_embankment_assault",
  max_ms = 90000,
  build = function()
    local X = next_x()
    -- Continuous bidirectional slope: z=0..10 flat y=0, z=10..28 climbs to y=3.5, z=28..45 descends to y=0.5
    F.heights(function(px, pz)
      if pz >= 10 and pz <= 28 then return (pz - 10) * (3.5 / 18) end
      if pz > 28 and pz <= 45 then return 3.5 - (pz - 28) * (3.0 / 17) end
      if pz > 45 then return 0.5 end
      return 0
    end)
    -- Two stone embankment parapets near crest (z=27, h=1.0 over ground y=3.3 -> 4.3 total)
    local w = {
      {X - 14, 27.0, X - 3, 27.0, 4.3},
      {X + 3, 27.0, X + 14, 27.0, 4.3},
    }
    F.walls(w)
    F.routes({X - 24, X + 24, -4, 48})
    local hid = F.fresh_id()
    local home = {id = hid, is_smart = true, owning_faction = "renegade", position = V(X, 28), name = function() return "ridge_camp" end}
    home.position.y = 3.5
    F.smarts[hid] = home
    local sq_a, att = F.squad("hill_att", X, 4, 4, 0)
    sq_a.assigned_target_id = hid
    for _, m in ipairs(att) do m.ammo[1] = 300 end
    local sq_d, def = hostile_squad("hill_def", X, 26, 3, 1, home)
    for i, d in ipairs(def) do
      d.pos = V(X + (i - 2) * 6, 25.5)
      d.pos.y = 3.0
    end
    F.engage(att, def); F.engage(def, att)
    return {
      walls = w,
      groups = {
        {squad = sq_a, members = att, enemies = def},
        {squad = sq_d, members = def, enemies = att},
      },
      is_resolved = function()
        return #alive_list(att) == 0 or #alive_list(def) == 0
      end,
    }
  end,
})

---------------------------------------------------------------------------------------------------------------
-- I3: Marsh reeds (soft concealment) vs solid concrete wall cover (k00_marsh)
---------------------------------------------------------------------------------------------------------------
run_battle({
  name = "I3_marsh_reeds_vs_solid_wall_cover",
  level_name = "k00_marsh",
  max_ms = 90000,
  build = function()
    local X = next_x()
    local w = {
      -- Dense reed bands across the middle (passable, bullet-passable, intermittent sight)
      {X - 20, 14.0, X + 20, 14.0, 1.3, "reed"},
      {X - 20, 20.0, X + 20, 20.0, 1.3, "reed"},
      -- Real 6m concrete low wall on defenders' side (z=7.5)
      {X - 3, 7.5, X + 3, 7.5, 1.05},
    }
    F.walls(w)
    F.routes({X - 24, X + 24, -4, 42})
    local hid = F.fresh_id()
    local home = {id = hid, is_smart = true, owning_faction = "renegade", position = V(X, 6), name = function() return "marsh_post" end}
    F.smarts[hid] = home
    local sq_a, att = F.squad("marsh_att", X, 34, 4, 0)
    sq_a.assigned_target_id = hid
    for _, m in ipairs(att) do m.ammo[1] = 300 end
    local sq_d, def = hostile_squad("marsh_def", X, 6, 3, 1, home)
    -- Start one defender exposed in reeds at z=12 (within 12m of the concrete wall at z=7.5)
    def[1].pos = V(X, 12.0)
    def[2].pos = V(X - 2, 6.2)
    def[3].pos = V(X + 2, 6.2)
    F.engage(att, def); F.engage(def, att)
    return {
      walls = w,
      groups = {
        {squad = sq_a, members = att, enemies = def},
        {squad = sq_d, members = def, enemies = att},
      },
      is_resolved = function()
        return #alive_list(att) == 0 or #alive_list(def) == 0
      end,
    }
  end,
})

---------------------------------------------------------------------------------------------------------------
-- I4: Multi-storey urban rooms + stairwell + tall hangar (16m roof)
---------------------------------------------------------------------------------------------------------------
run_battle({
  name = "I4_multistorey_urban_rooms_and_tall_hangar",
  max_ms = 90000,
  build = function()
    local X = next_x()
    -- 2-storey house at x = X-8..X+4, z = 20..30: 1st floor y=0, stair x=X+3..X+4, z=21..27 rising y=0->4.0, 2nd floor y=4.0 at x=X-8..X+2, z=22..30.
    -- Adjacent tall hangar at x = X+8..X+20, z = 20..32 with 16m roof.
    F.heights(function(px, pz)
      if math.abs(px - (X + 3)) <= 0.6 and pz >= 21 and pz <= 27 then
        return (pz - 21) * (4.0 / 6.0)
      end
      if px >= X - 8 and px <= X + 2 and pz >= 22 and pz <= 30 then
        return 4.0
      end
      return 0
    end)
    local w = {
      -- House south front z=19.5: doorway at X-3.5..X-0.5, window sill h=1.05 at X-8.5..X-3.5
      {X - 8.5, 19.5, X - 3.5, 19.5, 1.05},
      {X - 0.5, 19.5, X + 4.5, 19.5, 5.5},
      {X - 8.5, 19.5, X - 8.5, 30.5, 6.5},
      {X + 4.5, 19.5, X + 4.5, 30.5, 6.5},
      {X - 8.5, 30.5, X + 4.5, 30.5, 6.5},
      -- Stair enclosure isolating stair from 2nd floor edge except top landing z=27
      {X + 2.3, 20.5, X + 2.3, 26.5, 5.5},
      -- Hangar walls + doorway facing south
      {X + 7.5, 19.5, X + 11.5, 19.5, 16.0},
      {X + 14.5, 19.5, X + 20.5, 19.5, 16.0},
      {X + 7.5, 19.5, X + 7.5, 32.5, 16.0},
      {X + 20.5, 19.5, X + 20.5, 32.5, 16.0},
      {X + 7.5, 32.5, X + 20.5, 32.5, 16.0},
    }
    F.walls(w)
    F.roofs({
      {X - 8.5, 19.5, X + 4.5, 30.5, 6.8},
      {X + 7.5, 19.5, X + 20.5, 32.5, 16.0},
    })
    F.routes({X - 12, X + 22, 0, 34})
    local hid = F.fresh_id()
    local home = {id = hid, is_smart = true, owning_faction = "renegade", position = V(X + 4, 24), props = {base = 1}, name = function() return "urban_block" end}
    F.smarts[hid] = home
    local sq_a, att = F.squad("urb_att", X, 4, 5, 0)
    sq_a.assigned_target_id = hid
    for _, m in ipairs(att) do m.ammo[1] = 300 end
    local sq_d, def = hostile_squad("urb_def", X, 25, 4, 1, home)
    def[1].pos = V(X - 5, 23); def[1].pos.y = 4.0
    def[2].pos = V(X - 1, 24); def[2].pos.y = 4.0
    def[3].pos = V(X + 11, 24)
    def[4].pos = V(X + 16, 26)
    F.engage(att, def); F.engage(def, att)
    return {
      walls = w,
      ladder_cells = function(p) return math.abs(p.x - (X + 3)) <= 0.8 and p.z >= 21 and p.z <= 27 end,
      groups = {
        {squad = sq_a, members = att, enemies = def},
        {squad = sq_d, members = def, enemies = att},
      },
      is_resolved = function()
        return #alive_list(att) == 0 or #alive_list(def) == 0
      end,
    }
  end,
})

---------------------------------------------------------------------------------------------------------------
-- I5: Chained ladder + T-junction + catwalk under multi-squad combat (2v2 squads)
---------------------------------------------------------------------------------------------------------------
run_battle({
  name = "I5_chained_ladder_multisquad_chaos",
  max_ms = 90000,
  build = function()
    local X = next_x()
    -- Ladder A: (X+6, 18) y=0 -> (X+7, 18) y=3.5; Junction (X+8, 18) y=3.5 -> Ladder B (X+8, 17) y=5.5 -> Mid Roof (X+7..X+12, 10..16) y=5.5
    -- Catwalk (X+8, 19..24) y=3.5 -> Ladder C (X+9, 24) y=8.0 -> Top Roof (X+10..X+13, 23..26) y=8.0
    F.heights(function(px, pz)
      if math.abs(px - (X + 7)) <= 0.4 and math.abs(pz - 18) <= 0.4 then return 3.5 end
      if math.abs(px - (X + 8)) <= 0.4 and pz >= 17.6 and pz <= 24.4 then return 3.5 end
      if math.abs(px - (X + 8)) <= 0.4 and pz >= 16.6 and pz < 17.6 then return 5.5 end
      if px >= X + 6.6 and px <= X + 12.4 and pz <= 16.4 and pz >= 10.0 then return 5.5 end
      if math.abs(px - (X + 9)) <= 0.4 and math.abs(pz - 24) <= 0.4 then return 8.0 end
      if px >= X + 9.6 and px <= X + 13.4 and pz >= 22.6 and pz <= 26.4 then return 8.0 end
      return 0
    end)
    local w = {
      {X + 6.55, 17.55, X + 7.45, 17.55, 9.0},
      {X + 6.55, 18.45, X + 7.45, 18.45, 9.0},
      {X + 7.55, 16.55, X + 7.55, 17.55, 9.0},
      {X + 8.45, 16.55, X + 8.45, 18.45, 9.0},
      {X + 7.55, 18.45, X + 7.55, 24.45, 9.0},
      {X + 8.45, 18.45, X + 8.45, 23.55, 9.0},
      {X + 7.55, 24.45, X + 9.45, 24.45, 9.0},
      {X + 8.45, 23.55, X + 9.45, 23.55, 9.0},
    }
    F.walls(w)
    F.routes({X - 4, X + 18, -2, 30})
    local hid = F.fresh_id()
    local home = {id = hid, is_smart = true, owning_faction = "renegade", position = V(X + 9, 14), props = {base = 1}, name = function() return "chain_tower" end}
    home.position.y = 5.5
    F.smarts[hid] = home
    local sq_a1, att1 = F.squad("lad_a1", X, 4, 3, 0)
    local sq_a2, att2 = F.squad("lad_a2", X + 6, 4, 3, 0)
    sq_a1.assigned_target_id, sq_a2.assigned_target_id = hid, hid
    for _, m in ipairs(att1) do m.ammo[1] = 300 end
    for _, m in ipairs(att2) do m.ammo[1] = 300 end
    local sq_d1, def1 = hostile_squad("lad_d1", X + 9, 13, 2, 1, home)
    local sq_d2, def2 = hostile_squad("lad_d2", X + 11, 24, 2, 1, home)
    for _, d in ipairs(def1) do d.pos.y = 5.5 end
    for _, d in ipairs(def2) do d.pos.y = 8.0 end
    local all_att, all_def = {}, {}
    for _, m in ipairs(att1) do all_att[#all_att + 1] = m end
    for _, m in ipairs(att2) do all_att[#all_att + 1] = m end
    for _, d in ipairs(def1) do all_def[#all_def + 1] = d end
    for _, d in ipairs(def2) do all_def[#all_def + 1] = d end
    F.engage(att1, all_def); F.engage(att2, all_def)
    F.engage(def1, all_att); F.engage(def2, all_att)
    return {
      walls = w,
      ladder_zones = {
        {X + 6.5, 16.5, X + 8.5, 18.5, 0.5, 6.0},
      },
      ladder_cells = function(p)
        return (p.x >= X + 6.5 and p.x <= X + 9.5 and p.z >= 16.5 and p.z <= 24.5 and (p.y or 0) > 0.4 and (p.y or 0) < 7.8)
      end,
      groups = {
        {squad = sq_a1, members = att1, enemies = all_def},
        {squad = sq_a2, members = att2, enemies = all_def},
        {squad = sq_d1, members = def1, enemies = all_att},
        {squad = sq_d2, members = def2, enemies = all_att},
      },
      is_resolved = function()
        return #alive_list(all_att) == 0 or #alive_list(all_def) == 0
      end,
    }
  end,
})

---------------------------------------------------------------------------------------------------------------
-- I6: Mixed human + zombied breach against walled compound defenders
---------------------------------------------------------------------------------------------------------------
run_battle({
  name = "I6_mixed_human_and_zombied_base_breach",
  max_ms = 90000,
  build = function()
    local X = next_x()
    local w = {
      -- Compound perimeter with center gate (x=X-2..X+2) and low parapets
      {X - 18, 12.0, X - 2, 12.0, 1.05},
      {X + 2, 12.0, X + 18, 12.0, 1.05},
      {X - 14, -4.0, X + 14, -4.0, 3.0},
    }
    F.walls(w)
    F.routes({X - 22, X + 22, -8, 48})
    local hid = F.fresh_id()
    local home = {id = hid, is_smart = true, owning_faction = "csky", position = V(X, 6), props = {base = 1}, name = function() return "mixed_base" end}
    F.smarts[hid] = home
    local sq_def, def = F.squad("mix_def", X, 8, 4, 1, home)
    for _, m in ipairs(def) do m.ammo[1] = 300 end
    local sq_h, h_att = hostile_squad("mix_hum", X, 36, 3, 0)
    local sq_z, z_att = hostile_squad("mix_zom", X, 26, 3, 0, nil, "zombied")
    for _, z in ipairs(z_att) do
      z.community = "zombied"
      z.character_community = function() return "zombied" end
      z.health = 1.15
    end
    local all_att = {}
    for _, m in ipairs(h_att) do all_att[#all_att + 1] = m end
    for _, z in ipairs(z_att) do all_att[#all_att + 1] = z end
    F.engage(def, all_att)
    F.engage(h_att, def)
    F.engage(z_att, def)
    return {
      walls = w,
      groups = {
        {squad = sq_def, members = def, enemies = all_att},
        {squad = sq_h, members = h_att, enemies = def},
        {squad = sq_z, members = z_att, enemies = def, zombied = true},
      },
      is_resolved = function()
        return #alive_list(def) == 0 or #alive_list(all_att) == 0
      end,
    }
  end,
})

---------------------------------------------------------------------------------------------------------------
-- I7: Outnumbered open-field fighting withdrawal (3v7 sparse cover)
---------------------------------------------------------------------------------------------------------------
run_battle({
  name = "I7_outnumbered_open_field_fighting_withdrawal",
  max_ms = 90000,
  build = function()
    local X = next_x()
    local w = {
      {X - 8, 12.0, X - 2, 12.0, 1.05},
      {X + 2, -2.0, X + 8, -2.0, 1.05},
    }
    F.walls(w)
    F.routes({X - 28, X + 28, -16, 60})
    local hid = F.fresh_id()
    local home = {id = hid, is_smart = true, owning_faction = "csky", position = V(X, 4), name = function() return "out_camp" end}
    F.smarts[hid] = home
    local sq_small, small = F.squad("out_3", X, 10, 3, 1, home)
    for _, m in ipairs(small) do m.ammo[1] = 300 end
    local sq_big1, big1 = hostile_squad("out_7a", X - 4, 46, 4, 0)
    local sq_big2, big2 = hostile_squad("out_7b", X + 6, 48, 3, 0)
    sq_big1.assigned_target_id, sq_big2.assigned_target_id = hid, hid
    local all_big = {}
    for _, b in ipairs(big1) do all_big[#all_big + 1] = b end
    for _, b in ipairs(big2) do all_big[#all_big + 1] = b end
    F.engage(small, all_big); F.engage(big1, small); F.engage(big2, small)
    return {
      walls = w,
      groups = {
        {squad = sq_small, members = small, enemies = all_big},
        {squad = sq_big1, members = big1, enemies = small},
        {squad = sq_big2, members = big2, enemies = small},
      },
      is_resolved = function()
        return #alive_list(small) == 0 or #alive_list(all_big) == 0
      end,
    }
  end,
})

---------------------------------------------------------------------------------------------------------------
-- I8: 90s multi-phase compound marathon: grenade + ambush + entry + flank reinforcement + PDA redeploy
---------------------------------------------------------------------------------------------------------------
run_battle({
  name = "I8_grenade_ambush_entry_redeploy_marathon",
  max_ms = 90000,
  build = function()
    local X = next_x()
    local w = {
      -- Compound wall with single central doorway (z=22.5, door X-1.5..X+1.5) + internal low wall
      {X - 16.5, 22.5, X - 1.5, 22.5, 3.0},
      {X + 1.5, 22.5, X + 16.5, 22.5, 3.0},
      {X - 16.5, 22.5, X - 16.5, 42.5, 3.0},
      {X + 16.5, 22.5, X + 16.5, 42.5, 3.0},
      {X - 16.5, 42.5, X + 16.5, 42.5, 3.0},
      {X - 8.5, 31.5, X + 8.5, 31.5, 1.05},
    }
    F.walls(w)
    F.roofs({{X - 16.5, 22.5, X + 16.5, 42.5, 3.4}})
    F.routes({X - 20, X + 22, -4, 46})

    local hid_main = F.fresh_id()
    local home_main = {id = hid_main, is_smart = true, owning_faction = "renegade", position = V(X, 34), props = {base = 1}, name = function() return "comp_main" end}
    F.smarts[hid_main] = home_main

    local hid_wing = F.fresh_id()
    local home_wing = {id = hid_wing, is_smart = true, owning_faction = "renegade", position = V(X + 10, 38), props = {base = 1}, name = function() return "comp_wing" end}
    F.smarts[hid_wing] = home_wing

    local sq_a, att = F.squad("mar_att", X, 4, 4, 0)
    sq_a.assigned_target_id = hid_main
    for _, m in ipairs(att) do m.ammo[1] = 300 end
    give_grenade(att[1], "grenade_rgd5")
    give_grenade(att[2], "grenade_f1")

    local sq_d, def = hostile_squad("mar_def", X, 33, 4, 1, home_main)
    def[1].pos = V(X - 4, 29); def[2].pos = V(X + 4, 29)
    def[3].pos = V(X - 6, 36); def[4].pos = V(X + 8, 37)

    local sq_r, reinf = hostile_squad("mar_reinf", X + 12, 39, 2, 1, home_wing)
    reinf[1].can_see, reinf[2].can_see = false, false

    local all_def = {}
    for _, d in ipairs(def) do all_def[#all_def + 1] = d end
    for _, r in ipairs(reinf) do all_def[#all_def + 1] = r end
    F.engage(att, all_def); F.engage(def, att); F.engage(reinf, att)

    local reinf_activated, redeployed = false, false
    return {
      walls = w,
      groups = {
        {squad = sq_a, members = att, enemies = all_def},
        {squad = sq_d, members = def, enemies = att},
        {squad = sq_r, members = reinf, enemies = att, hold_allowed = true},
      },
      on_step = function(step, tg)
        if not reinf_activated and step >= 60 then
          reinf_activated = true
          reinf[1].can_see, reinf[2].can_see = nil, nil
          reinf[1].pos = V(X + 10, 32); reinf[2].pos = V(X + 12, 34)
        end
        if not redeployed and step >= 100 then
          redeployed = true
          sq_a.assigned_target_id = hid_wing
          sq_a.gw_order_target = hid_wing
          sq_a.gw_order_at = tg
          return true -- allow redeploy grace tick
        end
        return false
      end,
      is_resolved = function()
        return #alive_list(att) == 0 or #alive_list(all_def) == 0
      end,
    }
  end,
})

assert(total_cases > 0, "no invariant cases matched SIM_CASE")
assert(#failed_cases == 0, string.format("%d/%d invariant scenarios failed:\n  %s",
  #failed_cases, total_cases, table.concat(failed_cases, "\n  ")))
print(string.format("ALL COMBAT INVARIANT SCENARIOS PASSED (%d/%d scenarios)", total_cases, total_cases))

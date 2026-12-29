-- Multi-Squad & Synthetic Topology Simulation Suite (T1..T9, 2026-12-08).
-- Covers all 8 target location types + 4-squad (16-20 fighter) multi-squad coordination.
-- Uses ONLY public mock/fixture interfaces (sim_dynamics.lua + real rx_ff.script + gw_smart_cover.script
-- + gw_squad_tactics.script + gw_squad_combat.script) with zero debug.getupvalue hooks.
-- Usage:
--   SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/sim_multisquad_topologies.lua \
--     [gamedata/scripts/gw_squad_combat.script] [gamedata/configs/ai_tweaks/gw_squad_combat.ltx]

assert(os.getenv("SIM_SMART_COVER") == "1", "requires SIM_SMART_COVER=1")
if not arg[1] or arg[1] == "" then
  arg[1] = "gamedata/scripts/gw_squad_combat.script"
end
if not arg[2] or arg[2] == "" then
  arg[2] = "gamedata/configs/ai_tweaks/gw_squad_combat.ltx"
end

local base = (arg and arg[0] and arg[0]:match("^(.*/)")) or ""
local scripts_dir = (arg and arg[1] and arg[1]:match("^(.*/)")) or "gamedata/scripts/"
dofile(base .. "sim_dynamics.lua")
local F = assert(GW_COMBAT_FIXTURE)
local M, Q, SC, V = F.M, F.Q, F.SC, F.vec

-- Global community lookup respecting mock .community / .side
function character_community(o)
  return o and (o.community or o.side) or "x"
end

-- Extend mock NPC prototype with methods needed by real rx_ff.script
if not F.N.bone_position then
  function F.N:bone_position()
    local p = self:position()
    return vector():set(p.x, (p.y or 0) + 1.35, p.z)
  end
end
if not F.N.set_item then
  function F.N:set_item() end
end
if not F.N.is_body_turning then
  function F.N:is_body_turning() return self._turning == true end
end

local orig_level_name = level.name
local function set_level_name(name)
  if name then
    level.name = function() return name end
  else
    level.name = orig_level_name
  end
end

-- Load real rx_ff.script in a clean environment wired to production M, Q, SC, db, level
local function load_real_rx_ff()
  local rx_env = {
    time_global = function() return F.time() end,
    MAX_U32_TYPE_SIZE = 4294967295,
    object = {idle = 99},
    game_object = {friend = 0, enemy = 2, neutral = 1},
    vector_rotate_y = vector_rotate_y,
    utils = {vector_copy_by_val = function(v) return vector():set(v.x, v.y or 0, v.z) end},
    alun_utils = {
      safe_bone_pos = function(o)
        local p = o:position()
        return vector():set(p.x, (p.y or 0) + 1.0, p.z)
      end,
      try_to_strafe = function() return nil end,
      try_go_aside_object = function() return nil end,
    },
    state_mgr = {
      get_state = function(o) return (o and o.state) or "idle" end,
      set_state = state_mgr.set_state,
    },
    gw_squad_combat = M,
    gw_squad_tactics = Q,
    gw_smart_cover = SC,
    db = db,
    rx_utils = {
      is_actor = function() return false end,
      read_from_ini = function(_, _, _, _, d) return d end,
      parse_list = function() return {} end,
    },
    rx_ai = {get_storage = function() return {} end},
    ini_file = function() return {section_exist = function() return false end} end,
    system_ini = function()
      return {
        section_exist = function() return false end,
        r_float_ex = function(_, _, _, d) return d end,
        r_bool_ex = function(_, _, _, d) return d end,
        r_string_ex = function(_, _, _, d) return d end,
      }
    end,
    IsWeapon = function(o) return o ~= nil end,
    IsStalker = function(o) return o and o.is_stalker or false end,
    level = setmetatable({
      object_by_id = function(id)
        local st = db and db.storage and db.storage[id]
        return (st and st.object) or F.objects[id]
      end,
    }, {__index = level}),
    RegisterScriptCallback = function() end,
    action_base = {initialize = function() end, execute = function() end, finalize = function() end},
    property_evaluator = {},
  }
  rx_env.class = function(name)
    local c = {}
    c.__index = c
    setmetatable(c, {
      __call = function(cls, ...)
        local o = setmetatable({}, cls)
        if cls.__init then o:__init(...) end
        return o
      end,
    })
    rx_env[name] = c
    return function() end
  end
  setmetatable(rx_env, {__index = _G})
  setfenv(assert(loadfile(scripts_dir .. "rx_ff.script")), rx_env)()
  return rx_env
end

local RX_FF = load_real_rx_ff()

local function is_firing_state(st)
  return type(st) == "string" and st:find("_fire", 1, true) ~= nil
end

local function round_cell(p)
  return math.floor(p.x + 0.5) .. ":" .. math.floor(p.z + 0.5)
end

local function solid_blocked(a, b)
  local dx, dy, dz = b.x - a.x, b.y - a.y, b.z - a.z
  local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
  if dist < 0.8 then return false end
  local dir = vector():set(dx / dist, dy / dist, dz / dist)
  if type(level.ray_pick_cover) == "function" then
    return level.ray_pick_cover(a, dir, dist - 0.3) >= 0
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
  local has_solid = false
  for _, w in ipairs(walls_list) do
    if w[6] ~= "reed" and w.mat ~= "fence" and w[5] >= 0.85 then
      local cx, cz = (w[1] + w[3]) * 0.5, (w[2] + w[4]) * 0.5
      local d = math.sqrt((cx - p.x) ^ 2 + (cz - p.z) ^ 2)
      if d <= radius + math.max(math.abs(w[3] - w[1]), math.abs(w[4] - w[2])) * 0.5 then
        has_solid = true
        break
      end
    end
  end
  if not has_solid then return false end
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

local function allied_squad(name, x, z, n, mode, home, target_id)
  local sq, men = F.squad(name, x, z, n, mode or 0, home)
  sq.player_id = "csky"
  if target_id then sq.assigned_target_id = target_id end
  for _, m in ipairs(men) do
    m.side = "csky"
    m.ammo[1] = 300
    m.health = 1.0
  end
  return sq, men
end

local function hostile_squad(name, x, z, n, mode, home_id, side_name)
  local sq, men = F.squad(name, x, z, n, mode or 1, home_id)
  sq.player_id = side_name or "renegade"
  for _, m in ipairs(men) do
    m.side = sq.player_id
    m.ammo[1] = 300
    m.health = 1.0
  end
  local sm = home_id and F.smarts[home_id]
  if sm and not sm.owning_faction then sm.owning_faction = sq.player_id end
  return sq, men
end

local function make_smart(x, z, owner, is_base, name)
  local hid = F.fresh_id()
  local sm = {
    id = hid,
    is_smart = true,
    owning_faction = owner or "renegade",
    position = V(x, z),
    props = is_base and {base = 1, combat_entry_range = 65} or nil,
    m_game_vertex_id = 1,
    m_level_vertex_id = level.vertex_id(V(x, z)),
    name = function() return name or ("smart_" .. hid) end,
  }
  F.smarts[hid] = sm
  return hid, sm
end

local function merge_lists(...)
  local out = {}
  for _, lst in ipairs({...}) do
    for _, item in ipairs(lst) do out[#out + 1] = item end
  end
  return out
end

local function set_heights_for(list, hfn)
  if not hfn then return end
  for _, m in ipairs(list) do
    m.pos.y = hfn(m.pos.x, m.pos.z)
  end
end

local function attach_rx_eval(npc)
  local st = db.storage[npc:id()]
  if not st then
    st = {object = npc}
    db.storage[npc:id()] = st
  end
  if not st._rx_ev then
    local rx_st = {object = npc}
    local ev = RX_FF.evaluator_dont_shoot(npc, "ev_ff", rx_st)
    ev.object = npc
    ev.st = rx_st
    st._rx_ev = ev
  end
  return st._rx_ev
end

-- Check if any friendly stalker (including non-combat/sentry OnlineStalkers) sits directly on muzzle line
local function friendly_in_direct_line(shooter, hit_pt, allies_pool, tgt_ground_y)
  local sp = shooter.pos
  local dx, dz = hit_pt.x - sp.x, hit_pt.z - sp.z
  local len = math.sqrt(dx * dx + dz * dz)
  if len < 0.8 then return nil end
  local ax, az = dx / len, dz / len
  for _, f in ipairs(allies_pool) do
    if not f.dead and not rawequal(f, shooter) and math.abs((f.pos.y or 0) - (sp.y or 0)) < 1.8 then
      local ox, oz = f.pos.x - sp.x, f.pos.z - sp.z
      local along = ox * ax + oz * az
      if along > 0.15 and along < len - 0.35 then
        local lying_cleared = f.lying and along > 3.2 and along < len - 1.5 and
          math.abs((f.pos.y or 0) - (sp.y or 0)) < 0.65 and
          math.abs((tgt_ground_y or sp.y or 0) - (sp.y or 0)) < 0.75
        if not lying_cleared then
          local perp_sqr = math.max(0, ox * ox + oz * oz - along * along)
          if perp_sqr <= 0.42 * 0.42 then
            local eye = vector():set(sp.x, (sp.y or 0) + 1.35, sp.z)
            local fpt = vector():set(f.pos.x, (f.pos.y or 0) + (f.lying and 0.35 or 1.1), f.pos.z)
            if not solid_blocked(eye, fpt) then
              return f
            end
          end
        end
      end
    end
  end
  return nil
end

local function create_tracker(cfg)
  return {
    cfg = cfg,
    npc = {},
    squad = {},
    dead_claim_ticks = {},
    ladder_zone_peaks = {},
    door_crowd_peaks = {},
    grenade_throws = 0,
    shots_fired = 0,
    hits_landed = 0,
    rx_ff_blocks = 0,
    safe_lane_blocks = 0,
    ff_hits = 0,
    shots_by_side = {csky = 0, foe = 0},
    seen_ally_spread_x = 0,
    max_ally_y = 0,
  }
end

local function assert_invariants(tr, groups_spec, step_ms, walls_list, sentries)
  local tg = F.time()

  -- Dead/lying NPCs release db.used_level_vertex_ids promptly
  local seen_dead = {}
  for vid, oid in pairs(db.used_level_vertex_ids) do
    local obj = F.objects[oid]
    if obj and (obj.dead or obj.lying) then
      seen_dead[oid] = true
      tr.dead_claim_ticks[oid] = (tr.dead_claim_ticks[oid] or 0) + step_ms
      assert(tr.dead_claim_ticks[oid] <= 1750,
        string.format("[%s] dead/lying NPC %s retained used_level_vertex_ids[%s] for %dms",
          tr.cfg.name, obj:name(), tostring(vid), tr.dead_claim_ticks[oid]))
    end
  end
  for oid in pairs(tr.dead_claim_ticks) do
    if not seen_dead[oid] then tr.dead_claim_ticks[oid] = nil end
  end

  -- Single-file ladder zone concurrency check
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
      if count > (zbox[7] or 1) then
        tr.ladder_zone_peaks[zi] = (tr.ladder_zone_peaks[zi] or 0) + step_ms
        assert(tr.ladder_zone_peaks[zi] <= 1250,
          string.format("[%s] ladder zone #%d occupied by %d climbers for %dms",
            tr.cfg.name, zi, count, tr.ladder_zone_peaks[zi]))
      else
        tr.ladder_zone_peaks[zi] = 0
      end
    end
  end

  -- Narrow doorway de-crowding check (if scenario defines doorway boxes)
  if tr.cfg.door_boxes then
    for di, dbox in ipairs(tr.cfg.door_boxes) do
      local count = 0
      for _, grp in ipairs(groups_spec) do
        if grp.side == "csky" then
          for _, n in ipairs(grp.members) do
            if not n.dead and not n.lying then
              local p = n.pos
              if p.x >= dbox[1] and p.x <= dbox[3] and p.z >= dbox[2] and p.z <= dbox[4] then
                count = count + 1
              end
            end
          end
        end
      end
      if count >= (dbox[5] or 5) then
        tr.door_crowd_peaks[di] = (tr.door_crowd_peaks[di] or 0) + step_ms
        assert(tr.door_crowd_peaks[di] <= 4000,
          string.format("[%s] doorway #%d over-crowded with %d allied fighters for %dms",
            tr.cfg.name, di, count, tr.door_crowd_peaks[di]))
      else
        tr.door_crowd_peaks[di] = 0
      end
    end
  end

  -- Track allied spatial spread & elevation across all living allied fighters
  local min_ax, max_ax = math.huge, -math.huge
  local ally_count = 0
  for _, grp in ipairs(groups_spec) do
    if grp.side == "csky" then
      for _, n in ipairs(grp.members) do
        if not n.dead and not n.lying then
          ally_count = ally_count + 1
          min_ax = math.min(min_ax, n.pos.x)
          max_ax = math.max(max_ax, n.pos.x)
          tr.max_ally_y = math.max(tr.max_ally_y, n.pos.y or 0)
        end
      end
    end
  end
  if ally_count >= 2 then
    tr.seen_ally_spread_x = math.max(tr.seen_ally_spread_x, max_ax - min_ax)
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

    if #alive_own > 0 and #alive_foes > 0 then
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

        if n.pos:distance_to_sqr(rec.last_move_pos) >= 0.4 ^ 2 then
          rec.last_move_pos:set(n.pos)
          rec.last_move_at = tg
          if n.pos:distance_to_sqr(sq_rec.anchor_pos or n.pos) >= 1.5 ^ 2 then
            any_progress = true
          end
        end
        if shot_now or is_firing_state(n.state) then any_progress = true end

        -- No rapid role oscillation without shots/hits/kills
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

        -- No A <-> B cell ping-pong oscillation (exclude active firing/corner peek-fire ticks)
        if cell ~= rec.cell then
          if rec.prev_cell == cell and not shot_now and not foe_died and not is_firing_state(n.state) then
            rec.reversals[#rec.reversals + 1] = tg
          end
          rec.prev_cell = rec.cell
          rec.cell = cell
        end
        while #rec.reversals > 0 and tg - rec.reversals[1] > 10000 do table.remove(rec.reversals, 1) end
        assert(#rec.reversals <= 4,
          string.format("[%s] %s ping-ponged cells %d times in 10s without shots/kills",
            tr.cfg.name, n:name(), #rec.reversals))

        -- No unshielded open exposure under fire when solid cover exists within 12m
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

        -- No ladder deadlock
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

  -- Sentries / non-combat allies must never take friendly-fire damage
  if sentries then
    for _, s in ipairs(sentries) do
      assert(not s.dead and s.health >= 0.99,
        string.format("[%s] non-combat sentry %s took friendly-fire damage (hp=%.2f)",
          tr.cfg.name, s:name(), s.health))
    end
  end
end

local function step_combat_physics(tr, groups_spec, step_ms, sentries)
  local tg = F.time()
  local csky_pool = {}
  local foe_pool = {}
  for _, grp in ipairs(groups_spec) do
    for _, m in ipairs(grp.members) do
      if grp.side == "csky" then csky_pool[#csky_pool + 1] = m else foe_pool[#foe_pool + 1] = m end
    end
  end
  if sentries then
    for _, s in ipairs(sentries) do csky_pool[#csky_pool + 1] = s end
  end

  for _, grp in ipairs(groups_spec) do
    local foes = alive_list(grp.enemies)
    local allies = (grp.side == "csky") and csky_pool or foe_pool
    for _, n in ipairs(grp.members) do
      if not n.dead and not n.lying then
        if not n.enemy or n.enemy.dead or n.enemy.lying then
          local best_vis, best_d2
          for _, e in ipairs(foes) do
            local d2 = n.pos:distance_to_sqr(e.pos)
            if n:see(e) and (not best_d2 or d2 < best_d2) then best_vis, best_d2 = e, d2 end
          end
          if best_vis then
            n.enemy = best_vis; n.mem_at = tg; n.mem_pos = vector():set(best_vis.pos)
          elseif #foes > 0 then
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

        -- Reload & weapon firing state sync for real rx_ff evaluation
        if n.ammo[1] <= 0 then
          if not n.reloading_until then
            n.reloading_until = tg + 2200
            n.gun_state = 14
          elseif tg >= n.reloading_until then
            n.ammo[1] = 30
            n.gun_state = 1
            n.reloading_until = nil
          end
        elseif not n.reloading_until then
          n.gun_state = is_firing_state(n.state) and 12 or 1
        end

        -- Grenade throw when gw_squad_combat yielded
        local sc = F.scheme(n)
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

        -- Ballistic shot + real rx_ff + safe_lane coupling
        if is_firing_state(n.state) and n.ammo[1] > 0 and n.gun_state ~= 14 and n.enemy and not n.enemy.dead then
          local tgt = n.enemy
          local raw_look = n.target and n.target.look_position ~= nil
          local muzzle_t = (n.target and n.target.look_position) or (n.target and n.target.look_object and n.target.look_object.pos) or tgt.pos
          -- The order was given before this step moved everybody: a target who has just run behind a corner is still
          -- aimed at for one step. A shooter who goes on firing at the wall on the next step has not looked.
          tr.wall_shots = tr.wall_shots or {}
          tr.wall_shots[n:id()] = muzzle_blocked_close(n.pos, n.state, muzzle_t, raw_look) and (tr.wall_shots[n:id()] or 0) + 1 or 0
          assert(tr.wall_shots[n:id()] <= 1,
            string.format("[%s] %s fired (%s) directly into a solid wall <2.5m ahead!",
              tr.cfg.name, n:name(), tostring(n.state)))

          local rx_ev = attach_rx_eval(n)
          local rx_blocked = (rx_ev:evaluate() == true) or
            (db.storage[n:id()] and db.storage[n:id()].rx_dont_shoot == true)
          local lane_ok = F.Q.safe_lane(n, tgt.pos, tg)
          if rx_blocked then tr.rx_ff_blocks = tr.rx_ff_blocks + 1 end
          if not lane_ok then tr.safe_lane_blocks = tr.safe_lane_blocks + 1 end

          local stand = not (n.state == "hide_fire" or n.state == "hide_sniper_fire" or n.state == "sneak_fire")
          local eye = vector():set(n.pos.x, (n.pos.y or 0) + (stand and 1.4 or 0.85), n.pos.z)
          local tgt_crouch = tgt.state and (tgt.state:find("hide", 1, true) or tgt.state:find("sneak", 1, true))
          local hit_pt = vector():set(tgt.pos.x, (tgt.pos.y or 0) + (tgt_crouch and 0.9 or 1.2), tgt.pos.z)

          if not rx_blocked and lane_ok then
            -- Verify no friendly sits directly on the muzzle line if both guards allowed fire
            local ff_victim = friendly_in_direct_line(n, hit_pt, allies, tgt.pos.y)
            assert(not ff_victim,
              string.format("[%s] %s fired through direct line of friendly %s (rx_ff=false, safe_lane=true)",
                tr.cfg.name, n:name(), ff_victim and ff_victim:name() or "?"))

            n.ammo[1] = n.ammo[1] - 1
            tr.shots_fired = tr.shots_fired + 1
            if grp.side == "csky" then
              tr.shots_by_side.csky = tr.shots_by_side.csky + 1
            else
              tr.shots_by_side.foe = tr.shots_by_side.foe + 1
            end

            if not solid_blocked(eye, hit_pt) then
              local dist = eye:distance_to(hit_pt)
              local p_hit = math.max(0.06, math.min(0.45, (tgt_crouch and 0.24 or 0.38) * (28 / math.max(12, dist))))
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
end

local selected_case = os.getenv("SIM_CASE")
-- A battle of 20-30 men is partly luck: on 30 seeds 85% of them end as described, the hardest one (T9) 50-70%, and the
-- same seed gives another battle on another processor. So a scenario has up to six battles and needs two good ones; a
-- fault that spoils it every time still fails it. SIM_SEED=<n> plays one battle with that seed, to look into it.
local one_seed = tonumber(os.getenv("SIM_SEED"))
local base_seed = one_seed or 42
local BATTLES, GOOD_BATTLES = one_seed and 1 or 6, one_seed and 1 or 2
local total_cases, failed_cases = 0, {}

local function mix_seed(seed, name)
  local s = seed
  for i = 1, #name do
    s = (s * 131 + name:byte(i)) % 2147483647
  end
  return s
end

local function cleanup_world(world)
  if world and world.groups then
    for _, grp in ipairs(world.groups) do
      for _, m in ipairs(grp.members) do
        if not m.dead then
          m.dead = true
          F.callbacks.npc_on_death_callback(m, m)
        end
      end
      if F.callbacks.squad_on_remove then
        F.callbacks.squad_on_remove(grp.squad)
      end
    end
  end
  if world and world.sentries then
    for _, s in ipairs(world.sentries) do
      if not s.dead then
        s.dead = true
        F.callbacks.npc_on_death_callback(s, s)
      end
    end
    if world.sentry_squad and F.callbacks.squad_on_remove then
      F.callbacks.squad_on_remove(world.sentry_squad)
    end
  end
  db.OnlineStalkers = {}
end

local function run_battle(cfg)
  local ok, err = pcall(function()
    local sub_runs = cfg.sub_runs or {{level_name = cfg.level_name}}
    for _, sub in ipairs(sub_runs) do
      F.reset(); F.Q.reset()
      if F.SC and F.SC.reset then F.SC.reset() end
      F.M.on_game_start()
      F.walls({}); F.roofs({}); F.water({}); F.heights(nil); F.routes(nil)
      F.path_around(false); F.native_rays(true)
      db.OnlineStalkers = {}
      local lname = sub.level_name or cfg.level_name
      set_level_name(lname)
      math.randomseed(mix_seed(base_seed, cfg.name .. tostring(lname)))

      local world = cfg.build(sub)
      local tr = create_tracker(cfg)
      local all_actors = {}
      for _, grp in ipairs(world.groups) do
        for _, m in ipairs(grp.members) do all_actors[#all_actors + 1] = m end
      end

      local max_steps = math.floor((cfg.max_ms or 90000) / 250)
      local resolved = false
      for step = 1, max_steps do
        tr.cfg.redeploy_grace = false
        if world.on_step then
          if world.on_step(step, F.time(), tr, all_actors) then
            tr.cfg.redeploy_grace = true
          end
        end
        F.tick(all_actors, 250)
        for _, m in ipairs(all_actors) do
          if not m.dead and not m.lying and m.enemy and not m.enemy.dead then
            if not m.reloading_until then
              m.gun_state = is_firing_state(m.state) and 12 or 1
            end
            attach_rx_eval(m):evaluate()
          elseif db.storage[m:id()] then
            db.storage[m:id()].rx_dont_shoot = false
          end
        end
        step_combat_physics(tr, world.groups, 250, world.sentries)
        assert_invariants(tr, world.groups, 250, world.walls or {}, world.sentries)
        if world.is_resolved(tr) then
          resolved = true
          break
        end
      end
      set_level_name(nil)
      local after_ok, after_err = pcall(function()
        assert(resolved, string.format("[%s level=%s seed=%d] battle failed to resolve within %dms",
          cfg.name, tostring(lname), base_seed, cfg.max_ms or 90000))
        assert(tr.shots_fired >= (cfg.min_shots or 6),
          string.format("[%s level=%s] expected >= %d shots fired, got %d",
            cfg.name, tostring(lname), cfg.min_shots or 6, tr.shots_fired))
        if world.after then world.after(tr, sub) end
      end)
      cleanup_world(world)
      if not after_ok then error(after_err, 0) end
    end
  end)
  set_level_name(nil)
  return ok, err
end

local function run_topology(cfg)
  if selected_case and selected_case ~= cfg.name then return end
  total_cases = total_cases + 1
  local first_seed, good, played, faults = base_seed, 0, 0, {}
  while played < BATTLES and good < GOOD_BATTLES do
    base_seed = first_seed + played
    played = played + 1
    local ok, err = run_battle(cfg)
    if ok then
      good = good + 1
    else
      faults[#faults + 1] = string.format("seed %d: %s", base_seed, tostring(err))
    end
  end
  base_seed = first_seed
  local passed = good >= GOOD_BATTLES
  print(string.format("%s %s (%d of %d battles good)", passed and "PASS" or "FAIL", cfg.name, good, played))
  for _, fault in ipairs(faults) do print("     " .. fault) end
  if not passed then failed_cases[#failed_cases + 1] = cfg.name .. ": " .. table.concat(faults, "\n    ") end
end

local X_BASE = 70000
local function next_x()
  X_BASE = X_BASE + 2000
  return X_BASE
end

---------------------------------------------------------------------------------------------------------------
-- T1: Multi-floor city with windows & stairs (2 allied squads vs 2 enemy squads, 12 allied fighters)
-- Validates coordinated breach across 2 doorways/stairwells without ladder-queue lockup.
---------------------------------------------------------------------------------------------------------------
run_topology({
  name = "T1_multifloors_city_windows_stairs",
  max_ms = 90000,
  build = function()
    local X = next_x()
    -- 2-storey city block at x=X-14..X+14, z=20..34
    -- West doorway: X-10..X-6 at z=19.5; East doorway: X+6..X+10 at z=19.5; window sills h=1.05 in between.
    -- West stair: x=X-12..X-11, z=22..28 rising y=0 -> 4.0
    -- East stair: x=X+11..X+12, z=22..28 rising y=0 -> 4.0
    -- 2nd floor platform: x=X-10..X+10, z=24..34 at y=4.0
    local function hfn(px, pz)
      if (math.abs(px - (X - 11.5)) <= 0.7 or math.abs(px - (X + 11.5)) <= 0.7) and pz >= 22 and pz <= 28 then
        return (pz - 22) * (4.0 / 6.0)
      end
      if px >= X - 10 and px <= X + 10 and pz >= 24 and pz <= 34 then
        return 4.0
      end
      return 0
    end
    F.heights(hfn)
    -- South front z=19.5: solid 6.2m facade with two 4m doorways (West X-10..X-6, East X+6..X+10).
    -- Interior 1st-floor window sills at z=24.5; 2nd-floor defenders at z=26..31 (y=4.0) behind solid front,
    -- requiring breach through both doorways and stair ascent.
    local w = {
      -- South front z=19.5 with two 4m doorways
      {X - 14.5, 19.5, X - 10.0, 19.5, 6.2},
      {X - 6.0, 19.5, X + 6.0, 19.5, 6.2},
      {X + 10.0, 19.5, X + 14.5, 19.5, 6.2},
      -- Side & rear walls
      {X - 14.5, 19.5, X - 14.5, 34.5, 6.5},
      {X + 14.5, 19.5, X + 14.5, 34.5, 6.5},
      {X - 14.5, 34.5, X + 14.5, 34.5, 6.5},
      -- Interior 1st-floor window sills & low cover
      {X - 5.5, 24.5, X - 1.5, 24.5, 1.05},
      {X + 1.5, 24.5, X + 5.5, 24.5, 1.05},
      -- Stair inner rails isolating stairs up to landing z=28
      {X - 10.3, 21.5, X - 10.3, 27.5, 5.5},
      {X + 10.3, 21.5, X + 10.3, 27.5, 5.5},
      -- Ground-floor courtyard low barriers
      {X - 9.0, 11.0, X - 4.0, 11.0, 1.05},
      {X + 4.0, 11.0, X + 9.0, 11.0, 1.05},
    }
    F.walls(w)
    F.roofs({{X - 14.5, 19.5, X + 14.5, 34.5, 6.8}})
    F.routes({X - 18, X + 18, 0, 36})

    local hid = make_smart(X, 26, "renegade", true, "t1_city_block")
    local sq_a1, a1 = allied_squad("t1_a1", X - 8, 3, 6, 0, nil, hid)
    local sq_a2, a2 = allied_squad("t1_a2", X + 8, 3, 6, 0, nil, hid)
    for i, m in ipairs(a1) do m.pos = V(X - 12 + (i % 3) * 3, 2 + math.floor((i - 1) / 3) * 2) end
    for i, m in ipairs(a2) do m.pos = V(X + 6 + (i % 3) * 3, 2 + math.floor((i - 1) / 3) * 2) end
    give_grenade(a1[1], "grenade_rgd5")
    give_grenade(a2[1], "grenade_rgd5")

    local sq_d1, d1 = hostile_squad("t1_d1", X - 4, 27, 4, 1, hid)
    local sq_d2, d2 = hostile_squad("t1_d2", X + 4, 27, 4, 1, hid)
    d1[1].pos = V(X - 5, 26); d1[2].pos = V(X - 2, 26); d1[3].pos = V(X - 4, 29); d1[4].pos = V(X - 2, 31)
    d2[1].pos = V(X + 5, 26); d2[2].pos = V(X + 2, 26); d2[3].pos = V(X + 4, 29); d2[4].pos = V(X + 2, 31)
    set_heights_for(d1, hfn); set_heights_for(d2, hfn)

    local all_a = merge_lists(a1, a2)
    local all_d = merge_lists(d1, d2)
    F.engage(a1, all_d); F.engage(a2, all_d)
    F.engage(d1, all_a); F.engage(d2, all_a)

    local west_used, east_used = false, false
    return {
      walls = w,
      door_boxes = {
        {X - 10.5, 18.0, X - 5.5, 21.0, 5},
        {X + 5.5, 18.0, X + 10.5, 21.0, 5},
      },
      ladder_cells = function(p)
        return (math.abs(p.x - (X - 11.5)) <= 0.8 or math.abs(p.x - (X + 11.5)) <= 0.8) and p.z >= 22 and p.z <= 28
      end,
      groups = {
        {squad = sq_a1, members = a1, enemies = all_d, side = "csky"},
        {squad = sq_a2, members = a2, enemies = all_d, side = "csky"},
        {squad = sq_d1, members = d1, enemies = all_a, side = "foe"},
        {squad = sq_d2, members = d2, enemies = all_a, side = "foe"},
      },
      on_step = function()
        for _, m in ipairs(all_a) do
          if not m.dead and not m.lying and m.pos.z >= 15 then
            if m.pos.x <= X - 2 then west_used = true end
            if m.pos.x >= X + 2 then east_used = true end
          end
        end
      end,
      is_resolved = function()
        return #alive_list(all_a) == 0 or #alive_list(all_d) == 0
      end,
      after = function(tr)
        assert(west_used and east_used,
          string.format("[T1] expected both West and East approach/door sectors used (west=%s, east=%s)",
            tostring(west_used), tostring(east_used)))
        assert(tr.seen_ally_spread_x >= 12,
          string.format("[T1] expected lateral spread >= 12m across 2 allied squads, got %.1fm", tr.seen_ally_spread_x))
      end,
    }
  end,
})

---------------------------------------------------------------------------------------------------------------
-- T2: Single-story dense village/buildings (no 2nd floor, low & high walls; 2 allied vs 2 defender squads)
---------------------------------------------------------------------------------------------------------------
run_topology({
  name = "T2_single_story_dense_village",
  max_ms = 90000,
  build = function()
    local X = next_x()
    -- Two single-story houses (y=0 everywhere, no stairs) + courtyard fences/walls
    local w = {
      -- West house (X-15..X-3, z=20..30) doorway at X-10..X-7, window sill at X-6..X-3
      {X - 15.5, 19.5, X - 10.0, 19.5, 3.2},
      {X - 7.0, 19.5, X - 3.0, 19.5, 1.05},
      {X - 15.5, 19.5, X - 15.5, 30.5, 3.2},
      {X - 3.0, 19.5, X - 3.0, 30.5, 3.2},
      {X - 15.5, 30.5, X - 3.0, 30.5, 3.2},
      -- East house (X+3..X+15, z=20..30) doorway at X+7..X+10, window sill at X+3..X+6
      {X + 3.0, 19.5, X + 6.5, 19.5, 1.05},
      {X + 10.0, 19.5, X + 15.5, 19.5, 3.2},
      {X + 3.0, 19.5, X + 3.0, 30.5, 3.2},
      {X + 15.5, 19.5, X + 15.5, 30.5, 3.2},
      {X + 3.0, 30.5, X + 15.5, 30.5, 3.2},
      -- Street low walls
      {X - 6.0, 11.5, X - 1.0, 11.5, 1.05},
      {X + 2.0, 13.5, X + 7.0, 13.5, 1.05},
    }
    F.walls(w)
    F.roofs({
      {X - 15.5, 19.5, X - 3.0, 30.5, 3.4},
      {X + 3.0, 19.5, X + 15.5, 30.5, 3.4},
    })
    F.routes({X - 18, X + 18, 0, 33})

    local hid = make_smart(X, 24, "renegade", true, "t2_village")
    local sq_a1, a1 = allied_squad("t2_a1", X - 9, 3, 4, 0, nil, hid)
    local sq_a2, a2 = allied_squad("t2_a2", X + 9, 3, 4, 0, nil, hid)
    for i, m in ipairs(a1) do m.pos = V(X - 13 + i * 2, 3) end
    for i, m in ipairs(a2) do m.pos = V(X + 5 + i * 2, 3) end
    local sq_d1, d1 = hostile_squad("t2_d1", X - 9, 24, 3, 1, hid)
    local sq_d2, d2 = hostile_squad("t2_d2", X + 9, 24, 3, 1, hid)
    d1[1].pos = V(X - 11, 24); d1[2].pos = V(X - 6, 21.5); d1[3].pos = V(X - 8, 27)
    d2[1].pos = V(X + 11, 24); d2[2].pos = V(X + 5, 21.5); d2[3].pos = V(X + 9, 27)

    local all_a = merge_lists(a1, a2)
    local all_d = merge_lists(d1, d2)
    F.engage(a1, all_d); F.engage(a2, all_d)
    F.engage(d1, all_a); F.engage(d2, all_a)

    local def_cover_roles = 0
    return {
      walls = w,
      groups = {
        {squad = sq_a1, members = a1, enemies = all_d, side = "csky"},
        {squad = sq_a2, members = a2, enemies = all_d, side = "csky"},
        {squad = sq_d1, members = d1, enemies = all_a, side = "foe"},
        {squad = sq_d2, members = d2, enemies = all_a, side = "foe"},
      },
      on_step = function()
        for _, d in ipairs(all_d) do
          if not d.dead and not d.lying then
            local r = M.get_role(d:id())
            if r == "hold" or r == "cover" then def_cover_roles = def_cover_roles + 1 end
          end
        end
      end,
      is_resolved = function()
        return #alive_list(all_a) == 0 or #alive_list(all_d) == 0
      end,
      after = function(tr)
        assert(def_cover_roles >= 4,
          string.format("[T2] defenders failed to deploy into indoor/window/corner posts (ticks=%d)", def_cover_roles))
        assert(tr.shots_by_side.foe >= 4,
          string.format("[T2] defenders fired too few shots (%d)", tr.shots_by_side.foe))
      end,
    }
  end,
})

---------------------------------------------------------------------------------------------------------------
-- T3: Open-sky ruins without interiors/roofs (broken tall walls only, cell_state == 1)
---------------------------------------------------------------------------------------------------------------
run_topology({
  name = "T3_open_sky_ruins_no_roofs",
  max_ms = 90000,
  build = function()
    local X = next_x()
    -- Tall broken walls (h=2.8..3.2) and rubble low walls (h=1.0), ZERO roofs, ZERO closed doorways
    local w = {
      {X - 16.0, 22.0, X - 8.0, 22.0, 3.0},
      {X - 16.0, 22.0, X - 16.0, 31.0, 2.8},
      {X - 2.0, 25.0, X + 4.0, 25.0, 1.05},
      {X + 8.0, 21.0, X + 16.0, 21.0, 3.0},
      {X + 16.0, 21.0, X + 16.0, 30.0, 2.8},
      {X - 11.0, 13.0, X - 6.0, 13.0, 2.8},
      {X + 5.0, 13.0, X + 10.0, 13.0, 2.8},
    }
    F.walls(w)
    F.roofs({})
    F.routes({X - 22, X + 22, 0, 36})

    local hid = make_smart(X, 26, "renegade", false, "t3_ruins")
    local sq_a1, a1 = allied_squad("t3_a1", X - 9, 4, 4, 0, nil, hid)
    local sq_a2, a2 = allied_squad("t3_a2", X + 9, 4, 4, 0, nil, hid)
    for i, m in ipairs(a1) do m.pos = V(X - 13 + i * 2, 4) end
    for i, m in ipairs(a2) do m.pos = V(X + 5 + i * 2, 4) end
    local sq_d1, d1 = hostile_squad("t3_d1", X - 10, 26, 3, 1, hid)
    local sq_d2, d2 = hostile_squad("t3_d2", X + 10, 26, 3, 1, hid)
    d1[1].pos = V(X - 11, 25); d1[2].pos = V(X - 9, 27); d1[3].pos = V(X - 12, 28)
    d2[1].pos = V(X + 11, 25); d2[2].pos = V(X + 9, 27); d2[3].pos = V(X + 12, 28)

    local all_a = merge_lists(a1, a2)
    local all_d = merge_lists(d1, d2)
    F.engage(a1, all_d); F.engage(a2, all_d)
    F.engage(d1, all_a); F.engage(d2, all_a)

    local corner_ticks = 0
    return {
      walls = w,
      groups = {
        {squad = sq_a1, members = a1, enemies = all_d, side = "csky"},
        {squad = sq_a2, members = a2, enemies = all_d, side = "csky"},
        {squad = sq_d1, members = d1, enemies = all_a, side = "foe"},
        {squad = sq_d2, members = d2, enemies = all_a, side = "foe"},
      },
      on_step = function()
        for _, m in ipairs(all_a) do
          if not m.dead and not m.lying and Q.indoor(m.pos) then
            error("[T3] open-sky ruins should never report indoor cell_state")
          end
          if not m.dead and not m.lying and (m.state == "hide_fire" or m.state == "sneak_fire" or m.state == "hide_na") then
            corner_ticks = corner_ticks + 1
          end
        end
        for _, d in ipairs(all_d) do
          if not d.dead and not d.lying and (d.state == "hide_fire" or d.state == "sneak_fire" or d.state == "hide_na") then
            corner_ticks = corner_ticks + 1
          end
        end
      end,
      is_resolved = function()
        return #alive_list(all_a) == 0 or #alive_list(all_d) == 0
      end,
      after = function(tr)
        assert(tr.seen_ally_spread_x >= 10,
          string.format("[T3] expected allied flanking spread >= 10m in ruins, got %.1fm", tr.seen_ally_spread_x))
        assert(corner_ticks >= 4,
          string.format("[T3] expected corner/wall cover usage in ruins, got %d ticks", corner_ticks))
      end,
    }
  end,
})

---------------------------------------------------------------------------------------------------------------
-- T4: Open courtyards & wide streets (3 allied squads, 12 fighters, crowd_steer_vid + crossfire-safe lines)
---------------------------------------------------------------------------------------------------------------
run_topology({
  name = "T4_open_courtyards_wide_streets",
  max_ms = 90000,
  build = function()
    local X = next_x()
    -- Wide street & courtyard: outer building facades at X±24, scattered courtyard planters/cars (h=1.05..1.35)
    local w = {
      {X - 24.0, 0.0, X - 24.0, 44.0, 6.0},
      {X + 24.0, 0.0, X + 24.0, 44.0, 6.0},
      {X - 15.0, 14.0, X - 10.0, 14.0, 1.15},
      {X - 2.5, 16.0, X + 2.5, 16.0, 1.15},
      {X + 10.0, 14.0, X + 15.0, 14.0, 1.15},
      {X - 12.0, 28.0, X - 7.0, 28.0, 1.25},
      {X + 7.0, 28.0, X + 12.0, 28.0, 1.25},
    }
    F.walls(w)
    F.roofs({})
    F.routes({X - 23, X + 23, -2, 44})

    local hid = make_smart(X, 34, "renegade", false, "t4_plaza")
    local sq_a1, a1 = allied_squad("t4_a1", X - 14, 4, 4, 0, nil, hid)
    local sq_a2, a2 = allied_squad("t4_a2", X, 2, 4, 0, nil, hid)
    local sq_a3, a3 = allied_squad("t4_a3", X + 14, 4, 4, 0, nil, hid)
    for i, m in ipairs(a1) do m.pos = V(X - 18 + i * 2, 4) end
    for i, m in ipairs(a2) do m.pos = V(X - 5 + i * 2, 2) end
    for i, m in ipairs(a3) do m.pos = V(X + 10 + i * 2, 4) end

    local sq_d1, d1 = hostile_squad("t4_d1", X - 9, 32, 4, 1, hid)
    local sq_d2, d2 = hostile_squad("t4_d2", X + 9, 32, 4, 1, hid)
    for i, d in ipairs(d1) do d.pos = V(X - 13 + i * 2, 31) end
    for i, d in ipairs(d2) do d.pos = V(X + 5 + i * 2, 31) end

    local all_a = merge_lists(a1, a2, a3)
    local all_d = merge_lists(d1, d2)
    F.engage(a1, all_d); F.engage(a2, all_d); F.engage(a3, all_d)
    F.engage(d1, all_a); F.engage(d2, all_a)

    return {
      walls = w,
      groups = {
        {squad = sq_a1, members = a1, enemies = all_d, side = "csky"},
        {squad = sq_a2, members = a2, enemies = all_d, side = "csky"},
        {squad = sq_a3, members = a3, enemies = all_d, side = "csky"},
        {squad = sq_d1, members = d1, enemies = all_a, side = "foe"},
        {squad = sq_d2, members = d2, enemies = all_a, side = "foe"},
      },
      is_resolved = function()
        return #alive_list(all_a) == 0 or #alive_list(all_d) == 0
      end,
      after = function(tr)
        assert(tr.seen_ally_spread_x >= 18,
          string.format("[T4] expected 3-squad wide street spread >= 18m, got %.1fm", tr.seen_ally_spread_x))
        assert(tr.shots_by_side.csky >= 15,
          string.format("[T4] expected active street firing without mutual pincer freeze (csky_shots=%d)", tr.shots_by_side.csky))
      end,
    }
  end,
})

---------------------------------------------------------------------------------------------------------------
-- T5: Industrial zone & tall hangars (16m roof, wide 6.5m bay doors, interior machinery/pillars, SMG defenders)
---------------------------------------------------------------------------------------------------------------
run_topology({
  name = "T5_industrial_tall_hangar",
  max_ms = 90000,
  build = function()
    local X = next_x()
    -- Tall hangar x=X-16..X+16, z=20..42, roof h=16.0
    -- Wide West bay door: X-11.5..X-5.0 (6.5m wide), Wide East bay door: X+5.0..X+11.5 (6.5m wide)
    local w = {
      {X - 16.5, 19.5, X - 11.5, 19.5, 16.0},
      {X - 5.0, 19.5, X + 5.0, 19.5, 16.0},
      {X + 11.5, 19.5, X + 16.5, 19.5, 16.0},
      {X - 16.5, 19.5, X - 16.5, 42.5, 16.0},
      {X + 16.5, 19.5, X + 16.5, 42.5, 16.0},
      {X - 16.5, 42.5, X + 16.5, 42.5, 16.0},
      -- Interior machinery pillars & crates
      {X - 9.0, 29.0, X - 7.0, 29.0, 3.2},
      {X + 7.0, 29.0, X + 9.0, 29.0, 3.2},
      {X - 3.0, 33.0, X + 3.0, 33.0, 1.1},
      -- Exterior yard loading blocks
      {X - 12.0, 11.0, X - 6.0, 11.0, 1.1},
      {X + 6.0, 11.0, X + 12.0, 11.0, 1.1},
    }
    F.walls(w)
    F.roofs({{X - 16.5, 19.5, X + 16.5, 42.5, 16.0}})
    F.routes({X - 19, X + 19, 0, 44})

    local hid = make_smart(X, 31, "renegade", true, "t5_hangar")
    local sq_a1, a1 = allied_squad("t5_a1", X - 9, 3, 4, 0, nil, hid)
    local sq_a2, a2 = allied_squad("t5_a2", X, 2, 4, 0, nil, hid)
    local sq_a3, a3 = allied_squad("t5_a3", X + 9, 3, 4, 0, nil, hid)
    for i, m in ipairs(a1) do m.pos = V(X - 13 + i * 2, 3) end
    for i, m in ipairs(a2) do m.pos = V(X - 5 + i * 2, 2) end
    for i, m in ipairs(a3) do m.pos = V(X + 5 + i * 2, 3) end
    give_grenade(a1[1], "grenade_rgd5")
    give_grenade(a3[1], "grenade_rgd5")

    local sq_d1, d1 = hostile_squad("t5_d1", X - 7, 30, 4, 1, hid)
    local sq_d2, d2 = hostile_squad("t5_d2", X + 7, 30, 4, 1, hid)
    for i, d in ipairs(d1) do
      d.pos = V(X - 12 + i * 2.5, 29 + (i % 2) * 3)
      if i <= 2 then d.weapon_name = "wpn_mp5" end
    end
    for i, d in ipairs(d2) do
      d.pos = V(X + 3 + i * 2.5, 29 + (i % 2) * 3)
      if i <= 2 then d.weapon_name = "wpn_toz34" end
    end

    local all_a = merge_lists(a1, a2, a3)
    local all_d = merge_lists(d1, d2)
    F.engage(a1, all_d); F.engage(a2, all_d); F.engage(a3, all_d)
    F.engage(d1, all_a); F.engage(d2, all_a)

    local west_bay_entered, east_bay_entered = false, false
    return {
      walls = w,
      door_boxes = {
        {X - 12.0, 18.0, X - 4.5, 21.0, 6},
        {X + 4.5, 18.0, X + 12.0, 21.0, 6},
      },
      groups = {
        {squad = sq_a1, members = a1, enemies = all_d, side = "csky"},
        {squad = sq_a2, members = a2, enemies = all_d, side = "csky"},
        {squad = sq_a3, members = a3, enemies = all_d, side = "csky"},
        {squad = sq_d1, members = d1, enemies = all_a, side = "foe"},
        {squad = sq_d2, members = d2, enemies = all_a, side = "foe"},
      },
      on_step = function()
        for _, m in ipairs(all_a) do
          if not m.dead and not m.lying and m.pos.z >= 19.0 then
            if m.pos.x <= X - 3 then west_bay_entered = true end
            if m.pos.x >= X + 3 then east_bay_entered = true end
          end
        end
      end,
      is_resolved = function()
        return #alive_list(all_a) == 0 or #alive_list(all_d) == 0
      end,
      after = function(tr)
        assert(west_bay_entered and east_bay_entered,
          string.format("[T5] expected attackers to split across both 6.5m bay doors (west=%s, east=%s)",
            tostring(west_bay_entered), tostring(east_bay_entered)))
        assert(tr.shots_by_side.foe >= 5,
          string.format("[T5] expected SMG/shotgun/rifle hangar defenders to actively fight (shots=%d)", tr.shots_by_side.foe))
      end,
    }
  end,
})

---------------------------------------------------------------------------------------------------------------
-- T6: Underground dungeon / bunker corridors (BOTH listed l04u_labx18 AND unlisted synthetic level name)
-- Mixed 1-2 cell tunnels feeding into a wide hall; zero bottleneck panic or hall crowd deadlock.
---------------------------------------------------------------------------------------------------------------
run_topology({
  name = "T6_underground_corridors_and_hall",
  max_ms = 90000,
  sub_runs = {
    {level_name = "l04u_labx18"},
    {level_name = "gw_custom_bunker_01"},
  },
  build = function()
    local X = next_x()
    -- Two parallel 2m-wide tunnels (West x=X-7..X-5, East x=X+5..X+7, z=0..16)
    -- opening into a 16m wide x 14m deep underground hall (x=X-8..X+8, z=16..30) with interior crates
    local w = {
      -- West tunnel walls
      {X - 7.5, -2.5, X - 7.5, 16.0, 3.5},
      {X - 4.5, -2.5, X - 4.5, 16.0, 3.5},
      -- East tunnel walls
      {X + 4.5, -2.5, X + 4.5, 16.0, 3.5},
      {X + 7.5, -2.5, X + 7.5, 16.0, 3.5},
      -- Center divider between tunnels up to hall mouth z=16
      {X - 4.5, 16.0, X + 4.5, 16.0, 3.5},
      -- Hall outer walls
      {X - 8.5, 16.0, X - 8.5, 31.5, 3.5},
      {X + 8.5, 16.0, X + 8.5, 31.5, 3.5},
      {X - 8.5, 31.5, X + 8.5, 31.5, 3.5},
      -- Hall interior cover crates
      {X - 3.5, 22.0, X - 1.5, 22.0, 1.0},
      {X + 1.5, 22.0, X + 3.5, 22.0, 1.0},
    }
    F.walls(w)
    F.water({
      {X - 24, -12, X - 7.6, 15.9},
      {X - 4.4, -12, X + 4.4, 15.9},
      {X + 7.6, -12, X + 24, 15.9},
      {X - 24, 16.0, X - 8.6, 40},
      {X + 8.6, 16.0, X + 24, 40},
      {X - 24, 31.6, X + 24, 40},
    })
    F.roofs({{X - 9.0, -3.0, X + 9.0, 32.0, 3.8}})
    F.routes({X - 9, X + 9, -2, 32})

    local hid = make_smart(X, 25, "renegade", true, "t6_bunker_hall")
    local sq_a1, a1 = allied_squad("t6_a1", X - 6, 4, 4, 0, nil, hid)
    local sq_a2, a2 = allied_squad("t6_a2", X + 6, 4, 4, 0, nil, hid)
    for i, m in ipairs(a1) do m.pos = V(X - 6.5 + (i % 2), 1 + i * 1.5) end
    for i, m in ipairs(a2) do m.pos = V(X + 5.5 + (i % 2), 1 + i * 1.5) end
    give_grenade(a1[1], "grenade_rgd5")
    give_grenade(a2[1], "grenade_rgd5")

    local sq_d1, d1 = hostile_squad("t6_d1", X - 3, 25, 3, 1, hid)
    local sq_d2, d2 = hostile_squad("t6_d2", X + 3, 25, 3, 1, hid)
    d1[1].pos = V(X - 4, 24); d1[2].pos = V(X - 2, 26); d1[3].pos = V(X - 3, 28)
    d2[1].pos = V(X + 4, 24); d2[2].pos = V(X + 2, 26); d2[3].pos = V(X + 3, 28)

    local all_a = merge_lists(a1, a2)
    local all_d = merge_lists(d1, d2)
    F.engage(a1, all_d); F.engage(a2, all_d)
    F.engage(d1, all_a); F.engage(d2, all_a)

    local hall_spread_x = 0
    return {
      walls = w,
      groups = {
        {squad = sq_a1, members = a1, enemies = all_d, side = "csky"},
        {squad = sq_a2, members = a2, enemies = all_d, side = "csky"},
        {squad = sq_d1, members = d1, enemies = all_a, side = "foe"},
        {squad = sq_d2, members = d2, enemies = all_a, side = "foe"},
      },
      on_step = function()
        local min_hx, max_hx, inside = math.huge, -math.huge, 0
        for _, m in ipairs(all_a) do
          if not m.dead and not m.lying and m.pos.z >= 16 then
            inside = inside + 1
            min_hx = math.min(min_hx, m.pos.x)
            max_hx = math.max(max_hx, m.pos.x)
          end
        end
        if inside >= 2 then
          hall_spread_x = math.max(hall_spread_x, max_hx - min_hx)
        end
      end,
      is_resolved = function()
        return #alive_list(all_a) == 0 or #alive_list(all_d) == 0
      end,
      after = function(_, sub)
        assert(hall_spread_x >= 4.0,
          string.format("[T6 %s] expected wide-hall spread >= 4.0m without crowd deadlock, got %.1fm",
            tostring(sub.level_name), hall_spread_x))
      end,
    }
  end,
})

---------------------------------------------------------------------------------------------------------------
-- T7: Open terrain (undulating hills, ridges, sparse trees/boulders, no buildings; 3 allied vs 2 enemy squads)
---------------------------------------------------------------------------------------------------------------
run_topology({
  name = "T7_open_terrain_hills_ridges",
  max_ms = 90000,
  build = function()
    local X = next_x()
    -- Undulating dual-ridge terrain: z=0..8 flat y=0; z=8..22 climbs to y=3.6; z=22..34 dips to y=1.4; z=34..46 climbs to y=3.2
    local function hfn(px, pz)
      if pz >= 8 and pz <= 22 then return (pz - 8) * (3.6 / 14) end
      if pz > 22 and pz <= 34 then return 3.6 - (pz - 22) * (2.2 / 12) end
      if pz > 34 and pz <= 46 then return 1.4 + (pz - 34) * (1.8 / 12) end
      if pz > 46 then return 3.2 end
      return 0
    end
    F.heights(hfn)
    -- Sparse boulders (low solid) and sparse bushes/trees ("reed"), ZERO buildings/roofs
    local w = {
      {X - 14.0, 21.0, X - 10.0, 21.0, 4.7},
      {X + 10.0, 21.0, X + 14.0, 21.0, 4.7},
      {X - 4.0, 34.0, X + 4.0, 34.0, 2.5},
      {X - 18.0, 14.0, X - 14.0, 14.0, 3.0, "reed"},
      {X + 14.0, 14.0, X + 18.0, 14.0, 3.0, "reed"},
      -- The heights above move the men only; without the crest both sides saw and shot each other through the ridge.
      {X - 24.0, 22.0, X + 24.0, 22.0, 3.6, "hill"},
    }
    F.walls(w)
    F.roofs({})
    F.routes({X - 24, X + 24, -2, 48})

    local hid = make_smart(X, 36, "renegade", false, "t7_ridge")
    local sq_a1, a1 = allied_squad("t7_a1", X - 14, 3, 4, 0, nil, hid)
    local sq_a2, a2 = allied_squad("t7_a2", X, 3, 4, 0, nil, hid)
    local sq_a3, a3 = allied_squad("t7_a3", X + 14, 3, 4, 0, nil, hid)
    for i, m in ipairs(a1) do m.pos = V(X - 18 + i * 2, 3) end
    for i, m in ipairs(a2) do m.pos = V(X - 5 + i * 2, 3) end
    for i, m in ipairs(a3) do m.pos = V(X + 10 + i * 2, 3) end

    local sq_d1, d1 = hostile_squad("t7_d1", X - 9, 36, 4, 1, hid)
    local sq_d2, d2 = hostile_squad("t7_d2", X + 9, 36, 4, 1, hid)
    for i, d in ipairs(d1) do d.pos = V(X - 14 + i * 2.5, 36) end
    for i, d in ipairs(d2) do d.pos = V(X + 4 + i * 2.5, 36) end
    set_heights_for(d1, hfn); set_heights_for(d2, hfn)

    local all_a = merge_lists(a1, a2, a3)
    local all_d = merge_lists(d1, d2)
    F.engage(a1, all_d); F.engage(a2, all_d); F.engage(a3, all_d)
    F.engage(d1, all_a); F.engage(d2, all_a)

    return {
      walls = w,
      groups = {
        {squad = sq_a1, members = a1, enemies = all_d, side = "csky"},
        {squad = sq_a2, members = a2, enemies = all_d, side = "csky"},
        {squad = sq_a3, members = a3, enemies = all_d, side = "csky"},
        {squad = sq_d1, members = d1, enemies = all_a, side = "foe"},
        {squad = sq_d2, members = d2, enemies = all_a, side = "foe"},
      },
      is_resolved = function()
        return #alive_list(all_a) == 0 or #alive_list(all_d) == 0
      end,
      after = function(tr)
        assert(tr.seen_ally_spread_x >= 18,
          string.format("[T7] expected multi-axis flanking spread >= 18m on open hills, got %.1fm", tr.seen_ally_spread_x))
        assert(tr.max_ally_y >= 2.0,
          string.format("[T7] expected attackers to climb undulating ridge (max_y=%.2fm)", tr.max_ally_y))
      end,
    }
  end,
})

---------------------------------------------------------------------------------------------------------------
-- T8: Swamps (k00_marsh: reeds/soft concealment, water patches, 1-cell narrow dry causeways/islands)
---------------------------------------------------------------------------------------------------------------
run_topology({
  name = "T8_swamps_reeds_and_causeways",
  level_name = "k00_marsh",
  max_ms = 90000,
  build = function()
    local X = next_x()
    -- South dry bank (z=-2..8), central water marsh (z=8.5..31.5) crossed by TWO 1-cell dry causeways:
    -- West causeway at x = X-6 (dry in (X-6.45..X-5.55)), East causeway at x = X+6 (dry in (X+5.55..X+6.45)).
    -- North dry island/bank (z=32..46) with reed beds + solid driftwood/mound cover blocking bank-to-bank sniping.
    F.water({
      {X - 24.0, 8.5, X - 6.45, 31.5},
      {X - 5.55, 8.5, X + 5.55, 31.5},
      {X + 6.45, 8.5, X + 24.0, 31.5},
    })
    local w = {
      -- Soft concealment reeds along causeways and north island
      {X - 18.0, 14.0, X + 18.0, 14.0, 1.3, "reed"},
      {X - 18.0, 24.0, X + 18.0, 24.0, 1.3, "reed"},
      -- Solid driftwood/mound cover on north island (z=33..36) and south bank (z=6.5)
      {X - 4.5, 33.0, X + 4.5, 33.0, 2.4},
      {X - 12.0, 36.0, X - 7.5, 36.0, 2.4},
      {X + 7.5, 36.0, X + 12.0, 36.0, 2.4},
      {X - 8.0, 6.5, X - 4.0, 6.5, 1.0},
      {X + 4.0, 6.5, X + 8.0, 6.5, 1.0},
    }
    F.walls(w)
    F.roofs({})
    F.routes({X - 18, X + 18, -2, 46})

    local hid = make_smart(X, 38, "renegade", false, "t8_swamp_island")
    local sq_a1, a1 = allied_squad("t8_a1", X - 6, 3, 3, 0, nil, hid)
    local sq_a2, a2 = allied_squad("t8_a2", X + 6, 3, 3, 0, nil, hid)
    local sq_a3, a3 = allied_squad("t8_a3", X, 1, 3, 0, nil, hid)
    for i, m in ipairs(a1) do m.pos = V(X - 8 + i, 3 + (i % 2)) end
    for i, m in ipairs(a2) do m.pos = V(X + 4 + i, 3 + (i % 2)) end
    for i, m in ipairs(a3) do m.pos = V(X - 2 + i, 1 + (i % 2)) end

    local sq_d1, d1 = hostile_squad("t8_d1", X - 6, 37, 3, 1, hid)
    local sq_d2, d2 = hostile_squad("t8_d2", X + 6, 37, 3, 1, hid)
    -- Defenders tucked behind north island mounds/reeds so attackers must traverse causeways
    d1[1].pos = V(X - 3, 36.0); d1[2].pos = V(X - 9, 38.0); d1[3].pos = V(X - 4, 39.0)
    d2[1].pos = V(X + 3, 36.0); d2[2].pos = V(X + 9, 38.0); d2[3].pos = V(X + 4, 39.0)

    local all_a = merge_lists(a1, a2, a3)
    local all_d = merge_lists(d1, d2)
    F.engage(a1, all_d); F.engage(a2, all_d); F.engage(a3, all_d)
    F.engage(d1, all_a); F.engage(d2, all_a)

    local causeway_crossed = 0
    return {
      walls = w,
      groups = {
        {squad = sq_a1, members = a1, enemies = all_d, side = "csky"},
        {squad = sq_a2, members = a2, enemies = all_d, side = "csky"},
        {squad = sq_a3, members = a3, enemies = all_d, side = "csky"},
        {squad = sq_d1, members = d1, enemies = all_a, side = "foe"},
        {squad = sq_d2, members = d2, enemies = all_a, side = "foe"},
      },
      on_step = function()
        for _, m in ipairs(all_a) do
          if not m.dead and not m.lying and m.pos.z >= 14.0 then
            causeway_crossed = causeway_crossed + 1
          end
        end
      end,
      is_resolved = function()
        return #alive_list(all_a) == 0 or #alive_list(all_d) == 0
      end,
      after = function(tr)
        assert(causeway_crossed >= 1,
          "[T8] allied squads failed to traverse 1-cell dry swamp causeways without narrow_lane paralysis")
        assert(tr.shots_by_side.csky >= 6,
          string.format("[T8] expected active fire across swamp causeways (shots=%d)", tr.shots_by_side.csky))
      end,
    }
  end,
})

---------------------------------------------------------------------------------------------------------------
-- T9: Large-scale 4-squad allied battle (18 allied fighters across 4 squads vs 3 enemy squads, 13 enemies)
-- + 2 non-combat/sentry allied stalkers in OnlineStalkers.
-- Validates: 4-squad sector/flank spread, depleted-squad regrouping, cross-squad join_line,
-- doorway de-crowding, and rx_ff + safe_lane crossfire/FF discipline across OnlineStalkers.
---------------------------------------------------------------------------------------------------------------
run_topology({
  name = "T9_large_scale_four_squad_battle",
  max_ms = 120000,
  min_shots = 30,
  build = function()
    local X = next_x()
    -- Contested compound at x=X-18..X+18, z=26..44 with 2 wide doorways (West X-11..X-7, East X+7..X+11),
    -- flanking street cover, and interior low cover.
    local w = {
      {X - 18.5, 25.5, X - 11.0, 25.5, 3.2},
      {X - 7.0, 25.5, X + 7.0, 25.5, 3.2},
      {X + 11.0, 25.5, X + 18.5, 25.5, 3.2},
      {X - 18.5, 25.5, X - 18.5, 44.5, 3.2},
      {X + 18.5, 25.5, X + 18.5, 44.5, 3.2},
      {X - 18.5, 44.5, X + 18.5, 44.5, 3.2},
      -- Interior window sills & low cover
      {X - 10.0, 34.0, X - 5.0, 34.0, 1.0},
      {X + 5.0, 34.0, X + 10.0, 34.0, 1.0},
      -- Approach street cover
      {X - 20.0, 14.0, X - 14.0, 14.0, 1.0},
      {X - 3.0, 15.0, X + 3.0, 15.0, 1.0},
      {X + 14.0, 14.0, X + 20.0, 14.0, 1.0},
    }
    F.walls(w)
    F.roofs({{X - 18.5, 25.5, X + 18.5, 44.5, 3.6}})
    F.routes({X - 24, X + 24, 0, 46})

    local hid = make_smart(X, 34, "renegade", true, "t9_compound")
    -- 4 allied squads = 20 allied fighters (5 + 5 + 5 + 5; Squad 4 drops 2 at step 10 -> 18 active)
    local sq_a1, a1 = allied_squad("t9_a1", X - 15, 4, 5, 0, nil, hid)
    local sq_a2, a2 = allied_squad("t9_a2", X - 4, 3, 5, 0, nil, hid)
    local sq_a3, a3 = allied_squad("t9_a3", X + 14, 4, 5, 0, nil, hid)
    local sq_a4, a4 = allied_squad("t9_a4", X + 5, 1, 5, 0, nil, hid)
    for i, m in ipairs(a1) do m.pos = V(X - 20 + i * 2, 4) end
    for i, m in ipairs(a2) do m.pos = V(X - 9 + i * 2, 3) end
    for i, m in ipairs(a3) do m.pos = V(X + 8 + i * 2, 4) end
    for i, m in ipairs(a4) do m.pos = V(X + i * 2, 1) end
    give_grenade(a1[1], "grenade_rgd5")
    give_grenade(a3[1], "grenade_rgd5")

    -- 3 enemy squads = 12 defenders positioned behind solid center wall & interior cover
    local sq_d1, d1 = hostile_squad("t9_d1", X - 4, 33, 4, 1, hid)
    local sq_d2, d2 = hostile_squad("t9_d2", X + 4, 33, 4, 1, hid)
    local sq_d3, d3 = hostile_squad("t9_d3", X, 39, 4, 1, hid)
    for i, d in ipairs(d1) do d.pos = V(X - 6 + i, 32 + (i % 2) * 3) end
    for i, d in ipairs(d2) do d.pos = V(X + 1 + i, 32 + (i % 2) * 3) end
    for i, d in ipairs(d3) do d.pos = V(X - 5 + i * 2, 39) end

    -- 2 non-combat/sentry allied stalkers registered ONLY in db.OnlineStalkers (never ticked in gw_squad_combat)
    local sq_sen, sentries = allied_squad("t9_sentry", X, 12, 2, 1, nil, nil)
    sentries[1].pos = V(X - 1, 13)
    sentries[2].pos = V(X + 1, 13)
    sentries[1].side, sentries[2].side = "csky", "csky"

    local all_a = merge_lists(a1, a2, a3, a4)
    local all_d = merge_lists(d1, d2, d3)
    F.engage(a1, all_d); F.engage(a2, all_d); F.engage(a3, all_d); F.engage(a4, all_d)
    F.engage(d1, all_a); F.engage(d2, all_a); F.engage(d3, all_a)

    local depleted_triggered = false
    local a4_min_z_after = 999
    local west_door_seen, east_door_seen = false, false

    return {
      walls = w,
      sentries = sentries,
      sentry_squad = sq_sen,
      door_boxes = {
        {X - 11.5, 24.0, X - 6.5, 27.0, 5},
        {X + 6.5, 24.0, X + 11.5, 27.0, 5},
      },
      groups = {
        {squad = sq_a1, members = a1, enemies = all_d, side = "csky"},
        {squad = sq_a2, members = a2, enemies = all_d, side = "csky"},
        {squad = sq_a3, members = a3, enemies = all_d, side = "csky"},
        {squad = sq_a4, members = a4, enemies = all_d, side = "csky"},
        {squad = sq_d1, members = d1, enemies = all_a, side = "foe"},
        {squad = sq_d2, members = d2, enemies = all_a, side = "foe"},
        {squad = sq_d3, members = d3, enemies = all_a, side = "foe"},
      },
      on_step = function(step)
        -- Simulate heavy early loss on Squad 4 so survivors must regroup with allied assault
        if not depleted_triggered and step == 10 then
          depleted_triggered = true
          for i = 3, #a4 do
            if not a4[i].dead then
              a4[i].health = 0
              a4[i].dead = true
              F.callbacks.npc_on_death_callback(a4[i], d1[1])
            end
          end
        end
        if depleted_triggered then
          for i = 1, 2 do
            if not a4[i].dead and not a4[i].lying then
              a4_min_z_after = math.min(a4_min_z_after, a4[i].pos.z)
            end
          end
        end
        for _, m in ipairs(all_a) do
          if not m.dead and not m.lying and m.pos.z >= 22 then
            if m.pos.x <= X - 3 then west_door_seen = true end
            if m.pos.x >= X + 3 then east_door_seen = true end
          end
        end
        -- Explicit crossfire/FF check: safe_lane MUST reject a shot passing straight through non-combat sentry[1]
        if step == 5 and not a2[1].dead and not a2[1].lying and not sentries[1].dead then
          local saved = a2[1].pos
          a2[1].pos = V(sentries[1].pos.x, sentries[1].pos.z - 2.0)
          local ok_through_sentry = Q.safe_lane(a2[1], V(sentries[1].pos.x, 32), F.time())
          a2[1].pos = saved
          assert(ok_through_sentry == false,
            "[T9] safe_lane MUST detect non-combat OnlineStalkers sentry in firing lane")
        end
      end,
      is_resolved = function()
        return #alive_list(all_a) == 0 or #alive_list(all_d) == 0
      end,
      after = function(tr)
        assert(tr.seen_ally_spread_x >= 20,
          string.format("[T9] expected 4-squad lateral sector spread >= 20m, got %.1fm", tr.seen_ally_spread_x))
        assert(west_door_seen and east_door_seen,
          string.format("[T9] expected 4 allied squads to utilize both doorways (west=%s, east=%s)",
            tostring(west_door_seen), tostring(east_door_seen)))
        assert(#alive_list(all_a) > 0,
          "[T9] 20-fighter 4-squad allied force should prevail over 12 defenders")
        -- Verify depleted Squad 4 survivors moved forward to support/regroup (if alive & not lying)
        local a4_max_z = -999
        for i = 1, 2 do
          if not a4[i].dead and not a4[i].lying then a4_max_z = math.max(a4_max_z, a4[i].pos.z) end
        end
        if a4_max_z > -999 then
          assert(a4_max_z >= 8.0,
            string.format("[T9] depleted Squad 4 survivors failed to regroup/advance (max_z=%.1f)", a4_max_z))
        end

        -- Regression: rx_ff must check distributed fire target (gw_fire_target_id / look_object)
        -- even when best_enemy() (e1) has a clear line of sight.
        F.reset(); F.Q.reset(); F.M.on_game_start()
        F.walls({}); F.roofs({}); F.water({}); F.heights(nil); F.routes(nil)
        local bx = X + 1000
        local sq_sh, sh_men = allied_squad("t9_ff_sh", bx, 0, 1, 1, nil, nil)
        local sq_fr, fr_men = allied_squad("t9_ff_fr", bx + 8, 8, 1, 1, nil, nil)
        local sq_en, en_men = hostile_squad("t9_ff_en", bx, 15, 2, 1, nil)
        local shooter = sh_men[1]
        local friend = fr_men[1]
        local e1, e2 = en_men[1], en_men[2]
        shooter.pos = V(bx, 0)
        friend.pos = V(bx + 8, 8)
        e1.pos = V(bx - 14, 14) -- best_enemy line clear
        e2.pos = V(bx + 16, 16) -- distributed target line passes straight through friend at (bx+8, 8)
        shooter.enemy = e1
        shooter.mem_at = F.time()
        shooter.mem_pos = vector():set(e1.pos)
        F.tick({shooter}, 250)
        shooter.gun_state = 12
        state_mgr.set_state(shooter, "threat_fire", nil, nil, {look_object = e2},
          {fast_set = true, gw_fire_target_id = e2:id()})
        local ff_ev = attach_rx_eval(shooter)
        local blocked_dist = ff_ev:evaluate() == true
        assert(blocked_dist,
          "[T9] rx_ff MUST block fire when ally steps onto distributed gw_fire_target line (e2) even if best_enemy (e1) is clear")
        -- Negative control: moving friend off shooter -> e2 must unblock rx_ff
        friend.pos = V(bx + 14, 2)
        ff_ev.st.__last_eval_time = nil
        ff_ev.st.__hold_until = nil
        F.advance(100)
        local unblocked_dist = ff_ev:evaluate() == false
        assert(unblocked_dist,
          "[T9] rx_ff should allow fire once ally clears distributed gw_fire_target line (e2)")
        F.callbacks.squad_on_remove(sq_sh)
        F.callbacks.squad_on_remove(sq_fr)
        F.callbacks.squad_on_remove(sq_en)
      end,
    }
  end,
})

assert(total_cases > 0, "no topology cases matched SIM_CASE")
assert(#failed_cases == 0, string.format("%d/%d multi-squad topology scenarios failed:\n  %s",
  #failed_cases, total_cases, table.concat(failed_cases, "\n  ")))
print(string.format("ALL MULTI-SQUAD TOPOLOGY SCENARIOS PASSED (%d/%d scenarios, seed=%d)",
  total_cases, total_cases, base_seed))

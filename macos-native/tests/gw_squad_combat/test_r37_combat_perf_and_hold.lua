-- R37 regression tests for surgical Lua fixes in:
--   1. gamedata/scripts/gw_squad_combat.script:
--      - Part A1: find_peek_vid flips `or` order so cheap window_fire_clear short-circuits gate_throat
--      - Part A2: FIGHT.nav.gate_throat exact mathematical pruning (hl+hr<=9.2 & early break at off>=4.7)
--      - Part A3: advance_vertex seen-vid dedup, no_tree=true, and lazy chokepoint evaluation (exact winner)
--      - Part A4: per-frame 12ms soft CPU budget (FIGHT.frame_start, FIGHT.frame_budget_left,
--                 FIGHT.heavy_search_ok >=1 guaranteed), hold_anchor cap 2, defense.overwatch no_tree=true +
--                 skip scan_buildings on best_score>=24 or budget exhausted, defense.post skip nested
--                 find_position probes once best found & budget exhausted
--      - Part B3: action_squad_combat:initialize clears stale sm.callback = nil; role=hold repeat-stall
--                 on same lvid within 12s parks cleanly at lvid for 6000ms (hold_park_until) instead of looping
--      - Part C:  wounded_taken rejects dead/wounded claimants (eliminating CNPP-2 ping-pong) +
--                 4000ms distance-steal hysteresis when closer squad is engaged with standing enemies (>15m)
--   2. gamedata/scripts/move_mgr.script:
--      - Part B1: move_mgr:finalize clears sm.callback when owned by self;
--                 time_callback & turn_end_callback bail immediately when combat_active(self.object)
--   3. gamedata/scripts/xr_camper.script:
--      - Part B2: add_to_binder adds world_property(gw_squad_combat.evaid, false) precondition
--   4. Static invariants: pure CRLF, clean compile, exact col0=181 & ox2<=183 on gw_squad_combat, debug=true
--
-- Usage:
--   SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/test_r37_combat_perf_and_hold.lua < /dev/null

arg = arg or {}
arg[1] = arg[1] or "gamedata/scripts/gw_squad_combat.script"
arg[2] = arg[2] or "gamedata/configs/ai_tweaks/gw_squad_combat.ltx"
local base_dir = (arg[0] and arg[0]:match("^(.*/)")) or "macos-native/tests/gw_squad_combat/"

local orig_getenv = os.getenv
if orig_getenv("SIM_SMART_COVER") ~= "1" then
  os.getenv = function(k)
    if k == "SIM_SMART_COVER" then return "1" end
    return orig_getenv(k)
  end
end
dofile(orig_getenv("FIXTURE") or (base_dir .. "sim_dynamics.lua"))
os.getenv = orig_getenv

local F = assert(GW_COMBAT_FIXTURE, "GW_COMBAT_FIXTURE missing")
local M, Q, SC, N = F.M, F.Q, F.SC, F.N

local passed = 0
local function case(name, fn)
  fn()
  passed = passed + 1
  print("PASS " .. name)
end

local function find_upvalue(fn, want, seen, depth)
  seen, depth = seen or {}, depth or 0
  if (type(fn) ~= "function" and type(fn) ~= "table") or seen[fn] or depth > 6 then return nil end
  seen[fn] = true
  if type(fn) == "function" then
    for i = 1, 256 do
      local k, v = debug.getupvalue(fn, i)
      if not k then break end
      if k == want then return v end
      if type(v) == "function" or type(v) == "table" then
        local nested = find_upvalue(v, want, seen, depth + 1)
        if nested ~= nil then return nested end
      end
    end
  else
    for _, v in pairs(fn) do
      if type(v) == "function" or type(v) == "table" then
        local nested = find_upvalue(v, want, seen, depth + 1)
        if nested ~= nil then return nested end
      end
    end
  end
  return nil
end

local FIGHT = assert(find_upvalue(M.on_game_start, "FIGHT"), "FIGHT upvalue missing")
local roles = assert(find_upvalue(M.on_game_start, "roles"), "roles upvalue missing")
local groups = assert(find_upvalue(M.on_game_start, "groups"), "groups upvalue missing")
local fighter_squad = assert(find_upvalue(M.on_game_start, "fighter_squad"), "fighter_squad upvalue missing")
local rate_position = assert(find_upvalue(FIGHT.defense.post, "rate_position"), "rate_position upvalue missing")
local update_squad = assert(find_upvalue(M.on_game_start, "update_squad"), "update_squad upvalue missing")
local hold_anchor = assert(find_upvalue(update_squad, "hold_anchor"), "hold_anchor upvalue missing")
local advance_vertex = assert(find_upvalue(update_squad, "advance_vertex"), "advance_vertex upvalue missing")

local function make_class_fn(env_ref)
  return function(cname)
    local cls = {}
    cls.__index = cls
    cls.__name = cname
    local mt = {
      __call = function(t, ...)
        local inst = setmetatable({}, t)
        if t.__init then t.__init(inst, ...) end
        return inst
      end,
    }
    setmetatable(cls, mt)
    env_ref[cname] = cls
    return function(parent) if parent then mt.__index = parent end; return cls end
  end
end

-- =============================================================================
-- Part A1: find_peek_vid flips `or` order so window_fire_clear short-circuits gate_throat
-- =============================================================================
case("R37_A1_find_peek_vid_short_circuits_gate_throat", function()
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil)
  local x = 100
  -- Solid wall blocking sight directly from (x, 0) to (x, 20), open to the right at x+2
  F.walls({
    { x - 3.0, 2.0, x + 0.8, 2.0, 3.0 },
  })
  local _, men = F.squad("r37_a1", x, 0, 1, 1)
  local npc = men[1]
  local vid = npc:level_vertex_id()
  local epos = F.vec(x, 20)

  local gt_calls = 0
  local orig_gt = FIGHT.nav.gate_throat
  local orig_wfc = FIGHT.window_fire_clear

  -- (a) When window_fire_clear is true, gate_throat must NEVER be called!
  FIGHT.nav.gate_throat = function(...)
    gt_calls = gt_calls + 1
    return orig_gt(...)
  end
  FIGHT.window_fire_clear = function() return true end
  FIGHT.geo = nil
  local kind, _, peek = rate_position(npc, vid, epos, nil, true)
  assert(kind == "corner" and peek ~= nil, "corner must still find valid peek vertex (got " .. tostring(kind) .. ")")
  assert(gt_calls == 0, "window_fire_clear==true must short-circuit gate_throat (got " .. gt_calls .. " calls)")

  -- (b) When window_fire_clear is false and NPC has no leash_center, gate_throat IS consulted
  FIGHT.window_fire_clear = function() return false end
  FIGHT.nav.gate_throat = function(...)
    gt_calls = gt_calls + 1
    return F.vec(0, 1)
  end
  FIGHT.geo = nil
  roles[npc:id()] = { role = "move", expire = F.time() + 10000 }
  local kind2, _, peek2 = rate_position(npc, vid, epos, nil, true)
  assert(kind2 == "corner" and peek2 ~= nil, "gate_throat fallback must still return valid peek")
  assert(gt_calls >= 1, "when window_fire_clear==false and unleashed, gate_throat must be consulted")

  -- (c) When window_fire_clear is false and NPC HAS leash_center, gate_throat is skipped
  gt_calls = 0
  FIGHT.geo = nil
  roles[npc:id()] = { role = "hold", leash_center = F.vec(x, 0), expire = F.time() + 10000 }
  local kind3, _, peek3 = rate_position(npc, vid, epos, nil, true)
  assert(kind3 == "corner" and peek3 ~= nil, "fallback fb_pv still returns valid peek for leashed defender")
  assert(gt_calls == 0, "leashed defender must not call gate_throat even when window_fire_clear==false")

  FIGHT.nav.gate_throat = orig_gt
  FIGHT.window_fire_clear = orig_wfc
end)

-- =============================================================================
-- Part A2: FIGHT.nav.gate_throat exact mathematical pruning & ray reduction
-- =============================================================================
case("R37_A2_gate_throat_pruning_pure_equivalence_and_ray_reduction", function()
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil)

  -- Unpruned reference oracle matching the exact pre-R37 offset loop
  local offsets = { 1.3, 2.3, 3.4, 4.1, 4.7, 6.2, 7.6 }
  local function oracle_wings(solid_fn, sx, sz, lx, lz, base_y, vback, back_range)
    local hl, d_l, hr, d_r
    local v1 = F.vec(0, 0)
    local rays = 0
    for _, off in ipairs(offsets) do
      if not hl then
        v1:set(sx + lx * off, base_y, sz + lz * off)
        rays = rays + 1
        local dl = solid_fn(v1, vback, back_range)
        if dl then
          v1:set(sx + lx * (off + 1.2), base_y, sz + lz * (off + 1.2))
          rays = rays + 1
          local wl = solid_fn(v1, vback, back_range)
          if wl and math.abs(wl - dl) <= 2.2 then hl, d_l = off, dl end
        end
      end
      if not hr then
        v1:set(sx - lx * off, base_y, sz - lz * off)
        rays = rays + 1
        local dr = solid_fn(v1, vback, back_range)
        if dr then
          v1:set(sx - lx * (off + 1.2), base_y, sz - lz * (off + 1.2))
          rays = rays + 1
          local wr = solid_fn(v1, vback, back_range)
          if wr and math.abs(wr - dr) <= 2.2 then hr, d_r = off, dr end
        end
      end
      if hl and hr then break end
    end
    local pass = hl ~= nil and hr ~= nil and (hl + hr) <= 9.2 and math.abs(d_l - d_r) <= 2.2
    return pass, hl, hr, d_l, d_r, rays
  end

  local orig_solid = FIGHT.solid_distance
  local orig_channel = FIGHT.nav.channel

  -- (a) Open ground: 0 walls -> verify 29% fewer wing rays (30 vs 42 across 3 bearings)
  local open_rays = 0
  FIGHT.nav.channel = function() return false end
  FIGHT.solid_distance = function(from, dir, dist)
    open_rays = open_rays + 1
    return orig_solid(from, dir, dist)
  end
  FIGHT.geo = nil
  FIGHT.nav.static_gt = nil
  local res_open = FIGHT.nav.gate_throat(F.vec(200, 0), F.vec(200, 30), nil)
  assert(res_open == false, "open ground must return false")
  -- 3 bearings * 5 offsets (1.3..4.7) * 2 sides = 30 rays (vs unpruned 3 * 7 * 2 = 42 rays)
  assert(open_rays == 30, "open ground gate_throat must cast 30 wing rays (29% cut from 42), got " .. open_rays)

  -- (b) Exhaustive pairwise sweep over all (left_hit_offset, right_hit_offset) including nil
  local test_offs = { false, 1.3, 2.3, 3.4, 4.1, 4.7, 6.2, 7.6 }
  local pos = F.vec(220, 0)
  local enemy = F.vec(220, 30)
  local total_pruned_rays, total_oracle_rays = 0, 0

  for _, l_off in ipairs(test_offs) do
    for _, r_off in ipairs(test_offs) do
      -- Synthetic wall along z = 0 (back_dist = 1.8 from start_fwd=1.8) with wings starting at l_off (x <= 220 - l_off) and r_off (x >= 220 + r_off)
      -- Note for gdir = (0, 0, 1): lx = -gdir.z = -1, lz = gdir.x = 0 -> left is x = 220 - off, right is x = 220 + off
      local function synth_solid(v, vback, br)
        -- Only respond for the primary bearing (vback.z < -0.95) so k=1 tests exact wing math
        if math.abs(vback.z + 1) > 0.05 then return nil end
        -- Center clearance probe at y = pos.y + 0.55 must remain open
        if v.y < 0.8 then return nil end
        local dx = v.x - pos.x
        if dx < 0 and l_off and (-dx) >= l_off - 0.05 then return 1.8 end
        if dx > 0 and r_off and dx >= r_off - 0.05 then return 1.8 end
        return nil
      end

      local expected_ok, _, _, _, _, orays = oracle_wings(synth_solid, pos.x, pos.z + 1.8, -1, 0, pos.y + 1.1, F.vec(0, -1), 3.0)
      local actual_rays = 0
      FIGHT.solid_distance = function(v, d, br)
        if math.abs(d.z + 1) <= 0.05 and v.y >= 0.8 then actual_rays = actual_rays + 1 end
        return synth_solid(v, d, br)
      end
      FIGHT.geo = nil
      FIGHT.nav.static_gt = nil
      local actual = FIGHT.nav.gate_throat(pos, enemy, nil)
      local actual_ok = actual ~= false and actual ~= nil
      assert(actual_ok == expected_ok,
        string.format("gate_throat mismatch for l_off=%s r_off=%s: expected=%s actual=%s",
          tostring(l_off), tostring(r_off), tostring(expected_ok), tostring(actual_ok)))
      assert(actual_rays <= orays,
        string.format("pruned rays (%d) must never exceed oracle rays (%d) for l=%s r=%s",
          actual_rays, orays, tostring(l_off), tostring(r_off)))
      total_pruned_rays = total_pruned_rays + actual_rays
      total_oracle_rays = total_oracle_rays + orays
    end
  end
  assert(total_pruned_rays < total_oracle_rays,
    string.format("pruned sweep must cast strictly fewer rays (%d < %d)", total_pruned_rays, total_oracle_rays))

  -- Specific boundary checks:
  -- 1.3 + 7.6 = 8.9 <= 9.2 MUST PASS; 4.7 + 4.7 = 9.4 > 9.2 MUST FAIL; 2.3 + 6.2 = 8.5 <= 9.2 MUST PASS
  FIGHT.solid_distance = orig_solid
  FIGHT.nav.channel = orig_channel

  -- Real wall geometry test: 7.6m wide depot gate hugging 1.0m from left post (1.3 + 6.2/7.6) still passes!
  F.walls({
    { 300 - 12, 12, 300 - 3.8, 12, 3.0 },
    { 300 + 3.8, 12, 300 + 12, 12, 3.0 },
  })
  FIGHT.geo = nil; FIGHT.nav.static_gt = nil
  local wide_res = FIGHT.nav.gate_throat(F.vec(300 - 2.8, 12), F.vec(300, 30), level.vertex_id(F.vec(300 - 2.8, 12)))
  assert(wide_res ~= false, "asymmetric wide depot gate (1.3 + 6.2..7.6 <= 9.2) must still trigger gate_throat")
end)

-- =============================================================================
-- Part A3: advance_vertex dedup, no_tree=true, and lazy chokepoint equivalence
-- =============================================================================
case("R37_A3_advance_vertex_dedup_no_tree_and_lazy_chokepoint_equivalence", function()
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil)
  local x = 400
  -- Place a low wall in front of NPC so candidates are blind (triggering tree_peek if no_tree were false)
  F.walls({
    { x - 30, 35, x + 30, 35, 3.0 },
  })
  local _, men = F.squad("r37_a3", x, 0, 1, 1)
  local npc = men[1]
  local foe_pos = F.vec(x, 50)
  local goal = F.vec(x, 40)

  -- (a) Dedup + no_tree=true: return same 3 vids repeatedly across all fan rays/steps
  local vA = level.vertex_id(F.vec(x, 10))
  local vB = level.vertex_id(F.vec(x + 2, 12))
  local vC = level.vertex_id(F.vec(x - 2, 14))
  local seq_vids = { vA, vB, vC }
  local orig_vid_dir = level.vertex_in_direction
  local orig_tp = SC.tree_peek
  local orig_choke = FIGHT.nav.chokepoint
  local orig_cause = FIGHT.nav.open_causeway
  local orig_prot = FIGHT.protected

  local tp_calls = 0
  SC.tree_peek = function(...)
    tp_calls = tp_calls + 1
    return nil
  end

  local npc_lvid = npc:level_vertex_id()
  local vid_dir_i = 0
  level.vertex_in_direction = function(from_v, dir, d)
    if from_v == npc_lvid and d >= 6 then
      vid_dir_i = vid_dir_i + 1
      return seq_vids[((vid_dir_i - 1) % #seq_vids) + 1]
    end
    return orig_vid_dir(from_v, dir, d)
  end

  local prot_seen = {}
  FIGHT.protected = function(n, vid, ep)
    prot_seen[vid] = (prot_seen[vid] or 0) + 1
    return orig_prot(n, vid, ep)
  end

  FIGHT.geo = nil
  local chosen1 = advance_vertex(npc, goal, foe_pos, 14, 6, 1, false)
  assert(chosen1 ~= nil, "advance_vertex must return a valid candidate")
  assert(tp_calls == 0, "advance_vertex must pass no_tree=true so tree_peek is never called (got " .. tp_calls .. ")")
  for v, cnt in pairs(prot_seen) do
    assert(cnt == 1, string.format("duplicate vid %s must be evaluated only once (got %d)", tostring(v), cnt))
  end

  -- (b) Lazy chokepoint exact equivalence:
  -- Build 5 distinct vertices at increasing forward distances (all open ground so no walls):
  --   v1 (z=16, choke=true)  -> high raw score, penalized -16
  --   v2 (z=12, choke=false) -> medium score, beats v1-16
  --   v3 (z=8,  choke=false) -> low score (< v2) -> MUST NOT invoke chokepoint!
  --   v4 (z=18, choke=true)  -> higher raw score (> v2), penalized -16 -> MUST NOT beat v2!
  --   v5 (z=22, choke=false) -> highest score (> v2) -> wins!
  F.walls({})
  local v1 = level.vertex_id(F.vec(x, 16))
  local v2 = level.vertex_id(F.vec(x, 12))
  local v3 = level.vertex_id(F.vec(x, 8))
  local v4 = level.vertex_id(F.vec(x, 18))
  local v5 = level.vertex_id(F.vec(x, 22))
  local choke_set = { [v1] = true, [v4] = true }
  local choke_called = {}

  FIGHT.nav.open_causeway = function() return false end
  FIGHT.nav.chokepoint = function(_, _, vid)
    choke_called[vid] = (choke_called[vid] or 0) + 1
    return choke_set[vid] == true
  end

  -- Case b1: order {v1, v2, v3, v4, v5} -> v5 must win, and v3 (raw < best=v2) must NEVER call chokepoint!
  local list1 = { v1, v2, v3, v4, v5 }
  local idx = 0
  level.vertex_in_direction = function(from_v, dir, d)
    if from_v == npc_lvid and d >= 6 then
      idx = idx + 1
      return list1[idx] or v3
    end
    return orig_vid_dir(from_v, dir, d)
  end
  FIGHT.geo = nil
  local win1 = advance_vertex(npc, goal, foe_pos, 18, 6, 1, false)
  assert(win1 == v5, "winner with {v1(choke),v2,v3,v4(choke),v5} must be v5, got " .. tostring(win1))
  assert(choke_called[v3] == nil, "low-scoring candidate v3 must skip chokepoint completely")
  assert(choke_called[v1] == 1 and choke_called[v2] == 1 and choke_called[v4] == 1 and choke_called[v5] == 1,
    "only candidates beating current best_score should invoke chokepoint")

  -- Case b2: without v5 -> {v1(choke), v2, v3, v4(choke)} -> v2 must win (v4 penalized -16 loses to v2!)
  choke_called = {}
  local list2 = { v1, v2, v3, v4 }
  idx = 0
  level.vertex_in_direction = function(from_v, dir, d)
    if from_v == npc_lvid and d >= 6 then
      idx = idx + 1
      return list2[idx] or v3
    end
    return orig_vid_dir(from_v, dir, d)
  end
  FIGHT.geo = nil
  local win2 = advance_vertex(npc, goal, foe_pos, 18, 6, 1, false)
  assert(win2 == v2, "v4(choke) must NOT beat v2 after -16 penalty; expected v2, got " .. tostring(win2))
  assert(choke_called[v3] == nil, "v3 must still skip chokepoint")

  level.vertex_in_direction = orig_vid_dir
  SC.tree_peek = orig_tp
  FIGHT.nav.chokepoint = orig_choke
  FIGHT.nav.open_causeway = orig_cause
  FIGHT.protected = orig_prot
end)

-- =============================================================================
-- Part A4: Per-frame 12ms CPU budget, hold_anchor cap 2, overwatch & post guards
-- =============================================================================
case("R37_A4_frame_budget_heavy_search_hold_anchor_overwatch_and_post", function()
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil)
  local orig_clock = os.clock
  local orig_dev = _G.device
  local orig_tp = SC.tree_peek
  local orig_deploy = FIGHT.tactics and FIGHT.tactics.deployment
  local orig_iseeds = FIGHT.defense.indoor_seeds
  local orig_lends = FIGHT.nav.ladder_ends
  local orig_find_pos = find_upvalue(FIGHT.defense.post, "find_position")

  local ok, err = pcall(function()
    local fake_clock = 100.0
    local cur_fr = 700
    os.clock = function() return fake_clock end
    _G.device = function() return { frame = cur_fr } end

    -- (a0) update_squad records FIGHT.frame_start on first call per dev.frame and resets on frame change
    local sq_u, _ = F.squad("r37_a4_upd", 480, 0, 1, 1)
    FIGHT.upd_frame, FIGHT.upd_count, FIGHT.search_frame, FIGHT.search_count, FIGHT.frame_start = nil, nil, nil, 0, nil
    groups[sq_u.id] = { next_update = 0 }
    update_squad(sq_u, F.time())
    assert(FIGHT.upd_frame == cur_fr and FIGHT.frame_start == 100.0,
      "first update_squad on fresh frame must record FIGHT.frame_start = os.clock()")
    fake_clock = 100.007
    groups[sq_u.id].next_update = 0
    update_squad(sq_u, F.time())
    assert(FIGHT.frame_start == 100.0,
      "second update_squad on same frame must preserve initial FIGHT.frame_start")
    cur_fr = 701
    fake_clock = 100.050
    groups[sq_u.id].next_update = 0
    update_squad(sq_u, F.time())
    assert(FIGHT.upd_frame == 701 and FIGHT.frame_start == 100.050,
      "update_squad on new dev.frame must reset FIGHT.frame_start")

    cur_fr = 702
    fake_clock = 100.0

    -- (a) FIGHT.heavy_search_ok: guaranteed 1st search even if >=12ms elapsed, 2nd blocked at >=12ms
    FIGHT.upd_frame = cur_fr
    FIGHT.upd_count = 1
    FIGHT.search_frame = cur_fr - 1
    FIGHT.search_count = 0
    FIGHT.frame_start = 100.0

    fake_clock = 100.005 -- 5ms < 12ms
    assert(FIGHT.frame_budget_left() == true, "5ms elapsed must report frame_budget_left() == true")
    fake_clock = 100.012 -- 12ms >= 12ms
    assert(FIGHT.frame_budget_left() == false, "12ms elapsed must report frame_budget_left() == false")
    -- Stale frame_start from a previous frame must NOT falsely expire budget on a newer frame
    cur_fr = 799
    assert(FIGHT.frame_budget_left() == true, "stale frame_start from earlier dev.frame must return true")
    _G.device = nil
    assert(FIGHT.frame_budget_left() == true, "headless nil device() must return true")
    _G.device = function() return { frame = cur_fr } end
    cur_fr = 702

    -- Even with 20ms already elapsed on this frame, used==0 MUST still be allowed (no starvation!)
    fake_clock = 100.020
    assert(FIGHT.heavy_search_ok(2) == true, "1st heavy search (used==0) must NEVER starve even when >=12ms elapsed")
    assert(FIGHT.search_count == 1)
    assert(FIGHT.heavy_search_ok(2) == false, "2nd heavy search (used==1) must defer when >=12ms elapsed")

    -- Next frame resets search_count and refreshes frame_start
    cur_fr = 701
    fake_clock = 101.000
    assert(FIGHT.heavy_search_ok(2) == true, "fresh frame allows 1st search")
    fake_clock = 101.004 -- 4ms < 12ms
    assert(FIGHT.heavy_search_ok(2) == true, "fresh frame <12ms allows 2nd search")
    assert(FIGHT.heavy_search_ok(2) == false, "3rd search still capped by cap=2")

    -- Mock-safe when os.clock is absent
    os.clock = nil
    assert(FIGHT.frame_budget_left() == true, "frame_budget_left must be mock-safe when os.clock is nil")
    cur_fr = 702
    assert(FIGHT.heavy_search_ok(2) == true and FIGHT.heavy_search_ok(2) == true and FIGHT.heavy_search_ok(2) == false,
      "heavy_search_ok must still enforce cap when os.clock is nil")
    os.clock = function() return fake_clock end

    -- (b) hold_anchor aligned from heavy_search_ok(3) -> heavy_search_ok(2)
    local x = 500
    local _, men = F.squad("r37_a4_ha", x, 0, 1, 1)
    local npc = men[1]
    local _, foes = F.enemies(x, 30, 1)
    local foe = foes[1]
    local tactics_tbl = assert(find_upvalue(hold_anchor, "tactics"), "tactics upvalue missing")
    local orig_t_deploy = tactics_tbl.deployment
    local deploy_calls = 0
    tactics_tbl.deployment = function(...)
      deploy_calls = deploy_calls + 1
      return level.vertex_id(F.vec(x + 2, 2))
    end
    FIGHT.deploy_cache = {}
    cur_fr = 703
    fake_clock = 102.000
    FIGHT.upd_frame, FIGHT.search_frame, FIGHT.search_count, FIGHT.frame_start = cur_fr, cur_fr, 2, fake_clock
    local anchor_in = npc:level_vertex_id()
    local res_ha = hold_anchor(npc, foe:position(), anchor_in, "hold", foe)
    assert(deploy_calls == 0 and res_ha == anchor_in,
      "hold_anchor must use heavy_search_ok(2) so search_count==2 skips deployment and returns anchor")
    FIGHT.search_count = 1
    local res_ha2 = hold_anchor(npc, foe:position(), anchor_in, "hold", foe)
    assert(deploy_calls == 1 and res_ha2 ~= anchor_in,
      "hold_anchor must run deployment when search_count < 2 and budget left")
    tactics_tbl.deployment = orig_t_deploy

    -- (c) defense.overwatch: no_tree=true, prefer_indoor==nil skips scan_buildings on budget exhaustion (sets ends_pending -> +250ms, no neg_cache)
    local hid = F.fresh_id()
    local home = { id = hid, is_smart = true, owning_faction = "csky", position = F.vec(x, 0), props = { base = 1 } }
    F.smarts[hid] = home
    local g_ow = { seen = {} }
    local tp_ow_calls = 0
    SC.tree_peek = function(...) tp_ow_calls = tp_ow_calls + 1; return nil end
    local iseed_calls = 0
    FIGHT.defense.indoor_seeds = function(...)
      iseed_calls = iseed_calls + 1
      return { level.vertex_id(F.vec(x + 4, 4)) }
    end
    FIGHT.nav.ladder_ends = function() return {} end

    -- Case c1: budget exhausted, prefer_indoor==nil, scan_ladders finds nothing -> scan_buildings skipped, ow_next = tg + 250, neg_cache not poisoned
    cur_fr = 704
    fake_clock = 103.000
    FIGHT.upd_frame, FIGHT.search_frame, FIGHT.search_count, FIGHT.frame_start = cur_fr, cur_fr - 1, 0, fake_clock
    FIGHT.defense.ow_neg_cache = {}
    fake_clock = 103.020 -- 20ms >= 12ms; 1st heavy_search_ok(2) still succeeds, then frame_budget_left()==false
    local ow1 = FIGHT.defense.overwatch(g_ow, npc, home.position, F.vec(x, 35), nil, F.time(), home, 80, true, nil)
    assert(ow1 == nil, "overwatch returns nil when ladders empty and buildings budget-deferred")
    assert(iseed_calls == 0, "scan_buildings must be skipped when frame_budget_left()==false (got " .. iseed_calls .. ")")
    assert(g_ow.ow_next[npc:id()] == F.time() + 250,
      "budget-deferred overwatch must schedule quick +250ms retry, got " .. tostring(g_ow.ow_next[npc:id()] - F.time()))
    assert(next(FIGHT.defense.ow_neg_cache) == nil,
      "budget-deferred overwatch must NOT poison ow_neg_cache")
    assert(tp_ow_calls == 0, "overwatch must never invoke tree_peek")

    -- Case c2: budget available, prefer_indoor==nil, scan_ladders finds nothing -> scan_buildings DOES run
    cur_fr = 705
    fake_clock = 104.000
    FIGHT.upd_frame, FIGHT.search_frame, FIGHT.search_count, FIGHT.frame_start = cur_fr, cur_fr - 1, 0, fake_clock
    g_ow.ow_next[npc:id()] = 0
    FIGHT.defense.overwatch(g_ow, npc, home.position, F.vec(x, 35), nil, F.time(), home, 80, true, nil)
    assert(iseed_calls >= 1, "scan_buildings must run when budget is available and ladders found nothing")
    assert(tp_ow_calls == 0, "overwatch scan_buildings must pass no_tree=true (tree_peek calls=" .. tp_ow_calls .. ")")

    -- Case c3: prefer_indoor==nil, scan_ladders finds high-scoring elevated post (best_score >= 24) -> scan_buildings skipped even with budget available!
    F.heights(function(px, pz)
      if px >= x + 3 and px <= x + 11 and pz >= -4 and pz <= 6 then return 4.5 end
      return 0
    end)
    -- Low parapet on elevated platform at z=5 so platform edge rates as "window" (sc = 14 + 4 + 10 + ... >= 24!)
    F.walls({
      { x + 3, 5.2, x + 11, 5.2, 5.7, 4.5 },
    })
    local ltop_vid = level.vertex_id(F.vec(x + 7, 4.0))
    local lfoot_vid = level.vertex_id(F.vec(x + 2, 0))
    FIGHT.nav.ladder_ends = function()
      return { { key = lfoot_vid, vid = lfoot_vid, pos = F.vec(x + 2, 0), other_y = 4.5 } }
    end
    local orig_lhead = FIGHT.nav.ladder_head
    FIGHT.nav.ladder_head = function(k) if k == lfoot_vid then return ltop_vid end; return orig_lhead(k) end
    cur_fr = 706
    fake_clock = 105.000
    FIGHT.upd_frame, FIGHT.search_frame, FIGHT.search_count, FIGHT.frame_start = cur_fr, cur_fr - 1, 0, fake_clock
    g_ow.ow_next[npc:id()] = 0
    g_ow.ow_posts[npc:id()] = nil
    FIGHT.defense.ow_neg_cache = {}
    iseed_calls = 0
    FIGHT.geo = nil
    local ow_best = FIGHT.defense.overwatch(g_ow, npc, home.position, F.vec(x, 38), nil, F.time(), home, 85, true, nil)
    FIGHT.nav.ladder_head = orig_lhead
    assert(ow_best ~= nil, "scan_ladders must find elevated window post")
    assert(iseed_calls == 0,
      "scan_buildings must be skipped when scan_ladders already achieved best_score >= 24 (got iseed_calls=" .. iseed_calls .. ")")

    -- (d) defense.post: skips extra nested find_position probes once `best` is found and frame_budget_left()==false
    F.heights(nil)
    -- Low wall along z = 12 (height 1.15m -> crouch-covered window against enemy at z=35!)
    -- Plus open ground on outer rings that would otherwise launch nested find_position probes
    F.walls({
      { x - 18, 12.6, x + 18, 12.6, 1.15 },
    })
    FIGHT.defense.indoor_seeds = function() return { level.vertex_id(F.vec(x, 4)), level.vertex_id(F.vec(x + 4, 4)) } end
    FIGHT.defense.neg_cache = {}

    -- Count ray casts during defense.post with budget left vs budget exhausted
    local orig_sl = FIGHT.sight_line
    local rays_budget_ok, rays_budget_out = 0, 0
    FIGHT.sight_line = function(...) rays_budget_ok = rays_budget_ok + 1; return orig_sl(...) end
    cur_fr = 707
    fake_clock = 106.000
    FIGHT.upd_frame = cur_fr
    FIGHT.frame_start = 106.000
    FIGHT.geo = nil
    local post1 = FIGHT.defense.post(npc, home.position, F.vec(x, 35), 0, nil, F.time(), home, 60, false)
    assert(post1 ~= nil, "defense.post must find window post when budget left")

    FIGHT.sight_line = function(...) rays_budget_out = rays_budget_out + 1; return orig_sl(...) end
    fake_clock = 106.020 -- budget exhausted!
    FIGHT.geo = nil
    local post2 = FIGHT.defense.post(npc, home.position, F.vec(x, 35), 0, nil, F.time(), home, 60, false)
    FIGHT.sight_line = orig_sl
    assert(post2 ~= nil, "defense.post must still return found best when budget is exhausted")
    assert(rays_budget_out < rays_budget_ok,
      string.format("defense.post with budget exhausted must skip extra nested find_position probes (%d < %d rays)",
        rays_budget_out, rays_budget_ok))
  end)

  os.clock = orig_clock
  _G.device = orig_dev
  SC.tree_peek = orig_tp
  FIGHT.defense.indoor_seeds = orig_iseeds
  FIGHT.nav.ladder_ends = orig_lends
  FIGHT.frame_start = nil
  assert(ok, err)
end)

-- =============================================================================
-- Part B1: move_mgr.script finalize clears owned sm.callback & combat_active guards callbacks
-- =============================================================================
case("R37_B1_move_mgr_finalize_and_combat_active_callback_guards", function()
  local set_state_calls = {}
  local signal_calls = {}
  local move_cb_calls = 0
  local combat_on = false
  local now = 5000

  local mm_env = {
    _VERSION = _VERSION,
    assert = assert, error = error, ipairs = ipairs, pairs = pairs, next = next,
    tonumber = tonumber, tostring = tostring, type = type, pcall = pcall,
    string = string, table = table, math = math,
    time_global = function() return now end,
    printf = function() end,
    callstack = function() end,
    game_object = { level_path = 1, patrol_path = 2 },
    move = { line = 1 },
    patrol = { next = 1, nearest = 2, continue = 3 },
    callback = { patrol_path_in_point = 1 },
    db = { storage = {} },
    state_mgr = {
      set_state = function(obj, st_name, cb)
        set_state_calls[#set_state_calls + 1] = { obj = obj, state = st_name, cb = cb }
      end,
    },
    utils = {
      stalker_at_waypoint = function() return true end,
      to_str = tostring,
    },
    gw_squad_combat = {
      combat_active = function() return combat_on end,
    },
  }
  mm_env._G = mm_env
  mm_env.this = mm_env
  mm_env.class = make_class_fn(mm_env)

  local chunk = assert(loadfile("gamedata/scripts/move_mgr.script"))
  setfenv(chunk, mm_env)
  chunk()

  local npc = {
    _id = 42,
    id = function(self) return self._id end,
    name = function() return "sim_default_monolith_42" end,
    set_path_type = function() end,
  }
  local sm = { callback = nil }
  mm_env.db.storage[42] = {
    active_scheme = "walker",
    walker = { signals = {} },
    state_mgr = sm,
  }

  local mm = mm_env.move_mgr(npc)
  mm.cur_state_standing = "guard"
  mm.cur_state_moving = "patrol"
  mm.last_index = 0
  mm.last_look_index = 0
  mm.path_walk = "test_walk"
  mm.path_look = "test_look"
  mm.path_walk_info = { [0] = {} }
  mm.path_look_info = { [0] = { sigtm = "tm_sig", sig = "look_sig" } }
  mm.patrol_walk = { terminal = function() return false end }
  mm.patrol_look = { point = function() return { x = 0, y = 0, z = 0 } end }
  mm.retval_after_rotation = 1
  mm.move_cb_info = {
    obj = {},
    func = function() move_cb_calls = move_cb_calls + 1; return true end,
  }

  -- (a) finalize() clears sm.callback when owned by self
  sm.callback = { obj = mm, func = mm.time_callback, turn_end_func = mm.turn_end_callback }
  mm:finalize(npc)
  assert(sm.callback == nil, "move_mgr:finalize must clear sm.callback when sm.callback.obj == self")

  -- finalize() does NOT clear sm.callback owned by another object
  local other_cb = { obj = { other = true }, func = function() end }
  sm.callback = other_cb
  mm:finalize(npc)
  assert(sm.callback == other_cb, "move_mgr:finalize must not clobber another owner's sm.callback")

  -- finalize() is mock-safe when storage/state_mgr missing
  mm_env.db.storage[42] = nil
  mm:finalize(npc)
  mm_env.db.storage[42] = { active_scheme = "walker", walker = { signals = {} }, state_mgr = sm }

  -- (b) time_callback() bails completely when combat_active == true
  combat_on = true
  set_state_calls = {}
  mm:time_callback()
  assert(#set_state_calls == 0, "time_callback must NOT call state_mgr.set_state during active squad combat")
  assert(mm_env.db.storage[42].walker.signals["tm_sig"] == nil,
    "time_callback must NOT emit scheme signals during active squad combat")

  -- (c) turn_end_callback() bails completely when combat_active == true
  move_cb_calls = 0
  mm:turn_end_callback()
  assert(#set_state_calls == 0 and move_cb_calls == 0,
    "turn_end_callback must NOT call state_mgr.set_state or move_cb_info during active squad combat")
  assert(mm_env.db.storage[42].walker.signals["look_sig"] == nil,
    "turn_end_callback must NOT emit scheme signals during active squad combat")

  -- (d) When combat_active == false, both callbacks execute normally
  combat_on = false
  mm:time_callback()
  assert(#set_state_calls == 1 and set_state_calls[1].state == "patrol",
    "time_callback must resume normal movement when combat_active == false")
  assert(mm_env.db.storage[42].walker.signals["tm_sig"] == true,
    "time_callback must emit sigtm normally when combat_active == false")

  set_state_calls = {}
  mm:turn_end_callback()
  assert(#set_state_calls == 1 and set_state_calls[1].state == "guard" and move_cb_calls == 1,
    "turn_end_callback must execute normally when combat_active == false")
  assert(mm_env.db.storage[42].walker.signals["look_sig"] == true,
    "turn_end_callback must emit look_sig normally when combat_active == false")

  -- (e) Mock-safe when gw_squad_combat is absent
  mm_env.gw_squad_combat = nil
  set_state_calls = {}
  mm:time_callback()
  assert(#set_state_calls == 1, "time_callback must remain mock-safe when gw_squad_combat is nil")
end)

-- =============================================================================
-- Part B2: xr_camper.script add_to_binder adds gw_squad_combat.evaid == false precondition
-- =============================================================================
case("R37_B2_xr_camper_add_to_binder_squad_combat_precondition", function()
  local function run_camper_bind(with_sc)
    local actions_by_id = {}
    local function make_action_stub()
      return {
        preconds = {},
        effects = {},
        add_precondition = function(self, wp) self.preconds[#self.preconds + 1] = wp end,
        add_effect = function(self, wp) self.effects[#self.effects + 1] = wp end,
      }
    end
    local mgr = {
      add_evaluator = function() end,
      add_action = function(_, id, act) actions_by_id[id] = act end,
      action = function(_, id)
        if not actions_by_id[id] then actions_by_id[id] = make_action_stub() end
        return actions_by_id[id]
      end,
    }
    local cam_env = {
      _VERSION = _VERSION,
      assert = assert, error = error, ipairs = ipairs, pairs = pairs, next = next,
      tonumber = tonumber, tostring = tostring, type = type, pcall = pcall,
      string = string, table = table, math = math,
      property_evaluator = {},
      action_base = {
        __init = function() end,
        add_precondition = function(self, wp)
          self.preconds = self.preconds or {}
          self.preconds[#self.preconds + 1] = wp
        end,
        add_effect = function(self, wp)
          self.effects = self.effects or {}
          self.effects[#self.effects + 1] = wp
        end,
      },
      super = function() end,
      world_property = function(id, val) return { id = id, val = val } end,
      stalker_ids = { property_alive = 1, property_danger = 2, property_anomaly = 3, property_enemy = 4, action_gather_items = 50, action_combat_planner = 51 },
      xr_evaluators_id = { stohe_camper_base = 100, sidor_wounded_base = 200, stohe_meet_base = 300, abuse_base = 400, state_mgr = 500 },
      xr_actions_id = { stohe_camper_base = 600, alife = 700, corpse_exist = 800, wounded_exist = 900 },
      xr_gather_items = {},
      xr_danger = {},
      xr_logic = { subscribe_action_for_events = function() end },
      db = { storage = { [1] = { move_mgr = {} } } },
      schemes = with_sc and { squad_combat = "gw_squad_combat" } or {},
      gw_squad_combat = with_sc and { evaid = 188130 } or nil,
    }
    cam_env._G = cam_env
    cam_env.this = cam_env
    cam_env.class = make_class_fn(cam_env)

    local chunk = assert(loadfile("gamedata/scripts/xr_camper.script"))
    setfenv(chunk, cam_env)
    chunk()

    local npc = {
      id = function() return 1 end,
      motivation_action_manager = function() return mgr end,
    }
    cam_env.add_to_binder(npc, nil, "camper", "camper@test", {})
    return actions_by_id[601]
  end

  local act_with = run_camper_bind(true)
  assert(act_with and act_with.preconds, "action_patrol must be registered")
  local found_sc = false
  for _, wp in ipairs(act_with.preconds) do
    if wp.id == 188130 and wp.val == false then found_sc = true end
  end
  assert(found_sc, "xr_camper action_patrol must require world_property(gw_squad_combat.evaid, false)")

  local act_without = run_camper_bind(false)
  assert(act_without and act_without.preconds, "xr_camper add_to_binder must stay mock-safe without gw_squad_combat")
  for _, wp in ipairs(act_without.preconds) do
    assert(wp.id ~= 188130, "must not add squad_combat precondition when scheme absent")
  end
end)

-- =============================================================================
-- Part B3: action_squad_combat:initialize clears sm.callback & role=hold repeat-stall parks
-- =============================================================================
case("R37_B3_init_clears_callback_and_hold_repeat_stall_parks", function()
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil)
  local x = 600
  local sq, men = F.squad("r37_b3", x, 0, 1, 1)
  local npc = men[1]
  local _, foes = F.enemies(x, 30, 1)
  local foe = foes[1]

  local st = db.storage[npc:id()].squad_combat
  if not st then st = {}; db.storage[npc:id()].squad_combat = st end
  local act = M.action_squad_combat(npc, "squad_combat", st)
  act.object = npc
  local sm = db.storage[npc:id()].state_mgr
  if not sm then
    sm = {
      set_state = function() end,
      animation = { set_state = function() end, set_control = function() end },
      animstate = { set_state = function() end, set_control = function() end },
    }
    db.storage[npc:id()].state_mgr = sm
  end

  -- (a) initialize() clears stale move_mgr sm.callback (both normal & from_rx)
  sm.callback = { obj = { fake_mm = true }, func = function() end, turn_end_func = function() end }
  st.rx_at = nil
  act:initialize()
  assert(sm.callback == nil, "action_squad_combat:initialize must clear stale sm.callback")

  sm.callback = { obj = { fake_mm = true }, func = function() end }
  st.rx_at = F.time() - 500 -- from_rx == true
  act:initialize()
  assert(sm.callback == nil, "action_squad_combat:initialize must clear stale sm.callback even on from_rx")

  -- (b) role == "hold" repeat-stall on same lvid within 12s parks cleanly at lvid for 6000ms
  local v0 = npc:level_vertex_id()
  local v1 = level.vertex_id(F.vec(x + 8, 6))
  local v2 = level.vertex_id(F.vec(x - 8, 6))
  assert(v1 ~= v0 and v2 ~= v0)

  local tg0 = F.time()
  fighter_squad[npc:id()] = sq.id
  groups[sq.id] = { seen = { [foe:id()] = tg0 }, combat_at = tg0 }
  local r = {
    role = "hold",
    anchor = v1,
    expire = tg0 + 30000,
    leash_center = F.vec(x, 0),
    leash_sqr = 45 ^ 2,
  }
  roles[npc:id()] = r
  npc.enemy = foe
  npc.can_see = false
  npc.mem_at = tg0
  npc.mem_pos = F.vec(x, 30)
  npc.ammo[1] = 30

  st.anchor = v1
  st.anchor_role = "hold"
  st.vid = v1
  st.at_cover = nil
  st.bad = {}
  st.cover_regular_until = tg0 + 60000
  st.hold_stall_lvid, st.hold_stall_at, st.hold_stall_pos = nil, nil, nil

  local orig_progress = FIGHT.nav.progress
  local orig_pick = act.pick
  local pick_calls = 0
  FIGHT.nav.progress = function() return false end
  act.pick = function(self, n, role_t, ep, tg, base)
    pick_calls = pick_calls + 1
    st.vid = v2
    st.kind = "open"
  end

  -- Stall #1 at tg0: does NOT park yet; records hold_stall_lvid and calls pick()
  act:execute()
  assert(pick_calls == 1, "first hold stall must call self:pick (calls=" .. pick_calls .. ")")
  assert(st.hold_stall_lvid == v0 and st.hold_stall_at == tg0,
    "first hold stall must record st.hold_stall_lvid and st.hold_stall_at")
  assert(r.hold_park_until == nil, "first hold stall must not park yet")
  assert(st.vid == v2 and not st.at_cover, "first hold stall picks alternate vid and continues moving")

  -- Stall #2 on SAME lvid=v0 at tg0 + 3500ms (<= 12000ms): MUST park cleanly at v0 for 6000ms!
  F.advance(3500)
  local tg2 = F.time()
  groups[sq.id].seen[foe:id()] = tg2
  act:execute()
  assert(pick_calls == 1, "repeat hold stall on same lvid must NOT loop self:pick again")
  assert(st.vid == v0 and st.at_cover == true,
    string.format("repeat hold stall must park at lvid=%s with at_cover=true (got vid=%s at_cover=%s)",
      tostring(v0), tostring(st.vid), tostring(st.at_cover)))
  assert(r.hold_park_until == tg2 + 6000,
    "repeat hold stall must set r.hold_park_until = tg + 6000")
  assert(st.hold_stall_lvid == nil, "hold_stall_lvid must reset once parked")

  -- While parked (tg < r.hold_park_until), shifting r.anchor must NOT unpark NPC via keep_stationary_spot,
  -- and blind_stall / stay_until / improve_cover must NOT pull NPC off v0!
  F.advance(2000)
  local tg3 = F.time()
  r.anchor = v2
  FIGHT.keep_stationary_spot(npc, st, r, foe, foe:position(), tg3, false, true, 50, false, nil, false, true)
  assert(st.vid == v0 and st.at_cover == true,
    "while tg < r.hold_park_until, keep_stationary_spot must keep hold fighter parked at v0")
  st.blind_since = tg3 - 20000
  st.no_sight_since = tg3 - 20000
  st.stay_until = tg3 - 1000
  local orig_rep = act.reposition
  local rep_calls = 0
  act.reposition = function(...) rep_calls = rep_calls + 1; return orig_rep(...) end
  act:execute()
  act.reposition = orig_rep
  assert(rep_calls == 0 and st.vid == v0,
    "while tg < r.hold_park_until, blind_stall / stay_until must NOT trigger reposition off v0")

  -- (c) Clearing st.hold_stall_lvid once lvid changes / NPC moves
  r.hold_park_until = nil
  st.hold_stall_lvid, st.hold_stall_at, st.hold_stall_pos = v0, tg3, F.vec(x, 0)
  npc.pos = F.vec(x + 3, 0) -- lvid changes from v0!
  assert(npc:level_vertex_id() ~= v0)
  st.vid = npc:level_vertex_id()
  st.at_cover = true
  act:execute()
  assert(st.hold_stall_lvid == nil, "moving to a new lvid must clear st.hold_stall_lvid")

  -- (d) Stall > 12s after first stall does NOT count as immediate repeat stall
  npc.pos = F.vec(x, 0)
  assert(npc:level_vertex_id() == v0)
  st.vid = v1
  st.at_cover = nil
  st.bad = {}
  st.hold_stall_lvid = v0
  st.hold_stall_at = F.time() - 13000 -- 13s ago > 12s window
  st.hold_stall_pos = F.vec(x, 0)
  r.hold_park_until = nil
  r.anchor = v1
  st.anchor = v1
  local prev_picks = pick_calls
  act:execute()
  assert(pick_calls == prev_picks + 1 and r.hold_park_until == nil,
    "stall >12s after previous stall must retry pick instead of immediate park")

  FIGHT.nav.progress = orig_progress
  act.pick = orig_pick
end)

-- =============================================================================
-- Part C: wounded_taken rejects wounded/dead claimants + healthy engaged hysteresis
-- =============================================================================
case("R37_C_wounded_taken_rejects_wounded_claimant_and_healthy_hysteresis", function()
  F.reset(); Q.reset(); F.walls({}); F.roofs({}); F.heights(nil)
  local claims = FIGHT.wounded_claims

  local sqFar, menFar = F.squad("r37_far", 0, 62, 2, 1)
  local sqNear, menNear = F.squad("r37_near", 0, 47, 2, 1)
  local _, foes = F.enemies(0, 0, 2)
  local victim, standing = foes[1], foes[2]
  victim.lying = true; victim.health = 0.1; victim.pos = F.vec(0, 0)
  standing.pos = F.vec(0, 40)

  -- (a) CNPP-2 scenario: healthy squad at 62m claims victim; wounded NPC in sqNear at 47m tries to steal
  assert(M.wounded_taken(menFar[1], victim) == false, "healthy sqFar initial claim succeeds")
  assert(claims[victim:id()].squad == sqFar.id)

  local w_claimant = menNear[1]
  w_claimant.lying = true; w_claimant.health = 0.15
  assert(M.wounded_taken(w_claimant, victim) == true,
    "wounded NPC at 47m must NEVER steal wounded claim from healthy squad at 62m")
  assert(claims[victim:id()].squad == sqFar.id,
    "claim ownership must remain with sqFar (no ping-pong!)")

  -- Wounded NPC cannot even open a fresh claim when claims[eid] == nil
  claims[victim:id()] = nil
  assert(M.wounded_taken(w_claimant, victim) == true,
    "wounded NPC must NOT create a new wounded claim")
  assert(claims[victim:id()] == nil, "no claim entry should be created by a wounded claimant")

  -- Dead NPC cannot claim either
  local d_claimant = menNear[2]
  d_claimant.is_alive = false; d_claimant.health = 0
  d_claimant.alive = function() return false end
  assert(M.wounded_taken(d_claimant, victim) == true, "dead NPC must NOT claim wounded enemy")
  assert(claims[victim:id()] == nil)

  -- Non-wounded enemy still returns false (line 1800 fast-path intact)
  assert(M.wounded_taken(w_claimant, standing) == false,
    "wounded_taken on standing healthy enemy must still return false")

  -- (b) Healthy engaged-vs-free anti-re-steal guard (< 4000ms, d > 15m):
  local sqEng, menEng = F.squad("r37_eng", 0, 25, 1, 1) -- d = 25m > 15m
  local sqFree, menFree = F.squad("r37_free", 0, 30, 1, 1) -- d = 30m
  claims[victim:id()] = nil

  -- sqEng claims at t0
  assert(M.wounded_taken(menEng[1], victim) == false)
  assert(claims[victim:id()].squad == sqEng.id)

  -- sqEng is engaged with standing enemy, sqFree is free -> after 2100ms sqFree steals
  groups[sqEng.id] = { seen = { [standing:id()] = F.time() } }
  groups[sqFree.id] = { seen = {} }
  F.advance(2100)
  claims[victim:id()].at[menEng[1]:id()] = F.time()
  assert(M.wounded_taken(menFree[1], victim, true) == false,
    "free sqFree steals from engaged sqEng after >=2000ms")
  assert(claims[victim:id()].squad == sqFree.id)

  -- Now sqFree drifts back to 37m so sqEng (25m) satisfies d + 10 = 35 < 37 = near!
  menFree[1].pos = F.vec(0, 37)
  F.advance(1500) -- 1500ms < 4000ms since sqFree took claim
  claims[victim:id()].at[menFree[1]:id()] = F.time()
  claims[victim:id()].dist[menFree[1]:id()] = 37
  groups[sqEng.id].seen[standing:id()] = F.time()
  assert(M.wounded_taken(menEng[1], victim, true) == true,
    "engaged sqEng at 25m (>15m) must NOT immediately distance-steal back from free sqFree within 4000ms")
  assert(claims[victim:id()].squad == sqFree.id, "sqFree keeps ownership during 4000ms hysteresis")

  -- If sqEng is <= 15m away (right next to victim), immediate distance-steal IS still allowed
  menEng[1].pos = F.vec(0, 12)
  assert(M.wounded_taken(menEng[1], victim, true) == false,
    "squad <=15m away must still be allowed to steal even within 4000ms")
  assert(claims[victim:id()].squad == sqEng.id)

  -- Re-test expiry after >= 4000ms at d = 25m: allowed once >= 4000ms elapsed!
  claims[victim:id()] = {
    squad = sqFree.id,
    since = F.time(),
    last = F.time(),
    at = { [menFree[1]:id()] = F.time() },
    dist = { [menFree[1]:id()] = 37 },
  }
  menEng[1].pos = F.vec(0, 25)
  F.advance(4100)
  claims[victim:id()].at[menFree[1]:id()] = F.time()
  groups[sqEng.id].seen[standing:id()] = F.time()
  assert(M.wounded_taken(menEng[1], victim, true) == false,
    "distance-steal at 25m must be allowed again once >=4000ms hysteresis expires")
  assert(claims[victim:id()].squad == sqEng.id)
end)

-- =============================================================================
-- Static invariants: CRLF, compile, col0, OX+2, and protected ltx
-- =============================================================================
case("R37_static_invariants_crlf_col0_ox2_and_protected_ltx", function()
  local specs = {
    { path = "gamedata/scripts/gw_squad_combat.script", expect_col0 = 181, max_total = 183 },
    { path = "gamedata/scripts/move_mgr.script", expect_col0 = 16, max_total = 197 },
    { path = "gamedata/scripts/xr_camper.script", expect_col0 = 2, max_total = 197 },
  }
  for _, sp in ipairs(specs) do
    local fh = assert(io.open(sp.path, "rb"), "cannot open " .. sp.path)
    local src = fh:read("*a"); fh:close()
    local crlf, bare_lf, bare_cr = 0, 0, 0
    for i = 1, #src do
      local b = src:byte(i)
      if b == 10 then
        if i > 1 and src:byte(i - 1) == 13 then crlf = crlf + 1 else bare_lf = bare_lf + 1 end
      elseif b == 13 then
        if i == #src or src:byte(i + 1) ~= 10 then bare_cr = bare_cr + 1 end
      end
    end
    assert(crlf > 0 and bare_lf == 0 and bare_cr == 0,
      string.format("%s not pure CRLF (crlf=%d bare_lf=%d bare_cr=%d)", sp.path, crlf, bare_lf, bare_cr))
    assert(loadstring(src, "@" .. sp.path), sp.path .. " syntax error")

    local col0 = 0
    for line in (src .. "\n"):gmatch("(.-)\r?\n") do
      if line:match("^local%f[%W]") then col0 = col0 + 1 end
    end
    assert(col0 == sp.expect_col0, string.format("%s col0=%d expected %d", sp.path, col0, sp.expect_col0))

    local lo, hi = 0, 200
    while lo < hi do
      local mid = math.floor((lo + hi + 1) / 2)
      local pad = {}
      for i = 1, mid do pad[i] = "local _p" .. i end
      if loadstring("local function _w(_p0, _p1)\n" .. table.concat(pad, "; ") .. "\n" .. src .. "\nend") then
        lo = mid
      else
        hi = mid - 1
      end
    end
    local total = 200 - lo
    assert(total <= sp.max_total, string.format("%s ox2 total=%d exceeds %d", sp.path, total, sp.max_total))
  end

  local ltx = assert(io.open("gamedata/configs/ai_tweaks/gw_squad_combat.ltx", "rb")):read("*a")
  assert(ltx:find("debug%s*=%s*true", 1, false), "gw_squad_combat.ltx must keep debug = true")
end)

print(string.format("ALL R37 COMBAT PERF & HOLD FIXES PASSED (%d/%d)", passed, passed))

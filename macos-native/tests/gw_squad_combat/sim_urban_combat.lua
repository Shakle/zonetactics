-- Regression simulation suite for dense urban combat tactics and CPU budgets.
-- Usage: SIM_SMART_COVER=1 FIXTURE=macos-native/tests/gw_squad_combat/sim_dynamics.lua luajit sim_urban_combat.lua gamedata/scripts/gw_squad_combat.script gamedata/configs/ai_tweaks/gw_squad_combat.ltx
assert(os.getenv("SIM_SMART_COVER") == "1", "requires SIM_SMART_COVER=1")
local base = arg[0]:match("^(.*/)") or ""
dofile(os.getenv("FIXTURE") or (base .. "sim_dynamics.lua"))

local F = assert(GW_COMBAT_FIXTURE)
local M, Q = F.M, F.Q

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
local groups_tbl = assert(find_upvalue(M.recent_contact, "groups") or find_upvalue(M.evaluator_squad_combat.evaluate, "groups"))
local native_cover = assert(find_upvalue(M.evaluator_squad_combat.evaluate, "native_cover"))
local cover_C = assert(find_upvalue(native_cover.step, "C"))

local function vid_of(p) return level.vertex_id(p) end
local function is_firing(npc) return npc.state ~= nil and npc.state:find("_fire", 1, true) ~= nil end

local passed = 0
local serial = 280000
local function case(name, fn)
  F.reset()
  Q.reset()
  F.walls({})
  F.roofs({})
  F.heights(nil)
  F.native_rays(true)
  serial = serial + 2000
  fn(serial)
  F.walls({})
  F.roofs({})
  F.heights(nil)
  passed = passed + 1
  print("PASS " .. name)
end

-- U1: Urban suppress-and-flank pinch when 1 rifleman sees through an alley/window and >=2 teammates are walled
case("U1_urban_suppress_and_flank_pinch", function(x)
  F.walls({{x - 16, 12, x + 4.5, 12, 3.0}})
  local sq, men = F.squad("urb_pinch", x, 0, 4, 0)
  men[1].pos = F.vec(x - 8, 0)
  men[2].pos = F.vec(x - 4, 0)
  men[3].pos = F.vec(x, 0)
  men[4].pos = F.vec(x + 8, 0) -- clear view past wall right edge at x+4.5
  local _, foes = F.enemies(x, 22, 2)
  foes[1].pos = F.vec(x + 2, 22)
  foes[2].pos = F.vec(x + 3, 23)
  F.engage(men, foes)

  local info = {
    targets = {foes[1], foes[1], foes[1], foes[1]},
    ene_pos = {foes[1].pos, foes[1].pos, foes[1].pos, foes[1].pos},
    dist = {
      men[1].pos:distance_to(foes[1].pos),
      men[2].pos:distance_to(foes[1].pos),
      men[3].pos:distance_to(foes[1].pos),
      men[4].pos:distance_to(foes[1].pos),
    },
  }
  local pr = FIGHT.pinch(groups_tbl[sq.id] or {seen = {}}, men, info, F.time(), {decision = Q.begin_decision(F.time())})
  assert(pr and pr.flank_goal, "4-man squad with 1 seeing suppressor and 3 blind walled mates must activate urban pinch")
  assert(pr.pin_set[men[4]:id()] == true, "seeing rifleman must be assigned to pin_set to suppress")
  local flankers = 0
  for i = 1, 3 do
    if not pr.pin_set[men[i]:id()] then flankers = flankers + 1 end
  end
  assert(flankers >= 2, "at least 2 blind walled teammates must flank via pinch (got " .. flankers .. ")")

  -- 2-man all-seeing squad still returns nil (preserves open-fight contract)
  F.reset(); Q.reset(); F.walls({})
  local sq2, men2 = F.squad("urb_pair", x + 500, 0, 2, 0)
  local _, foes2 = F.enemies(x + 500, 20, 1)
  F.engage(men2, foes2)
  local info2 = {targets = {foes2[1], foes2[1]}, ene_pos = {foes2[1].pos, foes2[1].pos}, dist = {20, 20}}
  assert(FIGHT.pinch(groups_tbl[sq2.id] or {seen = {}}, men2, info2, F.time(), {decision = Q.begin_decision(F.time())}) == nil,
    "2-man all-seeing squad must not trigger pinch")
end)

-- U2: Unusable grenades (<14m RGD-5 or <22m F-1) must not block urban pinch
case("U2_pinch_not_blocked_by_unusable_grenade", function(x)
  F.walls({{x - 16, 6, x + 16, 6, 3.0}})
  local sq, men = F.squad("urb_ngren", x, 0, 3, 0)
  local _, foes = F.enemies(x, 12, 1)
  F.engage(men, foes)
  for _, m in ipairs(men) do m.can_see = false end
  local inv = {grenade_rgd5 = true}
  men[1].object = function(_, sec) return inv[sec] and {} or nil end
  Q.note_evidence(foes[1]:id(), F.time())

  local g = {seen = {}}
  local info12 = {targets = {foes[1], foes[1], foes[1]}, ene_pos = {foes[1].pos, foes[1].pos, foes[1].pos}, dist = {12, 12, 12}}
  local pr12 = FIGHT.pinch(g, men, info12, F.time(), {decision = Q.begin_decision(F.time())})
  assert(pr12 and pr12.flank_goal, "12m RGD-5 (below 14m min_d) must NOT block pinch")

  -- Move enemy behind wall at z=16 (wall at z=8): F-1 still unusable (<22m) -> pinch active; RGD-5 usable (16m >= 14m) -> pinch yields
  F.walls({{x - 16, 8, x + 16, 8, 3.0}})
  foes[1].pos = F.vec(x, 16)
  Q.note_evidence(foes[1]:id(), F.time())
  local info16 = {targets = {foes[1], foes[1], foes[1]}, ene_pos = {foes[1].pos, foes[1].pos, foes[1].pos}, dist = {16, 16, 16}}
  inv = {grenade_f1 = true}
  local pr16_f1 = FIGHT.pinch(g, men, info16, F.time(), {decision = Q.begin_decision(F.time())})
  assert(pr16_f1 and pr16_f1.flank_goal, "16m F-1 (below 22m min_d) must NOT block pinch")

  inv = {grenade_rgd5 = true}
  local pr16_rgd = FIGHT.pinch(g, men, info16, F.time(), {decision = Q.begin_decision(F.time())})
  assert(pr16_rgd == nil, "16m ready RGD-5 behind wall must yield pinch so try_grenade can flush")
end)

-- U3: Urban RGD-5 wall-flush at 16m vs F-1 16m block / 26m allow & friendly safety
case("U3_urban_rgd5_wall_flush_vs_f1_safety", function(x)
  F.walls({{x - 16, 8, x + 16, 8, 3.0}})
  local _, men = F.squad("urb_gren", x, 0, 2, 0)
  men[1].pos = F.vec(x, 0)
  men[2].pos = F.vec(x - 18, 0)
  local _, foes = F.enemies(x, 16, 1)
  F.engage(men, foes)
  for _, m in ipairs(men) do m.can_see = false; m.make_object_visible_somewhen = function() end end
  Q.note_evidence(foes[1]:id(), F.time())

  local inv = {grenade_rgd5 = true}
  men[1].object = function(_, sec) return inv[sec] and {} or nil end
  roles_tbl[men[1]:id()] = {role = "cover", anchor = men[1]:level_vertex_id(), expire = F.time() + 6000}
  roles_tbl[men[2]:id()] = {role = "cover", anchor = men[2]:level_vertex_id(), expire = F.time() + 6000}
  local g = {name = "g_u3", next_grenade_at = 0}
  local info = {targets = {foes[1], foes[1]}, ene_pos = {foes[1].pos, foes[1].pos}}
  local ctx = {fighters = 2}

  -- F-1 at 16m is unsafe (<21m/22m)
  inv = {grenade_f1 = true}
  assert(FIGHT.grenade_safe_blast(men[1], foes[1].pos, true) == false, "F-1 at 16m must remain unsafe")
  FIGHT.try_grenade(g, men, info, ctx, F.time())
  assert(roles_tbl[men[1]:id()].grenade_until == nil, "F-1 must not be thrown at 16m")

  -- RGD-5 at 16m behind wall is safe (>=13m wall_blast_r and >=14m min_d) and arms grenade flush!
  inv = {grenade_rgd5 = true}
  assert(FIGHT.grenade_safe_blast(men[1], foes[1].pos, false) == true, "RGD-5 behind wall at 16m must pass blast safety")
  FIGHT.try_grenade(g, men, info, ctx, F.time())
  assert(roles_tbl[men[1]:id()].grenade_until ~= nil and roles_tbl[men[1]:id()].grenade_target == foes[1]:id(),
    "RGD-5 behind wall at 16m must flush hidden urban enemy")

  -- Friendly within 11m (<13m wall_blast_r) blocks RGD-5 throw
  roles_tbl[men[1]:id()].grenade_until = nil
  g.next_grenade_at = 0
  men[2].pos = F.vec(x, 5) -- 11m from enemy at z=16
  assert(FIGHT.grenade_safe_blast(men[1], foes[1].pos, false) == false,
    "friendly within 11m must block even walled RGD-5 throw")
end)

-- U4: Urban dead-end timings & faster 2.5s blind-wall reposition for cover attacker vs hold defender
case("U4_urban_dead_end_fence_and_wall_reposition", function(x)
  assert(FIGHT.route_stall_ms == 5500, "route_stall_ms must be 5500 for urban bounds, got " .. tostring(FIGHT.route_stall_ms))
  assert(FIGHT.ops.walk_stall_ms == 7500, "sector_walk_stall_ms must be 7500, got " .. tostring(FIGHT.ops.walk_stall_ms))
  assert(cover_C.assault_dwell_ms == 6000, "smart_cover_assault_dwell_ms must be 6000, got " .. tostring(cover_C.assault_dwell_ms))

  F.walls({{x - 14, 10, x + 14, 10, 3.0}})
  local _, cmen = F.squad("urb_cov", x, 2, 1, 0)
  local _, foes = F.enemies(x, 22, 1)
  local cn = cmen[1]
  F.engage(cmen, foes)
  cn.can_see = false
  local csc = F.scheme(cn)
  local init_vid = vid_of(F.vec(x, 2))
  roles_tbl[cn:id()] = {role = "cover", anchor = init_vid, target_id = foes[1]:id(), expire = F.time() + 10000}
  csc.st.anchor, csc.st.anchor_role = init_vid, "cover"
  csc.st.vid, csc.st.at_cover, csc.st.kind = init_vid, true, "blind"
  csc.st.stay_until, csc.st.arrived_at = F.time() + 50000, F.time()
  csc.ev:evaluate(); csc.act:execute() -- sets blind_since
  for _ = 1, 13 do
    F.advance(200)
    csc.act:execute()
  end
  assert(csc.st.vid ~= init_vid, "blind cover attacker facing wall must reposition after >2500ms (<4000ms)")

  -- Defender in hold role waits longer (stays on post at 2600ms)
  local _, dmen = F.squad("urb_hold", x + 500, 2, 1, 1)
  local dn = dmen[1]
  F.walls({{x + 500 - 14, 10, x + 500 + 14, 10, 3.0}})
  F.engage(dmen, foes)
  dn.can_see = false
  local dsc = F.scheme(dn)
  local d_vid = vid_of(F.vec(x + 500, 2))
  roles_tbl[dn:id()] = {role = "hold", anchor = d_vid, target_id = foes[1]:id(), expire = F.time() + 10000}
  dsc.st.anchor, dsc.st.anchor_role = d_vid, "hold"
  dsc.st.vid, dsc.st.at_cover, dsc.st.kind = d_vid, true, "blind"
  dsc.st.stay_until, dsc.st.arrived_at = F.time() + 50000, F.time()
  dsc.ev:evaluate(); dsc.act:execute()
  for _ = 1, 13 do
    F.advance(200)
    dsc.act:execute()
  end
  assert(dsc.st.vid == d_vid, "hold defender must not leave post on 2600ms wall blind check")
end)

-- U5: Bar-style multi-wall courtyard dynamic simulation: attackers breach gate & open fire without stalling
case("U5_multi_building_courtyard_bar_layout", function(x)
  local home = F.fresh_id()
  F.smarts[home] = {
    id = home, is_smart = true, owning_faction = "bandit",
    position = F.vec(x, 22), props = {base = 1},
    name = function() return "bar_court_" .. home end,
  }
  F.board.smarts[home] = {squads = {}}
  F.walls({
    {x - 18, 12, x - 2, 12, 3.0}, -- left concrete courtyard wall
    {x + 2, 12, x + 18, 12, 3.0}, -- right concrete courtyard wall (4m gate at x-2..x+2)
    {x - 18, 12, x - 18, 34, 3.0},
    {x + 18, 12, x + 18, 34, 3.0},
    {x - 10, 20, x - 3, 20, 1.1}, -- inner low concrete cover
    {x + 3, 20, x + 10, 20, 1.1},
  })
  local sq, men = F.squad("bar_atk", x, -4, 4, 0)
  sq.current_action, sq.assigned_target_id = 0, home
  local _, foes = F.enemies(x, 25, 2)
  foes[1].pos = F.vec(x - 6, 25)
  foes[2].pos = F.vec(x + 6, 25)
  F.engage(men, foes)

  local fired_ticks, max_z = 0, -4
  for _ = 1, 24 do
    F.tick(men, 250)
    for _, m in ipairs(men) do
      if is_firing(m) then fired_ticks = fired_ticks + 1 end
      if m.pos.z > max_z then max_z = m.pos.z end
    end
  end
  local entered = 0
  for _, m in ipairs(men) do
    if m.pos.z >= 10 then entered = entered + 1 end
  end
  assert(entered >= 2 and max_z >= 11 and fired_ticks >= 10,
    string.format("courtyard assault must advance to gate & engage (entered=%d max_z=%.1f fire_ticks=%d)", entered, max_z, fired_ticks))
end)

-- U6: Urban terrain slope (1.8m) keeps pinch active vs true 2nd storey (4.0m) defers to stairwell route
case("U6_urban_courtyard_slope_vs_second_storey", function(x)
  F.walls({{x - 15, 10, x + 15, 10, 4.5}})
  local sq, men = F.squad("urb_h", x, 0, 3, 0)
  local _, foes = F.enemies(x, 20, 1)
  F.engage(men, foes)
  for _, m in ipairs(men) do m.can_see = false end

  F.heights(function(_, z) return z >= 12 and 1.8 or 0 end)
  foes[1].pos = vector():set(x, 1.8, 20)
  local info_slope = {targets = {foes[1], foes[1], foes[1]}, ene_pos = {foes[1].pos, foes[1].pos, foes[1].pos}, dist = {20, 20, 20}}
  local pr_slope = FIGHT.pinch({seen = {}}, men, info_slope, F.time(), {decision = Q.begin_decision(F.time())})
  assert(pr_slope and pr_slope.flank_goal, "1.8m sloped courtyard (<2.2m, <storey_gap 2.5m) must allow pinch")

  F.heights(function(_, z) return z >= 12 and 4.0 or 0 end)
  foes[1].pos = vector():set(x, 4.0, 20)
  local info_up = {targets = {foes[1], foes[1], foes[1]}, ene_pos = {foes[1].pos, foes[1].pos, foes[1].pos}, dist = {20, 20, 20}}
  assert(FIGHT.pinch({seen = {}}, men, info_up, F.time(), {decision = Q.begin_decision(F.time())}) == nil,
    "4.0m 2nd storey must disable pinch and defer to vertical routing")
end)

-- U7: OnlineStalkers fastpath + per-render-frame budget & stagger on update_squad and improve_cover
case("U7_frame_budget_stagger_and_online_stalkers_fastpath", function(x)
  -- Populate db.storage with 250 non-stalker dummy entries while OnlineStalkers holds real stalkers
  local _, fmen = F.squad("fast_path", x, 0, 2, 0)
  local _, ffoes = F.enemies(x, 30, 1)
  for i = 1, 250 do
    F.db.storage[900000 + i] = {object = {id = function() return 900000 + i end, alive = function() return false end}}
  end
  local seen_ids = {}
  FIGHT.each_stalker(function(id, o)
    seen_ids[id] = true
    assert(id < 900000, "OnlineStalkers fastpath must skip offline non-stalker storage noise")
  end)
  assert(seen_ids[fmen[1]:id()] and seen_ids[fmen[2]:id()], "OnlineStalkers fastpath must visit real squad stalkers")

  -- Frame stagger & 2/frame cap on periodic update_squad
  local cur_frame = 100
  local orig_device = _G.device
  local ok_dev, err_dev = pcall(function()
    _G.device = function() return {frame = cur_frame} end
    FIGHT.upd_frame, FIGHT.upd_count, FIGHT.cov_frame, FIGHT.cov_count = nil, nil, nil, nil
    local sqs, mens = {}, {}
    for s = 1, 5 do
      local sq, sm = F.squad("bud_" .. s, x + s * 200, 0, 1, 0)
      local _, sf = F.enemies(x + s * 200, 35, 1)
      F.engage(sm, sf)
      sqs[s], mens[s] = sq, sm[1]
    end
    -- Initial contact respects 2-squads/frame cap and staggers across 3 frames (2 + 2 + 1)
    local init_frames = {100, 101, 102}
    local expected_init = {2, 4, 5}
    for fi, fnum in ipairs(init_frames) do
      cur_frame = fnum
      for s = 1, 5 do F.callbacks.npc_on_update(mens[s], F.db.storage[mens[s]:id()]) end
      local done_cnt = 0
      for s = 1, 5 do
        local gn = groups_tbl[sqs[s].id]
        if gn and gn.next_update > F.time() then done_cnt = done_cnt + 1 end
      end
      assert(done_cnt == expected_init[fi],
        "initial contact frame " .. fnum .. " must cap at 2/frame (got " .. done_cnt .. ", want " .. expected_init[fi] .. ")")
    end
    local uniq_next = {}
    for s = 1, 5 do
      local gn = groups_tbl[sqs[s].id]
      assert(gn and gn.next_update > F.time(), "all 5 squads complete initial update within 3 frames")
      uniq_next[gn.next_update] = true
    end
    local n_uniq = 0; for _ in pairs(uniq_next) do n_uniq = n_uniq + 1 end
    assert(n_uniq >= 3, "stagger must spread next_update across distinct offsets (got " .. n_uniq .. ")")

    -- Advance past max stagger; keep cur_frame fixed -> periodic updates cap at 2/frame (or 1/frame if heavy search ran)
    F.advance(2000)
    local old_next = {}
    for s = 1, 5 do old_next[s] = groups_tbl[sqs[s].id].next_update end
    local prev_done = 0
    for fnum = 103, 107 do
      cur_frame = fnum
      for s = 1, 5 do F.callbacks.npc_on_update(mens[s], F.db.storage[mens[s]:id()]) end
      local done = 0
      for s = 1, 5 do
        if groups_tbl[sqs[s].id].next_update > old_next[s] then done = done + 1 end
      end
      local delta = done - prev_done
      local heavy = FIGHT.search_frame == fnum and (FIGHT.search_count or 0) >= 1
      local cap = heavy and 1 or 2
      if prev_done < 5 then
        assert(delta >= 1 and delta <= cap,
          "periodic frame " .. fnum .. " must cap at " .. cap .. "/frame (got delta=" .. delta .. ", heavy=" .. tostring(heavy) .. ")")
      end
      prev_done = done
      if done == 5 then break end
    end
    assert(prev_done == 5, "all 5 squads complete periodic update within frame budget (got " .. prev_done .. ")")
  end)
  _G.device = orig_device
  for i = 1, 250 do F.db.storage[900000 + i] = nil end
  assert(ok_dev, err_dev)
end)

-- U8: OpenXRay +2 local wrapper compile check across all 3 scripts
for _, spath in ipairs({
  "gamedata/scripts/gw_squad_tactics.script",
  "gamedata/scripts/gw_squad_combat.script",
  "gamedata/scripts/gw_smart_cover.script",
}) do
  local fh = assert(io.open(spath, "rb"), "cannot open " .. spath)
  local src = fh:read("*all")
  fh:close()
  local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
  assert(fn, "U8 " .. spath .. " must compile under OpenXRay +2 local limit: " .. tostring(cerr))
end
passed = passed + 1
print("PASS U8_openxray_compile_limit_all_three_scripts")

print(string.format("ALL URBAN COMBAT CHECKS PASSED (%d cases)", passed))

-- SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/sim_actor_far_answer.lua gamedata/scripts/gw_squad_combat.script gamedata/configs/ai_tweaks/gw_squad_combat.ltx
-- Игрок обстреливает с 85-200 м, где NPC его не видят: винтовка отвечает короткими очередями рядом с последним
-- известным местом и приседает между ними, остальные прячутся. Так же и против снайпера-NPC. Ближе и без стрельбы
-- всё как раньше.
assert(os.getenv("SIM_SMART_COVER") == "1")
dofile((arg[0]:match("^(.*/)") or "") .. "sim_dynamics.lua")
local F = assert(GW_COMBAT_FIXTURE)
local M, cb = F.M, F.callbacks
local FIRE = {threat_fire = true, hide_fire = true, threat_sniper_fire = true, hide_sniper_fire = true}
local x, passed = 250000, 0
local men, actor, foe

local function hit(npc, who) cb.npc_on_hit_callback(npc, 0.05, nil, who or actor, 3) end
local function at(d)
  actor.pos = F.vec(x, d)
  for _, n in ipairs(men) do n.enemy, n.mem_at, n.mem_pos = actor, F.time(), F.vec(x, d) end
end
-- пост на ms миллисекунд: опрос раз в 100 мс, попадания раз в 1,5 с
local function post(npc, ms, shooting, who)
  local r = {fire = 0, hide = 0, none = 0, aims = {}, bursts = 0}
  local last
  for t = 0, ms, 100 do
    F.advance(100)
    if shooting and t % 1500 == 0 then hit(npc, who) end
    npc.mem_at = shooting and F.time() or npc.mem_at
    local state, aim, fires = M.far_post_answer(npc, who or actor, F.time())
    if fires then
      assert(FIRE[state], state)
      r.fire = r.fire + 1; r.aims[#r.aims + 1] = aim
      if last ~= "fire" then r.bursts = r.bursts + 1 end
      last = "fire"
    elseif state then assert(state == "hide_na", state); r.hide = r.hide + 1; last = "hide"
    else r.none = r.none + 1; last = nil end
  end
  return r
end
local function case(label, test)
  F.reset(); F.Q.reset(); F.routes(nil); F.walls({}); F.native_rays(true)
  x = x + 1000
  local home = F.fresh_id()
  F.smarts[home] = {id = home, is_smart = true, owning_faction = "csky", position = F.vec(x, 0),
    name = function() return "home" end}
  local squad, list = F.squad("guards", x, 0, 2, 1, home)
  squad.assigned_target_id = home
  men = list
  local _, foes = F.enemies(x, 120, 1); foe = foes[1]
  actor = setmetatable({_id = 0, is_stalker = true, side = foe.side, pos = F.vec(x, 120), wpn = foe.wpn, ammo = foe.ammo, health = 1}, F.N)
  db.actor = actor; F.db.storage[0] = {object = actor}
  for _, n in ipairs(men) do n.can_see = false end
  test()
  F.db.storage[0] = nil
  print("PASS " .. label); passed = passed + 1
end

case("a rifle on a post answers from 90, 130 and 190 m in bursts with pauses", function()
  for _, d in ipairs({90, 130, 190}) do
    at(d); local r = post(men[1], 20000, true)
    assert(r.fire > 40 and r.hide > 40 and r.bursts >= 3, ("%d m: fire %d hide %d bursts %d"):format(d, r.fire, r.hide, r.bursts))
    for _, a in ipairs(r.aims) do
      local off = math.sqrt((a.x - x) ^ 2 + (a.z - d) ^ 2)
      assert(off >= 1.1 and off <= 2.9, "the burst lands beside the last known place: " .. off)
    end
  end
end)
case("the answer is not instant", function()
  at(120); hit(men[1]); F.advance(100)
  local _, _, fires = M.far_post_answer(men[1], actor, F.time()); assert(not fires)
end)
case("a silent actor, a visible actor and an actor nearer than 85 m or beyond 200 m keep the old logic", function()
  at(120); assert(post(men[1], 5000, false).none == 51)
  for _, d in ipairs({60, 84, 201}) do at(d); assert(post(men[1], 5000, true).none == 51, d .. " m") end
  at(95); men[1].can_see = nil; assert(men[1]:see(actor)); assert(post(men[1], 5000, true).none == 51)
end)
-- стрелок-NPC: с оптикой он видит дальше, чем видят его
local function sniper(d, sees)
  actor.pos = F.vec(x + 300, 0); foe.pos = F.vec(x, d)
  if sees then foe.can_see = nil else foe.can_see = false end
  for _, n in ipairs(men) do n.enemy, n.mem_at, n.mem_pos = foe, F.time(), F.vec(x, d) end
end
case("an NPC sniper out of sight gets the same answer, and it ends with his attack", function()
  for _, d in ipairs({90, 130, 190}) do
    sniper(d, true); local r = post(men[1], 20000, true, foe)
    assert(r.fire > 40 and r.hide > 40 and r.bursts >= 3, ("%d m: fire %d hide %d"):format(d, r.fire, r.hide))
  end
  F.advance(12500); assert(M.far_post_answer(men[1], foe, F.time()) == nil)
  for _, d in ipairs({60, 84}) do sniper(d, true); assert(post(men[1], 5000, true, foe).none == 51, d .. " m") end
  sniper(120, true); foe.lying = true; assert(post(men[1], 5000, true, foe).none == 51, "a wounded shooter")
  foe.lying = nil
end)
case("two posts that see nobody do not keep each other firing", function()
  sniper(120, false)
  foe.enemy, foe.mem_at, foe.mem_pos = men[1], F.time(), F.vec(men[1].pos.x, men[1].pos.z)
  hit(foe, men[1])
  local answered
  for _ = 1, 60 do
    F.advance(100); local _, _, fires = M.far_post_answer(foe, men[1], F.time()); answered = answered or fires
  end
  assert(answered, "the first one answers")
  assert(post(men[1], 8000, true, foe).none == 81, "a blind answer is not an attack")
end)
case("the fire ends with the attack", function()
  at(120); post(men[1], 6000, true)
  F.advance(12500); assert(M.far_post_answer(men[1], actor, F.time()) == nil)
end)
case("short weapons and an empty magazine only duck", function()
  for _, w in ipairs({"wpn_mp5", "wpn_pm", "wpn_toz34"}) do
    men[1].weapon_name = w; at(120)
    local r = post(men[1], 12000, true); assert(r.fire == 0 and r.hide > 100, w)
  end
  men[1].weapon_name = nil; men[1].ammo[1] = 0
  local r = post(men[1], 8000, true); assert(r.fire == 0 and r.hide > 70)
end)
case("no fire through a solid wall or through a friend", function()
  at(120); F.walls({{x - 20, 5, x + 20, 5, 4}})
  local r = post(men[1], 12000, true); assert(r.fire == 0 and r.hide > 100)
  F.walls({}); men[1].pos = F.vec(x, 0); men[2].pos = F.vec(x, 12)
  for _, off in ipairs({-3, 0, 3}) do men[2].pos = F.vec(x + off / 10, 12); F.advance(1000)
    r = post(men[1], 6000, true); assert(r.fire == 0, "a friend on the line") end
end)
case("squad fighters answer the same way and stay inside their point", function()
  at(120); F.engage(men, {actor})
  local fire, quiet = 0, 0
  for i = 1, 160 do
    if i % 6 == 1 then hit(men[1]); for _, n in ipairs(men) do n.enemy, n.mem_at, n.mem_pos = actor, F.time(), F.vec(x, 120) end end
    F.tick(men, 250)
    for _, n in ipairs(men) do
      assert(n.pos:distance_to(F.vec(x, 0)) < 33, "left the point")
      if FIRE[n.state] then fire = fire + 1; assert(F.db.storage[n:id()].state_mgr.gw_fire_target_id == 0) else quiet = quiet + 1 end
    end
  end
  assert(fire > 20 and quiet > 20, fire .. " / " .. quiet)
end)
-- отряд под обстрелом ms миллисекунд
local function siege(ms, check)
  for i = 1, ms / 250 do
    for k, n in ipairs(men) do
      n.enemy, n.mem_at, n.mem_pos = actor, F.time(), F.vec(x, 120)
      if (i + k * 3) % 6 == 0 then hit(n) end
    end
    F.tick(men, 250)
    for _, n in ipairs(men) do
      assert(n.pos:distance_to(F.vec(x, 0)) < 33, "left the point")
      if check then check(n, i) end
    end
  end
end
local function covered(n)
  return level.ray_pick_cover(vector():set(n.pos.x, 0.9, n.pos.z), vector():set((actor.pos.x - n.pos.x) / 120, 0, (actor.pos.z - n.pos.z) / 120):normalize(), 60) >= 0
end
case("a defender with a short weapon leaves the line of fire and stays out of it", function()
  at(120); F.walls({{x - 10, 3, x - 5, 3, 1.2}, {x + 5, 3, x + 10, 3, 1.2}}); F.engage(men, {actor})
  for _, n in ipairs(men) do n.weapon_name = "wpn_mp5"; assert(not covered(n)) end
  siege(15000)
  for _, n in ipairs(men) do assert(covered(n), "still in the open: " .. n.pos.z) end
  siege(20000, function(n) assert(covered(n) and not FIRE[n.state], "left the cover: " .. tostring(n.state)) end)
end)
case("a rifle behind a low wall fires over it and ducks", function()
  at(120); F.walls({{x - 10, 3, x - 5, 3, 1.2}, {x + 5, 3, x + 10, 3, 1.2}}); F.engage(men, {actor})
  siege(15000)
  local fire, duck = 0, 0
  siege(20000, function(n)
    assert(covered(n), "left the cover")
    if FIRE[n.state] then fire = fire + 1; assert(n.state == "threat_fire", n.state) else duck = duck + 1 end
  end)
  assert(fire > 20 and duck > 20, fire .. " / " .. duck)
end)
case("after the attack the defenders return to their usual duty", function()
  at(120); F.engage(men, {actor}); siege(6000)
  F.advance(12500)
  for _, n in ipairs(men) do n.enemy = nil end
  for _ = 1, 40 do F.tick(men, 250); for _, n in ipairs(men) do assert(not FIRE[n.state], n.state) end end
end)
case("an enemy squad in sight comes first even while the actor keeps shooting from afar", function()
  at(120); F.engage(men, {actor}); siege(6000)
  foe.pos = F.vec(x, 45)
  for _, n in ipairs(men) do n.see = function(_, e) return e == nil or e:id() ~= 0 end end
  local at_foe, at_actor = 0, 0
  for i = 1, 80 do
    if i % 6 == 0 then hit(men[1]); hit(men[2]) end
    for _, n in ipairs(men) do n.enemy, n.mem_at, n.mem_pos = foe, F.time(), F.vec(x, 45) end
    F.tick(men, 250)
    if i > 16 then
      for _, n in ipairs(men) do
        if FIRE[n.state] then
          if F.db.storage[n:id()].state_mgr.gw_fire_target_id == 0 then at_actor = at_actor + 1 else at_foe = at_foe + 1 end
        end
      end
    end
  end
  for _, n in ipairs(men) do n.see = nil end
  assert(at_foe > 40 and at_actor == 0, at_foe .. " / " .. at_actor)
end)
case("defenders under an NPC sniper's fire leave the open and stay inside their point", function()
  sniper(120, true); F.walls({{x - 10, 3, x - 5, 3, 1.2}, {x + 5, 3, x + 10, 3, 1.2}}); F.engage(men, {foe})
  local fire, late_open = 0, 0
  for i = 1, 140 do
    for k, n in ipairs(men) do
      n.enemy, n.mem_at, n.mem_pos = foe, F.time(), F.vec(x, 120)
      if (i + k * 3) % 6 == 0 then hit(n, foe) end
    end
    F.tick(men, 250)
    for _, n in ipairs(men) do
      assert(n.pos:distance_to(F.vec(x, 0)) < 33, "left the point")
      if FIRE[n.state] then fire = fire + 1; assert(F.db.storage[n:id()].state_mgr.gw_fire_target_id == foe:id()) end
      if i > 60 and level.ray_pick_cover(vector():set(n.pos.x, 0.9, n.pos.z), vector():set((x - n.pos.x) / 120, 0, (120 - n.pos.z) / 120):normalize(), 60) < 0 then
        late_open = late_open + 1
      end
    end
  end
  assert(fire > 20 and late_open == 0, fire .. " / " .. late_open)
end)
print(passed .. " actor far answer cases passed")

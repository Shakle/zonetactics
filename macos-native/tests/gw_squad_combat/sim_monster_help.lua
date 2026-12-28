-- SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/sim_monster_help.lua gamedata/scripts/gw_squad_combat.script
-- Бой с мутантом - бой всего отряда: предел движка max_ignore_distance (25 м) поднимается до 70 м только для мутанта,
-- который дерётся с этим отрядом; невидимый кровосос, крысы и посторонние мутанты издалека не трогают отряд.
assert(os.getenv("SIM_SMART_COVER") == "1")
dofile((arg[0]:match("^(.*/)") or "") .. "sim_dynamics.lua")
local F = assert(GW_COMBAT_FIXTURE)
local cb, M, N = F.callbacks, F.M, F.N
clsid = {bloodsucker_s = 116, tushkano_s = 132, rat_s = 130, poltergeist_s = 128, chimera_s = 117, dog_s = 121}
function IsMonster(o) return o ~= nil and o.is_mob == true end
function N:max_ignore_monster_distance(v) if v ~= nil then self.lim = v else return self.lim or 25 end end
function N:clsid() return self.cls end
function N:get_visibility_state() assert(self.cls == clsid.bloodsucker_s, "bloodsucker only"); return self.vis or 2 end
function N:get_enemy() return self.prey end

local x, passed = 700000, 0
local men, squad
local function mob(cls, dist, pack)
  local _, list = F.enemies(x, dist, 1, 0)
  local m = list[1]
  m.is_stalker, m.is_mob, m.cls = false, true, cls
  if pack then m.squad = pack end
  return m
end
local function at(m, dist) m.pos = F.vec(x, dist) end
-- как движок (CEnemyManager::useful), затем Lua
local function takes(npc, m)
  if npc:position():distance_to(m:position()) >= npc:max_ignore_monster_distance() then return false end
  return not M.task_ignores(npc, m)
end
local function bite(npc, m) cb.npc_on_hit_callback(npc, 0.05, nil, m, 3) end
local function update(m) cb.monster_on_update(m, m.st) end
local function case(label, mode, test)
  F.reset(); F.Q.reset(); F.routes(nil); F.walls({})
  M.on_game_start()
  x = x + 1000
  local home = F.fresh_id()
  F.smarts[home] = {id = home, is_smart = true, owning_faction = "csky", position = F.vec(x, mode == 0 and 400 or 0),
    name = function() return "home" end}
  squad, men = F.squad("team", x, 0, 4, mode, home)
  squad.assigned_target_id = home
  test()
  print("PASS " .. label)
  passed = passed + 1
end

for mode, title in pairs({[1] = "garrison", [0] = "march"}) do
  case(title .. ": a bitten soldier brings the whole squad up to 70 m", mode, function()
    local m = mob(clsid.chimera_s, 50)
    for _, n in ipairs(men) do assert(not takes(n, m), "a quiet mutant at 50 m stays ignored") end
    bite(men[1], m)
    for i, n in ipairs(men) do assert(takes(n, m), "soldier " .. i) end
    at(m, 72)
    for _, n in ipairs(men) do assert(not takes(n, m), "70 m is the limit") end
  end)
  case(title .. ": the mutant that chose a soldier is met before its first strike", mode, function()
    local m = mob(clsid.chimera_s, 45)
    m.st, m.prey = {}, men[2]
    update(m)
    for i, n in ipairs(men) do assert(takes(n, m), "soldier " .. i); assert(not n.injected, "knowledge is not given for free") end
  end)
  case(title .. ": a strange mutant stays out of the fight", mode, function()
    local m, other = mob(clsid.chimera_s, 30), mob(clsid.dog_s, 45)
    bite(men[1], m)
    assert(takes(men[2], m) and not takes(men[2], other))
    at(other, 20); assert(takes(men[2], other), "inside 25 m the old rule works")
  end)
  case(title .. ": cloaked bloodsucker", mode, function()
    local m = mob(clsid.bloodsucker_s, 45)
    m.st, m.prey, m.vis = {}, men[1], 0
    update(m)
    assert(not takes(men[2], m), "an invisible one raises no alarm")
    m.pos = F.vec(men[1].pos.x, 3); m.vis = 2; F.advance(800); update(m) -- в 4 м от жертвы маскировка снята
    for i = 2, 4 do assert((men[i].injected or 0) > 0, "revealed next to the prey: everybody knows, soldier " .. i) end
    at(m, 45); m.vis = 0
    for _, n in ipairs(men) do n.enemy = nil end
    assert(not takes(men[2], m), "cloaked again: not a target from afar")
    m.vis = 2; assert(takes(men[2], m), "visible: a target again")
    m.vis = 0; men[2].enemy, men[2].mem_at = m, F.time() - 1000
    assert(takes(men[2], m), "who has just lost sight of it keeps it in mind")
  end)
  case(title .. ": rats and poltergeists do not raise the squad", mode, function()
    for _, cls in ipairs({clsid.rat_s, clsid.tushkano_s, clsid.poltergeist_s}) do
      local m = mob(cls, 40); bite(men[1], m)
      assert(men[2]:max_ignore_monster_distance() == 25)
    end
  end)
end
case("the old limit comes back when the fight is over", 1, function()
  local m = mob(clsid.chimera_s, 50)
  men[3].lim = 15
  bite(men[1], m); assert(men[3].lim == 70 and men[2].lim == 70)
  men[4].lim = 40 -- логика NPC задала свой предел посреди боя
  F.advance(8100)
  for _, n in ipairs(men) do n.enemy = nil; cb.npc_on_update(n, db.storage[n:id()]) end
  assert(men[3].lim == 15 and men[2].lim == 25 and men[4].lim == 40)
end)
case("a pack is one enemy", 1, function()
  local a = mob(clsid.dog_s, 30); local b = mob(clsid.dog_s, 50, a.squad)
  bite(men[1], a); assert(takes(men[2], b))
end)

-- rx_ff: союзник за мутантом ------------------------------------------------------------------------------------
local dir = arg[1]:match("^(.*/)") or ""
local env = {}
env.class = function(name) return function() env[name] = {} end end
setmetatable(env, {__index = function(_, k) return rawget(_G, k) end})
env.alun_utils = {safe_bone_pos = function(o) return o:center() end}
setfenv(assert(loadfile(dir .. "rx_ff.script")), env)()
local function line(monster, side, behind, range)
  range = range or 20
  local function body(px, pz) local v = F.vec(px, pz); return {position = function() return F.vec(px, pz) end,
    center = function() return vector():set(v.x, 1, v.z) end, alive = function() return true end, id = function() return 5 end} end
  local target, friend = body(x, range), body(x + side, range + behind)
  target.is_mob, target.is_stalker = monster, not monster
  local shooter = body(x, 0)
  shooter.relation = function() return 0 end
  shooter.see = function() return true end
  local ev = setmetatable({object = shooter, st = {}}, {__index = env.evaluator_dont_shoot})
  return ev:check_in_los(friend, target, target:center(), shooter:center(), range)
end
assert(line(true, 0.5, 5) and line(true, 0.9, 2) and line(true, 1.3, 14) and line(true, 0.3, -5), "a friend on the line still holds the fire")
assert(not line(true, 1.9, 8) and not line(true, 0.5, 22), "a friend aside or far behind a mutant does not")
assert(line(true, 2.1, 14.7, 8.7) and line(true, 2.9, 12.3, 4) and not line(true, 2.2, 14.7, 35), "a close mutant scatters the fire, a distant one does not")
assert(line(false, 1.9, 8) and line(false, 0.5, 22), "against people the wide cone is unchanged")
print("PASS friend behind the target")
print(passed + 1 .. " monster help cases passed")

-- SIM_SMART_COVER=1 luajit macos-native/tests/gw_squad_combat/sim_post_battle.lua gamedata/scripts/gw_squad_combat.script gamedata/configs/ai_tweaks/gw_squad_combat.ltx
assert(os.getenv("SIM_SMART_COVER") == "1")
dofile((arg[0]:match("^(.*/)") or "") .. "sim_dynamics.lua")
local F = assert(GW_COMBAT_FIXTURE)
local M = F.M
local scripts = arg[1]:match("^(.*/)") or ""
-- OpenXRay danger_object.h: the two enums share values 0..2.
local kind = {bullet_ricochet=0, attack_sound=1, entity_attacked=2, entity_death=3,
  entity_corpse=4, attacked=5, grenade=6, enemy_sound=7, visual=0, sound=1, hit=2}
local function collect(_, name)
  local t, section = {}
  for line in io.lines(scripts .. "../configs/ai_tweaks/xr_danger.ltx") do
    section = line:match("^%[([%w_]+)%]") or section
    if section == name then
      local k, v = line:match("^([%w_]+)%s*=%s*(.-)%s*$")
      if k then t[k] = v:match("(%d+)$") end -- daylight, dry
    end
  end
  return t
end
local D = setmetatable({
  danger_object=kind, MAX_COUNT_ID_SIZE=65535, gw_squad_combat=M,
  get_console=function() end, character_community=function(n) return n.side end,
  alun_utils={collect_section=collect},
  xr_logic={parse_condlist=function(_,_,_,s) return s end, pick_section_from_condlist=function(_,_,s) return s end},
  xr_wounded={is_heavy_wounded_by_id=function() return false end},
  xr_corpse_detection={is_under_corpse_detection=function() return false end},
  xr_help_wounded={is_under_help_wounded=function() return false end},
  xr_combat_ignore={is_enemy=function(n,e) return e:alive() and n:relation(e)>=2 end,
    npc_in_safe_zone=function() return false end, ignore_enemy_by_overrides=function() return false end},
  game={get_game_time=function() return {diffSec=function() return 1 end} end}
}, {__index=_G})
D.class = function(name)
  D[name] = {}
  return function(parent) setmetatable(D[name], {__index=parent}) end
end
setfenv(assert(loadfile(scripts .. "xr_danger.script")), D)()

local x, failed, passed = 300000, 0, 0
local function check(name, test)
  F.reset(); F.Q.reset(); F.walls({}); F.native_rays(true)
  x = x + 1000
  local _, men = F.squad("guard", x, 0, 4, 1)
  local _, enemies = F.enemies(x, 12, 2)
  local n = men[1]
  local st = {stage=1}
  db.storage[n:id()].danger = st
  local ev = setmetatable({object=n,a=st}, {__index=D.evaluator_danger})
  local script = setmetatable({object=n,a=st}, {__index=D.evaluator_check_danger})
  local function event(k, obj, at, dep)
    local pos = obj:position()
    local d = {type=function() return k end, time=function() return at end, position=function() return pos end,
      object=function() return obj end, dependent_object=function() return dep end}
    n.best_danger = function() return d end
    n.best_danger_snapshot = function() return {valid=true,type=k,time=at,object_id=obj:id(),
      dependent_object_id=dep and dep:id() or 65535,position=pos} end
  end
  local ok, msg = pcall(test, men, enemies, event, ev, script)
  if ok then passed=passed+1; print("PASS " .. name)
  else failed=failed+1; print("FAIL " .. name .. " " .. msg) end
end

check("last shooter dies after a hit", function(men, foes, event, ev, script)
  event(kind.attacked, foes[1], F.time())
  assert(ev:evaluate() and script:evaluate())
  foes[1].dead = true
  F.advance(500)
  assert(not ev:evaluate() and not D.has_danger(men[1]) and not script:evaluate(), "dead attacker kept the alarm")
  event(kind.attacked, foes[2], F.time())
  F.advance(200)
  assert(ev:evaluate() and script:evaluate(), "new shooter must interrupt recovery")
end)

check("another danger cannot inherit an old attack", function(men, foes, event, ev)
  event(kind.attacked, foes[1], F.time())
  assert(ev:evaluate())
  F.advance(1000)
  event(kind.attack_sound, men[2], F.time()-1500)
  assert(not ev:evaluate(), "older friendly noise inherited the attack")
  event(kind.grenade, men[2], F.time(), foes[2])
  F.advance(250)
  assert(ev:evaluate(), "a nearby grenade still takes priority")
end)

check("an unseen shooter must keep firing to sustain the alarm", function(men, foes, event, ev)
  men[1].can_see=false
  for i=1,12 do
    event(kind.attacked, foes[1], F.time())
    F.advance(1000)
    assert(ev:evaluate())
    F.advance(4000)
  end
  F.advance(11000)
  assert(not ev:evaluate(), "stale hit kept the NPC in danger")
  event(kind.attacked, foes[1], F.time())
  F.advance(200)
  assert(ev:evaluate(), "a fresh hit from the same shooter must re-arm")
end)

check("danger types use their own timers", function(men, foes, event, ev)
  for _, name in ipairs({"bullet_ricochet","entity_attacked","attack_sound"}) do
    event(kind[name], foes[1], F.time())
    F.advance(500)
    assert(ev:evaluate())
    assert(ev.a.inertion==tonumber(D.DangerInertion[name]), name .. " used " .. ev.a.inertion)
  end
end)

local function corpse(men, foes, event)
  local body, died = men[2], F.time()
  body.dead = true
  body.death_time = function() return died end
  local st = db.storage[body:id()]
  st.death_time, st.death_by_id = died, foes[1]:id()
  event(kind.entity_corpse, body, died)
end

check("the killer dies during an investigation", function(men, foes, event, ev)
  corpse(men, foes, event)
  assert(ev:evaluate())
  foes[1].dead=true
  F.advance(500)
  assert(not ev:evaluate(), "investigation continued with no living killer")
end)

check("seeing the same body again cannot restart danger", function(men, foes, event, ev, script)
  corpse(men, foes, event)
  assert(ev:evaluate() and script:evaluate())
  for i=1,4 do
    F.advance(5000)
    event(kind.entity_corpse, men[2], F.time())
    if i>=3 then assert(not ev:evaluate() and not script:evaluate(), "sight refreshed death time") end
  end
  men[1].best_danger_snapshot=function() end
  F.advance(500)
  assert(not ev:evaluate(), "legacy and snapshot paths must agree")
end)

check("one sentry covers while others check flanks and leave in stages", function(men, foes)
  F.engage(men, foes)
  F.repeat_ticks(men, 4)
  for _, e in ipairs(foes) do e.dead=true end
  for _, n in ipairs(men) do n.enemy=nil end
  local lowered, turns, released = {}, {}, {}
  for step=1,128 do
    F.tick(men,250)
    for i,n in ipairs(men) do
      if M.get_role(n:id())=="watch" then
        assert(not released[i], "stale sector restarted")
        assert(not n.state:find("_fire"), "blind fire")
        if n.state=="guard_na" then lowered[i]=true end
        local p=n.target and n.target.look_position
        if p and math.abs(p.x-n.pos.x)>10 then turns[i]=true end
      elseif not released[i] then released[i]=step end
    end
    if step==48 then
      assert(not lowered[1] and (lowered[2] or lowered[3] or lowered[4]), "whole squad is still aiming")
      assert(next(turns), "nobody scanned a flank")
    end
  end
  assert(released[1] and released[4] and released[4]<released[1], "the whole squad left together")
end)

check("new gunfire recalls a released guard and resets the sector", function(men, foes)
  local function hear(shooter, px, pz)
    shooter.pos, shooter.gun_state = F.vec(px, pz), 12
    shooter.direction = function() return F.vec(1, 0) end
    F.callbacks.npc_on_hear_callback(men[1], shooter:id(), "WPN_shoot", 120^2, 1, shooter.pos)
  end
  for _, n in ipairs(men) do n.can_see=false end
  hear(foes[1], x, 120)
  F.repeat_ticks(men, 22)
  local n = men[4]
  assert(M.get_role(men[1]:id())=="watch" and not M.get_role(n:id()), "last guard was not released early")
  assert(not M.alert_direction(n), "patrol reused an already checked sector")
  hear(foes[2], x+120, 0)
  F.tick(men,250)
  assert(M.get_role(n:id())=="watch" and n.state=="threat_na")
  assert(n.target.look_position.x > x+30 and not n.enemy, "face new sound without inventing a target")
  F.repeat_ticks(men, 10)
  assert(n.state=="guard_na")
  n.can_see=nil
  foes[2].pos=F.vec(x+35, 0)
  F.engage(men, {foes[2]})
  assert(not F.scheme(n).ev:evaluate(), "watch did not yield immediately to a new enemy")
  F.tick(men,250)
  assert(M.get_role(n:id())~="watch")
end)

check("a new attacker cannot inherit another shooter's aim or pause", function(men, foes, event, ev)
  local n=men[1]
  local act=setmetatable({object=n,a=ev.a}, {__index=D.action_danger})
  -- xr_danger also uses OpenXRay's one-argument vector:sub overload.
  D.vector=function()
    local v=vector()
    local sub=v.sub
    function v:sub(a,b)
      if b then return sub(self,a,b) end
      return sub(self,self,a)
    end
    return v
  end
  D.random_choice=function(vid) return vid end
  D.alun_utils.try_to_strafe=function(npc) return npc:level_vertex_id() end
  D.alun_utils.try_go_backward=function() end
  D.alun_utils.try_go_cover=function() end
  D.utils={send_to_nearest_accessible_vertex=function(_,vid) return vid end}
  for _, foe in ipairs(foes) do
    F.advance(500)
    local observed=foe:position()
    event(kind.attacked, foe, F.time())
    assert(ev:evaluate())
    foe.pos=F.vec(x+90,40) -- unseen motion after the hit
    act:execute()
    assert(n.target and n.target.look_position:distance_to(observed)<0.1, "wrong attack position")
    act:execute()
    assert(ev.a.stage==3 and ev.a.dtimer>F.time(), "waiting at the first spot")
  end
  D.set_script_danger(n,7000,foes[2]:id(),foes[2]:position())
  local grenade={id=function() return 55 end,position=function() return F.vec(x,1) end}
  db.storage[55]={object=grenade}
  event(kind.grenade,men[2],F.time(),grenade)
  local fled=false
  n.vertex_in_direction=function(_,vid) fled=true; return vid+1 end
  act:execute()
  assert(fled, "an old script danger blocked grenade escape")
end)

check("crossfire does not restart the run to cover with every bullet", function(men, foes, event, ev)
  local n=men[1]
  local act=setmetatable({object=n,a=ev.a}, {__index=D.action_danger})
  local plans, here, dest = 0, n:level_vertex_id(), nil
  n.level_vertex_id=function() return here end
  D.random_choice=function(vid) return vid end
  D.alun_utils.try_to_strafe=function() plans=plans+1; return here+20 end
  D.alun_utils.try_go_backward=function() end
  D.alun_utils.try_go_cover=function() end
  D.utils={send_to_nearest_accessible_vertex=function(_,vid) dest=vid; return vid end}
  local function crossfire(ms, scripted)
    for i=1,ms/200 do
      local foe=foes[i%2+1]
      if scripted then D.set_script_danger(n,7000,foe:id(),foe:position()) end
      event(kind.attacked, foe, F.time())
      act:execute()
      F.advance(200)
    end
  end
  for _, scripted in ipairs({false,true}) do
    act:finalize()
    plans=0
    crossfire(4000, scripted)
    assert(plans==1 and ev.a.stage==2, "the run to cover was replanned " .. plans .. " times")
    here=dest
    crossfire(200, scripted)
    plans=0
    crossfire(4000, scripted)
    assert(plans<=2, "left the spot " .. plans .. " times in 4 s")
    here=dest
  end
end)

check("two quiet minutes after a long fight release both planners", function(men, foes, event, ev, script)
  local post = setmetatable({xr_danger=D, xr_conditions={surge_started=function() return false end}}, {__index=D})
  post.class = function(name) return function(parent)
    post[name] = setmetatable({}, {__index=parent})
  end end
  setfenv(assert(loadfile(scripts .. "post_combat_idle.script")), post)()
  local n = men[1]
  local idle = setmetatable({object=n,st={timer=0}}, {__index=post.evaluator_combat_enemy})
  F.engage(men, foes)
  for step=1,240 do
    F.tick(men,250)
    if step%12==0 then
      event(kind.attacked, foes[1], F.time())
      assert(ev:evaluate() and idle:evaluate())
    end
  end
  for _, e in ipairs(foes) do e.dead=true end
  for _, member in ipairs(men) do member.enemy=nil end
  local saw_idle = false
  for step=1,480 do
    F.tick(men,250)
    local danger, scripted, waiting = ev:evaluate(), script:evaluate(), idle:evaluate()
    if waiting then saw_idle=true end
    if step>=4 then assert(not danger and not scripted, "repeated memory kept the danger planner active") end
    if step>=240 then
      assert(not waiting and not M.combat_active(n) and not M.get_role(n:id()), "returned to a stale threat")
    end
  end
  assert(saw_idle, "ordinary post-combat actions should still run")
end)

print(passed .. " post-battle scenarios passed, " .. failed .. " failed")
assert(failed==0)

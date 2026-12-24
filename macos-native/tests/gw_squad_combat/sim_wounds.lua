-- Delayed engine HP fixture: callback amount is 100*power, health changes later.
local path=assert(arg[1]);local T=1000
function time_global() return T end
function IsWeapon(w) return w ~= nil end
function IsStalker(n) return n ~= nil end
xr_wounded={is_wounded=function(n) return n.lying==true end}
function printf() end
local W=setmetatable({}, {__index=_G});setfenv(assert(loadfile(path)),W)()
local id=0
local function npc()
 id=id+1
 return {health=1,id=function() return id end,name=function() return "test" end,
 alive=function(self) return not self.dead end,get_bone_id=function() return 15 end}
end
local n
local shooter_weapon={id=function() return 50 end,get_ammo_type=function() return 0 end}
local shooter={id=function() return 90 end,alive=function() return true end,active_item=function() return shooter_weapon end}
local function reset() W.reset();W.configure(100,30,false);T=T+2000;n=npc() end
local function pre(power,bone,kind,who)
 who=who or shooter
 local flags={ret_value=power};W.before_hit(n,power,nil,who,bone or 3,kind or 6,0,flags);return flags.ret_value
end
local function train(ratio)
 for _=1,2 do
  n.health=1;assert(pre(1)==1);W.on_hit(n)
  W.sample(n,T+50);assert(n.health==1)
  T=T+100;n.health=1-ratio;W.sample(n,T)
 end
end
local cases=0
local function case(label,fn) reset();fn();cases=cases+1;print("PASS "..label) end
case("unknown first hit is not silently weakened",function() assert(pre(20)==20) end)
case("callback amount is not HP loss",function()
 n.health=1;assert(pre(1)==1);W.on_hit(n)
 T=T+100;W.sample(n,T);assert(pre(1)==1)
 W.on_hit(n);T=T+100;n.health=.8;W.sample(n,T) -- 2 shots, real total loss .2
 n.health=.6;assert(pre(1)==1,".1 actual loss must remain nonlethal despite callback's huge amount")
end)
case("calibrated lethal body hit leaves predicted wounded HP",function()
 train(.2);n.health=.4;local power=pre(3);assert(power<3)
 local hp=.4-power*.2;assert(hp>=.049 and hp<=.151)
 W.on_hit(n);T=T+100;n.health=hp;W.sample(n,T)
 assert(pre(3)==3,"finishing a wounded NPC follows engine damage")
end)
case("nonlethal body hit stays unchanged",function() train(.2);n.health=.9;assert(pre(.2)==.2) end)
case("headshot stays unchanged",function() train(.2);n.health=.4;assert(pre(20,15)==20) end)
case("explosion stays unchanged",function() train(.2);n.health=.4;assert(pre(20,3,8)==20) end)
case("different bone cannot borrow calibration",function() train(.2);n.health=.4;assert(pre(20,4)==20) end)
case("different attacker cannot borrow calibration",function() train(.2);n.health=.4;assert(pre(20,3,6,{id=function() return 99 end,alive=function() return true end,active_item=function() return shooter_weapon end})==20) end)
case("same frame burst learns aggregate loss",function()
 assert(pre(1)==1);W.on_hit(n);assert(pre(1)==1);W.on_hit(n)
 T=T+100;n.health=.6;W.sample(n,T)
 n.health=1;assert(pre(1)==1);W.on_hit(n);T=T+100;n.health=.8;W.sample(n,T)
 n.health=.4;local power=pre(3);assert(power<3 and .4-power*.2>=.049)
end)
case("mixed body hits do not produce fictitious ratio",function()
 assert(pre(1,3)==1);W.on_hit(n);assert(pre(1,4)==1);W.on_hit(n)
 T=T+100;n.health=.6;W.sample(n,T);assert(pre(20,3)==20)
end)
case("failed interception cannot repeatedly absorb damage",function()
 train(.2);n.health=.4;assert(pre(3)<3);W.on_hit(n)
 T=T+100;n.health=.35;W.sample(n,T);assert(pre(20)==20)
end)
case("cancelled native hit cannot calibrate bleeding",function()
 assert(pre(1)==1);T=T+100;n.health=.8;W.sample(n,T)
 n.health=.4;assert(pre(20)==20)
end)
case("stale and healed samples discarded",function()
 assert(pre(1)==1);W.on_hit(n);T=T+2000;n.health=.8;W.sample(n,T)
 n.health=.4;assert(pre(20)==20)
 W.reset();n.health=.8;pre(1);W.on_hit(n);T=T+100;n.health=.9;W.sample(n,T)
 n.health=.4;assert(pre(20)==20)
end)
case("calibration expires and is cleared on destruction",function()
 train(.2);T=T+31000;n.health=.4;assert(pre(20)==20)
 W.forget(n:id());assert(pre(20)==20)
end)
case("disabled chance does not change damage",function()
 train(.2);W.configure(0,30,false);n.health=.4;assert(pre(20)==20)
end)
case("unknown shooter cannot share damage calibration",function()
 train(.2);n.health=.4
 local flags={ret_value=20};W.before_hit(n,20,nil,nil,3,6,0,flags);assert(flags.ret_value==20)
end)
case("weapon and ammo change invalidate previous calibration",function()
 train(.2);n.health=.4
 local w=shooter_weapon;shooter_weapon={id=function() return 51 end,get_ammo_type=function() return 0 end}
 assert(pre(20)==20);shooter_weapon=w
 W.reset();train(.2);n.health=.4
 shooter_weapon={id=function() return 50 end,get_ammo_type=function() return 1 end}
 assert(pre(20)==20);shooter_weapon=w
end)
case("explosion preceding a bullet dirties the delayed batch",function()
 assert(pre(1,3,8)==1);assert(pre(1,3)==1);W.on_hit(n);T=T+100;n.health=.6;W.sample(n,T)
 n.health=.4;assert(pre(20)==20)
end)
case("one inconsistent measurement cannot predict death",function()
 train(.2);n.health=1;pre(1);W.on_hit(n);T=T+100;n.health=.6;W.sample(n,T)
 n.health=.5;assert(pre(20)==20)
end)
case("disabled wound scheme leaves calibrated lethal damage unchanged", function()
  train(.2)
  n.health = .4
  db = {storage = {[n:id()] = {wounded = {wounded_set = false}}}}
  assert(pre(3) == 3, "the legacy fallback respects a disabled wound scheme")
end)

print("ALL WOUND CHECKS PASSED ("..cases.." cases)")


-- Actual post-armor damage: no training shots, armor ratios, weapon/attacker or callback amount assumptions.
local path=assert(arg[1])
local T, next_id=100000,0
function time_global() return T end
function IsStalker(n) return not n.actor and not n.monster end
xr_wounded={is_wounded=function(n) return n.lying==true end}
db={storage={}}
local logs={}
function printf(fmt,...) logs[#logs+1]=string.format(fmt,...) end
local W=setmetatable({}, {__index=_G});setfenv(assert(loadfile(path)),W)()
local n
local function fresh()
 next_id=next_id+1;local id=next_id
 return {health=1,id=function() return id end,name=function() return 'test' end,
  alive=function(self) return not self.dead end,get_bone_id=function() return 15 end}
end
local function reset() W.reset();W.configure(100,30,false);T=T+2000;n=fresh();db.storage={} end
local function hit(available,damage,bone,kind,who)
 local flags={ret_value=damage}
 W.before_health_damage(n,available,damage,who,bone or 3,kind or 6,flags)
 return flags.ret_value
end
local function wounded(available,damage,bone,kind)
 local reduced=hit(available,damage,bone,kind)
 assert(reduced<damage and available-reduced>=.049 and available-reduced<=.151)
 return reduced
end
local cases=0
local function case(label,fn) reset();fn();cases=cases+1;print('PASS '..label) end
case('first lethal body hit uses actual damage without calibration',function() wounded(1,10) end)
case('nonlethal damage and even almost lethal damage are unchanged',function()
 assert(hit(1,.3)==.3 and hit(1,.9999)==.9999)
end)
case('headshots, explosions, radiation and unknown bones remain unchanged',function()
 assert(hit(1,5,15)==5 and hit(1,5,3,8)==5 and hit(1,5,3,3)==5 and hit(1,5,-1)==5)
end)
case('both knife damage kinds use exact body loss',function()
 wounded(1,2,4,5);W.reset();wounded(1,2,8,9)
end)
case('already low HP and lying wounded do not gain another survival chance',function()
 n.health=.3;assert(hit(.3,5)==5);n.health=1;n.lying=true;assert(hit(1,5)==5)
end)
case('unknown shooter and changed bones/weapons do not need new training',function()
 assert(hit(1,.2,3,6,{})==.2)
 wounded(.8,2,7,6)
end)
case('multiple hits in one frame use remaining HP, not the stale health property',function()
 assert(hit(1,.65)==.65)
 local reduced=wounded(.35,.5)
 assert(n.health==1 and .35-reduced<=.151)
 assert(hit(.35-reduced,1)==1,'the next bullet can finish him in this same frame')
end)
case('pending damage below the usual HP threshold can still produce a wound',function()
 wounded(.2,.3)
end)
case('previously queued death and insufficient remaining HP are never resurrected',function()
 assert(hit(0,1)==1 and hit(-.2,1)==1 and hit(.04,1)==1)
end)
case('a rescue is one attempt until healed and sixty seconds have elapsed',function()
 wounded(1,2);assert(hit(1,2)==2)
 T=T+60001;n.health=.8;assert(hit(.8,2)==2)
 n.health=.95;wounded(.95,2)
end)
case('destruction and new game reset discard old victim IDs',function()
 wounded(1,2);W.forget(n:id());wounded(1,2);W.reset();wounded(1,2)
end)
case('disabled chance and explicitly disabled wounded scheme leave damage unchanged',function()
 W.configure(0,30,false);assert(hit(1,2)==2);W.configure(100,30,false)
 db.storage[n:id()]={wounded={wounded_set=false}};assert(hit(1,2)==2)
 db.storage[n:id()].wounded.wounded_set=true;wounded(1,2)
end)
case('actors, monsters, dead victims and invalid numeric inputs are ignored',function()
 n.actor=true;assert(hit(1,2)==2);n.actor=nil;n.monster=true;assert(hit(1,2)==2)
 n.monster=nil;n.dead=true;assert(hit(1,2)==2);n.dead=nil
 assert(hit(1,math.huge)==math.huge and hit(math.huge,2)==2 and hit(1,0)==0)
 local f={ret_value=3};W.before_health_damage(n,0/0,3,nil,3,6,f);assert(f.ret_value==3)
end)
case('native capability selects only one hit event and retains older-engine fallback',function()
 local name,fn=W.hit_event({schema=function(key) assert(key=='npc_on_before_health_damage');return 'oNNo?II' end})
 assert(name=='npc_on_before_health_damage' and fn==W.before_health_damage)
 name,fn=W.hit_event({});assert(name=='npc_on_before_hit' and fn==W.before_hit)
 name,fn=W.hit_event({schema=function() return nil end});assert(name=='npc_on_before_hit' and fn==W.before_hit)
end)
case('debug diagnostics identify exact intercepts and low HP transition',function()
 W.configure(100,30,true);wounded(1,2);n.health=.1;W.sample(n,T+100)
 local all=table.concat(logs,'\n');assert(all:find('exact lethal body hit',1,true) and all:find('low HP',1,true))
end)
case('configured fifty percent is fifty percent of eligible lethal body hits',function()
 W.configure(50,30,false);math.randomseed(20261107)
 local rescued=0
 for i=1,10000 do n=fresh();if hit(1,2)<2 then rescued=rescued+1 end end
 assert(rescued>4800 and rescued<5200,tostring(rescued))
 print('RATE '..rescued..'/10000 eligible lethal body hits intercepted')
end)
print('ALL EXACT WOUND CHECKS PASSED ('..cases..' cases)')

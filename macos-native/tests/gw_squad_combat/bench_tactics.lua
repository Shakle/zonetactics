-- Deterministic, synthetic helper benchmark. Usage: luajit bench_tactics.lua /path/gw_squad_tactics.script
-- Times are CPU time in this mock environment; they do not measure game FPS.
local helper = assert(arg[1], 'pass path to gw_squad_tactics.script as argument 1')
math.randomseed(20261101)
local count, clock_ms = {}, 100000
local function hit(k) count[k] = (count[k] or 0) + 1 end
local V = {}; V.__index = V
function V:set(a,b,c) if type(a)=='table' then self.x,self.y,self.z=a.x,a.y,a.z else self.x,self.y,self.z=a,b,c end; return self end
function V:sub(a,b) self.x,self.y,self.z=a.x-b.x,a.y-b.y,a.z-b.z; return self end
function V:magnitude() return math.sqrt(self.x*self.x+self.y*self.y+self.z*self.z) end
function V:normalize() local d=self:magnitude(); if d>0 then self.x,self.y,self.z=self.x/d,self.y/d,self.z/d end; return self end
function V:distance_to_sqr(b) local x,y,z=self.x-b.x,self.y-b.y,self.z-b.z; return x*x+y*y+z*z end
function V:distance_to(b) return math.sqrt(self:distance_to_sqr(b)) end
function vector() hit('vector'); return setmetatable({x=0,y=0,z=0},V) end
function time_global() hit('time_global'); return clock_ms end
function vector_rotate_y(v,a) a=a*math.pi/180; return vector():set(v.x*math.cos(a)-v.z*math.sin(a),v.y,v.x*math.sin(a)+v.z*math.cos(a)) end
local R={}; R.__index=R
function ray_pick() hit('ray_pick'); return setmetatable({},R) end
function R:set_position(p) self.p=p end
function R:set_direction(d) self.d=d end
function R:set_range(r) self.r=r end
function R:set_flags() end
function R:query() hit('ray_query'); return false end
rq_target={rqtStatic=1}
game_object={friend=0,enemy=2}
-- Stable mock IDs for the script's static class maps.
clsid={wpn_ak74=1,wpn_ak74_s=1,wpn_pm=2,wpn_pm_s=2,wpn_svd=3,wpn_svd_s=3,
  wpn_bm16=4,wpn_bm16_s=4,wpn_lr300=5,wpn_lr300_s=5,wpn_walther=6,wpn_walther_s=6,
  wpn_usp45=7,wpn_usp45_s=7,wpn_hpsa=8,wpn_hpsa_s=8,wpn_vintorez=9,wpn_vintorez_s=9,
  wpn_svu=10,wpn_svu_s=10,wpn_shotgun=11,wpn_shotgun_s=11,wpn_auto_shotgun=12,wpn_auto_shotgun_s=12}
MAX_U32_TYPE_SIZE=4294967295
db={storage={},used_level_vertex_ids={},actor=nil}
utils={level_vertex_position=function(v) hit('vertex_position'); return vector():set(v%100,0,math.floor(v/100)) end}
level={vertex_in_direction=function(v,d,l) hit('vertex_direction'); return v+math.floor(d.x*l)+math.floor(d.z*l)*100 end}
local W={}; W.__index=W
function W:id() hit('weapon_id'); return self.n end
function W:section() hit('weapon_section'); return self.name end
function W:clsid() hit('weapon_clsid'); return self.class end
function W:get_state() hit('weapon_state'); return self.state end
function W:get_ammo_in_magazine() hit('weapon_ammo'); return self.ammo end
local N={}; N.__index=N
function N:id() hit('npc_id'); return self.n end
function N:alive() hit('alive'); return true end
function N:position() hit('position'); return self.pos end
function N:relation(other) hit('relation'); return self.side==other.side and 0 or 2 end
function N:see(other) hit('see'); return self:relation(other)==2 and (self.n+other.n)%4~=0 end
function N:active_item() hit('active_item'); return self.weapon end
function N:best_weapon() hit('best_weapon'); return self.weapon end
function N:best_enemy() hit('best_enemy'); return self.enemy end
function N:memory_position(other) hit('memory_position'); return other.pos end
function N:memory_time() hit('memory_time'); return clock_ms-500 end
function N:level_vertex_id() hit('level_vertex_id'); return 10000+self.n end
function N:accessible() hit('accessible'); return true end
function N:direction() hit('direction'); return vector():set(1,0,0) end
function N:name() return tostring(self.n) end
function IsStalker(o) hit('IsStalker'); return o and o.npc==true end
function IsMonster() return false end
function IsWeapon(o) hit('IsWeapon'); return o and o.weapon_object==true end
function IsWounded(o) hit('IsWounded'); return o and o.wounded or false end
function IsSniper(o) hit('IsSniper'); return o and o.class==3 or false end
function IsPistol(o) hit('IsPistol'); return o and o.class==2 or false end
function IsShotgun(o) hit('IsShotgun'); return o and o.class==4 or false end
function IsSquad(o) hit('IsSquad'); return o and o.squad==true end
function get_object_squad(o) hit('get_object_squad'); return o and o.group end
function printf() end
local function squad(id) return {id=id,squad=true,npc_count=function() hit('npc_count'); return 8 end} end
local sides={squad(1001),squad(1002),squad(1003),squad(1004)}
local function npc(id, side, x, z, group)
  local w=setmetatable({n=10000+id,weapon_object=true,ammo=30,state=1,class=(id%11==0 and 3 or 1),name='wpn_ak74'},W)
  local n=setmetatable({n=id,npc=true,side=side,pos=vector():set(x,0,z),health=0.9,weapon=w,group=group},N)
  db.storage[id]={object=n}; return n
end
local fighters,enemies,background={},{},{}
for i=1,24 do fighters[i]=npc(i,1,(i%8)*3,math.floor(i/8)*3,sides[1]) end
for i=1,12 do enemies[i]=npc(100+i,2,50+(i%6)*4,math.floor(i/6)*5,sides[2+(i%3)]) end
for i=1,240 do background[i]=npc(200+i,1,(i%24)*4,20+math.floor(i/24)*4,sides[1]) end
for _,n in ipairs(fighters) do n.enemy=enemies[1] end
for _,n in ipairs(background) do n.enemy=enemies[1] end
for _,n in ipairs(enemies) do n.enemy=fighters[1] end
local T=setmetatable({}, {__index=_G}); setfenv(assert(loadfile(helper)),T)()
local ini={r_float_ex=function() return nil end,r_bool_ex=function() return false end}
T.configure(ini)
local function measure(label,fn)
  collectgarbage('collect'); count={}; local start=os.clock(); fn(); local elapsed=os.clock()-start
  local keys={}; for k in pairs(count) do keys[#keys+1]=k end; table.sort(keys)
  local total=0; for _,k in ipairs(keys) do total=total+count[k] end
  print(string.format('%s cpu_seconds=%.6f calls_total=%d',label,elapsed,total))
  for _,k in ipairs(keys) do io.write(' ',k,'=',count[k]) end; print()
end
local ids={}; for _,e in ipairs(enemies) do ids[e.n]=true end
local center=vector():set(10,0,5); local enemy_center=vector():set(60,0,5)
measure('A decisions (40 squad updates)',function()
  for k=1,40 do
    clock_ms=clock_ms+1500
    local view=T.begin_decision and T.begin_decision(clock_ms) or nil
    for _,n in ipairs(fighters) do for _,e in ipairs(enemies) do T.observe(n,e,clock_ms,view) end end
    T.assign(fighters,ids,clock_ms,view)
    T.balance(fighters,ids,center,enemy_center,clock_ms,1001,view)
    T.opportunity(ids,clock_ms,fighters,view)
  end
end)
measure('B 60fps intent/sample/cover (120 frames)',function()
  T.reset()
  for frame=1,120 do
    clock_ms=clock_ms+16
    for _,n in ipairs(fighters) do
      if frame%8==0 then n.weapon.ammo=n.weapon.ammo-1; if n.weapon.ammo<=1 then n.weapon.ammo=30 end end
      T.sample(n,clock_ms); T.cease(n.n,clock_ms); T.order(n,enemies[1].pos,clock_ms)
      T.covers(n,enemies[1],enemies[1].pos,clock_ms)
    end
  end
end)
measure('C 240 background units, lane and spacing (120 frames)',function()
  T.reset()
  local track=T.track or T.sample
  for _,n in ipairs(background) do track(n,clock_ms,true); T.reserve(n,10000+n.n,clock_ms) end
  for frame=1,120 do
    clock_ms=clock_ms+16
    for _,n in ipairs(background) do track(n,clock_ms,true) end
    for _,n in ipairs(fighters) do T.spacing_score(n,n.pos,clock_ms); T.safe_lane(n,enemies[1].pos,clock_ms) end
  end
end)

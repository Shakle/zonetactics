-- The real state manager must aim from the eyes at an absolute fire position.
local scripts=assert(arg[1], 'scripts directory')
function class(name) _G[name]={}; return function() end end
property_evaluator={}; action_base={}; super=function() end
local V={}; V.__index=V
function vector() return setmetatable({x=0,y=0,z=0},V) end
function V:set(x,y,z) if type(x)=='table' then self.x,self.y,self.z=x.x,x.y,x.z else self.x,self.y,self.z=x,y,z end;return self end
function V:sub(a,b) self.x,self.y,self.z=a.x-b.x,a.y-b.y,a.z-b.z;return self end
function V:normalize() local n=math.sqrt(self.x^2+self.y^2+self.z^2);self.x,self.y,self.z=self.x/n,self.y/n,self.z/n;return self end
local function same(a,b,e) return math.abs(a.x-b.x)<e and math.abs(a.y-b.y)<e and math.abs(a.z-b.z)<e end
utils={vector_cmp_prec=function(a,b,e) return same(a,b,e) end,vector_cmp=function(a,b) return same(a,b,1e-8) end}
look={direction=2,path_dir=1}; CSightParams={eSightTypePosition=3,eSightTypeAnimationDirection=10}
state_lib={states={raid_fire={weapon='fire'},hide_fire={weapon='fire'},sniper_fire={weapon='sniper_fire'},
  threat_na={weapon='unstrapped'},raid={weapon='unstrapped'},anim={weapon='fire',direction=10}}}
db={storage={}};level={object_by_id=function(id) return db.storage[id].object end}
assert(loadfile(scripts..'/state_mgr_direction.script'))()
local n=0
local function case(name,fn) fn();n=n+1;print('PASS '..name) end
local function npc_at(y,eye)
 local p=vector():set(0,y,0)
 return {position=function() return p end,direction=function() return vector():set(0,0,1) end,
  sight_params=function(self) return self.sight end,
  set_sight=function(self,typ,target,torso)
   self.sight={m_sight_type=typ,m_vector=vector():set(target),torso=torso}
   local origin=vector():set(0,y+eye,0)
   self.ray=typ==3 and vector():sub(target,origin):normalize() or vector():set(target)
  end}
end
for _,t in ipairs({{'standing body',0,1.6,1.2},{'standing exposed head',0,1.6,1.65},
 {'crouching exposed head',0,0.9,1.65},{'enemy on roof',0,1.6,6.5},{'enemy below',8,1.6,1.2}}) do
 case(t[1],function()
  local npc=npc_at(t[2],t[3]);local target=vector():set(0,t[4],30)
  local st={target_state='raid_fire',look_position=target}
  turn(npc,st,true)
  local hit_y=t[2]+t[3]+30*npc.ray.y/npc.ray.z
  assert(math.abs(hit_y-t[4])<1e-6,'shot passes at '..hit_y..', target '..t[4])
  assert(npc.sight.m_sight_type==3 and same(target,st.look_position,1e-8))
  local evaluator=setmetatable({object=npc,st=st},{__index=eva_state_mgr_direction})
  assert(evaluator:evaluate()==true,'direction evaluator rejects absolute point')
 end)
end
case('sniper uses the same absolute point',function()
 local npc=npc_at(0,1.6);turn(npc,{target_state='sniper_fire',look_position=vector():set(0,1.65,50)},true)
 assert(npc.sight.m_sight_type==3)
end)
case('guard and explicit direction retain direction semantics',function()
 local npc=npc_at(0,1.6);turn(npc,{target_state='threat_na',look_position=vector():set(0,1.2,30)},true)
 assert(npc.sight.m_sight_type==2 and npc.sight.m_vector.y==0)
 turn(npc,{target_state='raid_fire',look_dir=vector():set(0,1,30)},true)
 assert(npc.sight.m_sight_type==2)
end)
case('visible object retains native visible-part aiming',function()
 local target={id=function() return 11 end};db.storage[11]={object=target}
 local called;local npc={set_sight=function(_,obj,torso,fire) called={obj,torso,fire} end}
 turn(npc,{target_state='raid_fire',look_object=11},true)
 assert(called[1]==target and called[2] and called[3])
end)
print('ALL AIM GEOMETRY CHECKS PASSED ('..n..' cases)')

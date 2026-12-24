-- Simulation sniper posts stand relaxed on a peaceful scan and keep the combat posture around a seen enemy.
local scripts=assert(arg[1], "scripts directory")
local function read(name) local f=assert(io.open(scripts..'/'..name..'.script'));local s=f:read('*a'):gsub('\r\n','\n');f:close();return s end
local vec={};vec.__index=vec
function vec:set(x,y,z) if type(x)=='table' then x,y,z=x.x,x.y,x.z end;self.x,self.y,self.z=x,y,z;return self end
function vec:sub(a,b) self.x,self.y,self.z=a.x-b.x,a.y-b.y,a.z-b.z;return self end
vector=function() return setmetatable({x=0,y=0,z=0},vec) end
local now=0
time_global=function() return now end
move={crouch=1,standing=0}
local cover=0
level={high_cover_in_direction=function() return cover end}
local states={}
state_mgr={set_state=function(_,name) states[#states+1]=name end}
action_patrol={}
local source=read('xr_camper')
local a=assert(source:find('function action_patrol:scan(flag)',1,true))
local b=assert(source:find('function action_patrol:get_next_point',a,true))
assert(loadstring(source:sub(a,b-1)))()
local npc={body=0}
function npc:body_state() return self.body end
function npc:position() return vector():set(0,0,0) end
function npc:direction() return vector():set(0,0,1) end
function npc:level_vertex_id() return 1 end
local function post(scan_state)
 local p=setmetatable({object=npc,a={scan_state=scan_state,time_scan_delta=1000,scandelta=3,
  scan_table={[0]={{key=0,pos=vector():set(10,0,0)},{key=1,pos=vector():set(0,0,10)}},[-1]={{key=0,pos=vector():set(-5,0,0)}}}}},{__index=action_patrol})
 function p:get_next_point(flag) return self.a.scan_table[flag][1] end
 return p
end
local cases=0
local function case(name,fn) states={};now=now+5000;cover=0;npc.body=0;fn();cases=cases+1;print('PASS '..name) end
case('peaceful scan on a simulation post stands relaxed',function()
 local p=post('guard_na');p:scan(0);assert(states[#states]=='guard_na',states[#states])
 cover=1;now=now+5000;p:scan(0);assert(states[#states]=='guard_na','cover around must not crouch a relaxed post')
end)
case('search around a seen enemy keeps the combat posture',function()
 local p=post('guard_na');p:scan(-1);assert(states[#states]=='hide_na' or states[#states]=='threat_na',states[#states])
end)
case('posts without scan_state keep the original posture',function()
 local p=post(nil);p:scan(0);assert(states[#states]=='hide_na' or states[#states]=='threat_na',states[#states])
end)
case('generated sniper jobs carry scan_state = guard_na',function()
 local g=read('gulag_general')
 local s=assert(g:find('local function init_sniper_jobs',1,true));local e=assert(g:find('\nend\n',s,true))
 assert(g:sub(s,e):find('"scan_state = guard_na\\n"',1,true))
 assert(read('xr_camper'):find('st.scan_state = ini:r_string_ex(section, "scan_state")',1,true))
end)
print('ALL SNIPER DUTY CHECKS PASSED ('..cases..' cases)')

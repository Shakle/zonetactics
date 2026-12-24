-- Exercise actual action_patrol:execute; native engine and alert API are stubbed.
local path=assert(arg[1])
function class(name) return function() _G[name]={} end end
property_evaluator={}; action_base={execute=function() end}
local now=100
function time_global() return now end
local states={}
state_mgr={set_state=function(npc,state,_,__,target) states[#states+1]={state=state,target=target} end}
local alert, alert_calls
alert_calls=0
gw_squad_combat={alert_direction=function(npc,tg) alert_calls=alert_calls+1; assert(tg==now); return alert end}
assert(loadfile(path))()
local function fresh()
 states={}; alert=nil; alert_calls=0
 local npc={best_enemy=function(self) return self.enemy end,best_danger=function() return nil end,see=function() return false end,memory_time=function() return nil end,memory_position=function() return nil end}
 local mgr={continues=0,updates=0,continue=function(self) self.continues=self.continues+1 end,update=function(self) self.updates=self.updates+1 end}
 local act=setmetatable({object=npc,a={sniper=false},move_mgr=mgr},{__index=action_patrol})
 function act:on_place() return false end
 return act,npc,mgr
end
local failures=0
local function check(name,fn) local ok,err=pcall(fn); if ok then print('PASS '..name) else failures=failures+1; print('FAIL '..name..': '..tostring(err)) end end
local function eq(a,b) assert(a==b,tostring(a)..' ~= '..tostring(b)) end
check('no enemy plus alert holds post and looks without firing',function()
 local a,_,m=fresh(); local point={x=4,y=2,z=9}; alert=point; a:execute(); eq(#states,1); eq(states[1].state,'threat_na'); eq(states[1].target.look_position,point); eq(m.continues,0); eq(m.updates,0)
end)
check('expired alert restores normal patrol',function()
 local a,_,m=fresh(); alert={}; a:execute(); alert=nil; a:execute(); eq(#states,1); eq(m.continues,1); eq(m.updates,1)
end)
check('native danger takes priority',function()
 local a,_,m=fresh(); alert={}; local called=0; function a:process_danger() called=called+1; return true end; a:execute(); eq(called,1); eq(alert_calls,0); eq(#states,0); eq(m.updates,0)
end)
check('native enemy takes priority',function()
 local a,n,m=fresh(); n.enemy={}; alert={}; a:execute(); eq(alert_calls,0); eq(#states,0); eq(m.updates,1)
end)
check('without combat API normal patrol remains functional',function()
 local a,_,m=fresh(); local old=gw_squad_combat; gw_squad_combat=nil; a:execute(); gw_squad_combat=old; eq(m.continues,1); eq(m.updates,1)
end)
check('no eligible sector means normal service',function()
 local a,_,m=fresh(); alert=nil; a:execute(); eq(alert_calls,1); eq(#states,0); eq(m.updates,1)
end)
os.exit(failures==0 and 0 or 1)

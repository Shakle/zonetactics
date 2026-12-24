-- Exercise the actual camper evaluator through a close fight and a later distant encounter.
property_evaluator={}; action_base={}; db={storage={[1]={}}}; xr_logic={is_active=function() return true end}
xr_danger={has_danger=function() return false end}
function class(name) return function(parent)
 local c={}; c.__index=c; setmetatable(c,{__index=parent}); _G[name]=c
end end
assert(loadfile(arg[1]))()
local distance=10
local position={distance_to=function() return distance end}
local enemy={position=function() return position end}
local npc={id=function() return 1 end,position=function() return position end,best_enemy=function(self) return self.enemy end}
local storage={radius=30}; local e=setmetatable({object=npc,a=storage},{__index=evaluator_close_combat})
npc.enemy=enemy
assert(e:evaluate() and storage.locked,'close danger yields to normal combat')
distance=80
assert(e:evaluate(),'the close fight remains locked while the enemy is still present')
npc.enemy=nil
assert(not e:evaluate(),'after contact is lost, post behavior resumes')
npc.enemy=enemy
assert(not e:evaluate(),'a later distant enemy must not inherit the old close-combat lock')
print('PASS camper close combat resets between encounters')

assert(os.getenv('SIM_SMART_COVER')=='1')
local base=arg[0]:match('^(.*/)') or ''
dofile(base..'sim_dynamics.lua')
local F=GW_COMBAT_FIXTURE;F.reset()
local _,a=F.squad('a',1000,0,2,1);local _,foes=F.enemies(1000,120,1)
local e=foes[1];e.gun_state=12;e.direction=function() return F.vec(1,0) end
db.OnlineStalkers={a[1]:id()}
F.callbacks.npc_on_hear_callback(a[1],e:id(),'WPN_shoot',120^2,1,e.pos)
F.advance(12500)
assert(F.M.combat_active(a[1]) and F.M.combat_active(a[2]),'shared readiness lasts as long as personal sound readiness')
F.advance(3000)
assert(not F.M.combat_active(a[1]) and not F.M.combat_active(a[2]),'both alerts expire')
F.callbacks.npc_on_hear_callback(a[1],e:id(),'WPN_shoot',120^2,1,e.pos)
assert(F.M.combat_active(a[2]))
F.M.on_game_start();assert(not F.M.combat_active(a[2]))
local _,b=F.squad('b',3000,0,2,1);local _,other=F.enemies(3000,120,1)
other[1].gun_state=12;other[1].direction=function() return F.vec(1,0) end
db.OnlineStalkers={b[1]:id()}
F.callbacks.npc_on_hear_callback(b[1],other[1]:id(),'WPN_shoot',120^2,1,other[1].pos)
assert(not F.M.combat_active(a[2]),'restarting does not leave an alarm for an unrelated sound to reactivate')
print('PASS shared alarm lifetime and repeat initialization')

-- Run with SIM_SMART_COVER=1 and FIXTURE pointing to sim_dynamics.lua.
assert(os.getenv('SIM_SMART_COVER') == '1')
local base=arg[0]:match('^(.*/)') or ''
dofile(os.getenv('FIXTURE') or (base..'sim_dynamics.lua'))
local F=assert(GW_COMBAT_FIXTURE)
local M,Q=F.M,F.Q
local x=400000
local sq,men=F.squad('guard',x,0,2,1)
local _,foes=F.enemies(x,120,1)
local e,n=foes[1],men[1]
e.gun_state=12; e.direction=function() return F.vec(1,0) end
for _,m in ipairs(men) do m.can_see=false end
local function hear(kind, distance, who, pos)
 F.callbacks.npc_on_hear_callback(n,who or e:id(),kind,distance^2,1,pos or e.pos)
end
db.OnlineStalkers={n:id()} -- only one NPC received an individual callback
hear('WPN_shoot',120)
assert(M.combat_active(n) and M.combat_active(men[2]), 'audible hostile off-axis shot alerts the guard and squad')
assert(not n.enemy and not men[2].enemy, 'sound does not inject an enemy')
assert(not Q.fired_at(n:id(),e:id(),F.time()), 'sound alone is not a near miss or direct incoming fire')
assert(Q.pressure(n:id(),F.time())==0, 'sound alone creates no suppression')
F.tick(men,250)
for _,m in ipairs(men) do
 assert(M.get_role(m:id())=='watch' and m.target.look_position, 'guard watches the sound sector')
 assert(not m.enemy and not (m.state and m.state:find('_fire',1,true)), 'guard does not fire at an unseen enemy')
end
print('PASS audible off-axis gunfire alerts without inventing sight or direct fire')

assert(M.last_combat_at(sq)==0,'a general alarm is not recorded as an actual attack')
local sector=assert(M.alert_direction(men[2]),'a post receives its squad sound sector')
local heard_x,heard_z=sector.x,sector.z
sector.x=sector.x+500
local copy=assert(M.alert_direction(men[2]));assert(copy.x==heard_x and copy.z==heard_z,'returned vectors cannot edit shared intelligence')
e.pos=F.vec(x+500,500)
copy=assert(M.alert_direction(men[2]));assert(copy.x==heard_x and copy.z==heard_z,'hidden shooter movement cannot move the heard sector')

-- Actual camper execute + actual coordinator export. Only the native route
-- manager is reduced to a counter; alert eligibility and memory remain real.
local ce=setmetatable({gw_squad_combat=M},{__index=_G})
ce.class=function(name) return function(parent)
 local cls={};cls.__index=cls;setmetatable(cls,{__index=parent});ce[name]=cls
end end
local scripts=arg[1]:match('^(.*/)') or ''
setfenv(assert(loadfile(scripts..'xr_camper.script')),ce)()
local m=men[2]
F.db.storage[m:id()].active_scheme='camper'
local mgr={updates=0,continue=function() end,update=function(self) self.updates=self.updates+1 end}
local act=setmetatable({object=m,a={sniper=false},move_mgr=mgr},{__index=ce.action_patrol})
function act:process_danger() return false end
function act:on_place() return false end
act:execute()
assert(mgr.updates==0 and m.state=='threat_na' and m.target.look_position,'an alerted post stops patrol and faces the shared sector')
assert(not m.enemy and not M.fighting_now(m),'the post has readiness without an invented target')

local story=get_object_story_id
get_object_story_id=function(id) return id==m:id() and 'story_guard' or nil end
assert(not M.alert_direction(m));get_object_story_id=story
local has_info=m.has_info;m.has_info=function(_,id) return id=='npcx_is_companion' end
assert(not M.alert_direction(m));m.has_info=has_info
local talking=m.is_talking;m.is_talking=function() return true end
assert(not M.alert_direction(m));m.is_talking=talking
m.lying=true;assert(not M.alert_direction(m));m.lying=false
local section=sq.section_name;sq.section_name=function() return 'csky_sim_squad_trader' end
assert(not M.alert_direction(m));sq.section_name=section
local in_cover=m.in_smart_cover;m.in_smart_cover=function() return true end
assert(not M.alert_direction(m));m.in_smart_cover=in_cover
assert(M.alert_direction(m),'eligibility is restored without changing the stored alarm')
-- A changed task cannot reuse a post alarm to hold a reinforcement.
local old_target=sq.assigned_target_id
sq.current_action=0;sq.assigned_target_id=F.fresh_id()
assert(not M.alert_direction(m),'a moving squad has no post-sector override')
F.tick(men,250)
assert(not M.combat_active(m),'old point readiness does not follow the squad into its new task')
sq.current_action=1;sq.assigned_target_id=old_target
M.cancel_sector_watch(sq)
assert(not M.alert_direction(m) and not M.combat_active(m),'an explicit repeated order cancels the old point alarm')
F.advance(1)
hear('WPN_shoot',120,nil,F.vec(heard_x,0,heard_z))
assert(M.alert_direction(m),'a genuinely new sound can raise a fresh alarm')
F.advance(31000)
assert(not M.alert_direction(m),'sound memory expires')
act:execute();assert(mgr.updates==1,'normal post service resumes when sound goes quiet')
print('PASS real post and shared alarm integrate without sight or blind fire')

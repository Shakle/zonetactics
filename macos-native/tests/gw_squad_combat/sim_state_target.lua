assert(os.getenv('SIM_SMART_COVER')=='1')
local base=arg[0]:match('^(.*/)') or ''
dofile(base..'sim_dynamics.lua')
local F=GW_COMBAT_FIXTURE; F.reset()
local _,men=F.squad('blind',100000,0,2,1)
local _,foes=F.enemies(100000,40,1)
local n,e=men[1],foes[1]
n.enemy=e; n.can_see=false; men[2].can_see=false; n.mem_at=0
assert(F.Q.target_position(n,e,F.time())==nil,'a hidden target without a report or memory has no known position')
F.tick(men,250)
assert(not F.M.fighting_now(n),'a native target with no coordinates falls back to engine combat')
print('PASS unknown native position is not live-tracked')
n.can_see=true
F.Q.observe(n,e,F.time())
local known=F.Q.target_position(n,e,F.time());local z=known.z
n.can_see=false; e.pos=F.vec(100000,60)
assert(F.Q.target_position(n,e,F.time()).z==z,'a hidden target stays at its observed position')
F.Q.reset(); n.mem_at=F.time(); n.mem_pos=F.vec(100000,32)
assert(F.Q.target_position(n,e,F.time()).z==32,'native memory supplies known coordinates')
local _,more=F.enemies(100000,20,1)
local close=more[1]; n.can_see=true
F.Q.observe(n,e,F.time());F.Q.observe(n,close,F.time())
local function only_far(_,candidate) return candidate:id()~=close:id() end
local picked=F.Q.assign({n},{[e:id()]=true,[close:id()]=true},F.time(),nil,only_far)
assert(picked[1]:id()==e:id(),'an allowed alternative is assigned when the closer candidate is prohibited')
local chosen=F.Q.target(n,{target_id=e:id()},only_far)
assert(chosen and chosen:id()==e:id(),'the final tactical choice cannot switch to a prohibited closer target')
print('PASS observations, native memory and per-candidate restrictions')
F.Q.reset(); e._id=0;db.actor=e;n.enemy=e;n.can_see=true
assert(F.Q.target_position(n,e,F.time()).z==e.pos.z,'visible actor position is available')
n.can_see=false;n.mem_at=F.time();n.mem_pos=F.vec(100000,29)
assert(F.Q.target_position(n,e,F.time()).z==29,'hidden actor can be followed by native memory')
n.mem_at=0
assert(F.Q.target_position(n,e,F.time())==nil,'hidden actor without memory is not live-tracked')
print('PASS actor sight and memory without omniscience')
F.reset();local _,guard=F.squad('lost',110000,0,2,1);local _,hostile=F.enemies(110000,30,1)
F.engage(guard,hostile);F.tick(guard,250)
assert(F.M.fighting_now(guard[1]),'initial sight assigns a combat role')
F.Q.reset()
for _,m in ipairs(guard) do m.can_see=false;m.mem_at=0 end
assert(not F.scheme(guard[1]).ev:evaluate(),'losing all reports releases the script evaluator safely')
F.tick(guard,1600)
assert(not F.M.fighting_now(guard[1]),'coordinator releases the now-unlocatable target')
print('PASS lost reports release the action and coordinator')
F.reset();local _,team=F.squad('gap',120000,0,1,1);local _,bad=F.enemies(120000,30,1)
local p,threat=team[1],bad[1];F.engage(team,bad);F.tick(team,250)
local sc=F.scheme(p);assert(sc.ev:evaluate(),'action is initially eligible')
p.state='threat_fire';F.Q.reset();p.can_see=false;p.mem_at=0
sc.act:execute()
assert(p.enemy and p.enemy:id()==threat:id(),'native best_enemy survives control handoff')
assert(not F.M.get_role(p:id()) and p.state~='threat_fire','loss between evaluator and execute stops the old fire command immediately')
print('PASS stale command yields immediately to native combat')
F.reset();local _,group=F.squad('drop',130000,0,1,1);local _,enemy_group=F.enemies(130000,30,1)
local fighter=group[1];F.engage(group,enemy_group);F.tick(group,250)
local action=F.scheme(fighter);assert(action.ev:evaluate())
local roles
for i=1,40 do local k,v=debug.getupvalue(F.M.get_role,i);if k=='roles' then roles=v;break end end
assert(roles);roles[fighter:id()]=nil;fighter.state='threat_fire';action.act:execute()
assert(fighter.state~='threat_fire' and fighter.enemy,'removing the role between evaluation and action stops old fire without clearing native enemy')
print('PASS role removal releases the old command')

-- Stateful mass-assault benchmark; real Lua planner, synthetic movement/weapon timing.
-- Paths follow the fixture's directed walkable grid; walls cannot be crossed.
-- This is not a simulation of native animations, ballistics, damage or game FPS.
assert(os.getenv('SIM_SMART_COVER') == '1')
local base = arg[0]:match('^(.*/)') or ''
dofile(base .. 'sim_dynamics.lua')
local F = assert(GW_COMBAT_FIXTURE)
local M, Q = F.M, F.Q
local function role(n) return M.role_of and M.role_of(n:id()) end
local function firing(n)
  return n.state and n.state:find('_fire', 1, true) and n.ammo[1] > 0 and n.gun_state ~= 14
end
local function run(name, x, gate, defend)
  F.reset(); Q.reset(); F.native_rays(true); F.path_around(false)
  local home_id, objective_z = F.fresh_id(), defend and 0 or 45
  local home = {id=home_id, is_smart=true, owning_faction=defend and 'csky' or 'renegade',
    position=F.vec(x, objective_z), props={base=1, combat_settlement=1}}
  home.name = function() return name end
  F.smarts[home_id] = home
  local enemy_squad, foes = F.enemies(x, gate and 30 or 60, 4)
  enemy_squad.smart_id, enemy_squad.assigned_target_id = home_id, home_id
  SIMBOARD.smarts[home_id] = {squads={[enemy_squad.id]=true}}
  SIMBOARD.squads = {[enemy_squad.id]=enemy_squad}
  local men, starts, reloads, shots, touched = {}, {}, {}, {}, {}
  for g=1,6 do
    local sq, group = F.squad(name .. g, x, -(g-1)*5, 4, defend and 1 or 0, defend and home_id or nil)
    sq.assigned_target_id = home_id
    SIMBOARD.squads[sq.id] = sq
    F.engage(group, foes)
    for i,n in ipairs(group) do
      n.pos = F.vec(x+(i-2.5)*5, -(g-1)*5)
      n.ammo[1]=90; n.best_weapon=function(self) return self.wpn end
      men[#men+1]=n; starts[n:id()]=vector():set(n.pos)
    end
  end
  if gate then
    F.walls({{x-32,9.3,x-2,9.3,1.05},{x+2,9.3,x+32,9.3,1.05},
      {x-32,-31,x-32,64,3},{x+32,-31,x+32,64,3}})
    F.routes({x-32,x+32,-32,64})
  elseif defend then
    F.walls({{x-18,12.3,x-2,12.3,1.05},{x+2,12.3,x+18,12.3,1.05}})
    F.routes({x-32,x+32,-32,70})
  else F.routes(nil) end
  local start, rounds, blocked_moves, unsafe_orders = F.time(),0,0,0
  local still, worst_still, crossed, mobile, front, native = {},{}, {},{}, {},{}
  local cpu = os.clock()
  for k=1,240 do
    local before={}
    for _,n in ipairs(men) do
      local id=n:id(); before[id]=vector():set(n.pos)
      if reloads[id] and F.time()>=reloads[id] then n.ammo[1],n.gun_state,reloads[id]=90,1,nil end
      if n.ammo[1]==0 and not reloads[id] then n.gun_state,reloads[id]=14,F.time()+2000 end
    end
    F.tick(men,250)
    -- Simple cylindrical body exclusion. Collision stops a step and leaves the
    -- planner's existing no-progress recovery to choose another destination.
    for _,n in ipairs(men) do
      local id=n:id()
      if n.pos:distance_to_sqr(before[id])>.0001 then
        for _,other in ipairs(men) do
          if other:id()~=id and n.pos:distance_to_sqr(other.pos)<.8^2 then
            n.pos=before[id]; blocked_moves=blocked_moves+1; break
          end
        end
      end
      local target=n.target and n.target.look_object or n.enemy
      local safe=target and Q.safe_lane(n,target:position(),F.time())
      if firing(n) and safe and n:see(target) and k%2==0 then
        n.ammo[1]=n.ammo[1]-1; rounds=rounds+1; shots[id]=(shots[id] or 0)+1
      elseif firing(n) and not safe then unsafe_orders=unsafe_orders+1 end
      local moved=n.pos:distance_to_sqr(before[id])>.01
      still[id]=(moved or firing(n)) and 0 or (still[id] or 0)+250
      worst_still[id]=math.max(worst_still[id] or 0,still[id])
      if n.pos.z>9.3 then crossed[id]=true end
      if n.pos.z-starts[id].z>=8 then mobile[id]=true end
      front[id]=math.max(front[id] or 0,n.pos.z-starts[id].z)
      if M.get_role(id)=='free' then native[id]=true end
      if gate and (before[id].z-9.3)*(n.pos.z-9.3)<0 then
        assert(math.abs(n.pos.x-x)<=2.01, 'a wall was crossed outside the gate')
      end
      if defend then assert(n.pos:distance_to(home.position)<60.6, 'defender abandoned the duty area') end
    end
  end
  local function count(t) local n=0; for _ in pairs(t) do n=n+1 end; return n end
  local worst,average=0,0
  for _,n in ipairs(men) do worst=math.max(worst,worst_still[n:id()] or 0); average=average+(front[n:id()] or 0) end
  print(string.format('SETTLEMENT %s fighters=%d rounds=%d shooters=%d advanced_8m=%d crossed=%d native_close=%d mean_forward_m=%.2f longest_no_move_or_fire_ms=%d collisions=%d unsafe_intent_ticks=%d cpu_seconds=%.3f',
    name,#men,rounds,count(shots),count(mobile),count(crossed),count(native),average/#men,worst,blocked_moves,unsafe_orders,os.clock()-cpu))
  if os.getenv('BENCH_TRACE') then
    for _,n in ipairs(men) do
      local r=role(n)
      print(n:name(),n.pos.x-x,n.pos.z,M.get_role(n:id()),n.state,shots[n:id()] or 0,r and r.entry and 'entry' or '',r and r.cover_bound or false)
    end
  end
  F.routes(nil)
end
local selected=os.getenv('BENCH_CASE')
for i,s in ipairs({{'open_objective',false,false},{'narrow_gate',true,false},{'defense_reserves',false,true}}) do
  if not selected or selected==s[1] then run(s[1],350000+i*1000,s[2],s[3]) end
end

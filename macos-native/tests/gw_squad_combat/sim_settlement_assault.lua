-- Stateful settlement regressions. The engine's native close-combat target is
-- deliberately held stale; tests must observe a real Lua firing/movement action.
assert(os.getenv('SIM_SMART_COVER') == '1')
local base = arg[0]:match('^(.*/)') or ''
dofile(base .. 'sim_dynamics.lua')
local F = assert(GW_COMBAT_FIXTURE)
local function upvalue(fn, name)
  for i=1,100 do local k,v=debug.getupvalue(fn,i); if not k then break end; if k==name then return v end end
  error('missing upvalue '..name)
end
local update=upvalue(F.callbacks.npc_on_update,'update_squad')
local fight=upvalue(update,'FIGHT')
local roles=upvalue(F.M.get_role,'roles')
local nav,V=fight.nav,F.vec
local selected=os.getenv('SIM_SETTLEMENT_CASE')
local passed,serial=0,170000
local function case(name,fn)
  if selected and selected~=name then return end
  F.reset(); F.Q.reset(); F.routes(nil); serial=serial+1000
  fn(serial); passed=passed+1; print('PASS '..name)
end
local function firing(n) return n.state and n.state:find('fire',1,true) end
local function assault(x,size,enemy_size)
  local id=F.fresh_id()
  local home={id=id,is_smart=true,owning_faction='renegade',position=V(x,40),m_game_vertex_id=1,
    props={combat_settlement=1},name=function() return 'settlement' end}
  F.smarts[id]=home
  local sq,men=F.squad('settlement_push',x,0,size,0); sq.assigned_target_id=id
  local _,foes=F.enemies(x,40,enemy_size); F.engage(men,foes)
  for _,n in ipairs(men) do n.ammo[1]=300 end
  return sq,men,home,foes
end
local function advance(men)
  local furthest,fire_ticks=0,0
  for _=1,100 do
    for _,n in ipairs(men) do
      if firing(n) and n.ammo[1]>1 then n.ammo[1]=n.ammo[1]-1;fire_ticks=fire_ticks+1 end
    end
    F.tick(men,250)
    for _,n in ipairs(men) do furthest=math.max(furthest,n.pos.z) end
  end
  return furthest,fire_ticks
end
case('approach_queue',function()
  local home={id=7,props={combat_entry_range=60}}
  local entry={home=7,focus=V(0,30),axis=V(0,1),origin=V(0,0)}
  assert(nav.same_entry(entry,home,V(0,30),V(0,1),V(2,-15)))
  assert(nav.same_entry(entry,home,V(0,30),V(0,1),V(9,0)),
    'separated approach positions may still converge on one door')
  assert(not nav.same_entry(entry,home,V(0,30),V(0,-1),V(0,50)),
    'opposite approaches do not share an outside queue')
  assert(not nav.same_entry(entry,home,V(0,45),V(0,1),V(0,0)))
end)
case('door_releases_after_leader_passes',function(x)
  local _,men=F.squad('lead',x,0,1)
  local n=men[1]
  local entry={id=n:id(),started=true,origin=V(x,0),focus=V(x,30)}
  F.walls({{x-20,9.3,x-2,9.3,3},{x+2,9.3,x+20,9.3,3}})
  n.pos=V(x-5,7)
  assert(nav.entry_cleared and not nav.entry_cleared(entry,F.time()),'distance travelled outside is not a cleared door')
  n.pos=V(x,12);F.advance(1000)
  assert(nav.entry_cleared(entry,F.time()),'following squad can enter before the leader finishes the entire room')
end)
case('superior_objective_advances',function(x)
  local _,men=assault(x,4,1)
  local distance,shots=advance(men)
  assert(distance>8,'a superior force advances toward a visible settlement defender')
  assert(shots>30,'movement retains firing support')
  print(string.format('  forward %.1f m, firing ticks %d',distance,shots))
end)
case('supported_assault_does_not_require_four_to_one',function(x)
  local _,men=assault(x,4,4)
  local distance,shots=advance(men)
  assert(distance>8,'a supported ordered assault must progress without an overwhelming numerical advantage')
  assert(shots>30,'ordinary assault keeps supporting fire')
end)
case('animated_posts_can_relay_the_assault',function(x)
  local _,men=assault(x,4,1)
  local old=F.SC.holds
  F.SC.holds=function() return true end -- every current post is a valid animated firing post
  local distance,shots=advance(men)
  F.SC.holds=old
  assert(distance>8 and shots>30,'working animated posts do not turn the whole attack into permanent cover')
end)
local function close_pair(x)
  local _,pair=F.squad('close_threat',x,0,2,1)
  local _,far=F.enemies(x,40,1)
  local _,near=F.enemies(x-2.5,6,1)
  F.engage(pair,far);pair[2].enemy=near[1];pair[2].mem_pos=V(x-2.5,6)
  for _,n in ipairs(pair) do n.ammo[1]=100 end
  F.repeat_ticks(pair,3)
  return pair,pair[1],near[1],far[1]
end
case('close_visible_threat_overrides_native',function(x)
  local pair,n,near,far=close_pair(x)
  assert(n:best_enemy():id()==far:id(),'native selection remains the distant enemy')
  assert(firing(n) and n.target.look_object:id()==near:id(),'respond to a personally visible immediate threat')
  pair[2].pos=V(n.pos.x,3);F.tick(pair,250)
  assert(not firing(n),'a teammate blocks the close firing lane')
  near.dead=true;F.tick(pair,250)
  assert(not F.scheme(n).ev:evaluate() or not (n.target and n.target.look_object and n.target.look_object:id()==near:id()))
end)
case('close_blocker_gets_a_lateral_solution',function(x)
  local pair,n,near=close_pair(x)
  pair[2].pos=V(n.pos.x,3);pair[2].frozen=true
  local start=n:position();local moved,answered=false,false
  for _=1,16 do
    F.tick({n},250)
    if os.getenv('SIM_DEBUG') then print('close',n.pos.x-x,n.pos.z,n.state,F.Q.safe_lane(n,near.pos,F.time()),F.scheme(n).st.close_step,F.scheme(n).st.close_blocked_at,n.enemy and n.enemy:id(),near:id(),roles[n:id()].target_id,roles[n:id()].close_response) end
    moved=moved or n.pos:distance_to_sqr(start)>.5^2
    if moved and firing(n) and n.target.look_object and n.target.look_object:id()==near:id() then answered=true end
    assert(n.pos:distance_to(near.pos)>=start:distance_to(near.pos)-.3,'do not rush closer while clearing a friendly line')
  end
  assert(moved and answered,'step out of the blocked line and resume firing instead of waiting indefinitely')
end)
case('close_response_reloads_empty_weapon',function(x)
  local _,n=close_pair(x)
  local old=object;object={aim1=1}
  local reload=false;n.set_item=function(_,what) reload=what==1 end
  n.ammo[1]=0;F.tick({n},250);object=old
  assert(reload and not firing(n),'the close response must invoke the normal reload chain')
end)
case('close_response_yields_to_native_and_danger',function(x)
  local _,n,near=close_pair(x)
  n.enemy=near
  assert(not F.scheme(n).ev:evaluate(),'native matching the target ends the temporary override')
  n.enemy=nil;n.best_danger=function() return {type=function() return danger_object.grenade end} end
  db.storage[n:id()].danger_flag=true
  assert(not F.scheme(n).ev:evaluate(),'grenade avoidance retains priority')
end)
case('idle_ally_clears_a_stalled_route',function(x)
  local _,men=F.squad('door_queue',x,0,2,1)
  local _,foes=F.enemies(x,40,1);F.engage(men,foes);F.tick(men,250)
  local mover,blocker=men[1],men[2]
  mover.pos,blocker.pos=V(x,0),V(x,1.5)
  local r=roles[blocker:id()];r.role='cover';r.anchor=blocker:level_vertex_id();r.bound_origin=nil;r.leash_center=nil
  local st={};local goal=level.vertex_id(V(x,20))
  nav.route_step(mover,st,goal,F.time(),V(x,0),90^2)
  F.advance(1100);nav.route_step(mover,st,goal,F.time(),V(x,0),90^2)
  assert(r.yield_lane,'a stationary ally receives a yielding step before the entrant gives up')
  local start=blocker:position()
  for _=1,6 do F.tick({blocker},250) end
  assert(blocker.pos:distance_to(start)>=1,'the blocking body actually leaves the route')
end)
case('service_posts_do_not_yield',function(x)
  local _,men=F.squad('service',x,0,2,1)
  local _,foes=F.enemies(x,40,1);F.engage(men,foes);F.tick(men,250)
  men[1].pos,men[2].pos=V(x,0),V(x,1.5)
  local r=roles[men[2]:id()];r.role='hold';r.service_post={anchor=men[2]:level_vertex_id()}
  assert(nav.yield_lane and not nav.yield_lane(men[1],level.vertex_id(V(x,20)),F.time()),'service positions are not traffic-control reserves')
end)
case('marked_point_clears_known_remaining_defenders',function(x)
  local sq,men,home=assault(x,3,1)
  for _,n in ipairs(men) do n.enemy=nil;n.can_see=false end
  home.position=V(x,0)
  local target,foes=F.enemies(x,60,1)
  target.position,target.m_game_vertex_id,target.simulation_spot,target.smart_id=V(x,60),1,'marker',home.id
  SIMBOARD.squads={[sq.id]=sq,[target.id]=target}
  local oldmap,oldgraph,oldroster=level.map_has_object_spot,game_graph,gw_squad_roster
  level.map_has_object_spot=function(id) return id==target.id and 1 or 0 end
  game_graph=function() return {valid_vertex_id=function(_,id) return id==1 end,
    vertex=function() return {level_id=function() return 1 end} end} end
  gw_squad_roster={count=function(s) return #s.members end}
  foes[1].position=function() error('hidden individual position must not be read from a map marker') end
  F.repeat_ticks(men,5)
  for _,n in ipairs(men) do
    assert(F.M.get_role(n:id())=='sweep' and n.pos.z>1,'non-base settlement uses ordered clearing')
    assert(not n.enemy and not n.injected and not firing(n),'clearing grants no magical sight')
  end
  assert(sq.assigned_target_id==home.id and sq.current_action==0)
  level.map_has_object_spot,game_graph,gw_squad_roster=oldmap,oldgraph,oldroster
end)
assert(passed>0,'unknown SIM_SETTLEMENT_CASE')
print('ALL SETTLEMENT CHECKS PASSED ('..passed..' cases)')

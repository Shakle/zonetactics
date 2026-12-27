-- A numerically weaker ordered assault must use a supported door route too.
assert(os.getenv('SIM_SMART_COVER') == '1')
local base = arg[0]:match('^(.*/)') or ''
dofile(base .. 'sim_dynamics.lua')
local F = assert(GW_COMBAT_FIXTURE)
local V = F.vec
local function upvalue(fn, name)
  for i=1,100 do local key,value=debug.getupvalue(fn,i);if not key then break end;if key==name then return value end end
  error('missing upvalue '..name)
end
local roles=upvalue(F.M.get_role,'roles')
F.reset();F.Q.reset();F.native_rays(true)
local x=250000
local id=F.fresh_id()
local home={id=id,is_smart=true,owning_faction='renegade',position=V(x,24),m_game_vertex_id=1,
  props={base=1},name=function() return 'farm' end}
F.smarts[id]=home
local sq,men=F.squad('cautious_farm',x,0,3,0);sq.assigned_target_id=id
local _,foes=F.enemies(x,28,5);F.engage(men,foes)
for _,n in ipairs(men) do n.ammo[1]=300 end
F.walls({{x-8,9.3,x+7,9.3,1.05},{x+9,9.3,x+14,9.3,2.8},
  {x-8,9.3,x-8,34.4,2.8},{x+14,9.3,x+14,34.4,2.8},{x-8,34.4,x+14,34.4,2.8}})
F.routes({x-14,x+20,-5,36})
local crossed,covered,cautious=false,false,false
local started={}
for step=1,120 do
  F.tick(men,250)
  for _,line in ipairs(F.logs()) do if line:find('advances carefully',1,true) then cautious=true end end
  local entrants=0
  for _,n in ipairs(men) do
    local r=roles[n:id()]
    if r and r.entry then
      entrants=entrants+1
      if r.entry.started and not started[r.entry] then
        local confirmed=0
        for _,id in ipairs(r.entry.support or {}) do
          local mate=F.objects[id]
          if id~=n:id() and mate and F.Q.fired_since(mate,F.time()-1400) then confirmed=confirmed+1 end
        end
        assert(confirmed>0,'a gate entrant starts after another rifle has actually fired')
        started[r.entry]=true
      end
    end
    if n.state and n.state:find('fire',1,true) and n.ammo[1]>1 then
      n.ammo[1]=n.ammo[1]-1;covered=true
    end
    if n.pos.z>9.3 and n.pos.x>x-8 and n.pos.x<x+14 then
      assert(n.pos.x>=x+7 and n.pos.x<=x+9.1,'entry must cross the gate instead of the fence')
      crossed=true
    end
  end
  assert(entrants<=2,'the gate keeps at most two pair entrants (R18 entry + entry2)')
  if crossed then break end
end
assert(cautious,'this is an outnumbered assault, not a superior-force test')
assert(covered,'a cautious entry retains firing support')
if not crossed then for _,line in ipairs(F.logs()) do print(line) end; for _,n in ipairs(men) do print(n:name(),n.pos.x-x,n.pos.z,n.state,F.M.get_role(n:id())) end end
assert(crossed,'a cautious assault must not wait forever outside a supported accessible gate')
print('PASS cautious farm assault uses a covered gate route')
-- With no outside firing lane and no protected inner post, the new cautious
-- route must not send an entrant through an exposed opening.
F.reset();F.Q.reset();F.native_rays(true)
id=F.fresh_id()
home={id=id,is_smart=true,owning_faction='renegade',position=V(x,24),m_game_vertex_id=1,
  props={base=1},name=function() return 'uncovered_farm' end}
F.smarts[id]=home
sq,men=F.squad('uncovered_farm',x,0,3,0);sq.assigned_target_id=id
local foes2;_,foes2=F.enemies(x,28,5);F.engage(men,foes2)
F.walls({{x-8,9.3,x+7,9.3,3},{x+9,9.3,x+14,9.3,3},
  {x-8,9.3,x-8,34.4,3},{x+14,9.3,x+14,34.4,3},{x-8,34.4,x+14,34.4,3}})
F.routes({x-14,x+20,-5,36})
for _,n in ipairs(men) do n.ammo[1]=300 end
for step=1,32 do
  F.tick(men,250)
  for _,n in ipairs(men) do
    local r=roles[n:id()]
    assert(not (r and r.entry and r.entry.started),'an exposed unsupported entry must wait')
    assert(not (n.pos.z>9.3 and n.pos.x>x-8 and n.pos.x<x+14),'no unsupported rush through the gate')
  end
end
print('PASS cautious assault waits at an uncovered gate')


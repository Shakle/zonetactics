assert(os.getenv('SIM_SMART_COVER') == '1')
local base=arg[0]:match('^(.*/)') or ''
dofile(base..'sim_dynamics.lua')
local F=assert(GW_COMBAT_FIXTURE)
local fight
for i=1,60 do local n,v=debug.getupvalue(F.M.evaluator_squad_combat.evaluate,i); if not n then break end; if n=='FIGHT' then fight=v; break end end
assert(fight)
local old_id,old_dir,old_pos=level.vertex_id,level.vertex_in_direction,utils.level_vertex_position
if os.getenv('NAV_ONLY') ~= 'stairs' then
-- level_graph::vertex_id selects highest plane <= requested y, or nearest above when none is below.
local ys={[101]=0,[102]=3,[103]=3.4,[104]=6}
local planes=ys
local calls=0
level.vertex_id=function(p)
 calls=calls+1
 local chosen,below
 for id,y in pairs(planes) do if y<=p.y then if not below or y>planes[chosen] then chosen,below=id,true end elseif not below and (not chosen or y<planes[chosen]) then chosen=id end end
 return chosen
end
utils.level_vertex_position=function(id) return vector():set(0,ys[id],0) end
local p=vector():set(0,2.9,0)
assert(fight.nav.snap(p)==102,'snap must choose the nearby upper storey')
assert(fight.nav.around(p,6)==102,'around must choose the nearby upper storey')
p.y=5.8; assert(fight.nav.snap(p)==104,'snap must select the higher storey')
calls=0;p.y=.1; assert(fight.nav.snap(p)==101 and calls==1,'near-floor query keeps native result in one lookup')
calls=0;p.y=0;assert(fight.nav.snap(p)==101 and calls==1,'flat query uses one vertex lookup')
-- The lower node centre is 0, its plane at this X/Z is .30, and a higher plane is .45.
-- Native vertex_id gives the lower node exactly under the point, not the closer centre above.
ys={[101]=0,[102]=.45};planes={[101]=.30,[102]=.45};p.y=.30
assert(level.vertex_id(p)==101 and fight.nav.snap(p)==101,'native plane at the feet must beat a misleading higher centre')
ys={[101]=0,[102]=3};planes=ys;p.y=2.9;calls=0
assert(fight.nav.snap(p)==102 and calls==10,'nearby upper storey uses bounded plane probes')
ys={[101]=0,[102]=3,[103]=3.1};planes=ys;p.y=2.9
assert(fight.nav.nearest_level(p)==102,'binary probes choose the first of two nearby upper planes')
ys={[101]=0,[102]=1.8};planes=ys;p.y=1.7
assert(fight.nav.snap(p)==nil and fight.nav.nearest_level(p)==101,'close layers retain the native result')
ys={[101]=0,[102]=3};planes=ys;p.y=2.6;calls=0
assert(fight.nav.nearest_level(p)==101 and calls==2,'a distant upper plane is not assumed to be the floor')
level.vertex_id,level.vertex_in_direction,utils.level_vertex_position=old_id,old_dir,old_pos
print('PASS stacked floors use closest AI level')
end
if os.getenv('NAV_ONLY') ~= 'floors' then
local nodes={}
local function build(width,slope)
 nodes={}
 for x=0,width-1 do for z=0,5 do local id=1000+x*100+z; nodes[id]={x=x,z=z,y=z*slope} end end
end
local function node(x,z) for id,n in pairs(nodes) do if n.x==x and n.z==z then return id end end end
utils.level_vertex_position=function(id) local n=assert(nodes[id]); return vector():set(n.x,n.y,n.z) end
level.vertex_in_direction=function(id,dir) local n=nodes[id]; return node(n.x+dir.x,n.z+dir.z) or id end
local function reset_stairs() fight.nav.ladders={cells={},count=0,heads={},busy={},own={},kind={},feet={},transit={}} end
build(2,.3);reset_stairs()
for x=0,1 do for z=0,5 do
 local k=fight.nav.ladder(node(x,z))
 assert(k and fight.nav.ladders.kind[k]=='file','two-cell staircase is not a combat post or single-file queue')
end end
build(3,.3);reset_stairs()
assert(not fight.nav.ladder(node(1,3)),'wide slope remains ordinary terrain')
build(2,.05);reset_stairs()
assert(not fight.nav.ladder(node(0,3)),'gentle two-cell slope remains ordinary terrain')
build(2,.3); for _,n in pairs(nodes) do n.y=({0,.3,.6,.45,.9,1.3})[n.z+1] end; reset_stairs()
assert(not fight.nav.ladder(node(0,2)),'wavy two-cell passage is not a flight')
build(2,.3); for x=0,1 do for z=6,20 do nodes[1000+x*100+z]={x=x,z=z,y=z*.3} end end; reset_stairs()
assert(not fight.nav.ladder(node(0,2)) and not fight.nav.ladder(node(1,15)),'long bounded slope is not split into stair flights')
level.vertex_id,level.vertex_in_direction,utils.level_vertex_position=old_id,old_dir,old_pos
print('PASS two-cell stairs and ordinary slopes')
end

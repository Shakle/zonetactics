-- Real hunt and combat modules with a server-squad state transition fixture.
assert(os.getenv('SIM_SMART_COVER')=='1')
local base=arg[0]:match('^(.*/)') or ''
dofile(base..'sim_dynamics.lua')
local F=assert(GW_COMBAT_FIXTURE);local V=F.vec;local x=350000
F.reset();F.Q.reset();F.M.on_game_start();F.routes(nil);F.walls({});F.advance(20000)
local homeid=F.fresh_id();local home={id=homeid,is_smart=true,owning_faction='csky',position=V(x,0),m_game_vertex_id=1,
 name=function()return 'home'end};F.smarts[homeid]=home
local own,men=F.squad('hunter',x,50,1,1,homeid);own.assigned_target_id=homeid;own.current_target_id=homeid
local mate=F.squad('stay',x,0,1,1,homeid);mate.assigned_target_id=homeid;mate.current_target_id=homeid
local enemy,foes=F.enemies(x,100,1);enemy.position=V(x,59);enemy.player_id='renegade';foes[1].lying=true
for _,s in ipairs({own,mate,enemy}) do
 s.registered_in_simultaion=true;s.m_game_vertex_id=1;s.scripted_target=''
 s.get_squad_community=function(self)return self.player_id end
end
local function count(s)return #s.members end
F.board.smarts[homeid]={squads={[own.id]=true,[mate.id]=true},smrt=home}
local known={[own.id]=own,[mate.id]=mate,[enemy.id]=enemy,[homeid]=home}
local H=setmetatable({gw_squad_combat=F.M},{__index=_G})
H.ini_file=function()return {r_bool_ex=function(_,_,_,d)return d end,r_float_ex=function()return nil end}end
H.IsUniqSquad=function()return false end;H.IsLeaderSquad=function()return false end
H.game_graph=function()return {valid_vertex_id=function()return true end,vertex=function()return {level_id=function()return 1 end}end}end
H.gw_squad_roster={count=count};H.sim_tables={ignore={}}
H.sim_offline_control={squads_by_level={[1]={[enemy.id]=true}}};H.SIMBOARD=F.board
H.alife_object=function(id)return known[id]end
H.sim_squad={set_target=function(s,t)s.assigned_target_id=t;s.current_target_id=t;s.current_action=0;return true end}
local script=arg[1]:match('^(.*)/[^/]+$')..'/gw_squad_hunt.script'
local chunk=assert(loadfile(script));setfenv(chunk,H);chunk();H.on_game_start()
_G.gw_squad_hunt=H
H.update(own)
assert(H.active(own.id) and own.assigned_target_id==enemy.id,'real garrison hunt targets squad at 59m')
assert(H.defense_point(own)==home,'the assigned hostile squad does not discard the original home')
local n,w=men[1],foes[1];n.can_see=false
assert(not F.M.wounded_movement_allowed(n,w),'member at 100m cannot be pursued by native or legacy AI')
assert(F.M.wounded_taken(n,w),'native enemy hook excludes the helpless member outside the sector')
F.Q.note_down(w:id(),F.time());F.repeat_ticks(men,20)
assert(n.pos:distance_to(home.position)<=61,'the actual finish role does not pursue the wounded member outside')
print('PASS real garrison hunt preserves defense across native and Lua wounded paths')

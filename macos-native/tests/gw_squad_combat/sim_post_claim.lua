-- A temporary return-fire stop must not steal a teammate's occupied post.
assert(os.getenv('SIM_SMART_COVER')=='1')
local base=arg[0]:match('^(.*/)') or ''
dofile(base..'sim_dynamics.lua')
local F=assert(GW_COMBAT_FIXTURE);F.reset()
local seed=26
local name='D10_everybody_deploys_and_spreads'
for i=1,#name do seed=(seed*131+name:byte(i))%2147483647 end
math.randomseed(seed)
local hid=F.fresh_id()
F.smarts[hid]={id=hid,is_smart=true,owning_faction='csky',props={base=1},position=F.vec(12000,15),m_game_vertex_id=1,name=function() return 'def_pt' end}
local _,def=F.squad('def',12000,15,2,1,hid)
local _,att=F.squad('att',12000,0,4,0)
local _,foes=F.enemies(12000,90,1);F.engage(def,foes);F.engage(att,foes)
local men={}
for _,m in ipairs(def) do m.ammo[1]=300; men[#men+1]=m end
for _,m in ipairs(att) do m.ammo[1]=300; men[#men+1]=m end
for _=1,8 do
 for _,m in ipairs(men) do if m.state and m.state:find('_fire') then m.ammo[1]=m.ammo[1]-1 end end
 F.tick(def,250);F.tick(att,250)
end
local shared,preserved,answered,overlaps=nil,false,false,0
for step=1,120 do
 local previous={}
 for _,m in ipairs(men) do
  local vid=F.scheme(m).st.vid
  if vid and db.used_level_vertex_ids[vid]==m:id() then previous[vid]=m:id() end
 end
 if step==1 then
  local owner=def[1]
  local ovid=F.scheme(owner).st.vid
  local mover
  for _,m in ipairs(att) do if F.M.get_role(m:id())=='move' then mover=m; break end end
  if ovid and mover then
   local opos=utils.level_vertex_position(ovid)
   owner.pos=F.vec(opos.x-0.48,opos.z+0.35)
   mover.pos=F.vec(opos.x+0.48,opos.z-0.35)
   F.callbacks.npc_on_hit_callback(mover,0.1,nil,foes[1],1)
  end
 end
 for _,m in ipairs(men) do if m.state and m.state:find('_fire') then m.ammo[1]=m.ammo[1]-1 end end
 F.tick(def,250);F.tick(att,250)
 for i=1,#men do for j=i+1,#men do
  local a,b=F.scheme(men[i]).st,F.scheme(men[j]).st
  if a.vid and a.vid==b.vid and previous[a.vid] then
   overlaps=overlaps+1
   assert(db.used_level_vertex_ids[a.vid]==previous[a.vid], 'return fire cannot overwrite an occupied post')
   local fi=men[i].state and men[i].state:find('_fire')
   local fj=men[j].state and men[j].state:find('_fire')
   answered=answered or fi~=nil or fj~=nil
   if not shared then
    local owner=previous[a.vid]==men[i]:id() and men[i] or men[j]
    shared={owner=owner,other=owner==men[i] and men[j] or men[i],vid=a.vid}
   end
  end
 end end
 if shared and F.scheme(shared.owner).st.vid==shared.vid and F.scheme(shared.other).st.vid~=shared.vid then
  assert(db.used_level_vertex_ids[shared.vid]==shared.owner:id(), 'departure cannot release the original shooter\'s post')
  preserved=preserved or (shared.owner.state and shared.owner.state:find('_fire')~=nil)
 end
end
assert(overlaps>0 and answered and preserved, 'the scenario must include overlap, return fire and departure')
print('PASS transient shared AI cell preserves its posted owner and return fire')

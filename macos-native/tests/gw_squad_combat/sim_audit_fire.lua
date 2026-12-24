-- Real coordinator/tactics/enemy filters and real loot cancellation in the stateful combat world.
assert(os.getenv('SIM_SMART_COVER')=='1')
local base=arg[0]:match('^(.*/)') or ''
dofile(os.getenv('FIXTURE') or base..'sim_dynamics.lua')
local F=assert(GW_COMBAT_FIXTURE);local M,Q=F.M,F.Q
gw_squad_combat=M
function class(name)
 local env=getfenv(2);local c={};c.__index=c;env[name]=c
 local mt={__call=function(_,...) local o=setmetatable({},c);o:__init(...);return o end}
 setmetatable(c,mt);return function(parent) mt.__index=parent;return c end
end
local scripts=arg[1]:match('^(.*/)') or ''
local function load(name)
 local e=setmetatable({}, {__index=_G});setfenv(assert(loadfile(scripts..name..'.script')),e)();return e
end
sim_tables=sim_tables or {};sim_tables.ignore={}
xr_gulag={get_npc_smart=function() return nil end}
local hour,rain,surge=12,0,false
function device() return {precache_frame=0} end
function alife() return {} end
xr_conditions=xr_conditions or {}
function level.get_time_hours() return hour end
function level.rain_factor() return rain end
xr_conditions.surge_started=function() return surge end
local original_story=get_object_story_id
local ignore=load('xr_combat_ignore');xr_combat_ignore=ignore
local corpse,gather=load('xr_corpse_detection'),load('xr_gather_items')
function empty_table(t) for k in pairs(t) do t[k]=nil end end
xr_logic=xr_logic or {}
local old_pick=xr_logic.pick_section_from_condlist
local serial,passed=200000,0
local sq,men,e,n
local function setup()
 F.reset();serial=serial+1000;hour,rain,surge=12,0,false;get_object_story_id=original_story
 xr_logic.pick_section_from_condlist=old_pick
 sq,men=F.squad('listener',serial,0,2,1)
 local _,foes=F.enemies(serial,120,1);e=foes[1];e.gun_state=12;e.direction=function() return F.vec(0,-1) end
 n=men[1];for _,m in ipairs(men) do m.can_see=false end
end
local function hear(listener,kind,dist,source,pos)
 F.callbacks.npc_on_hear_callback(listener,source or e:id(),kind,dist,1,pos or (kind=='WPN_hit' and listener.pos or e.pos))
end
local function order_to_point()
 local id=F.fresh_id()
 F.smarts[id]={is_smart=true,position=F.vec(serial,130),owning_faction=sq.player_id}
 sq.current_action=0
 sq.current_target_id,sq.assigned_target_id,sq.gw_order_target,sq.gw_order_at=id,id,id,F.time()
end
local function case(name,fn)
 local wanted=os.getenv('SIM_FIRE_CASE');if wanted and not name:find(wanted,1,true) then return end
 setup();fn();passed=passed+1;print('PASS '..name)
end
case('a heard incoming shot alarms the listener and nearby friends without a personal enemy',function()
 local _,near=F.squad('near_friend',serial+20,0,1,1)
 local _,far=F.squad('far_friend',serial+200,0,1,1)
 near[1].can_see=false;far[1].can_see=false
 hear(n,'WPN_shoot',120^2)
 assert(M.combat_active(n) and M.combat_active(men[2]) and M.combat_active(near[1]))
 assert(not M.combat_active(far[1]),'an alarm remains local')
 assert(not n.enemy and not men[2].enemy and not near[1].enemy,'sound is not a fabricated visual observation')
 F.tick(men,250);assert(M.get_role(n:id())=='watch' and n.target.look_position)
end)
case('a distant fight at the defense order destination does not pull the squad into combat',function()
 order_to_point()
 assert(not ignore.is_enemy(n,e,true),'mere presence in the destination area must not interrupt the march')
 n.pos=F.vec(serial,38)
 assert(not ignore.is_enemy(n,e,true),'inside the area but 82 m away: still closing in at march pace')
 n.pos=F.vec(serial,55)
 assert(ignore.is_enemy(n,e,true),'on approach, enemies at the destination become relevant')
 n.pos=F.vec(serial,0);e.pos=F.vec(serial+35,0)
 assert(ignore.is_enemy(n,e,true),'a local threat stays relevant on the way')
end)
case('remote gunfire aimed elsewhere does not halt an ordered reinforcement',function()
 order_to_point()
 e.pos=F.vec(serial,70);e.direction=function() return F.vec(1,0) end
 hear(n,'WPN_shoot',70^2)
 F.tick(men,250)
 assert(not M.combat_active(n) and not M.get_role(n:id()),'a distant shot aimed elsewhere gives no sector order')
end)
case('a separate squad taking fire does not halt an ordered reinforcement',function()
 order_to_point()
 local _,defenders=F.squad('defenders_near_destination',serial,65,1,1)
 F.callbacks.npc_on_hit_callback(defenders[1],.1,nil,e,3)
 F.tick(men,250)
 assert(not M.combat_active(n) and not n.enemy,'a separate fight is not incoming fire on the marching squad')
end)
case('incoming fire still overrides a distant PDA march',function()
 order_to_point()
 -- 2026-11-10: a burst in the squad's direction from 120 m only alerts it (it marches on, weapons ready); the
 -- shooter becomes its enemy when his fire is real: within aimed_fire_dist, a near impact or a hit
 hear(n,'WPN_shoot',120^2)
 assert(M.combat_active(n) and not ignore.is_enemy(n,e,true) and not M.get_role(n:id()))
 e.pos=F.vec(serial,75)
 hear(n,'WPN_shoot',75^2)
 assert(M.combat_active(n) and M.combat_active(men[2]) and ignore.is_enemy(n,e,true))
 local _,foes=F.enemies(serial,170,1)
 hear(men[2],'WPN_hit',4,foes[1]:id(),men[2].pos)
 assert(M.under_fire_from(n,foes[1]) and M.player_order_active(n),'the group can respond without losing the order')
end)
case('an aimed shot alerts a squadmate who got no individual sound event',function()
 db.OnlineStalkers={n:id()}
 hear(n,'WPN_shoot',120^2)
 assert(M.combat_active(men[2]),'incoming fire must put the whole squad on alert')
 assert(M.last_combat_at(sq)==F.time() and not men[2].enemy)
end)
case('aimed fire starts a response before any impact or native enemy',function()
 e.pos=F.vec(serial,48)
 db.OnlineStalkers={n:id()}
 men[2].can_see=true
 for _,m in ipairs(men) do m.make_object_visible_somewhen=function() end end
 hear(n,'WPN_shoot',48^2)
 F.tick(men,250)
 assert(M.fighting_now(men[2]) and not men[2].enemy,'a witness can engage an aimed shooter before the first impact')
 local fired=false
 for _=1,12 do
  F.tick(men,250)
  if men[2].state and men[2].state:find('_fire',1,true) then fired=true;break end
 end
 assert(fired,'the role orders a real response to the observed shooter')
end)
case('a directional alarm only watches until a shot can be located',function()
 for _=1,9 do
  hear(n,'WPN_shoot',120^2)
  F.tick(men,1250)
  for _,m in ipairs(men) do
   assert(M.get_role(m:id())=='watch' and not m.enemy,'a renewed alarm uses the sound sector without granting sight')
  end
 end
 F.advance(35000)
 F.tick(men,250)
 assert(not M.get_role(n:id()) and not M.under_fire_from(n,e),'the alarm expires when the shooter falls silent')
end)
case('fighters take a defensive watch while the native target is still pending',function()
 for _,m in ipairs(men) do m.make_object_visible_somewhen=function(self,who) self.pending_enemy=who end end
 hear(n,'WPN_hit',4)
 F.tick(men,250)
 for _,m in ipairs(men) do
  assert(m.pending_enemy==e and not m.enemy)
  assert(M.get_role(m:id())=='watch' and m.target.look_position,'a pending target cannot leave a fighter in alife')
 end
end)
case('a squad can return fire on a visible attacker before native target assignment',function()
 e.pos=F.vec(serial,45)
 men[2].can_see=true
 for _,m in ipairs(men) do m.make_object_visible_somewhen=function() end end
 hear(n,'WPN_hit',4)
 F.tick(men,250)
 assert(M.fighting_now(men[2]) and not men[2].enemy,'visual contact under fire must start a combat role')
 local fired=false
 for _=1,16 do
  F.tick(men,250)
  if men[2].state and men[2].state:find('_fire',1,true) then fired=true;break end
 end
 assert(fired and not men[2].enemy,'the tactical role orders fire with a clear line')
end)
case('a visible hostile shooter outside the point gets an immediate response from nearby defenders',function()
 local home=F.fresh_id();F.smarts[home]={is_smart=true,position=F.vec(serial,0)}
 sq.smart_id=home;e.pos=F.vec(serial,140)
 n.see=function() return true end;men[2].see=function() return true end
 assert(M.task_ignores(n,e) and not ignore.is_enemy(n,e,true))
 hear(n,'WPN_shoot',140^2)
 assert(n.enemy==e and men[2].enemy==e and not M.task_ignores(n,e))
end)
case('night and rain do not turn a known incoming shooter into a harmless stranger',function()
 hour=23;rain=.7
 assert(not ignore.is_enemy(n,e,true))
 -- 2026-11-10: a burst from 120 m in the dark is an alarm, not a known shooter; from 78 m (beyond the 75 m night
 -- limit, inside aimed_fire_dist) it is fire at the squad
 hear(n,'WPN_shoot',120^2)
 assert(not ignore.is_enemy(n,e,true) and M.combat_active(n))
 e.pos=F.vec(serial,78)
 assert(not ignore.is_enemy(n,e,true))
 hear(n,'WPN_shoot',78^2)
 assert(ignore.is_enemy(n,e,true) and ignore.is_enemy(men[2],e,true))
 assert(M.combat_active(n) and M.combat_active(men[2]))
end)
case('near hostile impacts trigger danger before any loss of health',function()
 hour=23;e.pos=F.vec(serial,160)
 assert(not ignore.is_enemy(n,e,true))
 hear(n,'WPN_hit',4)
 assert(n.health==1 and M.combat_active(n) and M.combat_active(men[2]))
 assert(n.enemy==e and men[2].enemy==e and ignore.is_enemy(n,e,true))
end)
case('the whole attacked point pauses peaceful work even before native enemy memory updates',function()
 local home=F.fresh_id();F.smarts[home]={is_smart=true,position=F.vec(serial,0)}
 sq.smart_id=home
 local _,rest=F.squad('same_point',serial-120,0,1,1,home)
 rest[1].can_see=false;rest[1].make_object_visible_somewhen=function() error('out-of-earshot target must not be injected') end
 n.make_object_visible_somewhen=function(self,who) self.pending_enemy=who end
 hear(n,'WPN_hit',4)
 assert(not n.enemy and M.combat_active(n) and M.combat_active(rest[1]))
end)
case('a long-range hit warns nearby friends despite the victim reveal radius',function()
 e.pos=F.vec(serial,160);hour=23
 F.callbacks.npc_on_hit_callback(n,.1,nil,e,3)
 assert(M.combat_active(men[2]) and men[2].enemy==e and not M.task_ignores(men[2],e))
end)
case('finishing a fallen friend from the neighbouring point warns nearby witnesses',function()
 e.pos=F.vec(serial,160);hour=23;n.dead=true;n.lying=true
 F.callbacks.npc_on_death_callback(n,e)
 assert(men[2].enemy==e and M.combat_active(men[2]) and ignore.is_enemy(men[2],e,true))
end)
case('a sound alert cannot throttle away the subsequent real killing shot',function()
 hear(n,'WPN_shoot',120^2);assert(not men[2].enemy)
 n.dead=true;F.callbacks.npc_on_death_callback(n,e)
 assert(men[2].enemy==e)
end)
case('sound alarm cancels the real corpse evaluator and its reserved body',function()
 local id=F.fresh_id();local st={selected_corpse_id=id,__stimer=F.time()-20000,memory={id},vertex_id=9}
 db.storage[id]={corpse_already_selected=n:id()};db.storage[n:id()].corpse_detection=st
 hear(n,'WPN_shoot',120^2)
 local ev=setmetatable({object=n,a=st},{__index=corpse.evaluator_corpse})
 assert(not ev:evaluate() and not st.selected_corpse_id and not st.__stimer and #st.memory==0)
 assert(not db.storage[id].corpse_already_selected)
end)
case('an already running body search and its transfer callback yield to shared gunfire',function()
 local id=F.fresh_id();local st={selected_corpse_id=id,__stimer=F.time()-20000,memory={id},vertex_id=9}
 db.storage[id]={corpse_already_selected=men[2]:id()};db.storage[men[2]:id()].corpse_detection=st
 hear(n,'WPN_shoot',120^2)
 local act=setmetatable({object=men[2],a=st},{__index=corpse.action_search_corpse})
 act:execute();assert(not st.selected_corpse_id and not st.__stimer)
 st.selected_corpse_id=id;st.__stimer=F.time()-20000;db.storage[id].corpse_already_selected=men[2]:id()
 corpse.get_all_from_corpse(men[2]);assert(not st.selected_corpse_id and not db.storage[id].corpse_already_selected)
end)
case('item pickup actions and direct item transfers also stop on the shared alarm',function()
 local st={selected_id=F.fresh_id(),__stimer=F.time()-20000,stage=2,vid=9}
 db.storage[men[2]:id()].gather_items=st;hear(n,'WPN_shoot',120^2)
 local act=setmetatable({object=men[2],st=st},{__index=gather.act_gather_itm})
 act:execute();assert(not st.selected_id and not st.__stimer and st.stage==0)
 st.selected_id=99999;gather.gather_item(men[2]);assert(not st.selected_id)
end)
case('friends, reloads and unresolved sources do not cause an alarm',function()
 hear(n,'WPN_shoot',4,men[2]:id(),men[2].pos)
 e.gun_state=14;hear(n,'WPN_shoot',120^2);e.gun_state=12
 hear(n,'WPN_hit',4,65530,n.pos)
 assert(not M.combat_active(n) and not M.combat_active(men[2]) and not n.enemy)
end)
case('a close hostile shot aimed elsewhere still warns without creating suppression',function()
 e.pos=F.vec(serial,50);e.direction=function() return F.vec(1,0) end
 hear(n,'WPN_shoot',50^2)
 assert(M.combat_active(n) and M.combat_active(men[2]) and Q.pressure(n:id(),F.time())==0)
 assert(not n.enemy and not men[2].enemy)
 if M.last_combat_at then assert(M.last_combat_at(sq)==0) end
end)
case('an in-flight hostile bullet remains dangerous while its shooter reloads',function()
 e.gun_state=14;hear(n,'WPN_hit',4);assert(n.enemy==e and M.combat_active(men[2]))
end)
case('a quiet interval releases the alarm and its defensive distance exception',function()
 hour=23;hear(n,'WPN_hit',4);n.enemy=nil;men[2].enemy=nil
 F.advance(16000)
 assert(not M.combat_active(n) and not M.combat_active(men[2]) and not M.under_fire_from(n,e))
 assert(not ignore.is_enemy(n,e,true))
end)
case('the hard maximum combat range is preserved under incoming fire',function()
 e.pos=F.vec(serial,240);hear(n,'WPN_hit',4)
 assert(M.combat_active(n) and not ignore.is_enemy(n,e,true) and not n.enemy)
end)
case('explicit scripted combat restrictions still prevent target injection',function()
 db.storage[n:id()].overrides={combat_ignore={condlist='deny_shooter'}}
 xr_logic.pick_section_from_condlist=function(a,b,cond) if cond=='deny_shooter' then return 'true' end;return nil end
 hear(n,'WPN_hit',4)
 assert(M.combat_active(n) and not ignore.is_enemy(n,e,true) and not n.enemy)
end)
case('an incoming-fire tactical role still honors an explicit combat restriction',function()
 e.pos=F.vec(serial,45)
 for _,m in ipairs(men) do
  m.can_see=true
  db.storage[m:id()].overrides={combat_ignore={condlist='deny_shooter'}}
 end
 xr_logic.pick_section_from_condlist=function(_,_,cond) return cond=='deny_shooter' and 'true' or nil end
 hear(n,'WPN_hit',4)
 F.tick(men,250)
 for _,m in ipairs(men) do assert(not m.enemy and not M.fighting_now(m)) end
end)
case('native fight does not override a squadmates explicit combat restriction',function()
 e.pos=F.vec(serial,35)
 n.enemy=e
 for _,m in ipairs(men) do m.can_see=true end
 db.storage[men[2]:id()].overrides={combat_ignore={condlist='deny_shooter'}}
 xr_logic.pick_section_from_condlist=function(_,_,cond) return cond=='deny_shooter' and 'true' or nil end
 assert(not ignore.is_enemy(men[2],e,true))
 F.tick(men,250)
 assert(M.fighting_now(n),'the eligible fighter still fights')
 assert(not M.fighting_now(men[2]),'a teammate\'s native enemy cannot bypass an explicit restriction')
end)
case('native target is still subject to an explicit script ban',function()
 e.pos=F.vec(serial,35);n.enemy=e;n.can_see=true
 db.storage[n:id()].overrides={combat_ignore={condlist='deny_shooter'}}
 xr_logic.pick_section_from_condlist=function(_,_,cond) return cond=='deny_shooter' and 'true' or nil end
 F.tick(men,250)
 assert(not M.fighting_now(n),'a dynamically banned native enemy is not used by a script role')
end)
case('scripted restriction also rejects a native actor target',function()
 e._id=0;db.actor=e;e.pos=F.vec(serial,20);n.enemy=e;n.can_see=true
 db.storage[n:id()].overrides={combat_ignore={condlist='deny_shooter'}}
 xr_logic.pick_section_from_condlist=function(_,_,cond) return cond=='deny_shooter' and 'true' or nil end
 F.tick(men,250)
 assert(not M.fighting_now(n),'a native actor does not bypass an explicit ban')
end)
case('story distance and surge restrictions still apply to known shooters',function()
 hour=23;hear(n,'WPN_hit',4);n.enemy=nil
 get_object_story_id=function(id) return id==n:id() and 'story_guard' or nil end
 assert(not ignore.is_enemy(n,e,true))
 get_object_story_id=original_story;surge=true;assert(not ignore.is_enemy(n,e,true))
end)
case('destroyed shooters cannot lend their defensive exception to a recycled ID',function()
 hear(n,'WPN_hit',4);assert(M.under_fire_from(n,e))
 F.callbacks.npc_on_net_destroy(e);n.enemy=nil;men[2].enemy=nil
 assert(not M.under_fire_from(n,e) and not M.under_fire_from(men[2],e))
end)
case('invalid distances and unrelated sound kinds cannot create danger',function()
 for _,dist in ipairs({-1,math.huge,0/0}) do hear(n,'WPN_shoot',dist) end
 hear(n,'WPN_empty',4);hear(n,'WPN_hit',10^2)
 assert(not M.combat_active(n) and not M.combat_active(men[2]))
end)
assert(passed>0,'unknown SIM_FIRE_CASE')
print('ALL HOSTILE FIRE CHECKS PASSED ('..passed..' cases)')

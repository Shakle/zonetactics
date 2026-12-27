-- Real wounded/meet/dialog actions, including healing and inventory transfer. No game is launched.
local scripts=assert(arg[1]);local graph=assert(arg[2]);local selected=os.getenv('SIM_DIALOG_CASE')
math.mod=math.fmod
local T,serial,created,transferred,stat=100000,100,0,0,0
function time_global() return T end
function printf() end
function super() end
function class(name)
 local env=getfenv(2);local c={};c.__index=c;env[name]=c
 local mt={__call=function(_,...) local o=setmetatable({},c);o:__init(...);return o end}
 setmetatable(c,mt);return function(base) mt.__index=base;return c end
end
property_evaluator={};action_base={initialize=function() end,execute=function() end,finalize=function() end}
xr_actions_id={animpoint_action=10};game_object={enemy=2,neutral=1,friend=0}
function character_community(n) return n.community end
function IsStalker(n) return true end
function device() return {precache_frame=0} end
state_mgr={set_state=function(n,s) n.state=s end,is_npc_in_combat=function() return false end}
xr_sound={set_sound_play=function() end}
xr_abuse={enable_abuse=function() end,disable_abuse=function() end}
xr_help_wounded={is_under_help_wounded=function() return false end}
gw_squad_combat={wounded_health=function() return 30 end}
news_manager={relocate_item=function() end}
xr_statistic={inc_counter=function(key) assert(key=='help_wounded');stat=stat+1 end}
xr_logic={pick_section_from_condlist=function(_,_,s) return s end}
utils={to_str=tostring,parse_syn_data=function() return {} end,is_ammo=function() return false end}
function utils.load_var(n,k) return n.vars[k] end
function utils.save_var(n,k,v) n.vars[k]=v end
function utils.parse_data(n,s)
 local out={}
 for dist,value in s:gmatch('(%d+)|([^|]+)') do
  local state,sound=value:match('^([^@]+)@(.+)$')
  out[#out+1]={dist=tonumber(dist),state=state or value,sound=sound}
 end
 return out
end
local function load(name)
 local env=setmetatable({}, {__index=_G});setfenv(assert(loadfile(scripts..'/'..name..'.script')),env)();return env
end
xr_wounded=load('xr_wounded');xr_meet=load('xr_meet');dialogs=load('dialogs')
local W,M,D=xr_wounded,xr_meet,dialogs
local N={};N.__index=N
function N:id() return self._id end
function N:alive() return self.health>0 end
function N:object(name) return self.items[name] end
function N:position() return {distance_to=function() return 2 end} end
function N:level_vertex_id() return 1 end
function N:game_vertex_id() return 1 end
function N:see() return false end
function N:best_enemy() return nil end
function N:critically_wounded() return false end
function N:in_smart_cover() return false end
function N:set_start_dialog(id) self.start=id end
function N:restore_default_start_dialog() self.start=self.default;self.restores=(self.restores or 0)+1 end
function N:set_desired_position() end
function N:set_desired_direction() end
function N:set_health_ex(value) self.health=value end
function N:movement_enabled(value) self.can_move=value end
function N:disable_trade() self.can_trade=false end
function N:enable_trade() self.can_trade=true end
function N:disable_talk() self.can_talk=false end
function N:enable_talk() self.can_talk=true end
function N:is_talk_enabled() return self.can_talk end
function N:is_talking() return self.talking==true end
function N:stop_talk() self.talking=false end
function N:wounded(value) self.lying=value end
function N:allow_break_talk_dialog() end
function N:set_tip_text() end
function N:relation() return self.relation_value or game_object.friend end
function N:set_relation(value) self.relation_value=value end
function N:run_talk_dialog() error('unexpected forced conversation') end
function N:transfer_item(item,other)
 assert(item);self.items[item.section]=nil;other.items[item.section]=item;item.owner=other
 transferred=transferred+1
end
local objects={}
local function item(owner,section)
 serial=serial+1;local id=serial
 local it={section=section,owner=owner,id=function() return id end}
 owner.items[section]=it;objects[id]=it;return it
end
function alife_object(id) return objects[id] end
function alife_release(it) it.owner.items[it.section]=nil;objects[it:id()]=nil end
function alife() return {create=function(_,section,p,lv,gv,id)
 created=created+1;return item(assert(objects[id]),section)
end} end
local actor,n,w,a,meet
local function setup(role)
 serial=serial+1
 actor=setmetatable({_id=0,health=1,psy_health=1,items={},vars={},community='stalker'},N)
 n=setmetatable({_id=serial,health=.1,psy_health=1,items={},vars={},community='stalker',
  default=role..'_greeting',start=role..'_greeting'},N)
 objects={[0]=actor,[serial]=n};created,transferred,stat=0,0,0
 db={actor=actor,storage={[n:id()]={}}}
 w={};W.init_wounded(n,{},nil,w,'wounded');w.wound_manager=W.Cwound_manager(n,w)
 db.storage[n:id()].wounded=w;w.wound_manager:update()
 a=W.action_wounded('wounded',w);a.object=n
 local st={allow_break='true',meet_dialog=role..'_meet',use='true',use_text='nil',abuse='false',trade_enable='true',reset_distance=20}
 meet=M.Cmeet_manager(n,st);db.storage[n:id()].meet={meet_manager=meet}
 return n
end
local passed=0
local function case(name,fn)
 if selected and not name:find(selected,1,true) then return end
 setup('trader');fn();passed=passed+1;print('PASS '..name)
end
local function start_wound()
 a:initialize();M.process_npc_usability(n)
 assert(n.start=='gw_help_wounded_dialog' and n.can_talk and n.lying and not n.can_move and not n.can_trade)
end
case('trader, mechanic, guide and ordinary fighter get a medkit greeting while wounded',function()
 for _,role in ipairs({'trader','mechanic','guide','fighter'}) do setup(role);start_wound() end
end)
case('a real meet update cannot overwrite the wound greeting',function()
 meet:update();assert(n.start=='gw_help_wounded_dialog')
 a:initialize();meet.a.meet_dialog='another_service_greeting';meet:update()
 assert(n.start=='gw_help_wounded_dialog' and not actor.talking)
end)
case('a saved NPC already lying wounded gets the help greeting without action initialize',function()
 n.lying=true;M.process_npc_usability(n)
 assert(n.start=='gw_help_wounded_dialog' and n.can_talk)
end)
case('all three player medkit types transfer exactly one item and heal through the real wound manager',function()
 for _,kind in ipairs({'medkit','medkit_army','medkit_scientic'}) do
  setup('mechanic');item(actor,kind);start_wound()
  assert(D.actor_have_medkit(actor,n));n.talking=true;actor.talking=true
  D.transfer_medkit(actor,n);D.break_dialog(actor,n)
  assert(not actor:object(kind) and transferred==1 and created==1 and stat==1)
  assert(not actor.talking and not n.talking and n.health==.1)
  a:execute();assert(n.health==1 and not n:object('medkit_script'))
  w.wound_manager:update();a:finalize();M.process_npc_usability(n)
  assert(not n.lying and n.can_move and n.can_trade and n.start=='mechanic_meet')
  assert(not utils.load_var(n,'gw_wounded_start_dialog'))
 end
end)
case('without a player medkit there is a refusal and no free healing',function()
 item(n,'medkit');start_wound()
 assert(not D.actor_have_medkit(actor,n) and D.actor_hasnt_medkit(actor,n))
 D.break_dialog(actor,n);a:execute()
 assert(n.health==.1 and created==0 and transferred==0 and stat==0)
end)
case('one of several player medkits is consumed per rescue',function()
 for _,kind in ipairs({'medkit','medkit_army','medkit_scientic'}) do item(actor,kind) end
 start_wound();D.transfer_medkit(actor,n);a:execute()
 assert(transferred==1 and not actor:object('medkit') and actor:object('medkit_army') and actor:object('medkit_scientic'))
end)
case('a stale autoheal tick at the wound timeout cannot revive a corpse',function()
 start_wound()
 w.autoheal,w.use_medkit=true,true
 a:execute()
 assert(n.vars.begin_wounded==T and n.health==.1)
 local medkit=item(n,'medkit')
 T=T+90001
 n.health=-1
 a:execute()
 assert(n.health==-1 and n:object('medkit')==medkit,'late autoheal cannot revive a corpse or consume its kit')
end)
case('the direct wound manager heal also rejects a dead NPC',function()
 local medkit=item(n,'medkit')
 W.unlock_medkit(n)
 n.health=-1
 W.eat_medkit(n)
 assert(n.health==-1 and n:object('medkit')==medkit,'a queued medkit cannot resurrect a killed NPC')
end)
case('the autoheal timeout still heals a living wounded NPC',function()
 start_wound()
 w.autoheal,w.use_medkit=true,true
 a:execute()
 T=T+90001
 a:execute()
 -- Without a medkit in inventory, xr_wounded raises health to 0.45 (above wounded threshold) and clears begin_wounded.
 assert(n.health>=0.45 and not n.vars.begin_wounded)
 -- With a medkit in inventory, autoheal consumes it and restores full health (1.0).
 n.health=.1;w.wound_manager:update();start_wound()
 local mk=item(n,'medkit')
 w.autoheal,w.use_medkit=true,true
 a:execute()
 T=T+90001
 a:execute()
 assert(n.health==1 and not n.vars.begin_wounded and n:object('medkit')==nil and mk~=nil)
end)
case('custom scripted wound greeting retains priority over the generic medkit greeting',function()
 w.help_start_dialog='quest_wounded_dialog';a:initialize();meet:update();M.process_npc_usability(n)
 assert(n.start=='quest_wounded_dialog')
end)
case('explicitly disabled speech and zombies do not gain access to a conversation',function()
 w.enable_talk=false;a:initialize();M.process_npc_usability(n);assert(not n.can_talk and n.start==n.default)
 setup('fighter');n.community='zombied';M.process_npc_usability(n);assert(not n.can_talk)
end)
case('hostile wounded NPCs remain untalkable unless surrendered to the player',function()
 n.relation_value=game_object.enemy;a:initialize();M.process_npc_usability(n);assert(not n.can_talk)
 db.storage[n:id()].victim_surrender=0;M.process_npc_usability(n);assert(n.can_talk and n.start=='gw_help_wounded_dialog')
end)
case('default service greeting is restored even without a meet manager',function()
 db.storage[n:id()].meet=nil;start_wound();a:finalize()
 assert(n.start=='trader_greeting' and not utils.load_var(n,'gw_wounded_start_dialog'))
end)
case('a configured meet greeting is restored immediately and re-evaluated after healing',function()
 n.health=1;w.wound_manager:update();meet:update();assert(n.start=='trader_meet')
 n.health=.1;w.wound_manager:update();start_wound();a:finalize();assert(n.start=='trader_meet')
 n.health=1;w.wound_manager:update();meet.a.meet_dialog='new_service_greeting';M.process_npc_usability(n)
 assert(n.start=='new_service_greeting')
end)
case('a meet condition that disappears while wounded restores the profile greeting',function()
 n.health=1;w.wound_manager:update();meet:update();assert(n.start=='trader_meet')
 n.health=.1;w.wound_manager:update();start_wound()
 meet.a.meet_dialog='no_longer_available'
 local old=xr_logic.pick_section_from_condlist
 xr_logic.pick_section_from_condlist=function(a,b,c) if c~='no_longer_available' then return old(a,b,c) end end
 n.health=1;w.wound_manager:update();a:finalize();M.process_npc_usability(n)
 xr_logic.pick_section_from_condlist=old
 assert(n.start=='trader_greeting')
end)
case('removing a configured meet while wounded does not restore its stale greeting',function()
 n.health=1;w.wound_manager:update();meet:update();n.health=.1;w.wound_manager:update();start_wound()
 meet.a.meet_dialog=nil;n.health=1;w.wound_manager:update();a:finalize()
 assert(n.start=='trader_greeting')
end)
case('a persisted override is removed if the NPC recovered offline before loading',function()
 n.start='gw_help_wounded_dialog';n.vars.gw_wounded_start_dialog=n.start
 n.health=1;w.wound_manager:update();db.storage[n:id()].meet=nil
 M.process_npc_usability(n)
 assert(n.start=='trader_greeting' and not n.vars.gw_wounded_start_dialog)
end)
case('a healthy service NPC keeps its existing meeting and trade behavior',function()
 n.health=1;w.wound_manager:update();M.process_npc_usability(n)
 assert(n.start=='trader_meet' and n.can_talk and n.can_trade and not n.vars.gw_wounded_start_dialog)
end)
case('a brief fall with healthy HP does not replace the service greeting',function()
 n.health=.8;w.wound_manager:update();M.process_npc_usability(n)
 assert(n.start=='trader_meet' and not D.is_wounded(actor,n))
end)
case('the real dialog graph gates the medkit action and provides an always available exit',function()
 local f=assert(io.open(graph,'rb'));local xml=f:read('*a');f:close()
 local block=assert(xml:match('<dialog id="gw_help_wounded_dialog".-</dialog>'))
 assert(block:find('<precondition>dialogs.is_wounded</precondition>',1,true))
 local give=assert(block:match('<phrase id="1">(.-)</phrase>'))
 assert(give:find('dialogs.actor_have_medkit',1,true) and give:find('dialogs.transfer_medkit',1,true) and give:find('dialogs.break_dialog',1,true))
 local leave=assert(block:match('<phrase id="2">(.-)</phrase>'))
 assert(not leave:find('<precondition>',1,true) and leave:find('dialogs.break_dialog',1,true))
end)
assert(passed>0,'unknown SIM_DIALOG_CASE')
print('ALL WOUNDED DIALOG CHECKS PASSED ('..passed..' cases)')

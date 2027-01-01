-- A booked wounded must not wait for a helper who cannot come. Run in the root of this repository
function class(name) return function() local c={};c.__index=c;_G[name]=c end end
property_evaluator,action_base={},{execute=function() end,finalize=function() end,initialize=function() end}
function ini_file() return {r_bool_ex=function() return true end,r_float_ex=function() return 2 end} end
alun_utils={collect_sections=function() return {} end}
xr_danger={has_danger=function() return false end}
gw_squad_combat={fighting_now=function() return false end,squad_fighting=function() return false end}
game_object={enemy=2,level_path=1};MAX_COUNT_ID_SIZE=65535;MAX_U32_TYPE_SIZE=4294967295
local now=1000;function time_global() return now end
function alife() return {} end
function alife_object(id) return {id=id} end
function IsStalker() return true end
function IsWounded(o) return o.wounded==true end
local function point(x) return {x=x,y=0,z=0,distance_to_sqr=function(self,p) return (self.x-p.x)^2 end} end
level={vertex_id=function(p) return p.x end}
utils={vector_copy_by_val=function(v) return point(v.x) end,level_vertex_position=function(v) return point(v) end,
 send_to_nearest_accessible_vertex=function(_,v) return v end}
state_mgr={get_state=function() return 'idle' end,set_state=function() end}
local function man(id,x,wounded) return {id=function() return id end,alive=function() return true end,wounded=wounded,x=x,
 get_visual_name=function() return 'm' end,best_enemy=function() end,relation=function() return 0 end,health=1,
 position=function(self) return point(self.x) end,level_vertex_id=function(self) return self.x end,
 accessible=function() return true end,path_type=function() return 1 end,set_dest_level_vertex_id=function() end} end
db={storage={},OnlineStalkers={1,2,3}}
local near,far,hurt=man(1,5),man(3,12),man(2,0,true)
assert(loadfile(arg[1] or "gamedata/scripts/xr_help_wounded.script"))()
local function evaluator(o) local a={help_wounded_enabled=true};db.storage[o:id()]={object=o,help_wounded=a}
 return setmetatable({object=o,a=a},{__index=evaluator_wounded_exist}) end
local function run(e) local r; for _=1,4 do r=e:evaluate(); if r then return true end end return false end
local function start() db.storage={}; db.storage[2]={object=hurt,wounded={not_for_help=false}}; return evaluator(near),evaluator(far) end
local bad=0
local function check(name,ok) print((ok and 'PASS ' or 'FAIL ')..name); if not ok then bad=bad+1 end end
local function owner() return db.storage[2].wounded_already_selected end

local n,f=start(); db.storage[1].active_scheme='camper'
check('a guard on a post does not book the wounded',not run(n) and owner()==nil)
check('another man books him at once',run(f) and owner()==3)

n,f=start(); assert(run(n) and owner()==1)
now=now+4000; check('a fresh booking is respected',not run(f) and owner()==1 and run(n))
now=now+5000; check('an unused booking goes to another man',run(f) and owner()==3)
check('the first helper lets go and keeps off the booking of the other',not run(n) and owner()==3)

n,f=start(); assert(run(n)); now=now+9000
check('the helper gives up by himself',not n:evaluate() and owner()==nil)
check('and does not book the same man again at once',not run(n) and owner()==nil)
now=now+12001; check('later he may try again',run(n) and owner()==1)

n,f=start(); assert(run(n)); local act=setmetatable({object=near,a=n.a},{__index=action_help_wounded})
for _=1,20 do now=now+1000; near.x=near.x+1; act:execute(); near.x=5 + (_%3) end
check('a helper who is on the way keeps the booking however long it takes',run(n) and not run(f) and owner()==1)

n,f=start(); assert(run(n)); db.storage[1].active_scheme='camper'
check('a helper put on a post lets go',not n:evaluate() and owner()==nil)
os.exit(bad==0 and 0 or 1)

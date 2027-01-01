-- The hints of the PDA map: the actual text builders of GW with simulated ALife objects.
-- Run in the root of this repository: luajit tests/addon/test_pda.lua <scripts and configs of GW>/ [rus|eng]
local base=assert(arg[1],"give the folder with scripts/ and configs/ of GW, with a slash at the end")
local function read(p) local f=assert(io.open(p)); local s=f:read("*a"); f:close(); return s end
local strings={}
for _,root in ipairs({base,"gamedata/"}) do
 local path=root.."configs/text/"..(arg[2] or "rus").."/"..(root==base and "st_sim.xml" or "st_ztx.xml")
 for k,v in read(path):gmatch('<string id="([^"]+)">%s*<text>(.-)</text>') do strings[k]=v end
end
function GetString(k) return strings[k] or k end
gs=GetString; strformat=string.format
local function part(file,a,b)
 local src=read(base.."scripts/"..file..".script")
 local i=assert(src:find(a,1,true))
 return src:sub(i,assert(src:find(b,i+1,true))-1)
end
local function provider(file,fn,stop)
 local env=setmetatable({},{__index=_G})
 setfenv(assert(loadstring(part(file,"function get_simulation_info(",stop))),env)()
 setfenv(assert(loadstring(part(file,"function "..fn.."(","\nend").."\nend")),env)()
 return env[fn]
end
local point=provider("sim_smart","smart_spot_hint","function rerender_smart_icons")
local unit=provider("sim_squad","squad_spot_hint","-- The lazy hint of a squad spot")
local smart={id=1,owning_faction="a",props={base=0,camp=0,lair=0},am_i_reached=function(_,s) return s.arrived end}
local objs={[1]=smart}; local board={}; local meta={}
SIMBOARD={smarts={[1]={squads=board}}}
db={actor={},storage={}}
function alife_object(id) return objs[id] end
function alife() return {actor=function() return {community=function() return "a" end} end} end
function IsSmart(o) return o==smart end
function IsSquad(o) return o and o.squad_members end
function IsUniqSquad(o) return o.service end
function IsWounded(o) return o.wounded end
function IsStalker() return true end
function npc_count() return 2 end
function get_squad_count_without_unique() return 7 end
function isBase() return false end
isResource=isBase
function isTerritory() return true end
sim_brain={actor_faction="a"}
sim_smart={spawn_limit_of=function() return 3 end}
sim_garrison_pack={get_meta_entries=function() return meta end,is_combat_meta_entry=function(e) return not e.service end}
utils={smart_title=function() return "Village" end,get_smart_type_name=function() return "resource" end}
game_relations={get_factions_community=function() return 3000 end}
ui_mm_faction_editor={GetName=function(f) return f end}
function get_fresh_squad(s) return s end
function get_follow_target() end
function alife_object_of(_,id) return objs[id] end
function squad_relation_text() return "friend" end
sim_offline_control={get_squad_power=function() end}
gm_actor_hunter={hunters_squads={}}
local function squad(id,team,action)
 local s={id=id,smart_id=1,assigned_target_id=1,registered_in_simultaion=true,current_action=action,
 get_squad_community=function() return team end,commander_id=function() return id*10 end,npc_count=function() return 2 end,
 squad_members=function() local i=id*10-1; return function() i=i+1;if i<=id*10+1 then return {id=i} end end end}
 for j=id*10,id*10+1 do
  local p={distance_to_sqr=function() return j==id*10 and 0 or 5000 end}
  objs[j]={alive=function() return true end,group_id=id,position=p,character_name=function() return "Wolf" end}
  db.storage[j]={object={alive=function() return true end,position=function() return p end,wounded=j==id*10+1}}
 end
 objs[id]=s; board[id]=true; return s
end
local ctx={gw_squad_roster=dofile("gamedata/scripts/ztx/gw_squad_roster.script")(_G),
 gw_squad_reports={status=function() return "ready" end},gw_squad_refill={status=function() return "1:30" end}}
local flags={reports=true,refill=true}
local map,group=dofile("gamedata/scripts/ztx/pda.script")(ctx,flags)
local function check(t,k,v) assert(t:find(assert(strings["st_ztx_map_"..k])..": "..v,1,true),t) end
local function show(t) print((t:gsub("\\n","\n"))) end
local function hint() return map(point(1),1) end
check(hint(),"free",3)
local a=squad(2,"a",1); a.online=true
local b=squad(3,"a",0); squad(4,"b",0)
squad(5,"a",1).service=true; squad(6,"a",1).assigned_target_id=9
board[7]=true; squad(8,"a",1).__gw_released=true
meta={{npc_count=3},{npc_count=1,service=true},{npc_count=0}}
local t=hint(); show(t)
check(t,"squads","2/3"); check(t,"fighters",5); check(t,"service",2); check(t,"over",1)
check(t,"moving",2); check(t,"own",1); assert(not t:find(gs("st_sim_smart_squad_count"),1,true))
b.arrived=true; check(hint(),"squads","3/3")
smart.owning_faction="none"; check(hint(),"moving",1)
smart.owning_faction="b"; check(hint(),"over",1)
t=group(unit(2),2); show(t); check(t,"near","1/2"); check(t,"wounded",1)
assert(t:find("ready",1,true) and t:find("1:30",1,true) and not t:find("\n",1,true))
flags.reports=false; flags.refill=false
assert(not group(unit(2),2):find("ready",1,true))
assert(not group("gone",7) and not map("",7))
print("PASS PDA")
local nl="\\n"
local time=map(point(1)..gs("st_sim_smart_attack_squad_timer").." 1.25"..nl..gs("st_sim_smart_def_squad_timer").." -2.01"..nl,1)
check(time,"attack","2 "..gs("st_ztx_map_minutes")); check(time,"def",gs("st_ztx_map_wait"))
print("PASS timers")

-- The addon next to GW's native module gw_npc: the tables of the schemes, the corpse bookings, the sounds, the gates.
-- Run in the root of this repository; the argument is npc_storage_bridge.script of GW
local function read(p) local f = assert(io.open(p,"rb")) local s = f:read("*a") f:close() return (s:gsub("\r\n","\n")) end
local function cut(s, a, b) local i = assert(s:find(a,1,true),a) return s:sub(i,assert(s:find(b,i+1,true),b)-1) end
local S = "gamedata/scripts/"

-- 1. the tables of the schemes: the real bridge of the game with an engine that only notes what it gets
local bridge_env = setmetatable({},{__index=_G})
local engine, KEYS = {}, {"danger_flag","active_scheme","danger.danger_time","danger.danger_result","meet.use","meet.gtfo","facer.target_id","facer.check_time",
  "post_combat_wait.timer","wounded.wound_state"}
bridge_env._gw_internal = {npc_storage={keys=function() return KEYS end, acquire=function() end, release=function() end,
  handle=function() return 1 end, set=function(id,k,v) engine[k] = v end}}
local function utf(s) return s end
setfenv(assert(loadstring(utf(read(assert(arg[1],"give npc_storage_bridge.script of GW"))))),bridge_env)()
local own = setmetatable({},{__index=_G})
setfenv(assert(loadstring(read(S.."zone_tactics_extra_own.script"))),own)()
local st = bridge_env.install(5,{})
st.facer = {} st.wounded = {} st.danger = {}
local facer = st.facer
facer.check_time = 10 facer.plain = 1
assert(engine["facer.check_time"] == 10 and getmetatable(facer).npc_storage_id == 5, "the bridge shows a table by itself")
assert(own.keep(st,"facer") == facer and st.facer == facer)
assert(engine["facer.check_time"] == nil, "what was copied is cleared")
assert(facer.check_time == 10 and st.facer.plain == 1)
facer.check_time = 20 st.facer.target_id = 7 facer.check_time = nil facer.plain = nil
assert(facer.target_id == 7 and facer.check_time == nil and facer.plain == nil and engine["facer.target_id"] == nil)
-- the rule of the engine (WriteLua): a table whose metatable has no raw "backing" is not written by a module
assert(getmetatable(facer) and rawget(getmetatable(facer),"backing") == nil)
assert(own.keep(st,"facer") == facer and facer.target_id == 7, "the second call changes nothing")
assert(own.keep(st,"meet") == nil)
st.wounded.wound_state = "nil" st.danger_flag = true
assert(engine["wounded.wound_state"] == "nil" and engine.danger_flag == true, "the rest is shown as before")
-- an engine without the bridge
local plain = {danger={x=1}} own.keep(plain,"danger") plain.danger.y = 2 assert(plain.danger.x == 1 and plain.danger.y == 2)
print("PASS the tables of our schemes are out of reach of the module")

-- 2. the corpse of a dead booker
local corpses = read(S.."xr_corpse_detection.script")
local db = {storage={[7]={corpse_already_selected=5},[8]={corpse_already_selected=6},
  [5]={corpse_detection={selected_corpse_id=7,state=1,vertex_id=3}},[6]={corpse_detection={selected_corpse_id=7}}}}
local rel = setfenv(assert(loadstring(cut(corpses,"function release_corpse_booking(","function get_all_from_corpse(").."\nreturn release_corpse_booking")),
  setmetatable({db=db,utils={debug=function() end}},{__index=_G}))()
rel(6,"died") assert(db.storage[7].corpse_already_selected == 5, "another NPC's booking stays") assert(not db.storage[6].corpse_detection.selected_corpse_id)
rel(5,"died") assert(not db.storage[7].corpse_already_selected and not db.storage[5].corpse_detection.selected_corpse_id)
rel(5) rel(99) rel(nil)
print("PASS the corpse booked by a dead or offline NPC is free")

-- 3. sounds: one answer, ours
local danger = read(S.."xr_danger.script")
local mode, armed, now, reports = 1, {}, 0, 0
local api = {has=function() return true end, call=function(n) if n == "gw_npc.script_danger_armed" then reports = reports+1 return end return mode end}
local e = setmetatable({time_global=function() return now end, arm_script_danger=function(n,t,w) armed[#armed+1] = w or "none" end, plugins=api},{__index=_G})
e._G = e
local arm, report = setfenv(assert(loadstring(cut(danger,"-- True while gw_npc arms","function has_danger(npc)").."\nreturn set_script_danger, native_arm_report")),e)()
arm(1,7000,3,{}) assert(#armed == 0) arm(1,7000) assert(#armed == 1, "an effect of the game without an author works")
report(1,3) assert(reports == 0)
now, mode = 1, 0 arm(1,7000,3,{}) assert(#armed == 2)
now, mode = 2, 2 arm(1,7000,3,{}) assert(#armed == 3) report(1,3) assert(reports == 1)
now = 3 e.plugins = nil arm(1,7000,3,{}) assert(#armed == 4) report(1,3) assert(reports == 1)
print("PASS the sounds are answered once")

-- 4. the gates of the wounds
local wounds = read(S.."xr_wounded.script")
local we = setmetatable({db={storage={[1]={wounded={hp_state={{dist=30},{dist=10}},psy_state={{dist=20}},hp_fight={{dist=45}}}},
  [2]={wounded={hp_state={},psy_state={}}},[3]={wounded={}},[4]={}}}},{__index=_G})
local gate = setfenv(assert(loadstring(wounds:sub((assert(wounds:find("function native_gate(",1,true)))).."\nreturn native_gate")),we)()
local function npc(i) return {id=function() return i end} end
assert(gate(npc(1),"hp") == 51 and gate(npc(1),"psy") == 20 and gate(npc(2),"hp") == false and gate(npc(3),"hp") == nil and gate(npc(4),"hp") == nil)
print("PASS the gates of the wounds")

-- 5. no name of an evaluator that the module would take
local taken = {"wounded","can_fight","danger","script_danger","evaluator_combat_enemy","eva_npc_vs_box","eva_dont_shoot","facer","eva_gather_itm",
  "corpse_exist","eval_turn_on_campfire","meet_contact","reached_task_location","reach_task_location","camper_end","wounded_exist","eva_kill_wounded"}
for _, f in ipairs({"xr_wounded","xr_danger","axr_npc_vs_box","rx_ff","xrs_facer","xr_gather_items","xr_corpse_detection","axr_turn_on_campfire",
  "xr_meet","xr_reach_task","xr_camper","xr_help_wounded","xrs_kill_wounded","post_combat_idle","xr_animpoint"}) do
  local t = read(S..f..".script"):gsub("%-%-[^\n]*","")
  for _, n in ipairs(taken) do
    assert(not t:find('add_evaluator%([^\n]*"'..n..'"') and not t:find('add_action%([^\n]*"'..n..'"'), f..": "..n)
  end
end
print("PASS the names")

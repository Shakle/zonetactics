-- Remnants at a point and "arrived" state (2026-11-15). Runs the real gw_squad_hunt.script and the real
-- sim_squad.squad_update / holds_post.
-- The player's words: "пришли на вражескую точку и прогуливаются ... когда я нажал атаковать конкретно врага, они
-- начали действовать как надо"; "стоит возле заправки, направлен на её захват и не захватывает".
local base = (arg[1] or "gamedata/scripts"):gsub("/$", "") .. "/"
local logs, objects, callbacks, board = {}, {}, {}, {}
function printf(fmt, ...) logs[#logs + 1] = string.format(fmt, ...) end
function IsSmart(o) return type(o) == "table" and o.kind == "smart" end
function IsSquad(o) return type(o) == "table" and o.kind == "squad" and not o.released end
function IsUniqSquad(s) return s.unique == true end
function IsLeaderSquad(s) return s.leader == true end
function alife_object(id) return objects[id] end
MAX_COUNT_ID_SIZE = 65535
local now = 100000
function time_global() return now end
sim_brain = {actor_faction = "csky"}
sim_offline_control = {ocs_power_table = {}, specified_power_add = {}, squads_by_level = {[1] = {}},
  squad_on_update = function() end, calculate_squad_power = function() end}
sim_tables = {registered_squads = {csky = {}, greh = {}}, factions = {}, ignore = {}}
utils = {get_smart_type_name = function(s) return s.smart_type end, debug = function() end}
GetString = function(s) return s end
function RegisterScriptCallback(name, f) callbacks[name] = callbacks[name] or {}; table.insert(callbacks[name], f) end
function SendScriptCallback() end
SIMBOARD = {smarts = board, squads = {}, setup_squad_and_group = function() end}
game_graph = function()
  return {valid_vertex_id = function() return true end,
    vertex = function(_, id) return {level_id = function() return 1 end} end}
end
game_relations = {is_factions_enemies = function(a, b) return a ~= "none" and b ~= "none" and a ~= b end}
game = {get_game_time = function() return {} end}
simulation_objects = {get_sim_obj_registry = function() return {objects = objects} end}
gw_squad_roster = {count = function(s) return s.count end}
sim_smart = {already_captured_smarts = {}}
axr_companions = {companion_squads = {}}
gm_actor_hunter = {isHuntersSquad = function() return false end, hunters_squads = {}}
local combat_at, gathering, cancelled = {}, {}, {}
gw_squad_combat = {
  last_combat_at = function(s) return combat_at[s.id] or 0 end,
  gathering = function(s) return gathering[s.id] == true end,
  cancel_sector_watch = function(s) cancelled[s.id] = (cancelled[s.id] or 0) + 1 end}
local reports = {}
gw_squad_reports = {order = function(s, t) reports[#reports + 1] = {s.id, t.id} end}
local settings = {}
ini_file = function()
  return {r_bool_ex = function(_, _, key, default) if settings[key] ~= nil then return settings[key] end return default end,
    r_float_ex = function(_, _, key) return settings[key] end}
end
local vec = {}; vec.__index = vec
function vec:distance_to_sqr(o) local dx, dz = self.x - o.x, self.z - o.z; return dx * dx + dz * dz end
function vec:distance_to(o) return math.sqrt(self:distance_to_sqr(o)) end
local function at(x, z) return setmetatable({x = x, y = 0, z = z or 0}, vec) end

local function loadscript(path)
  local env = setmetatable({}, {__index = _G})
  local fn = assert(loadfile(path)); setfenv(fn, env); fn(); return env
end
sim_squad_scripted = {sim_squad_scripted = {}}
sim_squad = loadscript(assert(arg[2]))
gw_squad_hunt = loadscript(base .. "gw_squad_hunt.script")
gw_squad_hunt.on_game_start()

local serial = 100
local function point(x, owner, props)
  serial = serial + 1
  local p = {kind = "smart", id = serial, owning_faction = owner or "none", position = at(x), m_game_vertex_id = serial,
    arrive_dist = 26, npc_info = {}, props = props or {}, smart_type = "point"}
  function p:name() return "point_" .. self.id end
  function p:am_i_reached(squad) return squad.position:distance_to_sqr(self.position) <= self.arrive_dist ^ 2 end
  function p:on_after_reach(squad) squad.current_target_id = self.id end
  function p:on_reach_target(squad)
    for _, b in pairs(board) do b.squads[squad.id] = nil end
    board[self.id].squads[squad.id] = squad; squad.smart_id = self.id
  end
  objects[p.id] = p; board[p.id] = {squads = {}, smrt = p}
  return p
end
local function squad(faction, x, target, action, count)
  serial = serial + 10
  local s = {kind = "squad", id = serial, faction = faction, position = at(x), m_game_vertex_id = serial, online = true,
    registered_in_simultaion = true, current_action = action or 0, count = count or 5, scripted_target = "",
    smart_id = target and target.id, current_target_id = target and target.id, assigned_target_id = target and target.id,
    members = {serial + 1, serial + 2}}
  function s:name() return faction .. "_sim_squad_advanced" .. self.id end
  function s:section_name() return faction .. "_sim_squad_advanced" end
  function s:get_squad_community() return self.faction end
  function s:npc_count() return self.count end
  function s:commander_id() return self.members[1] end
  function s:squad_members()
    local i = 0
    return function() i = i + 1; if self.members[i] then return {id = self.members[i]} end end
  end
  function s:assign_smart() end
  function s:reset_follow_logic() sim_squad.followers[self.id] = nil; self.follow_reset = (self.follow_reset or 0) + 1 end
  function s:setRandomTarget() self.random_target = true end
  -- a squad as a target: the follower leaves its point (sim_squad_scripted:on_reach_target)
  function s:on_reach_target(other)
    for _, b in pairs(board) do b.squads[other.id] = nil end
    other.smart_id = nil
    if other.id ~= self.id and not game_relations.is_factions_enemies(other.faction, self.faction) then
      sim_squad.followers[other.id] = self.id
    end
  end
  objects[s.id] = s; SIMBOARD.squads[s.id] = s; sim_offline_control.squads_by_level[1][s.id] = true
  sim_tables.registered_squads[faction][s.id] = {}
  if target then board[target.id].squads[s.id] = s end
  return s
end
local function logged(needle)
  for _, line in ipairs(logs) do if line:find(needle, 1, true) then return true end end
  return false
end
local function tick(s, ms) now = now + (ms or 3100); gw_squad_hunt.update(s); if not s.released then sim_squad.squad_update(s) end end
local passed = 0
local failures=0
local function case(name, fn) local ok,err=pcall(fn); if ok then passed=passed+1; print("PASS "..name) else failures=failures+1; print("FAIL "..name..": "..tostring(err)) end end


local native_events={}
event_bus={subscribe=function(name,callback) native_events[name]=callback;return name end,unsubscribe=function(name) native_events[name]=nil end}
sim_squad.initializeSpawnProps = function() end
sim_squad.on_game_start()
local save,load=callbacks.save_state[1],callbacks.load_state[1]
-- gw_squad_hunt registers first, so find sim_squad's callbacks by latest registration.
save=callbacks.save_state[#callbacks.save_state]; load=callbacks.load_state[#callbacks.load_state]
local function tick_update(s) sim_squad.squad_update(s) end
local live=true
sim_smart.hostile_squad_at_point=function(s,f,r) assert(r==22500); return live end
case("jobless assault does not hold post, but valid offlevel entry does",function()
 local p=point(0,'greh');local s=squad('csky',70,p,0);p.npc_info[s.members[1]]={};tick_update(s);assert(not sim_squad.holds_post(s,p));p.npc_info[s.members[1]].job={section='x'};assert(not sim_squad.holds_post(s,p));s.gw_assault_smart=nil;assert(sim_squad.holds_post(s,p));p.npc_info[s.members[1]].job=nil;assert(not sim_squad.holds_post(s,p));p.npc_info[s.members[1]].gw_saved_job_section='logic@old';assert(sim_squad.holds_post(s,p))
end)
case("old jobless registration is not a post; arrival remains geometric",function()
 local p=point(950,'none');local s=squad('csky',1020,p,0);p.npc_info[s.members[1]]={};live=true;tick_update(s);assert(s.current_action==0);s.position=at(950);live=false;tick_update(s);assert(s.current_action==1)
end)
case("hostile then neutral or captured remains assault until threat ends",function()
 local p=point(1000,'greh');local s=squad('csky',1000,p,0);live=true;tick_update(s);assert(s.current_action==0);p.owning_faction='none';tick_update(s);assert(s.current_action==0);p.owning_faction='csky';tick_update(s);assert(s.current_action==0);live=false;now=now+1001;tick_update(s);assert(s.current_action==1 and not s.gw_assault_smart)
end)
case("friendly defenders keep posts during attack",function()
 local p=point(2000,'csky');local s=squad('csky',2070,p,0);p.npc_info[s.members[1]]={job={}};live=true;tick_update(s);assert(s.current_action==1)
end)
case("repeated player order keeps a defender on post",function()
 local p=point(2500,'csky');local s=squad('csky',2570,p,0);p.npc_info[s.members[1]]={job={}};s.gw_order_target=p.id;live=true;tick_update(s);assert(s.current_action==1 and not s.gw_assault_smart)
end)
case("neutral explicit order with nearby enemies counts as assault",function()
 local p=point(3000,'none');local s=squad('csky',3000,p,0);s.gw_order_target=p.id;live=true;tick_update(s);assert(s.current_action==0 and s.gw_assault_smart==p.id)
end)
case("assault marker survives owner flip and load",function()
 local p=point(4000,'greh');local s=squad('csky',4000,p,0);live=true;tick_update(s);local data={};save(data);s.gw_assault_smart=nil;p.owning_faction='none';load(data);tick_update(s);assert(s.current_action==0 and s.gw_assault_smart==p.id)
end)
case("presence is cached per faction and clears after one second",function()
 local p=point(9000,'greh');local s=squad('csky',9000,p,0);tick_update(s);p.owning_faction='none';local calls=0;sim_smart.hostile_squad_at_point=function() calls=calls+1;return live end;live=true;for i=1,10 do tick_update(s) end;assert(calls==1 and s.current_action==0);live=false;now=now+1001;tick_update(s);assert(calls==2 and s.current_action==1);sim_smart.hostile_squad_at_point=function()return live end
end)
case("new player order is not overwritten by pending saved order",function()
 local a,b=point(10000,'csky'),point(11000,'csky');local s=squad('csky',10080,a,0);sim_squad.set_target(s,a.id,true);local data={};save(data);s.gw_order_target=nil;s.gw_order_at=nil;s.current_action=nil;load(data);s.current_action=0;sim_squad.set_target(s,b.id,true);local previous=gw_squad_hunt;gw_squad_hunt=nil;local ctl=sim_squad.squad_control;sim_squad.squad_control=function()end;sim_squad.squad_on_update(s);sim_squad.squad_control=ctl;gw_squad_hunt=previous;assert(s.gw_order_target==b.id)
end)
case("orders and assaults survive when squad is absent from board",function()
 local p=point(12000,'greh');local s=squad('csky',12000,p,0);sim_squad.set_target(s,p.id,true);tick_update(s);assert(s.gw_assault_smart==p.id);SIMBOARD.squads[s.id]=nil;local data={};save(data);assert(data.gw_player_orders[s.id] and data.gw_pending_assaults[s.id]);s.gw_order_target=nil;s.gw_assault_smart=nil;load(data);p.owning_faction='none';tick_update(s);sim_squad.restore_player_order(s);assert(s.gw_assault_smart==p.id and s.gw_order_target==p.id)
end)
case("loaded assault waits for server readiness, then clears",function()
 local p=point(13000,'greh');local s=squad('csky',13000,p,0);tick_update(s);local data={};save(data);s.gw_assault_smart=nil;p.owning_faction='none';live=false;load(data);tick_update(s);assert(s.current_action==0);for _,f in ipairs(callbacks.actor_on_first_update or {}) do pcall(f) end;now=now+10001;tick_update(s);assert(s.current_action==1)
end)
case("restored attack waits for full server registration and finds unindexed enemy",function()
 local p=point(21000,'greh');local s=squad('csky',21000,p,0);local other=point(21000,'greh');local enemy=squad('greh',21020,other,1,3)
 tick_update(s);local data={};save(data);s.gw_assault_smart=nil;p.owning_faction='none';live=false;SIMBOARD.squads[enemy.id]=nil;sim_offline_control.squads_by_level[1][enemy.id]=nil
 load(data);now=now+11000;tick_update(s);assert(s.current_action==0,'false completion before server registration')
 for _,f in ipairs(callbacks.actor_on_first_update or {}) do pcall(f) end
 tick_update(s);assert(s.current_action==0,'enemy exists outside partial presence indices')
 enemy.count=0;now=now+1001;tick_update(s);assert(s.current_action==1,'cleared enemy should allow arrival')
end)
case("restored attack resumes after registration confirms area is clear",function()
 local p=point(22000,'greh');local s=squad('csky',22000,p,0);tick_update(s);local data={};save(data);s.gw_assault_smart=nil;p.owning_faction='none';live=false;load(data)
 for _,f in ipairs(callbacks.actor_on_first_update or {}) do pcall(f) end
 tick_update(s);assert(s.current_action==1,'server registry confirms clear without arbitrary delay')
end)
case("native after-load event releases clear assault without actor update",function()
 local p=point(23000,'greh');local s=squad('csky',23000,p,0);tick_update(s);local data={};save(data);s.gw_assault_smart=nil;p.owning_faction='none';live=false;load(data);tick_update(s);assert(s.current_action==0)
 assert(native_events.alife_on_after_load,'after-load native event is subscribed');native_events.alife_on_after_load();tick_update(s);assert(s.current_action==1,'native completion event must release confirmed clear area')
end)
case("restored assault detects board enemy without saved faction index",function()
 local p=point(24000,'greh');local s=squad('csky',24000,p,0);local q=point(24000,'greh');local enemy=squad('greh',24020,q,1,2);sim_tables.registered_squads.greh[enemy.id]=nil;sim_offline_control.squads_by_level[1][enemy.id]=nil
 tick_update(s);local data={};save(data);s.gw_assault_smart=nil;p.owning_faction='none';live=false;load(data);native_events.alife_on_after_load();tick_update(s);assert(s.current_action==0,'board-only enemy should prevent settling');enemy.count=0;now=now+1001;tick_update(s);assert(s.current_action==1)
end)
case("missing presence API does not retain restored attack indefinitely",function()
 local p=point(25000,'greh');local s=squad('csky',25000,p,0);tick_update(s);local data={};save(data);s.gw_assault_smart=nil;p.owning_faction='none';load(data);native_events.alife_on_after_load();local prev=sim_smart.hostile_squad_at_point;sim_smart.hostile_squad_at_point=nil;tick_update(s);assert(s.current_action==0);now=now+10001;tick_update(s);assert(s.current_action==1);sim_smart.hostile_squad_at_point=prev
end)
case("new automatic assault does not inherit prior load readiness",function()
 local old=point(26000,'greh');local new=point(26000,'greh');local s=squad('csky',26000,old,0);tick_update(s);local data={};save(data);s.gw_assault_smart=nil;load(data);sim_squad.holds_post(s,old)
 assert(sim_squad.set_target(s,new.id));tick_update(s);assert(s.current_action==0);new.owning_faction='none';live=false;tick_update(s);assert(s.current_action==1,'a new order must not inherit old load readiness')
end)
case("order age survives repeated saves and clock reset",function()
 local p=point(5000,'csky');local s=squad('csky',5100,p,0);sim_squad.set_target(s,p.id,true);now=now+100000;local data={};save(data);s.gw_order_target=nil;s.gw_order_at=nil;now=20;load(data);sim_squad.restore_player_order(s);assert(s.gw_order_target==p.id and now-s.gw_order_at==100000);now=now+50000;local data2={};save(data2);s.gw_order_target=nil;s.gw_order_at=nil;now=30;load(data2);sim_squad.restore_player_order(s);assert(s.gw_order_target==p.id and now-s.gw_order_at==150000)
end)
case("order waits for load and pending saves retain elapsed time",function()
 local p=point(7000,'csky');local s=squad('csky',7100,p,0);sim_squad.set_target(s,p.id,true);now=now+10000;local data={};save(data);s.gw_order_target=nil;s.gw_order_at=nil;s.current_action=nil;now=10;load(data);assert(not s.gw_order_target);now=now+5000;local data2={};save(data2);now=20;load(data2);s.current_action=0;local prev_hunt=gw_squad_hunt; gw_squad_hunt=nil; local prev_control=sim_squad.squad_control; sim_squad.squad_control=function() end; sim_squad.squad_on_update(s); sim_squad.squad_control=prev_control; gw_squad_hunt=prev_hunt; assert(s.gw_order_target==p.id and now-s.gw_order_at==15000)
end)
case("jobless attacker does not become post before first update on load",function()
 local p=point(8000,'greh');local s=squad('csky',8070,p,0);p.npc_info[s.members[1]]={};tick_update(s);local data={};save(data);s.gw_assault_smart=nil;load(data);assert(not sim_squad.holds_post(s,p))
end)
case("expired order is not resurrected",function()
 local p=point(6000,'csky');local s=squad('csky',6100,p,0);sim_squad.set_target(s,p.id,true);now=now+600001;local data={};save(data);s.gw_order_target=nil;s.gw_order_at=nil;now=50;load(data);assert(s.gw_order_target==nil)
end)

case("bug1: neighboring-smart enemy at 101m does not block lair capture, while assigned or <45m enemy does", function()
 sim_tables.registered_squads.bandit = sim_tables.registered_squads.bandit or {}
 -- Load real hostile_squad_at_point behavior in isolated env to verify exact distance/smart-ownership semantics
 local env_s = setmetatable({
   gw_location_pack_data = {uniqueSmarts = {}, prioritySmarts = {}},
   smart_terrain = {se_smart_terrain = {}},
   sim_levels = {level_information = {}},
   sim_smart_capture = {capture_dist = 1500},
   sim_offline_control = sim_offline_control,
   gw_squad_roster = gw_squad_roster,
   game_graph = game_graph,
   game_relations = game_relations,
   alife_object = alife_object,
   SIMBOARD = SIMBOARD,
   IsSquad = IsSquad,
   IsSmart = IsSmart,
   ini_file = function() return {r_float_ex = function() return nil end, r_bool_ex = function() return false end, r_string_ex = function() return "" end, line_exist = function() return false end, r_line = function() return false end} end,
   utils = {get_smart_type_name = function() return "lair" end, debug = function() end},
   alun_utils = {collect_section = function() return {} end},
   sim_tables = sim_tables,
 }, {__index = _G})
 assert(loadfile(base .. "sim_smart.script"))
 local fn = assert(loadfile(base .. "sim_smart.script")); setfenv(fn, env_s); fn()
 local prev_hostile = sim_smart.hostile_squad_at_point
 sim_smart.hostile_squad_at_point = env_s.hostile_squad_at_point

 local forest = point(30000, 'csky'); local neighbor = point(30101, 'bandit')
 local atk = squad('csky', 30000, forest, 0)
 atk.gw_order_target = forest.id; atk.gw_assault_smart = forest.id
 local bandit_neighbor = squad('bandit', 30101, neighbor, 1, 4) -- stationed on neighbor 101m away
 now = now + 1500
 tick_update(atk)
 assert(atk.current_action == 1 and atk.gw_assault_smart == nil,
   'captured forest_lair must transition to current_action=1 despite enemy stationed 101m away on neighbor smart')

 -- Reinforcement ordered to defend captured forest_lair also settles at current_action=1
 local def = squad('csky', 30000, forest, 0)
 def.gw_order_target = forest.id
 tick_update(def)
 assert(def.current_action == 1 and def.gw_assault_smart == nil,
   'pda:defence reinforcement must settle on forest_lair (current_action=1)')

 -- Stationed enemy defending forest_lair at 110m MUST block settling until cleared,
 -- whereas an unarrived marching enemy at 110m (action=0) does not deadlock arrival.
 local lair_marching = squad('bandit', 30110, forest, 0, 2)
 local atk2 = squad('csky', 30000, forest, 0)
 atk2.gw_order_target = forest.id
 now = now + 1500
 tick_update(atk2)
 assert(atk2.current_action == 1 and atk2.gw_assault_smart == nil,
   'unarrived distant marching enemy at 110m must not block settling')
 lair_marching.count = 0

 local lair_defender = squad('bandit', 30110, forest, 1, 2)
 local atk3 = squad('csky', 30000, forest, 0)
 atk3.gw_order_target = forest.id
 now = now + 1500
 tick_update(atk3)
 assert(atk3.current_action == 0 and atk3.gw_assault_smart == forest.id,
   'stationed defender belonging to forest_lair at 110m must keep assault active')
 lair_defender.count = 0

 -- Unrelated enemy walking within <= 45m of forest_lair also keeps assault active
 local encroacher = squad('bandit', 30030, neighbor, 0, 2)
 now = now + 1500
 tick_update(atk3)
 assert(atk3.current_action == 0, 'enemy encroaching within 45m must keep assault active')
 encroacher.count = 0; now = now + 1500; tick_update(atk3)
 assert(atk3.current_action == 1, 'clearing encroacher allows settling')
 sim_smart.hostile_squad_at_point = prev_hostile
end)

case("bug1: PDA simulation info keeps hunted point Pos and human-readable target during gw_squad_hunt", function()
 sim_tables.registered_squads.bandit = sim_tables.registered_squads.bandit or {}
 local forest = point(40000, 'bandit'); function forest:name() return 'gar_smart_terrain_forest_lair' end
 local atk = squad('csky', 40010, forest, 0)
 local bandit = squad('bandit', 40050, forest, 1, 2)
 function bandit:name() return 'bandit_sim_squad_novadvan999' end
 db = {actor = {}, storage = {}}
 is_squad_monster = {}
 IsStalker = function() return false end
 strformat = strformat or function(fmt, ...) local args = {...}; local i = 0; return (fmt:gsub("%%s", function() i = i + 1; return tostring(args[i] or "") end)) end
 game_relations.get_factions_community = game_relations.get_factions_community or function() return 1000 end
 ui_mm_faction_editor = {GetName = function(f) return f == 'bandit' and 'Бандиты' or 'Чистое Небо' end}
 alife = function() return {level_name = function() return 'Свалка' end, actor = function() return {community = function() return 'csky' end} end} end
 gw_squad_roster.count = function(s) return s.count, 0, s.count end
 gw_squad_reports = gw_squad_reports or {}; gw_squad_reports.status = function() return nil end
 gw_squad_refill = {status = function() return nil end}
 local info_pre = sim_squad.get_simulation_info(atk)
 assert(info_pre:find('st_sim_squad_pos: gar_smart_terrain_forest_lair', 1, true), 'before hunt smart_id shows forest_lair: ' .. info_pre)
 tick(atk, 15000)
 assert(gw_squad_hunt.active(atk.id) and atk.smart_id == nil and atk.current_target_id == bandit.id)
 local info_hunt = sim_squad.get_simulation_info(atk)
 assert(info_hunt:find('st_sim_squad_pos: gar_smart_terrain_forest_lair', 1, true), 'during hunt Pos must show forest_lair instead of blank: ' .. info_hunt)
 assert(info_hunt:find('gar_smart_terrain_forest_lair (Бандиты)', 1, true) and not info_hunt:find('bandit_sim_squad_novadvan999', 1, true),
   'during hunt Target must show point+faction instead of raw squad section: ' .. info_hunt)
 gw_squad_roster.count = function(s) return s.count end
end)

print("TOTAL "..passed.." PASS / "..failures.." FAIL")
os.exit(failures==0 and 0 or 1)

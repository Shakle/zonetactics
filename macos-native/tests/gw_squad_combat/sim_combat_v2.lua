-- Radio messages are exercised by test_squad_reports; these fixtures isolate tactical/map decisions.
gw_squad_reports={gather=function() end,attack=function() end,order=function() end,
 captured=function() return false end,status=function() return nil end}
-- Offline harness v3 for gamedata/scripts/gw_squad_combat.script: engine API stubs (walls for rays, water on the
-- AI map) + scenarios for the in-game feedback.
local script_path = arg[1]
math.randomseed(tonumber(os.getenv("SIM_SEED")) or 42)

local T = 100000
function time_global() return T end

-- vectors -------------------------------------------------------------------------------------------------------
local V = {}
V.__index = V
function vector() return setmetatable({x = 0, y = 0, z = 0}, V) end
function V:set(a, b, c)
  if type(a) == "table" then self.x, self.y, self.z = a.x, a.y, a.z else self.x, self.y, self.z = a, b, c end
  return self
end
function V:sub(a, b) self.x, self.y, self.z = a.x - b.x, a.y - b.y, a.z - b.z; return self end
function V:magnitude() return math.sqrt(self.x ^ 2 + self.y ^ 2 + self.z ^ 2) end
function V:normalize() local m = self:magnitude(); self.x, self.y, self.z = self.x / m, self.y / m, self.z / m; return self end
function V:distance_to_sqr(v) return (self.x - v.x) ^ 2 + (self.y - v.y) ^ 2 + (self.z - v.z) ^ 2 end
function V:distance_to(v) return math.sqrt(self:distance_to_sqr(v)) end
local function vec(x, z) return vector():set(x, 0, z) end
function vector_rotate_y(v, angle)
  angle = angle * 0.017453292519943295
  local c, s = math.cos(angle), math.sin(angle)
  return vector():set(v.x * c - v.z * s, v.y, v.x * s + v.z * c)
end

-- world: walls {x1, z1, x2, z2, h} block rays below h and the AI map; water {x1, z1, x2, z2} holes in the AI map
MAX_U32_TYPE_SIZE = 4294967295
local walls, water = {}, {}
local function vid_of(p) return (math.floor(p.x + 0.5) + 5000) * 10000 + (math.floor(p.z + 0.5) + 5000) end
local function pos_of(vid) return vec(math.floor(vid / 10000) - 5000, vid % 10000 - 5000) end
local function seg_t(ax, az, bx, bz, cx, cz, dx, dz)
  -- t on a->b where it crosses c->d, or nil
  local rx, rz, sx, sz = bx - ax, bz - az, dx - cx, dz - cz
  local den = rx * sz - rz * sx
  if math.abs(den) < 1e-9 then return nil end
  local t = ((cx - ax) * sz - (cz - az) * sx) / den
  local u = ((cx - ax) * rz - (cz - az) * rx) / den
  if t > 0 and t < 1 and u >= 0 and u <= 1 then return t end
  return nil
end
local function in_water(x, z)
  for _, w in ipairs(water) do
    if x >= w[1] and x <= w[3] and z >= w[2] and z <= w[4] then return true end
  end
  return false
end
local function walkable(ax, az, bx, bz)
  if in_water(bx, bz) then return false end
  for _, w in ipairs(walls) do
    if seg_t(ax, az, bx, bz, w[1], w[2], w[3], w[4]) then return false end
  end
  return true
end
local covers = {}
level = {
  vertex_in_direction = function(lvid, dir, dist)
    -- walk the line in 0.5 m steps, stop before water or a wall (like the AI map edge)
    local p = pos_of(lvid)
    local d = vector():set(dir); d.y = 0; d:normalize()
    local last = vec(p.x, p.z)
    local s = 0.5
    while s <= dist + 1e-6 do
      local q = vec(p.x + d.x * s, p.z + d.z * s)
      local qr = pos_of(vid_of(q))
      if not walkable(last.x, last.z, q.x, q.z) or in_water(qr.x, qr.z) then break end
      last = q
      s = s + 0.5
    end
    return vid_of(last)
  end,
  vertex_id = function(pos)
    local r = pos_of(vid_of(pos))
    if in_water(r.x, r.z) then return 4294967296 end
    return vid_of(pos)
  end,
  high_cover_in_direction = function() return 1 end,
  low_cover_in_direction = function() return 1 end
}
utils = {level_vertex_position = pos_of, load_var = function() return nil end}

-- rays against walls
rq_target = {rqtStatic = 2}
local RP = {}
RP.__index = RP
function ray_pick() return setmetatable({}, RP) end
function RP:set_position(p) self.p = vector():set(p) end
function RP:set_direction(d) self.d = vector():set(d) end
function RP:set_range(r) self.r = r end
function RP:set_flags() end
function RP:query()
  local a = self.p
  local b = vector():set(a.x + self.d.x * self.r, a.y + self.d.y * self.r, a.z + self.d.z * self.r)
  local best
  for _, w in ipairs(walls) do
    local t = seg_t(a.x, a.z, b.x, b.z, w[1], w[2], w[3], w[4])
    if t and a.y + (b.y - a.y) * t < w[5] and (not best or t < best) then best = t end
  end
  self.hit_distance = best and best * self.r or self.r
  return best ~= nil
end
-- like the engine's ray_pick:get_distance (nearest static hit)
function RP:get_distance() return self.hit_distance or self.r end

-- engine classes -----------------------------------------------------------------------------------------------
local env = setmetatable({}, {__index = _G})
function class(name)
  return function(base)
    local cls = {}
    cls.__index = cls
    setmetatable(cls, {__index = base, __call = function(c, ...) local o = setmetatable({}, c); if o.__init then o:__init(...) end; return o end})
    env[name] = cls
  end
end
function super() end
action_base = {initialize = function() end, execute = function() end, finalize = function() end}
property_evaluator = {}
danger_object = {grenade = 1}
game_object = {enemy = 2, friend = 0, level_path = 1}

-- npcs ---------------------------------------------------------------------------------------------------------
local squads, smarts = {}, {}
local N = {}
N.__index = N
function N:id() return self._id end
function N:name() return self._name end
function N:position() return vector():set(self.pos) end
function N:level_vertex_id() return vid_of(self.pos) end
function N:alive() return not self.dead end
function N:best_enemy() return self.enemy end
function N:see(e)
  if self.can_see == false then return false end
  local a = vector():set(self.pos.x, 1.6, self.pos.z)
  local b = vector():set(e.pos.x, 1.2, e.pos.z)
  local rp = ray_pick(); rp:set_position(a); local d = vector():sub(b, a); local m = d:magnitude(); d:normalize()
  rp:set_direction(d); rp:set_range(m)
  return m < 80 and not rp:query()
end
function N:memory_position(e) return vector():set(e.pos) end
function N:memory_time(e) return self.enemy == e and (self.seen_at or T - 1000) or 0 end
function N:has_info() return false end
function N:is_talking() return false end
function N:relation(e) return self.side == e.side and 0 or 2 end
function N:best_weapon() return {} end
function N:active_item() return self.wpn end
function N:accessible(vid)
  if self.leash then return pos_of(vid):distance_to(self.leash.c) <= self.leash.r end
  return true
end
function N:critically_wounded() return false end
function N:in_smart_cover() return false end
function N:best_danger() return nil end
function N:direction() return vec(0, 1) end
function N:path_type() return 1 end
function N:set_path_type() end
function N:set_dest_level_vertex_id(vid) self.dest = vid end
function N:clear_animations() end
function N:set_desired_position() end
function N:set_desired_direction() end
function N:register_in_combat() self.in_combat = true end
function N:unregister_in_combat() self.in_combat = false end
function N:make_object_visible_somewhen(e) self.enemy = e; self.injected = (self.injected or 0) + 1 end
local visible = {}
function N:memory_visible_objects()
  local i = 0
  return function()
    i = i + 1
    local e = visible[i]
    if not e then return nil end
    return {object = function() return e end, level_time = T - 1000}
  end
end

local all_npcs = {}
local function new_npc(id, name, x, z, squad)
  local n = setmetatable({_id = id, _name = name, pos = vec(x, z), health = 1, is_stalker = true, squad = squad, side = squad and squad.player_id or "enemy"}, N)
  n.ammo = {30}
  local ammo = n.ammo
  n.wpn = {get_ammo_in_magazine = function() return ammo[1] end}
  all_npcs[id] = n
  return n
end
local function new_squad(id, name, fields)
  local s = {id = id, _name = name, members = {}, is_squad = true, online = true, m_game_vertex_id = 1}
  for k, v in pairs(fields) do s[k] = v end
  function s:name() return self._name end
  function s:section_name() return "x_sim_squad_novice" end
  function s:npc_count() return #self.members end
  function s:squad_members()
    local i = 0
    return function() i = i + 1; local m = self.members[i]; return m and {id = m._id} end
  end
  squads[id] = s
  return s
end

db = {storage = {}, used_level_vertex_ids = {}, OnlineStalkers = {}}
SIMBOARD = {smarts = {}}
function IsStalker(o) return o and o.is_stalker or false end
function IsMonster(o) return false end
function IsWeapon(o) return o ~= nil end
function IsWounded(o) return false end
function IsSniper(o) return false end
function IsSquad(o) return o and o.is_squad or false end
function IsSmart(o)
  if o and o.is_smart and not o.m_game_vertex_id then o.m_game_vertex_id = 1 end
  return o and o.is_smart or false
end
function game_graph() return {valid_vertex_id = function(_, id) return type(id) == "number" and id > 0 end,
  vertex = function(_, id) return {level_id = function() return id end} end} end
is_squad_monster = {}
function character_community() return "x" end
function get_object_story_id() return nil end
function get_object_squad(o) return o.squad end
function alife_object(id) return squads[id] or smarts[id] end
game_relations = {is_factions_friends = function(a, b) return a == b end, is_factions_enemies = function(a, b) return a ~= b end}
xr_combat_ignore = {is_enemy = function() return true end}
state_mgr = {set_state = function(npc, state, cb, timeout, target) npc.state = state; npc.target = target end}
function printf(fmt, ...) local p = {...}; local i = 0; print((string.gsub(fmt, "%%s", function() i = i + 1; return tostring(p[i]) end))) end
local lines = {}
local echo = os.getenv("SIM_DEBUG")
function printf(fmt, ...) local p = {...}; local i = 0; local s = (string.gsub(fmt, "%%s", function() i = i + 1; return tostring(p[i]) end)); lines[#lines + 1] = s; if echo then print(s) end end
local callbacks = {}
function RegisterScriptCallback(name, fn) callbacks[name] = fn end
local ini_values = {debug = "true"}
local float_values = {wound_instead_of_death = 100}
function ini_file()
  return {
    r_float_ex = function(self, s, k) return float_values[k] end,
    r_string_ex = function() return nil end,
    r_bool_ex = function(self, s, k, def) if ini_values[k] then return ini_values[k] == "true" end return def end
  }
end
local bus = {}
event_bus = {subscribe = function(name, fn) bus[name] = fn; return 1 end, unsubscribe = function() end}
xr_wounded = {is_wounded = function(n) return n.lying == true end}
local tactics_env = setmetatable({}, {__index = _G})
local tactics_chunk = assert(loadfile((script_path:match("^(.*/)") or "") .. "gw_squad_tactics.script"))
setfenv(tactics_chunk, tactics_env)
tactics_chunk()
env.gw_squad_tactics = tactics_env
local wounds_env = setmetatable({}, {__index = _G})
local wounds_chunk = assert(loadfile((script_path:match("^(.*/)") or "") .. "gw_combat_wounds.script"))
setfenv(wounds_chunk, wounds_env)
wounds_chunk()
env.gw_combat_wounds = wounds_env
local chunk = assert(loadfile(script_path))
setfenv(chunk, env)
chunk()
env.on_game_start()
local M = env

local function register(n) db.storage[n._id] = {object = n}; db.OnlineStalkers[#db.OnlineStalkers + 1] = n._id end
local schemes = {}
local function scheme(n)
  if not schemes[n._id] then
    local st = {}
    local ev = M.evaluator_squad_combat(n, "ev", st); ev.object = n
    local act = M.action_squad_combat(n, "act", st); act.object = n
    schemes[n._id] = {ev = ev, act = act, st = st, active = false}
  end
  return schemes[n._id]
end
-- one game step for a list: binder update (roles), the scheme, movement = arrives at the destination
local function step(list, ms)
  T = T + ms
  for _, n in ipairs(list) do
    if not n.dead then
      callbacks.npc_on_update(n, db.storage[n._id])
      local sc = scheme(n)
      local want = sc.ev:evaluate()
      if want and not sc.active then sc.act:initialize(); sc.active = true end
      if not want and sc.active then sc.act:finalize(); sc.active = false end
      if sc.active then
        sc.act:execute()
        if n.dest and n.dest ~= vid_of(n.pos) then n.pos = pos_of(n.dest) end
      end
    end
  end
end
local function count_roles(list)
  local c = {}
  for _, n in ipairs(list) do local r = M.get_role(n._id) or "none"; c[r] = (c[r] or 0) + 1 end
  return c
end
local function fmt_roles(c)
  local s = {}
  for k, v in pairs(c) do s[#s + 1] = k .. "=" .. v end
  table.sort(s)
  return table.concat(s, " ")
end
local function hit(n) callbacks.npc_on_hit_callback(n, 0.1, nil, n.enemy, 1) end
local function reset_world() walls, water = {}, {}; visible = {}; db.used_level_vertex_ids = {}; T = T + 10000 end
function N:get_bone_id(name) return name == "bip01_head" and 15 or 65535 end
local function counted(s) s.npc_count = function(self) return #self.members end; return s end
local function mark() return #lines end
local function since(m, pat) local r = {} for i = m + 1, #lines do if lines[i]:find(pat) then r[#r + 1] = lines[i] end end return r end
local function moving_squads(groups_list)
  local n = 0
  for _, list in ipairs(groups_list) do
    for _, npc in ipairs(list) do if M.get_role(npc._id) == "move" then n = n + 1; break end end
  end
  return n
end

---------------------------------------------------------------------------------------------------------------
print("==== W1. FIVE SQUADS: one battle for all, every squad rolls forward under its own cover (was: two waves)")
reset_world()
local sq, all, lists = {}, {}, {}
local foes = {}
for i = 1, 6 do foes[i] = new_npc(19000 + i, "foe" .. i, 6000 + (i - 1) * 24, 100, nil); db.storage[foes[i]._id] = {object = foes[i]} end
visible = foes
for s = 1, 5 do
  sq[s] = counted(new_squad(11000 + s, "csky_W" .. s, {current_action = 0, assigned_target_id = 999, player_id = "csky"}))
  lists[s] = {}
  for i = 1, 2 do
    local n = new_npc(11100 + s * 10 + i, "W" .. s .. "_" .. i, 6000 + (s - 1) * 24 + (i - 1.5) * 5, 0, sq[s])
    n.side = "csky"; n.enemy = foes[s]; sq[s].members[i] = n; register(n); lists[s][i] = n; all[#all + 1] = n
  end
end
local m0 = mark()
local max_moving, ever = 0, {}
for k = 1, 160 do
  step(all, 250)
  max_moving = math.max(max_moving, moving_squads(lists))
  for s = 1, 5 do if moving_squads({lists[s]}) > 0 then ever[s] = true end end
end
local keys = {}
for _, l in ipairs(since(m0, "%] battle %d+")) do keys[l:match("%] battle (%d+)")] = true end
local nkeys = 0 for _ in pairs(keys) do nkeys = nkeys + 1 end
local nev = 0 for _ in pairs(ever) do nev = nev + 1 end
print(string.format("squads bounding at once: up to %d; squads that bounded: %d of 5; battle keys: %d", max_moving, nev, nkeys))
assert(max_moving >= 2, "several squads bound at once")
-- Squads already on a working firing line should stay and fire.
assert(nev >= 3, "several squads reach the firing line")
for _, group in ipairs(lists) do
  local c = count_roles(group)
  assert((c.move or 0) + (c.cover or 0) + (c.free or 0) == #group, "each squad fights or joins the firing line")
end
-- 2026-11-05 rolling bounds: the squads still form one battle (support, flanks), but nobody waits for a wave
assert(#since(m0, "one battle with squads") > 0, "one battle for all squads")
assert(nkeys == 0, "no wave queue: no squad stands silent waiting for another squad's turn")
assert(#since(m0, "pushes with everybody") == 0, "10 vs 6 is no crush")

---------------------------------------------------------------------------------------------------------------
print("\n==== W2. CRUSH: 6 vs 1 seen - the main body rolls forward, a third covers; 6 vs 1 seen of a squad of 6 - by halves")
reset_world()
-- 2026-11-10: 68 m and no sight instead of 90 m. Beyond the working range (contact_dist 70) a squad that neither sees
-- the enemy nor is under fire is still approaching, not fighting: everybody moves at once. The split into a moving
-- main body and a covering third is a matter of the fight itself.
local lone = new_npc(19100, "lone", 7000, 68, nil); db.storage[lone._id] = {object = lone}
visible = {lone}
local C = counted(new_squad(12001, "csky_C", {current_action = 0, assigned_target_id = 999, player_id = "csky"}))
local cs = {}
for i = 1, 6 do local n = new_npc(12100 + i, "C" .. i, 7000 + (i - 3.5) * 5, 0, C); n.side = "csky"; n.enemy = lone; n.can_see = false; C.members[i] = n; register(n); cs[i] = n end
step(cs, 1600)
local c = count_roles(cs)
print("6 vs 1: " .. fmt_roles(c))
assert((c.move or 0) == 4 and (c.cover or 0) == 2, "the main body bounds, two keep covering fire")
-- running fire at any visible enemy within suppress range
reset_world()
local esq = counted(new_squad(19200, "renegade_E", {player_id = "renegade"}))
local seen1 = new_npc(19201, "seen1", 8000, 68, esq); db.storage[seen1._id] = {object = seen1}
for i = 1, 6 do esq.members[i] = {_id = 19200 + i} end
visible = {seen1}
local C2 = counted(new_squad(12002, "csky_C2", {current_action = 0, assigned_target_id = 999, player_id = "csky"}))
local cs2 = {}
for i = 1, 6 do local n = new_npc(12200 + i, "D" .. i, 8000 + (i - 3.5) * 5, 0, C2); n.side = "csky"; n.enemy = seen1; n.can_see = false; C2.members[i] = n; register(n); cs2[i] = n end
step(cs2, 1600)
c = count_roles(cs2)
print("6 vs 1 seen of a squad of 6: " .. fmt_roles(c))
assert((c.move or 0) == 3 and (c.cover or 0) == 3, "by halves")

---------------------------------------------------------------------------------------------------------------
print("\n==== W3. REEDS: rays say blind, but he sees the enemy - stays and fires; attacker who never sees moves up")
reset_world()
smarts[13000] = {owning_faction = "csky", position = vec(9000, 0), is_smart = true}
local H = counted(new_squad(13001, "csky_H", {current_action = 1, smart_id = 13000, player_id = "csky"}))
SIMBOARD.smarts[13000] = {squads = {[13001] = H}}
local raider = new_npc(19300, "raider", 9000, 50, nil); db.storage[raider._id] = {object = raider}
visible = {raider}
-- reeds: a high "wall" all around the defender for rays
walls = {{8990, 10, 9010, 10, 3}, {8990, -10, 9010, -10, 3}, {8990, -10, 8990, 10, 3}, {9010, -10, 9010, 10, 3}}
local h1 = new_npc(13101, "H1", 9000, 0, H); h1.side = "csky"; h1.enemy = raider; H.members[1] = h1; register(h1)
h1.see = function() return true end
step({h1}, 0)
step({h1}, 200)
local st1 = scheme(h1).st
local first = st1.vid
local states = {}
for i = 1, 120 do step({h1}, 100); states[h1.state] = (states[h1.state] or 0) + 1 end
print(string.format("defender in reeds who sees: position kept %s, kind %s, fire states %d", tostring(st1.vid == first), tostring(st1.kind), (states.hide_fire or 0) + (states.threat_fire or 0)))
assert(st1.vid == first, "no blind reposition while he sees the enemy")
assert((states.hide_fire or 0) + (states.threat_fire or 0) > 50, "fires")

-- defender at a window who does not see the enemy: waits (no reposition for 15 s)
reset_world()
-- This is a separate scene: the previous live defender must not block the new firing line.
callbacks.npc_on_net_destroy(h1)
db.storage[h1:id()] = nil
local h2 = new_npc(13102, "H2", 9000, 0, H); h2.side = "csky"; h2.enemy = raider; H.members = {h2}; register(h2)
h2.see = function() return false end
step({h2}, 0)
step({h2}, 200)
first = scheme(h2).st.vid
for i = 1, 150 do step({h2}, 100) end
print("defender who does not see: position kept " .. tostring(scheme(h2).st.vid == first))
assert(scheme(h2).st.vid == first, "defenders wait at their positions")

-- two attacking squads, open ground for rays, but nobody actually sees (reeds): covering fighters move up
reset_world()
local A1 = counted(new_squad(13201, "csky_A1", {current_action = 0, assigned_target_id = 999, player_id = "csky"}))
local A2 = counted(new_squad(13202, "csky_A2", {current_action = 0, assigned_target_id = 999, player_id = "csky"}))
local ffoes = {}
for i = 1, 3 do ffoes[i] = new_npc(19400 + i, "ff" .. i, 10000 + (i - 2) * 10, 120, nil); db.storage[ffoes[i]._id] = {object = ffoes[i]} end
visible = ffoes
local as = {}
for i = 1, 2 do local n = new_npc(13300 + i, "A1_" .. i, 9990 + i * 4, 0, A1); n.side = "csky"; n.enemy = ffoes[i]; A1.members[i] = n; register(n); as[#as + 1] = n; n.see = function() return false end end
for i = 1, 2 do local n = new_npc(13400 + i, "A2_" .. i, 10010 + i * 4, 0, A2); n.side = "csky"; n.enemy = ffoes[i + 1]; A2.members[i] = n; register(n); as[#as + 1] = n; n.see = function() return false end end
m0 = mark()
for k = 1, 200 do step(as, 250) end
local closer = 0
for _, n in ipairs(as) do if n.pos:distance_to(vec(10000, 120)) < 100 then closer = closer + 1 end end
print(string.format("covering repositions: %d; attackers closer than 100 m after 50 s: %d of 4", #since(m0, ": cover position"), closer))
assert(closer == 4, "the attack goes on although nobody sees the enemy")

---------------------------------------------------------------------------------------------------------------
print("\n==== W4. SHOT BUDDY: his squad mates and friends nearby learn the killer, a friend far away does not")
reset_world()
local P = counted(new_squad(14001, "csky_P", {current_action = 1, player_id = "csky"}))
local Q = counted(new_squad(14002, "csky_Q", {current_action = 1, player_id = "csky"}))
local hunter = new_npc(19500, "hunter", 11000, 40, nil); hunter.is_stalker = true; db.storage[hunter._id] = {object = hunter}
local p1 = new_npc(14101, "P1", 11000, 0, P); p1.side = "csky"; P.members[1] = p1; register(p1)
local p2 = new_npc(14102, "P2", 11020, 0, P); p2.side = "csky"; P.members[2] = p2; register(p2)
local q1 = new_npc(14201, "Q1", 11050, 0, Q); q1.side = "csky"; Q.members[1] = q1; register(q1)
local q2 = new_npc(14202, "Q2", 11150, 0, Q); q2.side = "csky"; Q.members[2] = q2; register(q2)
p1.dead = true
callbacks.npc_on_death_callback(p1, hunter)
print(string.format("after P1 is killed: P2 %s, Q1 (50 m) %s, Q2 (150 m) %s", tostring(p2.enemy and p2.enemy._name), tostring(q1.enemy and q1.enemy._name), tostring(q2.enemy and q2.enemy._name)))
assert(p2.enemy == hunter and q1.enemy == hunter and q2.enemy == nil)
-- a hit on P2 while Q1 fights someone else: Q1 learns the shooter too (in memory)
q1.enemy = raider; q1.injected = 0
local hunter2 = new_npc(19501, "hunter2", 11020, 30, nil); db.storage[hunter2._id] = {object = hunter2}
callbacks.npc_on_hit_callback(p2, 0.2, nil, hunter2, 3)
print("hit on P2 by hunter2: Q1 injected " .. tostring(q1.injected))
assert(q1.injected == 1, "busy friends learn the shooter too")
callbacks.npc_on_hit_callback(p2, 0.2, nil, hunter2, 3)
assert(q1.injected == 1, "once per 2 s")

---------------------------------------------------------------------------------------------------------------
print("\n==== W5. DEFENDERS who lost the enemy for a moment are back in the fight")
reset_world()
smarts[15000] = {owning_faction = "csky", position = vec(12000, 0), is_smart = true}
local D = counted(new_squad(15001, "csky_D", {current_action = 1, smart_id = 15000, player_id = "csky"}))
local intruder = new_npc(19600, "intruder", 12000, 60, nil); db.storage[intruder._id] = {object = intruder}
visible = {intruder}
local ds = {}
for i = 1, 3 do local n = new_npc(15100 + i, "D" .. i, 12000 + (i - 2) * 5, 0, D); n.side = "csky"; n.enemy = intruder; D.members[i] = n; register(n); ds[i] = n end
step(ds, 1600)
ds[2].enemy = nil
step(ds, 2100)
print("defender back: " .. tostring(ds[2].enemy == intruder))
assert(ds[2].enemy == intruder)

---------------------------------------------------------------------------------------------------------------
print("\n==== W6. CHURCH: 6 defenders vs 2 seen of a squad of 6 hold; vs 2 seen of a squad of 2 go out")
reset_world()
smarts[16000] = {owning_faction = "csky", position = vec(13000, 0), is_smart = true}
local K1 = counted(new_squad(16001, "csky_K1", {current_action = 1, smart_id = 16000, player_id = "csky"}))
local K2 = counted(new_squad(16002, "csky_K2", {current_action = 1, smart_id = 16000, player_id = "csky"}))
local ren = counted(new_squad(16900, "renegade_R", {player_id = "renegade"}))
local r1 = new_npc(16901, "r1", 13000, 60, ren); local r2 = new_npc(16902, "r2", 13010, 60, ren)
db.storage[r1._id] = {object = r1}; db.storage[r2._id] = {object = r2}
ren.members = {r1, r2, {_id = 16903}, {_id = 16904}, {_id = 16905}, {_id = 16906}}
visible = {r1, r2}
local ks = {}
for i = 1, 3 do local n = new_npc(16100 + i, "K1_" .. i, 13000 + (i - 2) * 6, 0, K1); n.side = "csky"; n.enemy = (i % 2 == 0) and r1 or r2; K1.members[i] = n; register(n); ks[#ks + 1] = n end
for i = 1, 3 do local n = new_npc(16200 + i, "K2_" .. i, 13000 + (i - 2) * 6, -5, K2); n.side = "csky"; n.enemy = (i % 2 == 0) and r2 or r1; K2.members[i] = n; register(n); ks[#ks + 1] = n end
step(ks, 1600); step(ks, 1600)
c = count_roles(ks)
print("6 vs 2 seen of 6: " .. fmt_roles(c))
assert(c.hold == 6, "hold the windows")
ren.members = {r1, r2}
T = T + 11000
step(ks, 1600); step(ks, 1600)
c = count_roles(ks)
print("6 vs 2 seen of 2: " .. fmt_roles(c))
assert((c.move or 0) + (c.cover or 0) == 6, "counterattack")

-- a squad on its way to its own point, already there, defends it; still far - attacks
reset_world()
local W = counted(new_squad(16301, "csky_W", {current_action = 0, assigned_target_id = 16000, player_id = "csky", position = vec(13020, 0)}))
local ws = {}
for i = 1, 3 do local n = new_npc(16310 + i, "Wk" .. i, 13020 + i * 4, 0, W); n.side = "csky"; n.enemy = r1; W.members[i] = n; register(n); ws[i] = n end
ren.members = {r1, r2, {_id = 16903}, {_id = 16904}, {_id = 16905}, {_id = 16906}}
step(ws, 1600)
c = count_roles(ws)
print("arriving at own point: " .. fmt_roles(c))
assert(c.hold == 3, "defends with the garrison")
W.position = vec(13020, -150)
for _, n in ipairs(ws) do n.pos = vec(n.pos.x, -150) end
r1.pos, r2.pos = vec(13020, -80), vec(13030, -80)
T = T + 11000
step(ws, 1600)
c = count_roles(ws)
print("150 m before own point: " .. fmt_roles(c))
assert((c.move or 0) == 0, "on the march 3 vs a squad of 6 do not charge the only seen enemy across open ground")
ren.members = {r1, r2}
step(ws, 11000)
c = count_roles(ws)
assert((c.move or 0) > 0, "on the march the attack resumes when the enemy is weaker")

---------------------------------------------------------------------------------------------------------------
print("\n==== W7. WOUNDED: a lethal hit not in the head leaves him lying wounded")
local hb = bus["npc_on_before_hit"]
assert(hb, "subscribed to npc_on_before_hit")
assert(M.wounded_health() == 30)
local v = new_npc(17001, "victim", 0, 0, nil)
local shooter = new_npc(17002, "shooter", 0, 40, nil)
shooter.wpn.id = function() return 77002 end
shooter.wpn.get_ammo_type = function() return 0 end
local function hit(health, power, bone, htype)
  v.health = health; v.lying = false
  local flags = {ret_value = power}
  hb(v, power, nil, shooter, bone, htype or 6, 0, flags)
  return flags.ret_value
end
-- amount=100*power arrives BEFORE native ConditionHit; learn from the later real HP instead.
local function train(ratio)
  wounds_env.reset()
  for _ = 1, 2 do
    hit(0.9, 1.0, 3)
    callbacks.npc_on_hit_callback(v, 100, nil, shooter, 3)
    T = T + 100; v.health = 0.9 - ratio
    wounds_env.sample(v, T)
  end
end
train(0.5)
local r = hit(0.4, 2.0, 3)
assert(r < 2.0 and 0.4 - r * 0.5 >= 0.049 and 0.4 - r * 0.5 <= 0.151)
assert(hit(0.4, 2.0, 15) == 2.0, "head: dies")
assert(hit(0.9, 0.2, 3) == 0.2, "not lethal: as is")
assert(hit(0.25, 2.0, 3) == 2.0, "already below the wounded threshold: as is")
assert(hit(0.4, 2.0, 3, 8) == 2.0, "explosion: as is")
v.lying = true; local fl = {ret_value = 2.0}; hb(v, 2.0, nil, nil, 3, 6, 0, fl); assert(fl.ret_value == 2.0, "finishing a wounded: as is")
train(0.3)
r = hit(0.4, 2.0, 3)
assert(0.4 - r * 0.3 >= 0.049 and 0.4 - r * 0.3 <= 0.151)
print("delayed real-HP calibration, headshots, finishers and explosions: OK")



---------------------------------------------------------------------------------------------------------------
print("\n==== G1. GATHER OUT OF SIGHT: local cover <= 6m to the side - the squad gathers behind it")
reset_world()
local farm = {id = 21000, is_smart = true, owning_faction = "renegade", position = vec(30000, 100)}
smarts[21000] = farm
local rq = counted(new_squad(21900, "renegade_farm", {player_id = "renegade", current_action = 1}))
for i = 1, 6 do rq.members[i] = {_id = 21900 + i} end
SIMBOARD.smarts[21000] = {squads = {[21900] = true}}
-- a house within <= 6m: walls from x=30003..30007, z=-2..2 (3 m high)
walls = {{30003, -2, 30007, -2, 3}, {30007, -2, 30007, 2, 3}, {30007, 2, 30003, 2, 3}, {30003, 2, 30003, -2, 3}}
local S1 = counted(new_squad(21001, "csky_S1", {current_action = 0, assigned_target_id = 21000, player_id = "csky", position = vec(30000, 0)}))
local s1 = {}
s1[1] = new_npc(21101, "S1_1", 30000, 0, S1); s1[1].side = "csky"; S1.members[1] = s1[1]; register(s1[1])
s1[2] = new_npc(21102, "S1_2", 30000, -25, S1); s1[2].side = "csky"; S1.members[2] = s1[2]; register(s1[2])
SIMBOARD.squads = {[21001] = S1}
local g = M.approach_commander(S1, s1[1], farm)
assert(g and g.phase == "gather", "lagging member enters local gather")
local gp = pos_of(g.vid)
assert(gp:distance_to(s1[1].pos) <= 6.5, "gather vid stays within <= 6m")
local eye = vector():set(gp.x, 1.6, gp.z)
local rp = ray_pick(); rp:set_position(eye); local dd = vector():sub(vector():set(30000, 1.6, 100), eye); local mm = dd:magnitude(); dd:normalize(); rp:set_direction(dd); rp:set_range(mm)
print(string.format("gathering place x=%d z=%d, hidden from the point: %s", gp.x - 30000, gp.z, tostring(rp:query())))
assert(rp:query(), "out of sight of the point")

---------------------------------------------------------------------------------------------------------------
print("\n==== G2. GATHER LAUNCHES ON ASSEMBLY WITHOUT 60s MULTI-SQUAD WAIT")
s1[1].pos = gp; s1[2].pos = vec(gp.x, gp.z - 25)
local S2 = counted(new_squad(21002, "csky_S2", {current_action = 0, assigned_target_id = 21000, player_id = "csky", position = vec(30200, -150)}))
local s2 = {}
for i = 1, 5 do local n = new_npc(21200 + i, "S2_" .. i, 30200, -150 - i * 3, S2); n.side = "csky"; S2.members[i] = n; register(n); s2[i] = n end
SIMBOARD.squads = {[21001] = S1, [21002] = S2}
T = T + 2000
g = M.approach_commander(S1, s1[1], farm)
assert(g.phase == "gather", "waits while s1[2] lags")
s1[2].pos = gp
T = T + 1000
g = M.approach_commander(S1, s1[1], farm)
assert(g.phase == "advance", "assembled squad launches immediately without waiting for distant S2")

---------------------------------------------------------------------------------------------------------------
print("\n==== G3. FRIENDS ALREADY ATTACK - go at once; LONE SQUAD NEVER DEADLOCKS > 12-15s")
local S3 = counted(new_squad(21003, "csky_S3", {current_action = 0, assigned_target_id = 21000, player_id = "csky", position = vec(30000, -10)}))
local s3 = new_npc(21301, "S3_1", 30000, -10, S3); s3.side = "csky"; S3.members[1] = s3; register(s3)
local s3_2 = new_npc(21302, "S3_2", 30000, -35, S3); s3_2.side = "csky"; S3.members[2] = s3_2; register(s3_2)
SIMBOARD.squads = {[21001] = S1, [21003] = S3}
M.approach_commander(S1, s1[1], farm) -- S1 advancing
g = M.approach_commander(S3, s3, farm)
print("S3 while S1 attacks: " .. g.phase)
assert(g.phase == "advance", "joins the attack immediately")
reset_world()
local S4 = counted(new_squad(21004, "csky_S4", {current_action = 0, assigned_target_id = 21000, player_id = "csky", position = vec(29000, -10)}))
local s4 = new_npc(21401, "S4_1", 29000, -10, S4); s4.side = "csky"; S4.members[1] = s4; register(s4)
local s4_2 = new_npc(21402, "S4_2", 29000, -35, S4); s4_2.side = "csky"; S4.members[2] = s4_2; register(s4_2)
local farm2 = {id = 21010, is_smart = true, owning_faction = "renegade", position = vec(29000, 90)}
smarts[21010] = farm2
SIMBOARD.smarts[21010] = {squads = {[21900] = true}}
SIMBOARD.squads = {[21004] = S4}
g = M.approach_commander(S4, s4, farm2)
assert(g.phase == "gather", "starts in gather with straggler")
for k = 1, 12 do T = T + 1000; g = M.approach_commander(S4, s4, farm2) end
print("S4 with stuck straggler after 12 s: " .. g.phase)
assert(g.phase == "advance", "hard timeout <= 12-15s guarantees advance")

---------------------------------------------------------------------------------------------------------------
print("\n==== G4. LAST METERS CROUCHING; an own point with the enemy on it is attacked, not defended")
reset_world()
local S5 = counted(new_squad(21005, "csky_S5", {current_action = 0, assigned_target_id = 21020, player_id = "csky", position = vec(31000, 0)}))
local own_point = {id = 21020, is_smart = true, owning_faction = "csky", position = vec(31000, 40)}
smarts[21020] = own_point
SIMBOARD.smarts[21020] = {squads = {[21900] = true}}
SIMBOARD.squads = {[21005] = S5}
local s5 = {}
for i = 1, 3 do local n = new_npc(21500 + i, "S5_" .. i, 31000 + i * 4, 0, S5); n.side = "csky"; S5.members[i] = n; register(n); s5[i] = n end
g = M.approach_commander(S5, s5[1], own_point)
print(string.format("40 m from the point: %s, crouch %s", g.phase, tostring(g.crouch)))
assert(g.phase == "advance" and g.crouch == true)
local enemy_here = new_npc(21901, "ren1", 31000, 40, rq); db.storage[enemy_here._id] = {object = enemy_here}
visible = {enemy_here}
rq.members = {enemy_here, {_id = 21902}, {_id = 21903}}
for i = 1, 3 do s5[i].enemy = enemy_here end
step(s5, 1600)
c = count_roles(s5)
print("own point held by the enemy: " .. fmt_roles(c))
assert((c.hold or 0) == 0, "attack, not defense")

print("\nALL NEW CHECKS PASSED")

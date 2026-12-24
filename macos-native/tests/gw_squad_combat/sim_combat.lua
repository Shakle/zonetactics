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
local callbacks = {}
function RegisterScriptCallback(name, fn) callbacks[name] = fn end
local ini_values = {debug = os.getenv("SIM_DEBUG") and "true" or "false"}
function ini_file()
  return {
    r_float_ex = function() return nil end,
    r_string_ex = function() return nil end,
    r_bool_ex = function(self, s, k, def) if ini_values[k] then return ini_values[k] == "true" end return def end
  }
end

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

---------------------------------------------------------------------------------------------------------------
print("==== 1. CHURCH: a wall with a window, the defender takes the window, not the wall")
reset_world()
-- north wall of a house at z = 10 from x = -10 to 10: solid (3 m) except a window x = 2..5 (sill 1.0 m)
walls = {{-10.3, 10.3, 2, 10.3, 3}, {2, 10.3, 5, 10.3, 1.0}, {5, 10.3, 10.3, 10.3, 3}, {-10.3, -10.3, -10.3, 10.3, 3}, {10.3, -10.3, 10.3, 10.3, 3}}
smarts[600] = {owning_faction = "duty", position = vec(0, 0)}
local H = new_squad(2001, "duty_H", {current_action = 1, smart_id = 600, player_id = "duty"})
SIMBOARD.smarts[600] = {squads = {[2001] = H}}
local raider = new_npc(9301, "raider", 0, 60, nil)
local d1 = new_npc(2101, "D1", -4, 6, H); H.members[1] = d1; register(d1)
d1.enemy = raider
visible = {raider}
step({d1}, 0)
local states = {}
for i = 1, 120 do step({d1}, 100); states[d1.state] = (states[d1.state] or 0) + 1 end
local st = scheme(d1).st
local p = pos_of(st.vid)
print(string.format("position %s at x=%d z=%d, kind %s", tostring(st.vid), p.x, p.z, tostring(st.kind)))
local s = {}
for k, v in pairs(states) do s[#s + 1] = k .. "=" .. v end
table.sort(s)
print("12 s at the window: " .. table.concat(s, " "))
assert(st.kind == "window" and p.x >= 2 and p.x <= 5, "takes the window")
assert(states.threat_fire and states.hide_na, "hides below the sill, shoots standing")

---------------------------------------------------------------------------------------------------------------
print("\n==== 2. DYNAMICS: keeps working positions, seeks a firing line when the enemy is not visible")
local first = st.vid
for i = 1, 400 do step({d1}, 100) end
print("after 40 s: position " .. tostring(scheme(d1).st.vid) .. " (was " .. tostring(first) .. ")")
-- behind a blank wall (no window), open at the ends: the enemy cannot be seen from behind it
reset_world()
walls = {{-16.3, 10.3, 16.3, 10.3, 3}}
local H2 = new_squad(2002, "duty_H2", {current_action = 1, smart_id = 600, player_id = "duty"})
local d2 = new_npc(2102, "D2", 0, -5, H2); H2.members[1] = d2; register(d2)
d2.enemy = raider; visible = {raider}
step({d2}, 0)
local blind_kind = scheme(d2).st.kind
-- Use the fixed post, not a position teleported by the first mock action.
local start_pos = vector():set(smarts[600].position)
for i = 1, 300 do step({d2}, 100); if scheme(d2).st.kind ~= "blind" and scheme(d2).st.at_cover then break end end
local kind_after = scheme(d2).st.kind
print(string.format("behind a long blank wall: first kind %s, then kind %s at x=%d z=%d (%.1f m from the post)", tostring(blind_kind), tostring(kind_after), d2.pos.x, d2.pos.z, d2.pos:distance_to(start_pos)))
assert(blind_kind == "blind", "blind position")
assert(kind_after ~= "blind" and d2.pos:distance_to(start_pos) <= 22, "finds a position with sight of the enemy near the post")

---------------------------------------------------------------------------------------------------------------
print("\n==== 3. HITS: a brief duck and a stable firing post")
reset_world()
walls = {{-10.3, 10.3, 2, 10.3, 3}, {2, 10.3, 9, 10.3, 1.0}, {9, 10.3, 10.3, 10.3, 3}}
local H3 = new_squad(2003, "duty_H3", {current_action = 1, smart_id = 600, player_id = "duty"})
local d3 = new_npc(2103, "D3", 4, 7, H3); H3.members[1] = d3; register(d3)
d3.enemy = raider; visible = {raider}
step({d3}, 0)
local sc3 = scheme(d3)
for i = 1, 200 do step({d3}, 100); if sc3.st.phase == "peek" and sc3.st.at_cover then break end end
do local pp = pos_of(sc3.st.vid); print(string.format("before the hit: pos x=%d z=%d vid at x=%d z=%d kind %s phase %s at_cover %s", d3.pos.x, d3.pos.z, pp.x, pp.z, tostring(sc3.st.kind), tostring(sc3.st.phase), tostring(sc3.st.at_cover))) end
hit(d3); step({d3}, 100)
print("hit while looking out: phase " .. tostring(sc3.st.phase) .. " for " .. tostring(sc3.st.phase_until - T) .. " ms")
assert(sc3.st.phase == "hide" and sc3.st.phase_until - T <= 1050, "ducks briefly with an available firing line")
local old, pause = sc3.st.vid, sc3.st.phase_until
hit(d3); step({d3}, 100)
assert(sc3.st.vid == old and sc3.st.phase_until == pause, "a repeated hit keeps the same brief pause and post")

---------------------------------------------------------------------------------------------------------------
print("\n==== 4. ASSAULT: 4 vs 4 advances now (was: held), 2 vs 4 goes on only carefully (was: held)")
reset_world()
local A = new_squad(2201, "free_A", {current_action = 0, assigned_target_id = 777, smart_id = 777, player_id = "freedom"})
local foes4 = {}
for i = 1, 4 do foes4[i] = new_npc(9400 + i, "f" .. i, 1000 + (i - 2.5) * 6, 90, nil) end
visible = foes4
local as = {}
for i = 1, 4 do local n = new_npc(2300 + i, "A" .. i, 1000 + (i - 2.5) * 6, 0, A); n.enemy = foes4[i]; A.members[i] = n; register(n); as[i] = n end
step(as, 1600)
local c = count_roles(as)
print("4 vs 4: " .. fmt_roles(c))
assert((c.move or 0) >= 1, "advances")
as[3].dead = true; as[4].dead = true
step(as, 1600)
c = count_roles({as[1], as[2]})
print("2 left vs 4, right after the losses: " .. fmt_roles(c) .. " (unsafe attack stops immediately)")
assert((c.move or 0) == 0, "after the losses nobody runs at the stronger enemy across open ground")
step(as, 9000)
step(as, 1600)
c = count_roles({as[1], as[2]})
print("2 left vs 4: " .. fmt_roles(c))
assert((c.move or 0) == 0, "outnumbered: no exposed bounds, the squad fights from where it is")

---------------------------------------------------------------------------------------------------------------
print("\n==== 5. MARSH: water straight ahead, bounds go round it; covering fighters keep up")
reset_world()
water = {{1985.3, 20.3, 2015.3, 45.3}}
local B = new_squad(2202, "free_B", {current_action = 0, assigned_target_id = 778, smart_id = 778, player_id = "freedom"})
local tgt = new_npc(9501, "tgt", 2000, 100, nil)
visible = {tgt}
local bs = {}
for i = 1, 4 do local n = new_npc(2400 + i, "B" .. i, 2000 + (i - 2.5) * 4, 0, B); n.enemy = tgt; B.members[i] = n; register(n); bs[i] = n end
local moves, max_gap, min_d = 0, 0, 1e9
for k = 1, 500 do
  step(bs, 250)
  local c = count_roles(bs)
  moves = moves + (c.move or 0)
  local near, far = 1e9, 0
  for _, n in ipairs(bs) do
    local d = n.pos:distance_to(tgt.pos)
    near, far = math.min(near, d), math.max(far, d)
    if M.get_role(n._id) ~= "free" then if d < min_d and d <= 10 and os.getenv("SIM_TRACE") then print(string.format("  close: %s role %s at %.1f m, step %d", n._name, tostring(M.get_role(n._id)), d, k)) end; min_d = math.min(min_d, d) end
    assert(not in_water(n.pos.x, n.pos.z), "nobody walks in water")
  end
  if k > 20 then max_gap = math.max(max_gap, far - near) end
  if os.getenv("SIM_TRACE2") and k % 10 == 0 then local t = {} for _, n in ipairs(bs) do t[#t+1] = string.format("%s(%d,%d %s)", n._name, n.pos.x - 2000, n.pos.z, tostring(M.get_role(n._id))) end print("  k=" .. k .. " " .. table.concat(t, " ")) end
  if (c.free or 0) >= 2 then break end
end
local dists = {}
for _, n in ipairs(bs) do dists[#dists + 1] = string.format("%.0f", n.pos:distance_to(tgt.pos)) end
print("distances to the enemy: " .. table.concat(dists, " ") .. string.format(", widest spread in the squad %.0f m, closest scripted %.0f m", max_gap, min_d))
assert(moves > 20, "bounds happen")
assert(min_d >= 9.5, "nobody bounded closer than close_combat_dist")
assert(max_gap < 45, "the squad stays together")

---------------------------------------------------------------------------------------------------------------
print("\n==== 6. COUNTERATTACK: defenders 6 vs 2 go out, but stay near their point")
reset_world()
smarts[610] = {owning_faction = "duty", position = vec(3000, 0)}
local G1 = new_squad(2501, "duty_G1", {current_action = 1, smart_id = 610, player_id = "duty"})
local G2 = new_squad(2502, "duty_G2", {current_action = 1, smart_id = 610, player_id = "duty"})
SIMBOARD.smarts[610] = {squads = {[2501] = G1, [2502] = G2}}
local intr = {new_npc(9601, "i1", 3000, 50, nil), new_npc(9602, "i2", 3005, 50, nil)}
visible = intr
local gs = {}
for i = 1, 3 do local n = new_npc(2600 + i, "G1_" .. i, 3000 + (i - 2) * 6, 0, G1); n.enemy = intr[1 + i % 2]; G1.members[i] = n; register(n); gs[#gs + 1] = n end
for i = 1, 3 do local n = new_npc(2700 + i, "G2_" .. i, 3000 + (i - 2) * 6, -5, G2); n.enemy = intr[1 + i % 2]; G2.members[i] = n; register(n); gs[#gs + 1] = n end
step(gs, 1600)
step(gs, 1600)
c = count_roles(gs)
print("6 vs 2: " .. fmt_roles(c))
assert((c.move or 0) + (c.cover or 0) == 6, "counterattack")
-- 2 vs 2 left: back to defense
for i = 3, 6 do gs[i].dead = true end
G2.members = {}
G1.members = {gs[1], gs[2]}
T = T + 6000
step({gs[1], gs[2]}, 1600)
step({gs[1], gs[2]}, 1600)
c = count_roles({gs[1], gs[2]})
print("2 vs 2: " .. fmt_roles(c))
assert(c.hold == 2, "back to defense")
-- strong again, but far from the point (beyond the leash): stays in defense
local G3 = new_squad(2503, "duty_G3", {current_action = 1, smart_id = 610, player_id = "duty"})
local far_g = {}
for i = 1, 5 do local n = new_npc(2750 + i, "G3_" .. i, 3000 + (i - 3) * 5, 120, G3); n.enemy = intr[1]; G3.members[i] = n; register(n); far_g[i] = n end
intr[1].pos = vec(3000, 170)
step(far_g, 1600)
step(far_g, 1600)
c = count_roles(far_g)
print("5 vs 2, 120 m from the point: " .. fmt_roles(c))
assert(c.hold == 5, "no chase beyond the leash")

---------------------------------------------------------------------------------------------------------------
print("\n==== 7. CONTACT: attackers who lost sight keep closing in, defenders do not chase")
reset_world()
local R = new_squad(2801, "free_R", {current_action = 0, assigned_target_id = 779, smart_id = 779, player_id = "freedom"})
local hider = new_npc(9701, "hider", 4000, 70, nil)
db.storage[hider._id] = {object = hider}
visible = {hider}
local rs = {}
for i = 1, 3 do local n = new_npc(2900 + i, "R" .. i, 4000 + (i - 2) * 5, 0, R); n.enemy = hider; R.members[i] = n; register(n); rs[i] = n end
step(rs, 1600)
for _, n in ipairs(rs) do n.enemy = nil end
step(rs, 1000)
local back = 0
for _, n in ipairs(rs) do if n.enemy == hider then back = back + 1 end end
print("attackers back in the fight after losing sight: " .. back .. " of 3, squad alert on the march: " .. tostring(M.recent_contact(2801)))
assert(back == 3 and M.recent_contact(2801), "contact memory")
T = T + 70000
for _, n in ipairs(rs) do n.enemy = nil; n.injected = 0 end
step(rs, 4100)
back = 0
for _, n in ipairs(rs) do if n.enemy then back = back + 1 end end
print("70 s later: " .. back .. " (forgotten), alert on the march still: " .. tostring(M.recent_contact(2801)))
assert(back == 0 and M.recent_contact(2801), "memory expires, alertness stays")


---------------------------------------------------------------------------------------------------------------
print("\n==== 8. TWO SQUADS: shared superiority, both squads roll forward at once, each under its own cover")
reset_world()
local E1 = new_squad(3101, "free_E1", {current_action = 0, assigned_target_id = 780, smart_id = 780, player_id = "freedom"})
local E2 = new_squad(3102, "free_E2", {current_action = 0, assigned_target_id = 780, smart_id = 780, player_id = "freedom"})
local foes = {}
-- 2026-11-10: 78 m (in sight, beyond rifle range) instead of 90 m (out of sight): a squad that neither sees the enemy
-- nor is under fire beyond the working range (contact_dist 70) is still approaching and closes in all together in
-- one long bound; this case is about the fight itself
for i = 1, 3 do foes[i] = new_npc(9800 + i, "foe" .. i, 5000 + (i - 2) * 8, 78, nil); db.storage[foes[i]._id] = {object = foes[i]} end
visible = foes
local e1s, e2s, es = {}, {}, {}
for i = 1, 2 do local n = new_npc(3200 + i, "E1_" .. i, 4980 + (i - 1.5) * 5, 0, E1); n.enemy = foes[i]; E1.members[i] = n; register(n); e1s[i] = n; es[#es + 1] = n end
for i = 1, 3 do local n = new_npc(3300 + i, "E2_" .. i, 5020 + (i - 2) * 5, 0, E2); n.enemy = foes[i]; E2.members[i] = n; register(n); e2s[i] = n; es[#es + 1] = n end
step(e1s, 1600)
c = count_roles(e1s)
print("E1 alone, 2 vs 3: " .. fmt_roles(c))
assert((c.move or 0) == 0, "one small squad alone does not run at a stronger enemy across open ground")
step(es, 1600)
step(es, 1600)
local c1, c2 = count_roles(e1s), count_roles(e2s)
print("together 5 vs 3: E1 " .. fmt_roles(c1) .. " | E2 " .. fmt_roles(c2))
-- 2026-11-05 rolling bounds: no squad waits for the other squad's turn (the old wave queue felt turn-based).
-- Inside rifle range every squad keeps part of itself firing while its blind fighters move up.
local moved1, moved2, together, exposed = false, false, 0, 0
local function in_range(list)
  for _, n in ipairs(list) do if n.pos:distance_to(n.enemy.pos) > 60 then return false end end
  return true
end
-- running: a "move" role that has not reached its position yet (arrived movers already fire)
local function running(list)
  local k = 0
  for _, n in ipairs(list) do if M.get_role(n._id) == "move" and n.dest and n.dest ~= n:level_vertex_id() then k = k + 1 end end
  return k
end
for k = 1, 600 do
  step(es, 250)
  local m1, m2 = count_roles(e1s).move or 0, count_roles(e2s).move or 0
  moved1, moved2 = moved1 or m1 > 0, moved2 or m2 > 0
  if m1 > 0 and m2 > 0 then together = together + 1 end
  if (in_range(e1s) and running(e1s) == #e1s) or (in_range(e2s) and running(e2s) == #e2s) then exposed = exposed + 1 end
  if (count_roles(es).free or 0) >= 2 then break end
end
print(string.format("both squads moved: %s/%s, ticks with both squads on the move: %d, whole squad running in range: %d",
  tostring(moved1), tostring(moved2), together, exposed))
assert(moved1 and moved2, "both squads advance while a firing line is being found")
assert(together > 0, "the squads advance at the same time instead of taking turns")
assert(exposed == 0, "inside rifle range a squad never runs without its own covering fire")
local function center(list) local x, z = 0, 0 for _, n in ipairs(list) do x, z = x + n.pos.x, z + n.pos.z end return vec(x / #list, z / #list) end
local fc = center(foes)
local a1, a2 = vector():sub(center(e1s), fc), vector():sub(center(e2s), fc)
local angle = math.deg(math.acos((a1.x * a2.x + a1.z * a2.z) / (a1:magnitude() * a2:magnitude())))
print(string.format("angle between the squads seen from the enemy: %.0f deg", angle))
assert(angle > 0, "squads retain separate positions without forced flanking")

---------------------------------------------------------------------------------------------------------------
print("\n==== 9. NEIGHBOURS: a friendly squad nearby joins, a far one and an enemy one do not")
reset_world()
smarts[900] = {owning_faction = "duty", position = vec(6000, 0)}
local Gq = new_squad(3401, "duty_G", {current_action = 1, smart_id = 900, player_id = "duty"})
SIMBOARD.smarts[900] = {squads = {[3401] = Gq}}
local Fq = new_squad(3402, "duty_F", {current_action = 0, assigned_target_id = 901, smart_id = 901, player_id = "duty"})
local Far = new_squad(3403, "duty_Far", {current_action = 0, assigned_target_id = 901, smart_id = 901, player_id = "duty"})
local Fr = new_squad(3404, "free_X", {current_action = 0, assigned_target_id = 901, smart_id = 901, player_id = "freedom"})
local foe = new_npc(9901, "foe", 6000, 60, nil)
local g1 = new_npc(3501, "G1", 6000, 0, Gq); Gq.members[1] = g1; register(g1)
local f1 = new_npc(3502, "F1", 6050, 10, Fq); Fq.members[1] = f1; register(f1)
local far1 = new_npc(3503, "Far1", 6150, 0, Far); Far.members[1] = far1; register(far1)
local fr1 = new_npc(3504, "Fr1", 6030, -10, Fr); Fr.members[1] = fr1; register(fr1)
g1.enemy = foe
callbacks.npc_on_update(g1, db.storage[g1._id])
print("friendly 50 m: " .. tostring(f1.enemy and f1.enemy._name) .. ", friendly 150 m: " .. tostring(far1.enemy and far1.enemy._name) .. ", other faction 30 m: " .. tostring(fr1.enemy and fr1.enemy._name))
assert(f1.enemy == foe and not far1.enemy and not fr1.enemy, "only nearby friends join")

---------------------------------------------------------------------------------------------------------------
print("\n==== 10. STRAGGLER: a covering fighter far from his group rejoins it")
reset_world()
local K = new_squad(3601, "free_K", {current_action = 0, assigned_target_id = 781, smart_id = 781, player_id = "freedom"})
local kfoe = new_npc(9951, "kfoe", 7000, 100, nil); db.storage[kfoe._id] = {object = kfoe}
visible = {kfoe}
local ks = {}
for i = 1, 3 do local n = new_npc(3700 + i, "K" .. i, 7000 + (i - 2) * 5, 40, K); n.enemy = kfoe; K.members[i] = n; register(n); ks[i] = n end
local straggler = new_npc(3704, "K4", 6960, -20, K); straggler.enemy = kfoe; K.members[4] = straggler; register(straggler); ks[4] = straggler
local function gap() local x, z = 0, 0 for i = 1, 3 do x, z = x + ks[i].pos.x, z + ks[i].pos.z end return straggler.pos:distance_to(vec(x / 3, z / 3)) end
local gap0 = gap()
for k = 1, 120 do step(ks, 250) end
print(string.format("straggler: %.0f m from the group at the start, %.0f m after 30 s", gap0, gap()))
assert(gap() < gap0 * 0.6, "rejoins the group")

---------------------------------------------------------------------------------------------------------------
print("\n==== 11. LOST TARGET: a fighter without an enemy joins his squad mates' fight, not a stale far enemy")
reset_world()
local J = new_squad(3801, "free_J", {current_action = 0, assigned_target_id = 782, smart_id = 782, player_id = "freedom"})
local near_foe = new_npc(9961, "near_foe", 8000, 60, nil); db.storage[near_foe._id] = {object = near_foe}
local side_foe = new_npc(9962, "side_foe", 8100, 20, nil); db.storage[side_foe._id] = {object = side_foe}
visible = {near_foe, side_foe}
local js = {}
for i = 1, 3 do local n = new_npc(3900 + i, "J" .. i, 8000 + (i - 2) * 5, 0, J); n.enemy = near_foe; J.members[i] = n; register(n); js[i] = n end
js[3].enemy = side_foe
step(js, 1600)
T = T + 500
js[3].enemy = nil
step({js[3]}, 1000)
print("J3 lost side_foe (seen last), mates fight near_foe -> J3 now fights " .. tostring(js[3].enemy and js[3].enemy._name))
assert(js[3].enemy == near_foe, "joins the squad's fight")

---------------------------------------------------------------------------------------------------------------
print("\n==== 12. EQUAL PLAYER PRIORITY: enemy targets and shares fire across player and NPC equally")
reset_world()
local P = new_squad(4001, "renegate_P", {current_action = 1, smart_id = 600, player_id = "renegate"})
local p1 = new_npc(4101, "P1", 9000, 0, P)
local p2 = new_npc(4102, "P2", 9004, 0, P)
P.members[1], P.members[2] = p1, p2
register(p1); register(p2)
local actor = new_npc(0, "actor", 9000, 40, nil)
local other = new_npc(9971, "csky_npc", 9020, 40, nil)
db.actor = actor
visible = {actor, other}
p1.enemy = other
p2.enemy = actor
local r1 = M.actor_ignored(p1, actor)
actor.pos = vec(9000, 10)
local r2 = M.actor_ignored(p1, actor)
actor.pos = vec(9000, 40)
callbacks.npc_on_hit_callback(p1, 0.2, nil, actor, 1)
assert(M.under_fire_from(p1, actor, P) == true, "actor hit must mark under_fire_from identically to NPC hit")
local r3 = M.actor_ignored(p1, actor)
T = T + 9000
local r4 = M.actor_ignored(p1, actor)
step({p1, p2}, 1500)
print(string.format("player ignored=%s/%s/%s/%s, P1 target=%s, P2 target=%s", tostring(r1), tostring(r2), tostring(r3), tostring(r4), tostring(p1.enemy and p1.enemy._name), tostring(p2.enemy and p2.enemy._name)))
assert(r1 == false and r2 == false and r3 == false and r4 == false, "equal player priority must never ignore actor")
assert(p1.enemy == other and p2.enemy == actor, "squad must split fire across NPC and actor equally")

---------------------------------------------------------------------------------------------------------------
print("\n==== 13. ATTACK ON A POINT: gather 110 m out, wait for everybody, attack in a line; two squads start together")
reset_world()
local point = {id = 950, is_smart = true, owning_faction = "renegate", position = vec(10000, 100)}
smarts[950] = point
SIMBOARD.smarts[950] = {squads = {}}
local Q = new_squad(4201, "csky_Q", {current_action = 0, assigned_target_id = 950, smart_id = 950, player_id = "csky"})
local Q2 = new_squad(4202, "csky_Q2", {current_action = 0, assigned_target_id = 950, smart_id = 950, player_id = "csky"})
SIMBOARD.squads = {[Q.id] = Q, [Q2.id] = Q2}
local qs = {}
for i = 1, 4 do local n = new_npc(4300 + i, "Q" .. i, 10000 + (i - 1) * 2, -40 - (i - 1) * 25, Q); Q.members[i] = n; register(n); qs[i] = n end
local q2s = {}
for i = 1, 3 do local n = new_npc(4400 + i, "Q2_" .. i, 10040, -60 - (i - 1) * 30, Q2); Q2.members[i] = n; register(n); q2s[i] = n end
-- far away (130 m): normal march
qs[1].pos = vec(10000, -40)
local far = M.approach_commander(Q, qs[1], point)
print("130 m from the point: " .. tostring(far and far.phase))
assert(far == nil, "no gathering far away")
-- 100 m: gather; the others are strung out behind
qs[1].pos = vec(10000, 0)
q2s[1].pos = vec(10040, 0)
local a = M.approach_commander(Q, qs[1], point)
local a2 = M.approach_commander(Q2, q2s[1], point)
print("100 m: Q " .. a.phase .. ", Q2 " .. a2.phase)
assert(a.phase == "gather" and a2.phase == "gather", "gather")
assert(pos_of(a2.vid):distance_to(q2s[1].pos) <= 10, "gather point stays local (<=10m), zero 95m lateral detours")
assert(not a.lane_vid and not a2.lane_vid, "no lane_vid cliff shoves")
-- members take their places in the line
local slots = {}
for i = 2, 4 do
  local vid = M.approach_slot(Q, qs[i], qs[1])
  local sp = pos_of(vid)
  slots[#slots + 1] = string.format("Q%d(%d,%d)", i, sp.x - 10000, sp.z)
  qs[i].pos = sp
end
print("line: Q1(0,0) " .. table.concat(slots, " "))
T = T + 1000
a = M.approach_commander(Q, qs[1], point)
a2 = M.approach_commander(Q2, q2s[1], point)
print("Q assembled: Q " .. a.phase .. ", Q2 " .. a2.phase)
assert(a.ready and a.phase == "advance", "assembled squad launches immediately without waiting for other squads")
assert(a2.phase == "advance", "Q2 joins Q's attack immediately instead of waiting in gather")
-- in the attack the line follows the commander
qs[1].pos = vec(10000, 30)
a = M.approach_commander(Q, qs[1], point)
local sp = pos_of(M.approach_slot(Q, qs[2], qs[1]))
print(string.format("attack: commander at (0,30), Q2's place (%d,%d)", sp.x - 10000, sp.z))
assert(math.abs(sp.z - 30) <= 1 and math.abs(sp.x - 10000) >= 4, "line abreast, not a column")
-- a lone straggler against an unengaged point: the attack starts after <= 12-15s hard timeout
SIMBOARD.squads = {}
T = T + 10000
local Q3 = new_squad(4203, "csky_Q3", {current_action = 0, assigned_target_id = 950, smart_id = 950, player_id = "csky"})
local q3a = new_npc(4501, "Q3_1", 9950, 20, Q3); Q3.members[1] = q3a; register(q3a)
local q3b = new_npc(4502, "Q3_2", 9950, -70, Q3); Q3.members[2] = q3b; register(q3b)
SIMBOARD.squads[Q3.id] = Q3
local a3 = M.approach_commander(Q3, q3a, point)
assert(a3 and a3.phase == "gather", "Q3 gathers")
q3a.pos = pos_of(a3.vid)
while T < a3.since + 12000 do T = T + 1000; a3 = M.approach_commander(Q3, q3a, point) end
print("straggler 90 m behind, 12 s after gather start: " .. a3.phase)
assert(a3.phase == "advance", "hard timeout <= 12-15s")
print("\nALL CHECKS PASSED")

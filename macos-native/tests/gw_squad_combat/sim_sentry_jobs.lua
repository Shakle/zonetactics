-- Radio messages are exercised by test_squad_reports; these fixtures isolate tactical/map decisions.
gw_squad_reports={gather=function() end,attack=function() end,order=function() end,
 captured=function() return false end,status=function() return nil end}
-- Offline harness v3 for gamedata/scripts/gw_squad_combat.script: engine API stubs (walls for rays, water on the
-- AI map) + scenarios for the in-game feedback.
local script_path = arg[1]
math.randomseed(42)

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
function N:character_community() return self.side or "stalker" end
xr_sound = {set_sound_play = function() end}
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
  local s = {id = id, _name = name, members = {}, is_squad = true, online = true}
  for k, v in pairs(fields) do s[k] = v end
  function s:name() return self._name end
  function s:section_name() return "x_sim_squad_novice" end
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
function IsSmart(o) return o and o.is_smart or false end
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
local SCRIPTS = arg[2]
local function deg_of(dx, dz) -- angle like vector_rotate_y((0,0,1), a): x = -sin a, z = cos a
  return (math.deg(math.atan2(-dx, dz)) + 360) % 360
end
local function adiff(a, b) local d = math.abs(a - b) % 360; return d > 180 and 360 - d or d end
local center = vid_of(vec(0, 0))
local offset = center % 360
print("center offset", offset)

---------------------------------------------------------------------------------------------------------------
print("==== A1. OPEN GROUND: 4 posts, each in its own sector, facing outward")
reset_world()
local s1 = new_npc(1, "S1", 0, 0, nil)
for k = 1, 4 do
  for rep = 1, 20 do
    local vid, look = M.sentry_post(s1, center, k, 4, 12, 20)
    assert(vid, "post found")
    local p = pos_of(vid)
    local d = p:distance_to(vec(0, 0))
    local a = deg_of(p.x, p.z)
    local want = (offset + (k - 1) * 90) % 360
    assert(d >= 6 and d <= 27, "distance " .. d)
    assert(adiff(a, want) <= 45, string.format("sector %d: angle %.0f want %.0f", k, a, want))
    local la = deg_of(look.x - p.x, look.z - p.z)
    assert(adiff(la, a) <= 30, "looks outward")
    assert(math.abs(look.y - 1.6) < 0.01, "looks at eye height")
    if rep == 1 then print(string.format("sector %d: post %.0f m at %.0f deg (want %.0f), look %.0f deg", k, d, a, want, la)) end
  end
end

---------------------------------------------------------------------------------------------------------------
print("\n==== A2. FENCE: the sector toward a 3 m wall with a low sill takes the sill, not the wall")
reset_world()
-- sector 2 points to ~10 deg (north, a bit to -x); wall z = 16, sill x = -4..0
walls = {{-40.3, 16.3, -4, 16.3, 3}, {-4, 16.3, 0, 16.3, 1.0}, {0, 16.3, 40.3, 16.3, 3}}
local sill, total = 0, 0
for rep = 1, 40 do
  local vid, look = M.sentry_post(s1, center, 2, 4, 12, 20)
  local p = pos_of(vid)
  total = total + 1
  local eye = vector():set(p.x, 1.6, p.z)
  local rp = ray_pick(); rp:set_position(eye); local dd = vector():sub(look, eye); local m = dd:magnitude(); dd:normalize()
  rp:set_direction(dd); rp:set_range(m)
  if not rp:query() then sill = sill + 1 end
  if rep <= 3 then print(string.format("post x=%d z=%d", p.x, p.z)) end
end
print(string.format("posts that see outward over the sill: %d of %d", sill, total))
assert(sill >= total * 0.8, "takes the sill")

---------------------------------------------------------------------------------------------------------------
print("\n==== A3. CLOSED ROOM: center inside 6x6 walls - no post in the ring, nil (fallback to the plain cover job)")
reset_world()
walls = {{-3.3, -3.3, 3.3, -3.3, 3}, {3.3, -3.3, 3.3, 3.3, 3}, {3.3, 3.3, -3.3, 3.3, 3}, {-3.3, 3.3, -3.3, -3.3, 3}}
local vid = M.sentry_post(s1, center, 1, 4, 12, 20)
print("post", tostring(vid))
assert(vid == nil, "no post inside a room")

---------------------------------------------------------------------------------------------------------------
print("\n==== A4. RESTRICTOR: posts stay inside the npc's allowed area (r = 14)")
reset_world()
s1.leash = {c = vec(0, 0), r = 14}
for k = 1, 4 do
  for rep = 1, 10 do
    local v = M.sentry_post(s1, center, k, 4, 12, 20)
    assert(v and pos_of(v):distance_to(vec(0, 0)) <= 14, "inside")
  end
end
s1.leash = nil
print("ok")

---------------------------------------------------------------------------------------------------------------
print("\n==== B. JOBS: gulag_general builds sentries above campfires, below camper; order of job picking")
local genv = setmetatable({}, {__index = _G})
genv.gw_squad_combat = M
local paths = {}
local surge = false
genv.utils = setmetatable({level_patrol_path_exists = function(n) return paths[n] or false end,
  parse_waypoint_data = function() return {} end, warn = print, debug = print, is_day = function() return true end}, {__index = utils})
genv.patrol = function(name) return {flags = function() return 0 end, name = function() return name end, count = function() return 1 end} end
genv.xr_conditions = {surge_started = function() return surge end}
local props = {}
genv.ini_file = function(path)
  return {
    section_exist = function(self, s) return props[s] ~= nil end,
    r_float_ex = function(self, s, k) return props[s] and props[s][k] end
  }
end
genv.ini_file_ex = function() return {section_exist = function() return false end} end
local last_ltx
genv.create_ini_file = function(text) last_ltx = text; return {text = text} end
genv.db = {dynamic_ltx = {}}
genv.game_graph = function() return {vertex = function() return {level_id = function() return 1 end} end} end
genv.alife = function() return {level_name = function() return "l01" end} end
local gchunk = assert(loadfile(SCRIPTS .. "/gulag_general.script"))
setfenv(gchunk, genv)
gchunk()
local G = genv

local function build(name, maxpop, is_base)
  props = {}
  if is_base ~= nil then props[name] = {base = is_base and 1 or 0} end
  local smart = {name = function() return name end, max_population = maxpop, m_game_vertex_id = 1}
  G.load_job(smart)
  local n = 0
  for _, j in ipairs(smart.stalker_jobs) do if j.job_type_id == 20 then n = n + 1 end end
  return smart, n
end

local sm, n = build("pt", 1, false)
print("small point: sentries", n)
assert(n == 2)
sm, n = build("pt3", 3, false)
print("point for 3 squads: sentries", n)
assert(n == 3)
sm, n = build("bs", 2, true)
print("base: sentries", n)
assert(n == 4)
paths["bs_camper_1_walk"] = true
sm, n = build("bs", 2, true)
print("base with one camper path: sentries", n)
assert(n == 3)
paths = {}
-- the props ini has no section: not a base
sm, n = build("unknown", 2, nil)
assert(n == 2)

-- ltx of the sentries
sm, n = build("pt", 1, false)
assert(last_ltx:find("[logic@pt_sentry_1]", 1, true) and last_ltx:find("active = cover@pt_sentry_1", 1, true))
assert(last_ltx:find("[cover@pt_sentry_2]", 1, true) and last_ltx:find("sector = 2\nsectors = 2\n", 1, true))
assert(last_ltx:find("radius_min = 12\nradius_max = 20\n", 1, true) and last_ltx:find("anim = guard_chasovoy", 1, true))
print("ltx ok")

-- picking order (smart_terrain.select_npc_job for npcs without a job: first free available job of the sorted list)
local function pick(smart, se_obj, taken)
  for _, j in ipairs(smart.stalker_jobs) do
    if not taken[j.section] then
      local pre = G.get_job_precondition(j)
      if not pre or pre(se_obj, smart, j, {}) then
        taken[j.section] = true
        return j
      end
    end
  end
end
local stalker = {community = function() return "csky" end}
local taken, got = {}, {}
for i = 1, 5 do
  local j = pick(sm, stalker, taken)
  got[#got + 1] = string.format("%s(%d)", j.section:gsub("logic@pt_", ""), G.get_job_prior(j))
end
print("5 arrivals take: " .. table.concat(got, ", "))
assert(got[1]:find("sentry") and got[2]:find("sentry") and not got[3]:find("sentry"))

surge = true
local j = pick(sm, stalker, {})
print("in a surge the first free job is " .. j.section)
assert(not j.section:find("sentry"))
surge = false
local zombie = {community = function() return "zombied" end}
j = pick(sm, zombie, {})
assert(not j.section:find("sentry"))
print("zombies: " .. j.section)

-- disabled
local real = M.sentry_settings
M.sentry_settings = function() return nil end
sm, n = build("pt", 1, false)
assert(n == 0)
M.sentry_settings = real
print("switch off: no sentries")


---------------------------------------------------------------------------------------------------------------
print("\n==== B2. CHURCH: 4 campfire places (exclusive, prior 45) come after 2 snipers; a job for a certain NPC keeps 45")
_G.gulag_general = G
genv.getFS = function() return {exist = function() return true end} end
genv.utils.get_scheme_by_section = function(s) return s:match("^([^@]+)") end
genv.xr_logic = {parse_condlist = function(a, b, c, s) return s end,
  pick_section_from_condlist = function(actor, npc, c) return c == "story_only" and "false" or "true" end}
local jobs_ini = {
  ["logic@ch_camp_work_1"] = {active = "animpoint@ch_camp_work_1", prior = 45},
  ["logic@ch_camp_work_2"] = {active = "animpoint@ch_camp_work_2", prior = 45},
  ["logic@ch_camp_work_3"] = {active = "animpoint@ch_camp_work_3", prior = 45},
  ["logic@ch_camp_work_4"] = {active = "animpoint@ch_camp_work_4", prior = 45},
  ["logic@ch_story_work"] = {active = "animpoint@ch_story_work", prior = 45, suitable = "story_only"},
  ["logic@ch_special_work"] = {active = "animpoint@ch_special_work", prior = 1000}
}
local props_ini_stub = genv.ini_file
genv.ini_file = function(path)
  if path:find("^scripts") then
    return {
      r_float_ex = function(self, s, k) return jobs_ini[s] and jobs_ini[s][k] end,
      r_string_ex = function(self, s, k) return jobs_ini[s] and jobs_ini[s][k] end,
      r_bool_ex = function(self, s, k, d) return d end,
      line_exist = function(self, s, k) return jobs_ini[s] ~= nil and jobs_ini[s][k] ~= nil end
    }
  end
  return props_ini_stub(path)
end
local works = {"ch_camp_work_1", "ch_camp_work_2", "ch_camp_work_3", "ch_camp_work_4", "ch_story_work", "ch_special_work"}
local smart_ini = {
  section_exist = function(self, s) return s == "smart_terrain" or s == "exclusive" end,
  line_count = function(self, s) return #works end,
  r_line = function(self, s, i) return true, works[i + 1], "marsh\\ch_logic.ltx" end,
  r_string_ex = function(self, s, k) return "marsh\\ch_logic.ltx" end,
  line_exist = function() return false end
}
paths = {["ch_sniper_1_walk"] = true, ["ch_sniper_2_walk"] = true}
props = {}
local ch = {name = function() return "ch" end, max_population = 2, m_game_vertex_id = 1, ini = smart_ini}
G.load_job(ch)
paths = {}
local taken, got = {}, {}
for i = 1, 8 do
  local j = pick(ch, stalker, taken)
  if not j then break end
  got[#got + 1] = string.format("%s(%d)", j.section:gsub("logic@", ""):gsub("_walk", ""), G.get_job_prior(j))
end
print("8 arrivals take: " .. table.concat(got, ", "))
assert(got[1]:find("special") and got[2]:find("sniper") and got[3]:find("sniper"), "special job first, then the snipers")
-- 2026-11-15: 16 - one above the wandering jobs (walker, 15), so that the campfire fills before the walks do
assert(got[4]:find("%(16%)"), "then the rest places, the campfire among them, ahead of the walkers")
local story_prior
for _, j in ipairs(ch.stalker_jobs) do if j.section == "logic@ch_story_work" then story_prior = G.get_job_prior(j) end end
print("job for a certain NPC keeps prior " .. tostring(story_prior))
assert(story_prior == 45)

---------------------------------------------------------------------------------------------------------------
print("\n==== C. SCHEME: xr_cover with sector - walks to the post, stands guard looking out, later moves within the sector")
reset_world()
local cenv = setmetatable({}, {__index = _G})
cenv.gw_squad_combat = M
function class(name)
  return function(base)
    local cls = {}
    cls.__index = cls
    setmetatable(cls, {__index = base, __call = function(c, ...) local o = setmetatable({}, c); if o.__init then o:__init(...) end; return o end})
    cenv[name] = cls
  end
end
cenv.xr_logic = {
  assign_storage_and_bind = function() return {} end,
  cfg_get_switch_conditions = function() return {} end,
  parse_condlist = function(npc, a, b, s) return s end,
  pick_section_from_condlist = function(actor, npc, c) return c end
}
cenv.SIMBOARD = {get_smart_by_name = function(self, name) return {m_level_vertex_id = center} end}
local job_ini = {
  r_string_ex = function(self, s, k) return ({smart = "pt", anim = "guard_chasovoy"})[k] end,
  r_bool_ex = function(self, s, k, d) return d end,
  r_float_ex = function(self, s, k) return ({radius_min = 12, radius_max = 20, sector = 2, sectors = 2})[k] end
}
local cchunk = assert(loadfile(SCRIPTS .. "/xr_cover.script"))
setfenv(cchunk, cenv)
cchunk()
local sentry = new_npc(5, "sentry", 1, 1, nil)
db.storage[5] = {object = sentry}
local st
cenv.xr_logic.assign_storage_and_bind = function() st = {}; return st end
cenv.set_scheme(sentry, job_ini, "cover", "cover@pt_sentry_2", "pt")
assert(st.sector == 2 and st.sectors == 2)
local act = cenv.action_cover(sentry, "action_cover", st)
act.object = sentry
act:activate_scheme()
print("goes to", pos_of(sentry.dest).x, pos_of(sentry.dest).z, "state", sentry.state)
-- xr_cover runs ("rush") to posts >12m away and slows to "patrol" within <=8m
assert((sentry.state == "rush" or sentry.state == "patrol") and sentry.dest)
local want = (offset + 180) % 360
local p = pos_of(sentry.dest)
assert(adiff(deg_of(p.x, p.z), want) <= 45, "sector 2 of 2")
act:execute()
assert(sentry.state == "rush" or sentry.state == "patrol", "still moving to post")
sentry.pos = vec(p.x * 0.7, p.z * 0.7) -- within <=8m hysteresis -> slows to patrol
act:execute()
assert(sentry.state == "patrol", "slows to patrol within 8m of post")
sentry.pos = pos_of(sentry.dest)
act:execute()
print("at the post:", sentry.state, "look", sentry.target and sentry.target.look_position and
  string.format("%.0f deg", deg_of(sentry.target.look_position.x - sentry.pos.x, sentry.target.look_position.z - sentry.pos.z)))
assert(sentry.state == "guard_chasovoy" and sentry.target.look_position)
local first = sentry.dest
local moves = 0
for i = 1, 60 do -- 10 minutes, a step of 10 s
  T = T + 10000
  act:execute()
  if sentry.dest ~= first then
    moves = moves + 1
    local q = pos_of(sentry.dest)
    assert(adiff(deg_of(q.x, q.z), want) <= 45, "stays in his sector")
    first = sentry.dest
    sentry.pos = q
    act:execute()
  end
end
print("posts changed in 10 min:", moves)
assert(moves >= 3 and moves <= 11)

-- plain cover jobs (no sector) unchanged
local plain_ini = {
  r_string_ex = function(self, s, k) return ({smart = "pt", anim = "sit_ass"})[k] end,
  r_bool_ex = function(self, s, k, d) return d end,
  r_float_ex = function(self, s, k) return ({radius_min = 3, radius_max = 8})[k] end
}
sentry.best_cover = function() return nil end
sentry.accessible = function() return true end
utils.vector_cmp = function(a, b) return a.x == b.x and a.z == b.z end
cenv.set_scheme(sentry, plain_ini, "cover", "cover@pt_point_1", "pt")
assert(st.sector == nil)
act = cenv.action_cover(sentry, "action_cover", st)
act.object = sentry
act:activate_scheme()
assert(sentry.state == "assault" and act.look_target == nil)
sentry.pos = pos_of(act.cover_vertex_id)
act:execute()
assert(sentry.state == "sit_ass" and sentry.target == nil)
print("plain cover job: walks in assault, sits (sit_ass), no look target")

print("\nALL SENTRY TESTS PASSED")

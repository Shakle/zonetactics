-- Visible target priority, safe firing lanes, and shared weapon range regressions.
-- The geometry fixtures model native visibility and friendly obstructions.
-- Usage: luajit sim_targets_ranges.lua gw_squad_tactics.script [settings.ltx].
local script_path = assert(arg[1], "usage: luajit sim_targets_ranges.lua path/to/gw_squad_tactics.script")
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
  for _, w in ipairs(walls) do
    local t = seg_t(a.x, a.z, b.x, b.z, w[1], w[2], w[3], w[4])
    if t and a.y + (b.y - a.y) * t < w[5] then return true end
  end
  return false
end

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
  n.wpn = {
    get_ammo_in_magazine = function() return ammo[1] end,
    get_state = function() return n.gun_state or 1 end,
    id = function() return n.weapon_id or id + 20000 end,
    section = function() return n.weapon_name or "wpn_ak74" end
  }
  all_npcs[id] = n
  return n
end
local function new_squad(id, name, fields)
  local s = {id = id, _name = name, members = {}, is_squad = true, online = true}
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
function IsWounded(o) return o and o.lying == true or false end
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
local lines = {}
local echo = os.getenv("SIM_DEBUG")
function printf(fmt, ...) local p = {...}; local i = 0; local s = (string.gsub(fmt, "%%s", function() i = i + 1; return tostring(p[i]) end)); lines[#lines + 1] = s; if echo then print(s) end end
local callbacks = {}
function RegisterScriptCallback(name, fn) callbacks[name] = fn end
local ini_values = {debug = "true"}
local float_values, range_values = {}, {}
if arg[2] then
  for line in io.lines(arg[2]) do
    local k, v = line:match("^([%w_]+)%s*=%s*([^;]+)")
    if k then
      v = v:match("^%s*(.-)%s*$")
      if v == "true" or v == "false" then ini_values[k] = v
      elseif tonumber(v) then float_values[k] = tonumber(v)
      else range_values[k] = v end
    end
  end
end
function ini_file()
  return {
    r_float_ex = function(self, s, k) return float_values[k] end,
    r_string_ex = function(self, s, k) return range_values[k] end,
    r_bool_ex = function(self, s, k, def) if ini_values[k] then return ini_values[k] == "true" end return def end
  }
end
local bus = {}
event_bus = {subscribe = function(name, fn) bus[name] = fn; return 1 end, unsubscribe = function() end}
xr_wounded = {is_wounded = function(n) return n.lying == true end}
local tactics_env = setmetatable({}, {__index = _G})
local tactics_chunk = assert(loadfile(script_path))
setfenv(tactics_chunk, tactics_env)
tactics_chunk()
env.gw_squad_tactics = tactics_env
local Q = tactics_env
local function register(n) db.storage[n:id()] = {object = n} end
local function reset()
  Q.reset(); Q.configure(ini_file()); db.storage = {}; db.actor = nil; walls = {}; T = T + 10000
end
local serial = 0
local function man(x, z, side)
  serial = serial + 1
  local n = new_npc(serial, "npc" .. serial, x, z, {player_id = side})
  register(n); return n
end
local function report(fighters, foes)
  for _, n in ipairs(fighters) do
    Q.track(n, T, true)
    for _, e in ipairs(foes) do n.enemy = e; Q.observe(n, e, T) end
  end
end
local function assign(fighters, foes)
  local ids = {}; for _, e in ipairs(foes) do ids[e:id()] = true end
  return Q.assign(fighters, ids, T, Q.begin_decision(T))
end
local function check(name, f) reset(); f(); print("PASS " .. name) end

check("visible beats hidden with five shooters", function()
  local a, b = man(0, 60, "enemy"), man(40, 60, "enemy")
  local fs = {}; for i = 1, 5 do fs[i] = man(i * 5, 0, "friend") end
  for _, n in ipairs(fs) do n.see = function(_, e) return e == a end end
  report(fs, {a, b})
  local result = assign(fs, {a, b})
  for _, e in ipairs(result) do assert(e == a, "hidden target stole shooter from visible target") end
end)
check("safe visible lane beats blocked visible lane and hidden", function()
  local a, b, c = man(0, 60, "enemy"), man(50, 60, "enemy"), man(-50, 60, "enemy")
  local n, friend = man(0, 0, "friend"), man(0, 25, "friend")
  n.see = function(_, e) return e ~= c end
  Q.track(friend, T, true); report({n}, {a, b, c})
  assert(assign({n}, {a, b, c})[1] == b, "safe visible lane should win")
  n.see = function(_, e) return e == a end
  -- a target seen a moment ago stays (it only ducked); after own_sight_ms it is hidden memory
  T = T + 5000
  assert(assign({n}, {a, b, c})[1] == a, "blocked visible target still precedes hidden memory")
end)
check("spread visible targets and hold stable assignment", function()
  local a, b = man(-25, 60, "enemy"), man(25, 60, "enemy")
  local fs = {}; for i = 1, 4 do fs[i] = man((i - 2.5) * 8, 0, "friend") end
  report(fs, {a, b})
  local first = assign(fs, {a, b}); local counts = {[a] = 0, [b] = 0}
  for _, e in ipairs(first) do counts[e] = counts[e] + 1 end
  assert(counts[a] > 0 and counts[b] > 0, "visible targets should be shared")
  T = T + 100
  local again = assign(fs, {a, b})
  for i = 1, #fs do assert(first[i] == again[i], "assignment should hold") end
end)
check("check only the highest scoring safe visible target", function()
  local a, b, c = man(0, 50, "enemy"), man(0, 70, "enemy"), man(0, 40, "enemy")
  local n = man(0, 0, "friend")
  n.see = function() return true end
  report({n}, {a, b, c})
  local real_safe, calls = Q.safe_lane, 0
  Q.safe_lane = function(...) calls = calls + 1; return real_safe(...) end
  local result = assign({n}, {a, b, c})
  Q.safe_lane = real_safe
  assert(result[1] == c, "later better safe target must win")
  assert(calls == 1, "highest scoring safe target should require one lane check")
end)
check("blocked leader falls back to next safe visible target", function()
  local a, b, hidden = man(0, 40, "enemy"), man(40, 40, "enemy"), man(-5, 25, "enemy")
  local n, friend = man(0, 0, "friend"), man(0, 20, "friend")
  n.see = function(_, e) return e ~= hidden end
  Q.track(friend, T, true); report({n}, {a, b, hidden})
  local real_safe, calls = Q.safe_lane, 0
  Q.safe_lane = function(...) calls = calls + 1; return real_safe(...) end
  local result = assign({n}, {a, b, hidden})
  Q.safe_lane = real_safe
  assert(result[1] == b, "next safe visible target must beat blocked leader and hidden enemy")
  assert(calls == 2, "both visible lanes must be checked")
end)
check("immediate threat beats distant safe target", function()
  local near, far = man(0, 15, "enemy"), man(50, 60, "enemy")
  local n, friend = man(0, 0, "friend"), man(0, 7, "friend")
  Q.track(friend, T, true); report({n}, {near, far})
  assert(assign({n}, {near, far})[1] == near)
end)
check("weapon ranges, needs advance, and configured rifle override", function()
  clsid = {wpn_ak74 = 1, wpn_pm = 2, wpn_bm16 = 3, wpn_svd = 4, wpn_lr300 = 5}
  Q.configure(ini_file())
  local n, e = man(0, 0, "friend"), man(0, 10, "enemy")
  n.see = function() return true end
  local checks = {{1,65,"wpn_ak74"}, {2,35,"wpn_pm"}, {3,40,"wpn_bm16"}, {4,90,"wpn_svd"}, {5,65,"wpn_lr300"}}
  for _, pair in ipairs(checks) do
    n.wpn.clsid = function() return pair[1] end
    n.wpn.section = function() return pair[3] end
    assert(Q.firing_range(n.wpn) == pair[2], "wrong weapon range")
    e.pos = vec(0, pair[2]); assert(not Q.needs_advance(n, e, e.pos, T), "must hold at range")
    e.pos = vec(0, pair[2] + 1); assert(Q.needs_advance(n, e, e.pos, T), "must advance beyond range")
    local anchor = vid_of(vec(10, 0))
    e.pos = vec(0, pair[2]); assert(Q.deployment(n, e, e.pos, anchor, "hold", T) == anchor, "deployment must hold at range")
  end
  float_values.fire_line_dist = 72; Q.configure(ini_file())
  n.wpn.clsid = function() return 1 end
  assert(Q.firing_range(n.wpn) == 72)
  e.pos = vec(0, 70); assert(not Q.needs_advance(n, e, e.pos, T))
  assert(Q.deployment(n, e, e.pos, vid_of(vec(10, 0)), "hold", T) == vid_of(vec(10, 0)))
  float_values.fire_line_dist = 45; Q.configure(ini_file())
  e.wpn.clsid = function() return 3 end
  e.pos = vec(0, 50); Q.observe(n, e, T)
  assert(Q.needs_advance(n, e, e.pos, T), "configured rifle range also applies against a visible shotgun")
  assert(Q.deployment(n, e, e.pos, n:level_vertex_id(), "hold", T) ~= n:level_vertex_id(),
    "deployment uses that same configured range")
  float_values.fire_line_dist = nil
end)
check("a begun in-range aim is not redirected to a less loaded out-of-range target",function()
  local a,b=man(0,34,"enemy"),man(25,65,"enemy")
  local n=man(0,0,"friend"); n.weapon_name="wpn_pm"; n.see=function() return true end
  report({n},{a}); assert(assign({n},{a})[1]==a)
  local friends={}; for i=1,4 do friends[i]=man(-20+i*8,-10,"friend") end
  report(friends,{a}); assign(friends,{a})
  T=T+150; report({n},{a,b})
  assert(assign({n},{a,b})[1]==a,"target balancing cannot leave a pistol aimed beyond its working range")
end)
check("confirmed fire keeps its target despite several allied assignments",function()
  local a,b=man(0,50,"enemy"),man(25,55,"enemy")
  local n=man(0,0,"friend"); n.see=function() return true end
  report({n},{a}); assert(assign({n},{a})[1]==a)
  Q.order(n,a.pos,T); n.ammo[1]=n.ammo[1]-1; T=T+150; Q.sample(n,T)
  local friends={}; for i=1,4 do friends[i]=man(-20+i*8,-10,"friend") end
  report(friends,{a}); assign(friends,{a}); report({n},{a,b})
  assert(assign({n},{a,b})[1]==a,"other squads cannot interrupt this fighter's confirmed fire just to balance targets")
  b.pos=vec(5,12); Q.observe(n,b,T)
  assert(assign({n},{a,b})[1]==b,"an immediate threat still overrides a working distant target")
end)
check("confirmed fire cannot retain a target through a newly crossing friendly",function()
  local a,b=man(0,50,"enemy"),man(35,45,"enemy")
  local n=man(0,0,"friend"); n.see=function() return true end
  report({n},{a}); assign({n},{a}); Q.order(n,a.pos,T)
  n.ammo[1]=n.ammo[1]-1; T=T+150; Q.sample(n,T)
  local ally=man(0,20,"friend"); Q.track(ally,T,true); report({n},{a,b})
  assert(assign({n},{a,b})[1]==b,"a working target has no exemption from friendly-fire checks")
end)
check("a prospective firing lane is checked without moving the real fighter",function()
  local n,e,ally=man(0,0,"friend"),man(0,50,"enemy"),man(0,20,"friend")
  Q.track(ally,T,true); Q.track(n,T,true)
  assert(not Q.safe_lane(n,e.pos,T))
  assert(Q.safe_lane(n,e.pos,T,vec(4,0)),"the prospective side step actually clears the friendly")
  assert(n.pos.x==0 and n.pos.z==0,"checking a candidate cannot teleport or turn the fighter")
end)

print("ALL TARGET AND RANGE CHECKS PASSED")

-- Stateful native-cover fixture: real combat coordinator, geometry, profiles and packet writers.
-- SIM_SMART_COVER=1 luajit sim_smart_cover.lua module.script settings.ltx
assert(os.getenv("SIM_SMART_COVER") == "1")
local base = (arg[0]:match("^(.*/)") or "")
dofile(base .. "sim_dynamics.lua")
local F = assert(GW_COMBAT_FIXTURE)
local SC, Q, N = F.SC, F.Q, F.N
local level_inventory = dofile(base .. "smart_cover_levels.lua")
local active_gvid, active_name = 0, "k00_marsh"
local graph_levels = {[1] = 1}
for _, entry in ipairs(level_inventory) do graph_levels[entry.game_vertex] = entry.id end
function game_graph()
  return {vertex = function(_, gvid)
    local id = assert(graph_levels[gvid], "unmapped fixture game vertex")
    return {level_id = function() return id end}
  end}
end
function level.name() return active_name end
local scene_walls, servers, clients, released = {}, {}, {}, {}
local auto_online, next_id = true, 50000
local old_ini = ini_file
local visual = "actors\\stalker_csky\\csky_5_0"
ini_file = function(path)
  if path:find("gw_smart_cover_models", 1, true) then
    return {r_bool_ex = function(_, _, key) return key == visual end}
  end
  return old_ini(path)
end

-- Typed byte-offset packet. It rejects wrong widths/order and reads beyond the real written end.
local P = {}; P.__index = P
function net_packet() return setmetatable({data = {}, size = 0, cursor = 0}, P) end
function P:put(kind, value, size)
  self.data[self.size] = {kind = kind, value = value, size = size}; self.size = self.size + size
end
function P:get(kind)
  local item = assert(self.data[self.cursor], "read beyond packet")
  assert(item.kind == kind, "packet type mismatch: " .. tostring(item.kind) .. " / " .. kind)
  self.cursor = self.cursor + item.size; return item.value
end
function P:w_begin(v) self.data, self.size, self.cursor = {}, 0, 0; self:w_u16(v) end
function P:w_tell() return self.size end
function P:r_seek(v) assert(v <= self.size); self.cursor = v end
function P:r_eof() return self.cursor >= self.size end
for _, entry in ipairs({{"u8", 1}, {"u16", 2}, {"u32", 4}, {"s32", 4}, {"float", 4}, {"bool", 1}}) do
  local kind, width = entry[1], entry[2]
  P["w_" .. kind] = function(self, value) assert(value ~= nil); self:put(kind, value, width) end
  P["r_" .. kind] = function(self) return self:get(kind) end
end
function P:w_stringZ(value) self:put("string", assert(value), #value + 1) end
function P:r_stringZ() return self:get("string") end
function P:w_vec3(value) self:put("vector", vector():set(assert(value)), 12) end
function P:r_vec3() return vector():set(self:get("vector")) end
local script_root = arg[1]:match("^(.*/)") or ""
local packet_env = setmetatable({}, {__index = _G})
packet_env.this = packet_env
setfenv(assert(loadfile(script_root .. "stpk_utils.script")), packet_env)()
stpk_utils = packet_env
local profile_env = setmetatable({}, {__index = _G})
setfenv(assert(loadfile(script_root .. "gw_smart_cover_profiles.script")), profile_env)()
smart_covers = {descriptions = profile_env.definitions()}
se_smart_cover = {registered_smartcovers = {}}
function level.object_by_id(id) return clients[id] or F.objects[id] end

local function packet_data(se)
  return {game_vertex_id = se.m_game_vertex_id, distance = 0, direct_control = -1, level_vertex_id = se.m_level_vertex_id,
    object_flags = 0x3bf, custom_data = "", story_id = -1, spawn_story_id = -1,
    shapes = {}, description = se._description or "", last_description = se.last_description or "",
    unk2_f32 = 0, enter_min_enemy_distance = 15, exit_min_enemy_distance = 10,
    is_combat_cover = 1, can_fire = 1, loopholes = se.loopholes}
end
local function create(section, pos, vid, gvid)
  next_id = next_id + 1
  local se = {id = next_id, position = vector():set(pos), m_level_vertex_id = vid, m_game_vertex_id = gvid,
    _section = section, _name = section .. next_id, loopholes = {}}
  function se:name() return self._name end
  function se:section_name() return self._section end
  function se:description() return self._description end
  function se:set_available_loopholes(value) self.available = value end
  function se:STATE_Write(packet)
    local data = packet_data(self)
    stpk_utils.fill_cse_alife_object_properties_packet(data, packet)
    stpk_utils.fill_cse_shape_properties_packet(data, packet)
    stpk_utils.fill_cse_smart_cover_properties_packet(data, packet)
    stpk_utils.fill_se_smart_cover_properties_packet(data, packet)
  end
  function se:STATE_Read(packet, size)
    local data = {}
    stpk_utils.parse_cse_alife_object_properties_packet(data, packet)
    local count = packet:r_u8(); data.shapes = {}
    for i = 1, count do
      local kind = packet:r_u8(); assert(kind == 0)
      data.shapes[i] = {offset = packet:r_vec3(), radius = packet:r_float()}
    end
    stpk_utils.parse_cse_smart_cover_properties_packet(data, packet)
    self._description = data.description
    assert(smart_covers.descriptions[data.description], "description must exist before STATE_Read")
    assert(packet:r_stringZ() == data.description, "last_description must precede the loophole count")
    self.loopholes = {}
    for _ = 1, packet:r_u8() do self.loopholes[packet:r_stringZ()] = packet:r_bool() end
    assert(packet:r_eof() and packet.size == size)
    assert(self.loopholes.fire == true, "real usable loophole ID must be enabled")
    self.data = data
  end
  servers[se.id] = se; se_smart_cover.registered_smartcovers[se:name()] = se
  return se
end
local sim = {create = create}
function sim:set_switch_online(id, value)
  local se = assert(servers[id]); se.online = value
  if value and auto_online then
    assert(se:description(), "client is queued only after complete server initialization")
    clients[id] = se
  end
end
function sim:set_switch_offline(id, value) assert(servers[id]); servers[id].switch_offline = value end
function sim:release(se)
  for _, storage in pairs(db.storage) do
    local npc = storage.object
    assert(not (IsStalker(npc) and npc._current == se:name()), "a native occupant still references this cover")
  end
  released[#released + 1] = se.id
  servers[se.id], clients[se.id], se_smart_cover.registered_smartcovers[se:name()] = nil, nil, nil
end
-- Colon call dispatch for alife():create.
sim.create = function(_, ...) return create(...) end
function alife() return sim end

local function intersection(a, b, w)
  local rx, rz, sx, sz = b.x-a.x, b.z-a.z, w[3]-w[1], w[4]-w[2]
  local den = rx*sz-rz*sx
  if math.abs(den) < 1e-9 then return nil end
  local t = ((w[1]-a.x)*sz-(w[2]-a.z)*sx)/den
  local u = ((w[1]-a.x)*rz-(w[2]-a.z)*rx)/den
  if t > 0 and t < 1 and u >= 0 and u <= 1 and a.y+(b.y-a.y)*t < w[5] then return t end
end
local old_ray = ray_pick
ray_pick = function()
  local ray = old_ray()
  function ray:query()
    local b = vector():set(self.p.x+self.d.x*self.r, self.p.y+self.d.y*self.r, self.p.z+self.d.z*self.r)
    local best
    for _, wall in ipairs(scene_walls) do local t = intersection(self.p,b,wall); if t and (not best or t<best) then best=t end end
    self.hit_distance = best and best*self.r or self.r
    return best ~= nil
  end
  function ray:get_distance() return self.hit_distance end
  return ray
end
local function walls(value) scene_walls = value; F.walls(value) end
local function pick_solid(from, direction, range, tree_only)
  local to = vector():set(from.x + direction.x * range, from.y + direction.y * range, from.z + direction.z * range)
  local best, material
  for _, wall in ipairs(scene_walls) do
    if not wall.passable and wall.shoot_factor ~= 0 then
      local t = intersection(from, to, wall)
      if t and (not best or t < best) then best, material = t, wall end
    end
  end
  return best and (not tree_only or material.tree) and best * range or -1
end
function level.ray_pick_cover(from, direction, range) return pick_solid(from, direction, range, false) end
function level.ray_pick_tree(from, direction, range) return pick_solid(from, direction, range, true) end
-- Feel::Vision: the product of the vision transparency of every surface on the segment. Walls and trunks are
-- opaque; passable foliage is sparse (0.6) unless the scene gives `vis` (Cordon tree crown: one layer of 0.2).
local function vision_transparency(from, direction, range)
  local to = vector():set(from.x + direction.x * range, from.y + direction.y * range, from.z + direction.z * range)
  local vis = 1
  for _, wall in ipairs(scene_walls) do
    if intersection(from, to, wall) then vis = vis * (wall.vis or (wall.passable and 0.6 or 0)) end
  end
  return vis
end
level.ray_vision_transparency = vision_transparency
function N:get_visual_name() return self.visual or visual end
function N:game_vertex_id() return self.gvid or active_gvid end
function N:in_smart_cover() return self._current ~= nil end
-- Native mode includes the entry animation; the new query is true only in the loophole.
function N:smart_cover_entered() return self._current ~= nil and not self.entry_animation end
function N:get_dest_smart_cover_name() return self._destination or "" end
function N:set_dest_smart_cover(name)
  if name then
    local se = assert(se_smart_cover.registered_smartcovers[name]); assert(clients[se.id], "cover must be online")
    self._destination = name
    -- The engine walks the fighter to the cover point before the enter animation (corners sit at the wall edge).
    if not self.delay_entry then self._current = name; self.pos = vector():set(se.position) end
  else
    self._destination = nil
    if not self.delay_exit then self._current = nil end
  end
end
function N:set_dest_loophole(name) self._loophole = name end
function N:use_smart_covers_only(value) self._only = value end
function N:set_movement_type(value) self._movement = value end
function N:set_smart_cover_target(target) self._target = target end
function N:set_smart_cover_target_selector(fn) self._selector = fn end
function N:set_smart_cover_target_idle() self._command = "idle" end
function N:set_smart_cover_target_fire() self._command = "fire" end
function N:set_smart_cover_target_lookout() self._command = "lookout" end
function N:set_smart_cover_target_fire_no_lookout() self._command = "blind" end
function N:in_loophole_fov() return not self.bad_fov end
function N:in_loophole_range() return not self.bad_fov end

local serial, passed = 160000, 0
local function setup(options, entry)
  SC.reset(); F.reset(); walls({}); servers, clients, released = {}, {}, {}
  se_smart_cover.registered_smartcovers = {}; auto_online = true
  -- Old live fixtures are irrelevant to this isolated scene.
  db.storage, db.used_level_vertex_ids = {}, {}
  active_gvid, active_name = entry and entry.game_vertex or 0, entry and entry.name or "k00_marsh"
  serial = serial + 100
  local sq, men = F.squad("animated", serial, 0, 1, 1)
  local _, foes = F.enemies(serial, 45, 1); F.engage(men, foes)
  local n, e = men[1], foes[1]
  n.gvid, e.gvid = active_gvid, active_gvid
  db.actor = {id = function() return 0 end, alive = function() return true end,
    position = function() return F.vec(serial + 1000, 1000) end,
    game_vertex_id = function() return active_gvid end, character_community = function() return "csky" end}
  walls({{serial-5,1,serial+5,1,1.0}})
  local config = options or {}
  SC.configure({r_bool_ex=function(_,_,key,default) if config[key]~=nil then return config[key] end; return default end,
    r_float_ex=function(_,_,key) return config[key] end})
  Q.reset(); Q.observe(n,e,F.time())
  local r = {role="hold",anchor=n:level_vertex_id(),expire=F.time()+6000,enemy_pos=e:position()}
  local st = {vid=n:level_vertex_id(),kind="window",at_cover=true}
  return n,e,r,st,sq
end
local function update(n,e,r,st,ms)
  F.advance(ms or 250); Q.sample(n,F.time()); Q.cease(n:id(),F.time())
  local consumed=SC.step(n,r,e,e:position(),F.time(),st)
  if n._selector then n._selector(n) end
  return consumed
end
local function case(name, fn)
  local requested = os.getenv("SIM_COVER_CASE")
  if requested and not name:find(requested, 1, true) then return end
  fn(); passed=passed+1; print("PASS "..name)
end
-- Engine transform of a cover-local direction: CGameObject::net_Spawn sets XFORM.setXYZ(angle), i.e.
-- Fmatrix::setHPB(angle.y, angle.x, angle.z), and Fmatrix::transform_dir(v) = v.x*i + v.y*j + v.z*k.
local function engine_dir(se, v)
  local h, p, b = se.angle.y, se.angle.x, se.angle.z
  local sh, ch, sp, cp, sb, cb = math.sin(h), math.cos(h), math.sin(p), math.cos(p), math.sin(b), math.cos(b)
  local cc, cs, sc, ss = ch*cb, ch*sb, sh*cb, sh*sb
  local i, j, k = {cc-sp*ss, -cp*sb, sp*cs+sc}, {sp*sc+cs, cp*cb, ss-sp*cc}, {-cp*sh, sp, cp*ch}
  local d = vector():set(v.x*i[1]+v.y*j[1]+v.z*k[1], v.x*i[2]+v.y*j[2]+v.z*k[2], v.x*i[3]+v.y*j[3]+v.z*k[3])
  return d:normalize()
end
local function dot_to(se, v, target)
  local d = engine_dir(se, v)
  local x, z = target.x-se.position.x, target.z-se.position.z
  local m = math.sqrt(x*x+z*z)
  return (d.x*x+d.z*z)/m
end
local function hole(se) return smart_covers.descriptions[se:description()].loopholes[1] end

case("packet matches actual CSE and Lua tails; native entry uses the verified profile",function()
  local n,e,r,st=setup(); assert(update(n,e,r,st)); assert(n:in_smart_cover() and SC.owns(n:id()))
  local se=se_smart_cover.registered_smartcovers[n._destination]
  assert(se:description()=="gw_tactical_low" and se.data.can_fire==1 and se.data.is_combat_cover==0)
  assert(se.data.object_flags==0x3bf and se.data.shapes[1].radius==0.5)
  assert(n._loophole=="fire" and n._only and n._command=="fire")
  assert(math.abs(se.angle.y+math.pi/2)<0.01,"target +Z: setHPB(-pi/2) maps local -X to world +Z")
  assert(dot_to(se,hole(se).fov_direction,e:position())>0.999,"the native loophole looks at the enemy")
  assert(dot_to(se,hole(se).enter_direction,e:position())>0.999,"the body faces the low wall and the enemy")
end)
case("cover orientation follows the engine transform in every direction",function()
  -- The 2026-11-05 build mirrored Z: a cover facing +Z looked at -Z. Check all compass directions.
  for _, d in ipairs({{0,45},{45,0},{0,-45},{-45,0},{32,32},{-27,36},{30,-34}}) do
    local n,e,r,st=setup(); e.pos=F.vec(serial+d[1],d[2])
    local fx,fz=d[1]/math.sqrt(d[1]^2+d[2]^2),d[2]/math.sqrt(d[1]^2+d[2]^2)
    -- a low wall 1 m in front of the fighter, perpendicular to the enemy direction
    walls({{serial+fx-fz*5,fz+fx*5,serial+fx+fz*5,fz-fx*5,1.0}})
    r.enemy_pos=e:position(); Q.observe(n,e,F.time())
    assert(update(n,e,r,st),"a low wall in front is usable in direction "..d[1]..","..d[2])
    local se=se_smart_cover.registered_smartcovers[n._destination]
    assert(dot_to(se,hole(se).fov_direction,e:position())>0.99,"loophole faces the enemy at "..d[1]..","..d[2])
  end
end)
case("open ground and distant blockers do not become animated cover",function()
  local n,e,r,st=setup(); walls({}); assert(not update(n,e,r,st))
  walls({{serial-10,12,serial+10,12,1}}); F.advance(3500); assert(not update(n,e,r,st))
end)
case("a block below the normal stance uses the seated pose and correct facing",function()
  local n,e,r,st=setup()
  walls({{serial-2,1.13,serial+2,1.13,0.87}})
  assert(update(n,e,r,st),"the head fits under this concrete block in the seated pose")
  local se=se_smart_cover.registered_smartcovers[n._destination]
  assert(se:description()=="gw_tactical_low_block" and n._command=="fire")
  local profile=hole(se)
  assert(dot_to(se,profile.enter_direction,e:position())>0.999)
  assert(dot_to(se,profile.fov_direction,e:position())>0.999)
  assert(not profile.actions.fire_no_lookout,"family 8 has no blind-fire clips")
end)
case("a reached open post can use a real low block below the normal crouch",function()
  local n,e,r,st=setup(); st.kind="open"
  walls({{serial-2,1,serial+2,1,0.87}})
  assert(update(n,e,r,st) and se_smart_cover.registered_smartcovers[n._destination]:description()=="gw_tactical_low_block")
end)
case("the seated pose can shift a quarter metre towards the protected side of a block",function()
  local n,e,r,st=setup()
  walls({{serial-0.35,1.1,serial+0.66,1.1,0.87}})
  assert(update(n,e,r,st))
  local cover=se_smart_cover.registered_smartcovers[n._destination]
  assert(cover:description()=="gw_tactical_low_block" and cover.position.x>serial+0.2)
end)
case("passable foliage and fully penetrable surfaces cannot become animated walls",function()
  local n,e,r,st=setup()
  walls({{serial-5,1,serial+5,1,1,passable=true}})
  assert(not update(n,e,r,st),"a passable low surface does not shield anyone")
  walls({{serial-5,1,serial+0.4,1,2,shoot_factor=0}})
  st.kind="corner"; F.advance(3500)
  assert(not update(n,e,r,st),"a shoot-through corner does not shield anyone")
end)
case("a solid wall behind foliage still provides protection",function()
  local n,e,r,st=setup()
  walls({{serial-4,0.7,serial+4,0.7,1,passable=true},{serial-4,1.2,serial+4,1.2,1}})
  assert(update(n,e,r,st))
  assert(se_smart_cover.registered_smartcovers[n._destination]:description()=="gw_tactical_low")
end)
case("too little height, rear room or muzzle clearance rejects the seated pose",function()
  local n,e,r,st=setup()
  walls({{serial-2,1,serial+2,1,0.73}})
  assert(not update(n,e,r,st))
  local block={serial-2,1,serial+2,1,0.87}
  walls({block,{serial-2,-0.8,serial+2,-0.8,1}})
  F.advance(3500); assert(not update(n,e,r,st),"the entry and feet need room behind the fighter")
  walls({block,{serial-2,1.1,serial+2,1.1,1.1,passable=true}})
  F.advance(3500); assert(not update(n,e,r,st),"the raised rifle cannot fire into an obstruction")
end)
case("an elevated attacker can still see over a low block",function()
  local n,e,r,st=setup()
  e.pos.y=8
  walls({{serial-2,1,serial+2,1,0.87}})
  assert(not update(n,e,r,st),"the seated head must be protected towards this attacker")
end)
case("gradual elevation of the attacker invalidates an occupied low block",function()
  local n,e,r,st=setup()
  walls({{serial-2,1,serial+2,1,0.87}})
  assert(update(n,e,r,st))
  for i=1,18 do
    e.pos.y=i*0.5
    update(n,e,r,st,100)
    if not SC.owns(n:id()) then break end
  end
  assert(not SC.owns(n:id()),"small updates must accumulate until the block is rechecked")
end)
case("legacy engines keep the original profiles without guessing the new shield material",function()
  local n,e,r,st=setup()
  local solid=level.ray_pick_cover; level.ray_pick_cover=nil
  walls({{serial-2,1,serial+2,1,0.87}})
  assert(not update(n,e,r,st))
  walls({{serial-2,1,serial+2,1,1.0}})
  F.advance(3500); assert(update(n,e,r,st))
  assert(se_smart_cover.registered_smartcovers[n._destination]:description()=="gw_tactical_low")
  level.ray_pick_cover=solid
end)
case("low ceilings and blocked animation volume reject a pose",function()
  local n,e,r,st=setup(); walls({{serial-5,1,serial+5,1,1},{serial-1,-0.2,serial+1,-0.2,2}})
  assert(not update(n,e,r,st))
end)
case("a real corner with a clear lateral firing lane uses a corner pose",function()
  local n,e,r,st=setup(); walls({{serial-5,1,serial+0.4,1,2}}); st.kind="corner"
  assert(update(n,e,r,st)); assert(se_smart_cover.registered_smartcovers[n._destination]:description()=="gw_tactical_corner_right")
end)
case("the opposite corner uses the matching left animation",function()
  local n,e,r,st=setup(); walls({{serial-0.4,1,serial+5,1,2}}); st.kind="corner"
  assert(update(n,e,r,st)); assert(se_smart_cover.registered_smartcovers[n._destination]:description()=="gw_tactical_corner")
end)
case("a corner seat moves to the wall edge and faces like the vanilla stand_front_right loophole",function()
  -- The wall ahead ends at x=+0.4: the open edge is on the fighter's right (+X while facing +Z).
  local n,e,r,st=setup(); local wall={serial-5,1,serial+0.4,1,2}; walls({wall}); st.kind="corner"
  assert(update(n,e,r,st))
  local se=se_smart_cover.registered_smartcovers[n._destination]
  assert(se:description()=="gw_tactical_corner_right")
  assert(se.position.x>serial+0.3 and se.position.x<serial+0.8,"the seat moves from the hidden vertex to the edge")
  -- Engine local +Z is the body's right (vanilla stand_front_right opens there): it must point at the open edge.
  assert(engine_dir(se,vector():set(0,0,1)).x>0.5,"the open side of the loophole is the real open edge")
  assert(dot_to(se,hole(se).fov_direction,e:position())>math.cos(math.rad(35)),"enemy inside the native 70 degree sector")
  local face=engine_dir(se,hole(se).enter_direction)
  assert(intersection(se.position,vector():set(se.position.x+face.x*1.6,0,se.position.z+face.z*1.6),wall),
    "the fighter faces the wall within arm's reach, as at vanilla combat_front covers")
  assert(n:see(e),"from the attack pose at the edge the enemy is visible")
  local idle=vector():set(se.position.x-0.2*engine_dir(se,vector():set(0,0,1)).x,1.5,se.position.z)
  assert(intersection(idle,vector():set(serial,1.2,45),wall),"the idle pose is hidden behind the wall")
end)
case("the mirrored corner uses stand_front_left and opens to the body's left",function()
  local n,e,r,st=setup(); walls({{serial-0.4,1,serial+5,1,2}}); st.kind="corner"
  assert(update(n,e,r,st))
  local se=se_smart_cover.registered_smartcovers[n._destination]
  assert(se:description()=="gw_tactical_corner" and se.position.x<serial-0.3)
  assert(engine_dir(se,vector():set(0,0,-1)).x<-0.5,"engine local -Z (body's left) points at the open edge")
  assert(dot_to(se,hole(se).fov_direction,e:position())>math.cos(math.rad(35)))
end)
case("a wall edge far in front is not a corner pose; the vanilla clips lean on a near wall",function()
  local n,e,r,st=setup({animated_seat_reach=0}); walls({{serial-5,2.4,serial+0.4,2.4,2}}); st.kind="corner"
  assert(not update(n,e,r,st))
end)
case("covers left by an earlier Lua run are released when free and replaced, never reused",function()
  local n,e,r,st=setup(); update(n,e,r,st); local old=n._destination
  SC.release(n,F.time())
  SC.reset(); F.advance(3500)
  assert(not update(n,e,r,st),"the old object is not trusted after a reload")
  assert(not se_smart_cover.registered_smartcovers[old],"the free stale seat gives way")
  F.advance(3500); assert(update(n,e,r,st) and n._destination~=old,"a correctly oriented seat replaces it")
end)
case("stale covers are cleaned without the 30 s idle wait",function()
  local n,e,r,st=setup(); update(n,e,r,st); local old=n._destination
  SC.release(n,F.time()); SC.reset(); F.advance(6000); SC.maintain()
  assert(not se_smart_cover.registered_smartcovers[old])
end)
case("a free seat that no longer faces the enemy is replaced instead of blocking the spot",function()
  local n,e,r,st=setup(); walls({{serial-5,1,serial+5,1,1.0},{serial+1,-5,serial+1,5,1.0}})
  assert(update(n,e,r,st)); local old=n._destination
  SC.release(n,F.time())
  e.pos=F.vec(serial+45,0); r.enemy_pos=e:position(); Q.observe(n,e,F.time())
  F.advance(3500); assert(not update(n,e,r,st),"the old seat is not reused for the new direction")
  assert(not se_smart_cover.registered_smartcovers[old],"the free misdirected seat is released")
  F.advance(3500); assert(update(n,e,r,st),"a new seat is created for the new direction")
  local se=se_smart_cover.registered_smartcovers[n._destination]
  assert(dot_to(se,hole(se).fov_direction,e:position())>0.99)
end)
case("a target that ducks for a moment keeps the shooter up; a lost one turns into a lookout",function()
  local n,e,r,st=setup(); update(n,e,r,st)
  for _=1,4 do n.ammo[1]=n.ammo[1]-1; update(n,e,r,st) end
  assert(n._command=="fire")
  n.can_see=false; n.mem_at=F.time()-20000
  update(n,e,r,st,500); assert(n._command=="fire","a short loss of sight keeps the fire pose")
  update(n,e,r,st,2000); assert(n._command=="lookout","without sight or real evidence it only looks out")
end)
case("a recently seen enemy behind cover is suppressed from the fire pose and counts as covering fire",function()
  local n,e,r,st=setup(); update(n,e,r,st)
  for _=1,4 do n.ammo[1]=n.ammo[1]-1; update(n,e,r,st) end
  n.can_see=false; n.mem_at=F.time(); Q.note_evidence(e:id(),F.time())
  r.firing=nil; update(n,e,r,st,2500)
  assert(n._command=="fire" and r.firing,"real evidence and a clear lane keep suppressive fire")
  n.mem_at=F.time()-9000; F.advance(9000)
  r.firing=nil; update(n,e,r,st); assert(n._command~="fire" and not r.firing,"no fire at a stale ghost")
end)
case("under dense fire a corner shooter ducks behind the wall instead of exposing himself",function()
  local n,e,r,st=setup(); walls({{serial-5,1,serial+0.4,1,2}}); st.kind="corner"
  assert(update(n,e,r,st)); update(n,e,r,st)
  Q.on_hit(n,e,F.time()); F.advance(250); Q.on_hit(n,e,F.time())
  update(n,e,r,st); assert(n._command=="idle","pressure hides the corner shooter")
  update(n,e,r,st,1500); assert(n._command=="fire","the corner shooter resumes as the short duck completes")
end)
case("a defender who loses sight for a moment after a long fight keeps his seat",function()
  local n,e,r,st=setup(); update(n,e,r,st)
  for _=1,48 do n.ammo[1]=n.ammo[1]-1; if n.ammo[1]<2 then n.ammo[1]=30 end; update(n,e,r,st) end
  n.can_see=false; n.mem_at=F.time()-20000
  update(n,e,r,st,1000); assert(SC.owns(n:id()),"a brief loss of sight after 12 s is not a useless seat")
end)
case("between fire phases the shooter stays behind the wall long enough to be seen",function()
  local n,e,r,st=setup(); update(n,e,r,st)
  for _=1,3 do n.ammo[1]=n.ammo[1]-1; update(n,e,r,st) end
  local started
  for _=1,40 do update(n,e,r,st); if n._command=="idle" then started=F.time(); break end end
  assert(started,"the fire phase ends")
  local ducked=0
  while n._command=="idle" and ducked<5000 do update(n,e,r,st,100); ducked=ducked+100 end
  assert(ducked>=1300,"the duck lasts the hide time plus the animation ("..ducked.." ms)")
  assert(n._command=="fire","and the shooter comes back up")
end)
case("a wall higher than the actual rise pose stays in ordinary combat",function()
  local n,e,r,st=setup(); walls({{serial-5,1,serial+5,1,1.5}})
  assert(not update(n,e,r,st),"a 1.35 m head cannot fire over a 1.5 m wall")
end)
case("unknown model, pistol and sniper retain ordinary combat",function()
  local n,e,r,st=setup(); n.visual="actors\\unsupported"; assert(not update(n,e,r,st))
  n.visual=visual; n.weapon_name="wpn_pm"; F.advance(3500); assert(not update(n,e,r,st))
  n.weapon_name="wpn_svd"; local old=IsSniper; IsSniper=function(w) return rawequal(w,n.wpn) end
  F.advance(3500); assert(not update(n,e,r,st)); IsSniper=old
end)
case("native entry timeout clears its goal and reserves no permanent seat",function()
  local n,e,r,st=setup(); n.delay_entry=true; assert(update(n,e,r,st))
  F.advance(7000); update(n,e,r,st); assert(not SC.owns(n:id()) and not n._only and n._destination==nil)
end)
case("a delayed client spawn is awaited before setting a native destination",function()
  local n,e,r,st=setup(); auto_online=false; assert(update(n,e,r,st)); assert(not n._destination)
  update(n,e,r,st,500); assert(SC.owns(n:id()),"a pending client is not mistaken for a destroyed cover")
  F.advance(3500); update(n,e,r,st); assert(not SC.owns(n:id()))
end)
case("a moving fire team exits its pose before ordinary movement resumes",function()
  local n,e,r,st=setup(); update(n,e,r,st); n.delay_exit=true; r.role="move"
  assert(update(n,e,r,st) and SC.owns(n:id())); assert(not n._only and n._destination==nil)
  n._current=nil; SC.maintain_npc(n,F.time()); assert(not SC.owns(n:id()))
end)
case("new enemy direction invalidates a once useful cover",function()
  local n,e,r,st=setup(); update(n,e,r,st); e.pos=F.vec(serial+40,0)
  update(n,e,r,st); assert(not SC.owns(n:id()))
end)
case("a hit hides the native shooter and preserves the safety pause",function()
  local n,e,r,st=setup(); update(n,e,r,st); st.hit=F.time()+1; update(n,e,r,st)
  assert(n._command=="idle"); update(n,e,r,st,500); assert(n._command=="idle")
end)
case("a friendly crossing blocks both the controller and the native callback",function()
  local n,e,r,st=setup(); update(n,e,r,st)
  local _,friends=F.squad("crossing",serial,10,1,1); Q.track(friends[1],F.time(),true)
  n._selector(n); assert(n._command=="idle")
end)
case("idle and reload pauses do not consume the no-shot recovery budget",function()
  local n,e,r,st=setup(); update(n,e,r,st); n.gun_state=14
  for _=1,48 do update(n,e,r,st) end
  assert(SC.owns(n:id()))
end)
case("an eligible native shooter that never fires falls back",function()
  local n,e,r,st=setup(); update(n,e,r,st)
  for _=1,70 do if not SC.owns(n:id()) then break end; update(n,e,r,st) end
  assert(not SC.owns(n:id()))
end)
case("real ammo samples keep a working animated position",function()
  local n,e,r,st=setup(); update(n,e,r,st)
  for _=1,70 do n.ammo[1]=n.ammo[1]-1; if n.ammo[1]<2 then n.ammo[1]=30 end; update(n,e,r,st) end
  assert(SC.owns(n:id()))
end)
case("the last working covering rifle does not duck on a timer",function()
  local n,e,r,st=setup(); update(n,e,r,st)
  for _=1,40 do
    n.ammo[1]=n.ammo[1]-1; if n.ammo[1]<2 then n.ammo[1]=30 end
    update(n,e,r,st); assert(n._command=="fire","real fire continues until another rifle can cover")
  end
end)
case("a hidden target without fresh combat evidence receives no blind fire",function()
  local n,e,r,st=setup(); update(n,e,r,st); n.can_see=false; F.advance(7000)
  update(n,e,r,st); assert(n._command~="blind")
end)
case("cleanup never deletes a cover during delayed native exit",function()
  local n,e,r,st=setup(); update(n,e,r,st); local name=n._current
  n.delay_exit=true; SC.release(n,F.time()); F.advance(35000); SC.maintain()
  assert(se_smart_cover.registered_smartcovers[name] and #released==0)
  n._current=nil; SC.maintain_npc(n,F.time()); F.advance(35000); SC.maintain()
  assert(not se_smart_cover.registered_smartcovers[name] and #released==1)
end)
case("pool limit stops new objects",function()
  local n,e,r,st=setup({animated_cover_pool=0}); assert(not update(n,e,r,st)); assert(next(servers)==nil)
end)
case("real coordinator preserves control of its own native occupant",function()
  local n,e,r,st,sq=setup(); update(n,e,r,st)
  F.callbacks.npc_on_update(n,db.storage[n:id()])
  assert(F.M.get_role(n:id())~=nil,"native occupant remains in its squad's combat decision")
end)

case("real blind fire is a short burst with fresh hostile evidence",function()
  local n,e,r,st=setup(); update(n,e,r,st); n.can_see=false
  Q.note_evidence(e:id(),F.time()); Q.on_hit(n,e,F.time()); F.advance(250); Q.on_hit(n,e,F.time())
  update(n,e,r,st); assert(n._command=="blind","fresh pressure and a clear muzzle lane allow the actual no-look pose")
  -- Entry alone is 0.7 s; a request must survive long enough for a native burst to start.
  for _=1,4 do update(n,e,r,st) end
  assert(n._command=="blind")
  for _=1,6 do n.ammo[1]=n.ammo[1]-1; update(n,e,r,st) end
  assert(n._command~="blind","the blind burst ends before another one can start")
end)
case("a blind pose with no sampled shots times out",function()
  local n,e,r,st=setup(); update(n,e,r,st); n.can_see=false
  Q.note_evidence(e:id(),F.time()); Q.on_hit(n,e,F.time()); F.advance(250); Q.on_hit(n,e,F.time())
  update(n,e,r,st); assert(n._command=="blind")
  for _=1,15 do Q.note_evidence(e:id(),F.time()); update(n,e,r,st) end
  assert(n._command~="blind")
end)
case("a corner without real no-look clips never pretends to fire blind",function()
  local n,e,r,st=setup(); walls({{serial-5,1,serial+0.4,1,2}}); st.kind="corner"; update(n,e,r,st)
  n.can_see=false; Q.note_evidence(e:id(),F.time()); Q.on_hit(n,e,F.time()); F.advance(250); Q.on_hit(n,e,F.time())
  update(n,e,r,st); assert(n._command~="blind")
end)
case("native entry stores and restores the actual state-manager ownership",function()
  local n,e,r,st=setup(); local storage=db.storage[n:id()]; local old_cover={cover_name="previous"}
  storage.smartcover=old_cover; storage.state_mgr={target_state="idle"}
  local old=state_mgr.set_state
  state_mgr.set_state=function(npc,state,...) storage.state_mgr.target_state=state; return old(npc,state,...) end
  update(n,e,r,st); assert(storage.state_mgr.target_state=="smartcover" and storage.smartcover.cover_name==n._destination)
  SC.release(n,F.time()); assert(storage.smartcover==old_cover and storage.state_mgr.target_state=="idle")
  state_mgr.set_state=old
end)
case("a later story scheme cannot be overwritten by native-cover cleanup",function()
  local n,e,r,st=setup(); update(n,e,r,st); local storage=db.storage[n:id()]
  local story={cover_name="new_story"}; storage.smartcover=story; storage.state_mgr={target_state="story"}
  SC.release(n,F.time()); assert(storage.smartcover==story and storage.state_mgr.target_state=="story")
end)
case("a later native story goal keeps its destination and target selector",function()
  local n,e,r,st=setup(); update(n,e,r,st); local storage=db.storage[n:id()]
  local story={cover_name="new_story"}; storage.smartcover=story; storage.state_mgr={target_state="smartcover"}
  local callback=function() end
  n._destination,n._current,n._selector="new_story","new_story",callback
  SC.release(n,F.time())
  assert(n._destination=="new_story" and n._selector==callback and n._only and not SC.owns(n:id()))
  assert(storage.smartcover==story and storage.state_mgr.target_state=="smartcover")
end)
case("a blocked muzzle never receives blind fire even under heavy pressure",function()
  local n,e,r,st=setup(); update(n,e,r,st); n.can_see=false
  walls({{serial-5,1,serial+5,1,1},{serial-5,10,serial+5,10,3}})
  Q.note_evidence(e:id(),F.time()); Q.on_hit(n,e,F.time()); F.advance(250); Q.on_hit(n,e,F.time())
  update(n,e,r,st); assert(n._command~="blind")
end)
case("a saved temporary native goal exits safely when its Lua owner restarts",function()
  local n,e,r,st=setup(); update(n,e,r,st); n.delay_exit=true
  SC.reset(); SC.maintain_npc(n,F.time())
  assert(n._destination==nil and not n._only and SC.owns(n:id()))
  n._current=nil; SC.maintain_npc(n,F.time()); assert(not SC.owns(n:id()))
end)
case("foreign script cover ownership is preserved during recovery",function()
  local n,e,r,st=setup(); n._destination="story_cover"; n._current="story_cover"
  local se=create("smart_cover",n:position(),n:level_vertex_id(),1)
  se_smart_cover.registered_smartcovers.story_cover=se
  SC.maintain_npc(n,F.time()); assert(n._destination=="story_cover" and not SC.owns(n:id()))
end)
case("one seat has one owner; after exit another shooter can reuse it",function()
  local n,e,r,st=setup(); update(n,e,r,st); local name=n._destination
  local _,friends=F.squad("second_shooter",serial,0,1,1); local other=friends[1]
  other.pos=F.vec(serial,0); F.engage({other},{e}); Q.observe(other,e,F.time())
  local rr={role="hold",anchor=other:level_vertex_id(),enemy_pos=e:position()}
  local ss={vid=other:level_vertex_id(),kind="window",at_cover=true}
  assert(not update(other,e,rr,ss),"an occupied seat cannot be taken or cloned")
  SC.release(n,F.time()); F.advance(3500)
  assert(update(other,e,rr,ss) and other._destination==name,"the same safe cover is reused after its owner exits")
end)
case("a map cover on the same vertex is never overwritten by a generated object",function()
  local n,e,r,st=setup(); create("smart_cover",n:position(),st.vid,1)
  local before=next_id
  assert(not update(n,e,r,st) and next_id==before)
end)

for _, entry in ipairs(level_inventory) do
  case("level " .. entry.name .. " generates missing local cover and preserves authored cover",function()
    local n,e,r,st=setup(nil,entry)
    local existing
    if entry.existing_combat > 0 then
      existing=create("smart_cover",F.vec(serial+100,0),st.vid+100,entry.game_vertex)
      existing._description="combat_front"; existing.loopholes={stand_front_left=true}
      clients[existing.id]=existing
    end
    assert(update(n,e,r,st),"a shipped level must be eligible without a level-specific allowlist")
    local se=se_smart_cover.registered_smartcovers[n._destination]
    assert(se.m_game_vertex_id==entry.game_vertex and se.m_level_vertex_id==st.vid)
    assert(se.data.game_vertex_id==entry.game_vertex and se._description=="gw_tactical_low")
    if existing then assert(servers[existing.id] and existing._description=="combat_front") end
  end)
end

case("a new level outside the audit inventory inherits the same fallback",function()
  graph_levels[60000]=99
  local entry={game_vertex=60000,name="future_custom_level"}
  local n,e,r,st=setup(nil,entry)
  assert(update(n,e,r,st) and se_smart_cover.registered_smartcovers[n._destination].m_game_vertex_id==60000)
end)

case("equal local coordinates and vertices on another level cannot block new cover",function()
  local n,e,r,st=setup({animated_cover_pool=1}); update(n,e,r,st)
  local old_name=n._destination
  local other=level_inventory[2]; active_gvid,active_name=other.game_vertex,other.name
  local _,friends=F.squad("next_level",serial,0,1,1); local n2=friends[1]
  n2.pos,n2.gvid=F.vec(serial,0),active_gvid
  local _,foes=F.enemies(serial,45,1); local e2=foes[1]; e2.gvid=active_gvid
  F.engage({n2},{e2}); Q.observe(n2,e2,F.time())
  local r2={role="hold",anchor=n2:level_vertex_id(),enemy_pos=e2:position()}
  local st2={vid=n2:level_vertex_id(),kind="window",at_cover=true}
  assert(update(n2,e2,r2,st2,600),"another level has its own free pool and local vertex namespace")
  assert(n2._destination~=old_name and se_smart_cover.registered_smartcovers[n2._destination].m_game_vertex_id==active_gvid)
  assert(servers[se_smart_cover.registered_smartcovers[old_name].id],"an inactive cover is not taken or deleted")
  SC.release(n,F.time()); F.advance(35000); SC.maintain()
  assert(se_smart_cover.registered_smartcovers[old_name],"cleanup defers inactive levels whose occupants are unavailable")
  active_gvid,active_name=level_inventory[1].game_vertex,level_inventory[1].name
  F.advance(6000); SC.maintain()
  assert(not se_smart_cover.registered_smartcovers[old_name],"returning to an inactive level permits safe cleanup")
end)

case("an authored cover at identical coordinates on a different level stays independent",function()
  local n,e,r,st=setup(); local other=level_inventory[2]
  local authored=create("smart_cover",n:position(),st.vid,other.game_vertex)
  assert(update(n,e,r,st),"a foreign level's vertex is not a collision on the current level")
  assert(servers[authored.id] and se_smart_cover.registered_smartcovers[n._destination].m_game_vertex_id==active_gvid)
end)

case("the current level still obeys its own object limit after a full pool elsewhere",function()
  local n,e,r,st=setup({animated_cover_pool=1}); update(n,e,r,st); SC.release(n,F.time())
  local other=level_inventory[2]; active_gvid,active_name=other.game_vertex,other.name
  n.gvid,e.gvid=active_gvid,active_gvid; F.advance(3500); assert(update(n,e,r,st))
  SC.release(n,F.time())
  local before=next_id
  n.pos,e.pos=F.vec(serial+20,0),F.vec(serial+20,45)
  r.anchor,st.vid=n:level_vertex_id(),n:level_vertex_id(); walls({{serial+15,1,serial+25,1,1}})
  F.advance(3500); assert(not update(n,e,r,st) and next_id==before)
end)

case("a pending native entry is cancelled when its fighter changes level",function()
  local n,e,r,st=setup(); auto_online=false; assert(update(n,e,r,st))
  local other=level_inventory[2]; n.gvid,active_gvid,active_name=other.game_vertex,other.game_vertex,other.name
  assert(not update(n,e,r,st) and not SC.owns(n:id()) and not n._destination)
  assert(not SC.holds(n,e,e:position(),F.time()))
end)

case("a small post update preserves the native entry while the engine is still approaching",function()
  local n,e,r,st=setup(); n.delay_entry=true; assert(update(n,e,r,st))
  local name=n._destination
  for k=1,8 do
    r.anchor=level.vertex_id(F.vec(serial+(k%3),0))
    assert(update(n,e,r,st),"a small recalculation cannot cancel a pending entry")
    assert(n._destination==name and SC.owns(n:id()))
  end
  n._current=name
  assert(update(n,e,r,st) and n._command=="fire")
end)
case("an occupied animated cover survives a nearby post change",function()
  local n,e,r,st=setup(); r.role="cover"; assert(update(n,e,r,st))
  local name=n._destination
  r.anchor=level.vertex_id(F.vec(serial+3,0))
  assert(update(n,e,r,st) and n._destination==name and SC.owns(n:id()))
end)
case("a distant new post still makes the native shooter leave",function()
  local n,e,r,st=setup(); assert(update(n,e,r,st))
  r.anchor=level.vertex_id(F.vec(serial+20,0))
  assert(not update(n,e,r,st) and not SC.owns(n:id()) and not n._destination)
end)
case("an explicit support relocation leaves even when the new post is nearby",function()
  local n,e,r,st=setup(); assert(update(n,e,r,st))
  r.anchor=level.vertex_id(F.vec(serial+3,0)); r.support=true
  assert(update(n,e,r,st) and SC.owns(n:id()))
  n.can_see=false; F.advance(6500); r.anchor=level.vertex_id(F.vec(serial+4,0))
  assert(not update(n,e,r,st) and not SC.owns(n:id()))
end)
case("global smart cover scans never call stalker native methods on the actor",function()
  local n,e,r,st=setup(); assert(update(n,e,r,st))
  db.actor.is_stalker=true -- the real IsStalker also returns true for script_actor
  db.actor.get_dest_smart_cover_name=function() error("native stalker method called on the actor") end
  db.actor.in_smart_cover=function() error("native stalker method called on the actor") end
  db.storage[0]={object=db.actor}
  SC.maintain_npc(db.actor,F.time())
  SC.release(n,F.time()); F.advance(35000); SC.maintain()
end)

case("fire before entry is not logged as sampled fire from the native pose",function()
  local n,e,r,st=setup({debug=true})
  local original,logged=printf,0
  printf=function(fmt,...) if fmt:find("sampled rounds from animated cover",1,true) then logged=logged+1 end end
  Q.order(n,e:position(),F.time()); n.ammo[1]=n.ammo[1]-1
  assert(update(n,e,r,st)); assert(logged==0,"a pre-entry shot is not a shot from the pose")
  update(n,e,r,st); n.ammo[1]=n.ammo[1]-1; update(n,e,r,st)
  printf=original
  assert(logged==1,"later sampled rounds are logged once")
end)


case("entry animation is not a ready pose or a firing phase",function()
  local n,e,r,st=setup();n.entry_animation=true
  for _=1,16 do
    assert(update(n,e,r,st));assert(n:in_smart_cover() and not n:smart_cover_entered())
    assert(n._command~="fire" and not r.firing,"mode alone cannot start firing timers or claim covering fire")
  end
  n.entry_animation=false;assert(update(n,e,r,st));assert(n._command=="fire")
end)
case("an entry animation that never finishes has a bounded attempt",function()
  local n,e,r,st=setup();n.entry_animation=true
  for _=1,29 do if not update(n,e,r,st) then break end end
  assert(not SC.owns(n:id()),"native mode cannot conceal an endless entry animation")
end)
case("a slow entry finishes its first actual burst before ducking",function()
  local n,e,r,st=setup();n.entry_animation=true
  for _=1,24 do assert(update(n,e,r,st)) end
  n.entry_animation=false;assert(update(n,e,r,st))
  local ready=F.time();local fired,first=0
  for _=1,14 do
    assert(n._command=="fire","a six-second approach cannot consume the first fire phase before the native aim transition")
    if F.time()-ready>=1750 then
      n.ammo[1]=n.ammo[1]-1;fired=fired+1;first=first or F.time()
    end
    assert(update(n,e,r,st))
  end
  assert(fired>=6 and F.time()-first>=1500,"the initial native burst gets a real firing window")
end)
case("an observed ready pose gets time to fire across post recalculations",function()
  local n,e,r,st=setup();n.entry_animation=true;assert(update(n,e,r,st))
  F.advance(5750);n.entry_animation=false;assert(update(n,e,r,st))
  F.advance(3500)
  assert(SC.holds(n,e,e:position(),F.time()),"the attempt is measured from the ready pose, not the approach")
  F.advance(13000)
  assert(not SC.holds(n,e,e:position(),F.time()),"an unproductive pose cannot retain its post forever")
end)
case("slow samples still confirm real rounds from the ready native pose",function()
  local n,e,r,st=setup({debug=true});n.ammo[1]=1000
  local original,logged=printf,0
  printf=function(fmt,...) if fmt:find("sampled rounds from animated cover",1,true) then logged=logged+1 end end
  assert(update(n,e,r,st))
  for _=1,18 do
    if n._command=="fire" then n.ammo[1]=n.ammo[1]-1 end
    assert(update(n,e,r,st,1000))
  end
  printf=original
  assert(logged==1,"a fresh native magazine decrease is visible even if the old 500ms support order expired")
end)
case("a short lookout can reacquire a recently known target after entry",function()
  local n,e,r,st=setup();n.can_see=false;n.memory_time=function() return F.time()-12000 end;F.advance(7000)
  assert(update(n,e,r,st));assert(n._command=="lookout" and not r.firing,"a bounded visual check is not blind fire")
  update(n,e,r,st,2000);assert(n._command=="idle" and not r.firing,"the visual check does not refresh its own evidence")
end)
case("incoming pressure cancels the post-entry visual check",function()
  local n,e,r,st=setup();n.can_see=false;n.memory_time=function() return F.time()-12000 end;F.advance(7000)
  local old=Q.under_fire;Q.under_fire=function() return true end
  assert(update(n,e,r,st));assert(n._command=="idle" and not r.firing)
  Q.under_fire=old
end)
case("native magazines still empty and reload through a full fire-hide cycle",function()
  local n,e,r,st=setup();n.ammo[1]=10;assert(update(n,e,r,st))
  local reload_at,rounds,reloads,hides=nil,0,0,0
  for _=1,160 do
    if reload_at and F.time()>=reload_at then n.ammo[1]=10;n.gun_state=1;reload_at=nil;reloads=reloads+1 end
    if not reload_at and n._command=="fire" and n.ammo[1]>0 then
      n.ammo[1]=n.ammo[1]-1;rounds=rounds+1
      if n.ammo[1]==0 then n.gun_state=14;reload_at=F.time()+2500 end
    end
    if n._command=="idle" then hides=hides+1 end
    assert(update(n,e,r,st))
  end
  assert(rounds>=20 and reloads>=2 and hides>0,"finite magazines, reload pauses and visible hide phases coexist")
end)

case("low HP leaves native SmartCover before IsWounded can become true",function()
  local n,e,r,st=setup();assert(update(n,e,r,st) and n:in_smart_cover())
  assert(not n.lying);n.health=.1
  SC.maintain_npc(n,F.time())
  assert(not SC.owns(n:id()) and not n._only and not n._destination and not n:in_smart_cover(),
    "native cover must yield to the wounded scheme, which cannot run while in SmartCover")
end)
case("wound exit retains its claim until the native exit animation finishes",function()
  local n,e,r,st=setup();assert(update(n,e,r,st));n.delay_exit=true;n.health=.1
  SC.maintain_npc(n,F.time())
  assert(SC.owns(n:id()) and not n._only and not n._destination and n:in_smart_cover())
  n._current=nil;SC.maintain_npc(n,F.time());assert(not SC.owns(n:id()))
end)

local function trunk(cx, cz, radius)
  local sides = {}
  for i = 0, 11 do
    local a, b = i * math.pi / 6, (i + 1) * math.pi / 6
    sides[#sides+1] = {cx+radius*math.cos(a), cz+radius*math.sin(a),
      cx+radius*math.cos(b), cz+radius*math.sin(b), 5, tree = true}
  end
  return sides
end

case("a tree trunk with a walkable side step uses a firing pose through foliage", function()
  local n,e,r,st=setup()
  local scene=trunk(serial-0.18,1.46,0.47)
  scene[#scene+1]={serial-6,5,serial+6,5,3,passable=true,[6]="reed"}
  walls(scene); st.kind="corner"
  local squad = F.scheme(n)
  squad.st.bad = {}
  squad.act:pick(n,r,e:position(),F.time(),st.vid)
  assert(squad.st.kind=="corner" and squad.st.vid==st.vid and squad.st.peek_vid,
    "the normal position selector finds the protected post through foliage")
  assert(update(n,e,r,st), "native controller accepts the same post")
  local se=se_smart_cover.registered_smartcovers[n._destination]
  assert(se:description()=="gw_tactical_tree_left")
  assert(dot_to(se,hole(se).fov_direction,e:position())>0.99)
  assert(dot_to(se,hole(se).enter_direction,e:position())< -0.99, "back to the trunk in the hide phase")
  local lookout=hole(se).actions.lookout.animations
  assert(lookout.idle[1]=="loophole_4_attack_idle_0" and not lookout.shoot)
  assert(not hole(se).actions.fire_no_lookout)
end)

case("a tree trunk can use the opposite side-step animation", function()
  local n,e,r,st=setup()
  walls(trunk(serial+0.32,1.46,0.41)); st.kind="corner"
  assert(update(n,e,r,st))
  assert(se_smart_cover.registered_smartcovers[n._destination]:description()=="gw_tactical_tree_right")
end)

case("a tree trunk can be used when the ordinary classification is window or open", function()
  for _,kind in ipairs({"window","open"}) do
    local n,e,r,st=setup()
    walls(trunk(serial-0.18,1.46,0.47)); st.kind=kind
    assert(update(n,e,r,st), "the trunk pose is a fallback for " .. kind)
    assert(se_smart_cover.registered_smartcovers[n._destination]:description()=="gw_tactical_tree_left")
  end
end)

case("a thin tree trunk and a passable canopy do not protect a fighter", function()
  local n,e,r,st=setup()
  walls(trunk(serial,1.45,0.15)); st.kind="corner"
  assert(not SC.tree_peek(n,st.vid,e:position()))
  assert(not update(n,e,r,st))
  local leaves=trunk(serial,1.45,0.5)
  for _,side in ipairs(leaves) do side.passable=true end
  walls(leaves)
  assert(not SC.tree_peek(n,st.vid,e:position()))
  assert(not update(n,e,r,st))
end)

case("a tree trunk is rejected if the fighter cannot reach either side", function()
  local n,e,r,st=setup()
  local scene=trunk(serial-0.18,1.46,0.47)
  scene[#scene+1]={serial-0.4,-0.5,serial-0.4,0.5,2}
  scene[#scene+1]={serial+0.4,-0.5,serial+0.4,0.5,2}
  walls(scene); st.kind="corner"
  assert(not SC.tree_peek(n,st.vid,e:position()))
  assert(not update(n,e,r,st))
end)

case("tree trunk fire checks the ally corridor at the peek muzzle", function()
  local n,e,r,st=setup()
  walls(trunk(serial-0.18,1.46,0.47)); st.kind="corner"
  local old=Q.safe_lane
  local seen
  Q.safe_lane=function(_,_,_,from) seen=from; return false end
  assert(update(n,e,r,st))
  Q.safe_lane=old
  assert(seen and seen.y>1 and math.abs(seen.x-serial)>0.5)
  assert(n._command=="idle" and not r.firing, "an ally in the firing corridor prevents a shot")
end)

case("a flank move can invalidate a previously protected tree trunk", function()
  local n,e,r,st=setup()
  walls(trunk(serial-0.18,1.46,0.47)); st.kind="corner"
  assert(update(n,e,r,st))
  e.pos.x=e.pos.x+22
  update(n,e,r,st)
  assert(not SC.owns(n:id()),"the enemy moved around the trunk inside the old firing sector")
end)

case("a tree trunk is abandoned if the side step never finds the enemy", function()
  local n,e,r,st=setup()
  walls(trunk(serial-0.18,1.46,0.47)); st.kind="corner"
  n.see=function() return false end
  n.memory_time=function() return 0 end
  assert(update(n,e,r,st) and SC.owns(n:id()))
  for _=1,7 do update(n,e,r,st,1000) end
  assert(not SC.owns(n:id()), "a blind tree position should fall back without waiting the full hold interval")
end)

case("dense foliage before the eyes in the side step blocks a tree trunk pose", function()
  -- Cordon 2026-11-07: the step cleared the trunk, but a crown layer 0.4 m before the face (vision 0.2 < 0.4)
  -- kept the engine sight blind; the fighter fired only at the remembered spot.
  for _,density in ipairs({0.2, 0.6}) do
    local n,e,r,st=setup()
    local scene=trunk(serial-0.18,1.46,0.47)
    scene[#scene+1]={serial-6,2.4,serial+6,2.4,3,passable=true,vis=density}
    walls(scene); st.kind="corner"
    local dense=density<0.4
    assert((SC.tree_peek(n,st.vid,e:position())==nil)==dense, "tree_peek follows the engine sight")
    assert((not update(n,e,r,st))==dense, "a trunk pose needs eyes that see the enemy from the step")
    if not dense then
      assert(se_smart_cover.registered_smartcovers[n._destination]:description()=="gw_tactical_tree_left")
    end
  end
end)

case("without the vision query a tree trunk pose needs an ordinary clear eye ray", function()
  local saved=level.ray_vision_transparency
  level.ray_vision_transparency=nil
  local ok,err=pcall(function()
    local n,e,r,st=setup()
    local scene=trunk(serial-0.18,1.46,0.47)
    scene[#scene+1]={serial-6,5,serial+6,5,3,passable=true}
    walls(scene); st.kind="corner"
    assert(not SC.tree_peek(n,st.vid,e:position()), "an old engine treats foliage before the eyes as a wall")
    assert(not update(n,e,r,st))
    n,e,r,st=setup()
    walls(trunk(serial-0.18,1.46,0.47)); st.kind="corner"
    assert(update(n,e,r,st), "a clear eye line still works on an old engine")
  end)
  level.ray_vision_transparency=saved
  assert(ok,err)
end)

case("a corner whose trunk has no seeing side step keeps the ordinary corner pose", function()
  local saved=level.ray_vision_transparency
  -- Blind only the trunk step eyes (1.44-1.55 m); the corner pose looks from 1.5 and 1.35 m.
  level.ray_vision_transparency=function(from,direction,range)
    if math.abs(from.y-1.5)>0.01 and math.abs(from.y-1.35)>0.01 then return 0 end
    return saved(from,direction,range)
  end
  local ok,err=pcall(function()
    local n,e,r,st=setup(); walls({{serial-5,1,serial+0.4,1,2,tree=true}}); st.kind="corner"
    assert(not SC.tree_peek(n,st.vid,e:position()), "the trunk pose is blind here")
    assert(update(n,e,r,st), "the corner geometry is still tried")
    local d=se_smart_cover.registered_smartcovers[n._destination]:description()
    assert(d=="gw_tactical_corner" or d=="gw_tactical_corner_right", d)
  end)
  level.ray_vision_transparency=saved
  assert(ok,err)
end)

case("a window can step closer to the real wall without changing floor",function()
  local n,e,r,st=setup()
  walls({{serial-5,3,serial+5,3,1.0}})
  assert(update(n,e,r,st) and n._destination,"the fighter at a rear window can take a reachable pose by the wall")
  local seat=se_smart_cover.registered_smartcovers[n._destination]
  assert(seat.position.z>=1 and seat.position.z<=2.8 and n._command=="fire")
end)

case("blocked approach links are rejected before creating a cover seat",function()
  local n,e,r,st=setup()
  walls({{serial-5,3,serial+5,3,1.0}})
  local origin=n:level_vertex_id()
  local fn=level.vertex_in_direction
  level.vertex_in_direction=function() return origin end
  local result=update(n,e,r,st)
  level.vertex_in_direction=fn
  assert(not result and not n._destination and not next(servers))
end)

case("delayed clients still get the full native animation budget",function()
  local n,e,r,st=setup();auto_online=false;n.entry_animation=true
  assert(update(n,e,r,st) and not n._destination)
  F.advance(2500)
  local id,se=next(servers);clients[id]=se
  assert(update(n,e,r,st) and n._destination)
  local destination=n._destination
  F.advance(4300)
  SC.maintain_npc(n,F.time())
  assert(n._only and n._destination==destination, "maintenance must keep the original entry command")
  assert(update(n,e,r,st) and SC.owns(n:id()) and not r.firing, "client wait and a slow update must not abort valid entry")
  n.entry_animation=false
  assert(update(n,e,r,st) and n._command=="fire")
end)

case("an entrant without movement releases its native goal early",function()
  local n,e,r,st=setup();n.delay_entry=true
  assert(update(n,e,r,st) and n._destination)
  assert(not update(n,e,r,st,3400) and not SC.owns(n:id()) and not n._only,
    "a fighter stuck before the entry animation returns to ordinary positioning")
end)

case("a briefly obstructed firing line ducks then resumes the same seat",function()
  local n,e,r,st=setup()
  assert(update(n,e,r,st) and n._command=="fire")
  local old=n._destination
  walls({{serial-5,1,serial+5,1,1.0},{serial-5,12,serial+5,12,1.6}})
  assert(update(n,e,r,st) and n._destination==old and n._command=="idle")
  walls({{serial-5,1,serial+5,1,1.0}})
  assert(update(n,e,r,st,800) and n._destination==old and n._command=="fire")
  walls({{serial-5,1,serial+5,1,1.0},{serial-5,12,serial+5,12,1.6}})
  assert(update(n,e,r,st) and n._command=="idle")
  assert(not update(n,e,r,st,2600) and not SC.owns(n:id()),"an unusable firing line cannot retain the seat indefinitely")
end)

case("a fighter leaves a seat when an ally persistently blocks its muzzle",function()
  local n,e,r,st=setup()
  assert(update(n,e,r,st) and n._command=="fire")
  local _,friends=F.squad("sustained_blocker",serial,12,1,1)
  for _=1,6 do
    Q.track(friends[1],F.time(),true)
    assert(update(n,e,r,st,500) and n._command=="idle")
  end
  Q.track(friends[1],F.time(),true)
  assert(not update(n,e,r,st,2000) and not SC.owns(n:id()))
end)

case("a loaded animated rifle fires between repeated impacts",function()
  local n,e,r,st=setup();assert(update(n,e,r,st) and n._command=="fire")
  local original=n._destination
  local fired=0
  for _=1,24 do
    st.hit=F.time()+1
    Q.on_hit(n,e,F.time())
    update(n,e,r,st)
    if n._command=="fire" then fired=fired+1;n.ammo[1]=n.ammo[1]-1 end
  end
  assert(fired>=9 and n._destination==original,"the rifle keeps a usable firing seat and answers repeated hits")
end)

case("ownership foreign pending destination is preserved", function()
  local n,e,r,st=setup()
  local foreign=function() end
  n._destination, n._selector, n._only = "other_cover", foreign, true
  assert(not update(n,e,r,st), "foreign pending destination must prevent takeover")
  assert(n._destination=="other_cover" and n._selector==foreign and n._only and not SC.owns(n:id()))
end)
case("ownership step relinquishes after destination changes", function()
  local n,e,r,st=setup(); assert(update(n,e,r,st))
  local storage=db.storage[n:id()]; local story={cover_name="other_cover"}
  storage.smartcover=story
  local foreign=function() end
  n._destination,n._selector,n._target="other_cover",foreign,"foreign_target"
  assert(not update(n,e,r,st) and not SC.owns(n:id()))
  assert(n._destination=="other_cover" and n._selector==foreign and n._target=="foreign_target" and n._only)
  assert(storage.smartcover==story)
end)
case("ownership maintenance relinquishes after destination changes", function()
  local n,e,r,st=setup(); assert(update(n,e,r,st))
  local storage=db.storage[n:id()]; local story={cover_name="other_cover"}
  storage.smartcover=story
  local foreign=function() end
  n._destination,n._selector,n._target="other_cover",foreign,"foreign_target"
  SC.maintain_npc(n,F.time())
  assert(not SC.owns(n:id()))
  assert(n._destination=="other_cover" and n._selector==foreign and n._target=="foreign_target" and n._only)
  assert(storage.smartcover==story)
end)


case("authored scheme binds after the temporary cover descriptor is released", function()
  local n, e, r, st = setup()
  local storage = db.storage[n:id()]
  assert(update(n, e, r, st) and storage.smartcover and SC.owns(n:id()))
  local script_root = arg[1]:match("^(.*/)") or ""
  local logic = {
    assign_storage_and_bind = function()
      assert(storage.smartcover == nil, "the binder must not mistake a temporary descriptor for a bound scheme")
      assert(n._selector == nil and n._destination == nil, "native ownership is released before the new scheme binds")
      storage.smartcover = {}
      return storage.smartcover
    end,
    cfg_get_switch_conditions = function() return {} end,
    parse_condlist = function() return {} end,
    pick_section_from_condlist = function() return "authored_cover" end
  }
  local env = setmetatable({gw_smart_cover = SC, xr_logic = logic}, {__index = _G})
  env.class = function(name) return function() env[name] = {} end end
  setfenv(assert(loadfile(script_root .. "xr_smartcover.script")), env)()
  local ini = {
    line_exist = function() return true end,
    r_string_ex = function() return nil end,
    r_float_ex = function(_, _, _, default) return default end,
    r_bool_ex = function(_, _, _, default) return default end
  }
  env.set_scheme(n, ini, "smartcover", "authored")
  assert(storage.smartcover.cover_name == "authored_cover" and not SC.owns(n:id()))
end)

-- 2026-11-14: a seat near the post. The squad's post is rated by rays at chest and waist height; the blocker may
-- stand five metres ahead, while the animated pose needs a wall 0.65-1.8 m in front of the body (log 2026-11-13:
-- 7 entries against 383 refusals, 172 of them "no low wall within 2.1 m").
case("a low wall five metres ahead of the post is approached and used",function()
  local n,e,r,st=setup({animated_seat_reach=5})
  walls({{serial-5,5.3,serial+5,5.3,1.0}})
  assert(update(n,e,r,st) and n._destination,"the fighter walks up to the wall his post only looks over")
  local seat=se_smart_cover.registered_smartcovers[n._destination]
  assert(seat:description()=="gw_tactical_low" and seat.position.z>=3.5 and seat.position.z<=4.65,
    "the seat is a metre behind the wall: z = "..tostring(seat.position.z))
end)
case("a seat outside the bounds of the post is not taken",function()
  local n,e,r,st=setup({animated_seat_reach=5})
  walls({{serial-5,5.3,serial+5,5.3,1.0}})
  r.bound_origin,r.bound_limit=n:position(),2
  assert(not update(n,e,r,st),"the squad's bound keeps the fighter where he was told to be")
end)
case("a blocker farther than the reach stays a blocker",function()
  local n,e,r,st=setup()
  walls({{serial-5,7.5,serial+5,7.5,1.0}})
  assert(not update(n,e,r,st),"7.5 m ahead is another position, not a seat of this post")
  -- the miss is remembered: the same post and direction is not searched again at once
  local calls,fn=0,level.vertex_in_direction
  level.vertex_in_direction=function(...) calls=calls+1;return fn(...) end
  F.advance(3500);assert(not update(n,e,r,st))
  level.vertex_in_direction=fn
  assert(calls==0,"a failed search is not repeated for 20 s: "..calls.." grid queries")
end)
case("the reach setting switches the search off",function()
  local n,e,r,st=setup({animated_seat_reach=0})
  walls({{serial-5,5.3,serial+5,5.3,1.0}})
  assert(not update(n,e,r,st),"with animated_seat_reach = 0 only the post itself and the old short step are tried")
end)
case("a corner whose wall stands four metres ahead is taken at the wall",function()
  local n,e,r,st=setup({animated_seat_reach=5}); walls({{serial-5,4.0,serial+0.4,4.0,2}}); st.kind="corner"
  assert(update(n,e,r,st) and n._destination,"the fighter moves up to the wall and leans on its edge")
  local seat=se_smart_cover.registered_smartcovers[n._destination]
  assert(seat:description()=="gw_tactical_corner_right" and seat.position.z>=2.5 and seat.position.z<=3.6,
    "a corner seat a step behind the wall: "..seat:description().." z = "..tostring(seat.position.z))
end)
case("a low wall that starts a step to the side of the post is used",function()
  local n,e,r,st=setup()
  walls({{serial+0.55,1,serial+5,1,1.0}})
  assert(update(n,e,r,st) and n._destination,"one cell to the side the wall covers the whole body")
  local seat=se_smart_cover.registered_smartcovers[n._destination]
  assert(seat:description()=="gw_tactical_low" and seat.position.x>=serial+0.9,
    "the seat is behind the wall: x - post = "..tostring(seat.position.x-serial))
end)

case("repeated wound updates retain an exiting cover claim",function()
  local n,e,r,st=setup();assert(update(n,e,r,st));n.delay_exit=true;n.health=.1
  local name=n._current
  SC.maintain_npc(n,F.time());assert(SC.owns(n:id()) and n:in_smart_cover())
  F.advance(250);SC.maintain_npc(n,F.time())
  assert(SC.owns(n:id()),"repeated release must not discard the owner while the native cover is still in use")
  F.advance(35000);SC.maintain()
  assert(se_smart_cover.registered_smartcovers[name] and #released==0,"an occupied native cover is not retired")
  n._current=nil;SC.maintain_npc(n,F.time());assert(not SC.owns(n:id()),"the owner clears after real native exit")
end)

case("a slow native exit logs once and never frees the occupied cover",function()
  local n,e,r,st=setup({debug=true});assert(update(n,e,r,st));n.delay_exit=true
  local name=n._current;SC.release(n,F.time())
  local function warnings()
    local count=0
    for _,line in ipairs(F.logs()) do if line:find(n:name()..": native cover exit still pending",1,true) then count=count+1 end end
    return count
  end
  F.advance(7999);SC.maintain_npc(n,F.time());assert(warnings()==0)
  F.advance(1);SC.maintain_npc(n,F.time());assert(warnings()==1)
  F.advance(35000);SC.maintain_npc(n,F.time());SC.maintain()
  assert(warnings()==1 and SC.owns(n:id()) and se_smart_cover.registered_smartcovers[name])
  n._current=nil;SC.maintain_npc(n,F.time());assert(not SC.owns(n:id()))
end)

case("foreign handoff protects a displaced native occupant until actual exit",function()
  local n,e,r,st=setup();assert(update(n,e,r,st))
  local name=n._current;local cb=function() end
  n._destination,n._selector="story_cover",cb
  n.pos=F.vec(serial+10,0)
  SC.maintain_npc(n,F.time())
  assert(not SC.owns(n:id()) and n._destination=="story_cover" and n._selector==cb,
    "foreign scheme takes control immediately")
  F.advance(35000);SC.maintain_npc(n,F.time());SC.maintain()
  assert(se_smart_cover.registered_smartcovers[name] and #released==0,
    "the old object is protected even when its native occupant is over 3 metres away")
  n._current=nil;SC.maintain_npc(n,F.time());F.advance(6000);SC.maintain()
  assert(not se_smart_cover.registered_smartcovers[name],"object is retired after confirmed native exit")
end)

case("detached native claim is released on NPC destroy",function()
  local n,e,r,st=setup();assert(update(n,e,r,st));local name=n._current
  n._destination="story_cover";n.pos=F.vec(serial+10,0);SC.maintain_npc(n,F.time())
  n._current=nil;SC.forget(n:id())
  F.advance(35000);SC.maintain()
  assert(not se_smart_cover.registered_smartcovers[name],"destroy cleanup does not leave a stale detached guard")
end)

case("detached cover is not reused and occupies a bounded pool slot",function()
  local n,e,r,st=setup({animated_cover_pool=1});assert(update(n,e,r,st));local name=n._current
  local old=vector():set(n.pos);n._destination="story_cover";n.pos=F.vec(serial+10,0);SC.maintain_npc(n,F.time())
  local _,friends=F.squad("new_fighter",serial,0,1,1);local other=friends[1]
  other.pos=old;F.engage({other},{e});Q.observe(other,e,F.time())
  local rr={role="hold",anchor=other:level_vertex_id(),enemy_pos=e:position()}
  local ss={vid=other:level_vertex_id(),kind="window",at_cover=true}
  F.advance(35000);SC.maintain()
  assert(not update(other,e,rr,ss) and not other._destination,"detached seat cannot be reused or bypass the pool cap")
  assert(se_smart_cover.registered_smartcovers[name])
  n._current=nil;SC.maintain_npc(n,F.time());F.advance(6000);SC.maintain()
  assert(not se_smart_cover.registered_smartcovers[name],"pool slot is freed after native exit")
end)

case("death retains detached guard until explicit native destruction",function()
  local n,e,r,st=setup();assert(update(n,e,r,st));local name=n._current
  n._destination="story_cover";n.pos=F.vec(serial+10,0);SC.maintain_npc(n,F.time())
  n.dead=true;SC.forget(n:id());F.advance(35000);SC.maintain()
  assert(se_smart_cover.registered_smartcovers[name],"death alone cannot invalidate the native pointer")
  SC.forget(n:id(),true);n._current=nil;F.advance(6000);SC.maintain()
  assert(not se_smart_cover.registered_smartcovers[name],"native destruction clears the detached guard")
end)

case("ordinary occupant death retains the object until native destruction",function()
  local n,e,r,st=setup();assert(update(n,e,r,st));local name=n._current
  n.pos=F.vec(serial+10,0);n.dead=true;SC.forget(n:id())
  assert(not SC.owns(n:id()),"death releases coordinator control")
  F.advance(35000);SC.maintain();assert(se_smart_cover.registered_smartcovers[name])
  SC.forget(n:id(),true);n._current=nil;n._destination=nil;F.advance(6000);SC.maintain()
  assert(not se_smart_cover.registered_smartcovers[name],"native destroy frees the old seat")
end)

case("detached native guard survives controller reset until native exit",function()
  local n,e,r,st=setup();assert(update(n,e,r,st));local name=n._current
  n._destination="story_cover";n.pos=F.vec(serial+10,0);SC.maintain_npc(n,F.time())
  SC.reset();F.advance(35000);SC.maintain()
  assert(se_smart_cover.registered_smartcovers[name],"reset must not destroy a cover held by a native pointer")
  n._current=nil;SC.maintain_npc(n,F.time());F.advance(6000);SC.maintain()
  assert(not se_smart_cover.registered_smartcovers[name],"real native exit releases the retained reset guard")
end)

case("missing NPC storage alone does not prove native destruction",function()
  local n,e,r,st=setup();assert(update(n,e,r,st));local name=n._current
  n._destination="story_cover";n.pos=F.vec(serial+10,0);SC.maintain_npc(n,F.time())
  local storage=db.storage[n:id()];db.storage[n:id()]=nil
  SC.forget(n:id());F.advance(35000);SC.maintain()
  assert(se_smart_cover.registered_smartcovers[name],"missing storage is not proof the engine destroyed the NPC")
  SC.forget(n:id(),true);n._current=nil;F.advance(6000);SC.maintain()
  assert(not se_smart_cover.registered_smartcovers[name]);db.storage[n:id()]=storage
end)

case("foreign storage takeover with empty destination yields control safely",function()
  local n,e,r,st=setup();assert(update(n,e,r,st));local name=n._current
  local storage=db.storage[n:id()];local foreign={cover_name="new_story"};local selector=function() end
  storage.smartcover=foreign;storage.state_mgr={target_state="story"}
  n._destination=nil;n._selector=selector;n.pos=F.vec(serial+10,0)
  SC.release(n,F.time())
  assert(not SC.owns(n:id()),"foreign scheme takes control even if it cleared destination first")
  assert(storage.smartcover==foreign and storage.state_mgr.target_state=="story" and n._selector==selector,
    "foreign scheme storage, state and native selector remain intact")
  F.advance(35000);SC.maintain()
  assert(se_smart_cover.registered_smartcovers[name],"detached guard protects the old native cover")
  n._current=nil;SC.maintain_npc(n,F.time());F.advance(6000);SC.maintain()
  assert(not se_smart_cover.registered_smartcovers[name],"the old cover retires after native exit")
end)

case("foreign storage without destination is detected by maintenance",function()
  local n,e,r,st=setup();assert(update(n,e,r,st));local name=n._current
  local storage=db.storage[n:id()];local foreign={cover_name="new_story"};local selector=function() end
  storage.smartcover=foreign;storage.state_mgr={target_state="story"}
  n._destination=nil;n._selector=selector;n.pos=F.vec(serial+10,0)
  F.advance(4000);SC.maintain_npc(n,F.time())
  assert(not SC.owns(n:id()) and n._selector==selector and storage.smartcover==foreign,
    "stale controller yields without touching the foreign scheme")
  F.advance(35000);SC.maintain()
  assert(se_smart_cover.registered_smartcovers[name],"the displaced native pointer is still protected")
  n._current=nil;SC.maintain_npc(n,F.time());F.advance(6000);SC.maintain()
  assert(not se_smart_cover.registered_smartcovers[name])
end)

case("tactical profiles select full-burst shoot_1 clips without single-shot shoot_0 or duplicates",function()
  for _, name in ipairs({"gw_tactical_low", "gw_tactical_low_block", "gw_tactical_corner",
      "gw_tactical_corner_right", "gw_tactical_tree_left", "gw_tactical_tree_right"}) do
    local hole_def = assert(smart_covers.descriptions[name] and smart_covers.descriptions[name].loopholes[1], name)
    local shoot = hole_def.actions.fire.animations.shoot
    assert(#shoot == 1 and shoot[1]:find("_shoot_1$", 1, false), name .. " fire must use shoot_1 only")
    assert(not hole_def.actions.lookout.animations.shoot, name .. " lookout cannot contain shoot clips")
  end
  local blind_shoot = smart_covers.descriptions.gw_tactical_low.loopholes[1].actions.fire_no_lookout.animations.shoot
  assert(#blind_shoot == 1 and blind_shoot[1]:find("_shoot_1$", 1, false), "low blind fire must use shoot_1 only")
end)

case("a late first round guarantees a sustained firing window before ducking",function()
  local n,e,r,st=setup()
  assert(update(n,e,r,st) and n:smart_cover_entered() and n._command=="fire")
  -- Aim/transition consumes 3.0 s before the first sampled round; the cover must still hold >= 4.0 s of active fire.
  F.advance(3000); n.ammo[1]=n.ammo[1]-1; assert(update(n,e,r,st,250))
  local first_shot = F.time()
  while F.time() - first_shot < 3950 do
    assert(update(n,e,r,st,250))
    assert(n._command=="fire", "must stay in fire pose during guaranteed fire_min_ms window (elapsed " .. (F.time() - first_shot) .. ")")
  end
end)

case("actively firing attacker extends smart cover dwell past 6000 ms while idle cover yields",function()
  local n,e,r,st=setup({smart_cover_assault_dwell_ms=6000}); r.role="cover"
  assert(update(n,e,r,st))
  for _=1,3 do n.ammo[1]=n.ammo[1]-1; assert(update(n,e,r,st,250)) end
  for t=1,24 do
    if t % 4 == 0 then n.ammo[1]=n.ammo[1]-1 end
    assert(update(n,e,r,st,250))
  end
  assert(SC.holds(n,e,e:position(),F.time()), "active assault shooter stays beyond 6000 ms")
  F.advance(3000); n.ammo[1]=n.ammo[1]-1; assert(update(n,e,r,st,250))
  assert(SC.holds(n,e,e:position(),F.time()), "active assault shooter holds around 10 s")
  F.advance(6500); assert(not SC.holds(n,e,e:position(),F.time()), "assault dwell still caps around 16 s")

  -- Idle (non-firing) cover still yields at smart_cover_assault_dwell_ms (6000 ms).
  local n2,e2,r2,st2=setup({smart_cover_assault_dwell_ms=6000}); r2.role="cover"
  assert(update(n2,e2,r2,st2))
  F.advance(6100)
  assert(not SC.holds(n2,e2,e2:position(),F.time()), "idle cover still yields at 6000 ms")
end)

case("target switch, lateral movement and reload inside cone preserve smart cover hold",function()
  local n,e,r,st=setup()
  local _, foes = F.enemies(serial, 45, 2)
  local e1, e2 = foes[1], foes[2]
  e2.pos = F.vec(serial + 7, 45)
  F.engage({n}, {e1, e2}); Q.observe(n, e1, F.time()); Q.observe(n, e2, F.time())
  r.enemy_pos = e1:position()
  assert(update(n,e1,r,st))
  for _=1,4 do n.ammo[1]=n.ammo[1]-1; assert(update(n,e1,r,st,250)) end
  -- Lateral shift 8m at 45m stays within cone hysteresis.
  e1.pos = F.vec(serial + 8, 45)
  assert(SC.holds(n,e1,e1:position(),F.time()), "lateral shift inside cone keeps hold")
  assert(update(n,e1,r,st,250) and SC.owns(n:id()))
  -- Switch target to second enemy inside cone.
  assert(SC.holds(n,e2,e2:position(),F.time()), "target switch inside cone keeps hold")
  -- 4.5s reload pause retains hold for an active shooter.
  n.gun_state = 14
  F.advance(4500)
  assert(SC.holds(n,e2,e2:position(),F.time()), "reload does not drop active smart cover hold")
  -- Flanking 90 deg out of cone releases smart cover.
  e2.pos = F.vec(serial + 45, 0)
  assert(not SC.holds(n,e2,e2:position(),F.time()), "out-of-cone flank releases hold")
end)

case("working smart cover survives repeated rise transitions and 2s burst gaps",function()
  local n,e,r,st=setup()
  assert(update(n,e,r,st))
  -- Establish working cover.
  for _=1,4 do n.ammo[1]=n.ammo[1]-1; assert(update(n,e,r,st,250)) end
  -- Simulate hide -> rise cycle + sparse 2.0 s bursts over 14 s (would falsely trip old 1.4 s no_fire_ms stall).
  for cycle=1,4 do
    F.advance(2000)
    assert(update(n,e,r,st,250), "sparse 2.25s burst gap must not evict working cover on cycle " .. cycle)
    n.ammo[1]=n.ammo[1]-1; assert(update(n,e,r,st,250))
  end
  assert(SC.owns(n:id()), "working shooter stays attached through hide/rise transitions")
end)

case("squad roll, assault anchor and grenade flush protect active smart cover shooters",function()
  SC.reset(); F.reset(); walls({}); servers, clients, released = {}, {}, {}
  se_smart_cover.registered_smartcovers = {}; auto_online = true
  db.storage, db.used_level_vertex_ids = {}, {}
  serial = serial + 100
  local function find_upvalue(fn, target_name, seen, depth)
    seen, depth = seen or {}, depth or 0
    if type(fn) ~= "function" or seen[fn] or depth > 3 then return nil end
    seen[fn] = true
    for i = 1, 80 do
      local nm, val = debug.getupvalue(fn, i)
      if not nm then break end
      if nm == target_name then return val end
      if type(val) == "function" then
        local found = find_upvalue(val, target_name, seen, depth + 1)
        if found ~= nil then return found end
      end
    end
  end
  local FIGHT = assert(find_upvalue(F.M.evaluator_squad_combat.evaluate, "FIGHT"))
  local roles_tbl = assert(find_upvalue(F.M.get_role, "roles"))

  local _, men = F.squad("sc_squad", serial, 0, 2, 1)
  local _, foes = F.enemies(serial, 45, 1)
  local a, b, e = men[1], men[2], foes[1]
  b.pos = F.vec(serial + 4, 0)
  F.engage(men, foes)
  walls({{serial - 5, 1, serial + 5, 1, 1.0}})
  Q.reset(); Q.observe(a, e, F.time()); Q.observe(b, e, F.time())
  local ra = {role = "cover", anchor = a:level_vertex_id(), expire = F.time() + 12000, enemy_pos = e:position()}
  local sa = {vid = a:level_vertex_id(), kind = "window", at_cover = true}
  assert(SC.step(a, ra, e, e:position(), F.time(), sa))
  for _=1,3 do F.advance(250); Q.sample(a, F.time()); a.ammo[1] = a.ammo[1] - 1; SC.step(a, ra, e, e:position(), F.time(), sa) end
  Q.sample(a, F.time()); SC.step(a, ra, e, e:position(), F.time(), sa)
  assert(SC.holds(a, e, e:position(), F.time()), "shooter A holds active smart cover")

  -- FIGHT.roll must pick B (not in smart cover) over A (holding smart cover), even though both are at same distance.
  local g = {name = "sc_roll", fire_at = F.time(), bound_members = {}, bound_started = {}, bound_rest = {}}
  local info = {
    targets = {e, e},
    ene_pos = {e:position(), e:position()},
    dist = {45, 45},
    nearest = {45, 45},
    funnel = {false, false},
  }
  roles_tbl[a:id()] = ra
  roles_tbl[b:id()] = {role = "cover", anchor = b:level_vertex_id(), expire = F.time() + 12000, enemy_pos = e:position()}
  FIGHT.roll(g, {a, b}, info, {true, true}, false, F.time(), false)
  assert(g.bound_members[b:id()] ~= nil and g.bound_members[a:id()] == nil,
    "FIGHT.roll must bound non-smart-cover mate before pulling active smart-cover shooter")

  -- FIGHT.try_grenade must prefer non-smart-cover grenadier B over active smart-cover shooter A.
  walls({{serial - 16, 8, serial + 16, 8, 3.0}})
  a.can_see, b.can_see = false, false
  a.make_object_visible_somewhen = function() end
  b.make_object_visible_somewhen = function() end
  local _, foes18 = F.enemies(serial, 18, 1)
  local en18 = foes18[1]
  en18.pos = F.vec(serial, 18)
  F.engage(men, {en18})
  Q.note_evidence(en18:id(), F.time())
  a.object = function(_, sec) return sec == "grenade_rgd5" and {} or nil end
  b.object = function(_, sec) return sec == "grenade_rgd5" and {} or nil end
  ra.role = "cover"; roles_tbl[b:id()].role = "cover"
  ra.grenade_until, roles_tbl[b:id()].grenade_until = nil, nil
  g.next_grenade_at = 0
  local ginfo = {targets = {en18, en18}, ene_pos = {en18:position(), en18:position()}}
  FIGHT.try_grenade(g, {a, b}, ginfo, {fighters = 2}, F.time())
  assert(roles_tbl[b:id()].grenade_until ~= nil and ra.grenade_until == nil,
    "try_grenade must prefer non-smart-cover mate B over smart-cover shooter A")
end)

print("ALL SMART COVER CHECKS PASSED ("..passed.." cases)")

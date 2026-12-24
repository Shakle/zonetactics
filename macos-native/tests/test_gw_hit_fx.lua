-- Offline unit tests for gamedata/scripts/gw_hit_fx.script
local script_path = arg[1] or "gamedata/scripts/gw_hit_fx.script"
local ltx_path = arg[2] or "gamedata/configs/ai_tweaks/gw_hit_fx.ltx"

local V = {}
V.__index = V
local function vec(x, y, z)
  return setmetatable({x = x or 0, y = y or 0, z = z or 0}, V)
end
function V:set(x, y, z)
  if type(x) == "table" then
    self.x, self.y, self.z = x.x or 0, x.y or 0, x.z or 0
  else
    self.x, self.y, self.z = x or 0, y or 0, z or 0
  end
  return self
end

local function load_ini_table(path)
  local data = {}
  local section = nil
  local f = assert(io.open(path, "r"), "Failed to open " .. path)
  for line in f:lines() do
    local clean = line:gsub(";.*$", ""):match("^%s*(.-)%s*$")
    if clean ~= "" then
      local s = clean:match("^%[([^%]]+)%]$")
      if s then
        section = s
        data[section] = data[section] or {}
      elseif section then
        local k, v = clean:match("^([%w_]+)%s*=%s*(.-)%s*$")
        if k then
          data[section][k] = v
        end
      end
    end
  end
  f:close()
  return data
end

local ini_data = load_ini_table(ltx_path)

local now_ms = 1000
local spawned_particles = {}
local stopped_particles = {}
local played_sounds = {}
local console_cmds = {}
local console_vars = {r__wallmark_ttl = 20, r__wallmarks_on_skeleton = 0}
local prefetched_dirs = {}
local script_callbacks = {}
local bus_handlers = {}
local online_objects = {}
local cam_pos = vec(0, 1.6, 0)

local function reset_harness()
  now_ms = 1000
  spawned_particles = {}
  stopped_particles = {}
  played_sounds = {}
  console_cmds = {}
  console_vars = {r__wallmark_ttl = 20, r__wallmarks_on_skeleton = 0}
  prefetched_dirs = {}
  online_objects = {}
  cam_pos = vec(0, 1.6, 0)
end

local env = setmetatable({}, {__index = _G})
env._G = env
env.vector = function() return vec(0, 0, 0) end
env.time_global = function() return now_ms end
env.printf = function() end
env.device = function() return {cam_pos = cam_pos} end
env.ini_file = function()
  return {
    r_bool_ex = function(_, sec, key, def)
      local v = ini_data[sec] and ini_data[sec][key]
      if v == "true" or v == "1" then return true end
      if v == "false" or v == "0" then return false end
      return def
    end,
    r_float_ex = function(_, sec, key)
      local v = ini_data[sec] and ini_data[sec][key]
      return v and tonumber(v) or nil
    end
  }
end
env.particles_object = function(name)
  local inst = {
    name = name,
    dir = nil,
    pos = nil,
    is_playing = true,
    stopped = false
  }
  function inst:set_direction(d)
    inst.dir = vec(d.x, d.y, d.z)
  end
  function inst:play_at_pos(p)
    inst.pos = vec(p.x, p.y, p.z)
    spawned_particles[#spawned_particles + 1] = inst
  end
  function inst:playing()
    return inst.is_playing
  end
  function inst:stop_deffered()
    inst.is_playing = false
    inst.stopped = true
    stopped_particles[#stopped_particles + 1] = inst
  end
  function inst:stop()
    inst:stop_deffered()
  end
  return inst
end

local sound_cls = {s3d = 1, s2d = 2}
setmetatable(sound_cls, {
  __call = function(_, path)
    local snd = {path = path}
    function snd:play_no_feedback(obj, mode, delay, pos, vol)
      played_sounds[#played_sounds + 1] = {
        path = path,
        obj_id = obj and obj:id() or nil,
        mode = mode,
        pos = pos and vec(pos.x, pos.y, pos.z) or nil,
        vol = vol
      }
    end
    return snd
  end
})
env.sound_object = sound_cls
env.sound_prefetch_dir = function(dir)
  prefetched_dirs[#prefetched_dirs + 1] = dir
end

env.get_console = function()
  return {
    get_float = function(_, k)
      return console_vars[k]
    end,
    execute = function(_, cmd)
      console_cmds[#console_cmds + 1] = cmd
      local k, v = cmd:match("^(%S+)%s+(%S+)$")
      if k and tonumber(v) then
        console_vars[k] = tonumber(v)
      end
    end
  }
end

env.RegisterScriptCallback = function(name, fn)
  script_callbacks[name] = fn
end

env.event_bus = {
  schema = function(name)
    if name == "npc_on_before_health_damage" then return "oNNo?II" end
    return nil
  end,
  subscribe = function(name, fn)
    bus_handlers[name] = fn
    return {name = name, fn = fn}
  end,
  unsubscribe = function(sub)
    if sub and sub.name and bus_handlers[sub.name] == sub.fn then
      bus_handlers[sub.name] = nil
    end
  end
}

local actor_obj = {
  _id = 0,
  _is_stalker = true,
  _pos = vec(0, 0, 0),
  health = 1.0,
  id = function(self) return self._id end,
  alive = function() return true end,
  position = function(self) return self._pos end,
  get_visual_name = function() return "actors\\stalker_hero\\stalker_hero_1" end,
  get_bone_id = function() return 10 end,
  bone_position = function(self) return vec(self._pos.x, self._pos.y + 1.2, self._pos.z) end,
  active_item = function() return nil end
}

env.db = {actor = actor_obj, storage = {}}
env.level = {
  object_by_id = function(id)
    if id == 0 then return actor_obj end
    return online_objects[id]
  end
}
env.IsStalker = function(o) return o and o._is_stalker == true end
env.IsMonster = function(o) return o and o._is_monster == true end
env.xr_wounded = {
  is_wounded = function(o) return o and o._wounded == true end
}

local chunk = assert(loadfile(script_path))
setfenv(chunk, env)
chunk()
env.on_game_start()

local function make_stalker(id, visual, pos, opts)
  opts = opts or {}
  local bones = {
    bip01_head = 15,
    bip01_neck = 14,
    bip01_spine2 = 12,
    bip01_spine1 = 11,
    bip01_spine = 10,
    bip01_pelvis = 1,
    bip01_l_upperarm = 20,
    bip01_r_thigh = 30
  }
  local o = {
    _id = id,
    _is_stalker = true,
    _alive = opts.alive ~= false,
    _wounded = opts.wounded == true,
    _visual = visual or "actors\\stalker_bandit\\stalker_bandit_1",
    _pos = pos or vec(5, 0, 5),
    _weapon = opts.weapon,
    health = opts.health or 1.0
  }
  function o:id() return self._id end
  function o:alive() return self._alive end
  function o:position() return self._pos end
  function o:get_visual_name() return self._visual end
  function o:get_bone_id(name) return bones[name] or 65535 end
  function o:bone_position(name)
    assert(bones[name] ~= nil, "CRASH RISK: called bone_position on missing bone " .. tostring(name))
    if name == "bip01_head" or name == "bip01_neck" then
      return vec(self._pos.x, self._pos.y + 1.65, self._pos.z)
    end
    return vec(self._pos.x, self._pos.y + 1.05, self._pos.z)
  end
  function o:active_item()
    if not self._weapon then return nil end
    return {section = function() return self._weapon end}
  end
  online_objects[id] = o
  return o
end

local function make_monster(id, pos, opts)
  opts = opts or {}
  local o = {
    _id = id,
    _is_monster = true,
    _alive = opts.alive ~= false,
    _pos = pos or vec(4, 0, 6),
    health = opts.health or 1.0
  }
  function o:id() return self._id end
  function o:alive() return self._alive end
  function o:position() return self._pos end
  function o:center() return vec(self._pos.x, self._pos.y + 0.55, self._pos.z) end
  function o:get_visual_name() return "monsters\\dog\\dog" end
  function o:get_bone_id() return 65535 end
  function o:bone_position(name)
    error("CRASH RISK: monster bone_position called with " .. tostring(name))
  end
  online_objects[id] = o
  return o
end

local function has_particle_matching(list, substr)
  for i = 1, #list do
    if string.find(list[i].name, substr, 1, true) then
      return true
    end
  end
  return false
end

local function has_sound_matching(list, substr)
  for i = 1, #list do
    if string.find(list[i].path, substr, 1, true) then
      return true
    end
  end
  return false
end

local passed = 0
local function run_case(name, fn)
  reset_harness()
  env.reset()
  env.on_game_start()
  fn()
  passed = passed + 1
  print("PASS: " .. name)
end

-- 1. Actor exclusion
run_case("actor_exclusion", function()
  local shooter = make_stalker(101, "actors\\stalker_bandit\\stalker_bandit_1", vec(8, 0, 5), {weapon = "wpn_ak74"})
  local flags1 = {ret_value = 0.5}
  local flags2 = {ret_value = 0.5}
  bus_handlers.npc_on_before_hit(actor_obj, 0.5, vec(-1, 0, 0), shooter, 10, 6, 100, flags1)
  bus_handlers.npc_on_before_health_damage(actor_obj, 1.0, 0.4, shooter, 10, 6, flags2)
  script_callbacks.npc_on_hit_callback(actor_obj, 0.5, vec(0, 0, -1), shooter, 10)
  script_callbacks.npc_on_death_callback(actor_obj, shooter)
  assert(#spawned_particles == 0, "Actor hit spawned particles")
  assert(#played_sounds == 0, "Actor hit played sound")
  assert(next(env._test.state().wounded_bleed) == nil, "Actor registered in wounded_bleed")
  assert(next(env._test.state().bleeding_corpses) == nil, "Actor registered in bleeding_corpses")
  assert(flags1.ret_value == 0.5 and flags2.ret_value == 0.5)
end)

-- 2. Exo / heavy armor sparks: deflected vs penetrating
run_case("armor_sparks_deflect_vs_penetrate", function()
  local shooter = make_stalker(102, "actors\\stalker_neutral\\stalker_neutral_1", vec(0, 0, 0), {weapon = "wpn_pm"})
  local exo = make_stalker(201, "actors\\stalker_dolg\\dolg_exo_4", vec(6, 0, 0))

  -- Deflected (low post_damage / raw_power = 0.08 / 0.40 = 0.20 < 0.35): sparks + ricochet, NO blood
  local f1 = {ret_value = 0.40}
  local f2 = {ret_value = 0.08}
  bus_handlers.npc_on_before_hit(exo, 0.40, vec(1, 0, 0), shooter, 11, 6, 50, f1)
  bus_handlers.npc_on_before_health_damage(exo, 1.0, 0.08, shooter, 11, 6, f2)
  script_callbacks.npc_on_hit_callback(exo, 0.08, vec(0, 0, 1), shooter, 11)
  assert(has_particle_matching(spawned_particles, "hit_metal_"), "Expected heavy metal sparks on exo deflect")
  assert(not has_particle_matching(spawned_particles, "blood") and not has_particle_matching(spawned_particles, "flesh"),
    "Unexpected blood on deflected exo hit")
  assert(has_sound_matching(played_sounds, "e_bullet_mric"), "Expected ricochet sound on deflection")
  assert(f1.ret_value == 0.40 and f2.ret_value == 0.08, "Must not modify damage flags")

  -- Penetrating hit (post_damage / raw_power = 0.55 / 0.80 = 0.69 >= 0.35): sparks + dust + blood!
  now_ms = now_ms + 150
  spawned_particles = {}
  played_sounds = {}
  shooter._weapon = "wpn_svd"
  bus_handlers.npc_on_before_hit(exo, 0.80, vec(1, 0, 0), shooter, 11, 6, 120, {})
  bus_handlers.npc_on_before_health_damage(exo, 1.0, 0.55, shooter, 11, 6, {})
  script_callbacks.npc_on_hit_callback(exo, 0.55, vec(0, 0, 1), shooter, 11)
  assert(has_particle_matching(spawned_particles, "sparks") or has_particle_matching(spawned_particles, "hit_metal"),
    "Expected sparks on exo penetration")
  assert(has_particle_matching(spawned_particles, "blood") or has_particle_matching(spawned_particles, "flesh"),
    "Expected blood on exo penetration")
end)

-- 3. Unarmored stalker hit -> blood + flesh sound, zero sparks
run_case("unarmored_stalker_blood", function()
  local shooter = make_stalker(103, "actors\\stalker_neutral\\stalker_neutral_1", vec(0, 0, 0), {weapon = "wpn_ak74"})
  local bandit = make_stalker(202, "actors\\stalker_bandit\\stalker_bandit_1", vec(5, 0, 0))
  bus_handlers.npc_on_before_hit(bandit, 0.45, vec(1, 0, 0), shooter, 10, 6, 50, {})
  bus_handlers.npc_on_before_health_damage(bandit, 1.0, 0.40, shooter, 10, 6, {})
  script_callbacks.npc_on_hit_callback(bandit, 0.40, vec(0, 0, 1), shooter, 10)
  assert(has_particle_matching(spawned_particles, "hit_knife_flesh_00") or has_particle_matching(spawned_particles, "blood"),
    "Expected blood on unarmored stalker hit")
  assert(not has_particle_matching(spawned_particles, "sparks") and not has_particle_matching(spawned_particles, "hit_metal"),
    "Unexpected sparks on unarmored bandit")
  assert(has_sound_matching(played_sounds, "bullet_hit_"), "Expected 3D flesh impact sound")
  assert(played_sounds[1].mode == sound_cls.s3d, "Impact sound must be 3D")
end)

-- 4. Headshots: bare head vs helmeted head
run_case("headshots_helmet_vs_bare", function()
  local shooter = make_stalker(104, "actors\\stalker_neutral\\stalker_neutral_1", vec(0, 0, 0), {weapon = "wpn_svu"})
  local bare = make_stalker(203, "actors\\stalker_bandit\\stalker_bandit_1_helm_resperator", vec(5, 0, 0))
  bus_handlers.npc_on_before_hit(bare, 0.9, vec(1, 0, 0), shooter, 15, 6, 90, {})
  bus_handlers.npc_on_before_health_damage(bare, 0.8, 0.85, shooter, 15, 6, {})
  script_callbacks.npc_on_hit_callback(bare, 0.85, vec(0, 0, 1), shooter, 15)
  assert(has_particle_matching(spawned_particles, "hit_flesh_headshot"), "Expected headshot particle")
  assert(has_particle_matching(spawned_particles, "hit_blood_drops_out"), "Expected lethal exit headshot blood")
  assert(not has_particle_matching(spawned_particles, "sparks") and not has_particle_matching(spawned_particles, "hit_metal"),
    "Respirator-only stalker must NOT spark on headshot")
  assert(has_sound_matching(played_sounds, "flesh_attack_hit_"), "Expected headshot audio")

  -- Helmeted stalker (berill): sparks + headshot blood on penetration
  now_ms = now_ms + 150
  spawned_particles = {}
  played_sounds = {}
  local helm_npc = make_stalker(204, "actors\\stalker_soldier\\soldier_berill_3_0", vec(5, 0, 2))
  bus_handlers.npc_on_before_hit(helm_npc, 0.9, vec(1, 0, 0), shooter, 15, 6, 90, {})
  bus_handlers.npc_on_before_health_damage(helm_npc, 0.8, 0.70, shooter, 15, 6, {})
  script_callbacks.npc_on_hit_callback(helm_npc, 0.70, vec(0, 0, 1), shooter, 15)
  assert(has_particle_matching(spawned_particles, "hit_flesh_headshot"), "Expected headshot blood")
  assert(has_particle_matching(spawned_particles, "sparks") or has_particle_matching(spawned_particles, "hit_metal"),
    "Expected sparks on berill helmet headshot")
end)

-- 5. Monster hit: safe position resolution without crashing on missing bip01_* bones
run_case("monster_hit_safe_bones", function()
  local shooter = make_stalker(105, "actors\\stalker_neutral\\stalker_neutral_1", vec(0, 0, 0), {weapon = "wpn_spas12"})
  local dog = make_monster(301, vec(3, 0, 4))
  bus_handlers.monster_on_before_hit(dog, 0.65, vec(0.6, 0, 0.8), shooter, 5, 6, 80, {})
  script_callbacks.monster_on_hit_callback(dog, 0.65, vec(0, 0, 1), shooter, 5)
  assert(has_particle_matching(spawned_particles, "hit_knife_flesh_00"), "Expected blood on monster hit")
  assert(has_particle_matching(spawned_particles, "gravity_damage_02_blood2") or has_particle_matching(spawned_particles, "body_tear_blood_04"),
    "Expected shotgun spray on monster hit")
  assert(not has_particle_matching(spawned_particles, "sparks"), "Monster must not spark")
  assert(#played_sounds == 1, "Expected monster flesh impact sound")
end)

-- 6. Hit type filtering
run_case("hit_type_filtering", function()
  local shooter = make_stalker(106, "actors\\stalker_neutral\\stalker_neutral_1", vec(0, 0, 0))
  local victim = make_stalker(205, "actors\\stalker_bandit\\stalker_bandit_1", vec(5, 0, 0))

  -- Ignored environmental damage types: burn(0), chem(2), rad(3), psi(4), light_burn(10)
  for _, kind in ipairs({0, 2, 3, 4, 10}) do
    now_ms = now_ms + 100
    bus_handlers.npc_on_before_hit(victim, 0.5, vec(1, 0, 0), shooter, 10, kind, 0, {})
    script_callbacks.npc_on_hit_callback(victim, 0.5, vec(0, 0, 1), shooter, 10)
  end
  assert(#spawned_particles == 0 and #played_sounds == 0, "Environmental damage must not spawn hit FX")

  -- Shock(1) -> sparks only
  now_ms = now_ms + 100
  bus_handlers.npc_on_before_hit(victim, 0.5, vec(1, 0, 0), shooter, 10, 1, 0, {})
  script_callbacks.npc_on_hit_callback(victim, 0.5, vec(0, 0, 1), shooter, 10)
  assert(has_particle_matching(spawned_particles, "sparks") and not has_particle_matching(spawned_particles, "blood"),
    "Shock hit should spawn sparks only")

  -- Explosion(8) -> heavy gore + sparks
  now_ms = now_ms + 100
  spawned_particles = {}
  bus_handlers.npc_on_before_hit(victim, 1.2, vec(1, 0, 0), shooter, 10, 8, 200, {})
  script_callbacks.npc_on_hit_callback(victim, 1.2, vec(0, 0, 1), shooter, 10)
  assert(has_particle_matching(spawned_particles, "body_tear_blood_00") and has_particle_matching(spawned_particles, "hit_metal_02"),
    "Explosion should spawn heavy gore and shrapnel sparks")

  -- Wound/claw(5) -> blood, no sparks
  now_ms = now_ms + 100
  spawned_particles = {}
  bus_handlers.npc_on_before_hit(victim, 0.4, vec(1, 0, 0), nil, 10, 5, 20, {})
  script_callbacks.npc_on_hit_callback(victim, 0.4, vec(0, 0, 1), nil, 10)
  assert(has_particle_matching(spawned_particles, "blood") or has_particle_matching(spawned_particles, "flesh"),
    "Wound hit should spawn blood")
  assert(not has_particle_matching(spawned_particles, "sparks") and not has_particle_matching(spawned_particles, "hit_metal"),
    "Wound hit on light stalker must not spark")
end)

-- 7. Cooldown coalescing & global particle cap
run_case("cooldown_and_particle_cap", function()
  local shooter = make_stalker(107, "actors\\stalker_neutral\\stalker_neutral_1", vec(0, 0, 0), {weapon = "wpn_saiga"})
  local target = make_stalker(206, "actors\\stalker_bandit\\stalker_bandit_1", vec(5, 0, 0))
  -- 8 buckshot pellets at same timestamp -> coalesced to single burst on target
  for i = 1, 8 do
    bus_handlers.npc_on_before_hit(target, 0.25, vec(1, 0, 0), shooter, 10, 6, 30, {})
    script_callbacks.npc_on_hit_callback(target, 0.25, vec(0, 0, 1), shooter, 10)
  end
  assert(#spawned_particles <= 3, "Expected buckshot pellets to coalesce: got " .. tostring(#spawned_particles))

  -- Spam 100 distinct NPCs -> active particle count must stay <= max_active_particles (48)
  for k = 1, 100 do
    local npc = make_stalker(500 + k, "actors\\stalker_dolg\\dolg_exo_4", vec(6, 0, 0))
    bus_handlers.npc_on_before_hit(npc, 0.8, vec(1, 0, 0), shooter, 11, 6, 50, {})
    bus_handlers.npc_on_before_health_damage(npc, 1.0, 0.6, shooter, 11, 6, {})
    script_callbacks.npc_on_hit_callback(npc, 0.6, vec(0, 0, 1), shooter, 11)
  end
  assert(#env._test.state().active_particles <= env._test.cfg.max_active_particles,
    "Active particle cap exceeded")
  assert(#stopped_particles > 0, "Expected oldest particles to be stopped on eviction")
end)

-- 8. Direction normalization safety
run_case("direction_normalization_safety", function()
  local n1 = env._test.normalize_dir(vec(0, 0, 0))
  assert(n1 == nil, "Zero vector must normalize to nil")
  local n2 = env._test.normalize_dir(vec(3, 4, 0))
  assert(n2 ~= nil)
  local mag = math.sqrt(n2.x * n2.x + n2.y * n2.y + n2.z * n2.z)
  assert(math.abs(mag - 1.0) < 1e-4, "Normalized vector must be unit length")

  local target = make_stalker(207, "actors\\stalker_bandit\\stalker_bandit_1", vec(5, 0, 5))
  script_callbacks.npc_on_hit_callback(target, 0.4, vec(0, 0, 0), nil, 10)
  assert(#spawned_particles >= 1)
  for i = 1, #spawned_particles do
    local d = spawned_particles[i].dir
    if d then
      local l = math.sqrt(d.x * d.x + d.y * d.y + d.z * d.z)
      assert(math.abs(l - 1.0) < 1e-4, "Particle set_direction received non-unit vector")
    end
  end
end)

-- 9. Wounded & corpse bleeding lifecycle + console commands on load
run_case("bleeding_and_game_load", function()
  script_callbacks.on_game_load()
  assert(console_vars.r__wallmarks_on_skeleton == 1, "on_game_load must enable r__wallmarks_on_skeleton")
  assert(console_vars.r__wallmark_ttl == 90, "on_game_load must raise r__wallmark_ttl to 90")

  -- Do not lower a higher user TTL
  console_vars.r__wallmark_ttl = 180
  script_callbacks.on_game_load()
  assert(console_vars.r__wallmark_ttl == 180, "on_game_load must not lower higher existing TTL")

  local shooter = make_stalker(108, "actors\\stalker_neutral\\stalker_neutral_1", vec(0, 0, 0), {weapon = "wpn_ak74"})
  local wounded = make_stalker(208, "actors\\stalker_bandit\\stalker_bandit_1", vec(6, 0, 0), {health = 0.25, wounded = true})
  bus_handlers.npc_on_before_hit(wounded, 0.3, vec(1, 0, 0), shooter, 10, 6, 30, {})
  bus_handlers.npc_on_before_health_damage(wounded, 0.5, 0.25, shooter, 10, 6, {})
  script_callbacks.npc_on_hit_callback(wounded, 0.25, vec(0, 0, 1), shooter, 10)
  assert(env._test.state().wounded_bleed[208] ~= nil, "Wounded NPC should start bleeding")

  spawned_particles = {}
  now_ms = now_ms + 1200
  script_callbacks.actor_on_update()
  assert(has_particle_matching(spawned_particles, "hit_blood_drops"), "Expected wounded blood drip")

  -- Healed -> stops bleeding
  wounded.health = 0.85
  wounded._wounded = false
  now_ms = now_ms + 1200
  script_callbacks.actor_on_update()
  assert(env._test.state().wounded_bleed[208] == nil, "Healed NPC must stop bleeding")

  -- Killed -> moves to corpse bleed and expires cleanly
  wounded._alive = false
  wounded.health = 0
  script_callbacks.npc_on_death_callback(wounded, shooter)
  assert(env._test.state().bleeding_corpses[208] ~= nil, "Fresh corpse should bleed briefly")
  spawned_particles = {}
  now_ms = now_ms + 800
  script_callbacks.actor_on_update()
  assert(has_particle_matching(spawned_particles, "hit_blood_drops"), "Expected corpse blood drip")

  -- Destroy / level change cleans everything
  script_callbacks.npc_on_net_destroy(wounded)
  assert(env._test.state().bleeding_corpses[208] == nil, "net_destroy must remove corpse bleeder")
  script_callbacks.on_level_changing()
  assert(#env._test.state().active_particles == 0, "Level change must clear active particles")
end)

-- 10. Read-only guarantee + ignore synthetic from_death_callback
run_case("read_only_and_synthetic_death_ignore", function()
  local shooter = make_stalker(109, "actors\\stalker_neutral\\stalker_neutral_1", vec(0, 0, 0))
  local victim = make_stalker(209, "actors\\stalker_bandit\\stalker_bandit_1", vec(5, 0, 0))
  local f1 = {ret_value = 0.77}
  local f2 = {ret_value = 0.33}
  bus_handlers.npc_on_before_hit(victim, 0.77, vec(1, 0, 0), shooter, 10, 6, 40, f1)
  bus_handlers.npc_on_before_health_damage(victim, 1.0, 0.33, shooter, 10, 6, f2)
  assert(f1.ret_value == 0.77 and f2.ret_value == 0.33)

  -- Synthetic death hit from Lua binder must be ignored cleanly
  script_callbacks.npc_on_hit_callback(victim, 1, vec(0, 0, 0), shooter, "from_death_callback")
  assert(#spawned_particles == 0, "Synthetic from_death_callback hit must be ignored")
end)

print(string.format("All %d gw_hit_fx unit test cases PASSED.", passed))

-- Dedicated unit & regression tests for:
--   Issue A: Disable flashlights (device_torch) on zombied stalkers (existing, savegame-loaded, psydecay, story scripts, config)
--   Issue B: Newly converted / savegame-reloaded rising zombies render lying down from Frame 0 (zero standing pop-in)

local base = (arg[1] or "gamedata/scripts"):gsub("/$", "") .. "/"
local ltx_zombied_path = arg[2] or "gamedata/configs/creatures/m_stalker_zombied.ltx"

local passed, failed = 0, 0
local function pass(name)
  passed = passed + 1
  print("PASS: " .. name)
end

local V = {}
V.__index = V
local function make_vec(x, y, z)
  return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, V)
end
function V:set(x, y, z)
  if type(x) == "table" then
    self.x, self.y, self.z = x.x or 0, x.y or 0, x.z or 0
  else
    self.x, self.y, self.z = x or 0, y or 0, z or 0
  end
  return self
end
function V:distance_to_sqr(o)
  local dx = (self.x or 0) - (o.x or 0)
  local dy = (self.y or 0) - (o.y or 0)
  local dz = (self.z or 0) - (o.z or 0)
  return dx * dx + dy * dy + dz * dz
end
function V:distance_to(o)
  return math.sqrt(self:distance_to_sqr(o))
end

local function make_env(extra)
  local env = {
    _G = nil,
    pairs = pairs, ipairs = ipairs, next = next, type = type,
    tostring = tostring, tonumber = tonumber, pcall = pcall, assert = assert, error = error,
    select = select, unpack = unpack, rawget = rawget, rawset = rawset,
    setmetatable = setmetatable, getmetatable = getmetatable,
    math = math, string = string, table = table,
    vector = function() return make_vec(0, 0, 0) end,
    printf = function() end,
    RegisterScriptCallback = function() end,
    empty_table = function(t)
      if type(t) ~= "table" then return end
      for k in pairs(t) do t[k] = nil end
    end,
    super = function() end,
  }
  env.class = function(name)
    local cls = {}
    cls.__index = cls
    setmetatable(cls, {
      __call = function(c, ...)
        local inst = setmetatable({}, c)
        if inst.__init then inst:__init(...) end
        return inst
      end
    })
    env[name] = cls
    return function() return cls end
  end
  env._G = env
  if extra then
    for k, v in pairs(extra) do env[k] = v end
  end
  return env
end

local function run_in_env(path, env)
  local fn, err = loadfile(path)
  assert(fn, "failed to load " .. path .. ": " .. tostring(err))
  setfenv(fn, env)
  fn()
  return env
end

-- ============================================================================
-- ISSUE A: Disable flashlights for zombied stalkers
-- ============================================================================

-- A1: sr_light.check_light disables (attachable + torch) & releases torch on zombied,
--     and never spawns a torch under night / indoor / sr_light zone / even-ID combat
do
  local tg = 10000
  local htime = 23
  local cur_level = "l01_escape"
  local created = {}
  local released = {}
  local se_objs = {
    [501] = { id = 501, name = "z_torch_attached" },
    [502] = { id = 502, name = "z_torch_savegame_active" },
    [503] = { id = 503, name = "living_torch" },
  }
  local db_storage = {
    [200] = {},
    [202] = {},
    [204] = {},
    [206] = {},
    [208] = {},
  }
  local sim_mock = {
    create = function(_, sec, _, _, _, parent_id)
      created[#created + 1] = { sec = sec, parent_id = parent_id }
    end,
    object = function(_, id) return se_objs[id] end,
  }
  local sl_env = make_env({
    db = { storage = db_storage },
    time_global = function() return tg end,
    level = {
      get_time_hours = function() return htime end,
      name = function() return cur_level end,
    },
    state_mgr = { get_state = function() return "patrol" end },
    alife = function() return sim_mock end,
    alife_object = function(id) return se_objs[id] end,
    alife_release = function(obj, force) released[#released + 1] = { obj = obj, force = force } end,
    xr_logic = {
      cfg_get_switch_conditions = function() return {} end,
      try_switch_to_another_section = function() return false end,
    },
  })
  run_in_env(base .. "sr_light.script", sl_env)

  -- Register an active forced sr_light zone via action_light
  local zone = sl_env.action_light({
    id = function() return 999 end,
    inside = function() return true end,
  }, { light = true })
  zone:reset_scheme()
  zone:update(0)

  local function make_torch(tid, attached, active)
    local t = {
      _attached = attached,
      _active = active,
      attach_calls = {},
      torch_calls = {},
      id = function() return tid end,
      attachable_item_enabled = function(s) return s._attached end,
      enable_attachable_item = function(s, v) s._attached = v; s.attach_calls[#s.attach_calls + 1] = v end,
      torch_enabled = function(s) return s._active end,
      enable_torch = function(s, v) s._active = v; s.torch_calls[#s.torch_calls + 1] = v end,
    }
    return t
  end

  -- Case A1a: zombied with attached+active torch at night + forced sr_light zone + even-ID combat
  local t1 = make_torch(501, true, true)
  local z1 = {
    id = function() return 200 end,
    alive = function() return true end,
    character_community = function() return "zombied" end,
    best_enemy = function() return {} end,
    object = function(_, sec) return sec == "device_torch" and t1 or nil end,
  }
  sl_env.check_light(z1)
  assert(t1._attached == false, "A1a zombied attached torch must be disabled")
  assert(t1._active == false, "A1a zombied active torch must be switched off")
  assert(#released == 1 and released[1].obj == se_objs[501], "A1a zombied torch must be released")
  assert(#created == 0, "A1a must not spawn torch for zombied")

  -- Case A1b: savegame-loaded zombied torch with attachable_item_enabled()==false but torch_enabled()==true
  local t2 = make_torch(502, false, true)
  local z2 = {
    id = function() return 202 end,
    alive = function() return true end,
    character_community = function() return "zombied" end,
    best_enemy = function() return nil end,
    object = function(_, sec) return sec == "device_torch" and t2 or nil end,
  }
  cur_level = "l03u_agr_underground"
  sl_env.check_light(z2)
  assert(t2._active == false, "A1b savegame-loaded zombied torch (unattached but active) must call enable_torch(false)")
  assert(#released == 2 and released[2].obj == se_objs[502], "A1b savegame-loaded zombied torch must be released")

  -- Case A1c: torchless zombied stalker in underground + night + forced light zone must NEVER spawn device_torch
  local z3 = {
    id = function() return 204 end,
    alive = function() return true end,
    character_community = function() return "zombied" end,
    best_enemy = function() return nil end,
    object = function() return nil end,
  }
  sl_env.check_light(z3)
  assert(#created == 0, "A1c torchless zombied must never spawn device_torch")

  -- Case A2a: living stalker at night still creates device_torch
  local s1 = {
    id = function() return 206 end,
    alive = function() return true end,
    character_community = function() return "stalker" end,
    position = function() return make_vec(0, 0, 0) end,
    best_enemy = function() return nil end,
    object = function() return nil end,
  }
  sl_env.check_light(s1)
  assert(#created == 1 and created[1].sec == "device_torch" and created[1].parent_id == 206,
    "A2a living stalker at night must still spawn device_torch")

  -- Case A2b: Case 10c compatibility — mock NPC WITHOUT :character_community() must not error
  local mock10c = {
    id = function() return 208 end,
    alive = function() return true end,
    position = function() return make_vec(0, 0, 0) end,
    best_enemy = function() return nil end,
    object = function() return nil end,
  }
  sl_env.check_light(mock10c)
  assert(#created == 2 and created[2].parent_id == 208,
    "A2b mock NPC without :character_community() must remain compatible")

  pass("A1/A2 sr_light disables+releases zombied torches, never spawns them, preserves living & Case 10c mocks")
end

-- A3: xr_motivator motivator_binder:on_item_take extinguishes zombied device_torch on Frame 0 before C++ attach
do
  local callbacks_fired = {}
  local mot_env = make_env({
    object_binder = {},
    SendScriptCallback = function(name, npc, item)
      callbacks_fired[#callbacks_fired + 1] = { name = name, npc = npc, item = item }
    end,
    device = function() return { is_paused = function() return false end } end,
    utils = {},
    db = { storage = {} },
    time_global = function() return 1000 end,
  })
  run_in_env(base .. "xr_motivator.script", mot_env)

  local z_torch = {
    _attached = false, -- savegame reload: unattached yet CTorch::m_active=true
    _active = true,
    section = function() return "device_torch" end,
    attachable_item_enabled = function(s) return s._attached end,
    enable_attachable_item = function(s, v) s._attached = v end,
    torch_enabled = function(s) return s._active end,
    enable_torch = function(s, v) s._active = v end,
  }
  local z_binder = setmetatable({
    object = { character_community = function() return "zombied" end },
    st = { srlight_timer = 999999 },
  }, mot_env.motivator_binder)
  z_binder:on_item_take(z_torch)
  assert(z_torch._active == false, "A3a zombied on_item_take must switch off savegame-active device_torch")
  assert(z_binder.st.srlight_timer == nil, "A3a zombied on_item_take must clear srlight_timer for immediate release")
  assert(#callbacks_fired == 1 and callbacks_fired[1].name == "npc_on_item_take", "A3a must still forward npc_on_item_take")

  -- Living stalker taking device_torch must NOT have it extinguished or timer cleared
  local s_torch = {
    _attached = true,
    _active = true,
    section = function() return "device_torch" end,
    attachable_item_enabled = function(s) return s._attached end,
    enable_attachable_item = function(s, v) s._attached = v end,
    torch_enabled = function(s) return s._active end,
    enable_torch = function(s, v) s._active = v end,
  }
  local s_binder = setmetatable({
    object = { character_community = function() return "stalker" end },
    st = { srlight_timer = 999999 },
  }, mot_env.motivator_binder)
  s_binder:on_item_take(s_torch)
  assert(s_torch._attached == true and s_torch._active == true, "A3b living stalker on_item_take must leave torch intact")
  assert(s_binder.st.srlight_timer == 999999, "A3b living stalker srlight_timer must stay intact")

  pass("A3 xr_motivator on_item_take extinguishes zombied torch on Frame 0 and preserves living stalkers")
end

-- A4: sim_squad_scripted:set_squad_community("zombied") immediately disables & releases member torches (psydecay path)
do
  local disable_calls = {}
  local community_set = {}
  local db_storage = {
    [301] = {
      srlight_timer = 88888,
      object = {
        id = function() return 301 end,
        set_character_community = function(_, c) community_set[301] = c end,
      },
    },
    [302] = {
      srlight_timer = 77777,
      object = {
        id = function() return 302 end,
        set_character_community = function(_, c) community_set[302] = c end,
      },
    },
  }
  local sss_env = make_env({
    cse_alife_online_offline_group = {},
    db = { storage = db_storage },
    utils = { debug = function() end },
    sr_light = {
      disable_torch = function(obj, rel)
        disable_calls[#disable_calls + 1] = { id = obj:id(), release = rel }
      end,
    },
    SIMBOARD = { setup_squad_and_group = function() end },
    ini_file = function() return { r_string_ex = function() return nil end, line_count = function() return 0 end, section_for_each = function() end } end,
    system_ini = function() return { r_string_ex = function() return nil end, section_for_each = function() end } end,
    game_ini = function() return { r_string_ex = function() return nil end, section_for_each = function() end } end,
  })
  run_in_env(base .. "sim_squad_scripted.script", sss_env)

  local function make_squad(member_id)
    local member = {
      id = member_id,
      object = {
        id = member_id,
        name = function() return "npc_" .. member_id end,
        set_community = function() end,
      },
    }
    return setmetatable({
      id = 900 + member_id,
      name = function() return "sq_" .. member_id end,
      squad_members = function()
        local done = false
        return function()
          if done then return nil end
          done = true
          return member
        end
      end,
    }, sss_env.sim_squad_scripted)
  end

  local sq_z = make_squad(301)
  sq_z:set_squad_community("zombied")
  assert(community_set[301] == "zombied", "A4a community must be updated to zombied")
  assert(#disable_calls == 1 and disable_calls[1].id == 301 and disable_calls[1].release == true,
    "A4a set_squad_community('zombied') must immediately call sr_light.disable_torch(client_obj, true)")
  assert(db_storage[301].srlight_timer == nil, "A4a must clear srlight_timer")

  local sq_b = make_squad(302)
  sq_b:set_squad_community("bandit")
  assert(#disable_calls == 1, "A4b converting to non-zombied must not disable torch")
  assert(db_storage[302].srlight_timer == 77777, "A4b converting to non-zombied must preserve srlight_timer")

  pass("A4 sim_squad_scripted:set_squad_community('zombied') extinguishes and releases torches immediately")
end

-- A5: xr_effects.set_torch_state refuses to turn ON torch for zombied NPCs
do
  local z_torch = {
    _attached = false,
    _active = true,
    enable_attachable_item = function(s, v) s._attached = v end,
    torch_enabled = function(s) return s._active end,
    enable_torch = function(s, v) s._active = v end,
  }
  local s_torch = {
    _attached = false,
    _active = false,
    enable_attachable_item = function(s, v) s._attached = v end,
    torch_enabled = function(s) return s._active end,
    enable_torch = function(s, v) s._active = v end,
  }
  local story_objs = {
    story_z = {
      character_community = function() return "zombied" end,
      object = function(_, sec) return sec == "device_torch" and z_torch or nil end,
    },
    story_s = {
      character_community = function() return "stalker" end,
      object = function(_, sec) return sec == "device_torch" and s_torch or nil end,
    },
  }
  local fx_env = make_env({
    get_story_object = function(id) return story_objs[id] end,
    ini_file = function() return { r_string_ex = function() return nil end } end,
    system_ini = function() return { r_string_ex = function() return nil end } end,
    particles_object = function() return {} end,
    sound_object = function() return {} end,
    db = { storage = {} },
  })
  run_in_env(base .. "xr_effects.script", fx_env)

  fx_env.set_torch_state(nil, nil, { "story_z", "on" })
  assert(z_torch._attached == false and z_torch._active == false,
    "A5a xr_effects.set_torch_state must never enable torch on zombied NPC and must extinguish active torch")

  fx_env.set_torch_state(nil, nil, { "story_s", "on" })
  assert(s_torch._attached == true, "A5b xr_effects.set_torch_state must still enable torch on living stalker")

  pass("A5 xr_effects.set_torch_state blocks enabling torch on zombied NPCs")
end

-- A6: m_stalker_zombied.ltx [stalker_zombied] attachable_items excludes device_torch
do
  local fh = assert(io.open(ltx_zombied_path, "rb"), "cannot open " .. ltx_zombied_path)
  local txt = fh:read("*all")
  fh:close()
  local sec = assert(txt:match("%[stalker_zombied%]%s*:%s*stalker(.-)\n%["),
    "A6 [stalker_zombied]:stalker section not found")
  local attach_line = assert(sec:match("attachable_items%s*=%s*([^\r\n;]+)"),
    "A6 attachable_items line missing in [stalker_zombied]")
  assert(not attach_line:find("device_torch", 1, true),
    "A6 [stalker_zombied] attachable_items must not contain device_torch: got " .. attach_line)
  assert(attach_line:find("attachable_item", 1, true),
    "A6 [stalker_zombied] attachable_items must retain attachable_item")

  pass("A6 m_stalker_zombied.ltx excludes device_torch from [stalker_zombied] attachable_items")
end

-- ============================================================================
-- ISSUE B: Newly converted / reloaded rising zombies appear lying down on Frame 0
-- ============================================================================

-- Helper to construct a realistic gw_zombied test harness with real state_mgr_animation semantics
local function make_gw_zombied_harness()
  local tg = 20000
  local saved_vars = {}
  local db_storage = {}
  local csm_registry = {}
  local csm_add_log = {}
  local csm_remove_log = {}
  local registered_cbs = {}
  local next_id = 7000
  local objects_by_id = {}
  local se_objs = {}

  local csm = {
    add = function(_, req_id, owner_id, cb)
      csm_add_log[#csm_add_log + 1] = { id = req_id, owner = owner_id, cb = cb }
      csm_registry[req_id] = { owner = owner_id, cb = cb }
    end,
    remove = function(_, req_id, owner_id)
      csm_remove_log[#csm_remove_log + 1] = { id = req_id, owner = owner_id, existed = csm_registry[req_id] ~= nil }
      assert(csm_registry[req_id] ~= nil, "csm:remove called on missing callback id=" .. tostring(req_id))
      csm_registry[req_id] = nil
    end,
  }

  local function fire_csm(id, npc)
    local rec = csm_registry[id]
    assert(rec, "expected pending client_spawn_manager callback for id=" .. tostring(id))
    csm_registry[id] = nil
    rec.cb(id, npc)
  end

  local function make_npc(nid, comm, pos)
    local anims = {}
    local calls = { clear = 0, add = {}, set_item = 0, wounded = {}, move_en = {} }
    local npc = {
      _anims = anims,
      _calls = calls,
      _pos = pos or make_vec(10, 0, 10),
      health = 1.0,
      id = function() return nid end,
      name = function() return "npc_" .. nid end,
      alive = function() return true end,
      character_community = function() return comm end,
      character_rank = function() return 300 end,
      position = function(s) return s._pos end,
      level_vertex_id = function() return 100 end,
      game_vertex_id = function() return 5 end,
      set_npc_position = function(s, p) s._pos = p end,
      set_health_ex = function(s, h) s.health = h end,
      wounded = function(_, v) calls.wounded[#calls.wounded + 1] = v end,
      movement_enabled = function(_, v) calls.move_en[#calls.move_en + 1] = v end,
      set_movement_type = function() end,
      set_body_state = function() end,
      set_mental_state = function() end,
      set_item = function() calls.set_item = calls.set_item + 1 end,
      set_sight = function() end,
      clear_animations = function()
        calls.clear = calls.clear + 1
        for i = #anims, 1, -1 do anims[i] = nil end
      end,
      add_animation = function(_, anm)
        calls.add[#calls.add + 1] = anm
        anims[#anims + 1] = anm
      end,
      animation_count = function() return #anims end,
      iterate_inventory = function() end,
    }
    -- Build realistic state_mgr mock whose animation:set_state / set_control mirrors state_mgr_animation.script
    local sm = {
      combat = true,
      alife = true,
      target_state = "idle",
      fast_set = false,
      animstate = {
        states = { current_state = nil, target_state = nil, anim_marker = nil },
        set_state = function(s, st) s.states.current_state = st; s.states.target_state = st end,
        set_control = function() end,
      },
      animation = {
        states = { current_state = nil, target_state = nil, anim_marker = nil, next_rnd = 0 },
        set_state = function(s, st, fast)
          if fast then npc:clear_animations() end
          s.states.anim_marker = nil
          s.states.current_state = st
          s.states.target_state = st
          s.states.next_rnd = tg
        end,
        set_control = function(s)
          if s.states.current_state == "wounded_zombie_rise" then
            npc:add_animation("wounded_idle_0", true, false)
          end
        end,
      },
    }
    db_storage[nid] = { object = npc, state_mgr = sm }
    objects_by_id[nid] = npc
    return npc, sm
  end

  local target_squad = {
    id = 5000,
    player_id = "zombied",
    position = make_vec(12, 0, 10),
    m_game_vertex_id = 5,
    m_level_vertex_id = 100,
    section_name = function() return "zombied_sim_squad_novice" end,
    npc_count = function() return 2 end,
    add_squad_member = function(_, sec, pos, lvid, gvid)
      next_id = next_id + 1
      local id = next_id
      se_objs[id] = {
        id = id,
        section_name = function() return sec end,
        position = pos,
        m_level_vertex_id = lvid,
        m_game_vertex_id = gvid,
      }
      return id
    end,
  }

  local victim_id = 6001
  local victim_npc = make_npc(victim_id, "stalker", make_vec(10, 0, 10))
  victim_npc.alive = function() return false end
  se_objs[victim_id] = {
    id = victim_id,
    section_name = function() return "sim_default_stalker_1" end,
    position = make_vec(10, 0, 10),
    m_level_vertex_id = 100,
    m_game_vertex_id = 5,
  }
  local killer_z = make_npc(6002, "zombied", make_vec(12, 0, 10))
  se_objs[5000] = target_squad

  local sim = {
    object = function(_, id) return se_objs[id] end,
    release = function(_, se) if se then se_objs[se.id] = nil end end,
  }

  local gw_env = make_env({
    MAX_COUNT_ID_SIZE = 65535,
    MAX_U32_TYPE_SIZE = 4294967295,
    db = {
      storage = db_storage,
      offline_objects = {},
      spawned_vertex_by_id = {},
      actor = { id = function() return 0 end, position = function() return make_vec(15, 0, 15) end },
    },
    SIMBOARD = { squads = { [5000] = target_squad }, setup_squad_and_group = function() end },
    time_global = function() return tg end,
    IsStalker = function(o) return o ~= nil end,
    IsMonster = function() return false end,
    alife = function() return sim end,
    alife_object = function(id) return se_objs[id] end,
    alife_release = function(se) if se then se_objs[se.id] = nil end end,
    game_graph = function()
      return {
        vertex = function(_, _) return { level_id = function() return 1 end } end,
      }
    end,
    level = {
      object_by_id = function(id) return objects_by_id[id] end,
      vertex_id = function() return 100 end,
      vertex_position = function() return make_vec(10, 0, 10) end,
      client_spawn_manager = function() return csm end,
    },
    get_object_squad = function(o)
      if o == killer_z then return target_squad end
      return nil
    end,
    move = { stand = 2, crouch = 0 },
    anim = { danger = 1 },
    object = { idle = 0 },
    look = { cur_dir = 0 },
    state_lib = { states = { wounded_zombie_rise = { weapon = "none" }, wounded_zombie = { weapon = "none" } } },
    state_mgr = {
      set_state = function(npc, st_name, _, _, _, extra)
        local st = db_storage[npc:id()]
        if st and st.state_mgr then
          st.state_mgr.target_state = st_name
          st.state_mgr.fast_set = extra and extra.fast_set or false
        end
      end,
    },
    utils = {
      save_var = function(npc, k, v)
        local id = npc:id()
        saved_vars[id] = saved_vars[id] or {}
        saved_vars[id][k] = v
      end,
      load_var = function(npc, k)
        local id = npc:id()
        return saved_vars[id] and saved_vars[id][k] or nil
      end,
      level_vertex_position = function() return make_vec(10, 0, 10) end,
    },
    RegisterScriptCallback = function(name, fn)
      registered_cbs[name] = fn
    end,
  })

  -- Make random deterministic so ONLINE_RAISE_CHANCE always passes
  local orig_random = math.random
  gw_env.math = setmetatable({
    random = function(a, b)
      if a and b then return a end
      return 1
    end,
  }, { __index = math })

  run_in_env(base .. "gw_zombied.script", gw_env)
  gw_env.math = setmetatable({ random = orig_random }, { __index = math })

  return {
    env = gw_env,
    set_tg = function(v) tg = v end,
    get_tg = function() return tg end,
    saved_vars = saved_vars,
    db_storage = db_storage,
    csm_registry = csm_registry,
    csm_add_log = csm_add_log,
    csm_remove_log = csm_remove_log,
    registered_cbs = registered_cbs,
    fire_csm = fire_csm,
    make_npc = make_npc,
    victim_npc = victim_npc,
    killer_z = killer_z,
    se_objs = se_objs,
  }
end

-- B1: execute_raise -> npc_on_net_spawn -> client_spawn_manager callback primes wounded_idle_0 on Frame 0
do
  local h = make_gw_zombied_harness()
  h.env.math = setmetatable({ random = function(a, b) return b and a or 1 end }, { __index = math })

  h.env.npc_on_death_callback(h.victim_npc, h.killer_z)
  h.set_tg(40000)
  h.env.process_pending_raises(40000)

  assert(#h.csm_add_log == 1, "B1 execute_raise must register client_spawn_manager callback")
  local new_id = h.csm_add_log[1].id
  assert(h.csm_add_log[1].owner == 0, "B1 client_spawn_manager owner must be 0")
  assert(h.csm_registry[new_id] ~= nil, "B1 callback must be pending before client spawn")

  local risen_npc, sm = h.make_npc(new_id, "zombied", make_vec(10, 0, 10))

  -- Step 1: Engine fires npc_on_net_spawn BEFORE CAI_Stalker::animation().reload()
  h.env.npc_on_net_spawn(risen_npc, h.se_objs[new_id])
  assert(risen_npc._calls.clear == 0, "B1 npc_on_net_spawn must NOT call clear_animations before animation().reload()")
  assert(h.db_storage[new_id]._wake_order == true, "B1 npc_on_net_spawn must set _wake_order = true")
  assert(h.env.is_rising(new_id) == true, "B1 rising_npcs[new_id] must be active")

  -- Step 2: Engine finishes CAI_Stalker::animation().reload() and fires client_spawn_manager().callback(O) BEFORE UpdateCL()
  h.fire_csm(new_id, risen_npc)
  assert(sm.animation.states.current_state == "wounded_zombie_rise",
    "B1 on_risen_client_spawn must prime sm.animation current_state to wounded_zombie_rise")
  assert(risen_npc:animation_count() == 1 and risen_npc._anims[1] == "wounded_idle_0",
    "B1 on_risen_client_spawn must queue wounded_idle_0 BEFORE first UpdateCL()")
  assert(risen_npc._calls.set_item >= 1, "B1 must disarm with set_item(object.idle, nil)")

  -- Step 3: Later reset_state() must NOT try to csm:remove an already-fired callback
  h.env.reset_state()
  assert(#h.csm_remove_log == 0, "B1 reset_state must not call csm:remove on already-fired callback")

  pass("B1 execute_raise -> client_spawn_manager primes wounded_idle_0 on Frame 0 before UpdateCL")
end

-- B2: Unfired client_spawn_manager callbacks are cleaned up on actor_on_net_destroy / on_level_changing / reset_state
do
  local h = make_gw_zombied_harness()
  h.env.math = setmetatable({ random = function(a, b) return b and a or 1 end }, { __index = math })
  h.env.on_game_start()
  assert(type(h.registered_cbs["actor_on_net_destroy"]) == "function",
    "B2 on_game_start must register actor_on_net_destroy cleanup callback")

  h.env.npc_on_death_callback(h.victim_npc, h.killer_z)
  h.set_tg(40000)
  h.env.process_pending_raises(40000)
  assert(#h.csm_add_log == 1, "B2 expected 1 pending csm callback")
  local pending_id = h.csm_add_log[1].id
  assert(h.csm_registry[pending_id] ~= nil, "B2 callback must be in registry")

  -- Simulate disconnect / savegame reload / level change before NPC ever came online
  h.registered_cbs["actor_on_net_destroy"]()
  assert(next(h.csm_registry) == nil, "B2 actor_on_net_destroy must leave client_spawn_manager registry empty")
  assert(#h.csm_remove_log == 1 and h.csm_remove_log[1].id == pending_id and h.csm_remove_log[1].existed == true,
    "B2 must call csm:remove(pending_id, 0) exactly once")

  -- Calling reset_state() again must be idempotent (no duplicate csm:remove error)
  h.env.reset_state()
  assert(#h.csm_remove_log == 1, "B2 repeated reset_state must not double-remove")

  pass("B2 unfired client_spawn_manager callbacks are cleanly removed on actor_on_net_destroy / level change")
end

-- B3: Savegame reload of Stage 2 rising zombie (no wear_pending) restores rising_npcs and primes on first actor_on_update
do
  local h = make_gw_zombied_harness()
  h.env.math = setmetatable({ random = function(a, b) return b and a or 1 end }, { __index = math })
  h.set_tg(1000)

  local nid = 8100
  local npc, sm = h.make_npc(nid, "zombied", make_vec(20, 0, 20))
  -- Simulate saved Stage 2 pstor from previous session before tg reset
  h.saved_vars[nid] = {
    gw_zombie_rising_until = 505000,
    gw_zombie_standup_until = nil,
    wounded_state = "wounded_zombie",
    wounded_fight = "false",
  }

  -- net_spawn runs with NO wear_pending[nid]
  h.env.npc_on_net_spawn(npc, { id = nid })
  assert(npc._calls.clear == 0, "B3 savegame net_spawn must NOT call clear_animations")
  assert(h.env.is_rising(nid) == true, "B3 savegame reload must restore rising_npcs[nid]")
  local clamped = h.saved_vars[nid].gw_zombie_rising_until
  assert(clamped >= 1000 + h.env.MIN_TURN_MS and clamped <= 1000 + h.env.MAX_TURN_MS,
    "B3 stale gw_zombie_rising_until from previous session must be clamped: got " .. tostring(clamped))
  assert(h.db_storage[nid]._wake_order == true, "B3 savegame reload must set _wake_order = true")

  -- First actor_on_update tick (even with tg delta < TICK_INTERVAL_MS!) drains deferred_prime
  h.set_tg(1010)
  h.env.actor_on_update()
  assert(sm.animation.states.current_state == "wounded_zombie_rise",
    "B3 first actor_on_update must prime sm.animation for reloaded Stage 2 zombie")
  assert(npc:animation_count() == 1 and npc._anims[1] == "wounded_idle_0",
    "B3 first actor_on_update must queue wounded_idle_0")

  pass("B3 savegame-reloaded Stage 2 rising zombie restores state, clamps timer, and primes on tick 1")
end

-- B4: xr_wounded action_wounded:initialize preserves primed rising anim AND falls back when active_item blocks flush_updates
do
  local tg = 5000
  local st_calls = {}
  local saved = {}
  local db_storage = {}

  local xrw_env = make_env({
    MAX_COUNT_ID_SIZE = 65535,
    action_base = { initialize = function() end, execute = function() end, finalize = function() end },
    property_evaluator = {},
    db = { storage = db_storage },
    time_global = function() return tg end,
    move = { stand = 2, crouch = 0 },
    anim = { danger = 1 },
    object = { idle = 0 },
    look = { cur_dir = 0 },
    state_lib = { states = { wounded_zombie_rise = { weapon = "none" }, wounded_zombie = { weapon = "none" } } },
    state_mgr = {
      set_state = function(npc, s, _, _, _, extra)
        st_calls[#st_calls + 1] = { id = npc:id(), s = s, fast = extra and extra.fast_set }
      end,
    },
    utils = {
      load_var = function(npc, k)
        local t = saved[npc:id()]
        return t and t[k] or nil
      end,
      save_var = function(npc, k, v)
        local id = npc:id()
        saved[id] = saved[id] or {}
        saved[id][k] = v
      end,
    },
    xr_logic = { parse_condlist = function() return {} end, pick_section_from_condlist = function() return "wounded_zombie" end },
    xr_sound = { set_sound_play = function() end },
  })
  run_in_env(base .. "xr_wounded.script", xrw_env)

  -- B4a: Already primed by on_risen_client_spawn -> must NOT clear_animations or flush_updates
  local clear_cnt, flush_cnt = 0, 0
  local anims_a = { "wounded_idle_0" }
  local npc_a = {
    id = function() return 9101 end,
    alive = function() return true end,
    character_community = function() return "zombied" end,
    set_desired_position = function() end,
    set_desired_direction = function() end,
    clear_animations = function()
      clear_cnt = clear_cnt + 1
      anims_a = {}
    end,
    animation_count = function() return #anims_a end,
    set_movement_type = function() end,
    set_body_state = function() end,
    set_mental_state = function() end,
    set_item = function() end,
    set_sight = function() end,
    movement_enabled = function() end,
    disable_trade = function() end,
    wounded = function() end,
  }
  saved[9101] = {
    wounded_state = "wounded_zombie",
    gw_zombie_rising_until = 10000,
    gw_zombie_standup_until = nil,
  }
  db_storage[9101] = {
    state_mgr = {
      target_state = "wounded_zombie_rise",
      animation = { states = { current_state = "wounded_zombie_rise" } },
      flush_updates = function() flush_cnt = flush_cnt + 1 end,
    },
  }
  local act_a = xrw_env.action_wounded("wounded", { wound_manager = { update = function() end } })
  act_a.object = npc_a
  act_a:initialize()
  assert(clear_cnt == 0, "B4a action_wounded:initialize must NOT wipe already-primed rising animation")
  assert(flush_cnt == 0, "B4a action_wounded:initialize must skip flush_updates when already primed")
  assert(npc_a:animation_count() == 1, "B4a primed wounded_idle_0 must remain intact")
  assert(st_calls[1] and st_calls[1].s == "wounded_zombie_rise" and st_calls[1].fast == true,
    "B4a must still call state_mgr.set_state(npc, 'wounded_zombie_rise', ..., {fast_set=true})")

  -- B4b: NOT primed AND flush_updates blocked by active_item() ~= nil -> fallback primes animation directly
  local flush_b, set_ctrl_b = 0, 0
  local anims_b = {}
  local npc_b = {
    id = function() return 9102 end,
    alive = function() return true end,
    character_community = function() return "zombied" end,
    active_item = function() return { section = "wpn_ak74" } end,
    set_desired_position = function() end,
    set_desired_direction = function() end,
    clear_animations = function() anims_b = {} end,
    add_animation = function(_, a) anims_b[#anims_b + 1] = a end,
    animation_count = function() return #anims_b end,
    set_movement_type = function() end,
    set_body_state = function() end,
    set_mental_state = function() end,
    set_item = function() end,
    set_sight = function() end,
    movement_enabled = function() end,
    disable_trade = function() end,
    wounded = function() end,
  }
  saved[9102] = {
    wounded_state = "wounded_zombie",
    gw_zombie_rising_until = 10000,
    gw_zombie_standup_until = nil,
  }
  local sm_b = {
    target_state = "idle",
    animstate = { set_state = function() end, set_control = function() end },
    animation = {
      states = { current_state = nil, next_rnd = 0 },
      set_state = function(s, st) s.states.current_state = st end,
      set_control = function(s)
        set_ctrl_b = set_ctrl_b + 1
        if s.states.current_state == "wounded_zombie_rise" then
          npc_b:add_animation("wounded_idle_0", true, false)
        end
      end,
    },
    flush_updates = function()
      -- Simulate GOAP weapon==false blocking act_state_mgr_animation_start
      flush_b = flush_b + 1
    end,
  }
  db_storage[9102] = { state_mgr = sm_b }
  local act_b = xrw_env.action_wounded("wounded", { wound_manager = { update = function() end } })
  act_b.object = npc_b
  act_b:initialize()
  assert(flush_b == 1, "B4b unprimed initialize must run flush_updates")
  assert(sm_b.animation.states.current_state == "wounded_zombie_rise" and npc_b:animation_count() == 1,
    "B4b fallback must directly prime wounded_zombie_rise when flush_updates leaves animation empty")
  assert(set_ctrl_b >= 1, "B4b fallback must call sm.animation:set_control()")

  pass("B4 xr_wounded:initialize preserves primed anim and falls back when flush_updates is weapon-blocked")
end

-- B5: smart_terrain.setup_gulag_and_logic_on_spawn initializes generic logic when smart is offline (begin_job == false)
do
  local init_calls = {}
  local setup_logic_calls = {}
  local se_objs = {}
  local db_env = {
    storage = {},
    offline_objects = {},
    spawned_vertex_by_id = {},
    actor = {},
  }
  local st_env = make_env({
    MAX_COUNT_ID_SIZE = 65535,
    clsid = { smart_terrain = 100 },
    cse_alife_smart_zone = {},
    db = db_env,
    alife_object = function(id) return se_objs[id] end,
    xr_logic = {
      initialize_obj = function(obj, st, loaded)
        init_calls[#init_calls + 1] = { id = obj:id(), loaded = loaded }
      end,
    },
    gw_zombied = { is_rising_pending = function() return true end },
    SIMBOARD = { squads = {} },
    ini_file = function() return { r_string_ex = function() return nil end } end,
    system_ini = function() return { r_string_ex = function() return nil end } end,
  })
  run_in_env(base .. "smart_terrain.script", st_env)

  -- Case B5a: offline smart assigns npc_info.job with begin_job = false (does NOT call setup_logic)
  local offline_smart = {
    online = false,
    clsid = function() return 100 end,
    npc_info = {
      [9201] = { job = nil, begin_job = false },
    },
    select_npc_job = function(s, info)
      info.job = { section = "logic@offline_job", exclusive = false }
      info.begin_job = false -- because s.online == false
      return nil
    end,
    setup_logic = function(_, obj)
      setup_logic_calls[#setup_logic_calls + 1] = obj:id()
    end,
  }
  se_objs[9201] = { id = 9201, m_smart_terrain_id = 4001 }
  se_objs[4001] = offline_smart
  db_env.offline_objects[9201] = {}
  local obj_a = { id = function() return 9201 end }
  st_env.setup_gulag_and_logic_on_spawn(obj_a, {}, se_objs[9201], 0, false)
  assert(#init_calls == 1 and init_calls[1].id == 9201,
    "B5a offline smart with begin_job==false must fall back to xr_logic.initialize_obj so st.wounded is set up")

  -- Case B5b: online smart sets begin_job = true and calls setup_logic -> must NOT double-call xr_logic.initialize_obj
  local online_smart = {
    online = true,
    clsid = function() return 100 end,
    npc_info = {
      [9202] = { job = nil, begin_job = false },
    },
    select_npc_job = function(s, info)
      info.job = { section = "logic@online_job", exclusive = false }
      info.begin_job = true
      s:setup_logic({ id = function() return 9202 end })
      return true
    end,
    setup_logic = function(_, obj)
      setup_logic_calls[#setup_logic_calls + 1] = obj:id()
    end,
  }
  se_objs[9202] = { id = 9202, m_smart_terrain_id = 4002 }
  se_objs[4002] = online_smart
  db_env.offline_objects[9202] = {}
  local obj_b = { id = function() return 9202 end }
  st_env.setup_gulag_and_logic_on_spawn(obj_b, {}, se_objs[9202], 0, false)
  assert(#setup_logic_calls == 1 and setup_logic_calls[1] == 9202, "B5b online smart must run setup_logic")
  assert(#init_calls == 1, "B5b online smart with begin_job==true must NOT double-call xr_logic.initialize_obj")

  pass("B5 smart_terrain initializes generic logic for offline-smart spawns (begin_job==false) without double-init")
end

-- B6: OpenXRay +2 local-limit compile checks on all 7 edited scripts + Case 99a guard
do
  local scripts = {
    base .. "sr_light.script",
    base .. "xr_motivator.script",
    base .. "sim_squad_scripted.script",
    base .. "xr_effects.script",
    base .. "gw_zombied.script",
    base .. "xr_wounded.script",
    base .. "smart_terrain.script",
  }
  for _, spath in ipairs(scripts) do
    local fh = assert(io.open(spath, "rb"), "cannot open " .. spath)
    local src = fh:read("*all")
    fh:close()
    local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
    assert(fn, "B6 OpenXRay +2 local limit failed for " .. spath .. ": " .. tostring(cerr))
  end

  local fh = assert(io.open(base .. "gw_zombied.script", "rb"))
  local gz_src = fh:read("*all")
  fh:close()
  local ns_body = assert(gz_src:match("function npc_on_net_spawn.-(\n.-)\nend"))
  assert(not ns_body:find("clear_animations", 1, true), "B6/99a npc_on_net_spawn must NOT call clear_animations")
  assert(not ns_body:find("flush_updates", 1, true), "B6/99a npc_on_net_spawn must NOT call flush_updates")
  assert(ns_body:find("_wake_order = true", 1, true), "B6/99a npc_on_net_spawn must set _wake_order = true")

  pass("B6 OpenXRay +2 local-limit compile checks and Case 99a invariants pass on all 7 scripts")
end

print(string.format("\nALL TESTS PASSED (%d passed, %d failed)", passed, failed))

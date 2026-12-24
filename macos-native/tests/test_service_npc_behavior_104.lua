-- Regression tests for #104: Service NPC behavior (traders, mechanics, medics, barmen, explorers)
-- Covers:
--   1. xr_combat_ignore: no permanent pstor disable on NPC/mutant hit, 12s runtime self-defense
--      against exact attacker only, stale pstor auto-heal, actor-hit preserved, leaders/story/
--      companions unaffected, tight 9m LOS gate blocking courtyard/wall fights.
--   2. gw_squad_combat: duty_area={kind="service"} for ALL service squads, task_ignores tight
--      9m LOS + specific self-defense attacker (no 18m/22m blind zone, no unattributed hit_at),
--      npc_on_hear_callback early-return for service squads, service_in_combat tracks runtime
--      self-defense, service_post leash clamped to 15m^2 for all service squads.
--   3. xr_danger: suppresses ambient/indirect dangers for service NPCs, allows only direct hit /
--      grenade <=8m / visible enemy <=8m with <=4.5s inertion, drops immediately when threat ends,
--      skips npc_on_hear_callback script_danger, anchors leash to job/post (4m) NOT smart center,
--      holds hide_na in place instead of wandering/strafing/fleeing 20-35m.
--   4. xr_meet: service NPCs without active best_enemy remain talkable even if combat_active is true.

local function make_vec(x, y, z)
  local v = { x = x or 0, y = y or 0, z = z or 0 }
  function v:distance_to_sqr(o)
    local dx = self.x - (o.x or 0)
    local dy = self.y - (o.y or 0)
    local dz = self.z - (o.z or 0)
    return dx * dx + dy * dy + dz * dz
  end
  function v:distance_to(o)
    return math.sqrt(self:distance_to_sqr(o))
  end
  function v:sub(o)
    return make_vec(self.x - (o.x or 0), self.y - (o.y or 0), self.z - (o.z or 0))
  end
  function v:set(a, b, c)
    if type(a) == "table" then
      self.x, self.y, self.z = a.x or 0, a.y or 0, a.z or 0
    else
      self.x, self.y, self.z = a or 0, b or 0, c or 0
    end
    return self
  end
  function v:magnitude()
    return math.sqrt(self.x * self.x + self.y * self.y + self.z * self.z)
  end
  function v:normalize()
    local m = self:magnitude()
    if m > 0 then self.x, self.y, self.z = self.x / m, self.y / m, self.z / m end
    return self
  end
  return v
end

local function make_base_env(extra)
  local env = setmetatable({}, { __index = _G })
  env.vector = function() return make_vec(0, 0, 0) end
  env.vector_rotate_y = function(v) return make_vec(v.x, v.y, v.z) end
  env.MAX_COUNT_ID_SIZE = 65535
  env.MAX_U32_TYPE_SIZE = 4294967295
  env.game_object = { enemy = 2, neutral = 1, friend = 0, level_path = 0 }
  env.move = { line = 0, crouch = 0 }
  env.clsid = { script_stalker = 1, actor = 2 }
  env.stalker_ids = {
    property_alive = 1, property_enemy = 2, property_danger = 3, property_anomaly = 4,
    action_danger_planner = 5,
  }
  env.xr_actions_id = { alife = 10, state_mgr = 20, animpoint_action = 100, stohe_meet_base = 200 }
  env.xr_evaluators_id = { sidor_wounded_base = 30, wounded_exist = 31 }
  env.property_evaluator = {}
  setmetatable(env.property_evaluator, {
    __call = function(_, ...)
      return {}
    end,
  })
  env.action_base = {
    initialize = function() end,
    execute = function() end,
    finalize = function() end,
  }
  env.class = function(name)
    local cls = {}
    cls.__index = cls
    setmetatable(cls, {
      __call = function(c, ...)
        local inst = setmetatable({}, c)
        if inst.__init then inst:__init(...) end
        return inst
      end,
    })
    env[name] = cls
    return function(base)
      if type(base) == "table" then
        setmetatable(cls, {
          __index = base,
          __call = function(c, ...)
            local inst = setmetatable({}, c)
            if inst.__init then inst:__init(...) end
            return inst
          end,
        })
      end
      return cls
    end
  end
  env.super = function() end
  env.printf = function() end
  env.ini_file_ex = function() return nil end
  env.strformat = function(fmt, ...) return string.format(fmt, ...) end
  env.RegisterScriptCallback = function() end
  env.SendScriptCallback = function() end
  env.get_console = function() return nil end
  env.device = function() return { precache_frame = 0 } end
  env.level = {
    rain_factor = function() return 0 end,
    get_time_hours = function() return 12 end,
    object_by_id = function() return nil end,
    vertex_position = function(vid) return make_vec(vid, 0, 0) end,
    vertex_in_direction = function(vid) return vid end,
  }
  env.alun_utils = {
    get_current_action_id = function() return 0 end,
    collect_section = function() return {} end,
    accessible = function() return true end,
    try_to_strafe = function() return 999 end,
    try_go_backward = function() return 998 end,
    try_go_cover = function() return 997 end,
  }
  if extra then
    for k, v in pairs(extra) do env[k] = v end
  end
  return env
end

local function load_into(path, env)
  local chunk = assert(loadfile(path))
  setfenv(chunk, env)
  chunk()
  return env
end

local passed = 0
local function case(name, fn)
  fn()
  passed = passed + 1
  print("PASS " .. name)
end

local function make_npc(opts)
  local o = {
    _id = opts.id or 100,
    _name = opts.name or "sim_default_kontrol_trader_100",
    _sec = opts.section or "sim_default_kontrol_trader",
    _comm = opts.comm or "kontrol",
    _pos = opts.pos or make_vec(0, 0, 0),
    _alive = opts.alive ~= false,
    _stalker = opts.stalker ~= false,
    _monster = opts.monster == true,
    _see = opts.see or false,
    _rel = opts.relation or 2,
    _be = opts.best_enemy,
    _talking = opts.talking == true,
    _lvid = opts.lvid or 10,
    _infos = opts.infos or {},
  }
  function o:id() return self._id end
  function o:name() return self._name end
  function o:section() return self._sec end
  function o:character_community() return self._comm end
  function o:position() return self._pos end
  function o:alive() return self._alive end
  function o:see(e)
    if type(self._see) == "function" then return self._see(self, e) end
    return self._see == true
  end
  function o:relation(e)
    if type(self._rel) == "function" then return self._rel(self, e) end
    return self._rel
  end
  function o:memory_time() return 0 end
  function o:best_enemy() return self._be end
  function o:is_talking() return self._talking end
  function o:level_vertex_id() return self._lvid end
  function o:direction() return make_vec(1, 0, 0) end
  function o:has_info(k) return self._infos[k] == true end
  function o:clear_animations() end
  function o:set_path_type() end
  function o:path_type() return 0 end
  function o:set_detail_path_type() end
  function o:set_desired_direction() end
  function o:set_enemy_callback(fn, obj) self._enemy_cb, self._enemy_obj = fn, obj end
  function o:vertex_in_direction(lvid) return lvid + 30 end
  function o:accessible() return true end
  return o
end

-- ============================================================================
-- 1. xr_combat_ignore.script
-- ============================================================================
case("1_xr_combat_ignore_service_classification_and_self_defense", function()
  local now = 10000
  local callbacks = {}
  local pstor = {}
  local save_calls = {}
  local squads = {}
  local story_ids = {}
  local wall_blocked = false
  local actor = make_npc({ id = 0, name = "actor", section = "actor", comm = "actor", pos = make_vec(2, 0, 0) })
  local db = { storage = {}, actor = actor }

  local env = make_base_env({
    time_global = function() return now end,
    RegisterScriptCallback = function(k, fn) callbacks[k] = fn end,
    IsStalker = function(o) return o and o._stalker == true end,
    IsMonster = function(o) return o and o._monster == true end,
    character_community = function(o) return o and o._comm or "stalker" end,
    get_object_squad = function(o) return o and squads[o:id()] end,
    get_object_story_id = function(id) return story_ids[id] end,
    alife = function()
      return {
        object = function(_, id) return db.storage[id] and db.storage[id].se_obj end,
      }
    end,
    sim_tables = { ignore = {}, factions = {} },
    xr_conditions = { surge_started = function() return false end, is_npc_explorer = function(_, n) return n:name():find("_explorer", 1, true) ~= nil end },
    xr_gulag = { get_npc_smart = function() return nil end },
    xr_logic = {
      parse_condlist = function(_, _, _, s) return s end,
      pick_section_from_condlist = function(enemy, npc, cond)
        if cond == "dist_ge_12" then
          return enemy:position():distance_to_sqr(npc:position()) >= 144 and "true" or "false"
        end
        return nil
      end,
      subscribe_action_for_events = function() end,
      unsubscribe_action_from_events = function() end,
    },
    gw_squad_combat = {
      under_fire_from = function() return false end,
      actor_ignored = function() return false end,
      enemy_forgotten = function() return false end,
      task_ignores = function() return false end,
      wounded_taken = function() return false end,
      wall_blocks_threat = function() return wall_blocked end,
    },
    xrs_kill_wounded = { hostage_list = {} },
    IsWounded = function() return false end,
    utils = {
      load_var = function(obj, key, def)
        local t = pstor[obj:id()]
        if t and t[key] ~= nil then return t[key] end
        return def
      end,
      save_var = function(obj, key, val)
        local id = obj:id()
        pstor[id] = pstor[id] or {}
        pstor[id][key] = val
        save_calls[#save_calls + 1] = { id = id, key = key, val = val }
      end,
    },
    db = db,
  })
  load_into("gamedata/scripts/xr_combat_ignore.script", env)
  env.on_game_start()

  local trader = make_npc({ id = 101, name = "agr_fabric_trader", section = "sim_default_kontrol_trader", pos = make_vec(0, 0, 0), see = false, relation = function(_, e) return e:id() == 0 and 1 or 2 end })
  local mech = make_npc({ id = 102, name = "agr_fabric_mechanic", section = "sim_default_kontrol_mechanic", pos = make_vec(0, 0, 0), see = false, relation = function(_, e) return e:id() == 0 and 1 or 2 end })
  local leader = make_npc({ id = 103, name = "agr_fabric_leader", section = "sim_default_kontrol_leader", pos = make_vec(0, 0, 0), see = false })
  local comp = make_npc({ id = 104, name = "sim_default_kontrol_medic", section = "sim_default_kontrol_medic", infos = { npcx_is_companion = true } })
  local story_trd = make_npc({ id = 105, name = "esc_2_12_stalker_trader", section = "esc_trader" })
  story_ids[105] = "esc_trader"
  squads[101] = { id = 501, section_name = function() return "kontrol_sim_squad_trader" end }
  squads[102] = { id = 502, section_name = function() return "kontrol_sim_squad_mechanic" end }
  squads[103] = { id = 503, section_name = function() return "kontrol_sim_squad_leader" end }

  assert(env.is_service_npc(trader) == true, "trader must be classified as service NPC")
  assert(env.is_service_npc(mech) == true, "mechanic must be classified as service NPC")
  assert(env.is_service_npc(leader) == false, "faction leader must NOT be service NPC")
  assert(env.is_service_npc(comp) == false, "companion must NOT be service NPC")
  assert(env.is_service_npc(story_trd) == false, "story trader must NOT be service NPC")

  local bandit1 = make_npc({ id = 201, name = "vgr_1", section = "vgr_2", comm = "vgr", pos = make_vec(13, 0, 0) })
  local bandit2 = make_npc({ id = 202, name = "vgr_2", section = "vgr_2", comm = "vgr", pos = make_vec(13, 0, 0) })
  local mutant_close = make_npc({ id = 203, name = "dog_1", section = "dog", comm = "monster", stalker = false, monster = true, pos = make_vec(7, 0, 0) })

  for _, n in ipairs({ trader, mech, leader, bandit1, bandit2, mutant_close }) do
    db.storage[n:id()] = {
      object = n,
      overrides = { combat_ignore = { condlist = "dist_ge_12" } },
      combat_ignore = {},
      se_obj = { group_id = 65535 },
    }
    env.add_to_binder(n, nil, "combat_ignore", "combat_ignore", db.storage[n:id()].combat_ignore, {})
  end

  -- Courtyard / wall-blocked enemies: ignored at 5m unseen, 11m unseen, 11m visible; engaged at <=9m visible!
  mutant_close._pos = make_vec(5, 0, 0); trader._see = false
  assert(env.is_enemy(trader, mutant_close, true) == false, "unseen mutant at 5m behind wall must be ignored")
  mutant_close._pos = make_vec(11, 0, 0); trader._see = true
  assert(env.is_enemy(trader, mutant_close, true) == false, "visible mutant at 11m (>9m) must be ignored")
  mutant_close._pos = make_vec(8, 0, 0); trader._see = true
  assert(env.is_enemy(trader, mutant_close, true) == true, "visible mutant at 8m (<=9m) must trigger self-defense")
  trader._see = false

  -- Hit on trader by hostile NPC at 13m: must NOT disable xr_combat_ignore_enabled in pstor!
  save_calls = {}
  db.storage[101].combat_ignore.action:hit_callback(trader, 0.2, nil, bandit1, 1)
  assert(pstor[101] == nil or pstor[101].xr_combat_ignore_enabled == nil,
    "hostile NPC hit on trader must NOT persist xr_combat_ignore_enabled=false")
  assert(env.is_enemy(trader, bandit1, true) == true,
    "trader must fight back against exact attacker at 13m during self-defense window")
  assert(env.is_enemy(trader, bandit2, true) == false,
    "trader must still ignore a different enemy at 13m")

  -- Wall blocks unseen attacker -> immediately stops targeting through wall
  wall_blocked = true
  assert(env.is_enemy(trader, bandit1, true) == false, "wall-blocked unseen attacker at 13m must be ignored")
  wall_blocked = false
  assert(env.is_enemy(trader, bandit1, true) == true, "unblocked attacker at 13m still defended within window")

  -- After 12s window expires -> returns to ignoring attacker
  now = now + 12001
  assert(env.is_enemy(trader, bandit1, true) == false, "self-defense must expire after 12s")

  -- Attacker death clears self-defense immediately
  db.storage[101].combat_ignore.action:hit_callback(trader, 0.2, nil, bandit1, 1)
  assert(env.has_service_self_defense(101, now) == true, "self-defense active right after hit")
  callbacks.npc_on_death_callback(bandit1, trader)
  assert(env.has_service_self_defense(101, now) == false, "attacker death must clear self-defense immediately")

  -- combat_ignore_keep_when_attacked = true prevents setting service_self_defense on hostile hit
  local orig_overrides = db.storage[101].overrides
  db.storage[101].overrides = { combat_ignore = { condlist = "dist_ge_12" }, combat_ignore_keep_when_attacked = true }
  db.storage[101].combat_ignore.action:hit_callback(trader, 0.2, nil, bandit1, 1)
  assert(env.has_service_self_defense(101, now) == false,
    "combat_ignore_keep_when_attacked=true must prevent service_self_defense on hostile hit")
  assert(env.is_enemy(trader, bandit1, true) == false,
    "service NPC with combat_ignore_keep_when_attacked=true must stay ignoring attacker at 13m")
  db.storage[101].overrides = orig_overrides

  -- Leader keeps old non-service behavior
  db.storage[103].combat_ignore.action:hit_callback(leader, 0.2, nil, bandit1, 1)
  assert(pstor[103] and pstor[103].xr_combat_ignore_enabled == false,
    "non-service leader retains previous hit_callback behavior")

  -- Stale pstor auto-heal on service NPC loaded from old save when not fighting actor
  pstor[102] = { xr_combat_ignore_enabled = false }
  env.reset_generic_scheme(mech, "combat_ignore", "combat_ignore", 1, db.storage[102])
  assert(pstor[102].xr_combat_ignore_enabled == nil,
    "stale pstor xr_combat_ignore_enabled=false on mechanic must auto-heal on reset_generic_scheme")

  -- Actor-hostile self-defense is NOT auto-healed and still triggers combat
  pstor[101] = { xr_combat_ignore_enabled = false }
  db.storage[101].hitted_by = nil
  trader._rel = function(_, e) return e:id() == 0 and 2 or 2 end
  env.reset_generic_scheme(trader, "combat_ignore", "combat_ignore", 1, db.storage[101])
  assert(pstor[101].xr_combat_ignore_enabled == false,
    "actor-enemy service NPC must NOT auto-heal xr_combat_ignore_enabled")
  assert(env.is_enemy(trader, actor, true) == true, "actor-enemy service NPC still fights actor")

  -- Actor hit on friendly service NPC still saves false & stays active
  trader._rel = function(_, e) return e:id() == 0 and 1 or 2 end
  pstor[101] = {}
  db.storage[101].combat_ignore.action:hit_callback(trader, 0.2, nil, actor, 1)
  assert(pstor[101].xr_combat_ignore_enabled == false, "actor hit still disables combat_ignore")
  assert(env.is_enemy(trader, actor, true) == true, "service NPC defends against actor hit")
  -- Auto-heal skips when hitted_by == 0
  env.reset_generic_scheme(trader, "combat_ignore", "combat_ignore", 1, db.storage[101])
  assert(pstor[101].xr_combat_ignore_enabled == false, "hitted_by==0 protects active actor self-defense from heal")
end)

-- ============================================================================
-- 2. gw_squad_combat.script (duty_area, task_ignores, hear callback, service_in_combat)
-- ============================================================================
case("2_gw_squad_combat_service_task_ignores_and_hear_skip", function()
  local now = 50000
  local callbacks = {}
  local squads = {}
  local smarts = {
    [900] = { id = 900, is_smart = true, position = make_vec(0, 0, 0), props = { base = 1 }, owning_faction = "kontrol" },
  }
  local self_def_attacker = nil
  local wall_blocked = false
  local fighting_actor = {}
  local db = { storage = {}, OnlineStalkers = {} }

  local function make_sq(id, sec)
    local members = {}
    local sq = {
      id = id,
      player_id = "kontrol",
      current_action = 1,
      smart_id = 900,
      assigned_target_id = 900,
      online = true,
      position = make_vec(0, 0, 0),
      _members = members,
    }
    function sq:section_name() return sec end
    function sq:name() return sec .. "_" .. id end
    function sq:squad_members()
      local i = 0
      local list = self._members
      return function() i = i + 1; return list[i] end
    end
    return sq
  end

  local env = make_base_env({
    time_global = function() return now end,
    RegisterScriptCallback = function(k, fn) callbacks[k] = fn end,
    IsStalker = function(o) return o and o._stalker == true end,
    IsMonster = function(o) return o and o._monster == true end,
    IsSquad = function(o) return o and o.squad_members ~= nil end,
    IsSmart = function(o) return o and o.is_smart == true end,
    IsWounded = function() return false end,
    character_community = function(o) return o and o._comm or "kontrol" end,
    get_object_squad = function(o) return o and squads[o:id()] end,
    get_object_story_id = function() return nil end,
    alife_object = function(id) return smarts[id] end,
    alife = function() return { object = function(_, id) return smarts[id] end } end,
    xr_combat_ignore = {
      fighting_with_actor_npcs = fighting_actor,
      is_service_npc = function(n)
        local nm = n:name()
        return nm:find("_trader", 1, true) ~= nil or nm:find("_mechanic", 1, true) ~= nil
          or nm:find("_barmen", 1, true) ~= nil or nm:find("_medik", 1, true) ~= nil
          or nm:find("_medic", 1, true) ~= nil or nm:find("_explorer", 1, true) ~= nil
      end,
      is_service_self_defense = function(_, enemy) return self_def_attacker ~= nil and enemy:id() == self_def_attacker end,
      has_service_self_defense = function() return self_def_attacker ~= nil end,
      is_enemy = function() return true end,
    },
    gw_squad_tactics = {
      configure = function() end,
      reset = function() end,
      set_finish_filter = function() end,
      fired_at = function() return false end,
      on_hear = function() error("npc_on_hear_callback must early-return before tactics.on_hear for service squads") end,
      recently_fired = function() return false end,
      evidence_at = function() return 0 end,
    },
    gw_combat_wounds = { configure = function() end, reset = function() end, hit_event = function() return "hit", function() end end, on_hit = function() end },
    db = db,
  })
  -- Stub minimal module dependencies expected by gw_squad_combat
  env.event_bus = { subscribe = function() return 1 end, unsubscribe = function() end }
  env.ini_file = function() return { section_exist = function() return false end, r_float_ex = function(_, _, _, d) return d end, r_bool_ex = function(_, _, _, d) return d end, r_string_ex = function(_, _, _, d) return d end } end
  env.SIMBOARD = { squads = {}, smarts = { [900] = { smrt = smarts[900] } } }
  env.xr_wounded = { is_wounded = function() return false end }
  env.game_relations = { is_factions_friends = function(a, b) return a == b end, is_factions_enemies = function(a, b) return a ~= b end }
  env.utils = { load_var = function(_, _, d) return d end }
  load_into("gamedata/scripts/gw_squad_combat.script", env)
  if type(env.on_game_start) == "function" then env.on_game_start() end
  env.wall_blocks_threat = function() return wall_blocked end

  for idx, suffix in ipairs({ "trader", "mechanic", "barmen", "medik", "medic", "doctor", "explorer" }) do
    local nid = 300 + idx
    local sq = make_sq(700 + idx, "kontrol_sim_squad_" .. suffix)
    local npc = make_npc({ id = nid, name = "agr_fabric_" .. suffix, section = "sim_default_kontrol_" .. suffix, pos = make_vec(0, 0, 0), see = false })
    sq._members = { { id = nid } }
    squads[nid] = sq
    db.storage[nid] = { object = npc }

    local area = env.duty_area(sq, now)
    assert(area and area.kind == "service", "duty_area must return kind='service' for " .. suffix)

    local foe = make_npc({ id = 400, name = "vgr_foe", section = "vgr_2", comm = "vgr", pos = make_vec(6, 0, 0) })
    -- Unseen close enemy behind wall -> ignored
    npc._see = false
    assert(env.task_ignores(npc, foe) == true, suffix .. " must ignore unseen enemy at 6m")
    -- Visible enemy at 12m -> ignored (tightened from 18m!)
    foe._pos = make_vec(12, 0, 0); npc._see = true
    assert(env.task_ignores(npc, foe) == true, suffix .. " must ignore visible enemy at 12m (>9m)")
    -- Visible enemy at 8m -> engaged!
    foe._pos = make_vec(8, 0, 0); npc._see = true
    assert(env.task_ignores(npc, foe) == false, suffix .. " must engage visible enemy at 8m (<=9m)")

    -- Hear callback must early-return before tactics.on_hear & must NOT activate combat_active!
    callbacks.npc_on_hear_callback(npc, 400, "WPN_shoot", 100, 1, make_vec(10, 0, 0))
    assert(env.combat_active(npc, now, sq) == false,
      suffix .. " combat_active must remain false after ambient gunshot")
  end

  -- Extract local FIGHT table via getupvalue on duty_area
  local FIGHT_tbl
  for i = 1, 20 do
    local name, val = debug.getupvalue(env.duty_area, i)
    if not name then break end
    if name == "FIGHT" then FIGHT_tbl = val; break end
  end
  assert(FIGHT_tbl ~= nil, "must extract FIGHT table")
  -- Specific self-defense attacker engages; service_in_combat reports true
  local trd = db.storage[301].object
  local trd_sq = squads[301]
  local foe = make_npc({ id = 400, name = "vgr_foe", section = "vgr_2", comm = "vgr", pos = make_vec(14, 0, 0) })
  trd._see = false
  self_def_attacker = nil
  assert(FIGHT_tbl.service_in_combat(trd_sq, now) == false, "calm trader service_in_combat must be false")
  self_def_attacker = 400
  assert(env.task_ignores(trd, foe) == false, "trader must not ignore specific self-defense attacker")
  assert(FIGHT_tbl.service_in_combat(trd_sq, now) == true, "service_in_combat must be true during self-defense")
  -- Actor who attacked trader is not ignored
  local actor = make_npc({ id = 0, name = "actor", section = "actor", comm = "actor", pos = make_vec(14, 0, 0) })
  fighting_actor[301] = true
  assert(env.task_ignores(trd, actor) == false, "trader must engage actor who attacked him")
end)

case("2b_gw_squad_combat_service_post_anchors_to_xr_gulag_job", function()
  local saved_arg = arg
  local saved_getenv = os.getenv
  arg = { "gamedata/scripts/gw_squad_combat.script", "gamedata/configs/ai_tweaks/gw_squad_combat.ltx" }
  os.getenv = function(k)
    if k == "SIM_SMART_COVER" then return "1" end
    return saved_getenv(k)
  end
  dofile("macos-native/tests/gw_squad_combat/sim_dynamics.lua")
  os.getenv = saved_getenv
  arg = saved_arg

  local F = assert(GW_COMBAT_FIXTURE)
  local roles_tbl
  for i = 1, 20 do
    local name, val = debug.getupvalue(F.M.active_role, i)
    if not name then break end
    if name == "roles" then roles_tbl = val; break end
  end
  assert(roles_tbl ~= nil, "must extract roles table")

  F.reset(); F.Q.reset(); F.routes(nil); F.walls({}); F.native_rays(false)
  local x = 400000
  local hid = F.fresh_id()
  local smart_center = F.vec(x, 0)
  local job_pos = F.vec(x + 25, 0) -- 25m from smart center (>15m)
  F.smarts[hid] = {
    id = hid, is_smart = true, owning_faction = "kontrol", position = smart_center,
    props = { base = 1 }, m_game_vertex_id = 1, name = function() return "agr_fabric" end,
  }
  local sq_trd, trd_men = F.squad("trd_job", x + 25, 0, 1, 1, hid)
  sq_trd.assigned_target_id = hid
  sq_trd.section_name = function() return "kontrol_sim_squad_trader" end
  local trd = trd_men[1]
  trd.pos = F.vec(x + 25, 0)

  local saved_gulag = _G.xr_gulag
  _G.xr_gulag = {
    get_npc_smart = function()
      return {
        npc_info = {
          [trd:id()] = {
            job = {
              alife_task = {
                position = function() return job_pos end,
                level_vertex_id = function() return trd:level_vertex_id() end,
              },
            },
          },
        },
      }
    end,
  }

  local _, near_foes = F.enemies(x + 25, 6, 1)
  trd.enemy = near_foes[1]
  trd.can_see = true
  F.tick(trd_men, 250)
  local r = roles_tbl[trd:id()]
  _G.xr_gulag = saved_gulag

  assert(r and r.service_post and r.service_post.pos:distance_to(job_pos) <= 0.5,
    "service_post must anchor to xr_gulag job position 25m from smart center")
  assert(r.leash_center and r.leash_center:distance_to(job_pos) <= 0.5 and r.leash_sqr == 15 ^ 2,
    "service_post leash_center must anchor to xr_gulag job position (not smart center) with 15m^2")
end)

-- ============================================================================
-- 3. xr_danger.script
-- ============================================================================
case("3_xr_danger_service_suppression_short_inertion_and_job_anchor", function()
  local now = 50000
  local callbacks = {}
  local last_state, sent_lvid
  local job_pos = make_vec(20, 0, 0)
  local smart_center = make_vec(0, 0, 0)
  local db = { storage = {}, used_level_vertex_ids = {}, actor = make_npc({ id = 0, name = "actor", pos = make_vec(200, 0, 0) }) }

  local env = make_base_env({
    time_global = function() return now end,
    RegisterScriptCallback = function(k, fn) callbacks[k] = fn end,
    IsStalker = function(o) return o and o._stalker == true end,
    IsMonster = function(o) return o and o._monster == true end,
    character_community = function(o) return o and o._comm or "kontrol" end,
    get_object_squad = function() return { id = 801, current_action = 1, smart_id = 900, section_name = function() return "kontrol_sim_squad_trader" end } end,
    get_object_story_id = function() return nil end,
    alife = function() return { object = function() return { position = smart_center, props = { base = 1 } } end } end,
    alife_object = function() return { position = smart_center, props = { base = 1 } } end,
    xr_gulag = {
      get_npc_smart = function()
        return {
          npc_info = {
            [101] = { job = { alife_task = { position = function() return job_pos end } } },
          },
        }
      end,
    },
    ini_file = function() return {} end,
    danger_object = {
      grenade = 1, entity_corpse = 2, entity_attacked = 3, attacked = 4,
      bullet_ricochet = 5, enemy_sound = 6, attack_sound = 7, entity_death = 8,
      hit = 9, sound = 10, visual = 11,
    },
    xr_logic = {
      parse_condlist = function(_, _, _, s) return s end,
      pick_section_from_condlist = function(_, _, c) return c end,
    },
    xr_combat_ignore = {
      is_enemy = function(_, e) return e:alive() end,
      npc_in_safe_zone = function() return false end,
      ignore_enemy_by_overrides = function() return false end,
    },
    xr_wounded = { is_heavy_wounded_by_id = function() return false end },
    xr_corpse_detection = { is_under_corpse_detection = function() return false end },
    xr_help_wounded = { is_under_help_wounded = function() return false end },
    xrs_kill_wounded = { is_under_kill_wounded = function() return false end, hostage_list = {} },
    IsWounded = function() return false end,
    state_mgr = {
      get_state = function() return "animpoint" end,
      set_state = function(_, st) last_state = st end,
    },
    utils = {
      vector_copy_by_val = function(v) return make_vec(v.x, v.y, v.z) end,
      level_vertex_position = function(vid) return make_vec(vid, 0, 0) end,
      send_to_nearest_accessible_vertex = function(_, vid) sent_lvid = vid; return vid end,
    },
    db = db,
  })
  -- Match realistic high xr_danger.ltx values!
  env.alun_utils.collect_section = function(_, sec)
    if sec == "danger_inertion" then
      return {
        grenade = "6000", entity_corpse = "120000", entity_attacked = "30000", attacked = "120000",
        bullet_ricochet = "5000", enemy_sound = "45000", attack_sound = "45000", entity_death = "30000",
        hit = "126000", sound = "25000", visual = "45000",
      }
    elseif sec == "danger_object" then
      return {
        grenade = "400", entity_corpse = "2500", entity_attacked = "2500", attacked = "90000",
        bullet_ricochet = "400", enemy_sound = "5625", attack_sound = "5625", entity_death = "1600",
        hit = "22500", sound = "5625", visual = "22500",
      }
    end
    return {}
  end
  load_into("gamedata/scripts/xr_danger.script", env)
  env.on_game_start()

  local trader = make_npc({ id = 101, name = "agr_fabric_trader", section = "sim_default_kontrol_trader", pos = make_vec(20, 0, 0), lvid = 20, see = false })
  local foe = make_npc({ id = 201, name = "vgr_1", section = "vgr_2", comm = "vgr", pos = make_vec(25, 0, 0) })
  foe.death_time = function() return now - 100 end
  db.storage[101] = { object = trader, danger_flag = false, state_mgr = { target_state = "animpoint", set_state = function(_, st) last_state = st end, animation = { set_state = function() end, set_control = function() end }, animstate = { set_state = function() end, set_control = function() end } } }
  db.storage[201] = { object = foe }

  local d_type = env.danger_object.enemy_sound
  local d_pos = make_vec(25, 0, 0)
  local d_time = now - 100
  local bd = {
    type = function() return d_type end,
    position = function() return d_pos end,
    time = function() return d_time end,
    object = function() return foe end,
    dependent_object = function() return foe end,
  }
  trader.best_danger = function() return bd end
  trader.best_danger_snapshot = function() return nil end

  local function fresh_eval()
    local st = {}
    local ev = env.evaluator_danger("ev", st, trader)
    ev.object = trader
    return ev, st
  end

  -- Ambient / indirect dangers MUST be suppressed even at 5m!
  for _, name in ipairs({ "enemy_sound", "attack_sound", "sound", "entity_attacked", "entity_death", "entity_corpse", "bullet_ricochet" }) do
    d_type = env.danger_object[name]
    trader._see = true
    local ev = fresh_eval()
    now = now + 500
    assert(ev:evaluate() == false, "service NPC must suppress " .. name)
  end

  -- Visual: unseen at 5m suppressed, visible at 12m suppressed, visible at 6m allowed with <=4500ms inertion
  d_type = env.danger_object.visual
  foe._pos = make_vec(25, 0, 0); d_pos = foe._pos; trader._see = false
  now = now + 500
  assert(fresh_eval():evaluate() == false, "unseen visual at 5m must be suppressed")
  foe._pos = make_vec(32, 0, 0); d_pos = foe._pos; trader._see = true
  now = now + 500
  assert(fresh_eval():evaluate() == false, "visible visual at 12m (>8m) must be suppressed")
  foe._pos = make_vec(26, 0, 0); d_pos = foe._pos; trader._see = true
  now = now + 500
  d_time = now
  local ev_vis, st_vis = fresh_eval()
  assert(ev_vis:evaluate() == true, "visible hostile at 6m (<=8m) triggers immediate danger")
  assert(st_vis.inertion <= 4500, "service NPC inertion must be clamped <=4500ms, got " .. tostring(st_vis.inertion))

  -- Service NPC visual <= 8m MUST be handled by script_danger (NOT leaked to C++ action_danger_planner!)
  local ev_sc_vis = env.evaluator_check_danger("sc_vis", st_vis, trader)
  ev_sc_vis.object = trader
  assert(ev_sc_vis:evaluate() == true,
    "evaluator_check_danger must return true for service NPC visible danger <=8m")
  last_state, sent_lvid = nil, nil
  local act_vis = env.action_danger("act_vis", st_vis)
  act_vis.object = trader
  act_vis:initialize()
  act_vis:execute()
  assert(last_state == "hide_na" and sent_lvid == 20,
    "service NPC must hold hide_na in place on visual danger <=8m (got state=" .. tostring(last_state) .. ", lvid=" .. tostring(sent_lvid) .. ")")

  -- Moving out of range drops danger immediately (no 45s linger!)
  foe._pos = make_vec(32, 0, 0); d_pos = foe._pos
  now = now + 500
  assert(ev_vis:evaluate() == false, "service NPC danger must drop immediately when threat leaves 8m")

  -- Grenade: 12m suppressed, 6m allowed
  d_type = env.danger_object.grenade
  d_pos = make_vec(32, 0, 0); d_time = now
  now = now + 500
  assert(fresh_eval():evaluate() == false, "grenade at 12m (>8m) must be suppressed for service NPC")
  d_pos = make_vec(26, 0, 0); d_time = now
  now = now + 500
  local ev_grn, st_grn = fresh_eval()
  assert(ev_grn:evaluate() == true, "grenade at 6m (<=8m) must trigger danger for service NPC")
  assert(st_grn.inertion <= 4500, "grenade inertion clamped <=4500ms")

  -- action_danger holds hide_na in place (does NOT flee to vertex 50!)
  local act = env.action_danger("act", st_grn)
  act.object = trader
  act:initialize()
  sent_lvid, last_state = nil, nil
  act:execute()
  assert(last_state == "hide_na" and sent_lvid == 20,
    "service NPC must hold hide_na in place on grenade (got state=" .. tostring(last_state) .. ", lvid=" .. tostring(sent_lvid) .. ")")

  -- npc_on_hear_callback must NOT set script_danger for service NPC
  callbacks.npc_on_hear_callback(trader, 201, "WPN_hit", 25, 1, make_vec(25, 0, 0))
  d_type = env.danger_object.hit; foe._pos = make_vec(35, 0, 0); d_pos = foe._pos; trader._see = false; d_time = now
  now = now + 500
  assert(fresh_eval():evaluate() == false, "ambient hit + hear callback must NOT trigger danger for service NPC")

  -- npc_on_hit_callback with amount > 0 sets short 4500ms script_danger and allows danger_object.hit
  callbacks.npc_on_hit_callback(trader, 0.25, nil, foe, 1)
  now = now + 100
  local ev_hit, st_hit = fresh_eval()
  assert(ev_hit:evaluate() == true, "direct hit on service NPC must trigger danger")
  assert(st_hit.inertion <= 4500, "hit inertion must be <=4500ms, got " .. tostring(st_hit.inertion))
  last_state, sent_lvid = nil, nil
  local act_hit = env.action_danger("act_hit", st_hit)
  act_hit.object = trader
  act_hit:initialize()
  act_hit:execute()
  assert(last_state == "hide_na" and sent_lvid == 20,
    "service NPC must hold hide_na in place on direct hit (no strafing/wandering)")

  -- Verify get_defense_leash anchors service NPC to job_pos (20,0,0) with 4m leash (16 m^2), NOT smart_center (0,0,0)
  local get_leash
  for i = 1, 30 do
    local name, val = debug.getupvalue(env.danger_in_radius, i)
    if not name then break end
  end
  local act_sc
  for i = 1, 30 do
    local name, val = debug.getupvalue(env.action_danger.execute, i)
    if not name then break end
    if name == "script_action_danger_attacked" then act_sc = val; break end
  end
  local clamp_fn
  if act_sc then
    for i = 1, 30 do
      local name, val = debug.getupvalue(act_sc, i)
      if not name then break end
      if name == "clamp_danger_vertex" then clamp_fn = val; break end
    end
  end
  if clamp_fn then
    for i = 1, 30 do
      local name, val = debug.getupvalue(clamp_fn, i)
      if not name then break end
      if name == "get_defense_leash" then get_leash = val; break end
    end
  end
  assert(get_leash ~= nil, "must locate get_defense_leash")
  local anchor, l2 = get_leash(trader)
  assert(anchor and anchor:distance_to(job_pos) < 0.01 and l2 == 16,
    "service NPC leash must anchor to job_pos (20,0,0) with 16 m^2 (4m) radius, not smart_center")
end)

-- ============================================================================
-- 4. xr_meet.script
-- ============================================================================
case("4_xr_meet_service_npc_remains_talkable_during_ambient_combat", function()
  local is_svc = true
  local combat_on = true
  local trader = make_npc({ id = 101, name = "agr_fabric_trader", section = "sim_default_kontrol_trader", best_enemy = nil, talking = false })
  local guard = make_npc({ id = 102, name = "agr_fabric_guard", section = "sim_default_kontrol_2", best_enemy = nil, talking = false })

  local env = make_base_env({
    time_global = function() return 60000 end,
    get_object_story_id = function() return nil end,
    get_object_squad = function() return nil end,
    xr_wounded = { is_wounded = function() return false end },
    xr_combat_ignore = { is_service_npc = function(n) return n == trader and is_svc end },
    gw_squad_combat = {
      combat_active = function() return combat_on end,
      player_order_active = function() return false end,
      assault_march_active = function() return false end,
      transit_march_active = function() return false end,
    },
    db = {
      actor = make_npc({ id = 0, name = "actor", pos = make_vec(1, 0, 0) }),
      storage = { [101] = {}, [102] = {} },
    },
  })
  load_into("gamedata/scripts/xr_meet.script", env)

  local st_t = { meet_set = true, meet_manager = { update = function() end, current_distance = "close" } }
  local ev_t = env.evaluator_contact("ev_t", st_t)
  ev_t.object = trader
  assert(ev_t:evaluate() == true, "service NPC with no best_enemy must remain talkable even if combat_active is true")

  trader._be = make_npc({ id = 201, name = "vgr_1" })
  assert(ev_t:evaluate() == false, "service NPC with active immediate best_enemy yields to self-defense")
  trader._be = nil

  local st_g = { meet_set = true, gtfo = true, meet_manager = { update = function() end, current_distance = "close" } }
  local ev_g = env.evaluator_contact("ev_g", st_g)
  ev_g.object = guard
  assert(ev_g:evaluate() == false, "regular guard still yields to combat_active when not talking")
end)

print("ALL SERVICE NPC BEHAVIOR #104 TESTS PASSED (" .. passed .. " cases)")

-- Unit & integration tests for proximity-driven zombied corpse raising (gw_zombied.script).
-- Usage:
--   /opt/homebrew/bin/luajit macos-native/tests/gw_squad_combat/test_zombied_proximity_raise.lua

local base = "gamedata/scripts/"
local passed = 0

local function pass(name)
  passed = passed + 1
  print("PASS " .. name)
end

local function make_vec(x, y, z)
  local v = { x = x or 0, y = y or 0, z = z or 0 }
  function v:set(a, b, c)
    if type(a) == "table" then
      self.x, self.y, self.z = a.x or 0, a.y or 0, a.z or 0
    else
      self.x, self.y, self.z = a or 0, b or 0, c or 0
    end
    return self
  end
  function v:distance_to_sqr(o)
    local dx, dy, dz = self.x - o.x, self.y - o.y, self.z - o.z
    return dx * dx + dy * dy + dz * dz
  end
  function v:distance_to(o)
    return math.sqrt(self:distance_to_sqr(o))
  end
  return v
end

local function run_in_env(path, env)
  local chunk, err = loadfile(path)
  assert(chunk, "failed to load " .. path .. ": " .. tostring(err))
  setfenv(chunk, env)
  return chunk()
end

local function make_harness(opts)
  opts = opts or {}
  local tg = opts.start_tg or 10000
  local next_id = 9000
  local se_objs = {}
  local online_corpses = {}
  local db_storage = {}
  local online_stalkers = opts.use_online_stalkers and {} or nil
  local squads = {}
  local npc_squad_map = {}
  local added_members = {}
  local released_ids = {}
  local story_ids = {}
  local non_task_companions = {}
  local companion_squads = {}
  local can_release_allow = true
  local has_ids_flag = true
  local wounded_ids = {}
  local ray_fn = opts.ray_pick_cover
  local roll_value = opts.roll_value or 50
  local roll_calls = 0

  local function make_squad(sq_id, members, pos, gvid, extra)
    extra = extra or {}
    local sq = {
      id = sq_id,
      player_id = extra.player_id or "zombied",
      position = pos or make_vec(0, 0, 0),
      m_level_vertex_id = extra.lvid or 100,
      m_game_vertex_id = gvid or 1,
      story_id = extra.story_id,
      scripted_target = extra.scripted_target,
      members = members or {},
      section_name = function() return extra.section or "zombied_sim_squad_novice" end,
      npc_count = function(s) return #s.members end,
      get_script_target = function() return extra.script_target end,
      set_squad_relation = function() end,
      refresh = function() end,
      add_squad_member = function(s, sec, spos, lv, gv)
        next_id = next_id + 1
        local nid = next_id
        s.members[#s.members + 1] = nid
        se_objs[nid] = {
          id = nid,
          alive = function() return true end,
          section_name = function() return sec end,
          position = spos,
          m_level_vertex_id = lv,
          m_game_vertex_id = gv,
          online = true,
        }
        added_members[#added_members + 1] = {
          id = nid,
          sec = sec,
          squad = s.id,
          pos = make_vec(spos.x, spos.y, spos.z),
          at = tg,
        }
        return nid
      end,
    }
    squads[sq_id] = sq
    return sq
  end

  local function make_zombie(zid, pos, sq, extra)
    extra = extra or {}
    local z = {
      _pos = pos or make_vec(0, 0, 0),
      _alive = extra.alive ~= false,
      id = function() return zid end,
      alive = function(s) return s._alive end,
      character_community = function() return extra.comm or "zombied" end,
      position = function(s) return s._pos end,
      relation = function() return 2 end,
      make_object_visible_somewhen = function() end,
      iterate_inventory = function() end,
      set_health_ex = function(s, v) s.health = v end,
      health = 1.0,
      wounded = function() end,
      movement_enabled = function() end,
    }
    db_storage[zid] = { object = z }
    if online_stalkers then
      online_stalkers[#online_stalkers + 1] = zid
    end
    if sq then
      npc_squad_map[zid] = sq
    end
    return z
  end

  local function make_victim(vid, pos, extra)
    extra = extra or {}
    local v = {
      _pos = pos or make_vec(0, 0, 0),
      _spine = extra.spine,
      _alive = false,
      id = function() return vid end,
      alive = function(s) return s._alive end,
      character_community = function() return extra.comm or "stalker" end,
      character_rank = function() return extra.rank or 3500 end,
      has_info = function(_, info) return extra.infos and extra.infos[info] == true or false end,
      position = function(s) return s._pos end,
      bone_position = function(s, bone)
        if bone == "bip01_spine" and s._spine then return s._spine end
        return s._pos
      end,
      level_vertex_id = function() return extra.lvid or 100 end,
      game_vertex_id = function() return extra.gvid or 1 end,
      get_bone_id = function(_, b)
        if b == "bip01_head" then return 15
        elseif b == "eyelid_1" then return 16
        elseif b == "eye_left" then return 17
        elseif b == "eye_right" then return 18
        elseif b == "jaw_1" then return 19 end
        return 99
      end,
    }
    se_objs[vid] = {
      id = vid,
      online = extra.online ~= false,
      alive = function() return false end,
      section_name = function() return extra.section or "sim_default_stalker_1" end,
      position = v._pos,
      m_game_vertex_id = extra.gvid or 1,
      switch_offline = function(s) s.online = false end,
    }
    if extra.online_corpse ~= false then
      online_corpses[vid] = v
    end
    if extra.squad then
      npc_squad_map[vid] = extra.squad
    end
    return v
  end

  local cbs = {}
  local env = setmetatable({
    vector = function() return make_vec(0, 0, 0) end,
    MAX_U32_TYPE_SIZE = 4294967295,
    time_global = function() return tg end,
    IsStalker = function(o) return o ~= nil end,
    IsMonster = function() return false end,
    IsWeapon = function() return false end,
    IsWounded = function(o)
      if not o then return false end
      local id = type(o.id) == "function" and o:id() or o.id
      return id ~= nil and wounded_ids[id] == true
    end,
    RegisterScriptCallback = function(ev, fn) cbs[ev] = fn end,
    game_object = { enemy = 2 },
    db = {
      actor = { position = function() return make_vec(500, 0, 500) end },
      storage = db_storage,
      OnlineStalkers = online_stalkers,
      offline_objects = {},
      spawned_vertex_by_id = {},
      del_stalker_by_id = function() end,
    },
    actor_menu = { dead_body_searching = false },
    release_body_manager = {
      get_release_body_manager = function()
        return {
          release_objects_table = {},
          size = 0,
          can_release = function() return can_release_allow end,
        }
      end,
    },
    safe_release_manager = { objects_to_release = {} },
    alife_release = function(se)
      if se and se.id then
        released_ids[#released_ids + 1] = se.id
        se_objs[se.id] = nil
        online_corpses[se.id] = nil
      end
    end,
    story_objects = {
      get_story_objects_registry = function()
        return { get_story_id = function(_, oid) return story_ids[oid] end }
      end,
    },
    axr_companions = {
      non_task_companions = non_task_companions,
      companion_squads = companion_squads,
    },
    SIMBOARD = {
      squads = squads,
      setup_squad_and_group = function() end,
    },
    sim_offline_control = { calculate_squad_power = function() end },
    xr_sound = { retain_sound = function() end, set_sound_play = function() end },
    sound_object = setmetatable({ s3d = 1 }, { __call = function() return { play_at_pos = function() end } end }),
    particles_object = setmetatable({}, { __call = function() return { play_at_pos = function() end, stop_deffered = function() end } end }),
    game_graph = function()
      return {
        valid_vertex_id = function() return true end,
        vertex = function(_, gv)
          return { level_id = function() return gv >= 100 and 2 or 1 end }
        end,
      }
    end,
    alife = function()
      return {
        has_enough_ids = function() return has_ids_flag end,
        object_count = function() return 1000 end,
        object = function(_, oid) return se_objs[oid] end,
        actor = function() return { position = make_vec(500, 0, 500), m_game_vertex_id = 1 } end,
        switch_distance = function() return 150 end,
        set_switch_online = function() end,
        set_switch_offline = function() end,
      }
    end,
    alife_object = function(oid) return se_objs[oid] end,
    get_object_squad = function(obj)
      if not obj then return nil end
      local oid = type(obj.id) == "function" and obj:id() or obj.id
      return oid and npc_squad_map[oid] or nil
    end,
    surge_manager = { is_started = function() return false end },
    psi_storm_manager = { is_started = function() return false end },
    level = {
      object_by_id = function(oid) return online_corpses[oid] end,
      ray_pick_cover = ray_fn,
    },
    math = setmetatable({
      random = function(a, b)
        if a == 100 and not b then
          roll_calls = roll_calls + 1
          return roll_value
        end
        if a and b then
          return math.floor((a + b) / 2)
        end
        return 0.5
      end,
    }, { __index = math }),
  }, { __index = _G })

  run_in_env(base .. "gw_zombied.script", env)
  env.on_game_start()

  return {
    env = env,
    cbs = cbs,
    make_squad = make_squad,
    make_zombie = make_zombie,
    make_victim = make_victim,
    se_objs = se_objs,
    online_corpses = online_corpses,
    db_storage = db_storage,
    online_stalkers = online_stalkers,
    squads = squads,
    added_members = added_members,
    released_ids = released_ids,
    story_ids = story_ids,
    non_task_companions = non_task_companions,
    companion_squads = companion_squads,
    wounded_ids = wounded_ids,
    set_tg = function(v) tg = v end,
    advance = function(dt)
      tg = tg + dt
      cbs.actor_on_update()
    end,
    get_tg = function() return tg end,
    set_roll = function(v) roll_value = v end,
    get_roll_calls = function() return roll_calls end,
    set_can_release = function(v) can_release_allow = v end,
    set_has_ids = function(v) has_ids_flag = v end,
    set_ray = function(fn) env.level.ray_pick_cover = fn end,
  }
end

-- P1 & P2: Distant rifle kill (45m) does NOT raise while zombies stay far; later proximity arrival (<= 8m)
-- raises into the approaching squad, and marching away afterwards still completes raising (while wiping squad aborts).
do
  local h = make_harness({ roll_value = 75, use_online_stalkers = true })
  assert(h.env.PSI_AURA_RADIUS == 8 and h.env.ONLINE_RAISE_CHANCE == 75
    and h.env.MIN_RAISE_DELAY_MS == 3000 and h.env.MAX_RAISE_DELAY_MS == 7000,
    "P1 constants mismatch")

  local sq1 = h.make_squad(101, { 8001 }, make_vec(0, 0, 0))
  local z1 = h.make_zombie(8001, make_vec(0, 0, 0), sq1)
  local v1 = h.make_victim(5001, make_vec(45, 0, 0)) -- 45m away!

  h.cbs.npc_on_hit_callback(v1, 0.8, nil, z1, 11)
  h.cbs.npc_on_death_callback(v1, z1)
  assert(h.env.get_stats().pending_count == 0, "P1 distant 45m kill must NOT queue immediate raise")
  assert(h.env.get_stats().dormant_count == 1, "P1 distant 45m kill must enter dormant_corpses")
  assert(h.get_roll_calls() == 0, "P1 distant 45m kill must NOT consume raise roll yet")

  -- Zombies hold far away (still 35m..10m away) for 60 seconds -> still zero raises
  z1._pos = make_vec(35, 0, 0) -- 10m away (> 8m)
  for _ = 1, 60 do
    h.advance(1000)
  end
  assert(#h.added_members == 0 and h.env.get_stats().pending_count == 0 and h.env.get_stats().dormant_count == 1,
    "P1 zombie at 10m (>8m) must NOT trigger raise over 60s")

  -- Second squad approaches within 7.5m of corpse -> triggers raise into sq2 (approaching zombie's squad!)
  local sq2 = h.make_squad(102, { 8002 }, make_vec(38, 0, 0))
  local z2 = h.make_zombie(8002, make_vec(37.5, 0, 0), sq2) -- 7.5m away (<= 8m)
  h.advance(500)
  assert(h.env.get_stats().dormant_count == 0 and h.env.get_stats().pending_count == 1,
    "P2 approaching zombied within 7.5m must consume dormant corpse and queue pending raise")
  assert(h.get_roll_calls() == 1, "P2 must roll exactly once at proximity arrival")

  -- Advancing horde keeps marching 15m past the corpse during the 3-7s incubation -> still completes!
  z2._pos = make_vec(60, 0, 0)
  h.advance(2000)
  assert(#h.added_members == 0, "P2 must respect MIN_RAISE_DELAY_MS=3000 before raising")
  h.advance(5500) -- total +7500ms >= 7000ms
  assert(#h.added_members == 1 and h.added_members[1].squad == 102,
    "P2 triggered corpse must raise into approaching zombie's squad 102 even after horde walked further")
  assert(h.released_ids[1] == 5001, "P2 old corpse must be released on raise")

  -- Subcase P2b: Wiping ALL zombied squads (npc_count==0 / removed) before due_at aborts pending raise cleanly
  local sq3 = h.make_squad(103, { 8003 }, make_vec(200, 0, 0))
  local z3 = h.make_zombie(8003, make_vec(200, 0, 0), sq3)
  local v2 = h.make_victim(5002, make_vec(203, 0, 0)) -- 3m close kill
  h.cbs.npc_on_death_callback(v2, z3)
  assert(h.env.get_stats().pending_count == 1, "P2b close kill queued")
  -- Wipe squad 103 (and move other squads > 60m away, which they already are at x=0..38)
  z3._alive = false
  sq3.members = {}
  h.advance(9000)
  assert(#h.added_members == 1, "P2b wiping local zombied squad (npc_count==0) before due_at must abort raise")
  assert(h.env.get_stats().pending_count == 0, "P2b aborted pending raise must be cleared")

  pass("P1/P2 distant kill stays dormant, later proximity arrival raises into approaching squad, wiped squad aborts")
end

-- P3: Failed roll permanently removes corpse (no infinite re-roll on subsequent ticks) — both on arrival and close death
do
  local h = make_harness({ roll_value = 76, use_online_stalkers = true }) -- 76 > 75 -> FAIL
  local sq = h.make_squad(201, { 8101 }, make_vec(0, 0, 0))
  local z1 = h.make_zombie(8101, make_vec(0, 0, 0), sq)

  -- Case A: Distant kill -> later arrival -> fails roll once -> never re-rolls over 20 ticks
  local v1 = h.make_victim(5101, make_vec(40, 0, 0))
  h.cbs.npc_on_death_callback(v1, z1)
  assert(h.env.get_stats().dormant_count == 1 and h.get_roll_calls() == 0, "P3a enters dormant unrolled")

  z1._pos = make_vec(38, 0, 0) -- 2m away
  h.advance(500)
  assert(h.get_roll_calls() == 1 and h.env.get_stats().dormant_count == 0 and h.env.get_stats().pending_count == 0,
    "P3a failed proximity roll must remove corpse from dormant_corpses")

  -- Even if RNG later turns favorable (roll=1), corpse must NOT re-roll!
  h.set_roll(1)
  for _ = 1, 20 do
    h.advance(500)
  end
  assert(h.get_roll_calls() == 1 and h.env.get_stats().pending_count == 0 and #h.added_members == 0,
    "P3a failed corpse must NEVER re-roll on subsequent ticks")

  -- Case B: Close-range kill fails roll -> discarded immediately, does NOT enter dormant_corpses!
  h.set_roll(80)
  local v2 = h.make_victim(5102, make_vec(39, 0, 0)) -- 1m from z1
  h.cbs.npc_on_death_callback(v2, z1)
  assert(h.get_roll_calls() == 2 and h.env.get_stats().dormant_count == 0 and h.env.get_stats().pending_count == 0,
    "P3b failed close-range roll must NOT enter dormant_corpses")

  h.set_roll(1)
  for _ = 1, 10 do
    h.advance(500)
  end
  assert(h.get_roll_calls() == 2 and #h.added_members == 0, "P3b close-range failed roll must never re-roll")

  pass("P3 failed roll (76 > 75) permanently discards corpse on both arrival and close death (zero re-rolls)")
end

-- P4: Approaching zombie from a FULL squad (8/8) does NOT burn the corpse's roll; opening a slot allows raising
do
  local h = make_harness({ roll_value = 50, use_online_stalkers = true })
  local full_sq = h.make_squad(301, { 8201, 8202, 8203, 8204, 8205, 8206, 8207, 8208 }, make_vec(0, 0, 0))
  local z1 = h.make_zombie(8201, make_vec(2, 0, 0), full_sq)
  local v1 = h.make_victim(5201, make_vec(0, 0, 0))

  h.cbs.npc_on_death_callback(v1, z1)
  assert(h.get_roll_calls() == 0 and h.env.get_stats().pending_count == 0 and h.env.get_stats().dormant_count == 1,
    "P4 full squad must NOT burn corpse roll; corpse stays dormant")

  for _ = 1, 5 do
    h.advance(500)
  end
  assert(h.get_roll_calls() == 0 and h.env.get_stats().dormant_count == 1,
    "P4 periodic scan while squad is 8/8 must NOT burn corpse roll")

  -- One zombie in full_sq dies -> squad drops to 7/8 -> next scan triggers roll and raises to 8/8!
  table.remove(full_sq.members)
  h.advance(500)
  assert(h.get_roll_calls() == 1 and h.env.get_stats().dormant_count == 0 and h.env.get_stats().pending_count == 1,
    "P4 opening squad slot (7/8) must let nearby zombie roll and queue corpse")
  h.advance(9000)
  assert(#h.added_members == 1 and #full_sq.members == 8,
    "P4 raised member fills squad back to MAX_ZOMBIED_SQUAD_SIZE=8")

  pass("P4 full squad (8/8) preserves unrolled dormant corpse until a slot opens")
end

-- P5: Exclusions (headshot, story, companion, protected section/squad, can_release==false, zombied victim)
-- NEVER enter dormant_corpses or pending_raises
do
  local h = make_harness({ roll_value = 1, use_online_stalkers = true })
  local sq = h.make_squad(401, { 8301 }, make_vec(0, 0, 0))
  local z1 = h.make_zombie(8301, make_vec(0, 0, 0), sq)

  -- 1) Headshot (distant AND close)
  local v_hs = h.make_victim(5301, make_vec(40, 0, 0))
  h.cbs.npc_on_hit_callback(v_hs, 1.0, nil, z1, 15) -- bip01_head
  h.cbs.npc_on_hit_callback(v_hs, 1.0, nil, z1, "from_death_callback")
  h.cbs.npc_on_death_callback(v_hs, z1)

  -- 2) Story NPC
  h.story_ids[5302] = "esc_wolf"
  local v_story = h.make_victim(5302, make_vec(40, 0, 0))
  h.cbs.npc_on_death_callback(v_story, z1)

  -- 3) Companion (non_task_companions & npcx_is_companion info)
  h.non_task_companions[5303] = true
  local v_comp1 = h.make_victim(5303, make_vec(40, 0, 0))
  h.cbs.npc_on_death_callback(v_comp1, z1)
  local v_comp2 = h.make_victim(5304, make_vec(40, 0, 0), { infos = { npcx_is_companion = true } })
  h.cbs.npc_on_death_callback(v_comp2, z1)

  -- 4) Protected section (trader / mechanic / leader)
  local v_prot_sec = h.make_victim(5305, make_vec(40, 0, 0), { section = "stalker_trader_base" })
  h.cbs.npc_on_death_callback(v_prot_sec, z1)

  -- 5) Protected squad (story_id on victim's squad)
  local prot_sq = h.make_squad(402, { 5306 }, make_vec(40, 0, 0), 1, { player_id = "stalker", story_id = "quest_sq" })
  local v_prot_sq = h.make_victim(5306, make_vec(40, 0, 0), { squad = prot_sq })
  h.cbs.npc_on_death_callback(v_prot_sq, z1)

  -- 6) release_body_manager:can_release() == false
  h.set_can_release(false)
  local v_norel = h.make_victim(5307, make_vec(40, 0, 0))
  h.cbs.npc_on_death_callback(v_norel, z1)
  h.set_can_release(true)

  -- 7) Zombied victim itself
  local v_z = h.make_victim(5308, make_vec(40, 0, 0), { comm = "zombied" })
  h.cbs.npc_on_death_callback(v_z, z1)

  local st = h.env.get_stats()
  assert(st.dormant_count == 0 and st.pending_count == 0,
    string.format("P5 excluded victims must NEVER enter dormant or pending (dormant=%d, pending=%d)",
      st.dormant_count, st.pending_count))

  pass("P5 headshot, story, companion, protected section/squad, can_release=false & zombied never enter dormant_corpses")
end

-- P6: Non-zombied kill (bandit/player/nil) stays dormant while zombies are far, raises when zombies walk over body
do
  local h = make_harness({ roll_value = 30, use_online_stalkers = true })
  local sq = h.make_squad(501, { 8401 }, make_vec(0, 0, 0))
  local z1 = h.make_zombie(8401, make_vec(0, 0, 0), sq)
  local bandit_killer = {
    id = function() return 8499 end,
    alive = function() return true end,
    character_community = function() return "bandit" end,
    position = function() return make_vec(50, 0, 0) end,
  }
  local v1 = h.make_victim(5401, make_vec(50, 0, 0))
  h.cbs.npc_on_death_callback(v1, bandit_killer)
  assert(h.env.get_stats().pending_count == 0 and h.env.get_stats().dormant_count == 1,
    "P6 non-zombied kill far from zombies must stay dormant")

  h.advance(15000)
  assert(#h.added_members == 0 and h.env.get_stats().pending_count == 0,
    "P6 non-zombied kill must NEVER raise while zombies remain >8m away")

  -- Zombie squad pushes onto the battlefield (4m from corpse) -> corpse rises!
  z1._pos = make_vec(46, 0, 0)
  h.advance(500)
  assert(h.env.get_stats().pending_count == 1 and h.env.get_stats().dormant_count == 0,
    "P6 zombie advancing within 8m of non-zombied-killed corpse must trigger raising")
  h.advance(9000)
  assert(#h.added_members == 1 and h.added_members[1].squad == 501, "P6 corpse raised into advancing horde")

  pass("P6 non-zombied kill never raises at distance, raises when living zombies advance onto the body")
end

-- P7: Wall occlusion (including thin wall at 0.8m) & different floor (|dy| > 2.5m) block raising without burning roll
do
  local wall_active = true
  local wall_x = 2.0
  local h = make_harness({
    roll_value = 25,
    use_online_stalkers = true,
    ray_pick_cover = function(from, dir, max_d)
      if not wall_active then return -1 end
      if math.abs(dir.x) > 0.1 then
        local t = (wall_x - from.x) / dir.x
        if t >= 0 and t <= max_d then return t end
      end
      return -1
    end,
  })
  local sq = h.make_squad(601, { 8501 }, make_vec(0, 0, 0))
  local z1 = h.make_zombie(8501, make_vec(0, 3.0, 0), sq) -- dy = 3.0m > 2.5m (upper floor)
  local v1 = h.make_victim(5501, make_vec(4.0, 0, 0))

  -- Upper floor (|dy| = 3.0 > 2.5): blocked even at 4m horizontal
  wall_active = false
  h.cbs.npc_on_death_callback(v1, z1)
  h.advance(500)
  assert(h.env.get_stats().pending_count == 0 and h.env.get_stats().dormant_count == 1 and h.get_roll_calls() == 0,
    "P7 different floor (|dy|=3.0 > 2.5) must block raising without burning roll")

  -- Same floor (dy=0), solid wall at x=2.0 between z1 (x=0) and corpse (x=4.0): blocked!
  wall_active = true
  wall_x = 2.0
  z1._pos = make_vec(0, 0, 0)
  h.advance(500)
  assert(h.env.get_stats().pending_count == 0 and h.env.get_stats().dormant_count == 1 and h.get_roll_calls() == 0,
    "P7 solid wall at 2m must block raising without burning roll")

  -- Thin wall at x=3.6 between z1 (x=3.2) and corpse (x=4.0) (0.8m apart!): blocked!
  wall_x = 3.6
  z1._pos = make_vec(3.2, 0, 0)
  h.advance(500)
  assert(h.env.get_stats().pending_count == 0 and h.env.get_stats().dormant_count == 1 and h.get_roll_calls() == 0,
    "P7 thin wall at 0.8m separation must still block raising")

  -- Zombie walks around wall (line clear, same floor, 4m) -> triggers & raises!
  wall_active = false
  z1._pos = make_vec(0, 0, 0)
  h.advance(500)
  assert(h.env.get_stats().pending_count == 1 and h.env.get_stats().dormant_count == 0 and h.get_roll_calls() == 1,
    "P7 once zombie has clear LOS on same floor, corpse must roll and queue")

  -- Absence of level.ray_pick_cover in minimal mocks degrades safely
  h.set_ray(nil)
  local v2 = h.make_victim(5502, make_vec(3.0, 0, 0))
  h.cbs.npc_on_death_callback(v2, z1)
  assert(h.env.get_stats().pending_count == 2, "P7 nil level.ray_pick_cover must degrade safely")

  pass("P7 cross-floor (|dy|>2.5m) & solid/thin wall occlusion block raising without burning roll; clear path raises")
end

-- P8: Stage-2 rising zombied & Second-Wind wounded zombied do NOT trigger new raises before standing up
do
  local h = make_harness({ roll_value = 20, use_online_stalkers = true })
  local sq = h.make_squad(701, { 8601 }, make_vec(0, 0, 0))
  local z_rising = h.make_zombie(8601, make_vec(1, 0, 0), sq)
  local z_wounded = h.make_zombie(8602, make_vec(2, 0, 0), sq)

  -- Put z_rising into rising_npcs via on_rising_pulse, and mark z_wounded as IsWounded
  h.env.on_rising_pulse(z_rising, h.get_tg(), false)
  assert(h.env.is_rising(z_rising) == true, "P8 z_rising must be in rising_npcs")
  h.wounded_ids[8602] = true

  local v1 = h.make_victim(5601, make_vec(0, 0, 0))
  h.cbs.npc_on_death_callback(v1, z_rising)
  h.advance(500)
  h.advance(500)
  assert(h.env.get_stats().pending_count == 0 and h.env.get_stats().dormant_count == 1 and h.get_roll_calls() == 0,
    "P8 Stage-2 rising & wounded zombied must NOT trigger new raises while lying on ground")

  -- Complete standup on z_rising -> next 500ms scan triggers the adjacent corpse!
  h.env.on_turning_complete(z_rising)
  assert(h.env.is_rising(z_rising) == false, "P8 on_turning_complete clears rising status")
  h.advance(500)
  assert(h.env.get_stats().pending_count == 1 and h.env.get_stats().dormant_count == 0 and h.get_roll_calls() == 1,
    "P8 standing combat-ready zombied after on_turning_complete must trigger adjacent corpse")

  pass("P8 Stage-2 rising & Second-Wind wounded zombied cannot trigger raises until combat-ready")
end

-- P9: Simultaneous multi-corpse arrival wave stagger (+0/+1.5/+3.0/+4.5s) & ragdoll spine position refresh
do
  local h = make_harness({ roll_value = 10, use_online_stalkers = true })
  local sq = h.make_squad(801, { 8701 }, make_vec(0, 0, 0))
  local z1 = h.make_zombie(8701, make_vec(0, 0, 0), sq)

  -- 4 distant corpses at x = 40..42
  for i = 1, 4 do
    local v = h.make_victim(5700 + i, make_vec(40 + i * 0.5, 0, 0))
    h.cbs.npc_on_death_callback(v, z1)
  end
  assert(h.env.get_stats().dormant_count == 4 and h.env.get_stats().pending_count == 0, "P9 4 distant corpses dormant")

  -- Zombie arrives within 8m of all 4 on the same scan tick!
  z1._pos = make_vec(38, 0, 0)
  h.advance(500)
  assert(h.env.get_stats().dormant_count == 0 and h.env.get_stats().pending_count == 4, "P9 all 4 triggered")

  -- Step forward in 500ms increments and record exact raise timestamps (base midpoint delay = 8000ms)
  for _ = 1, 30 do
    h.advance(500)
  end
  assert(#h.added_members == 4, "P9 all 4 corpses must raise into squad (1+4=5 <= 8)")
  table.sort(h.added_members, function(a, b) return a.at < b.at end)
  local spread = h.added_members[4].at - h.added_members[1].at
  assert(spread >= 4000 and spread <= 5500,
    "P9 4 simultaneous corpses must stagger over ~4.5s instead of popping on 1 frame, got spread=" .. tostring(spread))

  -- Ragdoll spine refresh: victim dies at (100,0,0), ragdoll slides 4m to (96,0,0), zombie approaches (89,0,0) (7m from spine, 11m from death pos!)
  local v_slide = h.make_victim(5710, make_vec(100, 0, 0))
  h.cbs.npc_on_death_callback(v_slide, z1)
  assert(h.env.get_stats().dormant_count == 1, "P9b sliding corpse dormant")
  v_slide._spine = make_vec(96, 0, 0)
  z1._pos = make_vec(89, 0, 0) -- 7m from spine (<=8m), 11m from initial death pos (>8m)
  h.advance(500)
  assert(h.env.get_stats().pending_count == 1 and h.env.get_stats().dormant_count == 0,
    "P9b proximity scan must refresh online corpse spine position")

  pass("P9 multi-corpse wave stagger (4.5s spread) & online ragdoll spine position refresh")
end

-- P10: Perf fast-path (OnlineStalkers avoids db.storage full scan), MAX_DORMANT_CORPSES=48 oldest eviction,
-- TTL=210s expiration, vanished/recycled cleanup, reset_state, MAX_RAISED_PER_LEVEL=22 cap
do
  local h = make_harness({ roll_value = 10, use_online_stalkers = true })
  local sq = h.make_squad(901, { 8801 }, make_vec(0, 0, 0))
  local z1 = h.make_zombie(8801, make_vec(0, 0, 0), sq)

  -- Poison a non-stalker db.storage entry (NOT in db.OnlineStalkers): accessing it during dormant scan must fail!
  h.db_storage[99999] = setmetatable({}, {
    __index = function()
      error("P10 scan_dormant_corpses must iterate db.OnlineStalkers, NOT full db.storage!")
    end,
  })

  -- 1) MAX_DORMANT_CORPSES = 48 cap + oldest eviction
  for i = 1, 55 do
    h.set_tg(10000 + i * 100)
    local v = h.make_victim(6000 + i, make_vec(60 + i * 10, 0, 0))
    h.cbs.npc_on_death_callback(v, z1)
  end
  assert(h.env.get_stats().dormant_count == 48,
    "P10 dormant_corpses must cap at MAX_DORMANT_CORPSES=48, got " .. tostring(h.env.get_stats().dormant_count))

  -- Move zombie next to evicted oldest corpse #6001 (x=70; oldest surviving #6008 is at x=140): must NOT trigger!
  z1._pos = make_vec(70, 0, 0)
  h.advance(500)
  assert(h.env.get_stats().pending_count == 0, "P10 oldest evicted corpse (6001) must be gone")

  -- 2) Vanished se_victim (nil) and recycled living se_victim pruned on scan; npc_on_net_destroy removes entry
  h.se_objs[6055] = nil
  h.se_objs[6054].alive = function() return true end
  h.cbs.npc_on_net_destroy({ id = function() return 6053 end })
  h.advance(500)
  assert(h.env.get_stats().dormant_count == 45,
    "P10 vanished (6055), recycled alive (6054), and net_destroy (6053) corpses must be pruned, got "
      .. tostring(h.env.get_stats().dormant_count))

  -- 3) TTL expiration (210s)
  h.advance(215000)
  assert(h.env.get_stats().dormant_count == 0, "P10 all dormant corpses past 210s TTL must expire cleanly")

  -- 4) reset_state clears dormant_corpses
  local v_rst = h.make_victim(6100, make_vec(100, 0, 0))
  h.cbs.npc_on_death_callback(v_rst, z1)
  assert(h.env.get_stats().dormant_count == 1, "P10 dormant added before reset_state")
  h.env.reset_state()
  assert(h.env.get_stats().dormant_count == 0 and h.env.get_stats().raised_on_level == 0,
    "P10 reset_state must clear dormant_corpses and raised_on_level")

  -- 5) MAX_RAISED_PER_LEVEL = 22 cap holds across multiple squads
  local sq_a = h.make_squad(911, { 8811 }, make_vec(0, 0, 0))
  local sq_b = h.make_squad(912, { 8812 }, make_vec(2, 0, 0))
  local sq_c = h.make_squad(913, { 8813 }, make_vec(4, 0, 0))
  local sq_d = h.make_squad(914, { 8814 }, make_vec(6, 0, 0))
  local za = h.make_zombie(8811, make_vec(0, 0, 0), sq_a)
  h.make_zombie(8812, make_vec(2, 0, 0), sq_b)
  h.make_zombie(8813, make_vec(4, 0, 0), sq_c)
  h.make_zombie(8814, make_vec(6, 0, 0), sq_d)
  for i = 1, 26 do
    local vc = h.make_victim(6200 + i, make_vec(1, 0, 0))
    h.cbs.npc_on_death_callback(vc, za)
    h.advance(12000)
  end
  assert(h.env.get_stats().raised_on_level == 22,
    "P10 MAX_RAISED_PER_LEVEL=22 cap must strictly hold, got " .. tostring(h.env.get_stats().raised_on_level))
  assert(h.env.get_stats().dormant_count == 0 and h.env.get_stats().pending_count == 0,
    "P10 once level cap hit, no new corpses enter dormant or pending")

  pass("P10 OnlineStalkers fast-path, 48-corpse eviction, 210s TTL, vanished/reset cleanup, MAX_RAISED_PER_LEVEL=22")
end

-- P11: OpenXRay +2 local-limit compile check on gw_zombied.script & Case 99a net_Spawn invariants
do
  local fh = assert(io.open(base .. "gw_zombied.script", "rb"))
  local src = fh:read("*all")
  fh:close()
  local fn, cerr = loadstring("local function _xr_wrap(_p0, _p1)\n" .. src .. "\nend")
  assert(fn, "P11 gw_zombied.script failed OpenXRay +2 local limit: " .. tostring(cerr))

  local ns_body = assert(src:match("function npc_on_net_spawn.-(\n.-)\nend"))
  assert(not ns_body:find("clear_animations", 1, true), "P11/99a npc_on_net_spawn must NOT call clear_animations")
  assert(not ns_body:find("flush_updates", 1, true), "P11/99a npc_on_net_spawn must NOT call flush_updates")
  assert(ns_body:find("_wake_order = true", 1, true), "P11/99a npc_on_net_spawn must set _wake_order = true")

  pass("P11 OpenXRay +2 local-limit compile check & Case 99a invariants")
end

print(string.format("\nALL PROXIMITY RAISE TESTS PASSED (%d passed)", passed))

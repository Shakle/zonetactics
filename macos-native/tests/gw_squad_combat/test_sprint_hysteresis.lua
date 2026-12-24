-- Regression tests for Issue #3: squad catch-up sprint threshold, hysteresis, dwell & cooldown
-- Usage: luajit macos-native/tests/gw_squad_combat/test_sprint_hysteresis.lua

local passed = 0
local function case(name, fn)
  fn()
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
  function v:normalize()
    local m = math.sqrt(self.x * self.x + self.y * self.y + self.z * self.z)
    if m > 0 then self.x, self.y, self.z = self.x / m, self.y / m, self.z / m end
    return self
  end
  function v:distance_to_sqr(o)
    return (self.x - o.x) ^ 2 + (self.y - o.y) ^ 2 + (self.z - o.z) ^ 2
  end
  function v:distance_to(o)
    return math.sqrt(self:distance_to_sqr(o))
  end
  return v
end

local function setup_harness(opts)
  opts = opts or {}
  local T = opts.start_time or 100000
  local lpos = {}
  local community = opts.community or "csky"
  local alerted = false
  local recent = false
  local evade = nil
  local cur_approach = nil
  local cur_slot = nil
  local yield_vid = nil
  local ladder_vid = nil

  local env = setmetatable({}, { __index = _G })
  env.time_global = function() return T end
  env.class = function(name)
    local c = {}
    c.__index = c
    env[name] = c
    return function(base)
      setmetatable(c, { __index = base })
      return c
    end
  end
  env.property_evaluator = {}
  env.action_base = { initialize = function() end, execute = function() end, finalize = function() end }
  env.printf = function() end
  env.vector = function() return make_vec(0, 0, 0) end
  env.yaw_degree = function() return 0 end
  env.vector_cross = function() return make_vec(0, 1, 0) end
  env.vector_rotate_y = function(v) return make_vec(v.x, v.y, v.z) end
  env.move = { walk = 1, run = 2, stand = 0, standing = 3, crouch = 4, line = 1 }
  env.anim = { free = 1, danger = 2, panic = 3 }
  env.look = { path_dir = 1, direction = 2 }
  env.game_object = { game_path = 1, level_path = 2, alifeMovementTypeMask = 3, alifeMovementTypeRandom = 4 }
  env.object = { idle = 1, aim1 = 2 }
  env.clsid = { smart_terrain = 1, online_offline_group_s = 2 }
  env.MAX_U32_TYPE_SIZE = 4294967295
  env.MAX_COUNT_ID_SIZE = 65535
  env.IsWounded = function() return false end
  env.IsSmart = function(o) return o and o.smart == true end
  env.IsWeapon = function() return false end
  env.IsStalker = function() return true end
  env.character_community = function() return community end
  env.game_relations = { is_factions_friends = function(a, b) return a == b end }
  env.xr_conditions = { surge_started = function() return false end }
  env.alun_utils = { find_random_cover = function() return 100 end }
  env.state_mgr_weapon = { weapon_locked = function() return false end }

  local target = {
    smart = true,
    owning_faction = "renegate",
    id = 900,
    clsid = function() return 1 end,
    position = make_vec(0, 0, 1000),
    get_location = function() return make_vec(0, 0, 1000), 900, 9 end,
    am_i_reached = function() return false end,
  }
  env.simulation_objects = { get_sim_obj_registry = function() return { objects = { [900] = target } } end }

  local function make_npc(id, z, lvid)
    local n = {
      _pos = make_vec(0, 0, z),
      _lvid = lvid or (1000 + math.floor(z)),
      _mv = env.move.run,
      _mental = env.anim.free,
      _body = env.move.standing,
      _path_vid = nil,
    }
    function n:id() return id end
    function n:alive() return true end
    function n:character_community() return community end
    function n:position() return make_vec(self._pos.x, self._pos.y, self._pos.z) end
    function n:direction() return make_vec(0, 0, 1) end
    function n:level_vertex_id() return self._lvid end
    function n:location_on_path() return self._path_vid or self._lvid end
    function n:game_vertex_id() return 9 end
    function n:is_talking() return false end
    function n:is_body_turning() return false end
    function n:is_builded_path_failed() return false end
    function n:accessible() return true end
    function n:set_sight() end
    function n:set_path_type() end
    function n:set_detail_path_type() end
    function n:set_movement_selection_type() end
    function n:set_dest_game_vertex_id() end
    function n:set_dest_level_vertex_id() end
    function n:set_desired_position() end
    function n:set_desired_direction() end
    function n:inactualize_patrol_path() end
    function n:clear_animations() end
    function n:best_weapon() return nil end
    function n:best_enemy() return nil end
    function n:active_item() return nil end
    function n:set_item() end
    function n:set_body_state(x) self._body = x end
    function n:set_movement_type(x) self._mv = x end
    function n:set_mental_state(x) self._mental = x end
    function n:movement_type() return self._mv end
    function n:target_movement_type() return self._mv end
    function n:mental_state() return self._mental end
    function n:body_state() return self._body end
    return n
  end

  local cmd = make_npc(501, 200, 2000)
  local sol = make_npc(502, 196, 1996)
  local squad = {
    id = 500,
    player_id = "csky",
    assigned_target_id = 900,
    commander_id = function() return 501 end,
    get_script_target = function() return nil end,
    squad_members = function()
      local list = { { id = 501 }, { id = 502 } }
      local i = 0
      return function() i = i + 1; return list[i] end
    end,
  }
  local se_objs = {
    [500] = squad,
    [501] = { id = 501, group_id = 500 },
    [502] = { id = 502, group_id = 500 },
    [900] = target,
  }
  env.db = { storage = { [501] = { object = cmd }, [502] = { object = sol } } }
  env.alife = function() return { object = function(_, id) return se_objs[id] end } end
  env.alife_object = function(id) return se_objs[id] end
  env.get_object_squad = function() return squad end
  env.level = {
    object_by_id = function(id) return id == 501 and cmd or (id == 502 and sol or nil) end,
    vertex_in_direction = function(v) return v end,
  }
  env.utils = {
    send_to_nearest_accessible_vertex = function(_, v) return v end,
    level_vertex_position = function(v)
      if lpos[v] then return make_vec(lpos[v].x, lpos[v].y, lpos[v].z) end
      if v >= 1000 and v < 4000 then return make_vec(0, 0, v - 1000) end
      return make_vec(0, 0, 200)
    end,
    vector_cmp = function(a, b) return a.x == b.x and a.y == b.y and a.z == b.z end,
  }
  env.gw_squad_combat = {
    combat_active = function() return alerted end,
    recent_contact = function() return recent end,
    march_evade_info = function() return evade end,
    approach_commander = function() return cur_approach end,
    approach_slot = function() return cur_slot, cur_approach end,
    nav_check_yield = function() return yield_vid end,
    nav_ladder_pass = function() return ladder_vid end,
  }

  setfenv(assert(loadfile("gamedata/scripts/xr_reach_task.script")), env)()
  local st = {}
  local act = setmetatable({ object = sol, st = st }, { __index = env.action_reach_task_location })
  act:initialize()

  return {
    env = env,
    cmd = cmd,
    sol = sol,
    squad = squad,
    st = st,
    act = act,
    lpos = lpos,
    set_time = function(t) T = t end,
    advance = function(dt) T = T + dt end,
    set_alerted = function(v) alerted = v end,
    set_evade = function(v) evade = v end,
    set_approach = function(ap, slot_vid) cur_approach, cur_slot = ap, slot_vid end,
    set_yield = function(v) yield_vid = v end,
    set_ladder = function(v) ladder_vid = v end,
    set_community = function(c) community = c end,
    step = function() act:execute() end,
  }
end

-- 1. Near-leader oscillation (8m <-> 15m) never flickers into anim.panic
case("1_near_leader_oscillation_never_sprints", function()
  local h = setup_harness()
  local dists = { 8, 12, 15, 11, 14, 9, 13, 16, 10, 14 }
  for _, d in ipairs(dists) do
    h.advance(250)
    h.cmd._mv = h.env.move.run
    h.cmd._pos = make_vec(0, 0, 200)
    h.cmd._lvid = 1200
    h.sol._pos = make_vec(0, 0, 200 - d)
    h.sol._lvid = 1200 - d
    h.step()
    assert(h.sol._mental ~= h.env.anim.panic,
      "follower at " .. d .. "m must NOT enter anim.panic")
    assert(not h.st._catchup_sprint and not h.st._sprint_active,
      "sprint latch must stay off at " .. d .. "m")
  end

  -- Brief commander pause (cmd_moving == false) while cmd_dist <= 10m & projected slot gap = 22m (>18m)
  h.cmd._mv = h.env.move.stand
  h.cmd._path_vid = 1222 -- 22m ahead of commander's stopped position
  h.lpos[1222] = make_vec(0, 0, 222)
  h.sol._pos = make_vec(0, 0, 191) -- 9m behind commander (<= 10m sprint_exit)
  h.sol._lvid = 1191
  h.advance(250)
  h.step()
  assert(h.sol._mental ~= h.env.anim.panic,
    "brief commander halt at cmd_dist=9m must NOT trigger sprint from projected 22m gap")

  -- Active march_evade_info with crouching follower at 10-14m must NOT sprint
  h.cmd._mv = h.env.move.run
  h.cmd._path_vid = nil
  h.set_evade({ strong = true, side = 1, until_at = 200000 })
  for _, d in ipairs({ 9, 12, 14, 8 }) do
    h.advance(250)
    h.sol._pos = make_vec(0, 0, 200 - d)
    h.sol._lvid = 1200 - d
    h.step()
    assert(h.sol._mental ~= h.env.anim.panic,
      "evade follower at " .. d .. "m must NOT flicker into anim.panic")
  end
end)

-- 2. approach_slot 15m lateral offset beside commander never triggers panic sprint
case("2_approach_slot_lateral_offset_beside_leader", function()
  local h = setup_harness()
  h.cmd._mv = h.env.move.run
  h.cmd._pos = make_vec(0, 0, 200)
  h.cmd._lvid = 1200
  h.sol._pos = make_vec(0, 0, 195) -- 5m behind commander
  h.sol._lvid = 1195
  h.lpos[3001] = make_vec(15, 0, 200) -- 15m lateral flank slot (~15.8m from follower)
  h.lpos[3002] = make_vec(29, 0, 200) -- extreme flank slot (~29.4m from follower)

  -- Advance phase beside commander
  h.set_approach({ phase = "advance", crouch = false, dir = make_vec(0, 0, 1) }, 3001)
  h.advance(250)
  h.step()
  assert(h.sol._mental == h.env.anim.danger and not h.st._catchup_sprint,
    "advance lateral slot 15m while 5m from commander must jog (anim.danger), not sprint")

  -- Gather en_route even with 29m slot offset while 5m from commander
  h.set_approach({ phase = "gather", en_route = true, crouch = false, dir = make_vec(0, 0, 1) }, 3002)
  h.advance(250)
  h.step()
  assert(h.sol._mental == h.env.anim.danger and not h.st._catchup_sprint,
    "gather en_route beside commander must NOT sprint due to distant slot")

  -- Genuinely separated (32m from both commander and slot) DOES sprint standing
  h.sol._pos = make_vec(0, 0, 168)
  h.sol._lvid = 1168
  h.lpos[3003] = make_vec(0, 0, 200)
  h.set_approach({ phase = "advance", crouch = true, dir = make_vec(0, 0, 1) }, 3003)
  h.advance(250)
  h.step()
  assert(h.sol._mental == h.env.anim.panic and h.sol._body == h.env.move.standing,
    "genuinely 32m separated approach soldier must sprint standing (anim.panic)")
end)

-- 3. Straggler at 22m: hysteresis [12m, 20m] + 2.5s min dwell + 3s cooldown (>45m bypass)
case("3_straggler_hysteresis_dwell_and_cooldown", function()
  local h = setup_harness({ start_time = 100000 })
  h.cmd._mv = h.env.move.run
  h.cmd._pos = make_vec(0, 0, 200)
  h.cmd._lvid = 1200

  -- t=100000: 22m behind (>20m) -> enters sprint
  h.sol._pos = make_vec(0, 0, 178)
  h.sol._lvid = 1178
  h.step()
  assert(h.sol._mental == h.env.anim.panic and h.st._sprint_active == true,
    "22m behind (>20m) must enter anim.panic sprint")

  -- t=101000: closes to 15m (inside [12m, 20m] hysteresis band) -> keeps sprinting
  h.set_time(101000)
  h.sol._pos = make_vec(0, 0, 185)
  h.sol._lvid = 1185
  h.step()
  assert(h.sol._mental == h.env.anim.panic and h.st._sprint_active == true,
    "15m inside [12m, 20m] hysteresis band must hold sprint")

  -- t=102000: closes to 11m (<=12m, >10m LAG.stand) BEFORE 2.5s min dwell -> dwell holds sprint
  h.set_time(102000)
  h.sol._pos = make_vec(0, 0, 189)
  h.sol._lvid = 1189
  h.step()
  assert(h.sol._mental == h.env.anim.panic and h.st._sprint_active == true,
    "min dwell (2500ms) must hold sprint at 11m until t=102500")

  -- t=102500: still 11m, dwell expired -> cleanly exits sprint
  h.set_time(102500)
  h.step()
  assert(h.sol._mental == h.env.anim.free and not h.st._sprint_active,
    "after 2500ms dwell at 11m (<=12m), sprint must exit to anim.free")

  -- t=103500: drifts to 21m (>20m) within 3s cooldown (until 105500) -> blocked by cooldown
  h.set_time(103500)
  h.sol._pos = make_vec(0, 0, 179)
  h.sol._lvid = 1179
  h.step()
  assert(h.sol._mental == h.env.anim.free and not h.st._sprint_active,
    "21m within 3000ms cooldown must NOT re-enter sprint")

  -- t=104000: extreme lag 46m (>45m) -> bypasses cooldown immediately
  h.set_time(104000)
  h.sol._pos = make_vec(0, 0, 154)
  h.sol._lvid = 1154
  h.step()
  assert(h.sol._mental == h.env.anim.panic and h.st._sprint_active == true,
    "extreme lag 46m (>45m) must bypass cooldown and re-enter sprint")

  -- Wait out dwell & exit at 12m, then verify normal re-entry works after 3s cooldown expires
  h.set_time(106500)
  h.sol._pos = make_vec(0, 0, 188)
  h.sol._lvid = 1188
  h.step()
  assert(h.sol._mental == h.env.anim.free and not h.st._sprint_active,
    "exit sprint at 12m after dwell")

  h.set_time(109600) -- > 106500 + 3000
  h.sol._pos = make_vec(0, 0, 170) -- 30m
  h.sol._lvid = 1170
  h.step()
  assert(h.sol._mental == h.env.anim.panic and h.st._sprint_active == true,
    "after 3000ms cooldown expires, 30m must re-enter sprint")
end)

-- 4. Halted-commander early drop at <= 10m (LAG.stand) overrides 2.5s dwell
case("4_early_drop_near_halted_leader_below_stand_dist", function()
  local h = setup_harness({ start_time = 200000 })
  h.cmd._mv = h.env.move.stand
  h.cmd._pos = make_vec(0, 0, 200)
  h.cmd._lvid = 1200

  -- Enter sprint at 32m in approach advance
  h.lpos[3010] = make_vec(0, 0, 200)
  h.set_approach({ phase = "advance", crouch = false, dir = make_vec(0, 0, 1) }, 3010)
  h.sol._pos = make_vec(0, 0, 168)
  h.sol._lvid = 1168
  h.step()
  assert(h.sol._mental == h.env.anim.panic and h.st._sprint_active == true,
    "32m enters sprint")

  -- Reaches 9.5m (<= LAG.stand=10m) at t+1000ms (before 2500ms dwell) -> drops sprint immediately
  h.set_time(201000)
  h.sol._pos = make_vec(0, 0, 190.5)
  h.sol._lvid = 1191
  h.step()
  assert(h.sol._mental == h.env.anim.danger and not h.st._sprint_active,
    "reaching <=10m of halted commander must drop sprint immediately even before 2.5s dwell")
end)

-- 5. Teardown cleanup & zombied lockout
case("5_latch_teardown_and_zombied_lockout", function()
  local h = setup_harness({ start_time = 300000 })
  h.sol._pos = make_vec(0, 0, 140) -- 60m behind
  h.sol._lvid = 1140
  h.step()
  assert(h.st._sprint_active == true, "60m sets _sprint_active")

  -- Ladder pass / yield clears sprint latch via apply_wait_or_yield_vid
  h.set_ladder(1141)
  h.advance(100)
  h.step()
  assert(not h.st._sprint_active and not h.st._sprint_until, "ladder yield clears sprint latch")
  h.set_ladder(nil)

  -- Re-enter, then finalize clears latch
  h.advance(100)
  h.step()
  assert(h.st._sprint_active == true)
  h.act:finalize()
  assert(not h.st._sprint_active and not h.st._sprint_until and not h.st._sprint_cd_until,
    "finalize clears all sprint latch fields")

  -- Alerted without assigned_target_id clears latch
  h.step()
  assert(h.st._sprint_active == true)
  h.squad.assigned_target_id = nil
  h.set_alerted(true)
  h.advance(100)
  h.step()
  assert(not h.st._sprint_active and not h.st._sprint_until,
    "alerted no-target clears sprint latch")
  h.set_alerted(false)

  -- fake_target clears latch
  h.st._sprint_active = true
  h.advance(100)
  h.step()
  assert(not h.st._sprint_active, "fake_target clears sprint latch")

  -- Zombied at 60m never enters anim.panic
  h.squad.assigned_target_id = 900
  h.set_community("zombied")
  h.advance(100)
  h.step()
  assert(h.sol._mental ~= h.env.anim.panic and not h.st._sprint_active,
    "zombied must never enter anim.panic sprint")
end)

-- 6. CRLF & OpenXRay +2 local-limit verification on xr_reach_task.script
case("6_crlf_and_openxray_local_limit", function()
  local fh = assert(io.open("gamedata/scripts/xr_reach_task.script", "rb"))
  local src = fh:read("*a")
  fh:close()

  local crlf, lf_only = 0, 0
  for line in src:gmatch("([^\n]*)\n") do
    if line:sub(-1) == "\r" then crlf = crlf + 1 else lf_only = lf_only + 1 end
  end
  assert(crlf > 0 and lf_only == 0, "xr_reach_task.script must preserve CRLF (lf_only=" .. lf_only .. ")")

  local lo, hi = 0, 200
  while lo < hi do
    local mid = math.floor((lo + hi + 1) / 2)
    local pad = {}
    for i = 1, mid do pad[i] = "local _p" .. i end
    if loadstring("local function _xr_wrap(_p0, _p1)\n" .. table.concat(pad, "; ") .. "\n" .. src .. "\nend") then
      lo = mid
    else
      hi = mid - 1
    end
  end
  local used = 200 - lo
  assert(used <= 198, "xr_reach_task.script top-level locals too high: " .. used .. "/198")
  print(string.format("  xr_reach_task.script: crlf=%d, lf_only=%d, OX+2 locals=%d/198", crlf, lf_only, used))
end)

print("ALL SPRINT HYSTERESIS CHECKS PASSED (" .. passed .. " cases)")

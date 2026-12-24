-- Exercise the real QA observer with engine APIs stubbed. Run from native-qa.
local function upvalue(fn, wanted, replacement)
  for i = 1, math.huge do
    local name, value = debug.getupvalue(fn, i)
    assert(name, 'missing upvalue ' .. wanted)
    if name == wanted then
      if replacement then debug.setupvalue(fn, i, replacement) end
      return value
    end
  end
end

local function fixture(owner)
  local function point(x, z) return {x = x, y = 0, z = z or 0} end
  local actor = {position = point(0, 90)}
  local smart = {kind = 'smart', id = 1, position = point(0), arrive_dist = 26,
    owning_faction = owner or 'none', npc_info = {}}
  local squad = {kind = 'squad', id = 2, position = point(100), m_game_vertex_id = 10}
  local npc = {kind = 'npc', id = 3, position = point(100), alive = function() return true end}
  function squad:get_squad_community() return 'csky' end
  function squad:squad_members()
    local used = false
    return function()
      if used then return end
      used = true
      return {id = npc.id}
    end
  end

  local objects = {[1] = smart, [2] = squad, [3] = npc}
  local board, level_squads, meta = {squads = {}}, {[2] = true}, {}
  local events, result = {}, {dispatches = 0, resets = 0}
  local env = setmetatable({
    SIMBOARD = {smarts = {[1] = board}},
    sim_offline_control = {squads_by_level = {[10] = level_squads}},
    sim_garrison_pack = {get_meta_entries = function(id) assert(id == 1); return meta end},
    sim_smart_capture = {capture_dist = 1500},
    sim_smart = {reset_owner = function(target)
      assert(target == smart and result.dispatches == 0)
      result.resets = result.resets + 1
      smart.owning_faction = 'none'
    end},
    db = {storage = {[npc.id] = {object = npc}}},
    alife_object = function(id) return objects[id] end,
    IsSmart = function(obj) return obj and obj.kind == 'smart' end,
    IsSquad = function(obj) return obj and obj.kind == 'squad' end,
    IsStalker = function(obj) return obj and obj.kind == 'npc' end,
    game_graph = function()
      return {valid_vertex_id = function(_, id) return id == 10 end,
        vertex = function() return {level_id = function() return 10 end} end}
    end,
    pda_pda_flagger = {setTargetForSquad = function(id, action)
      assert(id == smart.id and action == 'capture')
      result.dispatches = result.dispatches + 1
      squad.assigned_target_id, squad.gw_order_target = id, id
      board.squads[squad.id] = squad
    end},
  }, {__index = _G})
  local chunk = assert(loadfile('lua/zz_native_battle_qa.script'))
  setfenv(chunk, env)
  chunk()
  local initialize = upvalue(env.on_game_start, 'initialize')
  local on_tick = upvalue(initialize, 'on_tick')
  local native_tick = upvalue(on_tick, 'tick')
  local pda_ops = upvalue(native_tick, 'pda_ops')
  local capture_tick = pda_ops.capture_tick
  local observe = upvalue(capture_tick, 'observe_pda_capture')
  local record = upvalue(capture_tick, 'record_order_check')
  local state = {smart_a = 1, sq1 = {id = 2}, capture_step = 0, capture_next_sample = 0, total = 0, passed = 0, checks = {}}
  upvalue(record, 'orders_state', state)
  upvalue(observe, 'setup_plan', {level_id = 10, friendly_faction = 'csky'})
  upvalue(capture_tick, 'finalize', function(verdict, reason) result.verdict, result.reason = verdict, reason end)
  upvalue(capture_tick, 'emit', function(event, data)
    local entry = {event = event}
    for key, value in pairs(data) do entry[key] = value end
    events[#events + 1] = entry
  end)
  return {
    actor = actor, smart = smart, squad = squad, npc = npc, board = board, objects = objects,
    level_squads = level_squads, meta = meta, state = state, events = events, result = result,
    step = function(t, x, owner_now)
      if x then squad.position, npc.position = point(x), point(x) end
      if owner_now then smart.owning_faction = owner_now end
      capture_tick(actor, state, t)
    end,
  }
end

local success = fixture('csky')
success.step(0)
assert(success.result.resets == 1 and success.events[1].capture_phase == 'setup_reset_owner')
assert(success.events[1].owner_before_reset == 'csky' and success.events[1].owning_faction == 'none')
success.step(1000)
assert(success.result.dispatches == 0)
success.step(1600)
success.step(2000, 80)
success.step(4000, 35)
success.step(4500, 25, 'csky')
success.step(7100, 25)
assert(success.result.dispatches == 1 and success.state.capture_step == 6 and not success.result.verdict)
local names = {}
for _, check in ipairs(success.state.checks) do
  assert(check.passed)
  names[#names + 1] = check.name
end
assert(success.state.total == 6 and success.state.passed == 6)
assert(table.concat(names, ',') == 'pda_capture_neutral_start,pda_capture_order_accepted,pda_capture_approach,' ..
  'pda_capture_arrived,pda_capture_owner_changed,pda_capture_owner_held')
local captured
for _, event in ipairs(success.events) do
  if event.event == 'order' then
    assert(event.pda_action == 'capture' and event.squad_id == 2 and event.target_id == 1 and event.accepted)
  elseif event.capture_phase == 'owner_changed' then
    captured = event
  end
end
assert(captured and captured.owning_faction == 'csky' and captured.witness_npc_id == 3)
assert(captured.witness_start_distance_m == 100 and captured.witness_approach_distance_m == 80)
assert(captured.witness_distance_m == 25 and captured.witness_distance_m < captured.capture_radius_m)

local function inconclusive(reason, configure)
  local test = fixture()
  configure(test)
  test.step(0)
  assert(test.result.verdict == 'INCONCLUSIVE' and test.result.reason == reason, tostring(test.result.reason))
  assert(test.result.dispatches == 0 and test.result.resets == 0)
end

inconclusive('capture_packed_garrison_present', function(f) f.meta[1] = {faction = 'csky'} end)
inconclusive('capture_actor_or_other_capture_active', function(f) f.actor.position.z = 30 end)
inconclusive('capture_actor_or_other_capture_active', function(f) f.smart.manual_capture = 4000 end)
inconclusive('capture_point_has_assigned_squad', function(f) f.board.squads[f.squad.id] = f.squad end)
inconclusive('capture_point_has_nearby_squad', function(f)
  f.objects[4] = {kind = 'squad', m_game_vertex_id = 10, position = {x = 12, y = 0, z = 0}}
  f.level_squads[4] = true
end)
inconclusive('capture_point_has_resident_npc', function(f) f.smart.npc_info[f.npc.id] = {} end)
inconclusive('capture_squad_starts_inside_or_already_targets_point', function(f) f.npc.position.x = 35 end)

local early = fixture()
early.step(0)
early.step(1600, nil, 'csky')
assert(early.result.verdict == 'INCONCLUSIVE' and early.result.reason == 'capture_owner_changed_before_order')
assert(early.result.dispatches == 0 and early.result.resets == 0)

local jumped = fixture()
jumped.step(0)
jumped.step(1600)
jumped.step(1800, 25, 'csky')
assert(jumped.result.verdict == 'EXERCISED' and jumped.result.reason == 'capture_owner_changed_before_observed_arrival')
assert(jumped.state.checks[3].name == 'pda_capture_owner_changed' and not jumped.state.checks[3].passed)

local distant = fixture()
distant.step(0)
distant.step(1600)
distant.step(2000, 80)
distant.step(2500, 60, 'csky')
assert(distant.result.reason == 'capture_owner_changed_before_observed_arrival')

local interference = fixture()
interference.step(0)
interference.step(1600)
interference.step(2000, 80)
interference.actor.position.z = 25
interference.step(2500, 25, 'csky')
assert(interference.result.verdict == 'INCONCLUSIVE' and interference.result.reason == 'capture_actor_or_other_capture_active')

local lost = fixture()
lost.step(0)
lost.step(1600)
lost.step(2000, 80)
lost.step(2500, 25, 'csky')
lost.step(3000, 25, 'none')
assert(lost.result.verdict == 'EXERCISED' and lost.result.reason == 'capture_owner_lost_after_capture')
assert(lost.state.checks[6].name == 'pda_capture_owner_held' and not lost.state.checks[6].passed)
print('PASS: neutral setup, PDA dispatch, natural approach, arrival, ownership, and interference guards')

-- Regression tests for post_combat_idle.script (Bug #1: peaceful ladder/order branches disarm timer to 0, not nil).
local scripts_dir = arg[1] or "/Volumes/WD 512GB/gw-alt-ai-addon/gamedata/scripts"

local function read_file(path)
  local f = assert(io.open(path, "rb"))
  local s = f:read("*a"):gsub("\r\n", "\n")
  f:close()
  return s
end

local function make_anim(marker)
  local calls = {}
  local anim = {
    states = { anim_marker = marker },
    _calls = calls,
  }
  function anim:set_state(state, force)
    calls[#calls + 1] = { state = state, force = force }
  end
  return anim
end

local function make_env(opts)
  opts = opts or {}
  local state = {
    now = opts.now or 10000,
    alive = true,
    wounded = false,
    best_enemy = nil,
    danger = false,
    on_ladder = nil,
    player_order = false,
    transit_march = false,
    assault_march = false,
    combat_active = false,
    surge = false,
    is_companion = false,
    active_scheme = "walker",
    overrides = nil,
    cache_ttl_ms = opts.cache_ttl_ms or 120,
  }

  local npc = {
    id = function() return 7001 end,
    alive = function() return state.alive end,
    best_enemy = function() return state.best_enemy end,
    has_info = function(_, info) return info == "npcx_is_companion" and state.is_companion end,
  }

  local env
  env = {
    math = math,
    table = table,
    string = string,
    pairs = pairs,
    ipairs = ipairs,
    type = type,
    tostring = tostring,
    tonumber = tonumber,
    assert = assert,
    error = error,
    pcall = pcall,
    rawequal = rawequal,
    time_global = function() return state.now end,
    get_console = function()
      return {
        get_integer = function(_, name)
          if name == "npc_perf_evaluator_combat_enemy_cache_ttl_ms" then
            return state.cache_ttl_ms
          end
          return 0
        end,
      }
    end,
    IsWounded = function() return state.wounded end,
    xr_danger = { has_danger = function() return state.danger end },
    xr_conditions = { surge_started = function() return state.surge end },
    db = {
      storage = {
        [7001] = {
          active_scheme = state.active_scheme,
          overrides = state.overrides,
        },
      },
    },
    gw_squad_combat = {
      on_ladder_now = function() return state.on_ladder end,
      player_order_active = function() return state.player_order end,
      transit_march_active = function() return state.transit_march end,
      assault_march_active = function() return state.assault_march end,
      combat_active = function() return state.combat_active end,
    },
    property_evaluator = {},
    action_base = { initialize = function() end, execute = function() end, finalize = function() end },
    super = function() end,
    class = function(name)
      return function(base)
        local cls = {}
        cls.__index = cls
        cls.__name = name
        cls.__base = base
        setmetatable(cls, {
          __index = base,
          __call = function(c, ...)
            local obj = setmetatable({}, c)
            if obj.__init then obj:__init(...) end
            return obj
          end,
        })
        env[name] = cls
        return cls
      end
    end,
  }
  env._G = env

  local path = scripts_dir:gsub("/+$", "") .. "/post_combat_idle.script"
  local chunk = assert(loadstring(read_file(path), "@post_combat_idle.script"))
  setfenv(chunk, env)
  chunk()

  local st = {}
  local ev = env.evaluator_combat_enemy(st, "evaluator_combat_enemy")
  ev.object = npc

  local function set_scheme(scheme, overrides)
    env.db.storage[7001].active_scheme = scheme
    env.db.storage[7001].overrides = overrides
  end

  return {
    env = env,
    state = state,
    npc = npc,
    st = st,
    ev = ev,
    set_scheme = set_scheme,
  }
end

local passed = 0
local function test(name, fn)
  fn()
  passed = passed + 1
  print("PASS " .. name)
end

test("peaceful_npc_crossing_ladder_never_starts_post_combat_wait", function()
  local ctx = make_env()
  assert(ctx.st.timer == 0, "evaluator must initialize st.timer = 0")

  -- Repeated entry/exit across ladder_zone segments must never arm timer = nil or trigger wait.
  for cycle = 1, 5 do
    ctx.state.on_ladder = "ladder_zone_" .. tostring(658336 + cycle)
    assert(ctx.ev:evaluate() == false, "on_ladder must return false")
    assert(ctx.st.timer == 0, "on_ladder must disarm timer to 0, not nil")
    assert(ctx.st.eval_cache == nil, "on_ladder must clear eval_cache")

    ctx.state.now = ctx.state.now + 10
    ctx.state.on_ladder = nil
    assert(ctx.ev:evaluate() == false, "stepping off ladder peacefully must stay false")
    assert(ctx.st.timer == 0, "stepping off ladder peacefully must keep timer == 0")

    -- Even after cache TTL expires, timer stays disarmed.
    ctx.state.now = ctx.state.now + 500
    assert(ctx.ev:evaluate() == false, "peaceful NPC after ladder TTL must stay false")
    assert(ctx.st.timer == 0, "peaceful NPC after ladder TTL must keep timer == 0")
  end
end)

test("mid_post_combat_wait_ladder_aborts_clears_anim_and_does_not_ping_pong", function()
  local ctx = make_env()

  -- Real combat ends -> starts 20-25s post_combat_wait.
  ctx.state.best_enemy = { id = function() return 9001 end }
  assert(ctx.ev:evaluate() == true and ctx.st.timer == nil, "real combat arms timer = nil")
  ctx.state.best_enemy = nil
  assert(ctx.ev:evaluate() == true, "combat end starts post_combat_wait")
  assert(type(ctx.st.timer) == "number" and ctx.st.timer >= ctx.state.now + 20000 and ctx.st.timer <= ctx.state.now + 25000,
    "post_combat_wait timer must be in [20s, 25s]")

  -- Simulate active animation started by action_post_combat_wait.
  local anim = make_anim("idle")
  ctx.st.animation = anim

  -- Step onto ladder mid-wait (within cache TTL).
  ctx.state.now = ctx.state.now + 15
  ctx.state.on_ladder = "jup_bunker_ladder_658341"
  assert(ctx.ev:evaluate() == false, "stepping onto ladder must abort post_combat_wait immediately")
  assert(ctx.st.timer == 0, "stepping onto ladder must disarm timer to 0")
  assert(ctx.st.animation == nil, "stepping onto ladder must clear st.animation")
  assert(ctx.st.eval_cache == nil, "stepping onto ladder must clear eval_cache")
  assert(#anim._calls == 1 and anim._calls[1].state == nil and anim._calls[1].force == true,
    "animation:set_state(nil, true) must be called once when aborted on ladder")

  -- Step off ladder immediately (still within original TTL) and again later -> no ping-pong!
  ctx.state.now = ctx.state.now + 15
  ctx.state.on_ladder = nil
  assert(ctx.ev:evaluate() == false, "stepping off ladder must not restart post_combat_wait")
  assert(ctx.st.timer == 0, "timer must remain 0 after stepping off ladder")

  ctx.state.now = ctx.state.now + 500
  assert(ctx.ev:evaluate() == false, "post_combat_wait must stay cancelled after TTL")
  assert(ctx.st.timer == 0, "timer must remain 0 after TTL")
end)

for _, flag_name in ipairs({ "player_order", "transit_march", "assault_march" }) do
  test("peaceful_order_" .. flag_name .. "_never_starts_or_restarts_post_combat_wait", function()
    local ctx = make_env()

    -- Peaceful NPC starts under order flag -> transitions false -> must never arm wait.
    ctx.state[flag_name] = true
    assert(ctx.ev:evaluate() == false, flag_name .. " must return false")
    assert(ctx.st.timer == 0, flag_name .. " must keep timer == 0")

    -- Simulate crossing boundary back and forth (e.g. 35m smart radius).
    for _ = 1, 3 do
      ctx.state.now = ctx.state.now + 10
      ctx.state[flag_name] = false
      assert(ctx.ev:evaluate() == false, flag_name .. " ending peacefully must not start wait")
      assert(ctx.st.timer == 0, flag_name .. " ending peacefully must keep timer == 0")

      ctx.state.now = ctx.state.now + 500
      assert(ctx.ev:evaluate() == false, flag_name .. " idle after TTL must stay false")
      assert(ctx.st.timer == 0, flag_name .. " idle after TTL must keep timer == 0")

      ctx.state[flag_name] = true
      assert(ctx.ev:evaluate() == false and ctx.st.timer == 0, flag_name .. " re-engaging keeps timer == 0")
    end

    -- Now start a real post_combat_wait and interrupt it with order flag.
    ctx.state[flag_name] = false
    ctx.state.best_enemy = { id = function() return 9002 end }
    assert(ctx.ev:evaluate() == true and ctx.st.timer == nil, "combat arms timer = nil")
    ctx.state.best_enemy = nil
    assert(ctx.ev:evaluate() == true and ctx.st.timer > ctx.state.now, "real post_combat_wait starts")

    local anim = make_anim("caution")
    ctx.st.animation = anim

    ctx.state.now = ctx.state.now + 20
    ctx.state[flag_name] = true
    assert(ctx.ev:evaluate() == false, flag_name .. " must interrupt active post_combat_wait immediately")
    assert(ctx.st.timer == 0, flag_name .. " must disarm timer to 0 on interrupt")
    assert(ctx.st.animation == nil, flag_name .. " must clear st.animation on interrupt")
    assert(#anim._calls == 1 and anim._calls[1].state == nil and anim._calls[1].force == true,
      flag_name .. " must call animation:set_state(nil, true)")

    -- Once order ends, interrupted wait stays cancelled (no fake restart).
    ctx.state.now = ctx.state.now + 20
    ctx.state[flag_name] = false
    assert(ctx.ev:evaluate() == false, "interrupted wait must stay cancelled when " .. flag_name .. " ends")
    assert(ctx.st.timer == 0, "timer must remain 0 after " .. flag_name .. " ends")

    ctx.state.now = ctx.state.now + 500
    assert(ctx.ev:evaluate() == false and ctx.st.timer == 0, "timer must stay 0 after TTL")
  end)
end

test("real_combat_arms_wait_and_finishes_cleanly", function()
  local ctx = make_env()

  ctx.state.best_enemy = { id = function() return 9003 end }
  assert(ctx.ev:evaluate() == true, "best_enemy ~= nil must return true")
  assert(ctx.st.timer == nil, "best_enemy ~= nil must arm timer = nil")

  ctx.state.best_enemy = nil
  local t0 = ctx.state.now
  assert(ctx.ev:evaluate() == true, "ending real combat must start post_combat_wait")
  assert(type(ctx.st.timer) == "number", "timer must become numeric deadline")
  assert(ctx.st.timer >= t0 + 20000 and ctx.st.timer <= t0 + 25000,
    "default post_combat_wait must be 20-25s")

  local deadline = ctx.st.timer
  ctx.state.now = deadline - 1
  assert(ctx.ev:evaluate() == true, "wait must remain active before deadline")

  -- With animation still present and anim_marker non-nil, wait holds until marker clears.
  local anim = make_anim("post_marker")
  ctx.st.animation = anim
  ctx.state.now = deadline + 150
  assert(ctx.ev:evaluate() == true, "wait holds while anim_marker is non-nil after deadline")
  assert(#anim._calls == 1 and anim._calls[1].state == nil and anim._calls[1].force == nil,
    "expired timer calls animation:set_state(nil)")

  -- Once anim_marker clears, evaluator finishes cleanly and stays disarmed (> 0).
  anim.states.anim_marker = nil
  ctx.state.now = deadline + 350
  assert(ctx.ev:evaluate() == false, "wait must finish when anim_marker clears")
  assert(ctx.st.timer == deadline and ctx.st.timer > 0, "finished timer stays > 0 (disarmed)")

  -- Without animation, expired timer returns false cleanly.
  ctx.st.animation = nil
  ctx.state.now = deadline + 650
  assert(ctx.ev:evaluate() == false and ctx.st.timer == deadline, "stays finished without animation")
end)

test("squad_combat_active_still_arms_and_starts_wait", function()
  local ctx = make_env()

  ctx.state.combat_active = true
  assert(ctx.ev:evaluate() == false, "combat_active without best_enemy returns false")
  assert(ctx.st.timer == nil, "combat_active holds timer armed (nil)")

  ctx.state.now = ctx.state.now + 200
  ctx.state.combat_active = false
  local t0 = ctx.state.now
  assert(ctx.ev:evaluate() == true, "ending squad combat_active starts post_combat_wait")
  assert(type(ctx.st.timer) == "number" and ctx.st.timer >= t0 + 20000 and ctx.st.timer <= t0 + 25000,
    "squad combat_active end starts 20-25s wait")
end)

test("ladder_or_order_clears_armed_timer_from_prior_combat", function()
  -- If combat armed timer=nil and NPC steps onto a ladder or enters order_active before wait starts,
  -- timer must be disarmed to 0 so leaving the ladder/order doesn't trigger a stale wait.
  for _, trigger in ipairs({ "ladder", "order" }) do
    local ctx = make_env()
    ctx.state.combat_active = true
    assert(ctx.ev:evaluate() == false and ctx.st.timer == nil, "combat_active armed timer = nil")

    ctx.state.combat_active = false
    if trigger == "ladder" then
      ctx.state.on_ladder = "ladder_1"
    else
      ctx.state.transit_march = true
    end
    assert(ctx.ev:evaluate() == false and ctx.st.timer == 0, trigger .. " must disarm armed timer to 0")

    ctx.state.now = ctx.state.now + 20
    ctx.state.on_ladder = nil
    ctx.state.transit_march = false
    assert(ctx.ev:evaluate() == false and ctx.st.timer == 0,
      "leaving " .. trigger .. " must not fire stale post_combat_wait")
  end
end)

test("eval_cache_invalidation_and_edge_cases", function()
  local ctx = make_env({ cache_ttl_ms = 500 })

  -- 1. Ladder check runs BEFORE eval_cache, so stepping onto ladder within TTL bypasses cache.
  ctx.state.best_enemy = { id = function() return 9004 end }
  assert(ctx.ev:evaluate() == true and ctx.st.timer == nil)
  ctx.state.best_enemy = nil
  assert(ctx.ev:evaluate() == true and ctx.st.timer > ctx.state.now)
  assert(ctx.st.eval_cache ~= nil and ctx.st.eval_cache.result == true)

  ctx.state.now = ctx.state.now + 5
  ctx.state.on_ladder = "lad_cache"
  assert(ctx.ev:evaluate() == false and ctx.st.timer == 0 and ctx.st.eval_cache == nil)

  ctx.state.now = ctx.state.now + 5
  ctx.state.on_ladder = nil
  assert(ctx.ev:evaluate() == false and ctx.st.timer == 0)
  assert(ctx.st.eval_cache ~= nil and ctx.st.eval_cache.result == false)

  -- 2. best_enemy toggling false -> true -> false within TTL invalidates cache each time.
  ctx.state.now = ctx.state.now + 5
  ctx.state.best_enemy = { id = function() return 9005 end }
  assert(ctx.ev:evaluate() == true and ctx.st.timer == nil)

  ctx.state.now = ctx.state.now + 5
  ctx.state.best_enemy = nil
  assert(ctx.ev:evaluate() == true and ctx.st.timer > ctx.state.now)
  local running_timer = ctx.st.timer

  -- 3. danger_flag suppresses wait within TTL without disarming the running timer.
  ctx.state.now = ctx.state.now + 5
  ctx.state.danger = true
  assert(ctx.ev:evaluate() == false and ctx.st.timer == running_timer)

  ctx.state.now = ctx.state.now + 5
  ctx.state.danger = false
  assert(ctx.ev:evaluate() == true and ctx.st.timer == running_timer)

  -- 4. on_ladder_now does NOT suppress real combat when best_enemy ~= nil.
  ctx.state.now = ctx.state.now + 5
  ctx.state.on_ladder = "lad_combat"
  ctx.state.best_enemy = { id = function() return 9006 end }
  assert(ctx.ev:evaluate() == true and ctx.st.timer == nil,
    "real enemy must take precedence over on_ladder_now")

  -- 5. order_active does NOT suppress real combat when best_enemy ~= nil.
  ctx.state.now = ctx.state.now + 5
  ctx.state.on_ladder = nil
  ctx.state.player_order = true
  assert(ctx.ev:evaluate() == true and ctx.st.timer == nil,
    "real enemy must take precedence over order_active")

  -- 6. Missing gw_squad_combat / missing on_ladder_now must not error.
  ctx.state.best_enemy = nil
  ctx.env.gw_squad_combat = {}
  ctx.state.now = ctx.state.now + 5
  assert(ctx.ev:evaluate() == true and ctx.st.timer > ctx.state.now,
    "missing on_ladder_now must not error")

  ctx.env.gw_squad_combat = nil
  ctx.state.now = ctx.state.now + 600
  assert(ctx.ev:evaluate() == true, "missing gw_squad_combat must not error")
end)

print("ALL POST_COMBAT_IDLE TESTS PASSED (" .. passed .. " cases)")

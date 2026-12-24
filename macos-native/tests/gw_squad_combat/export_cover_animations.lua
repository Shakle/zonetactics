-- Load the production descriptions and enumerate their exact expanded animation references.
function vector() return {set = function(_, x, y, z) return {x = x, y = y, z = z} end} end
move = {crouch = 1, standing = 2, run = 3}
local env = setmetatable({}, {__index = _G})
setfenv(assert(loadfile(arg[1])), env)()
local clips = {}
local function scan(value)
  if type(value) == "table" then
    for _, child in pairs(value) do scan(child) end
  elseif type(value) == "string" and value:match("^loophole_") then clips[value] = true end
end
local profiles = env.definitions()
for _, profile in pairs(profiles) do
  local hole = assert(profile.loopholes[1])
  assert(hole.id == "fire" and hole.actions.idle and hole.actions.lookout and hole.actions.fire and hole.actions.reload)
  assert(#profile.transitions == 2 and profile.transitions[2].actions[1].actions[1].animation == "")
  for _, transition in ipairs(hole.transitions) do
    assert(hole.actions[transition.action_from] and hole.actions[transition.action_to])
  end
end
assert(profiles.gw_tactical_low.loopholes[1].actions.idle.animations.idle[1] == "loophole_2_idle_0")
assert(profiles.gw_tactical_low.loopholes[1].actions.fire_no_lookout)
-- Corners use the CoP stand_front_left/right clips; those have no separate no-look clips.
for _, entry in ipairs({{"gw_tactical_corner", "left", -0.7}, {"gw_tactical_corner_right", "right", 0.7}}) do
  local hole = profiles[entry[1]].loopholes[1]
  assert(not hole.actions.fire_no_lookout)
  assert(hole.actions.fire.animations.idle[1] == "loophole_stand_front_" .. entry[2] .. "_attack_idle_0")
  assert(hole.fov == 70 and hole.fov_direction.x == -1 and hole.fov_direction.z == entry[3])
  assert(profiles[entry[1]].transitions[1].actions[1].actions[1].animation == "loophole_stand_in_front_" .. entry[2] .. "_0")
end
scan(profiles)
local sorted = {}; for clip in pairs(clips) do sorted[#sorted + 1] = clip end; table.sort(sorted)
for _, clip in ipairs(sorted) do print(clip) end

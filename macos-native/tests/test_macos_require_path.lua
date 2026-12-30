-- The game loads the parts of the faction editor with require(). On macOS the engine adds its own module path without a
-- separator, so without the first lines of _g.script no part is found and a campaign does not load.
-- luajit test_macos_require_path.lua, from the root of the game or of the addon
local f = assert(io.open("gamedata/scripts/_g.script", "rb")); local text = f:read("*a"):gsub("\r", ""); f:close()
local head = assert(text:match("^(if package .-\nend)\n"), "_g.script does not start with the module path for macOS")

local function path_after(config, path)
  local env = {package = {config = config, path = path}}
  setfenv(assert(loadstring(head)), env)()
  return env.package.path
end

-- what the engine leaves on macOS: the last default entry and its own path are one entry that leads nowhere
local engine = "./?.lua;/usr/local/share/lua/5.1/?/init.lua\\Users\\Shared\\gw\\gamedata\\?.script;"
local mac = path_after("/\n;\n?\n!\n-\n", engine)
local seen = {}
for entry in mac:gmatch("[^;]+") do seen[#seen + 1] = entry; seen[entry] = #seen end
assert(seen["./gamedata/?.script"], "the scripts of the game are not on the module path: " .. mac)
assert(seen["./addon_zt/gamedata/?.script"], "the scripts of the addon are not on the module path: " .. mac)
assert(seen["./addon_zt/gamedata/?.script"] < seen["./gamedata/?.script"], "the addon must come before the game")

-- Windows: the engine's path works, nothing is added
local win = ".\\?.lua;C:\\gw\\gamedata\\?.script;"
assert(path_after("\\\n;\n?\n!\n-\n", win) == win, "the module path must not change on Windows")
print("ok")

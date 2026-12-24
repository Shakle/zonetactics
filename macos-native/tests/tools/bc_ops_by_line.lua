-- Lists source lines with selected bytecode ops (with line numbers) for a Lua file.
-- usage: luajit bcscan.lua file OPS...   e.g. ISEQV ISNEV CAT
local jutil = require("jit.util")
local vmdef = require("jit.vmdef")
local file = assert(arg[1])
local want = {}
for i = 2, #arg do want[arg[i]] = true end
local f = assert(io.open(file, "rb")); local src = f:read("*a"); f:close()
local lines = {}
for l in (src .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = l:gsub("\r$", "") end
local fn = assert(loadstring(src, "@" .. file))
local seen, out = {}, {}
local function opname(ins)
  local op = bit.band(ins, 0xff)
  return vmdef.bcnames:sub(op * 6 + 1, op * 6 + 6):gsub(" +$", "")
end
local function walk(proto)
  local info = jutil.funcinfo(proto)
  for pc = 1, info.bytecodes - 1 do
    local ins = jutil.funcbc(proto, pc)
    if not ins then break end
    local name = opname(ins)
    if want[name] then
      local line = jutil.funcinfo(proto, pc).currentline
      local key = name .. ":" .. tostring(line)
      if line and not seen[key] then
        seen[key] = true
        out[#out + 1] = {line = line, op = name}
      end
    end
  end
  for i = -1, -100000, -1 do
    local k = jutil.funck(proto, i)
    if k == nil then break end
    if type(k) == "proto" then walk(k) end
  end
end
walk(fn)
table.sort(out, function(a, b) return a.line < b.line or (a.line == b.line and a.op < b.op) end)
for _, o in ipairs(out) do
  print(string.format("%s:%d: %-5s %s", file, o.line, o.op, (lines[o.line] or ""):gsub("^%s+", "")))
end

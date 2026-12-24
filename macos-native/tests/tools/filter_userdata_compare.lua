-- Reads bcscan output (file:line: OP source) on stdin; prints only lines with an ==/~= whose operands are not
-- obviously scalar (ids, names, numbers, strings, counts, levels, factions...). Heuristic, for manual review.
local scalar_words = {
  "id", "ids", "vid", "gvid", "lvid", "name", "section", "community", "faction", "level", "count", "phase", "role",
  "kind", "state", "mode", "key", "type", "stage", "action", "owner", "player_id", "signature", "wave",
  "index", "idx", "size", "slot", "bone", "time", "at", "until", "expire", "dist", "num", "n", "i", "j", "k", "w",
  "story", "reason", "status", "result", "here", "level_id", "smart_id", "squad_id", "enemy_id", "target_id",
  "crush", "force", "standing", "crouch",
  "watch_leader",
}
local scalar = {}
for _, w in ipairs(scalar_words) do scalar[w] = true end

local function last_word(expr)
  expr = expr:gsub("%b()", ""):gsub("%b[]", "")
  return expr:match("([%w_]+)%s*$")
end

local function operand_scalar(expr)
  expr = expr:gsub("^%s+", ""):gsub("%s+$", "")
  if expr:match("^[\"']") or expr:match("^%-?%d") or expr == "nil" or expr == "true" or expr == "false" then return true end
  if expr:match(":id%(%)$") or expr:match(":name%(%)$") or expr:match(":section%(%)$") or
      expr:match(":level_id%(%)$") or expr:match(":level_vertex_id%(%)$") or expr:match(":game_vertex_id%(%)$") or
      expr:match(":clsid%(%)$") or expr:match(":story_id%(%)$") or expr:match(":character_community%(%)$") or
      expr:match(":get_squad_community%(%)$") or expr:match(":body_state%(%)$") or expr:match(":relation%b()$") or
      expr:match(":path_type%(%)$") or expr:match(":npc_count%(%)$") or expr:match("level_id%(%)$") then
    return true
  end
  if expr:match("^game_object%.") or expr:match("^move%.") or expr:match("^MAX_") or expr:match("^[A-Z_][A-Z0-9_]+$") then
    return true
  end
  local w = last_word(expr)
  if not w then return false end
  w = w:lower()
  if scalar[w] then return true end
  for s in pairs(scalar) do
    if #s > 2 and (w:sub(-#s - 1) == "_" .. s or w:sub(1, #s + 1) == s .. "_") then return true end
  end
  return false
end

local operand = "[%w_%.:%[%]%(%)\"'%-]+"
for row in io.lines() do
  local src = row:match("^[^:]+:%d+: %S+%s+(.*)$") or ""
  local risky = {}
  for a, op, b in src:gmatch("(" .. operand .. ")%s*([=~]=)%s*(" .. operand .. ")") do
    if not (operand_scalar(a) or operand_scalar(b)) then risky[#risky + 1] = a .. " " .. op .. " " .. b end
  end
  if #risky > 0 then print(row:match("^([^:]+:%d+):") .. "  " .. table.concat(risky, " | ")) end
end

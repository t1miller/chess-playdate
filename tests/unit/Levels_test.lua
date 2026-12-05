-- Tests for src/game/Levels.lua (plain Lua 5.4, run from the repo root):
--
--   tests/run_unit_tests.sh   (or: lua tests/unit/Levels_test.lua)

dofile("src/game/Levels.lua")

local failures, checks = 0, 0
local function ok(cond, name)
    checks = checks + 1
    if not cond then
        failures = failures + 1
        print("FAIL " .. name)
    end
end

ok(#Levels.LIST == 6, "six levels")
ok(Levels.get(Levels.DEFAULT) ~= nil, "default level exists")
ok(Levels.get("level 7") == nil and Levels.get(nil) == nil, "unknown level")
ok(table.concat(Levels.keys(), ",") == "level 1,level 2,level 3,level 4,level 5,level 6", "menu values")
ok(Levels.name(Levels.LIST[4]) == "Level 4", "name")
for i, level in ipairs(Levels.LIST) do
    ok(level.depth >= 1 and level.nodes >= 0 and level.seconds > 0, level.key .. " limits")
    ok(level.depth < 64 or level.nodes > 0, level.key .. " has a depth or node limit")
    if i > 1 then
        -- each level clearly stronger than the one before (the menu promises it)
        ok(level.rating - Levels.LIST[i - 1].rating >= 250, level.key .. " stronger than the last")
    end
end

print(("%d checks, %d failures"):format(checks, failures))
if failures > 0 then os.exit(1) end ---@diagnostic disable-line: undefined-global

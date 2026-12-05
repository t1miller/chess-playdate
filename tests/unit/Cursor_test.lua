-- Tests for src/game/Cursor.lua (plain Lua 5.4, run from the repo root):
--
--   tests/run_unit_tests.sh   (or: lua tests/unit/Cursor_test.lua)

dofile("src/game/Cursor.lua")

local failures, checks = 0, 0
local function eq(actual, expected, name)
    checks = checks + 1
    if actual ~= expected then
        failures = failures + 1
        print(("FAIL %s: got %s, expected %s"):format(name, tostring(actual), tostring(expected)))
    end
end

local function cell(row, col) return { row = row, col = col } end
local function at(c) return c and (c.row .. "," .. c.col) or "none" end
local UP, DOWN, LEFT, RIGHT = { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 }
local function jump(from, dir, candidates)
    return at(Cursor.nearestInDirection(from, dir[1], dir[2], candidates))
end

-- white's movable pieces at the start (screen rows: 7 = rank 2, 8 = rank 1)
local start = {}
for col = 1, 8 do start[#start + 1] = cell(7, col) end
start[#start + 1] = cell(8, 2) -- Nb1
start[#start + 1] = cell(8, 7) -- Ng1

eq(jump(cell(7, 5), RIGHT, start), "7,6", "e2 right -> f2")
eq(jump(cell(7, 5), LEFT, start), "7,4", "e2 left -> d2")
eq(jump(cell(7, 8), RIGHT, start), "none", "h2 right: nothing further")
eq(jump(cell(7, 5), DOWN, start), "8,7", "e2 down -> g1 (nearest piece below)")
eq(jump(cell(7, 5), UP, start), "none", "e2 up: no movable piece above")
eq(jump(cell(8, 2), UP, start), "7,2", "b1 up -> b2, straight beats diagonal")

-- a selected piece's targets: e2 pawn can go to e3 and e4
local pawnTargets = { cell(6, 5), cell(5, 5) }
eq(jump(cell(7, 5), UP, pawnTargets), "6,5", "e2 up -> e3 first")
eq(jump(cell(6, 5), UP, pawnTargets), "5,5", "e3 up -> e4")
eq(jump(cell(5, 5), UP, pawnTargets), "none", "e4 up: no further target")
eq(jump(cell(5, 5), DOWN, pawnTargets), "6,5", "back down to e3")

-- a knight on g1 (8,7): targets f3 (6,6) and h3 (6,8)
local knightTargets = { cell(6, 6), cell(6, 8) }
eq(jump(cell(8, 7), UP, knightTargets), "6,6", "up: tie broken by order (f3)")
eq(jump(cell(8, 7), RIGHT, knightTargets), "6,8", "right -> h3")
eq(jump(cell(8, 7), LEFT, knightTargets), "6,6", "left -> f3")

-- a far straight square beats a near one far off to the side
eq(jump(cell(5, 1), RIGHT, { cell(1, 2), cell(5, 6) }), "5,6", "same row preferred")
eq(jump(cell(5, 1), RIGHT, {}), "none", "no candidates")

print(("%d checks, %d failures"):format(checks, failures))
---@diagnostic disable-next-line: undefined-global -- desktop Lua
os.exit(failures == 0 and 0 or 1)

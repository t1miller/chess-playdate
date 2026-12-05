-- Tests for src/game/GameHistory.lua (plain Lua 5.4, run from the repo root):
--
--   tests/run_unit_tests.sh   (or: lua tests/unit/GameHistory_test.lua)

dofile("src/game/GameHistory.lua")

local failures, checks = 0, 0
local function eq(actual, expected, name)
    checks = checks + 1
    if actual ~= expected then
        failures = failures + 1
        print(("FAIL %s: got %s, expected %s"):format(name, tostring(actual), tostring(expected)))
    end
end

local function move(fromFile, fromRank, toFile, toRank)
    return { fromFile = fromFile, fromRank = fromRank, toFile = toFile, toRank = toRank }
end

-- boards are opaque strings to GameHistory, so short labels will do
local h = GameHistory.new("B0")
eq(h:length(), 0, "new: no moves")
eq(h:getViewIndex(), 0, "new: viewing the start")
eq(h:getViewedBoard(), "B0", "new: viewed board")
eq(h:isViewingLatest(), true, "new: at latest")
eq(#h:getMoveRows(), 0, "new: no move rows")
eq(h:step(-1), false, "new: can't step back")
eq(h:step(1), false, "new: can't step forward")

h:push(move(5, 2, 5, 4), "B1", "1.e2-e4")
h:push(move(2, 8, 3, 6), "B2", "Nb8-c6")
h:push(move(4, 2, 4, 4), "B3", "2.d2-d4")
eq(h:length(), 3, "three moves")
eq(h:getViewIndex(), 3, "push jumps to latest")
eq(h:getViewedBoard(), "B3", "viewed latest board")
eq(h:getLatestBoard(), "B3", "latest board")
eq(h:getMove(1).toRank, 4, "move 1 destination")
eq(h:getMove(4), nil, "no move 4")

local rows = h:getMoveRows()
eq(#rows, 2, "two move rows")
eq(rows[1][1], "1.e2-e4", "row 1 white")
eq(rows[1][2], "Nb8-c6", "row 1 black")
eq(rows[2][1], "2.d2-d4", "row 2 white")
eq(rows[2][2], nil, "row 2 black not played yet")

-- stepping through the history
eq(h:step(-1), true, "step back")
eq(h:getViewedBoard(), "B2", "one back")
eq(h:isViewingLatest(), false, "not at latest")
eq(h:step(-10), true, "step back past the start")
eq(h:getViewIndex(), 0, "clamped to the start")
eq(h:getViewedBoard(), "B0", "start board")
eq(h:step(1), true, "step forward")
eq(h:getViewedBoard(), "B1", "after one move")
eq(h:viewLatest(), true, "back to latest changed the view")
eq(h:viewLatest(), false, "already at latest")
eq(h:step(1), false, "can't step past the latest")

-- undo
eq(h:pop(2), 2, "popped two")
eq(h:length(), 1, "one move left")
eq(h:getViewedBoard(), "B1", "view at new latest")
eq(h:pop(5), 1, "pop more than exists")
eq(h:length(), 0, "empty")
eq(h:getViewedBoard(), "B0", "back to the start board")

-- popping while viewing an earlier position jumps to the new latest
h:push(move(5, 2, 5, 4), "B1", "1.e2-e4")
h:push(move(5, 7, 5, 5), "B2", "e7-e5")
h:push(move(7, 1, 6, 3), "B3", "2.Ng1-f3")
h:step(-3)
h:pop(1)
eq(h:getViewIndex(), 2, "pop resets the view to the latest")

-- saving and loading
local saved = h:toSavedTable()
local loaded = GameHistory.fromSavedTable(saved)
eq(loaded ~= nil, true, "loads its own save")
loaded = assert(loaded)
eq(loaded:length(), 2, "loaded moves")
eq(loaded:getViewIndex(), 2, "loaded view at latest")
eq(loaded:getViewedBoard(), "B2", "loaded board")
eq(loaded:getMoveRows()[1][2], "e7-e5", "loaded move text")
eq(GameHistory.fromSavedTable(nil), nil, "nil save")
eq(GameHistory.fromSavedTable({ boardList = {} }), nil, "old-format save rejected")
eq(GameHistory.fromSavedTable({ version = 1, boards = { "B0" }, moves = { {} } }), nil, "inconsistent save rejected")

print(("%d checks, %d failures"):format(checks, failures))
---@diagnostic disable-next-line: undefined-global -- desktop Lua
os.exit(failures == 0 and 0 or 1)

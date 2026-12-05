-- Tests for puzzles: src/game/PuzzleSession.lua, and every bundled puzzle
-- (src/puzzles/*.txt) replayed with the game's rules (NumbfishGame), the
-- way the game plays them.
--
--   tests/run_unit_tests.sh   (or: lua tests/unit/Puzzles_test.lua)

dofile("src/engine/numbfish/Numbfish.lua")
dofile("src/engine/numbfish/NumbfishNotation.lua")
dofile("src/engine/numbfish/NumbfishGame.lua")
dofile("src/game/PuzzleSession.lua")

local NF = Numbfish
local failures, checks = 0, 0
local function eq(actual, expected, name)
    checks = checks + 1
    if actual ~= expected then
        failures = failures + 1
        print(("FAIL %s: got %s, expected %s"):format(name, tostring(actual), tostring(expected)))
        return false
    end
    return true
end

------------------------------------------------------------------------------
-- parsing
------------------------------------------------------------------------------

local p = PuzzleSession.parse("abc12;6k1/5ppp/8/8/8/8/5PPP/R5K1 b - - 0 1;g8h8 a1a8;650")
eq(p ~= nil, true, "parses a line")
p = assert(p)
eq(p.id, "abc12", "id")
eq(p.fen, "6k1/5ppp/8/8/8/8/5PPP/R5K1 b - - 0 1", "fen")
eq(#p.moves, 2, "two moves")
eq(p.moves[2], "a1a8", "solution move")
eq(p.rating, 650, "rating")
eq(math.type(p.rating), "integer", "rating is an integer")
eq(PuzzleSession.parse(""), nil, "empty line")
eq(PuzzleSession.parse("x;fen;e2e4;100"), nil, "one move isn't a puzzle")
eq(PuzzleSession.parse("x;fen;e2e4 e7e5 d2d4;100"), nil, "must end with the player's move")
eq(PuzzleSession.parse("x;8/8/8/8/8/8/8/8 w - - 0 1;e2e4 e7e5;100\r") ~= nil, true, "tolerates a CR")

------------------------------------------------------------------------------
-- a session
------------------------------------------------------------------------------

-- black to move in the FEN plays the setup move; the player is white
local s = PuzzleSession.new(p)
eq(s:isSolverWhite(), true, "solver is white")
eq(s:isSolversTurn(), false, "setup move first")
eq(s:expectedMove(), nil, "nothing expected before the setup move")
eq(s:hint(), nil, "no hint before the setup move")
eq(s.helped, false, "a hint that wasn't given doesn't count")
eq(s:opponentMove(), "g8h8", "setup move")
s:opponentMoved()
eq(s:isSolversTurn(), true, "player's turn")
eq(s:opponentMove(), nil, "no opponent move on the player's turn")
eq(s:expectedMove(), "a1a8", "expected move")
eq(s:check("a1a2", false), "wrong", "wrong move")
eq(s.mistakes, 1, "one mistake")
eq(s:isSolversTurn(), true, "still the player's turn after a mistake")
eq(s:check("a1a8", true), "solved", "right move solves it")
eq(s:isSolved(), true, "solved")
eq(s:isClean(), false, "not clean after a mistake")
eq(s:isSolversTurn(), false, "no turn after solving")

-- a longer one: correct, reply, then a different mate also solves it
local long = assert(PuzzleSession.parse("L;r6k/8/8/8/8/8/8/6K1 w - - 0 1;g1f1 a1a2 b1b2 c1c2;1500"))
s = PuzzleSession.new(long)
eq(s:isSolverWhite(), false, "white moves first in the FEN: the player is black")
eq(s:solverMoveCount(), 2, "two moves to find")
s:opponentMoved()
eq(s:hint(), "a1a2", "hint is the next solution move")
eq(s.helped, true, "hint marks it helped")
eq(s:check("a1a2", false), "correct", "first move right")
eq(s:isSolversTurn(), false, "then the opponent")
eq(s:opponentMove(), "b1b2", "the reply")
s:opponentMoved()
eq(s:check("h1h2", true), "solved", "any mate solves it")
eq(s:isClean(), false, "not clean after a hint")

s = PuzzleSession.new(long)
s:opponentMoved()
s:check("a1a2", false)
s:opponentMoved()
s:check("c1c2", false)
eq(s:isClean(), true, "no mistakes or hints: clean")

------------------------------------------------------------------------------
-- every bundled puzzle, replayed with the game's rules
------------------------------------------------------------------------------

for _, level in ipairs({ "easy", "medium", "hard" }) do
    local path = "src/puzzles/" .. level .. ".txt"
    ---@diagnostic disable-next-line: undefined-global -- desktop Lua
    local f = assert(io.open(path, "r"), "missing " .. path)
    local count, lastRating, ids = 0, 0, {}
    for line in f:lines() do
        count = count + 1
        local label = ("%s line %d"):format(level, count)
        local puzzle = PuzzleSession.parse(line)
        if eq(puzzle ~= nil, true, label .. " parses") then
            ---@cast puzzle Puzzle
            label = label .. " (" .. puzzle.id .. ")"
            eq(ids[puzzle.id], nil, label .. " id is unique")
            ids[puzzle.id] = true
            eq(puzzle.rating >= lastRating, true, label .. " sorted by rating")
            lastRating = puzzle.rating

            local game = NF.Game.new(puzzle.fen)
            local session = PuzzleSession.new(puzzle)
            eq(game:sideToMove() == NF.WHITE, not session:isSolverWhite(), label .. " opponent moves first")
            local ok = true
            while ok and not session:isSolved() do
                local opponent = session:opponentMove()
                if opponent then
                    ok = eq(game:play(opponent) ~= nil, true, label .. " opponent move " .. opponent .. " is legal")
                    session:opponentMoved()
                else
                    -- the player picks a piece and a square: no promotion letter
                    local expected = assert(session:expectedMove())
                    local info = game:play(expected:sub(1, 4))
                    ok = eq(info ~= nil, true, label .. " solution move " .. expected .. " is legal")
                        and eq(info.uci, expected, label .. " the player can play " .. expected)
                    if ok then
                        local mate = game:status() == NF.STATUS.CHECKMATE
                        local result = session:check(info.uci, mate)
                        ok = eq(result ~= "wrong", true, label .. " accepted")
                    end
                end
            end
            if ok then
                eq(game:isOver() and game:status() ~= NF.STATUS.CHECKMATE, false, label .. " doesn't end in a draw")
            end
        end
    end
    f:close()
    eq(count, 200, level .. " has 200 puzzles")
end

print(("%d checks, %d failures"):format(checks, failures))
---@diagnostic disable-next-line: undefined-global -- desktop Lua
os.exit(failures == 0 and 0 or 1)

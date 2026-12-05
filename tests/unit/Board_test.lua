-- Tests for src/game/Board.lua. It has no Playdate dependencies, so it
-- runs with plain Lua 5.4 from the repo root:
--
--   lua tests/unit/Board_test.lua

dofile("src/game/Board.lua")

local failures, checks = 0, 0
local function eq(actual, expected, name)
    checks = checks + 1
    if actual ~= expected then
        failures = failures + 1
        print(("FAIL %s: got %s, expected %s"):format(name, tostring(actual), tostring(expected)))
    end
end

local START = "rnbqkbnr\npppppppp\n........\n........\n........\n........\nPPPPPPPP\nRNBQKBNR\n"

-- square names
eq(Board.squareName(1, 1), "a1", "a1")
eq(Board.squareName(5, 4), "e4", "e4")
eq(Board.squareName(8, 8), "h8", "h8")

-- pieces on the starting board
eq(Board.pieceAt(START, 5, 1), "K", "white king on e1")
eq(Board.pieceAt(START, 4, 8), "q", "black queen on d8")
eq(Board.pieceAt(START, 1, 2), "P", "white pawn on a2")
eq(Board.pieceAt(START, 5, 4), Board.EMPTY, "e4 empty")

-- engine square numbering: 0 = a1 ... 63 = h8
eq(Board.squareName(Board.squareIndexToFileRank(0)), "a1", "index 0")
eq(Board.squareName(Board.squareIndexToFileRank(12)), "e2", "index 12")
eq(Board.squareName(Board.squareIndexToFileRank(63)), "h8", "index 63")
eq(Board.squareName(Board.squareIndexToFileRank(28.0)), "e4", "float index")

-- rotation: black's view of the board
local rotated = Board.rotate(START)
eq(Board.pieceAt(rotated, 4, 1), "k", "rotated: black king bottom row")
eq(Board.pieceAt(rotated, 8, 8), "R", "rotated: white rook top right")
eq(Board.rotate(rotated), START, "rotate twice is identity")

print(("%d checks, %d failures"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)

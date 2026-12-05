-- Tests for src/game/Board.lua. It has no Playdate dependencies, so it
-- runs with plain Lua 5.4 from the repo root:
--
--   tests/run_unit_tests.sh   (or: lua tests/unit/Board_test.lua)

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

-- promotion detection
local PROMO = "........\nP......k\n........\n........\n........\n........\np......K\n........\n"
eq(Board.isPromotion(PROMO, 1, 7, 8), true, "white pawn a7-a8 promotes")
eq(Board.isPromotion(PROMO, 1, 2, 1), true, "black pawn a2-a1 promotes")
eq(Board.isPromotion(PROMO, 8, 7, 8), false, "king to the 8th rank is not a promotion")
eq(Board.isPromotion(START, 5, 2, 4), false, "e2-e4 is not a promotion")
eq(Board.isPromotion(START, 5, 7, 5), false, "e7-e5 is not a promotion")

-- missing pieces
local missing = Board.missingPieces(START)
eq(missing.p + missing.P + missing.q + missing.K, 0, "nothing missing at the start")
local AFTER_TRADES = "rnb.kbnr\npppp.ppp\n........\n........\n........\n........\nPPPP.PPP\nRNB.KBNR\n"
missing = Board.missingPieces(AFTER_TRADES)
eq(missing.q, 1, "black queen missing")
eq(missing.Q, 1, "white queen missing")
eq(missing.p, 1, "one black pawn missing")
eq(missing.P, 1, "one white pawn missing")
eq(missing.N, 0, "knights all there")
local TWO_QUEENS = "....k...\n........\n........\n........\n........\n........\n........\nQQ..K...\n"
eq(Board.missingPieces(TWO_QUEENS).Q, -1, "promoted second queen counts as -1")

print(("%d checks, %d failures"):format(checks, failures))
---@diagnostic disable-next-line: undefined-global -- desktop Lua
os.exit(failures == 0 and 0 or 1)

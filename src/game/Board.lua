-- Board: helpers for the engine's board string and square names.
--
-- All coordinates here are absolute: file 1..8 = a..h, rank 1..8, with
-- white's back rank as rank 1. Flipping the board for a player who plays
-- black is the view's job (see BoardGrid:squareToScreen).
--
-- A board string is 8 lines of 8 characters plus "\n", rank 8 first:
--   rnbqkbnr\n
--   pppppppp\n
--   ...
--   RNBQKBNR\n
-- Uppercase is white, lowercase is black, "." is an empty square.

---8 lines of 8 piece characters, each followed by "\n", rank 8 first,
---white uppercase, "." for empty squares (absolute: white at the bottom).
---@alias BoardString string

---A square in algebraic notation, e.g. "e4".
---@alias SquareName string

---A move in coordinate notation, e.g. "e2e4", "e1g1" (castling),
---"a7a8n" (promotion).
---@alias Uci string

---A move as absolute squares.
---@class Move
---@field fromFile integer 1..8 = a..h
---@field fromRank integer 1..8
---@field toFile integer
---@field toRank integer

---Piece character -> how many are missing (negative after promotions).
---@alias PieceCounts table<string, integer>

Board = {}

Board.FILES = { "a", "b", "c", "d", "e", "f", "g", "h" }
Board.EMPTY = "."

-- "e4" for file 5, rank 4
---@param file integer
---@param rank integer
---@return SquareName
function Board.squareName(file, rank)
    return Board.FILES[file] .. tostring(rank)
end

-- file 5, rank 4 for "e4"
---@param square SquareName
---@return integer file
---@return integer rank
function Board.fileRankOf(square)
    return string.byte(square, 1) - string.byte("a") + 1, string.byte(square, 2) - string.byte("0")
end

-- the piece character at a square
---@param boardStr BoardString
---@param file integer
---@param rank integer
---@return string piece e.g. "K", "p", or Board.EMPTY
function Board.pieceAt(boardStr, file, rank)
    local idx = (8 - rank) * 9 + file
    return string.sub(boardStr, idx, idx)
end

-- the engine numbers squares 0..63 from a1 (0) to h8 (63)
---@param square number
---@return integer file
---@return integer rank
function Board.squareIndexToFileRank(square)
    -- math.floor keeps the results integers even if the engine hands us a float
    return math.floor(square % 8) + 1, math.floor(square / 8) + 1
end

-- true if the move takes a pawn to the last rank (boardBefore is the
-- board before the move was played)
---@param boardBefore BoardString
---@param fromFile integer
---@param fromRank integer
---@param toRank integer
---@return boolean
function Board.isPromotion(boardBefore, fromFile, fromRank, toRank)
    local piece = Board.pieceAt(boardBefore, fromFile, fromRank)
    return (piece == "P" and toRank == 8) or (piece == "p" and toRank == 1)
end

-- how many of each piece are missing from the board compared with the
-- starting set, e.g. {p = 1, N = 0, ...}. Negative after a promotion
-- (e.g. Q = -1 for a second white queen).
---@param boardStr BoardString
---@return PieceCounts
function Board.missingPieces(boardStr)
    local counts = {
        p = 8, P = 8, n = 2, N = 2, b = 2, B = 2,
        r = 2, R = 2, q = 1, Q = 1, k = 1, K = 1,
    }
    for piece in string.gmatch(boardStr, "%a") do
        counts[piece] = counts[piece] - 1
    end
    return counts
end

-- the board turned 180 degrees, i.e. as seen from black's side
---@param boardStr BoardString
---@return BoardString
function Board.rotate(boardStr)
    local rows = {}
    for row in string.gmatch(boardStr, "[^\n]+") do
        table.insert(rows, 1, string.reverse(row))
    end
    return table.concat(rows, "\n") .. "\n"
end

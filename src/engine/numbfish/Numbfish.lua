-- Numbfish for Lua: a port of the numbfish chess engine's classical mode.
--
-- Numbfish (https://github.com/dimdano/numbfish) is a Python engine by
-- Dimitrios Danopoulos built on Sunfish (https://github.com/thomasahle/sunfish)
-- by Thomas Ahle. This file ports the parts of numbfish.py the game's rules
-- need: the board, move generation and piece-square move values (used to
-- detect king captures). The game's computer player is Ethereal (C); the
-- port of numbfish's search was removed once it was no longer used (see
-- the git history).
--
-- Licensed under the GNU GPL v3, like numbfish and sunfish (see LICENSE).
--
-- Plain Lua 5.4 with no Playdate APIs, so it also runs in desktop Lua.
-- Load it with `import` on the Playdate or `dofile` elsewhere; it defines
-- the global table Numbfish.
--
-- Board representation (as in sunfish): a 120-character string, 10 columns
-- by 12 rows, padded with spaces and newlines. Squares are numbered 0..119
-- like the Python string indexes, A1 = 91, H8 = 28. The side to move is
-- always uppercase and moving "up"; after every move the position is
-- rotated so the opponent becomes the side to move.
--
-- A move is an integer: from * 256 + to.

---An engine move: from * 256 + to, squares numbered 0..119 (see above).
---@alias EngineMove integer

Numbfish = {}
local NF = Numbfish

local byte, sub = string.byte, string.sub
local reverse, gsub = string.reverse, string.gsub

------------------------------------------------------------------------------
-- Piece-square tables
------------------------------------------------------------------------------

local PIECE = { P = 100, N = 280, B = 320, R = 479, Q = 929, K = 60000 }
NF.PIECE = PIECE

local PST_RAW = {
    P = {   0,   0,   0,   0,   0,   0,   0,   0,
           78,  83,  86,  73, 102,  82,  85,  90,
            7,  29,  21,  44,  40,  31,  44,   7,
          -17,  16,  -2,  15,  14,   0,  15, -13,
          -26,   3,  10,   9,   6,   1,   0, -23,
          -22,   9,   5, -11, -10,  -2,   3, -19,
          -31,   8,  -7, -37, -36, -14,   3, -31,
            0,   0,   0,   0,   0,   0,   0,   0 },
    N = { -66, -53, -75, -75, -10, -55, -58, -70,
           -3,  -6, 100, -36,   4,  62,  -4, -14,
           10,  67,   1,  74,  73,  27,  62,  -2,
           24,  24,  45,  37,  33,  41,  25,  17,
           -1,   5,  31,  21,  22,  35,   2,   0,
          -18,  10,  13,  22,  18,  15,  11, -14,
          -23, -15,   2,   0,   2,   0, -23, -20,
          -74, -23, -26, -24, -19, -35, -22, -69 },
    B = { -59, -78, -82, -76, -23,-107, -37, -50,
          -11,  20,  35, -42, -39,  31,   2, -22,
           -9,  39, -32,  41,  52, -10,  28, -14,
           25,  17,  20,  34,  26,  25,  15,  10,
           13,  10,  17,  23,  17,  16,   0,   7,
           14,  25,  24,  15,   8,  25,  20,  15,
           19,  20,  11,   6,   7,   6,  20,  16,
           -7,   2, -15, -12, -14, -15, -10, -10 },
    R = {  35,  29,  33,   4,  37,  33,  56,  50,
           55,  29,  56,  67,  55,  62,  34,  60,
           19,  35,  28,  33,  45,  27,  25,  15,
            0,   5,  16,  13,  18,  -4,  -9,  -6,
          -28, -35, -16, -21, -13, -29, -46, -30,
          -42, -28, -42, -25, -25, -35, -26, -46,
          -53, -38, -31, -26, -29, -43, -44, -53,
          -30, -24, -18,   5,  -2, -18, -31, -32 },
    Q = {   6,   1,  -8,-104,  69,  24,  88,  26,
           14,  32,  60, -10,  20,  76,  57,  24,
           -2,  43,  32,  60,  72,  63,  43,   2,
            1, -16,  22,  17,  25,  20, -13,  -6,
          -14, -15,  -2,  -5,  -1, -10, -20, -22,
          -30,  -6, -13, -11, -16, -11, -16, -27,
          -36, -18,   0, -19, -15, -15, -21, -38,
          -39, -30, -31, -13, -31, -36, -34, -42 },
    K = {   4,  54,  47, -99, -99,  60,  83, -62,
          -32,  10,  55,  56,  56,  55,  10,   3,
          -62,  12, -57,  44, -67,  28,  37, -31,
          -55,  50,  11,  -4, -19,  13,   0, -49,
          -55, -43, -52, -28, -51, -47,  -8, -50,
          -47, -42, -43, -79, -64, -32, -29, -32,
           -4,   3, -14, -50, -57, -18,  13,   4,
           17,  30,  -3, -14,   6,  -1,  40,  18 },
}

-- PST[piece][square + 1] = piece value + table value, padded to 120 squares
local PST = {}
for piece, table8x8 in pairs(PST_RAW) do
    local t = {}
    for _ = 1, 20 do t[#t + 1] = 0 end
    for row = 0, 7 do
        t[#t + 1] = 0
        for col = 1, 8 do
            t[#t + 1] = table8x8[row * 8 + col] + PIECE[piece]
        end
        t[#t + 1] = 0
    end
    for _ = 1, 20 do t[#t + 1] = 0 end
    PST[piece] = t
end
NF.PST = PST

------------------------------------------------------------------------------
-- Constants
------------------------------------------------------------------------------

local A1, H1, A8, H8 = 91, 98, 21, 28
NF.A1, NF.H1, NF.A8, NF.H8 = A1, H1, A8, H8

NF.INITIAL_BOARD =
    "         \n" ..  --   0 -  9
    "         \n" ..  --  10 - 19
    " rnbqkbnr\n" ..  --  20 - 29
    " pppppppp\n" ..  --  30 - 39
    " ........\n" ..  --  40 - 49
    " ........\n" ..  --  50 - 59
    " ........\n" ..  --  60 - 69
    " ........\n" ..  --  70 - 79
    " PPPPPPPP\n" ..  --  80 - 89
    " RNBQKBNR\n" ..  --  90 - 99
    "         \n" ..  -- 100 -109
    "         \n"     -- 110 -119

local N, E, S, W = -10, 1, 10, -1
local DIRECTIONS = {
    P = { N, N + N, N + W, N + E },
    N = { N + N + E, E + N + E, E + S + E, S + S + E, S + S + W, W + S + W, W + N + W, N + N + W },
    B = { N + E, S + E, S + W, N + W },
    R = { N, E, S, W },
    Q = { N, E, S, W, N + E, S + E, S + W, N + W },
    K = { N, E, S, W, N + E, S + E, S + W, N + W },
}

-- Mate value must be greater than 8*queen + 2*(rook+knight+bishop).
-- King value is set to twice this value such that if the opponent is
-- 8 queens up, but we got the king, we still exceed MATE_VALUE.
local MATE_LOWER = PIECE.K - 10 * PIECE.Q
local MATE_UPPER = PIECE.K + 10 * PIECE.Q
NF.MATE_LOWER, NF.MATE_UPPER = MATE_LOWER, MATE_UPPER


-- byte codes
local B_SPACE, B_NEWLINE, B_DOT = byte(" "), byte("\n"), byte(".")
local B_P, B_K = byte("P"), byte("K")

local function isUpper(b) return b >= 65 and b <= 90 end
local function isLower(b) return b >= 97 and b <= 122 end

local function charAt(board, i)
    return sub(board, i + 1, i + 1)
end

local SWAPCASE = {}
for c in ("PNBRQKpnbrqk"):gmatch(".") do
    SWAPCASE[c] = (c:upper() == c) and c:lower() or c:upper()
end
local function swapcase(board)
    return (gsub(board, "%a", SWAPCASE))
end

local function put(board, i, p)
    return sub(board, 1, i) .. p .. sub(board, i + 2)
end

------------------------------------------------------------------------------
-- Position
------------------------------------------------------------------------------

-- board: 120-char string; score: evaluation for the side to move;
-- wc0/wc1: our castling rights (west/queen side, east/king side);
-- bc0/bc1: the opponent's (west/king side, east/queen side, as seen after
-- rotation); ep: en passant square; kp: king passant square (castling).
---A position from the side to move's point of view (always uppercase).
---@class NumbfishPosition
---@field board string 120 characters
---@field score integer evaluation for the side to move
---@field wc0 boolean our castling rights (west/queen side)
---@field wc1 boolean our castling rights (east/king side)
---@field bc0 boolean the opponent's (as seen after rotation)
---@field bc1 boolean
---@field ep integer en passant square, or 0
---@field kp integer king passant square (castling), or 0
---@field _key string? cached transposition key
local Position = {}
Position.__index = Position
NF.Position = Position

---@param board string
---@param score integer
---@param wc0 boolean
---@param wc1 boolean
---@param bc0 boolean
---@param bc1 boolean
---@param ep integer
---@param kp integer
---@return NumbfishPosition
function Position.new(board, score, wc0, wc1, bc0, bc1, ep, kp)
    return setmetatable({
        board = board, score = score,
        wc0 = wc0, wc1 = wc1, bc0 = bc0, bc1 = bc1,
        ep = ep, kp = kp,
    }, Position)
end

---@return NumbfishPosition
function NF.initialPosition()
    return Position.new(NF.INITIAL_BOARD, 0, true, true, true, true, 0, 0)
end

-- identity used by the transposition tables (the namedtuple equality in Python)
---@return string
function Position:key()
    local k = self._key
    if k == nil then
        k = self.board .. self.score .. (self.wc0 and "1" or "0") .. (self.wc1 and "1" or "0")
            .. (self.bc0 and "1" or "0") .. (self.bc1 and "1" or "0") .. "," .. self.ep .. "," .. self.kp
        self._key = k
    end
    return k
end

-- pseudo-legal moves in numbfish's generation order
---@return EngineMove[]
function Position:genMoves()
    local board = self.board
    local ep, kp = self.ep, self.kp
    local moves = {}
    local n = 0
    for i = 0, 119 do
        local pb = byte(board, i + 1)
        if isUpper(pb) then
            local p = sub(board, i + 1, i + 1)
            for _, d in ipairs(DIRECTIONS[p]) do
                local j = i + d
                while true do
                    local qb = byte(board, j + 1)
                    -- stay inside the board, and off friendly pieces
                    if qb == B_SPACE or qb == B_NEWLINE or isUpper(qb) then break end
                    -- pawn move, double move and capture
                    if pb == B_P then
                        if (d == N or d == N + N) and qb ~= B_DOT then break end
                        if d == N + N and (i < A1 + N or byte(board, i + N + 1) ~= B_DOT) then break end
                        if (d == N + W or d == N + E) and qb == B_DOT
                            and j ~= ep and j ~= kp and j ~= kp - 1 and j ~= kp + 1 then break end
                    end
                    -- move it
                    n = n + 1
                    moves[n] = i * 256 + j
                    -- stop crawlers from sliding, and sliding after captures
                    if p == "P" or p == "N" or p == "K" or isLower(qb) then break end
                    -- castling, by sliding the rook next to the king
                    if i == A1 and byte(board, j + E + 1) == B_K and self.wc0 then
                        n = n + 1
                        moves[n] = (j + E) * 256 + (j + W)
                    end
                    if i == H1 and byte(board, j + W + 1) == B_K and self.wc1 then
                        n = n + 1
                        moves[n] = (j + W) * 256 + (j + E)
                    end
                    j = j + d
                end
            end
        end
    end
    return moves
end

-- rotates the board, preserving en passant
---@return NumbfishPosition
function Position:rotate()
    return Position.new(
        swapcase(reverse(self.board)), -self.score,
        self.bc0, self.bc1, self.wc0, self.wc1,
        self.ep ~= 0 and 119 - self.ep or 0,
        self.kp ~= 0 and 119 - self.kp or 0)
end

-- like rotate, but clears ep and kp
---@return NumbfishPosition
function Position:nullmove()
    return Position.new(
        swapcase(reverse(self.board)), -self.score,
        self.bc0, self.bc1, self.wc0, self.wc1, 0, 0)
end

---@param move EngineMove
---@return NumbfishPosition
function Position:move(move)
    local i, j = move // 256, move % 256
    local board = self.board
    local p = charAt(board, i)
    -- copy variables and reset ep and kp
    local wc0, wc1, bc0, bc1, ep, kp = self.wc0, self.wc1, self.bc0, self.bc1, 0, 0
    local score = self.score + self:value(move)
    -- actual move
    board = put(board, j, p)
    board = put(board, i, ".")
    -- castling rights: we move the rook or capture the opponent's
    if i == A1 then wc0 = false end
    if i == H1 then wc1 = false end
    if j == A8 then bc1 = false end
    if j == H8 then bc0 = false end
    -- castling
    if p == "K" then
        wc0, wc1 = false, false
        if math.abs(j - i) == 2 then
            kp = (i + j) // 2
            board = put(board, j < i and A1 or H1, ".")
            board = put(board, kp, "R")
        end
    end
    -- pawn promotion, double move and en passant capture
    if p == "P" then
        if A8 <= j and j <= H8 then
            board = put(board, j, "Q")
        end
        if j - i == 2 * N then
            ep = i + N
        end
        if j == self.ep then
            board = put(board, j + S, ".")
        end
    end
    -- rotate the result so it's ready for the next player
    return Position.new(board, score, wc0, wc1, bc0, bc1, ep, kp):rotate()
end

-- how much the move changes the evaluation for the side to move
---@param move EngineMove
---@return integer
function Position:value(move)
    local i, j = move // 256, move % 256
    local board = self.board
    local p = charAt(board, i)
    local qb = byte(board, j + 1)
    -- actual move
    local pstP = PST[p]
    local score = pstP[j + 1] - pstP[i + 1]
    -- capture
    if isLower(qb) then
        score = score + PST[SWAPCASE[charAt(board, j)]][119 - j + 1]
    end
    -- castling check detection
    if math.abs(j - self.kp) < 2 then
        score = score + PST.K[119 - j + 1]
    end
    -- castling
    if p == "K" and math.abs(i - j) == 2 then
        score = score + PST.R[(i + j) // 2 + 1]
        score = score - PST.R[(j < i and A1 or H1) + 1]
    end
    -- special pawn stuff
    if p == "P" then
        if A8 <= j and j <= H8 then
            score = score + PST.Q[j + 1] - PST.P[j + 1]
        end
        if j == self.ep then
            score = score + PST.P[119 - (j + S) + 1]
        end
    end
    return score
end

------------------------------------------------------------------------------
-- Check detection
------------------------------------------------------------------------------

-- true if the side to move can capture the opponent's king (including the
-- squares a castling king passed through): the previous move was illegal
---@param pos NumbfishPosition
---@return boolean
local function isDead(pos)
    for _, m in ipairs(pos:genMoves()) do
        if pos:value(m) >= MATE_LOWER then return true end
    end
    return false
end
NF.canKillKing = isDead

------------------------------------------------------------------------------
-- Square names and moves in coordinate notation
------------------------------------------------------------------------------

-- "e4" -> square index, from white's point of view
---@param name SquareName
---@return integer square
function NF.parseSquare(name)
    local file = byte(name, 1) - byte("a")
    local rank = byte(name, 2) - byte("1")
    return A1 + file - 10 * rank
end

-- square index -> "e4", from white's point of view
---@param i integer
---@return SquareName
function NF.renderSquare(i)
    local rank = (i - A1) // 10
    local file = (i - A1) % 10
    return string.char(file + byte("a")) .. tostring(-rank + 1)
end

---@param move EngineMove
---@return integer
function NF.moveFrom(move) return move // 256 end
---@param move EngineMove
---@return integer
function NF.moveTo(move) return move % 256 end
---@param from integer
---@param to integer
---@return EngineMove
function NF.makeMove(from, to) return from * 256 + to end

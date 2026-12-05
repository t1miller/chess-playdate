-- NumbfishGame: the rules of chess on top of the Numbfish engine.
--
-- Numbfish itself only knows pseudo-legal moves and "capture the king".
-- A Game keeps the position history and adds what a chess game needs:
-- legal moves, check, checkmate and stalemate, the fifty-move rule,
-- threefold repetition, insufficient material, under-promotion, standard
-- algebraic notation (SAN), undo, and saving as a list of moves.
--
-- Moves are given and returned in coordinate notation from white's point
-- of view: "e2e4", "e1g1" (castling), "a7a8n" (promote to a knight).
--
-- Load after Numbfish.lua and NumbfishNotation.lua. Plain Lua 5.4.
-- Licensed under the GNU GPL v3 (see LICENSE).

local NF = Numbfish
local A8, H8 = NF.A8, NF.H8
local PST = NF.PST
local sub, byte = string.sub, string.byte
local canKillKing = NF.canKillKing

---What a move did, returned by NumbfishGame:play.
---@class MoveInfo
---@field uci Uci
---@field san string standard algebraic notation, e.g. "Nf3", "exd5+", "O-O"
---@field piece string the moving piece, uppercase
---@field captured boolean
---@field castled boolean
---@field promoted boolean
---@field enPassant boolean
---@field check boolean

---@class GameState
---@field pos NumbfishPosition
---@field halfmoveClock integer
---@field fullmoveNumber integer
---@field key string repetition key
---@field legal Uci[]? this position's legal moves, once worked out
---@field legalFrom table<SquareName, SquareName[]>? legal targets by from-square

---@class SavedNumbfishGame
---@field startFen string
---@field moves Uci[]

---The rules of a chess game (legal moves, status, notation, undo, saving).
---@class NumbfishGame
---@field startFen string
---@field states GameState[] one per position, the current one last
---@field moves Uci[]
---@field sanMoves string[]
---@field moveInfo MoveInfo[]
local Game = {}
Game.__index = Game
NF.Game = Game

NF.STATUS = {
    PLAYING = "playing",
    CHECKMATE = "checkmate",            -- the side to move has been mated
    STALEMATE = "stalemate",
    FIFTY_MOVES = "fifty_moves",
    REPETITION = "repetition",          -- threefold repetition
    INSUFFICIENT_MATERIAL = "insufficient_material",
}

local PROMOTION_PIECES = { q = "Q", r = "R", b = "B", n = "N" }

local function pieceAt(pos, i)
    return sub(pos.board, i + 1, i + 1)
end

-- true if the side to move is in check
local function inCheck(pos)
    return canKillKing(pos:nullmove())
end

-- the position after a pseudo-legal move, or nil if it leaves the mover in check
local function legalResult(pos, move)
    local nextPos = pos:move(move)
    if canKillKing(nextPos) then
        return nil
    end
    return nextPos
end

local function hasLegalMove(pos)
    for _, m in ipairs(pos:genMoves()) do
        if legalResult(pos, m) then
            return true
        end
    end
    return false
end

-- Replace numbfish's automatic queen with another piece. nextPos is the
-- rotated position after the promotion move to square j.
local function underPromote(nextPos, j, letter)
    local piece = PROMOTION_PIECES[letter]
    if piece == nil or piece == "Q" then
        return nextPos
    end
    local sq = 119 - j
    local board = sub(nextPos.board, 1, sq) .. piece:lower() .. sub(nextPos.board, sq + 2)
    -- the mover gained PST[piece] instead of PST.Q; scores are from the
    -- opponent's side after rotation, so subtract the difference
    local diff = PST[piece][j + 1] - PST.Q[j + 1]
    return NF.Position.new(board, nextPos.score - diff,
        nextPos.wc0, nextPos.wc1, nextPos.bc0, nextPos.bc1, nextPos.ep, nextPos.kp)
end

-- the en passant square if a legal en passant capture exists, else 0
local function legalEnPassantSquare(pos)
    if pos.ep ~= 0 then
        for _, m in ipairs(pos:genMoves()) do
            if NF.moveTo(m) == pos.ep and pieceAt(pos, NF.moveFrom(m)) == "P" and legalResult(pos, m) then
                return pos.ep
            end
        end
    end
    return 0
end

-- a key identifying the position for repetition: placement, side to move,
-- castling rights, and the en passant square only if a capture there is legal
local function repetitionKey(pos)
    local ep = legalEnPassantSquare(pos)
    return pos.board .. (pos.wc0 and "1" or "0") .. (pos.wc1 and "1" or "0")
        .. (pos.bc0 and "1" or "0") .. (pos.bc1 and "1" or "0") .. ep
end

-- Start a game from a FEN (defaults to the standard starting position).
---@param fen string? defaults to the standard start
---@return NumbfishGame
function Game.new(fen)
    fen = fen or NF.FEN_INITIAL
    local self = setmetatable({}, Game)
    self.startFen = fen
    local fields = {}
    for f in fen:gmatch("%S+") do fields[#fields + 1] = f end
    local pos = NF.parseFEN(fen)
    -- one entry per position; entry k is the position after k-1 moves
    self.states = { {
        pos = pos,
        halfmoveClock = tonumber(fields[5]) or 0,
        fullmoveNumber = tonumber(fields[6]) or 1,
        key = repetitionKey(pos),
    } }
    self.moves = {}      -- coordinate notation of each move played
    self.sanMoves = {}   -- the same moves in SAN
    self.moveInfo = {}   -- what each move did (see play)
    return self
end

---@return NumbfishPosition
function Game:position()
    return self.states[#self.states].pos
end

-- NF.WHITE ("w") or NF.BLACK ("b")
---@return "w"|"b"
function Game:sideToMove()
    return NF.colorOf(self:position())
end

-- FEN of the current position. Like python-chess, the en passant square
-- is only written when an en passant capture is legal.
---@return string
function Game:fen()
    local s = self.states[#self.states]
    local pos = s.pos
    if pos.ep ~= 0 and legalEnPassantSquare(pos) == 0 then
        pos = NF.Position.new(pos.board, pos.score, pos.wc0, pos.wc1, pos.bc0, pos.bc1, 0, pos.kp)
    end
    return NF.renderFEN(pos, s.halfmoveClock, s.fullmoveNumber)
end

-- the board from white's point of view, as 8 lines of 8 characters each
-- followed by "\n", rank 8 first ("." for empty squares)
---@return BoardString
function Game:board()
    local pos = self:position()
    if NF.colorOf(pos) == NF.BLACK then
        pos = pos:rotate()
    end
    local rows = {}
    for row in pos.board:gmatch("%S+") do rows[#rows + 1] = row end
    return table.concat(rows, "\n") .. "\n"
end

---@return boolean
function Game:isInCheck()
    return inCheck(self:position())
end

-- An optional faster source of legal moves (the C engine, see
-- ChessGame): fn(startFen, "e2e4 e7e5 ...") -> "g1f3 b1c3 ..." or nil.
-- Must give the same moves as the Lua generator below, which is used when
-- it isn't set (desktop tests) or returns nil.
---@type (fun(fen: string, moves: string): string?)?
NF.fastLegalMoves = nil

-- the legal moves of the current position, worked out once per position
-- (the list is cached on the state, so callers mustn't change it)
---@param self NumbfishGame
---@return Uci[]
local function currentLegalMoves(self)
    local s = self.states[#self.states]
    if s.legal then
        return s.legal
    end
    local result = {}
    local fast = NF.fastLegalMoves and NF.fastLegalMoves(self.startFen, table.concat(self.moves, " "))
    if fast then
        for uci in fast:gmatch("%S+") do
            result[#result + 1] = uci
        end
    else
        local pos = s.pos
        for _, m in ipairs(pos:genMoves()) do
            if legalResult(pos, m) then
                result[#result + 1] = NF.moveToUci(pos, m)
            end
        end
    end
    s.legal = result
    return result
end

-- legal moves in coordinate notation; promotions are listed once, as a
-- queen ("a7a8q"); play() also accepts "a7a8r", "a7a8b" and "a7a8n".
-- A new list each call (the cached one stays as it is).
---@return Uci[]
function Game:legalMoves()
    local list = currentLegalMoves(self)
    return table.move(list, 1, #list, 1, {})
end

-- legal destination squares ("e4") for the piece on a square ("e2")
---@param fromSquare SquareName
---@return SquareName[]
function Game:legalTargets(fromSquare)
    local s = self.states[#self.states]
    if s.legalFrom == nil then
        local byFrom = {}
        for _, uci in ipairs(currentLegalMoves(self)) do
            local from = sub(uci, 1, 2)
            local targets = byFrom[from]
            if targets == nil then
                targets = {}
                byFrom[from] = targets
            end
            targets[#targets + 1] = sub(uci, 3, 4)
        end
        s.legalFrom = byFrom
    end
    local targets = s.legalFrom[fromSquare]
    return targets and table.move(targets, 1, #targets, 1, {}) or {}
end

-- squares of the side to move's pieces that have a legal move, in the
-- order their first move is generated
---@return SquareName[]
function Game:movablePieces()
    local seen, squares = {}, {}
    for _, uci in ipairs(currentLegalMoves(self)) do
        local from = sub(uci, 1, 2)
        if not seen[from] then
            seen[from] = true
            squares[#squares + 1] = from
        end
    end
    return squares
end

-- the engine move matching a coordinate-notation move, if pseudo-legal
local function findMove(pos, uci)
    local want = NF.uciToMove(pos, uci)
    for _, m in ipairs(pos:genMoves()) do
        if m == want then
            return m
        end
    end
    return nil
end

-- Is the move (any promotion letter) in the position's legal moves? nil
-- if they haven't been worked out (and there's no fast source to do it
-- quickly): then the caller checks the slow way.
---@param self NumbfishGame
---@param uci Uci
---@return boolean?
local function isKnownLegal(self, uci)
    local s = self.states[#self.states]
    if s.legal == nil and NF.fastLegalMoves == nil then
        return nil
    end
    local fromTo = sub(uci, 1, 4)
    for _, legal in ipairs(currentLegalMoves(self)) do
        if sub(legal, 1, 4) == fromTo then
            return true
        end
    end
    return false
end

local function isInsufficientMaterial(board)
    -- quick answer for most of a game: a pawn, rook or queen is enough
    if board:find("[PRQprq]") then
        return false
    end
    local minors, bishopsOnLight, bishopsOnDark = 0, 0, 0
    for i = 0, 119 do
        local p = sub(board, i + 1, i + 1)
        local u = p:upper()
        if u == "P" or u == "R" or u == "Q" then
            return false
        elseif u == "N" then
            minors = minors + 1
        elseif u == "B" then
            minors = minors + 1
            -- square colour is the same whichever way the board is rotated
            if ((i // 10) + (i % 10)) % 2 == 0 then
                bishopsOnLight = bishopsOnLight + 1
            else
                bishopsOnDark = bishopsOnDark + 1
            end
        end
    end
    if minors <= 1 then
        return true
    end
    -- only bishops, all on squares of one colour
    local bishops = bishopsOnLight + bishopsOnDark
    return bishops == minors and (bishopsOnLight == 0 or bishopsOnDark == 0)
end

---@return string one of NF.STATUS
function Game:status()
    local s = self.states[#self.states]
    -- with a fast source, the full list costs less than Lua's search for
    -- one legal move, and the next turn needs it anyway
    local noMoves
    if s.legal or NF.fastLegalMoves then
        noMoves = #currentLegalMoves(self) == 0
    else
        noMoves = not hasLegalMove(s.pos)
    end
    if noMoves then
        return inCheck(s.pos) and NF.STATUS.CHECKMATE or NF.STATUS.STALEMATE
    end
    if s.halfmoveClock >= 100 then
        return NF.STATUS.FIFTY_MOVES
    end
    local seen = 0
    for _, other in ipairs(self.states) do
        if other.key == s.key then seen = seen + 1 end
    end
    if seen >= 3 then
        return NF.STATUS.REPETITION
    end
    if isInsufficientMaterial(s.pos.board) then
        return NF.STATUS.INSUFFICIENT_MATERIAL
    end
    return NF.STATUS.PLAYING
end

---@return boolean
function Game:isOver()
    return self:status() ~= NF.STATUS.PLAYING
end

-- SAN for a legal move from pos (without check/mate suffix)
local function sanWithoutSuffix(pos, m, promoLetter)
    local i, j = NF.moveFrom(m), NF.moveTo(m)
    local p = pieceAt(pos, i)
    local black = NF.colorOf(pos) == NF.BLACK
    local function square(sq)
        return NF.renderSquare(black and 119 - sq or sq)
    end
    if p == "K" and math.abs(j - i) == 2 then
        -- a king moving east (towards higher numbers) castles king side
        -- for white; the board is mirrored for black
        local kingSide = (j > i) ~= black
        return kingSide and "O-O" or "O-O-O"
    end
    local capture = pieceAt(pos, j):match("%l") ~= nil or (p == "P" and j == pos.ep)
    local dest = square(j)
    if p == "P" then
        local s = capture and (sub(square(i), 1, 1) .. "x" .. dest) or dest
        if A8 <= j and j <= H8 then
            s = s .. "=" .. (PROMOTION_PIECES[promoLetter or "q"] or "Q")
        end
        return s
    end
    -- disambiguate between identical pieces that can reach the same square
    local sameFile, sameRank, others = false, false, false
    for _, other in ipairs(pos:genMoves()) do
        local oi = NF.moveFrom(other)
        if other ~= m and NF.moveTo(other) == j and oi ~= i and pieceAt(pos, oi) == p
            and legalResult(pos, other) then
            others = true
            if oi % 10 == i % 10 then sameFile = true end
            if oi // 10 == i // 10 then sameRank = true end
        end
    end
    local from = square(i)
    local disambiguation = ""
    if others then
        if not sameFile then
            disambiguation = sub(from, 1, 1)
        elseif not sameRank then
            disambiguation = sub(from, 2, 2)
        else
            disambiguation = from
        end
    end
    return p .. disambiguation .. (capture and "x" or "") .. dest
end

NF.MOVE_CHECK = {
    LEGAL = "legal",
    ILLEGAL = "illegal",                       -- the piece can't move like that
    LEAVES_KING_IN_CHECK = "leaves_king_in_check",
}

-- whether a move (coordinate notation) is legal, and if not, why
---@param uci Uci
---@return string one of NF.MOVE_CHECK
function Game:checkMove(uci)
    if isKnownLegal(self, uci) then
        return NF.MOVE_CHECK.LEGAL
    end
    -- illegal (or not known): find out why
    local pos = self:position()
    local m = findMove(pos, uci)
    if m == nil then
        return NF.MOVE_CHECK.ILLEGAL
    end
    if legalResult(pos, m) == nil then
        return NF.MOVE_CHECK.LEAVES_KING_IN_CHECK
    end
    return NF.MOVE_CHECK.LEGAL
end

--[[ Play a move given in coordinate notation. Returns nil if it isn't
legal, otherwise a table describing it:
    { uci, san, captured, castled, promoted, enPassant, check, piece }
piece is the moving piece as an uppercase letter. ]]
---@param uci Uci
---@return MoveInfo?
function Game:play(uci)
    local s = self.states[#self.states]
    local pos = s.pos
    local m, nextPos
    local known = isKnownLegal(self, uci)
    if known then
        -- in the legal list: no need to look for a king left hanging
        m = NF.uciToMove(pos, uci)
        nextPos = pos:move(m)
    elseif known == false then
        return nil
    else
        m = findMove(pos, uci)
        nextPos = m and legalResult(pos, m)
    end
    if m == nil or nextPos == nil then
        return nil
    end
    local i, j = NF.moveFrom(m), NF.moveTo(m)
    local p = pieceAt(pos, i)
    local promoted = p == "P" and A8 <= j and j <= H8
    local promoLetter = promoted and (sub(uci, 5, 5) ~= "" and sub(uci, 5, 5) or "q") or nil
    if promoted then
        nextPos = underPromote(nextPos, j, promoLetter)
    end
    local enPassant = p == "P" and j == pos.ep and pos.ep ~= 0
    local captured = pieceAt(pos, j):match("%l") ~= nil or enPassant
    local check = inCheck(nextPos)

    local san = sanWithoutSuffix(pos, m, promoLetter)
    local mate = check and not hasLegalMove(nextPos)
    san = san .. (mate and "#" or (check and "+" or ""))

    local black = NF.colorOf(pos) == NF.BLACK
    local canonicalUci = NF.moveToUci(pos, m):sub(1, 4) .. (promoted and promoLetter or "")
    self.states[#self.states + 1] = {
        pos = nextPos,
        halfmoveClock = (p == "P" or captured) and 0 or s.halfmoveClock + 1,
        fullmoveNumber = s.fullmoveNumber + (black and 1 or 0),
        key = repetitionKey(nextPos),
    }
    local info = {
        uci = canonicalUci,
        san = san,
        piece = p,
        captured = captured,
        castled = p == "K" and math.abs(j - i) == 2,
        promoted = promoted,
        enPassant = enPassant,
        check = check,
    }
    self.moves[#self.moves + 1] = canonicalUci
    self.sanMoves[#self.sanMoves + 1] = san
    self.moveInfo[#self.moveInfo + 1] = info
    return info
end

-- take back the last move; returns false if there is none
---@return boolean
function Game:undo()
    if #self.moves == 0 then
        return false
    end
    table.remove(self.states)
    table.remove(self.moves)
    table.remove(self.sanMoves)
    table.remove(self.moveInfo)
    return true
end

---@return integer
function Game:moveCount()
    return #self.moves
end

-- the fullmove number of the position to move ("1" for white's first move)
---@return integer
function Game:fullmoveNumber()
    return self.states[#self.states].fullmoveNumber
end

-- a plain table that can be written to disk and restored with fromSavedTable
---@return SavedNumbfishGame
function Game:toSavedTable()
    local moves = {}
    for k, uci in ipairs(self.moves) do moves[k] = uci end
    return { startFen = self.startFen, moves = moves }
end

-- rebuild a game by replaying its moves; nil if the data is invalid
---@param data any
---@return NumbfishGame?
function Game.fromSavedTable(data)
    if type(data) ~= "table" or type(data.moves) ~= "table" then
        return nil
    end
    local ok, game = pcall(Game.new, data.startFen)
    if not ok then
        return nil
    end
    for _, uci in ipairs(data.moves) do
        if type(uci) ~= "string" or game:play(uci) == nil then
            return nil
        end
    end
    return game
end

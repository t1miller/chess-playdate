-- FEN and coordinate-notation helpers for Numbfish (port of the parts of
-- numbfish's tools.py the game needs). Load after Numbfish.lua.
--
-- Licensed under the GNU GPL v3 (see LICENSE). Plain Lua 5.4.

local NF = Numbfish
local A1, A8, H8 = NF.A1, NF.A8, NF.H8
local PST = NF.PST
local sub, byte = string.sub, string.byte

NF.WHITE, NF.BLACK = "w", "b"
NF.FEN_INITIAL = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"

-- Numbfish positions don't store the color to move, but a rotated board
-- starts with "\n" where an unrotated one starts with " ".
---@param pos NumbfishPosition
---@return "w"|"b"
function NF.colorOf(pos)
    return sub(pos.board, 1, 1) == "\n" and NF.BLACK or NF.WHITE
end

-- Parses the board, color, castling and en passant fields of a FEN.
-- (Move counters are the game's business; see NumbfishGame.lua.)
---@param fen string
---@return NumbfishPosition
function NF.parseFEN(fen)
    local boardField, color, castling, enpas = fen:match("^(%S+)%s+(%S+)%s+(%S+)%s+(%S+)")
    assert(boardField, "bad FEN: " .. tostring(fen))
    boardField = boardField:gsub("%d", function(d) return string.rep(".", tonumber(d) --[[@as integer]]) end)
    local rows = {}
    for row in boardField:gmatch("[^/]+") do rows[#rows + 1] = row end
    assert(#rows == 8, "bad FEN board: " .. fen)
    local chars = {}
    local flat = string.rep(" ", 21) .. table.concat(rows, "  ") .. string.rep(" ", 21)
    assert(#flat == 120, "bad FEN board: " .. fen)
    for i = 1, 120 do chars[i] = sub(flat, i, i) end
    for i = 10, 120, 10 do chars[i] = "\n" end
    local board = table.concat(chars)

    local score = 0
    for i = 0, 119 do
        local p = sub(board, i + 1, i + 1)
        if p:match("%u") then
            score = score + PST[p][i + 1]
        elseif p:match("%l") then
            score = score - PST[p:upper()][119 - i + 1]
        end
    end
    local wc0, wc1 = castling:find("Q", 1, true) ~= nil, castling:find("K", 1, true) ~= nil
    local bc0, bc1 = castling:find("k", 1, true) ~= nil, castling:find("q", 1, true) ~= nil
    local ep = enpas ~= "-" and NF.parseSquare(enpas) or 0
    local pos = NF.Position.new(board, score, wc0, wc1, bc0, bc1, ep, 0)
    if color == "w" then
        return pos
    end
    return pos:rotate()
end

-- FEN for a position; halfmove and fullmove counters default to 0 and 1
---@param pos NumbfishPosition
---@param halfmoveClock integer?
---@param fullmoveNumber integer?
---@return string
function NF.renderFEN(pos, halfmoveClock, fullmoveNumber)
    local color = NF.colorOf(pos)
    if color == NF.BLACK then
        pos = pos:rotate()
    end
    local rows = {}
    for row in pos.board:gmatch("%S+") do rows[#rows + 1] = row end
    local boardField = table.concat(rows, "/"):gsub("%.+", function(dots) return tostring(#dots) end)
    local castling = (pos.wc1 and "K" or "") .. (pos.wc0 and "Q" or "")
        .. (pos.bc0 and "k" or "") .. (pos.bc1 and "q" or "")
    if castling == "" then castling = "-" end
    local epByte = byte(pos.board, pos.ep + 1)
    local ep = (epByte ~= byte(" ") and epByte ~= byte("\n")) and NF.renderSquare(pos.ep) or "-"
    return table.concat({ boardField, color, castling, ep,
        tostring(halfmoveClock or 0), tostring(fullmoveNumber or 1) }, " ")
end

-- move in coordinate notation ("e2e4", "a7a8q"), from the board's actual
-- orientation. Numbfish always promotes to a queen.
---@param pos NumbfishPosition
---@param move EngineMove
---@return Uci
function NF.moveToUci(pos, move)
    local i, j = NF.moveFrom(move), NF.moveTo(move)
    local promo = (A8 <= j and j <= H8 and sub(pos.board, i + 1, i + 1) == "P") and "q" or ""
    if NF.colorOf(pos) == NF.BLACK then
        i, j = 119 - i, 119 - j
    end
    return NF.renderSquare(i) .. NF.renderSquare(j) .. promo
end

-- "e2e4" (any promotion suffix is ignored here) -> move for pos
---@param pos NumbfishPosition
---@param uci Uci
---@return EngineMove
function NF.uciToMove(pos, uci)
    local i, j = NF.parseSquare(sub(uci, 1, 2)), NF.parseSquare(sub(uci, 3, 4))
    if NF.colorOf(pos) == NF.BLACK then
        i, j = 119 - i, 119 - j
    end
    return NF.makeMove(i, j)
end

-- GameHistory: the single record of a game's positions and moves, plus
-- which position is currently shown (viewIndex). The board, move list and
-- captured-pieces views all draw from it.
--
-- Position i is the board after i half-moves, so position 0 is the start
-- and there is always one more position than moves. Boards are absolute
-- board strings (see game/Board.lua); moves are
-- {fromFile, fromRank, toFile, toRank}; text is the move as shown in the
-- move list (e.g. "1.e2-e4").
--
-- Plain Lua (no Playdate APIs) so it can be unit tested.

GameHistory = {}
GameHistory.__index = GameHistory

local SAVE_VERSION <const> = 1

function GameHistory.new(startBoard)
    local self = setmetatable({}, GameHistory)
    self:reset(startBoard)
    return self
end

function GameHistory:reset(startBoard)
    self.boards = { startBoard }
    self.moves = {}
    self.viewIndex = 0
end

-- record a move; the view jumps to the new position
function GameHistory:push(move, boardAfter, text)
    table.insert(self.moves, { move = move, text = text })
    table.insert(self.boards, boardAfter)
    self.viewIndex = #self.moves
end

-- remove up to count moves from the end; the view jumps to the new end.
-- Returns how many moves were removed.
function GameHistory:pop(count)
    local removed = 0
    while removed < count and #self.moves > 0 do
        table.remove(self.moves)
        table.remove(self.boards)
        removed = removed + 1
    end
    self.viewIndex = #self.moves
    return removed
end

-- number of half-moves played
function GameHistory:length()
    return #self.moves
end

function GameHistory:getViewIndex()
    return self.viewIndex
end

function GameHistory:isViewingLatest()
    return self.viewIndex == #self.moves
end

-- show the latest position; returns true if the view changed
function GameHistory:viewLatest()
    local changed = self.viewIndex ~= #self.moves
    self.viewIndex = #self.moves
    return changed
end

-- move the view by delta half-moves (clamped); returns true if it changed
function GameHistory:step(delta)
    local index = math.max(0, math.min(#self.moves, self.viewIndex + delta))
    if index == self.viewIndex then
        return false
    end
    self.viewIndex = index
    return true
end

function GameHistory:getViewedBoard()
    return self.boards[self.viewIndex + 1]
end

function GameHistory:getLatestBoard()
    return self.boards[#self.boards]
end

-- the move that led to position i (i >= 1), or nil
function GameHistory:getMove(i)
    local entry = self.moves[i]
    return entry and entry.move or nil
end

-- move texts paired by full move, oldest first: {{white, black}, {white}}
function GameHistory:getMoveRows()
    local rows = {}
    for i, entry in ipairs(self.moves) do
        if i % 2 == 1 then
            table.insert(rows, { entry.text })
        else
            table.insert(rows[#rows], entry.text)
        end
    end
    return rows
end

function GameHistory:toSavedTable()
    return {
        version = SAVE_VERSION,
        boards = self.boards,
        moves = self.moves,
    }
end

-- returns a GameHistory, or nil if data isn't a saved history
function GameHistory.fromSavedTable(data)
    if type(data) ~= "table" or data.version ~= SAVE_VERSION
        or type(data.boards) ~= "table" or type(data.moves) ~= "table"
        or #data.boards ~= #data.moves + 1 then
        return nil
    end
    local self = setmetatable({}, GameHistory)
    self.boards = data.boards
    self.moves = data.moves
    self.viewIndex = #self.moves
    return self
end

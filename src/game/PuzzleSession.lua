-- PuzzleSession: one chess puzzle being solved. Plain Lua (no Playdate
-- calls), so tests/unit can run it.
--
-- Puzzles come from the Lichess puzzle database (see tools/make_puzzles.py),
-- one per line in src/puzzles/<level>.txt:
--
--     id;fen;moves;rating
--
-- `moves` are UCI moves. The first is the opponent's move that sets up the
-- puzzle; after it the player and the opponent take turns, and the puzzle
-- ends with the player's move. As on Lichess, any move that gives
-- checkmate also solves it.
--
-- The session only knows the solution: the caller plays the moves on the
-- board and tells it what the player played.


---@class Puzzle
---@field id string Lichess puzzle id
---@field fen string the position before the setup move
---@field moves Uci[] setup move, then the solution
---@field rating integer

---@alias PuzzleCheck "correct"|"solved"|"wrong"

---@class PuzzleSession
---@field puzzle Puzzle
---@field ply integer index in puzzle.moves of the next move to be played
---@field mistakes integer wrong moves so far
---@field helped boolean a hint was shown
PuzzleSession = {}
PuzzleSession.__index = PuzzleSession

-- a line of a puzzle file; nil if it isn't one
---@param line string
---@return Puzzle?
function PuzzleSession.parse(line)
    local id, fen, moves, rating = line:match("^([^;]+);([^;]+);([^;]+);(%d+)%s*$")
    if id == nil then
        return nil
    end
    local list = {}
    for m in moves:gmatch("%S+") do
        list[#list + 1] = m
    end
    if #list < 2 or #list % 2 ~= 0 then
        return nil
    end
    return { id = id, fen = fen, moves = list, rating = math.tointeger(tonumber(rating)) }
end

---@param puzzle Puzzle
---@return PuzzleSession
function PuzzleSession.new(puzzle)
    local self = setmetatable({}, PuzzleSession)
    self.puzzle = puzzle
    self.ply = 1
    self.mistakes = 0
    self.helped = false
    return self
end

-- the player's side: the side that does NOT move first in the FEN, since
-- the opponent plays the setup move
---@return boolean
function PuzzleSession:isSolverWhite()
    return self.puzzle.fen:match("^%S+ (%a)") == "b"
end

-- the next move, if the opponent plays it (the setup move or a reply);
-- nil when it's the player's turn or the puzzle is over
---@return Uci?
function PuzzleSession:opponentMove()
    if self.ply % 2 == 1 and self.ply <= #self.puzzle.moves then
        return self.puzzle.moves[self.ply]
    end
    return nil
end

-- the opponent's move was played on the board
function PuzzleSession:opponentMoved()
    assert(self:opponentMove() ~= nil, "not the opponent's move")
    self.ply = self.ply + 1
end

---@return boolean
function PuzzleSession:isSolversTurn()
    return self.ply % 2 == 0 and self.ply <= #self.puzzle.moves
end

---@return boolean
function PuzzleSession:isSolved()
    return self.ply > #self.puzzle.moves
end

-- the move the player should play now (nil if it isn't their turn)
---@return Uci?
function PuzzleSession:expectedMove()
    if self:isSolversTurn() then
        return self.puzzle.moves[self.ply]
    end
    return nil
end

-- Check the player's move. uci is as the rules played it (a promotion has
-- its letter); givesMate is true if it checkmated. A wrong move is counted
-- and doesn't advance: the caller takes it back.
---@param uci Uci
---@param givesMate boolean
---@return PuzzleCheck
function PuzzleSession:check(uci, givesMate)
    local expected = self:expectedMove()
    assert(expected ~= nil, "not the player's move")
    if uci == expected or givesMate then
        if givesMate then
            -- mate ends it, even a different mate from the solution's
            self.ply = #self.puzzle.moves + 1
        else
            self.ply = self.ply + 1
        end
        return self:isSolved() and "solved" or "correct"
    end
    self.mistakes = self.mistakes + 1
    return "wrong"
end

-- the solution's next move, for a hint; the puzzle then counts as helped
---@return Uci?
function PuzzleSession:hint()
    local move = self:expectedMove()
    if move then
        self.helped = true
    end
    return move
end

-- solved without a mistake or a hint
---@return boolean
function PuzzleSession:isClean()
    return self.mistakes == 0 and not self.helped
end

-- how many moves the player makes in this puzzle
---@return integer
function PuzzleSession:solverMoveCount()
    return #self.puzzle.moves // 2
end

-- PuzzleMode: plays puzzles on the game's board. While a PuzzleMode is
-- active (ChessViewModel.puzzle), the opponent's moves come from the
-- puzzle instead of the engine, B gives the puzzle's next move as a hint,
-- and the vs-computer game's save is left alone.
--
-- A puzzle goes:
--   1. the position appears, then the opponent's setup move slides in
--   2. the player moves. A wrong move is taken back ("Not the best move")
--      and they try again; a right one gets the opponent's reply, until
--   3. the last move (or any checkmate): "Solved!", then the next puzzle.

import "CoreLibs/object"
import "CoreLibs/timer"

import 'game/PuzzleSession'
import 'game/PuzzleBook'
import 'ui/PuzzleInfo'
import 'ui/Dialog'
import 'helper/SoundHelper'
import 'debug/DebugLog'

-- pause before the setup move, so the player sees the position first
local SETUP_DELAY_MS <const> = 600
-- after a right move: the player's piece lands, then the reply
local REPLY_DELAY_MS <const> = 500
-- after a wrong move: long enough to see it, then it's taken back
local TAKE_BACK_DELAY_MS <const> = 700

---@class PuzzleMode
---@field vm ChessViewModel
---@field book PuzzleBook
---@field info PuzzleInfo
---@field session PuzzleSession?
---@field level PuzzleLevel
---@field index integer the puzzle's number in its level
---@field recorded boolean the result is saved (solved), so skipping won't count it again
---@field gameNumber integer the view model's gameNumber when this puzzle started
---@field solvedDialog Dialog?

class('PuzzleMode').extends()

---@param vm ChessViewModel
---@param book PuzzleBook
function PuzzleMode:init(vm, book)
    PuzzleMode.super.init(self)
    self.vm = vm
    self.book = book
    -- under the move list, above the captured pieces
    self.info = PuzzleInfo(256, 158)
    self.session = nil
    self.level = book:currentLevel()
    self.index = 1
    self.recorded = false
    self.gameNumber = 0
    self.solvedDialog = nil
end

---@param color boolean white?
---@return string
local function sideName(color)
    return color and "White" or "Black"
end

-- a delayed action still belongs to the puzzle on the board
---@param gameNumber integer
---@return boolean
function PuzzleMode:isCurrent(gameNumber)
    return self.vm.puzzle == self and self.vm.gameNumber == gameNumber
end

-- start a level's next puzzle (or puzzle `index`)
---@param level PuzzleLevel
---@param index integer?
---@return boolean started
function PuzzleMode:start(level, index)
    local vm = self.vm
    index = index or self.book:nextIndex(level)
    local puzzle = self.book:get(level, index)
    if puzzle == nil then
        vm.toast:show("No puzzles found.", 60)
        return false
    end
    self:dismissDialog()
    self.level, self.index = level, index
    self.book:setCurrent(level, true)
    self.session = PuzzleSession.new(puzzle)
    self.recorded = false
    DebugLog.add("puzzle %s #%d (%s, rating %d)", level, index, puzzle.id, puzzle.rating)

    -- anything delayed from the last game or puzzle is now stale
    vm.gameNumber += 1
    vm.computerStartPending = false
    self.gameNumber = vm.gameNumber

    local white = self.session:isSolverWhite()
    vm.chessGame:startPuzzle(puzzle.fen, white)
    if vm.isUserWhite ~= white then
        vm.isUserWhite = white
        vm:changeColor()
    end
    vm.boardGrid:clear()
    vm.capturedPieces:clear()
    vm.moveGrid:clear()
    vm:stopThinkingView()
    vm.coachNote:hide()
    vm.history:reset(vm.chessGame:getBoard())
    vm:refreshViews()
    self.info:add()
    self:updateInfo("Get ready...")

    local gameNumber = self.gameNumber
    playdate.timer.performAfterDelay(SETUP_DELAY_MS, function()
        if not self:isCurrent(gameNumber) then return end
        self:playOpponentMove()
        if self.session and self.session:isSolversTurn() then
            vm.toast:show("Find the best move for " .. sideName(white) .. ".", 60)
        end
    end)
    return true
end

-- the opponent's scripted move (the setup move or a reply)
function PuzzleMode:playOpponentMove()
    local vm, session = self.vm, self.session
    local uci = session and session:opponentMove()
    if session == nil or uci == nil then return end
    if not vm.chessGame:playOpponentMove(uci) then
        -- shouldn't happen (tests replay every puzzle), but don't get stuck
        vm.toast:show("This puzzle is broken. Skipping it.", 60)
        self:next()
        return
    end
    session:opponentMoved()
    if vm.history:viewLatest() then
        vm:refreshViews()
    end
    vm:addMoveToHistory(vm.chessGame:getComputersMove())
    playSoundForGame(vm.chessGame)
    self:updateInfo(sideName(vm.isUserWhite) .. " to move")
end

-- the player just made a move on the board (ChessViewModel:getUsersMove)
function PuzzleMode:onUserMoved()
    local vm, session = self.vm, self.session
    if session == nil or not session:isSolversTurn() then return end
    local game = vm.chessGame
    local result = session:check(game:getLastUci() or "", game:getStatus() == GAME_STATUS.USER_WON)
    DebugLog.add("puzzle move %s: %s", tostring(game:getLastUci()), result)
    local gameNumber = self.gameNumber
    if result == "wrong" then
        self:updateInfo("Not the best move.")
        playdate.timer.performAfterDelay(TAKE_BACK_DELAY_MS, function()
            if not self:isCurrent(gameNumber) then return end
            vm:takeBackMoves(1)
            vm.toast:show("Not the best move. Try again.", 50)
            self:updateInfo(sideName(vm.isUserWhite) .. " to move")
        end)
    elseif result == "correct" then
        self:updateInfo("Best move! Keep going.")
        playdate.timer.performAfterDelay(REPLY_DELAY_MS, function()
            if not self:isCurrent(gameNumber) then return end
            self:playOpponentMove()
        end)
    else
        self:solved()
    end
end

function PuzzleMode:solved()
    local session = assert(self.session)
    local finishedLevel = false
    if not self.recorded then
        finishedLevel = self.book:finish(self.level, self.index, true, session:isClean())
        self.recorded = true
    end
    self:updateInfo(session:isClean() and "Solved on the first try!" or "Solved!")
    local gameNumber = self.gameNumber
    -- let the last move land first
    playdate.timer.performAfterDelay(REPLY_DELAY_MS, function()
        if not self:isCurrent(gameNumber) then return end
        self:showSolvedDialog(finishedLevel)
    end)
end

-- "Solved!" with Ⓐ next puzzle, Ⓑ stay and look at the board
---@param finishedLevel boolean?
function PuzzleMode:showSolvedDialog(finishedLevel)
    local session = self.session
    if session == nil then return end
    self:dismissDialog()
    local description
    if finishedLevel then
        description = "Level complete!"
    elseif session:isClean() then
        description = "First try"
    elseif session.helped then
        description = "With a hint"
    else
        description = session.mistakes == 1 and "After 1 miss" or ("After " .. session.mistakes .. " misses")
    end
    local dialog = Dialog(200, 120, nil, nil, "Solved!", description, "Ⓐ Next Puzzle\nⒷ Look at Board")
    self.solvedDialog = dialog
    dialog:setButtonCallbacks(
        function()
            dialog:dismiss()
            self:next()
        end,
        function()
            dialog:dismiss()
        end
    )
    dialog:show()
end

function PuzzleMode:dismissDialog()
    if self.solvedDialog and self.solvedDialog:isShowing() then
        self.solvedDialog:dismiss()
    end
    self.solvedDialog = nil
end

-- on to the next puzzle; an unsolved one counts as skipped
function PuzzleMode:next()
    if not self.recorded then
        self.book:finish(self.level, self.index, false, false)
        self.recorded = true
    end
    self:start(self.level)
end

-- B: pick up the piece the solution moves and put the cursor on its target
function PuzzleMode:hint()
    local vm, session = self.vm, self.session
    if session == nil then return end
    if session:isSolved() then
        self:showSolvedDialog()
        return
    end
    if not self:isSolversTurn() then
        vm.toast:show("Wait for the move.", 30)
        return
    end
    local uci = assert(session:hint())
    if vm.history:viewLatest() then
        vm:refreshViews()
    end
    vm.boardGrid:select(uci:sub(1, 2))
    vm.boardGrid:setCursorSquare(uci:sub(3, 4))
    vm.toast:show("Hint: " .. (vm.chessGame:describeMove(uci) or uci), 60)
    self:updateInfo()
end

-- A on the board: false if the board should handle it as a normal move
---@return boolean handled
function PuzzleMode:pressA()
    local session = self.session
    if session == nil then return true end
    if session:isSolved() then
        self:showSolvedDialog()
        return true
    end
    if not self:isSolversTurn() then
        self.vm.toast:show("Wait for the move.", 30)
        return true
    end
    return false
end

-- the player can move: their turn in the puzzle, and on the board (not
-- while a wrong move waits to be taken back)
---@return boolean
function PuzzleMode:isSolversTurn()
    return self.session ~= nil and self.session:isSolversTurn()
        and not self.vm.chessGame:isComputersTurn()
end

---@param status string?
function PuzzleMode:updateInfo(status)
    local session = self.session
    if session == nil then return end
    local title = ("%s  %d/%d"):format(PUZZLE_LEVEL_NAMES[self.level], self.index,
        self.book:count(self.level))
    self.info:set(title, status)
end

-- leave puzzle mode (the view model starts or resumes a game)
function PuzzleMode:exit()
    self:dismissDialog()
    self.info:remove()
    self.session = nil
    self.book:setCurrent(self.level, false)
end

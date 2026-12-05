import "CoreLibs/object"
import "CoreLibs/crank"

import 'ui/BoardGrid'
import 'ui/ProgressBar'
import 'ui/CapturedPieces'
import 'ui/MoveGrid'
import 'ui/Toast'
import 'ui/Dialog'
import 'helper/Utils'
import 'helper/SoundHelper'
import 'helper/Settings'
import 'helper/GameSave'
import 'game/ChessGame'
import 'game/GameHistory'
import 'game/Board'


local DEBUG <const> = false
-- {max thinking seconds, max search depth (half-moves), description}
-- Measured on a Playdate: Ethereal reaches depth 6 in ~1 s and depth 9 in
-- ~3 s of uninterrupted thinking (less while the screen keeps updating).
local GAME_DIFFICULTY = {
    ["level 1"] = { 1, 1, "looks 1 move ahead" },
    ["level 2"] = { 1, 2, "looks 2 moves ahead" },
    ["level 3"] = { 2, 3, "looks 3 moves ahead" },
    ["level 4"] = { 2, 5, "looks 5 moves ahead" },
    ["level 5"] = { 4, 64, "looks about 8 moves ahead" },
    ["level 6"] = { 8, 64, "looks about 10 moves ahead" },
}

class('ChessViewModel').extends()

function ChessViewModel:init()
    ChessViewModel.super.init(self)

    self:setupInputHandler()
    -- get settings
    self.settings = Settings({
        [SettingKeys.difficulty] = "level 1",
        [SettingKeys.isUserWhite] = true
    })
    self.difficulty = self.settings:get(SettingKeys.difficulty)
    self.isUserWhite = self.settings:get(SettingKeys.isUserWhite)

    -- setup UI
    self.boardGrid = BoardGrid(self.isUserWhite)
    self.capturedPieces = CapturedPieces(self.isUserWhite, 255, 0)
    self.moveGrid = MoveGrid(255, 55)
    self.progressBar = ProgressBar(260, 160)
    self.toast = Toast()

    -- persisted game, loaded once the engine finishes initializing
    self.gameSave = GameSave()

    -- positions and moves of the current game, and which one is shown
    self.history = GameHistory.new(nil)

    -- setup engine
    self.chessGame = ChessGame()
    self.chessGame:setDifficulty(
        GAME_DIFFICULTY[self.difficulty]
    )
    -- move hints show where the selected piece can legally go
    self.boardGrid:setMoveHintProvider(function(square)
        return self.chessGame:legalTargets(square)
    end)

    -- self:showChooseColorDialog()

    self:newGame(self.isUserWhite, true)
    self:setupMenu()
end

function ChessViewModel:changeColor()
    self.boardGrid:changeColor(self.isUserWhite)
    self.capturedPieces:changeColor(self.isUserWhite)
end

function ChessViewModel:newGame(isUserWhite, gameJustLaunched)
    -- false until the engine is initialized and any saved game is restored
    self.isGameReady = false

    if gameJustLaunched then
        self.toast:show("Loading chess engine", 300, true)
    else
        self.toast:show("Restarting chess engine", 60, true)
        -- user chose to abandon the current game
        self.gameSave:delete()
    end

    if isUserWhite ~= self.isUserWhite then
        self.isUserWhite = isUserWhite
        self:changeColor()
    end

    self.chessGame:newGame(isUserWhite,

        -- onProgressCallback
        function (progress)
            self.toast:updateProgress(progress)
        end,

        -- onDoneCallback
        function ()
            self.toast:dismiss()
            self.boardGrid:clear()
            self.capturedPieces:clear()
            self.moveGrid:clear()
            self.progressBar:hide()
            self.history:reset(self.chessGame:getBoard())
            self:refreshViews()

            if gameJustLaunched and self.gameSave:exists() then
                if self:loadPrevGame() then
                    self.toast:show("Loaded previous game.", 60)
                else
                    self.gameSave:delete()
                end
            end
            playGameStartSound()
            -- the computer opens when the user plays black, and resumes a
            -- saved game that was left on its turn
            if self.chessGame:isComputersTurn() and not self.chessGame:isGameOver() then
                self:getComputersMove()
            end
            self.isGameReady = true
        end
    )
end

-- Redraw the board, move list and captured pieces for the position the
-- history is showing. With animateMove, the moved piece slides along it
-- (backwards if reverse) and onAnimationDone runs when it lands.
function ChessViewModel:refreshViews(animateMove, reverse, onAnimationDone)
    local board = self.history:getViewedBoard()
    self.boardGrid:showPosition(board, animateMove, reverse, onAnimationDone)
    self.moveGrid:show(self.history:getMoveRows(), self.history:getViewIndex())
    self.capturedPieces:addPieces(Board.missingPieces(board))
end

-- record a move the engine just played and show it
function ChessViewModel:addMoveToHistory(move, onAnimationDone)
    local board = self.chessGame:getBoard()
    if board == self.history:getLatestBoard() then
        -- no move was played (e.g. the computer has no reply after mate)
        if onAnimationDone then onAnimationDone() end
        return
    end
    self.history:push(move, board, self.chessGame:getLastMoveText())
    self:refreshViews(move, false, onAnimationDone)
end

function ChessViewModel:getComputersMove()
    self.progressBar:show()
    self.chessGame:moveComputer(
        -- onProgressCallback
        function(progress)
            printDebug("ChessViewModel: progress = " .. progress .. "%".." time="..playdate.getElapsedTime(), DEBUG)
            self.progressBar:updateProgress(progress)
        end,

        -- onDoneCallback
        function()
            self.history:viewLatest()
            self:addMoveToHistory(self.chessGame:getComputersMove())
            self.progressBar:hide()
            playSoundForGame(self.chessGame)
            if self.chessGame:isGameOver() then
                self:showEndGameDialog(self.chessGame:getStatus())
                return
            end
        end
    )
end

function ChessViewModel:getUsersMove()
    local from, to = self.boardGrid:clickCell()
    local result = self.chessGame:moveUser(from, to)
    if not result then
        return false
    end
    -- once the user's piece has landed, the computer replies (or the
    -- game is over)
    self:addMoveToHistory(self.chessGame:getUsersMove(), function()
        if self.chessGame:isGameOver() then
            self:showEndGameDialog(self.chessGame:getStatus())
        else
            self:getComputersMove()
        end
    end)
    return true
end

function ChessViewModel:gameStateMachine()
    -- moves are always made from the current position
    if self.history:viewLatest() then
        self:refreshViews()
    end

    local didMove = self:getUsersMove()
    playSoundForGame(self.chessGame)
    if not didMove then
        return
    end
end

-- undo last 2 moves
function ChessViewModel:undoMove()
    local success = self.chessGame:undoLastTwoMoves()
    if success then
        self.toast:show("Undid 2 moves.", 50)
        -- animate the user's move (the earlier of the two) backwards
        local usersMove = self.history:getMove(self.history:length() - 1)
        self.history:pop(2)
        if self.history:getLatestBoard() ~= self.chessGame:getBoard() then
            -- history didn't match the engine (e.g. a save without history)
            self.history:reset(self.chessGame:getBoard())
            usersMove = nil
        end
        self.boardGrid:clearAvailableMoves()
        self:refreshViews(usersMove, true)
    else
        self.toast:show("Nothing to undo.",50)
    end
end

-- returns false if the save can't be loaded (e.g. from an older version)
function ChessViewModel:loadPrevGame()
    if not self.chessGame:initFromSavedTable(self.gameSave:get(GAME_SAVE_KEYS.ChessGame)) then
        return false
    end

    local history = GameHistory.fromSavedTable(self.gameSave:get(GAME_SAVE_KEYS.History))
    if history == nil or history:getLatestBoard() ~= self.chessGame:getBoard() then
        -- save from an older version: keep the position, without move history
        history = GameHistory.new(self.chessGame:getBoard())
    end
    self.history = history
    self:refreshViews()

    -- the save file is kept until a newer save replaces it, so quitting
    -- while the computer is thinking still leaves a game to resume
    return true
end

function ChessViewModel:saveGame()
    -- nothing to save until the game (and any saved game) has loaded. The
    -- save is just the move list, so it's fine while the computer thinks:
    -- reloading resumes its turn.
    if not self.isGameReady then
        return
    end

    if self.chessGame:getStatus() == GAME_STATUS.NEW_GAME then
        -- nothing worth resuming (e.g. undid back to the start)
        self.gameSave:delete()
        return
    end

    self.gameSave:put(GAME_SAVE_KEYS.History, self.history:toSavedTable())
    self.gameSave:put(GAME_SAVE_KEYS.ChessGame, self.chessGame:toSavedTable())
    self.gameSave:save()
end

function ChessViewModel:cranked()
    local crankTicks = playdate.getCrankTicks(4)
    if crankTicks == 1 then
        self:stepHistory(1)
    elseif crankTicks == -1 then
        self:stepHistory(-1)
    end
end

-- show the next (1) or previous (-1) position, animating the move between them
function ChessViewModel:stepHistory(delta)
    local before = self.history:getViewIndex()
    if not self.history:step(delta) then
        return
    end
    if delta > 0 then
        self:refreshViews(self.history:getMove(self.history:getViewIndex()), false)
    else
        self:refreshViews(self.history:getMove(before), true)
    end
end

function ChessViewModel:setupInputHandler()
    local chessViewModelInputHandler = {

		AButtonDown = function ()
            if self.chessGame:isComputerThinking() then
                self.toast:show("Wait for computers move.",30)
                return
            end
        
            if self.chessGame:isGameLoading() then
                self.toast:show("Wait for game to load.",30)
                return
            end
        
            if self.chessGame:isGameOver() then
                self:showEndGameDialog(self.chessGame:getStatus())
                return
            end
        
            self:gameStateMachine()
		end,

        cranked = function (change, acceleratedChange)
            if self.chessGame:isGameLoading() then
                self.toast:show("Wait for game to load.",30)
                return
            end

            if self.chessGame:isComputerThinking() then
                self.toast:show("Wait for computers move.",30)
                return
            end

            self:cranked()
        end
	}
    playdate.inputHandlers.push(chessViewModelInputHandler)
end

function ChessViewModel:setupMenu()
    local menu = playdate.getSystemMenu()
    
    self.difficultyMenuItem = menu:addOptionsMenuItem("Difficulty", { "level 1", "level 2", "level 3", "level 4", "level 5", "level 6" }, self.difficulty, function(value)

        local difficultyToast = Toast(200,25)
        difficultyToast:show("Difficulty: "..value.."\nComputer "..GAME_DIFFICULTY[value][3].." and\nspends up to "..GAME_DIFFICULTY[value][1].." seconds thinking.", 180)

        self.chessGame:setDifficulty(GAME_DIFFICULTY[value])
        self.settings:set(SettingKeys.difficulty, value)
        self.settings:save()
    end)

    menu:addMenuItem("new game", function()
        self:showChooseColorDialog()
    end)

    menu:addMenuItem("undo move", function()
        if self.chessGame:isComputerThinking() then
            self.toast:show("Wait for computers move.",30)
            return
        end
        self:undoMove()
    end)
end

function ChessViewModel:showEndGameDialog(status)
    local endGameDialog = Dialog(200, 120, nil, nil, nil, nil, "Ⓐ New Game\nⒷ Dismiss")
    endGameDialog:setButtonCallbacks(
        -- a button clicked
        function ()
            self:newGame(self.isUserWhite, false)
            endGameDialog:dismiss()
        end,

        -- b button clicked
        function ()
            endGameDialog:dismiss()
        end
    )
    endGameDialog:setTitleAndDescription(self.isUserWhite, status)
    endGameDialog:show()
end

function ChessViewModel:showChooseColorDialog()
    local chooseColorDialog = Dialog(200, 120, nil, 130, "Choose Side", nil, "Ⓐ White Pieces\nⒷ Black Pieces")
    chooseColorDialog:setOffsets(nil, nil, 15, 45, 60, 70)
    chooseColorDialog:setButtonCallbacks(
        -- a button clicked
        function ()
            self.settings:set(SettingKeys.isUserWhite, true)
            self.settings:save()
            self:newGame(true, false)
            chooseColorDialog:dismiss()
        end,

        -- b button clicked
        function ()
            self.settings:set(SettingKeys.isUserWhite, false)
            self.settings:save()
            self:newGame(false, false)
            chooseColorDialog:dismiss()
        end
    )
    chooseColorDialog:show()
end


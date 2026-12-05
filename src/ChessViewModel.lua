import "CoreLibs/object"
import "CoreLibs/crank"

import 'ui/BoardGrid'
import 'ui/ProgressBar'
import 'ui/CapturedPieces'
import 'ui/MoveGrid'
import 'ui/Toast'
import 'ui/Dialog'
import 'ui/ChoiceDialog'
import 'ui/DebugPanel'
import 'debug/DebugLog'
import 'helper/Utils'
import 'helper/SoundHelper'
import 'helper/Settings'
import 'helper/GameSave'
import 'game/ChessGame'
import 'game/GameHistory'
import 'game/Board'
import 'game/PuzzleBook'
import 'PuzzleMode'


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

-- the user's piece slides for 200 ms; the computer starts after it lands
local USER_MOVE_LANDS_MS <const> = 300

---A debug panel action: run() returns a short message (or nil).
---@class DebugAction
---@field label string
---@field run fun(): string?

---Connects the game (ChessGame, GameHistory) to the screen and input.
---@class ChessViewModel
---@field settings Settings
---@field difficulty string a key of GAME_DIFFICULTY, e.g. "level 4"
---@field isUserWhite boolean the user's side; in two-player games, the side shown at the bottom
---@field twoPlayer boolean pass and play: two people, no computer
---@field boardGrid BoardGrid
---@field capturedPieces CapturedPieces
---@field moveGrid MoveGrid
---@field progressBar ProgressBar
---@field toast Toast
---@field gameSave GameSave
---@field history GameHistory
---@field chessGame ChessGame
---@field debugPanel DebugPanel
---@field gameNumber integer bumped by every new game
---@field computerStartPending boolean the computer's turn is about to start
---@field turnWatchdog _Timer
---@field isGameReady boolean
---@field difficultyMenuItem _MenuItem?
---@field puzzleLevelMenuItem _MenuItem? the level choice in the menu, in puzzle mode
---@field inputHandler table<string, function> the board's button handlers
---@field endGameDialog Dialog? the "Checkmate!" etc. dialog, while it's up
---@field lastDialog Dialog|ChoiceDialog? the dialog the last menu choice opened (tests)
---@field puzzleBook PuzzleBook the bundled puzzles and the player's progress
---@field puzzle PuzzleMode? set while playing puzzles
---@field bPressed boolean B went down while the board had input
---@field bHeld boolean B has been held long enough to open the debug panel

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
    if GAME_DIFFICULTY[self.difficulty] == nil then
        -- e.g. settings from an older version of the game
        self.difficulty = "level 1"
    end
    self.isUserWhite = self.settings:get(SettingKeys.isUserWhite) ~= false
    self.twoPlayer = self.settings:get(SettingKeys.twoPlayer) == true
    if self.twoPlayer then
        self.isUserWhite = true   -- white moves first, at the bottom
    end

    -- setup UI
    self.boardGrid = BoardGrid(self.isUserWhite)
    self.capturedPieces = CapturedPieces(self.isUserWhite, 255, 0)
    self.moveGrid = MoveGrid(255, 55)
    self.progressBar = ProgressBar(260, 160)
    self.toast = Toast()

    -- persisted game, loaded once the engine finishes initializing
    self.gameSave = GameSave()

    -- puzzles (see PuzzleMode.lua); nil while playing a game
    self.puzzleBook = PuzzleBook()
    self.puzzle = nil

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
    -- "smart jumps": the d-pad cursor hops between the user's movable
    -- pieces, or the selected piece's legal targets
    self.boardGrid:setCursorCandidateProvider(function()
        local selected = self.boardGrid:getSelected()
        if selected then
            return self.chessGame:legalTargets(selected)
        end
        return self.chessGame:movablePieces()
    end)

    -- B opens the debug panel (see ui/DebugPanel.lua)
    self.debugPanel = DebugPanel(
        function() return self:debugInfo() end,
        function() return self:debugActions() end)

    -- bumped by every new game, so delayed actions from an old game are ignored
    self.gameNumber = 0

    -- safety net: if it's ever the computer's turn and nothing is making it
    -- move, start its turn (and log it, since it means there's a bug)
    self.turnWatchdog = playdate.timer.keyRepeatTimerWithDelay(1000, 1000, function()
        local game = self.chessGame
        if self.isGameReady and not self.puzzle and not self.computerStartPending and game:isComputersTurn()
            and not game:isComputerThinking() and not game:isGameOver() then
            DebugLog.add("WARNING computer's turn was stuck; starting it")
            self:getComputersMove()
        end
    end)

    DebugLog.add("launch: level %s, %s", self.difficulty,
        self.twoPlayer and "two players" or ("user plays " .. (self.isUserWhite and "white" or "black")))
    self:newGame(self.isUserWhite, true)
    self:setupMenu()
end

-- live state for the debug panel
---@return string[]
function ChessViewModel:debugInfo()
    local game = self.chessGame
    local level = GAME_DIFFICULTY[self.difficulty]
    local turn = game:isComputersTurn() and "computer" or "you"
    local thinking = ""
    if game:isComputerThinking() and game.thinkingSince then
        thinking = (" - thinking %.1fs"):format((playdate.getCurrentTimeMilliseconds() - game.thinkingSince) / 1000)
    elseif game:isComputersTurn() and not game:isGameOver() then
        thinking = " - NOT THINKING"
    end
    local s = game.lastSearch
    local last = "none yet"
    if s then
        last = (s.source or "?") .. " " .. tostring(s.move)
        if s.depth then
            last = last .. (" depth %d, score %d, %d nodes, %d ms, %d slices"):format(s.depth, s.score, s.nodes, s.ms, s.slices or 0)
        end
    end
    local info = {
        self.puzzle and ("Puzzle: %s #%d (%s)%s"):format(self.puzzle.level, self.puzzle.index,
            self.puzzle.session and self.puzzle.session.puzzle.id or "?",
            self.puzzle.session and (" expects %s"):format(tostring(self.puzzle.session:expectedMove())) or "") or
        self.twoPlayer
            and ("Turn: %s (two players)"):format(game:isWhiteToMove() and "white" or "black")
            or ("Turn: %s (you play %s)%s"):format(turn, self.isUserWhite and "white" or "black", thinking),
        ("Status: %s  moves: %d  %s: %ss, depth %d"):format(game:getStatus(), game.game:moveCount(),
            self.difficulty, tostring(level[1]), level[2]),
        "Last computer move: " .. last,
        ("FPS: %d  Lua memory: %d KB  viewing move %d of %d"):format(playdate.getFPS(),
            math.floor(collectgarbage("count")), self.history:getViewIndex(), self.history:length()),
        "FEN: " .. game.game:fen(),
    }
    for _, line in ipairs(DebugLog.recent(2)) do
        info[#info + 1] = "log " .. line
    end
    return info
end

-- start from a position (debug panel); the computer moves if it's its turn
---@param fen string
---@return string message
function ChessViewModel:loadPosition(fen)
    if self.chessGame:isComputerThinking() then
        return "wait for the computer"
    end
    if self.puzzle then
        return "leave the puzzles first"
    end
    self.chessGame:loadFen(fen)
    self.history:reset(self.chessGame:getBoard())
    self.boardGrid:clear()
    self:refreshViews()
    DebugLog.add("loaded position %s", fen)
    if self.chessGame:isComputersTurn() and not self.chessGame:isGameOver() then
        self:getComputersMove()
    end
    return "loaded"
end

-- actions for the debug panel: {label, run}; run returns a short message
---@return DebugAction[]
function ChessViewModel:debugActions()
    -- positions from the user's side: white pieces if the user plays white
    local function position(whiteFen, blackFen)
        return function() return self:loadPosition(self.isUserWhite and whiteFen or blackFen) end
    end
    local puzzle = self.puzzle
    if puzzle then
        return {
            { label = "Puzzle: play the solution's move", run = function()
                local uci = puzzle.session and puzzle.session:expectedMove()
                if uci == nil then return "not your move" end
                self.boardGrid:clearSelection()
                self:getUsersMove(uci:sub(1, 2), uci:sub(3, 4))
                return "played " .. uci
            end },
            { label = "Puzzle: skip to the next one", run = function()
                puzzle:next()
                return ("puzzle %d"):format(puzzle.index)
            end },
            { label = "Puzzle: jump to the level's last one", run = function()
                puzzle:start(puzzle.level, self.puzzleBook:count(puzzle.level))
                return ("puzzle %d"):format(puzzle.index)
            end },
            { label = "Puzzle: reset progress", run = function()
                for _, level in ipairs(PUZZLE_LEVELS) do
                    self.puzzleBook.progress.levels[level] = { next = 1, solved = 0, clean = 0 }
                end
                self.puzzleBook:save()
                return "progress reset"
            end },
        }
    end
    return {
        { label = "Computer: move now", run = function()
            if not self.chessGame:isComputersTurn() then return "it's your turn" end
            if self.chessGame:isComputerThinking() then return "already thinking" end
            self:getComputersMove()
            return "computer is thinking"
        end },
        { label = "Position: you have mate in one", run = position(
            "7k/4Q3/2P3K1/8/8/8/8/8 w - - 0 1", "8/8/8/8/8/2p3k1/4q3/7K b - - 0 1") },
        { label = "Position: you can promote a pawn", run = position(
            "7b/P7/K7/8/8/8/7k/8 w - - 0 1", "8/7K/8/8/8/k7/p7/7B b - - 0 1") },
        { label = "Position: both sides can castle", run = position(
            "r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R3K2R w KQkq - 0 1", "r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R3K2R b KQkq - 0 1") },
        { label = "Position: computer has mate in one", run = position(
            "7K/4q3/2p3k1/8/8/8/8/8 b - - 0 1", "8/8/8/8/8/2P3K1/4Q3/7k w - - 0 1") },
        { label = "Clear the saved game", run = function()
            self.gameSave:delete()
            return "save deleted"
        end },
    }
end

function ChessViewModel:changeColor()
    self.boardGrid:changeColor(self.isUserWhite)
    self.capturedPieces:changeColor(self.isUserWhite)
end

---@param isUserWhite boolean
---@param gameJustLaunched boolean
function ChessViewModel:newGame(isUserWhite, gameJustLaunched)
    -- a game ends puzzle mode
    if self.puzzle then
        self:exitPuzzleMode()
    end
    -- false until the engine is initialized and any saved game is restored
    self.isGameReady = false
    -- a new game closes the last game's result, if it's still up
    if self.endGameDialog and self.endGameDialog:isShowing() then
        self.endGameDialog:dismiss()
    end
    self.endGameDialog = nil
    self.chessGame:setTwoPlayer(self.twoPlayer)
    self.gameNumber += 1
    self.computerStartPending = false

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

            if gameJustLaunched and self.puzzleBook:isActive() then
                -- quit while doing puzzles: back to them (the saved game
                -- stays for later)
                self.isGameReady = true
                self:startPuzzles(self.puzzleBook:currentLevel())
                return
            end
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
---@param animateMove Move?
---@param reverse boolean?
---@param onAnimationDone fun()?
function ChessViewModel:refreshViews(animateMove, reverse, onAnimationDone)
    local board = self.history:getViewedBoard()
    self.boardGrid:showPosition(board, animateMove, reverse, onAnimationDone)
    self.moveGrid:show(self.history:getMoveRows(), self.history:getViewIndex())
    self.capturedPieces:addPieces(Board.missingPieces(board))
end

-- record a move the engine just played and show it
---@param move Move?
---@param onAnimationDone fun()?
function ChessViewModel:addMoveToHistory(move, onAnimationDone)
    local board = self.chessGame:getBoard()
    if move == nil or board == self.history:getLatestBoard() then
        -- no move was played (e.g. the computer has no reply after mate)
        if onAnimationDone then onAnimationDone() end
        return
    end
    self.history:push(move, board, self.chessGame:getLastMoveText())
    self:refreshViews(move, false, onAnimationDone)
end

function ChessViewModel:getComputersMove()
    if self.puzzle then
        -- the puzzle plays the opponent's moves
        return
    end
    DebugLog.add("getComputersMove (computer's turn: %s)", tostring(self.chessGame:isComputersTurn()))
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

---@param from SquareName
---@param to SquareName
---@return boolean moved
function ChessViewModel:getUsersMove(from, to)
    local result = self.chessGame:moveUser(from, to)
    if not result then
        return false
    end
    self:addMoveToHistory(self.chessGame:getUsersMove())

    if self.puzzle then
        self.puzzle:onUserMoved()
        return true
    end

    -- Once the user's piece has landed, the computer replies (or the game
    -- is over). A timer rather than the slide animation's callback: a
    -- redraw during the slide (e.g. cranking) removes the piece and its
    -- callback, which left the computer's turn never starting.
    local gameNumber = self.gameNumber
    self.computerStartPending = true
    playdate.timer.performAfterDelay(USER_MOVE_LANDS_MS, function()
        if gameNumber ~= self.gameNumber then return end
        self.computerStartPending = false
        if self.chessGame:isGameOver() then
            self:showEndGameDialog(self.chessGame:getStatus())
        elseif self.twoPlayer then
            self:faceSideToMove()
        elseif self.chessGame:isComputersTurn() then
            self:getComputersMove()
        end
    end)
    return true
end

-- A pressed on the user's turn: pick up the piece under the cursor, or
-- move the picked-up piece to the cursor if that's one of its targets
function ChessViewModel:gameStateMachine()
    -- moves are always made from the current position
    if self.history:viewLatest() then
        self:refreshViews()
    end

    local square = self.boardGrid:getCursorSquare()
    local selected = self.boardGrid:getSelected()
    if selected then
        for _, target in ipairs(self.chessGame:legalTargets(selected)) do
            if target == square then
                self.boardGrid:clearSelection()
                self:getUsersMove(selected, square)
                playSoundForGame(self.chessGame)
                return
            end
        end
    end
    if #self.chessGame:legalTargets(square) > 0 then
        self.boardGrid:select(square)
    end
end

-- two-player games: turn the board so the player to move is at the bottom
function ChessViewModel:faceSideToMove()
    local white = self.chessGame:isWhiteToMove()
    if white ~= self.isUserWhite then
        self.isUserWhite = white
        self:changeColor()
        self.boardGrid:clearSelection()
        self:refreshViews()
    end
end

-- B tapped: put down the selected piece, or ask for a hint
function ChessViewModel:pressB()
    if self.boardGrid:getSelected() then
        self.boardGrid:clearSelection()
        return
    end
    if self.puzzle then
        self.puzzle:hint()
        return
    end
    self:showHint()
end

-- ask the engine for a move suggestion; when it's ready, the piece is
-- picked up and the cursor put on its destination, so A plays it
function ChessViewModel:showHint()
    if self.chessGame:isThinking() then
        self.toast:show("Still thinking.", 30)
        return
    end
    if self.chessGame:isComputersTurn() or self.chessGame:isGameOver() or not self.isGameReady then
        return
    end
    if self.history:viewLatest() then
        self:refreshViews()
    end
    local gameNumber = self.gameNumber
    self.progressBar:show()
    self.chessGame:findHint(function(uci)
        self.progressBar:hide()
        if gameNumber ~= self.gameNumber or uci == nil then return end
        local from, to = uci:sub(1, 2), uci:sub(3, 4)
        self.boardGrid:select(from)
        self.boardGrid:setCursorSquare(to)
        self.toast:show("Hint: " .. (self.chessGame:describeMove(uci) or uci), 60)
    end)
end

-- undo last 2 moves
function ChessViewModel:undoMove()
    -- against the computer, take back its reply and the user's move; in a
    -- two-player game, just the last move
    local count = self.twoPlayer and 1 or 2
    if self:takeBackMoves(count) then
        self.toast:show(count == 1 and "Undid 1 move." or "Undid 2 moves.", 50)
    else
        self.toast:show("Nothing to undo.",50)
    end
end

-- take back the last `count` moves on the board and in the history,
-- sliding the earliest one back; false if there aren't that many
---@param count integer
---@return boolean
function ChessViewModel:takeBackMoves(count)
    local success = self.chessGame:undoMoves(count)
    if success then
        -- animate the earliest undone move backwards
        local usersMove = self.history:getMove(self.history:length() - count + 1)
        self.history:pop(count)
        if self.history:getLatestBoard() ~= self.chessGame:getBoard() then
            -- history didn't match the engine (e.g. a save without history)
            self.history:reset(self.chessGame:getBoard())
            usersMove = nil
        end
        self.boardGrid:clearSelection()
        self:refreshViews(usersMove, true)
        if self.twoPlayer then
            self:faceSideToMove()
        end
    end
    return success
end

-- returns false if the save can't be loaded (e.g. from an older version)
---@return boolean loaded
function ChessViewModel:loadPrevGame()
    if not self.chessGame:initFromSavedTable(self.gameSave:get(GAME_SAVE_KEYS.ChessGame)) then
        DebugLog.add("saved game can't be loaded (older version?)")
        return false
    end
    DebugLog.add("loaded saved game, %d moves", self.chessGame.game:moveCount())

    local history = GameHistory.fromSavedTable(self.gameSave:get(GAME_SAVE_KEYS.History))
    if history == nil or history:getLatestBoard() ~= self.chessGame:getBoard() then
        -- save from an older version: keep the position, without move history
        history = GameHistory.new(self.chessGame:getBoard())
    end
    self.history = history
    self.twoPlayer = self.chessGame.twoPlayer
    self:refreshViews()
    if self.twoPlayer then
        self:faceSideToMove()
    end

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
    -- puzzles save their progress as they go; the board holds a puzzle,
    -- not the game to resume, so leave that game's save alone
    if self.puzzle then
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
---@param delta integer 1 or -1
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
            if self.puzzle then
                if not self.puzzle:pressA() then
                    self:gameStateMachine()
                end
                return
            end

            if self.chessGame:isComputerThinking() then
                self.toast:show("Wait for computers move.",30)
                return
            end

            if self.chessGame:isThinking() then
                self.toast:show("Thinking of a hint.", 30)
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

            if self.chessGame:isComputersTurn() then
                -- the computer should be thinking already; if its turn was
                -- somehow dropped, start it again rather than leave the
                -- player stuck
                self.toast:show("Wait for computers move.", 30)
                self:getComputersMove()
                return
            end
        
            self:gameStateMachine()
		end,

        -- tap B: put the piece down, or get a hint; hold B: debug panel
        BButtonDown = function ()
            self.bPressed = true
            self.bHeld = false
        end,

        BButtonHeld = function ()
            if self.bPressed then
                self.bHeld = true
                self.debugPanel:toggle()
            end
        end,

        BButtonUp = function ()
            -- only a press that started here (not the one that closed a
            -- dialog or the debug panel) counts
            if self.bPressed and not self.bHeld then
                self:pressB()
            end
            self.bPressed = false
        end,

        cranked = function (change, acceleratedChange)
            if self.chessGame:isGameLoading() then
                self.toast:show("Wait for game to load.",30)
                return
            end

            if self.chessGame:isThinking() then
                self.toast:show("Wait for computers move.",30)
                return
            end

            self:cranked()
        end
	}
    -- kept so tests can press buttons the way the player does
    self.inputHandler = chessViewModelInputHandler
    playdate.inputHandlers.push(chessViewModelInputHandler)
end

-- the system menu's items: for a game, difficulty / new game / undo; for
-- puzzles, level / new game / skip. Called again when the mode changes.
function ChessViewModel:setupMenu()
    local menu = playdate.getSystemMenu()
    menu:removeAllMenuItems()
    self.difficultyMenuItem = nil
    self.puzzleLevelMenuItem = nil

    local puzzle = self.puzzle
    if puzzle then
        self.puzzleLevelMenuItem = menu:addOptionsMenuItem("Puzzles", PUZZLE_LEVELS, puzzle.level, function(value)
            if self.puzzle and value ~= self.puzzle.level then
                self:startPuzzles(value)
            end
        end)
        menu:addMenuItem("new game", function()
            self:showNewGameDialog()
        end)
        menu:addMenuItem("skip puzzle", function()
            if self.puzzle then
                self.puzzle:next()
            end
        end)
        return
    end

    self.difficultyMenuItem = menu:addOptionsMenuItem("Difficulty", { "level 1", "level 2", "level 3", "level 4", "level 5", "level 6" }, self.difficulty, function(value)

        local difficultyToast = Toast(200,25)
        difficultyToast:show("Difficulty: "..value.."\nComputer "..GAME_DIFFICULTY[value][3].." and\nspends up to "..GAME_DIFFICULTY[value][1].." seconds thinking.", 180)

        self.difficulty = value
        self.chessGame:setDifficulty(GAME_DIFFICULTY[value])
        self.settings:set(SettingKeys.difficulty, value)
        self.settings:save()
    end)

    menu:addMenuItem("new game", function()
        self:showNewGameDialog()
    end)

    menu:addMenuItem("undo move", function()
        if self.chessGame:isThinking() then
            self.toast:show("Wait for computers move.",30)
            return
        end
        self:undoMove()
    end)
end

---@param status GameStatus
function ChessViewModel:showEndGameDialog(status)
    if self.endGameDialog and self.endGameDialog:isShowing() then
        self.endGameDialog:dismiss()
    end
    local endGameDialog = Dialog(200, 120, nil, nil, nil, nil, "Ⓐ New Game\nⒷ Dismiss")
    self.endGameDialog = endGameDialog
    endGameDialog:setButtonCallbacks(
        -- a button clicked
        function ()
            -- same kind of game again (two-player games start with white)
            self:newGame(self.twoPlayer or self.settings:get(SettingKeys.isUserWhite) ~= false, false)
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

-- new game: against the computer (then pick a side), two players, or
-- puzzles (then pick a level). While doing puzzles, the game they left
-- can be picked up again.
---@return ChoiceDialog
function ChessViewModel:showNewGameDialog()
    local choices = {
        { label = "vs Computer", run = function()
            self.lastDialog = self:showChooseColorDialog()
        end },
        { label = "Two Players", run = function()
            self:startTwoPlayerGame()
        end },
        { label = "Puzzles", run = function()
            self.lastDialog = self:showPuzzleLevelDialog()
        end },
    }
    if self.puzzle and self.gameSave:exists() then
        table.insert(choices, 1, { label = "Back to Your Game", run = function()
            self:leavePuzzles()
        end })
    end
    local dialog = ChoiceDialog("New Game", choices)
    dialog:show()
    return dialog
end

-- easy, medium or hard, with how far the player has got in each
---@return ChoiceDialog
function ChessViewModel:showPuzzleLevelDialog()
    local choices = {}
    local current = 1
    for i, level in ipairs(PUZZLE_LEVELS) do
        local count = self.puzzleBook:count(level)
        choices[i] = {
            label = PUZZLE_LEVEL_NAMES[level],
            detail = ("%d/%d"):format(self.puzzleBook:nextIndex(level) - 1, count),
            run = function() self:startPuzzles(level) end,
        }
        if level == self.puzzleBook:currentLevel() then
            current = i
        end
    end
    local dialog = ChoiceDialog("Puzzles", choices, function()
        self.lastDialog = self:showNewGameDialog()
    end)
    dialog.selected = current
    dialog:show()
    return dialog
end

-- start (or switch to) a puzzle level, at its next puzzle
---@param level PuzzleLevel
function ChessViewModel:startPuzzles(level)
    if not self.isGameReady then
        self.toast:show("Wait for game to load.", 30)
        return
    end
    if self.endGameDialog and self.endGameDialog:isShowing() then
        self.endGameDialog:dismiss()
    end
    self.endGameDialog = nil
    if not self.puzzle then
        -- keep the game in progress, to come back to
        self:saveGame()
        self.puzzle = PuzzleMode(self, self.puzzleBook)
        self.twoPlayer = false
        self:setupMenu()
    end
    self.boardGrid:clearSelection()
    self.puzzle:start(level)
    if self.puzzleLevelMenuItem then
        self.puzzleLevelMenuItem:setValue(self.puzzle.level)
    end
end

-- puzzle mode ends (a game is about to start)
function ChessViewModel:exitPuzzleMode()
    local puzzle = self.puzzle
    if puzzle == nil then return end
    puzzle:exit()
    self.puzzle = nil
    self.twoPlayer = self.settings:get(SettingKeys.twoPlayer) == true
    self.boardGrid:clearSelection()
    self:setupMenu()
end

-- back from the puzzles to the saved game (a new game if there isn't one)
function ChessViewModel:leavePuzzles()
    self:exitPuzzleMode()
    -- the side comes from the save itself (the settings only say how the
    -- last game was started from the menu)
    local saved = self.gameSave:get(GAME_SAVE_KEYS.ChessGame)
    local isUserWhite = self.twoPlayer or self.settings:get(SettingKeys.isUserWhite) ~= false
    if type(saved) == "table" and type(saved.isUserWhite) == "boolean" and not saved.twoPlayer then
        isUserWhite = saved.isUserWhite
    elseif type(saved) == "table" and saved.twoPlayer then
        isUserWhite = true
    end
    self:newGame(isUserWhite, true)
end

function ChessViewModel:startTwoPlayerGame()
    self.twoPlayer = true
    self.settings:set(SettingKeys.twoPlayer, true)
    self.settings:save()
    self:newGame(true, false)
end

---@param isUserWhite boolean
function ChessViewModel:startComputerGame(isUserWhite)
    self.twoPlayer = false
    self.settings:set(SettingKeys.twoPlayer, false)
    self.settings:set(SettingKeys.isUserWhite, isUserWhite)
    self.settings:save()
    self:newGame(isUserWhite, false)
end

---@return Dialog
function ChessViewModel:showChooseColorDialog()
    local chooseColorDialog = Dialog(200, 120, nil, 130, "Choose Side", nil, "Ⓐ White Pieces\nⒷ Black Pieces")
    chooseColorDialog:setOffsets(nil, nil, 15, 45, 60, 70)
    chooseColorDialog:setButtonCallbacks(
        -- a button clicked
        function ()
            self:startComputerGame(true)
            chooseColorDialog:dismiss()
        end,

        -- b button clicked
        function ()
            self:startComputerGame(false)
            chooseColorDialog:dismiss()
        end
    )
    chooseColorDialog:show()
    return chooseColorDialog
end


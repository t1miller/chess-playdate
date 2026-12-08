import "CoreLibs/object"
import "CoreLibs/crank"

import 'ui/BoardGrid'
import 'ui/CoachNote'
import 'ui/CapturedPieces'
import 'ui/MoveGrid'
import 'ui/Toast'
import 'ui/Dialog'
import 'ui/DebugPanel'
import 'ui/ChoiceDialog'
import 'ui/LobbyScreen'
import 'ui/OnlineStatus'
import 'ui/ClockPanel'
import 'game/ChessClock'
import 'game/Levels'
import 'ui/AboutScreen'
import 'ui/ReportScreen'
import 'debug/BugReport'
import 'online/OnlineConfig'
import 'online/HttpTransport'
import 'online/OnlineApi'
import 'online/OnlineGames'
import 'helper/GameLoop'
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
-- the difficulty levels and their measured ratings are in game/Levels.lua

-- the user's piece slides for 200 ms; the computer starts after it lands
local USER_MOVE_LANDS_MS <const> = 300

---A debug panel action: run() returns a short message (or nil).
---@class DebugAction
---@field label string
---@field run fun(): string?

---Connects the game (ChessGame, GameHistory) to the screen and input.
---@class ChessViewModel
---@field settings Settings
---@field difficulty string a Levels key, e.g. "level 4"
---@field isUserWhite boolean the user's side; in two-player games, the side shown at the bottom
---@field twoPlayer boolean pass and play: two people, no computer
---@field boardGrid BoardGrid
---@field capturedPieces CapturedPieces
---@field moveGrid MoveGrid
---@field coachNote CoachNote learning mode: how the computer chose its last move
---@field learningMode boolean show the computer's thinking and explain its moves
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
---@field puzzleBook PuzzleBook the bundled puzzles and the player's progress
---@field puzzle PuzzleMode? set while playing puzzles
---@field lobbyFromPuzzles PuzzleLevel? the lobby was opened from these puzzles: B goes back to them
---@field inputHandler table<string, function> the board's button handlers
---@field endGameDialog Dialog? the "Checkmate!" etc. dialog, while it's up
---@field lastDialog Dialog|ChoiceDialog? the dialog the last menu choice opened (tests)
---@field bPressed boolean B went down while the board had input
---@field bHeld boolean B has been held long enough to open the debug panel
---@field undoMenuItem _MenuItem? "undo move", or "game options" in an online game
---@field online OnlineGames online games and the lobby's lists
---@field lobby LobbyScreen
---@field onlineStatus OnlineStatus who you're playing and whose turn it is, beside the board
---@field onlineView GameView? the online game on the board, as the server last described it
---@field offlineNoticeShown boolean "can't reach the server" was shown since the last success
---@field lastChoiceDialog ChoiceDialog? the last list dialog opened (tests)
---@field about AboutScreen how strong the computer is
---@field report ReportScreen new game > Report a problem
---@field localGameWasWhite boolean? the side the game on this Playdate was played from, while an online game is shown
---@field timeControlKey string the clock for new games: "none" or a ChessClock.CONTROLS key
---@field clock ChessClock? the timed game's clocks (nil for untimed and online games)
---@field clockPanel ClockPanel

class('ChessViewModel').extends()

function ChessViewModel:init()
    ChessViewModel.super.init(self)

    self:setupInputHandler()
    -- get settings
    self.settings = Settings({
        [SettingKeys.difficulty] = Levels.DEFAULT,
        [SettingKeys.isUserWhite] = true,
        [SettingKeys.timeControl] = "none",
        [SettingKeys.learningMode] = false,
    })
    self.difficulty = self.settings:get(SettingKeys.difficulty)
    if Levels.get(self.difficulty) == nil then
        -- e.g. settings from an older version of the game
        self.difficulty = Levels.DEFAULT
    end
    self.isUserWhite = self.settings:get(SettingKeys.isUserWhite) ~= false
    self.twoPlayer = self.settings:get(SettingKeys.twoPlayer) == true
    self.timeControlKey = self.settings:get(SettingKeys.timeControl) or "none"
    self.learningMode = self.settings:get(SettingKeys.learningMode) == true
    if ChessClock.control(self.timeControlKey) == nil then
        self.timeControlKey = "none"
    end
    if self.twoPlayer then
        self.isUserWhite = true   -- white moves first, at the bottom
    end

    -- setup UI
    self.boardGrid = BoardGrid(self.isUserWhite)
    self.capturedPieces = CapturedPieces(self.isUserWhite, 255, 0)
    self.moveGrid = MoveGrid(255, 55)
    self.coachNote = CoachNote(255)
    self.toast = Toast()
    -- timed games: under the move list
    self.clockPanel = ClockPanel(255, 157, 145, 28)
    self.clock = nil

    -- persisted game, loaded once the engine finishes initializing
    self.gameSave = GameSave()

    -- puzzles (see PuzzleMode.lua); nil while playing a game
    self.puzzleBook = PuzzleBook()
    self.puzzle = nil
    self.lobbyFromPuzzles = nil

    -- positions and moves of the current game, and which one is shown
    self.history = GameHistory.new(nil)

    -- setup engine
    self.chessGame = ChessGame()
    self.chessGame:setDifficulty(assert(Levels.get(self.difficulty)))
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

    self:setupOnline()
    GameLoop.addUpdater(function()
        self:updateClock()
        -- thinking stopped without a move (time ran out, new game, ...)
        if self.moveGrid.thinking and not self.chessGame:isComputerThinking() then
            self:stopThinkingView()
        end
    end)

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
    self:announceOnlineTurns()
end

-- live state for the debug panel
---@return string[]
function ChessViewModel:debugInfo()
    local game = self.chessGame
    local level = assert(Levels.get(self.difficulty))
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
        ("Status: %s  moves: %d  %s: depth %d, %d nodes, max %ss"):format(game:getStatus(), game.game:moveCount(),
            self.difficulty, level.depth, level.nodes, tostring(level.seconds)),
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
    self.lobbyFromPuzzles = nil
    if self.chessGame.remote then
        self:exitOnlineGame()
    end
    if self.lobby:isShowing() then
        -- e.g. Menu > new game > vs Computer from the lobby
        self.lobby:hide()
        self.online:setMode("off")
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

    -- a fresh clock for the chosen time control (a saved game brings its own)
    self:setClock(ChessClock.control(self.timeControlKey))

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
            self:stopThinkingView()
            self.coachNote:hide()
            self.moveGrid:clear()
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
    self.chessGame.moveTimeLimit = self:computerTimeBudget()
    self.coachNote:hide()
    self:updateThinkingView()
    self.chessGame:moveComputer(
        -- onProgressCallback
        function()
            self:updateThinkingView()
        end,

        -- onDoneCallback
        function()
            self:clockMoved()
            self:stopThinkingView()
            self.history:viewLatest()
            self:addMoveToHistory(self.chessGame:getComputersMove())
            self:showCoachNote()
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
    self:clockMoved()
    self:addMoveToHistory(self.chessGame:getUsersMove())
    if self.puzzle then
        self.puzzle:onUserMoved()
        return true
    end
    if self.chessGame.remote then
        self.online:submitMove(assert(self.chessGame:getLastUci()))
        self:showOnlineStatus()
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
    if self.chessGame.remote then
        -- no engine help against a person
        return
    end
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
    self.toast:show("Thinking of a hint...", 600)
    self.chessGame:findHint(function(uci)
        self.toast:dismiss()
        if gameNumber ~= self.gameNumber or uci == nil then return end
        local from, to = uci:sub(1, 2), uci:sub(3, 4)
        self.boardGrid:select(from)
        self.boardGrid:setCursorSquare(to)
        self.toast:show("Hint: " .. (self.chessGame:describeMove(uci) or uci), 60)
    end)
end

-- undo last 2 moves
function ChessViewModel:undoMove()
    if self.clock ~= nil then
        self.toast:show("No takebacks in timed games.", 50)
        return
    end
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
        self.coachNote:hide()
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
    -- the clocks as they were when the game was saved (stopped until it's
    -- ready again); none for an untimed game
    local clock = ChessClock.fromSavedTable(self.gameSave:get(GAME_SAVE_KEYS.Clock), playdate.getCurrentTimeMilliseconds)
    self:setClock(clock and clock.control, clock)
    self:refreshViews()
    if self.twoPlayer then
        self:faceSideToMove()
    end

    -- the save file is kept until a newer save replaces it, so quitting
    -- while the computer is thinking still leaves a game to resume
    return true
end

function ChessViewModel:saveGame()
    if self.chessGame.remote then
        -- online games are kept by the server (and OnlineGames); the save
        -- file keeps the game on this Playdate to come back to
        return
    end
    -- puzzles save their progress as they go; the board holds a puzzle,
    -- not the game to resume, so leave that game's save alone
    if self.puzzle then
        return
    end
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
    self.gameSave:put(GAME_SAVE_KEYS.Clock, self.clock and self.clock:toSavedTable() or nil)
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

            if self.chessGame.remote and not self.chessGame:isUsersTurn() then
                self:explainOnlineWait()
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

-- ---------- online play

function ChessViewModel:setupOnline()
    local transport = HttpTransport.new(OnlineConfig.server())
    local api = OnlineApi.new(transport, { encode = json.encode, decode = json.decode })
    local store = {
        read = function() return playdate.datastore.read("online") end,
        write = function(data) playdate.datastore.write(data, "online") end,
    }
    self.online = OnlineGames.new(api, store, playdate.getCurrentTimeMilliseconds, OnlineConfig)
    -- between the move list and the captured pieces at the bottom
    self.onlineStatus = OnlineStatus(255, 159, 140, 48)
    self.onlineView = nil
    self.offlineNoticeShown = false
    self.about = AboutScreen()
    self.report = ReportScreen(function(description, done) self:sendReport(description, done) end)
    self.lobby = LobbyScreen(self.online, {
        openGame = function(id) self:openOnlineGame(id) end,
        close = function() self:closeLobby() end,
    })
    self.online:setListener({
        inboxChanged = function() self.lobby:refresh() end,
        lobbyChanged = function() self.lobby:refresh() end,
        gameMoves = function(_, moves) self:onOnlineMoves(moves) end,
        gameReset = function(view, moves) self:showOnlineGame(view, moves) end,
        gameStatus = function(view) self:onOnlineStatus(view) end,
        gameClock = function(view) self:syncOnlineClock(view) end,
        lichessChanged = function() self.lobby:refresh() end,
        lichessGameStarted = function(id) self:onLichessGameStarted(id) end,
        lichessSeekPosted = function()
            self.lobby:setMessage("Looking for an opponent; the game shows here when someone joins")
        end,
        error = function(err, what) self:onOnlineError(err, what) end,
    })
    GameLoop.addUpdater(function()
        transport:update()
        self.online:update()
    end)
end

-- at launch: mention online games waiting on the player (from the last
-- list fetched; the network isn't used until the lobby is opened)
function ChessViewModel:announceOnlineTurns()
    local n = self.online:yourTurnCount()
    if n == 0 then return end
    playdate.timer.performAfterDelay(2500, function()
        if self.chessGame.remote or self.lobby:isShowing() then return end
        self.toast:show(("Your turn in %d online game%s"):format(n, n == 1 and "" or "s"), 90)
    end)
end

-- after sleep or the system menu: ask the server for news now
function ChessViewModel:onResume()
    self.online:pollSoon()
end

function ChessViewModel:showLobby()
    if self.endGameDialog and self.endGameDialog:isShowing() then
        self.endGameDialog:dismiss()
    end
    if self.puzzle then
        -- B in the lobby goes back to these puzzles
        self.lobbyFromPuzzles = self.puzzle.level
        self:exitPuzzleMode()
    end
    if self.chessGame.remote then
        -- stop following the game on the board
        self.online:closeGame()
    end
    self.lobby:show()
end

-- B in the lobby: back to the game on this Playdate
function ChessViewModel:closeLobby()
    self.lobby:hide()
    -- a Lichess seek only goes on while the lobby is open
    if self.online:seeking() then
        self.online:cancelSeek()
    end
    local puzzles = self.lobbyFromPuzzles
    if puzzles ~= nil then
        -- opened from the puzzles: back to them
        self.lobbyFromPuzzles = nil
        if self.chessGame.remote then
            self:exitOnlineGame()
        else
            self.online:setMode("off")
        end
        self:startPuzzles(puzzles, true)
        return
    end
    if self.chessGame.remote then
        -- the saved game (loadPrevGame sets two-player itself), seen from
        -- the side it was played from
        self.twoPlayer = self.settings:get(SettingKeys.twoPlayer) == true
        local white = self.localGameWasWhite
        if white == nil then
            white = self.twoPlayer or self.settings:get(SettingKeys.isUserWhite) ~= false
        end
        self.localGameWasWhite = nil
        self:newGame(white, true)
    else
        self.online:setMode("off")
    end
end

---@param id string
function ChessViewModel:openOnlineGame(id)
    -- (from the puzzles, the board holds a puzzle: the saved game stays)
    if not self.chessGame.remote and self.lobbyFromPuzzles == nil then
        -- keep the game on this Playdate to come back to
        self:saveGame()
        self.localGameWasWhite = self.isUserWhite
    end
    self.lobby:hide()
    local active = assert(self.online:openGame(id))
    self:showOnlineGame(active.view, active.moves)
end

-- put an online game on the board, replaying its moves into the history
---@param view GameView
---@param moves string[]
function ChessViewModel:showOnlineGame(view, moves)
    if self.endGameDialog and self.endGameDialog:isShowing() then
        self.endGameDialog:dismiss()
    end
    self.endGameDialog = nil
    self.gameNumber += 1
    self.computerStartPending = false
    self.debugPanel:hide()

    local white = view.myColor ~= "black"
    if white ~= self.isUserWhite then
        self.isUserWhite = white
        self:changeColor()
    end
    self.chessGame:startRemoteGame(white)
    -- our own online games are untimed; a live Lichess game has Lichess's
    -- clocks (the game on this Playdate keeps its clock in the save)
    if view.clock then
        local clock = ChessClock.remote(view.clock.increment, playdate.getCurrentTimeMilliseconds)
        self:setClock(clock.control, clock)
        clock:sync(view.clock.white, view.clock.black, view.ply)
    else
        self:setClock(nil)
    end
    self.history:reset(self.chessGame:getBoard())
    for _, uci in ipairs(moves) do
        local move = self.chessGame:applyRemoteMove(uci)
        if move == nil then break end
        self.history:push(move, self.chessGame:getBoard(), self.chessGame:getLastMoveText())
    end
    self.boardGrid:clear()
    self.capturedPieces:clear()
    self:stopThinkingView()
    self.coachNote:hide()
    self.moveGrid:clear()
    self.toast:dismiss()
    self:applyOnlineView(view)
    self:refreshViews()
    if self.undoMenuItem then
        self.undoMenuItem:setTitle("game options")
    end
    self.isGameReady = true
end

-- leave the online game on the board (before a game on this Playdate)
function ChessViewModel:exitOnlineGame()
    self.online:closeGame()
    self.online:setMode("off")
    self.onlineStatus:hide()
    self.onlineView = nil
    self.chessGame:endRemoteGame()
    if self.undoMenuItem then
        self.undoMenuItem:setTitle("undo move")
    end
end

-- the server's view of the game on the board: who's playing, whether it's
-- over, and the panel beside the board
---@param view GameView
function ChessViewModel:applyOnlineView(view)
    self.onlineView = view
    -- no moves until someone joins, nor after the game ends
    self.chessGame.remotePaused = view.status ~= "active"
    local finished = view.status == "finished"
    self.chessGame:setServerResult(finished and view.result or nil, finished and view.reason or nil)
    self:showOnlineStatus()
end

function ChessViewModel:showOnlineStatus()
    local active = self.online:activeGame()
    if active and self.chessGame.remote then
        -- under the clocks in a live Lichess game, one line
        self.onlineStatus:setCompact(self.clock ~= nil)
        self.onlineStatus:showGame(active.view, self.online:hasPendingMove())
    end
end

-- a live Lichess game's clocks, as Lichess reported them just now
---@param view GameView
function ChessViewModel:syncOnlineClock(view)
    local clock = self.clock
    if not self.chessGame.remote or clock == nil or not clock.serverKept or view.clock == nil then return end
    clock:sync(view.clock.white, view.clock.black, view.ply)
    self.clockPanel:refresh()
end

-- a Lichess seek or challenge became a game: open it
---@param id string
function ChessViewModel:onLichessGameStarted(id)
    playGameStartSound()
    self.toast:show("Game on!", 45)
    self:openOnlineGame(id)
end

-- the opponent's moves arrived
---@param moves string[]
function ChessViewModel:onOnlineMoves(moves)
    if not self.chessGame.remote then return end
    self.offlineNoticeShown = false
    if self.history:viewLatest() then
        self:refreshViews()
    end
    for _, uci in ipairs(moves) do
        local move = self.chessGame:applyRemoteMove(uci)
        if move == nil then
            -- out of step with the server: reload the whole game
            self.online:refreshGame(true)
            return
        end
        self.boardGrid:clearSelection()
        self:addMoveToHistory(move)
    end
    playSoundForGame(self.chessGame)
end

-- the game's state changed on the server (joined, ended, draw offered...)
---@param view GameView
function ChessViewModel:onOnlineStatus(view)
    if not self.chessGame.remote then return end
    self.offlineNoticeShown = false
    local before = self.onlineView
    local wasOver = self.chessGame:isGameOver()
    self:applyOnlineView(view)
    if before and before.status == "waiting" and view.status == "active" then
        self.toast:show((view.opponent or "Someone") .. " joined!", 60)
        playGameStartSound()
    end
    if view.drawOffer == "opponent" and (before == nil or before.drawOffer ~= "opponent") then
        self.toast:show((view.opponent or "Your opponent") .. " offers a draw.\nMenu > game options", 120)
    end
    if not wasOver and self.chessGame:isGameOver() then
        playSoundForGame(self.chessGame)
        self:showEndGameDialog(self.chessGame:getStatus())
    end
end

---@param err OnlineError?
---@param what string
function ChessViewModel:onOnlineError(err, what)
    DebugLog.add("online error %s: %s (%s)", what, err and err.kind or "?", err and err.message or "")
    if err == nil then return end
    local text
    if err.kind == "offline" then
        if self.offlineNoticeShown then
            self:showOnlineStatus()
            return
        end
        self.offlineNoticeShown = true
        text = "Can't reach the server.\nTrying again..."
    elseif err.kind == "auth" then
        text = "Please choose your name again\nin the lobby."
    else
        text = err.message
    end
    if self.lobby:isShowing() then
        self.lobby:setMessage((text:gsub("\n", " ")))
    elseif self.chessGame.remote then
        self.toast:show(text, 90)
        self:showOnlineStatus()
    end
end

-- A on the board when it isn't the player's turn online
function ChessViewModel:explainOnlineWait()
    local view = self.onlineView
    if view and view.status == "waiting" then
        self.toast:show(view.visibility == "private" and ("Waiting for a friend to join.\nCode: " .. view.code)
            or "Waiting for someone to join.", 60)
    elseif self.online:hasPendingMove() then
        self.toast:show("Sending your move...", 30)
    else
        self.toast:show("Waiting for " .. (view and view.opponent or "your opponent") .. ".", 30)
    end
end

-- Menu > game options in an online game
---@return ChoiceDialog?
function ChessViewModel:showOnlineOptions()
    local view = self.onlineView
    if view == nil then return nil end
    local choices = {} ---@type Choice[]
    local function add(label, action)
        choices[#choices + 1] = { label = label, run = action }
    end
    local function done(err)
        if err == nil then self:showOnlineStatus() end
    end
    if view.status == "waiting" then
        add("Cancel this game", function()
            self.online:cancelGame(view.id, function(err)
                if err == nil then self:showLobby() end
            end)
        end)
    elseif view.status == "active" then
        if view.drawOffer == "opponent" then
            add("Accept draw", function() self.online:draw("accept", done) end)
            add("Decline draw", function() self.online:draw("decline", done) end)
        elseif view.drawOffer == nil then
            add("Offer a draw", function()
                self.online:draw("offer", function(err)
                    if err == nil then self.toast:show("Draw offered.", 45) end
                end)
            end)
        end
        if view.canAbort then
            add("Abort", function() self.online:abort(done) end)
        end
        add("Resign", function()
            local confirm = ChoiceDialog("Resign?", {
                { label = "Keep playing", run = function() end },
                { label = "Resign", run = function() self.online:resign(done) end },
            })
            self.lastChoiceDialog = confirm
            confirm:show()
        end)
    end
    add("Back to lobby", function() self:showLobby() end)
    local dialog = ChoiceDialog(view.source == "lichess" and "Lichess Game" or "Online Game", choices)
    self.lastChoiceDialog = dialog
    dialog:show()
    return dialog
end

-- what a difficulty level is, after choosing it in the menu
---@param level Level
---@return Toast
function ChessViewModel:showDifficultyToast(level)
    local difficultyToast = Toast(200, 25)
    local search = level.search:gsub("^%l", string.upper)
    difficultyToast:show(("%s: %s\nRated about %d\n%s\nMore: new game > About"):format(
        Levels.name(level), level.title, level.rating, search), 180)
    return difficultyToast
end

-- the system menu's items: for a game, difficulty / new game / undo (or
-- game options online); for puzzles, level / new game / skip. Called again
-- when the mode changes.
function ChessViewModel:setupMenu()
    local menu = playdate.getSystemMenu()
    menu:removeAllMenuItems()
    self.difficultyMenuItem = nil
    self.puzzleLevelMenuItem = nil
    self.undoMenuItem = nil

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

    self.difficultyMenuItem = menu:addOptionsMenuItem("Difficulty", Levels.keys(), self.difficulty, function(value)
        local level = Levels.get(value)
        if level == nil then return end

        self:showDifficultyToast(level)

        self.difficulty = value
        self.chessGame:setDifficulty(level)
        self.settings:set(SettingKeys.difficulty, value)
        self.settings:save()
    end)

    menu:addMenuItem("new game", function()
        self:showNewGameDialog()
    end)

    self.undoMenuItem = menu:addMenuItem("undo move", function()
        if self.lobby:isShowing() then
            return
        end
        if self.chessGame.remote then
            self:showOnlineOptions()
            return
        end
        if self.chessGame:isThinking() then
            self.toast:show("Wait for computers move.",30)
            return
        end
        self:undoMove()
    end)
    if self.chessGame.remote then
        self.undoMenuItem:setTitle("game options")
    end
end

---@param status GameStatus
function ChessViewModel:showEndGameDialog(status)
    if self.endGameDialog and self.endGameDialog:isShowing() then
        self.endGameDialog:dismiss()
    end
    local remote = self.chessGame.remote
    local endGameDialog = Dialog(200, 120, nil, nil, nil, nil,
        remote and "Ⓐ Online Lobby\nⒷ Dismiss" or "Ⓐ New Game\nⒷ Dismiss")
    self.endGameDialog = endGameDialog
    endGameDialog:setButtonCallbacks(
        -- a button clicked
        function ()
            endGameDialog:dismiss()
            if remote then
                self:showLobby()
                return
            end
            -- same kind of game again (two-player games start with white)
            self:newGame(self.twoPlayer or self.settings:get(SettingKeys.isUserWhite) ~= false, false)
        end,

        -- b button clicked
        function ()
            endGameDialog:dismiss()
        end
    )
    endGameDialog:setTitleAndDescription(self.isUserWhite, status)
    endGameDialog:show()
end

-- new game: against the computer (then pick a side), two players, or online
---@return ChoiceDialog
function ChessViewModel:showNewGameDialog()
    local choices = {
        { label = "vs Computer", run = function()
            self:showGameTypeDialog(function() self.lastDialog = self:showChooseColorDialog() end)
        end },
        { label = "Two Players", run = function()
            self:showGameTypeDialog(function() self:startTwoPlayerGame() end)
        end },
        { label = "Online", run = function() self:showLobby() end },
        { label = "Puzzles", run = function()
            self.lastDialog = self:showPuzzleLevelDialog()
        end },
        { label = "Learning mode", detail = self.learningMode and "On" or "Off", run = function()
            -- a switch: flip it and keep the list open on it
            self:setLearningMode(not self.learningMode)
            local again = self:showNewGameDialog()
            for i, choice in ipairs(again.choices) do
                if choice.label == "Learning mode" then again.selected = i end
            end
            again:markDirty()
        end },
        { label = "About", detail = "how strong?", run = function() self:showAbout() end },
        { label = "Report a problem", run = function() self:showReport() end },
    }
    if self.puzzle and self.gameSave:exists() then
        table.insert(choices, 1, { label = "Back to Your Game", run = function()
            self:leavePuzzles()
        end })
    end
    local dialog = ChoiceDialog("New Game", choices)
    self.lastChoiceDialog = dialog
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
    self.lastChoiceDialog = dialog
    dialog:show()
    return dialog
end

-- start (or switch to) a puzzle level, at its next puzzle
---@param level PuzzleLevel
---@param boardHoldsPuzzle boolean? the board still shows a puzzle (back from
---the lobby), not a game to save
function ChessViewModel:startPuzzles(level, boardHoldsPuzzle)
    if not self.isGameReady then
        self.toast:show("Wait for game to load.", 30)
        return
    end
    if self.endGameDialog and self.endGameDialog:isShowing() then
        self.endGameDialog:dismiss()
    end
    self.endGameDialog = nil
    self.lobbyFromPuzzles = nil
    if self.lobby:isShowing() then
        self.lobby:hide()
        self.online:setMode("off")
    end
    if not self.puzzle then
        -- keep the game in progress (with its clock), to come back to; an
        -- online game is kept by the server
        if not boardHoldsPuzzle then
            self:saveGame()
        end
        if self.chessGame.remote then
            self:exitOnlineGame()
        end
        self.chessGame:stopThinking()
        self:stopThinkingView()
        self.coachNote:hide()
        self:setClock(nil)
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

-- how strong the computer is (from the New Game dialog; B goes back to it)
---@return AboutScreen
function ChessViewModel:showAbout()
    self.about:show(function() self:showNewGameDialog() end)
    return self.about
end

---@return ReportScreen
function ChessViewModel:showReport()
    self.report:show(function() self:showNewGameDialog() end)
    return self.report
end

-- send a bug report (debug/BugReport.lua) to the server: the log, the saved
-- files (the game on the board saved first) and the player's description.
-- done(code) when the server has it, done(nil, message) if not.
---@param description string
---@param done fun(code: string?, message: string?)
function ChessViewModel:sendReport(description, done)
    self:saveGame()
    self.settings:save()
    DebugLog.add("sending a bug report (%d characters of description)", #description)
    DebugLog.flush()

    local metadata = playdate.metadata or {}
    -- not in every SDK's type definitions, so looked up by name
    local systemInfo = rawget(playdate, "systemInfo") or {}
    local apiVersion = playdate.apiVersion()
    local game = self.chessGame
    local mode = self.puzzle and "puzzles" or (game.remote and "online")
        or (self.twoPlayer and "two players") or "vs computer"
    local fenOk, fen = pcall(function() return game.game:fen() end)
    local meta = {
        version = metadata.version,
        buildNumber = metadata.buildNumber,
        bundleID = metadata.bundleID,
        apiVersion = apiVersion,
        sdk = systemInfo.sdk,
        osBuild = systemInfo.buildtime,
        simulator = rawget(playdate, "isSimulator") == true or rawget(playdate, "isSimulator") == 1,
        sentAt = playdate.getSecondsSinceEpoch(),
        luaMemoryKB = math.floor(collectgarbage("count")),
        battery = math.floor(playdate.getBatteryPercentage()),
        mode = mode,
        difficulty = self.difficulty,
        fen = fenOk and fen or nil,
        previousCleanExit = DebugLog.previousCleanExit,
    }
    local ok, report, body = pcall(BugReport.build, playdate.datastore.read, json.encode, meta, description)
    if not ok then
        DebugLog.add("ERROR building the bug report: %s", tostring(report))
        done(nil, "Couldn't put the report together.")
        return
    end
    self.online.api:sendReport(body, function(result, err)
        if result and type(result.code) == "string" then
            DebugLog.add("bug report sent: %s", result.code)
            done(result.code)
            return
        end
        DebugLog.add("bug report not sent: %s %s", err and err.kind or "?", err and err.message or "")
        if err and (err.kind == "offline" or err.kind == "denied") then
            done(nil, err.message .. " Try again on wifi, or copy the files with Settings > System > "
                .. "Reboot to Data Disk (Data/" .. tostring(metadata.bundleID) .. ").")
        else
            done(nil, err and err.message or "The server didn't take the report.")
        end
    end)
end

-- the clock for the game about to start: untimed, or a time control; then
-- onChosen(). B goes back to the new game dialog.
---@param onChosen fun()
---@return ChoiceDialog
function ChessViewModel:showGameTypeDialog(onChosen)
    local choices = { { label = "No clock", run = function()
        self:setTimeControl("none")
        onChosen()
    end } }
    local selected = 1
    for _, control in ipairs(ChessClock.CONTROLS) do
        choices[#choices + 1] = { label = control.label, detail = control.detail, run = function()
            self:setTimeControl(control.key)
            onChosen()
        end }
        if control.key == self.timeControlKey then
            selected = #choices
        end
    end
    local dialog = ChoiceDialog("Game Type", choices, function() self:showNewGameDialog() end)
    dialog.selected = selected
    self.lastChoiceDialog = dialog
    dialog:show()
    return dialog
end

-- the clock for the next new game ("none" or a ChessClock.CONTROLS key), remembered
---@param key string
function ChessViewModel:setTimeControl(key)
    self.timeControlKey = ChessClock.control(key) and key or "none"
    self.settings:set(SettingKeys.timeControl, self.timeControlKey)
    self.settings:save()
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

-- ---------- clocks (timed games)

-- use these clocks (a new pair for `control` if none given), or none
---@param control TimeControl?
---@param clock ChessClock?
function ChessViewModel:setClock(control, clock)
    if control == nil then
        self.clock = nil
        self.clockPanel:hide()
        return
    end
    self.clock = clock or ChessClock.new(control, playdate.getCurrentTimeMilliseconds)
    -- stopped until the game is ready (updateClock starts it)
    self.clock:pause()
    self.clockPanel:show(self.clock)
end

-- a move was made on the board: switch clocks
function ChessViewModel:clockMoved()
    if self.clock then
        self.clock:moved()
    end
end

-- While the computer thinks: dots and a progress line in the move list
-- cell its move will go in, and in learning mode the move it's leaning
-- towards framed on the board. Called every frame while it thinks.
function ChessViewModel:updateThinkingView()
    local game = self.chessGame
    if not game:isComputerThinking() then
        self:stopThinkingView()
        return
    end
    self.moveGrid:setThinking(true, game:thinkingProgress())
    self.boardGrid:showConsideredMove(self.learningMode and game:consideredMove() or nil)
end

function ChessViewModel:stopThinkingView()
    self.moveGrid:setThinking(false)
    self.boardGrid:showConsideredMove(nil)
end

-- learning mode: after the computer's move, how it chose it (beside the
-- board under the move list, or one line under the clocks in timed games)
function ChessViewModel:showCoachNote()
    local note = self.learningMode and self.chessGame:computerMoveNote()
    if not note or self.chessGame.remote or self.twoPlayer then
        self.coachNote:hide()
        return
    end
    if self.clock then
        self.coachNote:show(note, 187, true)
    else
        self.coachNote:show(note, 159)
    end
end

---@param on boolean
function ChessViewModel:setLearningMode(on)
    self.learningMode = on
    self.settings:set(SettingKeys.learningMode, on)
    self.settings:save()
    if not on then
        self.coachNote:hide()
        self.boardGrid:showConsideredMove(nil)
    end
end

-- the most the computer should think about its move: a slice of its time
-- left plus most of the increment, so it doesn't lose on time (nil when
-- its clock isn't running yet, or there's no clock)
---@return number? seconds
function ChessViewModel:computerTimeBudget()
    local clock = self.clock
    if clock == nil or not clock:started() then
        return nil
    end
    local left = clock:timeLeft(clock.sideToMove) / 1000
    local budget = left / 30 + clock.control.incrementMs / 1000 * 0.8
    return math.min(budget, left * 0.4)
end

-- every frame: run the clock while the game is being played, redraw it,
-- and end the game when a side runs out of time
function ChessViewModel:updateClock()
    local clock = self.clock
    if clock == nil then return end
    local game = self.chessGame
    if clock.serverKept then
        -- a live Lichess game: its clocks tick between polls; Lichess ends
        -- the game on time
        if game.remote and not game:isGameOver() and not self.lobby:isShowing() then
            clock:resume()
        else
            clock:pause()
        end
        self.clockPanel:refresh()
        return
    end
    local playing = self.isGameReady and not game.remote and not game:isGameOver()
        and not game:isGameLoading() and not self.lobby:isShowing() and not self.about:isShowing()
        and not self.report:isShowing()
    if playing then
        clock:resume()
        local side = clock:flagged()
        if side ~= nil then
            clock:pause()
            self:stopThinkingView()
            self.boardGrid:clearSelection()
            self.gameNumber += 1    -- drop the computer's pending turn, if any
            self.computerStartPending = false
            game:setOutOfTime(side)
            playGameEndSound()
            self:showEndGameDialog(game:getStatus())
        end
    else
        clock:pause()
    end
    self.clockPanel:refresh()
end

-- the system menu opened or the device is locking: stop the clock now (it
-- starts again on the next frame of play)
function ChessViewModel:onPause()
    if self.clock then
        self.clock:pause()
    end
end

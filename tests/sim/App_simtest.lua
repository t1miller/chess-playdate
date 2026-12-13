-- App-level tests: run the whole game through ChessViewModel and check
-- the board, move list and save, with screenshots along the way.

import "ChessViewModel"
import "game/Board"
import "game/GameHistory"

local START <const> = "rnbqkbnr\npppppppp\n........\n........\n........\n........\nPPPPPPPP\nRNBQKBNR\n"

-- created by the first app test, then shared
local vm ---@type ChessViewModel

local function waitForGameReady()
    SimTest.waitUntil(function() return vm.isGameReady end, 30, "game to be ready")
end

-- move the cursor to an absolute square and press A
local function clickSquare(square)
    vm.boardGrid:setCursorSquare(square)
    vm:gameStateMachine()
end

local function userMove(from, to)
    clickSquare(from)
    clickSquare(to)
end

-- after a user move: wait for the animation, then the computer's reply
local function waitForComputerReply()
    SimTest.waitUntil(function()
        local last = vm.chessGame:getLastMove()
        return last ~= nil and not last.byUser and not vm.chessGame:isComputerThinking()
    end, 60, "computer reply")
    SimTest.waitFrames(15) -- let the reply animation finish
end

-- after animations settle, every piece sprite on screen must match the
-- board BoardGrid is showing: same piece, resting on its square
local function expectSpritesMatchBoard(description)
    SimTest.waitFrames(15)
    local grid = vm.boardGrid
    for row = 1, 8 do
        for col = 1, 8 do
            local want = grid:getPieceAt(row, col)
            local piece = grid:pieceSpriteAt(row, col)
            local where = ("%s: screen %d,%d"):format(description, row, col)
            if want == Board.EMPTY then
                SimTest.expect(piece == nil, where .. " to be empty, sprite shows " .. tostring(piece and piece.pieceChar))
            else
                SimTest.expect(piece ~= nil, where .. " has a sprite")
                ---@cast piece Piece
                SimTest.expectEq(piece.pieceChar, want, where .. " piece")
                local x, y = grid:pieceXY(row, col)
                SimTest.expect(piece.x == x and piece.y == y,
                    ("%s sprite at %s,%s, square is at %s,%s"):format(where, tostring(piece.x), tostring(piece.y), x, y))
            end
        end
    end
end

-- the index of the choice with this label in a list dialog
---@param dialog ChoiceDialog
---@param label string
---@return integer
local function choiceIndex(dialog, label)
    for i, choice in ipairs(dialog.choices) do
        if choice.label == label then return i end
    end
    error("no choice " .. label)
end

local function startAppGame(isUserWhite)
    if vm == nil then
        vm = ChessViewModel()
    end
    if vm.twoPlayer then
        -- back to playing the computer after a two-player test
        waitForGameReady()
        vm.twoPlayer = false
        vm:newGame(isUserWhite, false)
    end
    if vm.isUserWhite ~= isUserWhite or vm.isGameReady then
        waitForGameReady()
        vm:newGame(isUserWhite, false)
    end
    waitForGameReady()
end

SimTest.add("app: launches as white with the starting position", function()
    startAppGame(true)
    SimTest.expectEq(vm.boardGrid:getBoard(), START, "visible board")
    -- white at the bottom: screen row 8, column 1 is a1
    SimTest.expectEq(vm.boardGrid:getPieceAt(8, 1), "R", "bottom-left is a white rook")
    SimTest.expectEq(vm.boardGrid:getPieceAt(1, 5), "k", "black king on e8 at the top")
    SimTest.screenshot("01_start_white")
end)

SimTest.add("app: user move, computer reply, move list", function()
    startAppGame(true)
    userMove("e2", "e4")
    SimTest.expectEq(Board.pieceAt(vm.chessGame:getBoard(), 5, 4), "P", "pawn on e4")
    waitForComputerReply()
    SimTest.expectEq(vm.boardGrid:getBoard(), vm.chessGame:getBoard(), "view shows the engine's board")
    local moves = vm.moveGrid.moveList
    SimTest.expectEq(#moves, 1, "one row in the move list")
    SimTest.expect(string.find(moves[1][1], "e4", 1, true) ~= nil, "first move mentions e4, got '" .. tostring(moves[1][1]) .. "'")
    SimTest.screenshot("02_after_e4_white")
end)

SimTest.add("app: crank back through history and return", function()
    startAppGame(true)
    userMove("d2", "d4")
    waitForComputerReply()
    vm:stepHistory(-1)
    SimTest.expectEq(vm.moveGrid.highlightRow, 1, "one back: newest row highlighted")
    SimTest.expectEq(vm.moveGrid.highlightCol, 1, "one back: white's move highlighted")
    vm:stepHistory(-1)
    SimTest.expectEq(vm.boardGrid:getBoard(), START, "two steps back is the start")
    SimTest.expectEq(vm.moveGrid.highlightRow, nil, "nothing highlighted at the start")
    SimTest.expectEq(vm.capturedPieces.missingPieces.p, 0, "captured pieces follow the view")
    vm:stepHistory(-1)
    SimTest.expectEq(vm.history:getViewIndex(), 0, "can't step before the start")
    expectSpritesMatchBoard("cranked to the start")
    SimTest.screenshot("05_cranked_to_start")
    vm:stepHistory(1)
    vm:stepHistory(1)
    SimTest.expectEq(vm.boardGrid:getBoard(), vm.chessGame:getBoard(), "back to the current position")
    SimTest.expectEq(vm.moveGrid.highlightCol, 2, "black's reply highlighted")
    -- pressing A while viewing history returns to the latest position first
    vm:stepHistory(-1)
    clickSquare("a2")
    SimTest.expect(vm.history:isViewingLatest(), "A returns to the latest position")
end)

SimTest.add("app: undo restores the start", function()
    startAppGame(true)
    userMove("g1", "f3")
    waitForComputerReply()
    vm:undoMove()
    SimTest.waitFrames(15)
    SimTest.expectEq(vm.chessGame:getBoard(), START, "engine board")
    SimTest.expectEq(vm.boardGrid:getBoard(), START, "visible board")
    SimTest.expectEq(vm.chessGame:getStatus(), GAME_STATUS.NEW_GAME, "status")
end)

SimTest.add("app: playing black flips the board and the computer opens", function()
    startAppGame(false)
    waitForComputerReply()
    -- black at the bottom: screen row 8, column 1 is h8, row 1 column 1 is h1
    SimTest.expectEq(vm.boardGrid:getPieceAt(8, 1), "r", "bottom-left is a black rook (h8)")
    SimTest.expectEq(vm.boardGrid:getPieceAt(1, 1), "R", "top-left is a white rook (h1)")
    SimTest.expectEq(vm.boardGrid:getPieceAt(8, 4), "k", "black king on e8, 4th column from the left")
    SimTest.screenshot("03_black_after_computer_opens")

    userMove("e7", "e5")
    SimTest.expectEq(Board.pieceAt(vm.chessGame:getBoard(), 5, 5), "p", "black pawn on e5")
    waitForComputerReply()
    SimTest.expectEq(vm.boardGrid:getBoard(), vm.chessGame:getBoard(), "view shows the engine's board")
    expectSpritesMatchBoard("black after e5")
    SimTest.screenshot("04_black_after_e5")
end)

SimTest.add("app: save as black writes absolute boards", function()
    startAppGame(false)
    waitForComputerReply()
    userMove("e7", "e5")
    waitForComputerReply()
    vm:saveGame()
    local saved = GameSave()
    SimTest.expect(saved:exists(), "save file written")
    local historyData = saved:get(GAME_SAVE_KEYS.History)
    SimTest.expectEq(historyData.boards[#historyData.boards], vm.chessGame:getBoard(), "last saved board is absolute")
end)

SimTest.add("app: move list scrolls to keep the viewed move visible", function()
    startAppGame(true)
    for _, m in ipairs({ { "a2", "a3" }, { "b2", "b3" }, { "c2", "c3" }, { "h2", "h3" }, { "g2", "g3" } }) do
        userMove(m[1], m[2])
        waitForComputerReply()
    end
    SimTest.expectEq(#vm.moveGrid.moveList, 5, "five rows")
    SimTest.expectEq(vm.moveGrid.highlightRow, 1, "latest move on the top row")
    for _ = 1, 9 do vm:stepHistory(-1) end
    SimTest.expectEq(vm.history:getViewIndex(), 1, "viewing after white's first move")
    SimTest.expectEq(vm.moveGrid.moveListOffset, 1, "scrolled down one row")
    SimTest.expectEq(vm.moveGrid.highlightRow, 4, "first move on the bottom visible row")
    SimTest.expectEq(vm.moveGrid.highlightCol, 1, "white's move")
    expectSpritesMatchBoard("cranked back 9 moves")
    SimTest.screenshot("06_move_list_scrolled")
    vm.history:viewLatest()
    vm:refreshViews()
    SimTest.expectEq(vm.moveGrid.highlightRow, 1, "back to the top")
end)

SimTest.add("app: undo removes two moves from the history", function()
    startAppGame(true)
    userMove("e2", "e4")
    waitForComputerReply()
    userMove("d2", "d3")
    waitForComputerReply()
    local boardAfterFirstPair = vm.history.boards[3]
    vm:undoMove()
    SimTest.waitFrames(15)
    SimTest.expectEq(vm.history:length(), 2, "two half-moves left")
    SimTest.expectEq(vm.boardGrid:getBoard(), boardAfterFirstPair, "board after the first pair")
    SimTest.expectEq(vm.chessGame:getBoard(), boardAfterFirstPair, "engine agrees")
    SimTest.expectEq(#vm.moveGrid.moveList, 1, "one move row left")
    expectSpritesMatchBoard("after undo")
end)

SimTest.add("app: history survives save and load", function()
    startAppGame(true)
    userMove("e2", "e4")
    waitForComputerReply()
    userMove("g1", "f3")
    waitForComputerReply()
    local board = vm.chessGame:getBoard()
    local rows = vm.history:getMoveRows()
    vm:saveGame()

    -- wipe the in-memory history, then load from the file on disk
    vm.history = GameHistory.new(START)
    vm.gameSave = GameSave()
    vm:loadPrevGame()
    SimTest.expectEq(vm.history:length(), 4, "four half-moves restored")
    SimTest.expectEq(vm.history:getLatestBoard(), board, "latest board restored")
    SimTest.expectEq(vm.boardGrid:getBoard(), board, "board shown")
    SimTest.expectEq(vm.history:getMoveRows()[2][1], rows[2][1], "move text restored")
    vm:stepHistory(-1)
    SimTest.expectEq(vm.history:getViewIndex(), 3, "can crank back through the loaded history")
    expectSpritesMatchBoard("loaded game, one step back")
    vm.history:viewLatest()
end)

-- what a player does: change the difficulty, start a new game from the
-- menu, and expect the computer to answer at that level
SimTest.add("app: computer replies at level 4 after a new game as white", function()
    startAppGame(true)
    vm.chessGame:setDifficulty(assert(Levels.get("level 4")))
    vm:newGame(true, false)
    waitForGameReady()
    userMove("e2", "e4")
    waitForComputerReply()
    SimTest.expectEq(vm.history:length(), 2, "computer answered e4")
    SimTest.expect(not vm.chessGame:isComputersTurn(), "back to the user")
end)

SimTest.add("app: computer opens at level 6 as white when the user plays black", function()
    startAppGame(true)
    vm.chessGame:setDifficulty(assert(Levels.get("level 6")))
    vm:newGame(false, false)
    waitForGameReady()
    waitForComputerReply()
    SimTest.expectEq(vm.history:length(), 1, "computer opened")
    userMove("e7", "e5")
    waitForComputerReply()
    SimTest.expectEq(vm.history:length(), 3, "computer answered e5")
    vm.chessGame:setDifficulty(assert(Levels.get("level 1")))
end)

local function runDebugAction(label)
    for i, action in ipairs(vm:debugActions()) do
        if action.label == label then
            vm.debugPanel.selected = i
            vm.debugPanel:runSelected()
            return vm.debugPanel.message
        end
    end
    error("no debug action " .. label)
end

SimTest.add("app: debug panel shows state and runs actions", function()
    startAppGame(true)
    vm.debugPanel:toggle()
    SimTest.expect(vm.debugPanel:isShowing(), "B opens the panel")
    local info = vm:debugInfo()
    SimTest.expect(#info >= 5, "info lines")
    SimTest.expect(info[1]:find("Turn: you", 1, true) ~= nil, "it's the user's turn: " .. info[1])
    SimTest.screenshot("07_debug_panel")

    SimTest.expectEq(runDebugAction("Computer: move now"), "it's your turn", "no computer move on the user's turn")

    runDebugAction("Position: you have mate in one")
    SimTest.expectEq(vm.chessGame:getStatus(), GAME_STATUS.NEW_GAME, "position loaded")
    vm.debugPanel:toggle()
    SimTest.expect(not vm.debugPanel:isShowing(), "B closes the panel")
    userMove("e7", "g7")
    SimTest.waitFrames(15)
    SimTest.expectEq(vm.chessGame:getStatus(), GAME_STATUS.USER_WON, "user mates")

    vm.debugPanel:toggle()
    runDebugAction("Position: computer has mate in one")
    vm.debugPanel:toggle()
    -- (Ethereal may pick a slower mate at low depth, so don't insist on mate)
    SimTest.waitUntil(function()
        local last = vm.chessGame:getLastMove()
        return last ~= nil and not last.byUser and not vm.chessGame:isComputerThinking()
    end, 30, "computer's move")
    SimTest.expect(vm.chessGame.lastSearch ~= nil and vm.chessGame.lastSearch.source == "engine", "found by the engine")
    SimTest.expect(vm:debugInfo()[3]:find("engine", 1, true) ~= nil, "panel shows the search: " .. vm:debugInfo()[3])

    local saved = playdate.datastore.read("debuglog")
    SimTest.expect(saved ~= nil and #saved.lines > 3, "debug log saved")
end)

-- the computer's turn must not depend on the user's piece finishing its
-- slide: cranking back right after a move redraws that square
SimTest.add("app: computer still replies if the board is cranked during the move animation", function()
    startAppGame(true)
    local logLines = #DebugLog.lines
    userMove("e2", "e4")
    vm:stepHistory(-1)   -- crank back before the pawn lands
    vm:stepHistory(1)
    waitForComputerReply()
    SimTest.expectEq(vm.history:length(), 2, "computer answered")
    -- answered by the normal path, not rescued by the stuck-turn watchdog
    for i = logLines + 1, #DebugLog.lines do
        SimTest.expect(not DebugLog.lines[i]:find("stuck", 1, true), "no stuck turn: " .. DebugLog.lines[i])
    end
end)

-- press a button through the view model's real input handler
local function press(button)
    vm.inputHandler[button .. "ButtonDown"]()
    if vm.inputHandler[button .. "ButtonUp"] then vm.inputHandler[button .. "ButtonUp"]() end
end

SimTest.add("app: smart cursor jumps between movable pieces and targets", function()
    startAppGame(true)
    vm.boardGrid:setCursorSquare("e2")
    vm.boardGrid:moveCursor(0, 1)                 -- right
    SimTest.expectEq(vm.boardGrid:getCursorSquare(), "f2", "right: next movable piece")
    vm.boardGrid:moveCursor(1, 0)                 -- down
    SimTest.expectEq(vm.boardGrid:getCursorSquare(), "g1", "down: the knight below")
    press("A")
    SimTest.expectEq(vm.boardGrid:getSelected(), "g1", "A picks up the knight")
    vm.boardGrid:moveCursor(-1, 0)                -- up
    local target = vm.boardGrid:getCursorSquare()
    SimTest.expect(target == "f3" or target == "h3", "up: jumps to a knight target, got " .. target)
    vm.boardGrid:moveCursor(0, 1)                 -- right
    SimTest.expectEq(vm.boardGrid:getCursorSquare(), "h3", "right: the other target")
    vm.boardGrid:moveCursor(0, 1)
    SimTest.expectEq(vm.boardGrid:getCursorSquare(), "h3", "no target further right")
    -- the cursor sprite really gets there (it slides)
    SimTest.waitFrames(6)
    local wantX, wantY = vm.boardGrid:cursorXY(vm.boardGrid:squareNameToScreen("h3"))
    local x, y = vm.boardGrid:cursorSpritePosition()
    SimTest.expect(x == wantX and y == wantY, ("cursor drawn at %s,%s, h3 is at %d,%d"):format(x, y, wantX, wantY))
    press("B")
    SimTest.expectEq(vm.boardGrid:getSelected(), nil, "B puts the knight down")
    SimTest.expectEq(vm.history:length(), 0, "nothing moved")

    vm.boardGrid:setCursorSquare("g1")
    press("A")
    vm.boardGrid:moveCursor(0, -1)                -- left
    SimTest.expectEq(vm.boardGrid:getCursorSquare(), "f3", "left: f3")
    press("A")
    SimTest.expectEq(vm.boardGrid:getSelected(), nil, "selection cleared after moving")
    SimTest.expectEq(Board.pieceAt(vm.chessGame:getBoard(), 6, 3), "N", "knight on f3")
    waitForComputerReply()
end)

SimTest.add("app: A on a piece that can't move does nothing", function()
    startAppGame(true)
    vm.boardGrid:setCursorSquare("e1")            -- the king is boxed in
    press("A")
    SimTest.expectEq(vm.boardGrid:getSelected(), nil, "no selection")
    vm.boardGrid:setCursorSquare("e4")            -- an empty square
    press("A")
    SimTest.expectEq(vm.boardGrid:getSelected(), nil, "still none")
end)

SimTest.add("app: B with nothing selected gives a hint that A plays", function()
    startAppGame(true)
    press("B")
    -- (at the start the hint comes from the opening book, so it can be
    -- ready at once; the next test covers a hint the engine thinks about)
    SimTest.waitUntil(function() return vm.boardGrid:getSelected() ~= nil end, 10, "hint")
    local hint = assert(vm.chessGame.hint, "a hint was found")
    SimTest.expectEq(vm.boardGrid:getSelected(), hint:sub(1, 2), "hint's piece is picked up")
    SimTest.expectEq(vm.boardGrid:getCursorSquare(), hint:sub(3, 4), "cursor on the hint's target")
    press("A")
    SimTest.expectEq(vm.chessGame.game.moves[1], hint:sub(1, 4), "A plays the hint")
    waitForComputerReply()
end)

SimTest.add("app: holding B opens the debug panel; a tap doesn't", function()
    startAppGame(true)
    vm.inputHandler.BButtonDown()
    vm.inputHandler.BButtonHeld()
    SimTest.expect(vm.debugPanel:isShowing(), "held B opens the panel")
    vm.debugPanel:hide()
    vm.inputHandler.BButtonUp()
    SimTest.expect(not vm.chessGame:isThinking(), "releasing a held B doesn't ask for a hint")
    -- the B release after the panel closes with its own B press is ignored
    vm.inputHandler.BButtonUp()
    SimTest.expect(not vm.chessGame:isThinking(), "a stray release doesn't either")
end)

SimTest.add("app: a hint from the engine blocks moves while it thinks", function()
    startAppGame(true)
    vm:loadPosition("r1b2rk1/2q1b1pp/p2ppn2/1p6/3QP3/1BN1B3/PPP3PP/R4RK1 w - - 0 1")
    press("B")
    SimTest.expect(vm.chessGame:isThinking(), "the engine is working on a hint")
    SimTest.expect(not vm.chessGame:moveUser("a2", "a3"), "no moves while it thinks")
    press("A")                                       -- shows "thinking", does nothing
    SimTest.expectEq(vm.chessGame.game:moveCount(), 0, "nothing played")
    SimTest.waitUntil(function() return not vm.chessGame:isThinking() end, 10, "hint")
    local hint = assert(vm.chessGame.hint, "a hint was found")
    SimTest.expectEq(vm.boardGrid:getSelected(), hint:sub(1, 2), "hint's piece is picked up")
end)

-- a two-player (pass and play) game, started the way the menu does
local function startTwoPlayerGame()
    startAppGame(true)
    vm:startTwoPlayerGame()
    waitForGameReady()
end

-- after a move in a two-player game: the piece lands, then the board turns
local function waitForFlip()
    SimTest.waitUntil(function() return not vm.computerStartPending end, 5, "board to turn")
    SimTest.waitFrames(15)
end

SimTest.add("app: two players take turns and the board turns each move", function()
    startTwoPlayerGame()
    SimTest.expect(vm.twoPlayer and vm.chessGame.twoPlayer, "two-player game")
    SimTest.expectEq(vm.boardGrid:getPieceAt(8, 1), "R", "white at the bottom first")

    userMove("e2", "e4")
    waitForFlip()
    SimTest.expect(not vm.isUserWhite, "board turned to black")
    SimTest.expectEq(vm.boardGrid:getPieceAt(8, 1), "r", "black at the bottom")
    SimTest.expectEq(vm.history:length(), 1, "no computer move")
    SimTest.screenshot("08_two_players_black_to_move")

    userMove("e7", "e5")
    waitForFlip()
    SimTest.expect(vm.isUserWhite, "board turned back to white")
    SimTest.expectEq(vm.history:length(), 2, "still no computer move")
    SimTest.waitFrames(40)
    SimTest.expectEq(vm.history:length(), 2, "the computer never joins in")

    vm:undoMove()
    SimTest.waitFrames(15)
    SimTest.expectEq(vm.history:length(), 1, "undo takes back one move")
    SimTest.expect(not vm.isUserWhite, "and turns the board back to black")
end)

SimTest.add("app: two-player checkmate names the winner", function()
    startTwoPlayerGame()
    for _, m in ipairs({ { "f2", "f3" }, { "e7", "e5" }, { "g2", "g4" }, { "d8", "h4" } }) do
        userMove(m[1], m[2])
        waitForFlip()
    end
    SimTest.expectEq(vm.chessGame:getStatus(), GAME_STATUS.BLACK_WON, "fool's mate: black won")
    SimTest.expect(vm.chessGame:isGameOver(), "game over")
end)

SimTest.add("app: a two-player game is saved and loaded as one", function()
    startTwoPlayerGame()
    userMove("d2", "d4")
    waitForFlip()
    vm:saveGame()
    vm.twoPlayer = false
    vm.gameSave = GameSave()
    SimTest.expect(vm:loadPrevGame(), "loaded")
    SimTest.expect(vm.twoPlayer and vm.chessGame.twoPlayer, "still a two-player game")
    SimTest.expect(not vm.isUserWhite, "black to move at the bottom")
    SimTest.expect(not vm.chessGame:isComputersTurn(), "no computer turn")
end)

SimTest.add("app: the new game dialog offers the computer, two players or puzzles", function()
    startAppGame(true)
    -- the choices
    local labels = {}
    for i, choice in ipairs(vm:showNewGameDialog().choices) do labels[i] = choice.label end
    vm.lastChoiceDialog:dismiss()
    SimTest.expectEq(table.concat(labels, ", "), "vs Computer, Two Players, Online, Puzzles, Learning mode, About, Report a problem", "choices")
    -- second choice: two players
    local dialog = vm:showNewGameDialog()
    dialog:choose(2)
    -- then the game type: no clock
    vm.lastChoiceDialog:choose(1)
    waitForGameReady()
    SimTest.expect(vm.twoPlayer, "two players chosen")
    SimTest.expect(not dialog:isShowing(), "dialog closed")
    -- first choice: the computer, then B: play black
    local computerDialog = vm:showNewGameDialog()
    computerDialog:choose(1)
    vm.lastChoiceDialog:choose(1)
    local sideDialog = assert(vm.lastDialog, "side dialog shown")
    ---@cast sideDialog Dialog
    SimTest.expect(sideDialog:isShowing(), "asks which side")
    sideDialog.dialogBoxInputHandler.BButtonDown()
    waitForGameReady()
    SimTest.expect(not vm.twoPlayer and not vm.isUserWhite, "playing the computer as black")
    SimTest.expect(not sideDialog:isShowing(), "side dialog closed")
end)

-- is this sprite still on screen?
local function isShown(sprite)
    for _, s in ipairs(playdate.graphics.sprite.getAllSprites()) do
        if s == sprite then return true end
    end
    return false
end

SimTest.add("app: castling slides the rook as well as the king", function()
    startAppGame(true)
    vm:loadPosition("4k3/8/8/8/8/8/8/4K2R w K - 0 1")
    SimTest.waitFrames(2)
    userMove("e1", "g1")
    local grid = vm.boardGrid
    local king = grid:pieceSpriteAt(grid:squareNameToScreen("g1"))
    local rook = grid:pieceSpriteAt(grid:squareNameToScreen("f1"))
    SimTest.expect(king ~= nil and rook ~= nil, "king and rook sprites")
    ---@cast king Piece
    ---@cast rook Piece
    local rookX = grid:pieceXY(grid:squareNameToScreen("f1"))
    SimTest.expect(rook.x > rookX, ("rook starts from h1's side (x %s, f1 is at %d)"):format(rook.x, rookX))
    SimTest.expect(grid:isAnimating(), "pieces sliding")
    SimTest.waitUntil(function() return not grid:isAnimating() end, 2, "slides to finish")
    SimTest.expectEq(rook.x, rookX, "rook lands on f1")
    expectSpritesMatchBoard("after castling")
end)

SimTest.add("app: a captured piece stays until the piece taking it lands", function()
    startAppGame(true)
    vm:loadPosition("4k3/8/8/3p4/4P3/8/8/4K3 w - - 0 1")
    SimTest.waitFrames(2)
    local grid = vm.boardGrid
    local victim = grid:pieceSpriteAt(grid:squareNameToScreen("d5"))
    SimTest.expect(victim ~= nil and victim.pieceChar == "p", "black pawn on d5")
    userMove("e4", "d5")
    SimTest.expect(isShown(victim), "the captured pawn is still drawn while the capture slides")
    SimTest.waitUntil(function() return not grid:isAnimating() end, 2, "slide to finish")
    SimTest.expect(not isShown(victim), "and gone once it lands")
    waitForComputerReply()
    expectSpritesMatchBoard("after the capture")
end)

SimTest.add("app: a quick d-pad tap moves the cursor even if released at once", function()
    startAppGame(true)
    vm.boardGrid:setCursorSquare("e2")
    -- pressed and released before the game sees the button held
    vm.boardGrid.boardGridInputHandler.rightButtonDown()
    vm.boardGrid.boardGridInputHandler.rightButtonUp()
    SimTest.expectEq(vm.boardGrid:getCursorSquare(), "f2", "moved on the press")
    SimTest.waitFrames(15)
    SimTest.expectEq(vm.boardGrid:getCursorSquare(), "f2", "and only once")
end)

-- ---------- online play, against a scripted server
--
-- The game's network transport is swapped for a fake: requests wait until
-- the test answers them, the way server/src/api.ts would.

local function fakeServer()
    local f = { pending = {} }
    function f:request(method, path, headers, body, onDone)
        self.pending[#self.pending + 1] = { method = method, path = path, headers = headers,
            body = body and json.decode(body), onDone = onDone }
    end
    -- wait for a request to `path` (a prefix), answer it, and return it
    function f:answer(path, status, reply)
        local request
        SimTest.waitUntil(function()
            for i, r in ipairs(self.pending) do
                if r.path:sub(1, #path) == path then
                    request = table.remove(self.pending, i)
                    return true
                end
            end
            return false
        end, 10, "a request to " .. path)
        request.onDone(status, json.encode(reply))
        return request
    end
    return f
end

---@param fields table
---@param more table? applied after `fields`
local function onlineGame(fields, more)
    local v = { id = "g1", code = "WXYZ", visibility = "open", status = "active", myColor = "black",
        opponent = "bob", yourTurn = false, ply = 0, updatedAt = 1 }
    for k, val in pairs(fields) do v[k] = val end
    for k, val in pairs(more or {}) do v[k] = val end
    return v
end

SimTest.add("app: lobby shows typed names and join codes beside the keyboard", function()
    startAppGame(true)
    local server = fakeServer()
    local api = OnlineApi.new(server, { encode = json.encode, decode = json.decode })
    local store = { read = function() return nil end, write = function() end }
    local online = OnlineGames.new(api, store, playdate.getCurrentTimeMilliseconds, OnlineConfig)
    local lobby = LobbyScreen(online, { close = function() end, openGame = function() end })
    lobby:show()
    local keyboard = playdate.keyboard

    -- Change only the last letter. The keyboard selection and character
    -- count stay the same, so a pixel change must come from the preview.
    local function preview(prefix, shot)
        lobby:activate()
        SimTest.waitFrames(15)
        keyboard.text = prefix .. "i"
        keyboard.textChangedCallback()
        SimTest.waitFrames(2)
        local before = playdate.graphics.getDisplayImage()
        keyboard.text = prefix .. "z"
        keyboard.textChangedCallback()
        SimTest.screenshot(shot)
        local after = playdate.graphics.getDisplayImage()
        for y = 0, 239 do
            for x = 0, keyboard.left() - 1 do
                if before:sample(x, y) ~= after:sample(x, y) then return end
            end
        end
        error("typed text did not change on screen: " .. shot)
    end

    local function finish(ok)
        keyboard.keyboardWillHideCallback(ok)
        keyboard.hide()
        SimTest.waitFrames(15)
        SimTest.expectEq(lobby.entry, nil, "back to the lobby")
    end

    preview("Ace_", "19_choose_name")
    finish(true)
    local signup = server:answer("/players", 201, { id = "p1", name = "Ace_z", token = "tok" })
    SimTest.expectEq(signup.body.name, "Ace_z", "submitted the visible name")
    lobby:moveSelection(1)
    preview("abc", "19_join_code")
    SimTest.expectEq(keyboard.text, "ABCZ", "code shown in uppercase")
    finish(false)
    SimTest.expectEq(#server.pending, 0, "cancel did not join")

    online.lichess.linked = true
    lobby:switchTab(3)
    lobby:moveSelection(1)
    preview(string.rep("W", 29), "19_lichess_username")
    finish(true)
    local dialog = assert(lobby.lastChoiceDialog)
    SimTest.expect(dialog:isShowing(), "time controls opened")
    dialog:back()
    lobby:hide()
end, { simulatorOnly = true })

SimTest.add("app: an online game is played through the lobby", function()
    startAppGame(true)
    -- a game on this Playdate to come back to
    userMove("e2", "e4")
    waitForComputerReply()
    SimTest.expectEq(vm.history:length(), 2, "offline game has two moves")

    local server = fakeServer()
    vm.online.api.transport = server
    vm.online.identity = { id = "p1", name = "alice", token = "tok" }
    vm.online.api:setToken("tok")
    vm.online.pendingMove = nil

    -- the lobby lists the game waiting on us
    vm:showLobby()
    SimTest.expect(vm.lobby:isShowing(), "lobby shown")
    local r = server:answer("/games", 200, { games = { onlineGame({ yourTurn = true, ply = 1 }) },
        activity = { online = 3, looking = 1 } })
    SimTest.expectEq(r.headers.Authorization, "Bearer tok", "token sent")
    SimTest.expectEq(vm.online.activity and vm.online.activity.online, 3, "who's online kept for the header")
    server:answer("/lobby", 200, { games = { { id = "g2", creator = "carol", yourColor = "white", createdAt = 1 } } })
    SimTest.waitFrames(2)
    local rows = vm.lobby:rows()
    SimTest.expectEq(rows[3].text, "vs bob", "my game listed")
    SimTest.expectEq(rows[3].detail, "Your turn", "waiting on me")
    SimTest.screenshot("20_online_lobby")
    vm.lobby:switchTab(2)
    SimTest.expectEq(vm.lobby:rows()[3].text, "carol", "open game listed")
    SimTest.screenshot("21_online_open_games")
    vm.lobby:switchTab(1)

    -- open it: black at the bottom, white's first move played
    vm:openOnlineGame("g1")
    server:answer("/games/g1?since=0", 200, onlineGame({ since = 0, moves = { "e2e4" }, ply = 1, yourTurn = true }))
    SimTest.waitFrames(2)
    SimTest.expect(not vm.lobby:isShowing(), "lobby closed")
    SimTest.expect(vm.chessGame.remote, "online game on the board")
    SimTest.expect(not vm.isUserWhite, "playing black")
    SimTest.expectEq(vm.history:length(), 1, "one move so far")
    SimTest.expectEq(vm.boardGrid:getPieceAt(vm.boardGrid:squareNameToScreen("e4")), "P", "white pawn on e4")
    SimTest.expectEq(vm.boardGrid:getPieceAt(1, 1), "R", "white in the top corner (black at the bottom)")
    SimTest.screenshot("22_online_game")

    -- our move goes to the server with the ply it was played at
    userMove("e7", "e5")
    r = server:answer("/games/g1/moves", 200, onlineGame({ since = 1, moves = { "e7e5" }, ply = 2 }))
    SimTest.expectEq(r.body.ply, 1, "move sent at ply 1")
    SimTest.expectEq(r.body.uci, "e7e5", "the move")
    SimTest.expect(not vm.online:hasPendingMove(), "delivered")

    -- no moves on the opponent's turn
    SimTest.waitFrames(20)
    userMove("d7", "d6")
    SimTest.expectEq(vm.history:length(), 2, "can't move on bob's turn")
    SimTest.expect(not vm.chessGame:isComputerThinking(), "no computer")

    -- bob's reply arrives by polling
    r = server:answer("/games/g1?since=2", 200, onlineGame({ since = 2, moves = { "g1f3" }, ply = 3, yourTurn = true }))
    SimTest.waitFrames(20)
    SimTest.expectEq(vm.history:length(), 3, "bob's move shown")
    SimTest.expectEq(vm.chessGame:getLastUci(), "g1f3", "knight to f3")
    expectSpritesMatchBoard("after bob's move")

    -- bob resigns
    vm.online:pollSoon()
    server:answer("/games/g1?since=3", 200, onlineGame({ since = 3, moves = {}, ply = 3, status = "finished",
        result = "black", reason = "resign" }))
    SimTest.waitFrames(2)
    SimTest.expectEq(vm.chessGame:getStatus(), GAME_STATUS.OPPONENT_RESIGNED, "bob resigned")
    SimTest.expect(vm.endGameDialog ~= nil and vm.endGameDialog:isShowing(), "result shown")
    SimTest.expectEq(vm.endGameDialog.title, "You won!", "dialog title")
    SimTest.screenshot("23_online_opponent_resigned")
    vm.endGameDialog:dismiss()

    -- leaving the lobby goes back to the game on this Playdate
    vm:showLobby()
    vm:closeLobby()
    waitForGameReady()
    SimTest.expect(not vm.chessGame.remote, "back offline")
    SimTest.expectEq(vm.history:length(), 2, "the saved game is back")
    SimTest.expect(vm.isUserWhite, "playing white again")
    SimTest.expectEq(vm.online.mode, "off", "no more polling")
end)

-- ---------- timed games

-- a game against the computer with a clock ("bullet", "blitz", ...)
local function startTimedGame(key, isUserWhite)
    startAppGame(isUserWhite)
    vm:setTimeControl(key)
    vm:startComputerGame(isUserWhite)
    waitForGameReady()
end

-- back to untimed games for the tests after
local function endTimedGames()
    vm:setTimeControl("none")
    vm:newGame(true, false)
    waitForGameReady()
end

SimTest.add("app: new game asks for the game type, then the side", function()
    startAppGame(true)
    vm:showNewGameDialog():choose(1)
    local typeDialog = assert(vm.lastChoiceDialog)
    SimTest.expect(typeDialog:isShowing(), "game type asked")
    SimTest.expectEq(#typeDialog.choices, 5, "no clock and four time controls")
    SimTest.expectEq(typeDialog.choices[2].label, "Bullet", "bullet")
    SimTest.expectEq(typeDialog.choices[5].label, "Classical", "classical")
    typeDialog.selected = 3
    typeDialog:markDirty()
    SimTest.waitFrames(2)
    SimTest.screenshot("30_game_type")
    vm.lastDialog = nil
    typeDialog:choose(3)
    local sideDialog = assert(vm.lastDialog, "side dialog shown")
    sideDialog.dialogBoxInputHandler.AButtonDown()
    waitForGameReady()
    SimTest.expect(vm.clock ~= nil and vm.clock.control.key == "blitz", "a blitz game")
    SimTest.expect(isShown(vm.clockPanel), "clocks shown")
    SimTest.expectEq(vm.settings:get(SettingKeys.timeControl), "blitz", "remembered")

    -- next time the list starts on the last choice; B goes back
    vm:showNewGameDialog():choose(1)
    local typeAgain = assert(vm.lastChoiceDialog)
    SimTest.expectEq(typeAgain.selected, 3, "blitz preselected")
    typeAgain:back()
    SimTest.expect(not typeAgain:isShowing(), "B closed it")
    local back = assert(vm.lastChoiceDialog)
    SimTest.expect(back ~= typeAgain and back:isShowing() and back.title == "New Game", "back to the new game list")
    back:dismiss()

    -- no clock
    vm:showNewGameDialog():choose(1)
    vm.lastChoiceDialog:choose(1)
    vm.lastDialog.dialogBoxInputHandler.AButtonDown()
    waitForGameReady()
    SimTest.expect(vm.clock == nil, "untimed")
    SimTest.expect(not isShown(vm.clockPanel), "no clocks")
end)

SimTest.add("app: every clock time fits its half of the clock panel", function()
    startAppGame(true)
    local panel = vm.clockPanel
    local halves = { panel.width // 2 - 1, panel.width - panel.width // 2 - 1 }
    for _, text in ipairs({ "30:00", "29:59", "15:00", "10:00", "9:59", "2:00", "0:20", "0:19.9", "0:00.0" }) do
        for _, w in ipairs(halves) do
            local _, width = panel:fitText(text, ClockPanel.textWidth(w))
            SimTest.expect(width <= ClockPanel.textWidth(w),
                ("%s fits a %d px half (%d px, room for %d)"):format(text, w, width, ClockPanel.textWidth(w)))
        end
    end
    -- and on screen: classical starts at 30:00, rapid at 10:00
    startTimedGame("classical", true)
    SimTest.screenshot("37_classical_clocks")
    vm:setTimeControl("rapid")
    vm:startComputerGame(true)
    waitForGameReady()
    SimTest.screenshot("38_rapid_clocks")
    endTimedGames()
end)

SimTest.add("app: a timed game runs the clocks from the second move", function()
    startTimedGame("blitz", true)
    SimTest.expect(isShown(vm.clockPanel), "clocks shown")
    SimTest.expectEq(vm.clock:timeLeft("white"), 300000, "five minutes")
    SimTest.expect(not vm.clock:isRunning(), "not running before the first moves")

    userMove("e2", "e4")
    waitForComputerReply()
    SimTest.expect(vm.clock:isRunning(), "running once both have moved")
    SimTest.expectEq(vm.clock.sideToMove, "white", "white's clock")
    SimTest.expectEq(vm.clock:timeLeft("black"), 300000, "black's first move was free")
    SimTest.waitFrames(40)
    local left = vm.clock:timeLeft("white")
    SimTest.expect(left < 300000 and left > 280000, "white's time going down: " .. left)
    SimTest.screenshot("31_timed_game")

    userMove("d2", "d4")
    SimTest.expect(vm.clock:timeLeft("white") > left, "increment added: " .. vm.clock:timeLeft("white"))
    waitForComputerReply()
    local limit = vm.chessGame.moveTimeLimit
    SimTest.expect(limit ~= nil and limit > 0 and limit < 13, "computer's thinking fits its clock: " .. tostring(limit))

    local moves = vm.history:length()
    vm:undoMove()
    SimTest.expectEq(vm.history:length(), moves, "no takebacks")

    -- stopped while the lobby is up
    vm.lobby:show()
    SimTest.waitFrames(2)
    SimTest.expect(not vm.clock:isRunning(), "stopped behind the lobby")
    vm.lobby:hide()
    vm.online:setMode("off")
    SimTest.waitFrames(2)
    SimTest.expect(vm.clock:isRunning(), "running again")

    -- saved and loaded with the game
    vm:saveGame()
    local whiteLeft = vm.clock:timeLeft("white")
    vm.gameSave = GameSave()
    SimTest.expect(vm:loadPrevGame(), "loaded")
    SimTest.expect(vm.clock ~= nil and vm.clock.control.key == "blitz", "clock loaded")
    SimTest.expect(math.abs(vm.clock:timeLeft("white") - whiteLeft) < 300, "time left kept")
    endTimedGames()
end)

SimTest.add("app: running out of time loses the game", function()
    startTimedGame("bullet", true)
    userMove("e2", "e4")
    waitForComputerReply()
    vm.clock:pause()
    vm.clock.remaining.white = 400
    SimTest.waitUntil(function() return vm.chessGame:isGameOver() end, 5, "white's time to run out")
    SimTest.expectEq(vm.chessGame:getStatus(), GAME_STATUS.USER_OUT_OF_TIME, "lost on time")
    SimTest.expect(vm.endGameDialog ~= nil and vm.endGameDialog:isShowing(), "result shown")
    SimTest.expectEq(vm.endGameDialog.title, "Out of time", "dialog title")
    SimTest.expectEq(vm.clock:timeLeft("white"), 0, "white at zero")
    SimTest.expect(not vm.clock:isRunning(), "clocks stopped")
    SimTest.screenshot("32_out_of_time")
    vm.endGameDialog:dismiss()
    userMove("d2", "d4")
    SimTest.expectEq(vm.history:length(), 2, "no moves after")
    endTimedGames()
end)

SimTest.add("app: the computer loses on time if its clock runs out while it thinks", function()
    startTimedGame("bullet", true)
    local before = { seconds = vm.chessGame.thinkSeconds, depth = vm.chessGame.maxDepth, nodes = vm.chessGame.maxNodes }
    vm.chessGame:setDifficulty({ seconds = 8, depth = 64 })
    -- a middlegame (out of the book) with the clocks going, black to move
    vm.clock.ply = 30
    vm.clock.sideToMove = "black"
    vm:loadPosition("2r2rk1/1b2qppp/p3pn2/1p6/3N4/P1N1P3/1P2QPPP/2R2RK1 b - - 0 18")
    SimTest.waitUntil(function() return vm.chessGame:isComputerThinking() end, 5, "computer to think")
    vm.clock:pause()
    vm.clock.remaining.black = 300
    SimTest.waitUntil(function() return vm.chessGame:isGameOver() end, 5, "black's time to run out")
    SimTest.expectEq(vm.chessGame:getStatus(), GAME_STATUS.COMPUTER_OUT_OF_TIME, "computer lost on time")
    SimTest.expect(not vm.chessGame:isComputerThinking(), "stopped thinking")
    SimTest.waitFrames(30)
    SimTest.expectEq(vm.history:length(), 0, "and played no move")
    SimTest.expectEq(vm.endGameDialog and vm.endGameDialog.title, "You won!", "dialog title")
    vm.endGameDialog:dismiss()
    vm.chessGame:setDifficulty(before)
    endTimedGames()
end)

SimTest.add("app: two players on the clock; a lone king can't win on time", function()
    startAppGame(true)
    vm:setTimeControl("blitz")
    vm:startTwoPlayerGame()
    waitForGameReady()
    SimTest.expect(vm.clock ~= nil, "two-player game with clocks")

    -- black to move runs out; white has a queen: white wins
    vm.clock.ply = 40
    vm.clock.sideToMove = "black"
    vm:loadPosition("8/8/8/4k3/8/8/4K3/4Q3 b - - 0 50")
    vm.clock:pause()
    vm.clock.remaining.black = 200
    SimTest.waitUntil(function() return vm.chessGame:isGameOver() end, 5, "black's time to run out")
    SimTest.expectEq(vm.chessGame:getStatus(), GAME_STATUS.BLACK_OUT_OF_TIME, "black lost on time")
    SimTest.expectEq(vm.endGameDialog and vm.endGameDialog.description, "White won", "white won")
    vm.endGameDialog:dismiss()

    -- white to move runs out, but black has only a king: a draw
    vm:newGame(true, false)
    waitForGameReady()
    vm.clock.ply = 40
    vm.clock.sideToMove = "white"
    vm:loadPosition("8/8/8/4k3/8/8/4K3/4Q3 w - - 0 50")
    vm.clock:pause()
    vm.clock.remaining.white = 200
    SimTest.waitUntil(function() return vm.chessGame:isGameOver() end, 5, "white's time to run out")
    SimTest.expectEq(vm.chessGame:getStatus(), GAME_STATUS.DRAW_OUT_OF_TIME, "draw: black can't mate")
    SimTest.screenshot("33_draw_on_time")
    vm.endGameDialog:dismiss()

    vm.twoPlayer = false
    vm.settings:set(SettingKeys.twoPlayer, false)
    endTimedGames()
end)

SimTest.add("app: About shows how strong each level is", function()
    startAppGame(true)
    local dialog = vm:showNewGameDialog()
    dialog:choose(choiceIndex(dialog, "About"))
    SimTest.expect(vm.about:isShowing(), "about shown")
    SimTest.waitFrames(2)
    SimTest.screenshot("34_about")
    SimTest.expect(vm.about:maxScroll() > 0, "more than a screen of text")
    vm.about:scrollBy(200)
    SimTest.waitFrames(2)
    SimTest.screenshot("35_about_middle")
    vm.about:scrollBy(10000)
    SimTest.expectEq(vm.about.scroll, vm.about:maxScroll(), "scrolls to the end")
    SimTest.waitFrames(2)
    SimTest.screenshot("36_about_end")
    vm.about.inputHandler.BButtonDown()
    SimTest.expect(not vm.about:isShowing(), "B closed it")
    local back = assert(vm.lastChoiceDialog)
    SimTest.expect(back:isShowing() and back.title == "New Game", "back to the new game list")
    back:dismiss()
end)

SimTest.add("app: Report a problem sends the log, saves and description", function()
    startAppGame(true)
    userMove("e2", "e4")
    waitForComputerReply()
    local server = fakeServer()
    local realTransport = vm.online.api.transport
    vm.online.api.transport = server
    vm.online.identity = { id = "p1", name = "alice", token = "secret-tok" }
    vm.online.api:setToken("secret-tok")
    playdate.datastore.write({ identity = vm.online.identity }, "online")

    local dialog = vm:showNewGameDialog()
    SimTest.expectEq(dialog.choices[#dialog.choices].label, "Report a problem", "last choice")
    dialog:choose(#dialog.choices)
    local report = vm.report
    SimTest.expect(report:isShowing(), "report screen shown")
    SimTest.waitFrames(2)
    SimTest.screenshot("90_report")

    -- type a description
    report:choose()
    SimTest.expect(report.typing, "keyboard up")
    SimTest.waitFrames(15)
    playdate.keyboard.text = "The clock froze after I castled, then the game closed."
    playdate.keyboard.textChangedCallback()
    SimTest.waitFrames(2)
    SimTest.screenshot("91_report_typing")
    playdate.keyboard.keyboardWillHideCallback(true)
    playdate.keyboard.hide()
    SimTest.waitFrames(15)
    SimTest.expect(not report.typing, "keyboard gone")
    SimTest.expectEq(report.description, "The clock froze after I castled, then the game closed.", "description kept")
    SimTest.expectEq(report:rows()[report.selected].label, "Send report", "Send is next")
    SimTest.screenshot("92_report_described")

    -- offline: the description stays for another try
    report:choose()
    SimTest.expectEq(report.state, "sending", "sending")
    local r = server:answer("/reports", nil, nil)
    SimTest.waitFrames(2)
    SimTest.expectEq(report.state, "editing", "back to editing")
    SimTest.expect(report.message ~= nil and report.message:find("Data Disk", 1, true) ~= nil, "says how to copy the files")
    SimTest.expectEq(report:rows()[report.selected].label, "Try again", "Try again")
    SimTest.screenshot("93_report_offline")

    -- sent
    report:choose()
    r = server:answer("/reports", 201, { id = "abcd", code = "KRQF" })
    SimTest.expectEq(r.method, "POST", "posted")
    SimTest.expectEq(r.headers.Authorization, nil, "no token in the request")
    SimTest.expectEq(r.body.description, "The clock froze after I castled, then the game closed.", "description sent")
    SimTest.expectEq(r.body.meta.mode, "vs computer", "mode sent")
    SimTest.expect(r.body.meta.version ~= nil, "version sent")
    SimTest.expect(r.body.files.debuglog ~= nil and #r.body.files.debuglog.lines > 0, "log sent")
    SimTest.expect(r.body.files.gameSave ~= nil, "the game on the board was saved and sent")
    SimTest.expectEq(r.body.files.online.identity.name, "alice", "online file sent")
    SimTest.expectEq(r.body.files.online.identity.token, nil, "but not its token")
    SimTest.waitFrames(2)
    SimTest.expectEq(report.state, "sent", "sent")
    SimTest.expect(report.message:find("KRQF", 1, true) ~= nil, "shows the code")
    SimTest.screenshot("94_report_sent")

    report:choose()
    SimTest.expect(not report:isShowing(), "Done closes it")
    local back = assert(vm.lastChoiceDialog)
    SimTest.expect(back:isShowing() and back.title == "New Game", "back to the new game list")
    back:dismiss()
    report:show()
    SimTest.expectEq(report.description, "", "a new report starts empty")
    report:hide()
    vm.lastChoiceDialog:dismiss()

    vm.online.api.transport = realTransport
    vm.online.api:setToken(nil)
    vm.online.identity = nil
    playdate.datastore.delete("online")
end)

SimTest.add("app: levels 4-6 stop after their number of positions", function()
    startAppGame(true)
    local level = assert(Levels.get("level 4"))
    vm.chessGame:setDifficulty(level)
    -- a middlegame, out of the book, computer (black) to move
    vm:loadPosition("2r2rk1/1b2qppp/p3pn2/1p6/3N4/P1N1P3/1P2QPPP/2R2RK1 b - - 0 18")
    waitForComputerReply()
    local s = assert(vm.chessGame.lastSearch)
    SimTest.expectEq(s.source, "engine", "searched")
    -- the limit is checked every 16 positions
    SimTest.expect(s.nodes ~= nil and s.nodes >= level.nodes and s.nodes < level.nodes + 64,
        ("stopped at %s positions"):format(tostring(s.nodes)))
    vm.chessGame:setDifficulty(assert(Levels.get("level 1")))
end)

-- a middlegame out of the book, black (the computer) to move
local MIDDLEGAME_BLACK <const> = "2r2rk1/1b2qppp/p3pn2/1p6/3N4/P1N1P3/1P2QPPP/2R2RK1 b - - 0 18"

SimTest.add("app: the computer's thinking shows in the move list", function()
    startAppGame(true)
    local before = { seconds = vm.chessGame.thinkSeconds, depth = vm.chessGame.maxDepth, nodes = vm.chessGame.maxNodes, pace = vm.chessGame.pace }
    -- a time-limited search, so there's time to watch it
    vm.chessGame:setDifficulty({ seconds = 4, depth = 64 })
    vm:loadPosition(MIDDLEGAME_BLACK)
    SimTest.waitUntil(function() return vm.chessGame:isComputerThinking() end, 5, "computer to think")
    SimTest.waitFrames(20)
    SimTest.expect(vm.moveGrid.thinking, "thinking shown in the move list")
    SimTest.expectEq(vm.moveGrid.pendingCol, 1, "in white's column of a new row (a position with no moves)")
    local p1 = vm.chessGame:thinkingProgress()
    SimTest.expect(p1 > 0 and p1 < 1, ("part way (%.2f)"):format(p1))
    SimTest.screenshot("40_thinking")
    SimTest.waitFrames(15)
    SimTest.expect(vm.chessGame:isComputerThinking() and vm.chessGame:thinkingProgress() >= p1, "progress only grows")
    SimTest.expect(vm.boardGrid.consideredMove == nil, "no move on the board outside learning mode")
    waitForComputerReply()
    SimTest.expect(not vm.moveGrid.thinking, "dots gone after the move")
    SimTest.expect(not isShown(vm.coachNote), "no note outside learning mode")
    vm.chessGame:setDifficulty(before)
end)

SimTest.add("app: easy levels and book moves take a moment", function()
    startAppGame(true)
    vm.chessGame:setDifficulty(assert(Levels.get("level 1")))
    vm:newGame(true, false)
    waitForGameReady()
    userMove("e2", "e4")
    SimTest.waitUntil(function() return vm.chessGame:isComputerThinking() end, 5, "computer to think")
    local started = playdate.getCurrentTimeMilliseconds()
    SimTest.waitUntil(function() return not vm.chessGame:isComputerThinking() end, 5, "computer to move")
    local took = playdate.getCurrentTimeMilliseconds() - started
    SimTest.expect(took >= 400, ("took %d ms (at least ~500)"):format(took))
    SimTest.expectEq(vm.chessGame.lastSearch and vm.chessGame.lastSearch.source, "book", "a book move")
    SimTest.waitFrames(15)
end)

SimTest.add("app: learning mode shows what the computer considers and why it moved", function()
    startAppGame(true)
    -- turned on from the new game list, which stays open on it
    local dialog = vm:showNewGameDialog()
    local switch = choiceIndex(dialog, "Learning mode")
    SimTest.expectEq(dialog.choices[switch].detail, vm.learningMode and "On" or "Off", "shows its state")
    dialog:dismiss()
    if vm.learningMode then vm:setLearningMode(false) end
    vm:showNewGameDialog():choose(switch)
    SimTest.expect(vm.learningMode, "on")
    SimTest.expectEq(vm.settings:get(SettingKeys.learningMode), true, "remembered")
    local again = assert(vm.lastChoiceDialog)
    SimTest.expect(again:isShowing() and again.selected == switch, "list still open on the switch")
    SimTest.expectEq(again.choices[switch].detail, "On", "now on")
    SimTest.waitFrames(2)
    SimTest.screenshot("41_learning_mode_switch")
    again:dismiss()

    local before = { seconds = vm.chessGame.thinkSeconds, depth = vm.chessGame.maxDepth, nodes = vm.chessGame.maxNodes, pace = vm.chessGame.pace }
    vm.chessGame:setDifficulty({ seconds = 2, depth = 64 })
    vm:loadPosition(MIDDLEGAME_BLACK)
    SimTest.waitUntil(function() return vm.boardGrid.consideredMove ~= nil end, 5, "a move considered on the board")
    SimTest.expectEq(#vm.boardGrid.consideredSprites, 2, "from and to squares framed")
    SimTest.screenshot("42_considering")
    waitForComputerReply()
    SimTest.expect(vm.boardGrid.consideredMove == nil, "frames gone after the move")
    SimTest.expect(isShown(vm.coachNote), "a note on the move")
    SimTest.expect(vm.coachNote.text:find("^Saw %d+ moves ahead\n") ~= nil, "how far it looked: " .. vm.coachNote.text)
    SimTest.screenshot("43_coach_note")

    -- a new game clears it
    vm:newGame(true, false)
    waitForGameReady()
    SimTest.expect(not isShown(vm.coachNote), "a new game clears the note")

    vm:setLearningMode(false)
    vm.chessGame:setDifficulty(before)
end)

------------------------------------------------------------------------------
-- puzzles
------------------------------------------------------------------------------

-- open the puzzles the way the player does: menu, new game, Puzzles, a level
local function openPuzzles(levelIndex, screenshot)
    local dialog = vm:showNewGameDialog()
    dialog:choose(choiceIndex(dialog, "Puzzles"))
    local levels = assert(vm.lastDialog, "level dialog shown")
    ---@cast levels ChoiceDialog
    SimTest.expect(levels:isShowing(), "level dialog showing")
    SimTest.expectEq(#levels.choices, 3, "easy, medium, hard")
    if screenshot then
        SimTest.waitFrames(2)
        SimTest.screenshot(screenshot)
    end
    levels:choose(levelIndex)
end

-- wait for the opponent's move (setup or reply): the player's turn again
local function waitForPuzzleTurn()
    SimTest.waitUntil(function() return vm.puzzle and vm.puzzle:isSolversTurn() end, 5, "the player's turn")
    SimTest.waitFrames(15)
end

local function expectedMove()
    return assert(vm.puzzle.session:expectedMove(), "a move is expected")
end

-- a legal move for the player that isn't the solution (and isn't mate)
local function wrongMove()
    local want = expectedMove()
    for _, uci in ipairs(vm.chessGame.game:legalMoves()) do
        local san = vm.chessGame:describeMove(uci) or ""
        if uci ~= want and #uci == 4 and not san:find("#", 1, true) then
            return uci
        end
    end
    error("no wrong move")
end

local function resetPuzzleProgress()
    for _, level in ipairs(PUZZLE_LEVELS) do
        vm.puzzleBook:setNext(level, 1)
    end
end

SimTest.add("app: puzzles: solve an easy puzzle; the game in progress is kept", function()
    startAppGame(true)
    resetPuzzleProgress()
    userMove("d2", "d4")
    waitForComputerReply()
    local gameMoves = vm.chessGame.game:moveCount()
    -- (the settings may say black from an earlier test: the save decides)
    vm.settings:set(SettingKeys.isUserWhite, false)

    openPuzzles(1)
    SimTest.expect(vm.puzzle ~= nil, "in puzzle mode")
    SimTest.expectEq(vm.puzzle.level, "easy", "easy level")
    SimTest.expectEq(vm.puzzle.index, 1, "first puzzle")
    SimTest.expect(vm.puzzleBook:isActive(), "puzzle mode is remembered")
    waitForPuzzleTurn()
    local session = assert(vm.puzzle.session)
    SimTest.expectEq(vm.isUserWhite, session:isSolverWhite(), "board turned to the solver's side")
    SimTest.expectEq(vm.history:length(), 1, "the setup move was played")
    SimTest.expect(not vm.chessGame:isComputersTurn(), "player's turn")
    expectSpritesMatchBoard("puzzle start")
    SimTest.screenshot("10_puzzle_start")

    -- saving now (as on quitting) must leave the game's save alone
    vm:saveGame()
    while not session:isSolved() do
        local uci = expectedMove()
        userMove(uci:sub(1, 2), uci:sub(3, 4))
        if not session:isSolved() then
            waitForPuzzleTurn()
        end
    end
    SimTest.waitUntil(function() return vm.puzzle.solvedDialog and vm.puzzle.solvedDialog:isShowing() end, 5, "solved dialog")
    SimTest.expectEq(vm.puzzle.solvedDialog.description, "First try", "solved cleanly")
    SimTest.screenshot("11_puzzle_solved")
    local progress = vm.puzzleBook:levelProgress("easy")
    SimTest.expectEq(progress.next, 2, "on to puzzle 2")
    SimTest.expectEq(progress.solved, 1, "one solved")
    SimTest.expectEq(progress.clean, 1, "solved cleanly")

    -- B: look at the board; A brings the dialog back; its A: next puzzle
    vm.puzzle.solvedDialog.dialogBoxInputHandler.BButtonDown()
    SimTest.expect(not vm.puzzle.solvedDialog:isShowing(), "dialog closed")
    press("A")
    SimTest.expect(vm.puzzle.solvedDialog:isShowing(), "A shows it again")
    vm.puzzle.solvedDialog.dialogBoxInputHandler.AButtonDown()
    SimTest.expectEq(vm.puzzle.index, 2, "next puzzle")
    waitForPuzzleTurn()

    -- back to the game: same moves as before the puzzles
    local dialog = vm:showNewGameDialog()
    SimTest.expectEq(dialog.choices[1].label, "Back to Your Game", "can go back to the game")
    dialog:choose(1)
    waitForGameReady()
    SimTest.expect(vm.puzzle == nil, "left puzzle mode")
    SimTest.expect(not vm.puzzleBook:isActive(), "not remembered as in puzzles")
    SimTest.expectEq(vm.chessGame.game:moveCount(), gameMoves, "the game in progress is back")
    SimTest.expectEq(vm.history:length(), gameMoves, "with its history")
    SimTest.expect(vm.isUserWhite, "as white")
end)

SimTest.add("app: puzzles: a wrong move is taken back; a hint shows the right one", function()
    startAppGame(true)
    resetPuzzleProgress()
    openPuzzles(2, "14_puzzle_levels")
    SimTest.expectEq(vm.puzzle.level, "medium", "medium level")
    waitForPuzzleTurn()
    local session = assert(vm.puzzle.session)
    local before = vm.chessGame:getBoard()

    local uci = wrongMove()
    userMove(uci:sub(1, 2), uci:sub(3, 4))
    SimTest.expectEq(session.mistakes, 1, "counted as a mistake")
    SimTest.screenshot("12_puzzle_wrong_move")
    SimTest.waitUntil(function() return vm.history:length() == 1 end, 5, "the take-back")
    SimTest.expectEq(vm.chessGame:getBoard(), before, "taken back")
    SimTest.expectEq(vm.history:length(), 1, "history taken back too")
    expectSpritesMatchBoard("after the take-back")

    press("B")
    local want = expectedMove()
    SimTest.expectEq(vm.boardGrid:getSelected(), want:sub(1, 2), "hint picks up the solution's piece")
    SimTest.expectEq(vm.boardGrid:getCursorSquare(), want:sub(3, 4), "cursor on its target")
    SimTest.expect(session.helped, "marked as helped")
    SimTest.screenshot("13_puzzle_hint")
    press("A")
    SimTest.expectEq(vm.chessGame:getLastUci(), want, "A plays the hint")
    SimTest.expectEq(session.ply, 3, "accepted")

    -- skip the rest: counts as not solved
    vm.puzzle:next()
    local progress = vm.puzzleBook:levelProgress("medium")
    SimTest.expectEq(progress.next, 2, "skipped to puzzle 2")
    SimTest.expectEq(progress.solved, 0, "not counted as solved")
end)

SimTest.add("app: puzzles: switching levels, and no engine moves", function()
    startAppGame(true)
    resetPuzzleProgress()
    openPuzzles(3)
    SimTest.expectEq(vm.puzzle.level, "hard", "hard level")
    waitForPuzzleTurn()
    vm:startPuzzles("easy")                           -- the menu's level option
    SimTest.expectEq(vm.puzzle.level, "easy", "switched to easy")
    SimTest.expectEq(vm.puzzleBook:currentLevel(), "easy", "remembered")
    waitForPuzzleTurn()
    -- after a right move, the reply comes from the puzzle, not the engine
    local session = assert(vm.puzzle.session)
    vm.chessGame.lastSearch = nil
    local uci = expectedMove()
    userMove(uci:sub(1, 2), uci:sub(3, 4))
    SimTest.waitFrames(60)
    SimTest.expect(vm.chessGame.lastSearch == nil, "the engine never searched")
    SimTest.expect(not vm.chessGame:isComputerThinking(), "nor is it thinking")
    SimTest.expect(session:isSolved() or session:isSolversTurn(), "the puzzle carried on")
    -- a new game leaves puzzle mode
    vm:startComputerGame(true)
    waitForGameReady()
    SimTest.expect(vm.puzzle == nil, "left puzzle mode")
    SimTest.expect(not vm.puzzleBook:isActive(), "not remembered as in puzzles")
    SimTest.expectEq(vm.chessGame.game:moveCount(), 0, "a fresh game")
end)

SimTest.add("app: puzzles from a timed game in learning mode, and back to it", function()
    startTimedGame("blitz", true)
    vm:setLearningMode(true)
    userMove("e2", "e4")
    waitForComputerReply()
    userMove("d2", "d4")
    waitForComputerReply()
    SimTest.expect(vm.clock ~= nil and vm.clock:isRunning(), "clocks running")
    local whiteLeft = vm.clock:timeLeft("white")
    local moves = vm.chessGame.game:moveCount()

    openPuzzles(1)
    waitForPuzzleTurn()
    SimTest.expect(vm.puzzle ~= nil, "in puzzle mode")
    SimTest.expect(vm.clock == nil and not isShown(vm.clockPanel), "no clocks in puzzles")
    SimTest.expect(not isShown(vm.coachNote), "no learning-mode note in puzzles")
    SimTest.expect(not vm.moveGrid.thinking, "no thinking dots")
    SimTest.waitFrames(2)
    SimTest.screenshot("15_puzzle_from_timed_game")

    -- back to the game: its moves and clocks as they were
    local dialog = vm:showNewGameDialog()
    SimTest.expectEq(dialog.choices[1].label, "Back to Your Game", "can go back")
    dialog:choose(1)
    waitForGameReady()
    SimTest.expect(vm.puzzle == nil, "left the puzzles")
    SimTest.expectEq(vm.chessGame.game:moveCount(), moves, "the game's moves")
    SimTest.expect(vm.clock ~= nil and vm.clock.control.key == "blitz", "its clocks")
    SimTest.expect(math.abs(vm.clock:timeLeft("white") - whiteLeft) < 2000, "white's time kept")

    vm:setLearningMode(false)
    endTimedGames()
end)

SimTest.add("app: Lichess: link, find an opponent, and play with Lichess's clocks", function()
    startAppGame(true)
    local server = fakeServer()
    vm.online.api.transport = server
    vm.online.identity = { id = "p1", name = "alice", token = "tok" }
    vm.online.api:setToken("tok")
    vm.online.pendingMove = nil
    vm.online.lichess = { linked = nil, games = {}, challenges = {} }
    -- (requests an earlier test's fake never answered)
    vm.online.busy, vm.online.lastPoll = {}, {}

    -- the Lichess tab: not linked yet
    vm:showLobby()
    server:answer("/games", 200, { games = {} })
    server:answer("/lobby", 200, { games = {} })
    vm.lobby:switchTab(3)
    server:answer("/lichess/games", 403, { error = "lichess_unlinked", message = "link first" })
    SimTest.waitFrames(2)
    SimTest.expectEq(vm.lobby:rows()[1].kind, "liLink", "offers to link")

    -- linking: a code to enter on the phone, until Lichess says yes
    vm.lobby:activate()
    local linkUrl = "https://c.pdchess.workers.dev/l/WXYZ"
    server:answer("/lichess/link", 200, { code = "WXYZ", url = linkUrl, expiresAt = 1 })
    -- a QR code of the address, for the phone's camera
    SimTest.waitUntil(function() return vm.lobby.qrImage ~= nil end, 10, "the QR code")
    SimTest.expectEq(vm.lobby.qrFor, linkUrl, "encodes the address")
    SimTest.waitFrames(2)
    SimTest.screenshot("50_lichess_link")
    server:answer("/lichess/me", 200, { linked = false })
    server:answer("/lichess/me", 200, { linked = true, username = "Tester" })
    SimTest.waitUntil(function() return vm.online:lichessLinked() == true end, 5, "linked")
    server:answer("/lichess/games", 200, { username = "Tester", games = {},
        challenges = { { id = "Chal0009", direction = "in", opponent = "dave", opponentRating = 1450,
            speed = "correspondence", timeControl = "3 days", rated = false, color = "random" } } })
    SimTest.waitFrames(2)
    local rows = vm.lobby:rows()
    SimTest.expectEq(rows[1].text, "Find an opponent", "find an opponent")
    SimTest.expectEq(rows[3].text, "dave (1450) challenges you", "a challenge")
    SimTest.expectEq(rows[#rows].text, "Unlink Tester", "unlink")
    SimTest.screenshot("51_lichess_tab")

    -- challenge a friend: the name shows beside the keyboard as it's typed
    vm.lobby.selected[3] = 2
    local dialogBefore = vm.lobby.lastChoiceDialog
    vm.lobby:activate()
    SimTest.expectEq(assert(vm.lobby.entry).title, "Lichess username", "asks for the username")
    SimTest.waitFrames(15)
    playdate.keyboard.text = "magnus_fan"
    playdate.keyboard.textChangedCallback()
    SimTest.waitFrames(2)
    SimTest.screenshot("51b_lichess_challenge_typing")
    playdate.keyboard.keyboardWillHideCallback(false)
    playdate.keyboard.hide()
    SimTest.waitFrames(15)
    SimTest.expect(vm.lobby.entry == nil, "keyboard gone")
    SimTest.expect(vm.lobby.lastChoiceDialog == dialogBefore, "cancelled: no time controls asked")

    -- find an opponent: rapid 10+0, rated
    vm.lobby.selected[3] = 1
    vm.lobby:activate()
    local controls = assert(vm.lobby.lastChoiceDialog)
    SimTest.expectEq(#controls.choices, 7, "correspondence, rapid and classical")
    controls:choose(3)
    vm.lobby.lastChoiceDialog:choose(1)
    SimTest.expect(vm.online:seeking() ~= nil, "seeking")
    local r = server:answer("/lichess/seek", 200, { matched = false })
    SimTest.expectEq(r.body.minutes, 10, "10 minutes")
    SimTest.expectEq(r.body.rated, true, "rated")
    SimTest.waitFrames(2)
    SimTest.screenshot("52_lichess_seeking")

    -- someone takes it: the game opens with Lichess's clocks
    server:answer("/lichess/seek", 200, { matched = true, gameId = "li_Seek0001" })
    local liveGame = function(fields)
        return onlineGame({ id = "li_Seek0001", source = "lichess", speed = "rapid", rated = true, opponent = "rival",
            opponentRating = 1580, myColor = "white", yourTurn = true, canAbort = true,
            clock = { white = 600000, black = 600000, increment = 0 } }, fields)
    end
    server:answer("/lichess/games/li_Seek0001?since=0", 200, (function()
        local v = liveGame() v.since, v.moves = 0, {} return v end)())
    SimTest.waitFrames(5)
    SimTest.expect(not vm.lobby:isShowing(), "lobby closed")
    SimTest.expect(vm.chessGame.remote, "Lichess game on the board")
    SimTest.expect(vm.clock ~= nil and vm.clock.serverKept, "Lichess clocks")
    SimTest.expect(isShown(vm.clockPanel), "clocks shown")
    SimTest.expectEq(vm.clock:timeLeft("white"), 600000, "ten minutes")

    -- options before both have moved include abort
    local options = assert(vm:showOnlineOptions())
    SimTest.expectEq(options.title, "Lichess Game", "Lichess game options")
    local labels = {}
    for i, c in ipairs(options.choices) do labels[i] = c.label end
    SimTest.expectEq(table.concat(labels, ", "), "Offer a draw, Abort, Resign, Back to lobby", "options")
    options:dismiss()

    -- our move, then the opponent's, with the clocks from Lichess
    userMove("e2", "e4")
    r = server:answer("/lichess/games/li_Seek0001/moves", 200, (function()
        local v = liveGame({ ply = 1, yourTurn = false, canAbort = true }) v.since, v.moves = 0, { "e2e4" } return v end)())
    SimTest.expectEq(r.body.uci, "e2e4", "move sent")
    server:answer("/lichess/games/li_Seek0001?since=1", 200, (function()
        local v = liveGame({ ply = 2, yourTurn = true, canAbort = false,
            clock = { white = 598000, black = 595000, increment = 0 } })
        v.since, v.moves = 1, { "c7c5" } return v end)())
    SimTest.waitFrames(20)
    SimTest.expectEq(vm.chessGame:getLastUci(), "c7c5", "the reply")
    SimTest.expect(math.abs(vm.clock:timeLeft("black") - 595000) < 100, "black's clock from Lichess")
    SimTest.expect(vm.clock:isRunning(), "white's clock runs")
    SimTest.expect(vm.onlineStatus.compact, "status squeezed under the clocks")
    SimTest.screenshot("53_lichess_game")

    -- time runs out (Lichess says so; the clock never flags on its own)
    vm.online:pollSoon()
    server:answer("/lichess/games/li_Seek0001?since=2", 200, (function()
        local v = liveGame({ ply = 2, yourTurn = false, status = "finished", result = "black", reason = "timeout",
            clock = { white = 0, black = 595000, increment = 0 } })
        v.since, v.moves = 2, {} return v end)())
    SimTest.waitFrames(5)
    SimTest.expectEq(vm.chessGame:getStatus(), GAME_STATUS.YOU_TIMED_OUT, "lost on time")
    vm.endGameDialog:dismiss()

    -- back to the game on this Playdate, untimed again
    vm:showLobby()
    vm:closeLobby()
    waitForGameReady()
    SimTest.expect(not vm.chessGame.remote, "local game again")
    SimTest.expect(vm.clock == nil, "no Lichess clocks")
    vm.online.lichess = { linked = false, games = {}, challenges = {} }
end)

-- ---------- gallery: every dialog, list and toast, for checking the layout
-- by eye (screenshots 60-99)

SimTest.add("app: gallery of dialogs and lists", function()
    startAppGame(true)
    local function shot(name)
        SimTest.waitFrames(3)
        SimTest.screenshot(name)
    end

    -- new game list, first and a lower row highlighted
    local d = vm:showNewGameDialog()
    shot("60_new_game")
    d.selected = 5
    d:markDirty()
    shot("61_new_game_learning_highlighted")
    d:dismiss()

    -- game type, a row with a detail highlighted
    d = vm:showGameTypeDialog(function() end)
    d.selected = 3
    d:markDirty()
    shot("62_game_type_highlighted")
    d:dismiss()

    -- choose side (two-button dialog)
    local side = vm:showChooseColorDialog()
    shot("63_choose_side")
    side:dismiss()

    -- puzzle levels
    d = vm:showPuzzleLevelDialog()
    d.selected = 2
    d:markDirty()
    shot("64_puzzle_levels_highlighted")
    d:dismiss()

    -- end-of-game dialogs
    for i, status in ipairs({ GAME_STATUS.USER_WON, GAME_STATUS.COMPUTER_WON, GAME_STATUS.DRAW_BY_REPETITION,
        GAME_STATUS.INSUFFICIENT_MATERIAL, GAME_STATUS.STALEMATE, GAME_STATUS.USER_OUT_OF_TIME,
        GAME_STATUS.DRAW_OUT_OF_TIME, GAME_STATUS.OPPONENT_TIMED_OUT, GAME_STATUS.YOU_TIMED_OUT,
        GAME_STATUS.ABORTED, GAME_STATUS.OPPONENT_RESIGNED, GAME_STATUS.DRAW_AGREED }) do
        vm:showEndGameDialog(status)
        shot(("%d_end_%s"):format(64 + i, status:lower()))
        vm.endGameDialog:dismiss()
    end

    -- toasts
    vm:showDifficultyToast(assert(Levels.get("level 6")))
    shot("80_difficulty_toast")
    SimTest.waitFrames(200)
    vm.toast:show("Thinking of a hint...", 30)
    shot("81_toast")
    SimTest.waitFrames(40)

    -- the lobby's Lichess dialogs
    vm.online.lichess = { linked = true, username = "Tester", challenges = {}, games = {
        { id = "li_AbCd1234", code = "", visibility = "open", status = "active", myColor = "white",
          opponent = "magnus_fan_2007", opponentRating = 1580, yourTurn = false, ply = 4, updatedAt = 1,
          speed = "correspondence", source = "lichess" } } }
    vm.online.busy, vm.online.lastPoll = { lichess = true, inbox = true, lobby = true }, {}
    vm:showLobby()
    vm.lobby:switchTab(3)
    vm.lobby.selected[3] = 3
    vm.lobby:markDirty()
    shot("82_lichess_tab_game_highlighted")
    vm.lobby:seekLichess()
    local controls = assert(vm.lobby.lastChoiceDialog)
    controls.selected = 3
    controls:markDirty()
    shot("83_find_opponent")
    controls:choose(3)
    shot("84_rated")
    vm.lobby.lastChoiceDialog:dismiss()
    vm.lobby:pickTimeControl("vs magnus_fan_2007", { { label = "Correspondence", detail = "3 days", days = 3 },
        { label = "Blitz", detail = "5+3" }, { label = "Rapid", detail = "10+0" }, { label = "Rapid", detail = "15+10" },
        { label = "Classical", detail = "30+20" } }, function() end)
    shot("85_challenge_controls")
    vm.lobby.lastChoiceDialog:dismiss()
    vm.lobby:answerChallenge("Chal0001", "dave (1450) challenges you")
    shot("86_answer_challenge")
    vm.lobby.lastChoiceDialog:dismiss()
    vm.lobby:unlinkLichess()
    shot("87_unlink")
    vm.lobby.lastChoiceDialog:dismiss()
    vm.lobby:setMessage(nil)
    vm.lobby:switchTab(1)
    vm:closeLobby()
    waitForGameReady()
    vm.online.busy = {}

    -- online game options (a Lichess game before both have moved)
    vm.onlineView = { id = "li_AbCd1234", code = "", visibility = "open", status = "active", myColor = "white",
        yourTurn = true, ply = 1, updatedAt = 1, source = "lichess", canAbort = true, drawOffer = "opponent" }
    d = assert(vm:showOnlineOptions())
    d.selected = 3
    d:markDirty()
    shot("88_lichess_options")
    d:dismiss()
    vm.onlineView = nil
    vm.online.lichess = { linked = false, games = {}, challenges = {} }
end)

-- ---------- the log kept for bug reports (debug/DebugLog.lua)

SimTest.add("app: the last session's log and a crash are kept for reports", function()
    local store = playdate.datastore
    local savedPrevious = DebugLog.previousCleanExit
    store.write({ lines = { "09:00:00.000 from the session that crashed" } }, "debuglog")
    store.write({ cleanExit = false }, "session")

    DebugLog.start()
    SimTest.expectEq(DebugLog.previousCleanExit, false, "the last session didn't end cleanly")
    local previous = store.read("debuglog-previous")
    SimTest.expectEq(previous and previous.lines[1], "09:00:00.000 from the session that crashed", "its log kept")
    SimTest.expectEq(store.read("session").cleanExit, false, "this session not ended yet")

    -- a Lua error is logged with its traceback and written at once
    local ok, trace = xpcall(function() error("boom") end, debug.traceback)
    SimTest.expect(not ok, "raised")
    DebugLog.logError(tostring(trace))
    local lines = store.read("debuglog").lines
    local crash = nil
    for _, line in ipairs(lines) do
        if line:find("CRASH", 1, true) then crash = line end
    end
    SimTest.expect(crash ~= nil and crash:find("boom", 1, true) ~= nil, "crash written: " .. tostring(crash))
    SimTest.expect(lines[#lines]:find("CRASH", 1, true) == nil, "traceback lines follow it")

    DebugLog.markCleanExit()
    SimTest.expectEq(store.read("session").cleanExit, true, "a clean exit is noted")
    DebugLog.start()
    SimTest.expectEq(DebugLog.previousCleanExit, true, "and seen at the next launch")
    DebugLog.previousCleanExit = savedPrevious
end)

-- App-level tests: run the whole game through ChessViewModel and check
-- the board, move list and save, with screenshots along the way.

import "ChessViewModel"
import "game/Board"

local START <const> = "rnbqkbnr\npppppppp\n........\n........\n........\n........\nPPPPPPPP\nRNBQKBNR\n"

local vm = nil

local function waitForGameReady()
    SimTest.waitUntil(function() return vm.isGameReady end, 30, "game to be ready")
end

-- move the cursor to an absolute square and press A
local function clickSquare(square)
    local file = string.byte(square, 1) - string.byte("a") + 1
    local rank = tonumber(string.sub(square, 2, 2))
    local row, col = vm.boardGrid:squareToScreen(file, rank)
    vm.boardGrid.gridview:setSelection(1, row, col)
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

local function startAppGame(isUserWhite)
    if vm == nil then
        vm = ChessViewModel()
    end
    if vm.isUserWhite ~= isUserWhite or vm.isGameReady then
        waitForGameReady()
        vm:newGame(isUserWhite, false)
    end
    waitForGameReady()
end

SimTest.add("app: launches as white with the starting position", function()
    startAppGame(true)
    SimTest.expectEq(vm.boardGrid:getVisibleBoard(), START, "visible board")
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
    SimTest.expectEq(vm.boardGrid:getVisibleBoard(), vm.chessGame:getBoard(), "view shows the engine's board")
    local moves = vm.moveGrid.moveList
    SimTest.expectEq(#moves, 1, "one row in the move list")
    SimTest.expect(string.find(moves[1][1], "e4", 1, true) ~= nil, "first move mentions e4, got '" .. tostring(moves[1][1]) .. "'")
    SimTest.screenshot("02_after_e4_white")
end)

SimTest.add("app: crank back through history and return", function()
    startAppGame(true)
    userMove("d2", "d4")
    waitForComputerReply()
    vm.boardGrid:previousPosition()
    vm.boardGrid:previousPosition()
    SimTest.expectEq(vm.boardGrid:getVisibleBoard(), START, "two steps back is the start")
    vm.boardGrid:setBoardToActivePos()
    SimTest.expectEq(vm.boardGrid:getVisibleBoard(), vm.chessGame:getBoard(), "back to the current position")
end)

SimTest.add("app: undo restores the start", function()
    startAppGame(true)
    userMove("g1", "f3")
    waitForComputerReply()
    vm:undoMove()
    SimTest.waitFrames(15)
    SimTest.expectEq(vm.chessGame:getBoard(), START, "engine board")
    SimTest.expectEq(vm.boardGrid:getVisibleBoard(), START, "visible board")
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
    SimTest.expectEq(vm.boardGrid:getVisibleBoard(), vm.chessGame:getBoard(), "view shows the engine's board")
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
    local boardData = saved:get(GAME_SAVE_KEYS.BoardGrid)
    SimTest.expectEq(boardData.orientation, "absolute", "orientation marker")
    SimTest.expectEq(boardData.boardList[#boardData.boardList], vm.chessGame:getBoard(), "last saved board is absolute")
end)

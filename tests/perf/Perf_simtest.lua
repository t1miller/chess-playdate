-- Timings of what one button press costs, for running on a Playdate:
--
--   SIM_TEST_MAIN=tests/perf/perf_main.lua SIM_TEST_DEVICE=1 tests/run_sim_tests.sh
--
-- Each measurement is printed ("perf: ...") into results.json's log.

import "ChessViewModel"

local now <const> = playdate.getCurrentTimeMilliseconds

---@param label string
---@param n integer
---@param fn fun()
local function measure(label, n, fn)
    fn() -- warm up (first-call allocations, caches)
    local start = now()
    for _ = 1, n do fn() end
    local ms = (now() - start) / n
    SimTest.print(("perf: %-34s %7.1f ms"):format(label, ms))
end

---@type ChessViewModel
local vm

SimTest.add("perf: one button press", function()
    vm = ChessViewModel()
    SimTest.waitUntil(function() return vm.isGameReady end, 20, "game ready")
    vm.twoPlayer = false
    vm:newGame(true, false)
    SimTest.waitUntil(function() return vm.isGameReady end, 20, "game ready")
    -- a middlegame position with plenty of moves
    vm:loadPosition("r1b2rk1/2q1b1pp/p2ppn2/1p6/3QP3/1BN1B3/PPP3PP/R4RK1 w - - 0 1")
    SimTest.waitFrames(5)
    local game = vm.chessGame

    measure("rules: legalMoves", 5, function() game.game:legalMoves() end)
    measure("ChessGame:legalTargets", 5, function() game:legalTargets("c3") end)
    measure("ChessGame:movablePieces", 5, function() game:movablePieces() end)
    measure("rules: status", 5, function() game.game:status() end)
    measure("board refresh (no changes)", 10, function() vm:refreshViews() end)
    measure("legal moves, new position (C)", 10, function()
        local state = game.game.states[#game.game.states]
        state.legal, state.legalFrom = nil, nil
        game.game:legalMoves()
    end)
    measure("d-pad press (cursor jump)", 10, function()
        vm.boardGrid:setCursorSquare("e1")
        vm.boardGrid:moveCursor(0, 1)
    end)
    measure("A: pick up a piece", 5, function()
        vm.boardGrid:clearSelection()
        vm.boardGrid:setCursorSquare("c3")
        vm.inputHandler.AButtonDown()
    end)
    vm.boardGrid:clearSelection()
    measure("A: move (play + undo after)", 3, function()
        vm.boardGrid:setCursorSquare("a2")
        vm.inputHandler.AButtonDown()          -- pick up
        vm.boardGrid:setCursorSquare("a3")
        local start = now()
        vm.inputHandler.AButtonDown()          -- move
        SimTest.print(("perf:   (the moving A alone %d ms)"):format(now() - start))
        -- put things back without waiting for the computer
        vm.gameNumber += 1
        vm.computerStartPending = false
        game:undoMoves(1)
        vm.history:pop(1)
        vm:refreshViews()
    end)

    -- what making a move costs, piece by piece
    measure("rules: play + undo", 5, function() game.game:play("a2a3") game.game:undo() end)
    measure("ChessGame:refreshStatus", 5, function() game:refreshStatus() end)
    measure("move list redraw", 5, function()
        vm.moveGrid:show(vm.history:getMoveRows(), vm.history:getViewIndex())
    end)
    measure("captured pieces", 5, function()
        vm.capturedPieces:addPieces(Board.missingPieces(vm.history:getViewedBoard()))
    end)
    measure("board showPosition (no changes)", 5, function()
        vm.boardGrid:showPosition(vm.history:getViewedBoard())
    end)
    measure("sound", 5, function() playSoundForGame(game) end)
    measure("debug log line", 5, function() DebugLog.add("perf %d", 1) end)

    -- whole frames: an idle frame, and frames while a piece slides
    measure("idle frame (sprite update)", 20, function() GameLoop.frame() end)
    vm.boardGrid:setCursorSquare("a2")
    vm.inputHandler.AButtonDown()
    vm.boardGrid:setCursorSquare("a3")
    vm.inputHandler.AButtonDown()
    local start, frames = now(), 0
    for _ = 1, 8 do
        GameLoop.frame()
        frames += 1
    end
    SimTest.print(("perf: %-34s %7.1f ms"):format("frame while a piece slides", (now() - start) / frames))
end)

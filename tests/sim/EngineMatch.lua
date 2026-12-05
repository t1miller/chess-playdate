-- Engine match: numbfish (the Lua port) against Jester (the engine the
-- game used before), at the same time per move, in the Simulator.
-- NumbfishGame is the referee: it checks every move and decides results.
--
-- Each opening is played twice, once with numbfish as white and once as
-- black. Results go to results.json via SimTest.print.

import "engine/LuaJester"
import "engine/numbfish/Numbfish"
import "engine/numbfish/NumbfishNotation"
import "engine/numbfish/NumbfishGame"
import "engine/numbfish/NumbfishBook"
import "game/Board"

local NF = Numbfish
local now <const> = playdate.getCurrentTimeMilliseconds

local MOVE_MS <const> = 500       -- thinking time per move, for both engines
local MAX_PLIES <const> = 200     -- longer games are scored as draws
local JESTER_MAX_DEPTH <const> = 10
local NUMBFISH_YIELD_MS <const> = 20

local OPENINGS <const> = {
    "e2e4 e7e5 g1f3 b8c6",
    "d2d4 d7d5 c2c4 e7e6",
    "e2e4 c7c5 g1f3 d7d6",
    "d2d4 g8f6 c2c4 g7g6",
    "c2c4 e7e5 b1c3 g8f6",
    "e2e4 e7e6 d2d4 d7d5",
}

local ABORT <const> = {}

-- run fn in a coroutine, giving the frame loop a turn whenever it yields
local function runInCoroutine(fn)
    local co = coroutine.create(fn)
    local results
    while true do
        local packed = table.pack(coroutine.resume(co))
        if not packed[1] then
            error(debug.traceback(co, tostring(packed[2])), 0)
        end
        if coroutine.status(co) == "dead" then
            results = packed
            break
        end
        coroutine.yield()
    end
    return table.unpack(results, 2, results.n)
end

local function squareName(index)
    return Board.squareName(Board.squareIndexToFileRank(index))
end

local book = nil
local function loadBook()
    local path = "engine/numbfish/books/Perfect2021.bin"
    local f = assert(playdate.file.open(path, playdate.file.kFileRead))
    book = NF.Book.new(f:read(playdate.file.getSize(path)))
    f:close()
end

-- numbfish's move: book move if there is one, else iterative deepening
-- until MOVE_MS runs out (the depth in progress is abandoned)
local function numbfishMove(game, searcher, stats)
    local bookMove = book:pickMove(game)
    if bookMove then
        stats.bookMoves += 1
        return bookMove
    end
    local pos = game:position()
    local deadline = now() + MOVE_MS
    local lastYield = now()
    local best, depthDone = nil, 0
    searcher:startSearch(pos, game:searchHistory())
    searcher.onNode = function(nodes)
        if nodes % 32 == 0 then
            local t = now()
            if t > deadline and best ~= nil then
                error(ABORT, 0)
            end
            if t - lastYield > NUMBFISH_YIELD_MS then
                coroutine.yield()
                lastYield = now()
            end
        end
    end
    runInCoroutine(function()
        for depth = 1, 40 do
            local ok, move = pcall(searcher.searchDepth, searcher, depth)
            if not ok then
                if move == ABORT then break end
                error(move, 0)
            end
            if move ~= nil then best = move end
            depthDone = depth
            if now() > deadline then break end
        end
    end)
    searcher.onNode = nil
    stats.depthTotal += depthDone
    stats.searchedMoves += 1
    stats.nodes += searcher.nodes
    if best == nil then
        return game:legalMoves()[1]
    end
    return NF.moveToUci(pos, best)
end

-- Jester's move, played on its own board; returns it in coordinate notation
local function jesterMove(game, stats)
    Js_searchTimeout = MOVE_MS / 1000
    Js_maxDepth = JESTER_MAX_DEPTH
    Js_maxDepthSeek = JESTER_MAX_DEPTH - 1
    playdate.resetElapsedTime()
    runInCoroutine(function() JesterEngine.play() end)
    stats.depthTotal += Js_depth_Seek or 0
    stats.searchedMoves += 1
    local from, to = squareName(Js_origSquare), squareName(Js_destSquare)
    local uci = from .. to
    -- a pawn reaching the last rank: Jester promotes to a queen
    local fromFile, fromRank = Board.squareIndexToFileRank(Js_origSquare)
    local _, toRank = Board.squareIndexToFileRank(Js_destSquare)
    local piece = Board.pieceAt(game:board(), fromFile, fromRank):upper()
    if piece == "P" and (toRank == 8 or toRank == 1) then
        uci = uci .. "q"
    end
    return uci
end

local function playGame(opening, numbfishWhite, seed)
    math.randomseed(seed)
    local game = NF.Game.new()
    local searcher = NF.Searcher.new()
    runInCoroutine(function()
        JesterEngine.initGame()
        JesterEngine.updateDisplay()
    end)
    local stats = {
        numbfish = { depthTotal = 0, searchedMoves = 0, nodes = 0, bookMoves = 0 },
        jester = { depthTotal = 0, searchedMoves = 0 },
    }

    -- the opening moves, on both boards
    for uci in opening:gmatch("%S+") do
        assert(game:play(uci), "opening move " .. uci)
        assert(runInCoroutine(function() return JesterEngine.enterMove(uci:sub(1, 2), uci:sub(3, 4), "") end),
            "Jester rejected opening move " .. uci)
    end

    while game:status() == NF.STATUS.PLAYING and game:moveCount() < MAX_PLIES do
        local whiteToMove = game:sideToMove() == NF.WHITE
        local numbfishToMove = whiteToMove == numbfishWhite
        local uci
        if numbfishToMove then
            uci = numbfishMove(game, searcher, stats.numbfish)
            local ok = runInCoroutine(function()
                return JesterEngine.enterMove(uci:sub(1, 2), uci:sub(3, 4), "")
            end)
            if not ok then
                return { result = "aborted", reason = "Jester rejected " .. uci, game = game, stats = stats }
            end
        else
            uci = jesterMove(game, stats.jester)
        end
        if game:play(uci) == nil then
            return {
                result = "aborted",
                reason = (numbfishToMove and "numbfish" or "Jester") .. " played illegal " .. uci,
                game = game, stats = stats,
            }
        end
        -- both engines must agree on the board
        if JesterEngine.getBoard() ~= game:board() then
            return { result = "aborted", reason = "boards differ after " .. uci, game = game, stats = stats }
        end
        coroutine.yield()
    end

    local status = game:status()
    local result = "1/2-1/2"
    if status == NF.STATUS.CHECKMATE then
        -- the side to move is mated
        result = game:sideToMove() == NF.WHITE and "0-1" or "1-0"
    end
    return { result = result, reason = status == NF.STATUS.PLAYING and "move limit" or status,
        game = game, stats = stats }
end

SimTest.add("match: numbfish vs Jester", function()
    loadBook()
    local score, games = 0, 0
    local tally = { win = 0, draw = 0, loss = 0, aborted = 0 }
    for o, opening in ipairs(OPENINGS) do
        for _, numbfishWhite in ipairs({ true, false }) do
            local r = playGame(opening, numbfishWhite, o * 2 + (numbfishWhite and 0 or 1))
            local outcome
            if r.result == "aborted" then
                outcome = "aborted"
            elseif r.result == "1/2-1/2" then
                outcome = "draw"
            elseif (r.result == "1-0") == numbfishWhite then
                outcome = "win"
            else
                outcome = "loss"
            end
            tally[outcome] += 1
            if outcome ~= "aborted" then
                games += 1
                score += (outcome == "win" and 1 or (outcome == "draw" and 0.5 or 0))
            end
            local n, j = r.stats.numbfish, r.stats.jester
            SimTest.print(("game %d: numbfish %s, %s (%s) in %d plies | numbfish avg depth %.1f, %d nps, %d book moves | Jester avg depth %.1f")
                :format(games + tally.aborted, numbfishWhite and "white" or "black", outcome, r.reason, r.game:moveCount(),
                    n.searchedMoves > 0 and n.depthTotal / n.searchedMoves or 0,
                    n.searchedMoves > 0 and n.nodes * 1000 // (n.searchedMoves * MOVE_MS) or 0,
                    n.bookMoves,
                    j.searchedMoves > 0 and j.depthTotal / j.searchedMoves or 0))
            SimTest.print("  moves: " .. table.concat(r.game.moves, " "))
        end
    end
    SimTest.print(("numbfish %d wins, %d draws, %d losses, %d aborted: %.1f / %d")
        :format(tally.win, tally.draw, tally.loss, tally.aborted, score, games))
end)

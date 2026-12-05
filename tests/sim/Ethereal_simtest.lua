-- The Ethereal chess engine (C, c/ethereal) called from Lua through
-- c/main.c, inside the Simulator.

import "simtests/fixtures/ethereal_reference"
import "simtests/fixtures/ethereal_reference_d6"

local KIWIPETE <const> = "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1"

-- search as the game does, a slice per frame (a long blocking search trips
-- the device's 10-second watchdog); returns bestMove's results
local function steppedSearch(fen, timeMs, depth)
    SimTest.expect(ethereal.startSearch(fen, "", timeMs, depth), "search started")
    while true do
        local move, d, score, nodes, ms = ethereal.stepSearch(50)
        if move ~= false then
            return move, d, score, nodes, ms
        end
        SimTest.waitFrames(1)
    end
end

SimTest.add("ethereal: the C engine is reachable from Lua", function()
    SimTest.expect(ethereal ~= nil and ethereal.bestMove ~= nil, "the ethereal table from c/main.c")
    ethereal.init(2)
    SimTest.expectEq(ethereal.perft("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", 3), 8902, "perft 3")
    SimTest.expectEq(ethereal.perft(KIWIPETE, 2), 2039, "kiwipete perft 2")
end)

-- same best move and node count as the original Ethereal 12.75 (on the
-- device this also checks the ARM build of the engine)
local function checkReference(reference)
    ethereal.init(2)
    local cases = 0
    for line in reference:gmatch("[^\n]+") do
        local fen, depth, move, nodes = line:match("^([^|]+)|(%d+)|([^|]+)|(%d+)$")
        ethereal.newGame()
        local got, gotDepth, _, gotNodes = steppedSearch(fen, 0, tonumber(depth))
        SimTest.expectEq(got, move, fen .. " move")
        SimTest.expectEq(gotNodes, tonumber(nodes), fen .. " nodes")
        SimTest.expectEq(gotDepth, tonumber(depth), fen .. " depth")
        cases += 1
        SimTest.waitFrames(1)
    end
    SimTest.expect(cases >= 10, "reference positions read")
end

SimTest.add("ethereal: searches like the original Ethereal 12.75 (depth 6)", function()
    checkReference(SIM_FIXTURES.ethereal_reference_d6)
end)

-- depth 9 takes many minutes on a Playdate
SimTest.add("ethereal: searches like the original Ethereal 12.75 (depth 9)", function()
    checkReference(SIM_FIXTURES.ethereal_reference)
end, { simulatorOnly = true })

SimTest.add("ethereal: no move when mated, time limit respected", function()
    ethereal.init(2)
    SimTest.expectEq(ethereal.bestMove("7k/6Q1/6K1/8/8/8/8/8 b - - 0 1", "", 0, 3), nil, "mated side")
    ethereal.newGame()
    local move, depth, score, nodes, ms = ethereal.bestMove(KIWIPETE, "", 1000, 0)
    SimTest.expect(move ~= nil, "found a move")
    SimTest.expect(ms <= 1100, "1000 ms search took " .. ms .. " ms")
    SimTest.print(("ethereal: kiwipete 1000 ms -> %s, depth %d, score %d, %d nodes, %d nps (Simulator, not device)")
        :format(move, depth, score, nodes, math.floor(nodes / math.max(ms, 1) * 1000)))
end)

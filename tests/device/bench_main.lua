-- Engine benchmark to run ON A PLAYDATE (build with tests/build_device_bench.sh).
-- Measures the C engine (Ethereal) and the Lua engine (numbfish) on the
-- real hardware and shows the results on screen. The last step is one
-- 5-second search without a screen update, to see whether the device
-- tolerates a long blocking call.

import "CoreLibs/graphics"

import "engine/numbfish/Numbfish"
import "engine/numbfish/NumbfishNotation"

local gfx <const> = playdate.graphics
local now <const> = playdate.getCurrentTimeMilliseconds

local START <const> = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
local KIWIPETE <const> = "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1"
local MIDDLEGAME <const> = "r1b2rk1/2q1b1pp/p2ppn2/1p6/3QP3/1BN1B3/PPP3PP/R4RK1 w - - 0 1"

local lines = { "Chess engine benchmark (" .. (playdate.isSimulator and "Simulator" or "device") .. ")" }
local results = {}

local function show(text)
    lines[#lines + 1] = text
    print(text)
end

local function runEthereal(label, fen, ms)
    ethereal.newGame()
    local move, depth, score, nodes, elapsed = ethereal.bestMove(fen, "", ms, 0)
    -- divide first: nodes * 1000 overflows 32-bit Lua integers
    local nps = math.floor(nodes / math.max(elapsed, 1) * 1000)
    results[#results + 1] = { engine = "ethereal", label = label, ms = elapsed, depth = depth, nodes = nodes, nps = nps }
    show(("C  %s %dms: d%d %s %dk nps"):format(label, elapsed, depth, move, nps // 1000))
end

local steps = {
    function()
        local t = now()
        ethereal.init(2)
        show(("C  init: %d ms"):format(now() - t))
    end,
    function()
        local t = now()
        local n = ethereal.perft(START, 4)
        local ms = now() - t
        show(("C  perft 4: %d in %d ms"):format(n, ms))
        results[#results + 1] = { engine = "ethereal", label = "perft 4", ms = ms, nodes = n }
    end,
    function() runEthereal("start", START, 1000) end,
    function() runEthereal("kiwipete", KIWIPETE, 1000) end,
    function() runEthereal("middlegame", MIDDLEGAME, 3000) end,
    function()
        local searcher = Numbfish.Searcher.new()
        local pos = Numbfish.parseFEN(START)
        searcher:startSearch(pos, {})
        local t, depth = now(), 0
        while now() - t < 2000 and depth < 20 do
            depth += 1
            searcher:searchDepth(depth)
        end
        local ms = now() - t
        local nps = math.floor(searcher.nodes / math.max(ms, 1) * 1000)
        results[#results + 1] = { engine = "numbfish", label = "start", ms = ms, depth = depth, nodes = searcher.nodes, nps = nps }
        show(("Lua start %dms: d%d %d nps"):format(ms, depth, nps))
    end,
    function()
        show("C  5 s blocking search...")
    end,
    function() runEthereal("blocking", MIDDLEGAME, 5000) end,
    function()
        show("Done. Results saved as bench.json.")
        playdate.datastore.write({ results = results, lines = lines }, "bench", true)
    end,
}

local step = 0
function playdate.update()
    gfx.clear()
    for i, text in ipairs(lines) do
        gfx.drawText(text, 6, 4 + (i - 1) * 20)
    end
    -- run one step per frame, after the screen shows the previous result
    step += 1
    if steps[step] then
        steps[step]()
    end
end

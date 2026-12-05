-- Engine benchmark to run ON A PLAYDATE (build with tests/build_device_bench.sh).
-- Measures the C engine (Ethereal) and the Lua engine (numbfish) on the
-- real hardware and shows the results on screen. bench.json is saved
-- before every step, so if the device crashes it shows the step that did.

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

local function save(status)
    playdate.datastore.write({ status = status, results = results, lines = lines }, "bench", true)
end

local function show(text)
    lines[#lines + 1] = text
    print(text)
end

local function runEthereal(label, fen, ms, depthLimit)
    ethereal.newGame()
    local move, depth, score, nodes, elapsed = ethereal.bestMove(fen, "", ms, depthLimit or 0)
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
    -- same recursive work on the game's stack and on the engine task's
    function()
        local onMain = ethereal.benchStack(16, false)
        local onTask = ethereal.benchStack(16, true)
        results[#results + 1] = { engine = "c", label = "stack", mainMs = onMain, taskMs = onTask }
        show(("C  2^16 calls: game stack %d ms, engine stack %d ms"):format(onMain, onTask))
    end,
    function()
        local parts = {}
        for depth = 1, 3 do
            local t = now()
            local n = ethereal.perft(START, depth)
            parts[#parts + 1] = ("d%d=%d %dms"):format(depth, n, now() - t)
        end
        results[#results + 1] = { engine = "ethereal", label = "perft", detail = table.concat(parts, " ") }
        show("C  perft " .. table.concat(parts, " "))
    end,
    -- the same perft on the game stack and on the engine stack
    function()
        local t = now()
        local here = ethereal.perftHere(START, 3)
        local hereMs = now() - t
        t = now()
        local task = ethereal.perft(START, 3)
        local taskMs = now() - t
        results[#results + 1] = { engine = "ethereal", label = "perft3 stacks", gameStackMs = hereMs, taskStackMs = taskMs }
        show(("C  perft 3 (%d/%d): game stack %d ms, engine stack %d ms"):format(here, task, hereMs, taskMs))
    end,
    -- random reads: small table (fits the cache) vs large (external RAM)
    function()
        local small = ethereal.benchMemory(2, 200000)
        local medium = ethereal.benchMemory(64, 200000)
        local large = ethereal.benchMemory(1024, 200000)
        results[#results + 1] = { engine = "c", label = "memory", smallMs = small, mediumMs = medium, largeMs = large }
        show(("C  200k reads: 2KB %d ms, 64KB %d ms, 1MB %d ms"):format(small, medium, large))
    end,
    -- a short depth-limited search: how many nodes per second?
    function() runEthereal("start d3", START, 0, 3) end,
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
    -- a 3 s search a 20 ms slice per frame, as the game does it
    function()
        ethereal.newGame()
        assert(ethereal.startSearch(MIDDLEGAME, "", 3000, 0), "startSearch")
        local t, frames = now(), 0
        return function()
            frames += 1
            local move, depth, _, nodes, elapsed = ethereal.stepSearch(20)
            if move == false then
                return true -- keep stepping next frame
            end
            if move == nil then
                show("C  stepped search failed")
                return
            end
            depth, nodes, elapsed = depth or 0, nodes or 0, elapsed or 0
            local ms = now() - t
            local nps = math.floor(nodes / math.max(elapsed, 1) * 1000)
            results[#results + 1] = { engine = "ethereal", label = "stepped", ms = ms, depth = depth, nodes = nodes, nps = nps, frames = frames }
            show(("C  stepped %dms: d%d %s %dk nps, %d frames (%.1f fps)"):format(ms, depth, move, nps // 1000, frames, frames * 1000 / ms))
        end
    end,
    function()
        show("Done. Results saved as bench.json.")
    end,
}

local step = 0
local stepper = nil   -- a step that runs over several frames
function playdate.update()
    gfx.clear()
    for i, text in ipairs(lines) do
        gfx.drawText(text, 6, 4 + (i - 1) * 20)
    end
    if stepper then
        if not stepper() then stepper = nil end
        return
    end
    -- run one step per frame, after the screen shows the previous result
    step += 1
    if steps[step] then
        save("running step " .. step)
        local continuation = steps[step]()
        if type(continuation) == "function" then stepper = continuation end
        if not stepper then save(steps[step + 1] and ("finished step " .. step) or "done") end
    end
end

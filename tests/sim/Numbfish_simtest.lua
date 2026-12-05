-- The Numbfish engine inside the Playdate's own Lua runtime, which uses
-- 32-bit numbers (desktop Lua uses 64-bit). Same reference data as the
-- unit tests in tests/unit/Numbfish*_test.lua.

import "engine/numbfish/Numbfish"
import "engine/numbfish/NumbfishNotation"
import "engine/numbfish/NumbfishGame"
import "engine/numbfish/NumbfishBook"
import "simtests/fixtures/numbfish_search_reference"
import "simtests/fixtures/rules_reference"
import "simtests/fixtures/book_reference"

local NF = Numbfish
local BOOK_PATH <const> = "engine/numbfish/books/Perfect2021.bin"

local function readFile(path)
    local size = playdate.file.getSize(path)
    local f = assert(playdate.file.open(path, playdate.file.kFileRead), "can't open " .. path)
    local data = f:read(size)
    f:close()
    return data
end

SimTest.add("numbfish: the Playdate runtime uses 32-bit integers", function()
    SimTest.expectEq(math.maxinteger, 0x7FFFFFFF, "math.maxinteger")
end)

SimTest.add("numbfish: search matches the Python original", function()
    local totalNodes, start = 0, playdate.getCurrentTimeMilliseconds()
    for _, case in ipairs(SIM_FIXTURES.numbfish_search_reference) do
        local pos = NF.parseFEN(case.fen)
        local history = {}
        for _, fen in ipairs(case.history) do history[NF.parseFEN(fen).board] = true end
        local searcher = NF.Searcher.new()
        searcher:startSearch(pos, history)
        for _, want in ipairs(case.depths) do
            local move, score = searcher:searchDepth(want.depth)
            local label = case.name .. " depth " .. want.depth
            SimTest.expectEq(move and NF.moveToUci(pos, move) or nil, want.move, label .. " move")
            SimTest.expectEq(score, want.score, label .. " score")
            SimTest.expectEq(searcher.nodes, want.nodes, label .. " nodes")
        end
        totalNodes += searcher.nodes
        SimTest.waitFrames(1)
    end
    local ms = playdate.getCurrentTimeMilliseconds() - start
    SimTest.print(("numbfish: %d nodes in %d ms (Simulator speed, not device)"):format(totalNodes, ms))
end, { simulatorOnly = true }) -- Lua numbfish is ~60x slower on the device

local function perft(pos, depth)
    local total = 0
    for _, m in ipairs(pos:genMoves()) do
        local nextPos = pos:move(m)
        if not NF.canKillKing(nextPos) then
            total += (depth == 1 and 1 or perft(nextPos, depth - 1))
        end
    end
    return total
end

SimTest.add("numbfish: perft matches python-chess", function()
    for _, case in ipairs(SIM_FIXTURES.rules_reference.perft) do
        local pos = NF.parseFEN(case.fen)
        -- the deepest counts take a while; two plies cover every move type here
        for depth = 1, math.min(2, #case.counts) do
            SimTest.expectEq(perft(pos, depth), case.counts[depth], case.name .. " depth " .. depth)
        end
        SimTest.waitFrames(1)
    end
end, { simulatorOnly = true }) -- Lua numbfish is ~60x slower on the device

SimTest.add("numbfish: random games follow python-chess", function()
    for g, plies in ipairs(SIM_FIXTURES.rules_reference.games) do
        if g > 6 then break end
        local game = NF.Game.new()
        for ply, line in ipairs(plies) do
            local uci, san, fen, legal, status = line:match("^([^|]+)|([^|]+)|([^|]+)|([^|]+)|([^|]+)$")
            local label = ("game %d ply %d"):format(g, ply)
            local info = game:play(uci)
            SimTest.expect(info ~= nil, label .. " move " .. uci .. " accepted")
            SimTest.expectEq(info.san, san, label .. " san")
            SimTest.expectEq(game:fen(), fen, label .. " fen")
            SimTest.expectEq(#game:legalMoves(), tonumber(legal), label .. " legal moves")
            SimTest.expectEq(game:status(), status, label .. " status")
        end
        SimTest.waitFrames(1)
    end
end, { simulatorOnly = true }) -- Lua numbfish is ~60x slower on the device

SimTest.add("numbfish: opening book keys and moves with 32-bit numbers", function()
    local book = NF.Book.new(readFile(BOOK_PATH))
    local function hex(hi, lo) return ("%08x%08x"):format(hi, lo) end
    for _, case in ipairs(SIM_FIXTURES.book_reference.keys) do
        SimTest.expectEq(hex(NF.Book.keyForFen(case.fen)), case.key, "key for " .. case.fen)
    end
    for w, walk in ipairs(SIM_FIXTURES.book_reference.walks) do
        for s, step in ipairs(walk) do
            local game = NF.Game.new()
            for uci in step.moves:gmatch("%S+") do game:play(uci) end
            local label = ("walk %d step %d"):format(w, s)
            SimTest.expectEq(hex(NF.Book.keyForFen(NF.renderFEN(game:position()))), step.key, label .. " key")
            local entries = {}
            for _, m in ipairs(book:movesFor(game)) do entries[#entries + 1] = m.uci .. ":" .. m.weight end
            SimTest.expectEq(table.concat(entries, " "), step.entries, label .. " entries")
        end
        SimTest.waitFrames(1)
    end
end, { simulatorOnly = true }) -- Lua numbfish is ~60x slower on the device

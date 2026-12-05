-- The Numbfish engine inside the Playdate's own Lua runtime, which uses
-- 32-bit numbers (desktop Lua uses 64-bit). Same reference data as the
-- unit tests in tests/unit/Numbfish*_test.lua (the rules and the book).

import "engine/numbfish/Numbfish"
import "engine/numbfish/NumbfishNotation"
import "engine/numbfish/NumbfishGame"
import "engine/numbfish/NumbfishBook"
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

-- the C engine's legal moves (NF.fastLegalMoves, set up by ChessGame)
-- must be exactly the Lua rules' moves, in every position of the
-- python-chess reference games
SimTest.add("numbfish: legal moves from C match the Lua rules", function()
    local fast = assert(NF.fastLegalMoves, "ChessGame sets NF.fastLegalMoves")
    local function sorted(list)
        table.sort(list)
        return table.concat(list, " ")
    end
    local positions = 0
    for g, plies in ipairs(SIM_FIXTURES.rules_reference.games) do
        if g > 6 then break end
        local game = NF.Game.new()
        for ply, line in ipairs(plies) do
            local uci = line:match("^([^|]+)|")
            game:play(uci)
            local state = game.states[#game.states]
            NF.fastLegalMoves = nil
            local luaMoves = game:legalMoves()
            state.legal, state.legalFrom = nil, nil   -- forget them
            NF.fastLegalMoves = fast
            local cMoves = game:legalMoves()
            SimTest.expectEq(sorted(cMoves), sorted(luaMoves), ("game %d ply %d"):format(g, ply))
            positions += 1
        end
        SimTest.waitFrames(1)
    end
    NF.fastLegalMoves = fast
    SimTest.print(("compared %d positions"):format(positions))
end, { simulatorOnly = true }) -- the Lua side is slow on the device

SimTest.add("numbfish: legal moves are cached per position", function()
    local game = NF.Game.new()
    SimTest.expectEq(#game:legalMoves(), 20, "start")
    local list = game:legalMoves()
    list[1] = "junk"                                  -- callers get copies
    SimTest.expectEq(game:legalMoves()[1] ~= "junk", true, "cache not changed by callers")
    game:play("e2e4")
    SimTest.expectEq(#game:legalMoves(), 20, "black's 20 replies")
    SimTest.expectEq(table.concat(game:legalTargets("g8"), " "), "f6 h6", "knight targets after e4")
    game:undo()
    SimTest.expectEq(table.concat(game:legalTargets("g1"), " "), "f3 h3", "white's again after undo")
    SimTest.expectEq(#game:movablePieces(), 10, "8 pawns and 2 knights can move")
end)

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

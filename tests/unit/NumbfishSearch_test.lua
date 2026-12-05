-- The Lua port must search exactly like the original Python numbfish in
-- classical mode: same best move, score and node count at every depth.
-- Reference data: tests/fixtures/numbfish_search_reference.lua, generated
-- by tests/tools/numbfish_reference.py.
--
--   tests/run_unit_tests.sh   (or: lua tests/unit/NumbfishSearch_test.lua)

dofile("src/engine/numbfish/Numbfish.lua")
dofile("src/engine/numbfish/NumbfishNotation.lua")
local cases = dofile("tests/fixtures/numbfish_search_reference.lua")

local failures, checks = 0, 0
local function eq(actual, expected, name)
    checks = checks + 1
    if actual ~= expected then
        failures = failures + 1
        print(("FAIL %s: got %s, expected %s"):format(name, tostring(actual), tostring(expected)))
    end
end

for _, case in ipairs(cases) do
    local pos = Numbfish.parseFEN(case.fen)
    local history = {}
    for _, fen in ipairs(case.history) do
        history[Numbfish.parseFEN(fen).board] = true
    end
    local searcher = Numbfish.Searcher.new()
    searcher:startSearch(pos, history)
    for _, want in ipairs(case.depths) do
        local move, score = searcher:searchDepth(want.depth)
        local label = case.name .. " depth " .. want.depth
        eq(move and Numbfish.moveToUci(pos, move) or nil, want.move, label .. " move")
        eq(score, want.score, label .. " score")
        eq(searcher.nodes, want.nodes, label .. " nodes")
    end
end

print(("%d checks, %d failures"):format(checks, failures))
---@diagnostic disable-next-line: undefined-global -- desktop Lua
os.exit(failures == 0 and 0 or 1)

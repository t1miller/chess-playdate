-- Tests for src/game/ChessClock.lua (plain Lua 5.4, run from the repo root):
--
--   tests/run_unit_tests.sh   (or: lua tests/unit/ChessClock_test.lua)

dofile("src/game/ChessClock.lua")

local failures, checks = 0, 0
local function eq(actual, expected, name)
    checks = checks + 1
    if actual ~= expected then
        failures = failures + 1
        print(("FAIL %s: got %s, expected %s"):format(name, tostring(actual), tostring(expected)))
    end
end

-- a clock the tests move by hand
local t = 0
local function now() return t end

local blitz = assert(ChessClock.control("blitz"))  -- 5+3

do -- the controls on offer
    eq(#ChessClock.CONTROLS, 4, "four time controls")
    local keys = {}
    for _, c in ipairs(ChessClock.CONTROLS) do keys[#keys + 1] = c.key end
    eq(table.concat(keys, " "), "bullet blitz rapid classical", "fastest first")
    eq(ChessClock.control("nope"), nil, "unknown control")
end

do -- neither clock runs until both sides have moved
    t = 0
    local c = ChessClock.new(blitz, now)
    c:resume()
    t = 10000
    eq(c:timeLeft("white"), 300000, "white's first move is free")
    eq(c:isRunning(), false, "not running before the first move")
    c:moved()
    t = 25000
    eq(c:timeLeft("black"), 300000, "black's first move is free")
    c:moved()
    eq(c:isRunning(), true, "running after both have moved")
    eq(c:timeLeft("white"), 300000, "no increment for the free moves")
    t = 35000
    eq(c:timeLeft("white"), 290000, "white's clock runs")
    eq(c:timeLeft("black"), 300000, "black's doesn't")
end

do -- moves add the increment and switch clocks
    t = 0
    local c = ChessClock.new(blitz, now)
    c:moved(); c:moved()   -- free first moves
    c:resume()
    t = 4000
    c:moved()              -- white thought 4 s, gets 3 back
    eq(c:timeLeft("white"), 299000, "white: 300 - 4 + 3")
    eq(c.sideToMove, "black", "black to move")
    t = 6000
    eq(c:timeLeft("black"), 298000, "black's clock runs")
    c:moved()
    eq(c:timeLeft("black"), 301000, "black: 300 - 2 + 3")
end

do -- pausing stops the running clock; resuming picks up where it was
    t = 0
    local c = ChessClock.new(blitz, now)
    c:moved(); c:moved()
    t = 1000
    eq(c:timeLeft("white"), 299000, "running")
    c:pause()
    t = 60000
    eq(c:timeLeft("white"), 299000, "paused: no time passes")
    c:moved()   -- a move while paused (shouldn't happen, but mustn't start it)
    eq(c:isRunning(), false, "a move doesn't restart a paused clock")
    c:resume()
    t = 61000
    eq(c:timeLeft("black"), 299000, "black's runs after resume")
end

do -- running out of time
    t = 0
    local bullet = assert(ChessClock.control("bullet"))
    local c = ChessClock.new(bullet, now)
    c:moved(); c:moved()
    t = 119999
    eq(c:flagged(), nil, "1 ms left")
    t = 120000
    eq(c:flagged(), "white", "white flagged")
    eq(c:timeLeft("white"), 0, "never below zero")
    t = 200000
    eq(c:timeLeft("white"), 0, "still zero")
end

do -- display
    eq(ChessClock.format(300000), "5:00", "whole minutes")
    eq(ChessClock.format(299001), "5:00", "rounds up: a clock showing 0:00 has run out")
    eq(ChessClock.format(61000), "1:01", "minutes and seconds")
    eq(ChessClock.format(20000), "0:20", "20 s")
    eq(ChessClock.format(19999), "0:19.9", "tenths under 20 s")
    eq(ChessClock.format(9300), "0:09.3", "tenths")
    eq(ChessClock.format(0), "0:00.0", "out of time")
    eq(ChessClock.format(30 * 60000), "30:00", "classical")
    eq(ChessClock.format(3600000 + 61000), "1:01:01", "over an hour (increments add up)")
end

do -- saving and loading
    t = 0
    local c = ChessClock.new(blitz, now)
    c:moved(); c:moved()
    t = 7000
    c:moved()
    t = 9000
    local saved = c:toSavedTable()
    eq(saved.key, "blitz", "saved control")
    eq(saved.white, 296000, "saved white")
    eq(saved.black, 298000, "saved black, its running time included")
    eq(saved.sideToMove, "black", "saved side")
    t = 50000
    local loaded = assert(ChessClock.fromSavedTable(saved, now))
    eq(loaded:isRunning(), false, "loaded paused")
    eq(loaded:timeLeft("black"), 298000, "loaded black")
    loaded:resume()
    t = 51000
    eq(loaded:timeLeft("black"), 297000, "runs after resume")
    eq(loaded.ply, 3, "loaded ply")
    eq(ChessClock.fromSavedTable({ key = "nope" }, now), nil, "bad save")
    eq(ChessClock.fromSavedTable(nil, now), nil, "no save")
end

do -- clocks kept by a server (Lichess)
    t = 0
    local c = ChessClock.remote(2000, now)
    c:resume()
    c:sync(600000, 590000, 4)
    eq(c.sideToMove, "white", "white to move after 4 plies")
    eq(c:isRunning(), true, "runs once both have moved")
    t = 5000
    eq(c:timeLeft("white"), 595000, "white's runs locally")
    eq(c:timeLeft("black"), 590000, "black's doesn't")
    c:moved()
    eq(c:timeLeft("white"), 597000, "increment estimated after a move")
    eq(c.sideToMove, "black", "black's turn")
    t = 1000000
    eq(c:timeLeft("black"), 0, "black ran out locally")
    eq(c:flagged(), nil, "but the server decides timeouts")
    c:sync(597000, 1000, 5)
    eq(c:timeLeft("black"), 1000, "the server's word wins")
    c:pause()
    c:sync(100, 200, 1)
    eq(c:isRunning(), false, "a paused clock stays paused; before both moved it wouldn't run anyway")
end

print(("%d checks, %d failures"):format(checks, failures))
if failures > 0 then os.exit(1) end ---@diagnostic disable-line: undefined-global

-- SimTest: a tiny test framework that runs inside the Playdate Simulator.
--
-- Tests run one after another in a coroutine that is resumed once per
-- frame, so a test can wait for timers, animations and the chess engine
-- with SimTest.waitUntil / SimTest.waitFrames.
--
-- Results are written to the datastore as results.json (in the Simulator's
-- Disk/Data/<bundleID>/ folder). When an output directory is passed on the
-- Simulator command line, screenshots are saved there and the Simulator
-- quits once the tests finish. tests/run_sim_tests.sh does all of this.

import "CoreLibs/graphics"

local gfx <const> = playdate.graphics

-- reference data from tests/fixtures, filled in by the files the runner
-- generates (simtests/fixtures/*.lua)
---@type table<string, any>
SIM_FIXTURES = SIM_FIXTURES or {}
local now <const> = playdate.getCurrentTimeMilliseconds

SimTest = {
    tests = {},
    results = {},
    log = {},
    outDir = playdate.argv and playdate.argv[2] or nil,
    finished = false,
}

-- options.simulatorOnly: skip on a real Playdate (e.g. too slow there)
function SimTest.add(name, fn, options)
    if options and options.simulatorOnly and not playdate.isSimulator then
        return
    end
    table.insert(SimTest.tests, { name = name, fn = fn })
end

function SimTest.print(msg)
    table.insert(SimTest.log, tostring(msg))
    print(msg)
end

function SimTest.waitFrames(n)
    for _ = 1, n do
        coroutine.yield()
    end
end

function SimTest.waitUntil(condition, timeoutSeconds, description)
    local start = now()
    while not condition() do
        if now() - start > timeoutSeconds * 1000 then
            error("timed out after " .. timeoutSeconds .. "s waiting for " .. (description or "condition"), 2)
        end
        coroutine.yield()
    end
end

function SimTest.expect(condition, description)
    if not condition then
        error("expected " .. description, 2)
    end
end

function SimTest.expectEq(actual, expected, description)
    if actual ~= expected then
        error(("%s: expected %s, got %s"):format(description, tostring(expected), tostring(actual)), 2)
    end
end

-- save the current screen as <outDir>/<name>.png (Simulator only)
function SimTest.screenshot(name)
    -- let piece animations (200 ms) finish and the sprites redraw first
    SimTest.waitFrames(15)
    if SimTest.outDir and playdate.simulator then
        playdate.simulator.writeToFile(gfx.getDisplayImage(), SimTest.outDir .. "/" .. name .. ".png")
    end
end

local function writeResults(fatalError, status)
    local passed, failed = 0, 0
    for _, r in ipairs(SimTest.results) do
        if r.passed then passed += 1 else failed += 1 end
    end
    playdate.datastore.write({
        passed = passed,
        failed = failed,
        total = #SimTest.tests,
        fatalError = fatalError,
        status = status or "finished",
        results = SimTest.results,
        log = SimTest.log,
    }, "results", true)
end

local function runAll()
    for _, test in ipairs(SimTest.tests) do
        local start = now()
        -- xpcall keeps the traceback; yielding inside it is fine in Lua 5.4
        local ok, err = xpcall(test.fn, debug.traceback)
        table.insert(SimTest.results, {
            name = test.name,
            passed = ok,
            error = (not ok) and tostring(err) or nil,
            ms = now() - start,
        })
        SimTest.print((ok and "PASS " or "FAIL ") .. test.name .. ((not ok) and ("\n" .. tostring(err)) or ""))
        -- on a device nothing else reports progress; a crash keeps this
        writeResults(nil, "ran " .. #SimTest.results .. " of " .. #SimTest.tests)
    end
end

local runner = nil

-- call once per frame from playdate.update
function SimTest.update()
    if SimTest.finished then
        return
    end
    if runner == nil then
        runner = coroutine.create(runAll)
    end
    local ok, err = coroutine.resume(runner)
    if not ok then
        SimTest.fail(debug.traceback(runner, tostring(err)))
        return
    end
    if coroutine.status(runner) == "dead" then
        SimTest.finish()
    end
end

function SimTest.finish(fatalError)
    if SimTest.finished then
        return
    end
    SimTest.finished = true
    writeResults(fatalError)
    if SimTest.outDir and playdate.simulator then
        playdate.simulator.exit()
    end
end

-- an error outside a test (e.g. in a timer callback) ends the run
function SimTest.fail(message)
    SimTest.print("FATAL " .. tostring(message))
    SimTest.finish(tostring(message))
end

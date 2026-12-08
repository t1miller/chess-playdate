-- DebugLog: the last few dozen game events, kept in memory for the debug
-- panel and saved to the datastore as debuglog.json, so they can be read
-- back from a device after something goes wrong (pdutil datadisk, then
-- Data/<bundleID>/debuglog.json), or sent with new game > Report a problem
-- (debug/BugReport.lua).
--
-- Writing to flash takes a while on a Playdate, so the file is written at
-- most once a second (and by DebugLog.flush when the game closes or the
-- device sleeps), not on every event.
--
-- DebugLog.start() runs first at launch: it keeps the last session's log as
-- debuglog-previous.json (this session's log would overwrite it within a
-- second) and notes whether that session ended cleanly (session.json). A
-- Lua error is logged, with its traceback, by DebugLog.logError.

---@class DebugLog
---@field lines string[]
---@field maxLines integer
---@field flushPending boolean a write is scheduled
---@field previousCleanExit boolean? false if the last session crashed (or the battery died); nil on the first launch
DebugLog = {
    lines = {},
    maxLines = 60,
    flushPending = false,
    previousCleanExit = nil,
}

local FLUSH_DELAY_MS <const> = 1000
-- traceback lines kept for a Lua error
local MAX_TRACE_LINES <const> = 12

local function timestamp()
    local t = playdate.getTime()
    return ("%02d:%02d:%02d.%03d"):format(t.hour, t.minute, t.second, t.millisecond)
end

-- at launch, before anything is logged: keep the last session's log and
-- note how it ended
function DebugLog.start()
    local store = playdate.datastore
    local previous = store.read("debuglog")
    if previous then
        store.write(previous, "debuglog-previous", true)
    end
    local session = store.read("session")
    if session then
        DebugLog.previousCleanExit = session.cleanExit == true
    end
    store.write({ cleanExit = false, started = playdate.getSecondsSinceEpoch() }, "session")
end

-- the game is closing or the device going to sleep: the session ended
-- cleanly so far (a sleeping device may still wake up and crash later,
-- which sets it back on the next DebugLog.start)
function DebugLog.markCleanExit()
    playdate.datastore.write({ cleanExit = true }, "session")
end

-- DebugLog.add("computer move %s in %d ms", move, ms)
---@param fmt string a string.format pattern
---@param ... any
function DebugLog.add(fmt, ...)
    local ok, text = pcall(string.format, fmt, ...)
    if not ok then text = fmt end
    local line = timestamp() .. " " .. text
    table.insert(DebugLog.lines, line)
    while #DebugLog.lines > DebugLog.maxLines do
        table.remove(DebugLog.lines, 1)
    end
    print("debug: " .. text)
    if not DebugLog.flushPending then
        DebugLog.flushPending = true
        -- timers run on the game's own stack, never on the engine task's,
        -- where file access can fail on the device
        playdate.timer.performAfterDelay(FLUSH_DELAY_MS, DebugLog.flush)
    end
end

-- a Lua error (from xpcall with debug.traceback): log it and write the log
-- now, since the game is about to stop
---@param trace string the error message and its traceback
function DebugLog.logError(trace)
    local n = 0
    for line in tostring(trace):gmatch("[^\n]+") do
        n = n + 1
        if n > MAX_TRACE_LINES then break end
        DebugLog.add("%s%s", n == 1 and "CRASH " or "  ", (line:gsub("^%s+", "")))
    end
    DebugLog.flush()
end

-- write the log to debuglog.json now
function DebugLog.flush()
    DebugLog.flushPending = false
    playdate.datastore.write({ lines = DebugLog.lines }, "debuglog", true)
end

-- the newest n lines, newest last
---@param n integer
---@return string[] newest last
function DebugLog.recent(n)
    local first = math.max(1, #DebugLog.lines - n + 1)
    local out = {}
    for i = first, #DebugLog.lines do
        out[#out + 1] = DebugLog.lines[i]
    end
    return out
end

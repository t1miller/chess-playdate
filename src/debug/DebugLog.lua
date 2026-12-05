-- DebugLog: the last few dozen game events, kept in memory for the debug
-- panel and saved to the datastore as debuglog.json, so they can be read
-- back from a device after something goes wrong (pdutil datadisk, then
-- Data/<bundleID>/debuglog.json).
--
-- Writing to flash takes a while on a Playdate, so the file is written at
-- most once a second (and by DebugLog.flush when the game closes or the
-- device sleeps), not on every event.

---@class DebugLog
---@field lines string[]
---@field maxLines integer
---@field flushPending boolean a write is scheduled
DebugLog = {
    lines = {},
    maxLines = 60,
    flushPending = false,
}

local FLUSH_DELAY_MS <const> = 1000

local function timestamp()
    local t = playdate.getTime()
    return ("%02d:%02d:%02d.%03d"):format(t.hour, t.minute, t.second, t.millisecond)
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

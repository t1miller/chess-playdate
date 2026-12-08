-- BugReport: what new game > Report a problem sends to the server
-- (POST /reports, server/src/reports.ts): the player's description, a few
-- facts about the game and device, and the game's datastore files.
--
-- The online file's token (the player's login for online play) is removed:
-- it never leaves the Playdate.
--
-- Plain Lua (no Playdate APIs): the file reader and JSON encoder are passed
-- in, so it can be unit tested (tests/unit/BugReport_test.lua).

---@class BugReportData
---@field description string
---@field meta table<string, any>
---@field files table<string, any> datastore name -> its decoded contents

BugReport = {
    -- the datastore files sent, most useful first
    FILES = { "debuglog", "debuglog-previous", "session", "gameSave", "settings", "puzzles", "online" },
    -- longest description the keyboard takes (the server keeps up to 1000)
    MAX_DESCRIPTION = 500,
    -- the encoded report is kept under this (the server takes up to 256 KB)
    MAX_BYTES = 200 * 1024,
}

---@param value any
---@return any
local function copy(value)
    if type(value) ~= "table" then return value end
    local out = {}
    for k, v in pairs(value) do out[k] = copy(v) end
    return out
end

-- the online file without the player's token
---@param online table
---@return table
function BugReport.withoutSecrets(online)
    local out = copy(online)
    if type(out.identity) == "table" then
        out.identity.token = nil
    end
    return out
end

---@param text string?
---@return string
function BugReport.trimDescription(text)
    text = (text or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if #text > BugReport.MAX_DESCRIPTION then
        text = text:sub(1, BugReport.MAX_DESCRIPTION)
    end
    return text
end

---@param readFile fun(name: string): any the decoded datastore file, or nil
---@param encode fun(value: table): string JSON
---@param meta table<string, any> version, device and so on
---@param description string? what the player typed
---@param maxBytes integer? default BugReport.MAX_BYTES
---@return BugReportData report
---@return string body the report as JSON
function BugReport.build(readFile, encode, meta, description, maxBytes)
    maxBytes = maxBytes or BugReport.MAX_BYTES
    local files = {}
    for _, name in ipairs(BugReport.FILES) do
        local ok, data = pcall(readFile, name)
        if ok and data ~= nil then
            if name == "online" and type(data) == "table" then
                data = BugReport.withoutSecrets(data)
            end
            files[name] = data
        end
    end
    local report = { description = BugReport.trimDescription(description), meta = copy(meta), files = files }

    -- too big: leave out the biggest files until it fits
    local body = encode(report)
    while #body > maxBytes do
        local biggest, biggestSize = nil, 0
        for name, data in pairs(files) do
            local size = #encode({ data })
            if size > biggestSize then biggest, biggestSize = name, size end
        end
        if biggest == nil then break end
        files[biggest] = nil
        report.meta.dropped = report.meta.dropped or {}
        table.insert(report.meta.dropped, ("%s (%d bytes)"):format(biggest, biggestSize))
        body = encode(report)
    end
    return report, body
end

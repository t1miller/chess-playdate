-- Tests for src/debug/BugReport.lua (plain Lua 5.4, run from the repo root):
--
--   tests/run_unit_tests.sh   (or: lua tests/unit/BugReport_test.lua)

dofile("src/debug/BugReport.lua")

local failures, checks = 0, 0
local function eq(actual, expected, name)
    checks = checks + 1
    if actual ~= expected then
        failures = failures + 1
        print(("FAIL %s: got %s, expected %s"):format(name, tostring(actual), tostring(expected)))
    end
end

-- a small JSON encoder: enough to measure sizes (keys sorted, so it's stable)
local function encode(v)
    local t = type(v)
    if t == "string" then return '"' .. v:gsub('[%c"\\]', function(c) return ("\\u%04x"):format(c:byte()) end) .. '"' end
    if t == "number" or t == "boolean" then return tostring(v) end
    if t == "nil" then return "null" end
    if #v > 0 then
        local parts = {}
        for i, x in ipairs(v) do parts[i] = encode(x) end
        return "[" .. table.concat(parts, ",") .. "]"
    end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys)
    local parts = {}
    for _, k in ipairs(keys) do parts[#parts + 1] = encode(tostring(k)) .. ":" .. encode(v[k]) end
    return "{" .. table.concat(parts, ",") .. "}"
end

local function reader(files)
    return function(name) return files[name] end
end

-- ---------- the online token stays on the Playdate

do
    local online = { identity = { id = "p1", name = "trent", token = "secret-token" }, games = { "g1" } }
    local report, body = BugReport.build(reader({ online = online }), encode, { version = "1.1.0" }, "it broke")
    eq(report.files.online.identity.token, nil, "token removed")
    eq(report.files.online.identity.name, "trent", "rest of identity kept")
    eq(report.files.online.games[1], "g1", "rest of online kept")
    eq(online.identity.token, "secret-token", "the file itself isn't changed")
    eq(body:find("secret-token", 1, true), nil, "token not in the body")
    eq(report.description, "it broke", "description")
    eq(report.meta.version, "1.1.0", "meta")
end

-- ---------- missing and unreadable files are left out

do
    local files = { debuglog = { lines = { "a", "b" } }, settings = { difficulty = "3" } }
    local function read(name)
        if name == "puzzles" then error("corrupt file") end
        return files[name]
    end
    local report = BugReport.build(read, encode, {}, nil)
    eq(report.files.debuglog.lines[2], "b", "log included")
    eq(report.files.settings.difficulty, "3", "settings included")
    eq(report.files.gameSave, nil, "no save, nothing sent")
    eq(report.files.puzzles, nil, "unreadable file skipped")
    eq(report.description, "", "no description")
end

-- ---------- too big: the biggest files go first

do
    local big = { data = string.rep("x", 5000) }
    local medium = { data = string.rep("y", 2000) }
    local files = { debuglog = { lines = { "short" } }, gameSave = big, puzzles = medium }
    local report, body = BugReport.build(reader(files), encode, {}, "", 3000)
    eq(report.files.gameSave, nil, "biggest dropped")
    eq(report.files.puzzles ~= nil, true, "the rest kept once it fits")
    eq(report.files.debuglog ~= nil, true, "log kept")
    eq(#report.meta.dropped, 1, "one file dropped")
    eq(report.meta.dropped[1]:match("^gameSave"), "gameSave", "dropped file named")
    eq(#body <= 3000, true, "body fits")

    report, body = BugReport.build(reader(files), encode, {}, "", 1000)
    eq(report.files.puzzles, nil, "second biggest dropped too")
    eq(#report.meta.dropped, 2, "two files dropped")
    eq(#body <= 1000, true, "body fits again")
end

-- ---------- descriptions are trimmed

do
    eq(BugReport.trimDescription("  hello \n"), "hello", "whitespace trimmed")
    eq(#BugReport.trimDescription(string.rep("a", 900)), BugReport.MAX_DESCRIPTION, "long description cut")
    eq(BugReport.trimDescription(nil), "", "nil description")
end

print(("%d checks, %d failures"):format(checks, failures))
if failures > 0 then os.exit(1) end ---@diagnostic disable-line: undefined-global

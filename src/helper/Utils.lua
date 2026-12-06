import "CoreLibs/frameTimer"

local DEBUG <const> = false

---@generic T
---@param x T[]
---@return T[]
function reverseTable(x)
    local rev = {}
    for i=#x, 1, -1 do
        rev[#rev+1] = x[i]
    end
    return rev
end

---@param inputstr string
---@param sep string? defaults to whitespace
---@return string[]
function splitString (inputstr, sep)
    if sep == nil then
        sep = "%s"
    end
    local t={}
    for str in string.gmatch(inputstr, "([^"..sep.."]+)") do
        table.insert(t, str)
    end
    return t
end

---@param t1 any
---@param t2 any
---@param ignore_mt boolean?
---@return boolean
function deepcompare(t1,t2,ignore_mt)
    local ty1 = type(t1)
    local ty2 = type(t2)
    if ty1 ~= ty2 then return false end
    -- non-table types can be directly compared
    if ty1 ~= 'table' and ty2 ~= 'table' then return t1 == t2 end
    -- as well as tables which have the metamethod __eq
    local mt = getmetatable(t1)
    if not ignore_mt and mt and mt.__eq then return t1 == t2 end

    for k1,v1 in pairs(t1) do
        local v2 = t2[k1]
        if v2 == nil or not deepcompare(v1,v2) then return false end
    end

    for k2,v2 in pairs(t2) do
        local v1 = t1[k2]
        if v1 == nil or not deepcompare(v1,v2) then return false end
    end

    return true
end

-- Text to draw as it is: Playdate text treats * and _ as bold and italic
-- markers, so names like "magnus_fan" need them doubled.
---@param text string
---@return string
function plainText(text)
    return (text:gsub("_", "__"):gsub("%*", "**"))
end

---@param msg any
---@param debug boolean
function printDebug(msg, debug)
    if debug then
        if type(msg) == "table" then
            printTable(msg)
        else
            print(msg)
        end
    end
end

---@generic A, B
---@param statement any
---@param arg1 A
---@param arg2 B
---@return A|B
function iif(statement, arg1, arg2)
    if statement then
        return arg1
    else
        return arg2
    end
end

---@param delayMs number
function sleep(delayMs)
    playdate.resetElapsedTime()
    while playdate.getElapsedTime()*100 < delayMs do end
end

local resetElapsedTime<const> = playdate.resetElapsedTime
local getElapsedTime<const> = playdate.getElapsedTime
local coroutineStatus<const> = coroutine.status
local coroutineResume<const> = coroutine.resume
---@param co thread resumed every interval ms until it finishes
---@param estimatedTotalTime number seconds, for the progress percentage
---@param interval integer ms
---@param onProgressCallback fun(percent: number)?
---@param onDoneCallback fun()?
---@return _Timer
function longRunningTask(co, estimatedTotalTime, interval, onProgressCallback, onDoneCallback)

    resetElapsedTime()
    local timer = nil
    timer = playdate.timer.keyRepeatTimerWithDelay(0, interval, function()
        if onProgressCallback then
            onProgressCallback((getElapsedTime() / estimatedTotalTime) * 100)
        end

        if coroutineStatus(co) == "suspended" then
            local ok, err = coroutineResume(co)
            if not ok then
                -- surface errors from the task instead of hanging forever
                if timer then timer:remove() end
                error(debug.traceback(co, tostring(err)), 0)
            end
        elseif coroutineStatus(co) == "dead" then
            -- user might click new game while computer is thinking
            if timer then
                printDebug("Utils: longRunningTask() timer removed", DEBUG)
                timer:remove()
            end

            if onDoneCallback then
                printDebug("Utils: longRunningTask() onDoneCallback called", DEBUG)
                onDoneCallback()
            end
        end
    end)
    return timer
end

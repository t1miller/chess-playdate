-- ChessClock: the two clocks of a timed game (Fischer increment).
--
-- Plain Lua with the time source passed in (now() in milliseconds), so it can
-- be tested off the Playdate. The game reports moves with moved(); the clock
-- of the side to move runs, and a side whose clock reaches zero has lost on
-- time (see flagged()).
--
-- Like Lichess, neither clock runs until each side has made its first move,
-- and the increment is added after every move made with the clocks running.

---@alias ClockSide "white"|"black"

---@class TimeControl
---@field key string "bullet", "blitz", ...
---@field label string "Bullet"
---@field detail string "2+1": minutes + seconds added per move
---@field baseMs integer
---@field incrementMs integer

---@class SavedChessClock
---@field key string
---@field white integer ms left
---@field black integer
---@field ply integer
---@field sideToMove ClockSide

---@class ChessClock
---@field control TimeControl
---@field now fun(): integer
---@field remaining table<ClockSide, integer> ms left, as of when the running clock started
---@field ply integer moves made so far
---@field sideToMove ClockSide
---@field runningSince integer? when the side to move's clock started, while it runs
---@field paused boolean
---@field serverKept boolean? the times come from a server (Lichess), which also decides timeouts
ChessClock = {}
ChessClock.__index = ChessClock

-- the time controls offered when starting a game, fastest first
ChessClock.CONTROLS = {
    { key = "bullet", label = "Bullet", detail = "2+1", baseMs = 2 * 60000, incrementMs = 1000 },
    { key = "blitz", label = "Blitz", detail = "5+3", baseMs = 5 * 60000, incrementMs = 3000 },
    { key = "rapid", label = "Rapid", detail = "10+5", baseMs = 10 * 60000, incrementMs = 5000 },
    { key = "classical", label = "Classical", detail = "30+20", baseMs = 30 * 60000, incrementMs = 20000 },
}

---@param key string?
---@return TimeControl?
function ChessClock.control(key)
    for _, c in ipairs(ChessClock.CONTROLS) do
        if c.key == key then return c end
    end
    return nil
end

local function other(side)
    return side == "white" and "black" or "white"
end

-- A new game's clocks: full time each, white to move, not running yet.
---@param control TimeControl
---@param now fun(): integer
---@return ChessClock
function ChessClock.new(control, now)
    local self = setmetatable({}, ChessClock)
    self.control = control
    self.now = now
    self.remaining = { white = control.baseMs, black = control.baseMs }
    self.ply = 0
    self.sideToMove = "white"
    self.runningSince = nil
    self.paused = false
    return self
end

-- Clocks kept by a server (a Lichess game): sync() sets them from what it
-- reports, they run locally in between, and they never flag (the server
-- ends the game on time).
---@param incrementMs integer
---@param now fun(): integer
---@return ChessClock
function ChessClock.remote(incrementMs, now)
    local self = ChessClock.new({ key = "remote", label = "Online", detail = "", baseMs = 0, incrementMs = incrementMs }, now)
    self.serverKept = true
    return self
end

-- set the clocks to what the server reports: ms left for each side, as of
-- now, and the side to move after `ply` moves
---@param whiteMs integer
---@param blackMs integer
---@param ply integer
function ChessClock:sync(whiteMs, blackMs, ply)
    self.remaining = { white = whiteMs, black = blackMs }
    self.ply = ply
    self.sideToMove = ply % 2 == 0 and "white" or "black"
    self.runningSince = nil
    if not self.paused then
        self:resume()
    end
end

-- true once both sides have moved: from then on the side to move's clock runs
---@return boolean
function ChessClock:started()
    return self.ply >= 2
end

-- whether the side to move's clock is ticking right now
---@return boolean
function ChessClock:isRunning()
    return self.runningSince ~= nil
end

-- start the side to move's clock, if it should be running
function ChessClock:resume()
    self.paused = false
    if self.runningSince == nil and self:started() then
        self.runningSince = self.now()
    end
end

-- stop the running clock, keeping what's left (menu open, game over, ...)
function ChessClock:pause()
    self.paused = true
    self:stopRunning()
end

function ChessClock:stopRunning()
    if self.runningSince ~= nil then
        local side = self.sideToMove
        self.remaining[side] = self.remaining[side] - (self.now() - self.runningSince)
        self.runningSince = nil
    end
end

-- ms left for a side now
---@param side ClockSide
---@return integer
function ChessClock:timeLeft(side)
    local left = self.remaining[side]
    if side == self.sideToMove and self.runningSince ~= nil then
        left = left - (self.now() - self.runningSince)
    end
    return math.max(0, left)
end

-- the side to move made a move: stop its clock (adding the increment) and
-- start the other's
function ChessClock:moved()
    local mover = self.sideToMove
    local wasStarted = self:started()
    self:stopRunning()
    if wasStarted then
        self.remaining[mover] = self.remaining[mover] + self.control.incrementMs
    end
    self.ply = self.ply + 1
    self.sideToMove = other(mover)
    if not self.paused then
        self:resume()
    end
end

-- the side whose time has run out, if any (only the side to move's clock
-- runs, so only it can run out)
---@return ClockSide?
function ChessClock:flagged()
    if self.serverKept then return nil end
    if self:timeLeft(self.sideToMove) <= 0 and self:started() then
        return self.sideToMove
    end
    return nil
end

-- "4:59", or "0:09.3" in the last 20 seconds
---@param ms integer
---@return string
function ChessClock.format(ms)
    if ms < 20000 then
        local tenths = ms // 100
        return ("0:%02d.%d"):format(tenths // 10, tenths % 10)
    end
    local seconds = (ms + 999) // 1000
    if seconds >= 3600 then
        return ("%d:%02d:%02d"):format(seconds // 3600, seconds // 60 % 60, seconds % 60)
    end
    return ("%d:%02d"):format(seconds // 60, seconds % 60)
end

-- for the save file (taken with the clocks stopped)
---@return SavedChessClock
function ChessClock:toSavedTable()
    return {
        key = self.control.key,
        white = self:timeLeft("white"),
        black = self:timeLeft("black"),
        ply = self.ply,
        sideToMove = self.sideToMove,
    }
end

-- clocks from a save, paused; nil if the save isn't usable
---@param data any
---@param now fun(): integer
---@return ChessClock?
function ChessClock.fromSavedTable(data, now)
    if type(data) ~= "table" then return nil end
    local control = ChessClock.control(data.key)
    if control == nil or type(data.white) ~= "number" or type(data.black) ~= "number"
        or type(data.ply) ~= "number" or (data.sideToMove ~= "white" and data.sideToMove ~= "black") then
        return nil
    end
    local self = ChessClock.new(control, now)
    self.remaining = { white = data.white, black = data.black }
    self.ply = data.ply
    self.sideToMove = data.sideToMove
    self.paused = true
    return self
end

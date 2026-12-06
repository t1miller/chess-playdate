import "CoreLibs/object"
import "CoreLibs/sprites"
import "CoreLibs/graphics"

import 'online/LichessBot'
import 'game/Levels'
import 'helper/Utils'

-- BotScreen: the Playdate plays Lichess as a BOT account (LichessBot), to
-- rate a difficulty level against other bots (tests/rating/LICHESS.md).
-- Opened from the lobby's Lichess tab when the linked account is a bot.
--
-- Up/down pick the level and left/right the clock before it starts; A
-- starts, and stops it after the current game; B leaves once it's stopped.
-- While it runs the Playdate doesn't lock itself (keep it plugged in).
-- Every move goes to botlog.txt in the game's data folder, for
-- tests/rating/verify_device.sh to check on a Mac.

local gfx <const> = playdate.graphics

local BOT_Z <const> = 950
local THINK_SLICE_MS <const> = 60
local START_FEN <const> = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
local LOG_FILE <const> = "botlog.txt"
-- clocks it offers other bots. Most bots only play bullet and blitz;
-- level 6 (6-12 s a move on the device) needs 5+3 or slower
local CLOCKS <const> = { { 3, 2 }, { 5, 3 }, { 10, 5 }, { 15, 10 } }

---@class BotScreen
---@field online OnlineGames
---@field book NumbfishBook?
---@field onClose fun()
---@field levelIndex integer
---@field clockIndex integer
---@field bot LichessBot?
---@field showing boolean

class('BotScreen').extends(gfx.sprite)

---@param online OnlineGames
---@param book NumbfishBook?
---@param onClose fun()
function BotScreen:init(online, book, onClose)
    BotScreen.super.init(self)
    self.online = online
    self.book = book
    self.onClose = onClose
    self.levelIndex = 4
    self.clockIndex = 1
    self.bot = nil
    self.showing = false
    self.titleFont = gfx.font.new("fonts/Roobert-11-Bold")
    self.font = gfx.font.new("fonts/Roobert-11-Medium")
    self.smallFont = gfx.font.new("fonts/Roobert-10-Bold")
    self:setCenter(0, 0)
    self:moveTo(0, 0)
    self:setSize(400, 240)
    self:setZIndex(BOT_Z)
    self.inputHandler = {
        upButtonDown = function() self:pick(-1, 0) end,
        downButtonDown = function() self:pick(1, 0) end,
        leftButtonDown = function() self:pick(0, -1) end,
        rightButtonDown = function() self:pick(0, 1) end,
        AButtonDown = function() self:toggle() end,
        BButtonDown = function() self:close() end,
    }
end

function BotScreen:show()
    if self.showing then return end
    self.showing = true
    -- the lobby's polling would use up Lichess's rate limit
    self.online:setMode("off")
    self:add()
    playdate.inputHandlers.push(self.inputHandler, true)
    self:markDirty()
end

function BotScreen:close()
    if self:running() then return end
    self.showing = false
    self:remove()
    playdate.inputHandlers.pop()
    playdate.setAutoLockDisabled(false)
    self.bot = nil
    self.onClose()
end

---@return boolean
function BotScreen:running()
    return self.bot ~= nil and (self.bot.running or self.bot:isPlaying())
end

---@param dLevel integer
---@param dClock integer
function BotScreen:pick(dLevel, dClock)
    if self:running() then return end
    self.levelIndex = math.max(1, math.min(#Levels.LIST, self.levelIndex + dLevel))
    self.clockIndex = math.max(1, math.min(#CLOCKS, self.clockIndex + dClock))
    self:markDirty()
end

function BotScreen:toggle()
    if self.bot and self.bot.running then
        self.bot:stop()
    elseif not self:running() then
        self:start()
    end
    self:markDirty()
end

---@param line string
local function appendLog(line)
    local f = playdate.file.open(LOG_FILE, playdate.file.kFileAppend)
    if f then
        f:write(line .. "\n")
        f:close()
    end
end

function BotScreen:start()
    local level = Levels.LIST[self.levelIndex]
    local clock = CLOCKS[self.clockIndex]
    local book = self.book
    self.bot = LichessBot.new({
        api = self.online.api,
        engine = {
            newGame = function() ethereal.newGame() end,
            start = function(moves, l)
                return ethereal.startSearch(START_FEN, table.concat(moves, " "),
                    math.floor(l.seconds * 1000), l.depth, l.nodes)
            end,
            step = function()
                local move, depth, _, nodes, ms = ethereal.stepSearch(THINK_SLICE_MS)
                if move == false then return false end
                if move == nil then return nil end
                return { move = move, depth = depth, nodes = nodes, ms = ms }
            end,
        },
        bookMove = function(moves)
            if book == nil then return nil end
            local game = Numbfish.Game.new()
            for _, m in ipairs(moves) do
                if game:play(m) == nil then return nil end
            end
            return book:pickMove(game)
        end,
        clock = playdate.getCurrentTimeMilliseconds,
        log = appendLog,
        level = level,
        minutes = clock[1],
        increment = clock[2],
    })
    appendLog(("S level %d"):format(self.levelIndex))
    playdate.setAutoLockDisabled(true)
    self.bot:start()
end

function BotScreen:update()
    if not self.showing then return end
    if self.bot then
        self.bot:update()
        -- redraw about twice a second (the status and the score change)
        local phase = playdate.getCurrentTimeMilliseconds() // 500
        if phase ~= self.drawnPhase then
            self.drawnPhase = phase
            self:markDirty()
        end
    end
end

function BotScreen:draw()
    local bot = self.bot
    local level = Levels.LIST[self.levelIndex]
    local clock = CLOCKS[self.clockIndex]
    gfx.pushContext()
        gfx.setColor(gfx.kColorWhite)
        gfx.fillRect(0, 0, 400, 240)
        gfx.setColor(gfx.kColorBlack)
        gfx.fillRect(0, 0, 400, 28)
        gfx.setImageDrawMode(gfx.kDrawModeFillWhite)
        gfx.setFont(self.titleFont)
        gfx.drawText("Lichess bot", 10, 6)
        gfx.setFont(self.font)
        gfx.drawTextAligned(plainText(self.online.lichess.username or ""), 390, 6, kTextAlignment.right)
        gfx.setImageDrawMode(gfx.kDrawModeCopy)

        gfx.setFont(self.titleFont)
        gfx.drawText(("%s: %s"):format(Levels.name(level), level.search), 10, 40)
        gfx.setFont(self.font)
        local speed = LichessBot.speedOf(clock[1], clock[2])
        gfx.drawText(("Offers %s %d+%d, rated"):format(speed, clock[1], clock[2]), 10, 64)
        if bot then
            local s = bot.score
            gfx.drawText(("Played %d: %d won, %d drawn, %d lost"):format(bot.played, s.win, s.draw, s.loss), 10, 92)
            gfx.drawText(("Lichess %s rating: %s"):format(speed, bot.rating and tostring(bot.rating) or "?"), 10, 114)
            local reasons = {}
            for reason, n in pairs(bot.declines) do reasons[#reasons + 1] = reason .. " " .. n end
            table.sort(reasons)
            gfx.setFont(self.smallFont)
            gfx.drawTextInRect(plainText("Declined: " .. (#reasons > 0 and table.concat(reasons, ", ") or "none")),
                10, 138, 380, 18, nil, "...")
            gfx.setFont(self.font)
            gfx.drawTextInRect(plainText(bot.status), 10, 162, 380, 44, nil, "...")
        else
            gfx.drawTextInRect("Plays other bots, one game at a time. Keep the Playdate plugged in; it won't lock while this runs.",
                10, 96, 380, 66)
        end

        gfx.setFont(self.smallFont)
        gfx.drawLine(0, 216, 400, 216)
        local footer
        if bot and bot.running then
            footer = "Ⓐ Stop after this game"
        elseif self:running() then
            footer = "Finishing this game..."
        else
            footer = "Up/Down: level   Left/Right: clock   Ⓐ Start   Ⓑ Back"
        end
        gfx.drawTextInRect(plainText(footer), 10, 221, 380, 18, nil, "...")
    gfx.popContext()
end

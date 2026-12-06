import "CoreLibs/object"
import "CoreLibs/sprites"
import "CoreLibs/graphics"

import 'helper/Utils'

-- OnlineStatus: beside the board in an online game, who you're playing and
-- whose turn it is (or that the game is waiting for an opponent, or a move
-- hasn't reached the server yet).

local gfx <const> = playdate.graphics

local ONLINE_STATUS_Z <const> = 100

---@class OnlineStatus
---@field lines string[]
---@field compact boolean one line, under the clocks
---@field top integer where the full-size panel goes
---@field boldFont _Font
---@field font _Font

class('OnlineStatus').extends(gfx.sprite)

---@param x integer top-left
---@param y integer
---@param width integer
---@param height integer
function OnlineStatus:init(x, y, width, height)
    OnlineStatus.super.init(self)
    self.lines = {}
    self.compact = false
    self.top = y
    self.boldFont = gfx.font.new("fonts/Roobert-11-Bold")
    self.font = gfx.font.new("fonts/Roobert-10-Bold")
    self:setCenter(0, 0)
    self:moveTo(x, y)
    self:setSize(width, height)
    self:setZIndex(ONLINE_STATUS_Z)
end

-- the text for a game; pendingMove: a move of ours hasn't reached the server
---@param view GameView
---@param pendingMove boolean
---@return string[]
function OnlineStatus.describe(view, pendingMove)
    local opponent = view.opponent or "?"
    if view.status == "waiting" then
        if view.visibility == "private" then
            return { "Waiting for a friend", "Code: " .. (view.code or "") }
        end
        return { "Waiting for someone", "to join" }
    end
    local first = "vs " .. opponent
    if view.opponentRating then
        first = first .. " (" .. view.opponentRating .. ")"
    end
    if view.status == "finished" then
        local mine = view.myColor
        local outcome = view.result == "draw" and "Draw" or (view.result == mine and "You won" or "You lost")
        return { first, outcome }
    end
    local second
    if pendingMove then
        second = "Sending move..."
    elseif view.yourTurn then
        second = "Your turn"
    else
        second = "Their turn"
    end
    if view.drawOffer == "opponent" and not pendingMove then
        second = "Offers a draw (Menu)"
    end
    return { first, second }
end

---@param view GameView
---@param pendingMove boolean
function OnlineStatus:showGame(view, pendingMove)
    self.lines = OnlineStatus.describe(view, pendingMove)
    self:add()
    self:markDirty()
end

function OnlineStatus:hide()
    self:remove()
end

-- one line under the clocks (a live Lichess game), or the full panel
---@param compact boolean
function OnlineStatus:setCompact(compact)
    if compact == self.compact then return end
    self.compact = compact
    if compact then
        self:moveTo(self.x, 187)
        self:setSize(self.width, 24)
    else
        self:moveTo(self.x, self.top)
        self:setSize(self.width, 48)
    end
    self:markDirty()
end

function OnlineStatus:draw()
    gfx.pushContext()
        gfx.setColor(gfx.kColorWhite)
        gfx.fillRoundRect(0, 0, self.width, self.height, 6)
        gfx.setColor(gfx.kColorBlack)
        gfx.setLineWidth(2)
        gfx.drawRoundRect(1, 1, self.width - 2, self.height - 2, 6)
        -- the bold font is 22 px tall, the other 20; a line drawn in a
        -- smaller box than its font doesn't show at all
        if self.compact then
            -- the clocks show whose turn it is: the opponent, unless
            -- there's news (sending, a draw offer, the result)
            local second = self.lines[2] or ""
            local text = (second == "Your turn" or second == "Their turn") and (self.lines[1] or "") or second
            gfx.setFont(self.font)
            gfx.drawTextInRect(plainText(text), 8, 2, self.width - 16, 20, nil, "...")
        else
            gfx.setFont(self.boldFont)
            gfx.drawTextInRect(plainText(self.lines[1] or ""), 8, 3, self.width - 16, 22, nil, "...")
            gfx.setFont(self.font)
            gfx.drawTextInRect(plainText(self.lines[2] or ""), 8, 25, self.width - 16, 20, nil, "...")
        end
    gfx.popContext()
end

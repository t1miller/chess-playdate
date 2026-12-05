import "CoreLibs/object"
import "CoreLibs/sprites"
import "CoreLibs/graphics"

import 'game/ChessClock'

-- ClockPanel: the two clocks of a timed game, beside the board under the
-- move list: white's on the left, black's on the right, each with a small
-- disc in its color. The side to move's half is drawn inverted.

local gfx <const> = playdate.graphics

local CLOCK_PANEL_Z <const> = 100

---@class ClockPanel : _Sprite
---@field clock ChessClock?
---@field texts table<ClockSide, string> what each half shows
---@field toMove ClockSide?
---@field font _Font

class('ClockPanel').extends(gfx.sprite)

---@param x integer top-left
---@param y integer
---@param width integer
---@param height integer
function ClockPanel:init(x, y, width, height)
    ClockPanel.super.init(self)
    self.clock = nil
    self.texts = { white = "", black = "" }
    self.toMove = nil
    self.font = gfx.font.new("fonts/Roobert-11-Bold")
    self:setCenter(0, 0)
    self:moveTo(x, y)
    self:setSize(width, height)
    self:setZIndex(CLOCK_PANEL_Z)
end

---@param clock ChessClock
function ClockPanel:show(clock)
    self.clock = clock
    self.texts = { white = "", black = "" }
    self:add()
    self:refresh()
end

function ClockPanel:hide()
    self.clock = nil
    self:remove()
end

-- redraw if what it shows has changed (call every frame)
function ClockPanel:refresh()
    local clock = self.clock
    if clock == nil then return end
    local white = ChessClock.format(clock:timeLeft("white"))
    local black = ChessClock.format(clock:timeLeft("black"))
    if white ~= self.texts.white or black ~= self.texts.black or clock.sideToMove ~= self.toMove then
        self.texts = { white = white, black = black }
        self.toMove = clock.sideToMove
        self:markDirty()
    end
end

---@param side ClockSide
---@param x integer
---@param w integer
function ClockPanel:drawHalf(side, x, w)
    local h = self.height
    local inverted = side == self.toMove
    gfx.setColor(inverted and gfx.kColorBlack or gfx.kColorWhite)
    gfx.fillRoundRect(x, 0, w, h, 6)
    gfx.setColor(gfx.kColorBlack)
    gfx.setLineWidth(2)
    gfx.drawRoundRect(x + 1, 1, w - 2, h - 2, 6)

    -- the side's color: a disc, outlined for white
    local cx, cy, r = x + 12, h // 2, 5
    local ink = inverted and gfx.kColorWhite or gfx.kColorBlack
    gfx.setColor(ink)
    if side == "black" then
        gfx.fillCircleAtPoint(cx, cy, r)
    else
        gfx.setLineWidth(2)
        gfx.drawCircleAtPoint(cx, cy, r)
    end

    gfx.setFont(self.font)
    gfx.setImageDrawMode(inverted and gfx.kDrawModeFillWhite or gfx.kDrawModeFillBlack)
    -- the font is 22 px tall; a smaller box draws nothing
    gfx.drawTextInRect(self.texts[side], x + 20, (h - 22) // 2 + 1, w - 24, 22, nil, nil, kTextAlignment.right)
    gfx.setImageDrawMode(gfx.kDrawModeCopy)
end

function ClockPanel:draw()
    local half = self.width // 2
    gfx.pushContext()
        self:drawHalf("white", 0, half - 1)
        self:drawHalf("black", half + 1, self.width - half - 1)
    gfx.popContext()
end

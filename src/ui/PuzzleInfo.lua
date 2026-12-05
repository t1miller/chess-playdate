-- PuzzleInfo: the box under the move list in puzzle mode: the level and
-- which puzzle, then what to do now ("White to move", "Solved!").
-- It fits between the move list and the captured pieces at the bottom.

import "CoreLibs/object"
import "CoreLibs/sprites"
import "CoreLibs/graphics"

local gfx <const> = playdate.graphics

local INFO_Z <const> = 100
local WIDTH <const> = 140
local HEIGHT <const> = 54
local PAD <const> = 6

---@class PuzzleInfo
---@field title string e.g. "Easy  13/200"
---@field status string e.g. "White to move"
---@field font _Font

class('PuzzleInfo').extends(gfx.sprite)

---@param x integer top-left
---@param y integer
function PuzzleInfo:init(x, y)
    PuzzleInfo.super.init(self)
    self.title = ""
    self.status = ""
    self.font = gfx.font.new("fonts/Roobert-10-Bold")
    self:setSize(WIDTH, HEIGHT)
    self:setCenter(0, 0)
    self:moveTo(x, y)
    self:setZIndex(INFO_Z)
end

---@param title string?
---@param status string?
function PuzzleInfo:set(title, status)
    self.title = title or self.title
    self.status = status or self.status
    self:markDirty()
end

function PuzzleInfo:draw()
    gfx.pushContext()
        gfx.setColor(gfx.kColorWhite)
        gfx.fillRoundRect(0, 0, WIDTH, HEIGHT, 6)
        gfx.setColor(gfx.kColorBlack)
        gfx.setLineWidth(2)
        gfx.drawRoundRect(1, 1, WIDTH - 2, HEIGHT - 2, 6)
        gfx.setFont(self.font)
        local lineHeight = self.font:getHeight() + 2
        gfx.drawTextInRect(self.title, PAD, PAD - 1, WIDTH - 2 * PAD, lineHeight, nil, "...")
        gfx.drawLine(PAD, PAD + lineHeight, WIDTH - PAD, PAD + lineHeight)
        -- the status wraps onto a second line if it needs to
        local y = PAD + lineHeight + 3
        gfx.drawTextInRect(self.status, PAD, y, WIDTH - 2 * PAD, HEIGHT - y - 2, nil, "...")
    gfx.popContext()
end

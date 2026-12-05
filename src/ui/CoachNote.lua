import "CoreLibs/object"
import "CoreLibs/sprites"
import "CoreLibs/graphics"

-- CoachNote: learning mode's two-line note beside the board on how the
-- computer chose its last move ("Saw 5 moves ahead / It's up 1.2
-- pawns"), from ChessGame:computerMoveNote().

local gfx <const> = playdate.graphics

local COACH_NOTE_Z <const> = 100
local WIDTH <const> = 145

---@class CoachNote : _Sprite
---@field text string
---@field font _Font
---@field height integer

class('CoachNote').extends(gfx.sprite)

---@param x integer top-left
function CoachNote:init(x)
    CoachNote.super.init(self)
    self.text = ""
    self.height = 0
    self.font = gfx.font.new("fonts/Roobert-10-Bold")
    self:setCenter(0, 0)
    self:moveTo(x, 0)
    self:setZIndex(COACH_NOTE_Z)
end

-- show the note's lines with its top at y; with room for one line only
-- (timed games, under the clocks), the last line
---@param text string lines separated by "\n"
---@param y integer top
---@param oneLine boolean?
function CoachNote:show(text, y, oneLine)
    if oneLine then
        text = text:match("([^\n]*)$")
    end
    local _, textHeight = gfx.getTextSizeForMaxWidth(text, WIDTH - 6, nil, self.font)
    local height = textHeight + 6
    if text ~= self.text or height ~= self.height then
        self.text = text
        self.height = height
        self:setSize(WIDTH, height)
        self:markDirty()
    end
    self:moveTo(self.x, y)
    self:add()
end

function CoachNote:hide()
    self:remove()
end

function CoachNote:draw()
    gfx.pushContext()
        gfx.setColor(gfx.kColorWhite)
        local h = self.height
        gfx.fillRoundRect(0, 0, WIDTH, h, 5)
        gfx.setColor(gfx.kColorBlack)
        gfx.setLineWidth(1)
        gfx.setDitherPattern(.5, gfx.image.kDitherTypeBayer8x8)
        gfx.drawRoundRect(0, 0, WIDTH, h, 5)
        gfx.setColor(gfx.kColorBlack)
        gfx.drawTextInRect(self.text, 4, 3, WIDTH - 6, h - 3, nil, "...", nil, self.font)
    gfx.popContext()
end

-- ChoiceDialog: a box with a title and a list of choices, for when two
-- buttons (Dialog) aren't enough. Up/down to move, A to choose, B to go
-- back. Drawn like Dialog: black box, white border and text.

import "CoreLibs/object"
import "CoreLibs/sprites"
import "CoreLibs/graphics"

local gfx <const> = playdate.graphics

local DIALOG_Z <const> = 1000
local WIDTH <const> = 220
local PADDING <const> = 10
local TITLE_HEIGHT <const> = 34
local ROW_HEIGHT <const> = 24
local FOOTER_HEIGHT <const> = 30

---@class Choice
---@field label string
---@field detail string? shown at the right of the row, e.g. "12/200"
---@field run fun()

---@class ChoiceDialog
---@field title string
---@field choices Choice[]
---@field onBack fun()?
---@field selected integer
---@field showing boolean
---@field titleFont _Font
---@field font _Font
---@field smallFont _Font
---@field inputHandler table

class('ChoiceDialog').extends(gfx.sprite)

---@param title string
---@param choices Choice[]
---@param onBack fun()? B pressed (the dialog closes either way)
function ChoiceDialog:init(title, choices, onBack)
    ChoiceDialog.super.init(self)
    self.title = title
    self.choices = choices
    self.onBack = onBack
    self.selected = 1
    self.showing = false
    self.titleFont = gfx.font.new("fonts/Roobert-20-Medium")
    self.font = gfx.font.new("fonts/Roobert-11-Bold")
    self.smallFont = gfx.font.new("fonts/Roobert-10-Bold")
    local height = PADDING + TITLE_HEIGHT + #choices * ROW_HEIGHT + FOOTER_HEIGHT
    self:setSize(WIDTH, height)
    self:moveTo(200, 120)
    self:setZIndex(DIALOG_Z)
    self.inputHandler = {
        upButtonDown = function() self:move(-1) end,
        downButtonDown = function() self:move(1) end,
        AButtonDown = function() self:choose(self.selected) end,
        BButtonDown = function() self:back() end,
    }
end

---@param delta integer
function ChoiceDialog:move(delta)
    self.selected = (self.selected - 1 + delta) % #self.choices + 1
    self:markDirty()
end

-- close and run choice i
---@param i integer
function ChoiceDialog:choose(i)
    local choice = self.choices[i]
    if choice == nil then return end
    self:dismiss()
    choice.run()
end

function ChoiceDialog:back()
    self:dismiss()
    if self.onBack then self.onBack() end
end

function ChoiceDialog:show()
    if self.showing then return end
    self.showing = true
    self:add()
    -- mask the board's input while the dialog is up
    playdate.inputHandlers.push(self.inputHandler, true)
end

---@return boolean
function ChoiceDialog:isShowing()
    return self.showing
end

function ChoiceDialog:dismiss()
    if not self.showing then return end
    self.showing = false
    self:remove()
    playdate.inputHandlers.pop()
end

function ChoiceDialog:draw()
    local w, h = self:getSize()
    gfx.pushContext()
        gfx.setColor(gfx.kColorBlack)
        gfx.fillRect(0, 0, w, h)
        gfx.setLineWidth(4)
        gfx.setColor(gfx.kColorWhite)
        gfx.drawRect(0, 0, w, h)

        gfx.setImageDrawMode(gfx.kDrawModeFillWhite)
        gfx.setFont(self.titleFont)
        gfx.drawTextAligned(self.title, w / 2, PADDING, kTextAlignment.center)

        local y = PADDING + TITLE_HEIGHT
        for i, choice in ipairs(self.choices) do
            local selected = i == self.selected
            if selected then
                gfx.setColor(gfx.kColorWhite)
                gfx.fillRoundRect(PADDING, y, w - 2 * PADDING, ROW_HEIGHT - 2, 4)
                gfx.setImageDrawMode(gfx.kDrawModeFillBlack)
            else
                gfx.setImageDrawMode(gfx.kDrawModeFillWhite)
            end
            gfx.setFont(self.font)
            gfx.drawText(choice.label, PADDING + 8, y + 4)
            if choice.detail then
                gfx.setFont(self.smallFont)
                gfx.drawTextAligned(choice.detail, w - PADDING - 8, y + 5, kTextAlignment.right)
            end
            y += ROW_HEIGHT
        end

        gfx.setImageDrawMode(gfx.kDrawModeFillWhite)
        gfx.setFont(self.smallFont)
        gfx.drawTextAligned("Ⓐ Choose   Ⓑ Back", w / 2, h - FOOTER_HEIGHT + 8, kTextAlignment.center)
    gfx.popContext()
end

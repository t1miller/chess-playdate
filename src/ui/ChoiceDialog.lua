-- ChoiceDialog: a box with a title and a list of choices, for when two
-- buttons (Dialog) aren't enough. Up/down to move, A to choose, B to go
-- back. Drawn like Dialog: black box, white border and text.

import "CoreLibs/object"
import "CoreLibs/sprites"
import "CoreLibs/graphics"

import 'helper/Utils'

local gfx <const> = playdate.graphics

local DIALOG_Z <const> = 1000
local MIN_WIDTH <const> = 220
local MAX_WIDTH <const> = 384
local PADDING <const> = 10
-- inside a row: left/right inset of the text, and the gap before its detail
local ROW_INSET <const> = 8
local DETAIL_GAP <const> = 14
local TITLE_HEIGHT <const> = 34
local ROW_HEIGHT <const> = 24
-- the most the dialog can be: the screen, less a little margin
local MAX_HEIGHT <const> = 236
local FOOTER_HEIGHT <const> = 22

---@class Choice
---@field label string
---@field detail string? shown at the right of the row, e.g. "12/200"
---@field run fun()

---@class ChoiceDialog
---@field title string
---@field choices Choice[]
---@field onBack fun()?
---@field selected integer
---@field rowHeight integer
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
    -- wide enough for the title and every row's label and detail
    local width = MIN_WIDTH
    width = math.max(width, self.titleFont:getTextWidth(plainText(title)) + 2 * PADDING + 12)
    for _, choice in ipairs(choices) do
        local w = self.font:getTextWidth(plainText(choice.label)) + 2 * (PADDING + ROW_INSET)
        if choice.detail then
            w = w + DETAIL_GAP + self.smallFont:getTextWidth(plainText(choice.detail))
        end
        width = math.max(width, w)
    end
    width = math.min(MAX_WIDTH, width)
    -- long lists get shorter rows, to stay on screen
    self.rowHeight = math.min(ROW_HEIGHT, (MAX_HEIGHT - PADDING - TITLE_HEIGHT - FOOTER_HEIGHT) // math.max(1, #choices))
    local height = PADDING + TITLE_HEIGHT + #choices * self.rowHeight + FOOTER_HEIGHT
    self:setSize(width, height)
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
        gfx.drawTextInRect(plainText(self.title), PADDING, PADDING, w - 2 * PADDING, TITLE_HEIGHT, nil, "...",
            kTextAlignment.center)

        -- each row's highlight is rowHeight - 2 tall; text is centred in it
        local pillH = self.rowHeight - 2
        local labelY = (pillH - self.font:getHeight()) // 2
        local detailY = (pillH - self.smallFont:getHeight()) // 2 + 1
        local y = PADDING + TITLE_HEIGHT
        for i, choice in ipairs(self.choices) do
            local selected = i == self.selected
            if selected then
                gfx.setColor(gfx.kColorWhite)
                gfx.fillRoundRect(PADDING, y, w - 2 * PADDING, pillH, 4)
                gfx.setImageDrawMode(gfx.kDrawModeFillBlack)
            else
                gfx.setImageDrawMode(gfx.kDrawModeFillWhite)
            end
            local right = w - PADDING - ROW_INSET
            if choice.detail then
                gfx.setFont(self.smallFont)
                local detail = plainText(choice.detail)
                gfx.drawTextAligned(detail, right, y + detailY, kTextAlignment.right)
                right = right - self.smallFont:getTextWidth(detail) - DETAIL_GAP
            end
            gfx.setFont(self.font)
            local left = PADDING + ROW_INSET
            gfx.drawTextInRect(plainText(choice.label), left, y + labelY, right - left, self.font:getHeight(), nil, "...")
            y += self.rowHeight
        end

        gfx.setImageDrawMode(gfx.kDrawModeFillWhite)
        gfx.setFont(self.smallFont)
        gfx.drawTextAligned("Ⓐ Choose   Ⓑ Back", w / 2, h - FOOTER_HEIGHT + 2, kTextAlignment.center)
    gfx.popContext()
end

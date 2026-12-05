-- DebugPanel: an overlay for testing on the device. Press B in a game to
-- open or close it. It shows live state (turn, thinking time, the
-- computer's last search, frame rate, memory, the position) and offers
-- actions: up/down to choose, A to run, B to close.
--
-- The view model supplies the data and the actions (ChessViewModel:debugInfo
-- and ChessViewModel:debugActions).

import "CoreLibs/object"
import "CoreLibs/sprites"
import "CoreLibs/graphics"

import 'debug/DebugLog'

local gfx <const> = playdate.graphics

local PANEL_Z <const> = 2000

---@class DebugPanel
---@field getInfo fun(): string[]
---@field getActions fun(): DebugAction[]
---@field selected integer
---@field message string?
---@field font _Font
---@field lineHeight integer
---@field showing boolean?
---@field inputHandler table

class('DebugPanel').extends(gfx.sprite)

-- getInfo() -> list of strings; getActions() -> list of {label, run}
---@param getInfo fun(): string[]
---@param getActions fun(): DebugAction[]
function DebugPanel:init(getInfo, getActions)
    DebugPanel.super.init(self)
    self.getInfo = getInfo
    self.getActions = getActions
    self.selected = 1
    self.message = nil
    self.font = gfx.font.new("fonts/Roobert-10-Bold")
    -- text rects must be at least a line tall or nothing is drawn
    self.lineHeight = self.font:getHeight() + 1
    self:setSize(400, 240)
    self:setCenter(0, 0)
    self:moveTo(0, 0)
    self:setZIndex(PANEL_Z)
    self.inputHandler = {
        upButtonDown = function() self:moveSelection(-1) end,
        downButtonDown = function() self:moveSelection(1) end,
        AButtonDown = function() self:runSelected() end,
        BButtonDown = function() self:hide() end,
    }
end

---@return boolean
function DebugPanel:isShowing()
    return self.showing == true
end

function DebugPanel:show()
    if self.showing then return end
    self.showing = true
    self.message = nil
    self:add()
    -- mask the game's input while the panel is open
    playdate.inputHandlers.push(self.inputHandler, true)
end

function DebugPanel:hide()
    if not self.showing then return end
    self.showing = false
    self:remove()
    playdate.inputHandlers.pop()
end

function DebugPanel:toggle()
    if self.showing then self:hide() else self:show() end
end

---@param delta integer
function DebugPanel:moveSelection(delta)
    local count = #self.getActions()
    self.selected = (self.selected - 1 + delta) % count + 1
    self:markDirty()
end

function DebugPanel:runSelected()
    local action = self.getActions()[self.selected]
    if action then
        DebugLog.add("debug panel: %s", action.label)
        self.message = action.run() or "done"
        self:markDirty()
    end
end

-- redraw every frame while open, so the numbers stay live
function DebugPanel:update()
    self:markDirty()
end

function DebugPanel:draw()
    gfx.pushContext()
        gfx.setColor(gfx.kColorWhite)
        gfx.fillRect(0, 0, 400, 240)
        gfx.setColor(gfx.kColorBlack)
        gfx.setLineWidth(2)
        gfx.drawRect(1, 1, 398, 238)
        gfx.setFont(self.font)

        local y = 5
        for _, line in ipairs(self.getInfo()) do
            -- "_" and "*" are italic/bold markers in Playdate text; double
            -- them to show them as they are (e.g. NEW_GAME)
            local plain = line:gsub("_", "__"):gsub("%*", "**")
            gfx.drawTextInRect(plain, 6, y, 388, self.lineHeight, nil, "...")
            y += self.lineHeight
        end

        y += 3
        gfx.drawLine(4, y, 396, y)
        y += 4
        for i, action in ipairs(self.getActions()) do
            if i == self.selected then
                gfx.fillRect(4, y - 1, 392, self.lineHeight)
                gfx.setImageDrawMode(gfx.kDrawModeFillWhite)
            end
            gfx.drawText(action.label, 8, y)
            gfx.setImageDrawMode(gfx.kDrawModeCopy)
            y += self.lineHeight
        end

        gfx.drawText("up/down choose  A run  B close" .. (self.message and ("   > " .. self.message) or ""), 6, 240 - self.lineHeight - 4)
    gfx.popContext()
end

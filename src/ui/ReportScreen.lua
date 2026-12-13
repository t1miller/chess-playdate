import "CoreLibs/object"
import "CoreLibs/sprites"
import "CoreLibs/graphics"
import "CoreLibs/keyboard"

import 'ui/TextInput'
import 'debug/BugReport'
import 'helper/Utils'

-- ReportScreen: new game > Report a problem, drawn over the whole screen.
-- The player can type what happened (optional), then send it with the
-- game's log and saved games (debug/BugReport.lua). The view model does the
-- sending: send(description, done) calls done(code) or done(nil, message).
--
-- Up/down pick a row, A chooses, B closes. While the keyboard is up, the
-- description is drawn on the left of it.

local gfx <const> = playdate.graphics
local keyboard <const> = playdate.keyboard

local REPORT_Z <const> = 950
local SCREEN_W <const> = 400
local SCREEN_H <const> = 240
local HEADER_H <const> = 30
local FOOTER_H <const> = 20
local MARGIN <const> = 14
local BOX_Y <const> = HEADER_H + 8
local BOX_H <const> = 80
local BOX_PAD <const> = 6
local ROWS_Y <const> = BOX_Y + BOX_H + 8
local ROW_H <const> = 24
local NOTE <const> = "Sends the game's log and saved games (not your online login)."
local PLACEHOLDER <const> = "Optional: what happened, and what did you expect?"

---@alias ReportSend fun(description: string, done: fun(code: string?, message: string?))

---@class ReportRow
---@field label string
---@field detail string?
---@field run fun()

---@class ReportScreen : _Sprite
---@field send ReportSend
---@field showing boolean
---@field onClose fun()?
---@field description string
---@field state "editing"|"sending"|"sent"
---@field message string? the result of the last send
---@field selected integer
---@field typing boolean the keyboard is up
---@field titleFont _Font
---@field font _Font
---@field boldFont _Font
---@field smallFont _Font
---@field inputHandler table

class('ReportScreen').extends(gfx.sprite)

---@param send ReportSend
function ReportScreen:init(send)
    ReportScreen.super.init(self)
    self.send = send
    self.showing = false
    self.onClose = nil
    self.description = ""
    self.state = "editing"
    self.message = nil
    self.selected = 1
    self.typing = false
    self.font = gfx.font.new("fonts/Roobert-11-Medium")
    self.boldFont = gfx.font.new("fonts/Roobert-11-Bold")
    self.smallFont = gfx.font.new("fonts/Roobert-10-Bold")
    self:setCenter(0, 0)
    self:moveTo(0, 0)
    self:setSize(SCREEN_W, SCREEN_H)
    self:setZIndex(REPORT_Z)
    self.inputHandler = {
        upButtonDown = function() self:move(-1) end,
        downButtonDown = function() self:move(1) end,
        AButtonDown = function() self:choose() end,
        BButtonDown = function() self:hide() end,
        leftButtonDown = function() end,
        rightButtonDown = function() end,
        cranked = function() end,
    }
end

---@return ReportRow[]
function ReportScreen:rows()
    if self.state == "sent" then
        return { { label = "Done", run = function() self:hide() end } }
    end
    if self.state == "sending" then
        return { { label = "Sending...", run = function() end } }
    end
    return {
        { label = self.description == "" and "Describe the problem" or "Edit the description",
            detail = self.description == "" and "optional" or nil,
            run = function() self:editDescription() end },
        { label = self.message and "Try again" or "Send report", run = function() self:sendReport() end },
    }
end

---@param onClose fun()? called when it closes
function ReportScreen:show(onClose)
    if self.showing then return end
    self.showing = true
    self.onClose = onClose
    -- a sent report starts a new one; a failed one keeps its description
    if self.state == "sent" then
        self.description = ""
        self.message = nil
    end
    self.state = "editing"
    self.selected = 1
    self:add()
    self:markDirty()
    -- mask the board's input while it's up
    playdate.inputHandlers.push(self.inputHandler, true)
end

---@return boolean
function ReportScreen:isShowing()
    return self.showing
end

function ReportScreen:hide()
    if not self.showing or self.typing then return end
    self.showing = false
    self:remove()
    playdate.inputHandlers.pop()
    if self.onClose then self.onClose() end
end

---@param delta integer
function ReportScreen:move(delta)
    local n = #self:rows()
    self.selected = (self.selected - 1 + delta) % n + 1
    self:markDirty()
end

function ReportScreen:choose()
    local row = self:rows()[self.selected]
    if row then row.run() end
end

function ReportScreen:editDescription()
    self.typing = true
    self:markDirty()
    TextInput.show(self.description, BugReport.MAX_DESCRIPTION, nil, function(text)
        self.description = BugReport.trimDescription(text)
        -- next, send it
        self.selected = 2
    end, function()
        self:markDirty()
    end, function()
        self.typing = false
        self:markDirty()
    end)
end

function ReportScreen:sendReport()
    if self.state ~= "editing" then return end
    self.state = "sending"
    self.message = nil
    self.selected = 1
    self:markDirty()
    self.send(self.description, function(code, message)
        if code then
            self.state = "sent"
            self.message = ("Sent. Report code: %s\nMention it if you contact the developer."):format(code)
        else
            self.state = "editing"
            self.message = message or "Couldn't send the report."
            self.selected = 2
        end
        self:markDirty()
    end)
end

-- the description (or a placeholder) in a box, showing its end if it's too
-- long to fit
---@param x integer
---@param y integer
---@param w integer
---@param h integer
function ReportScreen:drawDescription(x, y, w, h)
    gfx.setColor(gfx.kColorBlack)
    gfx.setLineWidth(2)
    gfx.drawRoundRect(x, y, w, h, 4)
    local text = self.typing and keyboard.text or self.description
    local font = self.font
    local textW, textH = w - 2 * BOX_PAD, h - 2 * BOX_PAD
    if text == "" and not self.typing then
        gfx.setFont(self.smallFont)
        gfx.drawTextInRect(PLACEHOLDER, x + BOX_PAD, y + BOX_PAD, textW, textH)
        return
    end
    text = plainText(text) .. (self.typing and "|" or "")
    -- The single-font overload draws escapes like "__" literally.
    gfx.setFont(font)
    local _, needed = gfx.getTextSizeForMaxWidth(text, textW)
    gfx.setClipRect(x + BOX_PAD, y + BOX_PAD, textW, textH)
    local top = y + BOX_PAD + math.min(0, textH - needed)
    gfx.drawTextInRect(text, x + BOX_PAD, top, textW, needed + font:getHeight())
    gfx.clearClipRect()
end

function ReportScreen:draw()
    gfx.pushContext()
        gfx.setColor(gfx.kColorWhite)
        gfx.fillRect(0, 0, SCREEN_W, SCREEN_H)

        -- header: black bar with the title
        gfx.setColor(gfx.kColorBlack)
        gfx.fillRect(0, 0, SCREEN_W, HEADER_H)
        gfx.setImageDrawMode(gfx.kDrawModeFillWhite)
        gfx.setFont(self.boldFont)
        local titleW = self.typing and keyboard.left() or SCREEN_W
        gfx.drawTextAligned("Report a problem", titleW / 2, 5, kTextAlignment.center)
        gfx.setImageDrawMode(gfx.kDrawModeCopy)

        if self.typing then
            -- just the text, left of the keyboard
            local w = keyboard.left() - 2 * MARGIN
            self:drawDescription(MARGIN, BOX_Y, w, SCREEN_H - BOX_Y - MARGIN)
            gfx.popContext()
            return
        end

        self:drawDescription(MARGIN, BOX_Y, SCREEN_W - 2 * MARGIN, BOX_H)

        -- the rows
        local y = ROWS_Y
        local pillH = ROW_H - 2
        for i, row in ipairs(self:rows()) do
            if i == self.selected then
                gfx.setColor(gfx.kColorBlack)
                gfx.fillRoundRect(MARGIN, y, SCREEN_W - 2 * MARGIN, pillH, 4)
                gfx.setImageDrawMode(gfx.kDrawModeFillWhite)
            else
                gfx.setImageDrawMode(gfx.kDrawModeCopy)
            end
            gfx.setFont(self.boldFont)
            gfx.drawText(row.label, MARGIN + 8, y + (pillH - self.boldFont:getHeight()) // 2)
            if row.detail then
                gfx.setFont(self.smallFont)
                gfx.drawTextAligned(row.detail, SCREEN_W - MARGIN - 8, y + (pillH - self.smallFont:getHeight()) // 2 + 1,
                    kTextAlignment.right)
            end
            y += ROW_H
        end
        gfx.setImageDrawMode(gfx.kDrawModeCopy)

        -- what's sent, or how the last send went
        gfx.setFont(self.smallFont)
        local noteY = ROWS_Y + 2 * ROW_H + 2
        gfx.drawTextInRect(plainText(self.message or NOTE), MARGIN, noteY, SCREEN_W - 2 * MARGIN,
            SCREEN_H - FOOTER_H - noteY, nil, "...")

        -- footer
        gfx.setColor(gfx.kColorBlack)
        gfx.fillRect(0, SCREEN_H - FOOTER_H, SCREEN_W, FOOTER_H)
        gfx.setImageDrawMode(gfx.kDrawModeFillWhite)
        gfx.drawTextAligned("Ⓐ Choose   Ⓑ Back", SCREEN_W / 2, SCREEN_H - FOOTER_H + 3, kTextAlignment.center)
    gfx.popContext()
end

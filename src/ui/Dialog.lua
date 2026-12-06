import "CoreLibs/object"
import "CoreLibs/sprites"
import "CoreLibs/graphics"

import 'helper/Utils'


local gfx<const> = playdate.graphics

local DEBUG <const> = false
local DIALOG_Z <const> = 1000
local DIALOG_STATE <const> = {
    SHOWING = "0",
    NOT_SHOWING = "1"
}

---@class Dialog
---@field state string
---@field title string
---@field description string
---@field buttonText string
---@field width integer
---@field height integer
---@field titleFont _Font
---@field buttonFont _Font
---@field descriptionFont _Font
---@field titleAlignment integer
---@field buttonAlignment integer
---@field descriptionAlignment integer
---@field titleX number
---@field titleY number
---@field descriptionX number
---@field descriptionY number
---@field buttonX number
---@field buttonY number
---@field dialogBoxInputHandler table

class('Dialog').extends(gfx.sprite)

---@param x integer
---@param y integer
---@param width integer?
---@param height integer?
---@param title string?
---@param description string?
---@param buttonText string?
function Dialog:init(x, y, width, height, title, description, buttonText)
    Dialog.super.init(self)

    self.x = x
    self.y = y

    self.state = DIALOG_STATE.NOT_SHOWING
    self.title = title or ""
    self.description = description or ""
    self.buttonText = buttonText or ""
    self.width = width or 260
    self.height = height or 170
    self.titleFont = gfx.font.new("fonts/Roobert-24-Medium")
    self.buttonFont =  gfx.font.new("fonts/Roobert-11-Bold")
    self.descriptionFont = gfx.font.new("fonts/Roobert-20-Medium")
    self.titleAlignment = kTextAlignment.center
    self.buttonAlignment = kTextAlignment.left
    self.descriptionAlignment = kTextAlignment.center
    self.titleX = self.width/2
    self.titleY = 10
    self.descriptionX = self.width/2
    self.descriptionY = 60
    self.buttonX = 70
    self.buttonY = 110


    self.dialogBoxInputHandler = {AButtonDown = function () end, BButtonDown = function () end}

    self:setSize(self.width, self.height)
    self:moveTo(x, y)
    self:setZIndex(DIALOG_Z)
end

---@param aButtonCallback fun()?
---@param bButtonCallback fun()?
function Dialog:setButtonCallbacks(aButtonCallback, bButtonCallback)
    self.dialogBoxInputHandler = {
        AButtonDown = function ()
            if aButtonCallback then
                aButtonCallback()
            end
        end,

		BButtonDown = function ()
            if bButtonCallback then
                bButtonCallback()
            end
		end,
	}
end

-- Widen the box (up to most of the screen) so the title, description and
-- buttons fit, keeping the title and description centred and the buttons'
-- block centred too.
function Dialog:fitText()
    local margin = 16
    local buttonsW = 0
    for line in (self.buttonText .. "\n"):gmatch("(.-)\n") do
        buttonsW = math.max(buttonsW, self.buttonFont:getTextWidth(line))
    end
    local needed = math.max(self.titleFont:getTextWidth(self.title), self.descriptionFont:getTextWidth(self.description),
        buttonsW) + 2 * margin
    local width = math.min(392, math.max(self.width, needed))
    if width ~= self.width then
        self.width = width
        self:setSize(self.width, self.height)
    end
    self.titleX = self.width / 2
    self.descriptionX = self.width / 2
    if self.buttonAlignment == kTextAlignment.left then
        self.buttonX = (self.width - buttonsW) // 2
    end
    self:markDirty()
end

---@param isUserWhite boolean
---@param status GameStatus
function Dialog:setTitleAndDescription(isUserWhite, status)
    if status == GAME_STATUS.COMPUTER_WON then
        self.title = "Checkmate!"
        self.description = iif(isUserWhite,  "Black won", "White won")
    elseif status == GAME_STATUS.USER_WON then
        self.title = "Checkmate!"
        self.description = iif(isUserWhite, "White won", "Black won")
    elseif status == GAME_STATUS.WHITE_WON then
        self.title = "Checkmate!"
        self.description = "White won"
    elseif status == GAME_STATUS.BLACK_WON then
        self.title = "Checkmate!"
        self.description = "Black won"
    elseif status == GAME_STATUS.DRAW_BY_REPETITION then
        self.title = "Draw!"
        self.description = "Threefold repetition"
    elseif status == GAME_STATUS.DRAW then
        self.title = "Draw!"
        self.description = ""
    elseif status == GAME_STATUS.INSUFFICIENT_MATERIAL then
        self.title = "Draw!"
        self.description = "Insufficient material"
    elseif status == GAME_STATUS.STALEMATE then
        self.title = "Stalemate!"
        self.description = ""
    elseif status == GAME_STATUS.OPPONENT_WON then
        self.title = "Checkmate!"
        self.description = iif(isUserWhite, "Black won", "White won")
    elseif status == GAME_STATUS.ABORTED then
        self.title = "Aborted"
        self.description = "Game called off"
    elseif status == GAME_STATUS.OPPONENT_RESIGNED then
        self.title = "You won!"
        self.description = "Opponent resigned"
    elseif status == GAME_STATUS.YOU_RESIGNED then
        self.title = "You resigned"
        self.description = iif(isUserWhite, "Black won", "White won")
    elseif status == GAME_STATUS.OPPONENT_TIMED_OUT then
        self.title = "You won!"
        self.description = "Opponent didn't move"
    elseif status == GAME_STATUS.YOU_TIMED_OUT then
        self.title = "Out of time"
        self.description = "You didn't move in time"
    elseif status == GAME_STATUS.USER_OUT_OF_TIME then
        self.title = "Out of time"
        self.description = iif(isUserWhite, "Black won", "White won")
    elseif status == GAME_STATUS.COMPUTER_OUT_OF_TIME then
        self.title = "You won!"
        self.description = "Computer out of time"
    elseif status == GAME_STATUS.WHITE_OUT_OF_TIME then
        self.title = "Out of time"
        self.description = "Black won"
    elseif status == GAME_STATUS.BLACK_OUT_OF_TIME then
        self.title = "Out of time"
        self.description = "White won"
    elseif status == GAME_STATUS.DRAW_OUT_OF_TIME then
        self.title = "Draw!"
        self.description = "No mate possible"
    elseif status == GAME_STATUS.DRAW_AGREED then
        self.title = "Draw!"
        self.description = "By agreement"
    elseif status == GAME_STATUS.RESIGN then
        self.title = iif(isUserWhite,"Black Resigned!", "White Resigned!")
        self.description = iif(isUserWhite, "White won", "Black won")
    end
    self:fitText()
end

---@param titleAlignment integer?
---@param descriptionAlignment integer?
---@param buttonAlignment integer?
function Dialog:setAlignments(titleAlignment, descriptionAlignment, buttonAlignment)
    self.titleAlignment = titleAlignment or self.titleAlignment
    self.descriptionAlignment = descriptionAlignment or self.descriptionAlignment
    self.buttonAlignment = buttonAlignment or self.buttonAlignment
end

---@param titleFont _Font?
---@param descriptionFont _Font?
---@param buttonFont _Font?
function Dialog:setFonts(titleFont, descriptionFont, buttonFont)
    self.titleFont = titleFont or self.titleFont
    self.descriptionFont = descriptionFont or self.descriptionFont
    self.buttonFont = buttonFont or self.buttonFont
end

---@param titleX number?
---@param titleY number?
---@param descriptionX number?
---@param descriptionY number?
---@param buttonX number?
---@param buttonY number?
function Dialog:setOffsets(titleX, titleY, descriptionX, descriptionY, buttonX, buttonY)
    self.titleX = titleX or self.titleX
    self.titleY = titleY or self.titleY
    self.descriptionX = descriptionX or self.descriptionX
    self.descriptionY = descriptionY or self.descriptionY
    self.buttonX = buttonX or self.buttonX
    self.buttonY = buttonY or self.buttonY
end

function Dialog:draw()

    gfx.pushContext()

        -- draw the box
        gfx.setColor(gfx.kColorBlack)
        gfx.fillRect(0, 0, self.width, self.height)

        -- border
        gfx.setLineWidth(4)
        gfx.setColor(gfx.kColorWhite)
        gfx.drawRect(0, 0, self.width, self.height)

        -- buttons
        gfx.setImageDrawMode(gfx.kDrawModeFillWhite)
        gfx.setFont(self.buttonFont)
        gfx.drawTextAligned(self.buttonText, self.buttonX, self.buttonY, self.buttonAlignment)

        -- title
        gfx.setFont(self.titleFont)
        gfx.drawTextAligned(self.title, self.titleX, self.titleY, self.titleAlignment)

        -- description
        gfx.setFont(self.descriptionFont)
        gfx.drawTextAligned(self.description,  self.descriptionX, self.descriptionY, self.descriptionAlignment)

    gfx.popContext()
end


function Dialog:show()
    if self:isShowing() then
        self:dismiss()
    end
    self.state = DIALOG_STATE.SHOWING
    self:add()

    -- mask lower handlers so the d-pad and crank don't drive the board
    -- underneath the dialog
    playdate.inputHandlers.push(self.dialogBoxInputHandler, true)
    printDebug("Dialog: show() title="..self.title.." description="..self.description.." buttonText="..self.buttonText, DEBUG)
end

---@return boolean
function Dialog:isShowing()
    return self.state == DIALOG_STATE.SHOWING
end

function Dialog:dismiss()
    if self:isShowing() == false then
        return
    end

    self.state = DIALOG_STATE.NOT_SHOWING
    self:remove()

    playdate.inputHandlers.pop()
    printDebug("Dialog Box: dismissing", DEBUG)
end

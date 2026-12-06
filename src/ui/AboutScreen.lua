import "CoreLibs/object"
import "CoreLibs/sprites"
import "CoreLibs/graphics"

import 'game/Levels'

-- AboutScreen: how strong the computer is, drawn over the whole screen.
-- The text (from game/Levels.lua and the rating match, see README.md) is
-- drawn once into a tall image; up/down or the crank scroll it, B closes.

local gfx <const> = playdate.graphics

local ABOUT_Z <const> = 950
local SCREEN_W <const> = 400
local SCREEN_H <const> = 240
local HEADER_H <const> = 30
local FOOTER_H <const> = 20
local MARGIN <const> = 14
local TEXT_W <const> = SCREEN_W - 2 * MARGIN
local SCROLL_STEP <const> = 4      -- px per frame while up/down is held
local PAGE_GAP <const> = 8         -- space after a block

-- ("text", "heading", "table") blocks; tables are rows of 3 cells
---@alias AboutBlock { kind: "heading"|"text"|"table", text: string?, rows: string[][]? }

---@return AboutBlock[]
local function aboutBlocks()
    local strength = { { "Level", "Plays like", "Rating" } }
    local search = { { "Level", "How it thinks", "" } }
    for _, level in ipairs(Levels.LIST) do
        strength[#strength + 1] = { Levels.name(level), level.title,
            ("%d +/- %d"):format(level.rating, level.margin) }
        search[#search + 1] = { Levels.name(level), level.search, "" }
    end
    return {
        { kind = "table", rows = strength },
        { kind = "text", text = "Measured from 2,260 games against Stockfish set to fixed strengths "
            .. "(1320 to 2700), with each level searching exactly as it does on the "
            .. "Playdate. The +/- is the 95% range." },
        { kind = "heading", text = "What the numbers mean" },
        { kind = "text", text = "Stockfish's strengths are set on the CCRL Blitz scale, a rating list "
            .. "for engines, so these aren't Lichess or FIDE ratings. Engines at low "
            .. "settings make different mistakes than people do: treat them as a rough "
            .. "guide. Level 1 plays like someone who has just learned the moves; "
            .. "levels 5 and 6 beat most club players." },
        { kind = "heading", text = "How each level thinks" },
        { kind = "text", text = "The computer is Ethereal 12.75, a strong free chess engine, rebuilt to "
            .. "fit in the Playdate. It plays the opening from a book, then each level "
            .. "limits how far it searches:" },
        { kind = "table", rows = search },
        { kind = "text", text = "Levels 4 to 6 count positions rather than seconds, so they play the "
            .. "same however busy the Playdate is. The strongest can take 10 seconds "
            .. "or more a move. In timed games the computer thinks for less when "
            .. "its clock runs low, and plays a little weaker." },
        { kind = "heading", text = "Learning mode" },
        { kind = "text", text = "Turn it on in new game > Learning mode. While the computer thinks, "
            .. "dashed frames on the board show the move it's leaning towards; after "
            .. "it moves, a note under the move list says how far it looked and what "
            .. "it thinks of the position (in pawns: +1.0 is about a pawn ahead)." },
        { kind = "heading", text = "Online and Lichess" },
        { kind = "text", text = "Online games (and games against Lichess players) have no hints, "
            .. "learning mode or opening book: the computer only helps against itself." },
        { kind = "heading", text = "Credits" },
        { kind = "text", text = "Ethereal by Andrew Grant. Rules and opening book from numbfish "
            .. "(Dimitrios Danopoulos), built on Sunfish (Thomas Ahle). Pieces and "
            .. "sounds from Lichess. Free software under the GPL-3." },
    }
end

---@class AboutScreen : _Sprite
---@field showing boolean
---@field onClose fun()?
---@field content _Image? the text, drawn once
---@field scroll number px scrolled off the top
---@field titleFont _Font
---@field font _Font
---@field boldFont _Font
---@field smallFont _Font
---@field inputHandler table

class('AboutScreen').extends(gfx.sprite)

function AboutScreen:init()
    AboutScreen.super.init(self)
    self.showing = false
    self.onClose = nil
    self.content = nil
    self.scroll = 0
    self.titleFont = gfx.font.new("fonts/Roobert-20-Medium")
    self.font = gfx.font.new("fonts/Roobert-11-Medium")
    self.boldFont = gfx.font.new("fonts/Roobert-11-Bold")
    self.smallFont = gfx.font.new("fonts/Roobert-10-Bold")
    self:setCenter(0, 0)
    self:moveTo(0, 0)
    self:setSize(SCREEN_W, SCREEN_H)
    self:setZIndex(ABOUT_Z)
    self.inputHandler = {
        BButtonDown = function() self:hide() end,
        AButtonDown = function() self:hide() end,
        cranked = function(change) self:scrollBy(change) end,
        -- up/down scroll while held, in update()
        upButtonDown = function() end,
        downButtonDown = function() end,
        leftButtonDown = function() end,
        rightButtonDown = function() end,
    }
end

-- the text as an image TEXT_W wide
---@return _Image
function AboutScreen:render()
    local blocks = aboutBlocks()
    local function textHeight(text, font)
        local _, h = gfx.getTextSizeForMaxWidth(text, TEXT_W, nil, font)
        return h
    end
    local rowH = self.font:getHeight() + 4
    local height = 0
    for _, b in ipairs(blocks) do
        if b.kind == "table" then
            height += #b.rows * rowH
        else
            height += textHeight(b.text, b.kind == "heading" and self.boldFont or self.font)
        end
        height += PAGE_GAP
    end

    local image = gfx.image.new(TEXT_W, height, gfx.kColorWhite)
    gfx.pushContext(image)
        local y = 0
        for _, b in ipairs(blocks) do
            if b.kind == "table" then
                for i, row in ipairs(b.rows) do
                    local font = i == 1 and self.boldFont or self.font
                    gfx.setFont(font)
                    gfx.drawText(row[1], 0, y)
                    gfx.drawText(row[2], 70, y)
                    if row[3] ~= "" then
                        gfx.drawTextAligned(row[3], TEXT_W, y, kTextAlignment.right)
                    end
                    if i == 1 then
                        gfx.setColor(gfx.kColorBlack)
                        gfx.drawLine(0, y + rowH - 2, TEXT_W, y + rowH - 2)
                    end
                    y += rowH
                end
            else
                local font = b.kind == "heading" and self.boldFont or self.font
                local h = textHeight(b.text, font)
                gfx.drawTextInRect(b.text, 0, y, TEXT_W, h + 2, nil, nil, nil, font)
                y += h
            end
            y += PAGE_GAP
        end
    gfx.popContext()
    return image
end

---@param onClose fun()? called when it closes
function AboutScreen:show(onClose)
    if self.showing then return end
    self.showing = true
    self.onClose = onClose
    self.scroll = 0
    self.content = self.content or self:render()
    self:add()
    self:markDirty()
    -- mask the board's input while it's up
    playdate.inputHandlers.push(self.inputHandler, true)
end

---@return boolean
function AboutScreen:isShowing()
    return self.showing
end

function AboutScreen:hide()
    if not self.showing then return end
    self.showing = false
    self:remove()
    playdate.inputHandlers.pop()
    if self.onClose then self.onClose() end
end

---@return number
function AboutScreen:maxScroll()
    local content = self.content
    if content == nil then return 0 end
    local _, h = content:getSize()
    return math.max(0, h - (SCREEN_H - HEADER_H - FOOTER_H) + 4)
end

---@param delta number px (positive scrolls down)
function AboutScreen:scrollBy(delta)
    local scroll = math.max(0, math.min(self:maxScroll(), self.scroll + delta))
    if scroll ~= self.scroll then
        self.scroll = scroll
        self:markDirty()
    end
end

function AboutScreen:update()
    if playdate.buttonIsPressed(playdate.kButtonDown) then
        self:scrollBy(SCROLL_STEP)
    elseif playdate.buttonIsPressed(playdate.kButtonUp) then
        self:scrollBy(-SCROLL_STEP)
    end
end

function AboutScreen:draw()
    gfx.pushContext()
        gfx.setColor(gfx.kColorWhite)
        gfx.fillRect(0, 0, SCREEN_W, SCREEN_H)

        if self.content then
            gfx.setClipRect(0, HEADER_H, SCREEN_W, SCREEN_H - HEADER_H - FOOTER_H)
            self.content:draw(MARGIN, HEADER_H + 4 - math.floor(self.scroll))
            gfx.clearClipRect()
        end

        -- header: black bar with the title
        gfx.setColor(gfx.kColorBlack)
        gfx.fillRect(0, 0, SCREEN_W, HEADER_H)
        gfx.setImageDrawMode(gfx.kDrawModeFillWhite)
        gfx.setFont(self.boldFont)
        gfx.drawTextAligned("How strong is the computer?", SCREEN_W / 2, 5, kTextAlignment.center)

        -- footer
        gfx.fillRect(0, SCREEN_H - FOOTER_H, SCREEN_W, FOOTER_H)
        gfx.setFont(self.smallFont)
        local hint = self.scroll < self:maxScroll() and "Up/Down or crank to scroll    Ⓑ Back" or "Ⓑ Back"
        gfx.drawTextAligned(hint, SCREEN_W / 2, SCREEN_H - FOOTER_H + 3, kTextAlignment.center)
        gfx.setImageDrawMode(gfx.kDrawModeCopy)

        -- scroll bar
        local max = self:maxScroll()
        if max > 0 then
            local trackH = SCREEN_H - HEADER_H - FOOTER_H - 8
            local barH = math.max(16, trackH * trackH // (trackH + max))
            local barY = HEADER_H + 4 + (trackH - barH) * self.scroll // max
            gfx.setColor(gfx.kColorBlack)
            gfx.fillRoundRect(SCREEN_W - 5, barY, 3, barH, 1)
        end
    gfx.popContext()
end

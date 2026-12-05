import "CoreLibs/object"
import "CoreLibs/sprites"
import "CoreLibs/graphics"
import "CoreLibs/ui"
import "CoreLibs/nineslice"

import 'helper/Utils'

local gfx<const> = playdate.graphics
local DEBUG <const> = false
local MOVE_GRID_Z<const> = -150

---The move list beside the board.
---@class MoveGrid
---@field x integer
---@field y integer
---@field height integer
---@field width integer
---@field emptyMove string
---@field moveFont _Font
---@field moveList string[][] rows shown, newest first: {{white, black}, ...}
---@field moveListOffset integer how many rows the list is scrolled down
---@field highlightRow integer? visible row of the highlighted move
---@field highlightCol integer? 1 = white, 2 = black
---@field gridview _GridView
---@field gridviewSprite _Sprite
---@field rows string[][] the moves last shown, oldest first
---@field viewIndex integer
---@field thinking boolean the computer is thinking: its next move's cell shows dots
---@field thinkingProgress number 0..1, the line under that cell
---@field thinkingPhase integer which dot is lit (1-3)
---@field drawnProgressPx integer? the line's length when last drawn
---@field pendingRow integer? visible row of the thinking cell
---@field pendingCol integer?

class('MoveGrid').extends()

---@param x integer
---@param y integer
function MoveGrid:init(x, y)
    MoveGrid.super.init(self)
    self.x = x
    self.y = y
    self.height = 100
    self.width = 145
    self.emptyMove = "   ..."
    self.moveFont = gfx.font.new("fonts/Roobert-10-Bold")
    -- rows shown newest first: {{white, black}, ...}
    self.moveList = {
        {self.emptyMove,self.emptyMove},
    }
    -- how many rows the list is scrolled down
    self.moveListOffset = 0
    -- visible row/column of the highlighted move, or nil for none
    self.highlightRow = nil
    self.highlightCol = nil
    self.rows = {}
    self.viewIndex = 0
    self.thinking = false
    self.thinkingProgress = 0
    self.thinkingPhase = 1
    self.drawnProgressPx = nil
    self.pendingRow = nil
    self.pendingCol = nil

    self:loadGridView()

    local selfself = self
    function self.gridview:drawCell(section, row, column, selected, x, y, width, height)

        if column == 1 then
            selfself:drawVerticalDivider(x, y, width, height, row)
        end

        if row + selfself.moveListOffset > #selfself.moveList or row + selfself.moveListOffset < 1 then
            return
        end

        if row == selfself.pendingRow and column == selfself.pendingCol then
            selfself:drawThinkingCell(x, y, width, height)
            return
        end
        local highlighted = row == selfself.highlightRow and column == selfself.highlightCol
        selfself:drawMoveAndHighlight(highlighted, row, column, x, y, width, height)
    end

    self:draw()
end

function MoveGrid:loadGridView()
    self.gridview = playdate.ui.gridview.new(64, 18)
	self.gridview.backgroundImage = gfx.nineSlice.new("images/gridBackground", 7, 7, 18, 18)
    self.gridview:setNumberOfRows(4)
    self.gridview:setNumberOfColumns(2)
    self.gridview:setCellPadding(2, 2, 2, 2)
    -- self.gridview:setContentInset(4, 4, 4, 0)
    self.gridview:setContentInset(4, 2, 2, 2)
    self.gridview:setHorizontalDividerHeight(1)
    self.gridview:addHorizontalDividerAbove(1,2)
    self.gridview:addHorizontalDividerAbove(1,3)
    self.gridview:addHorizontalDividerAbove(1,4)
    self.gridview.changeRowOnColumnWrap = true

    -- sprite that holds image
	self.gridviewSprite = gfx.sprite.new()
	self.gridviewSprite:setCenter(0, 0)
    self.gridviewSprite:setZIndex(MOVE_GRID_Z)
	self.gridviewSprite:moveTo(self.x,self.y)
	self.gridviewSprite:add()
end

function MoveGrid:draw()
	local listviewImage = gfx.image.new(self.width, self.height)
	gfx.pushContext(listviewImage)
        self.gridview:drawInRect(0, 0, self.width, self.height)
		self.gridviewSprite:setImage(listviewImage)
	gfx.popContext()
end

---@param selected boolean
---@param row integer
---@param column integer
---@param x integer
---@param y integer
---@param width integer
---@param height integer
function MoveGrid:drawMoveAndHighlight(selected, row, column, x, y, width, height)
    gfx.pushContext()
        -- draw highlighted rectangle
        if selected then
            gfx.fillRoundRect(x, y+2, width, height+1, 4)
            gfx.setImageDrawMode(gfx.kDrawModeFillWhite)
        else
            gfx.setImageDrawMode(gfx.kDrawModeCopy)
        end

        -- draw move text
        local moveText = iif(
            column <= #self.moveList[row+self.moveListOffset],
            self.moveList[row+self.moveListOffset][column],
            self.emptyMove
        )
        gfx.drawTextInRect(moveText, x+2, y+5, width, height, nil, "...", nil, self.moveFont)
    gfx.popContext()
end

-- the cell the computer's move will go in, while it thinks: three dots,
-- one lit in turn, and a line along the bottom for how far along it is
---@param x integer
---@param y integer
---@param width integer
---@param height integer
function MoveGrid:drawThinkingCell(x, y, width, height)
    gfx.pushContext()
        gfx.setColor(gfx.kColorBlack)
        for i = 1, 3 do
            local cx, cy = x + 8 + (i - 1) * 9, y + 11
            if i == self.thinkingPhase then
                gfx.fillCircleAtPoint(cx, cy, 3)
            else
                gfx.setLineWidth(1)
                gfx.drawCircleAtPoint(cx, cy, 2)
            end
        end
        local px = self:progressPx(width)
        if px > 0 then
            gfx.fillRect(x + 2, y + height + 1, px, 2)
        end
    gfx.popContext()
end

---@param width integer the cell's
---@return integer
function MoveGrid:progressPx(width)
    return math.floor((width - 4) * math.max(0, math.min(1, self.thinkingProgress)))
end

-- Show (or stop showing) the computer thinking in the cell its move will
-- go in. Call every frame while it thinks; redraws only when what's shown
-- changes.
---@param thinking boolean
---@param progress number? 0..1
function MoveGrid:setThinking(thinking, progress)
    if not thinking then
        if self.thinking then
            self.thinking = false
            self.thinkingProgress = 0
            self:show(self.rows, self.viewIndex)
        end
        return
    end
    local phase = playdate.getCurrentTimeMilliseconds() // 300 % 3 + 1
    self.thinkingProgress = progress or 0
    local px = self:progressPx(64)
    if not self.thinking then
        self.thinking = true
        self.thinkingPhase = phase
        self.drawnProgressPx = px
        self:show(self.rows, self.viewIndex)
    elseif phase ~= self.thinkingPhase or px ~= self.drawnProgressPx then
        self.thinkingPhase = phase
        self.drawnProgressPx = px
        self:draw()
    end
end

---@param x integer
---@param y integer
---@param width integer
---@param height integer
---@param row integer
function MoveGrid:drawVerticalDivider(x, y, width, height, row)
    gfx.pushContext()
        gfx.setLineWidth(2)
        if row == 1 then
            gfx.drawLine(x+width+2, y+3, x+width+2, y+height+4)
        elseif row == 2 or row == 3 then
            gfx.drawLine(x+width+2, y, x+width+2, y+height+7)
        else
            gfx.drawLine(x+width+2, y, x+width+2, y+height+2)
        end
    gfx.popContext()
end

-- Show the moves and highlight the one that led to the viewed position.
-- rows: {{white, black}, ...} oldest first (GameHistory:getMoveRows())
-- viewIndex: number of half-moves into the game being viewed (0 = start)
---@param rows string[][] {{white, black}, ...} oldest first
---@param viewIndex integer half-moves into the game (0 = start)
function MoveGrid:show(rows, viewIndex)
    self.rows = rows
    self.viewIndex = viewIndex
    -- while the computer thinks, its move's cell: a new row for a white
    -- move, else black's half of the newest row
    local newRow = self.thinking and (#rows == 0 or #rows[#rows] >= 2)
    if #rows == 0 and not newRow then
        self.moveList = { {self.emptyMove, self.emptyMove} }
    else
        self.moveList = {}
        if newRow then
            table.insert(self.moveList, { "" })
        end
        for i = #rows, 1, -1 do
            table.insert(self.moveList, rows[i])
        end
    end
    local shift = newRow and 1 or 0

    if viewIndex == 0 then
        self.moveListOffset = 0
        self.highlightRow = nil
        self.highlightCol = nil
    else
        -- newest move is row 1; white's half-moves are odd
        local listRow = #rows - (viewIndex + 1) // 2 + 1 + shift
        local visibleRows = self.gridview:getNumberOfRowsInSection(1)
        -- scroll just enough to keep the highlighted row visible
        if listRow - self.moveListOffset < 1 then
            self.moveListOffset = listRow - 1
        elseif listRow - self.moveListOffset > visibleRows then
            self.moveListOffset = listRow - visibleRows
        end
        self.moveListOffset = math.max(0, math.min(self.moveListOffset, math.max(0, #self.moveList - visibleRows)))
        self.highlightRow = listRow - self.moveListOffset
        self.highlightCol = (viewIndex % 2 == 1) and 1 or 2
    end

    self.pendingRow, self.pendingCol = nil, nil
    if self.thinking then
        -- the pending cell is in list row 1; shown if the list isn't scrolled
        local visible = 1 - self.moveListOffset
        if visible >= 1 then
            self.pendingRow = visible
            self.pendingCol = newRow and 1 or 2
        end
    end

    printDebug("MoveGrid: show() drawing", DEBUG)
    self:draw()
end

function MoveGrid:clear()
    self.moveListOffset = 0
    self:show({}, 0)
end

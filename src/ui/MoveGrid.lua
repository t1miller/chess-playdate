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

    self:loadGridView()

    local selfself = self
    function self.gridview:drawCell(section, row, column, selected, x, y, width, height)

        if column == 1 then
            selfself:drawVerticalDivider(x, y, width, height, row)
        end

        if row + selfself.moveListOffset > #selfself.moveList or row + selfself.moveListOffset < 1 then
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
    if #rows == 0 then
        self.moveList = { {self.emptyMove, self.emptyMove} }
    else
        self.moveList = {}
        for i = #rows, 1, -1 do
            table.insert(self.moveList, rows[i])
        end
    end

    if viewIndex == 0 then
        self.moveListOffset = 0
        self.highlightRow = nil
        self.highlightCol = nil
    else
        -- newest move is row 1; white's half-moves are odd
        local listRow = #rows - (viewIndex + 1) // 2 + 1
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

    printDebug("MoveGrid: show() drawing", DEBUG)
    self:draw()
end

function MoveGrid:clear()
    self.moveListOffset = 0
    self:show({}, 0)
end

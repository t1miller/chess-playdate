import "CoreLibs/object"
import "CoreLibs/sprites"
import "CoreLibs/graphics"
import "CoreLibs/ui"

import 'engine/sunfish' -- for help highlighting squares piece can move to

import 'helper/Utils'
import 'helper/ImageCache'
import 'game/Board'
import 'ui/Shape'
import 'ui/Piece'

local gfx <const> = playdate.graphics
local img <const> = gfx.image
local DEBUG <const> = false
local WOOD_BACKGROUND_Z <const> = -1000
local BORDERS_Z <const> = -990
local BOARD_SQUARES_Z <const> = -980
local CLICKED_SQUARE_Z <const> = -970
local PIECE_IMAGE_Z <const> = -960
local SELECT_SQUARE_Z <const> = -965
local SAVE_ORIENTATION_ABSOLUTE <const> = "absolute"

-- Screen coordinates: row 1..8 top to bottom, column 1..8 left to right.
-- Boards and moves from ChessGame are absolute (white at the bottom); when
-- the user plays black the board is shown rotated 180 degrees. All
-- flipping goes through squareToScreen / screenToSquare.
class('BoardGrid').extends()

local selfself = nil
function BoardGrid:init(isUserWhite)
	BoardGrid.super.init(self)

	selfself = self
	self.isUserWhite = isUserWhite
	self.clicked = {
		{ -1, -1, "", "" },
		{ -1, -1, "", "" }
	}
	self.emptySquare = "."
	self.piecesSprites = {
		{{},{},{},{},{},{},{},{}},
		{{},{},{},{},{},{},{},{}},
		{{},{},{},{},{},{},{},{}},
		{{},{},{},{},{},{},{},{}},
		{{},{},{},{},{},{},{},{}},
		{{},{},{},{},{},{},{},{}},
		{{},{},{},{},{},{},{},{}},
		{{},{},{},{},{},{},{},{}},
	}
	self.rankAndFileSprites = {}
	self.buttonTimer = nil
	self.isReverseDirection = false
	self.boardList = {}
	self.boardListIdx = 0
	self.moveList  = {}
	self.availableMoves = {}
	self.availableMovesSprites = {}
	self.animationDoneCallback = nil
	self.selectedSquareSprite = Shape(-50, -50, SELECT_SQUARE_Z, 25, 25, SHAPE_TYPE.RECT_FILLED, nil, .5, img.kDitherTypeBayer8x8)
	self.clickedSquareSprite =  Shape(0, 0, CLICKED_SQUARE_Z, 27, 27, SHAPE_TYPE.RECT_FILLED)
	self.rankAndFileFont =  gfx.font.new("fonts/Roobert-10-Bold")
	self.borderOffset = 2
	self.boardWidth = 228
	self.borderXThickness = 12

	-- initialize gridview
	self.gridview = playdate.ui.gridview.new(27, 27)
	self.gridview:setNumberOfColumns(8)
	self.gridview:setNumberOfRows(8)
	self.gridview:setContentInset(6, 6, 6, 6)
	self.gridview.drawCell = self.drawCell
	self.gridview.changeRowOnColumnWrap = false

	self:drawWoodBackground()
	self:drawBoardBorders()
	self:drawBoardSquares()
	self:drawFiles()
	self:drawRanks()

	self:setupInputHandler()
end

-- screen row, column for an absolute square
function BoardGrid:squareToScreen(file, rank)
	if self.isUserWhite then
		return 9 - rank, file
	else
		return rank, 9 - file
	end
end

-- absolute file, rank for a screen row, column
function BoardGrid:screenToSquare(row, col)
	if self.isUserWhite then
		return col, 9 - row
	else
		return 9 - col, row
	end
end

-- move = {fromFile, fromRank, toFile, toRank}; stored in screen
-- coordinates {fromRow, fromCol, toRow, toCol} for the move animation
function BoardGrid:addMove(move, callback)
	printDebug("BoardGrid: move added to the list",DEBUG)
	local fromRow, fromCol = self:squareToScreen(move.fromFile, move.fromRank)
	local toRow, toCol = self:squareToScreen(move.toFile, move.toRank)
	table.insert(self.moveList, {fromRow, fromCol, toRow, toCol})
	self.animationDoneCallback = callback
end

function BoardGrid:addBoard(newBoard)
	table.insert(self.boardList, newBoard)
	self.boardListIdx += 1
	self:drawBoardGrid()
end

function BoardGrid:removeBoard()
	if self.boardListIdx <= 1 then
		return
	end
	self.isReverseDirection = true
	self.boardListIdx -= 1
	table.remove(self.boardList)
	-- the movelist needs the old move to do the animation
	-- after done drawing the move can be removed
	self:drawBoardGrid()
	table.remove(self.moveList)
end

function BoardGrid:setBoardToActivePos()
	if self.boardListIdx == #self.boardList then
		return
	end

	self.boardListIdx = #self.boardList
	self:drawBoardGrid()
end

function BoardGrid:getVisibleBoard()
	if self.boardListIdx == 0 then
		return nil
	end
	return self.boardList[self.boardListIdx]
end

function BoardGrid:previousPosition()
	printDebug("BaordGrid: previous positon idx="..self.boardListIdx, DEBUG)
	if self.boardListIdx > 1 then
		self.boardListIdx -= 1
		self.isReverseDirection = true
		self:drawBoardGrid()
	end
end

function BoardGrid:nextPosition()
	printDebug("BaordGrid: next positon idx="..self.boardListIdx, DEBUG)
	if self.boardListIdx < #self.boardList then
		self.boardListIdx += 1
		self.isReverseDirection = false
		self:drawBoardGrid()
	end
end

function BoardGrid:isLightSquare(row, col)
	return (row + col) % 2 == 0
end

-- piece at a screen row, column of the visible board
function BoardGrid:getPieceAt(row, col)
	local file, rank = self:screenToSquare(row, col)
	return Board.pieceAt(self.boardList[self.boardListIdx], file, rank)
end

-- returns the previously and currently clicked square names, e.g. "e2", "e4"
function BoardGrid:clickCell()
	printDebug("BoardGrid: clickCell()", DEBUG)
	local _, r, c = self.gridview:getSelection()
	local piece = self:getPieceAt(r, c)
	local position = Board.squareName(self:screenToSquare(r, c))

	self.clicked[1] = self.clicked[2]
	self.clicked[2] =  { r, c, position, piece }
	if self.clicked[1][3] ~= self.clicked[2][3] then
		printDebug("BoardGrid: clickCell() drawing", DEBUG)
		self:drawBoardGrid()
	end
	self:drawAvailableMoves(r, c)
	return self.clicked[1][3], self.clicked[2][3]
end

function BoardGrid:startButtonTimer(button, callbackToRepeat)
	if self.buttonTimer then
		self.buttonTimer:remove()
		self.buttonTimer = nil
	end
	self.buttonTimer = playdate.timer.keyRepeatTimer(function ()
		-- the button-up event can be swallowed (e.g. a dialog opens while
		-- the button is held), so check the physical button state as well
		if not playdate.buttonIsPressed(button) then
			self:stopButtonTimer()
			return
		end
		callbackToRepeat()
	end)
end

function BoardGrid:stopButtonTimer()
	if self.buttonTimer then
		self.buttonTimer:remove()
		self.buttonTimer = nil
	end
end

function BoardGrid:setupInputHandler()
	self.boardGridInputHandler = {

		leftButtonDown = function ()
			self:startButtonTimer(playdate.kButtonLeft, function ()
				self.gridview:selectPreviousColumn(true)
				self:drawBoardGrid()
			end)
		end,

		leftButtonUp = function ()
			self:stopButtonTimer()
		end,

		rightButtonDown = function ()
			self:startButtonTimer(playdate.kButtonRight, function ()
				self.gridview:selectNextColumn(true)
				self:drawBoardGrid()
			end)
		end,

		rightButtonUp = function ()
			self:stopButtonTimer()
		end,

		downButtonDown = function ()
			self:startButtonTimer(playdate.kButtonDown, function ()
				self.gridview:selectNextRow(true)
				self:drawBoardGrid()
			end)
		end,

		downButtonUp = function ()
			self:stopButtonTimer()
		end,

		upButtonDown = function ()
			self:startButtonTimer(playdate.kButtonUp, function ()
				self.gridview:selectPreviousRow(true)
				self:drawBoardGrid()
			end)
		end,

		upButtonUp = function ()
			self:stopButtonTimer()
		end,
	}
	playdate.inputHandlers.push(self.boardGridInputHandler)
end

function BoardGrid:drawCell(section, row, column, selected, x, y, width, height)

	-- add background to selected cell
	if selected then
		selfself:drawHighlightedCell(row, column, x, y)
	end

	-- add background to clicked cell
	if selfself.clicked[#selfself.clicked][1] == row and selfself.clicked[#selfself.clicked][2] == column then
		selfself:drawClickedCell(row, column, x, y)
	end

	-- draw piece image
	if selfself.boardListIdx ~= 0 then
		-- if boardListIdx == 0, theres no board to draw yet
		-- this happens when the game is loading and the user
		-- starts clicking buttons
		selfself:drawPieceSprite(row, column)
		return
	end
end

function BoardGrid:changeColor(isUserWhite)
	self.isUserWhite = isUserWhite
	self:clearRankAndFiles()
	self:drawRanks()
	self:drawFiles()
end

function BoardGrid:clearRankAndFiles()
	for i=1, #self.rankAndFileSprites do
		self.rankAndFileSprites[i]:remove()
	end
	self.rankAndFileSprites = {}
end

-- clear saved boards and tiles clicked
function BoardGrid:clear()
	self.boardList = {}
	self.boardListIdx = 0
	self.moveList = {}
	self.clicked = {
		{ -1, -1, "", "" },
		{ -1, -1, "", "" }
	}
	self:clearAvailableMoves()
end

function BoardGrid:drawBoardGrid()
	self.gridview:drawInRect(self.borderOffset+self.borderXThickness, 0, self.boardWidth, self.boardWidth)
end

function BoardGrid:drawClickedCell(row, column, x, y)
	if self:isLightSquare(row, column) then
		self.clickedSquareSprite:setColor(gfx.kColorBlack)
		self.clickedSquareSprite:setDither(.2, img.kDitherTypeBayer8x8)
	else
		self.clickedSquareSprite:setColor(gfx.kColorWhite)
		self.clickedSquareSprite:setDither(.6, img.kDitherTypeBayer8x8)
	end
	self.clickedSquareSprite:moveTo(x,y)
end

function BoardGrid:drawHighlightedCell(row, column, x, y)
	if self:isLightSquare(row, column) then
		self.selectedSquareSprite:setColor(gfx.kColorBlack)
	else
		self.selectedSquareSprite:setColor(gfx.kColorWhite)
	end
	self.selectedSquareSprite:moveTo(x+1, y+1)
end

function BoardGrid:clearAvailableMoves()
	for i=1, #self.availableMovesSprites do
		self.availableMovesSprites[i]:remove()
	end
	self.availableMovesSprites = {}
end

-- highlight where the piece at a screen row, column can move
function BoardGrid:drawAvailableMoves(row, col)
	-- sunfish works on the board as shown on screen, with the user's
	-- pieces moving up, and returns screen rows and columns
	local board = self.boardList[self.boardListIdx]
	local screenBoard = iif(self.isUserWhite, board, Board.rotate(board))
	local screenSquare = Board.squareName(col, 9 - row)
	self.availableMoves = getMoveOptions(self.isUserWhite, screenSquare, screenBoard)

	self:clearAvailableMoves()

	for key, _ in pairs(self.availableMoves) do
		local rowCol = splitString(key,",")
		local r = tonumber(rowCol[1])
		local c = tonumber(rowCol[2])
		local x, y = self:calculateXYfromRowCol(r, c)

		local circleSprite
		if self:getPieceAt(r, c) == '.' then
			if self:isLightSquare(r, c) then
				circleSprite = Shape(x+12, y+12, BOARD_SQUARES_Z, 7, 7, SHAPE_TYPE.CIRCLE_FILLED, gfx.kColorBlack, .5, img.kDitherTypeBayer8x8)
			else
				circleSprite = Shape(x+12, y+12, BOARD_SQUARES_Z, 7, 7, SHAPE_TYPE.CIRCLE_FILLED, gfx.kColorWhite, .5, img.kDitherTypeBayer8x8)
			end
		else
			if self:isLightSquare(r, c) then
				circleSprite = Shape(x+3, y+3, BOARD_SQUARES_Z, 25, 25, SHAPE_TYPE.CIRCLE_NOT_FILLED, gfx.kColorBlack)
			else
				circleSprite = Shape(x+3, y+3, BOARD_SQUARES_Z, 25, 25, SHAPE_TYPE.CIRCLE_NOT_FILLED, gfx.kColorWhite)
			end
		end

		table.insert(self.availableMovesSprites, circleSprite)
	end
end

function BoardGrid:drawText(text, x, y)
	local textSprite = gfx.sprite.spriteWithText(text, 20, 20, nil, nil, nil, nil, self.rankAndFileFont)
	textSprite:moveTo(x, y)
	textSprite:add()
	return textSprite
end

function BoardGrid:drawFiles()
	printDebug("BoardGrid: drawFiles()", DEBUG)
	for file = 1, 8 do
		local _, col = self:squareToScreen(file, 1)
		local textSprite = self:drawText(Board.FILES[file], 7 + col * 27, 230)
		table.insert(self.rankAndFileSprites, textSprite)
	end
end

function BoardGrid:drawRanks()
	printDebug("BoardGrid: drawRanks()", DEBUG)
	for rank = 1, 8 do
		local row, _ = self:squareToScreen(1, rank)
		local textSprite = self:drawText(tostring(rank), 11, row * 27 - 6)
		table.insert(self.rankAndFileSprites, textSprite)
	end
end

function BoardGrid:drawBoardBorders()
	printDebug("BoardGrid: drawBoardBorders()", DEBUG)
	local outerBoardImage = img.new(self.boardWidth+25, self.boardWidth+10)
	gfx.pushContext(outerBoardImage)
		gfx.setLineWidth(4)
		gfx.drawRect(0, 0, self.boardWidth+25, self.boardWidth+10)
	gfx.popContext()
	local outerBorder = gfx.sprite.new(outerBoardImage)
	outerBorder:setCenter(0, 0)
	outerBorder:setZIndex(BORDERS_Z)
	outerBorder:moveTo(self.borderOffset, 0)
	outerBorder:add()

	local innerBoardImage = img.new(self.boardWidth-8, self.boardWidth-8)
	gfx.pushContext(innerBoardImage)
		gfx.setLineWidth(4)
		gfx.drawRect(0, 0, self.boardWidth-8, self.boardWidth-8)
		gfx.setColor(gfx.kColorWhite)
		gfx.fillRect(2, 2, self.boardWidth-12, self.boardWidth-12)
	gfx.popContext()
	local innerBorder = gfx.sprite.new(innerBoardImage)
	innerBorder:setCenter(0, 0)
	innerBorder:setZIndex(BORDERS_Z)
	innerBorder:moveTo(18, 4)
	innerBorder:add()
end

function BoardGrid:drawWoodBackground()
	printDebug("BoardGrid: drawWoodBackground()", DEBUG)
	local backgroundImg = img.new("images/wood")
	backgroundImg = backgroundImg:fadedImage(.5, img.kDitherTypeFloydSteinberg)
	self.backgroundSprite = gfx.sprite.new(backgroundImg)
	self.backgroundSprite:setCenter(0, 0)
	self.backgroundSprite:setZIndex(WOOD_BACKGROUND_Z)
	self.backgroundSprite:moveTo(self.borderOffset, 0)
	self.backgroundSprite:add()
end

function BoardGrid:drawBoardSquares()
	printDebug("BoardGrid: drawBoardSquares()", DEBUG)
	for r = 1, 8 do
		for c = 1,8 do
			if self:isLightSquare(r, c) then
				Shape(20 + (r-1)*27, 6 + (c-1)*27, BOARD_SQUARES_Z, 27, 27, SHAPE_TYPE.RECT_FILLED, gfx.kColorWhite)
			else
				Shape(20 + (r-1)*27, 6 + (c-1)*27, BOARD_SQUARES_Z, 27, 27, SHAPE_TYPE.RECT_FILLED, gfx.kColorBlack)
			end
		end
	end
end

function BoardGrid:drawPieceSprite(r, c)
	local pieceChar = self:getPieceAt(r, c)

	-- same piece already drawn at this location
	if self.piecesSprites[r][c][2] == pieceChar then
		return
	end

	-- new piece at this location is different than the existing piece
	if self.piecesSprites[r][c][1] ~= nil then
		self.piecesSprites[r][c][1]:remove()
		self.piecesSprites[r][c][2] = self.emptySquare
	end

	-- nothing to draw
	if pieceChar == self.emptySquare then
		return
	end

	self.piecesSprites[r][c] = {Piece(0, 0, PIECE_IMAGE_Z, pieceChar), pieceChar}
	local newX, newY = self:calculateXYfromRowCol(r, c)

	-- this is a new game, draw all the pieces w/out animation
	if #self.moveList == 0 then
		self.piecesSprites[r][c][1]:moveTo(newX, newY)
		return
	end

	local oldX, oldY = self:calculatePieceOldXY()
	self.piecesSprites[r][c][1]:animate(oldX, oldY, newX, newY, self.animationDoneCallback)
	self.animationDoneCallback = nil
end

function BoardGrid:calculatePieceOldXY()
	local oldRow, oldColumn = 0,0
	if self.isReverseDirection == false and self.moveList[self.boardListIdx-1] then
		oldRow = self.moveList[self.boardListIdx-1][1]
		oldColumn = self.moveList[self.boardListIdx-1][2]
	elseif self.moveList[self.boardListIdx] then
		oldRow = self.moveList[self.boardListIdx][3]
		oldColumn = self.moveList[self.boardListIdx][4]
	end
	self.isReverseDirection = false
	return self:calculateXYfromRowCol(oldRow, oldColumn)
end

function BoardGrid:calculateXYfromRowCol(r,c)
	return 18 + (c-1)*27, 4 + (r-1)*27
end

function BoardGrid:removePieceSprite(r, c)
	if self.piecesSprites[r][c][1] ~= nil then
		self.piecesSprites[r][c][1]:remove()
	end
end

function BoardGrid:toSavedTable()
	return {
		boardList = self.boardList,
		boardListIdx = #self.boardList,
		moveList = self.moveList,
		orientation = SAVE_ORIENTATION_ABSOLUTE,
	}
end

function BoardGrid:initFromSavedTable(data)
	self.boardList = data["boardList"]
	-- older saves stored boards as shown on screen (rotated when playing black)
	if data["orientation"] ~= SAVE_ORIENTATION_ABSOLUTE and not self.isUserWhite then
		for i = 1, #self.boardList do
			self.boardList[i] = Board.rotate(self.boardList[i])
		end
	end
	self.boardListIdx = data["boardListIdx"]
	self.moveList = data["moveList"]
	self:drawBoardGrid()
end

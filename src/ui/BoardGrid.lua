import "CoreLibs/object"
import "CoreLibs/sprites"
import "CoreLibs/graphics"
import "CoreLibs/ui"


import 'helper/Utils'
import 'helper/ImageCache'
import 'game/Board'
import 'game/Cursor'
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
-- Screen coordinates: row 1..8 top to bottom, column 1..8 left to right.
-- Boards and moves from ChessGame are absolute (white at the bottom); when
-- the user plays black the board is shown rotated 180 degrees. All
-- flipping goes through squareToScreen / screenToSquare.
---One sprite per square holding a piece: {sprite, piece character}.
---@alias PieceSlot [Piece?, string?]

---Draws the board, its pieces and move hints, and handles the d-pad cursor.
---@class BoardGrid
---@field isUserWhite boolean the board is shown from the user's side
---@field board BoardString? the position being shown
---@field selectedSquare SquareName? the piece the player picked up, if any
---@field emptySquare string
---@field piecesSprites PieceSlot[][] [row][col]
---@field rankAndFileSprites _Sprite[]
---@field buttonTimer _Timer?
---@field animateFromXY [integer, integer]? where the moved piece starts, while drawing
---@field animationDoneCallback fun()?
---@field moveHintProvider (fun(square: SquareName): SquareName[])?
---@field cursorCandidateProvider (fun(): SquareName[])?
---@field availableMovesSprites Shape[]
---@field selectedSquareSprite Shape
---@field clickedSquareSprite Shape
---@field rankAndFileFont _Font
---@field borderOffset integer
---@field boardWidth integer
---@field borderXThickness integer
---@field gridview _GridView
---@field boardGridInputHandler table
---@field backgroundSprite _Sprite

class('BoardGrid').extends()

---@param isUserWhite boolean
function BoardGrid:init(isUserWhite)
	BoardGrid.super.init(self)

	self.isUserWhite = isUserWhite
	self.selectedSquare = nil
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
	-- the board string being shown (absolute, see game/Board.lua), nil until a game loads
	self.board = nil
	-- screen x, y the next changed piece animates from, while showPosition draws
	self.animateFromXY = nil
	-- function(square) -> list of squares ("e4") the piece there can move
	-- to; set by the view model (see setMoveHintProvider)
	self.moveHintProvider = nil
	-- function() -> squares the d-pad cursor may jump to (see moveCursor);
	-- set by the view model
	self.cursorCandidateProvider = nil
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
	-- the gridview calls drawCell(gridview, ...); route it to this board
	self.gridview.drawCell = function(_, section, row, column, selected, x, y, width, height)
		self:drawCell(section, row, column, selected, x, y, width, height)
	end
	self.gridview.changeRowOnColumnWrap = false

	self:drawWoodBackground()
	self:drawBoardBorders()
	self:drawBoardSquares()
	self:drawFiles()
	self:drawRanks()

	self:setupInputHandler()
end

-- screen row, column for an absolute square
---@param file integer
---@param rank integer
---@return integer row
---@return integer col
function BoardGrid:squareToScreen(file, rank)
	if self.isUserWhite then
		return 9 - rank, file
	else
		return rank, 9 - file
	end
end

-- absolute file, rank for a screen row, column
---@param row integer
---@param col integer
---@return integer file
---@return integer rank
function BoardGrid:screenToSquare(row, col)
	if self.isUserWhite then
		return col, 9 - row
	else
		return 9 - col, row
	end
end

-- Show a board. With a move, the piece that changed animates along it
-- (backwards when reverse is true, e.g. when stepping back through
-- history) and onAnimationDone is called when it lands.
-- move = {fromFile, fromRank, toFile, toRank}
---@param board BoardString
---@param move Move?
---@param reverse boolean?
---@param onAnimationDone fun()?
function BoardGrid:showPosition(board, move, reverse, onAnimationDone)
	self.board = board
	self.animateFromXY = nil
	self.animationDoneCallback = nil
	if move then
		local file, rank = move.fromFile, move.fromRank
		if reverse then
			file, rank = move.toFile, move.toRank
		end
		self.animateFromXY = { self:calculateXYfromRowCol(self:squareToScreen(file, rank)) }
		self.animationDoneCallback = onAnimationDone
	end
	self:drawBoardGrid()
	self.animateFromXY = nil
end

---@param row integer
---@param col integer
---@return boolean
function BoardGrid:isLightSquare(row, col)
	return (row + col) % 2 == 0
end

-- provider(square) returns the legal destination squares for the piece on
-- square, e.g. provider("g1") -> {"f3", "h3"}; used for the move hints
---@param provider fun(square: SquareName): SquareName[]
function BoardGrid:setMoveHintProvider(provider)
	self.moveHintProvider = provider
end

-- the board being shown (absolute board string), or nil while loading
---@return BoardString?
function BoardGrid:getBoard()
	return self.board
end

-- piece at a screen row, column of the visible board
---@param row integer
---@param col integer
---@return string
function BoardGrid:getPieceAt(row, col)
	local file, rank = self:screenToSquare(row, col)
	return Board.pieceAt(self.board, file, rank)
end

-- the square under the cursor
---@return SquareName
function BoardGrid:getCursorSquare()
	local _, row, col = self.gridview:getSelection()
	return Board.squareName(self:screenToSquare(row, col))
end

---@param square SquareName
function BoardGrid:setCursorSquare(square)
	local row, col = self:squareToScreen(Board.fileRankOf(square))
	self.gridview:setSelection(1, row, col)
	self:drawBoardGrid()
end

---@return SquareName?
function BoardGrid:getSelected()
	return self.selectedSquare
end

-- pick up the piece on a square: highlight it and show where it can go
---@param square SquareName
function BoardGrid:select(square)
	self.selectedSquare = square
	self:drawBoardGrid()
	self:drawAvailableMoves(self:squareToScreen(Board.fileRankOf(square)))
end

function BoardGrid:clearSelection()
	self.selectedSquare = nil
	self.clickedSquareSprite:moveTo(-100, -100)
	self:clearAvailableMoves()
	self:drawBoardGrid()
end

-- provider() returns the squares the cursor may jump to: the player's
-- movable pieces, or the selected piece's targets
---@param provider fun(): SquareName[]
function BoardGrid:setCursorCandidateProvider(provider)
	self.cursorCandidateProvider = provider
end

-- Move the cursor for a d-pad press ("smart jumps"): to the nearest
-- candidate square that way, or one square if there are no candidates at
-- all (e.g. while the computer is thinking).
---@param dRow integer
---@param dCol integer
function BoardGrid:moveCursor(dRow, dCol)
	local _, row, col = self.gridview:getSelection()
	local candidates = {}
	for _, square in ipairs(self.cursorCandidateProvider and self.cursorCandidateProvider() or {}) do
		local r, c = self:squareToScreen(Board.fileRankOf(square))
		candidates[#candidates + 1] = { row = r, col = c }
	end
	if #candidates == 0 then
		row = math.max(1, math.min(8, row + dRow))
		col = math.max(1, math.min(8, col + dCol))
	else
		local target = Cursor.nearestInDirection({ row = row, col = col }, dRow, dCol, candidates)
		if target == nil then return end
		row, col = target.row, target.col
	end
	self.gridview:setSelection(1, row, col)
	self:drawBoardGrid()
end

---@param button integer a playdate.kButton* constant
---@param callbackToRepeat fun()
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
				self:moveCursor(0, -1)
			end)
		end,

		leftButtonUp = function ()
			self:stopButtonTimer()
		end,

		rightButtonDown = function ()
			self:startButtonTimer(playdate.kButtonRight, function ()
				self:moveCursor(0, 1)
			end)
		end,

		rightButtonUp = function ()
			self:stopButtonTimer()
		end,

		downButtonDown = function ()
			self:startButtonTimer(playdate.kButtonDown, function ()
				self:moveCursor(1, 0)
			end)
		end,

		downButtonUp = function ()
			self:stopButtonTimer()
		end,

		upButtonDown = function ()
			self:startButtonTimer(playdate.kButtonUp, function ()
				self:moveCursor(-1, 0)
			end)
		end,

		upButtonUp = function ()
			self:stopButtonTimer()
		end,
	}
	playdate.inputHandlers.push(self.boardGridInputHandler)
end

---@param section integer
---@param row integer
---@param column integer
---@param selected boolean
---@param x integer
---@param y integer
---@param width integer
---@param height integer
function BoardGrid:drawCell(section, row, column, selected, x, y, width, height)

	-- add background to selected cell
	if selected then
		self:drawHighlightedCell(row, column, x, y)
	end

	-- add background to the selected piece's cell
	if self.selectedSquare then
		local selRow, selCol = self:squareToScreen(Board.fileRankOf(self.selectedSquare))
		if selRow == row and selCol == column then
			self:drawClickedCell(row, column, x, y)
		end
	end

	-- draw piece image; there's no board yet while the game is loading
	if self.board ~= nil then
		self:drawPieceSprite(row, column)
	end
end

---@param isUserWhite boolean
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

-- forget the selection and move hints
function BoardGrid:clear()
	self.selectedSquare = nil
	self.clickedSquareSprite:moveTo(-100, -100)
	self:clearAvailableMoves()
end

function BoardGrid:drawBoardGrid()
	self.gridview:drawInRect(self.borderOffset+self.borderXThickness, 0, self.boardWidth, self.boardWidth)
end

---@param row integer
---@param column integer
---@param x integer
---@param y integer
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

---@param row integer
---@param column integer
---@param x integer
---@param y integer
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
---@param row integer
---@param col integer
function BoardGrid:drawAvailableMoves(row, col)
	self:clearAvailableMoves()
	if self.moveHintProvider == nil then
		return
	end

	local targets = self.moveHintProvider(Board.squareName(self:screenToSquare(row, col)))
	for _, target in ipairs(targets) do
		local file = string.byte(target, 1) - string.byte("a") + 1
		local rank = string.byte(target, 2) - string.byte("0")
		local r, c = self:squareToScreen(file, rank)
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

---@param text string
---@param x integer
---@param y integer
---@return _Sprite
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
	local backgroundImg = assert(img.new("images/wood"), "missing images/wood")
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

---@param r integer
---@param c integer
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

	-- no move to animate (new game, d-pad redraw): just place the piece
	if self.animateFromXY == nil then
		self.piecesSprites[r][c][1]:moveTo(newX, newY)
		return
	end

	local oldX, oldY = self.animateFromXY[1], self.animateFromXY[2]
	self.piecesSprites[r][c][1]:animate(oldX, oldY, newX, newY, self.animationDoneCallback)
	self.animationDoneCallback = nil
end

---@param r integer
---@param c integer
---@return integer x
---@return integer y
function BoardGrid:calculateXYfromRowCol(r,c)
	return 18 + (c-1)*27, 4 + (r-1)*27
end

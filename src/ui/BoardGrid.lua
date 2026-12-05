import "CoreLibs/object"
import "CoreLibs/sprites"
import "CoreLibs/graphics"
import "CoreLibs/animator"
import "CoreLibs/easing"
import "CoreLibs/timer"

import 'helper/Utils'
import 'game/Board'
import 'game/Cursor'
import 'ui/Piece'

-- BoardGrid: the board on screen. Draws the board, its pieces, the d-pad
-- cursor, the picked-up piece and where it can go, and slides pieces when a
-- move is shown.
--
-- Everything that never changes (wood, borders, squares, rank and file
-- labels) is drawn once into a single background image. The cursor,
-- selection and move hints are sprites with images drawn once at startup,
-- so a d-pad press only moves a sprite and nothing is drawn by Lua code
-- while a piece slides.
--
-- Screen coordinates: row 1..8 top to bottom, column 1..8 left to right.
-- Boards and moves from ChessGame are absolute (white at the bottom); when
-- the user plays black the board is shown rotated 180 degrees. All
-- flipping goes through squareToScreen / screenToSquare.

local gfx <const> = playdate.graphics
local geo <const> = playdate.geometry
local img <const> = gfx.image

local BACKGROUND_Z <const> = -1000
local MOVE_HINT_Z <const> = -980
local SELECTED_Z <const> = -970
local CURSOR_Z <const> = -965
local CAPTURED_Z <const> = -961  -- a captured piece, under the piece taking it
local PIECE_Z <const> = -960

local SQUARE <const> = 27        -- pixels
local BOARD_X <const> = 20       -- top-left of the top-left square
local BOARD_Y <const> = 6
local BOARD_WIDTH <const> = 228

-- how long a piece takes to slide: a short hop is quick, a long one a
-- little slower so the eye can follow it
local SLIDE_MS_BASE <const> = 120
local SLIDE_MS_PER_SQUARE <const> = 20
local SLIDE_MS_MAX <const> = 260
local CURSOR_SLIDE_MS <const> = 70

-- the d-pad repeats after this long held, then this often
local KEY_REPEAT_DELAY_MS <const> = 300
local KEY_REPEAT_MS <const> = 100

---@param row integer
---@param col integer
---@return boolean
local function isLightSquare(row, col)
	return (row + col) % 2 == 0
end

-- top-left of a square on screen
---@param row integer
---@param col integer
---@return integer x
---@return integer y
local function squareXY(row, col)
	return BOARD_X + (col - 1) * SQUARE, BOARD_Y + (row - 1) * SQUARE
end

-- an image of the given size with something drawn on it
---@param width integer
---@param height integer
---@param draw fun()
---@return _Image
local function drawnImage(width, height, draw)
	local image = img.new(width, height)
	gfx.pushContext(image)
	draw()
	gfx.popContext()
	return image
end

-- images for the markers, one for light squares (drawn in black) and one
-- for dark squares (drawn in white)
---@param size integer
---@param draw fun(color: integer)
---@return { light: _Image, dark: _Image }
local function markerImages(size, draw)
	return {
		light = drawnImage(size, size, function() draw(gfx.kColorBlack) end),
		dark = drawnImage(size, size, function() draw(gfx.kColorWhite) end),
	}
end

local CURSOR_IMAGES <const> = markerImages(25, function(color)
	gfx.setColor(color)
	gfx.setDitherPattern(.5, img.kDitherTypeBayer8x8)
	gfx.fillRect(0, 0, 25, 25)
end)
local SELECTED_IMAGES <const> = {
	light = drawnImage(SQUARE, SQUARE, function()
		gfx.setColor(gfx.kColorBlack)
		gfx.setDitherPattern(.2, img.kDitherTypeBayer8x8)
		gfx.fillRect(0, 0, SQUARE, SQUARE)
	end),
	dark = drawnImage(SQUARE, SQUARE, function()
		gfx.setColor(gfx.kColorWhite)
		gfx.setDitherPattern(.6, img.kDitherTypeBayer8x8)
		gfx.fillRect(0, 0, SQUARE, SQUARE)
	end),
}
-- a dot on an empty square, a ring around a piece that can be taken
local DOT_IMAGES <const> = markerImages(7, function(color)
	gfx.setColor(color)
	gfx.setDitherPattern(.5, img.kDitherTypeBayer8x8)
	gfx.fillCircleInRect(0, 0, 7, 7)
end)
local RING_IMAGES <const> = markerImages(25, function(color)
	gfx.setColor(color)
	gfx.drawCircleInRect(0, 0, 25, 25)
end)

-- learning mode: the move the computer is leaning towards, a dashed frame
-- inside its from and to squares
local CONSIDERED_IMAGES <const> = markerImages(SQUARE, function(color)
	gfx.setColor(color)
	local inset, len, gap = 2, 4, 3
	local far = SQUARE - inset - 2
	for d = inset, far - 1, len + gap do
		local e = math.min(d + len, far)
		gfx.fillRect(d, inset, e - d, 2)          -- top
		gfx.fillRect(d, far, e - d, 2)            -- bottom
		gfx.fillRect(inset, d, 2, e - d)          -- left
		gfx.fillRect(far, d, 2, e - d + 2)        -- right
	end
end)

---@param images { light: _Image, dark: _Image }
---@param row integer
---@param col integer
---@return _Image
local function markerFor(images, row, col)
	return isLightSquare(row, col) and images.light or images.dark
end

---@param image _Image?
---@param z integer
---@return _Sprite
local function newSprite(image, z)
	local sprite = gfx.sprite.new(image)
	sprite:setCenter(0, 0)
	sprite:setZIndex(z)
	sprite:setUpdatesEnabled(false)
	return sprite
end

---A piece sliding to its square; when it lands the pieces it captured
---disappear and onLanded runs.
---@class Slide
---@field piece Piece
---@field leaving Piece[] captured pieces, removed when it lands
---@field onLanded fun()?

---Draws the board, its pieces and move hints, and handles the d-pad cursor.
---@class BoardGrid
---@field isUserWhite boolean the board is shown from the user's side
---@field board BoardString? the position being shown
---@field pieces (Piece?)[][] the piece sprite on each screen [row][col]
---@field slides Slide[] pieces still sliding
---@field cursorRow integer
---@field cursorCol integer
---@field selectedSquare SquareName? the piece the player picked up, if any
---@field moveHintProvider (fun(square: SquareName): SquareName[])?
---@field cursorCandidateProvider (fun(): SquareName[])?
---@field backgroundSprite _Sprite
---@field woodImage _Image
---@field labelFont _Font
---@field cursorSprite _Sprite
---@field selectedSprite _Sprite
---@field hintSprites _Sprite[]
---@field consideredSprites _Sprite[] learning mode: the computer's current idea
---@field consideredMove Uci? the move they show
---@field buttonTimer _Timer?
---@field boardGridInputHandler table

class('BoardGrid').extends()

---@param isUserWhite boolean
function BoardGrid:init(isUserWhite)
	BoardGrid.super.init(self)

	self.isUserWhite = isUserWhite
	self.board = nil
	self.pieces = {}
	for row = 1, 8 do self.pieces[row] = {} end
	self.slides = {}
	self.selectedSquare = nil
	self.moveHintProvider = nil
	self.cursorCandidateProvider = nil
	self.hintSprites = {}
	self.consideredSprites = {}
	self.consideredMove = nil
	self.buttonTimer = nil

	self.labelFont = assert(gfx.font.new("fonts/Roobert-10-Bold"), "missing fonts/Roobert-10-Bold")
	self.woodImage = assert(img.new("images/wood"), "missing images/wood")
		:fadedImage(.5, img.kDitherTypeFloydSteinberg)
	self.backgroundSprite = newSprite(nil, BACKGROUND_Z)
	self.backgroundSprite:moveTo(0, 0)
	self.backgroundSprite:add()
	self:drawBackground()

	self.selectedSprite = newSprite(SELECTED_IMAGES.light, SELECTED_Z)
	self.cursorSprite = newSprite(CURSOR_IMAGES.light, CURSOR_Z)
	-- its slide is a sprite animator, which only runs on updating sprites
	self.cursorSprite:setUpdatesEnabled(true)
	self.cursorSprite:add()
	-- start on the e-pawn in front of the player's king
	self:placeCursor(7, 5, false)

	self:setupInputHandler()
end

-- The board without pieces: wood, borders, squares and the rank and file
-- labels (which depend on which side is at the bottom). Drawn once per
-- game side, as one image.
function BoardGrid:drawBackground()
	local image = drawnImage(260, 240, function()
		self.woodImage:draw(2, 0)
		-- outer frame
		drawnImage(BOARD_WIDTH + 25, BOARD_WIDTH + 10, function()
			gfx.setLineWidth(4)
			gfx.drawRect(0, 0, BOARD_WIDTH + 25, BOARD_WIDTH + 10)
		end):draw(2, 0)
		-- inner frame with a white margin around the squares
		drawnImage(BOARD_WIDTH - 8, BOARD_WIDTH - 8, function()
			gfx.setLineWidth(4)
			gfx.drawRect(0, 0, BOARD_WIDTH - 8, BOARD_WIDTH - 8)
			gfx.setColor(gfx.kColorWhite)
			gfx.fillRect(2, 2, BOARD_WIDTH - 12, BOARD_WIDTH - 12)
		end):draw(18, 4)
		-- squares
		for row = 1, 8 do
			for col = 1, 8 do
				local x, y = squareXY(row, col)
				gfx.setColor(isLightSquare(row, col) and gfx.kColorWhite or gfx.kColorBlack)
				gfx.fillRect(x, y, SQUARE, SQUARE)
			end
		end
		-- labels, centred where the old text sprites were
		local function label(text, cx, cy)
			local textImage = gfx.imageWithText(text, 20, 20, nil, nil, nil, nil, self.labelFont)
			if textImage == nil then return end
			local w, h = textImage:getSize()
			-- (rounded like a centred sprite: half pixels go up and left)
			textImage:draw(math.floor(cx - w / 2), math.floor(cy - h / 2))
		end
		for file = 1, 8 do
			local _, col = self:squareToScreen(file, 1)
			label(Board.FILES[file], 7 + col * SQUARE, 230)
		end
		for rank = 1, 8 do
			local row = self:squareToScreen(1, rank)
			label(tostring(rank), 11, row * SQUARE - 6)
		end
	end)
	self.backgroundSprite:setImage(image)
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

---@param square SquareName
---@return integer row
---@return integer col
function BoardGrid:squareNameToScreen(square)
	return self:squareToScreen(Board.fileRankOf(square))
end

-- where a piece sprite sits on a square (piece images overlap the square
-- by a couple of pixels)
---@param row integer
---@param col integer
---@return integer x
---@return integer y
function BoardGrid:pieceXY(row, col)
	local x, y = squareXY(row, col)
	return x - 2, y - 2
end

---@param isUserWhite boolean
function BoardGrid:changeColor(isUserWhite)
	if isUserWhite == self.isUserWhite then return end
	self.isUserWhite = isUserWhite
	self:drawBackground()
end

-- provider(square) returns the legal destination squares for the piece on
-- square, e.g. provider("g1") -> {"f3", "h3"}; used for the move hints
---@param provider fun(square: SquareName): SquareName[]
function BoardGrid:setMoveHintProvider(provider)
	self.moveHintProvider = provider
end

-- provider() returns the squares the cursor may jump to: the player's
-- movable pieces, or the selected piece's targets
---@param provider fun(): SquareName[]
function BoardGrid:setCursorCandidateProvider(provider)
	self.cursorCandidateProvider = provider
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

-- the piece sprite on a screen square, if any (tests check these match
-- the board)
---@param row integer
---@param col integer
---@return Piece?
function BoardGrid:pieceSpriteAt(row, col)
	return self.pieces[row][col]
end

-- ---------------------------------------------------------------------------
-- Pieces

-- Show a board. With a move, the piece that moved slides along it
-- (backwards when reverse is true, e.g. stepping back through history),
-- the rook too when castling; a captured piece stays until the piece
-- taking it lands. onAnimationDone runs when it lands (at once if
-- nothing slides, or if the slide is cut short by the next showPosition).
---@param board BoardString
---@param move Move?
---@param reverse boolean?
---@param onAnimationDone fun()?
function BoardGrid:showPosition(board, move, reverse, onAnimationDone)
	self:finishSlides()
	self.board = board

	-- where each sliding piece comes from: [row * 10 + col of where it
	-- lands] = {row, col it starts from}
	local starts = {}
	local mainKey = nil
	if move then
		local function addSlide(fromFile, fromRank, toFile, toRank)
			if reverse then
				fromFile, fromRank, toFile, toRank = toFile, toRank, fromFile, fromRank
			end
			local fromRow, fromCol = self:squareToScreen(fromFile, fromRank)
			local toRow, toCol = self:squareToScreen(toFile, toRank)
			starts[toRow * 10 + toCol] = { fromRow, fromCol }
			return toRow * 10 + toCol
		end
		mainKey = addSlide(move.fromFile, move.fromRank, move.toFile, move.toRank)
		-- castling: the king moves two files; its rook jumps over it
		local kingFile = reverse and move.fromFile or move.toFile
		local kingRank = reverse and move.fromRank or move.toRank
		local moved = Board.pieceAt(board, kingFile, kingRank)
		if (moved == "K" or moved == "k") and math.abs(move.toFile - move.fromFile) == 2 then
			local kingSide = move.toFile > move.fromFile
			addSlide(kingSide and 8 or 1, move.fromRank, kingSide and 6 or 4, move.fromRank)
		end
	end

	-- the squares pieces slide away from lose them at once; other pieces
	-- that disappear (captured) wait for the slide to land
	local sources = {}
	for _, start in pairs(starts) do sources[start[1] * 10 + start[2]] = true end
	local leaving = {}

	local mainSlide = nil
	for row = 1, 8 do
		for col = 1, 8 do
			local want = self:getPieceAt(row, col)
			local current = self.pieces[row][col]
			local currentChar = current and current.pieceChar or Board.EMPTY
			if currentChar ~= want then
				local key = row * 10 + col
				if current then
					if mainKey and not sources[key] then
						current:setZIndex(CAPTURED_Z)
						leaving[#leaving + 1] = current
					else
						current:remove()
					end
					self.pieces[row][col] = nil
				end
				if want ~= Board.EMPTY then
					local piece = Piece(want, PIECE_Z)
					self.pieces[row][col] = piece
					local toX, toY = self:pieceXY(row, col)
					local start = starts[key]
					if start then
						local fromX, fromY = self:pieceXY(start[1], start[2])
						local squares = math.max(math.abs(start[1] - row), math.abs(start[2] - col))
						local ms = math.min(SLIDE_MS_MAX, SLIDE_MS_BASE + SLIDE_MS_PER_SQUARE * squares)
						local slide = { piece = piece, leaving = {} } ---@type Slide
						if key == mainKey then mainSlide = slide end
						self.slides[#self.slides + 1] = slide
						piece:slide(fromX, fromY, toX, toY, ms, function() self:landed(slide) end)
					else
						piece:moveTo(toX, toY)
					end
				end
			end
		end
	end

	if mainSlide then
		mainSlide.leaving = leaving
		mainSlide.onLanded = onAnimationDone
	else
		for _, piece in ipairs(leaving) do piece:remove() end
		if onAnimationDone then onAnimationDone() end
	end
end

-- a slide finished: captured pieces go, and whoever was waiting is told
---@param slide Slide
function BoardGrid:landed(slide)
	for i, s in ipairs(self.slides) do
		if s == slide then
			table.remove(self.slides, i)
			break
		end
	end
	for _, piece in ipairs(slide.leaving) do piece:remove() end
	slide.leaving = {}
	local onLanded = slide.onLanded
	slide.onLanded = nil
	if onLanded then onLanded() end
end

-- jump every sliding piece to where it's going (a new position is about
-- to be shown)
function BoardGrid:finishSlides()
	while #self.slides > 0 do
		-- land() calls landed(), which takes the slide off the list
		self.slides[1].piece:land()
	end
end

-- true while a piece is sliding
---@return boolean
function BoardGrid:isAnimating()
	return #self.slides > 0
end

-- ---------------------------------------------------------------------------
-- Cursor, selection and move hints

-- put the cursor on a screen square, sliding it there if `slide`
---@param row integer
---@param col integer
---@param slide boolean
function BoardGrid:placeCursor(row, col, slide)
	local fromX, fromY = self.cursorSprite.x, self.cursorSprite.y
	self.cursorRow, self.cursorCol = row, col
	self.cursorSprite:setImage(markerFor(CURSOR_IMAGES, row, col))
	local x, y = self:cursorXY(row, col)
	self.cursorSprite:removeAnimator()
	if slide and (fromX ~= x or fromY ~= y) then
		self.cursorSprite:setAnimator(gfx.animator.new(CURSOR_SLIDE_MS,
			geo.point.new(fromX, fromY), geo.point.new(x, y), playdate.easingFunctions.outQuad))
	else
		self.cursorSprite:moveTo(x, y)
	end
end

-- where the cursor sprite is drawn right now (it slides to its square)
---@return number x
---@return number y
function BoardGrid:cursorSpritePosition()
	return self.cursorSprite.x, self.cursorSprite.y
end

-- where the cursor sprite rests on a screen square
---@param row integer
---@param col integer
---@return integer x
---@return integer y
function BoardGrid:cursorXY(row, col)
	local x, y = squareXY(row, col)
	return x + 1, y + 1
end

-- the square under the cursor
---@return SquareName
function BoardGrid:getCursorSquare()
	return Board.squareName(self:screenToSquare(self.cursorRow, self.cursorCol))
end

---@param square SquareName
function BoardGrid:setCursorSquare(square)
	local row, col = self:squareNameToScreen(square)
	self:placeCursor(row, col, true)
end

---@return SquareName?
function BoardGrid:getSelected()
	return self.selectedSquare
end

-- pick up the piece on a square: highlight it and show where it can go
---@param square SquareName
function BoardGrid:select(square)
	self.selectedSquare = square
	local row, col = self:squareNameToScreen(square)
	self.selectedSprite:setImage(markerFor(SELECTED_IMAGES, row, col))
	self.selectedSprite:moveTo(squareXY(row, col))
	self.selectedSprite:add()
	self:showMoveHints(square)
end

-- put the piece down: no highlight, no move hints
function BoardGrid:clearSelection()
	self.selectedSquare = nil
	self.selectedSprite:remove()
	self:clearMoveHints()
end

-- forget the selection and move hints (same as clearSelection)
function BoardGrid:clear()
	self:clearSelection()
end

function BoardGrid:clearMoveHints()
	for _, sprite in ipairs(self.hintSprites) do
		sprite:remove()
	end
	self.hintSprites = {}
end

-- Learning mode: frame the from and to squares of the move the computer is
-- leaning towards while it thinks (nil clears them).
---@param uci Uci?
function BoardGrid:showConsideredMove(uci)
	if uci == self.consideredMove then return end
	self.consideredMove = uci
	for _, sprite in ipairs(self.consideredSprites) do
		sprite:remove()
	end
	self.consideredSprites = {}
	if uci == nil then return end
	for _, square in ipairs({ uci:sub(1, 2), uci:sub(3, 4) }) do
		local row, col = self:squareNameToScreen(square)
		local x, y = squareXY(row, col)
		local sprite = newSprite(markerFor(CONSIDERED_IMAGES, row, col), MOVE_HINT_Z)
		sprite:moveTo(x, y)
		sprite:add()
		self.consideredSprites[#self.consideredSprites + 1] = sprite
	end
end

-- mark where the piece on a square can move: a dot on an empty square, a
-- ring around a piece it can take
---@param square SquareName
function BoardGrid:showMoveHints(square)
	self:clearMoveHints()
	if self.moveHintProvider == nil then
		return
	end
	for _, target in ipairs(self.moveHintProvider(square)) do
		local row, col = self:squareNameToScreen(target)
		local x, y = squareXY(row, col)
		local sprite
		if self:getPieceAt(row, col) == Board.EMPTY then
			sprite = newSprite(markerFor(DOT_IMAGES, row, col), MOVE_HINT_Z)
			sprite:moveTo(x + 10, y + 10)
		else
			sprite = newSprite(markerFor(RING_IMAGES, row, col), MOVE_HINT_Z)
			sprite:moveTo(x + 1, y + 1)
		end
		sprite:add()
		self.hintSprites[#self.hintSprites + 1] = sprite
	end
end

-- Move the cursor for a d-pad press ("smart jumps"): to the nearest
-- candidate square that way, or one square if there are no candidates at
-- all (e.g. while the computer is thinking).
---@param dRow integer
---@param dCol integer
function BoardGrid:moveCursor(dRow, dCol)
	local row, col = self.cursorRow, self.cursorCol
	local candidates = {}
	for _, square in ipairs(self.cursorCandidateProvider and self.cursorCandidateProvider() or {}) do
		local r, c = self:squareNameToScreen(square)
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
	self:placeCursor(row, col, true)
end

-- ---------------------------------------------------------------------------
-- D-pad

-- Move once now, then again while the button is held. The first move
-- happens even for a tap shorter than a frame (pressed and released before
-- the game looked): only the repeats check that it's still held.
---@param button integer a playdate.kButton* constant
---@param step fun()
function BoardGrid:startButtonTimer(button, step)
	self:stopButtonTimer()
	step()
	local first = true
	self.buttonTimer = playdate.timer.keyRepeatTimerWithDelay(KEY_REPEAT_DELAY_MS, KEY_REPEAT_MS, function()
		-- the timer fires once straight away: that was the move above
		if first then
			first = false
			return
		end
		-- the button-up event can be swallowed (e.g. a dialog opens while
		-- the button is held), so check the physical button state too
		if not playdate.buttonIsPressed(button) then
			self:stopButtonTimer()
			return
		end
		step()
	end)
end

function BoardGrid:stopButtonTimer()
	if self.buttonTimer then
		self.buttonTimer:remove()
		self.buttonTimer = nil
	end
end

function BoardGrid:setupInputHandler()
	local function direction(button, dRow, dCol)
		return function()
			self:startButtonTimer(button, function() self:moveCursor(dRow, dCol) end)
		end
	end
	local function release()
		self:stopButtonTimer()
	end
	self.boardGridInputHandler = {
		leftButtonDown = direction(playdate.kButtonLeft, 0, -1),
		leftButtonUp = release,
		rightButtonDown = direction(playdate.kButtonRight, 0, 1),
		rightButtonUp = release,
		upButtonDown = direction(playdate.kButtonUp, -1, 0),
		upButtonUp = release,
		downButtonDown = direction(playdate.kButtonDown, 1, 0),
		downButtonUp = release,
	}
	playdate.inputHandlers.push(self.boardGridInputHandler)
end

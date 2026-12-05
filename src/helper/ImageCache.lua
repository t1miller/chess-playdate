import "CoreLibs/graphics"

-- ImageCache: the piece images, loaded once and shared by every sprite
-- that shows them (board and captured pieces).

local gfx <const> = playdate.graphics

local PIECE_IMAGE_PATHS <const> = {
	p = "images/pawn1",
	P = "images/pawn",
	b = "images/bishop1",
	B = "images/bishop",
	n = "images/knight1",
	N = "images/knight",
	r = "images/rook1",
	R = "images/rook",
	k = "images/king1",
	K = "images/king",
	q = "images/queen1",
	Q = "images/queen",
}

---@type table<string, _Image>
local images = {}

ImageCache = {}

-- the image for a piece character ("K", "p", ...), or nil for anything else
---@param piece string
---@return _Image?
function ImageCache.pieceImage(piece)
	local image = images[piece]
	if image == nil then
		local path = PIECE_IMAGE_PATHS[piece]
		if path == nil then
			return nil
		end
		image = assert(gfx.image.new(path), "missing " .. path)
		images[piece] = image
	end
	return image
end

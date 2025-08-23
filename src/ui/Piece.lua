import "CoreLibs/object"
import "CoreLibs/sprites"
import "CoreLibs/graphics"
import 'CoreLibs/animator'

import 'helper/ImageCache'

local geo = playdate.geometry
local gfx<const> = playdate.graphics
local Animator <const> = gfx.animator

local DEBUG <const> = false

class('Piece').extends(gfx.sprite)

function Piece:init(x, y, z, pieceChar)
    self:setUpdatesEnabled(false)
    Piece.super.init(self)

    self.x = x or 0
    self.y = y or 0
    self.z = z or 0
    self.pieceChar = pieceChar
    self.imageCache = ImageCache()
    self.drawCount = 0
    
    local pieceImage = self.imageCache:getPieceImage(self.pieceChar)
    if pieceImage then
        self:setImage(pieceImage)
        self:setCenter(0,0)
        self:setZIndex(self.z)
        self:add()
    end
end

function Piece:update()

    printDebug("Piece:update()", DEBUG)
    if self.animator then
        if self.animator:ended() then
            self.drawCount += 1
        end
    end

    if self.drawCount > 0 then
        if self.animationDoneCallback then
            self.animationDoneCallback()
            self.animationDoneCallback = nil
            printDebug("Piece: called animation done callback: ", DEBUG)
        end
        self:setUpdatesEnabled(false)
    end

end

function Piece:animate(fromX, fromY, toX, toY, animationDoneCallback)
    local line = geo.lineSegment.new(fromX, fromY, toX, toY)
    self.animator = Animator.new(200, line, playdate.easingFunctions.linear, 0)
    self.animationDoneCallback = animationDoneCallback
    self:setAnimator(self.animator)
    self.drawCount = 0
    -- animation ended() is called too early in the
    -- earlier versions (pre 1.12.0) of the SDK - the animation is actually
    -- done 2 frames after SDK says done
    if playdate.systemInfo.pdxversion < 11200 then
        self.drawCount -= 2
    end
    self:setUpdatesEnabled(true)
    printDebug("Piece: animating piece: "..self.pieceChar.." fronX:"..fromX.." fromY:"..fromY.." toX:"..toX.." toY:"..toY, DEBUG)
end

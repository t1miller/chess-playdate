import "CoreLibs/object"
import "CoreLibs/sprites"
import "CoreLibs/graphics"
import "CoreLibs/animator"
import "CoreLibs/easing"

import 'helper/ImageCache'

local gfx <const> = playdate.graphics
local geo <const> = playdate.geometry

---A chess piece sprite that can slide from one square to another. Its
---update() only runs while it slides.
---@class Piece : _Sprite
---@field pieceChar string e.g. "K", "p"
---@field animator _Animator?
---@field toX number
---@field toY number
---@field onLanded fun()?

class('Piece').extends(gfx.sprite)

---@param pieceChar string
---@param z integer
function Piece:init(pieceChar, z)
    Piece.super.init(self)
    self.pieceChar = pieceChar
    self:setImage(assert(ImageCache.pieceImage(pieceChar), "no image for piece " .. pieceChar))
    self:setCenter(0, 0)
    self:setZIndex(z)
    self:setUpdatesEnabled(false)
    self:add()
end

-- slide from one place to another over `ms`; onLanded runs when it gets
-- there (or when land() cuts the slide short)
---@param fromX number
---@param fromY number
---@param toX number
---@param toY number
---@param ms integer
---@param onLanded fun()?
function Piece:slide(fromX, fromY, toX, toY, ms, onLanded)
    self.toX, self.toY = toX, toY
    self.onLanded = onLanded
    self:moveTo(fromX, fromY)
    self.animator = gfx.animator.new(ms, geo.point.new(fromX, fromY), geo.point.new(toX, toY),
        playdate.easingFunctions.outCubic)
    self:setUpdatesEnabled(true)
end

function Piece:update()
    local animator = self.animator
    if animator == nil then
        return
    end
    if animator:ended() then
        self:land()
    else
        local p = animator:currentValue()
        self:moveTo(p.x, p.y)
    end
end

-- finish the slide now: onto the square, and tell whoever is waiting
function Piece:land()
    if self.animator == nil then
        return
    end
    self.animator = nil
    self:setUpdatesEnabled(false)
    self:moveTo(self.toX, self.toY)
    local onLanded = self.onLanded
    self.onLanded = nil
    if onLanded then onLanded() end
end

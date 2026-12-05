-- Cursor: where a d-pad press should move the board cursor ("smart jumps").
--
-- The cursor jumps to the nearest candidate square in the pressed
-- direction: the player's movable pieces before a piece is selected, that
-- piece's legal destinations after. Squares in a straight line are
-- preferred over ones off to the side.
--
-- Plain Lua (no Playdate APIs) so it can be unit tested. Positions are
-- screen cells {row, col}: row 1 at the top, col 1 at the left.

---@class Cell
---@field row integer
---@field col integer

Cursor = {}

-- How much a sideways step costs compared with a step in the pressed
-- direction: 2 means "one square straight on beats one square diagonal".
local SIDEWAYS_WEIGHT <const> = 2

---The candidate to move to when pressing direction (dRow, dCol) at `from`,
---or nil if there is none that way.
---@param from Cell
---@param dRow integer -1 up, 1 down, 0 neither
---@param dCol integer -1 left, 1 right, 0 neither
---@param candidates Cell[]
---@return Cell?
function Cursor.nearestInDirection(from, dRow, dCol, candidates)
    local best, bestScore, bestAhead = nil, math.huge, math.huge
    for _, cell in ipairs(candidates) do
        local r, c = cell.row - from.row, cell.col - from.col
        -- distance in the pressed direction, and sideways from that line
        local ahead = r * dRow + c * dCol
        local sideways = math.abs(r * dCol) + math.abs(c * dRow)
        if ahead > 0 then
            local score = ahead + SIDEWAYS_WEIGHT * sideways
            if score < bestScore or (score == bestScore and ahead < bestAhead) then
                best, bestScore, bestAhead = cell, score, ahead
            end
        end
    end
    return best
end

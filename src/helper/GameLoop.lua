-- GameLoop: the work done every frame. Shared by the game (main.lua) and the
-- test harness (tests/sim/main.lua) so the tests run the game's real loop.

import "CoreLibs/sprites"
import "CoreLibs/timer"
import "CoreLibs/frameTimer"

GameLoop = {}

-- functions run at the start of every frame (e.g. the network)
---@type fun()[]
GameLoop.updaters = {}

---@param fn fun()
function GameLoop.addUpdater(fn)
    GameLoop.updaters[#GameLoop.updaters + 1] = fn
end

function GameLoop.frame()
    for _, fn in ipairs(GameLoop.updaters) do
        fn()
    end
    -- note the dots: these are the static functions. Calling them with a
    -- colon (sprite:update()) passes the sprite class as an argument, which
    -- breaks sprites that call self:markDirty() in their update()
    playdate.graphics.sprite.update()
    playdate.frameTimer.updateTimers()
    playdate.timer.updateTimers()
end

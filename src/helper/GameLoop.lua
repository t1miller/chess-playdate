-- GameLoop: the work done every frame. Shared by the game (main.lua) and the
-- test harness (tests/sim/main.lua) so the tests run the game's real loop.

import "CoreLibs/sprites"
import "CoreLibs/timer"
import "CoreLibs/frameTimer"

GameLoop = {}

function GameLoop.frame()
    -- note the dots: these are the static functions. Calling them with a
    -- colon (sprite:update()) passes the sprite class as an argument, which
    -- breaks sprites that call self:markDirty() in their update()
    playdate.graphics.sprite.update()
    playdate.frameTimer.updateTimers()
    playdate.timer.updateTimers()
end

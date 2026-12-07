-- Entry point for the showcase build (see tools/make_showcase.sh): instead
-- of the game's own main.lua it plays a scripted tour of the game
-- (simtests/Showcase_simtest.lua), driving the real game code, and saves
-- the screen as timed frames for the README's GIF.

import "CoreLibs/crank"
import "CoreLibs/timer"
import "CoreLibs/frameTimer"
import "CoreLibs/graphics"
import "CoreLibs/sprites"

import "helper/GameLoop"
import "simtests/SimTest"
import "simtests/Showcase_simtest"

playdate.setMinimumGCTime(10)

local function frame()
    GameLoop.frame()
    SimTest.update()
    Showcase.captureFrame()
end

function playdate.update()
    local ok, err = xpcall(frame, debug.traceback)
    if not ok then
        SimTest.fail(err)
    end
end

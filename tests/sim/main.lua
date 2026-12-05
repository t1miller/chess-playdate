-- Entry point for the Simulator test build (see tests/run_sim_tests.sh).
-- Replaces src/main.lua: instead of starting the game it runs the tests in
-- simtests/*, driving the real game code frame by frame.

import "CoreLibs/crank"
import "CoreLibs/timer"
import "CoreLibs/frameTimer"
import "CoreLibs/graphics"
import "CoreLibs/sprites"

import "simtests/SimTest"
import "simtests/ChessGame_simtest"
import "simtests/App_simtest"
import "simtests/Numbfish_simtest"
import "simtests/Ethereal_simtest"

local frameTimer <const> = playdate.frameTimer
local timer <const> = playdate.timer
local sprite <const> = playdate.graphics.sprite

playdate.setMinimumGCTime(10)

local function frame()
    sprite.update()
    frameTimer.updateTimers()
    timer.updateTimers()
    SimTest.update()
end

function playdate.update()
    -- catch errors from sprites and timers too, so a crash is reported
    -- instead of leaving the Simulator on its error screen
    local ok, err = xpcall(frame, debug.traceback)
    if not ok then
        SimTest.fail(err)
    end
end

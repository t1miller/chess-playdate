-- Entry point for the Simulator test build (see tests/run_sim_tests.sh).
-- Replaces src/main.lua: instead of starting the game it runs the tests in
-- simtests/*, driving the real game code frame by frame.

import "CoreLibs/crank"
import "CoreLibs/timer"
import "CoreLibs/frameTimer"
import "CoreLibs/graphics"
import "CoreLibs/sprites"

import "helper/GameLoop"
import "simtests/SimTest"
import "simtests/ChessGame_simtest"
import "simtests/App_simtest"
import "simtests/Numbfish_simtest"
import "simtests/Ethereal_simtest"

playdate.setMinimumGCTime(10)

-- the game's own frame (helper/GameLoop.lua), then the tests' next step
local function frame()
    GameLoop.frame()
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

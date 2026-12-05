-- Entry point for the engine match (not part of the regular test run):
--
--   SIM_TEST_MAIN=tests/sim/match_main.lua SIM_TEST_TIMEOUT=3600 \
--       tests/run_sim_tests.sh
--
-- Plays numbfish against the old Jester engine; see EngineMatch.lua.

import "CoreLibs/timer"
import "CoreLibs/frameTimer"
import "CoreLibs/graphics"
import "CoreLibs/sprites"

import "simtests/SimTest"
import "simtests/EngineMatch"

-- run update() as often as possible so engines that pause for a frame
-- (Jester every 40 nodes) aren't slowed down by the frame rate
playdate.display.setRefreshRate(0)
playdate.setMinimumGCTime(10)

function playdate.update()
    local ok, err = xpcall(function()
        playdate.timer.updateTimers()
        SimTest.update()
    end, debug.traceback)
    if not ok then
        SimTest.fail(err)
    end
end

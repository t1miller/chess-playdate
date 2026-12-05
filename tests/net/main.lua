-- Entry point for the network test: online play over real HTTP in the
-- Simulator, against a local server and the bot. Not part of the normal
-- Simulator tests, since it needs the server running:
--
--   cd server && npm run local          # one terminal: the server
--   cd server && npm run bot -- --white # another: a bot starts an open game
--   SIM_TEST_MAIN=tests/net/main.lua tests/run_sim_tests.sh

import "CoreLibs/timer"
import "CoreLibs/frameTimer"
import "CoreLibs/graphics"
import "CoreLibs/sprites"

import "helper/GameLoop"
import "simtests/SimTest"
import "simtests/Net_simtest"

local function frame()
    GameLoop.frame()
    SimTest.update()
end

function playdate.update()
    local ok, err = xpcall(frame, debug.traceback)
    if not ok then
        SimTest.fail(err)
    end
end

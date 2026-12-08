import "CoreLibs/crank"
import "CoreLibs/timer"

import 'debug/DebugLog'
import 'ChessViewModel'
import 'helper/GameLoop'

-- before anything is logged: keep the last session's log for bug reports
DebugLog.start()

-- run fn; if it raises a Lua error, write it and its traceback to the log
-- (for Report a problem) and raise it again, so the system still shows it
local function guarded(fn)
    local ok, err = xpcall(fn, debug.traceback)
    if not ok then
        DebugLog.logError(err)
        error(err, 0)
    end
end

local chessViewModel
guarded(function() chessViewModel = ChessViewModel() end)

playdate.setMinimumGCTime(10)

function playdate.update()
    guarded(GameLoop.frame)
end

function playdate.gameWillTerminate()
    chessViewModel:saveGame()
    DebugLog.flush()
    DebugLog.markCleanExit()
end

function playdate.deviceWillSleep()
    chessViewModel:saveGame()
    DebugLog.flush()
    DebugLog.markCleanExit()
end
function playdate.gameWillPause()
    chessViewModel:onPause()
end

function playdate.deviceWillLock()
    chessViewModel:onPause()
end

function playdate.gameWillResume()
    chessViewModel:onResume()
end

function playdate.deviceDidUnlock()
    chessViewModel:onResume()
end

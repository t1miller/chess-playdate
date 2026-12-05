import "CoreLibs/crank"
import "CoreLibs/timer"

import 'ChessViewModel'
import 'helper/GameLoop'
import 'debug/DebugLog'

local chessViewModel = ChessViewModel()

playdate.setMinimumGCTime(10)

function playdate.update()
    GameLoop.frame()
end

function playdate.gameWillTerminate()
    chessViewModel:saveGame()
    DebugLog.flush()
end

function playdate.deviceWillSleep()
    chessViewModel:saveGame()
    DebugLog.flush()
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

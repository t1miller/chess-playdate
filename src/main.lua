import "CoreLibs/crank"
import "CoreLibs/timer"

import 'ChessViewModel'
import 'helper/GameLoop'

local chessViewModel = ChessViewModel()

playdate.setMinimumGCTime(10)

function playdate.update()
    GameLoop.frame()
end

function playdate.gameWillTerminate()
    chessViewModel:saveGame()
end

function playdate.deviceWillSleep()
    chessViewModel:saveGame()
end
-- ChessGame: the game's interface to the Jester engine.
--
-- This is the only module that drives the engine. It exposes two separate
-- pieces of state:
--   * status:   where the game stands (GAME_STATUS), e.g. in progress, won, drawn
--   * lastMove: what the most recent move did (captured, castled, check, ...),
--               or nil when the last action was not a completed move
-- plus a flag for a user move rejected because it would leave the king in check.

import "CoreLibs/object"

import 'helper/Utils'
import 'engine/LuaJester'

local DEBUG <const> = false
local floor <const> = math.floor
local getTime <const> = playdate.getElapsedTime
local Engine <const> = JesterEngine

GAME_STATUS = {
    NEW_GAME = "NEW_GAME",
    IN_PROGRESS = "IN_PROGRESS",
    USER_WON = "USER_WON",
    COMPUTER_WON = "COMPUTER_WON",
    RESIGN = "RESIGN",
    DRAW = "DRAW",
    DRAW_BY_REPETITION = "DRAW_BY_REPETITION",
    INSUFFICIENT_MATERIAL = "INSUFFICIENT_MATERIAL",
    STALEMATE = "STALEMATE",
}

local GAME_OVER_STATUSES <const> = {
    [GAME_STATUS.USER_WON] = true,
    [GAME_STATUS.COMPUTER_WON] = true,
    [GAME_STATUS.RESIGN] = true,
    [GAME_STATUS.DRAW] = true,
    [GAME_STATUS.DRAW_BY_REPETITION] = true,
    [GAME_STATUS.INSUFFICIENT_MATERIAL] = true,
    [GAME_STATUS.STALEMATE] = true,
}

-- only save non-empty prefixes of the engine's large preallocated tables
local function nonZeroNestedTableSize(t)
    if #t < 1 then return 0 end
    for i = #t, 1, -1 do
        for _, v in pairs(t[i]) do
            if v ~= 0 then
                return i
            end
        end
    end
    return #t
end

local function removeLastTwoMovesPgn()
    local movesFlattened = splitString(Js_pgn, " ")
    table.remove(movesFlattened)
    table.remove(movesFlattened)
    Js_pgn = ""
    for i = 1, #movesFlattened do
        Js_pgn = Js_pgn..movesFlattened[i].." "
    end
end

local function rotateBoard(boardStr)
    local board = splitString(boardStr,"\n")
    reverseItemsInRows(board)
    reverseRows(board)
    return board[1].."\n"..
           board[2].."\n"..
           board[3].."\n"..
           board[4].."\n"..
           board[5].."\n"..
           board[6].."\n"..
           board[7].."\n"..
           board[8].."\n"
end

class('ChessGame').extends()

function ChessGame:init()
    ChessGame.super.init(self)
    self.status = GAME_STATUS.NEW_GAME
    self.lastMove = nil
    self.illegalMoveLeavesKingInCheck = false
    printDebug("ChessGame: initialized jester engine", DEBUG)
end

function ChessGame:newGame(isUserWhite, onProgressCallback, onDoneCallback)
    printDebug("ChessGame: newGame() search depth = " .. Js_maxDepth .. " search timeout = " .. (Js_searchTimeout) .. " seconds", DEBUG)
    playdate.resetElapsedTime()
    self.status = GAME_STATUS.NEW_GAME
    self.lastMove = nil
    self.illegalMoveLeavesKingInCheck = false
    self.computerThinking = false
    if self.timer then
        self.timer:remove()
        self.timer = nil
    end
    self.isUserWhite = isUserWhite
    self.computersMove = {}
    self.usersMove = {}
    self.gameLoading = true
    local newGameCoroutine = coroutine.create(function()
        Engine.initGame()
        Engine.updateDisplay()
        self.gameLoading = false
        printDebug("ChessGame: newGame() took "..getTime().." seconds", DEBUG)
    end)

    self.timer = longRunningTask(newGameCoroutine, 2.3, 10, onProgressCallback, onDoneCallback)
end

-- returns true if the move was legal and played
function ChessGame:moveUser(from, to)
    printDebug("ChessGame: moveUser() move="..from..to, DEBUG)
    self.lastMove = nil
    self.illegalMoveLeavesKingInCheck = false
    if from == "" or to == "" then
        printDebug("ChessGame: moveUser() move empty", DEBUG)
        return false
    end

    if not Engine.enterMove(from, to, "") then
        printDebug("ChessGame: moveUser() move is invalid", DEBUG)
        self.illegalMoveLeavesKingInCheck = Js_userInCheck
        return false
    end

    local oldRow, oldCol = self:squareToRowCol(Js_origSquare)
    local newRow, newCol = self:squareToRowCol(Js_destSquare)
    self.usersMove = {oldRow, oldCol, newRow, newCol}

    self:recordMove(true)
    return true
end

function ChessGame:moveComputer(onProgressCallback, onDoneCallback)
    self.lastMove = nil
    self.illegalMoveLeavesKingInCheck = false
    local computersMoveCoroutine = coroutine.create(function()
        self.computerThinking = true
        printDebug("ChessGame: Jst_Play start", DEBUG)
        Engine.play()
        printDebug("ChessGame: Jst_Play done", DEBUG)

        local oldRow, oldCol = self:squareToRowCol(Js_origSquare)
        local newRow, newCol = self:squareToRowCol(Js_destSquare)
        self.computersMove = {oldRow, oldCol, newRow, newCol}

        printDebug("ChessGame: nodes searched= " .. Js_cCompNodes .. " time=" .. getTime().." depth="..Js_maxDepth, DEBUG)     -- to see performance
        self:recordMove(false)
        self.computerThinking = false
    end)

    self.timer = longRunningTask(computersMoveCoroutine, Js_searchTimeout, 25, onProgressCallback, onDoneCallback)
end

-- capture what the move just played did, then update the game status
function ChessGame:recordMove(byUser)
    self.lastMove = {
        byUser = byUser,
        captured = Js_captured,
        castled = Js_castled,
        promoted = Js_promoted,
        check = Js_fCheck_kc,
    }
    self:refreshStatus()
end

-- derive the game status from the engine's flags
function ChessGame:refreshStatus()
    -- the engine reports stalemate as mate without check
    if Js_fMate_kc and not Js_fCheck_kc then
        Js_fStalemate = true
    end

    local status = GAME_STATUS.IN_PROGRESS
    if Js_nGameMoves == 0 then
        status = GAME_STATUS.NEW_GAME
    end

    if Js_fMate_kc then
        status = iif(Js_fUserWin_kc, GAME_STATUS.USER_WON, GAME_STATUS.COMPUTER_WON)
    end
    if Js_bDraw ~= 0 then
        status = GAME_STATUS.DRAW
    end
    if Js_fStalemate then
        status = GAME_STATUS.STALEMATE
    end
    if Js_fAbandon then
        status = GAME_STATUS.RESIGN
    end
    if Js_bDraw == 3 then
        status = GAME_STATUS.DRAW_BY_REPETITION
    elseif Js_bDraw == 1 then
        status = GAME_STATUS.INSUFFICIENT_MATERIAL
    end

    self.status = status
    printDebug("ChessGame: status = " .. self.status, DEBUG)
end

function ChessGame:getStatus()
    return self.status
end

-- nil if the last action was not a completed move
function ChessGame:getLastMove()
    return self.lastMove
end

function ChessGame:wasIllegalMoveIntoCheck()
    return self.illegalMoveLeavesKingInCheck
end

function ChessGame:isGameOver()
    return GAME_OVER_STATUSES[self.status] == true
end

function ChessGame:undoLastTwoMoves()
    if Js_nGameMoves < 2 then
        return false
    end
    Engine.undoMove()
    Engine.undoMove()
    removeLastTwoMovesPgn()
    self.lastMove = nil
    self.illegalMoveLeavesKingInCheck = false
    self:refreshStatus()
    return true
end

function ChessGame:isGameLoading()
    return self.gameLoading
end

function ChessGame:isComputerThinking()
    return self.computerThinking
end

-- params = {searchTimeoutSeconds, maxDepth}
function ChessGame:setDifficulty(params)
    Js_searchTimeout = params[1]
    Js_maxDepth = params[2]
    Js_maxDepthSeek = (Js_maxDepth - 1)
    -- todo variables need to be reinitialized because they
    -- depend on maxDepth
    printDebug("ChessGame: difficulty set: timeout = " .. Js_searchTimeout .. " seconds, depth = " .. Js_maxDepth, DEBUG)
end

-- start with all the pieces, then remove the pieces on the board
function ChessGame:getMissingPieces(board)
    local pieceCount = {
        ["p"] = 8,
        ["P"] = 8,
        ["n"] = 2,
        ["N"] = 2,
        ["b"] = 2,
        ["B"] = 2,
        ["r"] = 2,
        ["R"] = 2,
        ["q"] = 1,
        ["Q"] = 1,
        ["k"] = 1,
        ["K"] = 1,
    }

    local boardToUse = board or self:getBoard()
    local boardPieces = boardToUse:gsub("[%c%p%s]", "")
    for i = 1, boardPieces:len() do
        local piece = boardPieces:sub(i, i)
        pieceCount[piece] -= 1
    end

    return pieceCount
end

function ChessGame:getBoard()
    local boardStr = Engine.getBoard()
    if self.isUserWhite then
        return boardStr
    else
        return rotateBoard(boardStr)
    end
end

function ChessGame:getPGNMoves()
    printDebug("ChessGame: getMoves() pgn: "..Js_pgn, DEBUG)
    local movesFlattened = splitString(Js_pgn, " ")
    local moves = {}
    local j = 1
    for i = 1, #movesFlattened, 2 do
        if i + 1 <= #movesFlattened then
            moves[j] = {movesFlattened[i],movesFlattened[i+1]}
        else
            moves[j] = {movesFlattened[i]}
        end
        j += 1
    end
    return reverseTable(moves)
end

function ChessGame:getComputersMove()
    return self.computersMove
end

function ChessGame:getUsersMove()
    return self.usersMove
end

-- 56,57,58,59,60,61,62,63
-- ...
-- 7,6,5,4,3,2,1,0
function ChessGame:squareToRowCol(square)
    local row = floor(8 - (square+1)/8 + 1)
    local col = square % 8 + 1
    if self.isUserWhite == false then
        row = 9 - row
        col = 9 - col
    end
    return row, col
end

-- debug positions, for testing in the simulator
function ChessGame:setUserHasFiveQueens()
    Engine.setFen("7k/QQQQQ3/2P3K1/8/8/8/8/8 w - - 0 40")
end

function ChessGame:setUserHasMateInOne()
    Engine.setFen("7k/4Q3/2P3K1/8/8/8/8/8 w - - 0 40")
end

function ChessGame:setComputerHasFiveQueens()
    Engine.setFen("7K/qqqqq3/2p3k1/8/8/8/8/8 w - - 0 40")
end

function ChessGame:setComputerHasMateInOne()
    Engine.setFen("7K/4q3/2p3k1/8/8/8/8/8 w - - 0 40")
end

function ChessGame:setUserPromotePawn()
    Engine.setFen("7b/P7/K7/8/8/8/7k/8 w - - 0 40")
end

function ChessGame:setComputerPromotePawn()
    Engine.setFen("7K/8/k7/8/8/8/p7/8 w - - 0 40")
end

function ChessGame:setCapturedPieceScoreChanges()
    Engine.setFen("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w - - 0 40")
end

function ChessGame:toSavedTable()
    -- only save non empty values
    local Js_movesListSize = nonZeroNestedTableSize(Js_movesList)
    local Js_movesListCopy = {}
    for i=1, Js_movesListSize, 1 do
        Js_movesListCopy[i] = Js_movesList[i]
    end

    -- only save non empty values
    local Js_TreeSize = nonZeroNestedTableSize(Js_Tree)
    local Js_TreeCopy = {}
    for i=1, Js_TreeSize, 1 do
        Js_TreeCopy[i] = Js_Tree[i]
    end

    return {
        -- start of ResetData() variables
        ["Js_movesListCopy"] = Js_movesListCopy, --compress this w/ Js_movesListCopy
        ["Js_TreeCopy"] = Js_TreeCopy, --compress this w/ Js_TreeCopy
        -- ["Js_movesList"] = Js_movesList,
        -- ["Js_Tree"] = Js_Tree,
        ["Js_treePoint"] = Js_treePoint,
        ["Js_variants"] = Js_variants,
        ["Js_flagCheck"] = Js_flagCheck,
        ["Js_flagEat"] = Js_flagEat,
        ["Js_menacePawn"] = Js_menacePawn,
        ["Js_scorePP"] = Js_scorePP,
        ["Js_scoreTP"] = Js_scoreTP,
        ["Js_eliminate0"] = Js_eliminate0,
        ["Js_eliminate1"] = Js_eliminate1,
        ["Js_eliminate3"] = Js_eliminate3,
        ["Js_pieceMap"] = Js_pieceMap,
        ["Js_pawnMap"] = Js_pawnMap,
        ["Js_nMvtOnBoard"] = Js_nMvtOnBoard,
        ["Js_scoreOnBoard"] = Js_scoreOnBoard,
        ["Js_pieceIndex"] = Js_pieceIndex,

        -- ["Js_arrowData"] = Js_arrowData, -- not going to save, let ResetData initialize
        -- ["Js_crossData"] = Js_crossData, -- not going to save, let ResetData initialize
        
        ["Js_agress"] = Js_agress,
        ["Js_wPawnMvt"] = Js_wPawnMvt,
        ["Js_bPawnMvt"] = Js_bPawnMvt,
        ["Js_knightMvt"] = Js_knightMvt,
        ["Js_bishopMvt"] = Js_bishopMvt,
        ["Js_kingMvt"] = Js_kingMvt,
        ["Js_killArea"] = Js_killArea,

        ["Js_storage"] = Js_storage, -- not going to save, let ResetData initialize
        -- ["Js_nextCross"] = Js_nextCross, -- not going to save, let ResetData initialize
        -- ["Js_nextArrow"] = Js_nextArrow, -- not going to save, let ResetData initialize

        -- done w/ ResetData() variables
        -- start of InitGame
        ["Js_flip"] = Js_flip,
        ["Js_fInGame"] = Js_fInGame,
        ["Js_fGameOver"] = Js_fGameOver,
        ["Js_fCheck_kc"] = Js_fCheck_kc,
        ["Js_fMate_kc"] = Js_fMate_kc,
        ["Js_fSoonMate_kc"] = Js_fSoonMate_kc,
        ["Js_bDraw"] = Js_bDraw,
        ["Js_fStalemate"] = Js_fStalemate,
        ["Js_fAbandon"] = Js_fAbandon,
        ["Js_fUserWin_kc"] = Js_fUserWin_kc,
        -- start of InitArrow()
        -- done w/ InitArrow()
        -- start of InitMoves()
        -- ["Js_virtualBoard"] = Js_virtualBoard, not neccessary
        -- ["Js_direction"] = Js_direction, not neccessary
        -- ["Js_maxJobs"] = Js_maxJobs, not neccessary
        -- ["Js_pawn"] = Js_pawn, not neccessary
        -- ["Js_bkPawn"] = Js_bkPawn, not neccessary
        -- ["Js_reguBoard"] = Js_reguBoard, not neccessary
        -- done w/ InitMoves()
        ["Js_working"] = Js_working,
        ["Js_working2"] = Js_working2,
        ["Js_flag"] = Js_flag,
        ["Js_cNodes"] = Js_cNodes,
        ["Js_indenSqr"] = Js_indenSqr,
        ["Js_scoreDither"] = Js_scoreDither,
        ["Js__alpha"] = Js__alpha,
        ["Js__beta"] = Js__beta,
        ["Js_dxAlphaBeta"] = Js_dxAlphaBeta,
        ["Js_maxDepthSeek"] = Js_maxDepthSeek,
        ["Js_nMovesMade"] = Js_nMovesMade,
        ["Js_specialScore"] = Js_specialScore,
        ["Js_nGameMoves"] = Js_nGameMoves,
        ["Js_fiftyMoves"] = Js_fiftyMoves,
        ["Js_hint"] = Js_hint,
        ["Js_fDevl"] = Js_fDevl,
        ["Js_roquer"] = Js_roquer,
        ["Js_board"] = Js_board,
        ["Js_color"] = Js_color,
        ["Js_computer"] = Js_computer,
        ["Js_player"] = Js_player,
        ["Js_enemy"] = Js_enemy,
        -- start of InitStatus()
        -- ["Js_black"] = Js_black, not neccessary
        -- ["Js_white"] = Js_white, not neccessary
        ["Js_pmatrl"] = Js_pmatrl,
        ["Js_matrl"] = Js_matrl,
        ["Js_piecesCount"] = Js_piecesCount,
        -- ["Js_hollow"] = Js_hollow, not neccessary
        -- end of InitStatus()
        ["Js_pgn"] = Js_pgn,
        -- end of InitGame()
        -- start of ChessGame
        ["computersMove"] = self.computersMove,
        ["usersMove"] = self.usersMove,
        -- ["computerThinking"] = self.computerThinking
        -- end of ChessGame
    }
end

function ChessGame:initFromSavedTable(data)
            -- start of ResetData() variables
        local Js_movesListCopy = data["Js_movesListCopy"] --compress this w/ Js_movesListCopy
        local Js_TreeCopy = data["Js_TreeCopy"] --compress this w/ Js_TreeCopy
        -- Js_movesList = data["Js_movesList"]
        -- Js_Tree = data["Js_Tree"]

        Js_treePoint = data["Js_treePoint"]
        Js_variants = data["Js_variants"]
        Js_flagCheck = data["Js_flagCheck"]
        Js_flagEat = data["Js_flagEat"]
        Js_menacePawn = data["Js_menacePawn"]
        Js_scorePP = data["Js_scorePP"]
        Js_scoreTP = data["Js_scoreTP"]
        Js_eliminate0 = data["Js_eliminate0"]
        Js_eliminate1 = data["Js_eliminate1"]
        Js_eliminate3 = data["Js_eliminate3"]
        Js_pieceMap = data["Js_pieceMap"]
        Js_pawnMap = data["Js_pawnMap"]
        Js_nMvtOnBoard = data["Js_nMvtOnBoard"]
        Js_scoreOnBoard = data["Js_scoreOnBoard"]
        Js_pieceIndex = data["Js_pieceIndex"]

        -- Js_arrowData = data["Js_arrowData"] -- not going to save, let ResetData initialize
        -- Js_crossData = data["Js_crossData"] -- not going to save, let ResetData initialize

        Js_agress = data["Js_agress"]
        Js_wPawnMvt = data["Js_wPawnMvt"]
        Js_bPawnMvt = data["Js_bPawnMvt"]
        Js_knightMvt = data["Js_knightMvt"]
        Js_bishopMvt = data["Js_bishopMvt"]
        Js_kingMvt = data["Js_kingMvt"]
        Js_killArea = data["Js_killArea"]

        Js_storage = data["Js_storage"] -- not going to save, let ResetData initialize
        -- Js_nextCross = data["Js_nextCross"] -- not going to save, let ResetData initialize
        -- Js_nextArrow = data["Js_nextArrow"] -- not going to save, let ResetData initialize

        -- done w/ ResetData() variables
        -- start of InitGame
        Js_flip = data["Js_flip"]
        Js_fInGame = data["Js_fInGame"]
        Js_fGameOver = data["Js_fGameOver"]
        Js_fCheck_kc = data["Js_fCheck_kc"]
        Js_fMate_kc = data["Js_fMate_kc"]
        Js_fSoonMate_kc = data["Js_fSoonMate_kc"]
        Js_bDraw = data["Js_bDraw"]
        Js_fStalemate = data["Js_fStalemate"]
        Js_fAbandon = data["Js_fAbandon"]
        Js_fUserWin_kc = data["Js_fUserWin_kc"]
        -- start of InitArrow()
        -- done w/ InitArrow()
        -- start of InitMoves()
        -- Js_virtualBoard = data["Js_virtualBoard"] not neccessary
        -- Js_direction = data["Js_direction"] not neccessary
        -- Js_maxJobs = data["Js_maxJobs"] not neccessary
        -- Js_pawn = data["Js_pawn"]
        -- Js_bkPawn = data["Js_bkPawn"] not neccessary
        -- Js_reguBoard = data["Js_reguBoard"] not neccessary
        -- done w/ InitMoves()
        Js_working = data["Js_working"]
        Js_working2 = data["Js_working2"]
        Js_flag = data["Js_flag"]
        Js_cNodes = data["Js_cNodes"]
        Js_indenSqr = data["Js_indenSqr"]
        Js_scoreDither = data["Js_scoreDither"]
        Js__alpha = data["Js__alpha"]
        Js__beta = data["Js__beta"]
        Js_dxAlphaBeta = data["Js_dxAlphaBeta"]
        Js_maxDepthSeek = data["Js_maxDepthSeek"]
        Js_nMovesMade = data["Js_nMovesMade"]
        Js_specialScore = data["Js_specialScore"]
        Js_nGameMoves = data["Js_nGameMoves"]
        Js_fiftyMoves = data["Js_fiftyMoves"]
        Js_hint = data["Js_hint"]
        Js_fDevl = data["Js_fDevl"]
        Js_roquer = data["Js_roquer"]
        Js_board = data["Js_board"]
        Js_color = data["Js_color"]
        Js_computer = data["Js_computer"]
        Js_player = data["Js_player"]
        Js_enemy = data["Js_enemy"]
        -- start of InitStatus() here
        -- Js_black = data["Js_black"], not neccessary
        -- Js_white = data["Js_white"], not neccessary
        Js_pmatrl = data["Js_pmatrl"]
        Js_matrl = data["Js_matrl"]
        Js_piecesCount = data["Js_piecesCount"]
        -- Js_hollow = data["Js_hollow"], not neccessary
        -- end of InitStatus()
        Js_pgn = data["Js_pgn"]
        -- end of InitGame()
        -- start of ChessGame
        self.computersMove = data["computersMove"]
        self.usersMove = data["usersMove"]
        -- self.computerThinking = data["computerThinking"]
        -- end of ChessGame

        for i = 1, 512, 1 do
            if i <= #Js_movesListCopy then
                Js_movesList[i] = Js_movesListCopy[i]
            else
                Js_movesList[i] = {gamMv = 0, score = 0, piece = 0, color = 0}
            end
        end

        for i = 1, 2000, 1 do
            if i <= #Js_TreeCopy then
                Js_Tree[i] = Js_TreeCopy[i]
            else
                Js_Tree[i] = {replay = 0, f = 0, t = 0, flags = 0, score = 0}
            end
        end

        -- status is derived from the restored engine flags
        self.lastMove = nil
        self.illegalMoveLeavesKingInCheck = false
        self:refreshStatus()
end

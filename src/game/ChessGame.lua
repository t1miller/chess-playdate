-- ChessGame: the game's interface to chess. The rules (legal moves, check,
-- mate, draws, notation, saving) come from NumbfishGame (engine/numbfish);
-- the computer's moves come from the opening book, then from the Ethereal
-- engine (C, see c/main.c). This is the only module that uses either.
--
-- It exposes two separate pieces of state:
--   * status:   where the game stands (GAME_STATUS), e.g. in progress, won, drawn
--   * lastMove: what the most recent move did (captured, castled, check, ...),
--               or nil when the last action was not a completed move
-- plus a flag for a user move rejected because it would leave the king in check.
--
-- Boards and moves use absolute coordinates (white at the bottom) regardless
-- of which color the user plays; the view flips them for display.

import "CoreLibs/object"
import "CoreLibs/timer"

import 'helper/Utils'
import 'engine/numbfish/Numbfish'
import 'engine/numbfish/NumbfishNotation'
import 'engine/numbfish/NumbfishGame'
import 'engine/numbfish/NumbfishBook'
import 'game/Board'
import 'debug/DebugLog'

local DEBUG <const> = false
local NF <const> = Numbfish
local now <const> = playdate.getCurrentTimeMilliseconds

local BOOK_PATH <const> = "engine/numbfish/books/Perfect2021.bin"
-- how long the engine thinks about a hint
local HINT_SECONDS <const> = 2

-- Ethereal's transposition table size
local HASH_MEGABYTES <const> = 2
-- How long the engine thinks per frame before the game draws again. On the
-- device each frame also spends ~35 ms on the game itself, so 60 ms gives
-- the engine about 2/3 of the time while the "Thinking..." screen still
-- updates several times a second (measured: 20 ms gave it only ~37%).
local THINK_SLICE_MS <const> = 60
-- levels with a pace (and book moves) take at least this long to answer,
-- picked at random each move, so they don't reply instantly
local PACE_MIN_MS <const> = 500
local PACE_MAX_MS <const> = 1500
-- Ethereal's mate score: mate in n half-moves scores MATE - n
local MATE_SCORE <const> = 32128
local MATE_IN_MAX <const> = MATE_SCORE - 128

local SAVE_VERSION <const> = 2

---One of the GAME_STATUS values.
---@alias GameStatus string

GAME_STATUS = {
    NEW_GAME = "NEW_GAME",
    IN_PROGRESS = "IN_PROGRESS",
    USER_WON = "USER_WON",
    COMPUTER_WON = "COMPUTER_WON",
    WHITE_WON = "WHITE_WON",            -- two-player games
    BLACK_WON = "BLACK_WON",
    OPPONENT_WON = "OPPONENT_WON",      -- online games
    OPPONENT_RESIGNED = "OPPONENT_RESIGNED",
    YOU_RESIGNED = "YOU_RESIGNED",
    OPPONENT_TIMED_OUT = "OPPONENT_TIMED_OUT",
    YOU_TIMED_OUT = "YOU_TIMED_OUT",
    DRAW_AGREED = "DRAW_AGREED",
    ABORTED = "ABORTED",                -- online: called off before it really started
    USER_OUT_OF_TIME = "USER_OUT_OF_TIME",          -- timed games
    COMPUTER_OUT_OF_TIME = "COMPUTER_OUT_OF_TIME",
    WHITE_OUT_OF_TIME = "WHITE_OUT_OF_TIME",        -- timed two-player games
    BLACK_OUT_OF_TIME = "BLACK_OUT_OF_TIME",
    DRAW_OUT_OF_TIME = "DRAW_OUT_OF_TIME",          -- out of time, but the other side couldn't mate
    RESIGN = "RESIGN",
    DRAW = "DRAW",
    DRAW_BY_REPETITION = "DRAW_BY_REPETITION",
    INSUFFICIENT_MATERIAL = "INSUFFICIENT_MATERIAL",
    STALEMATE = "STALEMATE",
}

local GAME_OVER_STATUSES <const> = {
    [GAME_STATUS.USER_WON] = true,
    [GAME_STATUS.COMPUTER_WON] = true,
    [GAME_STATUS.WHITE_WON] = true,
    [GAME_STATUS.BLACK_WON] = true,
    [GAME_STATUS.OPPONENT_WON] = true,
    [GAME_STATUS.OPPONENT_RESIGNED] = true,
    [GAME_STATUS.YOU_RESIGNED] = true,
    [GAME_STATUS.OPPONENT_TIMED_OUT] = true,
    [GAME_STATUS.YOU_TIMED_OUT] = true,
    [GAME_STATUS.DRAW_AGREED] = true,
    [GAME_STATUS.ABORTED] = true,
    [GAME_STATUS.USER_OUT_OF_TIME] = true,
    [GAME_STATUS.COMPUTER_OUT_OF_TIME] = true,
    [GAME_STATUS.WHITE_OUT_OF_TIME] = true,
    [GAME_STATUS.BLACK_OUT_OF_TIME] = true,
    [GAME_STATUS.DRAW_OUT_OF_TIME] = true,
    [GAME_STATUS.RESIGN] = true,
    [GAME_STATUS.DRAW] = true,
    [GAME_STATUS.DRAW_BY_REPETITION] = true,
    [GAME_STATUS.INSUFFICIENT_MATERIAL] = true,
    [GAME_STATUS.STALEMATE] = true,
}

-- "e2e4" -> {fromFile, fromRank, toFile, toRank}
---@param uci Uci
---@return Move
local function uciToMove(uci)
    local a = string.byte("a")
    return {
        fromFile = string.byte(uci, 1) - a + 1, fromRank = tonumber(uci:sub(2, 2)),
        toFile = string.byte(uci, 3) - a + 1, toRank = tonumber(uci:sub(4, 4)),
    }
end

---@return NumbfishBook?
local function loadBook()
    local size = playdate.file.getSize(BOOK_PATH)
    local f = size and playdate.file.open(BOOK_PATH, playdate.file.kFileRead)
    if not f then
        printDebug("ChessGame: no opening book", DEBUG)
        return nil
    end
    local data = f:read(size)
    f:close()
    return NF.Book.new(data)
end

---What the last completed move did (see ChessGame:getLastMove).
---@class LastMove
---@field byUser boolean
---@field captured boolean
---@field castled boolean
---@field promoted boolean
---@field check boolean

---The engine's search in progress (ethereal.searchProgress).
---@class LiveSearch
---@field move Uci? the best move so far (nil before the first iteration)
---@field depth integer
---@field score integer centipawns, for the side searching
---@field nodes integer

---How the computer found its last move (shown in the debug panel).
---@class LastSearch
---@field source string "book", "engine", or a fallback description
---@field move Uci?
---@field depth integer?
---@field score integer?
---@field nodes integer?
---@field ms integer?
---@field slices integer?


---@class SavedChessGame
---@field version integer
---@field isUserWhite boolean?
---@field twoPlayer boolean?
---@field outOfTime ClockSide?
---@field game SavedNumbfishGame

---@class ChessGame
---@field game NumbfishGame the rules and the moves so far
---@field book NumbfishBook? the opening book, if it loaded
---@field thinkSeconds number the level's thinking time cap
---@field maxDepth integer the level's depth limit
---@field maxNodes integer the level's limit on positions searched (0: none)
---@field pace boolean the level answers no faster than PACE_MIN_MS..PACE_MAX_MS
---@field liveSearch LiveSearch? the engine's search in progress, between slices
---@field searchDone boolean the computer has its move and is only pacing
---@field paceMs integer? this move's minimum time, when paced
---@field progress number how far along the computer's thinking is, 0..1
---@field isUserWhite boolean?
---@field twoPlayer boolean pass and play: both sides are people, no computer
---@field remote boolean online: the other side is a person on another Playdate
---@field serverStatus GameStatus? online: how the server says the game ended
---@field remotePaused boolean online: no moves now (waiting for an opponent to join, or a move not sent yet)
---@field status GameStatus
---@field lastMove LastMove?
---@field lastMoveText string
---@field lastSearch LastSearch?
---@field illegalMoveLeavesKingInCheck boolean
---@field usersMove Move?
---@field computersMove Move?
---@field computerThinking boolean
---@field hintThinking boolean a hint is being worked out
---@field hintTimer _Timer?
---@field hint Uci? the last hint found
---@field thinkingSince integer? when the current thinking started (ms)
---@field gameLoading boolean
---@field timer _Timer?
---@field outOfTime ClockSide? timed games: the side whose clock ran out
---@field moveTimeLimit number? timed games: the most the computer may think about this move (seconds)

class('ChessGame').extends()

function ChessGame:init()
    ChessGame.super.init(self)
    self.book = loadBook()
    self.thinkSeconds = 2
    self.maxDepth = 4
    self.maxNodes = 0
    self.pace = false
    self.liveSearch = nil
    self.searchDone = false
    self.paceMs = nil
    self.progress = 0
    self.twoPlayer = false
    self.remote = false
    self.remotePaused = false
    ethereal.init(HASH_MEGABYTES)
    -- legal moves from C: ~100x faster than the Lua generator, which on a
    -- Playdate made every d-pad and A press lag (same moves; see the
    -- "legal moves from C match the Lua rules" test)
    NF.fastLegalMoves = ethereal.legalMoves
    self:resetState(NF.Game.new())
end

---@param game NumbfishGame
function ChessGame:resetState(game)
    self.game = game
    if self.hintTimer then
        self.hintTimer:remove()
        self.hintTimer = nil
    end
    self.hintThinking = false
    self.hint = nil
    self.lastMove = nil
    self.lastMoveText = ""
    self.illegalMoveLeavesKingInCheck = false
    self.computersMove = nil
    self.usersMove = nil
    self.computerThinking = false
    self.serverStatus = nil
    self.outOfTime = nil
    self:refreshStatus()
end

-- The engine needs no warm-up, but newGame keeps the asynchronous interface
-- (progress, then onDoneCallback on a later frame) the view model expects.
---@param isUserWhite boolean
---@param onProgressCallback fun(percent: number)?
---@param onDoneCallback fun()?
function ChessGame:newGame(isUserWhite, onProgressCallback, onDoneCallback)
    if self.timer then
        self.timer:remove()
        self.timer = nil
    end
    self.isUserWhite = isUserWhite
    self:endRemoteGame()
    self:resetState(NF.Game.new())
    ethereal.newGame()
    DebugLog.add("new game, user plays %s", isUserWhite and "white" or "black")
    self.gameLoading = true
    local loading = coroutine.create(function()
        self.gameLoading = false
    end)
    self.timer = longRunningTask(loading, 0.1, 10, onProgressCallback, onDoneCallback)
end

-- returns true if the move was legal and played
---@param from SquareName "" if nothing was selected
---@param to SquareName
---@return boolean played
function ChessGame:moveUser(from, to)
    printDebug("ChessGame: moveUser() move="..from..to, DEBUG)
    self.lastMove = nil
    self.illegalMoveLeavesKingInCheck = false
    if from == "" or to == "" then
        return false
    end
    -- the user only moves their own pieces, on their own turn
    if not self:isUsersTurn() then
        return false
    end
    local uci = from .. to
    local check = self.game:checkMove(uci)
    DebugLog.add("user %s: %s", uci, check)
    if check ~= NF.MOVE_CHECK.LEGAL then
        self.illegalMoveLeavesKingInCheck = check == NF.MOVE_CHECK.LEAVES_KING_IN_CHECK
        return false
    end
    self:playMove(uci, true)
    return true
end

-- play a legal move on the game and record what it did
---@param uci Uci a legal move
---@param byUser boolean
function ChessGame:playMove(uci, byUser)
    local white = self.game:sideToMove() == NF.WHITE
    local number = self.game:fullmoveNumber()
    local info = self.game:play(uci)
    if info == nil then
        -- shouldn't happen (moves are checked or come from the engine), but
        -- don't let a disagreement between the engine and the rules crash
        -- the game: log it and play a legal move instead
        local fallback = self.game:legalMoves()[1]
        DebugLog.add("ERROR %s isn't legal here; playing %s instead", tostring(uci), tostring(fallback))
        uci = fallback
        info = assert(self.game:play(uci))
    end
    local move = uciToMove(uci)
    if byUser then self.usersMove = move else self.computersMove = move end
    self.lastMove = {
        byUser = byUser,
        captured = info.captured,
        castled = info.castled,
        promoted = info.promoted,
        check = info.check,
    }
    self.lastMoveText = white and (number .. "." .. info.san) or info.san
    self:refreshStatus()
end

-- Search with Ethereal for the side to move, thinking THINK_SLICE_MS per
-- frame: call from inside a coroutine; it yields between slices and
-- continues where it left off. Returns the move (nil if the search failed)
-- and how it was found.
---@param timeLimitMs integer
---@param depth integer
---@param nodes integer? most positions to search (nil or 0: no limit)
---@return Uci?
---@return LastSearch
function ChessGame:engineSearch(timeLimitMs, depth, nodes)
    local moves = table.concat(self.game.moves, " ")
    if not ethereal.startSearch(self.game.startFen, moves, timeLimitMs, depth, nodes or 0) then
        DebugLog.add("ERROR engine search didn't start (%d moves)", #self.game.moves)
        return nil, { source = "fallback (search didn't start)" }
    end
    local slices = 0
    self.liveSearch = nil
    while true do
        local move, d, score, nodes, ms = ethereal.stepSearch(THINK_SLICE_MS)
        slices += 1
        if move == false then
            local best, depth, liveScore, liveNodes = ethereal.searchProgress()
            if best ~= nil then
                self.liveSearch = { move = best ~= "" and best or nil, depth = depth, score = liveScore, nodes = liveNodes }
            end
        else
            self.liveSearch = nil
            if move == nil then
                DebugLog.add("ERROR engine returned no move")
            end
            return move, {
                source = move and "engine" or "fallback (no result)",
                move = move, depth = d, score = score, nodes = nodes, ms = ms, slices = slices,
            }
        end
        coroutine.yield()
    end
end

-- The computer's move: from the opening book if possible, otherwise
-- Ethereal's best move within the time and depth limits.
-- Also records how the move was found in self.lastSearch (debug panel).
---@return Uci
function ChessGame:chooseComputerMove()
    if self.book then
        local bookMove = self.book:pickMove(self.game)
        if bookMove then
            self.lastSearch = { source = "book", move = bookMove }
            return bookMove
        end
    end
    local move, info = self:engineSearch(math.floor(self:computerThinkSeconds() * 1000), self.maxDepth, self.maxNodes)
    self.lastSearch = info
    return move or self.game:legalMoves()[1]
end

-- how long the computer may think about its move: the level's limit, or
-- less when its clock is short (moveTimeLimit)
---@return number seconds
function ChessGame:computerThinkSeconds()
    local seconds = self.thinkSeconds
    if self.moveTimeLimit ~= nil then
        seconds = math.max(0.1, math.min(seconds, self.moveTimeLimit))
    end
    return seconds
end

-- Levels with a pace, and book moves, wait until this move's minimum time
-- (paceMs) has passed since thinking started (in the thinking coroutine).
-- In timed games the wait is at most half the move's time.
function ChessGame:waitForPace()
    local s = self.lastSearch
    if not (self.pace or (s ~= nil and s.source == "book")) or self.paceMs == nil then
        self.paceMs = nil
        return
    end
    self.paceMs = math.min(self.paceMs, math.floor(self:computerThinkSeconds() * 500))
    while now() - (self.thinkingSince or 0) < self.paceMs do
        coroutine.yield()
    end
end

-- How far along the computer's thinking is, 0..1 (0 when it isn't). A
-- search limited by positions counts them, one limited by depth counts
-- completed depths, and the time limit counts too; a paced move fills up
-- over its minimum time. Never goes backwards during one move.
---@return number
function ChessGame:thinkingProgress()
    if not self.computerThinking then return 0 end
    local elapsed = now() - (self.thinkingSince or now())
    local search = 0
    local live = self.liveSearch
    if self.searchDone then
        search = 1
    elseif live ~= nil then
        if self.maxNodes > 0 then
            search = live.nodes / self.maxNodes
        elseif self.maxDepth < 64 then
            search = live.depth / self.maxDepth
        end
    end
    search = math.max(search, elapsed / (self:computerThinkSeconds() * 1000))
    local f = search
    local paced = self.pace or (self.lastSearch ~= nil and self.lastSearch.source == "book" and self.searchDone)
    if paced and self.paceMs then
        f = math.min(search, elapsed / self.paceMs)
    end
    self.progress = math.max(self.progress, math.min(1, f))
    return self.progress
end

-- The move the computer is leaning towards right now (the best move of its
-- deepest finished search so far), or nil.
---@return Uci?
function ChessGame:consideredMove()
    if not self.computerThinking or self.searchDone then return nil end
    return self.liveSearch and self.liveSearch.move
end

-- A short note on how the computer chose its last move, for learning mode:
-- "Book move", "Saw 6 moves ahead", plus what it thinks of the position
-- ("Sees mate in 2", "It's up 1.5 pawns"), one per line. nil if it hasn't
-- moved.
---@return string?
function ChessGame:computerMoveNote()
    local s = self.lastSearch
    if s == nil then return nil end
    if s.source == "book" then
        return "Book move:\na known opening"
    end
    local depth, score = s.depth, s.score
    if s.source ~= "engine" or depth == nil or score == nil then return nil end
    local how = ("Saw %d move%s ahead"):format(depth, depth == 1 and "" or "s")
    local view
    if math.abs(score) >= MATE_IN_MAX then
        local moves = (MATE_SCORE - math.abs(score) + 1) // 2
        if score > 0 then
            view = ("Sees mate in %d"):format(moves)
        else
            view = ("Fears mate in %d"):format(moves)
        end
    elseif score >= 50 then
        view = ("It's up %.1f pawns"):format(score / 100)
    elseif score <= -50 then
        view = ("It's down %.1f pawns"):format(-score / 100)
    else
        view = "It's about even"
    end
    return how .. "\n" .. view
end

-- Stop the computer's thinking (or a hint) without playing a move, e.g.
-- when its time runs out. Its onDone callback isn't called.
function ChessGame:stopThinking()
    if not self:isThinking() then return end
    if self.timer then
        self.timer:remove()
        self.timer = nil
    end
    if self.hintTimer then
        self.hintTimer:remove()
        self.hintTimer = nil
    end
    ethereal.cancelSearch()
    self.computerThinking = false
    self.hintThinking = false
    self.liveSearch = nil
    DebugLog.add("thinking stopped")
end

-- Work out a suggested move for the user (book move, else ~2 s of the
-- engine), a slice per frame. onDone(uci) gets nil if there is none.
-- Returns false if a hint can't be looked for now (not the user's turn,
-- already thinking, or the game is over).
---@param onDone fun(uci: Uci?)
---@return boolean started
function ChessGame:findHint(onDone)
    -- no help from the engine against a person online
    if self.remote or self:isThinking() or self:isComputersTurn() or self:isGameOver() then
        return false
    end
    self.hintThinking = true
    self.hint = nil
    local thinking = coroutine.create(function()
        local bookMove = self.book and self.book:pickMove(self.game)
        if bookMove then
            self.hint = bookMove
        else
            self.hint = self:engineSearch(HINT_SECONDS * 1000, 64)
        end
        DebugLog.add("hint %s", tostring(self.hint))
    end)
    self.hintTimer = longRunningTask(thinking, HINT_SECONDS, 10, nil, function()
        -- still "thinking" until the hint is handed over, so nothing can
        -- happen on the board in between
        self.hintTimer = nil
        self.hintThinking = false
        onDone(self.hint)
    end)
    return true
end

-- the move in standard notation, e.g. "Nf3" (nil if it isn't legal)
---@param uci Uci
---@return string?
function ChessGame:describeMove(uci)
    local info = self.game:play(uci)
    if info == nil then return nil end
    self.game:undo()
    return info.san
end

-- squares of the user's pieces that have a legal move (none when it isn't
-- the user's turn)
---@return SquareName[]
function ChessGame:movablePieces()
    if not self:isUsersTurn() then
        return {}
    end
    return self.game:movablePieces()
end

-- true while the computer's move or a hint is being worked out
---@return boolean
function ChessGame:isThinking()
    return self.computerThinking or self.hintThinking
end

function ChessGame:moveComputer(onProgressCallback, onDoneCallback)
    if self.computerThinking then
        -- already on it (e.g. A pressed while the user's piece was landing)
        DebugLog.add("computer move requested again while thinking (ignored)")
        return
    end
    self.lastMove = nil
    self.illegalMoveLeavesKingInCheck = false
    local thinking
    if self.game:isOver() then
        -- nothing to play (e.g. the user just gave mate)
        thinking = coroutine.create(function() end)
    else
        self.computerThinking = true
        self.thinkingSince = playdate.getCurrentTimeMilliseconds()
        self.liveSearch = nil
        self.searchDone = false
        self.progress = 0
        self.paceMs = math.random(PACE_MIN_MS, PACE_MAX_MS)
        DebugLog.add("computer thinking (limit %ss, depth %d, %d nodes)", tostring(self:computerThinkSeconds()), self.maxDepth, self.maxNodes)
        thinking = coroutine.create(function()
            local uci = self:chooseComputerMove()
            self.searchDone = true
            self:waitForPace()
            local s = self.lastSearch or {}
            DebugLog.add("computer plays %s (%s%s)", tostring(uci), s.source or "?",
                s.depth and (", depth %d, %d nodes, %d ms"):format(s.depth, s.nodes, s.ms) or "")
            self:playMove(uci, false)
            self.computerThinking = false
        end)
    end
    self.timer = longRunningTask(thinking, self:computerThinkSeconds(), 10, onProgressCallback, onDoneCallback)
end

-- derive the game status from the rules
function ChessGame:refreshStatus()
    local s = self.game:status()
    local status ---@type GameStatus
    if self.remote then
        -- online, the server decides how the game ends (its rules for
        -- draws and its resignations and timeouts); only mate and
        -- stalemate, which can't be argued with, are shown at once
        local serverStatus = self.serverStatus
        if serverStatus ~= nil then
            status = serverStatus
        elseif s == NF.STATUS.CHECKMATE then
            local userMated = (self.game:sideToMove() == NF.WHITE) == (self.isUserWhite ~= false)
            status = userMated and GAME_STATUS.OPPONENT_WON or GAME_STATUS.USER_WON
        elseif s == NF.STATUS.STALEMATE then
            status = GAME_STATUS.STALEMATE
        else
            status = self.game:moveCount() == 0 and GAME_STATUS.NEW_GAME or GAME_STATUS.IN_PROGRESS
        end
    elseif self.outOfTime ~= nil then
        status = self:outOfTimeStatus(self.outOfTime)
    elseif s == NF.STATUS.PLAYING then
        status = self.game:moveCount() == 0 and GAME_STATUS.NEW_GAME or GAME_STATUS.IN_PROGRESS
    elseif s == NF.STATUS.CHECKMATE then
        -- the side to move is mated
        local whiteMated = self.game:sideToMove() == NF.WHITE
        if self.twoPlayer then
            status = whiteMated and GAME_STATUS.BLACK_WON or GAME_STATUS.WHITE_WON
        else
            local userMated = whiteMated == (self.isUserWhite ~= false)
            status = userMated and GAME_STATUS.COMPUTER_WON or GAME_STATUS.USER_WON
        end
    elseif s == NF.STATUS.STALEMATE then
        status = GAME_STATUS.STALEMATE
    elseif s == NF.STATUS.REPETITION then
        status = GAME_STATUS.DRAW_BY_REPETITION
    elseif s == NF.STATUS.INSUFFICIENT_MATERIAL then
        status = GAME_STATUS.INSUFFICIENT_MATERIAL
    else
        status = GAME_STATUS.DRAW
    end
    self.status = status
    printDebug("ChessGame: status = " .. self.status, DEBUG)
end

-- the result when `side`'s clock runs out: a loss, unless the other side
-- has too little left to ever checkmate (then a draw)
---@param side ClockSide
---@return GameStatus
function ChessGame:outOfTimeStatus(side)
    local winner = side == "white" and "black" or "white"
    if not self:canCheckmate(winner) then
        return GAME_STATUS.DRAW_OUT_OF_TIME
    end
    if self.twoPlayer then
        return side == "white" and GAME_STATUS.WHITE_OUT_OF_TIME or GAME_STATUS.BLACK_OUT_OF_TIME
    end
    local userSide = self.isUserWhite ~= false and "white" or "black"
    return side == userSide and GAME_STATUS.USER_OUT_OF_TIME or GAME_STATUS.COMPUTER_OUT_OF_TIME
end

-- whether a side has enough left to checkmate at all: not a lone king, or
-- a king and a single bishop or knight
---@param side ClockSide
---@return boolean
function ChessGame:canCheckmate(side)
    local placement = self.game:fen():match("^(%S+)")
    local minors = 0
    for piece in placement:gmatch("%a") do
        local mine = (piece == piece:upper()) == (side == "white")
        if mine then
            local p = piece:lower()
            if p == "p" or p == "r" or p == "q" then
                return true
            elseif p == "n" or p == "b" then
                minors = minors + 1
            end
        end
    end
    return minors >= 2
end

-- timed games: `side`'s clock ran out (ignored once the game is over)
---@param side ClockSide
function ChessGame:setOutOfTime(side)
    if self:isGameOver() then return end
    self:stopThinking()
    self.outOfTime = side
    self:refreshStatus()
    DebugLog.add("%s ran out of time: %s", side, self.status)
end

---@return GameStatus
function ChessGame:getStatus()
    return self.status
end

-- nil if the last action was not a completed move
---@return LastMove?
function ChessGame:getLastMove()
    return self.lastMove
end

---@return boolean
function ChessGame:wasIllegalMoveIntoCheck()
    return self.illegalMoveLeavesKingInCheck
end

-- true when it's the computer's move
---@return boolean
function ChessGame:isComputersTurn()
    if self.twoPlayer or self.remote then
        return false
    end
    return (self.game:sideToMove() == NF.WHITE) ~= (self.isUserWhite ~= false)
end

-- online: true when it's the other player's move
---@return boolean
function ChessGame:isOpponentsTurn()
    return self.remote and (self.game:sideToMove() == NF.WHITE) ~= (self.isUserWhite ~= false)
end

-- true when the person at this Playdate can move now
---@return boolean
function ChessGame:isUsersTurn()
    return not (self:isComputersTurn() or self:isOpponentsTurn() or self:isThinking() or self:isGameOver()
        or (self.remote and self.remotePaused))
end

-- true if white is to move
---@return boolean
function ChessGame:isWhiteToMove()
    return self.game:sideToMove() == NF.WHITE
end

-- pass and play (both sides are people) or against the computer; takes
-- effect for the next game
---@param twoPlayer boolean
function ChessGame:setTwoPlayer(twoPlayer)
    self.twoPlayer = twoPlayer
end

---@return boolean
function ChessGame:isGameOver()
    return GAME_OVER_STATUSES[self.status] == true
end

---@return boolean
function ChessGame:undoLastTwoMoves()
    return self:undoMoves(2)
end

-- take back the last `count` moves; false if there aren't that many
---@param count integer
---@return boolean
function ChessGame:undoMoves(count)
    if self.game:moveCount() < count then
        return false
    end
    for _ = 1, count do
        self.game:undo()
    end
    self.lastMove = nil
    self.illegalMoveLeavesKingInCheck = false
    self:refreshStatus()
    return true
end

---@return boolean
function ChessGame:isGameLoading()
    return self.gameLoading
end

---@return boolean
function ChessGame:isComputerThinking()
    return self.computerThinking
end

-- how hard the computer plays (see game/Levels.lua); only depth, nodes and
-- seconds are used
---@param level { depth: integer, nodes: integer?, seconds: number, pace: boolean? }
function ChessGame:setDifficulty(level)
    self.thinkSeconds = level.seconds
    self.maxDepth = level.depth
    self.maxNodes = level.nodes or 0
    self.pace = level.pace == true
    printDebug(("ChessGame: difficulty set: %s seconds, depth %d, %d nodes"):format(
        tostring(self.thinkSeconds), self.maxDepth, self.maxNodes), DEBUG)
end

-- board string with white at the bottom (see game/Board.lua)
---@return BoardString
function ChessGame:getBoard()
    return self.game:board()
end

-- legal destination squares ("e4") for the piece on a square, if it's the
-- user's turn and the user's piece
---@param square SquareName
---@return SquareName[]
function ChessGame:legalTargets(square)
    if self:isComputersTurn() or self:isOpponentsTurn() or self:isThinking()
        or (self.remote and self.remotePaused) then
        return {}
    end
    return self.game:legalTargets(square)
end

-- the last move as shown in the move list, e.g. "1.e4" or "Nc6"
---@return string
function ChessGame:getLastMoveText()
    return self.lastMoveText
end

-- moves paired by full move, newest first: {{white, black}, ...}
---@return string[][]
function ChessGame:getPGNMoves()
    local rows = {}
    for i, san in ipairs(self.game.sanMoves) do
        if i % 2 == 1 then
            rows[#rows + 1] = { san }
        else
            table.insert(rows[#rows], san)
        end
    end
    return reverseTable(rows)
end

-- {fromFile, fromRank, toFile, toRank} of the computer's last move
---@return Move?
function ChessGame:getComputersMove()
    return self.computersMove
end

-- {fromFile, fromRank, toFile, toRank} of the user's last move
---@return Move?
function ChessGame:getUsersMove()
    return self.usersMove
end

-- ---------- online games

-- Start an online game from the beginning; its moves are then added with
-- applyRemoteMove (both players' moves, so the history can be rebuilt).
---@param isUserWhite boolean
function ChessGame:startRemoteGame(isUserWhite)
    if self.timer then
        self.timer:remove()
        self.timer = nil
    end
    self.remote = true
    self.remotePaused = false
    self.twoPlayer = false
    self.isUserWhite = isUserWhite
    self.gameLoading = false
    self:resetState(NF.Game.new())
    DebugLog.add("online game, user plays %s", isUserWhite and "white" or "black")
end

-- back to games on this Playdate (before newGame or loading the save)
function ChessGame:endRemoteGame()
    self.remote = false
    self.remotePaused = false
    self.serverStatus = nil
end

-- Play a move from the server. Returns the move, or nil if it isn't legal
-- here (then the game is out of step with the server and must be reloaded).
---@param uci Uci
---@return Move?
function ChessGame:applyRemoteMove(uci)
    if self.game:checkMove(uci) ~= NF.MOVE_CHECK.LEGAL then
        DebugLog.add("ERROR online move %s isn't legal here", tostring(uci))
        return nil
    end
    self.lastMove = nil
    self:playMove(uci, false)
    return self.computersMove
end

-- the last move played, in UCI as the server stores it ("e7e8q")
---@return Uci?
function ChessGame:getLastUci()
    return self.game.moves[#self.game.moves]
end

-- how the server says the game ended (result "white", "black" or "draw";
-- reason as in server/src/api.ts); nil while the game goes on
---@param result string?
---@param reason string?
function ChessGame:setServerResult(result, reason)
    local status = nil
    if reason == "aborted" then
        status = GAME_STATUS.ABORTED
    elseif result ~= nil then
        local userWon = result == (self.isUserWhite ~= false and "white" or "black")
        if reason == "resign" then
            status = userWon and GAME_STATUS.OPPONENT_RESIGNED or GAME_STATUS.YOU_RESIGNED
        elseif reason == "timeout" then
            status = userWon and GAME_STATUS.OPPONENT_TIMED_OUT or GAME_STATUS.YOU_TIMED_OUT
        elseif reason == "agreement" then
            status = GAME_STATUS.DRAW_AGREED
        elseif reason == "stalemate" then
            status = GAME_STATUS.STALEMATE
        elseif reason == "repetition" then
            status = GAME_STATUS.DRAW_BY_REPETITION
        elseif reason == "insufficient" then
            status = GAME_STATUS.INSUFFICIENT_MATERIAL
        elseif result == "draw" then
            status = GAME_STATUS.DRAW
        else
            status = userWon and GAME_STATUS.USER_WON or GAME_STATUS.OPPONENT_WON
        end
    end
    self.serverStatus = status
    self:refreshStatus()
end

-- start from a position (debugging and tests)
---@param fen string
function ChessGame:loadFen(fen)
    self:resetState(NF.Game.new(fen))
end

-- Set up a puzzle: the position, with the user on the solving side and no
-- computer turn to start. Stops anything the engine was working on.
---@param fen string
---@param isUserWhite boolean
function ChessGame:startPuzzle(fen, isUserWhite)
    if self.timer then
        -- (the engine starts each search afresh, so dropping one is safe;
        -- newGame does the same)
        self.timer:remove()
        self.timer = nil
    end
    self.gameLoading = false
    self.isUserWhite = isUserWhite
    self.twoPlayer = false
    self:resetState(NF.Game.new(fen))
    ethereal.newGame()
end

-- play a puzzle's move for the opponent (decided by the puzzle, not the
-- engine); false if it isn't legal here
---@param uci Uci
---@return boolean played
function ChessGame:playOpponentMove(uci)
    if self.game:checkMove(uci) ~= NF.MOVE_CHECK.LEGAL then
        DebugLog.add("ERROR puzzle move %s isn't legal", uci)
        return false
    end
    self:playMove(uci, false)
    return true
end

-- the last move played, as the rules wrote it ("e7e8q" for a promotion)
---@return Uci?
function ChessGame:getLastUci()
    return self.game.moves[#self.game.moves]
end

-- debug positions, for testing in the simulator
function ChessGame:setUserHasFiveQueens()
    self:loadFen("7k/QQQQQ3/2P3K1/8/8/8/8/8 w - - 0 40")
end

function ChessGame:setUserHasMateInOne()
    self:loadFen("7k/4Q3/2P3K1/8/8/8/8/8 w - - 0 40")
end

function ChessGame:setComputerHasFiveQueens()
    self:loadFen("7K/qqqqq3/2p3k1/8/8/8/8/8 b - - 0 40")
end

function ChessGame:setComputerHasMateInOne()
    self:loadFen("7K/4q3/2p3k1/8/8/8/8/8 b - - 0 40")
end

function ChessGame:setUserPromotePawn()
    self:loadFen("7b/P7/K7/8/8/8/7k/8 w - - 0 40")
end

function ChessGame:setComputerPromotePawn()
    self:loadFen("7K/8/k7/8/8/8/p7/8 b - - 0 40")
end

---@return SavedChessGame
function ChessGame:toSavedTable()
    return {
        version = SAVE_VERSION,
        isUserWhite = self.isUserWhite,
        twoPlayer = self.twoPlayer,
        outOfTime = self.outOfTime,
        game = self.game:toSavedTable(),
    }
end

-- returns false if data isn't a save this version can load
---@param data any
---@return boolean loaded
function ChessGame:initFromSavedTable(data)
    if type(data) ~= "table" or data.version ~= SAVE_VERSION then
        return false
    end
    local game = NF.Game.fromSavedTable(data.game)
    if game == nil then
        return false
    end
    self.twoPlayer = data.twoPlayer == true
    self:resetState(game)
    if data.outOfTime == "white" or data.outOfTime == "black" then
        self.outOfTime = data.outOfTime
        self:refreshStatus()
    end
    return true
end

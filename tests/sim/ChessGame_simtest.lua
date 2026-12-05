-- ChessGame tests: the rules (NumbfishGame) and the Ethereal engine (C)
-- driven through ChessGame, as the app uses them.

import "game/ChessGame"
import "game/Board"

local START <const> = "rnbqkbnr\npppppppp\n........\n........\n........\n........\nPPPPPPPP\nRNBQKBNR\n"
local LEVEL_1 <const> = { seconds = 2, depth = 4 }

local game = ChessGame()

local function startNewGame(isUserWhite)
    local done = false
    game:setDifficulty(LEVEL_1)
    game:newGame(isUserWhite, nil, function() done = true end)
    SimTest.waitUntil(function() return done end, 30, "new game to load")
end

local function computerMove()
    local done = false
    game:moveComputer(nil, function() done = true end)
    SimTest.waitUntil(function() return done end, 30, "computer move")
end

local function pieceOn(square)
    local file = string.byte(square, 1) - string.byte("a") + 1
    local rank = string.byte(square, 2) - string.byte("0")
    return Board.pieceAt(game:getBoard(), file, rank)
end

SimTest.add("engine: new game has the starting position", function()
    startNewGame(true)
    SimTest.expectEq(game:getBoard(), START, "board")
    SimTest.expectEq(game:getStatus(), GAME_STATUS.NEW_GAME, "status")
    SimTest.expect(not game:isGameOver(), "game not over")
    SimTest.expectEq(game:getLastMove(), nil, "last move")
end)

SimTest.add("engine: board is absolute when the user plays black", function()
    startNewGame(false)
    SimTest.expectEq(game:getBoard(), START, "board (white at the bottom)")
end)

SimTest.add("engine: legal user move", function()
    startNewGame(true)
    SimTest.expect(game:moveUser("e2", "e4"), "e2-e4 accepted")
    SimTest.expectEq(pieceOn("e4"), "P", "pawn on e4")
    SimTest.expectEq(pieceOn("e2"), Board.EMPTY, "e2 empty")
    local move = assert(game:getUsersMove(), "user move recorded")
    SimTest.expectEq(Board.squareName(move.fromFile, move.fromRank), "e2", "user move from")
    SimTest.expectEq(Board.squareName(move.toFile, move.toRank), "e4", "user move to")
    local last = assert(game:getLastMove(), "last move recorded")
    SimTest.expect(last ~= nil and last.byUser, "last move by user")
    SimTest.expect(not last.captured and not last.castled and not last.check, "plain move flags")
    SimTest.expectEq(game:getStatus(), GAME_STATUS.IN_PROGRESS, "status")
end)

SimTest.add("engine: illegal user move is rejected", function()
    startNewGame(true)
    SimTest.expect(not game:moveUser("e2", "e5"), "e2-e5 rejected")
    SimTest.expectEq(game:getBoard(), START, "board unchanged")
    SimTest.expectEq(game:getLastMove(), nil, "no last move")
    SimTest.expect(not game:wasIllegalMoveIntoCheck(), "not flagged as into-check")
    SimTest.expect(not game:moveUser("", "e4"), "empty from-square rejected")
end)

SimTest.add("engine: computer replies with a black move", function()
    startNewGame(true)
    game:moveUser("e2", "e4")
    computerMove()
    local move = assert(game:getComputersMove(), "computer move recorded")
    SimTest.expect(move ~= nil, "computer move recorded")
    SimTest.expect(move.fromRank == 7 or move.fromRank == 8, "computer moved from black's side, got rank " .. tostring(move.fromRank))
    local piece = Board.pieceAt(game:getBoard(), move.toFile, move.toRank)
    SimTest.expect(piece:match("%l") ~= nil, "black piece on the destination square, got '" .. piece .. "'")
    local last = assert(game:getLastMove(), "last move recorded")
    SimTest.expect(last ~= nil and not last.byUser, "last move by computer")
    SimTest.expect(not game:isComputerThinking(), "computer finished thinking")
    local pgn = game:getPGNMoves()
    SimTest.expectEq(#pgn, 1, "one full move in PGN")
    SimTest.expectEq(#pgn[1], 2, "white and black half-moves")
end)

SimTest.add("engine: computer opens when the user plays black", function()
    startNewGame(false)
    computerMove()
    local move = assert(game:getComputersMove(), "computer move recorded")
    SimTest.expect(move.fromRank == 1 or move.fromRank == 2, "computer moved a white piece, got rank " .. tostring(move.fromRank))
    local piece = Board.pieceAt(game:getBoard(), move.toFile, move.toRank)
    SimTest.expect(piece:match("%u") ~= nil, "white piece on the destination square, got '" .. piece .. "'")
    SimTest.expect(game:moveUser("e7", "e5"), "user (black) can reply e7-e5")
    SimTest.expectEq(pieceOn("e5"), "p", "black pawn on e5")
end)

SimTest.add("engine: undo two moves restores the start", function()
    startNewGame(true)
    game:moveUser("e2", "e4")
    computerMove()
    SimTest.expect(game:undoLastTwoMoves(), "undo succeeded")
    SimTest.expectEq(game:getBoard(), START, "board after undo")
    SimTest.expectEq(game:getStatus(), GAME_STATUS.NEW_GAME, "status after undo")
    SimTest.expect(not game:undoLastTwoMoves(), "nothing left to undo")
end)

SimTest.add("engine: SetFen places pieces on the right squares", function()
    startNewGame(true)
    game:loadFen("4k3/8/8/3p4/4P3/8/8/4K3 w - - 0 40")
    SimTest.expectEq(game:getBoard(),
        "....k...\n........\n........\n...p....\n....P...\n........\n........\n....K...\n", "board")
end)

SimTest.add("engine: capture is flagged and counted", function()
    startNewGame(true)
    -- the computer's replies vary, so start from a position where white
    -- can capture right away
    game:loadFen("4k3/8/8/3p4/4P3/8/8/4K3 w - - 0 40")
    SimTest.expect(game:moveUser("e4", "d5"), "exd5 accepted")
    local last = assert(game:getLastMove(), "last move recorded")
    SimTest.expect(last ~= nil and last.captured, "capture flagged")
    SimTest.expectEq(pieceOn("d5"), "P", "white pawn on d5")
end)

SimTest.add("engine: promotion is flagged", function()
    startNewGame(true)
    game:setUserPromotePawn()
    SimTest.expect(game:moveUser("a7", "a8"), "a7-a8 accepted")
    local last = assert(game:getLastMove(), "last move recorded")
    SimTest.expect(last ~= nil and last.promoted, "promotion flagged")
    SimTest.expectEq(pieceOn("a8"), "Q", "pawn promoted to a queen")
end)

SimTest.add("engine: checkmate ends the game", function()
    startNewGame(true)
    game:setUserHasMateInOne()
    -- white: Qe7, Kg6, Pc6; black: Kh8. Qg7 is mate (guarded by the king)
    SimTest.expect(game:moveUser("e7", "g7"), "Qg7 accepted")
    SimTest.expect(game:getLastMove().check, "Qg7 gives check")
    -- the engine only detects mate when the computer tries to reply, which
    -- the app always does right after the user's move
    computerMove()
    SimTest.expectEq(game:getStatus(), GAME_STATUS.USER_WON, "status")
    SimTest.expect(game:isGameOver(), "game over")
end)

SimTest.add("engine: move into check is rejected and flagged", function()
    startNewGame(true)
    -- white king e1, black rook a2 controls the 2nd rank
    game:loadFen("4k3/8/8/8/8/8/r7/4K3 w - - 0 40")
    SimTest.expect(not game:moveUser("e1", "e2"), "Ke2 rejected")
    SimTest.expect(game:wasIllegalMoveIntoCheck(), "flagged as moving into check")
end)

SimTest.add("engine: move hints only show legal moves", function()
    startNewGame(true)
    -- the e2 bishop is pinned against the king by the rook on e7
    game:loadFen("4k3/4r3/8/8/8/8/4B3/4K3 w - - 0 1")
    SimTest.expectEq(#game:legalTargets("e2"), 0, "pinned bishop can't move")
    local kingTargets = game:legalTargets("e1")
    table.sort(kingTargets)
    SimTest.expectEq(table.concat(kingTargets, ","), "d1,d2,f1,f2", "king steps off the e-file")
    SimTest.expectEq(#game:legalTargets("e7"), 0, "not the user's piece to move")
end)

SimTest.add("engine: user mate ends the game at once", function()
    startNewGame(true)
    game:setUserHasMateInOne()
    SimTest.expect(game:moveUser("e7", "g7"), "Qg7 accepted")
    SimTest.expectEq(game:getStatus(), GAME_STATUS.USER_WON, "won right after the move")
    SimTest.expect(not game:isComputersTurn() or game:isGameOver(), "nothing left for the computer")
end)

SimTest.add("engine: computer move comes from Ethereal within the limits", function()
    startNewGame(true)
    -- out of book: a middlegame position
    game:loadFen("r1b2rk1/2q1b1pp/p2ppn2/1p6/3QP3/1BN1B3/PPP3PP/R4RK1 b - - 0 1")
    game:setDifficulty({ seconds = 1, depth = 3 })
    local before = playdate.getCurrentTimeMilliseconds()
    computerMove()
    local ms = playdate.getCurrentTimeMilliseconds() - before
    local last = assert(game:getLastMove(), "last move recorded")
    SimTest.expect(last ~= nil and not last.byUser, "computer moved")
    SimTest.expect(ms < 3000, "depth 3 took " .. ms .. " ms")
    SimTest.expect(game:getLastMoveText() ~= "", "move text recorded")
end)

SimTest.add("engine: saves as a move list and loads back", function()
    startNewGame(true)
    game:moveUser("e2", "e4")
    computerMove()
    game:moveUser("g1", "f3")
    local saved = game:toSavedTable()
    SimTest.expectEq(saved.version, 2, "save version")
    SimTest.expectEq(#saved.game.moves, 3, "three moves saved")
    local board = game:getBoard()
    startNewGame(true)
    SimTest.expect(game:initFromSavedTable(saved), "loads")
    SimTest.expectEq(game:getBoard(), board, "same position")
    SimTest.expect(game:isComputersTurn(), "computer to move after reload")
    SimTest.expect(not game:initFromSavedTable({ Js_board = {} }), "an old Jester save is rejected")
end)

SimTest.add("engine: the user can't move on the computer's turn", function()
    startNewGame(true)
    SimTest.expect(game:moveUser("e2", "e4"), "user's move")
    -- now it's black's (the computer's) turn
    SimTest.expect(game:isComputersTurn(), "computer's turn")
    SimTest.expect(not game:moveUser("e7", "e5"), "user can't move a black piece")
    SimTest.expect(not game:moveUser("d2", "d4"), "or a white one")
    SimTest.expectEq(#game:legalTargets("e7"), 0, "no hints on the computer's turn")
    computerMove()
    SimTest.expect(not game:isComputersTurn(), "user's turn again")
    SimTest.expect(game:moveUser("d2", "d4"), "user moves again")
end)

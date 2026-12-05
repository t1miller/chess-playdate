-- Engine-level tests: drive the real Jester engine through ChessGame.

import "game/ChessGame"
import "game/Board"

local START <const> = "rnbqkbnr\npppppppp\n........\n........\n........\n........\nPPPPPPPP\nRNBQKBNR\n"
local LEVEL_1 <const> = { 2, 4 } -- {search seconds, depth}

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
    local rank = tonumber(string.sub(square, 2, 2))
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
    local move = game:getUsersMove()
    SimTest.expectEq(Board.squareName(move.fromFile, move.fromRank), "e2", "user move from")
    SimTest.expectEq(Board.squareName(move.toFile, move.toRank), "e4", "user move to")
    local last = game:getLastMove()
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
    local move = game:getComputersMove()
    SimTest.expect(move ~= nil, "computer move recorded")
    SimTest.expect(move.fromRank == 7 or move.fromRank == 8, "computer moved from black's side, got rank " .. tostring(move.fromRank))
    local piece = Board.pieceAt(game:getBoard(), move.toFile, move.toRank)
    SimTest.expect(piece:match("%l") ~= nil, "black piece on the destination square, got '" .. piece .. "'")
    local last = game:getLastMove()
    SimTest.expect(last ~= nil and not last.byUser, "last move by computer")
    SimTest.expect(not game:isComputerThinking(), "computer finished thinking")
    local pgn = game:getPGNMoves()
    SimTest.expectEq(#pgn, 1, "one full move in PGN")
    SimTest.expectEq(#pgn[1], 2, "white and black half-moves")
end)

SimTest.add("engine: computer opens when the user plays black", function()
    startNewGame(false)
    computerMove()
    local move = game:getComputersMove()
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
    JesterEngine.setFen("4k3/8/8/3p4/4P3/8/8/4K3 w - - 0 40")
    SimTest.expectEq(game:getBoard(),
        "....k...\n........\n........\n...p....\n....P...\n........\n........\n....K...\n", "board")
end)

SimTest.add("engine: capture is flagged and counted", function()
    startNewGame(true)
    -- the computer's replies vary, so start from a position where white
    -- can capture right away
    JesterEngine.setFen("4k3/8/8/3p4/4P3/8/8/4K3 w - - 0 40")
    SimTest.expect(game:moveUser("e4", "d5"), "exd5 accepted")
    local last = game:getLastMove()
    SimTest.expect(last ~= nil and last.captured, "capture flagged")
    SimTest.expectEq(pieceOn("d5"), "P", "white pawn on d5")
end)

SimTest.add("engine: promotion is flagged", function()
    startNewGame(true)
    game:setUserPromotePawn()
    SimTest.expect(game:moveUser("a7", "a8"), "a7-a8 accepted")
    local last = game:getLastMove()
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
    JesterEngine.setFen("4k3/8/8/8/8/8/r7/4K3 w - - 0 40")
    SimTest.expect(not game:moveUser("e1", "e2"), "Ke2 rejected")
    SimTest.expect(game:wasIllegalMoveIntoCheck(), "flagged as moving into check")
end)

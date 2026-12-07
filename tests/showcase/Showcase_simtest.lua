-- Showcase: a scripted ~3 minute tour of the game for the README's GIF.
--
-- Runs as a SimTest so it can wait for the engine and animations, and
-- drives the game through the same calls its buttons and menus make (the
-- Playdate's system menu isn't drawn into the game's screen, so its "new
-- game" is called directly). While it plays, every ~50 ms the screen is
-- saved as f_<milliseconds>.png in the output folder; tools/make_showcase.sh
-- turns those into the GIF. A banner names each feature as the tour reaches it.
--
-- Online play and Lichess use a scripted fake server, as in App_simtest.lua.

import "ChessViewModel"
import "game/Board"

local gfx <const> = playdate.graphics
local now <const> = playdate.getCurrentTimeMilliseconds

Showcase = {
    recording = false,
    startMs = 0,
    nextCaptureMs = 0,
    FRAME_MS = 50,
}

-- save the screen every FRAME_MS while recording (called once per frame)
function Showcase.captureFrame()
    if not Showcase.recording or not SimTest.outDir or not playdate.simulator then return end
    local t = now()
    if t < Showcase.nextCaptureMs then return end
    Showcase.nextCaptureMs = t + Showcase.FRAME_MS
    playdate.simulator.writeToFile(gfx.getDisplayImage(),
        ("%s/f_%07d.png"):format(SimTest.outDir, t - Showcase.startMs))
end

local vm ---@type ChessViewModel

-- ---------- pacing

local function pause(seconds)
    local untilMs = now() + seconds * 1000
    SimTest.waitUntil(function() return now() >= untilMs end, seconds + 5, "pause")
end

local function waitForGameReady()
    SimTest.waitUntil(function() return vm.isGameReady end, 30, "game to be ready")
end

local function waitForComputerReply()
    SimTest.waitUntil(function()
        local last = vm.chessGame:getLastMove()
        return last ~= nil and not last.byUser and not vm.chessGame:isComputerThinking()
    end, 60, "computer reply")
    pause(0.6)
end

-- ---------- the feature banner: a sprite above everything, at the bottom

local banner = nil

local function showBanner(title, subtitle)
    if banner then banner:remove() end
    local w, h = 400, subtitle and 44 or 28
    local image = gfx.image.new(w, h, gfx.kColorWhite)
    gfx.pushContext(image)
    gfx.setColor(gfx.kColorBlack)
    gfx.fillRect(0, 0, w, 2)
    local bold = gfx.getSystemFont(gfx.font.kVariantBold)
    bold:drawTextAligned(title, w / 2, 6, kTextAlignment.center)
    if subtitle then
        gfx.getSystemFont():drawTextAligned(subtitle, w / 2, 24, kTextAlignment.center)
    end
    gfx.popContext()
    banner = gfx.sprite.new(image)
    banner:setCenter(0, 0)
    banner:moveTo(0, 240 - h)
    banner:setZIndex(32767)
    banner:setIgnoresDrawOffset(true)
    banner:add()
end

local function hideBanner()
    if banner then banner:remove() banner = nil end
end

-- name a feature for a moment, then get on with it
local function feature(title, subtitle, seconds)
    showBanner(title, subtitle)
    pause(seconds or 2.5)
    hideBanner()
end

-- ---------- playing like a player: the cursor slides, then A

local function pressA()
    vm:gameStateMachine()
end

local function cursorTo(square)
    vm.boardGrid:setCursorSquare(square)
    pause(0.35)
end

local function playMove(from, to)
    cursorTo(from)
    pressA()
    pause(0.45)
    cursorTo(to)
    pressA()
    pause(0.4)
end

-- pick a choice in a list dialog the way the d-pad does, one row at a time
---@param dialog ChoiceDialog
local function pick(dialog, label)
    local target
    for i, choice in ipairs(dialog.choices) do
        if choice.label == label then target = i end
    end
    assert(target, "no choice " .. label)
    pause(0.6)
    while dialog.selected ~= target do
        dialog:move(target > dialog.selected and 1 or -1)
        pause(0.3)
    end
    pause(0.4)
    dialog:choose(target)
end

local function setLevel(key)
    local level = assert(Levels.get(key))
    vm:showDifficultyToast(level)
    vm.difficulty = key
    vm.chessGame:setDifficulty(level)
end

-- ---------- a scripted server for online play (see App_simtest.lua)

local function fakeServer()
    local f = { pending = {} }
    function f:request(method, path, headers, body, onDone)
        self.pending[#self.pending + 1] = { method = method, path = path, onDone = onDone }
    end
    function f:answer(path, status, reply)
        local request
        SimTest.waitUntil(function()
            for i, r in ipairs(self.pending) do
                if r.path:sub(1, #path) == path then
                    request = table.remove(self.pending, i)
                    return true
                end
            end
            return false
        end, 10, "a request to " .. path)
        request.onDone(status, json.encode(reply))
        return request
    end
    return f
end

local function onlineGame(fields)
    local v = { id = "g1", code = "WXYZ", visibility = "open", status = "active", myColor = "black",
        opponent = "bob", yourTurn = false, ply = 0, updatedAt = 1 }
    for k, val in pairs(fields) do v[k] = val end
    return v
end

-- ---------- the tour

local MIDDLEGAME_BLACK <const> = "2r2rk1/1b2qppp/p3pn2/1p6/3N4/P1N1P3/1P2QPPP/2R2RK1 b - - 0 18"

SimTest.add("showcase", function()
    vm = ChessViewModel()
    waitForGameReady()
    if not vm.isUserWhite or vm.twoPlayer then
        vm:newGame(true, false)
        waitForGameReady()
    end
    vm.chessGame:setDifficulty(assert(Levels.get("level 3")))

    Showcase.startMs = now()
    Showcase.recording = true
    pause(0.5)

    -- playing the computer
    feature("Chess for the Playdate", "Play the computer: d-pad to move, A to pick up and drop")
    playMove("e2", "e4")
    waitForComputerReply()
    playMove("g1", "f3")
    waitForComputerReply()
    playMove("f1", "c4")
    waitForComputerReply()

    -- difficulty
    feature("Six levels, rated", "Beginner (470) to Expert (2490)")
    setLevel("level 4")
    pause(2.5)

    -- crank through the game
    feature("Crank through the game", "Every move animates, back and forth")
    for _ = 1, 6 do vm:stepHistory(-1) pause(0.45) end
    pause(0.6)
    for _ = 1, 6 do vm:stepHistory(1) pause(0.35) end
    pause(0.6)

    -- hints and undo
    feature("Hints and undo", "B asks the engine for a move; A plays it")
    vm:showHint()
    SimTest.waitUntil(function() return vm.boardGrid:getSelected() ~= nil end, 20, "hint")
    pause(1.8)
    pressA()
    waitForComputerReply()
    vm:undoMove()
    pause(2)

    -- learning mode
    feature("Learning mode", "Watch what the computer considers, and why it moved")
    local dialog = vm:showNewGameDialog()
    pick(dialog, "Learning mode")
    pause(1.2)
    assert(vm.lastChoiceDialog):dismiss()
    vm.chessGame:setDifficulty({ seconds = 3, depth = 64 })
    vm:loadPosition(MIDDLEGAME_BLACK)
    waitForComputerReply()
    pause(3)
    vm:setLearningMode(false)

    -- how strong
    feature("How strong is it?", "Each level measured in 2,000+ games against Stockfish")
    dialog = vm:showNewGameDialog()
    pick(dialog, "About")
    pause(1.5)
    for _ = 1, 12 do vm.about:scrollBy(25) pause(0.25) end
    pause(1)
    vm.about.inputHandler.BButtonDown()
    pause(0.3)
    assert(vm.lastChoiceDialog):dismiss()

    -- timed games
    feature("Timed games", "Bullet, blitz, rapid and classical clocks")
    dialog = vm:showNewGameDialog()
    pick(dialog, "vs Computer")
    pick(assert(vm.lastChoiceDialog), "Blitz")
    pause(0.8)
    local side = assert(vm.lastDialog)
    side.dialogBoxInputHandler.AButtonDown()
    waitForGameReady()
    setLevel("level 2")
    pause(0.8)
    playMove("d2", "d4")
    waitForComputerReply()
    playMove("c2", "c4")
    waitForComputerReply()
    playMove("b1", "c3")
    waitForComputerReply()
    pause(1)

    -- puzzles
    feature("600 puzzles", "Easy, medium and hard, from the Lichess puzzle database")
    for _, level in ipairs(PUZZLE_LEVELS) do vm.puzzleBook:setNext(level, 1) end
    dialog = vm:showNewGameDialog()
    pick(dialog, "Puzzles")
    pick(assert(vm.lastChoiceDialog), "Easy")
    local function waitForPuzzleTurn()
        SimTest.waitUntil(function() return vm.puzzle and vm.puzzle:isSolversTurn() end, 10, "the player's turn")
        pause(0.8)
    end
    waitForPuzzleTurn()
    local session = assert(vm.puzzle.session)
    while not session:isSolved() do
        local uci = assert(session:expectedMove())
        playMove(uci:sub(1, 2), uci:sub(3, 4))
        if not session:isSolved() then waitForPuzzleTurn() end
    end
    SimTest.waitUntil(function() return vm.puzzle.solvedDialog and vm.puzzle.solvedDialog:isShowing() end, 5, "solved")
    pause(2.5)
    vm.puzzle.solvedDialog.dialogBoxInputHandler.AButtonDown()
    waitForPuzzleTurn()
    -- stuck? B shows the next move
    vm.inputHandler.BButtonDown()
    if vm.inputHandler.BButtonUp then vm.inputHandler.BButtonUp() end
    pause(2)
    pressA()
    pause(2)

    -- two players
    feature("Two players", "Pass the Playdate: the board turns each move")
    dialog = vm:showNewGameDialog()
    pick(dialog, "Back to Your Game")
    waitForGameReady()
    dialog = vm:showNewGameDialog()
    pick(dialog, "Two Players")
    pick(assert(vm.lastChoiceDialog), "No clock")
    waitForGameReady()
    pause(0.8)
    playMove("e2", "e4")
    pause(1.2)
    playMove("c7", "c5")
    pause(1.2)
    playMove("g1", "f3")
    pause(1.2)
    playMove("d7", "d6")
    pause(1.5)

    -- online
    feature("Online play", "Correspondence games with friends, or anyone in the lobby")
    local server = fakeServer()
    vm.online.api.transport = server
    vm.online.identity = { id = "p1", name = "alice", token = "tok" }
    vm.online.api:setToken("tok")
    vm.online.pendingMove = nil
    vm.online.lichess = { linked = nil, games = {}, challenges = {} }
    vm:showLobby()
    server:answer("/games", 200, { games = {
        onlineGame({ yourTurn = true, ply = 1 }),
        onlineGame({ id = "g3", code = "QRST", opponent = "dana", myColor = "white", ply = 12 }),
    } })
    server:answer("/lobby", 200, { games = {
        { id = "g2", creator = "carol", yourColor = "white", createdAt = 1 },
        { id = "g4", creator = "eve", yourColor = "black", createdAt = 1 },
    } })
    pause(2)
    vm.lobby:switchTab(2)
    pause(2)
    vm.lobby:switchTab(1)
    pause(1)
    vm:openOnlineGame("g1")
    server:answer("/games/g1?since=0", 200, onlineGame({ since = 0, moves = { "e2e4" }, ply = 1, yourTurn = true }))
    pause(1.5)
    playMove("e7", "e5")
    server:answer("/games/g1/moves", 200, onlineGame({ since = 1, moves = { "e7e5" }, ply = 2 }))
    pause(1.5)
    server:answer("/games/g1?since=2", 200, onlineGame({ since = 2, moves = { "g1f3" }, ply = 3, yourTurn = true }))
    pause(2.5)

    -- Lichess
    feature("Play on Lichess", "Link your account with a QR code, then find an opponent")
    vm:showLobby()
    server:answer("/games", 200, { games = { onlineGame({ ply = 3, yourTurn = true }) } })
    server:answer("/lobby", 200, { games = {} })
    vm.lobby:switchTab(3)
    server:answer("/lichess/games", 403, { error = "lichess_unlinked", message = "link first" })
    pause(1.2)
    vm.lobby:activate()
    server:answer("/lichess/link", 200, { code = "WXYZ", url = "https://c.pdchess.workers.dev/l/WXYZ", expiresAt = 1 })
    SimTest.waitUntil(function() return vm.lobby.qrImage ~= nil end, 10, "the QR code")
    pause(3)
    server:answer("/lichess/me", 200, { linked = true, username = "alice" })
    SimTest.waitUntil(function() return vm.online:lichessLinked() == true end, 5, "linked")
    server:answer("/lichess/games", 200, { username = "alice", games = {},
        challenges = { { id = "Chal0009", direction = "in", opponent = "dave", opponentRating = 1450,
            speed = "correspondence", timeControl = "3 days", rated = false, color = "random" } } })
    pause(2.5)
    vm.lobby:activate()
    local controls = assert(vm.lobby.lastChoiceDialog)
    pick(controls, "Rapid")
    pause(0.5)
    vm.lobby.lastChoiceDialog:choose(1)
    server:answer("/lichess/seek", 200, { matched = false })
    pause(2)
    server:answer("/lichess/seek", 200, { matched = true, gameId = "li_Seek0001" })
    local function liveGame(fields)
        local v = onlineGame({ id = "li_Seek0001", source = "lichess", speed = "rapid", rated = true, opponent = "rival",
            opponentRating = 1580, myColor = "white", yourTurn = true, canAbort = true,
            clock = { white = 600000, black = 600000, increment = 0 } })
        for k, val in pairs(fields) do v[k] = val end
        return v
    end
    server:answer("/lichess/games/li_Seek0001?since=0", 200, liveGame({ since = 0, moves = {} }))
    pause(1.5)
    playMove("d2", "d4")
    server:answer("/lichess/games/li_Seek0001/moves", 200, liveGame({ since = 0, moves = { "d2d4" }, ply = 1, yourTurn = false }))
    pause(1)
    server:answer("/lichess/games/li_Seek0001?since=1", 200, liveGame({ since = 1, moves = { "g8f6" }, ply = 2,
        canAbort = false, clock = { white = 597000, black = 594000, increment = 0 } }))
    pause(3)

    feature("Chess for the Playdate", "github.com/t1miller/chess-playdate", 3.5)
    Showcase.recording = false
end)

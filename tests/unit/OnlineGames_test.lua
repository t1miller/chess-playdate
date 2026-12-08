-- Tests for src/online/OnlineApi.lua and src/online/OnlineGames.lua (plain
-- Lua 5.4, run from the repo root):
--
--   tests/run_unit_tests.sh   (or: lua tests/unit/OnlineGames_test.lua)
--
-- A fake transport stands in for the network: each test answers the
-- requests the code made, the way the server would.

dofile("src/online/OnlineApi.lua")
dofile("src/online/OnlineGames.lua")

local failures, checks = 0, 0
local function eq(actual, expected, name)
    checks = checks + 1
    if actual ~= expected then
        failures = failures + 1
        print(("FAIL %s: got %s, expected %s"):format(name, tostring(actual), tostring(expected)))
    end
end

-- ---------- fakes

-- requests wait in `pending` until the test answers them
local function fakeTransport()
    local t = { pending = {} }
    function t:request(method, path, headers, body, onDone, timeoutMs)
        self.pending[#self.pending + 1] = { method = method, path = path, headers = headers, body = body, onDone = onDone,
            timeoutMs = timeoutMs }
    end
    -- answer the oldest request; returns it so tests can check what was sent
    -- answer the oldest request to this path
    function t:answerPath(path, status, body)
        for i, r in ipairs(self.pending) do
            if r.path == path then
                table.remove(self.pending, i)
                r.onDone(status, body)
                return r
            end
        end
        error("no request to " .. path)
    end
    function t:answer(status, body, err)
        local r = table.remove(self.pending, 1)
        assert(r, "no request to answer")
        r.onDone(status, body, err)
        return r
    end
    return t
end

-- the "JSON" is the Lua tables themselves
local codec = { encode = function(v) return v end, decode = function(v) return v end }

local function memoryStore(initial)
    local s = { data = initial }
    s.read = function() return s.data end
    s.write = function(d) s.data = d end
    return s
end

local config = { opponentTurnPollMs = 3000, yourTurnPollMs = 20000, lobbyPollMs = 20000,
    lichessLiveOpponentPollMs = 1500, lichessLiveYourTurnPollMs = 5000, lichessLinkPollMs = 3000,
    lichessHoldTimeoutMs = 55000, lichessBackoffMs = 60000 }

local function setup(storeData)
    local transport = fakeTransport()
    local api = OnlineApi.new(transport, codec)
    local now = 0
    local store = memoryStore(storeData)
    local games = OnlineGames.new(api, store, function() return now end, config)
    local events = {}
    games:setListener({
        inboxChanged = function() events[#events + 1] = "inbox" end,
        lobbyChanged = function() events[#events + 1] = "lobby" end,
        gameMoves = function(_, moves) events[#events + 1] = "moves " .. table.concat(moves, " ") end,
        gameReset = function(_, moves) events[#events + 1] = "reset " .. table.concat(moves, " ") end,
        gameStatus = function(view) events[#events + 1] = "status " .. view.status end,
        gameClock = function(view) events[#events + 1] = ("clock %d %d"):format(view.clock.white, view.clock.black) end,
        lichessChanged = function() events[#events + 1] = "lichess" end,
        lichessGameStarted = function(id) events[#events + 1] = "started " .. id end,
        lichessSeekPosted = function() events[#events + 1] = "seek posted" end,
        error = function(err) events[#events + 1] = "error " .. err.kind end,
    })
    local env = { transport = transport, games = games, store = store, events = events }
    function env.advance(ms) now = now + ms end
    function env.clearEvents() for i = #events, 1, -1 do events[i] = nil end end
    return env
end

local function view(fields)
    local v = { id = "g1", code = "ABCD", visibility = "open", status = "active", myColor = "white",
        opponent = "bob", yourTurn = true, ply = 0, updatedAt = 1 }
    for k, val in pairs(fields or {}) do v[k] = val end
    return v
end

local function registered()
    return { identity = { id = "p1", name = "alice", token = "tok" } }
end

-- ---------- API errors

do
    local env = setup()
    local result, err
    env.games.api:lobby(function(r, e) result, err = r, e end)
    env.transport:answer(nil, "", "timed out")
    eq(result, nil, "offline: no result")
    eq(err.kind, "offline", "no response is offline")

    env.games.api:lobby(function(r, e) result, err = r, e end)
    env.transport:answer(nil, "", "denied")
    eq(err.kind, "denied", "refused network access")

    env.games.api:move("g1", 0, "e2e4", function(r, e) result, err = r, e end)
    env.transport:answer(409, { error = "stale_ply", message = "reload", game = { id = "g1" } })
    eq(err.kind, "conflict", "409 is a conflict")
    eq(err.code, "stale_ply", "conflict code")
    eq(err.game.id, "g1", "conflict carries the game")

    env.games.api:move("g1", 0, "e2e5", function(r, e) result, err = r, e end)
    env.transport:answer(400, { error = "illegal_move", message = "no" })
    eq(err.kind, "rejected", "400 is rejected")

    env.games.api:lobby(function(r, e) result, err = r, e end)
    env.transport:answer(500, "not json")
    eq(err.kind, "server", "500 is a server error")
end

-- ---------- registering

do
    local env = setup()
    eq(env.games:isRegistered(), false, "starts unregistered")
    local called, regErr = false, nil
    env.games:register("alice", function(e) called, regErr = true, e end)
    local r = env.transport:answer(201, { id = "p1", name = "alice", token = "tok" })
    eq(r.path, "/players", "register path")
    eq(r.body.name, "alice", "register sends the name")
    eq(called, true, "register calls back")
    eq(regErr, nil, "register succeeded")
    eq(env.games:isRegistered(), true, "registered")
    eq(env.store.data.identity.token, "tok", "token saved")

    -- the next request carries the token
    env.games:refreshInbox()
    eq(env.transport.pending[1].headers.Authorization, "Bearer tok", "token sent")

    -- a restart loads the saved identity
    local again = setup(env.store.data)
    eq(again.games:playerName(), "alice", "identity loaded")

    -- the server not knowing the token forgets it
    env.transport:answer(401, { error = "unauthorized", message = "unknown token" })
    eq(env.games:isRegistered(), false, "unknown token: unregistered")
    eq(env.store.data.identity, nil, "unknown token: identity removed from disk")
end

-- ---------- lobby polling

do
    local env = setup(registered())
    env.games:update()
    eq(#env.transport.pending, 0, "off: no polling")

    env.games:setMode("lobby")
    env.games:update()
    eq(#env.transport.pending, 2, "lobby: asks for my games and open games")
    eq(env.transport.pending[1].path, "/games", "my games first")
    eq(env.transport.pending[2].path, "/lobby", "then open games")
    env.games:update()
    eq(#env.transport.pending, 2, "no second request while one is waiting")

    env.transport:answer(200, { games = { view({ yourTurn = true }), view({ id = "g2", yourTurn = false }) } })
    env.transport:answer(200, { games = { { id = "g3", creator = "carol", yourColor = "black" } } })
    eq(env.games:yourTurnCount(), 1, "one game waiting on me")
    eq(#env.games.lobbyGames, 1, "one open game")
    eq(env.events[1], "inbox", "inbox event")
    eq(env.events[2], "lobby", "lobby event")

    env.advance(10000)
    env.games:update()
    eq(#env.transport.pending, 0, "not again before the interval")
    env.advance(10000)
    env.games:update()
    eq(#env.transport.pending, 2, "again after the interval")
end

-- ---------- playing a game

do
    local env = setup(registered())
    env.games.inbox = { view({ id = "g1" }) }
    env.games:openGame("g1")
    local r = env.transport:answer(200, view({ since = 0, moves = { "e2e4", "e7e5" }, ply = 2 }))
    eq(r.path, "/games/g1?since=0", "opening asks for the whole game")
    eq(env.events[1], "reset e2e4 e7e5", "opening redraws the game")
    eq(#env.games:activeGame().moves, 2, "two moves")
    env.clearEvents()

    -- my move: sent with the ply it was played at
    env.games:submitMove("g1f3")
    eq(env.games:hasPendingMove(), true, "move waiting for the server")
    r = env.transport:answer(200, view({ since = 2, moves = { "g1f3" }, ply = 3, yourTurn = false }))
    eq(r.path, "/games/g1/moves", "move path")
    eq(r.body.ply, 2, "move ply")
    eq(r.body.uci, "g1f3", "move uci")
    eq(env.games:hasPendingMove(), false, "move delivered")
    eq(env.events[1], "status active", "delivered: status refreshed")
    eq(env.events[2], nil, "and nothing else")
    eq(#env.games:activeGame().moves, 3, "our move isn't added twice")
    env.clearEvents()

    -- the opponent's turn: polled every few seconds, from our last move
    env.advance(3000)
    env.games:update()
    r = env.transport:answer(200, view({ since = 3, moves = {}, ply = 3, yourTurn = false }))
    eq(r.path, "/games/g1?since=3", "polls for moves after ours")
    eq(#env.events, 0, "nothing new")

    env.advance(3000)
    env.games:update()
    env.transport:answer(200, view({ since = 3, moves = { "b8c6" }, ply = 4, yourTurn = true }))
    eq(env.events[1], "moves b8c6", "the opponent's move arrives")
    eq(#env.games:activeGame().moves, 4, "four moves")
    env.clearEvents()

    -- my turn: polled slowly
    env.advance(3000)
    env.games:update()
    eq(#env.transport.pending, 0, "my turn: no fast polling")
    env.advance(20000)
    env.games:update()
    eq(#env.transport.pending, 1, "my turn: slow polling")
    env.transport:answer(200, view({ since = 4, moves = {}, ply = 4, status = "finished", result = "white", reason = "resign" }))
    eq(env.events[1], "status finished", "opponent resigned")
    env.advance(60000)
    env.games:update()
    eq(#env.transport.pending, 0, "finished: no polling")

    -- saved to disk for next time
    eq(#env.store.data.games.g1.moves, 4, "moves cached")
end

-- ---------- a move sent while offline is retried

do
    local env = setup(registered())
    env.games:openGame("g1")
    env.transport:answer(200, view({ since = 0, moves = {}, ply = 0 }))
    env.clearEvents()

    env.games:submitMove("e2e4")
    env.transport:answer(nil, "", "no response")
    eq(env.events[1], "error offline", "offline reported")
    eq(env.games:hasPendingMove(), true, "move kept")
    eq(env.store.data.pendingMove.uci, "e2e4", "pending move saved")

    env.advance(1000)
    env.games:update()
    eq(#env.transport.pending, 0, "waits before retrying")
    env.advance(3000)
    env.games:update()
    eq(#env.transport.pending, 1, "retries")
    eq(env.transport.pending[1].path, "/games/g1/moves", "retries the move, doesn't poll")
    env.transport:answer(200, view({ since = 0, moves = { "e2e4" }, ply = 1, yourTurn = false }))
    eq(env.games:hasPendingMove(), false, "delivered")
end

-- ---------- a conflict shows the game as the server has it

do
    local env = setup(registered())
    env.games:openGame("g1")
    env.transport:answer(200, view({ since = 0, moves = { "e2e4" }, ply = 1, myColor = "black" }))
    env.clearEvents()

    env.games:submitMove("e7e5")
    env.transport:answer(409, { error = "game_not_active", message = "over",
        game = view({ since = 0, moves = { "e2e4" }, ply = 1, status = "finished", myColor = "black" }) })
    eq(env.events[1], "reset e2e4", "redrawn from the server's moves")
    eq(env.events[2], "error conflict", "conflict reported")
    eq(#env.games:activeGame().moves, 1, "our move taken back")
    eq(env.games:hasPendingMove(), false, "not retried")
end

-- ---------- moves that don't match ours: start over from the whole game

do
    local env = setup(registered())
    env.games:openGame("g1")
    env.transport:answer(200, view({ since = 0, moves = { "e2e4", "e7e5" }, ply = 2, yourTurn = false }))
    env.clearEvents()
    env.games:refreshGame()
    env.transport:answer(200, view({ since = 1, moves = { "c7c5", "g1f3" }, ply = 3 }))
    eq(#env.transport.pending, 1, "asks for the whole game")
    eq(env.transport.pending[1].path, "/games/g1?since=0", "since 0")
    env.transport:answer(200, view({ since = 0, moves = { "e2e4", "c7c5", "g1f3" }, ply = 3 }))
    eq(env.events[#env.events], "reset e2e4 c7c5 g1f3", "redrawn")
end

-- ---------- creating, joining, cancelling

do
    local env = setup(registered())
    local created
    env.games:createGame("black", "private", function(v) created = v end)
    local r = env.transport:answer(201, view({ id = "g9", status = "waiting", myColor = "black", opponent = nil }))
    eq(r.body.color, "black", "color sent")
    eq(r.body.visibility, "private", "visibility sent")
    eq(created.id, "g9", "created")
    eq(env.games.inbox[1].id, "g9", "in my games")

    env.games:cancelGame("g9", function() end)
    r = env.transport:answer(200, { ok = true })
    eq(r.path, "/games/g9/cancel", "cancel path")
    eq(#env.games.inbox, 0, "removed from my games")

    local joined
    env.games:joinByCode("abcd", function(v) joined = v end)
    r = env.transport:answer(200, view({ id = "g5", since = 0, moves = {} }))
    eq(r.path, "/games/join", "join by code path")
    eq(r.body.code, "abcd", "code sent")
    eq(joined.id, "g5", "joined")
end

-- ---------- Lichess: linking

do
    local env = setup(registered())
    env.games:setMode("lobby")
    env.games:update()
    eq(#env.transport.pending, 2, "not linked yet: no Lichess polling")
    env.transport:answer(200, { games = {} })
    env.transport:answer(200, { games = {} })

    -- the Lichess tab asks once
    env.games:refreshLichess()
    env.transport:answer(403, { error = "lichess_unlinked", message = "link first" })
    eq(env.games:lichessLinked(), false, "not linked")

    local link
    env.games:startLichessLink(function(l) link = l end)
    local r = env.transport:answer(200, { code = "WXYZ", url = "https://srv/l/WXYZ", expiresAt = 1 })
    eq(r.path, "/lichess/link", "link path")
    eq(link.code, "WXYZ", "the code")
    eq(env.games.lichess.link.code, "WXYZ", "linking in progress")

    -- the lobby asks every few seconds whether the phone has approved
    env.advance(3000)
    env.games:update()
    local asked
    for _, p in ipairs(env.transport.pending) do
        if p.path == "/lichess/me" then asked = p end
    end
    eq(asked ~= nil, true, "asks if linked")
    for i = #env.transport.pending, 1, -1 do
        local p = env.transport.pending[i]
        if p.path == "/lichess/me" then
            table.remove(env.transport.pending, i)
            p.onDone(200, { linked = true, username = "Tester" })
        end
    end
    eq(env.games:lichessLinked(), true, "linked")
    eq(env.games.lichess.username, "Tester", "username")
    eq(env.games.lichess.link, nil, "done linking")
    eq(env.store.data.lichess.username, "Tester", "remembered")
end

-- ---------- Lichess: games, live clocks, rate limits

do
    local data = registered()
    data.lichess = { linked = true, username = "Tester", games = {} }
    local env = setup(data)
    env.games:setMode("lobby")
    env.games:update()
    local paths = {}
    for _, p in ipairs(env.transport.pending) do paths[#paths + 1] = p.path end
    eq(table.concat(paths, " "), "/games /lobby /lichess/games", "a linked account is polled with the lobby")
    env.transport:answer(200, { games = {} })
    env.transport:answer(200, { games = {} })
    env.transport:answer(200, { username = "Tester", games = { view({ id = "li_AbCd1234", source = "lichess" }) },
        challenges = { { id = "Chal0001", direction = "in", opponent = "dave", speed = "rapid", timeControl = "10+0" } } })
    eq(#env.games.lichess.games, 1, "a Lichess game")
    eq(#env.games.inbox, 0, "kept apart from our games")
    eq(#env.games.lichess.challenges, 1, "a challenge")

    -- a live game: its own endpoints, quicker polling, clocks every poll
    env.clearEvents()
    env.games:openGame("li_AbCd1234")
    local r = env.transport:answer(200, view({ id = "li_AbCd1234", since = 0, moves = { "e2e4" }, ply = 1, yourTurn = false,
        myColor = "black", clock = { white = 600000, black = 600000, increment = 0 } }))
    eq(r.path, "/lichess/games/li_AbCd1234?since=0", "Lichess game path")
    eq(env.events[#env.events], "clock 600000 600000", "clock reported")
    eq(env.games:gamePollInterval(), 1500, "live opponent's turn: 1.5 s")
    env.advance(1500)
    env.games:update()
    r = env.transport:answer(200, view({ id = "li_AbCd1234", since = 1, moves = {}, ply = 1, yourTurn = false,
        myColor = "black", clock = { white = 598500, black = 600000, increment = 0 } }))
    eq(env.events[#env.events], "clock 598500 600000", "clock synced on every poll, even without news")

    -- Lichess says slow down: wait a minute
    env.advance(1500)
    env.games:update()
    env.transport:answer(429, { error = "lichess_rate_limited", message = "slow", retryAfter = 60 })
    env.advance(30000)
    env.games:update()
    eq(#env.transport.pending, 0, "waits after a 429")
    env.advance(31000)
    env.games:update()
    eq(#env.transport.pending, 1, "then asks again")
    env.transport:answer(200, view({ id = "li_AbCd1234", since = 1, moves = {}, ply = 1, yourTurn = false,
        myColor = "black", clock = { white = 500000, black = 600000, increment = 0 } }))

    -- moves and resigning use the Lichess paths too
    env.games:submitMove("e7e5")
    r = env.transport:answer(200, view({ id = "li_AbCd1234", since = 1, moves = { "e7e5" }, ply = 2, yourTurn = false, myColor = "black" }))
    eq(r.path, "/lichess/games/li_AbCd1234/moves", "Lichess move path")
    env.games:abort()
    r = env.transport:answer(200, view({ id = "li_AbCd1234", status = "finished", reason = "aborted", ply = 2, myColor = "black" }))
    eq(r.path, "/lichess/games/li_AbCd1234/abort", "abort path")

    -- an unlinked token on the server: back to "link your account"
    env.games:refreshLichess()
    env.transport:answer(403, { error = "lichess_unlinked", message = "link again" })
    eq(env.games:lichessLinked(), false, "unlinked")
    eq(#env.games.lichess.games, 0, "games forgotten")
end

-- ---------- Lichess: seeking and challenges

do
    local data = registered()
    data.lichess = { linked = true, username = "Tester", games = {} }
    local env = setup(data)
    env.games:setMode("lobby")
    env.games:update()
    for _ = 1, 3 do env.transport:answer(200, { games = {}, challenges = {}, username = "Tester" }) end
    env.clearEvents()

    -- a live seek is asked again until someone takes it
    env.games:startSeek({ minutes = 10, increment = 0, rated = true })
    env.games:update()
    local r = env.transport:answer(200, { matched = false })
    eq(r.path, "/lichess/seek", "seek path")
    eq(r.body.minutes, 10, "seek minutes")
    eq(r.timeoutMs, 55000, "the server holds it open: a long timeout")
    env.games:update()
    r = env.transport:answer(200, { matched = true, gameId = "li_Seek0001" })
    eq(env.games:seeking(), nil, "done seeking")
    local started = false
    for _, e in ipairs(env.events) do if e == "started li_Seek0001" then started = true end end
    eq(started, true, "the game starts")
    env.games:update()
    -- (a matched seek refreshes the Lichess list, but asks no more)
    env.transport:answerPath("/lichess/games", 200, { games = {}, challenges = {}, username = "Tester" })
    eq(#env.transport.pending, 0, "no more seeks")

    -- correspondence seeks wait on Lichess
    env.clearEvents()
    env.games:startSeek({ days = 3 })
    env.games:update()
    env.transport:answerPath("/lichess/seek", 200, { matched = false, correspondence = true, seekId = "s1" })
    eq(env.games:seeking(), nil, "posted, not repeated")
    eq(env.events[2], "seek posted", "seek posted")

    -- cancelling stops the repeats
    env.games:startSeek({ minutes = 15, increment = 10 })
    env.games:update()
    env.games:cancelSeek()
    env.transport:answer(200, { matched = false })
    env.games:update()
    eq(#env.transport.pending, 0, "cancelled")

    -- challenges
    local result
    env.games:challengeLichess({ username = "friend", minutes = 5, increment = 3 }, function(res) result = res end)
    r = env.transport:answer(200, { status = "accepted", gameId = "li_Chal0001" })
    eq(r.path, "/lichess/challenge", "challenge path")
    eq(result.status, "accepted", "accepted")
    env.games.lichess.challenges = { { id = "Chal0009", direction = "in", opponent = "dave", speed = "rapid",
        timeControl = "10+0", rated = false, color = "random" } }
    env.games:lichessChallengeAction("Chal0009", "accept", function(res) result = res end)
    r = env.transport:answer(200, { ok = true, gameId = "li_Chal0009" })
    eq(r.path, "/lichess/challenges/Chal0009/accept", "accept path")
    eq(#env.games.lichess.challenges, 0, "challenge answered")
end

-- ---------- who else is online (with "my games")

do
    local env = setup(registered())
    eq(env.games.activity, nil, "nothing known at first")
    env.games:refreshInbox()
    env.transport:answer(200, { games = {}, activity = { online = 3, looking = 1 } })
    eq(env.games.activity.online, 3, "online count kept")
    eq(OnlineGames.activityText(env.games.activity), "3 others online, 1 looking", "header text")
    -- an older server without counts leaves the last ones
    env.games:refreshInbox()
    env.transport:answer(200, { games = {} })
    eq(env.games.activity.online, 3, "kept when the server sends none")

    eq(OnlineGames.activityText(nil), nil, "no text before the server says")
    eq(OnlineGames.activityText({ online = 0, looking = 0 }), "No one else online", "nobody")
    eq(OnlineGames.activityText({ online = 1, looking = 0 }), "1 other online", "one")
    eq(OnlineGames.activityText({ online = 2 }), "2 others online", "lobby off: no looking count")
end

-- ---------- bug reports: sent as already-encoded JSON, with a long timeout

do
    local transport = fakeTransport()
    local api = OnlineApi.new(transport, {
        encode = function() error("the report is already encoded") end,
        decode = function(v) return v end,
    })
    api:setToken("tok")
    local code, failure
    api:sendReport('{"description":"x"}', function(res, err)
        code = res and res.code
        failure = err
    end)
    local r = transport:answer(200, { id = "r1", code = "K7QF" })
    eq(r.method, "POST", "report method")
    eq(r.path, "/reports", "report path")
    eq(r.body, '{"description":"x"}', "report body sent as is")
    eq(r.headers["Content-Type"], "application/json", "report content type")
    eq(r.headers["Authorization"], nil, "report sent without the token")
    eq(r.timeoutMs > 20000, true, "report gets a long timeout")
    eq(code, "K7QF", "report code")

    api:sendReport("{}", function(res, err) failure = err end)
    transport:answer(nil, "", "timed out")
    eq(failure and failure.kind, "offline", "report offline")
end

print(("%d checks, %d failures"):format(checks, failures))
if failures > 0 then os.exit(1) end ---@diagnostic disable-line: undefined-global

-- Tests for src/online/LichessBot.lua (plain Lua 5.4, run from the repo root):
--
--   tests/run_unit_tests.sh   (or: lua tests/unit/LichessBot_test.lua)
--
-- A fake API answers like the server (server/src/lichess.ts) and a fake
-- engine thinks for a set number of frames.

dofile("src/online/LichessBot.lua")

local failures, checks = 0, 0
local function eq(actual, expected, name)
    checks = checks + 1
    if actual ~= expected then
        failures = failures + 1
        print(("FAIL %s: got %s, expected %s"):format(name, tostring(actual), tostring(expected)))
    end
end

-- ---------- fakes

-- calls wait in `pending` until the test answers them
local function fakeApi()
    local api = { pending = {}, sent = {} }
    local function record(name, args, callback)
        api.sent[#api.sent + 1] = name
        api.pending[#api.pending + 1] = { name = name, args = args, callback = callback }
    end
    function api:lichessGames(cb) record("games", {}, cb) end
    function api:lichessBots(perf, cb) record("bots", { perf = perf }, cb) end
    function api:lichessChallenge(params, _, cb) record("challenge", params, cb) end
    function api:lichessChallengeAction(id, action, cb) record("challenge " .. action, { id = id }, cb) end
    function api:getGame(id, since, cb) record("game", { id = id, since = since }, cb) end
    function api:move(id, ply, uci, cb) record("move", { id = id, ply = ply, uci = uci }, cb) end
    -- answer the oldest call with this name
    function api:answer(name, result, err)
        for i, p in ipairs(self.pending) do
            if p.name == name then
                table.remove(self.pending, i)
                p.callback(result, err)
                return p.args
            end
        end
        error("no pending call " .. name)
    end
    return api
end

local function setup(options)
    options = options or {}
    local minutes, increment = options.minutes or 10, options.increment or 5
    local env = { now = 0, lines = {}, searches = 0, newGames = 0, thinkFrames = 0 }
    env.api = fakeApi()
    env.engine = {
        newGame = function() env.newGames = env.newGames + 1 end,
        start = function(moves)
            env.searches = env.searches + 1
            env.searchMoves = table.concat(moves, " ")
            env.thinkFrames = 2
            return true
        end,
        step = function()
            env.thinkFrames = env.thinkFrames - 1
            if env.thinkFrames > 0 then return false end
            return { move = "g8f6", depth = 7, nodes = 1503, ms = 900 }
        end,
    }
    env.bot = LichessBot.new({
        api = env.api,
        engine = env.engine,
        bookMove = options.bookMove or function() return nil end,
        clock = function() return env.now end,
        log = function(line) env.lines[#env.lines + 1] = line end,
        level = { key = "level 4", depth = 64, nodes = 1500, seconds = 5, rating = 1675, margin = 70,
            title = "Club player", search = "searches 1,500 positions a move" },
        minutes = minutes, increment = increment,
        random = function() return 1 end,
    })
    env.bot:start()
    return env
end

local function view(fields)
    local v = { id = "li_AbCd1234", status = "active", myColor = "black", opponent = "Some Bot",
        opponentRating = 1720, yourTurn = false, moves = {} }
    for k, val in pairs(fields or {}) do v[k] = val end
    return v
end

-- ---------- tests

do -- with nothing going on it challenges a bot near its rating
    local env = setup()
    env.bot:update()
    env.api:answer("games", { games = {}, challenges = {} })
    eq(env.api.sent[2], "bots", "asks for bots")
    env.api:answer("bots", { me = { rating = 1700 }, bots = {
        { username = "FarAway", rating = 2600 },
        { username = "Close", rating = 1760 },
    } })
    local params = env.api:answer("challenge", { status = "declined", reason = "later" })
    eq(params.username, "Close", "challenges the bot near its rating")
    eq(params.minutes, 10, "minutes")
    eq(params.increment, 5, "increment")
    eq(params.rated, true, "rated")
    eq(params.holdSeconds, 15, "a short hold")
    -- doesn't ask again straight away
    env.now = 6000
    env.bot:update()
    env.api:answer("games", { games = {}, challenges = {} })
    eq(#env.api.pending, 0, "waits before the next challenge")
    env.now = 31000
    env.bot:update()
    env.api:answer("games", { games = {}, challenges = {} })
    env.api:answer("bots", { me = { rating = 1700 }, bots = { { username = "Close", rating = 1760 } } })
    eq(#env.api.pending, 0, "doesn't ask the same bot again within the hour")
end

do -- while its own rating is provisional it aims at the level's rating
    local env = setup()
    env.bot:update()
    env.api:answer("games", { games = {}, challenges = {} })
    env.api:answer("bots", { me = { rating = 3000, provisional = true }, bots = {
        { username = "Strong", rating = 2950 },
        { username = "Club", rating = 1690 },
    } })
    eq(env.api:answer("challenge", { status = "declined" }).username, "Club", "near the level's rating")
end

do -- a bot that won't play this clock isn't asked again that day; declines are counted by reason
    local env = setup({ minutes = 3, increment = 2 })
    eq(env.bot.speed, "blitz", "3+2 is blitz")
    env.bot:update()
    env.api:answer("games", { games = {}, challenges = {} })
    eq(env.api:answer("bots", { me = { rating = 1700 }, bots = { { username = "Picky", rating = 1700 } } }).perf,
        "blitz", "blitz ratings")
    env.api:answer("challenge", { status = "declined", reason = "timeControl" })
    eq(env.bot.declines.timeControl, 1, "counted")
    eq(env.bot.status, "Picky declined: timeControl", "says why")
    env.now = 2 * 60 * 60 * 1000
    env.bot:update()
    env.api:answer("games", { games = {}, challenges = {} })
    env.api:answer("bots", { me = { rating = 1700 }, bots = { { username = "Picky", rating = 1700 } } })
    eq(#env.api.pending, 0, "not asked again after two hours")
end

do -- a bot Lichess won't let us challenge today isn't asked again that day
    local env = setup()
    env.bot:update()
    env.api:answer("games", { games = {}, challenges = {} })
    env.api:answer("bots", { me = { rating = 1700 }, bots = { { username = "Busy", rating = 1700 } } })
    env.api:answer("challenge", nil, { kind = "rejected", code = "lichess_rejected",
        message = "Busy played 100 games against other bots today" })
    eq(env.bot.declines.lichess_rejected, 1, "counted")
    env.now = 2 * 60 * 60 * 1000
    env.bot:update()
    env.api:answer("games", { games = {}, challenges = {} })
    env.api:answer("bots", { me = { rating = 1700 }, bots = { { username = "Busy", rating = 1700 } } })
    eq(#env.api.pending, 0, "not asked again")
end

do -- a blitz bot accepts blitz challenges and slower; a rapid one declines blitz
    local env = setup({ minutes = 3, increment = 2 })
    env.bot:update()
    env.api:answer("games", { games = {}, challenges = {
        { id = "c0", direction = "in", opponent = "Quick", speed = "blitz" } } })
    eq(env.api:answer("challenge accept", { ok = true }).id, "c0", "blitz bot accepts blitz")
end

do -- accepts rapid challenges, declines blitz
    local env = setup()
    env.bot:update()
    env.api:answer("games", { games = {}, challenges = {
        { id = "c1", direction = "in", opponent = "Fast", speed = "blitz" } } })
    env.api:answer("challenge decline", { ok = true })
    env.bot:update()
    env.api:answer("games", { games = {}, challenges = {
        { id = "c2", direction = "in", opponent = "Slow", speed = "rapid" } } })
    eq(env.api:answer("challenge accept", { ok = true }).id, "c2", "accepts rapid")
end

do -- plays a game: engine moves are logged with their position, then the result
    local env = setup()
    env.bot:update()
    env.api:answer("games", { games = { view() }, challenges = {} })
    eq(env.newGames, 1, "clears the engine's hash for a new game")
    eq(env.lines[1], "G li_AbCd1234 4 64 1500 5000 black Some_Bot 1720", "logs the game")
    env.bot:update()
    env.api:answer("game", view({ yourTurn = true, moves = { "e2e4" } }))
    eq(env.searchMoves, "e2e4", "searches the position")
    env.bot:update()
    eq(#env.api.pending, 0, "still thinking")
    env.bot:update()
    eq(env.lines[2], "M li_AbCd1234 1 g8f6 7 1503 900 e2e4", "logs the move")
    local sent = env.api:answer("move", view({ moves = { "e2e4", "g8f6" } }))
    eq(sent.uci .. "@" .. sent.ply, "g8f6@1", "sends the move")
    env.now = 2000
    env.bot:update()
    env.api:answer("game", view({ status = "finished", result = "black", reason = "resign", moves = { "e2e4", "g8f6", "d2d4" } }))
    eq(env.lines[3], "R li_AbCd1234 black resign 3", "logs the result")
    eq(env.bot.score.win, 1, "counts the win")
    eq(env.bot:isPlaying(), false, "back to finding games")
end

do -- book moves are played without searching
    local env = setup({ bookMove = function(moves) return #moves == 1 and "e7e5" or nil end })
    env.bot:update()
    env.api:answer("games", { games = { view() }, challenges = {} })
    env.bot:update()
    env.api:answer("game", view({ yourTurn = true, moves = { "e2e4" } }))
    eq(env.searches, 0, "no search")
    eq(env.lines[2], "B li_AbCd1234 1 e7e5", "logs the book move")
    eq(env.api:answer("move", view()).uci, "e7e5", "sends it")
end

do -- a stale move: plays on from the game the server sent
    local env = setup()
    env.bot:update()
    env.api:answer("games", { games = { view() }, challenges = {} })
    env.bot:update()
    env.api:answer("game", view({ yourTurn = true, moves = { "e2e4" } }))
    env.bot:update()
    env.bot:update()
    env.api:answer("move", nil, { kind = "conflict", game = view({ status = "finished", result = "white",
        reason = "timeout", moves = { "e2e4" } }) })
    eq(env.bot.score.loss, 1, "the game ended first")
end

do -- failures are logged, and it tries again
    local env = setup()
    env.bot:update()
    env.api:answer("games", { games = { view() }, challenges = {} })
    env.bot:update()
    env.api:answer("game", nil, { kind = "rejected", code = "lichess_rate_limited", message = "slow down", retryAfter = 60 })
    eq(env.lines[2], "E li_AbCd1234 Reading the game: rejected lichess_rate_limited slow down", "logged")
    env.now = 30000
    env.bot:update()
    eq(#env.api.pending, 0, "waits while Lichess asks")
    env.now = 61000
    env.bot:update()
    eq(env.api.sent[#env.api.sent], "game", "then asks again")
end

do -- stopping finishes the game first, then plays no more
    local env = setup()
    env.bot:update()
    env.api:answer("games", { games = { view() }, challenges = {} })
    env.bot:stop()
    eq(env.bot:isPlaying(), true, "still playing")
    env.bot:update()
    env.api:answer("game", view({ status = "finished", result = "draw", reason = "stalemate" }))
    env.now = 10000
    env.bot:update()
    eq(#env.api.pending, 0, "no new games")
    eq(env.bot.status, "Stopped", "stopped")
end

print(("%d checks, %d failed"):format(checks, failures))
if failures > 0 then os.exit(1) end

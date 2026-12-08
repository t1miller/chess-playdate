-- Online play over real HTTP (see tests/net/main.lua): HttpTransport,
-- OnlineApi and OnlineGames against the local server, with the bot as the
-- opponent.

import 'online/OnlineConfig'
import 'online/HttpTransport'
import 'online/OnlineApi'
import 'online/OnlineGames'
import 'engine/numbfish/Numbfish'
import 'engine/numbfish/NumbfishGame'

import 'debug/BugReport'

local OUR_MOVES <const> = 15

SimTest.add("net: sends a bug report over HTTP", function()
    local transport = HttpTransport.new(OnlineConfig.localServer)
    GameLoop.addUpdater(function() transport:update() end)
    local api = OnlineApi.new(transport, { encode = json.encode, decode = json.decode })

    playdate.datastore.write({ lines = { "10:00:00.000 a line from the net test" } }, "debuglog")
    playdate.datastore.write({ identity = { id = "p1", name = "nettest", token = "never-sent" } }, "online")
    local report, body = BugReport.build(playdate.datastore.read, json.encode,
        { version = playdate.metadata.version, mode = "net test" }, "Sent by tests/net/Net_simtest.lua")
    SimTest.expectEq(report.files.online.identity.token, nil, "no token")
    SimTest.expect(body:find("never-sent", 1, true) == nil, "token not in the body")

    local done, result, err = false, nil, nil
    api:sendReport(body, function(r, e) done, result, err = true, r, e end)
    SimTest.waitUntil(function() return done end, 30, "the server")
    SimTest.expect(result ~= nil and type(result.code) == "string" and #result.code == 4,
        "got a report code (" .. tostring(err and (err.kind .. ": " .. err.message)) .. ")")
    SimTest.print("report code " .. tostring(result and result.code))
    playdate.datastore.delete("online")
end)

SimTest.add("net: joins the bot's game and plays it over HTTP", function()
    local transport = HttpTransport.new(OnlineConfig.localServer)
    GameLoop.addUpdater(function() transport:update() end)
    local api = OnlineApi.new(transport, { encode = json.encode, decode = json.decode })

    -- one request, waited for
    local function call(start)
        local done, result, err = false, nil, nil
        start(function(r, e) done, result, err = true, r, e end)
        SimTest.waitUntil(function() return done end, 30, "the server")
        return result, err
    end

    -- a new player, with a name the server accepts
    local me, err = call(function(cb) api:register("sim" .. math.random(1000, 9999), cb) end)
    SimTest.expect(me ~= nil, "registered (" .. tostring(err and (err.kind .. ": " .. err.message)) .. ")")
    assert(me)

    local saved = nil
    local store = { read = function() return saved end, write = function(d) saved = d end }
    local config = { opponentTurnPollMs = 500, yourTurnPollMs = 5000, lobbyPollMs = 5000 }
    local games = OnlineGames.new(api, store, playdate.getCurrentTimeMilliseconds, config)
    games.identity = { id = me.id, name = me.name, token = me.token }
    api:setToken(me.token)
    GameLoop.addUpdater(function() games:update() end)

    local lobbyErr = call(function(cb) games:refreshLobby(function(e) cb(true, e) end) end)
    SimTest.expect(#games.lobbyGames > 0, "the bot's open game is in the lobby (start `npm run bot -- --white`)")
    local view = call(function(cb) games:joinGame(games.lobbyGames[1].id, cb) end)
    SimTest.expect(view ~= nil and view.status == "active", "joined")
    assert(view)
    SimTest.print(("joined %s's game as %s"):format(view.opponent, view.myColor))

    local resets, errors = 0, {}
    games:setListener({
        gameReset = function() resets += 1 end,
        error = function(e, what) errors[#errors + 1] = what .. ": " .. e.kind .. " " .. (e.message or "") end,
    })
    local active = games:openGame(view.id)
    assert(active, "opened the game")
    SimTest.waitUntil(function() return resets > 0 end, 30, "the game to load")

    local played = 0
    while played < OUR_MOVES do
        SimTest.waitUntil(function()
            return active.view.status == "finished" or (active.view.yourTurn and not games:hasPendingMove())
        end, 60, "our turn")
        if active.view.status == "finished" then break end
        local rules = Numbfish.Game.new()
        for _, m in ipairs(active.moves) do
            assert(rules:play(m), "replaying " .. m)
        end
        local legal = rules:legalMoves()
        local uci = legal[math.random(#legal)]
        -- canonical form, with the promotion letter
        uci = rules:play(uci).uci
        games:submitMove(uci)
        played += 1
    end
    SimTest.waitUntil(function() return not games:hasPendingMove() end, 30, "the last move to arrive")

    -- what we have agrees with the server
    local full = call(function(cb) api:getGame(view.id, 0, cb) end)
    assert(full, "fetched the game")
    SimTest.expectEq(#full.moves >= #active.moves, true, "server has all our moves")
    for i, m in ipairs(active.moves) do
        SimTest.expectEq(full.moves[i], m, "move " .. i)
    end
    SimTest.print(("played %d moves, %d in the game; errors: %s"):format(played, #full.moves,
        #errors == 0 and "none" or table.concat(errors, "; ")))
    SimTest.expectEq(#errors, 0, "no errors")

    -- end the game so the bot stops
    if full.status == "active" then
        call(function(cb) api:resign(view.id, cb) end)
    end
end)

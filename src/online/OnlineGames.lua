-- OnlineGames: the player's online games, the lobby, and the game on screen.
--
-- The server has the real state; this keeps a copy (also saved to disk, so
-- the lobby opens at once and games can be looked at offline), asks the
-- server for news while a lobby or game is on screen, and sends moves,
-- retrying a move until the server has it.
--
-- What changed is reported through a listener with these optional
-- functions:
--   inboxChanged()                     my games list changed
--   lobbyChanged()                     open games list changed
--   gameMoves(view, newMoves)          the game on screen has new moves at its end
--   gameReset(view, moves)             the game on screen must be redrawn from these moves
--   gameStatus(view)                   e.g. the opponent joined, resigned or offered a draw
--   gameClock(view)                    a live Lichess game's clocks (view.clock), every poll
--   lichessChanged()                   the Lichess link, games or challenges changed
--   lichessGameStarted(id)             a Lichess seek or challenge became a game
--   error(err, what)                   a request failed (OnlineError, a short description)
--
-- Plain Lua (no Playdate APIs): the API, storage and clock are passed in.

---@class GameView
---@field id string
---@field code string
---@field visibility "open"|"private"
---@field status "waiting"|"active"|"finished"
---@field myColor "white"|"black"
---@field opponent string?
---@field yourTurn boolean
---@field ply integer
---@field lastMove string?
---@field result "white"|"black"|"draw"|nil
---@field reason string?
---@field drawOffer "me"|"opponent"|nil
---@field updatedAt integer
---@field since integer? with moves: the ply the moves start after
---@field moves string[]? the moves after `since`
---@field source "lichess"? a Lichess game (id "li_...")
---@field speed string? Lichess: "correspondence", "rapid", "classical", ...
---@field rated boolean?
---@field opponentRating integer?
---@field clock {white: integer, black: integer, increment: integer}? live Lichess games: ms left as of the answer
---@field canAbort boolean? Lichess: can still be called off
---@field secondsLeft integer? Lichess list: time left on the clock

---@class LichessChallenge
---@field id string
---@field direction "in"|"out"
---@field opponent string
---@field opponentRating integer?
---@field speed string
---@field timeControl string e.g. "10+0", "3 days"
---@field rated boolean
---@field color string the colour the challenger asked for

---@class LichessState
---@field linked boolean? nil until the server has said
---@field username string?
---@field games GameView[]
---@field challenges LichessChallenge[]
---@field link {code: string, url: string, startedAt: integer}? a link the player is approving on their phone
---@field seeking table? the seek being repeated until someone takes it
---@field backoffUntil integer? Lichess asked us to slow down until then

---@class LobbyGame
---@field id string
---@field creator string
---@field yourColor "white"|"black"
---@field createdAt integer

-- other players around, from the server (with "my games")
---@class OnlineActivity
---@field online integer other players whose Playdate asked the server something in the last 2 minutes
---@field looking integer? of those, the ones with an open game waiting (nil when the lobby is off)

---@class OnlineIdentity
---@field id string
---@field name string
---@field token string

---@class ActiveGame
---@field id string
---@field view GameView
---@field moves string[] every move, in UCI

---@class OnlineStore
---@field read fun(): table?
---@field write fun(data: table)

---@class OnlineGames
---@field api OnlineApi
---@field store OnlineStore
---@field clock fun(): integer milliseconds
---@field config table OnlineConfig (poll intervals)
---@field listener table
---@field identity OnlineIdentity?
---@field inbox GameView[]
---@field lobbyGames LobbyGame[]
---@field activity OnlineActivity? from the last list of my games
---@field cachedGames table<string, {view: GameView, moves: string[]}>
---@field active ActiveGame?
---@field pendingMove {id: string, ply: integer, uci: string}?
---@field mode "off"|"lobby"|"game"
---@field busy table<string, boolean> requests in flight, by kind
---@field lastPoll table<string, integer> when each kind last asked the server
---@field lichess LichessState
OnlineGames = {}
OnlineGames.__index = OnlineGames

local MAX_CACHED_GAMES <const> = 12
-- a Lichess link code lasts this long on the server
local LINK_CODE_MS <const> = 10 * 60 * 1000

---@param api OnlineApi
---@param store OnlineStore
---@param clock fun(): integer
---@param config table
---@return OnlineGames
function OnlineGames.new(api, store, clock, config)
    local self = setmetatable({}, OnlineGames)
    self.api = api
    self.store = store
    self.clock = clock
    self.config = config
    self.listener = {}
    self.identity = nil
    self.inbox = {}
    self.lobbyGames = {}
    self.activity = nil
    self.cachedGames = {}
    self.active = nil
    self.pendingMove = nil
    self.mode = "off"
    self.busy = {}
    self.lastPoll = {}
    self.lichess = { linked = nil, username = nil, games = {}, challenges = {} }
    self:load()
    return self
end

-- ---------- saving

function OnlineGames:load()
    local data = self.store.read()
    if type(data) ~= "table" then return end
    if type(data.identity) == "table" and data.identity.token then
        self.identity = data.identity
        self.api:setToken(data.identity.token)
    end
    self.inbox = type(data.inbox) == "table" and data.inbox or {}
    self.cachedGames = type(data.games) == "table" and data.games or {}
    if type(data.pendingMove) == "table" then
        self.pendingMove = data.pendingMove
    end
    if type(data.lichess) == "table" then
        self.lichess.linked = data.lichess.linked
        self.lichess.username = data.lichess.username
        self.lichess.games = type(data.lichess.games) == "table" and data.lichess.games or {}
    end
end

function OnlineGames:save()
    -- keep only games still in the list, so the file doesn't grow forever
    local keep = {}
    local count = 0
    for _, list in ipairs({ self.inbox, self.lichess.games }) do
        for _, g in ipairs(list) do
            local cached = self.cachedGames[g.id]
            if cached and count < MAX_CACHED_GAMES then
                keep[g.id] = cached
                count = count + 1
            end
        end
    end
    if self.active and self.cachedGames[self.active.id] then
        keep[self.active.id] = self.cachedGames[self.active.id]
    end
    self.cachedGames = keep
    self.store.write({
        identity = self.identity,
        inbox = self.inbox,
        games = keep,
        pendingMove = self.pendingMove,
        lichess = { linked = self.lichess.linked, username = self.lichess.username, games = self.lichess.games },
    })
end

---@param name string
---@param ... any
function OnlineGames:notify(name, ...)
    local f = self.listener[name]
    if f then f(...) end
end

---@param listener table see the top of this file
function OnlineGames:setListener(listener)
    self.listener = listener or {}
end

-- ---------- the player

---@return boolean
function OnlineGames:isRegistered()
    return self.identity ~= nil
end

---@return string?
function OnlineGames:playerName()
    return self.identity and self.identity.name
end

---@param name string
---@param callback fun(err: OnlineError?)
function OnlineGames:register(name, callback)
    self.api:register(name, function(result, err)
        if result then
            self.identity = { id = result.id, name = result.name, token = result.token }
            self.api:setToken(result.token)
            self:save()
        end
        callback(err)
    end)
end

-- the server doesn't know our token (e.g. its database was reset): start
-- over with a new name
---@param err OnlineError?
---@param what string
function OnlineGames:failed(err, what)
    if err and err.code == "lichess_unlinked" then
        self.lichess.linked = false
        self.lichess.username = nil
        self.lichess.games = {}
        self.lichess.challenges = {}
        self.lichess.seeking = nil
        self:save()
        self:notify("lichessChanged")
    elseif err and err.code == "lichess_rate_limited" then
        self.lichess.backoffUntil = self.clock() + (err.retryAfter and err.retryAfter * 1000 or self.config.lichessBackoffMs)
    end
    if err and err.kind == "auth" then
        self.identity = nil
        self.api:setToken(nil)
        self.inbox = {}
        self.cachedGames = {}
        self.pendingMove = nil
        self:save()
    end
    self:notify("error", err, what)
end

-- ---------- what's on screen

-- "lobby" or "game" polls the server for that screen; "off" stops polling
---@param mode "off"|"lobby"|"game"
function OnlineGames:setMode(mode)
    if mode ~= self.mode then
        self.mode = mode
        -- ask right away on entering a screen
        self.lastPoll = {}
    end
end

-- ask the server again now (e.g. the game resumed after sleep)
function OnlineGames:pollSoon()
    self.lastPoll = {}
end

---@param kind string
---@param interval integer
---@return boolean
function OnlineGames:due(kind, interval)
    if self.busy[kind] then return false end
    local last = self.lastPoll[kind]
    return last == nil or self.clock() - last >= interval
end

-- call every frame
function OnlineGames:update()
    if self.identity == nil or self.mode == "off" then return end
    if self.pendingMove and not self.busy.move and self:due("move", self.config.opponentTurnPollMs) then
        self.lastPoll.move = self.clock()
        self:sendPendingMove()
    end
    local lichessOk = not self:lichessWaiting()
    if self.mode == "lobby" then
        if self:due("inbox", self.config.lobbyPollMs) then self:refreshInbox() end
        if self:due("lobby", self.config.lobbyPollMs) then self:refreshLobby() end
        if lichessOk then
            if self.lichess.link then
                if self:due("lichessMe", self.config.lichessLinkPollMs) then self:checkLichessLink() end
            elseif self.lichess.linked == true and self:due("lichess", self.config.lobbyPollMs) then
                self:refreshLichess()
            end
        end
    elseif self.mode == "game" and self.active then
        local interval = self:gamePollInterval()
        local isLichess = OnlineApi.isLichess(self.active.id)
        if interval and self.pendingMove == nil and (lichessOk or not isLichess) and self:due("game", interval) then
            self:refreshGame()
        end
    end
    if self.lichess.seeking and lichessOk and not self.busy.seek then
        self:sendSeek()
    end
end

-- Lichess asked us to slow down, and the time isn't up yet
---@return boolean
function OnlineGames:lichessWaiting()
    local until_ = self.lichess.backoffUntil
    return until_ ~= nil and self.clock() < until_
end

---@return integer? nil when there's nothing to wait for
function OnlineGames:gamePollInterval()
    local view = self.active and self.active.view
    if view == nil or view.status == "finished" then return nil end
    local live = view.clock ~= nil
    if view.status == "active" and view.yourTurn then
        return live and self.config.lichessLiveYourTurnPollMs or self.config.yourTurnPollMs
    end
    return live and self.config.lichessLiveOpponentPollMs or self.config.opponentTurnPollMs
end

-- ---------- lists

-- number of games waiting on the player, from the last list we have
---@return integer
function OnlineGames:yourTurnCount()
    local n = 0
    for _, g in ipairs(self.inbox) do
        if g.yourTurn then n = n + 1 end
    end
    return n
end

-- "3 others online, 1 looking": the lobby's header (nil before the server says)
---@param activity OnlineActivity?
---@return string?
function OnlineGames.activityText(activity)
    if activity == nil then return nil end
    local online = activity.online
    local text
    if online <= 0 then
        text = "No one else online"
    elseif online == 1 then
        text = "1 other online"
    else
        text = ("%d others online"):format(online)
    end
    local looking = activity.looking
    if looking and looking > 0 then
        text = text .. (", %d looking"):format(looking)
    end
    return text
end

---@param callback fun(err: OnlineError?)?
function OnlineGames:refreshInbox(callback)
    if self.busy.inbox then return end
    self.busy.inbox = true
    self.lastPoll.inbox = self.clock()
    self.api:myGames(function(result, err)
        self.busy.inbox = false
        if result then
            self.inbox = result.games or {}
            if type(result.activity) == "table" and type(result.activity.online) == "number" then
                self.activity = result.activity
            end
            self:save()
            self:notify("inboxChanged")
        else
            self:failed(err, "loading your games")
        end
        if callback then callback(err) end
    end)
end

---@param callback fun(err: OnlineError?)?
function OnlineGames:refreshLobby(callback)
    if self.busy.lobby then return end
    self.busy.lobby = true
    self.lastPoll.lobby = self.clock()
    self.api:lobby(function(result, err)
        self.busy.lobby = false
        if result then
            self.lobbyGames = result.games or {}
            self:notify("lobbyChanged")
        elseif err and err.kind == "rejected" and err.code == "not_found" then
            -- the server only allows games by code
            self.lobbyGames = {}
            self:notify("lobbyChanged")
        else
            self:failed(err, "loading open games")
        end
        if callback then callback(err) end
    end)
end

-- put a game view into the list (newest information wins)
---@param view GameView
function OnlineGames:updateInbox(view)
    local entry = {}
    for k, v in pairs(view) do
        if k ~= "moves" and k ~= "since" then entry[k] = v end
    end
    local list = OnlineApi.isLichess(view.id) and self.lichess.games or self.inbox
    for i, g in ipairs(list) do
        if g.id == view.id then
            list[i] = entry
            return
        end
    end
    table.insert(list, 1, entry)
end

-- ---------- starting games

---@param color "white"|"black"|"random"
---@param visibility "open"|"private"
---@param callback fun(view: GameView?, err: OnlineError?)
function OnlineGames:createGame(color, visibility, callback)
    self.api:createGame(color, visibility, function(view, err)
        if view then
            self:updateInbox(view)
            self.cachedGames[view.id] = { view = view, moves = {} }
            self:save()
            self:notify("inboxChanged")
        else
            self:failed(err, "creating a game")
        end
        callback(view, err)
    end)
end

---@param view GameView? a GameView with since = 0 and every move
---@param err OnlineError?
---@param callback fun(view: GameView?, err: OnlineError?)
function OnlineGames:joined(view, err, callback)
    if view then
        self:updateInbox(view)
        self.cachedGames[view.id] = { view = view, moves = view.moves or {} }
        self:save()
        self:notify("inboxChanged")
    else
        self:failed(err, "joining the game")
    end
    callback(view, err)
end

---@param code string
---@param callback fun(view: GameView?, err: OnlineError?)
function OnlineGames:joinByCode(code, callback)
    self.api:joinByCode(code, function(view, err) self:joined(view, err, callback) end)
end

---@param id string
---@param callback fun(view: GameView?, err: OnlineError?)
function OnlineGames:joinGame(id, callback)
    self.api:joinGame(id, function(view, err) self:joined(view, err, callback) end)
end

---@param id string
---@param callback fun(err: OnlineError?)
function OnlineGames:cancelGame(id, callback)
    self.api:cancel(id, function(result, err)
        if result then
            for i, g in ipairs(self.inbox) do
                if g.id == id then table.remove(self.inbox, i) break end
            end
            self.cachedGames[id] = nil
            self:save()
            self:notify("inboxChanged")
        else
            self:failed(err, "cancelling the game")
        end
        callback(err)
    end)
end

-- ---------- the game on screen

-- Show a game: returns what we have saved for it right away (nil if
-- nothing), then asks the server for the whole game (gameReset when it
-- arrives).
---@param id string
---@return ActiveGame?
function OnlineGames:openGame(id)
    local cached = self.cachedGames[id]
    local view = cached and cached.view
    if view == nil then
        for _, list in ipairs({ self.inbox, self.lichess.games }) do
            for _, g in ipairs(list) do
                if g.id == id then view = g end
            end
        end
    end
    self.active = { id = id, view = view or { id = id, status = "waiting", yourTurn = false, ply = 0 },
        moves = cached and cached.moves or {} }
    self:setMode("game")
    self:refreshGame(true)
    return self.active
end

function OnlineGames:closeGame()
    self.active = nil
    self:setMode("lobby")
end

---@return ActiveGame?
function OnlineGames:activeGame()
    return self.active
end

---@param full boolean? ask for every move (after opening the game, or a mix-up)
function OnlineGames:refreshGame(full)
    local active = self.active
    if active == nil or self.busy.game then return end
    self.busy.game = true
    self.lastPoll.game = self.clock()
    local since = full and 0 or #active.moves
    self.api:getGame(active.id, since, function(view, err)
        self.busy.game = false
        if self.active ~= active then return end -- another game is on screen now
        if view then
            self:applyServerGame(view, full)
        else
            self:failed(err, "loading the game")
        end
    end)
end

-- bring the game on screen up to date with what the server sent: a view
-- with the moves after view.since
---@param view GameView
---@param forceReset boolean?
function OnlineGames:applyServerGame(view, forceReset)
    local active = assert(self.active)
    local local_ = active.moves
    local since = view.since or 0
    local serverMoves = view.moves or {}
    local before = active.view
    view.moves, view.since = nil, nil
    active.view = view
    self:updateInbox(view)

    -- do the moves the server sent agree with ours?
    local agree = since <= #local_
    for i = 1, #serverMoves do
        local ours = local_[since + i]
        if ours ~= nil and ours ~= serverMoves[i] then agree = false end
    end
    -- the server can't know fewer moves than we do, except for a move of
    -- ours it hasn't got yet
    local serverCount = since + #serverMoves
    if serverCount < #local_ and not (self.pendingMove and serverCount == #local_ - 1) then
        agree = false
    end

    if forceReset or not agree then
        if since ~= 0 then
            -- we only have part of the game: ask for all of it
            self:refreshGame(true)
            return
        end
        active.moves = serverMoves
        self:cacheActive()
        self:notify("gameReset", view, active.moves)
        if view.clock then
            self:notify("gameClock", view)
        end
        return
    end

    local newMoves = {}
    for i = #local_ - since + 1, #serverMoves do
        newMoves[#newMoves + 1] = serverMoves[i]
        local_[#local_ + 1] = serverMoves[i]
    end
    self:cacheActive()
    if #newMoves > 0 then
        self:notify("gameMoves", view, newMoves)
    end
    if before == nil or before.status ~= view.status or before.drawOffer ~= view.drawOffer
        or before.opponent ~= view.opponent or #newMoves > 0 then
        self:notify("gameStatus", view)
    end
    if view.clock then
        self:notify("gameClock", view)
    end
end

function OnlineGames:cacheActive()
    local active = self.active
    if active == nil then return end
    self.cachedGames[active.id] = { view = active.view, moves = active.moves }
    self:save()
end

-- The player made a move on the game on screen (already shown on the
-- board). Sends it, and keeps retrying if the server can't be reached.
---@param uci string the move as the rules engine wrote it, e.g. "e7e8q"
function OnlineGames:submitMove(uci)
    local active = self.active
    if active == nil then return end
    local ply = #active.moves
    active.moves[#active.moves + 1] = uci
    active.view.yourTurn = false
    active.view.ply = ply + 1
    active.view.lastMove = uci
    active.view.drawOffer = nil
    self.pendingMove = { id = active.id, ply = ply, uci = uci }
    self:cacheActive()
    self:updateInbox(active.view)
    self:sendPendingMove()
end

function OnlineGames:sendPendingMove()
    local pending = self.pendingMove
    if pending == nil or self.busy.move then return end
    self.busy.move = true
    self.lastPoll.move = self.clock()
    self.api:move(pending.id, pending.ply, pending.uci, function(view, err)
        self.busy.move = false
        if self.pendingMove == pending then
            -- sent, or turned down for good: either way, stop retrying
            if view or (err and err.kind ~= "offline" and err.kind ~= "server") then
                self.pendingMove = nil
                self:save()
            end
        end
        local onScreen = self.active and self.active.id == pending.id
        if view then
            if onScreen then
                self:applyServerGame(view)
                -- "sending" is over
                self:notify("gameStatus", self.active.view)
            else
                self:updateInbox(view)
            end
        elseif err and (err.kind == "conflict" or err.kind == "rejected") then
            -- the game moved on without this move (or it wasn't accepted):
            -- show the game as the server has it
            if onScreen then
                if err.game then
                    self:applyServerGame(err.game, true)
                else
                    self:refreshGame(true)
                end
            end
            self:notify("error", err, "sending your move")
        else
            -- offline: update() tries again
            self:failed(err, "sending your move")
        end
    end)
end

-- true while a move of the player's hasn't reached the server
---@return boolean
function OnlineGames:hasPendingMove()
    return self.pendingMove ~= nil
end

---@param name string what to report on failure
---@param call fun(id: string, cb: OnlineCallback)
---@param callback fun(err: OnlineError?)?
function OnlineGames:gameAction(name, call, callback)
    local active = self.active
    if active == nil then return end
    call(active.id, function(view, err)
        if view and self.active == active then
            view.since, view.moves = #active.moves, {}
            self:applyServerGame(view)
        elseif err then
            self:failed(err, name)
        end
        if callback then callback(err) end
    end)
end

---@param callback fun(err: OnlineError?)?
function OnlineGames:resign(callback)
    self:gameAction("resigning", function(id, cb) self.api:resign(id, cb) end, callback)
end

---@param action "offer"|"accept"|"decline"
---@param callback fun(err: OnlineError?)?
function OnlineGames:draw(action, callback)
    self:gameAction("the draw offer", function(id, cb) self.api:draw(id, action, cb) end, callback)
end

-- Lichess: call off a game before both sides have moved
---@param callback fun(err: OnlineError?)?
function OnlineGames:abort(callback)
    self:gameAction("aborting", function(id, cb) self.api:abort(id, cb) end, callback)
end

-- ---------- Lichess (server/src/lichess.ts)

---@return boolean? nil until the server has said
function OnlineGames:lichessLinked()
    return self.lichess.linked
end

-- Start linking: the server gives a code and an address for the player's
-- phone; while `lichess.link` is set the lobby asks whether it's done.
---@param callback fun(link: table?, err: OnlineError?)
function OnlineGames:startLichessLink(callback)
    self.api:lichessLink(function(result, err)
        if result then
            self.lichess.link = { code = result.code, url = result.url, startedAt = self.clock() }
            self.lastPoll.lichessMe = self.clock()
            self:notify("lichessChanged")
        else
            self:failed(err, "starting the Lichess link")
        end
        callback(result, err)
    end)
end

-- stop waiting for the phone
function OnlineGames:cancelLichessLink()
    self.lichess.link = nil
    self:notify("lichessChanged")
end

function OnlineGames:checkLichessLink()
    if self.busy.lichessMe then return end
    self.busy.lichessMe = true
    self.lastPoll.lichessMe = self.clock()
    self.api:lichessMe(function(result, err)
        self.busy.lichessMe = false
        if result then
            local link = self.lichess.link
            if link and not result.linked and self.clock() - link.startedAt > LINK_CODE_MS then
                -- the code ran out before the phone used it
                self.lichess.link = nil
                self:notify("lichessChanged")
            elseif result.linked then
                self.lichess.link = nil
                self.lichess.linked = true
                self.lichess.username = result.username
                self:save()
                self.lastPoll.lichess = nil
                self:notify("lichessChanged")
            end
        else
            self:failed(err, "checking the Lichess link")
        end
    end)
end

---@param callback fun(err: OnlineError?)?
function OnlineGames:unlinkLichess(callback)
    self.api:lichessUnlink(function(result, err)
        if result then
            self.lichess.linked = false
            self.lichess.username = nil
            self.lichess.games = {}
            self.lichess.challenges = {}
            self.lichess.seeking = nil
            self:save()
            self:notify("lichessChanged")
        else
            self:failed(err, "unlinking Lichess")
        end
        if callback then callback(err) end
    end)
end

-- the Lichess games and challenges (in the lobby, every lobbyPollMs)
---@param callback fun(err: OnlineError?)?
function OnlineGames:refreshLichess(callback)
    if self.busy.lichess then return end
    self.busy.lichess = true
    self.lastPoll.lichess = self.clock()
    self.api:lichessGames(function(result, err)
        self.busy.lichess = false
        if result then
            self.lichess.linked = true
            self.lichess.username = result.username
            self.lichess.games = result.games or {}
            self.lichess.challenges = result.challenges or {}
            self:save()
            self:notify("lichessChanged")
        elseif err and err.code == "lichess_unlinked" and self.lichess.linked ~= true then
            -- just finding out there's no link yet: not an error to show
            self.lichess.linked = false
            self:notify("lichessChanged")
        elseif err and err.code == "lichess_unlinked" then
            self:failed(err, "loading Lichess games")
        elseif err and err.code == "lichess_not_configured" then
            self.lichess.linked = false
            self:notify("lichessChanged")
        else
            self:failed(err, "loading Lichess games")
        end
        if callback then callback(err) end
    end)
end

-- Look for an opponent: {days = n} (correspondence: the seek waits on
-- Lichess) or {minutes = m, increment = s} (real time: asked again until
-- someone takes it, or cancelSeek()), plus rated = true/false.
---@param params table
function OnlineGames:startSeek(params)
    self.lichess.seeking = params
    self:notify("lichessChanged")
end

function OnlineGames:cancelSeek()
    self.lichess.seeking = nil
    self:notify("lichessChanged")
end

---@return table? the seek being repeated
function OnlineGames:seeking()
    return self.lichess.seeking
end

function OnlineGames:sendSeek()
    local params = self.lichess.seeking
    if params == nil or self.busy.seek then return end
    self.busy.seek = true
    self.api:lichessSeek(params, self.config.lichessHoldTimeoutMs, function(result, err)
        self.busy.seek = false
        if result and result.matched and result.gameId then
            -- (even if the player gave up meanwhile: the game exists now)
            self.lichess.seeking = nil
            self.lastPoll.lichess = nil
            self:notify("lichessGameStarted", result.gameId)
            self:notify("lichessChanged")
        elseif result and result.correspondence then
            self.lichess.seeking = nil
            self:notify("lichessSeekPosted")
            self:notify("lichessChanged")
        elseif result then
            -- nobody yet: update() asks again while still seeking
        elseif err and err.kind == "offline" then
            -- try again (update)
        else
            self.lichess.seeking = nil
            self:failed(err, "finding an opponent")
            self:notify("lichessChanged")
        end
    end)
end

-- Challenge a Lichess player: {username, days | minutes + increment,
-- color, rated}. A real-time challenge waits up to ~40 s for an answer.
---@param params table
---@param callback fun(result: table?, err: OnlineError?)
function OnlineGames:challengeLichess(params, callback)
    self.api:lichessChallenge(params, self.config.lichessHoldTimeoutMs, function(result, err)
        if result then
            self.lastPoll.lichess = nil
            if result.status == "accepted" and result.gameId then
                self:notify("lichessGameStarted", result.gameId)
            end
        else
            self:failed(err, "challenging " .. tostring(params.username))
        end
        callback(result, err)
    end)
end

---@param id string
---@param action "accept"|"decline"|"cancel"
---@param callback fun(result: table?, err: OnlineError?)
function OnlineGames:lichessChallengeAction(id, action, callback)
    self.api:lichessChallengeAction(id, action, function(result, err)
        if result then
            for i, c in ipairs(self.lichess.challenges) do
                if c.id == id then table.remove(self.lichess.challenges, i) break end
            end
            self.lastPoll.lichess = nil
            self:notify("lichessChanged")
            if action == "accept" and result.gameId then
                self:notify("lichessGameStarted", result.gameId)
            end
        else
            self:failed(err, "answering the challenge")
        end
        callback(result, err)
    end)
end

-- OnlineApi: the server's endpoints (server/src/api.ts) as Lua functions.
--
-- Every call ends in callback(result, err): result is the decoded JSON
-- reply, or nil with err set:
--   err.kind  "offline"   no response (no wifi, server down, timed out)
--             "denied"    the player refused network access
--             "auth"      the server doesn't know our token
--             "conflict"  the game changed first (err.game has its current state)
--             "rejected"  the server said no (err.code says why, e.g. "illegal_move")
--             "server"    the server failed
--   err.code, err.message  from the server, when it sent them
--
-- Plain Lua (no Playdate APIs): the transport (HttpTransport) and the JSON
-- codec are passed in, so it can be unit tested with fakes.

---@class OnlineError
---@field kind "offline"|"denied"|"auth"|"conflict"|"rejected"|"server"
---@field code string?
---@field message string
---@field game table? with a conflict, the game as the server has it
---@field retryAfter integer? seconds to wait (Lichess asked us to slow down)

---@alias OnlineCallback fun(result: table?, err: OnlineError?)

---@class JsonCodec
---@field encode fun(value: table): string
---@field decode fun(text: string): any

---@class OnlineApi
---@field transport HttpTransport
---@field codec JsonCodec
---@field token string? the player's token, once registered
OnlineApi = {}
OnlineApi.__index = OnlineApi

---@param transport HttpTransport anything with request(method, path, headers, body, onDone)
---@param codec JsonCodec
---@return OnlineApi
function OnlineApi.new(transport, codec)
    local self = setmetatable({}, OnlineApi)
    self.transport = transport
    self.codec = codec
    self.token = nil
    return self
end

---@param token string?
function OnlineApi:setToken(token)
    self.token = token
end

local function errorKind(status)
    if status == 401 then return "auth" end
    if status == 409 then return "conflict" end
    if status >= 500 then return "server" end
    return "rejected"
end

---@param method string
---@param path string
---@param body (table|string)? a table to send as JSON, or JSON already encoded
---@param callback OnlineCallback
---@param timeoutMs integer? for requests the server holds open
---@param anonymous boolean? don't send the token
function OnlineApi:call(method, path, body, callback, timeoutMs, anonymous)
    local headers = { ["Accept"] = "application/json" }
    if self.token and not anonymous then
        headers["Authorization"] = "Bearer " .. self.token
    end
    local text = nil
    if body ~= nil then
        headers["Content-Type"] = "application/json"
        if type(body) == "string" then
            text = body
        else
            text = self.codec.encode(body)
        end
    end
    self.transport:request(method, path, headers, text, function(status, responseText, transportErr)
        if status == nil then
            local denied = transportErr == "denied"
            callback(nil, {
                kind = denied and "denied" or "offline",
                message = denied and "Network access is turned off for this game."
                    or "Can't reach the server.",
            })
            return
        end
        local ok, decoded = pcall(self.codec.decode, responseText or "")
        if not ok or type(decoded) ~= "table" then
            decoded = nil
        end
        if status >= 200 and status < 300 and decoded then
            callback(decoded, nil)
            return
        end
        decoded = decoded or {}
        callback(nil, {
            kind = (status >= 200 and status < 300) and "server" or errorKind(status),
            code = decoded.error,
            message = decoded.message or ("Server error " .. status .. "."),
            game = decoded.game,
            retryAfter = decoded.retryAfter,
        })
    end, timeoutMs)
end

-- Lichess games have ids "li_..." and their own endpoints (server/src/lichess.ts)
---@param id string
---@return string
local function gamePath(id)
    if id:sub(1, 3) == "li_" then
        return "/lichess/games/" .. id
    end
    return "/games/" .. id
end

---@param id string
---@return boolean
function OnlineApi.isLichess(id)
    return type(id) == "string" and id:sub(1, 3) == "li_"
end

-- ---------- endpoints

---@param name string
---@param callback OnlineCallback {id, name, token}
function OnlineApi:register(name, callback)
    self:call("POST", "/players", { name = name }, callback)
end

---@param callback OnlineCallback {games = {{id, creator, yourColor, createdAt}}}
function OnlineApi:lobby(callback)
    self:call("GET", "/lobby", nil, callback)
end

---@param callback OnlineCallback {games = {GameView}}
function OnlineApi:myGames(callback)
    self:call("GET", "/games", nil, callback)
end

---@param color "white"|"black"|"random"
---@param visibility "open"|"private"
---@param callback OnlineCallback GameView
function OnlineApi:createGame(color, visibility, callback)
    self:call("POST", "/games", { color = color, visibility = visibility }, callback)
end

---@param code string
---@param callback OnlineCallback GameView with moves
function OnlineApi:joinByCode(code, callback)
    self:call("POST", "/games/join", { code = code }, callback)
end

---@param id string
---@param callback OnlineCallback GameView with moves
function OnlineApi:joinGame(id, callback)
    self:call("POST", "/games/" .. id .. "/join", nil, callback)
end

-- the game, with the moves after ply `since`
---@param id string
---@param since integer
---@param callback OnlineCallback GameView with since and moves
function OnlineApi:getGame(id, since, callback)
    self:call("GET", gamePath(id) .. "?since=" .. math.floor(since), nil, callback)
end

---@param id string
---@param ply integer the number of moves played before this one
---@param uci string
---@param callback OnlineCallback GameView with since and moves
function OnlineApi:move(id, ply, uci, callback)
    self:call("POST", gamePath(id) .. "/moves", { ply = ply, uci = uci }, callback)
end

---@param id string
---@param callback OnlineCallback GameView
function OnlineApi:resign(id, callback)
    self:call("POST", gamePath(id) .. "/resign", nil, callback)
end

---@param id string
---@param action "offer"|"accept"|"decline"
---@param callback OnlineCallback GameView
function OnlineApi:draw(id, action, callback)
    self:call("POST", gamePath(id) .. "/draw", { action = action }, callback)
end

---@param id string
---@param callback OnlineCallback {ok = true}
function OnlineApi:cancel(id, callback)
    self:call("POST", "/games/" .. id .. "/cancel", nil, callback)
end

-- a bug report (debug/BugReport.lua), already encoded; sent without the
-- token, which the server doesn't need for it. Up to 200 KB goes up slowly
-- over the Playdate's wifi, hence the timeout.
---@param body string JSON
---@param callback OnlineCallback {id, code}
function OnlineApi:sendReport(body, callback)
    self:call("POST", "/reports", body, callback, 90000, true)
end

-- ---------- Lichess (server/src/lichess.ts)

-- Lichess calls a game off before both sides have moved
---@param id string
---@param callback OnlineCallback GameView
function OnlineApi:abort(id, callback)
    self:call("POST", gamePath(id) .. "/abort", nil, callback)
end

---@param callback OnlineCallback {code, url, expiresAt}
function OnlineApi:lichessLink(callback)
    self:call("POST", "/lichess/link", nil, callback)
end

---@param callback OnlineCallback {linked, username?, expiresAt?}
function OnlineApi:lichessMe(callback)
    self:call("GET", "/lichess/me", nil, callback)
end

---@param callback OnlineCallback {ok}
function OnlineApi:lichessUnlink(callback)
    self:call("DELETE", "/lichess/link", nil, callback)
end

---@param callback OnlineCallback {username, games = {GameView}, challenges = {LichessChallenge}}
function OnlineApi:lichessGames(callback)
    self:call("GET", "/lichess/games", nil, callback)
end

-- {days = n} or {minutes = m, increment = s}, plus rated; the server holds
-- a live seek open for a while
---@param params table
---@param timeoutMs integer
---@param callback OnlineCallback {matched, gameId?, correspondence?}
function OnlineApi:lichessSeek(params, timeoutMs, callback)
    self:call("POST", "/lichess/seek", params, callback, timeoutMs)
end

-- {username, days | minutes + increment, color, rated}
---@param params table
---@param timeoutMs integer
---@param callback OnlineCallback {status = "waiting"|"accepted"|"declined"|"not_accepted"|..., gameId?}
function OnlineApi:lichessChallenge(params, timeoutMs, callback)
    self:call("POST", "/lichess/challenge", params, callback, timeoutMs)
end

---@param id string the challenge's id
---@param action "accept"|"decline"|"cancel"
---@param callback OnlineCallback {ok, gameId?}
function OnlineApi:lichessChallengeAction(id, action, callback)
    self:call("POST", "/lichess/challenges/" .. id .. "/" .. action, nil, callback)
end

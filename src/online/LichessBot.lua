-- LichessBot: the Playdate playing as a Lichess BOT account, to measure each
-- difficulty level's rating against other bots (tests/rating/LICHESS.md).
--
-- It plays one game at a time, at one level, as the game's computer
-- opponent plays: a book move when the opening book has one, else
-- Ethereal limited like the level (depth, positions, and the time cap),
-- never thinking less because of its clock. Between games it accepts a
-- challenge at its own speed or slower, or challenges a bot online rated
-- near its own rating in that speed's pool (blitz or rapid: Lichess rates
-- them apart). Declines are counted by Lichess's reason ("timeControl",
-- "noBot", ...) so the screen can show why bots say no.
--
-- Every move is logged (`log`, one line each) so a Mac can replay the
-- engine's searches and check it picks the same moves
-- (tests/rating/verify_device.sh):
--
--   G <game> <level> <depthLimit> <nodeLimit> <capMs> <color> <opponent> <opponentRating>
--       a game starts (or restarts after the bot did): the engine's hash
--       is cleared here
--   M <game> <ply> <move> <depth> <nodes> <ms> <moves before it...>   an engine move
--   B <game> <ply> <move>                                             a book move
--   R <game> <result> <reason> <plies>                                the game ended
--   E <game or -> <what>: <kind> <code> <message>                     something failed (it retries)
--
-- Plain Lua (no Playdate APIs): the API, the engine, the book, the clock
-- and the log are passed in, so it can be unit tested with fakes.

---@class BotEngine
---@field newGame fun() forget earlier searches
---@field start fun(moves: string[], level: Level): boolean start searching the position after `moves`
---@field step fun(): table|false|nil false while thinking; then {move, depth, nodes, ms}, or nil if it failed

---@class BotOptions
---@field api OnlineApi
---@field engine BotEngine
---@field bookMove fun(moves: string[]): string? the opening book's move, if any
---@field clock fun(): integer milliseconds
---@field log fun(line: string)
---@field level Level
---@field minutes integer the clock of games it offers
---@field increment integer
---@field random (fun(n: integer): integer)? 1..n (tests pass their own)

---@class LichessBot
---@field api OnlineApi
---@field engine BotEngine
---@field bookMove fun(moves: string[]): string?
---@field clock fun(): integer
---@field log fun(line: string)
---@field level Level
---@field minutes integer
---@field increment integer
---@field random fun(n: integer): integer
---@field running boolean looking for new games (false: stop after this one)
---@field busy table<string, boolean> requests in flight, by kind
---@field lastPoll table<string, integer>
---@field game {id: string, view: table, moves: string[]}? the game being played
---@field thinking {id: string, ply: integer, moves: string[]}? a search in progress
---@field sending boolean a move is on its way
---@field asked table<string, integer> bots challenged: when they may be asked again
---@field nextChallengeAt integer
---@field backoffUntil integer Lichess asked us to slow down
---@field rating integer? our rating on Lichess, in `speed`'s pool
---@field speed "blitz"|"rapid"|"classical" the speed of the clock it offers
---@field declines table<string, integer> challenges declined, by reason
---@field played integer games finished
---@field score {win: integer, draw: integer, loss: integer}
---@field status string what it's doing, for the screen
LichessBot = {}
LichessBot.__index = LichessBot

local LIST_POLL_MS <const> = 5000
local GAME_POLL_MS <const> = 1500
-- between challenges it sends, and before asking the same bot again
local CHALLENGE_EVERY_MS <const> = 30 * 1000
local ASK_AGAIN_MS <const> = 60 * 60 * 1000
-- a bot that declined for a reason that won't change (it doesn't play
-- bots, or this clock) isn't asked again for a day
local ASK_AGAIN_REFUSED_MS <const> = 24 * 60 * 60 * 1000
local LASTING_REASONS <const> = { noBot = true, timeControl = true, tooFast = true, tooSlow = true,
    rated = true, casual = true, standard = true, variant = true, onlyBot = true }

-- Lichess's speed for a clock (estimated game length: minutes * 60 + 40 * increment)
---@param minutes integer
---@param increment integer
---@return "blitz"|"rapid"|"classical"
function LichessBot.speedOf(minutes, increment)
    local seconds = minutes * 60 + 40 * increment
    if seconds < 480 then return "blitz" end
    if seconds < 1500 then return "rapid" end
    return "classical"
end

local SPEED_ORDER <const> = { blitz = 1, rapid = 2, classical = 3 }
-- how far from its own rating a bot it challenges may be
local RATING_WINDOWS <const> = { 150, 300, 500, 800 }
-- how long the server waits for a bot to accept (most answer in seconds;
-- the Playdate's connection didn't last the server's usual 40 s)
local CHALLENGE_HOLD_SECONDS <const> = 15
local CHALLENGE_TIMEOUT_MS <const> = 30 * 1000

---@param options BotOptions
---@return LichessBot
function LichessBot.new(options)
    local self = setmetatable({}, LichessBot)
    self.api = options.api
    self.engine = options.engine
    self.bookMove = options.bookMove
    self.clock = options.clock
    self.log = options.log
    self.level = options.level
    self.minutes = options.minutes
    self.increment = options.increment
    self.random = options.random or math.random
    self.running = false
    self.busy = {}
    self.lastPoll = {}
    self.game = nil          -- {id, view, moves} the game being played
    self.thinking = nil      -- {id, ply, moves} a search in progress
    self.sending = false
    self.asked = {}          -- bot username -> when it may be asked again
    self.speed = LichessBot.speedOf(options.minutes, options.increment)
    self.declines = {}
    self.nextChallengeAt = 0
    self.backoffUntil = 0
    self.rating = nil        -- our own rating at self.speed, from /lichess/bots
    self.played = 0
    self.score = { win = 0, draw = 0, loss = 0 }
    self.status = "Starting"
    return self
end

function LichessBot:start()
    self.running = true
    self.lastPoll = {}
    self.status = "Looking for games"
end

-- stops after the current game (it's never abandoned mid-game)
function LichessBot:stop()
    self.running = false
    if self.game == nil then self.status = "Stopped" end
end

---@return boolean
function LichessBot:isPlaying()
    return self.game ~= nil
end

---@param kind string
---@param interval integer
---@return boolean
function LichessBot:due(kind, interval)
    if self.busy[kind] then return false end
    local last = self.lastPoll[kind]
    return last == nil or self.clock() - last >= interval
end

---@param err OnlineError
---@param what string
function LichessBot:failed(err, what)
    self.status = what .. ": " .. (err.message or err.kind)
    self.log(("E %s %s: %s %s %s"):format(self.game and self.game.id or "-", what, tostring(err.kind),
        tostring(err.code), (tostring(err.message):gsub("\n", " "))))
    if err.retryAfter then
        self.backoffUntil = self.clock() + err.retryAfter * 1000
    end
end

-- call every frame
function LichessBot:update()
    if self.thinking then
        self:think()
        return
    end
    if self.clock() < self.backoffUntil or self.sending then return end
    if self.game then
        if self:due("game", GAME_POLL_MS) then self:refreshGame() end
    elseif self.running then
        if self:due("list", LIST_POLL_MS) then self:refreshList() end
    end
end

-- ---------- finding games

function LichessBot:refreshList()
    self.busy.list = true
    self.lastPoll.list = self.clock()
    self.api:lichessGames(function(result, err)
        self.busy.list = false
        if not result then
            self:failed(err, "Listing games")
            return
        end
        if self.game then return end
        local games = result.games or {}
        if #games > 0 then
            self:beginGame(games[1])
            return
        end
        for _, c in ipairs(result.challenges or {}) do
            if c.direction == "in" then
                self:answerChallenge(c)
                return
            end
        end
        for _, c in ipairs(result.challenges or {}) do
            if c.direction == "out" then
                self.status = "Waiting for " .. c.opponent .. " to accept"
                return
            end
        end
        if self.running and self.clock() >= self.nextChallengeAt then
            self:findOpponent()
        else
            self.status = "Waiting for a challenge"
        end
    end)
end

-- games at its own speed or slower; anything faster, or anything while
-- it's stopping, is declined
---@param c LichessChallenge
function LichessBot:answerChallenge(c)
    local order = SPEED_ORDER[c.speed]
    local ok = self.running and order ~= nil and order >= SPEED_ORDER[self.speed]
    self.busy.list = true
    self.api:lichessChallengeAction(c.id, ok and "accept" or "decline", function(_, err)
        self.busy.list = false
        self.lastPoll.list = nil
        if err then self:failed(err, "Answering a challenge") end
    end)
    self.status = (ok and "Accepting " or "Declining ") .. c.opponent
end

-- challenge a bot rated near us that we haven't asked lately
function LichessBot:findOpponent()
    self.busy.list = true
    self.nextChallengeAt = self.clock() + CHALLENGE_EVERY_MS
    self.status = "Looking for a bot to play"
    self.api:lichessBots(self.speed, function(result, err)
        if not result then
            self.busy.list = false
            self:failed(err, "Listing bots")
            return
        end
        self.rating = result.me and result.me.rating or self.rating
        -- a new bot's rating is a provisional guess (3000 on Lichess): aim
        -- at the level's measured rating until it settles
        local provisional = result.me == nil or result.me.provisional == true or self.rating == nil
        local target = provisional and self.level.rating or self.rating
        local now = self.clock()
        local pick = nil
        for _, window in ipairs(RATING_WINDOWS) do
            local near = {}
            for _, b in ipairs(result.bots or {}) do
                local askAt = self.asked[b.username]
                if b.rating and math.abs(b.rating - target) <= window
                    and (askAt == nil or now >= askAt) then
                    near[#near + 1] = b
                end
            end
            if #near > 0 then
                pick = near[self.random(#near)]
                break
            end
        end
        if pick == nil then
            self.busy.list = false
            self.status = "No bots near " .. target .. " online"
            return
        end
        self.asked[pick.username] = now + ASK_AGAIN_MS
        self.status = ("Challenging %s (%d)"):format(pick.username, pick.rating)
        self.api:lichessChallenge({ username = pick.username, minutes = self.minutes, increment = self.increment,
            color = "random", rated = true, holdSeconds = CHALLENGE_HOLD_SECONDS }, CHALLENGE_TIMEOUT_MS, function(answer, err2)
            self.busy.list = false
            self.lastPoll.list = nil
            if err2 then
                -- Lichess refused the challenge itself (e.g. that bot has
                -- played its 100 bot games today): not again until tomorrow
                if err2.kind == "rejected" then
                    self.asked[pick.username] = self.clock() + ASK_AGAIN_REFUSED_MS
                    local key = err2.code or "rejected"
                    self.declines[key] = (self.declines[key] or 0) + 1
                end
                self:failed(err2, "Challenging " .. pick.username)
            elseif answer.status == "declined" then
                local reason = answer.reason or "no reason"
                self.declines[reason] = (self.declines[reason] or 0) + 1
                if LASTING_REASONS[reason] then
                    self.asked[pick.username] = self.clock() + ASK_AGAIN_REFUSED_MS
                end
                self.status = pick.username .. " declined: " .. reason
            elseif answer.status ~= "accepted" then
                -- not_accepted: no answer in time
                self.declines[answer.status] = (self.declines[answer.status] or 0) + 1
                self.status = pick.username .. ": " .. tostring(answer.status)
            end
        end)
    end)
end

-- ---------- playing

---@param view GameView
function LichessBot:beginGame(view)
    self.game = { id = view.id, view = view, moves = {} }
    self.engine.newGame()
    local l = self.level
    self.log(("G %s %d %d %d %d %s %s %s"):format(view.id, self:levelNumber(), l.depth, l.nodes,
        math.floor(l.seconds * 1000), view.myColor, (tostring(view.opponent):gsub("%s", "_")),
        tostring(view.opponentRating)))
    self.status = "Playing " .. tostring(view.opponent)
    self.lastPoll.game = nil
end

---@return integer
function LichessBot:levelNumber()
    return tonumber(self.level.key:match("%d+")) or 0
end

function LichessBot:refreshGame()
    local game = self.game
    if game == nil then return end
    self.busy.game = true
    self.lastPoll.game = self.clock()
    self.api:getGame(game.id, 0, function(view, err)
        self.busy.game = false
        if not view then
            if err.kind == "rejected" and err.code == "not_found" then
                self:endGame(nil, "gone")
            else
                self:failed(err, "Reading the game")
            end
            return
        end
        self:onGame(view)
    end)
end

---@param view table GameView with moves (since 0)
function LichessBot:onGame(view)
    local game = self.game
    if game == nil or view.id ~= game.id then return end
    game.view = view
    game.moves = view.moves or {}
    if view.status ~= "active" then
        self:endGame(view.result, view.reason)
        return
    end
    if view.yourTurn and not self.thinking and not self.sending then
        self:chooseMove()
    end
end

function LichessBot:chooseMove()
    local game = self.game
    if game == nil then return end
    local moves = game.moves
    local book = self.bookMove(moves)
    if book then
        self.log(("B %s %d %s"):format(game.id, #moves, book))
        self:sendMove(#moves, book)
        return
    end
    if not self.engine.start(moves, self.level) then
        self.status = "The engine didn't start"
        self.log(("E %s engine: didn't start at ply %d"):format(game.id, #moves))
        return
    end
    self.thinking = { id = game.id, ply = #moves, moves = moves }
    self.status = "Thinking (move " .. (#moves // 2 + 1) .. ")"
end

function LichessBot:think()
    local result = self.engine.step()
    if result == false then return end
    local t = self.thinking
    if t == nil then return end
    self.thinking = nil
    if result == nil then
        self.status = "The engine failed"
        self.log(("E %s engine: no move at ply %d"):format(t.id, t.ply))
        return
    end
    self.log(("M %s %d %s %d %d %d %s"):format(t.id, t.ply, result.move, result.depth, result.nodes, result.ms,
        table.concat(t.moves, " ")))
    if self.game and self.game.id == t.id then
        self:sendMove(t.ply, result.move)
    end
end

---@param ply integer
---@param uci string
function LichessBot:sendMove(ply, uci)
    local game = self.game
    if game == nil then return end
    self.sending = true
    self.api:move(game.id, ply, uci, function(view, err)
        self.sending = false
        self.lastPoll.game = self.clock()
        if view then
            self:onGame(view)
        elseif err.kind == "conflict" and err.game then
            -- the game moved on (or ended) first
            self:onGame(err.game)
        else
            self:failed(err, "Sending " .. uci)
            self.lastPoll.game = nil
        end
    end)
end

---@param result string? "white", "black", "draw" or nil (aborted)
---@param reason string?
function LichessBot:endGame(result, reason)
    local game = self.game
    if game == nil then return end
    self.log(("R %s %s %s %d"):format(game.id, tostring(result), tostring(reason), #game.moves))
    if result == "draw" then
        self.score.draw = self.score.draw + 1
    elseif result ~= nil then
        local won = result == game.view.myColor
        if won then self.score.win = self.score.win + 1 else self.score.loss = self.score.loss + 1 end
    end
    if result ~= nil then self.played = self.played + 1 end
    self.game = nil
    self.lastPoll.list = nil
    self.status = self.running and ("Game over: " .. tostring(result) .. " (" .. tostring(reason) .. ")") or "Stopped"
end

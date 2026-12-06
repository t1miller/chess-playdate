-- Where the online-play server is (server/ in this repo) and how often the
-- game asks it for news.

---@class OnlineServer
---@field host string
---@field port integer
---@field ssl boolean

OnlineConfig = {
    -- `npm run dev` in server/; only reachable from the Simulator
    localServer = { host = "localhost", port = 8787, ssl = false },
    -- after `npm run deploy` in server/, put the workers.dev host name here,
    -- e.g. "c.yourname.workers.dev"; while empty, the game
    -- uses localServer
    -- (kept short: the Lichess link address is shown on the Playdate)
    deployedHost = "c.pdchess.workers.dev",

    -- shown in the system's "allow network access?" prompt
    accessReason = "Play chess online with other people.",

    -- polling: the game on screen while waiting for the opponent, the game
    -- on screen on your turn (for resignations and draw offers), and the
    -- lobby's lists
    opponentTurnPollMs = 3000,
    yourTurnPollMs = 20000,
    lobbyPollMs = 20000,

    -- give up on a request after this long
    requestTimeoutMs = 20000,

    -- Lichess games (server/src/lichess.ts): a live game polls quicker; the
    -- server holds a seek or challenge open ~40 s per request; after Lichess
    -- says "slow down", wait this long
    lichessLiveOpponentPollMs = 1500,
    lichessLiveYourTurnPollMs = 5000,
    lichessLinkPollMs = 3000,
    lichessHoldTimeoutMs = 55000,
    lichessBackoffMs = 60000,
}

---@return OnlineServer
function OnlineConfig.server()
    if OnlineConfig.deployedHost ~= "" then
        return { host = OnlineConfig.deployedHost, port = 443, ssl = true }
    end
    return OnlineConfig.localServer
end

# Online play server

The lobby and move server for online games in Chess for the Playdate: a
Cloudflare Worker with a D1 (SQLite) database. The game talks to it with
`playdate.network` (see `src/online/` in the game).

- `src/api.ts`: the HTTP API (endpoints listed at the top of the file)
- `src/lichess.ts`: playing Lichess through the Worker (see "Lichess" below)
- `src/rules.ts`: move checking and game endings, with [chess.js]
- `migrations/`: the database tables
- `scripts/local-server.ts`: the same API on plain Node with an in-memory database
- `scripts/bot.mjs`: a test opponent that plays random legal moves

Players are anonymous: signing up gives a random token (the server keeps only
its hash) and a name others see. Games are created open (listed in the lobby)
or private (joined with a 4-letter code). Every move is checked on the server.
A daily job removes games nobody joined after 7 days, and ends games where
nobody has moved for 14 days (the player to move loses).

The free plan allows 10 ms of CPU per request, so a move is checked from the
position stored after the previous one (`fen`, plus the positions since the
last capture or pawn move for threefold repetition) instead of by replaying
the game; replaying a few hundred moves goes over the limit (error 1102). The
replay is still used for a game whose stored position is missing or behind.

Set `CODES_ONLY = "1"` in `wrangler.toml` to turn the lobby off, so games can only
be joined by code. Panic's Catalog rules say players should only be able to
communicate with people they know.

## Lichess

`src/lichess.ts` lets a player link a Lichess account and play real Lichess
players. The Playdate can't keep a connection open, so it polls the Worker,
and only the Worker talks to lichess.org.

**Linking (OAuth with PKCE, no registered app needed).** `POST /lichess/link`
gives a 4-letter code and `https://<worker>/l/<code>`. Opened on a phone, that
redirects to `lichess.org/oauth` (client id `chess-playdate`, scopes
`board:play challenge:read challenge:write`, a random `state`, the PKCE
challenge of a verifier kept in `lichess_link_codes`). Lichess sends the
browser back to `/lichess/callback`, which trades the code for a token at
`/api/token`, reads `/api/account` for the username, and stores the token
AES-GCM encrypted with the `LICHESS_TOKEN_KEY` secret. Tokens last about a
year (no refresh tokens); a token Lichess rejects unlinks the account.

**Playing.** Lichess game ids are `li_<id>` and use the same `GameView`
shape as our games (plus `source`, `speed`, `opponentRating`, live `clock`,
`canAbort`), so the game's online code handles both.
- A game is read from the first line (`gameFull`) of
  `/api/board/game/stream/{id}`; then the stream is let go.
- Moves are checked with `rules.ts` before going to
  `/api/board/game/{id}/move/{uci}`. Castling written as king-takes-rook
  (`e1h1`) becomes `e1g1`.
- Seeks: correspondence seeks wait on Lichess. A real-time seek only lives
  while its request is open, so the Worker holds it up to 40 s and the
  Playdate asks again. The new game is found by comparing
  `/api/account/playing` before and after.
- Real-time challenges use `keepAliveStream` and are held up to 40 s too
  (Lichess drops an unanswered one after 20 s otherwise).
- The Board API pairs rapid (10+ min), classical and correspondence; blitz
  only in direct challenges. Requests carry a `User-Agent`, go one at a time,
  and a 429 becomes `retryAfter: 60` for the Playdate to wait.

Setting it up on a deployed Worker:

```sh
openssl rand -base64 32 | npx wrangler secret put LICHESS_TOKEN_KEY
npm run db:migrate:remote              # migrations/0003_lichess.sql
npm run deploy
```

Changing the key makes every stored link unreadable (players link again).

## Running it

```sh
npm install
npm test               # API tests against SQLite (sql.js)
npm run typecheck
```

### On your Mac, for the Simulator

```sh
npm run local          # http://localhost:8787, data kept in memory
npm run bot -- --white # another terminal: a bot starts an open game
```

The game uses `localhost:8787` while `OnlineConfig.deployedHost` in
`src/online/OnlineConfig.lua` is empty. A Playdate can't reach your Mac's
localhost, so testing on a device needs the deployed server.

`npm run dev` runs the real Worker locally with wrangler instead. Wrangler needs
Node 22 or later.

### Deploying to Cloudflare (free plan is plenty)

Needs Node 22+ and a Cloudflare account. Node 22 is installed at
`~/.local/node22` (the official build; the system `node` is older), so first:

```sh
export PATH=~/.local/node22/bin:$PATH
```

```sh
npx wrangler login
npx wrangler d1 create chess           # copy the database_id it prints into wrangler.toml
npm run db:migrate:remote
npm run deploy                         # prints https://c.<you>.workers.dev
```

Deployed at `https://c.pdchess.workers.dev` (the Worker is named `c` and the
account's workers.dev subdomain is `pdchess`, to keep the Lichess link
address the Playdate shows short)
(database `chess`, id in `wrangler.toml`). After changing the server: run
`npm run db:migrate:remote` if there's a new migration, then `npm run deploy`.
A new workers.dev subdomain takes a few minutes to get its HTTPS certificate.

Then set `OnlineConfig.deployedHost` in `src/online/OnlineConfig.lua` to that
host name (without `https://`) and rebuild the game.

Try the deployed server with the bot:

```sh
SERVER=https://c.<you>.workers.dev npm run bot
```

### Network test in the Simulator

This test plays a real game over HTTP: `HttpTransport`, `OnlineApi` and
`OnlineGames` against the local server, with the bot as the opponent. Run it
with nothing else using the Simulator. The first time, the Simulator may ask
you to allow network access.

```sh
cd server && npm run local                      # terminal 1
cd server && npm run bot -- --white             # terminal 2
SIM_TEST_MAIN=tests/net/main.lua tests/run_sim_tests.sh   # terminal 3, from the repo root
```

[chess.js]: https://github.com/jhlywa/chess.js

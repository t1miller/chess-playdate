# Online play server

The lobby and move server for online games in Chess for the Playdate: a
Cloudflare Worker with a D1 (SQLite) database. The game talks to it with
`playdate.network` (see `src/online/` in the game).

- `src/api.ts`: the HTTP API (endpoints listed at the top of the file)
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
npm run deploy                         # prints https://chess-playdate.<you>.workers.dev
```

Deployed at `https://chess-playdate.chess-playdate-server.workers.dev`
(database `chess`, id in `wrangler.toml`). After changing the server: run
`npm run db:migrate:remote` if there's a new migration, then `npm run deploy`.
A new workers.dev subdomain takes a few minutes to get its HTTPS certificate.

Then set `OnlineConfig.deployedHost` in `src/online/OnlineConfig.lua` to that
host name (without `https://`) and rebuild the game.

Try the deployed server with the bot:

```sh
SERVER=https://chess-playdate.<you>.workers.dev npm run bot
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

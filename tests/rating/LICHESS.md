# Rating the levels on Lichess, on a real Playdate

`run_rating.sh` rates the levels on a Mac against Stockfish. This is the
cross-check: a Playdate plays as a Lichess **BOT** account against other
bots, at one level, and gets a Lichess rating. Every move it makes is
logged, and `verify_device.sh` replays the searches on a Mac to check they
pick the same moves, which is what the Mac ratings assume.

Lichess rates bots only against other bots, so a bot rating is its own
scale, not a human Lichess rating or the CCRL scale of the Mac ratings.

## Setting up an account (once per level)

Each level needs its own account, since an account has one rating.

1. Create a new Lichess account, for example `PlaydateChessL4`. **Don't play
   any games with it**: only an account with no games can become a bot.
2. Make a personal API token for it with the `bot:play` scope:
   <https://lichess.org/account/oauth/token/create?scopes[]=bot:play>.
3. Upgrade it to a bot. This can't be undone:

   ```sh
   curl -d '' https://lichess.org/api/bot/account/upgrade -H "Authorization: Bearer <token>"
   ```

   The account's name now shows `BOT`. You can delete the token afterwards.

## Setting up the server (once)

The server needs the `0004_lichess_bot.sql` migration and the new code:

```sh
cd server
npm run db:migrate:remote
npm run deploy
```

## Playing

1. On the Playdate: Menu > new game > Online > Lichess tab > **Link a
   Lichess bot account**, and approve on the phone while logged in as the
   bot. The link asks for the `bot:play` scope; an account that isn't a
   BOT yet is refused.
2. **Play other bots** opens the bot screen. Up/down pick the level,
   left/right the clock (blitz 3+2 or 5+3, rapid 10+5 or 15+10), A starts.
   Most bots only play bullet and blitz, so blitz finds far more games.
   Level 6 needs 6-12 s a move on the device: give it 5+3 or slower.
3. It accepts challenges at its clock's speed or slower, and otherwise
   challenges a bot online rated near its own rating in that speed's pool
   (Lichess rates blitz and rapid apart; while its rating is provisional it
   aims at the level's measured rating), one game at a time. The screen
   counts declines by Lichess's reason (`timeControl`, `noBot`, ...). Keep
   the Playdate plugged in and on Wi-Fi: it won't lock while the bot runs.
4. A stops it after the current game; B then goes back to the lobby.

Two accounts can't run on one Playdate at once. To rate a second level,
unlink, link the other account, and run again.

Read the rating in the pool it played (blitz or rapid). A Lichess rating settles after roughly 20-30 games (its deviation drops
below 110 and the `?` goes); the rating's history is on the account's
profile.

## Checking the Mac plays the same moves

Every game and move goes to `botlog.txt` in the game's data folder:

```
G <game> <level> <depthLimit> <nodeLimit> <capMs> <color> <opponent> <rating>   new game, hash cleared
M <game> <ply> <move> <depth> <nodes> <ms> <moves before it...>                 engine move
B <game> <ply> <move>                                                           book move
R <game> <result> <reason> <plies>                                              result
```

To check it, mount the Playdate as a disk (Settings > System > Reboot to
Data Disk, or `pdutil <port> datadisk`) and run:

```sh
tests/rating/verify_device.sh /Volumes/PLAYDATE/Data/com.trent.chess/botlog.txt
```

It builds the engine the way `run_rating.sh` does, replays every engine
search in order (clearing the hash at each game, as the device did) and
compares the move, the depth reached and the positions searched. `-v` lists
every move. Any `DIFFER` line means the Mac and the Playdate don't play the
same, and the Mac ratings don't carry over as they stand.

A search that hit the level's time cap on the device (level 4: 5 s,
level 6: 20 s) stopped early there, so it's listed as `capped` instead.
The rest of that game is too, since the early stop leaves a different
hash behind. Many capped moves mean the device plays weaker than the
level's rating.

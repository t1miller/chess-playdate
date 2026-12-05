# Chess For The Playdate

## Chess Engines
- [Jester] engine by [Stephane N.B. Nguyen] ported to lua by [ChessForEva]
- [Sunfish] engine by [Thomas Ahle] ported to lua by [soumith]

## User Interface
- [Lichess] for chess [pieces] and [sounds]
- a lot of help from posts on [playdate dev forum]

## Tests
- `tests/run_unit_tests.sh` runs the plain-Lua tests in `tests/unit` (needs Lua 5.4: `brew install lua`)
- `tests/run_sim_tests.sh [output-dir]` builds a test copy of the game, runs `tests/sim` inside the Playdate Simulator, prints a report and saves screenshots. The test build uses its own bundle ID, so it never touches your real save or settings.

## Example Game Play
![chessExample1](https://github.com/t1miller/chess-playdate/assets/10984030/04dc5ea0-ee95-476c-a888-45ff0443e838)





[ChessForEva]: <http://chessforeva.blogspot.com/>
[Jester]: <https://www.chessprogramming.org/Jester>
[Stephane N.B. Nguyen]: <https://www.chessprogramming.org/St%C3%A9phane_Nguyen>
[Sunfish]: <https://github.com/thomasahle/sunfish>
[Thomas Ahle]: <https://github.com/thomasahle>
[soumith]: <https://github.com/soumith/sunfish.lua>
[Lichess]: <https://lichess.org/>
[pieces]: <https://github.com/lichess-org/lila/tree/master/public/piece>
[sounds]: <https://github.com/lichess-org/lila/tree/master/public/sound>
[playdate dev forum]: <https://devforum.play.date/>

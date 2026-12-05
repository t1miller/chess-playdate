# Numbfish for Lua: the game's chess rules

The game's rules of chess, built on a Lua port of the board and move
generation of the [numbfish](https://github.com/dimdano/numbfish) chess
engine by Dimitrios Danopoulos, itself built on
[Sunfish](https://github.com/thomasahle/sunfish) by Thomas Ahle.

The computer player is Ethereal (C, `c/ethereal`). This folder once also
held a port of numbfish's search, which was removed when it was no longer
used (see the git history).

Plain Lua 5.4 with no Playdate APIs, so it runs and is tested with desktop
Lua as well as on the Playdate.

## Files (load in this order)

| File | What it is |
|---|---|
| `Numbfish.lua` | From `numbfish.py`: board, move generation, move values, king-capture check |
| `NumbfishNotation.lua` | FEN and coordinate notation (port of parts of `tools.py`) |
| `NumbfishGame.lua` | Chess rules on top: legal moves, check, mate, stalemate, draws, under-promotion, SAN, undo, saving |
| `NumbfishBook.lua` | Polyglot opening book reader (`books/Perfect2021.bin`, from numbfish) |

On the Playdate, `import` the files in that order; elsewhere use `dofile`.
They define the global table `Numbfish`.

## Use

```lua
local game = Numbfish.Game.new()             -- or Numbfish.Game.new(fen)
game:play("e2e4")                             -- returns move info, or nil if illegal
print(game:status(), game:fen())
```

## Tests

From the repository root:

- `lua tests/unit/NumbfishRules_test.lua` checks the rules against
  python-chess: perft counts, thousands of plies of random games, and
  hand-written cases. Reference data: `tests/tools/rules_reference.py`.
- `lua tests/unit/NumbfishBook_test.lua` checks book keys and moves against
  python-chess. Reference data: `tests/tools/book_reference.py`.
- `tests/sim/Numbfish_simtest.lua` runs the same checks inside the Playdate
  Simulator, whose Lua uses 32-bit numbers (book keys are handled as two
  32-bit halves for this reason).

## License

GNU GPL v3, like numbfish and sunfish. See `LICENSE`.

# Numbfish for Lua

A Lua port of the [numbfish](https://github.com/dimdano/numbfish) chess engine
by Dimitrios Danopoulos, itself built on
[Sunfish](https://github.com/thomasahle/sunfish) by Thomas Ahle.

Only numbfish's **classical** mode is ported: piece-square-table evaluation
with the MTD-bi search. Its NNUE evaluation needs 42 MB of network weights and
can't run on a Playdate (16 MB of RAM).

Plain Lua 5.4 with no Playdate APIs, so the engine runs and is tested with
desktop Lua as well as on the Playdate.

## Files (load in this order)

| File | What it is |
|---|---|
| `Numbfish.lua` | Port of `numbfish.py`: board, move generation, evaluation, search |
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

local searcher = Numbfish.Searcher.new()
searcher:startSearch(game:position(), game:searchHistory())
for depth = 1, 5 do
    local move, score = searcher:searchDepth(depth)
    print(depth, Numbfish.moveToUci(game:position(), move), score)
end
```

`searcher.onNode`, if set, is called at every node: the game uses it to
yield to the UI and to stop searches that run out of time.

## Tests

From the repository root:

- `lua tests/unit/NumbfishSearch_test.lua` checks that the port searches
  exactly like the Python original (same move, score and node count at every
  depth). The reference data comes from `tests/tools/numbfish_reference.py`.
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

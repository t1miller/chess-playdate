#!/usr/bin/env python3
"""Picks the puzzles for the game's Puzzles mode from the Lichess puzzle
database (public domain, CC0: https://database.lichess.org/#puzzles) and
writes src/puzzles/{easy,medium,hard}.txt.

    curl -L https://database.lichess.org/lichess_db_puzzle.csv.zst | zstd -dc > lichess_db_puzzle.csv
    python3 tools/make_puzzles.py lichess_db_puzzle.csv

(Only part of the file is needed: the puzzles are in random order, so the
first few hundred thousand lines are plenty.)

Each output line is one puzzle:  id;fen;moves;rating
  fen     the position before the opponent's last move
  moves   UCI moves, space separated: the opponent's move that sets up the
          puzzle, then the solution (the player's moves and the replies)
Each file is sorted from the lowest rating to the highest, so a level gets
a little harder as you go.

The output is the same for the same input (fixed random seed).
tests/unit/Puzzles_test.lua replays every puzzle with the game's rules.
"""
import csv
import os
import random
import sys

PER_LEVEL = 200
SEED = 20261204

# rating range and longest move list (setup move included) per level
LEVELS = {
    "easy": (400, 1199, 4),     # mate in 1 or 2 / win a piece in a move or two
    "medium": (1300, 1799, 6),
    "hard": (1900, 2399, 8),
}

MIN_POPULARITY = 85      # -100..100: how many players liked it
MIN_PLAYS = 1000
MAX_RATING_DEVIATION = 90


def solver_moves(moves):
    # moves[0] is the opponent's setup move; the player has 1, 3, 5, ...
    return moves[1::2]


def usable(row):
    moves = row["Moves"].split()
    if len(moves) < 2 or len(moves) % 2 != 0:
        return False
    # the game always promotes to a queen, so the player can't underpromote
    if any(len(m) == 5 and m[4] != "q" for m in solver_moves(moves)):
        return False
    return (int(row["Popularity"]) >= MIN_POPULARITY
            and int(row["NbPlays"]) >= MIN_PLAYS
            and int(row["RatingDeviation"]) <= MAX_RATING_DEVIATION)


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    candidates = {level: [] for level in LEVELS}
    with open(sys.argv[1], newline="") as f:
        for row in csv.DictReader(f):
            if not usable(row):
                continue
            rating = int(row["Rating"])
            plies = len(row["Moves"].split())
            for level, (low, high, max_plies) in LEVELS.items():
                if low <= rating <= high and plies <= max_plies:
                    candidates[level].append(row)

    rng = random.Random(SEED)
    out_dir = os.path.join(os.path.dirname(__file__), "..", "src", "puzzles")
    os.makedirs(out_dir, exist_ok=True)
    for level, rows in candidates.items():
        if len(rows) < PER_LEVEL:
            sys.exit(f"only {len(rows)} {level} puzzles; use more of the database")
        picked = rng.sample(sorted(rows, key=lambda r: r["PuzzleId"]), PER_LEVEL)
        picked.sort(key=lambda r: (int(r["Rating"]), r["PuzzleId"]))
        path = os.path.join(out_dir, f"{level}.txt")
        with open(path, "w") as out:
            for r in picked:
                out.write(f'{r["PuzzleId"]};{r["FEN"]};{r["Moves"]};{r["Rating"]}\n')
        print(f"{level}: {len(rows)} candidates, wrote {PER_LEVEL} to {os.path.relpath(path)} "
              f"(ratings {picked[0]['Rating']}-{picked[-1]['Rating']})")


if __name__ == "__main__":
    main()

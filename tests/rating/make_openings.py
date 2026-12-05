#!/usr/bin/env python3
"""Opening positions for rating matches: random walks through the game's own
opening book (Perfect2021), weighted by the book's move weights, so the
matches start from the kind of openings the game plays.

Usage (needs python-chess):

    python3 tests/rating/make_openings.py src/engine/numbfish/books/Perfect2021.bin out.epd [count] [plies]
"""
import random
import sys

import chess
import chess.polyglot


def walk(reader, rng, plies):
    board = chess.Board()
    for _ in range(plies):
        entries = list(reader.find_all(board))
        if not entries:
            return None
        total = sum(e.weight for e in entries)
        pick = rng.uniform(0, total)
        for e in entries:
            pick -= e.weight
            if pick <= 0:
                break
        board.push(e.move)
    return board


def main():
    book, out = sys.argv[1], sys.argv[2]
    count = int(sys.argv[3]) if len(sys.argv) > 3 else 400
    plies = int(sys.argv[4]) if len(sys.argv) > 4 else 8
    rng = random.Random(2026)
    seen = set()
    with chess.polyglot.open_reader(book) as reader:
        for _ in range(count * 50):
            if len(seen) >= count:
                break
            board = walk(reader, rng, plies)
            if board is not None and not board.is_game_over():
                seen.add(board.epd())
    with open(out, "w") as f:
        for epd in sorted(seen):
            f.write(epd + "\n")
    print(f"{len(seen)} openings ({plies} plies from the book) -> {out}")


if __name__ == "__main__":
    main()

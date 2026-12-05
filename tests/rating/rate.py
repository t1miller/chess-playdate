#!/usr/bin/env python3
"""Ratings from a rating match's games (tests/rating/run_rating.sh).

Engines named "sf<Elo>" are Stockfish with UCI_LimitStrength at that Elo and
are the anchors; the other engines get the ratings that best explain all the
results, against the anchors and each other (maximum likelihood, the Elo
model, a draw counting as half a win), with 95% intervals. Games between the
other engines let a setting weaker than the lowest anchor be rated too.

Usage: python3 tests/rating/rate.py games.pgn
"""
import math
import re
import sys
from collections import defaultdict

SCORE = {"1-0": 1.0, "0-1": 0.0, "1/2-1/2": 0.5}
LN10_400 = math.log(10) / 400


def expected(r, opp):
    return 1 / (1 + 10 ** ((opp - r) / 400))


def read_games(path):
    games = []
    tags = {}
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            m = re.match(r'\[(\w+) "(.*)"\]', line)
            if m:
                tags[m.group(1)] = m.group(2)
            elif line.strip() == "" and "Result" in tags:
                if tags["Result"] in SCORE:
                    games.append((tags["White"], tags["Black"], SCORE[tags["Result"]]))
                tags = {}
    if "Result" in tags and tags["Result"] in SCORE:
        games.append((tags["White"], tags["Black"], SCORE[tags["Result"]]))
    return games


def anchor_elo(name):
    m = re.fullmatch(r"sf(\d+)", name)
    return int(m.group(1)) if m else None


def fit(games):
    """Ratings for every non-anchor engine, from all games (against the
    anchors and against each other), anchors held at their Elo. Returns
    {engine: (Elo, half-width of 95% interval)}."""
    engines = sorted({e for g in games for e in g[:2] if anchor_elo(e) is None})
    elo = {e: 1500.0 for e in engines}

    def rating(e):
        a = anchor_elo(e)
        return float(a) if a is not None else elo[e]

    def stats(e):
        grad = info = 0.0
        for white, black, score in games:
            if e not in (white, black):
                continue
            opp, s = (black, score) if white == e else (white, 1 - score)
            p = expected(rating(e), rating(opp))
            grad += (s - p) * LN10_400
            info += p * (1 - p) * LN10_400 ** 2
        return grad, info

    # one engine at a time, holding the others, until nothing moves
    for _ in range(500):
        biggest = 0.0
        for e in engines:
            grad, info = stats(e)
            if info == 0:
                continue
            step = max(-200, min(200, grad / info))
            elo[e] += step
            biggest = max(biggest, abs(step))
        if biggest < 0.01:
            break
    result = {}
    for e in engines:
        _, info = stats(e)
        result[e] = (elo[e], 1.96 / math.sqrt(info) if info > 0 else float("inf"))
    return result


def main():
    games = read_games(sys.argv[1])
    table = defaultdict(lambda: [0, 0, 0])  # (engine, anchor) -> wins, draws, losses
    scores = defaultdict(list)
    for white, black, score in games:
        for me, opp, s in ((white, black, score), (black, white, 1 - score)):
            if anchor_elo(me) is None:
                scores[me].append(s)
                if anchor_elo(opp) is not None:
                    table[me, opp][0 if s == 1 else 1 if s == 0.5 else 2] += 1
    # an engine that won or lost every game has no finite rating
    unbounded = {e for e, ss in scores.items() if all(x == 1 for x in ss) or all(x == 0 for x in ss)}
    ratings = fit([g for g in games if g[0] not in unbounded and g[1] not in unbounded])
    anchors = sorted({o for (_, o) in table}, key=anchor_elo)
    print(f"{len(games)} games\n")
    print(f"{'engine':<14}{'Elo':>6}  {'95%':>6}  {'games':>5}   " + "  ".join(f"{a:>9}" for a in anchors))
    order = sorted(scores, key=lambda e: ratings.get(e, (-1e9 if all(x == 0 for x in scores[e]) else 1e9, 0))[0])
    for engine in order:
        cells = "  ".join(f"{'%d/%d/%d' % tuple(table[engine, a]):>9}" for a in anchors)
        if engine in ratings:
            elo, err = ratings[engine]
            print(f"{engine:<14}{elo:>6.0f}  ±{err:>5.0f}  {len(scores[engine]):>5}   {cells}")
        else:
            what = "won every game" if all(x == 1 for x in scores[engine]) else "lost every game"
            print(f"{engine:<14}{'?':>6}  {'':>6}  {len(scores[engine]):>5}   {cells}  ({what})")
    print("\ncells: wins/draws/losses against Stockfish at that Elo (CCRL Blitz scale);")
    print("ratings also use the games between the Playdate settings")


if __name__ == "__main__":
    main()

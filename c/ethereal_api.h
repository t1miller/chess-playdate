// A small C interface to the Ethereal chess engine (c/ethereal), used by
// the Playdate Lua glue (c/main.c) and by the desktop tests (tests/c).
// Plain C, no Playdate APIs.

#pragma once

#include <stdint.h>

typedef struct EtherealResult {
    char move[6];      // best move in coordinate notation, e.g. "e2e4", "a7a8q"
    int depth;         // deepest completed iteration
    int score;         // centipawns, from the side to move's point of view
    uint64_t nodes;    // positions searched
    int elapsedMs;     // time spent
} EtherealResult;

// Set up the engine's tables. hashMegabytes is the transposition table size
// (2 MB minimum). Call once before anything else.
void ethereal_init(int hashMegabytes);

// Forget everything learned in previous searches (new game).
void ethereal_new_game(void);

// Search for the best move in the position reached by playing `moves`
// (space-separated coordinate notation, e.g. "e2e4 e7e5"; NULL or "" for
// none) from `fen`. Passing the game's moves rather than just its current
// FEN lets the engine see repetitions. Stops after timeLimitMs
// milliseconds or at depthLimit, whichever comes first (0 = no limit, but
// at least one must be set). Returns 0 on success, -1 if the side to move
// has no legal moves, no limit was given, or a move isn't legal.
int ethereal_best_move(const char *fen, const char *moves, int timeLimitMs, int depthLimit, EtherealResult *result);

// Number of legal move sequences of the given depth (for testing).
uint64_t ethereal_perft(const char *fen, int depth);

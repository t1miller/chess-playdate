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

// Search a position (FEN) for its best move. Stops after timeLimitMs
// milliseconds or at depthLimit, whichever comes first (0 = no limit, but
// at least one of them must be set). Returns 0 on success, -1 if the side
// to move has no legal moves or no limit was given.
int ethereal_best_move(const char *fen, int timeLimitMs, int depthLimit, EtherealResult *result);

// Number of legal move sequences of the given depth (for testing).
uint64_t ethereal_perft(const char *fen, int depth);

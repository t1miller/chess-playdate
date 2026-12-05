// A small C interface to the Ethereal chess engine (c/ethereal), used by
// the Playdate Lua glue (c/main.c) and by the desktop tests (tests/c).
// Plain C, no Playdate APIs.
//
// All engine work runs on the engine task's own stack (c/engine_task.h):
// the Playdate's game stack (~10 KB) is too small for a chess search.

#pragma once

#include <stdint.h>

typedef struct EtherealResult {
    char move[6];      // best move in coordinate notation, e.g. "e2e4", "a7a8q"
    int depth;         // deepest completed iteration
    int score;         // centipawns, from the side to move's point of view
    uint64_t nodes;    // positions searched
    int elapsedMs;     // time spent, including pauses
} EtherealResult;

// Set up the engine's tables. hashMegabytes is the transposition table size
// (2 MB minimum). Call once before anything else.
void ethereal_init(int hashMegabytes);

// Forget everything learned in previous searches (new game). Cancels a
// search in progress.
void ethereal_new_game(void);

// Search for the best move in the position reached by playing `moves`
// (space-separated coordinate notation, e.g. "e2e4 e7e5"; NULL or "" for
// none) from `fen`. Passing the game's moves rather than just its current
// FEN lets the engine see repetitions. Stops after timeLimitMs
// milliseconds or at depthLimit, whichever comes first (0 = no limit, but
// at least one must be set). Runs to completion. Returns 0 on success, -1
// if the side to move has no legal moves, no limit was given, a move isn't
// legal, or a search is already in progress.
int ethereal_best_move(const char *fen, const char *moves, int timeLimitMs, int depthLimit, EtherealResult *result);

// The same search, but run a slice at a time so the game keeps drawing:
// start it, then call ethereal_search_step() once per frame.
// Returns -1 if a search is already in progress or no limit was given.
int ethereal_search_start(const char *fen, const char *moves, int timeLimitMs, int depthLimit);

// Continue the search for about sliceMs milliseconds. Returns 1 while it is
// still thinking, 0 when it has finished (result filled in), -1 if it
// failed (no legal moves, illegal move in the list) or there is no search.
int ethereal_search_step(int sliceMs, EtherealResult *result);

// How a search in progress is going, between ethereal_search_step() calls:
// the best move and score of its deepest completed iteration so far (move
// "" before the first one), positions searched and time so far. Returns -1
// if no search is running.
int ethereal_search_progress(EtherealResult *result);

// Stop a search in progress (its result is discarded).
void ethereal_search_cancel(void);

// 1 while a search started with ethereal_search_start is unfinished.
int ethereal_search_active(void);

// The legal moves in the position reached by playing `moves` from `fen`,
// written to `out` as space-separated coordinate notation ("e2e4 g1f3").
// Promotions are listed once, as a queen ("a7a8q"), like the Lua rules
// (src/engine/numbfish/NumbfishGame.lua). Runs on the caller's stack (a
// few hundred bytes; the board is static), so it can be used while a
// search is paused. Returns the number of moves, or -1 if `moves` has an
// illegal move or `out` (outSize bytes) is too small.
int ethereal_legal_moves(const char *fen, const char *moves, char *out, int outSize);

// Stop searches after about `nodes` positions (checked every 16), keeping
// the last completed iteration, as a time limit does; 0 for no limit. A
// search still needs a time or depth limit too. For matching the Playdate's
// strength on a faster computer, where the same time searches far more
// (tests/rating).
void ethereal_set_node_limit(uint64_t nodes);

// Number of legal move sequences of the given depth (for testing).
uint64_t ethereal_perft(const char *fen, int depth);

// See ethereal_api.h. Ethereal is free software under the GNU GPL v3
// (c/ethereal/LICENSE); this file is part of the same combined work.

#include <stdlib.h>
#include <string.h>

#include "ethereal_api.h"
#include "engine_task.h"

#include "ethereal/board.h"
#include "ethereal/evaluate.h"
#include "ethereal/move.h"
#include "ethereal/movegen.h"
#include "ethereal/network.h"
#include "ethereal/nneval.h"
#include "ethereal/attacks.h"
#include "ethereal/masks.h"
#include "ethereal/search.h"
#include "ethereal/thread.h"
#include "ethereal/time.h"
#include "ethereal/transposition.h"
#include "ethereal/types.h"
#include "ethereal/uci.h"
#include "ethereal/zobrist.h"

extern PKNetwork PKNN;  // network.c

static Thread *threads = NULL;

// --- pausing -------------------------------------------------------------

// 0 = never pause (searches that run to completion)
static int sliceMs = 0;
static double sliceStart = 0;

// 0 = no limit (see ethereal_set_node_limit)
static uint64_t nodeLimit = 0;

void ethereal_set_node_limit(uint64_t nodes) {
    nodeLimit = nodes;
}

// called by the search every 16 nodes (see c/ethereal/search.c)
void etherealPlatformPoll(void) {
    if (nodeLimit > 0 && threads != NULL && threads->nodes >= nodeLimit) {
        // like running out of time: the search keeps its last full iteration
        ABORT_SIGNAL = 1;
    }
    if (sliceMs > 0 && engine_task_inside() && getRealTime() - sliceStart >= sliceMs) {
        engine_task_yield();
        // resumed: ethereal_search_step() set a new slice
    }
}

// --- the search job, run on the engine task --------------------------------

static struct {
    char fen[128];
    char *moves;          // owned copy of the move list
    int timeLimitMs, depthLimit;
    int status;           // 0 = found a move, -1 = failed
    double startedAt;     // when the search started (getRealTime)
    int cancelled;
    EtherealResult result;
} job;

// Play the moves in `list` on the board, like Ethereal's uciPosition().
// Returns 0, or -1 if a move isn't legal.
static int applyMoveList(Board *board, const char *list) {
    uint16_t moves[MAX_MOVES];
    char moveStr[6], testStr[6];
    Undo undo[1];
    const char *ptr = list;
    while (ptr != NULL && *ptr != '\0') {
        while (*ptr == ' ') ptr++;
        if (*ptr == '\0') break;
        int len = 0;
        while (ptr[len] != '\0' && ptr[len] != ' ') len++;
        if (len < 4 || len > 5) return -1;
        memcpy(moveStr, ptr, len);
        moveStr[len] = '\0';
        ptr += len;

        int size = genAllLegalMoves(board, moves), found = 0;
        for (int i = 0; i < size && !found; i++) {
            moveToString(moves[i], testStr, board->chess960);
            if (strcmp(moveStr, testStr) == 0) {
                applyMove(board, moves[i], undo);
                found = 1;
            }
        }
        if (!found) return -1;

        // As in uciPosition(): reset the history with the fifty-move
        // counter, keeping only positions that could still repeat
        if (board->halfMoveCounter == 0)
            board->numMoves = 0;
    }
    return 0;
}

static void searchTask(void *unused) {
    (void) unused;
    Board board;
    uint16_t moves[MAX_MOVES], best = NONE_MOVE, ponder = NONE_MOVE;
    EtherealResult *result = &job.result;
    memset(result, 0, sizeof(*result));
    job.status = -1;

    if (job.cancelled) return;
    boardFromFEN(&board, job.fen, 0);
    if (applyMoveList(&board, job.moves) != 0) return;
    if (genAllLegalMoves(&board, moves) == 0) return;

    double start = getRealTime();
    Limits limits;
    memset(&limits, 0, sizeof(limits));
    limits.start = start;
    limits.limitedByTime = job.timeLimitMs > 0;
    limits.timeLimit = job.timeLimitMs;
    limits.limitedByDepth = job.depthLimit > 0;
    limits.depthLimit = job.depthLimit;
    limits.multiPV = 1;

    getBestMove(threads, &board, &limits, &best, &ponder);
    if (job.cancelled || best == NONE_MOVE) return;

    moveToString(best, result->move, 0);
    result->depth = LAST_SEARCH_DEPTH;
    result->score = LAST_SEARCH_SCORE;
    result->nodes = nodesSearchedThreadPool(threads);
    result->elapsedMs = (int) (getRealTime() - start);
    job.status = 0;
}

static int prepareJob(const char *fen, const char *moves, int timeLimitMs, int depthLimit) {
    if (engine_task_active()) return -1;
    if (timeLimitMs <= 0 && depthLimit <= 0) return -1;
    if (fen == NULL || strlen(fen) >= sizeof(job.fen)) return -1;
    strcpy(job.fen, fen);
    free(job.moves);
    job.moves = strdup(moves ? moves : "");
    if (job.moves == NULL) return -1;
    job.timeLimitMs = timeLimitMs;
    job.depthLimit = depthLimit;
    job.cancelled = 0;
    job.status = -1;
    job.startedAt = getRealTime();
    // until the new search sets them, progress must not show the last one's
    if (threads != NULL) {
        threads->info = NULL;
        threads->nodes = 0;
    }
    return 0;
}

// --- public API --------------------------------------------------------------

static int initMegabytes;

static void initTask(void *unused) {
    (void) unused;
    initAttacks(); initMasks(); initEval();
    initSearch(); initZobrist(); initTT(initMegabytes);
    initPKNetwork(&PKNN); initEndgameNNs();
    threads = createThreadPool(1);
}

void ethereal_init(int hashMegabytes) {
    if (threads != NULL) return;
    initMegabytes = hashMegabytes < 2 ? 2 : hashMegabytes;
    sliceMs = 0;
    engine_task_run(initTask, NULL);
}

void ethereal_new_game(void) {
    ethereal_search_cancel();
    resetThreadPool(threads);
    clearTT();
}

int ethereal_best_move(const char *fen, const char *moves, int timeLimitMs, int depthLimit, EtherealResult *result) {
    memset(result, 0, sizeof(*result));
    if (prepareJob(fen, moves, timeLimitMs, depthLimit) != 0) return -1;
    sliceMs = 0;
    engine_task_run(searchTask, NULL);
    *result = job.result;
    return job.status;
}

int ethereal_search_start(const char *fen, const char *moves, int timeLimitMs, int depthLimit) {
    if (prepareJob(fen, moves, timeLimitMs, depthLimit) != 0) return -1;
    return engine_task_start(searchTask, NULL);
}

int ethereal_search_progress(EtherealResult *result) {
    memset(result, 0, sizeof(*result));
    if (!engine_task_active() || threads == NULL) return -1;
    // the search's SearchInfo lives on the paused engine task's stack;
    // info is NULL until getBestMove() has set the search up
    SearchInfo *info = threads->info;
    if (info != NULL && info->depth > 0) {
        moveToString(info->bestMoves[info->depth], result->move, 0);
        result->depth = info->depth;
        result->score = info->values[info->depth];
    }
    result->nodes = threads->nodes;
    result->elapsedMs = (int) (getRealTime() - job.startedAt);
    return 0;
}

int ethereal_search_step(int slice, EtherealResult *result) {
    memset(result, 0, sizeof(*result));
    if (!engine_task_active()) return -1;
    sliceMs = slice > 0 ? slice : 1;
    sliceStart = getRealTime();
    if (engine_task_resume()) return 1;
    *result = job.result;
    return job.status;
}

void ethereal_search_cancel(void) {
    if (!engine_task_active()) return;
    job.cancelled = 1;
    ABORT_SIGNAL = 1;
    sliceMs = 0;
    while (engine_task_resume()) { }
}

int ethereal_search_active(void) {
    return engine_task_active();
}

int ethereal_legal_moves(const char *fen, const char *moves, char *out, int outSize) {
    static Board board;
    static uint16_t legal[MAX_MOVES];
    char str[6];
    boardFromFEN(&board, fen, 0);
    if (applyMoveList(&board, moves) != 0) return -1;
    int size = genAllLegalMoves(&board, legal), count = 0, used = 0;
    if (outSize < 1) return -1;
    out[0] = '\0';
    for (int i = 0; i < size; i++) {
        moveToString(legal[i], str, board.chess960);
        // one promotion per square, as a queen
        if (str[4] != '\0' && str[4] != 'q') continue;
        int len = (int) strlen(str);
        if (used + len + 2 > outSize) return -1;
        if (used > 0) out[used++] = ' ';
        memcpy(out + used, str, len + 1);
        used += len;
        count++;
    }
    return count;
}

static struct { const char *fen; int depth; uint64_t nodes; } perftJob;

static void perftTask(void *unused) {
    (void) unused;
    Board board;
    boardFromFEN(&board, perftJob.fen, 0);
    perftJob.nodes = perft(&board, perftJob.depth);
}

uint64_t ethereal_perft(const char *fen, int depth) {
    perftJob.fen = fen;
    perftJob.depth = depth;
    perftJob.nodes = 0;
    sliceMs = 0;
    if (engine_task_run(perftTask, NULL) != 0) return 0;
    return perftJob.nodes;
}

// Diagnostics: perft on the caller's stack instead of the engine task's,
// to compare the two. The board is static to keep the stack small.
uint64_t ethereal_perft_here(const char *fen, int depth) {
    static Board board;
    boardFromFEN(&board, fen, 0);
    return perft(&board, depth);
}

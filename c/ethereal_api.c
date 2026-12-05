// See ethereal_api.h. Ethereal is free software under the GNU GPL v3
// (c/ethereal/LICENSE); this file is part of the same combined work.

#include <string.h>

#include "ethereal_api.h"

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

void ethereal_init(int hashMegabytes) {
    if (threads != NULL) return;
    initAttacks(); initMasks(); initEval();
    initSearch(); initZobrist(); initTT(hashMegabytes < 2 ? 2 : hashMegabytes);
    initPKNetwork(&PKNN); initEndgameNNs();
    threads = createThreadPool(1);
}

void ethereal_new_game(void) {
    resetThreadPool(threads);
    clearTT();
}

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

int ethereal_best_move(const char *fen, const char *moveList, int timeLimitMs, int depthLimit, EtherealResult *result) {
    Board board;
    uint16_t moves[MAX_MOVES], best = NONE_MOVE, ponder = NONE_MOVE;
    memset(result, 0, sizeof(*result));

    if (timeLimitMs <= 0 && depthLimit <= 0) return -1;

    boardFromFEN(&board, fen, 0);
    if (applyMoveList(&board, moveList) != 0) return -1;
    int legal = genAllLegalMoves(&board, moves);
    if (legal == 0) return -1;

    double start = getRealTime();
    Limits limits;
    memset(&limits, 0, sizeof(limits));
    limits.start = start;
    limits.limitedByTime = timeLimitMs > 0;
    limits.timeLimit = timeLimitMs;
    limits.limitedByDepth = depthLimit > 0;
    limits.depthLimit = depthLimit;
    limits.multiPV = 1;

    getBestMove(threads, &board, &limits, &best, &ponder);

    moveToString(best, result->move, 0);
    result->depth = LAST_SEARCH_DEPTH;
    result->score = LAST_SEARCH_SCORE;
    result->nodes = nodesSearchedThreadPool(threads);
    result->elapsedMs = (int) (getRealTime() - start);
    return 0;
}

uint64_t ethereal_perft(const char *fen, int depth) {
    Board board;
    boardFromFEN(&board, fen, 0);
    return perft(&board, depth);
}

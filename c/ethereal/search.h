/*
  Ethereal is a UCI chess playing engine authored by Andrew Grant.
  <https://github.com/AndyGrant/Ethereal>     <andrew@grantnet.us>

  Ethereal is free software: you can redistribute it and/or modify
  it under the terms of the GNU General Public License as published by
  the Free Software Foundation, either version 3 of the License, or
  (at your option) any later version.

  Ethereal is distributed in the hope that it will be useful,
  but WITHOUT ANY WARRANTY; without even the implied warranty of
  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
  GNU General Public License for more details.

  You should have received a copy of the GNU General Public License
  along with this program.  If not, see <http://www.gnu.org/licenses/>.
*/

#pragma once

#include <stdint.h>

#include "types.h"
#include "movepicker.h" // PLAYDATE: for SearchFrame

struct SearchInfo {
    int depth, values[MAX_PLY];
    uint16_t bestMoves[MAX_PLY], ponderMoves[MAX_PLY];
    double startTime, idealUsage, maxAlloc, maxUsage;
    int pvFactor;
};

struct PVariation {
    uint16_t line[MAX_PLY];
    int length;
};

// PLAYDATE: called every 16 nodes; supplied by c/ethereal_api.c, it may
// pause the search to give the game a frame
void etherealPlatformPoll(void);

// PLAYDATE: set to stop a search early (see search.c)
extern volatile int ABORT_SIGNAL;

// PLAYDATE: results of the last completed iteration (see search.c)
extern int LAST_SEARCH_DEPTH, LAST_SEARCH_SCORE;

// PLAYDATE: the Playdate's stack is ~60 KB, too small for Ethereal's
// per-ply buffers (~3 KB in search()). Each search/qsearch/singularity
// call takes one of these preallocated frames instead. Nesting is at most
// two calls per ply plus one, hence 2 * MAX_PLY + 8.
struct SearchFrame {
    MovePicker movePicker;
    PVariation lpv;
    uint16_t quietsTried[MAX_MOVES], capturesTried[MAX_MOVES];
};
enum { SEARCH_FRAMES = 2 * MAX_PLY + 8 };

void initSearch();
void getBestMove(Thread *threads, Board *board, Limits *limits, uint16_t *best, uint16_t *ponder);
void* iterativeDeepening(void *vthread);
void aspirationWindow(Thread *thread);
int search(Thread *thread, PVariation *pv, int alpha, int beta, int depth);
int qsearch(Thread *thread, PVariation *pv, int alpha, int beta);
int staticExchangeEvaluation(Board *board, uint16_t move, int threshold);
int singularity(Thread *thread, MovePicker *mp, int ttValue, int depth, int beta);

static const int WindowDepth   = 5;
static const int WindowSize    = 10;
static const int WindowTimerMS = 2500;

static const int CurrmoveTimerMS = 2500;

static const int BetaPruningDepth = 8;
static const int BetaMargin = 85;

static const int NullMovePruningDepth = 2;

static const int ProbCutDepth = 5;
static const int ProbCutMargin = 80;

static const int FutilityMargin = 65;
static const int FutilityMarginNoHistory = 210;
static const int FutilityPruningDepth = 8;
static const int FutilityPruningHistoryLimit[] = { 12000, 6000 };

static const int CounterMovePruningDepth[] = { 3, 2 };
static const int CounterMoveHistoryLimit[] = { 0, -1000 };

static const int FollowUpMovePruningDepth[] = { 3, 2 };
static const int FollowUpMoveHistoryLimit[] = { -2000, -4000 };

static const int LateMovePruningDepth = 8;
static const int LateMovePruningCounts[2][9] = {
    {  0,  3,  4,  6, 10, 14, 19, 25, 31},
    {  0,  5,  7, 11, 17, 26, 36, 48, 63},
};

static const int SEEPruningDepth = 9;
static const int SEEQuietMargin = -64;
static const int SEENoisyMargin = -19;
static const int SEEPieceValues[] = {
     100,  450,  450,  675,
    1300,    0,    0,    0,
};

static const int HistexLimit = 10000;

static const int QSSeeMargin = 110;
static const int QSDeltaMargin = 150;

static const int SingularQuietLimit = 6;
static const int SingularTacticalLimit = 3;

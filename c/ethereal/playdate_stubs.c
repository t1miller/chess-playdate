/*
  PLAYDATE: stand-ins for the parts of Ethereal not built for the Playdate.

  - The UCI front end (uci.c) isn't compiled; the game asks for moves
    through ethereal_api.c instead, so search reports are dropped.
  - Syzygy endgame tablebases (syzygy.c, pyrrhic/) need gigabytes of files,
    so every probe reports "not found".

  Ethereal is free software under the GNU GPL v3 (see LICENSE).
*/

#include <stdint.h>

#include "board.h"
#include "pyrrhic/tbprobe.h"
#include "syzygy.h"
#include "types.h"
#include "uci.h"

void uciReport(Thread *threads, int alpha, int beta, int value) {
    (void) threads; (void) alpha; (void) beta; (void) value;
}

void uciReportCurrentMove(Board *board, uint16_t move, int currmove, int depth) {
    (void) board; (void) move; (void) currmove; (void) depth;
}

int tablebasesProbeDTZ(Board *board, Limits *limits, uint16_t *best, uint16_t *ponder) {
    (void) board; (void) limits; (void) best; (void) ponder;
    return 0;
}

unsigned tablebasesProbeWDL(Board *board, int depth, int height) {
    (void) board; (void) depth; (void) height;
    return TB_RESULT_FAILED;
}

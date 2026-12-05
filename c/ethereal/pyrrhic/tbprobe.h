/*
  PLAYDATE: minimal stand-in for Pyrrhic's tbprobe.h. Syzygy tablebases
  aren't used on the Playdate (see playdate_stubs.c); search.c only needs
  these result codes.
*/

#pragma once

#define TB_LOSS             0       /* LOSS */
#define TB_DRAW             2       /* DRAW */
#define TB_WIN              4       /* WIN  */
#define TB_RESULT_FAILED    0xFFFFFFFF

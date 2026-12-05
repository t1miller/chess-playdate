// Playdate entry point for the game's C code: makes the Ethereal chess
// engine (c/ethereal, via c/ethereal_api.c) callable from Lua as
//
//   ethereal.init(hashMegabytes)
//   ethereal.newGame()
//   ethereal.bestMove(fen, moves, timeLimitMs, depthLimit)
//       moves: the game's moves from fen, "e2e4 e7e5 ..." ("" for none)
//       -> move ("e2e4"), depth, score (centipawns), nodes, elapsedMs
//       -> nil if there are no legal moves or a move isn't legal
//   ethereal.perft(fen, depth) -> number of leaf positions
//
// Ethereal is free software under the GNU GPL v3 (c/ethereal/LICENSE).

#include <stdint.h>

#include "pd_api.h"
#include "ethereal_api.h"

static PlaydateAPI *pd = NULL;

// the engine's clock (see c/ethereal/time.c)
unsigned int etherealPlatformTimeMs(void) {
    return pd->system->getCurrentTimeMilliseconds();
}

static int lua_init(lua_State *L) {
    (void) L;
    int megabytes = pd->lua->getArgCount() >= 1 ? pd->lua->getArgInt(1) : 2;
    ethereal_init(megabytes);
    return 0;
}

static int lua_newGame(lua_State *L) {
    (void) L;
    ethereal_new_game();
    return 0;
}

static int lua_bestMove(lua_State *L) {
    (void) L;
    const char *fen = pd->lua->getArgString(1);
    const char *moves = pd->lua->getArgString(2);
    int timeLimitMs = pd->lua->getArgInt(3);
    int depthLimit = pd->lua->getArgInt(4);
    EtherealResult r;
    if (fen == NULL || ethereal_best_move(fen, moves, timeLimitMs, depthLimit, &r) != 0) {
        pd->lua->pushNil();
        return 1;
    }
    pd->lua->pushString(r.move);
    pd->lua->pushInt(r.depth);
    pd->lua->pushInt(r.score);
    // Lua numbers are 32-bit on the Playdate; node counts fit comfortably
    pd->lua->pushInt((int) r.nodes);
    pd->lua->pushInt(r.elapsedMs);
    return 5;
}

static int lua_perft(lua_State *L) {
    (void) L;
    pd->lua->pushInt((int) ethereal_perft(pd->lua->getArgString(1), pd->lua->getArgInt(2)));
    return 1;
}

#ifdef _WINDLL
__declspec(dllexport)
#endif
int eventHandler(PlaydateAPI *playdate, PDSystemEvent event, uint32_t arg) {
    (void) arg;
    if (event == kEventInitLua) {
        pd = playdate;
        const char *err;
        const struct { lua_CFunction fn; const char *name; } functions[] = {
            { lua_init, "ethereal.init" },
            { lua_newGame, "ethereal.newGame" },
            { lua_bestMove, "ethereal.bestMove" },
            { lua_perft, "ethereal.perft" },
        };
        for (size_t i = 0; i < sizeof(functions) / sizeof(functions[0]); i++) {
            if (!pd->lua->addFunction(functions[i].fn, functions[i].name, &err))
                pd->system->logToConsole("ethereal: can't add %s: %s", functions[i].name, err);
        }
    }
    return 0;
}

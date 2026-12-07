// Playdate entry point for the game's C code: makes the Ethereal chess
// engine (c/ethereal, via c/ethereal_api.c) callable from Lua as
//
//   ethereal.init(hashMegabytes)
//   ethereal.newGame()
//   ethereal.bestMove(fen, moves, timeLimitMs, depthLimit[, nodeLimit])
//       moves: the game's moves from fen, "e2e4 e7e5 ..." ("" for none)
//       -> move ("e2e4"), depth, score (centipawns), nodes, elapsedMs
//       -> nil if there are no legal moves or a move isn't legal
//   ethereal.startSearch(fen, moves, timeLimitMs, depthLimit[, nodeLimit]) -> true/false
//   ethereal.stepSearch(sliceMs)
//       -> false while still thinking (call again next frame)
//       -> move, depth, score, nodes, elapsedMs when done; nil if it failed
//   ethereal.searchProgress()
//       -> move so far ("" before the first iteration), depth, score, nodes,
//          elapsedMs of the search in progress; nil if none
//   ethereal.cancelSearch()
//
// bestMove and startSearch take an optional 5th argument, nodeLimit: stop
// after searching that many positions, keeping the last full iteration like
// running out of time (0 or none: no limit).
//   ethereal.perft(fen, depth) -> number of leaf positions
//
// The engine runs on its own stack (c/engine_task.c): the game stack on the
// device is only ~10 KB. startSearch/stepSearch let a search run a slice
// per frame, so the game keeps drawing while the computer thinks.
//
// Ethereal is free software under the GNU GPL v3 (c/ethereal/LICENSE).

#include <stdint.h>

#include "pd_api.h"
#include "ethereal_api.h"

static PlaydateAPI *pd = NULL;

static int pushResult(int status, EtherealResult *r);

// the optional nodeLimit argument: every search sets it, so a limit never
// carries over to the next one
static void setNodeLimitArg(int arg) {
    int nodes = pd->lua->getArgCount() >= arg && pd->lua->getArgType(arg, NULL) != kTypeNil
        ? pd->lua->getArgInt(arg) : 0;
    ethereal_set_node_limit(nodes > 0 ? (uint64_t) nodes : 0);
}

// the engine's clock (see c/ethereal/time.c)
unsigned int etherealPlatformTimeMs(void) {
    return pd->system->getCurrentTimeMilliseconds();
}

#if TARGET_PLAYDATE
// Newer Arm GNU toolchains (12 and up, as CI uses) ship a newlib whose
// setjmp (c/engine_task.c) refers to the C++ unwinder and whose assert calls
// abort. The device has neither the unwind tables (the SDK's linker script
// drops them) nor _exit/_kill/_getpid, so linking those in fails. These
// stand-ins keep them out; none is called in normal play.
void abort(void) {
    if (pd) pd->system->error("abort");
    for (;;) {}
}

int __aeabi_unwind_cpp_pr0(int state, void *ucbp, void *context) {
    (void) state; (void) ucbp; (void) context;
    return 9; // _URC_FAILURE: there are no exceptions to unwind
}

int __aeabi_unwind_cpp_pr1(int state, void *ucbp, void *context) {
    (void) state; (void) ucbp; (void) context;
    return 9;
}
#endif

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
    setNodeLimitArg(5);
    EtherealResult r;
    int status = fen == NULL ? -1 : ethereal_best_move(fen, moves, timeLimitMs, depthLimit, &r);
    // Lua numbers are 32-bit on the Playdate; node counts fit comfortably
    return pushResult(status, &r);
}

static int pushResult(int status, EtherealResult *r) {
    if (status != 0) {
        pd->lua->pushNil();
        return 1;
    }
    pd->lua->pushString(r->move);
    pd->lua->pushInt(r->depth);
    pd->lua->pushInt(r->score);
    pd->lua->pushInt((int) r->nodes);
    pd->lua->pushInt(r->elapsedMs);
    return 5;
}

static int lua_startSearch(lua_State *L) {
    (void) L;
    setNodeLimitArg(5);
    int ok = ethereal_search_start(pd->lua->getArgString(1), pd->lua->getArgString(2),
        pd->lua->getArgInt(3), pd->lua->getArgInt(4)) == 0;
    pd->lua->pushBool(ok);
    return 1;
}

static int lua_stepSearch(lua_State *L) {
    (void) L;
    EtherealResult r;
    int status = ethereal_search_step(pd->lua->getArgInt(1), &r);
    if (status == 1) {
        pd->lua->pushBool(0);
        return 1;
    }
    return pushResult(status, &r);
}

static int lua_searchProgress(lua_State *L) {
    (void) L;
    EtherealResult r;
    return pushResult(ethereal_search_progress(&r), &r);
}

static int lua_cancelSearch(lua_State *L) {
    (void) L;
    ethereal_search_cancel();
    return 0;
}

// --- diagnostics: is code slower on the engine task's stack? ----------------

static volatile int benchSink;

// recursive work with stack traffic, like a search
static int __attribute__((noinline)) benchRecurse(int depth, int seed) {
    int local[32];
    for (int i = 0; i < 32; i++) local[i] = seed * 31 + i;
    int sum = 0;
    if (depth > 0)
        for (int k = 0; k < 2; k++) sum += benchRecurse(depth - 1, local[k * 7]);
    for (int i = 0; i < 32; i++) sum += local[i] ^ (sum >> 3);
    return sum;
}

static int benchDepth;
static void benchTask(void *unused) {
    (void) unused;
    benchSink = benchRecurse(benchDepth, 1);
}

#include "engine_task.h"

// ethereal.benchStack(depth, onTask) -> milliseconds for 2^depth calls
static int lua_benchStack(lua_State *L) {
    (void) L;
    benchDepth = pd->lua->getArgInt(1);
    int onTask = pd->lua->getArgBool(2);
    unsigned start = pd->system->getCurrentTimeMilliseconds();
    if (onTask) engine_task_run(benchTask, NULL);
    else benchTask(NULL);
    pd->lua->pushInt((int) (pd->system->getCurrentTimeMilliseconds() - start));
    return 1;
}

// ethereal.benchMemory(kilobytes, reads) -> ms for that many random reads
// from a heap table of that size (is the external RAM the bottleneck?)
static int lua_benchMemory(lua_State *L) {
    (void) L;
    int kb = pd->lua->getArgInt(1), reads = pd->lua->getArgInt(2);
    uint32_t words = (uint32_t) kb * 256u;
    uint32_t *table = pd->system->realloc(NULL, words * 4u);
    if (table == NULL) { pd->lua->pushInt(-1); return 1; }
    for (uint32_t i = 0; i < words; i++) table[i] = i * 2654435761u;
    unsigned start = pd->system->getCurrentTimeMilliseconds();
    uint32_t x = 12345, sum = 0;
    for (int i = 0; i < reads; i++) {
        x = x * 1664525u + 1013904223u;
        sum += table[(x >> 8) % words];
    }
    benchSink = (int) sum;
    pd->lua->pushInt((int) (pd->system->getCurrentTimeMilliseconds() - start));
    pd->system->realloc(table, 0);
    return 1;
}

// perft run directly on the game stack (small depths only: ~10 KB stack)
uint64_t ethereal_perft_here(const char *fen, int depth);  // ethereal_api.c

static int lua_perftHere(lua_State *L) {
    (void) L;
    pd->lua->pushInt((int) ethereal_perft_here(pd->lua->getArgString(1), pd->lua->getArgInt(2)));
    return 1;
}

// ethereal.legalMoves(fen, moves) -> "e2e4 g1f3 ..." ("" if there are
// none), or nil if a move in the list isn't legal. One string rather than
// a table: the SDK's Lua C API can't build tables; Lua splits it.
static int lua_legalMoves(lua_State *L) {
    (void) L;
    static char out[256 * 6];
    const char *moves = pd->lua->getArgString(2);
    int count = ethereal_legal_moves(pd->lua->getArgString(1), moves ? moves : "", out, sizeof(out));
    if (count < 0)
        pd->lua->pushNil();
    else
        pd->lua->pushString(out);
    return 1;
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
            { lua_startSearch, "ethereal.startSearch" },
            { lua_stepSearch, "ethereal.stepSearch" },
            { lua_cancelSearch, "ethereal.cancelSearch" },
            { lua_searchProgress, "ethereal.searchProgress" },
            { lua_perft, "ethereal.perft" },
            { lua_legalMoves, "ethereal.legalMoves" },
            { lua_benchStack, "ethereal.benchStack" },
            { lua_benchMemory, "ethereal.benchMemory" },
            { lua_perftHere, "ethereal.perftHere" },
        };
        for (size_t i = 0; i < sizeof(functions) / sizeof(functions[0]); i++) {
            if (!pd->lua->addFunction(functions[i].fn, functions[i].name, &err))
                pd->system->logToConsole("ethereal: can't add %s: %s", functions[i].name, err);
        }
    }
    return 0;
}

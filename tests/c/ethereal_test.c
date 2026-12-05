// Desktop tests for the Ethereal engine as built for the game
// (c/ethereal + c/ethereal_api.c). Run with tests/run_c_tests.sh.

#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "../../c/ethereal_api.h"

static int failures = 0, checks = 0;

static void expectU64(uint64_t actual, uint64_t expected, const char *name) {
    checks++;
    if (actual != expected) {
        failures++;
        printf("FAIL %s: got %" PRIu64 ", expected %" PRIu64 "\n", name, actual, expected);
    }
}

static void expectStr(const char *actual, const char *expected, const char *name) {
    checks++;
    if (strcmp(actual, expected) != 0) {
        failures++;
        printf("FAIL %s: got %s, expected %s\n", name, actual, expected);
    }
}

int main(void) {
    ethereal_init(2);

    // perft: published move-tree sizes (chessprogramming.org/Perft_Results)
    struct { const char *name, *fen; int depth; uint64_t nodes; } perfts[] = {
        { "start", "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", 4, 197281 },
        { "kiwipete", "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1", 3, 97862 },
        { "position 3", "8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1", 5, 674624 },
        { "position 4", "r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1", 4, 422333 },
        { "position 5", "rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8", 3, 62379 },
    };
    for (size_t i = 0; i < sizeof(perfts) / sizeof(perfts[0]); i++)
        expectU64(ethereal_perft(perfts[i].fen, perfts[i].depth), perfts[i].nodes, perfts[i].name);

    // legal moves, as the Lua game sees them (one queen promotion each)
    {
        char out[2048];
        const char *start = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1";
        expectU64((uint64_t) ethereal_legal_moves(start, "", out, sizeof(out)), 20, "legal moves at the start");
        expectU64((uint64_t) ethereal_legal_moves(start, "e2e4 e7e5 g1f3", out, sizeof(out)), 29, "after 1.e4 e5 2.Nf3");
        expectU64((uint64_t) ethereal_legal_moves(start, "e2e4 e7e9", out, sizeof(out)), (uint64_t) -1, "illegal move in the list");
        expectU64((uint64_t) ethereal_legal_moves(start, "", out, 10), (uint64_t) -1, "output too small");
        // fool's mate: no moves
        expectU64((uint64_t) ethereal_legal_moves(start, "f2f3 e7e5 g2g4 d8h4", out, sizeof(out)), 0, "mated");
        expectStr(out, "", "mated: empty list");
        // castling both ways, in e1g1/e1c1 form
        ethereal_legal_moves("r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1", "", out, sizeof(out));
        expectU64(strstr(out, "e1g1") != NULL && strstr(out, "e1c1") != NULL, 1, "castling as e1g1, e1c1");
        // a promotion is listed once, as a queen
        ethereal_legal_moves("8/P7/8/8/8/8/8/k6K w - - 0 1", "", out, sizeof(out));
        expectU64(strstr(out, "a7a8q") != NULL && strstr(out, "a7a8n") == NULL, 1, "promotion as a queen only");
    }

    // the port must search exactly like the original Ethereal 12.75: same
    // best move and node count (tests/tools/ethereal_reference.sh)
    EtherealResult r;
    FILE *ref = fopen("tests/fixtures/ethereal_reference.txt", "r");
    char line[512];
    int refCases = 0;
    while (ref && fgets(line, sizeof(line), ref)) {
        char *fen = strtok(line, "|"), *depth = strtok(NULL, "|");
        char *move = strtok(NULL, "|"), *nodes = strtok(NULL, "|\n");
        if (!fen || !depth || !move || !nodes) continue;
        ethereal_new_game();
        ethereal_best_move(fen, NULL, 0, atoi(depth), &r);
        char name[600];
        snprintf(name, sizeof(name), "reference %s move", fen);
        expectStr(r.move, move, name);
        snprintf(name, sizeof(name), "reference %s nodes", fen);
        expectU64(r.nodes, strtoull(nodes, NULL, 10), name);
        refCases++;
    }
    if (ref) fclose(ref);
    checks++;
    if (refCases < 10) {
        failures++;
        printf("FAIL only %d reference positions read\n", refCases);
    }

    // positions with one clearly right move
    struct { const char *name, *fen, *move; } tactics[] = {
        { "black mates", "7K/8/6k1/8/8/8/8/1q6 b - - 0 1", "b1b8" },
        { "take the free queen", "4k3/8/8/3q4/8/8/8/3RK3 w - - 0 1", "d1d5" },
        { "promote", "8/P6k/8/8/8/8/8/K7 w - - 0 1", "a7a8q" },
    };
    for (size_t i = 0; i < sizeof(tactics) / sizeof(tactics[0]); i++) {
        ethereal_new_game();
        checks++;
        if (ethereal_best_move(tactics[i].fen, NULL, 0, 6, &r) != 0) {
            failures++;
            printf("FAIL %s: search failed\n", tactics[i].name);
            continue;
        }
        expectStr(r.move, tactics[i].move, tactics[i].name);
    }

    // no legal moves: checkmated or stalemated
    checks++;
    if (ethereal_best_move("7k/6Q1/6K1/8/8/8/8/8 b - - 0 1", NULL, 0, 3, &r) != -1) {
        failures++;
        printf("FAIL mated side has no move\n");
    }

    // a move list gives the same result as the FEN it leads to
    EtherealResult viaMoves;
    ethereal_new_game();
    ethereal_best_move("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", "e2e4 e7e5 g1f3", 0, 8, &viaMoves);
    ethereal_new_game();
    ethereal_best_move("rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2", NULL, 0, 8, &r);
    expectStr(viaMoves.move, r.move, "moves vs FEN: best move");
    expectU64(viaMoves.nodes, r.nodes, "moves vs FEN: nodes");
    checks++;
    if (ethereal_best_move("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", "e2e5", 0, 3, &r) != -1) {
        failures++;
        printf("FAIL illegal move in the list accepted\n");
    }

    // a search run a slice at a time (pausing between slices) finds the
    // same move with the same node count as one run straight through
    const char *mid = "r1b2rk1/2q1b1pp/p2ppn2/1p6/3QP3/1BN1B3/PPP3PP/R4RK1 w - - 0 1";
    EtherealResult blocking, stepped;
    ethereal_new_game();
    ethereal_best_move(mid, "", 0, 14, &blocking);
    ethereal_new_game();
    checks++;
    if (ethereal_search_start(mid, "", 0, 14) != 0) { failures++; printf("FAIL search_start\n"); }
    int steps = 0, status;
    EtherealResult progress;
    checks++;
    if (ethereal_search_progress(&progress) != 0 || progress.nodes != 0 || progress.move[0] != '\0') {
        failures++; printf("FAIL progress before the first step: %d nodes, move '%s'\n", (int) progress.nodes, progress.move);
    }
    uint64_t lastNodes = 0;
    int progressOk = 1, sawMove = 0;
    while ((status = ethereal_search_step(1, &stepped)) == 1) {
        steps++;
        // between slices: the nodes so far only grow, and a best move
        // appears once the first iteration is done
        if (ethereal_search_progress(&progress) != 0 || progress.nodes < lastNodes) progressOk = 0;
        lastNodes = progress.nodes;
        if (progress.move[0] != '\0') sawMove = 1;
        if (sawMove && progress.depth < 1) progressOk = 0;
    }
    checks++;
    if (!progressOk || !sawMove) { failures++; printf("FAIL search progress (ok %d, saw a move %d)\n", progressOk, sawMove); }
    checks++;
    if (ethereal_search_progress(&progress) != -1) { failures++; printf("FAIL progress after the search\n"); }
    expectU64((uint64_t) status, 0, "stepped search finished");
    expectStr(stepped.move, blocking.move, "stepped vs blocking: move");
    expectU64(stepped.nodes, blocking.nodes, "stepped vs blocking: nodes");
    checks++;
    if (steps < 5) { failures++; printf("FAIL only %d pauses: the search didn't yield\n", steps); }
    printf("stepped search paused %d times\n", steps);

    // cancelling mid-search, then searching again
    ethereal_new_game();
    ethereal_search_start(mid, "", 0, 30);
    ethereal_search_step(1, &stepped);
    ethereal_search_cancel();
    checks++;
    if (ethereal_search_active()) { failures++; printf("FAIL search still active after cancel\n"); }
    ethereal_new_game();
    checks++;
    if (ethereal_best_move(mid, "", 0, 14, &r) != 0) { failures++; printf("FAIL search after cancel\n"); }
    expectStr(r.move, blocking.move, "search after cancel: move");
    expectU64(r.nodes, blocking.nodes, "search after cancel: nodes");

    // time limit is respected
    ethereal_new_game();
    ethereal_best_move("r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1", "", 300, 0, &r);
    checks++;
    if (r.elapsedMs > 400) {
        failures++;
        printf("FAIL 300 ms search took %d ms\n", r.elapsedMs);
    }
    printf("speed: kiwipete for 300 ms: depth %d, %" PRIu64 " nodes, %d ms, %" PRIu64 " nps, best %s (desktop speed)\n",
        r.depth, r.nodes, r.elapsedMs, r.elapsedMs ? r.nodes * 1000 / (uint64_t) r.elapsedMs : 0, r.move);

    printf("%d checks, %d failures\n", checks, failures);
    return failures == 0 ? 0 : 1;
}

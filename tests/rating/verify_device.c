// Replays the searches a Playdate made as a Lichess bot (its botlog.txt,
// written by src/online/LichessBot.lua) with the same engine build on this
// computer, and checks each one picks the same move after searching the
// same number of positions. That's what lets ratings measured on a Mac
// (tests/rating/run_rating.sh) stand for the device.
//
//   verify_device botlog.txt [-v]
//
// The log's lines, in order:
//   G <game> <level> <depthLimit> <nodeLimit> <capMs> ...   new game: clear the hash
//   M <game> <ply> <move> <depth> <nodes> <ms> <moves...>   an engine move
// (B, R and S lines are skipped.) Searches run in the same order with the
// same hash history as on the device. A search that ran into its time cap
// on the device stopped early there (and left a different hash for the
// rest of that game), so those are reported but not counted as
// mismatches. Exits 1 if any other search differs.

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "ethereal_api.h"

#define HASH_MB 2
#define START_FEN "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
// a device search this close to its cap may have been cut short by it
#define CAP_MARGIN_MS 250

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: %s botlog.txt [-v]\n", argv[0]);
        return 2;
    }
    int verbose = argc > 2 && strcmp(argv[2], "-v") == 0;
    FILE *f = fopen(argv[1], "r");
    if (!f) {
        perror(argv[1]);
        return 2;
    }
    ethereal_init(HASH_MB);

    static char line[1 << 16];
    char game[64] = "";
    int depthLimit = 0, capMs = 0;
    long long nodeLimit = 0;
    int searches = 0, same = 0, differ = 0, capped = 0, games = 0, skipped = 0;
    int inGame = 0;
    // a capped search leaves a different hash behind: later moves in that
    // game may differ for that reason alone
    int tainted = 0;

    while (fgets(line, sizeof(line), f)) {
        line[strcspn(line, "\r\n")] = '\0';
        if (line[0] == 'G' && line[1] == ' ') {
            int level;
            if (sscanf(line, "G %63s %d %d %lld %d", game, &level, &depthLimit, &nodeLimit, &capMs) != 5) {
                fprintf(stderr, "bad line: %s\n", line);
                inGame = 0;
                continue;
            }
            ethereal_new_game();
            inGame = 1;
            tainted = 0;
            games++;
        } else if (line[0] == 'M' && line[1] == ' ') {
            char id[64], move[8];
            int ply, depth, ms, used = 0;
            unsigned long long nodes;
            if (sscanf(line, "M %63s %d %7s %d %llu %d %n", id, &ply, move, &depth, &nodes, &ms, &used) != 6) {
                fprintf(stderr, "bad line: %s\n", line);
                continue;
            }
            if (!inGame || strcmp(id, game) != 0) {
                // no G line for it: the hash it searched with is unknown
                skipped++;
                continue;
            }
            const char *moves = used > 0 ? line + used : "";
            ethereal_set_node_limit(nodeLimit > 0 ? (uint64_t) nodeLimit : 0);
            EtherealResult r;
            if (ethereal_best_move(START_FEN, moves, capMs, depthLimit, &r) != 0) {
                fprintf(stderr, "%s ply %d: the search failed here\n", id, ply);
                differ++;
                continue;
            }
            searches++;
            int match = strcmp(r.move, move) == 0 && r.nodes == nodes && r.depth == depth;
            int nearCap = (capMs > 0 && ms >= capMs - CAP_MARGIN_MS) || tainted;
            if (capMs > 0 && ms >= capMs - CAP_MARGIN_MS) tainted = 1;
            if (match) {
                same++;
            } else if (nearCap) {
                capped++;
            } else {
                differ++;
            }
            if (verbose || !match) {
                printf("%s %s ply %3d  device %-5s d%-2d %6llu nodes %5d ms   mac %-5s d%-2d %6llu nodes%s\n",
                       match ? "same  " : nearCap ? "capped" : "DIFFER", id, ply, move, depth, nodes, ms,
                       r.move, r.depth, (unsigned long long) r.nodes,
                       !match && nearCap ? "  (on the device this or an earlier move hit the time cap)" : "");
            }
        }
    }
    fclose(f);
    printf("%d games, %d engine moves: %d identical, %d differ, %d cut short by the time cap",
           games, searches, same, differ, capped);
    if (skipped) printf(", %d skipped (no game start logged)", skipped);
    printf("\n");
    return differ > 0 ? 1 : 0;
}

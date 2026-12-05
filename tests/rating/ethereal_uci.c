// A UCI front end for the game's Ethereal (c/ethereal_api.c), so match
// runners such as fastchess can play it against other engines on a desktop
// (see tests/rating/README.md).
//
// The search is limited the way the Playdate game limits it, not by the
// match clock: a fixed depth (difficulty levels 1-4) or a fixed number of
// nodes standing in for the levels' thinking time (levels 5-6), since a
// desktop searches ~1000x more nodes than the Playdate in the same time.
//
//   ethereal_uci --depth 3
//   ethereal_uci --nodes 6000
//
// "go depth N" / "go nodes N" from the match runner override these. Clock
// fields (wtime, btime, ...) are ignored. Hash is 2 MB, as in the game.

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "ethereal_api.h"

#define START_FEN "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
#define HASH_MB 2
#define MAX_DEPTH 64

static char fen[256] = START_FEN;
static char *moves = NULL;

// the value after `key` in `line` ("go depth 5"), or -1
static long long argAfter(const char *line, const char *key) {
    size_t n = strlen(key);
    const char *p = line;
    while ((p = strstr(p, key)) != NULL) {
        int startsWord = p == line || p[-1] == ' ';
        if (startsWord && p[n] == ' ') return atoll(p + n + 1);
        p += n;
    }
    return -1;
}

static void setPosition(const char *line) {
    const char *rest = line + strlen("position ");
    const char *movesAt = strstr(rest, " moves");
    size_t fenLen;
    if (strncmp(rest, "startpos", 8) == 0) {
        strcpy(fen, START_FEN);
    } else if (strncmp(rest, "fen ", 4) == 0) {
        rest += 4;
        fenLen = movesAt ? (size_t) (movesAt - rest) : strlen(rest);
        if (fenLen >= sizeof(fen)) fenLen = sizeof(fen) - 1;
        memcpy(fen, rest, fenLen);
        fen[fenLen] = '\0';
    }
    free(moves);
    moves = strdup(movesAt ? movesAt + strlen(" moves") + (movesAt[6] == ' ') : "");
}

static void go(const char *line, int defaultDepth, long long defaultNodes) {
    long long depth = argAfter(line, "depth");
    long long nodes = argAfter(line, "nodes");
    if (depth <= 0 && nodes <= 0) {
        depth = defaultDepth;
        nodes = defaultNodes;
    }
    ethereal_set_node_limit(nodes > 0 ? (uint64_t) nodes : 0);
    EtherealResult r;
    if (ethereal_best_move(fen, moves, 0, depth > 0 ? (int) depth : MAX_DEPTH, &r) != 0) {
        printf("bestmove 0000\n");
    } else {
        printf("info depth %d score cp %d nodes %llu time %d\n", r.depth, r.score,
               (unsigned long long) r.nodes, r.elapsedMs);
        printf("bestmove %s\n", r.move);
    }
    fflush(stdout);
}

int main(int argc, char **argv) {
    int defaultDepth = 0;
    long long defaultNodes = 0;
    for (int i = 1; i + 1 < argc; i += 2) {
        if (strcmp(argv[i], "--depth") == 0) defaultDepth = atoi(argv[i + 1]);
        else if (strcmp(argv[i], "--nodes") == 0) defaultNodes = atoll(argv[i + 1]);
    }
    if (defaultDepth <= 0 && defaultNodes <= 0) {
        fprintf(stderr, "usage: ethereal_uci --depth N | --nodes N\n");
        return 2;
    }
    moves = strdup("");
    ethereal_init(HASH_MB);

    static char line[65536];
    while (fgets(line, sizeof(line), stdin)) {
        line[strcspn(line, "\r\n")] = '\0';
        if (strcmp(line, "uci") == 0) {
            printf("id name Ethereal-Playdate %s\n", defaultNodes > 0 ? "nodes" : "depth");
            printf("id author Andrew Grant (Playdate build)\n");
            printf("uciok\n");
        } else if (strcmp(line, "isready") == 0) {
            printf("readyok\n");
        } else if (strcmp(line, "ucinewgame") == 0) {
            ethereal_new_game();
        } else if (strncmp(line, "position ", 9) == 0) {
            setPosition(line);
        } else if (strncmp(line, "go", 2) == 0) {
            go(line, defaultDepth, defaultNodes);
        } else if (strcmp(line, "quit") == 0) {
            break;
        }
        fflush(stdout);
    }
    return 0;
}

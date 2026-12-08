import { beforeEach, describe, expect, it } from "vitest";
import { cleanup, handle, LIMITS, type Env } from "../src/api";
import { createFakeD1 } from "./fakeD1";

let env: Env;
let clock: number;

beforeEach(async () => {
  env = { DB: (await createFakeD1()) as unknown as D1Database, CODES_ONLY: "0" };
  clock = 1_700_000_000_000;
});

async function call(method: string, path: string, token?: string, body?: unknown) {
  const headers: Record<string, string> = {};
  if (token) headers.authorization = `Bearer ${token}`;
  if (body !== undefined) headers["content-type"] = "application/json";
  const res = await handle(
    new Request(`https://chess.test${path}`, {
      method,
      headers,
      body: body === undefined ? undefined : JSON.stringify(body),
    }),
    env,
    clock,
  );
  return { status: res.status, body: (await res.json()) as any };
}

async function player(name: string): Promise<string> {
  const r = await call("POST", "/players", undefined, { name });
  expect(r.status).toBe(201);
  return r.body.token;
}

// alice creates (as white unless told otherwise) and bob joins
async function startGame(color: "white" | "black" = "white") {
  const alice = await player("alice");
  const bob = await player("bob");
  const created = await call("POST", "/games", alice, { color, visibility: "open" });
  const joined = await call("POST", `/games/${created.body.id}/join`, bob);
  expect(joined.status).toBe(200);
  const white = color === "white" ? alice : bob;
  const black = color === "white" ? bob : alice;
  return { id: created.body.id as string, alice, bob, white, black };
}

async function playMoves(id: string, white: string, black: string, moves: string[], startPly = 0) {
  let last: any;
  for (let i = 0; i < moves.length; i++) {
    const ply = startPly + i;
    last = await call("POST", `/games/${id}/moves`, ply % 2 === 0 ? white : black, { ply, uci: moves[i] });
    expect(last.status, `${moves[i]}: ${JSON.stringify(last.body)}`).toBe(200);
  }
  return last;
}

describe("players", () => {
  it("creates a player and recognizes its token", async () => {
    const token = await player("trent_1");
    const me = await call("GET", "/me", token);
    expect(me.status).toBe(200);
    expect(me.body.name).toBe("trent_1");
  });

  it("rejects bad names", async () => {
    for (const name of ["ab", "has space", "waytoolongname1", "", "<b>"]) {
      expect((await call("POST", "/players", undefined, { name })).status).toBe(400);
    }
  });

  it("rejects missing and unknown tokens", async () => {
    expect((await call("GET", "/games")).status).toBe(401);
    expect((await call("GET", "/games", "nope")).status).toBe(401);
  });
});

describe("lobby and joining", () => {
  it("lists open games from other players only", async () => {
    const alice = await player("alice");
    const bob = await player("bob");
    await call("POST", "/games", alice, { color: "white", visibility: "open" });
    await call("POST", "/games", alice, { color: "white", visibility: "private" });

    const forBob = await call("GET", "/lobby", bob);
    expect(forBob.body.games).toHaveLength(1);
    expect(forBob.body.games[0]).toMatchObject({ creator: "alice", yourColor: "black" });
    expect((await call("GET", "/lobby", alice)).body.games).toHaveLength(0);
  });

  it("joins a private game by code, case-insensitively", async () => {
    const alice = await player("alice");
    const bob = await player("bob");
    const created = await call("POST", "/games", alice, { color: "black", visibility: "private" });
    expect(created.body.code).toMatch(/^[A-HJ-NP-Z]{4}$/);
    const joined = await call("POST", "/games/join", bob, { code: created.body.code.toLowerCase() });
    expect(joined.status).toBe(200);
    expect(joined.body).toMatchObject({ myColor: "white", opponent: "alice", status: "active", yourTurn: true });
  });

  it("won't let a game be joined twice or by its creator", async () => {
    const alice = await player("alice");
    const bob = await player("bob");
    const carol = await player("carol");
    const { body } = await call("POST", "/games", alice, { visibility: "open" });
    expect((await call("POST", `/games/${body.id}/join`, alice)).body.error).toBe("own_game");
    expect((await call("POST", `/games/${body.id}/join`, bob)).status).toBe(200);
    expect((await call("POST", `/games/${body.id}/join`, carol)).body.error).toBe("not_joinable");
  });

  it("hides the lobby and makes games private in codes-only mode", async () => {
    env.CODES_ONLY = "1";
    const alice = await player("alice");
    const bob = await player("bob");
    const { body } = await call("POST", "/games", alice, { visibility: "open" });
    expect(body.visibility).toBe("private");
    expect((await call("GET", "/lobby", bob)).status).toBe(404);
  });

  it("limits how many games a player has going", async () => {
    const alice = await player("alice");
    for (let i = 0; i < LIMITS.maxLiveGamesPerPlayer; i++) {
      expect((await call("POST", "/games", alice, {})).status).toBe(201);
    }
    expect((await call("POST", "/games", alice, {})).body.error).toBe("too_many_games");
  });

  it("lets the creator cancel a game until someone joins", async () => {
    const alice = await player("alice");
    const bob = await player("bob");
    const first = await call("POST", "/games", alice, {});
    expect((await call("DELETE", `/games/${first.body.id}`, bob)).status).toBe(404);
    expect((await call("DELETE", `/games/${first.body.id}`, alice)).status).toBe(200);
    const second = await call("POST", "/games", alice, { visibility: "open" });
    await call("POST", `/games/${second.body.id}/join`, bob);
    expect((await call("POST", `/games/${second.body.id}/cancel`, alice)).body.error).toBe("not_cancellable");
  });
});

describe("moves", () => {
  it("plays moves in turn and returns the new ones", async () => {
    const { id, white, black } = await startGame();
    const r = await call("POST", `/games/${id}/moves`, white, { ply: 0, uci: "e2e4" });
    expect(r.body).toMatchObject({ ply: 1, moves: ["e2e4"], yourTurn: false, lastMove: "e2e4" });
    await call("POST", `/games/${id}/moves`, black, { ply: 1, uci: "e7e5" });

    const view = await call("GET", `/games/${id}?since=1`, white);
    expect(view.body).toMatchObject({ ply: 2, since: 1, moves: ["e7e5"], yourTurn: true });
    expect((await call("GET", `/games/${id}`, white)).body.moves).toEqual(["e2e4", "e7e5"]);
  });

  it("rejects moves out of turn, stale plies and illegal moves", async () => {
    const { id, white, black } = await startGame();
    expect((await call("POST", `/games/${id}/moves`, black, { ply: 0, uci: "e7e5" })).body.error).toBe("not_your_turn");
    expect((await call("POST", `/games/${id}/moves`, white, { ply: 3, uci: "e2e4" })).body.error).toBe("stale_ply");
    expect((await call("POST", `/games/${id}/moves`, white, { ply: 0, uci: "e2e5" })).body.error).toBe("illegal_move");
    expect((await call("POST", `/games/${id}/moves`, white, { ply: 0, uci: "e2" })).body.error).toBe("bad_move_format");
    expect((await call("POST", `/games/${id}/moves`, white, { ply: 0, uci: "e2e4q" })).body.error).toBe("illegal_move");
  });

  it("sends the current game with a conflict so the client can catch up", async () => {
    const { id, white } = await startGame();
    await call("POST", `/games/${id}/moves`, white, { ply: 0, uci: "e2e4" });
    // the same move again, e.g. a retry after a lost response
    const again = await call("POST", `/games/${id}/moves`, white, { ply: 0, uci: "e2e4" });
    expect(again.status).toBe(409);
    expect(again.body.game).toMatchObject({ ply: 1, moves: ["e2e4"] });
  });

  it("keeps other players out of a game", async () => {
    const { id } = await startGame();
    const carol = await player("carol");
    expect((await call("GET", `/games/${id}`, carol)).status).toBe(404);
    expect((await call("POST", `/games/${id}/moves`, carol, { ply: 0, uci: "e2e4" })).status).toBe(404);
  });

  it("handles castling, en passant and promotion in UCI", async () => {
    const { id, white, black } = await startGame();
    const last = await playMoves(id, white, black, [
      "e2e4", "d7d5", "e4e5", "f7f5", "e5f6", // en passant
      "g8h6", "f6g7", "b8c6", "g7h8n", // under-promotion to a knight
      "c8d7", "g1f3", "e7e6", "f1c4", "d8e7", "d2d3",
      "e8c8", // black castles long
      "e1g1", // white castles short
    ]);
    expect(last.body.moves).toEqual(["e1g1"]);
    const all = await call("GET", `/games/${id}`, white);
    expect(all.body.moves).toContain("g7h8n");
  });

  it("makes a pawn reaching the last rank a queen when no piece is given", async () => {
    const { id, white, black } = await startGame();
    await playMoves(id, white, black, ["a2a4", "b7b5", "a4b5", "a7a6", "b5a6", "c8b7", "a6b7", "h7h6"]);
    const r = await call("POST", `/games/${id}/moves`, white, { ply: 8, uci: "b7a8" });
    expect(r.body.lastMove).toBe("b7a8q");
  });
});

describe("how games end", () => {
  it("ends with checkmate", async () => {
    const { id, white, black } = await startGame();
    const last = await playMoves(id, white, black, ["f2f3", "e7e5", "g2g4", "d8h4"]);
    expect(last.body).toMatchObject({ status: "finished", result: "black", reason: "checkmate" });
    expect((await call("POST", `/games/${id}/moves`, white, { ply: 4, uci: "a2a3" })).body.error).toBe("game_not_active");
  });

  it("ends with stalemate", async () => {
    const { id, white, black } = await startGame();
    // the fastest known stalemate (Sam Loyd, 10 moves)
    const last = await playMoves(id, white, black, [
      "e2e3", "a7a5", "d1h5", "a8a6", "h5a5", "h7h5", "h2h4", "a6h6", "a5c7", "f7f6",
      "c7d7", "e8f7", "d7b7", "d8d3", "b7b8", "d3h7", "b8c8", "f7g6", "c8e6",
    ]);
    expect(last.body).toMatchObject({ status: "finished", result: "draw", reason: "stalemate" });
  });

  it("ends with threefold repetition", async () => {
    const { id, white, black } = await startGame();
    const last = await playMoves(id, white, black, [
      "g1f3", "g8f6", "f3g1", "f6g8", "g1f3", "g8f6", "f3g1", "f6g8",
    ]);
    expect(last.body).toMatchObject({ status: "finished", result: "draw", reason: "repetition" });
  });

  it("counts repetitions only since the last capture or pawn move", async () => {
    const { id, white, black } = await startGame();
    // the start position twice, then a pawn move: what came before can't repeat
    await playMoves(id, white, black, ["g1f3", "g8f6", "f3g1", "f6g8", "e2e3", "e7e6"]);
    const last = await playMoves(id, white, black, ["g1f3", "g8f6", "f3g1", "f6g8", "g1f3", "g8f6"], 6);
    expect(last.body.status).toBe("active");
    const ended = await playMoves(id, white, black, ["f3g1", "f6g8"], 12);
    expect(ended.body).toMatchObject({ status: "finished", result: "draw", reason: "repetition" });
  });

  it("carries on games stored before positions were", async () => {
    const { id, white, black } = await startGame();
    await playMoves(id, white, black, ["g1f3", "g8f6", "f3g1", "f6g8", "g1f3", "g8f6"]);
    await env.DB.prepare("UPDATE games SET fen = NULL, positions = NULL WHERE id = ?").bind(id).run();
    const last = await playMoves(id, white, black, ["f3g1", "f6g8"], 6);
    expect(last.body).toMatchObject({ status: "finished", result: "draw", reason: "repetition" });
  });

  it("rebuilds a stored position that's behind the moves", async () => {
    const { id, white, black } = await startGame();
    await playMoves(id, white, black, ["g1f3", "g8f6"]);
    const stale = await env.DB.prepare("SELECT fen, positions FROM games WHERE id = ?").bind(id).first<any>();
    await playMoves(id, white, black, ["f3g1", "f6g8", "g1f3", "g8f6"], 2);
    // as if the last four moves were made by a version that didn't store positions
    await env.DB.prepare("UPDATE games SET fen = ?, positions = ? WHERE id = ?").bind(stale.fen, stale.positions, id).run();
    const last = await playMoves(id, white, black, ["f3g1", "f6g8"], 6);
    expect(last.body).toMatchObject({ status: "finished", result: "draw", reason: "repetition" });
  });

  it("ends when a player resigns", async () => {
    const { id, white, black } = await startGame();
    const r = await call("POST", `/games/${id}/resign`, black);
    expect(r.body).toMatchObject({ status: "finished", result: "white", reason: "resign" });
    expect((await call("GET", `/games/${id}`, white)).body.result).toBe("white");
  });

  it("ends in a draw when an offer is accepted, and a move cancels an offer", async () => {
    const { id, white, black } = await startGame();
    expect((await call("POST", `/games/${id}/draw`, white, { action: "accept" })).body.error).toBe("no_draw_offer");

    await call("POST", `/games/${id}/draw`, white, { action: "offer" });
    expect((await call("GET", `/games/${id}`, black)).body.drawOffer).toBe("opponent");
    expect((await call("GET", `/games/${id}`, white)).body.drawOffer).toBe("me");
    await call("POST", `/games/${id}/draw`, black, { action: "decline" });
    expect((await call("GET", `/games/${id}`, white)).body.drawOffer).toBe(null);

    await call("POST", `/games/${id}/draw`, white, { action: "offer" });
    await call("POST", `/games/${id}/moves`, white, { ply: 0, uci: "e2e4" });
    expect((await call("GET", `/games/${id}`, black)).body.drawOffer).toBe(null);

    await call("POST", `/games/${id}/draw`, black, { action: "offer" });
    const r = await call("POST", `/games/${id}/draw`, white, { action: "accept" });
    expect(r.body).toMatchObject({ status: "finished", result: "draw", reason: "agreement" });
  });
});

describe("my games", () => {
  it("lists games waiting on me first, with the opponent's name", async () => {
    const alice = await player("alice");
    const bob = await player("bob");
    const g1 = await call("POST", "/games", alice, { color: "white", visibility: "open" });
    await call("POST", `/games/${g1.body.id}/join`, bob);
    clock += 1000;
    const g2 = await call("POST", "/games", alice, { color: "black", visibility: "open" });
    await call("POST", `/games/${g2.body.id}/join`, bob);
    clock += 1000;
    await call("POST", "/games", alice, {});

    const games = (await call("GET", "/games", alice)).body.games;
    expect(games).toHaveLength(3);
    expect(games[0]).toMatchObject({ id: g1.body.id, yourTurn: true, opponent: "bob", myColor: "white" });
    expect(games.map((g: any) => g.status)).toContain("waiting");
  });
});

describe("activity: who else is online", () => {
  it("counts other players seen lately, and those looking for a game", async () => {
    const alice = await player("alice");
    const bob = await player("bob");
    const carol = await player("carol");
    let r = await call("GET", "/games", alice);
    expect(r.body.activity).toEqual({ online: 2, looking: 0 });

    // bob is looking; carol's private game doesn't count
    await call("POST", "/games", bob, { visibility: "open" });
    await call("POST", "/games", carol, { visibility: "private" });
    r = await call("GET", "/games", alice);
    expect(r.body.activity).toEqual({ online: 2, looking: 1 });
    // bob doesn't count himself
    r = await call("GET", "/games", bob);
    expect(r.body.activity).toEqual({ online: 2, looking: 0 });

    // three minutes later only alice has asked anything: bob's open game is
    // still listed, but he isn't around
    clock += 3 * 60 * 1000;
    r = await call("GET", "/games", alice);
    expect(r.body.activity).toEqual({ online: 0, looking: 0 });
    expect((await call("GET", "/lobby", alice)).body.games).toHaveLength(1);

    // bob's Playdate asks again
    await call("GET", "/me", bob);
    r = await call("GET", "/games", alice);
    expect(r.body.activity).toEqual({ online: 1, looking: 1 });
  });

  it("writes last_seen at most once a minute", async () => {
    const alice = await player("alice");
    const seen = async () =>
      (await env.DB.prepare("SELECT last_seen FROM players WHERE name = 'alice'").first<{ last_seen: number }>())
        ?.last_seen;
    expect(await seen()).toBe(clock);
    const created = clock;
    clock += 30_000;
    await call("GET", "/me", alice);
    expect(await seen()).toBe(created);
    clock += LIMITS.lastSeenEveryMs;
    await call("GET", "/me", alice);
    expect(await seen()).toBe(clock);
  });

  it("leaves out who's looking when the lobby is off", async () => {
    env.CODES_ONLY = "1";
    const alice = await player("alice");
    await player("bob");
    const r = await call("GET", "/games", alice);
    expect(r.body.activity).toEqual({ online: 1, looking: null });
  });
});

describe("cleanup", () => {
  it("removes old unjoined games and forfeits abandoned ones", async () => {
    const { id, white, black } = await startGame();
    await call("POST", `/games/${id}/moves`, white, { ply: 0, uci: "e2e4" });
    const waiting = await call("POST", "/games", white, {});

    clock += LIMITS.moveTimeoutMs + 1;
    await cleanup(env, clock);

    // black didn't move, so black loses
    expect((await call("GET", `/games/${id}`, white)).body).toMatchObject({
      status: "finished", result: "white", reason: "timeout",
    });
    expect((await call("GET", `/games/${waiting.body.id}`, white)).status).toBe(404);
    expect((await call("GET", `/games/${id}`, black)).status).toBe(200);
  });
});

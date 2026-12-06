// Tests for Lichess play (src/lichess.ts) against a fake lichess.org.
import { beforeEach, describe, expect, it } from "vitest";
import { handle, type Env } from "../src/api";
import { createFakeD1 } from "./fakeD1";

// ---------- a fake lichess.org

interface FakeGame {
  full: Record<string, any>;
}

class FakeLichess {
  tokens = new Map<string, { id: string; username: string; title?: string }>();
  botsOnline: { id: string; username: string; perfs: Record<string, { rating: number }> }[] = [];
  codes = new Map<string, { verifier: string; token: string }>();
  games = new Map<string, FakeGame>();
  moves: string[] = [];          // moves posted: "id uci"
  actions: string[] = [];        // other posts: "resign id", ...
  challengesIn: any[] = [];
  challengesOut: any[] = [];
  // what a real-time seek does: "match" (a game appears and the stream
  // ends), or "hold" (stays open)
  seekBehaviour: "match" | "hold" = "hold";
  challengeAnswer: "accepted" | "declined" | null = "accepted";
  revoked: string[] = [];
  requests: string[] = [];
  rateLimited = false;

  fetch = async (input: RequestInfo | URL, init?: RequestInit): Promise<Response> => {
    const req = new Request(input, init);
    const url = new URL(req.url);
    const path = url.pathname;
    this.requests.push(`${req.method} ${path}`);
    expect(req.headers.get("user-agent")).toContain("chess-playdate");
    if (this.rateLimited) return Response.json({ error: "slow down" }, { status: 429 });

    if (path === "/api/token" && req.method === "POST") {
      const body = new URLSearchParams(await req.text());
      const entry = this.codes.get(body.get("code") ?? "");
      if (!entry || body.get("grant_type") !== "authorization_code" || body.get("client_id") !== "chess-playdate") {
        return Response.json({ error: "invalid_grant" }, { status: 400 });
      }
      // PKCE: the verifier must hash to the challenge sent to /oauth
      if (entry.verifier !== body.get("code_verifier")) return Response.json({ error: "bad verifier" }, { status: 400 });
      return Response.json({ token_type: "Bearer", access_token: entry.token, expires_in: 31536000 });
    }
    const auth = req.headers.get("authorization") ?? "";
    const token = auth.replace("Bearer ", "");
    const user = this.tokens.get(token);
    if (path === "/api/token" && req.method === "DELETE") {
      this.revoked.push(token);
      return new Response(null, { status: 204 });
    }
    if (!user) return Response.json({ error: "No such token" }, { status: 401 });

    if (path === "/api/account") {
      return Response.json({ id: user.id, username: user.username, title: user.title, perfs: { rapid: { rating: 1750 } } });
    }
    if (path === "/api/bot/online") {
      if (user.title !== "BOT") return Response.json({ error: "not a bot" }, { status: 400 });
      return streamOf(this.botsOnline.map((b) => JSON.stringify(b) + "\n"), false, req.signal);
    }
    if (path === "/api/account/playing") {
      const nowPlaying = [...this.games.values()].filter((g) => ["created", "started"].includes(g.full.state.status)).map((g) => {
        const white = g.full.white.id === user.id;
        const opp = white ? g.full.black : g.full.white;
        const n = g.full.state.moves === "" ? 0 : g.full.state.moves.split(" ").length;
        return {
          gameId: g.full.id, fullId: g.full.id + "abcd", color: white ? "white" : "black",
          fen: `8/8/8/8/8/8/8/8 ${n % 2 === 0 ? "w" : "b"} - - 0 ${Math.floor(n / 2) + 1}`,
          lastMove: "", isMyTurn: (n % 2 === 0) === white, secondsLeft: 600, speed: g.full.speed, rated: g.full.rated,
          opponent: { id: opp.id, username: opp.name, rating: opp.rating }, variant: g.full.variant, hasMoved: n > 0,
        };
      });
      return Response.json({ nowPlaying, nbMyTurn: nowPlaying.filter((g) => g.isMyTurn).length });
    }
    if (path === "/api/challenge" && req.method === "GET") {
      return Response.json({ in: this.challengesIn, out: this.challengesOut });
    }
    let m = path.match(/^\/api\/(?:board|bot)\/game\/stream\/(\w+)$/);
    // a bot uses only the Bot API, a person only the Board API
    const api = path.match(/^\/api\/(board|bot)\//)?.[1];
    if (api && api !== (user.title === "BOT" ? "bot" : "board") && path !== "/api/board/seek") {
      return Response.json({ error: `wrong API for this account: ${api}` }, { status: 400 });
    }
    if (m) {
      const game = this.games.get(m[1]);
      if (!game) return Response.json({ error: "Not found" }, { status: 404 });
      // the first line, then a stream that never ends (like the real one)
      return streamOf([JSON.stringify(game.full) + "\n"], true, req.signal);
    }
    m = path.match(/^\/api\/(?:board|bot)\/game\/(\w+)\/move\/(\w+)$/);
    if (m) {
      const game = this.games.get(m[1])!;
      this.moves.push(`${m[1]} ${m[2]}`);
      game.full.state.moves = (game.full.state.moves + " " + m[2]).trim();
      return Response.json({ ok: true });
    }
    m = path.match(/^\/api\/(?:board|bot)\/game\/(\w+)\/(resign|abort)$/);
    if (m) {
      this.actions.push(`${m[2]} ${m[1]}`);
      const game = this.games.get(m[1])!;
      game.full.state.status = m[2] === "resign" ? "resign" : "aborted";
      if (m[2] === "resign") game.full.state.winner = game.full.white.id === user.id ? "black" : "white";
      return Response.json({ ok: true });
    }
    m = path.match(/^\/api\/board\/game\/(\w+)\/draw\/(yes|no)$/);
    if (m) {
      this.actions.push(`draw ${m[2]} ${m[1]}`);
      return Response.json({ ok: true });
    }
    if (path === "/api/board/seek") {
      const body = new URLSearchParams(await req.text());
      this.actions.push(`seek ${body.toString()}`);
      if (body.has("days")) return Response.json({ id: "seek1234" });
      if (this.seekBehaviour === "match") {
        this.addGame("Seek0001", user.id, "rival", "white", "rapid");
        return streamOf(["\n"], false, req.signal);
      }
      return streamOf(["\n"], true, req.signal);
    }
    m = path.match(/^\/api\/challenge\/(\w+)\/show$/);
    if (m) return Response.json({ id: m[1], status: "declined", declineReasonKey: "timeControl" });
    m = path.match(/^\/api\/challenge\/(\w+)\/(accept|decline|cancel)$/);
    if (m) {
      this.actions.push(`challenge ${m[2]} ${m[1]}`);
      return Response.json({ ok: true });
    }
    m = path.match(/^\/api\/challenge\/([\w-]+)$/);
    if (m && req.method === "POST") {
      const body = new URLSearchParams(await req.text());
      this.actions.push(`challenge ${m[1]} ${body.toString()}`);
      const c = challengeJson("Chal0001", user.username, m[1], body.has("days") ? 3 : null);
      if (body.has("days")) return Response.json(c);
      const lines = [JSON.stringify({ challenge: c }) + "\n"];
      if (this.challengeAnswer) lines.push(JSON.stringify({ done: this.challengeAnswer }) + "\n");
      return streamOf(lines, this.challengeAnswer === null, req.signal);
    }
    return Response.json({ error: `fake lichess has no ${req.method} ${path}` }, { status: 404 });
  };

  addGame(id: string, me: string, opponent: string, myColor: "white" | "black", speed = "correspondence", moves = "") {
    const mine = { id: me, name: me === "tester" ? "Tester" : me, rating: 1500 };
    const theirs = { id: opponent, name: opponent, rating: 1600 };
    this.games.set(id, {
      full: {
        type: "gameFull", id, variant: { key: "standard" }, speed, rated: true, initialFen: "startpos",
        clock: speed === "correspondence" ? null : { initial: 600000, increment: 0 },
        daysPerTurn: speed === "correspondence" ? 3 : undefined,
        white: myColor === "white" ? mine : theirs, black: myColor === "white" ? theirs : mine,
        state: { type: "gameState", moves, wtime: 600000, btime: 590000, winc: 0, binc: 0, status: "started" },
      },
    });
  }
}

function challengeJson(id: string, from: string, to: string, days: number | null) {
  return {
    id, status: "created", challenger: { name: from, rating: 1500 }, destUser: { name: to, rating: 1400 },
    variant: { key: "standard" }, rated: false, speed: days ? "correspondence" : "rapid",
    timeControl: days ? { type: "correspondence", daysPerTurn: days } : { type: "clock", limit: 600, increment: 0, show: "10+0" },
    color: "random",
  };
}

// a streamed body: these chunks, then either the end or nothing more until
// the reader lets go
function streamOf(chunks: string[], stayOpen: boolean, signal: AbortSignal | null): Response {
  const encoder = new TextEncoder();
  const stream = new ReadableStream<Uint8Array>({
    start(controller) {
      for (const c of chunks) controller.enqueue(encoder.encode(c));
      if (!stayOpen) controller.close();
      signal?.addEventListener("abort", () => {
        try { controller.close(); } catch { /* closed */ }
      });
    },
  });
  return new Response(stream, { headers: { "content-type": "application/x-ndjson" } });
}

// ---------- the server, with the fake

let env: Env;
let lichess: FakeLichess;
let clock: number;

beforeEach(async () => {
  lichess = new FakeLichess();
  const key = btoa(String.fromCharCode(...crypto.getRandomValues(new Uint8Array(32))));
  env = {
    DB: (await createFakeD1()) as unknown as D1Database,
    CODES_ONLY: "0",
    LICHESS_TOKEN_KEY: key,
    LICHESS_FETCH: lichess.fetch as typeof fetch,
    LICHESS_HOST: "https://lichess.test",
    LICHESS_HOLD_MS: "200",
  };
  clock = 1_700_000_000_000;
});

async function raw(method: string, path: string, token?: string, body?: unknown): Promise<Response> {
  const headers: Record<string, string> = {};
  if (token) headers.authorization = `Bearer ${token}`;
  if (body !== undefined) headers["content-type"] = "application/json";
  return handle(new Request(`https://chess.test${path}`, {
    method, headers, body: body === undefined ? undefined : JSON.stringify(body),
  }), env, clock);
}

async function call(method: string, path: string, token?: string, body?: unknown) {
  const res = await raw(method, path, token, body);
  return { status: res.status, body: (await res.json()) as any };
}

async function player(name: string): Promise<string> {
  const r = await call("POST", "/players", undefined, { name });
  return r.body.token;
}

// the whole linking round trip, as the phone's browser does it
async function link(token: string, lichessUser = "tester", bot = false): Promise<void> {
  const started = await call("POST", "/lichess/link", token, bot ? { bot: true } : undefined);
  expect(started.status).toBe(200);
  expect(started.body.code).toMatch(/^[A-Z]{4}$/);
  expect(started.body.url).toBe(`https://chess.test/l/${started.body.code}`);

  // the phone opens the URL: off to lichess.org
  const redirect = await raw("GET", `/l/${started.body.code.toLowerCase()}`);
  expect(redirect.status).toBe(302);
  const oauth = new URL(redirect.headers.get("location")!);
  expect(oauth.origin + oauth.pathname).toBe("https://lichess.test/oauth");
  expect(oauth.searchParams.get("client_id")).toBe("chess-playdate");
  expect(oauth.searchParams.get("code_challenge_method")).toBe("S256");
  expect(oauth.searchParams.get("scope")).toBe(`${bot ? "bot" : "board"}:play challenge:read challenge:write`);
  expect(oauth.searchParams.get("redirect_uri")).toBe("https://chess.test/lichess/callback");

  // lichess.org approves and sends the browser back with a code; the fake
  // checks the verifier against the one stored for this link
  const row = await env.DB.prepare("SELECT verifier FROM lichess_link_codes WHERE code = ?").bind(started.body.code).first<{ verifier: string }>();
  const challenge = btoa(String.fromCharCode(...new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(row!.verifier)))))
    .replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
  expect(oauth.searchParams.get("code_challenge")).toBe(challenge);
  const accessToken = `lio_${lichessUser}`;
  lichess.tokens.set(accessToken, { id: lichessUser, username: lichessUser === "tester" ? "Tester" : lichessUser,
    title: bot ? "BOT" : undefined });
  lichess.codes.set("authcode", { verifier: row!.verifier, token: accessToken });
  const back = await raw("GET", `/lichess/callback?code=authcode&state=${oauth.searchParams.get("state")}`);
  expect(back.status).toBe(200);
  expect(await back.text()).toContain("Linked as");
}

describe("linking", () => {
  it("links an account through lichess.org and stores the token encrypted", async () => {
    const t = await player("alice");
    expect((await call("GET", "/lichess/me", t)).body).toEqual({ linked: false });
    await link(t);
    const me = await call("GET", "/lichess/me", t);
    expect(me.body.linked).toBe(true);
    expect(me.body.username).toBe("Tester");
    const stored = await env.DB.prepare("SELECT token_enc FROM lichess_links").first<{ token_enc: string }>();
    expect(stored!.token_enc).not.toContain("lio_");
    // the code is used up
    expect(await env.DB.prepare("SELECT COUNT(*) AS n FROM lichess_link_codes").first<{ n: number }>()).toEqual({ n: 0 });
  });

  it("refuses an expired code, a wrong state, and a declined approval", async () => {
    const t = await player("alice");
    const started = await call("POST", "/lichess/link", t);
    clock += 11 * 60 * 1000;
    expect((await raw("GET", `/l/${started.body.code}`)).status).toBe(404);
    expect((await raw("GET", "/lichess/callback?code=x&state=nope")).status).toBe(400);
    clock -= 11 * 60 * 1000;
    const redirect = await raw("GET", `/l/${started.body.code}`);
    const state = new URL(redirect.headers.get("location")!).searchParams.get("state");
    const declined = await raw("GET", `/lichess/callback?error=access_denied&state=${state}`);
    expect(declined.status).toBe(400);
    expect((await call("GET", "/lichess/me", t)).body.linked).toBe(false);
  });

  it("unlinks and revokes the token", async () => {
    const t = await player("alice");
    await link(t);
    expect((await call("DELETE", "/lichess/link", t)).body).toEqual({ ok: true });
    expect(lichess.revoked).toEqual(["lio_tester"]);
    expect((await call("GET", "/lichess/me", t)).body.linked).toBe(false);
  });

  it("needs a link, and the server's key", async () => {
    const t = await player("alice");
    expect((await call("GET", "/lichess/games", t)).body.error).toBe("lichess_unlinked");
    delete env.LICHESS_TOKEN_KEY;
    expect((await call("POST", "/lichess/link", t)).status).toBe(503);
  });

  it("a token Lichess no longer accepts unlinks the account", async () => {
    const t = await player("alice");
    await link(t);
    lichess.tokens.clear();
    const r = await call("GET", "/lichess/games", t);
    expect(r.status).toBe(403);
    expect(r.body.error).toBe("lichess_unlinked");
    expect((await call("GET", "/lichess/me", t)).body.linked).toBe(false);
  });

  it("passes on Lichess's rate limit", async () => {
    const t = await player("alice");
    await link(t);
    lichess.rateLimited = true;
    const r = await call("GET", "/lichess/games", t);
    expect(r.status).toBe(429);
    expect(r.body.retryAfter).toBe(60);
  });
});

describe("games", () => {
  let t: string;
  beforeEach(async () => {
    t = await player("alice");
    await link(t);
  });

  it("lists games and challenges", async () => {
    lichess.addGame("Game0001", "tester", "bob", "white", "correspondence", "e2e4 e7e5");
    lichess.addGame("Game0002", "tester", "carol", "black", "rapid", "d2d4");
    lichess.challengesIn.push(challengeJson("Chal0009", "dave", "Tester", 3));
    const r = await call("GET", "/lichess/games", t);
    expect(r.status).toBe(200);
    expect(r.body.username).toBe("Tester");
    expect(r.body.games.map((g: any) => [g.id, g.myColor, g.opponent, g.yourTurn, g.ply])).toEqual([
      ["li_Game0001", "white", "bob", true, 2],
      ["li_Game0002", "black", "carol", true, 1],
    ]);
    expect(r.body.challenges).toEqual([expect.objectContaining({
      id: "Chal0009", direction: "in", opponent: "dave", timeControl: "3 days", speed: "correspondence",
    })]);
    // one request at a time
    expect(lichess.requests.slice(-2)).toEqual(["GET /api/account/playing", "GET /api/challenge"]);
  });

  it("reads a game, its clocks and draw offers, with castling as the king's move", async () => {
    // Lichess may write castling king-takes-rook
    lichess.addGame("Game0003", "tester", "bob", "black", "rapid",
      "e2e4 e7e5 g1f3 b8c6 f1c4 g8f6 e1h1");
    lichess.games.get("Game0003")!.full.state.wdraw = true;
    const r = await call("GET", "/lichess/games/li_Game0003?since=5", t);
    expect(r.status).toBe(200);
    expect(r.body).toMatchObject({
      id: "li_Game0003", myColor: "black", opponent: "bob", opponentRating: 1600, yourTurn: true, ply: 7,
      status: "active", drawOffer: "opponent", source: "lichess", speed: "rapid", canAbort: false,
      clock: { white: 600000, black: 590000, increment: 0 }, since: 5, moves: ["g8f6", "e1g1"],
    });
  });

  it("plays a move, checking it first", async () => {
    lichess.addGame("Game0004", "tester", "bob", "white", "correspondence");
    const bad = await call("POST", "/lichess/games/li_Game0004/moves", t, { ply: 0, uci: "e2e5" });
    expect(bad.body.error).toBe("illegal_move");
    const stale = await call("POST", "/lichess/games/li_Game0004/moves", t, { ply: 3, uci: "e2e4" });
    expect(stale.status).toBe(409);
    expect(stale.body.game.ply).toBe(0);
    const ok = await call("POST", "/lichess/games/li_Game0004/moves", t, { ply: 0, uci: "e2e4" });
    expect(ok.status).toBe(200);
    expect(ok.body).toMatchObject({ ply: 1, yourTurn: false, since: 0, moves: ["e2e4"], canAbort: true });
    expect(lichess.moves).toEqual(["Game0004 e2e4"]);
    // not my turn now
    const again = await call("POST", "/lichess/games/li_Game0004/moves", t, { ply: 1, uci: "e7e5" });
    expect(again.body.error).toBe("not_your_turn");
  });

  it("adds the queen to an unmarked promotion", async () => {
    lichess.addGame("Game0005", "tester", "bob", "white", "correspondence",
      "a2a4 h7h6 a4a5 h6h5 a5a6 h5h4 a6b7 h4h3");
    const r = await call("POST", "/lichess/games/li_Game0005/moves", t, { ply: 8, uci: "b7a8" });
    expect(r.status).toBe(200);
    expect(lichess.moves).toEqual(["Game0005 b7a8q"]);
  });

  it("resigns, aborts and offers draws", async () => {
    lichess.addGame("Game0006", "tester", "bob", "white", "correspondence", "e2e4");
    const draw = await call("POST", "/lichess/games/li_Game0006/draw", t, { action: "offer" });
    expect(draw.status).toBe(200);
    const resigned = await call("POST", "/lichess/games/li_Game0006/resign", t);
    expect(resigned.body).toMatchObject({ status: "finished", result: "black", reason: "resign" });
    lichess.addGame("Game0007", "tester", "bob", "white", "rapid");
    const aborted = await call("POST", "/lichess/games/li_Game0007/abort", t);
    expect(aborted.body).toMatchObject({ status: "finished", result: null, reason: "aborted" });
    expect(lichess.actions).toEqual(["draw yes Game0006", "resign Game0006", "abort Game0007"]);
  });

  it("refuses ids that aren't Lichess games", async () => {
    expect((await call("GET", "/lichess/games/g1", t)).status).toBe(404);
    expect((await call("GET", "/lichess/games/li_../../x", t)).status).toBe(404);
  });
});

describe("finding games", () => {
  let t: string;
  beforeEach(async () => {
    t = await player("alice");
    await link(t);
  });

  it("seeks a correspondence game", async () => {
    const r = await call("POST", "/lichess/seek", t, { days: 3, rated: true });
    expect(r.body).toEqual({ matched: false, correspondence: true, seekId: "seek1234" });
    expect(lichess.actions).toEqual(["seek days=3&rated=true"]);
  });

  it("holds a real-time seek, then lets go if nobody takes it", async () => {
    lichess.seekBehaviour = "hold";
    const r = await call("POST", "/lichess/seek", t, { minutes: 10, increment: 0 });
    expect(r.body).toEqual({ matched: false });
  });

  it("finds the game a real-time seek started", async () => {
    lichess.seekBehaviour = "match";
    const r = await call("POST", "/lichess/seek", t, { minutes: 15, increment: 10 });
    expect(r.body).toEqual({ matched: true, gameId: "li_Seek0001" });
  });

  it("seeks only rapid and slower", async () => {
    const r = await call("POST", "/lichess/seek", t, { minutes: 5, increment: 3 });
    expect(r.body.error).toBe("too_fast");
    expect((await call("POST", "/lichess/seek", t, { days: 4 })).status).toBe(400);
  });

  it("challenges a friend: correspondence waits, real time until accepted", async () => {
    const corr = await call("POST", "/lichess/challenge", t, { username: "friend", days: 3, color: "white" });
    expect(corr.body.status).toBe("waiting");
    expect(corr.body.challenge.opponent).toBe("friend");
    const live = await call("POST", "/lichess/challenge", t, { username: "friend", minutes: 5, increment: 0 });
    expect(live.body).toEqual({ status: "accepted", gameId: "li_Chal0001" });
    lichess.challengeAnswer = "declined";
    expect((await call("POST", "/lichess/challenge", t, { username: "friend", minutes: 10, increment: 0 })).body)
      .toEqual({ status: "declined", reason: "timeControl" });
    lichess.challengeAnswer = null;
    expect((await call("POST", "/lichess/challenge", t, { username: "friend", minutes: 10, increment: 0 })).body)
      .toEqual({ status: "not_accepted" });
    // a shorter hold, when asked
    env.LICHESS_HOLD_MS = "60000";
    const started = Date.now();
    expect((await call("POST", "/lichess/challenge", t, { username: "friend", minutes: 3, increment: 2, holdSeconds: 1 })).body)
      .toEqual({ status: "not_accepted" });
    expect(Date.now() - started).toBeLessThan(3_000);
    env.LICHESS_HOLD_MS = "200";
    expect((await call("POST", "/lichess/challenge", t, { username: "no good!", days: 3 })).status).toBe(400);
  });

  it("accepts and declines challenges", async () => {
    expect((await call("POST", "/lichess/challenges/Chal0009/accept", t)).body).toEqual({ ok: true, gameId: "li_Chal0009" });
    expect((await call("POST", "/lichess/challenges/Chal0008/decline", t)).body).toEqual({ ok: true, gameId: null });
    expect(lichess.actions).toEqual(["challenge accept Chal0009", "challenge decline Chal0008"]);
  });
});

describe("BOT accounts", () => {
  let t: string;
  beforeEach(async () => {
    t = await player("botrunner");
    await link(t, "pdbot", true);
  });

  it("links as a bot", async () => {
    expect((await call("GET", "/lichess/me", t)).body).toMatchObject({ linked: true, username: "pdbot", bot: true });
  });

  it("refuses to link an account that isn't a BOT as a bot", async () => {
    const u = await player("someone");
    const started = await call("POST", "/lichess/link", u, { bot: true });
    const redirect = await raw("GET", `/l/${started.body.code}`);
    const oauth = new URL(redirect.headers.get("location")!);
    const row = await env.DB.prepare("SELECT verifier FROM lichess_link_codes WHERE code = ?").bind(started.body.code).first<{ verifier: string }>();
    lichess.tokens.set("lio_person", { id: "person", username: "person" });
    lichess.codes.set("code2", { verifier: row!.verifier, token: "lio_person" });
    const back = await raw("GET", `/lichess/callback?code=code2&state=${oauth.searchParams.get("state")}`);
    expect(back.status).toBe(400);
    expect(await back.text()).toContain("BOT account");
    expect((await call("GET", "/lichess/me", u)).body.linked).toBe(false);
  });

  it("plays and resigns through the Bot API", async () => {
    lichess.addGame("BotGame1", "pdbot", "otherbot", "white", "rapid");
    const g = await call("GET", "/lichess/games/li_BotGame1", t);
    expect(g.body.yourTurn).toBe(true);
    const moved = await call("POST", "/lichess/games/li_BotGame1/moves", t, { ply: 0, uci: "e2e4" });
    expect(moved.status).toBe(200);
    expect(lichess.moves).toEqual(["BotGame1 e2e4"]);
    expect(lichess.requests).toContain("POST /api/bot/game/BotGame1/move/e2e4");
    expect((await call("POST", "/lichess/games/li_BotGame1/resign", t)).body.result).toBe("black");
    expect(lichess.requests).toContain("POST /api/bot/game/BotGame1/resign");
  });

  it("lists bots to challenge, and can't seek or answer draws", async () => {
    lichess.botsOnline = [
      { id: "pdbot", username: "pdbot", perfs: { rapid: { rating: 1700 } } },
      { id: "otherbot", username: "OtherBot", perfs: { rapid: { rating: 1800 }, blitz: { rating: 1650 } } },
    ];
    expect((await call("GET", "/lichess/bots?perf=blitz", t)).body.bots).toEqual([{ username: "OtherBot", rating: 1650 }]);
    const bots = await call("GET", "/lichess/bots", t);
    expect(bots.body).toEqual({ me: { rating: 1750, provisional: false }, bots: [{ username: "OtherBot", rating: 1800 }] });
    expect((await call("POST", "/lichess/seek", t, { minutes: 10, increment: 5 })).body.error).toBe("bot_cant_seek");
    lichess.addGame("BotGame2", "pdbot", "otherbot", "white", "rapid");
    expect((await call("POST", "/lichess/games/li_BotGame2/draw", t, { action: "offer" })).status).toBe(400);
  });

  it("only bots list bots", async () => {
    const u = await player("person");
    await link(u, "human");
    expect((await call("GET", "/lichess/bots", u)).body.error).toBe("not_a_bot");
  });
});

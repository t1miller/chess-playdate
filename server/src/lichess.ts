// Playing Lichess from the Playdate: the Worker links a player's Lichess
// account (OAuth with PKCE, approved on the player's phone) and passes
// their games and moves through Lichess's Board API. The Playdate can't
// keep a connection open, so it polls these endpoints; only the Worker
// talks to lichess.org.
//
//   POST   /lichess/link    {bot?}          -> {code, url, expiresAt}   start linking
//   GET    /l/:code              (no auth)  -> redirect to lichess.org to approve
//   GET    /lichess/callback     (no auth)  -> lichess.org sends the browser back here
//   GET    /lichess/me                      -> {linked, username, expiresAt, bot}
//   DELETE /lichess/link                    -> {ok}   unlink (and revoke the token)
//   GET    /lichess/games                   -> {username, bot, games: [GameView], challenges: [Challenge]}
//   GET    /lichess/games/:id?since=N       -> GameView + {since, moves}
//   POST   /lichess/games/:id/moves         {ply, uci} -> GameView + {since, moves}
//   POST   /lichess/games/:id/resign        -> GameView
//   POST   /lichess/games/:id/abort         -> GameView
//   POST   /lichess/games/:id/draw          {action: offer|accept|decline} -> GameView
//   POST   /lichess/seek                    {days} | {minutes, increment}, {rated} -> SeekResult
//   POST   /lichess/challenge               {username, days | minutes+increment, color, rated} -> ChallengeResult
//   POST   /lichess/challenges/:id/accept|decline|cancel -> {ok, gameId?}
//   GET    /lichess/bots?perf=blitz         -> {me: {rating, provisional}, bots: [{username, rating}]}  BOT accounts only
//
// A BOT account (linked with {bot: true}, which asks for the bot:play
// scope) plays through Lichess's Bot API instead: the same game, move,
// resign and abort calls under /api/bot/. Bots can't seek, so they find
// opponents by challenging other bots online (/lichess/bots).
//
// Game ids are "li_" + the Lichess game id. Lichess's rules: the Board API
// plays correspondence, rapid and classical (seeks), and blitz only in
// direct challenges.

import { CODE_LETTERS, HttpError, ID_LETTERS, json, randomString, readBody } from "./http";
import { checkMove, colorToMove, standardMoves, type Color, type Result } from "./rules";

export interface LichessEnv {
  DB: D1Database;
  // base64 of 32 random bytes (wrangler secret put LICHESS_TOKEN_KEY)
  LICHESS_TOKEN_KEY?: string;
  // tests: a fake lichess.org, and shorter waits
  LICHESS_FETCH?: typeof fetch;
  LICHESS_HOST?: string;
  LICHESS_HOLD_MS?: string;
}

interface Player {
  id: string;
  name: string;
}

const CLIENT_ID = "chess-playdate";
const SCOPES = "board:play challenge:read challenge:write";
const BOT_SCOPES = "bot:play challenge:read challenge:write";
const USER_AGENT = "chess-playdate/1.0 (Playdate chess game; +https://github.com/t1miller/chess-playdate)";
const LINK_CODE_MS = 10 * 60 * 1000;
// how long a real-time seek or challenge is held open per request (the
// Playdate asks again while it waits)
const HOLD_MS = 40_000;
const CORRESPONDENCE_DAYS = [1, 2, 3, 5, 7, 10, 14];
// Lichess's real-time speeds: (minutes * 60 + 40 * increment) seconds;
// the Board API seeks rapid (>= 8 min) and slower only
const RAPID_SECONDS = 8 * 60;
export const ID_PREFIX = "li_";

// ---------- Lichess HTTP

function host(env: LichessEnv): string {
  return env.LICHESS_HOST ?? "https://lichess.org";
}

function holdMs(env: LichessEnv): number {
  return Number(env.LICHESS_HOLD_MS ?? HOLD_MS) || HOLD_MS;
}

async function lichessFetch(env: LichessEnv, path: string, init: RequestInit & { token?: string } = {}): Promise<Response> {
  const headers = new Headers(init.headers);
  headers.set("user-agent", USER_AGENT);
  if (!headers.has("accept")) headers.set("accept", "application/json");
  if (init.token) headers.set("authorization", `Bearer ${init.token}`);
  const doFetch = env.LICHESS_FETCH ?? fetch;
  try {
    return await doFetch(`${host(env)}${path}`, { ...init, headers });
  } catch (e) {
    if (e instanceof Error && e.name === "AbortError") throw e;
    throw new HttpError(502, "lichess_unreachable", "couldn't reach lichess.org");
  }
}

function form(fields: Record<string, string | number | boolean | undefined>): URLSearchParams {
  const body = new URLSearchParams();
  for (const [k, v] of Object.entries(fields)) {
    if (v !== undefined) body.set(k, String(v));
  }
  return body;
}

async function errorMessage(res: Response): Promise<string> {
  try {
    const body = (await res.json()) as { error?: unknown };
    if (typeof body.error === "string") return body.error;
    if (body.error && typeof body.error === "object") return JSON.stringify(body.error);
  } catch {
    // not JSON
  }
  return `lichess said ${res.status}`;
}

// A call with the player's token. Lichess errors become HttpErrors: a
// rejected token unlinks the account.
async function call(env: LichessEnv, link: Link, method: string, path: string,
  body?: URLSearchParams, init: RequestInit = {}): Promise<Response> {
  const res = await lichessFetch(env, path, { ...init, method, body, token: link.token });
  if (res.ok) return res;
  if (res.status === 401) {
    await env.DB.prepare("DELETE FROM lichess_links WHERE player_id = ?").bind(link.playerId).run();
    throw new HttpError(403, "lichess_unlinked", "Lichess no longer accepts this link; link your account again");
  }
  if (res.status === 429) {
    throw new HttpError(429, "lichess_rate_limited", "Lichess asks us to slow down; try again in a minute", { retryAfter: 60 });
  }
  if (res.status === 404) throw new HttpError(404, "not_found", "Lichess doesn't know that game or player");
  throw new HttpError(res.status >= 500 ? 502 : 400, "lichess_rejected", await errorMessage(res));
}

async function callJson<T>(env: LichessEnv, link: Link, method: string, path: string, body?: URLSearchParams): Promise<T> {
  const res = await call(env, link, method, path, body);
  return (await res.json()) as T;
}

// reads an ndjson stream line by line until `onLine` returns true, the
// stream ends, or `ms` pass; then lets go of the connection. Returns why it
// stopped.
async function readLines(res: Response, ms: number, onLine: (line: unknown) => boolean,
  abort: AbortController): Promise<"done" | "ended" | "timeout"> {
  const body = res.body;
  if (!body) return "ended";
  const reader = body.getReader();
  const decoder = new TextDecoder();
  let buffered = "";
  let timer: ReturnType<typeof setTimeout> | undefined;
  const timeout = new Promise<"timeout">((resolve) => {
    timer = setTimeout(() => resolve("timeout"), ms);
  });
  try {
    for (;;) {
      const next = await Promise.race([reader.read(), timeout]);
      if (next === "timeout") return "timeout";
      if (next.done) return "ended";
      buffered += decoder.decode(next.value, { stream: true });
      let newline: number;
      while ((newline = buffered.indexOf("\n")) >= 0) {
        const line = buffered.slice(0, newline).trim();
        buffered = buffered.slice(newline + 1);
        if (line === "") continue; // keep-alive
        let parsed: unknown;
        try {
          parsed = JSON.parse(line);
        } catch {
          continue;
        }
        if (onLine(parsed)) return "done";
      }
    }
  } finally {
    clearTimeout(timer);
    abort.abort();
    reader.cancel().catch(() => {});
  }
}

// ---------- tokens, encrypted at rest

function b64(bytes: Uint8Array): string {
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s);
}

function unb64(text: string): Uint8Array {
  return Uint8Array.from(atob(text), (c) => c.charCodeAt(0));
}

function b64url(bytes: Uint8Array): string {
  return b64(bytes).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

async function tokenKey(env: LichessEnv): Promise<CryptoKey> {
  if (!env.LICHESS_TOKEN_KEY) {
    throw new HttpError(503, "lichess_not_configured", "Lichess play isn't set up on this server");
  }
  return crypto.subtle.importKey("raw", unb64(env.LICHESS_TOKEN_KEY), "AES-GCM", false, ["encrypt", "decrypt"]);
}

async function encryptToken(env: LichessEnv, token: string): Promise<string> {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const sealed = await crypto.subtle.encrypt({ name: "AES-GCM", iv }, await tokenKey(env), new TextEncoder().encode(token));
  const out = new Uint8Array(iv.length + sealed.byteLength);
  out.set(iv);
  out.set(new Uint8Array(sealed), iv.length);
  return b64(out);
}

async function decryptToken(env: LichessEnv, sealed: string): Promise<string> {
  const bytes = unb64(sealed);
  const plain = await crypto.subtle.decrypt({ name: "AES-GCM", iv: bytes.slice(0, 12) }, await tokenKey(env), bytes.slice(12));
  return new TextDecoder().decode(plain);
}

interface Link {
  playerId: string;
  lichessId: string;
  username: string;
  token: string;
  expiresAt: number;
  // a BOT account: games go through the Bot API
  bot: boolean;
}

// the Board API's or the Bot API's game calls
function gameApi(link: Link): string {
  return link.bot ? "/api/bot" : "/api/board";
}

interface LinkRow {
  player_id: string;
  lichess_id: string;
  username: string;
  token_enc: string;
  expires_at: number;
  bot: number;
}

async function findLink(env: LichessEnv, player: Player): Promise<LinkRow | null> {
  return env.DB.prepare("SELECT * FROM lichess_links WHERE player_id = ?").bind(player.id).first<LinkRow>();
}

async function requireLink(env: LichessEnv, player: Player, now: number): Promise<Link> {
  const row = await findLink(env, player);
  if (!row) throw new HttpError(403, "lichess_unlinked", "link your Lichess account first");
  if (row.expires_at <= now) {
    await env.DB.prepare("DELETE FROM lichess_links WHERE player_id = ?").bind(player.id).run();
    throw new HttpError(403, "lichess_unlinked", "your Lichess link has expired; link again");
  }
  return {
    playerId: row.player_id,
    lichessId: row.lichess_id,
    username: row.username,
    token: await decryptToken(env, row.token_enc),
    expiresAt: row.expires_at,
    bot: row.bot === 1,
  };
}

// ---------- linking

async function startLink(request: Request, url: URL, env: LichessEnv, player: Player, now: number): Promise<Response> {
  await tokenKey(env); // fail early if the server isn't set up
  // the body is optional: {bot: true} links a BOT account
  const text = await request.text();
  const bot = text.trim() !== "" && (await readBody(new Request(request.url, { method: "POST", body: text }))).bot === true;
  await env.DB.prepare("DELETE FROM lichess_link_codes WHERE player_id = ? OR expires_at < ?").bind(player.id, now).run();
  const verifier = randomString(ID_LETTERS, 64);
  const state = randomString(ID_LETTERS, 32);
  const expiresAt = now + LINK_CODE_MS;
  for (let attempt = 0; ; attempt++) {
    const code = randomString(CODE_LETTERS, 4);
    try {
      await env.DB.prepare(
        "INSERT INTO lichess_link_codes (code, player_id, verifier, state, expires_at, bot) VALUES (?, ?, ?, ?, ?, ?)",
      ).bind(code, player.id, verifier, state, expiresAt, bot ? 1 : 0).run();
      return json({ code, url: `${url.origin}/l/${code}`, expiresAt });
    } catch (e) {
      if (attempt < 8 && String(e).includes("UNIQUE")) continue;
      throw e;
    }
  }
}

function page(title: string, text: string, status = 200): Response {
  const escape = (s: string) => s.replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]!);
  const html = `<!doctype html><html><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${escape(title)}</title>
<style>body{font:18px/1.5 system-ui,sans-serif;max-width:28em;margin:3em auto;padding:0 1em;color:#222}h1{font-size:1.5em}</style>
</head><body><h1>${escape(title)}</h1><p>${escape(text)}</p></body></html>`;
  return new Response(html, { status, headers: { "content-type": "text/html; charset=utf-8" } });
}

// the address the Playdate shows: off to lichess.org to approve
async function linkRedirect(url: URL, env: LichessEnv, code: string, now: number): Promise<Response> {
  const row = await env.DB.prepare("SELECT * FROM lichess_link_codes WHERE code = ? AND expires_at > ?")
    .bind(code.toUpperCase(), now)
    .first<{ verifier: string; state: string; bot: number }>();
  if (!row) {
    return page("That code has expired", "Start again from the Lichess tab on your Playdate to get a new one.", 404);
  }
  const challenge = b64url(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(row.verifier))));
  const params = new URLSearchParams({
    response_type: "code",
    client_id: CLIENT_ID,
    redirect_uri: `${url.origin}/lichess/callback`,
    code_challenge_method: "S256",
    code_challenge: challenge,
    scope: row.bot === 1 ? BOT_SCOPES : SCOPES,
    state: row.state,
  });
  return Response.redirect(`${host(env)}/oauth?${params}`, 302);
}

// lichess.org sends the browser back here with an authorization code
async function linkCallback(url: URL, env: LichessEnv, now: number): Promise<Response> {
  const state = url.searchParams.get("state") ?? "";
  const row = await env.DB.prepare("SELECT * FROM lichess_link_codes WHERE state = ? AND expires_at > ?")
    .bind(state, now)
    .first<{ code: string; player_id: string; verifier: string; bot: number }>();
  if (!row) return page("That link has expired", "Start again from the Lichess tab on your Playdate.", 400);
  if (url.searchParams.get("error")) {
    await env.DB.prepare("DELETE FROM lichess_link_codes WHERE code = ?").bind(row.code).run();
    return page("Not linked", "You didn't approve the link. You can try again from your Playdate.", 400);
  }
  const tokenRes = await lichessFetch(env, "/api/token", {
    method: "POST",
    body: form({
      grant_type: "authorization_code",
      code: url.searchParams.get("code") ?? "",
      code_verifier: row.verifier,
      redirect_uri: `${url.origin}/lichess/callback`,
      client_id: CLIENT_ID,
    }),
  });
  if (!tokenRes.ok) return page("Not linked", "Lichess didn't accept the link. Try again from your Playdate.", 502);
  const { access_token: token, expires_in: expiresIn } = (await tokenRes.json()) as { access_token: string; expires_in: number };
  const accountRes = await lichessFetch(env, "/api/account", { token });
  if (!accountRes.ok) return page("Not linked", "Couldn't read your Lichess account. Try again from your Playdate.", 502);
  const account = (await accountRes.json()) as { id: string; username: string; title?: string };
  const isBot = account.title === "BOT";
  if (row.bot === 1 && !isBot) {
    await env.DB.prepare("DELETE FROM lichess_link_codes WHERE code = ?").bind(row.code).run();
    return page("Not a bot account", `${account.username} isn't a Lichess BOT account. Upgrade it first (see tests/rating/LICHESS.md), then link again.`, 400);
  }
  await env.DB.batch([
    env.DB.prepare(
      `INSERT INTO lichess_links (player_id, lichess_id, username, token_enc, expires_at, created_at, bot)
       VALUES (?, ?, ?, ?, ?, ?, ?)
       ON CONFLICT(player_id) DO UPDATE SET lichess_id = excluded.lichess_id, username = excluded.username,
         token_enc = excluded.token_enc, expires_at = excluded.expires_at, created_at = excluded.created_at,
         bot = excluded.bot`,
    ).bind(row.player_id, account.id, account.username, await encryptToken(env, token), now + expiresIn * 1000, now,
      isBot ? 1 : 0),
    env.DB.prepare("DELETE FROM lichess_link_codes WHERE code = ?").bind(row.code),
  ]);
  return page(`Linked as ${account.username}`, "All set. Go back to your Playdate: your Lichess games are on the Lichess tab.");
}

async function me(env: LichessEnv, player: Player, now: number): Promise<Response> {
  const row = await findLink(env, player);
  if (!row || row.expires_at <= now) return json({ linked: false });
  return json({ linked: true, username: row.username, expiresAt: row.expires_at, bot: row.bot === 1 });
}

async function unlink(env: LichessEnv, player: Player, now: number): Promise<Response> {
  const row = await findLink(env, player);
  if (row) {
    try {
      const token = await decryptToken(env, row.token_enc);
      await lichessFetch(env, "/api/token", { method: "DELETE", token });
    } catch {
      // gone already, or Lichess is unreachable: forget it anyway
    }
    await env.DB.prepare("DELETE FROM lichess_links WHERE player_id = ?").bind(player.id).run();
  }
  void now;
  return json({ ok: true });
}

// ---------- games

interface LichessPlayer {
  id?: string | null;
  name?: string;
  username?: string;
  rating?: number;
  aiLevel?: number;
  ai?: number;
}

interface GameState {
  moves: string;
  wtime: number;
  btime: number;
  winc: number;
  binc: number;
  status: string;
  winner?: Color;
  wdraw?: boolean;
  bdraw?: boolean;
}

interface GameFull {
  type: "gameFull";
  id: string;
  variant: { key: string };
  speed: string;
  rated: boolean;
  initialFen: string;
  clock?: { initial: number; increment: number } | null;
  daysPerTurn?: number;
  white: LichessPlayer;
  black: LichessPlayer;
  state: GameState;
}

export interface LichessGameView {
  id: string;
  code: string;
  visibility: "open";
  status: "active" | "finished";
  myColor: Color;
  opponent: string;
  yourTurn: boolean;
  ply: number;
  lastMove: string | null;
  result: Result | null;
  reason: string | null;
  drawOffer: "me" | "opponent" | null;
  updatedAt: number;
  // Lichess only
  source: "lichess";
  speed: string;
  rated: boolean;
  opponentRating: number | null;
  // real-time games: ms left as of this answer, and the increment
  clock: { white: number; black: number; increment: number } | null;
  daysPerTurn: number | null;
  canAbort: boolean;
}

function playerName(p: LichessPlayer): string {
  const level = p.aiLevel ?? p.ai;
  if (level !== undefined) return `Stockfish level ${level}`;
  return p.name ?? p.username ?? "Anonymous";
}

// how a finished game ended, in the words GameView uses
function outcome(state: GameState): { result: Result | null; reason: string } | null {
  switch (state.status) {
    case "created":
    case "started":
      return null;
    case "mate": return { result: state.winner ?? null, reason: "checkmate" };
    case "resign": return { result: state.winner ?? null, reason: "resign" };
    case "outoftime":
    case "timeout": return { result: state.winner ?? "draw", reason: "timeout" };
    case "stalemate": return { result: "draw", reason: "stalemate" };
    case "insufficientMaterialClaim": return { result: "draw", reason: "insufficient" };
    case "draw": return { result: "draw", reason: "agreement" };
    case "aborted":
    case "noStart": return { result: null, reason: "aborted" };
    default: return { result: state.winner ?? "draw", reason: "other" };
  }
}

function gameView(full: GameFull, link: Link, now: number) {
  const myColor: Color = full.white.id?.toLowerCase() === link.lichessId.toLowerCase() ? "white" : "black";
  const opp = myColor === "white" ? full.black : full.white;
  const { moves } = standardMoves(full.state.moves.trim() === "" ? [] : full.state.moves.trim().split(/\s+/));
  const end = outcome(full.state);
  const myDraw = myColor === "white" ? full.state.wdraw : full.state.bdraw;
  const theirDraw = myColor === "white" ? full.state.bdraw : full.state.wdraw;
  const view: LichessGameView = {
    id: ID_PREFIX + full.id,
    code: "",
    visibility: "open",
    status: end ? "finished" : "active",
    myColor,
    opponent: playerName(opp),
    yourTurn: !end && colorToMove(moves.length) === myColor,
    ply: moves.length,
    lastMove: moves.length > 0 ? moves[moves.length - 1] : null,
    result: end?.result ?? null,
    reason: end?.reason ?? null,
    drawOffer: theirDraw ? "opponent" : myDraw ? "me" : null,
    updatedAt: now,
    source: "lichess",
    speed: full.speed,
    rated: full.rated,
    opponentRating: opp.rating ?? null,
    clock: full.clock ? { white: full.state.wtime, black: full.state.btime, increment: full.clock.increment } : null,
    daysPerTurn: full.daysPerTurn ?? null,
    canAbort: !end && moves.length < 2,
  };
  return { view, moves };
}

function lichessId(id: string): string {
  if (!id.startsWith(ID_PREFIX) || !/^[A-Za-z0-9]{8}$/.test(id.slice(ID_PREFIX.length))) {
    throw new HttpError(404, "not_found", "no such game");
  }
  return id.slice(ID_PREFIX.length);
}

// the game as it stands: the first line of its Board API stream
async function fetchGame(env: LichessEnv, link: Link, id: string): Promise<GameFull> {
  const abort = new AbortController();
  const res = await call(env, link, "GET", `${gameApi(link)}/game/stream/${lichessId(id)}`, undefined,
    { headers: { accept: "application/x-ndjson" }, signal: abort.signal });
  let full: GameFull | null = null;
  await readLines(res, 10_000, (line) => {
    if (line && typeof line === "object" && (line as { type?: string }).type === "gameFull") {
      full = line as GameFull;
      return true;
    }
    return false;
  }, abort);
  if (!full) throw new HttpError(502, "lichess_unreachable", "Lichess didn't send the game");
  const game = full as GameFull;
  if (game.variant.key !== "standard" || game.initialFen !== "startpos") {
    throw new HttpError(400, "unsupported_game", "only standard chess from the starting position can be played here");
  }
  return game;
}

function withMoves(view: LichessGameView, moves: string[], since: number) {
  const from = Math.min(Math.max(0, Math.floor(since)), moves.length);
  return { ...view, since: from, moves: moves.slice(from) };
}

interface NowPlaying {
  gameId: string;
  fen: string;
  color: Color;
  lastMove: string;
  isMyTurn: boolean;
  secondsLeft: number | null;
  speed: string;
  rated: boolean;
  opponent: LichessPlayer;
  variant: { key: string };
  hasMoved: boolean;
}

interface ChallengeJson {
  id: string;
  status: string;
  direction?: "in" | "out";
  challenger: { name: string; rating?: number };
  destUser: { name: string; rating?: number } | null;
  variant: { key: string };
  rated: boolean;
  speed: string;
  timeControl: { type: string; limit?: number; increment?: number; daysPerTurn?: number; show?: string };
  color: string;
  initialFen?: string;
}

function plyFromFen(fen: string): number {
  const fields = fen.split(" ");
  if (fields.length < 6) return 0;
  return (Number(fields[5]) - 1) * 2 + (fields[1] === "b" ? 1 : 0);
}

function timeControlText(tc: ChallengeJson["timeControl"]): string {
  if (tc.type === "correspondence") return `${tc.daysPerTurn ?? "?"} days`;
  if (tc.type === "clock") return tc.show ?? `${(tc.limit ?? 0) / 60}+${tc.increment ?? 0}`;
  return "unlimited";
}

function challengeView(c: ChallengeJson, direction: "in" | "out") {
  return {
    id: c.id,
    direction,
    opponent: direction === "in" ? c.challenger.name : c.destUser?.name ?? "anyone",
    opponentRating: (direction === "in" ? c.challenger.rating : c.destUser?.rating) ?? null,
    speed: c.speed,
    timeControl: timeControlText(c.timeControl),
    rated: c.rated,
    // the colour the challenger asked for
    color: c.color,
  };
}

async function listGames(env: LichessEnv, link: Link, now: number): Promise<Response> {
  const playing = await callJson<{ nowPlaying: NowPlaying[] }>(env, link, "GET", "/api/account/playing?nb=50");
  const games = playing.nowPlaying
    .filter((g) => g.variant.key === "standard")
    .map((g) => ({
      id: ID_PREFIX + g.gameId,
      code: "",
      visibility: "open",
      status: "active",
      myColor: g.color,
      opponent: playerName(g.opponent),
      yourTurn: g.isMyTurn,
      ply: plyFromFen(g.fen),
      lastMove: g.lastMove || null,
      result: null,
      reason: null,
      drawOffer: null,
      updatedAt: now,
      source: "lichess",
      speed: g.speed,
      rated: g.rated,
      opponentRating: g.opponent.rating ?? null,
      secondsLeft: g.secondsLeft ?? null,
    }));
  games.sort((a, b) => Number(b.yourTurn) - Number(a.yourTurn));
  // one request at a time, as Lichess asks
  const challenges = await callJson<{ in: ChallengeJson[]; out: ChallengeJson[] }>(env, link, "GET", "/api/challenge");
  const standard = (c: ChallengeJson) => c.variant.key === "standard" && (!c.initialFen || c.initialFen === "startpos");
  return json({
    username: link.username,
    bot: link.bot,
    games,
    challenges: [
      ...challenges.in.filter(standard).map((c) => challengeView(c, "in")),
      ...challenges.out.filter(standard).map((c) => challengeView(c, "out")),
    ],
  });
}

async function getGame(url: URL, env: LichessEnv, link: Link, id: string, now: number): Promise<Response> {
  const { view, moves } = gameView(await fetchGame(env, link, id), link, now);
  return json(withMoves(view, moves, Number(url.searchParams.get("since") ?? 0) || 0));
}

async function postMove(request: Request, env: LichessEnv, link: Link, id: string, now: number): Promise<Response> {
  const body = await readBody(request);
  const full = await fetchGame(env, link, id);
  const { view, moves } = gameView(full, link, now);
  const conflict = (code: string, message: string) => new HttpError(409, code, message, { game: withMoves(view, moves, 0) });
  if (view.status !== "active") throw conflict("game_not_active", "this game isn't being played");
  if (typeof body.ply !== "number" || body.ply !== view.ply) throw conflict("stale_ply", "the game has moved on; reload it");
  if (!view.yourTurn) throw conflict("not_your_turn", "it's your opponent's turn");
  const uci = typeof body.uci === "string" ? body.uci.toLowerCase() : "";
  const check = checkMove(standardMoves(moves).position, uci);
  if (!check.ok) {
    throw new HttpError(400, check.error, check.error === "illegal_move" ? `${uci} isn't legal here` : "moves look like e2e4");
  }
  try {
    await call(env, link, "POST", `${gameApi(link)}/game/${lichessId(id)}/move/${check.uci}`);
  } catch (e) {
    // e.g. the opponent moved or resigned meanwhile: send the latest
    if (e instanceof HttpError && e.code === "lichess_rejected") {
      const fresh = gameView(await fetchGame(env, link, id), link, now);
      throw new HttpError(409, "stale_ply", e.message, { game: withMoves(fresh.view, fresh.moves, 0) });
    }
    throw e;
  }
  const after = [...moves, check.uci];
  const next: LichessGameView = {
    ...view,
    ply: after.length,
    lastMove: check.uci,
    yourTurn: false,
    drawOffer: null,
    canAbort: after.length < 2,
    status: check.end ? "finished" : "active",
    result: check.end?.result ?? null,
    reason: check.end?.reason ?? null,
  };
  return json(withMoves(next, after, view.ply));
}

async function gameAction(request: Request, env: LichessEnv, link: Link, id: string, action: string, now: number): Promise<Response> {
  const gid = lichessId(id);
  if (action === "resign") {
    await call(env, link, "POST", `${gameApi(link)}/game/${gid}/resign`);
  } else if (action === "abort") {
    await call(env, link, "POST", `${gameApi(link)}/game/${gid}/abort`);
  } else if (action === "draw") {
    if (link.bot) throw new HttpError(400, "bad_request", "bots don't offer or answer draws here");
    const body = await readBody(request);
    const answer = body.action === "offer" || body.action === "accept" ? "yes" : body.action === "decline" ? "no" : null;
    if (!answer) throw new HttpError(400, "bad_request", "action is offer, accept or decline");
    await call(env, link, "POST", `/api/board/game/${gid}/draw/${answer}`);
  } else {
    throw new HttpError(404, "not_found", "no such endpoint");
  }
  const { view } = gameView(await fetchGame(env, link, id), link, now);
  return json(view);
}

// ---------- finding games

// minutes + increment, or days, from a request; real-time ones must be
// rapid or slower unless `allowBlitz` (challenges)
function timeControl(body: Record<string, unknown>, allowBlitz: boolean): { days: number } | { minutes: number; increment: number } {
  if (body.days !== undefined) {
    if (typeof body.days !== "number" || !CORRESPONDENCE_DAYS.includes(body.days)) {
      throw new HttpError(400, "bad_request", `days is one of ${CORRESPONDENCE_DAYS.join(", ")}`);
    }
    return { days: body.days };
  }
  const minutes = body.minutes;
  const increment = body.increment ?? 0;
  if (typeof minutes !== "number" || !Number.isInteger(minutes) || minutes < 1 || minutes > 180
    || typeof increment !== "number" || !Number.isInteger(increment) || increment < 0 || increment > 60) {
    throw new HttpError(400, "bad_request", "give days, or minutes (1-180) and increment (0-60)");
  }
  if (!allowBlitz && minutes * 60 + 40 * increment < RAPID_SECONDS) {
    throw new HttpError(400, "too_fast", "Lichess only pairs rapid, classical and correspondence games here");
  }
  return { minutes, increment };
}

async function playingIds(env: LichessEnv, link: Link): Promise<Set<string>> {
  const playing = await callJson<{ nowPlaying: NowPlaying[] }>(env, link, "GET", "/api/account/playing?nb=50");
  return new Set(playing.nowPlaying.map((g) => g.gameId));
}

// A seek. Correspondence seeks wait on Lichess for someone to join; a
// real-time seek only lives while its connection is open, so this holds it
// for up to HOLD_MS: {matched: true, gameId} if someone took it, else
// {matched: false} and the Playdate asks again.
async function seek(request: Request, env: LichessEnv, link: Link): Promise<Response> {
  if (link.bot) throw new HttpError(400, "bot_cant_seek", "Lichess doesn't pair bots; challenge one instead");
  const body = await readBody(request);
  const tc = timeControl(body, false);
  const rated = body.rated === true;
  if ("days" in tc) {
    const res = await callJson<{ id?: string }>(env, link, "POST", "/api/board/seek", form({ days: tc.days, rated }));
    return json({ matched: false, correspondence: true, seekId: res.id ?? null });
  }
  const before = await playingIds(env, link);
  const abort = new AbortController();
  const res = await call(env, link, "POST", "/api/board/seek",
    form({ time: tc.minutes, increment: tc.increment, rated }), { signal: abort.signal });
  const why = await readLines(res, holdMs(env), () => false, abort);
  if (why === "timeout") return json({ matched: false });
  // the seek ended: taken, or expired
  for (const id of await playingIds(env, link)) {
    if (!before.has(id)) return json({ matched: true, gameId: ID_PREFIX + id });
  }
  return json({ matched: false });
}

// A challenge to a Lichess user. Correspondence challenges wait on Lichess;
// a real-time one is held open (up to HOLD_MS) until it's accepted or
// declined, else withdrawn.
async function challenge(request: Request, env: LichessEnv, link: Link): Promise<Response> {
  const body = await readBody(request);
  const username = typeof body.username === "string" ? body.username.trim() : "";
  if (!/^[A-Za-z0-9_-]{2,30}$/.test(username)) throw new HttpError(400, "bad_request", "that isn't a Lichess username");
  const tc = timeControl(body, true);
  const color = body.color === "white" || body.color === "black" ? body.color : "random";
  const rated = body.rated === true;
  const path = `/api/challenge/${encodeURIComponent(username)}`;
  if ("days" in tc) {
    const c = await callJson<ChallengeJson>(env, link, "POST", path, form({ days: tc.days, color, rated }));
    return json({ status: "waiting", challenge: challengeView(c, "out") });
  }
  const abort = new AbortController();
  const res = await call(env, link, "POST", path, form({
    "clock.limit": tc.minutes * 60, "clock.increment": tc.increment, color, rated, keepAliveStream: true,
  }), { signal: abort.signal, headers: { accept: "application/x-ndjson" } });
  let id: string | null = null;
  let done: string | null = null;
  // a shorter hold if asked (the Playdate's connection may not last the
  // full HOLD_MS); an unanswered challenge is withdrawn when it ends
  const hold = typeof body.holdSeconds === "number" && body.holdSeconds >= 1
    ? Math.min(holdMs(env), body.holdSeconds * 1000) : holdMs(env);
  const why = await readLines(res, hold, (line) => {
    const l = line as { id?: string; challenge?: { id: string }; done?: string };
    if (l.challenge?.id) id = l.challenge.id;
    else if (l.id && !id) id = l.id;
    if (l.done) {
      done = l.done;
      return true;
    }
    return false;
  }, abort);
  if (done === "accepted" && id) return json({ status: "accepted", gameId: ID_PREFIX + id });
  if (done === "declined" && id) return json({ status: "declined", reason: await declineReason(env, link, id) });
  if (done) return json({ status: done });
  return json({ status: why === "timeout" ? "not_accepted" : "ended" });
}

// why a challenge was declined ("timeControl", "noBot", ...), or null
async function declineReason(env: LichessEnv, link: Link, id: string): Promise<string | null> {
  try {
    const c = await callJson<{ declineReasonKey?: string; declineReason?: string }>(env, link, "GET", `/api/challenge/${id}/show`);
    return c.declineReasonKey ?? c.declineReason ?? null;
  } catch {
    return null;
  }
}

async function challengeAction(env: LichessEnv, link: Link, id: string, action: string): Promise<Response> {
  if (!/^[A-Za-z0-9]{8}$/.test(id) || !["accept", "decline", "cancel"].includes(action)) {
    throw new HttpError(404, "not_found", "no such endpoint");
  }
  await call(env, link, "POST", `/api/challenge/${id}/${action}`);
  // an accepted challenge becomes a game with the same id
  return json({ ok: true, gameId: action === "accept" ? ID_PREFIX + id : null });
}

// The bots online now, with their ratings in one pool (?perf=blitz|rapid|
// classical, default rapid), for a BOT account to challenge; and this
// account's own rating there.
async function listBots(url: URL, env: LichessEnv, link: Link): Promise<Response> {
  if (!link.bot) throw new HttpError(400, "not_a_bot", "only BOT accounts can list bots to play");
  const perfParam = url.searchParams.get("perf") ?? "rapid";
  const perf = ["bullet", "blitz", "rapid", "classical"].includes(perfParam) ? perfParam : "rapid";
  const account = await callJson<{ perfs?: Record<string, { rating?: number; prov?: boolean }> }>(env, link, "GET", "/api/account");
  const abort = new AbortController();
  const res = await call(env, link, "GET", "/api/bot/online?nb=100", undefined,
    { headers: { accept: "application/x-ndjson" }, signal: abort.signal });
  const bots: { username: string; rating: number | null }[] = [];
  await readLines(res, 10_000, (line) => {
    const u = line as { id?: string; username?: string; perfs?: Record<string, { rating?: number }> };
    if (u.username && u.id !== link.lichessId) bots.push({ username: u.username, rating: u.perfs?.[perf]?.rating ?? null });
    return false;
  }, abort);
  const mine = account.perfs?.[perf];
  return json({ me: { rating: mine?.rating ?? null, provisional: mine?.prov === true }, bots });
}

// ---------- routing

// /l/:code and /lichess/callback, which the phone's browser opens (no token)
export async function handlePublicLichess(url: URL, env: LichessEnv, parts: string[], now: number): Promise<Response | null> {
  if (parts[0] === "l" && parts.length === 2) return linkRedirect(url, env, parts[1], now);
  if (parts[0] === "lichess" && parts[1] === "callback" && parts.length === 2) return linkCallback(url, env, now);
  return null;
}

export async function handleLichess(request: Request, url: URL, env: LichessEnv, player: Player,
  parts: string[], now: number): Promise<Response> {
  const method = request.method;
  const [, a, b, c] = parts;
  if (a === "link" && parts.length === 2 && method === "POST") return startLink(request, url, env, player, now);
  if (a === "link" && parts.length === 2 && method === "DELETE") return unlink(env, player, now);
  if (a === "me" && parts.length === 2 && method === "GET") return me(env, player, now);

  const link = await requireLink(env, player, now);
  if (a === "games" && parts.length === 2 && method === "GET") return listGames(env, link, now);
  if (a === "games" && parts.length === 3 && method === "GET") return getGame(url, env, link, b, now);
  if (a === "games" && parts.length === 4 && method === "POST") {
    if (c === "moves") return postMove(request, env, link, b, now);
    return gameAction(request, env, link, b, c, now);
  }
  if (a === "seek" && parts.length === 2 && method === "POST") return seek(request, env, link);
  if (a === "challenge" && parts.length === 2 && method === "POST") return challenge(request, env, link);
  if (a === "challenges" && parts.length === 4 && method === "POST") return challengeAction(env, link, b, c);
  if (a === "bots" && parts.length === 2 && method === "GET") return listBots(url, env, link);
  throw new HttpError(404, "not_found", "no such endpoint");
}

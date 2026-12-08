// HTTP API for online play. Every response is JSON; errors are
// { "error": "<code>", "message": "<text>" } with a 4xx status.
//
//   POST   /players            {name}               -> {id, name, token}
//   GET    /me                                      -> {id, name}
//   GET    /lobby                                   -> {games: [LobbyGame]}
//   GET    /games                                   -> {games: [GameView], activity: Activity}   my games
//   POST   /games              {color, visibility}  -> GameView
//   POST   /games/join         {code}               -> GameView
//   GET    /games/:id?since=N                       -> GameView + {moves: [uci after ply N]}
//   POST   /games/:id/join                          -> GameView
//   POST   /games/:id/moves    {ply, uci}           -> GameView + {moves}
//   POST   /games/:id/resign                        -> GameView
//   POST   /games/:id/draw     {action}             -> GameView   offer | accept | decline
//   POST   /games/:id/cancel                        -> {ok: true}  cancel a game nobody joined
//   DELETE /games/:id                               -> {ok: true}  the same
//
//   POST   /reports            {description, meta, files} -> {id, code}   a bug report (reports.ts)
//
// Everything but POST /players and POST /reports needs "Authorization: Bearer <token>".
// Lichess play (/lichess/..., and the /l/:code linking page) is in lichess.ts.

import { CODE_LETTERS, HttpError, ID_LETTERS, json, limitRate, randomString, readBody, sha256Hex } from "./http";
import { handleLichess, handlePublicLichess, type LichessEnv } from "./lichess";
import { cleanupReports, createReport, type ReportsEnv } from "./reports";
import { checkMove, colorToMove, otherColor, plyOf, positionAfter, splitMoves, type Color, type Result } from "./rules";

export interface Env extends LichessEnv, ReportsEnv {
  DB: D1Database;
  CODES_ONLY?: string;
}

export const LIMITS = {
  maxLiveGamesPerPlayer: 10,
  lobbySize: 20,
  inboxSize: 50,
  // finished games stay in "my games" this long
  finishedVisibleMs: 7 * 24 * 3600 * 1000,
  // games nobody joined are removed after this long
  waitingExpiryMs: 7 * 24 * 3600 * 1000,
  // a player who doesn't move for this long loses
  moveTimeoutMs: 14 * 24 * 3600 * 1000,
  requestsPerMinute: 120,
  // a player counts as online this long after their Playdate last asked
  // the server anything (it asks every 3-20 s while online play is open)
  onlineWindowMs: 2 * 60 * 1000,
  // last_seen is written at most this often per player
  lastSeenEveryMs: 60 * 1000,
};

// how many other players are around, for the lobby's header
export interface Activity {
  // other players whose Playdate asked the server something lately
  online: number;
  // of those, the ones with an open game waiting for an opponent (null when
  // the lobby is off: CODES_ONLY)
  looking: number | null;
}

const NAME = /^[A-Za-z0-9_]{3,12}$/;

interface Player {
  id: string;
  name: string;
}

interface GameRow {
  id: string;
  code: string;
  creator_id: string;
  white_id: string | null;
  black_id: string | null;
  visibility: "open" | "private";
  status: "waiting" | "active" | "finished";
  result: Result | null;
  reason: string | null;
  moves: string;
  ply: number;
  fen: string | null;
  positions: string | null;
  draw_offer_by: Color | null;
  created_at: number;
  updated_at: number;
  white_name: string | null;
  black_name: string | null;
}

export interface GameView {
  id: string;
  code: string;
  visibility: "open" | "private";
  status: "waiting" | "active" | "finished";
  myColor: Color;
  opponent: string | null;
  yourTurn: boolean;
  ply: number;
  lastMove: string | null;
  result: Result | null;
  reason: string | null;
  drawOffer: "me" | "opponent" | null;
  updatedAt: number;
}

function rateLimit(key: string, now: number): void {
  limitRate(key, now, LIMITS.requestsPerMinute, 60_000);
}

async function authenticate(request: Request, env: Env, now: number): Promise<Player> {
  const header = request.headers.get("authorization") ?? "";
  const token = header.startsWith("Bearer ") ? header.slice(7).trim() : "";
  if (token === "") throw new HttpError(401, "unauthorized", "missing token");
  rateLimit(token, now);
  const row = await env.DB.prepare("SELECT id, name, last_seen FROM players WHERE token_hash = ?")
    .bind(await sha256Hex(token))
    .first<Player & { last_seen: number }>();
  if (!row) throw new HttpError(401, "unauthorized", "unknown token");
  if (now - row.last_seen >= LIMITS.lastSeenEveryMs) {
    await env.DB.prepare("UPDATE players SET last_seen = ? WHERE id = ?").bind(now, row.id).run();
  }
  return { id: row.id, name: row.name };
}

const GAME_SELECT = `
  SELECT g.*, w.name AS white_name, b.name AS black_name
  FROM games g
  LEFT JOIN players w ON w.id = g.white_id
  LEFT JOIN players b ON b.id = g.black_id`;

async function loadGame(env: Env, id: string): Promise<GameRow> {
  const row = await env.DB.prepare(`${GAME_SELECT} WHERE g.id = ?`).bind(id).first<GameRow>();
  if (!row) throw new HttpError(404, "not_found", "no such game");
  return row;
}

function myColorIn(row: GameRow, player: Player): Color | null {
  if (row.white_id === player.id) return "white";
  if (row.black_id === player.id) return "black";
  return null;
}

async function loadMyGame(env: Env, id: string, player: Player): Promise<{ row: GameRow; color: Color }> {
  const row = await loadGame(env, id);
  const color = myColorIn(row, player);
  // other people's games look the same as missing ones
  if (!color) throw new HttpError(404, "not_found", "no such game");
  return { row, color };
}

function view(row: GameRow, color: Color): GameView {
  const moves = splitMoves(row.moves);
  return {
    id: row.id,
    code: row.code,
    visibility: row.visibility,
    status: row.status,
    myColor: color,
    opponent: color === "white" ? row.black_name : row.white_name,
    yourTurn: row.status === "active" && colorToMove(row.ply) === color,
    ply: row.ply,
    lastMove: moves.length > 0 ? moves[moves.length - 1] : null,
    result: row.result,
    reason: row.reason,
    drawOffer: row.draw_offer_by === null ? null : row.draw_offer_by === color ? "me" : "opponent",
    updatedAt: row.updated_at,
  };
}

// the game with the moves after ply `since`
function viewWithMoves(row: GameRow, color: Color, since: number) {
  const moves = splitMoves(row.moves);
  const from = Math.min(Math.max(0, Math.floor(since)), moves.length);
  return { ...view(row, color), since: from, moves: moves.slice(from) };
}

async function checkGameLimit(env: Env, player: Player): Promise<void> {
  const row = await env.DB.prepare(
    `SELECT COUNT(*) AS n FROM games
     WHERE status IN ('waiting', 'active') AND (white_id = ?1 OR black_id = ?1)`,
  )
    .bind(player.id)
    .first<{ n: number }>();
  if ((row?.n ?? 0) >= LIMITS.maxLiveGamesPerPlayer) {
    throw new HttpError(429, "too_many_games", `you can have at most ${LIMITS.maxLiveGamesPerPlayer} games going`);
  }
}

function codesOnly(env: Env): boolean {
  return env.CODES_ONLY === "1";
}

// ---------- handlers

async function createPlayer(request: Request, env: Env, now: number): Promise<Response> {
  rateLimit("create-player", now);
  const body = await readBody(request);
  const name = typeof body.name === "string" ? body.name.trim() : "";
  if (!NAME.test(name)) {
    throw new HttpError(400, "bad_name", "names are 3-12 letters, numbers or _");
  }
  const id = randomString(ID_LETTERS, 12);
  const token = randomString(ID_LETTERS, 40);
  await env.DB.prepare("INSERT INTO players (id, token_hash, name, created_at, last_seen) VALUES (?, ?, ?, ?, ?)")
    .bind(id, await sha256Hex(token), name, now, now)
    .run();
  return json({ id, name, token }, 201);
}

async function lobby(env: Env, player: Player): Promise<Response> {
  if (codesOnly(env)) throw new HttpError(404, "not_found", "the lobby is turned off; join by code");
  const { results } = await env.DB.prepare(
    `SELECT g.id, g.white_id, g.created_at, p.name AS creator
     FROM games g JOIN players p ON p.id = g.creator_id
     WHERE g.status = 'waiting' AND g.visibility = 'open' AND g.creator_id != ?
     ORDER BY g.created_at DESC LIMIT ?`,
  )
    .bind(player.id, LIMITS.lobbySize)
    .all<{ id: string; white_id: string | null; created_at: number; creator: string }>();
  return json({
    games: results.map((g) => ({
      id: g.id,
      creator: g.creator,
      // the color whoever joins will play
      yourColor: g.white_id === null ? "white" : "black",
      createdAt: g.created_at,
    })),
  });
}

async function myGames(env: Env, player: Player, now: number): Promise<Response> {
  const { results } = await env.DB.prepare(
    `${GAME_SELECT}
     WHERE (g.white_id = ?1 OR g.black_id = ?1)
       AND (g.status IN ('waiting', 'active') OR g.updated_at > ?2)
     ORDER BY g.updated_at DESC LIMIT ?3`,
  )
    .bind(player.id, now - LIMITS.finishedVisibleMs, LIMITS.inboxSize)
    .all<GameRow>();
  const games = results.map((row) => view(row, myColorIn(row, player)!));
  // games waiting on you first, then the rest, newest first
  const rank = (g: GameView) => (g.yourTurn ? 0 : g.status === "finished" ? 2 : 1);
  games.sort((a, b) => rank(a) - rank(b) || b.updatedAt - a.updatedAt);
  return json({ games, activity: await activity(env, player, now) });
}

async function activity(env: Env, player: Player, now: number): Promise<Activity> {
  const since = now - LIMITS.onlineWindowMs;
  const online = await env.DB.prepare("SELECT COUNT(*) AS n FROM players WHERE last_seen > ? AND id != ?")
    .bind(since, player.id)
    .first<{ n: number }>();
  let looking: number | null = null;
  if (!codesOnly(env)) {
    const row = await env.DB.prepare(
      `SELECT COUNT(DISTINCT g.creator_id) AS n
       FROM games g JOIN players p ON p.id = g.creator_id
       WHERE g.status = 'waiting' AND g.visibility = 'open' AND p.last_seen > ? AND p.id != ?`,
    )
      .bind(since, player.id)
      .first<{ n: number }>();
    looking = row?.n ?? 0;
  }
  return { online: online?.n ?? 0, looking };
}

async function createGame(request: Request, env: Env, player: Player, now: number): Promise<Response> {
  const body = await readBody(request);
  const colorChoice = body.color ?? "random";
  if (colorChoice !== "white" && colorChoice !== "black" && colorChoice !== "random") {
    throw new HttpError(400, "bad_request", "color is white, black or random");
  }
  let visibility = body.visibility ?? "private";
  if (visibility !== "open" && visibility !== "private") {
    throw new HttpError(400, "bad_request", "visibility is open or private");
  }
  if (codesOnly(env)) visibility = "private";
  await checkGameLimit(env, player);

  const color: Color =
    colorChoice === "random" ? (crypto.getRandomValues(new Uint8Array(1))[0] % 2 === 0 ? "white" : "black") : colorChoice;
  const id = randomString(ID_LETTERS, 12);
  for (let attempt = 0; ; attempt++) {
    const code = randomString(CODE_LETTERS, 4);
    try {
      await env.DB.prepare(
        `INSERT INTO games (id, code, creator_id, white_id, black_id, visibility, status, created_at, updated_at)
         VALUES (?, ?, ?, ?, ?, ?, 'waiting', ?, ?)`,
      )
        .bind(id, code, player.id, color === "white" ? player.id : null, color === "black" ? player.id : null,
          visibility, now, now)
        .run();
      break;
    } catch (e) {
      // the code is in use by another live game: pick another
      if (attempt < 8 && String(e).includes("UNIQUE")) continue;
      throw e;
    }
  }
  const row = await loadGame(env, id);
  return json(view(row, color), 201);
}

async function joinGame(env: Env, player: Player, row: GameRow, now: number): Promise<Response> {
  if (row.status !== "waiting") throw new HttpError(409, "not_joinable", "this game has already started");
  if (row.creator_id === player.id) throw new HttpError(409, "own_game", "you can't join your own game");
  await checkGameLimit(env, player);
  const color: Color = row.white_id === null ? "white" : "black";
  const { meta } = await env.DB.prepare(
    `UPDATE games SET ${color}_id = ?, status = 'active', updated_at = ?
     WHERE id = ? AND status = 'waiting'`,
  )
    .bind(player.id, now, row.id)
    .run();
  if (meta.changes !== 1) throw new HttpError(409, "not_joinable", "someone else just joined this game");
  return json(viewWithMoves(await loadGame(env, row.id), color, 0));
}

async function joinByCode(request: Request, env: Env, player: Player, now: number): Promise<Response> {
  const body = await readBody(request);
  const code = typeof body.code === "string" ? body.code.trim().toUpperCase() : "";
  const row = await env.DB.prepare(`${GAME_SELECT} WHERE g.code = ? AND g.status IN ('waiting', 'active')`)
    .bind(code)
    .first<GameRow>();
  if (!row) throw new HttpError(404, "not_found", "no game with that code");
  return joinGame(env, player, row, now);
}

async function getGame(url: URL, env: Env, player: Player, id: string): Promise<Response> {
  const { row, color } = await loadMyGame(env, id, player);
  return json(viewWithMoves(row, color, Number(url.searchParams.get("since") ?? 0) || 0));
}

async function postMove(request: Request, env: Env, player: Player, id: string, now: number): Promise<Response> {
  const body = await readBody(request);
  const { row, color } = await loadMyGame(env, id, player);
  const ply = body.ply;
  const uci = typeof body.uci === "string" ? body.uci.toLowerCase() : "";
  // a conflict comes with the game's current state so the client can catch up
  const conflict = (code: string, message: string) =>
    new HttpError(409, code, message, { game: viewWithMoves(row, color, 0) });

  if (row.status !== "active") throw conflict("game_not_active", "this game isn't being played");
  if (typeof ply !== "number" || ply !== row.ply) throw conflict("stale_ply", "the game has moved on; reload it");
  if (colorToMove(row.ply) !== color) throw conflict("not_your_turn", "it's your opponent's turn");

  const moves = splitMoves(row.moves);
  // the stored position, unless it's missing or behind the moves (a game from
  // before positions were stored, or moved by the old version mid-deploy)
  const position = row.fen !== null && row.positions !== null && plyOf(row.fen) === row.ply
    ? { fen: row.fen, keys: row.positions.split("|") }
    : positionAfter(moves);
  const check = checkMove(position, uci);
  if (!check.ok) {
    throw new HttpError(400, check.error, check.error === "illegal_move" ? `${uci} isn't legal here` : "moves look like e2e4");
  }
  moves.push(check.uci);
  const { meta } = await env.DB.prepare(
    `UPDATE games SET moves = ?, fen = ?, positions = ?, ply = ply + 1, status = ?, result = ?, reason = ?,
       draw_offer_by = NULL, updated_at = ?
     WHERE id = ? AND ply = ? AND status = 'active'`,
  )
    .bind(moves.join(" "), check.position.fen, check.position.keys.join("|"), check.end ? "finished" : "active", check.end?.result ?? null, check.end?.reason ?? null,
      now, row.id, row.ply)
    .run();
  if (meta.changes !== 1) {
    // e.g. the same move sent twice at once, or the opponent resigned
    const fresh = await loadGame(env, row.id);
    throw new HttpError(409, "stale_ply", "the game changed; reload it", { game: viewWithMoves(fresh, color, 0) });
  }
  return json(viewWithMoves(await loadGame(env, row.id), color, row.ply));
}

async function resign(env: Env, player: Player, id: string, now: number): Promise<Response> {
  const { row, color } = await loadMyGame(env, id, player);
  if (row.status !== "active") throw new HttpError(409, "game_not_active", "this game isn't being played");
  await env.DB.prepare(
    `UPDATE games SET status = 'finished', result = ?, reason = 'resign', draw_offer_by = NULL, updated_at = ?
     WHERE id = ? AND status = 'active'`,
  )
    .bind(otherColor(color), now, row.id)
    .run();
  return json(view(await loadGame(env, row.id), color));
}

async function draw(request: Request, env: Env, player: Player, id: string, now: number): Promise<Response> {
  const body = await readBody(request);
  const { row, color } = await loadMyGame(env, id, player);
  if (row.status !== "active") throw new HttpError(409, "game_not_active", "this game isn't being played");
  const opponentOffered = row.draw_offer_by === otherColor(color);
  let action = body.action;
  // offering when the opponent already has is agreeing
  if (action === "offer" && opponentOffered) action = "accept";

  let sql: string;
  let args: unknown[];
  if (action === "offer") {
    sql = "UPDATE games SET draw_offer_by = ?, updated_at = ? WHERE id = ? AND status = 'active'";
    args = [color, now, row.id];
  } else if (action === "accept") {
    if (!opponentOffered) throw new HttpError(409, "no_draw_offer", "your opponent hasn't offered a draw");
    sql = `UPDATE games SET status = 'finished', result = 'draw', reason = 'agreement', draw_offer_by = NULL,
             updated_at = ? WHERE id = ? AND status = 'active' AND draw_offer_by = ?`;
    args = [now, row.id, otherColor(color)];
  } else if (action === "decline") {
    if (!opponentOffered) throw new HttpError(409, "no_draw_offer", "your opponent hasn't offered a draw");
    sql = "UPDATE games SET draw_offer_by = NULL, updated_at = ? WHERE id = ? AND draw_offer_by = ?";
    args = [now, row.id, otherColor(color)];
  } else {
    throw new HttpError(400, "bad_request", "action is offer, accept or decline");
  }
  await env.DB.prepare(sql).bind(...args).run();
  return json(view(await loadGame(env, row.id), color));
}

async function cancelGame(env: Env, player: Player, id: string): Promise<Response> {
  const row = await loadGame(env, id);
  if (row.creator_id !== player.id) throw new HttpError(404, "not_found", "no such game");
  const { meta } = await env.DB.prepare("DELETE FROM games WHERE id = ? AND status = 'waiting'").bind(id).run();
  if (meta.changes !== 1) throw new HttpError(409, "not_cancellable", "someone has joined; resign instead");
  return json({ ok: true });
}

// ---------- routing

export async function handle(request: Request, env: Env, now = Date.now(), ctx?: ExecutionContext): Promise<Response> {
  const url = new URL(request.url);
  const parts = url.pathname.split("/").filter((p) => p !== "");
  const method = request.method;
  try {
    if (method === "POST" && url.pathname === "/players") return await createPlayer(request, env, now);
    if (method === "POST" && url.pathname === "/reports") return await createReport(request, env, now, ctx);
    if (method === "GET" && url.pathname === "/") return json({ ok: true, service: "chess-playdate" });
    if (method === "GET") {
      const page = await handlePublicLichess(url, env, parts, now);
      if (page) return page;
    }

    const player = await authenticate(request, env, now);
    if (parts[0] === "me" && parts.length === 1 && method === "GET") return json(player);
    if (parts[0] === "lobby" && parts.length === 1 && method === "GET") return await lobby(env, player);
    if (parts[0] === "lichess") return await handleLichess(request, url, env, player, parts, now);
    if (parts[0] === "games") {
      if (parts.length === 1 && method === "GET") return await myGames(env, player, now);
      if (parts.length === 1 && method === "POST") return await createGame(request, env, player, now);
      if (parts.length === 2 && parts[1] === "join" && method === "POST") return await joinByCode(request, env, player, now);
      const id = parts[1];
      if (parts.length === 2 && method === "GET") return await getGame(url, env, player, id);
      if (parts.length === 2 && method === "DELETE") return await cancelGame(env, player, id);
      if (parts.length === 3 && method === "POST") {
        switch (parts[2]) {
          case "join": return await joinGame(env, player, await loadGame(env, id), now);
          case "moves": return await postMove(request, env, player, id, now);
          case "resign": return await resign(env, player, id, now);
          case "draw": return await draw(request, env, player, id, now);
          case "cancel": return await cancelGame(env, player, id);
        }
      }
    }
    throw new HttpError(404, "not_found", "no such endpoint");
  } catch (e) {
    if (e instanceof HttpError) {
      return json({ error: e.code, message: e.message, ...e.extra }, e.status);
    }
    console.error(e);
    return json({ error: "server_error", message: "something went wrong on the server" }, 500);
  }
}

// Daily cleanup: remove games nobody joined, and end games nobody is
// playing (the player whose turn it is loses).
export async function cleanup(env: Env, now = Date.now()): Promise<void> {
  await env.DB.batch([
    env.DB.prepare("DELETE FROM games WHERE status = 'waiting' AND created_at < ?")
      .bind(now - LIMITS.waitingExpiryMs),
    env.DB.prepare(
      `UPDATE games SET status = 'finished', reason = 'timeout', draw_offer_by = NULL, updated_at = ?,
         result = CASE ply % 2 WHEN 0 THEN 'black' ELSE 'white' END
       WHERE status = 'active' AND updated_at < ?`,
    ).bind(now, now - LIMITS.moveTimeoutMs),
    cleanupReports(env, now),
  ]);
}

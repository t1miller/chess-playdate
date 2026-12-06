// Chess rules for the server: checks a move against a game's move list and
// works out whether it ended the game. Moves are UCI ("e2e4", "e1g1" for
// castling, "a7a8q" for promotion), the notation the Playdate game uses.
import { Chess } from "chess.js";

export type Color = "white" | "black";
export type Result = Color | "draw";

export interface GameEnd {
  result: Result;
  reason: "checkmate" | "stalemate" | "repetition" | "insufficient" | "fifty";
}

export type MoveCheck =
  | { ok: true; uci: string; position: Position; end: GameEnd | null }
  | { ok: false; error: "bad_move_format" | "illegal_move" };

const UCI = /^[a-h][1-8][a-h][1-8][qrbn]?$/;

export function colorToMove(ply: number): Color {
  return ply % 2 === 0 ? "white" : "black";
}

export function otherColor(c: Color): Color {
  return c === "white" ? "black" : "white";
}

export function splitMoves(moves: string): string[] {
  return moves === "" ? [] : moves.split(" ");
}

// tries a UCI move; null if it isn't legal in the current position
function play(chess: Chess, uci: string): string | null {
  try {
    const m = chess.move({
      from: uci.slice(0, 2),
      to: uci.slice(2, 4),
      // a pawn reaching the last rank without a letter becomes a queen,
      // as in the Playdate game
      promotion: uci[4] ?? "q",
    });
    return m.from + m.to + (m.promotion ?? "");
  } catch {
    return null;
  }
}

// Where a game stands: the current position and the positions since the
// last capture or pawn move (the only ones a repetition can come from).
export interface Position {
  fen: string;
  keys: string[];
}

// what makes two positions the same for repetition: pieces, side to move,
// castling rights and en passant square (FEN without the move counters)
function positionKey(fen: string): string {
  return fen.split(" ").slice(0, 4).join(" ");
}

// how many moves were played to reach a FEN position (from its move number
// and side to move)
export function plyOf(fen: string): number {
  const [, turn, , , , fullmove] = fen.split(" ");
  return (Number(fullmove) - 1) * 2 + (turn === "b" ? 1 : 0);
}

// the position after `moves`, for games stored before positions were (this
// replays the game, so it's only for the first move after the migration)
export function positionAfter(moves: string[]): Position {
  const chess = new Chess();
  let keys = [positionKey(chess.fen())];
  for (const m of moves) {
    if (play(chess, m) === null) {
      // the stored list is always legal; treat a bad one as a server bug
      throw new Error(`stored move ${m} is not legal`);
    }
    keys = nextKeys(keys, chess.fen());
  }
  return { fen: chess.fen(), keys };
}

function nextKeys(keys: string[], fen: string): string[] {
  // a halfmove clock of 0: a capture or pawn move, so no earlier position
  // can come back
  const halfmoves = fen.split(" ")[4];
  return halfmoves === "0" ? [positionKey(fen)] : [...keys, positionKey(fen)];
}

// Check `uci` as the next move from `position`. Returns the move in canonical
// form (promotion letter added), the new position and how the game ended, if
// it did.
export function checkMove(position: Position, uci: string): MoveCheck {
  if (!UCI.test(uci)) return { ok: false, error: "bad_move_format" };
  const chess = new Chess(position.fen);
  // chess.js accepts a promotion letter on any move; the rules don't
  if (uci.length === 5) {
    const piece = chess.get(uci.slice(0, 2) as Parameters<Chess["get"]>[0]);
    const lastRank = uci[3] === "8" || uci[3] === "1";
    if (!piece || piece.type !== "p" || !lastRank) {
      return { ok: false, error: "illegal_move" };
    }
  }
  const played = play(chess, uci);
  if (played === null) return { ok: false, error: "illegal_move" };
  const fen = chess.fen();
  const keys = nextKeys(position.keys, fen);
  return { ok: true, uci: played, position: { fen, keys }, end: gameEnd(chess, keys) };
}

function gameEnd(chess: Chess, keys: string[]): GameEnd | null {
  if (chess.isCheckmate()) {
    // the side to move is mated
    return { result: chess.turn() === "w" ? "black" : "white", reason: "checkmate" };
  }
  if (chess.isStalemate()) return { result: "draw", reason: "stalemate" };
  if (chess.isInsufficientMaterial()) return { result: "draw", reason: "insufficient" };
  const current = keys[keys.length - 1];
  if (keys.filter((k) => k === current).length >= 3) return { result: "draw", reason: "repetition" };
  if (chess.isDrawByFiftyMoves()) return { result: "draw", reason: "fifty" };
  return null;
}

// Lichess's Board API may write castling as the king taking its own rook
// ("e1h1", Chess960 style). The game, chess.js and this file use the
// king's two-square move ("e1g1"): convert such moves, and replay the list
// to the position after it. Throws if a move isn't legal.
export function standardMoves(moves: string[]): { moves: string[]; position: Position } {
  const chess = new Chess();
  let keys = [positionKey(chess.fen())];
  const out: string[] = [];
  for (const m of moves) {
    let uci = m;
    const from = uci.slice(0, 2) as Parameters<Chess["get"]>[0];
    const to = uci.slice(2, 4) as Parameters<Chess["get"]>[0];
    const piece = chess.get(from);
    const target = chess.get(to);
    if (piece && piece.type === "k" && target && target.type === "r" && target.color === piece.color) {
      uci = from + (to[0] === "h" ? "g" : "c") + to[1];
    }
    const played = play(chess, uci);
    if (played === null) throw new Error(`move ${m} is not legal`);
    out.push(played);
    keys = nextKeys(keys, chess.fen());
  }
  return { moves: out, position: { fen: chess.fen(), keys } };
}

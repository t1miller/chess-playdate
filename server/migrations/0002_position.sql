-- The position after the last move, so checking a move doesn't mean replaying
-- the whole game (Workers' free plan allows 10 ms of CPU per request).
-- fen: the current position; positions: the positions since the last capture
-- or pawn move, for threefold repetition, as "|"-separated FEN prefixes.
-- NULL in both for games from before this migration: worked out from moves.
ALTER TABLE games ADD COLUMN fen TEXT;
ALTER TABLE games ADD COLUMN positions TEXT;

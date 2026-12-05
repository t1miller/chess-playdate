-- Players are anonymous: a random token (only its hash is stored) and a name.
CREATE TABLE players (
    id         TEXT PRIMARY KEY,
    token_hash TEXT NOT NULL UNIQUE,
    name       TEXT NOT NULL,
    created_at INTEGER NOT NULL
);

-- One row per game. moves is the move list in UCI ("e2e4 e7e5 ..."), ply
-- the number of moves played (even: white to move).
CREATE TABLE games (
    id            TEXT PRIMARY KEY,
    code          TEXT NOT NULL,
    creator_id    TEXT NOT NULL REFERENCES players(id),
    white_id      TEXT REFERENCES players(id),
    black_id      TEXT REFERENCES players(id),
    visibility    TEXT NOT NULL CHECK (visibility IN ('open', 'private')),
    status        TEXT NOT NULL CHECK (status IN ('waiting', 'active', 'finished')),
    result        TEXT CHECK (result IN ('white', 'black', 'draw')),
    reason        TEXT,
    moves         TEXT NOT NULL DEFAULT '',
    ply           INTEGER NOT NULL DEFAULT 0,
    draw_offer_by TEXT CHECK (draw_offer_by IN ('white', 'black')),
    created_at    INTEGER NOT NULL,
    updated_at    INTEGER NOT NULL
);

-- codes only need to be unique among games that can still be joined or played
CREATE UNIQUE INDEX games_live_code ON games(code) WHERE status IN ('waiting', 'active');
CREATE INDEX games_white ON games(white_id, status);
CREATE INDEX games_black ON games(black_id, status);
CREATE INDEX games_lobby ON games(status, visibility, created_at);

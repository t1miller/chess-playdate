-- Lichess accounts linked to players (see src/lichess.ts).

-- one linked Lichess account per player; the access token is encrypted
-- with the LICHESS_TOKEN_KEY secret
CREATE TABLE lichess_links (
  player_id TEXT PRIMARY KEY REFERENCES players(id),
  lichess_id TEXT NOT NULL,        -- lower-case user id, as in game data
  username TEXT NOT NULL,          -- as the user writes it
  token_enc TEXT NOT NULL,         -- base64(iv || AES-GCM ciphertext)
  expires_at INTEGER NOT NULL,     -- when Lichess says the token expires (ms)
  created_at INTEGER NOT NULL
);

-- a linking in progress: the code the Playdate shows, and the OAuth PKCE
-- verifier and state for the round trip through lichess.org
CREATE TABLE lichess_link_codes (
  code TEXT PRIMARY KEY,
  player_id TEXT NOT NULL REFERENCES players(id),
  verifier TEXT NOT NULL,
  state TEXT NOT NULL UNIQUE,
  expires_at INTEGER NOT NULL
);
CREATE INDEX lichess_link_codes_player ON lichess_link_codes(player_id);

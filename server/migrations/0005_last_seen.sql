-- When each player's Playdate last talked to the server (updated at most
-- once a minute), for the lobby's "online" count. 0: not since this was added.
ALTER TABLE players ADD COLUMN last_seen INTEGER NOT NULL DEFAULT 0;

CREATE INDEX players_last_seen ON players(last_seen);

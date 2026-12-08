-- Bug reports sent from the game (new game > Report a problem; src/reports.ts).
-- meta and files are JSON. No IP address or player is stored. Reports are
-- removed after 90 days by the daily cleanup.
CREATE TABLE reports (
    id          TEXT PRIMARY KEY,
    code        TEXT NOT NULL,
    created_at  INTEGER NOT NULL,
    version     TEXT,
    description TEXT NOT NULL DEFAULT '',
    meta        TEXT NOT NULL,
    files       TEXT NOT NULL,
    size        INTEGER NOT NULL
);

CREATE INDEX reports_created ON reports(created_at);
CREATE INDEX reports_code ON reports(code);

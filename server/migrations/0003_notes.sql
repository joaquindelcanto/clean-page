-- Keeping track of what was done about each report (Dec 22, 2026): notes (by the owner or by Claude), and whether
-- the owner has replied to the person who sent it.
ALTER TABLE reports ADD COLUMN replied TEXT;        -- when the owner marked it replied (ISO date), or NULL
CREATE TABLE notes (
    id        INTEGER PRIMARY KEY AUTOINCREMENT,
    report_id TEXT NOT NULL,
    created   TEXT NOT NULL,
    author    TEXT NOT NULL,                        -- owner or claude: which key added it
    text      TEXT NOT NULL
);
CREATE INDEX notes_report ON notes (report_id, created);

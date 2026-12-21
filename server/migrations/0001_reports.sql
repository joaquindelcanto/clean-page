-- Clean Page feedback: reports people send from the app or the website (Dec 21, 2026).
-- Nothing here identifies a person unless they typed it (an email address for a reply) or attached it (a picture).

CREATE TABLE reports (
    id          TEXT PRIMARY KEY,          -- made by the app, so a report re-sent after a lost connection is stored once
    created     TEXT NOT NULL,             -- when it arrived (UTC, ISO 8601)
    kind        TEXT NOT NULL,             -- bug, idea, question, other
    message     TEXT NOT NULL,
    contact     TEXT,                      -- an email address, only if they want a reply
    platform    TEXT,                      -- iPhone, iPad, Mac, Windows, Ubuntu, Android, web
    version     TEXT,                      -- app version and build
    os          TEXT,                      -- system version
    device      TEXT,                      -- device model, e.g. "iPhone 15"
    details     TEXT,                      -- a few settings they could read before sending
    log         TEXT,                      -- the recent-problems list, only if they chose to include it
    has_picture INTEGER NOT NULL DEFAULT 0,
    status      TEXT NOT NULL DEFAULT 'new' -- new, seen, done
);
CREATE INDEX reports_created ON reports(created);

-- A picture of a page, only when the person chose to attach one (a small JPEG, at most 1.5 MB).
CREATE TABLE pictures (
    report_id TEXT PRIMARY KEY,
    data      BLOB NOT NULL
);

-- Counts reports per sender per hour to stop floods. Holds a one-way scrambled form of the internet address,
-- with a salt that changes every day, never the address itself; rows older than a day are deleted daily.
CREATE TABLE limits (
    key TEXT NOT NULL,
    at  INTEGER NOT NULL
);
CREATE INDEX limits_key ON limits(key, at);

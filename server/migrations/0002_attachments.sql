-- Up to three pictures per report (Dec 21, 2026): the page's photo as shown in the app ("original"), the cleaned
-- picture the person saw ("cleaned") and the transparent version ("transparent"). Each at most 1,900,000 bytes.
CREATE TABLE attachments (
    report_id TEXT NOT NULL,
    kind      TEXT NOT NULL,              -- original, cleaned, transparent
    type      TEXT NOT NULL,              -- image/jpeg or image/png
    data      BLOB NOT NULL,
    PRIMARY KEY (report_id, kind)
);
INSERT INTO attachments (report_id, kind, type, data) SELECT report_id, 'original', 'image/jpeg', data FROM pictures;
DELETE FROM pictures;

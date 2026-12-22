-- Pictures that go with a note (Dec 22, 2026), such as a before-and-after of a fix. Up to four per note, each at
-- most 1,900,000 bytes (JPEG or PNG).
CREATE TABLE note_images (
    id        INTEGER PRIMARY KEY AUTOINCREMENT,
    note_id   INTEGER NOT NULL,
    report_id TEXT NOT NULL,
    type      TEXT NOT NULL,                  -- image/jpeg or image/png
    data      BLOB NOT NULL
);
CREATE INDEX note_images_note ON note_images (note_id);

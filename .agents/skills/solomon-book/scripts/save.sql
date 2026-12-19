-- Records the summary of a day: summary.md and day.json {"book", "day", "gist"}.
BEGIN IMMEDIATE;
CREATE TEMP TABLE new (
  id INTEGER NOT NULL, book INTEGER, day INTEGER,
  gist TEXT NOT NULL CHECK (gist <> ''), body TEXT NOT NULL CHECK (body LIKE '## %')
);
INSERT INTO new
SELECT (SELECT id FROM book_days WHERE book_id = j ->> 'book' AND day = j ->> 'day'),
  j ->> 'book', j ->> 'day', j ->> 'gist', CAST(readfile('summary.md') AS TEXT)
FROM (SELECT CAST(readfile('day.json') AS TEXT) AS j);
UPDATE book_days SET gist = new.gist, body = new.body,
  sent_at = COALESCE(sent_at, strftime('%Y-%m-%dT%H:%M:%S', 'now', 'localtime'))
FROM new WHERE book_days.id = new.id;
UPDATE book_books SET status = 'DONE' WHERE id = (SELECT book FROM new)
  AND NOT EXISTS (SELECT 1 FROM book_days WHERE book_id = book_books.id AND sent_at IS NULL);
COMMIT;
SELECT 'saved, days left: ' || COUNT(*) FROM book_days
WHERE book_id = (SELECT book FROM new) AND sent_at IS NULL;

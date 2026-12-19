-- Adds the book of book.json: {"title", "author", "slug", "file", "sha256",
--   "days": [{"title", "words", "sections": ["text/ch001.xhtml"]}]}.
-- "file" is the path of the copy, relative to media/.
BEGIN IMMEDIATE;
CREATE TEMP TABLE new AS SELECT CAST(readfile('book.json') AS TEXT) AS j;
INSERT INTO book_books (title, author, file, slug)
SELECT j ->> 'title', j ->> 'author', j ->> 'file', j ->> 'slug' FROM new;
INSERT INTO book_days (book_id, day, title, sections, words)
SELECT b.id, d.key + 1, d.value ->> 'title', d.value -> 'sections', d.value ->> 'words'
FROM new, json_each(j, '$.days') d JOIN book_books b ON b.file = j ->> 'file';
INSERT INTO media (kind, path, sha256, mime, ref)
SELECT 'epub', b.file, j ->> 'sha256', 'application/epub+zip', 'book:' || b.id
FROM new JOIN book_books b ON b.file = j ->> 'file';
COMMIT;
SELECT b.id, b.title, COUNT(*) || ' days' FROM book_books b JOIN book_days d ON d.book_id = b.id
WHERE b.id = (SELECT MAX(id) FROM book_books) GROUP BY b.id;

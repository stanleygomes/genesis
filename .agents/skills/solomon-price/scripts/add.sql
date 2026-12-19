-- Watches the product of item.json and prints its id:
-- {"url", "store", "title", "target", "note", "unit"}; the last three are optional.
-- A search has "url": "search:fralda huggies g" and "store": "busca".
BEGIN IMMEDIATE;
CREATE TEMP TABLE new (
  j TEXT, already_watched INTEGER NOT NULL CONSTRAINT already_watched CHECK (NOT already_watched)
);
INSERT INTO new
SELECT j, EXISTS (SELECT 1 FROM price_items WHERE url = j ->> 'url' AND status = 'ACTIVE')
FROM (SELECT CAST(readfile('item.json') AS TEXT) AS j);
INSERT INTO price_items (url, store, title, target_cents, note, unit_label, kind)
SELECT j ->> 'url', j ->> 'store', j ->> 'title', CAST(round((j ->> 'target') * 100) AS INTEGER),
  j ->> 'note', j ->> 'unit', iif(j ->> 'url' LIKE 'search:%', 'search', 'url')
FROM new RETURNING id, title;
COMMIT;

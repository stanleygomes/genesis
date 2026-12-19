-- Records receipt.json, whose format is in SKILL.md. Prints what does not add up and saves
-- nothing, unless "accept" (numbers) or "again" (same date and total) is true.
BEGIN IMMEDIATE;
CREATE TEMP TABLE r AS SELECT CAST(readfile('receipt.json') AS TEXT) AS j;
CREATE TEMP TABLE items AS
SELECT key + 1 AS n, value ->> 'name' AS name, value ->> 'search' AS search,
  (value ->> 'quantity') + 0.0 AS quantity, value ->> 'ean' AS ean,
  CAST(round((value ->> 'unit_price') * 100) AS INTEGER) AS unit,
  CAST(round((value ->> 'total') * 100) AS INTEGER) AS total
FROM r, json_each(j, '$.items');
CREATE TEMP TABLE problems AS
SELECT 'accept' AS flag, format('item %d (%s): quantity x price = %.2f, line says %.2f',
  n, name, round(quantity * unit) / 100, total / 100.0) AS what
FROM items WHERE abs(round(quantity * unit) - total) > 2
UNION ALL SELECT 'accept', format('items minus discount = %.2f, receipt says %.2f', got, said)
FROM (SELECT round((SELECT SUM(total) FROM items) / 100.0 - COALESCE(j ->> 'discount', 0), 2) AS got,
  round(j ->> 'total', 2) AS said FROM r) WHERE got <> said
UNION ALL SELECT 'accept', 'date in the future or more than 1 year old' FROM r
WHERE NOT COALESCE(date(j ->> 'date') = j ->> 'date' AND j ->> 'date'
  BETWEEN date('now', 'localtime', '-366 days') AND date('now', 'localtime'), 0)
UNION ALL SELECT 'again', format('already there as #%d (%s)', id, store)
FROM r JOIN grocery_receipts ON date = j ->> 'date'
  AND total_cents = CAST(round((j ->> 'total') * 100) AS INTEGER);
DELETE FROM problems WHERE (SELECT j -> ('$.' || flag) FROM r) = 'true';
SELECT '- ' || what FROM problems;
CREATE TEMP TABLE gate (problems INTEGER CONSTRAINT not_saved_see_the_list CHECK (problems = 0));
INSERT INTO gate SELECT COUNT(*) FROM problems;

INSERT INTO grocery_receipts (store, date, total_cents, raw_json, image_path)
SELECT j ->> 'store', j ->> 'date', CAST(round((j ->> 'total') * 100) AS INTEGER), j,
  'storage/media/' || (j ->> 'photo') FROM r;
CREATE TEMP TABLE saved AS SELECT last_insert_rowid() AS id;
INSERT INTO grocery_receipt_items (receipt_id, product_name, normalized_name, quantity,
  unit_price_cents, total_cents, ean_code)
SELECT saved.id, name, search, quantity, unit, total, ean FROM items, saved ORDER BY n;
INSERT INTO media (kind, path, ref)
SELECT 'receipt', j ->> 'photo', 'receipt:' || id FROM r, saved WHERE j ->> 'photo' IS NOT NULL;
COMMIT;
SELECT format('saved: #%d, %d items', id, (SELECT COUNT(*) FROM items)) FROM saved;

-- Records the prices of prices.json and prints only the news.
-- [{"id": 1, "price": 51.90, "pix": null, "offers": [...]},   pix and offers are optional
--  {"id": 2, "available": 0}, {"id": 3, "error": "HTTP 503"}]
BEGIN IMMEDIATE;
CREATE TEMP TABLE new (
  id INTEGER NOT NULL, cents INTEGER, pix INTEGER, available INTEGER, offers TEXT, error TEXT,
  CONSTRAINT price_missing CHECK (error IS NOT NULL OR NOT available OR cents > 0)
);
INSERT INTO new
SELECT (SELECT id FROM price_items WHERE id = value ->> 'id'),
  CAST(round((value ->> 'price') * 100) AS INTEGER),
  CAST(round((value ->> 'pix') * 100) AS INTEGER),
  COALESCE(value ->> 'available', 1), value -> 'offers', value ->> 'error'
FROM json_each(CAST(readfile('prices.json') AS TEXT));

-- Without a target, a drop is 1% below the last alert (or the first price). With one, it tells
-- when the price reaches it, and again only 3% below that.
CREATE TEMP TABLE news AS
SELECT i.id, i.title, i.url, n.cents, i.start_cents, i.low_cents, i.target_cents, CASE
  WHEN n.error IS NOT NULL THEN iif(i.fails >= 2 AND NOT i.fail_alerted, 'não consigo ler o preço', NULL)
  WHEN NOT n.available THEN iif(i.available, 'esgotou', NULL)
  WHEN i.target_cents IS NULL
    AND n.cents <= COALESCE(i.alerted_cents, i.start_cents) * 0.99 THEN 'baixou'
  WHEN n.cents <= i.target_cents
    AND (i.alerted_cents IS NULL OR n.cents <= i.alerted_cents * 0.97) THEN 'chegou ao alvo'
  WHEN i.available = 0 THEN 'voltou ao estoque'
END AS what
FROM new n JOIN price_items i USING (id);

INSERT INTO price_history (item_id, at, cents, card, pix, available)
SELECT id, strftime('%Y-%m-%dT%H:%M:%S', 'now', 'localtime'), cents, cents, pix, available
FROM new WHERE error IS NULL;
UPDATE price_items AS i SET
  fails = iif(n.error IS NULL, 0, i.fails + 1),
  fail_alerted = n.error IS NOT NULL AND (i.fail_alerted OR i.fails >= 2),
  last_error = n.error,
  available = iif(n.error IS NULL, n.available, i.available),
  start_cents = COALESCE(i.start_cents, n.cents),
  last_cents = COALESCE(n.cents, i.last_cents),
  last_pix = iif(n.cents IS NULL, i.last_pix, n.pix),
  low_cents = COALESCE(min(i.low_cents, n.cents), i.low_cents, n.cents),
  alerted_cents = CASE
    WHEN w.what IN ('baixou', 'chegou ao alvo') THEN n.cents
    WHEN n.cents > i.target_cents THEN NULL
    ELSE i.alerted_cents END,
  best_offers_json = COALESCE(n.offers, i.best_offers_json),
  checked_at = strftime('%Y-%m-%dT%H:%M:%S', 'now', 'localtime')
FROM new n JOIN news w USING (id) WHERE i.id = n.id;
COMMIT;
.mode line
SELECT id, title, what, cents / 100.0 AS price, start_cents / 100.0 AS first_price,
  low_cents / 100.0 AS lowest_before, target_cents / 100.0 AS target, url
FROM news WHERE what IS NOT NULL;

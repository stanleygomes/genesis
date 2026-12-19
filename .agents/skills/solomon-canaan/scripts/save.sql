-- Records the properties of homes.json and prints the new ones and the price drops:
-- [{"portal", "url", "purpose": "sale|rent", "title", "price", "condominium_fee", "iptu_fee",
--   "bedrooms", "suites", "bathrooms", "garages", "useful_area_m2", "neighborhood",
--   "description", "images": []}]
BEGIN IMMEDIATE;
CREATE TEMP TABLE new (
  j TEXT, portal TEXT NOT NULL, url TEXT NOT NULL CHECK (url LIKE 'http%'),
  purpose TEXT NOT NULL CHECK (purpose IN ('sale', 'rent')), price REAL, old REAL, known INTEGER
);
INSERT INTO new
SELECT value, value ->> 'portal', value ->> 'url', value ->> 'purpose', value ->> 'price',
  p.price, p.id IS NOT NULL
FROM json_each(CAST(readfile('homes.json') AS TEXT))
LEFT JOIN canaan_properties p ON p.portal = value ->> 'portal' AND p.url = value ->> 'url'
GROUP BY value ->> 'portal', value ->> 'url';
INSERT INTO canaan_properties (portal, url, purpose, title, price, condominium_fee, iptu_fee,
  property_type, bedrooms, suites, bathrooms, garages, useful_area_m2, address, description,
  images, collected_at)
SELECT portal, url, purpose, COALESCE(j ->> 'title', ''), price, j ->> 'condominium_fee',
  j ->> 'iptu_fee', 'Apartment', j ->> 'bedrooms', j ->> 'suites', j ->> 'bathrooms',
  j ->> 'garages', j ->> 'useful_area_m2', json_object('neighborhood', j ->> 'neighborhood'),
  COALESCE(j ->> 'description', ''), COALESCE(j -> 'images', '[]'),
  strftime('%Y-%m-%dT%H:%M:%S', 'now', 'localtime')
FROM new WHERE true
ON CONFLICT (portal, url) DO UPDATE SET price = COALESCE(excluded.price, price),
  condominium_fee = COALESCE(excluded.condominium_fee, condominium_fee),
  iptu_fee = COALESCE(excluded.iptu_fee, iptu_fee),
  last_seen_at = strftime('%Y-%m-%dT%H:%M:%SZ', 'now');
CREATE TEMP TABLE news AS
SELECT p.*, n.old, iif(n.known, 'baixou', 'novo') AS what FROM new n
JOIN canaan_properties p USING (portal, url) LEFT JOIN canaan_alerts a ON a.property_id = p.id
WHERE (NOT n.known OR n.price < n.old) AND NOT COALESCE(a.skipped, 0);
INSERT INTO canaan_alerts (property_id, notified_price) SELECT id, price FROM news WHERE true
ON CONFLICT (property_id) DO UPDATE SET notified_price = excluded.notified_price,
  notified_at = strftime('%Y-%m-%dT%H:%M:%SZ', 'now');
COMMIT;
.mode line
SELECT id, what, title, price, old AS price_before, condominium_fee, bedrooms, garages,
  useful_area_m2, address ->> 'neighborhood' AS neighborhood, url
FROM news ORDER BY purpose, price;

-- What the other scripts share, all in TEMP tables: the month asked, names without accents, the bills of the
-- month matched with their payments. :month (YYYY-MM) and :today are parameters of sqlite3.
CREATE TEMP TABLE p AS
SELECT COALESCE(:month, strftime('%Y-%m', today)) AS month, today
FROM (SELECT COALESCE(:today, date('now', 'localtime')) AS today);
CREATE TEMP TABLE month_ok (ok INTEGER CONSTRAINT month_is_YYYY_MM CHECK (ok));
INSERT INTO month_ok SELECT COALESCE(strftime('%Y-%m', month || '-01') = month, 0) FROM p;

-- fold(raw): lowercase, without accents, only letters, digits and single spaces
CREATE TEMP TABLE raws AS
SELECT merchant AS raw FROM finance_transactions UNION SELECT title FROM finance_transactions
UNION SELECT name FROM finance_payslip_items UNION SELECT COALESCE(normalized_name, '') FROM grocery_receipt_items
UNION SELECT product_name FROM grocery_receipt_items
UNION SELECT value FROM finance_fixed_bills, json_each('[' || replace(json_quote(match), ';', '","') || ']')
UNION SELECT value FROM finance_incomes, json_each('[' || replace(json_quote(match), ';', '","') || ']') WHERE match > '';
CREATE TEMP TABLE fold (raw TEXT PRIMARY KEY, text TEXT);
INSERT INTO fold
SELECT raw, trim(replace(replace(replace(group_concat(CASE WHEN c GLOB '[a-z0-9]' THEN c ELSE ' ' END, '' ORDER BY i),
  ' ', ' ~'), '~ ', ''), '~', ''))
FROM (SELECT raw, value AS i, lower(COALESCE(substr('aaaaaaaaaaaeeeeeeeeiiiiiiiioooooooooouuuuuuuuccnnao',
    NULLIF(instr('áàâãäÁÀÂÃÄåéèêëÉÈÊËíìîïÍÌÎÏóòôõöÓÒÔÕÖúùûüÚÙÛÜçÇñÑªº', substr(raw, value, 1)), 0), 1), substr(raw, value, 1))) AS c
  FROM raws, generate_series(1, length(raw)))
GROUP BY raw;

-- Every row that came out of the account or the card, with what is needed to match it
CREATE TEMP TABLE outs AS
SELECT t.id, t.date, substr(t.date, 1, 7) AS month, t.merchant, f.text, t.amount_cents AS amount,
  t.source = 'nubank' OR COALESCE(a.type, '') = 'CREDIT' AS on_card
FROM finance_transactions t JOIN fold f ON f.raw = t.merchant LEFT JOIN finance_accounts a ON a.id = t.account_id
WHERE t.kind IN ('purchase', 'installment', 'fee') AND t.amount_cents > 0;

-- hits: payments of each bill. fits = inside the fixed value or the range of the bill
CREATE TEMP TABLE needles AS
SELECT b.id AS bill_id, f.text FROM finance_fixed_bills b, json_each('[' || replace(json_quote(match), ';', '","') || ']') n
JOIN fold f ON f.raw = n.value WHERE f.text > '';
CREATE TEMP TABLE hits AS
SELECT b.id AS bill_id, b.amount_cents AS fixed, b.min_cents AS low, b.max_cents AS high, o.*, 0 AS fits
FROM finance_fixed_bills b JOIN outs o
  ON EXISTS (SELECT 1 FROM needles n WHERE n.bill_id = b.id AND instr(o.text, n.text));
UPDATE hits SET fits = CASE WHEN low IS NULL AND high IS NULL AND fixed IS NOT NULL THEN amount = fixed
  ELSE amount >= COALESCE(low, amount) AND amount <= COALESCE(high, amount) END;

-- lines: what is due in the month, the bill itself (installment_id NULL) and its installments
CREATE TEMP TABLE lines AS
WITH due AS (
  SELECT *, date(month || '-01', format('+%d days', min(COALESCE(due_day, 31),
    CAST(strftime('%d', month || '-01', '+1 month', '-1 day') AS INTEGER)) - 1)) AS due
  FROM finance_fixed_bills, p WHERE active AND origin = 'conta' AND recurrence = 'mensal')
SELECT id AS bill_id, NULL AS installment_id, name, '' AS parcel, category, due,
  COALESCE(NULLIF(amount_cents, 0), (SELECT amount FROM hits h WHERE h.bill_id = due.id AND fits AND h.month < due.month
    ORDER BY date DESC, id LIMIT 1)) AS expected,
  amount_cents IS NOT NULL AS exact, NULL AS tx_id, NULL AS paid_on, 0 AS paid, 0 AS on_card, 0 AS shared, '' AS status
FROM due
UNION ALL
SELECT bill_id, id, name || ' · ' || label, n || '/' || total, category, due, amount_cents, 1, NULL, NULL, 0, 0, 0, ''
FROM (SELECT i.*, d.id AS bill_id, d.name, d.category, d.due, 1 + (substr(month, 1, 4) - substr(start_month, 1, 4)) * 12
    + substr(month, 6) - substr(start_month, 6) AS n
  FROM finance_fixed_bill_installments i JOIN due d ON d.id = i.fixed_bill_id)
WHERE n BETWEEN 1 AND total;

-- 1. an installment is the payment with its exact value
UPDATE lines SET tx_id = h.id, paid = h.amount FROM
  (SELECT installment_id AS i, bill_id, expected, row_number() OVER (PARTITION BY bill_id, expected ORDER BY installment_id) AS n
   FROM lines WHERE installment_id) l
  JOIN (SELECT *, row_number() OVER (PARTITION BY bill_id, amount ORDER BY date, id) AS n FROM hits, p
   WHERE hits.month = p.month) h ON h.bill_id = l.bill_id AND h.amount = l.expected AND h.n = l.n
WHERE lines.installment_id = l.i;
-- 2. the bill is the first payment left that fits
CREATE TEMP VIEW pool AS SELECT h.* FROM hits h, p WHERE h.month = p.month
  AND NOT EXISTS (SELECT 1 FROM lines l WHERE l.bill_id = h.bill_id AND l.tx_id = h.id);
UPDATE lines SET tx_id = h.id, paid = h.amount FROM
  (SELECT *, row_number() OVER (PARTITION BY bill_id ORDER BY date, id) AS n FROM pool WHERE fits) h
WHERE h.n = 1 AND h.bill_id = lines.bill_id AND lines.installment_id IS NULL;
-- 3. nothing fits: one payment may be the bill plus an installment
CREATE TEMP TABLE joint AS
SELECT * FROM (SELECT l.bill_id, l.installment_id, l.expected AS part, h.id, h.amount,
    row_number() OVER (PARTITION BY l.bill_id ORDER BY l.installment_id, h.date, h.id) AS n
  FROM lines l JOIN lines m ON m.bill_id = l.bill_id AND m.installment_id IS NULL AND m.tx_id IS NULL
  JOIN pool h ON h.bill_id = l.bill_id
  WHERE l.installment_id AND l.tx_id IS NULL
    AND CASE WHEN low IS NULL AND high IS NULL AND fixed IS NOT NULL THEN h.amount - l.expected = fixed
      ELSE h.amount - l.expected >= COALESCE(low, -1e18) AND h.amount - l.expected <= COALESCE(high, 1e18) END)
WHERE n = 1;
UPDATE lines SET tx_id = j.id, shared = 1, paid = iif(lines.installment_id IS NULL, j.amount - j.part, j.part)
FROM joint j WHERE j.bill_id = lines.bill_id AND COALESCE(lines.installment_id, j.installment_id) = j.installment_id;
UPDATE lines SET paid_on = o.date, on_card = o.on_card FROM outs o WHERE o.id = lines.tx_id;
UPDATE lines SET status = CASE WHEN tx_id THEN 'pago' WHEN today > due THEN 'atrasado' ELSE 'pendente' END FROM p;
-- 4. the rest paid to them in the month is extra
CREATE TEMP TABLE extras AS SELECT pool.* FROM pool
WHERE bill_id IN (SELECT bill_id FROM lines) ORDER BY bill_id, date, id;

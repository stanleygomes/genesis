-- Records statement.json (made by `finance.sh statement`). Importing the same file again changes nothing.
BEGIN IMMEDIATE;
CREATE TEMP TABLE j AS SELECT CAST(readfile('statement.json') AS TEXT) AS j;
CREATE TEMP TABLE r AS SELECT key AS i, value ->> 'key' AS key, value ->> 'date' AS date, value ->> 'title' AS title, value ->> 'merchant' AS merchant,
  value ->> 'amount' AS amount, value ->> 'kind' AS kind, value ->> 'n' AS n, value ->> 'of' AS of FROM j, json_each(j, '$.rows');
CREATE TEMP TABLE rows_ok (ok INTEGER CONSTRAINT every_line_has_a_key CHECK (ok));
INSERT INTO rows_ok SELECT COUNT(*) > 0 AND COUNT(*) = SUM(length(key) = 64) AND COUNT(*) = COUNT(DISTINCT key) FROM r;
CREATE TEMP TABLE s AS SELECT j ->> 'sha256' AS sha, j ->> 'filename' AS filename, MIN(date) AS a, MAX(date) AS b, (SELECT COUNT(*) FROM r) AS n
FROM r, j WHERE kind <> 'payment';
-- The export is one statement: its last purchase gives the month
INSERT OR IGNORE INTO finance_statements (source, file_sha256, filename, bill, period_start, period_end, rows)
SELECT 'nubank', sha, filename, substr(b, 1, 7), a, b, n FROM s;
CREATE TEMP TABLE st AS SELECT id, bill FROM finance_statements JOIN s ON file_sha256 = sha;
CREATE TEMP TABLE fresh AS SELECT * FROM r WHERE key NOT IN (SELECT key FROM finance_transactions);
INSERT INTO finance_transactions (key, source, statement_id, bill, date, title, merchant, amount_cents, kind, installment_n, installment_total)
SELECT key, 'nubank', st.id, st.bill, date, title, merchant, amount, kind, n, of FROM r, st WHERE true ORDER BY i
ON CONFLICT (key) DO UPDATE SET bill = excluded.bill, statement_id = excluded.statement_id;

-- Pluggy brought the same purchase before: the CSV, which has the right statement, takes its place
CREATE TEMP TABLE replaced (csv INTEGER, pluggy INTEGER);
CREATE TEMP TRIGGER swap AFTER INSERT ON replaced BEGIN
  UPDATE finance_pluggy_links SET tx_id = NEW.csv WHERE tx_id = NEW.pluggy;
  UPDATE OR IGNORE finance_fixed_bill_payments SET tx_id = NEW.csv WHERE tx_id = NEW.pluggy;
  DELETE FROM finance_transactions WHERE id = NEW.pluggy;
END;
CREATE TEMP TABLE queue (i INTEGER);
CREATE TEMP TRIGGER pair AFTER INSERT ON queue BEGIN
  INSERT INTO replaced SELECT csv, id FROM (SELECT c.id AS csv, t.id, t.date, abs(julianday(t.date) - julianday(c.date)) AS days,
      c.installment_n AND t.installment_n = c.installment_n AND t.installment_total = c.installment_total AS same_parcel,
      lower(t.merchant) <> lower(c.merchant) AS other, lower(substr(t.merchant, 1, 5)) <> lower(substr(c.merchant, 1, 5)) AS very_other
    FROM finance_transactions c JOIN finance_transactions t ON t.source = 'pluggy' AND t.amount_cents = c.amount_cents
    JOIN finance_accounts a ON a.id = t.account_id AND a.is_nubank_card WHERE c.key = (SELECT key FROM fresh WHERE i = NEW.i))
  WHERE days <= 3 OR same_parcel AND days <= 45 ORDER BY days, other, very_other, date, id LIMIT 1;
END;
INSERT INTO queue SELECT i FROM fresh ORDER BY i;
INSERT INTO media (kind, path, sha256, mime, bytes, ref) SELECT 'statement', j ->> 'media', sha, 'text/csv', j ->> 'bytes', 'statement:' || st.id FROM j, s, st
WHERE NOT EXISTS (SELECT 1 FROM media m WHERE m.kind = 'statement' AND m.sha256 = sha) ON CONFLICT (path) DO NOTHING;
COMMIT;
SELECT format('statement %s: %d lines, %d new, %d took the place of a Pluggy row', bill, n, (SELECT COUNT(*) FROM fresh),
  (SELECT COUNT(*) FROM replaced)) FROM st, s;

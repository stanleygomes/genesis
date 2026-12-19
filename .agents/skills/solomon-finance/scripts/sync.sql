-- Records pluggy.json (made by `finance.sh pluggy`). The card of Nubank also comes in the CSV statements: the same
-- purchase (same value, up to 3 days away; an installment, up to 45) is only linked, never counted twice.
BEGIN IMMEDIATE;
CREATE TEMP TABLE j AS SELECT CAST(readfile('pluggy.json') AS TEXT) AS j;
CREATE TEMP TABLE file_ok (ok INTEGER CONSTRAINT pluggy_json_is_complete CHECK (ok));
INSERT INTO file_ok SELECT COALESCE(json_array_length(j, '$.accounts') > 0 AND j ->> 'since' IS NOT NULL, 0) FROM j;
CREATE TEMP TABLE done (what TEXT);

INSERT INTO finance_accounts (id, item_id, name, type, subtype, number, is_nubank_card, balance_cents, credit_limit_cents, available_cents)
SELECT v ->> 'id', v ->> 'item_id', v ->> 'name', v ->> 'type', v ->> 'subtype', v ->> 'number', v ->> 'nubank_card',
  v ->> 'balance', v ->> 'credit_limit', v ->> 'available' FROM (SELECT value AS v FROM j, json_each(j, '$.accounts')) WHERE true
ON CONFLICT (id) DO UPDATE SET name = excluded.name, balance_cents = excluded.balance_cents, credit_limit_cents = excluded.credit_limit_cents,
  available_cents = excluded.available_cents, is_nubank_card = excluded.is_nubank_card, updated_at = datetime('now', 'localtime');

-- What was pending comes again as it is now, sometimes with another id
CREATE TEMP TABLE pending AS SELECT id FROM finance_transactions, j
WHERE source = 'pluggy' AND pending = 1 AND date >= j ->> 'since' AND account_id IN (SELECT value ->> 'id' FROM json_each(j, '$.accounts'));
DELETE FROM finance_pluggy_links WHERE tx_id IN (SELECT id FROM pending);
DELETE FROM finance_transactions WHERE id IN (SELECT id FROM pending);

CREATE TEMP TABLE incoming (pluggy_id TEXT, account_id TEXT, date TEXT NOT NULL, title TEXT NOT NULL, merchant TEXT NOT NULL,
  amount INTEGER NOT NULL, kind TEXT NOT NULL, n INTEGER, of INTEGER, pending INTEGER);
CREATE TEMP TRIGGER store AFTER INSERT ON incoming BEGIN
  INSERT INTO done SELECT 'updated' FROM finance_transactions t JOIN finance_pluggy_links l ON l.tx_id = t.id
  WHERE l.pluggy_id = NEW.pluggy_id AND source = 'pluggy'
    AND (t.date, t.title, amount_cents, kind) IS NOT (NEW.date, NEW.title, NEW.amount, NEW.kind);
  UPDATE finance_transactions SET date = NEW.date, title = NEW.title, merchant = NEW.merchant, amount_cents = NEW.amount,
    kind = NEW.kind, installment_n = NEW.n, installment_total = NEW.of, bill = substr(NEW.date, 1, 7)
  WHERE id = (SELECT tx_id FROM finance_pluggy_links WHERE pluggy_id = NEW.pluggy_id) AND source = 'pluggy'
    AND (date, title, amount_cents, kind) IS NOT (NEW.date, NEW.title, NEW.amount, NEW.kind);
  INSERT INTO finance_pluggy_links (pluggy_id, tx_id)
  SELECT NEW.pluggy_id, id FROM (SELECT t.*, abs(julianday(t.date) - julianday(NEW.date)) AS days FROM finance_transactions t
    WHERE source = 'nubank' AND amount_cents = NEW.amount AND t.date BETWEEN date(NEW.date, '-45 days') AND date(NEW.date, '+45 days')
      AND id NOT IN (SELECT tx_id FROM finance_pluggy_links))
  WHERE (days <= 3 OR NEW.n AND installment_n = NEW.n AND installment_total = NEW.of)
    AND EXISTS (SELECT 1 FROM finance_accounts WHERE id = NEW.account_id AND is_nubank_card)
    AND NOT EXISTS (SELECT 1 FROM finance_pluggy_links WHERE pluggy_id = NEW.pluggy_id)
  ORDER BY days, lower(merchant) <> lower(NEW.merchant), lower(substr(merchant, 1, 5)) <> lower(substr(NEW.merchant, 1, 5)), date, id LIMIT 1;
  INSERT INTO done SELECT 'linked' WHERE changes() > 0;
  INSERT INTO done SELECT iif(NEW.pending, 'pending', 'new') WHERE NOT EXISTS (SELECT 1 FROM finance_pluggy_links WHERE pluggy_id = NEW.pluggy_id);
  INSERT INTO finance_transactions (key, source, account_id, bill, date, title, merchant, amount_cents, kind, installment_n, installment_total, pending)
  SELECT 'pluggy|' || NEW.pluggy_id, 'pluggy', NEW.account_id, substr(NEW.date, 1, 7), NEW.date, NEW.title, NEW.merchant, NEW.amount, NEW.kind,
    NEW.n, NEW.of, NEW.pending WHERE NOT EXISTS (SELECT 1 FROM finance_pluggy_links WHERE pluggy_id = NEW.pluggy_id);
  INSERT INTO finance_pluggy_links (pluggy_id, tx_id) SELECT NEW.pluggy_id, id FROM finance_transactions
  WHERE key = 'pluggy|' || NEW.pluggy_id AND NOT EXISTS (SELECT 1 FROM finance_pluggy_links WHERE pluggy_id = NEW.pluggy_id);
END;
-- Pending with a future date is an installment of another statement: out
INSERT INTO incoming SELECT v ->> 'pluggy_id', v ->> 'account_id', v ->> 'date', v ->> 'title', v ->> 'merchant', v ->> 'amount',
  v ->> 'kind', v ->> 'n', v ->> 'of', v ->> 'pending'
FROM (SELECT key, value AS v, j ->> 'since' AS since FROM j, json_each(j, '$.transactions'))
WHERE v ->> 'date' >= since AND NOT (v ->> 'pending' AND v ->> 'date' > date('now', 'localtime')) ORDER BY key;

DELETE FROM finance_investment_snapshots WHERE month = strftime('%Y-%m', 'now', 'localtime')
  AND item_id IN (SELECT value ->> 'id' FROM j, json_each(j, '$.items') WHERE value ->> 'investments_ok');
INSERT INTO finance_investment_snapshots (month, investment_id, item_id, name, code, type, subtype, balance_cents, quantity,
  unit_value_cents, profit_cents, status)
SELECT strftime('%Y-%m', 'now', 'localtime'), v ->> 'id', v ->> 'item_id', v ->> 'name', v ->> 'code', v ->> 'type', v ->> 'subtype',
  v ->> 'balance', v ->> 'quantity', v ->> 'unit', v ->> 'profit', v ->> 'status' FROM (SELECT value AS v FROM j, json_each(j, '$.investments'));

CREATE TEMP TABLE notes AS
SELECT 'pluggy_consent:' || (value ->> 'id') AS key, value ->> 'consent' AS value FROM j, json_each(j, '$.items') WHERE value ->> 'consent' IS NOT NULL
UNION ALL SELECT 'pluggy_last_sync', strftime('%Y-%m-%dT%H:%M:%S', 'now', 'localtime')
UNION ALL SELECT 'pluggy_problems', group_concat('item ' || substr(value ->> 'id', 1, 8) || ': ' || (value ->> 'status'), '; ')
  FROM j, json_each(j, '$.items') WHERE value ->> 'status' NOT IN ('UPDATED', 'UPDATING');
DELETE FROM settings WHERE scope = 'finance' AND key = 'pluggy_problems';
INSERT INTO settings (scope, key, value) SELECT 'finance', key, value FROM notes WHERE value IS NOT NULL
ON CONFLICT (scope, key) DO UPDATE SET value = excluded.value, updated_at = datetime('now', 'localtime');
COMMIT;
SELECT 'since ' || (j ->> 'since') FROM j;
SELECT what || ': ' || COUNT(*) FROM done GROUP BY what;
SELECT 'investments: ' || json_array_length(j, '$.investments') FROM j;
SELECT 'PROBLEM ' || value FROM notes WHERE key = 'pluggy_problems' AND value IS NOT NULL;

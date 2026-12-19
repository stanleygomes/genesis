-- After `finance.sh report`: records the PDF and which payment matched each bill, from numbers.json.
BEGIN IMMEDIATE;
CREATE TEMP TABLE j AS SELECT CAST(readfile('numbers.json') AS TEXT) AS j;
CREATE TEMP TABLE l AS SELECT j ->> 'month' AS month, value AS v FROM j, json_each(j, '$.fixed_bills');
DELETE FROM finance_fixed_bill_payments WHERE month = (SELECT j ->> 'month' FROM j);
INSERT OR REPLACE INTO finance_fixed_bill_payments (month, fixed_bill_id, installment_id, tx_id, role, amount_cents, shared)
SELECT month, v ->> 'bill_id', v ->> 'installment_id', v ->> 'tx_id', iif(v ->> 'installment_id' IS NULL, 'main', 'installment'), v ->> 'paid', v ->> 'shared'
FROM l WHERE v ->> 'tx_id' IS NOT NULL
UNION ALL SELECT month, v ->> 'bill_id', NULL, value ->> 'tx_id', 'extra', value ->> 'amount', 0 FROM l, json_each(v, '$.extras');
INSERT INTO media (kind, path, mime, ref) SELECT 'report', 'finance/reports/relatorio-fatura-' || (j ->> 'month') || '.pdf', 'application/pdf', 'bill:' || (j ->> 'month') FROM j
WHERE true ON CONFLICT (path) DO UPDATE SET sha256 = NULL, bytes = NULL, ref = excluded.ref;
COMMIT;

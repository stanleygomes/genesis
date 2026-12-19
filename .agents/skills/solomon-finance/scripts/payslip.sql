-- Records payslip.full.json (payslip.json plus the file, by `finance.sh payslip`). Saves nothing if the sums do not match.
BEGIN IMMEDIATE;
CREATE TEMP TABLE j AS SELECT CAST(readfile('payslip.full.json') AS TEXT) AS j;
CREATE TEMP TABLE s AS SELECT j ->> 'competence' AS competence, COALESCE(j ->> 'kind', 'mensal') AS kind, CAST(round((j ->> 'gross') * 100) AS INTEGER) AS gross,
  CAST(round((j ->> 'discounts') * 100) AS INTEGER) AS discounts, CAST(round((j ->> 'net') * 100) AS INTEGER) AS net,
  CAST(round(COALESCE(j ->> 'fgts', 0) * 100) AS INTEGER) AS fgts, j ->> 'employer' AS employer, j ->> 'sha256' AS sha, j ->> 'filename' AS filename, j ->> 'media' AS path, j ->> 'bytes' AS bytes FROM j;
CREATE TEMP TABLE i AS SELECT key AS n, value ->> 'kind' AS kind, value ->> 'code' AS code, substr(value ->> 'name', 1, 80) AS name,
  abs(CAST(round((value ->> 'amount') * 100) AS INTEGER)) AS amount FROM j, json_each(j, '$.items');
CREATE TEMP TABLE problems AS
SELECT format('gross %.2f - discounts %.2f is not net %.2f', gross / 100.0, discounts / 100.0, net / 100.0) AS what FROM s WHERE COALESCE(abs(gross - discounts - net) > 100, 1)
UNION ALL SELECT 'invalid values' FROM s WHERE NOT COALESCE(gross > 0 AND discounts >= 0 AND net >= 0 AND fgts >= 0, 0)
UNION ALL SELECT 'competence is YYYY-MM' FROM s WHERE COALESCE(strftime('%Y-%m', competence || '-01') <> competence, 1)
UNION ALL SELECT 'kind is mensal, adiantamento, 13, ferias or bonus' FROM s WHERE kind NOT IN ('mensal', 'adiantamento', '13', 'ferias', 'bonus')
UNION ALL SELECT format('item %d: wrong kind, name or amount', n + 1) FROM i WHERE COALESCE(kind NOT IN ('earning', 'discount', 'info') OR name = '' OR amount IS NULL, 1)
UNION ALL SELECT format('the items of %s add up to %.2f, the payslip says %.2f', k, got / 100.0, said / 100.0) FROM (
  SELECT i.kind AS k, SUM(amount) AS got, iif(i.kind = 'earning', gross, discounts) AS said FROM i, s WHERE i.kind <> 'info' GROUP BY i.kind) WHERE abs(got - said) > 100
UNION ALL SELECT 'already recorded' FROM s WHERE sha IN (SELECT file_sha256 FROM finance_payslips);
SELECT '- ' || what FROM problems;
CREATE TEMP TABLE gate (problems INTEGER CONSTRAINT not_saved_see_the_list CHECK (problems = 0));
INSERT INTO gate SELECT COUNT(*) FROM problems;
INSERT INTO finance_payslips (file_sha256, competence, kind, gross_cents, discounts_cents, net_cents, fgts_cents, employer, filename)
SELECT sha, competence, kind, gross, discounts, net, fgts, employer, filename FROM s;
CREATE TEMP TABLE saved AS SELECT last_insert_rowid() AS id;
INSERT INTO finance_payslip_items (payslip_id, kind, code, name, amount_cents) SELECT id, kind, code, name, amount FROM i, saved ORDER BY n;
INSERT INTO media (kind, path, sha256, mime, bytes, ref) SELECT 'payslip', path, sha, 'application/pdf', bytes, 'payslip:' || id FROM s, saved WHERE true ON CONFLICT (path) DO NOTHING;
COMMIT;
SELECT format('saved: %s (%s), net R$ %.2f, %d items', competence, kind, net / 100.0, (SELECT COUNT(*) FROM i)) FROM s;

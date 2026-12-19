-- One JSON with how the current month is going: spent, budget, pace, categories, emergency mode. Needs base.sql before.
-- Installments stay out: they were decided in another month.
CREATE TEMP TABLE spend AS
SELECT t.date, t.merchant, t.amount_cents AS amount, COALESCE(m.category, 'Outros') AS category, COALESCE(m.is_subscription, 0) AS is_sub,
  COALESCE(m.category, 'Outros') IN ('Mercado & feira', 'Saúde & farmácia', 'Transporte & combustível', 'Casa & construção',
    'Telefone & internet', 'Educação', 'Taxas & juros', 'Pets') AS essential
FROM finance_transactions t LEFT JOIN finance_merchants m USING (merchant), p
WHERE t.kind IN ('purchase', 'fee', 'credit') AND installment_n IS NULL AND NOT regexp('\d{1,2}\s*/\s*\d{1,2}\s*$', t.title)
  AND t.date BETWEEN date(today, '-1 day', 'start of month') AND today;
CREATE TEMP TABLE mode AS SELECT CAST(value ->> 'budget' AS INTEGER) AS budget, COALESCE(value ->> 'until', '') AS until
FROM settings WHERE scope = 'finance' AND key = 'emergency' AND value > '';
CREATE TEMP TABLE active AS SELECT mode.* FROM mode, p WHERE until = '' OR until >= today;
CREATE TEMP TABLE m AS SELECT *, COALESCE((SELECT budget FROM active), (SELECT monthly_cents FROM finance_budgets WHERE scope = 'total')) AS budget,
  CAST(substr(today, 9) AS INTEGER) AS day, CAST(strftime('%d', today, 'start of month', '+1 month', '-1 day') AS INTEGER) AS days FROM p;
CREATE TEMP TABLE mine AS SELECT spend.* FROM spend, p WHERE date >= strftime('%Y-%m-01', today);
-- Rent, subscriptions and big purchases do not repeat in the month: only the rest has a pace
CREATE TEMP TABLE t AS SELECT COALESCE(SUM(amount), 0) AS spent, COALESCE(SUM(amount) FILTER (WHERE is_sub
  OR amount >= max(50000, COALESCE((SELECT budget FROM m), 0) / 10)), 0) AS once, COALESCE(SUM(amount) FILTER (WHERE essential), 0) AS essential FROM mine;
CREATE TEMP TABLE cats AS SELECT category, SUM(amount) AS total FROM mine GROUP BY category;
CREATE TEMP TABLE yesterday AS SELECT spend.* FROM spend, p WHERE date = date(today, '-1 day');
SELECT json_object('month', month, 'day', day, 'days', days, 'spent', spent, 'budget', budget,
  'left', budget - spent, 'per_day', CASE WHEN budget > spent THEN (budget - spent) / (days - day + 1) END,
  'projected', once + CAST(round((spent - once) * 1.0 * days / day) AS INTEGER), 'essential', essential,
  'categories', (SELECT json_group_array(json_object('name', category, 'total', total) ORDER BY total DESC) FROM cats),
  'budgets', (SELECT json_group_array(json_object('scope', scope, 'monthly', monthly_cents, 'used', COALESCE(total, 0),
    'state', CASE WHEN COALESCE(total, 0) > monthly_cents THEN 'over' WHEN COALESCE(total, 0) >= 0.8 * monthly_cents THEN 'near' ELSE 'ok' END))
    FROM finance_budgets LEFT JOIN cats ON category = scope WHERE scope <> 'total'),
  'emergency', (SELECT json_object('budget', budget, 'until', until) FROM active),
  'emergency_ended', (SELECT until FROM mode WHERE NOT EXISTS (SELECT 1 FROM active)),
  'yesterday', json_object('spent', (SELECT COALESCE(SUM(amount), 0) FROM yesterday),
    'not_essential', (SELECT COALESCE(SUM(amount), 0) FROM yesterday WHERE NOT essential),
    'worst', (SELECT json_group_array(json_object('name', merchant, 'total', v)) FROM
      (SELECT merchant, SUM(amount) AS v FROM yesterday WHERE NOT essential GROUP BY merchant ORDER BY v DESC LIMIT 3))),
  'last_sync', (SELECT value FROM settings WHERE scope = 'finance' AND key = 'pluggy_last_sync'),
  'sync_problems', (SELECT value FROM settings WHERE scope = 'finance' AND key = 'pluggy_problems'),
  'consent_days_left', (SELECT CAST(MIN(julianday(value) - julianday(today)) AS INTEGER) FROM settings WHERE scope = 'finance' AND key LIKE 'pluggy_consent:%'),
  'without_category', (SELECT COUNT(DISTINCT merchant) FROM finance_transactions WHERE kind IN ('purchase', 'installment', 'credit', 'fee')
    AND merchant NOT IN (SELECT merchant FROM finance_merchants)))
FROM m, t;

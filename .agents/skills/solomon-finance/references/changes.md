# Bills, installments, income, budget

Change only what the user asked, one thing at a time, and show the row before and after. Values in cents, months as
`YYYY-MM`, names of a person or a store with the quotes doubled (`''`). Run with `DB "..."`. To stop something use
`active = 0`, do not delete it. Add `updated_at = datetime('now', 'localtime')` to every `UPDATE`.

## Fixed bills (`finance_fixed_bills`)

A bill is not a copy of a payment: it says how to recognize it among the transactions.

| Column | What it is |
| --- | --- |
| `match` | parts of the name of who receives, separated by `;`. Accents and punctuation do not matter. Look at real rows first |
| `amount_cents` | the fixed value, or NULL if it changes |
| `min_cents`, `max_cents` | the range, for a bill that changes. What is outside becomes an extra payment |
| `due_day` | day of the month, or NULL for the last day |
| `origin` | `conta` (Pix, boleto) or `cartao` (a subscription charged in the card) |
| `recurrence` | `mensal`, or `eventual`: out of the sums, except in the months marked. Only with `origin = 'cartao'` |
| `projection` | for a bill that changes: `last` value, or `avg3`, the average of 3 months |

```sql
INSERT INTO finance_fixed_bills (name, category, match, min_cents, max_cents, due_day, projection)
VALUES ('Energia', 'Contas da casa', 'COMPANHIA DE LUZ', 10000, 50000, 10, 'avg3');
-- an eventual bill will be charged in March
INSERT OR IGNORE INTO finance_fixed_bill_months (fixed_bill_id, month) SELECT id, '2027-03' FROM finance_fixed_bills WHERE name = 'Curso';
-- an agreement of 6 installments of R$ 74, the first one in October
INSERT INTO finance_fixed_bill_installments (fixed_bill_id, label, amount_cents, total, start_month)
SELECT id, 'Parcelamento', 7400, 6, '2026-10' FROM finance_fixed_bills WHERE name = 'Condomínio'
ON CONFLICT (fixed_bill_id, label) DO UPDATE SET amount_cents = excluded.amount_cents, total = excluded.total, start_month = excluded.start_month;
-- a series of the card that only says "Seguro Parc2" has 12 installments: the key is the name in lowercase, without the number
INSERT INTO settings (scope, key, value) VALUES ('finance', 'parc_total:seguro', '12') ON CONFLICT (scope, key) DO UPDATE SET value = excluded.value;
```

## Income (`finance_incomes`)

Only what is registered counts; other money received is shown apart. `manual` has a fixed value in `amount_cents`. `bank` is found in
the account by `match`, the name of who pays, until day 12 of the month. Its `amount_cents` stays NULL: the last one received is
used, unless the user gives a value. `start_month` and `end_month` are optional. In `incomes_without_value`, a `bank` income
has no `match` or was never found: ask the user who pays it.

## Budget and emergency mode

`finance_budgets` has `monthly_cents` by `scope`: `total` or the exact name of a category. No budget: delete the row.

```sql
INSERT INTO finance_budgets (scope, monthly_cents) VALUES ('total', 500000)
ON CONFLICT (scope) DO UPDATE SET monthly_cents = excluded.monthly_cents, updated_at = datetime('now', 'localtime');
-- emergency mode: a lower limit for the month, until a date ('' = until the user turns it off)
INSERT INTO settings (scope, key, value) VALUES ('finance', 'emergency', json_object('budget', 300000, 'until', '2026-12-31'))
ON CONFLICT (scope, key) DO UPDATE SET value = excluded.value, updated_at = datetime('now', 'localtime');
DELETE FROM settings WHERE scope = 'finance' AND key = 'emergency';  -- off
```

Turned on without a value: 70% of the `total` budget. No budget either: ask.

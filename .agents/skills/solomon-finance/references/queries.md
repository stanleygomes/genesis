# Questions about spending

Read only: `sqlite3 -bail -box "file:${SOLOMON_DB:?}?mode=ro" "SELECT ..."`. See the columns with `.schema finance_%`.

- `finance_transactions`: one row per transaction. `amount_cents` is positive when money goes out. Spending is
  `kind IN ('purchase', 'installment', 'fee', 'credit')`, where `credit` is a refund and reduces it. Leave out `payment` (of the
  card), `transfer` (own accounts and investments) and `income`.
- `source = 'nubank'` came from the statements, `pluggy` from the bank; the same purchase is never in both. For one card
  statement use `source = 'nubank'` and `bill`; for a period use `date` and both.
- `category` and `is_subscription` are in `finance_merchants`, by `merchant`. Search names with short parts, in lowercase:
  `lower(merchant) LIKE '%pizz%'`, and say which stores you counted.
- In the account, `merchant` is `how|who`, as in `Transferência enviada pelo Pix|NOME`.
- `finance_investment_snapshots` has the balance of each investment per month, and `finance_payslips` with
  `finance_payslip_items` the payslips.

```sql
SELECT strftime('%Y-%m', date) AS month, COUNT(*) AS times, SUM(amount_cents) / 100.0 AS total
FROM finance_transactions JOIN finance_merchants USING (merchant)
WHERE category = 'Restaurantes & delivery' AND kind IN ('purchase', 'installment', 'fee', 'credit') AND date >= '2026-10-01'
GROUP BY month;
```

Was anything counted twice? This must be empty:

```sql
SELECT a.date, a.title, b.date, b.title, a.amount_cents / 100.0 AS value FROM finance_transactions a
JOIN finance_transactions b ON b.amount_cents = a.amount_cents AND abs(julianday(a.date) - julianday(b.date)) <= 3
JOIN finance_accounts c ON c.id = b.account_id AND c.is_nubank_card
WHERE a.source = 'nubank' AND b.source = 'pluggy' AND a.kind NOT IN ('payment') AND b.kind NOT IN ('payment');
```

Two equal purchases on different days also show there: look at the names before saying it is an error.

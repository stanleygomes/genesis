-- One JSON with every number of the month in :month (default: the last card statement). Needs base.sql before.
-- Values in cents, except where the name ends in _pct. Nothing is written in the database.
CREATE TEMP TABLE tx AS
SELECT t.*, COALESCE(m.category, 'Outros') AS category, COALESCE(m.is_subscription, 0) AS is_sub, f.text,
  regexpi('\bparc\.?\s*\d{1,2}\s*$', t.title) AS parc_n
FROM finance_transactions t LEFT JOIN finance_merchants m USING (merchant) JOIN fold f ON f.raw = t.merchant;
CREATE TEMP TABLE card AS SELECT * FROM tx
WHERE source = 'nubank' AND kind IN ('purchase', 'installment', 'fee', 'credit');
CREATE TEMP TABLE bills AS SELECT bill, SUM(amount_cents) AS total FROM card GROUP BY bill;
CREATE TEMP TABLE prev AS SELECT bill, total, row_number() OVER (ORDER BY bill DESC) AS n
FROM bills, p WHERE bill < month ORDER BY bill DESC LIMIT 6;
CREATE TEMP TABLE now AS SELECT card.* FROM card, p WHERE bill = month;
CREATE TEMP TABLE old AS SELECT card.* FROM card JOIN prev USING (bill);
CREATE TEMP TABLE sums AS SELECT COALESCE(SUM(amount_cents), 0) AS total, (SELECT COUNT(*) FROM prev) AS n_prev,
  (SELECT bill FROM prev WHERE n = 1) AS prev_bill FROM now;

-- ---------- card statement ----------
CREATE TEMP TABLE merchants AS SELECT merchant AS name, category, MIN(id) AS first, SUM(amount_cents) AS total,
  SUM(amount_cents > 0) AS count FROM now GROUP BY merchant;
CREATE TEMP TABLE before AS SELECT merchant AS name, SUM(amount_cents) AS total, SUM(kind = 'purchase') AS purchases
FROM old WHERE bill = (SELECT prev_bill FROM sums) GROUP BY merchant;
CREATE TEMP TABLE categories AS
SELECT c.category AS name, SUM(amount_cents) AS total, SUM(amount_cents > 0) AS count,
  SUM(iif(kind = 'installment', amount_cents, 0)) AS installments,
  CAST(round((SELECT TOTAL(amount_cents) FROM old WHERE old.category = c.category) / NULLIF(n_prev, 0)) AS INTEGER) AS avg_prev
FROM now c, sums GROUP BY c.category HAVING SUM(amount_cents) > 0;
CREATE TEMP TABLE cat_change AS
SELECT name, SUM(b) AS before, SUM(n) AS now FROM (
  SELECT category AS name, amount_cents AS b, 0 AS n FROM old WHERE bill = (SELECT prev_bill FROM sums)
  UNION ALL SELECT name, 0, total FROM categories)
GROUP BY name HAVING before > 0 OR now > 0 ORDER BY abs(now - before) DESC, name LIMIT 8;
CREATE TEMP TABLE habits AS
SELECT merchant AS name, COUNT(*) AS count, CAST(round(AVG(amount_cents)) AS INTEGER) AS avg, SUM(amount_cents) AS total
FROM now WHERE kind = 'purchase' GROUP BY merchant HAVING COUNT(*) >= 4 AND AVG(amount_cents) <= 15000;
-- Subscription: charged once a month with almost the same value (5%) in older statements
CREATE TEMP TABLE subs AS
SELECT name, total AS monthly, CASE WHEN n = 1 AND (is_sub AND matches OR matches >= 2) THEN 'recorrente' ELSE 'provável' END AS status
FROM (SELECT merchant AS name, MAX(is_sub) AS is_sub, COUNT(*) AS n, SUM(amount_cents) AS total,
    (SELECT COUNT(*) FROM (SELECT MAX(amount_cents) AS v FROM old WHERE old.merchant = c.merchant AND old.kind = 'purchase'
      GROUP BY bill HAVING COUNT(*) = 1 AND abs(v - c.amount_cents) <= 0.05 * c.amount_cents)) AS matches
  FROM now c WHERE kind = 'purchase' GROUP BY merchant)
WHERE is_sub OR n = 1 AND matches >= 2;
CREATE TEMP TABLE plans AS
SELECT id, date, merchant AS name, installment_n AS n, installment_total AS of, amount_cents AS value,
  installment_total - installment_n AS left,
  strftime('%Y-%m', month || '-01', format('+%d months', installment_total - installment_n)) AS ends
FROM now, p WHERE kind = 'installment';

-- ---------- groceries ----------
CREATE TEMP TABLE span AS SELECT COALESCE(period_start, strftime('%Y-%m-01', month || '-01', '-1 month')) AS a,
  COALESCE(period_end, month || '-31') AS b, strftime('%Y-%m-01', month || '-01', '-6 months') AS hist, period_start IS NOT NULL AS known
FROM p LEFT JOIN (SELECT period_start, period_end FROM finance_statements, p WHERE bill = month ORDER BY id DESC LIMIT 1);
CREATE TEMP TABLE food (n INTEGER PRIMARY KEY, name TEXT, words TEXT);
INSERT INTO food (name, words) VALUES
('Limpeza & higiene', 'lava louca|detergente|sabao|amaciante|agua sanitaria|desinfetante|papel higienico|pasta dental|creme dental|escova|shampoo|condicionador|sabonete|desodorante|esponja|saco lixo'),
('Açougue & frios', 'carne|bovin|suin|frango|peito |coxa|sobrecoxa|patinho|alcatra|acem|picanha|linguica|bacon|presunto|mussarela|queijo|mortadela|peixe|tilapia|salmao|ovo'),
('Laticínios', 'leite|iogurte|requeijao|manteiga|margarina|coalhada|achocolatado|nescau|toddy'),
('Hortifrúti', 'tomate|batata|banana|cebola|manga|alho|laranja|maca|limao|mamao|melancia|uva|cenoura|alface|couve|brocolis|pimentao|abobora|pepino|beterraba|cheiro verde|coentro|salsinha|polpa fruta|fruta|verdura|legume'),
('Padaria & doces', 'pao|bolo|biscoito|bolacha|torrada|chocolate|choc |bombom|sorvete|acucar|mel |geleia|ferm'),
('Bebidas', 'agua|suco|refrigerante|refrig|coca|guarana|cerveja|vinho|cha '),
('Mercearia', 'arroz|feijao|mac |macarrao|oleo|azeite|cafe|farinha|sal |molho|extrato|milho|ervilha|atum|sardinha|tempero|oregano|vinagre|aveia|granola');
CREATE TEMP TABLE items AS
SELECT i.id, i.receipt_id, r.date, r.date >= a AS inside, i.product_name AS name, i.unit_price_cents AS unit, i.total_cents AS total,
  lower(trim(COALESCE(NULLIF(i.normalized_name, ''), i.product_name))) AS product,
  COALESCE((SELECT food.name FROM food WHERE regexp(words, f.text) ORDER BY n LIMIT 1), 'Outros') AS category
FROM grocery_receipt_items i JOIN grocery_receipts r ON r.id = i.receipt_id, span
JOIN fold f ON f.raw = COALESCE(NULLIF(i.normalized_name, ''), i.product_name)
WHERE r.date BETWEEN hist AND b AND i.total_cents > 0;
CREATE TEMP TABLE products AS SELECT product, name, MIN(id) AS first, COUNT(DISTINCT receipt_id) AS times, SUM(total) AS total
FROM items WHERE inside GROUP BY product;
CREATE TEMP TABLE receipts AS
SELECT count, max(read, said) AS total, read, iif(said - read > 100, said - read, 0) AS unread FROM
  (SELECT COUNT(DISTINCT receipt_id) AS count, COALESCE(SUM(total), 0) AS read FROM items WHERE inside),
  (SELECT COALESCE(SUM(total_cents), 0) AS said FROM grocery_receipts, span WHERE date BETWEEN a AND b);
UPDATE receipts SET total = read WHERE unread = 0;
-- First and last price of a product, in different receipts, the last one inside the period
CREATE TEMP TABLE moves AS
SELECT b.name, a.unit AS from_price, b.unit AS to_price, CAST(round((b.unit - a.unit) * 100.0 / a.unit) AS INTEGER) AS change_pct
FROM (SELECT *, row_number() OVER (PARTITION BY product ORDER BY date, id) AS n FROM items WHERE unit > 0) a
JOIN (SELECT *, row_number() OVER (PARTITION BY product ORDER BY date DESC, id DESC) AS n FROM items WHERE unit > 0) b USING (product)
WHERE a.n = 1 AND b.n = 1 AND a.date < b.date AND b.inside AND b.unit * 1.0 / a.unit BETWEEN 1 / 3.0 AND 3 AND change_pct <> 0
ORDER BY abs(change_pct) DESC, b.product LIMIT 5;
CREATE TEMP TABLE market AS SELECT bill, SUM(amount_cents) AS total FROM old WHERE category = 'Mercado & feira' GROUP BY bill;

-- ---------- income ----------
CREATE TEMP TABLE payers AS SELECT i.id AS income_id, f.text FROM finance_incomes i,
  json_each('[' || replace(json_quote(match), ';', '","') || ']') n JOIN fold f ON f.raw = n.value
WHERE i.kind = 'bank' AND i.match > '' AND f.text > '';
CREATE TEMP TABLE received AS SELECT id, date, substr(date, 1, 7) AS month, merchant, text, -amount_cents AS amount
FROM tx WHERE kind = 'income' AND amount_cents < 0;
-- What each payer sent per month, until day 12 (after it, it is something else)
CREATE TEMP TABLE pay AS SELECT i.id AS income_id, r.month, SUM(amount) AS amount FROM finance_incomes i JOIN received r
  ON EXISTS (SELECT 1 FROM payers n WHERE n.income_id = i.id AND instr(r.text, n.text)) AND substr(r.date, 9) <= '12'
GROUP BY i.id, r.month;
CREATE TEMP TABLE incomes AS
SELECT i.*, COALESCE(amount_cents, (SELECT amount FROM pay, p WHERE income_id = i.id AND pay.month <= p.month
  ORDER BY pay.month DESC LIMIT 1)) AS value FROM finance_incomes i;
CREATE TEMP TABLE month_income AS
SELECT i.id, i.name, i.kind, COALESCE(i.amount_cents, got.amount, i.value) AS amount,
  i.kind = 'bank' AND i.amount_cents IS NULL AND got.amount IS NULL AS expected
FROM incomes i, p LEFT JOIN pay got ON got.income_id = i.id AND got.month = p.month
WHERE i.active AND COALESCE(start_month, p.month) <= p.month AND COALESCE(end_month, p.month) >= p.month
  AND COALESCE(i.amount_cents, got.amount, i.value);
-- A statement is paid with the salary of the month before
CREATE TEMP TABLE slips AS SELECT s.* FROM finance_payslips s WHERE competence = (
  SELECT competence FROM finance_payslips, p WHERE competence IN (month, strftime('%Y-%m', month || '-01', '-1 month'))
  ORDER BY competence LIMIT 1);
CREATE TEMP TABLE slip AS SELECT competence, SUM(gross_cents) AS gross, SUM(discounts_cents) AS discounts,
  SUM(net_cents) AS net, SUM(fgts_cents) AS fgts FROM slips GROUP BY competence;
CREATE TEMP TABLE slip_sums AS SELECT
  COALESCE(SUM(v) FILTER (WHERE d AND k = 'irrf'), 0) AS irrf, COALESCE(SUM(v) FILTER (WHERE d AND k = 'inss'), 0) AS inss,
  COALESCE(SUM(v) FILTER (WHERE d AND k = 'copay'), 0) AS health_copay, COALESCE(SUM(v) FILTER (WHERE d AND k = 'health'), 0) AS health_fee,
  COALESCE(SUM(v) FILTER (WHERE NOT d AND text LIKE '%creche%'), 0) AS daycare,
  max(COALESCE(SUM(v) FILTER (WHERE d AND t13), 0), COALESCE(SUM(v) FILTER (WHERE NOT d AND t13), 0)) AS thirteenth
FROM (SELECT amount_cents AS v, i.kind = 'discount' AS d, text, regexp('13o? salario|decimo terceiro', text) AS t13,
    CASE WHEN regexp('imposto de renda|irrf|irpf', text) THEN 'irrf' WHEN text LIKE '%inss%' THEN 'inss'
      WHEN regexp('fator moderador|coparticip', text) THEN 'copay'
      WHEN regexp('convenio|plano de saude|unimed', text) THEN 'health' END AS k
  FROM finance_payslip_items i JOIN slips ON slips.id = payslip_id JOIN fold ON raw = i.name
  WHERE i.kind IN ('discount', 'earning') AND amount_cents > 0);

-- ---------- checking account ----------
-- The bank writes 'how|who'. A person (Pix, no company word in the name) becomes first name and initial.
CREATE TEMP TABLE people AS
SELECT raw, how, who, text, iif(how IN ('transferencia enviada pelo pix', 'transferencia recebida')
  AND NOT regexp('\b(ltda|s ?a|me|eireli|epp|mei|cia|instituicao|pagamentos?|comercio|servicos|banco|caixa|departamento|distribuicao|telecom|imoveis|estacionamentos?)\b', who_text), 1, 0) AS person
FROM (SELECT raw, f.text, CASE WHEN substr(raw, instr(raw, '|') + 1) > '' AND instr(raw, '|') THEN trim(substr(raw, instr(raw, '|') + 1)) ELSE raw END AS who,
    CASE WHEN instr(raw, '|') THEN substr(f.text, 1, length(rtrim(substr(raw, 1, instr(raw, '|') - 1)))) ELSE '' END AS how,
    CASE WHEN instr(raw, '|') THEN trim(substr(f.text, length(rtrim(substr(raw, 1, instr(raw, '|') - 1))) + 1)) ELSE f.text END AS who_text
  FROM fold f WHERE raw IN (SELECT merchant FROM finance_transactions));
CREATE TEMP TABLE payees AS
SELECT raw, how, text, person, CASE WHEN person AND instr(who, ' ') THEN upper(substr(who, 1, 1)) || lower(substr(who, 2, instr(who, ' ') - 2))
  || ' ' || upper(substr(ltrim(substr(who, instr(who, ' '))), 1, 1)) || '.' ELSE who END AS label FROM people;
CREATE TEMP TABLE others AS
SELECT t.id, t.amount_cents AS amount, label, iif(person AND how = 'transferencia enviada pelo pix', 'Pix pra pessoas', t.category) AS name
FROM tx t JOIN finance_accounts a ON a.id = t.account_id AND a.type = 'BANK' JOIN payees ON raw = merchant, p
WHERE substr(t.date, 1, 7) = month AND t.kind IN ('purchase', 'installment', 'fee') AND amount_cents > 0 AND NOT pending
  AND t.id NOT IN (SELECT tx_id FROM lines WHERE tx_id UNION SELECT id FROM extras);
CREATE TEMP TABLE extra_income AS
SELECT label AS name, COUNT(*) AS count, SUM(amount) AS amount FROM received r JOIN payees ON raw = merchant, p
WHERE r.month = p.month AND r.text NOT LIKE '%investiment%'
  AND NOT EXISTS (SELECT 1 FROM payers n WHERE instr(r.text, n.text))
GROUP BY label;
CREATE TEMP TABLE split AS
SELECT COALESCE(SUM(amount_cents), 0) AS total, COALESCE(SUM(amount_cents) FILTER (WHERE parcel), 0) AS parcels,
  COALESCE(SUM(amount_cents) FILTER (WHERE NOT parcel AND kind = 'purchase' AND rec), 0) AS recurring
FROM (SELECT *, kind = 'installment' OR parc_n AS parcel, EXISTS (SELECT 1 FROM needles n JOIN finance_fixed_bills b ON b.id = n.bill_id
    WHERE b.active AND b.origin = 'cartao' AND b.recurrence = 'mensal' AND instr(now.text, n.text)) AS rec FROM now);

-- ---------- next months: only what is already agreed ----------
CREATE TEMP TABLE main_paid AS SELECT * FROM (SELECT bill_id, hits.month, amount,
    row_number() OVER (PARTITION BY bill_id, hits.month ORDER BY date, id) AS n FROM hits, p WHERE fits AND hits.month <= p.month) WHERE n = 1;
CREATE TEMP TABLE bill_value AS
SELECT b.*, COALESCE(amount_cents, (SELECT iif(b.projection = 'avg3', CAST(round(AVG(amount)) AS INTEGER),
    (SELECT amount FROM main_paid WHERE bill_id = b.id ORDER BY month DESC LIMIT 1))
  FROM (SELECT amount FROM main_paid WHERE bill_id = b.id ORDER BY month DESC LIMIT 3))) AS value,
  amount_cents IS NULL AND (projection = 'avg3' OR b.id NOT IN (SELECT bill_id FROM main_paid)) AS estimated,
  (SELECT MAX(date) FROM hits WHERE bill_id = b.id) AS seen FROM finance_fixed_bills b;
-- Installments of the card: of the open statement, or of the last one
CREATE TEMP TABLE last_bill AS SELECT bill, period_end, strftime('%Y-%m', bill || '-01', '+1 month') AS next
FROM finance_statements WHERE source = 'nubank' ORDER BY bill DESC, id DESC LIMIT 1;
CREATE TEMP TABLE parcels AS
SELECT t.id, iif(installment_n, t.merchant, trim(rtrim(rtrim(rtrim(rtrim(title), '0123456789'), ' .'), 'ParcPARC'))) AS name,
  amount_cents AS amount, COALESCE(installment_n, CAST(substr(rtrim(title), length(rtrim(rtrim(title), '0123456789')) + 1) AS INTEGER)) AS n,
  installment_total AS total, iif(source = 'nubank', l.bill, l.next) AS base
FROM tx t, last_bill l WHERE (installment_n OR parc_n) AND amount_cents > 0 AND kind IN ('purchase', 'installment')
  AND (source = 'nubank' AND t.bill = l.bill OR t.date > l.period_end
    AND account_id IN (SELECT id FROM finance_accounts WHERE type = 'CREDIT' AND is_nubank_card));
DELETE FROM parcels WHERE base = (SELECT bill FROM last_bill) AND EXISTS (SELECT 1 FROM parcels, last_bill WHERE base = next);
UPDATE parcels SET total = (SELECT CAST(value AS INTEGER) FROM settings WHERE scope = 'finance'
  AND key = 'parc_total:' || lower(parcels.name)) WHERE total IS NULL;
CREATE TEMP TABLE ahead AS
SELECT value AS k, strftime('%Y-%m', p.month || '-01', format('+%d months', value)) AS month FROM p, generate_series(1, 6);
CREATE TEMP TABLE agreed AS  -- every installment, of the card or of a bill, in each of the next months
SELECT a.k, a.month, c.id, c.name, c.amount, c.total, 'cartão' AS origin, c.n + (substr(a.month, 1, 4) - substr(base, 1, 4)) * 12
  + substr(a.month, 6) - substr(base, 6) AS number, strftime('%Y-%m', base || '-01', format('%+d months', c.total - c.n)) AS last
FROM parcels c, ahead a
UNION ALL
SELECT a.k, a.month, i.id, b.name || ' · ' || label, i.amount_cents, i.total, iif(b.active AND b.origin = 'conta' AND b.recurrence = 'mensal', 'conta', 'fora'),
  1 + (substr(a.month, 1, 4) - substr(start_month, 1, 4)) * 12 + substr(a.month, 6) - substr(start_month, 6),
  strftime('%Y-%m', start_month || '-01', format('+%d months', i.total - 1))
FROM finance_fixed_bill_installments i JOIN finance_fixed_bills b ON b.id = i.fixed_bill_id, ahead a;
DELETE FROM agreed WHERE number < 1 OR number > COALESCE(total, number);
CREATE TEMP TABLE outlook AS
SELECT *, income - fixed - recurring - eventual - parcels AS left FROM (
  SELECT a.*, iif(k = 1, (SELECT COALESCE(SUM(expected), 0) FROM lines WHERE tx_id IS NULL), 0) AS overdue,
    COALESCE((SELECT SUM(value) FROM incomes i WHERE i.active AND COALESCE(start_month, a.month) <= a.month
      AND COALESCE(end_month, a.month) >= a.month), 0) AS income,
    COALESCE((SELECT SUM(value) FROM bill_value b WHERE b.active AND origin = 'conta' AND recurrence = 'mensal'), 0)
      + COALESCE((SELECT SUM(amount) FROM agreed g WHERE g.k = a.k AND origin = 'conta'), 0)
      + iif(k = 1, (SELECT COALESCE(SUM(expected), 0) FROM lines WHERE tx_id IS NULL), 0) AS fixed,
    COALESCE((SELECT SUM(value) FROM bill_value b WHERE b.active AND origin = 'cartao' AND recurrence = 'mensal'), 0) AS recurring,
    COALESCE((SELECT SUM(value) FROM bill_value b JOIN finance_fixed_bill_months m ON m.fixed_bill_id = b.id AND m.month = a.month
      WHERE b.active AND recurrence = 'eventual'), 0) AS eventual,
    COALESCE((SELECT SUM(amount) FROM agreed g WHERE g.k = a.k AND origin = 'cartão'), 0) AS parcels
  FROM ahead a);
CREATE TEMP TABLE levels AS
SELECT *, CASE WHEN left < 0 THEN 'neg' WHEN left < 0.1 * income THEN 'tight' ELSE 'ok' END AS level,
  left + overdue - lag(left + overdue) OVER (ORDER BY k) AS jump, lag(left) OVER (ORDER BY k) AS before,
  lag(overdue) OVER (ORDER BY k) AS before_overdue FROM outlook;
-- Where the relief starts: the first good month after a bad one or, without it, the biggest jump
CREATE TEMP TABLE relief AS SELECT * FROM (
  SELECT *, level = 'ok' AND lag(level) OVER (ORDER BY k) <> 'ok' AS turns FROM levels) WHERE k > 1 AND (turns OR jump > 0)
ORDER BY turns DESC, iif(turns, k, 0), jump DESC, k LIMIT 1;

CREATE TEMP TABLE result AS
SELECT *, income - card - account - to_pay AS result FROM (SELECT
  COALESCE((SELECT SUM(amount) FROM month_income), 0) + COALESCE((SELECT net - (SELECT amount FROM month_income
    WHERE kind = 'bank' ORDER BY id LIMIT 1) FROM slip WHERE net > 0), 0) AS income,
  (SELECT total FROM split) AS card,
  (SELECT COALESCE(SUM(paid), 0) FROM lines WHERE tx_id AND NOT on_card) + (SELECT COALESCE(SUM(amount), 0) FROM extras WHERE NOT on_card) AS fixed_paid,
  (SELECT COALESCE(SUM(amount), 0) FROM others) AS others, 0 AS account,
  (SELECT COALESCE(SUM(expected), 0) FROM lines WHERE tx_id IS NULL) AS to_pay);
UPDATE result SET account = fixed_paid + others, result = result - fixed_paid - others;
CREATE TEMP TABLE positions AS SELECT s.* FROM finance_investment_snapshots s, p WHERE balance_cents > 0 AND s.month <= p.month;

SELECT json_object(
'month', month, 'today', today,
'result', (SELECT json_object('income', income, 'card', card, 'fixed_paid', fixed_paid, 'others', others, 'account', account,
    'to_pay', to_pay, 'out', card + account + to_pay, 'result', result) FROM result),
'incomes', (SELECT json_group_array(json_object('name', iif(net > 0 AND nth = 1 AND kind = 'bank', 'Salário líquido (holerite)', name),
    'amount', iif(net > 0 AND nth = 1 AND kind = 'bank', net, amount), 'expected', json(iif(expected AND NOT COALESCE(net > 0 AND nth = 1, 0), 'true', 'false'))) ORDER BY id)
  FROM (SELECT *, row_number() OVER (PARTITION BY kind ORDER BY id) AS nth FROM month_income) LEFT JOIN slip),
'incomes_without_value', (SELECT json_group_array(name) FROM incomes WHERE active AND value IS NULL),
'extra_incomes', (SELECT json_group_array(json_object('name', name, 'count', count, 'amount', amount) ORDER BY amount DESC, name) FROM extra_income),
'payslip', (SELECT json_object('competence', competence, 'gross', gross, 'discounts', discounts, 'net', net, 'fgts', fgts, 'irrf', irrf, 'inss', inss,
    'health_fee', health_fee, 'health_copay', health_copay, 'daycare', daycare, 'thirteenth', thirteenth,
    'bank', json((SELECT json_object('amount', amount, 'expected', json(iif(expected, 'true', 'false'))) FROM month_income WHERE kind = 'bank' ORDER BY id LIMIT 1)))
  FROM slip, slip_sums),
'fixed_bills', (SELECT json_group_array(json_object('bill_id', bill_id, 'installment_id', installment_id, 'name', name, 'parcel', parcel,
    'due', due, 'expected', expected, 'exact', json(iif(exact, 'true', 'false')), 'status', status, 'paid_on', paid_on, 'paid', paid, 'tx_id', tx_id,
    'on_card', json(iif(on_card, 'true', 'false')), 'shared', json(iif(shared, 'true', 'false')),
    'extras', json((SELECT json_group_array(json_object('tx_id', id, 'date', date, 'amount', amount, 'on_card', json(iif(on_card, 'true', 'false'))))
      FROM extras e WHERE e.bill_id = lines.bill_id AND lines.installment_id IS NULL))) ORDER BY bill_id, COALESCE(installment_id, 0)) FROM lines),
'other_payments', (SELECT json_group_array(json_object('name', name, 'count', n, 'total', total, 'payees', json(
    (SELECT json_group_array(json_object('name', label, 'total', v) ORDER BY v DESC, first) FROM
      (SELECT label, SUM(amount) AS v, MIN(id) AS first FROM others o WHERE o.name = g.name GROUP BY label)))) ORDER BY total DESC, name)
  FROM (SELECT name, COUNT(*) AS n, SUM(amount) AS total FROM others GROUP BY name) g),
'outlook', json_object(
  'months', (SELECT json_group_array(json_object('month', month, 'income', income, 'fixed', fixed, 'overdue', overdue, 'recurring', recurring + eventual,
      'parcels', parcels, 'left', left, 'level', level, 'estimated', json(iif((SELECT MAX(estimated) FROM bill_value WHERE active AND origin = 'conta'
        AND recurrence = 'mensal'), 'true', 'false')),
      'eventual', json((SELECT json_group_array(name) FROM bill_value b JOIN finance_fixed_bill_months m ON m.fixed_bill_id = b.id
        WHERE b.active AND recurrence = 'eventual' AND m.month = levels.month)),
      'ending', json((SELECT json_group_array(json_object('name', name, 'amount', amount) ORDER BY amount DESC, name)
        FROM agreed g WHERE g.k = 1 AND g.last = levels.month))) ORDER BY k) FROM levels),
  'sums', (SELECT json_group_array(json_object('months', n, 'income', i, 'fixed', f, 'recurring', r, 'parcels', c, 'left', l)) FROM
    (SELECT s.value AS n, SUM(income) AS i, SUM(fixed) AS f, SUM(recurring + eventual) AS r, SUM(parcels) AS c, SUM(left) AS l
     FROM outlook, json_each('[3,6]') s WHERE k <= s.value GROUP BY s.value)),
  'relief', (SELECT json_object('month', month, 'left', left, 'before', before, 'before_overdue', before_overdue,
      'freed_by', json((SELECT json_group_array(name ORDER BY amount DESC, name) FROM agreed WHERE k = 1
        AND last = strftime('%Y-%m', relief.month || '-01', '-1 month')))) FROM relief),
  'installments', (SELECT json_group_array(json_object('name', name, 'amount', amount, 'number', number, 'total', total, 'last', last,
      'where', iif(origin = 'cartão', origin, 'conta'), 'inside', json(iif(last <= (SELECT MAX(month) FROM ahead), 'true', 'false')))
      ORDER BY COALESCE(last, '9999'), amount DESC, name) FROM agreed WHERE k = 1),
  'income', (SELECT json_group_array(json_object('name', name, 'amount', value, 'last_received', json(iif(kind = 'bank' AND amount_cents IS NULL, 'true', 'false'))))
    FROM incomes WHERE active AND value),
  'estimated', (SELECT json_group_array(json_object('name', name, 'amount', value)) FROM bill_value
    WHERE active AND origin = 'conta' AND recurrence = 'mensal' AND estimated AND value),
  'recurring', (SELECT json_group_array(json_object('name', name, 'due_day', due_day, 'value', value, 'seen', seen) ORDER BY id) FROM bill_value
    WHERE active AND origin = 'cartao' AND recurrence = 'mensal'),
  'eventual', (SELECT json_group_array(json_object('name', name, 'value', amount_cents, 'min', min_cents, 'max', max_cents, 'seen', seen, 'marked',
      json((SELECT json_group_array(month ORDER BY month) FROM finance_fixed_bill_months WHERE fixed_bill_id = b.id))) ORDER BY id)
    FROM bill_value b WHERE active AND recurrence = 'eventual')),
'card', (SELECT json_object('total', total, 'count', (SELECT COUNT(*) FROM now WHERE amount_cents > 0),
    'ticket', (SELECT CAST(round(AVG(amount_cents)) AS INTEGER) FROM now WHERE kind = 'purchase'),
    'period', (SELECT json_array(a, b) FROM span WHERE known), 'known_bills', n_prev + 1,
    'parcels', (SELECT parcels FROM split), 'recurring', (SELECT recurring FROM split),
    'variable', (SELECT total - parcels - recurring FROM split),
    'credits', (SELECT COALESCE(-SUM(amount_cents), 0) FROM now WHERE kind = 'credit'),
    'fees', (SELECT COALESCE(SUM(amount_cents), 0) FROM now WHERE kind = 'fee'),
    'payment', (SELECT COALESCE(-SUM(amount_cents), 0) FROM tx WHERE source = 'nubank' AND bill = month AND kind = 'payment'),
    'installments', (SELECT COALESCE(SUM(value), 0) FROM plans), 'avg_prev', (SELECT CAST(round(AVG(total)) AS INTEGER) FROM prev),
    'history', json((SELECT json_group_array(json_object('bill', bill, 'total', total) ORDER BY bill) FROM bills
      WHERE bill = month OR bill IN (SELECT bill FROM prev))),
    'categories', json((SELECT json_group_array(json_object('name', name, 'total', total, 'count', count, 'installments', installments, 'avg_prev', avg_prev)
      ORDER BY total DESC, name) FROM categories)),
    'top', json((SELECT json_group_array(json_object('name', name, 'category', category, 'total', total, 'count', count))
      FROM (SELECT * FROM merchants WHERE total > 0 ORDER BY total DESC, first LIMIT 10))),
    'habits', json((SELECT json_group_array(json_object('name', name, 'count', count, 'avg', avg, 'total', total,
      'count_before', (SELECT purchases FROM before b WHERE b.name = habits.name)) ORDER BY total DESC, name) FROM habits)),
    'subscriptions', json((SELECT json_group_array(json_object('name', name, 'monthly', monthly, 'status', status) ORDER BY monthly DESC, name) FROM subs)),
    'plans', json((SELECT json_group_array(json_object('name', name, 'n', n, 'of', of, 'value', value, 'left', left, 'remaining', left * value, 'ends', ends)
      ORDER BY left * value DESC, date, id) FROM plans)),
    'future', json((SELECT json_group_array(json_object('bill', month, 'total', t) ORDER BY k) FROM
      (SELECT k, month, SUM(value) AS t FROM ahead JOIN plans ON left >= k GROUP BY k))),
    'heavy_day', (SELECT json_object('day', json_extract('["domingo","segunda","terça","quarta","quinta","sexta","sábado"]', '$[' || d || ']'), 'total', t)
      FROM (SELECT strftime('%w', date) AS d, SUM(amount_cents) AS t, MIN(date) AS f FROM now WHERE kind = 'purchase' GROUP BY d ORDER BY t DESC, f LIMIT 1)),
    'biggest', json((SELECT json_group_array(json_object('date', date, 'name', merchant, 'amount', amount_cents)) FROM
      (SELECT * FROM now WHERE kind = 'purchase' ORDER BY amount_cents DESC, date, id LIMIT 5))),
    'before', (SELECT json_object('bill', prev_bill, 'total', (SELECT total FROM prev WHERE n = 1), 'count', SUM(amount_cents > 0),
      'installments', SUM(iif(kind = 'installment', amount_cents, 0)), 'ticket', CAST(round(AVG(amount_cents) FILTER (WHERE kind = 'purchase')) AS INTEGER),
      'categories', json((SELECT json_group_array(json_object('name', name, 'before', before, 'now', now)) FROM cat_change)),
      'rises', json((SELECT json_group_array(json_object('name', name, 'before', b, 'now', n)) FROM (SELECT m.name, b.total AS b, m.total AS n
        FROM merchants m JOIN before b USING (name) WHERE m.total > 0 AND m.total > b.total ORDER BY m.total - b.total DESC, m.name LIMIT 3))),
      'new', json((SELECT json_group_array(json_object('name', name, 'now', total)) FROM (SELECT * FROM merchants WHERE total > 0
        AND name NOT IN (SELECT name FROM before) ORDER BY total DESC, name LIMIT 5))),
      'gone', json((SELECT json_group_array(json_object('name', name, 'before', total)) FROM (SELECT * FROM before WHERE total > 0
        AND name NOT IN (SELECT name FROM merchants WHERE total > 0) ORDER BY total DESC, name LIMIT 5))))
      FROM old WHERE bill = prev_bill HAVING COUNT(*))) FROM sums WHERE month IN (SELECT bill FROM bills)),
'investments', (SELECT json_object('month', m, 'total', SUM(balance_cents), 'prev_month', pm, 'prev_total', (SELECT SUM(balance_cents) FROM positions WHERE month = pm),
    'items', json_group_array(json_object('name', name, 'code', code, 'type', type, 'quantity', quantity, 'balance', balance_cents, 'profit', profit_cents)
      ORDER BY balance_cents DESC, name))
  FROM positions, (SELECT m, (SELECT MAX(month) FROM positions WHERE month < m) AS pm FROM (SELECT MAX(month) AS m FROM positions)) WHERE month = m HAVING COUNT(*)),
'grocery', (SELECT json_object('total', t, 'count', n, 'ticket', CAST(round(t * 1.0 / n) AS INTEGER), 'prev_bill', prev_bill,
    'prev_total', (SELECT total FROM market WHERE bill = prev_bill),
    'avg_prev', (SELECT CAST(round(AVG(total)) AS INTEGER) FROM market WHERE total > 0 HAVING COUNT(*) >= 2),
    'stores', json((SELECT json_group_array(json_object('name', name, 'count', count, 'total', total) ORDER BY total DESC, first)
      FROM merchants WHERE category = 'Mercado & feira' AND total > 0)),
    'receipts', (SELECT json_object('count', count, 'total', total, 'unread', unread,
      'categories', json((SELECT json_group_array(json_object('name', c, 'total', v) ORDER BY v DESC, c) FROM (SELECT category AS c, SUM(items.total) AS v FROM items WHERE inside GROUP BY c))),
      'priciest', json((SELECT json_group_array(json_object('name', name, 'times', times, 'total', total)) FROM (SELECT * FROM products ORDER BY total DESC, first LIMIT 5))),
      'frequent', json((SELECT json_group_array(json_object('name', name, 'times', times, 'total', total)) FROM
        (SELECT * FROM products WHERE times >= 2 ORDER BY times DESC, total DESC, first LIMIT 5))),
      'moves', json((SELECT json_group_array(json_object('name', name, 'from', from_price, 'to', to_price, 'change_pct', change_pct)) FROM moves)))
      FROM receipts WHERE count))
  FROM (SELECT SUM(total) AS t, SUM(count) AS n FROM merchants WHERE category = 'Mercado & feira'), sums WHERE t > 0))
FROM p;

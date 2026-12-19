-- Records categories.json: [{"merchant", "category", "subscription", "by": "ai" or "owner"}]. The choice of the owner is
-- never changed by the agent.
BEGIN IMMEDIATE;
CREATE TEMP TABLE valid (category TEXT PRIMARY KEY);
INSERT INTO valid VALUES ('Restaurantes & delivery'), ('Mercado & feira'), ('Padaria & lanches'), ('Transporte & combustível'), ('Casa & construção'),
  ('Compras online'), ('Saúde & farmácia'), ('Assinaturas & serviços digitais'), ('Telefone & internet'), ('Lazer & jogos'), ('Vestuário & beleza'),
  ('Educação'), ('Trabalho'), ('Viagem'), ('Pets'), ('Presentes'), ('Taxas & juros'), ('Outros');
CREATE TEMP TABLE c AS SELECT value ->> 'merchant' AS merchant, value ->> 'category' AS category, value -> 'subscription' AS sub,
  COALESCE(value ->> 'by', 'ai') AS by FROM json_each(CAST(readfile('categories.json') AS TEXT));
CREATE TEMP TABLE problems AS
SELECT 'no such merchant: ' || COALESCE(merchant, '?') AS what FROM c WHERE merchant IS NULL OR merchant NOT IN (SELECT merchant FROM finance_transactions)
UNION ALL SELECT format('%s: no such category: %s', merchant, category) FROM c WHERE category IS NULL OR category NOT IN (SELECT category FROM valid)
UNION ALL SELECT 'by is ai or owner' FROM c WHERE by NOT IN ('ai', 'owner');
SELECT '- ' || what FROM problems;
CREATE TEMP TABLE gate (problems INTEGER CONSTRAINT not_saved_see_the_list CHECK (problems = 0));
INSERT INTO gate SELECT COUNT(*) FROM problems;
INSERT INTO finance_merchants (merchant, category, is_subscription, source)
SELECT merchant, category, COALESCE(sub = 'true', 0), by FROM c WHERE true
ON CONFLICT (merchant) DO UPDATE SET category = excluded.category, source = excluded.source, updated_at = datetime('now', 'localtime'),
  is_subscription = iif((SELECT sub FROM c WHERE c.merchant = excluded.merchant) IN ('true', 'false'), excluded.is_subscription, is_subscription)
WHERE excluded.source = 'owner' OR finance_merchants.source <> 'owner';
COMMIT;
SELECT format('%s -> %s (%s%s)', merchant, category, source, iif(is_subscription, ', assinatura', '')) FROM finance_merchants WHERE merchant IN (SELECT merchant FROM c);

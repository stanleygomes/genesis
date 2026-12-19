-- Adds the pills of pills.json: [{"topic", "label", "title", "body", "example"}].
-- A title the topic already has is skipped.
BEGIN IMMEDIATE;
CREATE TEMP TABLE new AS
SELECT value ->> 'topic' AS topic, value ->> 'label' AS label, value ->> 'title' AS title,
  value ->> 'body' AS body, value ->> 'example' AS example
FROM json_each(CAST(readfile('pills.json') AS TEXT));
INSERT INTO pills_topics (slug, label, created_at)
SELECT topic, COALESCE(MAX(label), topic), datetime('now', 'localtime')
FROM new GROUP BY topic ON CONFLICT DO NOTHING;
INSERT INTO pills_items (topic, title, body, example, created_at)
SELECT topic, title, body, example, datetime('now', 'localtime') FROM new
WHERE NOT EXISTS (
  SELECT 1 FROM pills_items p WHERE p.topic = new.topic AND p.title = new.title COLLATE NOCASE
)
RETURNING id, topic, title;
COMMIT;

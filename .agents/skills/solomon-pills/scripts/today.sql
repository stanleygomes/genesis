-- The pill of the day. The first call of the day takes one from the queue, rotating the
-- topics. No output: the queue is empty.
BEGIN IMMEDIATE;
UPDATE pills_items
SET status = 'published', day = date('now', 'localtime'),
  published_at = strftime('%Y-%m-%dT%H:%M:%S', 'now', 'localtime')
WHERE NOT EXISTS (SELECT 1 FROM pills_items WHERE day = date('now', 'localtime'))
  AND id = (
    SELECT p.id FROM pills_items p JOIN pills_topics t ON t.slug = p.topic
    WHERE t.active AND p.status = 'pending'
    ORDER BY t.priority DESC,
      (SELECT COALESCE(MAX(published_at), '') FROM pills_items WHERE topic = t.slug),
      t.slug, p.id
    LIMIT 1
  );
COMMIT;
.mode line
SELECT id, topic, title, status, body, example FROM pills_items
WHERE day = date('now', 'localtime');

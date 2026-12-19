-- Records the jobs of jobs.json and prints the new ones that may fit:
-- [{"key": "linkedin:4503904456", "source", "title", "company", "location", "url", "posted_at",
--   "description", "verdict": "match|maybe|skip", "seniority", "area", "workplace",
--   "stack": ["Go"], "reason"}]
-- The same title and company seen in the last 30 days is the same job in another site.
BEGIN IMMEDIATE;
CREATE TEMP TABLE new AS
SELECT value AS j, value ->> 'key' AS key, value ->> 'title' AS title, value ->> 'company' AS company
FROM json_each(CAST(readfile('jobs.json') AS TEXT));
UPDATE career_jobs SET last_seen = datetime('now', 'localtime')
WHERE key IN (SELECT key FROM new);
INSERT INTO career_jobs (key, dedupe, source, title, company, location, url, posted_at,
  description, verdict, seniority, area, workplace, stack, reason)
SELECT key, lower(title || '|' || company), j ->> 'source', title, company, j ->> 'location',
  j ->> 'url', j ->> 'posted_at', j ->> 'description', j ->> 'verdict', j ->> 'seniority',
  j ->> 'area', j ->> 'workplace', j -> 'stack', j ->> 'reason'
FROM new WHERE NOT EXISTS (
  SELECT 1 FROM career_jobs c WHERE c.key = new.key OR (
    c.title = new.title COLLATE NOCASE AND c.company = new.company COLLATE NOCASE
    AND c.last_seen >= datetime('now', 'localtime', '-30 days'))
)
GROUP BY lower(title || '|' || company);
CREATE TEMP TABLE added AS
SELECT * FROM career_jobs WHERE key IN (SELECT key FROM new) AND notified_at IS NULL
  AND NOT skipped AND verdict IN ('match', 'maybe');
UPDATE career_jobs SET notified_at = datetime('now', 'localtime')
WHERE id IN (SELECT id FROM added);
COMMIT;
.mode line
SELECT id, verdict, title, company, location, workplace, seniority, reason, url
FROM added ORDER BY verdict = 'maybe', id;

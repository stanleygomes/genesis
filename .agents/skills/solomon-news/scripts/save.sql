-- Records the digest of a day: news.json {"raw": {"day": ...}, "ai": {...}, "errors": []}.
-- The format is in references/format.md. Saving the same day again replaces it.
INSERT INTO news_days (day, raw, ai, errors, collected_at, summarized_at)
SELECT j ->> '$.raw.day', j -> 'raw', j -> 'ai', COALESCE(j -> 'errors', '[]'),
  strftime('%Y-%m-%dT%H:%M:%SZ', 'now'), strftime('%Y-%m-%dT%H:%M:%SZ', 'now')
FROM (SELECT CAST(readfile('news.json') AS TEXT) AS j) WHERE true
ON CONFLICT (day) DO UPDATE SET raw = excluded.raw, ai = excluded.ai, errors = excluded.errors,
  collected_at = excluded.collected_at, summarized_at = excluded.summarized_at
RETURNING 'saved: ' || day;

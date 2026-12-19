-- Records the study of the next day and advances the plan: study.md and
-- day.json {"day", "ref", "title", "scene", "image", "audio"}.
-- "image" and "audio" are optional: paths relative to media/, with the file already there.
BEGIN IMMEDIATE;
CREATE TEMP TABLE new (
  day INTEGER, j TEXT, study TEXT NOT NULL CHECK (study LIKE '## %## Para meditar%'),
  is_next INTEGER NOT NULL CONSTRAINT not_the_next_day CHECK (is_next)
);
INSERT INTO new
SELECT j ->> 'day', j, trim(CAST(readfile('study.md') AS TEXT), char(10) || ' '),
  (j ->> 'day') - COALESCE((
    SELECT CAST(value AS INTEGER) FROM settings WHERE scope = 'daily_bread' AND key = 'day'
  ), 0) IN (0, 1)
FROM (SELECT CAST(readfile('day.json') AS TEXT) AS j);
INSERT INTO media (kind, path, ref)
SELECT key, value, 'dia:' || day FROM new, json_each(j) WHERE key IN ('image', 'audio')
ON CONFLICT (path) DO NOTHING;
INSERT INTO daily_bread_days
  (day, ref, title, markdown, scene, sent_on, image_media_id, audio_media_id)
SELECT day, j ->> 'ref', j ->> 'title',
  '🍞 **Pão Diário** · ' || strftime('%d/%m/%Y', 'now', 'localtime')
  || printf(char(10, 10) || '📖 **%s**' || char(10) || '*%s*', j ->> 'ref', j ->> 'title')
  || char(10, 10) || study || char(10, 10)
  || printf('*Dia %s de 1.362 · %s%%* · *Soli Deo Gloria*',
    replace(printf('%,d', day), ',', '.'), replace(round(day / 13.62, 1), '.', ',')),
  COALESCE(j ->> 'scene', ''), date('now', 'localtime'),
  (SELECT id FROM media WHERE path = j ->> 'image'),
  (SELECT id FROM media WHERE path = j ->> 'audio')
FROM new WHERE true
ON CONFLICT (day) DO UPDATE SET markdown = excluded.markdown, scene = excluded.scene,
  image_media_id = COALESCE(excluded.image_media_id, image_media_id),
  audio_media_id = COALESCE(excluded.audio_media_id, audio_media_id),
  updated_at = datetime('now', 'localtime');
INSERT INTO daily_bread_log (sent_on, day, ref, channel)
SELECT date('now', 'localtime'), day, j ->> 'ref', 'skill' FROM new;
INSERT INTO settings (scope, key, value) SELECT 'daily_bread', 'day', day FROM new WHERE true
ON CONFLICT (scope, key) DO UPDATE SET value = excluded.value,
  updated_at = datetime('now', 'localtime');
COMMIT;
SELECT markdown FROM daily_bread_days WHERE day = (SELECT day FROM new);

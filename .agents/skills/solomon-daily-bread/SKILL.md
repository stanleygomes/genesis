---
name: solomon-daily-bread
description: Daily Bible study in Portuguese (Pão Diário), reformed protestant, going through the whole Bible in order, one story a day from Genesis to Revelation, with optional narration and illustration. Use when the user asks for the daily bread or Bible study of the day, wants to see an old one, know where they are in the plan, or jump to another day.
compatibility: Requires the sqlite3 command and SOLOMON_DB pointing to the shared database. Narration requires the edge-tts command and internet access.
---

# Pão Diário

The rules of the database are in the `solomon-database` skill. Here, `DB` is
`sqlite3 -bail -cmd '.timeout 30000' "file:${SOLOMON_DB:?}?mode=rw"`. The studies are in `daily_bread_days`.

## Study of the day

1. See where the plan is. If the last study is from today, show its `markdown` and stop.

   ```sql
   SELECT s.value AS last_day, d.ref, d.sent_on FROM settings s
   LEFT JOIN daily_bread_days d ON d.day = s.value WHERE s.scope = 'daily_bread' AND s.key = 'day';
   ```

2. The next day is the last one + 1 (1 if there is none): `grep '^20,' assets/plan.csv` gives the passage and
   the title. The plan has 1362 days.
3. In a temporary folder, write `study.md` as [references/study.md](references/study.md) says, and `day.json`:
   `{"day": 20, "ref": "Gênesis 18:1-15", "title": "...", "scene": "<in English>"}`.
4. Optional, only if the user wants it. The files go to `media/daily_bread/`, next to the database, and their
   paths in `day.json`:
   - **Narration** (`"audio": "daily_bread/audio/dia-0020.mp3"`), free and without a key. Write the study as
     plain text first; it is sent to the voice service of Microsoft Edge:
     `edge-tts --voice pt-BR-AntonioNeural --file study.txt --write-media dia-0020.mp3`
   - **Illustration** (`"image": "daily_bread/img/<date>-dia-0020.png"`), if you have a tool that makes images:
     the style is in the same reference.
5. In that folder, run `DB < <this skill>/scripts/save.sql`. It advances the plan, adds the header and footer,
   and prints the study: show it. By email, use the `solomon-send-email` skill.

To jump, set `value` in `settings` (scope `daily_bread`, key `day`) to the day before the one the user wants.

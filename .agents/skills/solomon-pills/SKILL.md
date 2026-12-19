---
name: solomon-pills
description: One short study text a day (1 to 2 minutes, in Portuguese), from a queue by topic such as MongoDB, Kubernetes, GCP, security or Go, written by the agent when the queue ends. Use when the user asks for the pill or study of the day, says they read or want to skip it, or wants to add, pause or focus a study topic.
compatibility: Requires the sqlite3 command and SOLOMON_DB pointing to the shared database.
---

# Study pills

The rules of the database are in the `solomon-database` skill. Here, `DB` is
`sqlite3 -bail -cmd '.timeout 30000' "file:${SOLOMON_DB:?}?mode=rw"`.

**Pill of the day:** `DB < scripts/today.sql` (the same one all day). Show the text as it is. By email, use the
`solomon-send-email` skill.

**The user read it, or wants another one:**

```sql
UPDATE pills_items SET status = 'done', done_at = datetime('now', 'localtime') WHERE id = 12;
UPDATE pills_items SET status = 'skipped', day = NULL WHERE id = 12;  -- then today.sql again
```

**Topics** are in `pills_topics`: `active` 0 pauses; the highest `priority` comes first. Queue:

```sql
SELECT t.slug, t.active, t.priority, COUNT(p.id) AS queue FROM pills_topics t
LEFT JOIN pills_items p ON p.topic = t.slug AND p.status = 'pending' GROUP BY t.slug;
```

## Write pills

No output from `today.sql` means an empty queue. See the titles the topic already has, write 5 pills to
`pills.json` in a temporary folder, run `DB < <this skill>/scripts/add.sql` there, and then `today.sql`.

```json
[{"topic": "kubernetes", "label": "Kubernetes", "title": "Readiness não é liveness", "body": "...", "example": "..."}]
```

- In Portuguese, for a senior developer: one specific concept per pill, straight to the point.
- `body`: 1 or 2 short paragraphs, simple Markdown. `example` (optional): a piece of code, a command or a
  real case. `topic` in lowercase, with `_` for spaces.
- Check versions and commands you are not sure of in the official docs, or leave them out.

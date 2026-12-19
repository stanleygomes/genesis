---
name: solomon-pills
description: One short study text a day (1 to 2 minutes, in Portuguese), from a queue by topic such as MongoDB, Kubernetes, GCP, security or Go, written by the agent when the queue ends. Use when the user asks for the pill or study of the day, says they read or want to skip it, or wants to add, pause or focus a study topic.
compatibility: Requires Python 3.11+ and SOLOMON_DB pointing to the shared database.
---

# Study pills

Run from the folder of this skill. The history lives in one shared SQLite database, in `SOLOMON_DB`. If it is missing, this is not the
machine that keeps it: **do not create another one**, tell the user.

```bash
python3 scripts/pills.py today          # the pill of the day (the same one all day)
python3 scripts/pills.py done           # the user read it
python3 scripts/pills.py skip           # discards it; today then gives another
python3 scripts/pills.py status         # topics and queue
python3 scripts/pills.py focus go       # also: pause, resume
```

`today` rotates the active topics; one with focus comes first. Show the text as it is. By email, use
the `solomon-send-email` skill.

## Write pills

When `today` exits with 3, the queue is empty: it prints the topic and the titles already used. Write
5 pills and run `today` again. For a new topic, do the same with `add <topic> --label "<Name>"`.

```bash
python3 scripts/pills.py add kubernetes <<'JSON'
[{"title": "Readiness não é liveness", "body": "Texto em Markdown.", "example": "kubectl ..."}]
JSON
```

- In Portuguese, for a senior developer: one specific concept per pill, straight to the point.
- `body`: 1 or 2 short paragraphs, simple Markdown, no HTML. `example` (optional): a short piece
  of code, a command or a real case.
- Do not repeat a subject of the list. Check versions and commands you are not sure of in the official
  docs, or leave them out.

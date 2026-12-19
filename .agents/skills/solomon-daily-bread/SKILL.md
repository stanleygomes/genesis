---
name: solomon-daily-bread
description: Daily Bible study in Portuguese (Pão Diário), reformed protestant, going through the whole Bible in order, one story a day from Genesis to Revelation, with optional narration and illustration. Use when the user asks for the daily bread or Bible study of the day, wants to see an old one, know where they are in the plan, or jump to another day.
compatibility: Requires Python 3.11+ and SOLOMON_DB pointing to the shared database. Narration requires uv and internet access.
---

# Pão Diário

Run from the folder of this skill. The history lives in one shared SQLite database, in `SOLOMON_DB`. If it is missing, this is not the
machine that keeps it: **do not create another one**, tell the user.

## Study of the day

1. `python3 scripts/bread.py next` gives the day and the passage. If today is done, show it and stop.
2. Write the study as [references/study.md](references/study.md) says, in a temporary file.
3. Optional, only if the user wants it:
   - **Narration**, free and without a key. Write the study as plain text (no Markdown) first; the text
     is sent to the voice service of Microsoft Edge:
     `uvx edge-tts --voice pt-BR-AntonioNeural --file study.txt --write-media study.mp3`
   - **Illustration**, if you have a tool that makes images: the style is in the same reference.
4. Record: `python3 scripts/bread.py save <day> study.md --scene "<scene>" [--audio F] [--image F]`.
   This advances the plan, so do it only with the study ready.
5. Show the study. By email, use the `solomon-send-email` skill.

## Other commands

```bash
python3 scripts/bread.py show [day]     # a saved study (default: the last)
python3 scripts/bread.py goto 120       # the next one becomes day 120
python3 scripts/bread.py check-plan     # after a change in assets/plan.csv
```

`assets/plan.csv`: line N is day N. A new line in the middle moves all the following days.

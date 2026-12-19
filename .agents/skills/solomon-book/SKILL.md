---
name: solomon-book
description: Reads a book (EPUB) for the user in daily parts and writes a 5 minute summary in Portuguese of each one, from the real text, linked to what was already read. Use when the user asks for the book part or summary of the day, wants to add, pause or resume a book, see the progress, or read an old summary.
compatibility: Requires Python 3.11+ and SOLOMON_DB pointing to the shared database.
---

# Book in daily summaries

Run from the folder of this skill. The history lives in one shared SQLite database, in `SOLOMON_DB`. If it is missing, this is not the
machine that keeps it: **do not create another one**, tell the user.
The EPUB files stay in `media/book/epub/` next to it.

## Part of the day

1. `python3 scripts/book.py next` prints the gists of the previous days and the full text of the next
   part. It can be long (up to about 11 thousand words): read all of it.
2. Write the summary as [references/summary.md](references/summary.md) says, in a temporary file.
3. Record it and show it: `python3 scripts/book.py save <day> <file> --gist "<idea of the day>"`.
   By email, use the `solomon-send-email` skill.

One part a day; `next --force` gives another only if the user asks. If you did not read the text, do
not write a summary.

## Other commands

```bash
python3 scripts/book.py plan                     # books, days and progress
python3 scripts/book.py show 12                  # an old summary
python3 scripts/book.py add book.epub [--title "..."] [--min-words 2500]
python3 scripts/book.py status PAUSED            # or ACTIVE, DONE; --book N chooses the book
```

The book is copyrighted: never publish the EPUB or long pieces of its text.

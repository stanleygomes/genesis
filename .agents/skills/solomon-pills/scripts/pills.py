"""One short study text (pill) a day, from a queue by topic. See ../SKILL.md."""

import argparse
import json
import os
import re
import sqlite3
import sys
import unicodedata
from datetime import date, datetime
from pathlib import Path

SCHEMA = """
CREATE TABLE IF NOT EXISTS pills_topics (
  slug TEXT PRIMARY KEY, label TEXT NOT NULL, active INTEGER NOT NULL DEFAULT 1,
  priority INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS pills_items (
  id INTEGER PRIMARY KEY AUTOINCREMENT, topic TEXT NOT NULL, title TEXT NOT NULL,
  body TEXT NOT NULL, example TEXT, source_key TEXT UNIQUE,
  status TEXT NOT NULL DEFAULT 'pending', day TEXT UNIQUE, published_at TEXT,
  done_at TEXT, created_at TEXT NOT NULL
);
"""


def connect() -> sqlite3.Connection:
  """The shared database. Never created here: a wrong path would split the history."""
  path = Path(os.getenv("SOLOMON_DB") or "").expanduser()
  if not path.is_file():
    raise SystemExit("SOLOMON_DB must point to the shared database file")
  con = sqlite3.connect(path, timeout=30)
  con.row_factory = sqlite3.Row
  con.executescript(SCHEMA)
  return con


def now() -> str:
  return datetime.now().astimezone().isoformat(timespec="seconds")


def slugify(text: str) -> str:
  plain = unicodedata.normalize("NFKD", text).encode("ascii", "ignore").decode()
  return re.sub(r"[^a-z0-9]+", "_", plain.lower()).strip("_")


def current(con: sqlite3.Connection) -> sqlite3.Row | None:
  return con.execute(
    "SELECT * FROM pills_items WHERE day IS NOT NULL ORDER BY day DESC LIMIT 1"
  ).fetchone()


def show(pill: sqlite3.Row) -> None:
  print(f"[{pill['topic']}] {pill['title']} ({pill['day']}, {pill['status']})")
  print(f"\n{pill['body']}")
  if pill["example"]:
    print(f"\n{pill['example']}")


def choose(con: sqlite3.Connection) -> sqlite3.Row | str:
  """Pending pill of the next topic, or the slug of the topic that needs more."""
  topics = con.execute(
    "SELECT t.slug FROM pills_topics t LEFT JOIN pills_items p"
    " ON p.topic = t.slug AND p.published_at IS NOT NULL WHERE t.active = 1"
    " GROUP BY t.slug"
    " ORDER BY t.priority DESC, COALESCE(MAX(p.published_at), ''), t.slug"
  ).fetchall()
  if not topics:
    raise SystemExit("no active topic: create one with add")
  for topic in topics:
    if pill := con.execute(
      "SELECT * FROM pills_items WHERE topic = ? AND status = 'pending'"
      " ORDER BY id LIMIT 1",
      (topic["slug"],),
    ).fetchone():
      return pill
  return topics[0]["slug"]


def today(con: sqlite3.Connection, _: argparse.Namespace) -> int:
  day = date.today().isoformat()
  pill = con.execute("SELECT * FROM pills_items WHERE day = ?", (day,)).fetchone()
  if not pill:
    chosen = choose(con)
    if isinstance(chosen, str):
      print(f"queue empty: write pills for the topic {chosen}. Titles already used:")
      titles = "SELECT title FROM pills_items WHERE topic = ? ORDER BY id DESC LIMIT 60"
      for row in con.execute(titles, (chosen,)):
        print(f"- {row['title']}")
      return 3
    con.execute(
      "UPDATE pills_items SET status = 'published', day = ?, published_at = ?"
      " WHERE id = ?",
      (day, now(), chosen["id"]),
    )
    pill = current(con)
  show(pill)
  return 0


def add(con: sqlite3.Connection, args: argparse.Namespace) -> int:
  slug = slugify(args.topic)
  try:
    pills = [
      (p["title"].strip(), p["body"].strip(), (p.get("example") or "").strip() or None)
      for p in json.load(sys.stdin)
    ]
  except (AttributeError, KeyError, TypeError, ValueError) as error:
    raise SystemExit(f"invalid pills: {error!r}") from error
  if not slug or not all(title and body for title, body, _ in pills):
    raise SystemExit("topic, title and body cannot be empty")
  con.execute(
    "INSERT INTO pills_topics (slug, label, created_at) VALUES (?, ?, ?)"
    " ON CONFLICT (slug) DO NOTHING",
    (slug, args.label or args.topic, now()),
  )
  sql = "SELECT title FROM pills_items WHERE topic = ?"
  used = {slugify(row["title"]) for row in con.execute(sql, (slug,))}
  added = 0
  for title, body, example in pills:
    if slugify(title) in used:
      print(f"repeated, skipped: {title}")
      continue
    used.add(slugify(title))
    con.execute(
      "INSERT INTO pills_items (topic, title, body, example, created_at)"
      " VALUES (?, ?, ?, ?, ?)",
      (slug, title, body, example, now()),
    )
    added += 1
  print(f"{slug}: {added} pills added")
  return 0


def mark(con: sqlite3.Connection, args: argparse.Namespace) -> int:
  pill = current(con)
  if not pill:
    raise SystemExit("no pill published yet")
  if args.command == "done":
    sql = "UPDATE pills_items SET status = 'done', done_at = ? WHERE id = ?"
    con.execute(sql, (now(), pill["id"]))
  else:
    sql = "UPDATE pills_items SET status = 'skipped', day = NULL WHERE id = ?"
    con.execute(sql, (pill["id"],))
  print(f"{args.command}: {pill['title']}")
  return 0


def topic(con: sqlite3.Connection, args: argparse.Namespace) -> int:
  change = {
    "pause": "active = 0",
    "resume": "active = 1",
    "focus": "active = 1,"
    " priority = (SELECT COALESCE(MAX(priority), 0) + 1 FROM pills_topics)",
  }[args.command]
  slug = slugify(args.topic)
  # `change` comes from the dict above, never from outside
  if not con.execute(
    f"UPDATE pills_topics SET {change} WHERE slug = ?", (slug,)
  ).rowcount:
    raise SystemExit(f"topic not found: {slug}")
  print(f"{args.command}: {slug}")
  return 0


def status(con: sqlite3.Connection, _: argparse.Namespace) -> int:
  for row in con.execute(
    "SELECT t.*, COALESCE(SUM(p.status = 'pending'), 0) AS pending,"
    " COALESCE(SUM(p.status = 'done'), 0) AS done"
    " FROM pills_topics t LEFT JOIN pills_items p ON p.topic = t.slug"
    " GROUP BY t.slug ORDER BY t.active DESC, t.priority DESC, t.slug"
  ):
    state = "active" if row["active"] else "paused"
    print(f"{row['slug']}: {state}, {row['pending']} in the queue, {row['done']} read")
  return 0


def main() -> int:
  parser = argparse.ArgumentParser(description="One study pill a day")
  commands = parser.add_subparsers(dest="command", required=True)
  commands.add_parser("today", help="shows the pill of the day").set_defaults(run=today)
  command = commands.add_parser("add", help="adds pills to a topic (JSON on stdin)")
  command.add_argument("topic")
  command.add_argument("--label", help="name of a new topic")
  command.set_defaults(run=add)
  commands.add_parser("done", help="the current one was read").set_defaults(run=mark)
  commands.add_parser("skip", help="discards the current one").set_defaults(run=mark)
  for name in ("pause", "resume", "focus"):
    command = commands.add_parser(name, help=f"{name} a topic")
    command.add_argument("topic")
    command.set_defaults(run=topic)
  commands.add_parser("status", help="topics and queue").set_defaults(run=status)
  args = parser.parse_args()
  with connect() as con:
    return args.run(con, args)


if __name__ == "__main__":
  sys.exit(main())

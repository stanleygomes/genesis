"""The whole Bible in order, one story a day: the plan, the progress and the studies.

See ../SKILL.md.
"""

import argparse
import csv
import hashlib
import json
import mimetypes
import os
import shutil
import sqlite3
import sys
from datetime import date
from pathlib import Path

ASSETS = Path(__file__).resolve().parents[1] / "assets"
FOLDERS = {"image": "img", "audio": "audio"}
SCHEMA = """
CREATE TABLE IF NOT EXISTS settings (
  scope TEXT NOT NULL, key TEXT NOT NULL, value TEXT,
  updated_at TEXT NOT NULL DEFAULT (datetime('now', 'localtime')),
  PRIMARY KEY (scope, key)
);
CREATE TABLE IF NOT EXISTS media (
  id INTEGER PRIMARY KEY, kind TEXT NOT NULL, path TEXT NOT NULL UNIQUE, sha256 TEXT,
  mime TEXT, bytes INTEGER, ref TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now', 'localtime'))
);
CREATE TABLE IF NOT EXISTS daily_bread_log (
  id INTEGER PRIMARY KEY, sent_on TEXT NOT NULL, day INTEGER NOT NULL,
  ref TEXT NOT NULL, channel TEXT NOT NULL,
  created_at TEXT NOT NULL DEFAULT (datetime('now', 'localtime'))
);
CREATE TABLE IF NOT EXISTS daily_bread_days (
  day INTEGER PRIMARY KEY, ref TEXT NOT NULL, title TEXT NOT NULL,
  markdown TEXT NOT NULL, scene TEXT NOT NULL DEFAULT '', sent_on TEXT,
  image_media_id INTEGER REFERENCES media (id),
  audio_media_id INTEGER REFERENCES media (id),
  source TEXT NOT NULL DEFAULT 'agent',
  created_at TEXT NOT NULL DEFAULT (datetime('now', 'localtime')),
  updated_at TEXT NOT NULL DEFAULT (datetime('now', 'localtime'))
);
"""


def database() -> Path:
  """The shared database. Never created here: a wrong path would split the history."""
  path = Path(os.getenv("SOLOMON_DB") or "").expanduser()
  if not path.is_file():
    raise SystemExit("SOLOMON_DB must point to the shared database file")
  return path.resolve()


def connect() -> sqlite3.Connection:
  con = sqlite3.connect(database(), timeout=30)
  con.row_factory = sqlite3.Row
  con.executescript(SCHEMA)
  return con


# ---------- plan ----------


def verses() -> dict[str, list[int]]:
  """Verses of each chapter of each book (Almeida)."""
  return json.loads((ASSETS / "verses.json").read_text("utf-8"))


def load_plan() -> list[dict]:
  with (ASSETS / "plan.csv").open(encoding="utf-8", newline="") as file:
    rows = list(csv.DictReader(file))
  counts = verses()
  for day, row in enumerate(rows, 1):
    start, end = (tuple(map(int, row[key].split(":"))) for key in ("inicio", "fim"))
    row |= {"day": day, "start": start, "end": end}
    row["ref"] = reference(row["livro"], start, end, counts[row["livro"]])
  return rows


def reference(book: str, start: tuple, end: tuple, counts: list[int]) -> str:
  """Gênesis 3 | Rute 1–2 | Gênesis 1:1–2:3 | Gênesis 2:4-25."""
  (first, verse), (last, final) = start, end
  if verse == 1 and final == counts[last - 1]:
    return f"{book} {first}" if first == last else f"{book} {first}–{last}"
  if first == last:
    return f"{book} {first}:{verse}-{final}"
  return f"{book} {first}:{verse}–{last}:{final}"


def check(_: sqlite3.Connection | None, __: argparse.Namespace) -> None:
  """Every verse of the Bible, in order, only once."""
  every = [
    (book, chapter, verse)
    for book, chapters in verses().items()
    for chapter, total in enumerate(chapters, 1)
    for verse in range(1, total + 1)
  ]
  place = {verse: index for index, verse in enumerate(every)}
  expected = 0
  for row in load_plan():
    start, end = (place.get((row["livro"], *row[key])) for key in ("start", "end"))
    if start != expected or end is None or end < start:
      raise SystemExit(
        f"day {row['day']}: expected {every[expected]}, got {row['ref']}"
      )
    expected = end + 1
  if expected != len(every):
    raise SystemExit(f"the plan ends before {every[expected]}")
  print(f"plan ok: {len(every)} verses")


# ---------- progress ----------


def last_day(con: sqlite3.Connection) -> int:
  row = con.execute(
    "SELECT value FROM settings WHERE scope = 'daily_bread' AND key = 'day'"
  ).fetchone()
  return int(row["value"]) if row else 0


def set_last_day(con: sqlite3.Connection, day: int) -> None:
  con.execute(
    "INSERT INTO settings (scope, key, value) VALUES ('daily_bread', 'day', ?)"
    " ON CONFLICT (scope, key) DO UPDATE SET value = excluded.value,"
    " updated_at = datetime('now', 'localtime')",
    (str(day),),
  )


def following(con: sqlite3.Connection, _: argparse.Namespace) -> None:
  plan, last = load_plan(), last_day(con)
  if con.execute(
    "SELECT 1 FROM daily_bread_log WHERE sent_on = ? AND day = ?",
    (date.today().isoformat(), last),
  ).fetchone():
    print(f"today is done: day {last}, {plan[last - 1]['ref']} (see it with show)")
    return
  if last >= len(plan):
    print("the plan is finished")
    return
  row = plan[last]
  print(f"day {row['day']} of {len(plan)}: {row['ref']}, {row['titulo']}")
  if last:
    print(f"previous: {plan[last - 1]['ref']}, {plan[last - 1]['titulo']}")


def keep(con: sqlite3.Connection, file: Path, kind: str, day: int) -> int:
  """Copies the file next to the database and registers it in the `media` index."""
  media = database().parent / "media"
  prefix = f"{date.today()}-" if kind == "image" else ""
  name = f"{prefix}dia-{day:04d}{file.suffix.lower()}"
  copy = media / "daily_bread" / FOLDERS[kind] / name
  copy.parent.mkdir(parents=True, exist_ok=True)
  shutil.copyfile(file, copy)
  data = copy.read_bytes()
  return con.execute(
    "INSERT INTO media (kind, path, sha256, mime, bytes, ref)"
    " VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT (path) DO UPDATE SET"
    " sha256 = excluded.sha256, bytes = excluded.bytes RETURNING id",
    (
      kind,
      copy.relative_to(media).as_posix(),
      hashlib.sha256(data).hexdigest(),
      mimetypes.guess_type(name)[0],
      len(data),
      f"dia:{day}",
    ),
  ).fetchone()[0]


def save(con: sqlite3.Connection, args: argparse.Namespace) -> None:
  plan, last = load_plan(), last_day(con)
  if args.day not in (last, last + 1) or not 1 <= args.day <= len(plan):
    raise SystemExit(f"the next day is {last + 1}: use goto to jump")
  study = args.study.read_text("utf-8").strip()
  if not study.startswith("## ") or "## Para meditar" not in study:
    raise SystemExit("the study must have the sections of references/study.md")
  row, today = plan[args.day - 1], date.today()
  share = f"{args.day / len(plan) * 100:.1f}%".replace(".", ",")
  total = f"{len(plan):,}".replace(",", ".")
  markdown = (
    f"🍞 **Pão Diário** · {today:%d/%m/%Y}\n\n📖 **{row['ref']}**\n*{row['titulo']}*"
    f"\n\n{study}\n\n*Dia {args.day} de {total} · {share}* · *Soli Deo Gloria*"
  )
  image = keep(con, args.image, "image", args.day) if args.image else None
  audio = keep(con, args.audio, "audio", args.day) if args.audio else None
  con.execute(
    "INSERT INTO daily_bread_days (day, ref, title, markdown, scene, sent_on,"
    " image_media_id, audio_media_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?)"
    " ON CONFLICT (day) DO UPDATE SET markdown = excluded.markdown,"
    " scene = excluded.scene, sent_on = COALESCE(sent_on, excluded.sent_on),"
    " image_media_id = COALESCE(excluded.image_media_id, image_media_id),"
    " audio_media_id = COALESCE(excluded.audio_media_id, audio_media_id),"
    " updated_at = datetime('now', 'localtime')",
    (args.day, row["ref"], row["titulo"], markdown, args.scene, str(today), image)
    + (audio,),
  )
  con.execute(
    "INSERT INTO daily_bread_log (sent_on, day, ref, channel)"
    " VALUES (?, ?, ?, 'skill')",
    (str(today), args.day, row["ref"]),
  )
  set_last_day(con, args.day)
  print(f"saved: day {args.day}, {row['ref']}")


def show(con: sqlite3.Connection, args: argparse.Namespace) -> None:
  row = con.execute(
    "SELECT markdown FROM daily_bread_days WHERE day = ?",
    (args.day or last_day(con),),
  ).fetchone()
  print(row["markdown"] if row else "no study for this day")


def goto(con: sqlite3.Connection, args: argparse.Namespace) -> None:
  plan = load_plan()
  if not 1 <= args.day <= len(plan):
    raise SystemExit(f"choose a day from 1 to {len(plan)}")
  set_last_day(con, args.day - 1)
  print(f"next: day {args.day}, {plan[args.day - 1]['ref']}")


def main() -> int:
  parser = argparse.ArgumentParser(description="The Bible in order, one story a day")
  commands = parser.add_subparsers(required=True)
  commands.add_parser("next", help="the story of the day").set_defaults(run=following)
  command = commands.add_parser("save", help="records the study and advances")
  command.add_argument("day", type=int)
  command.add_argument("study", type=Path, help="Markdown file")
  command.add_argument("--scene", default="", help="the main scene, in English")
  command.add_argument("--image", type=Path)
  command.add_argument("--audio", type=Path)
  command.set_defaults(run=save)
  command = commands.add_parser("show", help="a saved study (default: the last)")
  command.add_argument("day", type=int, nargs="?")
  command.set_defaults(run=show)
  command = commands.add_parser("goto", help="changes the next day")
  command.add_argument("day", type=int)
  command.set_defaults(run=goto)
  commands.add_parser("check-plan", help="validates plan.csv").set_defaults(run=check)
  args = parser.parse_args()
  if args.run is check:
    check(None, args)
    return 0
  with connect() as con:
    args.run(con, args)
  return 0


if __name__ == "__main__":
  sys.exit(main())

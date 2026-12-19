"""Supermarket receipts in SQLite: checks the numbers before saving, then answers queries.

add [PHOTO]   saves one receipt; the JSON comes from stdin
query SQL     runs a read-only query and prints one row per line
"""

import argparse
import hashlib
import json
import mimetypes
import os
import re
import shutil
import sqlite3
import sys
import unicodedata
from datetime import date, timedelta
from pathlib import Path

TOLERANCE = 2  # cents: the receipt rounds each line

SCHEMA = """
CREATE TABLE IF NOT EXISTS grocery_receipts (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  store TEXT NOT NULL,
  date TEXT NOT NULL,
  total_cents INTEGER NOT NULL,
  raw_json TEXT,
  image_path TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now', 'localtime'))
);
CREATE TABLE IF NOT EXISTS grocery_receipt_items (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  receipt_id INTEGER NOT NULL REFERENCES grocery_receipts(id) ON DELETE CASCADE,
  product_name TEXT NOT NULL,
  normalized_name TEXT NOT NULL,
  quantity REAL NOT NULL DEFAULT 1.0,
  unit_price_cents INTEGER NOT NULL,
  total_cents INTEGER NOT NULL,
  ean_code TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now', 'localtime'))
);
CREATE INDEX IF NOT EXISTS idx_grocery_items_norm
  ON grocery_receipt_items(normalized_name);
CREATE INDEX IF NOT EXISTS idx_grocery_receipts_date ON grocery_receipts(date);
CREATE TABLE IF NOT EXISTS media (
  id INTEGER PRIMARY KEY, kind TEXT NOT NULL, path TEXT NOT NULL UNIQUE, sha256 TEXT,
  mime TEXT, bytes INTEGER, ref TEXT,
  created_at TEXT NOT NULL DEFAULT (datetime('now', 'localtime'))
);
"""


def database() -> Path:
  """The shared database. Never created here: a wrong path would split the history."""
  path = Path(os.getenv("SOLOMON_DB") or "").expanduser()
  if not path.is_file():
    raise SystemExit("SOLOMON_DB must point to the shared database file")
  return path.resolve()


def normalize(text: str) -> str:
  """Lowercase, no accents, no punctuation: what the searches compare."""
  plain = unicodedata.normalize("NFKD", text).encode("ascii", "ignore").decode()
  return " ".join(re.sub(r"[^a-z0-9]+", " ", plain.lower()).split())


def cents(value) -> int:
  return round(float(value) * 100)


def problems(receipt: dict) -> list[str]:
  """Everything that does not add up, so the photo can be read again."""
  found = []
  day, today = date.fromisoformat(receipt["date"]), date.today()
  if not today - timedelta(days=366) <= day <= today:
    found.append(f"date {day}: in the future or more than 1 year old")
  total = 0
  for n, item in enumerate(receipt["items"], 1):
    line = cents(item["total"])
    expected = cents(float(item["quantity"]) * float(item["unit_price"]))
    total += line
    if abs(expected - line) > TOLERANCE:
      found.append(
        f"item {n} ({item['name']}): quantity x price = {expected / 100:.2f}, "
        f"line says {line / 100:.2f}"
      )
  total -= cents(receipt.get("discount") or 0)
  if total != cents(receipt["total"]):
    found.append(
      f"items minus discount = {total / 100:.2f}, "
      f"receipt says {cents(receipt['total']) / 100:.2f}"
    )
  return found


def keep_photo(con: sqlite3.Connection, photo: Path, name: str, receipt_id: int):
  """Copies the photo next to the database and registers it in the `media` index."""
  root = database().parent
  copy = root / "media/grocery/receipts" / name
  copy.parent.mkdir(parents=True, exist_ok=True)
  shutil.copyfile(photo, copy)
  copy.chmod(0o600)
  data = copy.read_bytes()
  con.execute(
    "INSERT INTO media (kind, path, sha256, mime, bytes, ref)"
    " VALUES ('receipt', ?, ?, ?, ?, ?)",
    (
      copy.relative_to(root / "media").as_posix(),
      hashlib.sha256(data).hexdigest(),
      mimetypes.guess_type(name)[0],
      len(data),
      f"receipt:{receipt_id}",
    ),
  )
  con.execute(
    "UPDATE grocery_receipts SET image_path = ? WHERE id = ?",
    (copy.relative_to(root.parent).as_posix(), receipt_id),
  )


def save(con: sqlite3.Connection, receipt: dict, photo: Path | None) -> int:
  row = (receipt["store"].strip(), receipt["date"], cents(receipt["total"]))
  raw = json.dumps(receipt, ensure_ascii=False)
  receipt_id = con.execute(
    "INSERT INTO grocery_receipts (store, date, total_cents, raw_json)"
    " VALUES (?, ?, ?, ?)",
    (*row, raw),
  ).lastrowid
  con.executemany(
    "INSERT INTO grocery_receipt_items (receipt_id, product_name, normalized_name,"
    " quantity, unit_price_cents, total_cents, ean_code) VALUES (?, ?, ?, ?, ?, ?, ?)",
    [
      (
        receipt_id,
        item["name"],
        normalize(item["name"]),
        float(item["quantity"]),
        cents(item["unit_price"]),
        cents(item["total"]),
        item.get("ean"),
      )
      for item in receipt["items"]
    ],
  )
  if photo:
    name = f"{receipt['date']}-{receipt_id}{photo.suffix.lower()}"
    keep_photo(con, photo, name, receipt_id)
  return receipt_id


def add(args: argparse.Namespace) -> int:
  if args.photo and not args.photo.is_file():
    print(f"photo not found: {args.photo}", file=sys.stderr)
    return 2
  try:
    receipt = json.load(sys.stdin)
    found = problems(receipt)
    if not receipt["store"].strip() or not receipt["items"]:
      raise ValueError("store and items cannot be empty")
  except (KeyError, TypeError, ValueError, AttributeError) as error:
    print(f"invalid receipt: {error!r}", file=sys.stderr)
    return 2
  if found and not args.accept:
    print("not saved, read the photo again:", *found, sep="\n- ", file=sys.stderr)
    return 2
  con = sqlite3.connect(database(), timeout=30)
  con.executescript(SCHEMA)
  same = con.execute(
    "SELECT id, store FROM grocery_receipts WHERE date = ? AND total_cents = ?",
    (receipt["date"], cents(receipt["total"])),
  ).fetchone()
  if same and not args.again:
    print(f"not saved, already there as #{same[0]} ({same[1]})", file=sys.stderr)
    return 2
  with con:
    receipt_id = save(con, receipt, args.photo)
  print(f"saved: #{receipt_id}, {len(receipt['items'])} items")
  return 0


def query(args: argparse.Namespace) -> int:
  con = sqlite3.connect(f"{database().as_uri()}?mode=ro", uri=True)
  try:
    cursor = con.execute(args.sql)
  except sqlite3.Error as error:
    print(f"query failed: {error}", file=sys.stderr)
    return 2
  print(*(column[0] for column in cursor.description or []), sep=" | ")
  for row in cursor:
    print(*row, sep=" | ")
  return 0


def main() -> int:
  parser = argparse.ArgumentParser(description="Supermarket receipts")
  commands = parser.add_subparsers(required=True)
  command = commands.add_parser("add", help="saves a receipt (JSON on stdin)")
  command.add_argument("photo", nargs="?", type=Path)
  command.add_argument(
    "--accept", action="store_true", help="save even if it does not add up"
  )
  command.add_argument(
    "--again", action="store_true", help="save even with the same date and total"
  )
  command.set_defaults(run=add)
  command = commands.add_parser("query", help="read-only SQL")
  command.add_argument("sql")
  command.set_defaults(run=query)
  args = parser.parse_args()
  return args.run(args)


if __name__ == "__main__":
  sys.exit(main())

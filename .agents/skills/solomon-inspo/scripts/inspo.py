# /// script
# requires-python = ">=3.11"
# dependencies = ["httpx>=0.28", "jinja2>=3.1", "pillow>=11"]
# ///
"""Newest Instagram posts of a list of profiles: database + email. See ../SKILL.md."""

import argparse
import base64
import hashlib
import io
import json
import os
import sqlite3
import subprocess
import sys
import tempfile
from datetime import UTC, datetime, timedelta
from pathlib import Path

import httpx
from jinja2 import Environment, FileSystemLoader
from PIL import Image

ASSETS = Path(__file__).resolve().parents[1] / "assets"
PROFILES = Path("~/.config/inspo/profiles.txt").expanduser()
ACTOR = "https://api.apify.com/v2/acts/apify~instagram-post-scraper"
FIRST_DAYS = 7  # no run yet: only the last week
MAX_PHOTOS = 10  # per post
KEEP_WIDTH = 1080  # photo of the history
EMAIL_WIDTH = 640  # the iPhone Mail shows no photo when the email is heavy
TABLES = """
CREATE TABLE IF NOT EXISTS inspo_posts (
  id TEXT PRIMARY KEY, username TEXT NOT NULL, full_name TEXT, shortcode TEXT NOT NULL,
  url TEXT NOT NULL, type TEXT, taken_at TEXT NOT NULL, caption TEXT, likes INTEGER,
  comments INTEGER, images TEXT NOT NULL, width INTEGER, height INTEGER,
  collected_at TEXT NOT NULL, sent_at TEXT
);
CREATE TABLE IF NOT EXISTS inspo_runs (
  id INTEGER PRIMARY KEY, started_at TEXT NOT NULL, since TEXT NOT NULL,
  profiles INTEGER NOT NULL, posts INTEGER, cost_usd REAL, status TEXT NOT NULL
);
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


def now() -> str:
  return datetime.now(UTC).isoformat(timespec="seconds")


def connect() -> sqlite3.Connection:
  con = sqlite3.connect(database(), timeout=30)
  con.row_factory = sqlite3.Row
  con.executescript(TABLES)
  return con


def photo_file(image: str) -> Path:
  return database().parent / "media/inspo/photos" / Path(image).name


# ---------- collect ----------


def profiles() -> list[str]:
  lines = PROFILES.read_text("utf-8").splitlines() if PROFILES.is_file() else []
  names = [line.strip().lstrip("@").lower() for line in lines]
  return [name for name in names if name and not name.startswith("#")]


def since(con: sqlite3.Connection) -> datetime:
  sql = "SELECT max(started_at) FROM inspo_runs WHERE status = 'ok'"
  if last := con.execute(sql).fetchone()[0]:
    return datetime.fromisoformat(last)
  return datetime.now(UTC) - timedelta(days=FIRST_DAYS)


def fetch(usernames: list[str], newer_than: datetime) -> list[dict]:
  """One paid run for all profiles: only the newest post of each one."""
  response = httpx.post(
    f"{ACTOR}/run-sync-get-dataset-items",
    headers={"Authorization": f"Bearer {os.environ['INSPO_APIFY_TOKEN'].strip()}"},
    json={
      "username": usernames,
      "resultsLimit": 1,
      "skipPinnedPosts": True,
      "onlyPostsNewerThan": newer_than.strftime("%Y-%m-%dT%H:%M:%SZ"),
    },
    timeout=330,
  )
  response.raise_for_status()
  return response.json()


def profile_of(item: dict) -> str:
  return (item.get("inputUrl") or "").rstrip("/").split("/")[-1].lower()


def parse(item: dict, newer_than: datetime) -> dict | None:
  """Item of Apify -> row of inspo_posts. None: error, pinned or old."""
  if item.get("error") or not item.get("id") or item.get("isPinned"):
    return None
  taken = datetime.fromisoformat(item["timestamp"])
  if taken <= newer_than:
    return None
  owner = (item.get("ownerUsername") or "").lower()
  # in a collab the owner may be the other profile: keep the one of the list
  username = profile_of(item) or owner
  return {
    "id": str(item["id"]),
    "username": username,
    "full_name": item.get("ownerFullName") if username == owner else f"com @{owner}",
    "shortcode": item["shortCode"],
    "url": item.get("url") or f"https://www.instagram.com/p/{item['shortCode']}/",
    "type": item.get("type") or "Image",
    "taken_at": taken.isoformat(timespec="seconds"),
    "caption": (item.get("caption") or "").strip(),
    "likes": max(int(item.get("likesCount") or 0), 0),
    "comments": max(int(item.get("commentsCount") or 0), 0),
  }


def shrink(photo: Image.Image, width: int, quality: int) -> bytes:
  small = photo.convert("RGB")
  small.thumbnail((width, width * 2))
  out = io.BytesIO()
  small.save(out, "JPEG", quality=quality, optimize=True)
  return out.getvalue()


def save_photo(con: sqlite3.Connection, url: str, name: str, ref: str) -> str:
  """Keeps the photo: the links of Instagram expire in days."""
  response = httpx.get(url, timeout=60, follow_redirects=True)
  response.raise_for_status()
  file = photo_file(name)
  file.parent.mkdir(parents=True, exist_ok=True)
  data = shrink(Image.open(io.BytesIO(response.content)), KEEP_WIDTH, 82)
  file.write_bytes(data)
  con.execute(
    "INSERT INTO media (kind, path, sha256, mime, bytes, ref)"
    " VALUES ('photo', ?, ?, 'image/jpeg', ?, ?) ON CONFLICT (path) DO UPDATE SET"
    " sha256 = excluded.sha256, bytes = excluded.bytes, ref = excluded.ref",
    (f"inspo/photos/{name}", hashlib.sha256(data).hexdigest(), len(data), ref),
  )
  return f"media/{name}"


def store(con: sqlite3.Connection, item: dict, post: dict) -> list[str]:
  """New post -> photos on disk and one row. Returns the photos that failed."""
  urls = [url for url in item.get("images") or [] if url] or [item.get("displayUrl")]
  images, problems = [], []
  for number, url in enumerate(filter(None, urls[:MAX_PHOTOS])):
    try:
      name = f"{post['shortcode']}-{number}.jpg"
      images.append(save_photo(con, url, name, f"post:{post['id']}"))
    except (httpx.HTTPError, OSError) as error:
      problems.append(f"photo {number} of {post['url']}: {type(error).__name__}")
  row = post | {"images": json.dumps(images), "collected_at": now()}
  if images:
    with Image.open(photo_file(images[0])) as first:
      row |= {"width": first.width, "height": first.height}
  # the names of the columns come from this file, never from outside
  columns, marks = ", ".join(row), ", ".join(f":{name}" for name in row)
  con.execute(f"INSERT INTO inspo_posts ({columns}) VALUES ({marks})", row)
  con.commit()
  return problems


def collect(con: sqlite3.Connection, source: Path | None) -> list[str]:
  """Records what is new. Returns the problems that did not stop it."""
  started, newer_than, names = now(), since(con), profiles()
  if source:
    items = json.loads(source.read_text("utf-8"))
  elif names:
    items = fetch(names, newer_than)
  else:
    raise SystemExit(f"no active profile in {PROFILES}")
  # no_items is only a profile with no news
  problems = [
    f"@{profile_of(item)}: {item['error']}"
    for item in items
    if item.get("error") and item["error"] != "no_items"
  ]
  known = {row[0] for row in con.execute("SELECT id FROM inspo_posts")}
  posts = {p["id"]: (item, p) for item in items if (p := parse(item, newer_than))}
  posts = [pair for post_id, pair in posts.items() if post_id not in known]
  for item, post in posts:
    problems += store(con, item, post)
  con.execute(
    "INSERT INTO inspo_runs (started_at, since, profiles, posts, status)"
    " VALUES (?, ?, ?, ?, 'ok')",
    (started, newer_than.isoformat(timespec="seconds"), len(names), len(posts)),
  )
  con.commit()
  print(f"collected: {len(posts)} posts")
  return problems


# ---------- email ----------


def view(row: sqlite3.Row) -> dict:
  """Row -> post of the template."""
  images, text = json.loads(row["images"]), " ".join((row["caption"] or "").split())
  days = max((datetime.now(UTC) - datetime.fromisoformat(row["taken_at"])).days, 0)
  photo = photo_file(images[0]) if images else None
  return dict(row) | {
    "photo": photo if photo and photo.is_file() else None,
    "more": len(images) - 1,
    "text": text if len(text) <= 220 else text[:219].rsplit(" ", 1)[0] + "…",
    "ago": {0: "hoje", 1: "ontem"}.get(days, f"há {days} dias"),
  }


def render(posts: list[dict], preview: bool) -> str:
  for post in posts:
    if photo := post["photo"]:
      post["img"] = photo.resolve().as_uri() if preview else f"cid:{photo.stem}"
  env = Environment(loader=FileSystemLoader(ASSETS), autoescape=True)
  plural = "s" if len(posts) != 1 else ""
  meta = f"{datetime.now():%d.%m.%Y} · {len(posts)} novidade{plural}"
  return env.get_template("email.html").render(posts=posts, meta=meta)


def send(posts: list[dict], dry_run: bool) -> None:
  attachments = []
  for photo in filter(None, (post["photo"] for post in posts)):
    with Image.open(photo) as image:
      content = base64.b64encode(shrink(image, EMAIL_WIDTH, 72)).decode()
    attachments.append(
      {
        "filename": photo.name,
        "content": content,
        "content_type": "image/jpeg",
        "content_id": photo.stem,
      }
    )
  with tempfile.TemporaryDirectory() as folder_name:
    files = {
      "--html-file": render(posts, preview=False),
      "--text-file": "\n\n".join(f"@{p['username']}\n{p['url']}" for p in posts),
      "--attachments-file": json.dumps(attachments),
    }
    command = ["resend", "emails", "send", "--json"]
    command += ["--from", os.getenv("RESEND_FROM") or "Inspo <onboarding@resend.dev>"]
    command += ["--to", os.environ["EMAIL_TO"]]
    command += ["--subject", f"Inspiração da semana · {datetime.now():%d/%m}"]
    for number, (flag, content) in enumerate(files.items()):
      if flag == "--attachments-file" and not attachments:
        continue
      file = Path(folder_name) / str(number)
      file.write_text(content, "utf-8")
      command += [flag, str(file)]
    if subprocess.run(command + ["--dry-run"] * dry_run, check=False).returncode:
      raise SystemExit("not sent: the posts stay saved for the next run")


def main() -> int:
  parser = argparse.ArgumentParser(description=__doc__)
  parser.add_argument("--collect-only", action="store_true", help="no email")
  parser.add_argument("--send-only", action="store_true", help="no call to Apify")
  parser.add_argument("--preview", type=Path, help="only write the email in this file")
  parser.add_argument("--items", type=Path, help="read a JSON instead of Apify")
  parser.add_argument("--dry-run", action="store_true", help="check, without sending")
  args = parser.parse_args()

  con = connect()
  only_email = args.preview or args.send_only or args.dry_run
  problems = [] if only_email and not args.items else collect(con, args.items)
  rows = con.execute(
    "SELECT * FROM inspo_posts WHERE sent_at IS NULL ORDER BY taken_at DESC"
  ).fetchall()
  posts = [view(row) for row in rows]
  if args.preview:
    args.preview.write_text(render(posts, preview=True), "utf-8")
    print(f"preview: {args.preview} ({len(posts)} posts)")
  elif not posts:
    print("no news, no email")
  elif not args.collect_only:
    send(posts, args.dry_run)
    if not args.dry_run:
      sent = [(now(), post["id"]) for post in posts]
      con.executemany("UPDATE inspo_posts SET sent_at = ? WHERE id = ?", sent)
      con.commit()
      print(f"sent: {len(posts)} posts")
  con.close()
  for problem in problems:
    print(problem, file=sys.stderr)
  return 3 if problems else 0


if __name__ == "__main__":
  sys.exit(main())

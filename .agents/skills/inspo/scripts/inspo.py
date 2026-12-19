# /// script
# requires-python = ">=3.11"
# dependencies = ["httpx>=0.28", "jinja2>=3.1", "pillow>=11"]
# ///
"""Newest Instagram posts of a list of profiles, by email. See ../SKILL.md."""

import argparse
import io
import json
import os
import smtplib
import ssl
import sys
from datetime import UTC, datetime, timedelta
from email.message import EmailMessage
from pathlib import Path

import httpx
from jinja2 import Environment, FileSystemLoader
from PIL import Image

ASSETS = Path(__file__).resolve().parents[1] / "assets"
PROFILES = Path("~/.config/inspo/profiles.txt").expanduser()
LAST_RUN = Path("~/.local/state/inspo/last_run").expanduser()
ACTOR = "https://api.apify.com/v2/acts/apify~instagram-post-scraper"
FIRST_DAYS = 7  # no last run: only the last week
PHOTO_WIDTH = 640  # the iPhone Mail shows no photo when the email is heavy


def profiles() -> list[str]:
  lines = PROFILES.read_text("utf-8").splitlines() if PROFILES.is_file() else []
  names = [line.strip().lstrip("@").lower() for line in lines]
  return [name for name in names if name and not name.startswith("#")]


def since() -> datetime:
  if LAST_RUN.is_file():
    return datetime.fromisoformat(LAST_RUN.read_text("utf-8").strip())
  return datetime.now(UTC) - timedelta(days=FIRST_DAYS)


def collect(usernames: list[str], newer_than: datetime) -> list[dict]:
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


def parse(item: dict, newer_than: datetime) -> dict | None:
  """Item of Apify -> post of the template. None: error, pinned or old."""
  if item.get("error") or not item.get("id") or item.get("isPinned"):
    return None
  taken = datetime.fromisoformat(item["timestamp"])
  if taken <= newer_than:
    return None
  owner = (item.get("ownerUsername") or "").lower()
  # in a collab the owner may be the other profile: show the one of the list
  username = profile_of(item) or owner
  photos = [url for url in item.get("images") or [] if url] or [item.get("displayUrl")]
  text = " ".join((item.get("caption") or "").split())
  days = max((datetime.now(UTC) - taken).days, 0)
  return {
    "username": username,
    "full_name": item.get("ownerFullName") if username == owner else f"com @{owner}",
    "url": item.get("url") or f"https://www.instagram.com/p/{item['shortCode']}/",
    "type": item.get("type"),
    "likes": max(int(item.get("likesCount") or 0), 0),
    "text": text if len(text) <= 220 else text[:219].rsplit(" ", 1)[0] + "…",
    "ago": {0: "hoje", 1: "ontem"}.get(days, f"há {days} dias"),
    "photo": photos[0],
    "more": len(photos) - 1,
  }


def profile_of(item: dict) -> str:
  return (item.get("inputUrl") or "").rstrip("/").split("/")[-1].lower()


def download(url: str) -> bytes:
  response = httpx.get(url, timeout=60, follow_redirects=True)
  response.raise_for_status()
  photo = Image.open(io.BytesIO(response.content)).convert("RGB")
  photo.thumbnail((PHOTO_WIDTH, PHOTO_WIDTH * 2))
  out = io.BytesIO()
  photo.save(out, "JPEG", quality=72, optimize=True)
  return out.getvalue()


def render(posts: list[dict]) -> str:
  env = Environment(loader=FileSystemLoader(ASSETS), autoescape=True)
  plural = "s" if len(posts) != 1 else ""
  meta = f"{datetime.now():%d.%m.%Y} · {len(posts)} novidade{plural}"
  return env.get_template("email.html").render(posts=posts, meta=meta)


def send(html: str, posts: list[dict], photos: dict[str, bytes]) -> None:
  user = os.environ["SMTP_USER"]
  message = EmailMessage()
  message["Subject"] = f"Inspiração da semana · {datetime.now():%d/%m}"
  message["From"] = os.getenv("EMAIL_FROM") or user
  message["To"] = os.environ["EMAIL_TO"]
  message.set_content("\n\n".join(f"@{p['username']}\n{p['url']}" for p in posts))
  message.add_alternative(html, subtype="html")
  page = message.get_payload()[1]
  for key, data in photos.items():
    page.add_related(data, "image", "jpeg", cid=f"<{key}>", disposition="inline")
  if photos:  # without it the iPhone Mail shows only one photo
    page.set_param("type", "text/html")
  host = os.getenv("SMTP_HOST") or "smtp.gmail.com"
  with smtplib.SMTP(host, int(os.getenv("SMTP_PORT") or 587), timeout=60) as server:
    server.starttls(context=ssl.create_default_context())
    server.login(user, os.environ["SMTP_PASSWORD"])
    server.send_message(message)


def main() -> int:
  parser = argparse.ArgumentParser(description=__doc__)
  parser.add_argument("--dry-run", action="store_true", help="write the HTML, no email")
  parser.add_argument(
    "--items", type=Path, help="read the posts from a JSON, not Apify"
  )
  parser.add_argument("--out", type=Path, default=Path("inspo-preview.html"))
  args = parser.parse_args()

  started, newer_than = datetime.now(UTC), since()
  if args.items:
    items = json.loads(args.items.read_text("utf-8"))
  elif names := profiles():
    items = collect(names, newer_than)
  else:
    print(f"no active profile in {PROFILES}", file=sys.stderr)
    return 2

  # no_items is only a profile with no news
  problems = [
    f"@{profile_of(item)}: {item['error']}"
    for item in items
    if item.get("error") and item["error"] != "no_items"
  ]
  posts = [post for item in items if (post := parse(item, newer_than))]
  photos: dict[str, bytes] = {}
  for number, post in enumerate(posts):
    if not post["photo"]:
      continue
    try:
      photos[f"photo{number}@inspo"] = download(post["photo"])
      post["img"] = f"cid:photo{number}@inspo"
    except (httpx.HTTPError, OSError) as error:
      problems.append(f"photo of {post['url']}: {type(error).__name__}")

  if args.dry_run:
    for key, data in photos.items():
      file = args.out.with_name(f"{key}.jpg")
      file.write_bytes(data)
    html = render(
      [
        post | {"img": post.get("img", "").replace("cid:", "") + ".jpg"}
        if post.get("img")
        else post
        for post in posts
      ]
    )
    args.out.write_text(html, "utf-8")
    print(f"preview: {args.out} ({len(posts)} posts)")
  else:
    if posts:
      send(render(posts), posts, photos)
    if not args.items:
      LAST_RUN.parent.mkdir(parents=True, exist_ok=True)
      LAST_RUN.write_text(started.isoformat(), "utf-8")
    print(f"sent: {len(posts)} posts" if posts else "no news, no email")
  for problem in problems:
    print(problem, file=sys.stderr)
  return 3 if problems else 0


if __name__ == "__main__":
  sys.exit(main())
